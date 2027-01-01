# One harmless image per enabled worker, sent to that specific host with the normal fleet transport.
$ErrorActionPreference='Stop'
$homeDir=$PSScriptRoot
. "$homeDir\fleet.ps1" nodes
$nodes=@(All-Nodes)
if (!$nodes.Count) { throw '没有已启用的工位。' }
if (@($nodes|Where-Object { !(Is-Local $_) }).Count -and ![IO.File]::Exists($KeyPath)) {
  throw '当前账号没有配置中的主控派工密钥。请在配置指定的主控电脑上用初始化时的账号运行。'
}
Add-Type -AssemblyName System.Drawing
$RunId=Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$folder=Join-Path $MasterRoot "diagnostics\$RunId"
[void][IO.Directory]::CreateDirectory($folder)
$target=''
try {
  $envelope=Read-Json "$(Split-Path $homeDir -Parent)\_updates\latest.json"
  $target=($Utf8.GetString([Convert]::FromBase64String($envelope.data))|ConvertFrom-Json).version
} catch {}
$log=@("工位实测  $(Now)    发布版本 $target",'每个空闲工作机单独处理一张小图，不转派，不调用 AI。审查机只核对连接和版本。')
$brief=@("主控逐机检查  $(Now)    发布版本 $target")
$sample="$folder\input.png"
$bitmap=[Drawing.Bitmap]::new(64,32)
try {
  $g=[Drawing.Graphics]::FromImage($bitmap)
  try { $g.Clear([Drawing.Color]::Red);$g.FillRectangle([Drawing.Brushes]::Blue,32,0,32,32) } finally { $g.Dispose() }
  $bitmap.Save($sample,[Drawing.Imaging.ImageFormat]::Png)
} finally { $bitmap.Dispose() }
$inputFile=Get-Item -LiteralPath $sample
$Cfg.taskTimeoutMinutes=1
$probe=Probe-States $nodes
$workers=@(Active-Workers|ForEach-Object { $_.name })
$allOk=$true
foreach ($n in $nodes) {
  $Worker=$n.name
  $role=if ($Worker -in $workers) { '工作机' } else { '审查机' }
  $line="$Worker  $role"
  $lock=$null
  $h=$null
  $summary='未通过或未完成'
  Write-Host "正在检查 $Worker ..."
  try {
    if ($probe[$Worker] -ne 'ssh') { throw 'SSH 服务未响应' }
    $reply=Invoke-Node $n '-Mode check' 60
    if ($reply.TimedOut -or $reply.ExitCode) { throw '登录或执行检查失败，请核对密钥、连接和安装目录' }
    $root=(Node-Root $n).Replace('/','\').TrimEnd('\')
    if (($reply.Out -split '\r?\n')[0].Trim() -ne "host=$($n.computer) user=$($n.user) root=$root") { throw '工位名、账号或执行目录不符，未派工' }
    $line+=if (Is-Local $n) { '  本机身份通过' } else { '  登录及身份通过' }
    $summary='已连接，派工未验证'
    $h=Node-Reply $n '-Mode health'
    if ($target -and $h.release -ceq $target) { $line+="  版本 $target 一致" }
    else {
      $allOk=$false
      $line+=if ($h.release) { "  运行版本 $($h.release) 待核对" } else { '  未回报运行版本' }
    }
    if ($role -eq '审查机') { $line+='  未提交模型审查';$summary='已连接，审查机未调用模型';continue }
    if (!$h.ffmpeg) { throw '缺少 FFmpeg 或执行端过旧，未做图片测试' }
    $issue=Station-Issue $n $h 'app'
    if ($issue) { throw $issue }
    $lock=Open-Slot "$MasterRoot\slot-$Worker-1.lock"
    if (!$lock) { $summary='已连接，工位忙碌跳过';throw '工位忙碌，已跳过，未中断现有任务' }
    $td=Join-Path $folder $Worker
    [void][IO.Directory]::CreateDirectory($td)
    $job="diag-$RunId-$Worker"
    $t=[pscustomobject]@{id='sample';title='本机缩图实测';type='image';input=$sample;sourceTime=$inputFile.LastWriteTimeUtc.Ticks;sourceBytes=$inputFile.Length;ext='png';size='32x16'}
    Validate-App $t
    Set-TaskState $td @{state='running';worker=$Worker;attempt=1;slot=1;remaining=1}
    Invoke-AppTask $t $td $n $job
    $st=Get-TaskState $td
    if ($st.state -ne 'done' -or $st.worker -ne $Worker -or !$st.output) { throw '没有完整回执' }
    $pic=[Drawing.Bitmap]::new($st.output)
    try {
      if ($pic.Width -ne 32 -or $pic.Height -ne 16 -or $pic.GetPixel(4,8).R -lt 245 -or $pic.GetPixel(28,8).B -lt 245) { throw '返回图片尺寸或内容错误' }
    } finally { $pic.Dispose() }
    $line+='  派工、回传、校验和缩图内容通过'
    $summary='派工、回传和缩图内容通过'
  } catch {
    $allOk=$false
    $line+="  未通过或未完成  $(($_.Exception.Message -split '\r?\n')[0])"
  } finally {
    if ($lock) { $lock.Dispose() }
    $log+=$line
    $version=if ($h.release -match '^\d{17}$') { $h.release } else { '未核实' }
    $brief+="$Worker  版本 $version  $summary"
    Write-Host $line
    [IO.File]::WriteAllLines("$folder\结果.txt",[string[]]$log,[Text.UTF8Encoding]::new($true))
  }
}
Write-Host "结果和文件保存在 $folder"
try {
  $q=Queue-Path
  [void][IO.Directory]::CreateDirectory($q)
  $file=Join-Path $q "逐机检查-$RunId.txt"
  [IO.File]::WriteAllLines($file,[string[]]$brief,[Text.UTF8Encoding]::new($true))
  Write-Host "检查摘要 $file"
} catch { Write-Warning '摘要无法写入共享队列，完整结果仍保存在主控。' }
if (!$allOk) {exit 1}
