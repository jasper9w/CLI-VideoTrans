# 公共环境：由各 s*.sh source
# 依赖调用方或 main.sh 可选设置 WORK_DIR / MODELS_DIR / ENV_FILE

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# 默认工作目录 / 模型目录（相对路径相对 ROOT）
_default_work="${ROOT}/data"
_default_models="${ROOT}/models"

if [[ -z "${WORK_DIR:-}" ]]; then
  WORK_DIR="${_default_work}"
elif [[ "${WORK_DIR}" != /* ]]; then
  WORK_DIR="${ROOT}/${WORK_DIR}"
fi

if [[ -z "${MODELS_DIR:-}" ]]; then
  MODELS_DIR="${_default_models}"
elif [[ "${MODELS_DIR}" != /* ]]; then
  MODELS_DIR="${ROOT}/${MODELS_DIR}"
fi

export WORK_DIR
export MODELS_DIR
# 仅使用项目内 .env（默认 <项目根>/.env），不读项目外路径
export ENV_FILE="${ENV_FILE:-${ROOT}/.env}"

mkdir -p "${WORK_DIR}"

# Python 一律走项目 uv 环境
if ! command -v uv >/dev/null 2>&1; then
  echo "错误: 未找到 uv，请先安装: https://docs.astral.sh/uv/"
  exit 1
fi

run_python() {
  uv run --project "${ROOT}" python "$@"
}
