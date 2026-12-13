#!/usr/bin/env python3
"""Analyse des mesures du J4 (docs/mesures/protocole.md, section 9).

Lit results/mesures.csv, écarte les chauffes et les essais invalides, puis calcule par série et par décalage la
médiane, le minimum et le maximum de chaque indicateur. Les essais incohérents sont comptés comme des échecs et
exclus des statistiques. Écrit docs/mesures/resultats.md et deux graphiques SVG (RTO et RPO), sans dépendance.

Usage : python3 scripts/analyse.py [fichier.csv] [dossier_de_sortie]
"""
import csv
import math
import statistics
import sys
from collections import defaultdict
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent
SERIES = ["S1-15", "S1-60", "S2", "S3", "S1-NS", "S2-C", "S3-C"]
COULEURS = {"S1-15": "#2a6fb0", "S1-60": "#7b4fa3", "S2": "#c4721a", "S3": "#2e8b57",
            "S1-NS": "#5a8fc8", "S2-C": "#e0a050", "S3-C": "#6cbf8c"}
NOMS = {"S1-15": "S1, Velero toutes les 15 min", "S1-60": "S1, Velero toutes les heures",
        "S2": "S2, pg_dump", "S3": "S3, WAL-G", "S1-NS": "S1, namespace seul sur A",
        "S2-C": "S2 chiffré", "S3-C": "S3 chiffré"}


def nombre(texte):
    try:
        return float(texte)
    except (TypeError, ValueError):
        return None


def lire(chemin):
    with open(chemin, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def stats(valeurs):
    v = [x for x in valeurs if x is not None]
    if not v:
        return None
    return {"med": statistics.median(v), "min": min(v), "max": max(v), "n": len(v)}


def fmt(s, unite="", chiffres=1):
    """Médiane (minimum à maximum), avec la virgule décimale du reste de la documentation."""
    if s is None:
        return "-"
    if s["n"] == 1 or s["min"] == s["max"]:
        texte = f"{s['med']:.{chiffres}f}{unite}"
    else:
        texte = f"{s['med']:.{chiffres}f}{unite} ({s['min']:.{chiffres}f} à {s['max']:.{chiffres}f})"
    return texte.replace(".", ",")


def main():
    csv_in = Path(sys.argv[1]) if len(sys.argv) > 1 else RACINE / "results" / "mesures.csv"
    sortie = Path(sys.argv[2]) if len(sys.argv) > 2 else RACINE / "docs" / "mesures"
    lignes = lire(csv_in)
    groupes = defaultdict(list)
    invalides = defaultdict(int)
    chauffes = 0
    for r in lignes:
        cle = (r["serie"], int(r["decalage_prevu_s"]))
        if r["chauffe"] == "oui":
            chauffes += 1
        elif r["valide"] != "oui":
            invalides[cle] += 1
        else:
            groupes[cle].append(r)

    cles = sorted(groupes.keys() | invalides.keys(), key=lambda c: (SERIES.index(c[0]), c[1]))
    resume = []
    for cle in cles:
        rows = groupes.get(cle, [])
        bons = [r for r in rows if r["statut_coherence"] == "ok"]
        col = lambda nom, base=bons: [nombre(r[nom]) for r in base]
        resume.append({
            "cle": cle, "essais": len(rows), "incoherents": len(rows) - len(bons), "invalides": invalides.get(cle, 0),
            "rto": stats(col("rto_s")), "ecriture": stats(col("rto_ecriture_s")), "rpo": stats(col("rpo_s")),
            "ecart": stats([nombre(r["rpo_s"]) - nombre(r["decalage_mesure_s"]) for r in bons
                            if nombre(r["rpo_s"]) is not None and nombre(r["decalage_mesure_s"]) is not None]),
            "duree": stats(col("duree_sauvegarde_s")), "taille": stats([(nombre(r["taille_sauvegarde_octets"]) or 0) / 1e6
                                                                       for r in bons if r["taille_sauvegarde_octets"]]),
            "cpu": stats(col("cpu_max_pct")), "lignes": stats(col("lignes_restaurees")),
            "points_rto": [(nombre(r["rto_s"])) for r in bons if nombre(r["rto_s"]) is not None],
            "points_rpo": [(nombre(r["rpo_s"])) for r in bons if nombre(r["rpo_s"]) is not None],
        })

    sortie.mkdir(parents=True, exist_ok=True)
    md = ["# Résultats des mesures du J4", "",
          f"Produit par `scripts/analyse.py` à partir de `results/mesures.csv` : {len(lignes)} lignes, dont {chauffes} chauffes "
          "écartées. Protocole : `protocole.md`. Les essais incohérents sont comptés comme des échecs et exclus des médianes ; "
          "les essais invalides ont été refaits.", "",
          "Valeurs : médiane, puis minimum et maximum entre parenthèses. Durées en secondes, tailles en Mo.", "",
          "## RTO et RPO", "",
          "| Série | Décalage (s) | Essais | Échecs de cohérence | Essais invalides refaits | RTO (s) | 1re écriture sur B (s) | RPO (s) | RPO moins décalage (s) |",
          "|-------|--------------|--------|---------------------|--------------------------|---------|------------------------|---------|------------------------|"]
    for x in resume:
        s, d = x["cle"]
        md.append(f"| {NOMS[s]} | {d} | {x['essais']} | {x['incoherents']} | {x['invalides']} | {fmt(x['rto'])} | "
                  f"{fmt(x['ecriture'])} | {fmt(x['rpo'])} | {fmt(x['ecart'])} |")
    md += ["", "## Sauvegarde et charge", "",
           "| Série | Décalage (s) | Durée de la sauvegarde (s) | Taille (Mo) | CPU maximal de cluster-a (%) | Lignes restaurées |",
           "|-------|--------------|----------------------------|-------------|------------------------------|-------------------|"]
    for x in resume:
        s, d = x["cle"]
        md.append(f"| {NOMS[s]} | {d} | {fmt(x['duree'])} | {fmt(x['taille'], chiffres=0)} | {fmt(x['cpu'], chiffres=0)} | "
                  f"{fmt(x['lignes'], chiffres=0)} |")
    md += ["", "![RTO par série et par décalage](rto.svg)", "", "![RPO par série et par décalage](rpo.svg)", ""]
    (sortie / "resultats.md").write_text("\n".join(md), encoding="utf-8")
    graphique(sortie / "rto.svg", resume, "points_rto", "RTO (s)", "RTO par série et par décalage")
    graphique(sortie / "rpo.svg", resume, "points_rpo", "RPO (s, échelle logarithmique)", "RPO par série et par décalage", log=True)
    print(f"{len(lignes)} lignes lues, {sum(x['essais'] for x in resume)} essais retenus, écrit dans {sortie}")


def graphique(chemin, resume, champ, titre_y, titre, log=False):
    """Nuage de points par groupe (un point par essai), trait pour la médiane."""
    l, h, g, b, d = 900, 440, 70, 90, 20
    maxi = max([p for x in resume for p in x[champ]] + [1.0]) * 1.1
    pas = (l - g - d) / max(len(resume), 1)
    echelle = (lambda v: math.log10(v + 1)) if log else (lambda v: v)
    y = lambda v: h - b - (h - b - 40) * echelle(v) / echelle(maxi)
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {l} {h}" font-family="sans-serif" font-size="12">',
           f'<rect width="{l}" height="{h}" fill="#ffffff"/>',
           f'<text x="{l / 2}" y="24" text-anchor="middle" font-size="15" fill="#222">{titre}</text>',
           f'<text x="16" y="{(h - b) / 2}" transform="rotate(-90 16 {(h - b) / 2})" text-anchor="middle" fill="#444">{titre_y}</text>']
    graduations = [v for v in (0, 1, 10, 100, 1000, 10000) if v <= maxi] if log else [maxi * i / 5 for i in range(6)]
    for v in graduations:
        out.append(f'<line x1="{g}" x2="{l - d}" y1="{y(v)}" y2="{y(v)}" stroke="#e3e3e3"/>')
        out.append(f'<text x="{g - 8}" y="{y(v) + 4}" text-anchor="end" fill="#555">{v:.0f}</text>')
    for k, x in enumerate(resume):
        s, dec = x["cle"]
        cx = g + pas * (k + 0.5)
        pts = x[champ]
        for j, p in enumerate(pts):
            out.append(f'<circle cx="{cx + (j - (len(pts) - 1) / 2) * 9}" cy="{y(p)}" r="4" fill="{COULEURS[s]}" fill-opacity="0.8"/>')
        if pts:
            m = statistics.median(pts)
            out.append(f'<line x1="{cx - pas * 0.3}" x2="{cx + pas * 0.3}" y1="{y(m)}" y2="{y(m)}" stroke="{COULEURS[s]}" stroke-width="2"/>')
        out.append(f'<text x="{cx}" y="{h - b + 18}" text-anchor="middle" fill="#333">{s}</text>')
        out.append(f'<text x="{cx}" y="{h - b + 33}" text-anchor="middle" fill="#666">+{dec} s</text>')
    out.append(f'<line x1="{g}" x2="{g}" y1="40" y2="{h - b}" stroke="#888"/><line x1="{g}" x2="{l - d}" y1="{h - b}" y2="{h - b}" stroke="#888"/>')
    presentes = [s for s in SERIES if any(x["cle"][0] == s for x in resume)]
    for i, s in enumerate(presentes):
        lx, ly = g + 20 + (i % 4) * 205, h - 34 + (i // 4) * 18
        out.append(f'<circle cx="{lx}" cy="{ly - 4}" r="5" fill="{COULEURS[s]}"/>'
                   f'<text x="{lx + 10}" y="{ly}" fill="#333">{NOMS[s]}</text>')
    out.append("</svg>")
    chemin.write_text("\n".join(out), encoding="utf-8")


if __name__ == "__main__":
    main()
