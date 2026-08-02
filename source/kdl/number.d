module kdl.number;

import std.bigint : BigInt;
import kdl.value;

private import std.array : appender;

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

/**
 * Compare two KDL decimals exactly.
 *
 * Returns a negative value when `a < b`, zero when `a == b`, and a positive
 * value when `a > b`. Keyword infinities order as -inf < finite < +inf.
 * `#nan` is unordered and yields 0; callers that need a strict total order
 * should check for `#nan` before comparing. Exponents are arbitrary
 * precision, so values like `1e-1000` and `2e1000` compare correctly without
 * overflow.
 */
int compareKdlNumbers(const KdlDecimal a, const KdlDecimal b)
{
    if (a.special != KdlFloatSpecial.none || b.special != KdlFloatSpecial.none)
    {
        if (a.special == KdlFloatSpecial.nan || b.special == KdlFloatSpecial.nan)
            return 0; // unordered
        static int rank(KdlFloatSpecial s)
        {
            final switch (s)
            {
                case KdlFloatSpecial.negativeInfinity:
                    return 0;
                case KdlFloatSpecial.none:
                case KdlFloatSpecial.nan:
                    return 1;
                case KdlFloatSpecial.positiveInfinity:
                    return 2;
            }
        }
        return rank(a.special) - rank(b.special);
    }

    size_t aScale, bScale;
    string aDigits = mantissaDigits(a.mantissa, aScale);
    string bDigits = mantissaDigits(b.mantissa, bScale);
    BigInt aExp = (a.hasExponent && a.exponent.length ? BigInt(a.exponent) : BigInt(0)) - BigInt(aScale);
    BigInt bExp = (b.hasExponent && b.exponent.length ? BigInt(b.exponent) : BigInt(0)) - BigInt(bScale);

    bool aNeg = a.negative && stripLeadingZeros(aDigits) != "0";
    bool bNeg = b.negative && stripLeadingZeros(bDigits) != "0";
    if (aNeg != bNeg)
        return aNeg ? -1 : 1;

    int c = compareMagnitudes(aDigits, aExp, bDigits, bExp);
    return aNeg ? -c : c;
}

private string mantissaDigits(string mantissa, out size_t scale)
{
    scale = 0;
    auto buf = appender!string;
    bool inFraction;
    foreach (char c; mantissa)
    {
        if (c == '.')
        {
            inFraction = true;
            continue;
        }
        if (inFraction)
            scale++;
        buf.put(c);
    }
    return buf.data;
}

private string stripLeadingZeros(string d)
{
    size_t i = 0;
    while (i < d.length && d[i] == '0')
        i++;
    if (i == d.length)
        return "0";
    return d[i .. $];
}

/// Compare the magnitudes (both non-negative) of `a * 10^ea` and `b * 10^eb`.
private int compareMagnitudes(string a, BigInt ea, string b, BigInt eb)
{
    a = stripLeadingZeros(a);
    b = stripLeadingZeros(b);
    if (a == "0")
        return b == "0" ? 0 : -1;
    if (b == "0")
        return 1;

    BigInt diff = ea - eb;
    if (diff > 0)
    {
        // a * 10^diff vs b: b < 10^b.length, so a >= 1 implies a*10^diff > b
        // once diff is at least b.length.
        if (diff >= b.length)
            return 1;
        a = padZeros(a, cast(size_t) diff);
    }
    else if (diff < 0)
    {
        if (-diff >= a.length)
            return -1;
        b = padZeros(b, cast(size_t)(-diff));
    }

    if (a.length != b.length)
        return a.length < b.length ? -1 : 1;
    return a < b ? -1 : a == b ? 0 : 1;
}

private string padZeros(string d, size_t n)
{
    auto buf = appender!string;
    buf.put(d);
    foreach (size_t i; 0 .. n)
        buf.put('0');
    return buf.data;
}

version (unittest)
{
    unittest
    {
        import kdl.number : parseFloatLiteral;

        KdlDecimal f(string s)
        {
            return parseFloatLiteral(s);
        }

        assert(compareKdlNumbers(f("1.0"), f("1.00")) == 0);
        assert(compareKdlNumbers(f("1"), f("0.9")) > 0);
        assert(compareKdlNumbers(f("1e3"), f("1000")) == 0);
        assert(compareKdlNumbers(f("1.23E-1000"), f("1.23E-999")) < 0);
        assert(compareKdlNumbers(f("-1.5"), f("1.5")) < 0);
        assert(compareKdlNumbers(f("-1.5"), f("-1.4")) < 0);
        assert(compareKdlNumbers(f("-1.4"), f("-1.5")) > 0);
        assert(compareKdlNumbers(f("0.5"), f("0.5")) == 0);
        assert(compareKdlNumbers(f("2e1000"), f("1e-1000")) > 0);
        assert(compareKdlNumbers(f("-0"), f("0")) == 0);

        KdlDecimal inf;
        inf.special = KdlFloatSpecial.positiveInfinity;
        KdlDecimal ninf;
        ninf.special = KdlFloatSpecial.negativeInfinity;
        assert(compareKdlNumbers(inf, f("1e300")) > 0);
        assert(compareKdlNumbers(ninf, f("-1e300")) < 0);
        assert(compareKdlNumbers(inf, inf) == 0);
        assert(compareKdlNumbers(ninf, inf) < 0);
    }
}

