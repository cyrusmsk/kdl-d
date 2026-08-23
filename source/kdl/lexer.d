module kdl.lexer;

import std.array : appender, Appender;
import std.conv : to;
import std.string : startsWith, indexOf;
import std.utf : decode, encode, toUTF8;
import kdl.errors;
import kdl.identifier;
import kdl.number : parseFloatLiteral;
import kdl.types : KdlVersion;
import kdl.value : KdlDecimal;

/// The kind of a lexical token. `ubyte`-backed to keep `Token` compact:
/// multi-million-token documents hold the stream in GC memory, and every
/// byte per token is a byte the collector must scan.
enum TokenKind : ubyte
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

/// A lexical token. `text` holds the raw text for identifiers and numbers,
/// and the decoded value for strings. Number tokens carry
/// `decimal`/`isFloat`.
///
/// Tokens deliberately do not carry a `Location`: the stream is the single
/// largest heap object when parsing big documents, so positions (rarely
/// needed — node names and error sites) are materialized on demand by the
/// parser from its own line table. `start` is enough to reconstruct one.
struct Token
{
    size_t start;
    size_t end;
    string text;
    KdlDecimal decimal;
    TokenKind kind;
    bool isFloat;
}

/**
 * Lex the whole document into a token stream (including whitespace and
 * comment tokens, which the parser needs for the grammar).
 *
 * The `version_` parameter selects the KDL language version's lexical rules
 * (v1 vs v2 differ in keywords, newlines, whitespace, strings and identifier
 * characters).
 */
Token[] lex(string src, string filename = null, KdlVersion version_ = KdlVersion.v2)
{
    return lexFull(src, filename, version_).tokens;
}

/// Token stream plus the line-offset table built while scanning. The parser
/// needs the table to materialize token locations on demand; building it
/// twice (once here, once there) would add a full extra source pass.
package struct LexResult
{
    Token[] tokens;
    size_t[] lineStarts;
}

package LexResult lexFull(string src, string filename = null,
    KdlVersion version_ = KdlVersion.v2)
{
    Lexer l = Lexer(src, filename, version_);
    LexResult r;
    r.lineStarts = l.lineStarts;
    Token[] result;
    while (true)
    {
        // Grow in fixed-size chunks: geometric array appending turns every
        // doubling into a full copy plus GC garbage on multi-MB inputs.
        if (result.length == result.capacity)
            result.reserve(result.length + 65536);
        Token t = l.nextToken();
        result ~= t;
        if (t.kind == TokenKind.eof)
            break;
    }
    r.tokens = result;
    return r;
}

/**
 * Lex as many tokens as possible, stopping silently at the first lexical
 * error. Used by version auto-detection, which must recognize a leading
 * `/- kdl-version` marker even when the document body only lexes under the
 * other language version.
 */
Token[] lexPrefix(string src, string filename = null,
    KdlVersion version_ = KdlVersion.v2)
{
    Lexer l = Lexer(src, filename, version_);
    Token[] result;
    while (true)
    {
        Token t;
        try
            t = l.nextToken();
        catch (KdlParseException)
            break;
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
    KdlVersion version_;

    this(string s, string f, KdlVersion v = KdlVersion.v2)
    {
        src = s;
        filename = f;
        version_ = v;
        lineStarts = [size_t(0)];
        foreach (idx, char c; s)
            if (c == '\n')
                lineStarts ~= idx + 1;
    }

    /// Version-aware character class shims.
    bool isWsDchar(dchar c) { return isWhitespaceChar(c, version_); }

    bool isNlDchar(dchar c) { return isNewlineChar(c, version_); }

    bool isIdentDchar(dchar c) { return isIdentifierChar(c, version_); }

    // Adaptive cursor into `lineStarts`: lexing moves strictly forward, so
    // remembering the last line index turns per-token location lookup from
    // O(log n) binary search into O(1) amortized.
    size_t lineIdx;

    noreturn throwError(string msg)
    {
        throw new KdlParseException(locationAt(pos), msg);
    }

    Location locationAt(size_t offset)
    {
        if (lineIdx >= lineStarts.length || lineStarts[lineIdx] > offset)
            lineIdx = 0; // backwards jump (error paths): restart scan
        while (lineIdx + 1 < lineStarts.length && lineStarts[lineIdx + 1] <= offset)
            lineIdx++;
        Location loc;
        loc.filename = filename;
        loc.line = lineIdx;
        loc.column = offset - lineStarts[lineIdx];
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
                if (version_ == KdlVersion.v2)
                    hashToken(t);
                else
                    identifierToken(t); // '#' is a legal v1 identifier char
                return t;
            case 'r':
                if (version_ == KdlVersion.v1)
                {
                    // Possible raw string: `r"..."`, `r#"..."#`, ... Otherwise
                    // (`r` not followed by hashes-and-quote) it is just an
                    // identifier starting with `r`.
                    size_t k = 1;
                    while (pos + k < src.length && src[pos + k] == '#')
                        k++;
                    if (pos + k < src.length && src[pos + k] == '"')
                    {
                        rawStringToken(t, k - 1);
                        return t;
                    }
                }
                identifierToken(t);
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
                    if (d == 0xFEFF && pos == 0 && version_ == KdlVersion.v2)
                    {
                        consumeDchar();
                        t.kind = TokenKind.whitespace;
                        t.end = pos;
                        return t;
                    }
                    if (isNlDchar(d))
                    {
                        consumeDchar();
                        t.kind = TokenKind.newline;
                        t.end = pos;
                        return t;
                    }
                    if (isWsDchar(d))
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
                if (isNlDchar(dc))
                {
                    advance();
                    t.kind = TokenKind.newline;
                    t.end = pos;
                    return t;
                }
                if (isWsDchar(dc))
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
                if (isWsDchar(d))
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
            return isNlDchar(d);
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
            if (c >= 0x80 && isWsDchar(peekDchar()))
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
            if (c >= 0x80 && isWsDchar(peekDchar()))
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
            if (!atEnd() && isNewlineByte(peek()))
                consumeNewline();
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
        if (version_ == KdlVersion.v2 && at3("\"\"\""))
            multiLineQuotedString(t);
        else
            singleLineQuotedString(t);
    }

    void singleLineQuotedString(ref Token t)
    {
        // Fast path: a string with no escapes and only ASCII content needs
        // no buffer at all — slice the source directly. This is the
        // overwhelming majority of strings in real documents.
        size_t scan = pos + 1;
        while (scan < src.length)
        {
            char c = src[scan];
            if (c == '"')
            {
                // Escape-free ASCII string: slice the source directly.
                t.kind = TokenKind.string;
                t.text = src[pos + 1 .. scan];
                pos = scan + 1;
                t.end = pos;
                return;
            }
            if (c == '\\' || c >= 0x80)
                break; // escapes / non-ASCII: use the full scanner
            // Any other control character (incl. newlines) needs the
            // version-aware slow path (disallowed-literal and v1-newline
            // rules); tab is legal and stays on the fast path.
            if (c < 0x20 && c != '\t')
                break;
            scan++;
        }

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
                if (version_ == KdlVersion.v2
                    && (peek() == ' ' || peek() == '\t' || isNewlineByte(peek())))
                    consumeEscapedWhitespace();
                else
                    appendEscape(value);
                continue;
            }
            if (version_ == KdlVersion.v2 && isNewlineByte(c))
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
        if (t.text is null)
            t.text = "";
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
            if (c >= 0x80 && isWsDchar(peekDchar()))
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
                if (version_ != KdlVersion.v2)
                    throwError("invalid escape sequence '\\s' (v1 has no \\s escape)");
                value.put(' ');
                advance();
                return;
            case '/':
                if (version_ == KdlVersion.v2)
                    throwError("invalid escape sequence '\\/' (v2 has no \\/ escape)");
                value.put('/');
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
        if (t.text is null)
            t.text = "";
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
            if (c >= 0x80 && isWsDchar(peekDchar()))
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
                if (isWsDchar(d))
                {
                    i = j;
                    continue;
                }
                if (isNlDchar(d))
                    return true;
                return false;
            }
            if (isNlDchar(cast(dchar)c))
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
                case 's':
                    if (version_ != KdlVersion.v2)
                        throwError("invalid escape sequence '\\s' (v1 has no \\s escape)");
                    result.put(' ');
                    i++;
                    break;
                case '/':
                    if (version_ == KdlVersion.v2)
                        throwError("invalid escape sequence '\\/' (v2 has no \\/ escape)");
                    result.put('/');
                    i++;
                    break;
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

    /// v1 raw string: `r"..."`, `r#"..."#`, `r##"..."##`, ... The caller has
    /// verified that `hashes` `#`s follow the leading `r` and then a `"`.
    /// Literal newlines are allowed; there is no escape processing.
    void rawStringToken(ref Token t, size_t hashes)
    {
        advance(); // r
        foreach (i; 0 .. hashes)
            advance(); // #
        advance(); // opening quote
        Appender!(dchar[]) value = appender!(dchar[]);
        while (true)
        {
            if (atEnd())
                throwError("unterminated raw string");
            char c = peek();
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
            if (isNewlineByte(c))
            {
                consumeNewline();
                value.put('\n');
                continue;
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
                    if (isWsDchar(d))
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
                    if (!atEnd() && isDigit(peekDchar()))
                        throwError("invalid identifier: digit after '.'");
                    while (!atEnd())
                    {
                        dchar d = peekDchar();
                        if (!isIdentDchar(d))
                            break;
                        consumeDchar();
                    }
                    t.kind = TokenKind.identifier;
                    t.text = src[t.start .. pos];
                    t.end = pos;
                    return;
                }
                if (isIdentDchar(to!dchar(nxt)) && !isDigit(to!dchar(nxt)))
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
            if (!isIdentDchar(d))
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
            case "true", "false", "null":
                if (version_ == KdlVersion.v1)
                {
                    // v1 bare keywords; text kept verbatim, the parser maps it.
                    t.kind = TokenKind.keyword;
                }
                else
                {
                    throwError("reserved keyword cannot be used as a bare identifier; use '#"
                        ~ t.text ~ "' or quote it");
                }
                break;
            case "inf", "-inf", "nan":
                // Ordinary identifiers in v1; reserved in v2 (#inf/#-inf/#nan).
                if (version_ == KdlVersion.v2)
                    throwError("reserved keyword cannot be used as a bare identifier; use '#"
                        ~ t.text ~ "' or quote it");
                break;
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
                if (!isIdentDchar(d))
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

    bool isAsciiIdentChar(char c)
    {
        if (c < 0x21 || c == 0x7F)
            return false;
        switch (c)
        {
            case '\\', '/', '(', ')', '{', '}', '[', ']', '"', ';', '=':
                return false;
            case '#':
                return version_ == KdlVersion.v1;
            case '<', '>':
                return version_ != KdlVersion.v1;
            default:
                return !isWsDchar(to!dchar(c)) && !isNlDchar(to!dchar(c));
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


version (unittest)
{
    private bool lexThrows(string src, KdlVersion v = KdlVersion.v2)
    {
        try
            lex(src, null, v);
        catch (KdlParseException)
            return true;
        return false;
    }
    unittest
    {
        // v1 '#' is an ordinary identifier character; '#"-strings are v2-only.
        auto t = lex("a#b", null, KdlVersion.v1);
        assert(t[0].kind == TokenKind.identifier && t[0].text == "a#b");
        assert(lexThrows("a#b", KdlVersion.v2));
    }

    unittest
    {
        // v1 r-prefixed raw strings.
        auto t1 = lex(`n r"q\"`, null, KdlVersion.v1);
        assert(t1[2].kind == TokenKind.string && t1[2].text == "q\\");
        auto t2 = lex("n r#\"q \"x\" #\"#", null, KdlVersion.v1);
        assert(t2[2].kind == TokenKind.string && t2[2].text == "q \"x\" #");
        auto t3 = lex("n r##\"x\"##", null, KdlVersion.v1);
        assert(t3[2].kind == TokenKind.string && t3[2].text == "x");
        // Literal newlines allowed inside v1 raw strings.
        auto t4 = lex("n r\"a\nb\"", null, KdlVersion.v1);
        assert(t4[2].kind == TokenKind.string && t4[2].text == "a\nb");
        // Unterminated.
        assert(lexThrows(`n r"abc`, KdlVersion.v1));
    }

    unittest
    {
        // A leading `r` that does not begin a raw string is a plain identifier,
        // as are identifiers merely containing `r`.
        auto t1 = lex(`red`, null, KdlVersion.v1);
        assert(t1[0].kind == TokenKind.identifier && t1[0].text == "red");
        auto t2 = lex(`r#tag`, null, KdlVersion.v1);
        assert(t2[0].kind == TokenKind.identifier && t2[0].text == "r#tag");
        // The r-prefix itself means nothing under v2 (raw strings use #).
        auto t3 = lex(`r"q"`, null, KdlVersion.v2);
        assert(t3[0].kind == TokenKind.identifier);
    }

    unittest
    {
        // v1 bare keywords: true/false/null become keyword tokens; inf/-inf/nan
        // stay identifiers. v2 rejects all six as bare identifiers.
        auto v1 = lex("true false null inf -inf nan", null, KdlVersion.v1);
        assert(v1[0].kind == TokenKind.keyword && v1[0].text == "true");
        assert(v1[2].kind == TokenKind.keyword && v1[2].text == "false");
        assert(v1[4].kind == TokenKind.keyword && v1[4].text == "null");
        assert(v1[6].kind == TokenKind.identifier && v1[6].text == "inf");
        assert(v1[8].kind == TokenKind.identifier && v1[8].text == "-inf");
        assert(v1[10].kind == TokenKind.identifier && v1[10].text == "nan");
        foreach (w; ["true", "false", "null", "inf", "-inf", "nan"])
            assert(lexThrows(w, KdlVersion.v2), w);
        // -inf via the sign path too.
        assert(lexThrows("-inf"));
        auto negv1 = lex("-inf", null, KdlVersion.v1);
        assert(negv1[0].kind == TokenKind.identifier && negv1[0].text == "-inf");
    }

    unittest
    {
        // v1 newlines: NEL, FF, LS, PS are newlines in both versions.
        auto t1 = lex("a\u0085b", null, KdlVersion.v1);
        assert(t1.length == 4 && t1[1].kind == TokenKind.newline);
        assert(lex("a\u0085b")[1].kind == TokenKind.newline);
        auto t2 = lex("a\u000Cb", null, KdlVersion.v1);
        assert(t2[1].kind == TokenKind.newline);
        auto t3 = lex("a\u2028b", null, KdlVersion.v1);
        assert(t3[1].kind == TokenKind.newline);
        auto t4 = lex("a\u2029b", null, KdlVersion.v1);
        assert(t4[1].kind == TokenKind.newline);
        // Lone CR is a newline in both versions.
        assert(lex("a\rb", null, KdlVersion.v1)[1].kind == TokenKind.newline);
    }

    unittest
    {
        // VT is a newline in v2 but an invalid character in v1.
        auto t = lex("a\x0Bb");
        assert(t[1].kind == TokenKind.newline);
        assert(lexThrows("a\x0Bb", KdlVersion.v1));
    }

    unittest
    {
        // BOM: whitespace anywhere in v1; only at the very start in v2.
        auto t1 = lex("\xEF\xBB\xBF", null, KdlVersion.v1);
        assert(t1[$ - 1].kind == TokenKind.eof && t1[0].kind == TokenKind.whitespace);
        assert(lexThrows("a \xEF\xBB\xBF b"));
        auto t2 = lex("a \xEF\xBB\xBF b", null, KdlVersion.v1);
        assert(t2.length == 4
            && t2[1].kind == TokenKind.whitespace
            && t2[2].kind == TokenKind.identifier);
    }

    unittest
    {
        // Escapes: \/ is v1-only, \s is v2-only.
        auto v1 = lex(`n "\/"`, null, KdlVersion.v1);
        assert(v1[2].kind == TokenKind.string && v1[2].text == "/");
        assert(lexThrows(`n "\/"`));
        auto v2 = lex(`n "\s"`);
        assert(v2[2].kind == TokenKind.string && v2[2].text == " ");
        assert(lexThrows(`n "\s"`, KdlVersion.v1));
    }

    unittest
    {
        // Literal newlines inside quoted strings: allowed in v1, rejected in v2.
        auto v1 = lex("n \"a\nb\"", null, KdlVersion.v1);
        assert(v1[2].kind == TokenKind.string && v1[2].text == "a\nb");
        assert(lexThrows("n \"a\nb\""));
    }

    unittest
    {
        // No multi-line strings in v1: `"""\nx\n"""` lexes as adjacent
        // strings/identifiers rather than one dedented token.
        auto t = lex("\"\"\"\nx\n\"\"\"", null, KdlVersion.v1);
        assert(t[0].kind == TokenKind.string && t[0].text == "");
        assert(t[1].kind == TokenKind.string && t[1].text == "\nx\n");
    }
}
