#!/usr/bin/env bash
# =========================================================================
# CampusLoop One-Click Guided Launcher (Linux — Ubuntu / Debian / General)
# Usage: bash CampusLoop_Start_Linux.sh
# Supports: Mode A (Docker Full Stack) & Mode B (No-Docker Local Fallback)
# Auto-detects missing tools, offers apt auto-install or prints official
# install URLs, verifies service health, and opens http://127.0.0.1:5174/
# =========================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT=""
if [ -f "$SCRIPT_DIR/CampusLoop/scripts/start-local.sh" ]; then
    REPO_ROOT="$SCRIPT_DIR/CampusLoop"
elif [ -f "$SCRIPT_DIR/scripts/start-local.sh" ]; then
    REPO_ROOT="$SCRIPT_DIR"
elif [ -f "$SCRIPT_DIR/../../scripts/start-local.sh" ]; then
    REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
fi

if [ -z "$REPO_ROOT" ]; then
    echo "[ERROR] Could not locate CampusLoop/ folder. Please unzip the archive first."
    exit 1
fi

cd "$REPO_ROOT"

# Auto-detect fast China mirrors for pip/npm (falls back cleanly to official registries)
if [ -z "${PIP_INDEX_URL:-}" ] && curl -sfI --max-time 2 https://pypi.tuna.tsinghua.edu.cn/simple/ >/dev/null 2>&1; then
    export PIP_INDEX_URL="https://pypi.tuna.tsinghua.edu.cn/simple"
    echo "[MIRROR] Auto-enabled Tsinghua PyPI mirror."
fi
if [ -z "${NPM_CONFIG_REGISTRY:-}" ] && curl -sf --max-time 2 https://registry.npmmirror.com/-/ping >/dev/null 2>&1; then
    export NPM_CONFIG_REGISTRY="https://registry.npmmirror.com"
    echo "[MIRROR] Auto-enabled npmmirror registry."
fi

has_cmd() { command -v "$1" >/dev/null 2>&1; }

node_major() {
    if ! has_cmd node; then echo 0; return; fi
    node --version | tr -d 'v' | cut -d. -f1
}

find_python312() {
    for c in python3.12 python3.13 python3; do
        if has_cmd "$c"; then
            local v maj min
            v=$("$c" --version 2>&1 | awk '{print $2}')
            maj=$(echo "$v" | cut -d. -f1)
            min=$(echo "$v" | cut -d. -f2)
            if [ "${maj:-0}" -eq 3 ] && [ "${min:-0}" -ge 12 ]; then
                echo "$c"
                return
            fi
        fi
    done
    echo ""
}

open_url_linux() {
    local url="$1"
    if has_cmd xdg-open && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }; then
        xdg-open "$url" >/dev/null 2>&1 &
    fi
}

show_health_and_open() {
    echo ""
    echo "=== Live Health Check ==="
    if curl -sf http://127.0.0.1:8001/ready >/dev/null 2>&1; then
        echo "  [HEALTHY] Backend API + DB + Redis (http://127.0.0.1:8001/ready)"
    else
        echo "  [WARN   ] Backend API still warming up."
    fi
    if curl -sf http://127.0.0.1:5174/ >/dev/null 2>&1; then
        echo "  [HEALTHY] Frontend Animated Homepage (http://127.0.0.1:5174/)"
        open_url_linux "http://127.0.0.1:5174/"
    else
        echo "  [WARN   ] Frontend UI not yet reachable on :5174"
    fi
    echo ""
    echo "  Homepage      : http://127.0.0.1:5174/"
    echo "  Marketplace   : http://127.0.0.1:5174/market"
    echo "  Admin Console : http://127.0.0.1:5174/admin"
    echo "  API Docs      : http://127.0.0.1:8001/docs"
    echo ""
    echo "  Demo Accounts (auto-seeded in this single stack):"
    echo "    Seller (Xiao Lin)  : demo.seller@example.invalid  /  CampusDemo@2026"
    echo "    Buyer  (Xiao Zhou) : demo.buyer@example.invalid   /  CampusDemo@2026"
    echo "    Admin  (Fresh DB)  : admin.demo@example.com       /  Demo@12345"
}

run_docker_mode() {
    local missing=()
    if ! has_cmd docker; then
        missing+=("Docker Engine -> https://docs.docker.com/engine/install/")
    fi
    if [ "$(node_major)" -lt 20 ]; then
        missing+=("Node.js 20+   -> https://nodejs.org/ (or NodeSource apt)")
    fi
    if [ "${#missing[@]}" -gt 0 ]; then
        echo ""
        echo "[MISSING TOOLS FOR DOCKER MODE]"
        for m in "${missing[@]}"; do echo "  - $m"; done
        echo ""
        echo "  Tip: Or choose Option [2] (No-Docker Local Mode) below!"
        return 1
    fi
    if ! docker info >/dev/null 2>&1; then
        echo "[INFO] Docker daemon is not running. Try: sudo systemctl start docker"
        return 1
    fi
    bash "$REPO_ROOT/scripts/start-local.sh" start
    show_health_and_open
}

run_nodocker_mode() {
    local py_cmd
    py_cmd="$(find_python312)"
    local missing=()
    [ -n "$py_cmd" ] || missing+=("Python 3.12+  -> https://www.python.org/downloads/")
    [ "$(node_major)" -ge 20 ] || missing+=("Node.js 20+   -> https://nodejs.org/")
    has_cmd psql || missing+=("PostgreSQL 16 -> https://www.postgresql.org/download/linux/")
    has_cmd redis-cli || missing+=("Redis 7       -> https://redis.io/downloads/")

    if [ "${#missing[@]}" -gt 0 ]; then
        echo ""
        echo "[MISSING TOOLS FOR NO-DOCKER MODE]"
        for m in "${missing[@]}"; do echo "  - $m"; done
        echo ""
        if has_cmd apt-get; then
            read -r -p "Auto-install missing packages on Ubuntu/Debian via sudo apt-get? [Y/n]: " ans
            if [ "${ans:-Y}" = "Y" ] || [ "${ans:-Y}" = "y" ]; then
                sudo apt-get update
                [ -n "$py_cmd" ] || sudo apt-get install -y python3 python3-venv python3-dev
                if [ "$(node_major)" -lt 20 ]; then
                    echo "Installing Node.js 20 LTS via NodeSource..."
                    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
                    sudo apt-get install -y nodejs
                fi
                has_cmd psql || sudo apt-get install -y postgresql postgresql-contrib
                has_cmd redis-cli || sudo apt-get install -y redis-server
                sudo systemctl start postgresql >/dev/null 2>&1 || true
                sudo systemctl start redis-server >/dev/null 2>&1 || true
            else
                echo "Please install the tools listed above from their official websites, then re-run."
                return 0
            fi
        else
            echo "Please install the tools listed above using your distro package manager or official websites, then re-run."
            return 0
        fi
    fi

    if [ ! -d "$REPO_ROOT/backend/.venv" ]; then
        bash "$REPO_ROOT/scripts/start-no-docker.sh" install
    fi
    bash "$REPO_ROOT/scripts/start-no-docker.sh" start
    show_health_and_open
}

echo "========================================================================="
echo "  CampusLoop One-Click Launcher (Linux)  |  JC2001 Group 5"
echo "========================================================================="
echo "  Project : $REPO_ROOT"
echo ""
echo "  Detected Tools:"
echo "    Docker     : $(has_cmd docker && echo 'Installed' || echo 'Not installed')"
echo "    Node.js    : $(has_cmd node && node --version || echo 'Not installed')"
echo "    Python     : $([ -n "$(find_python312)" ] && $(find_python312) --version || echo 'Not installed (<3.12)')"
echo "    PostgreSQL : $(has_cmd psql && echo 'Installed' || echo 'Not installed')"
echo "    Redis      : $(has_cmd redis-cli && echo 'Installed' || echo 'Not installed')"
echo ""
echo "  Choose Launch Mode:"
echo "    [1] Start with Docker — Full Mode (Recommended, includes MinIO images)"
echo "    [2] Start WITHOUT Docker — Local Fallback (Python + Node + PG + Redis)"
echo "    [3] Stop CampusLoop Safely (Keep all data)"
echo ""
DEFAULT_CHOICE="1"
has_cmd docker || DEFAULT_CHOICE="2"
read -r -p "Enter choice [1/2/3] (default $DEFAULT_CHOICE): " mode
mode="${mode:-$DEFAULT_CHOICE}"

case "$mode" in
    1) run_docker_mode ;;
    2) run_nodocker_mode ;;
    3)
        has_cmd docker && docker info >/dev/null 2>&1 && bash "$REPO_ROOT/scripts/start-local.sh" stop || true
        bash "$REPO_ROOT/scripts/start-no-docker.sh" stop >/dev/null 2>&1 || true
        echo "[DONE] Stopped safely (data preserved)."
        ;;
    *) echo "Invalid choice." ;;
esac
