#===========================================================================
#  Tests for Session 15: one collection in two orders (release and story).
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-CollectionOrder.ps1
#  Rule tests need only PowerShell (scripts\CollectionOrder.ps1 and the real
#  scripts\marvel-orders.txt). With ffmpeg it also makes a tiny fake Marvel folder in
#  %TEMP%, sends it with Watch-Phone-Sync in a dry run (WATCH_DRY_RUN, no phone, no
#  TMDB) and reads the json it writes. Never touches D:\.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot
. (Join-Path $Scripts 'WatchCommon.ps1')

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}
function Movie([string]$title, $year, [string]$source, [string]$root, $collection = $null, $number = $null) {
    [pscustomobject]@{ Kind = 'Movie'; Title = $title; Year = $year; Collection = $collection; Number = $number
        Source = $source; Root = $root; Label = $title; Search = '' }
}
function Season([string]$title, $year, [int]$season, [string]$source, [string]$root) {
    [pscustomobject]@{ Kind = 'Season'; Title = $title; Year = $year; Season = $season; Episodes = @(1, 2)
        Source = $source; Root = $root; Label = $title; Search = '' }
}

Write-Host 'Order file lines'
Check 'film line'                        ((Get-OrderLineKey 'Iron Man (2008)') -eq 'ironman|2008|0')
Check 'season line'                      ((Get-OrderLineKey 'Loki (2021) - Season 2') -eq 'loki|2021|2')
Check '& and "and" are the same'          ((Get-OrderLineKey 'Deadpool & Wolverine (2024)') -eq (Get-OrderKey 'Deadpool and Wolverine' 2024 0))
Check 'leading The does not matter'      ((Get-OrderLineKey 'The Guardians of the Galaxy Holiday Special (2022)') -eq (Get-OrderKey 'Guardians of the Galaxy Holiday Special' 2022 0))
Check 'punctuation does not matter'      ((Get-OrderLineKey 'Thunderbolts* (2025)') -eq (Get-OrderKey 'Thunderbolts' 2025 0))
Check 'colon vs no colon'                ((Get-OrderLineKey 'Spider-Man: Homecoming (2017)') -eq (Get-OrderKey 'Spider-Man Homecoming' 2017 0))
Check 'year matters'                     ((Get-OrderLineKey 'The Punisher (2004)') -ne (Get-OrderLineKey 'The Punisher (2017)'))
Check 'no year = not readable'           ($null -eq (Get-OrderLineKey 'Iron Man'))

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-co-$PID"
[void](New-Item -ItemType Directory -Force -Path $base)
$names = 'WATCH_SOURCES', 'WATCH_DRY_RUN', 'WATCH_ORDERS', 'WATCH_TMDB', 'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_STAGING', 'WATCH_BACKUP_DIR', 'WATCH_YOUTUBE', 'WATCH_REPORT_DIR', 'WATCH_YT_SAVED', 'WATCH_YT_LOOKUP'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
try {
    Write-Host 'Reading an order file'
    $f = Join-Path $base 'orders.txt'
    [IO.File]::WriteAllText($f, ("# note`n[Saga]`nfolders: Saga\*`nOrphan (2000)`nrelease:`nOne (2001)`nTwo (2002)`nShow (2003) - Season 1`n" +
        "One (2001)`nNo Year`nstory:`nShow (2003) - Season 1`nTwo (2002)`nOne (2001)`n[Empty]`n"))
    $orders = @(Read-OrderFile $f)
    Check 'two collections read'              ($orders.Count -eq 2 -and $orders[0].Name -eq 'Saga' -and $orders[1].Name -eq 'Empty')
    Check 'folders read'                      ($orders[0].Folders -contains 'Saga\*')
    Check 'release list in order'             (($orders[0].Release -join ',') -eq 'one|2001|0,two|2002|0,show|2003|1')
    Check 'story list in order'               (($orders[0].Story -join ',') -eq 'show|2003|1,two|2002|0,one|2001|0')
    Check 'problems: before release:, twice, no year' (@($orders[0].Problems).Count -eq 3)
    Check 'missing file = no collections'     (@(Read-OrderFile (Join-Path $base 'nope.txt')).Count -eq 0)

    Write-Host 'Numbering titles'
    $root = 'X:\Src'
    $items = @(
        (Movie 'One' 2001 'X:\Src\Saga\01 - One (2001)\One (2001).mp4' $root 'Saga' 1)
        (Movie 'Two' 2002 'X:\Src\Saga\02 - Two (2002)\Two (2002).mp4' $root 'Saga' 2)
        (Season 'Show' 2003 1 'X:\Src\Saga\Show (2003) - Season 1' $root)
        (Movie 'Extra' 1999 'X:\Src\Saga\Extra (1999)\Extra (1999).mp4' $root 'Saga' $null)
        (Movie 'Two' 2002 'X:\Src\Other\Numbered\03 - Two (2002).mp4' $root 'Numbered' 3)
        (Movie 'One' 2001 'X:\Src\One (2001).mp4' $root $null $null)
        (Movie 'Elsewhere' 2005 'X:\Src\Other\Elsewhere (2005).mp4' $root 'Other' $null)
    )
    $rep = @(Set-CollectionOrders $items $orders)
    Check 'film on both lists: release 1, story 3'  ($items[0].OrderCollection -eq 'Saga' -and $items[0].ReleaseNo -eq 1 -and $items[0].StoryNo -eq 3)
    Check 'season on both lists: release 3, story 1' ($items[2].ReleaseNo -eq 3 -and $items[2].StoryNo -eq 1)
    Check 'in the folder, on no list: after the list, no story number' ($items[3].ReleaseNo -eq 4 -and $null -eq $items[3].StoryNo)
    Check 'copy in another numbered collection stays there' ($null -eq (Get-Prop $items[4] 'OrderCollection'))
    Check 'single copy elsewhere joins by name'     ($items[5].OrderCollection -eq 'Saga' -and $items[5].ReleaseNo -eq 1)
    Check 'unrelated title untouched'               ($null -eq (Get-Prop $items[6] 'OrderCollection'))
    Check 'menu label shows both numbers'           ($items[1].Label -eq 'Two (2002)  [Saga #2, story #2]')
    Check 'season label says TV'                    ($items[2].Label -match '^Show - Season 1 \(2 episodes\)  \[TV, Saga #3, story #1\]$')
    Check 'not placed label'                        ($items[3].Label -match 'not in story order')
    Check 'report: placed count'                    ($rep[0].Placed -eq 4)
    Check 'report: Extra not placed, with the reason' (@($rep[0].NotPlaced).Count -eq 1 -and $rep[0].NotPlaced[0].Label -eq 'Extra (1999)' -and $rep[0].NotPlaced[0].Why -eq 'not on the release list or the story list')
    $lines = @(Format-OrderReport $rep)
    Check 'report text: one line per collection'    ($lines[0] -eq 'Saga: 4 placed in both orders, 1 not placed.' -and ($lines -match '^Empty: 0 placed').Count -eq 1)
    Check 'report text: problems listed'            (($lines -match 'Problem in the order file').Count -eq 3)

    Write-Host 'Json'
    $r = [pscustomobject]@{ AudioCodec = 'aac'; VideoCodec = 'h264'; Width = 1280; Height = 720; Duration = 600 }
    $mj = New-MovieJson $items[0] $r 'movie.mp4' $false 100 $null $false | ConvertFrom-Json
    Check 'movie.json: collection, release and story number' ($mj.collection -eq 'Saga' -and $mj.collectionNumber -eq 1 -and $mj.collectionNumberChrono -eq 3)
    $text = New-MovieJson $items[0] $r 'movie.mp4' $false 100 $null $false
    Check 'movie.json: story number right after release number' ($text.IndexOf('"collectionNumberChrono"') -gt $text.IndexOf('"collectionNumber"') -and $text.IndexOf('"collectionNumberChrono"') -lt $text.IndexOf('"overview"'))
    $nj = New-MovieJson $items[3] $r 'movie.mp4' $false 100 $null $false
    Check 'movie.json: not placed = story null'     ($nj -match '"collectionNumberChrono":\s+null' -and ($nj | ConvertFrom-Json).collectionNumber -eq 4)
    $plain = New-MovieJson $items[6] $r 'movie.mp4' $false 100 $null $false
    Check 'movie.json: other titles unchanged (no story field)' ($plain -notmatch 'Chrono' -and ($plain | ConvertFrom-Json).collection -eq 'Other')
    $ep = [pscustomobject]@{ Season = 1; Episode = 2; Title = 'Second' }
    $items[2] | Add-Member -NotePropertyName ShowName -NotePropertyValue 'Show (2003)'
    $ej = New-EpisodeJson $items[2] $ep $r 'S01E02.mp4' $null $null | ConvertFrom-Json
    Check 'episode json: collection and both numbers' ($ej.collection -eq 'Saga' -and $ej.collectionNumber -eq 3 -and $ej.collectionNumberChrono -eq 1 -and $ej.id -eq 'Show (2003)/S01E02')
    $plainShow = [pscustomobject]@{ Kind = 'Season'; ShowName = 'Bluey' }
    Check 'episode json: other shows unchanged'      ((New-EpisodeJson $plainShow $ep $r 'S01E02.mp4' $null $null) -notmatch 'collection')

    Write-Host 'The real scripts\marvel-orders.txt'
    $real = @(Read-OrderFile (Join-Path $Scripts 'marvel-orders.txt'))
    $mcu = $real | Where-Object { $_.Name -eq 'Marvel Cinematic Universe' } | Select-Object -First 1
    Check 'has the Marvel Cinematic Universe'         ($null -ne $mcu)
    Check 'no problems in the file'                   (@($mcu.Problems).Count -eq 0)
    Check 'release list is long (80+)'                ($mcu.Release.Count -ge 80)
    Check 'every story title is on the release list'  (@($mcu.Story | Where-Object { $mcu.Release -notcontains $_ }).Count -eq 0)
    Check 'story starts with Eyes of Wakanda, then The First Avenger' ($mcu.Story[0] -eq (Get-OrderKey 'Eyes of Wakanda' 2025 1) -and $mcu.Story[1] -eq (Get-OrderKey 'Captain America The First Avenger' 2011 0))
    Check 'release starts with Iron Man'              ($mcu.Release[0] -eq (Get-OrderKey 'Iron Man' 2008 0))
    Check 'Captain Marvel: release after Ant-Man and the Wasp, story before Iron Man' (
        $mcu.Release.IndexOf((Get-OrderKey 'Captain Marvel' 2019 0)) -gt $mcu.Release.IndexOf((Get-OrderKey 'Ant-Man and the Wasp' 2018 0)) -and
        $mcu.Story.IndexOf((Get-OrderKey 'Captain Marvel' 2019 0)) -lt $mcu.Story.IndexOf((Get-OrderKey 'Iron Man' 2008 0)))
    Check 'folders cover the Phase folders and Netflix'   ((@($mcu.Folders) -join ';') -match 'Phase' -and (@($mcu.Folders) -join ';') -match 'Netflix')

    # --- end to end, with ffmpeg ---------------------------------------------
    $ffmpeg = Find-Ffmpeg 'ffmpeg'
    if (-not $ffmpeg) { Write-Host '  (ffmpeg not found: send test skipped)' -ForegroundColor Yellow }
    else {
        Write-Host 'Send a fake Marvel folder (dry run, about 20 seconds)'
        $src = Join-Path $base 'Marvel Entertainment'; $dry = Join-Path $base 'dry'
        function Make([string]$path) {
            [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path))
            & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=640x360:rate=5' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 3 -c:v libx264 -preset ultrafast -crf 35 -pix_fmt yuv420p -c:a aac -b:a 96k -movflags +faststart $path
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg could not make $path" }
        }
        $p1 = Join-Path $src 'Marvel Cinematic Universe\Phase One (2008-2012)'
        Make (Join-Path $p1 '01 - Alpha Man (2008)\Alpha Man (2008).mp4')
        Make (Join-Path $p1 '02 - Beta Woman (2010)\Beta Woman (2010).mp4')
        Make (Join-Path $p1 '03 - Delta Extra (2012)\Delta Extra (2012).mp4')
        Make (Join-Path $src 'Marvel Cinematic Universe\Phase Four (2021-2022)\Series & Specials\01 - Gamma Show (2021) - Season 1\Gamma Show - S01E01 - Pilot.mp4')
        Make (Join-Path $src 'Non-MCU Films\Other Saga\01 - Epsilon (2001)\Epsilon (2001).mp4')
        $orderFile = Join-Path $base 'test-orders.txt'
        [IO.File]::WriteAllText($orderFile, ("[Marvel Cinematic Universe]`nfolders: Marvel Cinematic Universe\Phase *`nrelease:`nAlpha Man (2008)`nBeta Woman (2010)`nGamma Show (2021) - Season 1`n" +
            "story:`nGamma Show (2021) - Season 1`nBeta Woman (2010)`nAlpha Man (2008)`n"))
        function Get-Snapshot { @(Get-ChildItem -LiteralPath $src -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$((Get-FileHash -Algorithm MD5 -LiteralPath $_.FullName).Hash)" }) -join "`n" }
        $before = Get-Snapshot
        $env:WATCH_SOURCES = $src; $env:WATCH_DRY_RUN = $dry; $env:WATCH_ORDERS = $orderFile; $env:WATCH_TMDB = 'off'
        $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
        $env:WATCH_STAGING = Join-Path $base 'staging'; $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'; $env:WATCH_YOUTUBE = Join-Path $base 'no-youtube'
        $env:WATCH_REPORT_DIR = Join-Path $base 'report'; $env:WATCH_YT_SAVED = 'off'; $env:WATCH_YT_LOOKUP = 'off'
        $ErrorActionPreference = 'Continue'
        # 1 = send, A = all, D = done, 1 = Original, y = send, Q = quit
        $out = ("1`nA`nD`n1`ny`nQ`n" | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
        $ErrorActionPreference = 'Stop'
        $w = Join-Path $dry 'Watch'
        function Read-Json([string]$rel) { $p = Join-Path $w $rel; if (Test-Path -LiteralPath $p) { return (Get-Content -Raw -LiteralPath $p | ConvertFrom-Json) }; return $null }
        $a = Read-Json 'Movies\Phase One (2008-2012)\Alpha Man (2008)\movie.json'
        $b = Read-Json 'Movies\Phase One (2008-2012)\Beta Woman (2010)\movie.json'
        $d = Read-Json 'Movies\Phase One (2008-2012)\Delta Extra (2012)\movie.json'
        $g = Read-Json 'TV\Gamma Show (2021)\Season 01\S01E01.json'
        $e = Read-Json 'Movies\Other Saga\Epsilon (2001)\movie.json'
        if (-not $a) { Write-Host $out }
        Check 'send: menu shows both numbers'          ($out -match 'Alpha Man \(2008\)  \[Marvel Cinematic Universe #1, story #3\]')
        Check 'send: says how many are not placed'      ($out -match 'Marvel Cinematic Universe: 3 in release and story order, 1 not placed')
        Check 'send: same phone folders as before'       ($null -ne $a -and $null -ne $b -and $null -ne $d -and $null -ne $g)
        Check 'Alpha: release 1, story 3'               ($a -and $a.collection -eq 'Marvel Cinematic Universe' -and $a.collectionNumber -eq 1 -and $a.collectionNumberChrono -eq 3)
        Check 'Beta: release 2, story 2'                ($b -and $b.collectionNumber -eq 2 -and $b.collectionNumberChrono -eq 2)
        Check 'Delta (not listed): release 4, no story number' ($d -and $d.collection -eq 'Marvel Cinematic Universe' -and $d.collectionNumber -eq 4 -and $null -eq $d.collectionNumberChrono)
        Check 'Gamma episode: release 3, story 1'       ($g -and $g.collection -eq 'Marvel Cinematic Universe' -and $g.collectionNumber -eq 3 -and $g.collectionNumberChrono -eq 1)
        Check 'Epsilon keeps its own collection'        ($e -and $e.collection -eq 'Other Saga' -and $e.collectionNumber -eq 1 -and -not ($e.PSObject.Properties.Name -contains 'collectionNumberChrono'))
        Check 'source folder unchanged'                 ((Get-Snapshot) -eq $before)

        Write-Host 'Collection Order Check (read only)'
        $ErrorActionPreference = 'Continue'
        $chk = (powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Collection-Order-Check.ps1') 2>&1 | Out-String)
        $ErrorActionPreference = 'Stop'
        Check 'check: lists the title not placed'       ($chk -match 'Delta Extra \(2012\)  - not on the release list or the story list')
        Check 'check: counts'                           ($chk -match 'Marvel Cinematic Universe: 3 placed in both orders, 1 not placed')
        Check 'check: source folder unchanged'          ((Get-Snapshot) -eq $before)
    }
}
finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
