Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '../top10/Top10Helpers.ps1')

# A list definition from lists.json turned into a game filter on canonical games.json rows.
function New-GeekListFilter {
    param([Parameter(Mandatory)]$Definition)
    $d = $Definition
    $has = { param($o, $n) $o.PSObject.Properties[$n] -and $null -ne $o.$n }
    $minWeight = if (& $has $d 'minWeight') { [double]$d.minWeight } else { $null }
    $incCat = if (& $has $d 'includeCategories') { @($d.includeCategories) } else { @() }
    $excCat = if (& $has $d 'excludeCategories') { @($d.excludeCategories) } else { @() }
    $incMech = if (& $has $d 'includeMechanics') { @($d.includeMechanics) } else { @() }
    return {
        $cats = @($_.categories); $mechs = @($_.mechanics)
        ($null -eq $minWeight -or [double]$_.complexity -ge $minWeight) -and
        ($incCat.Count -eq 0 -or @($cats | Where-Object { $_ -in $incCat }).Count -gt 0) -and
        (@($cats | Where-Object { $_ -in $excCat }).Count -eq 0) -and
        ($incMech.Count -eq 0 -or @($mechs | Where-Object { $_ -in $incMech }).Count -gt 0)
    }.GetNewClosure()
}

# Steps that turn the current list order into the wanted one. Positions are 1-based.
# Removes first, then walks the wanted order: a game in the wrong place is removed and
# re-inserted at its position; a missing game is inserted.
function Get-GeekListSteps {
    param([object[]]$Current, [Parameter(Mandatory)][object[]]$Wanted)
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($Current)) { $list.Add($c) }
    $wantIds = @($Wanted | ForEach-Object { [int]$_.bgg_id })
    $steps = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($list | Where-Object { [int]$_.BggId -notin $wantIds })) {
        $steps.Add([pscustomobject]@{ Op = 'remove'; ItemId = $c.ItemId; BggId = [int]$c.BggId })
        [void]$list.Remove($c)
    }
    for ($i = 0; $i -lt $Wanted.Count; $i++) {
        $want = [int]$Wanted[$i].bgg_id
        if ($i -lt $list.Count -and [int]$list[$i].BggId -eq $want) { continue }
        $existing = @($list | Where-Object { [int]$_.BggId -eq $want })
        if ($existing.Count) {
            $steps.Add([pscustomobject]@{ Op = 'remove'; ItemId = $existing[0].ItemId; BggId = $want })
            [void]$list.Remove($existing[0])
        }
        $steps.Add([pscustomobject]@{ Op = 'add'; Index = $i + 1; BggId = $want; Name = $Wanted[$i].name })
        $list.Insert($i, [pscustomobject]@{ ItemId = $null; BggId = $want })
    }
    return $steps
}
