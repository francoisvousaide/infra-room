"""Essaie les programmes d'installation des mesures sur une vraie machine jetable (GitHub Actions), jamais sur la tienne.
Un vrai hub Beszel, une vraie adresse https, puis les commandes telles que l'ecran d'Infra Room les donne."""
import hashlib, io, json, os, pathlib, platform, socket, ssl, stat, subprocess, sys, tarfile, tempfile, time, urllib.request, zipfile
if os.environ.get('GITHUB_ACTIONS') != 'true': sys.exit("Cet essai installe et retire un programme : il ne tourne que sur une machine jetable.")
WIN, MAC = os.name == 'nt', platform.system() == 'Darwin'
B, K = '0.21.2', '2.11.9'
SOMMES = {'beszel_windows_amd64.zip': '13ab66d24179dd1096140e5528923ee473a59897c90f59342aae55fa8c2e6b79', 'beszel_darwin_arm64.tar.gz': '4c715c9f3d58c07f9675a7e6619dbf86ea1214e74e162473672f612064dff632', 'beszel_linux_amd64.tar.gz': '7d0b8d9547e36aa05230763fed3d9b75fb5a72e37b9d813712ba1c0c21fed045',
          f'caddy_{K}_windows_amd64.zip': 'ad93112d335ee687100c4c9f11bced16ca590377976b7fe7883882b9e797e472', f'caddy_{K}_mac_arm64.tar.gz': 'd075afc620376679a77b453399bf7ada264cab3280b2833e4ed1372abc0c1c13', f'caddy_{K}_linux_amd64.tar.gz': '5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb'}
T = pathlib.Path(tempfile.mkdtemp()); H = 'https://localhost:8443'; H2 = 'https://localhost:8444'
BRUT = f"https://raw.githubusercontent.com/{os.environ['GITHUB_REPOSITORY']}/{os.environ['GITHUB_SHA']}/installer-beszel-mesurer"
def etape(t): print(f'\n=== {t}', flush=True)
def voir(ok, t):
    print(('  bon    ' if ok else '  RATÉ   ') + t, flush=True)
    if not ok: diagnostic(); sys.exit(1)
def lancer(*c, **k): return subprocess.run(c, capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=240, **k)
def prendre(depot, version, f, prog):
    o = urllib.request.urlopen(f'https://github.com/{depot}/releases/download/v{version}/{f}').read(); s = hashlib.sha256(o).hexdigest()
    if SOMMES[f] and s != SOMMES[f]: sys.exit(f'{f} : somme inattendue {s}')
    p = T / (prog + ('.exe' if WIN else ''))
    p.write_bytes(zipfile.ZipFile(io.BytesIO(o)).read(p.name) if WIN else tarfile.open(fileobj=io.BytesIO(o)).extractfile(prog).read()); p.chmod(0o755); return str(p)
def api(m, ch, corps=None, jeton=''):
    r = urllib.request.Request('http://127.0.0.1:8090' + ch, method=m, data=json.dumps(corps).encode() if corps is not None else None, headers={'Content-Type': 'application/json', 'Authorization': jeton})
    return json.loads(urllib.request.urlopen(r, timeout=20).read() or b'{}')
def commande(*a):
    """La commande de l'ecran, mot pour mot."""
    if WIN: return lancer('powershell', '-NoProfile', '-Command', "[Console]::OutputEncoding=[Text.Encoding]::UTF8; & ([scriptblock]::Create((irm '" + BRUT + ".ps1'))) " + ' '.join(f"'{x}'" for x in a), env=ENV)
    return lancer('sh', '-c', f'u={BRUT}.sh; (curl -fsSL $u || wget -qO- $u) | sh -s -- ' + ' '.join(a), env=ENV)
def machines(): return api('GET', '/api/collections/systems/records?perPage=50', None, jeton)['items']
def attendre(test, s=100):
    fin = time.time() + s
    while time.time() < fin:
        for m in machines():
            if test(m): return m
        time.sleep(3)
def bien(m): return m['status'] == 'up' and (m.get('info') or {}).get('mp', 0) > 0 and m['info'].get('dp', 0) > 0
def diagnostic():
    print('machines vues par le hub :', json.dumps(machines(), ensure_ascii=False)[:1500])
    if WIN: print(lancer('powershell', '-NoProfile', '-Command', 'Get-ScheduledTask infra-room-mesures | Get-ScheduledTaskInfo | fl; Get-Process beszel-agent | fl Id,Path,StartTime; ls "$env:ProgramFiles\\infra-room-mesures" -Recurse | ft FullName,Length').stdout)
    elif MAC: print(lancer('sh', '-c', 'launchctl print gui/$(id -u)/fr.infra-room-mesures | head -60').stdout)
    else: print(lancer('sh', '-c', 'sudo journalctl -u infra-room-mesures --no-pager -n 30').stdout)
    print((T / 'caddy.txt').read_text(errors='replace')[-1500:])
def tourne():
    if WIN: return 'beszel-agent.exe' in lancer('tasklist').stdout
    return lancer('pgrep', '-x', 'beszel-agent').returncode == 0
ENV = dict(os.environ)

etape(f'Préparation : {platform.platform()}')
suf = 'windows_amd64.zip' if WIN else 'darwin_arm64.tar.gz' if MAC else 'linux_amd64.tar.gz'
hub, caddy = prendre('henrygd/beszel', B, 'beszel_' + suf, 'beszel'), prendre('caddyserver/caddy', K, f'caddy_{K}_' + suf.replace('darwin', 'mac'), 'caddy')
(T / 'Caddyfile').write_text('{\n\tadmin off\n\tauto_https disable_redirects\n\tskip_install_trust\n\tstorage file_system "%s"\n}\n%s, %s {\n\ttls internal\n\treverse_proxy /api/beszel/agent-connect 127.0.0.1:8090\n\trespond /infra-room/ ok\n}\n' % ((T / 'c').as_posix(), H, H2))
subprocess.Popen([hub, 'serve', '--http', '127.0.0.1:8090', '--dir', str(T / 'hub')], stdout=open(T / 'hub.txt', 'w'), stderr=subprocess.STDOUT)
subprocess.Popen([caddy, 'run', '--config', str(T / 'Caddyfile')], stdout=open(T / 'caddy.txt', 'w'), stderr=subprocess.STDOUT)
racine = T / 'c/pki/authorities/local/root.crt'
for _ in range(60):
    try: api('GET', '/api/health'); assert racine.exists(); break
    except Exception: time.sleep(1)
if WIN: r = lancer('certutil', '-addstore', '-f', 'Root', str(racine))
elif MAC: r = lancer('sudo', 'security', 'add-trusted-cert', '-d', '-r', 'trustRoot', '-k', '/Library/Keychains/System.keychain', str(racine))
else: r = lancer('sh', '-c', f'sudo cp {racine} /usr/local/share/ca-certificates/essai.crt && sudo update-ca-certificates')
print(r.returncode, r.stdout[-300:], r.stderr[-300:])
passe = 'essai-jetable-2026'; api('POST', '/api/beszel/create-user', {'email': 'essai@example.com', 'password': passe})
e = api('POST', '/api/collections/users/auth-with-password', {'identity': 'essai@example.com', 'password': passe}); jeton, moi = e['token'], e['record']['id']
cle = api('GET', '/api/beszel/info', None, jeton)['key'].split(' ')[1]
def code():
    try: return api('GET', '/api/beszel/universal-token?enable=1&permanent=0', None, jeton)['token']
    except Exception: return api('POST', '/api/beszel/universal-token', {'enable': 1, 'permanent': 0}, jeton)['token']
c = code(); print('hub prêt, code', len(c), 'clé', len(cle))

etape('Commandes refusées')
r = commande(H, c); voir('il manque une partie' in r.stdout, 'commande incomplète : ' + r.stdout.strip()[:120])
r = commande('http://localhost:8443', c, cle); voir('adresse du hub inattendue' in r.stdout, 'adresse sans https : ' + r.stdout.strip()[:120])
r = commande('deplacer', H2); voir("n'est pas installé ici" in r.stdout, 'déplacer sans installation : ' + r.stdout.strip()[:120])
voir(not tourne(), "rien n'a été installé")

etape('Installation')
r = commande(H, c, cle); print(r.stdout, r.stderr[-1500:]); voir("C'est installé" in r.stdout, 'la commande va au bout')
m = attendre(bien); voir(bool(m), 'la machine se présente et envoie ses mesures : ' + json.dumps(m and {'nom': m['name'], 'info': m['info']}, ensure_ascii=False)[:500])
s = api('GET', '/api/collections/system_stats/records?perPage=1', None, jeton)['items']; print('  mesures :', {k: s[0]['stats'].get(k) for k in ('cpu', 'm', 'mu', 'd', 'du')} if s else 'pas encore')
if WIN:
    q = lancer('powershell', '-NoProfile', '-Command', '$p=Get-CimInstance Win32_Process -Filter "Name=\'beszel-agent.exe\'"; (Get-Process beszel-agent -IncludeUserName).UserName; $p.CommandLine; (Get-NetTCPConnection -OwningProcess $p.ProcessId -State Listen -EA SilentlyContinue).LocalPort').stdout; print(q)
    voir('LOCAL SERVICE' in q, 'il tourne sous le compte sans droits de Windows'); voir(c not in q, "le code ne se voit pas dans la liste des programmes")
    q = lancer('icacls', os.environ['ProgramFiles'] + '\\infra-room-mesures\\code').stdout; print(q); voir('Users' not in q and 'Everyone' not in q, 'les autres utilisateurs ne peuvent pas lire le code')

etape('Deuxième installation par-dessus')
r = commande(H, c, cle); print(r.stdout, r.stderr[-800:]); voir("C'est installé" in r.stdout, 'la commande se rejoue'); time.sleep(5)
voir(bool(attendre(bien)) and len(machines()) == 1, 'toujours une seule machine')

if WIN:
    etape('Programme tué : Windows le relance')
    q = lancer('powershell', '-NoProfile', '-Command', 'Stop-Process -Name beszel-agent -Force; Start-Sleep 4; $t=Get-ScheduledTask infra-room-mesures; "etat " + $t.State; "reveil " + [int](((Get-ScheduledTaskInfo $t).NextRunTime - (Get-Date)).TotalMinutes)').stdout; print(q)
    voir('etat Ready' in q and any(f'reveil {k}' in q for k in range(6)), 'la tâche attend et repart dans 5 minutes au plus')

etape('Déplacer vers une autre adresse')
r = commande('deplacer', H2); print(r.stdout, r.stderr[-800:]); voir("C'est fait" in r.stdout, 'la commande va au bout')
time.sleep(12); voir(bool(attendre(bien)) and tourne(), 'les mesures arrivent toujours')

etape('Retirer')
r = commande('retirer'); print(r.stdout, r.stderr[-800:]); time.sleep(2); voir("C'est retiré" in r.stdout and not tourne(), 'plus rien ne tourne')
if WIN: voir(not os.path.exists(os.environ['ProgramFiles'] + '\\infra-room-mesures') and lancer('schtasks', '/query', '/tn', 'infra-room-mesures').returncode != 0, 'ni dossier, ni tâche')
for x in machines(): api('DELETE', '/api/collections/systems/records/' + x['id'], None, jeton)

etape('Serveur à sens unique : il ne peut pas joindre Spark, Spark vient lire')
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as k: k.connect(('1.1.1.1', 53)); ip = k.getsockname()[0]
faux = T / 'faux'; faux.mkdir(); PERDU = 'https://localhost:9'
def tailscale(etiquette):
    j = '{"Self":{%s}}' % ('"Tags":["tag:server"]' if etiquette else '')
    if WIN: (faux / 'tailscale.cmd').write_text(f'@if "%1"=="ip" (echo {ip}) else (echo {j})\r\n')
    else: p = faux / 'tailscale'; p.write_text(f"#!/bin/sh\n[ \"$1\" = ip ] && echo {ip} || echo '{j}'\n"); p.chmod(0o755)
ENV['PATH'] = str(faux) + os.pathsep + ENV['PATH']
tailscale(False); r = commande(PERDU, c, cle); voir("n'arrive pas à joindre" in r.stdout and not tourne(), 'sans étiquette, il s’arrête : ' + r.stdout.strip()[:120])
tailscale(True); r = commande(PERDU, c, cle); print(r.stdout, r.stderr[-1200:]); voir("C'est installé" in r.stdout, 'avec étiquette, il écoute')
api('POST', '/api/collections/systems/records', {'name': 'sens-unique', 'host': ip, 'port': '45876', 'users': [moi]}, jeton)
voir(bool(attendre(bien)), 'le hub lit ses mesures'); commande('retirer'); time.sleep(2); voir(not tourne(), 'retiré')
print('\nTout est bon.')
