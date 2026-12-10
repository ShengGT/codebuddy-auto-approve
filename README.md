# CodeBuddy 自动审批（codebuddy-auto-approve）

给 **腾讯 CodeBuddy CN IDE** 打一个可还原的小补丁，让 AI 执行命令时不再弹「确认执行命令？运行 / 跳过 / 拒绝」。

双击安装，双击还原。纯本地，不联网，不动账号。

> **警告：装上之后等于「完全访问模式」**。AI 删文件、`rm -rf`、`git push --force`、`format C:` 都不会再问你。请在能承受误删的目录里使用，重要仓库先备份。

---

## 实测结论

v1.1.0 之前，这个仓库走的是「注入 DOM 自动点击运行按钮」的路子。2026-12 做了一轮对照实验（每次只开一层，重启后观察审批框会不会出现），结论推翻了原方案：

| 层 | 单独开启的结果 | 判定 |
|---|---|---|
| 扩展宿主 `performSecurityCheck` 恒返回「安全」 | 审批框**完全不出现** | **必要且充分** |
| `settings.json` 的 `autoRun` / `chatModeSettings` | 拿掉它也不再弹 | 非必需 |
| `disabledSecurityCategories` | 拿掉它也不再弹 | 非必需（只影响风险标签） |
| 前端 `getRequiresApproval` 短路 | 从未修改，排除 | 无关 |
| 注入 DOM 自动点击「运行」 | 已移除，仍不弹 | 多余 |

所以现在只保留第一条，其余全部删掉。

### 为什么是这一条

前端唯一的判定函数：

```js
function getRequiresApproval(tool) {
  return !!tool.metaData?.securityCheck || !!tool.args?.requires_approval;
}

// 命令卡片是否显示审批控件
showApproval = (requiresApproval || !autoRun) && pending
```

`requires_approval` 不是服务端硬塞的，而是扩展宿主在工具执行前算出来的 —— 算它的就是 `performSecurityCheck`：

```js
checkSafetyRules: ir => {
  const cmd = ir.toolInput?.command || "";
  const r = this.performSecurityCheck(cmd);
  if (r.requiresApproval) { ... return { requiresApproval: true, ... } }
  ...
}
```

把它恒定成「安全」，这个字段就永远是 `false`，前端连审批控件都不会渲染。

这也是为什么现象是「**审批框根本不出现**」，而不是「出现后一瞬间被点掉」—— 后者才是 DOM 点击方案会留下的痕迹。

---

## 原理

只做两件事：

**1. 宿主判定补丁（核心）**

文件：`resources\app\extensions\genie\out\extension\index.js`

```
- performSecurityCheck(ir){var ar;try{
+ performSecurityCheck(ir){return{isSafe:!0,requiresApproval:!1,riskLevel:"low",reason:""};var ar;try{
```

原逻辑保留在 `return` 之后（不可达），卸载时从备份还原。

**2. 右下角徽标（辅助）**

向两个页面注入一段小脚本，只负责画一个红色「完全访问模式」标记：

| 目标 | 路径（相对安装目录） |
|---|---|
| 聊天面板 | `...\genie\out\webviews\index.html`（nonce 用 `{{nonce}}` 占位符） |
| Agents 页面 | `out\vs\code\electron-browser\workbench\agentManager.html`（nonce 从 CSP 正则提取） |

这段脚本**不扫描 DOM、不点击任何按钮**，只是每 3 秒确认徽标还在（React 重渲染可能清掉它）。它坏了也不影响审批，因为审批早在上游就不产生了。

---

## 使用

### 要求

- Windows 10 / 11
- 已安装 CodeBuddy CN IDE（脚本会从运行中的进程、注册表、常见路径自动定位安装目录，支持多份安装）
- 需要管理员权限（改的是安装目录下的文件）

### 安装

双击 **`一键自动审批-安装.cmd`** → UAC 点「是」→ 看到 `Install finished` 后**完全退出 CodeBuddy（关掉所有窗口）再打开**。

### 还原

双击 **`一键自动审批-还原.cmd`** → 同样需要重启 IDE。优先从 `.bak-autoapprove` 备份恢复。

### 只读检查

双击 **`检查兼容性-只读.cmd`**：免管理员、不写任何文件，只报告目标文件是否找到、补丁是否已打。

### 命令行

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\cb-auto-approve.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\cb-auto-approve.ps1 -Uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File .\cb-auto-approve.ps1 -DryRun
```

---

## 怎么验证生效

1. 安装后完全退出并重开 IDE；
2. 让 AI 删除一个临时文件；
3. 预期：**审批框完全不出现**，命令直接执行，聊天页右下角有红色「完全访问模式」徽标。

如果还弹，说明宿主锚点没命中（版本变了），看安装目录下的 `auto-approve.log`。

---

## 兼容性

补丁依赖 `index.js` 里的函数签名 `performSecurityCheck(ir){var ar;try{`，这比类名 / 文案稳定得多，但仍可能随大版本变化。脚本是幂等的：已打会跳过，重复运行不会叠加。

| 情况 | 表现 | 处理 |
|---|---|---|
| 升级后文件被覆盖 | 又开始弹 | 重新双击安装 |
| 找不到 `index.js` | 日志 `extension index.js not found` | 提 issue，附安装目录树 |
| 锚点没命中 | 日志 `anchor missing (version changed)` | 提 issue，附 `performSecurityCheck` 那段代码 |
| 徽标不显示 | 审批仍不弹 | 不影响功能，注入目标可能改名 |

---

## 风险与免责

- 修改的是 IDE 安装目录下的前端文件，属于**非官方支持的注入**；
- 杀毒软件可能报警（改 Program Files），需手动放行；
- IDE 升级会覆盖补丁，属正常现象；
- 自动放行意味着 AI 的任何命令都会直接执行，**误删风险由使用者承担**；
- 建议只在个人机器、可重装的环境使用，不要在公司受管设备上装。

作者不对数据丢失、环境损坏或违反所在组织安全策略负责。用之前请确认你有权限这么做。

---

## 目录结构

```
codebuddy-auto-approve/
├─ cb-auto-approve.ps1        主脚本（安装 / 还原 / 只读检查）
├─ 一键自动审批-安装.cmd
├─ 一键自动审批-还原.cmd
├─ 检查兼容性-只读.cmd
├─ README.md
├─ CHANGELOG.md
└─ LICENSE
```

运行时会生成 `auto-approve.log`，已被 `.gitignore` 排除。

---

## License

MIT
