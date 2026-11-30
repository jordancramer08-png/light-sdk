#===========================================================================
#  Collection orders (Session 15): one collection, two orders.
#  scripts\marvel-orders.txt lists the titles of a collection twice: in release
#  order and in story (chronological) order. Every title in it gets
#    collection             = the collection's name ("Marvel Cinematic Universe")
#    collectionNumber       = its place in release order
#    collectionNumberChrono = its place in story order (null when not on that list)
#  in movie.json / episode json. The app shows either order (Settings or the button
#  on a collection's page). Titles not in the file keep their folder collection.
#  Dot-sourced by WatchCommon.ps1. Pure rules: reads the order file, never a video.
#===========================================================================

$OrdersFile = Join-Path $PSScriptRoot 'marvel-orders.txt'
if ($env:WATCH_ORDERS) { $OrdersFile = $env:WATCH_ORDERS }

# "Deadpool & Wolverine (2024)" and "Deadpool and Wolverine (2024)" are the same title;
# so are "The Guardians of..." and "Guardians of...". Season 0 = a film or special.
function Get-OrderKey([string]$title, $year, [int]$season) {
    $t = (Fold $title) -replace '&', ' and '
    $t = $t.Trim() -replace '^the\s+', ''
    return ('{0}|{1}|{2}' -f ($t -replace '[^a-z0-9]', ''), $year, $season)
}

# One line of the order file -> its key, or $null when it can't be read.
#   "Iron Man (2008)"                    a film or special
#   "Loki (2021) - Season 2"             one TV season
function Get-OrderLineKey([string]$line) {
    if ($line -notmatch '^(.+?)\s*\((\d{4})\)\s*(?:-\s*Season\s*(\d+))?\s*$') { return $null }
    $season = 0; if ($Matches[3]) { $season = [int]$Matches[3] }
    return (Get-OrderKey $Matches[1] ([int]$Matches[2]) $season)
}

# The key of a scanned movie or season item ($null for anything else).
function Get-ItemOrderKey($item) {
    if ($item.Kind -eq 'Movie') { return (Get-OrderKey $item.Title $item.Year 0) }
    if ($item.Kind -eq 'Season') { return (Get-OrderKey $item.Title $item.Year ([int]$item.Season)) }
    return $null
}

# Reads the order file. Returns a list of collections:
#   @{ Name; Folders; Release (keys); Story (keys); Lines (key -> line as written); Problems }
# Lines: "# note", "[Name]" starts a collection, "folders: <pattern>", "release:", "story:",
# then one title per line.
function Read-OrderFile([string]$path) {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return @() }
    $cur = $null; $list = $null; $n = 0
    foreach ($raw in [IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)) {
        $n++
        $line = $raw.Trim()
        if ($line -eq '' -or $line.StartsWith('#')) { continue }
        if ($line -match '^\[(.+)\]$') {
            $cur = @{ Name = $Matches[1].Trim(); Folders = @(); Release = @(); Story = @(); Lines = @{}; Problems = @() }
            $out.Add($cur); $list = $null; continue
        }
        if ($null -eq $cur) { continue }
        if ($line -match '^folders:\s*(.+)$') { $cur.Folders += $Matches[1].Trim(); continue }
        if ($line -match '^release:$') { $list = 'Release'; continue }
        if ($line -match '^story:$') { $list = 'Story'; continue }
        if ($null -eq $list) { $cur.Problems += "line ${n}: not under release: or story: ($line)"; continue }
        $key = Get-OrderLineKey $line
        if (-not $key) { $cur.Problems += "line ${n}: needs a year in brackets ($line)"; continue }
        if ($cur[$list] -contains $key) { $cur.Problems += "line ${n}: on the $($list.ToLower()) list twice ($line)"; continue }
        $cur[$list] += $key
        if (-not $cur.Lines.ContainsKey($key)) { $cur.Lines[$key] = $line }
    }
    return $out.ToArray()
}

# Is the item inside one of the collection's folders (relative to its source folder)?
function Test-InOrderFolders($item, $folders) {
    if (@($folders).Count -eq 0) { return $false }
    $src = [string](Get-Prop $item 'Source'); $root = [string](Get-Prop $item 'Root')
    if (-not $src -or -not $root -or -not $src.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    $rel = $src.Substring($root.Length).TrimStart('\')
    foreach ($f in $folders) { if ($rel -like $f) { return $true } }
    return $false
}

function Set-ItemProp($item, [string]$name, $value) {
    $item | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force
}

# Gives every title of each collection its two numbers (see the top of this file).
# A title is in the collection when it lives in one of its folders, or is on a list and
# is not already numbered in another folder collection.
# In the folders but not on the release list: numbered after the list, oldest first.
# Not on the story list: no story number (the app puts it at the end, in release order).
# Returns one report per collection: @{ Name; Placed; NotPlaced (@{ Label; Why }); Missing; Problems }
function Set-CollectionOrders($items, $orders) {
    $reports = @()
    foreach ($c in @($orders)) {
        $rel = @{}; for ($i = 0; $i -lt $c.Release.Count; $i++) { $rel[$c.Release[$i]] = $i + 1 }
        $sto = @{}; for ($i = 0; $i -lt $c.Story.Count; $i++) { $sto[$c.Story[$i]] = $i + 1 }
        $members = @(); $found = @{}
        foreach ($it in $items) {
            if ($it.Kind -ne 'Movie' -and $it.Kind -ne 'Season') { continue }
            if (Get-Prop $it 'OrderCollection') { continue }        # already in an earlier collection
            $key = Get-ItemOrderKey $it
            $inFolders = Test-InOrderFolders $it $c.Folders
            $listed = $rel.ContainsKey($key) -or $sto.ContainsKey($key)
            if (-not $listed -and -not $inFolders) { continue }
            # A copy elsewhere in a numbered folder (D:\Movies\Spider-Man\04 - ...) stays in that collection
            if (-not $inFolders -and $it.Kind -eq 'Movie' -and $it.Collection -and $it.Number) { continue }
            $members += [pscustomobject]@{ Item = $it; Key = $key }
            $found[$key] = $true
        }
        $next = $c.Release.Count
        $late = @($members | Where-Object { -not $rel.ContainsKey($_.Key) } |
            Sort-Object { if ($_.Item.Year) { $_.Item.Year } else { 9999 } }, { $_.Item.Source })
        $lateNo = @{}; foreach ($m in $late) { $next++; $lateNo[$m.Item.Source + '|' + $m.Key] = $next }
        $notPlaced = @(); $placed = 0
        foreach ($m in $members) {
            $it = $m.Item
            $r = $null; $s = $null; $why = @()
            if ($rel.ContainsKey($m.Key)) { $r = $rel[$m.Key] } else { $r = $lateNo[$it.Source + '|' + $m.Key]; $why += 'release list' }
            if ($sto.ContainsKey($m.Key)) { $s = $sto[$m.Key] } else { $why += 'story list' }
            Set-ItemProp $it 'OrderCollection' $c.Name
            Set-ItemProp $it 'ReleaseNo' $r
            Set-ItemProp $it 'StoryNo' $s
            $label = Get-OrderLabel $it $c.Name $r $s
            Set-ItemProp $it 'Label' $label
            Set-ItemProp $it 'Search' ((Get-Prop $it 'Search') + ' ' + (Fold $label))
            if ($why.Count -gt 0) { $notPlaced += [pscustomobject]@{ Label = (Get-OrderItemName $it); Why = ('not on the ' + ($why -join ' or the ')) } }
            else { $placed++ }
        }
        $missing = @(@($c.Release) + @($c.Story) | Select-Object -Unique | Where-Object { -not $found.ContainsKey($_) } | ForEach-Object { $c.Lines[$_] })
        $reports += [pscustomobject]@{ Name = $c.Name; Placed = $placed; NotPlaced = $notPlaced; Missing = $missing; Problems = @($c.Problems) }
    }
    return $reports
}

# "Iron Man (2008)" or "Loki (2021) - Season 2"
function Get-OrderItemName($item) {
    $name = $item.Title
    if ($item.Year) { $name = "$name ($($item.Year))" }
    if ($item.Kind -eq 'Season') { $name = "$name - Season $($item.Season)" }
    return $name
}

# The menu line: "Iron Man (2008)  [Marvel Cinematic Universe #1, story #5]"
function Get-OrderLabel($item, [string]$name, $release, $story) {
    $where = "$name #$release"
    if ($story) { $where += ", story #$story" } else { $where += ', not in story order' }
    if ($item.Kind -eq 'Season') {
        $n = @($item.Episodes).Count
        return "$($item.Title) - Season $($item.Season) ($n episodes)  [TV, $where]"
    }
    $label = $item.Title
    if ($item.Year) { $label = "$label ($($item.Year))" }
    return "$label  [$where]"
}

# The report as plain lines (Watch-Collection-Order-Check and the tests).
function Format-OrderReport($reports) {
    $lines = @()
    foreach ($r in @($reports)) {
        $lines += "$($r.Name): $($r.Placed) placed in both orders, $(@($r.NotPlaced).Count) not placed."
        foreach ($p in @($r.Problems)) { $lines += "  Problem in the order file, $p" }
        if (@($r.NotPlaced).Count -gt 0) {
            $lines += '  Not placed (kept in release order at the end):'
            foreach ($np in $r.NotPlaced) { $lines += "    $($np.Label)  - $($np.Why)" }
        }
        if (@($r.Missing).Count -gt 0) {
            $lines += "  On the lists but not on this PC ($(@($r.Missing).Count)): " + ($r.Missing -join '; ')
        }
    }
    return $lines
}
