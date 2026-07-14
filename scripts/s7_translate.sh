#!/usr/bin/env bash
# 中英互译 -> <id>_dst.txt（配置 ENV_FILE）

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/_env.sh"

if [[ ! -f "${WORK_DIR}/segments/segments.csv" ]]; then
  echo "错误: 找不到 ${WORK_DIR}/segments/segments.csv，请先运行 s5"
  exit 1
fi

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "错误: 找不到 ${ENV_FILE}"
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a

if [[ -z "${OPENAI_API_KEY:-}" || -z "${OPENAI_BASE_URL:-}" || -z "${OPENAI_MODEL:-}" ]]; then
  echo "错误: .env 需包含 OPENAI_API_KEY / OPENAI_BASE_URL / OPENAI_MODEL"
  exit 1
fi

export WORK_DIR
run_python - <<'PY'
import csv
import os
from pathlib import Path

from openai import OpenAI

work = Path(os.environ["WORK_DIR"])
seg_csv = work / "segments" / "segments.csv"
client = OpenAI(
    api_key=os.environ["OPENAI_API_KEY"],
    base_url=os.environ["OPENAI_BASE_URL"].rstrip("/"),
)
model = os.environ["OPENAI_MODEL"]

SYSTEM = """你是专业的中英口播/配音翻译。输出将直接送给 TTS 朗读，必须可朗读、无歧义。

任务：对输入文本做中英互译，目标语言由你判断：
- 若原文主要是中文（含简繁）→ 译成自然英文
- 若原文不是中文（英文或其他语言）→ 一律译成自然中文（简体）

硬性要求：
1. 保持同样口吻、语气、节奏与信息量（口语化就口语化，讲解感就讲解感）。
2. 译文必须是纯目标语言，禁止中英夹杂、禁止串行（不要半句中文半句英文）。
3. 【数字/符号口播归一化 — 必做】禁止在译文中保留阿拉伯数字、%、$、€、°、x、/ 等易被 TTS 用错语言朗读的符号；一律写成目标语言的口头说法：
   - 译成中文时示例：90%→百分之九十；0.2→零点二；3.5→三点五；2024→二零二四（年份）或两千零二十四（视语境）；$10→十美元；10x→十倍；1/2→二分之一；第1→第一。
   - 译成英文时示例：90%→ninety percent；0.2→zero point two；3.5→three point five；2024→twenty twenty-four（年份）或 two thousand twenty-four（视语境）；$10→ten dollars；10x→ten times；1/2→one half；#1→number one。
   - 英文序数、分数、小数用单词写全，避免留下 "90%", "0.2", "1st" 这类字符串。
4. 专有名词用目标语言习惯处理；不要解释、不要加前后缀、不要加“译文：”之类标签。
5. 只输出翻译结果正文本身，不要 JSON/Markdown。"""


def translate(text: str) -> str:
    text = (text or "").strip()
    if not text:
        return ""
    resp = client.chat.completions.create(
        model=model,
        temperature=0.3,
        messages=[
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"请翻译下面这段话（只输出译文）：\n\n{text}"},
        ],
    )
    out = (resp.choices[0].message.content or "").strip()
    if out.startswith("“") and out.endswith("”"):
        out = out[1:-1].strip()
    if len(out) >= 2 and out[0] == out[-1] == '"':
        out = out[1:-1].strip()
    return out


with seg_csv.open(newline="", encoding="utf-8") as f:
    segs = list(csv.DictReader(f))

n = 0
for seg in segs:
    sid = seg["id"]
    seg_dir = work / seg["dir"]
    src_txt = seg_dir / f"{sid}_src.txt"
    dst_txt = seg_dir / f"{sid}_dst.txt"
    if seg["has_speech"] != "1":
        dst_txt.write_text("", encoding="utf-8")
        print(f"{sid}\tsil\t(skip translate)")
        continue
    src = src_txt.read_text(encoding="utf-8").strip() if src_txt.is_file() else ""
    if not src:
        dst_txt.write_text("", encoding="utf-8")
        print(f"{sid}\tspeech\t(empty src, skip)")
        continue
    dst = translate(src)
    dst_txt.write_text(dst + ("\n" if dst else ""), encoding="utf-8")
    n += 1
    print(f"{sid}\tspeech")
    print(f"  SRC: {src}")
    print(f"  DST: {dst}")

print(f"完成: 翻译 {n} 段")
PY
