#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

if ! command -v uv >/dev/null || ! command -v ffmpeg >/dev/null; then
    printf '%s\n' 'Install the prerequisites with: brew install uv ffmpeg'
    exit 1
fi

tools_dir="$HOME/Library/Application Support/Twindeck/Tools"
runtime="$tools_dir/venv"
mkdir -p "$tools_dir"

if [[ ! -x "$runtime/bin/python" ]]; then
    uv venv --python 3.11 "$runtime"
fi

if [[ "$(uname -m)" == arm64 ]]; then
    torch_version=2.5.1
else
    torch_version=2.2.2
fi

uv pip install --python "$runtime/bin/python" --upgrade \
    "torch==$torch_version" "torchaudio==$torch_version" 'numpy<2' 'soundfile>=0.12,<1' \
    'demucs==4.0.1' 'ytmusicapi>=1.12,<2' 'yt-dlp[default]'

if command -v deno >/dev/null; then
    ln -sfn "$(command -v deno)" "$tools_dir/deno"
elif command -v node >/dev/null; then
    ln -sfn "$(command -v node)" "$tools_dir/node"
else
    printf '%s\n' 'For YouTube downloads, install a JavaScript runtime (brew install deno), then rerun this script.'
fi

printf '%s\n' 'Twindeck tools are ready. Demucs downloads its model the first time you separate a track.'
