# Deploy Pipeline — Design

**Date:** 2026-06-11
**Status:** Approved

## Goal

One Ubuntu server, one Jenkins job: given a repo, branch, app name, and domain,
clone the project, build its images, `docker compose up`, and have the reverse
proxy serve it over HTTPS — no manual proxy or certificate work. First app to
deploy: the CV maker (`cv-generator-platform`).

## Decisions (made with the user)

| Decision | Choice |
|---|---|
| Deploy target | Remote Ubuntu server (single box) |
| Reverse proxy | Traefik v3 (label-based discovery, automatic Let's Encrypt) |
| Jenkins location | Same server, in Docker, behind Traefik at `jenkins.<domain>` |
| CV maker dockerization | Included in this project (Dockerfiles + prod compose in its repo) |
| Trigger | Manual "Build with Parameters" |
| Domain | `cvcrafthq.com`, passed as a job parameter — other domains work by pointing DNS at the server |

## Architecture

Two layers:

1. **Platform (permanent, this repo):** Traefik + Jenkins via
   `server/docker-compose.platform.yml`, bootstrapped once by
   `server/bootstrap.sh` (installs Docker, ufw 22/80/443, creates the external
   `web` Docker network). Traefik terminates TLS for everything; Jenkins mounts
   the Docker socket and ships the docker CLI + compose plugin.

2. **Apps (deployed by Jenkins):** each app is its own compose project. The
   pipeline injects `APP_DOMAIN=<app>.<domain>` (or the bare domain when
   `ROOT_DOMAIN` is set); the app's `docker-compose.prod.yml` uses it in
   Traefik labels. Jenkins never edits proxy config.

### Pipeline stages

Checkout → Secrets (optional Jenkins secret-file credential → `.env`) →
Validate (`compose config -q`, contract check) → Build → Deploy
(`up -d --remove-orphans`, project name = `APP_NAME`) → Verify (curl HTTPS
with a 5-minute retry window covering cert issuance + boot). On failure the
verify stage dumps `compose ps` + recent logs. Post: image prune.

### Repo contract

Deployable repos ship a `docker-compose.prod.yml` where public services join
the external `web` network and carry
`traefik.http.routers.<name>.rule=Host(\`${APP_DOMAIN}\`)` +
`tls.certresolver=le` labels. Secrets come from `.env` with
`${VAR:?}` so missing secrets fail loudly.

## CV maker production setup (changes in cv-generator-platform)

- `backend/Dockerfile` — multi-stage: Maven build → Temurin 17 JRE.
- `frontend/Dockerfile` — Node build (Keycloak authority injected as
  `VITE_KC_AUTHORITY` build arg) → nginx serving `dist/` and proxying `/api/`
  to the backend container, so only one public hostname is needed for the app.
- `docker-compose.prod.yml` —
  - `postgres`: internal network only, named volume, password from `.env`.
  - `keycloak`: production mode (`start --import-realm`),
    `KC_HOSTNAME=https://auth.${APP_DOMAIN}`, proxy headers enabled, public at
    `auth.<app-host>`. Realm JSON gains an env-substituted redirect
    URI/web origin (`${CVGEN_PUBLIC_URL:...}`) so dev still works unchanged.
  - `backend`: internal only; JWT keys fetched internally
    (`jwk-set-uri=http://keycloak:8080/...`) while the issuer claim is
    validated against the public URL — avoids hairpin traffic to the host.
  - `frontend`: public at `${APP_DOMAIN}` via Traefik labels.
- `.env.production.example` documents required secrets
  (`POSTGRES_PASSWORD`, `KEYCLOAK_ADMIN_PASSWORD`).
- `frontend/src/auth/authConfig.ts`: authority becomes
  `import.meta.env.VITE_KC_AUTHORITY` with the localhost fallback.

## Error handling & rollback

Stages fail fast with explicit messages; missing compose file or missing `.env`
secret aborts before anything is touched. Rollback = re-run the job with the
previous branch/commit. Data (Postgres, Keycloak, ACME certs, Jenkins home)
lives in named volumes and survives redeploys.

## Testing

- Local: `docker compose config` on both compose files, shellcheck on
  `bootstrap.sh`, local image builds of the CV backend/frontend.
- Real verification: bootstrap the server, run the job, confirm
  `https://cv.cvcrafthq.com` serves the app end-to-end (login included).

## Out of scope (YAGNI)

Webhook triggers, multi-server deploys, blue/green deployments, container
registries (images build on the server), monitoring stack.
