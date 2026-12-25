/* Infra Room : interface. Tout ce qui s'affiche vient de l'objet R (le releve) ; rien n'est ecrit d'avance. */
(() => {
'use strict';
const $ = (q, el = document) => el.querySelector(q), $$ = (q, el = document) => [...el.querySelectorAll(q)];
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const NETS = { tailscale: { nom: 'Tailscale', c: '#38BDF8' }, netbird: { nom: 'NetBird', c: '#C084FC' }, local: { nom: 'Réseau de la box', c: '#B6C2CF' } };
const net = id => NETS[id] || { nom: id, c: '#F472B6' };
const USAGES = ['IA', 'Automatisation et données', 'Hébergement et déploiement', 'Réseau et supervision', 'Organisation et fichiers', 'Maison', 'Autre'];
const PRIX = { gratuit: ['free', 'Gratuit'], payant: ['paid', 'Payant'] };
const TYPES = { conteneur: ['cont', 'Conteneur'], hors: ['', 'Installé'], enligne: ['cloud', 'Cloud'] };
const LOGOS = { n8n: ['n8', '#EA4B71', '#fff'], postgres: ['Pg', '#336791', '#fff'], caddy: ['Ca', '#1F8F4E', '#fff'], cloudflared: ['Cf', '#F38020', '#111'], ollama: ['Ol', '#F4F4F4', '#111'], coolify: ['Co', '#8B5CF6', '#fff'], whisper: ['Wh', '#10A37F', '#fff'], 'home assistant': ['HA', '#18BCF2', '#04121D'], claude: ['Cl', '#D97757', '#111'], notion: ['No', '#F4F4F4', '#111'], uptime: ['Up', '#5CDD8B', '#111'], beszel: ['Be', '#2DD4BF', '#111'], inventaire: ['In', '#94A3B8', '#111'], tailscale: ['Ts', '#3BB2F6', '#111'] };

/* R = la carte telle que Spark la connait ; tout vient de /webhook/infra-room/. */
let R = null, W = null, C = {}, tab = 'carte', zoom = null, parc = '', version = '', marque = null, scanEnCours = false, filtre = 'tout', recu = '', panne = false;
const API = '/webhook/infra-room/';
const appeler = async (chemin, corps) => {
  const r = await fetch(API + chemin, { ...(corps ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(corps) } : {}), cache: 'no-store', signal: AbortSignal.timeout(/^(scan|relier)/.test(chemin) ? 60000 : 20000) });
  const e = r.ok ? (await r.json()).etat : null; if (!e) throw new Error('Spark ne répond pas'); if (e.erreur) throw new Error(e.erreur); return e;
};
const recevoir = e => { recu = JSON.stringify(e); parc = e.nom; version = e.version; C = e.acces; R = { ...e, appareils: e.appareils || [] }; W = { detecte: e.detecte, box: e.box || {} }; panne = false; };
/* Une seule ecriture a la fois ; Spark repond avec la carte a jour. */
let ecritEnCours = false;
const ecrire = async (corps, dit, puis) => {
  if (ecritEnCours) return; ecritEnCours = true;
  try { recevoir(await appeler('ecrire', corps)); if (puis) puis(); else { fermerCoin(); montrer(); } if (dit) annoncer(dit); return true; }
  catch (e) { annoncer(`Rien n'a été enregistré : ${e.message === 'Failed to fetch' || e.name === 'TimeoutError' ? 'Spark ne répond pas' : e.message}`); }
  finally { ecritEnCours = false; }
};
const attendre = ms => new Promise(r => setTimeout(r, ms));
/* Un serveur loue ailleurs se dessine du cote Cloud ; les autres machines, autour de la box. Telephones et tablettes ne se mesurent pas : une seule case pour tous. */
const ordis = () => R.machines.filter(m => !m.distant && m.role !== 'mobile'), mobiles = () => R.machines.filter(m => !m.distant && m.role === 'mobile'), ailleurs = () => R.machines.filter(m => m.distant);
const mach = id => R.machines.find(m => m.id === id);
const accord = n => C[n] === 'oui';
const nomMach = id => mach(id)?.nom || '';
const aPreciser = s => s.nouveau || !s.usage || !s.prix;
const ROLES = { ordinateur: 'Ordinateur', serveur: 'Serveur', mobile: 'Téléphone ou tablette' };
const puce = t => String(t || '').replace(/\((R|TM)\)/gi, '').replace(/ CPU\b.*$/, '').trim();
const quoi = m => [(ROLES[m.role] || (m.distant ? 'Serveur' : 'Type à préciser')) + (m.distant ? ' distant' : ''), puce(m.modele)].filter(Boolean).join(' · ');
const systeme = m => !m.os ? 'Système inconnu' : m.os === 'Linux' && m.version ? `Linux · ${m.version}` : [m.os, m.version].filter(Boolean).join(' ');
const pct = a => Math.round(a[0] / a[1] * 100);
const nb = n => String(n).replace('.', ',');
const depuis = t => { const s = Math.max(1, Math.round((Date.now() - t) / 1000)); if (s < 60) return `il y a ${s} s`; const m = Math.round(s / 60); if (m < 60) return `il y a ${m} min`; const h = Math.round(m / 60); return h < 48 ? `il y a ${h} h` : `il y a ${Math.round(h / 24)} jours`; };
const jour = t => new Date(t).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' });
const quand = t => new Date(t).toLocaleString('fr-FR', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
const logo = n => { const l = LOGOS[String(n).toLowerCase()]; return l ? `<b class="ab" style="background:${l[1]};color:${l[2]}">${l[0]}</b>` : `<b class="ab">${esc(String(n).slice(0, 2))}</b>`; };
const chip = s => { const f = aPreciser(s), t = f ? 'button' : 'span'; return `<${t} class="chip${s.etat === 'arrete' ? ' stop' : f ? ' new' : ''}"${f ? ` type="button" data-act="preciser" data-id="${esc(s.id)}"` : ''}>${logo(s.nom)}${esc(s.nom)}${s.etat === 'arrete' ? ' · arrêté' : s.nouveau ? ' · nouveau' : f ? ' · à préciser' : ''}</${t}>`; };
/* Un « + » sur la carte : une information qui manque et qu'un clic peut apporter. */
const manque = (act, t, x = '') => `<button type="button" class="manque" data-act="${act}" ${x}><i aria-hidden="true">+</i>${t}</button>`;
const enAttente = n => !accord(n) && C[n] !== 'non';
const adresseSure = u => /^https?:\/\//i.test(u) ? u : '';
let tToast; const annoncer = t => { const e = $('#toast'); e.textContent = t; if (e.matches(':popover-open')) e.hidePopover(); e.showPopover?.(); e.classList.add('on'); /* au-dessus d'une fiche ouverte */ clearTimeout(tToast); tToast = setTimeout(() => e.classList.remove('on'), 4200); };


/* ---------- Carte ---------- */
const jauge = (l, a) => { const p = pct(a); return `<div class="g"><div><span>${l}</span><span class="v">${a[1] >= 100 ? Math.round(a[0]) : nb(a[0])} / ${a[1]} Go</span></div><div class="bar"><i style="width:${p}%${p > 80 ? ';background:var(--amber)' : ''}"></i></div></div>`; };
/* Le processeur se lit dans le temps : une courbe, toujours de 0 a 100 %. Un trou dans les mesures (machine endormie) reste un trou. */
const DUREES = { heure: [3600, 'Dernière heure', 200], jour: [86400, '24 heures', 3900] }; let duree = 'heure';
const courbe = (pts, d, W, H) => {
  const [long, , trou] = DUREES[d], fin = Math.max(Date.now() / 1000, pts.at(-1)?.[0] || 0), l = pts.filter(p => p[0] > fin - long), x = p => ((p[0] - fin + long) / long * W).toFixed(1), y = p => (H - 1 - p[1] / 100 * (H - 2)).toFixed(1), bouts = [];
  l.forEach((p, i) => { if (!i || p[0] - l[i - 1][0] > trou) bouts.push([]); bouts.at(-1).push(p); });
  return bouts.map(b => { const t = b.map(p => `${x(p)} ${y(p)}`).join('L'); return b.length > 1 ? `<path class="aire" d="M${x(b[0])} ${H}L${t}L${x(b.at(-1))} ${H}Z"/><path class="trait" d="M${t}"/>` : `<path class="trait" d="M${t}h.1"/>`; }).join('');
};
const petiteCourbe = m => m.cpu == null ? '' : `<div class="g large1 proc"><div><span>Processeur, dernière heure</span><span class="v">${m.cpu} %</span></div><svg class="courbe" viewBox="0 0 300 44" preserveAspectRatio="none" aria-hidden="true">${courbe(m.heure || [], 'heure', 300, 44)}</svg></div>`;
const grandeCourbe = m => {
  if (m.cpu == null) return '';
  const depuisQuand = Date.now() / 1000 - DUREES[duree][0], l = (m[duree] || []).filter(p => p[0] > depuisQuand), v = l.map(p => p[1]), dit = v.length ? `Moyenne ${Math.round(v.reduce((a, b) => a + b, 0) / v.length)} %, plus haut ${Math.max(...v)} %` : '';
  return `<div class="proc cadreProc"><div class="ligne"><h3>Processeur</h3><div class="durees" role="group" aria-label="Durée de la courbe">${Object.entries(DUREES).map(([k, d]) => `<button type="button" data-act="duree" data-v="${k}" aria-pressed="${k === duree}">${d[1]}</button>`).join('')}</div></div>
  ${v.length > 1 ? `<p class="note small" id="procDit" data-dit="${dit}">${dit}</p><div class="graphe"><span>100 %</span><span>50 %</span><span>0 %</span><div class="zone" data-courbe="${esc(m.id)}"><svg class="courbe" viewBox="0 0 600 170" preserveAspectRatio="none" role="img" aria-label="Processeur de ${esc(m.nom)}, ${DUREES[duree][1].toLowerCase()}. ${dit}.">${courbe(m[duree], duree, 600, 170)}</svg><i class="curseur" hidden></i></div><div class="temps"><span>${duree === 'heure' ? 'il y a 1 h' : 'il y a 24 h'}</span><span>maintenant</span></div></div>` : `<p class="note small">Pas encore assez de mesures. La courbe se remplit toute seule${duree === 'jour' ? ', avec un point toutes les 20 minutes' : ''}.</p>`}</div>`;
};
const jauges = m => `${jauge('Mémoire', m.mem)}${jauge('Disque', m.disque)}`;
/* Allumee, mais son programme de mesure ne donne plus de nouvelles. */
const muette = m => m.agent && Date.now() - m.mesure > 900000;
const carteMachine = (m, etroit, style = '') => {
  const sv = R.services.filter(s => s.machine === m.id), groupes = [...new Set(sv.map(s => s.groupe).filter(Boolean))], seuls = sv.filter(s => !s.groupe);
  const max = groupes.length ? 2 : 5, tri = l => [...l].sort((a, b) => (b.etat === 'arrete') - (a.etat === 'arrete') || b.nouveau - a.nouveau);
  const ips = m.liens.map(l => `<span class="mono" style="color:${net(l.net).c}">${etroit ? esc(net(l.net).nom) + ' ' : ''}${esc(l.ip)}</span>`).join(' ');
  let corps = '';
  if (m.main) corps = `<p class="meta" style="margin:0">L'appli ne vérifie pas cette machine : elle ne sait pas encore lire ${esc(net(m.liens[0].net).nom)}.</p>`;
  else if (partie(m)) corps = `<p class="meta" style="margin:0">${PARTIE}</p>`;
  else if (!m.enLigne && !m.agent) corps = `<p class="meta" style="margin:0">Éteinte ou déconnectée. Vue ${depuis(m.vue || m.mesure)}.</p>`;
  else if (m.agent && (!m.mem || !m.disque)) corps = '<p class="meta" style="margin:0">En attente de sa première mesure.</p>';
  else if (!m.enLigne || muette(m)) corps = `<p class="meta" style="margin:0">Dernière mesure ${depuis(m.mesure)} : mémoire ${pct(m.mem)} %, disque ${pct(m.disque)} %${m.cpu == null ? '' : `, processeur ${m.cpu} %`}.</p>`;
  else if (!m.agent) corps = m.role === 'mobile' ? '' : m.sansMesure ? '<p class="meta" style="margin:0">Non mesurée.</p>' : manque('mesurer', 'Mémoire et disque', `data-id="${esc(m.id)}"`);
  else corps = `<div class="gauges">${jauges(m)}${petiteCourbe(m)}</div>`;
  if (m.enLigne && R.coolify?.machine === m.id && (enAttente('Coolify') || C.Coolify === 'refusee')) corps += manque('autoriser', C.Coolify === 'refusee' ? 'Relier Coolify à nouveau' : 'Conteneurs, avec Coolify', 'data-n="Coolify"');
  const a = m.hote && arrivee();
  corps += groupes.map(g => `<div class="cadre${a && a.groupe === g ? ' arrivee' : ''}"><b>${esc(g)}</b><div class="chips">${tri(sv.filter(s => s.groupe === g)).map(chip).join('')}</div></div>`).join('');
  if (seuls.length || ((m.agent || m.hote) && m.enLigne)) corps += `<div class="chips">${tri(seuls).slice(0, max).map(chip).join('')}${seuls.length > max ? `<span class="chip plus">${seuls.length - max} de plus</span>` : ''}${(m.agent || m.hote) && m.enLigne ? `<button type="button" class="chip plus ajout" data-act="ajoutOutil" data-id="${esc(m.id)}" aria-label="Ajouter une appli sur ${esc(m.nom)}">+</button>` : ''}</div>`;
  return `<article class="${etroit ? '' : 'node '}box${m.enLigne ? '' : ' off'}${m.enLigne && !m.main ? ' glow' : ''}${marque === m.id ? ' neuf' : ''}" data-cle="${esc(m.id)}" style="${style}">
    <div class="top"><div><button type="button" class="name" data-act="machine" data-id="${esc(m.id)}">${esc(m.nom)}</button><div class="meta">${m.role || m.distant ? esc(quoi(m)) : manque('type', 'Ordinateur ou serveur ?', `data-id="${esc(m.id)}"`)}</div><div class="sys"><span class="tag">${esc(systeme(m))}</span>${ips}</div></div>
    <span class="badge${m.enLigne ? '' : ' off'}">${pastille(m)}</span></div>${corps}</article>`;
};
const ligneMobile = m => { const n = R.services.filter(s => s.machine === m.id).length; return `<div class="box petit${marque === m.id ? ' neuf' : ''}"><div><button type="button" class="name" data-act="machine" data-id="${esc(m.id)}">${esc(m.nom)}</button><div class="sys"><span class="tag">${esc(systeme(m))}</span>${m.liens.map(l => `<span class="mono" style="color:${net(l.net).c}">${esc(l.ip)}</span>`).join(' ')}${n ? `<span class="meta">${pluriel(n, 'appli')}</span>` : ''}</div></div><span class="badge${m.enLigne ? '' : ' off'}">${m.enLigne || m.main || partie(m) || !m.vue ? pastille(m) : `○ vu ${depuis(m.vue)}`}</span></div>`; };
const groupeMobiles = (l, st = '') => `<section class="${st ? 'node ' : ''}groupe" data-cle="mobiles" aria-label="Téléphones et tablettes" style="${st}"><h3>Téléphones et tablettes</h3>${l.map(ligneMobile).join('')}</section>`;
const pilule = st => `<div class="${st ? 'node ' : ''}pill" data-cle="internet" style="${st}"><svg aria-hidden="true" width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="${R.internet?.ok === false ? '#F87171' : '#34D399'}" stroke-width="1.6" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3.2 3 14.8 0 18M12 3c-3 3.2-3 14.8 0 18"/></svg><div><button type="button" class="titre" data-act="internet">Internet</button><div class="mono" style="color:${R.internet?.ok === false ? '#FCA5A5' : '#6EE7B7'}">${R.internet?.ok === false ? 'ne répond plus' : 'répond'}</div></div></div>`;
const actifs = () => R.appareils.filter(a => a.actif).length;
const debit = b => { if (b == null) return '?'; const u = b >= 1e9 ? [1e9, 'Gb/s'] : b >= 1e6 ? [1e6, 'Mb/s'] : [1e3, 'kb/s'], v = b / u[0]; return `${nb(v >= 10 ? Math.round(v) : Math.round(v * 10) / 10)} ${u[1]}`; };
// Tailscale ne connaît plus la machine : la base la retire de la carte après 15 minutes d'absence.
const partie = m => !!m.absente && !m.hote, PARTIE = 'Tailscale ne la connaît plus. Si elle ne revient pas, elle quittera la carte au bout de 15 minutes.';
const pastille = m => m.main ? '○ ajoutée à la main' : partie(m) ? '○ absente' : m.enLigne ? '● en ligne' : '○ hors ligne';
const boiteLue = () => accord('Box') ? `<div class="meta">${R.box.connectee === false ? 'Ligne coupée' : [pluriel(actifs(), 'appareil'), R.box.descend ? debit(R.box.descend) : ''].filter(Boolean).join(' · ')}</div>${R.box.droits?.length ? manque('autoriser', 'Droits à retirer', 'data-n="Box"') : ''}` : C.Box === 'refusee' ? manque('autoriser', 'Relier à nouveau', 'data-n="Box"') : enAttente('Box') ? manque('autoriser', 'Débit et appareils', 'data-n="Box"') : '';
const boite = st => `<div class="${st ? 'node ' : ''}hub" data-cle="hub" style="${st}"><div class="t"><svg aria-hidden="true" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#E6EDF3" stroke-width="1.6" stroke-linecap="round"><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 16.5h.01M11 16.5h.01M8 9a6 6 0 0 1 8 0M10.5 11.5a2.5 2.5 0 0 1 3 0"/></svg>${R.box ? `<button type="button" class="titre" data-act="box">${esc(R.box.nom)}</button>` : '<span class="titre">Box non trouvée</span>'}</div>${!R.box ? '' : R.box.reconnue ? boiteLue() : R.box.nomme ? `<div class="meta">${esc(R.box.ip)}</div>` : manque('nommerBox', 'Nommer ta box')}</div>`;
/* Cloud : ce qui n'est pas chez toi, un bloc par service qui heberge quelque chose. */
const TUNNEL = '#F38020', HEBERGEURS = [[/cloudflare/i, 'Cloudflare'], [/^ovh/i, 'OVH'], [/^vercel/i, 'Vercel'], [/^netlify/i, 'Netlify'], [/^github/i, 'GitHub Pages']];
const tunnel = () => R.tunnel?.hotes?.length ? R.tunnel : null, sous = (h, d) => h === d || h.endsWith('.' + d);
const blocsCloud = () => {
  const l = {}, hotes = tunnel()?.hotes || [], poser = (n, t) => { (l[n] ||= []).push(t); };
  hotes.forEach(h => poser('Cloudflare', h));
  R.domaines.forEach(d => { if (!hotes.some(h => sous(h, d.nom))) poser((HEBERGEURS.find(x => x[0].test(d.cible || '')) || [0, 'Autres domaines'])[1], d.nom); });
  R.services.filter(s => s.type === 'enligne').forEach(s => poser('Services', s.nom));
  if (W.detecte.Cloudflare && enAttente('Cloudflare')) l.Cloudflare ||= [];
  const rang = n => n === 'Cloudflare' ? -1 : /^(Autres|Services)/.test(n) ? 99 : 0;
  return Object.entries(l).map(([nom, noms]) => ({ nom, noms })).sort((x, y) => rang(x.nom) - rang(y.nom) || y.noms.length - x.noms.length || x.nom.localeCompare(y.nom));
};
// Le tunnel n'ouvre pas la machine : il arrive au programme cloudflared, donc dans le cadre qui le contient (Spark).
const arrivee = () => tunnel() ? R.services.find(s => s.nom === 'cloudflared' && s.groupe && R.machines.some(m => m.hote && m.id === s.machine)) : null;
const blocCloud = (b, st = '') => { const t = b.nom === 'Cloudflare' && tunnel(), h = R.machines.find(m => m.hote), n = b.noms.length > 2 ? [b.noms[0], `et ${pluriel(b.noms.length - 1, 'autre')}`] : b.noms;
  return `<div class="bloc${t ? ' tun' : ''}" style="${st}"><button type="button" class="titre" data-act="${b.nom === 'Services' ? 'cloud' : 'fournisseur'}" data-n="${esc(b.nom)}">${esc(b.nom)}</button>${n.map(x => `<span title="${esc(x)}">${esc(x)}</span>`).join('')}${t ? `<em${t.ok ? '' : ' class="coupe"'}>${t.ok ? `Tunnel vers ${esc(arrivee()?.groupe || h?.nom || 'Spark')}` : 'Tunnel coupé'}</em>` : ''}${b.nom === 'Cloudflare' && W.detecte.Cloudflare && enAttente('Cloudflare') ? manque('autoriser', 'Domaines Cloudflare', 'data-n="Cloudflare"') : ''}</div>`; };
const nuage = (st, blocs = blocsCloud().map(b => blocCloud(b)).join('')) => { const d = R.domaines.length, s = R.services.filter(x => x.type === 'enligne').length; return `<div class="${st ? 'node ' : ''}nuage" data-cle="nuage" style="${st}"><div class="t"><svg aria-hidden="true" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#C4B5FD" stroke-width="1.6" stroke-linejoin="round"><path d="M7 18.5a4.5 4.5 0 0 1-.6-8.96 6 6 0 0 1 11.5 1.5A3.8 3.8 0 0 1 17.5 18.5z"/></svg><button type="button" class="titre" data-act="${d || s ? 'cloud' : 'ajoutCloud'}">Cloud</button>${d || s ? `<span class="meta">${[d && pluriel(d, 'domaine'), s && pluriel(s, 'service')].filter(Boolean).join(' · ')}</span>` : ''}${manque('ajoutCloud', d || s ? 'Ajouter' : 'Domaine ou service', 'aria-label="Ajouter un domaine ou un service"')}</div>${blocs ? `<div class="blocs">${blocs}</div>` : ''}</div>`; };
/* Emplacements en pointilles : un par reseau detecte et pas encore lu, puis un pour ajouter des machines. */
const emplacements = () => [...RESEAUX.filter(n => W.detecte[n] && enAttente(n)).map(n => ({ cle: 'slot-' + n, act: 'autoriser', n, t: `Machines de ${n}`, d: C[n] === 'refusee' ? 'Clé refusée : à refaire' : `Relie ${n} pour les voir`, c: net(n.toLowerCase()).c })), { cle: 'slot-plus', act: 'formMachine', t: 'Ajouter une machine', d: '' }];
const carteVide = (e, st = '') => `<button type="button" class="${st ? 'node ' : ''}box vide" data-act="${e.act}"${e.n ? ` data-n="${e.n}"` : ''} data-cle="${e.cle}" style="${st}${e.c ? `;border-color:${e.c}` : ''}"><i aria-hidden="true">+</i><b>${e.t}</b>${e.d ? `<small>${e.d}</small>` : ''}</button>`;

let cadreTunnel = null; // haut et bas du cadre d'arrivee du tunnel dans sa machine
const hauteurs = cases => { const d = document.createElement('div'); d.className = 'stage'; d.style.cssText = 'position:absolute;visibility:hidden;top:0;left:0'; d.innerHTML = cases.join(''); document.body.append(d); const h = [...d.children].map(e => e.offsetHeight + 4), a = $('.arrivee', d); if (a) cadreTunnel = [a.offsetTop, a.offsetTop + a.offsetHeight]; d.remove(); return h; };
/* La disposition : chaque case a sa place. Tant qu'on ne deplace rien, elle se range seule ; ensuite, Spark garde la place de chacune. */
let places = new Map(), toile = [0, 0];
/* Une seule largeur pour toutes les cases : ordinateur, serveur distant, Cloud, telephones. */
const LARGEUR = 350, croise = (a, b, m = 0) => a.x < b.x + b.w + m && b.x < a.x + a.w + m && a.y < b.y + b.h + m && b.y < a.y + a.h + m;
/* Largeur choisie a la main en tirant le bord droit d'une case ; sinon, la meme pour toutes. */
const largeur = cle => (R.disposition || {})[cle]?.[2] || LARGEUR;
const rangee = () => Object.keys(R.disposition || {}).length > 0;
/* Rangement de depart : la box au centre, Internet au-dessus, les machines autour. Cloud est a part, a gauche. */
const plan = () => {
  cadreTunnel = null;
  const ms = ordis(), mob = mobiles(), loin = ailleurs(), X = LARGEUR + 130, ecart = 30, blocs = blocsCloud(), node = cle => `left:0;top:0;width:${largeur(cle)}px`, cases = [];
  const poser = (cle, x, y, w, h, html, liens = []) => cases.push({ cle, x, y, w, h, html, liens });
  // Deux colonnes : les ordinateurs en alternance, puis les telephones a droite, puis les cases a remplir. Chaque case a la hauteur de son contenu.
  const hm = hauteurs(ms.map(m => carteMachine(m, false, node(m.id)))), cols = [[], []];
  ms.forEach((m, i) => cols[i % 2].push({ m, h: hm[i] }));
  if (mob.length) cols[1].push({ mob, h: hauteurs([groupeMobiles(mob, node('mobiles'))])[0] });
  emplacements().filter(e => e.cle !== 'slot-plus').forEach(e => cols[cols[0].length <= cols[1].length ? 0 : 1].push({ e, h: 110 }));
  const total = Math.max(...cols.map(c => c.reduce((a, x) => a + x.h + ecart, -ecart)));
  const hc = Math.max(120, 62 + blocs.length * 124), Hm = Math.max(total + 48, 570), haut = (Hm - total) / 2;
  const but = tunnel() && cadreTunnel ? haut + (cadreTunnel[0] + cadreTunnel[1]) / 2 : 0, yn = Math.max(24, but - 118), hl = hauteurs(loin.map(m => carteMachine(m, false, node(m.id))));
  const liens = m => m.liens.map(l => ({ id: m.id, net: l.net, on: m.enLigne }));
  poser('internet', X + 538, 24, 200, 68, pilule, [{ id: 'internet', c: R.internet?.ok === false ? '#F87171' : '#34D399', on: true }]);
  poser('hub', X + 520, Math.max(Hm / 2, 330) - 60, 240, 120, boite);
  poser('nuage', 40, yn, largeur('nuage'), hc, st => nuage(st));
  cols.forEach((c, d) => { let y = haut; c.forEach(({ m, mob, e, h }) => {
    // Un groupe n'a qu'une canalisation par reseau : allumee des qu'un de ses appareils est en ligne.
    if (m) poser(m.id, X + (d ? 886 : 40), y, largeur(m.id), h, st => carteMachine(m, false, st), liens(m));
    else if (mob) poser('mobiles', X + (d ? 886 : 40), y, largeur('mobiles'), h, st => groupeMobiles(mob, st), [...new Set(mob.flatMap(x => x.liens.map(z => z.net)))].map(n => ({ id: mob[0].id, net: n, on: mob.some(x => x.enLigne && x.liens.some(z => z.net === n)) })));
    else poser(e.cle, X + (d ? 886 : 40), y, largeur(e.cle), h, st => carteVide(e, st));
    y += h + ecart;
  }); });
  let yl = yn + hc + ecart; loin.forEach((m, i) => { poser(m.id, 40, yl, largeur(m.id), hl[i], st => carteMachine(m, false, st), liens(m)); yl += hl[i] + ecart; });
  // Les places choisies a la main passent d'abord. Une case nouvelle, ou devenue plus haute, descend jusqu'a une place libre.
  const d = R.disposition || {}, choisie = c => Array.isArray(d[c.cle]); cases.forEach(c => { if (choisie(c)) [c.x, c.y] = d[c.cle]; });
  places = new Map(); cases.sort((a, b) => choisie(b) - choisie(a) || a.y - b.y).forEach(c => { let o; while ((o = [...places.values()].find(p => croise(c, p)))) c.y = o.y + o.h + ecart; places.set(c.cle, c); });
  const t = traits();
  return { W: toile[0], Ht: toile[1], html: `<svg class="dessous" aria-hidden="true" width="${toile[0]}" height="${toile[1]}">${t.dessous}</svg>${[...places.values()].map(c => c.html(`left:${c.x}px;top:${c.y}px;width:${c.w}px;height:${c.h}px`)).join('')}<svg class="dessus" aria-hidden="true" width="${toile[0]}" height="${toile[1]}">${t.dessus}</svg>` };
};
/* Les canalisations se calculent d'apres la place des cases : chacune prend le chemin le plus court, avec le moins de coins, sans passer sous une case ni sur une autre canalisation.
   Le calcul se fait sur des lignes : le milieu des couloirs, les abords et le centre des cases. */
const acheminer = demandes => {
  const cases = [...places.values()], lignes = (a, l) => {
    const r = [], mettre = v => { if (v >= 6 && !r.some(x => Math.abs(x - v) < 3)) r.push(v); }; demandes.forEach(d => (d.passe?.[a] || []).forEach(mettre));
    cases.forEach(c => { for (const k of c.cle === 'hub' ? [0, -18, 18, -36, 36, -54, 54] : [0]) if (Math.abs(k) < c[l] / 2 - 12) mettre(c[a] + c[l] / 2 + k); });
    cases.forEach(c => cases.forEach(o => { const v = o[a] - c[a] - c[l]; if (v >= 24 && v <= 400) [0, -14, 14].forEach(k => { if (Math.abs(k) + 9 <= v / 2) mettre(c[a] + c[l] + v / 2 + k); }); }));
    [12, 26, 40].forEach(k => cases.forEach(c => { mettre(c[a] - k); mettre(c[a] + c[l] + k); })); return r.sort((x, y) => x - y);
  };
  const X = lignes('x', 'w'), Y = lignes('y', 'h'), nx = X.length, ny = Y.length, H = new Float64Array(nx * ny), V = new Float64Array(nx * ny); // prix d'un pas vers la droite (H) ou vers le bas (V)
  for (let i = 0; i < nx; i++) for (let j = 0; j < ny; j++) {
    const x = X[i], y = Y[j], prix = (x2, y2) => { let p = x2 - x + y2 - y; for (const c of cases) { const pris = m => x < c.x + c.w + m && x2 > c.x - m && y < c.y + c.h + m && y2 > c.y - m; if (pris(8)) return Infinity; if (pris(20)) p += (x2 - x + y2 - y) * .25; } return p; };
    H[i * ny + j] = i + 1 < nx ? prix(X[i + 1], y) : Infinity; V[i * ny + j] = j + 1 < ny ? prix(x, Y[j + 1]) : Infinity;
  }
  // Les prises d'une case : tout point de ses bords ou passe une ligne, de preference au milieu.
  const prises = (c, d) => { const l = [], bord = (I, v, sens) => sens > 0 ? I.findIndex(x => x >= v + 9) : I.findLastIndex(x => x <= v - 9), marge = c.cle === 'hub' ? 12 : 20;
    [['g', c.x, -1], ['d', c.x + c.w, 1]].forEach(([n, u, s]) => { const i = bord(X, u, s); if (i >= 0 && (!d || d.cotes.includes(n))) Y.forEach((y, j) => { const [a, b] = d?.entre || [marge, c.h - marge]; if (y >= c.y + a && y <= c.y + b) l.push({ e: i * ny + j, v: 0, px: u, py: y, p: Math.abs(X[i] - u) + Math.abs(y - c.y - c.h / 2) * .2 }); }); });
    [['h', c.y, -1], ['b', c.y + c.h, 1]].forEach(([n, u, s]) => { const j = bord(Y, u, s); if (j >= 0 && (!d || d.cotes.includes(n))) X.forEach((x, i) => { if (x >= c.x + marge && x <= c.x + c.w - marge) l.push({ e: i * ny + j, v: 1, px: x, py: u, p: Math.abs(Y[j] - u) + Math.abs(x - c.x - c.w / 2) * .2 }); }); });
    return l; };
  const occuper = pts => pts.slice(1).forEach(([x2, y2], k) => { const [x1, y1] = pts[k], v = x1 === x2, a = Math.min(v ? y1 : x1, v ? y2 : x2), b = Math.max(v ? y1 : x1, v ? y2 : x2), u = v ? x1 : y1;
    for (let i = 0; i < nx; i++) for (let j = 0; j < ny; j++) { const n = i * ny + j, x = X[i], y = Y[j], r = X[i + 1], t = Y[j + 1];
      if (r !== undefined) { if (!v && Math.abs(y - u) < 13 && x < b && r > a) H[n] += (r - x) * 4 + 30; if (v && x < u + .5 && r > u + .5 && y >= a && y <= b) H[n] += 50; }
      if (t !== undefined) { if (v && Math.abs(x - u) < 13 && y < b && t > a) V[n] += (t - y) * 4 + 30; if (!v && y < u + .5 && t > u + .5 && x >= a && x <= b) V[n] += 50; } } });
  const chemin = d => {
    const but = new Map(); prises(d.vers, d.arrivee).forEach(q => { const k = q.e * 2 + q.v; if (!(but.get(k)?.p <= q.p)) but.set(k, q); });
    const prix = new Float64Array(nx * ny * 2).fill(Infinity), dou = new Int32Array(nx * ny * 2).fill(-1), part = new Map(), tas = [];
    const b = d.vers, reste = s => { const x = X[(s >> 1) / ny | 0], y = Y[(s >> 1) % ny]; return Math.max(b.x - x, x - b.x - b.w, 0) + Math.max(b.y - y, y - b.y - b.h, 0); }; // au moins cette distance : on cherche d'abord vers le but
    const monter = (p, s) => { let i = tas.push([p + reste(s), s, p]) - 1; while (i) { const h = i - 1 >> 1; if (tas[h][0] <= tas[i][0]) break; [tas[h], tas[i]] = [tas[i], tas[h]]; i = h; } };
    const sortir = () => { const r = tas[0], z = tas.pop(); if (tas.length) { tas[0] = z; for (let i = 0; ;) { let m = i; for (const f of [2 * i + 1, 2 * i + 2]) if (f < tas.length && tas[f][0] < tas[m][0]) m = f; if (m === i) break; [tas[m], tas[i]] = [tas[i], tas[m]]; i = m; } } return r; };
    prises(d.de, d.depart).forEach(q => { const s = q.e * 2 + q.v; if (q.p < prix[s]) { prix[s] = q.p; part.set(s, q); monter(q.p, s); } });
    let mieux = Infinity, fin = -1;
    while (tas.length) {
      const [vise, s, p] = sortir(); if (vise >= mieux) break; if (p > prix[s]) continue; const g = but.get(s); if (g && p + g.p < mieux) { mieux = p + g.p; fin = s; }
      const n = s >> 1, v = s & 1, i = n / ny | 0, j = n % ny, aller = (t, c) => { if (p + c < prix[t]) { prix[t] = p + c; dou[t] = s; part.delete(t); monter(p + c, t); } };
      aller(s ^ 1, 60); if (v) { if (j + 1 < ny) aller(s + 2, V[n]); if (j) aller(s - 2, V[n - 1]); } else { if (i + 1 < nx) aller(s + 2 * ny, H[n]); if (i) aller(s - 2 * ny, H[n - ny]); }
    }
    if (fin < 0) return null; const g = but.get(fin), pts = [[g.px, g.py]]; let s = fin; for (; ; s = dou[s]) { pts.push([X[(s >> 1) / ny | 0], Y[(s >> 1) % ny]]); if (part.has(s)) break; } const q = part.get(s); pts.push([q.px, q.py]);
    return pts.filter((a, k) => !k || a[0] !== pts[k - 1][0] || a[1] !== pts[k - 1][1]).filter((a, k, l) => { const b = l[k - 1], c = l[k + 1]; return !b || !c || !((a[0] === b[0] && a[0] === c[0]) || (a[1] === b[1] && a[1] === c[1])); });
  };
  const milieu = (c, a, l) => c[a] + c[l] / 2, loin = d => Math.abs(milieu(d.de, 'x', 'w') - milieu(d.vers, 'x', 'w')) + Math.abs(milieu(d.de, 'y', 'h') - milieu(d.vers, 'y', 'h'));
  return new Map([...demandes].sort((a, b) => !!b.premier - !!a.premier || loin(a) - loin(b)).map(d => { const p = chemin(d) || [[milieu(d.vers, 'x', 'w'), milieu(d.vers, 'y', 'h')], [milieu(d.de, 'x', 'w'), milieu(d.vers, 'y', 'h')], [milieu(d.de, 'x', 'w'), milieu(d.de, 'y', 'h')]]; occuper(p); return [d, p]; }));
};
const arrondi = pts => pts.map(([x, y], k) => {
  if (!k) return `M${x} ${y}`; if (k === pts.length - 1) return `L${x} ${y}`; const [a, b] = pts[k - 1], [c, d] = pts[k + 1], l1 = Math.hypot(a - x, b - y), l2 = Math.hypot(c - x, d - y), r = Math.min(12, l1 / 2, l2 / 2);
  return `L${x + (a - x) * r / l1} ${y + (b - y) * r / l1}Q${x} ${y} ${x + (c - x) * r / l2} ${y + (d - y) * r / l2}`;
}).join('');
const traits = () => {
  const l = [...places.values()], hub = places.get('hub'), demandes = l.flatMap(c => c.liens.map(x => ({ x, de: c, vers: hub })));
  // Le tuyau va de Cloudflare au cadre Spark, dans la machine : sur ces deux cases, il se dessine par-dessus. Cadre inconnu : il s'arrete a la machine.
  const t = tunnel(), c = t && places.get(R.machines.find(m => m.hote)?.id), n = places.get('nuage'); let orange = null;
  if (c) { const y0 = n.y + 118, [ha, hb] = cadreTunnel || [22, c.h - 22], y1 = Math.max(c.y + ha + 12, Math.min(c.y + hb - 12, y0)); orange = { premier: true, de: c, vers: n, passe: { y: [y0, y1] }, arrivee: { cotes: 'gd', entre: [117, 119] }, depart: { cotes: 'gd', entre: [ha + 11, hb - 11] } }; demandes.push(orange); }
  const chemins = acheminer(demandes);
  const dessin = (x, p) => { const c = x.c || net(x.net).c, i = `data-l="${esc(x.id)}" d="${p}" fill="none"`; return x.on ? `<path ${i} stroke="${c}" stroke-opacity=".2" stroke-width="6"/><path ${i} class="flow${x.id === 'internet' ? ' entre' : ''}" stroke="${c}" stroke-width="2.2" stroke-linecap="round"/>` : `<path ${i} stroke="#4A5868" stroke-width="2" stroke-dasharray="4 6"/>`; };
  let html = demandes.filter(d => d.x).map(d => dessin(d.x, arrondi(chemins.get(d)))).join(''), dessus = '';
  if (orange) {
    const pts = chemins.get(orange).map(p => [...p]), z = pts.at(-1); pts[0][0] += pts[0][0] > n.x + n.w / 2 ? -13 : 13; if (cadreTunnel) z[0] += z[0] > c.x + c.w / 2 ? -19 : 19;
    const q = `data-l="tunnel" d="${arrondi(pts)}" fill="none"`, tuyau = t.ok ? `<path ${q} stroke="${TUNNEL}" stroke-opacity=".25" stroke-width="10"/><path ${q} class="flow" stroke="${TUNNEL}" stroke-width="3.5" stroke-linecap="round"/>` : `<path ${q} stroke="#4A5868" stroke-width="2" stroke-dasharray="4 6"/>`;
    html += tuyau; dessus = `<clipPath id="surCases">${[n, c].map(k => `<rect x="${k.x}" y="${k.y}" width="${k.w}" height="${k.h}"/>`).join('')}</clipPath><g clip-path="url(#surCases)">${tuyau}</g>`;
  }
  const pts = [...chemins.values()].flat(); toile = [Math.max(...l.map(k => k.x + k.w + 40), ...pts.map(p => p[0] + 20)), Math.max(570, ...l.map(k => k.y + k.h + 24), ...pts.map(p => p[1] + 20))];
  return { dessous: `<defs><pattern id="pts" width="24" height="24" patternUnits="userSpaceOnUse"><circle cx="1" cy="1" r="1" fill="#1C2733"/></pattern></defs><rect width="100%" height="100%" fill="url(#pts)"/>${html}`, dessus };
};
/* Deplacer une case : a la souris en la tirant, au doigt en appuyant un instant avant de tirer. Un simple clic ouvre toujours la fiche. */
let prise = null, avale = false, enregistre = 0;
const toiler = () => { const st = $('#stage'); st.dataset.w = toile[0]; st.dataset.h = toile[1]; st.style.width = toile[0] + 'px'; st.style.height = toile[1] + 'px'; };
const saisir = () => {
  const p = prise, st = $('#stage'); if (!p?.n.isConnected) { prise = null; return; } const k = st.getBoundingClientRect(), f = $('#fit');
  Object.assign(p, { tient: true, s: k.width / st.offsetWidth, avant: new Map([...places.values()].map(c => [c, [c.x, c.y, c.w, c.h]])) }); p.st0 = k.left; p.dx = (p.x - k.left) / p.s - p.c.x; p.dy = (p.y - k.top) / p.s - p.c.y;
  f.style.margin = `0 0 0 ${f.offsetLeft - $('#map').clientLeft}px`; p.n.classList.add('tenue'); document.body.classList.add(p.large ? 'elargit' : 'deplace'); try { p.n.setPointerCapture(p.id); } catch { /* doigt deja leve */ } requestAnimationFrame(suivreCase);
};
/* Pres d'une autre case, elle s'aligne dessus. */
const aligner = (v, l) => { const p = l.reduce((a, b) => Math.abs(b - v) < Math.abs(a - v) ? b : a, Infinity); return Math.round(Math.abs(p - v) <= 8 ? p : v); };
const placerCase = (c, x, y) => {
  const o = [...places.values()].filter(k => k !== c); c.x = Math.min(8000, aligner(x, o.flatMap(k => [k.x, k.x + k.w - c.w, k.x + k.w / 2 - c.w / 2]))); c.y = Math.min(8000, aligner(y, o.flatMap(k => [k.y, k.y + k.h + 30, k.y - 30 - c.h])));
};
/* Le bord droit d'une case regle sa largeur. Les cases qu'elle rencontre se poussent, a droite ou en dessous ; pres de la largeur d'une autre, elle la prend. */
const elargir = (p, x) => {
  const c = p.c, [, , w0] = p.avant.get(c), o = [...places.values()].filter(k => k !== c && !FIXES.includes(k.cle)), w = Math.min(800, Math.max(270, aligner(w0 + x - p.x0 / p.s, [LARGEUR, ...o.map(k => p.avant.get(k)[2])]))), n = p.n;
  c.w = w; n.style.width = w + 'px'; if (n.matches('.box, .groupe')) { n.style.height = 'auto'; c.h = n.offsetHeight + 4; }
  const faits = [c], bord = k => p.avant.get(k)[0] + p.avant.get(k)[2];
  [...places.values()].filter(k => k !== c).map(k => { [k.x, k.y] = p.avant.get(k); return k; }).sort((a, b) => a.x + a.y - b.x - b.y).forEach(k => {
    for (let q, i = 0; i < 60 && (q = faits.find(f => croise(k, f, croise(avantCase(p, k), avantCase(p, f), 24) ? 0 : 24))); i++) if (p.avant.get(k)[0] >= bord(q)) k.x = q.x + q.w + 24; else k.y = q.y + q.h + 24;
    faits.push(k);
  });
};
const FIXES = ['hub', 'internet'], avantCase = (p, k) => { const [x, y, w, h] = p.avant.get(k); return { x, y, w, h }; };
/* La carte n'a pas de bord : une case tiree plus a gauche ou plus haut pousse le dessin, qui s'agrandit de ce cote. */
const decaler = (dx, dy) => places.forEach(k => { k.x += dx; k.y += dy; });
const redessiner = () => { const t = traits(); $$('#stage > .node').forEach(n => { const k = places.get(n.dataset.cle); n.style.left = k.x + 'px'; n.style.top = k.y + 'px'; n.style.width = k.w + 'px'; n.style.height = k.h + 'px'; }); [['dessous', t.dessous], ['dessus', t.dessus]].forEach(([k, h]) => { const e = $(`#stage > .${k}`); e.setAttribute('width', toile[0]); e.setAttribute('height', toile[1]); e.innerHTML = h; }); toiler(); $('#fit').style.width = toile[0] * prise.s + 'px'; $('#fit').style.height = toile[1] * prise.s + 'px'; };
const suivreCase = () => {
  const p = prise; if (!p?.tient) return; if (!p.n.isConnected) { lacher(false); return; }
  const m = $('#map'), k = m.getBoundingClientRect(), bord = (v, a, b) => v < a + 36 ? -10 : v > b - 36 ? 10 : 0; // au bord, la carte defile
  m.scrollBy(bord(p.x, Math.max(0, k.left), Math.min(innerWidth, k.right)), bord(p.y, Math.max(0, k.top), Math.min(innerHeight, k.bottom)));
  const st = $('#stage').getBoundingClientRect(), x = p.c.x, y = p.c.y, w = p.c.w; if (p.large) { elargir(p, (p.x - (st.left - p.st0)) / p.s); if (p.c.w !== w) redessiner(); requestAnimationFrame(suivreCase); return; } placerCase(p.c, (p.x - st.left) / p.s - p.dx, (p.y - st.top) / p.s - p.dy);
  const gx = Math.min(14, Math.max(0, 24 - p.c.x)), gy = Math.min(14, Math.max(0, 24 - p.c.y));
  if (gx || gy) { // ce que l'on ajoute a gauche se retire de la marge, puis se defile : les autres cases ne bougent pas a l'ecran
    decaler(gx, gy); const f = $('#fit'), marge = parseFloat(f.style.marginLeft) || 0, pris = Math.min(marge, gx * p.s); redessiner(); f.style.marginLeft = marge - pris + 'px'; m.scrollLeft += gx * p.s - pris; m.scrollTop += gy * p.s;
  } else if (p.c.x !== x || p.c.y !== y) redessiner();
  requestAnimationFrame(suivreCase);
};
/* Lachee sur une autre case, elle va a la place libre la plus proche. */
const degager = c => {
  const o = [...places.values()].filter(k => k !== c), pris = (x, y) => o.some(k => croise({ ...c, x, y }, k, 12)); if (!pris(c.x, c.y)) return;
  const xs = [c.x, ...o.flatMap(k => [k.x - c.w - 30, k.x + k.w + 30])], ys = [c.y, ...o.flatMap(k => [k.y - c.h - 30, k.y + k.h + 30])], loin = ([x, y]) => Math.hypot(x - c.x, y - c.y);
  [c.x, c.y] = xs.flatMap(x => ys.map(y => [Math.round(x), Math.round(y)])).filter(([x, y]) => !pris(x, y)).sort((a, b) => loin(a) - loin(b))[0];
};
const lacher = garder => {
  const p = prise; prise = null; if (!p) return; clearTimeout(p.tempo); if (!p.tient) return;
  document.body.classList.remove('deplace', 'elargit'); avale = true; setTimeout(() => { avale = false; }, 300);
  if (!p.n.isConnected) return; if (garder) { if (!p.large) degager(p.c); const l = [...places.values()]; decaler(40 - Math.min(...l.map(k => k.x)), 24 - Math.min(...l.map(k => k.y))); } else p.avant.forEach(([x, y, w, h], k) => { Object.assign(k, { x, y, w, h }); });
  prise = p; redessiner(); prise = null; p.n.classList.remove('tenue'); ajuster();
  if (garder && [...p.avant].some(([k, [x, y, w]]) => k.x !== x || k.y !== y || k.w !== w)) garderPlaces();
};
/* La premiere fois, toutes les places partent : rien d'autre ne bougera ensuite. Apres, seulement ce qui a change. */
const garderPlaces = async () => {
  const d = R.disposition || {}, neuf = Object.fromEntries([...places.values()].map(c => [c.cle, [Math.round(c.x), Math.round(c.y), ...(FIXES.includes(c.cle) || c.w === LARGEUR ? [] : [Math.round(c.w)])]])), l = Object.entries(neuf).filter(([k, v]) => String(d[k]) !== String(v)); R.disposition = { ...d, ...neuf }; enregistre++;
  try { for (let i = 0; i < l.length; i += 40) { while (ecritEnCours) await attendre(60); if (!await ecrire({ action: 'placer', places: Object.fromEntries(l.slice(i, i + 40)) }, '', () => {})) { recu = ''; R.disposition = d; break; } } }
  finally { if (!--enregistre && !prise && !scanEnCours && tab === 'carte') montrer(); }
};
const voyants = () => {
  const v = [], reseaux = [...new Set(R.machines.flatMap(m => m.liens.map(l => l.net)))];
  v.push(`<div class="light${R.internet?.ok === false ? ' bad' : ''}" data-v="internet"><span class="dot${R.internet?.ok === false ? ' carre' : ''}" style="background:var(--${R.internet?.ok === false ? 'red' : 'green'})"></span><div><small>Internet</small><b>${R.internet?.ok === false ? 'Ne répond plus' : 'En ligne'}</b></div></div>`);
  reseaux.filter(r => r !== 'local').forEach(r => { const l = R.machines.filter(m => m.liens.some(x => x.net === r)), main = l.every(m => m.main), on = l.filter(m => m.enLigne).length; v.push(`<div class="light" data-v="${esc(r)}"><span class="dot" style="background:${net(r).c}"></span><div><small>${esc(net(r).nom)}</small><b>${main ? `${l.length} non vérifiée${l.length > 1 ? 's' : ''}` : accord(net(r).nom) ? `${on} machine${on > 1 ? 's' : ''} sur ${l.length}` : `${pluriel(l.length, 'machine')}, pas encore relié`}</b></div></div>`); });
  if (R.sauvegarde) { const j = (Date.now() - R.sauvegarde.quand) / 864e5, k = j < 2 ? ['', 'green', ''] : ['warn', 'amber', 'losange']; v.push(`<div class="light ${k[0]}"><span class="dot ${k[2]}" style="background:var(--${k[1]})"></span><div><small>${esc(R.sauvegarde.nom)}</small><b>${depuis(R.sauvegarde.quand)}</b></div></div>`); }
  const arr = R.services.filter(s => s.etat === 'arrete').length;
  if (arr) v.push(`<button type="button" class="light bad" data-act="versOutils"><span class="dot carre" style="background:var(--red)"></span><div><small>Arrêté</small><b>${arr} conteneur${arr > 1 ? 's' : ''}</b></div></button>`);
  const k = manques().length; if (k) v.push(`<button type="button" class="light" data-act="completerTout"><span class="dot losange" style="background:var(--amber)"></span><div><small>À compléter</small><b>${pluriel(k, 'info')}</b></div></button>`);
  return `<div class="lights">${v.join('')}</div>`;
};
const etroit = () => innerWidth < 760;
const vueCarte = () => {
  const reseaux = [...new Set(R.machines.flatMap(m => m.liens.map(l => l.net)))];
  if (etroit()) return voyants() + `<div class="pile">${pilule('')}${boite('')}${nuage('')}${[...ailleurs(), ...ordis()].map(m => carteMachine(m, true)).join('')}${mobiles().length ? groupeMobiles(mobiles()) : ''}${emplacements().map(e => carteVide(e)).join('')}</div>`;
  const trait = (c, n, d = '6 4') => `<span><svg aria-hidden="true" width="26" height="6"><line x1="0" y1="3" x2="26" y2="3" stroke="${c}" stroke-width="2.5" stroke-dasharray="${d}"/></svg>${n}</span>`, p = plan();
  return voyants() + `<div class="mapbar"><div class="zoom" role="group" aria-label="Zoom de la carte"><button type="button" data-act="zout" aria-label="Dézoomer">−</button><button type="button" data-act="zin" aria-label="Zoomer">+</button>${rangee() ? '<button type="button" class="ranger" data-act="ranger">Ranger tout seul</button>' : ''}</div><div class="legend">${trait('#34D399', 'Internet')}${reseaux.map(r => trait(net(r).c, esc((r === 'local' ? '' : 'Réseau privé ') + net(r).nom))).join('')}${tunnel() ? trait(TUNNEL, 'Tunnel Cloudflare') : ''}${trait('#4A5868', 'Hors ligne', '3 4')}<button type="button" class="plusmachine" data-act="formMachine">+ Ajouter une machine</button></div></div><div class="map" id="map"><div class="fit" id="fit"><div class="stage" id="stage" data-w="${p.W}" data-h="${p.Ht}" style="width:${p.W}px;height:${p.Ht}px">${p.html}</div></div></div>`;
};
/* Au repos, la carte montre tout le parc d'un coup. Sur un petit écran, elle garde une taille lisible et se fait défiler. */
const baseZoom = () => { const m = $('#map'), l = (m.clientWidth - 2) / $('#stage').dataset.w, h = (innerHeight - m.getBoundingClientRect().top - scrollY - 24) / $('#stage').dataset.h; return Math.max(.3, Math.min(l, 1.2, Math.max(h, .72))); };
const ajuster = () => { const st = $('#stage'); if (!st) return; const s = zoom ?? baseZoom(), f = $('#fit'), l = st.dataset.w * s; st.style.transform = `scale(${s})`; f.style.width = l + 'px'; f.style.height = st.dataset.h * s + 'px'; f.style.margin = l < $('#map').clientWidth ? '0 auto' : '0'; };

/* ---------- Outils ---------- */
const retrait = (q, id) => `<button type="button" class="ouvrir" data-act="retirerFiche" data-quoi="${q}" data-id="${esc(id)}">Retirer</button>`;
const etiq = ([c, t]) => `<span class="tag ${c}">${t}</span>`;
const options = (l, v, vide) => `<option value="">${vide}</option>` + l.map(([k, t]) => `<option value="${esc(k)}"${k === v ? ' selected' : ''}>${esc(t)}</option>`).join('');
const ligneOutil = s => {
  const arr = s.etat === 'arrete', ou = [aPreciser(s) ? '' : s.usage, arr ? 'arrêté' : '', s.source === 'main' ? 'ajouté à la main' : ''].filter(Boolean).join(' · ');
  const droite = aPreciser(s) ? `<select data-prec="usage" data-id="${esc(s.id)}" aria-label="Usage de ${esc(s.nom)}">${options(USAGES.map(u => [u, u]), s.usage, 'Usage ?')}</select><select data-prec="prix" data-id="${esc(s.id)}" aria-label="Prix de ${esc(s.nom)}">${options([['gratuit', 'Gratuit'], ['payant', 'Payant']], s.prix, 'Prix ?')}</select>` : etiq(PRIX[s.prix]);
  const lien = adresseSure(s.url) ? `<button type="button" class="ouvrir" data-act="ouvrir" data-id="${esc(s.id)}">Ouvrir</button>` : '';
  return `<div class="item${arr ? ' stop' : ''}${aPreciser(s) ? ' new' : ''}">${logo(s.nom)}<div class="qui">${esc(s.nom)}<small>${esc(ou)}</small></div>${lien}<div class="infos">${etiq(TYPES[s.type])}${droite}</div></div>`;
};
const FILTRES = { tout: ['Tout', () => true], machines: ['Sur mes machines', s => s.type !== 'enligne'], cloud: ['Cloud', s => s.type === 'enligne'], preciser: ['À préciser', aPreciser] };
const rangOutil = s => {
  const p = aPreciser(s), m = mach(s.machine), sel = (q, l, v, vide) => `<select data-prec="${q}" data-id="${esc(s.id)}" aria-label="${vide.replace(' ?', '')} de ${esc(s.nom)}">${options(l, v, vide)}</select>`;
  return `<tr class="${p ? 'new' : ''}"><td class="outil"><span>${logo(s.nom)}${esc(s.nom)}${s.etat === 'arrete' ? '<span class="tag arret">Arrêté</span>' : ''}</span></td>
  <td data-l="Où">${m ? `<button type="button" class="versmach" data-act="machine" data-id="${esc(m.id)}">${esc(m.nom)}</button>` : 'Cloud'}</td><td data-l="Comment">${etiq(TYPES[s.type])}</td>
  <td data-l="Usage">${p ? sel('usage', USAGES.map(u => [u, u]), s.usage, 'Usage ?') : esc(s.usage)}</td><td data-l="Prix">${p ? sel('prix', [['gratuit', 'Gratuit'], ['payant', 'Payant']], s.prix, 'Prix ?') : etiq(PRIX[s.prix])}</td>
  <td class="act">${adresseSure(s.url) ? `<button type="button" class="ouvrir" data-act="ouvrir" data-id="${esc(s.id)}">Ouvrir</button>` : ''}${s.source === 'main' ? retrait('service', s.id) : ''}</td></tr>`;
};
const vueOutils = () => {
  const l = R.services.filter(FILTRES[filtre][1]).sort((a, b) => aPreciser(b) - aPreciser(a) || a.nom.localeCompare(b.nom, 'fr') || nomMach(a.machine).localeCompare(nomMach(b.machine), 'fr'));
  return `<section class="panel"><div class="ligne"><h2>Outils</h2><button type="button" class="btn" data-act="ajoutOutil">Ajouter un service</button></div>
  <p class="note">Les conteneurs arrivent tout seuls avec le scan. Ajoute seulement ce qu'il ne peut pas voir : un service cloud, ou une appli installée sans conteneur.</p>
  <div class="pick" role="group" aria-label="Filtrer">${Object.entries(FILTRES).map(([k, [t, f]]) => `<button type="button" data-filtre="${k}" aria-pressed="${k === filtre}">${t} · ${R.services.filter(f).length}</button>`).join('')}</div>
  ${l.length ? `<table class="outils"><thead><tr><th>Outil</th><th>Où</th><th>Comment</th><th>Usage</th><th>Prix</th><th><span class="cache">Lien</span></th></tr></thead><tbody>${l.map(rangOutil).join('')}</tbody></table>` : `<p class="note">${filtre === 'cloud' ? 'Aucun service cloud pour l\'instant.' : 'Rien ici.'}</p>`}</section>`;
};

/* ---------- Domaines ---------- */
const tableDomaines = (l = R.domaines, vu = '') => `<div class="scroll"><table class="domaines"><thead><tr><th>Domaine</th>${vu === 'sites' ? '' : '<th>Pointe vers</th>'}${vu === 'gere' ? '' : '<th>Bureau d\'enregistrement</th>'}<th>Expire le</th>${vu ? '' : '<th>Trouvé par</th>'}</tr></thead><tbody>${[...l].sort((a, b) => (a.expire || 9e15) - (b.expire || 9e15)).map(d => { const j = d.expire ? Math.ceil((d.expire - Date.now()) / 864e5) : null; return `<tr><td>${esc(d.nom)}</td>${vu === 'sites' ? '' : `<td data-l="Pointe vers">${esc(d.cible || 'Nulle part')}</td>`}${vu === 'gere' ? '' : `<td data-l="Bureau">${esc(d.bureau || '–')}</td>`}<td data-l="Expire le">${d.expire ? jour(d.expire) : `<button type="button" class="ouvrir" data-act="completer" data-nom="${esc(d.nom)}">Compléter</button>`}${j !== null && j < 45 ? ` <span class="tag paid">dans ${j} jours</span>` : ''}</td>${vu ? '' : `<td data-l="Trouvé par">${d.source === 'main' ? `Ajouté à la main ${retrait('domaine', d.nom)}` : esc(d.source)}</td>`}</tr>`; }).join('')}</tbody></table></div>`;
const REGISTRAIRES = ['Cloudflare', 'OVH'];
const origineDomaines = () => { const l = REGISTRAIRES.filter(accord), m = REGISTRAIRES.map(n => `<button type="button" class="ouvrir" data-act="autoriser" data-n="${n}">${accord(n) ? 'Gérer' : 'Relier'} ${n}</button>`).join(' '); return `${l.length ? `Noms trouvés par ${l.join(' et ')}.` : 'Relie le service où tu gères tes domaines pour les trouver tout seuls, ou ajoute-les ici.'} ${m}`; };
const vueDomaines = () => `<section class="panel"><div class="ligne"><h2>Noms de domaine</h2><button type="button" class="btn" data-act="ajoutDomaine">Ajouter un domaine</button></div>
  <p class="note">${origineDomaines()} Le bureau d'enregistrement et la date viennent du registre public des domaines, dans les minutes qui suivent. Certaines extensions, comme .eu, ne les donnent pas : complète-les ici.</p>
  ${R.domaines.length ? tableDomaines() : '<p class="note">Aucun domaine trouvé pour l\'instant.</p>'}</section>`;

/* ---------- Historique ---------- */
const journal = l => `<ul class="journal">${l.map(e => `<li><time datetime="${new Date(e.quand).toISOString()}">${quand(e.quand)}</time><span>${esc(e.texte)}</span></li>`).join('')}</ul>`;
const vueHisto = () => `<section class="panel"><h2>Ce qui a changé</h2>${R.evenements.length ? journal(R.evenements) : '<p class="note">Rien pour l\'instant.</p>'}</section>`;

/* ---------- Affichage ---------- */
const pret = () => !!(R && parc && R.scan);
const entete = () => { const h = $('#nomParc'), p = pret(), t = p ? parc : 'Infra Room'; if (h.dataset.t !== t) { h.dataset.t = t; h.innerHTML = p ? `<button type="button" class="renommer" data-act="nommerParc" title="Changer le nom">${esc(parc)}</button>` : t; } $('#surtitre').textContent = p ? 'Infra Room' : 'Spark'; if (scanEnCours) return; $('#sub').textContent = panne ? 'Spark ne répond pas' : !p ? 'Aucun scan pour l\'instant' : `Dernier scan ${depuis(R.scan)} · ${pluriel(R.machines.length, 'machine')}`; $('#btnScan').hidden = $('#btnConn').hidden = $('#btnAjout').hidden = $('nav').hidden = !p; };
const montrer = () => {
  if (scanEnCours) finDecouverte();
  entete();
  $$('nav button').forEach(b => b.setAttribute('aria-pressed', b.dataset.tab === tab));
  if (!R) { $('#vue').innerHTML = `<section class="panel accueil"><h2>${panne ? 'Spark ne répond pas' : 'Chargement…'}</h2>${panne ? '<p>Vérifie que la machine de Spark est allumée et que Tailscale est actif sur cet appareil.</p><button type="button" class="btn main" data-act="reessayer">Réessayer</button>' : ''}</section>`; return; }
  if (!pret()) { $('#vue').innerHTML = `<section class="panel accueil"><h2>Bienvenue</h2><p>Infra Room cherche ta box, tes machines et ce qui tourne dessus, puis dessine la carte tout seul. Ensuite, des « + » sur la carte montrent ce que tu peux compléter, quand tu veux.</p><form id="fParc"><label class="champ">Nom de ton parc<input name="nom" required maxlength="40" autocomplete="off" value="${esc(parc)}" placeholder="Par exemple : Parc de l'atelier"></label><button class="btn main">Commencer</button></form></section>`; return; }
  const m = $('#map'), ici = m && [m.scrollLeft, m.scrollTop];
  $('#vue').innerHTML = { carte: vueCarte, outils: vueOutils, domaines: vueDomaines, histo: vueHisto }[tab]();
  if (tab === 'carte') { ajuster(); if (ici && $('#map')) [$('#map').scrollLeft, $('#map').scrollTop] = ici; }
};

/* ---------- Decouverte : le releve est deja recu, on le montre piece par piece ---------- */
const pluriel = (n, mot) => `${n} ${mot}${n > 1 ? 's' : ''}`;
const bilan = () => `${pluriel(R.machines.length, 'machine')}, ${pluriel(R.services.filter(s => s.type === 'conteneur').length, 'conteneur')}`;
const calme = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
let suivre = false, passage = 0;
['wheel', 'touchmove', 'keydown'].forEach(t => addEventListener(t, () => { suivre = false; }, { passive: true }));
const boutonScan = on => { const b = $('#btnScan'); b.disabled = on; b.textContent = on ? 'Scan en cours…' : 'Scanner maintenant'; };
const finDecouverte = () => { scanEnCours = false; passage++; $('#vue').classList.remove('decouvre'); const b = $('#scanbar'); b.hidden = true; b.classList.remove('calme', 'fini'); $('#scanTexte').parentNode.setAttribute('aria-hidden', 'true'); boutonScan(false); };
const debutScan = () => { scanEnCours = true; suivre = true; boutonScan(true); $('#scanTexte').textContent = ''; $('#scanCompte').textContent = ''; $('#scanbar').hidden = false; return ++passage; };
const cadrer = e => { if (suivre) e.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: calme() ? 'auto' : 'smooth' }); };
/* Fin de scan : la page revient en haut ; si la fenetre est trop petite, juste assez bas pour voir la carte entiere. */
const revenirEnHaut = () => { const m = $('#map'); let y = 0; if (m) { m.scrollTop = 0; const c = m.getBoundingClientRect(); y = Math.max(0, Math.min(c.bottom + scrollY + 16 - innerHeight, c.top + scrollY - 8)); } if (suivre) scrollTo({ top: y, behavior: calme() ? 'auto' : 'smooth' }); };
/* Sans option : premiere decouverte. Avec { vus } : seules les nouvelles machines arrivent. { remplir } : cartes que l'agent complete. { box } : details de la box. */
const decouvrir = async (o = {}) => {
  const moi = debutScan(), vue = $('#vue'), partiel = !!o.vus, vus = o.vus || new Set(), remplir = o.remplir || new Set();
  const toutes = $$('.name', vue).map(b => [mach(b.dataset.id), b.closest('.box')]), boites = toutes.filter(([m]) => !vus.has(m.id) || remplir.has(m.id));
  const allure = Math.min(1, 6 / Math.max(1, boites.length)); /* beaucoup de machines : on accelere */
  const pause = async (ms, a = allure) => { await attendre(ms * a); return moi === passage; };
  const dire = t => { $('#scanTexte').textContent = t; }, voir = (...l) => l.flat().forEach(e => e?.classList.add('vu'));
  const ligne = id => $$(`[data-l="${CSS.escape(id)}"]`, vue), voyant = id => $(`[data-v="${CSS.escape(id)}"]`, vue);
  const tracer = id => { const l = ligne(id); if (!calme() && l.length > 1) l.filter(p => !p.classList.contains('flow')).forEach(p => { const L = p.getTotalLength(); p.animate([{ strokeDasharray: `${L} ${L}`, strokeDashoffset: L }, { strokeDasharray: `${L} ${L}`, strokeDashoffset: 0 }], { duration: 380, easing: 'ease-out' }); }); voir(l); };
  const parts = b => $$('.meta, .sys, .badge, .gauges, .cadre, .chip, :scope > .manque', b), cacher = l => l.forEach(e => e?.setAttribute('data-r', ''));
  const vues = toutes.map(([m]) => m).filter(m => vus.has(m.id)), nbCont = m => R.services.filter(s => s.machine === m.id && s.type === 'conteneur').length;
  let nc = vues.filter(m => !remplir.has(m.id)).reduce((a, m) => a + nbCont(m), 0);
  const compter = () => { $('#scanCompte').textContent = `${pluriel(vues.length, 'machine')} · ${pluriel(nc, 'conteneur')}`; };
  if (!partiel) cacher($$('.light, .mapbar, .pill, .hub, .hub > *, .nuage, [data-l], .box, .groupe', vue));
  boites.forEach(([m, b]) => { cacher(parts(b)); if (!remplir.has(m.id)) { cacher([b]); cacher(ligne(m.id)); m.liens.forEach(l => { if (!vues.some(x => x.liens.some(y => y.net === l.net))) cacher([voyant(l.net)]); }); } });
  if (o.box) cacher($$('.hub > :not(.t)', vue));
  vue.classList.add('decouvre'); $('#sub').textContent = 'Scan en cours';
  if (!partiel) {
    dire('Je vérifie Internet'); if (!await pause(350, 1)) return;
    voir($('.pill', vue), voyant('internet')); if (!await pause(450, 1)) return;
    dire('Je cherche ta box'); tracer('internet'); if (!await pause(400, 1)) return;
    voir($('.hub', vue)); if (!await pause(200, 1)) return;
    dire(`Box trouvée : ${R.box.nom}`); for (const e of $$('.hub > *', vue)) { voir(e); if (!await pause(200, 1)) return; }
    dire('Je regarde la machine où tourne Spark'); if (!await pause(700, 1)) return;
  } else { dire(o.texte || 'Je complète la carte'); compter(); if (!await pause(700, 1)) return; }
  if (o.box) for (const e of $$('.hub > :not(.t)', vue)) { voir(e); if (!await pause(300, 1)) return; }
  for (const [m, b] of boites) {
    b.classList.add('lecture'); cadrer(b);
    if (!remplir.has(m.id)) {
      dire(`Machine trouvée : ${m.nom}`); tracer(m.id); if (!await pause(260)) return;
      voir(b, b.closest('.groupe')); vues.push(m); compter();
      m.liens.forEach(l => { const v = voyant(l.net); if (!v) return; const t = vues.filter(x => x.liens.some(y => y.net === l.net)), on = t.filter(x => x.enLigne).length; if (accord(net(l.net).nom)) $('b', v).textContent = `${pluriel(on, 'machine')} sur ${t.length}`; voir(v); });
    } else dire(`${m.nom} : l'agent est arrivé`);
    if (!await pause(320)) return;
    dire(`${m.nom} : ${systeme(m)}`); voir($('.top .meta', b), $('.sys', b)); if (!await pause(300)) return;
    voir($$(':scope > .meta, :scope > .manque', b), $('.gauges', b));
    if (m.enLigne && m.agent) { dire(`${m.nom} : mémoire et disque`); if (!await pause(380)) return; }
    voir($$('.cadre', b));
    for (const c of $$('.chip', b)) { const nom = c.classList.contains('plus') ? '' : c.lastChild.textContent.split(' · ')[0]; if (nom) dire(`${m.nom} : ${nom} tourne dessus`); voir(c); if (!await pause(150)) return; }
    nc += nbCont(m); compter();
    if (!m.enLigne) dire(`${m.nom} : ${partie(m) ? 'plus dans Tailscale' : 'hors ligne'}`);
    voir($('.badge', b)); b.classList.remove('lecture'); if (!await pause(m.enLigne && m.agent ? 220 : 350)) return;
  }
  dire('Scan terminé'); for (const e of $$('[data-r]:not(.vu)', vue)) { voir(e); if (!await pause(70, 1)) return; }
  if (!await pause(350, 1)) return;
  R.scan = Date.now(); finDecouverte(); entete(); revenirEnHaut(); annoncer(o.fin || `Scan terminé : ${bilan()}`);
};
/* Scans suivants : la carte ne bouge pas. Un petit panneau dit ce que Spark relit, puis ce qu'il a trouve. */
const lecture = (n, bon) => () => C[n] === 'refusee' ? ['accès refusé', 1] : bon();
const LECTURES = () => {
  const mesurees = () => R.machines.filter(m => m.agent && m.enLigne && !muette(m)).length;
  return [
    ['Internet', () => R.internet?.ok === false ? ['ne répond plus', 1] : ['répond']],
    accord('Box') && [R.box.nom, lecture('Box', () => Date.now() - (R.box.lue || 0) > 9e5 ? ['pas de réponse', 1] : [pluriel(R.appareils.filter(a => a.actif).length, 'appareil')])],
    ...RESEAUX.filter(accord).map(n => [n, lecture(n, () => { const l = R.machines.filter(m => m.liens.some(x => net(x.net).nom === n)); return [`${l.filter(m => m.enLigne).length} en ligne sur ${l.length}`]; })]),
    accord('Beszel') && ['Mémoire et disque', lecture('Beszel', () => [pluriel(mesurees(), 'machine')])],
    accord('Coolify') && ['Coolify', lecture('Coolify', () => [pluriel(R.services.filter(s => s.id.startsWith('coolify-')).length, 'conteneur')])],
    ...REGISTRAIRES.filter(accord).map(n => [n, lecture(n, () => [pluriel(R.domaines.filter(d => d.source === n).length, 'domaine')])])
  ].filter(Boolean);
};
/* Spark ne voit seul que sa propre machine : tant qu'aucun reseau n'est relie, le scan le dit au lieu de laisser croire qu'il n'y a rien d'autre. */
const seulIci = () => { const n = R.machines.length < 2 && RESEAUX.find(x => W.detecte[x] && enAttente(x)); return n ? `Une seule machine pour l'instant. Pour voir les autres, clique sur « Machines de ${n} »` : ''; };
const relire = async () => {
  const debut = R.evenements[0]?.quand || 0, l = LECTURES(), moi = debutScan(), barre = $('#scanbar'), liste = $('#scanListe'), texte = $('#scanTexte');
  suivre = false; barre.classList.add('calme'); texte.parentNode.removeAttribute('aria-hidden'); $('#sub').textContent = 'Scan en cours'; texte.textContent = 'Je relis ton parc';
  liste.innerHTML = l.map(([n]) => `<li><span>${esc(n)}</span><i>…</i></li>`).join('');
  const e = await appeler('scan', {}).catch(() => null), garde = moi === passage; if (garde) finDecouverte();
  if (!e) { entete(); return annoncer('Le scan n\'a pas abouti : Spark ne répond pas'); }
  recevoir(e); montrer(); const n = R.evenements.filter(x => x.quand > debut), ids = new Set(n.map(x => x.machine).filter(Boolean));
  const dit = n.length ? `${n[0].texte}${n.length > 1 ? `, et ${pluriel(n.length - 1, 'autre')} changement${n.length > 2 ? 's' : ''}` : ''}` : seulIci() || 'Rien n\'a changé';
  if (!garde) return annoncer(`Scan terminé : ${dit}`);
  const ici = passage; barre.classList.add('calme', 'fini'); barre.hidden = false; texte.parentNode.removeAttribute('aria-hidden');
  $$('#vue .name').forEach(b => { if (ids.has(b.dataset.id)) b.closest('.box')?.classList.add('change'); });
  for (const [k, li] of $$('li', liste).entries()) { const [t, mal] = l[k][1](); li.lastChild.textContent = t; li.className = mal ? 'vu mal' : 'vu'; await attendre(calme() ? 0 : 160); if (ici !== passage) return; }
  texte.textContent = dit; await attendre(6000); if (ici === passage) finDecouverte();
};
/* La carte se met a jour seule (Spark refait un scan toutes les 5 minutes), sans jamais deranger une saisie. */
const rafraichir = async () => {
  if (document.hidden || scanEnCours || ecritEnCours || prise || enregistre || !coin.hidden || fen.open || document.activeElement?.matches('input, select') || (R && !pret())) return;
  try { const e = await appeler('etat'); if (scanEnCours || ecritEnCours || prise || enregistre || !coin.hidden || fen.open) return; if (JSON.stringify(e) !== recu) { recevoir(e); montrer(); } else if (panne) { panne = false; entete(); } }
  catch (x) { if (!panne) { panne = true; if (R) { entete(); annoncer('Spark ne répond pas : la carte n\'est plus à jour'); } else montrer(); } }
};

/* ---------- Fenetres ---------- */
const fen = $('#fen');
let ficheOuverte = '';
const ouvrirFen = html => { fermerCoin(); ficheOuverte = ''; fen.classList.remove('large'); fen.innerHTML = `<div class="fen">${html}</div><button type="button" class="croix" data-act="fermer" aria-label="Fermer">×</button>`; if (!fen.open) fen.showModal(); fen.scrollTop = 0; };
/* ---------- Le coin : petit panneau qui laisse la carte visible. Il ne s'ouvre que sur un clic. ---------- */
const coin = $('#coin'); let origine = null, retour = ''; /* retour : la fiche d'ou l'on vient, rouverte a la fermeture */
const fermerCoin = rendre => { if (coin.hidden) return; coin.hidden = true; delete coin.dataset.maj; coin.innerHTML = ''; document.body.classList.remove('aCoin'); $$('.choisi').forEach(e => e.classList.remove('choisi')); if (rendre && origine?.isConnected) origine.focus({ preventScroll: true });
  const f = retour; retour = ''; if (f === '#box') ficheBox(); else if (f.startsWith('#cloud')) rouvrirCloud(f); else if (f && mach(f)) ficheMachine(mach(f)); };
const ouvrirCoin = (titre, html, b) => {
  if (fen.open) { retour = b && fen.contains(b) ? ficheOuverte : ''; fen.close(); } else if (!(b && coin.contains(b))) retour = '';
  coin.classList.toggle('centre', !!retour); $('#toast').classList.remove('on'); delete coin.dataset.maj;
  $$('.choisi').forEach(e => e.classList.remove('choisi')); if (b && !coin.contains(b)) origine = b;
  const o = origine?.isConnected ? origine : null, r = o?.getBoundingClientRect(), z = o?.closest('.box, .hub, .nuage'); z?.classList.add('choisi');
  coin.classList.toggle('gauche', !!z && r.left + r.width / 2 > innerWidth / 2); /* jamais par-dessus ce qu'on vient de cliquer */
  coin.innerHTML = `<div class="fen"><h2 id="coinTitre" tabindex="-1">${titre}</h2>${html}</div><button type="button" class="croix" data-act="fermer" aria-label="Fermer">×</button>`;
  coin.hidden = false; coin.scrollTop = 0; document.body.classList.add('aCoin'); $('#coinTitre').focus({ preventScroll: true });
};
const pied = d => `<div class="pied"><div>${d}</div></div>`;
const bouton = (act, t, x = '', c = '') => `<button type="button" class="btn ${c}" data-act="${act}" ${x}>${t}</button>`;
const choixLigne = (act, t, d, x = '') => `<button type="button" class="rangee" data-act="${act}" ${x}><b>${t}</b><small>${d}</small></button>`;
/* ---------- Connexions et mesure : pas encore disponibles, l'ecran le dit ---------- */
const RESEAUX = ['Tailscale', 'NetBird'];
const ACCES = { Box: ['ta box', 'son débit et les appareils connectés chez toi', 'changer un réglage'], Tailscale: ['Tailscale', 'la liste de tes machines, leur adresse, leur système, et si elles sont en ligne', 'ajouter, retirer ou piloter une machine'], NetBird: ['NetBird', 'la liste de tes machines, leur adresse, leur système, et si elles sont en ligne', 'ajouter, retirer ou piloter une machine'], Beszel: ['Beszel', 'la mémoire et le disque de tes machines', 'piloter une machine ni ouvrir tes fichiers'], Coolify: ['Coolify', 'ce qui tourne sur ton serveur, et si ça marche', 'installer, arrêter ou supprimer une appli'], Cloudflare: ['Cloudflare', 'tes noms de domaine et vers quoi ils pointent', 'modifier un domaine'], OVH: ['OVH', 'la liste de tes noms de domaine', 'modifier un domaine'] };
/* Les connexions pretes. La cle saisie part droit dans le coffre de n8n (PUT /coffre/…) : elle n'est ni gardee ici, ni relue. */
const lien = (u, t) => `<a href="${u}" target="_blank" rel="noopener noreferrer">${t}</a>`, copie = t => `<button type="button" class="copie" data-act="copier" data-t="${t}" title="Copier">${t}</button>`;
const PRETES = {
  Tailscale: { site: 'https://login.tailscale.com/admin/settings/trust-credentials', ouvrir: 'Ouvrir Tailscale', page: 'Trust credentials', rythme: 'toutes les 5 minutes', part: 'Les machines trouvées par Tailscale quittent la carte, avec ce que tu as ajouté dessus.', chemin: 'relier', court: 'L\'identifiant ou la clé est incomplet : recopie-les en entier',
    etapes: ['Clique sur « Credential », puis choisis « OAuth ».', 'Pour les machines (« devices:core »), coche seulement « Read ». Ne coche rien d\'autre.', 'Clique sur « Generate credential », puis copie les deux valeurs ici.'],
    ident: ['Identifiant (Client ID)', '[A-Za-z0-9]{6,80}'], cle: ['Clé (Client secret)', 'tskey-client-[A-Za-z0-9\\-]{8,200}', 'La clé commence par « tskey-client- »'] },
  Cloudflare: { site: 'https://dash.cloudflare.com/profile/api-tokens', ouvrir: 'Ouvrir Cloudflare', page: 'API Tokens', rythme: 'toutes les heures', part: 'Les domaines trouvés par Cloudflare quittent la liste, avec les dates que tu as complétées.', chemin: 'relier-cloudflare', court: 'Cette clé est incomplète, ou c\'est la clé globale du compte, qui peut tout faire. Crée une clé limitée',
    etapes: ['Clique sur « Create Token », puis pars d\'une clé vide, sans modèle.', 'Donne-lui seulement deux droits, pour tous tes domaines : « Zone Read » et « DNS Read ».', 'Va jusqu\'au résumé, crée la clé, puis copie-la ici. N\'utilise jamais la « Global API Key ».'],
    domaines: true, cle: ['Clé (API Token)', '[A-Za-z0-9_\\-]{40,120}', 'La clé fait au moins 40 caractères, sans espace'] },
  OVH: { rythme: 'toutes les heures', part: 'Les domaines trouvés par OVH quittent la liste, avec les dates que tu as complétées.', chemin: 'relier-ovh', refusee: 'OVH ne laisse plus lire tes domaines. Crée une nouvelle clé.', court: 'Une des trois valeurs est incomplète : recopie-les en entier', domaines: true,
    etapes: [`${lien('https://api.eu.ovhcloud.com/createToken/?GET=/domain', 'Ouvre la page de création de clé')} d'OVH et connecte-toi.`, `Nom et description (les deux sont obligatoires) : ${copie('infra-room')}. Choisis la durée la plus longue. Ne change pas les droits : « GET » et « /domain » sont déjà remplis, la clé ne peut que lire la liste.`, 'Clique sur « Create keys », puis colle ici les trois valeurs. Tes futurs domaines apparaîtront tout seuls.'],
    ident: ['Application key (AK)', '[A-Za-z0-9]{10,40}'], cle: ['Application secret (AS)', '[A-Za-z0-9]{20,64}', 'Lettres et chiffres seulement, sans espace'], fin: ['Consumer key (CK)', '[A-Za-z0-9]{20,64}', 'Lettres et chiffres seulement, sans espace'] },
  Coolify: { site: () => `http://${R.coolify.adresse}:8000/security/api-tokens`, ouvrir: 'Ouvrir Coolify', page: 'API Tokens', rythme: 'toutes les 5 minutes', part: 'Les conteneurs trouvés par Coolify quittent la carte, avec ce que tu as ajouté dessus.', chemin: 'relier-coolify', court: 'Cette clé est incomplète : recopie-la en entier, avec le numéro et la barre du début', conteneurs: true,
    auto: () => R.coolify.adresse, avant: () => `Dans Coolify, ${lien(`http://${R.coolify.adresse}:8000/settings/advanced`, 'page « Advanced »')}, « API access » doit être sur « Enabled ».`, etapes: [`Clique sur « New token ». Description : ${copie('infra-room')}. Dans « Expires in », choisis « 1 year ».`, 'Dans « Permissions », garde seulement « Read ». Ne coche rien d\'autre.', 'Clique sur « Create token », puis copie la clé ici.'],
    cle: ['Clé (API token)', '[0-9]{1,10}\\|[A-Za-z0-9]{40,80}', 'La clé commence par un numéro et une barre, comme « 1| »'] },
  Beszel: { chemin: 'relier-beszel', court: 'Beszel a donné une clé inattendue. Recommence' },
  Box: { chemin: 'relier-box', court: 'La box a donné une clé inattendue. Refais la demande' }
};
/* La box donne d'office des droits a chaque application. Lire n'en demande aucun : tout ce qui est coche est en trop. */
const DROITS = { settings: 'Changer les réglages de la box', contacts: 'Contacts', calls: 'Journal des appels', explorer: 'Fichiers de la box', downloader: 'Téléchargements', parental: 'Contrôle parental', pvr: 'Enregistrements TV', tv: 'Télévision', player: 'Freebox Player', vm: 'Machines virtuelles', home: 'Maison connectée', camera: 'Caméras', profile: 'Profils', wdo: 'Ajout d\'équipements' };
const FBXOS = lien('https://mafreebox.freebox.fr/', 'Freebox OS');
const demanderBox = b => {
  const refus = C.Box === 'non' ? '' : C.Box === 'refusee' ? bouton('delier', 'Retirer l\'accès', 'data-n="Box"') : bouton('refuser', 'Non merci', 'data-n="Box"'), d = R.box.droits || [];
  if (accord('Box')) return ouvrirCoin('Ta box est reliée', `<p class="note">L'appli lit son débit et les appareils connectés, toutes les 5 minutes. Elle ne change rien.</p>${d.length ? `<p class="note alerte">Ta box lui a aussi donné des droits dont elle ne se sert pas. Retire-les :</p><ul class="pas">${d.map(x => `<li>${esc(DROITS[x] || x)}</li>`).join('')}</ul><ol class="pas"><li>Ouvre ${FBXOS}, puis « Paramètres de la Freebox », « Gestion des accès », onglet « Applications ».</li><li>Trouve « Infra Room » dans la liste et retire-lui ces droits. La lecture continue sans eux.</li></ol>` : ''}${pied(bouton('delier', 'Retirer l\'accès', 'data-n="Box"'))}<p class="note small">Le retrait efface la clé du coffre et la liste des appareils. Retire aussi « Infra Room » dans Freebox OS.</p>`, b);
  ouvrirCoin('Relier ta box', `${C.Box === 'refusee' ? '<p class="note alerte">La box ne laisse plus lire le débit et les appareils. Refais la demande.</p>' : ''}<p class="note">L'appli lira son débit et les appareils connectés chez toi. Elle ne changera rien.</p>
  <ol class="pas"><li>Envoie la demande à ta box.</li><li>Va jusqu'à la box : son écran demande si tu autorises « Infra Room ». Accepte avec la flèche droite.</li><li>Garde cette page ouverte : une fois ton accord donné, la suite se fait toute seule.</li></ol>
  <p class="note alerte" id="errRelier" role="alert" hidden></p>${pied(`${refus}${bouton('envoyerBox', 'Envoyer la demande', '', 'main')}`)}<p class="note small">La box donne une clé à l'appli. Elle est rangée chiffrée dans n8n, sur ta machine. L'appli ne peut pas la relire.</p>`, b);
};
const NONBOX = { new_apps_denied: 'Ta box n\'accepte pas de nouvelles demandes. Dans Freebox OS, « Gestion des accès », coche « Permettre les nouvelles demandes d\'association »', apps_denied: 'Ta box refuse toutes les applications. Autorise-les dans Freebox OS, « Gestion des accès »', ratelimited: 'Ta box a reçu trop de demandes. Réessaie dans quelques minutes', denied: 'La demande a été refusée sur la box', timeout: 'Personne n\'a répondu sur la box à temps. Envoie une nouvelle demande', unknown: 'La box ne reconnaît plus cette demande. Envoie-en une nouvelle' };
const parlerBox = async (m, suite = '') => {
  let r, j; try { r = await fetch(`/coffre/box/demande${suite}`, { method: m, cache: 'no-store', signal: AbortSignal.timeout(15000) }); j = await r.json(); } catch (e) { throw new Error('Spark n\'arrive pas à joindre ta box'); }
  if (!j?.success) throw new Error(NONBOX[j?.error_code] || 'Ta box n\'a pas accepté la demande'); return j.result;
};
let demandeBox = 0, lectureBox = false;
const envoyerBox = async b => {
  if (lectureBox) return annoncer('Je lis déjà ta box'); let tenu = false;
  const moi = ++demandeBox, ici = () => b.isConnected && !coin.hidden, err = $('#errRelier'); b.disabled = true; b.textContent = 'J\'envoie…'; err.hidden = true;
  try {
    const { app_token: cle, track_id: id } = await parlerBox('POST'), fin = Date.now() + 300000; let etat = 'pending', ratees = 0;
    if (ici()) b.textContent = 'J\'attends ton accord sur la box…'; annoncer('Demande envoyée : accepte-la sur ta box');
    while (etat === 'pending') { /* continue meme si le panneau est ferme */
      await attendre(2000); if (moi !== demandeBox) return;
      try { etat = (await parlerBox('GET', `/${Number(id)}`)).status; ratees = 0; } catch (e) { if (++ratees > 5) throw e; }
      if (etat === 'pending' && Date.now() > fin) etat = 'timeout'; /* teste apres la lecture : le telephone a pu dormir */
    }
    if (etat !== 'granted') throw new Error(NONBOX[etat] || NONBOX.unknown);
    if (ici()) b.textContent = 'Je lis ta box…'; while (ecritEnCours || scanEnCours) { await attendre(300); if (moi !== demandeBox) return; } ecritEnCours = tenu = lectureBox = true;
    let e; const debut = R.box.lue || 0; noterDepot('Box');
    try { await coffre('Box', 'PUT', cle); for (let i = 0; !e; i++) try { e = await appeler('relier-box', { service: 'Box' }); } catch (x) { if (i > 1 || !/ne répond pas/.test(enClair(x))) throw x; await attendre(2000); } }
    catch (x) {
      if (!x.sansCle) {
        try { const v = await appeler('etat'); if (v.acces.Box === 'oui' && v.box?.lue > debut) e = v; } catch (y) {} /* la reponse s'est perdue, mais Spark a fini */
        if (!e) try { await coffre('Box', 'DELETE'); await appeler('relier-box', { service: 'Box', retirer: true }); } catch (y) { throw new Error(`${enClair(x)}. La clé est peut-être restée dans le coffre : retire « Infra Room » dans Freebox OS`); }
      }
      if (!e) { noterDepot(); throw x; }
    }
    noterDepot(); recevoir(e); if (ici()) fermerCoin(); montrer(); annoncer(`Ta box est reliée : ${pluriel(actifs(), 'appareil')} en ce moment`);
  } catch (x) { if (moi !== demandeBox) return; const m = enClair(x); if (ici()) { err.textContent = m; err.hidden = false; b.disabled = false; b.textContent = 'Envoyer une nouvelle demande'; } else annoncer(m); }
  finally { if (tenu) ecritEnCours = lectureBox = false; }
};
/* Une cle a deja sa place, le coffre de n8n : les gestionnaires de mots de passe du navigateur ne doivent ni la copier ni proposer de la garder. */
const SANSGARDE = 'data-protonpass-ignore="true" data-1p-ignore data-bwignore data-lpignore="true"';
const demanderAcces = (n, b, changer) => {
  if (n === 'Box') return demanderBox(b); if (n === 'Beszel') return demanderMesures(b);
  const [t, lit, pas] = ACCES[n], p = PRETES[n], retrait = bouton('delier', 'Retirer l\'accès', `data-n="${n}"`), refus = C[n] === 'non' || changer ? '' : C[n] === 'refusee' ? retrait : bouton('refuser', 'Non merci', `data-n="${n}"`);
  if (n === 'Coolify' && !R.coolify && !accord(n)) return ouvrirCoin('Relier Coolify', '<p class="note">Je ne trouve pas Coolify sur tes serveurs. Il doit être sur une machine de ton réseau Tailscale, et allumé.</p>', b);
  if (!p) return ouvrirCoin(`Relier ${t}`, `<p class="note">Cette connexion n'est pas encore prête. L'appli lira ${lit}. Elle ne pourra pas ${pas}.</p>${refus ? pied(refus) : ''}`, b);
  if (accord(n) && !changer) return ouvrirCoin(`${t} est relié`, `<p class="note">L'appli lit ${lit}, ${p.rythme}. Elle ne peut pas ${pas}.</p>${pied(retrait + bouton('changerCle', 'Changer la clé', `data-n="${n}"`))}<p class="note small">Le retrait efface la clé du coffre. ${p.part} Supprime aussi la clé chez ${t}.</p>`, b);
  ouvrirCoin(`Relier ${t}`, `${C[n] === 'refusee' ? `<p class="note alerte">${p.refusee || `${t} refuse la clé enregistrée. Crée-en une nouvelle.`}</p>` : ''}<p class="note">L'appli lira ${lit}. Elle ne pourra pas ${pas}.</p>${changer ? '<p class="note">La nouvelle clé remplace l\'ancienne dès que tu cliques sur « Relier ».</p>' : ''}
  <ol class="pas">${p.avant ? `<li>${p.avant()}</li>` : ''}${p.site ? `<li>${lien(typeof p.site === 'function' ? p.site() : p.site, p.ouvrir)}, page « ${p.page} ».</li>` : ''}${p.etapes.map(e => `<li>${e}</li>`).join('')}</ol>
  <form id="fRelier" class="fen" data-n="${n}" autocomplete="off" ${SANSGARDE}>${p.ident ? `<label class="champ">${p.ident[0]}<input name="ident" ${SANSGARDE} required pattern="${p.ident[1]}" maxlength="80" autocomplete="off" autocapitalize="off" spellcheck="false"></label>` : ''}<label class="champ">${p.cle[0]}<input name="cle" ${SANSGARDE} type="password" required pattern="${p.cle[1]}" title="${p.cle[2]}" maxlength="220" autocomplete="new-password"></label>${p.fin ? `<label class="champ">${p.fin[0]}<input name="fin" ${SANSGARDE} type="password" required pattern="${p.fin[1]}" title="${p.fin[2]}" maxlength="220" autocomplete="new-password"></label>` : ''}<p class="note alerte" id="errRelier" role="alert" hidden></p>${pied(`${refus}<button class="btn main">Relier</button>`)}</form><p class="note small">La clé est rangée chiffrée dans n8n, sur ta machine. L'appli ne peut pas la relire.</p>`, b);
};
const enClair = x => x.name === 'TimeoutError' || /^(failed to fetch|load failed|networkerror)/i.test(x.message) ? 'Spark ne répond pas' : x.message;
const sansCle = t => Object.assign(new Error(t), { sansCle: true }); /* rien n'a ete ecrit dans le coffre */
const coffre = async (n, m, cle) => {
  let r; try { r = await fetch(`/coffre/${n.toLowerCase()}`, { method: m, headers: m === 'PUT' ? { Authorization: `Infra ${cle}` } : {}, cache: 'no-store', signal: AbortSignal.timeout(15000) }); } catch (e) { throw new Error('Spark ne répond pas'); }
  if (r.status === 401 || r.status === 403) throw sansCle('Le coffre de n8n n\'est pas encore ouvert à Infra Room');
  if (r.status === 404) throw sansCle(PRETES[n].court);
  if (!r.ok) throw new Error('Le coffre de n8n ne répond pas');
};
/* Page fermee entre le depot d'une cle et sa verification : la cle ne sert a rien, elle est effacee a la visite suivante.
   Seul le nom du service est note ici, jamais la cle. */
const noterDepot = n => { try { n ? localStorage.setItem('ir-depot', JSON.stringify([n, Date.now()])) : localStorage.removeItem('ir-depot'); } catch (e) {} };
const solderDepot = async () => {
  let d; try { d = JSON.parse(localStorage.getItem('ir-depot')); } catch (e) {} if (!Array.isArray(d) || !PRETES[d[0]] || Date.now() - d[1] < 90000 || ecritEnCours || !R || panne) return; /* sans la carte a jour, on n'efface rien */
  if (accord(d[0])) { if (Date.now() - d[1] < 7500000) return; /* le scan qui suit dira si la cle changee est bonne */ } else { try { await coffre(d[0], 'DELETE'); } catch (e) { return; } } noterDepot();
};
const relier = async f => {
  if (ecritEnCours || scanEnCours) return; ecritEnCours = true;
  const n = f.dataset.n, b = $('.btn.main', f), err = $('#errRelier'), p = PRETES[n], vus = new Set(R.machines.map(m => m.id)), dom = new Set(R.domaines.map(d => d.nom)); b.disabled = true; b.textContent = 'Je vérifie…'; err.hidden = true;
  try {
    let e; const avant = C[n]; noterDepot(n); try { await coffre(n, 'PUT', [p.auto && { value: p.auto() }, f.ident, f.cle, f.fin].map(i => i?.value.trim()).filter(Boolean).join('.')); e = await appeler(p.chemin, { service: n }); }
    catch (x) { /* une cle qui ne sert pas ne reste pas dans le coffre */
      if (x.sansCle) { noterDepot(); throw x; } const m = enClair(x); if (avant === 'oui' && /ne répond pas/.test(m)) throw new Error(`${m.split('.')[0]}. Ta nouvelle clé est gardée : l'appli la vérifiera au prochain scan`); /* une panne ne fait pas perdre l'acces */
      const coupe = m === 'Spark ne répond pas'; try { await coffre(n, 'DELETE'); if (coupe && avant !== 'oui' && avant !== 'refusee') await appeler(p.chemin, { service: n, retirer: true }); noterDepot(); } catch (y) { throw new Error(`${m}. La clé est peut-être restée dans le coffre : supprime-la chez ${n}`); } throw new Error(avant === 'oui' ? `${m}. L'ancienne clé n'est plus dans le coffre : recommence avec une clé valable` : m);
    }
    noterDepot(); f.reset(); recevoir(e); ecritEnCours = false; fermerCoin();
    if (p.domaines) { tab = 'domaines'; montrer(); scrollTo(0, 0); const k = R.domaines.filter(d => !dom.has(d.nom)).length; return annoncer(`${n} est relié : ${k ? `${pluriel(k, 'domaine')} de plus` : 'aucun domaine de plus'}`); }
    tab = 'carte'; montrer();
    if (p.conteneurs) return annoncer(`${n} est relié : ${pluriel(R.services.filter(s => s.groupe === n).length, 'conteneur')} sur ta carte`);
    const k = R.machines.filter(m => !vus.has(m.id)).length; decouvrir({ vus, texte: `Je lis ${n}`, fin: `${n} est relié : ${k ? `${pluriel(k, 'machine')} de plus` : 'aucune machine de plus'}` });
  } catch (x) { err.textContent = enClair(x); err.hidden = false; b.disabled = false; b.textContent = 'Relier'; }
  finally { ecritEnCours = false; }
};
const delier = async b => {
  const n = b.dataset.n; if (!b.dataset.sur) { b.dataset.sur = '1'; b.textContent = 'Confirmer le retrait'; return; } if (ecritEnCours) return; ecritEnCours = true; b.disabled = true;
  let efface = false;
  try { await coffre(n, 'DELETE'); efface = true; recevoir(await appeler(PRETES[n].chemin, { service: n, retirer: true })); fermerCoin(); montrer(); annoncer(n === 'Box' ? 'Ta box n\'est plus reliée : la clé est effacée' : `${n} n'est plus relié : la clé est effacée`); }
  catch (x) { b.disabled = false; annoncer(efface ? 'La clé est effacée, mais la carte n\'est pas à jour. Confirme encore une fois' : `Le retrait n'a pas abouti : ${enClair(x)}`); } finally { ecritEnCours = false; }
};
/* ---------- Mesures, avec Beszel ----------
   La personne choisit un mot de passe : il va droit a Beszel, sur la machine de Spark. Ici, il n'est ni garde ni relu.
   Infra Room ne garde qu'un jeton de lecture, dans le coffre. Le code d'installation reste en memoire, le temps de la page. */
const COMPTE = 'infra-room@beszel.invalid'; let mesures = null, attenteMesure = 0;
const parlerMesure = async (m, ch, corps, jeton) => {
  let r; try { r = await fetch(`/mesure/${ch}`, { method: m, headers: { ...(corps ? { 'Content-Type': 'application/json' } : {}), ...(jeton ? { Authorization: jeton } : {}) }, ...(corps ? { body: JSON.stringify(corps) } : {}), cache: 'no-store', signal: AbortSignal.timeout(15000) }); } catch (e) { throw new Error('Spark ne répond pas'); }
  let j = null; try { j = await r.json(); } catch (e) {}
  if (!r.ok) throw Object.assign(new Error(r.status === 429 ? 'Trop d\'essais. Attends une minute' : 'Beszel ne répond pas comme prévu. Réessaie dans un instant'), { code: r.status }); return j || {};
};
const hasard = () => [...crypto.getRandomValues(new Uint8Array(32))].map(x => x.toString(16).padStart(2, '0')).join('');
const adressePrivee = m => (m.liens.find(l => l.net === 'tailscale') || {}).ip || '';
const CEQUELIT = 'Beszel lit la mémoire, le disque et le processeur. Il ne peut ni ouvrir tes fichiers, ni lancer quoi que ce soit.';
const formMesures = async (id, b, neuf) => {
  if (neuf === undefined) try { neuf = (await parlerMesure('GET', 'pret')).firstRun === true; } catch (e) { return ouvrirCoin('Mémoire et disque', '<p class="note alerte">Beszel, le programme qui reçoit les mesures, ne répond pas sur la machine de Spark.</p>', b); }
  ouvrirCoin(neuf ? 'Allumer les mesures' : 'Mémoire et disque', `<p class="note">${CEQUELIT}</p><p class="note">${neuf ? 'Choisis un mot de passe pour protéger les mesures, et garde-le : il sera demandé pour chaque nouvelle machine.' : 'Écris le mot de passe des mesures.'}</p>
  <form id="fMesures" class="fen" data-id="${esc(id || '')}" data-neuf="${neuf ? 1 : ''}"><label class="champ">Identifiant<input name="username" autocomplete="username" value="${COMPTE}" readonly></label><label class="champ">Mot de passe<input name="passe" type="password" required minlength="${neuf ? 12 : 1}" maxlength="70" autocomplete="${neuf ? 'new-password' : 'current-password'}"></label>${neuf ? '<p class="note small">12 caractères au moins. Ton gestionnaire de mots de passe peut le créer.</p>' : ''}<p class="note alerte" id="errRelier" role="alert" hidden></p>${pied(`<button class="btn main">${neuf ? 'Allumer' : 'Continuer'}</button>`)}</form>`, b);
};
const ouvrirMesures = async f => {
  if (ecritEnCours || scanEnCours) return; ecritEnCours = true; const b = $('.btn.main', f), err = $('#errRelier'), dit = b.textContent, neuf = !!f.dataset.neuf, qui = { identity: COMPTE, password: f.passe.value }; let depose = false; b.disabled = true; b.textContent = 'Je vérifie…'; err.hidden = true;
  try {
    if (neuf) try { await parlerMesure('POST', 'compte', { email: COMPTE, password: qui.password }); } catch (x) { throw x.code === 403 ? new Error('Les mesures sont déjà allumées. Ferme cette fenêtre et recommence') : x; } f.dataset.neuf = '';
    let moi; try { moi = await parlerMesure('POST', 'entrer', qui); } catch (x) { throw x.code === 400 ? new Error('Ce n\'est pas le bon mot de passe') : x; }
    if (!accord('Beszel')) { /* un compte qui ne fait que lire, et son jeton */
      const cles = (await parlerMesure('POST', 'cles', qui)).token, p = hasard(), l = await parlerMesure('POST', 'lecteur', { email: `lecture-${hasard().slice(0, 12)}@beszel.invalid`, password: p, passwordConfirm: p, role: 'readonly', verified: true }, cles);
      const jeton = (await parlerMesure('POST', `jeton/${l.id}`, { duration: 315360000 }, cles)).token; noterDepot('Beszel'); depose = true; await coffre('Beszel', 'PUT', jeton); recevoir(await appeler('relier-beszel', { service: 'Beszel' })); noterDepot(); depose = false;
    }
    const code = (await parlerMesure('POST', 'code', { enable: 1, permanent: 0 }, moi.token)).token, cle = String((await parlerMesure('GET', 'info', null, moi.token)).key || '').split(' ')[1];
    if (!/^[A-Za-z0-9-]{36}$/.test(code || '') || !/^[A-Za-z0-9+/=]{40,200}$/.test(cle || '')) throw new Error('Beszel ne répond pas comme prévu'); mesures = { code, cle, jeton: moi.token, id: moi.record.id }; f.reset(); ecritEnCours = false; montrer();
    if (f.dataset.id) guider(f.dataset.id); else { fermerCoin(); annoncer('Les mesures sont allumées'); }
  } catch (x) { if (depose) try { await coffre('Beszel', 'DELETE'); noterDepot(); } catch (y) {} err.textContent = enClair(x); err.hidden = false; b.disabled = false; b.textContent = dit; }
  finally { ecritEnCours = false; }
};
/* Serveur a sens unique : il ne peut pas appeler la machine de Spark, c'est elle qui l'interroge. */
const declarerServeur = async m => {
  const ip = adressePrivee(m), l = (await parlerMesure('GET', 'machine', null, mesures.jeton)).items || [];
  if (!l.some(x => x.host === ip)) await parlerMesure('POST', 'machine', { name: m.nom, host: ip, port: '45876', users: [mesures.id] }, mesures.jeton);
};
/* La meme commande pour toutes les machines. Le programme d'installation (installer-beszel-mesurer.sh) est lu sur GitHub, dans une version figee :
   un serveur a sens unique ne peut pas le lire ici. Apres une modification : l'y deposer, puis changer la version. */
const INSTALLEUR = 'https://raw.githubusercontent.com/francoisvousaide/infra-room/f2324de19c95488c54f95fb13fa16d30e96e18cb/installer-beszel-mesurer';
/* Certains navigateurs refusent la copie moderne : on selectionne alors le texte et on demande la copie classique. Au pire, il reste selectionne. */
const copierTexte = async (t, zone, dit) => {
  try { await navigator.clipboard.writeText(t); return annoncer(dit); } catch (e) {}
  let x = zone; if (zone.textContent !== t) { x = document.createElement('span'); x.textContent = t; x.className = 'acopier'; zone.after(x); }
  getSelection().selectAllChildren(x); let ok = false; try { ok = document.execCommand('copy'); } catch (e) {} if (x !== zone) x.remove();
  annoncer(ok ? dit : x === zone ? 'Le texte est sélectionné : appuie sur Cmd+C, ou Ctrl+C' : `Copie impossible. À recopier : ${t}`);
};
const guider = async (id, b) => {
  const m = mach(id); if (!m) return; const ip = adressePrivee(m), windows = m.os === 'Windows';
  if (!ip) return ouvrirCoin(`Mesurer ${esc(m.nom)}`, `<p class="note">${m.hote ? 'Spark est installé sur cet ordinateur, mais l\'ordinateur lui-même n\'est pas dans Tailscale. Installe Tailscale dessus, clique sur « Scanner maintenant », puis reviens ici.' : 'Il faut d\'abord que cette machine soit dans Tailscale.'}</p>`, b);
  if (!mesures) return formMesures(id, b);
  let ligne; try {
    if (m.sensUnique) await declarerServeur(m);
    ligne = windows ? `& ([scriptblock]::Create((irm ${INSTALLEUR}.ps1))) '${location.origin}' '${mesures.code}' '${mesures.cle}'` : `u=${INSTALLEUR}.sh; (curl -fsSL $u || wget -qO- $u) | sh -s -- ${location.origin} ${mesures.code} ${mesures.cle}`;
  } catch (x) { if (x.code === 401 || x.code === 403) { mesures = null; return formMesures(id, b, false); } return ouvrirCoin(`Mesurer ${esc(m.nom)}`, `<p class="note alerte">${esc(enClair(x))}</p>`, b); }
  ouvrirCoin(`Mesurer ${esc(m.nom)}`, `<p class="note">${CEQUELIT}</p><ol class="pas"><li>Copie la commande.</li><li>${windows ? `Sur ${esc(m.nom)}, fais un clic droit sur le bouton Démarrer, puis choisis « Terminal (administrateur) » ou « PowerShell (administrateur) ».` : `Ouvre le terminal de ${esc(m.nom)}.`}</li><li>Colle la commande, puis appuie sur Entrée.</li></ol>
  <pre class="ligne-mesure" id="ligneMesure" tabindex="0">${esc(ligne)}</pre>${pied(bouton('copierLigne', 'Copier la commande', '', 'main'))}<p class="note small">${windows ? 'Windows demande d\'abord ton accord : réponds « Oui ».' : `S'il demande un mot de passe, c'est celui de ta session sur ${esc(m.nom)}.`}</p><p class="note" id="attenteMesure" role="status">Garde cette fenêtre ouverte : j'attends la première mesure.</p>`, b);
  const moi = ++attenteMesure, zone = $('#attenteMesure'), fin = Date.now() + 900000;
  while (Date.now() < fin) {
    await attendre(6000); if (moi !== attenteMesure || !zone.isConnected || coin.hidden) return; if (ecritEnCours || scanEnCours) continue; ecritEnCours = true;
    try { const e = await appeler('relier-beszel', { service: 'Beszel' }), x = e.machines.find(y => y.id === id); if (x?.agent && zone.isConnected) { recevoir(e); fermerCoin(); montrer(); return annoncer(`${x.nom} est mesurée`); } } catch (x) {} finally { ecritEnCours = false; }
  }
  zone.textContent = 'Aucune mesure reçue. Regarde ce qu\'a répondu le terminal.';
};
const demanderMesures = b => accord('Beszel')
  ? ouvrirCoin('Les mesures sont allumées', `<p class="note">L'appli lit la mémoire et le disque, toutes les 5 minutes. Pour ajouter une machine, clique sur « Mémoire et disque » sur sa carte.</p>${pied(bouton('delier', 'Arrêter la lecture', 'data-n="Beszel"'))}<p class="note small">L'arrêt efface la clé de lecture. Les programmes de mesure restent installés sur les machines.</p>`, b)
  : formMesures('', b);
const connexions = b => ouvrirCoin('Connexions', `<p class="note">Ce que l'appli pourra lire, avec ton accord.</p><ul class="conn">${Object.keys(ACCES).filter(n => n === 'Box' ? R.box?.reconnue : n !== 'Coolify' || R.coolify || C.Coolify).map(n => { const p = PRETES[n]; return `<li><span>${n === 'Box' ? esc(R.box.nom) : n}</span><span class="tag${accord(n) ? ' free' : C[n] === 'refusee' ? ' paid' : ''}">${accord(n) ? 'Relié' : C[n] === 'refusee' ? 'Clé refusée' : C[n] === 'non' ? 'Non' : p ? 'Pas relié' : 'Pas encore prêt'}</span>${p ? `<button type="button" class="ouvrir" data-act="autoriser" data-n="${n}">${accord(n) ? 'Voir' : 'Relier'}</button>` : '<i></i>'}</li>`; }).join('')}<li><span>Infra Room</span><span class="tag">version ${esc(version)}</span><i></i></li></ul>`, b);
/* ---------- Ce qui manque, au meme endroit ---------- */
const manques = () => [
  ...(R.box && !R.box.reconnue && !R.box.nomme ? [['nommerBox', 'Ta box', 'Nom ou modèle', '']] : []),
  ...(accord('Box') && R.box?.droits?.length ? [['autoriser', esc(R.box.nom), 'Des droits en trop à retirer', 'data-n="Box"']] : []),
  ...R.machines.filter(m => !m.role && !m.distant).map(m => ['type', esc(m.nom), 'Ordinateur ou serveur ?', `data-id="${esc(m.id)}"`]),
  ...R.services.filter(aPreciser).map(s => ['preciser', esc(s.nom), 'Usage et prix', `data-id="${esc(s.id)}"`]),
  ...R.domaines.filter(d => !d.expire).map(d => ['completer', esc(d.nom), 'Bureau d\'enregistrement et date d\'expiration', `data-nom="${esc(d.nom)}"`])];
const completerTout = b => { const l = manques(); ouvrirCoin('À compléter', l.length ? `<div class="rangees">${l.map(m => choixLigne(...m)).join('')}</div>` : '<p class="note">Rien ne manque.</p>', b); };
/* ---------- Ajouts ---------- */
const ajouter = b => ouvrirCoin('Ajouter', `<div class="rangees">${choixLigne('formMachine', 'Une machine', 'Ordinateur ou serveur que l\'appli ne voit pas')}${choixLigne('ajoutOutil', 'Un service', 'Dans le cloud, ou installé sans conteneur')}${choixLigne('ajoutDomaine', 'Un nom de domaine', 'Pour suivre sa date d\'expiration')}</div>`, b);
const ajoutCloud = b => ouvrirCoin('Ajouter dans Cloud', `<div class="rangees">${REGISTRAIRES.map(n => choixLigne('autoriser', accord(n) ? `${n} est relié` : `Relier ${n}`, accord(n) ? 'Changer la clé ou retirer l\'accès' : 'Tes domaines apparaissent tout seuls', `data-n="${n}"`)).join('')}${choixLigne('ajoutOutil', 'Ajouter un service', 'Un outil hébergé chez un fournisseur')}${choixLigne('ajoutDomaine', 'Ajouter un domaine', 'Pour suivre sa date d\'expiration')}</div>`, b);
const formMachine = b => ouvrirCoin('Décrire une machine', `<form id="fMachine" class="fen"><div class="deux"><label class="champ">Nom<input name="nom" required maxlength="30"></label><label class="champ">Type<select name="role">${options(Object.entries(ROLES), '', 'À préciser')}</select></label><label class="champ">Système<select name="os">${options(['macOS', 'Linux', 'Windows', 'iOS', 'Android'].map(o => [o, o]), '', 'Je ne sais pas')}</select></label><label class="champ">Version<input name="version" maxlength="30"></label><label class="champ">Modèle<input name="modele" maxlength="40"></label><label class="champ">Réseau<select name="reseau">${['ZeroTier', 'WireGuard', 'Autre réseau'].map(n => `<option>${n}</option>`).join('')}</select></label><label class="champ">Adresse<input name="ip" maxlength="60" autocapitalize="off"></label></div>${pied('<button class="btn main">Ajouter</button>')}</form>`, b);
const formOutil = b => { const id = b?.dataset.id || ''; ouvrirCoin(id ? `Ajouter sur ${esc(nomMach(id))}` : 'Ajouter un service', `${id ? '<p class="note">Pour une appli que le scan ne voit pas, installée sans conteneur.</p>' : ''}<form id="fOutil" class="fen"><div class="deux"><label class="champ">Nom<input name="nom" required maxlength="40"></label><label class="champ"${id ? ' hidden' : ''}>Type<select name="type"><option value="enligne">Cloud</option><option value="hors"${id ? ' selected' : ''}>Sur une machine</option></select></label><label class="champ">Usage<select name="usage">${options(USAGES.map(u => [u, u]), '', 'À préciser')}</select></label><label class="champ">Prix<select name="prix">${options([['gratuit', 'Gratuit'], ['payant', 'Payant']], '', 'À préciser')}</select></label><label class="champ" id="zMach" hidden>Machine<select name="machine">${R.machines.map(m => `<option value="${esc(m.id)}"${m.id === id ? ' selected' : ''}>${esc(m.nom)}</option>`).join('')}</select></label><label class="champ">Adresse<input name="url" type="url" placeholder="https://"></label></div>${pied('<button class="btn main">Ajouter</button>')}</form>`, b); };
const formDomaine = (d, b) => ouvrirCoin(d ? 'Compléter ' + esc(d.nom) : 'Ajouter un domaine', `<form id="fDomaine" class="fen"><div class="deux"><label class="champ"${d ? ' hidden' : ''}>Domaine<input name="nom" required maxlength="80" autocapitalize="off" value="${esc(d?.nom)}"></label><label class="champ"${d && d.source !== 'main' ? ' hidden' : ''}>Pointe vers<input name="cible" maxlength="60" value="${esc(d?.cible)}"></label><label class="champ">Bureau d'enregistrement<input name="bureau" maxlength="60" value="${esc(d?.bureau)}"></label><label class="champ">Expire le<input name="expire" type="date" value="${d?.expire ? new Date(d.expire).toISOString().slice(0, 10) : ''}"></label></div>${pied(`<button class="btn main">${d ? 'Enregistrer' : 'Ajouter'}</button>`)}</form>`, b);
const preciser = b => { const s = R.services.find(x => x.id === b.dataset.id); ouvrirCoin(`À quoi sert ${esc(s.nom)} ?`, `<p class="note">Trouvé sur ${esc(nomMach(s.machine))}.</p><div class="deux"><label class="champ">Usage<select data-prec="usage" data-id="${esc(s.id)}">${options(USAGES.map(u => [u, u]), s.usage, 'Choisir')}</select></label><label class="champ">Prix<select data-prec="prix" data-id="${esc(s.id)}">${options([['gratuit', 'Gratuit'], ['payant', 'Payant']], s.prix, 'Choisir')}</select></label></div>`, b); };
const preciserType = b => ouvrirCoin(`${esc(nomMach(b.dataset.id))} est…`, `<div class="rangees">${choixLigne('definirType', 'Un ordinateur', 'Quelqu\'un travaille dessus', `data-id="${esc(b.dataset.id)}" data-v="ordinateur"`)}${choixLigne('definirType', 'Un serveur', 'Il reste allumé et fait tourner des applis', `data-id="${esc(b.dataset.id)}" data-v="serveur"`)}${choixLigne('definirType', 'Un téléphone ou une tablette', 'Rien à mesurer dessus', `data-id="${esc(b.dataset.id)}" data-v="mobile"`)}</div>`, b);
const nommerParc = b => ouvrirCoin('Nom du parc', `<form id="fNom" class="fen"><label class="champ">Nom<input name="nom" required maxlength="40" autocomplete="off" value="${esc(parc)}"></label>${pied('<button class="btn main">Enregistrer</button>')}</form>`, b);
const nommerBox = b => ouvrirCoin('Quelle est ta box ?', `<p class="note">Le scan l'a trouvée, mais pas son modèle.</p><form id="fBox" class="fen"><label class="champ">Nom ou modèle<input name="nom" required maxlength="40" placeholder="Par exemple : Bbox du bureau"></label>${pied('<button class="btn main">Enregistrer</button>')}</form>`, b);

/* La fiche reprend la carte de la machine dans le meme ordre, en plus grand, puis ajoute son historique. */
const ficheMachine = m => {
  const sv = R.services.filter(s => s.machine === m.id), groupes = [...new Set(sv.map(s => s.groupe).filter(Boolean))], seuls = sv.filter(s => !s.groupe), ev = R.evenements.filter(e => e.machine === m.id);
  const etat = m.main ? `L'appli ne vérifie pas cette machine : elle ne sait pas encore lire ${esc(net(m.liens[0].net).nom)}.` : m.agent ? `${!m.enLigne ? 'Machine hors ligne. Dernière mesure' : muette(m) ? 'Son programme de mesure ne répond plus. Dernière mesure' : 'Mesurée'} ${depuis(m.mesure)}.` : partie(m) ? `${PARTIE} Vue ${depuis(m.mesure)}.` : `Vue ${depuis(m.mesure)}.`;
  ouvrirFen(`<div class="fichehaut"><div class="ligne tetefiche"><h2 id="fenTitre">${esc(m.nom)}</h2><span class="badge${m.enLigne ? '' : ' off'}">${pastille(m)}</span></div>
    <div class="sys"><select data-role="${esc(m.id)}" aria-label="Type de machine">${options(Object.entries(ROLES), m.role, 'Type à préciser')}</select>${m.modele ? `<span class="tag">${esc(puce(m.modele))}</span>` : ''}<span class="tag">${esc(systeme(m))}${m.os && !m.version && !m.main ? ' · version inconnue sans Beszel' : ''}</span>${m.liens.map(l => `<span class="mono" style="color:${net(l.net).c}">${esc(net(l.net).nom)} ${esc(l.ip)}</span>`).join('')}</div></div>
  ${etat ? `<p class="note small">${etat}</p>` : ''}
  ${sv.length ? `<div><h3>Ce qui tourne dessus</h3>${groupes.map(g => `<div class="cadre"><b>${esc(g)}</b><div class="list">${sv.filter(s => s.groupe === g).map(ligneOutil).join('')}</div></div>`).join('')}${seuls.length ? `<div class="list"${groupes.length ? ' style="margin-top:10px"' : ''}>${seuls.map(ligneOutil).join('')}</div>` : ''}</div>` : m.agent && m.enLigne ? m.cont ? '<p class="note">Aucun conteneur sur cette machine.</p>' : '' : ''}
  ${m.agent && m.mem && m.disque && !m.main ? `<div class="gauges">${jauges(m)}</div>${grandeCourbe(m)}` : ''}
  ${m.main ? `<div>${bouton('retirerFiche', 'Retirer de la carte', `data-quoi="machine" data-id="${esc(m.id)}"`)}</div>` : ''}
  ${ev.length ? `<div><h3>Ce qui a changé sur ${esc(m.nom)}</h3>${journal(ev)}</div>` : ''}`);
  ficheOuverte = m.id; fen.classList.add('large');
};
/* Cloud se lit en deux temps : la liste des services, puis ce que chacun fait pour toi. */
const chez = (n, t) => !!HEBERGEURS.find(x => x[1] === n)?.[0].test(t || '');
const fournisseurs = () => {
  const blocs = blocsCloud().filter(b => b.nom !== 'Services'), noms = new Set(blocs.map(b => b.nom));
  HEBERGEURS.forEach(([, n]) => { if (R.domaines.some(d => chez(n, d.bureau)) || ailleurs().some(m => chez(n, m.modele))) noms.add(n); });
  return [...noms].map(nom => { const t = nom === 'Cloudflare' ? tunnel() : null, ici = blocs.find(b => b.nom === nom)?.noms || [], gere = R.domaines.filter(d => chez(nom, d.bureau));
    return { nom, t, gere, serveurs: ailleurs().filter(m => chez(nom, m.modele)), sites: t ? [] : R.domaines.filter(d => ici.includes(d.nom) && !gere.includes(d)) }; });
};
const resume = f => [f.t && (f.t.ok ? `Tunnel vers ${esc(arrivee()?.groupe || 'Spark')}` : 'Tunnel coupé'), f.serveurs.length && pluriel(f.serveurs.length, 'serveur'), f.sites.length && (f.nom === 'Autres domaines' ? pluriel(f.sites.length, 'domaine') : pluriel(f.sites.length, 'site')), f.gere.length && pluriel(f.gere.length, 'domaine')].filter(Boolean).join(' · ') || 'Relié';
const ficheCloud = () => {
  const l = fournisseurs(), sv = R.services.filter(s => s.type === 'enligne');
  ouvrirFen(`<div class="ligne tetefiche"><h2 id="fenTitre">Cloud</h2></div>
  ${l.length ? `<div class="rangees">${l.map(f => choixLigne('fournisseur', esc(f.nom), resume(f), `data-n="${esc(f.nom)}"`)).join('')}</div>` : ''}
  ${sv.length ? `<div><h3>Ajoutés à la main</h3><div class="list">${sv.map(ligneOutil).join('')}</div></div>` : ''}
  <div>${bouton('ajoutCloud', 'Ajouter un domaine ou un service')}</div>`);
  ficheOuverte = '#cloud';
};
const ficheFournisseur = n => {
  const f = fournisseurs().find(x => x.nom === n); if (!f) return ficheCloud();
  const a = arrivee(), h = R.machines.find(m => m.hote), lisible = REGISTRAIRES.includes(n);
  ouvrirFen(`<div class="ligne tetefiche"><h2 id="fenTitre">${esc(n)}</h2>${f.t ? `<span class="badge${f.t.ok ? '' : ' off'}">${f.t.ok ? '● tunnel ouvert' : '○ tunnel coupé'}</span>` : ''}</div>
  ${f.t ? `<div><h3>Tunnel</h3><p class="note" style="margin-bottom:10px">Il amène ces adresses jusqu'à ${esc(a?.groupe || 'Spark')}${h ? `, sur ${esc(h.nom)}` : ''}, sans ouvrir ta box.</p><div class="rangees">${f.t.hotes.map(x => `<span class="mono">${esc(x)}</span>`).join('')}</div></div>` : ''}
  ${f.serveurs.length ? `<div><h3>${f.serveurs.length > 1 ? 'Serveurs loués' : 'Serveur loué'}</h3><div class="rangees">${f.serveurs.map(m => choixLigne('machine', esc(m.nom), `<span${m.enLigne ? ' style="color:#6EE7B7"' : ''}>${pastille(m)}</span>`, `data-id="${esc(m.id)}"`)).join('')}</div></div>` : ''}
  ${f.sites.length ? `<div><h3>${n === 'Autres domaines' ? 'Domaines' : f.sites.length > 1 ? 'Sites hébergés ici' : 'Site hébergé ici'}</h3>${tableDomaines(f.sites, n === 'Autres domaines' ? '' : 'sites')}</div>` : ''}
  ${f.gere.length ? `<div><h3>${f.gere.length > 1 ? 'Domaines achetés ici' : 'Domaine acheté ici'}</h3>${tableDomaines(f.gere, 'gere')}</div>` : ''}
  ${!lisible && n !== 'Autres domaines' ? `<p class="note">L'appli ne lit pas encore ${esc(n)}. Elle le connaît seulement par tes domaines.</p>` : ''}
  <div class="ligne tetefiche">${bouton('cloud', 'Tous les services')}${lisible ? bouton('autoriser', accord(n) ? 'Gérer l\'accès' : `Relier ${n}`, `data-n="${n}"`) : ''}</div>`);
  ficheOuverte = '#cloud:' + n; if (f.sites.length || f.gere.length) fen.classList.add('large');
};
const rouvrirCloud = f => { if (f === '#cloud') { if (R.domaines.length || ailleurs().length || R.services.some(s => s.type === 'enligne')) ficheCloud(); } else ficheFournisseur(f.slice(7)); };
const refaireFiche = () => { const y = fen.scrollTop; if (ficheOuverte === '#box') ficheBox(); else if (ficheOuverte.startsWith('#cloud')) rouvrirCloud(ficheOuverte); else ficheMachine(mach(ficheOuverte)); fen.scrollTop = y; };
const GENRES = { workstation: 'Ordinateur', laptop: 'Portable', smartphone: 'Téléphone', tablet: 'Tablette', printer: 'Imprimante', vg_console: 'Console de jeux', television: 'Télévision', nas: 'Stockage réseau', ip_camera: 'Caméra', ip_phone: 'Téléphone fixe', freebox_player: 'Freebox Player', freebox_hd: 'Freebox', freebox_wifi: 'Répéteur Wi-Fi', networking_device: 'Équipement réseau', multimedia_device: 'Audio ou vidéo', car: 'Voiture' };
const tableAppareils = (l, vus) => `<div class="scroll"><table class="domaines"><thead><tr><th>Appareil</th><th>Type</th><th>Marque</th><th>${vus ? 'Vu' : 'Adresse'}</th></tr></thead><tbody>${l.map(a => `<tr><td>${esc(a.nom)}</td><td data-l="Type">${esc(GENRES[a.type] || '–')}</td><td data-l="Marque">${esc(a.marque || '–')}</td><td data-l="${vus ? 'Vu' : 'Adresse'}">${vus ? a.vu ? depuis(a.vu) : '–' : `<span class="mono">${esc(a.ip || '–')}</span>`}</td></tr>`).join('')}</tbody></table></div>`;
const ficheBox = () => {
  const b = R.box, lie = accord('Box') && b.lue, la = R.appareils.filter(a => a.actif), avant = R.appareils.filter(a => !a.actif);
  ouvrirFen(`<div class="ligne tetefiche"><h2 id="fenTitre">${esc(b.nom)}</h2>${lie ? `<span class="badge${b.connectee ? '' : ' off'}">${b.connectee ? '● en ligne' : '○ ligne coupée'}</span>` : ''}</div>
  <dl class="faits"><dt>Modèle</dt><dd>${esc(b.modele || 'Non reconnu')}</dd><dt>Adresse sur le réseau</dt><dd class="mono">${esc(b.ip || 'Inconnue')}</dd>${lie ? `<dt>Ligne</dt><dd>${esc({ ftth: 'Fibre', xdsl: 'ADSL ou VDSL' }[b.ligne] || b.ligne || 'Inconnue')}</dd><dt>Débit possible</dt><dd>${debit(b.descend)} en réception, ${debit(b.monte)} en envoi</dd><dt>Utilisé en ce moment</dt><dd>${debit(b.recoit == null ? null : b.recoit * 8)} en réception, ${debit(b.envoie == null ? null : b.envoie * 8)} en envoi</dd><dt>Dernière lecture</dt><dd>${depuis(b.lue)}</dd>` : ''}</dl>
  ${lie ? `<div><h3>Connectés chez toi (${la.length})</h3>${la.length ? tableAppareils(la) : '<p class="note">Aucun appareil en ce moment.</p>'}</div>${avant.length ? `<details><summary>Déjà venus, pas connectés (${avant.length})</summary>${tableAppareils(avant, true)}</details>` : ''}<div>${bouton('autoriser', b.droits?.length ? 'Droits à retirer' : 'Gérer l\'accès', 'data-n="Box"')}</div>` : b.reconnue ? `<div><p class="note" style="margin-bottom:12px">${C.Box === 'refusee' ? 'La box ne laisse plus lire le débit et les appareils.' : 'L\'appli peut lire son débit et les appareils connectés, avec ton accord donné sur la box.'}</p>${bouton('autoriser', 'Relier ta box', 'data-n="Box"')}</div>` : '<p class="note">Cette box ne donne pas plus d\'informations. La carte marche quand même.</p>'}<label class="champ">Nom affiché sur la carte<input data-boxnom maxlength="40" value="${esc(b.nom)}"></label>`);
  ficheOuverte = '#box'; if (lie) fen.classList.add('large');
};
const ficheInternet = () => ouvrirFen(`<div class="ligne tetefiche"><h2 id="fenTitre">Internet</h2><span class="badge${R.internet?.ok === false ? ' off' : ''}">${R.internet?.ok === false ? '○ ne répond plus' : '● en ligne'}</span></div><dl class="faits"><dt>Dernier contrôle</dt><dd>${R.internet ? depuis(R.internet.quand) : 'Aucun'}</dd><dt>Dernière coupure vue</dt><dd>${R.coupure ? quand(R.coupure) : 'Aucune depuis 30 jours ou depuis le premier scan'}</dd></dl><p class="note">Spark vérifie toutes les 5 minutes. Une coupure plus courte peut passer inaperçue.</p>`);

/* ---------- Gestes ---------- */
const GESTES = {
  nommerParc, connexions, fermer() { if (fen.open) fen.close(); else fermerCoin(true); }, reessayer() { demarrer(); },
  envoyerBox, autoriser(b) { demanderAcces(b.dataset.n, b); }, delier, refuser(b) { const n = b.dataset.n; ecrire({ action: 'refuser', service: n }, `C'est noté. Tu peux changer d'avis dans « Connexions »`); }, mesurer(b) { guider(b.dataset.id, b); },
  preciser, type: preciserType, definirType(b) { ecrire({ action: 'role', id: b.dataset.id, role: b.dataset.v }, `${nomMach(b.dataset.id)} : ${ROLES[b.dataset.v].toLowerCase()}`); }, nommerBox,
  duree(b) { duree = b.dataset.v; refaireFiche(); $(`#fen [data-act="duree"][data-v="${duree}"]`)?.focus(); },
  cloud() { ficheCloud(); }, fournisseur(b) { ficheFournisseur(b.dataset.n); },
  retirerFiche(b) { const { quoi, id } = b.dataset, n = quoi === 'machine' ? nomMach(id) : quoi === 'service' ? R.services.find(s => s.id === id)?.nom : id; if (b.dataset.sur) return ecrire({ action: 'retirer', quoi, id }, `${n} n'est plus sur la carte`, () => { if (fen.open) fen.close(); montrer(); }); b.dataset.sur = '1'; b.textContent = 'Confirmer le retrait'; },
  scan() { if (pret() && !scanEnCours) relire(); }, passer() { finDecouverte(); montrer(); annoncer(`Scan terminé : ${bilan()}`); },
  zin() { zoom = Math.min(2.5, (zoom ?? baseZoom()) * 1.25); ajuster(); }, zout() { zoom = Math.max(Math.min(.6, baseZoom()), (zoom ?? baseZoom()) / 1.25); ajuster(); },
  ranger(b) { if (b.dataset.sur) return ecrire({ action: 'ranger' }, 'La carte se range à nouveau toute seule'); b.dataset.sur = '1'; b.textContent = 'Confirmer : perdre ma disposition'; },
  machine(b) { ficheMachine(mach(b.dataset.id)); }, versOutils() { tab = 'outils'; filtre = 'tout'; montrer(); scrollTo(0, 0); },
  ouvrir(b) { const u = adresseSure(R.services.find(x => x.id === b.dataset.id)?.url); if (u) window.open(u, '_blank', 'noopener,noreferrer'); },
  ajoutOutil: formOutil, ajoutDomaine(b) { formDomaine(null, b); }, completer(b) { formDomaine(R.domaines.find(d => d.nom === b.dataset.nom), b); }, box: ficheBox, internet: ficheInternet,
  changerCle(b) { demanderAcces(b.dataset.n, b, true); },
  copierLigne() { const z = $('#ligneMesure'); copierTexte(z.textContent, z, 'Commande copiée'); },
  copier(b) { copierTexte(b.dataset.t, b, `Copié : ${b.dataset.t}`); },
  ajoutCloud, formMachine, ajouter, completerTout
};
/* Doigt ou souris sur la courbe : l'heure et la valeur de ce point. */
const lirePoint = e => {
  const z = e.target.closest?.('[data-courbe]'), dit = $('#procDit'); if (!dit) return; const c = $('.curseur', dit.parentNode);
  if (!z) { if (!c.hidden) { c.hidden = true; dit.textContent = dit.dataset.dit; } return; }
  const k = z.getBoundingClientRect(), long = DUREES[duree][0], l = mach(z.dataset.courbe)?.[duree] || [], fin = Math.max(Date.now() / 1000, l.at(-1)?.[0] || 0), t = fin - long + (e.clientX - k.left) / k.width * long, p = l.reduce((a, b) => !a || Math.abs(b[0] - t) < Math.abs(a[0] - t) ? b : a, null);
  if (!p) return; c.hidden = false; c.style.left = `${Math.max(0, (p[0] - fin + long) / long * 100)}%`; dit.textContent = `${new Date(p[0] * 1000).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })} : ${p[1]} %`;
};
['pointermove', 'pointerdown'].forEach(t => document.addEventListener(t, lirePoint));
document.addEventListener('pointerdown', e => {
  const n = e.target.closest?.('#stage > .node'); if (!n || e.button || !e.isPrimary || scanEnCours || prise) return; const c = places.get(n.dataset.cle); if (!c) return;
  avale = false; prise = { n, c, x: e.clientX, y: e.clientY, x0: e.clientX, y0: e.clientY, id: e.pointerId, doigt: e.pointerType === 'touch' }; const b = n.getBoundingClientRect(); prise.large = !FIXES.includes(c.cle) && e.clientX > b.right - (prise.doigt ? 24 : 10); if (prise.doigt) prise.tempo = setTimeout(saisir, 350);
});
document.addEventListener('pointermove', e => {
  const p = prise; if (!p || e.pointerId !== p.id) return; if (!p.tient && !p.doigt && !e.buttons) { prise = null; return; } p.x = e.clientX; p.y = e.clientY; if (p.tient || Math.hypot(p.x - p.x0, p.y - p.y0) < (p.doigt ? 10 : 5)) return;
  if (p.doigt) lacher(false); else { const { x, y } = p; p.x = p.x0; p.y = p.y0; saisir(); p.x = x; p.y = y; }
});
document.addEventListener('pointerup', e => { if (prise?.id === e.pointerId) { const p = prise; if (p.tient && p.n.isConnected) { const st = $('#stage').getBoundingClientRect(); if (p.large) elargir(p, (p.x - (st.left - p.st0)) / p.s); else placerCase(p.c, (p.x - st.left) / p.s - p.dx, (p.y - st.top) / p.s - p.dy); } lacher(true); } });
document.addEventListener('pointercancel', e => { if (prise?.id === e.pointerId) lacher(false); });
document.addEventListener('keydown', e => { if (e.key === 'Escape' && prise?.tient) lacher(false); });
$('#vue').addEventListener('touchmove', e => { if (prise?.tient) e.preventDefault(); }, { passive: false });
$('#vue').addEventListener('contextmenu', e => { if (prise?.doigt) e.preventDefault(); });
addEventListener('click', e => { if (avale) { avale = false; e.stopPropagation(); e.preventDefault(); } }, true); /* lacher une case n'ouvre pas sa fiche */
document.addEventListener('click', e => {
  if (!coin.hidden && !coin.contains(e.target)) {
    const centre = !!retour, saisie = $$('input:not([type=checkbox])', coin).some(i => i.value !== i.defaultValue);
    if (!saisie) fermerCoin(); /* clic a cote : on ferme, sauf si une saisie est en cours */
    if (centre) return; /* ce qui est derriere le voile ne se declenche pas */
  }
  const b = e.target.closest('button'); if (!b) return;
  if (b.dataset.act) GESTES[b.dataset.act](b); else if (b.dataset.tab) { tab = b.dataset.tab; montrer(); } else if (b.dataset.filtre) { filtre = b.dataset.filtre; montrer(); $(`[data-filtre="${filtre}"]`).focus(); }
});
document.addEventListener('change', e => {
  if (e.target.name === 'type' && $('#zMach')) { $('#zMach').hidden = e.target.value !== 'hors'; return; }
  if ('boxnom' in (e.target.dataset || {})) { const v = e.target.value.trim(); if (v) ecrire({ action: 'box', nom: v }, 'Nom de la box enregistré', montrer); return; }
  if (e.target.dataset?.role) { const id = e.target.dataset.role, v = e.target.value; ecrire({ action: 'role', id, role: v }, `${nomMach(id)} : ${(ROLES[v] || 'type à préciser').toLowerCase()}`, montrer); return; }
  const q = e.target.dataset?.prec; if (!q) return; const s = R.services.find(x => x.id === e.target.dataset.id), dansCoin = coin.contains(e.target);
  ecrire({ action: 'preciser', id: s.id, [q]: e.target.value }, '', () => { const n = R.services.find(x => x.id === s.id), fini = !aPreciser(n); if (fini && dansCoin) fermerCoin(); if (fen.open && ficheOuverte) refaireFiche(); montrer(); if (fini) annoncer(`${n.nom} est rangé dans « ${n.usage} »`); });
});
document.addEventListener('submit', e => {
  e.preventDefault(); if (e.target.id === 'fRelier') return relier(e.target); if (e.target.id === 'fMesures') return ouvrirMesures(e.target); const id = e.target.id, f = Object.fromEntries(new FormData(e.target)), nom = f.nom.trim(); if (!nom) return;
  if (id === 'fParc') return commencer(nom, $('.btn', e.target));
  if (id === 'fNom') return ecrire({ action: 'nom', nom }, `Ton parc s'appelle maintenant « ${nom} »`);
  ecrire({ ...f, nom, action: { fBox: 'box', fOutil: 'service', fMachine: 'machine', fDomaine: 'domaine' }[id] }, `${nom} : c'est enregistré`);
});
fen.addEventListener('pointerdown', e => {
  if (e.target !== fen) return; const c = fen.getBoundingClientRect(); if (e.clientX >= c.left && e.clientX <= c.right && e.clientY >= c.top && e.clientY <= c.bottom) return;
  e.preventDefault(); fen.close();
});
coin.addEventListener('keydown', e => { if (e.key === 'Escape') fermerCoin(true); });
let tR, large = innerWidth; addEventListener('resize', () => { clearTimeout(tR); tR = setTimeout(() => { if (innerWidth !== large) { large = innerWidth; if (R && !scanEnCours) montrer(); } else ajuster(); }, 150); });
setInterval(entete, 10000); setInterval(rafraichir, 60000); document.addEventListener('visibilitychange', rafraichir);
/* Premiere ouverture : le nom, puis un vrai scan, montre piece par piece une fois recu. */
const commencer = async (nom, b) => {
  if (b.disabled) return; b.disabled = true; b.textContent = 'Je cherche…';
  if (await ecrire({ action: 'nom', nom }, '', () => {})) try { recevoir(await appeler('scan', {})); tab = 'carte'; zoom = null; montrer(); return decouvrir({ fin: seulIci() || 'Clique sur un « + » de la carte pour la compléter' }); } catch (e) { annoncer('Le scan n\'a pas abouti. Réessaie dans un instant'); }
  b.disabled = false; b.textContent = 'Commencer';
};
const demarrer = async () => { panne = false; montrer(); try { recevoir(await appeler('etat')); } catch (e) { panne = true; } montrer(); solderDepot(); };
demarrer();
})();
