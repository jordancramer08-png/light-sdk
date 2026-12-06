#===========================================================================
#  Test for YouTube videos saved by hand (Downloads\YTDown.com_YouTube_Media_<ID>_*.mp4).
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-YouTubeSaved.ps1
#  Needs ffmpeg. Makes a fake Downloads folder and a fake D:\Youtube in %TEMP% with tiny
#  videos named like the real ones, then checks: the file-name rule, the details file, the
#  frame picture, the lookup coming first, the YouTube Check report, and a dry-run send
#  (WATCH_DRY_RUN) through Watch-Phone-Sync option 7. Never touches the real Downloads or
#  D:\Youtube and never goes on the internet.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot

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
if (-not $ffmpeg) { Write-Host '  (ffmpeg not found: saved-video test skipped)' -ForegroundColor Yellow; exit 0 }

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-ytsaved-$PID"
$yt = Join-Path $base 'Youtube'; $dl = Join-Path $base 'Downloads'; $det = Join-Path $base 'details'
$cache = Join-Path $base 'ytcache'; $dry = Join-Path $base 'dry'; $empty = Join-Path $base 'src'; $fake = Join-Path $base 'fake-lookup'
$names = 'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_YT_DETAILS', 'WATCH_YT_CACHE', 'WATCH_YT_FAKE', 'WATCH_DRY_RUN', 'WATCH_SOURCES',
    'WATCH_YT_LOOKUP', 'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_STAGING', 'WATCH_BACKUP_DIR'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
    Write-Host 'Making a fake Downloads folder and a fake D:\Youtube (about 20 seconds)...'
    $chan = Join-Path $yt 'Fake Theater'
    [void](New-Item -ItemType Directory -Force -Path $empty, $dry, $dl, $det, $chan, $fake)
    $saved = Join-Path $dl 'YTDown.com_YouTube_Media_DDDDDDDDDDD_FAKE-FOREVER-A-Complete-Retrospective-5_001_1080p.mp4'
    $noInfo = Join-Path $dl 'YTDown.com_YouTube_Media_EEEEEEEEEEE_No-Details_001_720p.mp4'
    $jd = Join-Path $chan 'Fake Theater - 2026-11-20 - Part Four (FFFFFFFFFFF)'
    & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1280x720:rate=5' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 40 -c:v libx264 -preset ultrafast -crf 35 -pix_fmt yuv420p -c:a aac -b:a 96k $saved
    if ($LASTEXITCODE -ne 0) { throw 'ffmpeg could not make the test video' }
    Copy-Item $saved $noInfo; Copy-Item $saved "$jd.mp4"
    Copy-Item $saved (Join-Path $dl 'holiday.mp4')
    Copy-Item $saved (Join-Path $dl 'YTDown.com_YouTube_Media_short_x.mp4')
    [IO.File]::WriteAllText((Join-Path $dl 'YTDown.com_YouTube_Media_GGGGGGGGGGG_notes.txt'), 'not a video')
    & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1280x720:rate=1' -frames:v 1 "$jd.jpg"
    $detailsJson = @'
{ "schema": 1, "id": "DDDDDDDDDDD", "title": "FAKE FOREVER | A Complete Retrospective - 5", "channel": "Fake Theater",
  "uploadDate": "2026-11-28", "description": "All ends are beginnings.",
  "chapters": [ { "startSec": 0, "title": "Intro" }, { "startSec": 10, "title": "Middle" }, { "startSec": 20, "title": "End" } ],
  "notConfirmed": [ "upload date" ], "sources": { "title": "test" } }
'@
    [IO.File]::WriteAllText((Join-Path $det 'DDDDDDDDDDD.json'), $detailsJson)
    [IO.File]::WriteAllText((Join-Path $fake 'DDDDDDDDDDD.json'), '{"id":"DDDDDDDDDDD","title":"Looked Up Title","channel":"Fake Theater","upload_date":"20261128","description":"From the lookup","duration":40}')
    function Get-Snapshot([string]$dir) { @(Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$((Get-FileHash -Algorithm MD5 -LiteralPath $_.FullName).Hash)" }) -join "`n" }
    $beforeDl = Get-Snapshot $dl; $beforeYt = Get-Snapshot $yt

    $env:WATCH_YOUTUBE = $yt; $env:WATCH_YT_SAVED = $dl; $env:WATCH_YT_DETAILS = $det; $env:WATCH_YT_CACHE = $cache
    $env:WATCH_YT_FAKE = ''; $env:WATCH_DRY_RUN = $dry; $env:WATCH_SOURCES = $empty; $env:WATCH_YT_LOOKUP = 'off'
    $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
    $env:WATCH_STAGING = Join-Path $base 'staging'; $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'
    . (Join-Path $Scripts 'WatchCommon.ps1')

    Write-Host 'File names'
    Check 'the real file name gives its video ID' ((Get-SavedYouTubeId 'YTDown.com_YouTube_Media_cR1lEhVnTL8_DESTINY-FOREVER-A-Complete-Retrospective-5_001_1080p.mp4') -ceq 'cR1lEhVnTL8')
    Check 'an ID with _ and - in it'             ((Get-SavedYouTubeId 'YTDown.com_YouTube_Media_a_b-c_d-e_f_Some-Title_001_720p.mp4') -ceq 'a_b-c_d-e_f')
    Check 'other names are not saved videos'     ($null -eq (Get-SavedYouTubeId 'holiday.mp4') -and $null -eq (Get-SavedYouTubeId 'YTDown.com_YouTube_Media_short_x.mp4') -and $null -eq (Get-SavedYouTubeId 'YTDown.com_YouTube_Media_GGGGGGGGGGG_notes.txt'))
    $all = @(Get-AllYouTubeVideoFiles | ForEach-Object { $_.Name })
    Check 'found: the JDownloader video and the two saved ones, nothing else' ($all.Count -eq 3 -and ($all -contains (Split-Path -Leaf $saved)) -and ($all -contains (Split-Path -Leaf $noInfo)) -and ($all -contains "$(Split-Path -Leaf $jd).mp4"))
    $refused = $false; try { Assert-SafeTarget (Join-Path $dl 'x.txt') } catch { $refused = $true }
    Check 'writing into a saved place is refused' $refused

    Write-Host 'One saved video'
    $i = Get-YouTubeInfo $saved $false
    Check 'saved, with its ID'                    ($i.Saved -and $i.Id -ceq 'DDDDDDDDDDD')
    Check 'channel, title, date from the details file' ($i.Channel -eq 'Fake Theater' -and $i.Title -eq 'FAKE FOREVER | A Complete Retrospective - 5' -and $i.Date -eq '2026-11-28' -and $i.DetailsFrom -eq 'details file')
    Check 'three chapters from the details file' (@($i.Chapters).Count -eq 3 -and $i.ChapterSource -eq 'details file' -and $i.Chapters[1].StartSec -eq 10)
    Check 'not confirmed: upload date'            (@($i.NotConfirmed) -contains 'upload date')
    Check 'picture: a frame of the video, made in the cache' ($i.ThumbnailSource -eq 'frame' -and $i.Thumbnail -like "$cache*" -and (Get-Item -LiteralPath $i.Thumbnail).Length -gt 1000)
    Check 'nothing missing'                       (@($i.Missing).Count -eq 0)
    $n = Get-YouTubeInfo $noInfo $false
    Check 'no details: title, channel, date missing' ((@($n.Missing) -join ',') -eq 'title,channel,upload date')
    Check 'no details: the folder is not the channel' (-not $n.Channel)

    Write-Host 'The lookup comes first'
    $keepCache = $YouTubeCache; $YouTubeCache = Join-Path $base 'cache2'; $env:WATCH_YT_FAKE = $fake; $env:WATCH_YT_LOOKUP = ''
    $l = Get-YouTubeInfo $saved $true
    Check 'looked up: its answer beats the details file' ($l.Title -eq 'Looked Up Title' -and $l.DetailsFrom -eq 'lookup' -and @($l.NotConfirmed).Count -eq 0)
    $YouTubeCache = $keepCache; $env:WATCH_YT_FAKE = ''; $env:WATCH_YT_LOOKUP = 'off'

    Write-Host 'A failed lookup says why (YouTube''s real answers from 2026-12-06)'
    $bot = "ERROR: [youtube] fQ9Dv6xuCmY: Sign in to confirm you're not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication."
    $restricted = 'ERROR: [youtube] quE_DnR5oZU: Video unavailable. This video is restricted. Please check the Google Workspace administrator and/or the network administrator restrictions.'
    $r = Get-YtDlpReason $bot 1 $false
    Check 'bot check: plain reason'                ($r -like 'YouTube asked for a sign-in to prove this PC is not a robot*')
    Check 'bot check: YouTube''s own words, without "ERROR: [youtube] <id>:"' ($r -like '*YouTube said: "Sign in to confirm you''re not a bot.*' -and $r -notmatch 'ERROR:|fQ9Dv6xuCmY')
    $curly = 'ERROR: [youtube] fQ9Dv6xuCmY: Sign in to confirm you' + [char]0x2019 + 're not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication. See  https://github.com/yt-dlp/yt-dlp/wiki/FAQ  for how to manually pass cookies.'
    Check 'bot check: no cookie advice or links, plain apostrophe' ((Get-YtDlpReason $curly 1 $false) -like '*YouTube said: "Sign in to confirm you''re not a bot. This helps protect our community."')
    $r = Get-YtDlpReason $restricted 1 $false
    Check 'restricted: plain reason (not just "unavailable")' ($r -like 'YouTube says this video is restricted on this network*' -and $r -like '*network administrator restrictions.*')
    Check 'private video'                          ((Get-YtDlpReason 'ERROR: [youtube] abcdefghijk: Private video. Sign in if you''ve been granted access' 1 $false) -like 'The video is private*')
    Check 'removed video'                          ((Get-YtDlpReason 'ERROR: [youtube] abcdefghijk: Video unavailable. This video has been removed by the uploader' 1 $false) -like 'YouTube says the video is unavailable*')
    Check 'no internet'                            ((Get-YtDlpReason 'ERROR: [youtube] abcdefghijk: Unable to download API page: <urlopen error [Errno 11001] getaddrinfo failed>' 1 $false) -like 'yt-dlp could not reach YouTube*')
    Check 'no answer in time'                      ((Get-YtDlpReason '' 0 $true) -like 'yt-dlp gave no answer within 90 seconds*')
    Check 'unknown error: exit code and its words' ((Get-YtDlpReason 'something odd' 2 $false) -eq 'yt-dlp failed (exit code 2). YouTube said: "something odd"')

    # The real path: a stand-in yt-dlp that prints YouTube's bot-check error and exits 1
    $fakeExe = Join-Path $base 'yt-dlp-fake.cmd'
    [IO.File]::WriteAllText($fakeExe, "@echo $bot 1>&2`r`n@exit /b 1`r`n")
    $res = Invoke-YtDlp $fakeExe 'EEEEEEEEEEE'
    Check 'yt-dlp error is kept, not hidden'       ($null -eq $res.Json -and $res.Error -like 'YouTube asked for a sign-in*' -and $res.Error -like '*not a bot*')
    $res = Invoke-YtDlp (Join-Path $base 'no-such-yt-dlp.exe') 'EEEEEEEEEEE'
    Check 'yt-dlp that cannot start: says so'      ($null -eq $res.Json -and $res.Error -like 'yt-dlp could not be started*')

    $keepCache = $YouTubeCache; $YouTubeCache = Join-Path $base 'cache3'; $env:WATCH_YT_FAKE = $fake; $env:WATCH_YT_LOOKUP = ''
    [IO.File]::WriteAllText((Join-Path $fake 'EEEEEEEEEEE.error.txt'), $bot)
    $e = Get-YouTubeInfo $noInfo $true 6>$null
    Check 'failed lookup: still missing, nothing saved' ((@($e.Missing) -join ',') -eq 'title,channel,upload date' -and -not (Test-Path (Join-Path $YouTubeCache 'EEEEEEEEEEE.json')))
    Check 'failed lookup: the reason is kept'      ((Get-YouTubeLookupError 'EEEEEEEEEEE') -like 'YouTube asked for a sign-in*')
    Check 'a good lookup has no reason'            ($null -eq (Get-YouTubeLookupError 'DDDDDDDDDDD'))
    $YouTubeCache = $keepCache; $env:WATCH_YT_FAKE = ''; $env:WATCH_YT_LOOKUP = 'off'

    function Run([string]$script, [string]$typed) {
        $ErrorActionPreference = 'Continue'
        return ($typed | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts $script) 2>&1 | Out-String)
    }
    Write-Host 'YouTube Check report'
    $rep = Run 'Watch-YouTube-Check.ps1' "n`n"
    Check 'report: a section for saved videos'    ($rep -match 'Videos saved by hand')
    Check 'report: channel, date and chapters'    ($rep -match 'Channel:\s+Fake Theater' -and $rep -match 'Upload date:\s+2026-11-28' -and $rep -match 'Chapters:\s+3 \(details file\)')
    Check 'report: says what is not confirmed'    ($rep -match 'Not confirmed: upload date')
    Check 'report: the picture is a frame'        ($rep -match 'Picture:\s+a frame taken from the video')
    Check 'report: grouped with the JDownloader video' ($rep -match 'Fake Theater: 2 video')
    Check 'report: the one with no details is listed as missing' ($rep -match 'EEEEEEEEEEE.*missing: title, channel, upload date')

    Write-Host 'YouTube Check report, lookup answered Y but YouTube refuses'
    $env:WATCH_YT_FAKE = $fake; $env:WATCH_YT_LOOKUP = ''
    $rep = Run 'Watch-YouTube-Check.ps1' "y`n"
    $env:WATCH_YT_FAKE = ''; $env:WATCH_YT_LOOKUP = 'off'
    Check 'report: the lookup ran'                ($rep -match 'Looking up')
    Check 'report: says the lookup failed, in plain English' ($rep -match 'Lookup failed for EEEEEEEEEEE: YouTube asked for a sign-in')
    Check 'report: the reason is next to the missing video' ($rep -match "EEEEEEEEEEE[^\n]*missing: title, channel, upload date\s*\r?\n\s*Lookup failed: YouTube asked for a sign-in[^\n]*not a bot")

    Write-Host 'Send (dry run): option 7, pick all, Original quality, yes'
    $out = Run 'Watch-Phone-Sync.ps1' "7`nA`nD`n`ny`nQ`n"
    $root = Join-Path $dry 'Watch\YouTube\Fake Theater'
    Check 'menu: both videos under one Fake Theater heading' ($out -match '--- Fake Theater ---\s*\r?\n\s*1 \[.\][^\n]*FAKE FOREVER[^\n]*\r?\n\s*2 \[.\][^\n]*Part Four')
    Check 'menu: the 50 GB cap is shown'          ($out -match 'of the 50(\.0)? GB cap')
    Check 'menu: the one with no details is left out' ($out -match 'missing: title, channel, upload date')
    $dd = @(Get-ChildItem -LiteralPath $root -Directory -Filter '*(DDDDDDDDDDD)' -ErrorAction SilentlyContinue) | Select-Object -First 1
    Check 'sent: into the channel folder, named by date and title' ($dd -and $dd.Name -eq '2026-11-28 - FAKE FOREVER A Complete Retrospective - 5 (DDDDDDDDDDD)')
    if ($dd) {
        $v = Join-Path $dd.FullName 'video.mp4'
        Check 'sent: video.mp4, made Watch-safe (index at the front)' ((Test-Path $v) -and (Test-IndexAtFront (Get-Mp4BoxOrder $v)))
        Check 'sent: thumb.jpg'                    (Test-Path (Join-Path $dd.FullName 'thumb.jpg'))
        $j = Get-Content -Raw (Join-Path $dd.FullName 'video.json') | ConvertFrom-Json
        Check 'json: id, channel, title, date'     ($j.id -ceq 'yt/DDDDDDDDDDD' -and $j.channel -eq 'Fake Theater' -and $j.title -eq 'FAKE FOREVER | A Complete Retrospective - 5' -and $j.uploadDate -eq '2026-11-28')
        Check 'json: three chapters, h264, about 40 s' (@($j.chapters).Count -eq 3 -and $j.videoCodec -eq 'h264' -and $j.durationSec -ge 39 -and $j.durationSec -le 41)
    }
    Check 'sent: the JDownloader video too, same channel' (Test-Path -LiteralPath (Join-Path $root '2026-11-20 - Part Four (FFFFFFFFFFF)\video.mp4'))
    Check 'sent: one channel.json'                (Test-Path (Join-Path $root 'channel.json'))
    Check 'not sent: the one with no details'     (@(Get-ChildItem -LiteralPath $dry -Recurse -Directory -Filter '*EEEEEEEEEEE*' -ErrorAction SilentlyContinue).Count -eq 0)
    Check 'no leftover .part files'               (@(Get-ChildItem -LiteralPath $dry -Recurse -File -Filter '*.part' -ErrorAction SilentlyContinue).Count -eq 0)
    Check 'the fake Downloads was not changed at all' ((Get-Snapshot $dl) -eq $beforeDl)
    Check 'the fake D:\Youtube was not changed at all' ((Get-Snapshot $yt) -eq $beforeYt)
}
finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
