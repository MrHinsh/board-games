using Discovery;

string step = args.Length > 0 ? args[0] : "";
string? Arg(string name) => args.SkipWhile(a => a != name).Skip(1).FirstOrDefault();
string dataDir = Arg("--data") ?? "data/working/discovery";

switch (step)
{
    case "check":
        return Check.Run(dataDir);
    case "rank":
        var candidates = Arg("--candidates");
        var output = Arg("--out");
        if (candidates is null || output is null) break;
        return Rank.Run(dataDir, candidates, output);
    case "notes":
        var notesOut = Arg("--out");
        if (notesOut is null) break;
        return Notes.Run(dataDir, notesOut);
}

Console.Error.WriteLine("Usage: Discovery check [--data <dir>]");
Console.Error.WriteLine("       Discovery rank --candidates <games-format csv> --out <csv> [--data <dir>]");
Console.Error.WriteLine("       Discovery notes --out <csv> [--data <dir>]");
Console.Error.WriteLine("Suggest comes after a model passes both gates.");
return 2;
