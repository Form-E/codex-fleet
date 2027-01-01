# Shared task schema for the management panel and CLI.
$AppTypes=@('comfy','cut','transcode','image','tool','adapt')
$AppNames=@{comfy='ComfyUI';cut='视频剪切';transcode='视频转码';image='图片处理';tool='本地程序';adapt='智能适配'}
function Validate-App($t) {
  if ($t.type -notin $AppTypes) { throw '未知的本地任务类型' }
  foreach ($k in 'minVramMB','minRamMB') { if ($t.$k -and "$($t.$k)" -notmatch '^\d{1,7}$') { throw '内存与显存门槛应填 MB 整数' } }
  $video=$t.type -in 'cut','transcode'
  if ($t.type -ne 'comfy' -or $t.input) {
    if (!$t.input -or !(Test-Path -LiteralPath $t.input -PathType Leaf)) { throw "找不到输入文件 $($t.input)" }
    $t.input=(Resolve-Path -LiteralPath $t.input).Path
    $ext=[IO.Path]::GetExtension($t.input)
    if ($ext -notmatch '^\.[a-z0-9]{1,10}$' -or !(Get-Item -LiteralPath $t.input).Length) { throw '输入必须是有扩展名的非空文件' }
    if ($video -and $ext -notin '.mp4','.mov','.avi','.mkv','.webm','.m4v','.mxf','.mpg','.mpeg','.ts','.mts','.m2ts','.flv','.wmv') { throw '请选择本地视频文件' }
    if ($t.type -in 'comfy','image' -and $ext -notin '.png','.jpg','.jpeg','.webp','.bmp','.tif','.tiff','.avif') { throw '请选择支持的单张图片' }
  }
  if ($t.type -eq 'comfy') {
    if (!$t.workflow -or $t.workflow -notmatch '\.json$' -or !(Test-Path -LiteralPath $t.workflow -PathType Leaf)) { throw '请选择 API 格式的工作流 JSON' }
    $t.workflow=(Resolve-Path -LiteralPath $t.workflow).Path
    $graph=[IO.File]::ReadAllText($t.workflow)|ConvertFrom-Json
    if ($graph.prompt -and !$graph.prompt.class_type) { $graph=$graph.prompt }
    $nodes=@($graph.PSObject.Properties)
    if (!$nodes.Count -or @($nodes|Where-Object { !$_.Value.class_type -or $null -eq $_.Value.inputs }).Count) { throw '请在 ComfyUI 中导出 API 格式，普通画布 JSON 不能直接执行' }
    if ($t.input -and @($nodes|Where-Object { $_.Value.class_type -in 'LoadImage','LoadImageMask' -and (!$t.inputNode -or $_.Name -eq $t.inputNode) }).Count -ne 1) { throw '批量输入需要唯一的 LoadImage 节点，有多张输入时请填节点编号' }
  } elseif ($t.type -eq 'adapt') { Validate-Adapt $t }
  elseif ($t.type -eq 'tool') {
    if ($t.tool -notmatch '^[\w-]{1,40}$') { throw '请填写工位已登记的程序名' }
  } else {
    if (($video -and $t.ext -notin 'mp4','webm','mov') -or (!$video -and $t.ext -notin 'jpg','png','webp')) { throw '输出格式无效' }
    if ($t.type -eq 'cut' -and ($t.start -notmatch '^\d{1,7}(\.\d{1,3})?$' -or $t.seconds -notmatch '^\d{1,7}(\.\d{1,3})?$' -or [double]$t.seconds -le 0)) { throw '剪切起点须为非负秒数，时长必须大于 0' }
    if ($t.size) {
      if ($t.size -notmatch '^([1-9]\d{0,4})x([1-9]\d{0,4})$') { throw '目标尺寸请填写 1920x1080 这样的宽高' }
      $width=[int]$Matches[1];$height=[int]$Matches[2]
      if ($width -gt 16384 -or $height -gt 16384 -or ($video -and ($width%2 -or $height%2))) { throw '最长边不能超过 16384，视频宽高请填写偶数' }
    }
  }
  if (!$t.title) {
    $title=if ($t.input) { [IO.Path]::GetFileName($t.input) } else { [IO.Path]::GetFileName($t.workflow) }
    if ($t.type -eq 'cut') { $title+=" · $($t.start)s 起 $($t.seconds)s" }
    if ($t.type -eq 'tool') { $title="$($t.tool) · $title" }
    $t|Add-Member -NotePropertyName title -NotePropertyValue $title -Force
  }
}
function Lane-Available($lane,$task) {
  if (!$task.type -or $task.type -eq 'codex') { return !$lane.ai }
  if ($lane.slot -ne 1) { return $false }
  if ($task.type -eq 'ae') { return !$lane.ae }
  if ($lane.blocked -or !(Resource-Match $lane.apps $task)) { return $false }
  if ($task.type -eq 'adapt') {
    $route=$lane.route
    return ($null -ne $route -and !$route.problem -and (!$route.need -or !$lane.ai))
  }
  if ($task.type -eq 'comfy') { return $lane.apps.comfy -in 'ready','start' }
  if ($task.type -eq 'tool') { return $task.tool -in $lane.apps.tools }
  return [bool]$lane.apps.ffmpeg
}
function Invoke-AppTask($t,$td,$node,$job) {
  if (![IO.File]::Exists("$td\$job.sent")) {
    $route=$null
    if ($t.type -eq 'adapt') {
      $route=Get-Route $t (Get-Health $node)
      if (!$route -or $route.problem) { throw "工位适配不可用 $($route.problem)" }
      if ($route.need -and !(Get-TaskState $td).useAI) { throw '适配方案已变化，请重新核对' }
    }
    Set-TaskState $td @{stage='上传本次任务输入'}
    $ext=''
    if ($t.input) {
      $ext=[IO.Path]::GetExtension($t.input).ToLowerInvariant()
      $source=Get-Item -LiteralPath $t.input
      if ($source.Length -ne $t.sourceBytes -or $source.LastWriteTimeUtc.Ticks -ne $t.sourceTime) { throw '任务受阻，输入已更改，请重新提交' }
      Check-TransferSpace $node $t.input
      Send-File $node $t.input "inbox/$job.input$ext"
    }
    if ($t.type -eq 'comfy') { Send-File $node "$td\workflow.json" "inbox/$job.workflow.json" }
    $spec=@{type=$t.type;ext=$t.ext;size=$t.size;start=$t.start;seconds=$t.seconds;tool=$t.tool;sourceExt=$ext;inputNode=$t.inputNode}
    if ($route) {
      foreach ($k in 'engine','mode','abi','key','plan') { $spec[$k]=$route.$k }
      $spec.goal=$t.goal; $spec.allowAI=($route.need -and $t.allowAI);$spec.assist=[bool]$t.assist
    }
    Write-Json $spec "$td\app.json"
    Send-File $node "$td\app.json" "inbox/$job.app.json"
    Set-TaskState $td @{stage="启动 $($AppNames[$t.type])"}
  }
  $tick={
    Worker-Tick $node $td $job
    if (Receive-File $node "outbox/$job.progress.json" "$td\progress.json" 10) {
      $msg=(Read-Json "$td\progress.json").message
      if ($msg) { Set-TaskState $td @{stage=$msg} }
    }
  }
  $seconds=[int]$Cfg.taskTimeoutMinutes*60
  Invoke-Tracked $node $td $job 'app' $seconds $tick
  Fetch-Result $node "outbox/$job.status.json" "$td\$job.status.json"
  $receipt=Read-Json "$td\$job.status.json"
  if ($receipt.usedAI) { Read-Usage $node $td $job }
  if ($receipt.pending) { throw "待核实：$($receipt.error)，请重试原回执，禁止重发" }
  if ($receipt.error) {
    if ($receipt.error -match '验收失败|没有可回传|任务受阻') { Set-TaskState $td @{noRetry=$true} }
    throw "$($receipt.error)"
  }
  Set-TaskState $td @{stage='回传并校验所有结果';fetchOnly=$true}
  if ($receipt.jobId -ne $job -or $receipt.exitCode -ne 0 -or !$receipt.files) { throw '本地程序没有完整回执' }
  $paths=@()
  foreach ($f in $receipt.files) {
    if ($f.name -notmatch ('^'+[regex]::Escape($job)+'\.[1-9]\d*\.[a-z0-9]{1,10}$') -or !$f.sha256 -or $f.bytes -le 0) { throw '无效的本地程序文件回执' }
    $path=Join-Path $td ($t.id+$f.name.Substring($job.Length))
    if ($path -in $paths) { throw '重复的文件回执' }
    Test-Capacity $td $f.bytes
    Fetch-Result $node "outbox/$($f.name)" $path $f.bytes $f.sha256
    $paths+=$path
  }
  $result="$($AppNames[$t.type]) · $($paths.Count) 个文件校验通过"
  if ($t.type -eq 'adapt') {
    $sent=Read-Json "$td\app.json"
    if ($paths.Count -ne 1 -or [IO.Path]::GetExtension($paths[0]) -ne ".$($t.ext)") { throw '适配输出与要求不一致' }
    Publish-Adapter $t $sent $receipt
    $label=if ($receipt.plan) { '已校验，可复用' } elseif ($receipt.checked) { '已校验，需 AI 试做' } else { '仅文件校验，未共享' }
    $result="$($t.engine) · $($receipt.origin) · $label"
    Set-TaskState $td @{adapter=$receipt.adapter;origin=$receipt.origin;useAI=$false}
  }
  Write-Utf8 "$td\result.md" ((@($result,$t.title,$receipt.promptId)+$paths) -join [Environment]::NewLine)
  Set-TaskState $td @{state='done';fetchOnly=$false;stage=$result;output=$paths[0];outputs=$paths;promptId=$receipt.promptId;filesChanged=$paths.Count;finished=(Now)}
}
