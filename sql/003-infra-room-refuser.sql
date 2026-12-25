-- Infra Room : dire non a une connexion. Rejouable sans effet. Un refus se change a tout moment depuis « Connexions ».
CREATE OR REPLACE FUNCTION jp_refuser(service text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF service NOT IN ('Tailscale', 'NetBird', 'Cloudflare', 'Coolify', 'Box') THEN RETURN jsonb_build_object('erreur', 'Connexion inconnue'); END IF;
  -- Une connexion deja reliee se retire, elle ne se refuse pas : sa cle doit aussi etre effacee.
  UPDATE jp_parc SET acces = acces || jsonb_build_object(service, 'non') WHERE coalesce(acces->>service, '') NOT IN ('oui', 'refusee');
  RETURN jp_etat();
END $$;
