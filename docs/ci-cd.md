# CI/CD

Infra (`infrastructure/terraform/*`) is created **manually** by you, as
described in the main README. GitHub Actions only handles **application
deployment**: build the gateway image, push to ECR, apply the gateway +
vLLM Kubernetes manifests. It never touches Terraform.

## Pipeline (`.github/workflows/deploy-gateway.yml`)

```
verify-infra  -->  build-and-push  -->  deploy (manual approval)
(strict check,      (docker build,       (kubectl apply,
 fails fast)          push to ECR)         gated by GitHub Environment)
```

- **verify-infra** runs `scripts/ci-check-infra.sh`, which exits non-zero
  on the first missing piece (VPC, EKS cluster not ACTIVE, ECR repo
  missing, kubectl can't reach the cluster). If it fails, the job fails
  and neither `build-and-push` nor `deploy` run — nothing downstream
  executes against infra that isn't actually there.
- **build-and-push** tags the image with the short git SHA (not `latest`
  — matches the README's own Security Notes) and pushes to ECR.
- **deploy** requires manual approval (GitHub Environment `production`
  with a required reviewer) before it applies anything to the cluster.

## One-time setup (do this once, manually, same spirit as the rest of the infra)

1. Run the full infra setup (creates `vpc`, `eks`, `s3`, `ecr`, and this
   `github-oidc` module, in order):

   ```bash
   scripts/setup-infra.sh YOUR_GH_ORG/YOUR_REPO_NAME
   ```

   (Skip `create_oidc_provider` if your account already has a GitHub OIDC
   provider: `CREATE_OIDC_PROVIDER=false scripts/setup-infra.sh ...`.)

   This creates, among the rest of the infra:
   - A GitHub OIDC provider in your AWS account (skip with
     `CREATE_OIDC_PROVIDER=false` if one already exists — only
     one is allowed per account).
   - An IAM role (`llm-platform-github-actions-deploy`) that only your
     named GitHub repo can assume — no long-lived AWS access keys are
     ever stored in GitHub.
   - An EKS access entry granting that role `kubectl` access scoped to
     the `default` namespace only (not cluster-admin).

2. `setup-infra.sh` prints the role ARN at the end. Copy it into a GitHub
   secret:

   ```bash
   cd infrastructure/terraform/github-oidc
   terraform output -raw github_actions_role_arn
   ```

   Repo → Settings → Secrets and variables → Actions → New repository
   secret → name it `AWS_DEPLOY_ROLE_ARN`.

3. Create the approval gate: repo → Settings → Environments → New
   environment → name it exactly `production` → add yourself (or your
   team) as a required reviewer. Now the `deploy` job pauses for approval
   every run.

4. Before the pipeline can actually schedule the vLLM pod onto a GPU,
   scale the node group up (the pipeline does not do this automatically —
   see the Cost Safety notes on why that's a manual, gated action):

   ```bash
   scripts/scale-gpu.sh up
   ```

## Why Terraform isn't in this pipeline

GPU node groups, VPC/EKS changes, and IAM roles are low-frequency,
high-blast-radius changes better done by a human reading a `terraform
plan` than by CI on every push. The gateway image changes far more often
and has low blast radius (a bad rollout is a `kubectl rollout undo`
away) — that asymmetry is why only the app deploy is automated here. If
you want to automate infra changes later, do it as a **separate**
pipeline with its own, stricter approval gates — don't fold it into this
one.
