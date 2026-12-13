#!/usr/bin/env bash
# Essai fonctionnel du verrouillage des objets (extension du J4, ADR 0007, avenant du protocole du 13/12) :
#   1. sauvegarde Velero du namespace app de cluster-a vers l'emplacement verrou (bucket velero-verrou) ;
#   2. sauvegarde visible depuis cluster-b (lecture seule) ;
#   3. suppression définitive d'une version d'objet refusée, pour l'utilisateur Velero puis pour l'administrateur,
#      et suppression d'une sauvegarde par Velero sans effet sur les versions verrouillées ;
#   4. restauration sur cluster-b depuis cette sauvegarde, avec le contrôle de cohérence (sinistre à blanc : cluster-a
#      n'est pas détruit, rien n'est ajouté à results/runs.csv).
# Prérequis : make verrou. Écrit une ligne "VERROU ..." de synthèse ; code de retour non nul si un critère échoue.
# Usage : ./scripts/test-verrou.sh
set -euo pipefail
source "$(dirname "$0")/../infra/lib.sh"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
KA="$(kubeconfig cluster-a)"; KB="$(kubeconfig cluster-b)"
VA=(velero --kubeconfig "$KA"); KUA=(kubectl --kubeconfig "$KA"); KUB=(kubectl --kubeconfig "$KB")
# shellcheck disable=SC1091
source "$CONF_DIR/minio.env"; source "$CONF_DIR/velero-minio.env"
NOM="verrou-$(date +%Y%m%d-%H%M%S)"
SAUV=ko; VISIBLE=ko; RM_VELERO=ko; RM_ADMIN=ko; SUPPR=ko; REPRISE=ko

# Comme make demo : le contrôle porte sur toute la table, cluster-a doit donc être cohérent avant l'essai
# (une interruption ou un essai S1-NS laissent un écart de plus de 5 s ; reconstruire cluster-a)
"$REPO/scripts/verify.sh" cluster-a | grep -q 'status=ok' \
  || die "cluster-a incohérent avant l'essai : ./infra/destroy-vm.sh cluster-a && make up && make verrou"

log "1. Sauvegarde $NOM vers l'emplacement verrou"
"${VA[@]}" backup create "$NOM" --storage-location verrou --include-namespaces app --default-volumes-to-fs-backup --wait >/dev/null
phase="$("${KUA[@]}" -n velero get backup "$NOM" -o jsonpath='{.status.phase}')"
info "phase : $phase"; [[ "$phase" == Completed ]] && SAUV=ok

log "2. Sauvegarde visible depuis cluster-b"
visible() { [[ "$("${KUB[@]}" -n velero get backup "$NOM" -o jsonpath='{.status.phase}' 2>/dev/null)" == Completed ]]; }
if wait_for "sauvegarde $NOM invisible depuis cluster-b" visible; then VISIBLE=ok; info "visible depuis cluster-b"; fi

log "3. Suppressions refusées pendant la rétention"
essai_rm() {   # utilisateur mot_de_passe ; renvoie OK si la suppression définitive d'une version est refusée
  {
    printf 'export MC_HOST_t=%q NOM=%q\n' "http://$1:$2@127.0.0.1:9000" "$NOM"
    cat <<'REMOTE'
ligne="$(mc --quiet ls --versions --recursive --json "t/velero-verrou/backups/$NOM/" | head -1)"
cle="$(printf '%s' "$ligne" | python3 -c 'import json,sys; print(json.load(sys.stdin)["key"])')"
vid="$(printf '%s' "$ligne" | python3 -c 'import json,sys; print(json.load(sys.stdin)["versionId"])')"
echo "   objet backups/$NOM/$cle, version $vid"
mc --quiet retention info "t/velero-verrou/backups/$NOM/$cle" --version-id "$vid" | sed 's/^/   /'
if mc --quiet rm --version-id "$vid" --bypass "t/velero-verrou/backups/$NOM/$cle" 2>&1 | sed 's/^/   /'; then
  if mc --quiet stat --version-id "$vid" "t/velero-verrou/backups/$NOM/$cle" >/dev/null 2>&1; then echo REFUSE; else echo SUPPRIME; fi
else echo REFUSE; fi
REMOTE
  } | vm_ssh backup 'bash -s'
}
r="$(essai_rm "$VELERO_ACCESS_KEY" "$VELERO_SECRET_KEY")"; printf '%s\n' "$r" | grep -v '^REFUSE$\|^SUPPRIME$' || true
[[ "$(tail -1 <<<"$r")" == REFUSE ]] && RM_VELERO=ok; info "utilisateur Velero : $(tail -1 <<<"$r")"
r="$(essai_rm "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD")"; printf '%s\n' "$r" | grep -v '^REFUSE$\|^SUPPRIME$' || true
[[ "$(tail -1 <<<"$r")" == REFUSE ]] && RM_ADMIN=ok; info "administrateur : $(tail -1 <<<"$r")"

log "4. Restauration sur cluster-b depuis $NOM (sinistre à blanc)"
"$REPO/scripts/disaster.sh" --dry-run | tail -1 | sed 's/^/   /'
if out="$(RECORD=no "$REPO/scripts/restore.sh" "$NOM" 2>&1)"; then REPRISE=ok; fi
printf '%s\n' "$out" | grep -E '^RESTORE |^ *VERIFY ' | sed 's/^ */   /'

log "5. Suppression de la sauvegarde par Velero : les versions verrouillées restent"
"${VA[@]}" backup delete "$NOM" --confirm >/dev/null
gone() { ! "${KUA[@]}" -n velero get backup "$NOM" >/dev/null 2>&1; }
wait_for "sauvegarde $NOM toujours présente dans Velero" gone
n="$({ printf 'export MC_HOST_local=%q NOM=%q\n' "http://$MINIO_ROOT_USER:$MINIO_ROOT_PASSWORD@127.0.0.1:9000" "$NOM"
       echo 'mc --quiet ls --versions --recursive --json "local/velero-verrou/backups/$NOM/" | grep -vc "\"isDeleteMarker\":true"'; } | vm_ssh backup 'bash -s' || true)"
info "versions encore stockées sous backups/$NOM/ après la suppression par Velero : $n"
(( ${n:-0} > 0 )) && SUPPR=ok

echo "VERROU sauvegarde=$NOM sauvegarde_ok=$SAUV visible_b=$VISIBLE rm_velero_refuse=$RM_VELERO rm_admin_refuse=$RM_ADMIN versions_apres_suppression=$SUPPR reprise_b=$REPRISE"
[[ "$SAUV$VISIBLE$RM_VELERO$RM_ADMIN$SUPPR$REPRISE" == okokokokokok ]]
