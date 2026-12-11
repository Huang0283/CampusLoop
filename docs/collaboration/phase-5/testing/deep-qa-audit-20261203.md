# CampusLoop 全面深度质量、安全、边界与跳转审计记录（2026-12-03）

## 1. 审计范围与版本边界

- **基础提交**：复测开始时的 `main` 工作基线（原记录写作 `056ba0b077d64263fa5f7d09d797a7ba5ef9c57d`，该 SHA 不在当前仓库历史中，无法追溯；本记录的修复已随 `b8224fb` 合入，跨平台脚本随 `e947573` 合入，课程交付版本为 `main@e947573`）。复测对象包含跨平台 macOS/Linux 安装脚本（ `scripts/start-local.sh`、`scripts/start-no-docker.sh` 与 `scripts/INSTALL-MACOS-LINUX.md`）。
- **当前状态**：本记录对应的全部代码修复与新增回归测试已合入 `main`（本机已有日常 5174、T1 5185、T2 5184 Docker 容器需在下次启动 Docker 后按第 4 节保留数据重建镜像以同步至同一修订号）。
- **隔离验收原则**：全部后端集成测试、边界探测与全栈 Playwright E2E 均在临时独立容器（独立 PostgreSQL `campusloop_audit_deepqa2`、Redis DB14、独立 MinIO `127.0.0.1:29090`）上执行，测试完成后已清理临时容器。**未触碰日常账号数据库、T1 `permission/run2`、T2 `business/run2` 及任何既有媒体持久卷**；历史验收证据保留原 SHA 不改写。
- **界面约束**：严格遵守 [界面保持与恢复规范](../../../development/interface-restoration.md)，未更改既有获批页面布局，未引入 Mock 兜底数据。

---

## 2. 发现并修复的问题清单

### 2.1 跨平台启动与交付脚本缺陷（macOS / Linux）

| # | 位置 | 原问题与影响 | 修复方案 |
|---|---|---|---|
| S1 | `scripts/start-local.sh` | 未生成 `BASELINE_RPC_TOKEN` 与 `AUTH_SIGNING_KEY` 完整密钥，干净机器首次 `docker compose up` 直接失败；未给 Vite 显式注入 `VITE_API_BASE_URL=http://127.0.0.1:8001`，导致 `127.0.0.1:5174` 请求默认 `http://localhost:8001` 触发 `SameSite=Strict` Cookie 跨主机丢失；未记录 Vite PID，`stop` 无法关闭前端进程 | 调用 `backend/scripts/init_local.py`（附 `openssl` 兜底）补齐双密钥；启动 Vite 时固定传入 `VITE_API_BASE_URL=http://127.0.0.1:8001`；将 Vite PID 写入 `.codex-tmp/local-pids/vite.pid` 并在 `stop` / `status` 中联动管理 |
| S2 | `scripts/start-no-docker.sh` | 使用 GNU 专有 `xargs -d '\n'` 在 macOS BSD 环境下直接报错；未写入 `127.0.0.1` 同源环境变量；`seed` 占位空实现未写入演示账号与商品；仅起 `uvicorn` 而未运行 M7/M8 智能基线与匹配 worker | 改用 POSIX 兼容 `set -a; source "$REPO_ROOT/.env"; set +a`；调用 `init_local.py` 生成密钥并配置同源 `127.0.0.1` CORS/API 地址；通过新增 `seed.py --if-empty --skip-media` 写入演示数据；改用 `backend/scripts/serve.py`（支持 `API_HOST` / `API_PORT` 环境变量）拉起完整 API + M7/M8 基线与匹配 worker |
| S3 | `scripts/INSTALL-MACOS-LINUX.md`、`.gitattributes` | FAQ 示例将 `VITE_API_BASE_URL` 误写为 `http://localhost:8001` 与 `127.0.0.1:5174` 冲突；`.gitattributes` 仅锁定 `backend/scripts/*.sh` 为 LF，未锁定 `scripts/*.sh`，Windows 导出压缩包可能注入 CRLF 导致 macOS/Linux `bash` 报错 | 修正 FAQ 为 `http://127.0.0.1:8001`；在 `.gitattributes` 增加 `scripts/*.sh text eol=lf` |

### 2.2 前端页面跳转、返回链与回环缺陷

| # | 位置 | 原问题与影响 | 修复方案 |
|---|---|---|---|
| N1 | `frontend/src/live/BackLink.tsx` | `appPath()` 白名单缺少 `/orders`，从 `/orders/:id` 进入 `/product/:id` 后点击返回会丢失来源并错跳 `/market`；缺少提交重定向专用的 `returnState` 解包辅助函数 | 将 `orders` 加入 `appPath()` 允许前缀；新增 `returnStateFor(state, targetPath)`，在提交后 `replace: true` 重定向时安全保留外层来源且阻断自回环 |
| N2 | `frontend/src/live/TransactionPages.tsx` | 面交预约 `MeetupPage` 保存后使用普通 `navigate`（非 `replace`）且未保留原 `returnState`，浏览器后退会再次跳回 `/meetup`，点击页内返回会丢失 `/transactions?role=buyer&status=BOOKED` 等筛选条件；订单空态入口未传 `returnState` | 改用 `navigate(destination, { replace: true, state: returnStateFor(location.state, destination) })`，并为空态发布/聊天链接补传 `returnState` |
| N3 | `frontend/src/live/MarketPages.tsx` | 商品发布/编辑页与求购发布/编辑页保存后未 `replace` 且未透传来源状态，导致浏览器后退重新落入编辑表单或丢失 `/my-products`、`/wanted?...` 返回链；求购编辑页缺少参数化兜底路径；商品详情访客登录未带 `location.search`；求购分页拼接空 `query=` | 表单保存统一使用 `replace: true` + `returnStateFor(...)`；求购编辑兜底路径改为 `id ? /wanted/${id} : /wanted`；访客登录透传完整 `pathname + search`；分页省略空 `query` |
| N4 | `frontend/src/live/ChatPages.tsx` | 聊天顶栏切换商品/求购上下文时覆盖掉 `location.state`，导致切换一次上下文后无法返回入口页；报价卡片“查看订单”、接受报价跳转及求购卡片未携带 `returnState` | 上下文切换保持 `state: location.state`；订单与求购外链统一透传 `returnState` |
| N5 | `frontend/src/live/AccountPages.tsx`、`frontend/src/live/common.tsx` | 普通学生从 `/admin*` 被重定向至 `/login` 后，登录后仍跳回 `/admin` 直接撞 403；`/login` 与 `/register` 互相切换未用 `replace` 形成后退乒乓；顶栏“注册”入口未传递 `from`；管理员误入学生路由触发 403 时缺少直达管理后台的返回按钮 | 学生登录后拦截 `/admin*` 回跳并安全落到 `/market`；登录/注册互跳使用 `replace`；顶栏注册入口补传 `from`；403 `Guard` 对管理员同时展示“返回管理后台”与“返回首页”（已补英文映射） |

### 2.3 后端安全、边界输入、资源泄露与通知链接缺陷

| # | 位置 | 原问题与影响 | 修复方案 |
|---|---|---|---|
| B1 | `backend/app/services/business.py` 及 `market.py`、`auth.py`、`transactions.py`、`intelligence.py`、`media.py`、`moderation.py`、`services/moderation.py` | 13 处路径参数/查询游标直接将超大 Python `int`（超出 PostgreSQL 64 位有符号整型上限）传入数据库，实测触发 `NumericValueOutOfRange` 并向外暴露为 **HTTP 503 `SERVICE_UNAVAILABLE`** | 在 `business.py` 定义 `INT64_MAX` 与 `valid_id()` 并在 `load()` 及上述 13 处入口统一校验；越界 ID 规范返回 **404 / 204 / 422**，实测 5xx 降为 0 |
| B2 | `backend/app/api/routes/market.py`、`auth.py`、`moderation.py` | 分页 `page` 无上限，超大页码（如 `page=99999999999999999999999`）触发 SQL `OFFSET` BIGINT 溢出并返回 **503** | 将分页参数统一约束为 `Query(ge=1, le=1_000_000)`，超界统一返回 **422** |
| B3 | `backend/app/api/routes/market.py`、`governance.py`、`intelligence.py` | 商品搜索手工转义 `%`/`_` 漏掉反斜杠 `\`；搜索关键词和价格建议入参 `category`/`condition`/`description` 无长度上限 | 改用 SQLAlchemy `icontains(..., autoescape=True)`；为商品/求购/后台队列搜索增加 `SearchQuery = Annotated[str, Query(max_length=200)]`；为 `PriceInput` 增加字段长度上限（`64` / `64` / `3000`） |
| B4 | `backend/app/main.py` | JSON 中间件按大小写敏感比较 `Content-Type`，导致合法 RFC 9110 请求头（如 `Application/JSON; charset=utf-8`）误报 **415** | 改为 `.strip().lower() != "application/json"` 规范化校验 |
| B5 | `backend/app/api/routes/system.py` | `/health` 探针中 `check_redis()` 每次调用新建 `Redis.from_url(...)` 连接池未关闭且未设连接超时，长期轮询易造成 socket/FD 泄露 | 改用 `with Redis.from_url(..., socket_connect_timeout=settings.redis_socket_timeout_seconds) as client:` |
| B6 | `backend/app/api/routes/transactions.py` | 演示/历史通知记录（如 `12001/12002/12003`）缺少 `payload.link` 时统一回落 `/orders`，导致点击后无法跳转到对应求购匹配、评价或订单详情页 | 在 `_notification_link()` 按 `wantedId` / `type` / `orderId` 智能补全 `/wanted/{id}/matches`、`/orders/{id}/review`、`/orders/{id}` |
| B7 | `backend/scripts/api_bench.py`、`backend/scripts/verify_restore.py` | 3 处 `# noqa:` 注释格式引发 Ruff 静态告警 | 补齐空格，后端 Ruff 检查归零（0 warnings） |

### 2.4 前端输入边界校验补强

| # | 位置 | 原问题与影响 | 修复方案 |
|---|---|---|---|
| F1 | `frontend/src/live/MarketPages.tsx`、`frontend/src/live/ChatPages.tsx`、`frontend/src/i18n/messages.json` | 求购表单未限制 `budgetMin`/`budgetMax` 上界，未在前端校验 `最高预算 >= 最低预算`，标题/地点缺少明确最大字符限制与空白校验；聊天还价输入缺少上界约束 | 为预算与还价增加 `max={99999999.99}`；求购表单新增跨字段校验（`最高预算不能低于最低预算。`，含英文翻译）、`title` `maxLength={100}` 与 `location` `whitespace: true, max: 128` |

---

## 3. 自动化与全栈复测验证结果

所有测试均在修复完成后全量执行并通过（0 失败）：

| 检查项 | 执行范围与环境 | 结果 |
|---|---|---|
| Python 静态检查 | `uv run --with ruff ruff check backend` | **PASS**（exit 0，0 warnings） |
| 前端类型 / Lint / 构建 | `npx tsc -b`、`npm run lint`、`npm run build` | **PASS**（全部 exit 0） |
| Shell 语法与换行符 | `scripts/start-local.sh`、`scripts/start-no-docker.sh`（LF + `bash -n`） | **PASS**（纯 LF，exit 0） |
| 后端单元测试 | `pytest backend/tests -m "not integration"`（Python 3.13） | **197 / 197 PASS** |
| 后端集成测试（含新增回归） | `pytest backend/tests -m integration`（独立 PostgreSQL + Redis DB14 + MinIO） | **145 / 145 PASS**（原 143 + 新增 `test_deep_qa_boundaries.py` 2 项集成与 3 项单元，后端合计 **342 / 342 PASS**） |
| 实时边界漏洞复探 | `.codex-tmp/deep_qa_probe.py`（19 项超大 ID / 分页 / 转义 / 负载 / Content-Type 探测） | 修复前 16 个 503 + 1 个 415 + 1 个超长放行 → 修复后 **0 个 5xx，19 / 19 符合预期** |
| 全仓非 DB 测试集 | `scripts/test_audit_env.py`、翻译服务、M7/M8 基线与候选、维护脚本、质量门控、T1 包测试 | **207 / 207 PASS** |
| T1 数据契约校验 | `python tests/collaboration/phase-5/data-permissions/verify_data.py` | **PASS**（exit 0） |
| 前端 Playwright 回归（Mocked） | 8 个核心规格 + 新增 6 段跳转与返回链回归（`return-navigation.spec.ts`、含 `localhost` 访客/管理台复测） | **64 / 64 PASS**（批次 1：48/48；修复后复测：16/16） |
| 前端 Playwright 全栈联调 | 独立 `serve.py`（`127.0.0.1:18099`，`seed.py --check` 数据 + Redis DB14 + MinIO）+ Vite（`127.0.0.1:5199`）：`journey`、`ui-interaction-polish`、`m2-phase4`、`media-privacy`（1440px/390px）、`product-governance`、`m4-report-pagination`、`admin-account-protection`（1440px/390px） | **23 / 23 PASS**（3 项 opt-in 审计容器用例按设计跳过） |

> **Windows 环回兼容说明**：本机测试发现 `uv` 内置便携版 `cpython-3.13.15` 在 Windows 代理/WFP 环境下会导致 `asyncio` `socketpair()` 偶发挂起；改用系统 Python 3.13.7 执行全部 342 条后端用例与 207 条仓内测试均稳定秒级通过。

---

## 4. 新增回归测试与后续上线步骤

- **新增持久化测试**：
  - [backend/tests/test_deep_qa_boundaries.py](../../../../backend/tests/test_deep_qa_boundaries.py)：覆盖 BIGINT 越界 ID、分页溢出、LIKE 反斜杠搜索、搜索与价格建议超长负载、RFC 9110 `Content-Type` 大小写、Redis 上下文清理及种子通知链接推断。
  - [frontend/tests/live/return-navigation.spec.ts](../../../../frontend/tests/live/return-navigation.spec.ts)：新增 6 项端到端跳转回归（`/orders/:id` 返回链、面交保存 `replace` 与筛选保留、商品编辑保存返回 `/my-products`、求购预算跨字段校验与保存返回、聊天上下文切换及订单/求购返回、学生 `/admin` 登录回跳防 403）。
- **合并与三套环境同步（按 `AGENTS.md` 规范）**：
  1. 确认并提交本次修复到 `main`（注意不提交 `.codex-tmp/` 及无关未追踪交付物）。
  2. 保留各环境数据库与媒体卷，依次升级日常（`scripts/start-local.ps1`）、T1（`python scripts/audit_env.py upgrade --namespace permission --run-id run2`）、T2（`python scripts/audit_env.py upgrade --namespace business --run-id run2`），并抽检三套环境运行中的代码修订号与关键路径。
  3. 本审计不替代 T1/T2/T3 成员本人历史未补齐的材料签收（历史缺口记录见 [T 组深查与修复记录（2026-11-24）](maintainer-deep-audit-20261124.md)）。
