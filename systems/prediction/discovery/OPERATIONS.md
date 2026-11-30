# Personal rating model: operations

Learns only from the operator's BGG ratings and predicts how he would rate other
games. Design and gates: [SPEC.md](SPEC.md). Contracts: [../CONTRACTS.md](../CONTRACTS.md).

## Prerequisites

- .NET 10 SDK.
- `$env:BGG_API_KEY`: a registered BGG application token, needed for `collect` and `rank`.
  Never print it or store it in tracked files.
- The local bgg-mcp server, needed for `collect`. If Docker Desktop isn't running, start it with
  `./tools/bgg-mcp/bgg-mcp.exe -mode http -port 8080`.

## Commands (from the repository root)

```powershell
./systems/prediction/discovery/run.ps1 -Step collect   # rated games' BGG details -> games.csv
./systems/prediction/discovery/run.ps1 -Step check     # cross-validate, select and save models
./systems/prediction/discovery/run.ps1 -Step rank -Games data/reports/nominations/<date>-ranked.csv
./systems/prediction/discovery/run.ps1 -Step rank -Games '463637,408180'
./systems/prediction/discovery/run.ps1 -Step test      # xUnit suite
```

- **After a Pull:** run `collect` and then `check` again, so the model learns from new ratings.
  `collect` only fetches games it hasn't cached.
- **`check`** writes `data/working/discovery/check/<hash>.md` and `latest.json`. Results can be
  repeated exactly: the same ratings give the same model hash.
- **`rank`** with a club `ranked.csv` shows the experimental score next to the current club
  score (`current_club_predicted`). Each run is saved, time-stamped, under
  `data/working/discovery/runs/` before play.
- **`suggest`** isn't available until a model passes both gates.

## Reading the output

- `experimental_predicted` is a predicted rating. The model has passed only the ranking gate, so
  use it to **order** games, not as an exact rating.
- `limited_rating_history = true` means fewer than 3 feature groups rest on 2 or more rated
  games. It's a label, not a measured accuracy penalty.
- `evidence` quotes rating history. A designer's evidence can be inflated when deluxe or
  duplicate editions are rated as separate games.
- The model knows nothing outside BGG. Dislikes recorded only in the repo notes, and not in BGG
  ratings, don't lower a score.
