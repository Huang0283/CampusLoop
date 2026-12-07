#!/usr/bin/env bash
# =============================================================
# CampusLoop — 方案 A：Docker Compose 一键启动（Mac / Linux）
# 适用：macOS 12+ / Ubuntu 20.04+ / Debian 11+
# 前置：Docker Desktop（Mac）或 Docker Engine 24+（Linux）
# 用法：bash scripts/start-local.sh [start|stop|status]
# =============================================================
set -euo pipefail

ACTION="${1:-start}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_PROJECT="campusloop-local"
COMPOSE_ARGS=(-p "$COMPOSE_PROJECT" -f "$REPO_ROOT/docker-compose.yml")
[ -f "$REPO_ROOT/compose.local.yml" ] && COMPOSE_ARGS+=(-f "$REPO_ROOT/compose.local.yml")
PID_DIR="$REPO_ROOT/.codex-tmp/local-pids"
mkdir -p "$PID_DIR"

cd "$REPO_ROOT"

check_docker() {
    if ! command -v docker &>/dev/null; then
        echo "❌ Docker 未找到。"
        echo "   Mac：安装 Docker Desktop → https://www.docker.com/products/docker-desktop/"
        echo "   Ubuntu/Debian：curl -fsSL https://get.docker.com | sh"
        exit 1
    fi
    if ! docker info &>/dev/null; then
        echo "❌ Docker 守护进程未运行，请先启动 Docker Desktop / dockerd。"
        exit 1
    fi
    echo "✅ Docker $(docker --version | awk '{print $3}' | tr -d ',')"
}

ensure_env_secrets() {
    if [ ! -f "$REPO_ROOT/.env" ]; then
        cp "$REPO_ROOT/.env.example" "$REPO_ROOT/.env"
        echo "📄 已从 .env.example 复制 .env，如需自定义请编辑后重新运行。"
    fi

    if command -v python3 &>/dev/null && [ -f "$REPO_ROOT/backend/scripts/init_local.py" ]; then
        python3 "$REPO_ROOT/backend/scripts/init_local.py"
    else
        # Fallback without python3: populate missing AUTH_SIGNING_KEY and BASELINE_RPC_TOKEN via openssl
        if ! grep -q '^AUTH_SIGNING_KEY=.\+' "$REPO_ROOT/.env"; then
            KEY=$(openssl rand -hex 32)
            sed -i.bak "s/^AUTH_SIGNING_KEY=.*/AUTH_SIGNING_KEY=$KEY/" "$REPO_ROOT/.env"
            rm -f "$REPO_ROOT/.env.bak"
        fi
        if ! grep -q '^BASELINE_RPC_TOKEN=.\+' "$REPO_ROOT/.env"; then
            RPC_TOKEN=$(openssl rand -hex 32)
            if grep -q '^BASELINE_RPC_TOKEN=' "$REPO_ROOT/.env"; then
                sed -i.bak "s/^BASELINE_RPC_TOKEN=.*/BASELINE_RPC_TOKEN=$RPC_TOKEN/" "$REPO_ROOT/.env"
                rm -f "$REPO_ROOT/.env.bak"
            else
                printf '\nBASELINE_RPC_TOKEN=%s\n' "$RPC_TOKEN" >> "$REPO_ROOT/.env"
            fi
        fi
        chmod 600 "$REPO_ROOT/.env" 2>/dev/null || true
    fi
}

do_start() {
    check_docker
    ensure_env_secrets

    echo ""
    echo "🚀 启动 CampusLoop..."
    docker compose "${COMPOSE_ARGS[@]}" up -d --build

    echo ""
    echo "⏳ 等待 API 就绪（最多 60 秒）..."
    for i in $(seq 1 30); do
        if curl -sf http://127.0.0.1:8001/ready &>/dev/null; then
            echo "✅ API 已就绪：http://127.0.0.1:8001"
            break
        fi
        sleep 2
        [ "$i" -eq 30 ] && echo "⚠️  API 超时，请运行 docker compose logs api 查看日志。"
    done

    # 启动前端（Vite dev server，固定同源 127.0.0.1:8001 以确保 Cookie 与 CORS 一致）
    if command -v node &>/dev/null; then
        echo ""
        echo "🌐 启动前端开发服务器..."
        if [ -f "$PID_DIR/vite.pid" ]; then
            OLD_PID=$(cat "$PID_DIR/vite.pid")
            kill "$OLD_PID" 2>/dev/null || true
            rm -f "$PID_DIR/vite.pid"
        fi
        cd "$REPO_ROOT/frontend"
        if [ ! -f "$REPO_ROOT/frontend/node_modules/vite/bin/vite.js" ]; then
            NPM_REG="${NPM_CONFIG_REGISTRY:-https://registry.npmjs.org}"
            if [ -z "${NPM_CONFIG_REGISTRY:-}" ] && curl -sf --max-time 2 https://registry.npmmirror.com/-/ping >/dev/null 2>&1; then
                NPM_REG="https://registry.npmmirror.com"
            fi
            echo "📦 使用镜像安装前端依赖 ($NPM_REG)..."
            npm ci --loglevel=info --registry="$NPM_REG" || npm ci --loglevel=info --registry="https://registry.npmjs.org"
        fi
        VITE_API_BASE_URL="http://127.0.0.1:8001" \
            nohup npm run dev -- --host 127.0.0.1 --port 5174 --strictPort \
            > "$REPO_ROOT/.codex-tmp/local-vite.log" 2>&1 &
        VITE_PID=$!
        echo "$VITE_PID" > "$PID_DIR/vite.pid"
        sleep 3
        echo "✅ 前端已启动：http://127.0.0.1:5174  (PID: $VITE_PID)"
        echo "   前端日志：.codex-tmp/local-vite.log"
    else
        echo "⚠️  Node.js 未找到，前端需手动启动："
        echo "   cd frontend && npm install && VITE_API_BASE_URL=http://127.0.0.1:8001 npm run dev -- --host 127.0.0.1 --port 5174"
    fi

    echo ""
    echo "================================================"
    echo "  CampusLoop 已启动"
    echo "  前端市场：  http://127.0.0.1:5174"
    echo "  后端 API：  http://127.0.0.1:8001"
    echo "  API 文档：  http://127.0.0.1:8001/docs"
    echo "================================================"
}

do_stop() {
    if [ -f "$PID_DIR/vite.pid" ]; then
        VITE_PID=$(cat "$PID_DIR/vite.pid")
        kill "$VITE_PID" 2>/dev/null && echo "🛑 已停止前端 (PID $VITE_PID)" || true
        rm -f "$PID_DIR/vite.pid"
    fi
    check_docker
    echo "🛑 停止 CampusLoop..."
    docker compose "${COMPOSE_ARGS[@]}" stop
    echo "✅ 已停止（数据卷保留）。"
}

do_status() {
    check_docker
    docker compose "${COMPOSE_ARGS[@]}" ps
    if [ -f "$PID_DIR/vite.pid" ] && kill -0 "$(cat "$PID_DIR/vite.pid")" 2>/dev/null; then
        echo "✅ 前端 Vite 运行中 (PID $(cat "$PID_DIR/vite.pid")) → http://127.0.0.1:5174"
    else
        echo "ℹ️  前端 Vite 未在运行。"
    fi
}

case "$ACTION" in
    start)  do_start ;;
    stop)   do_stop ;;
    status) do_status ;;
    *)      echo "用法：bash scripts/start-local.sh [start|stop|status]" ;;
esac
