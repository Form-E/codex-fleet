# Installs the codex-fleet skill into this user's Codex (CODEX_HOME\skills\codex-fleet).
# The skill points back to this kit folder (as a \\ip\share path), so the scripts are not copied twice.
$ErrorActionPreference = 'Stop'
$kit = Split-Path $PSScriptRoot -Parent
if ($kit -match '^([A-Za-z]):[\\/]?(.*)$') {
  $drv = Get-PSDrive -Name $Matches[1] -ErrorAction SilentlyContinue
  if ($drv -and $drv.DisplayRoot -like '\\*') { $kit = ($drv.DisplayRoot.TrimEnd('\') + '\' + ($Matches[2] -replace '/', '\')).TrimEnd('\') }
}
$codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
$dest = Join-Path $codexHome 'skills\codex-fleet'
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$src = Join-Path $PSScriptRoot 'codex-fleet\SKILL.md'
$text = [IO.File]::ReadAllText($src, [Text.Encoding]::UTF8).Replace('{{KIT}}', $kit)
[IO.File]::WriteAllText((Join-Path $dest 'SKILL.md'), $text, (New-Object Text.UTF8Encoding $false))
Write-Host ''
Write-Host "OK  skill installed: $dest" -ForegroundColor Green
Write-Host "    kit folder     : $kit"
Write-Host ''
Write-Host 'Restart Codex. Then in any project just say, for example:'
Write-Host '    "use codex-fleet: split this into tasks for the other PCs"'
Write-Host ''
