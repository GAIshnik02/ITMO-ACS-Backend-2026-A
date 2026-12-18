resource "yandex_lb_target_group" "cluster" {
  count     = var.deploy_cluster ? 1 : 0
  name      = "${var.name_prefix}-nodes"
  region_id = "ru-central1"

  dynamic "target" {
    for_each = yandex_compute_instance.node
    content {
      subnet_id = yandex_vpc_subnet.node[target.key].id
      address   = target.value.network_interface[0].ip_address
    }
  }
}

resource "yandex_lb_network_load_balancer" "api" {
  count = var.deploy_cluster ? 1 : 0
  name  = "${var.name_prefix}-api"

  listener {
    name        = "https"
    port        = 443
    target_port = 30443
    external_address_spec {
      ip_version = "ipv4"
    }
  }

  attached_target_group {
    target_group_id = yandex_lb_target_group.cluster[0].id
    healthcheck {
      name = "ingress-tcp"
      tcp_options {
        port = 30443
      }
    }
  }
}
