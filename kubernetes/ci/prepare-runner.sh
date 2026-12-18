#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runner_user=acs-runner
runner_home=/home/acs-runner

sudo k3s kubectl apply -f "$script_dir/runner-rbac.yaml"

if ! id "$runner_user" >/dev/null 2>&1; then
  sudo useradd --create-home --shell /bin/bash "$runner_user"
fi

sudo install -d -m 700 -o "$runner_user" -g "$runner_user" "$runner_home/.kube"

# The deployment credential is short-lived and limited to the acs namespace.
ca_data=$(sudo k3s kubectl config view --raw --minify -o 'jsonpath={.clusters[0].cluster.certificate-authority-data}')
token=$(sudo k3s kubectl create token github-deployer -n acs --duration=24h)
test -n "$ca_data"
test -n "$token"

config_file=$(sudo -u "$runner_user" mktemp "$runner_home/.kube/config.XXXXXX")
trap 'sudo rm -f -- "$config_file"' EXIT
sudo -u "$runner_user" tee "$config_file" >/dev/null <<EOF
apiVersion: v1
kind: Config
clusters:
  - name: k3s
    cluster:
      server: https://127.0.0.1:6443
      certificate-authority-data: $ca_data
users:
  - name: github-deployer
    user:
      token: $token
contexts:
  - name: acs
    context:
      cluster: k3s
      user: github-deployer
      namespace: acs
current-context: acs
EOF
unset token

sudo -u "$runner_user" env KUBECONFIG="$config_file" kubectl get deployments -n acs
sudo -u "$runner_user" mv -f -- "$config_file" "$runner_home/.kube/config"
echo "Runner Kubernetes access prepared. Register the GitHub runner as $runner_user."
