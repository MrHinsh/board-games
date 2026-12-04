# Keeps the operator's "Top 10" GeekLists (lists.json) equal to their own ratings.
# Each list is the top 10 rated base games matching the list's rule; nothing is chosen or
# reordered by any other signal. A list with no geeklistId is created as a draft and its id is
# written back to lists.json; publishing a draft is left to the operator. -WhatIf previews.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ListsPath = (Join-Path $PSScriptRoot 'lists.json'),
    [string]$CanonicalPath = '.\data\working\canonical\games.json',
    [string]$EquivalentPath = '.\data\working\canonical\equivalent-games.json',
    [string]$SessionFile = '.\.local\secrets\bgg-session.json',
    [string]$Only,
    [int]$Top = 10
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../comments/CommentHelpers.ps1')
. (Join-Path $PSScriptRoot 'GeekListHelpers.ps1')

$api = 'https://api.geekdo.com/api'
$defs = @(Get-Content $ListsPath -Raw | ConvertFrom-Json)
if ($Only) { $defs = @($defs | Where-Object key -eq $Only) }
# A year list ("until" set) is kept in sync only up to that date, then stays as the year's record.
$today = (Get-Date).Date
$defs = @($defs | Where-Object { -not ($_.PSObject.Properties['until'] -and $_.until -and [datetime]$_.until -lt $today) })

$cookie = Resolve-BggCookieForComments -SessionFile $SessionFile
# The site's own API token for the signed-in user; held in memory only, never printed or stored.
$token = ((Invoke-WebRequest 'https://boardgamegeek.com/api/accounts/current' -Headers @{ Cookie = $cookie }).Content | ConvertFrom-Json).authToken
if (-not $token) { throw 'Could not get a BGG API token. Is the sign-in still valid? Run Login-Bgg.ps1.' }
$headers = @{ Authorization = "GeekAuth $token"; Origin = 'https://boardgamegeek.com' }

function Get-ListItems([int]$Id) {
    $items = @(); $page = 1
    do {
        $r = (Invoke-WebRequest "$api/listitem?listid=$Id&page=$page" -Headers $headers).Content | ConvertFrom-Json
        $items += @($r.data | ForEach-Object { [pscustomobject]@{ ItemId = $_.id; BggId = [int]$_.item.id } })
        $page++
    } while ($items.Count -lt [int]$r.pagination.total -and @($r.data).Count -gt 0)
    return $items
}

$changedLists = $false
$results = foreach ($d in $defs) {
    $wanted = @(Get-WantedTop10 -CanonicalPath $CanonicalPath -EquivalentPath $EquivalentPath -Top $Top -Filter (New-GeekListFilter $d))
    if ($wanted.Count -eq 0) { Write-Warning "$($d.title): no rated games match; skipped."; continue }

    $id = if ($d.geeklistId) { [int]$d.geeklistId } else { 0 }
    if (-not $id) {
        if (-not $PSCmdlet.ShouldProcess($d.title, 'Create draft GeekList')) {
            [pscustomobject]@{ List = $d.title; Created = 'would create'; Steps = @($wanted | ForEach-Object { "add $($_.name)" }) }
            continue
        }
        $create = @{
            name = $d.title; body = $d.description; commentsAllowed = $true; publicAdditionsAllowed = $false
            private = $false; stealth = $false; trade = $false; sortType = 'user'; domains = @('boardgame'); ordinalDirection = 'ascending'
        } | ConvertTo-Json -Compress
        $resp = (Invoke-WebRequest "$api/geeklist" -Method Post -Headers $headers -ContentType 'application/json' -Body $create).Content | ConvertFrom-Json
        $id = [int]$(if ($resp.PSObject.Properties['geeklist']) { $resp.geeklist.id } else { $resp.id })
        $d.geeklistId = $id; $changedLists = $true
    }

    # Any edition already on the list stays, so editions never churn.
    $current = @(Get-ListItems $id)
    $wanted = @(Resolve-Top10Editions -Current $current -Wanted $wanted)
    $steps = @(Get-GeekListSteps -Current $current -Wanted $wanted)
    if ($steps.Count -and $PSCmdlet.ShouldProcess("$($d.title) ($id)", "$($steps.Count) change(s)")) {
        foreach ($s in $steps) {
            if ($s.Op -eq 'remove') {
                Invoke-WebRequest "$api/listitem/$($s.ItemId)" -Method Delete -Headers $headers | Out-Null
            } else {
                $body = @{ body = ''; imageOverridden = $false; imageid = $null; index = $s.Index; item = @{ type = 'thing'; id = "$($s.BggId)" }; rollsEnabled = $false } | ConvertTo-Json -Compress
                Invoke-WebRequest "$api/geeklist/$id/listitem" -Method Post -Headers $headers -ContentType 'application/json' -Body $body | Out-Null
            }
            Start-Sleep -Milliseconds 500
        }
        $final = @(Get-ListItems $id | ForEach-Object { $_.BggId })
        $verified = (($final -join ',') -eq (($wanted | ForEach-Object { [int]$_.bgg_id }) -join ','))
    } else { $verified = $null }
    [pscustomobject]@{
        List = $d.title; GeekListId = $id; Url = "https://boardgamegeek.com/geeklist/$id"
        Steps = @($steps | ForEach-Object { if ($_.Op -eq 'add') { "add #$($_.Index) $($_.Name)" } else { "remove $($_.BggId)" } })
        Verified = $verified
    }
}

if ($changedLists) {
    $all = @(Get-Content $ListsPath -Raw | ConvertFrom-Json)
    foreach ($a in $all) { $m = @($defs | Where-Object key -eq $a.key); if ($m.Count) { $a.geeklistId = $m[0].geeklistId } }
    ConvertTo-Json @($all) -Depth 5 | Set-Content $ListsPath -Encoding utf8
}
$results
