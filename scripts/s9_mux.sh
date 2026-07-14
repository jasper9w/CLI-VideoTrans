#!/usr/bin/env bash
# 逐段合成再拼接 -> $WORK_DIR/final.mp4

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
import shutil
import subprocess
import tempfile
from pathlib import Path

work = Path(os.environ["WORK_DIR"])
seg_csv = work / "segments" / "segments.csv"
final_out = work / "final.mp4"


def run(cmd):
    print("+", " ".join(str(c) for c in cmd))
    subprocess.check_call(cmd)


def probe_duration(path: Path) -> float:
    out = subprocess.check_output(
        [
            "ffprobe", "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            str(path),
        ],
        text=True,
    ).strip()
    return float(out)


def atempo_filter(speed: float) -> str:
    if abs(speed - 1.0) < 1e-4:
        return "anull"
    parts = []
    s = speed
    while s > 2.0 + 1e-9:
        parts.append(2.0)
        s /= 2.0
    while s < 0.5 - 1e-9:
        parts.append(0.5)
        s /= 0.5
    parts.append(s)
    return ",".join(f"atempo={p:.8f}" for p in parts)


with seg_csv.open(newline="", encoding="utf-8") as f:
    segs = list(csv.DictReader(f))
if not segs:
    raise SystemExit("segments.csv 为空")

tmpdir = Path(tempfile.mkdtemp(prefix="s9_mux_"))
piece_paths = []
print(f"临时目录: {tmpdir}")

try:
    for seg in segs:
        sid = seg["id"]
        seg_dir = work / seg["dir"]
        video = seg_dir / f"{sid}_video_only.mp4"
        bg = seg_dir / f"{sid}_background.wav"
        dst_wav = seg_dir / f"{sid}_dst.wav"
        out_mp4 = seg_dir / f"{sid}_out.mp4"
        if not video.is_file():
            raise SystemExit(f"缺少 {video}")
        if not bg.is_file():
            raise SystemExit(f"缺少 {bg}")

        src_dur = float(seg["duration"])
        has_tts = dst_wav.is_file() and dst_wav.stat().st_size > 44
        work_v = tmpdir / f"{sid}_v.mp4"
        work_a = tmpdir / f"{sid}_a.wav"

        def make_video(target_dur: float, setpts: float | None):
            try:
                vdur = probe_duration(video)
            except Exception:
                vdur = 0.0
            if vdur < 0.04:
                run([
                    "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                    "-f", "lavfi",
                    "-i", f"color=c=black:s=240x426:r=30:d={max(target_dur, 0.04):.6f}",
                    "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                    "-pix_fmt", "yuv420p", str(work_v),
                ])
                return
            vf = []
            if setpts is not None and abs(setpts - 1.0) > 1e-4:
                vf.append(f"setpts=PTS*{setpts:.10f}")
            vf.append(f"tpad=stop_mode=clone:stop_duration={max(target_dur, 0.04):.6f}")
            vf.append(f"trim=duration={max(target_dur, 0.04):.6f}")
            vf.append("setpts=PTS-STARTPTS")
            run([
                "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                "-i", str(video), "-vf", ",".join(vf), "-an",
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                "-pix_fmt", "yuv420p", str(work_v),
            ])

        if has_tts:
            tts_dur = probe_duration(dst_wav)
            if tts_dur <= 1e-4:
                raise SystemExit(f"{dst_wav} 时长异常")
            setpts = tts_dur / src_dur if src_dur > 1e-6 else 1.0
            speed = src_dur / tts_dur if tts_dur > 1e-6 else 1.0
            print(f"[{sid}] speech  src={src_dur:.3f}s tts={tts_dur:.3f}s setpts={setpts:.4f} atempo={speed:.4f}")
            make_video(tts_dur, setpts)
            af_bg = atempo_filter(speed)
            run([
                "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                "-i", str(dst_wav), "-i", str(bg),
                "-filter_complex",
                (
                    f"[0:a]aformat=sample_rates=48000:channel_layouts=mono,"
                    f"apad=pad_dur={tts_dur:.6f},atrim=0:{tts_dur:.6f},asetpts=N/SR/TB[voice];"
                    f"[1:a]aformat=sample_rates=48000:channel_layouts=mono,"
                    f"{af_bg},apad=pad_dur={tts_dur:.6f},atrim=0:{tts_dur:.6f},asetpts=N/SR/TB[bed];"
                    f"[voice][bed]amix=inputs=2:duration=first:dropout_transition=0,volume=2[a]"
                ),
                "-map", "[a]", "-ar", "48000", "-ac", "1", str(work_a),
            ])
            target_note = f"tts={tts_dur:.3f}s"
        else:
            print(f"[{sid}] sil    src={src_dur:.3f}s")
            make_video(max(src_dur, 0.04), setpts=None)
            run([
                "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                "-i", str(bg),
                "-af",
                f"aformat=sample_rates=48000:channel_layouts=mono,apad=pad_dur={max(src_dur, 0.04):.6f},atrim=0:{max(src_dur, 0.04):.6f},asetpts=N/SR/TB",
                "-ar", "48000", "-ac", "1", str(work_a),
            ])
            target_note = f"src={src_dur:.3f}s"

        run([
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-i", str(work_v), "-i", str(work_a),
            "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-shortest",
            str(out_mp4),
        ])
        piece_paths.append(out_mp4)
        print(f"  -> {out_mp4} ({target_note})")

    concat_txt = tmpdir / "concat.txt"
    with concat_txt.open("w", encoding="utf-8") as f:
        for p in piece_paths:
            path = str(p.resolve()).replace("'", r"'\''")
            f.write(f"file '{path}'\n")

    run([
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "concat", "-safe", "0", "-i", str(concat_txt),
        "-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
        "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
        str(final_out),
    ])
    print(f"完成: {final_out}  时长={probe_duration(final_out):.3f}s")
finally:
    shutil.rmtree(tmpdir, ignore_errors=True)
PY
