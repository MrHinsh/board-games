<#
.SYNOPSIS
    Personal rating model: collect, check, rank or test.

.NOTES
    Run from the repo root. collect and rank need $env:BGG_API_KEY; collect also needs bgg-mcp.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateSet('collect', 'check', 'rank', 'test')][string]$Step,
    [string]$Games
)

# Compatibility entrypoint; implementation belongs to a system.
& (Join-Path $PSScriptRoot '../../../../systems/prediction/discovery/run.ps1') @PSBoundParameters
