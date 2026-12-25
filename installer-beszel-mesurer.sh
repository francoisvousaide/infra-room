#!/bin/sh
# Infra Room : installe le programme de mesure Beszel (licence MIT) sur cette machine, version fixe et verifiee.
# Il lit la memoire, le disque et le processeur. Il n'a acces ni a Docker, ni aux journaux, et ne donne pas la main sur la machine.
# La meme commande partout, Mac ou Linux ; le script s'adapte a la machine :
#   … | sh -s -- <adresse du hub> <code> <cle publique>
#     cas courant : cette machine appelle le hub ; rien n'ecoute
#     serveur etiquete dans Tailscale, qui n'a pas le droit d'appeler les autres : seul le hub peut l'interroger, sur l'adresse privee
#   … | sh -s -- deplacer <nouvelle adresse du hub>   change seulement l'adresse appelee ; le code deja range ne bouge pas
#   … | sh -s -- retirer                              retire tout
# Sur Linux, il demande lui-meme les droits d'administrateur (sudo) au moment d'installer.
set -eu
tout() { # lu en entier avant d'agir : un telechargement coupe n'execute rien
LC_ALL=C; export LC_ALL # meme lecture partout, quelle que soit la langue du terminal
VERSION=0.21.2; NOM=infra-room-mesures
dire() { printf '%s\n' "$*"; }
arret() { dire "Arrêt : $*"; exit 1; }
adm() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }
prendre() { if command -v curl >/dev/null 2>&1; then curl -fsSL --connect-timeout 10 --max-time 120 "$1"; else wget -q -T 20 -t 2 -O - "$1"; fi; }
systeme=$(uname -s); proc=$(uname -m)
case "$proc" in arm64|aarch64) proc=arm64 ;; x86_64|amd64) proc=amd64 ;; armv7l) proc=armv7 ;; *) arret "processeur $proc non prévu" ;; esac
case "$systeme-$proc" in
  Darwin-arm64) somme=34de4108db8e9d9f30094d4c887e8b46d33444709abff09bd2c7d83bc17ff385 ;;
  Darwin-amd64) somme=1cb1233e9a69d543fa139615c01d96a596875bbc9194e2c70722d4d163bb45ad ;;
  Linux-amd64) somme=0359a4c3b9d800ba865b2be4081c7f0df8ba29a8c5c0ac76e72f490f28496909 ;;
  Linux-arm64) somme=4f5dcea27c3f9e2ba30218e7d7039f4df548ded1c470df9eefe00975722aad13 ;;
  Linux-armv7) somme=cccc6243576ec767da19842640476029717c3707a42634eb4a3284eb5e676113 ;;
  *) arret "système $systeme ($proc) non prévu" ;;
esac
mac=non; [ "$systeme" = Darwin ] && mac=oui
if [ $mac = oui ]; then
  [ "$(id -u)" != 0 ] || arret "relance la commande sans sudo"
  D="$HOME/Library/Application Support/$NOM"; P="$HOME/Library/LaunchAgents/fr.$NOM.plist"; S="gui/$(id -u)/fr.$NOM"
else
  [ -d /run/systemd/system ] || arret "cette machine n'a pas systemd (Home Assistant OS, par exemple)"
  [ "$(id -u)" = 0 ] || command -v sudo >/dev/null 2>&1 || arret "il faut les droits d'administrateur, et sudo n'est pas installé ici"
  D=/opt/$NOM; P=/etc/systemd/system/$NOM.service
fi
if [ "${1:-}" = retirer ]; then
  if [ $mac = oui ]; then launchctl bootout "$S" 2>/dev/null || true; rm -f "$P"; rm -rf "${D:?}"
  else adm systemctl disable --now $NOM 2>/dev/null || true; adm rm -rf "$P" "${D:?}" /var/lib/private/$NOM /var/lib/$NOM; adm systemctl daemon-reload; fi
  dire "C'est retiré."; exit 0
fi
{ [ "${1:-}" = deplacer ] && [ $# -eq 2 ]; } || [ $# -eq 3 ] || arret "il manque une partie de la commande"
hub=''; code=''; ecoute=''; cle="ssh-ed25519 ${3:-}"
seul() { case "$1" in ''|*[!$2]*) arret "commande mal recopiée" ;; esac; }
if [ "$1" = deplacer ]; then
  hub="$2"; case "$hub" in https://*) ;; *) arret "adresse du hub inattendue" ;; esac; seul "$hub" 'a-z0-9:/.-'
  [ -f "$P" ] || arret "le programme de mesure n'est pas installé ici"
  prendre "$hub/infra-room/" >/dev/null 2>&1 || arret "cette machine n'arrive pas à joindre $hub. Rien n'a été changé"
  if [ $mac = oui ]; then
    plutil -extract EnvironmentVariables.HUB_URL raw "$P" >/dev/null 2>&1 || arret "réglage inattendu. Rien n'a été changé"
    plutil -replace EnvironmentVariables.HUB_URL -string "$hub" "$P"
    launchctl bootout "$S" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$P" 2>/dev/null || { sleep 2; launchctl bootstrap "gui/$(id -u)" "$P"; }
  else
    adm grep -q '^Environment=HUB_URL=https://' "$P" || arret "réglage inattendu. Rien n'a été changé"
    adm sed -i "s#^Environment=HUB_URL=[^ ]*#Environment=HUB_URL=$hub#" "$P"
    adm systemctl daemon-reload; adm systemctl restart $NOM; sleep 3; systemctl is-active -q $NOM || arret "le programme ne démarre pas (journalctl -u $NOM)"
  fi
  dire "C'est fait : les mesures partent maintenant vers $hub."; exit 0
fi
seul "$3" 'A-Za-z0-9+/='
case "$1" in https://*) ;; *) arret "adresse du hub inattendue" ;; esac; seul "$1" 'a-z0-9:/.-'; seul "$2" 'A-Za-z0-9-'
if prendre "$1/infra-room/" >/dev/null 2>&1; then hub="$1"; code="$2"; else
  ts=tailscale; command -v $ts >/dev/null 2>&1 || ts=/Applications/Tailscale.app/Contents/MacOS/Tailscale
  prive=$("$ts" ip -4 2>/dev/null | head -n 1) || prive=''
  [ -n "$prive" ] || arret "cette machine n'est pas connectée à Tailscale. Rien n'a été installé"
  # L'etiquette est posee dans Tailscale par la personne : elle designe un serveur a sens unique. Sans elle, ne pas joindre Spark est une panne.
  "$ts" status --self --json --peers=false 2>/dev/null | grep -q '"Tags"' || arret "cette machine n'arrive pas à joindre $1. Rien n'a été installé"
  seul "$prive" '0-9.'; ecoute="$prive:45876"; dire "Ce serveur n'appelle personne : c'est Spark qui viendra lire ses mesures."
fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
dire "Je télécharge Beszel ${VERSION}…"
prendre "https://github.com/henrygd/beszel/releases/download/v$VERSION/beszel-agent_$(printf %s "$systeme" | tr DL dl)_$proc.tar.gz" > "$T/a.tgz" || arret "téléchargement impossible"
if command -v sha256sum >/dev/null 2>&1; then vu=$(sha256sum "$T/a.tgz"); else vu=$(shasum -a 256 "$T/a.tgz"); fi
[ "${vu%% *}" = "$somme" ] || arret "le fichier reçu n'est pas celui attendu. Rien n'a été installé"
tar -xzf "$T/a.tgz" -C "$T" beszel-agent
if [ $mac = oui ]; then
  mkdir -p "$D/donnees" "$HOME/Library/LaunchAgents"; chmod 700 "$D"
  launchctl bootout "$S" 2>/dev/null || true
  install -m 755 "$T/beszel-agent" "$D/beszel-agent"; (umask 077; printf %s "$code" > "$D/code")
  v() { printf '<key>%s</key><string>%s</string>' "$1" "$2"; }
  if [ -n "$ecoute" ]; then mode="$(v LISTEN "$ecoute")"; else mode="$(v HUB_URL "$hub")$(v TOKEN_FILE "$D/code")$(v DISABLE_SSH true)"; fi
  cat > "$P" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>fr.$NOM</string><key>ProgramArguments</key><array><string>$D/beszel-agent</string></array>
<key>EnvironmentVariables</key><dict>$(v KEY "$cle")$(v DOCKER_HOST "")$(v DATA_DIR "$D/donnees")$mode</dict>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>30</integer><key>ProcessType</key><string>Background</string><key>StandardErrorPath</key><string>/dev/null</string></dict></plist>
PLIST
  plutil -lint -s "$P" || arret "réglage illisible"
  launchctl bootstrap "gui/$(id -u)" "$P" 2>/dev/null || { sleep 2; launchctl bootstrap "gui/$(id -u)" "$P"; }
else
  [ "$(id -u)" = 0 ] || dire "Il me faut les droits d'administrateur : écris le mot de passe de ta session s'il est demandé."
  adm mkdir -p "$D"; adm install -m 755 "$T/beszel-agent" "$D/beszel-agent"
  (umask 077; printf %s "$code" > "$T/code"); adm install -m 600 -o root -g root "$T/code" "$D/code"
  if [ -n "$ecoute" ]; then mode="Environment=LISTEN=$ecoute"; else mode="LoadCredential=code:$D/code
Environment=HUB_URL=$hub TOKEN_FILE=%d/code DISABLE_SSH=true"; fi
  adm tee "$P" >/dev/null <<UNIT
[Unit]
Description=Mesures pour Infra Room (Beszel)
After=network-online.target tailscaled.service
Wants=network-online.target
[Service]
ExecStart=$D/beszel-agent
Environment="KEY=$cle"
Environment=DOCKER_HOST= DATA_DIR=/var/lib/$NOM
$mode
DynamicUser=yes
StateDirectory=$NOM
NoNewPrivileges=yes
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ProtectKernelModules=yes
ProtectKernelTunables=yes
RestrictSUIDSGID=yes
MemoryMax=128M
Restart=always
RestartSec=15
[Install]
WantedBy=multi-user.target
UNIT
  adm systemctl daemon-reload; adm systemctl enable -q $NOM; adm systemctl restart $NOM
  sleep 3; systemctl is-active -q $NOM || arret "le programme ne démarre pas (journalctl -u $NOM)"
fi
dire "C'est installé. La mesure arrive dans Infra Room d'ici une minute."
}
tout "$@"
