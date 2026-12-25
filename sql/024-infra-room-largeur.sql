-- Infra Room : une case de la carte garde aussi sa largeur, [x, y, largeur]. Rejouable sans effet.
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
  WHEN 'placer' THEN -- la place des cases sur la carte, et leur largeur si elle a ete changee ; une case qui n'existe plus est oubliee
    IF jsonb_typeof(d->'places') IS DISTINCT FROM 'object' OR EXISTS (SELECT FROM jsonb_each(d->'places') e
      WHERE NOT (length(e.key) <= 80 AND e.value @? 'strict $ ? (@.type() == "array" && (@.size() == 2 || @.size() == 3))' AND NOT e.value @? 'strict $[*] ? (@.type() != "number" || @ < 0 || @ > 20000)' AND (jsonb_array_length(e.value) = 2 OR (e.value->>2)::numeric BETWEEN 200 AND 900)))
    THEN RETURN jsonb_build_object('erreur', 'Place refusée'); END IF;
    UPDATE jp_parc SET disposition = (SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}') FROM jsonb_each(disposition || (d->'places')) e
      WHERE e.key IN ('hub', 'nuage', 'internet', 'mobiles') OR e.key LIKE 'slot-%' OR EXISTS (SELECT FROM jp_machine m WHERE m.id = e.key));
  WHEN 'ranger' THEN UPDATE jp_parc SET disposition = '{}';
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
