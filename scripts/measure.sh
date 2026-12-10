#!/usr/bin/env bash
# Un essai de mesure du J4 (docs/mesures/protocole.md, section 6) : cluster-a reconstruit, base pré-remplie,
# sauvegarde de la stratégie déclenchée à un instant connu, sinistre au décalage voulu, reprise sur cluster-b,
# résultat ajouté à results/mesures.csv. Tout échec est noté comme essai invalide, avec sa raison.
# Détruit cluster-a (jamais backup). Usage :
#   CONFIRM_DISASTER=yes ./scripts/measure.sh <S1-15|S1-60|S2|S3> <décalage_s> <répétition> <chauffe : oui|non>
# Décalage : secondes après le début de la sauvegarde (S1, S2) ou après la fermeture du segment de WAL (S3).
# Variables : ROWS (1000000 par défaut ; autre valeur = répétition à blanc), MESURES_CSV, MESURES_LOGDIR.
set -Eeuo pipefail
source "$(dirname "$0")/../infra/lib.sh"
REPO="$(cd "$(dirname "$0")/.." && pwd)"

[[ $# -eq 4 ]] || die "usage : $0 <S1-15|S1-60|S2|S3> <décalage_s> <répétition> <chauffe : oui|non>"
SERIE="$1"; OFF="$2"; REP="$3"; CHAUFFE="$4"
case "$SERIE" in S1-15|S1-60|S2|S3) ;; *) die "série inconnue : $SERIE";; esac
[[ "$OFF" =~ ^[0-9]+$ && "$REP" =~ ^[0-9]+$ && "$CHAUFFE" =~ ^(oui|non)$ ]] || die "arguments invalides"
[[ "${CONFIRM_DISASTER:-}" == yes ]] || die "l'essai détruit cluster-a : relancer avec CONFIRM_DISASTER=yes"

ROWS="${ROWS:-1000000}"
CSV="${MESURES_CSV:-$REPO/results/mesures.csv}"
LOGDIR="${MESURES_LOGDIR:-$CACHE_DIR/mesures}"; mkdir -p "$LOGDIR"
ESSAI="$(date +%Y%m%d-%H%M%S)-$SERIE-$OFF-$REP"; ID="${ESSAI,,}"
PREFIX="mesures/$ID"                      # préfixe S3 propre à l'essai
exec > >(tee -a "$LOGDIR/$ESSAI.txt") 2>&1

KA="$(kubeconfig cluster-a)"; KB="$(kubeconfig cluster-b)"
KUA=(kubectl --kubeconfig "$KA"); KUB=(kubectl --kubeconfig "$KB"); VA=(velero --kubeconfig "$KA")
now() { date +%s.%N; }
calc() { awk "BEGIN { printf \"%.3f\", $1 }"; }

VALIDE=oui; RAISON=""; BACKUP_NAME=""; DEC=""; T0=""; T1=""; RTO=""; RTO_W=""; RPO=""; ROWS_B=""
B_DUR=""; B_SIZE=""; CPU_AVG=""; CPU_MAX=""; STATUT=""; LASTVAL=""; REF=""; JOB=""; CPU_PID=""
HEADER="essai,date,serie,decalage_prevu_s,repetition,chauffe,valide,raison,sauvegarde,decalage_mesure_s,t0,t1,rto_s,rto_ecriture_s,rpo_s,lignes_restaurees,duree_sauvegarde_s,taille_sauvegarde_octets,cpu_moyen_pct,cpu_max_pct,statut_coherence,last_value,commit"
ecrire_csv() {
  mkdir -p "$(dirname "$CSV")"; [[ -f "$CSV" ]] || echo "$HEADER" > "$CSV"
  local raison="${RAISON//[,\"]/ }"
  echo "$ESSAI,$(date +%FT%T%z),$SERIE,$OFF,$REP,$CHAUFFE,$VALIDE,$raison,$BACKUP_NAME,$DEC,$T0,$T1,$RTO,$RTO_W,$RPO,$ROWS_B,$B_DUR,$B_SIZE,$CPU_AVG,$CPU_MAX,$STATUT,$LASTVAL,$(git -C "$REPO" rev-parse --short HEAD)" >> "$CSV"
}
ETAPE="initialisation"
invalide() { VALIDE=non; RAISON="$1"; echo "ESSAI INVALIDE : $RAISON"; ecrire_csv; exit 1; }
on_err() { local rc=$? line=$1; trap - ERR; set +e; invalide "échec à l'étape « $ETAPE » (ligne $line, code $rc)"; }
trap 'on_err $LINENO' ERR

log "Essai $ESSAI : série $SERIE, décalage $OFF s, répétition $REP, chauffe $CHAUFFE, $ROWS lignes, commit $(git -C "$REPO" rev-parse --short HEAD)"

ETAPE="conditions de l'hôte"
# Pas de swap en cours : aucune activité de swap (si, so) sur 4 s et moins de 1024 Mo occupés. Quelques Mo restés
# dans le swap sans activité ne gênent pas la mesure.
# Les échanges passagers (le noyau réagrandit son cache disque après une reconstruction) sont attendus : jusqu'à 10 minutes.
swap_calme() {
  read -r SWAP_SI SWAP_SO < <(vmstat 1 5 | awk 'NR>3 {si+=$7; so+=$8} END {print si+0, so+0}')
  SWAP_OCCUPE="$(free -m | awk '/^Swap/ {print $3}')"
  (( SWAP_SI == 0 && SWAP_SO == 0 && SWAP_OCCUPE < 1024 ))
}
fin_calme=$(( SECONDS + 600 ))
until swap_calme; do
  (( SECONDS < fin_calme )) || invalide "swap sur l'hôte pendant 10 min (si=$SWAP_SI so=$SWAP_SO occupé=$SWAP_OCCUPE Mo)"
  info "échanges de swap (si=$SWAP_SI so=$SWAP_SO) : attente du calme"; sleep 10
done
"$REPO/infra/check-host.sh" >/dev/null || invalide "contrôle de l'hôte en échec (infra/check-host.sh)"
info "swap : activité nulle, $SWAP_OCCUPE Mo occupés ; hôte prêt, charge $(cut -d' ' -f1-3 /proc/loadavg)"

# cluster-b propre avant l'essai, hors de la fenêtre chronométrée : l'application laissée par l'essai précédent
# serait sinon supprimée pendant la reprise (15 à 45 s mesurées le 09/12) et compterait dans le RTO.
ETAPE="nettoyage de cluster-b"
"${KUB[@]}" delete namespace app --ignore-not-found --wait=true --timeout="$WAIT_TIMEOUT" >/dev/null
info "cluster-b sans namespace app"

ETAPE="reconstruction de cluster-a"
"$REPO/infra/destroy-vm.sh" cluster-a
make --no-print-directory -C "$REPO" up
"${VA[@]}" schedule pause app-15min >/dev/null     # aucune sauvegarde planifiée pendant l'essai

if [[ "$SERIE" == S2 || "$SERIE" == S3 ]]; then
  ETAPE="outillage S2/S3"
  "$REPO/infra/install-walg.sh" cluster-a; "$REPO/infra/install-walg.sh" cluster-b
  "$REPO/k8s/app/pg-s3-secret.sh" cluster-a "$PREFIX"
  if [[ "$SERIE" == S2 ]]; then
    sed "s|@POSTGRES_VERSION@|$(ver postgres_version)|" "$REPO/k8s/app/pgdump-cronjob.yaml" | "${KUA[@]}" apply -f - >/dev/null
    "${KUA[@]}" -n app patch cronjob pgdump -p '{"spec":{"suspend":true}}' >/dev/null
  else
    "$REPO/k8s/app/archivage-wal.sh" cluster-a
  fi
fi

ETAPE="pré-remplissage et contrôle de cluster-a"
"$REPO/scripts/prefill.sh" "$ROWS"
"$REPO/scripts/verify.sh" cluster-a | grep '^VERIFY' || invalide "contrôle de cohérence de cluster-a en échec avant la sauvegarde"
# shellcheck disable=SC2016
pgq() { "${KUA[@]}" -n app exec -i postgres-0 -c postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -X -At'; }
if [[ "$SERIE" == S3 ]]; then
  [[ "$(pgq <<<"SELECT failed_count FROM pg_stat_archiver")" == 0 ]] || invalide "archivage des WAL en échec avant la sauvegarde de base"
fi

if [[ "$SERIE" == S1-* ]]; then
  ETAPE="redémarrage de Velero sur cluster-b (cache Kopia vidé)"
  "${KUB[@]}" -n velero rollout restart deploy/velero ds/node-agent >/dev/null
  "${KUB[@]}" -n velero rollout status deploy/velero --timeout="$WAIT_TIMEOUT" >/dev/null
  "${KUB[@]}" -n velero rollout status ds/node-agent --timeout="$WAIT_TIMEOUT" >/dev/null
  bsl_b() { [[ "$("${KUB[@]}" -n velero get backupstoragelocation default -o jsonpath='{.status.phase}')" == Available ]]; }
  wait_for "emplacement de sauvegarde de cluster-b non disponible" bsl_b
fi

ETAPE="sauvegarde"
vm_ssh cluster-a 'vmstat -n 1 60' < /dev/null > "$LOGDIR/$ESSAI.vmstat" & CPU_PID=$!
sleep 5
vmstat 1 > "$LOGDIR/$ESSAI.hostvmstat" & HOST_PID=$!      # activité de swap de l'hôte pendant la fenêtre mesurée (audit)
TB="$(now)"; log "T_b = $TB ($(date -u -d "@${TB%.*}" +%FT%TZ))"
case "$SERIE" in
  S1-*)
    BACKUP_NAME="m-$ID"
    "${VA[@]}" backup create "$BACKUP_NAME" --from-schedule app-15min --wait >/dev/null
    B_DUR="$(calc "$(now) - $TB")"
    [[ "$("${KUA[@]}" -n velero get backup "$BACKUP_NAME" -o jsonpath='{.status.phase}')" == Completed ]] || invalide "sauvegarde Velero non terminée"
    B_SIZE="$("${KUA[@]}" -n velero get podvolumebackup -l "velero.io/backup-name=$BACKUP_NAME" -o jsonpath='{.items[*].status.progress.totalBytes}' | awk '{s=0; for(i=1;i<=NF;i++) s+=$i; print s}')"
    visible_b() { [[ "$("${KUB[@]}" -n velero get backup "$BACKUP_NAME" -o jsonpath='{.status.phase}' 2>/dev/null)" == Completed ]]; }
    wait_for "sauvegarde invisible depuis cluster-b" visible_b
    info "sauvegarde visible depuis cluster-b $(calc "$(now) - $TB") s après T_b"
    REF="$TB" ;;
  S2)
    JOB="pgdump-$ID"; BACKUP_NAME="$JOB"
    "${KUA[@]}" -n app create job "$JOB" --from=cronjob/pgdump >/dev/null
    "${KUA[@]}" -n app wait --for=condition=complete "job/$JOB" --timeout="$WAIT_TIMEOUT" >/dev/null
    B_DUR="$(calc "$(now) - $TB")"
    B_SIZE="$("${KUA[@]}" -n app logs "job/$JOB" | sed -n 's/^DUMP .* octets=\([0-9]*\).*/\1/p')"
    REF="$TB" ;;
  S3)
    BACKUP_NAME="$PREFIX"
    # shellcheck disable=SC2016
    "${KUA[@]}" -n app exec postgres-0 -c postgres -- sh -c 'PGHOST=/var/run/postgresql PGUSER="$POSTGRES_USER" PGDATABASE="$POSTGRES_DB" /opt/projet/bin/wal-g backup-push "$PGDATA"' >/dev/null
    B_DUR="$(calc "$(now) - $TB")"
    B_SIZE="$("${KUA[@]}" -n app exec postgres-0 -c postgres -- sh -c '/opt/projet/bin/wal-g backup-list --detail --json' | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(d[-1]["compressed_size"])')"
    # Fermeture et archivage du segment courant : référence des phases (le suivant sera fermé 60 s plus tard)
    avant="$(pgq <<<"SELECT archived_count FROM pg_stat_archiver")"
    pgq <<<"SELECT pg_switch_wal()" >/dev/null
    fin_attente=$(( SECONDS + WAIT_SECONDS ))
    until (( $(pgq <<<"SELECT archived_count FROM pg_stat_archiver") > avant )); do
      (( SECONDS < fin_attente )) || invalide "segment de WAL non archivé après $WAIT_TIMEOUT"
      sleep 0.3
    done
    REF="$(now)"; info "segment fermé et archivé à $REF ; durée de la sauvegarde de base : $B_DUR s" ;;
esac

ETAPE="attente du décalage"
cible="$(calc "$REF + $OFF")"; reste="$(calc "$cible - $(now)")"
awk -v r="$reste" 'BEGIN { exit !(r > 0) }' || invalide "décalage déjà dépassé de $(calc "-1 * $reste") s avant le sinistre"
info "sinistre dans $reste s (T_b ou segment + $OFF s)"; sleep "$reste"

ETAPE="sinistre"
"$REPO/scripts/disaster.sh"
# shellcheck source=/dev/null
source "$CACHE_DIR/last-disaster.env"
T0="$T0_EPOCH"; DEC="$(calc "$T0 - $REF")"

ETAPE="reprise sur cluster-b"
set +e
case "$SERIE" in
  S1-*) out="$(RECORD=no "$REPO/scripts/restore.sh" "$BACKUP_NAME" 2>&1)" ;;
  S2)   out="$("$REPO/scripts/restore-s2.sh" "$JOB" "$PREFIX" 2>&1)" ;;
  S3)   out="$("$REPO/scripts/restore-s3.sh" "$PREFIX" 2>&1)" ;;
esac
set -e
printf '%s\n' "$out" | sed 's/^/   /'
res="$(printf '%s\n' "$out" | grep '^RESTORE ' | tail -1 || true)"
kill "$HOST_PID" 2>/dev/null || true; wait "$HOST_PID" 2>/dev/null || true
info "swap de l'hôte pendant la fenêtre mesurée : $(awk 'NR>3 {si+=$7; so+=$8} END {printf "si=%d so=%d (pages)", si, so}' "$LOGDIR/$ESSAI.hostvmstat")"
# Charge : l'échantillonnage (60 s) peut être coupé par le sinistre (phases courtes de S3) ; il n'est lu qu'ensuite
kill "$CPU_PID" 2>/dev/null || true; wait "$CPU_PID" 2>/dev/null || true
read -r CPU_AVG CPU_MAX < <(awk 'NR>7 {u=100-$15; s+=u; n++; if (u>m) m=u} END {if (n) printf "%.0f %.0f\n", s/n, m; else print " "}' "$LOGDIR/$ESSAI.vmstat") || true
[[ -n "$res" ]] || invalide "reprise sans résultat (voir le journal de l'essai)"
field() { sed -n "s/.* $1=\([^ ]*\).*/\1/p" <<<"$res"; }
T1="$(field t1)"; [[ "$T1" != non_pose ]] || T1=""
RTO="$(field rto_s)"; RPO="$(field rpo_s)"; ROWS_B="$(field rows_restored)"; STATUT="$(field status)"; RTO_W="$(field rto_ecriture_s)"
LASTVAL="$(printf '%s\n' "$out" | sed -n 's/.*last_value=\([0-9]*\).*/\1/p' | tail -1)"
[[ "$STATUT" == ok ]] || RAISON="contrôle de cohérence en échec sur cluster-b (essai conservé comme échec)"
trap - ERR
ecrire_csv
log "Essai $ESSAI enregistré : RTO ${RTO:-aucun} s, RPO ${RPO:-aucun} s, décalage mesuré $DEC s, statut $STATUT"
