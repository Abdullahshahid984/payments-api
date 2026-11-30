# Part 4: problems in the snippet

I found 15. They are grouped by where they live. For each one: what is wrong, why it matters for a payments company, and the fix. A corrected version of the whole snippet is at the bottom.

## The workflow

**1. `pull_request_target` plus a checkout of the PR head.**
`pull_request_target` runs in the context of the base repo, with its secrets and a write capable token. Checking out `github.event.pull_request.head.sha` then runs code written by the PR author inside that trusted context. Anyone who can open a pull request (a fork, a compromised contributor account) can print the AWS keys, push to the registry or run `terraform apply`. This is the classic "pwn request" and it is the single worst line in the snippet. Fix: use `pull_request` for untrusted code, with no secrets and no write permissions. Deploy only on `push` to `main`, after review.

**2. Long lived AWS access keys in GitHub secrets.**
Static keys never expire, are copied around, show up in logs and backups, and one leak is a standing breach until someone notices and rotates. They are usually also over-privileged because they are shared by every job. Fix: GitHub OIDC. The job asks AWS for a one hour session by presenting a signed token, and the role's trust policy pins the repo and the exact environment or branch. No keys exist to leak.

**3. `echo "DB password is ${{ secrets.DB_PASSWORD }}"`.**
GitHub masks exact matches of a secret in logs, but masking is trivially defeated (base64, splitting, a leading space, a different case), and logs are kept for 90 days and readable by everyone with repo read access. Printing a database password also means the pipeline was handed a secret it should never need. Fix: delete the line. The application gets its secret at runtime from Secrets Manager through the ECS task definition. CI never sees it.

**4. No `permissions:` block.**
Without it, the `GITHUB_TOKEN` gets the repo default, which is often read/write on contents, packages and pull requests. A compromised step can then push code, tags or releases. Fix: `permissions: contents: read` at the top, and grant `id-token: write` only to the job that needs OIDC.

**5. Deploy runs on any trigger, with no approval, no environment and no concurrency control.**
There is no `environment:` so there is no required reviewer and no way to pin the OIDC subject, no `concurrency` so two pushes can apply at the same time and corrupt state or leave a half deployed system, and no `timeout-minutes`. Fix: `environment: production` with required reviewers, `concurrency: deploy` with `cancel-in-progress: false`, and a timeout.

**6. Straight to production: no tests, no scan, no staging.**
Nothing checks the code before it ships to a system that moves money, and nothing proves the build works before customers hit it. Fix: lint and test first, image scan, deploy to staging, smoke test, then production behind approval (this is what `deploy.yml` in this repo does).

**7. `docker push $ECR/api:latest`, built and tagged `latest`.**
`latest` is a moving pointer. You cannot tell what is running, you cannot roll back to "the previous latest", two deploys race on the same tag, and ECS may pull a different image on a restart than the one you tested. Also `$ECR` is never defined, and there is no `ecr login` step so the push fails anyway. Fix: log in with `amazon-ecr-login`, tag with the commit SHA, make the ECR repository immutable, and deploy by digest (`repo@sha256:...`) so what was tested is byte for byte what runs.

**8. No image scan.**
Known critical CVEs in the base image or in npm dependencies go straight to production. Fix: Trivy (or ECR scan) that fails the build on HIGH and CRITICAL with a fix available, run on the exact image before it is pushed.

**9. `terraform apply -auto-approve` with no plan, no init, no pinned version.**
Nobody sees what will change before it changes. A typo can destroy the database. There is also no `terraform init` and no `setup-terraform`, so it would not even run, and the version is whatever the runner has. Fix: `plan -out=tfplan` (printed in the job summary, reviewed on the PR), `apply tfplan` only from `main` after approval, pinned Terraform version, saved plan so what is applied is what was shown.

**10. Actions referenced by mutable tags (`@v4`).**
A tag can be moved. If an action's repo is compromised, the next run executes the attacker's code with your credentials, which is exactly how the tj-actions incident worked. Fix: pin third party actions to a full commit SHA and let Dependabot raise the update PRs (there is a `dependabot.yml` for this). In this repo I used version tags for readability and listed SHA pinning under next steps.

## The Terraform

**11. `backend "local"`.**
State lives on the runner's disk and is thrown away after the job. The next run thinks nothing exists and tries to create everything again, or fails. There is no locking, so two applies can corrupt things, and state (which can contain secrets) is unencrypted and unaudited. Fix: S3 backend with encryption, versioning and native locking, one key per environment.

**12. `dynamodb:*` on `Resource = "*"`.**
The app role can read, change or delete every table in the account, including other environments and other teams, and can delete the table itself. If the app has an injection bug, the blast radius is the whole account. For a payments company this also breaks the "app of staging cannot touch production data" boundary. Fix: only the two actions the app needs, on this table's ARN only.

**13. Security group: all ports, 0.0.0.0/0.**
Every TCP port of the app is open to the internet, which bypasses the load balancer, WAF and TLS termination. Anyone can scan and hit the task directly. Fix: ingress only on the app port, only from the load balancer's security group. Only the ALB faces the internet, on 443.

**14. DynamoDB table with no protection.**
No point in time recovery (a bad deploy or a delete cannot be undone), no deletion protection (one `terraform destroy` or a mistaken rename wipes payments), no explicit encryption setting, and a hard coded name `payments` that collides when you create staging and production in one account. Fix: PITR on, deletion protection on, SSE on, name includes the environment.

**15. The HCL is also invalid.**
Single line blocks cannot hold several arguments separated by commas (`type = "ingress", from_port = 0, ...`), and `attribute { name = "id", type = "S" }` is a syntax error. This matters because it shows the file was never run through `terraform fmt` or `validate`, which the pipeline requires on every PR.

## Corrected version

```yaml
# .github/workflows/deploy.yml
name: deploy
on:
  push:
    branches: [main]            # never pull_request_target, never from a fork

permissions:
  contents: read                # least privilege for GITHUB_TOKEN

concurrency:
  group: deploy
  cancel-in-progress: false

jobs:
  test:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@<full-commit-sha>   # pinned
      - run: cd app && npm ci && npm run lint && npm test

  deploy:
    needs: test
    runs-on: ubuntu-latest
    timeout-minutes: 30
    environment: production     # required reviewers + pins the OIDC subject
    permissions:
      id-token: write           # OIDC only, no stored keys
      contents: read
    env:
      ECR: 123456789012.dkr.ecr.us-east-1.amazonaws.com/payments-api
    steps:
      - uses: actions/checkout@<full-commit-sha>
      - uses: aws-actions/configure-aws-credentials@<full-commit-sha>
        with:
          role-to-assume: arn:aws:iam::123456789012:role/payments-gha-deploy-production
          aws-region: us-east-1
      - uses: aws-actions/amazon-ecr-login@<full-commit-sha>
      - uses: hashicorp/setup-terraform@<full-commit-sha>
        with: { terraform_version: 1.10.5 }
      # no secret is printed or passed: the app reads it from Secrets Manager at runtime
      - name: build, scan, push by SHA
        run: |
          docker build -t "$ECR:$GITHUB_SHA" app
          trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$ECR:$GITHUB_SHA"
          docker push "$ECR:$GITHUB_SHA"
          echo "IMAGE=$(docker inspect --format '{{index .RepoDigests 0}}' "$ECR:$GITHUB_SHA")" >> "$GITHUB_ENV"
      - name: plan, then apply exactly that plan
        run: |
          cd terraform/stack
          terraform init -input=false -backend-config=env/production.backend.hcl -backend-config="bucket=$STATE_BUCKET"
          terraform plan  -input=false -var-file=env/production.tfvars -var "image_uri=$IMAGE" -out=tfplan
          terraform apply -input=false tfplan
```

```hcl
terraform {
  backend "s3" {
    bucket       = "payments-tfstate-123456789012"
    key          = "production/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

data "aws_iam_policy_document" "task" {
  statement {
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem"]
    resources = [aws_dynamodb_table.payments.arn]
  }
}

resource "aws_iam_role_policy" "task" {
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task.json
}

resource "aws_vpc_security_group_ingress_rule" "app_in" {
  security_group_id            = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 3000
  to_port                      = 3000
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_dynamodb_table" "payments" {
  name         = "payments-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true
  }

  deletion_protection_enabled = true
}
```

The real, complete versions of all of this are in `.github/workflows/`, `terraform/modules/service/iam.tf`, `terraform/modules/service/alb.tf` and `terraform/modules/database/main.tf`.
