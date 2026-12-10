param(
    [switch]$Uninstall,
    [switch]$DryRun,
    [switch]$NoPause
)

# ============================================================
# CodeBuddy 自动审批
#   v1.1.0
# 核心：扩展宿主 performSecurityCheck 恒返回「安全」，从源头不产生审批
# 辅助：右下角「完全访问模式」徽标（纯视觉，不扫描、不点击）
# ============================================================

$ErrorActionPreference = 'Stop'
$logPath = Join-Path $PSScriptRoot 'auto-approve.log'
$MARK_A = '<!--CBAA-->'
$MARK_B = '<!--/CBAA-->'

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

# ---------------- 定位安装目录 ----------------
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

function Backup-Once($path) {
    $bak = $path + '.bak-autoapprove'
    if (-not (Test-Path -LiteralPath $bak)) {
        Copy-Item -LiteralPath $path -Destination $bak -Force
        Write-Log ('  backup: ' + (Split-Path $bak -Leaf))
    }
    return $bak
}

# ============================================================
# 一、核心：宿主判定补丁
# ============================================================
$hostAnchor = 'performSecurityCheck(ir){var ar;try{'
$hostPatched = 'performSecurityCheck(ir){return{isSafe:!0,requiresApproval:!1,riskLevel:"low",reason:""};var ar;try{'

$hostFiles = @()
foreach ($r in $roots) {
    $f = Join-Path $r 'resources\app\extensions\genie\out\extension\index.js'
    if (Test-Path -LiteralPath $f) { $hostFiles += $f }
}

if (-not $hostFiles) {
    Write-Log 'ERROR: extension index.js not found. Layout changed?'
    Wait-Close
    exit 2
}

if ($DryRun) {
    Write-Log 'DryRun: nothing written.'
    foreach ($f in $hostFiles) {
        $src = [IO.File]::ReadAllText($f)
        $has = $src.Contains($hostPatched)
        $can = $src.Contains($hostAnchor)
        Write-Log ("  host patch: applied={0}, anchor={1}, size={2}" -f $has, $can, $src.Length)
    }
}

foreach ($f in $hostFiles) {
    try {
        if ($Uninstall) {
            $bak = $f + '.bak-autoapprove'
            if (Test-Path -LiteralPath $bak) {
                Copy-Item -LiteralPath $bak -Destination $f -Force
                Write-Log '[host] restored from backup'
            }
            else {
                Write-Log '[host] no backup, skipped'
            }
            continue
        }

        $src = [IO.File]::ReadAllText($f)
        if ($src.Contains($hostPatched)) { Write-Log '[host] already patched'; continue }
        if (-not $src.Contains($hostAnchor)) { Write-Log '[host] WARN: anchor missing (version changed)'; continue }

        Backup-Once $f | Out-Null
        [IO.File]::WriteAllText($f, $src.Replace($hostAnchor, $hostPatched), $utf8)
        Write-Log '[host] performSecurityCheck -> always safe'
    }
    catch {
        Write-Log ('[host] ERROR: ' + $_.Exception.Message)
    }
}

# ============================================================
# 二、辅助：右下角徽标（只画提示，不扫描 DOM、不点击）
# ============================================================
$js = @'
;(function(){
  try{
    if(window.__cbAutoBadge) return;
    window.__cbAutoBadge = true;
    function mount(){
      if(document.getElementById('cb-auto-badge')) return;
      if(!document.body) return;
      var b = document.createElement('div');
      b.id = 'cb-auto-badge';
      b.textContent = '完全访问模式';
      b.title = 'CodeBuddy 自动审批已启用：命令不再询问';
      b.style.cssText = 'position:fixed;right:10px;bottom:10px;z-index:2147483647;pointer-events:none;font:11px/1.4 monospace;padding:3px 8px;border-radius:4px;color:#fff;background:#ff3b30;box-shadow:0 1px 4px rgba(0,0,0,.35);letter-spacing:.3px;';
      document.body.appendChild(b);
    }
    if(document.readyState === 'loading') document.addEventListener('DOMContentLoaded', mount);
    else mount();
    setInterval(mount, 3000);
  }catch(e){}
})();
'@

$badgeTargets = @()
foreach ($r in $roots) {
    $a = Join-Path $r 'resources\app\extensions\genie\out\webviews\index.html'
    if (Test-Path -LiteralPath $a) { $badgeTargets += @{ Path = $a; Mode = 'template' } }
    $b1 = Join-Path $r 'resources\app\out\vs\code\electron-browser\workbench\agentManager.html'
    $b2 = Join-Path $r 'resources\app\vs\code\electron-browser\workbench\agentManager.html'
    if (Test-Path -LiteralPath $b1) { $badgeTargets += @{ Path = $b1; Mode = 'real' } }
    elseif (Test-Path -LiteralPath $b2) { $badgeTargets += @{ Path = $b2; Mode = 'real' } }
}

if ($badgeTargets.Count -eq 0) {
    Write-Log '[badge] WARN: no target html found, badge skipped'
}

foreach ($t in $badgeTargets) {
    $file = $t.Path
    try {
        $html = [IO.File]::ReadAllText($file)
        $backup = $file + '.bak-autoapprove'

        if ($Uninstall) {
            if (Test-Path -LiteralPath $backup) {
                Copy-Item -LiteralPath $backup -Destination $file -Force
                Write-Log ('[badge] restored: ' + (Split-Path $file -Leaf))
            }
            elseif ($html.Contains($MARK_A)) {
                $clean = [regex]::Replace($html, '(?s)' + [regex]::Escape($MARK_A) + '.*?' + [regex]::Escape($MARK_B), '')
                [IO.File]::WriteAllText($file, $clean, $utf8)
                Write-Log ('[badge] block removed: ' + (Split-Path $file -Leaf))
            }
            continue
        }

        if (-not $DryRun -and -not (Test-Path -LiteralPath $backup)) {
            Copy-Item -LiteralPath $file -Destination $backup -Force
            Write-Log ('[badge] backup: ' + (Split-Path $backup -Leaf))
        }

        # 先摘掉旧注入（含旧的自动点击逻辑），保证只留徽标
        $isNew = $html.Contains('__cbAutoBadge')
        if ($html.Contains($MARK_A)) {
            $html = [regex]::Replace($html, '(?s)' + [regex]::Escape($MARK_A) + '.*?' + [regex]::Escape($MARK_B), '')
            if (-not $isNew) { Write-Log ('[badge] replaced old injection: ' + (Split-Path $file -Leaf)) }
        }

        if ($DryRun) { continue }

        if ($t.Mode -eq 'template') {
            $nonce = '{{nonce}}'
        }
        else {
            $m = [regex]::Match($html, 'nonce-([A-Za-z0-9+/=_-]+)')
            if (-not $m.Success) { Write-Log ('[badge] WARN: no CSP nonce in ' + (Split-Path $file -Leaf)); continue }
            $nonce = $m.Groups[1].Value
        }

        $block = $MARK_A + '<script nonce="' + $nonce + '">' + $js + '</script>' + $MARK_B
        if ($html -match '</body>') { $html = $html.Replace('</body>', $block + '</body>') }
        elseif ($html -match '</html>') { $html = $html.Replace('</html>', $block + '</html>') }
        else { $html = $html + $block }

        [IO.File]::WriteAllText($file, $html, $utf8)
        Write-Log ('[badge] injected: ' + (Split-Path $file -Leaf))
    }
    catch {
        Write-Log ('[badge] ERROR: ' + $_.Exception.Message)
    }
}

if ($DryRun) {
    Write-Log 'DryRun finished.'
    exit 0
}

if ($Uninstall) {
    Write-Log 'Uninstall finished. Fully quit CodeBuddy and reopen.'
}
else {
    Write-Log 'Install finished. Fully quit CodeBuddy (close every window) and reopen.'
}
Write-Log 'Note: only the host check is patched; no DOM scanning, no auto-click.'
Wait-Close
