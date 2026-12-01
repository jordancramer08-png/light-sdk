#===========================================================================
#  Watch-safe rules (CLAUDE.md section 8). Dot-sourced by Watch-Phone-Sync.ps1
#  and by scripts\tests\Test-WatchSafe.ps1. Pure rules: they look at ffprobe's
#  answer (as an object) and never run ffmpeg or touch the phone.
#
#  Watch-safe = MP4 with the index (moov) before the data (mdat), exactly one
#  picture track: H.264 8-bit 4:2:0 at most 1920x1080, every sound track AAC
#  with at most 6 channels (stereo or 5.1), nothing else inside (no cover
#  picture, no subtitles, no data/chapter tracks). Subtitles go next to the
#  video as .srt files.
#
#  Length limits (Session 23): the phone's player reads a video's whole MP4
#  index (moov) into memory before it plays. A 16-hour video with a 75.6 MB
#  index showed "Can't play this file"; a 4.8-hour one with a 16.5 MB index
#  plays. A video longer than 5 hours, or with an index over 20 MB, is split
#  into parts of about 2 hours (no re-encoding), each with its own index.
#===========================================================================

$SafeMaxWidth    = 1920
$SafeMaxHeight   = 1080
$SafeMaxChannels = 6           # the phone's AAC decoder plays 5.1 (max-channel-count 6)
$SafeMaxLevel    = 51          # H.264 level 5.1 (phone decoder: High@5)
$SafeProfiles    = @('Baseline', 'Constrained Baseline', 'Main', 'High')
$SafeAudioProfiles = @('LC', 'HE-AAC', 'HE-AACv2')
$TextSubCodecs   = @('subrip', 'ass', 'ssa', 'mov_text', 'webvtt', 'text')
$CoverCodecList  = @('mjpeg', 'png', 'bmp', 'gif')
$DurationSlackSec = 1.0
$SafeMaxLengthSec  = 5 * 3600   # longer than this goes to the phone in parts
$SafeMaxIndexBytes = 20e6       # an MP4 index (moov) bigger than this (20 MB) goes in parts too
$PartTargetSec     = 2 * 3600   # parts are about this long
$ChapterSnapSec    = 15 * 60    # a cut moves to a chapter start this close to where it would be
$MinPartSec        = 10 * 60    # no part shorter than this
# For tests only: WATCH_SPLIT_LIMITS = "<max length s>,<part length s>[,<max index MB>[,<chapter window s>]]"
if ($env:WATCH_SPLIT_LIMITS) {
    $sl = @($env:WATCH_SPLIT_LIMITS -split ',' | ForEach-Object { [double]::Parse($_.Trim(), [Globalization.CultureInfo]::InvariantCulture) })
    $SafeMaxLengthSec = $sl[0]; $PartTargetSec = $sl[1]
    if ($sl.Count -gt 2) { $SafeMaxIndexBytes = $sl[2] * 1e6 }
    if ($sl.Count -gt 3) { $ChapterSnapSec = $sl[3] }
    $MinPartSec = [math]::Min($MinPartSec, $PartTargetSec / 4)
}

function Get-P($o, [string]$name) {
    if ($null -eq $o) { return $null }
    $p = $o.PSObject.Properties[$name]
    if ($p) { return $p.Value }
    return $null
}

function Test-CoverStream($s) {
    $disp = Get-P $s 'disposition'
    return ((Get-P $disp 'attached_pic') -eq 1) -or ($CoverCodecList -contains (Get-P $s 'codec_name'))
}

# The top-level MP4 boxes in order, each @{ Type; Size } (bytes). Empty when not an MP4.
function Get-Mp4Boxes([string]$path) {
    $list = New-Object System.Collections.Generic.List[object]
    $fs = [IO.File]::OpenRead($path)
    try {
        $buf = New-Object byte[] 16
        $pos = [long]0
        while ($pos + 8 -le $fs.Length -and $list.Count -lt 50) {
            [void]$fs.Seek($pos, 'Begin')
            if ($fs.Read($buf, 0, 16) -lt 8) { break }
            $size = [long](([uint32]$buf[0] -shl 24) -bor ([uint32]$buf[1] -shl 16) -bor ([uint32]$buf[2] -shl 8) -bor [uint32]$buf[3])
            $type = [Text.Encoding]::ASCII.GetString($buf, 4, 4)
            if ($type -notmatch '^[ -~]{4}$') { break }
            if ($size -eq 1) {
                $size = [long]0
                for ($i = 8; $i -lt 16; $i++) { $size = ($size -shl 8) -bor [long]$buf[$i] }
            } elseif ($size -eq 0) { $size = $fs.Length - $pos }
            if ($size -lt 8) { break }
            $list.Add([pscustomobject]@{ Type = $type; Size = [double]$size })
            $pos += $size
        }
    } finally { $fs.Dispose() }
    return ,$list.ToArray()
}

# Order of the top-level MP4 boxes, e.g. @('ftyp','moov','mdat'). Empty when not an MP4.
function Get-Mp4BoxOrder([string]$path) {
    $order = @(); foreach ($b in (Get-Mp4Boxes $path)) { $order += $b.Type }
    return ,$order
}

# Size of the MP4 index (the moov box) in bytes; 0 when the file has none (or isn't an MP4).
function Get-Mp4IndexBytes([string]$path) {
    if ([IO.Path]::GetExtension($path).ToLowerInvariant() -notin @('.mp4', '.m4v', '.mov')) { return 0.0 }
    foreach ($b in (Get-Mp4Boxes $path)) { if ($b.Type -eq 'moov') { return [double]$b.Size } }
    return 0.0
}

# $true when the MP4 index comes before the picture data (plays at once, seeks fast).
function Test-IndexAtFront([string[]]$boxes) {
    $m = [array]::IndexOf($boxes, 'moov'); $d = [array]::IndexOf($boxes, 'mdat')
    return ($m -ge 0 -and $d -ge 0 -and $m -lt $d)
}

# Is this picture track already fine for the phone? Returns a reason, or $null when it is.
function Get-VideoProblem($v) {
    $codec = [string](Get-P $v 'codec_name')
    if ($codec -ne 'h264') { return "$codec picture (Watch-safe is H.264)" }
    $pix = [string](Get-P $v 'pix_fmt')
    if ($pix -notin @('yuv420p', 'yuvj420p')) { return "H.264 $pix picture (the phone needs 8-bit 4:2:0)" }
    $prof = [string](Get-P $v 'profile')
    if ($prof -and $SafeProfiles -notcontains $prof) { return "H.264 $prof profile (the phone plays Baseline/Main/High)" }
    $lvl = Get-P $v 'level'
    if ($lvl -and [int]$lvl -gt $SafeMaxLevel) { return "H.264 level $([int]$lvl / 10) (the phone goes up to 5.1)" }
    $w = [int](Get-P $v 'width'); $h = [int](Get-P $v 'height')
    if ($w -gt $SafeMaxWidth -or $h -gt $SafeMaxHeight) { return "${w}x$h picture (bigger than 1080p)" }
    return $null
}

# Is this sound track already fine? Returns a reason, or $null.
function Get-AudioProblem($a) {
    $codec = [string](Get-P $a 'codec_name')
    if ($codec -ne 'aac') { return "$($codec.ToUpper()) sound (Watch-safe is AAC)" }
    $prof = [string](Get-P $a 'profile')
    if ($prof -and $SafeAudioProfiles -notcontains $prof) { return "AAC $prof sound (the phone's hardware plays LC/HE)" }
    $ch = [int](Get-P $a 'channels')
    if ($ch -gt $SafeMaxChannels) { return "$ch-channel sound (the phone plays up to 5.1)" }
    return $null
}

# Channels a converted sound track gets: stereo stays stereo, 5.1 stays 5.1, more is mixed to stereo.
function Get-SafeChannels([int]$channels) {
    if ($channels -ge 1 -and $channels -le $SafeMaxChannels) { if ($channels -eq 6) { return 6 } ; return [math]::Min($channels, 2) }
    return 2
}

# Splits ffprobe's streams. Returns @{ Videos; Covers; Audio; TextSubs; PictureSubs; Other }
function Split-Streams($probe) {
    $out = @{ Videos = @(); Covers = @(); Audio = @(); TextSubs = @(); PictureSubs = @(); Other = @() }
    foreach ($s in @(Get-P $probe 'streams')) {
        if ($null -eq $s) { continue }
        switch ([string](Get-P $s 'codec_type')) {
            'video'    { if (Test-CoverStream $s) { $out.Covers += $s } else { $out.Videos += $s } }
            'audio'    { $out.Audio += $s }
            'subtitle' { if ($TextSubCodecs -contains (Get-P $s 'codec_name')) { $out.TextSubs += $s } else { $out.PictureSubs += $s } }
            default    { $out.Other += $s }
        }
    }
    return $out
}

# Every reason a file is not Watch-safe (empty list = safe, copy untouched).
# $boxes = Get-Mp4BoxOrder of the file; $ext = its extension.
function Get-SafeProblems($probe, [string[]]$boxes, [string]$ext) {
    $list = @()
    $fmt = [string](Get-P (Get-P $probe 'format') 'format_name')
    if ($ext -ne '.mp4' -or $fmt -notmatch 'mp4') { $list += "$($ext.TrimStart('.').ToUpper()) file (Watch-safe is MP4)" }
    elseif (-not (Test-IndexAtFront $boxes)) { $list += 'MP4 index is at the end (slow to open and seek)' }
    $st = Split-Streams $probe
    if ($st.Videos.Count -eq 0) { $list += 'no picture track' }
    elseif ($st.Videos.Count -gt 1) { $list += "$($st.Videos.Count) picture tracks (Watch-safe has one)" }
    if ($st.Videos.Count -ge 1) { $vp = Get-VideoProblem $st.Videos[0]; if ($vp) { $list += $vp } }
    foreach ($a in $st.Audio) { $ap = Get-AudioProblem $a; if ($ap) { $list += $ap } }
    if ($st.Covers.Count -gt 0) { $list += 'cover picture stored as a video track' }
    if ($st.TextSubs.Count + $st.PictureSubs.Count -gt 0) { $list += 'subtitles inside the file (Watch-safe uses .srt next to it)' }
    if ($st.Other.Count -gt 0) { $list += 'extra data/chapter tracks inside the file' }
    return @($list | Select-Object -Unique)
}

# Final check of the file that is about to be sent. $origDuration = seconds of the original.
# $indexBytes = Get-Mp4IndexBytes of the file; -1 = don't check the length limits (a file that
# is about to be split). Returns the reason it must not be sent, or $null when it is fine.
function Get-SendRefusal($probe, [string[]]$boxes, [string]$ext, [double]$origDuration, [double]$indexBytes = -1) {
    if (-not $probe) { return "ffprobe can't read the finished file" }
    $st = Split-Streams $probe
    $videoCount = $st.Videos.Count + $st.Covers.Count
    if ($videoCount -ne 1) { return "it has $videoCount picture tracks; it must have exactly one" }
    $problems = @(Get-SafeProblems $probe $boxes $ext)
    if ($problems.Count -gt 0) { return "it is still not Watch-safe: $($problems -join '; ')" }
    $d = Get-P (Get-P $probe 'format') 'duration'
    if (-not $d) { return 'its length could not be read' }
    $diff = [math]::Abs([double]$d - $origDuration)
    if ($origDuration -gt 0 -and $diff -gt $DurationSlackSec) {
        return ("it is {0:N1} s long but the original is {1:N1} s (more than 1 s apart)" -f [double]$d, $origDuration)
    }
    if ($indexBytes -ge 0) {
        $big = Get-LengthProblem ([double]$d) $indexBytes
        if ($big) { return $big }
    }
    return $null
}

#---------------------------------------------------------------------------
# region  LENGTH LIMITS AND PARTS  (Session 23)
#---------------------------------------------------------------------------
# "16.0 hours" / "45 min" / "20 s"
function Format-Hours([double]$sec) {
    if ($sec -ge 3600) { return ('{0:N1} hours' -f ($sec / 3600)) }
    if ($sec -lt 120) { return ('{0:N0} s' -f $sec) }
    return ('{0:N0} min' -f ($sec / 60))
}

# "75.6 MB" (millions of bytes, as Windows' file details and MediaInfo show an index size)
function Format-IndexSize([double]$bytes) { return ('{0:N1} MB' -f ($bytes / 1e6)).Replace('.0 MB', ' MB') }

# Why a file is too big for the phone's player in one piece, or $null when it isn't.
# $indexBytes = size of its MP4 index (0 when unknown / not an MP4).
function Get-LengthProblem([double]$durationSec, [double]$indexBytes) {
    $why = @()
    if ($durationSec -gt $SafeMaxLengthSec) { $why += ("{0} long (the limit is {1})" -f (Format-Hours $durationSec), (Format-Hours $SafeMaxLengthSec)) }
    if ($indexBytes -gt $SafeMaxIndexBytes) { $why += ("its index is {0} (the limit is {1})" -f (Format-IndexSize $indexBytes), (Format-IndexSize $SafeMaxIndexBytes)) }
    if ($why.Count -eq 0) { return $null }
    return "too big for the phone's player in one piece: $($why -join ' and ')"
}

function Test-NeedsSplit([double]$durationSec, [double]$indexBytes) { return [bool](Get-LengthProblem $durationSec $indexBytes) }

# How many parts: about 2 hours each, and enough that each part's index is at most half the limit.
function Get-PartCount([double]$durationSec, [double]$indexBytes) {
    $n = [math]::Ceiling($durationSec / $PartTargetSec - 0.01)   # (a few ms over doesn't make one more part)
    if ($indexBytes -gt 0) { $n = [math]::Max($n, [math]::Ceiling($indexBytes / ($SafeMaxIndexBytes / 2))) }
    return [int][math]::Max(2, $n)
}

# Where to cut (seconds), before moving to a keyframe: evenly spaced, each moved to the nearest
# chapter start within $ChapterSnapSec. Every part stays at least $MinPartSec long.
# Returns @{ Sec; Chapter (true when it is a chapter start) } for each cut (count - 1 of them).
function Get-SplitTargets([double]$durationSec, [int]$count, $chapterStarts) {
    $chapters = @(@($chapterStarts) | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object -Unique)
    $cuts = @()
    $last = 0.0
    for ($k = 1; $k -lt $count; $k++) {
        $ideal = $durationSec * $k / $count
        $lo = $last + $MinPartSec; $hi = $durationSec - $MinPartSec
        $best = $null
        foreach ($c in $chapters) {
            if ($c -lt $lo -or $c -gt $hi -or [math]::Abs($c - $ideal) -gt $ChapterSnapSec) { continue }
            if ($null -eq $best -or [math]::Abs($c - $ideal) -lt [math]::Abs($best - $ideal)) { $best = $c }
        }
        if ($null -ne $best) { $cuts += [pscustomobject]@{ Sec = $best; Chapter = $true } }
        else { $cuts += [pscustomobject]@{ Sec = [math]::Min([math]::Max($ideal, $lo), $hi); Chapter = $false } }
        $last = $cuts[-1].Sec
    }
    return ,$cuts
}

# File name of part $n: video.part01.mp4, movie.part02.mp4, S01E01.part03.mp4
function Get-PartName([string]$baseName, [int]$n) { return ('{0}.part{1:D2}.mp4' -f $baseName, $n) }

# Final check of a video split into parts. $parts: @{ Name; Probe; Boxes; IndexBytes } in order.
# Each part must be Watch-safe with one picture track and within the limits; together they must be
# within 1 s of the original's length. Returns the reason, or $null when they are fine.
function Get-PartsRefusal($parts, [double]$origDuration) {
    $parts = @($parts)
    if ($parts.Count -lt 2) { return "splitting made $($parts.Count) part(s)" }
    $total = 0.0
    foreach ($p in $parts) {
        $why = Get-SendRefusal $p.Probe $p.Boxes '.mp4' 0 $p.IndexBytes
        if ($why) { return "$($p.Name): $why" }
        $total += [double](Get-P (Get-P $p.Probe 'format') 'duration')
    }
    if ($origDuration -gt 0 -and [math]::Abs($total - $origDuration) -gt $DurationSlackSec) {
        return ("the {0} parts together are {1:N1} s long but the original is {2:N1} s (more than 1 s apart)" -f $parts.Count, $total, $origDuration)
    }
    return $null
}
#endregion

# Language part of a sidecar name: "eng" -> "en", unknown -> "und".
function Get-SubLanguage($s) {
    $lang = [string](Get-P (Get-P $s 'tags') 'language')
    $map = @{ eng = 'en'; spa = 'es'; fre = 'fr'; fra = 'fr'; ger = 'de'; deu = 'de'; ita = 'it'; por = 'pt'; jpn = 'ja'; kor = 'ko'; chi = 'zh'; zho = 'zh'; rus = 'ru'; dut = 'nl'; nld = 'nl' }
    if (-not $lang) { return 'und' }
    $lang = $lang.ToLowerInvariant()
    if ($map.ContainsKey($lang)) { return $map[$lang] }
    return $lang
}

# Sidecar names for the text subtitle tracks: movie.en.srt, movie.en.2.srt, movie.und.srt ...
function Get-SubFileNames([string]$baseName, $textSubs) {
    $names = @(); $seen = @{}
    foreach ($s in @($textSubs)) {
        $lang = Get-SubLanguage $s
        if ($seen.ContainsKey($lang)) { $seen[$lang]++; $names += "$baseName.$lang.$($seen[$lang]).srt" }
        else { $seen[$lang] = 1; $names += "$baseName.$lang.srt" }
    }
    return ,$names
}
