locals {
  nodes = {
    a = { zone = "ru-central1-a", subnet = "10.70.1.0/24", ip = "10.70.1.10" }
    d = { zone = "ru-central1-d", subnet = "10.70.3.0/24", ip = "10.70.3.10" }
    e = { zone = "ru-central1-e", subnet = "10.70.2.0/24", ip = "10.70.2.10" }
  }
  labels       = { project = "itmo-acs", lab = "7" }
  active_nodes = var.deploy_cluster ? local.nodes : {}
}

resource "yandex_container_registry" "lab" {
  name      = "${var.name_prefix}-registry"
  folder_id = var.folder_id
  labels    = local.labels
}

resource "random_password" "k3s_token" {
  count   = var.deploy_cluster ? 1 : 0
  length  = 48
  special = false
}

resource "yandex_vpc_network" "lab" {
  count  = var.deploy_cluster ? 1 : 0
  name   = "${var.name_prefix}-vpc"
  labels = local.labels
}

resource "yandex_vpc_subnet" "node" {
  for_each       = local.active_nodes
  name           = "${var.name_prefix}-${each.key}"
  zone           = each.value.zone
  network_id     = yandex_vpc_network.lab[0].id
  v4_cidr_blocks = [each.value.subnet]
  labels         = local.labels
}

resource "yandex_vpc_security_group" "cluster" {
  count      = var.deploy_cluster ? 1 : 0
  name       = "${var.name_prefix}-k3s"
  network_id = yandex_vpc_network.lab[0].id
  labels     = local.labels

  ingress {
    description       = "K3s API, etcd, VXLAN, kubelet and pod traffic between nodes"
    protocol          = "ANY"
    predefined_target = "self_security_group"
  }

  ingress {
    description    = "SSH administration"
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [var.admin_cidr]
  }

  ingress {
    description    = "Demo HTTPS via NLB (client IP is preserved)"
    protocol       = "TCP"
    port           = 30443
    v4_cidr_blocks = [var.admin_cidr]
  }

  ingress {
    description       = "NLB health checks"
    protocol          = "TCP"
    port              = 30443
    predefined_target = "loadbalancer_healthchecks"
  }

  egress {
    description    = "Image pulls, package updates and outgoing network connections"
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

data "yandex_compute_image" "ubuntu" {
  count  = var.deploy_cluster ? 1 : 0
  family = "ubuntu-2404-lts"
}

resource "yandex_compute_instance" "node" {
  for_each    = local.active_nodes
  name        = "${var.name_prefix}-${each.key}"
  hostname    = "${var.name_prefix}-${each.key}"
  zone        = each.value.zone
  platform_id = "standard-v3"
  labels      = local.labels

  resources {
    cores         = var.node_cores
    memory        = var.node_memory_gb
    core_fraction = var.node_core_fraction
  }

  boot_disk {
    auto_delete = true
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu[0].id
      type     = "network-ssd"
      size     = var.node_disk_gb
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.node[each.key].id
    ip_address         = each.value.ip
    nat                = true
    security_group_ids = [yandex_vpc_security_group.cluster[0].id]
  }

  metadata = {
    user-data = templatefile("${path.module}/cloud-init/k3s.yaml.tftpl", {
      ssh_public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
      node_ip        = each.value.ip
      node_name      = "${var.name_prefix}-${each.key}"
      zone           = each.value.zone
      first_node     = each.key == "a"
      first_ip       = local.nodes.a.ip
      token          = random_password.k3s_token[0].result
      k3s_version    = var.k3s_version
    })
  }
}
