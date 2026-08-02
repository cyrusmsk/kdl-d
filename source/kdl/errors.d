module kdl.errors;

import std.format : format;

/**
 * Source position of a token or node inside a parsed document.
 *
 * `line` and `column` are zero-based; `column` counts UTF-8 bytes since the
 * start of the line. `offset` is the byte offset from the start of the input.
 */
struct Location
{
    string filename;
    size_t line;
    size_t column;
    size_t offset;

    string toString() const
    {
        if (filename.length)
            return format("%s:%s:%s", filename, line + 1, column + 1);
        return format("%s:%s", line + 1, column + 1);
    }
}

/**
 * Thrown for any lexical or syntax error while parsing a KDL document.
 */
class KdlParseException : Exception
{
    private Location m_location;
    private string m_error;

    this(Location location, string error, string file = __FILE__,
        size_t line = __LINE__, Throwable next = null)
    {
        m_location = location;
        m_error = error;
        super(format("%s: %s", location.toString(), error), file, line, next);
    }

    @property Location location() const { return m_location; }
    @property string error() const { return m_error; }
}
