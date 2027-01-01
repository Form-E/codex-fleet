# Codex Fleet · 多电脑协同 管理面板（主控电脑用，WPF）。双击“打开管理面板.bat”启动。
# 本文件必须以 UTF-8 with BOM 保存，否则 Windows PowerShell 5.1 会把中文读乱。
# 隐藏参数：-ConfigFile 用别的配置；-Snapshot <文件夹> 把各页面截图保存后退出（测试用）。
param([string]$ConfigFile, [string]$Snapshot, [switch]$Monitor)
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Xaml
$ErrorActionPreference = 'Stop'

$Kit = $PSScriptRoot
. (Join-Path $Kit 'remote\adapter-rules.ps1')
. (Join-Path $Kit 'fleet-adapt.ps1')
. (Join-Path $Kit 'fleet-apps.ps1')
$Fleet = Join-Path $Kit 'fleet.ps1'
$CfgPath = if ($ConfigFile) { (Resolve-Path $ConfigFile).Path } else { Join-Path $Kit 'fleet.config.json' }
$TasksPath = Join-Path $Kit 'tasks.json'
$Utf8 = New-Object System.Text.UTF8Encoding $false
$Oem = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
$AutoText = '自动（动态分配）'

# ================================================================== 界面（XAML）
$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Codex Fleet · 多电脑协同" Width="1320" Height="820" MinWidth="1120" MinHeight="700"
        WindowStartupLocation="CenterScreen" Background="#0A0B0F" Foreground="#E7E9EE"
        FontFamily="Microsoft YaHei UI" FontSize="13" TextOptions.TextFormattingMode="Display" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="44" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Window.Resources>
    <SolidColorBrush x:Key="Panel" Color="#11141A"/>
    <SolidColorBrush x:Key="Line" Color="#1F2430"/>
    <SolidColorBrush x:Key="LineHi" Color="#343B4D"/>
    <SolidColorBrush x:Key="Text" Color="#E7E9EE"/>
    <SolidColorBrush x:Key="Sub" Color="#8B93A7"/>
    <SolidColorBrush x:Key="Dim" Color="#5A6274"/>
    <SolidColorBrush x:Key="Accent" Color="#7B8CFF"/>
    <LinearGradientBrush x:Key="AccentGrad" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#6E8BFF" Offset="0"/><GradientStop Color="#9A6BFF" Offset="1"/>
    </LinearGradientBrush>
    <FontFamily x:Key="Mono">Cascadia Mono, Consolas</FontFamily>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>

    <!-- 普通按钮：悬停提亮，按下轻微缩小 -->
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="Background" Value="#151922"/>
      <Setter Property="BorderBrush" Value="#262B38"/>
      <Setter Property="Padding" Value="14,0"/>
      <Setter Property="Height" Value="36"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="root" RenderTransformOrigin="0.5,0.5">
              <Grid.RenderTransform><ScaleTransform x:Name="sc"/></Grid.RenderTransform>
              <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8"/>
              <Border x:Name="hv" Background="#FFFFFF" Opacity="0" CornerRadius="8"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="BorderBrush" Value="#3A4256"/>
                <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hv" Storyboard.TargetProperty="Opacity" To="0.07" Duration="0:0:0.14"/></Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hv" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.22"/></Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="0.97" Duration="0:0:0.07"/>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="0.97" Duration="0:0:0.07"/>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.18"/>
                  <DoubleAnimation Storyboard.TargetName="sc" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{StaticResource AccentGrad}"/>
      <Setter Property="BorderBrush" Value="#00000000"/>
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="18,0"/>
    </Style>
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="#2A1418"/>
      <Setter Property="BorderBrush" Value="#4A2028"/>
      <Setter Property="Foreground" Value="#FF8A95"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="IconBtn" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="#00000000"/>
      <Setter Property="BorderBrush" Value="#00000000"/>
      <Setter Property="Foreground" Value="#8B93A7"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Width" Value="32"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="0"/>
    </Style>
    <Style x:Key="WinBtn" TargetType="Button">
      <Setter Property="Width" Value="46"/>
      <Setter Property="Height" Value="44"/>
      <Setter Property="Foreground" Value="#8B93A7"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="10"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="#00000000"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1A1E28"/><Setter Property="Foreground" Value="#E7E9EE"/></Trigger>
              <MultiTrigger>
                <MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="close"/></MultiTrigger.Conditions>
                <Setter TargetName="b" Property="Background" Value="#C42B3A"/><Setter Property="Foreground" Value="#FFFFFF"/>
              </MultiTrigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 左侧导航 -->
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#8B93A7"/>
      <Setter Property="Height" Value="40"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="13.5"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Background="#00000000">
              <Border x:Name="hv" Margin="12,0" CornerRadius="8" Background="#FFFFFF" Opacity="0"/>
              <StackPanel Orientation="Horizontal" Margin="30,0,0,0" VerticalAlignment="Center">
                <TextBlock Text="{TemplateBinding Tag}" FontFamily="{StaticResource Icons}" FontSize="15" Width="28" VerticalAlignment="Center"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hv" Storyboard.TargetProperty="Opacity" To="0.035" Duration="0:0:0.14"/></Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hv" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.22"/></Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="#F2F4F8"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- 分段切换（子级） -->
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#8B93A7"/>
      <Setter Property="Height" Value="30"/>
      <Setter Property="Padding" Value="14,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="7" Background="#00000000" Padding="{TemplateBinding Padding}">
              <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#C9CEDA"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="#222837"/><Setter Property="Foreground" Value="#F2F4F8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- 开关 -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Width="36" Height="20" Background="#00000000">
              <Border x:Name="track" CornerRadius="10" Background="#262B38"/>
              <Border x:Name="fill" CornerRadius="10" Background="{StaticResource AccentGrad}" Opacity="0"/>
              <Ellipse x:Name="knob" Width="14" Height="14" Fill="#AEB5C4" HorizontalAlignment="Left" Margin="3,0,0,0">
                <Ellipse.RenderTransform><TranslateTransform x:Name="kt"/></Ellipse.RenderTransform>
              </Ellipse>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="knob" Property="Fill" Value="#FFFFFF"/>
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="kt" Storyboard.TargetProperty="X" To="16" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><QuarticEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="fill" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="kt" Storyboard.TargetProperty="X" To="0" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><QuarticEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="fill" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.18"/>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 输入框 -->
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="Background" Value="#0E1116"/>
      <Setter Property="BorderBrush" Value="#262B38"/>
      <Setter Property="CaretBrush" Value="#E7E9EE"/>
      <Setter Property="SelectionBrush" Value="#6E8BFF"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#343B4D"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#6E8BFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="CellEdit" TargetType="TextBox">
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="Background" Value="#0E1116"/>
      <Setter Property="CaretBrush" Value="#E7E9EE"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="AcceptsReturn" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox"><Border Background="{TemplateBinding Background}"><ScrollViewer x:Name="PART_ContentHost"/></Border></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Wrap" TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
    <Style x:Key="MonoCell" TargetType="TextBlock"><Setter Property="FontFamily" Value="{StaticResource Mono}"/><Setter Property="Foreground" Value="#C9CEDA"/></Style>

    <!-- 下拉框 -->
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="b" CornerRadius="6" Padding="10,7" Background="#00000000"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="b" Property="Background" Value="#232838"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="#9DB0FF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="Height" Value="36"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="b" Background="#0E1116" BorderBrush="#262B38" BorderThickness="1" CornerRadius="8">
                      <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="9" Foreground="#8B93A7" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#343B4D"/></Trigger>
                      <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#6E8BFF"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter IsHitTestVisible="False" Margin="12,0,30,0" VerticalAlignment="Center" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
              <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                <Border Background="#161A22" BorderBrush="#2A3040" BorderThickness="1" CornerRadius="10" Margin="0,4,0,0" Padding="4" MaxHeight="320"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                  <ScrollViewer><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 细滚动条 -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Background" Value="#00000000"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border x:Name="t" CornerRadius="4" Background="#262C3A" Margin="2"/>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="t" Property="Background" Value="#3A4256"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track" IsDirectionReversed="False">
                  <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="#262C3A" Margin="2"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <!-- 右键菜单 -->
    <Style x:Key="Cm" TargetType="ContextMenu">
      <Setter Property="OverridesDefaultStyle" Value="True"/>
      <Setter Property="HasDropShadow" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ContextMenu">
            <Border Background="#161A22" BorderBrush="#2A3040" BorderThickness="1" CornerRadius="10" Padding="5" MinWidth="190">
              <StackPanel IsItemsHost="True"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Mi" TargetType="MenuItem">
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Border x:Name="b" CornerRadius="6" Padding="10,8" Background="#00000000">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="{TemplateBinding Tag}" FontFamily="{StaticResource Icons}" FontSize="13" Width="26" VerticalAlignment="Center" Foreground="{TemplateBinding Foreground}"/>
                <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="b" Property="Background" Value="#232838"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 表格 -->
    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="#00000000"/>
      <Setter Property="Foreground" Value="#E7E9EE"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="RowBackground" Value="#00000000"/>
      <Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="#1A1E27"/>
      <Setter Property="HeadersVisibility" Value="Column"/>
      <Setter Property="AutoGenerateColumns" Value="False"/>
      <Setter Property="CanUserResizeRows" Value="False"/>
      <Setter Property="SelectionMode" Value="Single"/>
      <Setter Property="SelectionUnit" Value="FullRow"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridColumnHeader">
            <Border Background="#0F1217" BorderBrush="#1F2430" BorderThickness="0,0,0,1" Padding="14,0" Height="38">
              <ContentPresenter VerticalAlignment="Center" TextBlock.Foreground="#6F7890" TextBlock.FontSize="12"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="Background" Value="#00000000"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#12161E"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#18203A"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridCell">
            <Border Background="#00000000" Padding="14,9"><ContentPresenter VerticalAlignment="Center"/></Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers><Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="#F2F4F8"/></Trigger></Style.Triggers>
    </Style>
  </Window.Resources>

  <Grid x:Name="Root">
    <Grid.ColumnDefinitions><ColumnDefinition Width="236"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

    <!-- ============ 侧栏（父级） -->
    <Border Background="#0C0E13" BorderBrush="#181C24" BorderThickness="0,0,1,0">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="92"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <StackPanel Orientation="Horizontal" Margin="24,28,0,0" VerticalAlignment="Top">
          <Grid Width="32" Height="32">
            <Border CornerRadius="9" Background="{StaticResource AccentGrad}"/>
            <Border CornerRadius="9" Margin="1" Background="#0C0E13" Opacity="0.25"/>
            <TextBlock Text="&#xE7F4;" FontFamily="{StaticResource Icons}" FontSize="15" Foreground="#FFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
            <TextBlock Text="CODEX FLEET" FontFamily="{StaticResource Mono}" FontWeight="Bold" FontSize="13" Foreground="#F2F4F8"/>
            <TextBlock Text="多电脑协同" FontSize="11" Foreground="#5A6274" Margin="0,2,0,0"/>
          </StackPanel>
        </StackPanel>
        <Grid Grid.Row="1">
          <TextBlock Text="WORKSPACE" FontFamily="{StaticResource Mono}" FontSize="10" Foreground="#4A5162" Margin="30,4,0,0"/>
          <Canvas Margin="0,28,0,0">
            <Border x:Name="NavInd" Canvas.Left="12" Width="211" Height="40" CornerRadius="8" Background="#161A23" BorderBrush="#20253200" BorderThickness="1">
              <Border.RenderTransform><TranslateTransform x:Name="NavIndT"/></Border.RenderTransform>
              <Border Width="3" Height="16" CornerRadius="2" Background="{StaticResource AccentGrad}" HorizontalAlignment="Left" Margin="0,0,0,0"/>
            </Border>
          </Canvas>
          <StackPanel x:Name="NavList" Margin="0,28,0,0">
            <RadioButton x:Name="NavQueue" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE8EF;" Content="工程队列"/>
            <RadioButton x:Name="NavAe" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE714;" Content="AE 渲染"/>
            <RadioButton x:Name="NavApps" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE8A9;" Content="软件派工 / 媒体"/>
            <RadioButton x:Name="NavSoftware" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE71D;" Content="软件能力"/>
            <RadioButton x:Name="NavPcs" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE7F4;" Content="集群"/>
            <RadioButton x:Name="NavTasks" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE8FD;" Content="任务"/>
            <RadioButton x:Name="NavRuns" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE9D9;" Content="运行"/>
            <RadioButton x:Name="NavSet" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE713;" Content="设置"/>
          </StackPanel>
        </Grid>
        <Border Grid.Row="2" Margin="14,0,14,16" Padding="14,12" CornerRadius="10" Background="#10131A" BorderBrush="#1A1E27" BorderThickness="1">
          <StackPanel>
            <StackPanel Orientation="Horizontal">
              <Grid Width="8" Height="8" VerticalAlignment="Center"><Ellipse x:Name="SideRing" Fill="#3DDC97" Opacity="0"><Ellipse.RenderTransform><ScaleTransform x:Name="SideRingS" CenterX="4" CenterY="4"/></Ellipse.RenderTransform></Ellipse><Ellipse x:Name="SideDot" Fill="#5A6274"/></Grid>
              <TextBlock x:Name="SideOnline" Margin="9,0,0,0" Text="—" FontSize="12" Foreground="#C9CEDA"/>
            </StackPanel>
            <TextBlock x:Name="SideMaster" Margin="0,7,0,0" FontFamily="{StaticResource Mono}" FontSize="10.5" Foreground="#5A6274" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </Border>
      </Grid>
    </Border>

    <!-- ============ 主区域 -->
    <Grid Grid.Column="1">
      <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/><RowDefinition Height="34"/></Grid.RowDefinitions>
      <Grid>
        <StackPanel Orientation="Horizontal" Margin="36,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="工作区" Foreground="#4A5162" FontSize="12"/>
          <TextBlock Text="  /  " Foreground="#353B49" FontSize="12"/>
          <TextBlock x:Name="Crumb" Text="集群" Foreground="#8B93A7" FontSize="12"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="WinMin" Style="{StaticResource WinBtn}" Content="&#xE921;"/>
          <Button x:Name="WinMax" Style="{StaticResource WinBtn}" Content="&#xE922;"/>
          <Button x:Name="WinClose" Style="{StaticResource WinBtn}" Tag="close" Content="&#xE8BB;"/>
        </StackPanel>
      </Grid>

      <Grid x:Name="PageHost" Grid.Row="1" Margin="36,6,36,0">

        <!-- ===== 页面：集群 -->
        <Grid x:Name="PagePcs" Visibility="Collapsed">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="集群" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock Text="开关打开的电脑参与动态分配；关闭只是暂停，信息会保留。在线状态每分钟自动刷新。" Foreground="#6F7890" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Button x:Name="BtnAdd" Style="{StaticResource Btn}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="添加电脑"/></StackPanel></Button>
              <Button x:Name="BtnSync" Style="{StaticResource Primary}" Margin="10,0,0,0"><StackPanel Orientation="Horizontal"><TextBlock x:Name="SyncIcon" Text="&#xE895;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0" RenderTransformOrigin="0.5,0.5"><TextBlock.RenderTransform><RotateTransform x:Name="SyncRot"/></TextBlock.RenderTransform></TextBlock><TextBlock Text="检查并同步"/></StackPanel></Button>
            </StackPanel>
          </Grid>
          <UniformGrid Grid.Row="1" Columns="4" Margin="0,24,0,0">
            <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18,14" Margin="0,0,12,0">
              <StackPanel><TextBlock Text="在线" Foreground="#6F7890" FontSize="12"/><TextBlock x:Name="StatOnline" Text="—" FontFamily="{StaticResource Mono}" FontSize="24" FontWeight="SemiBold" Margin="0,6,0,0"/><TextBlock x:Name="StatOnlineSub" Text="" Foreground="#5A6274" FontSize="11" Margin="0,2,0,0"/></StackPanel>
            </Border>
            <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18,14" Margin="0,0,12,0">
              <StackPanel><TextBlock Text="可执行（已检查正常）" Foreground="#6F7890" FontSize="12"/><TextBlock x:Name="StatOk" Text="—" FontFamily="{StaticResource Mono}" FontSize="24" FontWeight="SemiBold" Margin="0,6,0,0" Foreground="#3DDC97"/><TextBlock x:Name="StatOkSub" Text="" Foreground="#5A6274" FontSize="11" Margin="0,2,0,0"/></StackPanel>
            </Border>
            <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18,14" Margin="0,0,12,0">
              <StackPanel><TextBlock Text="审查机" Foreground="#6F7890" FontSize="12"/><TextBlock x:Name="StatRev" Text="—" FontSize="20" FontWeight="SemiBold" Margin="0,8,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="StatRevSub" Text="" Foreground="#5A6274" FontSize="11" Margin="0,4,0,0"/></StackPanel>
            </Border>
            <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18,14">
              <StackPanel><TextBlock Text="最近一批" Foreground="#6F7890" FontSize="12"/><TextBlock x:Name="StatRun" Text="—" FontSize="20" FontWeight="SemiBold" Margin="0,8,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="StatRunSub" Text="" Foreground="#5A6274" FontSize="11" Margin="0,4,0,0"/></StackPanel>
            </Border>
          </UniformGrid>
          <Border x:Name="Banner" Grid.Row="2" Margin="0,16,0,0" Padding="16,12" CornerRadius="10" Background="#1D1709" BorderBrush="#3A2D0E" BorderThickness="1" Visibility="Collapsed">
            <Grid>
              <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock Text="&#xE7BA;" FontFamily="{StaticResource Icons}" Foreground="#F2B34B" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <TextBlock Text="还没有生成主控钥匙：第一次使用请到「设置 › 安装」按 1→2→3 做。" Foreground="#E9C27A" VerticalAlignment="Center"/>
              </StackPanel>
              <Button x:Name="BtnBanner" Style="{StaticResource Btn}" Content="前往安装" HorizontalAlignment="Right" Height="30"/>
            </Grid>
          </Border>
          <ScrollViewer Grid.Row="3" Margin="0,20,-16,0" VerticalScrollBarVisibility="Auto">
            <WrapPanel x:Name="CardsPanel" Margin="0,0,0,16"/>
          </ScrollViewer>
        </Grid>

        <!-- ===== 页面：任务 -->
        <!-- 工程队列 -->
        <Grid x:Name="PageQueue" Visibility="Collapsed" Margin="0,0,0,18">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="工程队列" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock x:Name="QueueTime" Text="正在读取共享进度…" Foreground="#8B93A7" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Button x:Name="BtnDaily" Style="{StaticResource Btn}" Content="工作日报" Margin="0,0,10,0"/>
              <Button x:Name="BtnRefreshQueue" Style="{StaticResource Btn}" Content="刷新"/>
              <Button x:Name="BtnGoTasks" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="新建派工"/>
              <Button x:Name="BtnGoApps" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="软件派工" ToolTip="添加 ComfyUI、视频剪切、转码、图片或本机程序任务"/>
              <Button x:Name="BtnGoAe" Style="{StaticResource Primary}" Margin="10,0,0,0" Content="添加 AE 工程"/>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" Margin="0,20,0,14" Padding="18,15" CornerRadius="10" Background="#11151E" BorderBrush="#202632" BorderThickness="1">
            <StackPanel>
              <DockPanel Margin="0,0,0,8">
                <ComboBox x:Name="ProjectFilter" Width="320" HorizontalAlignment="Left" DockPanel.Dock="Left"/>
                <CheckBox x:Name="SoundAlerts" Content="异常声音" VerticalAlignment="Center" Foreground="#CBD2E2" IsChecked="True" DockPanel.Dock="Right"/>
                <TextBlock x:Name="ProjectState" Foreground="#9DB0FF" TextTrimming="CharacterEllipsis" Margin="16,0" VerticalAlignment="Center"/>
              </DockPanel>
              <TextBlock x:Name="StationSummary" Foreground="#9FACBF" TextTrimming="CharacterEllipsis" MaxHeight="70" FontSize="12" Margin="0,0,0,8"/>
              <TextBlock x:Name="QueueCounts" FontSize="16" FontWeight="SemiBold" Foreground="#AAB9FF"/>
              <TextBlock x:Name="QueueAlert" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="42" Foreground="#FF9A89" Margin="0,7,0,0"/>
            </StackPanel>
          </Border>
          <Border Grid.Row="2" CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1">
            <Grid>
              <DataGrid x:Name="GridQueue" IsReadOnly="True" CanUserAddRows="False" Margin="1">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="工程 / 任务" Binding="{Binding title}" Width="1.45*" ElementStyle="{StaticResource Wrap}"/>
                  <DataGridTextColumn Header="工位" Binding="{Binding pc}" Width="103"/>
                  <DataGridTemplateColumn Header="状态" Width="102">
                    <DataGridTemplateColumn.CellTemplate><DataTemplate>
                      <Border Background="{Binding bg}" CornerRadius="5" Padding="8,2" HorizontalAlignment="Left">
                        <TextBlock Text="{Binding state}" Foreground="{Binding fg}"/>
                      </Border>
                    </DataTemplate></DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="尝试" Binding="{Binding tries}" Width="62"/>
                  <DataGridTextColumn Header="当前步骤 / 异常" Binding="{Binding detail}" Width="1.65*" ElementStyle="{StaticResource Wrap}"/>
                  <DataGridTextColumn Header="工程 / 批次" Binding="{Binding batch}" Width="158" ElementStyle="{StaticResource MonoCell}"/>
                </DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="QueueEmpty" Foreground="#8994AA" FontSize="14" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
          </Border>
          <StackPanel Grid.Row="3">
          <WrapPanel x:Name="QueueActions" Margin="0,10,0,0"><Button x:Name="QPause" Tag="pause" Style="{StaticResource Btn}" Padding="10,0" Content="暂停" Margin="0,0,6,4" IsEnabled="False"/><Button x:Name="QResume" Tag="resume" Style="{StaticResource Btn}" Padding="10,0" Content="继续" Margin="0,0,6,4" IsEnabled="False"/><Button x:Name="QCancel" Tag="cancel" Style="{StaticResource Btn}" Padding="10,0" Content="取消" Margin="0,0,6,4" IsEnabled="False"/><Button x:Name="QTop" Tag="top" Style="{StaticResource Btn}" Padding="10,0" Content="插队" Margin="0,0,6,4" IsEnabled="False"/><Button x:Name="QDown" Tag="down" Style="{StaticResource Btn}" Padding="10,0" Content="延后" Margin="0,0,6,4" IsEnabled="False"/><Button x:Name="QRetry" Tag="retry" Style="{StaticResource Btn}" Padding="10,0" Content="重试此项" Margin="0,0,6,4" IsEnabled="False"/><Button x:Name="QFailed" Tag="failed" Style="{StaticResource Btn}" Padding="10,0" Content="重试失败项" Margin="0,0,6,4" IsEnabled="False"/>
            <ComboBox x:Name="QTarget" Width="120" Margin="6,0,6,4" ToolTip="选择转移目标"/>
            <Button x:Name="QMove" Tag="move" Style="{StaticResource Btn}" Padding="10,0" Content="转移" IsEnabled="False" Margin="0,0,0,4"/>
          </WrapPanel>
          <Grid Margin="0,6,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <TextBlock x:Name="QueueDetail" VerticalAlignment="Center" TextWrapping="Wrap" MaxHeight="58" TextTrimming="CharacterEllipsis" Foreground="#AAB3C7" Margin="0,0,12,0"/>
            <Button Grid.Column="1" x:Name="BtnInspect" Style="{StaticResource Btn}" Content="查看批次详情" IsEnabled="False"/>
          </Grid></StackPanel>
        </Grid>

        <!-- AE 工程 -->
        <Grid x:Name="PageSoftware" Visibility="Collapsed" Margin="0,0,0,18">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="软件能力与共享适配" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock x:Name="LibState" Foreground="#9DA9BF" Margin="0,6,0,0" Text="等待工位上报软件信息"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center" HorizontalAlignment="Right">
              <Button x:Name="LibRefresh" Style="{StaticResource Btn}" Content="检测软件"/>
              <Button x:Name="LibUse" Style="{StaticResource Primary}" IsEnabled="False" Margin="10,0,0,0" Content="用选中项派工"/>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" Margin="0,16,0,12" CornerRadius="10" Background="#11151E" BorderBrush="#202632" BorderThickness="1" Padding="14,10">
            <ScrollViewer MaxHeight="135" VerticalScrollBarVisibility="Auto"><TextBlock x:Name="LibHardware" TextWrapping="Wrap" Foreground="#C1CDE4" LineHeight="21" FontSize="13"/></ScrollViewer>
          </Border>
          <WrapPanel Grid.Row="2" Margin="0,0,0,12">
            <ComboBox x:Name="LibView" Width="165" Margin="0,0,10,0"/>
            <ComboBox x:Name="LibStation" Width="144" Margin="0,0,16,0"/>
            <TextBlock VerticalAlignment="Center" Text="搜索" Foreground="#A6B2CD" Margin="0,0,8,0"/>
            <TextBox x:Name="LibSearch" Width="202" MinHeight="38" Padding="8,3" ToolTip="按软件、编号或操作描述筛选"/>
            <TextBlock x:Name="LibCount" Margin="18,0,0,0" Foreground="#AEBDF8" VerticalAlignment="Center"/>
          </WrapPanel>
          <Border Grid.Row="3" CornerRadius="10" Background="#0E1116" BorderBrush="#202632" BorderThickness="1">
            <Grid>
              <DataGrid x:Name="GridLib" Margin="1" SelectionMode="Single" SelectionUnit="FullRow" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False" IsReadOnly="True">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="工位" Binding="{Binding station}" Width="110"/>
                  <DataGridTextColumn Header="软件 / 版本" Binding="{Binding label}" Width="205" ElementStyle="{StaticResource Wrap}"/>
                  <DataGridTextColumn Header="程序编号" Binding="{Binding engine}" Width="130" ElementStyle="{StaticResource Wrap}"/>
                  <DataGridTextColumn Header="接入方式" Binding="{Binding mode}" Width="126"/>
                  <DataGridTextColumn Header="本机能力 / 共享操作" Binding="{Binding detail}" Width="*" MinWidth="180" ElementStyle="{StaticResource Wrap}"/>
                </DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="LibEmpty" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="#99A9C8" Text="还没有匹配的软件，先检测工位或调整筛选"/>
            </Grid>
          </Border>
          <TextBlock Grid.Row="4" x:Name="LibHelp" TextWrapping="Wrap" Foreground="#ACB9D3" Margin="0,12,0,0" FontSize="13" Text="双击软件填写需求。选择共享操作可复用同版本的步骤。仅检测到安装的软件，仍需验证能否在后台执行。"/>
        </Grid>
        <Grid x:Name="PageApps" Visibility="Collapsed" Margin="0,0,0,18">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="本地软件协作" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock Text="一个工程可以混合多种任务，空闲工位按已安装的软件接单。" Foreground="#9DA9BF" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Button x:Name="AppCopy" Style="{StaticResource Btn}" Content="复制选中" IsEnabled="False"/>
              <Button x:Name="AppRemove" Style="{StaticResource Btn}" Margin="8,0,0,0" Content="移除选中" IsEnabled="False"/>
              <Button x:Name="AppRun" Style="{StaticResource Primary}" Margin="10,0,0,0" Content="加入队列" IsEnabled="False"/>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" Margin="0,16,0,14" Padding="16,14" CornerRadius="10" Background="#11151E" BorderBrush="#202632" BorderThickness="1">
            <StackPanel>
              <WrapPanel>
                <TextBlock Text="工程名" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="0,0,8,0"/>
                <TextBox x:Name="AppProject" Width="235" Padding="8,3" MinHeight="38"/>
                <TextBlock Text="最多尝试" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="16,0,8,0"/>
                <TextBox x:Name="AppMax" Text="3" Width="52" Padding="8,3" MinHeight="38"/>
                <TextBlock Text="次 / 项" Foreground="#8F9BB2" VerticalAlignment="Center" Margin="8,0,0,0"/>
                <TextBlock Text="AI 预算" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="16,0,8,0"/>
                <TextBox x:Name="AdaptBudget" Width="95" MinHeight="38" Padding="8,3" MaxLength="10" Text="0" ToolTip="0 不限，按执行端用量回执累计。达到预算后停止新的 AI 调用。"/>
                <TextBlock Text="Token" Foreground="#8F9BB2" VerticalAlignment="Center" Margin="6,0,0,0"/>
              </WrapPanel>
              <WrapPanel Margin="0,12,0,0">
                <ComboBox x:Name="AppMode" Width="144" Margin="0,0,12,0"/>
                <StackPanel x:Name="AppClipOpts" Orientation="Horizontal">
                  <TextBlock Text="起点（秒）" Foreground="#CBD2E2" VerticalAlignment="Center"/>
                  <TextBox x:Name="AppStart" Width="64" Padding="8,3" MinHeight="38" Text="0" Margin="0,0,10,0"/>
                  <TextBlock Text="时长（秒）" Foreground="#CBD2E2" VerticalAlignment="Center"/>
                  <TextBox x:Name="AppSeconds" Width="64" Padding="8,3" MinHeight="38" Text="5" Margin="0,0,10,0"/>
                </StackPanel>
                <StackPanel x:Name="AppMediaOpts" Orientation="Horizontal">
                  <ComboBox x:Name="AppFormat" Width="92" Margin="0,0,10,0"/>
                  <TextBlock Text="尺寸" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="0,0,6,0"/>
                  <TextBox x:Name="AppSize" Width="116" Padding="8,3" MinHeight="38" ToolTip="例如 1280x720，留空保留原尺寸" Margin="0,0,12,0"/>
                </StackPanel>
                <StackPanel x:Name="AppToolOpts" Orientation="Horizontal">
                  <TextBlock Text="本机登记名" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="0,0,6,0"/>
                  <TextBox x:Name="AppTool" Width="148" Padding="8,3" MinHeight="38" Margin="0,0,10,0"/>
                </StackPanel>
                <StackPanel x:Name="AdaptOpts" Orientation="Horizontal" Visibility="Collapsed">
                  <ComboBox x:Name="AdaptEngine" Width="137" Margin="0,0,10,0" ToolTip="自动选择，或在「软件能力」选中其他工具"/>
                  <TextBlock Text="操作" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="0,0,6,0"/>
                  <TextBox x:Name="AdaptGoal" Width="230" MaxLength="300" MinHeight="38" Padding="8,3" ToolTip="例如 水平翻转、提取音频、渲染第1帧"/>
                  <TextBlock Text="输出" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="10,0,6,0"/>
                  <TextBox x:Name="AdaptExt" Width="70" Text="png" MaxLength="10" MinHeight="38" Padding="8,3" Margin="0,0,10,0"/>
                </StackPanel>
                <StackPanel x:Name="AppComfyOpts" Orientation="Horizontal">
                  <Button x:Name="AppGraph" Style="{StaticResource Btn}" Content="选工作流" Margin="0,0,8,0"/>
                  <TextBlock x:Name="AppGraphName" Text="未选择" Width="160" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" Foreground="#B8C4DD"/>
                  <TextBlock Text="输入节点" Foreground="#CBD2E2" VerticalAlignment="Center" Margin="10,0,6,0"/>
                  <TextBox x:Name="AppNode" Width="64" Padding="8,3" MinHeight="38" ToolTip="只有一个 LoadImage 时留空" Margin="0,0,10,0"/>
                </StackPanel>
                <Button x:Name="AppAdd" Style="{StaticResource Btn}" Content="批量添加"/>
                <Button x:Name="AppDirect" Style="{StaticResource Btn}" Content="直接加 JSON" Margin="8,0,0,0"/>
              </WrapPanel>
              <WrapPanel x:Name="AdaptSettings" Margin="0,9,0,0" Visibility="Collapsed">
                <CheckBox x:Name="AdaptAI" Content="首次允许 AI 适配" IsChecked="True" VerticalAlignment="Center" Foreground="#CBD2E2"/>
                <CheckBox x:Name="AdaptAssist" Content="允许 AI 试做" IsChecked="False" Margin="16,0" VerticalAlignment="Center" Foreground="#CBD2E2" ToolTip="仅在选定的软件缺少可复用接口时，在工位工作副本中调用 Codex，每次消耗额度"/>
                <TextBlock Text="可用显存 MB" VerticalAlignment="Center" Foreground="#CBD2E2" Margin="0,0,6,0"/>
                <TextBox x:Name="AdaptVRAM" Width="72" MinHeight="32" Padding="5,1" MaxLength="7" ToolTip="留空不限"/>
                <TextBlock Text="可用内存 MB" VerticalAlignment="Center" Foreground="#CBD2E2" Margin="12,0,6,0"/>
                <TextBox x:Name="AdaptRAM" Width="72" MinHeight="32" Padding="5,1" MaxLength="7" ToolTip="留空不限"/>
              </WrapPanel>
              <TextBlock x:Name="AppGuide" TextWrapping="Wrap" Foreground="#A5B2CB" Margin="0,11,0,0" FontSize="13"/>
            </StackPanel>
          </Border>
          <Border Grid.Row="2" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12">
            <Grid>
              <DataGrid x:Name="GridApps" CanUserAddRows="False" CanUserDeleteRows="False" Margin="1" SelectionMode="Extended" SelectionUnit="FullRow">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="任务" Binding="{Binding label}" Width="110" IsReadOnly="True"/>
                  <DataGridTextColumn Header="输入文件" Binding="{Binding file}" Width="220" IsReadOnly="True" ElementStyle="{StaticResource Wrap}"/>
                  <DataGridTextColumn Header="格式" Binding="{Binding ext}" Width="72" EditingElementStyle="{StaticResource CellEdit}"/>
                  <DataGridTextColumn Header="起点 / 秒" Binding="{Binding start}" Width="86" EditingElementStyle="{StaticResource CellEdit}"/>
                  <DataGridTextColumn Header="时长 / 秒" Binding="{Binding seconds}" Width="86" EditingElementStyle="{StaticResource CellEdit}"/>
                  <DataGridTextColumn Header="尺寸" Binding="{Binding size}" Width="115" EditingElementStyle="{StaticResource CellEdit}"/>
                  <DataGridTextColumn Header="工作流 / 操作" Binding="{Binding detail}" Width="185" ElementStyle="{StaticResource Wrap}" IsReadOnly="True"/>
                  <DataGridTextColumn Header="节点" Binding="{Binding inputNode}" Width="75" EditingElementStyle="{StaticResource CellEdit}"/>
                </DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="AppEmpty" Text="选择上方任务类型，再批量添加文件" Foreground="#93A2BB" VerticalAlignment="Center" HorizontalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
          </Border>
          <TextBlock x:Name="AppHint" Grid.Row="3" Margin="0,12,0,0" Foreground="#9CAAC2" TextWrapping="Wrap"/>
        </Grid>

        <Grid x:Name="PageAe" Visibility="Collapsed" Margin="0,0,0,18">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="AE 渲染" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock Text="一行一项，自动分配到空闲工位。无需 Git，不调用模型。" Foreground="#8994AA" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Button x:Name="BtnAeRemove" Style="{StaticResource Btn}" Content="移除选中" IsEnabled="False"/>
              <Button x:Name="BtnAeAdd" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="添加 .aep"/>
              <Button x:Name="BtnAeRun" Style="{StaticResource Primary}" Margin="10,0,0,0" Content="开始渲染" IsEnabled="False"/>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" Margin="0,20,0,14" Padding="18,14" CornerRadius="10" Background="#11151E" BorderBrush="#202632" BorderThickness="1">
            <StackPanel>
              <StackPanel Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Text="工程名" Foreground="#C9CEDA" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBox x:Name="AeProject" Width="238" Margin="0,0,12,0" Text=""/><TextBlock Text="最多尝试" Foreground="#C9CEDA" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBox x:Name="AeMax" Width="50" Margin="0,0,12,0" Text="3"/><CheckBox x:Name="BackupMp4" Margin="12,0,0,0" Foreground="#CBD2E2" VerticalAlignment="Center" Content="MP4 输出模块失败时改用无损 AVI 转码" ToolTip="需允许至少 2 次尝试，使用中文 AE 无损模板。主控以 H.264 编码，额外占用磁盘。"/></StackPanel>
              <TextBlock Text="填写合成名，或用 #1、#2 指定工程内的渲染队列项。每项只设一个视频输出模块。向右滚动填写验收规格和依赖，多个名称用分号分隔。" Foreground="#CDD5EE" TextWrapping="Wrap"/>
              <TextBlock Text="格式要和 AE 输出模块一致。只发送所选工程和同级 Footage、(Footage) 素材目录，请先收集素材。" Foreground="#9AA5BB" TextWrapping="Wrap" Margin="0,7,0,0"/>
            </StackPanel>
          </Border>
          <Border Grid.Row="2" CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1">
            <Grid>
              <DataGrid x:Name="GridAe" CanUserAddRows="False" CanUserDeleteRows="False" Margin="1" SelectionMode="Extended" SelectionUnit="FullRow">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="工程路径" Binding="{Binding project}" IsReadOnly="True" Width="275" ElementStyle="{StaticResource Wrap}"/>
                  <DataGridTextColumn Header="合成名 / 队列项" Binding="{Binding comp}" Width="160" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
                  <DataGridComboBoxColumn Header="格式" SelectedItemBinding="{Binding ext}" Width="105"/>
                  <DataGridTextColumn Header="输出模块模板（可空）" Binding="{Binding template}" Width="180" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
                <DataGridTextColumn Header="分辨率 1920x1080" Binding="{Binding size}" Width="160" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="总帧数" Binding="{Binding frames}" Width="96" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="时长（秒）" Binding="{Binding seconds}" Width="120" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="必需字体" Binding="{Binding fonts}" Width="180" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="插件文件名" Binding="{Binding plugins}" Width="180" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="必需素材相对路径" Binding="{Binding media}" Width="230" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="AE 版本前缀" Binding="{Binding aeVersion}" Width="140" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="允许黑场（填是）" Binding="{Binding allowBlack}" Width="165" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
                </DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="AeEmpty" Text="点击右上方「添加 .aep」可多选工程" Foreground="#8994AA" FontSize="14" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
          </Border>
          <TextBlock Grid.Row="3" x:Name="AeHint" Foreground="#AAB3C7" Margin="0,14,0,0" TextWrapping="Wrap"/>
        </Grid>
        <Grid x:Name="PageTasks" Visibility="Collapsed">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="任务" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock Text="每行一项。向右滚动可指定输入路径和必交文件。" Foreground="#6F7890" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Button x:Name="BtnTMore" Style="{StaticResource Btn}" Padding="12,0"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE712;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center"/></StackPanel></Button>
              <Button x:Name="BtnTRun" Style="{StaticResource Primary}" Margin="10,0,0,0"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock x:Name="TRunText" Text="下发"/></StackPanel></Button>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" Margin="0,22,0,14" Padding="16,11" CornerRadius="10" Background="#10131A" BorderBrush="#1C2029" BorderThickness="1">
            <StackPanel><StackPanel Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Text="工程名" Foreground="#C9CEDA" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBox x:Name="CodeProject" Width="205" Margin="0,0,12,0" Text=""/><TextBlock Text="最多尝试" Foreground="#C9CEDA" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBox x:Name="CodeMax" Width="50" Margin="0,0,12,0" Text="2"/><TextBlock Text="Token 预算（0 不限）" Foreground="#C9CEDA" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBox x:Name="CodeBudget" Width="100" Margin="0,0,12,0" Text="0"/></StackPanel>
            <Grid>
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="DISPATCH" FontFamily="{StaticResource Mono}" FontSize="10.5" Foreground="#7B8CFF" VerticalAlignment="Center"/>
                <TextBlock Text="动态分配" Margin="10,0,18,0" Foreground="#C9CEDA" VerticalAlignment="Center"/>
                <WrapPanel x:Name="TaskChips" VerticalAlignment="Center"/>
              </StackPanel>
              <TextBlock x:Name="TaskHint" HorizontalAlignment="Right" VerticalAlignment="Center" Foreground="#5A6274" FontSize="12"/>
            </Grid>
            </StackPanel>
          </Border>
          <Border Grid.Row="2" CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1" Margin="0,0,0,18">
            <Grid>
            <StackPanel x:Name="TEmpty" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE8FD;" FontFamily="{StaticResource Icons}" FontSize="28" Foreground="#2A3040" HorizontalAlignment="Center"/>
              <TextBlock Text="点表格第一行直接输入任务，或从右上角 ⋯ 导入任务文件" Foreground="#4A5162" Margin="0,12,0,0"/>
              <TextBlock Text="拆任务时让每个任务只改不重叠的文件，合并时就不会冲突" Foreground="#353B49" FontSize="12" Margin="0,6,0,0" HorizontalAlignment="Center"/>
            </StackPanel>
            <DataGrid x:Name="GridT" CanUserAddRows="True" CanUserDeleteRows="True" Margin="1">
              <DataGrid.Columns>
                <DataGridTextColumn Header="编号" Binding="{Binding id}" Width="130" ElementStyle="{StaticResource MonoCell}" EditingElementStyle="{StaticResource CellEdit}"/>
                <DataGridTextColumn Header="标题" Binding="{Binding title}" Width="150" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
                <DataGridComboBoxColumn Header="优先工位" SelectedItemBinding="{Binding worker}" Width="150"/>
                <DataGridTextColumn Header="任务说明（只允许改哪些文件）" Binding="{Binding prompt}" Width="270" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
                <DataGridTextColumn Header="审查要求（可空）" Binding="{Binding review}" Width="185" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
              <DataGridTextColumn Header="只发送这些路径（分号分隔）" Binding="{Binding include}" Width="225" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
<DataGridTextColumn Header="必交文件（分号分隔）" Binding="{Binding outputs}" Width="200" ElementStyle="{StaticResource Wrap}" EditingElementStyle="{StaticResource CellEdit}"/>
</DataGrid.Columns>
            </DataGrid>
            </Grid>
          </Border>
        </Grid>

        <!-- ===== 页面：运行 -->
        <Grid x:Name="PageRuns" Visibility="Collapsed">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="运行" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock Text="按批次查看工位实况、任务结果和审查意见。" Foreground="#6F7890" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Border Background="#11141A" CornerRadius="9" Padding="3" Margin="0,0,10,0" BorderBrush="#1C2029" BorderThickness="1">
                <StackPanel x:Name="RunSeg" Orientation="Horizontal">
                  <RadioButton Style="{StaticResource Seg}" GroupName="runview" Tag="live" IsChecked="True"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE9D9;" FontFamily="{StaticResource Icons}" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="实况"/></StackPanel></RadioButton>
                  <RadioButton Style="{StaticResource Seg}" GroupName="runview" Tag="table"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8FD;" FontFamily="{StaticResource Icons}" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="任务表"/></StackPanel></RadioButton>
                </StackPanel>
              </Border>
              <ComboBox x:Name="CmbRun" Width="210" FontFamily="{StaticResource Mono}"/>
              <Button x:Name="BtnRunMore" Style="{StaticResource Btn}" Margin="10,0,0,0" Padding="12,0"><TextBlock Text="&#xE712;" FontFamily="{StaticResource Icons}"/></Button>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" Margin="0,22,0,0" Padding="22,18" CornerRadius="12" Background="#11141A" BorderBrush="#1C2029" BorderThickness="1">
            <StackPanel>
              <Grid>
                <StackPanel Orientation="Horizontal">
                  <Grid Width="10" Height="10" VerticalAlignment="Center"><Ellipse x:Name="RunRing" Opacity="0"><Ellipse.RenderTransform><ScaleTransform x:Name="RunRingS" CenterX="5" CenterY="5"/></Ellipse.RenderTransform></Ellipse><Ellipse x:Name="RunDot" Fill="#5A6274"/></Grid>
                  <TextBlock x:Name="RunState" Text="还没有运行记录" FontSize="18" FontWeight="SemiBold" Margin="12,0,0,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="RunMeta" Text="" Foreground="#5A6274" FontFamily="{StaticResource Mono}" FontSize="12" Margin="16,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <StackPanel x:Name="RunCounts" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center"/>
              </Grid>
              <Grid x:Name="ProgTrack" Height="6" Margin="0,16,0,0">
                <Border CornerRadius="3" Background="#1A1F2A"/>
                <Border x:Name="ProgFill" CornerRadius="3" Background="{StaticResource AccentGrad}" HorizontalAlignment="Left" Width="0"/>
              </Grid>
              <TextBlock x:Name="RunWarn" MaxHeight="45" TextTrimming="CharacterEllipsis" Foreground="#E9C27A" FontSize="12" Margin="0,10,0,0" Visibility="Collapsed" TextWrapping="Wrap"/>
            </StackPanel>
          </Border>
          <Grid x:Name="LiveBox" Grid.Row="2" Grid.RowSpan="2" Margin="0,12,0,18">
            <ScrollViewer x:Name="LiveScroll" HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Disabled">
              <Grid x:Name="LiveBoard"/>
            </ScrollViewer>
            <TextBlock x:Name="LiveEmpty" Text="这一批还没有电脑开始执行。" Foreground="#4A5162" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Grid>
          <Border x:Name="LanesBox" Grid.Row="2" Margin="0,12,0,0" Padding="18,12" CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1" Visibility="Collapsed">
            <ScrollViewer MaxHeight="148" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="Lanes"/></ScrollViewer>
          </Border>
          <Grid x:Name="TableBox" Grid.Row="3" Margin="0,12,0,18" Visibility="Collapsed">
            <Grid.ColumnDefinitions><ColumnDefinition Width="1.15*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Border CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1">
              <DataGrid x:Name="GridR" IsReadOnly="True" CanUserAddRows="False" Margin="1">
                <DataGrid.Columns>
                  <DataGridTextColumn Header="任务" Binding="{Binding id}" Width="1.1*" ElementStyle="{StaticResource MonoCell}"/>
                  <DataGridTextColumn Header="电脑" Binding="{Binding pc}" Width="*"/>
                  <DataGridTemplateColumn Header="状态" Width="92">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate>
                        <Border CornerRadius="5" Padding="8,2" HorizontalAlignment="Left" Background="{Binding stateBg}">
                          <TextBlock Text="{Binding state}" Foreground="{Binding stateFg}" FontSize="12"/>
                        </Border>
                      </DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTemplateColumn Header="审查" Width="80">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate><TextBlock Text="{Binding verdict}" Foreground="{Binding verdictFg}"/></DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="文件" Binding="{Binding files}" Width="50" ElementStyle="{StaticResource MonoCell}"/>
                  <DataGridTextColumn Header="用时" Binding="{Binding took}" Width="70" ElementStyle="{StaticResource MonoCell}"/>
                </DataGrid.Columns>
              </DataGrid>
            </Border>
            <Border Grid.Column="2" CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1">
              <Grid>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                <Grid Margin="10,10,10,0">
                  <Border Background="#11141A" CornerRadius="9" Padding="3" HorizontalAlignment="Left">
                    <StackPanel x:Name="ViewSeg" Orientation="Horizontal">
                      <RadioButton Style="{StaticResource Seg}" GroupName="view" Tag="events.jsonl" Content="过程" IsChecked="True"/>
                      <RadioButton Style="{StaticResource Seg}" GroupName="view" Tag="review.md" Content="审查意见"/>
                      <RadioButton Style="{StaticResource Seg}" GroupName="view" Tag="result.md" Content="完成报告"/>
                      <RadioButton Style="{StaticResource Seg}" GroupName="view" Tag="changes.patch" Content="改动"/>
                      <RadioButton Style="{StaticResource Seg}" GroupName="view" Tag="codex-log.txt" Content="日志"/>
                      <RadioButton Style="{StaticResource Seg}" GroupName="view" Tag="task.txt" Content="任务"/>
                    </StackPanel>
                  </Border>
                  <Button x:Name="BtnTaskDir" Style="{StaticResource IconBtn}" Content="&#xE8B7;" HorizontalAlignment="Right" ToolTip="打开这个任务的文件夹"/>
                </Grid>
                <TextBlock x:Name="ViewTitle" Grid.Row="1" Margin="16,12,16,4" Foreground="#5A6274" FontFamily="{StaticResource Mono}" FontSize="11"/>
                <TextBox x:Name="TxtView" Grid.Row="2" Margin="6,0,6,6" IsReadOnly="True" BorderThickness="0" Background="#00000000" FontFamily="{StaticResource Mono}" FontSize="12" Height="Auto" Padding="10,8"
                         TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Foreground="#C9CEDA"/>
                <ScrollViewer x:Name="ProcView" Grid.Row="2" Margin="0,0,4,6" Padding="16,4,12,8" VerticalScrollBarVisibility="Auto" Visibility="Collapsed"/>
              </Grid>
            </Border>
          </Grid>
        </Grid>

        <!-- ===== 页面：设置 -->
        <Grid x:Name="PageSet" Visibility="Collapsed">
          <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Grid>
            <StackPanel>
              <TextBlock Text="设置" FontSize="26" FontWeight="SemiBold" Foreground="#F2F4F8"/>
              <TextBlock Text="平时只需要在「项目」里选项目文件夹。改了审查机或参数后，回到集群点「检查并同步」。" Foreground="#6F7890" Margin="0,6,0,0"/>
            </StackPanel>
            <Button x:Name="BtnSaveSet" Style="{StaticResource Primary}" HorizontalAlignment="Right" VerticalAlignment="Center"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="保存设置"/></StackPanel></Button>
          </Grid>
          <Border Grid.Row="1" Margin="0,22,0,0" Background="#11141A" CornerRadius="10" Padding="4" HorizontalAlignment="Left" BorderBrush="#1C2029" BorderThickness="1">
            <StackPanel x:Name="SetSeg" Orientation="Horizontal">
              <RadioButton Style="{StaticResource Seg}" GroupName="set" Tag="SetProj" Content="项目" IsChecked="True" Height="32" Padding="18,0"/>
              <RadioButton Style="{StaticResource Seg}" GroupName="set" Tag="SetRev" Content="审查" Height="32" Padding="18,0"/>
              <RadioButton Style="{StaticResource Seg}" GroupName="set" Tag="SetInst" Content="安装" Height="32" Padding="18,0"/>
              <RadioButton Style="{StaticResource Seg}" GroupName="set" Tag="SetAdv" Content="高级" Height="32" Padding="18,0"/>
            </StackPanel>
          </Border>
          <ScrollViewer Grid.Row="2" Margin="0,18,0,0" VerticalScrollBarVisibility="Auto">
            <Grid MaxWidth="820" HorizontalAlignment="Left" Margin="0,0,0,24">
              <StackPanel x:Name="SetProj">
                <TextBlock Text="项目文件夹" FontWeight="SemiBold" FontSize="14"/>
                <TextBlock Text="放在 NAS 上的 Git 仓库。子机器只拿到最后一次提交的内容。" Foreground="#5A6274" FontSize="12" Margin="0,4,0,10"/>
                <Grid><TextBox x:Name="TxtRepo" Margin="0,0,110,0" FontFamily="{StaticResource Mono}"/><Button x:Name="BtnBrowse" Style="{StaticResource Btn}" Content="选择…" HorizontalAlignment="Right" Width="100"/></Grid>
                <TextBlock Text="每台电脑同时执行的任务数" FontWeight="SemiBold" FontSize="14" Margin="0,28,0,0"/>
                <TextBlock Text="1 最稳。电脑配置好、任务轻可以设 2。动态分配会把任务填满所有空位，先空下来的电脑先拿下一个任务。" Foreground="#5A6274" FontSize="12" Margin="0,4,0,10" TextWrapping="Wrap"/>
                <StackPanel Orientation="Horizontal"><TextBox x:Name="TxtSlots" Width="80" FontFamily="{StaticResource Mono}"/><TextBlock Text="个 / 台（1–4）" Foreground="#5A6274" VerticalAlignment="Center" Margin="12,0,0,0"/></StackPanel>
                <TextBlock Text="登录后恢复工程" FontWeight="SemiBold" FontSize="14" Margin="0,28,0,0"/>
                <TextBlock Text="登录主控账号时打开管理面板，自动检查未完成任务。只恢复本版批次，保留手动暂停。" Foreground="#8994AA" FontSize="12" Margin="0,4,0,10" TextWrapping="Wrap"/>
                <Button x:Name="BtnLogin" Style="{StaticResource Btn}" Content="启用登录恢复" HorizontalAlignment="Left"/>
                <TextBlock Text="FFmpeg 路径（可选）" FontWeight="SemiBold" FontSize="14" Margin="0,20,0,6"/>
                <TextBox x:Name="TxtFFmpeg" FontFamily="{StaticResource Mono}" ToolTip="留空自动查找，或填写本机 ffmpeg.exe 的完整路径"/>
              </StackPanel>
              <StackPanel x:Name="SetRev" Visibility="Collapsed">
                <TextBlock Text="审查机" FontWeight="SemiBold" FontSize="14"/>
                <TextBlock Text="要装好 Claude Code 并登录。不在线时自动跳过审查，不会卡住任务。" Foreground="#5A6274" FontSize="12" Margin="0,4,0,10"/>
                <ComboBox x:Name="CmbRev" Width="380" HorizontalAlignment="Left"/>
                <TextBlock Text="同时审查数" FontWeight="SemiBold" FontSize="14" Margin="0,28,0,0"/>
                <TextBlock Text="审查和下一个任务同时进行。审查机能同时审几个任务（1–4）。" Foreground="#5A6274" FontSize="12" Margin="0,4,0,10"/>
                <TextBox x:Name="TxtRevSlots" Width="80" HorizontalAlignment="Left" FontFamily="{StaticResource Mono}"/>
                <TextBlock Text="默认审查要求" FontWeight="SemiBold" FontSize="14" Margin="0,28,0,0"/>
                <TextBlock Text="任务没写审查要求时用这段。例如：从审美角度看配色、排版、字体是否统一好看。" Foreground="#5A6274" FontSize="12" Margin="0,4,0,10"/>
                <TextBox x:Name="TxtRevDefault" Height="150" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top"/>
              </StackPanel>
              <StackPanel x:Name="SetInst" Visibility="Collapsed">
                <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18" Margin="0,0,0,10">
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Border Width="28" Height="28" CornerRadius="14" Background="#1A2140" VerticalAlignment="Top"><TextBlock Text="1" FontFamily="{StaticResource Mono}" Foreground="#9DB0FF" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                    <StackPanel Grid.Column="1"><TextBlock Text="生成主控钥匙" FontWeight="SemiBold" FontSize="14"/><TextBlock x:Name="LblInit" Foreground="#5A6274" FontSize="12" Margin="0,4,0,0"/></StackPanel>
                    <Button x:Name="BtnInit" Grid.Column="2" Style="{StaticResource Btn}" Content="生成钥匙" VerticalAlignment="Center"/>
                  </Grid>
                </Border>
                <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18" Margin="0,0,0,10">
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Border Width="28" Height="28" CornerRadius="14" Background="#1A2140" VerticalAlignment="Top"><TextBlock Text="2" FontFamily="{StaticResource Mono}" Foreground="#9DB0FF" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                    <StackPanel Grid.Column="1"><TextBlock Text="每台子机器运行一键安装" FontWeight="SemiBold" FontSize="14"/><TextBlock Text="在子机器上打开 NAS 的「2-子机器」文件夹，双击「一键安装（双击运行）.bat」。装好后会出现在集群里。" Foreground="#5A6274" FontSize="12" Margin="0,4,12,0" TextWrapping="Wrap"/></StackPanel>
                    <Button x:Name="BtnOpenWorker" Grid.Column="2" Style="{StaticResource Btn}" Content="打开文件夹" VerticalAlignment="Center"/>
                  </Grid>
                </Border>
                <Border Background="#11141A" BorderBrush="#1C2029" BorderThickness="1" CornerRadius="12" Padding="18" Margin="0,0,0,10">
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Border Width="28" Height="28" CornerRadius="14" Background="#1A2140" VerticalAlignment="Top"><TextBlock Text="3" FontFamily="{StaticResource Mono}" Foreground="#9DB0FF" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                    <StackPanel Grid.Column="1"><TextBlock Text="反向连接（可选）" FontWeight="SemiBold" FontSize="14"/><TextBlock Text="只有连在另一台无线路由器下、主控连不进去的电脑才需要。主控上做一次，会弹管理员确认。" Foreground="#5A6274" FontSize="12" Margin="0,4,12,0" TextWrapping="Wrap"/></StackPanel>
                    <Button x:Name="BtnTunnel" Grid.Column="2" Style="{StaticResource Btn}" Content="启用反向连接" VerticalAlignment="Center"/>
                  </Grid>
                </Border>
                <TextBlock x:Name="LblMe" Foreground="#5A6274" FontFamily="{StaticResource Mono}" FontSize="11" Margin="4,10,0,0" TextWrapping="Wrap"/>
              </StackPanel>
              <StackPanel x:Name="SetAdv" Visibility="Collapsed">
                <TextBlock Text="Codex 参数" FontWeight="SemiBold" FontSize="14"/>
                <TextBlock Text="子机器执行 codex 时的参数。改了要回集群点「检查并同步」。" Foreground="#5A6274" FontSize="12" Margin="0,4,0,10"/>
                <TextBox x:Name="TxtCodexArgs" FontFamily="{StaticResource Mono}"/>
                <TextBlock Text="Claude 参数" FontWeight="SemiBold" FontSize="14" Margin="0,24,0,0"/>
                <TextBox x:Name="TxtClaudeArgs" FontFamily="{StaticResource Mono}" Margin="0,10,0,0"/>
                <StackPanel Orientation="Horizontal" Margin="0,24,0,0">
                  <StackPanel><TextBlock Text="任务超时（分钟）" FontWeight="SemiBold" FontSize="14"/><TextBox x:Name="TxtTaskTO" Width="120" HorizontalAlignment="Left" Margin="0,10,0,0" FontFamily="{StaticResource Mono}"/></StackPanel>
                  <StackPanel Margin="40,0,0,0"><TextBlock Text="审查超时（分钟）" FontWeight="SemiBold" FontSize="14"/><TextBox x:Name="TxtRevTO" Width="120" HorizontalAlignment="Left" Margin="0,10,0,0" FontFamily="{StaticResource Mono}"/></StackPanel>
                </StackPanel>
              </StackPanel>
            </Grid>
          </ScrollViewer>
        </Grid>
      </Grid>

      <!-- 控制台抽屉 -->
      <Border x:Name="Console" Grid.Row="1" VerticalAlignment="Bottom" Height="300" Background="#0B0D11" BorderBrush="#232836" BorderThickness="0,1,0,0" Visibility="Collapsed">
        <Border.RenderTransform><TranslateTransform x:Name="ConsoleT" Y="300"/></Border.RenderTransform>
        <Grid>
          <Grid.RowDefinitions><RowDefinition Height="40"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <StackPanel Orientation="Horizontal" Margin="20,0,0,0" VerticalAlignment="Center">
            <TextBlock Text="CONSOLE" FontFamily="{StaticResource Mono}" FontSize="11" Foreground="#7B8CFF" VerticalAlignment="Center"/>
            <TextBlock Text="检查、同步、下发的完整输出。出问题时复制给负责的人。" Foreground="#5A6274" FontSize="12" Margin="14,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,12,0">
            <Button x:Name="BtnLogCopy" Style="{StaticResource IconBtn}" Content="&#xE8C8;" ToolTip="复制全部"/>
            <Button x:Name="BtnLogClear" Style="{StaticResource IconBtn}" Content="&#xE74D;" ToolTip="清空"/>
            <Button x:Name="BtnLogClose" Style="{StaticResource IconBtn}" Content="&#xE70D;" ToolTip="收起"/>
          </StackPanel>
          <TextBox x:Name="TxtLog" Grid.Row="1" Margin="10,0,10,10" IsReadOnly="True" BorderThickness="0" Background="#00000000" FontFamily="{StaticResource Mono}" FontSize="12"
                   Foreground="#AEB5C4" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" VerticalContentAlignment="Top"/>
        </Grid>
      </Border>

      <!-- 通知 -->
      <StackPanel x:Name="Toasts" Grid.Row="1" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,28,20" Width="360"/>

      <!-- 状态栏 -->
      <Border Grid.Row="2" Background="#0C0E13" BorderBrush="#181C24" BorderThickness="0,1,0,0">
        <Grid>
          <Canvas x:Name="BusyTrack" Height="2" VerticalAlignment="Top" ClipToBounds="True" Visibility="Hidden">
            <Rectangle x:Name="BusyBar" Width="220" Height="2">
              <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#006E8BFF" Offset="0"/><GradientStop Color="#FF7B8CFF" Offset="0.5"/><GradientStop Color="#009A6BFF" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
              <Rectangle.RenderTransform><TranslateTransform x:Name="BusyT"/></Rectangle.RenderTransform>
            </Rectangle>
          </Canvas>
          <StackPanel Orientation="Horizontal" Margin="20,0,0,0" VerticalAlignment="Center">
            <Ellipse x:Name="StatusDot" Width="6" Height="6" Fill="#5A6274" VerticalAlignment="Center"/>
            <TextBlock x:Name="StatusText" Text="就绪" Foreground="#8B93A7" FontSize="12" Margin="10,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <Button x:Name="BtnConsole" HorizontalAlignment="Right" Style="{StaticResource Btn}" Background="#00000000" BorderBrush="#00000000" Height="26" Margin="0,0,10,0" Padding="10,0">
            <StackPanel Orientation="Horizontal">
              <Ellipse x:Name="ConsoleBadge" Width="6" Height="6" Fill="#FF5D6C" Margin="0,0,8,0" VerticalAlignment="Center" Visibility="Collapsed"/>
              <TextBlock Text="&#xE756;" FontFamily="{StaticResource Icons}" FontSize="11" VerticalAlignment="Center" Foreground="#8B93A7" Margin="0,0,8,0"/>
              <TextBlock Text="控制台" FontSize="12" Foreground="#8B93A7"/>
            </StackPanel>
          </Button>
        </Grid>
      </Border>
    </Grid>

    <!-- 对话框遮罩 -->
    <Grid x:Name="Dlg" Grid.ColumnSpan="2" Visibility="Collapsed">
      <Border x:Name="DlgDim" Background="#C0050608" Opacity="0"/>
      <Border x:Name="DlgCard" Width="540" HorizontalAlignment="Center" VerticalAlignment="Center" Background="#12151C" BorderBrush="#2A3040" BorderThickness="1" CornerRadius="14" Padding="28,24" RenderTransformOrigin="0.5,0.5">
        <Border.RenderTransform><TransformGroup><ScaleTransform x:Name="DlgS"/><TranslateTransform x:Name="DlgT"/></TransformGroup></Border.RenderTransform>
        <ContentControl x:Name="DlgBody"/>
      </Border>
    </Grid>
  </Grid>
</Window>
'@

$window = [Windows.Markup.XamlReader]::Parse($Xaml)
$UI = @{}
foreach ($m in [regex]::Matches($Xaml, 'x:Name="([^"]+)"')) { $n = $m.Groups[1].Value; if (-not $UI.ContainsKey($n)) { $o = $window.FindName($n); if ($o) { $UI[$n] = $o } } }

# ================================================================== 工具
function Brush([string]$hex) { (New-Object Windows.Media.BrushConverter).ConvertFromString($hex) }
function Color([string]$hex) { [Windows.Media.ColorConverter]::ConvertFromString($hex) }
function X([string]$s) { [Security.SecurityElement]::Escape("$s").Replace("`r", '').Replace("`n", '&#10;') }
$NS = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
function Parse-Frag([string]$x) { [Windows.Markup.XamlReader]::Parse($x) }
$Motion = [bool][Windows.SystemParameters]::ClientAreaAnimation
$Ease = New-Object Windows.Media.Animation.QuarticEase; $Ease.EasingMode = 'EaseOut'; $Ease.Freeze()
function Ani([double]$to, [int]$ms, $from = $null, [int]$delay = 0) {
  $a = New-Object Windows.Media.Animation.DoubleAnimation
  $a.To = $to; if ($null -ne $from) { $a.From = [double]$from }
  if (-not $Motion) { $ms = 0; $delay = 0 }
  $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
  $a.BeginTime = [TimeSpan]::FromMilliseconds($delay); $a.EasingFunction = $Ease
  return , $a
}
function Ani-Color([string]$to, [int]$ms) {
  $a = New-Object Windows.Media.Animation.ColorAnimation
  $a.To = Color $to; $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($(if ($Motion) { $ms } else { 0 }))); $a.EasingFunction = $Ease
  return , $a
}
# 呼吸光圈：在线 / 运行中
function Start-Pulse($ring, $scale, [string]$color, [double]$max = 2.6) {
  $ring.Fill = Brush $color
  if (-not $Motion) { return }
  foreach ($p in @([Windows.Media.ScaleTransform]::ScaleXProperty, [Windows.Media.ScaleTransform]::ScaleYProperty)) {
    $a = Ani $max 1600 1; $a.EasingFunction = $null; $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever; $scale.BeginAnimation($p, $a)
  }
  $o = Ani 0 1600 0.55; $o.EasingFunction = $null; $o.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
  $ring.BeginAnimation([Windows.UIElement]::OpacityProperty, $o)
}
function Stop-Pulse($ring, $scale) {
  $scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $null); $scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
  $ring.BeginAnimation([Windows.UIElement]::OpacityProperty, $null); $ring.Opacity = 0
}
function Slide-In($el, [int]$delay = 0, [double]$dy = 10) {
  $t = New-Object Windows.Media.TranslateTransform; $el.RenderTransform = $t
  $el.Opacity = 0
  $el.BeginAnimation([Windows.UIElement]::OpacityProperty, (Ani 1 260 0 $delay))
  $t.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani 0 320 $dy $delay))
}

# ================================================================== 配置读写
function Read-JsonFile([string]$p) { $o = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($p, $Utf8)); $o }
function Write-JsonFile($obj, [string]$p) { [IO.File]::WriteAllText($p, (ConvertTo-Json -InputObject $obj -Depth 10), $Utf8) }
function Set-Prop($o, [string]$name, $value) { if ($o.PSObject.Properties[$name]) { $o.$name = $value } else { $o | Add-Member -NotePropertyName $name -NotePropertyValue $value } }
function Is-On($w) { -not ($w.PSObject.Properties['enabled'] -and $w.enabled -eq $false) }
function Load-Cfg {
  $script:Cfg = Read-JsonFile $CfgPath
  if (-not $Cfg.PSObject.Properties['workers'] -or -not $Cfg.workers) { Set-Prop $Cfg 'workers' @() }
  $script:Cfg.workers = @($Cfg.workers)
}
function Save-Cfg { $Cfg.workers = @($Cfg.workers); Write-JsonFile $Cfg $CfgPath }
function Workers { @($Cfg.workers) }
function Find-Worker([string]$name) { Workers | Where-Object { $_.name -eq $name } | Select-Object -First 1 }
function Display-Name($w) { if ($w.note) { ($w.note -split '\s')[0] } else { $w.name } }
function Name-Of([string]$id) { $w = Find-Worker $id; if ($w) { Display-Name $w } elseif ($id -eq 'review') { '审查机' } else { $id } }
function Review-On { $Cfg.reviewer -and $Cfg.reviewer.host -and (Is-On $Cfg.reviewer) }
function Is-Reviewer($w) { (Review-On) -and $Cfg.reviewer.host -eq $w.host -and "$($Cfg.reviewer.user)" -eq "$($w.user)" }
function To-Unc([string]$p) {
  if ($p -match '^([A-Za-z]):[\\/]?(.*)$') {
    $drv = Get-PSDrive -Name $Matches[1] -ErrorAction SilentlyContinue
    if ($drv -and $drv.DisplayRoot -like '\\*') { return ($drv.DisplayRoot.TrimEnd('\') + '\' + ($Matches[2] -replace '/', '\')).TrimEnd('\') }
  }
  return $p
}

# ---- IP 登记：子机器每 10 分钟把自己的 IP 写到 NAS 的 _nodes 文件夹
$script:NewPcs = @()
function Registry-Dir { if ($Cfg.PSObject.Properties['registryDir'] -and $Cfg.registryDir) { $Cfg.registryDir } else { Join-Path (Split-Path $Kit -Parent) '_nodes' } }
function Read-Registry {
  $d = Registry-Dir
  if (-not (Test-Path -LiteralPath $d)) { return @() }
  @(Get-ChildItem -LiteralPath $d -Filter '*.json' | ForEach-Object { try { Read-JsonFile $_.FullName } catch {} } | Where-Object { $_.computer -and $_.ip })
}
function Match-Registry($node, $entries) {
  if (-not $node -or $node.host -eq 'local') { return $null }
  foreach ($e in $entries) { if ($node.PSObject.Properties['computer'] -and $node.computer -and $node.computer -eq $e.computer) { return $e } }
  foreach ($e in $entries) { if ($node.note -and ("$($node.note)" -match ('(^|[^A-Za-z0-9-])' + [regex]::Escape($e.computer) + '($|[^A-Za-z0-9-])'))) { return $e } }
  foreach ($e in $entries) { if ($node.host -eq $e.ip -and $node.user -eq $e.user) { return $e } }
  return $null
}
function Entry-Age($e) { try { ((Get-Date) - [datetime]$e.time).TotalMinutes } catch { 99999 } }
function Sync-Registry {
  $entries = Read-Registry
  $changes = @(); $used = @{}
  $nodes = @(Workers); if ($Cfg.reviewer -and $Cfg.reviewer.host) { $nodes += $Cfg.reviewer }
  foreach ($n in $nodes) {
    $e = Match-Registry $n $entries
    if (-not $e) { continue }
    $used[$e.computer] = 1
    if (-not ($n.PSObject.Properties['computer'] -and $n.computer -eq $e.computer)) { Set-Prop $n 'computer' $e.computer; $changes += '' }
    if ((Entry-Age $e) -lt 14 * 1440 -and $n.host -ne $e.ip) {
      $changes += "$(if ($n.name -eq 'review') { '审查机' } else { Display-Name $n }) $($n.host) → $($e.ip)"
      $n.host = $e.ip
    }
  }
  $mine = @(Get-MyIPs)
  if ($mine -and $Cfg.master -and $mine -notcontains "$($Cfg.master.host)") { Set-Prop $Cfg.master 'host' $mine[0]; $changes += '' }
  if ($changes) { Save-Cfg }
  Write-MasterInfo
  $script:NewPcs = @($entries | Where-Object { -not $used.ContainsKey($_.computer) -and (Entry-Age $_) -lt 7 * 1440 })
  return @($changes | Where-Object { $_ })
}
# 读网卡很慢（每次 1–3 秒），缓存 5 分钟
$script:IpCache = $null; $script:IpTime = [datetime]::MinValue
function Get-MyIPs {
  if ($script:IpCache -and ((Get-Date) - $script:IpTime).TotalMinutes -lt 5) { return $script:IpCache }
  $script:IpCache = @(Read-MyIPs); $script:IpTime = Get-Date
  return $script:IpCache
}
function Read-MyIPs {
  $ips = @()
  foreach ($ipc in Get-NetIPConfiguration -ErrorAction SilentlyContinue) {
    if ($ipc.IPv4DefaultGateway -and $ipc.NetAdapter.Status -eq 'Up') { foreach ($a in @($ipc.IPv4Address)) { if ($a.IPAddress -notmatch '^(127|169\.254|198\.1[89])\.') { $ips += $a.IPAddress } } }
  }
  return $ips
}
# ---- 反向连接：见 2-子机器\tunnel.ps1
function Tunnel-Dir { Join-Path (Registry-Dir) 'tunnel' }
function Tunnel-Of($w) {
  if (-not ($w.PSObject.Properties['computer'] -and $w.computer)) { return $null }
  $f = Join-Path (Tunnel-Dir) "$($w.computer).json"
  if (Test-Path -LiteralPath $f) { try { (Read-JsonFile $f).port } catch { $null } } else { $null }
}
function Write-MasterInfo {
  try {
    $d = Tunnel-Dir; if (-not (Test-Path -LiteralPath $d)) { return }
    $ips = @(Get-MyIPs); $ips = @($ips | Where-Object { $_ -like '192.168.*' }) + @($ips | Where-Object { $_ -notlike '192.168.*' }); if (-not $ips) { return }
    $f = Join-Path $d '_master.json'
    if (Test-Path -LiteralPath $f) { $old = Read-JsonFile $f; if ($old.ip -eq $ips[0] -and $old.user -eq $env:USERNAME) { return } }
    Write-JsonFile ([pscustomobject]@{ computer = $env:COMPUTERNAME; user = $env:USERNAME; ip = $ips[0]; ips = $ips; time = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }) $f
  } catch {}
}
function Sync-AndTell { $ch = @(Sync-Registry); if ($ch.Count) { Toast ('IP 已自动更新：' + ($ch -join '；')) 'info' } }

# ---- 每台电脑最近一次的状态（主控工作目录里，重开面板也在）
$script:Status = @{}
function Status-File { Join-Path $Cfg.masterRoot 'node-status.json' }
function Load-Status {
  $f = Status-File
  if (Test-Path -LiteralPath $f) { try { (Read-JsonFile $f).PSObject.Properties | ForEach-Object { $script:Status[$_.Name] = $_.Value } } catch {} }
}
function Save-Status {
  try {
    New-Item -ItemType Directory -Force -Path $Cfg.masterRoot | Out-Null
    $o = New-Object psobject; foreach ($k in $Status.Keys) { $o | Add-Member -NotePropertyName $k -NotePropertyValue $Status[$k] }
    Write-JsonFile $o (Status-File)
  } catch {}
}
function Set-NodeStatus([string]$name, [string]$state, [string]$text) {
  $script:Status[$name] = [pscustomobject]@{ state = $state; text = $text; time = (Get-Date).ToString('MM-dd HH:mm') }
}

# ================================================================== 通知 / 状态栏 / 控制台
$Kinds = @{ ok = '#3DDC97'; err = '#FF5D6C'; warn = '#F2B34B'; info = '#7B8CFF'; idle = '#5A6274' }
function Set-Status([string]$s, [string]$kind = 'idle') { $UI.StatusText.Text = $s; $UI.StatusDot.Fill = Brush $Kinds[$kind] }
function Toast([string]$text, [string]$kind = 'info', [int]$sec = 4) {
  $icon = @{ ok = '&#xE73E;'; err = '&#xEA39;'; warn = '&#xE7BA;'; info = '&#xE946;' }[$kind]
  $t = Parse-Frag @"
<Border $NS Background="#161A22" BorderBrush="#2A3040" BorderThickness="1" CornerRadius="10" Margin="0,8,0,0" Padding="14,12">
  <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="26"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <TextBlock Text="$icon" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Foreground="$($Kinds[$kind])" FontSize="13" Margin="0,2,0,0"/>
    <TextBlock Grid.Column="1" Text="$(X $text)" Foreground="#D6DAE3" TextWrapping="Wrap" FontSize="12.5" LineHeight="19"/>
  </Grid>
</Border>
"@
  [void]$UI.Toasts.Children.Add($t)
  $tt = New-Object Windows.Media.TranslateTransform; $t.RenderTransform = $tt
  $t.BeginAnimation([Windows.UIElement]::OpacityProperty, (Ani 1 220 0))
  $tt.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, (Ani 0 320 28))
  while ($UI.Toasts.Children.Count -gt 4) { $UI.Toasts.Children.RemoveAt(0) }
  $tm = New-Object Windows.Threading.DispatcherTimer; $tm.Interval = [TimeSpan]::FromSeconds($sec); $tm.Tag = @{ el = $t; phase = 0 }
  $tm.Add_Tick({
      $s = $this.Tag
      if ($s.phase -eq 0) { $s.phase = 1; $s.el.BeginAnimation([Windows.UIElement]::OpacityProperty, (Ani 0 200)); $this.Interval = [TimeSpan]::FromMilliseconds(240) }
      else { $this.Stop(); [void]$UI.Toasts.Children.Remove($s.el) }
    })
  $tm.Start()
}
function Log([string]$s) { $UI.TxtLog.AppendText($s); $UI.TxtLog.ScrollToEnd() }
$script:ConsoleOpen = $false
function Toggle-Console([bool]$open) {
  $script:ConsoleOpen = $open
  if ($open) { $UI.Console.Visibility = 'Visible'; $UI.ConsoleBadge.Visibility = 'Collapsed'; $UI.ConsoleT.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani 0 300)); $UI.TxtLog.ScrollToEnd() }
  else { $UI.ConsoleT.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani 300 220)) }
}
# 状态栏顶部的流光进度线
function Set-Busy([bool]$on) {
  $UI.BtnAeRun.IsEnabled = (!$on -and $AeTable.Rows.Count -gt 0)
  $UI.BtnTRun.IsEnabled = !$on
  $UI.AppRun.IsEnabled=(!$on -and $AppTable.Rows.Count -gt 0)
  if ($on) {
    $UI.BusyTrack.Visibility = 'Visible'
    $a = Ani ($UI.BusyTrack.ActualWidth + 40) 1400 -260; $a.EasingFunction = $null; $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $UI.BusyT.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $a)
    $r = Ani 360 900 0; $r.EasingFunction = $null; $r.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    if ($script:BusySync) { $UI.SyncRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $r) }
  }
  else {
    $UI.BusyTrack.Visibility = 'Hidden'; $UI.BusyT.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null)
    $UI.SyncRot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
  }
}

# ================================================================== 对话框（窗口内浮层）
$script:DlgOk = $null
function Show-Dialog($content, [scriptblock]$onOk = $null) {
  $UI.DlgBody.Content = $content; $script:DlgOk = $onOk
  $UI.Dlg.Visibility = 'Visible'
  $UI.DlgDim.BeginAnimation([Windows.UIElement]::OpacityProperty, (Ani 1 200 0))
  $UI.DlgCard.BeginAnimation([Windows.UIElement]::OpacityProperty, (Ani 1 200 0))
  $UI.DlgS.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, (Ani 1 260 0.96)); $UI.DlgS.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, (Ani 1 260 0.96))
  $UI.DlgT.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani 0 260 8))
}
function Close-Dialog { $UI.Dlg.Visibility = 'Collapsed'; $UI.DlgBody.Content = $null; $script:DlgOk = $null }
# 确认框：$onOk 在用户点确认后执行（用 $script: 变量传参数）
function Confirm([string]$title, [string]$text, [string]$okText, [scriptblock]$onOk, [switch]$Danger) {
  $c = Parse-Frag @"
<StackPanel $NS>
  <TextBlock Text="$(X $title)" FontSize="18" FontWeight="SemiBold" Foreground="#F2F4F8"/>
  <TextBlock Text="$(X $text)" Foreground="#A3AABB" TextWrapping="Wrap" Margin="0,12,0,0" LineHeight="21"/>
  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,26,0,0">
    <Button x:Name="No" Content="取消" Style="{DynamicResource Btn}" Width="96"/>
    <Button x:Name="Yes" Content="$(X $okText)" Style="{DynamicResource $(if ($Danger) { 'Danger' } else { 'Primary' })}" Margin="10,0,0,0" MinWidth="110"/>
  </StackPanel>
</StackPanel>
"@
  $c.FindName('No').Add_Click({ Close-Dialog })
  $c.FindName('Yes').Add_Click({ $cb = $script:DlgOk; Close-Dialog; if ($cb) { & $cb } })
  Show-Dialog $c $onOk
}
function Msg([string]$text, [string]$kind = 'warn') { Toast $text $kind 6 }

# ================================================================== 后台执行 fleet.ps1
$script:Proc = $null; $script:OnDone = $null; $script:Silent = $false
$procTimer = New-Object Windows.Threading.DispatcherTimer; $procTimer.Interval = [TimeSpan]::FromSeconds(1)
function Read-Shared([string]$p) {
  if (-not (Test-Path -LiteralPath $p)) { return '' }
  $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
  try { $sr = New-Object IO.StreamReader($fs, $Oem); return $sr.ReadToEnd() } finally { $fs.Dispose() }
}
function Is-Busy { $script:Proc -and -not $script:Proc.HasExited }
# $onDone 收到两个参数：输出文字、退出码；-Silent：后台自动任务，不写控制台、不改状态栏
function Start-Fleet([string]$fleetArgs, [string]$title, [scriptblock]$onDone = $null, [switch]$Silent) {
  if (Is-Busy) { if (-not $Silent) { Toast "正在$($script:ProcTitle)，请等它完成。" 'warn' }; return $false }
  $script:OutFile = [IO.Path]::GetTempFileName(); $script:ErrFile = [IO.Path]::GetTempFileName()
  $script:ProcTitle = $title; $script:OnDone = $onDone; $script:Silent = [bool]$Silent; $script:Shown = 0
  if (-not $Silent) { Log "`r`n━━ $title  $((Get-Date).ToString('MM-dd HH:mm:ss'))`r`n"; Set-Status "正在$title…" 'info'; Set-Busy $true }
  $cfgArg = if ($ConfigFile) { " -Config `"$CfgPath`"" } else { '' }
  $script:Proc = Start-Process powershell.exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $script:OutFile -RedirectStandardError $script:ErrFile -ArgumentList (
    "-NoProfile -ExecutionPolicy Bypass -File `"$Fleet`" $fleetArgs$cfgArg")
  $null = $script:Proc.Handle
  $procTimer.Start()
  return $true
}
$procTimer.Add_Tick({
    $o = Read-Shared $script:OutFile
    if (-not $script:Silent -and $o.Length -gt $script:Shown) { Log (($o.Substring($script:Shown)) -replace "(?<!`r)`n", "`r`n"); $script:Shown = $o.Length }
    if ($script:Proc.HasExited) {
      $procTimer.Stop()
      $script:Proc.WaitForExit()
      $e = Read-Shared $script:ErrFile
      $code = $script:Proc.ExitCode
      if ($null -eq $code) { $code = $(if ($e.Trim()) { 1 } else { 0 }) }
      Remove-Item $script:OutFile, $script:ErrFile -ErrorAction SilentlyContinue
      if (-not $script:Silent) {
        if ($e.Trim()) { Log ("`r`n[错误输出]`r`n" + ($e -replace "(?<!`r)`n", "`r`n")) }
        Log "━━ 结束（退出码 $code）`r`n"
        Set-Busy $false; $script:BusySync = $false
        if ($code -eq 0) { Set-Status "$($script:ProcTitle)：完成" 'ok' } else { Set-Status "$($script:ProcTitle)：有问题，打开右下角控制台看详情" 'err'; if (-not $script:ConsoleOpen) { $UI.ConsoleBadge.Visibility = 'Visible' } }
      }
      if ($script:OnDone) { $cb = $script:OnDone; $script:OnDone = $null; & $cb $o $code }
    }
  })

# 把 check / deploy / probe 的输出变成每台电脑的状态
function Apply-CheckOutput([string]$out) {
  foreach ($line in $out -split "`r?`n") {
    if ($line -match '^\[(OK|FAIL)\]\s+(\S+)\s*(.*)$') {
      $name = $Matches[2]; $rest = $Matches[3]
      if ($Matches[1] -eq 'OK') {
        $codex = if ($rest -match '\|\s*[^|=]*codex[^|=]*=\s*([^|]*)') { $Matches[1].Trim() } else { '' }
        if ($name -eq $Cfg.reviewer.name -and $rest -notmatch 'claude=[^|]*Claude Code') { Set-NodeStatus $name 'warn' '审查工具异常，未识别到 Claude Code' }
        elseif ($rest -match 'aerender=MISSING') { Set-NodeStatus $name 'warn' '已连接，未检测到 AE 渲染器' }
        elseif ($codex -match 'MISSING') { Set-NodeStatus $name 'warn' '已连接，未安装 Codex，可在工程队列查看本机软件' }
        else { Set-NodeStatus $name 'ok' ('就绪 · ' + $(if ($codex) { $codex } else { '可以连接' })) }
      }
      else {
        $short = ($rest -replace '\s+', ' ').Trim()
        $why = if ($short -match 'Unable to negotiate.*no matching (\S+ \S+)') { "SSH 加密算法不匹配（$($Matches[1])），完整信息看控制台" }
        elseif ($short -match 'Permission denied') { '登录被拒绝：用户名不对，或这台还没运行一键安装' }
        elseif ($short -match 'offline|timed out|Connection refused|No route|Could not resolve|Connection reset|Connection closed') { '连不上：没开机 / 没运行一键安装 / 网络不通' }
        else { '检查失败：' + $short.Substring(0, [Math]::Min(60, $short.Length)) }
        Set-NodeStatus $name 'fail' $why
      }
    }
  }
  Save-Status
}
function Apply-ProbeOutput([string]$out) {
  foreach ($line in $out -split "`r?`n") {
    if ($line -match '^PROBE\s+(\S+)\s+(\S+)') {
      $name = $Matches[1]; $st = $Matches[2]; $old = $Status[$name]
      switch ($st) {
        'ssh' { if (-not $old -or $old.state -notin 'ok', 'fail', 'warn') { Set-NodeStatus $name 'online' '在线。点「检查并同步」确认 Codex 可用' } elseif ($old.state -eq 'fail' -and $old.text -like '连不上*') { Set-NodeStatus $name 'online' '又在线了。点「检查并同步」确认 Codex 可用' } }
        'port' { Set-NodeStatus $name 'warn' '22 端口有响应但不是 SSH：可能被代理/加速软件拦截' }
        default { Set-NodeStatus $name 'offline' '离线：没开机 / 没运行一键安装 / 网络不通' }
      }
    }
  }
  Save-Status
}
# 检查并同步 = 推送最新脚本（只推在线的电脑）+ 全部同时检查
function Run-Sync([string]$one = '') {
  $script:SyncOne = $one
  $script:BusySync = -not $one
  $a = 'deploy' + $(if ($one) { " -Worker $one" } else { '' })
  [void](Start-Fleet $a $(if ($one) { "同步 $(Name-Of $one)" } else { '同步全部电脑' }) {
      param($out, $code)
      $script:BusySync = -not $script:SyncOne
      $script:SyncErrors = @($out -split "[\r\n]+" | Where-Object { $_ -match '^\[FAIL\]' })
      if ($code -and !$script:SyncErrors) { Toast '同步未能运行，详情见控制台。' 'err'; return }
      $a2 = 'check' + $(if ($script:SyncOne) { " -Worker $($script:SyncOne)" } else { '' })
      [void](Start-Fleet $a2 $(if ($script:SyncOne) { "检查 $(Name-Of $script:SyncOne)" } else { '检查全部电脑' }) {
          param($out, $code)
          Apply-CheckOutput $out; Sync-AndTell; Render-Cards
          if ($script:SyncErrors) { Apply-CheckOutput ($script:SyncErrors -join [Environment]::NewLine); Render-Cards }
          if ($code -ne 0 -or $script:SyncErrors -or $out -match 'aerender=MISSING|codex=MISSING' -or ((Review-On) -and $out -match '\[OK\]\s+review\s' -and $out -notmatch 'claude=[^|\r\n]*Claude Code')) {
            Toast '有工位未同步或工具异常，请查看卡片和控制台。' 'warn' 7
          } else { Toast '同步与连接检查通过' 'ok' }
        })
    })
}
function Run-Probe { [void](Start-Fleet 'probe' '测试网络' { param($out, $code) Apply-ProbeOutput $out; Sync-AndTell; if ($script:Page -eq 'pcs') { Render-Cards } else { Update-Side } } -Silent) }

# ================================================================== 导航（父级）
$Pages = [ordered]@{ queue = @($UI.PageQueue, $UI.NavQueue, '工程队列'); ae = @($UI.PageAe, $UI.NavAe, 'AE 渲染'); apps = @($UI.PageApps, $UI.NavApps, '本地软件协作'); software = @($UI.PageSoftware, $UI.NavSoftware, '软件能力'); pcs = @($UI.PagePcs, $UI.NavPcs, '集群'); tasks = @($UI.PageTasks, $UI.NavTasks, '任务'); runs = @($UI.PageRuns, $UI.NavRuns, '运行'); settings = @($UI.PageSet, $UI.NavSet, '设置') }
$script:Page = ''
function Show-Page([string]$key) {
  if ($Monitor -and $key -ne 'queue') { return }
  if ($key -eq 'runs' -and $script:Page -ne 'runs') { $script:LiveSig = ''; $script:ProcVer = '' }
  if (!$Snapshot -and $script:Page -eq 'apps' -and $key -ne 'apps') { try { [void](Save-AppDraft) } catch { Toast $_.Exception.Message 'err' } }
  if (!$Snapshot -and $script:Page -eq 'ae' -and $key -ne 'ae') { [void](Save-AeDraft) }
  if (!$Snapshot -and $script:Page -eq 'tasks' -and $key -ne 'tasks') { [void](Save-Tasks -Quiet) }
  $i = 0
  foreach ($k in $Pages.Keys) {
    $p = $Pages[$k]
    if ($k -eq $key) {
      $p[0].Visibility = 'Visible'; $p[1].IsChecked = $true
      $UI.NavIndT.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani ($i * 44) 320))
      if ($script:Page -ne $key) {
        $p[0].BeginAnimation([Windows.UIElement]::OpacityProperty, (Ani 1 240 0))
        $p[0].RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani 0 320 12))
      }
      $UI.Crumb.Text = $p[2]
    }
    else { $p[0].Visibility = 'Collapsed' }
    $i++
  }
  $script:Page = $key
  switch ($key) { 'queue' { Refresh-Queue } 'ae' { Update-AeCount } 'apps' { Load-Software; Update-AppPage } 'software' { Load-Software } 'pcs' { Render-Cards } 'tasks' { Refresh-TaskWorkers } 'runs' { Refresh-Runs } 'settings' { Load-Settings } }
}
$UI.NavPcs.Add_Click({ Show-Page 'pcs' }); $UI.NavTasks.Add_Click({ Show-Page 'tasks' }); $UI.NavRuns.Add_Click({ Show-Page 'runs' }); $UI.NavSet.Add_Click({ Show-Page 'settings' })

# ================================================================== 集群
$StateLook = @{
  ok = @('就绪', '#3DDC97', '#0F2A20'); online = @('在线', '#7B8CFF', '#161C38'); warn = @('注意', '#F2B34B', '#2A2110'); fail = @('有问题', '#FF5D6C', '#2E1418')
  offline = @('离线', '#FF5D6C', '#2E1418'); unknown = @('未检查', '#8B93A7', '#1A1E27'); off = @('已暂停', '#5A6274', '#16191F')
}
function Chip([string]$text, [string]$fg, [string]$bg) { "<Border CornerRadius=`"5`" Background=`"$bg`" Padding=`"7,2`" Margin=`"0,0,6,0`"><TextBlock Text=`"$(X $text)`" Foreground=`"$fg`" FontSize=`"11.5`"/></Border>" }

$cardMenu = New-Object Windows.Controls.ContextMenu; $cardMenu.Style = $window.FindResource('Cm')
function Add-Mi($menu, [string]$text, [string]$icon, [scriptblock]$click, [string]$fg = '') {
  $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $text; $mi.Tag = $icon; $mi.Style = $window.FindResource('Mi')
  if ($fg) { $mi.Foreground = Brush $fg }
  $mi.Add_Click($click); [void]$menu.Items.Add($mi)
}
Add-Mi $cardMenu '检查并同步这台' ([char]0xE895) { Run-Sync $cardMenu.Tag }
Add-Mi $cardMenu '编辑信息' ([char]0xE70F) { Edit-Worker $cardMenu.Tag }
Add-Mi $cardMenu '从列表删除' ([char]0xE74D) {
  $script:DelName = $cardMenu.Tag; $w = Find-Worker $script:DelName
  Confirm "删除 $(Display-Name $w)？" "只是从列表移除（$($w.host)），不会改动那台电脑。只想暂时不用的话，关掉卡片上的开关就行。" '删除' {
    $w = Find-Worker $script:DelName
    $Cfg.workers = @(Workers | Where-Object { $_.name -ne $w.name }); Save-Cfg
    if ($Status.ContainsKey($w.name)) { $Status.Remove($w.name); Save-Status }
    Render-Cards; Toast "已删除 $(Display-Name $w)" 'ok'
  } -Danger
} '#FF8A95'

$script:SeenCards = @{}
function New-Card($w) {
  $on = Is-On $w; $st = $Status[$w.name]
  $state = if (-not $on) { 'off' } elseif ($st -and $StateLook.ContainsKey("$($st.state)")) { "$($st.state)" } else { 'unknown' }
  $look = $StateLook[$state]
  $chips = (Chip $look[0] $look[1] $look[2])
  if (Is-Reviewer $w) { $chips += (Chip '审查机' '#C3B5FF' '#211B3A') }
  if (Tunnel-Of $w) { $chips += (Chip '反向连接' '#7FD8FF' '#0F2430') }
  $desc = if (-not $on) { '已暂停：不参与分配。打开开关即可恢复。' } elseif ($st) { "$($st.text)" } else { '还没检查过，点右上角「检查并同步」。' }
  $c = Parse-Frag @"
<Border $NS Width="292" Height="178" Margin="0,0,16,16" CornerRadius="12" Background="$(if ($on) { '#11141A' } else { '#0E1015' })" BorderThickness="1">
  <Grid Margin="18,16,12,12">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid>
      <StackPanel Orientation="Horizontal">
        <Grid Width="9" Height="9" VerticalAlignment="Center">
          <Ellipse x:Name="Ring" Opacity="0"><Ellipse.RenderTransform><ScaleTransform x:Name="RingS" CenterX="4.5" CenterY="4.5"/></Ellipse.RenderTransform></Ellipse>
          <Ellipse Fill="$($look[1])"/>
        </Grid>
        <TextBlock Text="$(X (Display-Name $w))" FontSize="15.5" FontWeight="SemiBold" Foreground="$(if ($on) { '#F2F4F8' } else { '#6F7890' })" Margin="11,0,0,0" MaxWidth="170" TextTrimming="CharacterEllipsis"/>
      </StackPanel>
      <CheckBox x:Name="Sw" Style="{DynamicResource Switch}" HorizontalAlignment="Right" VerticalAlignment="Center" IsChecked="$(if ($on) { 'True' } else { 'False' })" ToolTip="参与分配"/>
    </Grid>
    <TextBlock Grid.Row="1" Text="$(X "$($w.host)  ·  $($w.user)")" FontFamily="Cascadia Mono, Consolas" FontSize="11.5" Foreground="#5A6274" Margin="20,7,0,0"/>
    <WrapPanel Grid.Row="2" Margin="20,10,0,0">$chips</WrapPanel>
    <TextBlock Grid.Row="3" Text="$(X $desc)" Foreground="$(if ($state -in 'fail', 'offline') { '#E58A93' } else { '#8B93A7' })" FontSize="12" TextWrapping="Wrap" Margin="20,10,8,0" TextTrimming="CharacterEllipsis" LineHeight="18"/>
    <Grid Grid.Row="4">
      <TextBlock Text="$(X $(if ($st -and $on) { "$($w.name)  ·  更新于 $($st.time)" } else { $w.name }))" FontFamily="Cascadia Mono, Consolas" FontSize="10.5" Foreground="#4A5162" VerticalAlignment="Center" Margin="20,0,0,0"/>
      <Button x:Name="More" Style="{DynamicResource IconBtn}" Content="&#xE712;" HorizontalAlignment="Right"/>
    </Grid>
  </Grid>
</Border>
"@
  $c.BorderBrush = New-Object Windows.Media.SolidColorBrush (Color '#1F2430')
  if ($on -and $state -in 'ok', 'online') { Start-Pulse ($c.FindName('Ring')) ($c.FindName('RingS')) $look[1] }
  $sw = $c.FindName('Sw'); $sw.Tag = $w.name
  $sw.Add_Click({
      $x = Find-Worker $this.Tag; $newOn = [bool]$this.IsChecked
      Set-Prop $x 'enabled' $newOn; Save-Cfg
      Toast $(if ($newOn) { "$(Display-Name $x) 已恢复：之后的任务会分给它" } else { "$(Display-Name $x) 已暂停：之后的任务不会分给它" }) 'ok'
      $script:SwTimer.Start()   # 等开关动画播完再重绘
    })
  $m = $c.FindName('More'); $m.Tag = $w.name
  $m.Add_Click({ $cardMenu.Tag = $this.Tag; $cardMenu.PlacementTarget = $this; $cardMenu.Placement = 'Bottom'; $cardMenu.IsOpen = $true })
  Add-Hover $c
  return $c
}
function Add-Hover($c) {
  $c.Add_MouseEnter({ $this.BorderBrush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, (Ani-Color '#343B4D' 160)); $this.RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani -3 220)) })
  $c.Add_MouseLeave({ $this.BorderBrush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, (Ani-Color '#1F2430' 260)); $this.RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (Ani 0 260)) })
}
$script:SwTimer = New-Object Windows.Threading.DispatcherTimer; $script:SwTimer.Interval = [TimeSpan]::FromMilliseconds(260)
$script:SwTimer.Add_Tick({ $this.Stop(); Render-Cards })

function New-FoundCard($e) {
  $c = Parse-Frag @"
<Grid $NS Width="292" Height="178" Margin="0,0,16,16">
  <Rectangle RadiusX="12" RadiusY="12" Stroke="#4A5BB0" StrokeDashArray="4 3" StrokeThickness="1" Fill="#0E1222"/>
  <Grid Margin="18,16,14,14">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Foreground="#7B8CFF" VerticalAlignment="Center"/><TextBlock Text="发现新电脑" FontSize="15.5" FontWeight="SemiBold" Foreground="#C9D2FF" Margin="10,0,0,0"/></StackPanel>
    <TextBlock Grid.Row="1" Text="$(X "$($e.computer)  ·  $($e.ip)  ·  $($e.user)")" FontFamily="Cascadia Mono, Consolas" FontSize="11.5" Foreground="#6F7890" Margin="0,8,0,0"/>
    <TextBlock Grid.Row="2" Text="这台已运行一键安装，加入列表并起个名字就能参与分配。" Foreground="#8B93A7" FontSize="12" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <Button x:Name="Join" Grid.Row="3" Style="{DynamicResource Primary}" Content="加入集群" HorizontalAlignment="Left" Height="32"/>
  </Grid>
</Grid>
"@
  $b = $c.FindName('Join'); $b.Tag = $e.computer
  $b.Add_Click({ $x = $script:NewPcs | Where-Object { $_.computer -eq $this.Tag } | Select-Object -First 1; Edit-Worker '' $x })
  return $c
}

function Update-Side {
  $all = @(Workers); $onW = @($all | Where-Object { Is-On $_ })
  $up = @($onW | Where-Object { $Status[$_.name] -and ($Status[$_.name].state -in 'ok', 'online' -or $Status[$_.name].text -like '已连接*') }).Count
  $known=@($onW|Where-Object { $Status[$_.name] }).Count
  $UI.SideOnline.Text = if (!$known -and $onW.Count) { "待检测 · $($onW.Count) 台工位" } else { "$up / $($onW.Count) 台在线" }
  if ($up -gt 0) { $UI.SideDot.Fill = Brush '#3DDC97'; if (-not $script:SidePulse) { Start-Pulse $UI.SideRing $UI.SideRingS '#3DDC97' 2.4; $script:SidePulse = $true } }
  else { $UI.SideDot.Fill = Brush '#5A6274'; Stop-Pulse $UI.SideRing $UI.SideRingS; $script:SidePulse = $false }
  $UI.SideMaster.Text = "主控 $env:COMPUTERNAME  $(@(Get-MyIPs)[0])"
}
function Render-Cards {
  $UI.CardsPanel.Children.Clear()
  $i = 0
  foreach ($w in Workers) {
    $c = New-Card $w; [void]$UI.CardsPanel.Children.Add($c)
    if (-not $script:SeenCards.ContainsKey($w.name)) { Slide-In $c ($i * 45); $script:SeenCards[$w.name] = 1 } else { $c.RenderTransform = New-Object Windows.Media.TranslateTransform }
    $i++
  }
  foreach ($e in $script:NewPcs) { $c = New-FoundCard $e; [void]$UI.CardsPanel.Children.Add($c); Slide-In $c ($i * 45); $i++ }

  $all = @(Workers); $onW = @($all | Where-Object { Is-On $_ })
  $up = @($onW | Where-Object { $Status[$_.name] -and $Status[$_.name].state -in 'ok', 'online' }).Count
  $okN = @($onW | Where-Object { $Status[$_.name] -and $Status[$_.name].state -eq 'ok' }).Count
  $UI.StatOnline.Text = "$up / $($onW.Count)"; $UI.StatOnlineSub.Text = "共 $($all.Count) 台，$($all.Count - $onW.Count) 台暂停"
  $UI.StatOk.Text = "$okN"; $UI.StatOkSub.Text = $(if ($okN -lt $onW.Count) { "$($onW.Count - $okN) 台待检查或有问题" } else { '全部可以接任务' })
  if (Review-On) {
    if ($Cfg.reviewer.host -eq 'local') { $UI.StatRev.Text = '本机（主控）' } else { $r = $all | Where-Object { Is-Reviewer $_ } | Select-Object -First 1; $UI.StatRev.Text = $(if ($r) { Display-Name $r } else { $Cfg.reviewer.host }) }
    $UI.StatRevSub.Text = 'Claude Code · 离线时自动跳过'
  }
  else { $UI.StatRev.Text = '不审查'; $UI.StatRevSub.Text = '在「设置 › 审查」里选择' }
  $last = Latest-Run
  if ($last) { $UI.StatRun.Text = $last.label; $UI.StatRunSub.Text = $last.sub } else { $UI.StatRun.Text = '—'; $UI.StatRunSub.Text = '还没有下发过' }
  $UI.Banner.Visibility = $(if (Test-Path -LiteralPath (Join-Path $Kit 'master.pub')) { 'Collapsed' } else { 'Visible' })
  Update-Side
}

# ---- 添加 / 编辑电脑
function Parse-PcInfo([string]$text) {
  $u = if ($text -match '(?m)(用户名|user)\s*:\s*(\S+)') { $Matches[2] } else { '' }
  $pc = if ($text -match '(?m)(电脑名|computer)\s*:\s*(\S+)') { $Matches[2] } else { '' }
  $lines = ($text -split "`n" | Where-Object { $_ -notmatch '代理软件|其他 IP' }) -join "`n"
  $ip = @([regex]::Matches($lines, '\b(\d{1,3}\.){3}\d{1,3}\b') | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch '^(127|169\.254|198\.1[89])\.' })[0]
  if (-not $u -and $text -match '[\w-]+\\([\w.-]+)') { $u = $Matches[1] }
  if (-not $pc -and $text -match '([\w-]+)\\[\w.-]+') { $pc = $Matches[1] }
  return @{ user = $u; ip = $ip; pc = $pc }
}
function Next-Id { $i = 1; while (Find-Worker "pc$i") { $i++ }; "pc$i" }
function Edit-Worker([string]$name, $found = $null) {
  $w = if ($name) { Find-Worker $name } else { $null }
  $script:EditW = $w; $script:EditFound = $found
  $rows = ''
  foreach ($f in @(@('note', '显示名称', '例如：剪辑工位'), @('host', 'IP 地址', '例如：192.0.2.21'), @('user', 'Windows 用户名', '例如：editor'), @('name', '编号（英文）', '例如：worker-01'), @('port', 'SSH 端口', '一般是 22'))) {
    $rows += "<Grid Margin=`"0,0,0,12`"><Grid.ColumnDefinitions><ColumnDefinition Width=`"118`"/><ColumnDefinition Width=`"*`"/></Grid.ColumnDefinitions><TextBlock Text=`"$($f[1])`" Foreground=`"#A3AABB`" VerticalAlignment=`"Center`"/><TextBox x:Name=`"F_$($f[0])`" Grid.Column=`"1`" Height=`"36`" Padding=`"10,0`" Tag=`"$($f[2])`" ToolTip=`"$($f[2])`"/></Grid>"
  }
  $c = Parse-Frag @"
<StackPanel $NS>
  <TextBlock Text="$(if ($w) { '编辑电脑' } else { '添加电脑' })" FontSize="18" FontWeight="SemiBold" Foreground="#F2F4F8"/>
  <Border Background="#121933" BorderBrush="#243063" BorderThickness="1" CornerRadius="10" Padding="14,10" Margin="0,16,0,18">
    <Grid>
      <TextBlock Text="在那台电脑上双击「查看本机信息.bat」，信息会自动复制。回来点右边按钮自动填好。" Foreground="#AAB6E8" FontSize="12" TextWrapping="Wrap" Margin="0,0,140,0" VerticalAlignment="Center"/>
      <Button x:Name="Paste" Style="{DynamicResource Btn}" Content="从剪贴板识别" HorizontalAlignment="Right" Height="32"/>
    </Grid>
  </Border>
  $rows
  <TextBlock x:Name="Err" Foreground="#FF8A95" FontSize="12" TextWrapping="Wrap" Visibility="Collapsed" Margin="118,0,0,6"/>
  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,14,0,0">
    <Button x:Name="No" Content="取消" Style="{DynamicResource Btn}" Width="96"/>
    <Button x:Name="Yes" Content="保存" Style="{DynamicResource Primary}" Margin="10,0,0,0" Width="110"/>
  </StackPanel>
</StackPanel>
"@
  $script:EditDlg = $c
  $F = @{}; foreach ($k in 'note', 'host', 'user', 'name', 'port') { $F[$k] = $c.FindName("F_$k") }
  $F.host.FontFamily = $window.FindResource('Mono'); $F.user.FontFamily = $window.FindResource('Mono'); $F.name.FontFamily = $window.FindResource('Mono'); $F.port.FontFamily = $window.FindResource('Mono')
  if ($w) { $F.note.Text = "$($w.note)"; $F.host.Text = "$($w.host)"; $F.user.Text = "$($w.user)"; $F.name.Text = "$($w.name)"; $F.port.Text = "$(if ($w.port) { $w.port } else { 22 })" }
  else { $F.name.Text = Next-Id; $F.port.Text = '22' }
  if ($found) { $F.host.Text = "$($found.ip)"; $F.user.Text = "$($found.user)"; $F.note.Text = "$($found.computer)" }
  $c.FindName('Paste').Add_Click({
      $d = $script:EditDlg
      $t = if ([Windows.Clipboard]::ContainsText()) { [Windows.Clipboard]::GetText() } else { '' }
      $r = Parse-PcInfo $t
      if (-not $r.ip -and -not $r.user) { Toast '剪贴板里没有识别到 IP 和用户名。请先在那台电脑上双击「查看本机信息.bat」，或者手动填写。' 'warn' 6; return }
      if ($r.ip) { $d.FindName('F_host').Text = $r.ip }
      if ($r.user) { $d.FindName('F_user').Text = $r.user }
      if ($r.pc -and -not $d.FindName('F_note').Text) { $d.FindName('F_note').Text = $r.pc }
    })
  $c.FindName('No').Add_Click({ Close-Dialog })
  $c.FindName('Yes').Add_Click({
      $d = $script:EditDlg; $w = $script:EditW; $found = $script:EditFound
      $n = $d.FindName('F_name').Text.Trim(); $h = $d.FindName('F_host').Text.Trim(); $u = $d.FindName('F_user').Text.Trim(); $pt = $d.FindName('F_port').Text.Trim()
      $err = @()
      if ($n -notmatch '^[A-Za-z0-9_-]{1,30}$') { $err += '编号只能用英文、数字、-、_' }
      if ((Find-Worker $n) -and (-not $w -or $w.name -ne $n)) { $err += "编号 $n 已经被别的电脑用了" }
      if ($h -notmatch '^(\d{1,3}\.){3}\d{1,3}$') { $err += 'IP 地址格式不对，应该像 192.0.2.21' }
      elseif (Workers | Where-Object { $_.host -eq $h -and (-not $w -or $_.name -ne $w.name) }) { $err += "IP $h 已经在列表里了" }
      if (-not $u) { $err += '请填写 Windows 用户名' }
      if ($u -match '@') { $err += '用户名不要填邮箱，请填「查看本机信息」里显示的用户名' }
      if ($pt -notmatch '^\d+$') { $pt = '22' }
      if ($err) { $e = $d.FindName('Err'); $e.Text = ($err -join "`n"); $e.Visibility = 'Visible'; return }
      $target = $w
      if (-not $target) { $target = [pscustomobject]@{ name = $n }; $Cfg.workers = @(Workers) + $target; Set-Prop $target 'enabled' $true }
      elseif ($target.name -ne $n -and $Status.ContainsKey($target.name)) { $Status.Remove($target.name) }
      Set-Prop $target 'name' $n; Set-Prop $target 'host' $h; Set-Prop $target 'user' $u; Set-Prop $target 'port' ([int]$pt)
      Set-Prop $target 'note' $d.FindName('F_note').Text.Trim()
      if ($found) { Set-Prop $target 'computer' $found.computer; $script:NewPcs = @($script:NewPcs | Where-Object { $_.computer -ne $found.computer }) }
      Save-Cfg
      Close-Dialog; Render-Cards
      if (-not $w) { Toast "已加入 $(Display-Name $target)，正在同步并检查它。" 'ok'; Run-Sync $n } else { Toast '已保存' 'ok' }
    })
  Show-Dialog $c
  $F.note.Focus() | Out-Null
}
$UI.BtnAdd.Add_Click({ Edit-Worker '' })
$UI.BtnSync.Add_Click({ Run-Sync })
$UI.BtnBanner.Add_Click({ Show-Page 'settings'; Select-SetTab 'SetInst' })

# ================================================================== 任务
$TaskTable = New-Object System.Data.DataTable
foreach ($col in 'id', 'title', 'worker', 'prompt', 'review','include','outputs') { [void]$TaskTable.Columns.Add($col) }
$TaskTable.Columns['worker'].DefaultValue = $AutoText
$UI.GridT.ItemsSource = $TaskTable.DefaultView
$script:TasksFile = $TasksPath
$colWorker = $UI.GridT.Columns[2]
function Refresh-TaskWorkers {
  $names = @($AutoText) + @(Workers | Where-Object { Is-On $_ } | ForEach-Object { $_.name })
  $colWorker.ItemsSource = $names
  $UI.QTarget.ItemsSource=@($names|Select-Object -Skip 1)
  foreach ($r in $TaskTable.Rows) { if ($r.RowState -ne 'Deleted' -and $names -notcontains "$($r['worker'])") { $r['worker'] = $AutoText } }
  $UI.TaskChips.Children.Clear()
  foreach ($w in Workers | Where-Object { Is-On $_ }) {
    $st = $Status[$w.name]; $ok = $st -and $st.state -in 'ok', 'online'
    [void]$UI.TaskChips.Children.Add((Parse-Frag "<Border $NS CornerRadius=`"6`" Background=`"#161A23`" BorderBrush=`"#232836`" BorderThickness=`"1`" Padding=`"8,3`" Margin=`"0,0,6,0`"><StackPanel Orientation=`"Horizontal`"><Ellipse Width=`"6`" Height=`"6`" Fill=`"$(if ($ok) { '#3DDC97' } else { '#5A6274' })`" VerticalAlignment=`"Center`"/><TextBlock Text=`"$(X (Display-Name $w))`" Margin=`"7,0,0,0`" FontSize=`"12`" Foreground=`"#C9CEDA`"/></StackPanel></Border>"))
  }
  Update-TaskCount
}
function Task-Rows { @($TaskTable.Rows | Where-Object { $_.RowState -ne 'Deleted' -and ("$($_['id'])".Trim() -or "$($_['prompt'])".Trim()) }) }
function Update-TaskCount {
  $n = @(Task-Rows).Count; $onN = @(Workers | Where-Object { Is-On $_ }).Count
  $UI.TRunText.Text = $(if ($n) { "下发 $n 个任务" } else { '下发' })
  $UI.TEmpty.Visibility = $(if ($n) { 'Collapsed' } else { 'Visible' })
  $UI.TaskHint.Text = "$n 个任务 · $onN 台电脑 · 每台同时 $(Slots-Of) 个"
}
function Slots-Of { if ($Cfg.PSObject.Properties['slotsPerWorker'] -and [int]$Cfg.slotsPerWorker -gt 0) { [int]$Cfg.slotsPerWorker } else { 1 } }
function Load-Tasks([string]$p) {
  $loaded = @(Read-JsonFile $p)
  $first=$loaded[0]
  if ($first.items) { $loaded=@($first.items) }
  $UI.CodeProject.Text="$($first.projectName)"
  $UI.CodeMax.Text=if ($first.maxAttempts) { "$($first.maxAttempts)" } else { '2' }
  $UI.CodeBudget.Text=[string][long]$first.tokenBudget
  if ($loaded | Where-Object { $_.type -in $AppTypes }) { throw '本地软件任务请使用「软件派工 / 媒体」或命令行下发。' }
  if ($loaded | Where-Object { $_.type -eq 'ae' }) { throw 'AE 渲染请到「AE 渲染」页直接添加工程。' }
  $TaskTable.Rows.Clear()
  foreach ($t in $loaded) { [void]$TaskTable.Rows.Add("$($t.id)", "$($t.title)", $(if ($t.worker) { "$($t.worker)" } else { $AutoText }), "$($t.prompt)", "$($t.review)",($t.include -join ';'),($t.outputs -join ';')) }
  $TaskTable.AcceptChanges()
  $script:TasksFile = $p
  Refresh-TaskWorkers
}
function Save-Tasks([switch]$Quiet) {
  try { [void]$UI.GridT.CommitEdit('Row', $true) } catch {}
  $list = @(); $ids = @{}; $err = @()
  if ($UI.CodeMax.Text -notmatch '^([1-9]|10)$' -or $UI.CodeBudget.Text -notmatch '^\d{1,12}$') { $err+='尝试次数须为 1 到 10，预算须为非负整数' }
  foreach ($r in Task-Rows) {
    $id = "$($r['id'])".Trim(); $prompt = "$($r['prompt'])".Trim(); $wv = "$($r['worker'])".Trim()
    if ($id -notmatch '^[A-Za-z0-9_-]{1,40}$') { $err += "任务编号只能用英文、数字、-、_：'$id'" }
    if ($ids.ContainsKey($id)) { $err += "任务编号重复：$id" }
    $ids[$id] = 1
    if (-not $prompt) { $err += "任务 $id 还没写说明" }
    $o = [ordered]@{ id = $id; title = "$($r['title'])".Trim(); prompt = $prompt }
    if ($wv -and $wv -ne $AutoText) { $o.worker = $wv }
    $rv = "$($r['review'])".Trim(); if ($rv) { $o.review = $rv }
    $o.projectName=$UI.CodeProject.Text.Trim(); $o.maxAttempts=$UI.CodeMax.Text; $o.tokenBudget=$UI.CodeBudget.Text
    foreach ($key in 'include','outputs') { if ("$($r[$key])".Trim()) { $o[$key]=@(Text-List $r[$key]) } }
    $list += [pscustomobject]$o
  }
  if ($Quiet) { if ($list.Count -and -not $err) { Write-JsonFile $list $script:TasksFile }; return $null }
  if ($list.Count -eq 0) { $err += '还没有任务：在表格最后一行直接输入' }
  if ($err) { Toast ($err -join "`n") 'warn' 7; return $null }
  Write-JsonFile $list $script:TasksFile
  return $script:TasksFile
}
$UI.GridT.Add_CellEditEnding({ $script:CountTimer.Start() })
$script:CountTimer = New-Object Windows.Threading.DispatcherTimer; $script:CountTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$script:CountTimer.Add_Tick({ $this.Stop(); Update-TaskCount })
# 单击即编辑（表格默认要点两次）
$UI.GridT.Add_GotFocus({ if ($_.OriginalSource -is [Windows.Controls.DataGridCell] -and -not $_.OriginalSource.IsEditing -and -not $_.OriginalSource.IsReadOnly) { [void]$UI.GridT.BeginEdit($_) } })

$taskMenu = New-Object Windows.Controls.ContextMenu; $taskMenu.Style = $window.FindResource('Cm')
Add-Mi $taskMenu '导入任务文件…' ([char]0xE8E5) {
  $d = New-Object Microsoft.Win32.OpenFileDialog; $d.Filter = '任务文件 (*.json)|*.json'; $d.InitialDirectory = $Kit
  if ($d.ShowDialog($window)) { try { Load-Tasks $d.FileName; Toast "已导入 $(@(Task-Rows).Count) 个任务" 'ok' } catch { Msg "读取失败：$($_.Exception.Message)" 'err' } }
}
Add-Mi $taskMenu '另存为…' ([char]0xE74E) {
  $d = New-Object Microsoft.Win32.SaveFileDialog; $d.Filter = '任务文件 (*.json)|*.json'; $d.InitialDirectory = $Kit; $d.FileName = 'tasks.json'
  if ($d.ShowDialog($window)) { $script:TasksFile = $d.FileName; if (Save-Tasks) { Toast "已保存到 $($d.FileName)" 'ok' } }
}
Add-Mi $taskMenu '清空表格' ([char]0xE74D) { Confirm '清空所有任务？' '只清空表格，已经下发的批次不受影响。' '清空' { $TaskTable.Rows.Clear(); Update-TaskCount } -Danger } '#FF8A95'
$UI.BtnTMore.Add_Click({ $taskMenu.PlacementTarget = $this; $taskMenu.Placement = 'Bottom'; $taskMenu.IsOpen = $true })
$UI.BtnTRun.Add_Click({
    if (-not $Cfg.projectRepo) { Toast '还没有选择项目文件夹：请到「设置 › 项目」里选择。' 'warn' 6; Show-Page 'settings'; return }
    $onW = @(Workers | Where-Object { Is-On $_ })
    if ($onW.Count -eq 0) { Toast '没有启用的电脑：请到「集群」至少打开一台。' 'warn'; return }
    $p = Save-Tasks; if (-not $p) { return }
    $script:RunFile = $p
    $n = @(Task-Rows).Count
    Confirm "下发 $n 个任务？" "选定电脑仅表示优先，空闲工位可接手待办。每项最多尝试 $($UI.CodeMax.Text) 次。`n`n只发送项目最后一次 Git 提交的内容。" '开始下发' {
      [void](Start-Fleet "run -Tasks `"$($script:RunFile)`"" '下发任务' { param($out, $code) if ($code -eq 0) { Toast '已加入工程队列。' 'ok'; $script:FollowLatest = $true; Show-Page 'queue' } else { Toast '下发失败，打开控制台看原因。' 'err' 6 } })
    }
  })

# ================================================================== 工程队列
function Text-List($value) {
  @("$value" -split '[;；]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}
function Update-ControlButtons {
  $row=$UI.GridQueue.SelectedItem
  $st=if ($row) { "$($row['raw'])" } else { '' }
  $UI.QPause.IsEnabled=$st -in 'queued','running'
  $UI.QResume.IsEnabled=$st -eq 'paused'
  $UI.QCancel.IsEnabled=$st -in 'queued','running','paused'
  $UI.QTop.IsEnabled=$st -in 'queued','paused'
  $UI.QDown.IsEnabled=$UI.QTop.IsEnabled
  $UI.QMove.IsEnabled=$UI.QCancel.IsEnabled -and [bool]$UI.QTarget.SelectedItem
  $UI.QRetry.IsEnabled=$st -in 'failed','cancelled','timeout'
  $UI.QFailed.IsEnabled=[bool]$row -and $st -ne 'legacy' -and @($QueueTable.Rows|Where-Object { $_['run'] -eq $row['run'] -and $_['raw'] -in 'failed','timeout' }).Count -gt 0
}
function Submit-Control {
  $UI.QueueActions.IsEnabled=$false
  $ok=Start-Fleet $script:PendingCommand '更新任务' {
    param($out,$code)
    $UI.QueueActions.IsEnabled=$true
    if ($code) { Toast '操作失败，详见控制台' 'err' }
    else { Toast '已提交，正在等待调度器确认' 'ok'; Refresh-Queue }
  }
  if (!$ok) { $UI.QueueActions.IsEnabled=$true }
}
foreach ($button in $UI.QueueActions.Children) {
  if ($button -isnot [Windows.Controls.Button]) { continue }
  $button.Add_Click({
    $row=$UI.GridQueue.SelectedItem
    if ($Monitor -or !$row) { return }
    $op="$($this.Tag)"; $target="$($UI.QTarget.SelectedItem)"
    if ($row['run'] -notmatch '^\d{8}-\d{6}-\d{3}$' -or $row['id'] -notmatch '^[\w-]{1,40}$') { Toast '此批次不支持控制' 'warn'; return }
    $script:PendingCommand="control -RunId $($row['run']) -Tasks $($row['id']) -Action $op"
    if ($op -eq 'move') {
      if ($target -notmatch '^[\w-]+$') { Toast '请先选目标工位' 'warn'; return }
      $script:PendingCommand+=" -Worker $target"
    }
    $prompt=if ($op -eq 'failed') { '仅重试本工程失败的执行项，已完成的项目不会重复执行。重试 AI 任务会消耗额度。' }
      elseif ($op -eq 'cancel') { '已开始的任务会请求停止，须等待原工位确认。' }
      elseif ($op -in 'move','pause') { '运行中的任务会先停止。继续或转移后，从本项开头重新执行，已完成的其他项目不变。' }
      elseif ($op -in 'retry','resume') { '需要重新执行的 AI 任务将消耗额度。可补传的成果会优先补传。' }
      else { '' }
    if ($prompt) { Confirm "$($this.Content) · $($row['id'])" $prompt '确定' { Submit-Control } }
    else { Submit-Control }
  })
}
$UI.QTarget.Add_SelectionChanged({ Update-ControlButtons })
$UI.ProjectFilter.Add_SelectionChanged({ if (!$script:FillingFilter) { Refresh-Queue } })
$UI.BtnDaily.Add_Click({
  [void](Start-Fleet 'daily' '生成日报' {
    param($out,$code)
    if ($code) { Toast '生成失败，请查看控制台' 'err' }
    else { Open-Path (Join-Path $Cfg.masterRoot 'daily') }
  })
})
function Queue-Alert($id,$message) {
  Log ("[工程队列] $id $message"+[Environment]::NewLine)
  if ($Snapshot -or ((Get-Date)-$script:LastAlarm).TotalSeconds -lt 8) { return }
  $script:LastAlarm=Get-Date
  $text=$message.Substring(0,[Math]::Min($message.Length,120))
  Toast $text 'err' 10
  if ($UI.SoundAlerts.IsChecked) { [System.Media.SystemSounds]::Hand.Play() }
  if (!$window.IsActive) {
    try {
      if (!$script:TrayAlert) {
        $script:TrayAlert=New-Object System.Windows.Forms.NotifyIcon
        $script:TrayAlert.Icon=[Drawing.SystemIcons]::Warning
        $script:TrayAlert.Visible=$true
        $script:TrayAlert.Add_BalloonTipClicked({ $window.WindowState='Normal'; [void]$window.Activate(); Show-Page 'queue' })
      }
      $script:TrayAlert.ShowBalloonTip(8000,'工程队列需处理',$text,[Windows.Forms.ToolTipIcon]::Warning)
    } catch { Log $_.Exception.Message }
  }
}
$script:LastAlarm=[datetime]::MinValue
function Resource-Lines($stations) {
  foreach ($prop in $stations.PSObject.Properties | Sort-Object Name) {
    $h=$prop.Value; $name=Name-Of $prop.Name
    $at=if ($h.sampled) { [datetime]::Parse("$($h.sampled)").ToLocalTime().ToString('MM/dd HH:mm') } else { '上次记录' }
    $name="$at   $name"
    if ($h.error) { "$name   $($h.error)"; continue }
    $metrics=foreach ($label in 'cpu','gpu','memory','vram') {
      if ($null -eq $h.$label) { '—' } elseif ($label -eq 'vram') { "$($h.$label) MB" } else { "$($h.$label)%" }
    }
    $c=@{ready='就绪';start='可启动';missing='未配置';busy='忙碌';unreachable='队列无响应';cooldown='启动失败，暂缓重试'}["$($h.comfy)"]
    $apps=if ($c) { "ComfyUI $c  ·  FFmpeg $(if ($h.ffmpeg) { '可用' } else { '无' })" } else { "请更新工位脚本" }
    if ($h.tools) { $apps+="  ·  $($h.tools -join ', ')" }
    $flags=@($h.aeIssue,$h.aiIssue,$h.appError|Where-Object { $_ }|Select-Object -Unique)
    "$name   $apps   CPU $($metrics[0])   GPU $($metrics[1])   内存 $($metrics[2])   显存 $($metrics[3])   工作盘 $([math]::Round($h.disk/1024,1)) GB   临时盘 $([math]::Round($h.temp/1024,1)) GB   AE $($h.aeVersion)   $($flags -join ' / ')"
  }
}

$QueueTable = New-Object System.Data.DataTable
foreach ($col in 'title','pc','state','fg','bg','tries','detail','batch','run','id','info','raw') { [void]$QueueTable.Columns.Add($col) }
$UI.GridQueue.ItemsSource = $QueueTable.DefaultView
$QueueCache = @{}
$Notified = @{}
function Select-QueueItem {
  Update-ControlButtons
  $row = $UI.GridQueue.SelectedItem
  $UI.BtnInspect.IsEnabled = [bool]$row
  $UI.QueueDetail.Text = if ($row) { $row['info'] } else { '选择一项查看详细状态。' }
  $UI.QueueDetail.ToolTip = $UI.QueueDetail.Text
}
function Inspect-QueueItem {
  if ($Monitor -or !$UI.GridQueue.SelectedItem) { return }
  $row = $UI.GridQueue.SelectedItem
  $runId = $row['run']; $script:SelTask = $row['id']
  $script:FollowLatest = $false
  Show-Page 'runs'
  if ($UI.CmbRun.Items.Contains($runId)) {
    $UI.CmbRun.SelectedItem = $runId
    $UI.RunSeg.Children[1].IsChecked=$true
    Set-RunView 'table'
    foreach ($item in $RunTable.DefaultView) {
      if ($item['id'] -eq $row['id']) { $UI.GridR.SelectedItem=$item; $UI.GridR.ScrollIntoView($item); break }
    }
    Show-TaskFile
  } else { Toast '找不到这批主控本地记录，请确认工作目录。' 'warn' }
}
function Refresh-Queue {
  $folder = if ($Cfg.queueDir) { $Cfg.queueDir } else { Join-Path (Split-Path $Kit -Parent) '_queue' }
  try {
    $history = @()
    if (Test-Path -LiteralPath $folder) {
      $history = @(Get-ChildItem -LiteralPath $folder -File -Filter '*.json' | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 30)
    } elseif (!(Test-Path -LiteralPath (Split-Path $folder -Parent))) { throw '无法连接共享目录' }
    $rows = @(); $bad = @(); $stale = @(); $offline = @()
    $current = 0; $waiting = 0; $finished = 0; $issues = 0
    $snapshotPath=Join-Path $folder 'stations.snapshot'
    $live=$null
    if ([IO.File]::Exists($snapshotPath)) { try { $live=Read-JsonFile $snapshotPath } catch {} }
    $selected="$($UI.ProjectFilter.SelectedItem)" 
    $projects=@('全部工程'); $resources=@(); $success=0; $brief=''; $stopped=0
    if ($live) { $resources=@(Resource-Lines $live) }
    $activeStations=$null; $needAe=$false; $needCode=$false; $needApps=$false
    if (!$selected -or !@($history|Where-Object { $selected.EndsWith($_.BaseName) }).Count) { $selected='全部工程' }
    foreach ($entry in $history) {
      $name = $entry.Name
      if ($QueueCache[$name].stamp -ne $entry.LastWriteTimeUtc.Ticks) {
        $record = Read-JsonFile $entry.FullName
        $QueueCache[$name] = @{ stamp=$entry.LastWriteTimeUtc.Ticks; value=$record }
      }
      $batch = $QueueCache[$name].value
      $caption=if ($batch.project -and $batch.project -ne "工程 $($batch.runId)") { "$($batch.project) · $($batch.runId)" } else { "工程 $($batch.runId)" }
      $projects+=$caption
      $show=$selected -in '全部工程',$caption
      $passed=@($batch.tasks|Where-Object { $_.state -eq 'done' -and (!$_.verdict -or $_.verdict -in 'NOT_REVIEWED','PASS') }).Count
      $total=@($batch.tasks).Count
      $complete=$total -and $passed -eq $total -and $batch.state -eq 'done'
      if ($complete) { $success++ }
      if ($selected -eq $caption) {
        $brief=if ($complete) { '已全部完成' } else { '尚未全部完成' }
        $brief+="  $passed / $total 项"
        $tokens=($batch.tasks|ForEach-Object { [long]$_.tokens }|Measure-Object -Sum).Sum
        if ($tokens -or $batch.tokenBudget) { $brief+="    Token $tokens"; if ($batch.tokenBudget) { $brief+=" / $($batch.tokenBudget)" } }
        if ($batch.maxAttempts) { $brief+="    最多 $($batch.maxAttempts) 次" }
      }
      if ($show -and !$resources.Count -and $batch.stations) {
        $resources=@(Resource-Lines $batch.stations)
      }
      $active = $batch.state -in 'starting','running'
      $silent = $active -and ([datetime]::UtcNow - [datetime]::Parse("$($batch.utc)").ToUniversalTime()).TotalSeconds -gt 150
      if ($silent) { $stale += $batch.runId }
      if ($active) { if (!$activeStations) { $activeStations=$batch.stations }; $offline += @($batch.offline | Where-Object { $_ }) }
      foreach ($t in $batch.tasks) {
        if ($active -and $t.state -in 'queued','running','retry') {
          if ($t.type -eq 'ae') { $needAe=$true } elseif ($t.type -in $AppTypes) { $needApps=$true } else { $needCode=$true }
        }
        $look=$TaskLook["$($t.state)"]; if (!$look) { $look=$TaskLook.queued }
        $label=$look[0]; $detail = "$($t.stage)"
        $issue = $t.state -in 'failed','timeout','retry' -or ($t.verdict -and $t.verdict -notin 'PASS','NOT_REVIEWED')
        if ($issue) {
          $label='需处理'; $look=$TaskLook.failed; if ($show) { $issues++ }
          $detail = if ($t.error) { "$($t.error)" } else { "审查 $($t.verdict)" }
        } elseif ($silent -and $t.state -ne 'done') {
          $label='失联待查'; $look=$TaskLook.failed; if ($show) { $issues++ }; $detail='主控进度超过 150 秒未更新'
        } elseif ($t.state -eq 'queued') {
          if ($show) { $waiting++ }
          if ($t.stage -like '恢复*' -or $t.stage -like '核对*') { $detail=$t.stage } elseif ($t.error) { $label='待转派'; $detail=$t.error } elseif ($batch.state -eq 'starting') { $detail='等待批次启动' } else { $detail='等待空闲工位' }
        } elseif ($t.state -in 'paused','cancelled') { if ($show) { $stopped++ } }
        elseif ($t.state -eq 'done') { if ($show) { $finished++ } }
        else { if ($show) { $current++ }; if ($t.state -in 'reviewing','review-wait') { $detail=$label } }
        $pc=if ($t.state -eq 'reviewing') { '审查机' } elseif ($t.worker) { Name-Of $t.worker } elseif ($t.lastWorker) { "$(Name-Of $t.lastWorker) →" } else { '—' }
        $title=if ($t.title) { "$($t.id)  $($t.title)" } else { $t.id }
        $kind=if ($t.type -eq 'ae') { 'AE' } elseif ($t.type -in $AppTypes) { $AppNames[$t.type] } else { 'Codex' }
        $id="$($batch.runId)/$($t.id)"
        if ($issue -or $silent -or ($t.error -and $active -and $t.state -ne 'done')) {
          $alert="$pc · $title · $detail"
          if ($t.error -and $detail -ne $t.error) { $alert+=" · $($t.error)" }
          if ($show) { $bad += $alert }
          $key="$id/$($t.attempt)/$label"
          if (!$Notified[$key]) {
            $Notified[$key]=$true
            if ($script:QueueLoaded -or $active) { Queue-Alert $id $alert }
          }
        }
        if (!$show) { continue }
        if ($t.state -eq 'queued' -and $t.target) { $detail="等待 $($t.target) 空闲" }
        if ($t.state -in 'paused','queued' -and $t.priority) { $detail+=" · 优先级 $($t.priority)" }
        $batchText=if ($batch.runId -match '^\d{4}(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)') { "$($Matches[1])/$($Matches[2]) $($Matches[3]):$($Matches[4]):$($Matches[5])" } else { $batch.runId }
        if ($batch.project -and $batch.project -ne "工程 $($batch.runId)") { $batchText=$batch.project }
        $info="$id  ·  $pc  ·  $label  ·  $detail"
        if ($t.tokens) { $info+="  ·  $($t.tokens) Token" }
        if ($t.started) { $info+="  ·  开始 $($t.started)" }
        if ($t.error -and $detail -ne $t.error) { $info+="  ·  上次异常 $($t.error)" }
        if ($batch.error) { $info+="  ·  $($batch.error)" }
        $rows += ,@("$kind  ·  $title",$pc,$label,$look[1],$look[2],[string][int]$t.attempt,$detail,$batchText,$batch.runId,$t.id,$info,$(if ($batch.protocol -eq 2) { $t.state } else { "legacy" }))
      }
    }
    if ($activeStations) {
      $resources=@(Resource-Lines $activeStations)
      foreach ($prop in $activeStations.PSObject.Properties) {
        $h=$prop.Value; $key="station/$($prop.Name)"
        $warnings=@($h.error)
        if ($needAe) { $warnings+=$h.aeIssue }
        if ($needCode) { $warnings+=$h.aiIssue }
        if ($needApps) { $warnings+=$h.appError }
        $issue=($warnings|Where-Object { $_ }|Select-Object -Unique) -join ' / '
        if ($issue -and $Notified[$key] -ne $issue) { Queue-Alert $key "$(Name-Of $prop.Name) · $issue" }
        $Notified[$key]=$issue
      }
    }
    if (($projects -join '|') -ne ($UI.ProjectFilter.ItemsSource -join '|')) {
      $script:FillingFilter=$true
      try { $UI.ProjectFilter.ItemsSource=$projects; $UI.ProjectFilter.SelectedItem=$selected }
      finally { $script:FillingFilter=$false }
    }
    $UI.ProjectState.Text=if ($brief) { $brief } else { "全部完成的工程  $success / $($history.Count)" }
    $UI.ProjectState.ToolTip=$UI.ProjectState.Text
    $UI.StationSummary.Text=$resources -join [Environment]::NewLine
    $UI.StationSummary.ToolTip=$UI.StationSummary.Text
    $UI.StationSummary.Visibility=if ($resources.Count) { 'Visible' } else { 'Collapsed' }
    $script:QueueLoaded=$true
    $UI.QueueTime.Text = "$(if ($Monitor) { '只读监看' } else { '主控' })   ·   最近 $($history.Count) 批   ·   $(Get-Date -Format HH:mm:ss) 刷新   ·   每 10 秒读取状态"
    $UI.QueueCounts.Text="执行和审查  $current       排队  $waiting       完成  $finished       暂停或取消  $stopped       需处理  $issues"
    $warnings=@()
    if ($offline) { $warnings+="离线  $(($offline|Select-Object -Unique) -join '、')，每分钟重连" }
    if ($bad) { $warnings+=$bad[0] }
    $UI.QueueAlert.Text=$warnings -join '    ·    '
    $UI.QueueAlert.Visibility=if ($warnings) { 'Visible' } else { 'Collapsed' }
    $UI.QueueEmpty.Visibility=if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    $UI.QueueEmpty.Text=if ($Monitor) { '尚未收到主控发布的批次' } else { '尚无批次，点击右上方软件派工、添加 AE 工程或新建派工' }
    $sig=($rows | ForEach-Object { $_ -join '|' }) -join ';'
    if ($sig -ne $script:QueueSig) {
      $script:QueueSig=$sig
      $sel=$UI.GridQueue.SelectedItem
      $id=if ($sel) { "$($sel['run'])/$($sel['id'])" } else { '' }
      $QueueTable.Rows.Clear()
      foreach ($row in $rows) { [void]$QueueTable.Rows.Add([object[]]$row) }
      if ($id) { foreach ($r in $QueueTable.DefaultView) { if ("$($r['run'])/$($r['id'])" -eq $id) { $UI.GridQueue.SelectedItem=$r; break } } }
      Select-QueueItem
    }
  } catch {
    $UI.QueueTime.Text="刷新失败，保留上一次记录  ·  $($_.Exception.Message)"
    $UI.QueueAlert.Visibility='Visible'; $UI.QueueAlert.Text='暂时无法获取最新进度，请检查共享目录。'
  }
}
$UI.GridQueue.Add_SelectionChanged({ Select-QueueItem })
$UI.GridQueue.Add_MouseDoubleClick({ Inspect-QueueItem })
$UI.BtnInspect.Add_Click({ Inspect-QueueItem })
$UI.BtnRefreshQueue.Add_Click({
  Refresh-Queue
  if ($Monitor -or $Snapshot -or (Is-Busy)) { return }
  $UI.BtnRefreshQueue.IsEnabled=$false
  $UI.BtnRefreshQueue.Content='检测中…'
  [void](Start-Fleet 'health' '检测工位' {
    param($out,$code)
    $UI.BtnRefreshQueue.IsEnabled=$true
    $UI.BtnRefreshQueue.Content='刷新'
    if ($code) { Toast '工位检测失败，请检查主控与共享目录连接' 'err' }
    Refresh-Queue
  } -Silent)
})
$UI.BtnGoTasks.Add_Click({ Show-Page 'tasks' })
$UI.BtnGoAe.Add_Click({ Show-Page 'ae' })
$UI.BtnGoApps.Add_Click({ Show-Page 'apps' })
$UI.NavQueue.Add_Click({ Show-Page 'queue' })
$UI.NavAe.Add_Click({ Show-Page 'ae' })
$UI.NavApps.Add_Click({ Show-Page 'apps' })

# The GUI reads the master's local queue snapshot. A scan never starts a model.
$script:LibRows=@()
$UI.LibView.ItemsSource=@('已发现的软件','已验证的共享操作')
$UI.LibView.SelectedIndex=0
function Filter-Software {
  if ($script:LibLoading) { return }
  $filter=$UI.LibSearch.Text.Trim()
  $station=$UI.LibStation.SelectedItem
  $items=@($script:LibRows|Where-Object {
    $_.view -eq $UI.LibView.SelectedIndex -and (!$station -or $station -eq '全部工位' -or $station -eq $_.station) -and
    (!$filter -or "$($_.label) $($_.engine) $($_.detail)".IndexOf($filter,[StringComparison]::OrdinalIgnoreCase) -ge 0)
  }|Sort-Object rank,engine,station)
  $UI.GridLib.ItemsSource=$items
  $UI.LibUse.IsEnabled=$false
  $UI.LibCount.Text="$($items.Count) 项"
  $UI.LibEmpty.Visibility=if ($items.Count) { 'Collapsed' } else { 'Visible' }
}
function Update-StatusLines {
  $entries=Read-Registry
  $latest=$null
  try {
    $file=Join-Path (Split-Path (Registry-Dir) -Parent) '_updates\latest.json'
    if ([IO.File]::Exists($file) -and [IO.FileInfo]::new($file).Length -le 4MB) {
      $package=Read-JsonFile $file
      $latest=($Utf8.GetString([Convert]::FromBase64String($package.data))|ConvertFrom-Json).version
    }
  } catch {}
  $path=Join-Path $Cfg.masterRoot 'update-enrollment.json'
  $report=$null
  if ([IO.File]::Exists($path)) { try { $report=Read-JsonFile $path } catch {} }
  $pcs=@(Workers|Where-Object { (Is-On $_) -and $_.host -ne 'local' })
  if ((Review-On) -and $Cfg.reviewer.host -ne 'local' -and $Cfg.reviewer.computer -notin $pcs.computer) { $pcs+=@($Cfg.reviewer) }
  foreach ($pc in $pcs) {
    $e=Match-Registry $pc $entries
    $u=$e.update
    $detail=if (!$u.agent) {
      if ($report.($pc.name)) { $report.($pc.name) } else { '等待首次接入' }
    } else {
      $label=if ($u.version) { "版本 $($u.version)" } else { '旧版' }
      $reason=switch ($u.state) {
        'current' { if (!$latest) { '上次正常，更新包暂不可读' } elseif ($latest -ne $u.version) { '等待下次更新' } else { '已同步' } }
        'busy' { '忙碌，空闲时更新' }
        default { "更新失败 $($u.message)" }
      }
      if ($u.publishError) { $reason+=" · 发布异常 $($u.publishError)" }
      try { if (([datetime]::UtcNow-([datetime]$u.checkedUtc).ToUniversalTime()).TotalMinutes -gt 25) { $reason="上报已过期 · 上次 $reason" } } catch {}
      "$label · $reason"
    }
    "$(Name-Of $pc.name)   自动更新 · $detail"
  }
}
function Load-Software {
  $script:LibLoading=$true
  $stats=$null
  try {
    $folder=if ($Cfg.queueDir) { $Cfg.queueDir } else { Join-Path (Split-Path $Kit -Parent) '_queue' }
    $dir=if ($Cfg.adapterDir) { $Cfg.adapterDir } else { Join-Path (Split-Path $folder -Parent) '_adapters' }
    $rows=@();$stations=@('全部工位');$ids=@('自动选择');$summary=@()
    $records=@();$errors=0
    if ([IO.Directory]::Exists($dir)) {
      foreach ($file in Get-ChildItem -LiteralPath $dir -File -Filter '*.json') {
        try {
          $r=Read-JsonFile $file.FullName
          if ($r.schema -ne 1 -or !$r.test.sha256 -or $r.key -ne $file.BaseName -or (Adapter-Key $r.engine $r.abi $r.suffix $r.ext $r.goal) -cne $r.key) { throw '无效记录' }
          Check-Plan $r.plan $r.engine $r.mode $r.ext
          $records+=$r
        } catch { $errors++ }
      }
    }
    $snapshot=Join-Path $folder 'stations.snapshot'
    if ([IO.File]::Exists($snapshot)) {
      $stats=Read-JsonFile $snapshot
      foreach ($prop in $stats.PSObject.Properties|Sort-Object Name) {
        $h=$prop.Value; $name=Name-Of $prop.Name
        $stations+=$name
        if ($h.error) { $summary+="$name   $($h.error)";continue }
        $mem=if ($h.ramMB) { "$([math]::Round($h.freeRamMB/1024,1))/$([math]::Round($h.ramMB/1024,1)) GB" } else { '未知' }
        $gpu=if ($h.vramMB) { "$($h.freeVramMB)/$($h.vramMB) MB" } else { '未知' }
        $summary+="$name   $($h.cpuName) · $($h.cores) 线程 · 可用内存 $mem   $($h.gpuName) · 可用显存 $gpu"
        if ($h.appError) { $summary+="$name   $($h.appError)" }
        $plugin=if ($null -ne $h.aePlugins) { "$($h.aePlugins) 个渲染插件文件" } else { '未统计插件' }
        $nodes=if ($null -ne $h.customNodes) { "$($h.customNodes) 个节点目录 · $($h.checkpoints) 个本机检查点" } else { '以本机服务为准' }
        if ($h.ae) { $rows+=[pscustomobject]@{view=0;rank=0;station=$name;label="After Effects $($h.aeVersion)";engine='aerender';mode='直接渲染';detail="$plugin · 系统字体 $($h.fonts) 项";page='ae'} }
        if ($h.comfy) {
          $state=@{ready='就绪';busy='忙碌';missing='未就绪';start='可自动启动';cooldown='启动冷却';unreachable='队列无响应'}["$($h.comfy)"]
          if ($h.comfy -eq 'missing') { $state=if ($h.comfyFound) { '已装，未启动' } else { '未检测到' } }
          $rows+=[pscustomobject]@{view=0;rank=0;station=$name;label='ComfyUI';engine='comfy';mode=$state;detail=$nodes;page='comfy'}
        }
        foreach ($item in $h.engines) {
          if (!$item.id) { continue }
          if ($item.id -notin $ids) { $ids+=$item.id }
          $matchesFor=@($records|Where-Object { $_.engine -eq $item.id -and $_.abi -eq $item.abi -and $_.mode -eq $item.mode })
          $mode=@{cli='命令行';script='受限脚本';assist='需 AI 试做'}[$item.mode]
          $label="$($item.name) $($item.version)".Trim()
          $family=if ($item.abi -like 'file-*') { '匹配同一版本文件' } else { $item.abi }
          $note=if ($item.mode -eq 'assist') { '已发现，后台操作能力待验证' } else { "$($matchesFor.Count) 个共享操作 · $family" }
          $rank=if ($matchesFor.Count) { 0 } elseif ($item.mode -eq 'assist') { 2 } else { 1 }
          $rows+=[pscustomobject]@{view=0;rank=$rank;station=$name;label=$label;engine=$item.id;mode=$mode;detail=$note;page='adapt'}
          foreach ($r in $matchesFor) {
            $rows+=[pscustomobject]@{view=1;rank=0;station=$name;label=$label;engine=$item.id;mode='直接复用';detail="$($r.suffix) → .$($r.ext) · $($r.goal)";page='adapt';recipe=$r}
          }
        }
        foreach ($tool in $h.tools) {
          $rows+=[pscustomobject]@{view=0;rank=1;station=$name;label=$tool;engine=$tool;mode='本机登记';detail='保留工位自己的启动参数';page='tool'}
        }
      }
    }
    $sel=$UI.AdaptEngine.SelectedItem
    $UI.AdaptEngine.ItemsSource=$ids
    if ($sel -and $sel -in $ids) { $UI.AdaptEngine.SelectedItem=$sel }
    elseif ($sel) { $UI.AdaptEngine.SelectedIndex=-1; $UI.AppGuide.Text="所选软件 $sel 已不可用，请重新选择。" }
    else { $UI.AdaptEngine.SelectedIndex=0 }
    $pc=$UI.LibStation.SelectedItem
    $UI.LibStation.ItemsSource=$stations
    if ($pc -and $pc -in $stations) { $UI.LibStation.SelectedItem=$pc } else { $UI.LibStation.SelectedIndex=0 }
    $script:LibRows=$rows
    $when=if ($stats) { [IO.File]::GetLastWriteTime($snapshot).ToString('MM/dd HH:mm') } else { '尚未扫描' }
    $UI.LibState.Text="$when   ·   $($stations.Count-1) 台工位   ·   $($records.Count) 个共享操作   ·   每 5 分钟自动检测"
    if ($errors) { $UI.LibState.Text+="  ·  $errors 个无效记录" }
    $summary+=@(Update-StatusLines)
    $UI.LibHardware.Text=if ($summary.Count) { $summary -join [Environment]::NewLine } else { '点击「检测软件」读取在线工位的硬件和软件信息。' }
  } catch { $UI.LibState.Text="读取失败 $($_.Exception.Message)" }
  finally { $script:LibLoading=$false }
  Filter-Software
}
function Use-Software {
  $row=$UI.GridLib.SelectedItem
  if (!$row) { return }
  if ($row.page -eq 'ae') { Show-Page 'ae';return }
  Show-Page 'apps'
  $UI.AppMode.SelectedIndex=[array]::IndexOf($AppTypes,$row.page)
  if ($row.page -eq 'tool') { $UI.AppTool.Text=$row.engine }
  if ($row.page -eq 'adapt') {
    $UI.AdaptEngine.SelectedItem=$row.engine
    $UI.AdaptAI.IsChecked=!$row.recipe
    $UI.AdaptAssist.IsChecked=$false
    $UI.AdaptGoal.Text="$($row.recipe.goal)"
    $UI.AdaptExt.Text=if ($row.recipe) { $row.recipe.ext } else { 'png' }
    if ($row.recipe) { $UI.AppGuide.Text="已选 $($row.detail) 。请添加 $($row.recipe.suffix) 文件，兼容工位可直接复用。" }
    if ($row.mode -eq '需 AI 试做') { $UI.AppGuide.Text='此软件仅检测到安装。若允许 AI 在任务副本中尝试后台操作，请勾选「允许 AI 试做」。' }
  }
}
$UI.LibView.Add_SelectionChanged({ Filter-Software })
$UI.LibStation.Add_SelectionChanged({ Filter-Software })
$UI.LibSearch.Add_TextChanged({ Filter-Software })
$UI.GridLib.Add_SelectionChanged({ $UI.LibUse.IsEnabled=[bool]$UI.GridLib.SelectedItem })
$UI.GridLib.Add_MouseDoubleClick({ Use-Software })
$UI.LibUse.Add_Click({ Use-Software })
$UI.AdaptAI.Add_Unchecked({ $UI.AdaptAssist.IsChecked=$false })
$UI.AdaptAssist.Add_Checked({ $UI.AdaptAI.IsChecked=$true })
$UI.NavSoftware.Add_Click({ Show-Page 'software' })
function Scan-Software {
  if ($Monitor -or $Snapshot -or $script:ScanProcess) { return }
  try {
    $cfgArg=if ($ConfigFile) { ' -Config "'+$CfgPath+'"' } else { '' }
    $UI.LibRefresh.IsEnabled=$false
    $UI.LibRefresh.Content='检测中…'
    $script:ScanProcess=Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList ("-NoProfile -ExecutionPolicy Bypass -File ""$Fleet"" health -Action enroll"+$cfgArg)
    $null=$script:ScanProcess.Handle
    $script:NextScan=(Get-Date).AddMinutes(5)
  } catch {
    $UI.LibRefresh.Content='检测软件';$UI.LibRefresh.IsEnabled=$true
    $script:ScanProcess=$null; $script:NextScan=(Get-Date).AddMinutes(5)
    Toast $_.Exception.Message 'err'
  }
}
$UI.LibRefresh.Add_Click({ Scan-Software })
$script:NextScan=Get-Date
$libTimer=[Windows.Threading.DispatcherTimer]::new()
$libTimer.Interval=[TimeSpan]::FromSeconds(5)
$libTimer.Add_Tick({
  if ($script:ScanProcess) {
    if (!$script:ScanProcess.HasExited) { return }
    $failed=$script:ScanProcess.ExitCode -ne 0
    $script:ScanProcess.Dispose();$script:ScanProcess=$null
    $UI.LibRefresh.Content='检测软件';$UI.LibRefresh.IsEnabled=$true
    if ($failed) { Toast '软件检测失败，请检查主控与共享目录。' 'err' }
    if ($script:Page -in 'software','apps') { Load-Software }
  } elseif ((Get-Date) -ge $script:NextScan -and !(Is-Busy)) { Scan-Software }
})

$AppTable=New-Object System.Data.DataTable
foreach ($col in 'type','label','file','ext','start','seconds','size','detail','inputNode','input','workflow','tool','engine','goal','minVramMB','minRamMB','allowAI','assist') { [void]$AppTable.Columns.Add($col) }
$UI.GridApps.ItemsSource=$AppTable.DefaultView
$UI.AppMode.ItemsSource=@($AppTypes|ForEach-Object { $AppNames[$_] })
$script:AppFlow=''
function Update-AppPage {
  $n=$AppTable.Rows.Count
  $UI.AppEmpty.Visibility=if ($n) { 'Collapsed' } else { 'Visible' }
  $UI.AppRun.IsEnabled=$n -gt 0 -and !(Is-Busy)
  $UI.AppRemove.IsEnabled=$UI.GridApps.SelectedItems.Count -gt 0
  $UI.AppCopy.IsEnabled=$UI.AppRemove.IsEnabled
  $UI.AppHint.Text="$n 项  ·  上方参数用于新添加的文件。选中一行可复制，双击表格可调整尺寸和剪切时间。结果在工程队列里双击查看。"
}
function Set-AppMode {
  $mode=$AppTypes[$UI.AppMode.SelectedIndex]
  $UI.AdaptOpts.Visibility=if ($mode -eq 'adapt') { 'Visible' } else { 'Collapsed' }
  $UI.AdaptSettings.Visibility=$UI.AdaptOpts.Visibility
  $UI.AppComfyOpts.Visibility=if ($mode -eq 'comfy') { 'Visible' } else { 'Collapsed' }
  $UI.AppDirect.Visibility=$UI.AppComfyOpts.Visibility
  $UI.AppMediaOpts.Visibility=if ($mode -in 'image','cut','transcode') { 'Visible' } else { 'Collapsed' }
  $UI.AppToolOpts.Visibility=if ($mode -eq 'tool') { 'Visible' } else { 'Collapsed' }
  $UI.AppClipOpts.Visibility=if ($mode -eq 'cut') { 'Visible' } else { 'Collapsed' }
  $UI.AppFormat.ItemsSource=if ($mode -eq 'image') { @('png','jpg','webp') } else { @('mp4','mov','webm') }
  $UI.AppFormat.SelectedIndex=0
  $UI.AppAdd.Content=if ($mode -eq 'comfy') { '加图片' } else { '批量添加' }
  $UI.AppGuide.Text=switch ($mode) {
    'comfy' { '使用 API 格式 JSON。图生图先选工作流，再加多张图片。只有一个 LoadImage 时节点留空。无需上传图片时直接添加 JSON。' }
    'image' { '批量转换图片格式并等比缩放到指定范围内。尺寸示例 1600x900，留空保留原尺寸。每张图独立派工。' }
    'cut' { '填写起点和时长，支持小数秒。同一个视频剪多段，用复制选中再逐行修改时间。尺寸留空保留原尺寸。' }
    'transcode' { 'MP4 使用 H.264，MOV 使用 ProRes 422，WebM 使用 VP9。尺寸示例 1920x1080，保持比例并补边。' }
    'adapt' { '例如「水平翻转」输出 png，或「提取音频」输出 wav。优先用已验证步骤。首次 AI 适配会消耗额度，AI 试做会在每次执行时调用 Codex。' }
    'tool' { '由工位管理员在本机登记程序名、固定参数和输出格式。主控只下发文件和登记名。' }
  }
}
function Add-AppRow($t) {
  $file=if ($t.input) { [IO.Path]::GetFileName($t.input) } else { '工作流自带输入' }
  $detail=if ($t.workflow) { [IO.Path]::GetFileName($t.workflow) } elseif ($t.type -eq 'adapt') { "$($t.engine) · $($t.goal)" } else { "$($t.tool)" }
  [void]$AppTable.Rows.Add($t.type,$AppNames[$t.type],$file,"$($t.ext)","$($t.start)","$($t.seconds)","$($t.size)",$detail,"$($t.inputNode)","$($t.input)","$($t.workflow)","$($t.tool)","$($t.engine)","$($t.goal)","$($t.minVramMB)","$($t.minRamMB)","$([bool]$t.allowAI)","$([bool]$t.assist)")
}
function Select-AppFiles($direct) {
  $mode=$AppTypes[$UI.AppMode.SelectedIndex]
  if ($mode -eq 'comfy' -and !$direct -and !$script:AppFlow) { Toast '请先选择 API 工作流' 'warn';return }
  if ($mode -eq 'adapt' -and (!$UI.AdaptGoal.Text.Trim() -or $UI.AdaptExt.Text.Trim() -notmatch '^[a-z0-9]{1,10}$' -or !$UI.AdaptEngine.SelectedItem)) { Toast '请选择软件并填写操作和输出扩展名' 'warn'; return }
  if ($mode -eq 'tool' -and $UI.AppTool.Text.Trim() -notmatch '^[\w-]{1,40}$') { Toast '请填写工位登记名' 'warn';return }
  $d=New-Object Microsoft.Win32.OpenFileDialog
  $d.Multiselect=$true
  $d.Filter=if ($direct) { 'ComfyUI API (*.json)|*.json' }
    elseif ($mode -in 'image','comfy') { '图片|*.jpg;*.jpeg;*.png;*.webp;*.bmp;*.tif;*.tiff;*.avif' }
    elseif ($mode -in 'tool','adapt') { '所有文件|*.*' }
    else { '视频|*.mp4;*.mov;*.avi;*.mkv;*.webm;*.m4v;*.mxf;*.mpg;*.mpeg;*.ts;*.mts;*.m2ts;*.flv;*.wmv' }
  if (!$d.ShowDialog($window)) { return }
  foreach ($path in $d.FileNames) {
    $item=@{type=$mode}
    if (!$direct) { $item.input=To-Unc $path }
    if ($mode -eq 'comfy') {
      if ($direct) { $item.workflow=To-Unc $path }
      else { $item.workflow=$script:AppFlow; $item.inputNode=$UI.AppNode.Text.Trim() }
    } elseif ($mode -eq 'adapt') {
      $item.engine=if ($UI.AdaptEngine.SelectedIndex -eq 0) { 'auto' } else { "$($UI.AdaptEngine.SelectedItem)" }
      $item.goal=$UI.AdaptGoal.Text.Trim();$item.ext=$UI.AdaptExt.Text.Trim()
      $item.allowAI=[bool]$UI.AdaptAI.IsChecked; $item.assist=[bool]$UI.AdaptAssist.IsChecked
      $item.minRamMB=$UI.AdaptRAM.Text.Trim(); $item.minVramMB=$UI.AdaptVRAM.Text.Trim()
    } elseif ($mode -eq 'tool') { $item.tool=$UI.AppTool.Text.Trim() }
    else {
      $item.ext=$UI.AppFormat.SelectedItem
      $item.size=$UI.AppSize.Text.Trim()
      if ($mode -eq 'cut') { $item.start=$UI.AppStart.Text.Trim();$item.seconds=$UI.AppSeconds.Text.Trim() }
    }
    Add-AppRow $item
  }
  Update-AppPage
}
function Save-AppDraft([switch]$Check) {
  [void]$UI.GridApps.CommitEdit('Cell',$true); [void]$UI.GridApps.CommitEdit('Row',$true)
  $items=@(foreach ($r in $AppTable.Rows) {
    $o=[ordered]@{id=('M{0:000}' -f ($AppTable.Rows.IndexOf($r)+1));type=$r.type}
    foreach ($key in 'input','workflow','tool','ext','start','seconds','size','inputNode','engine','goal','minRamMB','minVramMB') {
      $value="$($r[$key])".Trim()
      if ($value) { $o[$key]=$value }
    }
    if ($r.type -eq 'adapt') { $o.allowAI=$r.allowAI -eq 'True';$o.assist=$r.assist -eq 'True' }
    $t=[pscustomobject]$o
    if ($Check) {
      try { Validate-App $t } catch { throw "$($t.id) · $($_.Exception.Message)" }
    }
    $t
  })
  if ($Check -and $UI.AdaptBudget.Text -notmatch '^\d{1,10}$') { throw 'AI 预算请输入非负整数，0 表示不限' }
  $draft=@{projectName=$UI.AppProject.Text.Trim();maxAttempts=$UI.AppMax.Text;tokenBudget=$UI.AdaptBudget.Text;items=$items}
  [void][IO.Directory]::CreateDirectory($Cfg.masterRoot)
  $path=Join-Path $Cfg.masterRoot 'apps-draft.json'
  Write-JsonFile $draft $path
  return $path
}
function Load-AppDraft {
  $path=Join-Path $Cfg.masterRoot 'apps-draft.json'
  if (Test-Path -LiteralPath $path) {
    try {
      $draft=Read-JsonFile $path
      $UI.AppProject.Text="$($draft.projectName)"
      if ($null -ne $draft.tokenBudget) { $UI.AdaptBudget.Text="$($draft.tokenBudget)" }
      if ($draft.maxAttempts) { $UI.AppMax.Text="$($draft.maxAttempts)" }
      foreach ($item in $draft.items) { Add-AppRow $item }
    } catch { Log "本地任务草稿无法读取 $($_.Exception.Message)" }
  }
}
$UI.AppGraph.Add_Click({
  $d=New-Object Microsoft.Win32.OpenFileDialog
  $d.Filter='ComfyUI API (*.json)|*.json'
  if ($d.ShowDialog($window)) {
    $script:AppFlow=To-Unc $d.FileName
    $UI.AppGraphName.Text=[IO.Path]::GetFileName($script:AppFlow)
    $UI.AppGraphName.ToolTip=$script:AppFlow
  }
})
$UI.AppMode.Add_SelectionChanged({ Set-AppMode })
$UI.AppMode.SelectedIndex=0
$UI.AppAdd.Add_Click({ Select-AppFiles $false })
$UI.AppDirect.Add_Click({ Select-AppFiles $true })
$UI.GridApps.Add_SelectionChanged({ Update-AppPage })
$UI.AppRemove.Add_Click({
  foreach ($view in @($UI.GridApps.SelectedItems)) { $AppTable.Rows.Remove($view.Row) }
  Update-AppPage
})
$UI.AppCopy.Add_Click({
  [void]$UI.GridApps.CommitEdit('Row',$true)
  foreach ($view in @($UI.GridApps.SelectedItems)) { [void]$AppTable.Rows.Add($view.Row.ItemArray) }
  Update-AppPage
})
$UI.AppRun.Add_Click({
  if (Is-Busy) { Toast '请等待当前操作完成' 'warn';return }
  if (!@(Workers|Where-Object { Is-On $_ }).Count) { Toast '没有启用的工作机' 'warn';return }
  if ($UI.AppMax.Text -notmatch '^([1-9]|10)$') { Toast '尝试次数须为 1 到 10' 'warn';return }
  try { $script:AppDraftFile=Save-AppDraft -Check } catch { Toast $_.Exception.Message 'err' 8;return }
  Confirm "下发 $($AppTable.Rows.Count) 个本地任务？" '请确认素材和工作流可信。工位可自动启动已配置的 ComfyUI。智能适配会共享操作描述，允许 AI 时会消耗额度，勾选试做后 Codex 可处理输入副本。' '加入队列' {
    [void](Start-Fleet "run -Tasks ""$script:AppDraftFile""" '下发本地软件任务' {
      param($out,$code)
      Update-AppPage
      if ($code) { Toast '下发失败，请查看控制台' 'err' } else { $script:FollowLatest=$true; Show-Page 'queue'; Toast '已加入工程队列' 'ok' }
    })
  }
})



# ================================================================== AE 批量渲染
$AeTable=New-Object System.Data.DataTable
foreach ($col in 'project','comp','ext','template','size','frames','seconds','fonts','plugins','media','aeVersion','allowBlack') { [void]$AeTable.Columns.Add($col) }
$UI.GridAe.Columns[2].ItemsSource = @('mp4','mov','avi')
$UI.GridAe.ItemsSource=$AeTable.DefaultView
function Update-AeCount {
  $n=$AeTable.Rows.Count
  $UI.BtnAeRun.IsEnabled=($n -gt 0 -and (!(Is-Busy) -or $script:Silent))
  $UI.AeEmpty.Visibility=if ($n) { 'Collapsed' } else { 'Visible' }
  $UI.AeHint.Text="$n 项  ·  每台同时渲染 1 项  ·  结果在主控批次的 tasks 文件夹，双击工程队列中的任务查看。"
}
function Save-AeDraft {
  [void]$UI.GridAe.CommitEdit('Cell',$true); [void]$UI.GridAe.CommitEdit('Row',$true)
  $items=@(foreach ($r in $AeTable.Rows) {
    $o=[pscustomobject]@{ id=('AE{0:000}' -f ($AeTable.Rows.IndexOf($r)+1)); type='ae'; project="$($r['project'])"; comp="$($r['comp'])".Trim(); ext="$($r['ext'])"; template="$($r['template'])".Trim(); projectName=$UI.AeProject.Text.Trim(); maxAttempts=$UI.AeMax.Text }
    if ($o.ext -eq 'mp4' -and $UI.BackupMp4.IsChecked) { Set-Prop $o 'mp4Fallback' $true }
    if ("$($r['allowBlack'])".Trim() -eq '是') { Set-Prop $o 'allowBlack' $true }
    foreach ($field in 'size','frames','seconds','aeVersion','fonts','plugins','media') {
      $value="$($r[$field])".Trim()
      if (!$value) { continue }
      if ($field -in 'fonts','plugins','media') { $value=@(Text-List $value) }
      Set-Prop $o $field $value
    }
    $o
  })
  if (!(Test-Path -LiteralPath $Cfg.masterRoot)) { [void][IO.Directory]::CreateDirectory($Cfg.masterRoot) }
  Write-JsonFile $items (Join-Path $Cfg.masterRoot 'ae-draft.json')
  $items
}
$UI.BtnAeAdd.Add_Click({
  $d=New-Object Microsoft.Win32.OpenFileDialog; $d.Filter='After Effects (*.aep)|*.aep'; $d.Multiselect=$true
  if ($d.ShowDialog($window)) {
    foreach ($p in $d.FileNames) { [void]$AeTable.Rows.Add($p,'#1','mp4','') }
    Update-AeCount
  }
})
$UI.GridAe.Add_SelectionChanged({ $UI.BtnAeRemove.IsEnabled=$UI.GridAe.SelectedItems.Count -gt 0 })
$UI.BtnAeRemove.Add_Click({
  foreach ($item in @($UI.GridAe.SelectedItems)) { $AeTable.Rows.Remove($item.Row) }
  Update-AeCount
})
$UI.BtnAeRun.Add_Click({
  if (Is-Busy) { Toast '请等待当前操作完成' 'warn'; return }
  if (!@(Workers | Where-Object { Is-On $_ }).Count) { Toast '没有启用的工作机' 'warn'; return }
  if ($UI.AeMax.Text -notmatch '^([1-9]|10)$') { Toast '尝试次数须为 1 到 10' 'warn';return }
  if ($UI.BackupMp4.IsChecked -and [int]$UI.AeMax.Text -lt 2) { Toast '备用编码至少要允许 2 次尝试' 'warn';return }
  $items=@(Save-AeDraft)
  foreach ($t in $items) {
    if (($t.size -and $t.size -notmatch '^\d{2,5}x\d{2,5}$') -or ($t.frames -and $t.frames -notmatch '^[1-9]\d{0,7}$') -or ($t.seconds -and $t.seconds -notmatch '^\d+(\.\d+)?$') -or !(Test-Path -LiteralPath $t.project -PathType Leaf) -or !$t.comp -or $t.comp -match '["\r\n]|\\$|^#0' -or $t.template -match '["\r\n]|\\$' -or $t.ext -notin 'mov','avi','mp4') {
      Toast "请核对 $($t.id) 的工程、合成名、格式和验收规格" 'warn' 6; return
    }
  }
  $script:AeFile = Join-Path $Cfg.masterRoot 'ae-draft.json'
  $warning='会打包所选工程及同级 Footage、(Footage) 文件夹。请确认这些素材允许发送，输出模块与格式匹配。回传后将完整解码检查。'
  if ($UI.BackupMp4.IsChecked) { $warning+=' 已启用 MP4 备用编码。需要额外无损 AVI 空间，备用输出为 H.264 8 位、CRF 17、AAC 音频，不保留原模板的编码参数和透明通道。' }
  Confirm "开始渲染 $($items.Count) 项？" $warning '加入队列' {
    [void](Start-Fleet "run -Tasks ""$script:AeFile""" '下发 AE 工程' {
      param($out,$code)
      Update-AeCount
      if ($code -eq 0) { Show-Page 'queue'; Toast '已加入工程队列' 'ok' } else { Toast '下发失败，详情见控制台' 'err' }
    })
  }
})

# ================================================================== 运行（实时监控）
function RunsRoot { Join-Path $Cfg.masterRoot 'runs' }
function Current-RunDir { if ($UI.CmbRun.SelectedItem) { Join-Path (RunsRoot) "$($UI.CmbRun.SelectedItem)" } }
$VerdictText = @{ PASS = '通过'; NEEDS_CHANGES = '需修改'; FAIL = '不通过'; NOT_REVIEWED = '未审查'; SKIPPED = '跳过'; UNKNOWN = '无法识别' }
$VerdictFg = @{ PASS = '#3DDC97'; NEEDS_CHANGES = '#F2B34B'; FAIL = '#FF5D6C' }
$TaskLook = @{
  paused=@('已暂停','#F2B34B','#342711'); cancelled=@('已取消','#B2B8C4','#222733')
  retry = @('异常', '#FF5D6C', '#2E1418')
  queued = @('排队', '#8B93A7', '#1A1E27'); running = @('执行中', '#9DB0FF', '#18203A'); 'review-wait' = @('待审查', '#C3B5FF', '#211B3A'); reviewing = @('审查中', '#C3B5FF', '#211B3A')
  done = @('完成', '#3DDC97', '#0F2A20'); failed = @('失败', '#FF5D6C', '#2E1418'); timeout = @('超时', '#FF5D6C', '#2E1418')
}
function Parse-Time($s) { try { [datetime]::ParseExact("$s", 'yyyy-MM-dd HH:mm:ss', $null) } catch { $null } }
function Fmt-Span($ts) { if (-not $ts) { return '' }; if ($ts.TotalHours -ge 1) { '{0}h{1:00}m' -f [int][Math]::Floor($ts.TotalHours), $ts.Minutes } else { '{0}:{1:00}' -f [int][Math]::Floor($ts.TotalMinutes), $ts.Seconds } }
function Latest-Run {
  $root = RunsRoot; if (-not (Test-Path -LiteralPath $root)) { return $null }
  $d = Get-ChildItem -LiteralPath $root -Directory | Sort-Object Name -Descending | Select-Object -First 1; if (-not $d) { return $null }
  try {
    $r = Read-JsonFile (Join-Path $d.FullName 'run.json')
    $lab = @{ starting = '启动中'; running = '运行中'; done = '已完成'; error = '出错' }["$($r.state)"]
    $n = @(Get-ChildItem -LiteralPath (Join-Path $d.FullName 'tasks') -Directory -ErrorAction SilentlyContinue).Count
    [pscustomobject]@{ label = $lab; sub = "$($d.Name) · $n 个任务" }
  } catch { $null }
}
$script:RunSig = ''; $script:LaneSig = ''
$RunTable = New-Object System.Data.DataTable
foreach ($col in 'id', 'pc', 'state', 'stateFg', 'stateBg', 'verdict', 'verdictFg', 'files', 'took') { [void]$RunTable.Columns.Add($col) }
$UI.GridR.ItemsSource = $RunTable.DefaultView
$script:FillingRuns = $false
function Refresh-Runs {
  $root = RunsRoot; $sel = $UI.CmbRun.SelectedItem
  $names = @(); if (Test-Path -LiteralPath $root) { $names = @(Get-ChildItem -LiteralPath $root -Directory | Sort-Object Name -Descending | ForEach-Object { $_.Name }) }
  $script:FillingRuns = $true
  $cur = @($UI.CmbRun.Items | ForEach-Object { "$_" })
  if (($cur -join '|') -ne ($names -join '|')) { $UI.CmbRun.Items.Clear(); foreach ($n in $names) { [void]$UI.CmbRun.Items.Add($n) } }
  if ($names.Count) { if ($script:FollowLatest -or -not $sel -or $names -notcontains $sel) { $UI.CmbRun.SelectedIndex = 0; $script:FollowLatest = $false } else { $UI.CmbRun.SelectedItem = $sel } }
  $script:FillingRuns = $false
  $script:RunSig = ''; $script:LaneSig = ''
  Refresh-RunView
}
function Lane-Chip([string]$id, [string]$state, [bool]$pinned = $false) {
  $l = $TaskLook[$state]; if (-not $l) { $l = $TaskLook.queued }
  $pin = if ($pinned) { "<TextBlock Text=`"&#xE718;`" FontFamily=`"Segoe Fluent Icons, Segoe MDL2 Assets`" FontSize=`"9`" Foreground=`"$($l[1])`" Margin=`"0,0,5,0`" VerticalAlignment=`"Center`"/>" } else { '' }
  "<Border CornerRadius=`"6`" Background=`"$($l[2])`" Padding=`"8,3`" Margin=`"0,0,6,4`" Tag=`"$($state)`"><StackPanel Orientation=`"Horizontal`">$pin<TextBlock Text=`"$(X $id)`" FontFamily=`"Cascadia Mono, Consolas`" FontSize=`"11.5`" Foreground=`"$($l[1])`"/></StackPanel></Border>"
}
function Refresh-RunView {
  $dir = Current-RunDir
  if (-not $dir) {
    $UI.RunState.Text = '还没有运行记录'; $UI.RunMeta.Text = '到「任务」下发第一批吧'; $UI.RunCounts.Children.Clear(); $UI.Lanes.Children.Clear(); $RunTable.Rows.Clear(); $UI.ProgFill.Width = 0
    Stop-Pulse $UI.RunRing $UI.RunRingS
    $UI.LiveBoard.Children.Clear(); $script:LiveSig = ''; $UI.LiveEmpty.Visibility = 'Visible'; return
  }
  try { $run = Read-JsonFile (Join-Path $dir 'run.json') } catch { return }
  $states = @()
  $tDir = Join-Path $dir 'tasks'
  if (Test-Path -LiteralPath $tDir) { foreach ($d in Get-ChildItem -LiteralPath $tDir -Directory | Sort-Object Name) { $f = Join-Path $d.FullName 'state.json'; if (Test-Path -LiteralPath $f) { try { $states += Read-JsonFile $f } catch {} } } }
  # 按 tasks.json 的顺序
  try { $order = @(Read-JsonFile (Join-Path $dir 'tasks.json') | ForEach-Object { $_.id }); $states = @($states | Sort-Object { [Array]::IndexOf($order, $_.id) }) } catch {}
  $active = "$($run.state)" -in 'starting', 'running'
  $script:RunActive = $active
  # 头部
  $lab = @{ starting = '启动中'; running = '运行中'; done = '已完成'; error = '出错' }["$($run.state)"]
  $UI.RunState.Text = $lab
  $t0 = Parse-Time $run.started; $t1 = if ($run.finished) { Parse-Time $run.finished } else { Get-Date }
  $UI.RunMeta.Text = "$(Split-Path $dir -Leaf)   ·   用时 $(if ($t0) { Fmt-Span ($t1 - $t0) })" + $(if ($run.baseCommit) { "   ·   $("$($run.baseCommit)".Substring(0, 7))" } else { '' })
  $dotColor = if ($run.state -eq 'error') { '#FF5D6C' } elseif ($active) { '#7B8CFF' } else { '#3DDC97' }
  $UI.RunDot.Fill = Brush $dotColor
  if ($active) { if (-not $script:RunPulse) { Start-Pulse $UI.RunRing $UI.RunRingS $dotColor 2.4; $script:RunPulse = $true } } else { Stop-Pulse $UI.RunRing $UI.RunRingS; $script:RunPulse = $false }
  $cnt = [ordered]@{ '完成' = @($states | Where-Object { $_.state -eq 'done' }).Count; '执行' = @($states | Where-Object { $_.state -eq 'running' }).Count; '审查' = @($states | Where-Object { $_.state -in 'review-wait', 'reviewing' }).Count; '排队' = @($states | Where-Object { $_.state -eq 'queued' }).Count; '失败' = @($states | Where-Object { $_.state -in 'failed', 'timeout' }).Count }
  $cc = @{ '完成' = '#3DDC97'; '执行' = '#9DB0FF'; '审查' = '#C3B5FF'; '排队' = '#8B93A7'; '失败' = '#FF5D6C' }
  $UI.RunCounts.Children.Clear()
  foreach ($k in $cnt.Keys) { [void]$UI.RunCounts.Children.Add((Parse-Frag "<StackPanel $NS Orientation=`"Horizontal`" Margin=`"22,0,0,0`"><TextBlock Text=`"$($cnt[$k])`" FontFamily=`"Cascadia Mono, Consolas`" FontSize=`"16`" FontWeight=`"SemiBold`" Foreground=`"$(if ($cnt[$k]) { $cc[$k] } else { '#3A4152' })`" VerticalAlignment=`"Center`"/><TextBlock Text=`"$k`" Foreground=`"#5A6274`" FontSize=`"12`" Margin=`"6,0,0,0`" VerticalAlignment=`"Center`"/></StackPanel>")) }
  $total = [Math]::Max(1, $states.Count); $fin = $cnt['完成'] + $cnt['失败']
  $w = $UI.ProgTrack.ActualWidth * $fin / $total
  if ([Math]::Abs($UI.ProgFill.ActualWidth - $w) -gt 0.5) { $UI.ProgFill.BeginAnimation([Windows.FrameworkElement]::WidthProperty, (Ani $w 600)) }
  $warn = @()
  if ($run.repoHadUncommittedChanges) { $warn += '项目有未提交的修改，子机器拿到的是最后一次提交' }
  if ($run.reviewSkipped) { $warn += '审查机不在线，本批跳过审查' }
  if (@($run.offline).Count -and "$($run.offline)") { $warn += "开始时离线、未参与：$((@($run.offline) | ForEach-Object { Name-Of $_ }) -join '、')" }
  if ($run.error) { $warn += "错误：$($run.error)" }
  $firstIssue = $states | Where-Object { $_.error -or $_.applyError -or $_.state -eq 'retry' } | Select-Object -First 1
  if ($firstIssue) { $warn += "$($firstIssue.id)  $($firstIssue.error)$($firstIssue.applyError)" }
  $UI.RunWarn.ToolTip = $warn -join [Environment]::NewLine
  $UI.RunWarn.Text = ($warn -join '    ·    '); $UI.RunWarn.Visibility = $(if ($warn) { 'Visible' } else { 'Collapsed' })

  # 车道：每台电脑接了哪些任务（动态分配一目了然）
  $lanes = @(@($run.lanes) | Where-Object { $_ -and $_.name })
  if (-not $lanes) { $lanes = @($states | Where-Object { $_.worker } | Select-Object -ExpandProperty worker -Unique | ForEach-Object { [pscustomobject]@{ name = $_; slots = 1 } }) }
  $sig = (($states | ForEach-Object { "$($_.id):$($_.state):$($_.worker)" }) -join ',') + "|$($lanes.Count)"
  if ($sig -ne $script:LaneSig) {
    $script:LaneSig = $sig
    $UI.Lanes.Children.Clear()
    $rowsX = @()
    $q = @($states | Where-Object { $_.state -eq 'queued' })
    $rowsX += , @('队列', 'QUEUE', (($q | ForEach-Object { Lane-Chip $_.id 'queued' ([bool]"$($_.pinned)") }) -join ''), "$($q.Count)")
    foreach ($ln in $lanes) {
      $mine = @($states | Where-Object { $_.worker -eq $ln.name } | Sort-Object { "$($_.started)" })
      $busy = @($mine | Where-Object { $_.state -eq 'running' }).Count
      $chips = ($mine | ForEach-Object { Lane-Chip $_.id $(if ($_.state -in 'review-wait', 'reviewing') { 'done' } else { $_.state }) }) -join ''
      $rowsX += , @((Name-Of $ln.name), "$busy/$([int]$ln.slots) 忙", $chips, "$(@($mine | Where-Object { $_.state -notin 'running' }).Count)")
    }
    if ((Review-On) -or @($states | Where-Object { $_.verdict }).Count) {
      $rv = @($states | Where-Object { $_.state -in 'review-wait', 'reviewing' })
      $rowsX += , @('审查', 'CLAUDE', (($rv | ForEach-Object { Lane-Chip $_.id $(if ($_.state -eq 'reviewing') { 'running' } else { 'review-wait' }) }) -join ''), "$(@($states | Where-Object { $_.verdict -and $_.verdict -notin 'SKIPPED', 'NOT_REVIEWED' }).Count)")
    }
    foreach ($r in $rowsX) {
      $empty = if (-not $r[2]) { '<TextBlock Text="—" Foreground="#353B49" Margin="0,2,0,0"/>' } else { '' }
      $row = Parse-Frag @"
<Grid $NS Margin="0,4,0,4">
  <Grid.ColumnDefinitions><ColumnDefinition Width="150"/><ColumnDefinition Width="*"/><ColumnDefinition Width="60"/></Grid.ColumnDefinitions>
  <StackPanel Orientation="Horizontal" VerticalAlignment="Top" Margin="0,3,0,0">
    <TextBlock Text="$(X $r[0])" Foreground="#C9CEDA" FontSize="12.5" MaxWidth="80" TextTrimming="CharacterEllipsis"/>
    <TextBlock Text="$(X $r[1])" Foreground="#4A5162" FontFamily="Cascadia Mono, Consolas" FontSize="10.5" Margin="8,1,0,0"/>
  </StackPanel>
  <WrapPanel Grid.Column="1">$($r[2])$empty</WrapPanel>
  <TextBlock Grid.Column="2" Text="$(X $r[3])" Foreground="#4A5162" FontFamily="Cascadia Mono, Consolas" FontSize="11" HorizontalAlignment="Right" Margin="0,3,0,0"/>
</Grid>
"@
      [void]$UI.Lanes.Children.Add($row)
      # 执行中的任务：呼吸闪烁
      foreach ($chip in @($row.Children[1].Children)) {
        if ($chip.Tag -eq 'running' -and $Motion) { $a = Ani 0.45 900 1; $a.AutoReverse = $true; $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever; $a.EasingFunction = $null; $chip.BeginAnimation([Windows.UIElement]::OpacityProperty, $a) }
      }
    }
  }

  if ($script:RunView -eq 'live') { Update-LiveBoard $dir $states $lanes $active }

  # 任务表
  $now = Get-Date
  $tsig = (($states | ForEach-Object { "$($_.id):$($_.state):$($_.verdict):$($_.worker):$($_.filesChanged)" }) -join ',') + $(if ($active) { $now.ToString('HHmmss') } else { '' })
  if ($tsig -ne $script:RunSig) {
    $script:RunSig = $tsig
    $selId = if ($UI.GridR.SelectedItem) { "$($UI.GridR.SelectedItem['id'])" } else { $script:SelTask }
    $RunTable.Rows.Clear()
    foreach ($s in $states) {
      $l = $TaskLook["$($s.state)"]; if (-not $l) { $l = @("$($s.state)", '#8B93A7', '#1A1E27') }
      $v = if ($s.verdict) { if ($VerdictText.ContainsKey("$($s.verdict)")) { $VerdictText["$($s.verdict)"] } else { "$($s.verdict)" } } else { '' }
      $a = Parse-Time $s.started; $b = if ($s.finished) { Parse-Time $s.finished } elseif ($s.state -in 'running', 'review-wait', 'reviewing') { $now } else { $null }
      $pc = if ($s.worker) { Name-Of $s.worker } elseif ($s.pinned) { "→ $(Name-Of $s.pinned)" } else { '—' }
      [void]$RunTable.Rows.Add("$($s.id)", $pc, $l[0], $l[1], $l[2], $v, $(if ($VerdictFg.ContainsKey("$($s.verdict)")) { $VerdictFg["$($s.verdict)"] } else { '#8B93A7' }), "$($s.filesChanged)", $(if ($a -and $b) { Fmt-Span ($b - $a) } else { '' }))
    }
    if ($selId) { foreach ($rv in $RunTable.DefaultView) { if ("$($rv['id'])" -eq $selId) { $UI.GridR.SelectedItem = $rv; break } } }
    if (-not $UI.GridR.SelectedItem -and $RunTable.Rows.Count) { $UI.GridR.SelectedIndex = 0 }
  }
}
function View-File { $c = @($UI.ViewSeg.Children | Where-Object { $_.IsChecked })[0]; if ($c) { "$($c.Tag)" } else { 'review.md' } }
function Selected-TaskDir { $dir = Current-RunDir; if (-not $dir -or -not $UI.GridR.SelectedItem) { return $null }; Join-Path $dir "tasks\$($UI.GridR.SelectedItem['id'])" }
function Show-TaskFile {
  $td = Selected-TaskDir; if (-not $td) { $UI.TxtView.Text = ''; $UI.ViewTitle.Text = ''; return }
  $script:SelTask = Split-Path $td -Leaf
  $f = Join-Path $td (View-File)
  $stateFile=Join-Path $td 'state.json'
  $selectedState=try { Read-JsonFile $stateFile } catch { $null }
  if ($selectedState.type -eq 'ae') {
    if ((View-File) -in 'events.jsonl','review.md','changes.patch') {
      $UI.ViewTitle.Text = "$($selectedState.id) / AE 渲染"
      $UI.ProcView.Visibility='Collapsed'; $UI.TxtView.Visibility='Visible'
      $UI.TxtView.Text = (@($selectedState.title, $selectedState.worker, "尝试次数 $($selectedState.attempt)", $selectedState.stage, $selectedState.error, $selectedState.lastError, $selectedState.output, '点击文件夹图标查看工程记录和已回传的视频。') | Where-Object { $_ }) -join [Environment]::NewLine
      return
    }
    if ((View-File) -eq 'codex-log.txt') {
      $f=Join-Path $td 'errors.log'
      if (!(Test-Path -LiteralPath $f)) {
        $latest=Get-ChildItem -LiteralPath $td -Filter '*.log.txt' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($latest) { $f=$latest.FullName }
      }
    }
  }
  $UI.ViewTitle.Text = "$(Split-Path $td -Leaf) / $(Split-Path $f -Leaf)"
  $isProc = (View-File) -eq 'events.jsonl'
  $UI.ProcView.Visibility = $(if ($isProc) { 'Visible' } else { 'Collapsed' }); $UI.TxtView.Visibility = $(if ($isProc) { 'Collapsed' } else { 'Visible' })
  if ($isProc) {
    $ev = Read-Events $f
    $st = try { Read-JsonFile (Join-Path $td 'state.json') } catch { $null }
    $runningNow = $st -and $st.state -eq 'running'
    $ver = "$td|$(if ($ev) { $ev.ver } else { '-' })|$runningNow"
    if ($ver -ne $script:ProcVer) { $jump = $script:ProcTask -ne $td; $script:ProcVer = $ver; $script:ProcTask = $td; Set-Timeline $UI.ProcView (Render-Timeline $ev (Split-Path $td -Leaf) $runningNow) $jump }
    return
  }
  if (Test-Path -LiteralPath $f) {
    $txt = [IO.File]::ReadAllText($f, $Utf8)
    if ($txt.Length -gt 200000) { $txt = $txt.Substring(0, 200000) + "`n…（内容太长已截断，点右上角打开文件夹查看）" }
    $UI.TxtView.Text = $txt
  }
  else { $UI.TxtView.Text = '（还没有生成）' }
}
function Open-Path([string]$p) { if ($p -and (Test-Path -LiteralPath $p)) { Start-Process $p } else { Toast '还没有这个文件。' 'warn' } }
$UI.CmbRun.Add_SelectionChanged({ if (-not $script:FillingRuns) { $script:RunSig = ''; $script:LaneSig = ''; Refresh-RunView; Show-TaskFile } })
$script:LastSel = ''
$UI.GridR.Add_SelectionChanged({ $k = if ($UI.GridR.SelectedItem) { "$($UI.GridR.SelectedItem['id'])" } else { '' }; if ($k -ne $script:LastSel) { $script:LastSel = $k; Show-TaskFile } })
foreach ($rb in $UI.ViewSeg.Children) { $rb.Add_Checked({ Show-TaskFile }) }
$UI.BtnTaskDir.Add_Click({ Open-Path (Selected-TaskDir) })
$runMenu = New-Object Windows.Controls.ContextMenu; $runMenu.Style = $window.FindResource('Cm')
Add-Mi $runMenu '打开批次文件夹' ([char]0xE8B7) { Open-Path (Current-RunDir) }
Add-Mi $runMenu '汇总表 summary.md' ([char]0xE8A5) { if (Current-RunDir) { Open-Path (Join-Path (Current-RunDir) 'summary.md') } }
Add-Mi $runMenu '总报告 FINAL_REPORT.md' ([char]0xE8A5) { if (Current-RunDir) { Open-Path (Join-Path (Current-RunDir) 'FINAL_REPORT.md') } }
Add-Mi $runMenu '清理各电脑上的临时文件' ([char]0xE74D) {
  if (-not $UI.CmbRun.SelectedItem) { return }
  $script:CleanRun = "$($UI.CmbRun.SelectedItem)"
  Confirm '清理临时文件？' "删除各台电脑上批次 $($script:CleanRun) 的临时文件。主控上的结果和 Git 分支不受影响。" '清理' { [void](Start-Fleet "clean -RunId $($script:CleanRun)" '清理临时文件' { param($o, $c) Toast $(if ($c -eq 0) { '已清理' } else { '清理时有电脑没连上，详情看控制台' }) $(if ($c -eq 0) { 'ok' } else { 'warn' }) }) } -Danger
} '#FF8A95'
$UI.BtnRunMore.Add_Click({ $runMenu.PlacementTarget = $this; $runMenu.Placement = 'Bottom'; $runMenu.IsOpen = $true })
$runTimer = New-Object Windows.Threading.DispatcherTimer; $runTimer.Interval = [TimeSpan]::FromSeconds(10)
$runTimer.Add_Tick({ Refresh-Queue; if ($script:Page -eq 'runs' -and $script:RunActive) { Refresh-RunView; if ((View-File) -in 'events.jsonl', 'codex-log.txt') { Show-TaskFile } } })
$UI.ProgTrack.Add_SizeChanged({ $script:RunSig = ''; if ($script:Page -eq 'runs') { $UI.ProgFill.BeginAnimation([Windows.FrameworkElement]::WidthProperty, $null); Refresh-RunView } })

# ================================================================== 实况：把 Codex 的事件流画成思维链
# 子机器的 codex 以 --json 运行，每一步（说明、命令、改文件、工具调用）写进 <job>.events.jsonl，
# 主控每 4 秒拉一次到 runs\<id>\tasks\<task>\events.jsonl。这里把它画成像 Agent 对话一样的时间线。
$script:EvCache = @{}; $script:Expanded = @{}
function Read-SharedUtf8([string]$p) {
  $fs = [IO.File]::Open($p, 'Open', 'Read', [IO.FileShare]'ReadWrite, Delete')
  try { (New-Object IO.StreamReader($fs, $Utf8)).ReadToEnd() } finally { $fs.Dispose() }
}
function Read-Events([string]$file) {
  if (-not $file -or -not (Test-Path -LiteralPath $file)) { return $null }
  $len = (Get-Item -LiteralPath $file).Length
  $c = $script:EvCache[$file]; if ($c -and $c.len -eq $len) { return $c }
  try { $txt = Read-SharedUtf8 $file } catch { return $c }
  $items = [ordered]@{}; $usage = $null; $failed = $null; $done = $false
  foreach ($line in $txt -split "`n") {
    $line = $line.Trim(); if (-not $line.StartsWith('{')) { continue }
    try { $ev = ConvertFrom-Json $line } catch { continue }
    switch ("$($ev.type)") {
      'item.started' { $items["$($ev.item.id)"] = @{ it = $ev.item; done = $false } }
      'item.updated' { $items["$($ev.item.id)"] = @{ it = $ev.item; done = $false } }
      'item.completed' { $items["$($ev.item.id)"] = @{ it = $ev.item; done = $true } }
      'turn.completed' { $usage = $ev.usage; $done = $true }
      'turn.failed' { $failed = "$($ev.error.message)"; $done = $true }
      'error' { $failed = "$($ev.message)" }
    }
  }
  $r = @{ len = $len; items = @($items.Values); usage = $usage; failed = $failed; done = $done; ver = "$len" }
  $script:EvCache[$file] = $r
  return $r
}
function Is-Noise($e) { $e.it.type -eq 'error' -and "$($e.it.message)" -match 'unrecognized configuration|marketplace|is ignored|deprecated' }
function Clean-Md([string]$s) { ($s -replace '\[([^\]]+)\]\([^)]+\)', '$1' -replace '\*\*', '').Trim() }
function Short-Cmd([string]$c) {
  $s = "$c"
  if ($s -match '-Command\s+"(.*)"\s*$') { $s = $Matches[1] }
  $s = $s -replace '\\"', '"'
  if ($s -match "^rtk \S+(?: --shell \S+)? '(.*)'$") { $s = $Matches[1] }
  $s = ($s -replace '\s+', ' ').Trim()
  if ($s.Length -gt 96) { $s = $s.Substring(0, 96) + '…' }
  return $s
}
function Item-Info($e) {
  $it = $e.it; $run = -not $e.done
  $fail = $false; $out = ''; $icon = '&#xE946;'; $text = "$($it.type)"
  switch ("$($it.type)") {
    'command_execution' {
      $icon = '&#xE756;'; $text = Short-Cmd $it.command
      $fail = $e.done -and ((($null -ne $it.exit_code) -and [int]$it.exit_code -ne 0) -or "$($it.status)" -eq 'failed')
      $out = "$($it.aggregated_output)"
    }
    'mcp_tool_call' {
      $icon = '&#xE943;'
      $text = if ($it.arguments -and $it.arguments.PSObject.Properties['title'] -and $it.arguments.title) { "$($it.arguments.title)" } else { "$($it.server).$($it.tool)" }
      $fail = [bool]$it.error -or "$($it.status)" -eq 'failed'
      if ($it.error) { $out = "$($it.error.message)$($it.error)" } elseif ($it.result -and $it.result.content) { $out = (@($it.result.content) | ForEach-Object { "$($_.text)" }) -join "`n" }
    }
    'file_change' {
      $icon = '&#xE70F;'
      $text = (@($it.changes) | ForEach-Object { $k = @{ add = '+'; delete = '−'; update = '~' }["$($_.kind)"]; "$k$(Split-Path "$($_.path)" -Leaf)" }) -join '  '
      $fail = "$($it.status)" -eq 'failed'
    }
    'web_search' { $icon = '&#xE721;'; $text = "$($it.query)" }
    'error' { $icon = '&#xE7BA;'; $text = "$($it.message)"; $fail = $true }
  }
  if ($out.Length -gt 900) { $out = $out.Substring(0, 900) + "`n…" }
  @{ icon = $icon; text = $text; fail = $fail; run = $run; out = $out.Trim(); type = "$($it.type)" }
}
function Group-Summary($infos, $raw) {
  $parts = @()
  $files = @($raw | Where-Object { $_.it.type -eq 'file_change' } | ForEach-Object { @($_.it.changes) | ForEach-Object { Split-Path "$($_.path)" -Leaf } } | Select-Object -Unique)
  $cmds = @($infos | Where-Object { $_.type -eq 'command_execution' }); $tools = @($infos | Where-Object { $_.type -eq 'mcp_tool_call' })
  $srch = @($infos | Where-Object { $_.type -eq 'web_search' }); $errs = @($infos | Where-Object { $_.type -eq 'error' })
  if ($files.Count) { $parts += $(if ($files.Count -le 2) { '编辑了 ' + ($files -join '、') } else { "编辑了 $($files.Count) 个文件" }) }
  if ($cmds.Count) { $parts += $(if ($cmds.Count -eq 1 -and $infos.Count -eq 1) { '运行了 ' + $cmds[0].text } else { "运行了 $($cmds.Count) 个命令" }) }
  if ($tools.Count) { $parts += $(if ($tools.Count -eq 1 -and $infos.Count -eq 1) { $tools[0].text } else { "调用了 $($tools.Count) 次工具" }) }
  if ($srch.Count) { $parts += "搜索了 $($srch.Count) 次" }
  if ($errs.Count) { $parts += "$($errs.Count) 条错误" }
  return ($parts -join '，')
}
# $ev = Read-Events 的结果；$key 用来记住哪些分组被展开
function Render-Timeline($ev, [string]$key, [bool]$live) {
  if (-not $ev) {
    $msg = if ($live) { '等待 Codex 开始…' } else { '没有过程记录。（子机器脚本是旧版时不回传过程：在集群页点一次「检查并同步」即可。）' }
    return (Parse-Frag "<TextBlock $NS Text=`"$(X $msg)`" Foreground=`"#4A5162`" TextWrapping=`"Wrap`" FontSize=`"12.5`" Margin=`"0,10,0,0`"/>")
  }
  $blocks = @(); $grp = @()
  foreach ($e in $ev.items) {
    if (Is-Noise $e) { continue }
    if ($e.it.type -in 'agent_message', 'reasoning', 'todo_list') { if ($grp) { $blocks += , @{ g = $grp }; $grp = @() }; $blocks += , @{ m = $e } }
    else { $grp += , $e }
  }
  if ($grp) { $blocks += , @{ g = $grp } }
  $x = ''; $gi = 0; $gkeys = @()
  foreach ($b in $blocks) {
    if ($b.m) {
      $it = $b.m.it
      switch ("$($it.type)") {
        'agent_message' {
          $txt = X (Clean-Md "$($it.text)")
          if ("$($it.phase)" -eq 'final_answer') {
            $x += "<Border BorderBrush=`"#3DDC97`" BorderThickness=`"2,0,0,0`" Padding=`"12,2,0,2`" Margin=`"0,12,0,6`"><StackPanel><TextBlock Text=`"RESULT`" FontFamily=`"Cascadia Mono, Consolas`" FontSize=`"10`" Foreground=`"#3DDC97`"/><TextBlock Text=`"$txt`" Foreground=`"#E7E9EE`" TextWrapping=`"Wrap`" FontSize=`"13`" LineHeight=`"21`" Margin=`"0,4,0,0`"/></StackPanel></Border>"
          }
          else { $x += "<TextBlock Text=`"$txt`" Foreground=`"#D6DAE3`" TextWrapping=`"Wrap`" FontSize=`"13`" LineHeight=`"21`" Margin=`"0,10,0,4`"/>" }
        }
        'reasoning' {
          $t = Clean-Md "$($it.text)"; if ($t.Length -gt 420) { $t = $t.Substring(0, 420) + '…' }
          if ($t) { $x += "<TextBlock Text=`"$(X $t)`" Foreground=`"#5F687B`" FontStyle=`"Italic`" TextWrapping=`"Wrap`" FontSize=`"12.5`" LineHeight=`"19`" Margin=`"0,8,0,2`"/>" }
        }
        'todo_list' {
          $x += '<StackPanel Margin="0,8,0,4">'
          foreach ($td in @($it.items)) { $ok = [bool]$td.completed; $x += "<StackPanel Orientation=`"Horizontal`" Margin=`"0,2,0,2`"><TextBlock Text=`"$(if ($ok) { '&#xE73A;' } else { '&#xE739;' })`" FontFamily=`"Segoe Fluent Icons, Segoe MDL2 Assets`" FontSize=`"11`" Foreground=`"$(if ($ok) { '#3DDC97' } else { '#5A6274' })`" VerticalAlignment=`"Center`" Margin=`"0,0,8,0`"/><TextBlock Text=`"$(X "$($td.text)")`" Foreground=`"$(if ($ok) { '#6F7890' } else { '#C9CEDA' })`" FontSize=`"12.5`" TextWrapping=`"Wrap`"/></StackPanel>" }
          $x += '</StackPanel>'
        }
      }
      continue
    }
    $infos = @($b.g | ForEach-Object { Item-Info $_ })
    $gk = "$key|$($b.g[0].it.id)"; $gkeys += $gk
    $open = [bool]$script:Expanded[$gk]
    $nFail = @($infos | Where-Object { $_.fail }).Count; $busy = @($infos | Where-Object { $_.run }).Count
    $sum = X (Group-Summary $infos $b.g)
    $dot = if ($busy) { '<Ellipse x:Name="P' + $gi + '" Width="6" Height="6" Fill="#7B8CFF" VerticalAlignment="Center" Margin="0,0,8,0"/>' } else { '' }
    $failTxt = if ($nFail) { "<TextBlock Text=`"，$nFail 个失败`" Foreground=`"#FF7A86`" FontSize=`"12.5`"/>" } else { '' }
    $x += "<StackPanel Margin=`"0,5,0,3`"><Border x:Name=`"G$gi`" Background=`"#00000000`" Cursor=`"Hand`" Padding=`"0,3`"><StackPanel Orientation=`"Horizontal`">$dot<TextBlock Text=`"$sum`" Foreground=`"#7A8296`" FontSize=`"12.5`" TextTrimming=`"CharacterEllipsis`" MaxWidth=`"560`"/>$failTxt<TextBlock x:Name=`"V$gi`" Text=`"&#xE76C;`" FontFamily=`"Segoe Fluent Icons, Segoe MDL2 Assets`" FontSize=`"9`" Foreground=`"#4A5162`" Margin=`"8,1,0,0`" VerticalAlignment=`"Center`" RenderTransformOrigin=`"0.5,0.5`"><TextBlock.RenderTransform><RotateTransform Angle=`"$(if ($open) { 90 } else { 0 })`"/></TextBlock.RenderTransform></TextBlock></StackPanel></Border>"
    $x += "<StackPanel x:Name=`"C$gi`" Margin=`"4,4,0,4`" Visibility=`"$(if ($open) { 'Visible' } else { 'Collapsed' })`">"
    foreach ($in in $infos) {
      $fg = if ($in.fail) { '#FF7A86' } elseif ($in.run) { '#9DB0FF' } else { '#8B93A7' }
      $x += "<StackPanel Margin=`"0,3,0,3`"><StackPanel Orientation=`"Horizontal`"><TextBlock Text=`"$($in.icon)`" FontFamily=`"Segoe Fluent Icons, Segoe MDL2 Assets`" FontSize=`"11`" Foreground=`"$fg`" Width=`"20`" VerticalAlignment=`"Top`" Margin=`"0,2,0,0`"/><TextBlock Text=`"$(X $in.text)`" FontFamily=`"Cascadia Mono, Consolas`" FontSize=`"11.5`" Foreground=`"$fg`" TextWrapping=`"Wrap`" MaxWidth=`"640`"/></StackPanel>"
      if ($in.out) { $x += "<Border Background=`"#0A0C10`" BorderBrush=`"#181C24`" BorderThickness=`"1`" CornerRadius=`"6`" Padding=`"10,6`" Margin=`"20,5,0,2`"><TextBlock Text=`"$(X $in.out)`" FontFamily=`"Cascadia Mono, Consolas`" FontSize=`"11`" Foreground=`"#5F687B`" TextWrapping=`"Wrap`"/></Border>" }
      $x += '</StackPanel>'
    }
    $x += '</StackPanel></StackPanel>'
    $gi++
  }
  if ($ev.failed) { $x += "<Border Background=`"#2A1418`" CornerRadius=`"8`" Padding=`"12,8`" Margin=`"0,10,0,0`"><TextBlock Text=`"$(X $ev.failed)`" Foreground=`"#FF8A95`" TextWrapping=`"Wrap`" FontSize=`"12`"/></Border>" }
  if (-not $ev.done -and $live) { $x += '<StackPanel Orientation="Horizontal" Margin="0,12,0,0"><Ellipse x:Name="Live" Width="7" Height="7" Fill="#7B8CFF" VerticalAlignment="Center"/><TextBlock Text="正在进行…" Foreground="#6F7890" FontSize="12" Margin="9,0,0,0"/></StackPanel>' }
  if ($ev.usage) { $x += "<TextBlock Text=`"tokens  in $($ev.usage.input_tokens)  ·  out $($ev.usage.output_tokens)`" FontFamily=`"Cascadia Mono, Consolas`" FontSize=`"10.5`" Foreground=`"#3A4152`" Margin=`"0,12,0,0`"/>" }
  if (-not $x) { $x = '<TextBlock Text="Codex 已启动，正在读项目…" Foreground="#4A5162" FontSize="12.5" Margin="0,10,0,0"/>' }
  $root = Parse-Frag "<StackPanel $NS>$x</StackPanel>"
  for ($i = 0; $i -lt $gi; $i++) {
    $h = $root.FindName("G$i"); $h.Tag = @{ key = $gkeys[$i]; body = $root.FindName("C$i"); chev = $root.FindName("V$i") }
    $h.Add_MouseLeftButtonUp({
        $s = $this.Tag; $open = $s.body.Visibility -ne 'Visible'
        $script:Expanded[$s.key] = $open
        $s.body.Visibility = $(if ($open) { 'Visible' } else { 'Collapsed' })
        if ($open) { Slide-In $s.body 0 4 }
        $s.chev.RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, (Ani $(if ($open) { 90 } else { 0 }) 180))
      })
    $p = $root.FindName("P$i"); if ($p) { Blink $p }
  }
  $lv = $root.FindName('Live'); if ($lv) { Blink $lv }
  return $root
}
function Blink($el) {
  if (-not $Motion) { return }
  $a = Ani 0.25 800 1; $a.AutoReverse = $true; $a.EasingFunction = $null; $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
  $el.BeginAnimation([Windows.UIElement]::OpacityProperty, $a)
}
# 把时间线放进滚动区：原来在底部就继续跟到底部
function Set-Timeline($sv, $content, [bool]$jump) {
  $atEnd = $sv.ScrollableHeight -le 0 -or $sv.VerticalOffset -ge $sv.ScrollableHeight - 24
  $sv.Content = $content
  if ($jump -or $atEnd) { $sv.UpdateLayout(); $sv.ScrollToEnd() }
}

# ---- 实况看板：每台电脑（每个空位）一列
$script:LiveSig = ''; $script:LiveCols = @{}
function Update-LiveBoard($dir, $states, $lanes, [bool]$active) {
  $keys = @(); foreach ($ln in $lanes) { for ($k = 1; $k -le [Math]::Max(1, [int]$ln.slots); $k++) { $keys += , @{ key = "$($ln.name)#$k"; w = "$($ln.name)"; slot = $k; slots = [Math]::Max(1, [int]$ln.slots) } } }
  $UI.LiveEmpty.Visibility = $(if ($keys) { 'Collapsed' } else { 'Visible' })
  $avail = [Math]::Max(600, $UI.LiveScroll.ActualWidth)
  $n = [Math]::Max(1, $keys.Count); $colW = [Math]::Max(320, [Math]::Floor(($avail - 14 * ($n - 1)) / $n))
  $sig = (($keys | ForEach-Object { $_.key }) -join ',') + "|$colW|$dir"
  if ($sig -ne $script:LiveSig) {
    $script:LiveSig = $sig; $script:LiveCols = @{}
    $UI.LiveBoard.Children.Clear(); $UI.LiveBoard.ColumnDefinitions.Clear()
    $UI.LiveBoard.Width = $n * $colW + 14 * ($n - 1)
    $i = 0
    foreach ($k in $keys) {
      if ($i -gt 0) { $g = New-Object Windows.Controls.ColumnDefinition; $g.Width = 14; $UI.LiveBoard.ColumnDefinitions.Add($g) }
      $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $colW; $UI.LiveBoard.ColumnDefinitions.Add($cd)
      $card = Parse-Frag @"
<Border $NS CornerRadius="12" Background="#0E1116" BorderBrush="#1C2029" BorderThickness="1">
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid Margin="16,14,14,0">
      <StackPanel Orientation="Horizontal">
        <Grid Width="9" Height="9" VerticalAlignment="Center"><Ellipse x:Name="Ring" Opacity="0"><Ellipse.RenderTransform><ScaleTransform x:Name="RingS" CenterX="4.5" CenterY="4.5"/></Ellipse.RenderTransform></Ellipse><Ellipse x:Name="Dot" Fill="#5A6274"/></Grid>
        <TextBlock Text="$(X (Name-Of $k.w))" FontSize="15" FontWeight="SemiBold" Foreground="#F2F4F8" Margin="10,0,0,0"/>
        <TextBlock Text="$(if ($k.slots -gt 1) { "SLOT $($k.slot)" } else { '' })" FontFamily="Cascadia Mono, Consolas" FontSize="10" Foreground="#4A5162" Margin="8,4,0,0"/>
      </StackPanel>
      <TextBlock x:Name="Clock" HorizontalAlignment="Right" FontFamily="Cascadia Mono, Consolas" FontSize="11.5" Foreground="#5A6274" VerticalAlignment="Center"/>
    </Grid>
    <TextBlock x:Name="Sub" Grid.Row="1" Margin="35,4,14,12" FontSize="12" Foreground="#8B93A7" TextTrimming="CharacterEllipsis"/>
    <Border Grid.Row="2" BorderBrush="#181C24" BorderThickness="0,1,0,1">
      <ScrollViewer x:Name="Sv" VerticalScrollBarVisibility="Auto" Padding="18,4,12,12"/>
    </Border>
    <TextBlock x:Name="Foot" Grid.Row="3" Margin="16,9,14,10" FontFamily="Cascadia Mono, Consolas" FontSize="10.5" Foreground="#4A5162"/>
  </Grid>
</Border>
"@
      [Windows.Controls.Grid]::SetColumn($card, $UI.LiveBoard.ColumnDefinitions.Count - 1)
      [void]$UI.LiveBoard.Children.Add($card); Slide-In $card ($i * 60)
      $script:LiveCols[$k.key] = @{ card = $card; dot = $card.FindName('Dot'); ring = $card.FindName('Ring'); rs = $card.FindName('RingS'); sub = $card.FindName('Sub'); clock = $card.FindName('Clock'); sv = $card.FindName('Sv'); foot = $card.FindName('Foot'); task = ''; ver = ''; pulse = $false }
      $i++
    }
  }
  $now = Get-Date
  foreach ($k in $keys) {
    $col = $script:LiveCols[$k.key]; if (-not $col) { continue }
    $mine = @($states | Where-Object { "$($_.worker)" -eq $k.w -and ($k.slots -eq 1 -or [int]$_.slot -eq $k.slot) })
    $cur = @($mine | Where-Object { $_.state -eq 'running' } | Sort-Object { "$($_.started)" } -Descending)[0]
    $running = [bool]$cur
    if (-not $cur) { $cur = @($mine | Sort-Object { "$($_.started)" } -Descending)[0] }
    # 头部
    if ($running) {
      $col.dot.Fill = Brush '#7B8CFF'; if (-not $col.pulse) { Start-Pulse $col.ring $col.rs '#7B8CFF' 2.6; $col.pulse = $true }
      $col.sub.Text = "执行中 · $($cur.id)" + $(if ($cur.title) { "  $($cur.title)" } else { '' })
      $t0 = Parse-Time $cur.started; $col.clock.Text = $(if ($t0) { Fmt-Span ($now - $t0) } else { '' })
    }
    else {
      if ($col.pulse) { Stop-Pulse $col.ring $col.rs; $col.pulse = $false }
      $col.dot.Fill = Brush $(if ($active) { '#3A4152' } else { '#3DDC97' })
      $col.sub.Text = $(if ($cur) { "$(if ($active) { '空闲' } else { '已结束' }) · 上一个 $($cur.id)" } else { $(if ($active) { '等待分配任务…' } else { '这一批没有分到任务' }) })
      $col.clock.Text = ''
    }
    $doneN = @($mine | Where-Object { $_.state -in 'done', 'review-wait', 'reviewing' }).Count; $failN = @($mine | Where-Object { $_.state -in 'failed', 'timeout' }).Count
    $col.foot.Text = "完成 $doneN" + $(if ($failN) { "  ·  失败 $failN" } else { '' }) + "  ·  " + (($mine | ForEach-Object { $_.id }) -join ' › ')
    # 正文：时间线
    if ($cur) {
      if ($cur.type -eq 'ae') {
        $el = New-Object Windows.Controls.TextBlock
        $el.TextWrapping='Wrap'; $el.Foreground=Brush '#C9CEDA'; $el.Margin='16'
        $el.Text = @($cur.title, "第 $($cur.attempt) 次执行", $cur.stage, $cur.error, $cur.lastError, $cur.output) -join [Environment]::NewLine
        $col.sv.Content=$el; $col.ver='ae'; continue
      }
      $ev = Read-Events (Join-Path $dir "tasks\$($cur.id)\events.jsonl")
      $ver = "$($cur.id)|$($cur.state)|$(if ($ev) { $ev.ver } else { '-' })"
      if ($ver -ne $col.ver) {
        $jump = $col.task -ne "$($cur.id)"
        $col.ver = $ver; $col.task = "$($cur.id)"
        Set-Timeline $col.sv (Render-Timeline $ev "$($cur.id)" $running) $jump
      }
    }
    elseif ($col.ver -ne 'none') { $col.ver = 'none'; $col.task = ''; $col.sv.Content = $null }
  }
}
function Set-RunView([string]$v) {
  $script:RunView = $v
  $live = $v -eq 'live'
  $UI.LiveBox.Visibility = $(if ($live) { 'Visible' } else { 'Collapsed' })
  $UI.LanesBox.Visibility = $(if ($live) { 'Collapsed' } else { 'Visible' })
  $UI.TableBox.Visibility = $(if ($live) { 'Collapsed' } else { 'Visible' })
  Slide-In $(if ($live) { $UI.LiveBox } else { $UI.TableBox }) 0 8
  $script:LiveSig = ''; $script:RunSig = ''; $script:LaneSig = ''
  Refresh-RunView
}
$script:RunView = 'live'
foreach ($rb in $UI.RunSeg.Children) { $rb.Add_Click({ Set-RunView "$($this.Tag)" }) }
$UI.LiveScroll.Add_SizeChanged({ if ($script:Page -eq 'runs' -and $script:RunView -eq 'live') { Refresh-RunView } })

# ================================================================== 设置（子级：项目 / 审查 / 安装 / 高级）
function Select-SetTab([string]$tab) {
  foreach ($rb in $UI.SetSeg.Children) {
    $on = "$($rb.Tag)" -eq $tab; if ($on) { $rb.IsChecked = $true }
    $p = $UI["$($rb.Tag)"]; $p.Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' })
    if ($on) { Slide-In $p 0 8 }
  }
}
foreach ($rb in $UI.SetSeg.Children) { $rb.Add_Click({ Select-SetTab "$($this.Tag)" }) }
function Default-Review { $f = Join-Path $Kit 'templates\review-default.md'; if (Test-Path -LiteralPath $f) { ([IO.File]::ReadAllText($f, $Utf8) -replace "`r", '').Trim() } else { '' } }
$loginLink=Join-Path ([Environment]::GetFolderPath('Startup')) 'Codex Fleet 队列恢复.lnk'
function Toggle-Login {
  if ($Monitor -or $ConfigFile -or $Snapshot -or $Cfg.master.user -ne $env:USERNAME) { return }
  try {
    if ([IO.File]::Exists($loginLink)) {
      [IO.File]::Delete($loginLink)
    } else {
      $runner=Join-Path $Cfg.masterRoot 'fleet-login.ps1'
      $panel=To-Unc (Join-Path $Kit 'fleet-gui.ps1')
      [void][IO.Directory]::CreateDirectory($Cfg.masterRoot)
      Copy-Item -LiteralPath (Join-Path $Kit 'fleet-login.ps1') -Destination $runner -Force -ErrorAction Stop
      $shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($loginLink)
      $shortcut.TargetPath="$PSHOME\powershell.exe"
      $shortcut.Arguments='-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$runner+'" -Panel "'+$panel+'"'
      $shortcut.Save()
    }
    $UI.BtnLogin.Content=if ([IO.File]::Exists($loginLink)) { '关闭登录恢复' } else { '启用登录恢复' }
    Toast '登录恢复设置已更新' 'ok'
  } catch { Toast "登录恢复设置失败 $($_.Exception.Message)" 'err' 8 }
}
$UI.BtnLogin.Add_Click({
  if ([IO.File]::Exists($loginLink)) { Toggle-Login }
  else { Confirm '启用登录恢复' '将向当前主控账号的启动文件夹添加快捷方式。下次登录时自动打开面板并继续未完成的批次，可能产生模型用量。' '启用' { Toggle-Login } }
})
function Load-Settings {
  $UI.TxtFFmpeg.Text="$($Cfg.ffmpegPath)"
  $UI.BtnLogin.Content=if ([IO.File]::Exists($loginLink)) { '关闭登录恢复' } else { '启用登录恢复' }
  $UI.BtnLogin.IsEnabled=!$ConfigFile -and !$Snapshot -and !$Monitor -and $Cfg.master.user -eq $env:USERNAME
  $UI.TxtRepo.Text = "$($Cfg.projectRepo)"
  $UI.TxtSlots.Text = "$(Slots-Of)"
  $UI.TxtRevSlots.Text = "$(if ($Cfg.PSObject.Properties['reviewSlots'] -and [int]$Cfg.reviewSlots -gt 0) { [int]$Cfg.reviewSlots } else { 2 })"
  $rd = if ($Cfg.PSObject.Properties['reviewDefault']) { "$($Cfg.reviewDefault)".Trim() } else { '' }
  $UI.TxtRevDefault.Text = $(if ($rd) { $rd } else { Default-Review })
  $UI.TxtCodexArgs.Text = (@($Cfg.codexExecArgs) -join ' '); $UI.TxtClaudeArgs.Text = (@($Cfg.claudeArgs) -join ' ')
  $UI.TxtTaskTO.Text = "$($Cfg.taskTimeoutMinutes)"; $UI.TxtRevTO.Text = "$($Cfg.reviewTimeoutMinutes)"
  $UI.CmbRev.Items.Clear(); [void]$UI.CmbRev.Items.Add('不审查'); [void]$UI.CmbRev.Items.Add('本机（主控电脑）')
  foreach ($w in Workers) { [void]$UI.CmbRev.Items.Add("$(Display-Name $w)  ·  $($w.host)") }
  $idx = 0
  if (Review-On) { if ($Cfg.reviewer.host -eq 'local') { $idx = 1 } else { $i = 2; foreach ($w in Workers) { if (Is-Reviewer $w) { $idx = $i; break }; $i++ } } }
  $UI.CmbRev.SelectedIndex = $idx
  $hasKey = Test-Path -LiteralPath (Join-Path $Kit 'master.pub')
  $UI.LblInit.Text = $(if ($hasKey) { '已完成。重复点也没关系。' } else { '还没做：第一次使用请先点右边按钮。' })
  $UI.LblInit.Foreground = Brush $(if ($hasKey) { '#3DDC97' } else { '#F2B34B' })
  $UI.BtnInit.Style = $window.FindResource($(if ($hasKey) { 'Btn' } else { 'Primary' }))
  $n = @(Read-Registry).Count
  $UI.LblMe.Text = "本机 $env:COMPUTERNAME · $env:USERNAME · $((Get-MyIPs) -join ', ')`n已有 $n 台电脑在 NAS 登记了 IP（IP 变化会自动跟上）"
}
function Int-In([string]$s, [int]$min, [int]$max, [int]$def) { $v = 0; if ([int]::TryParse($s.Trim(), [ref]$v)) { [Math]::Min($max, [Math]::Max($min, $v)) } else { $def } }
function Save-Settings {
  $ffmpeg=$UI.TxtFFmpeg.Text.Trim().Trim('"')
  if ($ffmpeg -and (!(Test-Path -LiteralPath $ffmpeg -PathType Leaf) -or $ffmpeg -notmatch 'ffmpeg[^\\/]*\.exe$')) { throw '请填写可用的 ffmpeg.exe 路径或留空' }
  Set-Prop $Cfg 'ffmpegPath' $ffmpeg
  $Cfg.projectRepo = To-Unc $UI.TxtRepo.Text.Trim(); $UI.TxtRepo.Text = $Cfg.projectRepo
  Set-Prop $Cfg 'slotsPerWorker' (Int-In $UI.TxtSlots.Text 1 4 1)
  Set-Prop $Cfg 'reviewSlots' (Int-In $UI.TxtRevSlots.Text 1 4 2)
  $Cfg.codexExecArgs = @($UI.TxtCodexArgs.Text.Trim() -split '\s+' | Where-Object { $_ })
  $Cfg.claudeArgs = @($UI.TxtClaudeArgs.Text.Trim() -split '\s+' | Where-Object { $_ })
  $rd = ($UI.TxtRevDefault.Text -replace "`r", '').Trim()
  Set-Prop $Cfg 'reviewDefault' $(if ($rd -eq (Default-Review)) { '' } else { $rd })
  $Cfg.taskTimeoutMinutes = Int-In $UI.TxtTaskTO.Text 5 1440 60; $Cfg.reviewTimeoutMinutes = Int-In $UI.TxtRevTO.Text 5 600 20
  $i = $UI.CmbRev.SelectedIndex
  if ($i -le 0) { if ($Cfg.reviewer) { Set-Prop $Cfg.reviewer 'enabled' $false } }
  elseif ($i -eq 1) { $Cfg.reviewer = [pscustomobject]@{ name = 'review'; host = 'local'; user = ''; port = 22; enabled = $true } }
  else { $w = (Workers)[$i - 2]; $Cfg.reviewer = [pscustomobject]@{ name = 'review'; host = $w.host; user = $w.user; port = $w.port; note = "$(Display-Name $w)（$($w.name)）"; enabled = $true; computer = $w.computer } }
  Save-Cfg
  Load-Settings
}
$UI.BtnBrowse.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog; $d.Description = '选择 NAS 上的项目文件夹（必须是 Git 仓库）'
    if ($d.ShowDialog() -eq 'OK') {
      $p = To-Unc $d.SelectedPath; $UI.TxtRepo.Text = $p
      if (-not (Test-Path -LiteralPath (Join-Path $p '.git'))) { Toast '这个文件夹还不是 Git 仓库（里面没有 .git）。请先初始化 Git 并提交一次，或者选别的文件夹。' 'warn' 7 }
    }
  })
$UI.BtnSaveSet.Add_Click({ try { Save-Settings; Toast '设置已保存。改了审查机或参数的话，回集群点「检查并同步」。' 'ok' } catch { Toast $_.Exception.Message 'err' } })
$UI.BtnInit.Add_Click({ Save-Settings; [void](Start-Fleet 'init' '生成钥匙' { param($out, $code) Load-Settings; Toast $(if ($code -eq 0) { '钥匙已生成，下一步到每台子机器运行一键安装。' } else { '生成失败，打开控制台看原因。' }) $(if ($code -eq 0) { 'ok' } else { 'err' }) 6 }) })
$UI.BtnOpenWorker.Add_Click({
    $wk = Get-ChildItem -LiteralPath (Split-Path $Kit -Parent) -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'worker-setup.ps1') } | Select-Object -First 1
    if ($wk) { Start-Process explorer.exe $wk.FullName } else { Toast '没找到「2-子机器」文件夹。' 'warn' }
  })
$UI.BtnTunnel.Add_Click({
    $bat = Get-ChildItem -LiteralPath $Kit -Filter '*.bat' | Where-Object { $_.Name -like '启用反向连接*' } | Select-Object -First 1
    if ($bat) { Start-Process $bat.FullName; Toast '已打开反向连接设置窗口，按提示完成即可。' 'info' } else { Toast '没找到「启用反向连接」脚本。' 'warn' }
  })

# ================================================================== 窗口框架 / 控制台 / 定时器
$UI.WinMin.Add_Click({ $window.WindowState = 'Minimized' })
$UI.WinMax.Add_Click({ $window.WindowState = $(if ($window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) })
$UI.WinClose.Add_Click({ $window.Close() })
$window.Add_StateChanged({
    $max = $window.WindowState -eq 'Maximized'
    $UI.Root.Margin = $(if ($max) { New-Object Windows.Thickness 7 } else { New-Object Windows.Thickness 0 })
    $UI.WinMax.Content = $(if ($max) { [string][char]0xE923 } else { [string][char]0xE922 })
  })
$UI.BtnConsole.Add_Click({ Toggle-Console (-not $script:ConsoleOpen) })
$UI.BtnLogClose.Add_Click({ Toggle-Console $false })
$UI.BtnLogCopy.Add_Click({ if ($UI.TxtLog.Text) { [Windows.Clipboard]::SetText($UI.TxtLog.Text); Toast '控制台内容已复制' 'ok' } })
$UI.BtnLogClear.Add_Click({ $UI.TxtLog.Clear() })
$window.Add_KeyDown({ if ($_.Key -eq 'Escape' -and $UI.Dlg.Visibility -eq 'Visible') { Close-Dialog } elseif ($_.Key -eq 'Escape' -and $script:ConsoleOpen) { Toggle-Console $false } })
$UI.DlgDim.Add_MouseLeftButtonDown({ Close-Dialog })

# 事件里的意外错误：提示出来，不让面板直接退出
$window.Dispatcher.Add_UnhandledException({
    $_.Handled = $true
    $m = $_.Exception.Message; if ($_.Exception.InnerException) { $m = $_.Exception.InnerException.Message }
    try { Log "`r`n[面板错误] $m`r`n"; Toast "出错了：$m" 'err' 8 } catch {}
  })

$regTimer = New-Object Windows.Threading.DispatcherTimer; $regTimer.Interval = [TimeSpan]::FromSeconds(60)
$regTimer.Add_Tick({
    if ((Is-Busy) -or $UI.Dlg.Visibility -eq 'Visible' -or $cardMenu.IsOpen) { return }
    Run-Probe   # 后台测网络 + 跟随 IP，结束后刷新卡片
  })

try { Load-Cfg } catch { [Windows.MessageBox]::Show("读取配置失败：$($_.Exception.Message)", 'Codex Fleet') | Out-Null; return }
if (!$ConfigFile -and (($Cfg.master.user -and $env:USERNAME -ne $Cfg.master.user) -or ($Cfg.master.computer -and $env:COMPUTERNAME -ne $Cfg.master.computer))) { $Monitor=$true }
if ($Monitor) {
  foreach ($el in @($UI.NavAe,$UI.NavApps,$UI.NavSoftware,$UI.NavPcs,$UI.NavTasks,$UI.NavRuns,$UI.NavSet,$UI.BtnGoAe,$UI.BtnGoApps,$UI.BtnGoTasks,$UI.BtnInspect,$UI.QueueActions,$UI.BtnDaily)) { $el.Visibility='Collapsed' }
  $UI.SideOnline.Text='共享进度 · 只读'
  $UI.SideMaster.Text=$Cfg.master.host
} else {
  Load-Status
  Load-AppDraft
  if (Test-Path -LiteralPath $TasksPath) { try { Load-Tasks $TasksPath } catch { Refresh-TaskWorkers } } else { Refresh-TaskWorkers }
  $draft = Join-Path $Cfg.masterRoot 'ae-draft.json'
  if (Test-Path -LiteralPath $draft) {
    try {
      $saved=@(Read-JsonFile $draft)
      if ($saved.Count) {
        $UI.BackupMp4.IsChecked=@($saved|Where-Object mp4Fallback).Count -gt 0
        $UI.AeProject.Text="$($saved[0].projectName)"
        if ($saved[0].maxAttempts) { $UI.AeMax.Text="$($saved[0].maxAttempts)" }
      }
      foreach ($item in $saved) {
        [void]$AeTable.Rows.Add($item.project,$item.comp,$item.ext,"$($item.template)","$($item.size)","$($item.frames)","$($item.seconds)",($item.fonts -join ';'),($item.plugins -join ';'),($item.media -join ';'),"$($item.aeVersion)",$(if ($item.allowBlack) { '是' } else { '' }))
      }
    }
    catch { Log "AE 草稿读取失败 $($_.Exception.Message)" }
  }
}
$window.Add_ContentRendered({
    if (!$Monitor) { Update-Side }
    Show-Page 'queue'
    $runTimer.Start()
    if (!$Monitor -and !$Snapshot) {
      Sync-AndTell; $regTimer.Start(); $libTimer.Start()
      [void](Start-Fleet 'recover' '恢复未完成工程' {
        param($out,$code)
        if ($code) { Toast '自动恢复异常，请查看控制台' 'err' }
        Refresh-Queue
        if (Test-Path -LiteralPath (Join-Path $Kit 'master.pub')) { Run-Probe }
      })
    }
    if ($Snapshot) { $script:SnapTimer.Start() }
  })
$window.Add_Closing({
   if (!$Monitor -and !$Snapshot) {
     if ($script:Page -eq 'apps') { try { [void](Save-AppDraft) } catch { Log $_.Exception.Message } }
     if ($script:Page -eq 'ae') { [void](Save-AeDraft) }
     if ($script:Page -eq 'tasks') { [void](Save-Tasks -Quiet) }
   }
   if ($script:TrayAlert) { $script:TrayAlert.Dispose() }
   $procTimer.Stop(); $runTimer.Stop(); $regTimer.Stop(); $libTimer.Stop()
  })

# ---- 截图模式（测试用）：依次切页面，渲染成 PNG
if ($Snapshot) {
  $window.ShowActivated=$false; $window.ShowInTaskbar=$false
  $window.WindowStartupLocation='Manual'; $window.Left=-20000; $window.Top=0
  New-Item -ItemType Directory -Force -Path $Snapshot | Out-Null
  $script:SnapSteps = @(
    { Show-Page 'pcs' }, { Save-Snap 'pcs' }, { Show-Page 'tasks' }, { Save-Snap 'tasks' }, { Show-Page 'runs' }, { Save-Snap 'runs' },
    { Show-Page 'settings' }, { Save-Snap 'settings' }, { Select-SetTab 'SetInst' }, { Save-Snap 'settings-install' },
    { Show-Page 'pcs'; Edit-Worker '' }, { Save-Snap 'dialog' }, { Close-Dialog; Toggle-Console $true; Log 'demo output'; Toast '全部就绪：脚本已同步，Codex 可用。' 'ok' }, { Save-Snap 'console' }, { $window.Close() })
  # 深度测试：-Snapshot 路径以 \deep 结尾时，真的点按钮、走一遍同步和下发确认
  if ($Snapshot -like '*\deep') {
    $script:TasksFile = Join-Path $Snapshot 'tasks.json'
    function Click($b) { $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    $script:SnapSteps = @(
      { Show-Page 'pcs'; Click $UI.BtnSync }, { }, { }, { }, { }, { }, { }, { }, { }, { }, { Save-Snap 'after-sync' },
      { $sw = $UI.CardsPanel.Children[0].FindName('Sw'); $sw.IsChecked = $false; Click $sw }, { }, { Save-Snap 'after-toggle'; $sw = $UI.CardsPanel.Children[0].FindName('Sw'); $sw.IsChecked = $true; Click $sw },
      { $m = $UI.CardsPanel.Children[1].FindName('More'); Click $m }, { Save-Snap 'card-menu'; $cardMenu.IsOpen = $false },
      { Show-Page 'tasks'; [void]$TaskTable.Rows.Add('t-a', '测试', $AutoText, '改 README', ''); [void]$TaskTable.Rows.Add('t-b', '测试2', 'w1', '改 docs', '看文案'); Update-TaskCount },
      { Save-Snap 'tasks-filled'; Click $UI.BtnTRun }, { Save-Snap 'confirm-run'; Close-Dialog; Click $UI.BtnTMore }, { Save-Snap 'task-menu'; $taskMenu.IsOpen = $false },
      { Show-Page 'runs'; Click $UI.BtnRunMore }, { Save-Snap 'run-menu'; $runMenu.IsOpen = $false; $UI.ViewSeg.Children[2].IsChecked = $true }, { Save-Snap 'runs-patch' },
      { Show-Page 'settings'; Select-SetTab 'SetRev' }, { Save-Snap 'settings-review'; Select-SetTab 'SetAdv' }, { Save-Snap 'settings-adv' },
      { [IO.File]::WriteAllText((Join-Path $Snapshot 'log.txt'), $UI.TxtLog.Text, $Utf8); $window.Close() })
  }
  if ($Snapshot -like '*\live') {
    $script:SnapSteps = @(
      { $script:FollowLatest = $true; Show-Page 'runs' }, { }, { }, { }, { Save-Snap 'live-1' }, { }, { }, { }, { }, { Save-Snap 'live-2' },
      { foreach ($c in $script:LiveCols.Values) { $h = $c.sv.Content.FindName('G0'); if ($h) { $s = $h.Tag; $script:Expanded[$s.key] = $true; $s.body.Visibility = 'Visible' } } },
      { Save-Snap 'live-expanded' }, { }, { }, { }, { }, { }, { }, { }, { }, { }, { }, { }, { Save-Snap 'live-done' },
      { Set-RunView 'table' }, { Save-Snap 'table-proc' },
      { [IO.File]::WriteAllText((Join-Path $Snapshot 'log.txt'), $UI.TxtLog.Text, $Utf8); $window.Close() })
  }
  if ($Snapshot -like '*\board') {
    $script:SnapSteps=@({ Show-Page 'queue' },{ $UI.GridQueue.SelectedIndex=0 },{ Save-Snap 'queue' },{ $UI.ProjectFilter.SelectedIndex=1 },{ Save-Snap 'project' },{ Show-Page 'apps' },{ Save-Snap 'apps' },{ $UI.AppMode.SelectedIndex=1 },{ Save-Snap 'clips' },{ Show-Page 'software' },{ Save-Snap 'software' },{ $UI.LibView.SelectedIndex=1 },{ Save-Snap 'library' },{ $UI.GridLib.SelectedIndex=0; Use-Software },{ Save-Snap 'adapt' },{ Show-Page 'tasks' },{ Save-Snap 'tasks' },{ Show-Page 'settings' },{ Save-Snap 'options' },{ Show-Page 'ae' },{ Save-Snap 'ae' },{ Show-Page 'queue'; $UI.GridQueue.SelectedIndex=0; Inspect-QueueItem },{ Save-Snap 'inspect' },{ [IO.File]::WriteAllText((Join-Path $Snapshot 'log.txt'), $UI.TxtLog.Text, $Utf8); $window.Close() })
  }
  if ($Monitor) { $script:SnapSteps=@({ Show-Page 'queue' },{ Save-Snap 'monitor' },{ $window.Close() }) }
  $script:SnapI = 0
  function Save-Snap([string]$name) {
    $el = $UI.Root
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$el.ActualWidth), ([int]$el.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($window)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create((Join-Path $Snapshot "$name.png")); try { $enc.Save($fs) } finally { $fs.Dispose() }
  }
  $script:SnapTimer = New-Object Windows.Threading.DispatcherTimer; $script:SnapTimer.Interval = [TimeSpan]::FromMilliseconds(900)
  $script:SnapTimer.Add_Tick({ if ($script:SnapI -lt $script:SnapSteps.Count) { & $script:SnapSteps[$script:SnapI]; $script:SnapI++ } else { $this.Stop() } })
}

[void]$window.ShowDialog()
