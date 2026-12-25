-- Infra Room : Coolify dit ce qui tourne sur un serveur, et si ca marche. Rejouable sans effet.
-- Aucune cle ici : elle va dans le coffre de n8n. L'hebergeur d'un serveur loue se lit dans l'annuaire public.
ALTER TABLE jp_parc ADD COLUMN IF NOT EXISTS coolify jsonb; -- { adresse, machine } : ou Coolify repond

-- d = { adresse, machine } si Coolify repond quelque part, {} sinon. Muet : on garde la derniere adresse tant que la machine est la.
CREATE OR REPLACE FUNCTION jp_coolify_vu(d jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM jp_machine WHERE id = d->>'machine') THEN
    UPDATE jp_parc SET coolify = jsonb_build_object('adresse', d->>'adresse', 'machine', d->>'machine') WHERE d->>'adresse' ~ '^[0-9.]{7,15}$';
  ELSE UPDATE jp_parc SET coolify = NULL WHERE coolify IS NOT NULL AND NOT EXISTS (SELECT 1 FROM jp_machine WHERE id = coolify->>'machine');
  END IF;
  RETURN jp_etat();
END $$;

-- d = { conteneurs: [{ref, nom, usage, ok, machine}], complet } | { refus: true } | { muet: true }
CREATE OR REPLACE FUNCTION jp_coolify(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; s jp_service; av text; hn text; ids text[] := '{}'; n int := 0;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  av := (SELECT coalesce(acces->>'Coolify', '') FROM jp_parc);
  IF av NOT IN ('oui', 'refusee') AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    IF av = 'oui' THEN
      UPDATE jp_parc SET acces = acces || '{"Coolify": "refusee"}';
      INSERT INTO jp_evenement (texte) VALUES ('Coolify refuse la clé : relie-le à nouveau');
    END IF;
    RETURN jp_etat();
  END IF;
  IF jsonb_typeof(d->'conteneurs') IS DISTINCT FROM 'array' THEN RETURN jp_etat(); END IF; -- muet : on garde ce qu'on savait
  FOR c IN SELECT * FROM jsonb_array_elements(d->'conteneurs') LOOP
    hn := NULL; SELECT nom INTO hn FROM jp_machine WHERE id = c->>'machine';
    CONTINUE WHEN hn IS NULL OR coalesce(c->>'ref', '') = '' OR coalesce(c->>'nom', '') = '';
    ids := ids || ('coolify-' || left(c->>'ref', 60)); s := NULL;
    SELECT * INTO s FROM jp_service WHERE id = 'coolify-' || left(c->>'ref', 60);
    IF s.id IS NULL THEN
      n := n + 1;
      INSERT INTO jp_service (id, nom, machine, usage, prix, type, etat, groupe) VALUES ('coolify-' || left(c->>'ref', 60), left(c->>'nom', 60), c->>'machine', left(coalesce(c->>'usage', ''), 60),
        CASE WHEN coalesce(c->>'usage', '') <> '' THEN 'gratuit' ELSE '' END, 'conteneur', CASE WHEN (c->>'ok')::boolean THEN 'marche' ELSE 'arrete' END, 'Coolify');
      IF av = 'oui' THEN INSERT INTO jp_evenement (texte, machine) VALUES (format('%s trouvé sur %s', left(c->>'nom', 60), hn), c->>'machine'); END IF;
    ELSE
      IF (s.etat = 'marche') <> (c->>'ok')::boolean THEN
        INSERT INTO jp_evenement (texte, machine) VALUES (format(CASE WHEN (c->>'ok')::boolean THEN '%s marche à nouveau sur %s' ELSE '%s est arrêté sur %s' END, s.nom, hn), c->>'machine');
      END IF;
      UPDATE jp_service SET etat = CASE WHEN (c->>'ok')::boolean THEN 'marche' ELSE 'arrete' END, machine = c->>'machine', vu_le = now() WHERE id = s.id;
    END IF;
  END LOOP;
  -- Une liste incomplete ne doit rien effacer ; un conteneur absent sort apres 15 minutes.
  IF coalesce((d->>'complet')::boolean, false) THEN
    FOR s IN DELETE FROM jp_service WHERE id LIKE 'coolify-%' AND id <> ALL (ids) AND vu_le < now() - interval '15 minutes' RETURNING * LOOP
      INSERT INTO jp_evenement (texte, machine) VALUES (s.nom || ' n''est plus dans Coolify', s.machine);
    END LOOP;
  END IF;
  UPDATE jp_parc SET acces = acces || '{"Coolify": "oui"}';
  IF relier THEN INSERT INTO jp_evenement (texte) VALUES (format('Coolify relié : %s conteneur%s trouvé%s', cardinality(ids), CASE WHEN cardinality(ids) > 1 THEN 's' ELSE '' END, CASE WHEN cardinality(ids) > 1 THEN 's' ELSE '' END)); END IF;
  RETURN jp_etat();
END $$;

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
    refs := refs || (c->>'ref'); m := NULL;
    l := jsonb_build_object('net', 'tailscale', 'ip', left(coalesce(c->>'ip', ''), 60));
    SELECT * INTO m FROM jp_machine WHERE ref_tailscale = c->>'ref';
    IF m.id IS NULL THEN
      SELECT * INTO m FROM jp_machine WHERE ref_tailscale IS NULL AND NOT a_la_main AND liens @> jsonb_build_array(l) LIMIT 1;
    END IF;
    IF m.id IS NULL THEN
      n := n + 1;
      INSERT INTO jp_machine (id, ref_tailscale, nom, os, role, distant, en_ligne, liens, vu_le)
      VALUES ('ts-' || (c->>'ref'), c->>'ref', left(c->>'nom', 60), left(coalesce(c->>'os', ''), 20),
        CASE WHEN c->>'os' IN ('iOS', 'Android') THEN 'mobile' WHEN c->>'serveur' = 'true' THEN 'serveur' ELSE '' END, coalesce((c->>'distant')::boolean, false), coalesce((c->>'enLigne')::boolean, false), jsonb_build_array(l), coalesce((c->>'vu')::timestamptz, now()));
      IF deja THEN INSERT INTO jp_evenement (texte, machine) VALUES (left(c->>'nom', 60) || ' trouvée par Tailscale', 'ts-' || (c->>'ref')); END IF;
    ELSE
      IF m.role = 'serveur' AND NOT m.hote AND m.en_ligne <> coalesce((c->>'enLigne')::boolean, false) THEN
        INSERT INTO jp_evenement (texte, machine) VALUES (m.nom || CASE WHEN m.en_ligne THEN ' ne répond plus dans Tailscale' ELSE ' est de retour dans Tailscale' END, m.id);
      END IF;
      SELECT coalesce(jsonb_agg(x), '[]') INTO reste FROM jsonb_array_elements(m.liens) x WHERE x->>'net' <> 'tailscale' AND NOT (m.hote AND x->>'net' = 'local');
      UPDATE jp_machine SET ref_tailscale = c->>'ref', liens = jsonb_build_array(l) || reste,
        nom = CASE WHEN hote THEN nom ELSE left(c->>'nom', 60) END,
        role = CASE WHEN role = '' AND c->>'serveur' = 'true' THEN 'serveur' ELSE role END, distant = NOT hote AND coalesce((c->>'distant')::boolean, distant), modele = CASE WHEN NOT hote AND coalesce(c->>'hebergeur', '') <> '' THEN left(c->>'hebergeur', 60) ELSE modele END, os = CASE WHEN hote THEN os ELSE left(coalesce(c->>'os', ''), 20) END,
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

CREATE OR REPLACE FUNCTION jp_delier(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'Cloudflare', 'OVH', 'Box', 'Coolify') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  UPDATE jp_parc SET acces = acces - service;
  IF service = 'Tailscale' THEN PERFORM jp_sans_tailscale(id) FROM jp_machine WHERE ref_tailscale IS NOT NULL;
  ELSIF service = 'Coolify' THEN DELETE FROM jp_service WHERE id LIKE 'coolify-%';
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
  'tunnel', p.tunnel, 'coolify', p.coolify, 'sauvegarde', NULL,
  'machines', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'modele', modele, 'role', role, 'os', os,
      'version', version, 'hote', hote, 'distant', distant, 'main', a_la_main, 'enLigne', en_ligne, 'sansMesure', sans_mesure, 'agent', false,
      'cont', hote, 'liens', liens, 'mesure', jp_ms(vu_le), 'absente', jp_ms(absente_le)) ORDER BY hote DESC, cree_le, id) FROM jp_machine), '[]'),
  'services', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'machine', coalesce(machine, ''), 'usage', usage,
      'prix', prix, 'type', type, 'etat', etat, 'source', CASE WHEN a_la_main THEN 'main' ELSE 'scan' END, 'url', url,
      'groupe', groupe, 'nouveau', nouveau) ORDER BY cree_le, nom) FROM jp_service), '[]'),
  'domaines', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'cible', cible, 'bureau', bureau,
      'expire', jp_ms(expire + interval '12 hours'), 'source', source) ORDER BY nom) FROM jp_domaine), '[]'),
  'evenements', coalesce((SELECT jsonb_agg(jsonb_build_object('quand', jp_ms(quand), 'texte', texte, 'machine', machine) ORDER BY id DESC)
      FROM (SELECT * FROM jp_evenement ORDER BY id DESC LIMIT 200) e), '[]'))
FROM jp_parc p $$;
