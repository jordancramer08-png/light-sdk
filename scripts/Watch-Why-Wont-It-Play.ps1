#===========================================================================
#  Watch - Why Won't It Play? (PC side)
#  Pick a title from any source folder or a YouTube video (type words to
#  search; the list is the same as Watch-Phone-Sync's: D:\Movies,
#  D:\Marvel Entertainment, D:\TV, then D:\Youtube and the YouTube videos
#  saved by hand, under a heading per channel). It checks:
#    1. the original file: can it be read, is it Watch-safe, is its length
#       right (picture and sound only - subtitles may run longer), are the
#       first and last 30 seconds readable without errors, is it too long
#       for the phone's player in one piece (then it goes in parts);
#    2. the copy in D:\Watch-Staging, when there is one (a shrunk copy made
#       by Watch-Shrink-Video, or a pre-converted one): that copy is what
#       Watch-Phone-Sync sends, so it gets the same checks (Session 23);
#    3. the copy on the phone: is it there, complete (every part, when it
#       went in parts), with its json, and can Watch read its files;
#    4. the phone's player error log (/sdcard/Watch/.logs/player-errors.txt):
#       the last reason Watch gave for this title; the whole log is copied to
#       logs\phone-player-errors-<time>.txt on this PC.
#  Then it says in plain words what is wrong and, with your yes, fixes it
#  (on a copy in %TEMP%) and sends it again.
#
#  Nothing in the source folders or D:\Watch-Staging is changed. With no
#  phone it only checks the PC copies. Test mode: WATCH_DRY_RUN=<folder>
#  (the dry-run folder is checked and sent to instead of the phone).
#===========================================================================
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$OutputEncoding = [Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'WatchCommon.ps1')     # settings, scan, check, fix, send

$PlayerLogRel = '.logs/player-errors.txt'          # written by the app (PlayerErrorLog.kt)

#---------------------------------------------------------------------------
# region  CHECKS  (each returns findings: @{ Text; Bad; Fixable })
#---------------------------------------------------------------------------
function New-Finding([string]$text, [bool]$bad, [bool]$fixable) { return [pscustomobject]@{ Text = $text; Bad = $bad; Fixable = $fixable } }

# Counts read errors in a stretch of the file (picture and sound decoded, nothing written).
function Get-ReadErrors([string]$path, [string[]]$where) {
    $a = @('-hide_banner', '-v', 'error') + $where + @('-i', $path, '-t', '30', '-map', '0:v:0', '-map', '0:a?', '-f', 'null', 'NUL')
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = @(& $script:Ffmpeg @a 2>&1 | ForEach-Object { "$_" } | Where-Object { $_.Trim() }) } finally { $ErrorActionPreference = $old }
    return $out.Count
}

# The first and last 30 seconds of a file, read without errors? One finding.
function Test-Ends([string]$path, [string]$what) {
    $startErr = Get-ReadErrors $path @()
    $endErr = Get-ReadErrors $path @('-sseof', '-30')
    if ($startErr + $endErr -gt 0) {
        return New-Finding ("Reading the first and last 30 seconds of {0} gave {1} error(s): it is probably damaged in places, and the phone may freeze or skip there. Converting can smooth small damage, but a fresh copy of the file is the real fix." -f $what, ($startErr + $endErr)) $true $true
    }
    return New-Finding "The first and last 30 seconds of $what read without errors." $false $false
}

# "Too long for the phone in one piece" as a finding: fine when sending splits it.
function New-SplitFinding([string]$why, [int]$parts) {
    return New-Finding ("It is {0}. Watch-Phone-Sync sends it in {1} parts of about {2} (no re-encoding), which the phone plays as one video." -f $why, $parts, (Format-Hours $PartTargetSec)) $false $false
}

function Test-Original($lf) {
    $f = New-Object IO.FileInfo $lf.File.FullName
    $list = @()
    if (-not $f.Exists) { return @(New-Finding "The file is gone from the PC: $($f.FullName)" $true $false) }
    if ($f.Length -eq 0) { return @(New-Finding 'The file is empty (0 bytes). Get a fresh copy.' $true $false) }
    $sp = Get-SourceProbe $f.FullName -Fresh
    if (-not $sp.Probe) { return @(New-Finding (Get-PlainExplanation "ffprobe can't read it") $true $false) }
    $r = Test-Media $f.FullName 'Original'
    if ($r.CantFix) { return @(New-Finding (Get-PlainExplanation $r.CantFix) $true $false) }
    $h = '?'; if ($r.Height) { $h = "$($r.Height)p" }
    Write-Note ("    {0} {1}, sound {2}, {3}, {4}" -f $h, (Get-CodecLabel $r.VideoCodec), (Get-SoundLabel $r.Audio), (Format-Duration $r.Duration), (Format-Size $f.Length))
    if ($r.Problems.Count -eq 0) { $list += New-Finding 'The file is Watch-safe: the phone can play it as it is.' $false $false }
    foreach ($p in $r.Problems) { $list += New-Finding (Get-PlainExplanation $p) $true $true }
    $split = Get-LengthProblem $r.Duration $r.IndexBytes
    foreach ($n in $r.Notes) { if ($n -ne $split) { $list += New-Finding "Note: $n." $false $false } }
    if ($split) { $list += New-SplitFinding $split $r.SplitParts }

    # Length: measured by picture and sound only (Session 10b), so subtitles running long don't count
    $play = Get-PlayLength $f.FullName $r.Duration
    if ($r.Duration - $play -gt 1) {
        $list += New-Finding ("The file says it is {0:N1} s long, but its picture and sound end at {1:N1} s (subtitle or extra tracks run on). That is fine: the check before sending measures picture and sound only." -f $r.Duration, $play) $false $false
    }
    $list += Test-Ends $f.FullName 'the file'
    return $list
}

# The copy in the staging folder that Watch-Phone-Sync would send for this file, or $null.
# A shrunk copy (any size) wins; else a pre-converted one at any quality.
function Get-StagedCopy($lf) {
    $c = Get-ShrunkCopy $lf.File $lf.Item.PhoneDir $lf.Base
    if ($c) { return $c }
    foreach ($q in @('Original', '1080p', '720p')) {
        $c = Get-StagedFile $lf.File $lf.Item.PhoneDir $lf.Base $q
        if ($c) { return $c }
    }
    return $null
}

# Checks the staged copy like the original: Watch-safe, length, the limits, both ends.
function Test-StagedCopy($st, $lf) {
    $list = @()
    $r = Test-Media $lf.File.FullName 'Original'           # the original's length, for the check
    if ($st.Parts) {
        try {
            Confirm-Parts $st.Parts $r
            $list += New-Finding ("The copy is in {0} parts ({1}); each is Watch-safe with its own index, and together they are as long as the original." -f @($st.Parts).Count, (Format-Size $st.Bytes)) $false $false
        } catch { $list += New-Finding ("The copy in parts is not right: {0} Making it again fixes it (Watch-Shrink-Video or Watch-Phone-Sync option 6)." -f ($_.Exception.Message -replace '^NOT SENT - ', '')) $true $false }
        $list += Test-Ends @($st.Parts)[0].Path 'the first part'
        $list += Test-Ends @($st.Parts)[-1].Path 'the last part'
        return $list
    }
    $why = Get-WatchSafeRefusal $st.Video $r $true
    if ($why) { $list += New-Finding "The copy is not right: $why. Making it again fixes it (Watch-Shrink-Video or Watch-Phone-Sync option 6)." $true $false }
    else { $list += New-Finding ("The copy is Watch-safe and as long as the original ({0})." -f (Format-Size $st.Bytes)) $false $false }
    $p = Get-Probe $st.Video
    $dur = 0.0; if ($p) { $dur = [double](Get-Prop $p.format 'duration') }
    $ix = Get-Mp4IndexBytes $st.Video
    $split = Get-LengthProblem $dur $ix
    if ($split) { $list += New-SplitFinding $split (Get-PartCount $dur $ix) }
    $list += Test-Ends $st.Video 'the copy'
    return $list
}

# The phone (or dry-run folder) listing of one title folder: @{ name = bytes }, or $null when missing.
function Get-TargetListing([string]$rel) {
    $map = @{}
    if ($DryRoot) {
        $p = Join-Path $DryRoot $rel
        if (-not (Test-Path -LiteralPath $p)) { return $null }
        foreach ($f in (Get-ChildItem -LiteralPath $p -File)) { $map[$f.Name] = [double]$f.Length }
        return $map
    }
    $r = Invoke-Phone ("ls -l " + (Q "$PhoneRoot/$rel") + " 2>/dev/null || echo MISSING")
    if ($r.Out -contains 'MISSING') { return $null }
    foreach ($l in $r.Out) {
        if ($l -match '^-\S*\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\S+\s+(.+)$') { $map[$Matches[2].Trim()] = [double]$Matches[1] }
    }
    return $map
}

function Read-TargetText([string]$rel) {
    if ($DryRoot) {
        $p = Join-Path $DryRoot $rel
        if (-not (Test-Path -LiteralPath $p)) { return $null }
        return [IO.File]::ReadAllText($p)
    }
    $r = Invoke-Phone ("cat " + (Q "$PhoneRoot/$rel") + " 2>/dev/null")
    if ($r.Code -ne 0) { return $null }
    return ($r.Out -join "`n")
}

# Every part of a video in parts on the phone there, at the size that was sent?
function Test-TargetParts($listing, $jparts, [string]$what) {
    $list = @(); $total = 0.0; $n = 0
    foreach ($jp in $jparts) {
        $n++
        $name = [string](Get-P $jp 'file')
        if (-not $listing.ContainsKey($name)) { $list += New-Finding "$what is missing part $n of $(@($jparts).Count) ($name) on the phone. Sending it again fixes it." $true $true; continue }
        $want = Get-P $jp 'bytes'
        if ($want -and [double]$want -ne $listing[$name]) {
            $list += New-Finding ("Part {0} ({1}) on the phone is {2}, but {3} was sent: it is incomplete. Sending it again fixes it." -f $n, $name, (Format-Size $listing[$name]), (Format-Size ([double]$want))) $true $true
        }
        $total += $listing[$name]
    }
    if ($list.Count -eq 0) { $list += New-Finding ("$what on the phone is complete: {0} parts, {1}." -f @($jparts).Count, (Format-Size $total)) $false $false }
    return $list
}

# Checks one video + json pair in a title folder. $splitWhy: the copy Sync sends is too long
# for the phone in one piece (then a single file on the phone is the reason it won't play).
function Test-TargetVideo($listing, [string]$rel, [string]$base, [string]$what, [string]$splitWhy = '') {
    $list = @()
    $video = "$base.mp4"
    $partRx = '^' + [regex]::Escape($base) + '\.part\d+\.mp4$'
    $hasParts = @($listing.Keys | Where-Object { $_ -match $partRx }).Count -gt 0
    $half = @($listing.Keys | Where-Object { $_ -like "$base*.part" })
    if ($half.Count -gt 0) { $list += New-Finding "$what was cut off part-way while sending (a .part file is left on the phone). Sending it again fixes it." $true $true }
    if (-not $listing.ContainsKey($video) -and -not $hasParts) {
        $other = @($listing.Keys | Where-Object { $_ -like "$base.*" -and $_ -match '\.(mkv|avi|m4v|mov|webm)$' })
        if ($other.Count -gt 0) { $list += New-Finding "$what is on the phone as $($other[0]), from before Watch-safe sending. Sending it again replaces it with a Watch-safe MP4." $true $true }
        else { $list += New-Finding "$what has no $video on the phone. Sending it again fixes it." $true $true }
        return $list
    }
    $jsonText = Read-TargetText "$rel/$base.json"
    if (-not $jsonText) { $list += New-Finding "$what has no $base.json, so Watch shows it with the folder name and no details. Sending it again fixes it." $true $true; return $list }
    try { $j = $jsonText | ConvertFrom-Json } catch { $j = $null }
    if (-not $j) { $list += New-Finding "$base.json on the phone is broken. Sending it again fixes it." $true $true; return $list }
    $jparts = @(@(Get-P $j 'parts') | Where-Object { $_ })
    if ($jparts.Count -gt 0) { return @($list + @(Test-TargetParts $listing $jparts $what)) }
    if (-not $listing.ContainsKey($video)) { $list += New-Finding "$what is on the phone in parts, but $base.json does not list them. Sending it again fixes it." $true $true; return $list }
    $want = Get-P $j 'bytes'
    if ($want -and [double]$want -ne $listing[$video]) {
        $list += New-Finding ("{0} on the phone is {1}, but {2} was sent: it is incomplete or changed. Sending it again fixes it." -f $video, (Format-Size $listing[$video]), (Format-Size ([double]$want))) $true $true
    } elseif ($listing[$video] -lt 1MB) {
        $list += New-Finding "$video on the phone is almost empty ($(Format-Size $listing[$video])). Sending it again fixes it." $true $true
    } else {
        $vc = Get-P $j 'videoCodec'
        if ($vc -and $vc -ne 'h264') { $list += New-Finding "The copy on the phone was sent as $(Get-CodecLabel $vc), before the Watch-safe rules. Sending it again makes it H.264." $true $true }
        elseif ($splitWhy) { $list += New-Finding "$what is on the phone in one piece ($(Format-Size $listing[$video])), but it is $splitWhy. That is why the phone says ""Can't play this file"". Sending it again sends it in parts." $true $true }
        else { $list += New-Finding "$what on the phone is complete ($(Format-Size $listing[$video]))." $false $false }
    }
    return $list
}

function Test-PhoneCopy($item, [string]$splitWhy) {
    $list = @()
    if (-not $DryRoot) {
        $pm = Invoke-Phone "pm path $AppPackage"
        if (-not (($pm.Out -join ' ') -match 'package:')) { return @(New-Finding 'Watch is not installed on the phone.' $true $false) }
        $ap = Invoke-Phone "appops get $AppPackage MANAGE_EXTERNAL_STORAGE"
        if (-not (($ap.Out -join ' ') -match 'allow')) {
            $list += New-Finding 'Watch is not allowed to read its files on the phone, so it can''t open any video. Fix: Watch-Phone-Sync.cmd > 5 (grant file access).' $true $false
        }
    }
    $listing = Get-TargetListing $item.PhoneDir
    if ($null -eq $listing) { $list += New-Finding 'It is not on the phone. Sending it fixes that.' $true $true; return $list }
    if ($item.Kind -eq 'Movie') {
        $list += Test-TargetVideo $listing $item.PhoneDir 'movie' 'The movie' $splitWhy
    } elseif ($item.Kind -eq 'YouTube') {
        $list += Test-TargetVideo $listing $item.PhoneDir 'video' 'The video' $splitWhy
    } else {
        foreach ($ep in $item.Episodes) {
            $code = 'S{0:D2}E{1:D2}' -f $ep.Season, $ep.Episode
            $list += @(Test-TargetVideo $listing $item.PhoneDir $code $code | Where-Object { $_.Bad })
        }
        if (@($list | Where-Object { $_.Bad }).Count -eq 0) { $list += New-Finding "All $($item.Episodes.Count) episodes on the phone are complete." $false $false }
    }
    return $list
}

# The title ids a menu item covers (episodes: every "<Show>/S01E01" of the show).
function Test-ItemId($item, [string]$id) {
    if ($item.Kind -eq 'Season') { return $id.StartsWith("$($item.ShowName)/") }
    return ($id -eq [string]$item.Id)
}

# The phone's player error log (written by Watch each time it can't play a file), split into
# entries: @{ Id; Head (first line); Lines }. Each entry starts with "<date> <time>  <id>  <reason>".
function Split-PlayerLog([string]$text) {
    $entries = @(); $cur = $null
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}  (\S.*?)  (.+)$') {
            $cur = [pscustomobject]@{ Id = $Matches[1]; Head = $line; Lines = (New-Object System.Collections.Generic.List[string]) }
            $entries += $cur
        }
        if ($cur) { $cur.Lines.Add($line) }
    }
    return $entries
}

# Shows the last error Watch logged for this title, and keeps a copy of the whole log on the PC.
function Show-PlayerLog($item) {
    $text = Read-TargetText $PlayerLogRel
    if (-not $text) { Write-Note '    The phone has no player error log yet (Watch writes one the first time it can''t play a file).'; return }
    $copy = Join-Path $LogDir "phone-player-errors-$Stamp.txt"
    [IO.File]::WriteAllText($copy, $text.Replace("`r`n", "`n").Replace("`n", "`r`n"), (New-Object Text.UTF8Encoding($false)))
    $mine = @(Split-PlayerLog $text | Where-Object { Test-ItemId $item $_.Id })
    if ($mine.Count -eq 0) { Write-Good '    Watch has logged no error for this title.' }
    else {
        Write-Warn2 ("    Watch could not play it {0} time(s). The last time:" -f $mine.Count)
        foreach ($l in $mine[-1].Lines) { if ($l.Trim()) { Write-Host "      $l" } }
    }
    Write-Note "    The whole log is copied to $copy"
}
#endregion

#---------------------------------------------------------------------------
# region  MAIN
#---------------------------------------------------------------------------
function Write-Findings($list) {
    foreach ($x in $list) {
        if ($x.Bad) { Write-Warn2 "    - $($x.Text)" } else { Write-Good "    - $($x.Text)" }
    }
}

function Invoke-Why($item, [bool]$haveTarget, $info) {
    Write-Title $item.Label
    $all = @()
    $splitWhy = ''
    Write-Step 'The original on this PC (read only)'
    foreach ($lf in @(Get-LibraryFiles @($item))) {
        if ($item.Kind -eq 'Season') { Write-Host "  $($lf.Base)  $($lf.File.Name)" }
        $f = @(Test-Original $lf)
        if ($item.Kind -eq 'Season') { $f = @($f | Where-Object { $_.Bad -or $_.Text -match '^Note' }) }
        Write-Findings $f
        $all += $f
        $st = Get-StagedCopy $lf
        if ($st) {
            $made = 'pre-converted with Watch-Phone-Sync option 6'
            if ($st.Shrunk) { $made = "shrunk with Watch-Shrink-Video ($($st.Choice))" }
            Write-Step "The copy in $StageRoot ($made)"
            Write-Note "    $(Split-Path -Parent $st.Video)"
            Write-Note '    Watch-Phone-Sync sends this copy instead of the original, so it is checked too.'
            $c = @(Test-StagedCopy $st $lf)
            Write-Findings $c
            $all += $c
            if (-not $st.Parts) {
                $p = Get-Probe $st.Video; $d = 0.0; if ($p) { $d = [double](Get-Prop $p.format 'duration') }
                $w = Get-LengthProblem $d (Get-Mp4IndexBytes $st.Video); if ($w) { $splitWhy = $w }
            }
        } else {
            $r = Test-Media $lf.File.FullName 'Original'
            if ($r.SplitParts -gt 0) { $splitWhy = Get-LengthProblem $r.Duration $r.IndexBytes }
        }
    }
    $blocked = @($all | Where-Object { $_.Bad -and -not $_.Fixable })
    if ($haveTarget) {
        Write-Step 'The copy on the phone'
        $p = @(Test-PhoneCopy $item $splitWhy)
        Write-Findings $p
        $all += $p
        Write-Step 'What Watch said on the phone'
        Show-PlayerLog $item
    }
    $bad = @($all | Where-Object { $_.Bad })
    $fixable = @($bad | Where-Object { $_.Fixable })
    Write-Host ''
    if ($bad.Count -eq 0) {
        Write-Good '  Nothing wrong found. If it still will not play: restart the phone, open Watch, and wait for "Updating library..." to finish.'
        Write-Good '  Then try it once more and run this again: "What Watch said on the phone" shows the reason Watch gave.'
        return
    }
    if ($blocked.Count -gt 0 -or $fixable.Count -eq 0) { Write-Warn2 '  What is wrong cannot be fixed by converting or sending again (see above).'; return }
    if (-not $haveTarget) { Write-Warn2 '  Plug in the phone and run this again to fix it and send it.'; return }
    Write-Host '  Fixing means: make it Watch-safe on a copy in %TEMP% (the original stays as it is),'
    Write-Host '  split it into parts if it is too long for the phone, check it with ffprobe, and send'
    Write-Host '  it again, replacing the copy on the phone.'
    if (-not (Read-YesNo '  Fix it and send it again?')) { Write-Host '  Nothing was changed.'; return }
    if ($item.Kind -eq 'YouTube') { $script:Quality = 'Original' }   # YouTube is sent as it is (or its shrunk copy)
    else { $script:Quality = Read-Quality }
    $item.OnPhone = $info.Dirs.ContainsKey($item.PhoneDir)
    $used = $info.Used
    if ($item.OnPhone) {   # the old copy is removed first, so it doesn't count against the cap
        $old = @(Get-TargetItems | Where-Object { $_.PhoneDir -eq $item.PhoneDir }) | Select-Object -First 1
        if ($old) { $used = [math]::Max(0, $used - $old.Bytes) }
    }
    if ($item.Kind -ne 'YouTube') { Initialize-Tmdb }
    $sent = Send-Items @($item) @{ Used = $used; Free = $info.Free; Dirs = $info.Dirs }
    if ($sent -gt 0) {
        Write-LastSync
        Write-Good '  Sent again. Open Watch on the phone; it shows "Updating library..." and then the title.'
    }
}

function Main {
    Write-Title "Watch - Why won't it play?"
    if (-not (Initialize-Ffmpeg 'Watch-Why-Wont-It-Play.cmd')) { return }
    [void](New-Item -ItemType Directory -Path $WorkDir -Force)
    $haveTarget = Initialize-Target
    if (-not $haveTarget) { Write-Note '  No phone: only the copies on this PC are checked; nothing is sent.' }
    Write-Step "Reading $($SourceRoots -join ', ') (read only)"
    $items = @(Get-LibraryAndYouTube)                # the same lists as Watch-Phone-Sync options 1 and 7
    if ($items.Count -eq 0) { Write-Warn2 '  No titles found.'; return }
    Set-ShrunkSizes $items                           # "(shrunk copy)" on titles with one in the staging folder
    $info = @{ Used = 0.0; Free = $null; Dirs = @{} }
    if ($haveTarget) {
        $info = Get-TargetInfo
        foreach ($it in $items) { $it.OnPhone = $info.Dirs.ContainsKey($it.PhoneDir) }
    }
    Write-Note '  Type words to search (e.g. "iron man 2008" or "kingdom"), then the number of the title.'
    $picked = @(Select-Titles $items $info "Pick the title that won't play" $false)
    if ($picked.Count -eq 0) { Write-Host '  Nothing picked. Nothing was changed.'; return }
    foreach ($item in $picked) {
        try { Invoke-Why $item $haveTarget $info }
        catch { Write-Bad "  $($_.Exception.Message)" }
    }
    if ($haveTarget -and -not $DryRoot) { [void](Invoke-Phone ("rm -rf " + (Q $PhoneTmp))) }
}

$logFile = Start-WatchLog 'why'
try {
    Main
} catch {
    Write-Bad "  Something went wrong: $($_.Exception.Message)"
    Write-Note $_.ScriptStackTrace
    exit 1
} finally {
    if (Test-Path -LiteralPath $WorkDir) { Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue }
    try { Stop-Transcript | Out-Null } catch {}
    Write-Note "  Log: $logFile"
}
#endregion
