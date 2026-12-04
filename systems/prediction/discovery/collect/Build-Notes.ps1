# Turns the model view CSV into:
#   data/publish/queue/pending-comment-updates.json  (one model block per game, for BGG private comments)
#   data/working/discovery/review/<date>-tiers.md     (advisory tier review: biggest disagreements)
# Advisory only. Never changes a rating, rank or tier.

Set-StrictMode -Version Latest

function Format-DiscoveryNote {
    param([Parameter(Mandatory)]$Row, $Game, [Parameter(Mandatory)][string]$Date)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $lines = [System.Collections.Generic.List[string]]::new()
    $manual = ([double]$Row.manual).ToString('0.000', $inv)
    if ($Row.tier -eq 'F') {
        $lines.Add("Manual: $manual, tier F (not for me)")
    } else {
        $lines.Add("Model: $($Row.model), tier $($Row.model_tier) (#$($Row.model_rank) of $($Row.of), $Date)")
        $lines.Add("Manual: $manual, tier $($Row.tier) (#$($Row.manual_rank) of $($Row.of), #$($Row.tier_pos) of $($Row.tier_size) in $($Row.tier))")
        $gap = [int]$Row.rank_gap
        $lines.Add($(if ($gap -gt 0) { "Gap: model $gap places higher" } elseif ($gap -lt 0) { "Gap: model $(-$gap) places lower" } else { 'Gap: none' }))
    }
    if ($Game) {
        $status = if ($Game.collection_to_exit) { 'Owned, marked to exit' } elseif ($Game.collection) { 'Owned' } elseif ($Game.previously_owned) { 'Moved on' } else { 'Not owned' }
        $facts = @("Plays: $($Game.num_plays)", $status)
        if ($Game.bgg_rating) { $facts += 'BGG {0} ({1:N0} ratings)' -f ([double]$Game.bgg_rating).ToString('0.0', $inv), [int]$Game.num_ratings }
        if ($Game.complexity) { $facts += 'weight ' + ([double]$Game.complexity).ToString('0.0', $inv) }
        $lines.Add($facts -join ' · ')
    }
    if ($Row.evidence) { $lines.Add("Why: $($Row.evidence)") }
    return ($lines -join "`n")
}

function New-DiscoveryNotes {
    param(
        [Parameter(Mandatory)][string]$ViewPath,
        [Parameter(Mandatory)][string]$Date,
        [string]$CanonicalPath = 'data/working/canonical/games.json',
        [string]$QueuePath = 'data/publish/queue/pending-comment-updates.json',
        [string]$ReviewDir = 'data/working/discovery/review'
    )
    $view = @(Import-Csv $ViewPath)
    $canonical = @{}
    foreach ($g in @(Get-Content $CanonicalPath -Raw | ConvertFrom-Json)) {
        if (-not $canonical.ContainsKey([int]$g.bgg_id)) { $canonical[[int]$g.bgg_id] = $g }
    }

    $queue = foreach ($row in $view) {
        [pscustomobject]@{
            bgg_id = [int]$row.bgg_id
            name   = $row.name
            block  = Format-DiscoveryNote -Row $row -Game $canonical[[int]$row.bgg_id] -Date $Date
        }
    }
    New-Item -ItemType Directory -Force (Split-Path $QueuePath) | Out-Null
    ConvertTo-Json @($queue) -Depth 3 | Set-Content -Path $QueuePath -Encoding utf8
    Write-Host "Queued $(@($queue).Count) model notes -> $QueuePath (push with systems/bgg-integration/comments/run.ps1 -WhatIf first)"

    # Tier review: games the model would place two or more tiers away, largest rank gap first.
    # One tier apart is within the model's normal error (about 87% of games land within one tier).
    $order = 'S', 'A', 'B', 'C', 'D'
    $moves = @($view | Where-Object { $_.tier -ne 'F' -and [Math]::Abs($order.IndexOf($_.model_tier) - $order.IndexOf($_.tier)) -ge 2 } |
        Sort-Object { [Math]::Abs([int]$_.rank_gap) } -Descending)
    $md = [System.Text.StringBuilder]::new()
    [void]$md.AppendLine("# Tier review, $Date (advisory)")
    [void]$md.AppendLine()
    [void]$md.AppendLine("Model: $($view[0].model_kind), out of fold. Your tiers are unchanged; any move is yours, in your ranking tools.")
    foreach ($dir in 'up', 'down') {
        $set = @($moves | Where-Object { ($order.IndexOf($_.model_tier) -lt $order.IndexOf($_.tier)) -eq ($dir -eq 'up') })
        [void]$md.AppendLine()
        [void]$md.AppendLine("## Model would place $dir ($($set.Count))")
        [void]$md.AppendLine()
        [void]$md.AppendLine('| Game | Yours | Model | Rank gap | Status | Why |')
        [void]$md.AppendLine('|---|---|---|---|---|---|')
        foreach ($r in $set) {
            $g = $canonical[[int]$r.bgg_id]
            $status = if (-not $g) { '' } elseif ($g.collection_to_exit) { 'exit' } elseif ($g.collection) { 'owned' } elseif ($g.previously_owned) { 'moved on' } else { 'not owned' }
            [void]$md.AppendLine("| $($r.name) | $($r.tier) $($r.manual) | $($r.model_tier) $($r.model) | $($r.rank_gap) | $status | $($r.evidence) |")
        }
    }
    New-Item -ItemType Directory -Force $ReviewDir | Out-Null
    $reviewPath = Join-Path $ReviewDir "$Date-tiers.md"
    Set-Content -Path $reviewPath -Value $md.ToString() -Encoding utf8
    Write-Host "Tier review -> $reviewPath ($($moves.Count) games the model would place two or more tiers away)"
}
