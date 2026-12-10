# Changelog

## v1.1.0 — 2026-12-10

**结论修正版：删掉 v1.0.0 里那套无效的 DOM 自动点击，只保留真正起作用的宿主判定补丁。**

对照实验（每次只开一层、重启后观察审批框是否出现）的结果：

| 层 | 单独开启 | 结论 |
|---|---|---|
| 宿主 `performSecurityCheck` 恒「安全」 | 审批框完全不出现 | **必要且充分** |
| `settings.json` 的 `autoRun` / `chatModeSettings` | 拿掉后仍不弹 | 非必需 |
| `disabledSecurityCategories` | 拿掉后仍不弹 | 非必需 |
| 前端 `getRequiresApproval` 短路 | 从未参与 | 无关 |
| DOM 注入自动点击 | 已移除，仍不弹 | 多余 |

变更：

- 移除 `index.html` / `agentManager.html` 里每 300ms 扫描并点击「运行」的整套逻辑；
- 移除 v1.0.0 中"移除 `performSecurityCheck` 补丁"的错误决定，恢复该补丁为主路径；
- 不再写 `settings.json`（不碰 `autoRun` / `chatModeSettings` / `disabledSecurityCategories`），用户的 IDE 设置保持原样；
- 徽标改为纯视觉：只画右下角标记，每 3 秒确认一次还在，不扫描 DOM、不点击；
- 新增 `-DryRun` 只读检查（免管理员、不写文件）；
- 注入幂等：检测到旧版注入会先剥离再写新块；
- 保留多安装目录遍历与路径兜底。

### 关于 v1.0.0 的错误结论

v1.0.0 里写「`performSecurityCheck` 改成恒 false 同样无效」，这个判断是错的。当时观察到的"补丁已存在但仍弹"，实际是因为 `autoRun` 仍为 `false`（配置改了但没重启、没进内存），`showApproval = (requiresApproval || !autoRun)` 里 `!autoRun` 那一项在起作用。两个变量混在一起才得出错误归因。

---

## v1.0.0 — 2026-12-07

首个可用版本。

- 注入点改为聊天面板 webview（`webviews/index.html`，使用 `{{nonce}}` 模板占位符），并保留 `agentManager.html`；
- 审批元素识别改为「文案 + 祖先上下文」双重匹配，不再依赖已失效的 `.approval-menu-item`；
- 新增折叠态审批条自动展开；
- 新增 `-DryRun` 只读体检模式；
- 注入幂等；
- 新增 `auto-approve.log` 运行日志。
