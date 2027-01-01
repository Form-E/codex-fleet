# 在主控电脑的干净源码目录运行。密钥留在本机 Windows 用户的密钥存储。
[CmdletBinding()]
param([string]$Destination)
if (!$Destination) { $Destination=Read-Host '把共享文件夹的完整路径粘贴到这里，再按回车' }
if ([string]::IsNullOrWhiteSpace($Destination)) { throw '未输入共享文件夹路径，已取消。' }
$Destination=$Destination.Trim().Trim('"')
$ErrorActionPreference='Stop'
$source=$PSScriptRoot
if ($source -notmatch '^[a-z]:\\' -or [IO.DriveInfo]::new($source).DriveType -ne 'Fixed') { throw '请从发布电脑的本地项目目录同步。' }
$kit='1-主控电脑'; $sub='2-子机器'

if ($Destination -notmatch '^(?:[a-z]:[\\/]|\\\\[^\\]+\\[^\\]+\\)') { throw '需要本机绝对路径或 UNC 共享目录。' }
$Destination=[IO.Path]::GetFullPath($Destination).TrimEnd('\')
if ($Destination.Length -lt 4 -or ($Destination+'\').StartsWith($source+'\',[StringComparison]::OrdinalIgnoreCase)) { throw '请选择源码树以外的单独空目录。' }
$identity="$Destination\_updates\publisher.json"
$configPath="$Destination\$kit\fleet.config.json"
$first=![IO.File]::Exists($identity)
if ($first) {
  if ((Test-Path -LiteralPath $Destination) -and (Get-ChildItem -LiteralPath $Destination -Force | Select-Object -First 1)) { throw '首次发布要求空目录。拒绝覆盖现有部署。' }
  $id=[guid]::NewGuid().ToString('N')
} else {
  $publisher=[IO.File]::ReadAllText($identity)|ConvertFrom-Json
  $id=$publisher.id
  if ($id -notmatch '^[0-9a-f]{32}$' -or !$publisher.public) { throw '共享目录缺少有效的发布标识。' }
  if (![IO.File]::Exists($configPath) -and [IO.File]::Exists("$Destination\_updates\latest.json")) { throw '现有部署缺少配置，请先恢复备份。' }
}
$keyName="CodexFleet.Publisher.$id"
$utf=[Text.UTF8Encoding]::new($false)
function Read-File64($path) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) }
function Test-ScriptSource($name,$bytes) {
  if (!$bytes.Length) { throw "文件为空 $name" }
  if ($name.EndsWith('.ps1')) {
    $t=$null; $e=$null
    $null=[Management.Automation.Language.Parser]::ParseInput($utf.GetString($bytes).TrimStart([char]0xfeff),[ref]$t,[ref]$e)
    if ($e.Count) { throw "脚本语法错误 $name $($e[0].Message)" }
  }
}
function Write-SyncFile($path,[byte[]]$data) {
  $b64=[Convert]::ToBase64String($data)
  if ([IO.File]::Exists($path) -and (Read-File64 $path) -ceq $b64) { return }
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
  $tmp="$path.$([guid]::NewGuid().ToString('N')).tmp"
  try {
    [IO.File]::WriteAllBytes($tmp,$data)
    if ((Read-File64 $tmp) -cne $b64) { throw "写入校验失败 $path" }
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($tmp,$path,[NullString]::Value) }
    else { [IO.File]::Move($tmp,$path) }
    if ((Read-File64 $path) -cne $b64) { throw "回读校验失败 $path" }
    $script:count++
  } finally { [IO.File]::Delete($tmp) }
}

# 只复制明确列出的发行文件。保留共享目录的工位、密钥、任务与项目配置。
$manifest=@(
  '1-主控电脑\AGENTS.md'
  '1-主控电脑\check-dispatch.ps1'
  '1-主控电脑\enable-tunnel.ps1'
  '1-主控电脑\fleet-adapt.ps1'
  '1-主控电脑\fleet-apps.ps1'
  '1-主控电脑\fleet-gui.ps1'
  '1-主控电脑\fleet-login.ps1'
  '1-主控电脑\fleet-ops.ps1'
  '1-主控电脑\fleet-queue.ps1'
  '1-主控电脑\fleet.ps1'
  '1-主控电脑\remote\adapter-rules.ps1'
  '1-主控电脑\remote\worker-apps.ps1'
  '1-主控电脑\remote\worker-catalog.ps1'
  '1-主控电脑\remote\worker-run.ps1'
  '1-主控电脑\skill\codex-fleet\scripts\init-project.ps1'
  '1-主控电脑\skill\codex-fleet\SKILL.md'
  '1-主控电脑\skill\install-skill.ps1'
  '1-主控电脑\tasks.example.json'
  '1-主控电脑\templates\ComfyUI-连通测试.json'
  '1-主控电脑\templates\review-default.md'
  '1-主控电脑\templates\review-prompt.md'
  '1-主控电脑\templates\task-header.md'
  '1-主控电脑\启用反向连接（双击运行）.bat'
  '1-主控电脑\安装Codex技能（双击运行）.bat'
  '1-主控电脑\工程队列使用说明.md'
  '1-主控电脑\打开管理面板.bat'
  '1-主控电脑\本地软件协作说明.md'
  '1-主控电脑\查看工程队列（只读）.bat'
  '1-主控电脑\软件自动适配说明.md'
  '1-主控电脑\逐机检查更新和派工（主控）.bat'
  '2-子机器\heartbeat.ps1'
  '2-子机器\install.ps1'
  '2-子机器\setup-apps.ps1'
  '2-子机器\show-info.ps1'
  '2-子机器\tunnel.ps1'
  '2-子机器\worker-setup.ps1'
  '2-子机器\一键安装（双击运行）.bat'
  '2-子机器\使用说明.txt'
  '2-子机器\查看本机信息.bat'
  '2-子机器\配置本地软件（双击运行）.bat'
  '1-主控电脑\子机自动更新说明.md'
)
$stage=[ordered]@{}
foreach ($rel in $manifest) {
  $bytes=[IO.File]::ReadAllBytes("$source\$rel")
  Test-ScriptSource $rel $bytes
  $stage[$rel]=$bytes
}
$defaults=[IO.File]::ReadAllText("$source\$kit\fleet.config.example.json")|ConvertFrom-Json
$defaults.master.user=$env:USERNAME
$defaults.master.computer=$env:COMPUTERNAME
$defaults.master.host=$env:COMPUTERNAME
$defaults.sshKey="~/.ssh/codex_fleet_$id"
$files=[ordered]@{}
$payloadPaths=@('remote\adapter-rules.ps1','remote\worker-catalog.ps1','remote\worker-apps.ps1','remote\worker-run.ps1','templates\review-prompt.md')
foreach ($path in $payloadPaths) {
  $data=[IO.File]::ReadAllBytes("$source\$kit\$path")
  Test-ScriptSource $path $data
  $files[[IO.Path]::GetFileName($path)]=[Convert]::ToBase64String($data)
}
if ($utf.GetString([Convert]::FromBase64String($files['worker-run.ps1'])) -notmatch '# FLEET_VERSION_ENTRY_1') { throw '工作机脚本缺少版本切换入口。' }

$key=if ($first) {
  [Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,$keyName)
} else {
  if (![Security.Cryptography.CngKey]::Exists($keyName)) { throw '此 Windows 账号没有原部署的发布私钥。请使用原主控账号。' }
  [Security.Cryptography.CngKey]::Open($keyName)
}
$signer=[Security.Cryptography.ECDsaCng]::new($key)
$gate=$null
try {
  $public=[Convert]::ToBase64String($key.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
  if (!$first -and $public -cne $publisher.public) { throw '发布公钥不匹配，已停止。' }
  $heartbeat="$sub\heartbeat.ps1"
  $template=$utf.GetString($stage[$heartbeat])
  if (!$template.Contains('__FLEET_PUBLIC_KEY__')) { throw '缺少更新公钥占位符。' }
  $stage[$heartbeat]=$utf.GetBytes($template.Replace('__FLEET_PUBLIC_KEY__',$public))
  Test-ScriptSource $heartbeat $stage[$heartbeat]
  [void][IO.Directory]::CreateDirectory("$Destination\_updates")
  $gate=[IO.File]::Open("$Destination\_updates\publish.lock",'OpenOrCreate','ReadWrite','None')
  $count=0
  if ($first) {
    if ([IO.File]::Exists($identity)) { throw '其他发布者已初始化此目录。' }
    Write-SyncFile $identity ($utf.GetBytes((@{id=$id; public=$public}|ConvertTo-Json -Compress)))
  }
  if (![IO.File]::Exists($configPath)) {
    Write-SyncFile $configPath ($utf.GetBytes(($defaults|ConvertTo-Json -Depth 8)))
  }
  foreach ($dir in '_nodes','_queue','_adapters') { [void][IO.Directory]::CreateDirectory("$Destination\$dir") }
  foreach ($rel in $manifest) { Write-SyncFile "$Destination\$rel" $stage[$rel] }
  foreach ($path in $payloadPaths) {
    if ((Read-File64 "$Destination\$kit\$path") -cne $files[[IO.Path]::GetFileName($path)]) {
      throw "共享目录仍在同步 $path"
    }
  }
  $dest="$Destination\_updates\latest.json"
  $version=[datetime]::UtcNow.ToString('yyyyMMddHHmmssfff')
  if ([IO.File]::Exists($dest) -and [IO.FileInfo]::new($dest).Length -le 4MB) {
    $prior=$null
    try {
      $envData=[IO.File]::ReadAllText($dest)|ConvertFrom-Json
      $raw=[Convert]::FromBase64String($envData.data)
      if ($signer.VerifyData($raw,[Convert]::FromBase64String($envData.signature))) { $prior=$utf.GetString($raw)|ConvertFrom-Json }
    } catch {}
    if ($prior -and $prior.schema -eq 1) {
      if (($prior.files|ConvertTo-Json -Compress) -ceq ($files|ConvertTo-Json -Compress)) {
        Write-Output "子机版本 $($prior.version) 无变化，已同步 $count 个文件"
        return
      }
      if ($version -le $prior.version) { throw '发布电脑时间落后于上个版本，请校对时间后重试。' }
    }
  }
  $data=$utf.GetBytes((ConvertTo-Json -InputObject ([ordered]@{schema=1;version=$version;files=$files}) -Depth 5 -Compress))
  $sig=$signer.SignData($data)
  if (!$signer.VerifyData($data,$sig)) { throw '发布签名自检失败。' }
  $out=$utf.GetBytes((ConvertTo-Json -InputObject @{data=[Convert]::ToBase64String($data);signature=[Convert]::ToBase64String($sig)} -Compress))
  if ($out.Length -gt 4MB) { throw '更新包超过 4 MB，未发布。' }
  Write-SyncFile $dest $out
  Write-Output "子机版本 $version 已发布，共同步 $count 个文件"
} finally {
  if ($gate) { $gate.Dispose() }
  $signer.Dispose();$key.Dispose()
}
