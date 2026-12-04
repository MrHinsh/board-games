using System.Globalization;
using System.Text;
using System.Text.Json;

namespace Discovery;

/// <summary>
/// The model's view of every rated game, for the BGG private-comment notes and the tier review.
/// Each game's model score comes from a model that never saw that game's rating (out of fold), so
/// "model rank" is an honest second opinion, not an echo of the manual rating. Advisory only: it
/// never changes a rating, rank or tier.
/// </summary>
public static class Notes
{
    public static int Run(string dataDir, string outPath)
    {
        string latestPath = Path.Combine(dataDir, "check", "latest.json");
        if (!File.Exists(latestPath)) { Console.Error.WriteLine("No check has run. Run -Step check first."); return 3; }
        var latest = JsonSerializer.Deserialize<LatestCheck>(File.ReadAllText(latestPath))!;
        if (latest.RankModel is null)
        {
            Console.Error.WriteLine($"The latest check ({latest.Report}) approved no model for ranking. Notes refused.");
            return 3;
        }
        var kind = Enum.Parse<ModelKind>(latest.RankModel);

        var all = GameCsv.Load(Path.Combine(dataDir, "snapshots", latest.RatingsSnapshot + ".csv"));
        var rated = Check.TrainingSet(all, dataDir);
        var oof = Check.OutOfFold(rated, kind);
        var explainer = new Featurizer(rated);

        int n = rated.Count;
        var manualRank = rated.OrderByDescending(g => g.Rating).Select((g, i) => (g.BggId, i + 1)).ToDictionary(x => x.BggId, x => x.Item2);
        var modelRank = oof.OrderByDescending(x => x.Predicted).Select((x, i) => (x.Game.BggId, i + 1)).ToDictionary(x => x.BggId, x => x.Item2);
        var tierSize = rated.GroupBy(g => Metrics.TierOf(g.Rating)).ToDictionary(t => t.Key, t => t.Count());
        var tierPos = rated.GroupBy(g => Metrics.TierOf(g.Rating))
            .SelectMany(t => t.OrderByDescending(g => g.Rating).Select((g, i) => (g.BggId, i + 1)))
            .ToDictionary(x => x.BggId, x => x.Item2);

        var sb = new StringBuilder("bgg_id,name,manual,manual_rank,tier,tier_pos,tier_size,model,model_rank,model_tier,rank_gap,of,evidence,model_kind,ratings_snapshot\n");
        foreach (var (g, p, t) in oof.OrderBy(x => manualRank[x.Game.BggId]))
        {
            int tier = Metrics.TierOf(g.Rating);
            var ev = explainer.Explain(g).Evidence.Take(2);
            sb.AppendLine(string.Join(",",
                g.BggId, Q(g.Name), F(g.Rating, "F3"), manualRank[g.BggId], Metrics.Tiers[tier], tierPos[g.BggId], tierSize[tier],
                F(p, "F1"), modelRank[g.BggId], Metrics.Tiers[t], manualRank[g.BggId] - modelRank[g.BggId], n,
                Q(string.Join(" · ", ev)), kind, latest.RatingsSnapshot));
        }
        // F games: the model does not rate them; they get a manual line only.
        foreach (var g in all.Where(g => Check.NotForMe(g.Rating) && g.Rating > 0).OrderByDescending(g => g.Rating))
            sb.AppendLine(string.Join(",", g.BggId, Q(g.Name), F(g.Rating, "F3"), "", "F", "", "", "", "", "", "", n, "", kind, latest.RatingsSnapshot));

        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(outPath))!);
        File.WriteAllText(outPath, sb.ToString(), new UTF8Encoding(false));
        Console.WriteLine($"Model view of {n} rated games ({kind}, out of fold) -> {outPath}");
        return 0;

        static string Q(string s) => "\"" + s.Replace("\"", "\"\"") + "\"";
        static string F(double v, string f) => v.ToString(f, CultureInfo.InvariantCulture);
    }
}
