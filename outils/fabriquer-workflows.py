#!/usr/bin/env python3
"""Fabrique les workflows n8n d'Infra Room dans workflows/. @...@ : identifiants du coffre, poses a l'installation."""
import os
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import json,sys
RO={"postgres":{"id":"@RO@","name":"spark-app-ro"}}; RW={"postgres":{"id":"@RW@","name":"spark-app-rw"}}
REG={"executionOrder":"v1","saveDataSuccessExecution":"none","saveDataErrorExecution":"none","saveManualExecutions":False,"saveExecutionProgress":False}
# L'ecran attend 60 s : une liaison s'arrete avant, pour ne rien enregistrer apres que la cle a ete effacee.
REGLIER={**REG,"executionTimeout":45}; REGSCAN={**REG,"executionTimeout":120}
GARDE="""// Seule l'entree privee de Caddy presente ce nom ; un appel venu d'Internet en porte un autre.
const j = $input.first().json, h = j.headers;
if (h && h.host !== 'infra-room.prive') throw new Error('appel refuse');
"""
def n(i,name,typ,ver,p,**k): return {"id":f"jp{i}","name":name,"type":"n8n-nodes-base."+typ,"typeVersion":ver,"position":[i*220,0],"parameters":p,**k}
def hook(m,path): return n(0,"Webhook","webhook",2,{"httpMethod":m,"path":"infra-room/"+path,"responseMode":"lastNode","options":{}},webhookId="infra-room-"+path)
def pg(i,name,q,cred,params=None): return n(i,name,"postgres",2.6,{"operation":"executeQuery","query":q,"options":({"queryReplacement":params} if params else {})},credentials=cred)
def chaine(*l): return {a:{"main":[[{"node":b,"type":"main","index":0}]]} for a,b in zip(l,l[1:])}
W={}
W["etat"]={"name":"Infra Room - lire la carte","nodes":[hook("GET","etat"),n(1,"Garde","code",2,{"jsCode":GARDE+"return [{ json: { ok: true } }];"}),pg(2,"Lire","SELECT jp_etat() AS etat",RO)],"connections":chaine("Webhook","Garde","Lire"),"settings":REG}
W["ecrire"]={"name":"Infra Room - modifier la carte","nodes":[hook("POST","ecrire"),n(1,"Garde","code",2,{"jsCode":GARDE+"const s = JSON.stringify(j.body || {});\nif (s.length > 4000) throw new Error('trop long');\nreturn [{ json: { demande: s } }];"}),pg(2,"Ecrire","SELECT CASE WHEN $1::jsonb->>'action' = 'refuser' THEN jp_refuser($1::jsonb->>'service') ELSE jp_ecrire($1::jsonb) END AS etat",RW,"={{ [$json.demande] }}")],"connections":chaine("Webhook","Garde","Ecrire"),"settings":REG}
sondes=GARDE+"""// Un item = une adresse a essayer. Aucune adresse propre a un lieu : la Freebox repond a son nom partout,
// sinon on essaie les adresses habituelles des box.
const s = (quoi, url, plus = {}) => ({ json: { quoi, url, ...plus } });
return [
  // Ce qui est toujours la d'abord : chercher un programme absent (cloudflared sans tunnel) prend du temps et ferait rater les suivants.
  s('liste', 'http://inventaire:8080/services.json'),
  s('conteneur', 'http://n8n:5678/healthz/readiness', { nom: 'n8n', usage: 'Automatisation et données' }),
  s('conteneur', 'http://caddy/', { nom: 'Caddy', usage: 'Réseau et supervision' }),
  s('conteneur', 'http://beszel:8090/api/health', { nom: 'Beszel', usage: 'Réseau et supervision' }),
  s('internet', 'https://one.one.one.one/cdn-cgi/trace'),
  s('internet', 'https://www.wikipedia.org/'),
  ...['192.168.1.1', '192.168.1.254', '192.168.0.1', '192.168.0.254'].map(ip => s('box', `http://${ip}/`, { ip })),
  s('freebox', 'http://mafreebox.freebox.fr/api_version'),
  s('conteneur', 'http://cloudflared:2000/ready', { nom: 'cloudflared', usage: 'Réseau et supervision' }),
  s('tunnel', 'http://cloudflared:2000/config'),
];"""
tri="""// Le node precedent rend un item par item d'entree, dans l'ordre.
const q = $('Sondes').all().map(i => i.json), r = $input.all().map(i => i.json);
if (q.length !== r.length) throw new Error('reponses manquantes');
const code = i => Number(r[i].statusCode) || 0, vu = q.map((x, i) => ({ ...x, code: code(i), corps: r[i].data ?? r[i].body ?? '' }));
const internet = { ok: vu.some(x => x.quoi === 'internet' && x.code >= 200 && x.code < 400) };
let box = null;
const f = vu.find(x => x.quoi === 'freebox' && x.code === 200);
if (f) {
  let b = {}; try { b = typeof f.corps === 'string' ? (JSON.parse(f.corps) || {}) : (f.corps || {}); } catch (e) {}
  if (/^FreeboxServer/i.test(b.device_type || '')) {
    const ip = vu.filter(x => x.quoi === 'box' && x.code > 0).map(x => x.ip);
    box = { nom: 'Freebox', modele: String(b.box_model_name || b.device_name || '').replace(/[^\\p{L}\\p{N} ().,_-]/gu, '').slice(0, 60), reconnue: true, ip: ip.length === 1 ? ip[0] : '' };
  }
}
if (!box) { const g = vu.find(x => x.quoi === 'box' && x.code > 0); if (g) box = { nom: 'Box', modele: '', reconnue: false, ip: g.ip }; }
let conteneurs = vu.filter(x => x.quoi === 'conteneur').map(x => ({ nom: x.nom, usage: x.usage, ok: x.nom === 'Caddy' ? x.code > 0 : x.code === 200 }));
conteneurs.push({ nom: 'Postgres', usage: 'Automatisation et données', ok: true }); // la requete suivante passe par lui
// La liste vient de l'inventaire de Spark : tout ce qui y tourne, connu ou non. Sans elle (ou sans n8n dedans), on s'en tient aux noms connus.
let liste = false, adresse = '';
try {
  const g = vu.find(x => x.quoi === 'liste' && x.code === 200), inv = typeof g.corps === 'string' ? JSON.parse(g.corps) : g.corps, l = [...new Set(inv.services.map(x => String(x).toLowerCase()).filter(x => /^[a-z0-9][a-z0-9_-]{0,39}$/.test(x)))].slice(0, 60);
  if (l.includes('n8n')) {
    liste = true; adresse = /^[a-z0-9][a-z0-9-]{0,59}$/.test(inv.adresse || '') ? inv.adresse : '';
    conteneurs = l.map(x => conteneurs.find(c => c.nom.toLowerCase() === x) || { nom: x[0].toUpperCase() + x.slice(1).replace(/[_-]/g, ' '), usage: ['inventaire', 'tailscale'].includes(x) ? 'Réseau et supervision' : '', ok: true });
  }
} catch (e) {}
// Les adresses que le tunnel amene ici : seulement leurs noms. Coupe : null. Reponse illisible : rien, la base ne change pas.
let tunnel = (conteneurs.find(x => x.nom === 'cloudflared') || {}).ok ? undefined : null;
const g = vu.find(x => x.quoi === 'tunnel' && x.code === 200);
if (g && tunnel !== null) try {
  const l = (typeof g.corps === 'string' ? JSON.parse(g.corps) : g.corps).config.ingress;
  if (Array.isArray(l)) tunnel = [...new Set(l.map(x => String((x && x.hostname) || '').toLowerCase()).filter(x => /^[a-z0-9*][a-z0-9.*_-]{2,99}$/.test(x)))].slice(0, 40);
} catch (e) {}
return [{ json: { releve: JSON.stringify({ internet, box, conteneurs, tunnel, liste, adresse }) } }];"""
sonder=n(2,"Sonder","httpRequest",4.2,{"url":"={{ $json.url }}","options":{"timeout":4000,"redirect":{"redirect":{"followRedirects":False}},"response":{"response":{"fullResponse":True,"neverError":True,"responseFormat":"text"}}}},onError="continueRegularOutput")
sch=n(0,"Toutes les 5 minutes","scheduleTrigger",1.2,{"rule":{"interval":[{"field":"minutes","minutesInterval":5}]}}); sch["id"]="jp9"; sch["position"]=[0,200]
c=chaine("Webhook","Sondes","Sonder","Trier","Enregistrer"); c["Toutes les 5 minutes"]={"main":[[{"node":"Sondes","type":"main","index":0}]]}
W["scan"]={"name":"Infra Room - scanner","nodes":[hook("POST","scan"),sch,n(1,"Sondes","code",2,{"jsCode":sondes}),sonder,n(3,"Trier","code",2,{"jsCode":tri}),pg(4,"Enregistrer","SELECT jp_scan($1::jsonb) AS etat",RW,"={{ [$json.releve] }}")],"connections":c,"settings":REGSCAN}
# ---------- Tailscale ----------
TS="https://api.tailscale.com"
APPAREILS="""const OS = { macos: 'macOS', linux: 'Linux', windows: 'Windows', ios: 'iOS', android: 'Android' };
const propre = (t, n) => String(t || '').replace(/[^\\p{L}\\p{N} ().,_-]/gu, '').slice(0, n);
// Adresses publiques vues par Tailscale : elles servent a savoir si un serveur est ailleurs, et chez qui. Elles ne sont pas gardees.
const publiques = a => (((a.clientConnectivity || {}).endpoints) || []).map(x => String(x).match(/^(\\d+\\.\\d+\\.\\d+\\.\\d+):/)).filter(Boolean).map(x => x[1]).filter(x => !/^(0|10|127|169\\.254|192\\.168|172\\.(1[6-9]|2\\d|3[01])|100\\.(6[4-9]|[7-9]\\d|1[01]\\d|12[0-7]))\\./.test(x));
// Le nom affiche est celui regle sur l'ordinateur (hostname) quand il s'agit du meme nom que dans Tailscale ; sinon le nom Tailscale. Meme regle pour toutes les machines.
const lettres = s => String(s || '').toLowerCase().replace(/[^a-z0-9]/g, '');
const vraiNom = a => { const t = String(a.name || a.hostname || '').split('.')[0], h = String(a.hostname || '').replace(/\\.(local|home|lan)$/i, ''); return h && lettres(h) === lettres(t) ? h : t; };
const etiquetee = a => Array.isArray(a.tags) && a.tags.length > 0;
// Seulement les machines du parc : ni celles qu'un tiers partage, ni celles qui attendent une approbation.
const appareils = l => { const parc = (Array.isArray(l) ? l : []).filter(a => a && !a.isExternal && a.authorized !== false), ici = new Set(parc.filter(a => !etiquetee(a) && !/linux/i.test(a.os)).flatMap(publiques));
  const seule = a => publiques(a).every(x => !parc.some(b => b !== a && publiques(b).includes(x)));
  return parc.map(a => {
  // Une machine etiquetee n'est a aucune personne : c'est un serveur. Distant : il ne partage son adresse publique avec aucun appareil.
  // Sans etiquette, une machine Linux seule derriere son adresse est sans doute un serveur loue : l'annuaire le confirme ensuite (chezQui).
  const p = publiques(a), serveur = etiquetee(a), linux = /linux/i.test(a.os), lieu = !p.length ? serveur ? {} : { distant: false } : serveur ? ici.size ? { distant: !p.some(x => ici.has(x)) } : {} : { distant: linux && ici.size > 0 && seule(a) };
  const t = new Date(a.lastSeen || NaN);
  return { publique: p[0] || '', ref: String(a.nodeId || a.id || '').replace(/[^A-Za-z0-9]/g, '').slice(0, 40), nom: propre(vraiNom(a), 60),
    os: OS[String(a.os || '').toLowerCase()] || propre(a.os, 20), ip: (Array.isArray(a.addresses) ? a.addresses : []).find(x => /^[0-9.]{7,15}$/.test(x)) || '',
    enLigne: a.connectedToControl === true, serveur, ...lieu, ...(isNaN(t) ? {} : { vu: t.toISOString() }) };
}).filter(a => a.ref && a.nom); };
"""
rep={"timeout":8000,"redirect":{"redirect":{"followRedirects":False}},"response":{"response":{"fullResponse":True,"neverError":True}}}
si=lambda i,nom,test: n(i,nom,"if",2.2,{"conditions":{"options":{"version":2,"leftValue":"","caseSensitive":True,"typeValidation":"strict"},"combinator":"and","conditions":[{"id":"c1","leftValue":test,"rightValue":"","operator":{"type":"boolean","operation":"true","singleValue":True}}]},"options":{}})
def lire(i): return {**n(i,"Lire Tailscale","httpRequest",4.2,{"url":TS+"/api/v2/tailnet/-/devices?fields=all","authentication":"genericCredentialType","genericAuthType":"oAuth2Api","options":rep},credentials={"oAuth2Api":{"id":"@TAILSCALE@","name":"Infra Room - Tailscale"}},onError="continueRegularOutput")}
trits=APPAREILS+"""let c = Number($json.statusCode) || 0;
if (!c && $json.error && $json.error.code === 'EAUTH') c = 401; // cle revoquee : refusee au renouvellement du jeton
// Sans jeton, n8n rend « OperationalError » sans dire pourquoi : si Tailscale repond, c'est la cle qu'il refuse. Toute autre erreur est une panne.
if (!c && $json.error && $json.error.name === 'OperationalError') {
  try { const t = await this.helpers.httpRequest({ method: 'POST', url: '"""+TS+"""/api/v2/oauth/token', timeout: 6000, returnFullResponse: true, ignoreHttpStatusErrors: true }); if (t.statusCode === 401) c = 401; } catch (e) {}
}
const l = c === 200 ? appareils($json.body && $json.body.devices) : [];
// Chez qui est loue un serveur distant : l'annuaire public d'Internet dit a quelle entreprise appartient son adresse. Aucune liste ici.
// Seule cette adresse est demandee, et elle n'est pas gardee. Pour une machine sans etiquette, celle de la maison l'est aussi, afin de comparer.
const texte = async n => { const r = await this.helpers.httpRequest({ url: `https://cloudflare-dns.com/dns-query?name=${n}&type=TXT`, headers: { accept: 'application/dns-json' }, json: true, timeout: 4000 }), d = typeof r === 'string' ? JSON.parse(r) : r; return String(((d.Answer || []).find(x => x.type === 16) || {}).data || '').replace(/"/g, ''); };
const chezQui = async ip => {
  const as = (await texte(ip.split('.').reverse().join('.') + '.origin.asn.cymru.com')).match(/^(\\d{1,10})\\b/); if (!as) return null;
  let n = (await texte(`AS${as[1]}.asn.cymru.com`)).split('|').pop().trim().replace(/, [A-Z]{2}$/, ''); const i = n.indexOf(' - '); if (i > 0) n = n.slice(i + 3);
  const forme = /[,.]?\\s+(inc|llc|ltd|limited|gmbh|sas|sasu|sarl|s\\.?a\\.?s?|ag|bv|b\\.v|se|corp|corporation|co|oy|ab|srl|spa|plc|kg)\\.?$/i; // « OVH SAS » s'ecrit OVH
  return { as: as[1], nom: propre(n.replace(forme, '').replace(forme, ''), 40).trim() };
};
const doute = l.some(a => a.distant && !a.serveur), chez = new Map();
const demander = [...new Set(l.filter(a => a.publique && (a.distant || (doute && a.os !== 'Linux'))).sort((a, b) => !!b.distant - !!a.distant).map(a => a.publique))].slice(0, 15);
await Promise.all(demander.map(async ip => { try { chez.set(ip, await chezQui(ip)); } catch (e) {} }));
const maison = new Set(l.filter(a => !a.distant && a.os !== 'Linux' && chez.get(a.publique)).map(a => chez.get(a.publique).as));
l.filter(a => a.distant).forEach(a => {
  const h = chez.get(a.publique); if (h && h.nom) a.hebergeur = h.nom;
  if (!a.serveur && (!h || maison.has(h.as))) { a.distant = false; delete a.hebergeur; } // meme operateur que la maison, ou inconnu : rien ne dit que c'est un serveur loue
});
l.forEach(a => { delete a.publique; });
return [{ json: { releve: JSON.stringify(c === 401 || c === 403 ? { refus: true, code: c } : c === 200 ? { appareils: l } : { muet: true }) } }];"""
# Relier : la cle est deja dans le coffre, l'ecran l'y a rangee par Caddy. Ce workflow ne la recoit jamais.
RELIER="""SELECT CASE WHEN $1::jsonb->>'code' = '403' THEN jsonb_build_object('erreur', 'Il manque à cette clé le droit de lire tes machines')
  WHEN $1::jsonb->>'refus' = 'true' THEN jsonb_build_object('erreur', 'Tailscale refuse cette clé. Vérifie les deux valeurs')
  WHEN $1::jsonb->>'muet' = 'true' THEN jsonb_build_object('erreur', 'Tailscale ne répond pas. Réessaie dans un instant')
  WHEN $1::jsonb->'appareils' = '[]' THEN jsonb_build_object('erreur', 'Tailscale ne montre aucune machine avec cette clé')
  ELSE jp_tailscale($1::jsonb, true) END AS etat"""
c=chaine("Webhook","Garde","Retirer ?"); c["Retirer ?"]={"main":[[{"node":"Oublier","type":"main","index":0}],[{"node":"Lire Tailscale","type":"main","index":0}]]}; c.update(chaine("Lire Tailscale","Trier Tailscale","Enregistrer"))
W["relier"]={"name":"Infra Room - relier Tailscale","nodes":[hook("POST","relier"),n(1,"Garde","code",2,{"jsCode":GARDE+"const b = j.body || {};\nif (b.service !== 'Tailscale') throw new Error('connexion inconnue');\nreturn [{ json: { retirer: b.retirer === true } }];"}),si(2,"Retirer ?","={{ $json.retirer }}"),
  {**pg(3,"Oublier","SELECT jp_delier('Tailscale') AS etat",RW),"id":"jp8","position":[660,-200]},lire(4),n(5,"Trier Tailscale","code",2,{"jsCode":trits}),pg(6,"Enregistrer",RELIER,RW,"={{ [$json.releve] }}")],"connections":c,"settings":REGLIER}
# Le scan lit ensuite Tailscale, seulement s'il est relie.
w=W["scan"]; w["nodes"]+=[si(5,"Tailscale relie ?","={{ ['oui', 'refusee'].includes($json.etat.acces.Tailscale) }}"),lire(6),n(7,"Trier Tailscale","code",2,{"jsCode":trits}),pg(8,"Enregistrer Tailscale","SELECT jp_tailscale($1::jsonb) AS etat",RW,"={{ [$json.releve] }}"),{**n(6,"Fin","code",2,{"jsCode":"return [{ json: { etat: $json.etat } }];"}),"id":"jp10","position":[1320,200]}]
w["connections"].update(chaine("Enregistrer","Tailscale relie ?","Lire Tailscale","Trier Tailscale","Enregistrer Tailscale")); w["connections"]["Tailscale relie ?"]["main"].append([{"node":"Fin","type":"main","index":0}])
# ---------- Cloudflare ----------
CF="https://api.cloudflare.com/client/v4"
cred={"httpBearerAuth":{"id":"@CLOUDFLARE@","name":"Infra Room - Cloudflare"}}
def cf(i,nom,url): return {**n(i,nom,"httpRequest",4.2,{"url":url,"authentication":"genericCredentialType","genericAuthType":"httpBearerAuth","options":rep},credentials=cred,onError="continueRegularOutput")}
# Quatre pages de 50 domaines ; au dela, la lecture est dite incomplete et rien ne sort de la liste.
PAGES="return [1, 2, 3, 4].map(p => ({ json: { url: `"+CF+"/zones?per_page=50&page=${p}&order=name` } }));"
ZONES="""// Une cle fausse, un droit absent et une panne ne se disent pas pareil : seule une vraie reponse de Cloudflare compte comme un refus.
const r = $input.all().map(i => i.json), corps = x => (x.body && typeof x.body === 'object' ? x.body : {});
const refus = r.some(x => [400, 401, 403].includes(Number(x.statusCode)) && corps(x).success === false);
const bon = !refus && r.length === 4 && r.every(x => Number(x.statusCode) === 200 && corps(x).success === true && Array.isArray(corps(x).result));
const vues = new Set(), zones = [];
if (bon) for (const x of r) for (const z of corps(x).result) {
  const nom = String(z.name || '').toLowerCase();
  if (/^[0-9a-f]{32}$/.test(z.id) && /^[^\\s<>"'\\/]{3,80}$/.test(nom) && !vues.has(nom)) { vues.add(nom); zones.push({ id: z.id, nom, bureau: String(z.original_registrar || '').replace(/[^\\p{L}\\p{N} ().,&_-]/gu, '').slice(0, 60) }); }
}
const total = bon ? Number((corps(r[0]).result_info || {}).total_count) : 0;
const etat = refus ? 'refus' : bon ? 'bon' : 'muet', complet = bon && total === zones.length;
// Sans domaine a lire, l'appel suivant demande seulement si la cle est active.
return zones.length ? zones.map(z => ({ json: { etat, complet, ...z, url: `"""+CF+"""/zones/${z.id}/dns_records?per_page=500` } })) : [{ json: { etat, complet, url: '"""+CF+"""/user/tokens/verify' } }];"""
CHEZ="""const CHEZ = [[/\\.cfargotunnel\\.com$/, 'Tunnel Cloudflare'], [/\\.pages\\.dev$/, 'Cloudflare Pages'], [/\\.workers\\.dev$/, 'Cloudflare Workers'], [/\\.vercel(-dns(-\\d+)?)?\\.(com|app)$|^76\\.76\\.21\\.\\d+$/, 'Vercel'], [/\\.netlify\\.(app|com)$/, 'Netlify'], [/\\.github\\.io$/, 'GitHub Pages'], [/^213\\.186\\.33\\.5$/, 'OVH : attente ou redirection']];
const chez = v => { const c = String(v || '').toLowerCase().replace(/\\.$/, ''), t = CHEZ.find(x => x[0].test(c)); return t ? t[1] : c.replace(/[^\\p{L}\\p{N}.:_-]/gu, '').slice(0, 40); };
"""
CIBLES="""const z = $('Trier zones').all().map(i => i.json), r = $input.all().map(i => i.json), etat = z[0].etat;
if (z.length !== r.length) throw new Error('reponses manquantes');
"""+CHEZ+"""const pluriel = n => `${n} sous-domaine${n > 1 ? 's' : ''}`;
// Vers quoi pointe un domaine : son adresse nue, sinon www, sinon la destination la plus frequente de ses sous-domaines.
const cible = (nom, l) => {
  const a = l.filter(x => x && ['A', 'AAAA', 'CNAME'].includes(x.type) && x.content), de = n => a.find(x => String(x.name).toLowerCase() === n);
  const p = de(nom) || de('www.' + nom); if (p) return chez(p.content);
  const c = {}; a.filter(x => !/(^|\\.)_/.test(String(x.name))).forEach(x => { const k = chez(x.content); c[k] = (c[k] || 0) + 1; });
  const m = Object.entries(c).sort((x, y) => y[1] - x[1])[0]; return m ? `${m[0]} (${pluriel(m[1])})` : '';
};
const lu = x => Number(x.statusCode) === 200 && x.body && x.body.success === true;
let d;
if (etat === 'refus') d = { refus: true, active: lu(r[0]) };
else if (etat !== 'bon') d = { muet: true };
else if (!z[0].id) d = { domaines: [], complet: false, vide: true };
else if (r.every(x => [401, 403].includes(Number(x.statusCode)))) d = { refus: true, dns: true };
else d = { complet: z[0].complet, domaines: z.map((x, i) => ({ nom: x.nom, bureau: x.bureau, cible: lu(r[i]) && Array.isArray(r[i].body.result) ? cible(x.nom, r[i].body.result) : null })) };
return [{ json: { releve: JSON.stringify(d) } }];"""
RELIERCF="""SELECT CASE WHEN $1::jsonb->>'dns' = 'true' THEN jsonb_build_object('erreur', 'Il manque à cette clé le droit « DNS Read »')
  WHEN $1::jsonb->>'active' = 'true' THEN jsonb_build_object('erreur', 'Il manque à cette clé le droit « Zone Read »')
  WHEN $1::jsonb->>'refus' = 'true' THEN jsonb_build_object('erreur', 'Cloudflare refuse cette clé. Vérifie-la')
  WHEN $1::jsonb->>'muet' = 'true' THEN jsonb_build_object('erreur', 'Cloudflare ne répond pas. Réessaie dans un instant')
  WHEN $1::jsonb->'domaines' = '[]' THEN jsonb_build_object('erreur', 'Cloudflare ne montre aucun domaine avec cette clé')
  ELSE jp_cloudflare($1::jsonb, true) END AS etat"""
def lecture(i,sql): return [n(i,"Pages","code",2,{"jsCode":PAGES}),cf(i+1,"Lire les domaines","={{ $json.url }}"),n(i+2,"Trier zones","code",2,{"jsCode":ZONES}),cf(i+3,"Lire les adresses","={{ $json.url }}"),n(i+4,"Trier Cloudflare","code",2,{"jsCode":CIBLES}),pg(i+5,"Enregistrer Cloudflare",sql,RW,"={{ [$json.releve] }}")]
SUITE=("Pages","Lire les domaines","Trier zones","Lire les adresses","Trier Cloudflare","Enregistrer Cloudflare")
c=chaine("Webhook","Garde","Retirer ?"); c["Retirer ?"]={"main":[[{"node":"Oublier","type":"main","index":0}],[{"node":"Pages","type":"main","index":0}]]}; c.update(chaine(*SUITE))
W["relier-cloudflare"]={"name":"Infra Room - relier Cloudflare","nodes":[hook("POST","relier-cloudflare"),n(1,"Garde","code",2,{"jsCode":GARDE+"return [{ json: { retirer: (j.body || {}).retirer === true } }];"}),si(2,"Retirer ?","={{ $json.retirer }}"),{**pg(3,"Oublier","SELECT jp_delier('Cloudflare') AS etat",RW),"id":"jp20","position":[660,-200]}]+lecture(4,RELIERCF),"connections":c,"settings":REGLIER}
# Dans le scan : une fois par heure, ou quand la personne demande un scan.
w=W["scan"]; x=lecture(10,"SELECT jp_cloudflare($1::jsonb) AS etat")
for k in x: k["id"]="cf"+k["id"]
w["nodes"]+=[{**si(9,"Cloudflare relie ?","={{ ['oui', 'refusee'].includes($json.etat.acces.Cloudflare) && ($('Webhook').isExecuted || Date.now() - ($json.etat.cloudflare || 0) > 3500000) }}"),"id":"cf0"}]+x
f=next(k for k in w["nodes"] if k["name"]=="Fin"); f["position"]=[2200,200]
w["connections"]["Tailscale relie ?"]["main"][1]=[{"node":"Cloudflare relie ?","type":"main","index":0}]
w["connections"].update(chaine("Enregistrer Tailscale","Cloudflare relie ?")); w["connections"].update(chaine(*SUITE))
w["connections"]["Cloudflare relie ?"]={"main":[[{"node":"Pages","type":"main","index":0}],[{"node":"Fin","type":"main","index":0}]]}
# ---------- OVH ----------
# Un seul droit : voir la liste des domaines. Vers quoi ils pointent se lit dans l'annuaire public (DNS), la date dans le registre public.
OVH="https://eu.api.ovh.com/v1/domain"; DNS="https://cloudflare-dns.com/dns-query"
def ovh(i): return {**n(i,"Lire OVH","httpRequest",4.2,{"url":OVH,"authentication":"genericCredentialType","genericAuthType":"httpTemplatedCustomAuth","options":rep},credentials={"httpTemplatedCustomAuth":{"id":"@OVH@","name":"Infra Room - OVH"}},onError="continueRegularOutput")}
OVHTRI="""const c = Number($json.statusCode) || 0, b = $json.body;
// La signature demandee par OVH est calculee dans le coffre de n8n : ce workflow ne voit jamais la cle. OVH dit en clair ce qui ne va pas.
const ovh = !!(b && typeof b === 'object' && b.class), dit = ovh ? String(b.message || '') : '', l = c === 200 && Array.isArray(b) ? b : null;
const tous = [...new Set((l || []).map(x => String(x).toLowerCase()).filter(x => /^[^\\s<>"'\\/?&#%]{3,80}$/.test(x)))], noms = tous.slice(0, 100);
const non = ovh && [400, 401, 403].includes(c), etat = l ? 'bon' : !non || /time/i.test(dit) ? 'muet' : /granted/i.test(dit) ? 'droit' : 'cle', complet = !!l && noms.length === l.length;
const dns = x => `"""+DNS+"""?type=A&name=${encodeURIComponent(x)}`;
return noms.length ? noms.flatMap(nom => [{ json: { etat, complet, nom, url: dns('www.' + nom) } }, { json: { etat, complet, nom, url: dns(nom) } }]) : [{ json: { etat, complet, url: dns('example.com') } }];"""
OVHCIBLES="""const z = $('Trier OVH').all().map(i => i.json), r = $input.all().map(i => i.json), etat = z[0].etat;
if (z.length !== r.length) throw new Error('reponses manquantes');
"""+CHEZ+"""
// L'annuaire public dit ou mene un nom : la liste de ses etapes, null s'il n'a pas repondu.
const suite = x => { try { const f = JSON.parse(x.data ?? x.body); return Number(x.statusCode) === 200 && [0, 3].includes(f.Status) ? (Array.isArray(f.Answer) ? f.Answer : []).filter(a => a && [1, 5].includes(a.type)).sort((a, b) => b.type - a.type || (a.type === 1 ? String(a.data).localeCompare(String(b.data)) : 0)).map(a => chez(a.data)) : null; } catch (e) { return null; } };
const connus = CHEZ.map(x => x[1]), cible = (www, nu) => {
  if (!www || !nu) return null;
  const t = [...www, ...nu].find(x => connus.includes(x)); return t || nu[0] || www[0] || 'Pas de site à son adresse principale';
};
let d;
if (etat === 'cle' || etat === 'droit') d = { refus: true, droit: etat === 'droit' };
else if (etat !== 'bon') d = { muet: true };
else if (!z[0].nom) d = { domaines: [], complet: false, vide: true };
else { d = { complet: z[0].complet, domaines: [] }; for (let i = 0; i < z.length; i += 2) d.domaines.push({ nom: z[i].nom, bureau: 'OVH', cible: cible(suite(r[i]), suite(r[i + 1])) }); }
return [{ json: { releve: JSON.stringify(d) } }];"""
RELIEROVH="""SELECT CASE WHEN $1::jsonb->>'droit' = 'true' THEN jsonb_build_object('erreur', 'OVH accepte cette clé, mais elle n''a pas le droit de voir tes domaines. Recrée-la avec le lien, sans changer les droits')
  WHEN $1::jsonb->>'refus' = 'true' THEN jsonb_build_object('erreur', 'OVH refuse cette clé. Vérifie les trois valeurs')
  WHEN $1::jsonb->>'muet' = 'true' THEN jsonb_build_object('erreur', 'OVH ne répond pas. Réessaie dans un instant')
  WHEN $1::jsonb->'domaines' = '[]' THEN jsonb_build_object('erreur', 'OVH ne montre aucun domaine sur ce compte')
  ELSE jp_ovh($1::jsonb, true) END AS etat"""
def lectureovh(i,sql): return [ovh(i),n(i+1,"Trier OVH","code",2,{"jsCode":OVHTRI}),
  n(i+2,"Annuaire","httpRequest",4.2,{"url":"={{ $json.url }}","sendHeaders":True,"headerParameters":{"parameters":[{"name":"Accept","value":"application/dns-json"}]},"options":{"timeout":6000,"batching":{"batch":{"batchSize":20,"batchInterval":250}},"redirect":{"redirect":{"followRedirects":False}},"response":{"response":{"fullResponse":True,"neverError":True,"responseFormat":"text"}}}},onError="continueRegularOutput"),
  n(i+3,"Trier annuaire","code",2,{"jsCode":OVHCIBLES}),pg(i+4,"Enregistrer OVH",sql,RW,"={{ [$json.releve] }}")]
SUITEOVH=("Lire OVH","Trier OVH","Annuaire","Trier annuaire","Enregistrer OVH")
c=chaine("Webhook","Garde","Retirer ?"); c["Retirer ?"]={"main":[[{"node":"Oublier","type":"main","index":0}],[{"node":"Lire OVH","type":"main","index":0}]]}; c.update(chaine(*SUITEOVH))
W["relier-ovh"]={"name":"Infra Room - relier OVH","nodes":[hook("POST","relier-ovh"),n(1,"Garde","code",2,{"jsCode":GARDE+"return [{ json: { retirer: (j.body || {}).retirer === true } }];"}),si(2,"Retirer ?","={{ $json.retirer }}"),{**pg(3,"Oublier","SELECT jp_delier('OVH') AS etat",RW),"id":"jp20","position":[660,-200]}]+lectureovh(4,RELIEROVH),"connections":c,"settings":REGLIER}
# Dans le scan, apres Cloudflare et au meme rythme.
w=W["scan"]; x=lectureovh(17,"SELECT jp_ovh($1::jsonb) AS etat")
for k in x: k["id"]="ovh"+k["id"]
w["nodes"]+=[{**si(16,"OVH relie ?","={{ ['oui', 'refusee'].includes($json.etat.acces.OVH) && ($('Webhook').isExecuted || Date.now() - ($json.etat.ovh || 0) > 3500000) }}"),"id":"ovh0"}]+x
f=next(k for k in w["nodes"] if k["name"]=="Fin"); f["position"]=[3740,200]
w["connections"]["Cloudflare relie ?"]["main"][1]=[{"node":"OVH relie ?","type":"main","index":0}]
w["connections"].update(chaine("Enregistrer Cloudflare","OVH relie ?")); w["connections"].update(chaine(*SUITEOVH))
w["connections"]["OVH relie ?"]={"main":[[{"node":"Lire OVH","type":"main","index":0}],[{"node":"Fin","type":"main","index":0}]]}
# ---------- Freebox ----------
# La cle donnee par la box ne circule jamais : n8n s'en sert dans son coffre pour signer un defi, et recoit un laissez-passer de quelques minutes, rendu a la fin.
# En https, avec les certificats racine publics de Free (case « Infra Room - certificat Freebox »).
FBX="https://mafreebox.freebox.fr/api/v8/"
def fbx(i,name,chemin,**p): return n(i,name,"httpRequest",4.2,{"url":FBX+chemin,"provideSslCertificates":True,**p,"options":{**rep,"timeout":6000}},credentials={"httpSslAuth":{"id":"@FREEBOX_CA@","name":"Infra Room - certificat Freebox"}},onError="continueRegularOutput")
PASSE={"sendHeaders":True,"headerParameters":{"parameters":[{"name":"X-Fbx-App-Auth","value":"={{ $('Session').first().json.body?.result?.session_token || 'aucun' }}"}]}}
FBXTRI="""// Lecture seule. L'adresse Internet de la box, que la reponse contient, n'est pas reprise.
const lu = nom => { if (!$(nom).isExecuted) return null; const x = $(nom).first().json, b = x.body; return Number(x.statusCode) === 200 && b && b.success === true ? b.result : null; };
const propre = (t, n) => [...String(t ?? '').replace(/[^\\p{L}\\p{N} ().,'_-]/gu, '').trim()].slice(0, n).join(''), entier = v => Number.isFinite(Number(v)) && Number(v) >= 0 && Number(v) < 1e15 ? Math.round(Number(v)) : null;
// Sans defi signe, la session n'est pas demandee : c'est une panne, jamais un refus.
const s = $('Session').isExecuted ? $('Session').first().json : {}, dit = (s.body && s.body.error_code) || '', session = lu('Session');
let d;
if (!session) d = ['invalid_token', 'pending_token', 'apps_denied'].includes(dit) ? { refus: true, dit } : { muet: true };
else {
  const l = lu('Ligne'), h = lu('Appareils');
  if (!l || !Array.isArray(h)) d = { muet: true };
  else {
    const appareils = h.filter(a => a && a.id).slice(0, 300).map(a => {
      const ips = (Array.isArray(a.l3connectivities) ? a.l3connectivities : []).filter(x => x && x.af === 'ipv4' && /^[0-9.]{7,15}$/.test(x.addr || '')), ip = ips.find(x => x.active) || ips[0];
      return { ref: String(a.id).slice(0, 80), nom: propre(a.primary_name, 60), type: /^[a-z_]{2,30}$/.test(a.host_type || '') ? a.host_type : '', marque: propre(a.vendor_name, 60), ip: ip ? ip.addr : '', actif: a.active === true, vu: entier(a.last_activity) || null };
    });
    d = { complet: h.length <= 300, appareils, droits: Object.entries(session.permissions || {}).filter(([k, v]) => v === true && /^[a-z_]{2,20}$/.test(k)).map(([k]) => k),
      ligne: { ok: l.state === 'up', type: /^[a-z0-9]{2,20}$/.test(l.media || '') ? l.media : '', descend: entier(l.bandwidth_down), monte: entier(l.bandwidth_up), recoit: entier(l.rate_down), envoie: entier(l.rate_up) } };
  }
}
return [{ json: { releve: JSON.stringify(d) } }];"""
RELIERBOX="""SELECT CASE WHEN $1::jsonb->>'dit' = 'apps_denied' THEN jsonb_build_object('erreur', 'Ta box refuse toutes les applications. Autorise-les dans Freebox OS, « Gestion des accès »')
  WHEN $1::jsonb->>'refus' = 'true' THEN jsonb_build_object('erreur', 'La box refuse cet accès. Refais la demande')
  WHEN $1::jsonb->>'muet' = 'true' THEN jsonb_build_object('erreur', 'La box ne répond pas. Réessaie dans un instant')
  ELSE jp_freebox($1::jsonb, true) END AS etat"""
SUITEFBX={**chaine("Defi","Signer","Signe ?"),"Signe ?":{"main":[[{"node":"Session","type":"main","index":0}],[{"node":"Trier box","type":"main","index":0}]]},**chaine("Session","Ouverte ?"),"Ouverte ?":{"main":[[{"node":"Ligne","type":"main","index":0}],[{"node":"Trier box","type":"main","index":0}]]},**chaine("Ligne","Appareils","Rendre","Trier box","Enregistrer box")} # refusee : rien d'autre n'est demande, la box compte les erreurs
def lecturebox(i,sql): return [fbx(i,"Defi","login/"),
  n(i+1,"Signer","crypto",2,{"action":"hmac","binaryData":False,"type":"SHA1","value":"={{ $json.body?.result?.challenge || 'aucun' }}","dataPropertyName":"signe","encoding":"hex"},credentials={"crypto":{"id":"@FREEBOX@","name":"Infra Room - Freebox"}},onError="continueRegularOutput"),
  si(i+2,"Signe ?","={{ !!$json.signe && !!$('Defi').first().json.body?.result?.challenge }}"),
  fbx(i+3,"Session","login/session/",method="POST",sendBody=True,contentType="json",specifyBody="keypair",bodyParameters={"parameters":[{"name":"app_id","value":"fr.infra-room"},{"name":"password","value":"={{ $json.signe || 'aucun' }}"}]}),
  si(i+4,"Ouverte ?","={{ !!$json.body?.result?.session_token }}"),
  fbx(i+5,"Ligne","connection/",**PASSE),fbx(i+6,"Appareils","lan/browser/pub/",**PASSE),fbx(i+7,"Rendre","login/logout/",method="POST",**PASSE),
  n(i+8,"Trier box","code",2,{"jsCode":FBXTRI}),pg(i+9,"Enregistrer box",sql,RW,"={{ [$json.releve] }}")]
c=chaine("Webhook","Garde","Retirer ?"); c["Retirer ?"]={"main":[[{"node":"Oublier","type":"main","index":0}],[{"node":"Defi","type":"main","index":0}]]}; c.update(SUITEFBX)
W["relier-box"]={"name":"Infra Room - relier la box","nodes":[hook("POST","relier-box"),n(1,"Garde","code",2,{"jsCode":GARDE+"return [{ json: { retirer: (j.body || {}).retirer === true } }];"}),si(2,"Retirer ?","={{ $json.retirer }}"),{**pg(3,"Oublier","SELECT jp_delier('Box') AS etat",RW),"id":"jp20","position":[660,-200]}]+lecturebox(4,RELIERBOX),"connections":c,"settings":REGLIER}
# Dans le scan, en dernier, a chaque passage : la box est a cote.
w=W["scan"]; x=lecturebox(24,"SELECT jp_freebox($1::jsonb) AS etat")
for k in x: k["id"]="fbx"+k["id"]
w["nodes"]+=[{**si(23,"Box reliee ?","={{ ['oui', 'refusee'].includes($json.etat.acces.Box) }}"),"id":"fbx0"}]+x
f=next(k for k in w["nodes"] if k["name"]=="Fin"); f["position"]=[7480,200]
w["connections"]["OVH relie ?"]["main"][1]=[{"node":"Box reliee ?","type":"main","index":0}]
w["connections"].update(chaine("Enregistrer OVH","Box reliee ?")); w["connections"].update(SUITEFBX)
w["connections"]["Box reliee ?"]={"main":[[{"node":"Defi","type":"main","index":0}],[{"node":"Fin","type":"main","index":0}]]}
# ---------- Coolify ----------
# Coolify se trouve seul : il repond « OK » sur le port 8000 d'un serveur du reseau prive. Tout passe par Tailscale, qui chiffre.
# La cle ne peut servir qu'a cette adresse : c'est ecrit dans le coffre au moment ou elle y est rangee.
COOLCRED={"httpBearerAuth":{"id":"@COOLIFY@","name":"Infra Room - Coolify"}}
def cool(i,nom): return {**n(i,nom,"httpRequest",4.2,{"url":"={{ $json.url }}","authentication":"genericCredentialType","genericAuthType":"httpBearerAuth","options":rep},credentials=COOLCRED,onError="continueRegularOutput")}
COOLVU="""const etat = $input.first().json.etat, prive = /^100\\.(6[4-9]|[7-9]\\d|1[01]\\d|12[0-7])\\.\\d{1,3}\\.\\d{1,3}$/;
const l = etat.machines.filter(m => m.enLigne && !m.hote && m.role === 'serveur').map(m => ({ machine: m.id, adresse: (m.liens.find(x => x.net === 'tailscale') || {}).ip })).filter(m => prive.test(m.adresse || '')).slice(0, 10);
const r = await Promise.all(l.map(async m => { try { const x = await this.helpers.httpRequest({ url: `http://${m.adresse}:8000/api/health`, timeout: 4000, returnFullResponse: true, ignoreHttpStatusErrors: true, disableFollowRedirect: true }); return x.statusCode === 200 && String(x.body).trim() === 'OK' ? m : null; } catch (e) { return null; } }));
// Deja connu : on garde le meme s'il repond encore.
const connu = r.find(m => m && etat.coolify && m.machine === etat.coolify.machine);
return [{ json: { vu: JSON.stringify(connu || r.find(Boolean) || {}) } }];"""
BASEC="const a = ETAT.coolify, base = `http://${a ? a.adresse : '127.0.0.1'}:8000/api/v1`;\n"
# Une cle qui peut modifier est refusee. Essais sans effet : ces adresses visent un serveur qui n'existe pas, et Coolify verifie le droit avant tout.
COOLDROITS="const ETAT = $input.first().json.etat;\n"+BASEC+"return ['servers/aucun/validate', 'services/aucun/start', 'servers/aucun/registries'].map(x => ({ json: { url: `${base}/${x}` } }));"
COOLSERVEURS="const ETAT = @ETAT@;\n"+BASEC+"return [{ json: { url: `${base}/servers` } }];"
COOLTRI1="const ETAT = @ETAT@;\n"+BASEC+"""const c = Number($json.statusCode) || 0, dit = String(($json.body && $json.body.message) || '');
const sans = d => [{ json: { d, url: `${base}/version` } }];
if (c === 401) return sans({ refus: true });
if (c === 403) return sans(/disabled/i.test(dit) ? { eteinte: true } : /not allowed/i.test(dit) ? { adresse: true } : { refus: true, droit: true });
if (c !== 200 || !Array.isArray($json.body)) return sans({ muet: true });
// Le serveur ou Coolify est installe s'appelle « host.docker.internal » ; un autre se reconnait a son adresse privee.
const l = $json.body.filter(s => s && /^[A-Za-z0-9-]{8,40}$/.test(s.uuid || '')).map(s => ({ uuid: s.uuid, machine: /^(host\\.docker\\.internal|localhost|127\\.0\\.0\\.1)$/.test(s.ip) ? a.machine : (ETAT.machines.find(m => m.liens.some(x => x.ip === s.ip)) || {}).id })).filter(s => s.machine).slice(0, 10);
return l.length ? l.map(s => ({ json: { machine: s.machine, url: `${base}/servers/${s.uuid}/resources` } })) : sans({ conteneurs: [], complet: false });"""
COOLTRI2="const ETAT = @ETAT@;\n"+BASEC+"""const q = $('Trier serveurs').all().map(i => i.json), r = $input.all().map(i => i.json);
if (q.length !== r.length) throw new Error('reponses manquantes');
const sans = (d, seuls = []) => [{ json: { d, seuls, url: `${base}/version` } }];
if (q[0].d) return sans(q[0].d);
let complet = true; const l = [];
r.forEach((x, i) => { if (Number(x.statusCode) === 200 && Array.isArray(x.body)) x.body.forEach(b => b && /^[A-Za-z0-9-]{8,40}$/.test(b.uuid || '') && l.push({ uuid: b.uuid, nom: b.name, type: String(b.type || ''), status: b.status, machine: q[i].machine })); else complet = false; });
if (!l.length) return sans(complet ? { conteneurs: [], complet } : { muet: true });
const services = l.filter(x => x.type === 'service').slice(0, 60), seuls = l.filter(x => x.type !== 'service').slice(0, 60);
return services.length ? services.map((x, i) => ({ json: { machine: x.machine, complet, seuls: i ? [] : seuls, url: `${base}/services/${x.uuid}` } })) : sans({ conteneurs: [], complet }, seuls);"""
COOLTRI3="""// Seuls le nom, l'image et l'etat sont repris. Ni reglage, ni mot de passe : cette cle ne les voit pas.
const q = $('Trier ressources').all().map(i => i.json), r = $input.all().map(i => i.json);
if (q.length !== r.length) throw new Error('reponses manquantes');
const CONNUS = [[/n8nio\\/runners/, 'n8n runners', 'Automatisation et données'], [/n8nio\\/n8n/, 'n8n', 'Automatisation et données'], [/postgres|pgvector/, 'Postgres', 'Automatisation et données'], [/speaches|whisper/, 'Whisper', 'IA'], [/ollama/, 'Ollama', 'IA'], [/redis|valkey|dragonfly/, 'Redis', 'Automatisation et données'], [/mariadb/, 'MariaDB', 'Automatisation et données'], [/mysql/, 'MySQL', 'Automatisation et données'], [/uptime-kuma/, 'Uptime', 'Réseau et supervision'], [/beszel/, 'Beszel', 'Réseau et supervision']];
const propre = (t, n) => String(t || '').replace(/[^\\p{L}\\p{N} ().,_-]/gu, '').trim().slice(0, n), ok = s => /^running/i.test(String(s || ''));
const fiche = (x, image, machine) => { const k = CONNUS.find(c => c[0].test(`${image || ''}`.toLowerCase())) || CONNUS.find(c => c[0].test(`${x.type || ''} ${x.name || x.nom || ''}`.toLowerCase())); return { ref: String(x.uuid), nom: k ? k[1] : propre(x.human_name || x.name || x.nom, 60), usage: k ? k[2] : '', ok: ok(x.status), machine }; };
const l = q.flatMap(x => x.seuls || []).map(x => fiche(x, '', x.machine)); let complet = !q[0].d || q[0].d.complet !== false;
if (q[0].d && !q[0].d.conteneurs) return [{ json: { releve: JSON.stringify(q[0].d) } }];
if (!q[0].d) r.forEach((x, i) => { const b = x.body; if (!q[i].complet) complet = false; if (Number(x.statusCode) !== 200 || !b) { complet = false; return; } [...(b.applications || []), ...(b.databases || [])].filter(y => y && y.uuid).forEach(y => l.push(fiche(y, y.image, q[i].machine))); });
return [{ json: { releve: JSON.stringify(!l.length && !complet ? { muet: true } : { conteneurs: l.filter(x => x.nom), complet }) } }];"""
RELIERCOOL="""SELECT CASE WHEN $2::jsonb = 'true' THEN jsonb_build_object('erreur', 'Cette clé peut faire plus que lire. Crée-en une avec seulement « Read »')
  WHEN $1::jsonb->>'eteinte' = 'true' THEN jsonb_build_object('erreur', 'Dans Coolify, l''accès par clé est éteint. Allume « API access » dans les réglages, page « Advanced »')
  WHEN $1::jsonb->>'adresse' = 'true' THEN jsonb_build_object('erreur', 'Coolify n''accepte pas l''adresse de cette machine. Regarde la liste d''adresses permises, page « Advanced »')
  WHEN $1::jsonb->>'droit' = 'true' THEN jsonb_build_object('erreur', 'Il manque à cette clé le droit de lire. Crée-en une avec « Read », pour toute l''équipe')
  WHEN $1::jsonb->>'refus' = 'true' THEN jsonb_build_object('erreur', 'Coolify refuse cette clé. Vérifie que tu l''as copiée en entier')
  WHEN $1::jsonb->>'muet' = 'true' THEN jsonb_build_object('erreur', 'Coolify ne répond pas. Réessaie dans un instant')
  WHEN $1::jsonb->'conteneurs' = '[]' THEN jsonb_build_object('erreur', 'Coolify ne montre rien avec cette clé')
  ELSE jp_coolify($1::jsonb, true) END AS etat"""
def lecturecool(i,etat,sql,params): return [n(i,"Coolify","code",2,{"jsCode":COOLSERVEURS.replace("@ETAT@",etat)}),cool(i+1,"Lire serveurs"),n(i+2,"Trier serveurs","code",2,{"jsCode":COOLTRI1.replace("@ETAT@",etat)}),cool(i+3,"Lire ressources"),
  n(i+4,"Trier ressources","code",2,{"jsCode":COOLTRI2.replace("@ETAT@",etat)}),cool(i+5,"Lire services"),n(i+6,"Trier Coolify","code",2,{"jsCode":COOLTRI3}),pg(i+7,"Enregistrer Coolify",sql,RW,params)]
SUITECOOL=("Coolify","Lire serveurs","Trier serveurs","Lire ressources","Trier ressources","Lire services","Trier Coolify","Enregistrer Coolify")
TROP="""// Un droit absent se dit « Missing required permissions ». Toute autre reponse nette veut dire que la cle a ce droit.
const l = $input.all().map(i => i.json);
return [{ json: { trop: l.some(x => { const c = Number(x.statusCode) || 0; return [200, 400, 404, 405, 422].includes(c); }) } }];"""
c=chaine("Webhook","Garde","Retirer ?"); c["Retirer ?"]={"main":[[{"node":"Oublier","type":"main","index":0}],[{"node":"Etat","type":"main","index":0}]]}; c.update(chaine("Etat","Droits","Essayer les droits","Trop de droits",*SUITECOOL))
W["relier-coolify"]={"name":"Infra Room - relier Coolify","nodes":[hook("POST","relier-coolify"),n(1,"Garde","code",2,{"jsCode":GARDE+"return [{ json: { retirer: (j.body || {}).retirer === true } }];"}),si(2,"Retirer ?","={{ $json.retirer }}"),{**pg(3,"Oublier","SELECT jp_delier('Coolify') AS etat",RW),"id":"jp20","position":[660,-200]},
  pg(4,"Etat","SELECT jp_etat() AS etat",RO),n(5,"Droits","code",2,{"jsCode":COOLDROITS}),cool(6,"Essayer les droits"),n(7,"Trop de droits","code",2,{"jsCode":TROP})]+lecturecool(8,"$('Etat').first().json.etat",RELIERCOOL,"={{ [$json.releve, JSON.stringify($('Trop de droits').first().json.trop)] }}"),"connections":c,"settings":REGLIER}
# Dans le scan, tout a la fin, a chaque passage.
w=W["scan"]; x=lecturecool(38,"$('Noter Coolify').first().json.etat","SELECT jp_coolify($1::jsonb) AS etat","={{ [$json.releve] }}")
for k in x: k["id"]="cool"+k["id"]
w["nodes"]+=[{**n(35,"Chercher Coolify","code",2,{"jsCode":COOLVU}),"id":"cool1"},{**pg(36,"Noter Coolify","SELECT jp_coolify_vu($1::jsonb) AS etat",RW,"={{ [$json.vu] }}"),"id":"cool2"},{**si(37,"Coolify relie ?","={{ !!$json.etat.coolify && ['oui', 'refusee'].includes($json.etat.acces.Coolify) }}"),"id":"cool3"}]+x
f=next(k for k in w["nodes"] if k["name"]=="Fin"); f["position"]=[8580,200]
w["connections"]["Box reliee ?"]["main"][1]=[{"node":"Chercher Coolify","type":"main","index":0}]
w["connections"].update(chaine("Enregistrer box","Chercher Coolify","Noter Coolify","Coolify relie ?")); w["connections"].update(chaine(*SUITECOOL))
w["connections"]["Coolify relie ?"]={"main":[[{"node":"Coolify","type":"main","index":0}],[{"node":"Fin","type":"main","index":0}]]}
# ---------- Beszel ----------
# Le hub est sur le reseau interne ; le jeton du coffre ne fait que lire. Quatre lectures : les machines, leur systeme, la derniere heure minute par minute, les 24 dernieres heures.
BESCRED={"httpBearerAuth":{"id":"@BESZEL@","name":"Infra Room - Beszel"}}
BESADR="""const b = 'http://beszel:8090/api/collections/';
return ['systems/records?perPage=200&fields=id,host,status', 'system_details/records?perPage=200&fields=system,os_name,cpu', "system_stats/records?perPage=1000&sort=-created&fields=system,created,stats.m,stats.mu,stats.d,stats.du,stats.cpu&filter=" + encodeURIComponent("type='1m'"), "system_stats/records?perPage=1000&sort=-created&fields=system,created,stats.cpu&filter=" + encodeURIComponent("type='20m'")].map(x => ({ json: { url: b + x } }));"""
BESTRI="""const r = $input.all().map(i => i.json), c = r.map(x => Number(x.statusCode) || 0), l = i => (r[i].body && Array.isArray(r[i].body.items) ? r[i].body.items : null);
const rendre = d => [{ json: { releve: JSON.stringify(d) } }];
if (r.length !== 4) return rendre({ muet: true });
if (c.some(x => x === 401 || x === 403)) return rendre({ refus: true });
if (c.some(x => x !== 200) || !l(0) || !l(1) || !l(2) || !l(3)) return rendre({ muet: true });
// Un jeton efface ou perime ne donne pas d'erreur : Beszel rend une liste vide. L'essai du compte le dit.
if (!$('Compte').first().json.ok) return rendre({ refus: true });
const go = v => Math.round(Number(v) * 10) / 10, paire = (u, t) => Number(t) > 0 && Number(u) >= 0 ? [go(u), Math.round(Number(t))] : null, propre = t => String(t || '').replace(/[^\\p{L}\\p{N} ().,/_-]/gu, '').trim().slice(0, 60);
const pc = v => Number.isFinite(v) && v >= 0 && v <= 100 ? Math.round(v) : null;
const courbe = (k, id, duree) => { const d = Date.now() / 1000 - duree; return l(k).filter(x => x.system === id).map(x => [Math.round(Date.parse(String(x.created).replace(' ', 'T')) / 1000), pc((x.stats || {}).cpu)]).filter(x => x[0] > d && x[1] !== null).reverse(); };
return rendre({ mesures: l(0).filter(s => s && s.id).map(s => {
  const x = l(2).find(k => k.system === s.id), i = l(1).find(k => k.system === s.id) || {}, e = (x && x.stats) || {};
  return { ip: String(s.host || '').slice(0, 60), mem: paire(e.mu, e.m), disque: paire(e.du, e.d), cpu: pc(e.cpu), heure: courbe(2, s.id, 3600), jour: courbe(3, s.id, 86400), quand: x ? String(x.created).replace(' ', 'T') : null, version: propre(i.os_name).replace(/^(macOS|Linux) /, ''), modele: propre(i.cpu).replace(/^Apple /, '') };
// Machine reinstallee : deux fiches pour la meme adresse, la mesure la plus recente passe devant.
}).sort((a, b) => String(b.quand || '').localeCompare(String(a.quand || ''))) });"""
# « info » demande un compte : 200 = jeton bon, 401 = jeton efface ou perime. Sans reponse, on ne conclut rien.
BESOK="const c = Number($json.statusCode) || 0;\nif (c !== 200 && c !== 401 && c !== 403) return [{ json: { ok: true } }];\nreturn [{ json: { ok: c === 200 } }];"
def bes(i,nom,url="={{ $json.url }}"): return n(i,nom,"httpRequest",4.2,{"url":url,"authentication":"genericCredentialType","genericAuthType":"httpBearerAuth","options":rep},credentials=BESCRED,onError="continueRegularOutput")
SUITEBES=("Essayer Beszel","Compte","Mesures","Lire Beszel","Trier Beszel","Enregistrer Beszel")
def lecturebes(i,sql): return [bes(i,"Essayer Beszel","http://beszel:8090/api/beszel/info"),n(i+1,"Compte","code",2,{"jsCode":BESOK}),n(i+2,"Mesures","code",2,{"jsCode":BESADR}),bes(i+3,"Lire Beszel"),n(i+4,"Trier Beszel","code",2,{"jsCode":BESTRI}),pg(i+5,"Enregistrer Beszel",sql,RW,"={{ [$json.releve] }}")]
RELIERBES="""SELECT CASE WHEN $1::jsonb->>'refus' = 'true' THEN jsonb_build_object('erreur', 'Beszel refuse la lecture. Recommence avec ton mot de passe')
  WHEN $1::jsonb->>'muet' = 'true' THEN jsonb_build_object('erreur', 'Beszel ne répond pas. Réessaie dans un instant')
  ELSE jp_beszel($1::jsonb, true) END AS etat"""
c=chaine("Webhook","Garde","Retirer ?"); c["Retirer ?"]={"main":[[{"node":"Oublier","type":"main","index":0}],[{"node":"Essayer Beszel","type":"main","index":0}]]}; c.update(chaine(*SUITEBES))
W["relier-beszel"]={"name":"Infra Room - relier Beszel","nodes":[hook("POST","relier-beszel"),n(1,"Garde","code",2,{"jsCode":GARDE+"return [{ json: { retirer: (j.body || {}).retirer === true } }];"}),si(2,"Retirer ?","={{ $json.retirer }}"),{**pg(3,"Oublier","SELECT jp_delier('Beszel') AS etat",RW),"id":"jp20","position":[660,-200]}]+lecturebes(4,RELIERBES),"connections":c,"settings":REGLIER}
# Dans le scan, avant Coolify : c'est court et sur la machine meme.
w=W["scan"]; x=lecturebes(47,"SELECT jp_beszel($1::jsonb) AS etat")
for k in x: k["id"]="bes"+k["id"]
w["nodes"]+=[{**pg(45,"Etat mesures","SELECT jp_etat() AS etat",RO),"id":"bes1"},{**si(46,"Beszel relie ?","={{ ['oui', 'refusee'].includes($json.etat.acces.Beszel) }}"),"id":"bes2"}]+x
f=next(k for k in w["nodes"] if k["name"]=="Fin"); f["position"]=[11880,200]
# Les deux chemins qui menaient a « Chercher Coolify » passent d'abord par ici.
for src,v in w["connections"].items():
  for s in v["main"]:
    for t in s:
      if t["node"]=="Chercher Coolify": t["node"]="Etat mesures"
w["connections"].update(chaine("Etat mesures","Beszel relie ?")); w["connections"].update(chaine(*SUITEBES,"Chercher Coolify"))
w["connections"]["Beszel relie ?"]={"main":[[{"node":"Essayer Beszel","type":"main","index":0}],[{"node":"Chercher Coolify","type":"main","index":0}]]}
# ---------- Registre public : bureau d'enregistrement et date d'expiration ----------
sch={**n(0,"Toutes les 5 minutes","scheduleTrigger",1.2,{"rule":{"interval":[{"field":"minutes","minutesInterval":5}]}})}
REGISTRES="""// L'annuaire officiel (IANA) dit quel registre tient chaque extension. Certaines, comme .eu, n'y sont pas.
let s = [];
try { const a = await this.helpers.httpRequest({ url: 'https://data.iana.org/rdap/dns.json', json: true, timeout: 8000 }); s = a.services || []; } catch (e) { return []; }
return $input.all().map(i => { const nom = i.json.nom, t = nom.split('.').pop(), l = s.find(x => x[0].includes(t)), b = l && l[1].find(u => /^https:\\/\\/[a-z0-9.-]+\\//i.test(u));
  return { json: { nom, url: b && /^[a-z0-9.-]+$/.test(nom) ? `${b.replace(/\\/?$/, '/')}domain/${nom}` : 'https://data.iana.org/rdap/' } }; });"""
FICHES="""const q = $('Registres').all().map(i => i.json), r = $input.all().map(i => i.json);
if (q.length !== r.length) throw new Error('reponses manquantes');
const l = q.map((x, i) => {
  try { // une fiche anormale ne bloque pas les autres
  const f = (Number(r[i].statusCode) === 200 && JSON.parse(r[i].data ?? r[i].body)) || {};
  const e = (Array.isArray(f.events) ? f.events : []).find(v => v && v.eventAction === 'expiration'), b = (Array.isArray(f.entities) ? f.entities : []).find(v => v && Array.isArray(v.roles) && v.roles.includes('registrar'));
  const n = b && b.vcardArray && Array.isArray(b.vcardArray[1]) ? b.vcardArray[1].find(v => v && v[0] === 'fn') : null;
  return { nom: x.nom, expire: /^20\\d\\d-\\d\\d-\\d\\d/.test(e?.eventDate || '') ? e.eventDate.slice(0, 10) : '', bureau: String(n ? n[3] : '').replace(/[^\\p{L}\\p{N} ().,&_-]/gu, '').slice(0, 60) };
  } catch (e) { return { nom: x.nom, expire: '', bureau: '' }; }
});
return [{ json: { l: JSON.stringify(l) } }];"""
W["registre"]={"name":"Infra Room - registre des domaines","nodes":[sch,pg(1,"A verifier","SELECT nom FROM jp_domaine WHERE absent_le IS NULL AND (registre_le IS NULL OR registre_le < now() - interval '1 day') ORDER BY registre_le NULLS FIRST LIMIT 20",RO),n(2,"Registres","code",2,{"jsCode":REGISTRES}),
  n(3,"Lire le registre","httpRequest",4.2,{"url":"={{ $json.url }}","options":{"timeout":8000,"batching":{"batch":{"batchSize":4,"batchInterval":1000}},"redirect":{"redirect":{"followRedirects":False}},"response":{"response":{"fullResponse":True,"neverError":True,"responseFormat":"text"}}}},onError="continueRegularOutput"),
  n(4,"Trier","code",2,{"jsCode":FICHES}),pg(5,"Enregistrer","SELECT jp_registre($1::jsonb)",RW,"={{ [$json.l] }}")],"connections":chaine("Toutes les 5 minutes","A verifier","Registres","Lire le registre","Trier","Enregistrer"),"settings":REG}
for k,w in W.items(): json.dump(w,open(f"workflows/infra-room-{k}.json","w"),ensure_ascii=False,indent=2)
