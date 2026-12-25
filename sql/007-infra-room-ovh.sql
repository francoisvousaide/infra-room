-- Infra Room : noms de domaine lus chez OVH. Meme lecture que Cloudflare. Rejouable sans effet.
-- Un domaine present aux deux endroits reste a Cloudflare, qui sait vers quoi pointent ses sous-domaines.
ALTER TABLE jp_parc ADD COLUMN IF NOT EXISTS ovh_le timestamptz;

CREATE OR REPLACE FUNCTION jp_etat() RETURNS jsonb LANGUAGE sql STABLE AS $$
SELECT jsonb_build_object(
  'nom', p.nom, 'version', p.version, 'detecte', p.detecte, 'acces', p.acces, 'scan', jp_ms(p.scan_le), 'cloudflare', jp_ms(p.cloudflare_le), 'ovh', jp_ms(p.ovh_le),
  'internet', (SELECT jsonb_build_object('ok', ok, 'ms', ms, 'quand', jp_ms(quand)) FROM jp_internet ORDER BY quand DESC LIMIT 1),
  'coupure', (SELECT jp_ms(max(quand)) FROM jp_internet WHERE NOT ok),
  'box', (SELECT jsonb_build_object('nom', nom, 'modele', modele, 'reconnue', reconnue, 'nomme', nomme, 'ip', ip) FROM jp_box),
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

-- d = { domaines: [{nom, cible, bureau}], complet } | { vide: true } | { refus: true } | { muet: true } ; cible null = pas pu la lire
CREATE OR REPLACE FUNCTION jp_domaines(service text, d jsonb, relier boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; x jp_domaine; noms text[] := '{}'; deja boolean; n int := 0; t text;
BEGIN
  IF service NOT IN ('Cloudflare', 'OVH') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  deja := (SELECT coalesce(acces->>service, '') IN ('oui', 'refusee') FROM jp_parc);
  IF NOT deja AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    IF (SELECT acces->>service FROM jp_parc) = 'oui' THEN
      UPDATE jp_parc SET acces = acces || jsonb_build_object(service, 'refusee');
      INSERT INTO jp_evenement (texte) VALUES (service || ' refuse la clé : relie-le à nouveau');
    END IF;
    PERFORM jp_domaines_lus(service); RETURN jp_etat();
  END IF;
  -- Le service repond mais ne montre plus rien : on le dit une fois, sans rien effacer.
  IF coalesce((d->>'vide')::boolean, false) THEN
    t := service || ' ne montre plus aucun domaine';
    IF EXISTS (SELECT 1 FROM jp_domaine WHERE source = service) AND NOT EXISTS (SELECT 1 FROM jp_evenement WHERE texte = t AND quand > now() - interval '1 day') THEN
      INSERT INTO jp_evenement (texte) VALUES (t);
    END IF;
    PERFORM jp_domaines_lus(service);
  END IF;
  -- Liste vide ou reponse muette : on ne touche a rien plutot que de vider la liste. Une panne est relue au scan suivant.
  IF jsonb_typeof(d->'domaines') IS DISTINCT FROM 'array' OR jsonb_array_length(d->'domaines') = 0 THEN RETURN jp_etat(); END IF;
  FOR c IN SELECT * FROM jsonb_array_elements(d->'domaines') LOOP
    CONTINUE WHEN coalesce(c->>'nom', '') = '' OR length(c->>'nom') > 80;
    noms := noms || (c->>'nom'); x := NULL;
    SELECT * INTO x FROM jp_domaine WHERE nom = c->>'nom';
    IF x.nom IS NULL THEN
      n := n + 1;
      INSERT INTO jp_domaine (nom, cible, bureau, source) VALUES (c->>'nom', left(coalesce(c->>'cible', 'Pas encore lu'), 60), left(coalesce(c->>'bureau', ''), 60), service);
      IF deja THEN INSERT INTO jp_evenement (texte) VALUES (format('%s trouvé dans %s', c->>'nom', service)); END IF;
    ELSE
      CONTINUE WHEN service = 'OVH' AND x.source = 'Cloudflare';
      IF x.source = service AND c->>'cible' IS NOT NULL AND x.cible NOT IN (left(c->>'cible', 60), 'Pas encore lu') THEN
        INSERT INTO jp_evenement (texte) VALUES (left(format('%s pointe maintenant vers %s', x.nom, coalesce(nullif(c->>'cible', ''), 'nulle part')), 200));
      END IF;
      UPDATE jp_domaine SET cible = left(coalesce(c->>'cible', cible), 60), bureau = coalesce(nullif(bureau, ''), left(coalesce(c->>'bureau', ''), 60)), absent_le = NULL,
        source = CASE WHEN x.source = 'main' THEN 'main' ELSE service END WHERE nom = x.nom;
    END IF;
  END LOOP;
  -- Une liste incomplete ne doit rien effacer ; un domaine absent ne sort qu'apres un jour.
  IF coalesce((d->>'complet')::boolean, false) THEN
    FOR x IN SELECT * FROM jp_domaine WHERE source = service AND nom <> ALL (noms) LOOP
      IF x.absent_le IS NULL THEN
        INSERT INTO jp_evenement (texte) VALUES (format('%s n''est plus dans %s', x.nom, service));
        UPDATE jp_domaine SET absent_le = now() WHERE nom = x.nom;
      ELSIF x.absent_le < now() - interval '1 day' THEN
        DELETE FROM jp_domaine WHERE nom = x.nom;
      END IF;
    END LOOP;
  END IF;
  UPDATE jp_parc SET acces = acces || jsonb_build_object(service, 'oui'); PERFORM jp_domaines_lus(service);
  IF relier THEN INSERT INTO jp_evenement (texte) VALUES (format('%s relié : %s domaine%s trouvé%s', service, n, CASE WHEN n > 1 THEN 's' ELSE '' END, CASE WHEN n > 1 THEN 's' ELSE '' END)); END IF;
  RETURN jp_etat();
END $$;

CREATE OR REPLACE FUNCTION jp_domaines_lus(service text) RETURNS void LANGUAGE sql AS $$
  UPDATE jp_parc SET cloudflare_le = CASE WHEN service = 'Cloudflare' THEN now() ELSE cloudflare_le END, ovh_le = CASE WHEN service = 'OVH' THEN now() ELSE ovh_le END;
$$;

CREATE OR REPLACE FUNCTION jp_cloudflare(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$ SELECT jp_domaines('Cloudflare', d, relier) $$;
CREATE OR REPLACE FUNCTION jp_ovh(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$ SELECT jp_domaines('OVH', d, relier) $$;

CREATE OR REPLACE FUNCTION jp_delier(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'Cloudflare', 'OVH') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  UPDATE jp_parc SET acces = acces - service;
  IF service = 'Tailscale' THEN PERFORM jp_sans_tailscale(id) FROM jp_machine WHERE ref_tailscale IS NOT NULL;
  ELSE
    DELETE FROM jp_domaine WHERE source = service;
    -- L'autre service peut connaitre les domaines qui viennent de partir : il est relu au prochain scan.
    UPDATE jp_parc SET cloudflare_le = NULL, ovh_le = NULL;
  END IF;
  INSERT INTO jp_evenement (texte) VALUES (service || ' retiré');
  RETURN jp_etat();
END $$;

CREATE OR REPLACE FUNCTION jp_refuser(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'NetBird', 'Cloudflare', 'OVH', 'Coolify', 'Box') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  -- Une connexion deja reliee se retire, elle ne se refuse pas : sa cle doit aussi etre effacee.
  UPDATE jp_parc SET acces = acces || jsonb_build_object(service, 'non') WHERE coalesce(acces->>service, '') NOT IN ('oui', 'refusee');
  RETURN jp_etat();
END $$;
