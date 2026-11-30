#===========================================================================
#  Watch - Encoder Test (PC side, read only)
#  Answers: can this PC's graphics chip convert video (hardware encoder), and how
#  much faster is it than the processor (libx264)? It shows the graphics chip and its
#  driver, runs the 1-second hardware test Watch-Phone-Sync uses, then converts a
#  20-second test picture made by ffmpeg itself with both and compares time, size,
#  picture quality (SSIM) and the Watch-safe check.
#  Everything happens in %TEMP%\watch-enctest-* (deleted at the end). No source folder
#  is read or changed. Nothing is sent to the phone.
#  Saves the result to logs\encoder-test.txt (WATCH_REPORT_DIR overrides).
#===========================================================================
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$OutputEncoding = [Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'WatchCommon.ps1')

$script:Lines = @()
function Say([string]$text, [string]$kind = 'plain') {
    $script:Lines += $text
    switch ($kind) {
        'good' { Write-Good $text } 'warn' { Write-Warn2 $text } 'bad' { Write-Bad $text }
        'note' { Write-Note $text } default { Write-Host $text }
    }
}

# Plain words for a Device Manager error code.
function Get-DeviceCodeText([int]$code) {
    switch ($code) {
        0  { return 'working' }
        22 { return 'turned off in Device Manager (error 22)' }
        28 { return 'no driver installed (error 28)' }
        43 { return 'switched off by Windows because it reported a problem (error 43)' }
    }
    return "not working (Device Manager error $code)"
}

# Converts $clip with the given picture settings. Returns @{ Ok; Sec; Bytes; Ssim; Refusal; Err }.
function Measure-Encode([string]$clip, [string]$out, [string[]]$videoArgs, [double]$clipSec) {
    $a = @('-hide_banner', '-loglevel', 'error', '-y', '-i', $clip, '-map', '0:v:0', '-map', '0:a:0') +
        $videoArgs + @('-c:a', 'aac', '-b:a', '160k', '-movflags', '+faststart', $out)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try { $err = (& $script:Ffmpeg @a 2>&1 | ForEach-Object { "$_" }) -join ' '; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $old }
    $res = @{ Ok = $false; Sec = $watch.Elapsed.TotalSeconds; Bytes = 0; Ssim = $null; Refusal = $null; Err = $err }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $out)) { return $res }
    $res.Ok = $true
    $res.Bytes = (Get-Item -LiteralPath $out).Length
    $res.Refusal = Get-SendRefusal (Get-Probe $out) (Get-Mp4BoxOrder $out) '.mp4' $clipSec
    $ErrorActionPreference = 'Continue'
    try {
        $s = & $script:Ffmpeg -hide_banner -i $out -i $clip -lavfi '[0:v][1:v]ssim' -f null NUL 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match 'All:' }
        if ("$s" -match 'All:([0-9.]+)') { $res.Ssim = [double]$Matches[1] }
    } finally { $ErrorActionPreference = $old }
    return $res
}

function Main {
    Write-Title 'Watch - Encoder Test (read only, about 2 minutes)'
    if (-not (Initialize-Ffmpeg 'Watch-Encoder-Test.cmd')) { return }
    Say "Watch - Encoder Test, $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
    Say "ffmpeg: $(@(& $script:Ffmpeg -hide_banner -version)[0])" 'note'

    Write-Step 'Graphics chip'
    try {
        foreach ($g in @(Get-CimInstance Win32_VideoController -ErrorAction Stop)) {
            $kind = 'good'; if ([int]$g.ConfigManagerErrorCode -ne 0) { $kind = 'bad' }
            Say ("  {0}, driver {1}: {2}" -f $g.Name, $g.DriverVersion, (Get-DeviceCodeText ([int]$g.ConfigManagerErrorCode))) $kind
        }
    } catch { Say '  Could not read the graphics chip from Windows.' 'warn' }
    $cpu = $null; try { $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1 } catch {}
    if ($cpu) { Say ("  Processor: {0} ({1} cores / {2} threads)" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors) 'note' }

    Write-Step "Hardware encoder test ($HwEncoderName, 1 second)"
    $hwOn = $HwEncoder -ne 'off'
    $script:HwReady = $null
    $saved = $HwEncoder; $script:HwEncoder = 'auto'   # test it even when switched off for sending
    $ready = Test-HwEncoder
    $script:HwEncoder = $saved
    if ($ready) { Say "  Works: $HwEncoderName started." 'good' }
    else { Say "  Does not work: $($script:HwWhy)." 'bad' }
    if (-not $hwOn) { Say '  (Watch-Phone-Sync will not use it: WATCH_HW_ENCODER=off is set.)' 'note' }

    Write-Step 'Speed test on a 20-second 1080p test picture made by ffmpeg'
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "watch-enctest-$Stamp"
    [void](New-Item -ItemType Directory -Path $tmp -Force)
    try {
        $clip = Join-Path $tmp 'clip.mkv'
        & $script:Ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=1920x1080:rate=24' -f lavfi -i 'sine=frequency=440' -t 20 `
            -c:v libx264 -preset ultrafast -crf 14 -pix_fmt yuv420p -c:a ac3 -b:a 384k $clip
        if ($LASTEXITCODE -ne 0) { Say '  ffmpeg could not make the test picture.' 'bad'; return }
        $sw = Measure-Encode $clip (Join-Path $tmp 'x264.mp4') (Get-X264Args 'veryfast' 0) 20
        $results = @(@{ Name = 'Processor (libx264 veryfast, CRF 20)'; R = $sw })
        if ($ready) { $results += @{ Name = "Graphics chip ($HwEncoderName)"; R = (Measure-Encode $clip (Join-Path $tmp 'hw.mp4') (Get-HwVideoArgs 0) 20) } }
        foreach ($x in $results) {
            $r = $x.R
            if (-not $r.Ok) { Say ("  {0}: FAILED ({1})" -f $x.Name, $r.Err) 'bad'; continue }
            $safe = 'Watch-safe'; $kind = 'good'; if ($r.Refusal) { $safe = "NOT Watch-safe: $($r.Refusal)"; $kind = 'bad' }
            Say ("  {0}: {1:N1} s ({2:N2}x real time), {3}, SSIM {4}, {5}" -f $x.Name, $r.Sec, (20 / $r.Sec), (Format-Size $r.Bytes), $r.Ssim, $safe) $kind
        }
        Write-Step 'Result'
        if ($ready -and $results.Count -eq 2 -and $results[1].R.Ok -and $sw.Ok) {
            $hw = $results[1].R
            Say ('  The graphics chip is {0:N1} times as fast as the processor.' -f ($sw.Sec / $hw.Sec)) 'good'
            Say ('  Its file is {0:N0}% of the processor''s size.' -f (100.0 * $hw.Bytes / $sw.Bytes))
            if ($hw.Bytes -gt 1.5 * $sw.Bytes) { Say '  WARNING: the hardware file is clearly bigger (more than 1.5 times).' 'warn' }
            if ($hw.Ssim -and $sw.Ssim -and ($sw.Ssim - $hw.Ssim) -gt 0.01) { Say '  WARNING: the hardware picture is clearly worse (SSIM more than 0.01 lower).' 'warn' }
            if ($hw.Refusal) { Say '  Its file is not Watch-safe, so sending will always fall back to the processor.' 'warn' }
            elseif ($hwOn) { Say '  Watch-Phone-Sync uses the graphics chip first, with the processor as the fallback.' }
        } else {
            Say '  Watch-Phone-Sync uses the processor (libx264 veryfast). This is safe, just slower.'
            Say '  Note: this test picture is easy to convert; real films are slower (on this PC 0.8x to 1.4x real time, Sessions 12 and 16).' 'note'
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    $dir = $LogDir; if ($env:WATCH_REPORT_DIR) { $dir = $env:WATCH_REPORT_DIR }
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    $outFile = Join-Path $dir 'encoder-test.txt'
    Write-Utf8 $outFile ($script:Lines -join "`r`n")
    Write-Host ''
    Write-Note "  Saved: $outFile"
}

Main
