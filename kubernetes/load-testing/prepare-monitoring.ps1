$ErrorActionPreference = 'Stop'
$project = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$env:KUBECONFIG = Join-Path $project 'terraform/kubeconfig.yaml'

function Invoke-Kube {
    Write-Host "kubectl $($args -join ' ')"
    & kubectl @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args -join ' ') failed with code $LASTEXITCODE. See the Kubernetes error above." }
}

Invoke-Kube get namespace acs

$manifest = Invoke-Kube create configmap prometheus-config -n acs --dry-run=client -o yaml `
    "--from-file=$project/kubernetes/monitoring/prometheus.yml" `
    "--from-file=$project/monitoring/prometheus/health-targets.yml" `
    "--from-file=$project/monitoring/prometheus/rules.yml"
$manifest | & kubectl apply -f -
if ($LASTEXITCODE -ne 0) { throw 'Prometheus ConfigMap update failed.' }

$dashboard = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'dashboard.json'))
$patch = @{data=@{'lab-10.json'=$dashboard}} | ConvertTo-Json -Depth 6 -Compress
$patchFile = Join-Path $env:TEMP "acs-lab10-dashboard-$PID.json"
try {
    [IO.File]::WriteAllText($patchFile, $patch, [Text.UTF8Encoding]::new($false))
    Invoke-Kube patch configmap grafana-dashboard -n acs --type merge --patch-file $patchFile
} finally {
    Remove-Item -LiteralPath $patchFile -ErrorAction SilentlyContinue
}

Invoke-Kube apply -f "$project/kubernetes/monitoring/monitoring.yaml"
Invoke-Kube rollout restart deployment/prometheus -n acs
Invoke-Kube rollout status deployment/prometheus -n acs --timeout=300s
& kubectl top pods -n acs
if ($LASTEXITCODE -ne 0) {
    Write-Warning 'Monitoring is deployed, but the Kubernetes Metrics API is unavailable. Check metrics-server before enabling HPA.'
}
