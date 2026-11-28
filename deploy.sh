#!/usr/bin/env bash
set -euo pipefail

# Resolve the image tags on the runner and send this commit's Compose file to EC2.
docker compose -f compose.prod.yml config --quiet
compose=$(cat compose.prod.yml)
directory=$(jq -nr --arg dir "${APP_DIR:?}" '$dir | @sh')
command="set -eu
mkdir -p $directory
cd $directory
export DOCKERHUB_USERNAME=$(jq -nr --arg value "$DOCKERHUB_USERNAME" '$value | @sh')
export IMAGE_TAG=$(jq -nr --arg value "$IMAGE_TAG" '$value | @sh')
cat > compose.yml <<'COMPOSE'
$compose
COMPOSE
docker compose -f compose.yml pull
docker compose -f compose.yml up -d --wait --wait-timeout 300"

parameters=$(jq -n --arg cmd "$command" '{commands: [$cmd]}')
id=$(aws ssm send-command --instance-ids "${INSTANCE_ID:?}" \
  --document-name AWS-RunShellScript --parameters "$parameters" \
  --query Command.CommandId --output text)

# Large TensorFlow images can take several minutes to pull.
for attempt in {1..180}; do
  status=$(aws ssm get-command-invocation --command-id "$id" \
    --instance-id "$INSTANCE_ID" --query Status --output text 2>/dev/null || echo Pending)
  case "$status" in
    Pending|InProgress|Delayed) sleep 10 ;;
    *) break ;;
  esac
done
aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCE_ID" \
  --query '{Status:Status,Output:StandardOutputContent,Error:StandardErrorContent}'
test "$status" = Success
