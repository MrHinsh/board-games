using System.Globalization;
using System.Text;

namespace Discovery;

/// <summary>One rated game: BGG details in, Martin's rating out.</summary>
public sealed record Game(
    int BggId,
    string Name,
    double Rating,
    int Year,
    double Weight,
    int MinPlayers,
    int MaxPlayers,
    int PlayTime,
    double BggAverage,
    int NumRatings,
    string[] Designers,
    string[] Publishers,
    string[] Mechanics,
    string[] Categories)
{
    public string[] Artists { get; init; } = [];
    public string[] Families { get; init; } = [];
    public string[] Domains { get; init; } = [];
    public int BestPlayers { get; init; }
    public int RecMinPlayers { get; init; }
    public int RecMaxPlayers { get; init; }
    public string Description { get; init; } = "";
    public int[] FansAlsoLike { get; init; } = [];
    public int NumWeights { get; init; }
    public int NumComments { get; init; }
    public int Expansions { get; init; }

    public Game WithRating(double rating) => this with { Rating = rating };
}

public static class GameCsv
{
    public static List<Game> Load(string path)
    {
        var lines = File.ReadAllLines(path, Encoding.UTF8);
        if (lines.Length == 0) return [];
        var header = ParseLine(lines[0]);
        int Col(string name) => Array.IndexOf(header, name) is var i and >= 0
            ? i : throw new InvalidDataException($"Column '{name}' missing in {path}");
        int Opt(string name) => Array.IndexOf(header, name);

        int pubs = Opt("publishers"), artists = Opt("artists"), families = Opt("families"), domains = Opt("domains"),
            best = Opt("best_players"), recMin = Opt("rec_min_players"), recMax = Opt("rec_max_players"),
            desc = Opt("description"), fal = Opt("fans_also_like"),
            numWeights = Opt("num_weights"), numComments = Opt("num_comments"), expansions = Opt("expansions");

        var games = new List<Game>();
        foreach (var line in lines.Skip(1))
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            var f = ParseLine(line);
            string Get(int i) => i >= 0 && i < f.Length ? f[i] : "";
            var publishers = pubs >= 0 ? Split(Get(pubs)) : Split(f[Col("publisher")]);
            games.Add(new Game(
                int.Parse(f[Col("bgg_id")], CultureInfo.InvariantCulture),
                f[Col("name")],
                D(f[Col("rating")]),
                I(f[Col("year")]),
                D(f[Col("weight")]),
                I(f[Col("min_players")]),
                I(f[Col("max_players")]),
                I(f[Col("play_time")]),
                D(f[Col("bgg_average")]),
                I(f[Col("num_ratings")]),
                Split(f[Col("designers")]),
                publishers,
                Split(f[Col("mechanics")]),
                Split(f[Col("categories")]))
            {
                Artists = Split(Get(artists)),
                Families = Split(Get(families)),
                Domains = Split(Get(domains)),
                BestPlayers = I(Get(best)),
                RecMinPlayers = I(Get(recMin)),
                RecMaxPlayers = I(Get(recMax)),
                Description = Get(desc),
                FansAlsoLike = Split(Get(fal)).Select(I).Where(v => v > 0).ToArray(),
                NumWeights = I(Get(numWeights)),
                NumComments = I(Get(numComments)),
                Expansions = I(Get(expansions)),
            });
        }
        return games;
    }

    static double D(string s) => double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : 0;
    static int I(string s) => int.TryParse(s, NumberStyles.Integer, CultureInfo.InvariantCulture, out var v) ? v : 0;
    static string[] Split(string s) => s.Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    /// <summary>Parses one RFC 4180 line (quoted fields, doubled quotes).</summary>
    internal static string[] ParseLine(string line)
    {
        var fields = new List<string>();
        var sb = new StringBuilder();
        bool quoted = false;
        for (int i = 0; i < line.Length; i++)
        {
            char c = line[i];
            if (quoted)
            {
                if (c == '"' && i + 1 < line.Length && line[i + 1] == '"') { sb.Append('"'); i++; }
                else if (c == '"') quoted = false;
                else sb.Append(c);
            }
            else if (c == '"') quoted = true;
            else if (c == ',') { fields.Add(sb.ToString()); sb.Clear(); }
            else sb.Append(c);
        }
        fields.Add(sb.ToString());
        return [.. fields];
    }
}
