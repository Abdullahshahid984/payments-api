# Part 5: operations

## Incident: 10% 5xx right after a 9 PM deploy, provider webhooks timing out

The facts I start from: it began right after a deploy, it is partial (about 10%, not 100%), and there are timeouts as well as errors. "Right after a deploy" is the strongest clue, so the working theory is "the new version is bad" until something disproves it. A partial failure during a rolling deploy often means some tasks run the new code and some the old, so one in ten requests lands on a bad task, or the new tasks are slow and the ALB is timing out on them.

The rule for a payments system: stop the bleeding first, investigate second. Customers are being charged or not charged incorrectly right now, and every minute of debugging on a live system costs money and trust.

### First 15 minutes

**Minutes 0 to 2. Acknowledge and organise.** Acknowledge the page so nobody else duplicates the work. Open an incident channel, say who is incident commander (me, until someone more senior joins) and who is communicating with the business and the payment provider. Write down the time the problem started. Note the deploy: the commit SHA and the time from the `deploy` workflow run.

**Minutes 2 to 5. Scope it, in this order.**

1. Which alarm fired? `payments-production-5xx`, `unhealthy-hosts` or `dynamodb-throttles` tell me where to look first.
2. ALB metrics: `HTTPCode_Target_5XX_Count` (our code is failing) versus `HTTPCode_ELB_5XX_Count` (502/503/504, ALB cannot reach healthy targets). Target errors point at the app, ELB errors point at tasks being unhealthy, overloaded or draining.
3. ECS service events and tasks: `aws ecs describe-services --cluster payments-production --services app --query 'services[0].events[:10]'`. I am looking for tasks being stopped and restarted, failing health checks, "unable to place a task", or a deployment stuck mid way. `aws ecs list-tasks --desired-status STOPPED` plus `describe-tasks` gives stop reasons (OOMKilled, essential container exited).
4. Logs. CloudWatch Logs Insights on `/ecs/payments-production`: `fields @timestamp, msg, status, path | filter level = "error" or status >= 500 | stats count() by msg, path, bin(1m)`. Which endpoint, which error, did it start at the first new task.
5. DynamoDB: throttles, latency, any access denied. A new IAM mistake shows as `AccessDeniedException` in the logs.
6. What differs: image digest now versus before (`describe-task-definition` for the last two revisions), and the diff of the commit.

**Minutes 5 to 8. Decide. If it lines up with the deploy and the cause is not obvious in a couple of minutes, roll back. Do not debug forward on production.** The ECS circuit breaker may already be rolling back; if it is, I let it finish and watch.

**Minutes 8 to 15. Roll back and confirm.** Then verify (details below), keep the channel updated every 10 to 15 minutes even if nothing changed, and tell the provider's support contact we had an incident and that failed webhooks will be redelivered.

### Rollback

Preferred path, which keeps Terraform state and the audit trail honest: run the `rollback` workflow (Actions, rollback, Run workflow) with environment `production` and the full SHA of the last good build. It looks up that image's digest in ECR, then runs the normal deploy job (same apply, same smoke test). A reviewer approves it on the production environment, so the on-call needs a second person ready to click approve. The previous image is still in ECR because tags are immutable and the lifecycle policy keeps 30 images.

Fastest path when the pipeline itself is the problem (break glass, needs an operator with the right role, and gets recorded in CloudTrail):

```
aws ecs update-service --cluster payments-production --service app \
  --task-definition payments-production:<previous-revision> --force-new-deployment
aws ecs wait services-stable --cluster payments-production --services app
```

After a break glass rollback, Terraform state is out of sync with reality (the image differs), so the very next step is to run the rollback workflow or a normal deploy with the same digest to reconcile it, and say so in the incident channel.

Why rollback is safe here: the DynamoDB table is schemaless and the app only adds items, so an older version can read what a newer one wrote. That stops being true the day a deploy changes the item format, which is why item format changes must be additive and shipped a release ahead (expand, then contract).

### Verifying recovery and cleaning up

Error rate back to baseline for 10 minutes, unhealthy hosts at 0, p99 latency normal, a smoke test against production (`scripts/smoke-test.sh`). Then the money side: payments created during the bad window need checking. Clients retry with the same Idempotency-Key, so retries return the original payment rather than creating a duplicate, which is exactly why that design exists. I would still reconcile: list payments in the window from the table and compare with the provider's records, and ask the provider to redeliver any webhooks that timed out. Webhook handlers must be idempotent for that to be safe.

### What I would change so it cannot happen again

1. **Make the deploy itself watch for this.** Tie the 5xx and unhealthy host alarms to the ECS deployment (deployment alarms with automatic rollback), so a bad version rolls back by itself in a minute or two instead of waiting for a human. The circuit breaker is already on, but it only catches tasks that fail to start or fail health checks, not tasks that start fine and then return 500 on real traffic.
2. **Canary instead of all at once.** Move to blue/green or canary (CodeDeploy for ECS: 10% for 5 minutes, then the rest) so a bad release only ever sees a small slice of traffic.
3. **A readiness check that reflects reality.** `/health` is liveness only on purpose. Add a separate readiness check or a synthetic transaction (the smoke test already does create, replay, conflict) that also runs continuously against production, so we catch it before the provider does.
4. **Bake time and a deploy window.** Hold the production deploy for 10 to 15 minutes after staging and watch the alarms. No unattended production deploys late in the evening or before a weekend, unless it is a fix.
5. **Take timeouts out of the provider's path.** If the provider's webhook has to wait for our database write, any slowness becomes a timeout. Accept the webhook, store it in SQS, return 200, and process asynchronously. Then a bad deploy delays processing instead of losing events.
6. **Load test staging before production** with traffic shaped like the provider's, so slow paths show up there.
7. **Blameless post-incident review** within a few days: timeline, the first signal, time to detect and time to roll back, and one concrete fix per contributing factor.

## Restore drill: staging payments table to a point in time

The drill is scripted so it can be repeated: `scripts/restore-drill.sh`. It needs an operator's AWS credentials (the CI roles deliberately cannot restore tables or read payment data).

```
scripts/restore-drill.sh staging https://<staging-alb-dns> 2>&1 | tee docs/restore-drill-log.txt
```

What it does, with the underlying commands:

```
# 1. confirm PITR is on and see the earliest and latest restorable times
aws dynamodb describe-continuous-backups --table-name payments-staging-payments

# 2. write a BEFORE payment, pick the restore point, write an AFTER payment
#    (so we can prove the restore is really "as of" the chosen time)

# 3. restore into a NEW table, never over the live one
aws dynamodb restore-table-to-point-in-time \
  --source-table-name payments-staging-payments \
  --target-table-name payments-staging-payments-restore-20261203201500 \
  --restore-date-time 2026-12-03T20:10:00Z

# 4. wait for it
aws dynamodb wait table-exists --table-name payments-staging-payments-restore-20261203201500

# 5. verify (see below), then delete the drill table
node app/scripts/verify-restore.js --table <restored> --source payments-staging-payments --cutoff 2026-12-03T20:10:00Z
```

The restore always creates a new table. That is a feature: the live table is never touched, so a wrong restore point costs nothing and you can restore several points and compare.

The log of the real run is in `docs/restore-drill-log.txt`, with a screenshot of steps 6 to 10 in `docs/screenshots/10-restore-drill-steps-6-to-10.png`. Summary: PITR was enabled with a 35 day window, a payment written before the chosen second was present in the restored table, a payment written 30 seconds later was absent, all items passed the integrity checks, and the restored table matched the source as of the restore point. The whole drill took about 10 minutes, most of it waiting for DynamoDB to make the restore point available and for the new table to become active.

### How I check the restored data before using it

Nothing points at the restored table until it has passed all of these.

1. **Right moment.** The BEFORE canary payment is there and the AFTER one is not. This proves the restore point is what I think it is.
2. **Counts and completeness.** Item count of the restored table (a real `Scan` with `Select=COUNT`, not the `ItemCount` in `describe-table`, which is updated only about every 6 hours) matches the source table counted only up to the restore time.
3. **Item level comparison.** `verify-restore.js` compares every restored item with the source as of the cutoff. Nothing missing, nothing changed, nothing created after the cutoff.
4. **Integrity.** Each item has the expected schema, a positive whole number `amountMinor`, a valid currency, and a `requestHash` that really is the hash of its amount and currency. That last one catches silent corruption, and also the case where the thing I am restoring from was already corrupted before the restore point.
5. **Business reconciliation.** Totals of `amountMinor` per currency per day compared with the payment provider's settlement report or the ledger, for the affected period. This is the check that matters most in real life, because both tables can agree with each other and both be wrong.
6. **Reads against it.** Point a throwaway copy of the app (staging, one task) at the restored table name and run the smoke test.

### Using the restored data

A restore does not bring back everything. The new table has no PITR, no deletion protection, no alarms, no autoscaling and no tags, and the IAM policies are not copied, so the table as restored is not production ready. Two ways to finish:

- Partial damage (the usual case: a bad write, a bad deploy). Keep the live table and copy only the missing or corrected items from the restored table into it with conditional puts (`attribute_not_exists(idempotencyKey)`) so nothing already correct gets overwritten. Terraform is untouched.
- Whole table lost. Enable PITR and deletion protection on the restored table, then bring it under Terraform with `terraform import` (after removing the dead table from state) and point the service at it. This needs a change window and its own plan review.
