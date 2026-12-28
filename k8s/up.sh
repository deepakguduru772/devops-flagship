#!/usr/bin/env bash
# Creates a practice cluster on this machine and installs the Task API in it.
# Needs Docker, kind, kubectl and Helm. Delete it again with: kind delete cluster --name task-api
set -euo pipefail
cd "$(dirname "$0")/.."

cluster=task-api
tag=$(git rev-parse --short HEAD)
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"

if ! kind get clusters | grep --quiet --line-regexp "$cluster"; then
  kind create cluster --name "$cluster" --config k8s/kind.yaml --wait 2m
fi
kubectl config use-context "kind-$cluster"

docker build --build-arg "APP_VERSION=$tag" --tag "task-api:$tag" .
kind load docker-image "task-api:$tag" --name "$cluster"

# Measures CPU use for the autoscaler. kind's machines use self-signed certificates,
# so the check is turned off. Do not do that on a real cluster.
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.9.2/components.yaml
if ! kubectl -n kube-system get deployment metrics-server -o yaml | grep --quiet insecure-tls; then
  kubectl -n kube-system patch deployment metrics-server --type json --patch \
    '[{"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--kubelet-insecure-tls"}]'
fi
kubectl -n kube-system rollout status deployment/metrics-server --timeout 3m

kubectl apply -f k8s/namespace.yaml
helm upgrade --install task-api k8s/chart --namespace task-api \
  --set "image.tag=$tag" --wait --timeout 4m

kubectl -n task-api get pods -o wide
echo "Ready. To open the API at http://127.0.0.1:8080/docs, run:"
echo "  kubectl -n task-api port-forward service/task-api 8080:80"
