# Reads every owned collection row's inventory location from BGG (live, one edit form per row)
# and writes a dated snapshot under data/raw/bgg/locations. Read-only against BGG.
[CmdletBinding()]
param(
    [string]$OutDir = '.\data\raw\bgg\locations',
    [string]$Username,
    [string]$Cookie,
    [string]$SessionFile = '.\.local\secrets\bgg-session.json',
    [string]$Endpoint = 'https://boardgamegeek.com',
    [int]$DelayMs = 400
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'BggCollectionWeb.ps1')

$session = New-BggWebSession -Username $Username -Cookie $Cookie -SessionFile $SessionFile -Endpoint $Endpoint
$rows = [System.Collections.Generic.List[object]]::new()
for ($page = 1; ; $page++) {
    $html = [string](Invoke-BggWeb -Session $session -Path "/collection/user/$([uri]::EscapeDataString($session.Username))?own=1&ff=1&pageID=$page").Content
    $found = 0
    foreach ($p in [regex]::Split($html, "(?=<tr\b[^>]*\bid=['""]row_\d+)")) {
        $m = [regex]::Match($p, "^<tr\b[^>]*\bid=['""]row_(\d+)")
        if (-not $m.Success) { continue }
        $a = [regex]::Match($p, "class=['""][^'""]*collection_objectname[^'""]*['""].*?<a\b[^>]*href=['""]/\w+/(\d+)[^'""]*['""][^>]*>(.*?)</a>", 'Singleline')
        if (-not $a.Success) { continue }
        $rows.Add([pscustomobject]@{ collid = [int]$m.Groups[1].Value; bgg_id = [int]$a.Groups[1].Value; name = [Net.WebUtility]::HtmlDecode($a.Groups[2].Value.Trim()) })
        $found++
    }
    if ($found -lt 300) { break }
}

$i = 0
foreach ($r in $rows) {
    $i++
    $form = Get-BggEditForm -Session $session -CollId $r.collid -GameId $r.bgg_id
    $r | Add-Member -NotePropertyName inventory_location -NotePropertyValue ([string]$form['invlocation'])
    if ($i % 50 -eq 0) { Write-Host "read $i/$($rows.Count)" }
    Start-Sleep -Milliseconds $DelayMs
}

New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$path = Join-Path $OutDir ("{0}-inventory-locations.json" -f (Get-Date).ToString('yyyy-MM-dd'))
$rows | Sort-Object name, collid | ConvertTo-Json -Depth 3 | Set-Content -Path $path -Encoding UTF8
$rows | Group-Object inventory_location | ForEach-Object { [pscustomobject]@{ Location = $_.Name; Rows = $_.Count } }
Write-Host "Saved -> $path"
