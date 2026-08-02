module kdl.value;

import std.bigint : BigInt;
import std.typecons : Nullable;
import kdl.errors;

/**
 * The kind of a `KdlValue`.
 */
enum KdlValueKind
{
    null_,
    boolean,
    integer,
    floating,
    string,
}

/**
 * Special floating point values from KDL keyword numbers.
 */
enum KdlFloatSpecial
{
    none,
    positiveInfinity,
    negativeInfinity,
    nan,
}

/**
 * An exact decimal floating point representation.
 *
 * `mantissa` is the digit string as written (with any `'.'`, without a sign,
 * underscores removed), e.g. `"1.0"`, `"11"`, `"1.02"`. `exponent` is the
 * exponent digit string including its sign (e.g. `"-10"`, `"+10"`) when the
 * source used `E` notation. Preserving both exactly is required to round-trip
 * values like `1.23E-1000` that exceed the range of IEEE 754 doubles. `special`
 * records the keyword floats (`#inf`, `#-inf`, `#nan`).
 */
struct KdlDecimal
{
    KdlFloatSpecial special = KdlFloatSpecial.none;
    bool negative;
    string mantissa;
    bool hasExponent;
    string exponent;

    /**
     * Convert to an IEEE 754 double, best-effort.
     *
     * Keyword floats map to `±double.infinity` / `double.nan`. Values outside
     * the double range saturate to infinity; subnormals may lose precision.
     */
    double toDouble() const
    {
        import core.stdc.stdlib : strtod;
        import std.string : toStringz;
        final switch (special)
        {
            case KdlFloatSpecial.positiveInfinity:
                return double.infinity;
            case KdlFloatSpecial.negativeInfinity:
                return -double.infinity;
            case KdlFloatSpecial.nan:
                return double.nan;
            case KdlFloatSpecial.none:
                break;
        }
        string s = (negative ? "-" : "") ~ mantissa;
        if (hasExponent)
            s ~= "e" ~ exponent;
        // strtod saturates cleanly: underflow -> 0.0, overflow -> +/-inf.
        return strtod(s.toStringz, null);
    }
}

/**
 * A parsed KDL value.
 *
 * A simple tagged struct: only the fields relevant to `kind` are meaningful.
 * `typeAnnotation` is the optional `(type)` annotation, shared by all kinds.
 */
struct KdlValue
{
    KdlValueKind kind;
    string typeAnnotation;

    bool boolValue;
    string stringValue;
    BigInt intValue;
    KdlDecimal floatValue;

    static KdlValue ofNull(string typeAnnotation = null)
    {
        KdlValue v;
        v.kind = KdlValueKind.null_;
        v.typeAnnotation = typeAnnotation;
        return v;
    }

    static KdlValue ofBoolean(bool value, string typeAnnotation = null)
    {
        KdlValue v;
        v.kind = KdlValueKind.boolean;
        v.typeAnnotation = typeAnnotation;
        v.boolValue = value;
        return v;
    }

    static KdlValue ofInteger(BigInt value, string typeAnnotation = null)
    {
        KdlValue v;
        v.kind = KdlValueKind.integer;
        v.typeAnnotation = typeAnnotation;
        v.intValue = value;
        return v;
    }

    static KdlValue ofFloat(KdlDecimal value, string typeAnnotation = null)
    {
        KdlValue v;
        v.kind = KdlValueKind.floating;
        v.typeAnnotation = typeAnnotation;
        v.floatValue = value;
        return v;
    }

    static KdlValue ofString(string value, string typeAnnotation = null)
    {
        KdlValue v;
        v.kind = KdlValueKind.string;
        v.typeAnnotation = typeAnnotation;
        v.stringValue = value;
        return v;
    }

    bool isNull() const { return kind == KdlValueKind.null_; }
    bool isBoolean() const { return kind == KdlValueKind.boolean; }
    bool isInteger() const { return kind == KdlValueKind.integer; }
    bool isFloating() const { return kind == KdlValueKind.floating; }
    bool isString() const { return kind == KdlValueKind.string; }

    /**
     * The value as a `bool`, or an empty `Nullable` if not a boolean.
     */
    Nullable!bool asBool() const
    {
        Nullable!bool r;
        if (kind == KdlValueKind.boolean)
            r = boolValue;
        return r;
    }

    /**
     * The value as a `long`, or an empty `Nullable` if not an integer or if it
     * exceeds the 64-bit signed range.
     */
    Nullable!long asLong() const
    {
        Nullable!long r;
        if (kind == KdlValueKind.integer
            && intValue >= BigInt(long.min) && intValue <= BigInt(long.max))
            r = intValue.toLong;
        return r;
    }

    /**
     * The value as a `double`, or an empty `Nullable` for non-numeric kinds.
     *
     * Integers are converted lossily; keyword floats map to ±infinity / nan.
     */
    Nullable!double asDouble() const
    {
        import core.stdc.stdlib : strtod;
        import std.conv : to;
        import std.string : toStringz;
        Nullable!double r;
        final switch (kind)
        {
            case KdlValueKind.null_:
            case KdlValueKind.boolean:
            case KdlValueKind.string:
                break;
            case KdlValueKind.integer:
                r = strtod(to!string(intValue).toStringz, null);
                break;
            case KdlValueKind.floating:
                r = floatValue.toDouble();
                break;
        }
        return r;
    }

    /**
     * The value as an arbitrary-precision integer, or an empty `Nullable` if
     * not an integer.
     */
    Nullable!BigInt asBigInt() const
    {
        Nullable!BigInt r;
        if (kind == KdlValueKind.integer)
            r = intValue;
        return r;
    }

    /**
     * The value as a string, or an empty `Nullable` if not a string.
     */
    Nullable!string asString() const
    {
        Nullable!string r;
        if (kind == KdlValueKind.string)
            r = stringValue;
        return r;
    }

    bool opEquals(const KdlValue rhs) const
    {
        if (kind != rhs.kind || typeAnnotation != rhs.typeAnnotation)
            return false;
        final switch (kind)
        {
            case KdlValueKind.null_:
                return true;
            case KdlValueKind.boolean:
                return boolValue == rhs.boolValue;
            case KdlValueKind.integer:
                return intValue == rhs.intValue;
            case KdlValueKind.floating:
                return floatValue.special == rhs.floatValue.special
                    && floatValue.negative == rhs.floatValue.negative
                    && floatValue.mantissa == rhs.floatValue.mantissa
                    && floatValue.hasExponent == rhs.floatValue.hasExponent
                    && floatValue.exponent == rhs.floatValue.exponent;
            case KdlValueKind.string:
                return stringValue == rhs.stringValue;
        }
    }
}

version (unittest)
{
    import kdl.number : parseFloatLiteral;

    unittest
    {
        auto b = KdlValue.ofBoolean(true);
        assert(b.asBool() == true);
        assert(!b.asBool().isNull);
        assert(b.asLong().isNull);
        assert(b.asDouble().isNull);
        assert(b.asString().isNull);
    }

    unittest
    {
        auto i = KdlValue.ofInteger(BigInt(42));
        assert(i.asLong() == 42);
        assert(i.asDouble() == 42.0);
        assert(i.asBigInt() == BigInt(42));
        assert(i.asString().isNull);

        auto big = KdlValue.ofInteger(BigInt("0x7fffffffffffffffffffffffffffffff"));
        assert(big.asLong().isNull); // exceeds 64-bit signed range
    }

    unittest
    {
        import std.math : isNaN, isInfinity;

        auto d = KdlValue.ofFloat(parseFloatLiteral("1.5"));
        assert(d.asDouble() == 1.5);

        auto tiny = KdlValue.ofFloat(parseFloatLiteral("1e-1000"));
        assert(tiny.asDouble() == 0.0);

        KdlDecimal nan;
        nan.special = KdlFloatSpecial.nan;
        auto nanVal = KdlValue.ofFloat(nan).asDouble();
        assert(!nanVal.isNull && nanVal.get.isNaN);

        KdlDecimal inf;
        inf.special = KdlFloatSpecial.positiveInfinity;
        auto infVal = KdlValue.ofFloat(inf).asDouble();
        assert(!infVal.isNull && infVal.get.isInfinity);
    }

    unittest
    {
        auto s = KdlValue.ofString("hello");
        assert(s.asString() == "hello");
        assert(s.asBool().isNull);
    }

    unittest
    {
        assert(KdlValue.ofInteger(BigInt(1)) == KdlValue.ofInteger(BigInt(1)));
        assert(KdlValue.ofInteger(BigInt(1)) != KdlValue.ofInteger(BigInt(2)));
        assert(KdlValue.ofString("x") == KdlValue.ofString("x"));
        assert(KdlValue.ofString("x", "t") != KdlValue.ofString("x"));
        assert(KdlValue.ofNull() == KdlValue.ofNull());
    }
}
