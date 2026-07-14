#!/usr/bin/env bash
# FunASR-nano 识别 -> <id>_src.txt

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ ! -f "${WORK_DIR}/segments/segments.csv" ]]; then
  echo "错误: 找不到 ${WORK_DIR}/segments/segments.csv，请先运行 s5"
  exit 1
fi

MODEL="${MODELS_DIR}/sherpa-onnx-funasr-nano-int8-2025-12-30"
if [[ ! -f "${MODEL}/encoder_adaptor.int8.onnx" ]]; then
  echo "错误: 找不到 ${MODEL}/"
  exit 1
fi

export WORK_DIR MODELS_DIR
run_python - <<'PY'
import csv
import os
from pathlib import Path

import numpy as np
import sherpa_onnx
import soundfile as sf

work = Path(os.environ["WORK_DIR"])
model_dir = Path(os.environ["MODELS_DIR"]) / "sherpa-onnx-funasr-nano-int8-2025-12-30"
seg_csv = work / "segments" / "segments.csv"

recognizer = sherpa_onnx.OfflineRecognizer.from_funasr_nano(
    encoder_adaptor=str(model_dir / "encoder_adaptor.int8.onnx"),
    llm=str(model_dir / "llm.int8.onnx"),
    embedding=str(model_dir / "embedding.int8.onnx"),
    tokenizer=str(model_dir / "Qwen3-0.6B"),
    num_threads=2,
    sample_rate=16000,
    debug=False,
    provider="cpu",
)

with seg_csv.open(newline="", encoding="utf-8") as f:
    segs = list(csv.DictReader(f))

n = 0
for seg in segs:
    sid = seg["id"]
    seg_dir = work / seg["dir"]
    src_txt = seg_dir / f"{sid}_src.txt"
    if seg["has_speech"] != "1":
        src_txt.write_text("", encoding="utf-8")
        print(f"{sid}\tsil\t(skip ASR)")
        continue
    wav_path = seg_dir / f"{sid}_vocals_16k.wav"
    if not wav_path.is_file():
        raise SystemExit(f"缺少 {wav_path}")
    samples, sample_rate = sf.read(str(wav_path), always_2d=True, dtype="float32")
    samples = np.ascontiguousarray(samples[:, 0])
    stream = recognizer.create_stream()
    stream.accept_waveform(sample_rate, samples)
    recognizer.decode_stream(stream)
    text = (stream.result.text or "").strip()
    src_txt.write_text(text + ("\n" if text else ""), encoding="utf-8")
    n += 1
    print(f"{sid}\tspeech\t{text}")

print(f"完成: 识别 {n} 段 speech")
PY
