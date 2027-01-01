# 显示本机的电脑名、用户名、IP，并复制到剪贴板。不需要管理员权限。
$ErrorActionPreference = 'SilentlyContinue'
$user = $env:USERNAME
$pc = $env:COMPUTERNAME

# 有默认网关的网卡通常就是连着公司网络的那块
$cfgs = Get-NetIPConfiguration | Where-Object { $_.IPv4Address -and $_.NetAdapter.Status -eq 'Up' }
$main = @(); $other = @()
foreach ($c in $cfgs) {
  foreach ($a in @($c.IPv4Address)) {
    if ($a.IPAddress -like '169.254.*' -or $a.IPAddress -like '127.*') { continue }
    $line = '{0,-16} （网卡：{1}）' -f $a.IPAddress, $c.InterfaceAlias
    # 198.18/198.19 是代理/加速软件的虚拟网卡，不是局域网地址
    if ($a.IPAddress -match '^198\.1[89]\.') { $other += ($line + ' 代理软件虚拟网卡，不要用'); continue }
    if ($c.IPv4DefaultGateway) { $main += $line } else { $other += $line }
  }
}

$codex = if (Get-Command codex) { (& cmd /c 'codex --version 2>&1' | Select-Object -First 1) } else { '未安装（需要：npm i -g @openai/codex，然后 codex login）' }
$claude = if (Get-Command claude) { (& cmd /c 'claude --version 2>&1' | Select-Object -First 1) } else { '未安装（只有审查机需要）' }
$git = if (Get-Command git) { (& cmd /c 'git --version 2>&1' | Select-Object -First 1) } else { '未安装' }
$sshd = Get-Service sshd
$sshdText = if ($sshd) { "已安装，状态：$($sshd.Status)" } else { '未安装（运行 worker-setup.ps1 会自动安装）' }

$text = @"
电脑名   : $pc
用户名   : $user
IP 地址  : $(if ($main) { $main -join "`r`n           " } else { '（没找到连着网关的网卡，见下方其他 IP）' })
$(if ($other) { "其他 IP  : " + ($other -join "`r`n           ") })
Codex    : $codex
Claude   : $claude
Git      : $git
SSH 服务 : $sshdText
"@

Write-Host ''
Write-Host '================ 本机信息 ================' -ForegroundColor Green
Write-Host $text
Write-Host '==========================================' -ForegroundColor Green
Write-Host '说明：' -ForegroundColor Yellow
Write-Host '  · 配置里填的 IP 是"IP 地址"那一行（通常是 192.168.x.x 或 10.x.x.x）。'
Write-Host '  · 配置里填的用户名就是"用户名"那一行。使用微软账户登录时也填这里显示的名字，不要填邮箱。'
Write-Host '  · 有多个 IP 时，选和主控电脑在同一网段的那个（前三段相同，例如 192.168.1.x）。'
try { Set-Clipboard -Value $text; Write-Host '  · 以上信息已复制到剪贴板，可以直接粘贴发给负责主控的人。' -ForegroundColor Cyan } catch {}
Write-Host ''
