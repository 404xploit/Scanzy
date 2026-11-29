#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "Scanzy - Scanner de portas"
echo "Iniciando setup do ambiente..."

if ! command -v apt-get >/dev/null 2>&1; then
    echo "Este setup automático requer uma distribuição baseada em Debian." >&2
    echo "Em outras distribuições, instale manualmente: Bash 4.3+, Python 3, pip, venv e netcat." >&2
    exit 1
fi

SUDO=()
if ((EUID != 0)); then
    command -v sudo >/dev/null 2>&1 || {
        echo "sudo não está disponível; execute como root ou instale sudo." >&2
        exit 1
    }
    SUDO=(sudo)
fi

echo "Atualizando índices de pacotes..."
"${SUDO[@]}" apt-get update

echo "Instalando dependências do sistema..."
"${SUDO[@]}" apt-get install -y \
    python3 python3-pip python3-venv python3-dev build-essential \
    bash netcat-openbsd \
    libsdl2-dev libsdl2-image-dev libsdl2-mixer-dev libsdl2-ttf-dev \
    libmtdev-dev libgl1-mesa-dev libgles2-mesa-dev \
    libgstreamer1.0-0 libgstreamer1.0-dev xclip xsel ffmpeg

echo "Criando ambiente virtual Python..."
python3 -m venv .venv
# shellcheck disable=SC1091
source .venv/bin/activate

echo "Instalando dependências Python..."
python -m pip install --upgrade pip
python -m pip install -r requirements.txt

echo
echo "Ambiente configurado."
echo "CLI: ./scanzy.sh <host> [portas/faixa] [opções]"
echo "GUI: ./scanzy.sh --gui"
