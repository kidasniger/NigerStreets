#!/usr/bin/env bash
# Exporte Niger Streets en Web (WebAssembly / WebGL 2) dans le dossier web/.
# Prérequis : Godot 4.7.2 (ou GODOT_BIN=/chemin/vers/godot) avec les templates d'export
# de la même version installés (Éditeur → Gérer les modèles d'export).
# Le preset « Web » de export_presets.cfg pointe déjà vers web/index.html.
set -euo pipefail

GODOT_BIN="${GODOT_BIN:-godot}"
cd "$(dirname "$0")/.."

mkdir -p web
touch web/.nojekyll

echo "== Import des ressources =="
"$GODOT_BIN" --headless --path . --import

echo "== Export Web =="
"$GODOT_BIN" --headless --path . --export-release "Web" web/index.html

echo
echo "Build prêt dans web/ :"
ls -lh web
echo
echo "Test local :  python3 -m http.server 8080 --directory web  →  http://localhost:8080/"
echo "En ligne   :  push sur main → GitHub Actions publie web/ sur GitHub Pages"
