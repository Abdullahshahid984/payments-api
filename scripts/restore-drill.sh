#!/usr/bin/env bash
# Point in time restore drill for one environment (default: staging).
# Everything printed here is the evidence: run it as
#   scripts/restore-drill.sh staging https://<alb-dns> 2>&1 | tee docs/restore-drill-log.txt
#
# It creates a "before" payment, notes a restore point, creates an "after" payment,
# restores the table to the restore point, then proves the restored copy has the
# "before" payment, lacks the "after" one, and passes the integrity checks.
# Needs credentials with dynamodb restore rights (an operator, not the CI role).
set -euo pipefail

env="${1:-staging}"
url="${2:?usage: restore-drill.sh <environment> <base-url>}"
region="${AWS_REGION:-us-east-1}"
src="payments-${env}-payments"
restored="${src}-restore-$(date +%Y%m%d%H%M%S)"
curl_opts=(--silent --show-error --max-time 10)
[[ "${SMOKE_INSECURE:-true}" == "true" ]] && curl_opts+=(--insecure)

say() { printf '\n== %s  %s\n' "$(date -u +%H:%M:%SZ)" "$*"; }
pay() { # <idempotency-key> <amountMinor>
  curl "${curl_opts[@]}" -X POST "$url/payments" -H 'content-type: application/json' \
    -H "Idempotency-Key: $1" -d "{\"amountMinor\":$2,\"currency\":\"USD\"}"
}

say "1. PITR must be on for $src"
aws dynamodb describe-continuous-backups --region "$region" --table-name "$src" \
  --query 'ContinuousBackupsDescription.PointInTimeRecoveryDescription' --output json

say "2. create a BEFORE payment"
before_key="drill-before-$(date +%s)"
pay "$before_key" 1111; echo
sleep 20

restore_point=$(date -u +%Y-%m-%dT%H:%M:%SZ)
say "3. restore point chosen: $restore_point"
sleep 20

say "4. create an AFTER payment (must NOT be in the restored table)"
after_key="drill-after-$(date +%s)"
pay "$after_key" 2222; echo

say "5. wait until the restore point is restorable (PITR lags real time by a few minutes)"
point_epoch=$(date -u -d "$restore_point" +%s)
until [[ $(aws dynamodb describe-continuous-backups --region "$region" --table-name "$src" \
  --query 'ContinuousBackupsDescription.PointInTimeRecoveryDescription.LatestRestorableDateTime' --output text \
  | xargs -I{} date -u -d {} +%s) -ge $((point_epoch + 1)) ]]; do
  echo "  not yet restorable, waiting 30s"; sleep 30
done
# Note: this waits for LatestRestorableDateTime to pass the restore point. The AFTER
# payment was written 20s later, so it is correctly excluded.

say "6. restore to $restore_point into NEW table $restored"
aws dynamodb restore-table-to-point-in-time --region "$region" \
  --source-table-name "$src" --target-table-name "$restored" \
  --restore-date-time "$restore_point" \
  --query 'TableDescription.[TableName,TableStatus,RestoreSummary]' --output json

say "7. wait for the restored table to be ACTIVE"
aws dynamodb wait table-exists --region "$region" --table-name "$restored"
aws dynamodb describe-table --region "$region" --table-name "$restored" \
  --query 'Table.[TableName,TableStatus,ItemCount]' --output text

say "8. BEFORE payment is present, AFTER payment is absent"
key_json() { printf '{"idempotencyKey":{"S":"%s"}}' "$1"; }
b=$(aws dynamodb get-item --region "$region" --table-name "$restored" --consistent-read --key "$(key_json "$before_key")" --query 'Item.paymentId.S' --output text)
a=$(aws dynamodb get-item --region "$region" --table-name "$restored" --consistent-read --key "$(key_json "$after_key")" --query 'Item.paymentId.S' --output text)
echo "before payment in restore: $b"
echo "after  payment in restore: $a"
[[ "$b" != "None" ]] || { echo "FAIL: before payment missing"; exit 1; }
[[ "$a" == "None" ]] || { echo "FAIL: after payment leaked into the restore"; exit 1; }

say "9. integrity and source comparison"
(cd "$(dirname "$0")/../app" && node scripts/verify-restore.js --table "$restored" --source "$src" --cutoff "$restore_point")

say "10. clean up the drill table (the real table is untouched)"
aws dynamodb delete-table --region "$region" --table-name "$restored" --query 'TableDescription.TableStatus' --output text
echo "drill complete"
