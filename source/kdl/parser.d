module kdl.parser;

import std.bigint : BigInt;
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
 * Parse a KDL v2 source string into a `KdlDocument`.
 *
 * Throws `KdlParseException` on any lexical or syntax error. A leading UTF-8
 * byte-order mark is ignored.
 */
KdlDocument parseDocument(string src, string filename = null)
{
    if (src.length >= 3 && src[0] == '\xEF' && src[1] == '\xBB' && src[2] == '\xBF')
        src = src[3 .. $];
    Parser p;
    p.tokens = lex(src, filename);
    p.i = 0;
    p.doc.filename = filename;

    if (p.peek().kind == TokenKind.slashdash)
        p.tryVersionMarker();

    p.doc.nodes = p.parseNodes();
    if (p.peek().kind != TokenKind.eof)
        p.fail("expected end of document");
    return p.doc;
}

private struct Parser
{
    Token[] tokens;
    size_t i;
    KdlDocument doc;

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
        throw new KdlParseException(peek().location, msg);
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
        n.position = name.location;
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
                    prop.position = t.location;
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
                        KdlDecimal d;
                        d.special = KdlFloatSpecial.nan;
                        v = KdlValue.ofFloat(d, v.typeAnnotation);
                        break;
                    case "inf":
                        KdlDecimal di;
                        di.special = KdlFloatSpecial.positiveInfinity;
                        v = KdlValue.ofFloat(di, v.typeAnnotation);
                        break;
                    case "-inf":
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
