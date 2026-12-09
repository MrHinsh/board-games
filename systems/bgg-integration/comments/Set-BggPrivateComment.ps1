# Writes the model block into one game's BGG private comment, keeping the operator's own text.
# The block sits under a marker line and is the only part ever replaced. Ratings, tiers and the
# public comment are never touched. Auth follows global-rules (cookie cache first).
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][int]$GameId,
    [Parameter(Mandatory = $true)][string]$Block,
    [string]$Username,
    [string]$Endpoint = 'https://boardgamegeek.com',
    [string]$Cookie,
    [string]$SessionFile = '.\.local\secrets\bgg-session.json',
    # The editdata field whose form carries privatecomment (BGG's "private info" cell).
    [string]$FieldName = 'ownership'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CommentHelpers.ps1')

$cookieString = Resolve-BggCookieForComments -Cookie $Cookie -SessionFile $SessionFile
$user = Resolve-BggUsernameForComments -Username $Username -SessionFile $SessionFile
$headers = @{ Cookie = $cookieString }
if ($env:BGG_API_KEY) { $headers['Authorization'] = "Bearer $($env:BGG_API_KEY)" }

# The live collection page lists every copy; the XML API is cached and can miss a new copy.
. (Join-Path $PSScriptRoot '..\collection\BggCollectionWeb.ps1')
$web = New-BggWebSession -Username $user -Cookie $cookieString -Endpoint $Endpoint
$items = @(Get-BggCollectionRows -Session $web -GameId $GameId | ForEach-Object { [pscustomobject]@{ collid = $_.CollId } })
if ($items.Count -eq 0) { throw "Game $GameId is not in $user's BGG collection; no comment written." }

$browser = @{
    Accept = 'text/javascript, text/html, application/xml, text/xml, */*'
    'X-Requested-With' = 'XMLHttpRequest'
    Referer = "$Endpoint/collection/user/$([uri]::EscapeDataString($user))"
    Cookie = $cookieString
}

$results = foreach ($item in $items) {
    $collId = [int]$item.collid
    # The edit form (a read) is the source of truth for the current private info, including the
    # operator's own comment text; every other field in it is sent back unchanged.
    $edit = Invoke-WebRequest -Uri "$Endpoint/geekcollection.php?collid=$collId&fieldname=$FieldName&objecttype=thing&objectid=$GameId&ajax=1&action=editdata" -Headers $browser
    $form = ConvertFrom-BggEditForm -Html ([string]$edit.Content + ' ')
    if (-not $form.Contains('privatecomment') -or -not $form.Contains('collid')) {
        throw "BGG's '$FieldName' edit form has no privatecomment field; nothing written. Is the sign-in still valid?"
    }
    $before = ([string]$form['privatecomment']) -replace "`r`n", "`n"
    $after = Merge-ModelBlock -Existing $before -Block $Block
    if ($after -eq $before.TrimEnd()) {
        [pscustomobject]@{ GameId = $GameId; CollId = $collId; Changed = $false }
        continue
    }
    if (-not $PSCmdlet.ShouldProcess("BGG private comment, game $GameId (collid $collId)", 'Replace model block')) {
        [pscustomobject]@{ GameId = $GameId; CollId = $collId; Changed = $true; Preview = $after; OwnTextKept = $before.Length }
        continue
    }
    $form['privatecomment'] = $after
    $form['ajax'] = '1'; $form['action'] = 'savedata'
    $post = @{} + $browser
    $post['content-type'] = 'application/x-www-form-urlencoded; charset=UTF-8'
    $post['Origin'] = $Endpoint
    $resp = Invoke-WebRequest -Uri "$Endpoint/geekcollection.php" -Method Post -Headers $post -Body $form
    if ($resp.StatusCode -ne 200) { throw "BGG private comment update failed with HTTP $($resp.StatusCode) for collid $collId." }

    # Read back through the edit form: the XML API does not return private info with an API key.
    $reread = Invoke-WebRequest -Uri "$Endpoint/geekcollection.php?collid=$collId&fieldname=$FieldName&objecttype=thing&objectid=$GameId&ajax=1&action=editdata" -Headers $browser
    $now = ([string](ConvertFrom-BggEditForm -Html ([string]$reread.Content + ' '))['privatecomment']) -replace "`r`n", "`n"
    [pscustomobject]@{ GameId = $GameId; CollId = $collId; Changed = $true; Verified = ($now -eq $after) }
}
$results
