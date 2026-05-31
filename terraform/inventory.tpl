all:
  vars:
    ansible_user: ubuntu
    ansible_ssh_private_key_file: /home/ubuntu/.ssh/id_rsa
    ansible_ssh_common_args: '-o StrictHostKeyChecking=no'
    
  children:
    masters:
      hosts:
%{ for idx, ip in master_ips ~}
        master-${idx + 1}:
          ansible_host: ${ip}
%{ endfor ~}
    workers:
      hosts:
%{ for idx, ip in worker_ips ~}
        worker-${idx + 1}:
          ansible_host: ${ip}
%{ endfor ~}
    k8s_cluster:
      children:
        masters:
        workers: