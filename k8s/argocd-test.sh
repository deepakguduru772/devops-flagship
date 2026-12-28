#!/usr/bin/env bash
# Proves that Argo CD installs the API from GitHub and undoes changes made by hand.
# Needs a cluster from up.sh, and REVISION set to a commit that is already on GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${REVISION:?Set REVISION to a full commit hash that is on GitHub}"
k() { kubectl --context kind-task-api --namespace task-api "$@"; }
app() { kubectl --context kind-task-api --namespace argocd get application task-api -o "jsonpath=$1"; }
fail() {
  echo "FAIL  $1"
  app '{.status.sync.status}{" "}{.status.health.status}{"\n"}{.status.conditions}{"\n"}{.status.operationState.message}{"\n"}' || true
  app '{range .status.resources[*]}{.kind}{" "}{.name}{" "}{.status}{" "}{.health.status}{"\n"}{end}' || true
  k get pods,hpa -o wide || true
  exit 1
}
# Usage: until_true SECONDS COMMAND...
until_true() {
  local end=$((SECONDS + $1))
  shift
  until "$@"; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 3
  done
}
synced() { [ "$(app '{.status.sync.status} {.status.health.status}')" = "Synced Healthy" ]; }
copies_limit_restored() { [ "$(k get hpa task-api -o jsonpath='{.spec.maxReplicas}')" = 5 ]; }
service_exists() { k get service task-api >/dev/null 2>&1; }

# Give this commit's image to the cluster directly, because only main is published.
image=$(docker image ls task-api --format '{{.Repository}}:{{.Tag}}' | head -1)
[ -n "$image" ] || fail "run up.sh first, there is no image"
docker tag "$image" "task-api:$REVISION"
kind load docker-image "task-api:$REVISION" --name task-api

IMAGE_REPOSITORY=task-api bash k8s/argocd.sh

# 1. Install from GitHub
until_true 240 synced || fail "Argo CD did not install the API"
[ "$(app '{.status.sync.revision}')" = "$REVISION" ] || fail "Argo CD used a different commit"
running=$(k get deployment task-api -o jsonpath='{.spec.template.spec.containers[0].image}')
[ "$running" = "task-api:$REVISION" ] || fail "wrong image: $running"
echo "PASS  Install: Argo CD deployed commit ${REVISION:0:7} from GitHub"

# 2. Undo a setting changed by hand
k patch hpa task-api --type merge --patch '{"spec": {"maxReplicas": 50}}'
until_true 120 copies_limit_restored || fail "the changed setting was not restored"
echo "PASS  Changed by hand: Argo CD restored the limit of 5 copies"

# 3. Bring back something deleted by hand
k delete service task-api
until_true 120 service_exists || fail "the deleted service was not restored"
until_true 120 synced || fail "the application did not become healthy again"
echo "PASS  Deleted by hand: Argo CD recreated the service"

echo "All 3 Argo CD checks passed"
