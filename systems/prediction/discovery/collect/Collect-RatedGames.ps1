Set-StrictMode -Version Latest

# Builds data/working/discovery/games.csv for every rated game in the canonical dataset.
# Ratings and statuses come from the canonical games.json (itself pulled from BGG).
# Designers, publisher and play time come from the bgg-mcp `bgg-details` tool, cached as raw
# snapshots under data/raw/discovery/details/<id>.json (written once, never overwritten).

function Invoke-DiscoveryCollectRated {
    [CmdletBinding()]
    param(
        [string]$CanonicalPath = 'data/working/canonical/games.json',
        [string]$RawDir = 'data/raw/discovery/details',
        [string]$OutPath = 'data/working/discovery/games.csv',
        [string]$Endpoint = 'http://localhost:8080/mcp',
        [scriptblock]$FetchDetails
    )

    . (Join-Path $PSScriptRoot '../../../bgg-integration/provider/Invoke-BggMcp.ps1')
    if (-not $FetchDetails) {
        $FetchDetails = { param([int[]]$Ids, [string]$McpEndpoint)
            Invoke-BggMcpTool -ToolName 'bgg-details' -Arguments @{ ids = $Ids } -Endpoint $McpEndpoint
        }
    }

    $games = @(Get-Content $CanonicalPath -Raw | ConvertFrom-Json)
    $rated = @($games | Where-Object { $_.rating -and [double]$_.rating -gt 0 })
    Write-Host ("Rated games in canonical: {0}" -f $rated.Count)

    if (-not (Test-Path $RawDir)) { New-Item -ItemType Directory -Path $RawDir -Force | Out-Null }
    $missing = @($rated | ForEach-Object { [int]$_.bgg_id } | Sort-Object -Unique |
        Where-Object { -not (Test-Path (Join-Path $RawDir "$_.json")) })
    Write-Host ("Details to fetch: {0}" -f $missing.Count)

    for ($i = 0; $i -lt $missing.Count; $i += 20) {
        $batch = @($missing[$i..([Math]::Min($i + 19, $missing.Count - 1))])
        $result = & $FetchDetails $batch $Endpoint
        if ($result -is [string]) { throw "bgg-details failed: $result" }
        foreach ($d in @($result | Where-Object { $_ -and $_.PSObject.Properties.Name -contains 'id' })) {
            $path = Join-Path $RawDir ("{0}.json" -f [int]$d.id)
            if (-not (Test-Path $path)) { $d | ConvertTo-Json -Depth 6 | Set-Content -Path $path -Encoding UTF8 }
        }
        if ($i + 20 -lt $missing.Count) { Start-Sleep -Seconds 2 }
    }

    $rows = foreach ($g in $rated) {
        $path = Join-Path $RawDir ("{0}.json" -f [int]$g.bgg_id)
        if (-not (Test-Path $path)) { Write-Warning "No details for $($g.bgg_id) $($g.name); skipped."; continue }
        $d = Get-Content $path -Raw | ConvertFrom-Json
        $minP = 0; $maxP = 0
        if ([string]$d.players -match '^(\d+)(?:-(\d+))?') { $minP = [int]$Matches[1]; $maxP = if ($Matches[2]) { [int]$Matches[2] } else { $minP } }
        $time = 0
        if ([string]$d.play_time -match '(\d+)') { $time = [int]$Matches[1] }
        $publisher = @(([string]$d.publisher) -split ',\s*' | Where-Object { $_ }) | Select-Object -First 1
        [pscustomobject][ordered]@{
            bgg_id       = [int]$g.bgg_id
            name         = [string]$g.name
            rating       = [double]$g.rating
            year         = [int]$d.year
            weight       = [double]$d.complexity
            min_players  = $minP
            max_players  = $maxP
            play_time    = $time
            bgg_average  = [double]$d.bgg_rating
            num_ratings  = [int]$d.num_ratings
            designers    = ((([string]$d.designer) -split ',\s*' | Where-Object { $_ }) -join '|')
            publisher    = [string]$publisher
            mechanics    = (@($d.mechanics) -join '|')
            categories   = (@($d.categories) -join '|')
            owned        = [bool]$g.collection
        }
    }

    $dir = Split-Path -Parent $OutPath
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    @($rows) | Export-Csv -Path $OutPath -NoTypeInformation -Encoding UTF8
    Write-Host ("Wrote {0} rated games -> {1}" -f @($rows).Count, $OutPath)
}
