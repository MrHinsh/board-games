# Sets (or clears, with -Rating 0) the personal rating on every collection row of one game, then
# reads each row back from the live collection page. Waits and retries when BGG rate-limits.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$Username,

    [Parameter(Mandatory = $true)]
    [int]$GameId,

    [Parameter(Mandatory = $true)]
    [ValidateRange(0, 10)]
    [decimal]$Rating,

    [string]$Endpoint = 'https://boardgamegeek.com',
    [string]$Cookie,
    [string]$SessionFile = '.\.local\secrets\bgg-session.json',

    # Create a rating-only collection row when the game has none (played but never collected).
    [switch]$AddToCollection
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../collection/BggCollectionWeb.ps1')

$session = New-BggWebSession -Username $Username -Cookie $Cookie -SessionFile $SessionFile -Endpoint $Endpoint
$ratingText = if ($Rating -eq 0) { '' } else { $Rating.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }
$wanted = if ($Rating -eq 0) { $null } else { [double]$Rating }

$rows = @(Get-BggCollectionRows -Session $session -GameId $GameId)
$before = @($rows | ForEach-Object { $_.Rating })
if ($rows.Count -eq 0) {
    if (-not $AddToCollection -or $Rating -eq 0) {
        throw "Game $GameId is not in $($session.Username)'s BGG collection. Use -AddToCollection to create a rating-only row."
    }
    if (-not $PSCmdlet.ShouldProcess("game $GameId", "Add a rating-only collection row rated $ratingText")) {
        return [pscustomobject]@{ GameId = $GameId; WouldAdd = $true; RatingRequested = $wanted }
    }
    # An empty collid makes BGG create a row holding just the rating (not owned, wanted or for trade).
    Save-BggEditForm -Session $session -Form ([ordered]@{ fieldname = 'rating'; collid = ''; objecttype = 'thing'; objectid = "$GameId"; rating = $ratingText })
} else {
    foreach ($row in $rows) {
        if ($row.Rating -eq $wanted) { continue }
        if (-not $PSCmdlet.ShouldProcess("game $GameId (collid $($row.CollId))", "Set rating $($row.Rating) -> $ratingText")) { continue }
        Save-BggEditForm -Session $session -Form ([ordered]@{ fieldname = 'rating'; collid = "$($row.CollId)"; objecttype = 'thing'; objectid = "$GameId"; rating = $ratingText })
    }
}

if ($WhatIfPreference) {
    return [pscustomobject]@{ GameId = $GameId; RatingBefore = $before; RatingRequested = $wanted }
}

$after = @(Get-BggCollectionRows -Session $session -GameId $GameId)
$bad = @($after | Where-Object { $_.Rating -ne $wanted })
if ($after.Count -eq 0 -or $bad.Count -gt 0) {
    throw "BGG read-back for game $GameId shows [$((@($after | ForEach-Object { $_.Rating }) -join ', '))], not $ratingText."
}

[pscustomobject]@{
    StatusCode = 200
    GameId = $GameId
    CollectionId = $after[0].CollId
    CollectionIds = @($after | ForEach-Object { $_.CollId })
    CollectionItemCount = $after.Count
    RatingBefore = if ($before.Count) { $before[0] } else { $null }
    RatingRequested = $wanted
    RatingAfter = $after[0].Rating
}
