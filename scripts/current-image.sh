#!/usr/bin/env bash
# Print the image the environment is running right now, so a PR plan only shows
# real infrastructure changes and not "image changed". For an environment that
# does not exist yet, print a placeholder digest (a plan never pulls the image).
#
# usage: scripts/current-image.sh <environment> <ecr-repository-url>
set -euo pipefail
env="$1"
repo_url="$2"
region="${AWS_REGION:-us-east-1}"

td=$(aws ecs describe-services --region "$region" \
  --cluster "payments-${env}" --services app \
  --query 'services[?status==`ACTIVE`].taskDefinition | [0]' --output text 2>/dev/null || true)

if [[ -n "$td" && "$td" != "None" ]]; then
  aws ecs describe-task-definition --region "$region" --task-definition "$td" \
    --query 'taskDefinition.containerDefinitions[0].image' --output text
else
  echo "${repo_url}@sha256:$(printf '0%.0s' {1..64})"
fi
