# Senior DevOps Practice Project (Azure): GitHub Actions + ArgoCD + AKS + Azure SQL + .NET API + Redis

## 1) Project Goal
Build a **production-style, highly available** Azure platform and delivery workflow that demonstrates Senior DevOps skills:
- Infrastructure on Azure with **AKS** as compute platform.
- Request entrypoint via **Azure API Management (APIM)** with AKS as backend.
- Workload: **.NET API** running in AKS, using **Redis** (deployed inside AKS) and **Azure SQL Database**.
- Delivery model: **GitHub Actions** for CI and artifact publishing, **ArgoCD** for GitOps-based CD.
- AKS application deployments use **Helm charts** (synced by ArgoCD).
- Reliability controls: multi-AZ, autoscaling, PDB, readiness/liveness probes, anti-affinity, backup/restore strategy.
- IaC options: **Terraform** and **Bicep** in separate folders, with a **platform flag** to choose one path.
- Repo strategy: **IaC repo** and **Application repo** are separate.

---

## 2) High-Level Architecture

```mermaid
flowchart LR
  Dev[Developer] -->|Push| AppRepo[GitHub Repo: dotnet-api]
  Dev -->|Push| IacRepo[GitHub Repo: infra-iac]

  AppRepo -->|CI Build/Test/Scan| GHAct1[GitHub Actions CI]
  GHAct1 -->|Push Image| ACR[Azure Container Registry]
  GHAct1 -->|Update Helm/Kustomize values| GitOpsRepo[GitHub Repo: gitops-manifests]

  GitOpsRepo -->|Sync| ArgoCD[ArgoCD in AKS]
  ArgoCD -->|Apply manifests| AKS[AKS Cluster Multi-AZ]
  Client[Client / Consumer] --> APIM[Azure API Management]
  APIM -->|Private backend route| Ingress

  subgraph AKS Cluster
    Ingress[Ingress Controller]
    API[.NET API Deployment]
    Redis[Redis StatefulSet + PVC]
    HPA[HPA + Cluster Autoscaler]
    PDB[PodDisruptionBudget]
  end

  API -->|Private endpoint / firewall rules| SQL[Azure SQL Database]
  API --> Redis

  Monitor[Azure Monitor + Log Analytics + Prometheus/Grafana] --> AKS
  Monitor --> SQL
```

#### Cheaper approach (using NAT GW instead of Private Endpoint):

```mermaid
flowchart LR
  Dev[Developer] -->|Push| AppRepo[GitHub Repo: dotnet-api]
  Dev -->|Push| IacRepo[GitHub Repo: infra-iac]

  AppRepo -->|CI Build/Test/Scan| GHAct1[GitHub Actions CI]
  GHAct1 -->|Push Image| ACR[Azure Container Registry]
  GHAct1 -->|Update Helm/Kustomize values| GitOpsRepo[GitHub Repo: gitops-manifests]

  GitOpsRepo -->|Sync| ArgoCD[ArgoCD in AKS]
  ArgoCD -->|Apply manifests| AKS[AKS Cluster Multi-AZ]
  Client[Client / Consumer] --> APIM[Azure API Management]
  APIM -->|Private backend route| Ingress

  subgraph AKS Cluster
    Ingress[Ingress Controller]
    API[.NET API Deployment]
    Redis[Redis StatefulSet + PVC]
    HPA[HPA + Cluster Autoscaler]
    PDB[PodDisruptionBudget]
  end

  API --> NAT[Azure NAT Gateway] --> |firewall rules / whitelist ip| SQL[Azure SQL Database]
  API --> Redis

  Monitor[Azure Monitor + Log Analytics + Prometheus/Grafana] --> AKS
  Monitor --> SQL
```

### Key Design Decisions
- APIM is the public API gateway and AKS is private backend compute.
- Single VNet topology for APIM integration, AKS, and private endpoints (initially simpler operations).
- AKS node pool zone count is configurable via IaC variable (`az_count`) with default `1` and target `2` for HA rollout.
- AKS workloads are packaged and deployed with Helm for versioned, repeatable releases.
- Minimum 3 API replicas spread across nodes/zones.
- Redis runs as StatefulSet with persistent volume and anti-affinity.
- PDB to protect minimum healthy pods during voluntary disruptions.
- GitOps repo is source of truth for runtime manifests.
- CI and CD are decoupled for auditability and rollback safety.

---

## 3) Repository Strategy

## Repo A: `infra-iac`
Owns Azure foundational and platform resources.

Recommended structure:

```text
infra-iac/
  README.md
  platform-selector/
    deploy.ps1
    config.dev.json
    config.stg.json
    config.prd.json
  terraform/
    envs/
      dev/
      stg/
      prd/
    modules/
      network/
      aks/
      acr/
      sql/
      monitor/
      keyvault/
  bicep/
    main.bicep
    modules/
      network.bicep
      aks.bicep
      acr.bicep
      sql.bicep
      monitor.bicep
      keyvault.bicep
    parameters/
      dev.parameters.json
      stg.parameters.json
      prd.parameters.json
  .github/workflows/
    iac-plan-apply.yml
```

## Repo B: `dotnet-api`
Owns API code, Dockerfile, tests, manifests/Helm chart templates.

Recommended structure:

```text
dotnet-api/
  src/
  tests/
  Dockerfile
  helm/
    api/
      Chart.yaml
      templates/
      values-dev.yaml
      values-stg.yaml
      values-prd.yaml
  k8s/
    base/
    overlays/
      dev/
      stg/
      prd/
  .github/workflows/
    ci.yml
```

## Repo C: `gitops-manifests` (optional but strongly recommended)
ArgoCD watches this repo for deployment state.

```text
gitops-manifests/
  apps/
    api-dev.yaml
    api-stg.yaml
    api-prd.yaml
  environments/
    dev/
    stg/
    prd/
```

---

## 4) Platform Flag (Terraform vs Bicep)
Use one deployment entrypoint script in Repo A to select IaC engine.

Example conceptual flag:
- `platform = terraform` or `platform = bicep`
- `environment = dev|stg|prd`

Example behavior:
1. Validate input and Azure login.
2. If `platform=terraform`: run `terraform init/plan/apply` in selected env folder.
3. If `platform=bicep`: run `az deployment sub create` or `az deployment group create` with parameter file.
4. Emit common outputs (AKS name, ACR name, SQL server name, Key Vault URI) in a normalized file so downstream jobs are platform-agnostic.

---

## 5) Step-by-Step Implementation Plan

## Phase 0 - Prerequisites
1. Create Azure subscription(s), resource groups naming convention, and budget alerts.
2. Create GitHub repos (`infra-iac`, `dotnet-api`, optionally `gitops-manifests`).
3. Configure GitHub OIDC federation to Azure (no static secrets).
4. Install local tools: `az`, `kubectl`, `helm`, `argocd`, `terraform`, `dotnet`.

## Phase 1 - Foundation IaC (both Terraform and Bicep tracks)
1. Provision one shared VNet and required subnets:
  - APIM integration subnet.
  - AKS system/user subnet.
  - Private endpoint subnet (SQL, Key Vault, and optional ACR private endpoint).
2. Provision ACR.
3. Provision AKS with:
  - Zone-aware node pool config controlled by IaC variable (`az_count`).
  - Default deployment uses `az_count = 1`; increase to `2` when enabling HA.
   - System + user node pools.
   - Managed identity / workload identity.
   - Azure CNI (or selected CNI model based on scale needs).
4. Provision APIM and configure backend integration to AKS ingress.
5. Provision Azure SQL Server + Azure SQL Database:
   - Private access strategy.
   - Firewall/Private Endpoint policy.
   - Geo-backup policy.
6. Provision observability:
   - Log Analytics workspace.
   - Container insights / managed Prometheus / Grafana (as per chosen stack).
7. Provision Key Vault for runtime secrets references.

Deliverable: IaC can create/destroy dev environment reproducibly from pipeline.

## Phase 2 - AKS Platform Add-ons
1. Install Ingress Controller (NGINX or AGIC).
2. Install cert-manager (optional for TLS automation).
3. Install ArgoCD in dedicated namespace.
4. Configure ArgoCD projects/apps and repo credentials.
5. Install External Secrets operator or CSI Secret Store integration.

Deliverable: AKS ready to receive workloads via GitOps.

## Phase 3 - .NET API + Redis Workload
1. API implementation requirements:
   - Health endpoints: `/health/live`, `/health/ready`.
   - SQL connectivity using managed identity / secure credentials.
   - Redis caching for hot data and rate-limiting/session pattern.
2. Containerize API with multi-stage Docker build.
3. Create Helm chart or Kustomize manifests for API and Redis.
4. Deploy Redis inside AKS as StatefulSet with PVC.
5. Configure API Deployment with:
   - `replicas: 3` minimum.
   - resource requests/limits.
   - liveness/readiness probes.
   - anti-affinity and topology spread constraints.
   - HPA based on CPU/memory or custom metrics.
6. Configure PDB:
   - API PDB with `minAvailable: 2` (or suitable threshold).
   - Redis PDB with strict caution based on topology and quorum needs.

Deliverable: functional API serving requests with cache + SQL backend.

## Phase 4 - CI with GitHub Actions (Repo B)
1. Trigger on PR and merge to main.
2. Pipeline stages:
   - restore/build/test.
   - code quality + security scan.
   - container build.
   - image scan.
   - push image to ACR.
   - update GitOps manifests (image tag bump) in `gitops-manifests` repo.
3. Use semantic version + immutable image tags (commit SHA).
4. Enforce branch protection and required checks.

Deliverable: every approved merge generates deployable immutable artifact.

## Phase 5 - GitOps CD with ArgoCD
1. Define ArgoCD Applications per environment.
2. Auto-sync for dev; manual promotion for stg/prd.
3. Enable drift detection and self-heal.
4. Implement rollback strategy:
   - ArgoCD rollback to previous manifest revision.
   - image rollback by previous tag.

Deliverable: deployment is controlled by Git state, not imperative kubectl commands.

## Phase 6 - HA, DR, and SRE Practices
1. Validate node drain behavior with PDB in place.
2. Run failure scenarios:
   - Kill API pods -> confirm zero/minimal downtime.
   - Node failure simulation -> verify rescheduling.
   - Redis pod restart -> validate persistence.
3. Backup and restore tests:
   - SQL point-in-time restore drill.
   - Redis backup strategy (if required by RPO/RTO).
4. Define and measure SLO/SLI:
   - API availability target (e.g., 99.9%).
   - p95 latency target.
5. Alerts:
   - API error rate spike.
   - Pod crash loop.
   - CPU/memory saturation.
   - SQL DTU/vCore pressure and connection failures.

Deliverable: documented operational readiness with evidence.

---

## 6) HA Checklist (Minimum)
- APIM configured as ingress tier in front of AKS backend.
- AKS zone count controlled by IaC variable (`az_count`); start at `1`, target `2` for HA baseline.
- API replicas >= 3 across zones/nodes.
- API PDB configured to prevent full disruption during maintenance.
- HPA enabled and Cluster Autoscaler configured.
- Redis StatefulSet with persistent volumes and anti-affinity.
- SQL configured with backup retention and high-availability tier suitable for workload.
- Ingress has multiple replicas and disruption controls.
- All critical services have liveness/readiness probes.
- Secrets are not stored in plain YAML; use Key Vault integration.

---

## 7) Security & Governance Controls
- GitHub OIDC to Azure for federated auth (no long-lived SP secrets).
- Least privilege RBAC for GitHub Actions and AKS service accounts.
- Image scanning and admission policy (optional: Gatekeeper/Kyverno).
- Network policies between namespaces/workloads.
- APIM inbound controls (WAF/front-door pattern, rate limit, JWT validation, IP filtering).
- SQL private access only; disable public exposure where possible.
- Audit logs enabled for Azure resources and Kubernetes API.
- Policy as code (Azure Policy / OPA) for guardrails.

---

## 8) Additional Design Items You Should Include
1. APIM network mode and SKU decision:
  - Internal vs external APIM.
  - Premium/Standard v2 choice based on VNet and zone needs.
2. End-to-end private routing pattern:
  - Private DNS zones for SQL/Key Vault/APIM dependencies.
  - Explicit egress path from AKS (NAT Gateway or Azure Firewall).
3. TLS and certificate lifecycle:
  - Certificate source and rotation flow for APIM custom domains.
4. Identity chain:
  - APIM managed identity, AKS workload identity, Key Vault access policies/RBAC.
5. Progressive HA rollout plan:
  - Stage 1: `az_count = 1` (cost-optimized baseline).
  - Stage 2: `az_count = 2` + node pool rebalance + disruption test evidence.
6. SLO and synthetic monitoring from APIM layer (not only pod metrics).

---

## 9) Suggested Pipeline Topology

## IaC Repo Workflow (`infra-iac`)
- `pull_request`: validate, fmt/lint, plan (terraform or bicep what-if).
- `push main` + approval: apply to target environment.
- Matrix by env (`dev`, `stg`, `prd`) and platform (`terraform`, `bicep`) with guarded production approvals.

## App Repo Workflow (`dotnet-api`)
- `pull_request`: build/test/scan only.
- `push main`: build, tag, push image, create PR to `gitops-manifests` updating image tag.

## GitOps Repo Workflow (`gitops-manifests`)
- Optional validations for manifest schema and policy checks.
- ArgoCD detects merged changes and syncs.

---

## 10) Practice Tasks (Senior-Level)
1. Implement blue/green or canary rollout strategy (Argo Rollouts optional).
2. Add workload identity for API to fetch secrets from Key Vault dynamically.
3. Introduce multi-region active/passive design draft and failover runbook.
4. Add chaos testing (pod kill, network latency injection).
5. Measure cost per environment and optimize rightsizing.
6. Add DORA metrics dashboard from GitHub + ArgoCD events.

---

## 11) Definition of Done (Portfolio Ready)
- End-to-end automated provisioning with either Terraform or Bicep via flag.
- CI pipeline produces signed/scanned image artifacts.
- CD is GitOps-based with ArgoCD and clear promotion strategy.
- AKS workloads are highly available and validated with failure drills.
- Runbooks and architecture diagrams are documented.
- Security baseline and policy checks are enforced.

---

## 12) What to Demo in Interview
1. Explain architecture and trade-offs (AKS + Redis in-cluster + Azure SQL managed).
2. Show platform-flag deployment switching Terraform/Bicep.
3. Show PR-to-production flow via GitHub Actions + ArgoCD.
4. Demonstrate PDB behavior during node drain.
5. Show observability dashboard and incident response workflow.

---

## 13) Next Implementation Recommendation
Start with `dev` environment and Terraform path first, then implement Bicep parity. After parity is reached, enforce that both paths produce equivalent outputs and tagging conventions.

---

## 14) Deployment Standard
- Standard path: all AKS application deployments must be delivered as Helm chart changes in Git and reconciled by ArgoCD.
- Direct `kubectl apply` to workload namespaces is not allowed in normal operations.
- Exception process: emergency changes are allowed only for incident mitigation, must be documented, and must be back-ported to Git immediately after stabilization.
- Promotion policy: `dev` can auto-sync, while `stg/prd` require explicit approval through Git PR and ArgoCD sync controls.
