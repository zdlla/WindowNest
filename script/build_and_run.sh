#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export WINDOW_NEST_APP_PATH="${WINDOW_NEST_APP_PATH:-$PWD/窗匣.app}"
export WINDOW_NEST_BUILD_DIR="${WINDOW_NEST_BUILD_DIR:-$PWD/.build}"
if [[ "${1:-}" != --build-only ]] && /usr/bin/pgrep -x WindowNest >/dev/null 2>&1; then
  echo '请先退出正在使用的窗匣，避免中断文件操作。' >&2
  exit 1
fi
bash build.sh
if [[ "${1:-}" == --build-only ]]; then exit 0; fi
/usr/bin/open "$WINDOW_NEST_APP_PATH"
if [[ "${1:-}" == --verify ]]; then sleep 2; /usr/bin/pgrep -x WindowNest; fi
