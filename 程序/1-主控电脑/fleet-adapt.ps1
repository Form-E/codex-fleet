# Adapter metadata is shared by the master. Paths and local executable selection stay on the worker.
function Library-Folder {
  if ($Cfg.adapterDir) { return $Cfg.adapterDir }
  Join-Path (Split-Path (Queue-Path) -Parent) '_adapters'
}
function Validate-Adapt($t) {
  if (!$t.engine) { $t|Add-Member -NotePropertyName engine -NotePropertyValue 'auto' -Force }
  if ($t.engine -notmatch '^[a-z0-9][a-z0-9_.-]{0,47}$' -or $t.engine -match '\.\.') { throw '请选择已识别的软件' }
  if (!$t.goal -or !"$($t.goal)".Trim() -or "$($t.goal)".Length -gt 300 -or $t.goal -match '[\x00-\x1f]|[a-z]:[\\/]|\\\\|https?://') { throw '操作描述须为 1 至 300 字，请勿填写路径、网址或密钥' }
  if ($t.ext -notmatch '^[a-z0-9]{1,10}$' -or $t.ext -in 'exe','cmd','bat','com','lnk','ps1','js','py','hta','msi','vbs','dll','scr','url') { throw '填写安全的目标扩展名，例如 png 或 mp4' }
  foreach ($key in 'allowAI','assist') { if ($null -ne $t.$key -and $t.$key -isnot [bool]) { throw "$key 必须为 true 或 false" } }
  $t.engine=$t.engine.ToLowerInvariant()
  $t.goal=$t.goal.Trim()
  $t.ext=$t.ext.ToLowerInvariant()
  if ($t.engine -eq 'auto') {
    $suffix=[IO.Path]::GetExtension($t.input)
    $t.engine=switch ($suffix) {
      '.blend' { 'blender' }
      '.svg' { 'inkscape' }
      '.psd' { 'photoshop' }
      '.max' { '3dsmaxbatch' }
      '.prproj' { 'premiere' }
      default {
        if ($t.ext -eq 'zip') { '7z' }
        elseif ($suffix -in '.md','.docx') { 'pandoc' }
        elseif ($suffix -in '.jpg','.jpeg','.png','.webp','.bmp','.tif','.tiff','.mp4','.mov','.avi','.mkv','.wmv','.webm','.wav','.mp3','.flac','.m4a') { 'ffmpeg' }
        else { throw '无法自动判断软件，请在软件能力中选择程序' }
      }
    }
  }
  if (!$t.title) { $t|Add-Member -NotePropertyName title -NotePropertyValue "$($t.engine) · $($t.goal) · $([IO.Path]::GetFileName($t.input))" -Force }
}
function Get-Route($t,$h) {
  $eng=$h.engines|Where-Object id -eq $t.engine|Select-Object -First 1
  if (!$eng) { return }
  $suffix=[IO.Path]::GetExtension($t.input).ToLowerInvariant()
  $key=Adapter-Key $eng.id $eng.abi $suffix $t.ext $t.goal
  $plan=$null
  $file=Join-Path (Library-Folder) "$key.json"
  if ([IO.File]::Exists($file)) {
    $record=Read-Json $file
    if ($record.schema -ne 1 -or $record.key -cne $key -or $record.engine -ne $eng.id -or $record.abi -ne $eng.abi -or $record.mode -ne $eng.mode -or $record.ext -ne $t.ext -or $record.suffix -ne $suffix -or $record.goal -cne $t.goal -or !$record.test.sha256 -or $record.plan.kind -eq 'assisted') { throw '共享适配记录不匹配，拒绝执行' }
    Check-Plan $record.plan $eng.id $eng.mode $t.ext
    $plan=$record.plan
  }
  $native=if (!$plan) { Builtin-Plan $eng.id $suffix $t.ext $t.goal }
  $need=!$native -and !$plan
  $problem=''
  if ($need) {
    if ($t.allowAI -ne $true) { $problem='没有匹配方案，本项未允许首次 AI 适配' }
    elseif ($eng.mode -eq 'assist' -and $t.assist -ne $true) { $problem='该软件需要勾选「允许 AI 试做」' }
    elseif (!$h.codex) { $problem='首次适配需要可用的 Codex' }
  }
  if ($t.minRamMB -and [int]$h.ramMB -lt [int]$t.minRamMB) { $problem='内存总量不足或无法检测' }
  if ($t.minVramMB -and [int]$h.vramMB -lt [int]$t.minVramMB) { $problem='显存总量不足或无法检测' }
  [pscustomobject]@{engine=$eng.id;abi=$eng.abi;mode=$eng.mode;key=$key;plan=$plan;need=$need;problem=$problem;suffix=$suffix}
}
function Publish-Adapter($t,$spec,$receipt) {
  if ($receipt.adapter -cne $spec.key) { throw '适配回执标识不匹配' }
  if (!$receipt.plan -or !$receipt.checked) { return }
  Check-Plan $receipt.plan $t.engine $spec.mode $t.ext
  $dir=Library-Folder
  [void][IO.Directory]::CreateDirectory($dir)
  $file=Join-Path $dir "$($spec.key).json"
  if ([IO.File]::Exists($file)) { return }
  $entry=[ordered]@{schema=1;key=$spec.key;engine=$t.engine;abi=$spec.abi;mode=$spec.mode;suffix=$spec.sourceExt;ext=$t.ext;goal=$t.goal
    plan=@{kind=$receipt.plan.kind;args=@($receipt.plan.args)}
    test=@{utc=[datetime]::UtcNow.ToString('o');worker=$Worker;job=$receipt.jobId;sha256=$receipt.files[0].sha256;bytes=$receipt.files[0].bytes}}
  $tmp="$file.$PID.tmp"
  try {
    Write-Json $entry $tmp
    try { [IO.File]::Move($tmp,$file) } catch { if (![IO.File]::Exists($file)) { throw } }
  } finally { [IO.File]::Delete($tmp) }
}
function Resource-Match($h,$t) {
  if ($t.minRamMB -and [int]$h.freeRamMB -lt [int]$t.minRamMB) { return $false }
  if ($t.minVramMB -and [int]$h.freeVramMB -lt [int]$t.minVramMB) { return $false }
  return $true
}
function Usage-Group($t) {
  if ($t.type -eq 'adapt') { return 'adapt-'+$t.engine+'-'+$t.ext }
  if ($t.type -eq 'tool') { return 'tool-'+$t.tool }
  if ($t.type) { return "$($t.type)" }
  'codex'
}
function Read-Performance($name) {
  $file=Join-Path $MasterRoot "performance-$name.json"
  if ([IO.File]::Exists($file)) { try { return Read-Json $file } catch {} }
  [pscustomobject]@{}
}
function Add-Performance($name,$t,$start,$ok) {
  $file=Join-Path $MasterRoot "performance-$name.json"
  $lock=Open-Slot "$file.lock"
  if (!$lock) { return }
  try {
    $stats=Read-Performance $name
    $key=Usage-Group $t
    $previous=$stats.$key
    $n=[int]$previous.samples;$fail=[int]$previous.failures
    $avg=[double]$previous.mean
    if ($ok) {
      $duration=[math]::Max(0.1,((Get-Date)-$start).TotalSeconds)
      $avg=if ($n) { .7*$avg+.3*$duration } else { $duration }
      $n++; $fail=0
    } else { $fail++ }
    $stats|Add-Member -NotePropertyName $key -NotePropertyValue @{samples=$n;mean=[math]::Round($avg,2);failures=$fail;utc=[datetime]::UtcNow.ToString('o')} -Force
    Save-Record $file $stats
    $script:perf[$name]=$stats
  } catch { Write-Warning "无法保存性能记录 $name" } finally { $lock.Dispose() }
}
function Lane-Cost($lane,$t) {
  $h=$lane.apps
  $key=Usage-Group $t
  $history=$script:perf[$lane.name].$key
  $score=0.25*[double]$h.cpu+0.15*[double]$h.memory
  if ($t.type -in 'comfy','ae' -or $t.engine -in 'blender','3dsmax','3dsmaxbatch','premiere') {
    $score+=0.45*[double]$h.gpu
    if ($h.vramMB) { $score+=30*(1-[double]$h.freeVramMB/$h.vramMB) }
  }
  if ($history.samples) { $score+=[math]::Min(35,6*[math]::Log([math]::Max(1,[double]$history.mean)/10)) }
  if ($history.failures) { $score+=80 }
  [math]::Round($score,1)
}
