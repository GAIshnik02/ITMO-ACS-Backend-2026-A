output "registry_id" {
  description = "Registry for the lab's Docker images"
  value       = yandex_container_registry.lab.id
}

output "registry_url" {
  value = "cr.yandex/${yandex_container_registry.lab.id}"
}

output "node_public_ips" {
  value = { for key, node in yandex_compute_instance.node : key => node.network_interface[0].nat_ip_address }
}

output "bootstrap_ip" {
  description = "SSH address of the first K3s server"
  value       = try(yandex_compute_instance.node["a"].network_interface[0].nat_ip_address, null)
}

output "api_url" {
  description = "Postman base URL after deploying Ingress"
  value       = var.deploy_cluster ? "https://${one(one(yandex_lb_network_load_balancer.api[0].listener).external_address_spec).address}" : null
}
