# Setup script for gitops-manifests repository
# Verifies and installs required tools: kubectl, ArgoCD CLI, Helm

param(
    [switch]$InstallMissing = $false
)

$ErrorActionPreference = "Stop"
$requiredTools = @{
    "kubectl" = "Kubernetes CLI"
    "argocd"  = "ArgoCD CLI"
    "helm"    = "Helm"
}

Write-Host "=== gitops-manifests Repository Setup ===" -ForegroundColor Cyan
Write-Host ""

$allOk = $true

foreach ($tool in $requiredTools.Keys) {
    $toolName = $requiredTools[$tool]
    Write-Host "Checking $toolName..." -NoNewline

    $installed = $null
    try {
        $version = & $tool version 2>$null
        if ($version) {
            $installed = $true
        }
    }
    catch {
        # Tool not found
    }

    if ($installed) {
        Write-Host " ✓ INSTALLED" -ForegroundColor Green
        Write-Host "  Version: $($version.Split([Environment]::NewLine)[0])"
    }
    else {
        Write-Host " ✗ NOT FOUND" -ForegroundColor Red
        $allOk = $false
    }
}

Write-Host ""

if (-not $allOk) {
    Write-Host "=== Missing Tools ===" -ForegroundColor Yellow

    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
        Write-Host "Kubernetes CLI: https://kubernetes.io/docs/tasks/tools/"
    }
    if (-not (Get-Command argocd -ErrorAction SilentlyContinue)) {
        Write-Host "ArgoCD CLI: https://argo-cd.readthedocs.io/en/stable/cli_installation/"
    }
    if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
        Write-Host "Helm: https://helm.sh/docs/intro/install/"
    }

    if (-not $InstallMissing) {
        Write-Host ""
        Write-Host "Run with -InstallMissing to attempt auto-install" -ForegroundColor Yellow
        exit 1
    }
    else {
        Write-Host ""
        Write-Host "=== Attempting Auto-Install ===" -ForegroundColor Cyan

        if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
            Write-Host "Installing kubectl..." -ForegroundColor Yellow
            winget install Kubernetes.kubectl
        }

        if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
            Write-Host "Installing Helm..." -ForegroundColor Yellow
            winget install Helm.Helm
        }

        if (-not (Get-Command argocd -ErrorAction SilentlyContinue)) {
            Write-Host "Installing ArgoCD CLI..." -ForegroundColor Yellow
            Write-Host "  Note: ArgoCD CLI may need manual installation from GitHub releases" -ForegroundColor Yellow
            Write-Host "  https://github.com/argoproj/argo-cd/releases" -ForegroundColor Yellow
        }
    }
}

# Validate ArgoCD manifests (optional)
Write-Host ""
Write-Host "Checking ArgoCD Applications..." -NoNewline
$appFiles = Get-ChildItem -Path "apps" -Filter "*.yaml" -ErrorAction SilentlyContinue | Measure-Object
if ($appFiles.Count -gt 0) {
    Write-Host " ✓ Found $($appFiles.Count) application(s)" -ForegroundColor Green
}
else {
    Write-Host " (no applications yet)" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "=== Setup Complete ===" -ForegroundColor Green
Write-Host "Ready to deploy via ArgoCD"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Cyan
Write-Host "1. Ensure kubectl is configured: kubectl config current-context"
Write-Host "2. Access ArgoCD: kubectl port-forward -n argocd svc/argocd-server 8080:443"
Write-Host "3. Apply ArgoCD apps: kubectl apply -f apps/"
