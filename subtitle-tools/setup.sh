#!/usr/bin/env bash
# One-time setup: virtualenv + speech model. Safe to run again.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
command -v ffmpeg >/dev/null || { echo "ffmpeg missing: sudo apt install ffmpeg" >&2; exit 1; }
[ -x .venv/bin/pip ] || python3 -m venv .venv || { echo "try: sudo apt install python3-venv" >&2; exit 1; }
.venv/bin/pip install -q -r requirements.txt
if [ ! -s models/large-v3-turbo/model.bin ]; then
  echo "Downloading model (about 1.6 GB)..."
  .venv/bin/python -c 'from faster_whisper import download_model; download_model("large-v3-turbo", output_dir="models/large-v3-turbo")'
fi
echo "Ready: $PWD/mkv2srt.py VIDEO.mkv"
