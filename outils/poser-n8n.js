// Infra Room : pose le compte, le coffre et les workflows dans n8n. S'execute dans le conteneur n8n, lance par installer.sh.
// Tout arrive par l'entree standard et rien de secret ne s'affiche. La sortie : une ligne JSON, lue par installer.sh.
let entree = ''; process.stdin.on('data', x => { entree += x; }).on('end', () => principal(JSON.parse(entree)).catch(e => { console.error('Arrêt : ' + e.message); process.exit(1); }));
const B = 'http://127.0.0.1:5678', navigateur = 'infra-room-installation';
let cookie = '', cle = '';
const appel = async (methode, chemin, corps) => {
  const h = { 'content-type': 'application/json', 'browser-id': navigateur }; if (chemin.startsWith('/api/')) h['X-N8N-API-KEY'] = cle; else if (cookie) h.cookie = cookie;
  const r = await fetch(B + chemin, { method: methode, headers: h, body: corps === undefined ? undefined : JSON.stringify(corps), signal: AbortSignal.timeout(30000) });
  const c = r.headers.getSetCookie().find(x => x.startsWith('n8n-auth=')); if (c) cookie = c.split(';')[0];
  const t = await r.text(); let j = {}; try { j = JSON.parse(t); } catch (e) { /* reponse sans JSON */ }
  return { code: r.status, j };
};
const bon = async (quoi, ...a) => { const r = await appel(...a); if (r.code < 200 || r.code > 299) throw new Error(`${quoi} (n8n répond ${r.code}${r.j.message ? ' : ' + r.j.message : ''})`); return r.j; };
const principal = async d => {
  // 1. Le compte : cree s'il n'y en a pas, sinon on y entre.
  const neuf = (await bon('n8n ne répond pas', 'GET', '/rest/settings')).data.userManagement.showSetupOnFirstLoad;
  if (neuf) await bon('le compte n\'a pas pu être créé', 'POST', '/rest/owner/setup', { email: d.courriel, password: d.motdepasse, firstName: 'Infra', lastName: 'Room' });
  else { const r = await appel('POST', '/rest/login', { emailOrLdapLoginId: d.courriel, password: d.motdepasse }); if (r.code !== 200) throw new Error(r.code === 401 ? 'n8n refuse cette adresse ou ce mot de passe' : `n8n répond ${r.code}`); }
  // 2. Une cle le temps de l'installation, effacee a la fin quoi qu'il arrive.
  const creer = async (label, scopes, dureeS) => (await bon(`la clé « ${label} » n'a pas pu être créée`, 'POST', '/rest/api-keys', { label, scopes, expiresAt: dureeS ? Math.floor(Date.now() / 1000) + dureeS : null })).data;
  const passage = await creer('Infra Room - installation ' + Date.now(), ['credential:create', 'credential:update', 'workflow:create', 'workflow:read', 'workflow:list', 'workflow:update', 'workflow:activate', 'workflow:deactivate'], 3600); cle = passage.rawApiKey;
  try {
    // 3. Les cases du coffre, vides. Leur forme vient du modele Caddy, seul endroit ou elle est ecrite. Une case deja remplie n'est jamais touchee.
    const ids = { ...d.ids }, faits = [], poser = async (nom, corps) => { if (!ids[nom]) { ids[nom] = (await bon(`la case ${nom} n'a pas pu être créée`, 'POST', '/api/v1/credentials', corps)).id; faits.push(nom); } };
    const pg = (name, user, password) => ({ name, type: 'postgres', data: { host: 'postgres', port: 5432, database: 'spark', user, password, ssl: 'disable', allowUnauthorizedCerts: false, sshTunnel: false } });
    await poser('RO', pg('spark-app-ro', 'app_ro', d.ro)); await poser('RW', pg('spark-app-rw', 'app_rw', d.rw));
    await poser('FREEBOX_CA', { name: 'Infra Room - certificat Freebox', type: 'httpSslAuth', data: { ca: d.freebox } });
    for (const [, nomme, corps, marque] of d.caddy.matchAll(/handle @(\w+) \{\s*request_body \{\s*set `([^`]*)`\s*\}\s*import coffre_infra_room @([A-Z]+)@/g)) {
      if (!nomme.startsWith('vider')) continue; const { name, type, data } = JSON.parse(corps.replace(/\\([{}])/g, '$1')); await poser(marque, { name, type, data });
    }
    // 4. Les workflows : crees, ou remis a jour s'ils portent deja ce nom.
    const la = []; let suite = ''; do { const p = await bon('la liste des workflows ne se lit pas', 'GET', `/api/v1/workflows?limit=100${suite && '&cursor=' + suite}`); la.push(...p.data); suite = p.nextCursor || ''; } while (suite);
    for (const brut of d.workflows) {
      const w = JSON.parse(JSON.stringify(brut).replace(/@([A-Z_]+)@/g, (t, k) => { if (!ids[k]) throw new Error('case inconnue ' + k); return ids[k]; }));
      const memes = la.filter(x => x.name === w.name); if (memes.length > 1) throw new Error(`deux workflows s'appellent « ${w.name} »`);
      let id = memes[0]?.id; const c = { name: w.name, nodes: w.nodes, connections: w.connections, settings: w.settings };
      if (id) { await bon(`« ${w.name} » ne s'arrête pas`, 'POST', `/api/v1/workflows/${id}/deactivate`); await bon(`« ${w.name} » ne se met pas à jour`, 'PUT', `/api/v1/workflows/${id}`, c); }
      else id = (await bon(`« ${w.name} » n'a pas pu être créé`, 'POST', '/api/v1/workflows', c)).id;
      await bon(`« ${w.name} » ne démarre pas`, 'POST', `/api/v1/workflows/${id}/activate`);
    }
    // 5. La cle avec laquelle l'ecran range tes cles dans le coffre : elle ne sait que modifier une case.
    const coffre = d.coffre ? '' : (await creer('Infra Room - coffre', ['credential:update'])).rawApiKey;
    console.log(JSON.stringify({ ids, coffre, neuf, cases: faits.length, workflows: d.workflows.length }));
  } finally { await appel('DELETE', '/rest/api-keys/' + passage.id); }
};
