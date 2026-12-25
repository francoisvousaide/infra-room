-- Infra Room : noms de domaine lus dans Cloudflare, dates lues dans le registre public. Rejouable sans effet.
-- Aucune cle ici : elles vont dans le coffre de n8n.
ALTER TABLE jp_parc ADD COLUMN IF NOT EXISTS cloudflare_le timestamptz;
ALTER TABLE jp_domaine ADD COLUMN IF NOT EXISTS absent_le timestamptz;
ALTER TABLE jp_domaine ADD COLUMN IF NOT EXISTS registre_le timestamptz;

CREATE OR REPLACE FUNCTION jp_etat() RETURNS jsonb LANGUAGE sql STABLE AS $$
SELECT jsonb_build_object(
  'nom', p.nom, 'version', p.version, 'detecte', p.detecte, 'acces', p.acces, 'scan', jp_ms(p.scan_le), 'cloudflare', jp_ms(p.cloudflare_le),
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

-- d = { domaines: [{nom, cible, bureau}], complet } | { refus: true } | { muet: true } ; cible null = pas pu lire ses adresses
CREATE OR REPLACE FUNCTION jp_cloudflare(d jsonb, relier boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; x jp_domaine; noms text[] := '{}'; deja boolean; n int := 0;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  deja := (SELECT coalesce(acces->>'Cloudflare', '') IN ('oui', 'refusee') FROM jp_parc);
  IF NOT deja AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    IF (SELECT acces->>'Cloudflare' FROM jp_parc) = 'oui' THEN
      UPDATE jp_parc SET acces = acces || '{"Cloudflare": "refusee"}';
      INSERT INTO jp_evenement (texte) VALUES ('Cloudflare refuse la clé : relie-le à nouveau');
    END IF;
    UPDATE jp_parc SET cloudflare_le = now();
    RETURN jp_etat();
  END IF;
  -- Liste vide ou reponse muette : on ne touche a rien plutot que de vider la liste.
  IF jsonb_typeof(d->'domaines') IS DISTINCT FROM 'array' OR jsonb_array_length(d->'domaines') = 0 THEN RETURN jp_etat(); END IF;
  FOR c IN SELECT * FROM jsonb_array_elements(d->'domaines') LOOP
    CONTINUE WHEN coalesce(c->>'nom', '') = '' OR length(c->>'nom') > 80;
    noms := noms || (c->>'nom'); x := NULL;
    SELECT * INTO x FROM jp_domaine WHERE nom = c->>'nom';
    IF x.nom IS NULL THEN
      n := n + 1;
      INSERT INTO jp_domaine (nom, cible, bureau, source) VALUES (c->>'nom', left(coalesce(c->>'cible', ''), 60), left(coalesce(c->>'bureau', ''), 60), 'Cloudflare');
      IF deja THEN INSERT INTO jp_evenement (texte) VALUES ((c->>'nom') || ' trouvé dans Cloudflare'); END IF;
    ELSE
      IF x.source = 'Cloudflare' AND c->>'cible' IS NOT NULL AND x.cible <> left(c->>'cible', 60) THEN
        INSERT INTO jp_evenement (texte) VALUES (left(format('%s pointe maintenant vers %s', x.nom, coalesce(nullif(c->>'cible', ''), 'nulle part')), 200));
      END IF;
      UPDATE jp_domaine SET cible = left(coalesce(c->>'cible', cible), 60), bureau = coalesce(nullif(bureau, ''), left(coalesce(c->>'bureau', ''), 60)), absent_le = NULL WHERE nom = x.nom;
    END IF;
  END LOOP;
  -- Une liste incomplete ne doit rien effacer ; un domaine absent ne sort qu'apres un jour.
  IF coalesce((d->>'complet')::boolean, false) THEN
    FOR x IN SELECT * FROM jp_domaine WHERE source = 'Cloudflare' AND nom <> ALL (noms) LOOP
      IF x.absent_le IS NULL THEN
        INSERT INTO jp_evenement (texte) VALUES (x.nom || ' n''est plus dans Cloudflare');
        UPDATE jp_domaine SET absent_le = now() WHERE nom = x.nom;
      ELSIF x.absent_le < now() - interval '1 day' THEN
        DELETE FROM jp_domaine WHERE nom = x.nom;
      END IF;
    END LOOP;
  END IF;
  UPDATE jp_parc SET acces = acces || '{"Cloudflare": "oui"}', cloudflare_le = now();
  IF relier THEN INSERT INTO jp_evenement (texte) VALUES (format('Cloudflare relié : %s domaine%s trouvé%s', n, CASE WHEN n > 1 THEN 's' ELSE '' END, CASE WHEN n > 1 THEN 's' ELSE '' END)); END IF;
  RETURN jp_etat();
END $$;

CREATE OR REPLACE FUNCTION jp_delier(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'Cloudflare') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  UPDATE jp_parc SET acces = acces - service;
  IF service = 'Tailscale' THEN PERFORM jp_sans_tailscale(id) FROM jp_machine WHERE ref_tailscale IS NOT NULL;
  ELSE DELETE FROM jp_domaine WHERE source = 'Cloudflare'; UPDATE jp_parc SET cloudflare_le = NULL; END IF;
  INSERT INTO jp_evenement (texte) VALUES (service || ' retiré');
  RETURN jp_etat();
END $$;

-- Reponse du registre public pour un domaine : { nom, bureau, expire }. Le registre fait foi pour un domaine
-- trouve ; pour un domaine ajoute a la main, il ne remplit que ce qui manque.
CREATE OR REPLACE FUNCTION jp_registre(l jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c jsonb; e date; b text;
BEGIN
  FOR c IN SELECT * FROM jsonb_array_elements(l) LOOP
    e := CASE WHEN c->>'expire' ~ '^20\d\d-\d\d-\d\d$' THEN (c->>'expire')::date END; b := left(coalesce(c->>'bureau', ''), 60);
    UPDATE jp_domaine SET registre_le = now(), expire = CASE WHEN source = 'main' THEN coalesce(expire, e) ELSE coalesce(e, expire) END,
      bureau = CASE WHEN source = 'main' AND bureau <> '' OR b = '' THEN bureau ELSE b END WHERE nom = c->>'nom';
  END LOOP;
END $$;
