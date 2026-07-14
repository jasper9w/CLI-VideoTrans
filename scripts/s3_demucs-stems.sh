#!/usr/bin/env bash
# demucs 人声/背景分离
# 输出: vocals.wav  background.wav（24kHz 单声道）

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ ! -f "${WORK_DIR}/audio_only.wav" ]]; then
  echo "错误: 找不到 ${WORK_DIR}/audio_only.wav，请先运行 s2"
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# demucs 默认用 torchaudio.save；新版 torchaudio 走 torchcodec，本机不兼容。
# 这里用 soundfile 接管写盘。
run_python - "$tmp" "${WORK_DIR}/audio_only.wav" <<'PY'
import sys
import torchaudio
import soundfile as sf

def _save(uri, src, sample_rate, **kwargs):
    wav = src.detach().cpu().numpy()
    if wav.ndim == 2:
        wav = wav.T
    bits = kwargs.get("bits_per_sample", 16)
    encoding = kwargs.get("encoding", "PCM_S")
    if encoding == "PCM_F" or bits == 32 and encoding == "PCM_F":
        subtype = "FLOAT"
    elif bits == 24:
        subtype = "PCM_24"
    elif bits == 32:
        subtype = "PCM_32"
    else:
        subtype = "PCM_16"
    sf.write(str(uri), wav, int(sample_rate), subtype=subtype)

torchaudio.save = _save

from demucs.separate import main

sys.argv = ["demucs", "--two-stems=vocals", "-o", sys.argv[1], sys.argv[2]]
main()
PY

# demucs 输出目录名为输入文件 stem
stem="$(basename "${WORK_DIR}/audio_only.wav")"
stem="${stem%.*}"

ffmpeg -y -hide_banner -loglevel error \
  -i "${tmp}"/*/"${stem}"/vocals.wav -ac 1 -ar 24000 "${WORK_DIR}/vocals.wav"
ffmpeg -y -hide_banner -loglevel error \
  -i "${tmp}"/*/"${stem}"/no_vocals.wav -ac 1 -ar 24000 "${WORK_DIR}/background.wav"

echo "完成: ${WORK_DIR}/vocals.wav  ${WORK_DIR}/background.wav"
