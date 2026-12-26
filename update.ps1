# Incremental refresh, used by .github/workflows/update-data.yml (also runs locally).
#
# Re-scrapes every tracked event's overall stats, then re-scrapes map/agent slices
# only for events whose numbers changed. Fails (so nothing gets committed) if the
# new data is suspiciously smaller than what was there before.
$ErrorActionPreference = "Stop"
$cache = "$PSScriptRoot\.cache"

function Get-Snapshot {
    $snap = @{}
    foreach ($f in Get-ChildItem "$cache\event_*.json", "$cache\slice_*.json" -ErrorAction SilentlyContinue) {
        $j = Get-Content $f.FullName -Raw | ConvertFrom-Json
        $snap[$f.Name] = [pscustomobject]@{
            count = @($j.players).Count
            json  = (ConvertTo-Json @($j.players) -Depth 8 -Compress)
        }
    }
    return $snap
}

function Assert-NotShrunk($before, $after) {
    foreach ($name in $before.Keys) {
        $old = $before[$name].count
        if ($old -ge 10 -and $after[$name].count -lt $old * 0.8) {
            throw "$name went from $old to $($after[$name].count) players: blocked or page changed. Not publishing."
        }
    }
}

$before = Get-Snapshot
& "$PSScriptRoot\scrape-events.ps1"
$after = Get-Snapshot
Assert-NotShrunk $before $after

$changed = @(Get-ChildItem "$cache\event_*.json" | Where-Object {
    -not $before.ContainsKey($_.Name) -or $before[$_.Name].json -cne $after[$_.Name].json
} | ForEach-Object { [int]($_.BaseName -replace 'event_', '') })

if ($changed.Count -gt 0) {
    Write-Host "Changed events: $($changed -join ', ') -- refreshing map and agent slices"
    $ids = [string[]]$changed
    & "$PSScriptRoot\scrape-filters.ps1" -EventIds $ids
    & "$PSScriptRoot\scrape-filters.ps1" -EventIds $ids -Agents all
    Assert-NotShrunk $before (Get-Snapshot)
} else {
    Write-Host "No stat changes."
}

if ($env:GITHUB_OUTPUT) { "changed=$($changed.Count -gt 0)".ToLower() | Out-File $env:GITHUB_OUTPUT -Append -Encoding ascii }
