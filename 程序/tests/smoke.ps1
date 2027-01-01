# Windows PowerShell 5.1. Uses an isolated local folder, not the live network.
$ErrorActionPreference='Stop'
$src=Split-Path $PSScriptRoot -Parent
$publish=Join-Path $src 'publish.ps1'
$parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$target=[IO.Path]::Combine($parent,'codex-fleet-test-'+[guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $target) { throw 'Test folder already exists.' }
$null=[IO.Directory]::CreateDirectory($target)
$testKey=$null
function Require($ok,[string]$reason) { if (!$ok) { throw $reason } }
try {
  foreach($s in (Get-ChildItem -LiteralPath $src -Recurse -File -Filter '*.ps1')) {
    $tokens=$null; $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($s.FullName,[ref]$tokens,[ref]$errors)
    Require (!$errors.Count) "Parse error in $($s.Name): $($errors[0])"
  }
  $foreign=Join-Path $target 'unmanaged'
  $null=[IO.Directory]::CreateDirectory($foreign)
  [IO.File]::WriteAllText("$foreign\keep.txt",'preserve')
  $refused=$false
  try { & $publish -Destination $foreign } catch { $refused=$true }
  Require ($refused -and [IO.File]::ReadAllText("$foreign\keep.txt") -eq 'preserve') 'Unmanaged folder was not protected.'
  $dest=Join-Path $target 'test deployment'
  & $publish -Destination $dest
  $master="$dest\1-主控电脑"
  $worker="$dest\2-子机器"
  $record=[IO.File]::ReadAllText("$dest\_updates\publisher.json")|ConvertFrom-Json
  Require ($record.id -match '^[a-f0-9]{32}$') 'No deployment id'
  $testKey=[Security.Cryptography.CngKey]::Open("CodexFleet.Publisher.$($record.id)")
  $pub=[Convert]::ToBase64String($testKey.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
  Require ($pub -ceq $record.public) 'Publisher mismatch'
  Require ([IO.File]::ReadAllText("$worker\heartbeat.ps1").Contains("`$public='$pub'")) 'Public key not pinned'
  Require (!(Test-Path -LiteralPath "$worker\master.pub")) 'A live SSH public key was copied'
  $cfgFile="$master\fleet.config.json"
  $cfg=[IO.File]::ReadAllText($cfgFile)|ConvertFrom-Json
  Require ($cfg.master.user -eq $env:USERNAME -and $cfg.master.computer -eq $env:COMPUTERNAME -and !$cfg.workers.Count -and !$cfg.reviewer.enabled) 'Invalid defaults'
  $cfg.projectRepo='C:/test/example'
  [IO.File]::WriteAllText($cfgFile,($cfg|ConvertTo-Json -Depth 8))
  [IO.File]::WriteAllText("$dest\_queue\keep.txt",'private')
  $signed=[IO.File]::ReadAllText("$dest\_updates\latest.json")
  $envelope=$signed|ConvertFrom-Json
  $data=[Convert]::FromBase64String($envelope.data)
  $signature=[Convert]::FromBase64String($envelope.signature)
  $reader=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($pub),[Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
  $verify=[Security.Cryptography.ECDsaCng]::new($reader)
  try { Require ($verify.VerifyData($data,$signature)) 'Invalid package signature' }
  finally { $verify.Dispose();$reader.Dispose() }
  $pkg=[Text.Encoding]::UTF8.GetString($data)|ConvertFrom-Json
  Require ($pkg.schema -eq 1 -and $pkg.version -match '^\d{17}$' -and @($pkg.files.PSObject.Properties).Count -eq 5) 'Bad package'
  foreach ($name in 'adapter-rules.ps1','worker-run.ps1','worker-apps.ps1','worker-catalog.ps1','review-prompt.md') {
    $dir=if ($name.EndsWith('.md')){'templates'}else{'remote'}
    Require ([Convert]::ToBase64String([IO.File]::ReadAllBytes("$master\$dir\$name")) -ceq $pkg.files.$name) "Payload mismatch $name"
  }
  foreach ($bat in (Get-ChildItem -LiteralPath $dest -File -Recurse -Filter '*.bat')) {
    $ref=[regex]::Match([IO.File]::ReadAllText($bat.FullName),'(?i)%~dp0([^"\r\n]+\.ps1)')
    Require ($ref.Success -and [IO.File]::Exists((Join-Path $bat.DirectoryName $ref.Groups[1].Value))) "Broken launcher $($bat.Name)"
  }
  & $publish -Destination $dest
  Require ([IO.File]::ReadAllText("$dest\_updates\latest.json") -ceq $signed) 'Same files created a different release'
  Require (([IO.File]::ReadAllText($cfgFile)|ConvertFrom-Json).projectRepo -eq 'C:/test/example') 'Deployment replaced local settings'
  Require ([IO.File]::ReadAllText("$dest\_queue\keep.txt") -ceq 'private') 'Deployment replaced queue'
  & "$master\fleet.ps1" nodes
  Write-Output 'PASS: parse, first publish, package, launchers, repeat publish, config, queue, CLI'
} finally {
  if ($testKey) { try { $testKey.Delete() } finally { $testKey.Dispose() } }
  $resolved=(Resolve-Path -LiteralPath $target).Path
  if ($resolved -eq $target -and (Split-Path $resolved -Parent) -eq $parent -and (Split-Path $resolved -Leaf) -match '^codex-fleet-test-[0-9a-f]{32}$' -and !((Get-Item -LiteralPath $resolved).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
