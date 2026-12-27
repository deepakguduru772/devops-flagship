#!/usr/bin/env bash
# Runs on the EC2 server. Starts the new version, and goes back to the old one if it is unhealthy.
# Usage: on-server.sh IMAGE VERSION REGION
set -euo pipefail

image=$1
version=$2
region=$3
registry=${image%%/*}
name=task-api

# Systems Manager does not set HOME, and Docker needs it to store the registry login.
export HOME=/root

start() {
  docker rm --force "$name" >/dev/null 2>&1 || true
  docker run --detach --name "$name" --restart unless-stopped \
    --network app --publish 80:8000 "$1" >/dev/null
}

healthy() {
  for _ in $(seq 1 15); do
    if curl --fail --silent --max-time 3 http://127.0.0.1/health | grep --quiet --fixed-strings "$1"; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# A new server takes about 4 minutes to install Docker.
echo "Waiting for the server's first-boot setup"
cloud-init status --wait >/dev/null

previous=$(docker inspect --format '{{.Config.Image}}' "$name" 2>/dev/null || true)

# Lets the API, Prometheus and Grafana reach each other by name.
docker network inspect app >/dev/null 2>&1 || docker network create app >/dev/null

# Free disk space. The image in use is kept.
docker image prune --all --force >/dev/null

echo "Downloading version $version"
aws ecr get-login-password --region "$region" |
  docker login --username AWS --password-stdin "$registry" >/dev/null 2>&1
docker pull --quiet "$image" >/dev/null

echo "Starting version $version"
if start "$image" && healthy "$version"; then
  echo "Version $version is healthy"
  bash "$(dirname "$0")/monitoring.sh"
  exit 0
fi

echo "Version $version is not healthy. Its last log lines:"
docker logs --tail 30 "$name" 2>&1 || true

if [ -n "$previous" ]; then
  echo "Going back to $previous"
  if start "$previous" && healthy '"status":"ok"'; then
    echo "The previous version is running again"
  else
    echo "The previous version did not start either"
  fi
fi
exit 1
