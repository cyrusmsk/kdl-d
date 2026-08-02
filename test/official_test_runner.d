module official_test_runner;

import std.algorithm : filter, sort, map, endsWith;
import std.array : array;
import std.conv : text;
import std.file : dirEntries, SpanMode, read, exists;
import std.path : baseName, buildPath, dirName;
import std.stdio : stderr, stdout, writeln;
import kdl.types : KdlDocument;
import kdl.errors : KdlParseException;
import kdl.parser : parseDocument;
import kdl.printer : kdlToText;

/// Runs the official KDL test corpus (`test/test_cases/`), copied from
/// `specification/kdl/tests/test_cases/`.
///
/// Every input that has a corresponding `expected_kdl/<name>.kdl` must parse
/// successfully and pretty-print byte-identically to that file. Every input
/// without one (the `*_fail.kdl` cases) must be rejected with a parse error.
///
/// Called both from `main` and from a `unittest` block, because LDC's
/// `-unittest` runtime skips `main` when any `unittest` blocks are compiled in.
/// Returns 0 when the whole corpus passes, non-zero otherwise.
int runCorpus()
{
    string corpusDir = dirName(__FILE_FULL_PATH__) ~ "/test_cases";
    string inputDir = buildPath(corpusDir, "input");
    string expectedDir = buildPath(corpusDir, "expected_kdl");

    string[] inputs = dirEntries(inputDir, SpanMode.shallow)
        .filter!(e => e.isFile && e.name.endsWith(".kdl"))
        .map!(e => e.name)
        .array
        .sort
        .release;

    size_t passed, failed;
    string[] failures;

    foreach (input; inputs)
    {
        string expected = buildPath(expectedDir, baseName(input));
        bool mustParse = exists(expected);

        string src = cast(string) read(input);
        KdlParseResult result = tryParse(src);

        if (mustParse)
        {
            if (!result.parsed)
            {
                failed++;
                failures ~= text(input, "\n  expected to parse, got: ", result.error);
                continue;
            }

            string actual = kdlToText(result.doc);
            string want = cast(string) read(expected);

            KdlParseResult again = tryParse(actual);
            if (!again.parsed || kdlToText(again.doc) != actual)
            {
                failed++;
                failures ~= text(input, "\n  round-trip of printed output failed");
                continue;
            }

            if (actual == want)
            {
                passed++;
            }
            else
            {
                failed++;
                failures ~= text(input, "\n  output mismatch\n  expected: ", escape(want),
                    "\n  actual:   ", escape(actual));
            }
        }
        else
        {
            if (!result.parsed)
            {
                passed++;
            }
            else
            {
                failed++;
                failures ~= text(input, "\n  expected a parse error, but parsed successfully");
            }
        }
    }

    foreach (f; failures)
        stderr.writeln(f, "\n");
    writeln(failed ? text("FAILED ", failed, " of ", inputs.length, " test cases")
                   : text("PASSED all ", inputs.length, " test cases"));
    return failed ? 1 : 0;
}

version (unittest)
{
    // The `-unittest` runtime does not call `main`, so run the corpus here too.
    unittest
    {
        assert(runCorpus() == 0);
    }
}

int main()
{
    return runCorpus();
}

private string escape(string s)
{
    import std.array : appender;
    import std.format : format;
    import std.utf : encode;
    auto buf = appender!string();
    foreach (dchar c; s)
    {
        switch (c)
        {
            case '\n':
                buf.put("\\n");
                break;
            case '\r':
                buf.put("\\r");
                break;
            case '\t':
                buf.put("\\t");
                break;
            default:
                if (c < 0x20)
                    buf.put(format("\\x{%x}", c));
                else
                {
                    char[4] tmp;
                    buf.put(tmp[0 .. encode(tmp, c)]);
                }
                break;
        }
    }
    return buf.data;
}

private struct KdlParseResult
{
    KdlDocument doc;
    bool parsed;
    string error;
}

private KdlParseResult tryParse(string src)
{
    KdlParseResult r;
    try
    {
        r.doc = parseDocument(src);
        r.parsed = true;
    }
    catch (KdlParseException e)
        r.error = e.msg;
    return r;
}
