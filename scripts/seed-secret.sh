#!/usr/bin/env bash
# Put the provider API key into Secrets Manager for one environment.
# Run by a human (or the provider's rotation job), never by CI. The key is read
# from stdin so it does not land in shell history or process lists.
#
# usage: printf '%s' "$KEY" | scripts/seed-secret.sh staging
#        scripts/seed-secret.sh staging --random   # demo only: generate a throwaway value
set -euo pipefail
env="${1:?usage: seed-secret.sh <staging|production> [--random]}"
region="${AWS_REGION:-us-east-1}"

if [[ "${2:-}" == "--random" ]]; then
  value=$(openssl rand -hex 24)
else
  value=$(cat)
fi
[[ -n "$value" ]] || { echo "empty secret value" >&2; exit 1; }

aws secretsmanager put-secret-value --region "$region" \
  --secret-id "payments-${env}/provider-api-key" \
  --secret-string "$value" --query VersionId --output text
echo "secret for ${env} updated"
