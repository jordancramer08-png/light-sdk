#===========================================================================
#  Long videos go to the phone in parts in EVERY case (Session 24).
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-PartsEveryCase.ps1
#  Needs ffmpeg (about 4 minutes). Small fake videos in %TEMP%; the limits are
#  shrunk with WATCH_SPLIT_LIMITS (60 s = "too long", parts of about 30 s, or a
#  tiny index limit); everything is "sent" with WATCH_DRY_RUN. Never touches
#  D:\Movies, D:\Marvel Entertainment, D:\TV, D:\Youtube, D:\Watch-Staging or the phone.
#
#  Cases:
#   1. Where it comes from: D:\Movies, a Marvel movie, a TV episode from D:\TV and
#      from D:\Marvel Entertainment, a YouTube video.
#   2. Each quality: Original, 1080p, 720p.
#   3. A file already Watch-safe (normally copied untouched).
#   4. An MKV (copied into MP4) and an AVI (converted) first.
#   5. A copy made earlier in the staging folder that is still one big file
#      (pre-converted, and shrunk).
#   6. Every tool that sends: Sync options 1, 6 and 7, Watch-Shrink-Video,
#      Why-Wont-It-Play's fix-and-resend. (Smoke Test: Test-LongVideos.ps1.)
#   7. The last safety check: a video over the length or index limit is refused
#      with the file and the reason, and the copy already on the phone is kept.
#   8. 50 GB cap, Remove, Remove watched, the Library Report: parts count for
#      movies and TV episodes too.
#  "No re-encoding": the picture packets in the parts are byte-for-byte the
#  packets of the file that was split (ffmpeg framemd5 of the picture track).
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot
. (Join-Path $Scripts 'WatchSafe.ps1')

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}
function Find-Tool($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue; if ($c) { return $c.Source }
    if ($env:LOCALAPPDATA) { $l = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"; if (Test-Path $l) { return $l } }
    return $null
}
$ffmpeg = Find-Tool 'ffmpeg'; $ffprobe = Find-Tool 'ffprobe'
if (-not $ffmpeg -or -not $ffprobe) { Write-Host '  (ffmpeg not found: these tests need it; skipped)' -ForegroundColor Yellow; exit 0 }

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-parts-$PID"
$names = 'WATCH_SOURCES', 'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_YT_DETAILS', 'WATCH_YT_LOOKUP', 'WATCH_YT_CACHE',
    'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_STAGING', 'WATCH_DRY_RUN', 'WATCH_TMDB', 'WATCH_BACKUP_DIR',
    'WATCH_HW_ENCODER', 'WATCH_ORDERS', 'WATCH_REPORT_DIR', 'WATCH_SPLIT_LIMITS'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
$logDir = Join-Path (Split-Path -Parent $Scripts) 'logs'
$out = [ordered]@{}
try {
    #-----------------------------------------------------------------------
    Write-Host 'Making fake libraries (about a minute)...'
    $src = Join-Path $base 'src'; $movies = Join-Path $src 'Movies'; $marvel = Join-Path $src 'Marvel Entertainment'
    $tv = Join-Path $src 'TV'; $yt = Join-Path $base 'Youtube'; $stage = Join-Path $base 'staging'; $dry = Join-Path $base 'dry'
    $f = @{
        Alpha   = Join-Path $movies 'Alpha Film (2020).mp4'                       # Watch-safe: untouched
        Bravo   = Join-Path $movies 'Saga\01 - Bravo Saga (2019).mkv'             # MKV: copied into MP4
        Foxtrot = Join-Path $movies 'Foxtrot Rate (2022).mp4'                     # big bitrate: shrinks at 1080p / 720p
        Golf    = Join-Path $movies 'Golf Index (2021).mp4'                       # the index-limit case
        India   = Join-Path $movies 'India Old (2018).mp4'                        # shrunk earlier, one piece
        Hotel   = Join-Path $movies 'Hotel Shrink (2023).mp4'                     # shrunk now, straight into parts
        Kilo    = Join-Path $movies 'Kilo Why (2017).mp4'                         # sent whole earlier; Why resends it
        Charlie = Join-Path $marvel 'Phase One\01 - Charlie Hero (2008)\Charlie Hero (2008).avi'   # AVI: converted
        Delta   = Join-Path $marvel 'Series & Specials\Delta Show (2021) - Season 1\Delta Show - S01E01 - Long One.mkv'
        Echo    = Join-Path $tv 'Echo Show\Season 01\Echo Show - S01E01 - Long Two.mp4'
        Juliet  = Join-Path $yt 'Chan\Chan - 2026-01-02 - Juliet Stream (JJJJJJJJJJJ).mp4'
    }
    foreach ($p in $f.Values) { [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p)) }
    [void](New-Item -ItemType Directory -Force -Path $dry, $stage)
    function Make([string]$path, [int]$sec, [string]$size, [int]$rate, [string[]]$codecs) {
        $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "testsrc2=size=${size}:rate=$rate",
            '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000', '-t', "$sec") + $codecs + @($path)
        & $ffmpeg @a
        if ($LASTEXITCODE -ne 0) { throw "ffmpeg could not make $path" }
    }
    $h264 = @('-c:v', 'libx264', '-preset', 'ultrafast', '-g', '10', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '64k')
    $fast = @('-movflags', '+faststart')
    function Cbr([int]$k) { return @('-b:v', "${k}k", '-minrate', "${k}k", '-maxrate', "${k}k", '-bufsize', "${k}k", '-x264-params', 'nal-hrd=cbr:filler=1') }
    Make $f.Alpha 75 '640x360' 5 ($h264 + $fast)
    Make $f.Bravo 75 '640x360' 5 $h264
    Make $f.Foxtrot 75 '854x480' 5 ($h264 + (Cbr 6000) + $fast)
    Make $f.Golf 50 '320x180' 25 ($h264 + $fast)
    Make $f.India 75 '854x480' 5 ($h264 + (Cbr 3000) + $fast)
    Make $f.Hotel 75 '854x480' 5 ($h264 + (Cbr 3000) + $fast)
    Make $f.Kilo 75 '640x360' 5 ($h264 + $fast)
    Make $f.Charlie 75 '640x360' 5 @('-c:v', 'mpeg4', '-q:v', '5', '-c:a', 'ac3', '-b:a', '128k')
    Make $f.Delta 75 '640x360' 5 $h264
    Make $f.Echo 75 '640x360' 5 ($h264 + $fast)
    Make $f.Juliet 75 '640x360' 5 ($h264 + $fast)
    & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=640x360:rate=1' -frames:v 1 ($f.Juliet -replace '\.mp4$', '.jpg')

    function Get-Md5([string]$path) {
        $md5 = [Security.Cryptography.MD5]::Create(); $fs = [IO.File]::OpenRead($path)
        try { return [BitConverter]::ToString($md5.ComputeHash($fs)) } finally { $fs.Dispose() }
    }
    function Get-Snapshot([string[]]$roots) { @(Get-ChildItem -LiteralPath $roots -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$(Get-Md5 $_.FullName)" }) -join "`n" }
    $sourcesBefore = Get-Snapshot @($src, $yt)

    $env:WATCH_SOURCES = "$movies;$marvel;$tv"; $env:WATCH_YOUTUBE = $yt; $env:WATCH_YT_SAVED = 'off'
    $env:WATCH_YT_DETAILS = Join-Path $base 'details'; $env:WATCH_YT_LOOKUP = 'off'; $env:WATCH_YT_CACHE = Join-Path $base 'ytcache'
    $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
    $env:WATCH_STAGING = $stage; $env:WATCH_DRY_RUN = $dry; $env:WATCH_TMDB = 'off'; $env:WATCH_REPORT_DIR = Join-Path $base 'report'
    $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'; $env:WATCH_HW_ENCODER = 'off'; $env:WATCH_ORDERS = Join-Path $base 'no-orders.txt'
    $LimitsA = '60,30,1000,10'     # longer than 60 s = too long; parts of about 30 s

    function Run([string]$key, [string]$script, [string]$typed, [string[]]$more = @()) {
        $ErrorActionPreference = 'Continue'
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Scripts $script)) + $more
        $o = ($typed | powershell @a 2>&1 | Out-String)
        $out[$key] = $o
        return $o
    }
    # "1`n`n" = send, all libraries; then each word is searched and its titles picked; then the quality
    function Send-Typed([string[]]$words, [string]$quality, [switch]$Replace) {
        $t = "1`n`n"; foreach ($w in $words) { $t += "$w`nA`nC`n" }
        $t += "D`n$quality`n"; if ($Replace) { $t += "y`n" }
        return $t + "y`nQ`n"
    }
    function Get-Json([string]$path) { if (Test-Path -LiteralPath $path) { return (Get-Content -Raw -LiteralPath $path | ConvertFrom-Json) }; return $null }
    function Get-PartFiles([string]$dir, [string]$name) { return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match ('^' + [regex]::Escape($name) + '\.part\d+\.mp4$') } | Sort-Object Name) }
    function Get-Dur([string]$path) { return [double]((& $ffprobe -v error -show_entries format=duration -of csv=p=0 $path) | Select-Object -First 1) }
    # The picture packets, as md5 of each packet's bytes (stream copy: nothing decoded or encoded)
    function Get-PacketHashes([string[]]$paths) {
        $all = New-Object System.Collections.Generic.List[string]
        foreach ($p in $paths) {
            foreach ($l in @(& $ffmpeg -hide_banner -v error -i $p -map 0:v:0 -c copy -f framemd5 - 2>$null)) {
                if ("$l" -match '^\s*#' -or -not "$l".Trim()) { continue }
                $all.Add(("$l" -split ',')[-1].Trim())
            }
        }
        return ,$all.ToArray()
    }
    function Test-SamePicture([string[]]$from, [string[]]$parts) {
        $a = Get-PacketHashes $from; $b = Get-PacketHashes $parts
        return ($a.Count -gt 0 -and $a.Count -eq $b.Count -and (($a -join ',') -eq ($b -join ',')))
    }
    # Finds the phone folder a title went to (dry run), e.g. Movies\<collection>\Alpha Film (2020)
    function Find-PhoneDir([string]$top, [string]$prefix) {
        $root = Join-Path $dry "Watch\$top"
        if (-not (Test-Path -LiteralPath $root)) { return $null }
        $d = @(Get-ChildItem -LiteralPath $root -Directory -Recurse | Where-Object { $_.Name -like "$prefix*" }) | Select-Object -First 1
        if ($d) { return $d.FullName }; return $null
    }
    function Get-SeasonDir([string]$show) { $d = Find-PhoneDir 'TV' $show; if ($d) { return (Join-Path $d 'Season 01') }; return $null }
    # Every check of one title sent in parts. $base = movie / video / S01E01; $json = its json name
    function Check-InParts([string]$what, [string]$dir, [string]$name, [string]$json, [double]$length, [string[]]$samePictureAs = @(), [int]$count = 0) {
        $parts = @(); if ($dir) { $parts = Get-PartFiles $dir $name }
        $j = $null; if ($dir) { $j = Get-Json (Join-Path $dir $json) }
        $n = "$what"
        Check "${n}: sent in parts ($($parts.Count)), no one-piece $name.mp4" ($parts.Count -ge 2 -and ($count -eq 0 -or $parts.Count -eq $count) -and -not (Test-Path -LiteralPath (Join-Path $dir "$name.mp4")))
        $okLen = $true; $okIx = $true; $sum = 0.0
        foreach ($p in $parts) {
            $d = Get-Dur $p.FullName; $sum += $d
            if ($d -gt $SafeMaxLengthSec + 0.5) { $okLen = $false }
            $ix = Get-Mp4IndexBytes $p.FullName
            if ($ix -gt $SafeMaxIndexBytes -or -not (Test-IndexAtFront (Get-Mp4BoxOrder $p.FullName))) { $okIx = $false }
        }
        Check "${n}: every part within the limits, its own index at the front" ($parts.Count -gt 0 -and $okLen -and $okIx)
        Check "${n}: the parts together are as long as the original" ([math]::Abs($sum - $length) -le 1)
        $listed = @(); if ($j) { $listed = @($j.parts) }
        $tot = 0; foreach ($x in $listed) { $tot += [long]$x.bytes }
        $sizesOk = $listed.Count -eq $parts.Count
        for ($i = 0; $sizesOk -and $i -lt $parts.Count; $i++) { $sizesOk = ($listed[$i].file -eq $parts[$i].Name -and [long]$listed[$i].bytes -eq $parts[$i].Length) }
        # (an episode json has no total "bytes", in one piece or in parts: only each part's size)
        $totalOk = $false; if ($j) { $totalOk = ($null -eq $j.PSObject.Properties['bytes'] -and $json -match '^S\d') -or [long]$j.bytes -eq $tot }
        Check "${n}: $json lists every part (file = part 1, sizes, bytes = all parts)" ($j -and $j.file -eq "$name.part01.mp4" -and $sizesOk -and $totalOk)
        if ($samePictureAs.Count -gt 0) {
            Check "${n}: no re-encoding (picture packets identical to the file that was split)" (Test-SamePicture $samePictureAs @($parts | ForEach-Object { $_.FullName }))
        }
    }

    #-----------------------------------------------------------------------
    Write-Host 'Before: with the real limits, a pre-converted copy, a shrunk copy and a sent title are each ONE piece'
    $env:WATCH_SPLIT_LIMITS = $null
    $o = Run 'stage-old' 'Watch-Phone-Sync.ps1' "6`n`ncharlie`nA`nD`n1`ny`nQ`n"
    $charlieStage = @(Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'movie.stage.json' | Where-Object { $_.DirectoryName -like '*Charlie Hero*' }) | Select-Object -First 1
    $charlieStaged = $null; if ($charlieStage) { $charlieStaged = Join-Path $charlieStage.DirectoryName 'movie.mp4' }
    Check 'AVI pre-converted (option 6) into ONE movie.mp4 in the staging folder' ($charlieStaged -and (Test-Path -LiteralPath $charlieStaged) -and (Get-PartFiles $charlieStage.DirectoryName 'movie').Count -eq 0)
    $o = Run 'shrink-old' 'Watch-Shrink-Video.ps1' "3`ny`n" @($f.India)
    $indiaStage = @(Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'movie.stage.json' | Where-Object { $_.DirectoryName -like '*India Old*' }) | Select-Object -First 1
    $indiaStaged = $null; if ($indiaStage) { $indiaStaged = Join-Path $indiaStage.DirectoryName 'movie.mp4' }
    Check 'movie shrunk (Watch-Shrink-Video) into ONE movie.mp4' ($indiaStaged -and (Test-Path -LiteralPath $indiaStaged))
    $o = Run 'kilo-whole' 'Watch-Phone-Sync.ps1' (Send-Typed @('kilo') '1')
    $kiloDir = Find-PhoneDir 'Movies' 'Kilo Why'
    Check 'a movie sent in one piece (movie.mp4)' ($kiloDir -and (Test-Path -LiteralPath (Join-Path $kiloDir 'movie.mp4')))
    $staleBefore = Get-Snapshot @($stage)

    # From here on a video longer than 60 s is "too long for the phone"
    $env:WATCH_SPLIT_LIMITS = $LimitsA
    $SafeMaxLengthSec = 60; $SafeMaxIndexBytes = 1000e6

    #-----------------------------------------------------------------------
    Write-Host 'Sync option 1, Original: every library, every kind of file'
    $o = Run 'sync1-original' 'Watch-Phone-Sync.ps1' (Send-Typed @('alpha', 'bravo', 'charlie', 'delta', 'echo', 'india', 'foxtrot') '1')
    Check 'sync 1: all 7 sent'                               ($o -match 'Done: 7 of 7 sent')
    Check 'sync 1: the split step says it does not re-encode' ($o -match 'Splitting into \d parts .*no re-encoding')
    Check-InParts 'D:\Movies, already Watch-safe (untouched)' (Find-PhoneDir 'Movies' 'Alpha Film') 'movie' 'movie.json' 75 @($f.Alpha) 3
    Check-InParts 'D:\Movies, MKV copied into MP4'            (Find-PhoneDir 'Movies' 'Bravo Saga') 'movie' 'movie.json' 75 @($f.Bravo)
    Check-InParts 'Marvel movie, AVI converted earlier (pre-converted one piece)' (Find-PhoneDir 'Movies' 'Charlie Hero') 'movie' 'movie.json' 75 @($charlieStaged)
    Check 'Marvel AVI: used the pre-converted copy, not converted again' ($o -match 'Using the copy pre-converted' -and $o -notmatch 'Fixing: re-encode picture')
    Check-InParts 'Marvel TV episode (MKV)'                    (Get-SeasonDir 'Delta Show') 'S01E01' 'S01E01.json' 75 @($f.Delta)
    Check-InParts 'D:\TV episode, already Watch-safe'          (Get-SeasonDir 'Echo Show') 'S01E01' 'S01E01.json' 75 @($f.Echo)
    Check-InParts 'shrunk earlier, still one piece'            (Find-PhoneDir 'Movies' 'India Old') 'movie' 'movie.json' 75 @($indiaStaged)
    Check-InParts 'big bitrate film at Original (untouched)'   (Find-PhoneDir 'Movies' 'Foxtrot Rate') 'movie' 'movie.json' 75 @($f.Foxtrot)
    Check 'episodes: no json per part'                       (-not (Test-Path -LiteralPath (Join-Path (Get-SeasonDir 'Echo Show') 'S01E01.part02.json')))
    Check 'staging copies left as they were (still one piece)' ((Get-Snapshot @($stage)) -eq $staleBefore)

    Write-Host 'Sync option 1 at 1080p and at 720p (the picture is shrunk once, then split without re-encoding)'
    $foxDir = Find-PhoneDir 'Movies' 'Foxtrot Rate'
    $origBytes = (Get-Item -LiteralPath $f.Foxtrot).Length
    $frames = (Get-PacketHashes @($f.Foxtrot)).Count
    foreach ($q in @(@{ N = '2'; Name = '1080p' }, @{ N = '3'; Name = '720p' })) {
        $o = Run "sync1-$($q.Name)" 'Watch-Phone-Sync.ps1' (Send-Typed @('foxtrot') $q.N -Replace)
        Check "$($q.Name): shrunk to $($q.Name)"            ($o -match "Fixing: shrink to $($q.Name)" -and $o -match 'Done: 1 of 1 sent')
        Check-InParts "$($q.Name)" $foxDir 'movie' 'movie.json' 75
        $p = @(Get-PartFiles $foxDir 'movie'); $sz = 0; foreach ($x in $p) { $sz += $x.Length }
        Check "$($q.Name): smaller than the original"       ($sz -gt 0 -and $sz -lt $origBytes * 0.9)
        Check "$($q.Name): every picture frame is there once" ((Get-PacketHashes @($p | ForEach-Object { $_.FullName })).Count -eq $frames)
    }

    Write-Host 'Sync option 7: a YouTube video, already Watch-safe'
    $o = Run 'sync7' 'Watch-Phone-Sync.ps1' "7`njuliet`nA`nD`n1`ny`nQ`n"
    Check-InParts 'YouTube video (untouched)' (Find-PhoneDir 'YouTube' '2026-01-02 - Juliet Stream') 'video' 'video.json' 75 @($f.Juliet) 3

    Write-Host 'Sync option 6 (pre-convert) makes parts in the staging folder; option 1 sends them as they are'
    $o = Run 'stage-new' 'Watch-Phone-Sync.ps1' "6`n`nbravo`nA`nD`n1`ny`nQ`n"
    $bravoStageDir = @(Get-ChildItem -LiteralPath $stage -Recurse -Directory | Where-Object { $_.Name -like 'Bravo Saga*' }) | Select-Object -First 1
    $bsp = @(); $bsm = $null
    if ($bravoStageDir) { $bsp = Get-PartFiles $bravoStageDir.FullName 'movie'; $bsm = Get-Json (Join-Path $bravoStageDir.FullName 'movie.stage.json') }
    Check 'option 6: the MKV staged in parts, no one-piece copy' ($bsp.Count -ge 2 -and $bsm -and @($bsm.parts).Count -eq $bsp.Count -and -not (Test-Path -LiteralPath (Join-Path $bravoStageDir.FullName 'movie.mp4')))
    Check 'option 6: no re-encoding of the picture'        ($bsp.Count -ge 2 -and (Test-SamePicture @($f.Bravo) @($bsp | ForEach-Object { $_.FullName })))
    $o = Run 'sync1-staged-parts' 'Watch-Phone-Sync.ps1' (Send-Typed @('bravo') '1' -Replace)
    $bravoDir = Find-PhoneDir 'Movies' 'Bravo Saga'
    $same = $bsp.Count -ge 2; foreach ($p in $bsp) { if (-not (Test-Path -LiteralPath (Join-Path $bravoDir $p.Name)) -or (Get-Md5 $p.FullName) -ne (Get-Md5 (Join-Path $bravoDir $p.Name))) { $same = $false } }
    Check 'sync 1: sent the staged parts as they are'      ($o -match 'It is in \d parts already' -and $same)

    Write-Host 'Watch-Shrink-Video makes a new copy straight into parts; Sync sends them'
    $o = Run 'shrink-new' 'Watch-Shrink-Video.ps1' "3`ny`n" @($f.Hotel)
    $hotelStageDir = @(Get-ChildItem -LiteralPath $stage -Recurse -Directory | Where-Object { $_.Name -like 'Hotel Shrink*' }) | Select-Object -First 1
    $hsp = @(); if ($hotelStageDir) { $hsp = Get-PartFiles $hotelStageDir.FullName 'movie' }
    Check 'shrink: the new copy is in parts'                ($hsp.Count -ge 2 -and -not (Test-Path -LiteralPath (Join-Path $hotelStageDir.FullName 'movie.mp4')))
    $o = Run 'sync1-shrunk-parts' 'Watch-Phone-Sync.ps1' (Send-Typed @('hotel') '1')
    Check-InParts 'shrunk copy in parts, sent' (Find-PhoneDir 'Movies' 'Hotel Shrink') 'movie' 'movie.json' 75 @($hsp | ForEach-Object { $_.FullName })

    Write-Host "Why won't it play: a movie sent in one piece is fixed and sent again in parts"
    $o = Run 'why' 'Watch-Why-Wont-It-Play.ps1' "kilo`n1`nD`ny`n1`n"
    Check 'why: says the copy on the phone is too long in one piece' ($o -match 'too big for the phone''s player in one piece')
    Check-InParts 'Why fix-and-resend' $kiloDir 'movie' 'movie.json' 75 @($f.Kilo)

    Write-Host 'Library Report: movies and TV episodes say they go in parts'
    $o = Run 'report' 'Watch-Library-Report.ps1' '' @('-NoOpen')
    $csv = @(); $cf = Join-Path $env:WATCH_REPORT_DIR 'library-report.csv'; if (Test-Path $cf) { $csv = @(Import-Csv $cf) }
    foreach ($t in @('Alpha Film', 'Bravo Saga', 'Charlie Hero', 'Juliet Stream')) {
        $row = @($csv | Where-Object { $_.Title -like "*$t*" }) | Select-Object -First 1
        Check "report: $t says 'sent in N parts'" ($row -and $row.Note -match 'sent in \d+ parts')
    }
    foreach ($t in @('Delta Show', 'Echo Show')) {
        $row = @($csv | Where-Object { $_.Title -like "*$t*" -and $_.Kind -eq 'Episode' }) | Select-Object -First 1
        Check "report: the $t episode says 'sent in N parts'" ($row -and $row.Note -match 'sent in \d+ parts')
    }

    #-----------------------------------------------------------------------
    Write-Host 'The last safety check, the 50 GB cap and the sizes (shared code on the files above)'
    $alphaDir = Find-PhoneDir 'Movies' 'Alpha Film'
    $harness = @"
`$ErrorActionPreference = 'Stop'
. '$Scripts\WatchCommon.ps1'
[void](Initialize-Ffmpeg 'test'); [void](New-Item -ItemType Directory -Force -Path `$WorkDir)
`$script:TmdbOff = `$true; `$script:Quality = 'Original'
function Sum([string]`$dir) { `$t = 0.0; foreach (`$x in @(Get-ChildItem -LiteralPath `$dir -Recurse -File)) { `$t += `$x.Length }; return `$t }
# 7. the gate
`$alpha = '$($f.Alpha)'
'gate1=' + (Get-VideoSendRefusal `$alpha 'movie.mp4')
try { Send-File `$alpha 'Movies/_Singles/Gate Test (2000)' 'movie.mp4'; 'gate2=sent' } catch { 'gate2=' + `$_.Exception.Message }
'gate3=' + (Test-Path -LiteralPath (Join-Path `$DryRoot 'Movies\_Singles\Gate Test (2000)'))
`$part = Join-Path '$alphaDir' 'movie.part01.mp4'
'gate4=[' + (Get-VideoSendRefusal `$part 'movie.part01.mp4') + ']'
`$keep = `$SafeMaxIndexBytes; `$SafeMaxIndexBytes = 1000
'gate5=' + (Get-VideoSendRefusal `$part 'movie.part01.mp4')
`$SafeMaxIndexBytes = `$keep
'gate6=[' + (Get-VideoSendRefusal `$alpha 'movie.en.srt') + ']'
# 8. sizes: the phone list, the space used, a title's size, staged and shrunk copies
`$t = @(Get-TargetItems) | Where-Object { `$_.PhoneDir -like 'Movies/*/Alpha Film (2020)' } | Select-Object -First 1
'cap1=' + ([long]`$t.Bytes -eq [long](Sum '$alphaDir'))
`$e = @(Get-TargetItems) | Where-Object { `$_.PhoneDir -like 'TV/Echo Show*/Season 01' } | Select-Object -First 1
'cap2=' + (`$e -and [long]`$e.Bytes -eq [long](Sum (Join-Path `$DryRoot (`$e.PhoneDir -replace '/', '\'))))
'cap3=' + ([long](Get-TargetInfo).Used -eq [long](Sum `$DryRoot))
`$j = Get-Content -Raw -LiteralPath (Join-Path '$alphaDir' 'movie.json') | ConvertFrom-Json
`$parts = @(ConvertFrom-PartsJson `$j.parts '$alphaDir'); `$all = 0.0; foreach (`$p in `$parts) { `$all += (Get-Item -LiteralPath `$p.Path).Length }
`$real = Get-PrepBytes @{ Parts = `$parts }
'cap4=' + ([long]`$real -eq [long]`$all -and `$parts.Count -ge 2)
`$CapBytes = 1e9
try { Test-RealSize `$real 0 (1e9 - `$real + 1); 'cap5=fits' } catch { 'cap5=refused: ' + `$_ }
try { Test-RealSize `$real 0 (1e9 - `$real - 1); 'cap6=fits' } catch { 'cap6=refused: ' + `$_ }
`$items = @(Get-Library)
`$bravo = `$items | Where-Object { `$_.Title -eq 'Bravo Saga' } | Select-Object -First 1
`$st = Get-StagedFile `$bravo.Files[0] `$bravo.PhoneDir 'movie' 'Original'
`$sb = 0.0; foreach (`$p in @(`$st.Parts)) { `$sb += (Get-Item -LiteralPath `$p.Path).Length }; foreach (`$s in @(`$st.Subs)) { `$sb += `$s.Length }
'cap7=' + (@(`$st.Parts).Count -ge 2 -and [long]`$st.Bytes -eq [long]`$sb)
`$hotel = `$items | Where-Object { `$_.Title -eq 'Hotel Shrink' } | Select-Object -First 1
`$st = Get-StagedFile `$hotel.Files[0] `$hotel.PhoneDir 'movie' ''
Set-ShrunkSizes @(`$hotel)
'cap8=' + (@(`$st.Parts).Count -ge 2 -and [long]`$hotel.Bytes -eq [long]`$st.Bytes -and `$hotel.Label -match 'shrunk copy')
# 7. if a bug ever skipped the split, the whole file is refused and the copy on the phone stays
function Complete-WatchSafe([string]`$path, `$r, [string]`$outDir, [string]`$baseName, `$chapters = `$null, [bool]`$removeWhole = `$false) { return `$null }
`$kilo = `$items | Where-Object { `$_.Title -eq 'Kilo Why' } | Select-Object -First 1
`$kilo.OnPhone = `$true
`$before = @(Get-ChildItem -LiteralPath '$kiloDir' -File | ForEach-Object { "`$(`$_.Name)|`$(`$_.Length)" }) -join ';'
'bug1=' + (Send-Items @(`$kilo) @{ Used = 0.0; Free = `$null; Dirs = @{} })
`$after = @(Get-ChildItem -LiteralPath '$kiloDir' -File | ForEach-Object { "`$(`$_.Name)|`$(`$_.Length)" }) -join ';'
'bug2=' + (`$before -eq `$after -and `$before -match 'movie\.part02\.mp4')
Remove-Item -LiteralPath `$WorkDir -Recurse -Force -ErrorAction SilentlyContinue
"@
    $hf = Join-Path $base 'harness.ps1'; [IO.File]::WriteAllText($hf, $harness)
    $ErrorActionPreference = 'Continue'
    $h = (powershell -NoProfile -ExecutionPolicy Bypass -File $hf 2>&1 | Out-String)
    $ErrorActionPreference = 'Stop'
    $out['harness'] = $h
    function Val([string]$k) { if ($h -match "(?m)^$k=(.*)$") { return $Matches[1].Trim() }; return '' }
    Check 'gate: a 75 s file is refused, naming the file and why' ((Val 'gate1') -match '^NOT SENT - movie\.mp4 \(.*Alpha Film \(2020\)\.mp4\) is too big for the phone''s player in one piece: 75 s long \(the limit is 60 s\)' -and (Val 'gate1') -match 'would not play on the phone')
    Check 'gate: Send-File refuses it and writes nothing' ((Val 'gate2') -match '^NOT SENT - movie\.mp4' -and (Val 'gate3') -eq 'False')
    Check 'gate: a part within the limits may go'          ((Val 'gate4') -eq '[]')
    Check 'gate: an index over the limit is refused too'   ((Val 'gate5') -match 'NOT SENT - movie\.part01\.mp4 .*its index is .* \(the limit is 1 KB|NOT SENT - movie\.part01\.mp4 .*its index is .*\(the limit is 0 MB\)')
    Check 'gate: only video files are checked'             ((Val 'gate6') -eq '[]')
    Check 'gate: a skipped split is refused before anything is sent' ((Val 'bug1') -eq '0' -and $h -match 'NOT SENT - movie\.mp4 .*Kilo Why')
    Check 'gate: the copy already on the phone is kept'    ((Val 'bug2') -eq 'True' -and $h -match 'The copy already on the phone was left as it was')
    Check 'cap: Remove list size of a movie = all its parts' ((Val 'cap1') -eq 'True')
    Check 'cap: Remove list size of a season with an episode in parts' ((Val 'cap2') -eq 'True')
    Check 'cap: space used on the phone counts every part' ((Val 'cap3') -eq 'True')
    Check 'cap: a title in parts counts all its parts'     ((Val 'cap4') -eq 'True')
    Check 'cap: refused when all the parts together go over' ((Val 'cap5') -match '^refused: .*cap' -and (Val 'cap6') -eq 'fits')
    Check 'cap: a pre-converted copy in parts counts all of them' ((Val 'cap7') -eq 'True')
    Check 'cap: a shrunk copy in parts shows its whole size in the list' ((Val 'cap8') -eq 'True')

    #-----------------------------------------------------------------------
    Write-Host 'Remove and Remove watched take every part with them'
    $o = Run 'remove' 'Watch-Phone-Sync.ps1' "2`nalpha`nA`nD`ny`nQ`n"
    Check 'remove: the movie in parts is gone, all parts'  (-not (Find-PhoneDir 'Movies' 'Alpha Film') -and $o -match 'Removed: Alpha Film')
    $bravoDir = Find-PhoneDir 'Movies' 'Bravo Saga'; $echoDir = Get-SeasonDir 'Echo Show'; $deltaDir = Get-SeasonDir 'Delta Show'
    $ids = @()
    $rel = $bravoDir.Substring((Join-Path $dry 'Watch\Movies').Length + 1) -replace '\\', '/'; $ids += $rel
    foreach ($d in @($echoDir, $deltaDir)) { $ids += ((Split-Path -Leaf (Split-Path -Parent $d)) + '/S01E01') }
    $state = Join-Path $dry 'Watch\.state'; [void](New-Item -ItemType Directory -Force -Path $state)
    [IO.File]::WriteAllText((Join-Path $state 'watched.json'), '{' + (($ids | ForEach-Object { '"' + $_ + '": {"at": "2026-12-01T10:00:00"}' }) -join ', ') + '}')
    $o = Run 'remove-watched' 'Watch-Phone-Sync.ps1' "8`nD`ny`nQ`n"
    Check 'remove watched: lists the movie and both seasons in parts' ($o -match '3 watched title\(s\)')
    Check 'remove watched: movie in parts removed'          (-not (Test-Path -LiteralPath $bravoDir))
    Check 'remove watched: seasons with an episode in parts removed' (-not (Test-Path -LiteralPath $echoDir) -and -not (Test-Path -LiteralPath $deltaDir))
    Check 'remove watched: an unwatched title in parts stays' ((Get-PartFiles (Find-PhoneDir 'Movies' 'Charlie Hero') 'movie').Count -ge 2)

    #-----------------------------------------------------------------------
    Write-Host 'The index limit: a short video whose index is too big goes in parts too'
    $gix = Get-Mp4IndexBytes $f.Golf
    $limitMb = [math]::Round($gix / 2 / 1e6, 6)
    $env:WATCH_SPLIT_LIMITS = '100000,20,' + $limitMb.ToString([Globalization.CultureInfo]::InvariantCulture)
    $SafeMaxLengthSec = 100000; $SafeMaxIndexBytes = $limitMb * 1e6
    $o = Run 'sync1-index' 'Watch-Phone-Sync.ps1' (Send-Typed @('golf') '1')
    Check 'index: the reason is the index, not the length'  ($o -match 'its index is .* \(the limit is' -and $o -notmatch 'Golf.*hours long')
    Check-InParts 'index over the limit' (Find-PhoneDir 'Movies' 'Golf Index') 'movie' 'movie.json' 50 @($f.Golf)

    Check 'no .part work folders or files left'            (@(Get-ChildItem -LiteralPath $stage, $dry -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.part' }).Count -eq 0)
    Check 'source folders untouched (every byte)'           ((Get-Snapshot @($src, $yt)) -eq $sourcesBefore)
} finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    if ($script:Fail -gt 0) {   # keep what each tool printed, to see why
        $keep = Join-Path $logDir "test-parts-every-case-$PID"
        [void](New-Item -ItemType Directory -Force -Path $keep)
        foreach ($k in $out.Keys) { [IO.File]::WriteAllText((Join-Path $keep "$k.txt"), [string]$out[$k]) }
        Write-Host "  What the tools printed is in $keep" -ForegroundColor Yellow
    }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
