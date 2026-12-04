# Keeps the BGG profile Top 10 equal to the operator's own top 10 ratings (base games only).
# It mirrors the operator's ratings and never reorders or chooses anything itself
# (global-rules: rating and ordering integrity). -WhatIf shows the change without writing.
# Uses the profile editor's own calls on /geekaccount.php (delete, add, save order).
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$CanonicalPath = '.\data\working\canonical\games.json',
    [string]$EquivalentPath = '.\data\working\canonical\equivalent-games.json',
    [string]$SessionFile = '.\.local\secrets\bgg-session.json',
    [string]$Endpoint = 'https://boardgamegeek.com',
    [int]$Top = 10
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../comments/CommentHelpers.ps1')
. (Join-Path $PSScriptRoot 'Top10Helpers.ps1')

$wanted = @(Get-WantedTop10 -CanonicalPath $CanonicalPath -EquivalentPath $EquivalentPath -Top $Top)
if ($wanted.Count -lt $Top) { throw "Only $($wanted.Count) rated base games found; refusing to change the profile." }

$cookie = Resolve-BggCookieForComments -SessionFile $SessionFile
$editor = "$Endpoint/geekaccount/edit/list/top/boardgame"
$headers = @{ Cookie = $cookie; 'X-Requested-With' = 'XMLHttpRequest'; Origin = $Endpoint; Referer = $editor }
$page = (Invoke-WebRequest $editor -Headers @{ Cookie = $cookie }).Content
if ($page -notmatch 'id="toplistitems"') { throw 'Could not read the Top 10 editor. Is the BGG sign-in still valid? Run Login-Bgg.ps1.' }
$current = @(Get-ProfileTop10 -Html $page)

$wanted = @(Resolve-Top10Editions -Current $current -Wanted $wanted)
$plan = Get-Top10Plan -Current $current -Wanted $wanted
$report = [pscustomobject]@{
    Changed = $plan.Changed
    Current = @($current | ForEach-Object { $_.BggId })
    Wanted  = @($wanted | ForEach-Object { "$($_.bgg_id) $($_.name)" })
    Remove  = @($plan.Remove | ForEach-Object { $_.BggId })
    Add     = @($plan.Add | ForEach-Object { "$($_.bgg_id) $($_.name)" })
}
if (-not $plan.Changed) { Write-Host 'Profile Top 10 already matches your ratings.'; return $report }
if (-not $PSCmdlet.ShouldProcess('BGG profile Top 10', "Remove $($plan.Remove.Count), add $($plan.Add.Count), reorder")) { return $report }

function Invoke-GeekAccount([hashtable]$Body) {
    $Body.ajax = 1; $Body.listtype = 'top'; $Body.domain = 'boardgame'
    $r = Invoke-WebRequest "$Endpoint/geekaccount.php" -Method Post -Headers $headers -Body $Body
    if ($r.StatusCode -ne 200) { throw "BGG Top 10 call '$($Body.action)' failed with HTTP $($r.StatusCode)." }
    return $r.Content
}

foreach ($r in $plan.Remove) { Invoke-GeekAccount @{ action = 'deletetoplistitem'; id = $r.ListId } | Out-Null }
foreach ($a in $plan.Add) {
    $resp = Invoke-GeekAccount @{ action = 'savetoplistitem'; objecttype = 'thing'; objectid = [string]$a.bgg_id } | ConvertFrom-Json
    if ($resp.error) { throw "BGG refused adding $($a.name): $($resp.error)" }
}

# Re-read to get every entry's list id, then save the order to match the ratings.
$after = @(Get-ProfileTop10 -Html (Invoke-WebRequest $editor -Headers @{ Cookie = $cookie }).Content)
$byGame = @{}; foreach ($e in $after) { $byGame[[int]$e.BggId] = $e.ListId }
$order = [ordered]@{ action = 'savetoplistorder' }
for ($i = 0; $i -lt $wanted.Count; $i++) { $order["listitems[$i]"] = "toplistitem_$($byGame[[int]$wanted[$i].bgg_id])" }
Invoke-GeekAccount $order | Out-Null

$final = @(Get-ProfileTop10 -Html (Invoke-WebRequest $editor -Headers @{ Cookie = $cookie }).Content | ForEach-Object { [int]$_.BggId })
$report | Add-Member -NotePropertyName Verified -NotePropertyValue ((($final -join ',') -eq (($wanted | ForEach-Object { [int]$_.bgg_id }) -join ',')))
$report
