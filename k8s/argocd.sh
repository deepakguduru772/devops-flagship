#!/usr/bin/env bash
# Installs Argo CD in the practice cluster and lets it manage the Task API. Run up.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."

context=kind-task-api
k() { kubectl --context "$context" "$@"; }

k create namespace argocd --dry-run=client -o yaml | k apply -f -
# Server-side, because one of Argo CD's definitions is too large for a normal apply.
k apply --namespace argocd --server-side --force-conflicts --filename \
  https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml >/dev/null
k --namespace argocd rollout status deployment/argocd-repo-server --timeout 4m
k --namespace argocd rollout status deployment/argocd-server --timeout 4m
k --namespace argocd rollout status statefulset/argocd-application-controller --timeout 4m

# Only one tool should manage the API. Removing the Helm release keeps the Redis disk.
if helm --kube-context "$context" status task-api --namespace task-api >/dev/null 2>&1; then
  helm --kube-context "$context" uninstall task-api --namespace task-api --wait
fi

# The test changes these two, to use its own commit and image instead of main.
sed -e "s|targetRevision: main|targetRevision: ${REVISION:-main}|" \
  -e "s|value: ghcr.io/.*|value: ${IMAGE_REPOSITORY:-ghcr.io/deepakguduru772/devops-flagship}|" \
  k8s/argocd.yaml | k apply -f -

echo "Argo CD is installed. To open it at https://127.0.0.1:8081, run:"
echo "  kubectl -n argocd port-forward service/argocd-server 8081:443"
