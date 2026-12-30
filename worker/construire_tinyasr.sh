#!/bin/bash
# Recompile worker/lib/libtinyasr.dylib depuis le dépôt officiel, à un commit figé.
# Inutile pour installer Dictée : la bibliothèque est fournie. Sert à la vérifier
# ou à la mettre à jour (reporter alors l'empreinte dans moteur_tinyasr.py).
set -euo pipefail
cd "$(dirname "$0")"
COMMIT="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"
DOSSIER="$(mktemp -d "${TMPDIR:-/tmp}/dictee-tinyasr.XXXXXXXX")"
trap 'rm -rf "$DOSSIER"' EXIT

# Sans les modèles des 75 langues (environ 2 Go), inutiles à la compilation.
git -C "$DOSSIER" init -q
git -C "$DOSSIER" remote add origin https://github.com/dkaraush/tinyasr.git
git -C "$DOSSIER" sparse-checkout set --no-cone '/src/' '/include/' '/Cargo.toml' '/LICENSE'
git -C "$DOSSIER" fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
git -C "$DOSSIER" checkout -q FETCH_HEAD

# L'allègement automatique de cargo aligne mal le fichier : macOS 27 refuse de le charger.
(cd "$DOSSIER" && MACOSX_DEPLOYMENT_TARGET=14.0 CARGO_PROFILE_RELEASE_STRIP=none \
  RUSTFLAGS="--remap-path-prefix=$DOSSIER=tinyasr --remap-path-prefix=$HOME=~" \
  cargo rustc --release --lib --features c-api --crate-type cdylib \
    --target aarch64-apple-darwin -- -C link-arg=-Wl,-install_name,@rpath/libtinyasr.dylib -C link-arg=-Wl,-x)
mkdir -p lib
cp "$DOSSIER/target/aarch64-apple-darwin/release/libtinyasr.dylib" lib/
cp "$DOSSIER/LICENSE" lib/LICENCE-tinyasr.txt
/usr/bin/python3 -c 'import ctypes; ctypes.CDLL("lib/libtinyasr.dylib").tinyasr_version()'
shasum -a 256 lib/libtinyasr.dylib
