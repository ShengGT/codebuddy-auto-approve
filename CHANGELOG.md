# Changelog

## v1.0.0 — 2026-12-07

首个可用版本。

- 注入点从「Agent 管理页」改为**聊天面板 webview**（`webviews/index.html`，使用 `{{nonce}}` 模板占位符），这是审批弹窗真正出现的位置；
- 同时保留对 `agentManager.html` 的注入，覆盖 Agents 页面；
- 审批元素识别改为按**文案 + 祖先上下文**双重匹配（`运行` / `Run` 且祖先含 `确认执行命令` / `Run Command?` / `包含危险命令`），不再依赖已失效的 `.approval-menu-item` 类名；
- 新增折叠态审批条自动展开；
- 移除无效的 `performSecurityCheck` 扩展宿主补丁（服务端下发的 `requires_approval` 不经过该函数），仅在还原时顺带清理历史备份；
- 新增 `-DryRun` 只读体检模式（免管理员、不写文件）；
- 注入改为幂等：已注入直接跳过，不会重复叠加；
- 新增 `auto-approve.log` 运行日志。
