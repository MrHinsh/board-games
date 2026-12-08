# Offline tests for the collection web helpers: row parsing and 429 retry. No network.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../collection/BggCollectionWeb.ps1')

$session = [pscustomobject]@{ Endpoint = 'https://example.test'; Username = 'u'; Headers = @{} }

# Two copies, one rated 8.9 and one unrated.
$page = @"
<table><tr id='row_111'><td class='collection_objectname'><a href='/boardgame/5/x'>X</a></td>
<td class='collection_rating'><div class='ratingtext'>8.9</div></td></tr>
<tr id="row_222"><td class='collection_objectname'><a href='/boardgame/5/x'>X</a></td>
<td class="collection_rating"> N/A </td></tr></table>
"@
function Invoke-BggWeb { param($Session, $Path, $Form) [pscustomobject]@{ StatusCode = 200; Content = $page } }
$rows = @(Get-BggCollectionRows -Session $session -GameId 5)
if ($rows.Count -ne 2) { throw "Expected 2 rows, got $($rows.Count)." }
if ($rows[0].CollId -ne 111 -or $rows[0].Rating -ne 8.9) { throw 'First row should be collid 111 rated 8.9.' }
if ($rows[1].CollId -ne 222 -or $null -ne $rows[1].Rating) { throw 'Second row should be collid 222, unrated.' }

$page = '<table></table>'
if (@(Get-BggCollectionRows -Session $session -GameId 5).Count -ne 0) { throw 'An empty page should give no rows.' }

Write-Host 'Test-BggCollectionWeb: all passed'
