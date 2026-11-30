#===========================================================================
#  End-to-end test for Watch-Phone-Sync option 7 (YouTube), without a phone.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-YouTubeSync.ps1
#  Needs ffmpeg. Makes small fake channel folders in %TEMP%, types the menu answers
#  into Watch-Phone-Sync with WATCH_DRY_RUN, and looks at the folder it makes.
#  Never touches D:\Youtube and never goes on the internet.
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
$ffmpeg = Find-Tool 'ffmpeg'
if (-not $ffmpeg) { Write-Host '  (ffmpeg not found: YouTube send test skipped)' -ForegroundColor Yellow; exit 0 }

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-yt-$PID"
$yt = Join-Path $base 'Youtube'; $dry = Join-Path $base 'dry'; $empty = Join-Path $base 'src'
$names = 'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_YT_DETAILS', 'WATCH_DRY_RUN', 'WATCH_SOURCES', 'WATCH_YT_LOOKUP', 'WATCH_YT_CACHE', 'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_STAGING', 'WATCH_BACKUP_DIR'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
    Write-Host 'Making a fake YouTube folder (about 30 seconds)...'
    [void](New-Item -ItemType Directory -Force -Path $empty)
    [void](New-Item -ItemType Directory -Force -Path $dry)
    $one = Join-Path $yt 'Chan One'; $two = Join-Path $yt 'Chan Two'
    $a = Join-Path $one 'Chan One - 2026-11-29 - First Video (AAAAAAAAAAA)'
    $b = Join-Path $one 'Chan One - 2026-11-28 - No Picture (BBBBBBBBBBB)'
    $c = Join-Path $two 'Chan Two - 2026-11-27 - Other (CCCCCCCCCCC)'
    [void](New-Item -ItemType Directory -Force -Path $one, $two)
    & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1280x720:rate=5' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 40 -c:v libx264 -preset ultrafast -crf 35 -pix_fmt yuv420p -c:a aac -b:a 96k "$a.mp4"
    if ($LASTEXITCODE -ne 0) { throw 'ffmpeg could not make the test video' }
    Copy-Item "$a.mp4" "$b.mp4"; Copy-Item "$a.mp4" "$c.mp4"
    & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1280x720:rate=1' -frames:v 1 "$a.jpg"
    Copy-Item "$a.jpg" "$c.jpg"
    [IO.File]::WriteAllText("$a.txt", "A test video.`n`n0:00 Intro`n0:10 Middle`n0:20 End`n")
    $srt = "1`n00:00:00,100 --> 00:00:03,700`nWell, hello there`n`n2`n00:00:01,800 --> 00:00:05,900`nThis is a test`n"
    [IO.File]::WriteAllText("$a.English.srt", $srt); [IO.File]::WriteAllText("$a.en_ASR.srt", $srt)
    Check 'fixture: the video has its index at the end' (-not (Test-IndexAtFront (Get-Mp4BoxOrder "$a.mp4")))
    function Get-Snapshot { @(Get-ChildItem -LiteralPath $yt -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$((Get-FileHash -Algorithm MD5 -LiteralPath $_.FullName).Hash)" }) -join "`n" }
    $before = Get-Snapshot

    $env:WATCH_YOUTUBE = $yt; $env:WATCH_DRY_RUN = $dry; $env:WATCH_SOURCES = $empty
    $env:WATCH_YT_SAVED = 'off'; $env:WATCH_YT_DETAILS = Join-Path $base 'details'   # never the real Downloads
    $env:WATCH_YT_LOOKUP = 'off'; $env:WATCH_YT_CACHE = Join-Path $base 'ytcache'
    $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
    $env:WATCH_STAGING = Join-Path $base 'staging'; $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'
    function Run([string]$typed) {
        $ErrorActionPreference = 'Continue'
        return ($typed | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
    }

    Write-Host 'Send: option 7, pick all, Original quality, yes'
    $out = Run "7`nA`nD`n`ny`nQ`n"
    $root = Join-Path $dry 'Watch\YouTube'
    $da = Join-Path $root 'Chan One\2026-11-29 - First Video (AAAAAAAAAAA)'
    $dc = Join-Path $root 'Chan Two\2026-11-27 - Other (CCCCCCCCCCC)'
    Check 'menu: the video with no picture is listed as missing' ($out -match 'No Picture' -and $out -match 'missing: thumbnail')
    Check 'menu: channels shown as headings' ($out -match '--- Chan One ---' -and $out -match '--- Chan Two ---')
    Check 'sent: video.mp4'            (Test-Path (Join-Path $da 'video.mp4'))
    Check 'sent: index moved to the front' ((Test-Path (Join-Path $da 'video.mp4')) -and (Test-IndexAtFront (Get-Mp4BoxOrder (Join-Path $da 'video.mp4'))))
    Check 'sent: thumb.jpg'            (Test-Path (Join-Path $da 'thumb.jpg'))
    Check 'sent: video.en.srt only (same words = one file)' ((Test-Path (Join-Path $da 'video.en.srt')) -and -not (Test-Path (Join-Path $da 'video.en.2.srt')))
    Check 'sent: captions overlap cut' ((Get-Content -Raw (Join-Path $da 'video.en.srt')) -match '00:00:00,100 --> 00:00:01,800')
    Check 'sent: video.json'           (Test-Path (Join-Path $da 'video.json'))
    Check 'sent: channel.json for both channels' ((Test-Path (Join-Path $root 'Chan One\channel.json')) -and (Test-Path (Join-Path $root 'Chan Two\channel.json')))
    Check 'sent: second channel video' (Test-Path (Join-Path $dc 'video.mp4'))
    Check 'not sent: the one missing its picture' (-not (Test-Path (Join-Path $root 'Chan One\2026-11-28 - No Picture (BBBBBBBBBBB)')))
    Check 'no leftover .part files'    (@(Get-ChildItem -LiteralPath $dry -Recurse -File -Filter '*.part' -ErrorAction SilentlyContinue).Count -eq 0)
    if (Test-Path (Join-Path $da 'video.json')) {
        $j = Get-Content -Raw (Join-Path $da 'video.json') | ConvertFrom-Json
        Check 'json: id, title, channel, date' ($j.id -ceq 'yt/AAAAAAAAAAA' -and $j.title -eq 'First Video' -and $j.channel -eq 'Chan One' -and $j.uploadDate -eq '2026-11-29')
        Check 'json: three chapters'           (@($j.chapters).Count -eq 3 -and $j.chapters[1].startSec -eq 10 -and $j.chapters[1].title -eq 'Middle')
        Check 'json: size, codec, length'      ($j.width -eq 1280 -and $j.height -eq 720 -and $j.videoCodec -eq 'h264' -and $j.durationSec -ge 39 -and $j.durationSec -le 41)
        Check 'json: file names and captions'  ($j.file -eq 'video.mp4' -and $j.thumb -eq 'thumb.jpg' -and @($j.subtitles).Count -eq 1 -and $j.subtitles[0] -eq 'en')
        Check 'json: description kept'         ($j.description -like 'A test video.*')
    } else { Check 'json: readable' $false }
    Check 'D:\Youtube copy was not changed at all' ((Get-Snapshot) -eq $before)

    Write-Host 'Send again: already there, answer No to replacing'
    $out2 = Run "7`nA`nD`n`nn`nQ`n"
    Check 'second run: asks before replacing' ($out2 -match 'already there and would be replaced' -or $out2 -match 'Nothing left to send')

    Write-Host 'Remove: option 2, pick the first, yes'
    $out3 = Run "2`n1`nD`ny`nQ`n"
    Check 'remove: listed with the channel' ($out3 -match 'YouTube: Chan One')
    Check 'remove: video folder gone'       (-not (Test-Path $da))
    Check 'remove: empty channel folder gone too' (-not (Test-Path (Join-Path $root 'Chan One')))
    Check 'remove: other channel untouched' (Test-Path (Join-Path $dc 'video.mp4'))
    Check 'D:\Youtube copy still unchanged' ((Get-Snapshot) -eq $before)
}
finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
