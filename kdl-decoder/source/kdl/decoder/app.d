module kdl.decoder.app;

import std.array : appender;
import std.conv : to, ConvException;
import std.getopt;
import std.json : JSONType, JSONValue, parseJSON;
import std.stdio : stdin, stdout, stderr, writeln, writefln;
import std.string : indexOf;
import kdl.errors;
import kdl.types;
import kdl.value;

/// Compact JSON text for a `JSONValue`.
private string jsonToString(in JSONValue v)
{
    return v.toString;
}

/// Parse a JSON string into a `JSONValue`.
private JSONValue parseJsonString(string s)
{
    return parseJSON(s);
}

/// A `JSONValue` that serializes as `{}` (std.json defaults to `null`).
private JSONValue emptyObject()
{
    JSONValue[string] members;
    return JSONValue(members);
}

/**
 * Encode a parsed KDL document using the `kdl-test` JSON protocol.
 *
 * A document is a JSON array of nodes. Each node is an object with the keys
 * `type`, `name`, `args`, `props` and `children` (all always present). Values
 * are objects `{type: "string"|"number"|"boolean", value: <string>}` or
 * `{type: "null"}`. Type annotations surface in the enclosing `type` field
 * (`null` when absent). Numbers render as their exact decimal expansion:
 * integers with a `.0` suffix (arbitrarily large), floats fully expanded out
 * of E-notation, keyword floats as `inf` / `-inf` / `nan`.
 */
JSONValue encodeDocument(in KdlDocument doc)
{
    JSONValue[] nodes;
    foreach (n; doc.nodes)
        nodes ~= encodeNode(n);
    return JSONValue(nodes);
}

private JSONValue encodeNode(in KdlNode n)
{
    JSONValue obj;
    obj["type"] = annotationJson(n.typeAnnotation);
    obj["name"] = JSONValue(n.name);

    JSONValue[] args;
    foreach (a; n.arguments)
        args ~= wrapValue(a);
    obj["args"] = JSONValue(args);

    JSONValue props = emptyObject();
    foreach (p; n.properties)
        props[p.key] = wrapValue(p.value);
    obj["props"] = props;

    JSONValue[] children;
    foreach (c; n.children)
        children ~= encodeNode(c);
    obj["children"] = JSONValue(children);
    return obj;
}

private JSONValue annotationJson(string typeAnnotation)
{
    // Absent annotation -> JSON null. A quoted empty annotation `("")`
    // stays an empty JSON string.
    if (typeAnnotation is null)
        return JSONValue();
    return JSONValue(typeAnnotation);
}

/**
 * An argument or property entry: the value's type annotation alongside its
 * encoded value.
 */
private JSONValue wrapValue(in KdlValue v)
{
    JSONValue obj;
    obj["type"] = annotationJson(v.typeAnnotation);
    obj["value"] = encodeValue(v);
    return obj;
}

private JSONValue encodeValue(in KdlValue v)
{
    JSONValue obj;
    final switch (v.kind)
    {
        case KdlValueKind.null_:
            obj["type"] = "null";
            break;
        case KdlValueKind.boolean:
            obj["type"] = "boolean";
            obj["value"] = v.boolValue ? "true" : "false";
            break;
        case KdlValueKind.integer:
            obj["type"] = "number";
            obj["value"] = to!string(v.intValue) ~ ".0";
            break;
        case KdlValueKind.floating:
            obj["type"] = "number";
            obj["value"] = formatFloat(v.floatValue);
            break;
        case KdlValueKind.string:
            obj["type"] = "string";
            obj["value"] = v.stringValue;
            break;
    }
    return obj;
}

/**
 * Render a float exactly per the kdl-test protocol.
 *
 * Keyword floats become `inf` / `-inf` / `nan`. Plain decimals are expanded
 * out of E-notation into plain decimal form; trailing fractional zeros are
 * trimmed and a single decimal digit is guaranteed afterwards.
 */
string formatFloat(const KdlDecimal d)
{
    final switch (d.special)
    {
        case KdlFloatSpecial.positiveInfinity:
            return "inf";
        case KdlFloatSpecial.negativeInfinity:
            return "-inf";
        case KdlFloatSpecial.nan:
            return "nan";
        case KdlFloatSpecial.none:
            break;
    }

    string digits;
    ptrdiff_t found = d.mantissa.indexOf(".");
    size_t pointPos;
    if (found < 0)
    {
        digits = d.mantissa;
        pointPos = digits.length;
    }
    else
    {
        size_t dot = cast(size_t) found;
        digits = d.mantissa[0 .. dot] ~ d.mantissa[dot + 1 .. $];
        pointPos = dot;
    }

    long exponent = d.hasExponent ? to!long(d.exponent) : 0;
    long point = cast(long) pointPos + exponent;
    long digitCount = cast(long) digits.length;

    string intPart;
    string fracPart;
    if (point <= 0)
    {
        intPart = "0";
        fracPart = zerosString(cast(size_t) -point) ~ digits;
    }
    else if (point >= digitCount)
    {
        intPart = digits ~ zerosString(cast(size_t) (point - digitCount));
        fracPart = "";
    }
    else
    {
        intPart = digits[0 .. cast(size_t) point];
        fracPart = digits[cast(size_t) point .. $];
    }

    while (fracPart.length > 0 && fracPart[$ - 1] == '0')
        fracPart = fracPart[0 .. $ - 1];

    string body = intPart ~ "." ~ (fracPart.length > 0 ? fracPart : "0");
    return (d.negative ? "-" : "") ~ body;
}

private string zerosString(size_t n)
{
    auto buf = appender!string;
    buf.reserve(n);
    foreach (size_t _; 0 .. n)
        buf.put("0");
    return buf[];
}

version (unittest)
{
    import kdl.number : parseFloatLiteral;

    unittest
    {
        // Empty document.
        assert(jsonToString(encodeDocument(KdlDocument.parseString(""))) == "[]");
    }

    unittest
    {
        auto json = parseJsonString(jsonToString(encodeDocument(
            KdlDocument.parseString(`node #true #false #null "s"`))));
        assert(json.type == JSONType.array);
        JSONValue node = json.array[0];
        assert(node["type"].type == JSONType.null_);
        assert(node["name"] == JSONValue("node"));
        assert(node["props"].type == JSONType.object && node["props"].object.length == 0);
        assert(node["children"].array.length == 0);
        auto args = node["args"].array;
        assert(args.length == 4);
        assert(args[0]["type"].type == JSONType.null_);
        assert(args[0]["value"] == parseJsonString(`{"type":"boolean","value":"true"}`));
        assert(args[1]["value"] == parseJsonString(`{"type":"boolean","value":"false"}`));
        assert(args[2]["value"] == parseJsonString(`{"type":"null"}`));
        assert(args[3]["value"] == parseJsonString(`{"value":"s","type":"string"}`));
    }

    unittest
    {
        auto json = parseJsonString(jsonToString(encodeDocument(
            KdlDocument.parseString(`(t)node (u)1 k=(v)#inf { child }`))));
        JSONValue node = json.array[0];
        assert(node["type"] == JSONValue("t"));
        assert(node["args"].array[0]["type"] == JSONValue("u"));
        assert(node["args"].array[0]["value"]["type"] == JSONValue("number"));
        assert(node["args"].array[0]["value"]["value"] == JSONValue("1.0"));
        assert(node["props"]["k"]["type"] == JSONValue("v"));
        assert(node["props"]["k"]["value"]["type"] == JSONValue("number"));
        assert(node["props"]["k"]["value"]["value"] == JSONValue("inf"));
        auto child = node["children"].array[0];
        assert(child["name"] == JSONValue("child"));
        assert(child["type"].type == JSONType.null_);
        assert(child["args"].type == JSONType.array);
        assert(child["props"].type == JSONType.object);
        assert(child["children"].type == JSONType.array);
    }

    unittest
    {
        // Repeated properties: rightmost wins.
        auto doc = encodeDocument(KdlDocument.parseString(`n a=1 a=2`));
        assert(doc.array[0]["props"]["a"]["value"]["value"] == JSONValue("2.0"));
    }

    unittest
    {
        assert(formatFloat(parseFloatLiteral("1.0")) == "1.0");
        assert(formatFloat(parseFloatLiteral("11.0")) == "11.0");
        assert(formatFloat(parseFloatLiteral("-1.0")) == "-1.0");
        assert(formatFloat(parseFloatLiteral("1e10")) == "10000000000.0");
        assert(formatFloat(parseFloatLiteral("1.0e-10")) == "0.0000000001");
        assert(formatFloat(parseFloatLiteral("1.23E+1000"))[
            0 .. 4] == "1230");
        assert(formatFloat(parseFloatLiteral("1.23E+1000"))[$ - 2 .. $] == ".0");
        assert(formatFloat(parseFloatLiteral("1.23E-1000")) == "0." ~ zerosString(999) ~ "123");
        assert(formatFloat(parseFloatLiteral("1E5")) == "100000.0");

        KdlDecimal inf;
        inf.special = KdlFloatSpecial.positiveInfinity;
        assert(formatFloat(inf) == "inf");
        KdlDecimal negInf;
        negInf.special = KdlFloatSpecial.negativeInfinity;
        assert(formatFloat(negInf) == "-inf");
        KdlDecimal nan_;
        nan_.special = KdlFloatSpecial.nan;
        assert(formatFloat(nan_) == "nan");
    }
}

version (unittest)
{
}
else
{
    int main(string[] argv)
{
    ubyte[] inputBytes;
    foreach (ubyte[] chunk; stdin.byChunk(1 << 16))
        inputBytes ~= chunk.dup;

    KdlDocument doc;
    try
    {
        doc = KdlDocument.parseString(cast(string) inputBytes, "<stdin>");
    }
    catch (KdlParseException e)
    {
        stderr.writeln(e.msg);
        return 1;
    }

    try
    {
        writeln(jsonToString(encodeDocument(doc)));
    }
    catch (ConvException e)
    {
        stderr.writeln(e.msg);
        return 1;
    }
    return 0;
    }
}
