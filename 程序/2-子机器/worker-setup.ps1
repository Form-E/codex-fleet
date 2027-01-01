<#
  codex-fleet : one-time setup on each WORKER / REVIEWER PC.
  Run in an ADMINISTRATOR PowerShell, logged in as the Windows user that has Codex (or Claude) signed in:

    powershell -ExecutionPolicy Bypass -File .\worker-setup.ps1 [-RegistryDir \\nas\share\...\_nodes]

  It: installs + starts OpenSSH Server (key login only), opens port 22 to the private LAN ranges,
  registers a task that reports this PC's current IP to RegistryDir on the NAS,
  authorizes master.pub (same folder), creates C:\codex-fleet\{bin,inbox,outbox,jobs},
  checks git/codex/claude, and prints the info to send back to the master.
#>
param(
  [string]$MasterIp = '',          # optional: restrict port 22 to this one IP (not recommended: breaks when the master's IP changes)
  [string]$RegistryDir = '',       # NAS folder where this PC reports its IP (set by install.ps1)
  [string]$Root = 'C:\codex-fleet',
  # profile of the user that SSH will log in as (set by install.ps1 when UAC elevates to another account)
  [string]$UserProfilePath = $env:USERPROFILE,
  [string]$UserName = $env:USERNAME,
  # master mode: run sshd on the MASTER so workers behind another router can open a reverse tunnel to it
  [switch]$TunnelServer,
  [string]$TunnelPub = '',
  [string]$TunnelKey = ''   # private tunnel key: used once for a self-test at the end of master mode
)
$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host 'Please run this script in an ADMINISTRATOR PowerShell.' -ForegroundColor Red; exit 1
}
if ($TunnelServer) {
  if (-not (Test-Path $TunnelPub)) { Write-Host "tunnel key not found: $TunnelPub" -ForegroundColor Red; exit 1 }
  # the tunnel key may only open listening ports 22101-22140 on the master's loopback: no shell, no commands, no forwarding to other hosts
  $perm = (22101..22140 | ForEach-Object { "permitlisten=`"$_`"" }) -join ','
  $pub = "restrict,port-forwarding,$perm,permitopen=`"127.0.0.1:9`",command=`"exit`" " + (Get-Content $TunnelPub -Raw).Trim()
}
else {
  $pubFile = Join-Path $PSScriptRoot 'master.pub'
  if (-not (Test-Path $pubFile)) { Write-Host "master.pub not found next to this script. Run 'fleet.ps1 init' on the master first." -ForegroundColor Red; exit 1 }
  $pub = (Get-Content $pubFile -Raw).Trim()
}

# 1. OpenSSH server
Write-Host '[1/6] OpenSSH Server'
$cap = Get-WindowsCapability -Online | Where-Object Name -like 'OpenSSH.Server*'
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
  try { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
  catch {
    Write-Host "Add-WindowsCapability failed: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host 'Fallback: winget install Microsoft.OpenSSH.Preview  (then re-run this script)' -ForegroundColor Yellow
    exit 1
  }
}
Set-Service sshd -StartupType Automatic
$sshDir = Join-Path $env:ProgramData 'ssh'
$sshBin = Join-Path $env:WINDIR 'System32\OpenSSH'
# host key files: only SYSTEM + Administrators (sshd ignores keys that any other account can access)
function Fix-KeyAcl([string]$file, [string]$ownerSid = '') {
  $ErrorActionPreference = 'Continue'
  $keep = @('S-1-5-18', 'S-1-5-32-544'); if ($file -like '*.pub') { $keep += 'S-1-5-11' }; if ($ownerSid) { $keep += $ownerSid }
  if ($ownerSid) { $null = icacls $file /setowner "*$ownerSid" 2>&1 }
  else {
    $null = icacls $file /setowner '*S-1-5-18' 2>&1
    if ($LASTEXITCODE) { $null = icacls $file /setowner '*S-1-5-32-544' 2>&1 }
  }
  $null = icacls $file /inheritance:r 2>&1
  foreach ($r in (Get-Acl -LiteralPath $file).Access) {
    $sid = try { $r.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { '' }
    if (-not $sid) { $null = icacls $file /remove:g "$($r.IdentityReference)" 2>&1 }
    elseif ($keep -notcontains $sid) { $null = icacls $file /remove:g "*$sid" 2>&1 }
  }
  $null = icacls $file /grant '*S-1-5-18:F' /grant '*S-1-5-32-544:F' 2>&1
  if ($file -like '*.pub') { $null = icacls $file /grant '*S-1-5-11:R' 2>&1 }
  if ($ownerSid) { $null = icacls $file /grant "*${ownerSid}:F" 2>&1 }
}
function Get-SshdExecutable {
  $service = Get-CimInstance Win32_Service -Filter "Name='sshd'"
  if ($service.PathName -match '^\s*"?(.+?\.exe)(?:"|\s|$)') {
    return [Environment]::ExpandEnvironmentVariables($Matches[1])
  }
  throw 'Cannot find the service executable for sshd.'
}
function Test-Sshd([string]$exe) {
  $ErrorActionPreference = 'Continue'
  $output = & $exe -t 2>&1 | Out-String
  [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output.Trim() }
}
function Repair-OpenSshVersionMismatch {
  $packages = @{
    0 = @('Win32', 'cc16bb7be31ce517887864dfecfe12fed8355959e28f9c2075c39f6311b53a51')
    9 = @('Win64', '788d8643464a01eb63640a2fd746f9ed23d106b5a901a35f88dc8cd40e446ac9')
    12 = @('ARM64', '75fa139d8975eedb706d9180f454e2148af09d417692825f383fe00610b00e21')
  }
  $arch = [int](Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture
  $package = $packages[$arch]
  if (-not $package) { throw 'No Microsoft OpenSSH MSI for this architecture.' }
  $dir = Join-Path $env:ProgramFiles ('Codex-OpenSSH-repair-' + [guid]::NewGuid())
  New-Item -ItemType Directory -Path $dir | Out-Null
  if (Test-Path -LiteralPath $sshDir) {
    $backup = Join-Path $dir 'ssh-backup'
    & robocopy.exe $sshDir $backup /E /COPYALL /DCOPY:DAT /XJ /R:1 /W:1 | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "OpenSSH backup failed (robocopy exit $LASTEXITCODE)." }
    Write-Host "  OpenSSH backup: $backup"
  }
  $name = "OpenSSH-$($package[0])-v10.4.0.0.msi"
  $msi = Join-Path $dir $name
  Write-Host '  OpenSSH entry point missing. Installing matching Microsoft client and server...'
  Invoke-WebRequest -UseBasicParsing -TimeoutSec 120 -Uri "https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.4.0.0p1-Preview/$name" -OutFile $msi
  $sig = Get-AuthenticodeSignature -LiteralPath $msi
  if ((Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash -ne $package[1] -or
      $sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '^CN=Microsoft Corporation(?:,|$)') {
    throw 'Microsoft OpenSSH installer verification failed.'
  }
  $log = Join-Path $dir 'install.log'
  $args = '/i "{0}" /qn /norestart /L*v "{1}"' -f $msi, $log
  $result = Start-Process msiexec.exe -ArgumentList $args -WindowStyle Hidden -Wait -PassThru
  if ($result.ExitCode -in 1641, 3010) { throw 'Restart Windows and run the one-click installer again.' }
  if ($result.ExitCode -ne 0) { throw "OpenSSH MSI failed ($($result.ExitCode)). Log: $log" }
  Remove-Item -LiteralPath $msi
  Set-Service sshd -StartupType Automatic
}
function Try-StartSshd { try { Start-Service sshd -ErrorAction Stop; return $true } catch { $script:sshdErr = $_.Exception.Message; return $false } }
if (-not (Try-StartSshd)) {
  $ErrorActionPreference = 'Continue'
  Write-Host '  sshd did not start. Diagnosing and repairing...' -ForegroundColor Yellow
  $sshdExe = Get-SshdExecutable
  $check = Test-Sshd $sshdExe
  # old built-in sshd (7.x) next to a newer ssh client fails to start (error 1053): install the matching Microsoft build
  $sshdVer = try { [version]((Get-Item -LiteralPath $sshdExe).VersionInfo.FileVersion -replace '[^\d\.].*$', '') } catch { $null }
  $oldSshd = $sshdVer -and $sshdVer.Major -lt 8
  if ($oldSshd) { Write-Host "  sshd.exe is version $sshdVer (too old). Installing Microsoft OpenSSH 10.4..." -ForegroundColor Yellow }
  if ($sshdExe -ieq (Join-Path $sshBin 'sshd.exe') -and ($check.ExitCode -eq -1073741511 -or $oldSshd)) {
    Repair-OpenSshVersionMismatch
    $sshBin = Split-Path (Get-SshdExecutable)
  }
  # a) install finished but needs a restart
  $state = (Get-WindowsCapability -Online | Where-Object Name -like 'OpenSSH.Server*').State
  if ("$state" -match 'Pending') { Write-Host "  OpenSSH Server state: $state -> RESTART THIS PC, then run the one-click install again." -ForegroundColor Red; exit 1 }
  $sshBin = Split-Path (Get-SshdExecutable)
  # b) another program already listens on port 22
  $servicePid = (Get-CimInstance Win32_Service -Filter "Name='sshd'" -Property ProcessId).ProcessId
  $busy = @(Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue |
    Where-Object { $_.OwningProcess -ne $servicePid } | Group-Object OwningProcess)
  foreach ($listener in $busy) {
    $pr = Get-Process -Id ([int]$listener.Name) -ErrorAction SilentlyContinue
    $addresses = ($listener.Group.LocalAddress | Sort-Object -Unique) -join ', '
    Write-Host "  Port 22 is already used by: $($pr.ProcessName) (PID $($listener.Name), addresses $addresses) $($pr.Path)" -ForegroundColor Red
  }
  # c) host keys missing / bad permissions: regenerate and lock down
  New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
  Push-Location $sshDir
  & (Join-Path $sshBin 'ssh-keygen.exe') -A 2>&1 | Out-Null
  Pop-Location
  # default ACL of the ssh folder (wrong permissions make sshd exit at once -> error 1053)
  icacls $sshDir /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' /grant '*S-1-5-32-544:(OI)(CI)F' /grant '*S-1-5-11:(OI)(CI)RX' | Out-Null
  foreach ($k in Get-ChildItem $sshDir -Filter 'ssh_host_*' -ErrorAction SilentlyContinue) { Fix-KeyAcl $k.FullName }
  if (-not (Try-StartSshd)) {
    Write-Host ''
    Write-Host '================ SSHD START FAILED: send this screen to the master ================' -ForegroundColor Red
    Write-Host "error   : $script:sshdErr"
    Write-Host "service : $((Get-CimInstance Win32_Service -Filter "Name='sshd'").PathName)"
    $sc = (& sc.exe start sshd 2>&1 | Out-String) -replace '\s+', ' '
    Write-Host "sc start: $($sc.Trim())"
    $test = Test-Sshd (Get-SshdExecutable)
    Write-Host "sshd -t : $(if ($test.ExitCode -eq 0) { 'config OK' } else { "exit $($test.ExitCode) $($test.Output)" })"
    # run sshd in debug mode for a few seconds: it prints why it exits
    $dbg = Join-Path $env:TEMP 'sshd-debug.txt'
    $pr = Start-Process (Join-Path $sshBin 'sshd.exe') -ArgumentList '-d', '-p', '2299' -RedirectStandardError $dbg -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds 4
    if (-not $pr.HasExited) { Stop-Process -Id $pr.Id -Force -ErrorAction SilentlyContinue; Write-Host 'sshd -d : runs fine by hand (service start problem: restart this PC and try again)' }
    Get-Content $dbg -ErrorAction SilentlyContinue | Select-Object -Last 6 | ForEach-Object { Write-Host "sshd -d : $_" }
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = (Get-Date).AddMinutes(-15) } -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'sshd' } | Select-Object -First 2 | ForEach-Object { Write-Host "app log : $(($_.Message -split "`n")[0..2] -join ' ')" }
    Write-Host "acl     : $((icacls $sshDir | Select-Object -First 4 | ForEach-Object { $_.Trim() }) -join ' ; ')"
    Write-Host "C: free : $([math]::Round((Get-PSDrive C).Free / 1GB, 1)) GB"
    Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 5 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "event   : $($_.TimeCreated.ToString('HH:mm:ss')) $($_.Message)" }
    $av = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^(360tray|360sd|ZhuDongFangYu|HipsDaemon|HipsTray|QQPCTray|QQPCRTP|kxetray|kscan)$' } | ForEach-Object { $_.ProcessName } | Select-Object -Unique)
    if ($av) { Write-Host "security: $($av -join ', ') is running -> allow sshd.exe ($sshBin\sshd.exe) in it, or pause it, then run again" -ForegroundColor Yellow }
    if ($busy) { Write-Host 'fix     : check the local process listed above and free port 22 if those listeners conflict with sshd' -ForegroundColor Yellow }
    Write-Host '====================================================================================' -ForegroundColor Red
    exit 1
  }
  Write-Host '  repaired: sshd is running' -ForegroundColor Green
  $ErrorActionPreference = 'Stop'
}
# sshd can run but offer no host key ("no matching host key type found. Their offer:" on the master)
# key types sshd offers; 'unknown' when ssh-keyscan is not available (then the check is skipped)
function Get-OfferedKeys {
  $ErrorActionPreference = 'Continue'
  $bin = Split-Path (Get-SshdExecutable)
  $scan = @((Join-Path $bin 'ssh-keyscan.exe'), (Join-Path $sshBin 'ssh-keyscan.exe')) | Where-Object { Test-Path $_ } | Select-Object -First 1
  if (-not $scan) { return @('unknown') }
  for ($i = 0; $i -lt 6; $i++) {   # sshd may need a few seconds after (re)start before it listens
    $keys = @(& $scan -T 5 -p 22 127.0.0.1 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^\S+\s+(ssh-|ecdsa-|rsa-)' } | ForEach-Object { ($_ -split '\s+')[1] } | Select-Object -Unique)
    if ($keys) { return $keys }
    Start-Sleep -Seconds 2
  }
  @()
}
function Repair-HostKeys([switch]$Regenerate) {
  $ErrorActionPreference = 'Continue'
  $bin = Split-Path (Get-SshdExecutable)
  New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
  if ($Regenerate) {
    $bak = Join-Path $sshDir ('hostkeys-backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Force -Path $bak | Out-Null
    Get-ChildItem $sshDir -Filter 'ssh_host_*' -File | Move-Item -Destination $bak -Force
  }
  Push-Location $sshDir
  $null = & (Join-Path $bin 'ssh-keygen.exe') -A 2>&1
  Pop-Location
  foreach ($k in Get-ChildItem $sshDir -Filter 'ssh_host_*' -File -ErrorAction SilentlyContinue) { Fix-KeyAcl $k.FullName }
  Restart-Service sshd -ErrorAction SilentlyContinue
}
if (-not (Get-OfferedKeys)) {
  Write-Host '  sshd offers no host key. Fixing host key permissions...' -ForegroundColor Yellow
  Repair-HostKeys
  $offered = Get-OfferedKeys
  if (-not $offered) {
    Write-Host '  still none. Creating new host keys (old ones backed up)...' -ForegroundColor Yellow
    Repair-HostKeys -Regenerate
    $offered = Get-OfferedKeys
  }
  if (-not $offered) {
    $ErrorActionPreference = 'Continue'
    Write-Host ''
    Write-Host '================ SSHD HAS NO HOST KEY: send this screen to the master ================' -ForegroundColor Red
    Write-Host "service : $((Get-CimInstance Win32_Service -Filter "Name='sshd'").PathName)"
    Get-ChildItem $sshDir -Filter 'ssh_host_*' -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "key     : $($_.Name) $($_.Length) bytes ; $((icacls $_.FullName | Select-Object -First 3 | ForEach-Object { $_.Trim() }) -join ' ; ')" }
    Select-String -Path (Join-Path $sshDir 'sshd_config') -Pattern '^\s*HostKey' -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "config  : $($_.Line)" }
    $test = Test-Sshd (Get-SshdExecutable)
    Write-Host "sshd -t : exit $($test.ExitCode) $($test.Output)"
    Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 5 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "event   : $($_.TimeCreated.ToString('HH:mm:ss')) $($_.Message)" }
    Write-Host '=======================================================================================' -ForegroundColor Red
    exit 1
  }
  Write-Host "  repaired: sshd offers $($offered -join ', ')" -ForegroundColor Green
}
# only the master's key may log in: no password login
$sshdCfg = Join-Path $env:ProgramData 'ssh\sshd_config'
if (Test-Path $sshdCfg) {
  $lines = [IO.File]::ReadAllLines($sshdCfg)
  if (-not ($lines | Where-Object { $_ -match '^\s*PasswordAuthentication\s+no' })) {
    $out = New-Object System.Collections.Generic.List[string]; $done = $false
    foreach ($l in $lines) {
      if (-not $done -and ($l -match '^\s*#?\s*PasswordAuthentication\s' -or $l -match '^\s*Match\s')) { $out.Add('PasswordAuthentication no'); $done = $true; if ($l -match 'PasswordAuthentication') { continue } }
      $out.Add($l)
    }
    if (-not $done) { $out.Add('PasswordAuthentication no') }
    [IO.File]::WriteAllLines($sshdCfg, $out)
    Restart-Service sshd
  }
}

# 2. firewall
Write-Host '[2/6] Firewall'
Get-NetFirewallRule -Name 'codex-fleet-ssh' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
$fw = @{ Name = 'codex-fleet-ssh'; DisplayName = 'codex-fleet SSH (22)'; Direction = 'Inbound'; Protocol = 'TCP'; LocalPort = 22; Action = 'Allow'; Profile = 'Any' }
# LAN only. Not tied to the master's IP, so a new master address keeps working.
$fw.RemoteAddress = $(if ($MasterIp) { $MasterIp } else { @('192.168.0.0/16', '10.0.0.0/8', '172.16.0.0/12') })
New-NetFirewallRule @fw | Out-Null

# 3. authorize master key (admin users read administrators_authorized_keys, others ~/.ssh/authorized_keys)
Write-Host '[3/6] Authorize master key'
function Add-Key([string]$file) {
  $dir = Split-Path $file
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  # Get-Content detects UTF-16 / UTF-8 BOM; the file is written back as plain ASCII, one key per line
  $blob = @($pub -split '\s+' | Where-Object { $_ -like 'AAAA*' })[0]
  $lines = @()
  if (Test-Path $file) {
    # unreadable even for administrators (ACL without Administrators): take it back first; Fix-KeyAcl locks it down again afterwards
    try { $null = [IO.File]::ReadAllBytes($file) }
    catch {
      $ErrorActionPreference = 'Continue'
      $null = takeown.exe /f $file /a 2>&1
      $null = icacls $file /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' 2>&1
      $ErrorActionPreference = 'Stop'
    }
  }
  if (Test-Path $file) { $lines = @(Get-Content -LiteralPath $file | ForEach-Object { "$_".Trim([char]0xFEFF, [char]0, ' ', "`t") } | Where-Object { $_ -and -not ($blob -and $_.Contains($blob)) }) }
  $lines += $pub
  [IO.File]::WriteAllText($file, (($lines -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)
}
$adminKeys = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
Add-Key $adminKeys
Fix-KeyAcl $adminKeys
$userKeys = Join-Path $UserProfilePath '.ssh\authorized_keys'
Add-Key $userKeys
try { $userSid = (New-Object Security.Principal.NTAccount("$env:COMPUTERNAME\$UserName")).Translate([Security.Principal.SecurityIdentifier]).Value } catch { $userSid = '' }
if ($userSid) { Fix-KeyAcl $userKeys $userSid }
# admin accounts log in with administrators_authorized_keys: make sure sshd_config says so
if ((Test-Path $sshdCfg) -and -not (Select-String -Path $sshdCfg -Pattern 'administrators_authorized_keys' -Quiet)) {
  Add-Content -Path $sshdCfg -Encoding ascii -Value "`r`nMatch Group administrators`r`n       AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys"
  Restart-Service sshd
}

if ($TunnelServer) {
  $tunOk = $true
  if ($TunnelKey -and (Test-Path $TunnelKey)) {
    Write-Host '  self-test: opening a tunnel to this PC with the tunnel key...'
    $ErrorActionPreference = 'Continue'
    $sshExe = @((Join-Path (Split-Path (Get-SshdExecutable)) 'ssh.exe'), (Join-Path $sshBin 'ssh.exe')) | Where-Object { Test-Path $_ } | Select-Object -First 1
    $tErr = Join-Path $env:TEMP 'codex-fleet-tunnel-selftest.txt'
    $tp = Start-Process $sshExe -ArgumentList @('-v', '-N', '-T', '-i', "`"$TunnelKey`"", '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=NUL', '-o', 'ExitOnForwardFailure=yes', '-R', '22140:127.0.0.1:22', "$UserName@127.0.0.1") -RedirectStandardError $tErr -WindowStyle Hidden -PassThru
    if ($tp.WaitForExit(8000)) {
      $tunOk = $false
      Write-Host ''
      Write-Host '================ TUNNEL SELF-TEST FAILED: send this screen ================' -ForegroundColor Red
      Get-Content $tErr | Select-String 'Offering|Authenticat|denied|forward|Remote:|bad|error' | Select-Object -Last 6 | ForEach-Object { Write-Host "ssh     : $($_.Line)" }
      $raw = [IO.File]::ReadAllBytes($adminKeys)
      Write-Host "keys    : $($raw.Length) bytes, starts $(($raw[0..3] | ForEach-Object { '{0:X2}' -f $_ }) -join ' '), lines: $(@(Get-Content $adminKeys).Count), tunnel line: $([bool](Select-String -LiteralPath $adminKeys -Pattern 'codex-fleet-tunnel' -SimpleMatch -Quiet))"
      Write-Host "acl     : $((icacls $adminKeys | Select-Object -First 3 | ForEach-Object { $_.Trim() }) -join ' ; ')"
      Get-WinEvent -LogName 'OpenSSH/Operational' -MaxEvents 4 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "event   : $($_.TimeCreated.ToString('HH:mm:ss')) $($_.Message)" }
      Write-Host '===========================================================================' -ForegroundColor Red
    }
    else { Stop-Process -Id $tp.Id -Force -ErrorAction SilentlyContinue; Write-Host '  self-test: OK' -ForegroundColor Green }
    $ErrorActionPreference = 'Stop'
  }
  if (-not $tunOk) { exit 1 }
  Write-Host ''
  Write-Host '================ MASTER READY FOR REVERSE TUNNELS ================' -ForegroundColor Green
  Write-Host "computer : $env:COMPUTERNAME"
  Write-Host "user     : $UserName"
  Write-Host "ssh      : $(if ($sshOk = Get-OfferedKeys) { 'OK (' + ($sshOk -join ', ') + ')' } else { 'NO HOST KEY - send this screen' })"
  Write-Host '==================================================================' -ForegroundColor Green
  exit 0
}

# 4. folders
Write-Host '[4/6] Folders'
foreach ($d in 'bin', 'inbox', 'outbox', 'jobs') { New-Item -ItemType Directory -Force -Path (Join-Path $Root $d) | Out-Null }

# 5. report this PC's IP to the NAS (at logon + every 10 minutes), so the master follows IP changes
Write-Host '[5/6] IP report task'
$hb = Join-Path $Root 'bin\heartbeat.ps1'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'heartbeat.ps1') -Destination $hb -Force
if ($RegistryDir) {
  $vbs = Join-Path $Root 'bin\heartbeat.vbs'
  # wscript keeps it fully hidden (no flashing console window)
  $cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$hb"" -Dir ""$RegistryDir"" -Root ""$Root"""
  [IO.File]::WriteAllText($vbs, "CreateObject(""WScript.Shell"").Run """ + $cmd.Replace('"', '""') + """, 0, False", [Text.Encoding]::Unicode)   # UTF-16: the NAS path has Chinese characters
  $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$vbs`""
  $user = "$env:COMPUTERNAME\$UserName"
  $triggers = @((New-ScheduledTaskTrigger -AtLogOn -User $user), (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 10)))
  $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
  $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
  try {
    Register-ScheduledTask -TaskName 'codex-fleet-ip-report' -Action $action -Trigger $triggers -Principal $principal -Settings $settings -Force | Out-Null
    Write-Host "  reports to $RegistryDir"
  }
  catch { Write-Host "  could not register the IP report task: $($_.Exception.Message)" -ForegroundColor Yellow }
}
else { Write-Host '  skipped (no -RegistryDir): the master must be told about IP changes by hand' -ForegroundColor Yellow }
# reverse tunnel: only used when this PC sits in a network the master cannot reach (decided by tunnel.ps1 itself)
$tunKey = Join-Path $PSScriptRoot 'tunnel_ed25519'
if ($RegistryDir -and (Test-Path $tunKey) -and (Test-Path (Join-Path $PSScriptRoot 'tunnel.ps1'))) {
  $binKey = Join-Path $Root 'bin\tunnel_ed25519'
  Copy-Item -LiteralPath $tunKey -Destination $binKey -Force
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'tunnel.ps1') -Destination (Join-Path $Root 'bin\tunnel.ps1') -Force
  try { $tSid = (New-Object Security.Principal.NTAccount("$env:COMPUTERNAME\$UserName")).Translate([Security.Principal.SecurityIdentifier]).Value } catch { $tSid = '' }
  if ($tSid) { Fix-KeyAcl $binKey $tSid }
  $tvbs = Join-Path $Root 'bin\tunnel.vbs'
  $tcmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$(Join-Path $Root 'bin\tunnel.ps1')"" -Dir ""$RegistryDir"" -Root ""$Root"""
  [IO.File]::WriteAllText($tvbs, "CreateObject(""WScript.Shell"").Run """ + $tcmd.Replace('"', '""') + """, 0, False", [Text.Encoding]::Unicode)
  $tUser = "$env:COMPUTERNAME\$UserName"
  $tTrig = @((New-ScheduledTaskTrigger -AtLogOn -User $tUser), (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 10)))
  $tSet = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
  try {
    Register-ScheduledTask -TaskName 'codex-fleet-tunnel' -Action (New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$tvbs`"") -Trigger $tTrig -Principal (New-ScheduledTaskPrincipal -UserId $tUser -LogonType Interactive -RunLevel Limited) -Settings $tSet -Force | Out-Null
    Write-Host '  reverse tunnel task installed (used only if the master cannot reach this PC directly)'
  }
  catch { Write-Host "  could not register the tunnel task: $($_.Exception.Message)" -ForegroundColor Yellow }
}
# 6. tools
Write-Host '[6/6] Tools'
function Refresh-ToolPath {
  $persistedPath = @(
    [Environment]::GetEnvironmentVariable('Path', 'Machine')
    [Environment]::GetEnvironmentVariable('Path', 'User')
  ) -join ';'
  $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $env:Path = (($persistedPath + ';' + $env:Path) -split ';' |
    Where-Object { $_ -and $seen.Add($_) }) -join ';'
}
function Ver([string]$exe) {
  $command = Get-Command $exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $command) { return 'MISSING' }
  $ErrorActionPreference = 'Continue'
  $version = & $command.Source --version 2>&1
  if ($LASTEXITCODE -ne 0) {
    Write-Host "  $exe --version failed (exit $LASTEXITCODE): $version" -ForegroundColor Yellow
    return 'MISSING'
  }
  return ($version | Select-Object -First 1)
}
Refresh-ToolPath
$git = Ver 'git'
if ($git -eq 'MISSING') {
  if (Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue) {
    Write-Host '  Git is missing. Installing with WinGet...'
    & winget.exe install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) { Write-Host "  WinGet Git installation failed (exit $LASTEXITCODE)." -ForegroundColor Yellow }
    Refresh-ToolPath
    $git = Ver 'git'
  }
  else {
    Write-Host '  Git and WinGet are unavailable. Git installer: https://git-scm.com/download/win' -ForegroundColor Yellow
  }
}
$sshOk = Get-OfferedKeys
$codex = Ver 'codex'
$claude = Ver 'claude'
$ips = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -ExpandProperty IPAddress) -join ', '

Write-Host ''
Write-Host '================ SEND THIS TO THE MASTER ================' -ForegroundColor Green
Write-Host "computer : $env:COMPUTERNAME"
Write-Host "user     : $UserName"
Write-Host "ip       : $ips"
Write-Host "root     : $Root"
Write-Host "git      : $git"
Write-Host "codex    : $codex"
Write-Host "claude   : $claude"
Write-Host "ssh      : $(if ($sshOk) { 'OK (' + ($sshOk -join ', ') + ')' } else { 'NO HOST KEY - send this screen to the master' })"
Write-Host '==========================================================' -ForegroundColor Green
if ($codex -eq 'MISSING') { Write-Host 'Codex CLI not found for this user. Install: npm i -g @openai/codex ; then run: codex login' -ForegroundColor Yellow }
if ($git -eq 'MISSING') { Write-Host 'git not found. Install Git for Windows, then re-run.' -ForegroundColor Yellow }
