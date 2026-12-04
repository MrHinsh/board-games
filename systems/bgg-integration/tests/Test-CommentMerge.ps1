# Offline tests for the private-comment merge and edit-form parsing. Never calls BGG.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../comments/CommentHelpers.ps1')

function Assert-Equal($Actual, $Expected, $Label) {
    if ($Actual -ne $Expected) { throw "$Label`n expected: [$Expected]`n actual:   [$Actual]" }
}

Assert-Equal (Merge-ModelBlock -Existing '' -Block 'Model: 7.4') "--- model ---`nModel: 7.4" 'empty comment gets the block only'
Assert-Equal (Merge-ModelBlock -Existing 'Bought at Essen' -Block 'Model: 7.4') "Bought at Essen`n`n--- model ---`nModel: 7.4" 'own text kept above the block'
Assert-Equal (Merge-ModelBlock -Existing "Bought at Essen`r`n`r`n--- model ---`r`nModel: 6.0" -Block 'Model: 7.4') "Bought at Essen`n`n--- model ---`nModel: 7.4" 'old block replaced, own text kept'
$once = Merge-ModelBlock -Existing 'Note' -Block 'Model: 7.4'
Assert-Equal (Merge-ModelBlock -Existing $once -Block 'Model: 7.4') $once 'unchanged block is a no-op'

$html = @'
<form><input type="hidden" name="collid" value="123"><input type="text" name="pricepaid" value="45.00">
<input type="checkbox" name="own" value="1" checked><input type="checkbox" name="wishlist" value="1">
<select name="pp_currency"><option value="USD">USD</option><option value="GBP" selected>GBP</option></select>
<textarea name="privatecomment">Mine &amp; yours</textarea><input type="submit" name="B1" value="Save"></form>
'@
$f = ConvertFrom-BggEditForm -Html $html
$bgg = @'
<input type='hidden' name='collid' 	   value="9"><select name='pp_currency' id='x'><option><option  value="EUR" selected>EUR</select>
<input type='hidden' name='acquisitiondate' value="2024-01-02"><input name="dateinput" type="date" value="2024-01-02" />
<textarea style='width:100%' name='privatecomment' id='privatecomment'>Own note</textarea>
'@
$b = ConvertFrom-BggEditForm -Html $bgg
Assert-Equal $b['collid'] '9' 'single-quoted name'
Assert-Equal $b['pp_currency'] 'EUR' 'selected currency'
Assert-Equal $b['acquisitiondate'] '2024-01-02' 'hidden date kept'
Assert-Equal $b.Contains('dateinput') $false 'date picker left out'
Assert-Equal $b['privatecomment'] 'Own note' 'single-quoted textarea'
Assert-Equal $f['collid'] '123' 'hidden input'
Assert-Equal $f['pricepaid'] '45.00' 'price paid kept'
Assert-Equal $f['own'] '1' 'checked box kept'
Assert-Equal $f.Contains('wishlist') $false 'unchecked box left out'
Assert-Equal $f['pp_currency'] 'GBP' 'selected option kept'
Assert-Equal $f['privatecomment'] 'Mine & yours' 'textarea decoded'
Assert-Equal $f.Contains('B1') $false 'submit button left out'
Write-Host 'Test-CommentMerge: all passed'
