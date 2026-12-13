# shellcheck shell=bash
# Fin commune des reprises S2 et S3 sur cluster-b (chargée par restore-s2.sh et restore-s3.sh, pas lancée seule).
# Même logique que scripts/restore.sh : l'écrivain est à 0 réplique, contrôle de cohérence (verify.sh --t0), t1 posé
# seulement si le contrôle réussit, puis écrivain remis à 1 et première nouvelle écriture relevée.
# Variables attendues : K (kubectl du cluster de reprise), T0_EPOCH, LAST_EPOCH ; CIBLE : cluster de reprise
# (cluster-b par défaut, cluster-a pour la restauration d'un namespace) ; argument : libellé de la sauvegarde.

awk_calc() { awk "BEGIN { printf \"%.3f\", $1 }"; }

finir_reprise() {
  local label="$1" out vrc vline seq rto="" rto_w="" t1="" status=incoherent rpo=""
  local rows max_ts max_epoch max_id
  info "écrivain à 0 réplique pendant le contrôle"
  # shellcheck disable=SC2016  # variables développées dans le pod
  if seq="$("${K[@]}" -n app exec -i postgres-0 -c postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -X -At -F "|"' \
      <<<"SELECT last_value, is_called FROM events_id_seq" 2>/dev/null)" && [[ -n "$seq" ]]; then
    info "events_id_seq après restauration : last_value=${seq%%|*} is_called=${seq##*|}"
  else
    info "events_id_seq après restauration : lecture impossible"
  fi
  set +e
  out="$("$(dirname "$0")/verify.sh" "${CIBLE:-cluster-b}" --t0 "$T0_EPOCH" 2>&1)"; vrc=$?
  set -e
  printf '%s\n' "$out" | sed 's/^/   /'
  vline="$(printf '%s\n' "$out" | grep '^VERIFY ' | tail -1 || true)"
  field() { sed -n "s/.* $1=\([^ ]*\).*/\1/p" <<<"$vline"; }
  rows="$(field count)"; max_ts="$(field max_ts)"; max_epoch="$(field max_epoch)"; max_id="$(field max_id)"
  [[ -z "$max_epoch" ]] || rpo="$(awk_calc "$LAST_EPOCH - $max_epoch")"
  if (( vrc == 0 )) && [[ "$(field status)" == ok ]]; then
    t1="$(date +%s.%N)"; rto="$(awk_calc "$t1 - $T0_EPOCH")"; status=ok
    "${K[@]}" -n app scale deployment/writer --replicas=1 >/dev/null
    info "contrôle réussi : t1 posé, écrivain remis à 1 réplique"
    new_row() {
      # shellcheck disable=SC2016
      [[ "$("${K[@]}" -n app exec -i postgres-0 -c postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -X -At' \
        <<<"SELECT EXISTS (SELECT 1 FROM events WHERE id > $max_id)" 2>/dev/null)" == t ]]
    }
    local end=$(( SECONDS + WAIT_SECONDS ))
    until new_row; do (( SECONDS < end )) || break; sleep 0.5; done
    if new_row; then rto_w="$(awk_calc "$(date +%s.%N) - $T0_EPOCH")"; info "première nouvelle écriture sur ${CIBLE:-cluster-b} : $rto_w s après t0"
    else info "aucune nouvelle écriture sur ${CIBLE:-cluster-b} après $WAIT_TIMEOUT"; fi
  else
    info "contrôle échoué : t1 non posé, écrivain laissé à 0 réplique, essai noté incohérent"
  fi
  echo "RESTORE backup=$label t0=$T0_EPOCH t1=${t1:-non_pose} rto_s=${rto} rpo_s=${rpo} rows_restored=${rows:-} max_ts=${max_ts:-} status=$status rto_ecriture_s=${rto_w}"
  [[ "$status" == ok ]]
}

# Namespace app de cluster-b supprimé s'il existe (reste d'un essai précédent)
nettoyer_app_b() {
  if "${K[@]}" get namespace app >/dev/null 2>&1; then
    info "namespace app déjà présent sur cluster-b : suppression"
    "${K[@]}" delete namespace app --wait=true --timeout="$WAIT_TIMEOUT" >/dev/null
  fi
}
