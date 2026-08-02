module kdl.printer;

import std.algorithm : sort;
import std.array : appender, Appender;
import std.conv : to;
import std.format : format;
import std.string : indexOf;
import std.utf : encode;
import kdl.lexer : lex, TokenKind;
import kdl.types : KdlDocument, KdlNode, KdlProperty;
import kdl.value : KdlValue, KdlValueKind, KdlDecimal, KdlFloatSpecial;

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
string kdlToText(in KdlDocument doc)
{
    auto buf = appender!string();
    foreach (n; doc.nodes)
        printNode(buf, n, 0);
    if (!doc.nodes.length)
        buf.put('\n');
    return buf.data;
}

private void printNode(ref Appender!string buf, in KdlNode n, size_t indent)
{
    foreach (i; 0 .. indent)
        buf.put("    ");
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

    if (n.children.length)
    {
        buf.put(" {\n");
        foreach (c; n.children)
            printNode(buf, c, indent + 1);
        foreach (i; 0 .. indent)
            buf.put("    ");
        buf.put("}\n");
    }
    else
    {
        buf.put("\n");
    }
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
