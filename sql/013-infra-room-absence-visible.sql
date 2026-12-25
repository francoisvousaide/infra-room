-- Infra Room : la carte sait qu'une machine n'est plus dans Tailscale des la premiere lecture. Rejouable sans effet.
CREATE OR REPLACE FUNCTION jp_etat() RETURNS jsonb LANGUAGE sql STABLE AS $$
SELECT jsonb_build_object(
  'nom', p.nom, 'version', p.version, 'detecte', p.detecte, 'acces', p.acces, 'scan', jp_ms(p.scan_le), 'cloudflare', jp_ms(p.cloudflare_le), 'ovh', jp_ms(p.ovh_le),
  'internet', (SELECT jsonb_build_object('ok', ok, 'ms', ms, 'quand', jp_ms(quand)) FROM jp_internet ORDER BY quand DESC LIMIT 1),
  'coupure', (SELECT jp_ms(max(quand)) FROM jp_internet WHERE NOT ok),
  'box', (SELECT jsonb_build_object('nom', nom, 'modele', modele, 'reconnue', reconnue, 'nomme', nomme, 'ip', ip,
      'ligne', ligne, 'connectee', connectee, 'descend', descend, 'monte', monte, 'recoit', recoit, 'envoie', envoie, 'droits', droits, 'lue', jp_ms(lue_le)) FROM jp_box),
  'appareils', coalesce((SELECT jsonb_agg(jsonb_build_object('nom', nom, 'type', type, 'marque', marque, 'ip', ip, 'actif', actif, 'vu', jp_ms(vu_le)) ORDER BY actif DESC, lower(nom)) FROM jp_appareil), '[]'),
  'sauvegarde', NULL,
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
