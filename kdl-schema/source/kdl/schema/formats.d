module kdl.schema.formats;

import std.regex : Regex, regex, matchAll;

private bool matches(string value, Regex!char re)
{
    return !matchAll(value, re).empty;
}

private Regex!char dateRe() { return regex(`\d{4}-\d{2}-\d{2}`); }
private Regex!char dateTimeRe()
{
    return regex(`\d{4}-\d{2}-\d{2}[Tt ]\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})?`);
}
private Regex!char timeRe()
{
    return regex(`\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})?`);
}
private Regex!char durationRe()
{
    return regex(`^P(?=.)(?:\d+Y)?(?:\d+M)?(?:\d+W)?(?:\d+D)?(?:T(?=\d)(?:\d+H)?(?:\d+M)?(?:\d+(?:\.\d+)?S)?)?$`);
}
private Regex!char decimalRe()
{
    return regex(`^[+-]?(\d+(\.\d+)?|\.\d+)([eE][+-]?\d+)?$`);
}
private Regex!char emailRe()
{
    return regex(`^[^@\s]+@[^@\s]+\.[^@\s]+$`);
}
private Regex!char hostnameRe()
{
    return regex(`^(?=.{1,253}$)[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$`);
}
private Regex!char ipv4Re()
{
    return regex(`^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$`);
}
private Regex!char ipv6Re()
{
    return regex(`^(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,7}:|(?:[0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,5}(?::[0-9a-fA-F]{1,4}){1,2}|(?:[0-9a-fA-F]{1,4}:){1,4}(?::[0-9a-fA-F]{1,4}){1,3}|(?:[0-9a-fA-F]{1,4}:){1,3}(?::[0-9a-fA-F]{1,4}){1,4}|(?:[0-9a-fA-F]{1,4}:){1,2}(?::[0-9a-fA-F]{1,4}){1,5}|[0-9a-fA-F]{1,4}:(?::[0-9a-fA-F]{1,4}){1,6}|:(?:(?::[0-9a-fA-F]{1,4}){1,7}|:)|fe80:(?::[0-9a-fA-F]{0,4}){0,4}%[0-9a-zA-Z]+|::(?:ffff(?::0{1,4})?:)?(?:(?:25[0-5]|(?:2[0-4]|1?\d)?\d)\.){3}(?:25[0-5]|(?:2[0-4]|1?\d)?\d)|(?:[0-9a-fA-F]{1,4}:){1,4}:(?:(?:25[0-5]|(?:2[0-4]|1?\d)?\d)\.){3}(?:25[0-5]|(?:2[0-4]|1?\d)?\d))$`);
}
private Regex!char urlRe()
{
    return regex(`^[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s]+$`);
}
private Regex!char urlTemplateRe()
{
    return regex(`^[^\s{}]*(\{[^\s{}]*\}[^\s{}]*)*$`);
}
private Regex!char uuidRe()
{
    return regex(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`);
}
private Regex!char base64Re()
{
    return regex(`^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$`);
}

/**
 * Validate a string against a named `format`. Unknown formats always pass
 * (the spec leaves concrete format behavior implementation-dependent).
 */
bool isValidFormat(string format, string value)
{
    switch (format)
    {
        case "date-time":
            return matches(value, dateTimeRe());
        case "date":
            return isDate(value);
        case "time":
            return matches(value, timeRe());
        case "duration":
            return matches(value, durationRe());
        case "decimal":
            return matches(value, decimalRe());
        case "email":
        case "idn-email":
            return matches(value, emailRe());
        case "hostname":
        case "idn-hostname":
            return matches(value, hostnameRe());
        case "ipv4":
            return isIpv4(value);
        case "ipv6":
            return matches(value, ipv6Re());
        case "url":
        case "url-reference":
        case "iri":
        case "irl":
        case "irl-reference":
            return matches(value, urlRe());
        case "url-template":
            return matches(value, urlTemplateRe());
        case "regex":
            try
            {
                regex(value);
                return true;
            }
            catch (Exception e)
                return false;
        case "base64":
            return matches(value, base64Re());
        case "uuid":
            return matches(value, uuidRe());
        default:
            // Numeric formats and anything not implemented: pass.
            return true;
    }
}

private bool isDate(string s)
{
    if (!matches(s, dateRe()))
        return false;
    import std.array : split;
    import std.conv : to;
    auto parts = s.split("-");
    if (parts.length != 3)
        return false;
    long year = parts[0].to!long;
    long month = parts[1].to!long;
    long day = parts[2].to!long;
    if (month < 1 || month > 12 || day < 1)
        return false;
    long[] dim = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    bool leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    if (month == 2 && leap)
        return day <= 29;
    return day <= dim[month - 1];
}

private bool isIpv4(string s)
{
    if (!matches(s, ipv4Re()))
        return false;
    import std.array : split;
    import std.conv : to;
    foreach (octet; s.split("."))
    {
        long v = octet.to!long;
        if (v < 0 || v > 255)
            return false;
    }
    return true;
}

version (unittest)
{
    unittest
    {
        assert(isValidFormat("uuid", "123e4567-e89b-12d3-a456-426614174000"));
        assert(!isValidFormat("uuid", "not-a-uuid"));
        assert(isValidFormat("email", "user@example.com"));
        assert(!isValidFormat("email", "nope"));
        assert(isValidFormat("date", "2021-08-31"));
        assert(!isValidFormat("date", "2021-13-01"));
        assert(isValidFormat("ipv4", "192.168.0.1"));
        assert(!isValidFormat("ipv4", "999.1.1.1"));
        assert(isValidFormat("ipv6", "::1"));
        assert(isValidFormat("url", "https://example.com/x"));
        assert(!isValidFormat("url", "example.com"));
        assert(isValidFormat("duration", "P3Y6M4DT12H30M5S"));
        assert(isValidFormat("duration", "P1DT2H"));
        assert(!isValidFormat("duration", "P"));
        assert(isValidFormat("regex", "^a+$"));
        assert(isValidFormat("unknown-format", "anything")); // passes
        assert(isValidFormat("base64", "aGVsbG8="));
        assert(!isValidFormat("base64", "not base64!"));
        assert(isValidFormat("hostname", "example.com"));
        assert(!isValidFormat("hostname", "-bad-.com"));
        assert(isValidFormat("date-time", "2021-08-31T12:00:00Z"));
    }
}
