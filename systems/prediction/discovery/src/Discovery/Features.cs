namespace Discovery;

/// <summary>
/// Turns games into feature vectors. Everything derived from ratings (the mean and every affinity
/// table) is built only from the training games passed to the constructor. Training games get
/// leave-one-out features (their own rating removed); other games use the tables as they are.
/// </summary>
public sealed class Featurizer
{
    public const double Shrink = 3.0;

    public static readonly string[] Names =
    [
        "designerAffinityAvg", "designerAffinityMax", "designerEvidence",
        "publisherAffinityAvg", "publisherAffinityMax",
        "artistAffinityAvg", "artistAffinityMax",
        "familyAffinityAvg", "familyAffinityMax",
        "domainAffinityAvg",
        "mechanicAffinityAvg", "mechanicAffinityMax",
        "categoryAffinityAvg", "categoryAffinityMax",
        "weight", "minPlayers", "maxPlayers", "bestPlayers", "recMinPlayers", "recMaxPlayers",
        "logPlayTime", "year", "bggAverage", "logNumRatings",
        "weightVotesPerRater", "commentsPerRater", "logExpansions",
    ];

    // Fans Also Like and description similarity were tried (2026-11-30) and dropped: no gain.
    public const int Count = 27;

    readonly double _sum;
    readonly int _n;
    readonly HashSet<int> _trainIds;
    readonly Dictionary<string, (double Sum, int N)> _designer, _publisher, _artist, _family, _domain, _mechanic, _category;
    readonly double _medWeight, _medTime, _medYear, _medBest;

    public Featurizer(IReadOnlyList<Game> training)
    {
        if (training.Count < 2) throw new ArgumentException("Need at least 2 training games.");
        _trainIds = training.Select(g => g.BggId).ToHashSet();
        _sum = training.Sum(g => g.Rating);
        _n = training.Count;
        _designer = Table(training, g => g.Designers);
        _publisher = Table(training, g => g.Publishers);
        _artist = Table(training, g => g.Artists);
        _family = Table(training, g => g.Families);
        _domain = Table(training, g => g.Domains);
        _mechanic = Table(training, g => g.Mechanics);
        _category = Table(training, g => g.Categories);
        _medWeight = Median(training.Select(g => g.Weight).Where(v => v > 0));
        _medTime = Median(training.Select(g => (double)g.PlayTime).Where(v => v > 0));
        _medYear = Median(training.Select(g => (double)g.Year).Where(v => v > 0));
        _medBest = Median(training.Select(g => (double)g.BestPlayers).Where(v => v > 0));
    }

    public double Mean => _sum / _n;

    static Dictionary<string, (double, int)> Table(IEnumerable<Game> games, Func<Game, string[]> values)
    {
        var t = new Dictionary<string, (double Sum, int N)>(StringComparer.OrdinalIgnoreCase);
        foreach (var g in games)
            foreach (var v in values(g).Distinct(StringComparer.OrdinalIgnoreCase))
            {
                t.TryGetValue(v, out var s);
                t[v] = (s.Sum + g.Rating, s.N + 1);
            }
        return t;
    }

    static double Median(IEnumerable<double> xs)
    {
        var a = xs.OrderBy(x => x).ToArray();
        if (a.Length == 0) return 0;
        return a.Length % 2 == 1 ? a[a.Length / 2] : (a[a.Length / 2 - 1] + a[a.Length / 2]) / 2;
    }

    /// <summary>Affinity summary for one game's values: avg, max and the largest evidence count.</summary>
    static (double Avg, double Max, int Evidence) Affinity(
        Dictionary<string, (double Sum, int N)> table, IEnumerable<string> values, Game g, bool leaveOut, double mean)
    {
        var scores = new List<double>();
        int evidence = 0;
        foreach (var v in values.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            if (!table.TryGetValue(v, out var s)) continue;
            if (leaveOut) s = (s.Sum - g.Rating, s.N - 1);
            if (s.N <= 0) continue;
            scores.Add((s.Sum - s.N * mean) / (s.N + Shrink));
            evidence = Math.Max(evidence, s.N);
        }
        return scores.Count == 0 ? (0, 0, 0) : (scores.Average(), scores.Max(), evidence);
    }

    /// <summary>
    /// Plain evidence lines quoted from Martin's ratings (never model contributions), and whether
    /// the prediction rests on limited rating history: fewer than 3 of the 6 named groups have a
    /// value backed by at least 2 rated games.
    /// </summary>
    public (List<string> Evidence, bool LimitedHistory) Explain(Game g)
    {
        bool leaveOut = _trainIds.Contains(g.BggId);
        double mean = leaveOut ? (_sum - g.Rating) / (_n - 1) : _sum / _n;
        var lines = new List<string>();
        int backed = 0;
        foreach (var (label, table, values) in new (string, Dictionary<string, (double Sum, int N)>, string[])[]
        {
            ("designer", _designer, g.Designers), ("family", _family, g.Families), ("publisher", _publisher, g.Publishers),
            ("artist", _artist, g.Artists), ("mechanic", _mechanic, g.Mechanics), ("category", _category, g.Categories),
        })
        {
            var best = values.Distinct(StringComparer.OrdinalIgnoreCase)
                .Select(v => table.TryGetValue(v, out var s) ? (v, s: leaveOut ? (Sum: s.Sum - g.Rating, N: s.N - 1) : s) : (v, s: (Sum: 0.0, N: 0)))
                .Where(x => x.s.N >= 2)
                .OrderByDescending(x => Math.Abs(x.s.Sum / x.s.N - mean) * x.s.N)
                .FirstOrDefault();
            if (best.v is null) continue;
            backed++;
            if (label is "designer" or "family" or "mechanic")
                lines.Add($"{best.s.N} rated games with {label} {best.v}, averaging {best.s.Sum / best.s.N:F1} (your average {mean:F1})");
        }
        return (lines, backed < 3);
    }

    public float[] Transform(Game g)
    {
        bool leaveOut = _trainIds.Contains(g.BggId);
        double mean = leaveOut ? (_sum - g.Rating) / (_n - 1) : _sum / _n;

        var d = Affinity(_designer, g.Designers, g, leaveOut, mean);
        var p = Affinity(_publisher, g.Publishers, g, leaveOut, mean);
        var a = Affinity(_artist, g.Artists, g, leaveOut, mean);
        var f = Affinity(_family, g.Families, g, leaveOut, mean);
        var dom = Affinity(_domain, g.Domains, g, leaveOut, mean);
        var m = Affinity(_mechanic, g.Mechanics, g, leaveOut, mean);
        var c = Affinity(_category, g.Categories, g, leaveOut, mean);

        double weight = g.Weight > 0 ? g.Weight : _medWeight;
        double time = g.PlayTime > 0 ? g.PlayTime : _medTime;
        double year = g.Year > 0 ? g.Year : _medYear;
        double best = g.BestPlayers > 0 ? g.BestPlayers : _medBest;
        double recMin = g.RecMinPlayers > 0 ? g.RecMinPlayers : g.MinPlayers;
        double recMax = g.RecMaxPlayers > 0 ? g.RecMaxPlayers : g.MaxPlayers;

        // Crowd engagement: how many raters also voted on weight or commented, and expansion count.
        double raters = Math.Max(1, g.NumRatings);

        return
        [
            (float)d.Avg, (float)d.Max, d.Evidence,
            (float)p.Avg, (float)p.Max,
            (float)a.Avg, (float)a.Max,
            (float)f.Avg, (float)f.Max,
            (float)dom.Avg,
            (float)m.Avg, (float)m.Max,
            (float)c.Avg, (float)c.Max,
            (float)weight, g.MinPlayers, g.MaxPlayers, (float)best, (float)recMin, (float)recMax,
            (float)Math.Log(1 + time), (float)year, (float)g.BggAverage, (float)Math.Log(1 + g.NumRatings),
            (float)(g.NumWeights / raters), (float)(g.NumComments / raters), (float)Math.Log(1 + g.Expansions),
        ];
    }
}
