-- Infra Room : reponses anormales de Cloudflare et des registres. Rejouable sans effet.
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
  -- Cloudflare repond mais ne montre plus rien : on le dit une fois, sans rien effacer.
  IF coalesce((d->>'vide')::boolean, false) THEN
    IF EXISTS (SELECT 1 FROM jp_domaine WHERE source = 'Cloudflare') AND NOT EXISTS (SELECT 1 FROM jp_evenement WHERE texte = 'Cloudflare ne montre plus aucun domaine' AND quand > now() - interval '1 day') THEN
      INSERT INTO jp_evenement (texte) VALUES ('Cloudflare ne montre plus aucun domaine');
    END IF;
    UPDATE jp_parc SET cloudflare_le = now();
  END IF;
  -- Liste vide ou reponse muette : on ne touche a rien plutot que de vider la liste. Une panne est relue au scan suivant.
  IF jsonb_typeof(d->'domaines') IS DISTINCT FROM 'array' OR jsonb_array_length(d->'domaines') = 0 THEN RETURN jp_etat(); END IF;
  FOR c IN SELECT * FROM jsonb_array_elements(d->'domaines') LOOP
    CONTINUE WHEN coalesce(c->>'nom', '') = '' OR length(c->>'nom') > 80;
    noms := noms || (c->>'nom'); x := NULL;
    SELECT * INTO x FROM jp_domaine WHERE nom = c->>'nom';
    IF x.nom IS NULL THEN
      n := n + 1;
      INSERT INTO jp_domaine (nom, cible, bureau, source) VALUES (c->>'nom', left(coalesce(c->>'cible', 'Pas encore lu'), 60), left(coalesce(c->>'bureau', ''), 60), 'Cloudflare');
      IF deja THEN INSERT INTO jp_evenement (texte) VALUES ((c->>'nom') || ' trouvé dans Cloudflare'); END IF;
    ELSE
      IF x.source = 'Cloudflare' AND c->>'cible' IS NOT NULL AND x.cible NOT IN (left(c->>'cible', 60), 'Pas encore lu') THEN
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

-- Reponse du registre public pour un domaine : { nom, bureau, expire }. Le registre fait foi pour un domaine
-- trouve ; pour un domaine ajoute a la main, il ne remplit que ce qui manque.
CREATE OR REPLACE FUNCTION jp_registre(l jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c jsonb; e date; b text;
BEGIN
  FOR c IN SELECT * FROM jsonb_array_elements(l) LOOP
    -- Une fiche illisible ne bloque pas les autres, et ne sera relue que le lendemain.
    BEGIN e := CASE WHEN c->>'expire' ~ '^20\d\d-\d\d-\d\d$' THEN (c->>'expire')::date END; EXCEPTION WHEN others THEN e := NULL; END;
    b := left(coalesce(c->>'bureau', ''), 60);
    UPDATE jp_domaine SET registre_le = now(), expire = CASE WHEN source = 'main' THEN coalesce(expire, e) ELSE coalesce(e, expire) END,
      bureau = CASE WHEN source = 'main' AND bureau <> '' OR b = '' THEN bureau ELSE b END WHERE nom = c->>'nom';
  END LOOP;
END $$;
