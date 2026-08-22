module kdl.types;

import kdl.errors;
import kdl.value;

/**
 * Which KDL language version a document was parsed as.
 */
enum KdlVersion
{
    v1,
    v2,
}

/**
 * Result of a non-throwing parse attempt.
 */
struct KdlParseResult
{
    KdlDocument doc;
    KdlParseException error;

    bool isSuccess() const { return error is null; }
    bool isError() const { return error !is null; }
}

/**
 * A parsed KDL document: the top level collection of nodes.
 */
struct KdlDocument
{
    KdlNode[] nodes;
    KdlVersion kdlVersion = KdlVersion.v2;
    string filename;

    /**
     * Parse a KDL source string. Throws `KdlParseException` on error.
     *
     * `filename` is stored on the document and reported in error locations.
     * A leading UTF-8 byte-order mark is ignored. The `version_` parameter
     * selects the language version's rules (default: v2).
     */
    static KdlDocument parseString(string src, string filename = null,
        KdlVersion version_ = KdlVersion.v2)
    {
        import kdl.parser : parseDocument;
        return parseDocument(src, filename, version_);
    }

    /// Parse a source string, auto-selecting the version (marker, else
    /// try-v2-then-v1). See `parseDocumentAuto`.
    static KdlDocument parseStringAuto(string src, string filename = null)
    {
        import kdl.parser : parseDocumentAuto;
        return parseDocumentAuto(src, filename);
    }

    /**
     * Read and parse a KDL file. Throws `KdlParseException` on error.
     *
     * The file must be UTF-8; UTF-16/UTF-32 encodings are rejected with a
     * clear error. A leading UTF-8 byte-order mark is ignored. The
     * `version_` parameter selects the language version's rules (v2 default).
     */
    static KdlDocument parseFile(string path,
        KdlVersion version_ = KdlVersion.v2)
    {
        import std.file : read;
        import kdl.parser : decodeUtf8Input;
        return parseString(decodeUtf8Input(cast(ubyte[]) read(path)), path,
            version_);
    }

    /// Read and parse a file with automatic version selection.
    static KdlDocument parseFileAuto(string path)
    {
        import std.file : read;
        import kdl.parser : decodeUtf8Input;
        return parseStringAuto(decodeUtf8Input(cast(ubyte[]) read(path)), path);
    }

    /**
     * Non-throwing variant of `parseString`.
     */
    static KdlParseResult tryParseString(string src, string filename = null,
        KdlVersion version_ = KdlVersion.v2)
    {
        KdlParseResult r;
        try
            r.doc = parseString(src, filename, version_);
        catch (KdlParseException e)
            r.error = e;
        return r;
    }

    /// Non-throwing variant of `parseStringAuto`.
    static KdlParseResult tryParseStringAuto(string src, string filename = null)
    {
        KdlParseResult r;
        try
            r.doc = parseStringAuto(src, filename);
        catch (KdlParseException e)
            r.error = e;
        return r;
    }

    /**
     * Non-throwing variant of `parseFile`.
     */
    static KdlParseResult tryParseFile(string path,
        KdlVersion version_ = KdlVersion.v2)
    {
        KdlParseResult r;
        try
            r.doc = parseFile(path, version_);
        catch (KdlParseException e)
            r.error = e;
        return r;
    }

    /// Non-throwing variant of `parseFileAuto`.
    static KdlParseResult tryParseFileAuto(string path)
    {
        KdlParseResult r;
        try
            r.doc = parseFileAuto(path);
        catch (KdlParseException e)
            r.error = e;
        return r;
    }

    /// Append a top-level node.
    void addNode(KdlNode n)
    {
        nodes ~= n;
    }

    /// Deep copy: nodes are recursively duplicated.
    KdlDocument dup() const
    {
        KdlDocument d;
        d.kdlVersion = kdlVersion;
        d.filename = filename;
        foreach (n; nodes)
            d.nodes ~= n.dup;
        return d;
    }

    bool opEquals(const KdlDocument rhs) const
    {
        return kdlVersion == rhs.kdlVersion && nodes == rhs.nodes;
    }
}

/**
 * A key/value property of a node, in declaration order.
 */
struct KdlProperty
{
    string key;
    KdlValue value;
    Location position;

    bool opEquals(const KdlProperty rhs) const
    {
        return key == rhs.key && value == rhs.value;
    }
}

/**
 * A KDL node. Properties preserve declaration order and may contain duplicate
 * keys; the pretty printer applies the canonical dedupe/sort rules.
 */
struct KdlNode
{
    string name;
    string typeAnnotation;
    KdlValue[] arguments;
    KdlProperty[] properties;
    KdlNode[] children;
    Location position;

    this(string name)
    {
        this.name = name;
    }

    this(string name, KdlValue[] args)
    {
        this.name = name;
        this.arguments = args;
    }

    /// Append an argument.
    void addArgument(KdlValue v)
    {
        arguments ~= v;
    }

    /// Append a property (duplicate keys are preserved until printing).
    void addProperty(string key, KdlValue v)
    {
        properties ~= KdlProperty(key, v);
    }

    /// Append a child node.
    void addChild(KdlNode n)
    {
        children ~= n;
    }

    /**
     * The last (rightmost) property with key `key`, or `null` if absent.
     * Matches the printer's rightmost-wins dedupe rule.
     */
    KdlProperty* getProperty(string key)
    {
        foreach_reverse (ref p; properties)
            if (p.key == key)
                return &p;
        return null;
    }

    /// Whether the node has a property with key `key`.
    bool hasProperty(string key)
    {
        return getProperty(key) !is null;
    }

    /// Deep copy: arguments, properties and children are recursively copied.
    KdlNode dup() const
    {
        KdlNode n;
        n.name = name;
        n.typeAnnotation = typeAnnotation;
        n.position = position;
        foreach (v; arguments)
            n.arguments ~= v;
        foreach (p; properties)
            n.properties ~= p;
        foreach (c; children)
            n.children ~= c.dup;
        return n;
    }

    bool opEquals(const KdlNode rhs) const
    {
        return name == rhs.name
            && typeAnnotation == rhs.typeAnnotation
            && arguments == rhs.arguments
            && properties == rhs.properties
            && children == rhs.children;
    }
}

version (unittest)
{
    import std.bigint : BigInt;

    unittest
    {
        auto doc = KdlDocument.parseString(`node 1 a=2 { child }`);
        auto n = doc.nodes[0];
        assert(n.name == "node");
        assert(n.arguments.length == 1);
        assert(n.hasProperty("a"));
        assert(n.getProperty("a").value.asLong() == 2);
        assert(n.getProperty("missing") is null);
        assert(n.children.length == 1);
        assert(n.children[0].name == "child");
    }

    unittest
    {
        // getProperty returns the rightmost match, like the printer.
        auto doc = KdlDocument.parseString(`n a=1 a=2`);
        assert(doc.nodes[0].getProperty("a").value.asLong() == 2);
    }

    unittest
    {
        auto r = KdlDocument.tryParseString("not valid kdl ###");
        assert(r.isError);
        assert(r.error !is null);
        assert(r.error.location.line == 0);

        auto ok = KdlDocument.tryParseString("node");
        assert(ok.isSuccess);
        assert(ok.doc.nodes.length == 1);
        assert(ok.error is null);
    }

    unittest
    {
        // dup is a deep copy; structural equality compares recursively.
        auto doc = KdlDocument.parseString("n 1 { c }");
        auto copy = doc.dup;
        copy.nodes[0].name = "changed";
        assert(doc.nodes[0].name == "n");
        assert(doc == KdlDocument.parseString("n 1 { c }"));
        assert(doc != copy);
    }

    unittest
    {
        // Builders.
        auto doc = KdlDocument.parseString("n");
        auto n = KdlNode("fresh", [KdlValue.ofInteger(BigInt(7))]);
        n.addProperty("flag", KdlValue.ofBoolean(true));
        n.addChild(KdlNode("inner"));
        doc.addNode(n);
        assert(doc.nodes.length == 2);
        assert(doc.nodes[1].name == "fresh");
        assert(doc.nodes[1].arguments[0].asLong() == 7);
        assert(doc.nodes[1].getProperty("flag").value.asBool() == true);
        assert(doc.nodes[1].children[0].name == "inner");
    }
}
