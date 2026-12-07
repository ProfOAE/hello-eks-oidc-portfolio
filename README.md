# Hello from EKS via OIDC

A small web app that is built and pushed automatically when code changes, runs on EKS with Terraform infrastructure, and is reachable at https://app.<domain> with a valid certificate. It is tagged and torn down when finished.

Live proof (this run): https://app.<domain> showed `Hello from EKS via OIDC - Pinned OIDC LIVE!` with padlock. Pipeline `day99-deploy #7` green, image `a46c30707cd8e2cd5fca7d96b59a50e1fd09cd02`.

## Architecture

```
Dev (git push main) -> GitHub Actions (OIDC, no stored keys) -> ECR hello-app:<commit-SHA> -> EKS
  -> Deployment hello-app (2 replicas) -> Service ClusterIP 80 -> Ingress ALB -> ACM HTTPS -> Route 53 Alias
  -> Browser: https://app.<domain>
```

## OIDC - pinned trust, scoped ECR

In my repo, the token's `sub` looked like: `repo:<owner>@<owner-id>/<repo>@<repo-id>:ref:refs/heads/main`. See GitHub docs for the `sub` claim: https://docs.github.com/en/actions/concepts/security-for-github-actions/about-security-for-github-actions#about-the-oidc-token - repos/orgs can customise it, so I state it as observed in my repo, not as a universal rule.

- **Verify no-case (CORRECTION Dec 7 - test method invalid):** Dispatch-based test failed for BOTH main and test-no-case with `Could not assume role with OIDC: web identity token could not be validated`, and CloudTrail logged no AssumeRole event. Dispatch tokens differ from push tokens, so this test did NOT prove pin rejection. Push run #7 green proves pin allows main. Proper no-case test must use a push event, not dispatch. Temp workflow + branch deleted.

Trust (`ecr-oidc/main.tf`): one `StringEquals` on `aud` = `sts.amazonaws.com` + `sub` = exact value above. No `*` in IDs. If someone reuses my name/repo later, their IDs differ, so they cannot assume my role.

ECR policy (least privilege): `ecr:GetAuthorizationToken` on `*` only (ECR requires it). All other push actions only on `arn:aws:ecr:eu-central-1:<account-id>:repository/hello-app`. Role cannot push elsewhere.

`Not authorized to perform sts:AssumeRoleWithWebIdentity` points to trust conditions, not thumbprint. Thumbprint gives a different certificate error. When error is generic, print real token claims before changing things - debug workflow did this. Do not trigger runs with HTML comments (they end up in served page) - use `git commit --allow-empty -m "retry"` or Re-run button.

## Code-to-live path

1. Edit `app/index.html` -> `Pinned OIDC LIVE!`
2. `git push` main triggers `day99-deploy.yml`
3. Workflow builds image, tags with full SHA `a46c30707cd8e2cd5fca7d96b59a50e1fd09cd02`, pushes to ECR
4. `kubectl apply -f k8s/` (Deployment uses new SHA)
5. Rollout one Pod at a time, probe `GET /` must return 200
6. Refresh https://app.<domain> - new heading visible.

Deploy method: edited manifest + `kubectl apply`, not `kubectl set image`. Chose manifest because the manifest is the source of truth in git - `set image` would drift from git. Rollout: with `replicas: 2`, K8s creates 1 new Pod, waits for readiness, deletes 1 old Pod, repeats. If new Pod fails probe, rollout **stalls**, old Pod keeps serving, **does NOT auto-rollback**. Emergency rollback: `kubectl rollout undo deployment/hello-app`. Git-correct rollback: `git revert` the commit and apply again - `rollout undo` makes cluster differ from Git.

## What protects what - and what it does NOT prove

- `kubectl`: Kubeconfig file is **not** the secret. EKS checks your AWS identity every time. Copied kubeconfig is useless without AWS credentials.
- Padlock: proves connection is encrypted + server holds trusted cert for that name. Does **NOT** prove code version. Prove version with `kubectl get deploy -o wide` showing image `a46c307...`. Good habit: bake SHA into `/version` at build time.
- Pods: private subnets, `ClusterIP` Service only, ALB is the only entry point. `resources.requests` set so scheduler knows minimum needed. Note: without spread constraints, both Pods can land on the same node - if that node dies, both go at once. See Improvements for `topologySpreadConstraints`.

## Decisions - 3 trade-offs

1. **SHA tag vs `latest`**: SHA is longer, but proves exactly which code is running. Chose SHA.
2. **ALB vs NLB**: NLB **can** terminate TLS with ACM, but **cannot** route by host/path or redirect HTTP to HTTPS. ALB can do host routing + SSL redirect. Chose ALB for HTTPS host routing.
3. **NAT Gateway vs NAT Instance / no NAT**: NAT Gateway costs more but is managed + HA. No NAT means private pods cannot pull images. Chose NAT Gateway for this run, would revisit for cost (VPC endpoints, Spot).

## Terraform layering - deliberate design

4 separate roots (`vpc/`, `eks/`, `addons/`, `ecr-oidc/`) is **deliberate layering, a strength** - each can be applied/destroyed independently, each has S3 backend + `use_lockfile = true` + `default_tags` (Project=devops-course, Env=lab). Real improvement is applying through the pipeline, not from laptop.

## Cost per hour (eu-central-1, while running - confirm on pricing page, prices differ by Region)

- This run used K8s **1.32**. 1.32 EKS release Jan 23, 2025, end of standard support Mar 23, 2026, end of extended support Mar 23, 2027 - see AWS EKS Kubernetes version lifecycle docs. On Dec 2, 2026 it was already in **extended support**.
- EKS control plane: **$0.60/hr in extended support** ($0.10/hr in standard support). Do not use 1.32 again - use a version in standard support.
- **Real cost Dec 1-7: Cost Explorer returned ~$0.00 net for Dec 1-7 at check time (Dec 7).** Billing > Credits showed AWS Free Tier $100 credit with $7.17 used total, $92.83 remaining. Net is $0 because credits covered charges, not because billing was delayed. First estimate $0.25-$0.30/hr was wrong because it assumed standard support. Expected from pricing: EKS control plane $0.60/hr in extended support + nodes + NAT + ALB. Without credits, same run would have billed.
- Route 53 zone $0.50/month. ACM $0. ECR ~$0.10/GB/month.

## Teardown (reverse order, proven)

1. `kubectl delete -f k8s/ingress.yaml` (deletes ALB) -> deployment + service
2. Route 53: delete Alias + validation CNAME, then hosted zone
3. ACM: delete cert
4. ECR: delete images first (incl. untagged)
5. Terraform destroy: addons (4) -> eks (35) -> vpc (19) -> ecr-oidc (4)
6. Sweep: `~/end-of-lab.sh` -> ALL CLEAR - sweep checks ECR repos/images, customer-managed KMS keys, Secrets Manager secrets, CloudWatch log groups.

## What I'd improve next

- Remote apply via pipeline, CD with ArgoCD/Flux auto-sync from ECR SHA, `/version` endpoint with SHA, Pod Security Standards + NetworkPolicy, ALB logs to S3 + Container Insights + alert on rollout stall, WAF, multi-AZ DB (none in this project), Spot nodes + VPC endpoints to cut NAT cost, CloudFront + ACM.
- **Verify no-case (not yet run):** run workflow from a non-main branch and confirm role assumption fails. A lock is only proven when the wrong key doesn't turn.
- **Reliability:** add `topologySpreadConstraints` - `maxSkew: 1`, `topologyKey: topology.kubernetes.io/zone`, `whenUnsatisfiable: ScheduleAnyway`, `labelSelector: app: hello-app` - spreads across zones. Use `kubernetes.io/hostname` as key to spread across nodes instead of zones.

## Registrar + repo hygiene

- Namecheap for `<domain>`: **MFA ON** (Authenticator app). Store 2FA backup codes offline, never in repo.
- `.eu` transfer: uses an EURid auth code. I did not find a `.eu`-specific Registrar Lock toggle in Namecheap docs - verified in Domain List > Sharing & Transfer > Transfer Out before transfer. Source: Namecheap - How to Transfer a Domain.
- `.gitignore` ignores `*.tfstate`, `*.tfvars`, `.terraform/`, `tfplan`, `tf-pinned-plan`, `tf-destroy-plan*`, local `*.json` - local state can contain sensitive details. `git status` only shows what's not ignored - also check history: `git ls-files | grep -E '\.tfstate|\.tfvars|\.terraform/'` and `git log --all --oneline -- '*.tfstate' '*.tfvars'` should both print nothing.

## Evidence

- `pipeline-pinned-green.png` - GitHub `day99-deploy #7` green, commit `a46c307` - account ID blurred
- `deploy-wide.png` - `kubectl get deploy -o wide` showing image `a46c307...`, `2/2` READY - account ID blurred
- `https-padlock.png` - Browser https://app.<domain> with padlock, `Pinned OIDC LIVE!`
- `sweep-all-clear.png` - `~/end-of-lab.sh` ALL CLEAR after teardown
