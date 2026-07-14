#!/usr/bin/env bash
# vocals.wav -> vocals_16k.wav

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ ! -f "${WORK_DIR}/vocals.wav" ]]; then
  echo "错误: 找不到 ${WORK_DIR}/vocals.wav，请先运行 s3"
  exit 1
fi

ffmpeg -y -hide_banner -loglevel error \
  -i "${WORK_DIR}/vocals.wav" -ac 1 -ar 16000 "${WORK_DIR}/vocals_16k.wav"

echo "完成: ${WORK_DIR}/vocals_16k.wav"
