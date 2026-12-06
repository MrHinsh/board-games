Set-StrictMode -Version Latest

# The operator's top N rated base games, highest rating first. Expansions are left out, and
# duplicate editions count once (the higher-rated row), matching the top-10 report.
function Get-WantedTop10 {
    param([string]$CanonicalPath, [string]$EquivalentPath, [int]$Top = 10, [scriptblock]$Filter = { $true })
    $games = @(Get-Content $CanonicalPath -Raw | ConvertFrom-Json)
    $rated = @($games | Where-Object {
            $_.PSObject.Properties['rating'] -and $null -ne $_.rating -and [double]$_.rating -gt 0 -and
            -not ($_.PSObject.Properties['is_expansion'] -and $_.is_expansion) -and
            -not ($_.PSObject.Properties['subtype'] -and $_.subtype -eq 'boardgameexpansion')
        } | Where-Object $Filter)
    # Editions listed as equivalent count as one game: [primary, linked...].
    $group = @{}
    if ($EquivalentPath -and (Test-Path $EquivalentPath)) {
        foreach ($e in @(Get-Content $EquivalentPath -Raw | ConvertFrom-Json)) {
            $ids = @([int]$e.primary_bgg_id) + @($e.linked_bgg_ids | ForEach-Object { [int]$_ })
            foreach ($id in $ids) { $group[$id] = $ids }
        }
    }
    $seen = @{}
    $out = foreach ($g in ($rated | Sort-Object { [double]$_.rating } -Descending)) {
        $ids = if ($group.ContainsKey([int]$g.bgg_id)) { $group[[int]$g.bgg_id] } else { @([int]$g.bgg_id) }
        if ($seen.ContainsKey($ids[0])) { continue }
        $seen[$ids[0]] = $true
        [pscustomobject]@{ bgg_id = $ids[0]; name = $g.name; rating = [double]$g.rating; members = $ids }
    }
    return @($out | Select-Object -First $Top)
}

# Any edition of a wanted game already on the profile stays, so editions never churn.
function Resolve-Top10Editions {
    param([object[]]$Current, [object[]]$Wanted)
    $have = @($Current | ForEach-Object { [int]$_.BggId })
    foreach ($w in $Wanted) {
        $onProfile = @($w.members | Where-Object { $_ -in $have })
        if ($onProfile.Count) { $w.bgg_id = $onProfile[0] }
        $w
    }
}

# Reads the profile Top 10 editor page: list entry id and BGG id, in order.
function Get-ProfileTop10 {
    param([Parameter(Mandatory)][string]$Html)
    foreach ($m in [regex]::Matches($Html, "(?s)<div id='toplistitem_(\d+)'>.*?href=""/boardgame(?:expansion)?/(\d+)/")) {
        [pscustomobject]@{ ListId = $m.Groups[1].Value; BggId = [int]$m.Groups[2].Value }
    }
}

function Get-Top10Plan {
    param([object[]]$Current, [Parameter(Mandatory)][object[]]$Wanted)
    $wantIds = @($Wanted | ForEach-Object { [int]$_.bgg_id })
    $haveIds = @($Current | ForEach-Object { [int]$_.BggId })
    [pscustomobject]@{
        Remove  = @($Current | Where-Object { [int]$_.BggId -notin $wantIds })
        Add     = @($Wanted | Where-Object { [int]$_.bgg_id -notin $haveIds })
        Changed = (($haveIds -join ',') -ne ($wantIds -join ','))
    }
}
