<#
  codex-fleet : master controller (Windows PowerShell 5.1+)

  Commands:
    init                      create master folders + SSH key, write master.pub here and into the worker folder
    deploy [-Worker name]     push worker-run.ps1 / templates / worker config to every worker + reviewer
    check  [-Worker name]     verify SSH + codex/git/claude on every enabled node (or one)
    probe                     quick network test of every PC (TCP 22 + SSH banner), no login
    nodes                     list the IPs the PCs reported to <NAS>\_nodes (used automatically)
    run    -Tasks tasks.json  start a run in the background, prints RunId
                              dynamic dispatch: tasks without "worker" go to whichever PC is free next;
                              a PC that drops out hands its task back to the queue; reviews run in parallel
                              with the next tasks. Per PC parallel jobs: worker "slots" or config "slotsPerWorker"
    recover                   resume unfinished protocol 2 runs, verify original attempts first
    control -RunId id -Tasks taskId -Action pause|resume|cancel|move|top|down|retry|failed [-Worker name]
    health                    refresh resource metrics without invoking any model
    daily                     write daily reports under masterRoot
    wait -RunId id            wait for completion using file events, report every task
    status [-RunId id]        show progress of a run (default: latest)
    clean  -RunId id          delete a run's temp files on all nodes

  Internal: _run, _worker
#>
param(
  [Parameter(Position = 0)][string]$Command = 'help',
  [string]$Tasks,
  [string]$RunId,
  [string]$Worker,
  [string]$Config,
  [string]$Action,
  [int]$Slot = 1
)

$ErrorActionPreference = 'Stop'
$KitDir = $PSScriptRoot
if (-not $Config) { $Config = Join-Path $KitDir 'fleet.config.json' }
$Utf8 = New-Object System.Text.UTF8Encoding $false

# ---------------------------------------------------------------- helpers
# PS 5.1: ConvertFrom-Json emits arrays as one object; re-emit so callers get the elements
function Read-Json([string]$path) { $o = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $path -Raw -Encoding UTF8); $o }
function Write-Json($obj, [string]$path) { [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $obj -Depth 10), $Utf8) }
function Write-Utf8([string]$path, [string]$text) { [IO.File]::WriteAllText($path, $text, $Utf8) }
function Q([string]$s) { '"' + $s + '"' }
function Now { (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') }
function Expand-Home([string]$p) {
  if ($p -like '~*') { return (Join-Path $HOME $p.Substring(2)) }
  return $p
}

# $onTick: called every 15 s while the process runs (used to pull live progress)
function Invoke-Exe([string]$exe, [string]$argLine, [int]$timeoutSec = 0, [scriptblock]$onTick = $null) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $psi.Arguments = $argLine
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardInput = $true   # children must not inherit the job's stdin pipe (git/ssh hang on it)
  $psi.CreateNoWindow = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $p.StandardInput.Close()
  $o = $p.StandardOutput.ReadToEndAsync()
  $e = $p.StandardError.ReadToEndAsync()
  $timedOut = $false
  if ($onTick) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $p.WaitForExit(15000)) {
      if ($timeoutSec -gt 0 -and $sw.Elapsed.TotalSeconds -ge $timeoutSec) { $timedOut = $true; try { $p.Kill() } catch {}; break }
      try { & $onTick } catch {}
    }
  }
  elseif ($timeoutSec -gt 0) {
    if (-not $p.WaitForExit($timeoutSec * 1000)) { $timedOut = $true; try { $p.Kill() } catch {} }
  }
  # A resident app may still hold a pipe after its worker exits. Reconcile via the job receipt.
  if (!$p.WaitForExit(5000) -or !$o.Wait(3000) -or !$e.Wait(3000)) {
    return [pscustomobject]@{ ExitCode = -1; Out = ''; Err = '等待进程或管道关闭超时'; TimedOut = $true }
  }
  [pscustomobject]@{ ExitCode = $p.ExitCode; Out = $o.Result; Err = $e.Result; TimedOut = $timedOut }
}

# Honor Git ownership checks for the configured repository.
function Git([string]$argLine) {
  if (-not $Cfg.projectRepo) { throw 'projectRepo is empty: choose the project folder in fleet.config.json (use the \\ip\share path, not a drive letter)' }
  $r = Invoke-Exe 'git' ("-C " + (Q $Cfg.projectRepo) + " " + $argLine)
  return $r
}

# ---------------------------------------------------------------- config / nodes
function Load-Config {
  if (-not (Test-Path -LiteralPath $Config)) { throw "Config not found: $Config" }
  $script:Cfg = Read-Json $Config
  $script:MasterRoot = $Cfg.masterRoot
  $script:KeyPath = Expand-Home $Cfg.sshKey
  # a mapped network drive letter differs per PC: turn Z:\... into \\ip\share\...
  if ($Cfg.projectRepo -match '^([A-Za-z]):[\\/](.*)$') {
    $drv = Get-PSDrive -Name $Matches[1] -ErrorAction SilentlyContinue
    if ($drv -and $drv.DisplayRoot -like '\\*') { $Cfg.projectRepo = $drv.DisplayRoot.TrimEnd('\') + '\' + ($Matches[2] -replace '/', '\') }
  }
  foreach ($k in 'taskTimeoutMinutes', 'reviewTimeoutMinutes') {
    if (-not $Cfg.$k) { $Cfg | Add-Member -NotePropertyName $k -NotePropertyValue 60 -Force }
  }
  Apply-Registry
}

# ---------------------------------------------------------------- IP registry
# Each worker reports its current IP to <NAS>\_nodes\<COMPUTER>.json (heartbeat.ps1).
# The master uses the reported IP, so router-assigned addresses may change freely.
function Registry-Dir {
  if ($Cfg.PSObject.Properties['registryDir'] -and $Cfg.registryDir) { return $Cfg.registryDir }
  return Join-Path (Split-Path $KitDir -Parent) '_nodes'
}
function Read-Registry {
  $d = Registry-Dir
  if (-not (Test-Path -LiteralPath $d)) { return @() }
  @(Get-ChildItem -LiteralPath $d -Filter '*.json' | ForEach-Object { try { Read-Json $_.FullName } catch {} } | Where-Object { $_.computer -and $_.ip })
}
# which registry entry belongs to this node: computer field, computer name inside the note, or same ip+user
function Match-Registry($node, $entries) {
  if (-not $node -or (Is-Local $node)) { return $null }
  foreach ($e in $entries) { if ($node.PSObject.Properties['computer'] -and $node.computer -and $node.computer -eq $e.computer) { return $e } }
  foreach ($e in $entries) { if ($node.note -and ("$($node.note)" -match ('(^|[^A-Za-z0-9-])' + [regex]::Escape($e.computer) + '($|[^A-Za-z0-9-])'))) { return $e } }
  foreach ($e in $entries) { if ($node.host -eq $e.ip -and $node.user -eq $e.user) { return $e } }
  return $null
}
function Apply-Registry {
  $entries = Read-Registry
  if (-not $entries) { return }
  $nodes = @($Cfg.workers); if ($Cfg.reviewer) { $nodes += $Cfg.reviewer }
  foreach ($n in $nodes) {
    $e = Match-Registry $n $entries
    if (-not $e) { continue }
    $age = try { ((Get-Date) - [datetime]$e.time).TotalDays } catch { 999 }
    if ($age -gt 14) { continue }
    $n | Add-Member -NotePropertyName computer -NotePropertyValue $e.computer -Force
    if ($n.host -ne 'local' -and $n.host -ne $e.ip) { $n | Add-Member -NotePropertyName configHost -NotePropertyValue $n.host -Force; $n.host = $e.ip }
  }
  Apply-Tunnels $nodes
}

# ---------------------------------------------------------------- reverse tunnels
# A worker in a network the master cannot reach (e.g. behind a second WiFi router) connects OUT
# to the master's sshd and opens 127.0.0.1:<port> here (tunnel.ps1). It reports the port in
# <registry>\tunnel\<COMPUTER>.json. If that port answers, the master uses it instead of the IP.
function Tunnel-Dir { Join-Path (Registry-Dir) 'tunnel' }
function Test-LocalPort([int]$port) {
  $c = New-Object Net.Sockets.TcpClient
  try { $ar = $c.BeginConnect('127.0.0.1', $port, $null, $null); return ($ar.AsyncWaitHandle.WaitOne(700) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}
function Apply-Tunnels($nodes) {
  $d = Tunnel-Dir
  if (-not (Test-Path -LiteralPath $d)) { return }
  Write-MasterInfo
  foreach ($n in $nodes) {
    if (-not ($n.PSObject.Properties['computer'] -and $n.computer)) { continue }
    $f = Join-Path $d "$($n.computer).json"
    if (-not (Test-Path -LiteralPath $f)) { continue }
    try { $tj = Read-Json $f } catch { continue }
    if ($tj.port -and (Test-LocalPort ([int]$tj.port))) {
      $n | Add-Member -NotePropertyName viaTunnel -NotePropertyValue "$($n.host)" -Force
      $n.host = '127.0.0.1'
      $n | Add-Member -NotePropertyName port -NotePropertyValue ([int]$tj.port) -Force
    }
  }
}
function Master-IPs {
  $ips = @()
  foreach ($ipc in Get-NetIPConfiguration -ErrorAction SilentlyContinue) {
    if ($ipc.IPv4DefaultGateway -and $ipc.NetAdapter.Status -eq 'Up') { foreach ($a in @($ipc.IPv4Address)) { if ($a.IPAddress -notmatch '^(127|169\.254|198\.1[89])\.') { $ips += $a.IPAddress } } }
  }
  @($ips | Where-Object { $_ -like '192.168.*' }) + @($ips | Where-Object { $_ -notlike '192.168.*' })
}
# workers read the master's current address from <registry>\tunnel\_master.json
function Write-MasterInfo {
  if (($Cfg.master.user -and $Cfg.master.user -ne $env:USERNAME) -or ($Cfg.master.computer -and $Cfg.master.computer -ne $env:COMPUTERNAME)) { return }
  try {
    $f = Join-Path (Tunnel-Dir) '_master.json'
    $ips = @(Master-IPs); if (-not $ips) { return }
    if (Test-Path -LiteralPath $f) { $old = Read-Json $f; if ($old.ip -eq $ips[0] -and $old.user -eq $env:USERNAME) { return } }
    Write-Json ([pscustomobject]@{ computer = $env:COMPUTERNAME; user = $env:USERNAME; ip = $ips[0]; ips = $ips; time = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }) $f
  } catch {}
}
function Cmd-Nodes {
  $entries = Read-Registry
  Write-Host "Registry: $(Registry-Dir)"
  $nodes = @($Cfg.workers); if ($Cfg.reviewer) { $nodes += $Cfg.reviewer }
  foreach ($e in $entries) {
    $who = @($nodes | Where-Object { $_.PSObject.Properties['computer'] -and $_.computer -eq $e.computer } | ForEach-Object { $_.name })
    Write-Host ("NODE {0} {1} {2} {3} {4}" -f $e.computer, $e.user, $e.ip, $e.time, $(if ($who) { $who -join ',' } else { '-' }))
  }
  foreach ($n in $nodes) { if ($n.PSObject.Properties['viaTunnel']) { Write-Host ("TUNNEL {0} 127.0.0.1:{1} (instead of {2})" -f $n.name, $n.port, $n.viaTunnel) } }
}

function Is-Local($node) { $node.host -eq 'local' }
function Node-Root($node) { if ($node.root) { $node.root } else { $Cfg.remoteRoot } }
function Node-Target($node) { "$($node.user)@$($node.host)" }
function Node-Port($node) { if ($node.port) { $node.port } else { 22 } }
function Ssh-Opts($node) { "-i " + (Q $KeyPath) + $(if ($node) { " -o HostKeyAlias=codex-fleet-" + $(if ($node.PSObject.Properties['computer'] -and $node.computer) { $node.computer } else { $node.name }) } else { '' }) + " -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 -o ServerAliveInterval=30 -o ServerAliveCountMax=6" + $(if ($Cfg.PSObject.Properties['sshExtraOptions'] -and $Cfg.sshExtraOptions) { ' ' + ((@($Cfg.sshExtraOptions) | ForEach-Object { '-o ' + $_ }) -join ' ') } else { '' }) }

function Get-Node([string]$name) {
  if ($Cfg.reviewer -and $Cfg.reviewer.name -eq $name) { return $Cfg.reviewer }
  $n = $Cfg.workers | Where-Object { $_.name -eq $name }
  if (-not $n) { throw "Unknown node: $name" }
  return $n
}

# workers with "enabled": false are kept in the config but get no tasks and are skipped by deploy/check
function Is-Enabled($node) { -not ($node.PSObject.Properties['enabled'] -and $node.enabled -eq $false) }
function Active-Workers { @($Cfg.workers | Where-Object { Is-Enabled $_ }) }
function Review-Enabled { $Cfg.reviewer -and $Cfg.reviewer.host -and (Is-Enabled $Cfg.reviewer) }

# nodes to deploy/check: enabled workers + reviewer; -Worker limits it to one node
function All-Nodes {
  $list = @(Active-Workers)
  if (Review-Enabled) {
    $dup = $list | Where-Object { $_.host -eq $Cfg.reviewer.host -and $_.user -eq $Cfg.reviewer.user -and (Node-Root $_) -eq (Node-Root $Cfg.reviewer) }
    if (-not $dup) { $list += $Cfg.reviewer }
  }
  if ($Worker) {
    $list = @($Cfg.workers | Where-Object { $_.name -eq $Worker })
    if ($Cfg.reviewer -and $Cfg.reviewer.name -eq $Worker) { $list = @($Cfg.reviewer) }
    if (-not $list) { throw "Unknown node: $Worker" }
  }
  return $list
}

# copy a local file to <root>/<rel> on the node
function Send-File($node, [string]$local, [string]$rel, [int]$timeout=1200) {
  $root = Node-Root $node
  if (Is-Local $node) {
    Copy-Item -LiteralPath $local -Destination (Join-Path $root $rel) -Force
    return
  }
  $dest = (Node-Target $node) + ':' + $root + '/' + $rel
  $r = Invoke-Exe 'scp' ("-P " + (Node-Port $node) + " " + (Ssh-Opts $node) + " " + (Q $local) + " " + (Q $dest)) $timeout
  if ($r.ExitCode -ne 0) { throw "scp to $($node.name) failed ($rel): $($r.Err)" }
}

# copy <root>/<rel> from the node to a local path; returns $true on success
function Receive-File($node, [string]$rel, [string]$local, [int]$timeout=1200) {
  $root = Node-Root $node
  if (Is-Local $node) {
    $src = Join-Path $root $rel
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $local -Force; return $true }
    return $false
  }
  $src = (Node-Target $node) + ':' + $root + '/' + $rel
  $r = Invoke-Exe 'scp' ("-P " + (Node-Port $node) + " " + (Ssh-Opts $node) + " " + (Q $src) + " " + (Q $local)) $timeout
  return ($r.ExitCode -eq 0)
}

# quick reachability: TCP connect + SSH banner within ~3s (local nodes are always up)
function Test-NodeUp($node) {
  if (Is-Local $node) { return $true }
  $c = New-Object Net.Sockets.TcpClient
  try {
    $ar = $c.BeginConnect($node.host, [int](Node-Port $node), $null, $null)
    if (-not $ar.AsyncWaitHandle.WaitOne(3000) -or -not $c.Connected) { return $false }
    $s = $c.GetStream(); $s.ReadTimeout = 3000
    $buf = New-Object byte[] 64
    $len = $s.Read($buf, 0, 64)
    return ([Text.Encoding]::ASCII.GetString($buf, 0, $len) -like 'SSH-*')
  }
  catch { return $false }
  finally { try { $c.Close() } catch {} }
}

# review request for one task: task.review > config reviewDefault > templates/review-default.md
function Review-Prompt($t) {
  $tpl = Get-Content -LiteralPath (Join-Path $KitDir 'templates\review-prompt.md') -Raw -Encoding UTF8
  $req = "$($t.review)".Trim()
  if (-not $req -and $Cfg.PSObject.Properties['reviewDefault']) { $req = "$($Cfg.reviewDefault)".Trim() }
  if (-not $req) { $req = (Get-Content -LiteralPath (Join-Path $KitDir 'templates\review-default.md') -Raw -Encoding UTF8).Trim() }
  return $tpl.Replace('{{REVIEW_REQUEST}}', $req)
}

# run bin/worker-run.ps1 on the node
function Invoke-Node($node, [string]$scriptArgs, [int]$timeoutSec = 0, [scriptblock]$onTick = $null) {
  $root = Node-Root $node
  if (Is-Local $node) {
    $ps = Join-Path $root 'bin\worker-run.ps1'
    return Invoke-Exe 'powershell.exe' ("-NoProfile -ExecutionPolicy Bypass -File " + (Q $ps) + " " + $scriptArgs) $timeoutSec $onTick
  }
  $cmd = "powershell -NoProfile -ExecutionPolicy Bypass -File $root/bin/worker-run.ps1 $scriptArgs"
  return Invoke-Exe 'ssh' ("-p " + (Node-Port $node) + " " + (Ssh-Opts $node) + " " + (Node-Target $node) + " " + (Q $cmd)) $timeoutSec $onTick
}

# ---------------------------------------------------------------- runs
function Run-Dir([string]$id) { Join-Path $MasterRoot "runs\$id" }

function Latest-RunId {
  $d = Join-Path $MasterRoot 'runs'
  if (-not (Test-Path $d)) { return $null }
  $last = Get-ChildItem $d -Directory | Sort-Object Name | Select-Object -Last 1
  if ($last) { return $last.Name }
  return $null
}

function Set-TaskState([string]$tDir, [hashtable]$fields) {
  $f = Join-Path $tDir 'state.json'
  $s = @{}
  if (Test-Path $f) { (Read-Json $f).PSObject.Properties | ForEach-Object { $s[$_.Name] = $_.Value } }
  foreach ($k in $fields.Keys) { $s[$k] = $fields[$k] }
  $s['updated'] = Now
  # write-then-swap: several jobs and the panel read this file while it changes
  $tmp = "$f.$PID.tmp"
  Write-Json ([pscustomobject]$s) $tmp
  for ($i = 0; $i -lt 20; $i++) {
    try { if (Test-Path $f) { [IO.File]::Replace($tmp, $f, [NullString]::Value) } else { [IO.File]::Move($tmp, $f) }; return } catch { Start-Sleep -Milliseconds 100 }
  }
  throw "无法安全更新任务状态 $f"
}

function Get-TaskState([string]$tDir) {
  $f = Join-Path $tDir 'state.json'
  for ($i = 0; $i -lt 10; $i++) {
    if (-not (Test-Path $f)) { return $null }
    try { return (Read-Json $f) } catch { Start-Sleep -Milliseconds 100 }
  }
  return $null
}

# ---------------------------------------------------------------- dynamic dispatch
. (Join-Path $KitDir 'remote\adapter-rules.ps1')
. (Join-Path $KitDir 'fleet-adapt.ps1')
. (Join-Path $KitDir 'fleet-apps.ps1')
. (Join-Path $KitDir 'fleet-queue.ps1')
. (Join-Path $KitDir 'fleet-ops.ps1')
function Run-Tasks { @(Read-Json (Join-Path (Run-Dir $RunId) 'tasks.json')) }
function Task-Dir($t) { Join-Path (Run-Dir $RunId) "tasks\$($t.id)" }
function Try-Lock([string]$path, [string]$text) {
  try { $fs = [IO.File]::Open($path, 'CreateNew', 'Write', 'None') } catch { return $false }
  try { $b = $Utf8.GetBytes($text); $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }
  return $true
}
function Node-Slots($node) {
  $n = 1
  if ($node.PSObject.Properties['slots'] -and [int]$node.slots -gt 0) { $n = [int]$node.slots }
  elseif ($Cfg.PSObject.Properties['slotsPerWorker'] -and [int]$Cfg.slotsPerWorker -gt 0) { $n = [int]$Cfg.slotsPerWorker }
  [Math]::Min(4, $n)
}
# upload the snapshot once per PC, even with several slots
function Ensure-Snapshot($node) {
  $dir = Run-Dir $RunId
  $ok = Join-Path $dir "upload-$($node.name).ok"
  $lockPath = Join-Path $dir "upload-$($node.name).lock"
  for ($i=0; $i -lt 410; $i++) {
    if (Test-Path -LiteralPath $ok) { return $true }
    $lock=Open-Slot $lockPath
    if ($lock) {
      try {
        if (!(Test-Path -LiteralPath $ok)) {
          Send-File $node (Join-Path $dir 'snapshot.zip') "inbox/$RunId.zip"
          Write-Utf8 $ok (Now)
        }
        return $true
      } finally { $lock.Dispose() }
    }
    Start-Sleep -Seconds 3
  }
  return $false
}
function Review-Active { (Review-Enabled) -and -not (Test-Path (Join-Path (Run-Dir $RunId) 'review-offline.flag')) }
function Finish-Unreviewed([string]$tDir, [string]$why) {
  if (Review-Enabled) {
    Write-Utf8 (Join-Path $tDir 'review.md') ("VERDICT: SKIPPED`n`nReview skipped: " + $why)
    Set-TaskState $tDir @{ state = 'done'; verdict = 'SKIPPED'; error=$why; finished = (Now) }
  }
  else { Set-TaskState $tDir @{ state = 'done'; verdict = 'NOT_REVIEWED'; finished = (Now) } }
}

# ---------------------------------------------------------------- commands
function Cmd-Init {
  foreach ($exe in 'ssh', 'scp', 'ssh-keygen', 'git') {
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { throw "Missing tool on master: $exe" }
  }
  if ($MasterRoot -match '\s') { throw "masterRoot must not contain spaces: $MasterRoot" }
  New-Item -ItemType Directory -Force -Path (Join-Path $MasterRoot 'runs') | Out-Null
  if (-not (Test-Path -LiteralPath $KeyPath)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $KeyPath) | Out-Null
    $r = Invoke-Exe 'ssh-keygen' ("-t ed25519 -N `"`" -C codex-fleet-master -f " + (Q $KeyPath))
    if ($r.ExitCode -ne 0) { throw "ssh-keygen failed: $($r.Err)" }
    Write-Host "Created SSH key: $KeyPath"
  }
  else { Write-Host "SSH key exists: $KeyPath" }
  $pub = (Get-Content -LiteralPath "$KeyPath.pub" -Raw).Trim()
  Write-Utf8 (Join-Path $KitDir 'master.pub') $pub
  Write-Host "Public key written to: $(Join-Path $KitDir 'master.pub')"
  # also drop it into the sibling worker folder (the one containing worker-setup.ps1), if present
  $wk = Get-ChildItem -LiteralPath (Split-Path $KitDir -Parent) -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'worker-setup.ps1') } | Select-Object -First 1
  if ($wk) {
    Write-Utf8 (Join-Path $wk.FullName 'master.pub') $pub
    Write-Host "Public key also copied to worker folder: $($wk.FullName)"
  }
  else { Write-Host "Worker folder not found next to this folder: copy master.pub into it manually." }
  Write-Host "NEXT: copy the worker folder (with master.pub) to each worker PC and run worker-setup.ps1 as Administrator."
}

function Cmd-Deploy {
  New-Item -ItemType Directory -Force -Path $MasterRoot | Out-Null
  $tmp = Join-Path $MasterRoot 'worker.config.json'
  Write-Json ([pscustomobject]@{
      codexCommand  = $Cfg.codexCommand
      codexExecArgs = $Cfg.codexExecArgs
      claudeCommand = $Cfg.claudeCommand
      claudeArgs    = $Cfg.claudeArgs
      codexEvents   = -not ($Cfg.PSObject.Properties['codexEvents'] -and $Cfg.codexEvents -eq $false)
    }) $tmp
  $nodes = @(All-Nodes)
  $probe = Probe-States $nodes
  foreach ($n in $nodes) {
    if ($probe[$n.name] -eq 'down') { Write-Host ("[FAIL] {0,-10} offline: no answer on {1}:{2}" -f $n.name, $n.host, (Node-Port $n)); continue }
    try {
      if (Is-Local $n) {
        foreach ($d in 'bin', 'inbox', 'outbox', 'jobs') { New-Item -ItemType Directory -Force -Path (Join-Path (Node-Root $n) $d) | Out-Null }
      }
      Send-File $n (Join-Path $KitDir 'remote\adapter-rules.ps1') 'bin/adapter-rules.ps1'
      Send-File $n (Join-Path $KitDir 'remote\worker-catalog.ps1') 'bin/worker-catalog.ps1'
      Send-File $n (Join-Path $KitDir 'remote\worker-apps.ps1') 'bin/worker-apps.ps1'
      Send-File $n (Join-Path $KitDir 'remote\worker-run.ps1') 'bin/worker-run.ps1'
      Send-File $n (Join-Path $KitDir 'templates\review-prompt.md') 'bin/review-prompt.md'
      Send-File $n $tmp 'bin/worker.config.json'
      Write-Host ("[OK]   {0,-10} deployed" -f $n.name)
    }
    catch { Write-Host ("[FAIL] {0,-10} {1}" -f $n.name, $_.Exception.Message) }
  }
}

function Cmd-Check {
  $allOk = $true
  # all PCs at the same time: one slow PC no longer delays the others
  $nodes = @(All-Nodes)
  $probe = Probe-States $nodes
  foreach ($n in $nodes) { if ($probe[$n.name] -eq 'down') { $allOk = $false; Write-Host ("[FAIL] {0,-10} offline: no answer on {1}:{2}" -f $n.name, $n.host, (Node-Port $n)) } }
  $runs = foreach ($n in @($nodes | Where-Object { $probe[$_.name] -ne 'down' })) {
    $root = Node-Root $n
    if (Is-Local $n) { $exe = 'powershell.exe'; $al = "-NoProfile -ExecutionPolicy Bypass -File " + (Q (Join-Path $root 'bin\worker-run.ps1')) + " -Mode check" }
    else { $exe = 'ssh'; $al = "-p " + (Node-Port $n) + " " + (Ssh-Opts $n) + " " + (Node-Target $n) + " " + (Q "powershell -NoProfile -ExecutionPolicy Bypass -File $root/bin/worker-run.ps1 -Mode check") }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $al; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $p = [System.Diagnostics.Process]::Start($psi); $p.StandardInput.Close()
    [pscustomobject]@{ n = $n; p = $p; o = $p.StandardOutput.ReadToEndAsync(); e = $p.StandardError.ReadToEndAsync() }
  }
  $deadline = (Get-Date).AddSeconds(60)
  foreach ($x in @($runs)) {
    $left = [Math]::Max(0, [int]($deadline - (Get-Date)).TotalMilliseconds)
    if (-not $x.p.WaitForExit($left)) { try { $x.p.Kill() } catch {} }
    $x.p.WaitForExit()
    $n = $x.n; $r = [pscustomobject]@{ ExitCode = $x.p.ExitCode; Out = $x.o.Result; Err = $x.e.Result }
    if ($r.ExitCode -eq 0) { Write-Host ("[OK]   {0,-10} {1}" -f $n.name, ($r.Out.Trim() -replace "`r?`n", ' | ')) }
    else { $allOk = $false; Write-Host ("[FAIL] {0,-10} exit={1} {2} {3}" -f $n.name, $r.ExitCode, $r.Out.Trim(), $r.Err.Trim()) }
  }
  if (-not $allOk) { exit 1 }
}

function Cmd-Run {
  if (-not $Tasks) { throw "Usage: fleet.ps1 run -Tasks tasks.json" }
  $list = @(Read-Json (Resolve-Path -LiteralPath $Tasks).Path)
  $header=$list[0]
  if ($header.PSObject.Properties['items']) { $list=@($header.items) }
  $project="$($header.projectName)".Trim()
  $max=[int]$header.maxAttempts
  $budget=[long]$header.tokenBudget
  if ($max -lt 0 -or $max -gt 10 -or $budget -lt 0) { throw 'Invalid retry limit or token budget' }
  Test-Capacity $MasterRoot 0
  if ($list.Count -eq 0) { throw "No tasks in $Tasks" }
  if (@($list|Where-Object { $_.type -eq 'ae' }).Count) { $null=Media-Tool }
  $ids = @{}
  $workers = @(Active-Workers)
  if ($workers.Count -eq 0) { throw 'No enabled worker: enable at least one PC in the config / management panel' }
  foreach ($t in $list) {
    if ($t.id -notmatch '^[A-Za-z0-9_-]{1,40}$') { throw "Task id must be [A-Za-z0-9_-], max 40 chars: '$($t.id)'" }
    if ($ids.ContainsKey($t.id)) { throw "Duplicate task id: $($t.id)" }
    $ids[$t.id] = 1
    if ($t.type -eq 'ae') {
      if ([int]$t.frames -lt 0 -or [double]$t.seconds -lt 0 -or ($t.size -and $t.size -notmatch '^\d{2,5}x\d{2,5}$')) { throw "AE 规格错误 $($t.id)" }
      if ($t.project -notmatch '\.aep$' -or !(Test-Path -LiteralPath $t.project -PathType Leaf)) { throw "AE project missing: $($t.project)" }
      $t.project = (Resolve-Path -LiteralPath $t.project).Path
      if ($t.ext -notin 'mov','avi','mp4' -or !("$($t.comp)".Trim()) -or $t.comp -match '["\r\n]|\\$|^#0' -or $t.template -match '["\r\n]|\\$') { throw "Invalid AE settings: $($t.id)" }
      if (!$t.title) { $t | Add-Member -NotePropertyName title -NotePropertyValue "$([IO.Path]::GetFileName($t.project)) / $($t.comp)" -Force }
    } elseif ($t.type -in $AppTypes) {
      Validate-App $t
      if ($t.input) {
        $item=Get-Item -LiteralPath $t.input
        $t|Add-Member -NotePropertyName sourceTime -NotePropertyValue $item.LastWriteTimeUtc.Ticks -Force
        $t|Add-Member -NotePropertyName sourceBytes -NotePropertyValue $item.Length -Force
      }
    } elseif ($t.type -and $t.type -ne 'codex') { throw "Unsupported task type $($t.type)" }
    elseif (!("$($t.prompt)".Trim())) { throw "Task $($t.id) has no prompt" }
    foreach ($field in 'include','outputs','media') {
      if ($null -ne $t.$field -and @($t.$field|Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count) { throw "空的路径 $($t.id) $field" }
    }
    foreach ($path in @($t.include)+@($t.outputs)+@($t.media)) {
      if ($path -and ($path -match '(^[\\/]|(^|[\\/])\.\.([\\/]|$)|[:*?"<>|\r\n])' -or $path.StartsWith('-'))) { throw "Invalid relative path: $path" }
    }
    if ($t.worker -and -not ($workers | Where-Object { $_.name -eq $t.worker })) {
      # pinned to a disabled or removed PC: any free PC may take it
      Write-Host "Task $($t.id): worker '$($t.worker)' is disabled or unknown, any free PC will take it"
      $t | Add-Member -NotePropertyName reassignedFrom -NotePropertyValue $t.worker -Force
      $t.worker = ''
    }
  }
  if (!$Cfg.projectRepo -and @($list | Where-Object { (!$_.type -or $_.type -eq 'codex') }).Count) { throw 'Choose projectRepo for Codex tasks' }
  $id = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
  if (!$project) { $project="工程 $id" }
  $dir = Run-Dir $id
  New-Item -ItemType Directory -Path $dir | Out-Null
  Write-Json $list (Join-Path $dir 'tasks.json')
  Write-Json ([pscustomobject]@{ runId = $id; protocol=2;project=$project;maxAttempts=$max;tokenBudget=$budget;state = 'starting'; started = (Now); dispatch = 'dynamic' }) (Join-Path $dir 'run.json')
  $log = Join-Path $dir 'run.log'
  $runConfig = Join-Path $dir 'run.config.json'
  Copy-Item -LiteralPath $Config -Destination $runConfig
  Start-Process powershell.exe -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err" -ArgumentList (
    "-NoProfile -ExecutionPolicy Bypass -File " + (Q $PSCommandPath) + " _run -RunId $id -Config " + (Q $runConfig)) | Out-Null
  Write-Host "RunId: $id"
  Write-Host "Run folder: $dir"
  Write-Host "Dispatch: dynamic, $($list.Count) tasks, $($workers.Count) enabled PCs"
  Write-Host "Check progress: fleet.ps1 status -RunId $id"
}

function Start-FleetJob([string]$cmd, [string]$w, [int]$slot, [string]$taskId='') {
  Start-Job -ArgumentList $PSCommandPath, $Config, $RunId, $cmd, $w, $slot, $taskId -ScriptBlock {
    param($s, $c, $r, $cmd, $w, $k, $tid)
    & $s $cmd -Config $c -RunId $r -Worker $w -Slot $k -Tasks $tid
  }
}

function Cmd-InternalRun {
  $dir = Run-Dir $RunId
  $runFile = Join-Path $dir 'run.json'
  $lease=Open-Slot "$dir\coordinator.lock"
  if (!$lease) { return }
  $run = Read-Json $runFile
  if ($run.finished -and !(Get-ChildItem -Path "$dir\tasks\*\control.json" -File -ErrorAction SilentlyContinue)) { $lease.Dispose();return }
  $run.PSObject.Properties.Remove('finished')
  $run.PSObject.Properties.Remove('error')
  [IO.File]::Delete("$dir\workers.done")
  [IO.File]::Delete("$dir\review-offline.flag")
  $run.PSObject.Properties.Remove('reviewSkipped')
  $tasks = @(Read-Json (Join-Path $dir 'tasks.json'))
  $hasCode = @($tasks | Where-Object { (!$_.type -or $_.type -eq 'codex') }).Count -gt 0
  try {
    Publish-Queue $run $tasks
    $base = ''; $dirty = ''
    if ($hasCode) {
      $r = Git 'rev-parse HEAD'
      $base = if ($run.baseCommit) { $run.baseCommit } else { $r.Out.Trim() }
      if ($r.ExitCode -or !$base) { throw "No Git commit in projectRepo: $($Cfg.projectRepo)" }
      $dirty = (Git 'status --porcelain').Out.Trim()
      $run | Add-Member -NotePropertyName baseCommit -NotePropertyValue $base -Force
      $run | Add-Member -NotePropertyName repoHadUncommittedChanges -NotePropertyValue ([bool]$dirty) -Force
      Save-Record $runFile $run
      if (@($tasks|Where-Object { (!$_.type -or $_.type -eq 'codex') -and !$_.include }).Count -and ![IO.File]::Exists("$dir\snapshot.zip")) {
        $r = Git ("archive --format=zip -o " + (Q "$dir\snapshot.part") + " $base")
        if ($r.ExitCode -ne 0) { throw "git archive failed: $($r.Err)" }
        [IO.File]::Move("$dir\snapshot.part","$dir\snapshot.zip")
      }
    }
    $workers = @(Active-Workers)
    $onNames = @($workers | ForEach-Object { $_.name })
    $offline = @()
    $header = Get-Content -LiteralPath (Join-Path $KitDir 'templates\task-header.md') -Raw -Encoding UTF8
    foreach ($t in $tasks) {
      $tDir = Join-Path $dir "tasks\$($t.id)"
      New-Item -ItemType Directory -Force -Path $tDir | Out-Null
      $old=Get-TaskState $tDir
      if ($old) {
        if ($old.state -in 'running','retry') {
          Set-TaskState $tDir @{state='queued';reconcile=$true;stage='恢复中，先核实原工位'}
        } elseif ($old.state -eq 'reviewing') {
          Set-TaskState $tDir @{state='review-wait';stage='恢复审查回执'}
        }
        [IO.File]::Delete("$tDir\review.lock")
        if ([IO.File]::Exists("$tDir\control.json") -and !$old.reconcile -and $old.state -notin 'running','retry') { Apply-Control $tDir $old }
        continue
      }
      if ($t.include -and (!$t.type -or $t.type -eq 'codex')) {
        $paths=(@($t.include | ForEach-Object { Q (":(literal)"+$_.Replace('\','/')) }) -join ' ')
        $r=Git ("archive --format=zip -o "+(Q "$tDir\input.zip")+" $base -- $paths")
        if ($r.ExitCode) { throw "选择的输入不在提交中 $($t.id) $($r.Err)" }
      }
      if ($t.type -in $AppTypes) {
        if ($t.type -eq 'comfy') { Copy-Item -LiteralPath $t.workflow -Destination "$tDir\workflow.json" -Force }
        Write-Utf8 "$tDir\task.txt" "$($AppNames[$t.type]) · $($t.title) $($t.input) $($t.workflow)"
      } elseif ($t.type -eq 'ae') {
        Write-Utf8 (Join-Path $tDir 'task.txt') "$($t.project) / $($t.comp) / $($t.ext) / $($t.template)"
      } else {
        $taskText = $t.prompt
        if ($t.outputs) { $taskText+="`n`n本项须逐一交付并检查以下文件，缺件时报告阻塞原因。`n"+($t.outputs -join "`n") }
        if ($t.title) { $taskText = "# $($t.title)`n`n$taskText" }
        Write-Utf8 (Join-Path $tDir 'task.txt') $taskText
        Write-Utf8 (Join-Path $tDir 'prompt.txt') ($header + "`n`n" + $taskText)
        Write-Utf8 (Join-Path $tDir 'review-prompt.txt') (Review-Prompt $t)
      }
      $pin = "$($t.worker)"; $from = "$($t.reassignedFrom)"
      if ($pin -and $onNames -notcontains $pin) { $from = $pin; $pin = '' }   # pinned PC is offline
      Set-TaskState $tDir @{ id = $t.id; title = $t.title; type = $t.type; worker = ''; pinned = $pin; reassignedFrom = $from; attempt = 0; priority=[int]$t.priority; state = 'queued' }
    }

    # reviewer offline -> this run skips review instead of failing
    if ($hasCode -and (Review-Enabled) -and !(Test-NodeUp $Cfg.reviewer)) {
      Write-Utf8 (Join-Path $dir 'review-offline.flag') (Now)
      $run | Add-Member -NotePropertyName reviewSkipped -NotePropertyValue 'reviewer offline at start' -Force
    }
    $lanes = @($workers | ForEach-Object { [pscustomobject]@{ name = $_.name; slots = (Node-Slots $_) } })
    $run | Add-Member -NotePropertyName lanes -NotePropertyValue $lanes -Force
    $run | Add-Member -NotePropertyName offline -NotePropertyValue $offline -Force
    $run.state = 'running'
    Save-Record $runFile $run

    $rjobs = @()
    if ($hasCode -and (Review-Active)) {
      $rs = 2; if ($Cfg.PSObject.Properties['reviewSlots'] -and [int]$Cfg.reviewSlots -gt 0) { $rs = [Math]::Min(4, [int]$Cfg.reviewSlots) }
      for ($k = 1; $k -le $rs; $k++) { $rjobs += Start-FleetJob '_review' $Cfg.reviewer.name $k }
    }
    Start-Dispatch $run $tasks $workers
    Write-Utf8 (Join-Path $dir 'workers.done') (Now)
    if ($rjobs) {
      while (@($rjobs | Where-Object { $_.State -in 'Running','NotStarted' }).Count) {
        Publish-Queue $run $tasks
        $rjobs | Wait-Job -Timeout 10 | Out-Null
      }
      $rjobs | Receive-Job -ErrorAction Continue *>&1 | Out-File -FilePath (Join-Path $dir 'workers.log') -Encoding utf8
      $rjobs | Remove-Job
    }

    # anything nobody could finish
    foreach ($t in $tasks) {
      $tDir = Join-Path $dir "tasks\$($t.id)"; $st = Get-TaskState $tDir
      switch ("$($st.state)") {
        'queued' { Set-TaskState $tDir @{ state = 'failed'; error = "no PC could run it ($($st.lastError))" } }
        'running' { Set-TaskState $tDir @{ state = 'failed'; error = 'worker job ended unexpectedly' } }
        { $_ -in 'review-wait', 'reviewing' } { Finish-Unreviewed $tDir 'reviewer did not finish' }
      }
    }

    # apply each patch onto its own branch
    $summary = @()
    foreach ($t in $tasks) {
      $tDir = Join-Path $dir "tasks\$($t.id)"
      $patch = Join-Path $tDir 'changes.patch'
      $st = Get-TaskState $tDir
      $branch = $st.branch; $applyError = $null
      if (!$branch -and (Test-Path $patch) -and (Get-Item $patch).Length -gt 0 -and $st.state -eq 'done') {
        $br = "fleet/$RunId/$($t.id)"
        $wt = Join-Path $dir "wt\$($t.id)"
        $r = Git ("worktree add -q -b $br " + (Q $wt) + " $base")
        if ($r.ExitCode -ne 0) { $applyError = "worktree: $($r.Err)" }
        else {
          $r = Invoke-Exe 'git' ("-C " + (Q $wt) + " apply --binary --whitespace=nowarn " + (Q $patch))
          if ($r.ExitCode -ne 0) { $applyError = "apply: $($r.Err)" }
          else {
            Invoke-Exe 'git' ("-C " + (Q $wt) + " add -A") | Out-Null
            $r = Invoke-Exe 'git' ("-c user.name=codex-fleet -c user.email=codex-fleet@local -C " + (Q $wt) + " commit -q -m " + (Q "fleet $RunId $($t.id) ($($st.worker))"))
            if ($r.ExitCode -ne 0) { $applyError = "commit: $($r.Err)" } else { $branch = $br }
          }
          Git ("worktree remove --force " + (Q $wt)) | Out-Null
          if (-not $branch) { Git "branch -D $br" | Out-Null }
        }
      }
      if ($applyError) { Set-TaskState $tDir @{ state='failed'; error=$applyError; fetchOnly=$true } }
      Set-TaskState $tDir @{ branch = $branch; applyError = $applyError }
      $summary += Get-TaskState $tDir
    }
    Write-Json $summary (Join-Path $dir 'summary.json')

    $md = "# Fleet run $RunId`n`nBase commit: $base`nDispatch: dynamic over $($onNames -join ', ')" + $(if ($offline) { " (offline: $($offline -join ', '))" } else { '' }) + "`n"
    if ($dirty) { $md += "`nWARNING: project repo had uncommitted changes; workers only got the last commit.`n" }
    $md += "`n| task | worker | state | codex exit | files | verdict | branch |`n|---|---|---|---|---|---|---|`n"
    foreach ($s in $summary) {
      $md += "| $($s.id) | $($s.worker) | $($s.state) | $($s.codexExit) | $($s.filesChanged) | $($s.verdict) | $($s.branch) |`n"
    }
    $md += "`nPer task folder: runs\$RunId\tasks\<id>\  (task.txt, result.md, changes.patch, review.md, codex-log.txt)`n"
    foreach ($s in $summary) {
      $files=if ($s.type -in $AppTypes -and $s.outputs) { $s.outputs -join '  ' } else { $s.output }
      if ($s.error -or $s.lastError -or $files) { $md += "- $($s.id) $($s.error) $($s.lastError) $files" + [Environment]::NewLine }
    }
    Write-Utf8 (Join-Path $dir 'summary.md') $md
    $run = Read-Json $runFile
    $issues = @($summary | Where-Object { $_.state -ne 'done' -or $_.verdict -in 'SKIPPED','UNKNOWN','FAIL','NEEDS_CHANGES' -or $_.verdict -like 'REVIEW_ERROR*' })
    if ($issues.Count -or $summary.Count -ne $tasks.Count) {
      $run.state = 'error'
      $run | Add-Member -NotePropertyName error -NotePropertyValue "需处理 $($issues.Count) / $($tasks.Count) 项：$(($issues | ForEach-Object { $_.id }) -join ', ')" -Force
    } else { $run.state = 'done' }
  }
  catch {
    $run.state = 'error'
    Write-Warning ($_ | Out-String)
    $run | Add-Member -NotePropertyName error -NotePropertyValue $_.Exception.Message -Force
    foreach ($item in $tasks) {
      $td=Task-Dir $item
      $pending=Get-TaskState $td
      if ($pending -and $pending.state -eq 'running') {
        Set-TaskState $td @{state='failed';uncertain=$true;error=$run.error;finished=(Now)}
      } elseif ($pending -and $pending.state -in 'queued','retry') {
        Set-TaskState $td @{state='failed'; error=$run.error; finished=(Now)}
      }
    }
  }
  $run | Add-Member -NotePropertyName finished -NotePropertyValue (Now) -Force
  Save-Record $runFile $run
  Publish-Queue $run $tasks
  try { Write-Utf8 "$dir\finished.signal" $run.finished } finally { $lease.Dispose() }
  if ($run.state -eq 'error' -and (Get-ChildItem -Path "$dir\tasks\*\control.json" -File -ErrorAction SilentlyContinue)) {
    foreach ($item in $tasks) {
      $td=Task-Dir $item
      if (![IO.File]::Exists("$td\control.json")) { continue }
      $pending=Get-TaskState $td
      if ($pending.state -in 'failed','timeout','cancelled' -and (Read-Json "$td\control.json").action -eq 'retry') {
        if ($run.error -like '需处理 *') { Start-Existing $RunId; break }
      }
    }
  }
  Update-Daily
}

# Run one isolated attempt. Only the coordinator can put it back on the queue.
function Cmd-InternalWorker {
  $dir = Run-Dir $RunId
  $node = Get-Node $Worker
  $t = Run-Tasks | Where-Object { $_.id -eq $Tasks } | Select-Object -First 1
  if (!$t) { throw "Unknown task: $Tasks" }
  $td = Task-Dir $t
  $st = Get-TaskState $td
  $job = "$RunId-$($t.id)-a$($st.attempt)"
  $localLock=Open-Slot "$td\executor.lock"
  if (!$localLock) { return }
  try {
    if ($t.type -in $AppTypes) { Invoke-AppTask $t $td $node $job; return }
    if ($t.type -eq 'ae') { Invoke-AeTask $t $td $node $job; return }
    if (![IO.File]::Exists("$td\$job.sent")) {
      Set-TaskState $td @{stage='上传项目快照'}
      if ($t.include) {
        Check-TransferSpace $node "$td\input.zip"
        Send-File $node "$td\input.zip" "inbox/$job.zip"
      } else {
        Check-TransferSpace $node "$dir\snapshot.zip"
        if (!(Ensure-Snapshot $node)) { throw '项目快照上传失败' }
      }
      Send-File $node "$td\prompt.txt" "inbox/$job.prompt.txt"
      Set-TaskState $td @{stage='Codex 执行中'}
    }
    $evLocal = Join-Path $td 'events.jsonl'
    $pull = {
      Worker-Tick $node $td $job
      $tmp = "$evLocal.part"
      if (Receive-File $node "outbox/$job.events.jsonl" $tmp 10) { Move-Item -LiteralPath $tmp -Destination $evLocal -Force }
    }
    Invoke-Tracked $node $td $job 'codex' ($Cfg.taskTimeoutMinutes*60) $pull
    try { & $pull } catch {}
    Read-Usage $node $td $job
    $status = Join-Path $td 'worker-status.json'
    Fetch-Result $node "outbox/$job.status.json" $status
    $ws = Read-Json $status
    $null = Receive-File $node "outbox/$job.log.txt" (Join-Path $td 'codex-log.txt')
    if ($ws.jobId -ne $job -or $null -eq $ws.codexExit -or $ws.codexExit -ne 0) {
      $why = (Get-Content -LiteralPath (Join-Path $td 'codex-log.txt') -Tail 2 -ErrorAction SilentlyContinue) -join ' '
      $limitCheck = $why + ((Get-Content -LiteralPath $evLocal -Tail 6 -Encoding UTF8 -ErrorAction SilentlyContinue) -join ' ')
      if ($limitCheck -match 'rate.limit|usage.limit|quota|insufficient.credit|HTTP 429') { throw 'Codex 额度或频率受限，隔离该工位' }
      throw "Codex exit $($ws.codexExit) $why"
    }
    Set-TaskState $td @{stage='回传成果'}
    foreach ($pair in @(@('patch','changes.patch'),@('result.md','result.md'))) {
      Fetch-Result $node "outbox/$job.$($pair[0])" (Join-Path $td $pair[1])
    }
    $result = [IO.File]::ReadAllText((Join-Path $td 'result.md')).Trim()
    if (!$result -or $result -eq '(codex wrote no final message)') { throw 'Codex 没有返回结果' }
    if ($result -match '(?im)^FLEET_BLOCKED:.*(usage.limit|rate.limit|quota|insufficient.credit|额度用尽|额度不足|频率受限)') { throw 'Codex 额度或频率受限，隔离该工位' }
    if ($result -match '(?m)^FLEET_BLOCKED:\s*(.*)$') { $reason=$Matches[1]; Set-TaskState $td @{noRetry=$true}; throw "任务受阻：$reason" }
    if ($result -match '(?m)^FLEET_RETRY_AE:\s*(.*)$') { throw "AE 执行异常：$($Matches[1])" }
    if ($ws.packaged -gt 0) { Fetch-Result $node "outbox/$job.files.zip" "$td\files.zip" }
    else { [IO.File]::Delete("$td\files.zip") }
    try { Check-Outputs $t $td } catch { Set-TaskState $td @{noRetry=$true}; throw }
    if ($ws.filesChanged -gt 0 -and !(Get-Item -LiteralPath (Join-Path $td 'changes.patch')).Length) { throw '改动补丁为空' }
    $fields = @{ fetchOnly=$false; codexExit=$ws.codexExit; filesChanged=$ws.filesChanged; files=$ws.files; codexDone=(Now); stage='已回传' }
    if (Review-Active) { $fields.state='review-wait'; Set-TaskState $td $fields }
    else { Set-TaskState $td $fields; Finish-Unreviewed $td 'reviewer offline' }
  }
  catch {
    $reason=$_.Exception.Message
    $fields=@{state='retry';error=$reason}
    if ($reason -match '仅回传失败') { $fields.fetchOnly=$true }
    if ($reason -match '待核实|Unable to confirm process exit') { $fields.uncertain=$true }
    if ($reason -match '缺少交付项|任务受阻') { $fields.noRetry=$true }
    Set-TaskState $td $fields
  } finally { $localLock.Dispose() }
}

# one review slot: reviews finished tasks while the workers already run the next ones
function Cmd-InternalReview {
  $dir = Run-Dir $RunId
  $rev = $Cfg.reviewer
  $offFlag = Join-Path $dir 'review-offline.flag'
  while ($true) {
    if (Test-Path $offFlag) { break }
    $t = $null
    foreach ($x in Run-Tasks) {
      $tDir = Task-Dir $x; $st = Get-TaskState $tDir
      if ($st -and $st.state -eq 'review-wait' -and (Try-Lock (Join-Path $tDir 'review.lock') "$Slot")) { $t = $x; break }
    }
    if (-not $t) {
      if (Test-Path (Join-Path $dir 'workers.done')) {
        $left = @(Run-Tasks | Where-Object { (Get-TaskState (Task-Dir $_)).state -eq 'review-wait' })
        if (-not $left) { break }
      }
      Start-Sleep -Seconds 5; continue
    }
    $tDir = Task-Dir $t
    $attempt=(Get-TaskState $tDir).attempt
    $job = "$RunId-$($t.id)-a$attempt"; $rj = "rev-$job"
    Set-TaskState $tDir @{ state = 'reviewing'; reviewStarted = (Now) }
    foreach ($f in 'changes.patch', 'result.md') { if (-not (Test-Path (Join-Path $tDir $f))) { Write-Utf8 (Join-Path $tDir $f) '' } }
    try {
      Send-File $rev (Join-Path $tDir 'task.txt') "inbox/$rj.task.txt"
      Send-File $rev (Join-Path $tDir 'changes.patch') "inbox/$rj.patch"
      Send-File $rev (Join-Path $tDir 'result.md') "inbox/$rj.result.md"
      Send-File $rev (Join-Path $tDir 'review-prompt.txt') "inbox/$rj.prompt.txt"
      if (Test-Path (Join-Path $tDir 'files.zip')) { Send-File $rev (Join-Path $tDir 'files.zip') "inbox/$rj.files.zip" }
      Invoke-Tracked $rev $tDir $rj 'review' ($Cfg.reviewTimeoutMinutes*60) $null
      Fetch-Result $rev "outbox/$rj.review-exit" "$tDir\review-exit"
      if ([IO.File]::ReadAllText("$tDir\review-exit").Trim() -ne '0') { throw '审查命令失败' }
      if (Receive-File $rev "outbox/$rj.review.md" (Join-Path $tDir 'review.md')) {
        $m = Select-String -LiteralPath (Join-Path $tDir 'review.md') -Pattern 'VERDICT:\s*(PASS|NEEDS_CHANGES|FAIL)' | Select-Object -First 1
        $verdict = if ($m) { $m.Matches[0].Groups[1].Value } else { 'UNKNOWN' }
      }
      else { $verdict = 'REVIEW_ERROR' }
      Set-TaskState $tDir @{ state = 'done'; verdict = $verdict; finished = (Now) }
    }
    catch {
      # reviewer unreachable: skip review for this and every later task of the run
      Write-Utf8 $offFlag (Now)
      Finish-Unreviewed $tDir $_.Exception.Message
      foreach ($x in Run-Tasks) { $d = Task-Dir $x; if ((Get-TaskState $d).state -eq 'review-wait') { Finish-Unreviewed $d 'reviewer offline' } }
      break
    }
  }
}

# fast reachability test, all PCs at once: TCP connect + SSH banner, no login. Returns name -> ssh | port | down
function Probe-States($nodes) {
  $items = foreach ($n in $nodes) {
    if (Is-Local $n) { [pscustomobject]@{ n = $n; c = $null; ar = $null; local = $true }; continue }
    $c = New-Object Net.Sockets.TcpClient
    $ar = $null; try { $ar = $c.BeginConnect($n.host, [int](Node-Port $n), $null, $null) } catch {}
    [pscustomobject]@{ n = $n; c = $c; ar = $ar; local = $false }
  }
  $deadline = (Get-Date).AddMilliseconds(2500)
  while ((Get-Date) -lt $deadline -and ($items | Where-Object { $_.ar -and -not $_.ar.IsCompleted })) { Start-Sleep -Milliseconds 50 }
  $reads = @{}
  foreach ($it in $items) {
    if ($it.ar -and $it.ar.IsCompleted -and $it.c.Connected) {
      $buf = New-Object byte[] 64
      try { $reads[$it.n.name] = @{ buf = $buf; ar = $it.c.GetStream().BeginRead($buf, 0, 64, $null, $null) } } catch {}
    }
  }
  $deadline = (Get-Date).AddMilliseconds(2500)
  while ((Get-Date) -lt $deadline -and ($reads.Values | Where-Object { -not $_.ar.IsCompleted })) { Start-Sleep -Milliseconds 50 }
  $res = @{}
  foreach ($it in $items) {
    $name = $it.n.name
    if ($it.local) { $state = 'ssh' }
    elseif ($reads.ContainsKey($name)) {
      $state = 'port'
      $rd = $reads[$name]
      if ($rd.ar.IsCompleted) {
        try { $len = $it.c.GetStream().EndRead($rd.ar); if ([Text.Encoding]::ASCII.GetString($rd.buf, 0, $len) -like 'SSH-*') { $state = 'ssh' } } catch {}
      }
    }
    else { $state = 'down' }
    if ($it.c) { try { $it.c.Close() } catch {} }
    $res[$name] = $state
  }
  return $res
}

function Cmd-Probe {
  $nodes = @($Cfg.workers)
  if ($Cfg.reviewer -and $Cfg.reviewer.host -and -not ($nodes | Where-Object { $_.host -eq $Cfg.reviewer.host })) { $nodes += $Cfg.reviewer }
  $res = Probe-States $nodes
  foreach ($n in $nodes) { Write-Host "PROBE $($n.name) $($res[$n.name])" }
}

function Cmd-Status {
  $id = if ($RunId) { $RunId } else { Latest-RunId }
  if (-not $id) { Write-Host 'No runs yet.'; return }
  $dir = Run-Dir $id
  $run = Read-Json (Join-Path $dir 'run.json')
  Write-Host "Run $id : $($run.state)  started $($run.started)  finished $($run.finished)"
  if ($run.error) { Write-Host "ERROR: $($run.error)" }
  $rows = Get-ChildItem (Join-Path $dir 'tasks') -Directory -ErrorAction SilentlyContinue | ForEach-Object { Get-TaskState $_.FullName }
  $rows | Select-Object id, title, worker, state, attempt, stage, verdict, error, lastError | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
  if ($run.finished) { Write-Host "Summary: $(Join-Path $dir 'summary.md')" }
}

function Cmd-Clean {
  if ($RunId -notmatch '^\d{8}-\d{6}(-\d{3})?$') { throw 'Usage: fleet.ps1 clean -RunId id' }
  $run=Read-Json (Join-Path (Run-Dir $RunId) 'run.json')
  if (!$run.finished) { throw 'Cannot clean a running batch' }
  foreach ($n in All-Nodes) {
    $r = Invoke-Node $n "-Mode clean -RunId $RunId" 120
    Write-Host ("{0,-10} exit={1}" -f $n.name, $r.ExitCode)
  }
}

# ---------------------------------------------------------------- main
if ($Command -eq 'help') { $h = Get-Content $PSCommandPath; ($h[0..([Array]::IndexOf($h, '#>'))]) -join "`n" | Write-Host; return }
Load-Config
switch ($Command) {
  'recover' { Recover-Runs }
  'control' { Request-Control }
  'daily' { Update-Daily }
  'health' { Cmd-Health }
  '_sample' { Get-Health (Get-Node $Worker) }
  'init' { Cmd-Init }
  'deploy' { Cmd-Deploy }
  'check' { Cmd-Check }
  'run' { Cmd-Run }
  'status' { Cmd-Status }
  'wait' { Wait-Run }
  'clean' { Cmd-Clean }
  'probe' { Cmd-Probe }
  'nodes' { Cmd-Nodes }
  '_run' { Cmd-InternalRun }
  '_worker' { Cmd-InternalWorker }
  '_review' { Cmd-InternalReview }
  default { throw "Unknown command: $Command" }
}
