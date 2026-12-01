#===========================================================================
#  Tests for Session 16: the hardware (graphics chip) encoder and its libx264
#  fallback, end to end. Makes one small AVI in %TEMP%, sends it with
#  Watch-Phone-Sync in test mode (WATCH_DRY_RUN, no phone), and checks which
#  encoder made the file and that it passes the Watch-safe check.
#  The hook WATCH_TEST_HW stands in for the graphics chip, so every path is
#  tested on any PC. Also runs Watch-Encoder-Test.ps1 once.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-Encoder.ps1
#  Needs ffmpeg (skipped without it). About 1-2 minutes.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot
. (Join-Path $Scripts 'WatchSafe.ps1')
. (Join-Path $Scripts 'LibraryRules.ps1')

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}
function Find-Tool($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue; if ($c) { return $c.Source }
    $l = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"; if (Test-Path $l) { return $l }
    return $null
}
$ffmpeg = Find-Tool 'ffmpeg'; $ffprobe = Find-Tool 'ffprobe'
if (-not $ffmpeg -or -not $ffprobe) { Write-Host '  (ffmpeg not found: encoder tests skipped)' -ForegroundColor Yellow; exit 0 }

$names = 'WATCH_SOURCES', 'WATCH_DRY_RUN', 'WATCH_STAGING', 'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_BACKUP_DIR',
    'WATCH_ENCODER', 'WATCH_TEST_BREAK_FAST', 'WATCH_HW_ENCODER', 'WATCH_TEST_HW', 'WATCH_TMDB', 'WATCH_REPORT_DIR',
    'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_YT_LOOKUP'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-16-$PID"
try {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $null) }
    $movies = Join-Path $base 'src\Movies'
    [void](New-Item -ItemType Directory -Force -Path $movies)
    $avi = Join-Path $movies 'Gamma (2003).avi'
    & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=640x360:rate=5' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 65 `
        -c:v mpeg4 -q:v 10 -c:a libmp3lame -b:a 96k $avi
    if ($LASTEXITCODE -ne 0) { throw 'ffmpeg could not make the test AVI' }
    $srcMd5 = (Get-FileHash -LiteralPath $avi -Algorithm MD5).Hash
    $env:WATCH_SOURCES = $movies
    $env:WATCH_YOUTUBE = Join-Path $base 'no-youtube'; $env:WATCH_YT_SAVED = 'off'; $env:WATCH_YT_LOOKUP = 'off'  # Session 23: these tools read YouTube too; never the real D:\Youtube or Downloads
    $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'
    $env:WATCH_ENCODE_SPEED = '2.0'
    $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'
    $env:WATCH_TMDB = 'off'

    # x264 writes its settings into the file: ultrafast (the stand-in) = subme=0, veryfast = 2, medium = 7
    function Get-X264Subme([string]$path) {
        $m = [regex]::Match([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path)), 'subme=(\d+)')
        if ($m.Success) { return [int]$m.Groups[1].Value }; return -1
    }
    function Send-Gamma([string]$tag) {
        $env:WATCH_DRY_RUN = Join-Path $base "dry-$tag"; $env:WATCH_STAGING = Join-Path $base "stage-$tag"
        $ErrorActionPreference = 'Continue'
        $o = ("1`ngamma`n1`nD`n1`ny`nQ`n" | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
        $v = Join-Path $env:WATCH_DRY_RUN 'Watch\Movies\_Singles\Gamma (2003)\movie.mp4'
        $safe = $false; $sub = -1
        if (Test-Path $v) {
            $fp = (& $ffprobe -v error -print_format json -show_streams -show_format -i $v) -join "`n" | ConvertFrom-Json
            $safe = -not (Get-SendRefusal $fp (Get-Mp4BoxOrder $v) '.mp4' 65.0)
            $sub = Get-X264Subme $v
        }
        if (-not $safe) { Write-Host $o }
        return @{ Out = $o; Safe = $safe; Subme = $sub }
    }

    Write-Host 'Hardware step works (stand-in)'
    $env:WATCH_TEST_HW = 'ok'
    $h1 = Send-Gamma 'ok'
    Check 'hw ok: sent Watch-safe by the hardware step'  ($h1.Safe -and $h1.Subme -eq 0)
    Check 'hw ok: says it uses the graphics chip'        ($h1.Out -match 'Picture converter: the AMD graphics chip' -and $h1.Out -match 'Converted with the AMD graphics chip')
    Check 'hw ok: says the processor is the fallback'    ($h1.Out -match 'the processor takes over by itself')

    Write-Host 'Hardware step errors out'
    $env:WATCH_TEST_HW = 'fail'
    $h2 = Send-Gamma 'fail'
    Check 'hw error: falls back to libx264 veryfast'     ($h2.Safe -and $h2.Subme -eq 2)
    Check 'hw error: says so in plain words'             ($h2.Out -match "hardware converter didn't work" -and $h2.Out -match 'Trying again with the processor')

    Write-Host 'Hardware file fails the Watch-safe check (4:4:4 picture)'
    $env:WATCH_TEST_HW = 'unsafe'
    $h3 = Send-Gamma 'unsafe'
    Check 'hw not Watch-safe: refused, veryfast sent'    ($h3.Safe -and $h3.Subme -eq 2 -and $h3.Out -match 'not Watch-safe')

    Write-Host 'Hardware file far too big'
    $env:WATCH_TEST_HW = 'big'
    $h4 = Send-Gamma 'big'
    Check 'hw too big: refused, veryfast sent'           ($h4.Safe -and $h4.Subme -eq 2 -and $h4.Out -match 'more than 2 times')

    Write-Host 'No hardware encoder'
    $env:WATCH_TEST_HW = 'missing'
    $h5 = Send-Gamma 'missing'
    Check 'hw missing: veryfast, no failed try'          ($h5.Safe -and $h5.Subme -eq 2 -and $h5.Out -notmatch "hardware converter didn't work" -and $h5.Out -match "graphics chip's encoder is not used")

    Write-Host 'Turned off'
    $env:WATCH_TEST_HW = 'ok'; $env:WATCH_HW_ENCODER = 'off'
    $h6 = Send-Gamma 'off'
    Check 'WATCH_HW_ENCODER=off: hardware never tried'   ($h6.Safe -and $h6.Subme -eq 2 -and $h6.Out -match 'turned off')
    $env:WATCH_ENCODER = 'medium'; $env:WATCH_HW_ENCODER = $null
    $h7 = Send-Gamma 'medium'
    Check 'WATCH_ENCODER=medium: hardware never tried'   ($h7.Safe -and $h7.Subme -eq 7)
    $env:WATCH_ENCODER = $null

    Write-Host "This PC's real graphics chip (1-second test, no stand-in)"
    $env:WATCH_TEST_HW = $null
    $h8 = Send-Gamma 'real'
    Check 'real test: sent Watch-safe either way'        ($h8.Safe -and $h8.Out -match 'Picture converter:')
    Write-Host "  ($(([regex]::Match($h8.Out, "(Picture converter|The graphics chip's encoder)[^\r\n]*")).Value))"

    Write-Host 'Watch-Encoder-Test.cmd'
    $env:WATCH_REPORT_DIR = Join-Path $base 'report'
    $ErrorActionPreference = 'Continue'
    $et = (powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Encoder-Test.ps1') 2>&1 | Out-String)
    $ErrorActionPreference = 'Stop'
    $saved = Join-Path $env:WATCH_REPORT_DIR 'encoder-test.txt'
    Check 'encoder test: runs and saves its result'      ((Test-Path $saved) -and $et -match 'Hardware encoder test' -and $et -match 'Processor \(libx264 veryfast')
    Check 'encoder test: processor file is Watch-safe'   ($et -match 'Processor \(libx264 veryfast, CRF 20\): [^\r\n]*, Watch-safe')
    Check 'encoder test: temp folder removed'            (@(Get-ChildItem ([IO.Path]::GetTempPath()) -Directory -Filter 'watch-enctest-*' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-10) }).Count -eq 0)

    Check 'source file unchanged (MD5)'                  ((Get-FileHash -LiteralPath $avi -Algorithm MD5).Hash -eq $srcMd5)
} finally {
    foreach ($n in $old.Keys) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
