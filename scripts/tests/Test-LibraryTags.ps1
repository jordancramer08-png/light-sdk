#===========================================================================
#  Test for Session 20: the send list shows which library (source folder) each
#  title comes from: [Marvel] / [Movies] / [TV] tags, headings that start with
#  the library, "marvel" / "movies" as search words, the "Which library?"
#  question, and duplicate messages that name both libraries.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-LibraryTags.ps1
#  Makes fake Movies, Marvel Entertainment and TV folders in %TEMP% (WATCH_SOURCES).
#  The list part needs only PowerShell. With ffmpeg it also sends them with
#  WATCH_DRY_RUN (no phone) and checks the phone layout is unchanged.
#  Never touches D:\ or the phone.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}
function Find-Tool($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue; if ($c) { return $c.Source }
    if ($env:LOCALAPPDATA) { $l = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"; if (Test-Path $l) { return $l } }
    return $null
}

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-tags-$PID"
$movies = Join-Path $base 'Movies'; $marvel = Join-Path $base 'Marvel Entertainment'; $tv = Join-Path $base 'TV'
$dry = Join-Path $base 'dry'
$names = 'WATCH_SOURCES', 'WATCH_DRY_RUN', 'WATCH_REPORT_DIR', 'WATCH_ORDERS', 'WATCH_TMDB', 'WATCH_PROBE_CACHE', 'WATCH_ENCODE_SPEED', 'WATCH_STAGING',
    'WATCH_BACKUP_DIR', 'WATCH_YOUTUBE', 'WATCH_YT_SAVED', 'WATCH_HW_ENCODER'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }

$ffmpegExe = Find-Tool 'ffmpeg'
$files = @(
    "$movies\Iron Man (2008).mp4"                      # also in Marvel Entertainment
    "$movies\Arrival (2016).mkv"
    "$movies\Star Wars\01 - A New Hope (1977)\A New Hope (1977).mp4"
    "$movies\Star Wars\02 - The Empire Strikes Back (1980).mp4"
    "$movies\Zodiac (2007).mp4"
    "$marvel\Marvel Cinematic Universe\Phase One (2008-2012)\01 - Iron Man (2008)\Iron Man (2008).mp4"
    "$marvel\Marvel Cinematic Universe\Phase One (2008-2012)\05 - Thor (2011)\Thor (2011).mp4"
    "$marvel\Marvel Cinematic Universe\Phase Four (2021-2022)\Series & Specials\01 - Loki (2021) - Season 1\Loki - S01E01 - Glorious Purpose.mp4"
    "$tv\Some Show\Season 01\Some Show - S01E01 - Pilot.mp4"
    "$tv\Some Show\Season 01\Some Show - S01E02 - Second.mp4"
)

try {
    Write-Host 'Making fake Movies, Marvel Entertainment and TV folders in %TEMP%...'
    $clip = $null
    if ($ffmpegExe) {
        [void](New-Item -ItemType Directory -Force -Path $base)
        $clip = Join-Path $base 'clip.mp4'
        & $ffmpegExe -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=320x240:rate=5' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 2 -c:v libx264 -preset ultrafast -crf 35 -pix_fmt yuv420p -c:a aac -b:a 64k -movflags +faststart $clip
        if ($LASTEXITCODE -ne 0) { throw 'ffmpeg could not make the test clip' }
    }
    foreach ($f in $files) {
        [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $f))
        if ($clip) {
            if ($f.EndsWith('.mkv')) { & $ffmpegExe -hide_banner -loglevel error -y -i $clip -c copy $f }
            else { Copy-Item -LiteralPath $clip -Destination $f }
        } else { [IO.File]::WriteAllText($f, 'x') }
    }
    $orders = Join-Path $base 'no-orders.txt'; [IO.File]::WriteAllText($orders, '')
    function Get-Snapshot {
        @(Get-ChildItem -LiteralPath $movies, $marvel, $tv -Recurse -File | Sort-Object FullName |
            ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    }
    $before = Get-Snapshot

    $env:WATCH_SOURCES = "$movies;$marvel;$tv"; $env:WATCH_DRY_RUN = $dry; $env:WATCH_ORDERS = $orders
    $env:WATCH_TMDB = 'off'; $env:WATCH_PROBE_CACHE = Join-Path $base 'probe-cache.tsv'; $env:WATCH_ENCODE_SPEED = '2.0'
    $env:WATCH_STAGING = Join-Path $base 'staging'; $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'
    $env:WATCH_YOUTUBE = Join-Path $base 'no-youtube'; $env:WATCH_YT_SAVED = 'off'; $env:WATCH_HW_ENCODER = 'off'

    # --- in this PowerShell: the rules and the list, answers typed by a stand-in Read-Host ---
    Set-StrictMode -Version 2
    . (Join-Path $Scripts 'WatchCommon.ps1')
    $script:Typed = New-Object System.Collections.Queue
    $script:Asked = @()
    function Read-Host([string]$Prompt) {
        $script:Asked += $Prompt
        if ($script:Typed.Count -eq 0) { return 'Q' }
        return [string]$script:Typed.Dequeue()
    }
    function Type-Answers([string[]]$answers) { $script:Typed.Clear(); $script:Asked = @(); foreach ($a in $answers) { $script:Typed.Enqueue($a) } }
    # Runs a menu function and returns @{ Result; Text } (Write-Host lines are caught, one per row)
    function Invoke-Menu([scriptblock]$block) {
        $all = @(& $block 6>&1)
        $text = New-Object Text.StringBuilder; $result = @()
        foreach ($o in $all) {
            if ($o -is [Management.Automation.InformationRecord]) {
                [void]$text.Append([string]$o.MessageData.Message)
                if (-not $o.MessageData.NoNewLine) { [void]$text.Append("`n") }
            } else { $result += $o }
        }
        return @{ Result = $result; Text = $text.ToString() }
    }

    Write-Host 'Names and tags'
    Check 'name: D:\Marvel Entertainment'      ((Get-LibraryName 'D:\Marvel Entertainment') -eq 'Marvel Entertainment')
    Check 'name: trailing \ ignored'           ((Get-LibraryName 'D:\Movies\') -eq 'Movies')
    Check 'tag: [Marvel]'                      ((Get-LibraryTag 'Marvel Entertainment') -eq '[Marvel]')
    Check 'tag: [Movies]'                      ((Get-LibraryTag 'Movies') -eq '[Movies]')
    Check 'tag: [TV]'                          ((Get-LibraryTag 'TV') -eq '[TV]')
    Check 'tag: other folder uses its own name, kept short' ((Get-LibraryTag 'Documentaries and More') -eq '[Documentar]' -and (Get-LibraryTag 'Kids') -eq '[Kids]')

    Write-Host 'Reading the fake folders'
    $lib = Invoke-Menu { Get-Library }
    $items = @($lib.Result)
    $byLabel = @{}; foreach ($it in $items) { $byLabel["$($it.Library)|$($it.Title)"] = $it }
    Check 'found 9 titles/seasons (Some Show = one season)' ($items.Count -eq 9)
    Check 'every title knows its library'      (@($items | Where-Object { -not (Get-Prop $_ 'Library') }).Count -eq 0)
    Check 'Marvel title tagged [Marvel]'       ($byLabel['Marvel Entertainment|Thor'].LibraryTag -eq '[Marvel]')
    Check 'Movies title tagged [Movies]'       ($byLabel['Movies|Arrival'].LibraryTag -eq '[Movies]')
    Check 'TV season tagged [TV]'              ($byLabel['TV|Some Show'].LibraryTag -eq '[TV]')
    Check 'heading: Marvel Entertainment > Phase One (2008-2012)' ($byLabel['Marvel Entertainment|Thor'].Group -eq 'Marvel Entertainment > Phase One (2008-2012)')
    Check 'heading: Movies > Star Wars'        ($byLabel['Movies|A New Hope'].Group -eq 'Movies > Star Wars')
    Check 'heading: Movies > Single movies'    ($byLabel['Movies|Arrival'].Group -eq 'Movies > Single movies')
    Check 'heading: Marvel Entertainment > Loki (2021) (TV season)' ($byLabel['Marvel Entertainment|Loki'].Group -eq 'Marvel Entertainment > Loki (2021)')
    Check 'heading: TV > Some Show'            ($byLabel['TV|Some Show'].Group -eq 'TV > Some Show')
    Check 'duplicate warning names both libraries' ($lib.Text -match 'Iron Man \(2008\).*\(in Movies \+ Marvel Entertainment\)')
    Check 'duplicate warning shows where each copy lives' ($lib.Text -match 'Movies: .*\\Movies\\Iron Man \(2008\)\.mp4' -and $lib.Text -match 'Marvel Entertainment: .*\\Iron Man \(2008\)\.mp4')
    Check 'row label (Movies copy): (also in Marvel Entertainment)' ($byLabel['Movies|Iron Man'].Label -eq 'Iron Man (2008)  (also in Marvel Entertainment)')
    Check 'row label (Marvel copy): (also in Movies)' ($byLabel['Marvel Entertainment|Iron Man'].Label -eq 'Iron Man (2008)  [Phase One (2008-2012) #1]  (also in Movies)')
    Check 'same library twice: (also in Movies)' ((Get-OtherPlaces 'a' @('a', [pscustomobject]@{ Library = 'Movies' })) -eq 'Movies' -and
        (Get-DuplicatePlaces @([pscustomobject]@{ Library = 'Movies' }, [pscustomobject]@{ Library = 'Movies' })) -eq 'Movies (twice)')
    Check 'phone folders unchanged by the tags' ($byLabel['Movies|Iron Man'].PhoneDir -eq 'Movies/_Singles/Iron Man (2008)' -and
        $byLabel['Marvel Entertainment|Thor'].PhoneDir -eq 'Movies/Phase One (2008-2012)/Thor (2011)' -and
        $byLabel['TV|Some Show'].PhoneDir -eq 'TV/Some Show/Season 01')

    Write-Host 'The "Which library?" question'
    $info = @{ Used = 0.0; Free = $null; Dirs = @{} }
    Type-Answers @('')
    $r = Invoke-Menu { Select-Library $items }
    Check 'asked with the libraries in order' ($script:Asked.Count -eq 1 -and $r.Text -match '(?m)^  Which library\? 1 = All, 2 = Marvel Entertainment only, 3 = Movies only, 4 = TV only \(Enter = All\)$')
    Check 'Enter = All (9)'                    (@($r.Result).Count -eq 9)
    Type-Answers @('1'); $r = Invoke-Menu { Select-Library $items }
    Check '1 = All (9)'                        (@($r.Result).Count -eq 9)
    Type-Answers @('2'); $r = Invoke-Menu { Select-Library $items }
    Check '2 = Marvel Entertainment only (3)'  (@($r.Result).Count -eq 3 -and @($r.Result | Where-Object { $_.Library -ne 'Marvel Entertainment' }).Count -eq 0)
    Type-Answers @('3'); $r = Invoke-Menu { Select-Library $items }
    Check '3 = Movies only (5)'                (@($r.Result).Count -eq 5 -and @($r.Result | Where-Object { $_.Library -ne 'Movies' }).Count -eq 0)
    Type-Answers @('4'); $r = Invoke-Menu { Select-Library $items }
    Check '4 = TV only (1)'                    (@($r.Result).Count -eq 1 -and $r.Result[0].Library -eq 'TV')
    Type-Answers @('9', 'x', '3'); $r = Invoke-Menu { Select-Library $items }
    Check 'wrong answer: asks again'           ($script:Asked.Count -eq 3 -and @($r.Result).Count -eq 5 -and $r.Text -match 'Type a number from 1 to 4')
    Type-Answers @(); $r = Invoke-Menu { Select-Library @($items | Where-Object { $_.Library -eq 'Movies' }) }
    Check 'one library only: not asked'        ($script:Asked.Count -eq 0 -and @($r.Result).Count -eq 5)

    Write-Host 'The list'
    Type-Answers @('Q')
    $r = Invoke-Menu { Select-Titles $items $info }
    $rows = @($r.Text -split "`n" | Where-Object { $_ -match '^\s+\d+ \[[ x]\]' })
    Check 'list: 9 rows'                       ($rows.Count -eq 9)
    Check 'list: every row has a tag'          (@($rows | Where-Object { $_ -notmatch '  \[(Marvel|Movies|TV)\]\s' }).Count -eq 0)
    Check 'list: tags the same width ([TV] padded)' ((@($rows | Where-Object { $_ -match '\[TV\]     Some Show' }).Count -eq 1))
    Check 'list: Marvel rows tagged [Marvel]'  ((@($rows | Where-Object { $_ -match '\[Marvel\] ' }).Count -eq 3))
    $heads = @($r.Text -split "`n" | Where-Object { $_ -match '^\s+--- .* ---$' } | ForEach-Object { $_.Trim() })
    Check 'headings start with the library'    ($heads.Count -gt 0 -and @($heads | Where-Object { $_ -notmatch '^--- (Movies|Marvel Entertainment|TV) > ' }).Count -eq 0)
    Check 'heading: --- Marvel Entertainment > Phase One (2008-2012) ---' ($heads -contains '--- Marvel Entertainment > Phase One (2008-2012) ---')
    Check 'each heading shown once'            (@($heads | Select-Object -Unique).Count -eq $heads.Count)
    Check 'list: Movies first, then Marvel, then TV' ($heads[0] -like '--- Movies >*' -and $heads[-1] -eq '--- TV > Some Show ---')
    Check 'help line mentions library words'   ($r.Text -match 'library: marvel, movies, tv')

    Type-Answers @('marvel', 'Q')
    $r = Invoke-Menu { Select-Titles $items $info }
    $last = ($r.Text -split "Search: 'marvel'")[-1]
    $rows = @($last -split "`n" | Where-Object { $_ -match '^\s+\d+ \[[ x]\]' })
    Check 'typing "marvel": only the 3 Marvel titles' ($rows.Count -eq 3 -and @($rows | Where-Object { $_ -notmatch '\[Marvel\]' }).Count -eq 0)
    Type-Answers @('MOVIES', 'Q')
    $r = Invoke-Menu { Select-Titles $items $info }
    $rows = @((($r.Text -split "Search: 'MOVIES'")[-1]) -split "`n" | Where-Object { $_ -match '^\s+\d+ \[[ x]\]' })
    Check 'typing "MOVIES": only the 5 Movies titles (case ignored)' ($rows.Count -eq 5 -and @($rows | Where-Object { $_ -notmatch '\[Movies\]' }).Count -eq 0)
    Type-Answers @('marvel thor', 'Q')
    $r = Invoke-Menu { Select-Titles $items $info }
    $rows = @((($r.Text -split "Search: 'marvel thor'")[-1]) -split "`n" | Where-Object { $_ -match '^\s+\d+ \[[ x]\]' })
    Check 'typing "marvel thor": every word must match' ($rows.Count -eq 1 -and $rows[0] -match 'Thor')

    Write-Host 'Picking the same title twice'
    foreach ($it in $items) { $it.Selected = $false }
    Type-Answers @('iron man', 'A', 'D')
    $r = Invoke-Menu { Select-Titles $items $info }
    $picked = @($r.Result)
    Check 'only one Iron Man picked'           ($picked.Count -eq 1 -and $picked[0].Library -eq 'Movies')
    Check '"already picked" names both libraries' ($r.Text -match 'Not picked: Iron Man \(2008\).* from Marvel Entertainment - the same title is already picked from Movies \(.*\\Movies\\Iron Man \(2008\)\.mp4\)')
    foreach ($it in $items) { $it.Selected = $false }
    Type-Answers @('marvel', 'A', 'C', 'arrival', 'A', 'D')
    $r = Invoke-Menu { Select-Titles $items $info }
    $order = @($r.Result | ForEach-Object { $_.Title }) -join ','
    Check 'picks returned in the same order as before (scan order)' ($order -eq 'Arrival,Iron Man,Thor,Loki')
    foreach ($it in $items) { $it.Selected = $false }

    Write-Host 'Other lists keep working (Remove: no tags, no question)'
    $removeItems = @(
        [pscustomobject]@{ Label = 'Old Film (2001)'; Search = (Fold 'Old Film (2001)'); PhoneDir = 'Movies/_Singles/Old Film (2001)'; Bytes = 10.0; OnPhone = $true; Selected = $false }
        [pscustomobject]@{ Label = 'Other (2002)'; Search = (Fold 'Other (2002)'); PhoneDir = 'Movies/_Singles/Other (2002)'; Bytes = 10.0; OnPhone = $true; Selected = $false }
    )
    Type-Answers @('2', 'D')
    $r = Invoke-Menu { Select-Titles $removeItems $info 'Pick what to REMOVE from the phone' $false }
    Check 'remove list: no tag, no heading, picks by number' (@($r.Result).Count -eq 1 -and $r.Result[0].Label -eq 'Other (2002)' -and $r.Text -notmatch '\[Movies\]' -and $r.Text -notmatch '--- ')
    Set-StrictMode -Off

    # --- end to end: Watch-Phone-Sync with WATCH_DRY_RUN --------------------------
    if (-not $ffmpegExe) { Write-Host '  (ffmpeg not found: send test skipped)' -ForegroundColor Yellow }
    else {
        function Run([string]$typed) {
            $ErrorActionPreference = 'Continue'
            return ($typed | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
        }
        Write-Host 'Pre-convert (option 6): Movies only'
        $o6 = Run "6`n3`nQ`nQ`n"
        Check 'option 6: asks which library'       ($o6 -match 'Which library\? 1 = All, 2 = Marvel Entertainment only, 3 = Movies only, 4 = TV only \(Enter = All\)')
        Check 'option 6: Movies only listed'       ($o6 -match 'Showing Movies only \(5' -and $o6 -cmatch '\[Movies\] ' -and $o6 -cnotmatch '\[Marvel\] ')

        Write-Host 'Send (option 1): Enter = All, pick all, Original, send (about 30 seconds)'
        $o1 = Run "1`n`nA`nD`n1`ny`nQ`n"
        Check 'send: asks which library'          ($o1 -match 'Which library\?')
        Check 'send: rows tagged'                 ($o1 -match '\[Marvel\] Thor \(2011\)' -and $o1 -match '\[Movies\] Arrival \(2016\)' -and $o1 -match '\[TV\]     Some Show')
        Check 'send: heading Marvel Entertainment > Phase One' ($o1 -match '--- Marvel Entertainment > Phase One \(2008-2012\) ---')
        Check 'send: duplicate refused, both named' ($o1 -match 'from Marvel Entertainment - the same title is already picked from Movies')
        Check 'send: both rows name the other library' ($o1 -match '\[Movies\] Iron Man \(2008\)  \(also in Marvel Entertainment\)' -and $o1 -match '\[Marvel\] Iron Man \(2008\)  \[Phase One \(2008-2012\) #1\]  \(also in Movies\)')

        Write-Host 'Library report: the duplicate note still works'
        $env:WATCH_REPORT_DIR = Join-Path $base 'report'
        $ErrorActionPreference = 'Continue'
        $or = ('' | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Library-Report.ps1') -NoOpen 2>&1 | Out-String)
        $ErrorActionPreference = 'Stop'
        $csvPath = Join-Path $env:WATCH_REPORT_DIR 'library-report.csv'
        $csv = @(); if (Test-Path $csvPath) { $csv = @(Import-Csv $csvPath) } else { Write-Host $or }
        $im = @($csv | Where-Object { $_.Title -like 'Iron Man*' })
        Check 'report: both Iron Mans, plain title, note names the other library' ($im.Count -eq 2 -and
            @($im | Where-Object { $_.Title -notmatch 'also in' }).Count -eq 2 -and
            @($im | Where-Object { $_.Note -eq 'same title is also in Marvel Entertainment' }).Count -eq 1 -and
            @($im | Where-Object { $_.Note -eq 'same title is also in Movies' }).Count -eq 1)
        $w = Join-Path $dry 'Watch'
        $got = @(Get-ChildItem -LiteralPath $w -Recurse -File | Where-Object { $_.DirectoryName -notmatch '\\\.state' } |
            ForEach-Object { $_.FullName.Substring($w.Length + 1) } | Sort-Object)
        $want = @(
            'Movies\_Singles\Arrival (2016)\movie.json', 'Movies\_Singles\Arrival (2016)\movie.mp4'
            'Movies\_Singles\Iron Man (2008)\movie.json', 'Movies\_Singles\Iron Man (2008)\movie.mp4'
            'Movies\_Singles\Zodiac (2007)\movie.json', 'Movies\_Singles\Zodiac (2007)\movie.mp4'
            'Movies\Phase One (2008-2012)\Thor (2011)\movie.json', 'Movies\Phase One (2008-2012)\Thor (2011)\movie.mp4'
            'Movies\Star Wars\A New Hope (1977)\movie.json', 'Movies\Star Wars\A New Hope (1977)\movie.mp4'
            'Movies\Star Wars\The Empire Strikes Back (1980)\movie.json', 'Movies\Star Wars\The Empire Strikes Back (1980)\movie.mp4'
            'TV\Loki (2021)\Season 01\S01E01.json', 'TV\Loki (2021)\Season 01\S01E01.mp4', 'TV\Loki (2021)\show.json'
            'TV\Some Show\Season 01\S01E01.json', 'TV\Some Show\Season 01\S01E01.mp4'
            'TV\Some Show\Season 01\S01E02.json', 'TV\Some Show\Season 01\S01E02.mp4', 'TV\Some Show\show.json'
        ) | Sort-Object
        if (($got -join '|') -ne ($want -join '|')) { Write-Host ('  got: ' + ($got -join "`n       ")) }
        Check 'send: same phone layout as before (one Iron Man, from Movies)' (($got -join '|') -eq ($want -join '|'))
        Check 'send: cap still shown'             ($o1 -match 'of the 50.0 GB cap')

        Write-Host 'Remove (option 2): no library question'
        $o2 = Run "2`nQ`nQ`n"
        Check 'remove: not asked which library'   ($o2 -notmatch 'Which library' -and $o2 -match 'Pick what to REMOVE')
        Check 'remove: still lists what is on the phone' ($o2 -match 'Thor \(2011\)')
    }
    Check 'fake source folders unchanged'     ((Get-Snapshot) -eq $before)
} finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
exit 0
