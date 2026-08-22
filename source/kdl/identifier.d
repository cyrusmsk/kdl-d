module kdl.identifier;

import std.utf : decode;
import kdl.types : KdlVersion;

/**
 * True if `c` is a KDL newline character. The sequence `\r\n` is handled by
 * the lexer as a single newline, not here.
 *
 * Version differences: KDL v1 does not treat VT (`0x0B`) as a newline (the
 * frozen v1 spec mistakenly excluded it); v2 does.
 */
bool isNewlineChar(dchar c, KdlVersion version_ = KdlVersion.v2)
{
    if (version_ == KdlVersion.v1 && c == 0x0B)
        return false;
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
 *
 * Version differences: KDL v1 allows a byte-order mark (`U+FEFF`) anywhere
 * whitespace is allowed; v2 only permits it at the start of the document.
 */
bool isWhitespaceChar(dchar c, KdlVersion version_ = KdlVersion.v2)
{
    if (version_ == KdlVersion.v1 && c == 0xFEFF)
        return true; // BOM is ordinary whitespace in v1.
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
 *
 * Version differences: KDL v1 additionally excludes `<` and `>` (v2 allows
 * them); the v1 BOM-as-whitespace rule already keeps `U+FEFF` out.
 */
bool isIdentifierChar(dchar c, KdlVersion version_ = KdlVersion.v2)
{
    if (c < 0x20 || c == 0x7F)
        return false;
    switch (c)
    {
        case '\\': case '/': case '(': case ')': case '{': case '}':
        case '[': case ']': case '"': case ';': case '=':
            return false;
        case '#':
            return version_ == KdlVersion.v1;
        case '<': case '>':
            return version_ != KdlVersion.v1;
        default:
            break;
    }
    if (isWhitespaceChar(c, version_) || isNewlineChar(c, version_))
        return false;
    // Disallowed literal code points: surrogates and bidi controls.
    if (c >= 0xD800 && c <= 0xDFFF)
        return false;
    if (c >= 0x200E && c <= 0x200F || c >= 0x202A && c <= 0x202E
        || c >= 0x2066 && c <= 0x2069)
        return false;
    if (c == 0xFEFF)
        return false; // v1: rejected as whitespace above; v2: disallowed.
    return true;
}

bool isDigit(dchar c)
{
    return c >= '0' && c <= '9';
}

/**
 * True if `s` is a valid bare identifier. This rejects reserved keywords and
 * the "looks like a number" patterns.
 *
 * Version differences: v2 reserves `true/false/null/inf/-inf/nan` (the
 * `#`-prefixed keywords replace them); v1 only reserves `true/false/null`,
 * so `inf`, `-inf` and `nan` are valid bare identifiers.
 */
bool isValidBareIdentifier(string s, KdlVersion version_ = KdlVersion.v2)
{
    if (s.length == 0)
        return false;
    switch (s)
    {
        case "true": case "false": case "null":
            return false;
        case "inf": case "-inf": case "nan":
            return version_ != KdlVersion.v2;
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

    if (!isIdentifierChar(c, version_))
        return false;
    while (i < s.length)
    {
        c = decode(s, i);
        if (!isIdentifierChar(c, version_))
            return false;
    }
    return true;
}

version (unittest)
{
    unittest
    {
        // Newlines: VT is a newline in v2 but not in v1.
        assert(isNewlineChar(0x0B));
        assert(!isNewlineChar(0x0B, KdlVersion.v1));
        assert(isNewlineChar('\n', KdlVersion.v1));
        assert(isNewlineChar(0x85, KdlVersion.v1));
        assert(isNewlineChar(0x2028, KdlVersion.v1));
    }

    unittest
    {
        // Whitespace: BOM is whitespace everywhere in v1, only at file start
        // in v2 (the lexer special-cases the start position).
        assert(isWhitespaceChar(0xFEFF, KdlVersion.v1));
        assert(!isWhitespaceChar(0xFEFF));
        assert(isWhitespaceChar(' ', KdlVersion.v1));
        assert(isWhitespaceChar(0x3000, KdlVersion.v1));
    }

    unittest
    {
        // Identifier chars: < > excluded in v1, allowed in v2; # allowed in
        // both; BOM never an identifier char.
        assert(isIdentifierChar('<'));
        assert(!isIdentifierChar('<', KdlVersion.v1));
        assert(!isIdentifierChar('>', KdlVersion.v1));
        assert(isIdentifierChar('#', KdlVersion.v1));
        assert(!isIdentifierChar('#'));
        assert(!isIdentifierChar(0xFEFF));
        assert(!isIdentifierChar(0xFEFF, KdlVersion.v1));
    }

    unittest
    {
        // Keyword reservation differs per version.
        assert(!isValidBareIdentifier("true"));
        assert(!isValidBareIdentifier("null", KdlVersion.v1));
        assert(!isValidBareIdentifier("inf"));
        assert(isValidBareIdentifier("inf", KdlVersion.v1));
        assert(isValidBareIdentifier("-inf", KdlVersion.v1));
        assert(isValidBareIdentifier("nan", KdlVersion.v1));
        assert(isValidBareIdentifier("a<b"));
        assert(!isValidBareIdentifier("a<b", KdlVersion.v1));
        assert(isValidBareIdentifier("#tag", KdlVersion.v1));
    }
}
