# Bastion IP (внешний)
output "bastion_ip" {
  value = yandex_compute_instance.bastion.network_interface[0].nat_ip_address
}

# Внутренние IP для Ansible inventory
output "master_private_ip" {
  value = yandex_compute_instance.master.network_interface[0].ip_address
}

output "worker_private_ips" {
  value = yandex_compute_instance.workers[*].network_interface[0].ip_address
}

# Генерация inventory файла
resource "local_file" "ansible_inventory" {
  filename = "../ansible/inventory.yml"
  content = templatefile("${path.module}/inventory.tpl", {
    bastion_ip   = yandex_compute_instance.bastion.network_interface[0].nat_ip_address
    master_ip    = yandex_compute_instance.master.network_interface[0].ip_address
    worker_ips   = yandex_compute_instance.workers[*].network_interface[0].ip_address
  })
  depends_on = [
    yandex_compute_instance.bastion,
    yandex_compute_instance.master,
    yandex_compute_instance.workers
  ]
}