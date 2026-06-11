#!/usr/bin/env bash
#
# One-time bootstrap for a fresh Ubuntu server.
# Installs Docker, opens the firewall, creates the shared "web" network,
# and starts the platform stack (Traefik + Jenkins).
#
# Usage (as root or a sudo-capable user, from this directory):
#   cp .env.example .env   # then edit .env
#   sudo bash bootstrap.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -f "$SCRIPT_DIR/.env" ]]; then
  echo "ERROR: $SCRIPT_DIR/.env not found. Copy .env.example to .env and fill it in first." >&2
  exit 1
fi

echo "==> Installing Docker (if missing)"
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
else
  echo "    Docker already installed: $(docker --version)"
fi

echo "==> Ensuring 'docker compose' v2 plugin is available"
# A distro Docker (e.g. apt 'docker.io') may lack the compose plugin that
# get.docker.com bundles. Install it so the stack can be brought up below.
if ! docker compose version >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y && apt-get install -y docker-compose-v2
  else
    echo "ERROR: 'docker compose' missing and no apt-get to install it. Install the compose plugin manually." >&2
    exit 1
  fi
else
  echo "    docker compose present: $(docker compose version | head -1)"
fi

echo "==> Configuring firewall (ufw): allow 22, 80, 443"
if command -v ufw >/dev/null 2>&1; then
  ufw allow 22/tcp
  ufw allow 80/tcp
  ufw allow 443/tcp
  ufw --force enable
else
  echo "    ufw not present, skipping (make sure ports 80/443 are reachable)"
fi

echo "==> Creating shared 'web' Docker network (if missing)"
docker network inspect web >/dev/null 2>&1 || docker network create web

echo "==> Starting platform stack (Traefik + Jenkins)"
docker compose -f "$SCRIPT_DIR/docker-compose.platform.yml" --env-file "$SCRIPT_DIR/.env" up -d --build

echo
echo "==> Done. Next steps:"
echo "    1. Point DNS:  *.<your-domain>  A  <this server's IP>"
echo "    2. Open https://jenkins.<your-domain> and finish the Jenkins setup wizard."
echo "       Initial admin password:"
echo "         docker exec platform-jenkins cat /var/jenkins_home/secrets/initialAdminPassword"
echo "    3. Create the 'deploy-app' pipeline job pointing at the Jenkinsfile in this repo."
