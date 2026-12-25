-- Infra Room : machines lues dans Tailscale. Rejouable sans effet. Aucune cle ici : elles vont dans le coffre de n8n.
ALTER TABLE jp_machine DROP CONSTRAINT IF EXISTS jp_machine_role_check;
ALTER TABLE jp_machine ADD CONSTRAINT jp_machine_role_check CHECK (role IN ('', 'ordinateur', 'serveur', 'mobile'));
ALTER TABLE jp_machine ADD COLUMN IF NOT EXISTS ref_tailscale text UNIQUE;

-- d = { appareils: [{ref, nom, os, ip, enLigne, vu}] } | { refus: true } | { muet: true }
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
      INSERT INTO jp_machine (id, ref_tailscale, nom, os, role, en_ligne, liens, vu_le)
      VALUES ('ts-' || (c->>'ref'), c->>'ref', left(c->>'nom', 60), left(coalesce(c->>'os', ''), 20),
        CASE WHEN c->>'os' IN ('iOS', 'Android') THEN 'mobile' ELSE '' END, coalesce((c->>'enLigne')::boolean, false), jsonb_build_array(l), coalesce((c->>'vu')::timestamptz, now()));
      IF deja THEN INSERT INTO jp_evenement (texte, machine) VALUES (left(c->>'nom', 60) || ' trouvée par Tailscale', 'ts-' || (c->>'ref')); END IF;
    ELSE
      IF m.role = 'serveur' AND NOT m.hote AND m.en_ligne <> coalesce((c->>'enLigne')::boolean, false) THEN
        INSERT INTO jp_evenement (texte, machine) VALUES (m.nom || CASE WHEN m.en_ligne THEN ' ne répond plus dans Tailscale' ELSE ' est de retour dans Tailscale' END, m.id);
      END IF;
      SELECT coalesce(jsonb_agg(x), '[]') INTO reste FROM jsonb_array_elements(m.liens) x WHERE x->>'net' <> 'tailscale' AND NOT (m.hote AND x->>'net' = 'local');
      UPDATE jp_machine SET ref_tailscale = c->>'ref', liens = jsonb_build_array(l) || reste,
        nom = CASE WHEN hote THEN nom ELSE left(c->>'nom', 60) END, os = CASE WHEN hote THEN os ELSE left(coalesce(c->>'os', ''), 20) END,
        en_ligne = hote OR coalesce((c->>'enLigne')::boolean, false), vu_le = CASE WHEN hote THEN vu_le ELSE coalesce((c->>'vu')::timestamptz, now()) END WHERE id = m.id;
    END IF;
  END LOOP;
  FOR m IN SELECT * FROM jp_machine WHERE ref_tailscale IS NOT NULL AND ref_tailscale <> ALL (refs) LOOP
    INSERT INTO jp_evenement (texte, machine) VALUES (m.nom || ' n''est plus dans Tailscale', CASE WHEN m.hote THEN m.id ELSE '' END);
    PERFORM jp_sans_tailscale(m.id);
  END LOOP;
  UPDATE jp_parc SET acces = acces || '{"Tailscale": "oui"}';
  IF relier THEN INSERT INTO jp_evenement (texte) VALUES (format('Tailscale relié : %s machine%s trouvée%s', n, CASE WHEN n > 1 THEN 's' ELSE '' END, CASE WHEN n > 1 THEN 's' ELSE '' END)); END IF;
  RETURN jp_etat();
END $$;

-- Une machine quitte Tailscale : elle reste si autre chose la montre, sinon elle sort de la carte.
CREATE OR REPLACE FUNCTION jp_sans_tailscale(i text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  DELETE FROM jp_machine WHERE id = i AND NOT hote AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(liens) x WHERE x->>'net' <> 'tailscale');
  UPDATE jp_machine SET ref_tailscale = NULL, liens = CASE WHEN hote THEN liens ELSE (SELECT jsonb_agg(x) FROM jsonb_array_elements(liens) x WHERE x->>'net' <> 'tailscale') END WHERE id = i;
END $$;

CREATE OR REPLACE FUNCTION jp_delier(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service <> 'Tailscale' THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('infra-room-scan'));
  UPDATE jp_parc SET acces = acces - service;
  PERFORM jp_sans_tailscale(id) FROM jp_machine WHERE ref_tailscale IS NOT NULL;
  INSERT INTO jp_evenement (texte) VALUES ('Tailscale retiré');
  RETURN jp_etat();
END $$;
