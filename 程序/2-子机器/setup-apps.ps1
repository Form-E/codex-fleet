param([string]$Root)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,System.Windows.Forms
function Test-WorkerFolder([string]$path) {
  $path -match '^[a-z]:\\' -and ([IO.DriveInfo]::new($path)).DriveType -eq 'Fixed' -and
    [IO.Directory]::Exists("$path\bin") -and [IO.Directory]::Exists("$path\inbox")
}
function Find-Python([string]$main) {
  if (!$main -or ![IO.File]::Exists($main)) { return }
  $folder=Split-Path -LiteralPath $main
  foreach ($name in '.venv\Scripts\python.exe','venv\Scripts\python.exe','..\python_embeded\python.exe','..\.venv\Scripts\python.exe') {
    $path=[IO.Path]::GetFullPath("$folder\$name")
    if ([IO.File]::Exists($path)) { return $path }
  }
}
function Set-Field($object,$key,$value) {
  $object|Add-Member -NotePropertyName $key -NotePropertyValue $value -Force
}
function Load-LocalSettings($dir) {
  $ui.Save.IsEnabled=$false
  $ui.Dir.Text=$dir
  $ui.Info.Text='请选择本机已安装的工作机目录，应包含 bin 和 inbox。'
  if (!(Test-WorkerFolder $dir)) { return }
  $file="$dir\apps.local.json"
  $cfg=[pscustomobject]@{}
  if ([IO.File]::Exists($file)) {
    $cfg=[IO.File]::ReadAllText($file)|ConvertFrom-Json
    if ($cfg -isnot [pscustomobject] -or ($null -ne $cfg.comfy -and $cfg.comfy -isnot [pscustomobject])) { throw '原配置格式错误，请修复 apps.local.json 后重试。' }
  }
  $ui.FF.Text="$($cfg.ffmpeg)"
  $ui.Tools.Text="$($cfg.trustedToolDir)"
  $ui.Port.Text="$($cfg.comfy.port)"
  $ui.Main.Text="$($cfg.comfy.main)"
  $ui.Python.Text="$($cfg.comfy.python)"
  $ui.Auto.IsChecked=$cfg.comfy.autoStart -is [bool] -and $cfg.comfy.autoStart
  if (!$ui.Main.Text) {
    $found=@(foreach ($drive in $disks) {
      Get-ChildItem -Path "$drive\Comfy-Desktop\ComfyUI-Installs\*\ComfyUI\main.py","$drive\ComfyUI_windows_portable\ComfyUI\main.py" -File -ErrorAction SilentlyContinue
    })
    if ($found.Count -eq 1) { $ui.Main.Text=$found[0].FullName }
  }
  if (!$ui.Python.Text) { $ui.Python.Text=Find-Python $ui.Main.Text }
  $script:current=$cfg
  $script:stamp=[IO.File]::GetLastWriteTimeUtc($file)
  $ui.Info.Text='保存仅影响本机。已有的额外启动参数和登记程序会保留。'
  $ui.Save.IsEnabled=$true
}
function Save-LocalSettings {
  $dir=$ui.Dir.Text
  if (!(Test-WorkerFolder $dir)) { throw '请选择本机已安装的工作机目录。' }
  $port=$ui.Port.Text.Trim()
  if ($port -and ($port -notmatch '^\d{1,5}$' -or [int]$port -lt 1 -or [int]$port -gt 65535)) { throw '端口应为 1 到 65535 的整数，或留空。' }
  $main=$ui.Main.Text.Trim().Trim('"')
  $python=$ui.Python.Text.Trim().Trim('"')
  $ff=$ui.FF.Text.Trim().Trim('"')
  $tools=$ui.Tools.Text.Trim().Trim('"').TrimEnd('\')
  if ($tools -and ($tools -notmatch '^[a-z]:\\[^\\].+' -or ![IO.Directory]::Exists($tools) -or ([IO.DriveInfo]::new($tools)).DriveType -ne 'Fixed' -or $tools -in $env:windir,$env:ProgramFiles,$env:USERPROFILE,$env:TEMP)) { throw '请使用仅包含可信命令行程序的本机专用目录，或留空。' }
  if ($ui.Auto.IsChecked) {
    if ($main -notmatch '^[a-z]:\\.+\\main\.py$' -or ![IO.File]::Exists($main)) { throw '请选择本机 ComfyUI 目录内的 main.py。' }
    if ($python -notmatch '^[a-z]:\\.+\\python(w)?\.exe$' -or ![IO.File]::Exists($python)) { throw '请选择该 ComfyUI 环境中的 python.exe。' }
  }
  if ($ff -and ($ff -notmatch '^[a-z]:\\.+\\ffmpeg[^\\]*\.exe$' -or ![IO.File]::Exists($ff))) { throw '请选择本机 ffmpeg.exe，或留空自动查找。' }
  $cfg=$script:current
  if ($null -eq $cfg.comfy) { Set-Field $cfg 'comfy' ([pscustomobject]@{}) }
  Set-Field $cfg 'ffmpeg' $ff
  Set-Field $cfg 'trustedToolDir' $tools
  Set-Field $cfg.comfy 'autoStart' ([bool]$ui.Auto.IsChecked)
  Set-Field $cfg.comfy 'python' $python
  Set-Field $cfg.comfy 'main' $main
  if ($port) { Set-Field $cfg.comfy 'port' ([int]$port) } else { $cfg.comfy.PSObject.Properties.Remove('port') }
  $file="$dir\apps.local.json"
  if ([IO.File]::GetLastWriteTimeUtc($file) -ne $script:stamp) { throw '原文件已被其他人修改，请重新打开配置。' }
  $tmp="$file.$PID.tmp"
  try {
    [IO.File]::WriteAllText($tmp,($cfg|ConvertTo-Json -Depth 50),[Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($file)) { [IO.File]::Replace($tmp,$file,"$file.$(Get-Date -Format yyyyMMdd-HHmmss-fff).bak") }
    else { [IO.File]::Move($tmp,$file) }
  } finally { [IO.File]::Delete($tmp) }
  $script:stamp=[IO.File]::GetLastWriteTimeUtc($file)
  $ui.Info.Text="已保存到 $file 。可关闭窗口，在主控刷新工位状态。"
}
$disks=@([IO.DriveInfo]::GetDrives()|Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady }|ForEach-Object { $_.Name.TrimEnd('\') })
if (!$Root) {
  $record=Join-Path (Split-Path $PSScriptRoot -Parent) "_nodes\$env:COMPUTERNAME.json"
  try {
    $reg=([IO.File]::ReadAllText($record)|ConvertFrom-Json)
    if ($reg.computer -eq $env:COMPUTERNAME -and (Test-WorkerFolder $reg.root)) { $Root=$reg.root }
  } catch {}
  if (!$Root) {
    foreach ($drive in $disks) {
      if (Test-WorkerFolder "$drive\codex-fleet") { $Root="$drive\codex-fleet";break }
    }
  }
}
$window=[Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Title="多电脑协作  ·  本机软件配置" Width="720" MinWidth="530" MinHeight="390" SizeToContent="Height" MaxHeight="675" WindowStartupLocation="CenterScreen" FontFamily="Microsoft YaHei UI" FontSize="14" Background="#F4F6FA" Foreground="#202943">
  <Window.Resources>
    <Style TargetType="TextBox"><Setter Property="Padding" Value="7,5"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="BorderBrush" Value="#BAC4D9"/></Style>
    <Style TargetType="Button"><Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="8,0,0,0"/><Setter Property="BorderBrush" Value="#BAC4D9"/><Setter Property="Background" Value="White"/></Style>
  </Window.Resources>
  <ScrollViewer VerticalScrollBarVisibility="Auto">
    <StackPanel Margin="24,18">
      <TextBlock Text="本机软件配置" FontWeight="Bold" FontSize="22"/>
      <TextBlock Name="HostLabel" Foreground="#516080" TextWrapping="Wrap" Margin="0,5,0,14"/>
      <StackPanel Name="Paths"/>
      <CheckBox Name="Auto" Margin="0,6,0,13" Content="接到任务时，如果 ComfyUI 未运行，允许按以上路径启动"/>
      <DockPanel>
        <TextBlock Width="112" VerticalAlignment="Center" Text="ComfyUI 端口"/>
        <TextBox Name="Port" Width="82"/>
        <TextBlock Margin="10,0,0,0" Text="留空检测 8188 和 8000，自动启动使用 8188。" TextWrapping="Wrap" VerticalAlignment="Center" Foreground="#516080"/>
      </DockPanel>
      <TextBlock Margin="0,12,0,0" Text="常见软件和 FFmpeg 自动查找。可选的可信目录仅放允许后台执行的命令行工具，不能放下载目录或共享盘。工作机目录内的 tools 文件夹会自动识别。" TextWrapping="Wrap" Foreground="#516080"/>
      <TextBlock Name="Info" TextWrapping="Wrap" MinHeight="42" Margin="0,12,0,0" Foreground="#284BA4"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button IsCancel="True" Content="关闭"/>
        <Button Name="Save" Content="保存到本机" Background="#3654BD" Foreground="White" IsDefault="True"/>
      </StackPanel>
    </StackPanel>
  </ScrollViewer>
</Window>
'@)
$ui=@{}
foreach ($key in 'Save','Paths','Info','HostLabel','Port','Auto') { $ui[$key]=$window.FindName($key) }
$ui.HostLabel.Text="工位 $env:COMPUTERNAME    ·    先核对当前电脑的安装位置，再保存。"
foreach ($field in @(@('Dir','工作机目录'),@('FF','FFmpeg'),@('Main','ComfyUI 入口'),@('Python','Python 环境'),@('Tools','可信工具目录'))) {
  $key=$field[0]
  $row=[Windows.Controls.DockPanel]::new()
  $row.Margin='0,0,0,10'
  $lbl=[Windows.Controls.TextBlock]::new()
  $lbl.Text=$field[1];$lbl.Width=112;$lbl.VerticalAlignment='Center'
  [void]$row.Children.Add($lbl)
  $button=[Windows.Controls.Button]::new()
  $button.Content='选择';$button.Tag=$key
  [Windows.Controls.DockPanel]::SetDock($button,'Right')
  [void]$row.Children.Add($button)
  $ui[$key]=[Windows.Controls.TextBox]::new()
  $ui[$key].IsReadOnly=($key -eq 'Dir')
  [void]$row.Children.Add($ui[$key])
  [void]$ui.Paths.Children.Add($row)
  $button.Add_Click({
    try {
      $k=$this.Tag
      if ($k -in 'Dir','Tools') {
        $dirPicker=[Windows.Forms.FolderBrowserDialog]::new()
        try {
          $dirPicker.ShowNewFolderButton=$false
          if ($dirPicker.ShowDialog() -eq 'OK') {
            if ($k -eq 'Dir') { Load-LocalSettings $dirPicker.SelectedPath }
            else { $ui.Tools.Text=$dirPicker.SelectedPath }
          }
        } finally { $dirPicker.Dispose() }
      } else {
        $picker=[Microsoft.Win32.OpenFileDialog]::new()
        $picker.Filter=@{Main='ComfyUI|main.py';Python='Python|python.exe;pythonw.exe';FF='FFmpeg|ffmpeg*.exe'}[$k]
        if ($picker.ShowDialog($window)) {
          $ui[$k].Text=$picker.FileName
          if ($k -eq 'Main') { $ui.Python.Text=Find-Python $picker.FileName }
        }
      }
    } catch { $ui.Info.Text=$_.Exception.Message }
  })
}
$ui.Save.Add_Click({ try { Save-LocalSettings } catch { $ui.Info.Text=$_.Exception.Message } })
try { Load-LocalSettings $Root } catch { $ui.Info.Text=$_.Exception.Message }
[void]$window.ShowDialog()
