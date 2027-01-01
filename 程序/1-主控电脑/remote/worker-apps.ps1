# Only the worker reads the local software paths. No program or command line comes from the queue.
function Local-Apps {
  $path=Join-Path $Root 'apps.local.json'
  if ([IO.File]::Exists($path)) { return ([IO.File]::ReadAllText($path,$Utf8)|ConvertFrom-Json) }
  return [pscustomobject]@{}
}
function Local-FFmpeg($apps) {
  foreach ($path in @($apps.ffmpeg,"$Root\bin\ffmpeg.exe")) { if ($path -and [IO.File]::Exists($path)) { return $path } }
  $f=Get-Command ffmpeg.exe -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
  if ($f) { return $f.Source }
  $f=Get-ChildItem -Path "$env:APPDATA\Python\Python*\site-packages\imageio_ffmpeg\binaries\ffmpeg*.exe","$env:LOCALAPPDATA\Programs\Python\Python*\Lib\site-packages\imageio_ffmpeg\binaries\ffmpeg*.exe" -File -ErrorAction SilentlyContinue|Select-Object -First 1
  if ($f) { return $f.FullName }
}
function App-Args($items) {
  $parts=foreach ($arg in $items) {
    if ("$arg" -match '["\r\n]') { throw '参数中含非法字符' }
    '"'+("$arg" -replace '(\\+)$','$1$1')+'"'
  }
  $parts -join ' '
}
function Local-Api([int]$port,$route,$body=$null,$save='',$seconds=10) {
  if ($port -lt 1 -or $port -gt 65535) { throw 'ComfyUI 端口无效' }
  Add-Type -AssemblyName System.Net.Http
  $handler=[Net.Http.HttpClientHandler]::new()
  $handler.UseProxy=$false; $handler.AllowAutoRedirect=$false
  $client=[Net.Http.HttpClient]::new($handler); $client.Timeout=[TimeSpan]::FromSeconds($seconds)
  $url="http://127.0.0.1:$port$route"
  $response=$null; $content=$null
  try {
    if ($null -eq $body) {
      $response=$client.GetAsync($url,[Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
    } else {
      if ($route -eq '/upload/image') {
        $content=[Net.Http.MultipartFormDataContent]::new()
        $image=[Net.Http.StreamContent]::new([IO.File]::OpenRead($body))
        $content.Add($image,'image',"$JobId$([IO.Path]::GetExtension($body))")
      } else {
        $content=[Net.Http.StringContent]::new((ConvertTo-Json -InputObject $body -Compress -Depth 100),$Utf8,'application/json')
      }
      $response=$client.PostAsync($url,$content).GetAwaiter().GetResult()
    }
    if ($save) {
      if (!$response.IsSuccessStatusCode) { throw "ComfyUI 读取结果失败 HTTP $([int]$response.StatusCode)" }
      $stream=[IO.File]::Create($save)
      try {
        $copy=$response.Content.CopyToAsync($stream)
        if (!$copy.Wait([TimeSpan]::FromSeconds($seconds))) { throw 'ComfyUI 文件下载超时' }
      } finally { $stream.Dispose() }
      return
    }
    $read=$response.Content.ReadAsStringAsync()
    if (!$read.Wait([TimeSpan]::FromSeconds($seconds))) { throw 'ComfyUI 应答超时' }
    $text=$read.Result
    if (!$response.IsSuccessStatusCode) {
      $why="HTTP $([int]$response.StatusCode)"
      try {
        $e=$text|ConvertFrom-Json
        $why+=" $($e.error.message) $($e.error.details)"
        foreach ($prop in $e.node_errors.PSObject.Properties) {
          $first=@($prop.Value.errors)[0]
          $why+=" $($prop.Value.class_type) $($first.message) $($first.details)"
        }
      } catch {}
      throw $why.Substring(0,[Math]::Min(480,$why.Length))
    }
    if ($text) { return ($text|ConvertFrom-Json) }
  } finally {
    if ($response) { $response.Dispose() }
    if ($content) { $content.Dispose() }
    $client.Dispose()
  }
}
function Comfy-Port($settings) {
  $ports=if ($settings.port) { @([int]$settings.port) } else { @(8188,8000) }
  foreach ($port in $ports) {
    try { if ((Local-Api $port '/system_stats' $null '' 2).system) { return $port } } catch {}
  }
}
function Can-Launch($c) {
  $c.autoStart -is [bool] -and $c.autoStart -and [IO.File]::Exists($c.main) -and [IO.File]::Exists($c.python)
}
function Add-AppHealth($info) {
  $apps=Local-Apps
  Inventory-Info $info $apps
  $info.tools=@(foreach ($p in $apps.tools.PSObject.Properties) {
    if ($p.Name -match '^[\w-]{1,40}$' -and [IO.File]::Exists($p.Value.exe)) { $p.Name }
  })
  $port=Comfy-Port $apps.comfy
  $info.comfy=if ($port) {
    try { $q=Local-Api $port '/queue' $null '' 3 }
    catch { $info.comfy='unreachable';return }
    if ($q.queue_running.Count -or $q.queue_pending.Count) { 'busy' } else { 'ready' }
  } elseif (Can-Launch $apps.comfy) { 'start' } else { 'missing' }
}
function Open-Comfy($c) {
  $port=Comfy-Port $c
  if ($port) { return $port }
  if (!(Can-Launch $c)) { throw 'ComfyUI 未就绪，未配置本机自动启动' }
  $port=if ($c.port) { [int]$c.port } else { 8188 }
  if ($port -lt 1 -or $port -gt 65535 -or [IO.Path]::GetFileName($c.main) -ne 'main.py') { throw 'ComfyUI 本机启动配置无效' }
  $argsList=@($c.main,'--listen','127.0.0.1','--port',"$port",'--disable-auto-launch')
  if ($c.args) {
    foreach ($arg in $c.args) {
      if ($arg -match '^--(listen|port|auto-launch)(=|$)') { throw 'ComfyUI 地址和端口由本机配置指定' }
      $argsList+=$arg
    }
  }
  Ae-Progress "正在本机启动 ComfyUI · 端口 $port"
  # Keep the service independent of SSH pipes and run main.py with its usual argv.
  $launcher="import sys,subprocess as sp; sys.exit(sp.call([sys.executable]+sys.argv[3:], stdin=sp.DEVNULL, stdout=open(sys.argv[1],'wb'), stderr=open(sys.argv[2],'wb'), close_fds=True, creationflags=sp.CREATE_NO_WINDOW))"
  $startArgs=@('-c',$launcher,"$ticket.start.txt","$ticket.start.err")+$argsList
  try {
    $proc=Start-Process -ErrorAction Stop -FilePath $c.python -WorkingDirectory (Split-Path $c.main -Parent) -ArgumentList (App-Args $startArgs) -PassThru -WindowStyle Hidden
  } catch { throw "ComfyUI 启动失败 $($_.Exception.Message)" }
  $null=$proc.Handle
  $ready=$false
  try {
    $until=(Get-Date).AddSeconds([Math]::Min(180,$LimitSec))
    do {
      Check-Control
      if ($proc.HasExited) { throw "ComfyUI 启动失败，退出码 $($proc.ExitCode)，请检查本机启动日志" }
      if (Comfy-Port @{port=$port}) { $ready=$true; return $port }
      Start-Sleep -Seconds 3
    } while ((Get-Date) -lt $until)
    throw 'ComfyUI 启动超时'
  } finally {
    if ($ready) { $proc.Dispose() } else { Stop-Owned $proc }
  }
}
function Run-MediaProcess($exe,$arguments,$label,$timeout) {
  if (!$exe -or ![IO.File]::Exists($exe)) { throw "$label 本机缺少程序" }
  Check-Control
  [IO.File]::WriteAllText("$ticket.launching",'1')
  $proc=Start-Process -WindowStyle Hidden -PassThru -FilePath $exe -WorkingDirectory $work -ArgumentList (App-Args $arguments) -RedirectStandardError "$ticket.$label.err" -RedirectStandardOutput "$ticket.$label.log"
  try {
    Save-Child $proc
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while (!$proc.WaitForExit(3000)) {
      Check-Control
      if ($clock.Elapsed.TotalSeconds -gt $timeout) { throw "$label 超时" }
      $pos=Get-Content -LiteralPath "$ticket.$label.log" -Tail 18 -ErrorAction SilentlyContinue|Where-Object { $_ -like 'out_time=*' }|Select-Object -Last 1
      if ($pos) { Ae-Progress "$label 已处理 $($pos.Substring(9).Split('.')[0])" }
    }
    if ($proc.ExitCode -ne 0) {
      $why=(Get-Content -LiteralPath "$ticket.$label.err" -Encoding UTF8 -Tail 3 -ErrorAction SilentlyContinue) -join ' '
      throw "$label 退出码 $($proc.ExitCode) $why"
    }
  } finally { Stop-Owned $proc }
}
function App-File($path) {
  $item=Get-Item -LiteralPath $path -ErrorAction Stop
  if (!$item.Length -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '本地任务返回空文件或链接' }
  $stream=[IO.File]::OpenRead($path); $sha=[Security.Cryptography.SHA256]::Create()
  try { $digest=[BitConverter]::ToString($sha.ComputeHash($stream)) }
  finally { $sha.Dispose();$stream.Dispose() }
  return [pscustomobject]@{name=$item.Name;bytes=$item.Length;sha256=$digest}
}

function Invoke-MediaApp($spec,$source,$apps) {
  $ext=$spec.ext
  if ($spec.type -eq 'tool') {
    $tool=$apps.tools.($spec.tool)
    if (!$tool -or !$tool.exe -or $tool.ext -notmatch '^[a-z0-9]{1,10}$' -or $tool.exe -notmatch '^[a-z]:[\\/].+\.exe$') { throw '本工位未登记所选程序' }
    $out="$ticket.1.$($tool.ext)"
    $argv=@(foreach ($a in $tool.args) { $a.Replace('{input}',$source).Replace('{output}',$out) })
    Ae-Progress "运行本机程序 $($spec.tool)"
    Run-MediaProcess $tool.exe $argv 'tool' $LimitSec
    return App-File $out
  }
  $ff=Local-FFmpeg $apps
  if (!$ff) { $ff=(Find-Software $apps)['ffmpeg'].path }
  $pic=$spec.type -eq 'image'
  if (($pic -and $ext -notin 'png','jpg','webp') -or (!$pic -and $ext -notin 'mp4','webm','mov')) { throw '不支持的媒体格式' }
  $out="$ticket.1.$ext"
  $opts=@('-nostdin','-hide_banner','-loglevel','error','-xerror','-n','-progress','pipe:1','-protocol_whitelist','file,pipe','-i',$source)
  if ($spec.type -eq 'cut') {
    if ($spec.start -notmatch '^\d+(\.\d+)?$' -or $spec.seconds -notmatch '^\d+(\.\d+)?$' -or [double]$spec.seconds -le 0) { throw '剪切时间无效' }
    $opts+=@('-ss',"$($spec.start)",'-t',"$($spec.seconds)")
  }
  $opts+=@('-map','0:v:0')
  if ($spec.size) {
    if ($spec.size -notmatch '^([1-9]\d{0,4})x([1-9]\d{0,4})$') { throw '分辨率无效' }
    $width=[int]$Matches[1]; $height=[int]$Matches[2]
    $vf="scale=$width"+":$height"+':force_original_aspect_ratio=decrease:flags=lanczos'
    if (!$pic) { $vf+=":force_divisible_by=2,pad=$width"+":$height"+':(ow-iw)/2:(oh-ih)/2,setsar=1' }
    $opts+=@('-vf',$vf)
  } elseif (!$pic -and $ext -ne 'mov') { $opts+=@('-vf','pad=ceil(iw/2)*2:ceil(ih/2)*2') }
  if ($pic) {
    $opts+=@('-frames:v','1','-update','1')
    if ($ext -eq 'jpg') { $opts+=@('-q:v','2') }
  } else {
    $opts+=@('-map','0:a:0?')
    switch ($ext) {
      'webm' { $opts+=@('-c:v','libvpx-vp9','-crf','30','-b:v','0','-pix_fmt','yuv420p','-c:a','libopus') }
      'mov' { $opts+=@('-c:v','prores_ks','-profile:v','2','-pix_fmt','yuv422p10le','-c:a','pcm_s16le') }
      'mp4' { $opts+=@('-c:v','libx264','-crf','18','-pix_fmt','yuv420p','-c:a','aac','-b:a','192k','-movflags','+faststart') }
    }
  }
  Ae-Progress "FFmpeg 正在处理 $ext"
  Run-MediaProcess $ff ($opts+@($out)) 'ffmpeg' $LimitSec
  Ae-Progress '检查输出能否完整解码'
  Run-MediaProcess $ff @('-nostdin','-hide_banner','-loglevel','error','-xerror','-progress','pipe:1','-i',$out,'-map','0:v:0','-map','0:a:0?','-f','null','-') 'verify' $LimitSec
  $log=Get-Content -LiteralPath "$ticket.verify.log" -Tail 22
  if (!($log -match '^frame=[1-9]\d*') -or $log -notcontains 'progress=end') { throw '验收失败，无法完整解码' }
  if ($spec.type -eq 'cut') {
    $us=($log|Where-Object { $_ -match '^out_time_us=\d+$' }|Select-Object -Last 1)
    if (!$us -or ([long]($us.Split('=')[1])/1000000) -lt ([double]$spec.seconds-0.08)) { throw '验收失败，剪切区间超出视频时长' }
  }
  App-File $out
}
function Save-Prompt($record) {
  [IO.File]::WriteAllText("$ticket.prompt.tmp",($record|ConvertTo-Json -Depth 6),$Utf8)
  if ([IO.File]::Exists("$ticket.prompt.json")) { [IO.File]::Replace("$ticket.prompt.tmp","$ticket.prompt.json",[NullString]::Value) }
  else { [IO.File]::Move("$ticket.prompt.tmp","$ticket.prompt.json") }
}
function Submit-Comfy($spec,$source,$apps) {
  $port=Open-Comfy $apps.comfy
  $q=Local-Api $port '/queue'
  if ($q.queue_running.Count -or $q.queue_pending.Count) { throw 'ComfyUI 正在运行其他任务，暂不插队' }
  $graph=[IO.File]::ReadAllText("$Inbox\$JobId.workflow.json",$Utf8)|ConvertFrom-Json
  if ($graph.prompt -and !$graph.prompt.class_type) { $graph=$graph.prompt }
  if ($graph.nodes -is [Array] -or !$graph.PSObject.Properties) { throw '需要 ComfyUI API 格式工作流' }
  if ($source) {
    $loads=@($graph.PSObject.Properties|Where-Object { $_.Value.class_type -in 'LoadImage','LoadImageMask' -and (!$spec.inputNode -or $_.Name -eq $spec.inputNode) })
    if ($loads.Count -ne 1) { throw '请指定唯一的 LoadImage 节点编号' }
    $upload=Local-Api $port '/upload/image' $source '' 120
    if (!$upload.name) { throw 'ComfyUI 输入图片上传失败' }
    $loads[0].Value.inputs.image=$upload.name
  }
  $id=[guid]::NewGuid().ToString()
  $record=[pscustomobject]@{port=$port;id=$id;partial=$false}
  Check-Control
  Ae-Progress 'ComfyUI 正在校验节点、模型和输入'
  Save-Prompt $record
  try { $reply=Local-Api $port '/prompt' @{prompt=$graph;client_id=$JobId;prompt_id=$id} '' 90 }
  catch {
    if ($_.Exception.Message -match '^HTTP 4\d\d') {
      [IO.File]::WriteAllText("$ticket.resolved",'rejected')
      throw "ComfyUI 工作流被拒绝，检查模型和节点 $($_.Exception.Message)"
    }
    throw
  }
  if ($reply.prompt_id -notmatch '^[a-z0-9_-]{1,100}$') { throw 'ComfyUI 没有返回任务编号' }
  $record.id=$reply.prompt_id
  $record.partial=@($reply.node_errors.PSObject.Properties|Where-Object { $_ }).Count -gt 0
  Save-Prompt $record
  $record
}
function Collect-Comfy($record) {
  $id=$record.id; $port=[int]$record.port
  if ($id -notmatch '^[a-z0-9_-]{1,100}$') { throw 'ComfyUI 回执编号无效' }
  $stop="$Inbox\$JobId.stop"
  $until=(Get-Date).AddSeconds($LimitSec)
  $missing=0
  do {
    $data=Local-Api $port "/history/$id"
    $entry=$data.$id
    if ($entry) { break }
    $q=Local-Api $port '/queue'
    $running=@($q.queue_running | Where-Object { $_[1] -eq $id }).Count -gt 0
    $queued=@($q.queue_pending | Where-Object { $_[1] -eq $id }).Count -gt 0
    if ([IO.File]::Exists($stop) -and $queued) {
      $null=Local-Api $port '/queue' @{delete=@($id)}
      $q=Local-Api $port '/queue'
      if (!@($q.queue_running + $q.queue_pending | Where-Object { $_[1] -eq $id }).Count) {
        [IO.File]::WriteAllText("$ticket.resolved",'removed')
        throw 'FLEET_STOP'
      }
    }
    if (!$running -and !$queued) { $missing++; if ($missing -gt 3) { throw 'ComfyUI 查不到原任务，请检查历史记录' } } else { $missing=0 }
    $state=if ([IO.File]::Exists($stop)) { '等待当前工作流安全结束' } elseif ($running) { '生成中' } else { '排队或等待回执' }
    Ae-Progress "ComfyUI $state · $id"
    if ((Get-Date) -gt $until) { throw 'ComfyUI 执行超时，请核对原任务' }
    Start-Sleep -Seconds 5
  } while ($true)
  if (!$entry.status.completed -or $entry.status.status_str -ne 'success' -or $record.partial -or [IO.File]::Exists($stop)) {
    [IO.File]::WriteAllText("$ticket.resolved",'terminal')
    Check-Control
    foreach ($msg in $entry.status.messages) {
      if ($msg[0] -eq 'execution_error') { throw "ComfyUI 节点 $($msg[1].node_id) $($msg[1].node_type) $($msg[1].exception_message)" }
    }
    throw 'ComfyUI 工作流未全部成功，请检查节点和模型'
  }
  $files=@(); $seen=@{}
  foreach ($node in $entry.outputs.PSObject.Properties) {
    foreach ($field in 'images','gifs','videos','audio','files') {
      foreach ($file in $node.Value.$field) {
        if ($file.type -ne 'output' -or !$file.filename) { continue }
        $ext=[IO.Path]::GetExtension($file.filename)
        if ($ext -notmatch '^\.[A-Za-z0-9]{1,10}$') { throw 'ComfyUI 返回格式无效' }
        $route='/view?type=output&filename='+[uri]::EscapeDataString($file.filename)+'&subfolder='+[uri]::EscapeDataString("$($file.subfolder)")
        if ($seen[$route]) { continue }
        $seen[$route]=$true
        $path="$ticket.$($files.Count+1)$ext"
        Ae-Progress "ComfyUI 正在收集第 $($files.Count+1) 个结果"
        Local-Api $port $route $null $path 600
        $files+=App-File $path
      }
    }
  }
  if (!$files.Count) {
    [IO.File]::WriteAllText("$ticket.resolved",'empty')
    throw 'ComfyUI 没有可回传的 output 文件，请使用保存节点'
  }
  return $files
}
function App-Pending {
  [IO.File]::Exists("$ticket.prompt.json") -and ![IO.File]::Exists("$ticket.resolved")
}
function Run-App {
  $ErrorActionPreference='Stop'
  $work=Join-Path $Jobs $JobId
  [void][IO.Directory]::CreateDirectory($work)
  $status=@{jobId=$JobId;exitCode=1}
  try {
    $spec=[IO.File]::ReadAllText("$Inbox\$JobId.app.json",$Utf8)|ConvertFrom-Json
    $apps=Local-Apps
    $source=$null
    if ($Mode -ne 'collect' -and $spec.sourceExt) {
      if ($spec.sourceExt -notmatch '^\.[a-zA-Z0-9]{1,10}$') { throw '输入扩展名无效' }
      $source="$Inbox\$JobId.input$($spec.sourceExt)"
      if (![IO.File]::Exists($source)) { throw '输入未上传' }
    }
    if ($spec.type -eq 'comfy') {
      $record=if ($Mode -eq 'collect') { [IO.File]::ReadAllText("$ticket.prompt.json",$Utf8)|ConvertFrom-Json } else { Submit-Comfy $spec $source $apps }
      $status.promptId=$record.id
      $status.files=@(Collect-Comfy $record)
    } elseif ($spec.type -eq 'adapt' -and $source -and $Mode -eq 'app') {
      $status.files=@(Invoke-Recipe $spec $source $apps $status)
    } elseif ($spec.type -in 'image','cut','transcode','tool' -and $source -and $Mode -eq 'app') {
      $status.files=@(Invoke-MediaApp $spec $source $apps)
    } else { throw '本机不支持这类任务' }
    $status.exitCode=0
  } catch {
    $status.error=$_.Exception.Message
    $status.pending=(App-Pending) -or [IO.File]::Exists("$ticket.unsafe")
  }
  [IO.File]::WriteAllText("$ticket.status.json",($status|ConvertTo-Json -Depth 6),$Utf8)
  if (!$status.pending) { [IO.File]::WriteAllText("$ticket.resolved",'done') }
}
