#===========================================================================
#  Tests for Session 23: long videos go to the phone in parts, and the PC
#  tools that list videos now see the YouTube videos too.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-LongVideos.ps1 [-RulesOnly]
#
#  1. Rules (no ffmpeg): the length / index limits, how many parts, where to
#     cut (chapters), the parts check - and the real 16-hour video from
#     D:\Watch-Staging when it is on this PC (read only).
#  2. End to end (needs ffmpeg, about 3 minutes): fake folders in %TEMP%, the
#     limits shrunk to minutes (WATCH_SPLIT_LIMITS), and the real scripts run
#     with typed answers and WATCH_DRY_RUN:
#       Shrink a YouTube video (one piece), send it, Why-Wont-It-Play finds it
#       by "kingdom", checks the shrunk copy, says why the phone can't play it,
#       shows the phone's error log and sends it again in parts; Shrink again
#       only splits the old copy; Sync sends movies, episodes and YouTube in
#       parts; Library Report, Pre-convert and Smoke Test list YouTube.
#  Never touches D:\Movies, D:\Youtube or the phone.
#===========================================================================
param([switch]$RulesOnly)
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot
. (Join-Path $Scripts 'WatchSafe.ps1')

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}

#===========================================================================
#  1. Rules
#===========================================================================
Write-Host 'Length limits (5 hours, index 20 MB)'
$big = Get-LengthProblem 57509.47 75620000
Check '16-hour video with a 75.6 MB index is too big'   ($big -match '16\.0 hours' -and $big -match '75\.6 MB')
Check 'the reason names both limits'                    ($big -match 'limit is 5\.0 hours' -and $big -match 'limit is 20 MB')
Check '4.8-hour video with a 16.5 MB index is fine (it plays on the phone)' ($null -eq (Get-LengthProblem 17166 16520000))
Check '5.5 hours, small index: too long'                ((Get-LengthProblem (5.5 * 3600) 10e6) -match 'hours long' -and (Get-LengthProblem (5.5 * 3600) 10e6) -notmatch 'index')
Check '3 hours, 25 MB index: index too big'             ((Get-LengthProblem (3 * 3600) 25e6) -match 'index is 25 MB' -and (Get-LengthProblem (3 * 3600) 25e6) -notmatch 'hours long')
Check 'exactly 5 hours is still fine'                   ($null -eq (Get-LengthProblem (5 * 3600) 0))
Check 'a normal 2-hour film is fine'                    (-not (Test-NeedsSplit 7200 4e6))

Write-Host 'How many parts'
Check '16 hours, 75.6 MB index: 8 parts'                ((Get-PartCount 57509.47 75620000) -eq 8)
Check '6 hours, small index: 3 parts'                   ((Get-PartCount (6 * 3600) 10e6) -eq 3)
Check '5.5 hours, 45 MB index: 5 parts (index at most 10 MB each)' ((Get-PartCount (5.5 * 3600) 45e6) -eq 5)
Check 'a few ms over 6 hours is still 3 parts'         ((Get-PartCount (6 * 3600 + 0.04) 0) -eq 3)
Check 'never fewer than 2'                              ((Get-PartCount 3600 21e6) -eq 3 -and (Get-PartCount 100 0) -eq 2)

Write-Host 'Where to cut'
$even = Get-SplitTargets 57600 8 @()
Check 'no chapters: 7 cuts, every 2 hours'              ($even.Count -eq 7 -and $even[0].Sec -eq 7200 -and $even[6].Sec -eq 50400 -and -not $even[0].Chapter)
$ch = Get-SplitTargets 57600 8 @(0, 6800, 7500, 15000, 30000)
Check 'a chapter 5 min off: the cut moves to it'        ($ch[0].Sec -eq 7500 -and $ch[0].Chapter)
Check 'the nearer of two chapters wins'                 ($ch[0].Sec -eq 7500)
Check 'a chapter 10 min off moves the cut too'          ($ch[1].Sec -eq 15000 -and $ch[1].Chapter)
Check 'a chapter 30 min off does not'                   ($ch[3].Sec -eq 28800 -and -not $ch[3].Chapter)
$order = Get-SplitTargets 21600 3 @(9000, '7300', 7300, $null)
Check 'chapters out of order, repeated or empty are fine' ($order[0].Sec -eq 7300 -and $order[1].Sec -eq 14400)
$tight = Get-SplitTargets 7200 2 @(3500, 3590)
Check 'a cut never makes a part shorter than 10 min'    ((Get-SplitTargets 1500 2 @())[0].Sec -ge 600 -and $tight[0].Sec -eq 3590)
Check 'part names'                                      ((Get-PartName 'video' 1) -eq 'video.part01.mp4' -and (Get-PartName 'S01E01' 12) -eq 'S01E01.part12.mp4')

Write-Host 'The check before sending (one file, and parts)'
function V { [pscustomobject]@{ codec_type = 'video'; codec_name = 'h264'; width = 854; height = 480; pix_fmt = 'yuv420p'; profile = 'High'; level = 31; disposition = [pscustomobject]@{ attached_pic = 0 } } }
function A { [pscustomobject]@{ codec_type = 'audio'; codec_name = 'aac'; channels = 2; profile = 'LC' } }
function Probe([double]$dur) { [pscustomobject]@{ streams = @((V), (A)); format = [pscustomobject]@{ format_name = 'mov,mp4,m4a,3gp,3g2,mj2'; duration = "$dur" } } }
$front = @('ftyp', 'moov', 'mdat')
Check 'one file: too long is refused'                   ((Get-SendRefusal (Probe 57509) $front '.mp4' 57509 75620000) -match 'in one piece')
Check 'one file: index over 20 MB is refused'           ((Get-SendRefusal (Probe 7200) $front '.mp4' 7200 21e6) -match 'index is 21 MB')
Check 'one file: about to be split (-1) is not refused' ($null -eq (Get-SendRefusal (Probe 57509) $front '.mp4' 57509 -1))
Check 'one file: a normal film passes'                  ($null -eq (Get-SendRefusal (Probe 7200) $front '.mp4' 7200 4e6))
function Part([string]$n, [double]$d, [double]$ix = 8e6, $boxes = $front) { [pscustomobject]@{ Name = $n; Probe = (Probe $d); Boxes = $boxes; IndexBytes = $ix } }
$ok = @((Part 'video.part01.mp4' 7200.04), (Part 'video.part02.mp4' 7199.9), (Part 'video.part03.mp4' 3600.2))
Check 'parts: Watch-safe, same length together = fine'  ($null -eq (Get-PartsRefusal $ok 18000))
Check 'parts: 2 s short together = refused'             ((Get-PartsRefusal $ok 18002.5) -match 'together are 18,?000\.1 s')
Check 'parts: one part with a big index = refused'      ((Get-PartsRefusal @((Part 'video.part01.mp4' 9000 25e6), (Part 'video.part02.mp4' 9000)) 18000) -match 'video\.part01\.mp4: .*index is 25 MB')
Check 'parts: index at the end = refused'               ((Get-PartsRefusal @((Part 'a.part01.mp4' 100 1e5 @('ftyp', 'mdat', 'moov')), (Part 'a.part02.mp4' 100)) 200) -match 'a\.part01\.mp4: .*index')
Check 'parts: just one = refused'                       ((Get-PartsRefusal @((Part 'a.part01.mp4' 100)) 100) -match '1 part')

Write-Host 'The real video that will not play (read only)'
$real = 'D:\Watch-Staging\YouTube\2CPhoenix\2026-03-21 - A Kingdom Hearts 1 Deep Dive (4OEsXpxqCPc)\video.mp4'
if (Test-Path -LiteralPath $real) {
    $rix = Get-Mp4IndexBytes $real
    Check 'real file: index is 75.6 MB, at the front'   ($rix -gt 75.5e6 -and $rix -lt 75.7e6 -and (Test-IndexAtFront (Get-Mp4BoxOrder $real)))
    Check 'real file: refused in one piece'             ((Get-LengthProblem 57509.47 $rix) -match '75\.6 MB')
    Check 'real file: goes as 8 parts'                  ((Get-PartCount 57509.47 $rix) -eq 8)
} else { Write-Host '  (the real 16-hour video is not on this PC: skipped)' -ForegroundColor Yellow }

#===========================================================================
#  2. End to end
#===========================================================================
function Find-Tool($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue; if ($c) { return $c.Source }
    if ($env:LOCALAPPDATA) { $l = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"; if (Test-Path $l) { return $l } }
    return $null
}
$ffmpeg = Find-Tool 'ffmpeg'; $ffprobe = Find-Tool 'ffprobe'
if ($RulesOnly -or -not $ffmpeg -or -not $ffprobe) {
    if (-not $RulesOnly) { Write-Host '  (ffmpeg not found: end-to-end tests skipped)' -ForegroundColor Yellow }
} else {
    $base = Join-Path ([IO.Path]::GetTempPath()) "wtest-long-$PID"
    $names = 'WATCH_SOURCES', 'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_YT_DETAILS', 'WATCH_YT_LOOKUP', 'WATCH_YT_CACHE',
        'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_STAGING', 'WATCH_DRY_RUN', 'WATCH_TMDB', 'WATCH_BACKUP_DIR',
        'WATCH_HW_ENCODER', 'WATCH_ORDERS', 'WATCH_REPORT_DIR', 'WATCH_SPLIT_LIMITS'
    $old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
    $logDir = Join-Path (Split-Path -Parent $Scripts) 'logs'
    $logsBefore = @(Get-ChildItem -LiteralPath $logDir -Filter 'phone-player-errors-*.txt' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    try {
        Write-Host 'Making fake folders (about a minute)...'
        $movies = Join-Path $base 'src\Movies'; $tv = Join-Path $base 'src\TV'; $yt = Join-Path $base 'Youtube'
        $stage = Join-Path $base 'staging'; $dry = Join-Path $base 'dry'; $rep = Join-Path $base 'report'
        $chan = Join-Path $yt 'Chan'
        $kStem = Join-Path $chan 'Chan - 2026-03-21 - A Kingdom Deep Dive (KKKKKKKKKKK)'
        $sStem = Join-Path $chan 'Chan - 2026-03-20 - Short One (SSSSSSSSSSS)'
        $longFilm = Join-Path $movies 'Longfilm (2020).mkv'
        $jurassic = Join-Path $movies 'Jurassic World Fallen Kingdom (2018).mp4'
        $episode = Join-Path $tv 'Show\Season 01\Show - S01E01 - Pilot.mp4'
        [void](New-Item -ItemType Directory -Force -Path $movies, $chan, (Split-Path -Parent $episode), $dry)
        $chapFile = Join-Path $base 'chapters.txt'
        [IO.File]::WriteAllText($chapFile, ";FFMETADATA1`n[CHAPTER]`nTIMEBASE=1/1000`nSTART=0`nEND=95000`ntitle=One`n[CHAPTER]`nTIMEBASE=1/1000`nSTART=95000`nEND=185000`ntitle=Two`n[CHAPTER]`nTIMEBASE=1/1000`nSTART=185000`nEND=360000`ntitle=Three`n")
        function Make([string]$path, [int]$sec, [string]$size, [string[]]$extra = @(), [switch]$Chapters) {
            $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "testsrc2=size=${size}:rate=5", '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000')
            if ($Chapters) { $a += @('-i', $chapFile, '-map', '0:v', '-map', '1:a', '-map_metadata', '2') }
            $a += @('-t', "$sec", '-c:v', 'libx264', '-preset', 'ultrafast', '-g', '10', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '64k') + $extra + @($path)
            & $ffmpeg @a
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg could not make $path" }
        }
        $cbr = @('-b:v', '3000k', '-minrate', '3000k', '-maxrate', '3000k', '-bufsize', '3000k', '-x264-params', 'nal-hrd=cbr:filler=1')
        Make "$kStem.mp4" 360 '854x480' $cbr
        Make "$sStem.mp4" 30 '854x480'                                   # index at the end: pre-convert remuxes it
        Make $longFilm 360 '640x360' @() -Chapters
        Make $jurassic 65 '640x360' @('-movflags', '+faststart')
        Make $episode 360 '640x360' @('-movflags', '+faststart')
        foreach ($s in $kStem, $sStem) { & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=640x360:rate=1' -frames:v 1 "$s.jpg" }
        [IO.File]::WriteAllText("$kStem.txt", "A deep dive.`n`n0:00 Intro`n1:35 Middle`n3:05 End`n")
        [IO.File]::WriteAllText("$kStem.English.srt", "1`n00:00:01,000 --> 00:00:03,000`nHello`n`n2`n00:05:00,000 --> 00:05:02,000`nLate line`n")
        function Get-Md5([string]$path) {
            $md5 = [Security.Cryptography.MD5]::Create(); $fs = [IO.File]::OpenRead($path)
            try { return [BitConverter]::ToString($md5.ComputeHash($fs)) } finally { $fs.Dispose() }
        }
        function Get-Snapshot { @(Get-ChildItem -LiteralPath (Join-Path $base 'src'), $yt -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$(Get-Md5 $_.FullName)" }) -join "`n" }
        $before = Get-Snapshot

        $env:WATCH_SOURCES = "$movies;$tv"; $env:WATCH_YOUTUBE = $yt; $env:WATCH_YT_SAVED = 'off'
        $env:WATCH_YT_DETAILS = Join-Path $base 'details'; $env:WATCH_YT_LOOKUP = 'off'; $env:WATCH_YT_CACHE = Join-Path $base 'ytcache'
        $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
        $env:WATCH_STAGING = $stage; $env:WATCH_DRY_RUN = $dry; $env:WATCH_TMDB = 'off'; $env:WATCH_REPORT_DIR = $rep
        $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'; $env:WATCH_HW_ENCODER = 'off'; $env:WATCH_ORDERS = Join-Path $base 'no-orders.txt'
        $env:WATCH_SPLIT_LIMITS = $null                                  # the real limits first: 6 minutes is one piece
        function Run([string]$script, [string]$typed, [string[]]$more = @()) {
            $ErrorActionPreference = 'Continue'
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Scripts $script)) + $more
            return ($typed | powershell @a 2>&1 | Out-String)
        }
        function Get-Json([string]$path) { if (Test-Path -LiteralPath $path) { return (Get-Content -Raw -LiteralPath $path | ConvertFrom-Json) } ; return $null }
        function Get-PartFiles([string]$dir, [string]$baseName) { return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match ('^' + [regex]::Escape($baseName) + '\.part\d+\.mp4$') } | Sort-Object Name) }
        function Get-Dur([string]$path) { return [double]((& $ffprobe -v error -show_entries format=duration -of csv=p=0 $path) | Select-Object -First 1) }
        $kStageDir = Join-Path $stage 'YouTube\Chan\2026-03-21 - A Kingdom Deep Dive (KKKKKKKKKKK)'
        $kPhoneDir = Join-Path $dry 'Watch\YouTube\Chan\2026-03-21 - A Kingdom Deep Dive (KKKKKKKKKKK)'

        Write-Host 'Before parts: shrink the YouTube video to 480p (one piece) and send it'
        $o1 = Run 'Watch-Shrink-Video.ps1' "3`ny`n" @("$kStem.mp4")
        Check 'shrunk copy made, in one piece'  ((Test-Path (Join-Path $kStageDir 'video.mp4')) -and (Get-PartFiles $kStageDir 'video').Count -eq 0)
        $o2 = Run 'Watch-Phone-Sync.ps1' "7`nkingdom`n1`nD`n`ny`nQ`n"
        Check 'sent in one piece (as before)'   ((Test-Path (Join-Path $kPhoneDir 'video.mp4')) -and (Get-PartFiles $kPhoneDir 'video').Count -eq 0)
        # Watch on the phone could not play it and wrote its error log
        $logs = Join-Path $dry 'Watch\.logs'; [void](New-Item -ItemType Directory -Force -Path $logs)
        [IO.File]::WriteAllText((Join-Path $logs 'player-errors.txt'), "2026-12-01 09:00:00  Movies/_Singles/Other (2001)  File missing`n  file: x`n`n2026-12-01 10:15:00  yt/KKKKKKKKKKK  Out of memory`n  file: /sdcard/Watch/YouTube/Chan/.../video.mp4 (140 MB)`n  error: ERROR_CODE_IO_UNSPECIFIED (2000)`n  cause: java.lang.OutOfMemoryError: Failed to allocate`n`n")

        # From here on, the limits are minutes: a 6-minute video is "too long" and goes in parts of about 100 s
        $env:WATCH_SPLIT_LIMITS = '120,100,1000,20'

        Write-Host "Why won't it play: search 'kingdom', pick the YouTube video, fix it"
        $w = Run 'Watch-Why-Wont-It-Play.ps1' "kingdom`n2`nD`ny`n"
        Check 'why: the movie AND the YouTube video match "kingdom"' ($w -match 'Jurassic World Fallen Kingdom' -and $w -match 'A Kingdom Deep Dive')
        Check 'why: YouTube under its channel heading'   ($w -match '--- YouTube > Chan ---')
        Check 'why: YouTube tag on the row'              ($w -match '\[YouTube\]')
        Check 'why: the row says it has a shrunk copy'   ($w -match 'A Kingdom Deep Dive.*\(shrunk copy\)')
        Check 'why: checks the shrunk copy and says so'  ($w -match 'The copy in .*staging \(shrunk with Watch-Shrink-Video \(480p\)\)' -and $w -match 'sends this copy instead of the original')
        Check 'why: the copy is too long in one piece'   ($w -match 'Watch-Phone-Sync sends it in 4 parts')
        Check 'why: that is why the phone cannot play it' ($w -match "That is why the phone says ""Can't play this file""")
        Check 'why: shows what Watch logged for it'      ($w -match 'Watch could not play it 1 time' -and $w -match 'Out of memory' -and $w -notmatch 'File missing')
        Check 'why: the log copied to logs\'             ($w -match 'The whole log is copied to .*phone-player-errors-')
        Check 'why: sent again, in parts'                ((Get-PartFiles $kPhoneDir 'video').Count -eq 4 -and -not (Test-Path (Join-Path $kPhoneDir 'video.mp4')))
        $kj = Get-Json (Join-Path $kPhoneDir 'video.json')
        Check 'why: video.json lists the 4 parts'        ($kj -and @($kj.parts).Count -eq 4 -and $kj.file -eq 'video.part01.mp4')
        Check 'why: the staging copy was not changed'    ((Test-Path (Join-Path $kStageDir 'video.mp4')) -and (Get-PartFiles $kStageDir 'video').Count -eq 0)

        Write-Host 'Shrink again with the same size: only splits the old copy'
        $md5Whole = Get-Md5 (Join-Path $kStageDir 'video.mp4')
        $o3 = Run 'Watch-Shrink-Video.ps1' "3`ny`n" @("$kStem.mp4")
        $sp = Get-PartFiles $kStageDir 'video'
        $sm = Get-Json (Join-Path $kStageDir 'video.stage.json')
        Check 'shrink: says it only splits'              ($o3 -match 'already shrunk; split into about 4 parts' -and $o3 -match 'split into parts')
        Check 'shrink: 4 parts, the one-piece copy gone' ($sp.Count -eq 4 -and -not (Test-Path (Join-Path $kStageDir 'video.mp4')))
        Check 'shrink: stage.json lists the parts, still a 480p shrunk copy' ($sm -and @($sm.parts).Count -eq 4 -and $sm.video -eq 'video.part01.mp4' -and $sm.madeBy -eq 'shrink' -and $sm.shrinkChoice -eq '480p')
        Check 'shrink: captions and thumb kept'          ((Test-Path (Join-Path $kStageDir 'video.en.srt')) -and (Test-Path (Join-Path $kStageDir 'thumb.jpg')) -and @($sm.subs) -contains 'video.en.srt')
        $sum = 0.0; foreach ($p in $sp) { $sum += Get-Dur $p.FullName }
        Check 'shrink: parts together as long as the original' ([math]::Abs($sum - 360) -le 1)
        Check 'shrink: every part Watch-safe, index first' (@($sp | Where-Object { -not (Test-IndexAtFront (Get-Mp4BoxOrder $_.FullName)) }).Count -eq 0)
        # (each cut is on the last keyframe at or before the chapter; this 5 fps copy has one every 50 s at most)
        Check 'shrink: cut at the chapters (1:35, 3:05)' ($sm -and [double]$sm.parts[1].startSec -le 95 -and [double]$sm.parts[1].startSec -ge 45 -and [double]$sm.parts[2].startSec -le 185 -and [double]$sm.parts[2].startSec -ge 135 -and $o3 -match '2 of the cuts at chapter starts')
        Check 'shrink: no re-encoding (same picture data)' ($o3 -notmatch 'Converting|frame=' -or $o3 -match 'no re-encoding')
        $o4 = Run 'Watch-Shrink-Video.ps1' "3`n" @("$kStem.mp4")
        Check 'shrink a third time: nothing to do'       ($o4 -match 'Already shrunk this way' -and $o4 -match 'Nothing to shrink')

        Write-Host 'Sync option 7 sends the staged parts as they are'
        $o5 = Run 'Watch-Phone-Sync.ps1' "7`nkingdom`n1`nD`n`ny`ny`nQ`n"
        Check 'sync 7: uses the parts already made'      ($o5 -match 'It is in 4 parts already' -and $o5 -match 'Sending part 4 of 4')
        $same = $true; foreach ($p in $sp) { if ((Get-Md5 $p.FullName) -ne (Get-Md5 (Join-Path $kPhoneDir $p.Name))) { $same = $false } }
        Check 'sync 7: the phone parts = the staged parts' $same
        $kj = Get-Json (Join-Path $kPhoneDir 'video.json')
        Check 'video.json: chapters on the whole video'  ($kj -and @($kj.chapters).Count -eq 3 -and $kj.chapters[2].startSec -eq 185 -and $kj.durationSec -ge 359 -and $kj.durationSec -le 361)
        Check 'video.json: parts with start, length, size' ($kj -and [double]$kj.parts[0].startSec -eq 0 -and [double]$kj.parts[3].durationSec -gt 0 -and [long]$kj.parts[0].bytes -eq (Get-Item (Join-Path $kPhoneDir 'video.part01.mp4')).Length)
        $tot = 0; foreach ($p in $kj.parts) { $tot += [long]$p.bytes }
        Check 'video.json: bytes = all parts'            ($kj -and [long]$kj.bytes -eq $tot)
        Check 'sync 7: captions sent once, for the whole video' ((Test-Path (Join-Path $kPhoneDir 'video.en.srt')) -and (Get-Content -Raw (Join-Path $kPhoneDir 'video.en.srt')) -match '00:05:00,000')

        Write-Host 'Sync option 1: a movie (MKV with chapters) and an episode go in parts'
        $o6 = Run 'Watch-Phone-Sync.ps1' "1`n`nA`nD`n`ny`nQ`n"
        $lfDir = Join-Path $dry 'Watch\Movies\_Singles\Longfilm (2020)'
        $epDir = Join-Path $dry 'Watch\TV\Show\Season 01'
        $mj = Get-Json (Join-Path $lfDir 'movie.json')
        Check 'movie: 4 parts, no movie.mp4'             ((Get-PartFiles $lfDir 'movie').Count -eq 4 -and -not (Test-Path (Join-Path $lfDir 'movie.mp4')))
        Check 'movie.json: file = part 1, 4 parts'       ($mj -and $mj.file -eq 'movie.part01.mp4' -and @($mj.parts).Count -eq 4)
        Check 'movie: cut at its own chapters'           ($mj -and [double]$mj.parts[1].startSec -ge 93 -and [double]$mj.parts[1].startSec -le 95)
        Check 'movie: no chapter track left in the parts' (@(Get-PartFiles $lfDir 'movie' | Where-Object { (& $ffprobe -v error -show_entries stream=codec_type -of csv=p=0 $_.FullName) -match 'data|subtitle' }).Count -eq 0)
        $ej = Get-Json (Join-Path $epDir 'S01E01.json')
        Check 'episode: S01E01.part01..04 and its json'  ((Get-PartFiles $epDir 'S01E01').Count -eq 4 -and $ej -and $ej.file -eq 'S01E01.part01.mp4' -and @($ej.parts).Count -eq 4)
        Check 'episode: no stray json per part'          (-not (Test-Path (Join-Path $epDir 'S01E01.part02.json')))
        Check 'short movie: one piece as before'         (Test-Path (Join-Path $dry 'Watch\Movies\_Singles\Jurassic World Fallen Kingdom (2018)\movie.mp4'))
        $probe = @"
`$ErrorActionPreference = 'Stop'
. '$Scripts\WatchCommon.ps1'
`$s = Get-PhoneEpisodes
'codes=' + ((`$s['TV/Show/Season 01']) -join ',')
"@
        $pf = Join-Path $base 'eps.ps1'; [IO.File]::WriteAllText($pf, $probe)
        $po = (powershell -NoProfile -ExecutionPolicy Bypass -File $pf 2>&1 | Out-String)
        Check 'remove watched: an episode in parts is still S01E01, once' ($po -match 'codes=S01E01\s*$')

        Write-Host 'Library Report lists YouTube, with the parts note'
        $o7 = Run 'Watch-Library-Report.ps1' '' @('-NoOpen')
        $csv = @(); if (Test-Path (Join-Path $rep 'library-report.csv')) { $csv = @(Import-Csv (Join-Path $rep 'library-report.csv')) }
        $kr = @($csv | Where-Object { $_.Title -match 'A Kingdom Deep Dive' }) | Select-Object -First 1
        Check 'report: the YouTube videos are rows'      (@($csv | Where-Object { $_.Kind -eq 'YouTube' }).Count -eq 2)
        Check 'report: YouTube row grouped by channel'   ($kr -and $kr.'Collection or show' -eq 'Chan')
        Check 'report: says it goes in parts'            ($kr -and $kr.Note -match 'sent in 4 parts')
        Check 'report: says a shrunk copy is there'      ($kr -and $kr.Note -match 'shrunk copy in .*480p')
        Check 'report: totals line for the YouTube folder' ($o7 -match 'Youtube')

        Write-Host 'Pre-convert (option 6) lists YouTube: YouTube only'
        $o8 = Run 'Watch-Phone-Sync.ps1' "6`n4`nA`nD`n1`ny`nQ`n"
        Check 'option 6: offers "YouTube only"'          ($o8 -match '4 = YouTube only')
        Check 'option 6: channel heading in the list'    ($o8 -match '--- YouTube > Chan ---')
        Check 'option 6: the YouTube video staged'       (Test-Path (Join-Path $stage 'YouTube\Chan\2026-03-20 - Short One (SSSSSSSSSSS)\video.stage.json'))
        Check 'option 6: the shrunk one counts as done'  ($o8 -match '1 already pre-converted')

        Write-Host 'Smoke Test picks a YouTube video and sends one clip in parts'
        $o9 = Run 'Watch-Smoke-Test.ps1' "y`n"
        $smoke = Join-Path $dry 'Watch\Movies\Smoke Test'
        Check 'smoke: a YouTube clip picked'             ($o9 -match 'YouTube video\s+\S.*A Kingdom Deep Dive')
        $pd = @(Get-ChildItem -LiteralPath $smoke -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Video in parts' }) | Select-Object -First 1
        $pj = $null; if ($pd) { $pj = Get-Json (Join-Path $pd.FullName 'movie.json') }
        Check 'smoke: the clip in parts went as 3 parts' ($pd -and (Get-PartFiles $pd.FullName 'movie').Count -eq 3 -and $pj -and @($pj.parts).Count -eq 3)
        Check 'smoke: checklist says what to try'        ($o9 -match 'Part 1 of 3' -and $o9 -match 'Audio only from 0:15')

        Check 'no .part work folders or files left'     (@(Get-ChildItem -LiteralPath $stage, $dry -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.part' }).Count -eq 0)
        Check 'originals untouched'                      ((Get-Snapshot) -eq $before)
    } finally {
        foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
        if ($script:Fail -gt 0) {   # keep what each tool printed, to see why
            $keep = Join-Path $logDir "test-long-videos-$PID"
            [void](New-Item -ItemType Directory -Force -Path $keep)
            foreach ($v in 'o1', 'o2', 'w', 'o3', 'o4', 'o5', 'o6', 'o7', 'o8', 'o9') {
                $x = Get-Variable -Name $v -ValueOnly -ErrorAction SilentlyContinue
                if ($x) { [IO.File]::WriteAllText((Join-Path $keep "$v.txt"), [string]$x) }
            }
            Write-Host "  What the tools printed is in $keep" -ForegroundColor Yellow
        }
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        foreach ($f in @(Get-ChildItem -LiteralPath $logDir -Filter 'phone-player-errors-*.txt' -ErrorAction SilentlyContinue)) {
            if ($logsBefore -notcontains $f.FullName) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        }
    }
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
