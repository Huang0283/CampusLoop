#!/usr/bin/env bash
# =========================================================================
# CampusLoop One-Click Guided Launcher (macOS — Apple Silicon & Intel)
# Supports: Mode A (Docker Full Stack) & Mode B (No-Docker Local Fallback)
# Auto-detects missing tools, offers Homebrew auto-install or opens official
# download websites, checks service health, and opens http://127.0.0.1:5174/
# =========================================================================
set -euo pipefail

# Ensure Homebrew paths are visible even when double-clicked from Finder
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

# Auto-enable Tsinghua Homebrew mirror when reachable for 10x faster installs in China
if [ -z "${HOMEBREW_API_DOMAIN:-}" ] && curl -sfI --max-time 2 https://mirrors.tuna.tsinghua.edu.cn/homebrew-bottles/api/formula.jws.json >/dev/null 2>&1; then
    export HOMEBREW_API_DOMAIN="https://mirrors.tuna.tsinghua.edu.cn/homebrew-bottles/api"
    export HOMEBREW_BOTTLE_DOMAIN="https://mirrors.tuna.tsinghua.edu.cn/homebrew-bottles"
    export HOMEBREW_PIP_INDEX_URL="https://pypi.tuna.tsinghua.edu.cn/simple"
    echo "[MIRROR] Using Tsinghua TUNA mirror for fast Homebrew/PyPI downloads."
fi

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
    echo "[ERROR] Could not locate CampusLoop/ folder. Please unzip the entire archive first."
    read -r -p "Press Enter to close..."
    exit 1
fi

cd "$REPO_ROOT"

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

ensure_docker_running_mac() {
    if docker info >/dev/null 2>&1; then
        echo "  [OK] Docker engine is running."
        return 0
    fi
    if [ -d "/Applications/Docker.app" ]; then
        echo "  [WAIT] Starting Docker Desktop..."
        open -a Docker || true
        for i in $(seq 1 40); do
            sleep 3
            if docker info >/dev/null 2>&1; then
                echo "  [OK] Docker Desktop is ready."
                return 0
            fi
            echo "         Waiting for Docker engine ($((i * 3))s/120s)..."
        done
        echo "  [ERROR] Docker Desktop did not become ready within 120s."
        return 1
    fi
    return 1
}

show_health_and_open() {
    echo ""
    echo "=== Live Health Check ==="
    if curl -sf http://127.0.0.1:8001/ready >/dev/null 2>&1; then
        echo "  [HEALTHY] Backend API + DB + Redis (http://127.0.0.1:8001/ready)"
    else
        echo "  [WARN   ] Backend API still warming up — check logs if needed."
    fi
    if curl -sf http://127.0.0.1:5174/ >/dev/null 2>&1; then
        echo "  [HEALTHY] Frontend Animated Homepage (http://127.0.0.1:5174/)"
        open "http://127.0.0.1:5174/" >/dev/null 2>&1 || true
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
    if ! has_cmd docker && [ ! -d "/Applications/Docker.app" ]; then
        missing+=("Docker Desktop -> https://www.docker.com/products/docker-desktop/")
    fi
    if [ "$(node_major)" -lt 20 ]; then
        missing+=("Node.js 20+    -> https://nodejs.org/")
    fi

    if [ "${#missing[@]}" -gt 0 ]; then
        echo ""
        echo "[MISSING TOOLS FOR DOCKER MODE]"
        for m in "${missing[@]}"; do echo "  - $m"; done
        echo ""
        if has_cmd brew; then
            echo "  [1] Auto-install via Homebrew (brew install --cask docker; brew install node@20)"
        fi
        echo "  [2] Open official download websites in Safari/Browser"
        echo "  [3] Switch to No-Docker Local Mode instead"
        read -r -p "Choose [1/2/3]: " ch
        if [ "$ch" = "1" ] && has_cmd brew; then
            has_cmd docker || [ -d "/Applications/Docker.app" ] || brew install --cask docker
            [ "$(node_major)" -ge 20 ] || brew install node@20
            echo "[INFO] Installed! Open Docker Desktop once, then re-run this launcher."
            return 0
        elif [ "$ch" = "2" ]; then
            has_cmd docker || [ -d "/Applications/Docker.app" ] || open "https://www.docker.com/products/docker-desktop/"
            [ "$(node_major)" -ge 20 ] || open "https://nodejs.org/"
            echo "[INFO] Official download pages opened. After installing, double-click this file again."
            return 0
        elif [ "$ch" = "3" ]; then
            run_nodocker_mode
            return $?
        fi
        return 1
    fi

    ensure_docker_running_mac || return 1
    bash "$REPO_ROOT/scripts/start-local.sh" start
    show_health_and_open
}

run_nodocker_mode() {
    local py_cmd
    py_cmd="$(find_python312)"
    local missing_brew=()
    local missing_urls=()

    if [ -z "$py_cmd" ]; then
        missing_brew+=("python@3.12")
        missing_urls+=("https://www.python.org/downloads/")
    fi
    if [ "$(node_major)" -lt 20 ]; then
        missing_brew+=("node@20")
        missing_urls+=("https://nodejs.org/")
    fi
    if ! has_cmd psql; then
        missing_brew+=("postgresql@16")
        missing_urls+=("https://postgresapp.com/")
    fi
    if ! has_cmd redis-cli; then
        missing_brew+=("redis")
        missing_urls+=("https://redis.io/downloads/")
    fi

    if [ "${#missing_brew[@]}" -gt 0 ]; then
        echo ""
        echo "[MISSING TOOLS FOR NO-DOCKER MODE]: ${missing_brew[*]}"
        if has_cmd brew; then
            read -r -p "Auto-install missing tools with Homebrew now? [Y/n]: " ans
            if [ "${ans:-Y}" = "Y" ] || [ "${ans:-Y}" = "y" ]; then
                brew install "${missing_brew[@]}"
                brew services start postgresql@16 >/dev/null 2>&1 || true
                brew services start redis >/dev/null 2>&1 || true
                export PATH="/opt/homebrew/opt/postgresql@16/bin:/opt/homebrew/opt/node@20/bin:$PATH"
            else
                for u in "${missing_urls[@]}"; do open "$u" >/dev/null 2>&1 || true; done
                echo "Opened official download sites. Install them, then re-run."
                return 0
            fi
        else
            echo "Homebrew is not installed. Official installers:"
            echo "  - Homebrew (optional 1-line manager): https://brew.sh/"
            for u in "${missing_urls[@]}"; do
                echo "  - $u"
                open "$u" >/dev/null 2>&1 || true
            done
            echo "Opened official download pages in your browser. After installing, re-run."
            return 0
        fi
    fi

    brew services start postgresql@16 >/dev/null 2>&1 || true
    brew services start redis >/dev/null 2>&1 || true
    if [ ! -d "$REPO_ROOT/backend/.venv" ]; then
        bash "$REPO_ROOT/scripts/start-no-docker.sh" install
    fi
    bash "$REPO_ROOT/scripts/start-no-docker.sh" start
    show_health_and_open
}

echo "========================================================================="
echo "  CampusLoop One-Click Launcher (macOS)  |  JC2001 Group 5"
echo "========================================================================="
echo "  Project : $REPO_ROOT"
echo ""
echo "  Detected Tools:"
echo "    Docker     : $(has_cmd docker && echo 'Installed' || ([ -d /Applications/Docker.app ] && echo 'App Installed' || echo 'Not installed'))"
echo "    Node.js    : $(has_cmd node && node --version || echo 'Not installed')"
echo "    Python     : $([ -n "$(find_python312)" ] && $(find_python312) --version || echo 'Not installed (<3.12)')"
echo "    Homebrew   : $(has_cmd brew && echo 'Installed' || echo 'Not installed')"
echo ""
echo "  Choose Launch Mode:"
echo "    [1] Start with Docker — Full Mode (Recommended, includes MinIO images)"
echo "    [2] Start WITHOUT Docker — Local Fallback (Python + Node + PG + Redis)"
echo "    [3] Stop CampusLoop Safely (Keep all data)"
echo ""
DEFAULT_CHOICE="1"
if ! has_cmd docker && [ ! -d "/Applications/Docker.app" ]; then
    DEFAULT_CHOICE="2"
fi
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

echo ""
read -r -p "Press Enter to close this window..."
