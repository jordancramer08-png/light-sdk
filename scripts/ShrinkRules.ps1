#===========================================================================
#  Rules for Watch-Shrink-Video (Session 22). Pure: numbers in, numbers out.
#  They never run ffmpeg and never touch files. Dot-sourced by WatchCommon.ps1.
#  Tests: scripts\tests\Test-ShrinkVideo.ps1
#
#  Size choices:
#    1080p / 720p = the bitrates of Watch-Phone-Sync's qualities ($Qualities)
#    480p         = about 900 kbit/s picture and 96 kbit/s sound
#    a size typed = target bytes / seconds, minus the sound, with 5% to spare
#  The bitrates are for 30 frames per second. A video that keeps 60 frames per
#  second gets twice the picture bitrate (the same sharpness per frame), so
#  "reduce 60 to 30" roughly halves the size.
#===========================================================================
$Shrink480 = @{ Height = 480; VideoK = 900; AudioK = 96 }
$ShrinkSizeAudioK  = 128      # sound bitrate for "a size I type"
$ShrinkMinVideoK   = 300      # a typed size that leaves less picture than this is refused
$ShrinkSizeMargin  = 0.95     # 5% safety margin under the typed size
$ShrinkAudioK51    = 384      # 5.1 sound stays 5.1 at this bitrate (same as Invoke-Fix)
$ShrinkMaxFps      = 30.5     # above this a video counts as "60 frames per second"
$ShrinkMinSaving   = 0.9      # a video that would not get at least 10% smaller is left alone

# "60000/1001" or "60/1" -> 59.94 / 60. 0 when it can't be read.
function ConvertFrom-FrameRate([string]$rate) {
    if ($rate -match '^\s*(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)\s*$') {
        $d = [double]$Matches[2]
        if ($d -le 0) { return 0.0 }
        return [double]$Matches[1] / $d
    }
    $v = 0.0
    if ([double]::TryParse($rate, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return 0.0
}

# The 60-to-30 rule. $rate = ffprobe's frame rate ("60/1", "60000/1001"); $halve = Jordan said Y.
# Returns @{ InFps; OutFps; Filter } where Filter is ffmpeg's fps= value ("30/1", "30000/1001"),
# or $null Filter when the frame rate stays as it is (Jordan said N, or 30 or less already).
# 60 -> 30, 59.94 -> 29.97, 50 -> 25, 120 -> 30.
function Get-ShrinkFps([string]$rate, [bool]$halve) {
    $in = ConvertFrom-FrameRate $rate
    $out = @{ InFps = $in; OutFps = $in; Filter = $null }
    if (-not $halve -or $in -le $ShrinkMaxFps) { return $out }
    $n = [int][math]::Ceiling($in / $ShrinkMaxFps)
    $num = 0; $den = 1
    if ($rate -match '^\s*(\d+)\s*/\s*(\d+)\s*$') { $num = [long]$Matches[1]; $den = [long]$Matches[2] * $n }
    else { $num = [long][math]::Round($in * 1000); $den = 1000 * $n }
    $g = Get-Gcd $num $den
    $out.OutFps = $in / $n
    $out.Filter = "$($num / $g)/$($den / $g)"
    return $out
}

# Greatest common divisor, to write 60/2 as 30/1 and 60000/2002 as 30000/1001.
function Get-Gcd([long]$a, [long]$b) {
    while ($b -ne 0) { $t = $a % $b; $a = $b; $b = $t }
    if ($a -eq 0) { return 1 }
    return $a
}

# Picture bitrate for 1080p / 720p / 480p at the frame rate it ends up with: the table's
# number up to 30 fps, twice that for 60 fps (never more than twice).
function Get-FpsVideoKbps([int]$baseK, [double]$outFps) {
    if ($outFps -le $ShrinkMaxFps) { return $baseK }
    return [int][math]::Round($baseK * [math]::Min(2.0, $outFps / 30.0))
}

# Sound bitrate of all the kept sound tracks together. $channels = channels of each track.
# 5.1 stays 5.1 (384 kbit/s); everything else is stereo or mono at $audioK.
function Get-ShrinkAudioKbps([int[]]$channels, [int]$audioK) {
    $t = 0
    foreach ($c in @($channels)) { if ($c -eq 6) { $t += $ShrinkAudioK51 } else { $t += $audioK } }
    return $t
}

# "A size I type": picture bitrate (kbit/s) that makes a video of $seconds about $targetBytes,
# after the sound ($audioKTotal) and a 5% margin. Returns @{ VideoK; Ok; MinBytes }.
# Ok is $false when the picture would be under 300 kbit/s; MinBytes = the smallest size that works.
function Get-SizeTargetKbps([double]$targetBytes, [double]$seconds, [int]$audioKTotal) {
    $r = @{ VideoK = 0; Ok = $false; MinBytes = 0.0 }
    if ($seconds -le 0) { return $r }
    $r.MinBytes = ($ShrinkMinVideoK + $audioKTotal) * 1000 / 8 * $seconds / $ShrinkSizeMargin
    $k = $targetBytes * $ShrinkSizeMargin * 8 / 1000 / $seconds - $audioKTotal
    $r.VideoK = [int][math]::Floor($k)
    $r.Ok = ($r.VideoK -ge $ShrinkMinVideoK)
    return $r
}

# Picture height for "a size I type": as sharp as the bitrate can carry.
function Get-HeightForKbps([int]$videoK) {
    if ($videoK -ge 2500) { return 1080 }
    if ($videoK -ge 1200) { return 720 }
    return 480
}

# Bytes a shrunk video will take: (picture + sound) x length.
function Get-ShrinkEstimate([double]$seconds, [int]$videoK, [int]$audioKTotal) {
    return ($videoK + $audioKTotal) * 1000 / 8 * $seconds
}

# "5", "5 GB", "5gb", "800 MB", "2,5" -> bytes. 0 when it isn't a size. No unit = GB.
function ConvertFrom-SizeText([string]$text) {
    $t = "$text".Trim().ToLowerInvariant().Replace(',', '.')
    if ($t -notmatch '^(\d+(?:\.\d+)?)\s*(gb|g|mb|m)?$') { return 0.0 }
    $n = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture)
    if ($Matches[2] -and $Matches[2].StartsWith('m')) { return $n * 1MB }
    return $n * 1GB
}

# The plan for one video. $choice = @{ Name ('1080p'/'720p'/'480p'/'size'); Height; VideoK; AudioK;
# TargetBytes }; $seconds = its length; $rate = frame rate text; $channels = its sound tracks'
# channels; $bytes = its size now; $halve = 60 -> 30.
# Returns @{ Ok; Why; Height; VideoK; AudioK (per track); AudioKTotal; Fps (Get-ShrinkFps); Estimate }.
function Get-ShrinkPlan($choice, [double]$seconds, [string]$rate, [int[]]$channels, [double]$bytes, [bool]$halve) {
    $p = @{ Ok = $false; Why = $null; Height = 0; VideoK = 0; AudioK = 0; AudioKTotal = 0; Fps = $null; Estimate = 0.0 }
    if ($seconds -le 0) { $p.Why = "its length can't be read (damaged or not finished downloading?)"; return $p }
    $p.Fps = Get-ShrinkFps $rate $halve
    if ($choice.Name -eq 'size') {
        $p.AudioK = $ShrinkSizeAudioK
        $p.AudioKTotal = Get-ShrinkAudioKbps $channels $p.AudioK
        $t = Get-SizeTargetKbps $choice.TargetBytes $seconds $p.AudioKTotal
        if (-not $t.Ok) {
            $p.Why = ("{0} is too small for a video this long (the picture would be under {1} kbit/s); it needs at least {2}" -f (Format-ShrinkSize $choice.TargetBytes), $ShrinkMinVideoK, (Format-ShrinkSize ([math]::Ceiling($t.MinBytes / 1MB) * 1MB)))
            return $p
        }
        $p.VideoK = $t.VideoK
        $p.Height = Get-HeightForKbps $t.VideoK
    } else {
        $p.AudioK = [int]$choice.AudioK
        $p.AudioKTotal = Get-ShrinkAudioKbps $channels $p.AudioK
        $p.VideoK = Get-FpsVideoKbps ([int]$choice.VideoK) $p.Fps.OutFps
        $p.Height = [int]$choice.Height
    }
    $p.Estimate = Get-ShrinkEstimate $seconds $p.VideoK $p.AudioKTotal
    if ($bytes -gt 0 -and $p.Estimate -gt $bytes * $ShrinkMinSaving) {
        $p.Why = 'it is already about this size or smaller, so shrinking would not save space'
        return $p
    }
    $p.Ok = $true
    return $p
}

# 5368709120 -> "5 GB", 3145728 -> "3 MB", 1.5GB -> "1.5 GB" (no thousands commas, so it reads back)
function Format-ShrinkSize([double]$bytes) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($bytes -ge 1GB) { return ([math]::Round($bytes / 1GB, 1)).ToString('0.#', $inv) + ' GB' }
    return ([math]::Round($bytes / 1MB, 1)).ToString('0.#', $inv) + ' MB'
}

# How the size choice is written in the .stage.json and on screen: "720p", "size 5.0 GB".
function Get-ShrinkChoiceText($choice) {
    if ($choice.Name -eq 'size') { return "size $(Format-ShrinkSize $choice.TargetBytes)" }
    return $choice.Name
}

# "23.9 GB -> 4.1 GB": the percent saved, 0-100 (0 when it got bigger).
function Get-PercentSaved([double]$before, [double]$after) {
    if ($before -le 0 -or $after -ge $before) { return 0 }
    return [int][math]::Round(100 * ($before - $after) / $before)
}
