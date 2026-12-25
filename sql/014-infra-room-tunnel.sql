-- Infra Room : adresses qui arrivent a ce Spark par le tunnel Cloudflare, dites par le tunnel lui-meme. Rejouable sans effet.
ALTER TABLE jp_parc ADD COLUMN IF NOT EXISTS tunnel jsonb;

CREATE OR REPLACE FUNCTION jp_scan(d jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE b jp_box; s jp_service; c jsonb; av boolean; nt boolean := coalesce((d #>> '{internet,ok}')::boolean, false); h text; hn text; cle text;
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
      cle := 'spark-' || (c->>'nom'); s := NULL;
      SELECT * INTO s FROM jp_service WHERE id = cle;
      IF s.id IS NULL THEN
        IF (c->>'ok')::boolean THEN -- jamais vu et muet : il n'est sans doute pas installe
          INSERT INTO jp_service (id, nom, machine, usage, prix, type, groupe) VALUES (cle, c->>'nom', h, coalesce(c->>'usage', ''), 'gratuit', 'conteneur', 'Spark');
        END IF;
      ELSE
        IF (s.etat = 'marche') <> (c->>'ok')::boolean THEN
          INSERT INTO jp_evenement (texte, machine) VALUES (format(CASE WHEN (c->>'ok')::boolean THEN '%s répond à nouveau sur %s' ELSE '%s ne répond plus sur %s' END, s.nom, hn), h);
        END IF;
        UPDATE jp_service SET etat = CASE WHEN (c->>'ok')::boolean THEN 'marche' ELSE 'arrete' END, vu_le = CASE WHEN (c->>'ok')::boolean THEN now() ELSE vu_le END WHERE id = cle;
      END IF;
    END LOOP;
  END IF;
  IF (SELECT scan_le FROM jp_parc) IS NULL THEN INSERT INTO jp_evenement (texte) VALUES ('Premier scan'); END IF;
  -- Le programme du tunnel dit lui-meme quelles adresses il recoit. Coupe : on garde la derniere liste, coupee.
  IF jsonb_typeof(d->'tunnel') = 'array' THEN
    UPDATE jp_parc SET tunnel = CASE WHEN jsonb_array_length(d->'tunnel') > 0 THEN jsonb_build_object('ok', true, 'hotes', d->'tunnel') END;
  ELSIF jsonb_typeof(d->'tunnel') = 'null' THEN UPDATE jp_parc SET tunnel = tunnel || '{"ok": false}' WHERE tunnel IS NOT NULL;
  END IF;
  UPDATE jp_parc SET scan_le = now();
  DELETE FROM jp_internet WHERE quand < now() - interval '30 days';
  DELETE FROM jp_evenement WHERE quand < now() - interval '1 year';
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
  'tunnel', p.tunnel, 'sauvegarde', NULL,
  'machines', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'modele', modele, 'role', role, 'os', os,
      'version', version, 'hote', hote, 'main', a_la_main, 'enLigne', en_ligne, 'sansMesure', sans_mesure, 'agent', false,
      'cont', hote, 'liens', liens, 'mesure', jp_ms(vu_le), 'absente', jp_ms(absente_le)) ORDER BY hote DESC, cree_le) FROM jp_machine), '[]'),
  'services', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'machine', coalesce(machine, ''), 'usage', usage,
      'prix', prix, 'type', type, 'etat', etat, 'source', CASE WHEN a_la_main THEN 'main' ELSE 'scan' END, 'url', url,
      'groupe', groupe, 'nouveau', nouveau) ORDER BY cree_le, nom) FROM jp_service), '[]'),
  'domaines', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'cible', cible, 'bureau', bureau,
      'expire', jp_ms(expire + interval '12 hours'), 'source', source) ORDER BY nom) FROM jp_domaine), '[]'),
  'evenements', coalesce((SELECT jsonb_agg(jsonb_build_object('quand', jp_ms(quand), 'texte', texte, 'machine', machine) ORDER BY id DESC)
      FROM (SELECT * FROM jp_evenement ORDER BY id DESC LIMIT 200) e), '[]'))
FROM jp_parc p $$;
