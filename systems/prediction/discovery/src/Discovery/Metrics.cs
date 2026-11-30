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

    /// <summary>Least-squares line rating = a + b * x, fitted on training data.</summary>
    public static (double A, double B) FitLine(IReadOnlyList<double> x, IReadOnlyList<double> y)
    {
        double mx = x.Average(), my = y.Average(), sxy = 0, sxx = 0;
        for (int i = 0; i < x.Count; i++) { sxy += (x[i] - mx) * (y[i] - my); sxx += (x[i] - mx) * (x[i] - mx); }
        double b = sxx == 0 ? 0 : sxy / sxx;
        return (my - b * mx, b);
    }
}
