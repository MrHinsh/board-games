# Shared helpers for writing to a BGG collection through geekcollection.php, with the signed-in
# cookie from Login-Bgg.ps1. Reads go to the live collection page and edit forms (never the XML
# API, which is cached and does not return private info), so every write can be read back.
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '../comments/CommentHelpers.ps1')

function New-BggWebSession {
    param([string]$Username, [string]$Cookie, [string]$SessionFile = '.\.local\secrets\bgg-session.json',
        [string]$Endpoint = 'https://boardgamegeek.com')
    $c = Resolve-BggCookieForComments -Cookie $Cookie -SessionFile $SessionFile
    $u = Resolve-BggUsernameForComments -Username $Username -SessionFile $SessionFile
    [pscustomobject]@{
        Endpoint = $Endpoint; Username = $u
        Headers = @{
            Accept = 'text/javascript, text/html, application/xml, text/xml, */*'
            'X-Requested-With' = 'XMLHttpRequest'
            Referer = "$Endpoint/collection/user/$([uri]::EscapeDataString($u))"
            Cookie = $c
        }
    }
}

# One request, retried with growing waits when BGG answers 429 (too many requests) or 202 (busy).
function Invoke-BggWeb {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Path, [hashtable]$Form)
    $headers = @{} + $Session.Headers
    $wait = 5
    for ($a = 0; $a -lt 6; $a++) {
        try {
            if ($Form) {
                $headers['content-type'] = 'application/x-www-form-urlencoded; charset=UTF-8'
                $headers['Origin'] = $Session.Endpoint
                $r = Invoke-WebRequest -Uri "$($Session.Endpoint)$Path" -Method Post -Headers $headers -Body $Form
            } else {
                $r = Invoke-WebRequest -Uri "$($Session.Endpoint)$Path" -Headers $headers
            }
            if ($r.StatusCode -ne 202) { return $r }
        } catch {
            $code = 0
            if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
            if ($code -ne 429) { throw }
        }
        Start-Sleep -Seconds $wait
        $wait = [Math]::Min($wait * 2, 60)
    }
    throw "BGG kept refusing $Path (rate limited); nothing more was sent."
}

# The live collection rows for one game: collid and the rating shown (null when unrated).
function Get-BggCollectionRows {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][int]$GameId)
    $html = [string](Invoke-BggWeb -Session $Session -Path "/collection/user/$([uri]::EscapeDataString($Session.Username))?id=$GameId&ff=1").Content
    $parts = [regex]::Split($html, "(?=<tr\b[^>]*\bid=['""]row_\d+)")
    foreach ($p in $parts) {
        $m = [regex]::Match($p, "^<tr\b[^>]*\bid=['""]row_(\d+)")
        if (-not $m.Success) { continue }
        $cell = [regex]::Match($p, "class=['""][^'""]*collection_rating[^'""]*['""][^>]*>(.*?)</td>", 'Singleline')
        $text = if ($cell.Success) { (([regex]::Replace($cell.Groups[1].Value, '<[^>]+>', ' ')).Trim() -split '\s+')[0] } else { '' }
        $rating = $null
        $v = 0.0
        if ([double]::TryParse($text, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { $rating = $v }
        [pscustomobject]@{ CollId = [int]$m.Groups[1].Value; Rating = $rating }
    }
}

function Get-BggEditForm {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][int]$CollId, [Parameter(Mandatory)][int]$GameId,
        [string]$FieldName = 'ownership')
    $r = Invoke-BggWeb -Session $Session -Path "/geekcollection.php?collid=$CollId&fieldname=$FieldName&objecttype=thing&objectid=$GameId&ajax=1&action=editdata"
    $form = ConvertFrom-BggEditForm -Html ([string]$r.Content + ' ')
    if (-not $form.Contains('collid')) { throw "BGG returned no edit form for collid $CollId. Is the sign-in still valid?" }
    return $form
}

# Sends a whole edit form back, so only the fields the caller changed are changed.
function Save-BggEditForm {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][System.Collections.IDictionary]$Form)
    $body = @{}
    foreach ($k in $Form.Keys) { $body[$k] = [string]$Form[$k] }
    $body['ajax'] = '1'; $body['action'] = 'savedata'
    $r = Invoke-BggWeb -Session $Session -Path '/geekcollection.php' -Form $body
    if ($r.StatusCode -ne 200) { throw "BGG save failed with HTTP $($r.StatusCode)." }
}
