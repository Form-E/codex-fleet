# IP reporting and signed worker updates. Runs as the same interactive user as the original IP report.
param([string]$Dir,[string]$Root='C:\codex-fleet',[switch]$Install,[string]$Computer,[string]$Account,[string]$ExpectedHash)
$ErrorActionPreference='Stop'
$utf=[Text.UTF8Encoding]::new($false)
$public='__FLEET_PUBLIC_KEY__'

function Update-Digest($path) {
  $sha=[Security.Cryptography.SHA256]::Create()
  try { [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($path))).Replace('-','') }
  finally { $sha.Dispose() }
}
function Write-Atomic($path,[byte[]]$bytes) {
  $tmp="$path.$([guid]::NewGuid().ToString('N')).tmp"
  try {
    [IO.File]::WriteAllBytes($tmp,$bytes)
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($tmp,$path,[NullString]::Value) }
    else { [IO.File]::Move($tmp,$path) }
  } finally { [IO.File]::Delete($tmp) }
}
function Worker-Path($path) {
  if ($path -notmatch '^[a-z]:[\\/]' -or [IO.DriveInfo]::new($path).DriveType -ne 'Fixed') { throw '工作机目录必须在本机磁盘。' }
  $path=[IO.Path]::GetFullPath($path).TrimEnd('\')
  foreach ($sub in 'bin','inbox','outbox','jobs') {
    if (![IO.Directory]::Exists("$path\$sub")) { throw "工作机目录不完整 $path" }
  }
  $path
}
if ($Install) {
  if (($Computer -and $Computer -ne $env:COMPUTERNAME) -or ($Account -and $Account -ne $env:USERNAME)) { throw '工位身份不匹配。' }
  if ($ExpectedHash -and (Update-Digest $PSCommandPath) -ne $ExpectedHash) { throw '初始化文件校验失败。' }
  $task=Get-ScheduledTask -TaskName 'codex-fleet-ip-report' -ErrorAction Stop
  if ($task.State -eq 'Disabled' -or $task.Actions.Count -ne 1 -or $task.Actions[0].Arguments -notmatch '^"?([a-z]:\\[^"]+\\bin)\\heartbeat\.vbs"?$') { throw '未找到正常的工位上报任务，请核对一次性安装。' }
  $bin=$Matches[1]
  if (![IO.File]::Exists("$bin\heartbeat.ps1") -or ![IO.File]::Exists("$bin\heartbeat.vbs")) { throw '找不到本地上报脚本。' }
  if (!$PSBoundParameters.ContainsKey('Root')) {
    $Root=Split-Path $bin -Parent
    $conf="$(Split-Path $PSScriptRoot -Parent)\1-主控电脑\fleet.config.json"
    if ([IO.File]::Exists($conf)) {
      $cfg=[IO.File]::ReadAllText($conf)|ConvertFrom-Json
      $pc=@($cfg.workers)+@($cfg.reviewer)|Where-Object { $_.computer -eq $env:COMPUTERNAME -and $_.user -eq $env:USERNAME -and $_.enabled -ne $false }|Select-Object -First 1
      if ($pc.root) { $Root=$pc.root }
    }
  }
  $Root=Worker-Path $Root
  $path="$bin\heartbeat.ps1"
  if (![IO.File]::Exists("$path.pre-update")) { [IO.File]::Copy($path,"$path.pre-update") }
  Write-Atomic "$bin\update-target.txt" ($utf.GetBytes($Root))
  Write-Atomic $path ([IO.File]::ReadAllBytes($PSCommandPath))
  if ((Update-Digest $path) -ne (Update-Digest $PSCommandPath)) { throw '更新入口回读失败。' }
  Write-Output "FLEET_AUTO_READY $env:COMPUTERNAME $Root"
  try { Start-ScheduledTask -TaskName 'codex-fleet-ip-report' -ErrorAction Stop }
  catch { Write-Warning '已接入。等待下一次定时上报。' }
  return
}
if (!$Dir) { throw 'Missing IP registry folder' }

function Read-Package($file) {
  if (![IO.File]::Exists($file)) { throw '未读到共享更新包，等待下次检查' }
  if ([IO.FileInfo]::new($file).Length -gt 4MB) { throw '更新包过大' }
  $envelope=[IO.File]::ReadAllText($file)|ConvertFrom-Json
  $data=[Convert]::FromBase64String($envelope.data)
  $key=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($public),[Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
  $verifier=[Security.Cryptography.ECDsaCng]::new($key)
  try {
    if (!$verifier.VerifyData($data,[Convert]::FromBase64String($envelope.signature))) { throw '更新包签名不正确' }
  } finally { $verifier.Dispose();$key.Dispose() }
  $pkg=$utf.GetString($data)|ConvertFrom-Json
  if ($pkg.schema -ne 1 -or $pkg.version -notmatch '^\d{17}$' -or @($pkg.files.PSObject.Properties).Count -ne 5) { throw '不支持的更新包' }
  $pkg
}
function Test-WorkerVersion($folder,$id) {
  $p=[Diagnostics.Process]::new()
  $p.StartInfo.FileName="$PSHOME\powershell.exe"
  $p.StartInfo.Arguments="-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""$folder\worker-run.ps1"" -Mode health"
  $p.StartInfo.UseShellExecute=$false
  $p.StartInfo.CreateNoWindow=$true
  $p.StartInfo.RedirectStandardOutput=$true
  $p.StartInfo.RedirectStandardError=$true
  try {
    [void]$p.Start()
    $stdout=$p.StandardOutput.ReadToEndAsync()
    $stderr=$p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit(35000)) { $p.Kill();throw '新版本自检超时' }
    if (!$stdout.Wait(3000) -or !$stderr.Wait(3000) -or $p.ExitCode -or $stderr.Result.Trim() -or $stdout.Result -notmatch 'FLEET2 ([a-zA-Z0-9+/=]+)') { throw '新版本启动自检失败' }
    $h=$utf.GetString([Convert]::FromBase64String($Matches[1]))|ConvertFrom-Json
    if ($h.release -cne $id -or $h.host -ne $env:COMPUTERNAME -or $h.version -ne 2) { throw '自检版本或机器身份不符' }
  } finally { $p.Dispose() }
}
function Legacy-Busy {
  foreach ($lock in [IO.Directory]::EnumerateFiles("$Root\outbox",'*.lock')) {
    try { $stream=[IO.File]::Open($lock,'Open','ReadWrite','None');$stream.Dispose() }
    catch [IO.IOException] { return $true }
  }
  $entry=[regex]::Escape("$Root\bin\worker-run.ps1")
  [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -OperationTimeoutSec 4|Where-Object { ($_.CommandLine -replace '/','\') -match $entry })
}
function Sync-Worker {
  $versions="$Root\versions"
  [void][IO.Directory]::CreateDirectory($versions)
  $gate=$null;$exclusive=$null
  try {
    try { $gate=[IO.File]::Open("$versions\update.lock",'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { $status.state='busy';return }
    $pointer="$versions\current.txt"
    if ([IO.File]::Exists($pointer)) {
      $status.version=[IO.File]::ReadAllText($pointer).Trim()
      if ($status.version -notmatch '^\d{17}$') { throw '本机版本记录异常' }
    }
    $pkg=Read-Package "$share\_updates\latest.json"
    $id=$pkg.version
    $status.target=$id
    if ($status.version -and $id -lt $status.version) { throw '共享版本较旧，保留本机版本' }
    $folder="$versions\$id"
    $entry="$Root\bin\worker-run.ps1"
    $entryOk=[IO.File]::Exists($entry) -and [IO.File]::ReadAllText($entry).Contains('# FLEET_VERSION_ENTRY_1')
    $same=$status.version -eq $id
    if (!$same) { [void][IO.Directory]::CreateDirectory($folder) }
    foreach ($name in 'adapter-rules.ps1','worker-catalog.ps1','worker-apps.ps1','worker-run.ps1','review-prompt.md') {
      if (!$pkg.files.$name) { throw "缺少 $name" }
      $bytes=[Convert]::FromBase64String($pkg.files.$name)
      if (!$same) {
        if ($name.EndsWith('.ps1')) {
          $tokens=$null;$errors=$null
          $null=[Management.Automation.Language.Parser]::ParseInput($utf.GetString($bytes).TrimStart([char]0xfeff),[ref]$tokens,[ref]$errors)
          if ($errors.Count) { throw "脚本检查失败 $name" }
        }
        Write-Atomic "$folder\$name" $bytes
      }
      if ([Convert]::ToBase64String([IO.File]::ReadAllBytes("$folder\$name")) -cne $pkg.files.$name) { throw "本机回读有误 $name" }
    }
    if ($same -and $entryOk) { $status.state='current';return }
    if (!$entryOk -and (Legacy-Busy)) { $status.state='busy';return }
    $config="$Root\bin\worker.config.json"
    if (![IO.File]::Exists($config)) {
      $defaults=@{codexCommand='codex';codexExecArgs=@('exec','--skip-git-repo-check');claudeCommand='claude';claudeArgs=@('-p','--allowedTools','Read,Grep,Glob');codexEvents=$true}
      Write-Atomic $config ($utf.GetBytes(($defaults|ConvertTo-Json)))
    }
    Test-WorkerVersion $folder $id
    try { $exclusive=[IO.File]::Open("$versions\use.lock",'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { $status.state='busy';return }
    if (!$entryOk -and (Legacy-Busy)) { $status.state='busy';return }
    if (!$entryOk -and [IO.File]::Exists($entry) -and ![IO.File]::Exists("$entry.pre-update")) { [IO.File]::Copy($entry,"$entry.pre-update") }
    if (!$same) { Write-Atomic $pointer ($utf.GetBytes($id)) }
    try {
      if (!$entryOk) { Write-Atomic $entry ([IO.File]::ReadAllBytes("$folder\worker-run.ps1")) }
    } catch {
      if (!$same) {
        if ($status.version) { Write-Atomic $pointer ($utf.GetBytes($status.version)) }
        else { [IO.File]::Delete($pointer) }
      }
      throw
    }
    $status.version=$id;$status.state='current'
  } finally {
    if ($exclusive) { $exclusive.Dispose() }
    if ($gate) { $gate.Dispose() }
  }
}

# The initial installer calls heartbeat from the share just to report the IP.
# Only the locally installed copy is allowed to update the worker.
$status=$null
if ([IO.Path]::GetFullPath("$Root\bin").TrimEnd('\') -eq $PSScriptRoot) {
  $status=[ordered]@{agent=1;version='';target='';state='error';message='';checkedUtc=[datetime]::UtcNow.ToString('o')}
  try {
    if ([IO.File]::Exists("$PSScriptRoot\update-target.txt")) { $Root=[IO.File]::ReadAllText("$PSScriptRoot\update-target.txt").Trim() }
    $Root=Worker-Path $Root
    $share=[IO.Path]::GetDirectoryName($Dir.TrimEnd('\'))
    Sync-Worker
  } catch {
    $reason=($_.Exception.Message -replace '\s+',' ').Trim()
    $status.message=$reason.Substring(0,[Math]::Min(180,$reason.Length))
  }
  try { Write-Atomic "$PSScriptRoot\update-status.json" ($utf.GetBytes((ConvertTo-Json -InputObject $status))) } catch {}
}
$ErrorActionPreference='SilentlyContinue'
$ips = @()
foreach ($c in Get-NetIPConfiguration) {
  if (-not $c.IPv4DefaultGateway -or $c.NetAdapter.Status -ne 'Up') { continue }
  foreach ($a in @($c.IPv4Address)) {
    # skip loopback, link-local and proxy/TUN addresses (198.18.x / 198.19.x)
    if ($a.IPAddress -notmatch '^(127|169\.254|198\.1[89])\.') { $ips += $a.IPAddress }
  }
}
# prefer the usual office range
$best = @($ips | Where-Object { $_ -like '192.168.*' }) + @($ips | Where-Object { $_ -notlike '192.168.*' })
$sshd = (Get-Service sshd).Status

$info = [ordered]@{
  computer = $env:COMPUTERNAME
  user     = $env:USERNAME
  ip       = $(if ($best) { $best[0] } else { '' })
  ips      = $ips
  root     = $Root
  sshd     = "$sshd"
  time     = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
}
if ($status) { $info.update=$status }
New-Item -ItemType Directory -Force -Path $Dir | Out-Null
Write-Atomic (Join-Path $Dir "$env:COMPUTERNAME.json") ($utf.GetBytes((ConvertTo-Json -InputObject ([pscustomobject]$info) -Depth 5)))
