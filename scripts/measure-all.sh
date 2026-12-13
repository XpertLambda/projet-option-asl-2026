#!/usr/bin/env bash
# Enchaîne tous les essais du protocole (docs/mesures/protocole.md, sections 3 et 10) en appelant scripts/measure.sh.
# Reprenable : un essai déjà valide dans results/mesures.csv est sauté. Un essai invalide est refait (3 tentatives
# au plus, chacune notée dans le CSV avec sa raison) ; trois essais abandonnés de suite arrêtent la série.
# Détruit cluster-a à chaque essai (jamais backup). Longue durée (environ 6 h) : à lancer détaché, par exemple
#   CONFIRM_DISASTER=yes setsid nohup ./scripts/measure-all.sh > ~/.cache/projet/mesures/mesure-all.txt 2>&1 &
# Usage : CONFIRM_DISASTER=yes ./scripts/measure-all.sh [série ...]     (S1-15 S2 S3 S1-60 par défaut ;
#         extensions : S1-NS S2-C S3-C, à nommer)
set -uo pipefail
source "$(dirname "$0")/../infra/lib.sh"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
CSV="${MESURES_CSV:-$REPO/results/mesures.csv}"
LOGDIR="${MESURES_LOGDIR:-$CACHE_DIR/mesures}"; mkdir -p "$LOGDIR"
[[ "${CONFIRM_DISASTER:-}" == yes ]] || die "la série détruit cluster-a à chaque essai : relancer avec CONFIRM_DISASTER=yes"
SERIES=("$@"); (( ${#SERIES[@]} > 0 )) || SERIES=(S1-15 S2 S3 S1-60)

# Essais : une chauffe écartée par série (sauf S1-60), puis 3 répétitions entrelacées par décalage
plan() {
  local s r o
  for s in "${SERIES[@]}"; do
    case "$s" in
      S1-15) echo "S1-15 450 0 oui"; for r in 1 2 3; do for o in 90 450 810; do echo "S1-15 $o $r non"; done; done ;;
      S2)    echo "S2 90 0 oui";      for r in 1 2 3; do for o in 90 810; do echo "S2 $o $r non"; done; done ;;
      S3)    echo "S3 30 0 oui";      for r in 1 2 3; do for o in 10 30 50; do echo "S3 $o $r non"; done; done ;;
      S1-60) for r in 1 2 3; do echo "S1-60 1800 $r non"; done ;;
      # Extensions (avenant du 13/12) : une chauffe puis 3 répétitions, un seul décalage
      S1-NS|S2-C) echo "$s 90 0 oui"; for r in 1 2 3; do echo "$s 90 $r non"; done ;;
      S3-C)  echo "S3-C 30 0 oui";    for r in 1 2 3; do echo "S3-C 30 $r non"; done ;;
      *) die "série inconnue : $s" ;;
    esac
  done
}
deja_valide() {  # série décalage répétition chauffe
  [[ -f "$CSV" ]] && awk -F, -v s="$1" -v o="$2" -v r="$3" -v c="$4" '$3==s && $4==o && $5==r && $6==c && $7=="oui" {f=1} END {exit !f}' "$CSV"
}

total="$(plan | wc -l)"; n=0; abandons=0; debut=$SECONDS
log "Mesures : $total essais prévus, commit $(git -C "$REPO" rev-parse --short HEAD), résultats dans $CSV"
# La liste des essais passe par le descripteur 3 : un essai (ssh, make) ne peut pas la consommer
while read -r serie off rep chauffe <&3; do
  n=$((n + 1))
  if deja_valide "$serie" "$off" "$rep" "$chauffe"; then echo "[$n/$total] $serie +${off}s rép. $rep : déjà valide, sauté"; continue; fi
  ok=no
  for tentative in 1 2 3; do
    echo "[$n/$total] $(date +%T) $serie +${off}s rép. $rep chauffe $chauffe, tentative $tentative (écoulé $(( (SECONDS - debut) / 60 )) min)"
    if "$REPO/scripts/measure.sh" "$serie" "$off" "$rep" "$chauffe" > /dev/null 2>&1 < /dev/null; then ok=yes; break; fi
    echo "   essai invalide : $(tail -1 "$CSV" | cut -d, -f8)"
  done
  if [[ "$ok" == yes ]]; then abandons=0; echo "   enregistré : $(tail -1 "$CSV" | cut -d, -f3,4,5,13,15,21)"
  else
    abandons=$((abandons + 1)); echo "   ABANDONNÉ après 3 tentatives ($abandons de suite)"
    (( abandons < 3 )) || { echo "TROIS ESSAIS ABANDONNÉS DE SUITE : arrêt"; exit 1; }
  fi
done 3< <(plan)
echo "Terminé à $(date +%T), durée $(( (SECONDS - debut) / 60 )) min"
