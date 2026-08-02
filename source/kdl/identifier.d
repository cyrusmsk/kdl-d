module kdl.identifier;

import std.utf : decode;

/**
 * True if `c` is a KDL newline character. The sequence `\r\n` is handled by
 * the lexer as a single newline, not here.
 */
bool isNewlineChar(dchar c)
{
    switch (c)
    {
        case '\r': case '\n':
        case 0x85: case 0x0B: case 0x0C: case 0x2028: case 0x2029:
            return true;
        default:
            return false;
    }
}

/**
 * True if `c` is a KDL whitespace character (non-newline). Matches the
 * `unicode-space` set from the specification.
 */
bool isWhitespaceChar(dchar c)
{
    switch (c)
    {
        case 0x09: case 0x20: case 0xA0: case 0x1680:
        case 0x2000: case 0x2001: case 0x2002: case 0x2003: case 0x2004:
        case 0x2005: case 0x2006: case 0x2007: case 0x2008: case 0x2009:
        case 0x200A: case 0x202F: case 0x205F: case 0x3000:
            return true;
        default:
            return false;
    }
}

/**
 * True if `c` may appear anywhere inside an identifier string (i.e. it is not
 * excluded by `non-identifier-characters`).
 */
bool isIdentifierChar(dchar c)
{
    if (c < 0x20 || c == 0x7F)
        return false;
    switch (c)
    {
        case '\\': case '/': case '(': case ')': case '{': case '}':
        case '[': case ']': case '"': case '#': case ';': case '=':
            return false;
        default:
            break;
    }
    if (isWhitespaceChar(c) || isNewlineChar(c))
        return false;
    // Disallowed literal code points: surrogates and bidi controls.
    if (c >= 0xD800 && c <= 0xDFFF)
        return false;
    if (c >= 0x200E && c <= 0x200F || c >= 0x202A && c <= 0x202E
        || c >= 0x2066 && c <= 0x2069)
        return false;
    if (c == 0xFEFF)
        return false;
    return true;
}

bool isDigit(dchar c)
{
    return c >= '0' && c <= '9';
}

/**
 * True if `s` is a valid bare identifier in KDL v2. This rejects the reserved
 * keyword identifiers (`true`, `false`, `null`, `inf`, `-inf`, `nan`) and the
 * "looks like a number" patterns.
 */
bool isValidBareIdentifier(string s)
{
    if (s.length == 0)
        return false;
    switch (s)
    {
        case "true": case "false": case "null":
        case "inf": case "-inf": case "nan":
            return false;
        default:
            break;
    }

    size_t i = 0;
    dchar c = decode(s, i);

    if (c == '+' || c == '-')
    {
        if (i >= s.length)
            return true; // lone sign
        c = decode(s, i);
        if (c == '.')
        {
            if (i >= s.length)
                return true; // sign followed by dot
            c = decode(s, i);
            if (isDigit(c))
                return false; // "-.5"
        }
        else if (isDigit(c))
        {
            return false; // "-5"
        }
    }
    else if (c == '.')
    {
        if (i >= s.length)
            return true; // lone dot
        c = decode(s, i);
        if (isDigit(c))
            return false; // ".5"
    }
    else if (isDigit(c))
    {
        return false; // "5"
    }

    if (!isIdentifierChar(c))
        return false;
    while (i < s.length)
    {
        c = decode(s, i);
        if (!isIdentifierChar(c))
            return false;
    }
    return true;
}
