namespace Discovery;

public static class Metrics
{
    public static double Mae(IReadOnlyList<double> actual, IReadOnlyList<double> predicted) =>
        actual.Zip(predicted, (a, p) => Math.Abs(a - p)).Average();

    /// <summary>Spearman correlation with average ranks for ties. NaN when either side is constant.</summary>
    public static double Spearman(IReadOnlyList<double> a, IReadOnlyList<double> b)
    {
        var ra = Ranks(a); var rb = Ranks(b);
        return Pearson(ra, rb);
    }

    static double[] Ranks(IReadOnlyList<double> xs)
    {
        var idx = Enumerable.Range(0, xs.Count).OrderBy(i => xs[i]).ToArray();
        var r = new double[xs.Count];
        for (int i = 0; i < idx.Length;)
        {
            int j = i;
            while (j + 1 < idx.Length && xs[idx[j + 1]] == xs[idx[i]]) j++;
            double avg = (i + j) / 2.0 + 1;
            for (int k = i; k <= j; k++) r[idx[k]] = avg;
            i = j + 1;
        }
        return r;
    }

    static double Pearson(double[] x, double[] y)
    {
        double mx = x.Average(), my = y.Average(), sxy = 0, sxx = 0, syy = 0;
        for (int i = 0; i < x.Length; i++)
        {
            sxy += (x[i] - mx) * (y[i] - my);
            sxx += (x[i] - mx) * (x[i] - mx);
            syy += (y[i] - my) * (y[i] - my);
        }
        return sxx == 0 || syy == 0 ? double.NaN : sxy / Math.Sqrt(sxx * syy);
    }

    /// <summary>Share of games actually rated 8+ that land in the top fifth of predictions.</summary>
    public static double TopFifthHit(IReadOnlyList<double> actual, IReadOnlyList<double> predicted)
    {
        var liked = Enumerable.Range(0, actual.Count).Where(i => actual[i] >= 8).ToList();
        if (liked.Count == 0) return double.NaN;
        int top = Math.Max(1, (int)Math.Ceiling(actual.Count * 0.2));
        var topSet = Enumerable.Range(0, predicted.Count).OrderByDescending(i => predicted[i]).Take(top).ToHashSet();
        return liked.Count(topSet.Contains) / (double)liked.Count;
    }

    public static readonly string[] Tiers = ["S", "A", "B", "C", "D", "F"];

    /// <summary>
    /// Tier from a decimal rating, per .agents/context/tier-ranking-formula.md:
    /// S 9.000-9.999, A 8.x, B 7.x, C 6.x, D 5.x, F 1.000-4.999. Index 0 = S ... 5 = F.
    /// </summary>
    public static int TierOf(double rating) => rating >= 9 ? 0 : rating >= 8 ? 1 : rating >= 7 ? 2 : rating >= 6 ? 3 : rating >= 5 ? 4 : 5;

    /// <summary>
    /// Assigns tiers to predictions by order: the highest-scored games get S, and so on, in the
    /// proportions the training games have. The scale of the scores doesn't matter, only the order.
    /// </summary>
    public static int[] TiersByOrder(IReadOnlyList<double> predicted, IReadOnlyList<int> trainTiers)
    {
        var share = Enumerable.Range(0, Tiers.Length).Select(t => trainTiers.Count(x => x == t) / (double)trainTiers.Count).ToArray();
        var order = Enumerable.Range(0, predicted.Count).OrderByDescending(i => predicted[i]).ToArray();
        var result = new int[predicted.Count];
        double cumulative = 0;
        int tier = 0;
        for (int k = 0; k < order.Length; k++)
        {
            double position = (k + 0.5) / order.Length;
            while (tier < Tiers.Length - 1 && position > cumulative + share[tier]) { cumulative += share[tier]; tier++; }
            result[order[k]] = tier;
        }
        return result;
    }

    public static (double Exact, double WithinOne) TierAccuracy(IReadOnlyList<int> actual, IReadOnlyList<int> predicted)
    {
        int n = actual.Count;
        return (Enumerable.Range(0, n).Count(i => actual[i] == predicted[i]) / (double)n,
                Enumerable.Range(0, n).Count(i => Math.Abs(actual[i] - predicted[i]) <= 1) / (double)n);
    }

    /// <summary>Least-squares line rating = a + b * x, fitted on training data.</summary>
    public static (double A, double B) FitLine(IReadOnlyList<double> x, IReadOnlyList<double> y)
    {
        double mx = x.Average(), my = y.Average(), sxy = 0, sxx = 0;
        for (int i = 0; i < x.Count; i++) { sxy += (x[i] - mx) * (y[i] - my); sxx += (x[i] - mx) * (x[i] - mx); }
        double b = sxx == 0 ? 0 : sxy / sxx;
        return (my - b * mx, b);
    }
}
