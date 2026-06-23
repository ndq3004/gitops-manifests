# Step-by-Step Implementation Guide

This document is a practical runbook to implement the architecture from [README.md](README.md):
- Azure AKS platform
- Azure API Management as API entrypoint
- .NET API + Redis in AKS
- Azure SQL Database
- CI with GitHub Actions
- CD with ArgoCD (Helm-based deployments)
- IaC with Terraform or Bicep selected by a platform flag

---

## 0) Target Repositories and Responsibility

Create these repositories first:

1. `infra-iac`
Purpose: Provision Azure resources (network, AKS, ACR, SQL, monitoring, Key Vault).

2. `dotnet-api` (and future: `nodejs-api`, `go-service`, etc.)
Purpose: Source code, Docker build, tests, CI pipeline. NO Helm charts here.

3. `helm-charts`
Purpose: Reusable Helm charts for all microservices (API, Redis, future services). Language/framework agnostic.

4. `gitops-manifests` (recommended)
Purpose: ArgoCD source of truth for deploy state per environment (references helm-charts repo).

This structure allows you to:
- Deploy any microservice (Node.js, Go, Python, .NET) using the same API chart template.
- Manage infrastructure charts (Redis, databases, etc.) centrally.
- Scale horizontally by adding new service repos without duplicating Helm logic.

---

## 1) Prerequisites

## Local tools
Install and verify:

```powershell
az version
kubectl version --client
helm version
argocd version --client
terraform version
dotnet --version
git --version
```

## Azure prerequisites
1. Azure subscription.
2. Resource Group naming strategy, for example:
	 - `rg-aks-dev-weu`
	 - `rg-aks-stg-weu`
	 - `rg-aks-prd-weu`
3. Budget + cost alert.

## GitHub prerequisites
1. Create the repositories.
2. Enable branch protection on `main`.
3. Configure GitHub OIDC to Azure for each repo (recommended, no static service principal secret).

---

## 2) Repository Structure (Reference)

## `infra-iac`

```text
infra-iac/
	platform-selector/
		deploy.ps1
		config.dev.json
		config.stg.json
		config.prd.json
	terraform/
		envs/dev/
		envs/stg/
		envs/prd/
		modules/network/
		modules/aks/
		modules/acr/
		modules/sql/
		modules/monitor/
		modules/keyvault/
	bicep/
		main.bicep
		modules/
		parameters/
	.github/workflows/
		iac-plan-apply.yml
```

## `dotnet-api` (single microservice repo)

```text
dotnet-api/
	src/
	tests/
	Dockerfile
	.github/workflows/
		ci.yml
```
Note: NO Helm charts. Only code, tests, Docker build.

## `helm-charts` (shared, reusable charts)

```text
helm-charts/
	charts/
		api/                            # Generic API service chart (for any language)
			Chart.yaml
			values.yaml
			templates/
				deployment.yaml
				service.yaml
				hpa.yaml
				pdb.yaml
				ingress.yaml
		redis/                          # Shared Redis chart
			Chart.yaml
			values.yaml
			templates/
				statefulset.yaml
				pvc.yaml
				pdb.yaml
	values/
		# Environment-specific overrides
		dev.yaml
		stg.yaml
		prd.yaml
	.github/workflows/
		chart-lint.yml
```

## `gitops-manifests` (ArgoCD source of truth)

```text
gitops-manifests/
	envs/dev/
		api-values.yaml              # Override values for API deployment
		redis-values.yaml            # Override values for Redis
	envs/stg/
		api-values.yaml
		redis-values.yaml
	envs/prd/
		api-values.yaml
		redis-values.yaml
	# ArgoCD apps that reference helm-charts repo
	apps/
		api-dev.yaml
		api-stg.yaml
		api-prd.yaml
		redis-dev.yaml
		redis-stg.yaml
		redis-prd.yaml
```

---

## 3) IaC Platform Flag Design (Terraform vs Bicep)

Create one script in `infra-iac/platform-selector/deploy.ps1` that routes by platform.

Example flow:

1. Inputs:
	 - `-Platform terraform|bicep`
	 - `-Environment dev|stg|prd`
2. Validate Azure login and subscription context.
3. If Terraform:
	 - run `terraform init`, `terraform plan`, `terraform apply` in `terraform/envs/<env>`.
4. If Bicep:
	 - run `az deployment sub create` (or group scope) using `bicep/parameters/<env>.parameters.json`.
5. Write normalized outputs to file:
	 - `outputs.<env>.json` containing `aksName`, `aksRg`, `acrName`, `sqlServer`, `keyVaultName`.

This keeps downstream automation independent from IaC tool choice.

---

## 4) Implement Infrastructure (Order)

Implement in this sequence for both Terraform and Bicep:

1. Networking:
	 - One shared VNet for APIM integration, AKS, and private endpoints.
	 - Subnets for APIM, AKS, and private endpoints.

2. ACR:
	 - Private or restricted public access depending on your policy.

3. AKS:
	 - Zone-aware node pool with dynamic variable (`az_count`).
	 - Start with `az_count = 1` and scale to `2` for HA.
	 - System and user node pools.
	 - OIDC issuer and workload identity enabled.
	 - Cluster autoscaler enabled.

4. APIM:
	 - Configure APIM as request entrypoint.
	 - Set AKS ingress endpoint as APIM backend.
	 - Add base policies: rate limit, JWT validation, and request/response logging.

5. Azure SQL:
	 - SQL server + database.
	 - Private endpoint recommended.
	 - Backup retention and HA tier according to target SLA.

6. Observability:
	 - Log Analytics workspace.
	 - AKS diagnostics + managed Prometheus/Grafana (if used).
	 - APIM diagnostics and latency/error monitoring.

7. Key Vault:
	 - Secret storage and RBAC policy.

Validation command examples:

```powershell
az aks show -g <aks-rg> -n <aks-name> --query "provisioningState"
az acr show -n <acr-name> --query "loginServer"
az sql db show -g <sql-rg> -s <sql-server> -n <sql-db> --query "status"
```

---

## 5) Bootstrap AKS Add-ons

1. Get AKS kubeconfig:

```powershell
az aks get-credentials -g <aks-rg> -n <aks-name> --overwrite-existing
```

2. Install Ingress controller (example NGINX):

```powershell
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
	--namespace ingress-nginx --create-namespace
```

3. Install ArgoCD:

```powershell
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

4. Access ArgoCD UI (one approach):

```powershell
kubectl -n argocd port-forward svc/argocd-server 8080:443
```

5. Get admin password:

```powershell
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | %{[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_))}
```

---

## 6) .NET API and Redis Workload Requirements

## API requirements
1. Endpoints:
	 - `/health/live`
	 - `/health/ready`
2. Connect to Azure SQL securely.
3. Use Redis for caching.
4. Proper graceful shutdown (`terminationGracePeriodSeconds`, readiness handling).

## Redis requirements
1. Deploy inside AKS as StatefulSet.
2. Persistent volume claim.
3. Resource limits.
4. Anti-affinity and optional PDB.

---

## 7) Helm Chart Example (How Manifest Looks)

Below are minimal examples in `helm-charts/charts/api` (reusable for any microservice).

## `Chart.yaml` (Generic, Reusable for Any Microservice)

```yaml
apiVersion: v2
name: api
description: Generic microservice API chart (supports .NET, Node.js, Go, etc.)
type: application
version: 1.0.0
appVersion: "1.0.0"
```

## `values.yaml` (Generic API Service)

```yaml
# Generic image config (override per app in gitops repo)
image:
	repository: myacr.azurecr.io/api
	tag: latest
	pullPolicy: IfNotPresent

replicaCount: 3

service:
	type: ClusterIP
	port: 80

resources:
	requests:
		cpu: "200m"
		memory: "256Mi"
	limits:
		cpu: "500m"
		memory: "512Mi"

autoscaling:
	enabled: true
	minReplicas: 3
	maxReplicas: 10
	targetCPUUtilizationPercentage: 70

pdb:
	enabled: true
	minAvailable: 2

env:
	ASPNETCORE_ENVIRONMENT: Development
	REDIS_CONNECTION: redis:6379
	SQL_CONNECTION: "Server=tcp:<server>.database.windows.net,1433;Database=<db>;Authentication=Active Directory Managed Identity;Encrypt=True;"
```

## `templates/deployment.yaml` (Language-Agnostic)

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
	name: {{ include "api.fullname" . }}
spec:
	replicas: {{ .Values.replicaCount }}
	selector:
		matchLabels:
			app: {{ include "api.name" . }}
	template:
		metadata:
			labels:
				app: {{ include "api.name" . }}
		spec:
			topologySpreadConstraints:
				- maxSkew: 1
					topologyKey: topology.kubernetes.io/zone
					whenUnsatisfiable: DoNotSchedule
					labelSelector:
						matchLabels:
							app: {{ include "api.name" . }}
			affinity:
				podAntiAffinity:
					preferredDuringSchedulingIgnoredDuringExecution:
						- weight: 100
							podAffinityTerm:
								topologyKey: kubernetes.io/hostname
								labelSelector:
									matchLabels:
										app: {{ include "api.name" . }}
			containers:
				- name: app
					image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
					imagePullPolicy: {{ .Values.image.pullPolicy }}
					ports:
						- containerPort: 8080
					env:
						- name: ASPNETCORE_ENVIRONMENT
							value: {{ .Values.env.ASPNETCORE_ENVIRONMENT | quote }}
						- name: REDIS_CONNECTION
							value: {{ .Values.env.REDIS_CONNECTION | quote }}
						- name: SQL_CONNECTION
							value: {{ .Values.env.SQL_CONNECTION | quote }}
					livenessProbe:
						httpGet:
							path: /health/live
							port: 8080
						initialDelaySeconds: 20
						periodSeconds: 10
					readinessProbe:
						httpGet:
							path: /health/ready
							port: 8080
						initialDelaySeconds: 10
						periodSeconds: 5
					resources:
						{{- toYaml .Values.resources | nindent 12 }}
```

## `templates/service.yaml`

```yaml
apiVersion: v1
kind: Service
metadata:
	name: {{ include "api.fullname" . }}
spec:
	type: {{ .Values.service.type }}
	ports:
		- port: {{ .Values.service.port }}
			targetPort: 8080
	selector:
		app: {{ include "api.name" . }}
```

## `templates/hpa.yaml`

```yaml
{{- if .Values.autoscaling.enabled }}
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
	name: {{ include "api.fullname" . }}
spec:
	scaleTargetRef:
		apiVersion: apps/v1
		kind: Deployment
		name: {{ include "api.fullname" . }}
	minReplicas: {{ .Values.autoscaling.minReplicas }}
	maxReplicas: {{ .Values.autoscaling.maxReplicas }}
	metrics:
		- type: Resource
			resource:
				name: cpu
				target:
					type: Utilization
					averageUtilization: {{ .Values.autoscaling.targetCPUUtilizationPercentage }}
{{- end }}
```

## `templates/pdb.yaml`

```yaml
{{- if .Values.pdb.enabled }}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
	name: {{ include "api.fullname" . }}-pdb
spec:
	minAvailable: {{ .Values.pdb.minAvailable }}
	selector:
		matchLabels:
			app: {{ include "api.name" . }}
{{- end }}
```

---

## Redis Helm Chart (helm-charts/charts/redis)

### `Chart.yaml`

```yaml
apiVersion: v2
name: redis
description: Redis in-cluster cache and session store
type: application
version: 1.0.0
appVersion: "7"
```

### `templates/statefulset.yaml`

```yaml
apiVersion: apps/v1
kind: StatefulSet
metadata:
	name: {{ include "redis.fullname" . }}
	namespace: {{ .Release.Namespace }}
spec:
	serviceName: {{ include "redis.fullname" . }}
	replicas: {{ .Values.replicaCount }}
	selector:
		matchLabels:
			app: {{ include "redis.name" . }}
	template:
		metadata:
			labels:
				app: {{ include "redis.name" . }}
		spec:
			containers:
				- name: redis
					image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
					ports:
						- containerPort: 6379
					resources:
						{{- toYaml .Values.resources | nindent 12 }}
					volumeMounts:
						- name: redis-data
							mountPath: /data
	volumeClaimTemplates:
		- metadata:
				name: redis-data
			spec:
				accessModes: ["ReadWriteOnce"]
				resources:
					requests:
						storage: {{ .Values.storage }}
```

### `values.yaml`

```yaml
replicaCount: 1
image:
	repository: redis
	tag: "7"
	pullPolicy: IfNotPresent
resources:
	requests:
		cpu: "100m"
		memory: "128Mi"
	limits:
		cpu: "200m"
		memory: "256Mi"
storage: 8Gi
```

### `templates/pdb.yaml` (optional, for Redis HA)

```yaml
{{- if .Values.pdb.enabled }}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
	name: {{ include "redis.fullname" . }}-pdb
spec:
	minAvailable: 1
	selector:
		matchLabels:
			app: {{ include "redis.name" . }}
{{- end }}
```

---

## 8) ArgoCD Application Manifest Examples

Store in `gitops-manifests/apps/` (references the shared helm-charts repo).

### API Deployment (api-dev.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
	name: api-dev
	namespace: argocd
spec:
	project: default
	source:
		repoURL: https://github.com/<org>/helm-charts.git
		targetRevision: main
		path: charts/api
		helm:
			valueFiles:
				- values.yaml           # Base API chart values
				- ../../values/dev.yaml # Dev-specific overrides
	destination:
		server: https://kubernetes.default.svc
		namespace: app-dev
	syncPolicy:
		automated:
			prune: true
			selfHeal: true
		syncOptions:
			- CreateNamespace=true
```

### Redis Deployment (redis-dev.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
	name: redis-dev
	namespace: argocd
spec:
	project: default
	source:
		repoURL: https://github.com/<org>/helm-charts.git
		targetRevision: main
		path: charts/redis
		helm:
			valueFiles:
				- values.yaml           # Base Redis chart values
				- ../../values/dev.yaml # Dev-specific overrides
	destination:
		server: https://kubernetes.default.svc
		namespace: app-dev
	syncPolicy:
		automated:
			prune: true
			selfHeal: true
		syncOptions:
			- CreateNamespace=true
```

Apply all:

```powershell
kubectl apply -f gitops-manifests/apps/
```

**Key difference**: ArgoCD now points to the `helm-charts` repo, not the app repo. This allows:
- Same Helm chart to deploy .NET, Node.js, Go services without duplication.
- Redis managed centrally with the other infrastructure.
- App repos (dotnet-api, nodejs-api, etc.) change only code; Helm logic stays in helm-charts.

---

## 9) GitHub Actions: How to Start (Very Practical)

If you forgot how to start, do this sequence.

1. In repo root, create `.github/workflows/ci.yml`.
2. Commit and push.
3. Open GitHub repo -> Actions tab.
4. Confirm workflow appears and runs on push/PR.
5. Add required secrets/variables only when needed.
6. Add branch protection requiring CI pass.

Important:
- Prefer OIDC to Azure instead of storing client secret.
- Use immutable image tag (`${{ github.sha }}`).

## Example `dotnet-api/.github/workflows/ci.yml`

```yaml
name: dotnet-api-ci

on:
	pull_request:
	push:
		branches: [ main ]

permissions:
	id-token: write
	contents: read

env:
	ACR_NAME: <acr-name>
	IMAGE_NAME: dotnet-api

jobs:
	build-test-publish:
		runs-on: ubuntu-latest
		steps:
			- name: Checkout
				uses: actions/checkout@v4

			- name: Setup .NET
				uses: actions/setup-dotnet@v4
				with:
					dotnet-version: '8.0.x'

			- name: Restore
				run: dotnet restore

			- name: Build
				run: dotnet build --no-restore -c Release

			- name: Test
				run: dotnet test --no-build -c Release

			- name: Azure login (OIDC)
				if: github.ref == 'refs/heads/main'
				uses: azure/login@v2
				with:
					client-id: ${{ secrets.AZURE_CLIENT_ID }}
					tenant-id: ${{ secrets.AZURE_TENANT_ID }}
					subscription-id: ${{ secrets.AZURE_SUBSCRIPTION_ID }}

			- name: ACR login
				if: github.ref == 'refs/heads/main'
				run: az acr login --name $ACR_NAME

			- name: Build and push image
				if: github.ref == 'refs/heads/main'
				run: |
					IMAGE_TAG=${{ github.sha }}
					docker build -t $ACR_NAME.azurecr.io/$IMAGE_NAME:$IMAGE_TAG .
					docker push $ACR_NAME.azurecr.io/$IMAGE_NAME:$IMAGE_TAG
```

## Update GitOps repo with new image tag (example step)

You can add a follow-up job to clone `gitops-manifests`, edit Helm values tag, commit, and create PR.

```yaml
			- name: Checkout gitops repo
				if: github.ref == 'refs/heads/main'
				uses: actions/checkout@v4
				with:
					repository: <org>/gitops-manifests
					token: ${{ secrets.GITOPS_REPO_TOKEN }}
					path: gitops

			- name: Update image tag
				if: github.ref == 'refs/heads/main'
				run: |
					cd gitops
					sed -i "s/tag: .*/tag: ${{ github.sha }}/" environments/dev/api-values.yaml
					git config user.name "github-actions"
					git config user.email "github-actions@users.noreply.github.com"
					git add .
					git commit -m "chore: bump api image to ${{ github.sha }}" || echo "No changes"
					git push
```

---

## 10) IaC GitHub Actions Example (`infra-iac`)

Create `.github/workflows/iac-plan-apply.yml`.

```yaml
name: iac-plan-apply

on:
	workflow_dispatch:
		inputs:
			platform:
				description: terraform or bicep
				required: true
				default: terraform
			environment:
				description: dev/stg/prd
				required: true
				default: dev

permissions:
	id-token: write
	contents: read

jobs:
	deploy:
		runs-on: ubuntu-latest
		steps:
			- uses: actions/checkout@v4

			- uses: azure/login@v2
				with:
					client-id: ${{ secrets.AZURE_CLIENT_ID }}
					tenant-id: ${{ secrets.AZURE_TENANT_ID }}
					subscription-id: ${{ secrets.AZURE_SUBSCRIPTION_ID }}

			- name: Deploy by platform flag
				shell: pwsh
				run: |
					./platform-selector/deploy.ps1 -Platform "${{ github.event.inputs.platform }}" -Environment "${{ github.event.inputs.environment }}"
```

---

## 11) Deployment Flow End-to-End

1. Run IaC workflow in `infra-iac` with `platform=terraform`, `environment=dev`.
2. Confirm AKS + ACR + SQL are healthy.
3. Install ArgoCD in AKS.
4. Push `dotnet-api` code with Helm chart.
5. CI builds/tests and pushes image to ACR.
6. CI updates `gitops-manifests` image tag.
7. ArgoCD detects change and syncs to AKS.
8. Validate service endpoints and health checks.

---

## 12) HA Validation Checklist (Run These Tests)

1. Node drain test:

```powershell
kubectl get pdb -n app-dev
kubectl drain <node-name> --ignore-daemonsets --delete-emptydir-data
```

Verify app still serves traffic and at least 2 pods remain available.

2. Pod failure test:

```powershell
kubectl delete pod -n app-dev -l app=dotnet-api
```

Verify HPA/replica controller recovers quickly.

3. Redis restart test:

```powershell
kubectl rollout restart statefulset/redis -n app-dev
```

Verify persistence and reconnection behavior.

4. SQL connectivity test:
- Validate API readiness stays healthy after temporary SQL/network hiccup handling logic.

---

## 13) Common Mistakes to Avoid

1. Deploying with direct `kubectl apply` in regular flow instead of GitOps + Helm.
2. Using mutable tags like `latest` in production.
3. Missing readiness probe, causing traffic to hit unready pods.
4. No PDB, causing full outage during node maintenance.
5. Storing plaintext secrets in Git.
6. Mixing IaC and app code in one repo without clear ownership.

---

## 14) Suggested Timeline

1. Week 1: IaC dev environment + AKS baseline.
2. Week 2: ArgoCD + ingress + observability.
3. Week 3: .NET API + Redis + SQL connectivity + Helm chart.
4. Week 4: CI/CD completion, HA testing, runbooks, interview demo prep.

---

## 15) Minimum Deliverables (Portfolio)

1. Working `infra-iac` with platform flag for Terraform/Bicep.
2. Working `dotnet-api` with tests, Docker, Helm chart, probes, PDB, HPA.
3. Working `gitops-manifests` (or equivalent) watched by ArgoCD.
4. Documented evidence of HA/failure testing.
5. Clear architecture and operational runbook.

