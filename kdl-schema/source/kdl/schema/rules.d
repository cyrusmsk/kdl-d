module kdl.schema.rules;

import kdl.number : compareKdlNumbers;
import kdl.query.evaluator : valuesEqual;
import kdl.schema.formats : isValidFormat;
import kdl.schema.types : KdlSchemaException, ValidationRule;
import kdl.types : KdlNode;
import kdl.value : KdlDecimal, KdlFloatSpecial, KdlValue, KdlValueKind;
import std.array : appender;
import std.bigint : BigInt;
import std.conv : to;
import std.regex : Regex, regex, matchAll;

/**
 * `type`: the value must carry the given type annotation. A plain value
 * without an annotation never matches.
 */
class TypeRule : ValidationRule
{
    private string annotation;

    this(string annotation)
    {
        this.annotation = annotation;
    }

    override string ruleName() const { return "type"; }

    override string expected() const
    {
        return "type annotation (" ~ annotation ~ ")";
    }

    override bool validateValue(const KdlValue v) const
    {
        return v.typeAnnotation == annotation;
    }
}

/**
 * `tag`: the value or node must carry the given tag (type annotation).
 */
class TagRule : ValidationRule
{
    private string tag;

    this(string tag)
    {
        this.tag = tag;
    }

    override string ruleName() const { return "tag"; }

    override string expected() const
    {
        return "tag (" ~ tag ~ ")";
    }

    override bool validateValue(const KdlValue v) const
    {
        return v.typeAnnotation == tag;
    }

    override bool validateNode(const KdlNode n) const
    {
        return n.typeAnnotation == tag;
    }
}

/**
 * `enum`: the value must be one of the allowed values. Values are compared
 * with query semantics (numerically across int/float, annotations ignored),
 * so heterogeneous enums work.
 */
class EnumRule : ValidationRule
{
    private KdlValue[] allowed;

    this(KdlValue[] allowed)
    {
        this.allowed = allowed;
    }

    override string ruleName() const { return "enum"; }

    override bool validateValue(const KdlValue v) const
    {
        foreach (a; allowed)
        {
            if (valuesEqual(v, a))
                return true;
        }
        return false;
    }

    override bool validateString(string s) const
    {
        foreach (a; allowed)
        {
            if (a.kind == KdlValueKind.string && a.stringValue == s)
                return true;
        }
        return false;
    }
}

/**
 * `required`: handled at the structural level (the validator checks the
 * property's `required` flag). The rule itself is a no-op so it still
 * round-trips through the rule list.
 */
class RequiredRule : ValidationRule
{
    override string ruleName() const { return "required"; }
}

/**
 * `pattern`: the string must match every supplied regex. Non-string values
 * fail.
 */
class PatternRule : ValidationRule
{
    private Regex!char[] patterns;

    this(string[] patterns)
    {
        foreach (p; patterns)
        {
            try
                this.patterns ~= regex(p);
            catch (Exception e)
                throw new KdlSchemaException("Invalid regex pattern '" ~ p ~ "': " ~ e.msg);
        }
    }

    override string ruleName() const { return "pattern"; }

    override bool validateValue(const KdlValue v) const
    {
        if (!v.isString())
            return false;
        return validateString(v.stringValue);
    }

    override bool validateString(string s) const
    {
        foreach (r; patterns)
        {
            if (matchAll(s, r).empty)
                return false;
        }
        return true;
    }
}

private bool checkLength(string s, long n, bool isMin)
{
    if (isMin)
        return s.length >= n;
    return s.length <= n;
}

/**
 * `min-length`: minimum length of a string value.
 */
class MinLengthRule : ValidationRule
{
    private long minLength;

    this(long minLength)
    {
        if (minLength < 0)
            throw new KdlSchemaException("min-length must not be negative");
        this.minLength = minLength;
    }

    override string ruleName() const { return "min-length"; }

    override bool validateValue(const KdlValue v) const
    {
        return v.isString() && checkLength(v.stringValue, minLength, true);
    }

    override bool validateString(string s) const
    {
        return checkLength(s, minLength, true);
    }
}

/**
 * `max-length`: maximum length of a string value.
 */
class MaxLengthRule : ValidationRule
{
    private long maxLength;

    this(long maxLength)
    {
        if (maxLength < 0)
            throw new KdlSchemaException("max-length must not be negative");
        this.maxLength = maxLength;
    }

    override string ruleName() const { return "max-length"; }

    override bool validateValue(const KdlValue v) const
    {
        return v.isString() && checkLength(v.stringValue, maxLength, false);
    }

    override bool validateString(string s) const
    {
        return checkLength(s, maxLength, false);
    }
}

/**
 * `format`: the string must satisfy at least one of the named formats.
 * Unknown formats always pass (formats are implementation-dependent).
 */
class FormatRule : ValidationRule
{
    private string[] formats;

    this(string[] formats)
    {
        this.formats = formats;
    }

    override string ruleName() const { return "format"; }

    override bool validateValue(const KdlValue v) const
    {
        if (!v.isString())
            return false;
        return validateString(v.stringValue);
    }

    override bool validateString(string s) const
    {
        foreach (f; formats)
        {
            if (isValidFormat(f, s))
                return true;
        }
        return false;
    }
}

/**
 * `%`: the (numeric) value must be an exact multiple of every given number.
 */
class ModuloRule : ValidationRule
{
    private KdlValue[] divisors;

    this(KdlValue[] divisors)
    {
        this.divisors = divisors;
    }

    override string ruleName() const { return "%"; }

    override bool validateValue(const KdlValue v) const
    {
        if (!isNumeric(v))
            return false;
        foreach (d; divisors)
        {
            if (!isNumeric(d) || !moduloExact(v, d))
                return false;
        }
        return true;
    }
}

/// Base for the numeric ordering rules.
private abstract class NumericComparisonRule : ValidationRule
{
    protected KdlValue threshold;

    this(KdlValue threshold)
    {
        this.threshold = threshold;
    }

    protected abstract bool ok(int c) const;

    override bool validateValue(const KdlValue v) const
    {
        if (!isNumeric(v) || !isNumeric(threshold))
            return false;
        return ok(compareNumeric(v, threshold));
    }
}

/// `>`
final class GreaterThanRule : NumericComparisonRule
{
    this(KdlValue threshold) { super(threshold); }
    override string ruleName() const { return ">"; }
    override protected bool ok(int c) const { return c != unordered && c > 0; }
}

/// `>=`
final class GreaterOrEqualRule : NumericComparisonRule
{
    this(KdlValue threshold) { super(threshold); }
    override string ruleName() const { return ">="; }
    override protected bool ok(int c) const { return c != unordered && c >= 0; }
}

/// `<`
final class LessThanRule : NumericComparisonRule
{
    this(KdlValue threshold) { super(threshold); }
    override string ruleName() const { return "<"; }
    override protected bool ok(int c) const { return c != unordered && c < 0; }
}

/// `<=`
final class LessOrEqualRule : NumericComparisonRule
{
    this(KdlValue threshold) { super(threshold); }
    override string ruleName() const { return "<="; }
    override protected bool ok(int c) const { return c != unordered && c <= 0; }
}

/**
 * `min`: minimum number of children matching a node definition. The count is
 * enforced by the validator over the parent's children; the rule itself is a
 * no-op when applied to an individual subject.
 */
class MinRule : ValidationRule
{
    private long count;

    this(long count)
    {
        this.count = count;
    }

    override string ruleName() const { return "min"; }
    override string expected() const
    {
        return "at least " ~ count.to!string ~ " matching node";
    }

    long getCount() const { return count; }
}

/**
 * `max`: maximum number of children matching a node definition.
 */
class MaxRule : ValidationRule
{
    private long count;

    this(long count)
    {
        this.count = count;
    }

    override string ruleName() const { return "max"; }
    override string expected() const
    {
        return "at most " ~ count.to!string ~ " matching node";
    }

    long getCount() const { return count; }
}

private static const int unordered = int.min;

private bool isNumeric(const KdlValue v)
{
    return v.kind == KdlValueKind.integer || v.kind == KdlValueKind.floating;
}

private bool isNan(const KdlValue v)
{
    return v.kind == KdlValueKind.floating
        && v.floatValue.special == KdlFloatSpecial.nan;
}

private int compareNumeric(const KdlValue a, const KdlValue b)
{
    if (isNan(a) || isNan(b))
        return unordered;
    KdlDecimal da = a.kind == KdlValueKind.integer ? decimalFromBigInt(a.intValue) : a.floatValue;
    KdlDecimal db = b.kind == KdlValueKind.integer ? decimalFromBigInt(b.intValue) : b.floatValue;
    return compareKdlNumbers(da, db);
}

private KdlDecimal decimalFromBigInt(const BigInt v)
{
    KdlDecimal d;
    if (v < 0)
    {
        d.negative = true;
        d.mantissa = to!string(-v);
    }
    else
        d.mantissa = to!string(v);
    return d;
}

private BigInt tenPow(long n)
{
    if (n <= 0)
        return BigInt(1);
    auto buf = appender!string;
    buf.put('1');
    foreach (long i; 0 .. n)
        buf.put('0');
    return BigInt(buf.data);
}

/**
 * Exact divisibility test: `value % divisor == 0`, using arbitrary precision.
 * When either operand is a float, both are normalized to integer digit
 * strings with a shared exponent, so the check is exact regardless of scale.
 */
private bool moduloExact(const KdlValue value, const KdlValue divisor)
{
    if (value.kind == KdlValueKind.integer && divisor.kind == KdlValueKind.integer)
    {
        if (divisor.intValue == 0)
            return false;
        return (value.intValue % divisor.intValue) == 0;
    }

    BigInt A, B, ea, eb;
    A = digitsOf(value, ea);
    B = digitsOf(divisor, eb);
    if (B == 0)
        return false;
    BigInt delta = ea - eb;
    if (delta >= 0)
    {
        BigInt lhs = A * tenPow(delta.toLong);
        return (lhs % B) == 0;
    }
    else
    {
        BigInt divisor2 = B * tenPow(-delta.toLong);
        return (A % divisor2) == 0;
    }
}

private BigInt digitsOf(const KdlValue v, out BigInt exp)
{
    KdlDecimal d = v.kind == KdlValueKind.integer ? decimalFromBigInt(v.intValue) : v.floatValue;
    size_t scale;
    string digits = mantissaDigits(d.mantissa, scale);
    BigInt e = (d.hasExponent && d.exponent.length ? BigInt(d.exponent) : BigInt(0)) - BigInt(scale);
    exp = e;
    return BigInt(stripLeadingZeros(digits));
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

version (unittest)
{
    private import kdl.number : parseFloatLiteral;
    private KdlDecimal parseFloat(string s) { return parseFloatLiteral(s); }

    unittest
    {
        // Type rule is annotation-only.
        auto t = new TypeRule("string");
        assert(t.validateValue(KdlValue.ofString("x", "string")));
        assert(!t.validateValue(KdlValue.ofString("x")));
        assert(!t.validateValue(KdlValue.ofString("x", "number")));
    }

    unittest
    {
        // Numeric comparisons use exact arithmetic.
        auto g = new GreaterThanRule(KdlValue.ofInteger(BigInt(5)));
        assert(g.validateValue(KdlValue.ofInteger(BigInt(6))));
        assert(!g.validateValue(KdlValue.ofInteger(BigInt(5))));
        assert(!g.validateValue(KdlValue.ofFloat(parseFloat("5.0"))));
        assert(!g.validateValue(KdlValue.ofString("6")));
    }

    unittest
    {
        // Modulo is exact for ints and floats.
        auto m = new ModuloRule([KdlValue.ofInteger(BigInt(2))]);
        assert(m.validateValue(KdlValue.ofInteger(BigInt(4))));
        assert(!m.validateValue(KdlValue.ofInteger(BigInt(5))));
        assert(m.validateValue(KdlValue.ofFloat(parseFloat("4.0"))));
        assert(!m.validateValue(KdlValue.ofFloat(parseFloat("1.5"))));
        assert(!m.validateValue(KdlValue.ofString("4")));
    }

    unittest
    {
        // Enum compares numerically across int/float.
        auto e = new EnumRule([KdlValue.ofInteger(BigInt(1))]);
        assert(e.validateValue(KdlValue.ofInteger(BigInt(1))));
        assert(e.validateValue(KdlValue.ofFloat(parseFloat("1.0"))));
        assert(!e.validateValue(KdlValue.ofInteger(BigInt(2))));
    }

    unittest
    {
        // String rules.
        auto p = new PatternRule(["^a+$"]);
        assert(p.validateValue(KdlValue.ofString("aaa")));
        assert(!p.validateValue(KdlValue.ofString("aab")));
        assert(!p.validateValue(KdlValue.ofInteger(BigInt(3))));

        auto ml = new MinLengthRule(3);
        assert(ml.validateValue(KdlValue.ofString("abc")));
        assert(!ml.validateValue(KdlValue.ofString("ab")));
        assert(ml.validateString("abcd"));
    }
}
