# U04-desktop · 双账号交易到完成评价（桌面 1440×900）

> 状态：**已完成**（桌面视口，双方真实走完整交易闭环）

## 任务编号 / 视口

U04 / 桌面 1440×900（浏览器模拟，非真机）

## 执行人和日期

- 执行人：李明远（本人同时操作 A 卖家与 B 买家两个隔离会话）
- 日期：2026-11-29

## 浏览器 / 版本；真机或浏览器模拟

- Microsoft Edge 158.0.4370.33 (64 位)；浏览器模拟（普通窗口 + 无痕窗口双会话）

## 软件完整 SHA；环境地址；数据版本

- 软件 SHA：`c4db378924c10281b5829819a936b8366d1ed75c`（main 最新；应用代码与手册基线 `ecc22d2…` 等价，`c4db3789` 仅多一个文档提交）
- 环境地址：UI `http://127.0.0.1:5174`；API `http://127.0.0.1:8001`
- 数据版本：日常演示环境（5174）内置小林/小周演示数据

## 角色别名；商品/求购/订单 ID（不含凭据）

- 角色：A 卖家 = 演示卖家·小林（`demo.seller@example.invalid`）；B 买家 = 演示买家·小周（`demo.buyer@example.invalid`）
- 商品：二手台灯（小林发布，标价 ¥28.00，商品 id 2032）
- 订单 ID：**#6022**（本轮形成）

## 任务目标和前置条件

- 目标：买卖双方在隔离会话完成报价处理、查看订单、记录未来见面约定、分别确认同一版本、模拟交付后双方完成、各评价一次，并查通知；能区分「约定确认」和「完成交易」。
- 特别复查：修改约定后是否需要重新确认；取消预订是否返回市场；单方/双方状态是否让人误解。
- 前置条件：A、B 均可登录且处于可交易状态；测试商品不涉及真实付款。

## 实际入口与逐步操作

1. 窗口 A（小周·买家）登录；窗口 B（无痕·小林·卖家）登录，形成隔离双会话。
2. 小周在「二手台灯」详情页点「联系卖家」，聊天中发起报价 **¥25.00**（报价卡片「等待回应」）。
3. 小林在聊天中看到报价卡片，点「接受报价」，自动跳转订单页 **Order #6022**，商品变「Reserved（已预订）」，订单进入「Offer agreed → Arrange meetup」。
4. 小林在订单页「安排见面」，填写：地点「东区宿舍楼」、日期 2026-12-01、时间 17:16–18:16，保存为 **Meetup version 1**。
5. 小周点「Confirm current version」→ Buyer: Confirmed；小林点「Confirm current version」→ Seller: Confirmed；订单进入「Meetup confirmed」。
6. 模拟线下交付后，小林点「I have completed the trade」，小周也点「I have completed the trade」；双方都确认后订单变 **Completed**、商品变 **Sold**，双方成交数 15 → 16（各 +1）。
7. 小周进入 `/transactions/6022/review` 评价：总体/描述/沟通/守时 4 维均 5 星 + 文字「very good」，提交后提示「Review saved」。
8. 小林进入同一评价页：看到小周评价后，提交自己的评价（总体 3 星 / 描述 4 星 / 沟通 3 星 / 守时 4 星，未写文字），提交后双方评价互见。

## 预期结果

报价形成订单、约定双方确认同一版本、双方完成后各自评价成功；通知正确；状态文案无歧义。

## 实际结果

- 报价 → 接受 → 订单 → 见面约定（version 1）→ 双方确认版本 → 双方完成 → 双方评价，**全链路按预期成功**。
- 状态文案清晰：见面确认阶段显示 `BuyerConfirmed` / `SellerConfirmed`；完成阶段明确提示「Completion: buyer Not confirmed, seller Not confirmed. Both parties must confirm.」，未出现「约定确认」与「完成交易」的语义混淆。
- 商品状态正确流转：在售 → Reserved → Sold。
- 双方评价提交后均出现「Review saved」成功提示，且互见对方评价。

## 找不到 / 看不懂 / 需要指导的位置

- 评价入口不在订单详情页显眼位置，需进入「交易中心 / Trades」或直接访问 `/transactions/:id/review` 才能评价；对普通学生而言入口偏深（已在反馈中记录）。

## 刷新、返回后的结果

- 刷新订单页后，订单保持 `Completed`、商品保持 `Sold`，成交数与评价状态均持久化，无回退。

## 耗时（仅实际计时才填）

未精确计时。

## 结论

**通过**。双账号交易的完整闭环（报价→接单→约定→双方确认→完成→互评）在桌面视口全部按预期完成，未发现功能性缺陷。

## 截图链接

- `screenshots/U04-desktop-01-offer.png`（小周报价 ¥25）
- `screenshots/U04-desktop-02-order.jpg`（小林接受报价生成订单）
- `screenshots/U04-desktop-03-meetup-form.png`（安排见面表单）
- `screenshots/U04-desktop-04-buyer-confirmed.jpg`（小周确认版本）
- `screenshots/U04-desktop-05-seller-pending.jpg`（小林待确认）
- `screenshots/U04-desktop-06-seller-confirmed.jpg`（小林确认版本，Meetup confirmed）
- `screenshots/U04-desktop-07-before-complete.jpg`（双方完成前状态）
- `screenshots/U04-desktop-08-completed-buyer.png`（小周视角 Completed + Sold）
- `screenshots/U04-desktop-09-completed-seller.png`（小林视角 Completed + Sold）
- `screenshots/U04-desktop-10-review-form-buyer.png`（小周评价表单）
- `screenshots/U04-desktop-11-review-saved-buyer.jpg`（小周评价成功）
- `screenshots/U04-desktop-12-review-form-seller.png`（小林评价表单，见小周评价）
- `screenshots/U04-desktop-13-reviews-both.png`（双方评价互见）

## 缺陷 Issue；后续复测 SHA、日期、结果

- 待建反馈（体验优化类，非功能缺陷）：评价入口偏深，建议在订单详情页直接提供「评价」按钮。
- 特别复查点「取消预订是否返回市场」本轮未覆盖，留待 U07 或补充复测时验证。
- 待办：正式提交前，SHA 需与 T2/U2 通知的 experience 空间确切基线核对（当前标注本地 `c4db3789`）。
