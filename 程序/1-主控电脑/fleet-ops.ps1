# Durable run control, worker receipts and media checks. All writes stay under the configured roots.
function Save-Record($path,$data) {
  $tmp="$path.$PID.$([guid]::NewGuid().ToString('N')).tmp"
  Write-Json $data $tmp
  try {
    for ($i=0;$i -lt 5;$i++) {
      try {
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($tmp,$path,[NullString]::Value) } else { [IO.File]::Move($tmp,$path) }
        return
      } catch [IO.IOException] { if ($i -eq 4) { throw }; Start-Sleep -Milliseconds 100 }
    }
  } finally { [IO.File]::Delete($tmp) }
}
function Node-Reply($node,$argsLine) {
  $r=Invoke-Node $node $argsLine 25
  if ($r.TimedOut -or $r.ExitCode -or $r.Out -notmatch 'FLEET2 ([A-Za-z0-9+/=]+)') { throw "工位无有效应答 $($node.name)，请检查连接和部署版本" }
  $reply=$Utf8.GetString([Convert]::FromBase64String($Matches[1])) | ConvertFrom-Json
  if (!(Is-Local $node) -and $node.computer -and $reply.host -ne $node.computer) { throw "工位身份不匹配 $($node.name)" }
  $reply
}
function Get-Health($node) {
  $cache=Join-Path $MasterRoot "health-$($node.name).json"
  if ($Command -notin 'health','_sample' -and [IO.File]::Exists($cache) -and ([datetime]::UtcNow-[IO.File]::GetLastWriteTimeUtc($cache)).TotalSeconds -lt 55) { return Read-Json $cache }
  try { $h=Node-Reply $node '-Mode health' }
  catch { $h=[pscustomobject]@{error=$_.Exception.Message} }
  $h|Add-Member -NotePropertyName sampled -NotePropertyValue ([datetime]::UtcNow.ToString('o')) -Force
  Save-Record $cache $h
  $h
}
function Read-Stations($workers,$probe) {
  $stats=@{}; $probes=@{}
  [void][IO.Directory]::CreateDirectory($MasterRoot)
  foreach ($w in $workers) {
    if ($probe[$w.name] -ne 'ssh') { continue }
    $cache=Join-Path $MasterRoot "health-$($w.name).json"
    if ($Command -ne 'health' -and [IO.File]::Exists($cache) -and ([datetime]::UtcNow-[IO.File]::GetLastWriteTimeUtc($cache)).TotalSeconds -lt 55) { continue }
    $probes[$w.name]=Start-FleetJob '_sample' $w.name 1 ''
  }
  if ($probes.Count) { $null=Wait-Job -Job @($probes.Values) -Timeout 38 }
  foreach ($w in $workers) {
    $job=$probes[$w.name]
    if ($job) {
      try {
        $h=Receive-Job -Job $job -ErrorAction SilentlyContinue|Select-Object -Last 1
        if (!$h -or !$h.sampled) { $h=[pscustomobject]@{error='检测超时或未收到软件清单';sampled=[datetime]::UtcNow.ToString('o')} }
      } finally { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
    } else { $h=if ($probe[$w.name] -eq 'ssh') { Get-Health $w } else { [pscustomobject]@{error='离线';sampled=[datetime]::UtcNow.ToString('o')} } }
    if ($h.comfy -eq 'start' -and (Is-Cooling $w.name 'comfy')) { $h.comfy='cooldown' }
    $stats[$w.name]=$h|Select-Object sampled,cpu,gpu,memory,vram,disk,temp,aeVersion,codex,comfy,ffmpeg,tools,engines,cpuName,cores,ramMB,freeRamMB,gpuName,vramMB,freeVramMB,comfyFound,fonts,aePlugins,customNodes,checkpoints,appError,error,@{N='ae';E={[bool]$_.ae}}
  }
  $stats
}
function Publish-Stations($stats,$workers) {
  foreach ($w in $workers) {
    $h=$stats[$w.name]
    $h | Add-Member -NotePropertyName aeIssue -NotePropertyValue (Station-Issue $w $h 'ae') -Force
    $h | Add-Member -NotePropertyName aiIssue -NotePropertyValue (Station-Issue $w $h 'codex') -Force
  }
  $folder=Queue-Path
  [void][IO.Directory]::CreateDirectory($folder)
  Save-Record (Join-Path $folder 'stations.snapshot') $stats
}
# Enroll only old, registered workstations when the operator opens the actual master panel.
# Subsequent releases are installed by the existing local IP-report task, without SSH.
function Update-Digest($path) {
  $sha=[Security.Cryptography.SHA256]::Create()
  try { [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($path))).Replace('-','') }
  finally { $sha.Dispose() }
}
function Enable-StationUpdates($n,$setup) {
  $root=(Node-Root $n).Replace('\','/').TrimEnd('/')
  if ($root -notmatch '^[A-Z]:/[A-Z0-9_/-]+$' -or $n.computer -notmatch '^[a-z0-9_-]+$' -or $n.user -notmatch '^[a-z0-9_.-]+$') { throw '请核对工作机目录和账号' }
  $sha=Update-Digest $setup
  $opts="-p $(Node-Port $n) $(Ssh-Opts $n) $(Node-Target $n) "
  $identity=Invoke-Exe 'ssh' ($opts+'hostname') 22
  if ($identity.TimedOut -or $identity.ExitCode -or $identity.Out.Trim() -ne $n.computer) { throw 'SSH 身份核对失败，等待下次检查' }
  Send-File $n $setup 'bin/heartbeat.next.ps1' 45
  $cmd="powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $root/bin/heartbeat.next.ps1 -Install -Root $root -Computer $($n.computer) -Account $($n.user) -ExpectedHash $sha"
  $r=Invoke-Exe 'ssh' ($opts+(Q $cmd)) 35
  if ($r.TimedOut -or $r.ExitCode -or $r.Out -notmatch 'FLEET_AUTO_READY') { throw '初始化失败，请核对原来的 IP 上报任务及目录' }
}
function Register-StationUpdates {
  if (!$Cfg.master.computer -or $env:COMPUTERNAME -ne $Cfg.master.computer -or $env:USERNAME -ne $Cfg.master.user -or ![IO.File]::Exists($KeyPath)) { return }
  $base=Split-Path $KitDir -Parent
  $setup=Join-Path $base '2-子机器\heartbeat.ps1'
  if (![IO.File]::Exists("$base\_updates\latest.json") -or ![IO.File]::Exists($setup)) { return }
  $gate=Open-Slot "$MasterRoot\update-enroll.lock"
  if (!$gate) { return }
  try {
    $entries=Read-Registry
    $nodes=@(All-Nodes|Where-Object { !(Is-Local $_) -and (Is-Enabled $_) })
    $probe=Probe-States $nodes
    $report=@{}
    foreach ($n in $nodes) {
      $e=Match-Registry $n $entries
      if ($e.update.agent -ge 1) { continue }
      if (!$e -or !$n.computer -or $n.computer -ne $e.computer -or $n.user -ne $e.user) { $report[$n.name]='等待正确的工位登记';continue }
      if ($probe[$n.name] -ne 'ssh') { $report[$n.name]='离线，等待接入';continue }
      try {
        Enable-StationUpdates $n $setup
        $report[$n.name]='已接入，等待首次回报'
      } catch { $report[$n.name]=($_.Exception.Message -split '[\r\n]')[0] }
    }
    Save-Record "$MasterRoot\update-enrollment.json" $report
  } finally { $gate.Dispose() }
}
function Cmd-Health {
  $workers=@(Active-Workers)
  $stats=Read-Stations $workers (Probe-States $workers)
  Publish-Stations $stats $workers
  if ($Action -eq 'enroll' -or $Config -eq (Join-Path $KitDir 'fleet.config.json')) { Register-StationUpdates }
}
function Is-Cooling($name,$kind) {
  $path=Join-Path $MasterRoot "$kind-$name.json"
  if (![IO.File]::Exists($path)) { return $false }
  try { return ([long](Read-Json $path).until -gt [datetime]::UtcNow.Ticks) } catch { return $true }
}
function Record-Fault($name,$reason) {
  $f=Join-Path $MasterRoot "fault-$name.json"
  if (!$reason) { [IO.File]::Delete($f); return }
  if ($reason -match 'ComfyUI 启动失败|ComfyUI 启动超时') {
    Save-Record (Join-Path $MasterRoot "comfy-$name.json") @{until=[datetime]::UtcNow.AddMinutes(2).Ticks;reason=$reason}
    return
  }
  if ($reason -match '额度或频率受限') {
    Save-Record (Join-Path $MasterRoot "quota-$name.json") @{until=[datetime]::UtcNow.AddMinutes(30).Ticks;reason=$reason}
    return
  }
  if ($reason -match '任务受阻|预算|适配|FFmpeg|ComfyUI|本地程序|AE 输出模块失败|备用编码|AE version required|AE reports missing dependencies|交付项|验收|输出为空|视频文件不完整|Missing (font|plug-in|footage)') { return }
  $n=1
  if (Test-Path -LiteralPath $f) { $n+=[int](Read-Json $f).count }
  $delay=if ($n -ge 2) { 300 } else { 20 }
  Save-Record $f @{count=$n;until=[datetime]::UtcNow.AddSeconds($delay).Ticks;reason=$reason}
}
function Station-Issue($w,$h,$type) {
  if (!$h -or $h.error) { return '连接或版本异常' }
  if (Is-Cooling $w.name 'fault') { return '故障隔离' }
  $min=if ($null -ne $Cfg.minFreeMB) { [int]$Cfg.minFreeMB } else { 2048 }
  if ($h.disk -lt $min -or $h.temp -lt [Math]::Min(1024,$min)) { return '工作盘或临时盘空间不足' }
  if ($type -eq 'app') { return $h.appError }
  if ($type -eq 'ae') {
    if (!$h.ae) { return '缺少 AE' }
  } else {
    if (Is-Cooling $w.name 'quota') { return 'AI 额度冷却' }
    if (!$h.codex) { return '缺少 Codex' }
  }
}
function Test-Capacity($path,$bytes) {
  $disk=[IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($path)))
  if ($disk.AvailableFreeSpace -lt ($bytes+256MB)) { throw "空间不足 $($disk.Name)" }
}
function Check-TransferSpace($node,$file) {
  $h=Get-Health $node
  $bytes=(Get-Item -LiteralPath $file).Length
  if (!$h -or $h.error -or [long]$h.disk*1MB -lt 2*$bytes+256MB) { throw "工位空间不足或无法检测 $($node.name)" }
}
function Fetch-Result($node,$remote,$path,[long]$length=-1,$hash='') {
  for ($i=1;$i -le 3;$i++) {
    try {
      if (!(Receive-File $node $remote "$path.part")) { throw '工位文件暂时不可读' }
      $stream=[IO.File]::OpenRead("$path.part")
      try {
        if ($length -ge 0 -and $length -ne $stream.Length) { throw '文件长度不一致' }
        if ($hash -and [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($stream)) -ne $hash) { throw 'SHA-256 不一致' }
      } finally { $stream.Dispose() }
      Move-Item -LiteralPath "$path.part" -Destination $path -Force
      return
    } catch {
      if ($i -eq 3) { throw "仅回传失败 $remote $($_.Exception.Message)" }
      Start-Sleep -Seconds (2*$i)
    }
  }
}
function Worker-Tick($node,$td,$job) {
  $control=Join-Path $td 'control.json'
  if (Test-Path -LiteralPath $control) {
    $request=Read-Json $control
    if ($request.action -in 'cancel','pause','move') { Send-File $node $control "inbox/$job.stop" }
  }
}
function Invoke-Tracked($node,$td,$job,$mode,$timeout,$tick) {
  $receipt=Join-Path $td "$job.sent"
  if (![IO.File]::Exists($receipt)) {
    $st=Get-TaskState $td
    $limit=[long]$st.remaining
    Write-Utf8 $receipt (Now)
    $r=Invoke-Node $node "-Mode $mode -RunId $RunId -JobId $job -LimitSec $timeout -Budget $limit" ($timeout+120) $tick
    Write-Utf8 (Join-Path $td "$job.node.txt") ($r.Out+[Environment]::NewLine+$r.Err)
    if (!$r.TimedOut -and $r.ExitCode -eq 0) { return }
  }
  # Never assign a new attempt based on an SSH timeout alone.
  $probe=$null
  $expires=(Get-Date).AddSeconds($timeout+120)
  for ($i=0;$i -lt 40;$i++) {
    try {
      Worker-Tick $node $td $job
      $probe=Node-Reply $node "-Mode inspect -JobId $job"
      if ($probe.state -eq 'finished') { return }
      if ($probe.state -eq 'reattach' -and $mode -eq 'app') {
        Set-TaskState $td @{stage='重新连接原 ComfyUI 任务，等待结果'}
        $res=Invoke-Node $node "-Mode collect -RunId $RunId -JobId $job -LimitSec $timeout" ($timeout+120) $tick
        if (!$res.TimedOut -and $res.ExitCode -eq 0) { return }
      }
      if ($probe.state -in 'absent','interrupted') { break }
      if ($probe.state -eq 'running' -and (Get-Date) -lt $expires) { $i=-1 }
      $hint=if ($probe.state -eq 'running') { '原工位仍在执行，等待回执' } else { '原进程状态待核实' }
    } catch { $hint='连接中断，核对原工位，暂不重派' }
    Set-TaskState $td @{stage=$hint}
    Start-Sleep -Seconds 15
  }
  if ($probe.state -in 'absent','interrupted') { throw "工位已确认中断 $($probe.state)" }
  throw '待核实：无法确认原进程是否结束，已阻止重复执行'
}
function Read-Usage($node,$td,$job) {
  $path=Join-Path $td "$job.tokens"
  if (Receive-File $node "outbox/$job.tokens" $path 15) {
    $count=[long][IO.File]::ReadAllText($path)
    $spent=[long]0
    foreach ($f in Get-ChildItem -LiteralPath $td -Filter '*.tokens') { $spent+=[long][IO.File]::ReadAllText($f.FullName) }
    Set-TaskState $td @{tokens=$spent;unmetered=$false}
    if ($count -le 0 -and (Get-TaskState $td).remaining -gt 0) { Set-TaskState $td @{unmetered=$true} }
  } elseif ((Get-TaskState $td).remaining -gt 0) { Set-TaskState $td @{unmetered=$true} }
  $fail=Join-Path $td "$job.failure"
  if (Receive-File $node "outbox/$job.failure" $fail 10) {
    $msg=[IO.File]::ReadAllText($fail)
    if ($msg -match 'TOKEN_BUDGET') { Set-TaskState $td @{noRetry=$true}; throw '达到项目 Token 预算' }
    throw $msg
  }
}
function Media-Tool {
  if ($Cfg.ffmpegPath -and (Test-Path -LiteralPath $Cfg.ffmpegPath -PathType Leaf)) { return $Cfg.ffmpegPath }
  $local=Join-Path $MasterRoot 'ffmpeg.exe'
  if ([IO.File]::Exists($local)) { return $local }
  $exe=Get-Command 'ffmpeg.exe' -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
  if ($exe) { return $exe.Source }
  $exe=Get-ChildItem -Path "$env:APPDATA\Python\Python*\site-packages\imageio_ffmpeg\binaries\ffmpeg*.exe","$env:LOCALAPPDATA\Programs\Python\Python*\Lib\site-packages\imageio_ffmpeg\binaries\ffmpeg*.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($exe) { return $exe.FullName }
  throw '主控未找到 FFmpeg，请在配置中指定 ffmpegPath'
}
function Test-Video($file,$t,$td) {
  $ff=Media-Tool
  $options='-nostdin -hide_banner -xerror -progress pipe:1 -i '+(Q $file)+' -map 0:v:0 -an -vf blackdetect=d=0.5:pic_th=0.98:pix_th=0.10 '
  $r=Invoke-Exe $ff ($options+'-fps_mode passthrough -f null -') 3600
  if ($r.ExitCode -and $r.Err -match "Unrecognized option 'fps_mode'") { $r=Invoke-Exe $ff ($options+'-vsync 0 -f null -') 3600 }
  Write-Utf8 (Join-Path $td 'decode.log') $r.Err
  if ($r.ExitCode -or $r.TimedOut -or $r.Out -notmatch 'progress=end') { throw '视频验收未通过：无法完整解码' }
  $frames=[int]([regex]::Matches($r.Out,'(?m)^frame=(\d+)')|Select-Object -Last 1).Groups[1].Value
  $seconds=[long]([regex]::Matches($r.Out,'(?m)^out_time_us=(\d+)')|Select-Object -Last 1).Groups[1].Value / 1000000
  if ($r.Err -notmatch 'Video: [^\r\n]*?\b(\d{2,5})x(\d{2,5})\b') { throw '视频验收未通过：分辨率未知' }
  $size="$($Matches[1])x$($Matches[2])"
  $black=@([regex]::Matches($r.Err,'black_start:[^\r\n]+')|ForEach-Object { $_.Value })
  Save-Record (Join-Path $td 'media.json') @{size=$size; frames=$frames; seconds=$seconds; black=$black}
  if ($frames -lt 1 -or $seconds -le 0 -or ($t.frames -and [int]$t.frames -ne $frames) -or ($t.size -and $size -ne $t.size) -or ($t.seconds -and [math]::Abs($seconds-[double]$t.seconds) -gt 0.05)) { throw "视频验收规格不符：$size · $frames 帧 · $seconds 秒" }
  if ($black.Count -and !$t.allowBlack) { throw "视频验收发现连续黑场，请复核 $($black[0])" }
  return "$size · $frames 帧 · $seconds 秒"
}
function Encode-Mp4($avi,$td,$source) {
  $path=[IO.Path]::ChangeExtension($avi,'mp4')
  $tmp="$path.part.mp4"
  $ff=Media-Tool
  Test-Capacity $td 256MB
  $cmd='-nostdin -y -hide_banner -xerror -i '+(Q $avi)+' -map 0:v:0 -map 0:a:0? -c:v libx264 -crf 17 -pix_fmt yuv420p -c:a aac -b:a 192k -movflags +faststart '+(Q $tmp)
  $r=Invoke-Exe $ff $cmd 3600
  Write-Utf8 "$td\encode.log" $r.Err
  if ($r.TimedOut -or $r.ExitCode -or ![IO.File]::Exists($tmp)) { throw '备用编码失败，保留无损 AVI，请检查 FFmpeg 和 encode.log' }
  $source|Add-Member -NotePropertyName allowBlack -NotePropertyValue ($source.black.Count -gt 0) -Force
  $null=Test-Video $tmp $source $td
  Move-Item -LiteralPath $tmp -Destination $path -Force
  return $path
}
function Check-Outputs($t,$td) {
  if (!$t.outputs) { return }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip=Join-Path $td 'files.zip'
  if (!(Test-Path -LiteralPath $zip)) { throw '缺少交付项：未返回文件包' }
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try {
    $paths=@($archive.Entries|Where-Object { $_.Length -gt 0 }|ForEach-Object { $_.FullName.Replace('\','/') })
    $missing=@($t.outputs|Where-Object { $paths -notcontains $_.Replace('\','/') })
    if ($missing.Count) { throw "缺少交付项 $($missing -join '、')" }
  } finally { $archive.Dispose() }
}

function Update-Daily {
  if (!(Test-Path -LiteralPath "$MasterRoot\runs" -PathType Container)) { [void][IO.Directory]::CreateDirectory("$MasterRoot\daily");return }
  $folder=Join-Path $MasterRoot 'daily'
  [void][IO.Directory]::CreateDirectory($folder)
  $lock=Open-Slot (Join-Path $folder 'update.lock')
  if (!$lock) { return }
  try {
    $days=@{}
    $faults=@{}
    foreach ($log in Get-ChildItem -Path "$MasterRoot\runs\*\tasks\*\errors.log" -File) {
      foreach ($line in Get-Content -LiteralPath $log.FullName -Encoding UTF8) {
        if ($line -match '^(\d{4}-\d\d-\d\d) \d\d:\d\d:\d\d (\S+) · ') {
          $date=$Matches[1]; $station=$Matches[2]
          if (!$faults[$date]) { $faults[$date]=@{} }
          if (!$days.ContainsKey($date)) { $days[$date]=@() }
          $faults[$date][$station]++
        }
      }
    }
    foreach ($f in Get-ChildItem -Path "$MasterRoot\runs\*\tasks\*\state.json" -File) {
      $s=Get-TaskState $f.DirectoryName
      if (!$s.finished) { continue }
      $day=$s.finished.Substring(0,10)
      if (!$days[$day]) { $days[$day]=@() }
      $issue=$s.state -ne 'done' -or ($s.verdict -and $s.verdict -notin 'PASS','NOT_REVIEWED')
      $days[$day]+=[pscustomobject]@{batch=$f.Directory.Parent.Parent.Name;id=$s.id;title=$s.title;worker=$(if ($s.worker) { $s.worker } else { '未派出' });state=$s.state;issue=$issue;attempt=$s.attempt;tokens=[long]$s.tokens;reason=(@($s.error,$s.lastError,$s.verdict)|Where-Object {$_}) -join ' / '}
    }
    foreach ($day in $days.Keys) {
      $all=$days[$day]
      $text=@("# $day 工作日报","","总计 $($all.Count) 项，需处理 $(@($all|Where-Object issue).Count) 项，已报告 Token $(($all|Measure-Object tokens -Sum).Sum)","")
      foreach ($g in $all | Group-Object worker) { $text+="* $($g.Name)  $($g.Count) 项，需处理 $(@($g.Group|Where-Object issue).Count) 项" }
      if ($faults[$day]) {
        $text+=''; $text+='## 工位异常（含已恢复）'
        foreach ($n in $faults[$day].Keys) { $text+="* $n  $($faults[$day][$n]) 次" }
      }
      $text+=''; $text+='## 任务明细'
      foreach ($r in $all) { $text+="* $($r.batch) / $($r.id) $($r.title) · $($r.worker) · $($r.state) · $($r.attempt) 次 · $($r.reason)" }
      Write-Utf8 "$folder\$day.md" ($text -join [Environment]::NewLine)
    }
  } finally { $lock.Dispose() }
}
function Start-Existing($id) {
  if ($id -notmatch '^\d{8}-\d{6}-\d{3}$') { throw '批次编号无效' }
  $d=Run-Dir $id
  $conf=Join-Path $d 'run.config.json'
  $log=Join-Path $d "restart-$([guid]::NewGuid().ToString('N')).log"
  Start-Process powershell.exe -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err" -ArgumentList (
    '-NoProfile -ExecutionPolicy Bypass -File '+(Q (Join-Path $KitDir 'fleet.ps1'))+" _run -RunId $id -Config "+(Q $conf)) | Out-Null
}
function Recover-Runs {
  foreach ($d in Get-ChildItem -LiteralPath "$MasterRoot\runs" -Directory -ErrorAction SilentlyContinue) {
    try {
      $run=Read-Json "$($d.FullName)\run.json"
      if ($run.protocol -ne 2 -or $run.finished -or $run.state -notin 'starting','running') { continue }
      $lock=Open-Slot "$($d.FullName)\coordinator.lock"
      if ($lock) { $lock.Dispose(); Start-Existing $d.Name; Write-Host "恢复 $($d.Name)" }
    } catch { Write-Warning $_.Exception.Message }
  }
  Update-Daily
}
function Request-Control {
  if ($RunId -notmatch '^\d{8}-\d{6}-\d{3}$' -or $Action -notin 'retry','resume','move','pause','cancel','top','down','failed') { throw '无效操作' }
  $dir=Run-Dir $RunId
  $run=Read-Json "$dir\run.json"
  if ($run.protocol -ne 2) { throw '旧版批次不支持此操作' }
  if ($Action -eq 'move' -and $Worker -notin @(Active-Workers|ForEach-Object { $_.name })) { throw '请选启用的目标工位' }
  $changed=0
  foreach ($t in Run-Tasks) {
    if ($Action -ne 'failed' -and $Tasks -ne $t.id) { continue }
    $td=Task-Dir $t; $s=Get-TaskState $td
    if (!$s) { continue }
    $op=$Action
    if ($op -eq 'failed') { if ($s.state -eq 'cancelled') { continue }; $op='retry' }
    if ($op -eq 'retry' -and $s.state -notin 'failed','timeout','cancelled') { continue }
    if ($op -eq 'resume' -and $s.state -ne 'paused') { continue }
    if ($op -in 'top','down' -and $s.state -notin 'queued','paused') { continue }
    if ($op -in 'pause','cancel','move' -and $s.state -notin 'queued','paused','running') { continue }
    if ($op -eq 'move' -and $Worker -eq $s.worker) { continue }
    Save-Record "$td\control.json" @{action=$op;target=$Worker; time=(Now)}
    $changed++
  }
  if (!$changed) { throw '没有符合当前操作的任务，请刷新状态' }
  $lock=Open-Slot "$dir\coordinator.lock"
  if ($lock) { $lock.Dispose(); Start-Existing $RunId }
  Write-Host "OK $changed"
}
function Apply-Control($td,$s) {
  $file=Join-Path $td 'control.json'
  if (![IO.File]::Exists($file)) { return }
  $req=Read-Json $file
  $fields=@{error='';finished='';stage='等待派工';state='queued';worker='';noRetry=$false}
  switch ($req.action) {
    'top' { $fields=@{priority=1000} }
    'down' { $fields=@{priority=-1000} }
    'pause' { $fields.state='paused'; $fields.stage='已暂停，继续时从本项开始' }
    'cancel' { $fields.state='cancelled'; $fields.finished=Now; $fields.stage='已取消' }
    'move' { $fields.target=$req.target; $fields.pinned=$req.target; $fields.stage="指定转移到 $($req.target)" }
    'retry' {
      $fields.extra=[int]$s.attempt; $fields.recoveries=0; $fields.tried=@()
      $fields.target=''
      if ($s.fetchOnly -or $s.uncertain) { $fields.reconcile=$true; $fields.worker=$s.worker; $fields.stage='核对原任务并补传' }
    }
  }
  if ($req.action -in 'pause','move','cancel' -and $s.state -eq 'retry' -and !$s.uncertain) { $fields.extra=[int]$s.extra+1 }
  if ($req.action -in 'pause','move','cancel' -and ($s.uncertain -or $s.fetchOnly)) {
    Set-TaskState $td @{state='failed';error='原任务待核实或待补传，阻止转派。请恢复连接后重试核实';finished=(Now)}
  } elseif ($s.state -ne 'done') { Set-TaskState $td $fields }
  [IO.File]::Delete($file)
}

# Wait on the master's local run record. A timed wake-up covers missed file events.
function Wait-Run {
  if ($RunId -notmatch '^\d{8}-\d{6}(-\d{3})?$') { throw '请指定批次编号' }
  $dir=Run-Dir $RunId
  $watch=[IO.FileSystemWatcher]::new($dir,'finished.signal')
  try {
    $watch.EnableRaisingEvents=$true
    $until=(Get-Date).AddHours(24)
    do {
      $run=Read-Json "$dir\run.json"
      if ($run.finished) {
        Cmd-Status
        if ($run.state -ne 'done') { throw "该批仍有需处理项 $($run.error)" }
        return
      }
      $null=$watch.WaitForChanged([IO.WatcherChangeTypes]::All,60000)
    } until ((Get-Date) -ge $until)
    throw '等待已达 24 小时，任务未取消。请查看队列。'
  } finally { $watch.Dispose() }
}
