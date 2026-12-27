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

# Packs the scripts and monitoring settings into one command. base64 avoids quoting problems.
files=$(tar --create --gzip --directory "$(dirname "$0")" on-server.sh monitoring.sh monitoring |
  base64 --wrap=0)
dir=/opt/deploy
command="mkdir -p $dir && echo $files | base64 --decode | tar --extract --gzip --directory $dir"
command="$command && bash $dir/on-server.sh $image $version $AWS_REGION"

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
