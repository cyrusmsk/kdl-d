// Parse throughput benchmark over the official corpus, mirroring
// KdlSharp.Benchmarks.OfficialBenchmarks scenarios.
// Usage: dotnet run -c Release -p:LangVersion=12 -- <path-to-kdl> [iterations]
using KdlSharp;
using System;
using System.IO;
if (args.Length == 0)
{
    Console.Error.WriteLine("usage: KdlBench <path-to-kdl> [iterations]");
    Environment.Exit(1);
}

var path = args[0];
var iters = args.Length > 1 ? int.Parse(args[1]) : 5;

var src = File.ReadAllText(path);
double bytes = new FileInfo(path).Length;
Console.WriteLine($"KdlSharp benchmark (best of {iters})");

Bench("parse", bytes, iters, () =>
{
    var doc = KdlDocument.Parse(src);
    GC.KeepAlive(doc);
});

static void Bench(string name, double bytes, int iters, Action f)
{
    f(); // warm-up
    double best = double.MaxValue;
    for (int i = 0; i < iters; i++)
    {
        var sw = System.Diagnostics.Stopwatch.StartNew();
        f();
        sw.Stop();
        double ms = sw.Elapsed.TotalMilliseconds;
        if (ms < best) best = ms;
    }
    Console.WriteLine($"{(name + ":").PadRight(36)} {best,10:F1} ms  {bytes / 1e6 / (best / 1000.0),9:F1} MB/s");
}
