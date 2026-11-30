[CmdletBinding()]
param([string]$FixtureRoot)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# 1. Candidate conversion tolerates BGG records without a player poll or optional elements.
. (Join-Path $PSScriptRoot '../discovery/collect/Build-Candidates.ps1')
$xml = [xml]@'
<item type="boardgame" id="42">
  <name type="primary" value="Fixture Game"/>
  <yearpublished value="2025"/>
  <link type="boardgamedesigner" value="A Designer"/>
  <link type="boardgamemechanic" value="Contracts"/>
  <statistics><ratings><usersrated value="12"/><average value="7.1"/><averageweight value="3.2"/>
    <ranks><rank type="family" name="strategygames"/></ranks></ratings></statistics>
</item>
'@
$row = ConvertFrom-DiscoveryThingXml -Item $xml.item
if ($row.bgg_id -ne 42 -or $row.name -ne 'Fixture Game' -or $row.best_players -ne 0 -or
    $row.designers -ne 'A Designer' -or $row.domains -ne 'strategygames' -or $row.min_players -ne 0) {
    throw 'Discovery: candidate conversion produced unexpected values for a poll-less record.'
}

# 2. The C# suite: fold-safe features, repeatable ridge, metrics, CSV parsing.
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'Discovery: .NET SDK not found; the discovery tests need .NET 10.' }
$project = Join-Path $PSScriptRoot '../discovery/tests/Discovery.Tests'
$output = & dotnet test $project --nologo 2>&1
if ($LASTEXITCODE -ne 0) { $output | Select-Object -Last 20 | ForEach-Object { Write-Host $_ }; throw 'Discovery: xUnit suite failed.' }

Write-Host 'Prediction: discovery candidate conversion and xUnit suite (fold-safe features, repeatable ridge) passed.'
