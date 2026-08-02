module kdl.number;

import std.bigint : BigInt;
import kdl.value;

/**
 * Strip `_` separators from a digit string.
 */
private string stripUnderscores(string s)
{
    return s.replace("_", "");
}

private import std.string : replace;

/**
 * Parse an integer literal (decimal, hex, octal or binary) into a `BigInt`.
 *
 * `raw` is the raw token text, e.g. `"-0xAB_cd"`, `"0b10"`, `"123"`. Signs and
 * underscores are handled explicitly.
 */
BigInt parseIntegerLiteral(string raw)
{
    bool negative;
    size_t i = 0;
    if (raw.length && (raw[0] == '-' || raw[0] == '+'))
    {
        negative = raw[0] == '-';
        i = 1;
    }

    if (i + 1 < raw.length && raw[i] == '0')
    {
        char p = raw[i + 1];
        if (p == 'x' || p == 'X')
            return sign(BigInt("0x" ~ stripUnderscores(raw[i + 2 .. $])), negative);
        if (p == 'o' || p == 'O' || p == 'b' || p == 'B')
        {
            int radix = (p == 'o' || p == 'O') ? 8 : 2;
            BigInt v;
            foreach (char c; raw[i + 2 .. $])
            {
                if (c == '_')
                    continue;
                v = v * radix + (c - '0');
            }
            return sign(v, negative);
        }
    }
    return sign(BigInt(stripUnderscores(raw[i .. $])), negative);
}

private BigInt sign(BigInt v, bool negative)
{
    return negative ? -v : v;
}

/**
 * Parse a decimal float literal into an exact `KdlDecimal`.
 *
 * `raw` is the raw token text, e.g. `"-1.23e-1000"`, `"1_1.0"`. Only the
 * decimal syntax can produce floats in KDL; radix-prefixed numbers are always
 * integers.
 */
KdlDecimal parseFloatLiteral(string raw)
{
    KdlDecimal result;
    size_t i = 0;
    if (raw.length && (raw[0] == '-' || raw[0] == '+'))
    {
        result.negative = raw[0] == '-';
        i = 1;
    }

    size_t eIdx = raw.length;
    foreach (idx, char c; raw)
    {
        if (c == 'e' || c == 'E')
        {
            eIdx = idx;
            break;
        }
    }

    result.mantissa = stripUnderscores(raw[i .. eIdx]);
    if (eIdx < raw.length)
    {
        result.hasExponent = true;
        result.exponent = stripUnderscores(raw[eIdx + 1 .. $]);
    }
    return result;
}
