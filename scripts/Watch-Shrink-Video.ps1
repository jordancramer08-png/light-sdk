#===========================================================================
#  Watch - Shrink Video (PC side, Session 22)
#  Makes a much smaller copy of any video BEFORE Watch-Phone-Sync sends it:
#  movies, TV episodes and YouTube videos from every library
#  (D:\Movies, D:\Marvel Entertainment, D:\TV, D:\Youtube and the YouTube
#  videos saved by hand in Downloads). No phone needed.
#
#  Two ways to start it:
#    Double-click: a list of every video, biggest first, with size, library
#                  and length. Pick by number, range or words.
#    Drag and drop one or more video files onto Watch-Shrink-Video.cmd:
#                  only those are shrunk, no list.
#
#  The copy goes into the staging folder (D:\Watch-Staging, or WATCH_STAGING)
#  in the same layout Watch-Phone-Sync's pre-convert uses, with
#  "madeBy": "shrink" in its .stage.json. Sync then sends it as a plain copy
#  at any quality, as long as the original's size and time are unchanged.
#
#  Nothing in the source folders is ever changed, and nothing is deleted:
#  only this tool's own half-made <name>.part work folder when a video fails,
#  and an older copy in the staging folder once its replacement is finished.
#  The rules (sizes, frame rate) are in ShrinkRules.ps1.
#
#  Long videos (Session 23): a copy longer than 5 hours, or with an MP4 index
#  over 20 MB, is split into parts of about 2 hours (video.part01.mp4 ...)
#  without re-encoding (WatchSafe.ps1 has the limits). A copy shrunk before
#  this, picked again with the same size, is only split (no re-shrinking).
#===========================================================================
param(
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Files
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$OutputEncoding = [Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'WatchCommon.ps1')     # library scan, menus, check, convert, staging

#---------------------------------------------------------------------------
# region  THE LIST  (one row per video file)
#---------------------------------------------------------------------------
$YouTubeLibrary = 'YouTube'

# One row of the list. $lf = one of Get-LibraryFiles' answers.
function New-ShrinkRow($lf, [string]$library, [string]$label) {
    $tag = Get-LibraryTag $library
    return [pscustomobject]@{
        Kind = $lf.Kind; Title = $label; Label = $label; Search = (Fold "$label $($lf.File.Name) $library $tag")
        Bytes = [double]$lf.File.Length; File = $lf.File; Item = $lf.Item; Base = $lf.Base; PhoneDir = $lf.Item.PhoneDir
        Library = $library; LibraryTag = $tag
        Duration = 0.0; Rate = ''; Channels = @(); Width = 0; Height = 0
        Selected = $false; OnPhone = $false
    }
}

# Every video Watch can send, as list rows. $library / $youtube: which places to read.
function Get-ShrinkRows([bool]$library = $true, [bool]$youtube = $true) {
    $rows = New-Object System.Collections.Generic.List[object]
    if ($library) {
        Write-Step "Reading $($SourceRoots -join ', ') (read only)"
        $items = @(Get-Library)
        foreach ($lf in @(Get-LibraryFiles $items)) { $rows.Add((New-ShrinkRow $lf ([string](Get-Prop $lf.Item 'Library')) $lf.Label)) }
    }
    if ($youtube) {
        Write-Step "Reading $(Get-YouTubePlacesText) (read only)"
        $yt = @(Get-YouTubeItems)
        foreach ($lf in @(Get-LibraryFiles $yt)) {
            $label = "$($lf.Item.Channel): $($lf.Item.Title)"
            if ($lf.Item.Info.Saved) { $label += '  (saved by hand)' }
            $rows.Add((New-ShrinkRow $lf $YouTubeLibrary $label))
        }
    }
    return $rows.ToArray()
}

# The picture and sound facts of each row (length, frame rate, sound channels, picture size),
# read with ffprobe (once per file; saved in private\probe-cache.tsv). Puts the length in front
# of the label and says when a shrunk copy is there already.
function Add-RowFacts($rows) {
    $rows = @($rows)
    $files = @($rows | ForEach-Object { $_.File })
    $todo = @($files | Where-Object { -not (Test-ProbeCached $_) }).Count
    if ($todo -gt 0) {
        Write-Note "  Reading the length of $todo video(s) (only this once; saved for next time)..."
        $script:ProbeDone = 0
        Invoke-ProbeMany $files { param($fi) $script:ProbeDone++; if ($script:ProbeDone % 50 -eq 0) { Write-Note ("  ...{0} of {1}" -f $script:ProbeDone, $todo) } }
    }
    foreach ($r in $rows) {
        $p = (Get-SourceProbe $r.File.FullName).Probe
        $d = Get-P (Get-P $p 'format') 'duration'
        if ($d) { $r.Duration = [double]$d }
        $st = Split-Streams $p
        if ($st.Videos.Count -gt 0) {
            $v = $st.Videos[0]
            $r.Rate = Get-FrameRateText $v
            $r.Width = [int](Get-P $v 'width'); $r.Height = [int](Get-P $v 'height')
        }
        $r.Channels = @($st.Audio | ForEach-Object { [int](Get-P $_ 'channels') })
        $len = '?'; if ($r.Duration -gt 0) { $len = Format-Duration $r.Duration }
        $r.Label = ('{0,-10}  {1}' -f $len, $r.Title)
        $c = Get-ShrunkCopy $r.File $r.PhoneDir $r.Base
        if ($c) { $r.Label += ('  (shrunk already: {0}, {1})' -f (Format-Size $c.Bytes), $c.Choice) }
    }
}

# The frame rate to go by: the nominal one, unless the average is clearly different (variable rate).
function Get-FrameRateText($v) {
    $nominal = [string](Get-P $v 'r_frame_rate')
    $avg = [string](Get-P $v 'avg_frame_rate')
    $n = ConvertFrom-FrameRate $nominal; $a = ConvertFrom-FrameRate $avg
    if ($a -gt 0 -and ($n -le 0 -or [math]::Abs($a - $n) / $n -gt 0.1)) { return $avg }
    return $nominal
}

# Is $path inside $root?
function Test-Inside([string]$path, [string]$root) {
    if (-not $root) { return $false }
    $r = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
    return ([IO.Path]::GetFullPath($path)).StartsWith($r, [StringComparison]::OrdinalIgnoreCase)
}

# Drag and drop: the rows for the dropped files. Says in plain words why a file is left out.
function Get-DroppedRows([string[]]$paths) {
    $want = New-Object System.Collections.Generic.List[string]
    $ytPlaces = @($YouTubeRoot) + @($YouTubeSavedPlaces | ForEach-Object { $_.Folder })
    $needLib = $false; $needYt = $false
    foreach ($p in @($paths | Where-Object { $_ })) {
        $p = $p.Trim().Trim('"')
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Write-Bad "  Can't find this file: $p"; continue }
        $full = [IO.Path]::GetFullPath($p)
        if ($VideoExts -notcontains [IO.Path]::GetExtension($full).ToLowerInvariant()) { Write-Bad "  Not a video file, left out: $full"; continue }
        $inLib = @($SourceRoots | Where-Object { Test-Inside $full $_ }).Count -gt 0
        $inYt = @($ytPlaces | Where-Object { Test-Inside $full $_ }).Count -gt 0
        if (-not $inLib -and -not $inYt) {
            Write-Bad "  Left out: $full"
            Write-Bad "    It is not in $($SourceRoots -join ', ') or $(Get-YouTubePlacesText),"
            Write-Bad '    so Watch-Phone-Sync would never send it. Move it into one of them first.'
            continue
        }
        if ($inLib) { $needLib = $true } else { $needYt = $true }
        $want.Add($full)
    }
    if ($want.Count -eq 0) { return @() }
    $all = @(Get-ShrinkRows $needLib $needYt)
    $rows = @()
    foreach ($full in $want) {
        $row = @($all | Where-Object { $_.File.FullName -ieq $full }) | Select-Object -First 1
        if ($row) { $rows += $row; continue }
        Write-Bad "  Left out: $full"
        Write-Bad '    Watch-Phone-Sync cannot send it yet (for a YouTube video: details are missing;'
        Write-Bad '    Watch-YouTube-Check.cmd shows which).'
    }
    return $rows
}
#endregion

#---------------------------------------------------------------------------
# region  QUESTIONS
#---------------------------------------------------------------------------
function Get-GbPerHour($q) { return ($q.VideoK + $q.AudioK) * 1000 / 8 * 3600 / 1GB }

# The one size question for the whole batch. Returns @{ Name; Height; VideoK; AudioK; TargetBytes }.
function Read-ShrinkChoice($rows) {
    $c1 = $Qualities['1080p']; $c2 = $Qualities['720p']; $c3 = $Shrink480
    Write-Title 'How small? (one choice for all the picked videos)'
    Write-Host ('  1  1080p small       about {0:N1} Mbps, roughly {1:N1} GB per hour' -f (($c1.VideoK + $c1.AudioK) / 1000), (Get-GbPerHour $c1))
    Write-Host ('  2  720p small        about {0:N1} Mbps, roughly {1:N1} GB per hour' -f (($c2.VideoK + $c2.AudioK) / 1000), (Get-GbPerHour $c2))
    Write-Host ('  3  480p very small   about {0:N1} Mbps, roughly {1:N1} GB per hour' -f (($c3.VideoK + $c3.AudioK) / 1000), (Get-GbPerHour $c3))
    Write-Host '  4  A size I type     for example 5 GB per video'
    Write-Note '  (These sizes are for 30 frames per second; a video kept at 60 is about twice as big.)'
    while ($true) {
        $a = Read-Host '  Choose 1, 2, 3 or 4'
        if ($null -eq $a) { return $null }
        switch ($a.Trim()) {
            '1' { return @{ Name = '1080p'; Height = $c1.Height; VideoK = $c1.VideoK; AudioK = $c1.AudioK } }
            '2' { return @{ Name = '720p'; Height = $c2.Height; VideoK = $c2.VideoK; AudioK = $c2.AudioK } }
            '3' { return @{ Name = '480p'; Height = $c3.Height; VideoK = $c3.VideoK; AudioK = $c3.AudioK } }
            '4' { $s = Read-SizeTarget $rows; if ($s) { return $s } }
        }
    }
}

# "A size I type": asks until the size works for every picked video. $null = go back.
function Read-SizeTarget($rows) {
    while ($true) {
        $t = Read-Host '  Size per video, for example 5 GB or 800 MB (Enter = go back)'
        if ($null -eq $t -or $t.Trim() -eq '') { return $null }
        $bytes = ConvertFrom-SizeText $t
        if ($bytes -le 0) { Write-Warn2 '  Type a number, for example 5 or 5 GB or 800 MB.'; continue }
        $tooSmall = @()
        foreach ($r in @($rows | Where-Object { $_.Duration -gt 0 })) {
            $fit = Get-SizeTargetKbps $bytes $r.Duration (Get-ShrinkAudioKbps $r.Channels $ShrinkSizeAudioK)
            if (-not $fit.Ok) { $tooSmall += [pscustomobject]@{ Row = $r; Min = $fit.MinBytes } }
        }
        if ($tooSmall.Count -eq 0) { return @{ Name = 'size'; TargetBytes = $bytes } }
        Write-Bad ("  {0} is too small: the picture would be under {1} kbit/s (too blurry to watch) for:" -f (Format-ShrinkSize $bytes), $ShrinkMinVideoK)
        foreach ($x in $tooSmall) {
            Write-Bad ("    {0} ({1} long) - needs at least {2}" -f $x.Row.Title, (Format-Duration $x.Row.Duration), (Format-ShrinkSize ([math]::Ceiling($x.Min / 1MB) * 1MB)))
        }
        Write-Warn2 '  Type a bigger size.'
    }
}

# "Reduce 60 frames per second to 30?" Asked only when a picked video is above 30.
function Read-HalveFps($rows) {
    $fast = @($rows | Where-Object { (ConvertFrom-FrameRate $_.Rate) -gt $ShrinkMaxFps })
    if ($fast.Count -eq 0) {
        Write-Note '  None of them is 60 frames per second, so the frame rate stays as it is.'
        return $false
    }
    Write-Host ''
    Write-Host ("  {0} of the {1} picked video(s) at 60 frames per second (smooth, but twice the pictures to store)." -f $fast.Count, @($rows).Count)
    $a = Read-Host '  Reduce 60 frames per second to 30? (Y/N, Y recommended; Enter = Y)'
    if ($null -eq $a) { return $true }
    return -not ($a -match '^\s*n')
}
#endregion

#---------------------------------------------------------------------------
# region  SHRINK ONE FILE
#---------------------------------------------------------------------------

# The YouTube picture as thumb.jpg in $work (converted when it isn't a JPEG). $null when none.
function Save-StageThumb($info, [string]$work) {
    $src = $info.Thumbnail
    if (-not $src -or -not (Test-Path -LiteralPath $src)) { return $null }
    $dest = Join-Path $work 'thumb.jpg'
    Assert-SafeTarget $dest
    $ext = [IO.Path]::GetExtension($src).ToLowerInvariant()
    if ($ext -eq '.jpg' -or $ext -eq '.jpeg') { Copy-Item -LiteralPath $src -Destination $dest -Force }
    else { Invoke-FfmpegQuiet @('-hide_banner', '-loglevel', 'error', '-y', '-i', $src, '-frames:v', '1', '-q:v', '3', $dest) }
    if (Test-NonEmpty $dest) { return 'thumb.jpg' }
    return $null
}

# Shrinks one video into the staging folder: work in <name>.part\, checked Watch-safe,
# moved in, then <name>.stage.json written last. Returns the new size (video + captions).
# A copy already there stays usable until the new one is finished.
function Invoke-ShrinkFile($row, $plan, [string]$choiceText) {
    $file = $row.File; $base = $row.Base
    $r = Test-Media $file.FullName 'Original'
    if ($r.CantFix) { throw $r.CantFix }
    $dir = Get-StageDir $row.PhoneDir
    Assert-SafeTarget $dir
    $work = Join-Path $dir "$base.part"
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }   # left over from a stop
    [void](New-Item -ItemType Directory -Path $work -Force)
    try {
        $r.Shrink = $true; $r.EncodeVideo = $true; $r.MaxHeight = $plan.Height
        Set-ItemProp $r 'TargetVideoK' $plan.VideoK
        Set-ItemProp $r 'TargetAudioK' $plan.AudioK
        Set-ItemProp $r 'FpsFilter' $plan.Fps.Filter
        foreach ($n in $r.Notes) { Write-Note "  Note: $n" }
        $poster = $null
        if ($r.Cover -and (Save-Cover $r (Join-Path $work "$base.poster.jpg"))) { $poster = "$base.poster.jpg" }
        # Captions: the ones inside the file; for YouTube, else the cleaned ones next to it (same rule as sending)
        $subs = @()
        if ($r.Subs.Count -gt 0) { $subs = @(Save-Subtitles $r $work $base) }
        elseif ($row.Kind -eq 'YouTube') {
            foreach ($s in @($row.Item.Info.Subs)) {
                $sp = Join-Path $work $s.Name
                Write-Utf8 $sp $s.Text
                $subs += Get-Item -LiteralPath $sp
            }
        }
        $extra = [ordered]@{ madeBy = 'shrink'; shrinkChoice = $choiceText
            frameRate = [math]::Round($plan.Fps.OutFps, 3); videoKbps = $plan.VideoK; audioKbps = $plan.AudioK; height = $plan.Height }
        if ($row.Kind -eq 'YouTube') {
            $extra['thumb'] = Save-StageThumb $row.Item.Info $work
            $extra['description'] = $null
            if ($row.Item.Info.Description) {
                Write-Utf8 (Join-Path $work 'video.description.txt') $row.Item.Info.Description
                $extra['description'] = 'video.description.txt'
            }
        }
        $out = Invoke-FixWithFallback $r 'Shrink' $work $base
        # Too long for the phone in one piece: split into parts of about 2 hours (Session 23)
        $parts = Complete-WatchSafe $out $r $work $base (Get-RowChapters $row) $true
        $vb = Complete-StageFile $file $dir $work $base 'Shrink' $subs $poster $extra $parts
    } catch {
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }
    $bytes = $vb; foreach ($s in $subs) { $bytes += $s.Length }
    return $bytes
}

# Chapter starts (seconds) to cut at: a YouTube video's chapters; $null = the file's own.
function Get-RowChapters($row) { return (Get-ItemChapters $row.Item) }

# How many parts a shrunk copy in one file needs (0 = it is fine in one piece).
function Get-CopySplitParts($have) {
    if (-not $have -or $have.Parts) { return 0 }
    $p = Get-Probe $have.Video
    $dur = 0.0; if ($p) { $dur = [double](Get-Prop $p.format 'duration') }
    $ix = Get-Mp4IndexBytes $have.Video
    if (-not (Test-NeedsSplit $dur $ix)) { return 0 }
    return (Get-PartCount $dur $ix)
}

# A shrunk copy made before long videos were split (Session 23): cut it into parts in the
# staging folder now (stream copy, no re-encoding; a few minutes for a big one).
# Returns the size of the parts together.
function Split-ShrunkCopy($row, $have) {
    $dir = Get-StageDir $row.PhoneDir
    Assert-SafeTarget $dir
    $work = Join-Path $dir "$($row.Base).part"
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    [void](New-Item -ItemType Directory -Path $work -Force)
    try {
        $r = Test-Media $row.File.FullName 'Original'       # the original's length, for the check
        $parts = Complete-WatchSafe $have.Video $r $work $row.Base (Get-RowChapters $row) $false
        $m = $have.Manifest
        $base = @('schema', 'source', 'sourceBytes', 'sourceTicks', 'quality', 'video', 'videoBytes', 'subs', 'poster', 'stagedAt', 'parts')
        $extra = [ordered]@{}
        foreach ($pr in $m.PSObject.Properties) { if ($base -notcontains $pr.Name) { $extra[$pr.Name] = $pr.Value } }
        $poster = $null; if (Get-P $m 'poster') { $poster = [string]$m.poster }
        $vb = Complete-StageFile $row.File $dir $work $row.Base ([string]$m.quality) @($have.Subs) $poster $extra $parts
    } catch {
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }
    return $vb
}

# An error in plain words.
function Get-PlainError([string]$msg) {
    if ($msg.StartsWith('NOT SENT - ')) { return 'the finished copy failed the last check: ' + $msg.Substring(11) }
    return $msg
}
#endregion

#---------------------------------------------------------------------------
# region  MAIN
#---------------------------------------------------------------------------
function Write-WhatItDoes {
    Write-Note '  Makes a much smaller copy of a video for the phone. The original is never changed.'
    Write-Note "  The copy goes to $StageRoot; Watch-Phone-Sync then sends that copy instead."
}

# Free space on the staging folder's drive, or $null when the drive is not there.
function Get-StageFree {
    $drive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($StageRoot))
    try { return @{ Drive = $drive; Free = [double](New-Object IO.DriveInfo $drive).AvailableFreeSpace } }
    catch { return @{ Drive = $drive; Free = $null } }
}

function Main {
    Write-Title 'Watch - Shrink Video'
    Write-WhatItDoes
    if (-not (Initialize-Ffmpeg 'Watch-Shrink-Video.cmd')) { return }

    # 1. Which videos
    $dropped = @($Files | Where-Object { $_ -and $_.Trim() })
    if ($dropped.Count -gt 0) {
        Write-Step "Shrinking the $($dropped.Count) file(s) dropped on Watch-Shrink-Video.cmd"
        $picked = @(Get-DroppedRows $dropped)
        if ($picked.Count -eq 0) { Write-Host '  Nothing to shrink. Nothing was changed.'; return }
        Add-RowFacts $picked
        foreach ($p in $picked) { Write-Host ('  {0,9}  {1}' -f (Format-Size $p.Bytes), $p.Label) }
    } else {
        $rows = @(Get-ShrinkRows)
        if ($rows.Count -eq 0) { Write-Warn2 '  No videos found.'; return }
        Write-Step 'Reading how long each video is'
        Add-RowFacts $rows
        $rows = @($rows | Sort-Object Bytes -Descending)          # biggest first
        $rows = @(Select-Library $rows)
        $picked = @(Select-Titles $rows @{ Used = 0.0; Free = $null } 'Pick videos to shrink (biggest first)' $false $true)
        if ($picked.Count -eq 0) { Write-Host '  Nothing picked. Nothing was changed.'; return }
    }

    # 2. How small, and 60 -> 30
    $choice = Read-ShrinkChoice $picked
    if (-not $choice) { Write-Host '  Nothing was changed.'; return }
    $choiceText = Get-ShrinkChoiceText $choice
    $halve = Read-HalveFps $picked

    # 3. The plan: size of each, total, room on the drive, time
    Write-Title "Plan: $choiceText$(if ($halve) { ', 60 -> 30 frames per second' })"
    $todo = @(); $need = 0.0; $before = 0.0; $secs = 0.0
    $speed = Get-EncodeSpeed; if (-not $speed) { $speed = $DefaultSecPerSec1080 }
    foreach ($row in $picked) {
        $plan = Get-ShrinkPlan $choice $row.Duration $row.Rate $row.Channels $row.Bytes $halve
        if (-not $plan.Ok) { Write-Warn2 "  Left alone: $($row.Title) - $($plan.Why)."; continue }
        $have = Get-ShrunkCopy $row.File $row.PhoneDir $row.Base
        if ($have -and $have.Choice -eq $choiceText -and [double](Get-P $have.Manifest 'frameRate') -eq [math]::Round($plan.Fps.OutFps, 3)) {
            $nParts = Get-CopySplitParts $have
            if ($nParts -eq 0) {
                Write-Good ("  Already shrunk this way: {0} ({1}). Nothing to do." -f $row.Title, (Format-Size $have.Bytes))
                continue
            }
            # Shrunk before long videos were split: only the split is left to do
            $todo += [pscustomobject]@{ Row = $row; Plan = $plan; Work = 0.0; SplitOnly = $have }
            $need += $have.Bytes
            Write-Host ('  {0,9} -> {0,9}   {1}   [already shrunk; split into about {2} parts for the phone, no re-encoding]' -f (Format-Size $have.Bytes), $row.Title, $nParts)
            continue
        }
        $fit = Get-FitSize $row.Width $row.Height ([int]($plan.Height * 16 / 9)) $plan.Height
        $w = Get-WorkSeconds 'video' $row.Duration $row.Bytes $fit[0] $fit[1] $speed
        if ($plan.Fps.OutFps -gt $ShrinkMaxFps) { $w = $w * 2 }
        $todo += [pscustomobject]@{ Row = $row; Plan = $plan; Work = $w; SplitOnly = $null }
        $need += $plan.Estimate; $before += $row.Bytes; $secs += $w
        $how = "{0}p, {1:N0} kbit/s" -f $fit[1], ($plan.VideoK + $plan.AudioKTotal)
        if ($plan.Fps.Filter) { $how += ', 60 -> 30 fps' }
        $repl = ''; if ($have) { $repl = '  (replaces the shrunk copy there now)' }
        Write-Host ('  {0,9} -> about {1,9}   {2}   [{3}]{4}' -f (Format-Size $row.Bytes), (Format-Size $plan.Estimate), $row.Title, $how, $repl)
    }
    if ($todo.Count -eq 0) { Write-Host ''; Write-Host '  Nothing to shrink. Nothing was changed.'; return }
    Write-Host ''
    Write-Host ("  Total: {0} -> about {1} (saves about {2}, {3}%)." -f (Format-Size $before), (Format-Size $need), (Format-Size ($before - $need)), (Get-PercentSaved $before $need))
    Write-Host ("  Converting takes roughly {0} (a guess; this PC's real speed decides)." -f (Format-Duration $secs))
    $room = Get-StageFree
    if ($null -eq $room.Free) { Write-Bad "  The drive $($room.Drive) for $StageRoot is not there. Plug it in and try again. Nothing was changed."; return }
    Write-Note ("  Free space on {0} {1}" -f $room.Drive, (Format-Size $room.Free))
    if (-not (Test-FitsOnDisk $need $room.Free)) {
        Write-Bad ("  That will not fit: about {0} plus room to spare (10% and 5 GB) is needed, and {1} is free on {2}." -f (Format-Size $need), (Format-Size $room.Free), $room.Drive)
        Write-Bad '  Pick fewer videos or a smaller size. Nothing was changed.'
        return
    }
    if (-not (Test-Path -LiteralPath $StageRoot)) { Write-Note "  The folder $StageRoot will be made." }
    Write-Note '  Windows will not go to sleep while this runs (no power setting is changed).'
    Write-Note ("  A video longer than {0} (or with an index over {1}) is split into parts of about {2} for the phone." -f (Format-Hours $SafeMaxLengthSec), (Format-IndexSize $SafeMaxIndexBytes), (Format-Hours $PartTargetSec))
    if (-not (Read-YesNo "  Shrink $($todo.Count) video(s) now?")) { Write-Host '  Nothing was changed.'; return }

    # 4. Shrink, one at a time
    if (-not (Test-Path -LiteralPath $StageRoot)) { Assert-SafeTarget $StageRoot; [void](New-Item -ItemType Directory -Path $StageRoot -Force) }
    $results = @(); $failed = 0
    $all = [Diagnostics.Stopwatch]::StartNew()
    Set-KeepAwake $true
    try {
        for ($i = 0; $i -lt $todo.Count; $i++) {
            $t = $todo[$i]
            Write-Step ("{0} of {1}: {2}  ({3})" -f ($i + 1), $todo.Count, $t.Row.Title, (Format-Size $t.Row.Bytes))
            $watch = [Diagnostics.Stopwatch]::StartNew()
            try {
                if ($t.SplitOnly) { $after = Split-ShrunkCopy $t.Row $t.SplitOnly }
                else { $after = Invoke-ShrinkFile $t.Row $t.Plan $choiceText }
                $took = $watch.Elapsed.TotalSeconds
                $was = $t.Row.Bytes; if ($t.SplitOnly) { $was = $t.SplitOnly.Bytes }
                $results += [pscustomobject]@{ Title = $t.Row.Title; Before = $was; After = $after; Seconds = $took }
                if ($t.SplitOnly) { Write-Good ("  Done: split into parts ({0}), took {1}." -f (Format-Size $after), (Format-Duration $took)) }
                else { Write-Good ("  Done: {0} -> {1}, {2}% saved, took {3}." -f (Format-Size $t.Row.Bytes), (Format-Size $after), (Get-PercentSaved $t.Row.Bytes $after), (Format-Duration $took)) }
            } catch {
                $failed++
                Write-Bad "  Could not shrink this one: $(Get-PlainError $_.Exception.Message)"
                Write-Bad '  The original is untouched; the rest carry on.'
            }
        }
    } finally {
        Set-KeepAwake $false
    }

    # 5. Summary
    Write-Title 'Finished'
    $b = 0.0; $a = 0.0
    foreach ($x in $results) {
        Write-Host ('  {0,9} -> {1,9}  {2,3}% saved  {3,-10}  {4}' -f (Format-Size $x.Before), (Format-Size $x.After), (Get-PercentSaved $x.Before $x.After), (Format-Duration $x.Seconds), $x.Title)
        $b += $x.Before; $a += $x.After
    }
    Write-Host ''
    if ($results.Count -gt 0) {
        Write-Good ("  Total saved: {0} ({1} -> {2}, {3}%), {4} video(s) in {5}." -f (Format-Size ($b - $a)), (Format-Size $b), (Format-Size $a), (Get-PercentSaved $b $a), $results.Count, (Format-Duration $all.Elapsed.TotalSeconds))
    }
    if ($failed -gt 0) { Write-Bad "  $failed video(s) could not be shrunk (the reason is above each one)." }
    Write-Note '  Windows can sleep again as usual.'
    if ($results.Count -gt 0) {
        Write-Host ''
        Write-Host '  Now double-click Watch-Phone-Sync.cmd and send it as usual.' -ForegroundColor Cyan
        Write-Note '  (The send list shows the smaller size and says "shrunk copy". Any quality you pick there sends this copy.)'
    }
}

$logFile = Start-WatchLog 'shrink'
try {
    Main
} catch {
    Write-Bad "  Something went wrong: $($_.Exception.Message)"
    Write-Note $_.ScriptStackTrace
    exit 1
} finally {
    try { Stop-Transcript | Out-Null } catch {}
    Write-Note "  Log: $logFile"
}
#endregion
