Set-StrictMode -Version Latest

$script:ModelMarker = '--- model ---'

# Keeps everything above the marker (the operator's own text) and replaces only the model block.
function Merge-ModelBlock {
    param([AllowNull()][string]$Existing, [Parameter(Mandatory)][string]$Block)
    $own = if ($Existing) { ($Existing -replace "`r`n", "`n") } else { '' }
    $i = $own.IndexOf($script:ModelMarker)
    if ($i -ge 0) { $own = $own.Substring(0, $i) }
    $own = $own.TrimEnd()
    $tail = "$script:ModelMarker`n$($Block.Trim())"
    if ($own) { return "$own`n`n$tail" } else { return $tail }
}

function Get-BggPrivateComment {
    param([Parameter(Mandatory)]$Item)
    $pi = $Item.SelectSingleNode('privateinfo')
    if (-not $pi) { return '' }
    $node = $pi.SelectSingleNode('privatecomment')
    if ($node) { return [string]$node.InnerText }
    $attr = $pi.Attributes['privatecomment']
    if ($attr) { return [string]$attr.Value }
    return ''
}

function Get-BggPrivateCollectionItems {
    param([string]$Username, [int]$GameId, [string]$Endpoint, [hashtable]$Headers)
    $uri = "$Endpoint/xmlapi2/collection?username=$([uri]::EscapeDataString($Username))&id=$GameId&showprivate=1"
    $wait = 1
    for ($a = 0; $a -lt 6; $a++) {
        $r = Invoke-WebRequest -Uri $uri -Headers $Headers
        if ($r.StatusCode -eq 202) { Start-Sleep -Seconds $wait; $wait = [Math]::Min($wait * 2, 16); continue }
        [xml]$x = $r.Content
        return @($x.SelectNodes('/items/item') | Where-Object { [int]$_.objectid -eq $GameId })
    }
    throw 'BGG collection lookup timed out.'
}

# Reads every field of BGG's edit form so a save sends back what was there, changing one field only.
function ConvertFrom-BggEditForm {
    param([Parameter(Mandatory)][string]$Html)
    $form = [ordered]@{}
    foreach ($m in [regex]::Matches($Html, '<input\b[^>]*>', 'IgnoreCase')) {
        $tag = $m.Value
        $name = [regex]::Match($tag, 'name\s*=\s*"([^"]*)"', 'IgnoreCase').Groups[1].Value
        if (-not $name) { continue }
        $type = [regex]::Match($tag, 'type\s*=\s*"([^"]*)"', 'IgnoreCase').Groups[1].Value.ToLowerInvariant()
        if ($type -in 'button', 'submit', 'reset') { continue }
        if ($type -in 'checkbox', 'radio' -and $tag -notmatch '\bchecked\b') { continue }
        $form[$name] = [Net.WebUtility]::HtmlDecode([regex]::Match($tag, 'value\s*=\s*"([^"]*)"', 'IgnoreCase').Groups[1].Value)
    }
    foreach ($m in [regex]::Matches($Html, '<textarea\b[^>]*name\s*=\s*"([^"]*)"[^>]*>(.*?)</textarea>', 'IgnoreCase, Singleline')) {
        $form[$m.Groups[1].Value] = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value)
    }
    foreach ($m in [regex]::Matches($Html, '<select\b[^>]*name\s*=\s*"([^"]*)"[^>]*>(.*?)</select>', 'IgnoreCase, Singleline')) {
        $sel = [regex]::Match($m.Groups[2].Value, '<option\b[^>]*\bselected\b[^>]*value\s*=\s*"([^"]*)"|<option\b[^>]*value\s*=\s*"([^"]*)"[^>]*\bselected\b', 'IgnoreCase')
        if ($sel.Success) { $form[$m.Groups[1].Value] = [Net.WebUtility]::HtmlDecode($sel.Groups[1].Value + $sel.Groups[2].Value) }
    }
    return $form
}

function Resolve-BggCookieForComments {
    param([string]$Cookie, [string]$SessionFile)
    if ($Cookie) { return $Cookie.Trim() }
    if (Test-Path $SessionFile) {
        $s = Get-Content $SessionFile -Raw | ConvertFrom-Json
        if ($s.PSObject.Properties.Name -contains 'cookies' -and $s.cookies) {
            $parts = foreach ($p in $s.cookies.PSObject.Properties) { if ($p.Value) { "$($p.Name)=$($p.Value)" } }
            if ($parts) { return ($parts -join '; ') }
        }
        if ($s.PSObject.Properties.Name -contains 'cookie' -and $s.cookie) { return ([string]$s.cookie).Trim() }
    }
    if ($env:BGG_COOKIE) { return $env:BGG_COOKIE.Trim() }
    throw "No BGG cookie found. Run systems/bgg-integration/auth/Login-Bgg.ps1 first to populate $SessionFile."
}

function Resolve-BggUsernameForComments {
    param([string]$Username, [string]$SessionFile)
    if ($Username) { return $Username }
    if (Test-Path $SessionFile) { $s = Get-Content $SessionFile -Raw | ConvertFrom-Json; if ($s.username) { return [string]$s.username } }
    if ($env:BGG_USERNAME) { return $env:BGG_USERNAME }
    throw 'No BGG username found. Provide -Username or run Login-Bgg.ps1 first.'
}
