-- Infra Room : un serveur loue se reconnait aussi sans etiquette Tailscale. Rejouable sans effet.
-- sens_unique : etiquete dans Tailscale, il n'appelle personne, donc Spark vient lire ses mesures. Un type choisi par la personne l'emporte.
ALTER TABLE jp_machine ADD COLUMN IF NOT EXISTS sens_unique boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION jp_tailscale(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; m jp_machine; refs text[] := '{}'; deja boolean; n int := 0; l jsonb; reste jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  deja := (SELECT coalesce(acces->>'Tailscale', '') IN ('oui', 'refusee') FROM jp_parc);
  IF NOT deja AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    IF (SELECT acces->>'Tailscale' FROM jp_parc) = 'oui' THEN
      UPDATE jp_parc SET acces = acces || '{"Tailscale": "refusee"}';
      INSERT INTO jp_evenement (texte) VALUES ('Tailscale refuse la clé : relie-le à nouveau');
    END IF;
    RETURN jp_etat();
  END IF;
  -- Liste vide ou reponse muette : on ne touche a rien plutot que de vider la carte.
  IF jsonb_typeof(d->'appareils') IS DISTINCT FROM 'array' OR jsonb_array_length(d->'appareils') = 0 THEN RETURN jp_etat(); END IF;
  FOR c IN SELECT * FROM jsonb_array_elements(d->'appareils') LOOP
    CONTINUE WHEN coalesce(c->>'ref', '') = '' OR coalesce(c->>'nom', '') = '';
    -- L'adresse de Spark lui-meme n'est pas une machine de plus : Spark est deja dessine dans la sienne.
    IF lower(c->>'nom') = (SELECT adresse FROM jp_parc) THEN DELETE FROM jp_machine WHERE ref_tailscale = c->>'ref' AND NOT hote; CONTINUE; END IF;
    refs := refs || (c->>'ref'); m := NULL;
    l := jsonb_build_object('net', 'tailscale', 'ip', left(coalesce(c->>'ip', ''), 60));
    SELECT * INTO m FROM jp_machine WHERE ref_tailscale = c->>'ref';
    IF m.id IS NULL THEN
      SELECT * INTO m FROM jp_machine WHERE ref_tailscale IS NULL AND NOT a_la_main AND liens @> jsonb_build_array(l) LIMIT 1;
    END IF;
    IF m.id IS NULL THEN
      n := n + 1;
      INSERT INTO jp_machine (id, ref_tailscale, nom, os, role, distant, sens_unique, modele, en_ligne, liens, vu_le)
      VALUES ('ts-' || (c->>'ref'), c->>'ref', left(c->>'nom', 60), left(coalesce(c->>'os', ''), 20),
        CASE WHEN c->>'os' IN ('iOS', 'Android') THEN 'mobile' WHEN c->>'serveur' = 'true' THEN 'serveur' ELSE '' END, coalesce((c->>'distant')::boolean, false), coalesce((c->>'serveur')::boolean, false), left(coalesce(c->>'hebergeur', ''), 60), coalesce((c->>'enLigne')::boolean, false), jsonb_build_array(l), coalesce((c->>'vu')::timestamptz, now()));
      IF deja THEN INSERT INTO jp_evenement (texte, machine) VALUES (left(c->>'nom', 60) || ' trouvée par Tailscale', 'ts-' || (c->>'ref')); END IF;
    ELSE
      IF m.role = 'serveur' AND NOT m.hote AND m.en_ligne <> coalesce((c->>'enLigne')::boolean, false) THEN
        INSERT INTO jp_evenement (texte, machine) VALUES (m.nom || CASE WHEN m.en_ligne THEN ' ne répond plus dans Tailscale' ELSE ' est de retour dans Tailscale' END, m.id);
      END IF;
      SELECT coalesce(jsonb_agg(x), '[]') INTO reste FROM jsonb_array_elements(m.liens) x WHERE x->>'net' <> 'tailscale' AND NOT (m.hote AND x->>'net' = 'local');
      UPDATE jp_machine SET ref_tailscale = c->>'ref', liens = jsonb_build_array(l) || reste,
        nom = left(c->>'nom', 60),
        role = CASE WHEN role = '' AND c->>'serveur' = 'true' THEN 'serveur' ELSE role END, distant = NOT hote AND (role <> 'ordinateur' OR c->>'serveur' = 'true') AND coalesce((c->>'distant')::boolean, distant), sens_unique = coalesce((c->>'serveur')::boolean, false), modele = CASE WHEN NOT hote AND coalesce(c->>'hebergeur', '') <> '' THEN left(c->>'hebergeur', 60) ELSE modele END, os = CASE WHEN hote THEN os ELSE left(coalesce(c->>'os', ''), 20) END,
        en_ligne = hote OR coalesce((c->>'enLigne')::boolean, false), vu_le = CASE WHEN hote THEN vu_le ELSE coalesce((c->>'vu')::timestamptz, now()) END WHERE id = m.id;
    END IF;
  END LOOP;
  UPDATE jp_machine SET absente_le = NULL WHERE ref_tailscale = ANY (refs) AND absente_le IS NOT NULL;
  -- Une liste incomplete ne doit rien effacer : la machine passe hors ligne, puis sort apres 15 minutes d'absence.
  FOR m IN SELECT * FROM jp_machine WHERE ref_tailscale IS NOT NULL AND ref_tailscale <> ALL (refs) LOOP
    IF m.absente_le IS NULL THEN
      INSERT INTO jp_evenement (texte, machine) VALUES (m.nom || ' n''est plus dans Tailscale', m.id);
      UPDATE jp_machine SET absente_le = now(), en_ligne = hote WHERE id = m.id;
    ELSIF m.absente_le < now() - interval '15 minutes' THEN
      PERFORM jp_sans_tailscale(m.id);
    END IF;
  END LOOP;
  UPDATE jp_parc SET acces = acces || '{"Tailscale": "oui"}';
  IF relier THEN INSERT INTO jp_evenement (texte) VALUES (format('Tailscale relié : %s machine%s trouvée%s', n, CASE WHEN n > 1 THEN 's' ELSE '' END, CASE WHEN n > 1 THEN 's' ELSE '' END)); END IF;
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
  'disposition', p.disposition, 'tunnel', p.tunnel, 'coolify', p.coolify, 'sauvegarde', NULL,
  'machines', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'modele', modele, 'role', role, 'os', os,
      'version', version, 'hote', hote, 'distant', distant, 'sensUnique', sens_unique, 'main', a_la_main, 'enLigne', en_ligne, 'sansMesure', sans_mesure, 'agent', mesures IS NOT NULL, 'mem', mesures->'mem', 'disque', mesures->'disque', 'cpu', mesures->'cpu', 'heure', coalesce(mesures->'heure', '[]'), 'jour', coalesce(mesures->'jour', '[]'),
      'cont', hote, 'liens', liens, 'mesure', jp_ms(coalesce((mesures->>'quand')::timestamptz, vu_le)), 'vue', jp_ms(vu_le), 'absente', jp_ms(absente_le)) ORDER BY hote DESC, cree_le, id) FROM jp_machine), '[]'),
  'services', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'machine', coalesce(machine, ''), 'usage', usage,
      'prix', prix, 'type', type, 'etat', etat, 'source', CASE WHEN a_la_main THEN 'main' ELSE 'scan' END, 'url', url,
      'groupe', groupe, 'nouveau', nouveau) ORDER BY cree_le, nom) FROM jp_service), '[]'),
  'domaines', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'cible', cible, 'bureau', bureau,
      'expire', jp_ms(expire + interval '12 hours'), 'source', source) ORDER BY nom) FROM jp_domaine), '[]'),
  'evenements', coalesce((SELECT jsonb_agg(jsonb_build_object('quand', jp_ms(quand), 'texte', texte, 'machine', machine) ORDER BY id DESC)
      FROM (SELECT * FROM jp_evenement ORDER BY id DESC LIMIT 200) e), '[]'))
FROM jp_parc p $$;
