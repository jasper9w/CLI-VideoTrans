#!/usr/bin/env bash
# 准备 raw.mp4：支持 YouTube URL 或本地视频路径
# 环境: WORK_DIR  MODELS_DIR
# 用法: s1_prepare_raw.sh <YouTube_URL|本地视频路径>
# 输出: $WORK_DIR/raw.mp4

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ $# -lt 1 ]]; then
  echo "用法: $0 <YouTube_URL|本地视频路径>"
  exit 1
fi

INPUT="$1"
OUT="${WORK_DIR}/raw.mp4"

mkdir -p "${WORK_DIR}"

if [[ -f "${INPUT}" ]]; then
  # 本地文件：转封装为 mp4（尽量流复制，失败再转码视频流）
  INPUT_ABS="$(cd "$(dirname "${INPUT}")" && pwd)/$(basename "${INPUT}")"
  echo "本地视频 -> ${OUT}"
  if ffmpeg -y -hide_banner -loglevel error -i "${INPUT_ABS}" -c copy -an -f null - 2>/dev/null; then
    :
  fi
  # 保留音视频，统一到 raw.mp4
  if ! ffmpeg -y -hide_banner -loglevel error -i "${INPUT_ABS}" -c copy "${OUT}" 2>/dev/null; then
    ffmpeg -y -hide_banner -loglevel error -i "${INPUT_ABS}" \
      -c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p \
      -c:a aac -b:a 128k \
      "${OUT}"
  fi
else
  echo "下载 YouTube -> ${OUT}"
  uv run --project "${ROOT}" yt-dlp \
    -f "bestvideo[height<=480][ext=mp4]+bestaudio[ext=m4a]/best[height<=480][ext=mp4]/best[height<=480]" \
    --merge-output-format mp4 \
    -o "${OUT}" \
    --force-overwrites \
    "${INPUT}"
fi

echo "完成: ${OUT}"
