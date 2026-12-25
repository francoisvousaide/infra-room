-- Infra Room : Beszel mesure la memoire et le disque de chaque machine. Rejouable sans effet.
-- Une machine mesuree se reconnait a son adresse privee, jamais a son nom.
ALTER TABLE jp_machine ADD COLUMN IF NOT EXISTS mesures jsonb; -- { mem: [utilise, total], disque: [utilise, total], quand } en Go

-- d = { mesures: [{ip, mem, disque, quand, version, modele}] } | { refus: true } | { muet: true }
CREATE OR REPLACE FUNCTION jp_beszel(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; m jp_machine; ids text[] := '{}'; av text;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  av := (SELECT coalesce(acces->>'Beszel', '') FROM jp_parc);
  IF av NOT IN ('oui', 'refusee') AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    IF av = 'oui' THEN
      UPDATE jp_parc SET acces = acces || '{"Beszel": "refusee"}';
      INSERT INTO jp_evenement (texte) VALUES ('Beszel refuse la lecture : relie-le à nouveau');
    END IF;
    RETURN jp_etat();
  END IF;
  IF jsonb_typeof(d->'mesures') IS DISTINCT FROM 'array' THEN RETURN jp_etat(); END IF; -- muet : on garde ce qu'on savait
  FOR c IN SELECT * FROM jsonb_array_elements(d->'mesures') LOOP
    m := NULL; SELECT * INTO m FROM jp_machine WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(liens) l WHERE l->>'ip' = c->>'ip' AND l->>'ip' <> '') LIMIT 1;
    CONTINUE WHEN m.id IS NULL OR m.id = ANY (ids); ids := ids || m.id;
    CONTINUE WHEN jsonb_typeof(c->'mem') IS DISTINCT FROM 'array' OR jsonb_typeof(c->'disque') IS DISTINCT FROM 'array'; -- connue, mais pas encore de mesure
    IF m.mesures IS NULL THEN INSERT INTO jp_evenement (texte, machine) VALUES (m.nom || ' est mesurée', m.id); END IF;
    UPDATE jp_machine SET mesures = jsonb_build_object('mem', c->'mem', 'disque', c->'disque', 'quand', coalesce((c->>'quand')::timestamptz, now())), sans_mesure = false,
      version = CASE WHEN NOT hote AND coalesce(c->>'version', '') <> '' THEN left(c->>'version', 60) ELSE version END,
      modele = CASE WHEN modele = '' AND coalesce(c->>'modele', '') <> '' THEN left(c->>'modele', 60) ELSE modele END WHERE id = m.id;
  END LOOP;
  UPDATE jp_machine SET mesures = NULL WHERE mesures IS NOT NULL AND id <> ALL (ids); -- retiree de Beszel
  UPDATE jp_parc SET acces = acces || '{"Beszel": "oui"}';
  IF relier AND av <> 'oui' THEN INSERT INTO jp_evenement (texte) VALUES ('Mesures allumées, avec Beszel'); END IF;
  RETURN jp_etat();
END $$;

CREATE OR REPLACE FUNCTION jp_delier(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'Cloudflare', 'OVH', 'Box', 'Coolify', 'Beszel') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  UPDATE jp_parc SET acces = acces - service;
  IF service = 'Tailscale' THEN PERFORM jp_sans_tailscale(id) FROM jp_machine WHERE ref_tailscale IS NOT NULL;
  ELSIF service = 'Coolify' THEN DELETE FROM jp_service WHERE id LIKE 'coolify-%';
  ELSIF service = 'Beszel' THEN UPDATE jp_machine SET mesures = NULL WHERE mesures IS NOT NULL;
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
      'version', version, 'hote', hote, 'distant', distant, 'main', a_la_main, 'enLigne', en_ligne, 'sansMesure', sans_mesure, 'agent', mesures IS NOT NULL, 'mem', mesures->'mem', 'disque', mesures->'disque',
      'cont', hote, 'liens', liens, 'mesure', jp_ms(coalesce((mesures->>'quand')::timestamptz, vu_le)), 'vue', jp_ms(vu_le), 'absente', jp_ms(absente_le)) ORDER BY hote DESC, cree_le, id) FROM jp_machine), '[]'),
  'services', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'machine', coalesce(machine, ''), 'usage', usage,
      'prix', prix, 'type', type, 'etat', etat, 'source', CASE WHEN a_la_main THEN 'main' ELSE 'scan' END, 'url', url,
      'groupe', groupe, 'nouveau', nouveau) ORDER BY cree_le, nom) FROM jp_service), '[]'),
  'domaines', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'cible', cible, 'bureau', bureau,
      'expire', jp_ms(expire + interval '12 hours'), 'source', source) ORDER BY nom) FROM jp_domaine), '[]'),
  'evenements', coalesce((SELECT jsonb_agg(jsonb_build_object('quand', jp_ms(quand), 'texte', texte, 'machine', machine) ORDER BY id DESC)
      FROM (SELECT * FROM jp_evenement ORDER BY id DESC LIMIT 200) e), '[]'))
FROM jp_parc p $$;
