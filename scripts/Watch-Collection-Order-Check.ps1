#===========================================================================
#  Watch - Collection Order Check (PC side, read only)
#  Reads the source folders and scripts\marvel-orders.txt and shows, for each
#  collection in that file: how many titles have both a release and a story number,
#  which titles are "not placed" (in its folders but missing from a list: they go
#  at the end, in release order), and which listed titles are not on this PC.
#  Saves the same report to logs\collection-order-report.txt (WATCH_REPORT_DIR overrides).
#
#  Nothing in the source folders is changed. Nothing is sent to the phone.
#===========================================================================
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$OutputEncoding = [Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'WatchCommon.ps1')

function Main {
    Write-Title 'Watch - Collection Order Check (read only)'
    if (-not (Test-Path -LiteralPath $OrdersFile)) {
        Write-Bad "  The order file is missing: $OrdersFile"
        return
    }
    Write-Note "  Order file: $OrdersFile"
    Write-Step "Reading $($SourceRoots -join ', ') (read only)"
    $items = @(Get-Library)
    Write-Host "  Found $(@($items | Where-Object Kind -eq 'Movie').Count) movies and $(@($items | Where-Object Kind -eq 'Season').Count) TV seasons."
    $lines = @(Format-OrderReport $script:OrderReport)
    if ($lines.Count -eq 0) { $lines = @('The order file lists no collections.') }
    Write-Step 'Report'
    foreach ($l in $lines) {
        if ($l -match 'Problem') { Write-Bad $l } elseif ($l -match '^\S') { Write-Good $l } else { Write-Host $l }
    }
    $dir = $LogDir; if ($env:WATCH_REPORT_DIR) { $dir = $env:WATCH_REPORT_DIR }
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    $out = Join-Path $dir 'collection-order-report.txt'
    $head = @("Watch - Collection Order Check, $(Get-Date -Format 'yyyy-MM-dd HH:mm')", "Order file: $OrdersFile", '')
    Write-Utf8 $out ((@($head) + @($lines)) -join "`r`n")
    Write-Host ''
    Write-Good '  Nothing in the source folders was changed.'
    Write-Note "  Report saved: $out"
}

Main
