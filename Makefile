# Plateforme de sauvegarde et reprise après sinistre : tout se pilote d'ici.
# Les scripts lisent les versions dans versions.yaml. Voir README.md.
SHELL := /bin/bash
I := ./infra
K := ./k8s

.DEFAULT_GOAL := help
.PHONY: help check network vms k3s minio app velero images prefill mesures analyse up status backup smoke schedule disaster restore demo verrou destroy destroy-all

help:
	@echo "Construction  : make up  (= check network vms minio k3s app velero + planification)"
	@echo "  étapes      : check network vms k3s minio app velero"
	@echo "Cache images  : make images  (garde sur l'hôte les images de cluster-a ; IMAGE_CACHE=no pour s'en passer)"
	@echo "Mesures (J4)  : make mesures CONFIRM_DISASTER=yes  (toute la matrice, environ 6 h) | make analyse"
	@echo "Données       : make prefill [ROWS=1000000]  (vide puis remplit events sur cluster-a, pour les mesures)"
	@echo "État          : make status"
	@echo "Test de fumée : make backup | make smoke"
	@echo "Planification : make schedule  (sauvegarde de cluster-a toutes les 15 min, conservée 72 h)"
	@echo "Destruction   : make destroy      (cluster-a et cluster-b seulement, les sauvegardes restent)"
	@echo "                make destroy-all CONFIRM_DESTROY_BACKUP=yes   (tout, y compris la VM backup)"
	@echo "Sinistre (J3) : make disaster CONFIRM_DISASTER=yes   (détruit cluster-a seulement)"
	@echo "                make restore                           (restaure sur cluster-b, contrôle, RTO/RPO)"
	@echo "                make demo CONFIRM_DISASTER=yes         (le scénario complet)"
	@echo "Extensions J4 : make verrou puis ./scripts/test-verrou.sh  (bucket verrouillé, ADR 0007)"
	@echo "                ./scripts/measure-all.sh S1-NS S2-C S3-C   (namespace seul, sauvegardes chiffrées)"

check:
	@$(I)/check-host.sh

network:
	@$(I)/create-storage.sh
	@$(I)/create-network.sh

# Dimensionnement : voir docs/architecture.md section 5
vms: network
	@$(I)/create-vm.sh backup 1 2048 20 100
	@$(I)/create-vm.sh cluster-a 2 4096 30
	@$(I)/create-vm.sh cluster-b 2 4096 30

k3s:
	@$(I)/install-k3s.sh cluster-a
	@$(I)/install-k3s.sh cluster-b

minio:
	@$(I)/install-minio.sh
	@$(I)/install-minio-pg.sh

app:
	@$(K)/app/deploy.sh cluster-a

velero:
	@$(K)/velero/install-velero.sh cluster-a rw
	@$(K)/velero/install-velero.sh cluster-b ro

mesures:
	@./scripts/measure-all.sh

analyse:
	@python3 scripts/analyse.py

prefill:
	@./scripts/prefill.sh $(ROWS)

images:
	@$(I)/cache-images.sh

up: check
	@start=$$(date +%s); \
	$(MAKE) --no-print-directory vms minio k3s app velero && \
	SCHEDULE_WAIT=no $(K)/velero/schedule.sh && \
	echo "== make up terminé en $$(( $$(date +%s) - start )) s"

status:
	@echo "== VM"; virsh list --all
	@echo "== Adresses"; virsh net-dhcp-leases dr-net 2>/dev/null | awk 'NR>2 && NF {print $$6, $$5}' || true
	@for c in cluster-a cluster-b; do \
	  echo "== $$c"; kubectl --kubeconfig ~/.kube/$$c.yaml get nodes 2>&1 | sed 's/^/   /'; \
	  kubectl --kubeconfig ~/.kube/$$c.yaml -n velero get backupstoragelocation 2>&1 | sed 's/^/   /'; \
	done
	@echo "== Application (cluster-a)"; kubectl --kubeconfig ~/.kube/cluster-a.yaml -n app get pods 2>&1 | sed 's/^/   /'
	@echo "== MinIO"; curl -s -o /dev/null -w "   health: %{http_code}\n" http://192.168.100.30:9000/minio/health/live || true

backup:
	@./scripts/backup.sh

smoke:
	@./scripts/verify-smoke.sh

schedule:
	@$(K)/velero/schedule.sh

disaster:
	@./scripts/disaster.sh

restore:
	@./scripts/restore.sh

demo:
	@./scripts/demo.sh

# Extension du J4 (ADR 0007) : bucket verrouillé et emplacement Velero "verrou" ; essai : ./scripts/test-verrou.sh
verrou:
	@$(I)/install-minio-verrou.sh
	@$(K)/velero/bsl-verrou.sh cluster-a rw
	@$(K)/velero/bsl-verrou.sh cluster-b ro

destroy:
	@$(I)/destroy-vm.sh cluster-a
	@$(I)/destroy-vm.sh cluster-b

destroy-all: destroy
	@$(I)/destroy-vm.sh backup
	@$(I)/destroy-network.sh
