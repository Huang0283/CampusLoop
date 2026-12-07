#!/usr/bin/env bash
# =============================================================
# CampusLoop — 方案 B：无 Docker 本地安装（Mac / Linux）
# 适用：macOS 12+ / Ubuntu 20.04+ / Debian 11+
# 前置：Python 3.12 + Node.js 20 + PostgreSQL 16 + Redis 7
# 用法：bash scripts/start-no-docker.sh [install|start|stop|reset]
# =============================================================
set -euo pipefail

ACTION="${1:-install}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENV="$REPO_ROOT/backend/.venv"
PID_DIR="$REPO_ROOT/.codex-tmp/no-docker-pids"
mkdir -p "$PID_DIR"

# ─── 颜色 ────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
ok()   { echo -e "${GREEN}✅ $*${NC}"; }
warn() { echo -e "${YELLOW}⚠️  $*${NC}"; }
err()  { echo -e "${RED}❌ $*${NC}"; exit 1; }

# 兼容 macOS BSD 与 GNU/Linux 的 .env 安全加载（禁止使用 GNU 专有 xargs -d）
load_env() {
    if [ ! -f "$REPO_ROOT/.env" ]; then
        err "未找到 $REPO_ROOT/.env，请先运行：bash scripts/start-no-docker.sh install"
    fi
    set -a
    # shellcheck disable=SC1091
    source "$REPO_ROOT/.env"
    set +a
}

set_env_var() {
    local key="$1"
    local val="$2"
    local file="$REPO_ROOT/.env"
    if grep -q "^${key}=" "$file"; then
        sed -i.bak "s|^${key}=.*|${key}=${val}|" "$file"
        rm -f "${file}.bak"
    else
        printf '\n%s=%s\n' "$key" "$val" >> "$file"
    fi
}

# ─── 依赖检查 ─────────────────────────────────────────────────
check_prereqs() {
    echo "🔍 检查前置依赖..."

    PY=""
    for cmd in python3.12 python3.13 python3 python; do
        if command -v "$cmd" &>/dev/null; then
            VER=$("$cmd" --version 2>&1 | awk '{print $2}')
            MAJOR=$(echo "$VER" | cut -d. -f1)
            MINOR=$(echo "$VER" | cut -d. -f2)
            if [ "$MAJOR" -eq 3 ] && [ "$MINOR" -ge 12 ] && [ "$MINOR" -le 13 ]; then
                PY="$cmd"; break
            fi
        fi
    done
    [ -z "$PY" ] && err "需要 Python 3.12 或 3.13（3.14 尚无全部预编译二进制轮子）。
  Mac：brew install python@3.12
  Ubuntu：sudo apt install python3.12 python3.12-venv python3.12-dev"
    ok "Python $($PY --version)"

    if ! command -v node &>/dev/null; then
        err "需要 Node.js 20+。
  Mac：brew install node@20
  Ubuntu：curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash - && sudo apt install -y nodejs"
    fi
    NODE_VER=$(node --version | tr -d 'v' | cut -d. -f1)
    [ "$NODE_VER" -lt 20 ] && err "需要 Node.js 20+，当前 $(node --version)。"
    ok "Node.js $(node --version)"

    if ! command -v psql &>/dev/null; then
        warn "psql 未找到，请先安装并启动 PostgreSQL 16。
  Mac：brew install postgresql@16 && brew services start postgresql@16
  Ubuntu：sudo apt install postgresql-16 && sudo systemctl start postgresql"
        err "PostgreSQL 未安装，终止。"
    fi
    ok "PostgreSQL $(psql --version | awk '{print $3}')"

    if ! command -v redis-cli &>/dev/null; then
        warn "redis-cli 未找到，请先安装并启动 Redis 7。
  Mac：brew install redis && brew services start redis
  Ubuntu：sudo apt install redis-server && sudo systemctl start redis"
        err "Redis 未安装，终止。"
    fi
    ok "Redis $(redis-cli --version | awk '{print $2}')"

    export PY
}

# ─── 安装步骤 ─────────────────────────────────────────────────
do_install() {
    check_prereqs

    echo ""
    echo "📦 1/5  创建 Python 虚拟环境..."
    "$PY" -m venv "$VENV"
    # shellcheck disable=SC1091
    source "$VENV/bin/activate"
    PIP_ARGS=()
    if [ -z "${PIP_INDEX_URL:-}" ]; then
        for pair in \
            "https://mirrors.aliyun.com/pypi/simple/|mirrors.aliyun.com" \
            "https://mirrors.cloud.tencent.com/pypi/simple/|mirrors.cloud.tencent.com" \
            "https://pypi.mirrors.ustc.edu.cn/simple/|pypi.mirrors.ustc.edu.cn" \
            "https://pypi.tuna.tsinghua.edu.cn/simple/|pypi.tuna.tsinghua.edu.cn"; do
            M_URL="${pair%%|*}"
            M_HOST="${pair##*|}"
            if curl -sfI --max-time 2 "$M_URL" >/dev/null 2>&1; then
                echo "   使用国内 PyPI 加速源 ($M_HOST)..."
                PIP_ARGS=(-i "$M_URL" --trusted-host "$M_HOST")
                break
            fi
        done
    fi
    pip install --progress-bar on "${PIP_ARGS[@]}" -r "$REPO_ROOT/backend/requirements.txt" || pip install --progress-bar on -r "$REPO_ROOT/backend/requirements.txt"
    ok "后端依赖安装完成"

    echo ""
    echo "📦 2/5  安装前端依赖..."
    cd "$REPO_ROOT/frontend"
    NPM_REG="${NPM_CONFIG_REGISTRY:-https://registry.npmjs.org}"
    if [ -z "${NPM_CONFIG_REGISTRY:-}" ] && curl -sf --max-time 2 https://registry.npmmirror.com/-/ping >/dev/null 2>&1; then
        NPM_REG="https://registry.npmmirror.com"
        echo "   使用国内 npm 镜像 ($NPM_REG)..."
    fi
    npm ci --loglevel=info --registry="$NPM_REG" || npm ci --loglevel=info --registry="https://registry.npmjs.org"
    ok "前端依赖安装完成"

    echo ""
    echo "🗄️  3/5  初始化数据库..."
    psql -U postgres -c "CREATE USER campusloop WITH PASSWORD 'campusloop';" 2>/dev/null || true
    psql -U postgres -c "CREATE DATABASE campusloop OWNER campusloop;" 2>/dev/null || true
    if ! psql -U postgres -c '\q' 2>/dev/null; then
        PGUSER=$(whoami)
        psql -U "$PGUSER" -c "CREATE USER campusloop WITH PASSWORD 'campusloop';" 2>/dev/null || true
        psql -U "$PGUSER" -c "CREATE DATABASE campusloop OWNER campusloop;" 2>/dev/null || true
    fi
    psql -U campusloop -d campusloop -c "CREATE EXTENSION IF NOT EXISTS vector;" 2>/dev/null || \
        warn "pgvector 扩展未安装，语义搜索将降级为关键词搜索（不影响核心交易）。"
    ok "数据库准备完成"

    echo ""
    echo "📄 4/5  生成 .env 配置文件..."
    cd "$REPO_ROOT"
    if [ ! -f .env ]; then
        cp .env.example .env
    fi
    # 使用官方 init_local.py 写入高熵 AUTH_SIGNING_KEY 与 BASELINE_RPC_TOKEN（保留已有非空值）
    python3 "$REPO_ROOT/backend/scripts/init_local.py"
    set_env_var "DATABASE_URL" "postgresql+psycopg://campusloop:campusloop@127.0.0.1:5432/campusloop"
    set_env_var "REDIS_URL" "redis://127.0.0.1:6379/0"
    set_env_var "MINIO_ENDPOINT" "127.0.0.1:9000"
    set_env_var "S3_PUBLIC_BASE_URL" "http://127.0.0.1:9000/campusloop-public"
    set_env_var "VITE_API_BASE_URL" "http://127.0.0.1:8001"
    set_env_var "CORS_ORIGINS" "http://127.0.0.1:5174,http://localhost:5174,http://localhost:5173"
    ok ".env 已生成"

    echo ""
    echo "🗄️  5/5  运行数据库迁移 + 演示数据..."
    cd "$REPO_ROOT/backend"
    load_env
    alembic upgrade head
    PYTHONPATH="$REPO_ROOT/backend:$REPO_ROOT" python3 "$REPO_ROOT/backend/scripts/seed.py" --if-empty --skip-media
    ok "数据库迁移与演示数据准备完成"

    echo ""
    echo "================================================"
    echo "  安装完成！运行以下命令启动服务："
    echo "  bash scripts/start-no-docker.sh start"
    echo "================================================"
}

# ─── 启动服务 ─────────────────────────────────────────────────
do_start() {
    [ ! -d "$VENV" ] && err "未找到虚拟环境，请先运行：bash scripts/start-no-docker.sh install"
    # shellcheck disable=SC1091
    source "$VENV/bin/activate"

    pg_isready -h 127.0.0.1 -p 5432 &>/dev/null || pg_isready -h localhost -p 5432 &>/dev/null || \
        err "PostgreSQL 未运行。
  Mac：brew services start postgresql@16
  Ubuntu：sudo systemctl start postgresql"
    redis-cli ping &>/dev/null || \
        err "Redis 未运行。
  Mac：brew services start redis
  Ubuntu：sudo systemctl start redis"

    if ! curl -sf http://127.0.0.1:9000/minio/health/live &>/dev/null; then
        echo "🖼️  启动内置本地静态媒体/S3 服务 (127.0.0.1:9000，支持 381 件商品原图 + 图片上传)..."
        nohup python3 "$REPO_ROOT/scripts/launcher/local_media_shim.py" \
            --host 127.0.0.1 --port 9000 --storage-dir "$REPO_ROOT/.codex-tmp/no-docker-media" \
            > "$REPO_ROOT/.codex-tmp/media-shim.log" 2>&1 &
        echo $! > "$PID_DIR/media.pid"
        ok "本地媒体服务已启动 (PID $(cat "$PID_DIR/media.pid"))"
    fi

    echo "🚀 启动后端 API + 内嵌 M7/M8 基线与匹配 Worker (127.0.0.1:8001)..."
    cd "$REPO_ROOT/backend"
    load_env
    PYTHONPATH="$REPO_ROOT/backend:$REPO_ROOT" \
    API_HOST="127.0.0.1" \
    API_PORT="8001" \
    MATCHING_WORKER_INPROCESS="true" \
    BASELINE_INPROCESS="true" \
        nohup python3 "$REPO_ROOT/backend/scripts/serve.py" \
        > "$REPO_ROOT/.codex-tmp/api.log" 2>&1 &
    echo $! > "$PID_DIR/api.pid"
    ok "后端已启动 (PID $(cat "$PID_DIR/api.pid"))"

    echo "🚀 启动前端开发服务器 (127.0.0.1:5174)..."
    cd "$REPO_ROOT/frontend"
    VITE_API_BASE_URL="http://127.0.0.1:8001" \
        nohup npm run dev -- --host 127.0.0.1 --port 5174 --strictPort \
        > "$REPO_ROOT/.codex-tmp/vite.log" 2>&1 &
    echo $! > "$PID_DIR/vite.pid"
    ok "前端已启动 (PID $(cat "$PID_DIR/vite.pid"))"

    echo ""
    echo "⏳ 等待服务就绪..."
    for i in $(seq 1 15); do
        if curl -sf http://127.0.0.1:8001/ready &>/dev/null; then
            ok "API 就绪：http://127.0.0.1:8001"
            break
        fi
        sleep 1
        [ "$i" -eq 15 ] && warn "API 尚未响应，查看日志：cat .codex-tmp/api.log"
    done

    echo ""
    echo "================================================"
    echo "  CampusLoop 已启动（无 Docker 模式）"
    echo "  前端市场：  http://127.0.0.1:5174"
    echo "  后端 API：  http://127.0.0.1:8001"
    echo "  API 文档：  http://127.0.0.1:8001/docs"
    echo "  媒体服务：  http://127.0.0.1:9000（内置 S3 垫片：381 件演示商品图 + 图片上传均可用）"
    echo "  日志：      .codex-tmp/api.log / vite.log / media-shim.log"
    echo "  停止服务：  bash scripts/start-no-docker.sh stop"
    echo "================================================"
}

# ─── 停止服务 ─────────────────────────────────────────────────
do_stop() {
    echo "🛑 停止后端、前端与本地媒体服务..."
    for svc in api vite media; do
        PID_FILE="$PID_DIR/$svc.pid"
        if [ -f "$PID_FILE" ]; then
            PID=$(cat "$PID_FILE")
            kill "$PID" 2>/dev/null && ok "已停止 $svc (PID $PID)" || warn "$svc 进程不存在"
            rm -f "$PID_FILE"
        else
            warn "$svc PID 文件不存在，可能已停止。"
        fi
    done
}

# ─── 重置数据库 ───────────────────────────────────────────────
do_reset() {
    warn "这将删除所有数据并重新初始化！3秒后继续，Ctrl+C 取消..."
    sleep 3
    # shellcheck disable=SC1091
    source "$VENV/bin/activate"
    cd "$REPO_ROOT/backend"
    load_env
    alembic downgrade base
    alembic upgrade head
    PYTHONPATH="$REPO_ROOT/backend:$REPO_ROOT" python3 "$REPO_ROOT/backend/scripts/seed.py" --skip-media
    ok "数据库已重置，演示数据已重新写入。"
}

case "$ACTION" in
    install) do_install ;;
    start)   do_start ;;
    stop)    do_stop ;;
    reset)   do_reset ;;
    *) echo "用法：bash scripts/start-no-docker.sh [install|start|stop|reset]" ;;
esac
