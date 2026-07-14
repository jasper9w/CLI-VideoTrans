#!/usr/bin/env bash
# VAD 全时间轴切分（含 sil）；≤1s 人声 has_speech=0
# 输出: $WORK_DIR/segments/

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

for f in video_only.mp4 vocals.wav background.wav vocals_16k.wav; do
  if [[ ! -f "${WORK_DIR}/${f}" ]]; then
    echo "错误: 找不到 ${WORK_DIR}/${f}，请先跑完 s1–s4"
    exit 1
  fi
done

if [[ ! -f "${MODELS_DIR}/silero_vad.onnx" ]]; then
  echo "错误: 找不到 ${MODELS_DIR}/silero_vad.onnx"
  exit 1
fi

rm -rf "${WORK_DIR}/segments"
mkdir -p "${WORK_DIR}/segments"

export WORK_DIR MODELS_DIR
run_python - <<'PY'
import csv
import os
import subprocess
from pathlib import Path

import numpy as np
import sherpa_onnx
import soundfile as sf

SR16 = 16000
SR24 = 24000
root = Path(os.environ["WORK_DIR"])
models = Path(os.environ["MODELS_DIR"])
out_root = root / "segments"

v16, sr16 = sf.read(str(root / "vocals_16k.wav"), always_2d=True, dtype="float32")
v16 = np.ascontiguousarray(v16[:, 0])
if sr16 != SR16:
    raise SystemExit(f"vocals_16k 期望 {SR16}Hz, 实际 {sr16}")

vocals, sr_v = sf.read(str(root / "vocals.wav"), always_2d=True, dtype="float32")
vocals = np.ascontiguousarray(vocals[:, 0])
if sr_v != SR24:
    raise SystemExit(f"vocals 期望 {SR24}Hz, 实际 {sr_v}")

bg, sr_b = sf.read(str(root / "background.wav"), always_2d=True, dtype="float32")
bg = np.ascontiguousarray(bg[:, 0])
if sr_b != SR24:
    raise SystemExit(f"background 期望 {SR24}Hz, 实际 {sr_b}")

total_16 = len(v16)
total_sec = total_16 / SR16
n24 = int(round(total_sec * SR24))
vocals = vocals[:n24] if len(vocals) >= n24 else np.pad(vocals, (0, n24 - len(vocals)))
bg = bg[:n24] if len(bg) >= n24 else np.pad(bg, (0, n24 - len(bg)))

config = sherpa_onnx.VadModelConfig()
config.silero_vad.model = str(models / "silero_vad.onnx")
config.silero_vad.threshold = 0.5
config.silero_vad.min_silence_duration = 0.25
config.silero_vad.min_speech_duration = 0.25
config.silero_vad.max_speech_duration = 5
config.sample_rate = SR16
window_size = config.silero_vad.window_size
vad = sherpa_onnx.VoiceActivityDetector(config, buffer_size_in_seconds=30)

speech = []

def drain():
    while not vad.empty():
        front = vad.front
        seg = np.array(front.samples, dtype=np.float32)
        start = int(front.start)
        vad.pop()
        if seg.size == 0:
            continue
        speech.append((start, start + len(seg)))

buf = v16
while len(buf) > window_size:
    vad.accept_waveform(buf[:window_size])
    buf = buf[window_size:]
    drain()
vad.flush()
drain()

speech.sort(key=lambda x: x[0])
merged = []
for s, e in speech:
    if not merged or s > merged[-1][1]:
        merged.append([s, e])
    else:
        merged[-1][1] = max(merged[-1][1], e)
speech = [(s, e) for s, e in merged]

pieces = []
cursor = 0
for s, e in speech:
    s = max(0, min(s, total_16))
    e = max(0, min(e, total_16))
    if s > cursor:
        pieces.append((cursor, s, False))
    if e > s:
        dur_sec = (e - s) / SR16
        pieces.append((s, e, dur_sec > 1.0))
    cursor = max(cursor, e)
if cursor < total_16:
    pieces.append((cursor, total_16, False))

MIN_SAMPLES = int(0.07 * SR16)
pieces = [[s, e, hs] for s, e, hs in pieces if e > s]
merged_pieces = []
for s, e, hs in pieces:
    if merged_pieces and (e - s) < MIN_SAMPLES:
        merged_pieces[-1][1] = e
        merged_pieces[-1][2] = merged_pieces[-1][2] or hs
    elif not merged_pieces and (e - s) < MIN_SAMPLES:
        merged_pieces.append([s, e, hs])
    else:
        if merged_pieces and (merged_pieces[-1][1] - merged_pieces[-1][0]) < MIN_SAMPLES:
            s0, _, hs0 = merged_pieces.pop()
            s = s0
            hs = hs or hs0
        merged_pieces.append([s, e, hs])
if len(merged_pieces) >= 2 and (merged_pieces[-1][1] - merged_pieces[-1][0]) < MIN_SAMPLES:
    s, e, hs = merged_pieces.pop()
    merged_pieces[-1][1] = e
    merged_pieces[-1][2] = merged_pieces[-1][2] or hs
pieces = [(s, e, hs) for s, e, hs in merged_pieces if e > s]
if not pieces:
    raise SystemExit("未切出任何片段")

video_in = root / "video_only.mp4"


def cut_video(start_sec: float, dur_sec: float, out_path: Path):
    subprocess.check_call(
        [
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-i", str(video_in),
            "-ss", f"{start_sec:.6f}", "-t", f"{dur_sec:.6f}",
            "-an", "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
            "-pix_fmt", "yuv420p", str(out_path),
        ]
    )


rows = []
for i, (s16, e16, has_speech) in enumerate(pieces, start=1):
    sid = f"{i:06d}"
    seg_dir = out_root / sid
    seg_dir.mkdir(parents=True, exist_ok=True)
    start_sec = s16 / SR16
    end_sec = e16 / SR16
    dur_sec = end_sec - start_sec
    s24 = max(0, min(int(round(start_sec * SR24)), n24))
    e24 = max(s24, min(int(round(end_sec * SR24)), n24))

    cut_video(start_sec, dur_sec, seg_dir / f"{sid}_video_only.mp4")
    sf.write(str(seg_dir / f"{sid}_vocals.wav"), vocals[s24:e24], SR24)
    sf.write(str(seg_dir / f"{sid}_background.wav"), bg[s24:e24], SR24)
    sf.write(str(seg_dir / f"{sid}_vocals_16k.wav"), v16[s16:e16], SR16)

    rows.append({
        "id": sid,
        "has_speech": "1" if has_speech else "0",
        "start": f"{start_sec:.6f}",
        "end": f"{end_sec:.6f}",
        "duration": f"{dur_sec:.6f}",
        "dir": f"segments/{sid}",
    })
    print(f"{sid}\t{'speech' if has_speech else 'sil'}\t{start_sec:.3f}-{end_sec:.3f}\t{dur_sec:.3f}s")

csv_path = out_root / "segments.csv"
with csv_path.open("w", newline="", encoding="utf-8") as f:
    w = csv.DictWriter(f, fieldnames=["id", "has_speech", "start", "end", "duration", "dir"])
    w.writeheader()
    w.writerows(rows)

n_speech = sum(1 for r in rows if r["has_speech"] == "1")
print(f"完成: 共 {len(rows)} 段 (speech={n_speech}, sil={len(rows)-n_speech}) -> {out_root}/")
PY
