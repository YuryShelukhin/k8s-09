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

# Данные для образа
data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2204-lts"
}

# ========== VPC NETWORK ==========
resource "yandex_vpc_network" "k8s" {
  name        = "k8s-network"
  description = "Network for Kubernetes cluster"
}

# ========== PUBLIC SUBNET for Bastion ==========
resource "yandex_vpc_subnet" "public" {
  name           = "k8s-public-subnet"
  zone           = var.zone
  network_id     = yandex_vpc_network.k8s.id
  v4_cidr_blocks = ["192.168.10.0/24"]
}

# ========== PRIVATE SUBNET for K8s Cluster ==========
resource "yandex_vpc_subnet" "private" {
  name           = "k8s-private-subnet"
  zone           = var.zone
  network_id     = yandex_vpc_network.k8s.id
  v4_cidr_blocks = ["192.168.30.0/24"]
  route_table_id = yandex_vpc_route_table.nat.id
}

# ========== NAT GATEWAY для выхода в интернет ==========
resource "yandex_vpc_gateway" "nat" {
  name = "k8s-nat-gateway"
  shared_egress_gateway {}
}

# ========== ROUTE TABLE для приватных подсетей ==========
resource "yandex_vpc_route_table" "nat" {
  name       = "k8s-nat-route-table"
  network_id = yandex_vpc_network.k8s.id

  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id        = yandex_vpc_gateway.nat.id
  }
}

# ========== SECURITY GROUPS ==========

# Security Group для Bastion
resource "yandex_vpc_security_group" "bastion" {
  name        = "k8s-bastion-sg"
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

# Security Group для Kubernetes кластера
resource "yandex_vpc_security_group" "k8s" {
  name        = "k8s-cluster-sg"
  description = "Security group for Kubernetes cluster"
  network_id  = yandex_vpc_network.k8s.id

  # Внутренний трафик между нодами
  ingress {
    protocol       = "ANY"
    description    = "Allow internal cluster traffic"
    v4_cidr_blocks = ["192.168.30.0/24"]
    from_port      = 0
    to_port        = 65535
  }

  # SSH из bastion
  ingress {
    protocol       = "TCP"
    description    = "SSH from bastion"
    port           = 22
    v4_cidr_blocks = ["192.168.10.0/24"]
  }

  # API Server
  ingress {
    protocol       = "TCP"
    description    = "K8s API Server from bastion"
    port           = 6443
    v4_cidr_blocks = ["192.168.10.0/24"]
  }

  # Kubelet
  ingress {
    protocol       = "TCP"
    description    = "Kubelet API"
    from_port      = 10250
    to_port        = 10252
    v4_cidr_blocks = ["192.168.30.0/24"]
  }

  # NodePort services
  ingress {
    protocol       = "TCP"
    description    = "NodePort services"
    from_port      = 30000
    to_port        = 32767
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  # etcd
  ingress {
    protocol       = "TCP"
    description    = "etcd client"
    port           = 2379
    v4_cidr_blocks = ["192.168.30.0/24"]
  }

  ingress {
    protocol       = "TCP"
    description    = "etcd peer"
    port           = 2380
    v4_cidr_blocks = ["192.168.30.0/24"]
  }

  egress {
    protocol       = "ANY"
    description    = "Allow all outbound"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# ========== COMPUTE INSTANCES ==========

# Bastion host
resource "yandex_compute_instance" "bastion" {
  name        = "k8s-bastion"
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
    user-data = <<-EOF
      #cloud-config
      package_update: true
      packages:
        - ansible
        - python3-pip
    EOF
  }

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
      "mkdir -p /home/ubuntu/.ssh",
      "chmod 700 /home/ubuntu/.ssh",
      "chmod 600 /home/ubuntu/.ssh/id_rsa",
      "chmod 644 /home/ubuntu/.ssh/id_rsa.pub",
      "cat /home/ubuntu/.ssh/id_rsa.pub >> /home/ubuntu/.ssh/authorized_keys",
      "echo 'SSH key configured successfully'"
    ]

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = file(var.ssh_private_key_path)
      host        = self.network_interface[0].nat_ip_address
    }
  }
}

# Ожидание завершения cloud-init на bastion
resource "null_resource" "wait_for_cloud_init" {
  depends_on = [yandex_compute_instance.bastion]
  
  connection {
    type        = "ssh"
    user        = "ubuntu"
    private_key = file(var.ssh_private_key_path)
    host        = yandex_compute_instance.bastion.network_interface[0].nat_ip_address
  }

  provisioner "remote-exec" {
    inline = [
      "while [ ! -f /var/lib/cloud/instance/boot-finished ]; do echo 'Waiting for cloud-init...'; sleep 5; done",
      "echo 'Cloud-init finished'",
      "ansible --version 2>/dev/null || echo 'Ansible not yet installed'"
    ]
  }
}

# Копирование Ansible файлов на bastion
resource "null_resource" "copy_ansible" {
  depends_on = [null_resource.wait_for_cloud_init]
  
  connection {
    type        = "ssh"
    user        = "ubuntu"
    private_key = file(var.ssh_private_key_path)
    host        = yandex_compute_instance.bastion.network_interface[0].nat_ip_address
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mkdir -p /opt/ansible/playbooks",
      "sudo chown -R ubuntu:ubuntu /opt/ansible",
      "chmod 755 /opt/ansible"
    ]
  }

  provisioner "file" {
    source      = "${path.module}/../ansible/"
    destination = "/opt/ansible/"
  }

  provisioner "remote-exec" {
    inline = [
      "chmod +x /opt/ansible/*.yml 2>/dev/null || true",
      "chmod +x /opt/ansible/playbooks/*.yml 2>/dev/null || true",
      "ls -la /opt/ansible/",
      "echo 'Ansible files copied successfully'"
    ]
  }
}

# Master node
resource "yandex_compute_instance" "master" {
  name        = "k8s-master"
  hostname    = "master"
  platform_id = "standard-v3"
  zone        = var.zone

  resources {
    cores         = var.instances.master.cores
    memory        = var.instances.master.memory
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

# Worker nodes
resource "yandex_compute_instance" "workers" {
  count = var.instances.workers.count

  name        = "${var.instances.workers.name_prefix}-${count.index + 1}"
  hostname    = "worker-${count.index + 1}"
  platform_id = "standard-v3"
  zone        = var.zone

  resources {
    cores         = var.instances.workers.cores
    memory        = var.instances.workers.memory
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

# Генерация inventory файла

# ========== OUTPUTS ==========





