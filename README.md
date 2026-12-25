# Infra Room

La carte de ton parc informatique, chez toi : tes ordinateurs, tes serveurs loués, ta box, tes domaines, et ce qui tourne dessus. Elle se dessine toute seule et ne se voit que depuis tes appareils.

Infra Room s'installe avec [Spark](https://github.com/usine-io/spark-kit), un socle qui réunit une base de données (Postgres), des automatisations (n8n) et un serveur web (Caddy).

## Ce qu'il te faut

- Un ordinateur allumé en permanence, Mac ou Linux, avec Docker et 2 Go de mémoire pour lui.
- `git`, `python3`, `curl` et `openssl` sur cet ordinateur.
- Un compte [Tailscale](https://tailscale.com), le réseau privé qui relie tes machines, avec Tailscale installé sur cet ordinateur et sur ceux que tu veux voir.

## Installer

```bash
git clone https://github.com/francoisvousaide/infra-room.git
```

```bash
./infra-room/installer.sh
```

L'installation te demande deux choses : d'accepter Spark dans Tailscale, puis de choisir le compte de n8n, le programme qui garde tes clés. À la fin, elle donne l'adresse de ta carte.

Pour mettre à jour, récupère la dernière version (`git pull`) et relance la même commande : ce que tu as saisi est gardé.

| Option | À quoi elle sert |
| --- | --- |
| `--domaine exemple.fr` | Spark a un nom de domaine : change l'adresse de n8n |
| `--etiquette tag:server` | Ton réseau Tailscale range les serveurs sous une étiquette |
| `--nom spark` | Le nom de Spark dans Tailscale |

## Remplir la carte

Tout se fait à l'écran. Chaque connexion est facultative et se retire quand tu veux.

| Connexion | Ce qu'elle montre |
| --- | --- |
| Tailscale | Tes machines, leur système, et si elles sont en ligne |
| Beszel (installé avec) | La mémoire, le disque et le processeur |
| Freebox | Le débit et les appareils connectés chez toi |
| Cloudflare, OVH | Tes domaines et vers quoi ils pointent |
| Coolify | Ce qui tourne sur tes serveurs |

Pour mesurer une machine, clique sur « Mémoire et disque » : la carte donne une commande à coller sur cette machine. Elle existe pour Mac, Linux et Windows, et la même commande, avec `retirer` à la place des trois valeurs, enlève tout.

## Sécurité

- Rien n'est ouvert sur Internet : la carte n'est servie que sur ton réseau Tailscale.
- Infra Room lit, il ne pilote pas : aucun accès à distance à tes machines, aucune commande envoyée.
- Tes clés vont directement dans le coffre chiffré de n8n. Elles ne sont copiées ni dans un workflow, ni dans la base d'Infra Room.
- Les clés demandées sont limitées à la lecture. Une clé qui peut tout faire est refusée quand elle se reconnaît.
- Le programme de mesure est à une version fixe, vérifiée avant d'être installée. Il n'a pas accès à Docker.

## Limites connues

- Tailscale est le seul réseau privé pris en charge pour l'instant.
- La Freebox est la seule box dont le détail est lu.
- L'écran est en français.

## Dans ce dépôt

| Dossier | Contenu |
| --- | --- |
| `installer.sh` | L'installation et la mise à jour |
| `installer-beszel-mesurer.sh`, `.ps1` | Le programme de mesure, pour Mac et Linux, et pour Windows |
| `ecran/` | La carte |
| `sql/` | La base, une migration par changement |
| `workflows/` | Les workflows n8n, fabriqués par `outils/fabriquer-workflows.py` |
| `caddy/`, `spark/` | Les réglages ajoutés à Spark |
| `essais/` | Les essais des mesures, joués sur des machines jetables de GitHub |

## Licence

Infra Room est sous [licence MIT](LICENSE). Elle ne couvre pas les logiciels installés à côté : Beszel, n8n et les autres gardent leur propre licence, et celle de Spark (spark-kit) n'est pas encore définie par ses auteurs.
