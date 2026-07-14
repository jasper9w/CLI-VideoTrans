#!/usr/bin/env bash
# HeTangCut 通用 runner 调用的「业务启动脚本」
# 由 runner.py 在每个任务工作区里执行（cwd=workspaces/<task>-xxx）
#
# 约定环境变量（runner.py 注入）:
#   TASK_ID / RUNNER_ID / WORKSPACE_DIR / OUTPUT_DIR
#   PAYLOAD_*  ← 任务标量字段，如 PAYLOAD_SOURCE_URL
#
# 本脚本对接 CLI-VideoTrans 全流程 main.sh，并把 final.mp4 拷到 OUTPUT_DIR 供上传。

set -euo pipefail

# start.sh 所在目录 = 本项目根（runner 通过绝对路径调用本脚本）
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

WORKSPACE_DIR="${WORKSPACE_DIR:-$(pwd)}"
OUTPUT_DIR="${OUTPUT_DIR:-${WORKSPACE_DIR}/output}"
mkdir -p "${OUTPUT_DIR}"

# runner.scalar_env: source_url → PAYLOAD_SOURCE_URL
SOURCE="${PAYLOAD_SOURCE_URL:-}"
if [[ -z "${SOURCE}" ]]; then
  SOURCE="${PAYLOAD_INPUT_URL:-${PAYLOAD_INPUT_PATH:-${PAYLOAD_SOURCEURL:-}}}"
fi
if [[ -z "${SOURCE}" ]]; then
  echo "错误: 任务缺少 source_url（期望环境变量 PAYLOAD_SOURCE_URL）" >&2
  env | grep -E '^PAYLOAD_|^TASK_|^WORKSPACE_|^OUTPUT_' | sort || true
  exit 1
fi

echo "======== start.sh (CLI-VideoTrans) ========"
echo "TASK_ID=${TASK_ID:-}"
echo "SOURCE=${SOURCE}"
echo "WORKSPACE_DIR=${WORKSPACE_DIR}"
echo "OUTPUT_DIR=${OUTPUT_DIR}"
echo "ROOT=${ROOT}"
echo "=========================================="

# 流水线工作目录放在任务 workspace 内，便于 -d 保留排查
PIPELINE_DIR="${WORKSPACE_DIR}/pipeline"
mkdir -p "${PIPELINE_DIR}"

# 可选：继承 runner 进程已 export 的 VOXCPM_ENDPOINT / ENV_FILE 等
export ENV_FILE="${ENV_FILE:-${ROOT}/.env}"
export MODELS_DIR="${MODELS_DIR:-${ROOT}/models}"

bash "${ROOT}/main.sh" -w "${PIPELINE_DIR}" "${SOURCE}"

FINAL="${PIPELINE_DIR}/final.mp4"
if [[ ! -f "${FINAL}" ]]; then
  echo "错误: 未生成 ${FINAL}" >&2
  exit 1
fi

cp -f "${FINAL}" "${OUTPUT_DIR}/final.mp4"
# 便于平台展示的额外产物（可选）
if [[ -f "${PIPELINE_DIR}/segments/segments.csv" ]]; then
  cp -f "${PIPELINE_DIR}/segments/segments.csv" "${OUTPUT_DIR}/segments.csv" || true
fi

echo "产物已写入 ${OUTPUT_DIR}/final.mp4"
ls -lh "${OUTPUT_DIR}"
