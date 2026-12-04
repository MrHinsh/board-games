# Offline tests for the GeekList sync: list rules and the steps that reach the wanted order.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../geeklists/GeekListHelpers.ps1')

function Assert-Equal($Actual, $Expected, $Label) {
    if ("$Actual" -ne "$Expected") { throw "$Label`n expected: [$Expected]`n actual:   [$Actual]" }
}
function Invoke-Steps($Current, $Steps) {
    $l = [System.Collections.Generic.List[int]]::new(); foreach ($c in $Current) { $l.Add([int]$c.BggId) }
    foreach ($s in $Steps) { if ($s.Op -eq 'remove') { [void]$l.Remove([int]$s.BggId) } else { $l.Insert($s.Index - 1, [int]$s.BggId) } }
    return ($l -join ',')
}
function C([int[]]$ids) { $ids | ForEach-Object { [pscustomobject]@{ ItemId = "i$_"; BggId = $_ } } }
function W([int[]]$ids) { $ids | ForEach-Object { [pscustomobject]@{ bgg_id = $_; name = "g$_" } } }

foreach ($case in @(
        @{ c = @(); w = @(1, 2, 3); n = 'empty list filled' },
        @{ c = @(2, 1); w = @(1, 2); n = 'swap' },
        @{ c = @(1, 9, 2); w = @(1, 2, 3); n = 'drop one, add one' },
        @{ c = @(3, 2, 1); w = @(1, 2, 3); n = 'reverse' },
        @{ c = @(1, 2, 3); w = @(1, 2, 3); n = 'no change' })) {
    $steps = @(Get-GeekListSteps -Current @(C $case.c) -Wanted @(W $case.w))
    Assert-Equal (Invoke-Steps @(C $case.c) $steps) ($case.w -join ',') $case.n
}
Assert-Equal @(Get-GeekListSteps -Current @(C 1, 2) -Wanted @(W 1, 2)).Count 0 'no change means no steps'

$f = New-GeekListFilter ([pscustomobject]@{ minWeight = 3.5; excludeCategories = @('Wargame') })
$rows = @(
    [pscustomobject]@{ complexity = 4.0; categories = @('Economic'); mechanics = @() },
    [pscustomobject]@{ complexity = 3.0; categories = @('Economic'); mechanics = @() },
    [pscustomobject]@{ complexity = 4.0; categories = @('Wargame'); mechanics = @() })
Assert-Equal @($rows | Where-Object $f).Count 1 'weight and excluded category'
$f = New-GeekListFilter ([pscustomobject]@{ includeMechanics = @('Worker Placement') })
Assert-Equal @(@([pscustomobject]@{ complexity = 1; categories = @(); mechanics = @('Worker Placement') }, [pscustomobject]@{ complexity = 1; categories = @(); mechanics = @('Dice') }) | Where-Object $f).Count 1 'included mechanic'
Write-Host 'Test-GeekListSync: all passed'
