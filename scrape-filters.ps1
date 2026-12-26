# Scrapes map- and agent-filtered player stats from vlr.gg into filters.js.
#
# These are additional slices layered on top of events.json/events.js: vlr.gg can
# filter an event's stats table down to just one map or one agent, and this script
# fetches + caches those slices (.cache\slice_<eventId>_<kind>_<key>.json) so the
# app's Map/Agent filters can aggregate across ticked events the same way the base
# event data does.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scrape-filters.ps1
#       Scrape every map in maps.json for every event in events.json.
#       (Agents are NOT scraped by default -- there are ~28 of them, so it's opt-in.)
#
#   powershell -ExecutionPolicy Bypass -File scrape-filters.ps1 -Agents jett,raze,omen
#       Scrape specific agents for every tracked event.
#
#   powershell -ExecutionPolicy Bypass -File scrape-filters.ps1 -Agents all
#       Scrape every known agent (slow -- ~28 x number-of-events requests).
#
#   powershell -ExecutionPolicy Bypass -File scrape-filters.ps1 -Maps ascent,bind -EventIds 2765
#       Scrape specific maps for specific events only.
param(
    [string[]]$Maps,
    [string[]]$Agents,
    [string[]]$EventIds,
    [string]$EventsFile = "$PSScriptRoot\events.json",
    [string]$MapsFile = "$PSScriptRoot\maps.json",
    [string]$AgentsFile = "$PSScriptRoot\agents.json",
    [string]$OutFile = "$PSScriptRoot\filters.js",
    [string]$CacheDir = "$PSScriptRoot\.cache",
    [int]$MinRounds = 0
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
. "$PSScriptRoot\scrape-lib.ps1"

$Maps = Split-CommaList $Maps
$Agents = Split-CommaList $Agents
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

# ---- load registries (see scrape-events.ps1 for why this two-step load matters:
# wrapping "Get-Content | ConvertFrom-Json" directly in @(...) mis-nests JSON arrays) ----
$events = Get-Content $EventsFile -Raw | ConvertFrom-Json
$events = @($events)
$mapCatalog = @()
if (Test-Path $MapsFile) { $mapCatalog = Get-Content $MapsFile -Raw | ConvertFrom-Json; $mapCatalog = @($mapCatalog) }
$agentCatalog = @()
if (Test-Path $AgentsFile) { $agentCatalog = Get-Content $AgentsFile -Raw | ConvertFrom-Json; $agentCatalog = @($agentCatalog) }

if ($EventIds) { $events = $events | Where-Object { $EventIds -contains $_.id } }
if ($events.Count -eq 0) { Write-Error "No matching events."; exit 1 }

function Scrape-Slice($ev, [string]$kind, [string]$key, [string]$label, [string]$queryParam) {
    $cacheFile = "$CacheDir\slice_$($ev.id)_${kind}_$key.json"
    Write-Host "Fetching $($ev.name) / $kind=$label ..."
    $players = @()
    $page = 1
    while ($true) {
        $url = "https://www.vlr.gg/event/stats/$($ev.id)?tab=overview&$queryParam&min_rounds=$MinRounds&page=$page"
        $resp = Invoke-Vlr $url
        $rows = Parse-PlayerRows $resp.Content
        if ($rows.Count -eq 0) { break }
        $players += $rows
        if ($resp.Content -notmatch ('page=' + ($page + 1))) { break }
        $page++
        Start-Sleep -Milliseconds 500
    }
    Write-Host "  -> $($players.Count) players"
    $cached = [pscustomobject]@{ eventId = $ev.id; kind = $kind; key = $key; label = $label; players = $players }
    $cached | ConvertTo-Json -Depth 8 -Compress | Set-Content -Path $cacheFile -Encoding UTF8
    Start-Sleep -Milliseconds 500   # be polite to vlr.gg
}

# ---- decide what to scrape this run ----
$mapTargets = @()
if ($Maps) {
    foreach ($m in $Maps) {
        $entry = $mapCatalog | Where-Object { $_.key -eq $m.ToLower() -or $_.label -eq $m }
        if ($entry) { $mapTargets += $entry } else { Write-Warning "Unknown map '$m' -- check maps.json" }
    }
} elseif (-not $Agents) {
    $mapTargets = $mapCatalog   # default run with no flags: every catalog map
}

$agentTargets = @()
if ($Agents) {
    if ($Agents -contains "all") {
        $agentTargets = $agentCatalog
    } else {
        foreach ($a in $Agents) {
            $entry = $agentCatalog | Where-Object { $_.key -eq $a.ToLower() -or $_.label -eq $a }
            if ($entry) { $agentTargets += $entry } else { Write-Warning "Unknown agent '$a' -- check agents.json" }
        }
    }
}

if ($mapTargets.Count -eq 0 -and $agentTargets.Count -eq 0) { Write-Error "Nothing to scrape."; exit 1 }

foreach ($ev in $events) {
    foreach ($m in $mapTargets)   { Scrape-Slice $ev "map"   $m.key $m.label "map_id=$($m.id)" }
    foreach ($a in $agentTargets) { Scrape-Slice $ev "agent" $a.key $a.label "agent=$($a.key)" }
}

# ---- rebuild filters.js from every cached slice (so a partial run never drops earlier ones) ----
$slices = @()
if (Test-Path $CacheDir) {
    $slices = Get-ChildItem "$CacheDir\slice_*.json" | ForEach-Object { Get-Content $_.FullName -Raw | ConvertFrom-Json }
}

$data = [pscustomobject]@{
    scraped = (Get-Date).ToString("yyyy-MM-dd HH:mm")
    slices  = $slices
}
$json = $data | ConvertTo-Json -Depth 8 -Compress
[IO.File]::WriteAllText($OutFile, "window.VLR_FILTERS = $json;", (New-Object Text.UTF8Encoding($false)))
Write-Host "Wrote $OutFile ($($slices.Count) slices, $(($slices | ForEach-Object {$_.players.Count} | Measure-Object -Sum).Sum) player-slice rows)"
