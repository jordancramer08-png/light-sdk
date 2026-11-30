#===========================================================================
#  Watch - YouTube Check (PC side, read only)
#  Looks at every video in D:\Youtube (or WATCH_YOUTUBE=<folder>) and shows, by channel:
#  how many videos, which have chapters, captions and a picture, and which are missing
#  a title, channel, upload date or picture. Offers to look up what is missing on YouTube
#  (details only, nothing is downloaded; asks before installing yt-dlp). The answers are
#  kept in private\youtube-cache so each video is only ever looked up once.
#
#  Nothing in D:\Youtube is changed. Nothing is sent to the phone.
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

function Show-Report($infos) {
    Write-Step 'By channel'
    foreach ($g in ($infos | Group-Object { if ($_.Channel) { $_.Channel } else { '(no channel)' } } | Sort-Object Name)) {
        $v = @($g.Group)
        $ch = @($v | Where-Object { @($_.Chapters).Count -gt 0 }).Count
        $cc = @($v | Where-Object { @($_.Subs).Count -gt 0 }).Count
        $th = @($v | Where-Object { $_.Thumbnail }).Count
        Write-Host ("  {0}: {1} video(s), {2} with chapters, {3} with captions, {4} with a picture" -f $g.Name, $v.Count, $ch, $cc, $th)
    }
    $bad = @($infos | Where-Object { @($_.Missing).Count -gt 0 })
    Write-Step 'Videos that cannot be sent yet'
    if ($bad.Count -eq 0) { Write-Good '  None. Every video has a title, channel, upload date and picture.'; return }
    foreach ($b in ($bad | Select-Object -First 40)) {
        Write-Warn2 ("  {0}  - missing: {1}" -f (Split-Path -Leaf $b.Path), (@($b.Missing) -join ', '))
    }
    if ($bad.Count -gt 40) { Write-Note ("  ...and {0} more." -f ($bad.Count - 40)) }
}

function Main {
    $log = Start-WatchLog 'youtube-check'
    Write-Title 'Watch - YouTube Check (read only)'
    Write-Note "  Folder: $YouTubeRoot"
    if (-not (Test-Path -LiteralPath $YouTubeRoot)) {
        Write-Bad "  $YouTubeRoot does not exist yet. Download something with JDownloader first."
        return
    }
    $files = @(Get-YouTubeVideoFiles $YouTubeRoot)
    if ($files.Count -eq 0) { Write-Warn2 '  No videos in there yet.'; return }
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
    Write-Good "  Nothing in $YouTubeRoot was changed."
    Write-Note "  Log: $log"
}

try { Main } finally { try { Stop-Transcript | Out-Null } catch {} }
