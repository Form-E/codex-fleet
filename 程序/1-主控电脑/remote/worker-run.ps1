<#
  codex-fleet : runs ON a worker / reviewer PC, called by the master over SSH.
  Lives in <root>\bin\worker-run.ps1 (root default C:\codex-fleet).

  -Mode check                          print versions
  -Mode codex  -RunId r -JobId j       unpack inbox\r.zip, run codex exec with inbox\j.prompt.txt,
                                       write outbox\j.patch / j.result.md / j.log.txt / j.status.json
  -Mode review -JobId j                run claude -p on inbox\j.task.txt / j.patch / j.result.md,
                                       write outbox\j.review.md
  -Mode clean  -RunId r                delete temp files of a run
#>
param(
  [Parameter(Mandatory = $true)][ValidateSet('check', 'codex', 'review', 'clean', 'ae','health','inspect','app','collect')][string]$Mode,
  [string]$RunId,
  [string]$JobId,
  [long]$Budget=0, [int]$LimitSec=3600
)
$ErrorActionPreference = 'Continue'
# FLEET_VERSION_ENTRY_1
# Hold a shared lease for the whole call. The updater changes the pointer only when it can lock exclusively.
$Root = Split-Path $PSScriptRoot -Parent
$release=''
if ([IO.Path]::GetFileName($Root) -eq 'versions' -and [IO.Path]::GetFileName($PSScriptRoot) -match '^\d{17}$') {
  $release=[IO.Path]::GetFileName($PSScriptRoot)
  $Root=Split-Path $Root -Parent
} elseif ([IO.File]::Exists("$Root\versions\current.txt")) {
  $use=$null
  for ($attempt=0;$attempt -lt 60 -and !$use;$attempt++) {
    try { $use=[IO.File]::Open("$Root\versions\use.lock",'OpenOrCreate','ReadWrite','ReadWrite') }
    catch [IO.IOException] { Start-Sleep -Milliseconds 100 }
  }
  if (!$use) { Write-Output 'ERROR: Worker update in progress';exit 2 }
  try {
    $active=[IO.File]::ReadAllText("$Root\versions\current.txt").Trim()
    if ($active -notmatch '^\d{17}$' -or ![IO.File]::Exists("$Root\versions\$active\worker-run.ps1")) { throw 'Invalid active worker version' }
    & "$Root\versions\$active\worker-run.ps1" @PSBoundParameters
    exit $LASTEXITCODE
  } catch { Write-Output "ERROR: $($_.Exception.Message)";exit 2 }
  finally { $use.Dispose() }
}
$Inbox = Join-Path $Root 'inbox'
$Outbox = Join-Path $Root 'outbox'
$Jobs = Join-Path $Root 'jobs'
$Utf8 = New-Object System.Text.UTF8Encoding $false
$Cfg = Get-Content -LiteralPath (Join-Path $Root 'bin\worker.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($d in $Inbox, $Outbox, $Jobs, "$Root\tools") { New-Item -ItemType Directory -Force -Path $d | Out-Null }

function Fail([string]$msg) { Write-Output "ERROR: $msg"; exit 2 }
function Ver([string]$exe) {
  if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { return "$exe=MISSING" }
  $v = (& cmd /c "$exe --version 2>&1" | Select-Object -First 1)
  return "$exe=$v"
}


function Find-ReviewTool {
  # Some npm shims report the bundled JS runtime instead of Claude Code.
  $cli=Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  $native=Get-ChildItem -Path "$HOME\.vscode\extensions\anthropic.claude-code-*\resources\native-binary\claude.exe" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
  foreach ($item in @($cli)+@($native)) {
    if (!$item) { continue }
    $path=if ($item.FullName) { $item.FullName } else { $item.Source }
    try {
      $version=(& $path --version 2>$null | Select-Object -First 1)
      if ($version -notmatch 'Claude Code') { continue }
      $help=(& $path --help 2>$null | Out-String)
      if ($help -match '--allowedTools' -and $help -match '--print') {
        return [pscustomobject]@{path=$path;version=$version}
      }
    } catch {}
  }
}

function Find-Aerender {
  if ($env:AERENDER_PATH -and (Test-Path -LiteralPath $env:AERENDER_PATH -PathType Leaf)) { return $env:AERENDER_PATH }
  $exe = Get-Command aerender.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($exe) { return $exe.Source }
  $roots = @("$env:ProgramFiles\Adobe")
  foreach ($v in Get-ChildItem 'HKLM:\SOFTWARE\Adobe\After Effects' -ErrorAction SilentlyContinue | Sort-Object PSChildName -Descending) {
    $dir = (Get-ItemProperty -LiteralPath $v.PSPath -ErrorAction SilentlyContinue).InstallPath
    if ($dir) { foreach ($tail in 'aerender.exe','Support Files\aerender.exe') {
      $p = Join-Path $dir $tail; if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    } }
  }
  foreach ($drive in [IO.DriveInfo]::GetDrives()) {
    if ($drive.DriveType -eq 'Fixed' -and $drive.IsReady) { $roots += "$($drive.Name)APPs", "$($drive.Name)Program Files\Adobe" }
  }
  foreach ($base in $roots | Select-Object -Unique) {
    $item = Get-ChildItem -Path "$base\Adobe After Effects *\Support Files\aerender.exe" -File -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if ($item) { return $item.FullName }
  }
}

function Ae-Progress($text) {
  $path = Join-Path $Outbox "$JobId.progress.json"
  $msg = [pscustomobject]@{ message = "$text"; time = [datetime]::UtcNow.ToString('o') }
  [IO.File]::WriteAllText($path, ($msg | ConvertTo-Json -Compress), $Utf8)
}

function Invoke-AeRender {
  $ErrorActionPreference = 'Stop'
  $ae = Find-Aerender
  if (!$ae) { throw 'aerender.exe missing. Set AERENDER_PATH on this worker.' }
  $spec = [IO.File]::ReadAllText((Join-Path $Inbox "$JobId.ae.json"),$Utf8) | ConvertFrom-Json
  if ($spec.ext -notin 'mov','mp4','avi' -or $spec.project -notmatch '^[^\\/:*?"<>|]+\.aep$' -or
      !$spec.comp -or $spec.comp -match '["\r\n]|\\$' -or $spec.template -match '["\r\n]|\\$') { throw 'Invalid AE render specification' }
  $dest = Join-Path $Jobs $JobId
  if (Test-Path -LiteralPath $dest) { throw 'Attempt folder exists; refusing to overwrite it' }
  Ae-Progress 'Extracting AE project'
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $Inbox "$JobId.zip"),$dest)
  Check-AeRequirements $spec $ae $dest
  $project = Join-Path $dest $spec.project
  if (!(Test-Path -LiteralPath $project -PathType Leaf)) { throw 'AE project missing in package' }
  $out = Join-Path $Outbox "$JobId.$($spec.ext)"
  $log = Join-Path $Outbox "$JobId.log.txt"
  $err = Join-Path $Outbox "$JobId.stderr.txt"
  if (Test-Path -LiteralPath $out) { throw 'Attempt output already exists' }
  $argsLine = '-project "' + $project + '"'
  if ($spec.comp -match '^#([1-9]\d*)$') { $argsLine += ' -rqindex ' + $Matches[1] }
  else { $argsLine += ' -comp "' + $spec.comp + '"' }
  if ($spec.template) { $argsLine += ' -OMtemplate "' + $spec.template + '"' }
  $argsLine += ' -output "' + $out + '" -v ERRORS_AND_PROGRESS -close DO_NOT_SAVE_CHANGES'
  Ae-Progress 'Starting aerender'
  Check-Control
  [IO.File]::WriteAllText("$ticket.launching",'1')
  $proc = Start-Process -FilePath $ae -ArgumentList $argsLine -WorkingDirectory $dest -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $err
  $timer = [Diagnostics.Stopwatch]::StartNew()
  $last = ''; $changed = 0
  try {
    Save-Child $proc
    while (!$proc.WaitForExit(5000)) {
      Check-Control
      if ($spec.backupMp4 -and (Free-MB $Root) -lt 2048) { throw 'AE backup stopped: low disk space' }
      $sig = (@(Get-Item -LiteralPath $out,$log,$err -ErrorAction SilentlyContinue | ForEach-Object { $_.Length }) -join '/')
      if ($sig -ne $last) { $last = $sig; $changed = $timer.Elapsed.TotalSeconds }
      if ($timer.Elapsed.TotalSeconds -ge $spec.limit) { throw 'AE render timeout' }
      if (($timer.Elapsed.TotalSeconds - $changed) -ge $spec.stall) { throw 'AE stalled: log and output stopped growing' }
      $tail = Get-Content -LiteralPath $log -Tail 1 -ErrorAction SilentlyContinue
      if (!$tail) { $tail = 'Rendering' }
      if ($spec.frames -gt 0 -and $tail -match '\((\d+)\)') {
        $frame=[int]$Matches[1]
        if ($frame -gt 0 -and $frame -le $spec.frames) {
          $remaining=[int]($timer.Elapsed.TotalSeconds*($spec.frames-$frame)/$frame)
          $tail="AE $frame/$($spec.frames) ($([int](100*$frame/$spec.frames))%) ETA $remaining s"
        }
      }
      Ae-Progress ("$tail".Substring(0,[Math]::Min(140,"$tail".Length)))
    }
    $proc.WaitForExit()
    $code = $proc.ExitCode
    if (Select-String -LiteralPath $log,$err -Encoding Default -Pattern '输出模块失败|output module failed|rendering error while writing to file|-1610153423' -Quiet) {
      throw 'AE_OUTPUT_FAILED'
    }
    if ($code -ne 0 -or !(Test-Path -LiteralPath $out -PathType Leaf)) {
      $detail = (Get-Content -LiteralPath $err,$log -Tail 3 -ErrorAction SilentlyContinue) -join ' '
      throw "aerender exit $code, output missing or failed. $detail"
    }
  }
  finally {
    Stop-Owned $proc
  }
  if (Select-String -LiteralPath $log,$err -Encoding Default -Pattern 'missing footage|missing effects?|missing fonts?|missing plug-ins?|丢失素材|缺少字体|缺少效果' -Quiet) { throw 'AE reports missing dependencies' }
  $stream = [IO.File]::OpenRead($out)
  try {
    $header = New-Object byte[] 12
    if ($stream.Read($header,0,12) -lt 12) { throw 'Empty or truncated AE output' }
    $magic = [Text.Encoding]::ASCII.GetString($header)
    if ($spec.ext -eq 'avi') {
      if ($magic.Substring(0,4) -ne 'RIFF' -or $magic.Substring(8,4) -ne 'AVI ' -or [BitConverter]::ToUInt32($header,4) + 8 -gt $stream.Length -or $stream.Length -lt 256) { throw 'Missing or incomplete AVI data' }
    } else {
      # Check the top-level MP4/MOV boxes before marking a render complete.
      $movie=$false; $media=$false; $stream.Position=0
      $bytes=New-Object byte[] 8
      while ($stream.Position -lt $stream.Length) {
        $start=$stream.Position
        if ($stream.Read($bytes,0,8) -ne 8) { throw 'Truncated movie header' }
        $kind=[Text.Encoding]::ASCII.GetString($bytes,4,4)
        [Array]::Reverse($bytes,0,4)
        $size=[long][BitConverter]::ToUInt32($bytes,0)
        if ($size -eq 1) {
          if ($stream.Read($bytes,0,8) -ne 8) { throw 'Truncated movie header' }
          [Array]::Reverse($bytes); $size=[BitConverter]::ToInt64($bytes,0)
        } elseif ($size -eq 0) { $size=$stream.Length-$start }
        if ($size -lt ($stream.Position-$start) -or $size -gt ($stream.Length-$start)) { throw 'Incomplete movie data' }
        if ($kind -eq 'moov' -and $size -gt 16) { $movie=$true }
        if ($kind -eq 'mdat' -and $size -gt 16) { $media=$true }
        $stream.Position=$start+$size
      }
      if (!$movie -or !$media) { throw 'Movie metadata or media missing' }
    }
    $stream.Position = 0
    $digest = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($stream))
    return @{ bytes=$stream.Length; sha256=$digest; exitCode=0 }
  } finally { $stream.Dispose() }
}


# A receipt and an exclusive handle live on the machine doing the work.
function Reply($obj) {
  $data = $Utf8.GetBytes(($obj | ConvertTo-Json -Compress -Depth 6))
  Write-Output ('FLEET2 ' + [Convert]::ToBase64String($data))
}
function Free-MB($path) {
  try { [int][Math]::Floor([IO.DriveInfo]::new([IO.Path]::GetPathRoot($path)).AvailableFreeSpace/1MB) } catch { -1 }
}
. (Join-Path $PSScriptRoot 'adapter-rules.ps1')
. (Join-Path $PSScriptRoot 'worker-catalog.ps1')
. (Join-Path $PSScriptRoot 'worker-apps.ps1')
function Health {
  $ae=Find-Aerender
  $info=@{version=2; release=$release; host=$env:COMPUTERNAME; disk=(Free-MB $Root); temp=(Free-MB $env:TEMP); ae=$ae; codex=[bool](Get-Command $Cfg.codexCommand -ErrorAction SilentlyContinue)}
  try {
    $os=Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 3 -ErrorAction Stop
    $info.memory=[math]::Round(100*(1-$os.FreePhysicalMemory/$os.TotalVisibleMemorySize))
    $cpu=(Get-CimInstance Win32_Processor -OperationTimeoutSec 3 -ErrorAction Stop|Measure-Object LoadPercentage -Average).Average
    if ($null -ne $cpu) { $info.cpu=[int]$cpu }
  } catch {}
  try {
    $gpu=Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -OperationTimeoutSec 3 -ErrorAction Stop
    if ($gpu) { $info.gpu=[math]::Min(100.0,[double]($gpu|Measure-Object UtilizationPercentage -Maximum).Maximum) }
    $vram=Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -OperationTimeoutSec 3 -ErrorAction Stop
    if ($vram) { $info.vram=[math]::Round(($vram|Measure-Object DedicatedUsage -Sum).Sum/1MB) }
  } catch {}
  if ($ae) { $info.aeVersion=(Get-Item -LiteralPath $ae).VersionInfo.FileVersion }
  try { Add-AppHealth $info } catch { $info.appError=$_.Exception.Message }
  Reply $info
}
function Check-AeRequirements($spec,$ae,$dest) {
  if ($spec.aeVersion -and !(Get-Item -LiteralPath $ae).VersionInfo.FileVersion.StartsWith("$($spec.aeVersion)")) { throw "AE version required: $($spec.aeVersion)" }
  if ($spec.fonts) {
    Add-Type -AssemblyName System.Drawing
    $fonts=[Drawing.Text.InstalledFontCollection]::new()
    try { $names=@($fonts.Families | ForEach-Object { $_.Name }) } finally { $fonts.Dispose() }
    foreach ($font in $spec.fonts) { if ($names -notcontains $font) { throw "Missing font: $font" } }
  }
  if ($spec.plugins) {
    $dirs=@((Join-Path (Split-Path $ae) 'Plug-ins'),"$env:CommonProgramFiles\Adobe\Plug-Ins\7.0\MediaCore")
    $plugs=@(foreach ($d in $dirs) { if (Test-Path -LiteralPath $d) { Get-ChildItem -LiteralPath $d -File -Recurse -Filter '*.aex' -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName } } })
    foreach ($plugin in $spec.plugins) { if ($plugs -notcontains ($plugin -replace '\.aex$','')) { throw "Missing plug-in: $plugin" } }
  }
  foreach ($name in $spec.media) {
    $file=[IO.Path]::GetFullPath((Join-Path $dest $name))
    if (!$file.StartsWith($dest+'\',[StringComparison]::OrdinalIgnoreCase) -or ![IO.File]::Exists($file) -or !(Get-Item -LiteralPath $file).Length) { throw "Missing footage: $name" }
  }
}
function Inspect-Attempt {
  if ([IO.File]::Exists("$ticket.end") -and !(App-Pending)) { return 'finished' }
  try { $handle=[IO.File]::Open("$ticket.lock",'OpenOrCreate','ReadWrite','None') }
  catch { return 'running' }
  try {
    if (App-Pending) { return 'reattach' }
    if ([IO.File]::Exists("$ticket.end") -or [IO.File]::Exists("$ticket.status.json")) { return 'finished' }
    if (![IO.File]::Exists("$ticket.begin")) {
      # Prevent a delayed network request from starting this attempt after reassignment.
      [IO.File]::WriteAllText("$ticket.fence",'closed')
      return 'absent'
    }
    if ([IO.File]::Exists("$ticket.pid")) {
      $pinfo=[IO.File]::ReadAllText("$ticket.pid") | ConvertFrom-Json
      $child=Get-Process -Id $pinfo.id -ErrorAction SilentlyContinue
      if ($child -and $child.StartTime.ToUniversalTime().Ticks -eq $pinfo.start) { return 'running' }
      return 'interrupted'
    }
    if ([IO.File]::Exists("$ticket.launching")) { return 'uncertain' }
    return 'interrupted'
  } finally { $handle.Dispose() }
}
function Save-Child($proc) {
  $null=$proc.Handle
  if (!$proc.HasExited) {
    try {
      $identity=@{id=$proc.Id; start=$proc.StartTime.ToUniversalTime().Ticks}
      [IO.File]::WriteAllText("$ticket.pid",($identity | ConvertTo-Json))
    } catch { if (!$proc.HasExited) { throw } }
  }
}
function Check-Control {
  if ([IO.File]::Exists("$Inbox\$JobId.stop")) { throw 'FLEET_STOP' }
}
function Stop-Owned($proc) {
  if (!$proc.HasExited) {
    & "$env:SystemRoot\System32\taskkill.exe" /PID $proc.Id /T /F | Out-Null
    if (!$proc.WaitForExit(10000)) { [IO.File]::WriteAllText("$ticket.unsafe",'unconfirmed'); throw 'Unable to confirm process exit' }
  }
  $proc.Dispose()
}
function Used-Tokens($path) {
  [long]$sum=0
  if ([IO.File]::Exists($path)) {
    $reader=$null
    try {
      $reader=[IO.StreamReader]::new([IO.File]::Open($path,'Open','Read','ReadWrite,Delete'),[Text.Encoding]::UTF8)
      while ($null -ne ($line=$reader.ReadLine())) {
        if ($line -notmatch '"usage"') { continue }
        try { $u=($line|ConvertFrom-Json).usage; $sum+=[long]$u.input_tokens+[long]$u.output_tokens } catch {}
      }
    } catch [IO.IOException] { return 0 }
    finally { if ($reader) { $reader.Dispose() } }
  }
  return $sum
}
function Run-Owned($line,$dir,$eventsPath) {
  Check-Control
  [IO.File]::WriteAllText("$ticket.launching",'1')
  $proc=Start-Process -FilePath $env:ComSpec -ArgumentList ('/d /s /c "'+$line+'"') -WorkingDirectory $dir -PassThru -WindowStyle Hidden
  try {
    Save-Child $proc
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while (!$proc.WaitForExit(5000)) {
      Check-Control
      if ($watch.Elapsed.TotalSeconds -ge $LimitSec) { throw 'Task timeout' }
      if ($Budget -gt 0 -and $eventsPath -and (Used-Tokens $eventsPath) -ge $Budget) { throw 'TOKEN_BUDGET' }
    }
    return $proc.ExitCode
  } finally { Stop-Owned $proc }
}
if ($Mode -eq 'health') { Health; exit 0 }
if ($Mode -notin 'check','clean' -and $JobId -notmatch '^[a-zA-Z0-9_-]{1,120}$') { Fail 'Invalid job ID' }
$ticket="$Outbox\$JobId"
if ($Mode -eq 'inspect') {
  $state=Inspect-Attempt
  if ([IO.File]::Exists("$ticket.unsafe")) { $state='uncertain' }
  Reply @{state=$state; host=$env:COMPUTERNAME}
  exit 0
}
$lease=$null
if ($Mode -in 'ae','codex','review','app','collect') {
  try { $lease=[IO.File]::Open("$ticket.lock",'OpenOrCreate','ReadWrite','None') } catch { Fail 'Attempt already active' }
  if ($Mode -eq 'collect') {
    if (!(App-Pending)) { $lease.Dispose(); Fail 'No pending prompt' }
  } elseif ([IO.File]::Exists("$ticket.fence") -or [IO.File]::Exists("$ticket.begin")) { $lease.Dispose(); Fail 'Attempt already submitted' }
  [IO.File]::WriteAllText("$ticket.begin",[datetime]::UtcNow.ToString('o'))
}
try {
switch ($Mode) {
  { $_ -in 'app','collect' } { Run-App; exit 0 }
  'ae' {
    try { $status = Invoke-AeRender }
    catch { $status = @{exitCode=1; error=$_.Exception.Message} }
    $status.jobId = $JobId
    [IO.File]::WriteAllText((Join-Path $Outbox "$JobId.status.json"), ($status | ConvertTo-Json), $Utf8)
    exit $status.exitCode
  }
  'check' {
    Write-Output "host=$env:COMPUTERNAME user=$env:USERNAME root=$Root"
    if ($release) { Write-Output "release=$release" }
    Write-Output (Ver 'git')
    $ae = Find-Aerender; if (!$ae) { $ae='MISSING' }; Write-Output "aerender=$ae"
    Write-Output (Ver $Cfg.codexCommand)
    if ($Cfg.claudeCommand -eq 'claude') {
      $tool=Find-ReviewTool
      if ($tool) { Write-Output "claude=$($tool.version)" } else { Write-Output 'claude=MISSING' }
    } else { Write-Output (Ver $Cfg.claudeCommand) }
    exit 0
  }

  'codex' {
    if ($Root -match '\s') { Fail "root path must not contain spaces: $Root" }
    $zip = Join-Path $Inbox "$RunId.zip"
    if ([IO.File]::Exists("$Inbox\$JobId.zip")) { $zip="$Inbox\$JobId.zip" }
    $prompt = Join-Path $Inbox "$JobId.prompt.txt"
    if (-not (Test-Path $zip)) { Fail "missing $zip" }
    if (-not (Test-Path $prompt)) { Fail "missing $prompt" }
    $job = Join-Path $Jobs $JobId
    if (Test-Path -LiteralPath $job) { Fail 'Job directory already exists' }
    New-Item -ItemType Directory -Force -Path $job | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    [IO.Compression.ZipFile]::ExtractToDirectory($zip,$job)
    if (!$?) { Fail 'snapshot extraction failed' }

    Set-Location $job
    git init -q
    if ($LASTEXITCODE) { Fail "git init failed" }
    git config core.autocrlf false
    git config core.safecrlf false
    git add -A
    if ($LASTEXITCODE) { Fail "git add snapshot failed" }
    git -c user.name=fleet -c user.email=fleet@local commit -q --allow-empty -m baseline
    if ($LASTEXITCODE) { Fail "git snapshot commit failed" }
    $base = (git rev-parse HEAD).Trim()

    $last = Join-Path $Outbox "$JobId.result.md"
    $log = Join-Path $Outbox "$JobId.log.txt"
    $patch = Join-Path $Outbox "$JobId.patch"
    $filesZip = Join-Path $Outbox "$JobId.files.zip"
    $events = Join-Path $Outbox "$JobId.events.jsonl"
    foreach ($f in $last, $log, $patch, $filesZip, $events) { if (Test-Path $f) { Remove-Item -Force $f } }

    $codexArgs = ($Cfg.codexExecArgs -join ' ')
    # cmd redirection keeps the prompt bytes (UTF-8) untouched.
    # --json: every step (message, command, file edit) goes to <job>.events.jsonl as it happens; the master pulls it live
    if ($Budget -gt 0 -or $Cfg.codexEvents) {
      $line="$($Cfg.codexCommand) $codexArgs --json --output-last-message $last - < $prompt > $events 2> $log"
    } else { $line="$($Cfg.codexCommand) $codexArgs --output-last-message $last - < $prompt > $log 2>&1" }
    $codexExit = Run-Owned $line $job $events
    if ($null -eq $codexExit) { $codexExit = 1 }

    Set-Location $job
    git add -A
    if ($LASTEXITCODE) { Fail "git add failed" }
    git diff --cached --binary $base --output=$patch
    if ($LASTEXITCODE) { Fail "git diff failed" }
    # file names via a UTF-8 file so Chinese names survive
    $namesFile = Join-Path $Jobs "$JobId.names.txt"
    git -c core.quotepath=false diff --cached --name-only -z $base --output=$namesFile
    if ($LASTEXITCODE) { Fail 'git file list failed' }
    $files = @()
    if (Test-Path $namesFile) { $files = @([IO.File]::ReadAllText($namesFile, $Utf8).Split([char]0) | Where-Object { $_ }); Remove-Item -Force $namesFile }
    $missingResult = !(Test-Path -LiteralPath $last -PathType Leaf) -or !(Get-Item -LiteralPath $last).Length
    if ($missingResult -and !$codexExit) { $codexExit = 1 }
    if (-not (Test-Path $last)) { [IO.File]::WriteAllText($last, '(codex wrote no final message)', $Utf8) }

    # changed files as they are now (images included), so the reviewer can open them directly
    $ErrorActionPreference = 'Stop'
    $stage = Join-Path $Jobs "$JobId-files"
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
    $kept = 0
    foreach ($rel in $files) {
      $src = Join-Path $job $rel
      if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
      $dst = Join-Path $stage $rel
      New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent) | Out-Null
      Copy-Item -LiteralPath $src -Destination $dst -Force; $kept++
    }
    if ($kept -gt 0) {
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      [IO.Compression.ZipFile]::CreateFromDirectory($stage, $filesZip)
    }
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }

    $status = [pscustomobject]@{ jobId = $JobId; codexExit = $codexExit; packaged = $kept; filesChanged = $files.Count; files = $files; host = $env:COMPUTERNAME }
    [IO.File]::WriteAllText((Join-Path $Outbox "$JobId.status.json"), ($status | ConvertTo-Json -Depth 5), $Utf8)
    Write-Output "codexExit=$codexExit filesChanged=$($files.Count)"
    exit 0
  }

  'review' {
    $reviewExe=$Cfg.claudeCommand
    if ($reviewExe -eq 'claude') {
      $tool=Find-ReviewTool
      if (!$tool) { Fail 'Claude Code not recognized; check installation' }
      $reviewExe='"'+$tool.path+'"'
    }
    if ($Root -match '\s') { Fail "root path must not contain spaces: $Root" }
    $job = Join-Path $Jobs $JobId
    if (Test-Path -LiteralPath $job) { Fail 'Job directory already exists' }
    New-Item -ItemType Directory -Force -Path $job | Out-Null
    Copy-Item (Join-Path $Inbox "$JobId.task.txt") (Join-Path $job 'task.txt')
    Copy-Item (Join-Path $Inbox "$JobId.patch") (Join-Path $job 'changes.patch')
    Copy-Item (Join-Path $Inbox "$JobId.result.md") (Join-Path $job 'result.md')
    # per-task review request from the master; old masters only have the default prompt
    $taskPrompt = Join-Path $Inbox "$JobId.prompt.txt"
    if (Test-Path $taskPrompt) { Copy-Item $taskPrompt (Join-Path $job 'review-prompt.txt') }
    else { Copy-Item (Join-Path $PSScriptRoot 'review-prompt.md') (Join-Path $job 'review-prompt.txt') }
    $zipIn = Join-Path $Inbox "$JobId.files.zip"
    if (Test-Path $zipIn) {
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      [IO.Compression.ZipFile]::ExtractToDirectory($zipIn, (Join-Path $job 'files'))
    }
    $out = Join-Path $Outbox "$JobId.review.md"
    $err = Join-Path $Outbox "$JobId.review-err.txt"
    Set-Location $job
    $claudeArgs = ($Cfg.claudeArgs -join ' ')
    $code = Run-Owned "$reviewExe $claudeArgs < review-prompt.txt > $out 2> $err" $job ''
    [IO.File]::WriteAllText("$ticket.review-exit",[string]$code)
    Write-Output "claudeExit=$code"
    exit $code
  }

  'clean' {
    if ($RunId -notmatch '^\d{8}-\d{6}(-\d{3})?$') { Fail 'bad RunId' }
    Get-ChildItem $Jobs -Directory | Where-Object { $_.Name -like "$RunId-*" -or $_.Name -like "rev-$RunId-*" } | Remove-Item -Recurse -Force
    Get-ChildItem $Inbox, $Outbox -File | Where-Object { $_.Name -eq "$RunId.zip" -or $_.Name -like "$RunId-*" -or $_.Name -like "rev-$RunId-*" } | Remove-Item -Force
    Write-Output 'cleaned'
    exit 0
  }
}

} catch {
  $msg=$_.Exception.Message
  if ($lease) { [IO.File]::WriteAllText("$ticket.failure",$msg,$Utf8) }
  Write-Output "ERROR: $msg"
  exit 2
} finally {
  if ($lease) {
    if ($Mode -eq 'codex') { [IO.File]::WriteAllText("$ticket.tokens",[string](Used-Tokens "$ticket.events.jsonl")) }
    [IO.File]::WriteAllText("$ticket.end",[datetime]::UtcNow.ToString('o'))
    $lease.Dispose()
  }
}
