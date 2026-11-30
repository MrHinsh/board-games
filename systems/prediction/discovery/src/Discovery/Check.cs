using System.Diagnostics;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Discovery;

public sealed record FoldResult(int Seed, int Fold, Dictionary<string, double> Mae, Dictionary<string, double> Spearman, Dictionary<string, double> TopFifth);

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

    public static List<FoldResult> CrossValidate(IReadOnlyList<Game> games)
    {
        var results = new List<FoldResult>();
        foreach (var seed in Seeds)
        {
            var order = games.OrderBy(g => g.BggId).ToArray();
            new Random(seed).Shuffle(order);
            for (int fold = 0; fold < Folds; fold++)
            {
                // Test games are set aside before anything rating-derived is calculated.
                var test = order.Where((_, i) => i % Folds == fold).ToList();
                var train = order.Where((_, i) => i % Folds != fold).ToList();
                results.Add(RunFold(seed, fold, train, test));
            }
        }
        return results;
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
        };

        return new FoldResult(seed, fold,
            preds.ToDictionary(p => p.Key, p => Metrics.Mae(actual, p.Value)),
            preds.ToDictionary(p => p.Key, p => Metrics.Spearman(actual, p.Value)),
            preds.ToDictionary(p => p.Key, p => Metrics.TopFifthHit(actual, p.Value)));
    }

    static List<double> Predict(TrainedModel m, List<Game> test) => test.Select(m.Predict).ToList();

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
        var games = GameCsv.Load(gamesPath);
        Console.WriteLine($"Loaded {games.Count} rated games.");

        string snapHash = Sha256(gamesPath);
        Directory.CreateDirectory(Path.Combine(dataDir, "snapshots"));
        string snapPath = Path.Combine(dataDir, "snapshots", snapHash + ".csv");
        if (!File.Exists(snapPath)) File.Copy(gamesPath, snapPath);

        var r = CrossValidate(games);
        var lgbmGate = Gate(r, Lgbm, [Mean, Bgg, Ridge], [Bgg, Ridge]);
        var ridgeGate = Gate(r, Ridge, [Mean, Bgg], [Bgg]);
        // Suggest needs both gates. Rank needs only the ranking gate (decision 2026-11-30).
        ModelKind? suggest = lgbmGate.Pass ? ModelKind.LightGbm : ridgeGate.Pass ? ModelKind.Ridge : null;
        ModelKind? rank = lgbmGate.SpearmanPass ? ModelKind.LightGbm : ridgeGate.SpearmanPass ? ModelKind.Ridge : null;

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

        string report = Report(games, r, lgbmGate, ridgeGate, suggest, suggestHash, rank, rankHash, snapHash);
        string reportName = (rankHash ?? suggestHash) ?? ("no-model-" + snapHash);
        string reportPath = Path.Combine(dataDir, "check", reportName + ".md");
        File.WriteAllText(reportPath, report, Encoding.UTF8);

        File.WriteAllText(Path.Combine(dataDir, "check", "latest.json"), JsonSerializer.Serialize(new LatestCheck(
            suggest?.ToString(), suggestHash, rank?.ToString(), rankHash, snapHash, reportName + ".md",
            DateTime.UtcNow.ToString("o")), new JsonSerializerOptions { WriteIndented = true }));

        Console.WriteLine(report);
        Console.WriteLine($"Report -> {reportPath}");
        return 0;
    }

    static string Report(List<Game> games, List<FoldResult> r, GateResult lgbm, GateResult ridge,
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
        sb.AppendLine($"- Fold seeds: {string.Join(", ", Seeds)} × {Folds} folds = {r.Count} folds");
        sb.AppendLine($"- Suggest model (both gates): **{(selected is null ? "none: no model passed both gates" : selected.ToString())}**");
        if (selected is { } k) sb.AppendLine($"  - Settings: {ModelSettings.Describe(k)}; file SHA-256 `{modelHash}`");
        sb.AppendLine($"- Rank model (ranking gate only): **{(rank is null ? "none: no model passed the ranking gate" : rank.ToString())}**");
        if (rank is { } rk) sb.AppendLine($"  - Settings: {ModelSettings.Describe(rk)}; file SHA-256 `{rankHash}`");
        sb.AppendLine();
        sb.AppendLine("## Results (mean ± sd over folds)");
        sb.AppendLine();
        sb.AppendLine("| Predictor | MAE (lower better) | Spearman (higher better) | 8+ games in top fifth |");
        sb.AppendLine("|---|---|---|---|");
        foreach (var name in new[] { Mean, Bgg, Ridge, Lgbm })
        {
            string sp = name == Mean ? "undefined (constant)" : Fmt(r.Select(f => f.Spearman[name]));
            string tf = name == Mean ? "n/a" : Fmt(r.Select(f => f.TopFifth[name]).Where(v => !double.IsNaN(v)));
            sb.AppendLine($"| {name} | {Fmt(r.Select(f => f.Mae[name]))} | {sp} | {tf} |");
        }
        sb.AppendLine();
        sb.AppendLine("## Gates");
        sb.AppendLine();
        foreach (var g in new[] { lgbm, ridge })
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
