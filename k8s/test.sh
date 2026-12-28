#!/usr/bin/env bash
# Proves on a running cluster what Kubernetes does for the API. Run up.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."

k() { kubectl --context kind-task-api --namespace task-api "$@"; }
client() { k exec --stdin client -- python - "$@" <k8s/client.py; }
pass() { echo "PASS  $1"; }
fail() {
  echo "FAIL  $1"
  k get pods,hpa,jobs -o wide || true
  k get events --sort-by .lastTimestamp | tail -20 || true
  exit 1
}

image=$(k get deployment task-api -o jsonpath='{.spec.template.spec.containers[0].image}')
work=$(mktemp -d)

# A small container that sends the test requests from inside the cluster.
k delete pod client --ignore-not-found --wait
k apply -f - <<YAML
apiVersion: v1
kind: Pod
metadata: {name: client}
spec:
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 0
  securityContext: {runAsNonRoot: true, runAsUser: 10001, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: client
      image: $image
      command: [sleep, infinity]
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
YAML
k wait --for condition=Ready pod/client --timeout 1m

# 1. Load balancing
copies=$(client hosts)
[ "$copies" -ge 2 ] || fail "only $copies copy answered"
pass "Load balancing: $copies copies shared 40 requests"

# 2. Batch execution, which also shows that the copies share their data
keep=$(client add "Keep me")
finished=$(client add "Finished")
client complete "$finished" >/dev/null
k delete job cleanup-test --ignore-not-found
k create job cleanup-test --from cronjob/cleanup
k wait --for condition=Complete job/cleanup-test --timeout 1m || fail "the cleanup job did not finish"
titles=$(client titles)
case "$titles" in
  *Finished*) fail "the completed task is still there: $titles" ;;
  *"Keep me"*) pass "Batch execution: the job deleted the completed task and kept task $keep" ;;
  *) fail "the open task is gone: $titles" ;;
esac

# 3. Network rules: this client may use the API but not Redis
if k exec client -- python -c 'import socket; socket.create_connection(("redis", 6379), 3)' 2>/dev/null; then
  fail "any container can reach Redis"
fi
pass "Network rules: other containers cannot reach Redis"

# 4. Self-healing: delete a copy while requests keep coming
client watch 30 >"$work/heal" 2>&1 &
watcher=$!
sleep 3
victim=$(k get pods -l app=task-api -o jsonpath='{.items[0].metadata.name}')
k delete pod "$victim" --wait=false
wait "$watcher"
k rollout status deployment/task-api --timeout 1m
grep --quiet '^0 of' "$work/heal" || { cat "$work/heal"; fail "requests failed while a copy was replaced"; }
pass "Self-healing: a deleted copy was replaced, $(tail -1 "$work/heal")"

# 5. Rolling update without downtime
client watch 45 >"$work/update" 2>&1 &
watcher=$!
sleep 3
helm --kube-context kind-task-api upgrade task-api k8s/chart --namespace task-api \
  --reuse-values --set version=v2 --wait --timeout 2m >/dev/null
wait "$watcher"
[ "$(client version)" = v2 ] || fail "the new version is not running"
grep --quiet '^0 of' "$work/update" || { cat "$work/update"; fail "requests failed during the update"; }
pass "Rolling update: version v2 is live, $(tail -1 "$work/update")"

# 6. A broken version must not take the API down, and can be rolled back
if helm --kube-context kind-task-api upgrade task-api k8s/chart --namespace task-api \
  --reuse-values --set image.tag=does-not-exist --set version=v3 --wait --timeout 30s >/dev/null 2>&1; then
  fail "the broken version was accepted"
fi
[ "$(client version)" = v2 ] || fail "the old version stopped working"
helm --kube-context kind-task-api rollback task-api --namespace task-api --wait --timeout 2m
[ "$(client version)" = v2 ] || fail "the rollback did not work"
[ "$(k get deployment task-api -o jsonpath='{.spec.template.spec.containers[0].image}')" = "$image" ] ||
  fail "the rollback did not restore the image"
pass "Rollback: a broken version never went live and was rolled back"

# 7. Storage: replace Redis and check that the tasks are still there
k delete pod redis-0
k rollout status statefulset/redis --timeout 2m
k rollout status deployment/task-api --timeout 1m
for _ in $(seq 1 20); do
  titles=$(client titles 2>/dev/null) && break
  sleep 2
done
case "$titles" in
  *"Keep me"*) pass "Storage: tasks survived a Redis restart" ;;
  *) fail "tasks were lost when Redis restarted" ;;
esac

# 8. Autoscaling: keep the API busy until Kubernetes adds copies
before=$(k get hpa task-api -o jsonpath='{.status.currentReplicas}')
client load 150 >/dev/null 2>&1 &
for _ in $(seq 1 30); do
  after=$(k get hpa task-api -o jsonpath='{.status.desiredReplicas}')
  [ "${after:-0}" -gt "$before" ] && break
  sleep 5
done
[ "${after:-0}" -gt "$before" ] || fail "no copies were added under load"
pass "Autoscaling: went from $before to $after copies under load"

k delete pod client --wait=false
echo "All 8 checks passed"
