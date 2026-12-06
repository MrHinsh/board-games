Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-JsonFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [object]$Default = @()
    )

    if (-not (Test-Path $Path)) {
        return $Default
    }

    $raw = Get-Content -Path $Path -Raw
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $Default
    }

    return ($raw | ConvertFrom-Json)
}

function Write-JsonFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [object]$Value
    )

    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $Value | ConvertTo-Json -Depth 20 | Set-Content -Path $Path -Encoding UTF8
}

function Get-TierOrder {
    return @('S', 'A', 'B', 'C', 'D', 'F', 'U', 'X')
}

function Test-IsNonRankedTier {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Tier
    )

    return $Tier -in @('U', 'X')
}

function Get-TierSortWeight {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Tier
    )

    $index = [array]::IndexOf((Get-TierOrder), $Tier)
    if ($index -lt 0) {
        return 999
    }

    return $index
}

function Get-TierLabelFromBucket {
    param(
        [Parameter(Mandatory = $true)]
        [int]$Bucket
    )

    switch ($Bucket) {
        10 { return 'S' }
        9 { return 'A' }
        8 { return 'B' }
        7 { return 'C' }
        6 { return 'D' }
        { $_ -ge 1 -and $_ -le 5 } { return 'F' }
        default { return 'U' }
    }
}

function Get-TierRankingGroupKey {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Tier,

        [Parameter(Mandatory = $true)]
        [int]$SourceBucket
    )

    # F is ranked per band (4.x apart from 3.x...), so a game rated 4 is never ordered below a 1.
    if ($Tier -eq 'X') {
        return 'X'
    }

    return "$Tier|$SourceBucket"
}

function Get-InitialBucketFromRating {
    param(
        [Parameter(Mandatory = $true)]
        [double]$Rating,

        [int]$ExistingBucket = -1
    )

    if ($ExistingBucket -ge 0) {
        return $ExistingBucket
    }

    if ($Rating -le 0) {
        return 0
    }

    # A rating sits in the band that contains it: 6 and 6.9 are both 6.x (bucket 7, tier C).
    return [int][math]::Min(10, [math]::Floor($Rating) + 1)
}

# The number to aim for: the operator's own given rating, else the game's current rating.
function Get-TargetRating {
    param([Parameter(Mandatory = $true)]$Item)
    $p = $Item.PSObject.Properties['given_rating']
    if ($p -and $null -ne $p.Value -and "$($p.Value)" -ne '') { return [double]$p.Value }
    return [double]$Item.current_rating
}

# Option A: each game gets its target, capped just below the game ranked above it, and kept
# inside its band. Order is the operator's; numbers move only where order disagrees.
function Get-CappedRatings {
    param([Parameter(Mandatory = $true)][object[]]$Ordered)
    $previous = [double]::MaxValue
    foreach ($item in $Ordered) {
        $bucket = [int]$item.source_bucket
        # F is "below 5": each game keeps its own number anywhere from 1 to 4.999.
        if ([string]$item.tier -eq 'F') { $floor = 1.0; $ceiling = 4.999 }
        else {
            $floor = [double][math]::Max($bucket - 1, 1)
            $ceiling = if ($bucket -ge 10) { 9.999 } else { $bucket - 0.001 }
        }
        $value = [math]::Min((Get-TargetRating -Item $item), $previous - 0.001)
        $value = [math]::Round([math]::Max($floor, [math]::Min($ceiling, $value)), 3)
        $previous = $value
        $value
    }
}

function Convert-TierRankToBggRating {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Tier,

        [Parameter(Mandatory = $true)]
        [int]$SourceBucket,

        [Parameter(Mandatory = $true)]
        [int]$RankInTier,

        [Parameter(Mandatory = $true)]
        [int]$TierCount
    )

    if ($Tier -eq 'U') {
        return 0.0
    }

    if ($Tier -eq 'X') {
        throw 'Tier X is an exit tier and is excluded from rating conversion.'
    }

    if ($TierCount -lt 1) {
        throw 'TierCount must be at least 1.'
    }

    if ($RankInTier -lt 1 -or $RankInTier -gt $TierCount) {
        throw 'RankInTier must be within 1..TierCount.'
    }

    if ($Tier -eq 'F') {
        $fBase = 1.0
        $fWidth = 3.999
        if ($TierCount -eq 1) {
            return [math]::Round(($fBase + $fWidth), 3)
        }

        $fFraction = (($TierCount - $RankInTier) / ($TierCount - 1)) * $fWidth
        return [math]::Round(($fBase + $fFraction), 3)
    }

    $baseBand = [math]::Max($SourceBucket - 1, 1)
    if ($TierCount -eq 1) {
        return [math]::Round(($baseBand + 0.999), 3)
    }

    $fraction = (($TierCount - $RankInTier) / ($TierCount - 1)) * 0.999
    return [math]::Round(($baseBand + $fraction), 3)
}

function Get-BggGameUrl {
    param(
        [Parameter(Mandatory = $true)]
        [int]$GameId
    )

    return "https://boardgamegeek.com/boardgame/$GameId"
}

function Get-CanonicalGameMap {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CanonicalPath
    )

    $items = @(Read-JsonFile -Path $CanonicalPath -Default @())
    $map = @{}
    foreach ($item in $items) {
        $map[[int]$item.bgg_id] = $item
    }

    return $map
}

function Get-EquivalentGamesConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $items = @(Read-JsonFile -Path $Path -Default @())
    $aliasToPrimary = @{}
    $groupByPrimary = @{}

    foreach ($item in $items) {
        $primaryId = if ($item.PSObject.Properties['primary_bgg_id']) { [int]$item.primary_bgg_id } else { 0 }
        if ($primaryId -le 0) {
            throw "Equivalent games entry is missing a valid primary_bgg_id in $Path"
        }

        $ids = [System.Collections.Generic.List[int]]::new()
        [void]$ids.Add($primaryId)

        foreach ($linkedId in @($item.linked_bgg_ids)) {
            $normalizedId = [int]$linkedId
            if ($normalizedId -le 0) {
                continue
            }

            if ($normalizedId -eq $primaryId) {
                continue
            }

            [void]$ids.Add($normalizedId)
        }

        $groupIds = @($ids | Select-Object -Unique)
        foreach ($groupId in $groupIds) {
            if ($aliasToPrimary.ContainsKey($groupId) -and $aliasToPrimary[$groupId] -ne $primaryId) {
                throw "Equivalent game id $groupId is assigned to multiple primary ids in $Path"
            }

            $aliasToPrimary[$groupId] = $primaryId
        }

        $groupByPrimary[$primaryId] = $groupIds
    }

    [pscustomobject]@{
        AliasToPrimary = $aliasToPrimary
        GroupByPrimary = $groupByPrimary
    }
}

function Resolve-EquivalentGameId {
    param(
        [Parameter(Mandatory = $true)]
        [int]$GameId,

        [Parameter(Mandatory = $true)]
        [object]$EquivalentGames
    )

    if ($EquivalentGames.AliasToPrimary.ContainsKey($GameId)) {
        return [int]$EquivalentGames.AliasToPrimary[$GameId]
    }

    return $GameId
}

function Get-EquivalentGameIds {
    param(
        [Parameter(Mandatory = $true)]
        [int]$GameId,

        [Parameter(Mandatory = $true)]
        [object]$EquivalentGames
    )

    $primaryId = Resolve-EquivalentGameId -GameId $GameId -EquivalentGames $EquivalentGames
    if ($EquivalentGames.GroupByPrimary.ContainsKey($primaryId)) {
        return @($EquivalentGames.GroupByPrimary[$primaryId])
    }

    return @($primaryId)
}

function Import-TabularData {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path $Path)) {
        throw "Input file not found: $Path"
    }

    $extension = [System.IO.Path]::GetExtension($Path)
    switch ($extension.ToLowerInvariant()) {
        '.csv' {
            return @(Import-Csv -Path $Path)
        }
        '.json' {
            return @(Read-JsonFile -Path $Path -Default @())
        }
        default {
            throw "Unsupported import format: $extension"
        }
    }
}
