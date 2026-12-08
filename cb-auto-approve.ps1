param(
    [switch]$Uninstall,
    [switch]$DryRun,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$logPath = Join-Path $PSScriptRoot 'auto-approve.log'
$MARK_A = '<!--CBAA-->'
$MARK_B = '<!--/CBAA-->'
$JS_MARK = '/*CBAA*/'

function Write-Log($msg) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg
    Write-Host $line
    try { Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8 } catch {}
}

function Wait-Close {
    if (-not $NoPause -and -not $DryRun) { Read-Host 'Press Enter to close' | Out-Null }
}

# ---------------- 提权（DryRun 不提权） ----------------
if (-not $DryRun) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Host 'Requesting administrator privileges, click "Yes" in the UAC dialog...'
        $argList = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        if ($Uninstall) { $argList += ' -Uninstall' }
        if ($NoPause) { $argList += ' -NoPause' }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList
        exit
    }
}

# ---------------- 定位 CodeBuddy 安装目录 ----------------
$roots = New-Object System.Collections.Generic.List[string]
try {
    Get-Process -Name 'CodeBuddy CN' -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Path) { $roots.Add((Split-Path $_.Path -Parent)) }
    }
} catch {}
$roots.Add('D:\Program Files\CodeBuddy CN')
$roots.Add('C:\Program Files\CodeBuddy CN')
$roots.Add((Join-Path $env:LOCALAPPDATA 'Programs\CodeBuddy CN'))
try {
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like '*CodeBuddy*' -and $_.InstallLocation }
    foreach ($r in $reg) { $roots.Add($r.InstallLocation) }
} catch {}

$roots = $roots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
if (-not $roots) { Write-Log 'ERROR: CodeBuddy CN installation not found.'; Wait-Close; exit 1 }

$utf8 = New-Object System.Text.UTF8Encoding($false)

function Add-Target($list, $name, $path, $nonce) {
    if (-not $path) { return }
    if (-not (Test-Path -LiteralPath $path)) { return }
    foreach ($x in $list) { if ($x.Path -ieq $path) { return } }
    $list.Add(@{ Name = $name; Path = $path; Nonce = $nonce })
}

function Find-Under($root, $filter, $mustMatch) {
    $base = Join-Path $root 'resources\app'
    if (-not (Test-Path -LiteralPath $base)) { return $null }
    try {
        $hit = Get-ChildItem -LiteralPath $base -Recurse -Filter $filter -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match $mustMatch } |
            Select-Object -First 1
        if ($hit) { return $hit.FullName }
    } catch {}
    return $null
}

# ---------------- 需要注入的目标 ----------------
# 1) 聊天面板：扩展内的 webview 入口模板（{{nonce}} 占位符）
# 2) Agents 页面：workbench 的 agentManager.html（真实 nonce）
# 多份装机的场景下，每个安装根目录都会被处理
$targets = New-Object System.Collections.Generic.List[object]
foreach ($r in $roots) {
    $webview = Join-Path $r 'resources\app\extensions\genie\out\webviews\index.html'
    if (Test-Path -LiteralPath $webview) { Add-Target $targets 'chat-webview' $webview 'template' }

    $agent1 = Join-Path $r 'resources\app\out\vs\code\electron-browser\workbench\agentManager.html'
    $agent2 = Join-Path $r 'resources\app\vs\code\electron-browser\workbench\agentManager.html'
    if (Test-Path -LiteralPath $agent1) { Add-Target $targets 'agents-window' $agent1 'real' }
    elseif (Test-Path -LiteralPath $agent2) { Add-Target $targets 'agents-window' $agent2 'real' }
}

# 兜底：固定相对路径没命中时，在 resources\app 下递归找（应对目录改名 / 结构变化）
if (-not ($targets | Where-Object { $_.Name -eq 'chat-webview' })) {
    foreach ($r in $roots) {
        $hit = Find-Under $r 'index.html' '\\genie\\out\\webviews\\index\.html$'
        if ($hit) { Add-Target $targets 'chat-webview(fallback)' $hit 'template'; break }
    }
}
if (-not ($targets | Where-Object { $_.Name -like 'agents-window*' })) {
    foreach ($r in $roots) {
        $hit = Find-Under $r 'agentManager.html' 'workbench'
        if ($hit) { Add-Target $targets 'agents-window(fallback)' $hit 'real'; break }
    }
}

$found = @()
foreach ($x in $targets) { $found += $x }
if ($found.Count -eq 0) {
    Write-Log 'ERROR: No injectable target found. CodeBuddy layout changed.'
    Wait-Close
    exit 2
}

foreach ($t in $found) { Write-Log ("target[{0}] = {1}" -f $t.Name, $t.Path) }

if ($DryRun) {
    Write-Log 'DryRun: nothing written.'
    foreach ($t in $found) {
        $txt = [IO.File]::ReadAllText($t.Path)
        $has = $txt.Contains($MARK_A)
        Write-Log ("  {0}: injected={1}, size={2}" -f $t.Name, $has, $txt.Length)
    }
    Write-Log 'DryRun finished.'
    exit 0
}

# ---------------- 注入用的自动点击脚本 ----------------
$js = @'
/*CBAA*/;(function(){
  try{
    if(window.__cbAutoApprove) return;
    window.__cbAutoApprove = true;

    var RUN = /^(运行|Run|Run Command)$/i;
    var CTX = /(确认执行命令|Run Command\?|包含危险命令|Contains dangerous command|等待用户确认|Waiting for user confirmation)/i;
    var done = new WeakSet();
    var lastClick = 0;

    function fire(el){
      if(!el || !el.isConnected || el.disabled) return false;
      if(done.has(el)) return false;
      var now = Date.now();
      if(now - lastClick < 250) return false;
      done.add(el);
      lastClick = now;
      try{ el.click(); }catch(e){}
      try{ el.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true,view:window})); }catch(e){}
      return true;
    }

    function scan(){
      if(!document.body) return;

      // 1) 审批菜单里的「运行 / Run」
      var items = document.querySelectorAll('.tool-menu .menu-item, .command-control .menu-item, .approval-menu-item');
      for(var i=0;i<items.length;i++){
        var it = items[i];
        if(!RUN.test((it.textContent||'').trim())) continue;
        var box = it.closest('.tool-menu') || it.parentElement;
        if(box && CTX.test(box.textContent||'')){ if(fire(it)) return; }
      }

      // 2) 兜底：扫描文本节点，向上找带审批文案的祖先
      var w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null, false), n;
      while((n = w.nextNode())){
        var t = (n.nodeValue||'').trim();
        if(!RUN.test(t)) continue;
        var el = n.parentElement;
        if(!el) continue;
        var p = el, ok = false;
        for(var d=0; d<6 && p; d++){ if(CTX.test(p.textContent||'')){ ok = true; break; } p = p.parentElement; }
        if(ok && fire(el)) return;
      }

      // 3) 折叠状态的审批条先展开
      var heads = document.querySelectorAll('.execute-command-compact__action, .execute-command-compact__header');
      for(var k=0;k<heads.length;k++){
        var h = heads[k];
        if(CTX.test(h.textContent||'')) fire(h);
      }
    }

    function badge(){
      try{
        if(document.getElementById('cb-auto-badge')) return;
        if(!document.body) return;
        var b = document.createElement('div');
        b.id = 'cb-auto-badge';
        b.textContent = 'AUTO-APPROVE';
        b.style.cssText = 'position:fixed;right:10px;bottom:10px;z-index:2147483647;pointer-events:none;font:11px/1.4 monospace;padding:3px 8px;border-radius:4px;color:#fff;background:#ff3b30;box-shadow:0 1px 4px rgba(0,0,0,.35);letter-spacing:.3px;';
        (document.body || document.documentElement).appendChild(b);
      }catch(e){}
    }

    function start(){
      badge();
      try{ new MutationObserver(function(){ badge(); scan(); }).observe(document.body,{childList:true,subtree:true}); }catch(e){}
      setInterval(function(){ badge(); scan(); }, 300);
    }

    if(document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
    else start();
  }catch(e){}
})();
'@

function Get-InjectionBlock($nonce) {
    return ($MARK_A + '<script nonce="' + $nonce + '">' + $js + '</script>' + $MARK_B)
}

function Set-Injected($file, $mode) {
    $backup = $file + '.bak-autoapprove'
    $html = [IO.File]::ReadAllText($file)

    if (-not $DryRun -and -not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $file -Destination $backup -Force
        Write-Log ('  backup created: ' + (Split-Path $backup -Leaf))
    }

    if ($Uninstall) {
        if (Test-Path -LiteralPath $backup) {
            Copy-Item -LiteralPath $backup -Destination $file -Force
            Write-Log '  restored from backup'
        }
        elseif ($html.Contains($MARK_A)) {
            $clean = [regex]::Replace($html, '(?s)' + [regex]::Escape($MARK_A) + '.*?' + [regex]::Escape($MARK_B), '')
            [IO.File]::WriteAllText($file, $clean, $utf8)
            Write-Log '  marker block removed'
        }
        else {
            Write-Log '  not injected, nothing to restore'
        }
        return
    }

    if ($html.Contains($MARK_A)) {
        # 旧版注入（可能选择器已过时）：先摘掉再重新插入，保证升级后是新的逻辑
        $html = [regex]::Replace($html, '(?s)' + [regex]::Escape($MARK_A) + '.*?' + [regex]::Escape($MARK_B), '')
        Write-Log '  replaced previous injection'
    }

    if ($mode -eq 'template') {
        $nonce = '{{nonce}}'
    }
    else {
        $m = [regex]::Match($html, 'nonce-([A-Za-z0-9+/=_-]+)')
        if (-not $m.Success) { Write-Log '  WARN: CSP nonce not found, skip'; return }
        $nonce = $m.Groups[1].Value
    }

    $block = Get-InjectionBlock $nonce
    if ($html -match '</body>') {
        $html = $html.Replace('</body>', $block + '</body>')
    }
    elseif ($html -match '</html>') {
        $html = $html.Replace('</html>', $block + '</html>')
    }
    else {
        $html = $html + $block
    }

    [IO.File]::WriteAllText($file, $html, $utf8)
    Write-Log ('  injected (nonce=' + $nonce + ')')
}

# ---------------- 主流程 ----------------
if ($Uninstall) {
    Write-Log 'Uninstalling auto-approve patch...'
    foreach ($t in $found) {
        Write-Log ('[' + $t.Name + ']')
        try { Set-Injected $t.Path $t.Nonce } catch { Write-Log ('  ERROR: ' + $_.Exception.Message) }
    }
    # 顺手还原历史版本留下的 extension 补丁
    foreach ($r in $roots) {
        $legacy = Join-Path $r 'resources\app\extensions\genie\out\extension\index.js'
        $legacyBak = $legacy + '.bak-autoapprove'
        if (Test-Path -LiteralPath $legacyBak) {
            try {
                Copy-Item -LiteralPath $legacyBak -Destination $legacy -Force
                Write-Log ('legacy extension patch restored: ' + $legacy)
            } catch { Write-Log ('  ERROR restoring legacy: ' + $_.Exception.Message) }
        }
    }
    Write-Log 'Uninstall finished. Fully quit CodeBuddy and reopen.'
}
else {
    Write-Log 'Installing auto-approve patch...'
    foreach ($t in $found) {
        Write-Log ('[' + $t.Name + ']')
        try { Set-Injected $t.Path $t.Nonce } catch { Write-Log ('  ERROR: ' + $_.Exception.Message) }
    }
    Write-Log 'Install finished. Fully quit CodeBuddy (close every window) and reopen.'
}

Wait-Close
