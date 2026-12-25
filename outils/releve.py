#!/usr/bin/env python3
"""Releve ce que la machine de Spark est seule a savoir : son nom, son systeme, les reseaux prives installes. Lecture seule, aucun secret."""
import json, os, platform, shutil, subprocess, sys
def sh(*c):
    try: return subprocess.run(c, capture_output=True, text=True, timeout=15).stdout.strip()
    except Exception: return ''
mac = platform.system() == 'Darwin'
if mac:
    nom, os_, version = sh('scutil', '--get', 'ComputerName') or platform.node(), 'macOS', sh('sw_vers', '-productVersion')
    try: hw = json.loads(sh('system_profiler', 'SPHardwareDataType', '-json'))['SPHardwareDataType'][0]
    except Exception: hw = {}
    modele = ' '.join(x for x in (hw.get('machine_name', ''), hw.get('chip_type', '').replace('Apple ', '')) if x)
else:
    nom, os_, modele, version = platform.node(), 'Linux', '', ''
    if os.path.exists('/etc/os-release'):
        version = dict(l.rstrip().split('=', 1) for l in open('/etc/os-release') if '=' in l).get('PRETTY_NAME', '').strip('"')
def outil(nom, app): return shutil.which(nom) or (app if os.path.exists(app) else '')
liens, detecte = [], {'Tailscale': True} # Spark a sa propre adresse Tailscale, meme quand la machine n'y est pas
ts = outil('tailscale', '/Applications/Tailscale.app/Contents/MacOS/Tailscale')
if ts:
    ip = sh(ts, 'ip', '-4').split('\n')[0]
    if ip.count('.') == 3: liens.append({'net': 'tailscale', 'ip': ip})
nb = outil('netbird', '/Applications/NetBird.app/Contents/MacOS/netbird')
if nb:
    detecte['NetBird'] = True
    try: ip = json.loads(sh(nb, 'status', '--json')).get('netbirdIp', '').split('/')[0]
    except Exception: ip = ''
    if ip: liens.append({'net': 'netbird', 'ip': ip})
if not liens: liens.append({'net': 'local', 'ip': ''})
if 'cloudflared' in sh('docker', 'ps', '--format', '{{.Names}}'): detecte['Cloudflare'] = True
print(json.dumps({'nom': nom[:60], 'modele': modele, 'os': os_, 'version': version, 'liens': liens, 'detecte': detecte, 'appli': sys.argv[1]}, ensure_ascii=False))
