#!/usr/bin/env bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later

set -euo pipefail
exec python3 "$(dirname "$0")/generate_screenshots.py"
