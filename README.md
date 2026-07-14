# yt-dub-pipeline

把 **YouTube 短视频 / 本地视频** 做成「中英互译 + 声纹克隆」译制片：

人声分离 → 分段识别 → 翻译 → 高保真克隆配音 → 按新口播时长变速画面并合成。

- **口播音频不变速**，画面与背景声去对齐克隆时长  
- 默认工作目录 `data/`，可用 `-w` 指定  
- Python 依赖用 **[uv](https://docs.astral.sh/uv/)** 管理  

---

## 功能与步骤

| 步骤 | 脚本 | 作用 | 主要依赖 |
|------|------|------|----------|
| s1 | `scripts/s1_prepare_raw.sh` | YouTube 下载或本地视频 → `raw.mp4` | yt-dlp / ffmpeg |
| s2 | `scripts/s2_split-av.sh` | 无声视频 + 24kHz 单声道音频 | ffmpeg |
| s3 | `scripts/s3_demucs-stems.sh` | 人声 / 背景分离 | **demucs → torch** |
| s4 | `scripts/s4_vocals-16k.sh` | 人声 16kHz | ffmpeg |
| s5 | `scripts/s5_vad-split.sh` | VAD 全时间轴切分（含静音；≤1s 不当 speech） | sherpa-onnx + silero_vad.onnx |
| s6 | `scripts/s6_asr-funasr-nano.sh` | FunASR-nano 识别 → `<id>_src.txt` | sherpa-onnx + 模型文件 |
| s7 | `scripts/s7_translate.sh` | 中英互译 → `<id>_dst.txt` | openai（兼容 API） |
| s8 | `scripts/s8_clone-tts.sh` | 声纹克隆 → `<id>_dst.wav` | gradio_client（远程 GPU） |
| s9 | `scripts/s9_mux.sh` | 分段对齐合成 → `final.mp4` | ffmpeg |

入口：`./main.sh`（依次调用 s1–s9）。

---

## 谁依赖 torch？还连带什么？

### 业务上：只有 **s3（demucs）** 用到 torch

| 包 | 是否需要 torch | 用在哪 |
|----|----------------|--------|
| **demucs** | **是（硬依赖）** | s3 人声分离 |
| **torchaudio** | **是（配合 demucs）** | demucs 读写音频；s3 对 `torchaudio.save` 做了 soundfile 兜底 |
| torch | 被 demucs / julius / torchaudio 拉起 | 仅服务 s3 |
| sherpa-onnx | **否**（ONNX Runtime） | s5 VAD、s6 ASR |
| openai / gradio_client / yt-dlp / soundfile / numpy | **否** | 其余步骤 |

也就是说：**没有 demucs，整条流水线可以不装 torch**；当前默认装 demucs，所以会带上整套 PyTorch。

### demucs 依赖树（摘要）

```text
demucs
├── torch
├── torchaudio          # 依赖 torch，版本必须与 torch 匹配
├── julius              # 依赖 torch（音频 DSP）
├── einops
├── lameenc             # MP3 编码相关
├── huggingface-hub     # 可能拉取预训练权重元数据
├── safetensors / sphn / pyyaml / tqdm
└── （旧版还可能出现 openunmix 等）
```

### torch 自身主要依赖

```text
torch
├── filelock, fsspec
├── jinja2 (+ markupsafe)
├── networkx
├── sympy (+ mpmath)
└── typing-extensions
```

### 体积与注意点

- **torch 很大**（数百 MB～数 GB，视平台/CUDA 而定）；CPU 版 macOS 一般几百 MB 级。  
- **Python 请用 3.11 或 3.12**（`requires-python = ">=3.11,<3.13"`），3.13 上 torch 轮子经常缺失。  
- **torch 与 torchaudio 主版本必须一致**（例如同为 2.2.x 或同为 2.5.x），否则会 `Symbol not found` / ABI 错误。  
- 本机若已激活其它 venv，以项目 `.venv` 为准：`uv` 会忽略不匹配的 `VIRTUAL_ENV`。

---

## 部署指南

### 1. 系统依赖

```bash
# macOS
brew install ffmpeg

# uv（若未安装）
curl -LsSf https://astral.sh/uv/install.sh | sh
```

可选：

- 访问 YouTube（s1 下载；国内常需代理）  
- 可访问克隆 TTS 的 Gradio 地址（s8；默认仙宫云实例需已开机）  

### 2. 获取代码并安装 Python 依赖

```bash
cd /path/to/yt-dub-pipeline

# 固定解释器 3.12（推荐）
uv python install 3.12
# 仓库内可有 .python-version 写 3.12

uv sync
```

验证：

```bash
uv run python -c "import demucs, torch, torchaudio, sherpa_onnx, openai, gradio_client, soundfile; print('torch', torch.__version__); print('torchaudio', torchaudio.__version__)"
uv run yt-dlp --version
```

`main.sh` 启动时也会执行 `uv sync`。脚本内统一：

```bash
uv run --project <项目根> python …
uv run --project <项目根> yt-dlp …
```

### 3. 放置模型（`models/`）

```text
models/
  silero_vad.onnx
  sherpa-onnx-funasr-nano-int8-2025-12-30/
    encoder_adaptor.int8.onnx
    llm.int8.onnx
    embedding.int8.onnx
    Qwen3-0.6B/
```

| 模型 | 用途 | 获取 |
|------|------|------|
| `silero_vad.onnx` | s5 VAD | [sherpa-onnx releases](https://github.com/k2-fsa/sherpa-onnx/releases) 中 asr-models 的 silero_vad |
| FunASR-nano int8 目录 | s6 ASR | [文档](https://k2-fsa.github.io/sherpa/onnx/funasr-nano/pretrained.html)；国内可用 ModelScope `csukuangfj/asr-models` 的 `sherpa-onnx-funasr-nano-int8-2025-12-30.tar.bz2` |

```bash
# 示例：解压 FunASR-nano 到 models/
tar -xjf sherpa-onnx-funasr-nano-int8-2025-12-30.tar.bz2 -C models/
```

可用 `MODELS_DIR` 指向其它目录。

### 4. 配置翻译 API

在**项目根目录**放置 `.env`（与 `main.sh` 同级）。脚本**只**从项目内加载，不会读项目外路径。

```text
<项目根>/.env
```

```env
OPENAI_API_KEY=sk-...
OPENAI_BASE_URL=https://api.deepseek.com/v1
OPENAI_MODEL=deepseek-v4-pro
```

- `.env` 已加入 `.gitignore`，勿提交密钥  
- 任意 OpenAI 兼容 Chat Completions 接口即可

### 5. 配置克隆 TTS（s8）

默认：

```text
http://win.local:8808
```

```bash
export VOXCPM_ENDPOINT="http://win.local:8808"
```

需 Gradio 暴露 `/generate`（Ultimate Cloning：译文 + 参考音 + 原文 prompt）。

### 6. 跑一条流水线

```bash
# 默认写到 ./data
./main.sh "https://www.youtube.com/shorts/xxxxx"

# 指定工作目录
./main.sh -w ./runs/demo "https://www.youtube.com/shorts/xxxxx"
./main.sh -w ./runs/local ./my_video.mp4
```

成品：`$WORK_DIR/final.mp4`。

### 7. 分步调试

```bash
export WORK_DIR="$PWD/data"
export MODELS_DIR="$PWD/models"

./scripts/s1_prepare_raw.sh "https://www.youtube.com/shorts/xxxxx"
./scripts/s2_split-av.sh
./scripts/s3_demucs-stems.sh    # 这里才会加载 torch/demucs
./scripts/s4_vocals-16k.sh
./scripts/s5_vad-split.sh
./scripts/s6_asr-funasr-nano.sh
./scripts/s7_translate.sh
./scripts/s8_clone-tts.sh
./scripts/s9_mux.sh
```

### 8. 部署检查清单

- [ ] `ffmpeg` 在 PATH 中  
- [ ] `uv sync` 成功；Python 3.11/3.12  
- [ ] `import demucs, torch, torchaudio` 无 ABI 报错  
- [ ] `import sherpa_onnx` 正常（自带/捆绑 onnxruntime）  
- [ ] `models/silero_vad.onnx` 与 FunASR-nano 目录齐全  
- [ ] 项目根 `.env` 存在且含 key/base_url/model
- [ ] `VOXCPM_ENDPOINT` 可连通（s8）  
- [ ] 下载 YouTube 时网络/代理可用（s1）  

---

## 使用示例

```bash
./main.sh "https://www.youtube.com/shorts/xxxxx"
./main.sh -w ./runs/demo "https://www.youtube.com/shorts/xxxxx"
./main.sh -w ./runs/local ./my_video.mp4
WORK_DIR=./runs/demo ./main.sh ./my_video.mp4
```

## 接入 HeTangCut 通用 runner

`runner.py`（HeTangCut 仓库）负责：heartbeat → claim → 调业务脚本 → 上传 `output/`。

本仓库提供两个脚本：

| 脚本 | 作用 |
|------|------|
| `start_runner.sh` | 启动 `runner.py` 常驻轮询 |
| `start.sh` | **每个任务**被 runner 调用，内部执行 `main.sh` |

```bash
# 1) 项目 .env 里配置 OPENAI_*；也可 export RUNNER_SHARED_TOKEN
export RUNNER_SHARED_TOKEN=你的token
export RUNNER_BASE_URL=https://cut.yingshuo.tech/   # 可选，有默认

# 2) 启动 runner（-d 保留 workspaces 便于调试）
./start_runner.sh -d

# 等价于:
# RUNNER_START_SCRIPT=$PWD/start.sh \
# RUNNER_SHARED_TOKEN=... \
# python3 /path/to/HeTangCut/runner.py -d
```

任务环境变量（由 runner 注入，`start.sh` 已对接）：

- `PAYLOAD_SOURCE_URL`：视频 URL / 路径  
- `WORKSPACE_DIR` / `OUTPUT_DIR` / `TASK_ID`  
- 产物：`OUTPUT_DIR/final.mp4`（runner 会上传 `output/` 下文件）
---

## 工作目录结构

```text
$WORK_DIR/
  raw.mp4
  video_only.mp4
  audio_only.wav
  vocals.wav / background.wav / vocals_16k.wav
  segments/
    segments.csv
    000002/
      000002_video_only.mp4
      000002_vocals.wav
      000002_background.wav
      000002_vocals_16k.wav
      000002_src.txt
      000002_dst.txt
      000002_dst.wav
      000002_out.mp4
  final.mp4
```

---

## 设计要点

1. s5 切 speech + sil；`has_speech=0` 不识别/翻译/克隆。  
2. ≤1s 人声不当 speech。  
3. 翻译单条调用；数字口播归一化（如百分之九十 / ninety percent）。  
4. 克隆前去掉原文/译文结尾标点；生成后能量法裁头尾静音。  
5. 有 `dst.wav` 时以口播时长对齐画面与背景；口播不变速。  

---

## 环境变量

| 变量 | 默认 | 说明 |
|------|------|------|
| `WORK_DIR` | `<项目>/data` | 工作目录 |
| `MODELS_DIR` | `<项目>/models` | 模型目录 |
| `ENV_FILE` | `<项目根>/.env` | LLM 配置（默认项目内） |
| `VOXCPM_ENDPOINT` | `http://win.local:8808` | 克隆服务 |

---

## 仓库布局

```text
.
├── main.sh
├── pyproject.toml      # uv 依赖（含 demucs/torch）
├── .python-version     # 建议 3.12
├── README.md
├── scripts/            # s1–s9 + _env.sh
├── models/             # 权重（需自行放置，勿提交大文件）
└── data/               # 默认工作目录
```
