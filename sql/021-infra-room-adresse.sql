-- Infra Room : Spark a son propre nom dans Tailscale ; il ne compte pas comme une machine. Rejouable sans effet.
ALTER TABLE jp_parc ADD COLUMN IF NOT EXISTS adresse text;

CREATE OR REPLACE FUNCTION jp_scan(d jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE b jp_box; s jp_service; c jsonb; av boolean; nt boolean := coalesce((d #>> '{internet,ok}')::boolean, false); h text; hn text; cle text; ids text[] := '{}';
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  SELECT id, nom INTO h, hn FROM jp_machine WHERE hote;
  SELECT ok INTO av FROM jp_internet ORDER BY quand DESC LIMIT 1;
  INSERT INTO jp_internet (quand, ok, ms) VALUES (clock_timestamp(), nt, (d #>> '{internet,ms}')::int);
  IF av IS NOT NULL AND av <> nt THEN INSERT INTO jp_evenement (texte) VALUES (CASE WHEN nt THEN 'Internet répond à nouveau' ELSE 'Internet ne répond plus' END); END IF;

  IF jsonb_typeof(d->'box') = 'object' THEN
    SELECT * INTO b FROM jp_box;
    IF b.id IS NULL THEN
      INSERT INTO jp_box (nom, modele, reconnue, ip) VALUES (d #>> '{box,nom}', coalesce(d #>> '{box,modele}', ''), coalesce((d #>> '{box,reconnue}')::boolean, false), coalesce(d #>> '{box,ip}', ''));
      INSERT INTO jp_evenement (texte) VALUES (format('Box trouvée : %s', d #>> '{box,nom}'));
    ELSE
      -- Une box non reconnue ce coup-ci n'efface pas un modele deja connu.
      IF coalesce((d #>> '{box,reconnue}')::boolean, false) AND b.modele <> coalesce(d #>> '{box,modele}', '') THEN
        INSERT INTO jp_evenement (texte) VALUES (format('La box a changé : %s → %s', b.nom, d #>> '{box,nom}'));
        UPDATE jp_box SET modele = d #>> '{box,modele}', reconnue = true, nom = CASE WHEN nomme THEN nom ELSE d #>> '{box,nom}' END;
      END IF;
      UPDATE jp_box SET ip = coalesce(nullif(d #>> '{box,ip}', ''), ip), vu_le = now();
    END IF;
  END IF;

  IF h IS NOT NULL THEN
    UPDATE jp_machine SET en_ligne = true, vu_le = now() WHERE id = h;
    FOR c IN SELECT * FROM jsonb_array_elements(coalesce(d->'conteneurs', '[]')) LOOP
      cle := 'spark-' || (c->>'nom'); s := NULL; ids := ids || cle;
      SELECT * INTO s FROM jp_service WHERE id = cle;
      IF s.id IS NULL THEN
        IF (c->>'ok')::boolean THEN -- jamais vu et muet : il n'est sans doute pas installe
          INSERT INTO jp_service (id, nom, machine, usage, prix, type, groupe) VALUES (cle, c->>'nom', h, coalesce(c->>'usage', ''), 'gratuit', 'conteneur', 'Spark');
          IF (SELECT scan_le FROM jp_parc) IS NOT NULL THEN INSERT INTO jp_evenement (texte, machine) VALUES (format('%s trouvé dans Spark sur %s', c->>'nom', hn), h); END IF;
        END IF;
      ELSE
        IF (s.etat = 'marche') <> (c->>'ok')::boolean THEN
          INSERT INTO jp_evenement (texte, machine) VALUES (format(CASE WHEN (c->>'ok')::boolean THEN '%s répond à nouveau sur %s' ELSE '%s ne répond plus sur %s' END, s.nom, hn), h);
        END IF;
        UPDATE jp_service SET etat = CASE WHEN (c->>'ok')::boolean THEN 'marche' ELSE 'arrete' END, vu_le = CASE WHEN (c->>'ok')::boolean THEN now() ELSE vu_le END WHERE id = cle;
      END IF;
    END LOOP;
    -- L'inventaire dit tout ce qui tourne : ce qui n'y est plus est arrete, puis quitte la carte apres 24 heures.
    IF coalesce((d->>'liste')::boolean, false) THEN
      FOR s IN UPDATE jp_service SET etat = 'arrete' WHERE id LIKE 'spark-%' AND NOT a_la_main AND id <> ALL (ids) AND etat = 'marche' RETURNING * LOOP
        INSERT INTO jp_evenement (texte, machine) VALUES (format('%s ne tourne plus dans Spark sur %s', s.nom, hn), h);
      END LOOP;
      DELETE FROM jp_service WHERE id LIKE 'spark-%' AND NOT a_la_main AND id <> ALL (ids) AND vu_le < now() - interval '24 hours';
    END IF;
  END IF;
  IF (SELECT scan_le FROM jp_parc) IS NULL THEN INSERT INTO jp_evenement (texte) VALUES ('Premier scan'); END IF;
  -- Le programme du tunnel dit lui-meme quelles adresses il recoit. Coupe : on garde la derniere liste, coupee.
  IF jsonb_typeof(d->'tunnel') = 'array' THEN
    UPDATE jp_parc SET tunnel = CASE WHEN jsonb_array_length(d->'tunnel') > 0 THEN jsonb_build_object('ok', true, 'hotes', d->'tunnel') END;
  ELSIF jsonb_typeof(d->'tunnel') = 'null' THEN UPDATE jp_parc SET tunnel = tunnel || '{"ok": false}' WHERE tunnel IS NOT NULL;
  END IF;
  UPDATE jp_parc SET scan_le = now(), adresse = coalesce(nullif(d->>'adresse', ''), adresse);
  DELETE FROM jp_internet WHERE quand < now() - interval '30 days';
  DELETE FROM jp_evenement WHERE quand < now() - interval '1 year';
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
    -- L'adresse de Spark lui-meme n'est pas une machine de plus : Spark est deja dessine dans la sienne.
    IF c->>'serveur' = 'true' AND c->>'nom' = (SELECT adresse FROM jp_parc) THEN DELETE FROM jp_machine WHERE ref_tailscale = c->>'ref' AND NOT hote; CONTINUE; END IF;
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
