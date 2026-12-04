[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$QueuePath = '.\data\publish\queue\pending-rating-updates.json',
    [string]$Username,
    [int]$Limit = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path $PSScriptRoot '../ratings/Sync-BggRatingQueue.ps1'
if (-not (Test-Path $scriptPath)) {
    throw "Missing script: $scriptPath"
}

$forwarded = @{
    QueuePath = $QueuePath
    Username = $Username
    Limit = $Limit
}

if ($WhatIfPreference) {
    $forwarded.WhatIf = $true
}

& $scriptPath @forwarded

# Ratings may have changed the top 10: bring the profile Top 10 in line (respects -WhatIf).
$top10Script = Join-Path $PSScriptRoot '../top10/Sync-BggProfileTop10.ps1'
& $top10Script -WhatIf:$WhatIfPreference

# The same for the themed Top 10 GeekLists in geeklists/lists.json.
& (Join-Path $PSScriptRoot '../geeklists/Sync-BggGeekLists.ps1') -WhatIf:$WhatIfPreference
