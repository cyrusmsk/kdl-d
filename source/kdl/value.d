module kdl.value;

import std.bigint : BigInt;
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
}
