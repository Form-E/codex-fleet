# The master and workers use the same versioned operation format. No absolute path is shared.
function Adapter-Key($engine,$abi,$suffix,$ext,$goal) {
  $text=ConvertTo-Json -InputObject @('fleet-adapt-1',"$engine".ToLowerInvariant(),"$abi","$suffix".ToLowerInvariant(),"$ext".ToLowerInvariant(),"$goal".Trim()) -Compress
  $sha=[Security.Cryptography.SHA256]::Create()
  try { [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','').ToLowerInvariant() }
  finally { $sha.Dispose() }
}
function Builtin-Plan($engine,$suffix,$ext,$goal) {
  $goal="$goal".Trim()
  $argv=$null
  switch ($engine) {
    'ffmpeg' {
      if ($suffix -in '.mp4','.mov','.mkv','.webm','.avi','.m4v','.mpg','.ts' -and $ext -in 'jpg','png','webp' -and $goal -match '^(首帧|提取首帧|视频首帧|导出首帧|第一帧|缩略图)$') {
        $argv=@('-i','{input}','-frames:v','1','-update','1','{output}')
      } elseif ($ext -eq 'wav' -and $goal -match '^(提取音频|导出音频|转为?wav|提取音轨)$') {
        $argv=@('-i','{input}','-vn','-c:a','pcm_s16le','{output}')
      } elseif ($suffix -in '.png','.bmp','.jpg','.webp','.jpeg','.tif','.tiff' -and $ext -in 'png','webp','jpg') {
        $filter=''
        if ($goal -match '^(?:等比)?(?:缩放到|缩放至|宽|宽度|等比缩放宽)\s*([1-9]\d{0,3})\s*(?:px|像素)?$') { $filter="scale=$($Matches[1]):-1" }
        elseif ($goal -in '转灰度','转黑白','灰度图','灰度') { $filter='format=gray' }
        elseif ($goal -in '水平翻转','左右镜像') { $filter='hflip' }
        elseif ($goal -in '垂直翻转','上下镜像') { $filter='vflip' }
        if ($filter -or $goal -in '转格式','格式转换',"转$ext","转为$ext") {
          $argv=@('-i','{input}')
          if ($filter) { $argv+=@('-vf',$filter) }
          $argv+=@('-frames:v','1','-update','1','{output}')
        }
      }
    }
    'python' {
      if ($suffix -in '.png','.bmp','.jpg','.webp','.jpeg','.tif','.tiff' -and $ext -in 'png','webp','jpg') {
        $op=switch ($goal) { '水平翻转' { 'mirror' } '垂直翻转' { 'flip' } '转灰度' { 'gray' } '转黑白' { 'gray' } }
        if ($op) { return [pscustomobject]@{kind='pillow';args=@($op)} }
      }
    }
    'blender' {
      if ($suffix -eq '.blend' -and $ext -eq 'png' -and $goal -match '^(?:渲染|导出)(?:第?(\d{1,6})帧|首帧)$') {
        $frame=if ($Matches[1]) { "$($Matches[1])" } else { '1' }
        return [pscustomobject]@{kind='blender';args=@('frame',$frame)}
      }
      if ($suffix -eq '.blend' -and $ext -eq 'glb' -and $goal -in '导出GLB','转GLB','转为GLB') { return [pscustomobject]@{kind='blender';args=@('glb')} }
    }
    '7z' { if ($ext -eq 'zip' -and $goal -in '压缩','打包','压缩为ZIP') { $argv=@('a','-tzip','{output}','{input}') } }
    'magick' { if ($ext -in 'png','webp','jpg' -and $goal -in '格式转换','转格式',"转$ext","转为$ext") { $argv=@('{input}','{output}') } }
    'inkscape' { if ($suffix -eq '.svg' -and $ext -in 'png','pdf' -and $goal -in '格式转换','导出',"导出$ext") { $argv=@('{input}','-o','{output}') } }
    'cwebp' { if ($ext -eq 'webp' -and $goal -in '转WebP','格式转换','转为WebP') { $argv=@('{input}','-o','{output}') } }
    'pandoc' { if ($suffix -in '.md','.txt','.docx' -and $ext -in 'docx','md','txt' -and $goal -in '格式转换',"转$ext","导出$ext") { $argv=@('{input}','-o','{output}') } }
  }
  if ($argv) { return [pscustomobject]@{kind='cli';args=$argv} }
}
function Check-Plan($plan,$engine,$mode,$ext) {
  if (!$plan -or $plan.kind -notin 'cli','blender','pillow','assisted') { throw '适配方案类型无效' }
  if ($plan.kind -eq 'assisted') { return }
  if ($mode -notin 'cli','script') { throw '本机软件未授权直接调用' }
  $v=@($plan.args)
  if (!$v.Count -or $v.Count -gt 50) { throw '适配参数数量无效' }
  foreach ($word in $v) { if ($word -isnot [string] -or $word.Length -gt 160 -or !$word) { throw '适配参数格式错误' } }
  if ($plan.kind -eq 'blender') {
    if ($engine -ne 'blender' -or !(($ext -eq 'glb' -and $v.Count -eq 1 -and $v[0] -eq 'glb') -or ($ext -eq 'png' -and $v.Count -in 2,4 -and $v[0] -eq 'frame' -and $v[1] -match '^\d{1,6}$' -and ($v.Count -eq 2 -or ($v[2] -match '^[1-9]\d{0,3}$' -and $v[3] -match '^[1-9]\d{0,3}$'))))) { throw 'Blender 适配参数无效' }
    return
  }
  if ($plan.kind -eq 'pillow') {
    if ($engine -ne 'python' -or $ext -notin 'png','jpg','webp' -or @($v|Where-Object { $_ -cnotmatch '^(gray|mirror|flip|rotate(90|180|270)|fit=[1-9]\d{0,3}x[1-9]\d{0,3}|resize=[1-9]\d{0,3}x[1-9]\d{0,3}|rgb|rgba)$' }).Count) { throw '图片脚本参数无效' }
    return
  }
  if ($mode -ne 'cli' -or @($v|Where-Object { $_ -ceq '{input}' }).Count -ne 1 -or @($v|Where-Object { $_ -ceq '{output}' }).Count -ne 1) { throw '需要可信命令行工具和唯一的输入输出占位符' }
  foreach ($word in $v) {
    if ($word -cin '{input}','{output}') { continue }
    if ($engine -eq 'ffmpeg') {
      if ($word -cmatch '^-(i|vf|af|c:[va]|b:[va]|q:v|frames:v|update|ss|t|to|an|vn|sn|dn|pix_fmt|crf|preset|r|ar|ac|s|map|movflags|f)$' -or
          $word -cmatch '^(?:[0-9]{1,9}(?:[.][0-9]+)?[kM]?|[1-9]\d{0,3}x[1-9]\d{0,3}|0:[va]:0[?]?|libx264|libx265|aac|libmp3lame|pcm_s16le|libopus|libvpx-vp9|libwebp|yuv420p|rgb24|gray|fast|medium|slow|veryfast|[+]?faststart|image2|png|mjpeg)$' -or
          $word -cmatch '^(?:(?:hflip|vflip|format=gray|(?:scale|crop|transpose|fps|volume|atempo|pad|setsar|eq)=[0-9.:-]+),?)+$') { continue }
      throw "不支持的 FFmpeg 参数 $word"
    }
    if ($word -cnotmatch '^[a-zA-Z0-9_+.,%-]{1,64}$' -or $word -match '(^[.])|([.][.])|^[-+]*(exec|shell|run|command|script|config|delegate|delete|remove|extract|load|plugin|write|eval|execute|system|url|upload|download|pipe|read|save|cmd|include|post|pre)$') { throw '本地工具参数包含路径或不允许的操作' }
  }
  if ($engine -eq 'ffmpeg' -and ($v[-1] -cne '{output}' -or $v[0] -cne '-i' -or $v[1] -cne '{input}' -or @($v|Where-Object { $_ -ceq '-i' }).Count -ne 1)) { throw 'FFmpeg 输入输出位置无效' }
  if ($engine -eq '7z' -and ($v[0] -cne 'a' -or $ext -ne 'zip')) { throw '仅允许创建 ZIP' }
}
