<#
  codex-fleet skill: get a project folder ready for multi-PC tasks.
    -Path      project folder (drive letters are turned into \\ip\share paths)
    -Kit       the 1-master folder (fleet.ps1 + fleet.config.json)
    -Activate  also set it as projectRepo in fleet.config.json
    -Commit    commit pending changes (otherwise only report them)
  Makes it a git repo if needed, adds a .gitignore for big/binary assets, makes the first commit,
  and prints one summary line per fact (INIT/IGNORED/BIG/DIRTY/COMMIT/ACTIVE/HEAD).
#>
param(
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$Kit = '',
  [switch]$Activate,
  [switch]$Commit,
  [string]$Message = ''
)
$ErrorActionPreference = 'Stop'
function Invoke-Git { $ErrorActionPreference = 'Continue'; $o = & git -C $Path @args 2>&1 | ForEach-Object { "$_" }; [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o } }

if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Write-Host 'ERROR git is not installed on this PC'; exit 1 }
if ($Path -match '^([A-Za-z]):[\\/]?(.*)$') {
  $drv = Get-PSDrive -Name $Matches[1] -ErrorAction SilentlyContinue
  if ($drv -and $drv.DisplayRoot -like '\\*') { $Path = ($drv.DisplayRoot.TrimEnd('\') + '\' + ($Matches[2] -replace '/', '\')).TrimEnd('\') }
}
if (-not (Test-Path -LiteralPath $Path -PathType Container)) { Write-Host "ERROR folder not found: $Path"; exit 1 }
Write-Host "PATH $Path"

# 1. repo
$top = Invoke-Git rev-parse --show-toplevel
$isRoot = $top.Code -eq 0 -and ((($top.Out | Select-Object -First 1) -replace '/', '\').TrimEnd('\') -ieq (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\'))
if ($top.Code -ne 0) {
  $r = Invoke-Git init
  if ($r.Code -ne 0) { Write-Host "ERROR git init failed: $($r.Out -join ' ')"; exit 1 }
  Write-Host 'INIT new git repository'
}
elseif (-not $isRoot) { Write-Host "WARN this folder is inside the repository $($top.Out | Select-Object -First 1): that whole repository will be used" }

# commits need a name; keep it local to this repo
if (-not ((Invoke-Git config user.name).Out)) { $null = Invoke-Git config user.name 'codex-fleet' }
if (-not ((Invoke-Git config user.email).Out)) { $null = Invoke-Git config user.email 'codex-fleet@local' }

# 2. .gitignore: big media/source files would make every task transfer slow
$gi = Join-Path $Path '.gitignore'
$marker = '# codex-fleet: big files stay out of git (they are not sent to the worker PCs)'
if (-not ((Test-Path -LiteralPath $gi) -and (Select-String -LiteralPath $gi -SimpleMatch $marker -Quiet))) {
  $rules = @($marker,
    '*.mp4', '*.mov', '*.avi', '*.mkv', '*.wmv', '*.flv', '*.m4v', '*.mxf', '*.r3d', '*.braw',
    '*.wav', '*.aif', '*.aiff', '*.flac',
    '*.psd', '*.psb', '*.ai', '*.aep', '*.aepx', '*.prproj', '*.c4d', '*.blend', '*.blend1', '*.ma', '*.mb', '*.max', '*.fbx', '*.abc', '*.usd*', '*.exr', '*.tif', '*.tiff', '*.raw', '*.cr2', '*.cr3', '*.nef', '*.arw', '*.dng',
    '*.zip', '*.rar', '*.7z', '*.iso',
    'node_modules/', '__pycache__/', '.venv/', '*.tmp', 'Thumbs.db', 'desktop.ini', '~$*')
  Add-Content -LiteralPath $gi -Encoding UTF8 -Value ("`r`n" + ($rules -join "`r`n"))
  Write-Host 'IGNORED added big-file rules to .gitignore (video, audio, PSD/AI/AE/3D source, raw photos, archives)'
}

# 3. what is pending; warn about big files that would still be committed
$st = Invoke-Git -c core.quotepath=false status --porcelain --untracked-files=all
$pending = @($st.Out | Where-Object { $_ })
$big = foreach ($l in $pending) {
  $f = ($l.Substring(3) -replace '^"|"$', '') -replace '.* -> ', ''
  $full = Join-Path $Path $f
  if ((Test-Path -LiteralPath $full -PathType Leaf) -and (Get-Item -LiteralPath $full).Length -gt 50MB) { "{0} ({1:N0} MB)" -f $f, ((Get-Item -LiteralPath $full).Length / 1MB) }
}
foreach ($b in $big) { Write-Host "BIG $b : add it to .gitignore unless the task needs it" }

# 4. commit
$hasHead = (Invoke-Git rev-parse --verify HEAD).Code -eq 0
if ($pending.Count -and (-not $hasHead -or $Commit)) {
  if ($big -and -not $hasHead) { Write-Host 'STOP first commit not made: big files listed above. Ignore or remove them, then run again.'; exit 2 }
  $msg = if ($Message) { $Message } elseif ($hasHead) { 'fleet: commit before sending tasks' } else { 'initial version (codex-fleet)' }
  $null = Invoke-Git add -A
  $c = Invoke-Git commit -q -m $msg
  if ($c.Code -ne 0) { Write-Host "ERROR commit failed: $($c.Out -join ' ')"; exit 1 }
  Write-Host "COMMIT $($pending.Count) file(s): $msg"
}
elseif ($pending.Count) { Write-Host "DIRTY $($pending.Count) uncommitted file(s): they will NOT be sent. Run again with -Commit to commit them." }

$h = Invoke-Git log -1 --format='%h %s'
if ($h.Code -eq 0) { Write-Host "HEAD $($h.Out | Select-Object -First 1)" } else { Write-Host 'HEAD none (nothing to commit yet: the folder is empty)' }

# 5. make it the active project of the master
if ($Activate) {
  if (-not $Kit) { $Kit = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }
  $cfgFile = Join-Path $Kit 'fleet.config.json'
  if (-not (Test-Path -LiteralPath $cfgFile)) { Write-Host "ERROR fleet.config.json not found in $Kit"; exit 1 }
  $raw = [IO.File]::ReadAllText($cfgFile)
  $cfg = ConvertFrom-Json -InputObject $raw
  $root = if ($top.Code -eq 0 -and -not $isRoot) { ($top.Out | Select-Object -First 1) -replace '/', '\' } else { $Path }
  if ($cfg.projectRepo -ne $root) {
    Copy-Item -LiteralPath $cfgFile -Destination "$cfgFile.bak" -Force
    $cfg.projectRepo = $root
    [IO.File]::WriteAllText($cfgFile, (ConvertTo-Json -InputObject $cfg -Depth 20), (New-Object Text.UTF8Encoding $false))
  }
  Write-Host "ACTIVE projectRepo = $root"
}
