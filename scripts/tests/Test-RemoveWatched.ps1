#===========================================================================
#  Test for Watch-Phone-Sync option 8 (Remove what I have watched), without a phone.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-RemoveWatched.ps1
#  Needs only PowerShell. Makes a fake phone folder in %TEMP% (WATCH_DRY_RUN), types the
#  menu answers into Watch-Phone-Sync and looks at what is left.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-rw-$PID"
$names = 'WATCH_DRY_RUN', 'WATCH_YOUTUBE', 'WATCH_SOURCES', 'WATCH_BACKUP_DIR', 'WATCH_STAGING', 'WATCH_YT_SAVED', 'WATCH_YT_LOOKUP'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
function Put([string]$root, [string]$rel) {
    $p = Join-Path $root $rel
    [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p))
    [IO.File]::WriteAllText($p, 'x')
}
function Run([string]$typed) {
    $ErrorActionPreference = 'Continue'
    return ($typed | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
}
try {
    $dry = Join-Path $base 'dry'; $w = Join-Path $dry 'Watch'
    $env:WATCH_DRY_RUN = $dry; $env:WATCH_YOUTUBE = Join-Path $base 'nothing'; $env:WATCH_SOURCES = Join-Path $base 'nothing'
    $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'; $env:WATCH_STAGING = Join-Path $base 'staging'
    $env:WATCH_YT_SAVED = 'off'; $env:WATCH_YT_LOOKUP = 'off'

    # --- no watched.json yet ---
    Put $w 'Movies\_Singles\Seen Film (2020)\movie.mp4'
    Write-Host 'No watched marks at all'
    $out0 = Run "8`nQ`n"
    Check 'says no watched titles are saved yet' ($out0 -match 'No watched titles are saved yet')
    Check 'nothing deleted'                      (Test-Path (Join-Path $w 'Movies\_Singles\Seen Film (2020)\movie.mp4'))

    # --- a fake phone ---
    Put $w 'Movies\_Singles\Unseen Film (2021)\movie.mp4'
    Put $w 'Movies\Saga\Saga Two (2019)\movie.mp4'
    Put $w 'TV\Show A\Season 01\S01E01.mp4'; Put $w 'TV\Show A\Season 01\S01E01.json'
    Put $w 'TV\Show A\Season 01\S01E02.mp4'; Put $w 'TV\Show A\Season 01\S01E02.en.srt'
    Put $w 'TV\Show B\Season 01\S01E01.mp4'
    Put $w 'TV\Show B\Season 01\S01E02.mp4'
    Put $w 'TV\Show C\Season 01\S01E01.mp4'; Put $w 'TV\Show C\Season 01\Bonus Clip.mp4'
    Put $w 'YouTube\Chan\2026-11-29 - Seen Vid (AAAAAAAAAAA)\video.mp4'
    Put $w 'YouTube\Chan\2026-11-28 - New Vid (BBBBBBBBBBB)\video.mp4'
    $state = Join-Path $w '.state'; [void](New-Item -ItemType Directory -Force -Path $state)
    $json = '{"_Singles/Seen Film (2020)":1700000000000,"Saga/Saga Two (2019)":1700000000001,' +
            '"Show A/S01E01":1700000000002,"Show A/S01E02":1700000000003,"Show B/S01E01":1700000000004,"Show C/S01E01":1700000000006,' +
            '"yt/AAAAAAAAAAA":1700000000005}'
    [IO.File]::WriteAllText((Join-Path $state 'watched.json'), $json)
    [IO.File]::WriteAllText((Join-Path $state 'positions.json'), '{}')

    Write-Host 'Remove watched: everything is ticked, Done, Yes'
    $out = Run "8`nD`ny`nQ`n"
    Check 'lists the watched film'            ($out -match 'Seen Film')
    Check 'lists the watched film in a saga'  ($out -match 'Saga Two')
    Check 'lists the fully watched season'    ($out -match 'Show A - Season 01')
    Check 'lists the watched YouTube video'   ($out -match 'Seen Vid')
    Check 'half-watched season is not listed' ($out -notmatch 'Show B - Season 01')
    Check 'season with an unclear video is not listed' ($out -notmatch 'Show C - Season 01')
    Check 'unwatched film is not listed'      ($out -notmatch 'Unseen Film')
    Check 'unwatched video is not listed'     ($out -notmatch 'New Vid')
    Check 'watched film is gone'              (-not (Test-Path (Join-Path $w 'Movies\_Singles\Seen Film (2020)')))
    Check 'watched saga film is gone'         (-not (Test-Path (Join-Path $w 'Movies\Saga\Saga Two (2019)')))
    Check 'empty saga folder is gone too'     (-not (Test-Path (Join-Path $w 'Movies\Saga')))
    Check 'watched season is gone'            (-not (Test-Path (Join-Path $w 'TV\Show A')))
    Check 'watched video is gone'             (-not (Test-Path (Join-Path $w 'YouTube\Chan\2026-11-29 - Seen Vid (AAAAAAAAAAA)')))
    Check 'unwatched film stays'              (Test-Path (Join-Path $w 'Movies\_Singles\Unseen Film (2021)\movie.mp4'))
    Check 'half-watched season stays'         (Test-Path (Join-Path $w 'TV\Show B\Season 01\S01E02.mp4'))
    Check 'season with an unclear video stays' (Test-Path (Join-Path $w 'TV\Show C\Season 01\Bonus Clip.mp4'))
    Check 'unwatched video stays'             (Test-Path (Join-Path $w 'YouTube\Chan\2026-11-28 - New Vid (BBBBBBBBBBB)\video.mp4'))
    Check 'watched marks are kept'            ((Get-Content -Raw (Join-Path $state 'watched.json')) -eq $json)
    Check 'positions file is kept'            ((Get-Content -Raw (Join-Path $state 'positions.json')) -eq '{}')

    Write-Host 'Run it again: nothing left to remove'
    $out2 = Run "8`nQ`n"
    Check 'second run: nothing fully watched' ($out2 -match 'Nothing on the phone is fully watched')

    Write-Host 'Say No at the question'
    Put $w 'Movies\_Singles\Seen Film (2020)\movie.mp4'
    $out3 = Run "8`nD`nn`nQ`n"
    Check 'No keeps the film'                 ((Test-Path (Join-Path $w 'Movies\_Singles\Seen Film (2020)\movie.mp4')) -and $out3 -match 'Nothing was changed')
}
finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
