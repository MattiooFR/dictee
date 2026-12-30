#!/bin/bash
# Chaque version possède son binaire signé, ses scripts et son Python.
set -euo pipefail
umask 077
cd "$(dirname "$0")"

if [[ "${1:-}" == "--retour" ]]; then
  exec /usr/bin/python3 worker/deploiement.py --retour
fi

CONFIG="$HOME/.config/dictee"
VERSIONS="$HOME/Library/Application Support/Dictee/versions"
mkdir -p "$CONFIG" "$VERSIONS"
chmod 700 "$CONFIG" "$VERSIONS"
RACINE="$(mktemp -d "$VERSIONS/version.XXXXXXXX")"
echo "Préparation dans $RACINE"
./build.sh "$RACINE/Dictee.app"
codesign --verify --strict "$RACINE/Dictee.app"
"$RACINE/Dictee.app/Contents/MacOS/Dictee" --aide >/dev/null

mkdir "$RACINE/worker"
cp worker/*.py worker/requirements.lock worker/paquets-macos-arm64-py311.json "$RACINE/worker/"
cp -R worker/lib "$RACINE/worker/"
uv venv --python 3.11 "$RACINE/.venv"
PYTHON="$RACINE/.venv/bin/python"
uv pip sync --python "$PYTHON" "$RACINE/worker/requirements.lock"
"$PYTHON" "$RACINE/worker/integrite.py"
"$PYTHON" "$RACINE/worker/installer_modele.py" "$@"
if [ ! -f "$CONFIG/vocabulaire.txt" ]; then
  cp worker/vocabulaire-defaut.txt "$CONFIG/vocabulaire.txt"
fi
chmod 600 "$CONFIG/vocabulaire.txt"
"$PYTHON" "$RACINE/worker/deploiement.py"

cat <<'FIN'
Dictée est installée. Dans Réglages → Confidentialité et sécurité, autorise
le micro, la surveillance des entrées et l’accessibilité pour la nouvelle app.
Le menu micro indique les droits manquants et la vérification reprend automatiquement.
Journal local dans ~/.config/dictee/dictee.log
Retour à la version précédente avec ./install.sh --retour
FIN
