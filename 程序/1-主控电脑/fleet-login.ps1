# Run only for the master account that enabled login recovery in Settings.
param([Parameter(Mandatory=$true)][string]$Panel)
$ErrorActionPreference='Stop'
$until=(Get-Date).AddMinutes(3)
do {
  if (Test-Path -LiteralPath $Panel -PathType Leaf -ErrorAction SilentlyContinue) {
    $config=Join-Path (Split-Path $Panel -Parent) 'fleet.config.json'
    $settings=[IO.File]::ReadAllText($config)|ConvertFrom-Json
    if ($settings.master.user -ne $env:USERNAME) { throw '请使用主控账号。' }
    & $Panel
    return
  }
  Start-Sleep -Seconds 10
} while ((Get-Date) -lt $until)
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'login-error.txt'),"$(Get-Date -Format s) 无法连接 $Panel，请恢复网络后手动打开管理面板。")
