module kdl.schema;

public import kdl.schema.parser : parseSchema, parseSchemaFile;
public import kdl.schema.types : KdlSchemaException, ValidationError, ValidationResult, SchemaDocument;
public import kdl.schema.validator : validateDocument;

/**
 * Parse a schema from KDL text, then validate a KDL document against it.
 *
 * Returns a `ValidationResult`; check `.isValid` or call `formatErrors`.
 */
ValidationResult validateText(string schemaText, string documentText)
{
    import kdl.types : KdlDocument;

    auto schema = parseSchema(schemaText);
    auto doc = KdlDocument.parseString(documentText);
    return validateDocument(doc, schema);
}

/**
 * Format validation errors one per line as `[ruleName] path: message`.
 */
string formatErrors(const ValidationResult result)
{
    import std.array : appender;

    auto buf = appender!string;
    foreach (e; result.errors)
    {
        buf.put('[');
        buf.put(e.ruleName);
        buf.put("] ");
        buf.put(e.path);
        buf.put(": ");
        buf.put(e.message);
        buf.put('\n');
    }
    return buf.data;
}
