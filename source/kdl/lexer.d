module kdl.lexer;

import std.array : appender, Appender;
import std.conv : to;
import std.string : startsWith, indexOf;
import std.utf : decode, encode, toUTF8;
import kdl.errors;
import kdl.identifier;
import kdl.number : parseFloatLiteral;
import kdl.value : KdlDecimal;

/// The kind of a lexical token.
enum TokenKind
{
    eof,
    newline,
    whitespace, /// Unicode space characters and multi-line comments.
    escline, /// A `\` line continuation.
    comment, /// A `//` single-line comment (without its trailing newline).
    slashdash, /// A `/-` comment, including its consumed trailing whitespace.
    identifier, /// A bare identifier string.
    keyword, /// `#true`, `#false`, `#null`, `#inf`, `#-inf`, `#nan`.
    number,
    string, /// A quoted, raw, multi-line, or raw multi-line string value.
    lbrace,
    rbrace,
    lparen,
    rparen,
    equals,
    semicolon,
}

/// A lexical token. `text` holds the raw text for identifiers and numbers, and
/// the decoded value for strings. Number tokens carry `decimal`/`isFloat`.
struct Token
{
    TokenKind kind;
    size_t start;
    size_t end;
    string text;
    KdlDecimal decimal;
    bool isFloat;
    Location location;
}

/**
 * Lex the whole document into a token stream (including whitespace and
 * comment tokens, which the parser needs for the grammar).
 */
Token[] lex(string src, string filename = null)
{
    Lexer l = Lexer(src, filename);
    Token[] result;
    while (true)
    {
        Token t = l.nextToken();
        result ~= t;
        if (t.kind == TokenKind.eof)
            break;
    }
    return result;
}

private struct Lexer
{
    string src;
    string filename;
    size_t pos;
    size_t[] lineStarts;

    this(string s, string f)
    {
        src = s;
        filename = f;
        lineStarts = [size_t(0)];
        foreach (idx, char c; s)
            if (c == '\n')
                lineStarts ~= idx + 1;
    }

    noreturn throwError(string msg)
    {
        throw new KdlParseException(locationAt(pos), msg);
    }

    Location locationAt(size_t offset)
    {
        // Binary search for the line containing `offset`.
        size_t lo = 0, hi = lineStarts.length - 1;
        while (lo < hi)
        {
            size_t mid = (lo + hi + 1) / 2;
            if (lineStarts[mid] <= offset)
                lo = mid;
            else
                hi = mid - 1;
        }
        Location loc;
        loc.filename = filename;
        loc.line = lo;
        loc.column = offset - lineStarts[lo];
        loc.offset = offset;
        return loc;
    }

    bool atEnd() { return pos >= src.length; }

    char peek() { return pos < src.length ? src[pos] : '\0'; }

    /// Peek a byte `n` bytes ahead, or `\0` at EOF.
    char peekAt(size_t n)
    {
        return pos + n < src.length ? src[pos + n] : '\0';
    }

    bool at3(string three) { return pos + 3 <= src.length && src[pos .. pos + 3] == three; }

    dchar peekDchar()
    {
        size_t i = pos;
        return decode(src, i);
    }

    Token nextToken()
    {
        Token t;
        t.start = pos;
        t.location = locationAt(pos);
        if (atEnd())
        {
            t.kind = TokenKind.eof;
            t.end = pos;
            return t;
        }
        char c = peek();
        switch (c)
        {
            case '\n':
                advance();
                t.kind = TokenKind.newline;
                t.end = pos;
                return t;
            case '\r':
                advance();
                if (peek() == '\n')
                    advance();
                t.kind = TokenKind.newline;
                t.end = pos;
                return t;
            case ' ', '\t':
                whitespaceToken(t);
                return t;
            case '/':
                if (peekAt(1) == '/')
                    commentToken(t);
                else if (peekAt(1) == '*')
                    whitespaceToken(t);
                else if (peekAt(1) == '-')
                    slashdashToken(t);
                else
                    throwError("unexpected character '/'");
                return t;
            case '\\':
                esclineToken(t);
                return t;
            case '"':
                stringToken(t);
                return t;
            case '#':
                hashToken(t);
                return t;
            case '{':
                advance();
                t.kind = TokenKind.lbrace;
                t.end = pos;
                return t;
            case '}':
                advance();
                t.kind = TokenKind.rbrace;
                t.end = pos;
                return t;
            case '(':
                advance();
                t.kind = TokenKind.lparen;
                t.end = pos;
                return t;
            case ')':
                advance();
                t.kind = TokenKind.rparen;
                t.end = pos;
                return t;
            case '=':
                advance();
                t.kind = TokenKind.equals;
                t.end = pos;
                return t;
            case ';':
                advance();
                t.kind = TokenKind.semicolon;
                t.end = pos;
                return t;
            case '+', '-', '.':
                signOrDotToken(t);
                return t;
            default:
                if (c >= '0' && c <= '9')
                {
                    numberToken(t);
                    return t;
                }
                if (c >= 0x80)
                {
                    dchar d = peekDchar();
                    if (d == 0xFEFF && pos == 0)
                    {
                        consumeDchar();
                        t.kind = TokenKind.whitespace;
                        t.end = pos;
                        return t;
                    }
                    if (isNewlineChar(d))
                    {
                        consumeDchar();
                        t.kind = TokenKind.newline;
                        t.end = pos;
                        return t;
                    }
                    if (isWhitespaceChar(d))
                    {
                        whitespaceToken(t);
                        return t;
                    }
                    if (isDisallowedLiteral(d))
                        throwError("disallowed literal code point");
                    identifierToken(t);
                    return t;
                }
                dchar dc = c;
                if (isNewlineChar(dc))
                {
                    advance();
                    t.kind = TokenKind.newline;
                    t.end = pos;
                    return t;
                }
                if (isWhitespaceChar(dc))
                {
                    whitespaceToken(t);
                    return t;
                }
                if (isAsciiIdentChar(c))
                {
                    identifierToken(t);
                    return t;
                }
                throwError("unexpected character");
        }
    }

    void advance() { pos++; }

    void consumeDchar()
    {
        size_t i = pos;
        decode(src, i);
        pos = i;
    }

    /// Consume a run of unicode whitespace and nested multi-line comments.
    void whitespaceToken(ref Token t)
    {
        while (!atEnd())
        {
            char c = peek();
            if (c == ' ')
            {
                advance();
                continue;
            }
            if (c == '\t')
            {
                advance();
                continue;
            }
            if (c >= 0x80)
            {
                dchar d = peekDchar();
                if (isWhitespaceChar(d))
                {
                    consumeDchar();
                    continue;
                }
            }
            if (c == '/' && peekAt(1) == '*')
            {
                consumeMultiLineComment();
                continue;
            }
            break;
        }
        if (pos == t.start)
            throwError("internal: whitespace token with no content");
        t.kind = TokenKind.whitespace;
        t.end = pos;
    }

    /// Consume a `/* ... */` comment, supporting nesting.
    void consumeMultiLineComment()
    {
        int depth = 0;
        while (true)
        {
            if (atEnd())
                throwError("unterminated multi-line comment");
            if (peek() == '/' && peekAt(1) == '*')
            {
                advance();
                advance();
                depth++;
            }
            else if (peek() == '*' && peekAt(1) == '/')
            {
                advance();
                advance();
                depth--;
                if (depth == 0)
                    return;
            }
            else
            {
                consumeAnyChar();
            }
        }
    }

    void consumeAnyChar()
    {
        if (peek() >= 0x80)
            consumeDchar();
        else
            advance();
    }

    void commentToken(ref Token t)
    {
        advance(); // /
        advance(); // /
        while (!atEnd() && !isNewlineByte(peek()))
            consumeAnyChar();
        t.kind = TokenKind.comment;
        t.end = pos;
    }

    bool isNewlineByte(char c)
    {
        if (c == '\n' || c == '\r')
            return true;
        if (c >= 0x80)
        {
            dchar d = peekDchar();
            return isNewlineChar(d);
        }
        return false;
    }

    /// Consume `/-` and all trailing line-space (whitespace, escline, newlines,
    /// single-line comments).
    void slashdashToken(ref Token t)
    {
        advance(); // /
        advance(); // -
        while (true)
        {
            char c = atEnd() ? '\0' : peek();
            if (c == ' ' || c == '\t')
            {
                advance();
                continue;
            }
            if (c == '/' && peekAt(1) == '*')
            {
                consumeMultiLineComment();
                continue;
            }
            if (c == '\\')
            {
                consumeEscline();
                continue;
            }
            if (c == '/' && peekAt(1) == '/')
            {
                commentToken(t); // consumes to end of line
                continue;
            }
            if (isNewlineByte(c))
            {
                consumeNewline();
                continue;
            }
            if (c >= 0x80 && isWhitespaceChar(peekDchar()))
            {
                consumeDchar();
                continue;
            }
            break;
        }
        t.kind = TokenKind.slashdash;
        t.end = pos;
    }

    void consumeNewline()
    {
        if (peek() == '\r')
        {
            advance();
            if (peek() == '\n')
                advance();
            return;
        }
        if (peek() == '\n')
        {
            advance();
            return;
        }
        consumeDchar();
    }

    /// Consume an escline: `\` ws* (single-line-comment | newline | eof).
    void esclineToken(ref Token t)
    {
        advance(); // backslash
        while (!atEnd())
        {
            char c = peek();
            if (c == ' ' || c == '\t')
            {
                advance();
                continue;
            }
            if (c == '/' && peekAt(1) == '*')
            {
                consumeMultiLineComment();
                continue;
            }
            if (c >= 0x80 && isWhitespaceChar(peekDchar()))
            {
                consumeDchar();
                continue;
            }
            break;
        }
        if (atEnd())
        {
            t.kind = TokenKind.escline;
            t.end = pos;
            return;
        }
        if (peek() == '/' && peekAt(1) == '/')
        {
            commentToken(t);
            t.kind = TokenKind.escline;
            t.end = pos;
            return;
        }
        if (isNewlineByte(peek()))
        {
            consumeNewline();
            t.kind = TokenKind.escline;
            t.end = pos;
            return;
        }
        throwError("invalid line continuation: expected whitespace or newline after '\\'");
    }

    void consumeEscline()
    {
        Token dummy;
        dummy.start = pos;
        esclineToken(dummy);
        pos = dummy.end;
    }

    // ---- Strings ----

    void stringToken(ref Token t)
    {
        if (at3("\"\"\""))
            multiLineQuotedString(t);
        else
            singleLineQuotedString(t);
    }

    void singleLineQuotedString(ref Token t)
    {
        advance(); // opening quote
        Appender!(dchar[]) value = appender!(dchar[]);
        while (true)
        {
            if (atEnd())
                throwError("unterminated string");
            char c = peek();
            if (c == '"')
            {
                advance();
                break;
            }
            if (c == '\\')
            {
                advance();
                if (atEnd())
                    throwError("unterminated string escape");
                if (peek() == ' ' || peek() == '\t' || isNewlineByte(peek()))
                    consumeEscapedWhitespace();
                else
                    appendEscape(value);
                continue;
            }
            if (isNewlineByte(c))
                throwError("newline in single-line string; use a multi-line string");
            if (c >= 0x80)
            {
                dchar d = peekDchar();
                if (isDisallowedLiteral(d))
                    throwError("disallowed literal code point in string");
                value.put(d);
                consumeDchar();
            }
            else
            {
                if (isDisallowedLiteral(c))
                    throwError("disallowed literal code point in string");
                value.put(c);
                advance();
            }
        }
        t.kind = TokenKind.string;
        t.text = toUTF8(value.data);
        t.end = pos;
    }

    /// Consume a `\` escaped-whitespace sequence: the `\` and all following
    /// literal whitespace (including newlines).
    void consumeEscapedWhitespace()
    {
        while (!atEnd())
        {
            char c = peek();
            if (c == ' ' || c == '\t')
            {
                advance();
                continue;
            }
            if (c == '/' && peekAt(1) == '*')
            {
                consumeMultiLineComment();
                continue;
            }
            if (c >= 0x80 && isWhitespaceChar(peekDchar()))
            {
                consumeDchar();
                continue;
            }
            if (isNewlineByte(c))
            {
                consumeNewline();
                continue;
            }
            break;
        }
    }

    void appendEscape(ref Appender!(dchar[]) value)
    {
        char c = peek();
        switch (c)
        {
            case 'n':
                value.put('\n');
                advance();
                return;
            case 'r':
                value.put('\r');
                advance();
                return;
            case 't':
                value.put('\t');
                advance();
                return;
            case 'b':
                value.put('\b');
                advance();
                return;
            case 'f':
                value.put('\f');
                advance();
                return;
            case 's':
                value.put(' ');
                advance();
                return;
            case '\\':
                value.put('\\');
                advance();
                return;
            case '"':
                value.put('"');
                advance();
                return;
            case 'u':
                unicodeEscape(value);
                return;
            default:
                throwError("invalid escape sequence");
        }
    }

    void unicodeEscape(ref Appender!(dchar[]) value)
    {
        // consume 'u'
        advance();
        if (atEnd() || peek() != '{')
            throwError("invalid unicode escape: expected '{'");
        advance();
        size_t hexLen = 0;
        uint code = 0;
        while (!atEnd())
        {
            char c = peek();
            int d = hexDigit(c);
            if (d < 0)
                break;
            if (hexLen >= 6)
                throwError("invalid unicode escape: too many hex digits");
            code = code * 16 + d;
            hexLen++;
            advance();
        }
        if (hexLen == 0)
            throwError("invalid unicode escape: no hex digits");
        if (atEnd() || peek() != '}')
            throwError("invalid unicode escape: expected '}'");
        advance();
        if (code >= 0xD800 && code <= 0xDFFF || code > 0x10FFFF)
            throwError("invalid unicode escape: not a Unicode scalar value");
        value.put(to!dchar(code));
    }

    int hexDigit(char c)
    {
        if (c >= '0' && c <= '9')
            return c - '0';
        if (c >= 'a' && c <= 'f')
            return c - 'a' + 10;
        if (c >= 'A' && c <= 'F')
            return c - 'A' + 10;
        return -1;
    }

    void multiLineQuotedString(ref Token t)
    {
        advance();
        advance();
        advance(); // """
        if (atEnd() || !isNewlineByte(peek()))
            throwError("multi-line string opening quotes must be immediately followed by a newline");
        consumeNewline();

        struct MLine
        {
            string prefix;
            string content;
        }
        MLine[] lines;
        string closePrefix;

        outer:
        while (true)
        {
            Appender!(dchar[]) prefix = appender!(dchar[]);
            // Read the leading literal whitespace, resolving ws-escapes.
            readLinePrefix(prefix);
            if (at3("\"\"\""))
            {
                closePrefix = toUTF8(prefix.data);
                advance();
                advance();
                advance();
                break;
            }
            Appender!(dchar[]) content = appender!(dchar[]);
            while (true)
            {
                if (atEnd())
                    throwError("unterminated multi-line string");
                char c = peek();
                if (c == '\\')
                {
                    advance();
                    if (atEnd())
                        throwError("unterminated multi-line string");
                    if (peek() == ' ' || peek() == '\t' || isNewlineByte(peek()))
                    {
                        consumeEscapedWhitespace();
                        continue;
                    }
                    // A non-whitespace escape: keep it raw as a unit so the
                    // escaped char (e.g. `"`) can't be mistaken for the closing
                    // quotes. Resolved later by `resolveStringEscapes`.
                    content.put('\\');
                    content.put(peek());
                    advance();
                    continue;
                }
                if (c == '"' && peekAt(1) == '"' && peekAt(2) == '"')
                {
                    if (content.data.length > 0)
                        throwError("closing quotes must be on a whitespace-only line");
                    closePrefix = toUTF8(prefix.data);
                    advance();
                    advance();
                    advance();
                    break outer;
                }
                if (isNewlineByte(c))
                {
                    consumeNewline();
                    MLine l;
                    l.prefix = toUTF8(prefix.data);
                    l.content = toUTF8(content.data);
                    lines ~= l;
                    continue outer;
                }
                if (c >= 0x80)
                {
                    dchar d = peekDchar();
                    if (isDisallowedLiteral(d))
                        throwError("disallowed literal code point in string");
                    content.put(d);
                    consumeDchar();
                }
                else
                {
                    if (isDisallowedLiteral(c))
                        throwError("disallowed literal code point in string");
                    content.put(c);
                    advance();
                }
            }
        }

        // Dedent: strip `closePrefix` from every content-bearing line, then
        // resolve the remaining escapes.
        Appender!string body = appender!string;
        foreach (i, ref line; lines)
        {
            if (i > 0)
                body.put('\n');
            if (line.content.length == 0)
                continue;
            if (!line.prefix.startsWith(closePrefix))
                throwError("multi-line string line indentation does not match the closing line");
            body.put(line.prefix[closePrefix.length .. $]);
            body.put(line.content);
        }
        t.kind = TokenKind.string;
        t.text = resolveStringEscapes(body.data);
        t.end = pos;
    }

    /// Read the leading literal whitespace of a logical line, resolving
    /// (discarding) `\`-whitespace escapes. Writes literal whitespace into
    /// `prefix`. If a ws-escape consumes a newline, the prefix is finished:
    /// whatever follows belongs to the body.
    void readLinePrefix(ref Appender!(dchar[]) prefix)
    {
        while (!atEnd())
        {
            char c = peek();
            if (c == ' ')
            {
                prefix.put(' ');
                advance();
                continue;
            }
            if (c == '\t')
            {
                prefix.put('\t');
                advance();
                continue;
            }
            if (c >= 0x80 && isWhitespaceChar(peekDchar()))
            {
                prefix.put(peekDchar());
                consumeDchar();
                continue;
            }
            if (c == '\\')
            {
                advance();
                if (!atEnd() && (peek() == ' ' || peek() == '\t' || isNewlineByte(peek())))
                {
                    bool eatsNewline = wsRunContainsNewline();
                    consumeEscapedWhitespace();
                    if (eatsNewline)
                        return;
                    continue;
                }
                // A non-whitespace escape is content, not prefix.
                pos--;
                break;
            }
            break;
        }
    }

    /// True if the whitespace run starting at `pos` contains a newline before
    /// any non-whitespace character.
    bool wsRunContainsNewline()
    {
        size_t i = pos;
        while (i < src.length)
        {
            char c = src[i];
            if (c == ' ' || c == '\t')
            {
                i++;
                continue;
            }
            if (c >= 0x80)
            {
                size_t j = i;
                dchar d = decode(src, j);
                if (isWhitespaceChar(d))
                {
                    i = j;
                    continue;
                }
                if (isNewlineChar(d))
                    return true;
                return false;
            }
            if (isNewlineChar(cast(dchar)c))
                return true;
            return false;
        }
        return false;
    }

    /// Resolve the non-whitespace escapes that were preserved raw during
    /// multi-line scanning.
    string resolveStringEscapes(string s)
    {
        if (s.indexOf('\\') == -1)
            return s;
        Appender!(dchar[]) result = appender!(dchar[]);
        size_t i = 0;
        while (i < s.length)
        {
            char c = s[i];
            if (c != '\\')
            {
                result.put(c);
                i++;
                continue;
            }
            // The stored raw body only contains `\` for non-ws escapes.
            i++;
            if (i >= s.length)
                throwError("unterminated escape in multi-line string");
            char e = s[i];
            switch (e)
            {
                case 'n': result.put('\n'); i++; break;
                case 'r': result.put('\r'); i++; break;
                case 't': result.put('\t'); i++; break;
                case 'b': result.put('\b'); i++; break;
                case 'f': result.put('\f'); i++; break;
                case 's': result.put(' '); i++; break;
                case '\\': result.put('\\'); i++; break;
                case '"': result.put('"'); i++; break;
                case 'u':
                    // \u{...}
                    if (i + 1 >= s.length || s[i + 1] != '{')
                        throwError("invalid unicode escape in multi-line string");
                    i += 2;
                    size_t hexLen = 0;
                    uint code = 0;
                    while (i < s.length && s[i] != '}')
                    {
                        int d = hexDigit(s[i]);
                        if (d < 0)
                            throwError("invalid unicode escape in multi-line string");
                        if (hexLen >= 6)
                            throwError("invalid unicode escape: too many hex digits");
                        code = code * 16 + d;
                        hexLen++;
                        i++;
                    }
                    if (i >= s.length)
                        throwError("invalid unicode escape in multi-line string");
                    i++; // }
                    if (code >= 0xD800 && code <= 0xDFFF || code > 0x10FFFF)
                        throwError("invalid unicode escape: not a Unicode scalar value");
                    result.put(cast(dchar)code);
                    break;
                default:
                    throwError("invalid escape sequence");
            }
        }
        return toUTF8(result.data);
    }

    // ---- Raw strings ----

    void hashToken(ref Token t)
    {
        size_t hashes = 0;
        while (pos + hashes < src.length && src[pos + hashes] == '#')
            hashes++;
        if (pos + hashes >= src.length)
            throwError("unterminated raw string");
        if (src[pos + hashes] == '"')
        {
            pos += hashes;
            if (at3("\"\"\""))
                multiLineRawString(t, hashes);
            else
                singleLineRawString(t, hashes);
            return;
        }
        if (hashes == 1)
        {
            // Keyword.
            static const string[] words = ["true", "false", "null", "nan", "inf", "-inf"];
            foreach (w; words)
            {
                if (src.length - pos >= w.length + 1 && src[pos + 1 .. pos + 1 + w.length] == w)
                {
                    t.kind = TokenKind.keyword;
                    t.text = w;
                    pos += 1 + w.length;
                    t.end = pos;
                    return;
                }
            }
        }
        throwError("unexpected '#'");
    }

    void singleLineRawString(ref Token t, size_t hashes)
    {
        advance(); // opening quote
        Appender!(dchar[]) value = appender!(dchar[]);
        while (true)
        {
            if (atEnd())
                throwError("unterminated raw string");
            char c = peek();
            if (isNewlineByte(c))
                throwError("newline in single-line raw string; use a multi-line raw string");
            if (c == '"')
            {
                bool isClose = true;
                for (size_t k = 0; k < hashes; k++)
                    if (peekAt(1 + k) != '#')
                        isClose = false;
                if (isClose)
                {
                    advance();
                    pos += hashes;
                    break;
                }
            }
            if (c >= 0x80)
            {
                dchar d = peekDchar();
                if (isDisallowedLiteral(d))
                    throwError("disallowed literal code point in raw string");
                value.put(d);
                consumeDchar();
            }
            else
            {
                if (isDisallowedLiteral(c))
                    throwError("disallowed literal code point in raw string");
                value.put(c);
                advance();
            }
        }
        t.kind = TokenKind.string;
        t.text = toUTF8(value.data);
        t.end = pos;
    }

    void multiLineRawString(ref Token t, size_t hashes)
    {
        advance();
        advance();
        advance(); // """
        if (atEnd() || !isNewlineByte(peek()))
            throwError("multi-line raw string opening quotes must be immediately followed by a newline");
        consumeNewline();

        struct MLine
        {
            string prefix;
            string content;
        }
        MLine[] lines;
        string closePrefix;

        outer:
        while (true)
        {
            Appender!(dchar[]) prefix = appender!(dchar[]);
            while (!atEnd())
            {
                char c = peek();
                if (c == ' ')
                {
                    prefix.put(' ');
                    advance();
                    continue;
                }
                if (c == '\t')
                {
                    prefix.put('\t');
                    advance();
                    continue;
                }
                if (c >= 0x80)
                {
                    dchar d = peekDchar();
                    if (isWhitespaceChar(d))
                    {
                        prefix.put(d);
                        consumeDchar();
                        continue;
                    }
                }
                break;
            }
            if (at3("\"\"\"") && hashesMatch(hashes))
            {
                closePrefix = toUTF8(prefix.data);
                advance();
                advance();
                advance();
                pos += hashes;
                break;
            }
            Appender!(dchar[]) content = appender!(dchar[]);
            while (true)
            {
                if (atEnd())
                    throwError("unterminated multi-line raw string");
                char c = peek();
                if (c == '"' && peekAt(1) == '"' && peekAt(2) == '"' && hashesMatch(hashes))
                {
                    if (content.data.length > 0)
                        throwError("closing quotes must be on a whitespace-only line");
                    closePrefix = toUTF8(prefix.data);
                    advance();
                    advance();
                    advance();
                    pos += hashes;
                    break outer;
                }
                if (isNewlineByte(c))
                {
                    consumeNewline();
                    MLine l;
                    l.prefix = toUTF8(prefix.data);
                    l.content = toUTF8(content.data);
                    lines ~= l;
                    continue outer;
                }
                if (c >= 0x80)
                {
                    dchar d = peekDchar();
                    if (isDisallowedLiteral(d))
                        throwError("disallowed literal code point in raw string");
                    content.put(d);
                    consumeDchar();
                }
                else
                {
                    if (isDisallowedLiteral(c))
                        throwError("disallowed literal code point in raw string");
                    content.put(c);
                    advance();
                }
            }
        }

        Appender!string body = appender!string;
        foreach (i, ref line; lines)
        {
            if (i > 0)
                body.put('\n');
            if (line.content.length == 0)
                continue;
            if (!line.prefix.startsWith(closePrefix))
                throwError("multi-line raw string line indentation does not match the closing line");
            body.put(line.prefix[closePrefix.length .. $]);
            body.put(line.content);
        }
        t.kind = TokenKind.string;
        t.text = body.data;
        t.end = pos;
    }

    bool hashesMatch(size_t hashes)
    {
        for (size_t k = 0; k < hashes; k++)
            if (peekAt(3 + k) != '#')
                return false;
        return true;
    }

    // ---- Numbers and identifiers ----

    void numberToken(ref Token t)
    {
        // Optional sign.
        if (peek() == '+' || peek() == '-')
            advance();
        bool isFloat = false;
        if (peek() == '0' && (peekAt(1) == 'x' || peekAt(1) == 'X'
            || peekAt(1) == 'o' || peekAt(1) == 'O' || peekAt(1) == 'b' || peekAt(1) == 'B'))
        {
            advance();
            advance();
            char p = src[pos - 1];
            bool delegate(char) valid;
            if (p == 'x' || p == 'X')
                valid = (char c) => hexDigit(c) >= 0;
            else if (p == 'o' || p == 'O')
                valid = (char c) => c >= '0' && c <= '7';
            else
                valid = (char c) => c == '0' || c == '1';
            if (atEnd() || !valid(peek()))
                throwError("invalid number: missing digits");
            advance();
            while (!atEnd())
            {
                char c = peek();
                if (c == '_' || valid(c))
                    advance();
                else
                    break;
            }
        }
        else
        {
            if (atEnd() || !(peek() >= '0' && peek() <= '9'))
                throwError("invalid number: missing digits");
            advance();
            while (!atEnd() && (peek() == '_' || peek() >= '0' && peek() <= '9'))
                advance();
            if (peek() == '.')
            {
                advance();
                if (atEnd() || !(peek() >= '0' && peek() <= '9'))
                    throwError("invalid float: missing fraction digits");
                advance();
                while (!atEnd() && (peek() == '_' || peek() >= '0' && peek() <= '9'))
                    advance();
                isFloat = true;
            }
            if (peek() == 'e' || peek() == 'E')
            {
                advance();
                if (peek() == '+' || peek() == '-')
                    advance();
                if (atEnd() || !(peek() >= '0' && peek() <= '9'))
                    throwError("invalid float: missing exponent digits");
                advance();
                while (!atEnd() && (peek() == '_' || peek() >= '0' && peek() <= '9'))
                    advance();
                isFloat = true;
            }
        }
        t.kind = TokenKind.number;
        t.text = src[t.start .. pos];
        t.isFloat = isFloat;
        if (isFloat)
            t.decimal = parseFloatLiteral(t.text);
        t.end = pos;
    }

    void signOrDotToken(ref Token t)
    {
        if (peek() == '+' || peek() == '-')
        {
            char sign = peek();
            if (pos + 1 < src.length)
            {
                char nxt = src[pos + 1];
                if (nxt >= '0' && nxt <= '9')
                {
                    numberToken(t);
                    return;
                }
                if (nxt == '.')
                {
                    advance(); // sign
                    advance(); // dot
                    if (!atEnd())
                    {
                        dchar d = peekDchar();
                        if (isDigit(d))
                            throwError("invalid identifier: digit after '.'");
                        if (!isIdentifierChar(d))
                            throwError("invalid identifier");
                    }
                    while (!atEnd())
                    {
                        dchar d = peekDchar();
                        if (!isIdentifierChar(d))
                            break;
                        consumeDchar();
                    }
                    t.kind = TokenKind.identifier;
                    t.text = src[t.start .. pos];
                    t.end = pos;
                    return;
                }
                if (isIdentifierChar(to!dchar(nxt)) && !isDigit(to!dchar(nxt)))
                {
                    advance(); // sign
                    consumeIdentChars();
                    t.kind = TokenKind.identifier;
                    t.text = src[t.start .. pos];
                    checkKeywords(t);
                    t.end = pos;
                    return;
                }
            }
            // Lone sign.
            advance();
            t.kind = TokenKind.identifier;
            t.text = sign == '-' ? "-" : "+";
            t.end = pos;
            return;
        }
        // '.'
        advance();
        if (!atEnd() && isDigit(peekDchar()))
            throwError("invalid identifier: digit after '.'");
        while (!atEnd())
        {
            dchar d = peekDchar();
            if (!isIdentifierChar(d))
                break;
            consumeDchar();
        }
        t.kind = TokenKind.identifier;
        t.text = src[t.start .. pos];
        t.end = pos;
    }

    void identifierToken(ref Token t)
    {
        consumeIdentChars();
        t.kind = TokenKind.identifier;
        t.text = src[t.start .. pos];
        checkKeywords(t);
        t.end = pos;
    }

    void checkKeywords(ref Token t)
    {
        switch (t.text)
        {
            case "true", "false", "null", "inf", "-inf", "nan":
                throwError("reserved keyword cannot be used as a bare identifier; use '" ~ t.text ~ "' or quote it");
            default:
                break;
        }
    }

    void consumeIdentChars()
    {
        while (!atEnd())
        {
            char c = peek();
            if (c >= 0x80)
            {
                dchar d = peekDchar();
                if (!isIdentifierChar(d))
                    break;
                consumeDchar();
            }
            else
            {
                if (!isAsciiIdentChar(c))
                    break;
                advance();
            }
        }
    }

    static bool isAsciiIdentChar(char c)
    {
        if (c < 0x21 || c == 0x7F)
            return false;
        switch (c)
        {
            case '\\', '/', '(', ')', '{', '}', '[', ']', '"', '#', ';', '=':
                return false;
            default:
                return !isWhitespaceChar(to!dchar(c)) && !isNewlineChar(to!dchar(c));
        }
    }
}

/// True if `c` is a disallowed literal code point.
bool isDisallowedLiteral(dchar c)
{
    if (c <= 0x08)
        return true;
    if (c >= 0x0E && c <= 0x1F)
        return true;
    if (c == 0x7F)
        return true;
    if (c >= 0xD800 && c <= 0xDFFF)
        return true;
    if (c >= 0x200E && c <= 0x200F || c >= 0x202A && c <= 0x202E
        || c >= 0x2066 && c <= 0x2069)
        return true;
    if (c == 0xFEFF)
        return true;
    return false;
}
