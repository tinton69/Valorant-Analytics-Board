# Scrapes the pooled (cross-event, rolling timespan) player stats from vlr.gg into data.js.
# This is the "quick view" scraper. For scraping specific tournaments individually
# so you can pick which ones count towards the app's stats, use scrape-events.ps1 instead.
# Usage: powershell -ExecutionPolicy Bypass -File scrape.ps1 [-Timespan 90d] [-MinRounds 100]
param(
    [string]$Timespan = "90d",   # 30d | 60d | 90d | all
    [int]$MinRounds = 100,
    [string]$Region = "all",
    [string]$EventGroup = "all",
    [string]$OutFile = "$PSScriptRoot\data.js"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
. "$PSScriptRoot\scrape-lib.ps1"
$ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"

$players = @()
$page = 1
$session = $null

while ($true) {
    $url = "https://www.vlr.gg/stats/?event_group_id=$EventGroup&region=$Region&min_rounds=$MinRounds&timespan=$Timespan&page=$page"
    Write-Host "Fetching page $page ..."
    if ($null -eq $session) {
        $resp = Invoke-WebRequest -Uri $url -UserAgent $ua -SessionVariable session -UseBasicParsing
    } else {
        $resp = Invoke-WebRequest -Uri $url -UserAgent $ua -WebSession $session -UseBasicParsing
    }
    $rows = Parse-PlayerRows $resp.Content
    if ($rows.Count -eq 0) { break }
    $players += $rows

    if ($resp.Content -notmatch ('page=' + ($page + 1))) { break }
    $page++
    Start-Sleep -Milliseconds 800   # be polite to vlr.gg
}

Write-Host "Parsed $($players.Count) players."

$data = [pscustomobject]@{
    scraped   = (Get-Date).ToString("yyyy-MM-dd HH:mm")
    timespan  = $Timespan
    minRounds = $MinRounds
    region    = $Region
    players   = $players
}

$json = $data | ConvertTo-Json -Depth 6 -Compress
$out = "window.VLR_DATA = $json;"
[IO.File]::WriteAllText($OutFile, $out, (New-Object Text.UTF8Encoding($false)))
Write-Host "Wrote $OutFile"
