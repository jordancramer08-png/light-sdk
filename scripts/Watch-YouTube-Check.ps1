#===========================================================================
#  Watch - YouTube Check (PC side, read only)
#  Looks at every video in D:\Youtube (or WATCH_YOUTUBE=<folder>) and the videos saved by hand
#  (Downloads\YTDown.com_YouTube_Media_<ID>_*.mp4, see WatchYouTube.ps1) and shows, by channel:
#  how many videos, which have chapters, captions and a picture, and which are missing
#  a title, channel, upload date or picture. Offers to look up what is missing on YouTube
#  (details only, nothing is downloaded; asks before installing yt-dlp). The answers are
#  kept in private\youtube-cache so each video is only ever looked up once.
#
#  Nothing in D:\Youtube or Downloads is changed. Nothing is sent to the phone.
#===========================================================================
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$OutputEncoding = [Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'WatchCommon.ps1')

function Get-Infos($files, [bool]$online) {
    $list = New-Object System.Collections.Generic.List[object]
    $i = 0
    foreach ($f in $files) {
        $i++
        if ($i % 25 -eq 0) { Write-Note ("  ...{0} of {1}" -f $i, $files.Count) }
        try { $list.Add((Get-YouTubeInfo $f.FullName $online)) }
        catch { Write-Warn2 ("  Could not read {0}: {1}" -f $f.Name, $_.Exception.Message) }
    }
    return $list.ToArray()
}

# Where a saved video's details and picture came from, and what is not confirmed
function Show-SavedVideo($s) {
    $blank = '(missing)'
    $pic = switch ($s.ThumbnailSource) {
        'lookup' { "YouTube's own picture (kept in private\youtube-cache)" }
        'frame'  { 'a frame taken from the video' }
        'file'   { 'the picture next to the video' }
        default  { $blank }
    }
    $from = $s.DetailsFrom; if (-not $from) { $from = 'nowhere yet' }
    $channel = $s.Channel; if (-not $channel) { $channel = $blank }
    $title = $s.Title; if (-not $title) { $title = $blank }
    $date = $s.Date; if (-not $date) { $date = $blank }
    Write-Host ("  {0}" -f (Split-Path -Leaf $s.Path))
    Write-Host ("    Video ID:     {0}" -f $s.Id)
    Write-Host ("    Channel:      {0}" -f $channel)
    Write-Host ("    Title:        {0}" -f $title)
    Write-Host ("    Upload date:  {0}" -f $date)
    Write-Host ("    Chapters:     {0} ({1})" -f @($s.Chapters).Count, $s.ChapterSource)
    Write-Host ("    Picture:      {0}" -f $pic)
    Write-Host ("    Details from: {0}" -f $from)
    $lookupErr = Get-YouTubeLookupError $s.Id
    if ($lookupErr) { Write-Warn2 ("    Lookup failed: {0}" -f $lookupErr) }
    if (@($s.NotConfirmed).Count -gt 0) { Write-Warn2 ("    Not confirmed: {0}" -f (@($s.NotConfirmed) -join '; ')) }
    if (@($s.Missing).Count -eq 0) { Write-Good '    Ready to send (Watch-Phone-Sync option 7).' }
}

function Show-Report($infos) {
    Write-Step 'By channel'
    foreach ($g in ($infos | Group-Object { if ($_.Channel) { $_.Channel } else { '(no channel)' } } | Sort-Object Name)) {
        $v = @($g.Group)
        $ch = @($v | Where-Object { @($_.Chapters).Count -gt 0 }).Count
        $cc = @($v | Where-Object { @($_.Subs).Count -gt 0 }).Count
        $th = @($v | Where-Object { $_.Thumbnail }).Count
        Write-Host ("  {0}: {1} video(s), {2} with chapters, {3} with captions, {4} with a picture" -f $g.Name, $v.Count, $ch, $cc, $th)
    }
    $saved = @($infos | Where-Object { $_.Saved })
    if ($saved.Count -gt 0) {
        Write-Step 'Videos saved by hand (read only)'
        foreach ($s in $saved) { Show-SavedVideo $s }
    }
    $bad = @($infos | Where-Object { @($_.Missing).Count -gt 0 })
    Write-Step 'Videos that cannot be sent yet'
    if ($bad.Count -eq 0) { Write-Good '  None. Every video has a title, channel, upload date and picture.'; return }
    foreach ($b in ($bad | Select-Object -First 40)) {
        Write-Warn2 ("  {0}  - missing: {1}" -f (Split-Path -Leaf $b.Path), (@($b.Missing) -join ', '))
        $why = $null; if ($b.Id) { $why = Get-YouTubeLookupError $b.Id }
        if ($why) { Write-Warn2 ("      Lookup failed: {0}" -f $why) }
    }
    if ($bad.Count -gt 40) { Write-Note ("  ...and {0} more." -f ($bad.Count - 40)) }
}

function Main {
    $log = Start-WatchLog 'youtube-check'
    Write-Title 'Watch - YouTube Check (read only)'
    Write-Note "  Folder: $YouTubeRoot"
    foreach ($p in @($YouTubeSavedPlaces)) { Write-Note "  Saved by hand: $($p.Folder) (files named YTDown.com_YouTube_Media_<ID>_...mp4)" }
    if (-not (Test-Path -LiteralPath $YouTubeRoot)) { Write-Warn2 "  $YouTubeRoot does not exist yet." }
    $files = @(Get-AllYouTubeVideoFiles)
    if ($files.Count -eq 0) { Write-Warn2 '  No videos yet. Download something with JDownloader first.'; return }
    Write-Host ("  {0} video file(s) found." -f $files.Count)
    Write-Step 'Reading names, descriptions, captions and saved lookups'
    $infos = @(Get-Infos $files $false)
    $needs = @($infos | Where-Object { $_.Id -and @($_.Missing).Count -gt 0 })
    $noDesc = @($infos | Where-Object { $_.Id -and -not $_.Description -and @($_.Missing).Count -eq 0 })
    $todo = $needs.Count + $noDesc.Count
    if ($todo -gt 0 -and $env:WATCH_YT_LOOKUP -ne 'off') {
        Write-Host ''
        Write-Host ("  {0} video(s) are missing details that YouTube could fill in." -f $todo)
        if (Read-YesNo '  Look them up now (details only, nothing is downloaded)?') {
            Write-Step 'Looking up'
            $ids = @(($needs + $noDesc) | ForEach-Object { $_.Path })
            $again = @($files | Where-Object { $ids -contains $_.FullName })
            $fresh = @(Get-Infos $again $true)
            $byPath = @{}; foreach ($x in $fresh) { $byPath[$x.Path] = $x }
            $infos = @($infos | ForEach-Object { if ($byPath.ContainsKey($_.Path)) { $byPath[$_.Path] } else { $_ } })
        }
    }
    Show-Report $infos
    Write-Host ''
    Write-Good "  Nothing in $(Get-YouTubePlacesText) was changed."
    Write-Note "  Log: $log"
}

try { Main } finally { try { Stop-Transcript | Out-Null } catch {} }
