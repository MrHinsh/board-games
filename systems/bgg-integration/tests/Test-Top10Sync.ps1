# Offline tests for the profile Top 10 sync: wanted list, editor parsing, plan. Never calls BGG.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../top10/Top10Helpers.ps1')

function Assert-Equal($Actual, $Expected, $Label) {
    if ("$Actual" -ne "$Expected") { throw "$Label`n expected: [$Expected]`n actual:   [$Actual]" }
}

$dir = Join-Path ([IO.Path]::GetTempPath()) ("top10-" + [guid]::NewGuid())
New-Item -ItemType Directory $dir | Out-Null
try {
    @(
        @{ bgg_id = 1; name = 'Base'; rating = 9.9 }, @{ bgg_id = 2; name = 'Deluxe'; rating = 9.9 },
        @{ bgg_id = 3; name = 'Three'; rating = 9.5 }, @{ bgg_id = 4; name = 'Four'; rating = 8.0 },
        @{ bgg_id = 5; name = 'Unrated'; rating = 0 }
    ) | ConvertTo-Json | Set-Content (Join-Path $dir 'games.json')
    '[{"primary_bgg_id":2,"linked_bgg_ids":[1]}]' | Set-Content (Join-Path $dir 'eq.json')

    $w = @(Get-WantedTop10 -CanonicalPath (Join-Path $dir 'games.json') -EquivalentPath (Join-Path $dir 'eq.json') -Top 3)
    Assert-Equal (($w | ForEach-Object bgg_id) -join ',') '2,3,4' 'editions collapse to the primary; unrated left out'

    $current = @([pscustomobject]@{ ListId = '11'; BggId = 1 }, [pscustomobject]@{ ListId = '12'; BggId = 9 })
    $w = @(Resolve-Top10Editions -Current $current -Wanted $w)
    Assert-Equal (($w | ForEach-Object bgg_id) -join ',') '1,3,4' 'edition already on the profile is kept'

    $p = Get-Top10Plan -Current $current -Wanted $w
    Assert-Equal (($p.Remove | ForEach-Object BggId) -join ',') '9' 'game no longer wanted is removed'
    Assert-Equal (($p.Add | ForEach-Object bgg_id) -join ',') '3,4' 'missing games are added'
    Assert-Equal $p.Changed $true 'changed'
    $same = @(1, 3, 4) | ForEach-Object { [pscustomobject]@{ ListId = "$_"; BggId = $_ } }
    Assert-Equal (Get-Top10Plan -Current $same -Wanted $w).Changed $false 'same order is no change'

    $html = "<div id='toplistitem_501'>`n<a href=""/boardgame/229853/teo"">T</a></div><div id='toplistitem_502'>`n<a href=""/boardgame/82222/xia"">X</a></div>"
    $e = @(Get-ProfileTop10 -Html $html)
    Assert-Equal (($e | ForEach-Object { "$($_.ListId):$($_.BggId)" }) -join ',') '501:229853,502:82222' 'editor page parsed in order'
} finally {
    Remove-Item $dir -Recurse -Force
}
Write-Host 'Test-Top10Sync: all passed'
