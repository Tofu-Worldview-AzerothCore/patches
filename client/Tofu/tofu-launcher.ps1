# The Tofu Worldview launcher window for Windows (Windows PowerShell 5.1, WPF). tofu-patcher.ps1 -Launch opens it with no console.
# It shows the update's progress, the server's status, and the patch notes, and starts WoW when the player clicks Play. All updating is done by tofu-patcher.ps1 -Report, which this script runs and whose @ lines it reads.
# Status and notes come from the "news" release of the patches repo: status.txt and notes.txt, written by tools/launcher_news.py on the host and signed with the same key as manifest.txt. Their text is only ever shown, never run.
# -Preview shows the window with a pretend update: it changes no file and never starts WoW. F5 then steps through the states.
param(
  [switch]$Restarted,
  [switch]$Preview
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

$Tofu = $PSScriptRoot
$WowDir = Split-Path -Parent $Tofu
$Temp = Join-Path $Tofu 'downloads'
$Patcher = Join-Path $Tofu 'tofu-patcher.ps1'
$WowExe = Join-Path $WowDir 'Wow.exe'
$Flag = Join-Path $Temp 'window-open.txt'
$PowerShell = Join-Path $PSHOME 'powershell.exe'

function Set-OpenFlag { if (-not $Preview) { Set-Content -LiteralPath $Flag -Value $PID -Encoding ASCII } }

# ---- one window per WoW folder: a second start brings the first to the front ----
$script:Mutex = $null
if (-not $Preview) {
  New-Item -ItemType Directory -Force -Path $Temp | Out-Null
  $sha = [Security.Cryptography.SHA1]::Create()
  $id = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($WowDir.ToLower()))).Replace('-', '')
  $first = $false
  $script:Mutex = New-Object Threading.Mutex($true, "TofuWorldviewLauncher-$id", [ref]$first)
  if (-not $first) {
    try { $first = $script:Mutex.WaitOne(3000) } catch [Threading.AbandonedMutexException] { $first = $true }
  }
  if (-not $first) {
    $pidFile = Join-Path $Tofu 'launcher-pid.txt'
    try { [void](New-Object -ComObject WScript.Shell).AppActivate([int](Get-Content -LiteralPath $pidFile -TotalCount 1)) } catch { }
    Set-OpenFlag
    exit 0
  }
  Set-Content -LiteralPath (Join-Path $Tofu 'launcher-pid.txt') -Value $PID -Encoding ASCII
}

# ---- the window ----
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Tofu Worldview" Width="960" Height="600" WindowStyle="None" ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen" Background="#0B1830" FontFamily="Segoe UI" FontSize="14" Foreground="#EAF3FF" UseLayoutRounding="True">
  <Window.Resources>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#DB061024"/>
      <Setter Property="BorderBrush" Value="#478CC8FF"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="6"/>
    </Style>
    <Style x:Key="Caption" TargetType="Button">
      <Setter Property="Width" Value="44"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Foreground" Value="#EAF3FF"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Back" Background="Transparent">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="#40FFFFFF"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Back" Property="Background" Value="#40FFFFFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Play" TargetType="Button">
      <Setter Property="Foreground" Value="#2A1A02"/>
      <Setter Property="FontSize" Value="20"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Back" Background="#F2B63C" BorderBrush="#FFE09A" BorderThickness="1" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Back" Property="BorderBrush" Value="#FFFFFF"/></Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="#FFCB5C"/></Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Back" Property="Background" Value="#223A5E"/>
                <Setter TargetName="Back" Property="BorderBrush" Value="#3D5C88"/>
                <Setter Property="Foreground" Value="#C5D8EE"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#EAF3FF"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="Back" Background="Transparent" Padding="10,5">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Back" Property="Background" Value="#2B4F86"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#EAF3FF"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="MinWidth" Value="78"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="Back" Background="#12274A" BorderBrush="#668CC8FF" BorderThickness="1" CornerRadius="4">
                      <Path HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0" Data="M0,0 L4,4 L8,0" Stroke="#EAF3FF" StrokeThickness="1.5"/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="#1C3864"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}"/>
              <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False">
                <Border Background="#12274A" BorderBrush="#668CC8FF" BorderThickness="1" MinWidth="{TemplateBinding ActualWidth}" MaxHeight="280">
                  <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter Property="FontWeight" Value="Bold"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="12"/>
      <Setter Property="MinWidth" Value="0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.DecreaseRepeatButton>
                <RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0" Focusable="False"/>
              </Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton>
                <RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0" Focusable="False"/>
              </Track.IncreaseRepeatButton>
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Border Background="#4D79A8" CornerRadius="4" Margin="2,0"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Viewbox Stretch="Uniform">
    <Grid x:Name="Root" Width="960" Height="600" Background="#0B1830">
      <Image x:Name="BackgroundImage" Stretch="UniformToFill"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,6,8,0">
        <Button x:Name="MinimizeButton" Style="{StaticResource Caption}" AutomationProperties.Name="Minimize" ToolTip="Minimize"><Path Data="M0,6 L11,6" Width="12" Height="12" Stroke="#EAF3FF" StrokeThickness="1.4"/></Button>
        <Button x:Name="CloseButton" Style="{StaticResource Caption}" AutomationProperties.Name="Close" ToolTip="Close"><Path Data="M1,1 L11,11 M11,1 L1,11" Width="12" Height="12" Stroke="#EAF3FF" StrokeThickness="1.4"/></Button>
      </StackPanel>
      <StackPanel Width="372" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="32,44,0,0">
        <Image x:Name="LogoImage" Height="140" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
        <Border Style="{StaticResource Card}" Margin="0,32,0,0" Padding="18,16,18,18">
          <StackPanel>
            <StackPanel Orientation="Horizontal">
              <Grid Width="16" Height="16" Margin="0,2,10,0">
                <Ellipse x:Name="StatusDot" Fill="#A9C2DD"/>
                <Path x:Name="StatusMark" StrokeThickness="1.8" Width="16" Height="16"/>
              </Grid>
              <TextBlock x:Name="StatusTitle" FontSize="18" FontWeight="SemiBold" Text="Checking the server"/>
            </StackPanel>
            <TextBlock x:Name="StatusText" Margin="0,6,0,0" Foreground="#C5D8EE" TextWrapping="Wrap" LineHeight="20" Text="One moment."/>
          </StackPanel>
        </Border>
      </StackPanel>
      <Border Style="{StaticResource Card}" Width="492" Height="432" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="436,44,0,0">
        <DockPanel>
          <Border DockPanel.Dock="Top" BorderBrush="#338CC8FF" BorderThickness="0,0,0,1" Padding="20,14,20,12">
            <DockPanel>
              <ComboBox x:Name="PatchBox" DockPanel.Dock="Right" VerticalAlignment="Top" Margin="16,0,0,0" Visibility="Collapsed" AutomationProperties.Name="Patch"/>
              <StackPanel>
                <TextBlock x:Name="NotesTitle" FontSize="18" FontWeight="SemiBold" Foreground="#FFD97A" TextWrapping="Wrap" Text="Patch notes"/>
                <TextBlock x:Name="NotesDate" FontSize="13" Foreground="#A9C2DD" Text="Loading"/>
              </StackPanel>
            </DockPanel>
          </Border>
          <ScrollViewer x:Name="NotesScroll" VerticalScrollBarVisibility="Auto" Margin="0,0,4,4" Focusable="True">
            <StackPanel x:Name="NotesPanel" Margin="20,14,12,14"/>
          </ScrollViewer>
        </DockPanel>
      </Border>
      <Border VerticalAlignment="Bottom" Height="100" Background="#EB040B1A" BorderBrush="#478CC8FF" BorderThickness="0,1,0,0" Padding="32,0">
        <DockPanel LastChildFill="True">
          <Button x:Name="PlayButton" DockPanel.Dock="Right" Style="{StaticResource Play}" Width="196" Height="56" Margin="32,0,0,0" IsDefault="True" IsEnabled="False" Content="Updating"/>
          <StackPanel VerticalAlignment="Center">
            <DockPanel>
              <TextBlock x:Name="BarRight" DockPanel.Dock="Right" Foreground="#A9C2DD"/>
              <TextBlock x:Name="BarText" FontWeight="SemiBold" Text="Checking for updates"/>
            </DockPanel>
            <Grid x:Name="Bar" Height="8" Margin="0,8,0,8">
              <Border Background="#1B3358" CornerRadius="4"/>
              <Border x:Name="BarFill" Background="#6CC3FF" CornerRadius="4" HorizontalAlignment="Left" Width="0"/>
            </Grid>
            <TextBlock x:Name="BarNote" FontSize="13" Foreground="#A9C2DD" TextWrapping="Wrap" MaxHeight="54" TextTrimming="CharacterEllipsis" Text="This takes a few seconds."/>
          </StackPanel>
        </DockPanel>
      </Border>
    </Grid>
  </Viewbox>
</Window>
'@
$Window = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($name in 'Root', 'BackgroundImage', 'LogoImage', 'MinimizeButton', 'CloseButton', 'StatusDot', 'StatusMark', 'StatusTitle', 'StatusText', 'PatchBox', 'NotesTitle', 'NotesDate', 'NotesScroll', 'NotesPanel', 'PlayButton', 'BarText', 'BarRight', 'Bar', 'BarFill', 'BarNote') { $ui[$name] = $Window.FindName($name) }

# On a small or strongly scaled screen the whole window shrinks.
$area = [Windows.SystemParameters]::WorkArea
$scale = [Math]::Min(1, [Math]::Min($area.Width * 0.96 / 960, $area.Height * 0.96 / 600))
$Window.Width = 960 * $scale
$Window.Height = 600 * $scale

# Pictures are read whole, so the updater can replace the files while the window is open.
function Read-Image([string]$name) {
  $path = Join-Path $Tofu $name
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  try {
    $image = New-Object Windows.Media.Imaging.BitmapImage
    $image.BeginInit()
    $image.CacheOption = 'OnLoad'
    $image.UriSource = New-Object Uri($path)
    $image.EndInit()
    return $image
  } catch { return $null }
}
$ui.BackgroundImage.Source = Read-Image 'launcher-background.jpg'
$ui.LogoImage.Source = Read-Image 'launcher-logo.png'
try {
  $icon = [Drawing.Icon]::ExtractAssociatedIcon($WowExe)
  $Window.Icon = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($icon.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
} catch { }

function New-Brush([string]$color) { return (New-Object Windows.Media.BrushConverter).ConvertFromString($color) }

# ---- server status ----
function Show-Status([string]$kind, [string]$title, [string]$text) {
  $look = switch ($kind) {
    'online' { @('#7FE3A1', '#06231A', 'M4.6,8.2 L6.9,10.5 L11.3,5.7') }
    'planned' { @('#FFCF5C', '#33230A', 'M8,4.2 L8,8 L10.6,9.8') }
    'down' { @('#FF9A80', '#3B0F06', 'M5.2,5.2 L10.8,10.8 M10.8,5.2 L5.2,10.8') }
    default { @('#A9C2DD', '#0B1830', 'M5,8 L11,8') }
  }
  $ui.StatusDot.Fill = New-Brush $look[0]
  $ui.StatusMark.Stroke = New-Brush $look[1]
  $ui.StatusMark.Data = [Windows.Media.Geometry]::Parse($look[2])
  $ui.StatusTitle.Text = $title
  $ui.StatusText.Text = $text
}

# $s: Online (both ports answered), Reached (GitHub answered), Reason and Until (the notice; Until is unix time, 0 for none).
function Show-Server($s) {
  if ($s.Online) { Show-Status 'online' 'Server online' 'Tofu Worldview is up. Have fun!'; return }
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  if ($s.Until -gt $now) {
    $back = 'It should be back by about ' + [DateTimeOffset]::FromUnixTimeSeconds($s.Until).LocalDateTime.ToString('t') + '.'
    switch ($s.Reason) {
      'update' { Show-Status 'planned' 'Updating, back soon' "Chris is updating the server. $back No need to tell him." }
      'restart' { Show-Status 'planned' 'Restarting, back soon' "Chris is restarting the server. $back No need to tell him." }
      'daily' { Show-Status 'planned' 'Daily restart, back soon' "The server restarts once a day. $back" }
      default { Show-Status 'planned' 'Down for maintenance' "Chris is working on the server. $back No need to tell him." }
    }
    return
  }
  if (-not $s.Reached) { Show-Status 'down' 'No connection' 'Neither the server nor the update site answers. Check your internet connection.'; return }
  Show-Status 'down' 'Server not answering' 'Nothing is planned, so it may have crashed. It often restarts by itself. If it is still down in 10 minutes, tell Chris.'
}

# ---- patch notes ----
# The same format as the host's live file (tools/patch_notes.py, parse).
function Read-Notes([string]$text) {
  $patches = New-Object Collections.ArrayList
  $patch = $null
  $inNotes = $false
  foreach ($raw in $text -split "`n") {
    $line = $raw.Trim()
    if (-not $line -or $line.StartsWith('#')) { continue }
    if ($line.StartsWith('- version:')) {
      $patch = @{ Version = ($line.Substring(10).Trim() -replace '^3\.3\.5 - ', ''); Date = ''; Title = ''; Notes = New-Object Collections.ArrayList }
      [void]$patches.Add($patch)
      $inNotes = $false
    } elseif (-not $patch) { continue
    } elseif ($inNotes -and $line.StartsWith('- ')) { [void]$patch.Notes.Add($line.Substring(2).Trim())
    } elseif ($line -eq 'notes:') { $inNotes = $true
    } elseif ($line.StartsWith('date:')) { $patch.Date = $line.Substring(5).Trim()
    } elseif ($line.StartsWith('title:')) { $patch.Title = $line.Substring(6).Trim() }
  }
  return , $patches
}

function Show-Patch($patch) {
  $ui.NotesTitle.Text = $patch.Title
  $ui.NotesDate.Text = "Patch notes, $($patch.Date)"
  $ui.NotesPanel.Children.Clear()
  $groups = [ordered]@{ Added = '#7FE3A1'; Changed = '#FFD97A'; Fixed = '#8FD0FF'; Removed = '#FFA893'; '' = '#DBE8F7' }
  foreach ($tag in $groups.Keys) {
    $lines = @($patch.Notes | Where-Object { if ($tag) { $_.StartsWith("${tag}:") } else { $_ -notmatch '^(Added|Changed|Fixed|Removed):' } })
    if ($lines.Count -eq 0) { continue }
    if ($tag) {
      $head = New-Object Windows.Controls.TextBlock
      $head.Text = "$tag ($($lines.Count))"
      $head.FontWeight = 'Bold'
      $head.Foreground = New-Brush $groups[$tag]
      $head.Margin = '0,0,0,6'
      [void]$ui.NotesPanel.Children.Add($head)
    }
    foreach ($line in $lines) {
      $note = if ($tag) { $line.Substring($tag.Length + 1).Trim() } else { $line }
      if (-not $note) { continue }
      $row = New-Object Windows.Controls.DockPanel
      $row.Margin = '4,0,0,4'
      $dot = New-Object Windows.Controls.TextBlock
      $dot.Text = [string][char]0x2022
      $dot.Width = 14
      $body = New-Object Windows.Controls.TextBlock
      $body.Text = $note.Substring(0, 1).ToUpper() + $note.Substring(1)
      $body.TextWrapping = 'Wrap'
      $body.Foreground = New-Brush '#DBE8F7'
      [void]$row.Children.Add($dot)
      [void]$row.Children.Add($body)
      [void]$ui.NotesPanel.Children.Add($row)
    }
    $gap = New-Object Windows.Controls.Border
    $gap.Height = 12
    [void]$ui.NotesPanel.Children.Add($gap)
  }
  $ui.NotesScroll.ScrollToTop()
}

$script:Patches = @()
function Show-Notes([string]$text) {
  $script:Patches = @((Read-Notes $text) | Where-Object { $_.Notes.Count -gt 0 })
  if ($script:Patches.Count -eq 0) { return }
  $ui.PatchBox.Items.Clear()
  foreach ($p in $script:Patches) { [void]$ui.PatchBox.Items.Add($p.Version) }
  $ui.PatchBox.Visibility = 'Visible'
  $ui.PatchBox.SelectedIndex = 0
}

# ---- status and notes, read on a thread of their own ----
$sync = [hashtable]::Synchronized(@{ Stop = $false; Server = $null; Notes = $null; NotesFailed = $false })
$newsWork = {
  param($sync, $wowDir, $patcher)
  $ErrorActionPreference = 'Stop'
  $base = 'https://github.com/Tofu-Worldview-AzerothCore/patches/releases/download/news/'
  $key = [regex]::Match([IO.File]::ReadAllText($patcher), "SigningKey = '([^']+)'").Groups[1].Value

  # The text of a news file, or '' when it is missing, unsigned, or changed. Its last line, "sig<tab><base64>", signs every byte before it.
  function Get-News([string]$name) {
    $client = New-Object Net.WebClient
    try { $bytes = $client.DownloadData($base + $name); $sync.Reached = $true } catch [Net.WebException] { if ($_.Exception.Response) { $sync.Reached = $true }; return '' } finally { $client.Dispose() }
    $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
    $at = $text.LastIndexOf("`nsig`t")
    if ($at -lt 0 -or -not $text.StartsWith('tofu-' + ($name -replace '\.txt$', '') + ' 1')) { return '' }
    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
    try {
      $p = New-Object Security.Cryptography.RSAParameters
      $p.Modulus = [Convert]::FromBase64String($key)
      $p.Exponent = [byte[]](1, 0, 1)
      $rsa.ImportParameters($p)
      $signed = New-Object byte[] ($at + 1)
      [Array]::Copy($bytes, $signed, $at + 1)
      if (-not $rsa.VerifyData($signed, 'SHA256', [Convert]::FromBase64String($text.Substring($at + 5).Trim()))) { return '' }
      return [Text.Encoding]::UTF8.GetString($signed)
    } catch { return '' } finally { $rsa.Dispose() }
  }

  function Test-Port([string]$server, [int]$port) {
    $tcp = New-Object Net.Sockets.TcpClient
    try {
      $wait = $tcp.BeginConnect($server, $port, $null, $null)
      if (-not $wait.AsyncWaitHandle.WaitOne(4000)) { return $false }
      $tcp.EndConnect($wait)
      return $true
    } catch { return $false } finally { $tcp.Close() }
  }

  while (-not $sync.Stop) { try {
    $server = 'tofutemple.zapto.org'
    try {
      foreach ($f in Get-ChildItem -LiteralPath (Join-Path $wowDir 'Data') -Directory) {
        $r = Join-Path $f.FullName 'realmlist.wtf'
        if ((Test-Path -LiteralPath $r) -and (Get-Content -LiteralPath $r -Raw) -match '(?im)^\s*set\s+realmlist\s+"?([^\s"]+)') { $server = $Matches[1]; break }
      }
    } catch { }
    $state = @{ Online = $false; Reached = $true; Reason = ''; Until = [int64]0 }
    $state.Online = (Test-Port $server 3724) -and (Test-Port $server 8085)
    $sync.Reached = $false
    if ($state.Online) { $sync.Reached = $true } else {
      foreach ($line in (Get-News 'status.txt') -split "`n") {
        $f = $line.Trim() -split "`t"
        if ($f[0] -eq 'down' -and $f.Count -ge 4 -and $f[3] -match '^\d{1,12}$') { $state.Reason = $f[1]; $state.Until = [int64]$f[3] }
      }
    }
    $state.Reached = $sync.Reached
    $sync.Server = $state
    if (-not $sync.Notes) {
      $text = Get-News 'notes.txt'
      if ($text) { $sync.Notes = $text } else { $sync.NotesFailed = $true }
    }
    } catch { if (-not $sync.Server) { $sync.Server = @{ Online = $false; Reached = $false; Reason = ''; Until = [int64]0 } } }
    foreach ($i in 1..60) { if ($sync.Stop) { break }; Start-Sleep -Milliseconds 250 }
  }
}
$news = [PowerShell]::Create()
[void]$news.AddScript($newsWork.ToString()).AddArgument($sync).AddArgument($WowDir).AddArgument($Patcher)
[void]$news.BeginInvoke()

# ---- the update ----
$script:Run = $null
function Set-Bar([double]$part) { $ui.BarFill.Width = [Math]::Max(0, [Math]::Min(1, $part)) * $ui.Bar.ActualWidth }
function Set-Button([string]$text, [bool]$enabled) { $ui.PlayButton.Content = $text; $ui.PlayButton.IsEnabled = $enabled; if ($enabled) { [void]$ui.PlayButton.Focus() } }

function Start-Update {
  $ui.BarText.Text = 'Checking for updates'
  $ui.BarRight.Text = ''
  $ui.BarNote.Text = 'This takes a few seconds.'
  $ui.BarNote.Foreground = New-Brush '#A9C2DD'
  $ui.Bar.Visibility = 'Visible'
  Set-Bar 0
  Set-Button 'Updating' $false
  $run = @{ Lines = New-Object 'Collections.Concurrent.ConcurrentQueue[string]'; Total = [int64]0; Done = [int64]0; Part = ''; PartSize = [int64]0; Version = ''; Warnings = New-Object Collections.ArrayList; Result = ''; Message = ''; Process = $null; Reader = $null; Ended = $false; Step = 0 }
  $script:Run = $run
  if ($Preview) { return }
  $info = New-Object Diagnostics.ProcessStartInfo
  $info.FileName = $PowerShell
  $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $Patcher + '" -Report'
  if ($Restarted) { $info.Arguments += ' -Restarted' }
  $info.WorkingDirectory = $WowDir
  $info.UseShellExecute = $false
  $info.CreateNoWindow = $true
  $info.RedirectStandardOutput = $true
  $info.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
  $run.Process = [Diagnostics.Process]::Start($info)
  # A thread reads the lines, so a full pipe never holds the update up.
  $run.Reader = [PowerShell]::Create()
  [void]$run.Reader.AddScript('param($process, $lines) while ($null -ne ($line = $process.StandardOutput.ReadLine())) { $lines.Enqueue($line) }; $process.WaitForExit(); $lines.Enqueue("@end")').AddArgument($run.Process).AddArgument($run.Lines)
  [void]$run.Reader.BeginInvoke()
}

function Read-UpdateLine([string]$line) {
  $run = $script:Run
  $line = $line.TrimStart([char]0xFEFF)
  if (-not $line.StartsWith('@')) { return }
  $f = $line.Substring(1) -split "`t"
  switch ($f[0]) {
    'version' { $run.Version = $f[1]; $ui.BarText.Text = 'Checking your files'; $ui.BarNote.Text = 'The first time, this can take a minute.' }
    'total' { $run.Total = [int64]$f[1] }
    'get' {
      $run.Part = Join-Path $Temp ($f[1] + '.part')
      $run.PartSize = [int64]$f[2]
      $ui.BarText.Text = 'Downloading ' + $f[3]
      $ui.BarNote.Text = "New version $($run.Version). You can read the patch notes while you wait."
    }
    'got' { $run.Done += [int64]$f[2]; $run.Part = ''; $ui.BarText.Text = 'Installing' }
    'warn' { [void]$run.Warnings.Add($f[1]) }
    'result' { $run.Result = $f[1]; if ($f.Count -gt 2) { $run.Message = $f[2] } }
    'end' { $run.Ended = $true }
  }
}

function Complete-Update {
  $run = $script:Run
  $script:Run = $null
  if ($run.Reader) { $run.Reader.Dispose() }
  $ui.BarRight.Text = ''
  switch ($run.Result) {
    'ready' {
      Set-Bar 1
      $ui.BarText.Text = 'Up to date'
      $ui.BarRight.Text = "Version $($run.Version)"
      $ui.BarNote.Text = 'Everything is installed.'
      Set-Button 'Play' $true
    }
    'offline' {
      $ui.Bar.Visibility = 'Collapsed'
      $ui.BarText.Text = 'Could not check for updates'
      $ui.BarNote.Text = 'The update site did not answer. You can play with what is installed.'
      Set-Button 'Play' $true
    }
    'skip' {
      $ui.Bar.Visibility = 'Collapsed'
      $ui.BarText.Text = 'Not updated'
      $ui.BarNote.Text = $run.Message
      Set-Button 'Play' $true
    }
    'running' {
      $ui.Bar.Visibility = 'Collapsed'
      $ui.BarText.Text = 'WoW is already running'
      $ui.BarNote.Text = 'Close the game, then try again.'
      Set-Button 'Try Again' $true
    }
    'restart' {
      # The launcher itself was updated: hand over to the new one.
      if ($script:Mutex) { $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose(); $script:Mutex = $null }
      Start-Process -FilePath $PowerShell -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $Patcher + '" -Launch -Restarted -Shortcut') -WorkingDirectory $WowDir -WindowStyle Minimized
      $Window.Close()
      return
    }
    default {
      $ui.Bar.Visibility = 'Collapsed'
      $ui.BarText.Text = 'The update did not finish'
      $ui.BarNote.Text = $(if ($run.Message) { $run.Message } else { 'The updater stopped. Try again.' }) + ' If it keeps happening, send Chris a screenshot of this window.'
      Set-Button 'Try Again' $true
    }
  }
  if ($run.Warnings.Count -gt 0 -and $run.Result -eq 'ready') {
    $ui.BarNote.Foreground = New-Brush '#FFCF5C'
    $ui.BarNote.Text = $run.Warnings -join ' '
    $ui.BarNote.ToolTip = $run.Warnings -join "`n"
  }
}

function Update-Progress {
  $run = $script:Run
  if (-not $run) { return }
  if ($Preview) {
    $run.Step++
    if ($run.Step -eq 1) { Read-UpdateLine "@version`t2026.01.01.1"; Read-UpdateLine "@total`t104857600"; Read-UpdateLine "@get`tpreview`t104857600`tgame patches" }
    $have = [int64]($run.Step * 2097152)
    if ($have -ge $run.Total) { $run.Result = 'ready'; Complete-Update; return }
  } else {
    $line = ''
    while ($run.Lines.TryDequeue([ref]$line)) { Read-UpdateLine $line }
    if ($run.Ended) { Complete-Update; return }
    $have = [int64]0
    if ($run.Part) { try { $have = (New-Object IO.FileInfo($run.Part)).Length } catch { } }
    $have = $run.Done + [Math]::Min($have, $run.PartSize)
  }
  if ($run.Total -gt 0) {
    Set-Bar ($have / $run.Total)
    $ui.BarRight.Text = '{0:N0} of {1:N0} MB' -f ($have / 1MB), ($run.Total / 1MB)
  }
}

# ---- events ----
$ui.Root.Add_MouseLeftButtonDown({ try { $Window.DragMove() } catch { } })
$ui.MinimizeButton.Add_Click({ $Window.WindowState = 'Minimized' })
$ui.CloseButton.Add_Click({ $Window.Close() })
$ui.PatchBox.Add_SelectionChanged({ $i = $ui.PatchBox.SelectedIndex; if ($i -ge 0 -and $i -lt $script:Patches.Count) { Show-Patch $script:Patches[$i] } })
$ui.PlayButton.Add_Click({
  if ($ui.PlayButton.Content -eq 'Try Again') { Start-Update; return }
  if ($Preview) { $Window.Close(); return }
  try {
    Start-Process -FilePath $WowExe -WorkingDirectory $WowDir
    $Window.Close()
  } catch { $ui.BarNote.Text = "WoW did not start: $($_.Exception.Message)" }
})

$script:ShownServer = $null
$script:NotesShown = $false
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(200)
$timer.Add_Tick({
  try {
    Update-Progress
    if ($sync.Server -and -not [object]::ReferenceEquals($sync.Server, $script:ShownServer)) { $script:ShownServer = $sync.Server; Show-Server $sync.Server }
    if (-not $script:NotesShown) {
      if ($sync.Notes) { $script:NotesShown = $true; Show-Notes $sync.Notes }
      elseif ($sync.NotesFailed -and $script:Patches.Count -eq 0) { $ui.NotesDate.Text = 'Not available right now. You can read them in the Journal in game.' }
    }
  } catch {
    # A drawing mistake must never keep a player out of the game.
    $ui.BarNote.Text = "Launcher problem: $($_.Exception.Message)"
  }
})

if ($Preview) {
  $script:Sample = 0
  $later = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + 600
  $script:Samples = @(
    @{ Online = $true; Reached = $true; Reason = ''; Until = 0 }, @{ Online = $false; Reached = $true; Reason = 'update'; Until = $later }, @{ Online = $false; Reached = $true; Reason = 'restart'; Until = $later },
    @{ Online = $false; Reached = $true; Reason = 'daily'; Until = $later }, @{ Online = $false; Reached = $true; Reason = 'maintenance'; Until = $later }, @{ Online = $false; Reached = $true; Reason = ''; Until = 0 }, @{ Online = $false; Reached = $false; Reason = ''; Until = 0 }
  )
  $script:Results = @('ready', 'offline', 'skip', 'running', 'failed')
  $Window.Add_KeyDown({
    if ($_.Key -ne 'F5') { return }
    $sync.Server = $script:Samples[$script:Sample % $script:Samples.Count]
    if (-not $script:Run) { Start-Update }
    $script:Run.Version = '2026.01.01.1'
    $script:Run.Result = $script:Results[$script:Sample % $script:Results.Count]
    if ($script:Run.Result -eq 'skip') { $script:Run.Message = 'The update could not be verified as coming from Tofu Worldview. Nothing was changed. If you see this again tomorrow, send Chris a screenshot of this window.' }
    if ($script:Run.Result -eq 'failed') { $script:Run.Message = 'Update failed: download of patch-z.mpq failed (curl exit code 56). Make sure WoW is closed and you are online, then try again.' }
    Complete-Update
    $script:Sample++
  })
  Show-Notes "- version: 3.3.5 - 0.0.2`ndate: Preview`ntitle: Sample Notes for the Preview`nnotes:`n- Added: a launcher window`n- Added: a longer sample note that has to wrap onto a second line, so its indent and line height can be checked here`n- Changed: the launcher waits for Play`n- Fixed: nothing yet`n- Removed: the black window`n- version: 3.3.5 - 0.0.1`ndate: Preview`ntitle: An Older Sample`nnotes:`n- Added: one line"
}

$Window.Add_ContentRendered({
  Set-OpenFlag
  # Windows can open it behind the folder window; this brings it forward once.
  $Window.Topmost = $true
  $Window.Topmost = $false
  [void]$Window.Activate()
  Start-Update
  $timer.Start()
})
$Window.Add_Closed({
  $timer.Stop()
  $sync.Stop = $true
  # Closing during an update stops the updater and its download; the next start picks up from there.
  if ($script:Run -and $script:Run.Process -and -not $script:Run.Process.HasExited) { Start-Process -FilePath "$env:SystemRoot\System32\taskkill.exe" -ArgumentList "/PID $($script:Run.Process.Id) /T /F" -WindowStyle Hidden -Wait }
})
[void]$Window.ShowDialog()
if ($script:Mutex) { try { $script:Mutex.ReleaseMutex() } catch { } }
[Environment]::Exit(0)
