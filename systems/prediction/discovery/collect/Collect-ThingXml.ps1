Set-StrictMode -Version Latest

# Fetches BGG XML API2 `thing` records (with stats) for every game in games.csv and stores each
# one as a raw snapshot data/raw/discovery/thing/<id>.xml (written once, never overwritten).
# Needs a registered BGG application token in $env:BGG_API_KEY. The token is never printed.

function Invoke-DiscoveryCollectThings {
    [CmdletBinding()]
    param(
        [string]$GamesPath = 'data/working/discovery/games.csv',
        [string]$RawDir = 'data/raw/discovery/thing',
        [int]$BatchSize = 20,
        [int[]]$Ids
    )

    if (-not $env:BGG_API_KEY) { throw 'BGG_API_KEY is not set. A registered BGG application token is required.' }
    $headers = @{ Authorization = "Bearer $($env:BGG_API_KEY)" }
    if (-not (Test-Path $RawDir)) { New-Item -ItemType Directory -Path $RawDir -Force | Out-Null }

    $source = if ($Ids) { $Ids } else { @(Import-Csv $GamesPath | ForEach-Object { [int]$_.bgg_id }) }
    $ids = @($source | Sort-Object -Unique |
        Where-Object { -not (Test-Path (Join-Path $RawDir "$_.xml")) })
    Write-Host ("Thing records to fetch: {0}" -f $ids.Count)

    for ($i = 0; $i -lt $ids.Count; $i += $BatchSize) {
        $batch = @($ids[$i..([Math]::Min($i + $BatchSize - 1, $ids.Count - 1))])
        $url = "https://boardgamegeek.com/xmlapi2/thing?id=$($batch -join ',')&stats=1"
        $xml = $null
        for ($attempt = 1; $attempt -le 6 -and -not $xml; $attempt++) {
            try {
                $resp = Invoke-WebRequest -Uri $url -Headers $headers -UseBasicParsing -TimeoutSec 60
                if ($resp.StatusCode -eq 202) { Start-Sleep -Seconds (3 * $attempt); continue }
                $xml = [xml]$resp.Content
            }
            catch {
                $code = $_.Exception.Response.StatusCode.value__
                if ($code -in 202, 429, 500, 502, 503) { Start-Sleep -Seconds (5 * $attempt); continue }
                throw
            }
        }
        if (-not $xml) { throw "BGG thing fetch failed after retries for batch starting $($batch[0])." }
        foreach ($item in @($xml.items.item)) {
            $path = Join-Path $RawDir ("{0}.xml" -f [int]$item.id)
            if (Test-Path $path) { continue }
            $single = New-Object System.Xml.XmlDocument
            $single.AppendChild($single.ImportNode($item, $true)) | Out-Null
            $single.Save((Resolve-Path -LiteralPath $RawDir).Path + "\$([int]$item.id).xml")
        }
        Write-Host ("  fetched {0}/{1}" -f [Math]::Min($i + $BatchSize, $ids.Count), $ids.Count)
        if ($i + $BatchSize -lt $ids.Count) { Start-Sleep -Seconds 5 }
    }
}

# Adds columns from the thing XML to games.csv: all publishers, artists, families, BGG domains
# (strategy, family, party...), best player count and recommended player range from the poll.
function Add-DiscoveryThingColumns {
    [CmdletBinding()]
    param(
        [string]$GamesPath = 'data/working/discovery/games.csv',
        [string]$RawDir = 'data/raw/discovery/thing'
    )

    $rows = @(Import-Csv $GamesPath)
    $out = foreach ($r in $rows) {
        $path = Join-Path $RawDir "$($r.bgg_id).xml"
        $publishers = ''; $artists = ''; $families = ''; $domains = ''; $best = 0; $recMin = 0; $recMax = 0; $description = ''
        $numWeights = 0; $numComments = 0; $expansions = 0
        if (Test-Path $path) {
            $item = ([xml](Get-Content $path -Raw)).item
            $links = @($item.link)
            $names = { param($type) @($links | Where-Object { $_.type -eq $type } | ForEach-Object { [string]$_.value }) }
            $publishers = (& $names 'boardgamepublisher' | Where-Object { $_ -ne '(Unknown)' }) -join '|'
            $artists = (& $names 'boardgameartist' | Where-Object { $_ -ne '(Uncredited)' }) -join '|'
            $families = (& $names 'boardgamefamily' | Where-Object { $_ -notmatch '^(Admin|Digital Implementations|Crowdfunding):' }) -join '|'
            $domains = (@($item.statistics.ratings.ranks.rank | Where-Object { $_.type -eq 'family' } | ForEach-Object { [string]$_.name })) -join '|'
            $numWeights = [int]$item.statistics.ratings.numweights.value
            $numComments = [int]$item.statistics.ratings.numcomments.value
            $expansions = @($links | Where-Object { $_.type -eq 'boardgameexpansion' -and $_.GetAttribute('inbound') -ne 'true' }).Count
            $descNode =@($item.ChildNodes | Where-Object { $_.LocalName -eq 'description' }) | Select-Object -First 1
            if ($descNode) { $description = ([System.Net.WebUtility]::HtmlDecode([string]$descNode.InnerText) -replace '\s+', ' ').Trim() }

            $poll = @($item.poll | Where-Object { $_.name -eq 'suggested_numplayers' }) | Select-Object -First 1
            if ($poll) {
                $bestVotes = -1; $rec = @()
                foreach ($res in @($poll.results)) {
                    if ([string]$res.numplayers -notmatch '^\d+$') { continue }
                    $n = [int]$res.numplayers
                    $v = @{}; foreach ($x in @($res.result)) { $v[[string]$x.value] = [int]$x.numvotes }
                    $b = [int]$v['Best']; $ok = $b + [int]$v['Recommended']; $no = [int]$v['Not Recommended']
                    if ($b -gt $bestVotes -and $b -gt 0) { $bestVotes = $b; $best = $n }
                    if ($ok -gt 0 -and $ok -gt $no) { $rec += $n }
                }
                if ($rec.Count) { $recMin = ($rec | Measure-Object -Minimum).Minimum; $recMax = ($rec | Measure-Object -Maximum).Maximum }
            }
        }
        $falPath = Join-Path (Split-Path $RawDir -Parent) "fal/$($r.bgg_id).json"
        $fal = if (Test-Path $falPath) { (@((Get-Content $falPath -Raw | ConvertFrom-Json).recs) -join '|') } else { '' }
        $r | Select-Object * -ExcludeProperty publishers, artists, families, domains, best_players, rec_min_players, rec_max_players, description, fans_also_like, num_weights, num_comments, expansions |
            Add-Member -PassThru -NotePropertyMembers ([ordered]@{
                publishers = $publishers; artists = $artists; families = $families; domains = $domains
                best_players = $best; rec_min_players = $recMin; rec_max_players = $recMax
                description = $description; fans_also_like = $fal
                num_weights = $numWeights; num_comments = $numComments; expansions = $expansions
            })
    }
    @($out) | Export-Csv -Path $GamesPath -Encoding UTF8
    Write-Host ("Added thing columns to {0} games -> {1}" -f @($out).Count, $GamesPath)
}
