# 主控电脑：启用“反向连接”。只需在主控上双击“启用反向连接（双击运行）.bat”运行一次。
# 用途：有些子机器连在另一台无线路由器下（例如 192.168.0.x），主控连不进去。
# 启用后，这些子机器会主动连主控、搭一条隧道，主控通过隧道给它派任务；它们的网络和 IP 都不用改。
# 本文件需以 UTF-8 with BOM 保存。
$ErrorActionPreference = 'Stop'
function Stop-WithMessage([string]$msg) { Write-Host ''; Write-Host $msg -ForegroundColor Red; Write-Host ''; Read-Host '按回车键关闭'; exit 1 }
function To-Unc([string]$p) {
  if ($p -match '^([A-Za-z]):[\\/]?(.*)$') {
    $drv = Get-PSDrive -Name $Matches[1] -ErrorAction SilentlyContinue
    if ($drv -and $drv.DisplayRoot -like '\\*') { return ($drv.DisplayRoot.TrimEnd('\') + '\' + $Matches[2]).TrimEnd('\') }
  }
  return $p
}

Write-Host '=== 主控电脑：启用反向连接 ===' -ForegroundColor Green
$kitRoot = To-Unc (Split-Path $PSScriptRoot -Parent)
$workerDir = Join-Path $kitRoot '2-子机器'
$tunDir = Join-Path (Join-Path $kitRoot '_nodes') 'tunnel'
$key = Join-Path $workerDir 'tunnel_ed25519'

# 1. 隧道钥匙（放在 2-子机器 文件夹，子机器一键安装时会带上）。它只能在主控上开隧道端口，不能登录、不能执行命令。
if ((Test-Path -LiteralPath $key) -and -not (Test-Path -LiteralPath "$key.pub")) { cmd /c "del /f /q `"$key`"" | Out-Null }
if (-not (Test-Path -LiteralPath $key)) {
  $kg = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
  if (-not $kg) { Stop-WithMessage '找不到 ssh-keygen：请先在主控上安装 OpenSSH 客户端（设置 → 应用 → 可选功能）。' }
  # ssh-keygen 不能直接写到 NAS（中文网络路径会保存失败），先在本机临时目录生成再复制过去
  $kt = Join-Path $env:TEMP ('codex-fleet-keygen-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $kt | Out-Null
  $tk = Join-Path $kt 'tunnel_ed25519'
  $psi = New-Object Diagnostics.ProcessStartInfo $kg.Source
  $psi.Arguments = "-q -t ed25519 -N `"`" -C codex-fleet-tunnel -f `"$tk`""
  $psi.UseShellExecute = $false; $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true
  $p = [Diagnostics.Process]::Start($psi); $kerr = $p.StandardError.ReadToEnd(); $null = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
  if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath "$tk.pub")) { Stop-WithMessage "生成隧道钥匙失败：$kerr" }
  try {
    [IO.File]::WriteAllBytes($key, [IO.File]::ReadAllBytes($tk))
    [IO.File]::WriteAllBytes("$key.pub", [IO.File]::ReadAllBytes("$tk.pub"))
  }
  catch { Stop-WithMessage "隧道钥匙复制到 NAS 失败：$($_.Exception.Message)" }
  finally { try { Remove-Item -LiteralPath $kt -Recurse -Force -ErrorAction Stop } catch {} }
  Write-Host "已生成隧道钥匙：$key" -ForegroundColor Green
}
else { Write-Host "隧道钥匙已存在：$key" }

# 2. 把主控当前的 IP 和用户名写到 NAS，子机器据此找到主控（主控 IP 变了，管理面板会自动更新这个文件）
New-Item -ItemType Directory -Force -Path $tunDir | Out-Null
$ips = @()
foreach ($c in Get-NetIPConfiguration) {
  if (-not $c.IPv4DefaultGateway -or $c.NetAdapter.Status -ne 'Up') { continue }
  foreach ($a in @($c.IPv4Address)) { if ($a.IPAddress -notmatch '^(127|169\.254|198\.1[89])\.') { $ips += $a.IPAddress } }
}
$ips = @($ips | Where-Object { $_ -like '192.168.*' }) + @($ips | Where-Object { $_ -notlike '192.168.*' })
if (-not $ips) { Stop-WithMessage '没找到主控的局域网 IP。' }
$info = [pscustomobject]@{ computer = $env:COMPUTERNAME; user = $env:USERNAME; ip = $ips[0]; ips = $ips; time = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
[IO.File]::WriteAllText((Join-Path $tunDir '_master.json'), (ConvertTo-Json -InputObject $info), (New-Object Text.UTF8Encoding $false))
Write-Host "已登记主控：$($ips[0])  用户 $env:USERNAME"

# 3. 在主控上开启 SSH 服务，并只允许隧道钥匙开端口（需要管理员权限）
$tmp = Join-Path $env:TEMP 'codex-fleet-master-tunnel'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
Copy-Item -LiteralPath (Join-Path $workerDir 'worker-setup.ps1') -Destination $tmp -Force
Copy-Item -LiteralPath "$key.pub" -Destination (Join-Path $tmp 'tunnel_ed25519.pub') -Force
[IO.File]::WriteAllBytes((Join-Path $tmp 'tunnel_ed25519'), [IO.File]::ReadAllBytes($key))   # 只用于最后的自检
# ssh 不接受别的账户（例如 CodexSandboxUsers）也能读的私钥：自检用的这份只留当前用户
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value; $null = icacls (Join-Path $tmp 'tunnel_ed25519') /inheritance:r /grant "*${me}:F" 2>&1
$a = "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$tmp\worker-setup.ps1`" -TunnelServer -TunnelPub `"$tmp\tunnel_ed25519.pub`" -TunnelKey `"$tmp\tunnel_ed25519`" -UserProfilePath `"$env:USERPROFILE`" -UserName `"$env:USERNAME`""
Write-Host ''
Write-Host '接下来会弹出“是否允许此应用对你的设备进行更改”，请点“是”。'
try { Start-Process powershell.exe -Verb RunAs -ArgumentList $a } catch { Stop-WithMessage '没有获得管理员权限，已取消。请重新双击运行，并在弹窗里点“是”。' }
Write-Host ''
Write-Host '新窗口出现绿色的 self-test: OK 和 MASTER READY FOR REVERSE TUNNELS 就表示主控这边好了；出现红框请拍照发给负责人。' -ForegroundColor Green
Write-Host '然后在连不上的子机器上重新双击一次“一键安装”，几分钟内卡片就会变绿。' -ForegroundColor Green
Write-Host ''
Read-Host '按回车键关闭'
