#!/usr/bin/env bash
# build.sh — the module, the UI bundle, and a manifest with their hashes.
#
#   ./scripts/build.sh            # everything
#   ./scripts/build.sh --module   # module + manifest only
#
# The module is Nim compiled for wasm32 with clang; see plugin/README.md for the
# flags and why the plugin carries its own C shim.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(python3 -c "import json; print(json.load(open('manifest.json'))['version'])")"
REPO="stauri-dapp-notes"
WASM_NAME="notes.wasm"
UI_NAME="notes-ui.tar.gz"
NIM_FLAGS=(
  c --os:standalone --cpu:wasm32 --noMain -d:release -d:useMalloc --mm:arc --threads:off
  --cc:clang
  --passC:"--target=wasm32-unknown-unknown -nostdlibinc -fno-builtin -I$ROOT/plugin/shim"
  --passL:"--target=wasm32-unknown-unknown -nostdlib -Wl,--no-entry -Wl,--export-memory"
  --passL:"-Wl,--export=note_list -Wl,--export=note_put -Wl,--export=note_remove"
  --passL:"-Wl,--export=message_targets -Wl,--export=message_send"
  --passL:"-Wl,--export=note_export"
)

echo "=== Notes dApp $VERSION ==="

echo "[1/3] module (Nim -> wasm32)"
( cd plugin && nim "${NIM_FLAGS[@]}" --out:"$ROOT/dist/$WASM_NAME" notes.nim )
HASH="$(sha256sum "dist/$WASM_NAME" | cut -d' ' -f1)"
echo "  dist/$WASM_NAME ($(du -h "dist/$WASM_NAME" | cut -f1))"
echo "  sha256: $HASH"

UI_HASH=""
if [[ "${1:-}" != "--module" ]]; then
  echo "[2/3] ui"
  ( cd ui && pnpm install --silent && pnpm --silent build )
  rm -rf dist/ui
  cp -R ui/dist dist/ui
  rm -f "dist/$UI_NAME"
  tar -czf "dist/$UI_NAME" -C dist/ui .
  UI_HASH="$(sha256sum "dist/$UI_NAME" | cut -d' ' -f1)"
  echo "  dist/ui ($(find dist/ui -type f | wc -l) files)"
  echo "  dist/$UI_NAME ($(du -h "dist/$UI_NAME" | cut -f1)), sha256: $UI_HASH"
fi

echo "[3/3] manifest.json"
python3 - "$VERSION" "$HASH" "$UI_HASH" <<'PY'
import json, sys

version, digest, ui_hash = sys.argv[1:4]
path = 'manifest.json'
manifest = json.load(open(path, encoding='utf-8'))
manifest['version'] = version
manifest['wasm'][0]['url'] = (
    f"https://github.com/magnus-redkin/stauri-dapp-notes/releases/download/"
    f"v{version}/notes.wasm"
)
manifest['wasm'][0]['hash'] = digest
if ui_hash:
    manifest['stauri']['ui']['url'] = (
        f"https://github.com/magnus-redkin/stauri-dapp-notes/releases/download/"
        f"v{version}/notes-ui.tar.gz"
    )
    manifest['stauri']['ui']['hash'] = ui_hash
json.dump(manifest, open(path, 'w', encoding='utf-8'), indent=2)
open(path, 'a', encoding='utf-8').write('\n')
print(f"  manifest.json updated for v{version}")
PY

cp manifest.json "dist/notes-manifest.json"
echo "=== done: dist/$WASM_NAME, dist/$UI_NAME, dist/notes-manifest.json"
