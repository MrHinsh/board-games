using System.Globalization;
using System.Text;
using System.Text.Json;

namespace Discovery;

public sealed record LatestCheck(
    string? SuggestModel, string? SuggestModelHash,
    string? RankModel, string? RankModelHash,
    string RatingsSnapshot, string Report, string CheckedAt);

public static class Rank
{
    /// <summary>
    /// Scores the games in a candidates CSV (games.csv format, rating ignored) with the model the
    /// latest check approved for ranking. Refuses to run without one, or if its file hash differs.
    /// </summary>
    public static int Run(string dataDir, string candidatesPath, string outPath)
    {
        string latestPath = Path.Combine(dataDir, "check", "latest.json");
        if (!File.Exists(latestPath)) { Console.Error.WriteLine("No check has run. Run -Step check first."); return 3; }
        var latest = JsonSerializer.Deserialize<LatestCheck>(File.ReadAllText(latestPath))!;
        if (latest.RankModelHash is null)
        {
            Console.Error.WriteLine($"The latest check ({latest.Report}) approved no model for ranking. Rank refused.");
            return 3;
        }

        string modelPath = Path.Combine(dataDir, "model", latest.RankModelHash + ModelFiles.Extension(latest.RankModel!));
        if (!File.Exists(modelPath) || Check.Sha256(modelPath) != latest.RankModelHash)
        {
            Console.Error.WriteLine("Rank model file is missing or does not match the hash its check report recorded. Rank refused.");
            return 3;
        }
        string snapPath = Path.Combine(dataDir, "snapshots", latest.RatingsSnapshot + ".csv");
        var all = GameCsv.Load(snapPath);
        var rated = Check.TrainingSet(all, dataDir);
        var model = TrainedModel.Load(modelPath, latest.RankModel!, new Featurizer(rated));

        var ratedIds = rated.ToDictionary(g => g.BggId, g => g.Rating);
        // Games already marked F are listed last, flagged, whatever they score.
        var notForMe = all.Where(g => Check.NotForMe(g.Rating)).Select(g => g.BggId).ToHashSet();
        var candidates = GameCsv.Load(candidatesPath)
            // A rated candidate keeps its real rating so leave-one-out applies to it.
            .Select(g => ratedIds.TryGetValue(g.BggId, out var r) ? g.WithRating(r) : g)
            .ToList();

        var rows = candidates
            .Select(g => (g, p: model.Predict(g), e: model.Featurizer.Explain(g)))
            .Select(x => notForMe.Contains(x.g.BggId)
                ? (x.g, x.p, e: (["You rated this F (not for me)", .. x.e.Evidence], x.e.LimitedHistory))
                : x)
            .OrderBy(x => notForMe.Contains(x.g.BggId))
            .ThenByDescending(x => x.p)
            .ToList();

        var sb = new StringBuilder();
        sb.AppendLine("rank,bgg_id,name,experimental_predicted,limited_rating_history,evidence,model,model_hash,ratings_snapshot");
        int i = 0;
        foreach (var (g, p, e) in rows)
        {
            sb.AppendLine(string.Join(",",
                (++i).ToString(CultureInfo.InvariantCulture), g.BggId.ToString(CultureInfo.InvariantCulture), Q(g.Name),
                p.ToString("F2", CultureInfo.InvariantCulture), e.LimitedHistory ? "true" : "false",
                Q(string.Join("; ", e.Evidence)), latest.RankModel, latest.RankModelHash, latest.RatingsSnapshot));
        }
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(outPath))!);
        File.WriteAllText(outPath, sb.ToString(), new UTF8Encoding(false));
        Console.WriteLine($"Ranked {rows.Count} games with {latest.RankModel} ({latest.RankModelHash[..12]}) -> {outPath}");
        return 0;

        static string Q(string s) => "\"" + s.Replace("\"", "\"\"") + "\"";
    }
}
