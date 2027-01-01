<#
  codex-fleet : reverse tunnel for a worker the master cannot reach directly
  (for example a PC behind a second WiFi router with its own 192.168.0.x network).

  The worker connects OUT to the master (that direction always works) and asks the
  master's sshd to listen on 127.0.0.1:<port>. The master then reaches this PC's
  sshd through that port. The tunnel key may only open such a port: no shell, no commands.

  Installed by worker-setup.ps1 as a scheduled task (at logon, and every 10 minutes it
  restarts the loop if it is not running). Runs hidden, forever.
    powershell -File tunnel.ps1 -Dir \\nas\share\...\_nodes [-Force]
#>
param([Parameter(Mandatory = $true)][string]$Dir, [string]$Root = 'C:\codex-fleet', [switch]$Force, [string]$MasterIp = '', [int]$MasterPort = 22)
$ErrorActionPreference = 'SilentlyContinue'

# one copy per user session
$mutex = New-Object Threading.Mutex($false, 'Local\codex-fleet-tunnel')
if (-not $mutex.WaitOne(0)) { exit 0 }

$key = Join-Path $Root 'bin\tunnel_ed25519'
$known = Join-Path $Root 'bin\tunnel_known_hosts'
$log = Join-Path $Root 'bin\tunnel.log'
$tunDir = Join-Path $Dir 'tunnel'
$me = $env:COMPUTERNAME
$ssh = @((Get-Command ssh.exe -CommandType Application | Select-Object -ExpandProperty Source), (Join-Path $env:WINDIR 'System32\OpenSSH\ssh.exe')) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
$first = 22101; $count = 40
# preferred port derived from the computer name, so a PC usually keeps the same port
$sum = 0; foreach ($ch in $me.ToCharArray()) { $sum += [int]$ch }
$pref = $sum % $count

function Log([string]$m) {
  try {
    if ((Test-Path $log) -and (Get-Item $log).Length -gt 200KB) { Move-Item $log "$log.old" -Force }
    Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format 'MM-dd HH:mm:ss'), $m) -Encoding UTF8
  } catch {}
}
function My-IPs {
  $ips = @()
  foreach ($c in Get-NetIPConfiguration) {
    if (-not $c.IPv4DefaultGateway -or $c.NetAdapter.Status -ne 'Up') { continue }
    foreach ($a in @($c.IPv4Address)) { if ($a.IPAddress -notmatch '^(127|169\.254|198\.1[89])\.') { $ips += $a.IPAddress } }
  }
  $ips
}
function Read-Master {
  $f = Join-Path $tunDir '_master.json'
  if (-not (Test-Path -LiteralPath $f)) { return $null }
  try { [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $null }
}
function Write-State([int]$port, [string]$mip) {
  try {
    New-Item -ItemType Directory -Force -Path $tunDir | Out-Null
    $o = [pscustomobject]@{ computer = $me; port = $port; master = $mip; time = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $tmp = Join-Path $tunDir "$me.json.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $o), (New-Object Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination (Join-Path $tunDir "$me.json") -Force
  } catch {}
}
function Clear-State { Remove-Item -LiteralPath (Join-Path $tunDir "$me.json") -Force -ErrorAction SilentlyContinue }

if (-not $ssh) { Log 'ssh.exe not found'; exit 1 }
if (-not (Test-Path $key)) { Log "tunnel key missing: $key"; exit 1 }
Log "tunnel loop started (ssh: $ssh)"

while ($true) {
  $m = Read-Master
  $mip = if ($MasterIp) { $MasterIp } elseif ($m) { "$($m.ip)" } else { '' }
  if (-not $mip -or -not $m.user) { Log 'master info not found on the NAS yet (open the master panel once)'; Start-Sleep -Seconds 120; continue }

  # same /24 network as the master: it reaches this PC directly, no tunnel needed
  $net = ($mip -split '\.')[0..2] -join '.'
  if (-not $Force -and (@(My-IPs) | Where-Object { (($_ -split '\.')[0..2] -join '.') -eq $net })) {
    Clear-State; Start-Sleep -Seconds 300; continue
  }

  $connected = $false
  for ($k = 0; $k -lt $count; $k++) {
    $port = $first + (($pref + $k) % $count)
    $err = Join-Path $env:TEMP "codex-fleet-tunnel-$port.err"
    $sshArgs = @('-N', '-T', '-i', "`"$key`"",
      '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=accept-new', '-o', "UserKnownHostsFile=`"$known`"",
      '-o', 'HostKeyAlias=codex-fleet-master', '-o', 'ExitOnForwardFailure=yes',
      '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=3', '-o', 'ConnectTimeout=15',
      '-p', "$MasterPort", '-R', "$($port):127.0.0.1:22", "$($m.user)@$mip")
    $p = Start-Process -FilePath $ssh -ArgumentList $sshArgs -WindowStyle Hidden -RedirectStandardError $err -PassThru
    if ($p.WaitForExit(8000)) {
      $e = (Get-Content $err -Raw -ErrorAction SilentlyContinue) -replace '\s+', ' '
      if ($e -match 'remote port forwarding failed|forwarding failed') { continue }   # port taken by another PC: try the next one
      Log "connect to $mip failed (exit $($p.ExitCode)): $e"
      break
    }
    # still running after 8 s: the forward is established
    $connected = $true
    Log "tunnel up: master $mip 127.0.0.1:$port -> this PC:22"
    Write-State $port $mip
    while (-not $p.WaitForExit(300000)) {
      Write-State $port $mip   # refresh every 5 minutes
      $m2 = Read-Master
      if ($m2 -and -not $MasterIp -and "$($m2.ip)" -and "$($m2.ip)" -ne $mip) { Log "master IP changed to $($m2.ip): reconnecting"; try { $p.Kill() } catch {}; break }
    }
    Log 'tunnel closed'
    Clear-State
    break
  }
  if (-not $connected) { Start-Sleep -Seconds 60 } else { Start-Sleep -Seconds 5 }
}
