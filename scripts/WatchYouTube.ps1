#===========================================================================
#  YouTube rules for Watch (PC side). Dot-sourced by WatchCommon.ps1.
#  Reads the files JDownloader leaves in D:\Youtube (or WATCH_YOUTUBE=<folder>):
#    <Channel>\<Channel> - <YYYY-MM-DD> - <Title> (<VideoID>).mp4
#    ... same name + .txt (description), .jpg (thumbnail), .English.srt / .en_ASR.srt
#  and works out, for each video: channel, title, upload date, description,
#  chapters, thumbnail and cleaned subtitles. Anything still missing is looked up
#  on YouTube by video ID with yt-dlp (details only, nothing is downloaded; asks
#  before installing it) and the answer is kept in private\youtube-cache\<id>.json.
#
#  Videos saved by hand (with a website, when JDownloader could not get them) are read
#  from the places in $YouTubeSavedPlaces below, e.g. Downloads\YTDown.com_YouTube_Media_<ID>_*.mp4.
#  They have no files next to them: their details come from the lookup, else from a
#  details file found by hand (private\youtube-details\<id>.json), and their picture from
#  YouTube, else from a frame of the video.
#
#  Nothing here writes inside D:\Youtube or a saved place. Most functions are pure (text in,
#  text out) so scripts\tests\Test-YouTube.ps1 can check them without any files.
#
#  Switches (for testing):
#    WATCH_YOUTUBE=<folder>   use another folder instead of D:\Youtube
#    WATCH_YT_SAVED=<f1;f2>   use these folders as the saved places ("off" = none)
#    WATCH_YT_DETAILS=<folder> read the details files from there
#    WATCH_YT_CACHE=<folder>  keep the lookup answers somewhere else
#    WATCH_YT_FAKE=<folder>   take lookups from <id>.json / <id>.jpg files there (no internet)
#    WATCH_YT_LOOKUP=off      never look anything up
#    WATCH_YTDLP=<path>       use this yt-dlp.exe
#===========================================================================
$YouTubeRoot = 'D:\Youtube'
if ($env:WATCH_YOUTUBE) { $YouTubeRoot = $env:WATCH_YOUTUBE }
# Other places with YouTube videos saved by hand. Read only, never changed. Only the files
# directly inside each folder whose name fits its Rule count; (?<id>...) is the video ID.
# Add a place here.
$YtDownRule = '^YTDown\.com_YouTube_Media_(?<id>[A-Za-z0-9_-]{11})_.*\.mp4$'
$YouTubeSavedPlaces = @()
if ($env:USERPROFILE) {
    $YouTubeSavedPlaces = @(
        [pscustomobject]@{ Folder = (Join-Path $env:USERPROFILE 'Downloads'); Rule = $YtDownRule }
    )
}
if ($env:WATCH_YT_SAVED) {
    $YouTubeSavedPlaces = @($env:WATCH_YT_SAVED -split ';' | Where-Object { $_ -and $_ -ne 'off' } |
        ForEach-Object { [pscustomobject]@{ Folder = $_; Rule = $YtDownRule } })
}
$YouTubeCache = Join-Path (Split-Path -Parent $PSScriptRoot) 'private\youtube-cache'
if ($env:WATCH_YT_CACHE) { $YouTubeCache = $env:WATCH_YT_CACHE }
# Details found by hand for videos the lookup cannot reach: <id>.json (see Read-YtDetails)
$YouTubeDetails = Join-Path (Split-Path -Parent $PSScriptRoot) 'private\youtube-details'
if ($env:WATCH_YT_DETAILS) { $YouTubeDetails = $env:WATCH_YT_DETAILS }
$YouTubeVideoExts = @('.mp4', '.m4v', '.mkv', '.webm', '.mov')
$script:YtDlp = $null
$script:YtDlpAsked = $false
$script:YtLookupCount = 0
$script:YtLookupFailed = @{}

#---------------------------------------------------------------------------
# region  FILE NAMES
#---------------------------------------------------------------------------
# "Chan - 2026-11-29 - Title (ID).English.srt" -> Base "Chan - 2026-11-29 - Title", Id, Suffix "English", Ext "srt".
# $null when the name has no (11-character video ID) before the extension.
function Split-YouTubeFileName([string]$fileName) {
    $re = '^(?<base>.+?) \((?<id>[A-Za-z0-9_-]{11})\)(?<suffix>(\.[^.\s()]+)*)\.(?<ext>[A-Za-z0-9]+)$'
    if ($fileName -notmatch $re) { return $null }
    return [pscustomobject]@{
        Base = $Matches['base']; Id = $Matches['id']
        Suffix = $Matches['suffix'].TrimStart('.'); Ext = $Matches['ext'].ToLowerInvariant()
    }
}

# The video ID of a video saved by hand ("YTDown.com_YouTube_Media_<ID>_..."), or $null
function Get-SavedYouTubeId([string]$fileName) {
    $rules = @($YouTubeSavedPlaces | ForEach-Object { $_.Rule }) + @($YtDownRule) | Select-Object -Unique
    foreach ($rule in $rules) {
        if ($fileName -match $rule) { return $Matches['id'] }
    }
    return $null
}

function Test-YouTubeDate([string]$text) {
    if ($text -notmatch '^\d{4}-\d{2}-\d{2}$') { return $false }
    $d = [datetime]::MinValue
    return [datetime]::TryParseExact($text, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)
}

# "Chan - 2026-11-29 - Title" -> Channel, Date, Title ('' for any part the name doesn't have)
function Split-YouTubeBase([string]$base) {
    if ($base -match '^(?<channel>.+?) - (?<date>\d{4}-\d{2}-\d{2}) - (?<title>.+)$') {
        $date = $Matches['date']
        if (Test-YouTubeDate $date) {
            return [pscustomobject]@{ Channel = $Matches['channel'].Trim(); Date = $date; Title = $Matches['title'].Trim() }
        }
    }
    return [pscustomobject]@{ Channel = ''; Date = ''; Title = '' }
}

# A folder name for the phone: no characters Android dislikes, not too long
function Get-YtFolderName([string]$s, [int]$max = 80) {
    $s = ($s -replace '[\\/:*?"<>|]', ' ')
    $s = ($s -replace '\s+', ' ').Trim().TrimEnd('.')
    if ($s.Length -gt $max) { $s = $s.Substring(0, $max).Trim().TrimEnd('.') }
    return $s
}

# "YouTube/<Channel>/<YYYY-MM-DD - Title (ID)>"
function Get-YouTubePhoneDir($info) {
    $chan = Get-YtFolderName $info.Channel 60
    if (-not $chan) { $chan = 'Unknown channel' }
    $title = Get-YtFolderName $info.Title 70
    $day = $info.Date; if (-not $day) { $day = '0000-00-00' }
    return "YouTube/$chan/$day - $title ($($info.Id))"
}

# Subtitle suffix ("English", "en_ASR", "pt-BR", "en-orig") -> language code and whether it is auto-made
function Get-YtSubtitleKind([string]$suffix) {
    $names = @{ english = 'en'; spanish = 'es'; french = 'fr'; german = 'de'; portuguese = 'pt'; italian = 'it'
        japanese = 'ja'; korean = 'ko'; russian = 'ru'; chinese = 'zh'; dutch = 'nl'; polish = 'pl'; arabic = 'ar'
        hindi = 'hi'; turkish = 'tr'; swedish = 'sv' }
    $s = $suffix.ToLowerInvariant()
    $auto = $false
    if ($s -match '(^|[_-])(asr|auto|autogenerated|generated|orig)$') { $auto = $true; $s = ($s -replace '[_-]?(asr|auto|autogenerated|generated|orig)$', '') }
    $lang = 'und'
    if ($names.ContainsKey($s)) { $lang = $names[$s] }
    elseif ($s -match '^[a-z]{2,3}(-[a-z0-9]{2,8})?$') { $lang = $s }
    return [pscustomobject]@{ Lang = $lang; Auto = $auto }
}
#endregion

#---------------------------------------------------------------------------
# region  CHAPTERS  (from the timestamps in a description)
#---------------------------------------------------------------------------
function ConvertTo-StampSeconds([string]$stamp) {
    $p = @($stamp -split ':')
    if ($p.Count -eq 2) { return ([int]$p[0] * 60 + [int]$p[1]) }
    if ($p.Count -eq 3) { return ([int]$p[0] * 3600 + [int]$p[1] * 60 + [int]$p[2]) }
    return -1
}

# YouTube's own rules: the list starts at 0:00, has at least 3 chapters, each at least 10 s long.
# Anything else is not a chapter list, so the answer is nothing. $durationSec 0 = unknown.
function Get-DescriptionChapters([string]$text, [double]$durationSec = 0) {
    if (-not $text) { return @() }
    $found = New-Object System.Collections.Generic.List[object]
    $re = '^[\s\-\*\u2022>\u25B6\u25BA\(\[]*(?<t>\d{1,3}:\d{2}(?::\d{2})?)[\s\)\]\-\u2013\u2014:|.]*(?<title>\S.*)$'
    foreach ($line in ($text -split "\r?\n")) {
        if ($line -match $re) {
            $sec = ConvertTo-StampSeconds $Matches['t']
            if ($sec -ge 0) { $found.Add([pscustomobject]@{ StartSec = $sec; Title = $Matches['title'].Trim() }) }
        }
    }
    if ($found.Count -lt 3) { return @() }
    if ($found[0].StartSec -ne 0) { return @() }
    for ($i = 1; $i -lt $found.Count; $i++) {
        if ($found[$i].StartSec - $found[$i - 1].StartSec -lt 10) { return @() }
    }
    if ($durationSec -gt 0 -and $found[$found.Count - 1].StartSec -ge $durationSec) { return @() }
    return $found.ToArray()
}
#endregion

#---------------------------------------------------------------------------
# region  SUBTITLES  (.srt / .vtt in, one clean .srt per language out)
#---------------------------------------------------------------------------
# "00:01:02,500" or "01:02.500" or "1:02:03.5" -> milliseconds, -1 when it isn't a time
function ConvertTo-Millis([string]$s) {
    if ($s.Trim() -notmatch '^(?:(\d+):)?(\d{1,2}):(\d{2})[,.](\d{1,3})$') { return -1 }
    $h = 0; if ($Matches[1]) { $h = [int]$Matches[1] }
    $ms = [int]($Matches[4].PadRight(3, '0'))
    return ([long]$h * 3600000 + [long][int]$Matches[2] * 60000 + [long][int]$Matches[3] * 1000 + $ms)
}

function Format-SrtTime([long]$ms) {
    if ($ms -lt 0) { $ms = 0 }
    $h = [math]::Floor($ms / 3600000); $ms = $ms - $h * 3600000
    $m = [math]::Floor($ms / 60000);   $ms = $ms - $m * 60000
    $s = [math]::Floor($ms / 1000);    $ms = $ms - $s * 1000
    return ('{0:00}:{1:00}:{2:00},{3:000}' -f $h, $m, $s, $ms)
}

# Reads SRT or WebVTT text into cues (Start, End in ms; Text, lines joined with "`n").
function ConvertFrom-Subtitles([string]$text) {
    $cues = New-Object System.Collections.Generic.List[object]
    if (-not $text) { return @() }
    $text = $text.TrimStart([char]0xFEFF) -replace "\r\n?", "`n"
    foreach ($block in ($text -split "\n[ \t]*\n+")) {
        $lines = @($block -split "`n")
        $at = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '-->') { $at = $i; break } }
        if ($at -lt 0) { continue }
        if ($lines[$at] -notmatch '^\s*(?<a>[\d:.,]+)\s*-->\s*(?<b>[\d:.,]+)') { continue }
        $a = ConvertTo-Millis $Matches['a']; $b = ConvertTo-Millis $Matches['b']
        if ($a -lt 0 -or $b -lt 0) { continue }
        $words = @()
        for ($i = $at + 1; $i -lt $lines.Count; $i++) {
            $l = $lines[$i] -replace '<[^>]+>', '' -replace '\{\\[^}]*\}', ''
            $l = ([Net.WebUtility]::HtmlDecode($l) -replace '\s+', ' ').Trim()
            if ($l) { $words += $l }
        }
        if ($words.Count -eq 0) { continue }
        $cues.Add([pscustomobject]@{ Start = [long]$a; End = [long]$b; Text = ($words -join "`n") })
    }
    return $cues.ToArray()
}

# Tidies cues: sorted, the same words twice in a row joined, the repeated first line of "rolling"
# captions removed, and a cue that overlaps the next one cut where the next begins.
function Optimize-Cues($cues) {
    $sorted = @(@($cues) | Where-Object { $_.Text } | Sort-Object Start, End)
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($c in $sorted) {
        $text = $c.Text; $start = [long]$c.Start; $end = [long]$c.End
        if ($out.Count -gt 0) {
            $prev = $out[$out.Count - 1]
            if ($text -ceq $prev.Text -and $start -le $prev.End + 250) {
                if ($end -gt $prev.End) { $prev.End = $end }
                continue
            }
            $lines = @($text -split "`n"); $pl = @($prev.Text -split "`n")
            if ($lines.Count -gt 1 -and $lines[0] -ceq $pl[$pl.Count - 1] -and $start -lt $prev.End + 250) {
                $text = (@($lines | Select-Object -Skip 1)) -join "`n"
            }
            if ($prev.End -gt $start -and ($start - $prev.Start) -ge 400) { $prev.End = $start }
        }
        if ($end -le $start) { $end = $start + 1000 }
        $out.Add([pscustomobject]@{ Start = $start; End = $end; Text = $text })
    }
    return $out.ToArray()
}

function ConvertTo-SrtText($cues) {
    $sb = New-Object Text.StringBuilder
    $n = 0
    foreach ($c in @($cues)) {
        $n++
        [void]$sb.Append("$n`n$(Format-SrtTime $c.Start) --> $(Format-SrtTime $c.End)`n$($c.Text)`n`n")
    }
    return $sb.ToString()
}

# Just the words, lower case, for comparing two subtitle files
function Get-CueWords($cues) {
    return ((@($cues) | ForEach-Object { $_.Text }) -join ' ').ToLowerInvariant() -replace '\s+', ' '
}

# $subs: items with Lang, Auto and Text (the file's text). Returns the ones worth keeping, cleaned:
# a made-by-hand track beats an auto-made one of the same language; the same words twice = one file.
# Each result: Lang, Auto, Cues, Dropped (a note for each file left out).
function Select-YouTubeSubtitles($subs) {
    $kept = New-Object System.Collections.Generic.List[object]
    $notes = New-Object System.Collections.Generic.List[string]
    $ordered = @(@($subs) | Sort-Object @{ Expression = { $_.Lang } }, @{ Expression = { [int]$_.Auto } }, @{ Expression = { $_.Name } })
    foreach ($s in $ordered) {
        $cues = @(Optimize-Cues @(ConvertFrom-Subtitles $s.Text))
        if ($cues.Count -eq 0) { $notes.Add("$($s.Name): no readable captions, left out."); continue }
        $words = Get-CueWords $cues
        $same = @($kept.ToArray() | Where-Object { $_.Lang -eq $s.Lang })
        $dup = $false
        foreach ($k in $same) {
            if ($k.Words -ceq $words) { $dup = $true; $notes.Add("$($s.Name): same words as another file, left out."); break }
            if ($s.Auto -and -not $k.Auto) { $dup = $true; $notes.Add("$($s.Name): auto-made, and a hand-made $($s.Lang) track exists; left out."); break }
        }
        if (-not $dup) { $kept.Add([pscustomobject]@{ Lang = $s.Lang; Auto = $s.Auto; Cues = $cues; Words = $words }) }
    }
    return [pscustomobject]@{ Kept = $kept.ToArray(); Notes = $notes.ToArray() }
}

# Final names for the phone: video.en.srt, video.en.2.srt, video.es.srt ...
function Get-YouTubeSubtitleFiles($selected, [string]$baseName = 'video') {
    $out = @(); $seen = @{}
    foreach ($k in @($selected.Kept)) {
        if ($seen.ContainsKey($k.Lang)) { $seen[$k.Lang]++; $name = "$baseName.$($k.Lang).$($seen[$k.Lang]).srt" }
        else { $seen[$k.Lang] = 1; $name = "$baseName.$($k.Lang).srt" }
        $out += [pscustomobject]@{ Name = $name; Lang = $k.Lang; Text = (ConvertTo-SrtText $k.Cues) }
    }
    return $out
}
#endregion

#---------------------------------------------------------------------------
# region  JSON HELPERS  (works on Windows PowerShell 5.1 and 7)
#---------------------------------------------------------------------------
function Get-YtProp($o, [string]$name) {
    if ($null -eq $o) { return $null }
    if ($o -is [System.Collections.IDictionary]) {
        foreach ($k in $o.Keys) { if ($k -ceq $name) { return $o[$k] } }
        return $null
    }
    $p = $o.PSObject.Properties[$name]
    if ($p) { return $p.Value }
    return $null
}

# Parses JSON text. Uses the .NET serializer when there is one: ConvertFrom-Json in Windows
# PowerShell 5.1 stumbles on files that hold keys differing only in capital letters.
function ConvertFrom-JsonSafe([string]$json) {
    if (-not $json) { return $null }
    try {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $ser.MaxJsonLength = [int]::MaxValue
        $ser.RecursionLimit = 200
        return $ser.DeserializeObject($json)
    } catch {}
    try { return ($json | ConvertFrom-Json) } catch { return $null }
}

function Read-YtText([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $text = (New-Object Text.UTF8Encoding($false)).GetString($bytes)
    return $text.TrimStart([char]0xFEFF)
}
#endregion

#---------------------------------------------------------------------------
# region  LOOKUP  (yt-dlp, details only, kept in private\youtube-cache)
#---------------------------------------------------------------------------
# yt-dlp's answer -> the few facts Watch keeps. $null when it isn't a video answer.
function ConvertFrom-YtDlpJson([string]$json) {
    $j = ConvertFrom-JsonSafe $json
    if ($null -eq $j) { return $null }
    $id = [string](Get-YtProp $j 'id')
    if ($id -notmatch '^[A-Za-z0-9_-]{11}$') { return $null }
    $date = ''
    if ([string](Get-YtProp $j 'upload_date') -match '^(\d{4})(\d{2})(\d{2})$') { $date = "$($Matches[1])-$($Matches[2])-$($Matches[3])" }
    $channel = [string](Get-YtProp $j 'channel')
    if (-not $channel) { $channel = [string](Get-YtProp $j 'uploader') }
    $chapters = @()
    foreach ($c in @(Get-YtProp $j 'chapters')) {
        if ($null -eq $c) { continue }
        $start = Get-YtProp $c 'start_time'
        $title = [string](Get-YtProp $c 'title')
        if ($null -ne $start -and $title) { $chapters += [pscustomobject]@{ StartSec = [int][math]::Floor([double]$start); Title = $title.Trim() } }
    }
    $dur = Get-YtProp $j 'duration'; if ($null -eq $dur) { $dur = 0 }
    return [pscustomobject]@{
        Id = $id; Title = ([string](Get-YtProp $j 'title')).Trim(); Channel = $channel.Trim(); Date = $date
        Description = [string](Get-YtProp $j 'description'); ThumbnailUrl = [string](Get-YtProp $j 'thumbnail')
        DurationSec = [int][math]::Round([double]$dur); Chapters = $chapters
    }
}

function Get-YtCachePath([string]$id) { return (Join-Path $YouTubeCache "$id.json") }

function Read-YtCache([string]$id) {
    if ($id -notmatch '^[A-Za-z0-9_-]{11}$') { return $null }
    $p = Get-YtCachePath $id
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    $j = ConvertFrom-JsonSafe (Read-YtText $p)
    if ($null -eq $j) { return $null }
    $chapters = @()
    foreach ($c in @(Get-YtProp $j 'chapters')) {
        if ($null -ne $c) { $chapters += [pscustomobject]@{ StartSec = [int](Get-YtProp $c 'startSec'); Title = [string](Get-YtProp $c 'title') } }
    }
    return [pscustomobject]@{
        Id = $id; Title = [string](Get-YtProp $j 'title'); Channel = [string](Get-YtProp $j 'channel')
        Date = [string](Get-YtProp $j 'uploadDate'); Description = [string](Get-YtProp $j 'description')
        ThumbnailUrl = [string](Get-YtProp $j 'thumbnailUrl'); DurationSec = [int](Get-YtProp $j 'durationSec'); Chapters = $chapters
    }
}

function Save-YtCache($rec) {
    if (-not (Test-Path -LiteralPath $YouTubeCache)) { [void](New-Item -ItemType Directory -Path $YouTubeCache -Force) }
    $o = [ordered]@{
        schema = 1; id = $rec.Id; title = $rec.Title; channel = $rec.Channel; uploadDate = $rec.Date
        description = $rec.Description; thumbnailUrl = $rec.ThumbnailUrl; durationSec = $rec.DurationSec
        chapters = @($rec.Chapters | ForEach-Object { [ordered]@{ startSec = $_.StartSec; title = $_.Title } })
        fetchedAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    }
    $p = Get-YtCachePath $rec.Id
    $tmp = "$p.tmp"
    [IO.File]::WriteAllText($tmp, ($o | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $p -Force
}

function Find-YtDlp {
    if ($env:WATCH_YTDLP) { if (Test-Path -LiteralPath $env:WATCH_YTDLP) { return $env:WATCH_YTDLP } return $null }
    foreach ($n in @('yt-dlp.exe', 'yt-dlp')) {
        $c = Get-Command $n -ErrorAction SilentlyContinue
        if ($c) { return $c.Source }
    }
    if ($env:LOCALAPPDATA) {
        $link = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\yt-dlp.exe'
        if (Test-Path -LiteralPath $link) { return $link }
        $pk = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path -LiteralPath $pk) {
            $hit = Get-ChildItem -LiteralPath $pk -Recurse -Filter 'yt-dlp.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }
    return $null
}

# Is lookup possible right now? Asks (once) before installing yt-dlp. $true / $false.
function Initialize-YtDlp {
    if ($env:WATCH_YT_LOOKUP -eq 'off') { return $false }
    if ($env:WATCH_YT_FAKE) { return $true }
    if ($script:YtDlp) { return $true }
    $script:YtDlp = Find-YtDlp
    if ($script:YtDlp) { return $true }
    if ($script:YtDlpAsked) { return $false }
    $script:YtDlpAsked = $true
    Write-Host ''
    Write-Host '  Some videos are missing details (title, channel, date, description or picture).'
    Write-Host '  yt-dlp can look them up on YouTube by video number. It only reads the details; it does not'
    Write-Host '  download any video. It is a free program and is not installed on this PC yet.'
    if (-not (Read-YesNo '  Install yt-dlp now with winget (winget install yt-dlp.yt-dlp)?')) {
        Write-Note '  OK, nothing was installed. Those details stay missing.'
        return $false
    }
    & winget install --id yt-dlp.yt-dlp -e --accept-package-agreements --accept-source-agreements
    $script:YtDlp = Find-YtDlp
    if (-not $script:YtDlp) {
        Write-Warn2 '  yt-dlp is installed but this window cannot see it yet. Close this window and double-click the file again.'
        return $false
    }
    return $true
}

# Why a lookup failed, in plain English, with YouTube's own words at the end.
# $errText = what yt-dlp printed as its error; $timedOut = it gave no answer in time.
function Get-YtDlpReason([string]$errText, [int]$exitCode, [bool]$timedOut) {
    if ($timedOut) { return 'yt-dlp gave no answer within 90 seconds (slow or no internet?).' }
    $line = @(($errText -split "`r?`n") | Where-Object { $_ -match '^\s*ERROR:' } | Select-Object -First 1)
    if ($line.Count -eq 0) { $line = @(($errText -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1) }
    $said = ''
    if ($line.Count -gt 0 -and $line[0]) { $said = ($line[0] -replace '^\s*ERROR:\s*', '' -replace '^\[[^\]]+\]\s*[A-Za-z0-9_-]{11}:\s*', '').Trim() }
    # Keep YouTube's words only: drop yt-dlp's advice about cookies (Watch never uses them) and links
    $said = ($said -replace '\s*(Use --cookies|See\s+http).*$', '' -replace [char]0x2019, "'").Trim()
    $why = switch -Regex ($errText) {
        'not a bot'                                        { 'YouTube asked for a sign-in to prove this PC is not a robot (a bot check), so it gave no details.'; break }
        'restricted|network administrator|Workspace'       { 'YouTube says this video is restricted on this network or account, so it gave no details.'; break }
        'Private video'                                    { 'The video is private on YouTube.'; break }
        'confirm your age|age-restricted|inappropriate'    { 'YouTube wants a signed-in adult to see this video (age check).'; break }
        'getaddrinfo|Failed to resolve|timed out|Connection|Unable to download|network is unreachable' { 'yt-dlp could not reach YouTube (is the internet working?).'; break }
        'Video unavailable|has been removed|terminated|does not exist' { 'YouTube says the video is unavailable (removed or blocked).'; break }
        default                                            { "yt-dlp failed (exit code $exitCode)." }
    }
    if ($said) { return "$why YouTube said: `"$said`"" }
    return $why
}

# Runs yt-dlp for one video (details only). Returns @{ Json = text or $null; Error = plain reason or $null }
function Invoke-YtDlp([string]$exe, [string]$id) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = '--skip-download --dump-single-json --no-warnings --no-playlist "https://www.youtube.com/watch?v=' + $id + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    try { $p = [Diagnostics.Process]::Start($psi) }
    catch { return [pscustomobject]@{ Json = $null; Error = "yt-dlp could not be started ($exe): $($_.Exception.Message)" } }
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(90000)) {
        try { $p.Kill() } catch {}
        return [pscustomobject]@{ Json = $null; Error = (Get-YtDlpReason '' 0 $true) }
    }
    if ($p.ExitCode -ne 0) { return [pscustomobject]@{ Json = $null; Error = (Get-YtDlpReason $err.Result $p.ExitCode $false) } }
    return [pscustomobject]@{ Json = $out.Result; Error = $null }
}

# Why the lookup for this video failed in this run (plain English), or $null
function Get-YouTubeLookupError([string]$id) {
    if ($script:YtLookupFailed.ContainsKey($id)) { return $script:YtLookupFailed[$id] }
    return $null
}

# The saved answer for a video, or (when $online) a fresh one from YouTube. $null when none.
function Get-YouTubeLookup([string]$id, [bool]$online) {
    $rec = Read-YtCache $id
    if ($rec) { return $rec }
    if (-not $online) { return $null }
    if ($script:YtLookupFailed.ContainsKey($id)) { return $null }
    if (-not (Initialize-YtDlp)) { return $null }
    $json = $null; $why = $null
    if ($env:WATCH_YT_FAKE) {
        # Test stand-in: <id>.json = YouTube's answer, <id>.error.txt = what yt-dlp printed when it failed
        $f = Join-Path $env:WATCH_YT_FAKE "$id.json"
        $e = Join-Path $env:WATCH_YT_FAKE "$id.error.txt"
        if (Test-Path -LiteralPath $f) { $json = Read-YtText $f }
        elseif (Test-Path -LiteralPath $e) { $why = Get-YtDlpReason (Read-YtText $e) 1 $false }
    } else {
        $r = Invoke-YtDlp $script:YtDlp $id
        $json = $r.Json; $why = $r.Error
        $script:YtLookupCount++
        Start-Sleep -Milliseconds 700
    }
    $rec = $null
    if ($json) { $rec = ConvertFrom-YtDlpJson $json; if (-not $rec) { $why = 'yt-dlp answered, but not with the details of a video.' } }
    if (-not $rec) {
        if (-not $why) { $why = 'No answer for this video.' }
        $script:YtLookupFailed[$id] = $why
        Write-Host ("  Lookup failed for {0}: {1}" -f $id, $why) -ForegroundColor Yellow
        return $null
    }
    Save-YtCache $rec
    return $rec
}

# A picture for a video that has none beside it: <cache>\<id>.jpg. $null when none could be had.
function Get-YouTubeThumbnail([string]$id, $rec, [bool]$online) {
    $dest = Join-Path $YouTubeCache "$id.jpg"
    if ((Test-Path -LiteralPath $dest) -and (Get-Item -LiteralPath $dest).Length -gt 1000) { return $dest }
    if (-not $online) { return $null }
    if (-not (Test-Path -LiteralPath $YouTubeCache)) { [void](New-Item -ItemType Directory -Path $YouTubeCache -Force) }
    if ($env:WATCH_YT_FAKE) {
        $f = Join-Path $env:WATCH_YT_FAKE "$id.jpg"
        if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination $dest -Force; return $dest }
        return $null
    }
    $urls = @()
    if ($rec -and $rec.ThumbnailUrl -match '\.jpe?g(\?|$)') { $urls += $rec.ThumbnailUrl }
    $urls += @("https://i.ytimg.com/vi/$id/maxresdefault.jpg", "https://i.ytimg.com/vi/$id/sddefault.jpg", "https://i.ytimg.com/vi/$id/hqdefault.jpg")
    foreach ($u in $urls) {
        $wc = New-Object Net.WebClient
        try {
            $wc.DownloadFile($u, $dest)
            if ((Get-Item -LiteralPath $dest).Length -gt 1000) { return $dest }
        } catch {} finally { $wc.Dispose() }
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
    }
    return $null
}

# Details found by hand for a video the lookup cannot reach (private\youtube-details\<id>.json):
#   { "schema": 1, "id": "<id>", "title": "...", "channel": "...", "uploadDate": "YYYY-MM-DD",
#     "description": "...", "chapters": [ { "startSec": 0, "title": "..." } ],
#     "notConfirmed": [ "upload date" ], "sources": { "title": "where it came from", ... } }
# $null when there is no such file. NotConfirmed lists what could not be checked.
function Read-YtDetails([string]$id) {
    if ($id -notmatch '^[A-Za-z0-9_-]{11}$') { return $null }
    $p = Join-Path $YouTubeDetails "$id.json"
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    $j = ConvertFrom-JsonSafe (Read-YtText $p)
    if ($null -eq $j) { return $null }
    $chapters = @()
    foreach ($c in @(Get-YtProp $j 'chapters')) {
        if ($null -ne $c -and (Get-YtProp $c 'title')) { $chapters += [pscustomobject]@{ StartSec = [int](Get-YtProp $c 'startSec'); Title = ([string](Get-YtProp $c 'title')).Trim() } }
    }
    $unsure = @(@(Get-YtProp $j 'notConfirmed') | Where-Object { $_ } | ForEach-Object { [string]$_ })
    return [pscustomobject]@{
        Id = $id; Title = ([string](Get-YtProp $j 'title')).Trim(); Channel = ([string](Get-YtProp $j 'channel')).Trim()
        Date = [string](Get-YtProp $j 'uploadDate'); Description = [string](Get-YtProp $j 'description')
        Chapters = $chapters; NotConfirmed = $unsure; File = $p
    }
}

# A picture made from one frame of the video (a tenth of the way in), for a saved video with
# no picture: <cache>\<id>.frame.jpg. ffmpeg only reads the video; the picture is made in TEMP
# and then moved to the cache. $null when ffmpeg is not there or no frame could be read.
function New-YouTubeFrameThumbnail([string]$id, [string]$videoPath, [double]$durationSec = 0) {
    $dest = Join-Path $YouTubeCache "$id.frame.jpg"
    if ((Test-Path -LiteralPath $dest) -and (Get-Item -LiteralPath $dest).Length -gt 0) { return $dest }
    if (-not (Get-Command Find-Ffmpeg -ErrorAction SilentlyContinue)) { return $null }
    $ff = Find-Ffmpeg 'ffmpeg'; $fp = Find-Ffmpeg 'ffprobe'
    if (-not $ff) { return $null }
    if (Get-Command Assert-SafeTarget -ErrorAction SilentlyContinue) { Assert-SafeTarget $dest }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        if ($durationSec -le 0 -and $fp) {
            $d = (& $fp -v error -show_entries format=duration -of default=nw=1:nk=1 $videoPath 2>$null | Select-Object -First 1)
            $v = 0.0; if ([double]::TryParse([string]$d, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { $durationSec = $v }
        }
        $tmp = Join-Path ([IO.Path]::GetTempPath()) "watch-frame-$id-$PID.jpg"
        foreach ($at in @(($durationSec * 0.1), 0)) {
            $ss = ([math]::Max(0, $at)).ToString('0.###', [Globalization.CultureInfo]::InvariantCulture)
            & $ff -hide_banner -loglevel error -y -ss $ss -i $videoPath -frames:v 1 -vf "scale='min(1280,iw)':-2" -q:v 3 $tmp 2>&1 | Out-Null
            if ((Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp).Length -gt 0) { break }
        }
        if (-not ((Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp).Length -gt 0)) { return $null }
        if (-not (Test-Path -LiteralPath $YouTubeCache)) { [void](New-Item -ItemType Directory -Path $YouTubeCache -Force) }
        Move-Item -LiteralPath $tmp -Destination $dest -Force
        return $dest
    } finally { $ErrorActionPreference = $old }
}
#endregion

#---------------------------------------------------------------------------
# region  ONE VIDEO  (everything Watch knows about it)
#---------------------------------------------------------------------------
# The files next to a video that belong to it (same name and ID).
function Get-YouTubeSidecars([string]$videoPath) {
    $out = [pscustomobject]@{ Description = $null; Thumbnail = $null; Subs = @() }
    $self = Split-YouTubeFileName (Split-Path -Leaf $videoPath)
    if (-not $self) { return $out }
    $thumbs = @(); $subs = @()
    foreach ($fi in (Get-ChildItem -LiteralPath (Split-Path -Parent $videoPath) -File -ErrorAction SilentlyContinue)) {
        $p = Split-YouTubeFileName $fi.Name
        if (-not $p -or $p.Id -cne $self.Id -or $p.Base -ne $self.Base) { continue }
        if ($p.Suffix -eq '' -and @('txt', 'description') -contains $p.Ext) { $out.Description = $fi.FullName }
        elseif ($p.Suffix -eq '' -and @('jpg', 'jpeg', 'png', 'webp') -contains $p.Ext) { $thumbs += $fi }
        elseif (@('srt', 'vtt') -contains $p.Ext) {
            $k = Get-YtSubtitleKind $p.Suffix
            $subs += [pscustomobject]@{ Path = $fi.FullName; Name = $fi.Name; Lang = $k.Lang; Auto = $k.Auto }
        }
    }
    $rank = @{ '.jpg' = 0; '.jpeg' = 0; '.png' = 1; '.webp' = 2 }
    $best = @($thumbs | Sort-Object { $rank[$_.Extension.ToLowerInvariant()] }) | Select-Object -First 1
    if ($best) { $out.Thumbnail = $best.FullName }
    $out.Subs = $subs
    return $out
}

# Everything known about one video file. $online = may ask YouTube (through yt-dlp) for what's missing.
# Missing lists only what blocks sending: title, channel, upload date, thumbnail, video ID.
function Get-YouTubeInfo([string]$videoPath, [bool]$online = $false, [double]$durationSec = 0) {
    $leaf = Split-Path -Leaf $videoPath
    $notes = New-Object System.Collections.Generic.List[string]
    $name = Split-YouTubeFileName $leaf
    $savedId = $null; if (-not $name) { $savedId = Get-SavedYouTubeId $leaf }
    $info = [ordered]@{
        Path = $videoPath; Id = $null; Channel = ''; Title = ''; Date = ''; Description = ''
        Chapters = @(); ChapterSource = 'none'; Thumbnail = $null; ThumbnailSource = $null
        Subs = @(); SubNotes = @(); Missing = @(); Notes = @(); LookedUp = $false
        Saved = $false; DetailsFrom = ''; NotConfirmed = @()
    }
    if (-not $name -and -not $savedId) {
        $info.Missing = @('video ID in the file name')
        $info.Notes = @('The file name has no (video ID), so nothing can be looked up.')
        return [pscustomobject]$info
    }
    if ($name) {
        $info.Id = $name.Id
        $parts = Split-YouTubeBase $name.Base
        $info.Channel = $parts.Channel; $info.Title = $parts.Title; $info.Date = $parts.Date
        if ($info.Title) { $info.DetailsFrom = 'file name' }
        $side = Get-YouTubeSidecars $videoPath
    } else {
        # Saved by hand: only the ID is in the name, and nothing lies next to it
        $info.Id = $savedId; $info.Saved = $true
        $side = [pscustomobject]@{ Description = $null; Thumbnail = $null; Subs = @() }
        $notes.Add('Saved by hand (not by JDownloader).')
    }
    if ($side.Description) { $info.Description = (Read-YtText $side.Description).Trim() }
    if ($side.Thumbnail) { $info.Thumbnail = $side.Thumbnail; $info.ThumbnailSource = 'file' }

    $needs = (-not $info.Title) -or (-not $info.Channel) -or (-not $info.Date) -or (-not $info.Description) -or (-not $info.Thumbnail)
    $rec = Get-YouTubeLookup $info.Id ($online -and $needs)
    if ($rec) {
        if (-not $info.Title -and $rec.Title) { $info.Title = $rec.Title; $info.LookedUp = $true }
        if (-not $info.Channel -and $rec.Channel) { $info.Channel = $rec.Channel; $info.LookedUp = $true }
        if (-not $info.Date -and (Test-YouTubeDate $rec.Date)) { $info.Date = $rec.Date; $info.LookedUp = $true }
        if (-not $info.Description -and $rec.Description) { $info.Description = $rec.Description.Trim(); $info.LookedUp = $true }
        if ($info.LookedUp -and -not $info.DetailsFrom) { $info.DetailsFrom = 'lookup' }
    }
    # Still blank: the details found by hand (only when the lookup could not reach the video)
    $det = Read-YtDetails $info.Id
    if ($det) {
        $used = $false
        if (-not $info.Title -and $det.Title) { $info.Title = $det.Title; $used = $true }
        if (-not $info.Channel -and $det.Channel) { $info.Channel = $det.Channel; $used = $true }
        if (-not (Test-YouTubeDate $info.Date) -and (Test-YouTubeDate $det.Date)) { $info.Date = $det.Date; $used = $true }
        if (-not $info.Description -and $det.Description) { $info.Description = $det.Description.Trim(); $used = $true }
        if ($used) {
            if ($info.DetailsFrom) { $info.DetailsFrom += ' + details file' } else { $info.DetailsFrom = 'details file' }
            $info.NotConfirmed = @($det.NotConfirmed)
            $notes.Add("Details from $($det.File) (found by hand).")
        }
    }
    if (-not $info.Channel -and -not $info.Saved) {
        $folder = Split-Path -Leaf (Split-Path -Parent $videoPath)
        if ($folder -and $folder -ne (Split-Path -Leaf $YouTubeRoot)) { $info.Channel = $folder; $notes.Add('Channel taken from the folder name.') }
    }
    if (-not $info.Thumbnail) {
        $t = Get-YouTubeThumbnail $info.Id $rec ($online -and $needs)
        if ($t) { $info.Thumbnail = $t; $info.ThumbnailSource = 'lookup' }
    }
    if (-not $info.Thumbnail -and $info.Saved) {
        $t = New-YouTubeFrameThumbnail $info.Id $videoPath $durationSec
        if ($t) { $info.Thumbnail = $t; $info.ThumbnailSource = 'frame' }
    }
    # Chapters: YouTube's own list when it was looked up, else the details file's list,
    # else the timestamps in the description
    if ($rec -and @($rec.Chapters).Count -gt 0) { $info.Chapters = @($rec.Chapters); $info.ChapterSource = 'youtube' }
    elseif ($det -and $info.DetailsFrom -match 'details file' -and @($det.Chapters).Count -gt 0) { $info.Chapters = @($det.Chapters); $info.ChapterSource = 'details file' }
    else {
        $dur = $durationSec; if ($dur -le 0 -and $rec) { $dur = $rec.DurationSec }
        $c = @(Get-DescriptionChapters $info.Description $dur)
        if ($c.Count -gt 0) { $info.Chapters = $c; $info.ChapterSource = 'description' }
    }
    # Subtitles
    $texts = @($side.Subs | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Lang = $_.Lang; Auto = $_.Auto; Text = (Read-YtText $_.Path) } })
    if ($texts.Count -gt 0) {
        $sel = Select-YouTubeSubtitles $texts
        $info.Subs = @(Get-YouTubeSubtitleFiles $sel 'video')
        $info.SubNotes = @($sel.Notes)
    }
    $miss = @()
    if (-not $info.Title) { $miss += 'title' }
    if (-not $info.Channel) { $miss += 'channel' }
    if (-not (Test-YouTubeDate $info.Date)) { $miss += 'upload date' }
    if (-not $info.Thumbnail) { $miss += 'thumbnail' }
    $info.Missing = $miss
    if (-not $info.Description) { $notes.Add('No description.') }
    $info.Notes = $notes.ToArray()
    return [pscustomobject]$info
}

# Every video file under the YouTube folder (channel = first folder under it). Never writes.
function Get-YouTubeVideoFiles([string]$root) {
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\')
    $files = @(Get-ChildItem -LiteralPath $rootFull -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $YouTubeVideoExts -contains $_.Extension.ToLowerInvariant() } | Sort-Object FullName)
    return $files
}

# The videos saved by hand: files directly inside each saved place whose name fits its rule. Never writes.
function Get-SavedYouTubeFiles {
    $out = @()
    foreach ($place in @($YouTubeSavedPlaces)) {
        if (-not $place.Folder -or -not (Test-Path -LiteralPath $place.Folder)) { continue }
        $out += @(Get-ChildItem -LiteralPath $place.Folder -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match $place.Rule } | Sort-Object FullName)
    }
    return $out
}

# Every YouTube video Watch can send: D:\Youtube, then the saved places (each file once).
function Get-AllYouTubeVideoFiles {
    $seen = @{}; $out = @()
    foreach ($f in (@(Get-YouTubeVideoFiles $YouTubeRoot) + @(Get-SavedYouTubeFiles))) {
        $k = $f.FullName.ToLowerInvariant()
        if (-not $seen.ContainsKey($k)) { $seen[$k] = $true; $out += $f }
    }
    return $out
}

# "D:\Youtube and C:\Users\...\Downloads (saved videos)" for messages
function Get-YouTubePlacesText {
    $t = $YouTubeRoot
    $saved = @($YouTubeSavedPlaces | ForEach-Object { $_.Folder })
    if ($saved.Count -gt 0) { $t += " and $($saved -join ', ') (videos saved by hand)" }
    return $t
}
#endregion

#---------------------------------------------------------------------------
# region  JSON FOR THE PHONE  (see CLAUDE.md section 5)
#---------------------------------------------------------------------------
# $r: the ffprobe result of the sent file (Duration, Width, Height, VideoCodec, AudioCodec)
# $parts: the parts list (ConvertTo-PartsJson) when the video went in parts (Session 23), else $null.
function New-YouTubeVideoJson($info, $r, [string]$videoName, [string]$thumbName, [double]$bytes, $subFiles, $parts = $null) {
    $thumb = $null; if ($thumbName) { $thumb = $thumbName }
    $chapters = @($info.Chapters | ForEach-Object { [ordered]@{ startSec = [int]$_.StartSec; title = $_.Title } })
    $langs = @(@($subFiles) | ForEach-Object { $_.Lang } | Select-Object -Unique)
    $o = [ordered]@{
        schema = 1; id = "yt/$($info.Id)"; videoId = $info.Id; title = $info.Title; channel = $info.Channel
        uploadDate = $info.Date; description = $info.Description; chapters = $chapters
        durationSec = [int][math]::Round($r.Duration); width = $r.Width; height = $r.Height
        videoCodec = $r.VideoCodec; audioCodec = $r.AudioCodec
        thumb = $thumb; file = $videoName; bytes = [long]$bytes; subtitles = $langs
        sentAt = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    }
    if ($parts) { $o['parts'] = @($parts) }
    return ($o | ConvertTo-Json -Depth 5)
}

function New-YouTubeChannelJson([string]$channel) {
    $o = [ordered]@{ schema = 1; id = "yt-channel/$(Get-YtFolderName $channel 60)"; title = $channel }
    return ($o | ConvertTo-Json -Depth 3)
}
#endregion

#---------------------------------------------------------------------------
# region  MENU ITEMS  (Watch-Phone-Sync option 7)
#---------------------------------------------------------------------------
# A description-made chapter list that runs past the end of the video is not a chapter list;
# YouTube's own list just loses the chapters that start after the end.
function Update-ChaptersForDuration($info, [double]$durationSec) {
    if ($durationSec -le 0 -or @($info.Chapters).Count -eq 0) { return $info }
    $c = $info.PSObject.Copy()
    $keep = @($info.Chapters | Where-Object { $_.StartSec -lt $durationSec })
    if ($info.ChapterSource -eq 'description' -and $keep.Count -lt @($info.Chapters).Count) { $keep = @() }
    $c.Chapters = $keep
    if ($keep.Count -eq 0) { $c.ChapterSource = 'none' }
    return $c
}

# One menu line for Select-Titles (same fields as a movie item, plus Group = the channel)
function New-YouTubeItem($info) {
    $fi = New-Object IO.FileInfo $info.Path
    $bytes = [double]$fi.Length
    if ($info.Thumbnail -and (Test-Path -LiteralPath $info.Thumbnail)) { $bytes += (Get-Item -LiteralPath $info.Thumbnail).Length }
    $label = "$($info.Date)  $($info.Title)"
    $root = $YouTubeRoot; if ($info.Saved) { $root = Split-Path -Parent $info.Path }
    return [pscustomobject]@{
        Kind = 'YouTube'; Label = $label; Search = (Fold "$($info.Channel) $($info.Title) $($info.Date) $($info.Id)")
        Title = $info.Title; Channel = $info.Channel; Group = $info.Channel; Year = $null; Collection = $info.Channel; Number = $null
        Id = "yt/$($info.Id)"; PhoneDir = (Get-YouTubePhoneDir $info); Files = @($fi); Bytes = $bytes
        Source = $info.Path; Root = $root; DupKey = "y|$($info.Id)"
        Info = $info; OnPhone = $false; Selected = $false
    }
}

function Read-YouTubeInfos($files, [bool]$online) {
    $list = New-Object System.Collections.Generic.List[object]
    $i = 0
    foreach ($f in @($files)) {
        $i++
        if ($i % 25 -eq 0) { Write-Note ("  ...{0} of {1}" -f $i, @($files).Count) }
        try { $list.Add((Get-YouTubeInfo $f.FullName $online)) }
        catch { Write-Warn2 ("  Could not read {0}: {1}" -f $f.Name, $_.Exception.Message) }
    }
    return $list.ToArray()
}

# The YouTube videos that can be sent, as menu items (newest first inside each channel).
# Offers the YouTube lookup for missing details, and lists every video that still lacks a
# title, channel, upload date or picture (those are left out of the menu).
function Get-YouTubeItems {
    if (-not (Test-Path -LiteralPath $YouTubeRoot)) { Write-Note "  $YouTubeRoot was not found (only videos saved by hand can be listed)." }
    $files = @(Get-AllYouTubeVideoFiles)
    if ($files.Count -eq 0) { Write-Warn2 "  No videos in $(Get-YouTubePlacesText) yet."; return @() }
    $nSaved = @($files | Where-Object { Get-SavedYouTubeId $_.Name }).Count
    if ($nSaved -gt 0) { Write-Note ("  {0} of them saved by hand (read only)." -f $nSaved) }
    Write-Note ("  {0} video file(s). Reading names, descriptions and captions..." -f $files.Count)
    $infos = @(Read-YouTubeInfos $files $false)
    $todo = @($infos | Where-Object { $_.Id -and (@($_.Missing).Count -gt 0 -or -not $_.Description) })
    if ($todo.Count -gt 0 -and $env:WATCH_YT_LOOKUP -ne 'off') {
        Write-Host ("  {0} video(s) are missing details that YouTube could fill in." -f $todo.Count)
        if (Read-YesNo '  Look them up now (details only, nothing is downloaded)?') {
            $paths = @($todo | ForEach-Object { $_.Path })
            $fresh = @(Read-YouTubeInfos @($files | Where-Object { $paths -contains $_.FullName }) $true)
            $byPath = @{}; foreach ($x in $fresh) { $byPath[$x.Path] = $x }
            $infos = @($infos | ForEach-Object { if ($byPath.ContainsKey($_.Path)) { $byPath[$_.Path] } else { $_ } })
        }
    }
    $blocked = @($infos | Where-Object { @($_.Missing).Count -gt 0 })
    if ($blocked.Count -gt 0) {
        Write-Warn2 ("  {0} video(s) cannot be sent yet (left out of the list below):" -f $blocked.Count)
        foreach ($b in ($blocked | Select-Object -First 40)) { Write-Warn2 ("    {0}  - missing: {1}" -f (Split-Path -Leaf $b.Path), (@($b.Missing) -join ', ')) }
        if ($blocked.Count -gt 40) { Write-Note ("    ...and {0} more." -f ($blocked.Count - 40)) }
    }
    $ok = @($infos | Where-Object { @($_.Missing).Count -eq 0 } |
        Sort-Object @{ Expression = { $_.Channel.ToLowerInvariant() } }, @{ Expression = { $_.Date }; Descending = $true })
    $items = @($ok | ForEach-Object { New-YouTubeItem $_ })
    if ($items.Count -gt 0) { Find-Duplicates $items }
    return $items
}
#endregion
