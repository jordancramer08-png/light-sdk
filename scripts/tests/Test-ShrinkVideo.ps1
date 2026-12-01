#===========================================================================
#  Tests for Session 22: Watch-Shrink-Video.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-ShrinkVideo.ps1
#  Rule tests (ShrinkRules.ps1, Test-StagedCurrent) need only PowerShell.
#  With ffmpeg it also makes small 60 fps test clips in %TEMP% (a fake Movies
#  library, a TV episode, a YouTube channel and a damaged file), shrinks them
#  with the real script (typed answers, and a drag-and-drop run), and sends the
#  shrunk copies with Watch-Phone-Sync using WATCH_DRY_RUN (no phone).
#  Never touches D:\, Downloads or the phone.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot
. (Join-Path $Scripts 'WatchSafe.ps1')
. (Join-Path $Scripts 'LibraryRules.ps1')
. (Join-Path $Scripts 'ShrinkRules.ps1')

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}
function Near([double]$a, [double]$b, [double]$slack) { return ([math]::Abs($a - $b) -le $slack) }
# MD5 of a file with .NET (Get-FileHash can be missing when started from PowerShell 7)
function Get-Md5([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return 'missing' }
    $md5 = [Security.Cryptography.MD5]::Create(); $fs = [IO.File]::OpenRead($p)
    try { return [BitConverter]::ToString($md5.ComputeHash($fs)) } finally { $fs.Dispose(); $md5.Dispose() }
}
$GB = [double]1GB

#--- rules ---------------------------------------------------------------
Write-Host 'Size I type: picture bitrate'
# 5 GB over 1 hour, 128k sound: 5 GB x 0.95 x 8 / 1000 / 3600 - 128 = 11205.9 -> 11205
$t = Get-SizeTargetKbps (5 * $GB) 3600 128
Check '5 GB for 1 hour = 11205 kbit/s picture' ($t.Ok -and $t.VideoK -eq 11205)
$t = Get-SizeTargetKbps (5 * $GB) (6 * 3600) 128
Check '5 GB for 6 hours = 1760 kbit/s picture'  ($t.Ok -and $t.VideoK -eq 1760)
$est = Get-ShrinkEstimate (6 * 3600) $t.VideoK 128
Check 'that lands under 5 GB, within the 5% margin' ($est -le 5 * $GB -and $est -ge 5 * $GB * 0.94)
$t = Get-SizeTargetKbps (0.5 * $GB) (5 * 3600) 128
Check 'refused: 0.5 GB for 5 hours is under 300 kbit/s' (-not $t.Ok -and $t.VideoK -lt 300)
Check 'refusal says the smallest size that works' (Near $t.MinBytes ((300 + 128) * 1000 / 8 * 18000 / 0.95) 1)
$edge = Get-SizeTargetKbps $t.MinBytes (5 * 3600) 128
Check 'exactly that smallest size is accepted (300 kbit/s)' ($edge.Ok -and $edge.VideoK -ge 299 -and $edge.VideoK -le 300)
Check 'no length = not ok'                    (-not (Get-SizeTargetKbps (5 * $GB) 0 128).Ok)
Check '5.1 sound counts as 384 kbit/s'        ((Get-ShrinkAudioKbps @(6) 128) -eq 384 -and (Get-ShrinkAudioKbps @(2, 6) 128) -eq 512 -and (Get-ShrinkAudioKbps @(1) 96) -eq 96)
Check 'picture height follows the bitrate'    ((Get-HeightForKbps 3000) -eq 1080 -and (Get-HeightForKbps 1500) -eq 720 -and (Get-HeightForKbps 800) -eq 480)

Write-Host 'Typed sizes'
Check '"5" = 5 GB'          ((ConvertFrom-SizeText '5') -eq 5 * $GB)
Check '"5 GB" = 5 GB'       ((ConvertFrom-SizeText '5 GB') -eq 5 * $GB)
Check '"2,5gb" = 2.5 GB'    ((ConvertFrom-SizeText '2,5gb') -eq 2.5 * $GB)
Check '"800 MB" = 800 MB'   ((ConvertFrom-SizeText '800 MB') -eq 800 * [double]1MB)
Check '"lots" = not a size' ((ConvertFrom-SizeText 'lots') -eq 0)
Check 'size shown as "5 GB" / "800 MB"' ((Format-ShrinkSize (5 * $GB)) -eq '5 GB' -and (Format-ShrinkSize (800 * [double]1MB)) -eq '800 MB')

Write-Host '60 to 30 frames per second'
$f = Get-ShrinkFps '60/1' $true
Check '60 -> 30 (fps=30/1)'            ($f.Filter -eq '30/1' -and $f.OutFps -eq 30)
$f = Get-ShrinkFps '60000/1001' $true
Check '59.94 -> 29.97 (fps=30000/1001)' ($f.Filter -eq '30000/1001' -and (Near $f.OutFps 29.97 0.01))
Check '50 -> 25'                        ((Get-ShrinkFps '50/1' $true).Filter -eq '25/1')
Check '120 -> 30'                       ((Get-ShrinkFps '120/1' $true).OutFps -eq 30)
Check '30 stays 30'                     ($null -eq (Get-ShrinkFps '30/1' $true).Filter)
Check '29.97 stays'                     ($null -eq (Get-ShrinkFps '30000/1001' $true).Filter)
Check 'answer N: 60 stays 60'           ($null -eq (Get-ShrinkFps '60/1' $false).Filter -and (Get-ShrinkFps '60/1' $false).OutFps -eq 60)
Check 'unreadable rate: left alone'     ($null -eq (Get-ShrinkFps '0/0' $true).Filter)
Check 'kept at 60: twice the picture bitrate' ((Get-FpsVideoKbps 3850 60) -eq 7700 -and (Get-FpsVideoKbps 3850 30) -eq 3850 -and (Get-FpsVideoKbps 3850 120) -eq 7700)

Write-Host 'Estimate and plan'
$c1080 = @{ Name = '1080p'; Height = 1080; VideoK = 3850; AudioK = 160 }
$c480 = @{ Name = '480p'; Height = 480; VideoK = 900; AudioK = 96 }
Check 'estimate = (picture + sound) x length' ((Get-ShrinkEstimate 3600 900 96) -eq (996 * 1000 / 8 * 3600))
# The 23.9 GB case: 1080p 60 fps, 5 hours, stereo
$p30 = Get-ShrinkPlan $c1080 18000 '60/1' @(2) (23.9 * $GB) $true
$p60 = Get-ShrinkPlan $c1080 18000 '60/1' @(2) (23.9 * $GB) $false
Check '23.9 GB 5 h 60 fps at 1080p + Y = about 8.4 GB' ($p30.Ok -and (Near ($p30.Estimate / $GB) 8.4 0.1))
Check 'Y roughly halves the size of a 60 fps video' ($p60.Ok -and $p30.Estimate -lt $p60.Estimate * 0.55)
$p = Get-ShrinkPlan $c480 18000 '60/1' @(2) (23.9 * $GB) $true
Check '480p: 900 picture + 96 sound, 480 high' ($p.Ok -and $p.VideoK -eq 900 -and $p.AudioKTotal -eq 96 -and $p.Height -eq 480)
$p = Get-ShrinkPlan $c1080 3600 '24/1' @(2) (1 * $GB) $true
Check 'already smaller than the choice: left alone' (-not $p.Ok -and $p.Why -match 'already')
$p = Get-ShrinkPlan $c1080 0 '24/1' @(2) (1 * $GB) $true
Check 'no length: left alone with a reason' (-not $p.Ok -and $p.Why -match "length")
$p = Get-ShrinkPlan @{ Name = 'size'; TargetBytes = 5 * $GB } 18000 '60/1' @(2) (23.9 * $GB) $true
Check 'size 5 GB for 5 h: about 5 GB, 720p picture' ($p.Ok -and $p.Estimate -le 5 * $GB -and $p.Height -eq 720)
$p = Get-ShrinkPlan @{ Name = 'size'; TargetBytes = 0.5 * $GB } 18000 '60/1' @(2) (23.9 * $GB) $true
Check 'size 0.5 GB for 5 h: refused, says the minimum' (-not $p.Ok -and $p.Why -match 'too small' -and $p.Why -match 'at least')
Check 'choice text'  ((Get-ShrinkChoiceText $c480) -eq '480p' -and (Get-ShrinkChoiceText @{ Name = 'size'; TargetBytes = 5 * $GB }) -eq 'size 5 GB')
Check 'percent saved' ((Get-PercentSaved 100 25) -eq 75 -and (Get-PercentSaved 100 120) -eq 0)

Write-Host 'Sync accepts a shrunk copy at every quality'
$shr = [pscustomobject]@{ sourceBytes = 100; sourceTicks = 555; quality = 'Shrink'; videoBytes = 80; madeBy = 'shrink'; shrinkChoice = '720p' }
foreach ($q in @('Original', '1080p', '720p', '')) {
    Check "shrunk copy counts at '$q'" (Test-StagedCurrent $shr 100 555 $q 80)
}
Check 'shrunk copy: original changed size = not used' (-not (Test-StagedCurrent $shr 101 555 'Original' 80))
Check 'shrunk copy: original changed time = not used' (-not (Test-StagedCurrent $shr 100 556 'Original' 80))
Check 'shrunk copy: video cut short = not used'       (-not (Test-StagedCurrent $shr 100 555 'Original' 79))
$pre = [pscustomobject]@{ sourceBytes = 100; sourceTicks = 555; quality = 'Original'; videoBytes = 80 }
Check 'a pre-converted copy still needs its own quality' ((Test-StagedCurrent $pre 100 555 'Original' 80) -and -not (Test-StagedCurrent $pre 100 555 '720p' 80))

#--- end to end ------------------------------------------------------------
function Find-Tool($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue; if ($c) { return $c.Source }
    if ($env:LOCALAPPDATA) { $l = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"; if (Test-Path $l) { return $l } }
    return $null
}
$ffmpeg = Find-Tool 'ffmpeg'; $ffprobe = Find-Tool 'ffprobe'
if (-not $ffmpeg -or -not $ffprobe) {
    Write-Host '  (ffmpeg not found: the shrink run and send were skipped)' -ForegroundColor Yellow
} else {
    $base = Join-Path ([IO.Path]::GetTempPath()) "wtest-shrink-$PID"
    $movies = Join-Path $base 'Movies'; $yt = Join-Path $base 'Youtube'; $stage = Join-Path $base 'staging'; $dry = Join-Path $base 'dry'
    $names = 'WATCH_SOURCES', 'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_YT_DETAILS', 'WATCH_YT_LOOKUP', 'WATCH_YT_CACHE', 'WATCH_PROBE_CACHE',
        'WATCH_ENCODE_SPEED', 'WATCH_STAGING', 'WATCH_DRY_RUN', 'WATCH_TMDB', 'WATCH_BACKUP_DIR', 'WATCH_HW_ENCODER', 'WATCH_ORDERS'
    $old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
    try {
        Write-Host 'Making 60 fps test clips in %TEMP% (about 30 seconds)...'
        $movieFile = Join-Path $movies 'Shrink Test (2020).mp4'
        $epFile = Join-Path $movies 'Some Show\Season 01\Some Show - S01E01 - Pilot.mp4'
        $broken = Join-Path $movies 'Broken (2019).mp4'
        $chan = Join-Path $yt 'Chan One'
        $ytStem = Join-Path $chan 'Chan One - 2026-11-29 - Long Video (AAAAAAAAAAA)'
        [void](New-Item -ItemType Directory -Force -Path $movies, (Split-Path -Parent $epFile), $chan, $dry)
        function New-Clip([string]$path, [int]$sec) {
            & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1280x720:rate=60' -f lavfi -i 'sine=frequency=440:sample_rate=48000' `
                -t $sec -c:v libx264 -preset ultrafast -b:v 6000k -minrate 6000k -maxrate 6000k -bufsize 6000k -x264-params nal-hrd=cbr:filler=1 -pix_fmt yuv420p -c:a aac -b:a 128k -movflags +faststart $path
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg could not make $path" }
        }
        New-Clip "$ytStem.mp4" 24
        New-Clip $movieFile 16
        New-Clip $epFile 8
        [IO.File]::WriteAllBytes($broken, [byte[]](1..200 | ForEach-Object { 7 }) * 20)
        & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1280x720:rate=1' -frames:v 1 "$ytStem.jpg"
        [IO.File]::WriteAllText("$ytStem.txt", "A long test video.`n`n0:00 Intro`n0:10 Middle`n0:20 End`n")
        [IO.File]::WriteAllText("$ytStem.English.srt", "1`n00:00:00,100 --> 00:00:03,700`nHello there`n")
        function Get-Snapshot {
            @(Get-ChildItem -LiteralPath $movies, $yt -Recurse -File | Sort-Object FullName |
                ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$(Get-Md5 $_.FullName)" }) -join "`n"
        }
        $before = Get-Snapshot

        $env:WATCH_SOURCES = $movies; $env:WATCH_YOUTUBE = $yt; $env:WATCH_YT_SAVED = 'off'
        $env:WATCH_YT_DETAILS = Join-Path $base 'details'; $env:WATCH_YT_LOOKUP = 'off'; $env:WATCH_YT_CACHE = Join-Path $base 'ytcache'
        $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
        $env:WATCH_STAGING = $stage; $env:WATCH_DRY_RUN = $null; $env:WATCH_TMDB = 'off'
        $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'; $env:WATCH_HW_ENCODER = 'off'; $env:WATCH_ORDERS = Join-Path $base 'no-orders.txt'
        function Run-Shrink([string]$typed, [string[]]$dropped = @()) {
            $ErrorActionPreference = 'Continue'
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Scripts 'Watch-Shrink-Video.ps1')) + $dropped
            return ($typed | powershell @a 2>&1 | Out-String)
        }
        function Get-Video([string]$path) {
            $j = (& $ffprobe -v error -print_format json -show_streams -show_format -i $path) -join "`n" | ConvertFrom-Json
            return @{ Probe = $j; V = @($j.streams | Where-Object { $_.codec_type -eq 'video' })[0] }
        }

        Write-Host 'Double-click: All libraries, pick all, 480p, 60 -> 30, yes'
        $out = Run-Shrink "`nA`nD`n3`n`ny`n"
        $mDir = Join-Path $stage 'Movies\_Singles\Shrink Test (2020)'
        $eDir = Join-Path $stage 'TV\Some Show\Season 01'
        $yDir = Join-Path $stage 'YouTube\Chan One\2026-11-29 - Long Video (AAAAAAAAAAA)'
        $iY = $out.IndexOf('Chan One: Long Video'); $iM = $out.IndexOf('Shrink Test (2020)'); $iE = $out.IndexOf('Some Show S01E01')
        Check 'list: every library, biggest first (YouTube, movie, episode)' ($iY -ge 0 -and $iM -gt $iY -and $iE -gt $iM)
        Check 'list: library tags'                ($out -match '\[YouTube\]' -and $out -match '\[Movies\]')
        Check 'list: asks which library'          ($out -match 'Which library\?')
        Check 'list: shows how long each video is' ($out -match '1 min\s+Chan One: Long Video')
        # (Read-Host's own prompt is not printed when the answers are piped in; the line above it is)
        Check 'asks the 60 -> 30 question'        ($out -match 'picked video\(s\) at 60 frames per second')
        Check 'plan: estimate for each and a total' ($out -match '-> about' -and $out -match 'Total: ')
        Check 'plan: free space shown'            ($out -match 'Free space on ')
        Check 'damaged file: said why, carried on' ($out -match 'Left alone: Broken \(2019\)' -and $out -match "length can't be read")
        Check 'staged: movie'                     ((Test-Path (Join-Path $mDir 'movie.mp4')) -and (Test-Path (Join-Path $mDir 'movie.stage.json')))
        Check 'staged: TV episode'                ((Test-Path (Join-Path $eDir 'S01E01.mp4')) -and (Test-Path (Join-Path $eDir 'S01E01.stage.json')))
        Check 'staged: YouTube under its channel folder' ((Test-Path (Join-Path $yDir 'video.mp4')) -and (Test-Path (Join-Path $yDir 'video.stage.json')))
        Check 'YouTube: captions, thumbnail and description kept' ((Test-Path (Join-Path $yDir 'video.en.srt')) -and (Test-Path (Join-Path $yDir 'thumb.jpg')) -and (Test-Path (Join-Path $yDir 'video.description.txt')))
        Check 'no .part work folders left'        (@(Get-ChildItem -LiteralPath $stage -Recurse -Directory -Filter '*.part' -ErrorAction SilentlyContinue).Count -eq 0)
        if (Test-Path (Join-Path $yDir 'video.mp4')) {
            $v = Get-Video (Join-Path $yDir 'video.mp4')
            Check 'shrunk: 480 high'               ([int]$v.V.height -eq 480)
            Check 'shrunk: 30 frames per second'   ((ConvertFrom-FrameRate $v.V.avg_frame_rate) -gt 29 -and (ConvertFrom-FrameRate $v.V.avg_frame_rate) -lt 31)
            Check 'shrunk: H.264 8-bit 4:2:0'      ($v.V.codec_name -eq 'h264' -and $v.V.pix_fmt -eq 'yuv420p')
            Check 'shrunk: index at the front'     (Test-IndexAtFront (Get-Mp4BoxOrder (Join-Path $yDir 'video.mp4')))
            Check 'shrunk: Watch-safe, same length' ($null -eq (Get-SendRefusal $v.Probe (Get-Mp4BoxOrder (Join-Path $yDir 'video.mp4')) '.mp4' 24))
            Check 'shrunk: much smaller'           ((Get-Item (Join-Path $yDir 'video.mp4')).Length -lt (Get-Item "$ytStem.mp4").Length * 0.4)
            $m = Get-Content -Raw (Join-Path $yDir 'video.stage.json') | ConvertFrom-Json
            Check 'stage.json: made by the shrink tool, 480p, 30 fps' ($m.madeBy -eq 'shrink' -and $m.shrinkChoice -eq '480p' -and [double]$m.frameRate -eq 30)
            Check 'stage.json: original size and time recorded' ([long]$m.sourceBytes -eq (Get-Item "$ytStem.mp4").Length -and [long]$m.sourceTicks -eq (Get-Item "$ytStem.mp4").LastWriteTimeUtc.Ticks)
        } else { Check 'shrunk YouTube video readable' $false }
        Check 'summary: percent saved and time'   ($out -match '% saved' -and $out -match 'Total saved: ')
        Check 'summary: next step'                ($out -match 'Now double-click Watch-Phone-Sync.cmd and send it as usual\.')
        Check 'originals untouched'               ((Get-Snapshot) -eq $before)

        Write-Host 'Run again with the same choice: nothing to do'
        $out2 = Run-Shrink "`nA`nD`n3`n`n"
        Check 'list says shrunk already'          ($out2 -match 'shrunk already')
        Check 'same choice again: nothing to do'  ($out2 -match 'Already shrunk this way' -and $out2 -match 'Nothing to shrink')

        Write-Host 'Drag and drop the movie: size I type (too small first), keep 60 fps'
        $out3 = Run-Shrink "4`n0.5 MB`n4 MB`nn`ny`n" @($movieFile)
        Check 'drop: no list, just that file'     ($out3 -notmatch 'Pick videos to shrink' -and $out3 -match 'Shrink Test \(2020\)')
        Check 'drop: too-small size refused with the minimum' ($out3 -match '0\.5 MB is too small' -and $out3 -match 'needs at least')
        $mj = Get-Content -Raw (Join-Path $mDir 'movie.stage.json') | ConvertFrom-Json
        Check 'drop: stage.json says size 4 MB, 60 fps kept' ($mj.shrinkChoice -eq 'size 4 MB' -and [double]$mj.frameRate -eq 60)
        Check 'drop: about the size typed'        ((Get-Item (Join-Path $mDir 'movie.mp4')).Length -le 4.2 * [double]1MB -and (Get-Item (Join-Path $mDir 'movie.mp4')).Length -ge 1 * [double]1MB)
        $out4 = Run-Shrink '' @((Join-Path $base 'elsewhere.mp4'))
        Check 'drop: a file outside the libraries is left out' ($out4 -match "Can't find this file" -or $out4 -match 'Left out')

        Write-Host 'Sync uses the shrunk copies at every quality (in-process check)'
        $probe = @"
`$ErrorActionPreference = 'Stop'
. '$Scripts\WatchCommon.ps1'
`$f = New-Object IO.FileInfo '$movieFile'
`$y = New-Object IO.FileInfo '$ytStem.mp4'
`$e = New-Object IO.FileInfo '$epFile'
foreach (`$q in 'Original', '1080p', '720p') {
  `$a = Get-StagedFile `$f 'Movies/_Singles/Shrink Test (2020)' 'movie' `$q
  `$b = Get-StagedFile `$y 'YouTube/Chan One/2026-11-29 - Long Video (AAAAAAAAAAA)' 'video' `$q
  `$c = Get-StagedFile `$e 'TV/Some Show/Season 01' 'S01E01' `$q
  "`$q=`$([bool](`$a -and `$a.Shrunk -and `$b -and `$b.Shrunk -and `$c -and `$c.Shrunk))"
}
"@
        $pf = Join-Path $base 'probe.ps1'; [IO.File]::WriteAllText($pf, $probe)
        $pout = (powershell -NoProfile -ExecutionPolicy Bypass -File $pf 2>&1 | Out-String)
        foreach ($q in 'Original', '1080p', '720p') { Check "Sync takes all three shrunk copies at $q" ($pout -match "$q=True") }

        Write-Host 'Send with Watch-Phone-Sync (dry run): option 1 at Original, option 7 at 720p'
        $env:WATCH_DRY_RUN = $dry
        $ErrorActionPreference = 'Continue'
        $s1 = ("1`nA`nD`n`ny`nQ`n" | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
        $s7 = ("7`nA`nD`n3`ny`nQ`n" | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
        $ErrorActionPreference = 'Stop'
        $sent = Join-Path $dry 'Watch'
        
        $mSize = (Get-Item (Join-Path $mDir 'movie.mp4')).Length
        Check 'send list: "shrunk copy" next to them' ($s1 -match 'Shrink Test \(2020\).*\(shrunk copy\)' -and $s7 -match 'Long Video.*\(shrunk copy\)')
        $small = [regex]::Escape(('{0:N0} MB' -f ($mSize / 1MB)))
        Check 'send list: the smaller size'       ($s1 -match "(?m)^.*\s$small\s.*Shrink Test \(2020\)")
        Check 'send list: the season shows its shrunk copy' ($s1 -match 'Some Show - Season 1.*\(shrunk cop')
        Check 'send: plain copy, no converting'   ($s1 -match 'Using the copy pre-converted' -and $s7 -match 'Using the copy pre-converted')
        Check 'sent movie = the shrunk copy (Original quality)' ((Get-Md5 (Join-Path $sent 'Movies\_Singles\Shrink Test (2020)\movie.mp4')) -eq (Get-Md5 (Join-Path $mDir 'movie.mp4')))
        Check 'sent episode = the shrunk copy'    ((Get-Md5 (Join-Path $sent 'TV\Some Show\Season 01\S01E01.mp4')) -eq (Get-Md5 (Join-Path $eDir 'S01E01.mp4')))
        $sy = Join-Path $sent 'YouTube\Chan One\2026-11-29 - Long Video (AAAAAAAAAAA)'
        Check 'sent YouTube video = the shrunk copy (720p)' ((Get-Md5 (Join-Path $sy 'video.mp4')) -eq (Get-Md5 (Join-Path $yDir 'video.mp4')))
        Check 'sent YouTube: captions, thumb and json as usual' ((Test-Path (Join-Path $sy 'video.en.srt')) -and (Test-Path (Join-Path $sy 'thumb.jpg')) -and (Test-Path (Join-Path $sy 'video.json')))
        if (Test-Path (Join-Path $sy 'video.json')) {
            $j = Get-Content -Raw (Join-Path $sy 'video.json') | ConvertFrom-Json
            Check 'video.json: the shrunk size, chapters and captions' ($j.height -eq 480 -and @($j.chapters).Count -eq 3 -and $j.subtitles[0] -eq 'en')
        }

        Write-Host 'The original changes: the shrunk copy no longer counts'
        $orig = (Get-Item $movieFile).LastWriteTimeUtc
        (Get-Item $movieFile).LastWriteTimeUtc = $orig.AddMinutes(5)
        $pout2 = (powershell -NoProfile -ExecutionPolicy Bypass -File $pf 2>&1 | Out-String)
        Check 'changed original: not used'        ($pout2 -match 'Original=False')
        (Get-Item $movieFile).LastWriteTimeUtc = $orig
        $pout3 = (powershell -NoProfile -ExecutionPolicy Bypass -File $pf 2>&1 | Out-String)
        Check 'same again: used again'            ($pout3 -match 'Original=True')
        Check 'originals still untouched'         ((Get-Snapshot) -eq $before)
    } finally {
        foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
