#!/usr/bin/env bash
set -euo pipefail
awslocal dynamodb create-table \
  --table-name payments-local \
  --attribute-definitions AttributeName=idempotencyKey,AttributeType=S \
  --key-schema AttributeName=idempotencyKey,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST
