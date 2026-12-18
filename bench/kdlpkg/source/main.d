/**
 * Benchmark harness for the DUB `kdl` package
 * (https://code.dlang.org/packages/kdl, dlang-supplemental/kdl-d).
 *
 * Measures parse and print throughput (MB/s) over the official benchmark
 * corpus (`specification/kdl/tests/benchmarks/`), matching the scenarios of
 * the kdl-d benchmark harness.
 *
 * Usage: kdl-pkg-bench [corpus-dir] [iterations]
 */
module main;

import std.stdio;
import std.conv : to;
import core.time : Duration, MonoTime;
import std.file : readText;
import kdl;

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
    Duration d = bestOf(iters, fn);
    double ms = d.total!"usecs" / 1000.0;
    double mbs = bytes / 1e6 / (ms / 1000.0);
    writefln("%-36s %10.1f ms  %9.1f MB/s", name ~ ":", ms, mbs);
}

int main(string[] args)
{
    string corpusDir = args.length > 1 ? args[1] : "specification/kdl/tests/benchmarks";
    size_t iters = args.length > 2 ? to!size_t(args[2]) : 5;

    string htmlStandard = readText(corpusDir ~ "/html-standard.kdl");
    string htmlCompact = readText(corpusDir ~ "/html-standard-compact.kdl");

    KdlDocument stdDoc = parseKdl(htmlStandard);
    KdlDocument compactDoc = parseKdl(htmlCompact);
    string stdText = writeKdl(stdDoc);
    string compactText = writeKdl(compactDoc);

    writeln("kdl package benchmark (best of ", iters, ")");
    writeln("corpus: html-standard ", htmlStandard.length / 1_000_000.0, " MB, ",
        "html-standard-compact ", htmlCompact.length / 1_000_000.0, " MB");

    report("parse html-standard", iters, htmlStandard.length, {
        auto doc = parseKdl(htmlStandard);
        return Duration.zero;
    });
    report("parse html-standard-compact", iters, htmlCompact.length, {
        auto doc = parseKdl(htmlCompact);
        return Duration.zero;
    });
    report("print html-standard", iters, stdText.length, {
        auto text = writeKdl(stdDoc);
        return Duration.zero;
    });
    report("print html-standard-compact", iters, compactText.length, {
        auto text = writeKdl(compactDoc);
        return Duration.zero;
    });
    return 0;
}
