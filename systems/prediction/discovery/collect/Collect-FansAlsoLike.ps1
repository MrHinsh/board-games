Set-StrictMode -Version Latest

# Fetches BGG's "Fans Also Like" list for each game and stores it as a raw snapshot
# data/raw/discovery/fal/<id>.json (written once, never overwritten). The endpoint is the site's
# own JSON API (api.geekdo.com), not the official XML API: unofficial, so it may change. It needs no
# authentication. Throttled to one request every 2 seconds.

function Invoke-DiscoveryCollectFansAlsoLike {
    [CmdletBinding()]
    param(
        [int[]]$Ids,
        [string]$GamesPath = 'data/working/discovery/games.csv',
        [string]$RawDir = 'data/raw/discovery/fal',
        [int]$ShowCount = 30,
        [int]$DelayMs = 2000
    )

    if (-not (Test-Path $RawDir)) { New-Item -ItemType Directory -Path $RawDir -Force | Out-Null }
    $source = if ($Ids) { $Ids } else { @(Import-Csv $GamesPath | ForEach-Object { [int]$_.bgg_id }) }
    $todo = @($source | Sort-Object -Unique | Where-Object { -not (Test-Path (Join-Path $RawDir "$_.json")) })
    Write-Host ("Fans Also Like lists to fetch: {0}" -f $todo.Count)

    $n = 0
    foreach ($id in $todo) {
        $url = "https://api.geekdo.com/api/geekitem/recs?ajax=1&objectid=$id&objecttype=thing&pageid=1&showcount=$ShowCount"
        $json = $null
        for ($attempt = 1; $attempt -le 5 -and -not $json; $attempt++) {
            try { $json = (Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 30).Content | ConvertFrom-Json }
            catch {
                $code = $_.Exception.Response.StatusCode.value__
                if ($code -in 429, 500, 502, 503) { Start-Sleep -Seconds (5 * $attempt); continue }
                throw
            }
        }
        if (-not $json) { throw "Fans Also Like fetch failed for $id." }
        # Keep only what the model uses: the recommended ids, in order.
        $recs = @($json.recs | ForEach-Object { [int]$_.item.id })
        [pscustomobject]@{ bgg_id = $id; fetched_at = (Get-Date).ToUniversalTime().ToString('o'); recs = $recs } |
            ConvertTo-Json -Depth 3 | Set-Content -Path (Join-Path $RawDir "$id.json") -Encoding UTF8
        $n++
        if ($n % 50 -eq 0) { Write-Host ("  fetched {0}/{1}" -f $n, $todo.Count) }
        Start-Sleep -Milliseconds $DelayMs
    }
}
