-- Infra Room : tables et fonctions. Rejouable sans effet. Aucun nom ni adresse d'un site ici :
-- tout arrive par le scan, par l'installateur (jp_declarer) ou par l'ecran (jp_ecrire).
-- Aucune cle ni mot de passe dans ces tables : ils vont dans le coffre de n8n.
CREATE TABLE IF NOT EXISTS jp_parc (
  id        int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  nom       text NOT NULL DEFAULT '' CHECK (length(nom) <= 40),
  version   text NOT NULL DEFAULT '0.1',
  detecte   jsonb NOT NULL DEFAULT '{}',
  acces     jsonb NOT NULL DEFAULT '{}',
  scan_le   timestamptz
);
INSERT INTO jp_parc (id) VALUES (1) ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS jp_box (
  id        int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  nom       text NOT NULL,
  modele    text NOT NULL DEFAULT '',
  reconnue  boolean NOT NULL DEFAULT false,
  nomme     boolean NOT NULL DEFAULT false,
  ip        text NOT NULL DEFAULT '',
  vu_le     timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS jp_machine (
  id          text PRIMARY KEY,
  nom         text NOT NULL CHECK (length(nom) BETWEEN 1 AND 60),
  modele      text NOT NULL DEFAULT '',
  role        text NOT NULL DEFAULT '' CHECK (role IN ('', 'ordinateur', 'serveur')),
  os          text NOT NULL DEFAULT '',
  version     text NOT NULL DEFAULT '',
  hote        boolean NOT NULL DEFAULT false,
  a_la_main   boolean NOT NULL DEFAULT false,
  en_ligne    boolean NOT NULL DEFAULT false,
  sans_mesure boolean NOT NULL DEFAULT false,
  liens       jsonb NOT NULL DEFAULT '[]',
  cree_le     timestamptz NOT NULL DEFAULT now(),
  vu_le       timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS jp_machine_un_seul_hote ON jp_machine (hote) WHERE hote;
CREATE TABLE IF NOT EXISTS jp_service (
  id        text PRIMARY KEY,
  nom       text NOT NULL CHECK (length(nom) BETWEEN 1 AND 60),
  machine   text REFERENCES jp_machine (id) ON DELETE CASCADE,
  usage     text NOT NULL DEFAULT '',
  prix      text NOT NULL DEFAULT '' CHECK (prix IN ('', 'gratuit', 'payant')),
  type      text NOT NULL CHECK (type IN ('conteneur', 'hors', 'enligne')),
  etat      text NOT NULL DEFAULT 'marche' CHECK (etat IN ('marche', 'arrete')),
  a_la_main boolean NOT NULL DEFAULT false,
  url       text NOT NULL DEFAULT '' CHECK (url = '' OR url ~* '^https?://'),
  groupe    text NOT NULL DEFAULT '',
  nouveau   boolean NOT NULL DEFAULT false,
  cree_le   timestamptz NOT NULL DEFAULT now(),
  vu_le     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS jp_service_machine ON jp_service (machine);
CREATE TABLE IF NOT EXISTS jp_domaine (
  nom       text PRIMARY KEY CHECK (length(nom) BETWEEN 1 AND 80),
  cible     text NOT NULL DEFAULT '',
  bureau    text NOT NULL DEFAULT '',
  expire    date,
  source    text NOT NULL DEFAULT 'main',
  cree_le   timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS jp_evenement (
  id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  quand     timestamptz NOT NULL DEFAULT now(),
  texte     text NOT NULL,
  machine   text NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS jp_evenement_quand ON jp_evenement (quand DESC);
CREATE TABLE IF NOT EXISTS jp_internet (
  quand     timestamptz PRIMARY KEY DEFAULT now(),
  ok        boolean NOT NULL,
  ms        int
);

CREATE OR REPLACE FUNCTION jp_ms(t timestamptz) RETURNS bigint LANGUAGE sql IMMUTABLE AS
$$ SELECT (extract(epoch FROM t) * 1000)::bigint $$;

-- Tout ce que l'ecran affiche, en un seul objet.
CREATE OR REPLACE FUNCTION jp_etat() RETURNS jsonb LANGUAGE sql STABLE AS $$
SELECT jsonb_build_object(
  'nom', p.nom, 'version', p.version, 'detecte', p.detecte, 'acces', p.acces, 'scan', jp_ms(p.scan_le),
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

-- Ce que l'installateur constate sur la machine de Spark (rejouable : l'usage choisi a l'ecran est garde).
CREATE OR REPLACE FUNCTION jp_declarer(d jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE a jp_machine;
BEGIN
  SELECT * INTO a FROM jp_machine WHERE hote;
  INSERT INTO jp_machine (id, nom, modele, role, os, version, hote, en_ligne, liens)
  VALUES ('spark', d->>'nom', coalesce(d->>'modele', ''), 'serveur', coalesce(d->>'os', ''), coalesce(d->>'version', ''), true, true, coalesce(d->'liens', '[]'))
  ON CONFLICT (id) DO UPDATE SET nom = excluded.nom, modele = excluded.modele, os = excluded.os, version = excluded.version, liens = excluded.liens, vu_le = now();
  IF a.id IS NOT NULL AND a.version <> coalesce(d->>'version', '') THEN
    INSERT INTO jp_evenement (texte, machine) VALUES (format('%s : %s %s → %s', d->>'nom', d->>'os', a.version, d->>'version'), 'spark');
  END IF;
  UPDATE jp_parc SET detecte = coalesce(d->'detecte', '{}'), version = coalesce(d->>'appli', version);
END $$;

-- Resultat d'un scan : { internet: {ok, ms}, box: {ip, nom, modele, reconnue} | null, conteneurs: [{nom, usage, ok}] }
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
  UPDATE jp_parc SET scan_le = now();
  DELETE FROM jp_internet WHERE quand < now() - interval '30 days';
  DELETE FROM jp_evenement WHERE quand < now() - interval '1 year';
  RETURN jp_etat();
END $$;

-- Ce que l'ecran a le droit d'ecrire. Toute autre action est refusee.
CREATE OR REPLACE FUNCTION jp_ecrire(d jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE act text := coalesce(d->>'action', ''); n text := btrim(coalesce(d->>'nom', '')); i text := coalesce(d->>'id', ''); k text; t text;
BEGIN
  IF act IN ('nom', 'box', 'machine', 'service', 'domaine') AND (n = '' OR length(n) > 40 + 40 * (act = 'domaine')::int) THEN RETURN jsonb_build_object('erreur', 'Nom vide ou trop long'); END IF;
  CASE act
  WHEN 'nom' THEN UPDATE jp_parc SET nom = n;
  WHEN 'box' THEN UPDATE jp_box SET nom = n, nomme = true;
  WHEN 'role' THEN UPDATE jp_machine SET role = coalesce(d->>'role', '') WHERE id = i; IF NOT FOUND THEN RETURN jsonb_build_object('erreur', 'Machine introuvable'); END IF;
  WHEN 'preciser' THEN
    UPDATE jp_service SET usage = left(coalesce(d->>'usage', usage), 60), prix = coalesce(d->>'prix', prix),
      nouveau = nouveau AND NOT (coalesce(d->>'usage', usage) <> '' AND coalesce(d->>'prix', prix) <> '') WHERE id = i;
    IF NOT FOUND THEN RETURN jsonb_build_object('erreur', 'Outil introuvable'); END IF;
  WHEN 'machine' THEN
    k := 'main-' || gen_random_uuid();
    INSERT INTO jp_machine (id, nom, modele, role, os, version, a_la_main, liens) VALUES (k, n, left(btrim(coalesce(d->>'modele', '')), 40), coalesce(d->>'role', ''),
      left(coalesce(d->>'os', ''), 20), left(btrim(coalesce(d->>'version', '')), 30), true, jsonb_build_array(jsonb_build_object('net', left(coalesce(d->>'reseau', 'Autre réseau'), 30), 'ip', left(btrim(coalesce(d->>'ip', '')), 60))));
    INSERT INTO jp_evenement (texte, machine) VALUES (n || ' ajoutée à la main', k);
  WHEN 'service' THEN
    INSERT INTO jp_service (id, nom, machine, usage, prix, type, a_la_main, url) VALUES ('main-' || gen_random_uuid(), n, CASE WHEN d->>'type' = 'hors' THEN d->>'machine' END,
      left(coalesce(d->>'usage', ''), 60), coalesce(d->>'prix', ''), CASE WHEN d->>'type' = 'hors' THEN 'hors' ELSE 'enligne' END, true,
      CASE WHEN d->>'url' ~* '^https?://' THEN left(d->>'url', 300) ELSE '' END);
  WHEN 'domaine' THEN
    INSERT INTO jp_domaine (nom, cible, bureau, expire) VALUES (lower(n), left(btrim(coalesce(d->>'cible', '')), 60), left(btrim(coalesce(d->>'bureau', '')), 60), nullif(d->>'expire', '')::date)
    ON CONFLICT (nom) DO UPDATE SET cible = excluded.cible, bureau = excluded.bureau, expire = excluded.expire;
  WHEN 'retirer' THEN -- seulement ce qui a ete ajoute a la main
    CASE d->>'quoi'
    WHEN 'machine' THEN DELETE FROM jp_machine WHERE id = i AND a_la_main RETURNING nom INTO t;
    WHEN 'service' THEN DELETE FROM jp_service WHERE id = i AND a_la_main RETURNING nom INTO t;
    WHEN 'domaine' THEN DELETE FROM jp_domaine WHERE nom = i AND source = 'main' RETURNING nom INTO t;
    ELSE NULL; END CASE;
    IF t IS NULL THEN RETURN jsonb_build_object('erreur', 'Rien à retirer'); END IF;
    INSERT INTO jp_evenement (texte) VALUES (t || ' retiré de la carte');
  ELSE RETURN jsonb_build_object('erreur', 'Action inconnue');
  END CASE;
  RETURN jp_etat();
EXCEPTION WHEN check_violation OR foreign_key_violation OR invalid_datetime_format OR datetime_field_overflow THEN
  RETURN jsonb_build_object('erreur', 'Valeur refusée');
END $$;
