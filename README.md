# Домашнее задание к занятию «Установка Kubernetes». Шелухин Ю.

### Цель задания

Установить кластер K8s.

### Чеклист готовности к домашнему заданию

1. Развёрнутые ВМ с ОС Ubuntu 20.04-lts.


### Инструменты и дополнительные материалы, которые пригодятся для выполнения задания

1. [Инструкция по установке kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/).
2. [Документация kubespray](https://kubespray.io/).

-----

### Задание 1. Установить кластер k8s с 1 master node

1. Подготовка работы кластера из 5 нод: 1 мастер и 4 рабочие ноды.
2. В качестве CRI — containerd.
3. Запуск etcd производить на мастере.
4. Способ установки выбрать самостоятельно.


# Решение 1.
Развернем инфрастпуктуру с помощью terraform.

 <<img src = "img/1-1.png" width = 60%> 


Зайдем на бастион
`ssh -i ../secrets/ssh-key ubuntu@93.77.182.4`
запустим скопированный с хоста плейбук
`cd /opt/ansible`
`ansible-playbook -i inventory.yml site.yml -v`

Далее инициализируем матер ноду и создадим токен
`sudo kubeadm init --pod-network-cidr=10.244.0.0/16 --ignore-preflight-errors=ALL`
`mkdir -p $HOME/.kube`
`sudo cp -i /etc/kubernetes/admin.conf $HOME/.kube/config`
`sudo chown $(id -u):$(id -g) $HOME/.kube/config`
`kubectl apply -f https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml`
`kubeadm token create --print-join-command > /tmp/join-command.sh`

Сохраним вывод токена.

`kubeadm join 192.168.30.36:6443 --token 1cfdin.3n59pneg63olmefx --discovery-token-ca-cert-hash sha256:09709c384b3daeabe38161ce07de809f8649e09b941586de2d2c0ffeb550ec9a`

Выполним join на всех нодах.
```
for ip in 192.168.30.22 192.168.30.4 192.168.30.27 192.168.30.17; do
  echo "Joining worker $ip..."
  ssh -o StrictHostKeyChecking=no ubuntu@$ip "sudo $JOIN_CMD"
done
```

После присоединения нод проверим статусы.
`kubectl get nodes`

 <<img src = "img/1-2.png" width = 60%> 



## Дополнительные задания (со звёздочкой)

**Настоятельно рекомендуем выполнять все задания под звёздочкой.** Их выполнение поможет глубже разобраться в материале.   
Задания под звёздочкой необязательные к выполнению и не повлияют на получение зачёта по этому домашнему заданию. 

------


### Задание 2*. Установить HA кластер

1. Установить кластер в режиме HA.
2. Использовать нечётное количество Master-node.
3. Для cluster ip использовать keepalived или другой способ.

# Решение 2.
Доработает main.tf, создав 3 мастер ноды.

В процессе....


### Правила приёма работы

1. Домашняя работа оформляется в своем Git-репозитории в файле README.md. Выполненное домашнее задание пришлите ссылкой на .md-файл в вашем репозитории.
2. Файл README.md должен содержать скриншоты вывода необходимых команд `kubectl get nodes`, а также скриншоты результатов.
3. Репозиторий должен содержать тексты манифестов или ссылки на них в файле README.md.