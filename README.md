# Coloc

Application web pour organiser une colocation : agenda commun, menus de la semaine, liste de courses partagée et idées d'activités. Les colocataires se connectent avec leur prénom et un PIN.

## Fonctionnalités

- **Agenda** : calendrier mensuel, évènements (soirée, dîner, invité, absence) avec réponse « Je viens / Non ».
- **Menus** : qui cuisine chaque soir de la semaine, et qui mange.
- **Courses** : liste partagée par rayon, avec cases à cocher.
- **Idées** : propositions d'activités avec votes.
- **Assistant** (facultatif) : page `/assistant`, un chat simple branché sur une API compatible OpenAI. La conversation n'est pas enregistrée.
- **Comptes** : PIN temporaire à changer à la première connexion, blocage après 5 échecs.

## Stack

FastAPI, Jinja2, HTMX, SQLite (SQLModel), pytest, Docker.

## Lancer en local

```bash
python -m venv .venv
.venv/Scripts/python -m pip install -r requirements-dev.txt   # Linux/macOS : .venv/bin/python
.venv/Scripts/python -m pytest
```

Créer les colocataires (un PIN temporaire est généré et affiché, ou `--pin 1234`) :

```bash
.venv/Scripts/python -m app.seed add Alex
.venv/Scripts/python -m app.seed list
.venv/Scripts/python -m app.seed reset Alex     # nouveau PIN temporaire
```

Démarrer l'application :

```bash
.venv/Scripts/python -m uvicorn app.main:get_app --factory --reload --port 8321
```

La base locale est `data/coloc.db`. La maquette statique de référence est dans `mockup/`.

## Configuration

Variables d'environnement (voir `.env.example`) :

| Variable | Rôle | Défaut |
| --- | --- | --- |
| `COLOC_SECRET_KEY` | clé de signature des sessions (obligatoire en production) | valeur de dev |
| `COLOC_COOKIE_SECURE` | `true` quand le site est servi en HTTPS | `false` |
| `COLOC_PORT` | port publié sur `127.0.0.1` par docker compose | `8321` |
| `COLOC_DATABASE_URL` | URL de la base | `sqlite:///./data/coloc.db` |
| `COLOC_TIMEZONE` | fuseau horaire | `Europe/Paris` |
| `COLOC_LLM_BASE_URL` | URL de l'API de l'assistant (compatible OpenAI, se termine par `/v1`) ; vide = assistant désactivé | vide |
| `COLOC_LLM_API_KEY` | clé de cette API | vide |
| `COLOC_LLM_MODEL` | modèle demandé | `coloc-chat` |
| `COLOC_LLM_USERS` | prénoms autorisés, séparés par des virgules ; vide = tous les utilisateurs connectés | vide |

## Déploiement avec Docker

Le projet compose `coloc` est autonome : conteneur `coloc-app`, réseau `coloc_net`, mémoire et CPU limités, logs bornés. La base SQLite est dans `./data/coloc.db` : pour la sauvegarder, il suffit de copier ce fichier. Le port n'est publié que sur `127.0.0.1`, à placer derrière un reverse proxy HTTPS.

```bash
cp .env.example .env        # puis renseigner COLOC_SECRET_KEY
./scripts/up.sh
./scripts/seed.sh add Alex
```

| Script | Action |
| --- | --- |
| `scripts/up.sh` | construit et démarre |
| `scripts/down.sh` | arrête et supprime le conteneur (la base est conservée) |
| `scripts/restart.sh` | redémarre l'application |
| `scripts/logs.sh` | suit les logs |
| `scripts/status.sh` | état et santé |
| `scripts/update.sh` | `git pull`, rebuild et relance |
| `scripts/seed.sh` | gère les colocataires dans le conteneur (`add`, `reset`, `list`) |
| `scripts/deploy.sh` | déploie l'image publiée par la CI (voir ci-dessous) |
| `scripts/install-cron.sh` | installe la tâche cron de déploiement (`--remove` pour l'enlever) |

## CI/CD

**CI** (`.github/workflows/ci.yml`, sur chaque PR et chaque push sur `main`) :

1. lint (`ruff check app tests`) et tests (`pytest`) en Python 3.12 ;
2. construction de l'image Docker et test de fumée (conteneur non-root en lecture seule, `/healthz` et `/login` doivent répondre) ;
3. sur `main` uniquement : publication de l'image sur `ghcr.io/bigflav21/coloc` avec les tags `main` et `sha-<commit>`.

**CD** : le serveur n'est pas joignable depuis GitHub, c'est donc lui qui va chercher les nouvelles versions. Une tâche cron de l'utilisateur (sans sudo) lance `scripts/deploy.sh` chaque minute, et le script vérifie l'image toutes les 30 s (`COLOC_POLL_INTERVAL`), car cron ne descend pas sous la minute. Une vérification sans changement ne fait qu'interroger le registre et n'écrit rien dans le journal. Quand l'image `main` a changé, le script :

1. avance le dépôt (`git merge --ff-only`) jusqu'au commit de l'image, pour que `docker-compose.yml` et les scripts correspondent ;
2. sauvegarde la base dans `data/backups/` (les 14 dernières sont gardées) ;
3. relance le conteneur sur la nouvelle image et attend qu'il soit `healthy` (quelques secondes grâce au `--start-interval=2s` du `HEALTHCHECK`) ;
4. sinon, revient à l'image précédente et ne retente plus cette image-là.

Délai entre le merge et la production : environ 1 min 15 s de CI, puis au plus 30 s d'attente et quelques secondes de bascule, soit moins de 2 minutes. Une erreur de registre (réseau, paquet privé) n'est journalisée qu'une fois, puis à son rétablissement. Si git ne peut pas avancer (modifications locales sur le serveur), l'image est ignorée jusqu'à `./scripts/deploy.sh --force`.

Mise en place, une seule fois sur le serveur :

```bash
cd ~/coloc
git checkout main && git pull --ff-only
./scripts/deploy.sh --force      # premier déploiement, à suivre en direct
./scripts/install-cron.sh
tail -f logs/deploy.log
```

Le paquet GHCR doit être **public** (GitHub → Packages → coloc → Package settings → Change visibility), sinon le serveur ne peut pas récupérer l'image sans `docker login ghcr.io`. L'image ne contient aucun secret : `.env` et `data/` restent sur le serveur.

Déployer à la main reste possible avec `scripts/update.sh` (rebuild local), mais le prochain passage du cron remettra l'image de la CI si elle est différente. Pour suspendre les déploiements automatiques : `./scripts/install-cron.sh --remove`.

Le reverse proxy doit transmettre l'en-tête `Host` d'origine, sinon la vérification d'origine refuse les écritures.

Caddy :

```
coloc.exemple.fr {
    reverse_proxy 127.0.0.1:8321
}
```

nginx :

```
location / {
    proxy_pass http://127.0.0.1:8321;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
}
```

## Sécurité

PIN hashés (scrypt), blocage de 15 minutes après 5 échecs par prénom, cookie de session signé (HttpOnly, SameSite=Lax, Secure en HTTPS), rejet des requêtes d'écriture venant d'une autre origine, conteneur non-root en lecture seule sans capabilities.
