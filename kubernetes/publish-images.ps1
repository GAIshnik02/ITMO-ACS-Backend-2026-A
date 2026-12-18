param(
    [ValidatePattern('^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$')]
    [string]$ImageTag = 'lab-7'
)

$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$registry = (& terraform "-chdir=$project/terraform" output -raw registry_url)
if ($LASTEXITCODE -ne 0 -or !$registry) { throw 'Create the registry using Terraform first.' }

# Yandex CLI credential helper obtains fresh tokens during pushes.
& yc container registry configure-docker
if ($LASTEXITCODE -ne 0) { throw 'Yandex Docker authentication failed.' }

$services = @('eureka-server', 'api-gateway', 'auth-service', 'property-service', 'booking-service', 'payment-service', 'chat-service', 'reviews-service')
Push-Location $project
try {
    foreach ($service in $services) {
        $image = "${registry}/${service}:${ImageTag}"
        Write-Host "Building and publishing $image"
        & docker buildx build --platform linux/amd64 --build-arg "SERVICE=$service" --tag $image --push .
        if ($LASTEXITCODE -ne 0) { throw "Docker build/push failed for $service" }
    }
} finally {
    Pop-Location
}
