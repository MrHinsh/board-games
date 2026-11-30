# mrhinsh-bg-rank

Rank a list of board games (BGG ids or a club ranked.csv) with the personal rating model trained only on the operator's BGG ratings. Advisory and experimental: it has passed the ranking gate, not the accuracy gate, so present the result as an order, not as ratings. Each run is saved before play. Needs $env:BGG_API_KEY. Use for "would I like X or Y", "rank these games".

## Run

```powershell
./.agents/skills/mrhinsh-bg-rank/scripts/run.ps1 -Step rank -Games '463637,408180'
./.agents/skills/mrhinsh-bg-rank/scripts/run.ps1 -Step rank -Games data/reports/nominations/<date>-ranked.csv
```

Find BGG ids with the bgg-mcp `bgg-search` tool when only names are given.
Retrain after a Pull: `-Step collect`, then `-Step check`.

Operations and output fields: `systems/prediction/discovery/OPERATIONS.md`.
Design and gates: `systems/prediction/discovery/SPEC.md`.
