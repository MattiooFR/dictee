#!/bin/bash
# Sans téléchargement. La suite stricte a besoin des caches de tous les modèles.
set -euo pipefail
cd "$(dirname "$0")"
export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1
PYTHON=.venv/bin/python
if [[ ! -x "$PYTHON" ]]; then
  echo "Environnement de développement manquant. Voir README.fr.md." >&2
  exit 1
fi
case "${1:-rapide}" in
  rapide)
    unset DICTEE_TEST_MODELE
    swift test
    "$PYTHON" -m pytest worker/tests -q -c worker/pytest.ini -m 'not lent'
    ;;
  modeles)
    "$PYTHON" worker/tests/conftest.py
    "$PYTHON" - <<'PY'
import sys
sys.path.insert(0, "worker")
from moteur import MODELES, modele_local
absents = []
for nom in MODELES:
    try:
        modele_local(modele=nom)
    except FileNotFoundError:
        absents.append(nom)
if absents:
    sys.exit("Suite stricte bloquée, modèles absents ou incomplets — " + ", ".join(absents))
PY
    "$PYTHON" -m pytest worker/tests -q -c worker/pytest.ini -m lent
    DICTEE_TEST_MODELE=1 swift test --filter 'vraiModeleLocal|vraisModelesSuccessifs|comparaisonReelle'
    ;;
  *) echo "Utiliser ./tester.sh [rapide|modeles]" >&2; exit 2 ;;
esac
