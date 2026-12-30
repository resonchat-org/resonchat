#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later

# A successful Flutter compile does not guarantee runtime assets were bundled.
set -euo pipefail
cd "$(dirname "$0")/../app"

for asset in index.html main.dart.wasm sqlite3mc.wasm database_worker.js password_worker.js \
    pkg/omemo_pq_frb{.js,_bg.wasm} \
    vodozemac/vodozemac_bindings_dart{.js,_bg.wasm}; do
  if [[ ! -s "build/web/$asset" ]]; then
    echo "Missing or empty Web build asset: $asset" >&2
    exit 1
  fi
done

for asset in sqlite3mc.wasm database_worker.js password_worker.js vodozemac/vodozemac_bindings_dart{.js,_bg.wasm}; do
  cmp "web/$asset" "build/web/$asset"
done
