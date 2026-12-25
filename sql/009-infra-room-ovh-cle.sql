-- Infra Room : la cle OVH se cree en une page, il n'y a plus de politique a verifier. L'adresse commune d'OVH (redirect.ovh.net) est nommee. Rejouable sans effet.
CREATE OR REPLACE FUNCTION jp_domaines(service text, d jsonb, relier boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c jsonb; x jp_domaine; noms text[] := '{}'; deja boolean; cf boolean; n int := 0; t text;
BEGIN
  IF service NOT IN ('Cloudflare', 'OVH') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  deja := (SELECT coalesce(acces->>service, '') IN ('oui', 'refusee') FROM jp_parc);
  cf := (SELECT coalesce(acces->>'Cloudflare', '') = 'oui' FROM jp_parc);
  IF NOT deja AND NOT relier THEN RETURN jp_etat(); END IF; -- retire pendant la lecture
  IF coalesce((d->>'refus')::boolean, false) THEN
    IF (SELECT acces->>service FROM jp_parc) = 'oui' THEN
      UPDATE jp_parc SET acces = acces || jsonb_build_object(service, 'refusee');
      INSERT INTO jp_evenement (texte) VALUES (CASE WHEN d->>'droit' = 'true' THEN service || ' ne laisse plus lire tes domaines : crée une nouvelle clé' ELSE service || ' refuse la clé : relie-le à nouveau' END);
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
      CONTINUE WHEN service = 'OVH' AND cf AND (x.source = 'Cloudflare' OR x.source = 'main' AND coalesce(x.cible, '') NOT IN ('', 'Pas encore lu'));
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

UPDATE jp_domaine SET cible = 'OVH : attente ou redirection' WHERE cible = '213.186.33.5';
