#!/usr/bin/env bash
# 启动 HeTangCut 通用 runner（轮询 claim 任务，再调本目录 start.sh）
#
# 用法:
#   export RUNNER_SHARED_TOKEN=你的token
#   ./start_runner.sh              # 常驻轮询，任务结束后删工作区
#   ./start_runner.sh -d           # 保留 workspaces（调试）
#   ./start_runner.sh --once -d    # 只 claim 一次
#
# 依赖:
#   - 同目录 start.sh + main.sh（业务流水线）
#   - runner.py（默认同目录或 RUNNER_PY 指定）

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${ROOT}"

# --- 必填：与后端约定的共享 token ---
if [[ -z "${RUNNER_SHARED_TOKEN:-}" ]]; then
  # 也可写在项目 .env 里由下方加载（勿把真实 token 提交 git）
  if [[ -f "${ROOT}/.env" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "${ROOT}/.env"
    set +a
  fi
fi
if [[ -z "${RUNNER_SHARED_TOKEN:-}" ]]; then
  echo "错误: 请设置 RUNNER_SHARED_TOKEN" >&2
  exit 1
fi

# --- 任务中心 API（默认线上）---
export RUNNER_BASE_URL="${RUNNER_BASE_URL:-https://cut.yingshuo.tech/}"

# --- 本机业务脚本：必须是绝对路径，避免 runner 在 workspace cwd 下找不到 ---
export RUNNER_START_SCRIPT="${RUNNER_START_SCRIPT:-${ROOT}/start.sh}"
if [[ ! -f "${RUNNER_START_SCRIPT}" ]]; then
  echo "错误: 找不到业务脚本 ${RUNNER_START_SCRIPT}" >&2
  exit 1
fi

# --- 能力声明：只接翻译类任务时可保持默认 T01 ---
export RUNNER_TASK_TYPES="${RUNNER_TASK_TYPES:-T01}"

# --- 工作区 / 日志（相对当前目录）---
export RUNNER_LOG="${RUNNER_LOG:-${ROOT}/runner.log}"
# VOXCPM / 模型等业务环境可在此统一 export
export VOXCPM_ENDPOINT="${VOXCPM_ENDPOINT:-http://win.local:8808}"
export MODELS_DIR="${MODELS_DIR:-${ROOT}/models}"
export ENV_FILE="${ENV_FILE:-${ROOT}/.env}"

RUNNER_PY="${RUNNER_PY:-}"
if [[ -z "${RUNNER_PY}" ]]; then
  if [[ -f "${ROOT}/runner.py" ]]; then
    RUNNER_PY="${ROOT}/runner.py"
  elif [[ -f "/Users/wei/works/mycodes/HeTangCut/runner.py" ]]; then
    RUNNER_PY="/Users/wei/works/mycodes/HeTangCut/runner.py"
  else
    echo "错误: 找不到 runner.py，请设置 RUNNER_PY=/path/to/runner.py" >&2
    exit 1
  fi
fi

echo "======== HeTangCut Runner ========"
echo "API:       ${RUNNER_BASE_URL}"
echo "runner.py: ${RUNNER_PY}"
echo "start.sh:  ${RUNNER_START_SCRIPT}"
echo "cwd:       ${ROOT}"
echo "args:      $*"
echo "=================================="

# -d / --keep-workspaces / --once 原样传给 runner.py
exec python3 "${RUNNER_PY}" "$@"
