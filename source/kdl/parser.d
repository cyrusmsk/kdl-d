module kdl.parser;

import std.bigint : BigInt;
import std.typecons : Nullable;
import kdl.errors;
import kdl.lexer;
import kdl.types;
import kdl.value;
import kdl.number : parseIntegerLiteral;

/**
 * Decode raw file bytes as UTF-8.
 *
 * A leading UTF-8 byte-order mark (`EF BB BF`) is stripped. UTF-16 and UTF-32
 * inputs are rejected with a `KdlParseException` pointing at the start of the
 * file, since only UTF-8 is supported.
 */
string decodeUtf8Input(in ubyte[] bytes, string filename = null)
{
    if (bytes.length >= 4)
    {
        const b0 = bytes[0], b1 = bytes[1], b2 = bytes[2], b3 = bytes[3];
        if ((b0 == 0x00 && b1 == 0x00 && b2 == 0xFE && b3 == 0xFF)
            || (b0 == 0xFF && b1 == 0xFE && b2 == 0x00 && b3 == 0x00))
            throw new KdlParseException(Location(filename, 0, 0, 0),
                "UTF-32 encoded input is not supported; expected UTF-8");
        if ((b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF))
            throw new KdlParseException(Location(filename, 0, 0, 0),
                "UTF-16 encoded input is not supported; expected UTF-8");
    }
    string src = cast(string) bytes;
    if (src.length >= 3 && src[0] == '\xEF' && src[1] == '\xBB' && src[2] == '\xBF')
        src = src[3 .. $];
    return src;
}

/**
 * Parse a KDL source string into a `KdlDocument`.
 *
 * The `version_` parameter selects the KDL language version's lexical and
 * syntactic rules (see `KdlVersion`). Throws `KdlParseException` on any
 * lexical or syntax error. A leading UTF-8 byte-order mark is ignored.
 */
KdlDocument parseDocument(string src, string filename = null,
    KdlVersion version_ = KdlVersion.v2)
{
    if (src.length >= 3 && src[0] == '\xEF' && src[1] == '\xBB' && src[2] == '\xBF')
        src = src[3 .. $];
    auto lexed = lexFull(src, filename, version_);
    Parser p;
    p.tokens = lexed.tokens;
    p.lineStarts = lexed.lineStarts;
    p.i = 0;
    p.filename = filename;
    p.doc.filename = filename;
    p.doc.kdlVersion = version_;

    if (p.peek().kind == TokenKind.slashdash)
        p.tryVersionMarker();

    p.doc.nodes = p.parseNodes();
    if (p.peek().kind != TokenKind.eof)
        p.fail("expected end of document");
    return p.doc;
}

/**
 * Detect a leading `/- kdl-version 1|2` document marker.
 *
 * Returns a filled `Nullable` only when the first non-trivia of the document
 * is exactly such a marker (comments, whitespace and newlines may precede it).
 * Returns an empty `Nullable` when there is no marker or when the source
 * cannot even be lexed (the caller then falls back to trial parsing).
 */
Nullable!KdlVersion detectVersionMarker(string src)
{
    Nullable!KdlVersion result;

    Token[] toks = lexPrefix(src);
    size_t i = 0;
    while (i < toks.length && (toks[i].kind == TokenKind.whitespace
        || toks[i].kind == TokenKind.newline || toks[i].kind == TokenKind.comment))
        i++;
    // slashdash node-space* 'kdl-version' node-space+ ('1'|'2') node-space*
    // terminator. Note the `slashdash` token itself consumes its trailing
    // node-space, so skip node-space tokens explicitly between the parts.
    size_t skipNodeSpace(size_t k)
    {
        while (k < toks.length && (toks[k].kind == TokenKind.whitespace
            || toks[k].kind == TokenKind.escline))
            k++;
        return k;
    }

    if (i >= toks.length || toks[i].kind != TokenKind.slashdash)
        return result;
    size_t a = skipNodeSpace(i + 1);
    if (a >= toks.length || toks[a].kind != TokenKind.identifier
        || toks[a].text != "kdl-version")
        return result;
    size_t b = skipNodeSpace(a + 1);
    if (b >= toks.length || toks[b].kind != TokenKind.number
        || (toks[b].text != "1" && toks[b].text != "2"))
        return result;
    // The line must end after the version digit.
    size_t j = skipNodeSpace(b + 1);
    if (j >= toks.length)
        return result;
    if (toks[j].kind != TokenKind.newline && toks[j].kind != TokenKind.eof)
        return result;

    result = toks[b].text == "1" ? KdlVersion.v1 : KdlVersion.v2;
    return result;
}

/**
 * Parse a KDL source string, auto-selecting the language version.
 *
 * A leading `/- kdl-version N` marker forces strict parsing as that version.
 * Otherwise the source is parsed as KDL v2; if that fails it is retried as
 * KDL v1. If both fail, the v2 error (the primary interpretation) is
 * rethrown. `doc.kdlVersion` on the result reflects the version actually
 * used.
 */
KdlDocument parseDocumentAuto(string src, string filename = null)
{
    if (src.length >= 3 && src[0] == '\xEF' && src[1] == '\xBB' && src[2] == '\xBF')
        src = src[3 .. $];

    auto marked = detectVersionMarker(src);
    if (!marked.isNull)
        return parseDocument(src, filename, marked.get);

    try
    {
        return parseDocument(src, filename, KdlVersion.v2);
    }
    catch (KdlParseException v2Error)
    {
        try
        {
            return parseDocument(src, filename, KdlVersion.v1);
        }
        catch (KdlParseException)
        {
            throw v2Error;
        }
    }
}

private struct Parser
{
    Token[] tokens;
    size_t i;
    KdlDocument doc;
    string filename;
    size_t[] lineStarts;

    // Monotonic cursor into `lineStarts` — parsing is forward-moving, so
    // location lookups are O(1) amortized (see `locAt`).
    size_t lineIdx;

    /// Materialize a `Location` for a token start offset. Tokens do not
    /// carry positions; only node names and error sites need them.
    Location locAt(size_t offset)
    {
        if (lineIdx >= lineStarts.length || lineStarts[lineIdx] > offset)
            lineIdx = 0; // backwards jump: restart the scan
        while (lineIdx + 1 < lineStarts.length && lineStarts[lineIdx + 1] <= offset)
            lineIdx++;
        Location loc;
        loc.filename = filename;
        loc.line = lineIdx;
        loc.column = offset - lineStarts[lineIdx];
        loc.offset = offset;
        return loc;
    }

    bool atEnd() { return i >= tokens.length; }

    Token peek() { return tokens[i]; }

    Token peekAt(size_t n)
    {
        return i + n < tokens.length ? tokens[i + n] : tokens[$ - 1];
    }

    Token advance()
    {
        Token t = tokens[i];
        if (i < tokens.length - 1)
            i++;
        return t;
    }

    noreturn fail(string msg)
    {
        throw new KdlParseException(locAt(peek().start), msg);
    }

    bool isNodeSpace(Token t)
    {
        return t.kind == TokenKind.whitespace || t.kind == TokenKind.escline;
    }

    /// Consume zero or more node-space tokens. Returns whether any were eaten.
    bool skipNodeSpace()
    {
        bool any;
        while (!atEnd() && isNodeSpace(peek()))
        {
            advance();
            any = true;
        }
        return any;
    }

    /// Consume zero or more line-space tokens (node-space, newlines, comments).
    void skipLineSpace()
    {
        while (!atEnd())
        {
            Token t = peek();
            if (t.kind == TokenKind.whitespace || t.kind == TokenKind.escline
                || t.kind == TokenKind.newline || t.kind == TokenKind.comment)
            {
                advance();
            }
            else
            {
                break;
            }
        }
    }

    bool isValueStart(Token t)
    {
        switch (t.kind)
        {
            case TokenKind.identifier:
            case TokenKind.string:
            case TokenKind.number:
            case TokenKind.keyword:
            case TokenKind.lparen:
                return true;
            default:
                return false;
        }
    }

    /// The `/- kdl-version 1|2` document version marker.
    void tryVersionMarker()
    {
        // '/-' unicode-space* 'kdl-version' unicode-space+ ('1'|'2') unicode-space* newline
        if (peek().kind != TokenKind.slashdash)
            return;
        Token vk = peekAt(1);
        if (vk.kind != TokenKind.identifier || vk.text != "kdl-version")
            return;
        // We are committed: consume slashdash + version identifier.
        advance();
        advance();
        skipNodeSpace();
        Token ver = peek();
        if (ver.kind != TokenKind.number)
            fail("expected '1' or '2' after 'kdl-version'");
        doc.kdlVersion = ver.text == "2" ? KdlVersion.v2 : KdlVersion.v1;
        advance();
        skipNodeSpace();
        if (peek().kind != TokenKind.newline && peek().kind != TokenKind.eof)
            fail("expected newline after version marker");
        if (peek().kind == TokenKind.newline)
            advance();
    }

    KdlNode[] parseNodes()
    {
        // NOTE: no chunk reservation here — this also runs for every
        // children block, where a large fixed reserve would waste far more
        // memory than geometric growth ever loses to copying.
        KdlNode[] result;
        while (true)
        {
            skipLineSpace();
            Token t = peek();
            if (t.kind == TokenKind.eof || t.kind == TokenKind.rbrace)
                break;
            if (t.kind == TokenKind.slashdash)
            {
                // Comment out the following node.
                advance();
                if (peek().kind == TokenKind.eof || peek().kind == TokenKind.rbrace)
                    fail("expected a node after '/-'");
                parseNodeBody(null, true);
                continue;
            }
            KdlNode n;
            parseNodeBody(&n, false);
            result ~= n;
        }
        return result;
    }

    /// Parse one node. If `discard` is true, the parsed contents are dropped.
    /// Parse one node. If `discard` is true, the parsed contents are dropped.
    void parseNodeBody(KdlNode* node, bool discard)
    {
        KdlNode n;
        // Optional node type annotation.
        if (peek().kind == TokenKind.lparen)
            n.typeAnnotation = parseTypeAnnotation();

        skipNodeSpace();

        Token name = peek();
        if (name.kind != TokenKind.identifier && name.kind != TokenKind.string)
            fail("expected node name");
        n.name = name.text;
        n.position = locAt(name.start);
        advance();

        // Entries: props and args, separated by node-space or slashdash.
        while (true)
        {
            bool separated = skipNodeSpace();
            Token t = peek();
            if (t.kind == TokenKind.slashdash)
            {
                size_t save = i;
                advance();
                skipNodeSpace();
                if (peek().kind == TokenKind.lbrace)
                {
                    // A slashdashed children block ends the entries; let
                    // parseTrailingChildren handle it (and any that follow).
                    i = save;
                    break;
                }
                if (isValueStart(peek()))
                    parseEntry(null, true);
                else
                    fail("expected a value or children block after '/-'");
                continue;
            }
            if (isValueStart(t))
            {
                if (!separated)
                    fail("expected whitespace between tokens");
                parseEntry(discard ? null : &n, discard);
                continue;
            }
            break;
        }

        // Children.
        n.children = parseTrailingChildren(discard);

        // Node terminator: newline, comment, ';' or eof (or `}` if allowed).
        Token term = peek();
        switch (term.kind)
        {
            case TokenKind.newline:
                advance();
                break;
            case TokenKind.semicolon:
                advance();
                break;
            case TokenKind.comment:
                advance();
                if (peek().kind == TokenKind.newline)
                    advance();
                break;
            case TokenKind.eof:
                break;
            case TokenKind.rbrace:
                break;
            default:
                fail("expected node terminator");
        }

        if (!discard)
            *node = n;
    }

    KdlNode[] parseTrailingChildren(bool discard)
    {
        KdlNode[] children;
        bool haveChildren;
        while (true)
        {
            skipNodeSpace();
            Token t = peek();
            if (t.kind == TokenKind.slashdash)
            {
                advance();
                skipNodeSpace();
                if (peek().kind == TokenKind.lbrace)
                {
                    parseChildren();
                    continue;
                }
                if (isValueStart(peek()))
                {
                    parseEntry(null, true);
                    continue;
                }
                fail("expected a value or children block after '/-'");
            }
            if (t.kind == TokenKind.lbrace)
            {
                if (haveChildren)
                    fail("a node may only have one children block");
                children = parseChildren();
                haveChildren = true;
                continue;
            }
            break;
        }
        return children;
    }

    KdlNode[] parseChildren()
    {
        advance(); // '{'
        KdlNode[] nodes = parseNodes();
        skipLineSpace();
        if (peek().kind != TokenKind.rbrace)
            fail("expected '}' to close children block");
        advance();
        return nodes;
    }

    /// Parse a prop or an arg. If `node` is non-null, append to it.
    void parseEntry(KdlNode* node, bool discard)
    {
        // A leading type annotation means this is a value (arg), never a prop.
        if (peek().kind == TokenKind.lparen)
        {
            KdlValue v = parseValue();
            if (!discard && node !is null)
                node.arguments ~= v;
            return;
        }

        // A bare identifier or string may be a prop key if followed by '='.
        Token t = peek();
        if (t.kind == TokenKind.identifier || t.kind == TokenKind.string)
        {
            size_t save = i;
            advance(); // candidate key
            skipNodeSpace();
            if (peek().kind == TokenKind.equals)
            {
                string key = t.text;
                advance(); // '='
                skipNodeSpace();
                KdlValue v = parseValue();
                if (!discard && node !is null)
                {
                    KdlProperty prop;
                    prop.key = key;
                    prop.value = v;
                    prop.position = locAt(t.start);
                    node.properties ~= prop;
                }
                return;
            }
            i = save;
        }

        KdlValue v = parseValue();
        if (!discard && node !is null)
            node.arguments ~= v;
    }

    KdlValue parseValue()
    {
        KdlValue v;
        if (peek().kind == TokenKind.lparen)
            v.typeAnnotation = parseTypeAnnotation();

        skipNodeSpace();

        Token t = peek();
        switch (t.kind)
        {
            case TokenKind.identifier:
                v = KdlValue.ofString(t.text, v.typeAnnotation);
                advance();
                return v;
            case TokenKind.string:
                v = KdlValue.ofString(t.text, v.typeAnnotation);
                advance();
                return v;
            case TokenKind.number:
                if (t.isFloat)
                    v = KdlValue.ofFloat(t.decimal, v.typeAnnotation);
                else
                    v = KdlValue.ofInteger(parseIntegerLiteral(t.text), v.typeAnnotation);
                advance();
                return v;
            case TokenKind.keyword:
                switch (t.text)
                {
                    case "true":
                        v = KdlValue.ofBoolean(true, v.typeAnnotation);
                        break;
                    case "false":
                        v = KdlValue.ofBoolean(false, v.typeAnnotation);
                        break;
                    case "null":
                        v = KdlValue.ofNull(v.typeAnnotation);
                        break;
                    case "nan":
                        if (doc.kdlVersion != KdlVersion.v2)
                            fail("'#nan' is not a KDL v1 value");
                        KdlDecimal d;
                        d.special = KdlFloatSpecial.nan;
                        v = KdlValue.ofFloat(d, v.typeAnnotation);
                        break;
                    case "inf":
                        if (doc.kdlVersion != KdlVersion.v2)
                            fail("'#inf' is not a KDL v1 value");
                        KdlDecimal di;
                        di.special = KdlFloatSpecial.positiveInfinity;
                        v = KdlValue.ofFloat(di, v.typeAnnotation);
                        break;
                    case "-inf":
                        if (doc.kdlVersion != KdlVersion.v2)
                            fail("'#-inf' is not a KDL v1 value");
                        KdlDecimal dn;
                        dn.special = KdlFloatSpecial.negativeInfinity;
                        v = KdlValue.ofFloat(dn, v.typeAnnotation);
                        break;
                    default:
                        fail("unknown keyword");
                }
                advance();
                return v;
            default:
                fail("expected a value");
        }
    }

    /// `type := '(' node-space* string node-space* ')'`
    string parseTypeAnnotation()
    {
        advance(); // '('
        skipNodeSpace();
        Token t = peek();
        if (t.kind != TokenKind.identifier && t.kind != TokenKind.string)
            fail("expected type annotation");
        string ty = t.text;
        advance();
        skipNodeSpace();
        if (peek().kind != TokenKind.rparen)
            fail("expected ')' to close type annotation");
        advance();
        return ty;
    }
}

version (unittest)
{
    unittest
    {
        // v1 value mapping: bare true/false/null are keywords, inf/-inf/nan
        // are ordinary strings.
        auto doc = parseDocument("node true x=null y=inf z=-inf w=nan",
            null, KdlVersion.v1);
        auto n = doc.nodes[0];
        assert(doc.kdlVersion == KdlVersion.v1);
        assert(n.arguments[0].isBoolean && n.arguments[0].asBool() == true);
        assert(n.getProperty("y").value.isString
            && n.getProperty("y").value.asString() == "inf");
        assert(n.getProperty("z").value.asString() == "-inf");
        assert(n.getProperty("w").value.asString() == "nan");
        // The same source is invalid under v2.
        assert(KdlDocument.tryParseString("node true", null, KdlVersion.v2).isError);
    }

    unittest
    {
        // v1 raw strings parse to string values.
        auto doc = parseDocument(`msg r#"hello "world""#`, null, KdlVersion.v1);
        assert(doc.nodes[0].arguments[0].asString() == `hello "world"`);
    }

    unittest
    {
        // Marker detection.
        assert(detectVersionMarker("/- kdl-version 1\na").get == KdlVersion.v1);
        assert(detectVersionMarker("/- kdl-version 2\na").get == KdlVersion.v2);
        assert(detectVersionMarker("// lead\n/- kdl-version 1\na").get == KdlVersion.v1);
        assert(detectVersionMarker("a").isNull);
        assert(detectVersionMarker("/- kdl-version 1 extra\na").isNull);
        assert(detectVersionMarker("/- kdl-version 3\na").isNull);
        // Unlexable source: no marker, no throw from detection itself.
        assert(detectVersionMarker("a true").isNull);
    }

    unittest
    {
        // Auto: unmarked v1 doc.
        auto d1 = parseDocumentAuto("a true");
        assert(d1.kdlVersion == KdlVersion.v1);
        assert(d1.nodes[0].arguments[0].asBool() == true);
        // Auto: unmarked v2 doc.
        auto d2 = parseDocumentAuto("a #true");
        assert(d2.kdlVersion == KdlVersion.v2);
        // Auto: marked docs are forced (even against their content).
        auto d3 = parseDocumentAuto("/- kdl-version 1\na true");
        assert(d3.kdlVersion == KdlVersion.v1);
        // Garbage that fails under both versions reports the v2 (primary)
        // error. (`node ### !!!` would legitimately succeed via the v1
        // fallback because '#' is a v1 identifier character.)
        auto r = KdlDocument.tryParseStringAuto("node (@@)");
        assert(r.isError);
        assert(r.error.location.line == 0);
    }
}
