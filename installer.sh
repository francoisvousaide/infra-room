#!/usr/bin/env bash
# Infra Room : installe Spark (Postgres, n8n, Caddy) et la carte de ton parc sur cette machine, Mac ou Linux.
#   ./installer.sh                 installe, ou met a jour ce qui est deja la (rien de ce que tu as saisi n'est perdu)
#   ./installer.sh --domaine d.fr  si Spark a un nom de domaine (facultatif, change seulement l'adresse de n8n)
#   ./installer.sh --etiquette tag:server   si ton reseau Tailscale range les serveurs sous une etiquette (facultatif)
# Rien n'est ouvert sur Internet : la carte ne se voit que depuis tes appareils connectes a Tailscale.
set -euo pipefail
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; cd "$ICI"
VERSION=1.0
# Le socle, a une version fixe : ses fichiers sont lus chez lui, pas recopies ici.
KIT=https://github.com/usine-io/spark-kit.git; KIT_VERSION=7c412656acbc3926f27859419dd2bf6fa09fee96
SPARK="${INFRA_ROOM_DOSSIER:-$HOME/spark}"; I="$SPARK/infra"; domaine=infra.localhost; etiquette=''; nom=spark
dire() { printf '%s\n' "$*"; }
arret() { printf 'Arrêt : %s\n' "$*" >&2; exit 1; }
while [ $# -gt 0 ]; do case "$1" in
  --domaine) domaine="${2:?}"; shift 2 ;; --etiquette) etiquette="--advertise-tags=${2:?}"; shift 2 ;; --nom) nom="${2:?}"; shift 2 ;;
  *) arret "option inconnue : $1" ;; esac; done
[[ "$domaine" =~ ^[a-z0-9.-]+$ && "$nom" =~ ^[a-z][a-z0-9-]{0,39}$ && "$etiquette" =~ ^(--advertise-tags=tag:[a-z0-9-]+)?$ ]] || arret "option mal écrite"

# ---- 1. Ce qu'il faut sur la machine ----
manque=''; for x in git python3 curl openssl docker; do command -v $x >/dev/null 2>&1 || manque="$manque $x"; done
[ -z "$manque" ] || arret "il manque :$manque. Installe-les, puis relance."
docker info >/dev/null 2>&1 || arret "Docker est installé mais ne répond pas (démarre-le, ou ajoute ton compte au groupe docker)."
docker compose version >/dev/null 2>&1 || arret "il manque « docker compose »."
memoire=$(docker info --format '{{.MemTotal}}'); [ "$memoire" -ge 2000000000 ] || arret "Docker n'a que $((memoire / 1000000)) Mo de mémoire : il en faut 2000."
# Les mesures passent par Tailscale, pour cet ordinateur comme pour les autres : la meme regle partout.
ts=$(command -v tailscale || echo /Applications/Tailscale.app/Contents/MacOS/Tailscale)
"$ts" ip -4 >/dev/null 2>&1 || arret "cet ordinateur n'est pas dans Tailscale. Installe-le (https://tailscale.com/download), connecte-toi, puis relance. Rien n'a été installé."
ailleurs=$(docker compose ls -a --format json | python3 -c "import json,sys; print(next((p['ConfigFiles'].split(',')[0] for p in json.load(sys.stdin) if p['Name']=='spark'), ''))")
[ -z "$ailleurs" ] || [ "$ailleurs" = "$I/compose.yml" ] || arret "un autre Spark tourne déjà ici ($ailleurs). Relance avec INFRA_ROOM_DOSSIER=<son dossier parent>."
dc() { (cd "$I" && docker compose "$@"); }

# ---- 2. Spark ----
if [ ! -f "$I/compose.yml" ]; then
  dire "1/6 Je prépare Spark dans $SPARK"
  mkdir -p "$SPARK" "$I/apps" "$I/scripts" "$I/logs" "$I/backups"
  if [ ! -d "$SPARK/spark-kit/.git" ]; then
    git init -q "$SPARK/spark-kit"; git -C "$SPARK/spark-kit" remote add origin "$KIT"
    git -C "$SPARK/spark-kit" fetch -q --depth 1 origin "$KIT_VERSION" && git -C "$SPARK/spark-kit" checkout -q FETCH_HEAD
  fi
  K="$SPARK/spark-kit/deploy"; cp "$K/compose.runners.yml" "$K/env.example" "$I/"; cp -R "$K/config" "$I/"; cp "$K"/scripts/*.sh "$I/scripts/"; chmod +x "$I"/scripts/*.sh "$I/config/postgres/init-db.sh"
  [ -f "$I/.env" ] || "$I/scripts/init-env.sh" --prefix spark --domain "$domaine" "$I/.env" >/dev/null
  cp "$K/compose.yml" "$I/compose.yml" # en dernier : sa presence dit que l'etape est finie
else dire "1/6 Spark est déjà là, je le garde"; fi
C="$I/compose.override.yml"; E="$I/infra-room.json"; mkdir -p "$I/config/tailscale" "$I/config/caddy/sites.d" "$I/config/caddy/app.d" "$I/config/caddy/prive/infra-room"
[ ! -f "$C" ] || grep -q "Pose par l'installation d'Infra Room" "$C" || arret "$C existe déjà et n'est pas de moi : ajoute-lui toi-même le contenu de spark/compose.infra-room.modele.yml."
etat() { python3 - "$E" "$1" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1])) if os.path.exists(sys.argv[1]) else {}
v = d.get(sys.argv[2], ''); print(json.dumps(v) if isinstance(v, dict) else v)
PY
}
composer() { sed -e "s/@NOM@/$nom/" -e "s/@ETIQUETTE@/$etiquette/" -e "s/@ADRESSE@/$1/" "$ICI/spark/compose.infra-room.modele.yml" > "$C.neuf"; mv "$C.neuf" "$C"; }
if [ -f "$E" ]; then nom=$(etat nom); [ -n "$etiquette" ] || etiquette=$(etat etiquette); fi
cp "$ICI/spark/serve.json" "$I/config/tailscale/serve.json"
adresse=$(etat adresse); composer "${adresse%%.*}"
dire "2/6 Je démarre les programmes (quelques minutes la première fois)"
dc up -d --quiet-pull 2>&1 | grep -iE 'error|denied|failed' || true
pret() { dc exec -T n8n node -e "fetch('http://127.0.0.1:5678/healthz/readiness').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1; }
for _ in $(seq 1 90); do pret && break; sleep 4; done; pret || arret "n8n ne démarre pas (cd $I && docker compose logs n8n)."

# ---- 3. L'adresse privee ----
dire "3/6 L'adresse privée de Spark"
ts() { dc exec -T tailscale tailscale "$@"; }
lire() { ts status --json --peers=false 2>/dev/null | python3 -c "
import json,sys
try: d=json.load(sys.stdin)
except Exception: d={}
print(d.get('BackendState',''), d.get('AuthURL','') or '-', (d.get('CertDomains') or ['-'])[0], ((d.get('Self') or {}).get('DNSName') or '-').rstrip('.'))"; }
montre=''; prevenu=''
for i in $(seq 1 400); do
  read -r e lien cert dns <<<"$(lire)" || true
  if [ "$e" = Running ]; then
    [ "$cert" = - ] || break
    [ -n "$prevenu" ] || { prevenu=1; dire "    Il manque les certificats https : ouvre https://login.tailscale.com/admin/dns et clique « Enable HTTPS ». J'attends."; }
    [ $((i % 8)) -ne 0 ] || dc restart tailscale >/dev/null 2>&1
  elif [ "$lien" != - ] && [ -n "$lien" ] && [ "$lien" != "$montre" ]; then montre="$lien"; dire "    Ouvre cette adresse et accepte la machine « $nom » : $lien"; fi
  sleep 3
done
[ "${cert:--}" != - ] || arret "Tailscale n'est pas relié. Relance quand tu veux, je reprendrai ici."
adresse="$cert"; dire "    Reliée : https://$adresse"
composer "${adresse%%.*}"; dc up -d >/dev/null 2>&1

# ---- 4. La base ----
dire "4/6 La base de données"
sql() { dc exec -T postgres psql -X -q -At -v ON_ERROR_STOP=1 --single-transaction -U spark_owner -d spark; }
echo "CREATE TABLE IF NOT EXISTS jp_migration (nom text PRIMARY KEY, le timestamptz NOT NULL DEFAULT now());" | sql 2>/dev/null
for f in "$ICI"/sql/*.sql; do n=$(basename "$f" .sql)
  [ -z "$(echo "SELECT 1 FROM jp_migration WHERE nom = '$n';" | sql)" ] || continue
  { cat "$f"; printf "\nINSERT INTO jp_migration (nom) VALUES ('%s');\n" "$n"; } | sql >/dev/null 2>"$I/logs/infra-room-sql.txt" || { cat "$I/logs/infra-room-sql.txt" >&2; arret "la base refuse $n."; }
done

# ---- 5. n8n ----
dire "5/6 n8n, le coffre et les workflows"
courriel="${INFRA_ROOM_COURRIEL:-}"; passe="${INFRA_ROOM_MOTDEPASSE:-}"
if [ -z "$courriel" ] || [ -z "$passe" ]; then
  [ -r /dev/tty ] || arret "il faut un terminal pour choisir le compte n8n."
  dire "    Le compte de n8n, le programme qui garde tes clés (8 caractères au moins, une majuscule, un chiffre)."
  printf '    Adresse e-mail : ' >/dev/tty; read -r courriel </dev/tty; printf '    Mot de passe (il ne s'\''affiche pas) : ' >/dev/tty; read -rs passe </dev/tty; echo >/dev/tty
fi
K="$I/config/caddy/coffre/infra-room"; (umask 077; mkdir -p "$I/config/caddy/coffre")
sortie=$(IR_C="$courriel" IR_P="$passe" IR_RO="$(dc exec -T postgres printenv APP_RO_PASSWORD)" IR_RW="$(dc exec -T postgres printenv APP_RW_PASSWORD)" IR_IDS="$(etat ids)" python3 - "$ICI" "$K" <<'PY' | dc exec -T n8n node -e "$(cat "$ICI/outils/poser-n8n.js")"
import glob, json, os, sys
d, e = sys.argv[1], os.environ
print(json.dumps({'courriel': e['IR_C'], 'motdepasse': e['IR_P'], 'ro': e['IR_RO'], 'rw': e['IR_RW'], 'ids': json.loads(e['IR_IDS'] or '{}'), 'coffre': os.path.exists(sys.argv[2]),
  'freebox': open(d + '/caddy/freebox-racines.pem').read(), 'caddy': open(d + '/caddy/site-infra-room.caddy.modele').read(), 'workflows': [json.load(open(f)) for f in sorted(glob.glob(d + '/workflows/*.json'))]}))
PY
) || arret "n8n n'a pas pu être préparé. Rien n'est perdu : relance."
unset passe
printf '%s' "$sortie" | IR_NOM="$nom" IR_ETI="$etiquette" IR_ADR="$adresse" IR_V="$VERSION" python3 -c "
import json, os, sys
r, e, k = json.loads(sys.stdin.read().strip().splitlines()[-1]), os.environ, sys.argv[2]
if r['coffre']:
    with os.fdopen(os.open(k, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w') as f: f.write(r['coffre'])
json.dump({'version': e['IR_V'], 'nom': e['IR_NOM'], 'etiquette': e['IR_ETI'], 'adresse': e['IR_ADR'], 'ids': r['ids']}, open(sys.argv[1], 'w'), indent=1)" "$E" "$K"
unset sortie

# ---- 6. L'ecran ----
dire "6/6 L'écran"
python3 - "$ICI/caddy/site-infra-room.caddy.modele" "$E" "$I/config/caddy/sites.d/infra-room.caddy" <<'PY'
import json, re, sys
t, d = open(sys.argv[1]).read(), json.load(open(sys.argv[2])); v = {**d['ids'], 'HOTE': d['adresse']}
open(sys.argv[3], 'w').write(re.sub(r'@([A-Z]{3,})@', lambda m: v[m.group(1)], t))
PY
cp "$ICI/caddy/app-infra-room.caddy" "$I/config/caddy/app.d/infra-room.caddy"; cp "$ICI/caddy/freebox-racines.pem" "$I/config/caddy/freebox-racines.pem"
cp "$ICI"/ecran/{index.html,app.js,style.css,icone.png} "$I/config/caddy/prive/infra-room/"
dc exec -T caddy caddy validate --config /etc/caddy/Caddyfile >/dev/null 2>"$I/logs/infra-room-caddy.txt" || { tail -3 "$I/logs/infra-room-caddy.txt" >&2; arret "Caddy refuse le réglage."; }
dc exec -T caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null 2>&1
b64=$(python3 "$ICI/outils/releve.py" "$VERSION" | base64 | tr -d '\n'); echo "SELECT jp_declarer(convert_from(decode('$b64', 'base64'), 'UTF8')::jsonb);" | sql >/dev/null
# Le vrai chemin, de Caddy a la base et retour, sans passer par Tailscale.
essai() { dc exec -T caddy wget -qO- --header "Host: $adresse" --header 'X-Forwarded-Proto: https' "http://127.0.0.1/$1" 2>/dev/null; }
for _ in $(seq 1 15); do essai webhook/infra-room/etat | grep -q '"machines"' && break; sleep 2; done
essai webhook/infra-room/etat | grep -q '"machines"' && essai infra-room/ | grep -q 'Infra Room' || arret "la carte ne répond pas encore. Relance."
dire ""; dire "C'est prêt. Depuis un appareil connecté à Tailscale, ouvre :"; dire "  https://$adresse/infra-room/"
