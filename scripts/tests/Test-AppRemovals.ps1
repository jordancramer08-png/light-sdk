#===========================================================================
#  Test for titles removed in the Watch app ("Remove from phone", Session 25), without a phone.
#  Run:  powershell -ExecutionPolicy Bypass -File scripts\tests\Test-AppRemovals.ps1
#  Needs only PowerShell. Makes a fake phone folder in %TEMP% (WATCH_DRY_RUN) with the app's
#  .state\remove-requests.json, types the answers into Watch-Phone-Sync and looks at what is
#  left: movies, episodes, whole shows and YouTube videos, one piece and in parts. Then checks
#  the phone-only code (file list, delete command, reading and clearing the list) against a
#  pretend phone, so nothing is ever sent to a real one.
#===========================================================================
$ErrorActionPreference = 'Stop'
$Scripts = Split-Path -Parent $PSScriptRoot

$script:Pass = 0; $script:Fail = 0
function Check([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "  ok   $name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $name" -ForegroundColor Red }
}

$base = Join-Path ([IO.Path]::GetTempPath()) "wtest-ar-$PID"
$names = 'WATCH_DRY_RUN', 'WATCH_YOUTUBE', 'WATCH_SOURCES', 'WATCH_BACKUP_DIR', 'WATCH_STAGING', 'WATCH_YT_SAVED', 'WATCH_YT_LOOKUP'
$old = @{}; foreach ($n in $names) { $old[$n] = [Environment]::GetEnvironmentVariable($n) }
$utf8 = New-Object Text.UTF8Encoding($false)
$e = [char]0x00E9   # an accent in a title (the file is plain ASCII on purpose)
function Put([string]$root, [string]$rel, [int]$size = 1000) {
    $p = Join-Path $root $rel
    [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p))
    [IO.File]::WriteAllBytes($p, (New-Object byte[] $size))
}
function Run([string]$typed) {
    $ErrorActionPreference = 'Continue'
    return ($typed | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Scripts 'Watch-Phone-Sync.ps1') 2>&1 | Out-String)
}
function Has([string]$rel) { return (Test-Path -LiteralPath (Join-Path $script:w $rel)) }
function Set-Requests([string]$json) { [IO.File]::WriteAllText((Join-Path $script:state 'remove-requests.json'), $json, $utf8) }
function Get-Requests { return [IO.File]::ReadAllText((Join-Path $script:state 'remove-requests.json')) }

try {
    $dry = Join-Path $base 'dry'; $script:w = Join-Path $dry 'Watch'
    $env:WATCH_DRY_RUN = $dry; $env:WATCH_YOUTUBE = Join-Path $base 'nothing'; $env:WATCH_SOURCES = Join-Path $base 'nothing'
    $env:WATCH_BACKUP_DIR = Join-Path $base 'backups'; $env:WATCH_STAGING = Join-Path $base 'staging'
    $env:WATCH_YT_SAVED = 'off'; $env:WATCH_YT_LOOKUP = 'off'
    $script:state = Join-Path $w '.state'; [void](New-Item -ItemType Directory -Force -Path $state)

    # --- the fake phone -------------------------------------------------------
    # Movies: one piece, in parts (its collection keeps another film), the only film of a collection,
    # a title with an accent, a film that stays, and a near-twin name that must stay.
    foreach ($f in 'movie.mp4', 'movie.json', 'poster.jpg', 'movie.en.srt') { Put $w "Movies\_Singles\Up (2009)\$f" }
    foreach ($f in 'movie.part01.mp4', 'movie.part02.mp4', 'movie.part03.mp4', 'movie.json') { Put $w "Movies\Saga\Saga Two (2019)\$f" }
    Put $w 'Movies\Saga\Saga One (2017)\movie.mp4'
    Put $w 'Movies\Saga\Saga Two (2019) Extended\movie.mp4'
    Put $w 'Movies\Trilogy\Only One (2001)\movie.mp4'
    Put $w "Movies\_Singles\Am$($e)lie (2001)\movie.mp4"
    Put $w 'Movies\_Singles\Keep Film (2021)\movie.mp4'
    # TV: one episode (the season keeps others), one in parts, the last of a season, the last of a
    # show, a whole show in parts, and look-alikes that must stay (S01E10, "Show A2").
    Put $w 'TV\Show A\show.json'; Put $w 'TV\Show A\poster.jpg'
    foreach ($f in 'S01E01.mp4', 'S01E01.json', 'S01E01.jpg', 'S01E01.en.srt') { Put $w "TV\Show A\Season 01\$f" }
    foreach ($f in 'S01E02.mp4', 'S01E02.json', 'S01E10.mp4') { Put $w "TV\Show A\Season 01\$f" }
    foreach ($f in 'S01E03.part01.mp4', 'S01E03.part02.mp4', 'S01E03.json') { Put $w "TV\Show A\Season 01\$f" }
    foreach ($f in 'S02E01.mp4', 'S02E01.json', 'S02E01.jpg') { Put $w "TV\Show A\Season 02\$f" }
    Put $w 'TV\Show A2\Season 01\S01E01.mp4'
    Put $w 'TV\Show B\show.json'; Put $w 'TV\Show B\poster.jpg'
    Put $w 'TV\Show B\Season 01\S01E01.mp4'; Put $w 'TV\Show B\Season 01\S01E01.json'
    Put $w 'TV\Show B\Season 02\S02E01.part01.mp4'; Put $w 'TV\Show B\Season 02\S02E01.part02.mp4'
    Put $w 'TV\Show D\show.json'; Put $w 'TV\Show D\Season 01\S01E01.mp4'
    # YouTube: one piece (its channel keeps another video) and in parts (the channel's only video).
    Put $w 'YouTube\Chan\channel.json'
    foreach ($f in 'video.mp4', 'video.json', 'thumb.jpg', 'video.en.srt') { Put $w "YouTube\Chan\2026-11-29 - Seen Vid (AAAAAAAAAAA)\$f" }
    Put $w 'YouTube\Chan\2026-11-28 - New Vid (BBBBBBBBBBB)\video.mp4'
    Put $w 'YouTube\Chan2\channel.json'
    foreach ($f in 'video.part01.mp4', 'video.part02.mp4', 'video.json') { Put $w "YouTube\Chan2\2026-11-27 - Long Vid (CCCCCCCCCCC)\$f" }

    $watchedJson = '{"_Singles/Up (2009)":1700000000000,"Show A/S01E01":1700000000001,"yt/AAAAAAAAAAA":1700000000002}'
    $positionsJson = '{"Saga/Saga Two (2019)":{"positionMs":61000,"speed":1.0,"lastPlayed":1700000000003,"part":2}}'
    [IO.File]::WriteAllText((Join-Path $state 'watched.json'), $watchedJson)
    [IO.File]::WriteAllText((Join-Path $state 'positions.json'), $positionsJson)

    Write-Host 'No list from the app: nothing is asked'
    $o0 = Run "Q`n"
    Check 'no question without remove-requests.json'  ($o0 -notmatch 'removed in the Watch app')
    Check 'the main menu still comes'                  ($o0 -match 'what do you want to do')

    Write-Host 'Say N: nothing changes'
    $list = '["_Singles/Up (2009)","yt/AAAAAAAAAAA"]'
    Set-Requests $list
    $o1 = Run "n`nQ`n"
    Check 'lists the movie'                            ($o1 -match 'Up \(2009\)')
    Check 'lists the YouTube video with its channel'   ($o1 -match 'Seen Vid \(AAAAAAAAAAA\)\s+\[YouTube: Chan\]')
    Check 'says how many and the space it frees'       ($o1 -match 'Deleting these 2 frees \d')
    Check 'N: says nothing was deleted'                ($o1 -match 'Nothing was deleted')
    Check 'N: the movie is still there'                (Has 'Movies\_Singles\Up (2009)\movie.mp4')
    Check 'N: the video is still there'                (Has 'YouTube\Chan\2026-11-29 - Seen Vid (AAAAAAAAAAA)\video.mp4')
    Check 'N: the list is unchanged'                   ((Get-Requests) -ceq $list)

    Write-Host 'Every kind, Y'
    $ids = @('_Singles/Up (2009)', 'Saga/Saga Two (2019)', 'Trilogy/Only One (2001)', "_Singles/Am$($e)lie (2001)",
        'Show A/S01E01', 'Show A/S01E03', 'Show A/S02E01', 'Show D/S01E01', 'Show B', 'Show B/S01E01',
        'yt/AAAAAAAAAAA', 'yt/CCCCCCCCCCC', '_Singles/Gone Film (2000)', '../../Movies')
    $json = '[' + (($ids | ForEach-Object { '"' + $_ + '"' }) -join ',') + ']'
    Set-Requests $json
    $o2 = Run "y`nQ`n"
    Check 'lists the movie in parts with its parts'    ($o2 -match 'Saga Two \(2019\)\s+\[Saga\]\s+\(in 3 parts\)')
    Check 'lists the episode'                          ($o2 -match 'Show A - S01E01\s+\[TV\]')
    Check 'lists the episode in parts with its parts'  ($o2 -match 'Show A - S01E03\s+\[TV\]\s+\(in 2 parts\)')
    Check 'lists the whole show'                       ($o2 -match 'Show B - the whole show\s+\[TV\]')
    Check 'an episode of a removed show is not listed twice' ($o2 -notmatch 'Show B - S01E01')
    Check 'lists the YouTube video in parts'           ($o2 -match 'Long Vid \(CCCCCCCCCCC\)\s+\[YouTube: Chan2\]\s+\(in 2 parts\)')
    Check 'one question for all 11'                    ($o2 -match 'Deleting these 11 frees \d' -and ([regex]::Matches($o2, 'Deleting these')).Count -eq 1)
    Check 'says what is already gone'                  ($o2 -match 'Already gone from the phone: _Singles/Gone Film \(2000\)')
    Check 'a bad id is never used'                     ($o2 -match 'Already gone from the phone: \.\./\.\./Movies')
    Check 'says how much was freed'                    ($o2 -match 'Done: .+ freed')
    # movies
    Check 'movie: the whole folder is gone'            (-not (Has 'Movies\_Singles\Up (2009)'))
    Check 'movie in parts: every part and its folder'  (-not (Has 'Movies\Saga\Saga Two (2019)'))
    Check 'movie: the collection keeps its other film' (Has 'Movies\Saga\Saga One (2017)\movie.mp4')
    Check 'movie: a near-twin name stays'              (Has 'Movies\Saga\Saga Two (2019) Extended\movie.mp4')
    Check 'movie: an emptied collection folder goes'   (-not (Has 'Movies\Trilogy'))
    Check 'movie: a title with an accent is found'     (-not (Has "Movies\_Singles\Am$($e)lie (2001)"))
    Check 'movie: a film not removed stays'            (Has 'Movies\_Singles\Keep Film (2021)\movie.mp4')
    Check 'bad id: the Movies folder is still there'   (Has 'Movies\_Singles\Keep Film (2021)')
    # episodes
    $s1 = 'TV\Show A\Season 01'
    Check 'episode: video, details, still, subtitles gone' (@('S01E01.mp4', 'S01E01.json', 'S01E01.jpg', 'S01E01.en.srt' | Where-Object { Has "$s1\$_" }).Count -eq 0)
    Check 'episode in parts: both parts and json gone' (@('S01E03.part01.mp4', 'S01E03.part02.mp4', 'S01E03.json' | Where-Object { Has "$s1\$_" }).Count -eq 0)
    Check 'episode: the rest of the season stays'      ((Has "$s1\S01E02.mp4") -and (Has "$s1\S01E02.json"))
    Check 'episode: S01E10 is not S01E01'              (Has "$s1\S01E10.mp4")
    Check 'episode: another show with a near-twin name stays' (Has 'TV\Show A2\Season 01\S01E01.mp4')
    Check 'episode: a season left with no video goes'  (-not (Has 'TV\Show A\Season 02'))
    Check 'episode: its show stays (it has a season)'  ((Has 'TV\Show A\show.json') -and (Has 'TV\Show A\poster.jpg'))
    Check 'episode: a show left with no season goes'   (-not (Has 'TV\Show D'))
    # whole show
    Check 'whole show: every season, part and picture' (-not (Has 'TV\Show B'))
    # YouTube
    Check 'video: its folder is gone'                  (-not (Has 'YouTube\Chan\2026-11-29 - Seen Vid (AAAAAAAAAAA)'))
    Check 'video: the channel keeps its other video'   ((Has 'YouTube\Chan\2026-11-28 - New Vid (BBBBBBBBBBB)\video.mp4') -and (Has 'YouTube\Chan\channel.json'))
    Check 'video in parts: gone, and its emptied channel' (-not (Has 'YouTube\Chan2'))
    # the app's files
    Check 'the list is cleared'                        ((Get-Requests) -ceq '[]')
    Check 'watched marks are kept'                     ([IO.File]::ReadAllText((Join-Path $state 'watched.json')) -ceq $watchedJson)
    Check 'positions are kept'                         ([IO.File]::ReadAllText((Join-Path $state 'positions.json')) -ceq $positionsJson)
    Check 'the app is told to look again'              (Test-Path (Join-Path $state 'last-sync.txt'))

    Write-Host 'Run it again: it does not run twice'
    $o3 = Run "Q`n"
    Check 'second run asks nothing'                    ($o3 -notmatch 'removed in the Watch app' -and $o3 -notmatch 'Delete these')

    Write-Host 'Only titles that are gone already: cleared without a question'
    Set-Requests '["_Singles/Gone Film (2000)"]'
    $o4 = Run "Q`n"
    Check 'no question'                                ($o4 -notmatch 'Delete these')
    Check 'says the list is cleared'                   ($o4 -match 'list is cleared')
    Check 'the list is empty'                          ((Get-Requests) -ceq '[]')

    Write-Host 'A broken list: nothing is deleted on a guess'
    Set-Requests '["_Singles/Keep Film (2021)",'
    $o5 = Run "Q`n"
    Check 'says it could not be read'                  ($o5 -match 'could not be read\. Nothing was deleted')
    Check 'the film stays'                             (Has 'Movies\_Singles\Keep Film (2021)\movie.mp4')
    Check 'the broken file is left as it was'          ((Get-Requests) -ceq '["_Singles/Keep Film (2021)",')

    Write-Host 'Said N at the start, then option 2 (Remove) asks again first'
    Set-Requests '["_Singles/Keep Film (2021)"]'
    $o6 = Run "n`n2`ny`nQ`nQ`n"
    Check 'option 2 lists it again'                    (([regex]::Matches($o6, 'Keep Film \(2021\)')).Count -ge 2)
    Check 'option 2: Y deletes it'                     (-not (Has 'Movies\_Singles\Keep Film (2021)'))
    Check 'option 2: then the usual pick list'         ($o6 -match 'Pick what to REMOVE from the phone')
    Check 'option 2: the list is cleared'              ((Get-Requests) -ceq '[]')

    # --- phone-only code against a pretend phone ------------------------------
    Write-Host 'Phone code: file list, delete command, reading and clearing the list (pretend phone)'
    $probe = @'
$ErrorActionPreference = 'Stop'
$env:WATCH_DRY_RUN = $null
. '__SCRIPTS__\WatchCommon.ps1'
$script:WorkDir = '__WORK__'
function T([string]$name, [bool]$ok) { if ($ok) { "PASS $name" } else { "FAIL $name" } }
$e = [char]0x00E9
$script:Cmds = New-Object System.Collections.Generic.List[string]
$script:ListOnPhone = $null      # text of remove-requests.json on the pretend phone ($null = not there)
$script:Pushed = $null
$script:PhoneSilent = $false   # $true = the phone does not answer (cable out)
function Invoke-Phone([string]$shellCmd) {
    $script:Cmds.Add($shellCmd)
    if ($shellCmd -like '*find Movies TV YouTube -type f*') {
        if ($script:PhoneSilent) { return @{ Code = 1; Out = @('error: device offline') } }
        return @{ Code = 0; Out = @("2048`tMovies/_Singles/Up (2009)/movie.mp4", "4`tTV/Bob's Show/Season 01/S01E01.json", 'not a line', 'LIST-END') }
    }
    if ($shellCmd -like 'if ls *') {
        if ($script:PhoneSilent) { return @{ Code = 1; Out = @('error: device offline') } }
        if ($null -ne $script:ListOnPhone) { return @{ Code = 0; Out = @('yes') } }; return @{ Code = 0; Out = @('no') }
    }
    return @{ Code = 0; Out = @('done') }
}
function Invoke-Adb {
    $a = @($args); $script:Cmds.Add('adb ' + ($a -join ' '))
    if ($a[0] -eq 'pull') { [IO.File]::WriteAllText($a[2], $script:ListOnPhone, (New-Object Text.UTF8Encoding($false))) }
    if ($a[0] -eq 'push') { $script:Pushed = [IO.File]::ReadAllText($a[1]) }
    return @{ Code = 0; Out = @() }
}

# what the app writes, read back exactly
$ids = ConvertFrom-RemovalJson '["_Singles/Up (2009)","yt/AAAAAAAAAAA","Show A/S01E01","Bluey"]'
T 'json: four ids in order' ($ids.Count -eq 4 -and $ids[0] -ceq '_Singles/Up (2009)' -and $ids[3] -ceq 'Bluey')
T 'json: a list of one' ((ConvertFrom-RemovalJson '["Bluey"]').Count -eq 1)
T 'json: an empty list' ((ConvertFrom-RemovalJson '[]').Count -eq 0)
T 'json: an empty file' ((ConvertFrom-RemovalJson '').Count -eq 0)
T 'json: a broken file is not used' ($null -eq (ConvertFrom-RemovalJson '["a",'))
T 'json: not a list of names is not used' ($null -eq (ConvertFrom-RemovalJson '{"a":1}'))
$odd = @("_Singles/Am$($e)lie (2001)", 'Saga/Rock "n" Roll (1999)', "Bob's Show/S01E01")
$back = ConvertFrom-RemovalJson (ConvertTo-RemovalJson $odd)
T 'json: accents, quotes and apostrophes survive' ($back.Count -eq 3 -and $back[0] -ceq $odd[0] -and $back[1] -ceq $odd[1] -and $back[2] -ceq $odd[2])
T 'json: an empty list is written as []' ((ConvertTo-RemovalJson @()) -ceq '[]')
T 'json: one id is still a list' ((ConvertTo-RemovalJson @('Bluey')) -ceq '["Bluey"]')
T 'ids: a title id is fine' ((Test-TitleId '_Singles/Up (2009)') -and (Test-TitleId 'yt/AAAAAAAAAAA') -and (Test-TitleId 'Bluey'))
T 'ids: .. is refused' (-not (Test-TitleId '../../Movies') -and -not (Test-TitleId 'Saga/..'))
T 'ids: empty pieces and backslashes are refused' (-not (Test-TitleId '') -and -not (Test-TitleId 'a//b') -and -not (Test-TitleId '/a') -and -not (Test-TitleId 'a\b'))

# the plan, from a file list
function F([string]$rel, [double]$b = 100) { [pscustomobject]@{ Rel = $rel; Bytes = $b } }
$files = @(
    (F 'Movies/_Singles/Up (2009)/movie.mp4' 1000), (F 'Movies/_Singles/Up (2009)/movie.json' 10),
    (F 'Movies/_Singles/Up (2009) Extended/movie.mp4' 999),
    (F 'TV/Show A/show.json'), (F 'TV/Show A/Season 01/S01E01.mp4' 500), (F 'TV/Show A/Season 01/S01E01.json'),
    (F 'TV/Show A/Season 01/S01E01.en.srt'), (F 'TV/Show A/Season 01/S01E01.jpg'), (F 'TV/Show A/Season 01/S01E10.mp4' 500),
    (F 'TV/Show A2/Season 01/S01E01.mp4' 500),
    (F 'YouTube/Chan/2026-11-29 - Seen Vid (AAAAAAAAAAA)/video.part01.mp4' 300),
    (F 'YouTube/Chan/2026-11-29 - Seen Vid (AAAAAAAAAAA)/video.part02.mp4' 300),
    (F 'YouTube/Chan/2026-11-29 - Seen Vid (AAAAAAAAAAA)/video.json'))
$p = Get-RemovalPlan @('_Singles/Up (2009)', 'Show A/S01E01', 'yt/AAAAAAAAAAA', 'Gone/Film (2000)', '../x') $files
$m = @($p.Items | Where-Object Kind -eq 'Movie')[0]; $ep = @($p.Items | Where-Object Kind -eq 'Episode')[0]; $yt = @($p.Items | Where-Object Kind -eq 'YouTube')[0]
T 'plan: three titles, two gone' (@($p.Items).Count -eq 3 -and @($p.Gone).Count -eq 2)
T 'plan: movie = its folder, its size' ($m.Folder -ceq 'Movies/_Singles/Up (2009)' -and $m.Bytes -eq 1010)
T 'plan: episode = its four files only' ($ep.Files.Count -eq 4 -and -not ($ep.Files -match 'S01E10|Show A2') -and $ep.Season -ceq 'TV/Show A/Season 01')
T 'plan: episode season stays (S01E10 is left)' (-not $ep.WholeSeason)
T 'plan: video = its folder, in 2 parts' ($yt.Folder -ceq 'YouTube/Chan/2026-11-29 - Seen Vid (AAAAAAAAAAA)' -and $yt.Label -match '\(in 2 parts\)' -and $yt.Bytes -eq 700)
$p2 = Get-RemovalPlan @('Show A/S01E01', 'Show A/S01E10') $files
T 'plan: the last episodes of a season take the folder' (@($p2.Items).Count -eq 2 -and @($p2.Items | Where-Object { -not $_.WholeSeason }).Count -eq 0)
$p3 = Get-RemovalPlan @('Show A', 'Show A/S01E01') $files
T 'plan: a whole show is one item; its episode is part of it' (@($p3.Items).Count -eq 1 -and $p3.Items[0].Folder -ceq 'TV/Show A' -and @($p3.Gone).Count -eq 0)
T 'plan: a whole show leaves a near-twin show' (-not ($p3.Items[0].Files -match 'Show A2'))
T 'plan: nothing on the phone = all gone' (@((Get-RemovalPlan @('Bluey') @()).Items).Count -eq 0)

# phone: the file list and the delete command
$pf = Get-PhoneFiles
T 'phone: the file list is read with sizes' ($pf.Count -eq 2 -and $pf[0].Rel -ceq 'Movies/_Singles/Up (2009)/movie.mp4' -and $pf[0].Bytes -eq 2048 * 1024 -and $pf[1].Rel -ceq "TV/Bob's Show/Season 01/S01E01.json")
$script:PhoneSilent = $true
$threw = $false; try { [void](Get-PhoneFiles) } catch { $threw = $true }
T 'phone: no answer = an error, never "nothing there"' $threw
T 'phone: no answer = the list cannot be read' ($null -eq (Get-RemovalRequests))
$script:PhoneSilent = $false
$script:Cmds.Clear()
Remove-PhoneFiles @("TV/Bob's Show/Season 01/S01E01.mp4", "TV/Bob's Show/Season 01/S01E01.json")
T 'phone: one quoted rm -f for an episode' ($script:Cmds.Count -eq 1 -and $script:Cmds[0] -ceq "rm -f '/sdcard/Watch/TV/Bob'\''s Show/Season 01/S01E01.mp4' '/sdcard/Watch/TV/Bob'\''s Show/Season 01/S01E01.json'")

# phone: reading and clearing the app's list
$script:ListOnPhone = $null
$none = Get-RemovalRequests
T 'phone: no list = nothing to do' ($null -ne $none -and $none.Count -eq 0)
$script:ListOnPhone = '["_Singles/Am' + $e + 'lie (2001)","Bluey","yt/AAAAAAAAAAA"]'
$r = Get-RemovalRequests
T 'phone: the list is copied over (adb pull), accent kept' ($r.Count -eq 3 -and $r[0] -ceq "_Singles/Am$($e)lie (2001)" -and ($script:Cmds -match '^adb pull /sdcard/Watch/\.state/remove-requests\.json'))
$script:Cmds.Clear()
$ok = Clear-RemovalRequests @("_Singles/Am$($e)lie (2001)", 'yt/AAAAAAAAAAA')
T 'phone: only the deleted ones come off; one removed meanwhile stays' ($ok -and $script:Pushed -ceq '["Bluey"]')
T 'phone: written as .part, then renamed' (@($script:Cmds | Where-Object { $_ -like "cp *remove-requests.json.part' && mv -f *" }).Count -eq 1)
$script:Cmds.Clear(); $script:Pushed = $null
[void](Clear-RemovalRequests @('Not On The List'))
T 'phone: nothing to take off = nothing written' ($null -eq $script:Pushed)
'END'
'@
    $work = Join-Path $base 'work'
    $probe = $probe.Replace('__SCRIPTS__', $Scripts).Replace('__WORK__', $work)
    $pfile = Join-Path $base 'probe.ps1'
    [IO.File]::WriteAllText($pfile, $probe, (New-Object Text.UTF8Encoding($true)))
    $env:WATCH_DRY_RUN = $null
    $po = (powershell -NoProfile -ExecutionPolicy Bypass -File $pfile 2>&1 | Out-String)
    $env:WATCH_DRY_RUN = $dry
    foreach ($line in ($po -split "`r?`n")) {
        if ($line -match '^PASS (.+)$') { Check $Matches[1] $true }
        elseif ($line -match '^FAIL (.+)$') { Check $Matches[1] $false }
    }
    Check 'phone code: the probe ran to the end' ($po -match '(?m)^END\s*$')
    if ($po -notmatch '(?m)^END\s*$') { Write-Host $po }
}
finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $old[$n]) }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail -gt 0) { exit 1 }
