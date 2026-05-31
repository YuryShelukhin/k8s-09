terraform {
  required_version = ">= 1.0.0"
  
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "~> 0.110"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}

provider "yandex" {
  token     = var.yc_token
  cloud_id  = var.cloud_id
  folder_id = var.folder_id
  zone      = var.zone
}

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2204-lts"
}

# ========== VPC NETWORK ==========
resource "yandex_vpc_network" "k8s" {
  name        = "k8s-ha-network"
  description = "HA Network for Kubernetes cluster"
}

# ========== PUBLIC SUBNET for Bastion ==========
resource "yandex_vpc_subnet" "public" {
  name           = "k8s-ha-public-subnet"
  zone           = var.zone
  network_id     = yandex_vpc_network.k8s.id
  v4_cidr_blocks = ["192.168.10.0/24"]
}

# ========== PRIVATE SUBNET for K8s Cluster ==========
resource "yandex_vpc_subnet" "private" {
  name           = "k8s-ha-private-subnet"
  zone           = var.zone
  network_id     = yandex_vpc_network.k8s.id
  v4_cidr_blocks = ["192.168.30.0/24"]
  route_table_id = yandex_vpc_route_table.nat.id
}

# ========== NAT GATEWAY ==========
resource "yandex_vpc_gateway" "nat" {
  name = "k8s-ha-nat-gateway"
  shared_egress_gateway {}
}

# ========== ROUTE TABLE ==========
resource "yandex_vpc_route_table" "nat" {
  name       = "k8s-ha-nat-route-table"
  network_id = yandex_vpc_network.k8s.id

  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id        = yandex_vpc_gateway.nat.id
  }
}

# ========== SECURITY GROUPS ==========

resource "yandex_vpc_security_group" "bastion" {
  name        = "k8s-ha-bastion-sg"
  description = "Security group for bastion host"
  network_id  = yandex_vpc_network.k8s.id

  ingress {
    protocol       = "TCP"
    description    = "SSH from anywhere"
    port           = 22
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    protocol       = "ANY"
    description    = "Allow all outbound"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "k8s" {
  name        = "k8s-ha-cluster-sg"
  description = "Security group for HA Kubernetes cluster"
  network_id  = yandex_vpc_network.k8s.id

  ingress {
    protocol       = "ANY"
    description    = "Allow internal cluster traffic"
    v4_cidr_blocks = ["192.168.30.0/24"]
    from_port      = 0
    to_port        = 65535
  }

  ingress {
    protocol       = "TCP"
    description    = "SSH from bastion"
    port           = 22
    v4_cidr_blocks = ["192.168.10.0/24"]
  }

  ingress {
    protocol       = "TCP"
    description    = "K8s API Server"
    port           = 6443
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    protocol          = "TCP"
    description       = "NLB health checks for API"
    port              = 6443
    predefined_target = "loadbalancer_healthchecks"
  }

  ingress {
    protocol       = "TCP"
    description    = "etcd peer"
    port           = 2380
    v4_cidr_blocks = ["192.168.30.0/24"]
  }

  ingress {
    protocol       = "TCP"
    description    = "etcd client"
    port           = 2379
    v4_cidr_blocks = ["192.168.30.0/24"]
  }

  ingress {
    protocol       = "TCP"
    description    = "Kubelet API"
    from_port      = 10250
    to_port        = 10252
    v4_cidr_blocks = ["192.168.30.0/24"]
  }

  ingress {
    protocol       = "TCP"
    description    = "NodePort services"
    from_port      = 30000
    to_port        = 32767
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    protocol       = "ANY"
    description    = "Allow all outbound"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# ========== BASTION HOST ==========
resource "yandex_compute_instance" "bastion" {
  name        = "k8s-ha-bastion"
  hostname    = "bastion"
  platform_id = "standard-v3"
  zone        = var.zone

  resources {
    cores         = 2
    memory        = 4
    core_fraction = 20
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 30
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.public.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.bastion.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
  }

   # ========== ПРОВИЖИОНЕРЫ ДЛЯ КОПИРОВАНИЯ ФАЙЛОВ ==========
  
  # Копирование SSH ключа на bastion
  provisioner "file" {
    source      = var.ssh_private_key_path
    destination = "/home/ubuntu/.ssh/id_rsa"

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }

  # Копирование публичного ключа
  provisioner "file" {
    source      = var.ssh_public_key_path
    destination = "/home/ubuntu/.ssh/id_rsa.pub"

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }

  # Установка прав на ключи
  provisioner "remote-exec" {
    inline = [
      "chmod 700 /home/ubuntu/.ssh",
      "chmod 600 /home/ubuntu/.ssh/id_rsa",
      "chmod 644 /home/ubuntu/.ssh/id_rsa.pub",
      "cat /home/ubuntu/.ssh/id_rsa.pub >> /home/ubuntu/.ssh/authorized_keys"
    ]

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }

  # Ожидание завершения cloud-init
  provisioner "remote-exec" {
    inline = [
      "while [ ! -f /var/lib/cloud/instance/boot-finished ]; do echo 'Waiting for cloud-init...'; sleep 5; done",
      "echo 'Cloud-init finished'"
    ]

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }

  # Создание директории /opt/ansible с правильными правами
  provisioner "remote-exec" {
    inline = [
      "sudo mkdir -p /opt/ansible/playbooks",
      "sudo chown -R ubuntu:ubuntu /opt/ansible",
      "chmod 755 /opt/ansible"
    ]

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }


  # Копирование Ansible файлов
  provisioner "file" {
    source      = "${path.module}/../ansible"
    destination = "/opt/"

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }

  # Установка прав на Ansible файлы
  provisioner "remote-exec" {
    inline = [
      "sudo chown -R ubuntu:ubuntu /opt/ansible",
      "chmod +x /opt/ansible/playbooks/*.yml",
      "ls -la /opt/ansible/"
    ]

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }
}

# ========== MASTER NODES ==========
resource "yandex_compute_instance" "masters" {
  count = 3

  name        = "k8s-master-${count.index + 1}"
  hostname    = "master-${count.index + 1}"
  platform_id = "standard-v3"
  zone        = var.zone

  resources {
    cores         = var.master_config.cores
    memory        = var.master_config.memory
    core_fraction = 100
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 50
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.private.id
    nat                = false
    security_group_ids = [yandex_vpc_security_group.k8s.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
  }
}

# ========== WORKER NODES ==========
resource "yandex_compute_instance" "workers" {
  count = var.worker_count

  name        = "k8s-worker-${count.index + 1}"
  hostname    = "worker-${count.index + 1}"
  platform_id = "standard-v3"
  zone        = var.zone

  resources {
    cores         = var.worker_config.cores
    memory        = var.worker_config.memory
    core_fraction = 100
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 50
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.private.id
    nat                = false
    security_group_ids = [yandex_vpc_security_group.k8s.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
  }
}

# ========== INTERNAL NLB FOR K8S API VIP ==========
# Keepalived VIP не работает в Yandex VPC (SDN не маршрутизирует floating IP).
# Используем internal NLB — допустимый «другой способ» из задания 2*.

resource "yandex_lb_target_group" "k8s_masters" {
  name = "k8s-ha-masters"

  dynamic "target" {
    for_each = yandex_compute_instance.masters
    content {
      address   = target.value.network_interface[0].ip_address
      subnet_id = yandex_vpc_subnet.private.id
    }
  }
}

resource "yandex_lb_network_load_balancer" "k8s_api" {
  name = "k8s-ha-api"
  type = "internal"

  listener {
    name = "k8s-api"
    port = 6443
    internal_address_spec {
      subnet_id = yandex_vpc_subnet.private.id
      address   = "192.168.30.100"
    }
  }

  attached_target_group {
    target_group_id = yandex_lb_target_group.k8s_masters.id

    healthcheck {
      name = "tcp6443"
      tcp_options {
        port = 6443
      }
    }
  }

  depends_on = [yandex_compute_instance.masters]
}

# ========== ANSIBLE INVENTORY ==========

resource "local_file" "ansible_inventory" {
  filename = "${path.module}/../ansible/inventory.yml"
  content = templatefile("${path.module}/inventory.tpl", {
    master_ips = yandex_compute_instance.masters[*].network_interface[0].ip_address
    worker_ips = yandex_compute_instance.workers[*].network_interface[0].ip_address
  })
  depends_on = [
    yandex_compute_instance.masters,
    yandex_compute_instance.workers
  ]
}

# ========== OUTPUTS ==========

output "bastion_ip" {
  value = yandex_compute_instance.bastion.network_interface[0].nat_ip_address
}

output "master_ips" {
  value = yandex_compute_instance.masters[*].network_interface[0].ip_address
}

output "worker_ips" {
  value = yandex_compute_instance.workers[*].network_interface[0].ip_address
}

output "virtual_ip" {
  value = "192.168.30.100"
}