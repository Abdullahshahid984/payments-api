#!/usr/bin/env bash
# Black box check of a deployed environment. Exits non-zero on the first failure.
#
# usage: scripts/smoke-test.sh <base-url>
# Set SMOKE_INSECURE=true when the ALB uses the self-signed demo certificate.
set -euo pipefail

base="${1:?usage: smoke-test.sh <base-url>}"
curl_opts=(--silent --show-error --max-time 10)
[[ "${SMOKE_INSECURE:-false}" == "true" ]] && curl_opts+=(--insecure)

fail() { echo "SMOKE FAIL: $*" >&2; exit 1; }

# 1. health, with retries: the ALB can take a minute to register new targets
ok=false
for i in $(seq 1 12); do
  code=$(curl "${curl_opts[@]}" -o /dev/null -w '%{http_code}' "$base/health" || true)
  if [[ "$code" == "200" ]]; then ok=true; break; fi
  echo "health attempt $i got '$code', retrying..."
  sleep 5
done
$ok || fail "GET /health never returned 200"
echo "ok: /health"

key="smoke-$(date +%s)-$RANDOM"
body='{"amountMinor":1999,"currency":"USD"}'

# 2. create
first=$(curl "${curl_opts[@]}" -w '\n%{http_code}' -X POST "$base/payments" \
  -H 'content-type: application/json' -H "Idempotency-Key: $key" -d "$body")
[[ "$(tail -n1 <<<"$first")" == "201" ]] || fail "create returned: $first"
id1=$(head -n1 <<<"$first" | sed -E 's/.*"id":"([^"]+)".*/\1/')
[[ "$id1" == pay_* ]] || fail "no payment id in: $first"
echo "ok: created $id1"

# 3. replay with the same key and body returns the same payment
second=$(curl "${curl_opts[@]}" -w '\n%{http_code}' -X POST "$base/payments" \
  -H 'content-type: application/json' -H "Idempotency-Key: $key" -d "$body")
id2=$(head -n1 <<<"$second" | sed -E 's/.*"id":"([^"]+)".*/\1/')
[[ "$id1" == "$id2" ]] || fail "replay created a different payment: $id1 vs $id2"
echo "ok: replay returned the same payment"

# 4. same key, different body is refused
code=$(curl "${curl_opts[@]}" -o /dev/null -w '%{http_code}' -X POST "$base/payments" \
  -H 'content-type: application/json' -H "Idempotency-Key: $key" \
  -d '{"amountMinor":2000,"currency":"USD"}')
[[ "$code" == "422" ]] || fail "key reuse with a different body returned $code, expected 422"
echo "ok: key reuse rejected"

# 5. bad input is a 400, not a 500
code=$(curl "${curl_opts[@]}" -o /dev/null -w '%{http_code}' -X POST "$base/payments" \
  -H 'content-type: application/json' -H "Idempotency-Key: $key-bad" \
  -d '{"amountMinor":12.5,"currency":"USD"}')
[[ "$code" == "400" ]] || fail "fractional amount returned $code, expected 400"
echo "ok: validation"

echo "smoke test passed"
