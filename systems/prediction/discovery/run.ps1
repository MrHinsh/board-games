# Personal rating model (prototype). See SPEC.md.
#   -Step collect : fetch BGG details for rated games -> data/working/discovery/games.csv
#   -Step check   : cross-validate ridge and LightGBM against baselines, write the check report
#   -Step rank    : rank a list with the model the latest check approved for ranking
#                   -Games <club ranked.csv with a bgg_id column> or <comma-separated BGG ids>
#   -Step notes   : model view of every rated game -> BGG private-comment queue and tier review
#                   (push with systems/bgg-integration/comments/run.ps1, -WhatIf first)
#   -Step test   : run the unit tests
# Run from the repository root. collect needs the bgg-mcp server; collect and rank need $env:BGG_API_KEY.

param(
    [Parameter(Mandatory = $true)][ValidateSet('collect', 'check', 'rank', 'notes', 'test')][string]$Step,
    [string]$Games
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$project = Join-Path $PSScriptRoot 'src/Discovery'
$data = 'data/working/discovery'
switch ($Step) {
    'collect' {
        . (Join-Path $PSScriptRoot 'collect/Collect-RatedGames.ps1')
        Invoke-DiscoveryCollectRated
        . (Join-Path $PSScriptRoot 'collect/Collect-ThingXml.ps1')
        Invoke-DiscoveryCollectThings
        Add-DiscoveryThingColumns
    }
    'check' {
        dotnet run --project $project -c Release -- check --data $data
        if ($LASTEXITCODE -ne 0) { throw "check failed ($LASTEXITCODE)" }
    }
    'rank' {
        if (-not $Games) { throw '-Games is required for rank.' }
        $club = $null
        if (Test-Path $Games) {
            $club = @(Import-Csv $Games)
            $ids = @($club | Where-Object { $_.bgg_id -match '^\d+$' } | ForEach-Object { [int]$_.bgg_id })
        } else {
            $ids = @($Games -split ',' | ForEach-Object { [int]$_.Trim() })
        }
        . (Join-Path $PSScriptRoot 'collect/Build-Candidates.ps1')
        # Time-stamped so a later run never overwrites a saved pre-play run.
        $stamp = Get-Date -Format 'yyyy-MM-ddTHHmmss'
        $candidates = Join-Path $data "runs/$stamp-rank-candidates.csv"
        $scored = Join-Path $data "runs/$stamp-rank-model.csv"
        New-DiscoveryCandidates -Ids $ids -OutPath $candidates
        dotnet run --project $project -c Release -- rank --data $data --candidates $candidates --out $scored
        if ($LASTEXITCODE -ne 0) { throw "rank failed ($LASTEXITCODE)" }

        # Show the existing club score next to the experimental one, saved before play.
        $current = @{}
        if ($club -and ($club[0].PSObject.Properties.Name -contains 'predicted')) {
            foreach ($c in $club) { if ($c.bgg_id -match '^\d+$') { $current[[int]$c.bgg_id] = $c.predicted } }
        }
        $out = Join-Path $data "runs/$stamp-rank.csv"
        Import-Csv $scored | ForEach-Object {
            $_ | Add-Member -PassThru -NotePropertyName current_club_predicted -NotePropertyValue $current[[int]$_.bgg_id]
        } | Export-Csv -Path $out -Encoding UTF8
        Write-Host (Import-Csv $out | Format-Table rank, name, experimental_predicted, current_club_predicted, limited_rating_history -AutoSize | Out-String)
        Write-Host "Saved -> $out (experimental score; saved before play for the discovery check)"
    }
    'notes' {
        # Model view of every rated game -> private-comment queue + tier review. Advisory only.
        $stamp = Get-Date -Format 'yyyy-MM-dd'
        $view = Join-Path $data "runs/$stamp-notes.csv"
        dotnet run --project $project -c Release -- notes --data $data --out $view
        if ($LASTEXITCODE -ne 0) { throw "notes failed ($LASTEXITCODE)" }
        . (Join-Path $PSScriptRoot 'collect/Build-Notes.ps1')
        New-DiscoveryNotes -ViewPath $view -Date $stamp
    }
    'test' {
        dotnet test (Join-Path $PSScriptRoot 'tests/Discovery.Tests') --nologo
        if ($LASTEXITCODE -ne 0) { throw "tests failed ($LASTEXITCODE)" }
    }
}
