param(
    [string]$SshPrivateKeyPath = "$HOME/.ssh/id_ed25519",
    [int]$LocalPort = 16443
)

$ErrorActionPreference = 'Stop'
$project = Split-Path $PSScriptRoot -Parent
$tfDir = Join-Path $project 'terraform'
$server = (& terraform "-chdir=$tfDir" output -raw bootstrap_ip)
if ($LASTEXITCODE -ne 0 -or !$server) { throw 'The K3s VMs have not been created.' }

Write-Host 'Waiting for cloud-init on the first server...'
$deadline = (Get-Date).AddMinutes(5)
do {
    & ssh -i $SshPrivateKeyPath -o ConnectTimeout=10 "ubuntu@$server" 'sudo cloud-init status --wait'
    $sshResult = $LASTEXITCODE
    if ($sshResult -eq 0) { break }
    if ($sshResult -eq 2) {
        # Cloud-init returns 2 for recoverable warnings; verify K3s itself.
        & ssh -i $SshPrivateKeyPath "ubuntu@$server" 'sudo systemctl is-active --quiet k3s && sudo test -s /etc/rancher/k3s/k3s.yaml'
        if ($LASTEXITCODE -eq 0) { break }
    }
    if ($sshResult -ne 255 -or (Get-Date) -gt $deadline) {
        throw 'Cloud-init did not finish successfully. Check the VM logs and SSH access.'
    }
    Start-Sleep -Seconds 5
} while ($true)
$config = & ssh -i $SshPrivateKeyPath "ubuntu@$server" 'sudo cat /etc/rancher/k3s/k3s.yaml'
if ($LASTEXITCODE -ne 0 -or !$config) { throw 'Cannot retrieve the K3s kubeconfig.' }

$content = ($config -join "`n").Replace('https://127.0.0.1:6443', "https://127.0.0.1:$LocalPort")
$configFile = Join-Path $tfDir 'kubeconfig.yaml'
[System.IO.File]::WriteAllText($configFile, $content, [System.Text.UTF8Encoding]::new($false))
Write-Host "Kubeconfig: $configFile"
Write-Host "Keep this terminal open. Kubernetes API is forwarded to 127.0.0.1:$LocalPort."
& ssh -i $SshPrivateKeyPath -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -L "127.0.0.1:${LocalPort}:127.0.0.1:6443" "ubuntu@$server"
if ($LASTEXITCODE -ne 0) { throw 'SSH tunnel stopped with an error.' }
