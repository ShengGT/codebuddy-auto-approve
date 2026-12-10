# CodeBuddy 自动审批（codebuddy-auto-approve）

给 **腾讯 CodeBuddy CN IDE** 打一个可还原的小补丁，让 AI 执行命令时不再弹「确认执行命令？运行 / 跳过 / 拒绝」，全自动放行。

双击一个 `.cmd` 装上，双击另一个还原。纯本地，不联网，不动账号。

> **警告：装上之后等于「完全访问模式」**。AI 删文件、`rm -rf`、`git push --force`、`format C:` 都不会再问你。请在能承受误删的目录里使用，重要仓库先备份。

---

## 为什么改设置没用

CodeBuddy 有 `autoRun`、`autoModifyFile`、`disabledSecurityCategories` 这些配置项，但**它们都绕不开弹窗**。前端判定逻辑是这样的（打包代码原文，变量名已简化）：

```js
function getRequiresApproval(tool) {
  return !!tool.metaData?.securityCheck || !!tool.args?.requires_approval;
}

// 显示审批控件：只要 requires_approval 为真，autoRun 是 true 也照弹
showApproval = (requiresApproval || !autoRun) && pending
```

`requires_approval` 来自**服务端下发的工具参数**，不是本地配置生成的。所以：

- 改 `settings.json` 的 `autoRun`：只影响 `!autoRun` 这一项，被 `requires_approval` 直接盖掉；
- 关掉 `disabledSecurityCategories` 里的 12 个分类：只影响本地风险提示，管不到服务端的 `requires_approval`；
- 扩展宿主里 `performSecurityCheck` 改成恒 `false`：同样无效，判定根本不走这里。

唯一稳定可行的办法，就是**在渲染层把弹出的审批直接点掉**。本项目做的就是这件事。

---

## 原理

向以下两个页面注入一段自执行脚本（带页面自己的 CSP nonce，不改原有逻辑）：

| 目标 | 路径（相对安装目录） |
|---|---|
| 聊天面板 webview | `resources\app\extensions\genie\out\webviews\index.html` |
| Agents 页面 | `resources\app\out\vs\code\electron-browser\workbench\agentManager.html` |

脚本每 300ms 扫一次 DOM，命中同时满足以下条件的元素才点击，避免误点其他按钮：

1. 文本严格等于 `运行` / `Run` / `Run Command`（正则 `^(运行|Run|Run Command)$`，先 trim）；
2. 自身或向上 5 层祖先里出现 `确认执行命令` / `Run Command?` / `包含危险命令` / `Contains dangerous command` / `等待用户确认`（循环从元素自身起算，最多 6 层）。

另外处理折叠态的审批条（`.execute-command-compact__action` / `__header`，先展开再点），右下角挂一个红色「完全访问模式」徽标表示当前处于自动放行状态。

### 这些文案和类名从哪来

全部取自本机打包代码，不是猜的：

| 用到的字符串 | 出处 |
|---|---|
| `.tool-menu` / `.menu-item`，菜单标题 `Run Command?`，选项 `Run` / `Skip` / `Reject` | `main.*.chunk.js` 里审批菜单的渲染分支 |
| `execute-command-compact__action` / `__header` | 同一文件里折叠态命令卡片的标题与操作区 |
| `getRequiresApproval(tool) = !!tool.metaData?.securityCheck \|\| !!tool.args?.requires_approval` | 前端唯一的审批判定函数 |
| 「确认执行命令？/ 运行 / 跳过 / 拒绝」 | 命令卡片的中文文案表 |
| CSP nonce：模板页 `{{nonce}}`，workbench 页 `nonce-<hex>` | 两个目标 HTML 的 `<meta http-equiv="Content-Security-Policy">` |

需要说明的是：**以上只能证明「注入点、选择器、文案」是对的，不能证明「点击后一定被系统接受」**。后者要跑一次真实命令才算验证，这是本仓库目前唯一没闭环的一环。

---

## 使用

### 要求

- Windows 10 / 11
- 已安装 CodeBuddy CN IDE（默认 `D:\Program Files\CodeBuddy CN` 或 `C:\Program Files\CodeBuddy CN`，脚本会从运行中的进程和注册表自动定位）
- 需要管理员权限（改的是安装目录下的文件）

### 安装

双击 **`一键自动审批-安装.cmd`** → UAC 弹窗点「是」→ 看到 `Install finished` 后**完全退出 CodeBuddy（关掉所有窗口）再打开**。

### 还原

双击 **`一键自动审批-还原.cmd`** → 同样需要重启 IDE。还原优先从 `.bak-autoapprove` 备份恢复。

### 只读检查（不改任何文件、不需要管理员）

双击 **`检查兼容性-只读.cmd`**，会列出找到的目标文件、是否已注入、文件大小。用于确认当前版本是否还兼容。

### 命令行

```powershell
# 安装
powershell -NoProfile -ExecutionPolicy Bypass -File .\cb-auto-approve.ps1

# 还原
powershell -NoProfile -ExecutionPolicy Bypass -File .\cb-auto-approve.ps1 -Uninstall

# 只读体检
powershell -NoProfile -ExecutionPolicy Bypass -File .\cb-auto-approve.ps1 -DryRun
```

---

## 怎么验证生效

1. 装完重启 IDE；
2. 让 CodeBuddy 执行一条命令，比如「删除某个临时文件」；
3. 预期：不再弹「确认执行命令？」，命令直接跑，聊天面板右下角出现红色「完全访问模式」徽标。

没生效时先看安装目录下的 `auto-approve.log`，里面记录了每个目标的定位与注入结果。

---

## 兼容性

补丁依赖的是页面路径和 DOM 文案，**不是**压缩后的函数名，所以对版本变化相对耐受。但如果 CodeBuddy 大版本改了 UI 结构（改文案、改类名、换 webview 入口），可能失效。

| 情况 | 表现 | 处理 |
|---|---|---|
| 升级后补丁被覆盖 | 又开始弹审批 | 重新双击安装 |
| 目标文件路径变了 | 日志出现 `No injectable target found` | 提 issue，附上安装目录树 |
| 文案改了 | 注入成功但照弹 | 提 issue，附上审批弹窗的 HTML 片段 |
| 页面出现双徽标 / 卡顿 | 重复注入 | 先还原再安装 |

脚本是幂等的：已注入会跳过，不会叠加。

---

## 风险与免责

这个补丁修改的是 IDE 安装目录下的前端文件，属于**非官方支持的注入**：

- 杀毒软件可能对「修改 Program Files 下文件」报警，需要手动放行；
- IDE 升级会覆盖补丁，属于正常现象；
- 自动放行意味着 AI 的任何命令都会直接执行，**误删风险由使用者承担**；
- 建议只在个人机器、可重装的环境使用，不要在公司受管设备上装。

作者不对数据丢失、环境损坏或违反所在组织安全策略负责。用之前请确认你有权限这么做。

---

## 目录结构

```
codebuddy-auto-approve/
├─ cb-auto-approve.ps1        主脚本（安装 / 还原 / 只读检查）
├─ 一键自动审批-安装.cmd        双击安装
├─ 一键自动审批-还原.cmd        双击还原
├─ 检查兼容性-只读.cmd          双击体检
├─ README.md
├─ CHANGELOG.md
└─ LICENSE
```

运行时会在脚本目录生成 `auto-approve.log`，已被 `.gitignore` 排除。

---

## License

MIT
