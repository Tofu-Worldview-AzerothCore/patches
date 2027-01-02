# Tofu Worldview patcher for Windows. "Tofu Worldview (Windows).bat" and the "Tofu Worldview" shortcut run it with -Launch, which opens the launcher window (tofu-launcher.ps1). The window then runs this script with -Report to do the updating.
# When the window cannot open, the same update runs in this console and WoW starts after it.
# It reads the newest manifest.txt from this repo's latest GitHub release and makes this client match it: Tofu patches in Data, the HD patch keep list, the Tofu addon pack, and realmlist.wtf. Then it starts WoW.
# -Report prints lines that start with @ for the window (tab-separated: @total bytes, @get name size label, @got name size, @version v, @warn text, and @result with ready, offline, skip, running, restart, or failed) and never asks for a key or starts WoW.
# -Console skips the window. -Shortcut means that its console is minimized (the shortcut or the window started it), so without a window it goes on in a new console.
# -Source <folder> reads manifest.txt and every file from that folder instead of GitHub (used by publish.sh on the host).
param(
  [string]$WowDir = '',
  [string]$Source = '',
  [switch]$Launch,
  [switch]$Restarted,
  [switch]$Report,
  [switch]$Console,
  [switch]$Shortcut
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ManifestUrl = 'https://github.com/Tofu-Worldview-AzerothCore/patches/releases/latest/download/manifest.txt'
# The public half of the key that signs manifest.txt (RSA modulus, base64). tofu-patcher.sh carries the same key as PEM.
$SigningKey = 'uLqabQjBmVMh7Q7Nsv0AwPXiXjDVT1l+vwkZeH09zHgN5JOB0sBzm/f7opo8h1qmGNtZpF1c4fwRybN7rhTTrT0heDhf+T21mb+MKNPLkKGGe2fssKJ2wwTo31wlTZntWFeI/JwQ/CInZJSZ46DUX8VDIJ9434kw237NkyFQG4ZqbCiU3hR9jflK/HvW3ve4OkDbkOpPNXAEmBiscWOx4LY1HIn4/8250DDf/QE7ROqH91qrs2vLP3t3CoP0JiugGXNMSU8ehXUydkyX3eWZX2d7iFvEUIdSa++V6H2gn+bmxoGi5LVX1/NW7tHkn5LNdhaBqmdQHzPZkOTSVvOdC+bXVdxfe9d3NSgNNqBvpL8nrZUh4BiwRy59tuXrx6YCGYxcGiXIQJ9dgEsBnvXnDIhRKVV3OMu6AiwU7cc0LG7iz5pCFsmNlHyZJpGnF4NmKR41DurJJm7Gmbg0D6LFTqEYcDPoXzaUDhAMOhTPARplwopky2LZzWi+pHCRldcz'
$NotesUrl = 'https://github.com/Tofu-Worldview-AzerothCore/patches/releases/download/news/notes.txt'
$Me = 'tofu-patcher.ps1'
$Blizzard = @('patch.mpq', 'patch-2.mpq', 'patch-3.mpq')

if (-not $WowDir) { $WowDir = Split-Path -Parent $PSScriptRoot }
$WowDir = (Resolve-Path -LiteralPath $WowDir).Path
$Tofu = Join-Path $WowDir 'Tofu'
$Data = Join-Path $WowDir 'Data'
$Temp = Join-Path $Tofu 'downloads'
$HashFile = Join-Path $Tofu 'hashes.txt'
$AddonFolders = Join-Path $Tofu 'addon-folders.txt'
$AddonSha = Join-Path $Tofu 'addon-pack.txt'
$script:Warnings = 0
$script:Changed = $false
if ($Report) { try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { } }

function Say($m) { Write-Host $m }
# One line for the window: the fields joined by tabs.
function Tell { if ($Report) { [Console]::Out.WriteLine('@' + (@($args | ForEach-Object { ([string]$_) -replace '\s+', ' ' }) -join "`t")) } }
function Warn($m) { Write-Host "  WARNING: $m" -ForegroundColor Yellow; Tell 'warn' $m; $script:Warnings++ }
function Stop-With($m) {
  if ($Report) { Tell 'result' 'failed' $m; exit 1 }
  Write-Host ''
  Write-Host $m -ForegroundColor Red
  Write-Host 'If this keeps happening, send Chris a screenshot of this window.'
  exit 1
}
function Start-Wow {
  if (-not $Launch) { return }
  if ($script:Warnings -gt 0) { Read-Host 'There were warnings above. Press Enter to start WoW anyway' | Out-Null }
  Say 'Starting WoW...'
  Start-Process -FilePath (Join-Path $WowDir 'Wow.exe') -WorkingDirectory $WowDir
  Start-Sleep -Seconds 2
}

# Hashes are cached by size and modified time, so large patches are not re-hashed on every launch.
$script:Cache = @{}
if (Test-Path -LiteralPath $HashFile) {
  foreach ($l in Get-Content -LiteralPath $HashFile) {
    $p = $l -split "`t"
    if ($p.Count -eq 4 -and $p[3].Length -eq 64) { $script:Cache[$p[0]] = $p }
  }
}
function Get-Sha256([string]$path) {
  $f = Get-Item -LiteralPath $path
  $key = $f.FullName.ToLower()
  $size = [string]$f.Length
  $stamp = [string]$f.LastWriteTimeUtc.Ticks
  $c = $script:Cache[$key]
  if ($c -and $c[1] -eq $size -and $c[2] -eq $stamp) { return $c[3] }
  $h = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
  $script:Cache[$key] = @($key, $size, $stamp, $h)
  return $h
}
function Save-Hashes {
  $lines = foreach ($v in $script:Cache.Values) { $v -join "`t" }
  Set-Content -LiteralPath $HashFile -Value $lines -Encoding ASCII
}

# Gets one file into $dest: copied from -Source, or downloaded from $url.
function Get-TofuFile([string]$name, [string]$url, [string]$dest) {
  if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
  if ($Source) {
    Copy-Item -LiteralPath (Join-Path $Source $name) -Destination $dest -Force
    return
  }
  if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
    $quiet = if ($Report) { '--silent' } else { '--progress-bar' }
    & curl.exe -L --fail --retry 3 --show-error $quiet -o $dest $url
    if ($LASTEXITCODE -ne 0) { throw "download of $name failed (curl exit code $LASTEXITCODE)" }
  } else {
    Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
  }
}

# Gets a file, checks its SHA-256, and only then moves it into place, so a failed download never leaves a broken file.
function Install-TofuFile($entry, [string]$dest, [string]$label = '') {
  $tmp = Join-Path $Temp ($entry.Name + '.part')
  if ($label) { Tell 'get' $entry.Name $entry.Size $label }
  Get-TofuFile $entry.Name $entry.Url $tmp
  $got = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLower()
  if ($got -ne $entry.Sha256) {
    Remove-Item -LiteralPath $tmp -Force
    throw "$($entry.Name) did not match its checksum after downloading"
  }
  if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
  Move-Item -LiteralPath $tmp -Destination $dest
  if ($label) { Tell 'got' $entry.Name $entry.Size }
}

function Read-Manifest([string]$path) {
  $m = @{ Version = ''; Realmlist = ''; Keep = @(); Standard = @(); Retired = @(); Scripts = @(); Data = @(); Addons = $null }
  foreach ($raw in Get-Content -LiteralPath $path) {
    $l = $raw.TrimEnd("`r")
    if (-not $l -or $l.StartsWith('#')) { continue }
    $p = $l -split "`t"
    $rest = @()
    if ($p.Count -gt 1) { $rest = @($p[1..($p.Count - 1)]) }
    switch ($p[0]) {
      'version' { $m.Version = $p[1] }
      'realmlist' { $m.Realmlist = $p[1] }
      'keep' { $m.Keep = @($rest | ForEach-Object { $_.ToLower() }) }
      'standard' { $m.Standard = $rest }
      'retired' { $m.Retired = @($rest | Where-Object { $_ }) }
      default {
        if ($p[0] -in @('script', 'data', 'addons')) {
          # A script line keeps a SHA-1 in the third column for patchers from before SHA-256 and has its SHA-256 in the sixth.
          $hash = if ($p[0] -eq 'script') { [string]$p[5] } else { [string]$p[2] }
          if ($hash -notmatch '^[0-9a-f]{64}$') { throw "the manifest has no SHA-256 for $($p[1])" }
          $e = [pscustomobject]@{ Name = $p[1]; Sha256 = $hash; Size = [int64]$p[3]; Url = $p[4]; Folders = @() }
          if ($p[0] -eq 'addons' -and $p.Count -gt 5) { $e.Folders = @($p[5] -split '\|' | Where-Object { $_ }) }
          if ($p[0] -eq 'script') { $m.Scripts += $e }
          elseif ($p[0] -eq 'data') { $m.Data += $e }
          else { $m.Addons = $e }
        }
      }
    }
  }
  if (-not $m.Version) { throw 'the manifest has no version line' }
  return $m
}

# True when $sigPath is a valid signature of the exact bytes of $path by the release key.
function Test-Signature([string]$path, [string]$sigPath) {
  $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
  try {
    $key = New-Object Security.Cryptography.RSAParameters
    $key.Modulus = [Convert]::FromBase64String($SigningKey)
    $key.Exponent = [byte[]](1, 0, 1)
    $rsa.ImportParameters($key)
    return $rsa.VerifyData([IO.File]::ReadAllBytes($path), 'SHA256', [IO.File]::ReadAllBytes($sigPath))
  } catch { return $false } finally { $rsa.Dispose() }
}

# Leaves every file as it is and starts the installed version.
function Skip-Update([string]$why) {
  if ($Report) { Tell 'result' 'skip' "$why Nothing was changed. If you see this again tomorrow, send Chris a screenshot of this window."; exit 0 }
  Warn "$why Nothing was changed. If you see this again tomorrow, send Chris a screenshot of this window."
  if (-not $Launch) { exit 1 }
  Start-Wow
  exit 0
}

# Opens the launcher window in a process with no console and waits until it says that it is on screen. False when it does not, so the caller goes on in the console.
function Open-Window {
  $script = Join-Path $Tofu 'tofu-launcher.ps1'
  if (-not (Test-Path -LiteralPath $script)) { return $false }
  $flag = Join-Path $Temp 'window-open.txt'
  try {
    if (Test-Path -LiteralPath $flag) { Remove-Item -LiteralPath $flag -Force }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $PSHOME 'powershell.exe'
    $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -File "' + $script + '"'
    if ($Restarted) { $info.Arguments += ' -Restarted' }
    $info.WorkingDirectory = $WowDir
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($info)
    foreach ($i in 1..75) {
      if (Test-Path -LiteralPath $flag) { return $true }
      if ($p.HasExited) { return (Test-Path -LiteralPath $flag) }
      Start-Sleep -Milliseconds 200
    }
    $p.Kill()
  } catch { }
  return $false
}

# CharSections.dbc with every hairstyle open at character creation comes twice: patch-e.mpq fits the game's own characters, and patch-hair-hd.mpq fits Patch-H's. A player may delete Patch-H, and its table without its textures breaks hair, so the second one is active only beside Patch-H.
function Sync-HairTable {
  $from = Join-Path $Data 'patch-hair-hd.mpq'
  $to = Join-Path $Data 'patch-i.mpq'
  try {
    if ((Test-Path -LiteralPath (Join-Path $Data 'Patch-H.MPQ')) -and (Test-Path -LiteralPath $from)) {
      if (-not (Test-Path -LiteralPath $to) -or (Get-Sha256 $to) -ne (Get-Sha256 $from)) {
        Copy-Item -LiteralPath $from -Destination "$to.part" -Force
        Move-Item -LiteralPath "$to.part" -Destination $to -Force
        Say '  added the hairstyles for the HD characters'
        $script:Changed = $true
      }
    } elseif (Test-Path -LiteralPath $to) {
      Remove-Item -LiteralPath $to -Force
      Say '  removed the hairstyles for the HD characters (Patch-H is not installed)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not set the hairstyles for the HD characters ($($_.Exception.Message)). Some hair may look wrong."
  }
}

# ---- checks ----
if (-not (Test-Path -LiteralPath (Join-Path $WowDir 'Wow.exe'))) {
  Stop-With "Could not find Wow.exe in $WowDir. Keep the Tofu folder and the Tofu Worldview launchers in your WoW folder, next to Wow.exe."
}
New-Item -ItemType Directory -Force -Path $Temp | Out-Null
if (-not $Restarted -and -not $Report) {
  # Files unzipped from a download carry Windows' "from the internet" mark; clear it on our own files.
  Get-ChildItem -LiteralPath $Tofu -File | Unblock-File -ErrorAction SilentlyContinue
  Get-ChildItem -LiteralPath $WowDir -Filter 'Tofu Wo*' -File | Unblock-File -ErrorAction SilentlyContinue
}
if ($Launch -and -not $Source -and -not $Console -and -not $Report) {
  if (Open-Window) { exit 0 }
  if ($Shortcut) {
    # The shortcut's console is minimized, so go on in one that can be seen.
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Launch -Console'
    if ($Restarted) { $a += ' -Restarted' }
    Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $a -WorkingDirectory $WowDir
    exit 0
  }
  Say 'The launcher window could not open, so the update runs here.'
}
if (Get-Process -Name 'Wow' -ErrorAction SilentlyContinue) {
  if ($Report) { Tell 'result' 'running'; exit 0 }
  Stop-With 'WoW is already running. Close the game, then start Tofu Worldview again.'
}

Say 'Tofu Worldview: checking for updates...'
$manifestPath = Join-Path $Temp 'manifest.txt'
try {
  Get-TofuFile 'manifest.txt' $ManifestUrl $manifestPath
} catch {
  Write-Host "  Could not reach the update server ($($_.Exception.Message))." -ForegroundColor Yellow
  Sync-HairTable
  if ($Report) {
    $cache = Join-Path $WowDir 'Cache'
    if (Test-Path -LiteralPath $cache) { Remove-Item -LiteralPath $cache -Recurse -Force -ErrorAction SilentlyContinue }
    Tell 'result' 'offline'
    exit 0
  }
  if ($Launch) { $cache = Join-Path $WowDir 'Cache'; if (Test-Path -LiteralPath $cache) { Remove-Item -LiteralPath $cache -Recurse -Force -ErrorAction SilentlyContinue }; Say '  Starting WoW without updating.'; $script:Warnings = 0; Start-Wow; exit 0 }
  exit 1
}

# ---- signature: nothing in the manifest is used before it is verified ----
$sigPath = Join-Path $Temp 'manifest.sig'
$signed = $false
foreach ($try in 1, 2) {
  try {
    # A release published between the two downloads gives a mismatched pair, so the second try gets both again.
    if ($try -eq 2) { Start-Sleep -Seconds 3; Get-TofuFile 'manifest.txt' $ManifestUrl $manifestPath }
    Get-TofuFile 'manifest.sig' ($ManifestUrl -replace 'manifest\.txt$', 'manifest.sig') $sigPath
    $signed = Test-Signature $manifestPath $sigPath
  } catch { $signed = $false }
  if ($signed) { break }
}
if (-not $signed) { Skip-Update 'The update could not be verified as coming from Tofu Worldview.' }
try { $M = Read-Manifest $manifestPath } catch { Skip-Update "The update list could not be read ($($_.Exception.Message))." }
$installed = ''
$installedFile = Join-Path $Tofu 'version.txt'
if (Test-Path -LiteralPath $installedFile) { $installed = ([string](Get-Content -LiteralPath $installedFile -TotalCount 1)).Trim() }
if (($installed -as [version]) -and ($M.Version -as [version]) -and ([version]$M.Version -lt [version]$installed)) { Skip-Update "The update server offered an older version ($($M.Version)) than the one installed ($installed)." }

try {
  # ---- the patcher scripts (this one restarts itself when it changes) ----
  $restart = $false
  foreach ($s in $M.Scripts) {
    $dest = Join-Path $Tofu $s.Name
    if ((Test-Path -LiteralPath $dest) -and (Get-Sha256 $dest) -eq $s.Sha256) { continue }
    Install-TofuFile $s $dest
    Say "  updated $($s.Name)"
    if ($s.Name -eq $Me -or ($Report -and $s.Name -notlike '*.sh')) { $restart = $true }
  }
  Save-Hashes
  if ($restart -and -not $Restarted -and $Report) { Tell 'result' 'restart'; exit 0 }
  if ($restart -and -not $Restarted) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-WowDir', $WowDir, '-Restarted')
    if ($Source) { $a += @('-Source', $Source) }
    if ($Launch) { $a += '-Launch' }
    if ($Console) { $a += '-Console' }
    & powershell.exe @a
    exit $LASTEXITCODE
  }

  Say "  newest version: $($M.Version)"
  Tell 'version' $M.Version

  # ---- move out every patch that is not Blizzard's, a kept HD patch, or a Tofu patch ----
  $allowed = @($Blizzard) + @('patch-i.mpq') + @($M.Keep) + @($M.Data | ForEach-Object { $_.Name.ToLower() })
  $moved = Join-Path $Data 'Removed Patches'
  foreach ($f in Get-ChildItem -LiteralPath $Data -Filter 'patch-*.mpq' -File) {
    if ($allowed -contains $f.Name.ToLower()) { continue }
    $official = $M.Data | Where-Object { $_.Name -ieq $f.Name }
    if ($official) { continue }
    New-Item -ItemType Directory -Force -Path $moved | Out-Null
    $target = Join-Path $moved $f.Name
    if (Test-Path -LiteralPath $target) { $target = Join-Path $moved ("{0}.{1}{2}" -f $f.BaseName, (Get-Date -Format 'yyyyMMddHHmmss'), $f.Extension) }
    Move-Item -LiteralPath $f.FullName -Destination $target
    Say "  moved $($f.Name) to Data\Removed Patches"
    $script:Changed = $true
  }

  # ---- HD patches every player needs: copy from Data\OPTIONAL PATCHES when missing ----
  $opt = Join-Path $Data 'OPTIONAL PATCHES'
  foreach ($p in $M.Standard) {
    if (Test-Path -LiteralPath (Join-Path $Data $p)) { continue }
    if (Test-Path -LiteralPath (Join-Path $opt $p)) {
      Copy-Item -LiteralPath (Join-Path $opt $p) -Destination (Join-Path $Data $p)
      Say "  added $p from OPTIONAL PATCHES"
      $script:Changed = $true
    } else {
      Warn "$p is missing and is not in Data\OPTIONAL PATCHES. Ask Chris for it."
    }
  }

  # ---- how much there is to download, for the window's bar ----
  if ($Report) {
    $total = [int64]0
    foreach ($d in $M.Data) {
      if ($d.Url -eq 'bundled') { continue }
      $dest = Join-Path $Data $d.Name
      if (-not (Test-Path -LiteralPath $dest) -or (Get-Sha256 $dest) -ne $d.Sha256) { $total += $d.Size }
    }
    if ($M.Addons) {
      $have = ''
      if (Test-Path -LiteralPath $AddonSha) { $have = (Get-Content -LiteralPath $AddonSha | Select-Object -First 1) }
      $gone = @($M.Addons.Folders | Where-Object { -not (Test-Path -LiteralPath (Join-Path (Join-Path $WowDir 'Interface\AddOns') $_)) })
      if ($have -ne $M.Addons.Sha256 -or $gone.Count -gt 0) { $total += $M.Addons.Size }
    }
    Tell 'total' $total
  }

  # ---- Tofu patches ----
  foreach ($d in $M.Data) {
    $dest = Join-Path $Data $d.Name
    $have = ''
    if (Test-Path -LiteralPath $dest) { $have = Get-Sha256 $dest }
    if ($have -eq $d.Sha256) { continue }
    if ($d.Url -eq 'bundled' -and -not ($Source -and (Test-Path -LiteralPath (Join-Path $Source $d.Name)))) {
      Warn "$($d.Name) is missing or out of date, and it is too large to download here. Ask Chris for the current client."
      continue
    }
    Say ("  downloading {0} ({1:N0} MB)" -f $d.Name, ($d.Size / 1MB))
    Install-TofuFile $d $dest 'game patches'
    $script:Changed = $true
  }
  Save-Hashes

  # ---- HD hairstyle table: patch-hair-hd.mpq (which WoW does not read under that name) as patch-i.mpq, after Patch-H, only with Patch-H ----
  Sync-HairTable
  Save-Hashes

  # ---- Tofu addon pack: replaces only the folders Tofu manages ----
  if ($M.Addons) {
    $haveSha = ''
    if (Test-Path -LiteralPath $AddonSha) { $haveSha = (Get-Content -LiteralPath $AddonSha | Select-Object -First 1) }
    $addonDir = Join-Path $WowDir 'Interface\AddOns'
    $missing = @($M.Addons.Folders | Where-Object { -not (Test-Path -LiteralPath (Join-Path $addonDir $_)) })
    if ($haveSha -ne $M.Addons.Sha256 -or $missing.Count -gt 0) {
      Say ("  downloading addons ({0:N0} MB)" -f ($M.Addons.Size / 1MB))
      $zip = Join-Path $Temp $M.Addons.Name
      Install-TofuFile $M.Addons $zip 'addons'
      New-Item -ItemType Directory -Force -Path $addonDir | Out-Null
      $old = @()
      if (Test-Path -LiteralPath $AddonFolders) { $old = @(Get-Content -LiteralPath $AddonFolders) }
      foreach ($name in (@($old) + @($M.Addons.Folders) | Sort-Object -Unique)) {
        if (-not $name -or $name -like 'Blizzard_*' -or $name -match '[\\/:]' -or $name -match '\.\.') { continue }
        $path = Join-Path $addonDir $name
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
      }
      Expand-Archive -LiteralPath $zip -DestinationPath $addonDir -Force
      Remove-Item -LiteralPath $zip -Force
      Set-Content -LiteralPath $AddonFolders -Value $M.Addons.Folders -Encoding UTF8
      Set-Content -LiteralPath $AddonSha -Value $M.Addons.Sha256 -Encoding ASCII
      Say "  installed $($M.Addons.Folders.Count) addon folders"
      $script:Changed = $true
    }
  }

  # ---- addons renamed by Tofu ----
  # Postal is now TofuMail, Sushi Sort is now TofuSort, and TofuSetup is now part of TofuUI (its variables keep their names): delete the old folders and move each old settings file to the new name, never overwriting a new one.
  if ($M.Addons) {
    $renamed = @(@('Postal', 'TofuMail', 'Postal3DB', 'TofuMailDB'), @('SushiSort', 'TofuSort', 'SOCD', 'TofuSortDB'), @('TofuSetup', 'TofuUI', 'TofuSetupDB', 'TofuSetupDB'))
    foreach ($r in $renamed) {
      if ($M.Addons.Folders -notcontains $r[1]) { continue }
      try {
        $oldDir = Join-Path $WowDir ('Interface\AddOns\' + $r[0])
        if (Test-Path -LiteralPath $oldDir) { Remove-Item -LiteralPath $oldDir -Recurse -Force }
        $accounts = Join-Path $WowDir 'WTF\Account'
        if (-not (Test-Path -LiteralPath $accounts)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $accounts -Recurse -File -Filter ($r[0] + '.lua') | Where-Object { $_.Directory.Name -eq 'SavedVariables' })) {
          $new = Join-Path $f.DirectoryName ($r[1] + '.lua')
          if (Test-Path -LiteralPath $new) { continue }
          $utf8 = New-Object System.Text.UTF8Encoding($false)
          $text = [IO.File]::ReadAllText($f.FullName, $utf8)
          $text = [regex]::Replace($text, '(?m)^' + $r[2] + '(?= = )', $r[3])
          [IO.File]::WriteAllText("$new.part", $text, $utf8)
          Move-Item -LiteralPath "$new.part" -Destination $new
          Remove-Item -LiteralPath $f.FullName -Force
        }
      } catch { Warn "could not move the $($r[0]) settings to $($r[1]): $($_.Exception.Message)" }
    }
  }

  # ---- retired addons ----
  # Addons on the manifest's retired line leave this client for good: their folder (also one an older launcher moved to Interface\Removed AddOns) and their settings files are deleted.
  $accounts = Join-Path $WowDir 'WTF\Account'
  $settings = @()
  if ($M.Retired.Count -gt 0 -and (Test-Path -LiteralPath $accounts)) { $settings = @(Get-ChildItem -LiteralPath $accounts -Recurse -File | Where-Object { $_.Directory.Name -eq 'SavedVariables' }) }
  # Tofu UI takes over Jamba's guild bank gold amounts: Jamba-Trade's settings are added to Tofu UI's file, which reads them at the next login and does not save them again.
  $keep = @()
  if ($M.Addons -and $M.Retired -contains 'Jamba-Trade') {
    foreach ($f in @($settings | Where-Object { $_.Name -eq 'Jamba-Trade.lua' })) {
      try {
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [IO.File]::AppendAllText((Join-Path $f.DirectoryName 'TofuUI.lua'), "`r`n" + [IO.File]::ReadAllText($f.FullName, $utf8), $utf8)
      } catch {
        $keep += $f.FullName
        Warn "could not take over the guild bank gold amounts from Jamba: $($_.Exception.Message)"
      }
    }
  }
  $removed = Join-Path $WowDir 'Interface\Removed AddOns'
  foreach ($name in $M.Retired) {
    if ($name -like 'Blizzard_*' -or $name -match '[\\/:*?\[\]]' -or $name -match '\.\.') { continue }
    if ($M.Addons -and $M.Addons.Folders -contains $name) { continue }
    try {
      $paths = @((Join-Path $WowDir ('Interface\AddOns\' + $name)))
      if (Test-Path -LiteralPath $removed) { $paths += @(Get-ChildItem -LiteralPath $removed -Directory | Where-Object { $_.Name -eq $name -or $_.Name -match ('^' + [regex]::Escape($name) + '\.\d{14}$') } | ForEach-Object { $_.FullName }) }
      $gone = $false
      foreach ($path in $paths) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        Remove-Item -LiteralPath $path -Recurse -Force
        $gone = $true
      }
      foreach ($f in @($settings | Where-Object { ($_.Name -eq "$name.lua" -or $_.Name -eq "$name.lua.bak") -and $keep -notcontains $_.FullName })) { Remove-Item -LiteralPath $f.FullName -Force }
      if ($gone) {
        Say "  deleted the retired addon $name"
        $script:Changed = $true
      }
    } catch { Warn "could not delete the retired addon ${name}: $($_.Exception.Message)" }
  }
  if ((Test-Path -LiteralPath $removed) -and @(Get-ChildItem -LiteralPath $removed -Force).Count -eq 0) { Remove-Item -LiteralPath $removed -Force }

  # ---- client ID ----
  # Writes a small addon holding a hash of the machine ID and this folder, so patch notes show once per client rather than once per account.
  try {
    $machine = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid).MachineGuid
    $sha = [Security.Cryptography.SHA1]::Create()
    $clientId = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$machine|$($WowDir.ToLower())"))).Replace('-', '').ToLower()
    $idDir = Join-Path $WowDir 'Interface\AddOns\TofuClientId'
    New-Item -ItemType Directory -Force -Path $idDir | Out-Null
    Set-Content -LiteralPath (Join-Path $idDir 'TofuClientId.toc') -Value @('## Interface: 30300', '## Title: Tofu Client ID', '## Notes: Lets patch notes show once per PC. Written by the Tofu launcher.', 'TofuClientId.lua') -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $idDir 'TofuClientId.lua') -Value "TOFU_CLIENT_ID = `"$clientId`"" -Encoding ASCII
  } catch {
    Say "  note: could not write the client ID ($($_.Exception.Message)), so patch notes may pop up once per account."
  }

  # ---- realmlist ----
  if ($M.Realmlist) {
    $want = "set realmlist $($M.Realmlist)"
    $files = @(Get-ChildItem -LiteralPath $Data -Directory | ForEach-Object { Join-Path $_.FullName 'realmlist.wtf' } | Where-Object { Test-Path -LiteralPath $_ })
    if ($files.Count -eq 0) { Warn 'Could not find realmlist.wtf in any Data language folder.' }
    foreach ($r in $files) {
      $now = (Get-Content -LiteralPath $r -Raw)
      if ($now -eq $null -or $now.Trim() -ne $want) {
        Set-Content -LiteralPath $r -Value $want -Encoding ASCII
        Say "  set the realmlist to $($M.Realmlist)"
      }
    }
  }

  # ---- Wow.exe name check ----
  # The stock 3.3.5a client (build 12340) rejects digits, three letters in a row, and reserved names in character names (ValidateName); make that function return CHAR_NAME_SUCCESS so the server decides, as mod-two-names does.
  $exe = Join-Path $WowDir 'Wow.exe'
  $nameOff = 0x2B0390
  $nameStock = [byte[]](0x55, 0x8B, 0xEC, 0x8B, 0x45, 0x08)
  $namePatched = [byte[]](0xB8, 0x57, 0x00, 0x00, 0x00, 0xC3)
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = [byte[]]::new(6)
    if ($bytes.Length -ge $nameOff + 6) { [Array]::Copy($bytes, $nameOff, $now, 0, 6) }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ([Linq.Enumerable]::SequenceEqual($now, $namePatched)) {
      # already patched
    } elseif (-not [Linq.Enumerable]::SequenceEqual($now, $nameStock) -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so its name check was left alone (character names may be limited to letters).'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $nameOff; $fs.Write($namePatched, 0, 6) } finally { $fs.Close() }
      Say '  allowed numbers, repeated letters, and more in character names (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to allow numbers in character names ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe raid level check ----
  # The stock client will not convert a group to a raid below level 10 (Script_ConvertToRaid); lower its limit to 1 and let Group.Raid.LevelRestriction in worldserver.conf decide. The TofuRaidFix addon handles the matching UI button.
  $raidOff = 0x173E59
  $raidStock = [byte[]](0x83, 0xB9, 0xC0, 0x00, 0x00, 0x00, 0x0A, 0x7C, 0x3E)
  $raidPatched = [byte[]](0x83, 0xB9, 0xC0, 0x00, 0x00, 0x00, 0x01, 0x7C, 0x3E)
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = [byte[]]::new(9)
    if ($bytes.Length -ge $raidOff + 9) { [Array]::Copy($bytes, $raidOff, $now, 0, 9) }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ([Linq.Enumerable]::SequenceEqual($now, $raidPatched)) {
      # already patched
    } elseif (-not [Linq.Enumerable]::SequenceEqual($now, $raidStock) -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so its raid level check was left alone (raid groups may need level 10).'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $raidOff; $fs.Write($raidPatched, 0, 9) } finally { $fs.Close() }
      Say '  allowed players below level 10 to convert a group to a raid (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to allow low-level raid groups ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe memory limit (Large Address Aware) ----
  # Set the Large Address Aware bit (0x0020) in the PE header's Characteristics field so the 32-bit client gets 4 GB of address space instead of 2 GB and stops running out of memory with HD models and addons.
  $laaOff = 0x126
  $laaStock = [byte[]](0x03, 0x01)
  $laaPatched = [byte[]](0x23, 0x01)
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = [byte[]]::new(2)
    $isPE = $bytes.Length -ge 0x128 -and [BitConverter]::ToInt32($bytes, 0x3C) -eq 0x110
    if ($isPE) { [Array]::Copy($bytes, $laaOff, $now, 0, 2) }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ($isPE -and [Linq.Enumerable]::SequenceEqual($now, $laaPatched)) {
      # already patched
    } elseif (-not $isPE -or -not [Linq.Enumerable]::SequenceEqual($now, $laaStock) -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so its memory limit was left alone (it may crash when it runs out of memory).'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $laaOff; $fs.Write($laaPatched, 0, 2) } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      if ($check[$laaOff] -ne 0x23 -or $check[$laaOff + 1] -ne 0x01) { throw 'the new bytes did not stick' }
      Say '  let WoW use up to 4 GB of memory, so it runs out of memory less often (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to use more memory ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe inspecting enemy players ----
  # The stock client will not inspect a player you can attack (CanInspect and NotifyInspect); remove the two jumps that give up. The server side is mod-forever-journal and the Journal addon adds Inspect to the menu.
  $inspectAt = @(0x11F85D, 0x121BA8)
  $inspectStock = @('84C0754D8B16', '84C0754F8B17')
  $inspectPatched = @('84C090908B16', '84C090908B17')
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = @('', '')
    foreach ($i in 0, 1) { if ($bytes.Length -ge $inspectAt[$i] + 6) { $now[$i] = [BitConverter]::ToString($bytes, $inspectAt[$i], 6).Replace('-', '') } }
    $known = ($now[0] -eq $inspectStock[0] -or $now[0] -eq $inspectPatched[0]) -and ($now[1] -eq $inspectStock[1] -or $now[1] -eq $inspectPatched[1])
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ($now[0] -eq $inspectPatched[0] -and $now[1] -eq $inspectPatched[1]) {
      # already patched
    } elseif (-not $known -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so its inspect check was left alone (enemy players cannot be inspected).'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { foreach ($at in $inspectAt) { $fs.Position = $at + 2; $fs.Write([byte[]](0x90, 0x90), 0, 2) } } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      foreach ($i in 0, 1) { if ([BitConverter]::ToString($check, $inspectAt[$i], 6).Replace('-', '') -ne $inspectPatched[$i]) { throw 'the new bytes did not stick' } }
      Say '  allowed inspecting enemy players (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to inspect enemy players ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe tilting models ----
  # A model frame only turns its model about the vertical axis. The end of the function that places it (0x95FC1C) now runs 76 bytes put in the zeros after the program code (0x9DE3B3): every whole turn in the frame's facing tilts the model by 0.01 radian towards the viewer. An ordinary facing holds no whole turn and shows as before. Used by the Journal's model viewer (ModelView.lua).
  $tiltAt = @(0x5DD7B3, 0x55F01C)
  $tiltStock = @(('00' * 76), '5E8BE55DC3')
  $tiltPatched = @('8B8EA0020000D98628030000D9EBD8C0DEF9D9FCD80DA8B29E00D9FB81C1B40000006A035AD901D94108D9C1D8CBD9C1D8CDDEC1D919D8CAD9C9D8CBDEE9D9590883C1104A75DE0F775EC9C3', 'E992E70700')
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = @('', '')
    foreach ($i in 0, 1) { $n = $tiltStock[$i].Length / 2; if ($bytes.Length -ge $tiltAt[$i] + $n) { $now[$i] = [BitConverter]::ToString($bytes, $tiltAt[$i], $n).Replace('-', '') } }
    $known = ($now[0] -eq $tiltStock[0] -or $now[0] -eq $tiltPatched[0]) -and $now[1] -eq $tiltStock[1]
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ($now[0] -eq $tiltPatched[0] -and $now[1] -eq $tiltPatched[1]) {
      # already patched
    } elseif (-not $known -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so models in the Journal turn but do not tilt.'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try {
        # The new code first, then the jump to it.
        foreach ($i in 0, 1) {
          $new = [byte[]]@(for ($k = 0; $k -lt $tiltPatched[$i].Length; $k += 2) { [Convert]::ToByte($tiltPatched[$i].Substring($k, 2), 16) })
          $fs.Position = $tiltAt[$i]; $fs.Write($new, 0, $new.Length)
        }
      } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      foreach ($i in 0, 1) { if ([BitConverter]::ToString($check, $tiltAt[$i], $tiltPatched[$i].Length / 2).Replace('-', '') -ne $tiltPatched[$i]) { throw 'the new bytes did not stick' } }
      Say '  let models in the Journal tilt up and down (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to tilt models ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe guild vault from a menu ----
  # The game opens the guild bank only for a guild vault that the player right-clicks; no server message does it. The handler of SMSG_GAMEOBJECT_CUSTOM_ANIM (0x70BECC to 0x70BEEF, with its padding) ignores animations above 3. Now animation 4 runs what a right-click on that object's guild vault runs (0x6D23C0); the next step lets the object be a creature, so mod-tofu-exchange can open the window from Tilly Coinwhistle's menu. Every other animation is handled as before.
  $vaultAt = 0x30B2CC
  $vaultStock = '74108B4DFC83F9047308518BC8E802FFFFFFB8010000008BE55DC3CCCCCCCCCCCCCCCCCC'
  $vaultPatched = '74128B4DFC83F904770A740D518BC8E800FFFFFF33C040C9C38D45F450E8D264FCFFEBF0'
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = ''
    if ($bytes.Length -ge $vaultAt + 36) { $now = [BitConverter]::ToString($bytes, $vaultAt, 36).Replace('-', '') }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ($now -eq $vaultPatched) {
      # already patched
    } elseif ($now -ne $vaultStock -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so a guild vault called from a menu has to be clicked.'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $new = [byte[]]@(for ($k = 0; $k -lt $vaultPatched.Length; $k += 2) { [Convert]::ToByte($vaultPatched.Substring($k, 2), 16) })
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $vaultAt; $fs.Write($new, 0, $new.Length) } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      if ([BitConverter]::ToString($check, $vaultAt, 36).Replace('-', '') -ne $vaultPatched) { throw 'the new bytes did not stick' }
      Say '  let a menu open the guild bank (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to open the guild bank from a menu ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe guild bank from an NPC ----
  # The handler above looks up the animation's object with a type mask of gameobjects only (push 0x20 at 0x70BEBD). With 0x28 it finds units too, so animation 4 sent for a creature opens the guild bank with that creature as the banker. It is one byte, on top of the step above; the client already opens a guild bank from an NPC flagged as a guild banker.
  $bankerAt = 0x30B2BD
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = ''
    if ($bytes.Length -ge $vaultAt + 36) { $now = [BitConverter]::ToString($bytes, $bankerAt, 2).Replace('-', '') }
    if ($now -eq '6A20' -and [BitConverter]::ToString($bytes, $vaultAt, 36).Replace('-', '') -eq $vaultPatched) {
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $bankerAt + 1; $fs.WriteByte(0x28) } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      if ([BitConverter]::ToString($check, $bankerAt, 2).Replace('-', '') -ne '6A28') { throw 'the new byte did not stick' }
      Say '  let an NPC open the guild bank (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe to open the guild bank from an NPC ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe flying mounts ----
  # A flying mount plays its swimming animations while it is in the air (hovering, flying ahead or back, and strafing), which stock mounts are made for and most retail mounts are not: they paddle. Where the client picks the mount's animation (0x738AF9), it now runs 67 bytes put over a function that nothing calls (0x8C51C5) and 42 over the rest of the name check turned off above (0x6B0F96). A model under Creature\RetailLibrary that flies and does not swim plays the first animation it has of a list (the 40 bytes at 0xAB5700, in the empty end of the read-only data): FlyStand (229) to hover; FlyRun (234), Fly (135), or FlyWalk (233) to fly ahead and back; FlyRunLeft (322) and FlyRunRight (321), or FlyRun, to strafe. Every other model, and swimming, stays as before. The version of 2026-12-27, which only had flying ahead, is brought up to date.
  $flyAt = @(0x6B3F00, 0x2B0396, 0x4C45C5, 0x337EF9)
  $flyStock = @('00000000000000000000000000000000000000000000000000000000000000000000000000000000', '8B0D9CDEC5006A006A016A016A016A015051E8E30E130083C41C83C0575DC3CCCCCCCCCCCCCCCCCCCCCC', 'CCCCCCCCCCCCCCCCCCCCCC558BEC8B4D0885C97505B9FF149E008B450C85C07505B8FF149E00518B4D1068A444A9006A016A0051506800001085E8BCD8EAFF83C41C5D', 'E8F2EBFDFF')
  $flyOld = @('00000000000000000000000000000000000000000000000000000000000000000000000000000000', 'BEEA87E90089F025FF0000000F84594221005057E8514E170085C07505C1EE08EBE3960FB6C0C20800CC', '807C24042A75358B93CC070000C1EA1583E21180FA107524F6401001741E8B502C8B7A4581CF2020202081FF726574618BBA500100000F8495BDDEFF89D9E9E824E5FF', 'E8C7C61800')
  $flyPatched = @('E500000000000000EA008700E90000004201EA00000000004101EA0000000000EA008700E9000000', '8D34F50057AB000FB70685C00F845B4221005057E8514E170089D985C0750583C602EBE30FB706C20800', '8B74240483EE2983FE0477328B93CC070000C1EA167227F6C2087422F6401001741C8B502C8B42450D202020203D726574618BBA500100000F8493BDDEFFE9E824E5FF', 'E8C7C61800')
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $known = $bytes.Length -ge $nameOff + 6 -and [BitConverter]::ToString($bytes, $nameOff, 6).Replace('-', '') -eq 'B857000000C3'
    $left = 0
    foreach ($i in 0, 1, 2, 3) {
      $n = $flyStock[$i].Length / 2
      $now = ''
      if ($bytes.Length -ge $flyAt[$i] + $n) { $now = [BitConverter]::ToString($bytes, $flyAt[$i], $n).Replace('-', '') }
      if ($now -ne $flyPatched[$i]) { $left++; if ($now -ne $flyStock[$i] -and $now -ne $flyOld[$i]) { $known = $false } }
    }
    if (-not $known) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so some flying mounts swim in the air.'
    } elseif ($left -gt 0) {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try {
        # The new code first, then the call to it.
        foreach ($i in 0, 1, 2, 3) {
          $new = [byte[]]@(for ($k = 0; $k -lt $flyPatched[$i].Length; $k += 2) { [Convert]::ToByte($flyPatched[$i].Substring($k, 2), 16) })
          $fs.Position = $flyAt[$i]; $fs.Write($new, 0, $new.Length)
        }
      } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      foreach ($i in 0, 1, 2, 3) { if ([BitConverter]::ToString($check, $flyAt[$i], $flyPatched[$i].Length / 2).Replace('-', '') -ne $flyPatched[$i]) { throw 'the new bytes did not stick' } }
      Say '  let retail flying mounts hover, fly, and strafe instead of swim in the air (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe for flying mounts ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe flying skills ----
  # The stock client refuses a flying mount or flight form in Northrend by itself when Cold Weather Flying is missing, so the server never gets to say which skill it is, and it knows no such rule for the old world. The check of a cast (0x73A40D) now asks only whether the area allows flying and leaves the skill to the server, which names it (module mod-fly-in-old-world, texts in Tofu UI). The check itself (0x7261B0, 78 bytes) also asks for Homeland Flying (900100) in Eastern Kingdoms and Kalimdor, so gray buttons and [flyable] macros are right there too.
  $skillAt = @(0x3255B0, 0x33980D)
  $skillStock = @('558BEC568BF1E81540DFFF84C0750732C05E5DC204008B46088B4808C1E904F6C1017423807D0800741D813D8C08BD003B020000751168B5D30000E8C063E1FF83C40484C074C8B0015E5DC20400', 'F6D02401')
  $skillPatched = @('568BF1E81840DFFF84C074378B4608F6400810742C807C2408007425A18C08BD003D3B020000740C83F80177146804BC0D00EB0568B5D30000E8C263E1FF59EB02B0015EC20400CCCCCCCCCCCCCC', '32C09090')
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $known = $true
    $left = 0
    foreach ($i in 0, 1) {
      $n = $skillStock[$i].Length / 2
      $now = ''
      if ($bytes.Length -ge $skillAt[$i] + $n) { $now = [BitConverter]::ToString($bytes, $skillAt[$i], $n).Replace('-', '') }
      if ($now -ne $skillPatched[$i]) { $left++; if ($now -ne $skillStock[$i]) { $known = $false } }
    }
    if (-not $known) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so it does not say which flying skill is missing.'
    } elseif ($left -gt 0) {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try {
        foreach ($i in 0, 1) {
          $new = [byte[]]@(for ($k = 0; $k -lt $skillPatched[$i].Length; $k += 2) { [Convert]::ToByte($skillPatched[$i].Substring($k, 2), 16) })
          $fs.Position = $skillAt[$i]; $fs.Write($new, 0, $new.Length)
        }
      } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      foreach ($i in 0, 1) { if ([BitConverter]::ToString($check, $skillAt[$i], $skillPatched[$i].Length / 2).Replace('-', '') -ne $skillPatched[$i]) { throw 'the new bytes did not stick' } }
      Say '  let the server name the flying skill you miss (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe for the flying skills ($($_.Exception.Message)). Everything else works."
  }

  # ---- Wow.exe names of riders ----
  # The client writes a name larger on a unit over 4 yards tall, and it measures a rider by the rider's own height times the scale of the mount, so a mount whose model is small and drawn large (Malevolent Drone, 3.5) gives a huge name. The function that works out the size of a name (0x7E5420, 176 bytes with its filler) now divides the mount's scale (unit + 0x990) out again while the unit is mounted (unit + 0x98C). Tall creatures keep their large names.
  $riderAt = 0x3E4820
  $riderStock = '558BEC83EC18568B75088B46088B4808C1E903F6C10174098BCEE89126F3FFEB648B8EB400000085C974486A006A00E8ACFA030085C0743B8B8EB40000006A12E86B1F040085C0742A8BB6B4000000576A128D55F4528BCEE8B3BE04008D78088D45E8508BCEE805D3CFFFD907D860085FEB12D986AC000000D88E98000000D80D503AA300D9052C8D9E005ED8D9DFE0F6C4057A10D80DE48C9E00D80D181BA4008BE55DC3DDD8D9E88BE55DC3CCCCCC'
  $riderPatched = '5589E583EC18568B75088B4608F6400808741889F1E89626F3FF83BE8C09000000746CD8B690090000EB648B8EB400000085C974486A006A00E8A2FA030085C0743B8B8EB40000006A12E8611F040085C0742A8BB6B4000000576A128D55F45289F1E8A9BE04008D78088D45E85089F1E8FBD2CFFFD907D860085FEB12D986AC000000D88E98000000D80D503AA300D9052C8D9E005ED8D9DFE0F6C4057A08D80DDC41A900EB04DDD8D9E889EC5DC3CC'
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $n = $riderStock.Length / 2
    $now = ''
    if ($bytes.Length -ge $riderAt + $n) { $now = [BitConverter]::ToString($bytes, $riderAt, $n).Replace('-', '') }
    if ($now -ne $riderStock -and $now -ne $riderPatched) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so names stay large on some mounts.'
    } elseif ($now -eq $riderStock) {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $new = [byte[]]@(for ($k = 0; $k -lt $riderPatched.Length; $k += 2) { [Convert]::ToByte($riderPatched.Substring($k, 2), 16) })
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $riderAt; $fs.Write($new, 0, $new.Length) } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      if ([BitConverter]::ToString($check, $riderAt, $n).Replace('-', '') -ne $riderPatched) { throw 'the new bytes did not stick' }
      Say '  let names keep their size on every mount (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe for the names of riders ($($_.Exception.Message)). Everything else works."
  }

  # ---- the login screen ----
  # The stock client closes with "Your login interface files are corrupt" when a login screen file is changed. The first part takes the "signature is valid" branch for those files only; the checks of the in-game interface and of addons stay on.
  # Data\patch-login.mpq (which WoW does not read under that name) goes to Data\enUS as patch-enUS-T.MPQ only when Wow.exe is patched, and the copy is taken away when it is not. patch-enUS-U.MPQ is the private file with the signup link from the client zip; it is never touched here.
  $loginOff = 0xD9BDD
  $loginStock = 'E8FEBD330083C41483F8037734FF2485B4A94D00'
  $loginPatched = 'E8FEBD330083C414EB4E909090FF2485B4A94D00'
  $loginReady = $false
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $now = ''
    if ($bytes.Length -ge $loginOff + 20) { $now = [BitConverter]::ToString($bytes, $loginOff, 20).Replace('-', '') }
    $ver = (Get-Item -LiteralPath $exe).VersionInfo
    if ($now -eq $loginPatched) {
      $loginReady = $true
    } elseif ($now -ne $loginStock -or ($ver.FileMajorPart -eq 3 -and $ver.FilePrivatePart -ne 12340)) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so it keeps the original login screen.'
    } else {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try { $fs.Position = $loginOff + 8; $fs.Write([byte[]](0xEB, 0x4E, 0x90, 0x90, 0x90), 0, 5) } finally { $fs.Close() }
      if ([BitConverter]::ToString([IO.File]::ReadAllBytes($exe), $loginOff, 20).Replace('-', '') -ne $loginPatched) { throw 'the new bytes did not stick' }
      $loginReady = $true
      Say '  allowed the Tofu login screen (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe for the Tofu login screen ($($_.Exception.Message)). Everything else works."
  }
  # ---- Wow.exe running mounts ----
  # A mount's run plays at the rider's speed divided by the speed the model gives for it times its display scale, so mounts drawn small move their legs several times too fast. Where the client takes the model's speed (0x7388F3), a mount under Creature\RetailLibrary in a fast run (Sprint, asked for above 11 yards a second) now counts with at least 9.03 yards a second (the number at 0x8C5208), a stock horse's, so its legs move at a stock horse's pace. The code (0x4DA7F1 and 0x4D0EA1) lies in what the login screen change above skips and in filler between two functions, so it needs that change. Stock mounts and slow ones run as before. The version of 2026-12-27 counted with 11.7, which looked like gliding, and is brought up to date.
  $runAt = @(0x4C4608, 0xD02A1, 0xD9BF1, 0x337CF3)
  $runStock = @('E9ED93B4', 'CCCCCCCCCCCCCCCCCCCCCCCCCC', '6804439F006A018D4DE851EB1868E4429F006A018D55E852EB0B68C4429F006A018D45E850E8451BFAFF83C40C', 'D9859CFEFFFF')
  $runOld = @('33333B41', 'D90508528C00DBF1DAC1DDD9C3', 'D9859CFEFFFF89F03C8F75378B838C09000085C0742D8B402C8B40450D202020203D726574610F848466FFFFC3', 'E8F91EDAFF90')
  $runPatched = @('E17A1041', 'D90508528C00DBF1DAC1DDD9C3', 'D9859CFEFFFF89F03C8F75378B838C09000085C0742D8B402C8B40450D202020203D726574610F848466FFFFC3', 'E8F91EDAFF90')
  try {
    $bytes = [IO.File]::ReadAllBytes($exe)
    $known = $loginReady
    $left = 0
    foreach ($i in 0, 1, 2, 3) {
      $n = $runStock[$i].Length / 2
      $now = ''
      if ($bytes.Length -ge $runAt[$i] + $n) { $now = [BitConverter]::ToString($bytes, $runAt[$i], $n).Replace('-', '') }
      if ($now -ne $runPatched[$i]) { $left++; if ($now -ne $runStock[$i] -and $now -ne $runOld[$i]) { $known = $false } }
    }
    if (-not $known) {
      Say '  note: this Wow.exe is not the standard 3.3.5a build, so some mounts run with very fast legs.'
    } elseif ($left -gt 0) {
      $orig = Join-Path $Tofu 'Wow.exe.original'
      if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $exe -Destination $orig }
      $fs = [IO.File]::Open($exe, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try {
        # The new code first, then the call to it.
        foreach ($i in 0, 1, 2, 3) {
          $new = [byte[]]@(for ($k = 0; $k -lt $runPatched[$i].Length; $k += 2) { [Convert]::ToByte($runPatched[$i].Substring($k, 2), 16) })
          $fs.Position = $runAt[$i]; $fs.Write($new, 0, $new.Length)
        }
      } finally { $fs.Close() }
      $check = [IO.File]::ReadAllBytes($exe)
      foreach ($i in 0, 1, 2, 3) { if ([BitConverter]::ToString($check, $runAt[$i], $runPatched[$i].Length / 2).Replace('-', '') -ne $runPatched[$i]) { throw 'the new bytes did not stick' } }
      Say '  let retail mounts run at a stock horse''s pace (Wow.exe updated; the original is in Tofu\Wow.exe.original)'
      $script:Changed = $true
    }
  } catch {
    Warn "Could not update Wow.exe for running mounts ($($_.Exception.Message)). Everything else works."
  }

  $locale = Join-Path $Data 'enUS'
  $loginTo = Join-Path $locale 'patch-enUS-T.MPQ'
  $notesTo = Join-Path $locale 'patch-enUS-V.MPQ'
  try {
    $login = $M.Data | Where-Object { $_.Name -eq 'patch-login.mpq' }
    $loginFrom = Join-Path $Data 'patch-login.mpq'
    if ($loginReady -and $login -and (Test-Path -LiteralPath $locale) -and (Test-Path -LiteralPath $loginFrom)) {
      if (-not (Test-Path -LiteralPath $loginTo) -or (Get-Sha256 $loginTo) -ne $login.Sha256) {
        Copy-Item -LiteralPath $loginFrom -Destination "$loginTo.part" -Force
        Move-Item -LiteralPath "$loginTo.part" -Destination $loginTo -Force
        Say '  installed the Tofu login screen'
        $script:Changed = $true
      }
      Save-Hashes
    } else {
      foreach ($f in $loginTo, $notesTo) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
    }
  } catch {
    Warn "Could not install the Tofu login screen ($($_.Exception.Message)). Everything else works."
  }

  # ---- the patch notes on the login screen ----
  # Writes the signed notes.txt of the "news" release into patch-enUS-V.MPQ: a fixed head, the notes as Lua padded with spaces to 65,536 bytes, and a fixed tail (client-patches/tools/build_login.py in the internal repo makes the two ends). When the notes cannot be read, the last ones stay.
  if (-not $Source -and (Test-Path -LiteralPath $loginTo)) {
    try {
      $notesFrom = Join-Path $Temp 'news-notes.txt'
      if (Test-Path -LiteralPath $notesFrom) { Remove-Item -LiteralPath $notesFrom -Force }
      if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe -L --fail --silent --connect-timeout 5 --max-time 15 -o $notesFrom $NotesUrl
        if ($LASTEXITCODE -ne 0) { throw "curl exit code $LASTEXITCODE" }
      } else {
        Invoke-WebRequest -Uri $NotesUrl -OutFile $notesFrom -UseBasicParsing -TimeoutSec 15
      }
      $latin = [Text.Encoding]::GetEncoding(28591)
      $text = $latin.GetString([IO.File]::ReadAllBytes($notesFrom))
      $at = $text.LastIndexOf("`nsig`t")
      if ($at -lt 0 -or -not $text.StartsWith("tofu-notes 1`n")) { throw 'not a notes file' }
      [IO.File]::WriteAllBytes("$notesFrom.text", $latin.GetBytes($text.Substring(0, $at + 1)))
      [IO.File]::WriteAllBytes("$notesFrom.sig", [Convert]::FromBase64String($text.Substring($at + 5).Trim()))
      if (-not (Test-Signature "$notesFrom.text" "$notesFrom.sig")) { throw 'the signature is wrong' }
      $notes = $text.Substring(13, $at + 1 - 13)
      if ($notes.Length -gt 60000) { $notes = $notes.Substring(0, $notes.LastIndexOf("`n", 59999) + 1) }
      if ($notes.Contains(']==]')) { throw 'the text would end the Lua string' }
      $lua = ("TOFU_NOTES = [==[`n" + $notes + "]==]`n").PadRight(65536)
      $mpq = [Convert]::FromBase64String('TVBRGiAAAABhAQEAAAADAEEAAQBBAQEAEAAAAAIAAAA=') + $latin.GetBytes($lua) + [Convert]::FromBase64String('SW50ZXJmYWNlXEdsdWVYTUxcVG9mdU5vdGVzLmx1YQ0KMzDDeSjZMpi8c2+fsohO6ReiBITEQL/KY797mAznGX4tq7NJ/ymgqwRtAhhRaXbekPkXI9lmPVyaJEfsDNGioLH1Wa2eB78efWF0bGbMJtHqzLUcXVAxybkBUBEt3Sl1MONuW3mEcZ869v6VrNZUgVGvTKQ+9Qj0HQP86gaioiBnxVM9eYtDE779EXRLEXi8JSbUwxobh3KEsesF8sjql68bGWNc7WKM+/6UjqQZWzfFMBsrl2L4uZy4YfHpJ7/jKIt40XErsNYyfBK1pBvZgkmTWdY2WLJnFcXR0/6iMCRf5aGycapVMrb7Z3VDzo3owvwbcEvQwUlMvFiK/l7nAKtnSD2h0wnK07o3+MlxVenAkgW43Qs7n61SpWurPfvo')
      [IO.File]::WriteAllBytes("$notesTo.part", [byte[]]$mpq)
      Move-Item -LiteralPath "$notesTo.part" -Destination $notesTo -Force
    } catch {
      Say "  note: the login screen keeps its last patch notes ($($_.Exception.Message))."
    }
  }

  # ---- shortcut ----
  # "Tofu Worldview" in the WoW folder, with the icon of this Wow.exe. A shortcut holds full paths, so it is written again when the folder has moved. Not on the publishing host's install (-Source).
  if (-not $Source) {
    try {
      $target = Join-Path $PSHOME 'powershell.exe'
      $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $Tofu $Me) + '" -Launch -Shortcut'
      $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $WowDir 'Tofu Worldview.lnk'))
      if ($link.TargetPath -ne $target -or $link.Arguments -ne $arguments) {
        $link.TargetPath = $target
        $link.Arguments = $arguments
        $link.WorkingDirectory = $WowDir
        $link.IconLocation = "$exe,0"
        $link.Description = 'Update Tofu Worldview and play'
        $link.WindowStyle = 7
        $link.Save()
        Say '  made the Tofu Worldview shortcut in the WoW folder'
      }
    } catch { Say "  note: could not make the Tofu Worldview shortcut ($($_.Exception.Message))." }
  }

  # ---- clean up ----
  $legacy = Join-Path $WowDir 'Tofu Patches'
  if (Test-Path -LiteralPath $legacy) { Remove-Item -LiteralPath $legacy -Recurse -Force; Say '  removed the old Tofu Patches folder' }
  # Cache holds item, creature, and quest data from the server; clear it on a new release so server-side changes show.
  $cache = Join-Path $WowDir 'Cache'
  $versionFile = Join-Path $Tofu 'version.txt'
  $oldVersion = ''
  if (Test-Path -LiteralPath $versionFile) { $oldVersion = ([string](Get-Content -LiteralPath $versionFile -TotalCount 1)).Trim() }
  if ($oldVersion -ne $M.Version) {
    if (Test-Path -LiteralPath $cache) { Remove-Item -LiteralPath $cache -Recurse -Force; Say '  cleared the Cache folder (new release)' }
  } else {
    Say '  kept the Cache folder (same release)'
  }
  Set-Content -LiteralPath (Join-Path $Data 'Tofu Patch Version.txt') -Value "Tofu Worldview patches, version $($M.Version)" -Encoding ASCII
  Set-Content -LiteralPath (Join-Path $Tofu 'version.txt') -Value $M.Version -Encoding ASCII
} catch {
  Save-Hashes
  Stop-With "Update failed: $($_.Exception.Message). Make sure WoW is closed and you are online, then try again."
}

Tell 'result' 'ready' $M.Version
if ($script:Changed) { Say "Updated to Tofu Worldview $($M.Version)." } else { Say "Up to date ($($M.Version))." }
Start-Wow
exit 0
