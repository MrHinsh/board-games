using Discovery;
using Xunit;

namespace Discovery.Tests;

public class FeatureTests
{
    static Game G(int id, double rating, string designer, params string[] mechanics) =>
        new(id, $"Game {id}", rating, 2020, 3.0, 1, 4, 90, 7.5, 1000, [designer], ["Pub"], mechanics, ["Economic"])
        {
            Families = [$"Series: {designer}"], Artists = ["Artist"], Domains = ["strategygames"], BestPlayers = 3,
            // Fans Also Like links across the train/test split, and shared description words,
            // so the leakage tests cover both new feature groups.
            FansAlsoLike = [id % 8 + 1, (id + 2) % 8 + 1],
            Description = $"{designer} builds railway networks {string.Join(' ', mechanics)} trading ships harbour",
        };

    static List<Game> Sample() =>
    [
        G(1, 9, "Wallace", "Network"), G(2, 8, "Wallace", "Network"), G(3, 5, "Lacerda", "Worker Placement"),
        G(4, 6, "Lacerda", "Worker Placement"), G(5, 7, "Rosenberg", "Network"), G(6, 4, "Rosenberg", "Dice"),
        G(7, 10, "Wallace", "Dice"), G(8, 3, "Other", "Dice"),
    ];

    [Fact]
    public void Test_fold_ratings_never_reach_any_feature()
    {
        var games = Sample();
        var train = games.Take(5).ToList();
        var test = games.Skip(5).ToList();

        var f = new Featurizer(train);
        var before = test.Concat(train).Select(f.Transform).ToList();

        // Change every test rating wildly; features built from the training set must not move.
        var changedTest = test.Select(g => g.WithRating(11 - g.Rating)).ToList();
        var f2 = new Featurizer(train);
        var after = changedTest.Concat(train).Select(f2.Transform).ToList();

        for (int i = 0; i < before.Count; i++) Assert.Equal(before[i], after[i]);
    }

    [Fact]
    public void Training_game_features_exclude_its_own_rating()
    {
        var games = Sample();
        var a = new Featurizer(games).Transform(games[0]);
        var changed = games.Select(g => g.BggId == 1 ? g.WithRating(1) : g).ToList();
        var b = new Featurizer(changed).Transform(changed[0]);
        Assert.Equal(a, b);
    }

    [Fact]
    public void Training_game_features_do_change_when_another_game_changes()
    {
        var games = Sample();
        var a = new Featurizer(games).Transform(games[0]);
        var changed = games.Select(g => g.BggId == 2 ? g.WithRating(1) : g).ToList();
        var b = new Featurizer(changed).Transform(changed[0]);
        Assert.NotEqual(a, b);
    }

    [Fact]
    public void Spearman_is_undefined_for_a_constant_predictor()
    {
        Assert.True(double.IsNaN(Metrics.Spearman([1, 2, 3], [5, 5, 5])));
        Assert.Equal(1.0, Metrics.Spearman([1, 2, 3], [10, 20, 30]), 6);
    }

    [Fact]
    public void Ridge_is_repeatable_and_survives_save_and_load()
    {
        var games = Sample();
        var a = TrainedModel.Train(ModelKind.Ridge, games, 1);
        var b = TrainedModel.Train(ModelKind.Ridge, games, 2);
        string path = Path.GetTempFileName();
        a.Save(path);
        var loaded = TrainedModel.Load(path, nameof(ModelKind.Ridge), new Featurizer(games));
        File.Delete(path);
        foreach (var g in games)
        {
            Assert.Equal(a.Predict(g), b.Predict(g), 12);
            Assert.Equal(a.Predict(g), loaded.Predict(g), 12);
        }
    }

    [Fact]
    public void Tiers_follow_the_rating_bands()
    {
        Assert.Equal([0, 1, 2, 3, 4, 5, 5], new[] { 9.999, 8.0, 7.5, 6.0, 5.2, 4.999, 1.0 }.Select(Metrics.TierOf));
    }

    [Fact]
    public void Tiers_by_order_use_training_proportions_and_ignore_scale()
    {
        // Training: half S, half F. Four predictions: top two become S, bottom two F.
        int[] train = [0, 0, 5, 5];
        Assert.Equal([5, 0, 0, 5], Metrics.TiersByOrder([1.0, 50.0, 40.0, 2.0], train));
        Assert.Equal(Metrics.TiersByOrder([1.0, 50.0, 40.0, 2.0], train), Metrics.TiersByOrder([0.1, 5.0, 4.0, 0.2], train));
    }

    [Fact]
    public void Series_share_a_fold_and_linked_editions_collapse()
    {
        var games = new List<Game> { G(1, 9, "A"), G(2, 8, "A") with { Name = "Dune: Imperium" }, G(3, 7, "B") with { Name = "Dune: Uprising" } };
        for (int fold = 0; fold < Check.Folds; fold++)
        {
            var (_, test) = Check.Split(games, 1, fold);
            Assert.Equal(test.Any(g => g.BggId == 2), test.Any(g => g.BggId == 3));
        }
        string path = Path.GetTempFileName();
        File.WriteAllText(path, "[{\"primary_bgg_id\":1,\"linked_bgg_ids\":[2]}]");
        Assert.Equal([1, 3], Check.CollapseEditions(games, path).Select(g => g.BggId));
        File.Delete(path);
    }

    [Fact]
    public void F_tier_is_not_trained_on()
    {
        Assert.True(Check.NotForMe(4.999));
        Assert.False(Check.NotForMe(5.0));
    }

    [Fact]
    public void Csv_parser_handles_quotes_and_commas()
    {
        Assert.Equal(["a", "b,c", "d\"e"], GameCsv.ParseLine("\"a\",\"b,c\",\"d\"\"e\""));
    }
}
