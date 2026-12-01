#===========================================================================
#  Shared code for the Watch PC scripts (Watch-Phone-Sync, Watch-Library-Report,
#  Watch-Smoke-Test, Watch-Why-Wont-It-Play). Dot-source it:
#      . (Join-Path $PSScriptRoot 'WatchCommon.ps1')
#  Settings, the source-folder scan, the library check (ffprobe, cached in
#  private\probe-cache.tsv), fixing (ffmpeg), TMDB, json, delivery to the
#  phone or the dry-run folder, menus, sending and the PC staging folder.
#  Videos too long for the phone in one piece are sent in parts (Session 23,
#  region PARTS; the rules are in WatchSafe.ps1).
#  Nothing here ever writes inside a source folder (Assert-SafeTarget).
#===========================================================================
#---------------------------------------------------------------------------
# region  SETTINGS
#---------------------------------------------------------------------------
# Source folders, scanned in this order. Missing ones are skipped. Add a folder here.
$SourceRoots = @('D:\Movies', 'D:\Marvel Entertainment', 'D:\TV')
# Folders that only sort things; never used as a collection or show name
$PlainFolders = @('films', 'movies', 'tv', 'series', 'series & specials', 'specials', 'duology', 'trilogy')
$PhoneRoot  = '/sdcard/Watch'
$PhoneTmp   = '/data/local/tmp/watch-xfer'
$AppPackage = 'com.jordan.watch'
$CapBytes   = 50GB
$AdbPath    = ''          # leave blank to find adb.exe automatically

if ($env:WATCH_SOURCES) { $SourceRoots = @($env:WATCH_SOURCES -split ';' | Where-Object { $_ }) }
if ($env:WATCH_ADB)         { $AdbPath = $env:WATCH_ADB }
$DryRoot = $null
if ($env:WATCH_DRY_RUN) { $DryRoot = Join-Path $env:WATCH_DRY_RUN 'Watch' }

$RepoRoot = Split-Path -Parent $PSScriptRoot
$LogDir   = Join-Path $RepoRoot 'logs'
$Stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$TmdbKeyFile = Join-Path $RepoRoot 'private\tmdb-key.txt'
$TmdbCache   = Join-Path $RepoRoot 'private\tmdb-cache'
$ScanCache   = Join-Path $RepoRoot 'private\scan-cache'
$ProbeCacheFile = Join-Path $RepoRoot 'private\probe-cache.tsv'
$SpeedFile   = Join-Path $RepoRoot 'private\encode-speed.json'
if ($env:WATCH_PROBE_CACHE) { $ProbeCacheFile = $env:WATCH_PROBE_CACHE }
# PC staging folder for pre-converted titles (Watch-Phone-Sync option 6)
$StageRoot   = 'D:\Watch-Staging'
if ($env:WATCH_STAGING) { $StageRoot = $env:WATCH_STAGING }
$ProbeWorkers = 4          # ffprobe runs at once while checking many files
$BackupRoot  = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Watch-Backups'
if ($env:WATCH_BACKUP_DIR) { $BackupRoot = $env:WATCH_BACKUP_DIR }
$WorkDir  = Join-Path ([IO.Path]::GetTempPath()) "watch-$Stamp"

$YouTubeLibraryName = 'YouTube'   # the library name of YouTube videos in shared lists
$VideoExts   = @('.mp4', '.m4v', '.mkv', '.webm', '.mov', '.avi', '.wmv', '.mpg', '.mpeg', '.ts', '.flv')
. (Join-Path $PSScriptRoot 'WatchSafe.ps1')     # the Watch-safe rules (CLAUDE.md section 8)
. (Join-Path $PSScriptRoot 'LibraryRules.ps1')  # report, staging, smoke test, why-won't-it-play rules
. (Join-Path $PSScriptRoot 'WatchYouTube.ps1')   # YouTube folder rules: names, chapters, subtitles, lookup
. (Join-Path $PSScriptRoot 'CollectionOrder.ps1') # release / story order (scripts\marvel-orders.txt)
. (Join-Path $PSScriptRoot 'ShrinkRules.ps1')     # Watch-Shrink-Video's size and frame-rate maths (Session 22)
# Picture encoder: 'fast' (libx264 veryfast, default) or 'medium' (the old path). Fast falls back
# to medium by itself. WATCH_ENCODER=fast / medium forces one (Session 12).
$Encoder = Get-EncoderChoice $env:WATCH_ENCODER
# Graphics-chip (hardware) encoder: 'auto' (tried first when its 1-second test works, libx264
# as the fallback) or 'off'. WATCH_HW_ENCODER=off turns it off (Session 16).
$HwEncoder = Get-HwEncoderChoice $env:WATCH_HW_ENCODER
$script:HwReady = $null; $script:HwWhy = $null; $script:EncoderSaid = $false; $script:LastPreset = $null
# Bitrates for the smaller qualities (picture + sound, kbit/s)
$Qualities = @{
    'Original' = $null
    '1080p'    = @{ Height = 1080; VideoK = 3850; AudioK = 160 }
    '720p'     = @{ Height = 720;  VideoK = 1850; AudioK = 128 }
}

$script:Adb = $null
$script:Serial = $null
$script:Ffmpeg = $null
$script:Ffprobe = $null
#endregion

#---------------------------------------------------------------------------
# region  SMALL HELPERS  (the same as Listen's scripts)
#---------------------------------------------------------------------------
function Write-Title($text) {
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
    Write-Host ("  " + $text) -ForegroundColor Cyan
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
}
function Write-Step($text)  { Write-Host ''; Write-Host ">> $text" -ForegroundColor Cyan }
function Write-Note($text)  { Write-Host $text -ForegroundColor DarkGray }
function Write-Good($text)  { Write-Host $text -ForegroundColor Green }
function Write-Warn2($text) { Write-Host $text -ForegroundColor Yellow }
function Write-Bad($text)   { Write-Host $text -ForegroundColor Red }

function Read-YesNo($prompt) {
    $a = Read-Host "$prompt (Y/N)"
    return ($a -match '^\s*y')
}

# Single-quote a string for the phone's shell
function Q([string]$s) { return "'" + $s.Replace("'", "'\''") + "'" }

# 1234567890 -> "1.1 GB"
function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N1} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N0} MB' -f ($bytes / 1MB)) }
    return ('{0:N0} KB' -f ($bytes / 1KB))
}

# Parse "1,3,5-8" into a list of ints; returns $null if not a number list
function Parse-Numbers([string]$text, [int]$max) {
    if ($text -notmatch '^[\d\s,\-]+$') { return $null }
    $out = New-Object System.Collections.Generic.List[int]
    foreach ($chunk in ($text -split ',')) {
        $c = $chunk.Trim()
        if ($c -eq '') { continue }
        if ($c -match '^(\d+)\s*-\s*(\d+)$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($a -gt $b) { $t = $a; $a = $b; $b = $t }
            for ($i = $a; $i -le $b; $i++) { if ($i -ge 1 -and $i -le $max -and -not $out.Contains($i)) { $out.Add($i) } }
        } elseif ($c -match '^\d+$') {
            $i = [int]$c
            if ($i -ge 1 -and $i -le $max -and -not $out.Contains($i)) { $out.Add($i) }
        } else { return $null }
    }
    return ,$out
}

function Write-Utf8([string]$path, [string]$text) {
    Assert-SafeTarget $path
    $dir = Split-Path -Parent $path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))
}

# Every file this script writes goes through here: never inside the PC library.
function Assert-SafeTarget([string]$path) {
    $full = [IO.Path]::GetFullPath($path)
    foreach ($root in (@($SourceRoots) + @($YouTubeRoot) + @($YouTubeSavedPlaces | ForEach-Object { $_.Folder }))) {
        $r = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
        if ($full.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to write inside the PC library: $full"
        }
    }
}

# "Accents and case don't matter": Pokemon matches the accented spelling
function Fold([string]$s) {
    $d = $s.Normalize([Text.NormalizationForm]::FormD)
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $d.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne 'NonSpacingMark') { [void]$sb.Append($ch) }
    }
    return $sb.ToString().ToLowerInvariant()
}
#endregion

#---------------------------------------------------------------------------
# region  TOOLS  (adb and ffmpeg)
#---------------------------------------------------------------------------
function Find-Adb {
    if ($AdbPath -and (Test-Path -LiteralPath $AdbPath)) { return $AdbPath }
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $cands = New-Object System.Collections.Generic.List[string]
    foreach ($v in @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)) { if ($v) { $cands.Add((Join-Path $v 'platform-tools\adb.exe')) } }
    if ($env:LOCALAPPDATA) { $cands.Add((Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe')) }
    if ($env:USERPROFILE) {
        $cands.Add((Join-Path $env:USERPROFILE 'platform-tools\adb.exe'))
        $cands.Add((Join-Path $env:USERPROFILE 'Downloads\platform-tools\adb.exe'))
    }
    $cands.Add('C:\platform-tools\adb.exe')
    $cands.Add('C:\Android\platform-tools\adb.exe')
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    return $null
}

function Find-Ffmpeg([string]$name) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $links = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"
    if (Test-Path -LiteralPath $links) { return $links }
    return $null
}

# Run adb and return @{ Code; Out (string[]) } without throwing on stderr
function Invoke-Adb {
    $AdbArgs = @($args)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $full = @()
        if ($script:Serial) { $full += @('-s', $script:Serial) }
        $full += $AdbArgs
        $out = & $script:Adb @full 2>&1 | ForEach-Object { "$_" }
        return @{ Code = $LASTEXITCODE; Out = @($out) }
    } finally { $ErrorActionPreference = $old }
}

function Invoke-Phone([string]$shellCmd) { return (Invoke-Adb shell $shellCmd) }

# Exactly one phone, allowed. Sets $script:Serial. Returns $true when ready.
function Connect-Phone {
    $script:Serial = $null
    if (-not $script:Adb) { return $false }
    $r = Invoke-Adb devices
    $ready = @(); $unauth = @()
    foreach ($line in $r.Out) {
        if ($line -match '^(\S+)\s+device$') { $ready += $Matches[1] }
        elseif ($line -match '^(\S+)\s+(unauthorized|offline)') { $unauth += $Matches[1] }
    }
    if ($ready.Count -gt 1) {
        Write-Bad "  $($ready.Count) phones/devices are connected. Unplug all but the Light Phone and run this again."
        return $false
    }
    if ($ready.Count -eq 0) {
        if ($unauth.Count -gt 0) {
            Write-Warn2 '  The phone is connected but has not allowed this PC yet.'
            Write-Warn2 '  Unlock the phone and tap "Allow" on the USB debugging prompt, then try again.'
        } else {
            Write-Warn2 '  No phone found. Plug the Light Phone in with a data USB cable (USB debugging on).'
        }
        return $false
    }
    $script:Serial = $ready[0]
    return $true
}
#endregion

#---------------------------------------------------------------------------
# region  LIBRARY SCAN  (the source folders, read only)
#---------------------------------------------------------------------------

# "Batman v Superman - Dawn of Justice (2016)" -> title "Batman v Superman: Dawn of Justice", year 2016
function Split-TitleYear([string]$name) {
    $n = ($name -replace '\s+', ' ').Trim()
    $year = $null
    if ($n -match '^(.*?)\s*\((\d{4})\)\s*$') { $n = $Matches[1].Trim(); $year = [int]$Matches[2] }
    $title = $n -replace ' - ', ': '
    return @{ Base = $n; Title = $title; Year = $year }
}

# Folder name for the phone: "Title (Year)", with characters Android dislikes removed
function Get-SafeName([string]$s) {
    $s = $s -replace '[\\/:*?"<>|]', ' '
    return ($s -replace '\s+', ' ').Trim().TrimEnd('.')
}

# "03 - Thor (2011)" -> number 3, rest "Thor (2011)"
function Split-Number([string]$name) {
    if ($name -match '^(\d{1,3})\s*-\s*(.+)$') { return @{ Number = [int]$Matches[1]; Rest = $Matches[2].Trim() } }
    return @{ Number = $null; Rest = $name.Trim() }
}

function Test-PlainFolder([string]$name) { return ($PlainFolders -contains $name.ToLowerInvariant()) }

# Collection from the folders above a movie (title folder already removed):
#   Phase One (2008-2012)              -> "Phase One (2008-2012)"
#   X-Men (Fox)\Films                  -> "X-Men (Fox)"        (plain folders are skipped)
#   Spider-Man (Sony)\Tobey            -> "Spider-Man (Sony) - Tobey"
# The first folder under a source (e.g. "Marvel Cinematic Universe") is only
# used when it is the only one, as in D:\Movies\Star Wars.
function Get-FolderCollection([string[]]$dirs) {
    $i = $dirs.Count - 1
    while ($i -ge 0 -and (Test-PlainFolder $dirs[$i])) { $i-- }
    if ($i -lt 0) { return $null }
    $name = (Split-Number $dirs[$i]).Rest
    $j = $i - 1
    while ($j -ge 0 -and (Test-PlainFolder $dirs[$j])) { $j-- }
    if ($j -ge 1) { $name = (Split-Number $dirs[$j]).Rest + ' - ' + $name }
    return $name
}

# Show folder for an episode, e.g.
#   ...\05 - Loki (2021) - Season 2\Loki - S02E01.mkv  -> "Loki (2021)"
#   ...\Iron Man (1994)\Season 1\Iron Man - S01E01.mkv  -> "Iron Man (1994)"
#   ...\Agents of S.H.I.E.L.D. Slingshot (2016)\...S01E01.mp4 -> that folder
# Falls back to the start of the file name ("Loki - S02E01 - ...").
function Get-ShowFolder([string[]]$dirs, [string]$fromFile) {
    if ($dirs.Count -gt 0) {
        $d = (Split-Number $dirs[-1]).Rest
        if ($d -match '^(.+?)\s+-\s+Season\s*\d+$') { return $Matches[1] }
        if ($d -match '^(Season|Series)\s*\d+$|^Specials$') {
            if ($dirs.Count -gt 1 -and -not (Test-PlainFolder $dirs[-2])) { return (Split-Number $dirs[-2]).Rest }
        } elseif (-not (Test-PlainFolder $d)) { return $d }
    }
    if ($fromFile) { return $fromFile }
    return 'Unknown show'
}

# Every video file under one source folder, fast (no PowerShell provider).
function Get-SourceFiles([string]$root) {
    try {
        $dir = New-Object IO.DirectoryInfo $root
        return @($dir.EnumerateFiles('*', [IO.SearchOption]::AllDirectories) |
            Where-Object { $VideoExts -contains $_.Extension.ToLowerInvariant() })
    } catch {
        return @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $VideoExts -contains $_.Extension.ToLowerInvariant() })
    }
}

function New-MovieItem($f, [string]$root, [string[]]$dirs) {
    $n = Split-Number ([IO.Path]::GetFileNameWithoutExtension($f.Name))
    $number = $n.Number
    # Per-title folder ("01 - Iron Man (2008)\Iron Man (2008).mp4"): its number counts, its name doesn't
    if ($dirs.Count -gt 0) {
        $last = Split-Number $dirs[-1]
        if ((Get-MatchKey $last.Rest) -eq (Get-MatchKey $n.Rest)) {
            if ($null -eq $number) { $number = $last.Number }
            $dirs = @($dirs | Select-Object -First ($dirs.Count - 1))
        }
    }
    $collection = Get-FolderCollection $dirs
    $ty = Split-TitleYear $n.Rest
    $folder = Get-SafeName $ty.Base
    if ($ty.Year) { $folder = "$folder ($($ty.Year))" }
    $group = '_Singles'
    if ($collection) { $group = Get-SafeName $collection }
    $label = $ty.Title
    if ($ty.Year) { $label = "$label ($($ty.Year))" }
    if ($collection) {
        $c = $collection
        if ($number) { $c = "$collection #$number" }
        $label = "$label  [$c]"
    }
    return [pscustomobject]@{
        Kind = 'Movie'; Label = $label; Search = (Fold "$label $($f.Name)")
        Title = $ty.Title; Year = $ty.Year; Collection = $collection; Number = $number
        Id = "$group/$folder"; PhoneDir = "Movies/$group/$folder"; Files = @($f); Bytes = [double]$f.Length
        Source = $f.FullName; Root = $root; DupKey = "m|$(Get-MatchKey $ty.Title)|$($ty.Year)"
        OnPhone = $false; Selected = $false
    }
}

# One item per season, grouping the episodes found in one source folder.
function New-SeasonItems($eps, [string]$root) {
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($g in ($eps | Group-Object { "$($_.Show)|$($_.Season)" } | Sort-Object Name)) {
        $first = $g.Group[0]
        $list = @($g.Group | Sort-Object Episode)
        $bytes = 0.0; foreach ($e in $list) { $bytes += $e.File.Length }
        $ty = Split-TitleYear $first.Show
        $showName = Get-SafeName $first.Show
        $seasonDir = 'Season {0:D2}' -f $first.Season
        $label = "$($ty.Title) - Season $($first.Season) ($($list.Count) episodes)  [TV]"
        $items.Add([pscustomobject]@{
            Kind = 'Season'; Label = $label; Search = (Fold $label)
            Title = $ty.Title; Year = $ty.Year; ShowName = $showName; Season = $first.Season; Episodes = $list
            Id = "$showName/$seasonDir"; PhoneDir = "TV/$showName/$seasonDir"
            Files = @($list | ForEach-Object { $_.File }); Bytes = $bytes
            Source = $first.File.DirectoryName; Root = $root
            DupKey = "s|$(Get-MatchKey $ty.Title)|$($ty.Year)|$($first.Season)"
            OnPhone = $false; Selected = $false
        })
    }
    return $items
}

# Reads one source folder. Files with SxxExx in the name are TV episodes; the rest are movies.
function Read-Source([string]$root) {
    $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\')
    $movies = New-Object System.Collections.Generic.List[object]
    $eps = New-Object System.Collections.Generic.List[object]
    foreach ($f in (Get-SourceFiles $rootFull | Sort-Object FullName)) {
        $rel = $f.DirectoryName.Substring($rootFull.Length).Trim('\')
        $dirs = @(); if ($rel) { $dirs = @($rel -split '\\') }
        $stem = [IO.Path]::GetFileNameWithoutExtension($f.Name)
        if ($stem -match '^(.*?)[\s\-_.]*[Ss](\d{1,3})[Ee](\d{1,4})') {
            $fromFile = $Matches[1].Trim()
            $s = [int]$Matches[2]; $e = [int]$Matches[3]
            $epTitle = "Episode $e"
            if ($stem -match '[Ss]\d{1,3}[Ee]\d{1,4}\s*-\s*(.+)$') { $epTitle = ($Matches[1] -replace ' - ', ': ').Trim() }
            $eps.Add([pscustomobject]@{ Show = (Get-ShowFolder $dirs $fromFile); Season = $s; Episode = $e; Title = $epTitle; File = $f })
        } else {
            $movies.Add((New-MovieItem $f $rootFull $dirs))
        }
    }
    foreach ($it in (New-SeasonItems $eps $rootFull)) { $movies.Add($it) }
    return $movies.ToArray()
}

# Saved scan per source folder, reused while no folder in it has changed.
# Keyed by every folder's last-write time (adding/removing/renaming a file changes it).
function Get-SourceStamp([string]$root) {
    $sb = New-Object Text.StringBuilder
    $dir = New-Object IO.DirectoryInfo $root
    [void]$sb.Append($dir.LastWriteTimeUtc.Ticks)
    foreach ($d in $dir.EnumerateDirectories('*', [IO.SearchOption]::AllDirectories)) {
        [void]$sb.Append("|$($d.FullName)=$($d.LastWriteTimeUtc.Ticks)")
    }
    return (Get-Hash $sb.ToString())
}

function Get-Library {
    $all = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $ScanCache)) { [void](New-Item -ItemType Directory -Path $ScanCache -Force) }
    foreach ($root in $SourceRoots) {
        if (-not (Test-Path -LiteralPath $root)) { Write-Note "  $root - not found, skipped."; continue }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $stamp = Get-SourceStamp $root
        $cacheFile = Join-Path $ScanCache ((Get-Hash ([IO.Path]::GetFullPath($root).ToLowerInvariant())) + '.xml')
        $items = $null
        if (Test-Path -LiteralPath $cacheFile) {
            try {
                $saved = Import-Clixml -LiteralPath $cacheFile
                if ($saved.Stamp -eq $stamp) { $items = @(Restore-Items $saved.Items) }
            } catch { $items = $null }
        }
        $how = 'saved scan'
        if ($null -eq $items) {
            $how = 'scanned'
            $items = @(Read-Source $root)
            try { Export-Clixml -LiteralPath $cacheFile -InputObject @{ Stamp = $stamp; Items = @(Save-Items $items) } } catch {}
        }
        # Which library (source folder) each title comes from: tag, search words (Session 20)
        $lib = Get-LibraryName $root
        $tag = Get-LibraryTag $lib
        foreach ($it in $items) {
            Set-ItemProp $it 'Library' $lib
            Set-ItemProp $it 'LibraryTag' $tag
            Set-ItemProp $it 'Search' ((Get-Prop $it 'Search') + ' ' + (Fold "$lib $tag"))
            $all.Add($it)
        }
        Write-Note ("  {0} - {1} titles/seasons ({2}, {3:N1} s)" -f $root, $items.Count, $how, $watch.Elapsed.TotalSeconds)
    }
    foreach ($it in $all) { Set-ItemProp $it 'Group' (Get-LibraryGroup $it) }
    $script:OrderReport = @(Set-CollectionOrders $all @(Read-OrderFile $OrdersFile))
    foreach ($r in $script:OrderReport) {
        $np = @($r.NotPlaced).Count
        if ($r.Placed + $np -eq 0) { continue }
        $msg = "  $($r.Name): $($r.Placed) in release and story order"
        if ($np -gt 0) { $msg += ", $np not placed (Watch-Collection-Order-Check.cmd lists them)" }
        Write-Note $msg
    }
    Find-Duplicates $all
    return $all
}

# The scan is saved as plain text values (file paths, not file objects), so it loads fast.
function Save-Items($items) {
    foreach ($it in $items) {
        $o = @{}
        foreach ($p in $it.PSObject.Properties) { $o[$p.Name] = $p.Value }
        $o.Files = @($it.Files | ForEach-Object { $_.FullName })
        if ($it.Kind -eq 'Season') {
            $o.Episodes = @($it.Episodes | ForEach-Object {
                @{ Show = $_.Show; Season = $_.Season; Episode = $_.Episode; Title = $_.Title; File = $_.File.FullName } })
        }
        $o
    }
}

function Restore-Items($saved) {
    foreach ($o in $saved) {
        $h = @{}
        foreach ($k in $o.Keys) { $h[$k] = $o[$k] }
        $h.Files = @($o.Files | ForEach-Object { New-Object IO.FileInfo $_ })
        if ($h.Kind -eq 'Season') {
            $h.Episodes = @($o.Episodes | ForEach-Object {
                [pscustomobject]@{ Show = $_.Show; Season = [int]$_.Season; Episode = [int]$_.Episode; Title = $_.Title
                    File = (New-Object IO.FileInfo $_.File) } })
        }
        $h.Selected = $false; $h.OnPhone = $false
        [pscustomobject]$h
    }
}

# Every title Watch can send: the source folders, then the YouTube videos (the same scan as
# Watch-Phone-Sync option 7). The YouTube ones get library "YouTube", tag "[YouTube]" and a
# heading per channel ("YouTube > <Channel>"), so the "Which library?" question offers
# "YouTube only" and typing "youtube" finds them. (Session 23: Why-Wont-It-Play, Library
# Report, Smoke Test and Pre-convert use it.) $askLookup = $false: never ask about looking up
# missing details (a report that must not stop for questions).
function Get-LibraryAndYouTube([bool]$askLookup = $true) {
    $all = @(Get-Library)
    Write-Step "Reading $(Get-YouTubePlacesText) (read only)"
    $old = $env:WATCH_YT_LOOKUP
    if (-not $askLookup) { $env:WATCH_YT_LOOKUP = 'off' }
    try { $yt = @(Get-YouTubeItems) } finally { $env:WATCH_YT_LOOKUP = $old }
    foreach ($it in $yt) { Set-YouTubeLibrary $it }
    if ($yt.Count -gt 0) { Write-Note "  $($yt.Count) YouTube video(s) that can be sent." }
    return @($all + $yt)
}

# Chapter starts (seconds) to cut a long video at: a YouTube video's chapters; $null = the
# chapters inside the file (Complete-WatchSafe reads those).
function Get-ItemChapters($item) {
    if ($item.Kind -eq 'YouTube') { return @(@($item.Info.Chapters) | ForEach-Object { $_.StartSec }) }
    return $null
}

# Library name, tag, heading and search words of one YouTube menu item.
function Set-YouTubeLibrary($item) {
    Set-ItemProp $item 'Library' $YouTubeLibraryName
    Set-ItemProp $item 'LibraryTag' (Get-LibraryTag $YouTubeLibraryName)
    Set-ItemProp $item 'Group' "$YouTubeLibraryName > $($item.Channel)"
    Set-ItemProp $item 'Search' ((Get-Prop $item 'Search') + ' ' + (Fold "$YouTubeLibraryName $($item.Channel)"))
}

# The same title in two places: warn once here; the menu won't let both be picked.
# The warning names every library holding it; each row says where the OTHER copy is
# ("[Marvel] Iron Man (2008) ... (also in Movies)"), so the row shows both libraries.
# DupNote keeps that end of the label (the Library Report reads it).
function Find-Duplicates($items) {
    $groups = @($items | Group-Object DupKey | Where-Object { $_.Count -gt 1 })
    if ($groups.Count -eq 0) { return }
    Write-Warn2 "  $($groups.Count) title(s) are in more than one place. Only one copy of each can be sent:"
    foreach ($g in $groups) {
        Write-Warn2 "    $($g.Group[0].Label)   (in $(Get-DuplicatePlaces $g.Group))"
        foreach ($it in $g.Group) { Write-Note "      $(Get-ItemLibrary $it): $($it.Source)" }
        foreach ($it in $g.Group) {
            $note = "  (also in $(Get-OtherPlaces $it $g.Group))"
            Set-ItemProp $it 'DupNote' $note
            $it.Label = $it.Label + $note
        }
    }
}

#--- Which library a title comes from (Session 20) -------------------------
# "D:\Marvel Entertainment" -> "Marvel Entertainment"
function Get-LibraryName([string]$root) {
    $leaf = Split-Path -Leaf $root.TrimEnd('\')
    if (-not $leaf) { return $root }
    return $leaf
}

# Short tag on every row of the list: the first word of the folder name, at most 10 letters.
#   "Marvel Entertainment" -> "[Marvel]"   "Movies" -> "[Movies]"   "TV" -> "[TV]"
function Get-LibraryTag([string]$name) {
    $word = @($name.Trim() -split '\s+')[0]
    if ($word.Length -gt 10) { $word = $word.Substring(0, 10) }
    return "[$word]"
}

# Heading in the list, starting with the library:
#   "Marvel Entertainment > Phase One (2008-2012)"   "Movies > Single movies"   "TV > Loki (2021)"
function Get-LibraryGroup($item) {
    $lib = Get-Prop $item 'Library'
    if ($item.Kind -eq 'Season') { return "$lib > $($item.ShowName)" }
    if ($item.Collection) { return "$lib > $($item.Collection)" }
    return "$lib > Single movies"
}

# The library name of an item, or its folder when it has none (YouTube).
function Get-ItemLibrary($item) {
    $lib = Get-Prop $item 'Library'
    if ($lib) { return $lib }
    return (Get-Prop $item 'Root')
}

# "Movies + Marvel Entertainment", or "Movies (twice)" when both copies are in one library.
function Get-DuplicatePlaces($group) {
    $libs = @($group | ForEach-Object { Get-ItemLibrary $_ } | Select-Object -Unique)
    if ($libs.Count -eq 1) { return "$($libs[0]) (twice)" }
    return ($libs -join ' + ')
}

# Where the other copies of a duplicate are: "Movies", or "Movies + TV".
function Get-OtherPlaces($item, $group) {
    $others = @($group | Where-Object { $_ -ne $item } | ForEach-Object { Get-ItemLibrary $_ } | Select-Object -Unique)
    return ($others -join ' + ')
}

# Before the Send / Pre-convert list: "Which library? 1 = All, 2 = Marvel Entertainment only, ..."
# Asked only when more than one library has titles. Enter = All. Returns the items to list.
function Select-Library($items) {
    $items = @($items)
    $libs = @($items | ForEach-Object { Get-Prop $_ 'Library' } | Where-Object { $_ } | Sort-Object -Unique)
    if ($libs.Count -le 1) { return $items }
    $choices = @('1 = All')
    for ($i = 0; $i -lt $libs.Count; $i++) { $choices += "$($i + 2) = $($libs[$i]) only" }
    $question = "  Which library? $($choices -join ', ') (Enter = All)"
    while ($true) {
        Write-Host ''
        Write-Host $question
        $a = Read-Host '  Choose'
        if ($null -eq $a) { return $items }
        $a = $a.Trim()
        if ($a -eq '' -or $a -eq '1') { Write-Note '  Showing all libraries.'; return $items }
        if ($a -match '^\d+$' -and [int]$a -ge 2 -and [int]$a -le $libs.Count + 1) {
            $lib = $libs[[int]$a - 2]
            $only = @($items | Where-Object { (Get-Prop $_ 'Library') -eq $lib })
            Write-Note "  Showing $lib only ($($only.Count) titles/seasons)."
            return $only
        }
        Write-Warn2 "  Type a number from 1 to $($libs.Count + 1), or press Enter for All."
    }
}

# List order for library titles: by library, then heading (where it first appears), then
# scan order, so one heading never shows up twice. Other lists keep their order.
function Get-MenuOrder($items) {
    $items = @($items)
    if (@($items | Where-Object { Get-Prop $_ 'Library' }).Count -eq 0) { return $items }
    $first = @{}
    $rows = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $items.Count; $i++) {
        $g = "$(Get-Prop $items[$i] 'Library')|$(Get-Prop $items[$i] 'Group')"
        if (-not $first.ContainsKey($g)) { $first[$g] = $i }
        $rows.Add([pscustomobject]@{ Item = $items[$i]; G = $first[$g]; I = $i })
    }
    return @($rows | Sort-Object G, I | ForEach-Object { $_.Item })
}

# Width of the PowerShell window (120 when it can't be read).
function Get-ScreenWidth {
    $w = 0
    try { $w = [int]$Host.UI.RawUI.WindowSize.Width } catch { $w = 0 }
    if ($w -lt 60) { $w = 120 }
    return $w
}

# Cuts text that would wrap onto a second line: "A Very Long Ti..."
function Limit-Text([string]$text, [int]$room) {
    if ($room -lt 10 -or $text.Length -le $room) { return $text }
    return $text.Substring(0, $room - 3) + '...'
}

function Ensure-TvFolder {
    $TvRoot = @($SourceRoots | Where-Object { (Split-Path -Leaf $_) -eq 'TV' }) | Select-Object -First 1
    if ($env:WATCH_SOURCES -or -not $TvRoot -or (Test-Path -LiteralPath $TvRoot)) { return }
    [void](New-Item -ItemType Directory -Path $TvRoot)
    $readme = @"
Watch - TV shows for the Light Phone
====================================

Put TV shows here, one folder per show, one folder per season:

  D:\TV\<Show>\Season 01\<Show> - S01E01 - <Episode title>.mp4

Example:
  D:\TV\The Office\Season 01\The Office - S01E01 - Pilot.mp4
  D:\TV\The Office\Season 01\The Office - S01E02 - Diversity Day.mp4

The S01E01 part is what matters: season number, then episode number.
Watch-Phone-Sync.cmd lists each season so you can send it to the phone.
It never changes anything in this folder.
"@
    [IO.File]::WriteAllText((Join-Path $TvRoot 'README.txt'), $readme.Replace("`n", "`r`n"), (New-Object Text.UTF8Encoding($false)))
    Write-Good "  Made $TvRoot with a README.txt explaining how to name TV files."
}
#endregion

#---------------------------------------------------------------------------
# region  PHONE OR DRY-RUN FOLDER  (what is there, how much room)
#---------------------------------------------------------------------------

# Returns @{ Used; Free; Dirs (hash of "Movies/x/y" and "TV/x/Season 01") }
function Get-TargetInfo {
    $info = @{ Used = 0.0; Free = $null; Dirs = @{} }
    if ($DryRoot) {
        if (Test-Path -LiteralPath $DryRoot) {
            foreach ($f in (Get-ChildItem -LiteralPath $DryRoot -Recurse -File)) { $info.Used += $f.Length }
            foreach ($top in @('Movies', 'TV', 'YouTube')) {
                $p = Join-Path $DryRoot $top
                if (-not (Test-Path -LiteralPath $p)) { continue }
                foreach ($a in (Get-ChildItem -LiteralPath $p -Directory)) {
                    foreach ($b in (Get-ChildItem -LiteralPath $a.FullName -Directory)) { $info.Dirs["$top/$($a.Name)/$($b.Name)"] = $true }
                }
            }
        }
        $drive = (Get-Item -LiteralPath $env:WATCH_DRY_RUN).PSDrive
        if ($drive) { $info.Free = [double]$drive.Free }
        return $info
    }
    $du = Invoke-Phone "du -sk $PhoneRoot 2>/dev/null"
    foreach ($l in $du.Out) { if ($l -match '^(\d+)\s') { $info.Used = [double]$Matches[1] * 1KB } }
    $df = Invoke-Phone 'df -k /sdcard'
    foreach ($l in $df.Out) { if ($l -match '^\S+\s+\d+\s+\d+\s+(\d+)\s') { $info.Free = [double]$Matches[1] * 1KB } }
    $ls = Invoke-Phone "cd $PhoneRoot 2>/dev/null && find Movies TV YouTube -mindepth 2 -maxdepth 2 -type d 2>/dev/null"
    foreach ($l in $ls.Out) { if ($l.Trim()) { $info.Dirs[$l.Trim()] = $true } }
    return $info
}
#endregion

# Everything on the phone (or dry-run folder) as menu items, with sizes.
function Get-TargetItems {
    $sizes = @{}
    if ($DryRoot) {
        foreach ($top in @('Movies', 'TV', 'YouTube')) {
            $p = Join-Path $DryRoot $top
            if (-not (Test-Path -LiteralPath $p)) { continue }
            foreach ($a in (Get-ChildItem -LiteralPath $p -Directory)) {
                foreach ($b in (Get-ChildItem -LiteralPath $a.FullName -Directory)) {
                    $t = 0.0; foreach ($f in (Get-ChildItem -LiteralPath $b.FullName -Recurse -File)) { $t += $f.Length }
                    $sizes["$top/$($a.Name)/$($b.Name)"] = $t
                }
            }
        }
    } else {
        $du = Invoke-Phone "cd $PhoneRoot 2>/dev/null && find Movies TV YouTube -mindepth 2 -maxdepth 2 -type d -exec du -sk {} + 2>/dev/null"
        foreach ($l in $du.Out) { if ($l -match '^(\d+)\s+(.+)$') { $sizes[$Matches[2].Trim()] = [double]$Matches[1] * 1KB } }
    }
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($rel in ($sizes.Keys | Sort-Object)) {
        $parts = $rel.Split('/')
        if ($parts[0] -eq 'Movies') {
            $label = $parts[2]
            if ($parts[1] -ne '_Singles') { $label = "$label  [$($parts[1])]" }
        } elseif ($parts[0] -eq 'YouTube') {
            $label = "$($parts[2])  [YouTube: $($parts[1])]"
        } else {
            $label = "$($parts[1]) - $($parts[2])  [TV]"
        }
        $items.Add([pscustomobject]@{ Label = $label; Search = (Fold $label); PhoneDir = $rel; Bytes = $sizes[$rel]
            OnPhone = $true; Selected = $false })
    }
    return $items
}

# --- watched titles (for "Remove what I've watched") ----------------------

# Text of one of Watch's saved-place files (.state\<name>) from the phone, or $null.
function Read-StateText([string]$name) {
    if ($DryRoot) {
        $p = Join-Path $DryRoot ".state\$name"
        if (Test-Path -LiteralPath $p) { return [IO.File]::ReadAllText($p) }
        return $null
    }
    $r = Invoke-Phone ("cat " + (Q "$PhoneRoot/.state/$name") + " 2>/dev/null")
    if ($r.Code -ne 0 -or $r.Out.Count -eq 0) { return $null }
    return ($r.Out -join "`n")
}

# watched.json -> hashtable of title id -> true. Empty when there is none or it cannot be read.
function Get-WatchedIds {
    $ids = @{}
    $text = Read-StateText 'watched.json'
    if (-not $text) { return $ids }
    try { $o = $text | ConvertFrom-Json } catch { return $ids }
    if ($null -eq $o) { return $ids }
    foreach ($p in $o.PSObject.Properties) { $ids[$p.Name] = $true }
    return $ids
}

# For every phone season folder ("TV/Show/Season 01"): the episode codes in it (S01E01...).
function Get-PhoneEpisodes {
    $seasons = @{}
    $files = @()
    if ($DryRoot) {
        $tv = Join-Path $DryRoot 'TV'
        if (Test-Path -LiteralPath $tv) {
            $files = @(Get-ChildItem -LiteralPath $tv -Recurse -File | ForEach-Object { 'TV/' + $_.FullName.Substring($tv.Length + 1).Replace('\', '/') })
        }
    } else {
        $r = Invoke-Phone "cd $PhoneRoot 2>/dev/null && find TV -mindepth 3 -maxdepth 3 -type f 2>/dev/null"
        $files = @($r.Out)
    }
    foreach ($f in $files) {
        $f = "$f".Trim()
        if ($f -notmatch '^(TV/[^/]+/[^/]+)/([^/.][^/]*)\.(mp4|mkv|m4v|avi|webm|mov)$') { continue }
        $key = $Matches[1]; $base = $Matches[2]
        $base = $base -replace '\.part\d+$', ''   # an episode in parts: S01E01.part02 is S01E01
        # A video not named S01E01 is unclear: "?name" never matches a watched id, so the season stays.
        $code = "?$base"; if ($base -match '^S\d+E\d+$') { $code = $base.ToUpperInvariant() }
        if (-not $seasons.ContainsKey($key)) { $seasons[$key] = New-Object System.Collections.Generic.List[string] }
        if (-not $seasons[$key].Contains($code)) { $seasons[$key].Add($code) }
    }
    return $seasons
}

# Which phone titles are completely watched. $items = Get-TargetItems, $watched = Get-WatchedIds,
# $seasons = Get-PhoneEpisodes. A movie or YouTube video counts when its id is watched; a TV season
# counts only when EVERY episode in it is watched. Anything unclear is left out.
function Find-WatchedItems($items, $watched, $seasons) {
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($it in $items) {
        $parts = $it.PhoneDir.Split('/')
        $done = $false
        if ($parts[0] -eq 'Movies') {
            $done = $watched.ContainsKey("$($parts[1])/$($parts[2])")
        } elseif ($parts[0] -eq 'YouTube') {
            if ($parts[2] -match '\(([A-Za-z0-9_-]{11})\)\s*$') { $done = $watched.ContainsKey("yt/$($Matches[1])") }
        } elseif ($parts[0] -eq 'TV') {
            $codes = $null; if ($seasons.ContainsKey($it.PhoneDir)) { $codes = $seasons[$it.PhoneDir] }
            if ($codes -and $codes.Count -gt 0) {
                $done = $true
                foreach ($c in $codes) { if (-not $watched.ContainsKey("$($parts[1])/$c")) { $done = $false; break } }
            }
        }
        if ($done) { $out.Add($it) }
    }
    return $out
}

# --- titles removed in the Watch app ("Remove from phone") ---------------
# The app never deletes video files. "Remove from phone" hides the title at once and adds its id
# to .state/remove-requests.json (a JSON list of ids). Watch-Phone-Sync reads that list when the
# phone is connected, shows what is still on the phone, asks, deletes, and takes the deleted ids
# off the list. Ids: movie "Collection/Title (Year)", episode "Show/S01E01", whole show "Show",
# YouTube video "yt/<video id>".
$RemovalsName = 'remove-requests.json'

# A .state file copied to the PC first (adb pull), so names with accents arrive exactly as the app
# wrote them. Returns its text, '' when the file is not there, or $null when it could not be read.
function Read-StateFileExact([string]$name) {
    if ($DryRoot) {
        $p = Join-Path $DryRoot ".state\$name"
        if (Test-Path -LiteralPath $p) { return [IO.File]::ReadAllText($p) }
        return ''
    }
    $there = Invoke-Phone ("if ls " + (Q "$PhoneRoot/.state/$name") + " >/dev/null 2>&1; then echo yes; else echo no; fi")
    if ($there.Out -contains 'no') { return '' }
    if (-not ($there.Out -contains 'yes')) { return $null }      # the phone did not answer
    if (-not (Test-Path -LiteralPath $WorkDir)) { [void](New-Item -ItemType Directory -Path $WorkDir -Force) }
    $local = Join-Path $WorkDir "state-$name"
    $r = Invoke-Adb pull "$PhoneRoot/.state/$name" $local
    if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $local)) { return $null }
    $text = [IO.File]::ReadAllText($local)
    Remove-Item -LiteralPath $local -Force
    return $text
}

# The ids in a remove-requests.json text (each once, in order). Empty text = empty list;
# a broken file = $null, so nothing is deleted on a guess.
function ConvertFrom-RemovalJson([string]$text) {
    $ids = New-Object System.Collections.Generic.List[string]
    if (-not $text -or -not $text.Trim()) { return ,$ids }
    try { $o = $text | ConvertFrom-Json } catch { return $null }
    foreach ($x in $o) {
        if ($x -isnot [string]) { return $null }
        if ($x -and -not $ids.Contains($x)) { $ids.Add($x) }
    }
    return ,$ids
}

# A list of ids as the app writes it: ["a","b"]
function ConvertTo-RemovalJson($ids) {
    $parts = @(@($ids) | Where-Object { $_ } | ForEach-Object { ConvertTo-Json -InputObject ([string]$_) -Compress })
    return '[' + ($parts -join ',') + ']'
}

# The app's list of removed titles: a list of ids (maybe empty), or $null when it can't be read.
function Get-RemovalRequests {
    $text = Read-StateFileExact $RemovalsName
    if ($null -eq $text) { return $null }
    $ids = ConvertFrom-RemovalJson $text
    if ($null -eq $ids) { return $null }
    return ,$ids
}

# Takes $done off the app's list (read again first, so an id added on the phone meanwhile stays).
function Clear-RemovalRequests($done) {
    $done = @($done)
    if ($done.Count -eq 0) { return $true }
    $now = Get-RemovalRequests
    if ($null -eq $now) { return $false }
    $keep = @($now | Where-Object { $done -cnotcontains $_ })
    if ($keep.Count -eq $now.Count) { return $true }
    Send-Text (ConvertTo-RemovalJson $keep) '.state' $RemovalsName
    return $true
}

# Every file under Movies, TV and YouTube on the phone (or the dry-run folder): @{ Rel; Bytes }.
# Throws when the phone did not answer, so a failed listing never looks like "nothing there".
function Get-PhoneFiles {
    $out = New-Object System.Collections.Generic.List[object]
    if ($DryRoot) {
        foreach ($top in @('Movies', 'TV', 'YouTube')) {
            $p = Join-Path $DryRoot $top
            if (-not (Test-Path -LiteralPath $p)) { continue }
            foreach ($f in (Get-ChildItem -LiteralPath $p -Recurse -File -Force)) {
                $rel = "$top/" + $f.FullName.Substring($p.Length + 1).Replace('\', '/')
                $out.Add([pscustomobject]@{ Rel = $rel; Bytes = [double]$f.Length })
            }
        }
        return ,$out
    }
    $r = Invoke-Phone "cd $PhoneRoot && (find Movies TV YouTube -type f -exec du -k {} + 2>/dev/null; echo LIST-END)"
    if (-not ($r.Out -contains 'LIST-END')) { throw ('Could not list the files on the phone: ' + ($r.Out -join ' ')) }
    foreach ($l in $r.Out) {
        if ($l -match '^(\d+)\s+(.+)$') { $out.Add([pscustomobject]@{ Rel = $Matches[2].Trim(); Bytes = [double]$Matches[1] * 1KB }) }
    }
    return ,$out
}

# An id the app could have written: no empty, "." or ".." pieces, no backslash or control characters.
function Test-TitleId([string]$id) {
    if (-not $id -or $id.Length -gt 500) { return $false }
    if ($id -match '[\\\x00-\x1f]') { return $false }
    foreach ($seg in $id.Split('/')) { if ($seg -eq '' -or $seg -eq '.' -or $seg -eq '..') { return $false } }
    return $true
}

# One title of the removal plan. $files = the phone files that belong to it.
function New-RemovalItem([string]$id, [string]$kind, [string]$label, [string]$folder, $files, [string]$season = $null) {
    $bytes = 0.0; foreach ($f in $files) { $bytes += $f.Bytes }
    $parts = @($files | Where-Object { $_.Rel -match '\.part\d+\.[^./]+$' -and ($VideoExts -contains [IO.Path]::GetExtension($_.Rel).ToLowerInvariant()) }).Count
    if ($parts -gt 1 -and $kind -ne 'Show') { $label = "$label  (in $parts parts)" }
    return [pscustomobject]@{ Id = $id; Kind = $kind; Label = $label; Folder = $folder; Season = $season
        Files = @($files | ForEach-Object { $_.Rel }); Bytes = $bytes; WholeSeason = $false }
}

# What each removed id is on the phone. $ids = the app's list, $files = Get-PhoneFiles.
# Returns @{ Items; Gone }. Items: one per title found (Kind Movie, Episode, Show or YouTube),
# with its Folder (deleted whole) or, for an episode, its Files and Season folder. An episode's
# season folder is deleted whole (WholeSeason) when no other video is left in it. Gone: ids with
# nothing on the phone (deleted already, or not a title id). An episode of a show that is removed
# whole is part of the show's item. Only paths found on the phone are ever used, never the id itself.
function Get-RemovalPlan($ids, $files) {
    $items = New-Object System.Collections.Generic.List[object]
    $gone = New-Object System.Collections.Generic.List[string]
    $files = @(foreach ($f in $files) { $f })     # (not @($files): Windows PowerShell 5.1 fails on a typed list)
    $ord = [StringComparison]::Ordinal
    $wholeShows = @{}
    foreach ($id in $ids) {
        if (-not (Test-TitleId $id)) { $gone.Add($id); continue }
        if ($id.StartsWith('yt/', $ord)) {
            $vid = $id.Substring(3)
            $byFolder = [ordered]@{}
            foreach ($f in $files) {
                $p = $f.Rel.Split('/')
                if ($p.Count -lt 4 -or $p[0] -cne 'YouTube') { continue }
                $name = $p[2].TrimEnd()
                if ($name.EndsWith("($vid)", $ord) -or $name -ceq $vid) {
                    $k = "YouTube/$($p[1])/$($p[2])"
                    if (-not $byFolder.Contains($k)) { $byFolder[$k] = New-Object System.Collections.Generic.List[object] }
                    $byFolder[$k].Add($f)
                }
            }
            if ($byFolder.Count -eq 0) { $gone.Add($id); continue }
            foreach ($k in $byFolder.Keys) {
                $p = $k.Split('/')
                $items.Add((New-RemovalItem $id 'YouTube' "$($p[2])  [YouTube: $($p[1])]" $k $byFolder[$k]))
            }
            continue
        }
        $seg = $id.Split('/')
        if ($seg.Count -eq 2) {
            $movie = @($files | Where-Object { $_.Rel.StartsWith("Movies/$id/", $ord) })
            if ($movie.Count -gt 0) {
                $label = $seg[1]; if ($seg[0] -ne '_Singles') { $label = "$label  [$($seg[0])]" }
                $items.Add((New-RemovalItem $id 'Movie' $label "Movies/$id" $movie))
                continue
            }
            if ($seg[1] -match '^S\d+E\d+$') {
                $bySeason = [ordered]@{}
                foreach ($f in $files) {
                    $p = $f.Rel.Split('/')
                    if ($p.Count -ne 4 -or $p[0] -cne 'TV' -or $p[1] -cne $seg[0]) { continue }
                    if (-not $p[3].StartsWith("$($seg[1]).", [StringComparison]::OrdinalIgnoreCase)) { continue }
                    $k = "TV/$($p[1])/$($p[2])"
                    if (-not $bySeason.Contains($k)) { $bySeason[$k] = New-Object System.Collections.Generic.List[object] }
                    $bySeason[$k].Add($f)
                }
                if ($bySeason.Count -eq 0) { $gone.Add($id); continue }
                foreach ($k in $bySeason.Keys) {
                    $items.Add((New-RemovalItem $id 'Episode' "$($seg[0]) - $($seg[1].ToUpperInvariant())  [TV]" $null $bySeason[$k] $k))
                }
                continue
            }
            $gone.Add($id); continue
        }
        if ($seg.Count -eq 1) {
            $show = @($files | Where-Object { $_.Rel.StartsWith("TV/$id/", $ord) })
            if ($show.Count -gt 0) {
                $items.Add((New-RemovalItem $id 'Show' "$id - the whole show  [TV]" "TV/$id" $show))
                $wholeShows[$id] = $true
                continue
            }
        }
        $gone.Add($id)
    }
    # Episodes of a show that goes whole are part of it.
    $kept = @($items | Where-Object { -not ($_.Kind -eq 'Episode' -and $wholeShows.ContainsKey($_.Season.Split('/')[1])) })
    # A season folder with no other video left goes whole (with its leftover pictures and details).
    foreach ($g in @($kept | Where-Object Kind -eq 'Episode' | Group-Object Season -CaseSensitive)) {
        $going = @{}; foreach ($it in $g.Group) { foreach ($r in $it.Files) { $going[$r] = $true } }
        $prefix = "$($g.Name)/"
        $videosLeft = @($files | Where-Object {
            $_.Rel.StartsWith($prefix, $ord) -and -not $going.ContainsKey($_.Rel) -and
            ($VideoExts -contains [IO.Path]::GetExtension($_.Rel).ToLowerInvariant()) })
        if ($videosLeft.Count -eq 0) { foreach ($it in $g.Group) { $it.WholeSeason = $true } }
    }
    return @{ Items = @($kept); Gone = @($gone) }
}

# Deletes single files (an episode's video, parts, details, still and subtitles).
function Remove-PhoneFiles([string[]]$rels) {
    $rels = @($rels | Where-Object { $_ })
    if ($rels.Count -eq 0) { return }
    if ($DryRoot) {
        foreach ($rel in $rels) {
            $p = Join-Path $DryRoot $rel
            Assert-SafeTarget $p
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
        }
        return
    }
    [void](Invoke-Phone ("rm -f " + (($rels | ForEach-Object { Q "$PhoneRoot/$_" }) -join ' ')))
}

#---------------------------------------------------------------------------
# region  LIBRARY CHECK  (can the phone play it? what fixes it?)
#---------------------------------------------------------------------------
function Get-Probe([string]$path) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = & $script:Ffprobe -v error -print_format json -show_streams -show_format -i $path 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $out) { return $null }
        return (($out -join "`n") | ConvertFrom-Json)
    } finally { $ErrorActionPreference = $old }
}

function Get-Prop($o, [string]$name) {
    if ($null -eq $o) { return $null }
    $p = $o.PSObject.Properties[$name]
    if ($p) { return $p.Value }
    return $null
}

# Looks at one file against the Watch-safe rules (WatchSafe.ps1). $quality = 'Original' / '1080p' / '720p'.
# Returns what's wrong (Problems), what will be done (Actions) and how (the plan fields).
function Test-Media([string]$path, [string]$quality) {
    $r = [pscustomobject]@{
        Path = $path; Ok = $true; CantFix = $null; Problems = @(); Actions = @(); Notes = @()
        Duration = 0.0; Width = $null; Height = $null; VideoCodec = $null; AudioCodec = $null
        MainVideo = $null; Cover = $null; Audio = @(); BadAudio = @(); Subs = @()
        EncodeVideo = $false; Shrink = $false; MaxHeight = $SafeMaxHeight; OutExt = '.mp4'
        NeedsWork = $false; Estimate = [double](Get-Item -LiteralPath $path).Length
        IndexBytes = 0.0; SplitParts = 0
    }
    $sp = Get-SourceProbe $path
    $p = $sp.Probe
    if (-not $p) { $r.Ok = $false; $r.CantFix = "ffprobe can't read this file (damaged?)"; return $r }
    $fmtDur = Get-Prop $p.format 'duration'
    if ($fmtDur) { $r.Duration = [double]$fmtDur }
    $ext = [IO.Path]::GetExtension($path).ToLowerInvariant()
    $st = Split-Streams $p
    if ($st.Videos.Count -eq 0) { $r.Ok = $false; $r.CantFix = 'no picture track found'; return $r }
    $r.MainVideo = $st.Videos[0]; $r.Audio = $st.Audio; $r.Subs = $st.TextSubs
    if ($st.Covers.Count -gt 0) { $r.Cover = $st.Covers[0] }
    foreach ($ps in $st.PictureSubs) { $r.Notes += "picture subtitles ($(Get-Prop $ps 'codec_name')) left out - the phone can't show them" }
    if ($st.Videos.Count -gt 1) { $r.Notes += 'only the first picture track is kept' }

    $v = $r.MainVideo
    $r.VideoCodec = Get-Prop $v 'codec_name'
    $r.Width = Get-Prop $v 'width'; $r.Height = Get-Prop $v 'height'
    if ($r.Audio.Count -gt 0) { $r.AudioCodec = Get-Prop $r.Audio[0] 'codec_name' } else { $r.Notes += 'no sound track' }

    $boxes = @($sp.Boxes)
    $r.Problems = @(Get-SafeProblems $p $boxes $ext)
    if (Get-VideoProblem $v) { $r.EncodeVideo = $true }
    for ($i = 0; $i -lt $r.Audio.Count; $i++) { if (Get-AudioProblem $r.Audio[$i]) { $r.BadAudio += $i } }

    # Quality: shrink only when the file is bigger than the chosen size
    $q = $Qualities[$quality]
    if ($q -and $r.Duration -gt 0) {
        $targetBytes = ($q.VideoK + $q.AudioK) * 1000 / 8 * $r.Duration
        $tooTall = $r.Height -and ($r.Height -gt $q.Height * 1.05)
        if ($tooTall -or $r.Estimate -gt $targetBytes * 1.2) {
            $r.Shrink = $true; $r.EncodeVideo = $true; $r.Estimate = $targetBytes; $r.MaxHeight = $q.Height
        }
    }

    if ($r.Shrink) { $r.Actions += "shrink to $quality (H.264)" }
    elseif ($r.EncodeVideo) { $r.Actions += 're-encode picture to 8-bit H.264 (1080p at most)' }
    if ($r.BadAudio.Count -gt 0) { $r.Actions += 'convert the sound to AAC (5.1 stays 5.1, more is mixed to stereo)' }
    if ($r.Subs.Count -gt 0) { $r.Actions += "save $($r.Subs.Count) subtitle track(s) as .srt next to the video" }
    if ($r.Cover) { $r.Actions += 'save the cover as poster.jpg and strip it from the video' }
    # Too long for the phone in one piece: sent in parts (decided again on the finished file)
    if ($ext -eq '.mp4') { $r.IndexBytes = Get-Mp4IndexBytes $path }
    if (Test-NeedsSplit $r.Duration $r.IndexBytes) {
        $r.SplitParts = Get-PartCount $r.Duration $r.IndexBytes
        $r.Notes += Get-LengthProblem $r.Duration $r.IndexBytes
    }
    $r.NeedsWork = $r.Shrink -or ($r.Problems.Count -gt 0)
    if ($r.NeedsWork -and -not $r.EncodeVideo -and $r.BadAudio.Count -eq 0) { $r.Actions += 'copy into a Watch-safe MP4 (no quality loss)' }
    if (-not $r.NeedsWork) { $r.Actions += 'none - already Watch-safe, sent untouched' }
    if ($r.SplitParts -gt 0) { $r.Actions += ("send it in parts of about {0} (no re-encoding; each part gets its own index)" -f (Format-Hours $PartTargetSec)) }
    return $r
}

function Write-CheckResult($r, [string]$name) {
    Write-Host ''
    Write-Host "  $name" -ForegroundColor White
    if ($r.CantFix) { Write-Bad "    Can't send: $($r.CantFix)"; return }
    $h = '?'; if ($r.Height) { $h = "$($r.Height)p" }
    Write-Note ("    {0} {1} / {2} / {3:N0} min / {4}" -f $h, $r.VideoCodec, $r.AudioCodec, ($r.Duration / 60), (Format-Size (Get-Item -LiteralPath $r.Path).Length))
    if ($r.Problems.Count -eq 0) { Write-Good '    OK - already Watch-safe.' }
    foreach ($p in $r.Problems) { Write-Warn2 "    Not Watch-safe: $p" }
    foreach ($a in $r.Actions)  { Write-Host "    Fix: $a" }
    foreach ($n in $r.Notes)    { Write-Note "    Note: $n" }
}

# libx264 picture settings. $preset = 'veryfast' or 'medium'; $targetKbps = 0 for Original (CRF 20).
function Get-X264Args([string]$preset, [int]$targetKbps) {
    # Test hook: makes the fast try fail like a real ffmpeg error, so the fallback can be tested
    $use = $preset; if ($env:WATCH_TEST_BREAK_FAST -and $preset -ne 'medium') { $use = 'no-such-preset' }
    $a = @('-c:v', 'libx264', '-preset', $use, '-pix_fmt', 'yuv420p', '-profile:v', 'high', '-level:v', '4.1')
    if ($targetKbps -gt 0) {
        return $a + @('-b:v', "${targetKbps}k", '-maxrate', "$([int]($targetKbps * 1.5))k", '-bufsize', "$($targetKbps * 2)k")
    }
    return $a + @('-crf', '20')
}

# Test hook WATCH_TEST_HW: lets the tests run the hardware step on a PC without one.
#   ok     = a stand-in (libx264 ultrafast) makes a good file
#   fail   = ffmpeg errors out          unsafe = the file is 4:4:4 (fails the Watch-safe check)
#   big    = the file is far too big (fails the size check)
#   missing = the 1-second test says no hardware encoder
# Without the hook the real hardware settings are returned unchanged.
function Get-HwTestArgs([string[]]$real) {
    switch ("$env:WATCH_TEST_HW") {
        'ok'     { return @('-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-profile:v', 'high', '-level:v', '4.1', '-crf', '23') }
        'fail'   { return @('-c:v', 'no-such-encoder') }
        'unsafe' { return @('-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv444p', '-profile:v', 'high444', '-crf', '23') }
        'big'    { return @('-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-profile:v', 'high', '-level:v', '4.1', '-b:v', '4000k', '-minrate', '4000k', '-maxrate', '4000k', '-bufsize', '4000k', '-x264-params', 'nal-hrd=cbr:filler=1') }
    }
    return $real
}

# Does the graphics chip's encoder work on this PC? A 1-second test encode, run once per run.
# Sets $script:HwWhy (plain words) when it doesn't. $false when WATCH_HW_ENCODER=off.
function Test-HwEncoder {
    if ($null -ne $script:HwReady) { return $script:HwReady }
    $script:HwReady = $false; $script:HwWhy = $null
    if ($HwEncoder -eq 'off') { $script:HwWhy = 'it is turned off (WATCH_HW_ENCODER=off)'; return $false }
    if ($env:WATCH_TEST_HW) {
        $script:HwReady = ($env:WATCH_TEST_HW -ne 'missing')
        if (-not $script:HwReady) { $script:HwWhy = Get-HwProbeReason 'Unknown encoder' @() }
        return $script:HwReady
    }
    $a = @('-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=24', '-t', '1') +
        (Get-HwVideoArgs 0) + @('-f', 'null', 'NUL')
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $err = (& $script:Ffmpeg @a 2>&1 | ForEach-Object { "$_" }) -join "`n"; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $old }
    if ($code -eq 0) { $script:HwReady = $true; return $true }
    $codes = @()
    try { $codes = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { [int]$_.ConfigManagerErrorCode }) } catch {}
    $script:HwWhy = Get-HwProbeReason $err $codes
    return $false
}

# Says once per run which picture converter is used, in plain words.
function Write-EncoderChoice([string[]]$plan) {
    if ($script:EncoderSaid) { return }
    $script:EncoderSaid = $true
    Write-Note "  Picture converter: $(Get-EncoderLabel $plan[0])."
    if ($plan[0] -eq $HwEncoderName) { Write-Note '  (If it fails or its file is not Watch-safe, the processor takes over by itself.)' }
    elseif ($Encoder -eq 'fast' -and $script:HwWhy) { Write-Note "  The graphics chip's encoder is not used: $($script:HwWhy)." }
}

# Size check of a hardware-made file (see Get-HwSizeRefusal). Returns a reason, or $null.
function Get-HwFileRefusal([string]$path, [int]$targetKbps) {
    $p = Get-Probe $path
    $v = @((Split-Streams $p).Videos) | Select-Object -First 1
    if (-not $v) { return $null }
    $kbps = 0.0; $br = Get-Prop $v 'bit_rate'
    if ($br) { $kbps = [double]$br / 1000 }
    return Get-HwSizeRefusal $kbps ([int](Get-Prop $v 'width')) ([int](Get-Prop $v 'height')) $targetKbps
}

# Picture and sound bitrates (kbit/s) of a shrink: Watch-Shrink-Video's own (TargetVideoK /
# TargetAudioK on $r), else the quality's ($Qualities: 1080p / 720p).
function Get-FixKbps($r, [string]$quality) {
    $v = Get-Prop $r 'TargetVideoK'
    if ($v) { return @{ VideoK = [int]$v; AudioK = [int](Get-Prop $r 'TargetAudioK') } }
    $q = $Qualities[$quality]
    if (-not $q) { return @{ VideoK = 0; AudioK = 160 } }
    return @{ VideoK = $q.VideoK; AudioK = $q.AudioK }
}

# Runs ffmpeg for one file. Writes a Watch-safe MP4 into $outDir (always a temp folder). Returns its path.
# $preset = the picture encoder step: 'veryfast' / 'medium' (libx264) or $HwEncoderName (hardware).
function Invoke-Fix($r, [string]$quality, [string]$outDir, [string]$baseName, [string]$preset = 'medium') {
    Assert-SafeTarget $outDir
    if (-not (Test-Path -LiteralPath $outDir)) { [void](New-Item -ItemType Directory -Path $outDir -Force) }
    $out = Join-Path $outDir ($baseName + '.mp4')
    $a = @('-hide_banner', '-loglevel', 'error', '-stats', '-y', '-fflags', '+genpts')
    $a += @('-i', $r.Path, '-map', "0:$(Get-Prop $r.MainVideo 'index')")
    foreach ($s in $r.Audio) { $a += @('-map', "0:$(Get-Prop $s 'index')") }
    $a += @('-sn', '-dn', '-map_chapters', '-1')

    if ($r.EncodeVideo) {
        $h = $r.MaxHeight; $w = [int]([math]::Round($h * 16 / 9 / 2) * 2)
        $vf = "scale='min($w,iw)':'min($h,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2"
        $fps = Get-Prop $r 'FpsFilter'                 # Watch-Shrink-Video: 60 -> 30 frames per second
        if ($fps) { $vf += ",fps=$fps" }
        $a += @('-vf', $vf)
        $k = 0; if ($r.Shrink) { $k = (Get-FixKbps $r $quality).VideoK }
        if ($preset -eq $HwEncoderName) { $a += @(Get-HwTestArgs (Get-HwVideoArgs $k)) }
        else { $a += @(Get-X264Args $preset $k) }
    } else {
        $a += @('-c:v', 'copy')
    }
    # Sound: copy Watch-safe AAC tracks, convert the rest (all of them when shrinking)
    for ($i = 0; $i -lt $r.Audio.Count; $i++) {
        if ($r.Shrink -or ($r.BadAudio -contains $i)) {
            $ch = Get-SafeChannels ([int](Get-Prop $r.Audio[$i] 'channels'))
            $k = 160; if ($r.Shrink) { $k = (Get-FixKbps $r $quality).AudioK }
            if ($ch -eq 6) { $k = 384 }
            $a += @("-c:a:$i", 'aac', "-b:a:$i", "${k}k", "-ac:a:$i", "$ch")
        } else {
            $a += @("-c:a:$i", 'copy')
        }
    }
    $a += @('-movflags', '+faststart', '-max_muxing_queue_size', '4096', $out)

    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $script:Ffmpeg @a; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $old }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $out)) { throw "ffmpeg could not make $($r.Path) Watch-safe (code $code)" }
    return $out
}

# Invoke-Fix with the chosen encoder ($Encoder). A picture re-encode tries the graphics chip
# first when its test worked (Session 16), then libx264 veryfast, then medium (the old path):
# the next one runs when ffmpeg fails or the file is not Watch-safe (or, from the hardware,
# clearly too big). Sets $script:LastPreset (for the speed estimate). Returns the file's path.
function Invoke-FixWithFallback($r, [string]$quality, [string]$outDir, [string]$baseName) {
    $script:LastPreset = $null
    if (-not $r.EncodeVideo) { return (Invoke-Fix $r $quality $outDir $baseName) }
    $hw = $false; if ($Encoder -eq 'fast') { $hw = Test-HwEncoder }
    $plan = @(Get-EncoderPlan $Encoder $hw)
    Write-EncoderChoice $plan
    $k = 0; if ($r.Shrink) { $k = (Get-FixKbps $r $quality).VideoK }
    for ($i = 0; $i -lt $plan.Count; $i++) {
        $out = $null; $why = $null
        try { $out = Invoke-Fix $r $quality $outDir $baseName $plan[$i] }
        catch { $why = "$_" }
        if ($out) { $why = Get-WatchSafeRefusal $out $r $true }   # (too long in one piece is fixed after: Complete-WatchSafe splits it)
        if ($out -and -not $why -and $plan[$i] -eq $HwEncoderName) { $why = Get-HwFileRefusal $out $k }
        $step = Get-FallbackStep ([bool]$out) $why $i $plan.Count
        if ($step -eq 'done') {
            $script:LastPreset = $plan[$i]
            if ($i -gt 0 -or $plan[$i] -eq $HwEncoderName) { Write-Note "  Converted with $(Get-EncoderLabel $plan[$i])." }
            return $out
        }
        if ($out -and (Test-Path -LiteralPath $out)) { Remove-Item -LiteralPath $out -Force }
        if ($step -eq 'fail') { throw "ffmpeg could not make $($r.Path) Watch-safe ($why)" }
        if ($plan[$i] -eq $HwEncoderName) {
            Write-Warn2 "  The hardware converter didn't work ($why)."
            Write-Warn2 "  Trying again with $(Get-EncoderLabel $plan[$i + 1])..."
        } else {
            Write-Warn2 "  The fast converter didn't work ($why)."
            Write-Warn2 "  Trying again with the slower, proven setting ($($plan[$i + 1]))..."
        }
    }
}

# Runs ffmpeg quietly; the caller checks the files it made.
function Invoke-FfmpegQuiet([string[]]$a) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $script:Ffmpeg @a 2>&1 | Out-Null } finally { $ErrorActionPreference = $old }
}

function Test-NonEmpty([string]$path) { return ((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -gt 0) }

# Saves each text subtitle track as <baseName>.<lang>.srt in $outDir. Returns the files made.
# One ffmpeg pass for all tracks (one pass per track read a big file 30+ times); a track
# that pass misses is tried again on its own.
function Save-Subtitles($r, [string]$outDir, [string]$baseName) {
    $made = @()
    $names = Get-SubFileNames $baseName $r.Subs
    $dests = @(for ($i = 0; $i -lt $r.Subs.Count; $i++) { Join-Path $outDir $names[$i] })
    $a = @('-hide_banner', '-loglevel', 'error', '-y', '-i', $r.Path)
    for ($i = 0; $i -lt $r.Subs.Count; $i++) {
        Assert-SafeTarget $dests[$i]
        $a += @('-map', "0:$(Get-Prop $r.Subs[$i] 'index')", '-c:s', 'srt', $dests[$i])
    }
    Invoke-FfmpegQuiet $a
    for ($i = 0; $i -lt $r.Subs.Count; $i++) {
        $dest = $dests[$i]
        if (-not (Test-NonEmpty $dest)) {
            Invoke-FfmpegQuiet @('-hide_banner', '-loglevel', 'error', '-y', '-i', $r.Path, '-map', "0:$(Get-Prop $r.Subs[$i] 'index')", '-c:s', 'srt', $dest)
        }
        if (Test-NonEmpty $dest) { $made += Get-Item -LiteralPath $dest }
        else {
            if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
            Write-Note "  Note: subtitle track $($i + 1) could not be saved as .srt; left out."
        }
    }
    return ,$made
}

# Last check before sending: ffprobe the finished file. Throws a plain reason when it must not go.
# On success, copies the real codec/size/length into $r (for the json).
# How long the original's picture and sound last (end of the last packet),
# not counting subtitle tracks. Reads only the last minute of the file.
function Get-PlayLength([string]$path, [double]$formatDur) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $from = [math]::Max(0, [math]::Floor($formatDur - 60))
    $end = 0.0
    foreach ($sel in @('v:0', 'a')) {
        $out = & $script:Ffprobe -v error -read_intervals "$from%" -select_streams $sel `
            -show_entries packet=pts_time,duration_time -of csv=p=0 $path 2>$null
        foreach ($line in @($out)) {
            $parts = "$line".Split(',')
            $t = 0.0; $len = 0.0
            if (-not [double]::TryParse($parts[0], [Globalization.NumberStyles]::Float, $inv, [ref]$t)) { continue }
            if ($parts.Count -gt 1) { [void][double]::TryParse($parts[1], [Globalization.NumberStyles]::Float, $inv, [ref]$len) }
            if ($t + $len -gt $end) { $end = $t + $len }
        }
    }
    if ($end -gt 0) { return $end }
    return $formatDur
}

# Why a finished file must not be sent (the ffprobe send gate), or $null when it is fine.
# $noLimits: don't apply the length limits (the file is about to be split into parts).
function Get-WatchSafeRefusal([string]$path, $r, [bool]$noLimits = $false) {
    $p = Get-Probe $path
    $ext = [IO.Path]::GetExtension($path).ToLowerInvariant()
    $boxes = @(); if ($p -and $ext -eq '.mp4') { $boxes = Get-Mp4BoxOrder $path }
    $ix = -1.0; if (-not $noLimits) { $ix = Get-Mp4IndexBytes $path }
    $why = Get-SendRefusal $p $boxes $ext $r.Duration $ix
    if ($why) {
        # Subtitle tracks can run a few seconds past the picture; they are left out, so measure without them
        $playLen = Get-PlayLength $r.Path $r.Duration
        if ($playLen -ne $r.Duration) { $why = Get-SendRefusal $p $boxes $ext $playLen $ix }
    }
    return $why
}

function Confirm-WatchSafe([string]$path, $r, [switch]$NoLimits) {
    $why = Get-WatchSafeRefusal $path $r ([bool]$NoLimits)
    if ($why) { throw "NOT SENT - $why." }
    $p = Get-Probe $path
    $st = Split-Streams $p
    $v = $st.Videos[0]
    $r.VideoCodec = Get-Prop $v 'codec_name'; $r.Width = Get-Prop $v 'width'; $r.Height = Get-Prop $v 'height'
    $r.AudioCodec = $null; if ($st.Audio.Count -gt 0) { $r.AudioCodec = Get-Prop $st.Audio[0] 'codec_name' }
    $r.Duration = [double](Get-Prop $p.format 'duration')
    Write-Good '  Checked: Watch-safe, same length as the original.'
}

# Saves the cover picture to $posterPath. $false when it can't.
function Save-Cover($r, [string]$posterPath) {
    Assert-SafeTarget $posterPath
    $idx = Get-Prop $r.Cover 'index'
    $a = @('-hide_banner', '-loglevel', 'error', '-y', '-i', $r.Path, '-map', "0:$idx", '-frames:v', '1')
    if ((Get-Prop $r.Cover 'codec_name') -eq 'mjpeg') { $a += @('-c', 'copy') }
    $a += $posterPath
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $script:Ffmpeg @a 2>&1 | Out-Null; $ok = ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $old }
    return ($ok -and (Test-Path -LiteralPath $posterPath))
}
#endregion

#---------------------------------------------------------------------------
# region  TMDB  (details and posters; the key is never shown or logged)
#---------------------------------------------------------------------------
$script:TmdbKey = $null
$script:TmdbOff = $false

# Reads the key once. Without one, titles go with what the file name says.
function Initialize-Tmdb {
    $script:TmdbOff = $true
    if ($env:WATCH_TMDB -eq 'off') { Write-Note '  TMDB is off (WATCH_TMDB=off).'; return }
    if (-not (Test-Path -LiteralPath $TmdbKeyFile)) {
        Write-Warn2 '  No TMDB key (private\tmdb-key.txt): titles go without TMDB posters and details.'
        return
    }
    $k = ([IO.File]::ReadAllText($TmdbKeyFile)).Trim()
    if (-not $k) { Write-Warn2 '  private\tmdb-key.txt is empty: titles go without TMDB details.'; return }
    $script:TmdbKey = $k
    $script:TmdbOff = $false
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    if (-not (Test-Path -LiteralPath $TmdbCache)) { [void](New-Item -ItemType Directory -Path $TmdbCache -Force) }
    Write-Note '  TMDB key found (not shown). Lookups are cached in private\tmdb-cache.'
}

# Never let the key reach the screen or the log
function Hide-Key([string]$text) {
    if ($script:TmdbKey) { return $text.Replace($script:TmdbKey, '***') }
    return $text
}

function Get-Hash([string]$text) {
    $sha = [Security.Cryptography.SHA1]::Create()
    $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}

function New-WebClient {
    $wc = New-Object Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers['User-Agent'] = 'Watch-Phone-Sync'
    return $wc
}

# Downloads one API answer. $null when TMDB can't be reached or has nothing.
function Invoke-TmdbWeb([string]$rel) {
    $url = "https://api.themoviedb.org/3/$rel"
    $wc = New-WebClient
    if ($script:TmdbKey.Length -gt 40) { $wc.Headers['Authorization'] = "Bearer $($script:TmdbKey)" }
    else {
        $sep = '?'; if ($url.Contains('?')) { $sep = '&' }
        $url += $sep + 'api_key=' + $script:TmdbKey
    }
    for ($try = 1; $try -le 3; $try++) {
        try { return $wc.DownloadString($url) }
        catch {
            $msg = Hide-Key ([string]$_.Exception.Message)
            if ($msg -match '\(429\)' -and $try -lt 3) { Start-Sleep -Seconds 2; continue }
            if ($msg -match '\(404\)') { return $null }
            if ($msg -match '\(401\)') {
                Write-Bad '  TMDB did not accept the key in private\tmdb-key.txt. Carrying on without TMDB.'
            } else {
                Write-Warn2 '  Could not reach TMDB (no internet?). Carrying on without it.'
                Write-Note "  ($msg)"
            }
            $script:TmdbOff = $true
            return $null
        }
    }
    return $null
}

# One TMDB answer as an object, from the cache when it's there.
function Get-Tmdb([string]$path, [hashtable]$query) {
    if ($script:TmdbOff) { return $null }
    $parts = @()
    foreach ($k in ($query.Keys | Sort-Object)) { $parts += ($k + '=' + [Uri]::EscapeDataString([string]$query[$k])) }
    $rel = $path
    if ($parts.Count -gt 0) { $rel += '?' + ($parts -join '&') }
    $cacheFile = Join-Path $TmdbCache ((Get-Hash $rel) + '.json')
    if (Test-Path -LiteralPath $cacheFile) {
        $text = [IO.File]::ReadAllText($cacheFile, [Text.Encoding]::UTF8)
    } else {
        $text = Invoke-TmdbWeb $rel
        if (-not $text) { return $null }
        [IO.File]::WriteAllText($cacheFile, $text, (New-Object Text.UTF8Encoding($false)))
    }
    try { return ($text | ConvertFrom-Json) } catch { return $null }
}

# Saves a TMDB picture (cached too). $size: w300 / w780 / w1280. $true when saved.
function Save-TmdbImage([string]$tmdbPath, [string]$size, [string]$dest) {
    if (-not $tmdbPath -or -not $script:TmdbKey) { return $false }
    $cached = Join-Path $TmdbCache ("img-$size-" + $tmdbPath.TrimStart('/'))
    if (-not (Test-Path -LiteralPath $cached)) {
        try { (New-WebClient).DownloadFile("https://image.tmdb.org/t/p/$size$tmdbPath", $cached) }
        catch {
            if (Test-Path -LiteralPath $cached) { Remove-Item -LiteralPath $cached -Force }
            Write-Warn2 '  Could not download a picture from TMDB.'
            return $false
        }
    }
    Assert-SafeTarget $dest
    Copy-Item -LiteralPath $cached -Destination $dest -Force
    return $true
}

# "Harry Potter and the Sorcerer's Stone" -> "harrypotterandthesorcerersstone"
function Get-MatchKey([string]$s) { return ((Fold $s) -replace '[^a-z0-9]', '') }

# Picks the search result that is this title: same year (give or take 1), same name first.
# With no year in the file name, only an exact name counts.
function Select-TmdbHit($res, [string]$title, $year, [string]$nameField, [string]$dateField) {
    $want = Get-MatchKey $title
    $first = $null
    foreach ($r in @(Get-Prop $res 'results')) {
        if ($null -eq $r) { continue }
        $y = $null
        if ([string](Get-Prop $r $dateField) -match '^(\d{4})') { $y = [int]$Matches[1] }
        if ($year -and -not $y) { continue }
        if ($year -and [math]::Abs($y - $year) -gt 1) { continue }
        foreach ($n in @((Get-Prop $r $nameField), (Get-Prop $r ('original_' + $nameField)))) {
            if ($n -and (Get-MatchKey $n) -eq $want) { return $r }
        }
        if ($year -and $null -eq $first) { $first = $r }
    }
    return $first
}

# The US rating ("PG-13", "TV-14") from TMDB's list of countries
function Get-UsRating($results, [string]$listField, [string]$valueField) {
    foreach ($c in @($results)) {
        if ($null -eq $c -or (Get-Prop $c 'iso_3166_1') -ne 'US') { continue }
        $entries = @($c); if ($listField) { $entries = @(Get-Prop $c $listField) }
        foreach ($e in $entries) {
            $v = [string](Get-Prop $e $valueField)
            if ($v) { return $v }
        }
    }
    return $null
}

function Get-Names($list, [int]$max) {
    $out = @()
    foreach ($p in @($list)) {
        if ($null -eq $p) { continue }
        $n = Get-Prop $p 'name'
        if ($n) { $out += [string]$n }
        if ($out.Count -ge $max) { break }
    }
    return ,$out
}

function Get-TmdbRating($d) {
    if (-not (Get-Prop $d 'vote_count')) { return $null }
    return [math]::Round([double](Get-Prop $d 'vote_average'), 1)
}

# The movie's TMDB details, or $null when there's no match.
function Get-MovieMeta($item) {
    if ($script:TmdbOff) { return $null }
    # No year (Marvel Studios Legends "Thor", "Apocalypse"): a search would match the wrong film
    if (-not $item.Year) { Write-Note '  TMDB: no year in the name, not looked up.'; return $null }
    $q = @{ query = $item.Title; include_adult = 'false' }
    if ($item.Year) { $q['year'] = $item.Year }
    $hit = Select-TmdbHit (Get-Tmdb 'search/movie' $q) $item.Title $item.Year 'title' 'release_date'
    if (-not $hit -and $item.Year) {
        $q.Remove('year')
        $hit = Select-TmdbHit (Get-Tmdb 'search/movie' $q) $item.Title $item.Year 'title' 'release_date'
    }
    $d = $null
    if ($hit) { $d = Get-Tmdb ('movie/' + (Get-Prop $hit 'id')) @{ append_to_response = 'credits,release_dates' } }
    if (-not $d) { Write-Note '  TMDB: no match.'; return $null }
    $credits = Get-Prop $d 'credits'
    $directors = @(@(Get-Prop $credits 'crew') | Where-Object { $_ -and (Get-Prop $_ 'job') -eq 'Director' } |
        ForEach-Object { [string](Get-Prop $_ 'name') } | Select-Object -Unique)
    $director = $null; if ($directors.Count -gt 0) { $director = $directors -join ', ' }
    $coll = Get-Prop $d 'belongs_to_collection'
    $collName = $null; if ($coll) { $collName = [string](Get-Prop $coll 'name') }
    Write-Good ('  TMDB: matched "{0}" ({1}).' -f (Get-Prop $d 'title'), (Get-Prop $d 'release_date'))
    return @{
        Overview = [string](Get-Prop $d 'overview'); Genres = (Get-Names (Get-Prop $d 'genres') 10)
        Runtime = Get-Prop $d 'runtime'; Rating = (Get-TmdbRating $d)
        ContentRating = (Get-UsRating (Get-Prop (Get-Prop $d 'release_dates') 'results') 'release_dates' 'certification')
        Director = $director; Cast = (Get-Names (Get-Prop $credits 'cast') 10); Collection = $collName
        Poster = [string](Get-Prop $d 'poster_path'); Backdrop = [string](Get-Prop $d 'backdrop_path')
    }
}

# The show's TMDB details (and its id for season lookups), or $null.
function Get-ShowMeta($item) {
    if ($script:TmdbOff) { return $null }
    $q = @{ query = $item.Title; include_adult = 'false' }
    if ($item.Year) { $q['first_air_date_year'] = $item.Year }
    $hit = Select-TmdbHit (Get-Tmdb 'search/tv' $q) $item.Title $item.Year 'name' 'first_air_date'
    $d = $null
    if ($hit) { $d = Get-Tmdb ('tv/' + (Get-Prop $hit 'id')) @{ append_to_response = 'content_ratings,credits' } }
    if (-not $d) { Write-Note '  TMDB: no match for the show.'; return $null }
    Write-Good ('  TMDB: matched the show "{0}".' -f (Get-Prop $d 'name'))
    return @{
        Id = Get-Prop $d 'id'
        Overview = [string](Get-Prop $d 'overview'); Genres = (Get-Names (Get-Prop $d 'genres') 10)
        Rating = (Get-TmdbRating $d)
        ContentRating = (Get-UsRating (Get-Prop (Get-Prop $d 'content_ratings') 'results') $null 'rating')
        Cast = (Get-Names (Get-Prop (Get-Prop $d 'credits') 'cast') 10)
        Poster = [string](Get-Prop $d 'poster_path'); Backdrop = [string](Get-Prop $d 'backdrop_path')
    }
}

# Episode number -> TMDB episode, for one season. Empty when there's nothing.
function Get-SeasonEpisodes($showMeta, [int]$season) {
    $map = @{}
    if (-not $showMeta) { return $map }
    $d = Get-Tmdb "tv/$($showMeta.Id)/season/$season" @{}
    foreach ($e in @(Get-Prop $d 'episodes')) {
        if ($null -ne $e) { $map[[int](Get-Prop $e 'episode_number')] = $e }
    }
    return $map
}
#endregion

#---------------------------------------------------------------------------
# region  JSON FILES  (CLAUDE.md section 5)
#---------------------------------------------------------------------------
function ConvertTo-Json2($o) { return ($o | ConvertTo-Json -Depth 5) }

# A value from TMDB's details, or $fallback when there is no match or no value
function Get-Meta($meta, [string]$name, $fallback) {
    if ($meta -and $null -ne $meta[$name] -and "$($meta[$name])" -ne '') { return $meta[$name] }
    return $fallback
}

# The folder's collection wins when it's numbered (story order);
# otherwise TMDB's ("Harry Potter Collection") beats a category folder like "Family".
function Get-Collection($item, $meta) {
    $ordered = Get-Prop $item 'OrderCollection'
    if ($ordered) { return $ordered }
    if ($item.Collection -and $item.Number) { return $item.Collection }
    return (Get-Meta $meta 'Collection' $item.Collection)
}

# $parts: the parts list (ConvertTo-PartsJson) when the movie went in parts, else $null.
function New-MovieJson($item, $r, [string]$videoName, [bool]$hasPoster, [double]$bytes, $meta, [bool]$hasBackdrop, $parts = $null) {
    $ac = $r.AudioCodec; $vc = $r.VideoCodec; $w = $r.Width; $h = $r.Height   # measured on the sent file
    $poster = $null; if ($hasPoster) { $poster = 'poster.jpg' }
    $backdrop = $null; if ($hasBackdrop) { $backdrop = 'backdrop.jpg' }
    $runtime = [int][math]::Round($r.Duration / 60)
    if ($runtime -le 0) { $runtime = Get-Meta $meta 'Runtime' $null }
    $o = [ordered]@{
        schema = 1; id = $item.Id; title = $item.Title; year = $item.Year
        collection = (Get-Collection $item $meta); collectionNumber = $item.Number
        overview = (Get-Meta $meta 'Overview' ''); genres = @(Get-Meta $meta 'Genres' @()); runtimeMin = $runtime
        rating = (Get-Meta $meta 'Rating' $null); contentRating = (Get-Meta $meta 'ContentRating' $null)
        director = (Get-Meta $meta 'Director' $null); cast = @(Get-Meta $meta 'Cast' @())
        poster = $poster; backdrop = $backdrop; file = $videoName
        width = $w; height = $h; videoCodec = $vc; audioCodec = $ac
        bytes = [long]$bytes; sentAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
        source = $item.Source
    }
    # In marvel-orders.txt: release number, and the story number next to it (Session 15)
    if (Get-Prop $item 'OrderCollection') {
        $o['collectionNumber'] = Get-Prop $item 'ReleaseNo'
        $o.Insert(6, 'collectionNumberChrono', (Get-Prop $item 'StoryNo'))
    }
    if ($parts) { $o['parts'] = @($parts) }
    return ConvertTo-Json2 $o
}

function New-ShowJson($item, $meta, [bool]$hasPoster, [bool]$hasBackdrop) {
    $poster = $null; if ($hasPoster) { $poster = 'poster.jpg' }
    $backdrop = $null; if ($hasBackdrop) { $backdrop = 'backdrop.jpg' }
    $o = [ordered]@{ schema = 1; id = $item.ShowName; title = $item.Title; year = $item.Year
        overview = (Get-Meta $meta 'Overview' ''); genres = @(Get-Meta $meta 'Genres' @())
        contentRating = (Get-Meta $meta 'ContentRating' $null); rating = (Get-Meta $meta 'Rating' $null)
        cast = @(Get-Meta $meta 'Cast' @()); poster = $poster; backdrop = $backdrop }
    return ConvertTo-Json2 $o
}

# $tmdbEp: TMDB's episode, or $null. The file's own episode title wins over TMDB's.
function New-EpisodeJson($item, $ep, $r, [string]$videoName, $tmdbEp, [string]$still, $parts = $null) {
    $code = 'S{0:D2}E{1:D2}' -f $ep.Season, $ep.Episode
    $title = $ep.Title
    $tmdbName = [string](Get-Prop $tmdbEp 'name')
    if ($tmdbName -and $title -eq "Episode $($ep.Episode)") { $title = $tmdbName }
    $runtime = [int][math]::Round($r.Duration / 60)
    if ($runtime -le 0) { $runtime = Get-Prop $tmdbEp 'runtime' }
    $airDate = [string](Get-Prop $tmdbEp 'air_date'); if (-not $airDate) { $airDate = $null }
    if (-not $still) { $still = $null }
    $o = [ordered]@{ schema = 1; id = "$($item.ShowName)/$code"; title = $title
        season = $ep.Season; episode = $ep.Episode; overview = [string](Get-Prop $tmdbEp 'overview')
        runtimeMin = $runtime; airDate = $airDate; still = $still; file = $videoName }
    # A season in marvel-orders.txt: its collection and both numbers (Session 15)
    $ordered = Get-Prop $item 'OrderCollection'
    if ($ordered) {
        $o['collection'] = $ordered
        $o['collectionNumber'] = Get-Prop $item 'ReleaseNo'
        $o['collectionNumberChrono'] = Get-Prop $item 'StoryNo'
    }
    if ($parts) { $o['parts'] = @($parts) }
    return ConvertTo-Json2 $o
}
#endregion

#---------------------------------------------------------------------------
# region  DELIVERY  (phone via /data/local/tmp, or the dry-run folder)
#---------------------------------------------------------------------------

# Removes a title folder that's already there (only after Jordan said yes).
function Remove-Target([string]$rel) {
    if ($DryRoot) {
        $p = Join-Path $DryRoot $rel
        Assert-SafeTarget $p
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
        return
    }
    [void](Invoke-Phone ("rm -rf " + (Q "$PhoneRoot/$rel")))
}

# The last safety check (every video file, right before it goes): a video longer than the length
# limit, or whose MP4 index is over the index limit, will not play on the phone. Returns the
# plain reason it must not go ("NOT SENT - <file>: ..."), or $null when it may go.
function Get-VideoSendRefusal([string]$local, [string]$name) {
    $ext = [IO.Path]::GetExtension($name).ToLowerInvariant()
    if ($VideoExts -notcontains $ext) { return $null }
    $why = $null
    $p = Get-Probe $local
    $d = $null; if ($p) { $d = Get-Prop $p.format 'duration' }
    if (-not $d) { $why = "its length could not be read, so it may be too long for the phone's player" }
    else {
        $ix = 0.0; if ($ext -eq '.mp4' -or $ext -eq '.m4v') { $ix = Get-Mp4IndexBytes $local }
        $why = Get-LengthProblem ([double]$d) $ix
    }
    if (-not $why) { return $null }
    return "NOT SENT - $name ($local) is $why. It would not play on the phone, so it was not sent."
}

# Throws the reason when any video file of a prepared title (one file or all its parts) must not
# go. Run before the first file of the title is sent, so a refused title is not sent half.
function Assert-VideoSendable($prep, [string]$baseName) {
    $files = @(); if ($prep.Parts) { $files = @($prep.Parts | ForEach-Object { @{ Path = $_.Path; Name = $_.Name } }) }
    else { $files = @(@{ Path = $prep.Path; Name = "$baseName.mp4" }) }
    foreach ($f in $files) {
        $why = Get-VideoSendRefusal $f.Path $f.Name
        if ($why) { throw $why }
    }
}

# A title that is replaced: the old copy on the phone is removed only when the first new file
# goes into its folder (after every check passed), so a refused title keeps the old copy.
$script:ReplaceDir = $null
function Clear-ReplacedCopy([string]$rel) {
    $d = $script:ReplaceDir
    if (-not $d -or ($rel -ne $d -and -not $rel.StartsWith("$d/"))) { return }
    $script:ReplaceDir = $null
    Write-Note '  Replacing the copy that is there.'
    Remove-Target $d
}

# Copies one local file to <target>/<rel>/<name>: as name.part, renamed at the end.
# A video file goes only after the last safety check (Get-VideoSendRefusal).
function Send-File([string]$local, [string]$rel, [string]$name) {
    $why = Get-VideoSendRefusal $local $name
    if ($why) { throw $why }
    Clear-ReplacedCopy $rel
    if ($DryRoot) {
        $dir = Join-Path $DryRoot $rel
        Assert-SafeTarget $dir
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        $part = Join-Path $dir "$name.part"
        Copy-Item -LiteralPath $local -Destination $part -Force
        Move-Item -LiteralPath $part -Destination (Join-Path $dir $name) -Force
        return
    }
    $dest = "$PhoneRoot/$rel"
    $tmp = "$PhoneTmp/xfer"
    [void](Invoke-Phone ("mkdir -p " + (Q $PhoneTmp) + " " + (Q $dest)))
    $r = Invoke-Adb push $local $tmp
    if ($r.Code -ne 0) { throw ("Couldn't copy $name to the phone: " + ($r.Out -join ' ')) }
    $cmd = "cp " + (Q $tmp) + " " + (Q "$dest/$name.part") + " && mv -f " + (Q "$dest/$name.part") + " " + (Q "$dest/$name") + " && rm -f " + (Q $tmp) + " && echo done"
    $m = Invoke-Phone $cmd
    if (-not ($m.Out -contains 'done')) { throw ("Couldn't save $name on the phone: " + ($m.Out -join ' ')) }
}

# Writes text as <rel>/<name> (atomic, like the app's .state files)
function Send-Text([string]$text, [string]$rel, [string]$name) {
    $local = Join-Path $WorkDir ('text-' + $name)
    Write-Utf8 $local $text
    Send-File $local $rel $name
    Remove-Item -LiteralPath $local -Force
}
#endregion

#---------------------------------------------------------------------------
# region  MENUS
#---------------------------------------------------------------------------
function Get-SelectedBytes($items) {
    $t = 0.0
    foreach ($i in $items) { if ($i.Selected) { $t += $i.Bytes } }
    return $t
}

function Write-Totals($items, $info) {
    $sel = Get-SelectedBytes $items
    $count = @($items | Where-Object { $_.Selected }).Count
    $total = $info.Used + $sel
    $color = 'Green'; if ($total -gt $CapBytes * 0.9) { $color = 'Yellow' }
    Write-Host ("  Picked: {0} ({1})   Already there: {2}   Total: {3} of {4} cap" -f `
        $count, (Format-Size $sel), (Format-Size $info.Used), (Format-Size $total), (Format-Size $CapBytes)) -ForegroundColor $color
    if ($null -ne $info.Free) { Write-Note ("  Free space where it goes: {0}" -f (Format-Size $info.Free)) }
}

# Searchable multi-select. Returns the picked items, or @() to stop.
# $useCap: refuse picks that would go over the 50 GB cap (sending only).
# $keepOrder: list the items in the order given (Watch-Shrink-Video: biggest first).
function Select-Titles($items, $info, [string]$heading = 'Pick what goes to the phone', [bool]$useCap = $true, [bool]$keepOrder = $false) {
    $filter = ''
    $original = @($items)               # picked titles are returned in this (scan) order
    if (-not $keepOrder) { $items = @(Get-MenuOrder $items) }
    # Library tag column ("[Marvel]", "[Movies]", "[TV]"), all the same width so rows line up
    $tagWidth = 0
    foreach ($it in $items) { $t = [string](Get-Prop $it 'LibraryTag'); if ($t.Length -gt $tagWidth) { $tagWidth = $t.Length } }
    $searchHelp = 'Words: search (title, collection)'
    if ($tagWidth -gt 0) { $searchHelp = 'Words: search (title, collection, library: marvel, movies, tv)' }
    $screen = Get-ScreenWidth
    while ($true) {
        $shown = @($items)
        if ($filter) {
            $words = @((Fold $filter) -split '\s+' | Where-Object { $_ })
            $shown = @($items | Where-Object { $it = $_; @($words | Where-Object { $it.Search -notlike "*$_*" }).Count -eq 0 })
        }
        Write-Title $heading
        if ($filter) { Write-Note "  Search: '$filter'   (C clears it)" }
        if ($shown.Count -eq 0) { Write-Warn2 '  Nothing matches.' }
        $lastGroup = $null
        for ($i = 0; $i -lt $shown.Count; $i++) {
            $it = $shown[$i]
            $grp = Get-Prop $it 'Group'
            if ($grp -and $grp -ne $lastGroup) { Write-Host ("  --- {0} ---" -f $grp) -ForegroundColor Cyan; $lastGroup = $grp }
            $mark = '[ ]'; $c = 'Gray'
            if ($it.Selected) { $mark = '[x]'; $c = 'Green' }
            $tag = ''; if ($it.OnPhone -and $useCap) { $tag = '  (on phone)'; if (-not $it.Selected) { $c = 'DarkGray' } }
            $lib = ''; if ($tagWidth -gt 0) { $lib = ([string](Get-Prop $it 'LibraryTag')).PadRight($tagWidth) + ' ' }
            # 4 number + 1 + 3 mark + 1 + 9 size + 2 = 20 characters before the tag
            $label = Limit-Text $it.Label ($screen - 21 - $lib.Length - $tag.Length)
            Write-Host ('{0,4} {1} ' -f ($i + 1), $mark) -NoNewline -ForegroundColor DarkCyan
            Write-Host ('{0,9}  {1}{2}{3}' -f (Format-Size $it.Bytes), $lib, $label, $tag) -ForegroundColor $c
        }
        Write-Host ''
        if ($useCap) { Write-Totals $items $info }
        else { Write-Host ("  Picked: {0} ({1})" -f @($items | Where-Object { $_.Selected }).Count, (Format-Size (Get-SelectedBytes $items))) -ForegroundColor Green }
        Write-Host ''
        Write-Note "  Numbers pick or un-pick: 3   1,4,7   10-15      $searchHelp"
        Write-Note '  A = pick all shown   N = un-pick all   S = show picked   C = clear search'
        Write-Note '  D = done, go on      Q = quit'
        $ans = (Read-Host '  Choose').Trim()
        if ($ans -eq '') { continue }
        if ($ans -ieq 'Q') { return @() }
        if ($ans -ieq 'D') {
            $picked = @($original | Where-Object { $_.Selected })
            if ($picked.Count -eq 0) { Write-Warn2 '  Nothing picked yet.'; continue }
            return $picked
        }
        if ($ans -ieq 'C') { $filter = ''; continue }
        if ($ans -ieq 'N') { foreach ($it in $items) { $it.Selected = $false }; continue }
        if ($ans -ieq 'S') {
            Write-Title 'Picked'
            foreach ($it in ($items | Where-Object { $_.Selected })) { Write-Host ('  {0,9}  {1}' -f (Format-Size $it.Bytes), $it.Label) }
            [void](Read-Host '  Press Enter to go back')
            continue
        }
        $targets = $null
        if ($ans -ieq 'A') { $targets = @($shown | Where-Object { -not $_.Selected }) }
        else {
            $nums = Parse-Numbers $ans $shown.Count
            if ($null -ne $nums) {
                if ($nums.Count -eq 0) { Write-Warn2 '  Those numbers are not on the list.'; continue }
                $targets = @($nums | ForEach-Object { $shown[$_ - 1] })
            }
        }
        if ($null -eq $targets) { $filter = $ans; continue }
        foreach ($it in $targets) {
            if ($it.Selected -and $ans -ine 'A') { $it.Selected = $false; continue }
            # Duplicate check is for sending only; Remove-list items have no DupKey.
            $twin = $null
            $key = Get-Prop $it 'DupKey'
            if ($useCap -and $key) {
                $twin = @($items | Where-Object { $_.Selected -and (Get-Prop $_ 'DupKey') -eq $key -and $_ -ne $it }) | Select-Object -First 1
            }
            if ($twin) {
                Write-Bad ("  Not picked: {0} from {1} - the same title is already picked from {2} ({3})." -f `
                    $it.Label, (Get-ItemLibrary $it), (Get-ItemLibrary $twin), $twin.Source)
                continue
            }
            $after = $info.Used + (Get-SelectedBytes $items) + $it.Bytes
            if ($useCap -and $after -gt $CapBytes) {
                Write-Bad ("  Not picked: {0} - it would go over the {1} cap." -f $it.Label, (Format-Size $CapBytes))
                continue
            }
            $it.Selected = $true
        }
    }
}

function Read-Quality {
    Write-Title 'Quality'
    Write-Host '  1  Original      full quality (copied untouched if already Watch-safe, 1080p at most)'
    Write-Host '  2  1080p         about 4 Mbps, roughly 1.8 GB per hour'
    Write-Host '  3  720p small    about 2 Mbps, roughly 0.9 GB per hour'
    Write-Note '  Files already smaller than the choice are not re-encoded.'
    while ($true) {
        $a = (Read-Host '  Choose 1, 2 or 3 (Enter = 1)').Trim()
        if ($a -eq '' -or $a -eq '1') { return 'Original' }
        if ($a -eq '2') { return '1080p' }
        if ($a -eq '3') { return '720p' }
    }
}
#endregion

#---------------------------------------------------------------------------
# region  SEND
#---------------------------------------------------------------------------

# Every file of every picked item: check, fix if needed, send. Returns how many items went.
function Send-Items($picked, $info) {
    $sent = 0
    $usedNow = $info.Used
    $shows = @{}
    foreach ($item in $picked) {
        Write-Step "$($item.Label)"
        $script:ReplaceDir = $null
        if ($item.OnPhone) { $script:ReplaceDir = $item.PhoneDir }   # removed when the first new file goes (Clear-ReplacedCopy)
        try {
            if ($item.Kind -eq 'Movie') { $bytes = Send-Movie $item $usedNow }
            elseif ($item.Kind -eq 'YouTube') { $bytes = Send-YouTubeVideo $item $usedNow $shows }
            else { $bytes = Send-Season $item $usedNow $shows }
            if ($bytes -gt 0) { $usedNow += $bytes; $sent++ ; Write-Good ("  Sent ({0})." -f (Format-Size $bytes)) }
        } catch {
            Write-Bad "  $($_.Exception.Message)"
            if ($script:ReplaceDir) { Write-Note '  The copy already on the phone was left as it was.' }
            Write-Bad '  This title was not sent; the rest carry on.'
        }
        $script:ReplaceDir = $null
    }
    return $sent
}

# Makes one file Watch-safe in $stage (untouched when it already is), checks it with ffprobe,
# and saves its subtitles as .srt. A video too long for the phone in one piece is split into
# parts in $stage (Session 23). $chapters = chapter starts (seconds) to cut at; $null = the
# file's own. Returns @{ Path; Result; Poster; Subs; Parts ($null, or the parts in order) }
function Prepare-File($file, [string]$stage, [string]$baseName, [string]$phoneDir, $chapters = $null) {
    $r = Test-Media $file.FullName $script:Quality
    if ($r.CantFix) { throw $r.CantFix }
    $staged = Get-StagedFile $file $phoneDir $baseName $script:Quality
    if ($staged) {
        Write-Note "  Using the copy pre-converted in $StageRoot (no converting now)."
        if ($staged.Parts) {
            Write-Note "  It is in $(@($staged.Parts).Count) parts already."
            Confirm-Parts $staged.Parts $r
            return @{ Path = $staged.Video; Result = $r; Poster = $staged.Poster; Subs = $staged.Subs; Parts = $staged.Parts }
        }
        $parts = Complete-WatchSafe $staged.Video $r $stage $baseName $chapters
        return @{ Path = $staged.Video; Result = $r; Poster = $staged.Poster; Subs = $staged.Subs; Parts = $parts }
    }
    foreach ($p in $r.Problems) { Write-Warn2 "  Found: $p" }
    foreach ($n in $r.Notes) { Write-Note "  Note: $n" }
    $poster = $null
    if ($r.Cover) {
        $pp = Join-Path $stage 'poster.jpg'
        if (Save-Cover $r $pp) { $poster = $pp; Write-Note '  Saved the cover as poster.jpg.' }
    }
    $subs = @(); if ($r.Subs.Count -gt 0) { $subs = Save-Subtitles $r $stage $baseName }
    $out = $file.FullName
    if ($r.NeedsWork) {
        foreach ($a in $r.Actions) { Write-Host "  Fixing: $a" }
        if ($r.EncodeVideo) { Write-Note ('  Re-encoding takes a while (roughly as long as the film on a fast PC).') }
        $out = Invoke-FixWithFallback $r $script:Quality $stage $baseName
    } else { Write-Note '  Already Watch-safe: sent untouched.' }
    $parts = Complete-WatchSafe $out $r $stage $baseName $chapters ($out -ne $file.FullName)
    return @{ Path = $out; Result = $r; Poster = $poster; Subs = $subs; Parts = $parts }
}

# Size of the prepared video: the one file, or all its parts together.
function Get-PrepBytes($prep) {
    if ($prep.Parts) { $t = 0.0; foreach ($p in $prep.Parts) { $t += $p.Bytes }; return $t }
    return [double](Get-Item -LiteralPath $prep.Path).Length
}

# Sends the prepared video as <base>.mp4, or each part as <base>.part01.mp4 ...
# Returns @{ Name (the json "file": the first part when in parts); Bytes; Parts (json list or $null) }
function Send-Video($prep, [string]$phoneDir, [string]$baseName) {
    if (-not $prep.Parts) {
        $v = Get-Item -LiteralPath $prep.Path
        Write-Host "  Sending $baseName.mp4 ($(Format-Size $v.Length))..."
        Send-File $v.FullName $phoneDir "$baseName.mp4"
        return @{ Name = "$baseName.mp4"; Bytes = [double]$v.Length; Parts = $null }
    }
    $n = 0; $all = @($prep.Parts)
    foreach ($p in $all) {
        $n++
        Write-Host ("  Sending part {0} of {1}: {2} ({3}, {4})..." -f $n, $all.Count, $p.Name, (Format-Duration $p.DurationSec), (Format-Size $p.Bytes))
        Send-File $p.Path $phoneDir $p.Name
    }
    return @{ Name = $all[0].Name; Bytes = (Get-PrepBytes $prep); Parts = @(ConvertTo-PartsJson $all) }
}

# Says whether the real size is much bigger than expected, and whether it still fits.
function Test-RealSize([double]$real, [double]$estimate, [double]$usedNow) {
    if ($estimate -gt 0 -and $real -gt $estimate * 1.15) {
        Write-Warn2 ("  Heads up: it came out at {0}, more than the {1} estimate." -f (Format-Size $real), (Format-Size $estimate))
    }
    if ($usedNow + $real -gt $CapBytes) {
        throw ("it would take Watch over the {0} cap ({1} used)" -f (Format-Size $CapBytes), (Format-Size $usedNow))
    }
}

# Poster and backdrop for a title. TMDB's poster when it matched; the embedded cover only when
# TMDB has none. Returns @{ Poster; Backdrop; Bytes } (paths in $stage, or $null).
function Get-Pictures($meta, [string]$cover, [string]$stage) {
    $out = @{ Poster = $null; Backdrop = $null; Bytes = 0.0 }
    $p = Join-Path $stage 'tmdb-poster.jpg'
    if ($meta -and (Save-TmdbImage $meta.Poster 'w780' $p)) { $out.Poster = $p }
    elseif ($cover) { $out.Poster = $cover; Write-Note '  Poster: the cover stored in the file.' }
    $b = Join-Path $stage 'tmdb-backdrop.jpg'
    if ($meta -and (Save-TmdbImage $meta.Backdrop 'w1280' $b)) { $out.Backdrop = $b }
    foreach ($f in @($out.Poster, $out.Backdrop)) { if ($f) { $out.Bytes += (Get-Item -LiteralPath $f).Length } }
    return $out
}

function Send-Movie($item, [double]$usedNow) {
    $stage = Join-Path $WorkDir 'stage'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    [void](New-Item -ItemType Directory -Path $stage)
    $prep = Prepare-File $item.Files[0] $stage 'movie' $item.PhoneDir
    Assert-VideoSendable $prep 'movie'
    $meta = Get-MovieMeta $item
    $pics = Get-Pictures $meta $prep.Poster $stage
    $subBytes = 0.0; foreach ($sf in $prep.Subs) { $subBytes += $sf.Length }
    $total = (Get-PrepBytes $prep) + $pics.Bytes + $subBytes
    Test-RealSize $total ($prep.Result.Estimate + $pics.Bytes + $subBytes) $usedNow
    if ($pics.Poster) { Send-File $pics.Poster $item.PhoneDir 'poster.jpg' }
    if ($pics.Backdrop) { Send-File $pics.Backdrop $item.PhoneDir 'backdrop.jpg' }
    foreach ($sf in $prep.Subs) { Send-File $sf.FullName $item.PhoneDir $sf.Name }
    $sent = Send-Video $prep $item.PhoneDir 'movie'
    $json = New-MovieJson $item $prep.Result $sent.Name ([bool]$pics.Poster) $sent.Bytes $meta ([bool]$pics.Backdrop) $sent.Parts
    Send-Text $json $item.PhoneDir 'movie.json'
    Remove-Item -LiteralPath $stage -Recurse -Force
    return $total
}

# One YouTube video: made Watch-safe (the index moved to the front), then video.mp4, thumb.jpg,
# the cleaned captions and, last, video.json. $channels remembers which channel.json went already.
function Send-YouTubeVideo($item, [double]$usedNow, $channels) {
    $info = $item.Info
    $chanDir = $item.PhoneDir.Substring(0, $item.PhoneDir.LastIndexOf('/'))
    if (-not $channels.ContainsKey("yt:$chanDir")) {
        Send-Text (New-YouTubeChannelJson $info.Channel) $chanDir 'channel.json'
        $channels["yt:$chanDir"] = $true
    }
    $stage = Join-Path $WorkDir 'stage'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    [void](New-Item -ItemType Directory -Path $stage)
    $prep = Prepare-File $item.Files[0] $stage 'video' $item.PhoneDir (Get-ItemChapters $item)
    Assert-VideoSendable $prep 'video'
    $thumb = $null
    if ($info.Thumbnail) {
        $ext = [IO.Path]::GetExtension($info.Thumbnail).ToLowerInvariant()
        if ($ext -eq '.jpg' -or $ext -eq '.jpeg') { $thumb = $info.Thumbnail }
        else {
            $conv = Join-Path $stage 'thumb-converted.jpg'
            Invoke-FfmpegQuiet @('-hide_banner', '-loglevel', 'error', '-y', '-i', $info.Thumbnail, '-frames:v', '1', '-q:v', '3', $conv)
            if (Test-NonEmpty $conv) { $thumb = $conv }
        }
    }
    $thumbName = ''; if ($thumb) { $thumbName = 'thumb.jpg' }
    # Captions: the cleaned files made from the .srt next to the video (or the ones inside it)
    $subFiles = @(); $subLangs = @()
    if (@($prep.Subs).Count -gt 0) {
        $subFiles = @($prep.Subs)
        $subLangs = @($subFiles | ForEach-Object { [pscustomobject]@{ Lang = (($_.Name -split '\.')[1]) } })
    } else {
        foreach ($s in @($info.Subs)) {
            $sp = Join-Path $stage $s.Name
            Write-Utf8 $sp $s.Text
            $subFiles += Get-Item -LiteralPath $sp
        }
        $subLangs = @($info.Subs)
    }
    $subBytes = 0.0; foreach ($sf in $subFiles) { $subBytes += $sf.Length }
    $picBytes = 0.0; if ($thumb) { $picBytes = (Get-Item -LiteralPath $thumb).Length }
    $total = (Get-PrepBytes $prep) + $picBytes + $subBytes
    Test-RealSize $total ($prep.Result.Estimate + $picBytes + $subBytes) $usedNow
    if ($thumb) { Send-File $thumb $item.PhoneDir 'thumb.jpg' }
    foreach ($sf in $subFiles) { Send-File $sf.FullName $item.PhoneDir $sf.Name }
    $sent = Send-Video $prep $item.PhoneDir 'video'
    $final = Update-ChaptersForDuration $info $prep.Result.Duration
    $json = New-YouTubeVideoJson $final $prep.Result $sent.Name $thumbName $sent.Bytes $subLangs $sent.Parts
    Send-Text $json $item.PhoneDir 'video.json'
    Remove-Item -LiteralPath $stage -Recurse -Force
    return $total
}

function Send-Season($item, [double]$usedNow, $shows) {
    $showDir = "TV/$($item.ShowName)"
    $total = 0.0
    if (-not $shows.ContainsKey($item.ShowName)) {
        $meta = Get-ShowMeta $item
        $stage = Join-Path $WorkDir 'show'
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $stage)
        $pics = Get-Pictures $meta $null $stage
        if ($pics.Poster) { Send-File $pics.Poster $showDir 'poster.jpg' }
        if ($pics.Backdrop) { Send-File $pics.Backdrop $showDir 'backdrop.jpg' }
        Send-Text (New-ShowJson $item $meta ([bool]$pics.Poster) ([bool]$pics.Backdrop)) $showDir 'show.json'
        Remove-Item -LiteralPath $stage -Recurse -Force
        $total += $pics.Bytes
        $shows[$item.ShowName] = $meta
    }
    $tmdbEps = Get-SeasonEpisodes $shows[$item.ShowName] $item.Season
    foreach ($ep in $item.Episodes) {
        $code = 'S{0:D2}E{1:D2}' -f $ep.Season, $ep.Episode
        Write-Host "  $code $($ep.Title)"
        $stage = Join-Path $WorkDir 'stage'
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $stage)
        $prep = Prepare-File $ep.File $stage $code $item.PhoneDir
        Assert-VideoSendable $prep $code
        Test-RealSize (Get-PrepBytes $prep) $prep.Result.Estimate ($usedNow + $total)
        foreach ($sf in $prep.Subs) { Send-File $sf.FullName $item.PhoneDir $sf.Name; $total += $sf.Length }
        $sent = Send-Video $prep $item.PhoneDir $code
        $tmdbEp = $tmdbEps[$ep.Episode]
        $still = $null
        $stillLocal = Join-Path $stage "$code.jpg"
        if (Save-TmdbImage ([string](Get-Prop $tmdbEp 'still_path')) 'w300' $stillLocal) {
            Send-File $stillLocal $item.PhoneDir "$code.jpg"
            $still = "$code.jpg"
            $total += (Get-Item -LiteralPath $stillLocal).Length
        }
        Send-Text (New-EpisodeJson $item $ep $prep.Result $sent.Name $tmdbEp $still $sent.Parts) $item.PhoneDir "$code.json"
        $total += $sent.Bytes
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    return $total
}

# Re-estimates the picked items at the chosen quality (needs ffprobe on each file).
function Get-Estimate($picked, [string]$quality) {
    $total = 0.0
    $problems = 0
    $staged = 0
    $shrunk = 0
    Invoke-ProbeMany @($picked | ForEach-Object { $_.Files })
    # Movie = movie, episode = S01E02, YouTube = video (the staged copy's name)
    foreach ($lf in @(Get-LibraryFiles $picked)) {
        $f = $lf.File
        $st = Get-StagedFile $f $lf.Item.PhoneDir $lf.Base $quality
        if ($st) { $total += $st.Bytes; $staged++; if ($st.Shrunk) { $shrunk++ }; continue }
        $r = Test-Media $f.FullName $quality
        $total += $r.Estimate
        if ($r.CantFix -or $r.Problems.Count -gt 0) { $problems++ }
        if ($r.CantFix -or $r.Problems.Count -gt 0) { Write-CheckResult $r $f.Name }
    }
    if ($staged -gt 0) { Write-Good "  $staged file(s) are already pre-converted in $StageRoot; those go as a plain copy." }
    if ($shrunk -gt 0) { Write-Good "  ($shrunk of them are shrunk copies made with Watch-Shrink-Video; they go at the size you picked there.)" }
    return @{ Bytes = $total; Problems = $problems }
}
#endregion

#---------------------------------------------------------------------------
# region  PROBE CACHE  (private\probe-cache.tsv: each file is read by ffprobe once)
#---------------------------------------------------------------------------
$script:ProbeCache = $null

function Read-ProbeCache {
    if ($null -ne $script:ProbeCache) { return }
    $script:ProbeCache = @{}
    if (-not (Test-Path -LiteralPath $ProbeCacheFile)) { return }
    foreach ($line in [IO.File]::ReadLines($ProbeCacheFile)) {
        $e = ConvertFrom-ProbeLine $line
        if ($e) { $script:ProbeCache[$e.Key] = $e }
    }
}

function Get-FileProbeKey($fi) { return (Get-ProbeKey $fi.FullName $fi.Length $fi.LastWriteTimeUtc.Ticks) }

# Is this file's answer already saved?
function Test-ProbeCached($fi) { Read-ProbeCache; return $script:ProbeCache.ContainsKey((Get-FileProbeKey $fi)) }

# Saves one answer (one line, written at once, so Ctrl+C loses at most the file being read).
# This script's own work files (%TEMP%\watch-*: clips, converted copies) are kept in memory only.
function Save-ProbeEntry($fi, [string]$json) {
    $boxes = @()
    if ($json -and $fi.Extension -ieq '.mp4') { try { $boxes = Get-Mp4BoxOrder $fi.FullName } catch {} }
    $key = Get-FileProbeKey $fi
    $line = ConvertTo-ProbeLine $key $boxes $json
    $e = ConvertFrom-ProbeLine $line
    $script:ProbeCache[$key] = $e
    $tmp = Join-Path ([IO.Path]::GetFullPath([IO.Path]::GetTempPath())) 'watch-'
    if (-not $fi.FullName.StartsWith($tmp, [StringComparison]::OrdinalIgnoreCase)) {
        $dir = Split-Path -Parent $ProbeCacheFile
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        [IO.File]::AppendAllText($ProbeCacheFile, $line + "`n", (New-Object Text.UTF8Encoding($false)))
    }
    return $e
}

function Get-ProbeText([string]$path) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = & $script:Ffprobe -v error -print_format json -show_streams -show_format -i $path 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $out) { return '' }
        return ($out -join ' ')
    } finally { $ErrorActionPreference = $old }
}

# ffprobe's answer for a file plus its MP4 box order: @{ Probe; Boxes }. From the cache when
# the file is unchanged; -Fresh reads it again.
function Get-SourceProbe([string]$path, [switch]$Fresh) {
    Read-ProbeCache
    $fi = New-Object IO.FileInfo $path
    $key = Get-FileProbeKey $fi
    $e = $null
    if (-not $Fresh -and $script:ProbeCache.ContainsKey($key)) { $e = $script:ProbeCache[$key] }
    if (-not $e) { $e = Save-ProbeEntry $fi (Get-ProbeText $path) }
    if (-not $e.ContainsKey('Parsed')) {
        $e.Parsed = $null
        if ($e.Json) { try { $e.Parsed = $e.Json | ConvertFrom-Json } catch {} }
    }
    return @{ Probe = $e.Parsed; Boxes = @($e.Boxes) }
}

function Start-ProbeProcess($fi) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Ffprobe
    $psi.Arguments = '-v error -print_format json -show_streams -show_format -i "' + $fi.FullName + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    return @{ Fi = $fi; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
}

# Reads every file not in the cache yet, $ProbeWorkers at a time. $OnEach runs after each file
# (for progress). Safe to stop with Ctrl+C: what was read is saved, the rest is read next time.
function Invoke-ProbeMany($files, [scriptblock]$OnEach = $null) {
    Read-ProbeCache
    $todo = New-Object System.Collections.Generic.Queue[object]
    foreach ($f in @($files)) {
        if ($null -eq $f) { continue }
        $fi = New-Object IO.FileInfo ([string]$f.FullName)
        if (-not $script:ProbeCache.ContainsKey((Get-FileProbeKey $fi))) { $todo.Enqueue($fi) }
    }
    $running = New-Object System.Collections.Generic.List[object]
    try {
        while ($todo.Count -gt 0 -or $running.Count -gt 0) {
            while ($running.Count -lt $ProbeWorkers -and $todo.Count -gt 0) { $running.Add((Start-ProbeProcess $todo.Dequeue())) }
            $done = @($running | Where-Object { $_.Proc.HasExited -and $_.Out.IsCompleted })
            if ($done.Count -eq 0) { Start-Sleep -Milliseconds 30; continue }
            foreach ($j in $done) {
                [void]$running.Remove($j)
                $json = ''
                if ($j.Proc.ExitCode -eq 0) { $json = $j.Out.Result }
                $j.Proc.Dispose()
                [void](Save-ProbeEntry $j.Fi $json)
                if ($OnEach) { & $OnEach $j.Fi }
            }
        }
    } finally {
        foreach ($j in $running) { try { if (-not $j.Proc.HasExited) { $j.Proc.Kill() } } catch {} }
    }
}
#endregion

#---------------------------------------------------------------------------
# region  ENCODE SPEED  (how fast this PC re-encodes; for time estimates)
#---------------------------------------------------------------------------

# The x264 preset a full convert tries first with today's setting ('veryfast' or 'medium').
function Get-CurrentPreset { return @(Get-EncoderPlan $Encoder)[0] }

# Seconds of work per second of 1080p film, or $null when not measured yet.
# A speed measured with another preset doesn't count, so a new encoder is measured again.
function Get-EncodeSpeed {
    if ($env:WATCH_ENCODE_SPEED) { return [double]$env:WATCH_ENCODE_SPEED }
    if (-not (Test-Path -LiteralPath $SpeedFile)) { return $null }
    try {
        $saved = [IO.File]::ReadAllText($SpeedFile) | ConvertFrom-Json
        if ((Get-SpeedPreset $saved) -ne (Get-CurrentPreset)) { return $null }
        return [double]$saved.secPerSec1080
    } catch { return $null }
}

function Save-EncodeSpeed([double]$value, [string]$from) {
    if ($env:WATCH_ENCODE_SPEED) { return }
    $o = [ordered]@{ secPerSec1080 = [math]::Round($value, 3); preset = (Get-CurrentPreset); from = $from; at = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss') }
    $dir = Split-Path -Parent $SpeedFile
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [IO.File]::WriteAllText($SpeedFile, ($o | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
}

# After a real re-encode: fold the real speed into the saved one. $preset = what made the file;
# a fallback to medium is not mixed into the fast speed.
function Update-EncodeSpeed([double]$elapsed, [double]$duration, [int]$w, [int]$h, [string]$preset) {
    if ($duration -lt 30 -or $w -le 0) { return }
    if ($preset -and $preset -ne (Get-CurrentPreset)) { return }
    $fit = Get-FitSize $w $h $SafeMaxWidth $SafeMaxHeight
    $px = [math]::Max(0.15, ($fit[0] * $fit[1]) / (1920.0 * 1080.0))
    $measured = $elapsed / $duration / $px
    $old = Get-EncodeSpeed
    if ($old) { $measured = ($old + $measured) / 2 }
    Save-EncodeSpeed $measured 'real conversions'
}

# The saved speed, or measures it once with 20 s of $sample (a real 1080p file if there is one).
function Get-EncodeSpeedOrMeasure([string]$sample) {
    $s = Get-EncodeSpeed
    if ($s) { return $s }
    Write-Note '  Measuring how fast this PC converts video (about a minute, only this once)...'
    $vf = "scale='min(1920,iw)':'min(1080,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2"
    $a = @('-hide_banner', '-loglevel', 'error', '-y')
    $w = 1920; $h = 1080
    if ($sample -and (Test-Path -LiteralPath $sample)) {
        $sp = Get-SourceProbe $sample
        $dur = [double](Get-P (Get-P $sp.Probe 'format') 'duration')
        $v = @((Split-Streams $sp.Probe).Videos) | Select-Object -First 1
        if ($v) { $fit = Get-FitSize ([int](Get-P $v 'width')) ([int](Get-P $v 'height')) 1920 1080; $w = $fit[0]; $h = $fit[1] }
        $a += @('-ss', "$(Get-ClipStart $dur)", '-t', '20', '-i', $sample, '-map', '0:v:0')
    } else {
        $a += @('-f', 'lavfi', '-i', 'testsrc2=size=1920x1080:rate=24', '-t', '20')
    }
    $a += @('-vf', $vf, '-c:v', 'libx264', '-preset', (Get-CurrentPreset), '-pix_fmt', 'yuv420p', '-crf', '20', '-an', '-f', 'null', 'NUL')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $script:Ffmpeg @a 2>&1 | Out-Null } finally { $ErrorActionPreference = $old }
    $px = [math]::Max(0.15, ($w * $h) / (1920.0 * 1080.0))
    $s = $watch.Elapsed.TotalSeconds / 20 / $px
    if ($s -le 0.01) { return $DefaultSecPerSec1080 }
    Save-EncodeSpeed $s 'measured with a 20 s sample'
    Write-Note ('  This PC converts 1 hour of 1080p film in about {0}.' -f (Format-Duration ($s * 3600)))
    return $s
}
#endregion

#---------------------------------------------------------------------------
# region  PARTS  (Session 23: a video too long for the phone's player in one piece)
#   The finished Watch-safe file is cut into parts of about 2 hours WITHOUT re-encoding
#   (ffmpeg stream copy). Every cut is on a keyframe (the last one at or before the cut
#   point, so nothing is lost), at a chapter start when one is near, and every part gets
#   its own index at the front. Names: video.part01.mp4, movie.part02.mp4, S01E01.part03.mp4.
#   The json's "file" is the first part, "parts" lists them all, "bytes" is the total.
#   A part: @{ Name; Path; StartSec; DurationSec; Bytes }.
#---------------------------------------------------------------------------
$Inv = [Globalization.CultureInfo]::InvariantCulture

# The chapter start times (seconds) stored inside a video file; empty when it has none.
function Get-FileChapterStarts([string]$path) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $script:Ffprobe -v error -show_chapters -print_format json -i $path 2>$null } finally { $ErrorActionPreference = $old }
    if (-not $out) { return @() }
    try { $j = ($out -join "`n") | ConvertFrom-Json } catch { return @() }
    return @(@(Get-P $j 'chapters') | Where-Object { $_ } | ForEach-Object { [double]::Parse([string]$_.start_time, $Inv) })
}

# The time of the last picture keyframe at or before $sec (a part must start on one).
# $sec itself when none is found close by (ffmpeg then cuts at the next keyframe).
function Get-KeyframeAtOrBefore([string]$path, [double]$sec) {
    foreach ($back in @(30, 300)) {
        $from = [math]::Max(0, $sec - $back)
        $range = $from.ToString('0.000', $Inv) + '%' + ($sec + 0.5).ToString('0.000', $Inv)
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { $out = @(& $script:Ffprobe -v error -read_intervals $range -select_streams v:0 -show_entries packet=pts_time,flags -of csv=p=0 $path 2>$null) }
        finally { $ErrorActionPreference = $old }
        $best = $null
        foreach ($line in $out) {
            $f = "$line".Split(',')
            if ($f.Count -lt 2 -or $f[1] -notlike 'K*') { continue }
            $t = 0.0
            if (-not [double]::TryParse($f[0], [Globalization.NumberStyles]::Float, $Inv, [ref]$t)) { continue }
            if ($t -le $sec + 0.0005 -and ($null -eq $best -or $t -gt $best)) { $best = $t }
        }
        if ($null -ne $best -and $best -gt 0) { return $best }
    }
    return $sec
}

# What the phone's json says about each part: file, startSec, durationSec, bytes.
function ConvertTo-PartsJson($parts) {
    foreach ($p in @($parts)) {
        [ordered]@{ file = $p.Name; startSec = [math]::Round([double]$p.StartSec, 3)
            durationSec = [math]::Round([double]$p.DurationSec, 3); bytes = [long]$p.Bytes }
    }
}

# The parts written in a .stage.json, as part objects with their full path in $dir.
function ConvertFrom-PartsJson($list, [string]$dir) {
    foreach ($x in @($list)) {
        if (-not $x) { continue }
        [pscustomobject]@{ Name = [string]$x.file; Path = (Join-Path $dir ([string]$x.file))
            StartSec = [double]$x.startSec; DurationSec = [double]$x.durationSec; Bytes = [double]$x.bytes }
    }
}

# Cuts a Watch-safe MP4 into parts in $outDir (stream copy, keyframe cuts, chapter starts when
# near, each part's index at the front). $chapters = chapter starts in seconds. Returns the parts.
function Split-Video([string]$path, [string]$outDir, [string]$baseName, $chapters, [double]$duration, [double]$indexBytes) {
    $count = Get-PartCount $duration $indexBytes
    $targets = Get-SplitTargets $duration $count $chapters   # (keeps its array as is)
    $cuts = @(); $last = 0.0
    foreach ($t in $targets) {
        $k = Get-KeyframeAtOrBefore $path $t.Sec
        if ($k -gt $last + 1) { $cuts += $k; $last = $k }
    }
    $nChapter = @($targets | Where-Object { $_.Chapter }).Count
    $how = 'evenly'; if ($nChapter -gt 0) { $how = "$nChapter of the cuts at chapter starts" }
    Write-Host ("  Splitting into {0} parts of about {1} ({2}; no re-encoding)..." -f ($cuts.Count + 1), (Format-Hours ($duration / ($cuts.Count + 1))), $how)
    if (-not (Test-Path -LiteralPath $outDir)) { [void](New-Item -ItemType Directory -Path $outDir -Force) }
    Assert-SafeTarget $outDir
    foreach ($old in @(Get-ChildItem -LiteralPath $outDir -File -Filter "$baseName.part*.mp4" -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $old.FullName -Force }
    # A cut a millisecond before the keyframe makes ffmpeg's segmenter cut exactly on it
    $times = @($cuts | ForEach-Object { ([math]::Max(0, $_ - 0.001)).ToString('0.000', $Inv) }) -join ','
    $pattern = Join-Path $outDir "$baseName.part%02d.mp4"
    $a = @('-hide_banner', '-loglevel', 'error', '-y', '-i', $path, '-map', '0:v:0', '-map', '0:a?', '-c', 'copy',
        '-dn', '-sn', '-map_chapters', '-1', '-f', 'segment', '-segment_times', $times, '-segment_start_number', '1',
        '-reset_timestamps', '1', '-segment_format', 'mp4', '-segment_format_options', 'movflags=+faststart', $pattern)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $err = @(& $script:Ffmpeg @a 2>&1 | ForEach-Object { "$_" }) } finally { $ErrorActionPreference = $old }
    if ($LASTEXITCODE -ne 0) { throw ("splitting into parts failed: " + (($err | Select-Object -Last 3) -join ' ')) }
    $files = @(Get-ChildItem -LiteralPath $outDir -File | Where-Object { $_.Name -match ('^' + [regex]::Escape($baseName) + '\.part\d+\.mp4$') } | Sort-Object Name)
    $starts = @(0.0) + $cuts
    $parts = @(); $sum = 0.0
    for ($i = 0; $i -lt $files.Count; $i++) {
        $d = 0.0; $p = Get-Probe $files[$i].FullName
        if ($p) { $d = [double](Get-Prop $p.format 'duration') }
        $start = $sum; if ($files.Count -eq $starts.Count) { $start = $starts[$i] }
        $parts += [pscustomobject]@{ Name = $files[$i].Name; Path = $files[$i].FullName; StartSec = $start; DurationSec = $d; Bytes = [double]$files[$i].Length }
        $sum += $d
    }
    return $parts
}

# The last check of a video in parts: each part Watch-safe, within the limits, with its own index;
# together within 1 s of the original's length. Throws "NOT SENT - <reason>." when not.
function Confirm-Parts($parts, $r) {
    $facts = @(foreach ($p in @($parts)) {
        if (-not (Test-Path -LiteralPath $p.Path)) { throw "NOT SENT - $($p.Name) is missing." }
        [pscustomobject]@{ Name = $p.Name; Probe = (Get-Probe $p.Path); Boxes = (Get-Mp4BoxOrder $p.Path); IndexBytes = (Get-Mp4IndexBytes $p.Path) }
    })
    $orig = $r.Duration
    $why = Get-PartsRefusal $facts $orig
    if ($why -and $why -like 'the * parts together*') {
        # Subtitle tracks can run past the picture in the original; measure it without them
        $playLen = Get-PlayLength $r.Path $orig
        if ($playLen -ne $orig) { $why = Get-PartsRefusal $facts $playLen }
    }
    if ($why) { throw "NOT SENT - $why." }
    $st = Split-Streams $facts[0].Probe
    $v = $st.Videos[0]
    $r.VideoCodec = Get-Prop $v 'codec_name'; $r.Width = Get-Prop $v 'width'; $r.Height = Get-Prop $v 'height'
    $r.AudioCodec = $null; if ($st.Audio.Count -gt 0) { $r.AudioCodec = Get-Prop $st.Audio[0] 'codec_name' }
    $total = 0.0; foreach ($f in $facts) { $total += [double](Get-Prop $f.Probe.format 'duration') }
    $r.Duration = $total
    $big = 0.0; foreach ($f in $facts) { if ($f.IndexBytes -gt $big) { $big = $f.IndexBytes } }
    Write-Good ("  Checked: {0} parts, each Watch-safe with its own index (biggest {1}); together the same length as the original." -f $facts.Count, (Format-IndexSize $big))
}

# After a file is made Watch-safe: checks it; when it is too long for the phone in one piece,
# splits it into parts in $outDir and checks those instead. Returns $null (one file) or the parts.
# $chapters: chapter starts to cut at ($null or none = the chapters inside the original file).
# $removeWhole: delete the whole file after splitting (only for a file in our own work folder).
function Complete-WatchSafe([string]$path, $r, [string]$outDir, [string]$baseName, $chapters = $null, [bool]$removeWhole = $false) {
    $p = Get-Probe $path
    $dur = 0.0; if ($p) { $dur = [double](Get-Prop $p.format 'duration') }
    $ix = Get-Mp4IndexBytes $path
    if (-not (Test-NeedsSplit $dur $ix)) { Confirm-WatchSafe $path $r; return $null }
    $orig = [pscustomobject]@{ Path = $r.Path; Duration = $r.Duration }
    Confirm-WatchSafe $path $r -NoLimits
    Write-Warn2 "  It is $(Get-LengthProblem $dur $ix)."
    if ($null -eq $chapters -or @($chapters).Count -eq 0) { $chapters = @(Get-FileChapterStarts $orig.Path) }
    $parts = @(Split-Video $path $outDir $baseName $chapters $dur $ix)
    $r.Duration = $orig.Duration; $r.Path = $orig.Path
    Confirm-Parts $parts $r
    if ($removeWhole -and (Test-Path -LiteralPath $path)) { Remove-Item -LiteralPath $path -Force }
    return $parts
}
#endregion

#---------------------------------------------------------------------------
# region  STAGING  (pre-converted copies on this PC, e.g. D:\Watch-Staging)
#   <StageRoot>\Movies\<Collection>\<Title (Year)>\movie.mp4 (+ .srt, poster)
#   <StageRoot>\TV\<Show>\Season 01\S01E01.mp4
#   <StageRoot>\YouTube\<Channel>\<YYYY-MM-DD - Title (ID)>\video.mp4 (+ .srt, thumb.jpg)
#   A .stage.json with "madeBy": "shrink" was made by Watch-Shrink-Video: it counts at any
#   quality, because Jordan picked its size on purpose.
#   Each finished file has <name>.stage.json, written last; without it the file
#   doesn't count. Work happens in <name>.part\ and is moved in at the end.
#---------------------------------------------------------------------------
function Get-StageDir([string]$phoneDir) { return (Join-Path $StageRoot ($phoneDir -replace '/', '\')) }

# The staged copy of one source file, if it is current. @{ Video; Subs; Poster; Bytes; Parts } or $null.
# A copy in parts (Session 23) has "parts" in its .stage.json; Video is then the first part,
# and every part must still be there.
function Get-StagedFile($file, [string]$phoneDir, [string]$baseName, [string]$quality) {
    if (-not $phoneDir -or -not (Test-Path -LiteralPath $StageRoot)) { return $null }
    $dir = Get-StageDir $phoneDir
    $mf = Join-Path $dir "$baseName.stage.json"
    if (-not (Test-Path -LiteralPath $mf)) { return $null }
    try { $m = [IO.File]::ReadAllText($mf) | ConvertFrom-Json } catch { return $null }
    $fi = New-Object IO.FileInfo ([string]$file.FullName)
    $video = Join-Path $dir ([string]$m.video)
    $vb = $null; if (Test-Path -LiteralPath $video) { $vb = (Get-Item -LiteralPath $video).Length }
    $parts = $null
    $listed = @(@(Get-P $m 'parts') | Where-Object { $_ })
    if ($listed.Count -gt 0) {
        $parts = @(ConvertFrom-PartsJson $listed $dir)
        $vb = 0.0
        foreach ($p in $parts) { if (Test-Path -LiteralPath $p.Path) { $vb += (Get-Item -LiteralPath $p.Path).Length } else { $vb = $null; break } }
    }
    if (-not (Test-StagedCurrent $m $fi.Length $fi.LastWriteTimeUtc.Ticks $quality $vb)) { return $null }
    $subs = @(); $bytes = [double]$vb
    foreach ($n in @($m.subs)) {
        if (-not $n) { continue }
        $p = Join-Path $dir $n
        if (Test-Path -LiteralPath $p) { $g = Get-Item -LiteralPath $p; $subs += $g; $bytes += $g.Length }
    }
    $poster = $null
    if ($m.poster) { $p = Join-Path $dir $m.poster; if (Test-Path -LiteralPath $p) { $poster = $p } }
    $shrunk = ([string](Get-P $m 'madeBy') -eq 'shrink')
    return @{ Video = $video; Subs = $subs; Poster = $poster; Bytes = $bytes; Shrunk = $shrunk; Choice = [string](Get-P $m 'shrinkChoice'); Manifest = $m; Parts = $parts }
}

# The copy Watch-Shrink-Video made of one source file, if it is current (any quality). Else $null.
function Get-ShrunkCopy($file, [string]$phoneDir, [string]$baseName) {
    $st = Get-StagedFile $file $phoneDir $baseName ''
    if ($st -and $st.Shrunk) { return $st }
    return $null
}

# Send list: titles with a shrunk copy show its (smaller) size, which the 50 GB cap then uses,
# and "(shrunk copy)" after the name. A season counts each episode's own copy.
function Set-ShrunkSizes($items) {
    if (-not (Test-Path -LiteralPath $StageRoot)) { return }
    $count = 0
    foreach ($it in @($items)) {
        $bytes = 0.0; $files = 0; $shrunk = 0
        foreach ($lf in @(Get-LibraryFiles @($it))) {
            $files++
            $c = Get-ShrunkCopy $lf.File $it.PhoneDir $lf.Base
            if ($c) { $bytes += $c.Bytes; $shrunk++ } else { $bytes += [double]$lf.File.Length }
        }
        if ($shrunk -eq 0) { continue }
        if ($it.Kind -eq 'YouTube') {
            $t = $it.Info.Thumbnail
            if ($t -and (Test-Path -LiteralPath $t)) { $bytes += (Get-Item -LiteralPath $t).Length }
        }
        $note = '  (shrunk copy)'
        if ($files -gt 1) {
            $note = "  (shrunk copy of $shrunk of $files episodes)"
            if ($shrunk -eq $files) { $note = '  (shrunk copies)' }
        }
        $it.Bytes = $bytes
        $it.Label = $it.Label + $note
        $count++
    }
    if ($count -gt 0) { Write-Good "  $count title(s) have a shrunk copy (made with Watch-Shrink-Video); the list shows their smaller size." }
}

# Converts one source file into the staging folder. Returns @{ What (staged / already / untouched); Bytes }.
# A video too long for the phone in one piece is staged in parts. $chapters: as Prepare-File.
function Invoke-StageFile($file, [string]$phoneDir, [string]$baseName, [string]$quality, $chapters = $null) {
    $have = Get-StagedFile $file $phoneDir $baseName $quality
    if ($have) { return @{ What = 'already'; Bytes = $have.Bytes } }
    $r = Test-Media $file.FullName $quality
    if ($r.CantFix) { throw $r.CantFix }
    if (-not $r.NeedsWork) { return @{ What = 'untouched'; Bytes = 0.0 } }
    $dir = Get-StageDir $phoneDir
    Assert-SafeTarget $dir
    $work = Join-Path $dir "$baseName.part"
    $mf = Join-Path $dir "$baseName.stage.json"
    if (Test-Path -LiteralPath $mf) { Remove-Item -LiteralPath $mf -Force }              # the old copy no longer counts
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force } # left over from a stop
    [void](New-Item -ItemType Directory -Path $work -Force)
    foreach ($p in $r.Problems) { Write-Note "    Found: $p" }
    foreach ($a in $r.Actions) { Write-Note "    Fixing: $a" }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $poster = $null
    if ($r.Cover -and (Save-Cover $r (Join-Path $work "$baseName.poster.jpg"))) { $poster = "$baseName.poster.jpg" }
    $subs = @(); if ($r.Subs.Count -gt 0) { $subs = @(Save-Subtitles $r $work $baseName) }
    $srcW = [int]$r.Width; $srcH = [int]$r.Height
    $out = Invoke-FixWithFallback $r $quality $work $baseName
    $parts = Complete-WatchSafe $out $r $work $baseName $chapters $true
    $vb = Complete-StageFile $file $dir $work $baseName $quality $subs $poster @{} $parts
    if ($r.EncodeVideo -and -not $r.Shrink) { Update-EncodeSpeed $watch.Elapsed.TotalSeconds $r.Duration $srcW $srcH $script:LastPreset }
    $bytes = [double]$vb; foreach ($s in $subs) { $bytes += $s.Length }
    return @{ What = 'staged'; Bytes = $bytes }
}

# Last step of staging one file: moves everything from the <name>.part work folder into the
# title's folder, then writes <name>.stage.json (last, so a stopped run never counts).
# $extra = more fields for the .stage.json (Watch-Shrink-Video: madeBy, shrinkChoice...).
# $parts = the parts (Complete-WatchSafe) when the video was split; the older single file or
# older parts are removed. Returns the staged video's size (all parts together).
function Complete-StageFile($file, [string]$dir, [string]$work, [string]$baseName, [string]$quality, $subs, $poster, $extra, $parts = $null) {
    if (Test-Path -LiteralPath $work) {
        foreach ($f in @(Get-ChildItem -LiteralPath $work -File)) {
            Move-Item -LiteralPath $f.FullName -Destination (Join-Path $dir $f.Name) -Force
        }
        Remove-Item -LiteralPath $work -Recurse -Force
    }
    $keep = @{}
    if ($parts) { foreach ($p in $parts) { $keep[$p.Name] = $true } } else { $keep["$baseName.mp4"] = $true }
    foreach ($old in @(Get-ChildItem -LiteralPath $dir -File | Where-Object { ($_.Name -eq "$baseName.mp4" -or $_.Name -match ('^' + [regex]::Escape($baseName) + '\.part\d+\.mp4$')) -and -not $keep.ContainsKey($_.Name) })) {
        Remove-Item -LiteralPath $old.FullName -Force
    }
    $videoName = "$baseName.mp4"; $partsJson = $null
    if ($parts) {
        $vb = 0.0; foreach ($p in $parts) { $vb += (Get-Item -LiteralPath (Join-Path $dir $p.Name)).Length }
        $videoName = @($parts)[0].Name
        $partsJson = @(ConvertTo-PartsJson $parts)
    } else { $vb = (Get-Item -LiteralPath (Join-Path $dir $videoName)).Length }
    $m = [ordered]@{ schema = 1; source = $file.FullName; sourceBytes = [long]$file.Length
        sourceTicks = [long]$file.LastWriteTimeUtc.Ticks; quality = $quality; video = $videoName
        videoBytes = [long]$vb; subs = @($subs | ForEach-Object { $_.Name }); poster = $poster
        stagedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss') }
    if ($partsJson) { $m['parts'] = $partsJson }
    if ($extra) { foreach ($k in @($extra.Keys)) { $m[$k] = $extra[$k] } }
    $mf = Join-Path $dir "$baseName.stage.json"
    Write-Utf8 "$mf.tmp" ($m | ConvertTo-Json)
    Move-Item -LiteralPath "$mf.tmp" -Destination $mf -Force
    return [double]$vb
}
#endregion

#---------------------------------------------------------------------------
# region  START-UP  (shared by every Watch script)
#---------------------------------------------------------------------------

# Keeps Windows awake while a long run is going. It changes no power setting: it only asks
# Windows not to sleep until Set-KeepAwake $false (or until this window closes).
function Set-KeepAwake([bool]$on) {
    if (-not ('WatchPower.Native' -as [type])) {
        Add-Type -Namespace WatchPower -Name Native -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
    }
    $continuous = [uint32]2147483648; $system = [uint32]1
    if ($on) { [void][WatchPower.Native]::SetThreadExecutionState($continuous -bor $system) }
    else { [void][WatchPower.Native]::SetThreadExecutionState($continuous) }
}

# Finds ffmpeg + ffprobe. $false (with the install line) when missing.
function Initialize-Ffmpeg([string]$cmdName) {
    $script:Ffmpeg = Find-Ffmpeg 'ffmpeg'
    $script:Ffprobe = Find-Ffmpeg 'ffprobe'
    if ($script:Ffmpeg -and $script:Ffprobe) { return $true }
    Write-Bad '  ffmpeg is not installed. It is needed to check and fix videos.'
    Write-Host '  To install it, open PowerShell and type:  winget install Gyan.FFmpeg'
    Write-Host "  Then close this window and double-click $cmdName again."
    return $false
}

# The dry-run folder, or exactly one connected phone. $false (after saying why) when neither.
function Initialize-Target {
    if ($DryRoot) {
        Write-Warn2 "  TEST MODE: nothing goes to the phone. Everything happens in $DryRoot"
        if (-not (Test-Path -LiteralPath $env:WATCH_DRY_RUN)) { [void](New-Item -ItemType Directory -Path $env:WATCH_DRY_RUN -Force) }
        Assert-SafeTarget $DryRoot
        return $true
    }
    $script:Adb = Find-Adb
    if (-not $script:Adb) {
        Write-Bad '  adb.exe (Android platform-tools) was not found. Set $AdbPath near the top of WatchCommon.ps1.'
        return $false
    }
    Write-Note "  adb: $($script:Adb)"
    if (-not (Connect-Phone)) { return $false }
    Write-Good "  Phone connected ($($script:Serial))."
    return $true
}

# Tells the app something changed, so it rescans on next open.
function Write-LastSync {
    Send-Text (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss') '.state' 'last-sync.txt'
}

# Every source file in the library as a flat list: @{ File; Item; Base (movie / S01E02); Label; Kind }
function Get-LibraryFiles($items) {
    foreach ($it in $items) {
        if ($it.Kind -eq 'Movie') {
            [pscustomobject]@{ File = $it.Files[0]; Item = $it; Base = 'movie'; Label = $it.Label; Kind = 'Movie' }
        } elseif ($it.Kind -eq 'YouTube') {
            [pscustomobject]@{ File = $it.Files[0]; Item = $it; Base = 'video'; Label = $it.Label; Kind = 'YouTube' }
        } else {
            foreach ($ep in $it.Episodes) {
                $code = 'S{0:D2}E{1:D2}' -f $ep.Season, $ep.Episode
                [pscustomobject]@{ File = $ep.File; Item = $it; Base = $code; Label = "$($it.Title) $code - $($ep.Title)"; Kind = 'Episode' }
            }
        }
    }
}

# Starts the log in logs\<name>-<time>.log. Returns the log path.
function Start-WatchLog([string]$name) {
    if (-not (Test-Path -LiteralPath $LogDir)) { [void](New-Item -ItemType Directory -Path $LogDir) }
    $log = Join-Path $LogDir "$name-$Stamp.log"
    try { Start-Transcript -LiteralPath $log | Out-Null } catch {}
    return $log
}
#endregion
