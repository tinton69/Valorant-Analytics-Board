# When invoked via "powershell -File", PowerShell does NOT split a comma-separated
# CLI value ("-EventIds 2765,2988") into multiple array elements -- it arrives as one
# raw string. Worse, binding that raw string straight to an [int[]] parameter runs it
# through culture-aware number parsing, which treats "," as a thousands separator and
# silently mangles "2765,2988" into 27652988. The fix: declare these parameters as
# [string[]] and normalize them through this helper before use.
function Split-CommaList {
    param([string[]]$Values)
    if (-not $Values) { return @() }
    return @($Values | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Shared row-parser for vlr.gg's stats table markup (used by both the pooled
# stats page and per-event stats pages -- the table markup is identical).
function Parse-PlayerRows {
    param([string]$html)

    $players = @()
    $rowMatches = [regex]::Matches($html, '<tr>\s*<td class="mod-player mod-a">(.*?)</tr>', 'Singleline')

    foreach ($m in $rowMatches) {
        $row = $m.Groups[1].Value
        $p = [ordered]@{}

        if ($row -match '<a href="/player/(\d+)/([^"]+)">') { $p.id = [int]$Matches[1]; $p.slug = $Matches[2] }
        if ($row -match 'class="flag mod-([a-z\-]+)"') { $p.country = $Matches[1] } else { $p.country = "" }
        if ($row -match 'st-pl-name text-of">\s*([^<]+?)\s*<') { $p.name = $Matches[1] }
        if ($row -match 'st-pl-country">\s*([^<]*?)\s*<') { $p.team = $Matches[1] } else { $p.team = "" }

        $agents = @()
        foreach ($am in [regex]::Matches($row, 'agents/([a-z0-9\-]+)\.png[\s\S]*?st-agent-n">(\d+)%')) {
            $agents += ,@($am.Groups[1].Value, [int]$am.Groups[2].Value)
        }
        $p.agents = $agents

        function Get-Col([string]$row, [string]$col) {
            if ($row -match ('data-col="' + $col + '"[^>]*>([^<]*)</td>')) { return $Matches[1].Trim() }
            return ""
        }
        function Get-Num([string]$row, [string]$col) {
            $v = Get-Col $row $col
            $v = $v -replace '%',''
            if ($v -eq "") { return $null }
            return [double]$v
        }

        $p.maps  = Get-Num $row "maps"
        $p.rnd   = Get-Num $row "rnd"
        $p.rating = Get-Num $row "rating2"
        $p.acs   = Get-Num $row "acs"
        $p.kd    = Get-Num $row "kd"
        $p.kast  = Get-Num $row "kast"
        $p.adr   = Get-Num $row "adr"
        $p.kpr   = Get-Num $row "kpr"
        $p.apr   = Get-Num $row "apr"
        $p.fkfd  = Get-Num $row "fkfd"
        $p.fkpr  = Get-Num $row "fbpr"
        $p.fdpr  = Get-Num $row "fdpr"
        $p.hs    = Get-Num $row "hsp"
        $p.clp   = Get-Num $row "clp"
        if ($row -match 'st-cl-x">(\d+)</span>/<span class="st-cl-y">(\d+)') {
            $p.clw = [int]$Matches[1]; $p.clt = [int]$Matches[2]
        } else { $p.clw = $null; $p.clt = $null }
        if ($row -match 'data-col="kmax"><a[^>]*>(\d+)') { $p.kmax = [int]$Matches[1] } else { $p.kmax = $null }
        $p.k  = Get-Num $row "k"
        $p.d  = Get-Num $row "d"
        $p.a  = Get-Num $row "a"
        $p.fk = Get-Num $row "fk"
        $p.fd = Get-Num $row "fd"

        if ($p.Contains("id") -and $p.Contains("name")) { $players += [pscustomobject]$p }
    }

    return $players
}
