#!/usr/bin/env bash
# 从 $WORK_DIR/raw.mp4 分离视频与音频
# 输出: video_only.mp4  audio_only.wav（24kHz 单声道）

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ ! -f "${WORK_DIR}/raw.mp4" ]]; then
  echo "错误: 找不到 ${WORK_DIR}/raw.mp4，请先运行 s1"
  exit 1
fi

ffmpeg -y -hide_banner -loglevel error \
  -i "${WORK_DIR}/raw.mp4" -map 0:v:0 -c:v copy -an "${WORK_DIR}/video_only.mp4"

ffmpeg -y -hide_banner -loglevel error \
  -i "${WORK_DIR}/raw.mp4" -map 0:a:0 -vn -ac 1 -ar 24000 "${WORK_DIR}/audio_only.wav"

echo "完成: ${WORK_DIR}/video_only.mp4  ${WORK_DIR}/audio_only.wav"
