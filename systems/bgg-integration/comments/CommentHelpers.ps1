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
    # Attribute values may be in single or double quotes.
    function Get-Attr([string]$Tag, [string]$Name) {
        $m = [regex]::Match($Tag, "\b$Name\s*=\s*(?:""([^""]*)""|'([^']*)'|([^\s>]+))", 'IgnoreCase')
        if (-not $m.Success) { return $null }
        return $m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value
    }
    $form = [ordered]@{}
    foreach ($m in [regex]::Matches($Html, '<input\b[^>]*>', 'IgnoreCase')) {
        $tag = $m.Value
        $name = Get-Attr $tag 'name'
        if (-not $name) { continue }
        $type = ([string](Get-Attr $tag 'type')).ToLowerInvariant()
        if ($type -in 'button', 'submit', 'reset') { continue }
        # Browser-only date pickers; the hidden field next to each carries the real value.
        if ($type -eq 'date') { continue }
        if ($type -in 'checkbox', 'radio' -and $tag -notmatch '\bchecked\b') { continue }
        $form[$name] = [Net.WebUtility]::HtmlDecode([string](Get-Attr $tag 'value'))
    }
    foreach ($m in [regex]::Matches($Html, '(<textarea\b[^>]*>)(.*?)</textarea>', 'IgnoreCase, Singleline')) {
        $name = Get-Attr $m.Groups[1].Value 'name'
        if ($name) { $form[$name] = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value) }
    }
    foreach ($m in [regex]::Matches($Html, '(<select\b[^>]*>)(.*?)</select>', 'IgnoreCase, Singleline')) {
        $name = Get-Attr $m.Groups[1].Value 'name'
        if (-not $name) { continue }
        $form[$name] = ''
        foreach ($o in [regex]::Matches($m.Groups[2].Value, '<option\b[^>]*>', 'IgnoreCase')) {
            if ($o.Value -match '\bselected\b') { $form[$name] = [Net.WebUtility]::HtmlDecode([string](Get-Attr $o.Value 'value')) }
        }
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
