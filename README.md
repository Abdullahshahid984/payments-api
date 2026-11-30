# payments-api

A small payments API on AWS (ECS Fargate, DynamoDB), built with Terraform and released with GitHub Actions to two environments, staging and production.

- `POST /payments` takes `{ amountMinor, currency }` and an `Idempotency-Key` header. The same key with the same body returns the first answer. The same key with a different body is a 422.
- `GET /health` for the load balancer.
- Part 4 (the broken snippet) is in [docs/part4-findings.md](docs/part4-findings.md).
- Part 5 (incident write-up and restore drill) is in [docs/operations.md](docs/operations.md).

## Architecture

```mermaid
flowchart LR
  user([Client / payment provider]) -->|HTTPS 443| alb

  subgraph vpc[VPC, one per environment]
    subgraph pub[Public subnets, 2 AZs]
      alb[Application Load Balancer<br/>TLS 1.2+, 80 redirects to 443]
      nat[NAT gateway]
    end
    subgraph priv[Private subnets, 2 AZs]
      task1[ECS Fargate task]
      task2[ECS Fargate task]
    end
    alb -->|app port, SG to SG only| task1
    alb --> task2
    task1 -.-> nat
    task2 -.-> nat
    task1 -->|gateway endpoint| ddb[(DynamoDB<br/>PITR + deletion protection)]
  end

  sm[Secrets Manager] -. injected at task start .-> task1
  ecr[ECR, immutable tags] -. image by digest .-> task1
  alb -. metrics .-> cw[CloudWatch alarms]
  ddb -. metrics .-> cw
  cw --> sns[SNS topic]

  gh[GitHub Actions] -->|OIDC, no keys| roles[IAM roles: plan, ecr-push, deploy-staging, deploy-production]
  roles --> ecr
  roles --> vpc
```

The same Terraform runs for both environments. Production differs only by its tfvars: a NAT gateway per AZ and two tasks instead of one.

## Repository layout

```
app/                     Node.js API, tests, Dockerfile (non-root)
terraform/
  bootstrap/             applied once by a human: state bucket, ECR repo, OIDC provider, pipeline roles
  modules/               network, database, service (ALB, ECS, IAM, secret, cert), alarms, github_oidc
  stack/                 the ONE root module both environments use
    env/*.tfvars         the only per-environment differences
    env/*.backend.hcl    per-environment state key
.github/workflows/       pr.yml, deploy.yml, rollback.yml, _deploy.yml (reusable)
scripts/                 smoke test, restore drill, secret seeding, current-image helper
docs/                    part 4 and part 5 answers
```

## How to run

### Locally (free, no AWS account)

```
cd app && npm ci && npm run lint && npm test      # 9 tests, no network needed
docker compose up --build                          # API + LocalStack DynamoDB
curl -s localhost:3000/health
curl -s -XPOST localhost:3000/payments -H 'content-type: application/json' \
  -H 'Idempotency-Key: demo-1' -d '{"amountMinor":1250,"currency":"USD"}'
scripts/smoke-test.sh http://localhost:3000
```

### Terraform checks (free, no AWS account)

```
cd terraform/stack && terraform init -backend=false && terraform validate
terraform fmt -check -recursive ..
```

### On a real AWS account

Heads up: ALB, NAT gateways and Fargate are not in the free tier. An environment costs roughly 10 cents an hour while it is up (see cost below), so stand it up, take the screenshots and run the drill, then tear it down. A few hours of one environment is well under a dollar or two.

1. **Bootstrap, once, as an admin.** Creates the state bucket, ECR repo, GitHub OIDC provider and the four pipeline roles.
   ```
   cd terraform/bootstrap
   terraform init && terraform apply -var github_repository=<owner>/<repo>
   ```
2. **GitHub settings.** Repository variables (not secrets, nothing here is secret): `AWS_ACCOUNT_ID`, `TF_STATE_BUCKET` (from the bootstrap output) and `SMOKE_INSECURE=true` (only while using the self-signed demo certificate). Create two environments: `staging`, and `production` with required reviewers. Protect `main` and require the PR checks.
3. **Create each environment once from a laptop**, with zero tasks, because the secret has no value yet and a task cannot start without it:
   ```
   cd terraform/stack
   terraform init -backend-config=env/staging.backend.hcl -backend-config="bucket=<state bucket>"
   terraform apply -var-file=env/staging.tfvars -var desired_count=0 \
     -var "image_uri=<account>.dkr.ecr.us-east-1.amazonaws.com/payments-api@sha256:$(printf '0%.0s' {1..64})"
   openssl rand -hex 24 | ../../scripts/seed-secret.sh staging     # in real life, the provider's key
   ```
   Repeat with `production`.
4. **Ship.** Merge any PR to `main`. The pipeline builds, scans, pushes by SHA, deploys to staging, smoke tests, then waits for approval before production.
5. **Restore drill:** `scripts/restore-drill.sh staging https://<alb-dns> 2>&1 | tee docs/restore-drill-log.txt`

### Tear down

Deletion protection is on, on purpose, so destroy is a two step thing:
```
cd terraform/stack
terraform apply -var-file=env/staging.tfvars -var deletion_protection=false \
  -var secret_recovery_window_days=0 -var "image_uri=<same digest>"
terraform destroy -var-file=env/staging.tfvars -var deletion_protection=false -var "image_uri=<same digest>"
# then the same for production, then:
cd ../bootstrap && terraform apply -var allow_teardown=true -var github_repository=<owner>/<repo> \
  && terraform destroy -var allow_teardown=true -var github_repository=<owner>/<repo>
```

## Certificate (HTTPS)

I cannot create a real certificate without a domain I own. The service module handles both cases:

- With a domain: set `domain_name` and `route53_zone_id` in the tfvars. Terraform requests an ACM certificate, validates it through DNS, and creates the alias record to the ALB. This is what production would use.
- Without one (what the tfvars in this repo do): Terraform generates a self-signed certificate and imports it into ACM, so the listener is still HTTPS with a modern TLS policy, port 80 still redirects, and the whole path can be tested. Clients have to skip verification (`curl -k`, which is why the smoke test has `SMOKE_INSECURE`). The private key of that demo certificate ends up in Terraform state, which is acceptable for a throwaway demo and not for anything real.

## Main decisions

**One root module, two states.** `terraform/stack` is applied twice with different `-var-file` and `-backend-config`. There are no copied environment folders to drift apart. Each environment has its own state file in the same encrypted, versioned S3 bucket, with S3 native locking (`use_lockfile`, Terraform 1.10+), which removes the DynamoDB lock table. Per-environment IAM roles can only touch their own state key.

**Build once, promote the digest.** The image is built once on `main`, scanned, pushed with the commit SHA as the tag, and then both environments are deployed using `repo@sha256:...`. ECR tags are immutable. Production refuses to deploy unless staging is already running that exact digest. The Terraform variable rejects anything that is not a digest.

**Idempotency lives in the database, not in the app.** The table key is the Idempotency-Key. Creation is a single conditional `PutItem` (`attribute_not_exists`), so two concurrent requests with the same key cannot both succeed, even across several tasks. The loser reads the winner's item and either replays it (same body hash) or gets a 422 (different body). There is a test with ten concurrent requests. Amounts are validated as positive whole numbers, so `12.5` and `"1200"` are rejected.

**Least privilege, concretely.** The task role has `GetItem` and `PutItem` on one table ARN. The execution role can pull from one repository, write to one log group and read one secret. Pipeline roles: `plan` is read only and explicitly denied secret values and table data, `ecr-push` can only push to one repository and only from `main`, and each `deploy-<env>` role only trusts jobs running in that GitHub environment and is limited to that environment's resource name prefix and state key. The deploy roles are broad by service (`ec2:*` and friends) because those APIs mostly cannot be scoped by resource, which is the honest trade off for a role that can create networking.

**Secrets never touch Terraform or CI.** Terraform creates the empty secret. A human or the provider's rotation job puts the value in. ECS injects it into the container at start as `PROVIDER_API_KEY`. That is why the first deployment of an environment is done with zero tasks.

**Plans for PRs are read only and honest.** The plan role cannot write, so PR plans run with `-lock=false`. The plan uses the image that is currently running (`scripts/current-image.sh`), so the plan shows real infrastructure changes and not noise from the image. Fork PRs get no cloud access at all.

**Safe releases.** Rolling deploy with 100% minimum healthy, ECS circuit breaker with automatic rollback, `wait_for_steady_state` so a failed rollout fails the pipeline, graceful `SIGTERM` handling in the app, one deployment at a time (`concurrency`), a smoke test after every environment, and a manual approval before production. `/health` does not call DynamoDB on purpose, so a database blip does not make the load balancer pull every task at once.

**Containers.** Multi stage build, production dependencies only, runs as the unprivileged `node` user, read only root filesystem in the task definition, `x-powered-by` off, 10 kB body limit, JSON logs that never include request bodies.

## Monthly cost estimate, real account

Estimated from public us-east-1 on-demand prices (730 hours a month), small traffic. Check it in the AWS Pricing Calculator before relying on it.

```
                                  staging     production
ALB (hourly)                        $16.4        $16.4
ALB capacity units (light load)      $2.0         $4.0
Public IPv4 addresses (ALB, 2)       $7.3         $7.3
NAT gateway hourly                  $32.9  (1)   $65.7  (2)
NAT elastic IPs                      $3.7  (1)    $7.3  (2)
NAT data processing                  $1.0         $2.3
Fargate 0.25 vCPU / 0.5 GB x tasks   $9.0  (1)   $18.0  (2)
CloudWatch Logs                      $1.0         $3.0
DynamoDB on demand + PITR            $0.5         $2.0
Secrets Manager (1 secret)           $0.4         $0.4
CloudWatch alarms (3)                $1.0         $1.0
                                  -------      -------
Total                               ~$75        ~$128
```

Both environments together are about **$203 a month**, plus about $1 for shared things (ECR storage, the state bucket). The NAT gateways are more than half of it. Ways to cut it: use one NAT in production and accept the AZ risk (saves about $37), swap NAT for interface VPC endpoints for ECR, Secrets Manager and Logs (cheaper only when egress is otherwise small), run Fargate on ARM (about 20 percent cheaper on compute, needs a multi-arch image build), or shut staging down overnight by setting `desired_count = 0`.

## Pipeline runs

Pipeline runs that passed (links or screenshots) go here once the repo is pushed and the AWS account is connected. I did not have an AWS account in the environment this was built in, so nothing below has been run on real infrastructure yet.

- PR run (lint, tests, scan, fmt, validate, plan x2): _link to add_
- Merge run (build, staging, smoke test, approval, production): _link to add_
- Restore drill log: `docs/restore-drill-log.txt` (currently a placeholder)

## What has and has not been verified

Verified here: the app's 9 tests pass, eslint is clean, `terraform fmt -check` and `terraform validate` pass for both Terraform roots (Terraform 1.10.5, AWS provider 5.82.2), all workflow YAML parses, and `scripts/smoke-test.sh` passes against the real app code.

Not verified here, so expect to fix small things on the first real run: `terraform plan` or `apply` against AWS (no account), the Docker image build and scan (no Docker daemon in the build sandbox), the GitHub Actions runs themselves, and the restore drill.

## AI tools used

Claude Code (Anthropic, Claude Sonnet 5.5) was used to draft the application, Terraform, workflows, scripts and documents in this repository. The checks listed above were run in the same session.

## What I would do next

- Pin every GitHub Action to a full commit SHA (Dependabot is already configured to keep them current).
- Attach the 5xx and unhealthy host alarms to the ECS deployment so a bad release rolls itself back, and move to canary or blue/green deploys with CodeDeploy.
- Add a WAF in front of the ALB, ALB access logs, and VPC flow logs.
- Add a readiness endpoint and a continuous synthetic payment against production.
- Accept provider webhooks into SQS and process them asynchronously, so a slow database cannot cause webhook timeouts.
- Customer managed KMS keys for DynamoDB, the secret and the logs, and secret rotation.
- Autoscaling for the service, and an alarm on task count below desired.
- `tflint` and `trivy config` on the Terraform in the PR checks, and Infracost to put the cost diff on each PR.
- Lock files for macOS and Windows (`terraform providers lock -platform=...`); the committed ones cover linux_amd64, which is what CI uses.
 
