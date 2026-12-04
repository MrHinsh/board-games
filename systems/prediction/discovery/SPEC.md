# Personal Rating Model: Spec (draft)

Status: draft, approved in principle as a prototype, subject to these changes. Nothing built yet.

## Goal

A model trained on **Martin's own BGG ratings** that predicts how he would rate any other game.
It does two jobs:

1. **Suggest:** games he doesn't own that he would probably rate highly.
2. **Rank:** score a given list, such as the club sign-up sheet's nominations, best first.

The predictions are advisory. They never set, propose or change a personal rating, rank or tier
(`.agents/guardrails/global-rules.md`). This sits alongside the existing taste model and club
scoring and replaces neither.

## How it works

1. **Learn:** every game Martin has rated on BGG is one training example: the game's details in,
   his rating out.
2. **Predict:** apply the trained model to games he hasn't rated and predict his rating for each.
3. **Filter and explain:** apply his preferences and show the evidence behind each score.

## Inputs (BGG only)

**From Martin's BGG collection**

| Field | Use |
|---|---|
| Rating (1–10) | What the model learns to predict |
| Owned | Left out of Suggest by default |
| Previously owned, wishlist, want to play, Don't buy this | Shown as flags. Left out only if `hideKnown` is on |

**Game details (BGG `thing` API, cached)**

| Group | Features |
|---|---|
| People | designers, artists, publisher |
| Kind of game | mechanics, categories, families (series, theme groups) |
| Shape | weight, min/max play time, min/max players, best player count (poll), year |
| Crowd | BGG average rating, number of ratings |
| Optional | "Fans Also Like" overlap with Martin's games rated 8 or above |

## Features

- **Affinity scores:** for each designer, publisher, mechanic, category and family, Martin's
  average rating for games that have it, minus his overall average. Each is pulled towards zero by
  how few rated games it rests on (shrunk mean, k = 3). A game's feature is the average and the
  maximum over its values. For example: `designerAffinityMax`, `mechanicAffinityAvg`.
- **Affinities come only from training data.** Everything calculated from Martin's ratings is
  rebuilt inside each fold from that fold's training games only: his overall mean, every affinity
  table, and the Fans Also Like features. Then, within the training set, each game's own rating is
  left out of its own features (leave-one-out). Test games are set aside before any of this is
  calculated, so a hidden rating can never influence the features used to predict it. The final
  model, used for Suggest and Rank, is built from all rated games in the same way.
- **Shape features:** taken as they are.
- **Crowd features:** BGG average, log of the number of ratings.
- **Fans Also Like (optional):** count and rating-weighted sum of links to the training set's 8+
  games. Turned off until it's confirmed that the data can be fetched reliably and that its use is
  allowed.

## Models

Both models are trained on identical features and folds.

- **Ridge regression** (ML.NET `Sdca` regression with L2 regularisation): the simple personal
  baseline.
- **LightGBM regression** (ML.NET `LightGbm`): the candidate.
- LightGBM is used only if it beats ridge by the margins below. Otherwise ridge is used. That's
  still a valid outcome, and it's easier to explain.
- **Target:** Martin's rating, 1–10. **Output:** the predicted rating, never changed by display
  settings.

## Is it working?

### Offline check (required before use)

5 rounds of 5-fold cross-validation over Martin's rated games, with the same folds for every model.

| Measure | Compared against | "Clearly beats" means |
|---|---|---|
| Mean absolute error (rating accuracy) | Martin's mean, BGG average, ridge | Lower than the best baseline by at least 0.15 rating points, and lower in at least 20 of the 25 folds |
| Spearman correlation (ranking quality) | BGG average, ridge (not Martin's mean, which gives every game the same score, so its correlation is undefined) | Higher than the best baseline by at least 0.05, and higher in at least 20 of the 25 folds |
| Share of hidden 8+ games in the top 20% of predictions | Same as Spearman | Reported, but not a gate |

**Gates per job (decision, 2026-11-30):**
- `suggest` runs only with a model that clears **both** gates.
- `rank` runs with a model that clears the **ranking** gate, since Rank only needs an order. Its
  score stays labelled experimental.

Both refuse to run when no model qualifies, or when the model file's hash doesn't match the check
report.

**Implementation notes:**
- Ridge is solved exactly (standardised features, λ = 1), not with ML.NET's SDCA. SDCA only
  approximates ridge and gave results that couldn't be repeated.
- LightGBM runs single-threaded, so its results can be repeated.

Every check report records:
- the model type and its settings
- a hash of the model file
- a hash of the ratings snapshot
- the git commit
- the fold seeds

A model can only be used with the check report that matches its hash.

**What this check does and doesn't prove:** it measures ranking *within games Martin chose to
play*. It doesn't prove the model finds good games he has never come across. The discovery check
below tests that.

### Discovery check (ongoing)

- Every Suggest and Rank run is saved, dated, before play, in `runs/`. Each game's predicted rating
  and the model hash are recorded.
- When Martin later rates a game that appeared in a saved run, `-Step review` compares the
  prediction with his actual rating.
- The report shows error and hit rate (predicted 8 or above, actually rated 8 or above), separately
  for Suggest and for the club sheet.
- This is the real evidence for "what am I missing". It builds up slowly and isn't a gate.

### Confidence

- Sparse evidence is labelled **"limited rating history"**: most of the game's affinity features
  rest on fewer than 2 rated games. It's a label, not a claim of lower accuracy, until the check
  report measures whether those predictions really have larger errors.

## Explanations

From day one, explanations quote **evidence**, not contributions:
- "You rated 3 games by Martin Wallace, averaging 8.7 (your average is 7.1)."
- "4 of your 9+ games share the mechanic Network and Route Building."
- "Weight 3.8, within the range of your top-rated games."

Contributions in rating points ("+1.1 from designer") are shown **only after** a per-game
attribution method has been checked: the contributions must add up to the prediction minus the
model's base value, within 0.01, for every game in the check set. Until then they are hidden.

## Preferences (filters, applied after scoring)

| Setting | Default |
|---|---|
| `minBggAverage` | 6.0 |
| `minNumRatings` | 100 (Suggest), none (Rank). Adjustable. Lowering it only surfaces newer titles if they are in the candidate pool |
| `weightRange`, `maxPlayTime`, `playerCount`, `minYear` | none |
| `excludeExpansions` | true |
| `hideOwned` | true (Suggest), false (Rank) |
| `hideKnown` (wishlist, want to play, previously owned, Don't buy this) | false |
| `preferLesserKnown` | 0–1, default 0.3: changes the **display order** in Suggest only |

`preferLesserKnown` never changes the predicted rating. The saved run records both the predicted
rating and the display order.

In Rank, games that fail a filter are still shown, with the reason.

## Rank on the club sheet

- From the first run, the new score is shown next to the existing `Score-Nominations.ps1` score,
  labelled **experimental**.
- It is saved before play night, for the discovery check.

## Build order

1. **Prototype on rated games only.** Fetch Martin's collection and details for his rated games
   (a few hundred, cached). Build features, train ridge and LightGBM, and run the offline check.
   No wider catalogue is fetched yet.
2. **Only if the check passes:** fetch the candidate catalogue (BGG top 20k base games, plus Fans
   Also Like links if enabled), then turn on Suggest.
3. Rank can be used once step 1 passes, because it only needs the nominated games' details.

## Technologies

| Job | Technology |
|---|---|
| Collecting from BGG | PowerShell, reusing the existing pull code, XML cache and bgg-mcp server, throttled and able to resume |
| BGG access | **Registered BGG application token: required**. Stored in `.local/secrets/` only |
| Raw storage | XML snapshots in `data/raw/discovery/` (never changed) |
| Working storage | CSV in `data/working/discovery/` |
| Features, training, scoring | C# / **.NET 10 LTS** console app with ML.NET (`Microsoft.ML`, `Microsoft.ML.LightGbm`) |
| Tests | xUnit on a small saved sample, plus a PowerShell test in `systems/prediction/tests/`; never calling BGG live. Includes a test that no test-fold rating reaches any feature |
| Entry point | `systems/prediction/discovery/run.ps1` |
| Settings | `systems/prediction/discovery/config.json` |

## Layout

```
systems/prediction/discovery/
  SPEC.md
  run.ps1                 -Step collect | train | check | suggest | rank | review
  config.json
  collect/                PowerShell: collection, game details, candidates
  src/Discovery/          C#: Features, Folds, Train, Check, Score, Explain, Review
  tests/Discovery.Tests/  xUnit
data/raw/discovery/
data/working/discovery/
  games.csv  ratings.csv
  snapshots/<hash>.csv    ratings snapshot each check used
  model/<hash>.zip        trained model + config
  check/<hash>.md         offline check report for that model
  runs/<date>-suggest.csv  runs/<date>-rank.csv   (predicted rating, display order, model hash)
  review/<date>.md        discovery check
```

## Commands

```
./systems/prediction/discovery/run.ps1 -Step collect [-Scope rated|catalogue]
./systems/prediction/discovery/run.ps1 -Step train
./systems/prediction/discovery/run.ps1 -Step check
./systems/prediction/discovery/run.ps1 -Step rank -Games <ids or nominations file>
./systems/prediction/discovery/run.ps1 -Step suggest -Top 30
./systems/prediction/discovery/run.ps1 -Step review
```

## Collection budget

- **Prototype:** 1 collection call plus details for the rated games, in batches of 20 ids. About
  20–30 calls, a few minutes.
- **Catalogue (after the check passes):** about 1,000 calls for 20k games, roughly 1.5 hours once,
  then monthly.

## Risks

- **Fans Also Like isn't in the official BGG API.** Leave it off unless it's confirmed reliable and
  allowed.
- **A few hundred examples:** the offline check decides whether that's enough.
- **Bias towards the familiar:** the model learns from games Martin has played. The discovery check
  is the only real measure of how much this matters.

## Out of scope

- Writing to BGG, or changing ratings, ranks or tiers.
- Using other people's collections.
- Any LLM. A Foundry Local front end can be added later, calling `suggest` and `rank` as tools.
- Hosting for other users.

## Decisions

- Suggest means "games I don't own". Wishlisted and other known games are included, with flags,
  and `hideKnown` can hide them.
- The club score is shown from day one, labelled experimental, and saved before play.
- `minNumRatings = 100` is an adjustable Suggest default.
- Rank needs only the ranking gate. Suggest needs both gates. (2026-11-30)
- F-tier ratings (below 5) mean only "not for me"; the number was never considered. The model
  trains on S–D only. Rank lists F-rated games last, flagged. Suggest never offers them. (2026-12-01)
- The ratings are a stack ranking (tiers, then head-to-head order), so the preferred model learns
  from order: pairwise least squares on every ordered pair, calibrated back to the rating scale.
  Ridge stays as the fallback. (2026-12-01)
- Writing the model's view to BGG private comments is allowed. Ratings, tiers and public comments
  are never written by the model. (2026-12-04)
