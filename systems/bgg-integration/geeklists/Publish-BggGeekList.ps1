# Publishes a draft GeekList (the site's own call: PATCH /api/geeklist/{id} with submitted=true).
# Publishing cannot be undone, so it is never part of the sync: run it only once the operator
# has seen the draft and said yes. -WhatIf previews.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)][int]$GeekListId,
    [string]$SessionFile = '.\.local\secrets\bgg-session.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../comments/CommentHelpers.ps1')

$api = 'https://api.geekdo.com/api'
$cookie = Resolve-BggCookieForComments -SessionFile $SessionFile
# The site's own API token for the signed-in user; held in memory only, never printed or stored.
$token = ((Invoke-WebRequest 'https://boardgamegeek.com/api/accounts/current' -Headers @{ Cookie = $cookie }).Content | ConvertFrom-Json).authToken
if (-not $token) { throw 'Could not get a BGG API token. Is the sign-in still valid? Run Login-Bgg.ps1.' }
$headers = @{ Authorization = "GeekAuth $token"; Origin = 'https://boardgamegeek.com' }

$list = (Invoke-WebRequest "$api/geeklist/$GeekListId" -Headers $headers).Content | ConvertFrom-Json
if ($list.submitted) { "$($list.name) ($GeekListId) is already published."; return }
if ($PSCmdlet.ShouldProcess("$($list.name) ($GeekListId)", 'Publish GeekList (cannot be undone)')) {
    Invoke-WebRequest "$api/geeklist/$GeekListId" -Method Patch -Headers $headers -ContentType 'application/merge-patch+json' -Body '{"submitted":true}' | Out-Null
    $after = (Invoke-WebRequest "$api/geeklist/$GeekListId" -Headers $headers).Content | ConvertFrom-Json
    if (-not $after.submitted) { throw "Publish did not take: $GeekListId is still a draft." }
    "Published $($list.name): https://boardgamegeek.com/geeklist/$GeekListId"
}
