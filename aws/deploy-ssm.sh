#!/usr/bin/env bash
# Runs inside CodeBuild. Sends deploy.sh to the EC2 instance through
# Systems Manager Run Command and waits for the result.
#
# Usage: bash aws/deploy-ssm.sh IMAGE_TAG
# Needs: REPO and INSTANCE_ID (CodeBuild environment variables).
#
# This replaces the SSH step of the GitHub Actions version: the build's IAM role
# is allowed to send commands to the instance, so no keys are stored anywhere.

set -euo pipefail

TAG="${1:?Usage: bash aws/deploy-ssm.sh IMAGE_TAG}"
: "${REPO:?Set REPO (your ECR repository URI) on the CodeBuild project}"
: "${INSTANCE_ID:?Set INSTANCE_ID (your EC2 instance ID) on the CodeBuild project}"
REGION="${AWS_DEFAULT_REGION:-${AWS_REGION:?No AWS Region set}}"
REGISTRY="${REPO%%/*}"

# deploy.sh travels inside the command, so the server always runs the version
# from this commit. It is saved on the server for manual rollbacks.
DEPLOY_B64="$(base64 -w0 deploy.sh)"

# The commands that run on the server, as root.
# Run Command does not set HOME, and deploy.sh and docker login need it.
PARAMS="$(jq -n \
  --arg region "$REGION" --arg registry "$REGISTRY" --arg repo "$REPO" \
  --arg tag "$TAG" --arg script "$DEPLOY_B64" '
  {commands: [
    "set -euo pipefail",
    "export HOME=/root",
    "mkdir -p /opt/gpa",
    ("echo " + $script + " | base64 -d > /opt/gpa/deploy.sh"),
    ("aws ecr get-login-password --region " + $region + " | docker login --username AWS --password-stdin " + $registry),
    ("IMAGE=" + $repo + " bash /opt/gpa/deploy.sh " + $tag)
  ]}')"

echo "Sending deploy of $TAG to $INSTANCE_ID"
COMMAND_ID="$(aws ssm send-command \
  --region "$REGION" \
  --instance-ids "$INSTANCE_ID" \
  --document-name AWS-RunShellScript \
  --comment "Deploy gpa-calculator $TAG" \
  --parameters "$PARAMS" \
  --query Command.CommandId --output text)"

# Wait up to about 5 minutes for the server to finish.
STATUS="Pending"
for _ in $(seq 1 60); do
  sleep 5
  STATUS="$(aws ssm get-command-invocation --region "$REGION" \
    --command-id "$COMMAND_ID" --instance-id "$INSTANCE_ID" \
    --query Status --output text 2>/dev/null || echo Pending)"
  case "$STATUS" in
    Pending|InProgress|Delayed) echo "Deploy is $STATUS..." ;;
    *) break ;;
  esac
done

echo "----- Output from the server -----"
aws ssm get-command-invocation --region "$REGION" \
  --command-id "$COMMAND_ID" --instance-id "$INSTANCE_ID" \
  --query '[StandardOutputContent, StandardErrorContent]' --output text || true
echo "----------------------------------"

if [ "$STATUS" != "Success" ]; then
  echo "ERROR: deploy finished with status $STATUS"
  exit 1
fi
echo "Deployed $TAG"
