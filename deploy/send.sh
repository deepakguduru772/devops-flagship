#!/usr/bin/env bash
# Runs in GitHub Actions. Finds the server, runs on-server.sh there and waits for the result.
# Usage: send.sh IMAGE VERSION
set -euo pipefail

image=$1
version=$2

instance=$(aws ec2 describe-instances \
  --filters "Name=tag:Project,Values=$PROJECT" "Name=instance-state-name,Values=running" \
  --query 'Reservations[].Instances[].InstanceId' --output text)

if [ "$(wc -w <<<"$instance")" -ne 1 ]; then
  echo "Expected exactly one running server, found: ${instance:-none}"
  exit 1
fi

# base64 carries the script across without any quoting problems.
script=$(base64 --wrap=0 "$(dirname "$0")/on-server.sh")
file=/var/tmp/on-server.sh
command="echo $script | base64 --decode > $file && bash $file $image $version $AWS_REGION"

id=$(aws ssm send-command \
  --instance-ids "$instance" \
  --document-name AWS-RunShellScript \
  --comment "Deploy $version" \
  --parameters "{\"commands\":[\"$command\"],\"executionTimeout\":[\"600\"]}" \
  --query Command.CommandId --output text)

result() {
  aws ssm get-command-invocation --command-id "$id" --instance-id "$instance" \
    --query "$1" --output text
}

# Wait up to 11 minutes, slightly longer than the script's own limit.
status=Pending
for _ in $(seq 1 132); do
  sleep "${POLL_SECONDS:-5}"
  status=$(result Status 2>/dev/null || echo Pending)
  case $status in
    Pending | InProgress | Delayed) ;;
    *) break ;;
  esac
done

result StandardOutputContent || true
echo "Deployment status: $status"
if [ "$status" != Success ]; then
  result StandardErrorContent || true
  exit 1
fi
