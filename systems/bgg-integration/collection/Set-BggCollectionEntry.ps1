# Changes one game's BGG collection rows: inventory location, a note in the operator's part of the
# private comment, or adds the game as owned. Every other field of the edit form is sent back
# unchanged, and each change is read back. Use -WhatIf to see the changes first.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][int]$GameId,
    # Only this row (one copy); default is every row of the game.
    [int]$CollId,
    [string]$Location,
    # Added to the operator's own text, above the model block. Skipped if already there.
    [string]$Note,
    # Add the game to the collection as owned when it has no row yet.
    [switch]$AddOwned,
    [string]$Username,
    [string]$Cookie,
    [string]$SessionFile = '.\.local\secrets\bgg-session.json',
    [string]$Endpoint = 'https://boardgamegeek.com'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'BggCollectionWeb.ps1')

$session = New-BggWebSession -Username $Username -Cookie $Cookie -SessionFile $SessionFile -Endpoint $Endpoint
$rows = @(Get-BggCollectionRows -Session $session -GameId $GameId)

if ($rows.Count -eq 0) {
    if (-not $AddOwned) { throw "Game $GameId is not in $($session.Username)'s collection. Use -AddOwned to add it." }
    if ($PSCmdlet.ShouldProcess("game $GameId", 'Add to collection as owned')) {
        Save-BggEditForm -Session $session -Form ([ordered]@{ fieldname = 'status'; collid = ''; objecttype = 'thing'; objectid = "$GameId"; own = '1' })
        $rows = @(Get-BggCollectionRows -Session $session -GameId $GameId)
        if ($rows.Count -eq 0) { throw "BGG did not add game $GameId to the collection." }
    } else {
        return [pscustomobject]@{ GameId = $GameId; WouldAddOwned = $true; Location = $Location; Note = $Note }
    }
}
if ($CollId) {
    $rows = @($rows | Where-Object { $_.CollId -eq $CollId })
    if ($rows.Count -eq 0) { throw "Collid $CollId is not a row of game $GameId." }
}

foreach ($row in $rows) {
    $form = Get-BggEditForm -Session $session -CollId $row.CollId -GameId $GameId
    $changes = @()
    if ($PSBoundParameters.ContainsKey('Location') -and [string]$form['invlocation'] -ne $Location) {
        $changes += "location '$($form['invlocation'])' -> '$Location'"
        $form['invlocation'] = $Location
    }
    if ($Note) {
        $pc = ([string]$form['privatecomment']) -replace "`r`n", "`n"
        if (-not $pc.Contains($Note)) {
            $i = $pc.IndexOf('--- model ---')
            $own = if ($i -ge 0) { $pc.Substring(0, $i).TrimEnd() } else { $pc.TrimEnd() }
            $tail = if ($i -ge 0) { "`n`n" + $pc.Substring($i) } else { '' }
            $form['privatecomment'] = ((@($own, $Note) | Where-Object { $_ }) -join "`n") + $tail
            $changes += "note '$Note'"
        }
    }
    if (-not $changes) { [pscustomobject]@{ GameId = $GameId; CollId = $row.CollId; Changed = $false }; continue }
    if (-not $PSCmdlet.ShouldProcess("game $GameId (collid $($row.CollId))", ($changes -join '; '))) {
        [pscustomobject]@{ GameId = $GameId; CollId = $row.CollId; Changed = $true; Changes = $changes }; continue
    }
    $sent = [ordered]@{} + $form
    Save-BggEditForm -Session $session -Form $form
    $now = Get-BggEditForm -Session $session -CollId $row.CollId -GameId $GameId
    $ok = ([string]$now['invlocation'] -eq [string]$sent['invlocation']) -and
        ((([string]$now['privatecomment']) -replace "`r`n", "`n") -eq (([string]$sent['privatecomment']) -replace "`r`n", "`n"))
    [pscustomobject]@{ GameId = $GameId; CollId = $row.CollId; Changed = $true; Changes = $changes; Verified = $ok }
}
