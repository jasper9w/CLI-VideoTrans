#!/usr/bin/env bash
# 全流程入口：YouTube 地址或本地视频 -> 译制成品
#
# 用法:
#   ./main.sh <YouTube_URL|本地视频路径>
#   ./main.sh -w <工作目录> <YouTube_URL|本地视频路径>
#   WORK_DIR=./runs/foo ./main.sh <URL>
#
# 环境变量（可选）:
#   WORK_DIR     工作目录，默认 <项目根>/data
#   MODELS_DIR   模型目录，默认 <项目根>/models
#   ENV_FILE     OpenAI 兼容 .env，默认 HeTangCut/.env
#   VOXCPM_ENDPOINT  克隆 TTS Gradio 地址

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="${ROOT}/scripts"
WORK_DIR_DEFAULT="${ROOT}/data"

usage() {
  cat <<EOF
用法: $0 [-w 工作目录] <YouTube_URL|本地视频路径>

选项:
  -w, --work-dir DIR   指定工作目录（默认: ${WORK_DIR_DEFAULT}）
  -h, --help           显示帮助

示例:
  $0 "https://www.youtube.com/shorts/xxxxx"
  $0 -w ./runs/demo ./local.mp4
  WORK_DIR=./runs/demo $0 "https://youtu.be/xxxxx"
EOF
}

WORK_DIR="${WORK_DIR:-}"
INPUT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -w|--work-dir)
      [[ $# -ge 2 ]] || { echo "错误: $1 需要参数"; exit 1; }
      WORK_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "未知选项: $1"
      usage
      exit 1
      ;;
    *)
      if [[ -n "${INPUT}" ]]; then
        echo "错误: 只支持一个视频参数，多余: $1"
        usage
        exit 1
      fi
      INPUT="$1"
      shift
      ;;
  esac
done

if [[ -z "${INPUT}" ]]; then
  usage
  exit 1
fi

# 解析工作目录为绝对路径
if [[ -z "${WORK_DIR}" ]]; then
  WORK_DIR="${WORK_DIR_DEFAULT}"
fi
if [[ "${WORK_DIR}" != /* ]]; then
  WORK_DIR="$(cd "${ROOT}" && mkdir -p "${WORK_DIR}" && cd "${WORK_DIR}" && pwd)"
else
  mkdir -p "${WORK_DIR}"
  WORK_DIR="$(cd "${WORK_DIR}" && pwd)"
fi

export WORK_DIR
export MODELS_DIR="${MODELS_DIR:-${ROOT}/models}"
export ENV_FILE="${ENV_FILE:-/Users/wei/works/mycodes/HeTangCut/.env}"

if [[ "${MODELS_DIR}" != /* ]]; then
  MODELS_DIR="${ROOT}/${MODELS_DIR}"
fi
export MODELS_DIR

if ! command -v uv >/dev/null 2>&1; then
  echo "错误: 未找到 uv。请先安装: curl -LsSf https://astral.sh/uv/install.sh | sh"
  exit 1
fi
if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "错误: 未找到 ffmpeg。请先安装: brew install ffmpeg"
  exit 1
fi

# 确保 uv 项目依赖已同步
echo "同步 Python 依赖 (uv)..."
uv sync --project "${ROOT}"

echo "======== 译制流水线 ========"
echo "输入:     ${INPUT}"
echo "工作目录: ${WORK_DIR}"
echo "模型目录: ${MODELS_DIR}"
echo "============================"

run_step() {
  local name="$1"
  local script="$2"
  shift 2
  echo ""
  echo ">>> [${name}] ${script} $*"
  "${SCRIPTS}/${script}" "$@"
}

run_step "s1" s1_prepare_raw.sh "${INPUT}"
run_step "s2" s2_split-av.sh
run_step "s3" s3_demucs-stems.sh
run_step "s4" s4_vocals-16k.sh
run_step "s5" s5_vad-split.sh
run_step "s6" s6_asr-funasr-nano.sh
run_step "s7" s7_translate.sh
run_step "s8" s8_clone-tts.sh
run_step "s9" s9_mux.sh

echo ""
echo "======== 完成 ========"
echo "成品: ${WORK_DIR}/final.mp4"
if command -v ffprobe >/dev/null 2>&1 && [[ -f "${WORK_DIR}/final.mp4" ]]; then
  echo "时长: $(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "${WORK_DIR}/final.mp4")s"
fi
