#!/usr/bin/env bash
# Extension du J4 (ADR 0007) : second emplacement de sauvegarde Velero "verrou", vers le bucket verrouillé
# velero-verrou (infra/install-minio-verrou.sh). Lecture/écriture sur cluster-a, lecture seule sur cluster-b, comme
# l'emplacement default. Mêmes identifiants que default (Secret cloud-credentials). Idempotent.
# Usage : ./k8s/velero/bsl-verrou.sh <cluster-a|cluster-b> <rw|ro>
set -euo pipefail
source "$(dirname "$0")/../../infra/lib.sh"

[[ $# -eq 2 && ( "$2" == rw || "$2" == ro ) ]] || die "usage : $0 <cluster-a|cluster-b> <rw|ro>"
KC="$(kubeconfig "$1")"; [[ -f "$KC" ]] || die "kubeconfig absent : $KC"
K=(kubectl --kubeconfig "$KC"); V=(velero --kubeconfig "$KC")
access=ReadWrite; [[ "$2" == ro ]] && access=ReadOnly

if "${K[@]}" -n velero get backupstoragelocation verrou >/dev/null 2>&1; then
  "${K[@]}" -n velero patch backupstoragelocation verrou --type merge -p "{\"spec\":{\"accessMode\":\"$access\"}}" >/dev/null
else
  "${V[@]}" backup-location create verrou --provider aws --bucket velero-verrou --access-mode "$access" \
    --config "region=minio,s3ForcePathStyle=true,s3Url=http://$(vm_ip backup):9000" >/dev/null
fi
bsl_ok() { [[ "$("${K[@]}" -n velero get backupstoragelocation verrou -o jsonpath='{.status.phase}' 2>/dev/null || true)" == Available ]]; }
wait_for "emplacement verrou non disponible sur $1" bsl_ok
info "emplacement verrou sur $1 : $access, Available"
