#===========================================================================
#  Tests for the YouTube step (scripts\WatchYouTube.ps1).
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-YouTube.ps1
#  Needs only PowerShell: it makes small fake video / description / subtitle files in
#  %TEMP%, never touches D:\Youtube, and never goes on the internet (lookups come from
#  fake yt-dlp answers through WATCH_YT_FAKE).
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) "watch-yt-test-$PID"
[void](New-Item -ItemType Directory -Path $tmp -Force)
$env:WATCH_YT_CACHE = Join-Path $tmp 'cache'
$env:WATCH_YOUTUBE = Join-Path $tmp 'Youtube'
$env:WATCH_YT_LOOKUP = ''
$env:WATCH_YT_FAKE = ''
$env:WATCH_YT_SAVED = 'off'
$env:WATCH_YT_DETAILS = Join-Path $tmp 'details'
. (Join-Path $Scripts 'WatchYouTube.ps1')

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}
function Cue($a, $b, $t) { [pscustomobject]@{ Start = [long]$a; End = [long]$b; Text = $t } }
function WriteText([string]$path, [string]$text) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))
}

try {
    Write-Host 'File names'
    $n = Split-YouTubeFileName 'Ordinary Sausage - 2026-11-29 - Deep Fried Sausage (5ERBf4u6ryU).mp4'
    Check 'video: id, no suffix, mp4'    ($n.Id -ceq '5ERBf4u6ryU' -and $n.Suffix -eq '' -and $n.Ext -eq 'mp4')
    Check 'video: base without the id'   ($n.Base -eq 'Ordinary Sausage - 2026-11-29 - Deep Fried Sausage')
    $n = Split-YouTubeFileName 'A - 2026-01-02 - B (AAAAAAAAAAA).en_ASR.srt'
    Check 'subtitle: suffix en_ASR'      ($n.Suffix -eq 'en_ASR' -and $n.Ext -eq 'srt')
    $n = Split-YouTubeFileName 'A - 2026-01-02 - B (AAAAAAAAAAA).info.json'
    Check 'info.json: suffix info'       ($n.Suffix -eq 'info' -and $n.Ext -eq 'json')
    $n = Split-YouTubeFileName 'Title (abcdefghijk) and (XYZxyz12345).mp4'
    Check 'a (11 letters) in the title is not the id' ($n.Id -ceq 'XYZxyz12345' -and $n.Base -eq 'Title (abcdefghijk) and')
    Check 'no id = $null'                ($null -eq (Split-YouTubeFileName 'holiday video.mp4'))
    Check 'short id = $null'             ($null -eq (Split-YouTubeFileName 'x (abc).mp4'))
    $p = Split-YouTubeBase 'Ordinary Sausage - 2026-11-29 - Deep Fried Sausage'
    Check 'base: channel, date, title'   ($p.Channel -eq 'Ordinary Sausage' -and $p.Date -eq '2026-11-29' -and $p.Title -eq 'Deep Fried Sausage')
    $p = Split-YouTubeBase 'A - B - 2026-05-06 - C - D'
    Check 'dashes in channel and title'  ($p.Channel -eq 'A - B' -and $p.Title -eq 'C - D')
    $p = Split-YouTubeBase 'Just a name'
    Check 'no date = all blank'          ($p.Channel -eq '' -and $p.Date -eq '' -and $p.Title -eq '')
    $p = Split-YouTubeBase 'Chan - 2026-13-45 - Title'
    Check 'impossible date = all blank'  ($p.Date -eq '')
    Check 'real date ok'                 (Test-YouTubeDate '2024-02-29')
    Check 'Feb 30 is not a date'         (-not (Test-YouTubeDate '2024-02-30'))
    Check 'folder name drops : / ? etc.' ((Get-YtFolderName 'What: A/B?') -eq 'What A B')
    Check 'folder name is shortened'     ((Get-YtFolderName ('x' * 200) 80).Length -eq 80)

    Write-Host 'Subtitle names and languages'
    $k = Get-YtSubtitleKind 'English';   Check 'English = en'         ($k.Lang -eq 'en' -and -not $k.Auto)
    $k = Get-YtSubtitleKind 'en_ASR';    Check 'en_ASR = en, auto'    ($k.Lang -eq 'en' -and $k.Auto)
    $k = Get-YtSubtitleKind 'en-orig';   Check 'en-orig = en, auto'   ($k.Lang -eq 'en' -and $k.Auto)
    $k = Get-YtSubtitleKind 'pt-BR';     Check 'pt-BR keeps region'   ($k.Lang -eq 'pt-br' -and -not $k.Auto)
    $k = Get-YtSubtitleKind 'Spanish';   Check 'Spanish = es'         ($k.Lang -eq 'es')
    $k = Get-YtSubtitleKind '';          Check 'no language = und'    ($k.Lang -eq 'und')

    Write-Host 'Chapters from a description'
    $desc = "Welcome to the video!`r`n`r`n0:00 Intro`r`n1:30 - The parts`r`n(12:05) Putting it together`r`n1:02:03 Wrap up`r`nBuy my stuff at 5:00 PM"
    $c = @(Get-DescriptionChapters $desc)
    Check 'four chapters found'          ($c.Count -eq 4)
    Check 'seconds: 0, 90, 725, 3723'    ($c[0].StartSec -eq 0 -and $c[1].StartSec -eq 90 -and $c[2].StartSec -eq 725 -and $c[3].StartSec -eq 3723)
    Check 'titles are clean'             ($c[0].Title -eq 'Intro' -and $c[1].Title -eq 'The parts' -and $c[2].Title -eq 'Putting it together')
    Check 'bullets and dashes are fine'  (@(Get-DescriptionChapters "- 0:00 A`n- 0:30 B`n* 1:00 C").Count -eq 3)
    Check 'two chapters is not a list'   (@(Get-DescriptionChapters "0:00 A`n1:00 B").Count -eq 0)
    Check 'must start at 0:00'           (@(Get-DescriptionChapters "0:05 A`n1:00 B`n2:00 C").Count -eq 0)
    Check 'chapters under 10 s = none'   (@(Get-DescriptionChapters "0:00 A`n0:05 B`n1:00 C").Count -eq 0)
    Check 'out of order = none'          (@(Get-DescriptionChapters "0:00 A`n2:00 B`n1:00 C").Count -eq 0)
    Check 'past the end = none'          (@(Get-DescriptionChapters "0:00 A`n1:00 B`n9:00 C" 300).Count -eq 0)
    Check 'empty description = none'     (@(Get-DescriptionChapters '').Count -eq 0)

    Write-Host 'Subtitle times and reading'
    Check '00:01:02,500 = 62500'         ((ConvertTo-Millis '00:01:02,500') -eq 62500)
    Check '01:02.500 (vtt) = 62500'      ((ConvertTo-Millis '01:02.500') -eq 62500)
    Check '1:02:03.456 = 3723456'        ((ConvertTo-Millis '1:02:03.456') -eq 3723456)
    Check 'not a time = -1'              ((ConvertTo-Millis 'hello') -eq -1)
    Check 'writes 01:02:03,456'          ((Format-SrtTime 3723456) -eq '01:02:03,456')
    $srt = ([string][char]0xFEFF) + "1`r`n00:00:00,100 --> 00:00:03,700`r`nWell, somebody <i>said</i> that`r`n`r`n2`r`n00:00:01,800 --> 00:00:05,900`r`nI've never DEEP FRIED`r`n"
    $cues = @(ConvertFrom-Subtitles $srt)
    Check 'srt: two cues'                ($cues.Count -eq 2)
    Check 'srt: tags removed'            ($cues[0].Text -eq 'Well, somebody said that')
    Check 'srt: times in ms'             ($cues[0].Start -eq 100 -and $cues[1].End -eq 5900)
    $vtt = "WEBVTT`nKind: captions`n`n00:00:01.000 --> 00:00:02.000 align:start position:0%`n<c>Hello</c> &amp; bye`n`nNOTE nothing here`n"
    $cues = @(ConvertFrom-Subtitles $vtt)
    Check 'vtt: one cue, entity decoded' ($cues.Count -eq 1 -and $cues[0].Text -eq 'Hello & bye' -and $cues[0].Start -eq 1000)

    Write-Host 'Tidying captions'
    $o = @(Optimize-Cues @((Cue 100 3700 'one'), (Cue 1800 5900 'two')))
    Check 'overlap: first cut where next begins' ($o[0].End -eq 1800 -and $o[1].Start -eq 1800)
    $o = @(Optimize-Cues @((Cue 0 2000 'line one'), (Cue 1500 4000 "line one`nline two")))
    Check 'rolling: repeated line removed'       ($o.Count -eq 2 -and $o[1].Text -eq 'line two')
    $o = @(Optimize-Cues @((Cue 5000 6000 'same'), (Cue 5500 7000 'same')))
    Check 'same words twice = one longer cue'    ($o.Count -eq 1 -and $o[0].Start -eq 5000 -and $o[0].End -eq 7000)
    $o = @(Optimize-Cues @((Cue 9000 10000 'late'), (Cue 1000 2000 'early')))
    Check 'sorted by start'                      ($o[0].Text -eq 'early')
    $o = @(Optimize-Cues @((Cue 0 100 'a'), (Cue 50 60 'b')))
    Check 'tiny overlap kept as it was'          ($o[0].End -eq 100 -and $o[1].End -gt $o[1].Start)
    $txt = ConvertTo-SrtText @((Cue 100 1800 'one'), (Cue 1800 5900 'two'))
    Check 'srt text is numbered and timed'       ($txt -eq "1`n00:00:00,100 --> 00:00:01,800`none`n`n2`n00:00:01,800 --> 00:00:05,900`ntwo`n`n")

    Write-Host 'Choosing subtitle files'
    $a1 = "1`n00:00:00,000 --> 00:00:02,000`nHello there`n`n2`n00:00:02,500 --> 00:00:04,000`nSecond line`n"
    $a2 = "1`n00:00:00,000 --> 00:00:02,000`nHello there friend`n`n2`n00:00:02,500 --> 00:00:04,000`nSecond line`n"
    $es = "1`n00:00:00,000 --> 00:00:02,000`nHola`n"
    $sel = Select-YouTubeSubtitles @(
        [pscustomobject]@{ Name = 'x.English.srt'; Lang = 'en'; Auto = $false; Text = $a1 },
        [pscustomobject]@{ Name = 'x.en_ASR.srt'; Lang = 'en'; Auto = $true; Text = $a1 })
    Check 'same words in two files = one kept'   (@($sel.Kept).Count -eq 1 -and @($sel.Notes).Count -eq 1)
    $sel = Select-YouTubeSubtitles @(
        [pscustomobject]@{ Name = 'x.en_ASR.srt'; Lang = 'en'; Auto = $true; Text = $a2 },
        [pscustomobject]@{ Name = 'x.English.srt'; Lang = 'en'; Auto = $false; Text = $a1 })
    Check 'hand-made beats auto-made'            (@($sel.Kept).Count -eq 1 -and -not $sel.Kept[0].Auto)
    $sel = Select-YouTubeSubtitles @(
        [pscustomobject]@{ Name = 'x.en.srt'; Lang = 'en'; Auto = $true; Text = $a1 },
        [pscustomobject]@{ Name = 'x.en-orig.srt'; Lang = 'en'; Auto = $true; Text = $a2 },
        [pscustomobject]@{ Name = 'x.es.srt'; Lang = 'es'; Auto = $false; Text = $es })
    $files = @(Get-YouTubeSubtitleFiles $sel 'video')
    Check 'names: en, en.2, es'                  ($files.Count -eq 3 -and $files[0].Name -eq 'video.en.srt' -and $files[1].Name -eq 'video.en.2.srt' -and $files[2].Name -eq 'video.es.srt')
    Check 'file text starts with cue 1'          ($files[2].Text.StartsWith("1`n00:00:00,000 --> 00:00:02,000`nHola"))
    $sel = Select-YouTubeSubtitles @([pscustomobject]@{ Name = 'x.en.srt'; Lang = 'en'; Auto = $false; Text = 'garbage' })
    Check 'unreadable file left out with a note' (@($sel.Kept).Count -eq 0 -and @($sel.Notes).Count -eq 1)

    Write-Host 'yt-dlp answers'
    $ytJson = @'
{"id":"BBBBBBBBBBB","title":"Second Video: Part 2","channel":"Chan One","uploader":"Someone","upload_date":"20261130",
 "description":"Second description\n0:00 Start\n0:30 Middle\n1:00 End","thumbnail":"https://i.ytimg.com/vi_webp/BBBBBBBBBBB/maxresdefault.webp",
 "duration":125.4,"chapters":[{"start_time":0.0,"end_time":40.0,"title":"Cold open"},{"start_time":40.0,"end_time":125.4,"title":"The rest"}],
 "formats":[{"format_id":"1","ID":"x","id":"y"}]}
'@
    $rec = ConvertFrom-YtDlpJson $ytJson
    Check 'id, title, channel'           ($rec.Id -ceq 'BBBBBBBBBBB' -and $rec.Title -eq 'Second Video: Part 2' -and $rec.Channel -eq 'Chan One')
    Check 'date turned into yyyy-mm-dd'  ($rec.Date -eq '2026-11-30')
    Check 'duration rounded'             ($rec.DurationSec -eq 125)
    Check 'chapters read'                (@($rec.Chapters).Count -eq 2 -and $rec.Chapters[1].StartSec -eq 40 -and $rec.Chapters[1].Title -eq 'The rest')
    Check 'channel falls back to uploader' ((ConvertFrom-YtDlpJson '{"id":"BBBBBBBBBBB","uploader":"Up"}').Channel -eq 'Up')
    Check 'not a video answer = $null'   ($null -eq (ConvertFrom-YtDlpJson '{"id":"short"}'))
    Check 'broken json = $null'          ($null -eq (ConvertFrom-YtDlpJson '{oops'))

    Write-Host 'One video, files on disk'
    $root = $env:WATCH_YOUTUBE
    $one = Join-Path $root 'Chan One'
    $base = 'Chan One - 2026-11-29 - First Video (AAAAAAAAAAA)'
    WriteText (Join-Path $one "$base.mp4") 'fake video'
    WriteText (Join-Path $one "$base.txt") "A description.`n`n0:00 Intro`n1:00 Middle`n2:00 End"
    WriteText (Join-Path $one "$base.jpg") 'fake picture'
    WriteText (Join-Path $one "$base.English.srt") $a1
    WriteText (Join-Path $one "$base.en_ASR.srt") $a1
    WriteText (Join-Path $one "$base.es.srt") $es
    $info = Get-YouTubeInfo (Join-Path $one "$base.mp4") $false
    Check 'id'                           ($info.Id -ceq 'AAAAAAAAAAA')
    Check 'channel, title, date'         ($info.Channel -eq 'Chan One' -and $info.Title -eq 'First Video' -and $info.Date -eq '2026-11-29')
    Check 'description read'             ($info.Description.StartsWith('A description.'))
    Check 'thumbnail found beside it'    ($info.Thumbnail -and $info.ThumbnailSource -eq 'file')
    Check 'chapters from the description' (@($info.Chapters).Count -eq 3 -and $info.ChapterSource -eq 'description')
    Check 'subtitles: en and es only'    (@($info.Subs).Count -eq 2 -and $info.Subs[0].Name -eq 'video.en.srt' -and $info.Subs[1].Name -eq 'video.es.srt')
    Check 'nothing missing'              (@($info.Missing).Count -eq 0)
    Check 'phone folder'                 ((Get-YouTubePhoneDir $info) -eq 'YouTube/Chan One/2026-11-29 - First Video (AAAAAAAAAAA)')

    Write-Host 'Missing details, answered by a (fake) lookup'
    $fake = Join-Path $tmp 'fake'
    WriteText (Join-Path $fake 'BBBBBBBBBBB.json') $ytJson
    [IO.File]::WriteAllBytes((Join-Path $fake 'BBBBBBBBBBB.jpg'), (New-Object byte[] 5000))
    $b2 = 'Chan One - 2026-11-30 - Second Video (BBBBBBBBBBB)'
    WriteText (Join-Path $one "$b2.mp4") 'fake video'
    $info = Get-YouTubeInfo (Join-Path $one "$b2.mp4") $false
    Check 'offline: thumbnail is missing' (@($info.Missing) -contains 'thumbnail' -and @($info.Missing).Count -eq 1)
    Check 'offline: no lookup was made'  (-not (Test-Path -LiteralPath (Get-YtCachePath 'BBBBBBBBBBB')))
    $env:WATCH_YT_FAKE = $fake
    $info = Get-YouTubeInfo (Join-Path $one "$b2.mp4") $true
    Check 'online: nothing missing'      (@($info.Missing).Count -eq 0)
    Check 'online: description filled'   ($info.Description.StartsWith('Second description'))
    Check 'online: thumbnail from lookup' ($info.ThumbnailSource -eq 'lookup' -and (Test-Path -LiteralPath $info.Thumbnail))
    Check 'YouTube chapters beat the description' ($info.ChapterSource -eq 'youtube' -and @($info.Chapters).Count -eq 2 -and $info.Chapters[0].Title -eq 'Cold open')
    Check 'answer was saved in the cache' (Test-Path -LiteralPath (Get-YtCachePath 'BBBBBBBBBBB'))
    $env:WATCH_YT_FAKE = ''; $env:WATCH_YT_LOOKUP = 'off'
    $info = Get-YouTubeInfo (Join-Path $one "$b2.mp4") $true
    Check 'cache works with lookups off'  (@($info.Missing).Count -eq 0 -and $info.ChapterSource -eq 'youtube')
    $env:WATCH_YT_LOOKUP = ''

    Write-Host 'A name with no date, in a channel folder'
    $two = Join-Path $root 'Chan Two'
    WriteText (Join-Path $two 'Odd name (CCCCCCCCCCC).mp4') 'fake video'
    $info = Get-YouTubeInfo (Join-Path $two 'Odd name (CCCCCCCCCCC).mp4') $false
    Check 'folder name used as the channel' ($info.Channel -eq 'Chan Two')
    Check 'title and date reported missing' (@($info.Missing) -contains 'title' -and @($info.Missing) -contains 'upload date' -and @($info.Missing) -contains 'thumbnail')
    WriteText (Join-Path $two 'no id here.mp4') 'fake video'
    $info = Get-YouTubeInfo (Join-Path $two 'no id here.mp4') $true
    Check 'no id: reported, not looked up'  ($null -eq $info.Id -and @($info.Missing).Count -eq 1)
    $env:WATCH_YT_FAKE = $fake
    $info = Get-YouTubeInfo (Join-Path $two 'Odd name (CCCCCCCCCCC).mp4') $true
    Check 'no answer for it = still missing' (@($info.Missing) -contains 'title')
    $env:WATCH_YT_FAKE = ''

    Write-Host 'Chapters and the real length of the video'
    $inf = [pscustomobject]@{ Chapters = @([pscustomobject]@{ StartSec = 0; Title = 'A' }, [pscustomobject]@{ StartSec = 60; Title = 'B' }, [pscustomobject]@{ StartSec = 120; Title = 'C' }); ChapterSource = 'description' }
    Check 'length unknown: unchanged'          ((Update-ChaptersForDuration $inf 0) -eq $inf)
    Check 'all inside the video: unchanged'    (@((Update-ChaptersForDuration $inf 300).Chapters).Count -eq 3)
    $cut = Update-ChaptersForDuration $inf 100
    Check 'description list past the end: dropped' (@($cut.Chapters).Count -eq 0 -and $cut.ChapterSource -eq 'none')
    $inf.ChapterSource = 'youtube'
    $cut = Update-ChaptersForDuration $inf 100
    Check 'YouTube list past the end: late ones dropped' (@($cut.Chapters).Count -eq 2 -and $cut.ChapterSource -eq 'youtube')
    Check 'original not changed by that'       (@($inf.Chapters).Count -eq 3)

    Write-Host 'Finding the videos'
    $vids = @(Get-YouTubeVideoFiles $root)
    Check 'four video files found'       ($vids.Count -eq 4)
    Check 'missing folder = none'        (@(Get-YouTubeVideoFiles (Join-Path $tmp 'nope')).Count -eq 0)

    Write-Host 'JSON for the phone'
    $info = Get-YouTubeInfo (Join-Path $one "$base.mp4") $false
    $r = [pscustomobject]@{ Duration = 125.4; Width = 1920; Height = 1080; VideoCodec = 'h264'; AudioCodec = 'aac' }
    $j = New-YouTubeVideoJson $info $r 'video.mp4' 'thumb.jpg' 30356687 $info.Subs | ConvertFrom-Json
    Check 'json: schema, id, video id'   ($j.schema -eq 1 -and $j.id -ceq 'yt/AAAAAAAAAAA' -and $j.videoId -ceq 'AAAAAAAAAAA')
    Check 'json: title, channel, date'   ($j.title -eq 'First Video' -and $j.channel -eq 'Chan One' -and $j.uploadDate -eq '2026-11-29')
    Check 'json: chapters'               (@($j.chapters).Count -eq 3 -and $j.chapters[1].startSec -eq 60 -and $j.chapters[1].title -eq 'Middle')
    Check 'json: size and codecs'        ($j.durationSec -eq 125 -and $j.width -eq 1920 -and $j.videoCodec -eq 'h264' -and $j.bytes -eq 30356687)
    Check 'json: file, thumb, subtitles' ($j.file -eq 'video.mp4' -and $j.thumb -eq 'thumb.jpg' -and @($j.subtitles).Count -eq 2)
    $j2 = New-YouTubeVideoJson $info $r 'video.mp4' '' 1 @() | ConvertFrom-Json
    Check 'json: no thumb = null, no subs = empty' ($null -eq $j2.thumb -and @($j2.subtitles).Count -eq 0)
    $cj = New-YouTubeChannelJson 'Chan One' | ConvertFrom-Json
    Check 'channel json'                 ($cj.schema -eq 1 -and $cj.title -eq 'Chan One' -and $cj.id -eq 'yt-channel/Chan One')
}
finally {
    $env:WATCH_YT_FAKE = ''; $env:WATCH_YT_CACHE = ''; $env:WATCH_YOUTUBE = ''; $env:WATCH_YT_LOOKUP = ''; $env:WATCH_YT_SAVED = ''; $env:WATCH_YT_DETAILS = ''
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
