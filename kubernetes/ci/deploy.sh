#!/usr/bin/env bash
set -euo pipefail

: "${REGISTRY_ID:?Set YC_REGISTRY_ID secret}"
: "${REGISTRY_TOKEN:?IAM token was not issued}"
: "${IMAGE_TAG:?Missing commit SHA}"
: "${KUBECONFIG:?Runner kubeconfig is missing}"
test -r "$KUBECONFIG"

registry="cr.yandex/$REGISTRY_ID"
namespace=acs
release=acs-app

kubectl create secret docker-registry yandex-registry -n "$namespace" \
  --docker-server=cr.yandex --docker-username=iam --docker-password="$REGISTRY_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -
unset REGISTRY_TOKEN

helm upgrade "$release" kubernetes/app -n "$namespace" \
  --reset-values --set-string "registry=$registry" --set-string "imageTag=$IMAGE_TAG" \
  -f kubernetes/app/values-hpa.yaml -f kubernetes/app/values-tuned.yaml \
  --atomic --wait --timeout 10m

kubectl get deployments,hpa -n "$namespace"
kubectl get pods -n "$namespace" -o wide

# Wait for Eureka registrations and test a real request through the Gateway.
kubectl port-forward -n "$namespace" service/api-gateway 18080:8080 --address 127.0.0.1 &
forward_pid=$!
trap 'kill "$forward_pid" 2>/dev/null || true' EXIT

for attempt in {1..30}; do
  if curl --silent --fail --max-time 5 --output /dev/null \
    'http://127.0.0.1:18080/api/v1/properties?page=0&size=20'; then
    echo 'Smoke test passed: properties API returned successfully.'
    exit 0
  fi
  sleep 4
done

echo 'Smoke test failed: properties API is unavailable.' >&2
exit 1
