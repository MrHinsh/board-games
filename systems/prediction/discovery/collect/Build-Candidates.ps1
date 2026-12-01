Set-StrictMode -Version Latest

# Builds a candidates CSV (same columns as games.csv, rating 0) for any BGG ids, entirely from the
# raw thing XML snapshots. Fetches missing snapshots first.

function ConvertFrom-DiscoveryThingXml {
    param([Parameter(Mandatory = $true)]$Item, [string]$FalDir = '')

    # Not every record has every element; read children by name so StrictMode doesn't throw.
    $child = { param($name) @($Item.ChildNodes | Where-Object { $_.LocalName -eq $name }) }
    $links = & $child 'link'
    $names = { param($type) @($links | Where-Object { $_.type -eq $type } | ForEach-Object { [string]$_.value }) }
    $primary = @(& $child 'name' | Where-Object { $_.type -eq 'primary' }) | Select-Object -First 1
    $best = 0; $rec = @()
    $poll = @(& $child 'poll' | Where-Object { $_.name -eq 'suggested_numplayers' }) | Select-Object -First 1
    if ($poll) {
        $bestVotes = -1
        foreach ($res in @($poll.results)) {
            if ([string]$res.numplayers -notmatch '^\d+$') { continue }
            $n = [int]$res.numplayers
            $v = @{}; foreach ($x in @($res.result)) { $v[[string]$x.value] = [int]$x.numvotes }
            $b = [int]$v['Best']; $ok = $b + [int]$v['Recommended']; $no = [int]$v['Not Recommended']
            if ($b -gt $bestVotes -and $b -gt 0) { $bestVotes = $b; $best = $n }
            if ($ok -gt 0 -and $ok -gt $no) { $rec += $n }
        }
    }
    $ratings = $Item.statistics.ratings
    $val = { param($name) $n = @(& $child $name) | Select-Object -First 1; if ($n) { [string]$n.value } else { '0' } }
    [pscustomobject][ordered]@{
        bgg_id          = [int]$Item.id
        name            = $(if ($primary) { [string]$primary.value } else { '' })
        rating          = 0
        year            = [int](& $val 'yearpublished')
        weight          = [double]$ratings.averageweight.value
        min_players     = [int](& $val 'minplayers')
        max_players     = [int](& $val 'maxplayers')
        play_time       = [int](& $val 'playingtime')
        bgg_average     = [double]$ratings.average.value
        num_ratings     = [int]$ratings.usersrated.value
        designers       = (& $names 'boardgamedesigner') -join '|'
        publisher       = ''
        mechanics       = (& $names 'boardgamemechanic') -join '|'
        categories      = (& $names 'boardgamecategory') -join '|'
        owned           = $false
        publishers      = (& $names 'boardgamepublisher' | Where-Object { $_ -ne '(Unknown)' }) -join '|'
        artists         = (& $names 'boardgameartist' | Where-Object { $_ -ne '(Uncredited)' }) -join '|'
        families        = (& $names 'boardgamefamily' | Where-Object { $_ -notmatch '^(Admin|Digital Implementations|Crowdfunding):' }) -join '|'
        domains         = (@($ratings.ranks.rank | Where-Object { $_.type -eq 'family' } | ForEach-Object { [string]$_.name })) -join '|'
        best_players    = $best
        rec_min_players = $(if ($rec.Count) { ($rec | Measure-Object -Minimum).Minimum } else { 0 })
        rec_max_players = $(if ($rec.Count) { ($rec | Measure-Object -Maximum).Maximum } else { 0 })
        description     = $(
            $d = @(& $child 'description') | Select-Object -First 1
            if ($d) { ([System.Net.WebUtility]::HtmlDecode([string]$d.InnerText) -replace '\s+', ' ').Trim() } else { '' })
        fans_also_like  = $(
            $falPath = if ($FalDir) { Join-Path $FalDir "$([int]$Item.id).json" } else { '' }
            if ($falPath -and (Test-Path $falPath)) { (@((Get-Content $falPath -Raw | ConvertFrom-Json).recs) -join '|') } else { '' })
        num_weights     = [int]([string]$Item.SelectSingleNode('statistics/ratings/numweights/@value')?.Value)
        num_comments    = [int]([string]$Item.SelectSingleNode('statistics/ratings/numcomments/@value')?.Value)
        expansions      = @($links | Where-Object { $_.type -eq 'boardgameexpansion' -and $_.GetAttribute('inbound') -ne 'true' }).Count
    }
}

function New-DiscoveryCandidates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][int[]]$Ids,
        [Parameter(Mandatory = $true)][string]$OutPath,
        [string]$RawDir = 'data/raw/discovery/thing'
    )
    . (Join-Path $PSScriptRoot 'Collect-ThingXml.ps1')
    . (Join-Path $PSScriptRoot 'Collect-FansAlsoLike.ps1')
    Invoke-DiscoveryCollectThings -Ids $Ids -RawDir $RawDir
    $falDir = Join-Path (Split-Path $RawDir -Parent) 'fal'
    Invoke-DiscoveryCollectFansAlsoLike -Ids $Ids -RawDir $falDir
    $rows = foreach ($id in ($Ids | Sort-Object -Unique)) {
        $path = Join-Path $RawDir "$id.xml"
        if (-not (Test-Path $path)) { Write-Warning "No BGG record for $id; skipped."; continue }
        ConvertFrom-DiscoveryThingXml -Item ([xml](Get-Content $path -Raw)).item -FalDir $falDir
    }
    $dir = Split-Path -Parent $OutPath
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    @($rows) | Export-Csv -Path $OutPath -Encoding UTF8
}
