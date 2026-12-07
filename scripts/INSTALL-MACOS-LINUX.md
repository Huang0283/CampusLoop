# CampusLoop — macOS / Linux 安装指南

> 课程交付版本：main@f5a5e29  
> 本指南提供两种方案，老师可根据本机环境选择。

---

## 方案对比

| | 方案 A：Docker Compose | 方案 B：无 Docker 本地安装 |
|---|---|---|
| **前置要求** | Docker Desktop / Docker Engine | Python 3.12 + Node.js 20 + PostgreSQL 16 + Redis 7 |
| **步骤** | 2条命令 | 1条命令（自动安装） |
| **图片上传** | ✅ 完整支持 | ⚠️ 需额外安装 MinIO |
| **语义搜索** | ✅ 完整支持 | ⚠️ 降级为关键词搜索（不影响核心交易） |
| **推荐场景** | 评审/演示 | Docker 不可用时 |

---

## 方案 A：Docker Compose（推荐）

### 1. 安装 Docker

**macOS：**
```bash
# 下载 Docker Desktop（免费）
open https://www.docker.com/products/docker-desktop/
# 安装后启动 Docker Desktop，等待状态栏图标变绿
```

**Ubuntu / Debian：**
```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER   # 免 sudo 运行 docker
newgrp docker
```

### 2. 一键启动

```bash
# 克隆仓库（或解压提交的 ZIP 包）
cd CampusLoop

# 启动（首次约需 3-5 分钟下载镜像）
bash scripts/start-local.sh start

# 访问
open http://127.0.0.1:5174   # 市场前端
open http://127.0.0.1:8001/docs  # API 文档
```

### 3. 停止

```bash
bash scripts/start-local.sh stop
```

### 4. 国内镜像加速（拉取超时时）

```bash
# 编辑 Docker 守护进程配置
sudo tee /etc/docker/daemon.json <<EOF
{"registry-mirrors": ["https://docker.m.daocloud.io"]}
EOF
sudo systemctl restart docker   # Linux
# macOS：Docker Desktop → Settings → Docker Engine → 粘贴上面内容 → Apply
```

---

## 方案 B：无 Docker 本地安装

### 1. 安装前置依赖

**macOS（使用 Homebrew）：**
```bash
# 安装 Homebrew（若未安装）
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# 安装所有依赖
brew install python@3.12 node@20 postgresql@16 redis

# 启动数据库服务
brew services start postgresql@16
brew services start redis

# 将 Python 3.12 加入 PATH
echo 'export PATH="/opt/homebrew/opt/python@3.12/bin:$PATH"' >> ~/.zshrc
echo 'export PATH="/opt/homebrew/opt/node@20/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

**Ubuntu 20.04 / 22.04 / 24.04：**
```bash
# Python 3.12
sudo apt update
sudo apt install -y software-properties-common
sudo add-apt-repository ppa:deadsnakes/ppa -y
sudo apt install -y python3.12 python3.12-venv python3.12-dev

# Node.js 20
curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt install -y nodejs

# PostgreSQL 16
sudo sh -c 'echo "deb http://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main" > /etc/apt/sources.list.d/pgdg.list'
wget -qO- https://www.postgresql.org/media/keys/ACCC4CF8.asc | sudo tee /etc/apt/trusted.gpg.d/pgdg.asc
sudo apt update && sudo apt install -y postgresql-16

# Redis 7
sudo apt install -y redis-server

# 启动服务
sudo systemctl start postgresql redis-server
sudo systemctl enable postgresql redis-server
```

### 2. 一键安装 + 启动

```bash
cd CampusLoop

# 安装（首次，约3-5分钟）
bash scripts/start-no-docker.sh install

# 启动
bash scripts/start-no-docker.sh start

# 访问
open http://127.0.0.1:5174   # macOS
xdg-open http://127.0.0.1:5174  # Linux
```

### 3. 停止 / 重置

```bash
# 停止
bash scripts/start-no-docker.sh stop

# 重置数据库（清空所有数据，重新写入演示数据）
bash scripts/start-no-docker.sh reset
```

### 4. 方案 B 的功能差异说明

| 功能 | 状态 | 说明 |
|---|---|---|
| 注册/登录/交易/聊天/举报 | ✅ 完整 | 核心交易流程不受影响 |
| 关键词搜索 | ✅ 完整 | M7 词法搜索正常 |
| 语义搜索 | ⚠️ 降级 | pgvector 安装后可用；降级时前端有明确提示 |
| 价格建议（规则基线） | ✅ 完整 | 基于成色折旧的规则区间 |
| 商品图片上传 | ⚠️ 不可用 | 需额外安装 MinIO |
| 举报附件 | ⚠️ 不可用 | 同上 |
| 管理后台 | ✅ 完整 | 除图片外全部功能正常 |

> **评审建议**：如仅用于功能评审，方案 B 足以验证所有核心交易流程；
> 如需完整演示图片和语义搜索，建议使用方案 A（Docker）。

---

## 常见问题

**Q：方案 A 拉取镜像失败？**  
A：见"国内镜像加速"一节，配置镜像源后重试。

**Q：方案 B 提示 `psql: error: connection refused`？**  
```bash
# macOS
brew services restart postgresql@16
# Linux
sudo systemctl restart postgresql
```

**Q：方案 B 提示 `Role "postgres" does not exist`（macOS）？**  
```bash
# macOS 的 PostgreSQL 默认用当前用户，无 postgres 超级用户
createuser -s postgres 2>/dev/null || true
```

**Q：端口 5432 / 6379 被占用？**  
```bash
lsof -i :5432   # 查看占用进程
lsof -i :6379
```

**Q：前端启动后页面空白或登录无法保持？**  
确认通过 `http://127.0.0.1:5174` 访问，且 `.env` 中 `VITE_API_BASE_URL=http://127.0.0.1:8001`（避免 `127.0.0.1` 与 `localhost` 跨主机导致 SameSite=Strict Cookie 无法携带），然后重启前端：
```bash
bash scripts/start-no-docker.sh stop
bash scripts/start-no-docker.sh start
```

---

*维护人：CampusTrade Labs Group 5 · JC2001 · 基线 main@f5a5e29*
