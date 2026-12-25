-- Infra Room : la Freebox dit son debit et les appareils connectes. Rejouable sans effet.
-- L'adresse Internet de la box n'est ni lue ni gardee.
ALTER TABLE jp_box ADD COLUMN IF NOT EXISTS ligne text, ADD COLUMN IF NOT EXISTS connectee boolean,
  ADD COLUMN IF NOT EXISTS descend bigint, ADD COLUMN IF NOT EXISTS monte bigint, ADD COLUMN IF NOT EXISTS recoit bigint, ADD COLUMN IF NOT EXISTS envoie bigint,
  ADD COLUMN IF NOT EXISTS droits jsonb NOT NULL DEFAULT '[]', ADD COLUMN IF NOT EXISTS lue_le timestamptz;
CREATE TABLE IF NOT EXISTS jp_appareil (
  ref text PRIMARY KEY, -- identifiant donne par la box ; il n'est jamais envoye a l'ecran
  nom text NOT NULL, type text NOT NULL DEFAULT '', marque text NOT NULL DEFAULT '', ip text NOT NULL DEFAULT '',
  actif boolean NOT NULL DEFAULT false, vu_le timestamptz, absent_le timestamptz, cree_le timestamptz NOT NULL DEFAULT now());

CREATE OR REPLACE FUNCTION jp_freebox(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; av text; premiere boolean; neuf boolean; n int := 0; refs text[] := '{}';
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  av := (SELECT coalesce(acces->>'Box', '') FROM jp_parc);
  IF av NOT IN ('oui', 'refusee') AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    -- Un refus qui suit de pres une lecture reussie vient d'une lecture commencee avec l'ancienne cle : le scan suivant tranchera.
    IF av = 'oui' AND NOT EXISTS (SELECT 1 FROM jp_box WHERE lue_le > now() - interval '1 minute') THEN
      UPDATE jp_parc SET acces = acces || '{"Box": "refusee"}';
      INSERT INTO jp_evenement (texte) VALUES ('La box ne laisse plus lire le débit et les appareils : relie-la à nouveau');
    END IF;
    RETURN jp_etat();
  END IF;
  -- Reponse muette ou incomplete : on garde ce qu'on savait, la box est relue au scan suivant.
  IF jsonb_typeof(d->'ligne') IS DISTINCT FROM 'object' OR jsonb_typeof(d->'appareils') IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jp_box) THEN RETURN jp_etat(); END IF;
  premiere := NOT EXISTS (SELECT 1 FROM jp_appareil);
  UPDATE jp_box SET ligne = left(d #>> '{ligne,type}', 20), connectee = (d #>> '{ligne,ok}')::boolean,
    descend = (d #>> '{ligne,descend}')::bigint, monte = (d #>> '{ligne,monte}')::bigint, recoit = (d #>> '{ligne,recoit}')::bigint, envoie = (d #>> '{ligne,envoie}')::bigint,
    droits = CASE WHEN jsonb_typeof(d->'droits') = 'array' THEN d->'droits' ELSE '[]' END, lue_le = now();
  FOR c IN SELECT * FROM jsonb_array_elements(d->'appareils') LOOP
    CONTINUE WHEN coalesce(c->>'ref', '') = '' OR length(c->>'ref') > 80;
    refs := refs || (c->>'ref');
    INSERT INTO jp_appareil (ref, nom, type, marque, ip, actif, vu_le)
      VALUES (c->>'ref', left(coalesce(nullif(c->>'nom', ''), 'Appareil sans nom'), 60), left(coalesce(c->>'type', ''), 30), left(coalesce(c->>'marque', ''), 60), left(coalesce(c->>'ip', ''), 45),
              coalesce((c->>'actif')::boolean, false), to_timestamp((c->>'vu')::bigint))
      ON CONFLICT (ref) DO UPDATE SET nom = EXCLUDED.nom, type = EXCLUDED.type, marque = EXCLUDED.marque, ip = EXCLUDED.ip, actif = EXCLUDED.actif, vu_le = EXCLUDED.vu_le, absent_le = NULL
      RETURNING xmax = 0 INTO neuf;
    IF neuf AND NOT premiere THEN
      n := n + 1;
      IF n <= 5 THEN INSERT INTO jp_evenement (texte) SELECT 'Nouvel appareil chez toi : ' || nom FROM jp_appareil WHERE ref = c->>'ref'; END IF;
    END IF;
  END LOOP;
  IF n > 5 THEN INSERT INTO jp_evenement (texte) VALUES (format('%s autres nouveaux appareils chez toi', n - 5)); END IF;
  -- Apres un redemarrage, la box oublie une partie des appareils : ils restent connus 30 jours, sinon chacun reviendrait comme « nouveau ».
  IF coalesce((d->>'complet')::boolean, false) AND cardinality(refs) > 0 THEN
    UPDATE jp_appareil SET actif = false, absent_le = coalesce(absent_le, now()) WHERE NOT ref = ANY (refs);
    DELETE FROM jp_appareil WHERE absent_le < now() - interval '30 days';
  END IF;
  IF av <> 'oui' THEN
    UPDATE jp_parc SET acces = acces || '{"Box": "oui"}';
    INSERT INTO jp_evenement (texte) SELECT format('Box reliée : %s appareils connus, %s connectés', count(*), count(*) FILTER (WHERE actif)) FROM jp_appareil;
  END IF;
  RETURN jp_etat();
END $$;

CREATE OR REPLACE FUNCTION jp_delier(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'Cloudflare', 'OVH', 'Box') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  UPDATE jp_parc SET acces = acces - service;
  IF service = 'Tailscale' THEN PERFORM jp_sans_tailscale(id) FROM jp_machine WHERE ref_tailscale IS NOT NULL;
  ELSIF service = 'Box' THEN
    DELETE FROM jp_appareil;
    DELETE FROM jp_evenement WHERE texte LIKE 'Nouvel appareil chez toi : %'; -- leurs noms partent aussi de l'historique
    UPDATE jp_box SET ligne = NULL, connectee = NULL, descend = NULL, monte = NULL, recoit = NULL, envoie = NULL, droits = '[]', lue_le = NULL;
  ELSE
    DELETE FROM jp_domaine WHERE source = service;
    -- L'autre service peut connaitre les domaines qui viennent de partir : il est relu au prochain scan.
    UPDATE jp_parc SET cloudflare_le = NULL, ovh_le = NULL;
  END IF;
  INSERT INTO jp_evenement (texte) VALUES (CASE WHEN service = 'Box' THEN 'Box retirée' ELSE service || ' retiré' END);
  RETURN jp_etat();
END $$;

CREATE OR REPLACE FUNCTION jp_etat() RETURNS jsonb LANGUAGE sql STABLE AS $$
SELECT jsonb_build_object(
  'nom', p.nom, 'version', p.version, 'detecte', p.detecte, 'acces', p.acces, 'scan', jp_ms(p.scan_le), 'cloudflare', jp_ms(p.cloudflare_le), 'ovh', jp_ms(p.ovh_le),
  'internet', (SELECT jsonb_build_object('ok', ok, 'ms', ms, 'quand', jp_ms(quand)) FROM jp_internet ORDER BY quand DESC LIMIT 1),
  'coupure', (SELECT jp_ms(max(quand)) FROM jp_internet WHERE NOT ok),
  'box', (SELECT jsonb_build_object('nom', nom, 'modele', modele, 'reconnue', reconnue, 'nomme', nomme, 'ip', ip,
      'ligne', ligne, 'connectee', connectee, 'descend', descend, 'monte', monte, 'recoit', recoit, 'envoie', envoie, 'droits', droits, 'lue', jp_ms(lue_le)) FROM jp_box),
  'appareils', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'type', type, 'marque', marque, 'ip', ip, 'actif', actif, 'vu', jp_ms(vu_le)) ORDER BY actif DESC, lower(nom)) FROM jp_appareil), '[]'),
  'sauvegarde', NULL,
  'machines', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'modele', modele, 'role', role, 'os', os,
      'version', version, 'hote', hote, 'main', a_la_main, 'enLigne', en_ligne, 'sansMesure', sans_mesure, 'agent', false,
      'cont', hote, 'liens', liens, 'mesure', jp_ms(vu_le)) ORDER BY hote DESC, cree_le) FROM jp_machine), '[]'),
  'services', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'machine', coalesce(machine, ''), 'usage', usage,
      'prix', prix, 'type', type, 'etat', etat, 'source', CASE WHEN a_la_main THEN 'main' ELSE 'scan' END, 'url', url,
      'groupe', groupe, 'nouveau', nouveau) ORDER BY cree_le, nom) FROM jp_service), '[]'),
  'domaines', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'cible', cible, 'bureau', bureau,
      'expire', jp_ms(expire + interval '12 hours'), 'source', source) ORDER BY nom) FROM jp_domaine), '[]'),
  'evenements', coalesce((SELECT jsonb_agg(jsonb_build_object('quand', jp_ms(quand), 'texte', texte, 'machine', machine) ORDER BY id DESC)
      FROM (SELECT * FROM jp_evenement ORDER BY id DESC LIMIT 200) e), '[]'))
FROM jp_parc p $$;
