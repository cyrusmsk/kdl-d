module kdl.query.parser;

import kdl.errors : Location;
import kdl.number : parseFloatLiteral, parseIntegerLiteral;
import kdl.query.types;
import kdl.value : KdlDecimal, KdlFloatSpecial, KdlValue;
import std.array : appender;
import std.conv : to;
import std.format : format;

/**
 * Thrown when a KQL query string cannot be parsed.
 *
 * `location` points into the query string, using the same zero-based line /
 * column convention as `kdl.errors.Location`.
 */
class KqlParseException : Exception
{
    Location location;

    this(string message, Location location, string file = __FILE__,
        size_t line = __LINE__, Throwable next = null)
    {
        this.location = location;
        super(format("%s: %s", location.toString, message), file, line, next);
    }
}

/**
 * Result of a non-throwing query parse attempt.
 */
struct KqlParseResult
{
    KqlQuery query;
    KqlParseException error;

    bool isSuccess() const { return error is null; }
    bool isError() const { return error !is null; }
}

/**
 * Parse a KQL query string. Throws `KqlParseException` on error.
 */
KqlQuery parseQuery(string query)
{
    return Parser(query).parseQuery();
}

/**
 * Non-throwing variant of `parseQuery`.
 */
KqlParseResult tryParseQuery(string query)
{
    KqlParseResult r;
    try
        r.query = parseQuery(query);
    catch (KqlParseException e)
        r.error = e;
    return r;
}

private struct Parser
{
    string src;
    size_t pos;
    size_t line = 1;
    size_t column = 1;

    this(string src)
    {
        this.src = src;
        // query-str := $bom? query
        if (src.length >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF)
        {
            pos = 3;
            column = 4;
        }
    }

    bool atEnd() const { return pos >= src.length; }

    char peek() const { return atEnd ? '\0' : src[pos]; }

    char advance()
    {
        if (atEnd)
            throw error("Unexpected end of input");
        char c = src[pos++];
        if (c == '\n')
        {
            line++;
            column = 1;
        }
        else
            column++;
        return c;
    }

    bool match(string s)
    {
        if (pos + s.length > src.length || src[pos .. pos + s.length] != s)
            return false;
        foreach (char c; s)
        {
            if (c == '\n')
            {
                line++;
                column = 1;
            }
            else
                column++;
        }
        pos += s.length;
        return true;
    }

    void skipWs()
    {
        while (!atEnd)
        {
            char c = peek();
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n')
                advance();
            else
                break;
        }
    }

    KqlParseException error(string msg)
    {
        return new KqlParseException(msg, Location(null, line - 1, column - 1, pos));
    }

    static bool isDigit(char c) { return c >= '0' && c <= '9'; }

    static bool isIdentStart(char c)
    {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
            || c == '_' || c == '-' || c == '.'
            || (c & 0x80) != 0;
    }

    static bool isIdentContinue(char c)
    {
        return isIdentStart(c) || isDigit(c);
    }

    static bool isStringStart(char c)
    {
        return c == '"' || isIdentStart(c);
    }

    static bool isHexDigit(char c)
    {
        return isDigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
    }

    KqlQuery parseQuery()
    {
        KqlQuery q;
        q.selectors ~= parseSelector();
        for (;;)
        {
            skipWs();
            if (atEnd)
                break;
            if (match("||"))
            {
                skipWs();
                q.selectors ~= parseSelector();
            }
            else
                break;
        }
        skipWs();
        if (!atEnd)
            throw error("Unexpected content after query");
        return q;
    }

    KqlSelector parseSelector()
    {
        KqlSelector sel;
        sel.first = parseFilter();
        for (;;)
        {
            skipWs();
            KqlCombinator op;
            if (match(">>"))
                op = KqlCombinator.descendant;
            else if (match(">"))
                op = KqlCombinator.child;
            else if (match("++"))
                op = KqlCombinator.generalSibling;
            else if (match("+"))
                op = KqlCombinator.adjacentSibling;
            else
                break;
            sel.combinators ~= op;
            sel.rest ~= parseMatchers();
        }
        return sel;
    }

    KqlMatcherGroup parseFilter()
    {
        skipWs();
        if (match("top("))
        {
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'top('");
            KqlMatcherGroup g;
            g.isTop = true;
            return g;
        }
        return parseMatchers();
    }

    KqlMatcherGroup parseMatchers()
    {
        skipWs();
        KqlMatcherGroup g;
        if (peek() == '(')
        {
            parseTypeMatcher(g);
            skipWs();
            if (isStringStart(peek()))
            {
                g.hasName = true;
                g.name = parseString();
                skipWs();
            }
        }
        else if (isStringStart(peek()))
        {
            g.hasName = true;
            g.name = parseString();
            skipWs();
        }
        while (peek() == '[')
        {
            g.accessors ~= parseAccessorMatcher();
            skipWs();
        }
        if (!g.hasType && !g.hasName && g.accessors.length == 0)
            throw error("Expected matcher (type, name, or accessor)");
        return g;
    }

    void parseTypeMatcher(ref KqlMatcherGroup g)
    {
        if (!match("("))
            throw error("Expected '('");
        skipWs();
        if (peek() == ')')
        {
            advance(); // () matches any type annotation
            g.hasType = true;
            return;
        }
        string name = parseString();
        skipWs();
        if (!match(")"))
            throw error("Expected ')' after type matcher");
        g.hasType = true;
        g.typeAnnotation = name;
    }

    KqlAccessorMatcher parseAccessorMatcher()
    {
        if (!match("["))
            throw error("Expected '['");
        skipWs();
        KqlAccessorMatcher m;
        if (peek() == ']')
        {
            advance(); // [] matches any element
            m.isEmpty = true;
            return m;
        }
        KqlAccessor acc;
        if (!parseAccessor(acc))
            throw error("Expected accessor or ']'");
        skipWs();
        if (tryParseMatcherOperator(m))
        {
            skipWs();
            parseComparisonValue(m);
            skipWs();
            if (!match("]"))
                throw error("Expected ']' after comparison");
            m.accessor = acc;
            m.isComparison = true;
            return m;
        }
        if (!match("]"))
            throw error("Expected ']' after accessor");
        m.accessor = acc;
        return m;
    }

    bool parseAccessor(out KqlAccessor acc)
    {
        acc = KqlAccessor.init;
        if (match("val("))
        {
            skipWs();
            long index = 0;
            if (isDigit(peek()))
                index = parseIndex();
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'val('");
            acc.kind = KqlAccessorKind.val;
            acc.index = index;
            return true;
        }
        if (match("prop("))
        {
            skipWs();
            acc.name = parseString();
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'prop('");
            acc.kind = KqlAccessorKind.prop;
            return true;
        }
        if (match("name("))
        {
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'name('");
            acc.kind = KqlAccessorKind.name;
            return true;
        }
        if (match("tag("))
        {
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'tag('");
            acc.kind = KqlAccessorKind.tag;
            return true;
        }
        if (match("values("))
        {
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'values('");
            acc.kind = KqlAccessorKind.values;
            return true;
        }
        if (match("props("))
        {
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after 'props('");
            acc.kind = KqlAccessorKind.props;
            return true;
        }
        if (isStringStart(peek()))
        {
            acc.kind = KqlAccessorKind.bareProp;
            acc.name = parseString();
            return true;
        }
        return false;
    }

    long parseIndex()
    {
        auto buf = appender!string;
        while (!atEnd && (isDigit(peek()) || peek() == '_'))
        {
            if (peek() != '_')
                buf.put(advance());
            else
                advance();
        }
        if (buf.data.length == 0)
            throw error("Expected digit in index");
        return buf.data.to!long;
    }

    bool tryParseMatcherOperator(ref KqlAccessorMatcher m)
    {
        if (match(">=")) { m.op = KqlOperator.ge; return true; }
        if (match("<=")) { m.op = KqlOperator.le; return true; }
        if (match("!=")) { m.op = KqlOperator.ne; return true; }
        if (match("^=")) { m.op = KqlOperator.startsWith; return true; }
        if (match("$=")) { m.op = KqlOperator.endsWith; return true; }
        if (match("*=")) { m.op = KqlOperator.contains; return true; }
        if (match("=")) { m.op = KqlOperator.eq; return true; }
        if (match(">")) { m.op = KqlOperator.gt; return true; }
        if (match("<")) { m.op = KqlOperator.lt; return true; }
        return false;
    }

    void parseComparisonValue(ref KqlAccessorMatcher m)
    {
        if (peek() == '(')
        {
            if (!match("("))
                throw error("Expected '('");
            skipWs();
            if (peek() == ')')
                throw error("Expected a type name in comparison");
            m.typeMatcherName = parseString();
            skipWs();
            if (!match(")"))
                throw error("Expected ')' after type name");
            m.isTypeMatcher = true;
            return;
        }
        if (isStringStart(peek()))
        {
            m.value = KdlValue.ofString(parseString());
            return;
        }
        if (isDigit(peek()) || peek() == '-' || peek() == '+')
        {
            m.value = parseNumber();
            return;
        }
        if (match("#-inf"))
        {
            m.value = keywordFloat(KdlFloatSpecial.negativeInfinity);
            return;
        }
        if (match("#inf"))
        {
            m.value = keywordFloat(KdlFloatSpecial.positiveInfinity);
            return;
        }
        if (match("#nan"))
        {
            m.value = keywordFloat(KdlFloatSpecial.nan);
            return;
        }
        if (match("#true"))
        {
            m.value = KdlValue.ofBoolean(true);
            return;
        }
        if (match("#false"))
        {
            m.value = KdlValue.ofBoolean(false);
            return;
        }
        if (match("#null"))
        {
            m.value = KdlValue.ofNull();
            return;
        }
        throw error("Expected a value (string, number, type, or keyword)");
    }

    static KdlValue keywordFloat(KdlFloatSpecial s)
    {
        KdlDecimal d;
        d.special = s;
        return KdlValue.ofFloat(d);
    }

    KdlValue parseNumber()
    {
        auto buf = appender!string;
        if (peek() == '-' || peek() == '+')
            buf.put(advance());
        if (!isDigit(peek()))
            throw error("Expected digit in number");
        bool isFloat = false;
        while (!atEnd && (isDigit(peek()) || peek() == '_'))
            buf.put(advance());
        if (peek() == '.')
        {
            isFloat = true;
            buf.put(advance());
            while (!atEnd && (isDigit(peek()) || peek() == '_'))
                buf.put(advance());
        }
        if (peek() == 'e' || peek() == 'E')
        {
            isFloat = true;
            buf.put(advance());
            if (peek() == '-' || peek() == '+')
                buf.put(advance());
            if (!isDigit(peek()))
                throw error("Expected digit in exponent");
            while (!atEnd && (isDigit(peek()) || peek() == '_'))
                buf.put(advance());
        }
        string text = buf.data;
        if (isFloat)
            return KdlValue.ofFloat(parseFloatLiteral(text));
        return KdlValue.ofInteger(parseIntegerLiteral(text));
    }

    string parseString()
    {
        if (peek() == '"')
            return parseQuotedString();
        return parseIdentifier();
    }

    string parseIdentifier()
    {
        if (!isIdentStart(peek()))
            throw error("Expected identifier");
        auto buf = appender!string;
        buf.put(advance());
        while (!atEnd && isIdentContinue(peek()))
            buf.put(advance());
        return buf.data;
    }

    string parseQuotedString()
    {
        if (!match("\""))
            throw error("Expected '\"'");
        auto buf = appender!string;
        while (!atEnd && peek() != '"')
        {
            if (peek() == '\\')
            {
                advance();
                buf.put(parseEscape());
            }
            else
                buf.put(advance());
        }
        if (!match("\""))
            throw error("Unterminated string");
        return buf.data;
    }

    string parseEscape()
    {
        if (atEnd)
            throw error("Unexpected end of string escape");
        char c = advance();
        switch (c)
        {
            case 'n': return "\n";
            case 'r': return "\r";
            case 't': return "\t";
            case '\\': return "\\";
            case '"': return "\"";
            case 'b': return "\b";
            case 'f': return "\f";
            case 's': return " ";
            case 'e': return "\x1b";
            case '0': return "\x00";
            case 'a': return "\x07";
            case 'v': return "\x0b";
            case '/': return "/";
            case 'u': return parseUnicodeEscape();
            default:
                throw error("Invalid escape sequence '\\" ~ [c] ~ "'");
        }
    }

    string parseUnicodeEscape()
    {
        if (!match("{"))
            throw error("Expected '{' after \\u");
        auto hex = appender!string;
        while (!atEnd && peek() != '}')
        {
            if (!isHexDigit(peek()))
                throw error("Invalid character in unicode escape");
            hex.put(advance());
        }
        if (!match("}"))
            throw error("Unterminated unicode escape");
        if (hex.data.length < 1 || hex.data.length > 6)
            throw error("Unicode escape must have 1-6 hex digits");
        uint cp = hex.data.to!uint(16);
        if (cp >= 0xD800 && cp <= 0xDFFF)
            throw error("Unicode surrogate code points are not allowed");
        return to!string(cast(dchar) cp);
    }
}

version (unittest)
{
    unittest
    {
        // Simple selectors and their AST shape.
        auto q = parseQuery("a > b");
        assert(q.selectors.length == 1);
        auto sel = q.selectors[0];
        assert(sel.first.hasName && sel.first.name == "a");
        assert(sel.combinators.length == 1);
        assert(sel.combinators[0] == KqlCombinator.child);
        assert(sel.rest.length == 1);
        assert(sel.rest[0].hasName && sel.rest[0].name == "b");
    }

    unittest
    {
        // All combinator spellings.
        auto d = parseQuery("a >> b");
        assert(d.selectors[0].combinators[0] == KqlCombinator.descendant);
        auto s = parseQuery("a + b");
        assert(s.selectors[0].combinators[0] == KqlCombinator.adjacentSibling);
        auto g = parseQuery("a ++ b");
        assert(g.selectors[0].combinators[0] == KqlCombinator.generalSibling);
    }

    unittest
    {
        // top() and its restriction to the first position.
        auto t = parseQuery("top()");
        assert(t.selectors[0].first.isTop);
        auto c = parseQuery("top() > []");
        assert(c.selectors[0].first.isTop);
        assert(c.selectors[0].rest[0].accessors.length == 1);
        assert(c.selectors[0].rest[0].accessors[0].isEmpty);
        assert(tryParseQuery("a > top()").isError);
        assert(tryParseQuery("a >> top()").isError);
    }

    unittest
    {
        // || combines selectors.
        auto q = parseQuery("a >> b || a >> c");
        assert(q.selectors.length == 2);
        assert(q.selectors[0].combinators[0] == KqlCombinator.descendant);
        assert(q.selectors[1].combinators[0] == KqlCombinator.descendant);
    }

    unittest
    {
        // Type matchers: (foo) and ().
        auto q = parseQuery("(foo)");
        assert(q.selectors[0].first.hasType);
        assert(q.selectors[0].first.typeAnnotation == "foo");
        auto a = parseQuery("()");
        assert(a.selectors[0].first.hasType);
        assert(a.selectors[0].first.typeAnnotation.length == 0);
        auto n = parseQuery("(foo)bar");
        assert(n.selectors[0].first.typeAnnotation == "foo");
        assert(n.selectors[0].first.hasName && n.selectors[0].first.name == "bar");
    }

    unittest
    {
        // Accessors, presence and bare-property shorthand.
        auto v = parseQuery("[val()]");
        assert(v.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.val);
        assert(v.selectors[0].first.accessors[0].accessor.index == 0);
        auto vi = parseQuery("[val(1)]");
        assert(vi.selectors[0].first.accessors[0].accessor.index == 1);
        auto p = parseQuery("[prop(foo)]");
        assert(p.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.prop);
        assert(p.selectors[0].first.accessors[0].accessor.name == "foo");
        auto b = parseQuery("[foo]");
        assert(b.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.bareProp);
        assert(b.selectors[0].first.accessors[0].accessor.name == "foo");
        auto e = parseQuery("[]");
        assert(e.selectors[0].first.accessors[0].isEmpty);
    }

    unittest
    {
        // Comparisons.
        auto q = parseQuery("[val() = 1]");
        auto m = q.selectors[0].first.accessors[0];
        assert(m.isComparison && m.op == KqlOperator.eq);
        assert(m.value.isInteger());
        auto ne = parseQuery("[val() != 1]");
        assert(ne.selectors[0].first.accessors[0].op == KqlOperator.ne);
        auto gt = parseQuery("[val() >= 1.5]");
        assert(gt.selectors[0].first.accessors[0].op == KqlOperator.ge);
        assert(gt.selectors[0].first.accessors[0].value.isFloating());
        auto sw = parseQuery("[name() ^= foo]");
        assert(sw.selectors[0].first.accessors[0].op == KqlOperator.startsWith);
        auto ty = parseQuery("[val() = (foo)]");
        assert(ty.selectors[0].first.accessors[0].isTypeMatcher);
        assert(ty.selectors[0].first.accessors[0].typeMatcherName == "foo");
        auto kw = parseQuery("[val() = #true]");
        assert(kw.selectors[0].first.accessors[0].value.isBoolean());
        assert(kw.selectors[0].first.accessors[0].value.asBool() == true);
        auto inf = parseQuery("[val() = #-inf]");
        assert(inf.selectors[0].first.accessors[0].value.isFloating());
    }

    unittest
    {
        // Escapes and quoted strings.
        auto q = parseQuery("[name() = \"a b\"]");
        assert(q.selectors[0].first.accessors[0].value.asString() == "a b");
        auto esc = parseQuery("[name() = \"a\\tb\"]");
        assert(esc.selectors[0].first.accessors[0].value.asString() == "a\tb");
        auto uni = parseQuery("[name() = \"\\u{1F600}\"]");
        assert(uni.selectors[0].first.accessors[0].value.asString() == "😀");
    }

    unittest
    {
        // Invalid inputs.
        assert(tryParseQuery("a > ").isError);
        assert(tryParseQuery("a ||").isError);
        assert(tryParseQuery("[val() = ]").isError);
        assert(tryParseQuery("a[val() = 1").isError);
        assert(tryParseQuery("a b").isError); // two names, no operator
        assert(tryParseQuery("").isError);
        assert(tryParseQuery("[val() = 1x]").isError);
        assert(tryParseQuery("#true").isError); // bare keyword is not a matcher
    }

    unittest
    {
        // Consecutive or missing-operand operators (KdlSharp exception tests).
        foreach (s; ["a > ", "a >>", "a +", "a ++", ">>>", ">>>>"])
            assert(tryParseQuery(s).isError, s);

        // Malformed accessors.
        foreach (s; ["[val(abc)]", "[val(1.5)]", "[prop()]", "[val()1]",
                "[val() 1]", "[tag(blah)]", "[other()]", "[top()]"])
            assert(tryParseQuery(s).isError, s);

        // Unterminated delimiters.
        foreach (s; ["[val()", "[prop(foo)", "[name()", "(", "(foo", "top(",
                "\"unterminated", "[val() = \"unterminated]"])
            assert(tryParseQuery(s).isError, s);

        // Bad escapes.
        foreach (s; ["\"\\q\"", "\"\\x\""])
            assert(tryParseQuery(s).isError, s);

        // Content / ordering violations.
        foreach (s; ["a > b extra", "package garbage", "a\nb", ",", ")", "]",
                " scope(", "()(type)", "(type)()", "name(type)", "[]name",
                "[name() >=]", "[name() <=]"])
            assert(tryParseQuery(s).isError, s);

        // Whitespace around operators is optional (lenient relaxation of
        // q-ws+); these all parse.
        foreach (s; ["[val() = 1]", "[val()=1]", "a>b", "a >b", "a> b"])
            assert(tryParseQuery(s).isSuccess, s);
    }

    unittest
    {
        // Key error messages (positioned asserts are not needed, but the
        // reported reason should be helpful).
        import std.algorithm.searching : canFind;

        bool errWith(string s, string frag)
        {
            auto r = tryParseQuery(s);
            return r.isError && r.error.msg.canFind(frag);
        }

        assert(errWith("[val(abc)]", "Expected ')' after 'val('"));
        assert(errWith("[prop()]", "Expected identifier"));
        assert(errWith("(foo", "Expected ')' after type matcher"));
        assert(errWith("top(", "Expected ')' after 'top('"));
        assert(errWith("\"unterminated", "Unterminated string"));
        assert(errWith("\"\\q\"", "Invalid escape sequence"));
        assert(errWith("a > b extra", "Unexpected content after query"));
        assert(errWith("[name() >=]", "Expected a value"));
    }

    unittest
    {
        // Accessor kinds: name()/tag()/values()/props().
        auto name = parseQuery("[name()]");
        assert(name.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.name);
        auto tag = parseQuery("[tag()]");
        assert(tag.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.tag);
        auto values = parseQuery("[values()]");
        assert(values.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.values);
        auto props = parseQuery("[props()]");
        assert(props.selectors[0].first.accessors[0].accessor.kind == KqlAccessorKind.props);

        // String operators map to startsWith/endsWith/contains.
        assert(parseQuery("[name() ^= foo]").selectors[0].first.accessors[0].op == KqlOperator.startsWith);
        assert(parseQuery("[name() $= foo]").selectors[0].first.accessors[0].op == KqlOperator.endsWith);
        assert(parseQuery("[name() *= foo]").selectors[0].first.accessors[0].op == KqlOperator.contains);
    }
}
