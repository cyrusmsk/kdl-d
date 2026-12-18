/**
 * KDL parser benchmark harness.
 *
 * Measures parse and print throughput (MB/s) over the official benchmark
 * corpus (`specification/kdl/tests/benchmarks/`), matching the scenarios of
 * KdlSharp's `OfficialBenchmarks`:
 *
 *   - parse html-standard.kdl / html-standard-compact.kdl
 *   - print html-standard.kdl / html-standard-compact.kdl
 *
 * Usage: dub build --config=bench && ./kdl-bench [iterations]
 * (run from the repository root so the corpus paths resolve)
 */
module bench;

import std.stdio;
import std.conv : to;
import std.datetime.stopwatch : StopWatch, AutoStart;
import core.time : Duration, MonoTime;
import std.file : read;
import kdl.types;
import kdl.parser : decodeUtf8Input, parseDocument;
import kdl.printer : kdlToText;

/// Run `fn` `iters` times; returns the fastest wall-clock duration.
Duration bestOf(size_t iters, scope Duration delegate() fn)
{
    fn(); // warm-up
    Duration best = Duration.max;
    foreach (_; 0 .. iters)
    {
        auto start = MonoTime.currTime;
        fn();
        auto d = MonoTime.currTime - start;
        if (d < best)
            best = d;
    }
    return best;
}

void report(string name, size_t iters, double bytes, scope Duration delegate() fn)
{
    import std.format : formattedWrite;

    Duration d = bestOf(iters, fn);
    double ms = d.total!"usecs" / 1000.0;
    double mbs = bytes / 1e6 / (ms / 1000.0);
    writefln("%-36s %10.1f ms  %9.1f MB/s", name ~ ":", ms, mbs);
}

int main(string[] args)
{
    size_t iters = args.length > 1 ? to!size_t(args[1]) : 5;

    string htmlStandard = decodeUtf8Input(cast(ubyte[]) read(
        "specification/kdl/tests/benchmarks/html-standard.kdl"));
    string htmlCompact = decodeUtf8Input(cast(ubyte[]) read(
        "specification/kdl/tests/benchmarks/html-standard-compact.kdl"));

    KdlDocument stdDoc = parseDocument(htmlStandard);
    KdlDocument compactDoc = parseDocument(htmlCompact);
    string stdText = kdlToText(stdDoc);
    string compactText = kdlToText(compactDoc);

    writeln("kdl-d benchmark (best of ", iters, ")");
    writeln("corpus: html-standard ", htmlStandard.length / 1_000_000.0, " MB, ",
        "html-standard-compact ", htmlCompact.length / 1_000_000.0, " MB");

    report("parse html-standard", iters, htmlStandard.length, {
        auto doc = parseDocument(htmlStandard);
        return Duration.zero;
    });
    report("parse html-standard-compact", iters, htmlCompact.length, {
        auto doc = parseDocument(htmlCompact);
        return Duration.zero;
    });
    report("print html-standard", iters, stdText.length, {
        auto text = kdlToText(stdDoc);
        return Duration.zero;
    });
    report("print html-standard-compact", iters, compactText.length, {
        auto text = kdlToText(compactDoc);
        return Duration.zero;
    });
    return 0;
}
