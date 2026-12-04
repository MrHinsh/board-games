# Pushes the model notes queue (systems/prediction/discovery/run.ps1 -Step notes) into BGG
# private comments. Run with -WhatIf first: it reads each game's current private comment and
# shows the merged text without writing. -GameId limits the run to one game, for a first test.
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$QueuePath = '.\data\publish\queue\pending-comment-updates.json',
    [string]$Username,
    [int]$GameId,
    [int]$Limit = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $QueuePath)) { throw "Queue file not found: $QueuePath. Run the discovery notes step first." }
$queue = @(Get-Content $QueuePath -Raw | ConvertFrom-Json)
if ($GameId) { $queue = @($queue | Where-Object { [int]$_.bgg_id -eq $GameId }) }
if ($Limit -gt 0) { $queue = @($queue | Select-Object -First $Limit) }

$set = Join-Path $PSScriptRoot 'Set-BggPrivateComment.ps1'
$ok = 0; $failed = 0
foreach ($item in $queue) {
    try {
        $call = @{ GameId = [int]$item.bgg_id; Block = [string]$item.block; WhatIf = [bool]$WhatIfPreference }
        if ($Username) { $call.Username = $Username }
        $r = & $set @call
        foreach ($x in @($r)) {
            if ($WhatIfPreference -and $x.PSObject.Properties.Name -contains 'Preview') {
                Write-Host "=== $($item.name) ($($item.bgg_id)) ===`n$($x.Preview)`n"
            }
        }
        $ok++
    } catch {
        $failed++
        Write-Warning "$($item.name) ($($item.bgg_id)): $($_.Exception.Message)"
    }
    Start-Sleep -Milliseconds 1500
}
[pscustomobject]@{ QueuePath = $QueuePath; Attempted = $queue.Count; Succeeded = $ok; Failed = $failed; WhatIf = [bool]$WhatIfPreference }
