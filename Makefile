#!make

ifneq (,$(wildcard ./.env))
    include .env
    export
else
$(error No se encuentra el fichero .env)
endif

# Número máximo de operaciones concurrentes de Terraform (aprovisionados Ansible en paralelo)
PARALLELISM ?= 10

help: _header
	${info}
	@echo Opciones:
	@echo -----------------------------------------------------
	@echo build
	@echo init / plan / apply / show / output / destroy
	@echo taint resource=[resource_name] / taint-all
	@echo urls
	@echo -----------------------------------------------------
	@echo workspace
	@echo ssh [node=kube-node-0]
	@echo -----------------------------------------------------
	@echo rook-dashboard-password
	@echo grafana-password / headlamp-token / harbor-password
	@echo portainer-token
	@echo -----------------------------------------------------
	@echo restart-haproxy / restart-portainer
	@echo -----------------------------------------------------
	@echo kubenode-status / gateway-status / calico-bird-status / rook-status
	@echo -----------------------------------------------------
	@echo rm-node remove=[node_name] / rm-rook osd=[999]
	@echo -----------------------------------------------------
	@echo clean / clean-tfstate
	@echo nuke-apply
	@echo -----------------------------------------------------

_header:
	@echo ----------
	@echo Kubernetes
	@echo ----------

urls: _header _urls_command

_urls_command:
	${info }
	@echo ---------------------------------------------------
	@echo [Portainer] https://kubernetes.arriaga.eu
	@echo [Headlamp] https://headlamp.arriaga.eu
	@echo [Vault] https://vault.arriaga.eu
	@echo [Grafana] https://grafana.arriaga.eu
	@echo [Rook] https://rook.arriaga.eu
	@echo [Harbor] https://harbor.arriaga.eu
	@echo [MinIO] https://minio.arriaga.eu
	@echo ---------------------------------------------------

build:
	@docker compose build --pull

init:
	@touch private/hosts.txt
	@docker compose run -q --rm terraform-ansible generar_clave.sh
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform init -upgrade

plan:
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform plan

_apply_command:
	@docker compose run -q --rm terraform-ansible time -f "Tiempo total: %E" terraform -chdir=/terraform apply -parallelism=$(PARALLELISM) -auto-approve

apply: _header _apply_command _urls_command

apply-loop:
	@until docker compose run -q --rm terraform-ansible time -f "Tiempo total: %E" terraform -chdir=/terraform apply -parallelism=$(PARALLELISM) -auto-approve; do \
		echo "El comando falló. Reintentando en 30 segundos..."; \
		sleep 30; \
	done

show:
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform show

output:
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform output

destroy:
	@docker compose run -q --rm terraform-ansible time -f "Tiempo total: %E" terraform -chdir=/terraform destroy -auto-approve

resource?=""

taint:
	@if [ -z "$(resource)" ]; then \
		docker compose run -q --rm -e TF_DIR=/terraform terraform-ansible python3 /usr/bin/select_taint.py; \
	else \
		docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint $(resource); \
	fi

taint-all:
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.hosts_local
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.hosts_haproxy
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.hosts_master
	@docker compose run -q --rm terraform-ansible taint_nodes.sh
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_haproxy_upgrade
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_master
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_gateway
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_haproxy
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_headlamp
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_vault
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_portainer
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_rook
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_minio
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_harbor
	@docker compose run -q --rm terraform-ansible terraform -chdir=/terraform taint terraform_data.ansible_extras

workspace:
	@docker compose run -q --rm terraform-ansible

node?="kube-master"

ssh:
	@docker compose run -q --rm terraform-ansible run_ssh.sh $(node)

headlamp-token:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n kube-system create token headlamp-admin --duration=720h'

rook-dashboard-password:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph get secret rook-ceph-dashboard-password -o json | jq -r ".data.password|@base64d"'

grafana-password:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl get secret --namespace grafana grafana-secrets -o jsonpath="{.data.admin-password}" | base64 --decode ; echo'

kubenode-status:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl get nodes'

gateway-status:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl get gatewayclass,gateway -A'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl get httproute -A'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n haproxy-unified-gateway get certificate arriaga-eu-wildcard'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-haproxy' 'systemctl status haproxy --no-pager'

calico-bird-status:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'calicoctl node status'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-haproxy' 'birdc show status'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-haproxy' 'birdc show protocols'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-haproxy' 'birdc show route'

rook-status:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph exec -i deploy/rook-ceph-tools -- ceph status'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph exec -i deploy/rook-ceph-tools -- ceph osd status'

osd?="999"

rm-rook:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph scale deployment rook-ceph-operator --replicas=0'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph exec -i deploy/rook-ceph-tools -- ceph osd out osd.$(osd)'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph exec -i deploy/rook-ceph-tools -- ceph osd crush remove osd.$(osd)'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph exec -i deploy/rook-ceph-tools -- ceph auth del osd.$(osd)'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph delete deployment rook-ceph-osd-$(osd)'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph scale deployment rook-ceph-operator --replicas=1'

remove?="node_name"

rm-node:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl drain $(remove) --delete-emptydir-data --ignore-daemonsets'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl delete node $(remove)'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n rook-ceph exec -i deploy/rook-ceph-tools -- ceph osd crush remove $(remove)'

clean:
	@docker compose down -v --remove-orphans

clean-tfstate:
	@docker compose run -q --rm terraform-ansible /bin/sh -c 'rm -f /terraform/terraform.tfstate*'

nuke-apply: clean build init destroy apply

versions:
	${info }
	@echo '--- Kubernetes ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubelet --version'
	@echo '--- Calico ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'calicoctl version'
	@echo '--- HAProxy ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-haproxy' 'haproxy -v'
	@echo '--- HAProxy Unified Gateway ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'helm list -n haproxy-unified-gateway'
	@echo '--- cert-manager ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'helm list -n cert-manager'
	@echo '--- Rook ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl describe pod -n rook-ceph -l app=rook-ceph-operator | grep Image:'
	@echo '--- Portainer ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'helm show chart portainer/portainer | grep ^appVersion'
	@echo '--- Harbor ---'
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'helm show chart harbor/harbor | grep ^appVersion'

harbor-password:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl get secret --namespace harbor harbor-secrets -o jsonpath="{.data.HARBOR_ADMIN_PASSWORD}" | base64 --decode ; echo'

reboot_cluster:
	@docker compose run -q --rm terraform-ansible reboot_all.sh

portainer-token:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl -n portainer logs deployment/portainer | grep setup_token | cut -f 2 -d "="'

restart-haproxy:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-haproxy' 'systemctl restart haproxy.service'

restart-portainer:
	@docker compose run -q --rm terraform-ansible run_on.sh 'kube-master' 'kubectl rollout restart deployment/portainer -n portainer'
