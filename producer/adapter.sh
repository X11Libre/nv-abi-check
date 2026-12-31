#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors
set -euo pipefail
exec python3 "$(dirname "$0")/adapter.py" "$@"
