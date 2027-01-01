# Shared by fleet.ps1 and its background jobs. Master alone assigns each slot.
function Queue-Path {
  if ($Cfg.queueDir) { return $Cfg.queueDir }
  Join-Path (Split-Path $KitDir -Parent) '_queue'
}
function Publish-Queue($run, $tasks) {
  # Only operational fields go to the share. Keep prompts, files and logs on the master.
  try {
    $dir = Run-Dir $run.runId
    $rows = foreach ($t in $tasks) {
      $st = Get-TaskState (Join-Path $dir "tasks\$($t.id)")
      $state = if ($st) { $st.state } else { 'queued' }
      $errorText = if ($st.error) { $st.error } elseif ($st.applyError) { $st.applyError } else { $st.lastError }
      if ($run.state -eq 'error' -and $state -in 'queued','running','reviewing','review-wait') { $state = 'failed'; $errorText = $run.error }
      if ($errorText) {
        $errorText = "$errorText" -replace 'AE stalled: log and output stopped growing','AE 卡住，日志和输出长时间无变化' -replace 'Empty or truncated AE output','输出为空或被截断' -replace 'Incomplete movie data','视频文件不完整' -replace 'aerender.exe missing. Set AERENDER_PATH on this worker.','找不到 AE 渲染器，请检查安装路径' -replace 'AE render timeout','AE 渲染超时' -replace 'SSH disconnected','SSH 连接中断' -replace 'Missing font:','未安装字体' -replace 'Missing plug-in:','未安装插件' -replace 'Missing footage:','找不到素材' -replace 'AE version required:','需要 AE 版本' -replace 'AE reports missing dependencies','AE 报告素材、字体或效果缺失'
        $errorText = ("$errorText" -replace '\s+',' ').Trim(); $errorText=$errorText.Substring(0,[Math]::Min(240,$errorText.Length))
      }
      [pscustomobject]@{ id=$t.id; title=$t.title; type=$t.type; state=$state; worker=$st.worker; slot=$st.slot; attempt=$st.attempt; stage=$st.stage; error=$errorText; verdict=$st.verdict; started=$st.started; finished=$st.finished; lastWorker=$st.lastWorker; tokens=$st.tokens; priority=$st.priority; target=$st.target }
    }
    $brief=@{}
    foreach ($name in $script:stationStats.Keys) { $brief[$name]=$script:stationStats[$name]|Select-Object -Property * -ExcludeProperty engines }
    $board = [pscustomobject]@{ protocol=$run.protocol; runId=$run.runId; state=$run.state;project=$run.project;maxAttempts=$run.maxAttempts;tokenBudget=$run.tokenBudget;stations=$brief; utc=[datetime]::UtcNow.ToString('o'); error=$run.error; offline=$run.offline; tasks=@($rows) }
    $folder = Queue-Path
    [void][IO.Directory]::CreateDirectory($folder)
    $file = Join-Path $folder "$($run.runId).json"
    $tmp = "$file.$PID.tmp"
    Write-Json $board $tmp
    if ([IO.File]::Exists($file)) { [IO.File]::Replace($tmp,$file,[NullString]::Value) } else { [IO.File]::Move($tmp,$file) }
  } catch {
    if (!$script:QueueWarning) { Write-Warning "Cannot publish queue: $($_.Exception.Message)"; $script:QueueWarning=$true }
  }
}

function New-AePackage($t, $td) {
  $path = Join-Path $td 'project.zip'
  if (!(Test-Path -LiteralPath $path)) {
    if (Test-Path -LiteralPath "$path.part") { [IO.File]::Delete("$path.part") }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $project = Get-Item -LiteralPath $t.project
    $base = $project.DirectoryName
    Test-Capacity $td $project.Length
    foreach ($media in $t.media) {
      $local=[IO.Path]::GetFullPath((Join-Path $base $media))
      if ($media -notmatch '^(Footage|\(Footage\))[\\/]' -or !$local.StartsWith($base.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or ![IO.File]::Exists($local)) { throw "缺少交付项素材 $media" }
    }
    $archive = [IO.Compression.ZipFile]::Open("$path.part",'Create')
    try {
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$project.FullName,$project.Name,'NoCompression')
      foreach ($name in 'Footage','(Footage)') {
        $folder = Join-Path $base $name
        if (!(Test-Path -LiteralPath $folder -PathType Container)) { continue }
        $pending = New-Object Collections.Stack
        $pending.Push((Get-Item -LiteralPath $folder))
        while ($pending.Count) {
          $item = $pending.Pop()
          if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked media folder or file not supported: $($item.Name)" }
          if ($item.PSIsContainer) { foreach ($child in Get-ChildItem -LiteralPath $item.FullName -Force) { $pending.Push($child) } }
          else {
            $rel = $item.FullName.Substring($base.Length).TrimStart('\').Replace('\','/')
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$item.FullName,$rel,'NoCompression')
          }
        }
      }
    } finally { $archive.Dispose() }
    [IO.File]::Move("$path.part",$path)
  }
  $limit = 60 * [int]$Cfg.taskTimeoutMinutes
  $stall = if ($Cfg.aeStallMinutes) { 60 * [Math]::Max(1,[int]$Cfg.aeStallMinutes) } else { 900 }
  $backup=[bool](Get-TaskState $td).useAvi
  $ext=if ($backup) { 'avi' } else { $t.ext }
  $template=if ($backup) { '无损' } else { $t.template }
  Write-Json @{project=[IO.Path]::GetFileName($t.project); comp=$t.comp; ext=$ext; template=$template; backupMp4=$backup; aeVersion=$t.aeVersion; fonts=$t.fonts; plugins=$t.plugins; media=$t.media; frames=$t.frames; limit=$limit; stall=$stall} (Join-Path $td 'ae.json')
}

function Invoke-AeTask($t,$td,$node,$job) {
  if (![IO.File]::Exists("$td\$job.sent")) {
    Set-TaskState $td @{stage='打包工程和素材'}
    New-AePackage $t $td
    if ((Read-Json "$td\ae.json").backupMp4) {
      $estimate=[long]0
      if ($t.frames -and $t.size -match '^(\d+)x(\d+)$') { $estimate=4L*[long]$Matches[1]*[long]$Matches[2]*[long]$t.frames }
      Test-Capacity $td ($estimate+2GB)
      if ([long](Get-Health $node).disk*1MB -lt $estimate+2GB) { throw '无损中间文件预计超出工作盘空间' }
      Set-TaskState $td @{stage='准备无损 AVI 备用导出'}
    }
    Check-TransferSpace $node "$td\project.zip"
    Set-TaskState $td @{stage='上传工程'}
    Send-File $node "$td\project.zip" "inbox/$job.zip"
    Send-File $node "$td\ae.json" "inbox/$job.ae.json"
    Set-TaskState $td @{stage='启动后台 AE'}
  }
  $tick = {
    Worker-Tick $node $td $job
    if (Receive-File $node "outbox/$job.progress.json" "$td\progress.json" 10) {
      $msg = (Read-Json "$td\progress.json").message
      if ($msg) { Set-TaskState $td @{stage=$msg} }
    }
  }
  Invoke-Tracked $node $td $job 'ae' (60*[int]$Cfg.taskTimeoutMinutes) $tick
  Fetch-Result $node "outbox/$job.status.json" "$td\$job.status.json"
  $ws=Read-Json "$td\$job.status.json"
  $null=Receive-File $node "outbox/$job.log.txt" "$td\$job.log.txt" 15
  $backup=[bool](Read-Json "$td\ae.json").backupMp4
  if ($ws.error -eq 'AE_OUTPUT_FAILED') {
    if (!$backup -and $t.ext -eq 'mp4' -and $t.mp4Fallback -eq $true) {
      Set-TaskState $td @{useAvi=$true}
      throw 'AE 输出模块失败，下一次尝试改用无损 AVI 转 MP4'
    }
    throw 'AE 输出模块失败，请检查模板、编码器和可用空间'
  }
  if ($ws.error -like '*Unable to confirm process exit*') { throw '待核实：原工位进程无法确认停止' }
  if ($ws.error) { throw "$($ws.error)" }
  if ($ws.jobId -ne $job -or $ws.exitCode -ne 0 -or !$ws.sha256 -or $ws.bytes -lt 12) { throw 'AE 回执不完整' }
  Set-TaskState $td @{stage='回传视频并校验';fetchOnly=$true}
  $suffix=if ($backup) { 'avi' } else { $t.ext }
  $render=Join-Path $td "$($t.id).$suffix" 
  $validLocal=$false
  if ([IO.File]::Exists($render) -and (Get-Item -LiteralPath $render).Length -eq $ws.bytes) {
    $stream=[IO.File]::OpenRead($render)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $validLocal=[BitConverter]::ToString($sha.ComputeHash($stream)) -eq $ws.sha256 }
    finally { $sha.Dispose(); $stream.Dispose() }
  }
  if (!$validLocal) {
    Test-Capacity $td $ws.bytes
    Fetch-Result $node "outbox/$job.$suffix" $render $ws.bytes $ws.sha256
  }
  Set-TaskState $td @{stage='全片解码和规格检查';output=$render}
  try {
    $details=Test-Video $render $t $td
    if ($backup) {
      $source=Read-Json "$td\media.json"
      Save-Record "$td\avi.json" $source
      Set-TaskState $td @{stage='主控正在将无损 AVI 编码为 MP4'}
      $render=Encode-Mp4 $render $td $source
      $details="备用编码 · $details"
      Set-TaskState $td @{output=$render}
    }
  }
  catch { Set-TaskState $td @{noRetry=$true}; throw }
  Write-Utf8 "$td\result.md" "AE · $($t.title) · $($t.comp) · $Worker  $render  ($details, SHA256 OK)"
  Set-TaskState $td @{state='done'; stage=$details; finished=(Now); fetchOnly=$false; filesChanged=1}
}

function Open-Slot($path) {
  try { [IO.File]::Open($path,'OpenOrCreate','ReadWrite','None') }
  catch [IO.IOException] { if (($_.Exception.HResult -band 65535) -notin 32,33) { throw } }
}
function Start-Dispatch($run,$tasks,$workers) {
  $failedAdapt=@{}; $running=@{}; $script:stationStats=@{}; $script:perf=@{}
  foreach ($w in $workers) { $script:perf[$w.name]=Read-Performance $w.name }
  $probed=[datetime]::MinValue; $emptySince=$null
  $dir=Run-Dir $RunId
  $budget=[long]$run.tokenBudget
  $day=(Get-Date).Date
  while ($true) {
    if ((Get-Date).Date -ne $day) {
      try { Update-Daily } catch { Write-Warning $_.Exception.Message }
      $day=(Get-Date).Date
    }
    foreach ($key in @($running.Keys)) {
      $x=$running[$key]
      if ($x.job.State -in 'Running','NotStarted') { continue }
      $td=Task-Dir $x.t
      $log="$td\attempt-$($x.attempt).log"
      Receive-Job $x.job -ErrorAction Continue *>&1 | Out-File $log -Encoding utf8
      Remove-Job $x.job
      $x.lock.Dispose(); $running.Remove($key)
      if ($x.learnLock) { $x.learnLock.Dispose() }
      $st=Get-TaskState $td
      if (!$st) { throw "任务状态缺失 $td" }
      if ($st.state -in 'done','review-wait','reviewing') {
        [IO.File]::Delete("$td\control.json")
        if (!$x.recover) { Add-Performance $x.name $x.t $x.begin $true }
        Record-Fault $x.name ''
        continue
      }
      if ($st.state -eq 'running') {
        if ([int]$st.recoveries -ge 2) {
          Set-TaskState $td @{state='failed';uncertain=$true;error='无法读取执行回执，需核实原任务';finished=(Now)}
          continue
        }
        Set-TaskState $td @{state='queued';reconcile=$true;recoveries=([int]$st.recoveries+1);stage='协调进程异常，正在核对原任务'}
        continue
      }
      if (Test-Path -LiteralPath "$td\control.json") {
        $op=(Read-Json "$td\control.json").action
        if ($op -in 'move','pause','cancel') { Apply-Control $td $st; continue }
        [IO.File]::Delete("$td\control.json")
      }
      $why="$($x.name) · $($st.error)"
      Add-Content -LiteralPath "$td\errors.log" -Encoding UTF8 -Value "$(Now) $why"
      if (!$st.uncertain -and !$st.fetchOnly) { Add-Performance $x.name $x.t $x.begin $false }
      Record-Fault $x.name $why
      $max=if ($run.maxAttempts) { [int]$run.maxAttempts } elseif ($x.t.type -in 'ae','comfy') { 3 } else { 2 }
      $used=$x.attempt-[int]$st.extra
      if ($used -ge $max -or $st.noRetry -or $st.uncertain -or $st.fetchOnly) {
        if ($x.recipeKey -and !$st.uncertain -and !$st.fetchOnly) { $failedAdapt[$x.recipeKey]=$x.t.id }
        Set-TaskState $td @{state='failed';error=$why;stage='需处理';finished=(Now)}
      } else {
        $tried=@(@($st.tried)+$x.name|Where-Object { $_ }|Select-Object -Unique)
        Set-TaskState $td @{state='queued';worker='';lastWorker=$x.name;tried=$tried;lastError=$why;error='';stage='等待自动转派';pinned='';target='';started=''}
      }
    }
    $spent=[long]0; $unmetered=$false; $paused=$false
    $order=0
    $pending=@(foreach ($t in $tasks) {
      $td=Task-Dir $t
      $st=Get-TaskState $td
      if (!$st) { throw "任务状态缺失 $($t.id)" }
      $spent+=[long]$st.tokens
      if ($st.unmetered -or ($st.uncertain -and (!$t.type -or $t.type -eq 'codex' -or $st.useAI))) { $unmetered=$true }
      if (!$st.reconcile -and $st.state -in 'queued','paused','failed','timeout','cancelled' -and [IO.File]::Exists("$td\control.json")) {
        Apply-Control $td $st
        $st=Get-TaskState $td
      }
      if ($st.state -eq 'paused') { $paused=$true }
      if ($st.state -eq 'queued') { [pscustomobject]@{t=$t;st=$st;rank=($order++)} }
    })
    $pending=@($pending | Sort-Object @{Expression={ [int]$_.st.priority };Descending=$true},@{Expression={ [int]$_.st.attempt }},rank)
    if (!$pending.Count -and !$running.Count -and !$paused) { break }
    if (((Get-Date)-$probed).TotalSeconds -ge 60) {
      Apply-Registry
      $probe=Probe-States $workers
      $probed=Get-Date
      $run.offline=@($workers | Where-Object { $probe[$_.name] -ne 'ssh' } | ForEach-Object { $_.name })
      $script:stationStats=Read-Stations $workers $probe
      try { Publish-Stations $script:stationStats $workers } catch { Write-Warning $_.Exception.Message }
      Save-Record "$dir\run.json" $run
    }
    $free=@()
    foreach ($w in $workers) {
      $h=$script:stationStats[$w.name]
      $ae=Station-Issue $w $h 'ae'
      $ai=Station-Issue $w $h 'codex'
      $blocked=Station-Issue $w $h 'app'
      if ($h.comfy -in 'start','cooldown') {
        $h.comfy=if (Is-Cooling $w.name 'comfy') { 'cooldown' } else { 'start' }
      }
      $h.aeIssue=$ae
      $h.aiIssue=$ai
      for ($k=1;$k -le (Node-Slots $w);$k++) {
        $key="$($w.name)#$k"
        if (!$running.ContainsKey($key)) { $free+=[pscustomobject]@{key=$key;name=$w.name;slot=$k;ae=$ae;ai=$ai;apps=$h;blocked=$blocked;route=$null} }
      }
    }
    $aiBusy=@($running.Values|Where-Object {(!$_.t.type -or $_.t.type -eq 'codex' -or $_.useAI)}).Count -gt 0
    foreach ($item in $pending) {
      $t=$item.t; $st=$item.st; $td=Task-Dir $t
      $isCode=!$t.type -or $t.type -eq 'codex'
      if ( $isCode -and $budget -gt 0 -and !$st.reconcile) {
        if ($aiBusy -or @($pending|Where-Object { $_.st.reconcile -and (!$_.t.type -or $_.t.type -eq 'codex' -or $_.useAI) }).Count) { continue }
        if ($unmetered -or $spent -ge $budget) {
          Set-TaskState $td @{state='failed';finished=(Now);error='Token 预算用尽或缺少用量回执，停止派工'}
          continue
        }
      }
      $routes=@{}
      $routeIssue=''
      if ($t.type -eq 'adapt' -and !$st.reconcile) {
        foreach ($w in $workers) {
          if ($st.target -and $w.name -ne $st.target) { continue }
          try { $routes[$w.name]=Get-Route $t $script:stationStats[$w.name] }
          catch { $routeIssue=$_.Exception.Message;continue }
          $candidate=$routes[$w.name]
          if ($candidate.need -and $failedAdapt[$candidate.key] -and !$st.attempt) {
            $candidate.problem="同批适配 $($failedAdapt[$candidate.key]) 失败，已避免重复调用 AI。修复后再重试。"
          }
          if ($routes[$w.name].problem) { $routeIssue=$routes[$w.name].problem }
        }
        foreach ($l in $free) { $l.route=$routes[$l.name] }
      }
      $candidates=@($free | Where-Object {
        !$running.ContainsKey($_.key) -and
        $(if ($st.reconcile) { $_.name -eq $st.worker -and $_.slot -eq $st.slot }
        else { (!$st.target -or $_.name -eq $st.target) -and (Lane-Available $_ $t) })
      } | Sort-Object { if ($_.name -eq $st.pinned) { 0 } elseif ($_.name -eq $st.lastWorker) { 3 } elseif ($_.name -in $st.tried) { 2 } else { 1 } },{ if ($t.type -eq 'comfy' -and $_.apps.comfy -eq 'start') { 1 } else { 0 } },{ if ($t.type -eq 'adapt' -and $_.route.need) { 1 } else { 0 } },{ Lane-Cost $_ $t },name,slot)
      if (!$candidates.Count -and !$st.reconcile -and $t.type -in $AppTypes) {
        $healthy=@($workers|Where-Object { (!$st.target -or $_.name -eq $st.target) })
        $could=@($healthy|Where-Object {
          $cap=$script:stationStats[$_.name]
          $cap.error -or ($t.type -eq 'adapt' -and $routes[$_.name] -and !$routes[$_.name].problem) -or ($t.type -eq 'comfy' -and $cap.comfy -in 'ready','start','busy','cooldown','unreachable') -or
            ($t.type -eq 'tool' -and $t.tool -in $cap.tools) -or ($t.type -in 'image','cut','transcode' -and $cap.ffmpeg)
        })
        if (!$could.Count) {
          $msg=if ($routeIssue) { $routeIssue } else { "没有已配置的可用工位 · $($AppNames[$t.type]) $($t.tool)$($t.engine)，请检查子机部署和本地软件配置" }
          Set-TaskState $td @{state='failed';finished=(Now);error=$msg}
        }
        continue
      }
      if ($t.type -eq 'adapt' -and $candidates.Count -and !$st.reconcile -and $budget -gt 0 -and ($unmetered -or $spent -ge $budget) -and !@($candidates|Where-Object { !$_.route.need }).Count) {
        Set-TaskState $td @{state='failed';finished=(Now);error='Token 预算用尽或缺少用量回执，暂停首次适配'}
        continue
      }
      foreach ($lane in $candidates) {
        $learn=$null
        $needsAI=if ($st.reconcile) { [bool]$st.useAI } else { $t.type -eq 'adapt' -and $lane.route.need }
        if ($needsAI -and !$st.reconcile) {
          if ($budget -gt 0 -and ($aiBusy -or $unmetered -or $spent -ge $budget)) { continue }
          $learn=Open-Slot "$MasterRoot\learn-$($lane.route.key).lock"
          if (!$learn) { continue }
        }
        $lock=Open-Slot "$MasterRoot\slot-$($lane.name)-$($lane.slot).lock"
        if (!$lock) { if ($learn) { $learn.Dispose() };continue }
        $attempt=[int]$st.attempt
        $fields=@{state='running';worker=$lane.name;slot=$lane.slot;error='';stage='核对原任务';reconcile=$false;uncertain=$false}
        if (!$st.reconcile) {
          $attempt++; $fields.started=Now; $fields.stage='准备执行'; $fields.remaining=[math]::Max([long]0,$budget-$spent)
          $fields.fetchOnly=$false; $fields.recoveries=0
        }
        $fields.attempt=$attempt; $fields.useAI=$needsAI
        Set-TaskState $td $fields
        $j=Start-FleetJob '_worker' $lane.name $lane.slot $t.id
        $running[$lane.key]=@{lock=$lock;job=$j;name=$lane.name;t=$t;attempt=$attempt;begin=(Get-Date);recover=$st.reconcile;learnLock=$learn;useAI=$needsAI;recipeKey=$(if ($learn -and $lane.route.mode -ne 'assist') { $lane.route.key })}
        if ($isCode -or $needsAI) { $aiBusy=$true }
        break
      }
    }
    Publish-Queue $run $tasks
    if ($running.Count) {
      $emptySince=$null
      Wait-Job -Job @($running.Values | ForEach-Object { $_.job }) -Any -Timeout 5 | Out-Null
    } else {
      if (!$pending.Count) { $emptySince=$null }
      elseif (!$emptySince) { $emptySince=Get-Date }
      elseif (((Get-Date)-$emptySince).TotalMinutes -ge 10) {
        foreach ($item in $pending) {
          if ((Get-TaskState (Task-Dir $item.t)).state -ne 'queued') { continue }
          $busy=$false
          foreach ($lane in $free) {
            if ($item.st.target -and $lane.name -ne $item.st.target) { continue }
            # A healthy ComfyUI station can still be running a long job for a different batch.
            if ($item.t.type -eq 'comfy' -and $lane.slot -eq 1 -and !$lane.blocked -and $lane.apps.comfy -eq 'busy') {
              $busy=$true
              continue
            }
            if ($item.t.type -eq 'adapt') {
              try { $lane.route=Get-Route $item.t $lane.apps } catch { continue }
            }
            if (!(Lane-Available $lane $item.t)) { continue }
            $test=Open-Slot "$MasterRoot\slot-$($lane.name)-$($lane.slot).lock"
            if (!$test) { $busy=$true } else { $test.Dispose() }
          }
          if (!$busy) { Set-TaskState (Task-Dir $item.t) @{state='failed';error='持续 10 分钟无可用工位，请检查软件、内存、显存、空间、额度与连接';finished=(Now)} }
        }
      }
      Start-Sleep -Seconds 5
    }
  }
}
