# Handoff: finish the server setup and deploy the CV maker

> Context document for Claude Code running ON the Ubuntu server.
> Written 2026-06-11 after the build/design phase was completed on the
> developer's Mac. Read this fully, then execute "What remains" below.

## What this is

This repo turns this Ubuntu server into a deployment platform:

- **Traefik v3** — reverse proxy on :80/:443, automatic Let's Encrypt HTTPS,
  discovers apps via Docker labels on containers attached to the external
  `web` network.
- **Jenkins** (in Docker, with docker CLI + compose plugin baked in) — runs
  the generic parameterized deploy job defined in `Jenkinsfile` at the repo
  root.
- Deploying an app = Jenkins job with parameters (repo, branch, app name,
  domain) → clone → `docker compose build` → `up -d` → verify HTTPS.

Domain: **cvcrafthq.com**. DNS should be a wildcard A record
`*.cvcrafthq.com` → this server's IP (plus bare domain if wanted).

First app to deploy: **https://github.com/jalalgallaf/cv-generator-platform**
(Spring Boot + React CV builder, "CV maker"). Its `docker-compose.prod.yml`,
Dockerfiles, and Traefik labels are already written and the images build
successfully (verified on the Mac). It needs a `.env` with secrets — see
`.env.production.example` in that repo.

## State when this document was written

- [x] deploy-pipeline repo complete (bootstrap, platform compose, Jenkinsfile)
- [x] CV maker dockerized and pushed to its repo (`main`)
- [x] Repo cloned on the server (`~/deploy-pipeline`)
- [ ] `server/.env` filled in (user may have partially done this)
- [ ] `bootstrap.sh` run (Docker install, ufw, `web` network, Traefik+Jenkins up)
- [ ] Jenkins wizard + `cv-env` credential + `deploy-app` job
- [ ] First deploy of the CV maker

**Known wrinkle:** the user manually installed a Jenkins on this server
(reachable on `http://<ip>:<port>`, likely 8080) BEFORE running bootstrap.
Decision made with the user: remove it and use the containerized platform
Jenkins instead. If `systemctl status jenkins` shows a unit, do:
`systemctl stop jenkins && systemctl disable jenkins && apt remove --purge -y jenkins`.
If it was a docker container, `docker rm -f` it. Also verify nothing is
listening on :80/:443 (`ss -tlnp | grep -E ':80 |:443 '`) before starting
Traefik.

## What remains (do in order)

1. **Check DNS**: `dig +short jenkins.cvcrafthq.com` must return this
   server's public IP (`curl -s ifconfig.me`). If not, stop and tell the
   user to fix DNS at the registrar (wildcard A record).
2. **Remove the manually-installed Jenkins** (see wrinkle above).
3. **server/.env**: copy from `.env.example` if missing. Needs:
   - `PLATFORM_DOMAIN=cvcrafthq.com`
   - `ACME_EMAIL=jalal2008z@gmail.com`
   - `TRAEFIK_DASHBOARD_AUTH` — generate:
     `printf 'admin:%s\n' "$(openssl passwd -apr1 '<password>' | sed -e 's/\$/\$\$/g')"`
     (ask the user for the password to use, or generate one and TELL them).
4. **Run `sudo bash server/bootstrap.sh`**. Verify `platform-traefik` and
   `platform-jenkins` are running and `https://jenkins.cvcrafthq.com` serves
   the Jenkins unlock page with a valid certificate.
5. **Tell the user** the initial admin password
   (`docker exec platform-jenkins cat /var/jenkins_home/secrets/initialAdminPassword`)
   and have them finish the wizard in the browser (suggested plugins) —
   that part is interactive and theirs to do.
6. **Secrets**: have the user add a Jenkins credential, kind *Secret file*,
   ID exactly `cv-env`, containing a filled-in copy of
   `cv-generator-platform/.env.production.example` (strong
   `POSTGRES_PASSWORD` and `KEYCLOAK_ADMIN_PASSWORD`). They can create the
   file with you and upload it via the UI.
7. **Job**: user creates Pipeline job `deploy-app`, *Pipeline script from
   SCM*, Git `https://github.com/jalalgallaf/deploy-pipeline.git`, branch
   `*/main`, script path `Jenkinsfile`. First "Build Now" only registers the
   parameters; then **Build with Parameters** with defaults deploys the CV
   maker.
8. **Verify**: build goes green; `https://cv.cvcrafthq.com` loads the app;
   `https://auth.cv.cvcrafthq.com` serves Keycloak; login flow works
   end-to-end. If the Verify stage fails it prints `compose ps` + logs in
   the build output — debug from there.

## Architecture notes you may need while debugging

- Apps are separate compose projects; only Traefik-labeled services join the
  external `web` network. Databases stay on per-app internal networks.
- The pipeline injects `APP_DOMAIN` (e.g. `cv.cvcrafthq.com`) into the app's
  compose file; CV maker exposes frontend at `${APP_DOMAIN}` and Keycloak at
  `auth.${APP_DOMAIN}`.
- CV frontend nginx proxies `/api/` to the backend container (same origin,
  no CORS in prod).
- CV backend validates JWTs with public issuer URI
  `https://auth.<APP_DOMAIN>/realms/cvgen` but fetches keys via internal
  `http://keycloak:8080/...` (no hairpin dependency).
- Keycloak runs `start --import-realm` with
  `KC_HOSTNAME=https://auth.${APP_DOMAIN}`; the realm JSON contains
  `${CVGEN_PUBLIC_URL:...}` placeholders substituted from env at import.
  Note: the realm imports ONCE into the `cvgen-kcdata` volume; if redirect
  URIs are wrong later, fix in the Keycloak admin console or drop the volume.
- Let's Encrypt issuance needs port 80 reachable (HTTP-01). First cert can
  take ~30-60s; the Verify stage retries for 5 minutes.
- Frontend Dockerfile intentionally uses `npm install` not `npm ci`
  (lockfile generated on macOS omits Linux-only optional deps).
