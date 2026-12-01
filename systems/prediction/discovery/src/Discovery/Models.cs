using System.Globalization;
using System.Text.Json;
using Microsoft.ML;
using Microsoft.ML.Data;
using Microsoft.ML.Trainers.LightGbm;

namespace Discovery;

public sealed class Row
{
    [VectorType(Featurizer.Count)] public float[] Features { get; set; } = [];
    public float Label { get; set; }
}

sealed class Prediction
{
    public float Score { get; set; }
}

public enum ModelKind { Ridge, LightGbm, Pairwise }

public static class ModelSettings
{
    public const double RidgeLambda = 100.0;
    public const int LgbmLeaves = 8;
    public const int LgbmMinLeaf = 15;
    public const double LgbmLearningRate = 0.05;
    public const int LgbmIterations = 150;

    public const double PairLambda = 10.0;

    public static string Describe(ModelKind k) => k switch
    {
        ModelKind.Pairwise => $"Pairwise ranking, exact least squares on every ordered pair of training games (standardised features, lambda={PairLambda} per game), score calibrated to the rating scale",
        ModelKind.Ridge => $"Ridge regression, exact solve (standardised features, lambda={RidgeLambda})",
        _ => $"LightGBM regression via ML.NET (leaves={LgbmLeaves}, minLeaf={LgbmMinLeaf}, lr={LgbmLearningRate}, iterations={LgbmIterations}, 1 thread)",
    };
}

/// <summary>A trained model plus the featurizer built from its training games.</summary>
public abstract class TrainedModel
{
    public Featurizer Featurizer { get; }
    protected TrainedModel(Featurizer f) => Featurizer = f;

    protected abstract double Raw(float[] x);
    public abstract void Save(string path);

    public double Predict(Game g) => Math.Clamp(Raw(Featurizer.Transform(g)), 1, 10);

    public static TrainedModel Train(ModelKind kind, IReadOnlyList<Game> training, int seed)
    {
        var f = new Featurizer(training);
        var x = training.Select(f.Transform).ToList();
        var y = training.Select(g => g.Rating).ToList();
        return kind switch
        {
            ModelKind.Ridge => RidgeModel.Fit(f, x, y),
            ModelKind.Pairwise => RidgeModel.FitPairwise(f, x, y),
            _ => LgbmModel.Fit(f, x, y, seed),
        };
    }

    /// <summary>Loads a saved model. Ridge and pairwise files are .json, LightGBM files are ML.NET .zip.</summary>
    public static TrainedModel Load(string path, string kind, Featurizer f) =>
        kind == nameof(ModelKind.LightGbm) ? LgbmModel.Load(path, f) : RidgeModel.Load(path, f);
}

/// <summary>Exact ridge regression: standardise, then solve (X'X + λI) w = X'(y - ȳ).</summary>
public sealed class RidgeModel : TrainedModel
{
    public sealed record State(double Intercept, double[] Means, double[] Scales, double[] Weights);
    readonly State _s;
    RidgeModel(Featurizer f, State s) : base(f) => _s = s;

    public static RidgeModel Fit(Featurizer f, List<float[]> x, List<double> y)
    {
        int n = x.Count, p = Featurizer.Count;
        var means = new double[p]; var scales = new double[p];
        for (int j = 0; j < p; j++)
        {
            means[j] = x.Average(r => r[j]);
            double sd = Math.Sqrt(x.Average(r => (r[j] - means[j]) * (r[j] - means[j])));
            scales[j] = sd > 1e-12 ? sd : 1;
        }
        double yMean = y.Average();
        var a = new double[p, p]; var b = new double[p];
        for (int i = 0; i < n; i++)
        {
            var z = new double[p];
            for (int j = 0; j < p; j++) z[j] = (x[i][j] - means[j]) / scales[j];
            for (int j = 0; j < p; j++)
            {
                b[j] += z[j] * (y[i] - yMean);
                for (int k = 0; k < p; k++) a[j, k] += z[j] * z[k];
            }
        }
        for (int j = 0; j < p; j++) a[j, j] += ModelSettings.RidgeLambda;
        return new RidgeModel(f, new State(yMean, means, scales, Solve(a, b)));
    }

    /// <summary>
    /// Learns from order only: for every pair where game i is rated above game j, fit w·(zi − zj) ≈ 1
    /// (exact least squares, ridge penalty). The score is then mapped onto the rating scale with a
    /// straight line fitted on the training games, so the saved form is a linear model like ridge.
    /// </summary>
    public static RidgeModel FitPairwise(Featurizer f, List<float[]> x, List<double> y)
    {
        int n = x.Count, p = Featurizer.Count;
        var means = new double[p]; var scales = new double[p];
        for (int j = 0; j < p; j++)
        {
            means[j] = x.Average(r => r[j]);
            double sd = Math.Sqrt(x.Average(r => (r[j] - means[j]) * (r[j] - means[j])));
            scales[j] = sd > 1e-12 ? sd : 1;
        }
        var z = x.Select(r => Enumerable.Range(0, p).Select(j => (r[j] - means[j]) / scales[j]).ToArray()).ToList();
        var a = new double[p, p]; var b = new double[p]; var d = new double[p];
        long pairs = 0;
        for (int i = 0; i < n; i++)
            for (int k = 0; k < n; k++)
            {
                if (y[i] <= y[k]) continue;
                pairs++;
                for (int j = 0; j < p; j++) d[j] = z[i][j] - z[k][j];
                for (int j = 0; j < p; j++)
                {
                    b[j] += d[j];
                    for (int c = 0; c < p; c++) a[j, c] += d[j] * d[c];
                }
            }
        double penalty = ModelSettings.PairLambda * pairs / Math.Max(1, n);
        for (int j = 0; j < p; j++) a[j, j] += penalty;
        var w = Solve(a, b);

        var score = z.Select(v => v.Zip(w, (q, r) => q * r).Sum()).ToList();
        var line = Metrics.FitLine(score, y);
        return new RidgeModel(f, new State(line.A, means, scales, w.Select(v => v * line.B).ToArray()));
    }

    static double[] Solve(double[,] a, double[] b)
    {
        int n = b.Length;
        var m = (double[,])a.Clone(); var v = (double[])b.Clone();
        for (int c = 0; c < n; c++)
        {
            int piv = c;
            for (int r = c + 1; r < n; r++) if (Math.Abs(m[r, c]) > Math.Abs(m[piv, c])) piv = r;
            if (piv != c)
            {
                for (int k = 0; k < n; k++) (m[c, k], m[piv, k]) = (m[piv, k], m[c, k]);
                (v[c], v[piv]) = (v[piv], v[c]);
            }
            for (int r = c + 1; r < n; r++)
            {
                double factor = m[r, c] / m[c, c];
                for (int k = c; k < n; k++) m[r, k] -= factor * m[c, k];
                v[r] -= factor * v[c];
            }
        }
        var w = new double[n];
        for (int r = n - 1; r >= 0; r--)
        {
            double s = v[r];
            for (int k = r + 1; k < n; k++) s -= m[r, k] * w[k];
            w[r] = s / m[r, r];
        }
        return w;
    }

    protected override double Raw(float[] x)
    {
        double s = _s.Intercept;
        for (int j = 0; j < _s.Weights.Length; j++) s += _s.Weights[j] * (x[j] - _s.Means[j]) / _s.Scales[j];
        return s;
    }

    public override void Save(string path) =>
        File.WriteAllText(path, JsonSerializer.Serialize(_s, new JsonSerializerOptions { WriteIndented = true }));

    public static RidgeModel Load(string path, Featurizer f) =>
        new(f, JsonSerializer.Deserialize<State>(File.ReadAllText(path))!);
}

public sealed class LgbmModel : TrainedModel
{
    readonly MLContext _ml;
    readonly ITransformer _t;
    readonly DataViewSchema _schema;
    readonly PredictionEngine<Row, Prediction> _engine;

    LgbmModel(Featurizer f, MLContext ml, ITransformer t, DataViewSchema schema) : base(f)
    {
        _ml = ml; _t = t; _schema = schema;
        _engine = ml.Model.CreatePredictionEngine<Row, Prediction>(t);
    }

    public static LgbmModel Fit(Featurizer f, List<float[]> x, List<double> y, int seed)
    {
        var ml = new MLContext(seed);
        var data = ml.Data.LoadFromEnumerable(x.Zip(y, (r, l) => new Row { Features = r, Label = (float)l }));
        var trainer = ml.Regression.Trainers.LightGbm(new LightGbmRegressionTrainer.Options
        {
            LabelColumnName = "Label",
            FeatureColumnName = "Features",
            NumberOfLeaves = ModelSettings.LgbmLeaves,
            MinimumExampleCountPerLeaf = ModelSettings.LgbmMinLeaf,
            LearningRate = ModelSettings.LgbmLearningRate,
            NumberOfIterations = ModelSettings.LgbmIterations,
            Seed = seed,
            NumberOfThreads = 1,
        });
        return new LgbmModel(f, ml, trainer.Fit(data), data.Schema);
    }

    public static LgbmModel Load(string path, Featurizer f)
    {
        var ml = new MLContext(1);
        var t = ml.Model.Load(path, out var schema);
        return new LgbmModel(f, ml, t, schema);
    }

    protected override double Raw(float[] x) => _engine.Predict(new Row { Features = x }).Score;

    public override void Save(string path) => _ml.Model.Save(_t, _schema, path);
}

static class ModelFiles
{
    public static string Extension(ModelKind k) => k == ModelKind.LightGbm ? ".zip" : ".json";
    public static string Extension(string k) => k == nameof(ModelKind.LightGbm) ? ".zip" : ".json";
    public static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
}
