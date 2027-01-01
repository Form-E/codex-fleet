# 子机器一键安装：双击"一键安装（双击运行）.bat"即可。
# 不需要填主控 IP：子机器会把自己的 IP 自动报到 NAS，主控 IP 变了也不影响。
# 本文件需以 UTF-8 with BOM 保存。
$ErrorActionPreference = 'Stop'

function Stop-WithMessage([string]$msg) {
  Write-Host ''
  Write-Host $msg -ForegroundColor Red
  Write-Host ''
  Read-Host '按回车键关闭'
  exit 1
}

# 映射的网络盘在每台电脑上盘符不同，统一转成 \\IP\共享名 路径
function To-Unc([string]$p) {
  if ($p -match '^([A-Za-z]):[\\/]?(.*)$') {
    $drv = Get-PSDrive -Name $Matches[1] -ErrorAction SilentlyContinue
    if ($drv -and $drv.DisplayRoot -like '\\*') { return ($drv.DisplayRoot.TrimEnd('\') + '\' + $Matches[2]).TrimEnd('\') }
  }
  return $p
}

Write-Host '=== Codex 多电脑协同：子机器一键安装 ===' -ForegroundColor Green
if ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'heartbeat.ps1')).Contains('__FLEET_PUBLIC_KEY__')) {
  Stop-WithMessage '请从主控发布的共享目录安装。仓库源码未配置更新公钥。'
}
Write-Host '将请求管理员权限配置 OpenSSH 服务、防火墙、密钥登录及定时上报，可能影响现有 SSH 密码登录。请先核实主控公钥和共享目录权限。' -ForegroundColor Yellow
Write-Host "本机：$env:COMPUTERNAME    用户：$env:USERNAME（主控会用这个账户登录，请确认它已登录 Codex）"
Write-Host ''

if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'master.pub'))) {
  Stop-WithMessage '缺少 master.pub：请先在主控电脑的管理面板里点“生成钥匙（初始化）”，它会自动把 master.pub 放进这个文件夹。'
}
if (-not (Get-Command codex -ErrorAction SilentlyContinue)) {
  Write-Host '提醒：这个账户下没有找到 codex 命令。安装完成后请执行：npm i -g @openai/codex，然后执行 codex login' -ForegroundColor Yellow
  Write-Host ''
}

# IP 登记文件夹：和"1-主控电脑""2-子机器"并列的 _nodes
$registry = Join-Path (To-Unc (Split-Path $PSScriptRoot -Parent)) '_nodes'
if ($registry -notlike '\\*') {
  Write-Host "提醒：这个文件夹不在网络共享上（$registry），主控可能读不到这台电脑的 IP。" -ForegroundColor Yellow
}
# 先用当前账户报一次 IP（管理员窗口里访问不到 NAS 的情况也能保证登记成功）
try {
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'heartbeat.ps1') -Dir $registry
  if (Test-Path -LiteralPath (Join-Path $registry "$env:COMPUTERNAME.json")) { Write-Host "已把本机 IP 登记到 NAS：$registry" -ForegroundColor Green }
  else { Write-Host '提醒：IP 登记失败，请确认这台电脑能打开 NAS 上的这个文件夹。' -ForegroundColor Yellow }
}
catch { Write-Host "提醒：IP 登记失败：$($_.Exception.Message)" -ForegroundColor Yellow }
Write-Host ''

# 以管理员身份运行时看不到 Z: 这类映射盘，所以先把文件复制到本机临时目录
$tmp = Join-Path $env:TEMP 'codex-fleet-setup'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
foreach ($f in 'worker-setup.ps1', 'heartbeat.ps1', 'master.pub') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $tmp -Force }
# 反向连接（主控在“设置与安装”里启用后才有钥匙）：子机器和主控不在同一网段时自动使用
foreach ($f in 'tunnel.ps1', 'tunnel_ed25519') { if (Test-Path -LiteralPath (Join-Path $PSScriptRoot $f)) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $tmp -Force } }

$args1 = "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$tmp\worker-setup.ps1`" -RegistryDir `"$registry`" -UserProfilePath `"$env:USERPROFILE`" -UserName `"$env:USERNAME`""
Write-Host '接下来会弹出“是否允许此应用对你的设备进行更改”，请点“是”。'
try { Start-Process powershell.exe -Verb RunAs -ArgumentList $args1 }
catch { Stop-WithMessage '没有获得管理员权限，安装取消。请重新双击运行，并在弹窗里点“是”。' }
Write-Host '已在新窗口中开始安装，请查看新窗口的输出。这个窗口可以关闭。'
Start-Sleep -Seconds 3
