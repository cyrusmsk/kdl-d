module kdl.printer;

import std.algorithm : sort;
import std.array : appender, Appender;
import std.conv : to;
import std.format : format;
import std.string : indexOf;
import std.utf : encode;
import kdl.lexer : lex, TokenKind;
import kdl.types : KdlDocument, KdlNode, KdlProperty, KdlVersion;
import kdl.value : KdlValue, KdlValueKind, KdlDecimal, KdlFloatSpecial;

/**
 * Options that control how a `KdlDocument` is rendered to text.
 *
 * The defaults reproduce the canonical form of the official test corpus
 * byte-for-byte: comments removed, nodes separated by single newlines,
 * 4-space indents, arguments in declaration order, properties deduplicated
 * (rightmost wins) and sorted by key, empty children blocks omitted, and no
 * version marker.
 */
struct KdlPrinterSettings
{
    /// Indentation unit per nesting level.
    string indent = "    ";
    /// Line terminator.
    string newline = "\n";
    /// Terminate each node with `;` instead of a bare line break.
    bool useSemicolons = false;
    /// Emit a `/- kdl-version N` marker line before the first node.
    bool printVersionMarker = false;
    /// Omit children blocks that have no nodes.
    bool omitEmptyChildren = true;
    /// Deduplicate properties (rightmost wins) and sort them by key.
    bool sortProperties = true;
}

/**
 * Renders a parsed `KdlDocument` back to canonical KDL text, following the
 * translation rules of the official test corpus:
 *
 *   - comments removed, nodes separated by single newlines, 4-space indents
 *   - arguments kept in declaration order, then properties sorted by key with
 *     duplicate keys collapsed (rightmost value wins)
 *   - empty children blocks omitted
 *   - strings re-emitted bare when they are valid identifiers, otherwise as
 *     single-line quoted strings with escapes
 *   - integers in decimal, floats normalized via `BigDecimal`-style `E`
 *     notation
 *
 * The empty document renders as a single newline.
 */
string kdlToText(in KdlDocument doc, in KdlPrinterSettings settings = KdlPrinterSettings.init)
{
    auto buf = appender!string();
    if (settings.printVersionMarker)
    {
        buf.put("/- kdl-version ");
        buf.put(doc.kdlVersion == KdlVersion.v1 ? "1" : "2");
        buf.put(settings.newline);
    }
    foreach (n; doc.nodes)
        printNode(buf, n, 0, settings);
    if (!doc.nodes.length && !settings.printVersionMarker)
        buf.put(settings.newline);
    return buf.data;
}

/**
 * Renders a single node on one line, for embedding inside other text.
 *
 * Arguments and properties keep their declaration order (no dedupe/sort);
 * children render inline as `{ ... }`. The result has no leading or trailing
 * whitespace.
 */
string kdlToInlineText(in KdlNode node)
{
    auto buf = appender!string();
    printNodeInline(buf, node);
    return buf.data;
}

private void printNodeInline(ref Appender!string buf, in KdlNode n)
{
    if (n.typeAnnotation !is null)
    {
        buf.put("(");
        printBareOrQuoted(buf, n.typeAnnotation);
        buf.put(")");
    }
    printBareOrQuoted(buf, n.name);

    foreach (v; n.arguments)
    {
        buf.put(" ");
        printValue(buf, v);
    }
    foreach (p; n.properties)
    {
        buf.put(" ");
        printBareOrQuoted(buf, p.key);
        buf.put("=");
        printValue(buf, p.value);
    }
    foreach (c; n.children)
    {
        buf.put(" { ");
        printNodeInline(buf, c);
        buf.put(" }");
    }
}

private void printNode(ref Appender!string buf, in KdlNode n, size_t indent,
    in KdlPrinterSettings settings)
{
    foreach (i; 0 .. indent)
        buf.put(settings.indent);
    if (n.typeAnnotation !is null)
    {
        buf.put("(");
        printBareOrQuoted(buf, n.typeAnnotation);
        buf.put(")");
    }
    printBareOrQuoted(buf, n.name);

    foreach (v; n.arguments)
    {
        buf.put(" ");
        printValue(buf, v);
    }

    if (settings.sortProperties)
    {
        KdlProperty[] props;
        bool[string] seen;
        foreach_reverse (i; 0 .. n.properties.length)
        {
            string key = n.properties[i].key;
            if (key !in seen)
            {
                props ~= n.properties[i];
                seen[key] = true;
            }
        }
        props.sort!((a, b) => a.key < b.key);
        foreach (p; props)
        {
            buf.put(" ");
            printBareOrQuoted(buf, p.key);
            buf.put("=");
            printValue(buf, p.value);
        }
    }
    else
    {
        foreach (p; n.properties)
        {
            buf.put(" ");
            printBareOrQuoted(buf, p.key);
            buf.put("=");
            printValue(buf, p.value);
        }
    }

    if (n.children.length || !settings.omitEmptyChildren)
    {
        buf.put(" {");
        if (n.children.length)
        {
            buf.put(settings.newline);
            foreach (c; n.children)
                printNode(buf, c, indent + 1, settings);
            foreach (i; 0 .. indent)
                buf.put(settings.indent);
        }
        buf.put("}");
    }

    if (settings.useSemicolons)
        buf.put(";");
    buf.put(settings.newline);
}

private void printValue(ref Appender!string buf, in KdlValue v)
{
    if (v.typeAnnotation !is null)
    {
        buf.put("(");
        printBareOrQuoted(buf, v.typeAnnotation);
        buf.put(")");
    }
    final switch (v.kind)
    {
        case KdlValueKind.null_:
            buf.put("#null");
            break;
        case KdlValueKind.boolean:
            buf.put(v.boolValue ? "#true" : "#false");
            break;
        case KdlValueKind.integer:
            buf.put(to!string(v.intValue));
            break;
        case KdlValueKind.floating:
            buf.put(formatFloat(v.floatValue));
            break;
        case KdlValueKind.string:
            printBareOrQuoted(buf, v.stringValue);
            break;
    }
}

/// Format a float the way `java.math.BigDecimal#toString()` does: plain decimal
/// for ordinary magnitudes, `E` notation (with an explicit sign) when the
/// adjusted exponent is buf of range. Special values map to `#inf`, `#-inf`
/// and `#nan`.
private string formatFloat(in KdlDecimal d)
{
    if (d.special != KdlFloatSpecial.none)
    {
        switch (d.special)
        {
            case KdlFloatSpecial.positiveInfinity:
                return "#inf";
            case KdlFloatSpecial.negativeInfinity:
                return "#-inf";
            case KdlFloatSpecial.nan:
                return "#nan";
            default:
                assert(0);
        }
    }

    ptrdiff_t dot = d.mantissa.indexOf('.');
    string intPart = dot < 0 ? d.mantissa : d.mantissa[0 .. dot];
    string fracPart = dot < 0 ? "" : d.mantissa[dot + 1 .. $];
    string digits = intPart ~ fracPart;
    while (digits.length > 1 && digits[0] == '0')
        digits = digits[1 .. $];

    long s = cast(long) fracPart.length;
    if (d.hasExponent)
        s -= to!long(d.exponent);
    long n = cast(long) digits.length;
    long adjusted = n - s - 1;

    string body;
    if (s == 0)
        body = digits;
    else if ((s > 0 && adjusted < -6) || (s < 0 && adjusted >= 7))
        body = scientific(digits, adjusted);
    else
        body = plain(digits, s);

    return d.negative ? "-" ~ body : body;
}

private string scientific(string digits, long adjusted)
{
    string mantissa = digits.length == 1 ? digits : digits[0 .. 1] ~ "." ~ digits[1 .. $];
    string exponent = adjusted >= 0 ? "+" ~ to!string(adjusted) : to!string(adjusted);
    return mantissa ~ "E" ~ exponent;
}

private string plain(string digits, long s)
{
    if (s < 0)
        return digits ~ zeros(-s);
    long n = cast(long) digits.length;
    long point = n - s;
    if (point <= 0)
        return "0." ~ zeros(-point) ~ digits;
    return digits[0 .. point] ~ "." ~ digits[point .. $];
}

private string zeros(long count)
{
    Appender!string buf;
    foreach (i; 0 .. count)
        buf.put('0');
    return buf.data;
}

/// A string is written bare iff it lexes back as a single identifier token
/// (so keywords, numbers and anything ambiguous are re-quoted).
private bool isBareIdentifier(string s)
{
    if (s.length == 0)
        return false;
    try
    {
        auto tokens = lex(s);
        return tokens.length == 2
            && tokens[0].kind == TokenKind.identifier
            && tokens[0].text == s
            && tokens[1].kind == TokenKind.eof;
    }
    catch (Exception)
    {
        return false;
    }
}

private void printBareOrQuoted(ref Appender!string buf, string s)
{
    if (isBareIdentifier(s))
    {
        buf.put(s);
        return;
    }
    buf.put('"');
    foreach (dchar c; s)
    {
        switch (c)
        {
            case '\\':
                buf.put("\\\\");
                break;
            case '"':
                buf.put("\\\"");
                break;
            case '\n':
                buf.put("\\n");
                break;
            case '\r':
                buf.put("\\r");
                break;
            case '\t':
                buf.put("\\t");
                break;
            case '\b':
                buf.put("\\b");
                break;
            case '\f':
                buf.put("\\f");
                break;
            default:
                if (needsUnicodeEscape(c))
                    buf.put(format("\\u{%x}", c));
                else
                {
                    char[4] tmp;
                    buf.put(tmp[0 .. encode(tmp, c)]);
                }
                break;
        }
    }
    buf.put('"');
}

/// True for code points that may not appear literally in KDL source (control
/// characters, newlines other than \n and \r, unicode bidi marks, FEFF, ...)
/// and therefore must be written as `\u{...}` escapes.
private bool needsUnicodeEscape(dchar c)
{
    return (c >= 0x00 && c <= 0x08)
        || c == 0x0B
        || (c >= 0x0E && c <= 0x1F)
        || c == 0x7F
        || c == 0x85
        || (c >= 0x200E && c <= 0x200F)
        || (c >= 0x2028 && c <= 0x2029)
        || (c >= 0x202A && c <= 0x202E)
        || (c >= 0x2066 && c <= 0x2069)
        || c == 0xFEFF
        || (c >= 0xD800 && c <= 0xDFFF);
}

version (unittest)
{
    unittest
    {
        auto doc = KdlDocument.parseString("node 1 { child }");
        assert(kdlToText(doc) == "node 1 {\n    child\n}\n");
    }

    unittest
    {
        // Default settings reproduce the canonical corpus form.
        auto doc = KdlDocument.parseString("node x=2 b=1");
        assert(kdlToText(doc) == "node b=1 x=2\n");
        assert(kdlToText(doc, KdlPrinterSettings.init) == "node b=1 x=2\n");
    }

    unittest
    {
        auto doc = KdlDocument.parseString("n x=2 b=1");
        assert(kdlToText(doc, KdlPrinterSettings(useSemicolons: true)) == "n b=1 x=2;\n");
    }

    unittest
    {
        auto doc = KdlDocument.parseString("/- kdl-version 1\nnode");
        assert(doc.kdlVersion == KdlVersion.v1);
        assert(kdlToText(doc, KdlPrinterSettings(printVersionMarker: true))
            == "/- kdl-version 1\nnode\n");
    }

    unittest
    {
        auto doc = KdlDocument.parseString("node {}");
        assert(kdlToText(doc) == "node\n");
        assert(kdlToText(doc, KdlPrinterSettings(omitEmptyChildren: false)) == "node {}\n");
    }

    unittest
    {
        auto doc = KdlDocument.parseString("node 1 p=2 { child 3 }");
        assert(kdlToInlineText(doc.nodes[0]) == "node 1 p=2 { child 3 }");
    }
}
