# Scrapes per-event player stats from vlr.gg into events.js.
#
# Each event's scraped rows are cached in .cache\event_<id>.json so re-runs don't
# re-fetch events that haven't changed; events.js is always rebuilt from the cache
# for every event currently listed in events.json.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scrape-events.ps1
#       Refresh every event already in events.json.
#
#   powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add 2988
#       Look up event id 2988, add it to events.json if it's new, scrape it, and
#       rebuild events.js. Cached events aren't re-fetched.
#
#   powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add "https://www.vlr.gg/event/2765/valorant-masters-london-2026"
#       Same, but pulls the id out of a pasted vlr.gg URL.
#
#   powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add "champions 2026"
#       Same, but resolves the id by searching vlr.gg for the text.
#
#   powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -EventIds 2765,2977
#       Force a re-scrape of specific events already in events.json (bypasses their cache).
param(
    [string[]]$Add,
    [string[]]$EventIds,
    [string]$EventsFile = "$PSScriptRoot\events.json",
    [string]$OutFile = "$PSScriptRoot\events.js",
    [string]$CacheDir = "$PSScriptRoot\.cache",
    [int]$MinRounds = 0
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
. "$PSScriptRoot\scrape-lib.ps1"

$EventIds = Split-CommaList $EventIds | ForEach-Object { [int]$_ }

$ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"
$session = $null
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir | Out-Null }

function Invoke-Vlr([string]$url) {
    if ($null -eq $script:session) {
        $r = Invoke-WebRequest -Uri $url -UserAgent $ua -SessionVariable s -UseBasicParsing
        $script:session = $s
    } else {
        $r = Invoke-WebRequest -Uri $url -UserAgent $ua -WebSession $script:session -UseBasicParsing
    }
    return $r
}

# Accepts a numeric id, a vlr.gg event URL, or free-text to search for.
function Resolve-EventCode([string]$code) {
    if ($code -match '/event/(?:stats/)?(\d+)') { return @{ id = [int]$Matches[1]; name = $null } }
    if ($code -match '^\d+$') { return @{ id = [int]$code; name = $null } }

    $q = [uri]::EscapeDataString($code)
    Write-Host "Searching vlr.gg for '$code' ..."
    $resp = Invoke-Vlr "https://www.vlr.gg/search/?q=$q&type=event"
    if ($resp.Content -match 'href="/search/r/event/(\d+)/idx"[\s\S]{0,400}?search-item-title">\s*([^<]+?)\s*<') {
        $name = ($Matches[2] -replace '\s+', ' ').Trim()
        Write-Host "  -> matched: [$($Matches[1])] $name"
        return @{ id = [int]$Matches[1]; name = $name }
    }
    Write-Warning "No vlr.gg event found for '$code' -- skipping."
    return $null
}

function Get-EventTitle([string]$html) {
    if ($html -match '<title>\s*([\s\S]*?)\s*:\s*Player Performance and Stats') {
        return ($Matches[1] -replace '\s+', ' ').Trim()
    }
    return $null
}

function Scrape-Event($ev) {
    Write-Host "Fetching event $($ev.id) - $($ev.name) ..."
    $players = @()
    $page = 1
    $name = $ev.name
    while ($true) {
        $url = "https://www.vlr.gg/event/stats/$($ev.id)?tab=overview&min_rounds=$MinRounds&page=$page"
        $resp = Invoke-Vlr $url
        if ($page -eq 1 -and -not $name) { $name = Get-EventTitle $resp.Content }
        $rows = Parse-PlayerRows $resp.Content
        if ($rows.Count -eq 0) { break }
        $players += $rows
        if ($resp.Content -notmatch ('page=' + ($page + 1))) { break }
        $page++
        Start-Sleep -Milliseconds 800
    }
    if (-not $name) { $name = "Event $($ev.id)" }
    Write-Host "  -> $($players.Count) players"

    $cached = [pscustomobject]@{
        id      = $ev.id
        name    = $name
        players = $players
        scraped = (Get-Date).ToString("yyyy-MM-dd HH:mm")
    }
    $cached | ConvertTo-Json -Depth 8 -Compress | Set-Content -Path "$CacheDir\event_$($ev.id).json" -Encoding UTF8
    Start-Sleep -Milliseconds 800   # be polite to vlr.gg between events
    return $name
}

# ---- load the registry ----
$registry = @()
if (Test-Path $EventsFile) {
    # NB: don't wrap "Get-Content | ConvertFrom-Json" directly in @(...) -- ConvertFrom-Json
    # emits the whole parsed array as a single pipeline object, so @() around the pipeline
    # captures it as a 1-element array (containing the real array). Materialize first, then array-wrap.
    $registry = Get-Content $EventsFile -Raw | ConvertFrom-Json
    $registry = @($registry)
}

# ---- resolve -Add codes, registering any new events ----
$addedIds = @()
foreach ($code in ($Add | ForEach-Object { $_ -split ',' } | Where-Object { $_.Trim() })) {
    $resolved = Resolve-EventCode $code.Trim()
    if (-not $resolved) { continue }
    $existing = $registry | Where-Object { $_.id -eq $resolved.id }
    if ($existing) {
        Write-Host "Event $($resolved.id) already tracked: $($existing.name)"
    } else {
        $name = $resolved.name
        if (-not $name) {
            $probe = Invoke-Vlr "https://www.vlr.gg/event/stats/$($resolved.id)?tab=overview"
            $name = Get-EventTitle $probe.Content
        }
        if (-not $name) { $name = "Event $($resolved.id)" }
        $registry += [pscustomobject]@{ id = $resolved.id; name = $name }
        Write-Host "Added to events.json: [$($resolved.id)] $name"
    }
    $addedIds += $resolved.id
}
if ($Add) {
    $registry = $registry | Sort-Object id
    $registry | ConvertTo-Json -Depth 4 | Set-Content -Path $EventsFile -Encoding UTF8
}

if ($registry.Count -eq 0) { Write-Error "events.json is empty and no -Add codes resolved. Nothing to do."; exit 1 }

# ---- decide which events to force re-scrape this run ----
$forceIds = @()
if ($addedIds)  { $forceIds += $addedIds }
if ($EventIds)  { $forceIds += $EventIds }
if (-not $Add -and -not $EventIds) { $forceIds += $registry.id }   # no flags = refresh everything
$forceIds = $forceIds | Select-Object -Unique

foreach ($id in $forceIds) {
    $ev = $registry | Where-Object { $_.id -eq $id }
    if (-not $ev) { Write-Warning "id $id isn't in events.json -- skipping (add it with -Add first)."; continue }
    Scrape-Event $ev | Out-Null
}

# self-heal: make sure every registry event has a cache entry, even if this run didn't target it
foreach ($ev in $registry) {
    if (-not (Test-Path "$CacheDir\event_$($ev.id).json")) { Scrape-Event $ev | Out-Null }
}

# ---- rebuild events.js from the cache, in registry order ----
$events = foreach ($ev in $registry) {
    $f = "$CacheDir\event_$($ev.id).json"
    if (Test-Path $f) { Get-Content $f -Raw | ConvertFrom-Json }
}

$data = [pscustomobject]@{
    scraped = (Get-Date).ToString("yyyy-MM-dd HH:mm")
    events  = $events
}
$json = $data | ConvertTo-Json -Depth 8 -Compress
[IO.File]::WriteAllText($OutFile, "window.VLR_EVENTS = $json;", (New-Object Text.UTF8Encoding($false)))
Write-Host "Wrote $OutFile ($($events.Count) events, $(($events | ForEach-Object {$_.players.Count} | Measure-Object -Sum).Sum) player-event rows)"
