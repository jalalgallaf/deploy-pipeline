# deploy-pipeline

Turns one Ubuntu server into a self-serve deployment platform:

- **Traefik** — reverse proxy, discovers apps via Docker labels, automatic HTTPS (Let's Encrypt)
- **Jenkins** — one generic parameterized pipeline that deploys *any* repo following the contract below
- Deploying an app = "Build with Parameters" → repo, branch, app name, domain → live at `https://<app>.<domain>`

```
                      ┌─────────────────────── Ubuntu server ───────────────────────┐
 *.cvcrafthq.com ───▶ │  Traefik :80/:443 ──┬─▶ jenkins.cvcrafthq.com  (Jenkins)     │
 (wildcard DNS)       │   auto-HTTPS        ├─▶ cv.cvcrafthq.com       (CV frontend) │
                      │                     ├─▶ auth.cv.cvcrafthq.com  (Keycloak)    │
                      │                     └─▶ <next-app>.<any-domain-you-point>    │
                      └──────────────────────────────────────────────────────────────┘
```

## 1. One-time server setup

```bash
# on the server
git clone https://github.com/jalalgallaf/deploy-pipeline.git
cd deploy-pipeline/server
cp .env.example .env        # edit: domain, ACME email, dashboard password
sudo bash bootstrap.sh
```

DNS: create a **wildcard A record** `*.cvcrafthq.com → <server IP>` (plus the bare
`cvcrafthq.com → <server IP>` if you want apps on the root domain). Other domains
work the same way — point them at the server and pass them as the `DOMAIN`
parameter.

Then open `https://jenkins.cvcrafthq.com`, get the initial admin password:

```bash
docker exec platform-jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

finish the setup wizard (suggested plugins are enough), and create the job:

1. **New Item → Pipeline**, name it `deploy-app`
2. Pipeline → *Pipeline script from SCM* → Git → this repo's URL, branch `main`, script path `Jenkinsfile`
3. Run it once so Jenkins picks up the parameters (the first run may fail — that's normal), then use **Build with Parameters**

## 2. Deploying an app

| Parameter | Meaning | Example |
|---|---|---|
| `REPO_URL` | Git repo to deploy | cv-generator-platform |
| `BRANCH` | Branch to deploy | `main` |
| `APP_NAME` | Compose project name + subdomain | `cv` → `cv.cvcrafthq.com` |
| `DOMAIN` | Base domain (any domain pointed at this server) | `cvcrafthq.com` |
| `ROOT_DOMAIN` | Serve at bare `DOMAIN` instead of a subdomain | off |
| `COMPOSE_FILE` | Compose file in the repo | `docker-compose.prod.yml` |
| `ENV_CREDENTIALS_ID` | Jenkins *secret file* credential copied to `.env` | `cv-env` |

Stages: Checkout → Secrets → Validate → Build → Deploy → Verify (curls the
HTTPS URL until healthy). Rollback = re-run with the previous branch/commit.

### Secrets

Per app, create a Jenkins credential of kind **Secret file** (Manage Jenkins →
Credentials) containing the app's production `.env` (DB passwords, admin
passwords...). Its ID goes in `ENV_CREDENTIALS_ID`. Compose reads `.env`
automatically.

For the CV maker, the file follows
`cv-generator-platform/.env.production.example`.

## 3. The repo contract

Any repo is deployable if it ships a `docker-compose.prod.yml` where:

1. Public-facing services join the **external `web` network** (internal
   services like databases stay on a private network).
2. Public-facing services carry Traefik labels using `${APP_DOMAIN}`, which
   the pipeline injects:

```yaml
networks:
  web:
    external: true
  internal:

services:
  myapp:
    build: .
    restart: unless-stopped
    networks: [web, internal]
    labels:
      - traefik.enable=true
      - traefik.http.routers.myapp.rule=Host(`${APP_DOMAIN}`)
      - traefik.http.routers.myapp.entrypoints=websecure
      - traefik.http.routers.myapp.tls.certresolver=le
      - traefik.http.services.myapp.loadbalancer.server.port=8080
      - traefik.docker.network=web
```

3. Secrets come from `.env` (use `${VAR:?set in .env}` so a missing secret
   fails the deploy loudly instead of shipping a default).

That's the whole contract — Jenkins never edits proxy config; Traefik picks
routes up from the labels and issues certificates automatically.

## Repo layout

```
Jenkinsfile                          # the generic deploy pipeline
server/
  bootstrap.sh                       # one-time Ubuntu setup
  docker-compose.platform.yml        # Traefik + Jenkins (permanent stack)
  jenkins/Dockerfile                 # Jenkins LTS + docker CLI/compose
  .env.example                       # platform config template
docs/specs/                          # design doc
```
