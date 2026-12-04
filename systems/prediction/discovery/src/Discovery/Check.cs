using System.Diagnostics;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Discovery;

public sealed record FoldResult(int Seed, int Fold, Dictionary<string, double> Mae, Dictionary<string, double> Spearman, Dictionary<string, double> TopFifth)
{
    public Dictionary<string, double> TierExact { get; init; } = [];
    public Dictionary<string, double> TierWithinOne { get; init; } = [];
}

public sealed record GateResult(string Candidate, bool MaePass, bool SpearmanPass, string MaeDetail, string SpearmanDetail)
{
    public bool Pass => MaePass && SpearmanPass;
}

public static class Check
{
    public static readonly int[] Seeds = [1, 2, 3, 4, 5];
    public const int Folds = 5;
    public const double MaeMargin = 0.15;
    public const double SpearmanMargin = 0.05;
    public const int FoldsToWin = 20;

    public const string Mean = "Martin's mean";
    public const string Bgg = "BGG average (calibrated)";
    public const string Ridge = "Ridge";
    public const string Lgbm = "LightGBM";
    public const string Pair = "Pairwise";
    public const string ModeTier = "Most common tier";

    public static List<FoldResult> CrossValidate(IReadOnlyList<Game> games)
    {
        var results = new List<FoldResult>();
        foreach (var seed in Seeds)
            for (int fold = 0; fold < Folds; fold++)
            {
                // Test games are set aside before anything rating-derived is calculated.
                var (train, test) = Split(games, seed, fold);
                results.Add(RunFold(seed, fold, train, test));
            }
        return results;
    }

    /// <summary>Games in one series (same title before any ':') always share a fold.</summary>
    public static string SeriesKey(Game g)
    {
        int i = g.Name.IndexOf(':');
        return (i > 0 ? g.Name[..i] : g.Name).Trim().ToLowerInvariant();
    }

    public static (List<Game> Train, List<Game> Test) Split(IReadOnlyList<Game> games, int seed, int fold)
    {
        var groups = games.GroupBy(SeriesKey).OrderBy(g => g.Key, StringComparer.Ordinal).ToArray();
        new Random(seed).Shuffle(groups);
        var testKeys = groups.Where((_, i) => i % Folds == fold).Select(g => g.Key).ToHashSet();
        return (games.Where(g => !testKeys.Contains(SeriesKey(g))).ToList(), games.Where(g => testKeys.Contains(SeriesKey(g))).ToList());
    }

    /// <summary>Lowest rating used for training. F-tier ratings (below 5) only mark "not for me";
    /// the number itself was never considered (decision 2026-12-01), so they are not trained on.</summary>
    public const double MinTrainingRating = 5.0;

    public static bool NotForMe(double rating) => rating < MinTrainingRating;

    /// <summary>The games the model learns from: one row per game, F tier left out.</summary>
    public static List<Game> TrainingSet(List<Game> loaded, string dataDir) =>
        CollapseEditions(loaded, Path.Combine(dataDir, "..", "canonical", "equivalent-games.json"))
            .Where(g => !NotForMe(g.Rating)).ToList();

    /// <summary>Keeps one row per game: linked editions in equivalent-games.json collapse to the primary id.</summary>
    public static List<Game> CollapseEditions(List<Game> games, string equivalentPath)
    {
        if (!File.Exists(equivalentPath)) return games;
        using var doc = JsonDocument.Parse(File.ReadAllText(equivalentPath));
        var drop = new HashSet<int>();
        var ids = games.Select(g => g.BggId).ToHashSet();
        foreach (var e in doc.RootElement.EnumerateArray())
        {
            int primary = e.GetProperty("primary_bgg_id").GetInt32();
            foreach (var l in e.GetProperty("linked_bgg_ids").EnumerateArray())
                // Keep the linked row only if the primary isn't rated.
                if (ids.Contains(primary)) drop.Add(l.GetInt32());
        }
        return games.Where(g => !drop.Contains(g.BggId)).ToList();
    }

    public static FoldResult RunFold(int seed, int fold, List<Game> train, List<Game> test)
    {
        var actual = test.Select(g => g.Rating).ToList();
        double mean = train.Average(g => g.Rating);
        var line = Metrics.FitLine(train.Select(g => g.BggAverage).ToList(), train.Select(g => g.Rating).ToList());

        var preds = new Dictionary<string, List<double>>
        {
            [Mean] = test.Select(_ => mean).ToList(),
            [Bgg] = test.Select(g => line.A + line.B * g.BggAverage).ToList(),
            [Ridge] = Predict(TrainedModel.Train(ModelKind.Ridge, train, seed), test),
            [Lgbm] = Predict(TrainedModel.Train(ModelKind.LightGbm, train, seed), test),
            [Pair] = Predict(TrainedModel.Train(ModelKind.Pairwise, train, seed), test),
        };

        // Tier accuracy: predictions become tiers by order, in the training games' tier proportions.
        // "Mode" always guesses the training set's most common tier.
        var trainTiers = train.Select(g => Metrics.TierOf(g.Rating)).ToList();
        var actualTiers = actual.Select(Metrics.TierOf).ToList();
        int mode = trainTiers.GroupBy(t => t).OrderByDescending(g => g.Count()).ThenBy(g => g.Key).First().Key;
        var tierAcc = preds.Where(p => p.Key != Mean)
            .ToDictionary(p => p.Key, p => Metrics.TierAccuracy(actualTiers, Metrics.TiersByOrder(p.Value, trainTiers)));
        tierAcc[ModeTier] = Metrics.TierAccuracy(actualTiers, actualTiers.Select(_ => mode).ToList());

        return new FoldResult(seed, fold,
            preds.ToDictionary(p => p.Key, p => Metrics.Mae(actual, p.Value)),
            preds.ToDictionary(p => p.Key, p => Metrics.Spearman(actual, p.Value)),
            preds.ToDictionary(p => p.Key, p => Metrics.TopFifthHit(actual, p.Value)))
        {
            TierExact = tierAcc.ToDictionary(t => t.Key, t => t.Value.Exact),
            TierWithinOne = tierAcc.ToDictionary(t => t.Key, t => t.Value.WithinOne),
        };
    }

    static List<double> Predict(TrainedModel m, List<Game> test) => test.Select(m.Predict).ToList();

    /// <summary>Out-of-fold ridge predictions for every game (first seed), for the misses list.</summary>
    public static List<(Game Game, double Predicted, int PredictedTier)> OutOfFold(IReadOnlyList<Game> games, ModelKind kind = ModelKind.Ridge)
    {
        var result = new List<(Game, double, int)>();
        for (int fold = 0; fold < Folds; fold++)
        {
            var (train, test) = Split(games, Seeds[0], fold);
            var model = TrainedModel.Train(kind, train, Seeds[0]);
            var p = test.Select(model.Predict).ToList();
            var tiers = Metrics.TiersByOrder(p, train.Select(g => Metrics.TierOf(g.Rating)).ToList());
            for (int i = 0; i < test.Count; i++) result.Add((test[i], p[i], tiers[i]));
        }
        return result;
    }

    static string MissesCsv(List<(Game Game, double Predicted, int PredictedTier)> oof)
    {
        var sb = new StringBuilder("bgg_id,name,rating,actual_tier,predicted_tier,tier_gap,predicted_rank_score,designers,weight,year\n");
        foreach (var (g, p, t) in oof.OrderByDescending(x => Math.Abs(Metrics.TierOf(x.Game.Rating) - x.PredictedTier)).ThenByDescending(x => Math.Abs(x.Game.Rating - x.Predicted)))
            sb.AppendLine(string.Join(",", g.BggId, "\"" + g.Name.Replace("\"", "\"\"") + "\"", g.Rating.ToString("F3", CultureInfo.InvariantCulture),
                Metrics.Tiers[Metrics.TierOf(g.Rating)], Metrics.Tiers[t], t - Metrics.TierOf(g.Rating),
                p.ToString("F2", CultureInfo.InvariantCulture), "\"" + string.Join("|", g.Designers) + "\"",
                g.Weight.ToString("F2", CultureInfo.InvariantCulture), g.Year));
        return sb.ToString();
    }

    public static GateResult Gate(List<FoldResult> r, string candidate, string[] maeBaselines, string[] spearmanBaselines)
    {
        string bestMae = maeBaselines.MinBy(b => r.Average(f => f.Mae[b]))!;
        double cMae = r.Average(f => f.Mae[candidate]), bMae = r.Average(f => f.Mae[bestMae]);
        int maeWins = r.Count(f => f.Mae[candidate] < f.Mae[bestMae]);
        bool maePass = cMae <= bMae - MaeMargin && maeWins >= FoldsToWin;

        string bestSp = spearmanBaselines.MaxBy(b => r.Average(f => f.Spearman[b]))!;
        double cSp = r.Average(f => f.Spearman[candidate]), bSp = r.Average(f => f.Spearman[bestSp]);
        int spWins = r.Count(f => f.Spearman[candidate] > f.Spearman[bestSp]);
        bool spPass = cSp >= bSp + SpearmanMargin && spWins >= FoldsToWin;

        return new GateResult(candidate, maePass, spPass,
            $"{cMae:F3} vs best baseline {bestMae} {bMae:F3} (needs ≤ {bMae - MaeMargin:F3}); lower in {maeWins}/{r.Count} folds (needs {FoldsToWin})",
            $"{cSp:F3} vs best baseline {bestSp} {bSp:F3} (needs ≥ {bSp + SpearmanMargin:F3}); higher in {spWins}/{r.Count} folds (needs {FoldsToWin})");
    }

    public static string Sha256(string path)
    {
        using var s = File.OpenRead(path);
        return Convert.ToHexStringLower(SHA256.HashData(s));
    }

    static string GitCommit()
    {
        try
        {
            var p = Process.Start(new ProcessStartInfo("git", "rev-parse HEAD") { RedirectStandardOutput = true, UseShellExecute = false })!;
            var o = p.StandardOutput.ReadToEnd().Trim(); p.WaitForExit();
            var dirty = Process.Start(new ProcessStartInfo("git", "status --porcelain") { RedirectStandardOutput = true, UseShellExecute = false })!;
            var d = dirty.StandardOutput.ReadToEnd(); dirty.WaitForExit();
            return string.IsNullOrWhiteSpace(d) ? o : o + " (working tree has uncommitted changes)";
        }
        catch { return "unknown"; }
    }

    /// <summary>Runs the full check, trains the selected model on all games and writes the report.</summary>
    public static int Run(string dataDir)
    {
        string gamesPath = Path.Combine(dataDir, "games.csv");
        var loaded = GameCsv.Load(gamesPath);
        var games = TrainingSet(loaded, dataDir);
        Console.WriteLine($"Loaded {loaded.Count} rated games; {games.Count} after merging duplicate editions and leaving out F tier.");

        string snapHash = Sha256(gamesPath);
        Directory.CreateDirectory(Path.Combine(dataDir, "snapshots"));
        string snapPath = Path.Combine(dataDir, "snapshots", snapHash + ".csv");
        if (!File.Exists(snapPath)) File.Copy(gamesPath, snapPath);

        var r = CrossValidate(games);
        var lgbmGate = Gate(r, Lgbm, [Mean, Bgg, Ridge], [Bgg, Ridge]);
        var ridgeGate = Gate(r, Ridge, [Mean, Bgg], [Bgg]);
        var pairGate = Gate(r, Pair, [Mean, Bgg], [Bgg]);
        // Suggest needs both gates. Rank needs only the ranking gate (decision 2026-11-30).
        // Pairwise is preferred, then ridge (decision 2026-12-01); LightGBM only if it beats both.
        ModelKind? suggest = lgbmGate.Pass ? ModelKind.LightGbm : pairGate.Pass ? ModelKind.Pairwise : ridgeGate.Pass ? ModelKind.Ridge : null;
        ModelKind? rank = lgbmGate.SpearmanPass ? ModelKind.LightGbm : pairGate.SpearmanPass ? ModelKind.Pairwise : ridgeGate.SpearmanPass ? ModelKind.Ridge : null;

        Directory.CreateDirectory(Path.Combine(dataDir, "model"));
        Directory.CreateDirectory(Path.Combine(dataDir, "check"));
        var hashes = new Dictionary<ModelKind, string>();
        foreach (var kind in new[] { suggest, rank }.OfType<ModelKind>().Distinct())
        {
            var final = TrainedModel.Train(kind, games, Seeds[0]);
            string ext = ModelFiles.Extension(kind);
            string tmp = Path.Combine(dataDir, "model", "pending" + ext);
            final.Save(tmp);
            string h = Sha256(tmp);
            File.Move(tmp, Path.Combine(dataDir, "model", h + ext), overwrite: true);
            hashes[kind] = h;
        }
        string? suggestHash = suggest is { } s1 ? hashes[s1] : null;
        string? rankHash = rank is { } r1 ? hashes[r1] : null;

        string report = Report(games, r, [lgbmGate, pairGate, ridgeGate], suggest, suggestHash, rank, rankHash, snapHash);
        string reportName = (rankHash ?? suggestHash) ?? ("no-model-" + snapHash);
        string reportPath = Path.Combine(dataDir, "check", reportName + ".md");
        File.WriteAllText(reportPath, report, Encoding.UTF8);
        File.WriteAllText(Path.Combine(dataDir, "check", reportName + "-misses.csv"), MissesCsv(OutOfFold(games)), new UTF8Encoding(false));

        File.WriteAllText(Path.Combine(dataDir, "check", "latest.json"), JsonSerializer.Serialize(new LatestCheck(
            suggest?.ToString(), suggestHash, rank?.ToString(), rankHash, snapHash, reportName + ".md",
            DateTime.UtcNow.ToString("o")), new JsonSerializerOptions { WriteIndented = true }));

        Console.WriteLine(report);
        Console.WriteLine($"Report -> {reportPath}");
        return 0;
    }

    static string Report(List<Game> games, List<FoldResult> r, GateResult[] gates,
        ModelKind? selected, string? modelHash, ModelKind? rank, string? rankHash, string snapHash)
    {
        var ci = CultureInfo.InvariantCulture;
        var sb = new StringBuilder();
        sb.AppendLine("# Offline check: personal rating model");
        sb.AppendLine();
        sb.AppendLine($"- Checked at: {DateTime.UtcNow:yyyy-MM-dd HH:mm} UTC");
        sb.AppendLine($"- Rated games: {games.Count}");
        sb.AppendLine($"- Ratings snapshot (SHA-256 of games.csv): `{snapHash}`");
        sb.AppendLine($"- Git commit: `{GitCommit()}`");
        sb.AppendLine($"- Fold seeds: {string.Join(", ", Seeds)} × {Folds} folds = {r.Count} folds; duplicate editions merged, and games in one series (same title before ':') always share a fold; F-tier games (\"not for me\", rating below {MinTrainingRating}) are left out");
        sb.AppendLine($"- Suggest model (both gates): **{(selected is null ? "none: no model passed both gates" : selected.ToString())}**");
        if (selected is { } k) sb.AppendLine($"  - Settings: {ModelSettings.Describe(k)}; file SHA-256 `{modelHash}`");
        sb.AppendLine($"- Rank model (ranking gate only): **{(rank is null ? "none: no model passed the ranking gate" : rank.ToString())}**");
        if (rank is { } rk) sb.AppendLine($"  - Settings: {ModelSettings.Describe(rk)}; file SHA-256 `{rankHash}`");
        sb.AppendLine();
        sb.AppendLine("## Results (mean ± sd over folds)");
        sb.AppendLine();
        sb.AppendLine("| Predictor | MAE (lower better) | Spearman (higher better) | 8+ games in top fifth |");
        sb.AppendLine("|---|---|---|---|");
        foreach (var name in new[] { Mean, Bgg, Ridge, Pair, Lgbm })
        {
            string sp = name == Mean ? "undefined (constant)" : Fmt(r.Select(f => f.Spearman[name]));
            string tf = name == Mean ? "n/a" : Fmt(r.Select(f => f.TopFifth[name]).Where(v => !double.IsNaN(v)));
            sb.AppendLine($"| {name} | {Fmt(r.Select(f => f.Mae[name]))} | {sp} | {tf} |");
        }
        sb.AppendLine();
        sb.AppendLine("## Tier accuracy (reported, not a gate)");
        sb.AppendLine();
        sb.AppendLine("Tiers come from the rating bands in `.agents/context/tier-ranking-formula.md`. Each predictor's scores become tiers by order, in the training games' tier proportions, so only the order matters, not the decimal scale.");
        sb.AppendLine();
        sb.AppendLine("| Predictor | Exact tier | Within one tier |");
        sb.AppendLine("|---|---|---|");
        foreach (var name in new[] { ModeTier, Bgg, Ridge, Pair, Lgbm })
            sb.AppendLine($"| {name} | {Fmt(r.Select(f => f.TierExact[name]))} | {Fmt(r.Select(f => f.TierWithinOne[name]))} |");
        var all = games.Select(g => Metrics.TierOf(g.Rating)).ToList();
        sb.AppendLine();
        sb.AppendLine("Tier counts (all rated games): " + string.Join(", ", Metrics.Tiers.Select((t, i) => $"{t} {all.Count(x => x == i)}")));
        sb.AppendLine();
        sb.AppendLine("## Gates");
        sb.AppendLine();
        foreach (var g in gates)
        {
            sb.AppendLine($"**{g.Candidate}**: {(g.Pass ? "PASS" : "FAIL")}");
            sb.AppendLine($"- Rating accuracy: {(g.MaePass ? "pass" : "fail")}. {g.MaeDetail}");
            sb.AppendLine($"- Ranking quality: {(g.SpearmanPass ? "pass" : "fail")}. {g.SpearmanDetail}");
            sb.AppendLine();
        }
        sb.AppendLine("This measures ranking within games already chosen and played. It does not show that the model finds good unknown games; the discovery check does that.");
        return sb.ToString();

        string Fmt(IEnumerable<double> xs)
        {
            var a = xs.ToArray();
            double m = a.Average(), sd = Math.Sqrt(a.Select(x => (x - m) * (x - m)).Average());
            return string.Format(ci, "{0:F3} ± {1:F3}", m, sd);
        }
    }
}
