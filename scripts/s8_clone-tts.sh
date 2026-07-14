#!/usr/bin/env bash
# 高保真克隆 -> <id>_dst.wav（去尾标点 + 裁头尾静音）

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ ! -f "${WORK_DIR}/segments/segments.csv" ]]; then
  echo "错误: 找不到 ${WORK_DIR}/segments/segments.csv，请先运行 s5"
  exit 1
fi

export WORK_DIR
run_python - <<'PY'
import csv
import os
import re
import shutil
import tempfile
from pathlib import Path

import numpy as np
import soundfile as sf
from gradio_client import Client, handle_file

work = Path(os.environ["WORK_DIR"])
endpoint = os.environ.get(
    "VOXCPM_ENDPOINT", "http://win.local:8808"
)
seg_csv = work / "segments" / "segments.csv"

_TRAIL_PUNCT = re.compile(
    r"[\s\u3000]*[\.\!\?\,\;\:…。！？，、；：；．·〜~…‥｡\!\?]+[\s\u3000]*$"
)


def strip_trailing_punct(text: str) -> str:
    t = (text or "").strip()
    while True:
        n = _TRAIL_PUNCT.sub("", t)
        if n == t:
            break
        t = n.strip()
    return t


def trim_silence_wav(
    in_path: Path,
    out_path: Path,
    *,
    thresh: float = 0.02,
    pad_ms: float = 40.0,
    min_keep_ms: float = 80.0,
) -> tuple[float, float]:
    samples, sr = sf.read(str(in_path), always_2d=True, dtype="float32")
    mono = samples.mean(axis=1) if samples.shape[1] > 1 else samples[:, 0]
    orig = len(mono) / sr
    abs_s = np.abs(mono)
    peak = float(abs_s.max()) if abs_s.size else 0.0
    thr = max(thresh, peak * 0.02) if peak > 0 else thresh
    mask = abs_s > thr
    if not mask.any():
        keep = max(1, int(min_keep_ms * sr / 1000))
        sf.write(str(out_path), mono[:keep], sr)
        return orig, keep / sr
    idx = np.where(mask)[0]
    pad = int(pad_ms * sr / 1000)
    start = max(0, int(idx[0]) - pad)
    end = min(len(mono), int(idx[-1]) + pad + 1)
    if end - start < int(min_keep_ms * sr / 1000):
        mid = (start + end) // 2
        half = int(min_keep_ms * sr / 1000) // 2
        start = max(0, mid - half)
        end = min(len(mono), start + int(min_keep_ms * sr / 1000))
    out = mono[start:end].astype(np.float32)
    sf.write(str(out_path), out, sr)
    return orig, len(out) / sr


print(f"连接: {endpoint}")
client = Client(endpoint)
input_count = 8
for dep in getattr(client, "config", {}).get("dependencies", []):
    if dep.get("api_name") == "generate":
        input_count = len(dep.get("inputs", []))
        break
print(f"/generate 入参数: {input_count}")

with seg_csv.open(newline="", encoding="utf-8") as f:
    segs = list(csv.DictReader(f))

n = 0
for seg in segs:
    sid = seg["id"]
    seg_dir = work / seg["dir"]
    dst_wav = seg_dir / f"{sid}_dst.wav"
    dst_txt = seg_dir / f"{sid}_dst.txt"
    src_txt = seg_dir / f"{sid}_src.txt"
    ref_wav = seg_dir / f"{sid}_vocals_16k.wav"

    if seg["has_speech"] != "1":
        if dst_wav.exists():
            dst_wav.unlink()
        print(f"{sid}\tsil\t(skip clone)")
        continue

    text = strip_trailing_punct(dst_txt.read_text(encoding="utf-8") if dst_txt.is_file() else "")
    prompt_text = strip_trailing_punct(src_txt.read_text(encoding="utf-8") if src_txt.is_file() else "")
    if not text or not prompt_text:
        print(f"{sid}\tspeech\t(empty text, skip clone)")
        continue
    if not ref_wav.is_file():
        raise SystemExit(f"缺少参考音频: {ref_wav}")

    print(f"--- {sid} speech")
    print(f"  prompt: {prompt_text[:80]}")
    print(f"  text:   {text[:80]}")

    # /generate 常见布局:
    #  0 text, 1 control, 2 ref_audio, 3 use_prompt_text, 4 prompt_text,
    #  5 cfg(float), 6 normalize, 7 denoise
    #  8 起若有更多参：dit_steps(int/slider)、seed(number) —— 不是 user_id 字符串
    args = [
        text,
        "",
        handle_file(str(ref_wav)),
        True,
        prompt_text,
        float(1.4),
        False,
        False,
    ]
    if input_count >= 9:
        args.append(int(16))  # dit / inference steps
    if input_count >= 10:
        args.append(int(0))  # seed（必须是数字；传字符串会触发 __round__ 报错）

    try:
        result = client.predict(*args, api_name="/generate")
    except Exception as exc:
        msg = str(exc)
        hint = ""
        if "Hub" in msg or "snapshot" in msg or "ConnectTimeout" in msg or "10060" in msg:
            hint = (
                "\n\n[提示] 这是 VOXCPM 服务端（win.local）访问 HuggingFace 失败，"
                "不是本流水线参数错误。\n"
                "请在 Windows 上预先下载/缓存模型，例如：\n"
                "  set HF_ENDPOINT=https://hf-mirror.com\n"
                "  或配置代理后再启动 Gradio；\n"
                "  并确认本地已有模型 snapshot，无需在线拉权重。\n"
            )
        raise SystemExit(f"VOXCPM /generate 失败 ({endpoint}): {exc}{hint}") from exc
    result_path = Path(result[0] if isinstance(result, (tuple, list)) else result)
    if not result_path.exists():
        raise SystemExit(f"接口返回路径不存在: {result!r}")

    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        raw_path = Path(tmp.name)
    try:
        shutil.copy2(result_path, raw_path)
        orig_d, new_d = trim_silence_wav(raw_path, dst_wav)
    finally:
        raw_path.unlink(missing_ok=True)

    n += 1
    print(f"  -> {dst_wav}  trim {orig_d:.3f}s -> {new_d:.3f}s")

print(f"完成: 克隆 {n} 段")
PY
