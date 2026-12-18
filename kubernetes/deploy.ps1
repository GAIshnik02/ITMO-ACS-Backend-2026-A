param(
    [ValidatePattern('^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$')]
    [string]$ImageTag = 'lab-7'
)

$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$tfDir = Join-Path $project 'terraform'
$env:KUBECONFIG = Join-Path $tfDir 'kubeconfig.yaml'
if (!(Test-Path -LiteralPath $env:KUBECONFIG)) { throw 'Run connect.ps1 in another terminal first.' }

function Invoke-Kube {
    & kubectl @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl exited with code $LASTEXITCODE" }
}

function Invoke-Helm {
    & helm @args
    if ($LASTEXITCODE -ne 0) { throw "helm exited with code $LASTEXITCODE" }
}

function New-RandomBase64([int]$Length) {
    $bytes = New-Object byte[] $Length
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    [Convert]::ToBase64String($bytes)
}

function Set-KubeSecret([string]$Name, [string]$Type, [hashtable]$Data) {
    $manifest = @{
        apiVersion = 'v1'; kind = 'Secret'; type = $Type
        metadata = @{ name = $Name; namespace = 'acs' }
        stringData = $Data
    } | ConvertTo-Json -Depth 8 -Compress
    $manifest | & kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Could not create Secret $Name" }
}

function Set-ConfigMap([string]$Name, [string[]]$Files) {
    $arguments = @('create', 'configmap', $Name, '-n', 'acs', '--dry-run=client', '-o', 'yaml')
    foreach ($file in $Files) { $arguments += "--from-file=$file" }
    $manifest = & kubectl @arguments
    if ($LASTEXITCODE -ne 0) { throw "Could not build ConfigMap $Name" }
    $manifest | & kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Could not apply ConfigMap $Name" }
}

$registry = (& terraform "-chdir=$tfDir" output -raw registry_url)
if ($LASTEXITCODE -ne 0 -or !$registry) { throw 'Registry output is unavailable.' }

Write-Host 'Waiting for three K3s nodes...'
$deadline = (Get-Date).AddMinutes(10)
do {
    $names = @(Invoke-Kube get nodes -o name)
    if ($names.Count -ge 3) { break }
    if ((Get-Date) -gt $deadline) { throw 'Three K3s nodes did not register in time.' }
    Start-Sleep -Seconds 5
} while ($true)
Invoke-Kube wait --for=condition=Ready nodes --all --timeout=300s

@{apiVersion='v1'; kind='Namespace'; metadata=@{name='acs'}} | ConvertTo-Json | & kubectl apply -f -
if ($LASTEXITCODE -ne 0) { throw 'Cannot create namespace acs.' }

# Short-lived IAM token, suitable for one lab session. Refresh by rerunning this script.
$iamToken = $null
for ($attempt = 1; $attempt -le 3; $attempt++) {
    $iamToken = & yc iam create-token
    if ($LASTEXITCODE -eq 0 -and $iamToken) { break }
    Start-Sleep -Seconds 3
}
if ($LASTEXITCODE -ne 0 -or !$iamToken) { throw 'YC CLI authentication is required.' }
$iamToken = $iamToken.Trim()
$dockerAuth = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("iam:$iamToken"))
$dockerConfig = @{ auths = @{ 'cr.yandex' = @{ auth = $dockerAuth } } } | ConvertTo-Json -Depth 5 -Compress
Set-KubeSecret 'yandex-registry' 'kubernetes.io/dockerconfigjson' @{ '.dockerconfigjson' = $dockerConfig }

if (!(Invoke-Kube get secret acs-secrets -n acs --ignore-not-found -o name)) {
    Set-KubeSecret 'acs-secrets' 'Opaque' @{
        'jwt-access' = New-RandomBase64 48
        'jwt-refresh' = New-RandomBase64 48
        'grafana-password' = New-RandomBase64 24
    }
}
if (!(Invoke-Kube get secret kafka-cluster -n acs --ignore-not-found -o name)) {
    $clusterId = (New-RandomBase64 16).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    Set-KubeSecret 'kafka-cluster' 'Opaque' @{ id = $clusterId }
}

Write-Host 'Installing Postgres Operator (Patroni) and PostgreSQL 16...'
Invoke-Helm repo add postgres-operator https://opensource.zalando.com/postgres-operator/charts/postgres-operator --force-update
Invoke-Helm repo update postgres-operator
Invoke-Helm upgrade --install postgres-operator postgres-operator/postgres-operator --version 1.15.1 --namespace acs --values "$PSScriptRoot/postgres/operator-values.yaml" --wait --timeout 5m
Invoke-Kube wait --for=condition=Established crd/postgresqls.acid.zalan.do --timeout=120s
Invoke-Kube apply -f "$PSScriptRoot/postgres/cluster.yaml"
Invoke-Kube wait '--for=jsonpath={.status.PostgresClusterStatus}=Running' postgresql/acs-postgres -n acs --timeout=600s
# The operator uses StatefulSet OnDelete updates, so wait for its pods directly.
Invoke-Kube wait --for=condition=Ready pod -l 'application=spilo,cluster-name=acs-postgres' -n acs --timeout=600s

Write-Host 'Starting three Kafka KRaft brokers...'
Invoke-Kube apply -f "$PSScriptRoot/kafka/kafka.yaml"
Invoke-Kube rollout status statefulset/kafka -n acs --timeout=600s
foreach ($topic in @('payment.status.updated', 'property.rating.updated')) {
    $deadline = (Get-Date).AddMinutes(4)
    do {
        & kubectl exec -n acs kafka-0 -- /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:9092 --create --if-not-exists --topic $topic --partitions 1 --replication-factor 3 --config min.insync.replicas=2
        if ($LASTEXITCODE -eq 0) { break }
        if ((Get-Date) -gt $deadline) { throw "Could not initialize Kafka topic $topic" }
        Start-Sleep -Seconds 10
    } while ($true)
}

Write-Host 'Deploying application services...'
Invoke-Helm upgrade --install acs-app "$PSScriptRoot/app" --namespace acs --set-string "registry=$registry" --set-string "imageTag=$ImageTag" --wait --timeout 10m

Write-Host 'Deploying the existing monitoring stack...'
$monitor = Join-Path $project 'monitoring'
Set-ConfigMap 'prometheus-config' @("$PSScriptRoot/monitoring/prometheus.yml", "$monitor/prometheus/health-targets.yml", "$monitor/prometheus/rules.yml")
Set-ConfigMap 'blackbox-config' @("$monitor/blackbox/blackbox.yml")
Set-ConfigMap 'loki-config' @("$monitor/loki/loki.yml")
Set-ConfigMap 'alloy-config' @("$PSScriptRoot/monitoring/config.alloy")
Set-ConfigMap 'grafana-datasources' @("$monitor/grafana/provisioning/datasources/monitoring.yml")
Set-ConfigMap 'grafana-provisioning' @("$monitor/grafana/provisioning/dashboards/lab-6.yml")
$dashboard = (Get-Content "$monitor/grafana/dashboards/lab-6.json" -Raw).Replace('job=\"docker\"', 'job=\"kubernetes\"').Replace('Lab 6 - VM and microservices','Lab 7 - Kubernetes and microservices')
$loadDashboard = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'load-testing/dashboard.json'))
@{apiVersion='v1'; kind='ConfigMap'; metadata=@{name='grafana-dashboard'; namespace='acs'}; data=@{'lab-7.json'=$dashboard; 'lab-10.json'=$loadDashboard}} | ConvertTo-Json -Depth 6 -Compress | & kubectl apply -f -
if ($LASTEXITCODE -ne 0) { throw 'Failed to provision Grafana dashboard.' }
Invoke-Kube apply -f "$PSScriptRoot/monitoring/monitoring.yaml"
foreach ($component in @('prometheus', 'blackbox-exporter', 'loki', 'alloy', 'grafana')) {
    Invoke-Kube rollout status "deployment/$component" -n acs --timeout=300s
}
Invoke-Kube rollout status daemonset/node-exporter -n acs --timeout=300s
Invoke-Kube get pods -n acs -o wide
Write-Host 'API base URL:'
& terraform "-chdir=$tfDir" output -raw api_url
if ($LASTEXITCODE -ne 0) { throw 'Could not read API URL.' }
