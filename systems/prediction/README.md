# Prediction System

Owns advisory enjoyment predictions, model evidence, club nomination guidance, conference-preview ranking and the personal rating model. Predictions do not become personal ratings.

## Implementation

| Subsystem | Purpose | Entry point |
| --- | --- | --- |
| `model/` | Existing compact taste model shared by club nominations and conference previews | library |
| `club-nominations/` | Rank the club sign-up sheet (with its config and name overrides) | `club-nominations/run.ps1` |
| `conference-previews/` | Rank a BGG GeekPreview with the same taste model | `conference-previews/run.ps1` |
| `discovery/` | Personal rating model: learns only from the operator's BGG ratings, validated by cross-validation gates; ranks any list and (once gated) suggests unowned games | `discovery/run.ps1` |

Conference previews are another candidate source for the existing taste model;
they do not maintain a separate preference model. `discovery/` is a separate,
independently validated model (C# / ML.NET). It runs alongside the existing
taste model and replaces nothing; its club score is shown as experimental. See
[discovery/SPEC.md](discovery/SPEC.md) and [discovery/OPERATIONS.md](discovery/OPERATIONS.md).

Existing skill script paths remain compatibility entrypoints. Run commands from
the repository root; default data paths retain that convention.

## Boundaries

See the [agreed system map](../../.agents/context/system-map.md) for responsibilities,
cross-system workflows and the explicitly unfinished hexagonal refactor.
Each system owns its operations; workflows coordinate them. No predictions or
discovery results authorize changes to the operator's personal preferences.

## Contracts and verification

- [Current contracts](CONTRACTS.md)
- Regression checks live in this system's tests directory and run through
  the repository check. They use local fixtures, not live BGG writes.
  `tests/Test-Discovery.ps1` also runs the discovery xUnit suite (needs the .NET 10 SDK).
