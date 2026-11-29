# U1 交付清单（delivery-checklist.md）

> 逐项列文件、结果、证据、缺口、接收人和非作者 Review。缺的文件写「待交」，不填假完成。
> 更新日期：2026-11-29。重要分工变化（2026-11-28 通知）：**8–12 页英文手册正文/PDF/ZIP 已改由 M10（陈梓弘）负责**，U1 不再编写手册正文。

## 交付物核对

| 交付物 | 路径 | 状态 | 证据/链接 | 缺口 | 接收人 |
|---|---|---|---|---|---|
| 12 份任务记录 | `task-records/` | ✅ 已完成（U01–U05、U07 × desktop/mobile） | 12 份 md 均填写完毕 | 无 | U2 |
| 真实截图 + 索引 | `screenshots/` + `screenshot-index.csv` | ✅ 已完成 | 71 张截图 + 索引 71 行 | 无 | U2 |
| 反馈 | `feedback.md` | ✅ 已完成 | 问题 A1–E1 已分类汇总 | 待建 Issue | U2 |
| 手册正文（英文 LaTeX） | `docs/submission/manuals/latex/` | ✅ 已移交 M10 | M10 已产出成品 PDF | 不再由 U1 负责 | M10 |
| 手册 PDF（8–12 页） | `CampusLoop_User_Manual.pdf` | ✅ 已由 M10 产出 | M10 交付 | 不再由 U1 负责 | M10 |
| Overleaf 完整工程 ZIP | `..._Overleaf.zip` | ✅ 已由 M10 产出 | M10 交付 | 不再由 U1 负责 | M10 |
| 手册非作者验证 | `manual-verification.md` | ⬜ 待做 | — | 对照 M10 手册抽查 | U2/M10 |
| 本轮变更说明 | `changes/C20261103-ADMIN/user-student-experience.md` | 🟡 已建，待填结果 | — | 待汇总本轮结果 | U2 |

## 非作者 Review

- 复核人：U2 = 黄麒玮（M1）。
- 状态：待 Review（需 U2 独立验证任务记录与截图真实性）。

## 完成判定（来自 Issue #146）

- U1 六项学生任务、两个视口结果和学生手册可追溯到软件 SHA。→ ✅ 六项任务完成，SHA 标注 `c4db3789`（待与 experience 基线核对）。
- 学生手册 PDF 8–12 页；Overleaf ZIP 可由非作者导入编译。→ ✅ 由 M10 负责完成。
- 缺陷有 Issue、修订和复测记录。→ 🟡 缺陷已汇总于 `feedback.md`，待去 #146 建 Issue 后复测。

## 收尾待办

1. 去 GitHub #146 登记岗位（需 M 编号 + U2 姓名）。
2. 将 feedback.md 中 A1–C1（中/高严重度）逐条建 `[体验][U1]` Issue。
3. 拿到 T2/U2 通知的 experience 空间确切 SHA 后，统一核对记录里的 SHA 标注（当前本地 `c4db3789`）。
4. 桌面视口核对：当前截图多为 1080px，规范要求 1440×900，需确认是否重截关键图。
5. 完成 `manual-verification.md`（对照 M10 手册抽查）。
6. 提交岗位分支 `work/user-experience/student-experience`，发 PR 到 `team/user-experience`。
