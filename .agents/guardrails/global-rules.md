# Global Guardrails

## Purpose
This file defines non-negotiable rules for agents working in this repository.

## Source Of Truth
- Treat files under `data/working/canonical/` as the canonical working dataset.
- Treat files under `data/raw/` as immutable snapshots.
- Never overwrite immutable snapshots in place.

## Workflow Order
- Follow this order for refresh operations:
  1. Fetch raw snapshot
  2. Reconcile into canonical
  3. Rank and report
- Do not skip reconcile when canonical may contain manual edits.

## Safety Rules
- Never commit secrets, cookies, tokens, or credential material.
- Never print full cookie values to logs or terminal output.
- Never write auth material into tracked files under `data/`, `.agents/skills/`, or repo docs.
- Always mask sensitive values in human-facing output.

## Rating And Ordering Integrity Rules
- Integer game ratings (1-10) are the operator's personal judgment from playing the game.
- Game ordering (stack rank, rank-within-tier, tier moves) is also the operator's judgment,
  entered directly or via external human-comparison tools (e.g. PubMeeple pairwise ranking).
- Agents must never change, auto-fill or reorder ratings or rankings. An agent may produce an
  advisory tier review, listing games whose model prediction disagrees with their current tier,
  only when the operator asks for one. Any move is made by the operator in their own ranking tools.
- Agent responsibilities end at: preparing/enriching intake and ranking sheets, applying
  ratings/orderings the operator entered, and rebuilding derived artifacts. The conversion
  of operator-chosen order into decimal ratings is deterministic script work only.

## Context Economy Rules
- Never load `data/**` JSON/CSV files wholesale into agent context; `games.json` is ~420 KB.
  Use scripts or targeted queries to extract only the rows/fields needed.
- Do not re-read large docs already summarized in the current session.
- Deterministic work belongs in scripts, not in agent reasoning. If a sequence is fixed,
  wrap it in a `run.ps1` rather than having agents step through it manually.

## Script Change Rules
- Preserve existing script entrypoints and parameter names unless explicitly asked to break them.
- Prefer additive changes and backward-compatible defaults.
- Keep PowerShell scripts strict (`Set-StrictMode -Version Latest`).

## MCP Rules
- MCP calls should not pass cookie values through query parameters.
- MCP authentication should be configured through server environment configuration only.

## Write Operation Rules (BGG web writes)
- Any script performing direct writes to BGG web endpoints must resolve auth cookie from local cache first.
- Default cookie cache location is `.local/secrets/bgg-session.json`.
- Write scripts may accept explicit `-Cookie` override for emergency/manual operations.

## Definition Of Done
- Script parses without syntax errors.
- Behavior matches guardrails in this file.
- Any changed auth path is validated with a non-destructive path or parse check.
