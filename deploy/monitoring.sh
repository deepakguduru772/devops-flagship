#!/usr/bin/env bash
# Starts Prometheus and Grafana next to the API, then checks that data is flowing.
# Needs the "app" Docker network and the task-api container.
set -euo pipefail

config=$(cd "$(dirname "$0")/monitoring" && pwd)
prometheus=prom/prometheus:v3.17.0@sha256:a6f2ddb4d32d78318cb4b13444db5bc15121785be19b74599ae1067a9a20761c
grafana=grafana/grafana:13.4.1@sha256:5733544633c2af3000acf7cb689848aaa9a87f8562d15e3f27b3f0f1341263a7

# The containers do not run as root, so they need permission to read the files.
chmod -R a+rX "$config"

docker rm --force prometheus grafana >/dev/null 2>&1 || true

# Not published to the internet: only Grafana can reach it. The volume keeps its history.
docker run --detach --name prometheus --restart unless-stopped --network app \
  --volume "$config/prometheus.yml:/etc/prometheus/prometheus.yml:ro" \
  --volume "$config/alerts.yml:/etc/prometheus/alerts.yml:ro" \
  --volume prometheus-data:/prometheus \
  "$prometheus" \
  --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/prometheus \
  --storage.tsdb.retention.time=7d >/dev/null

# Anyone who can reach Grafana can look but not change anything. There is no admin
# account, so there is no password to manage or leak.
docker run --detach --name grafana --restart unless-stopped --network app \
  --publish 3000:3000 \
  --volume "$config/grafana:/etc/grafana/provisioning:ro" \
  --volume "$config/dashboards:/etc/dashboards:ro" \
  --env GF_AUTH_ANONYMOUS_ENABLED=true \
  --env GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer \
  --env GF_AUTH_DISABLE_LOGIN_FORM=true \
  --env GF_SECURITY_DISABLE_INITIAL_ADMIN_CREATION=true \
  --env GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH=/etc/dashboards/task-api.json \
  --env GF_ANALYTICS_REPORTING_ENABLED=false \
  "$grafana" >/dev/null

# Asks Grafana to ask Prometheus whether the API is up, which tests the whole chain.
echo "Waiting for monitoring to show the API as up"
query='http://127.0.0.1:3000/api/datasources/proxy/uid/prometheus/api/v1/query?query=up'
for _ in $(seq 1 60); do
  if curl --fail --silent --max-time 3 "$query" | grep --quiet '"1"\]'; then
    echo "Monitoring is working"
    exit 0
  fi
  sleep 3
done

echo "Monitoring did not start correctly. Last log lines:"
docker logs --tail 15 prometheus 2>&1 || true
docker logs --tail 15 grafana 2>&1 || true
exit 1
