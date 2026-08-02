module kdl.schema.parser;

import kdl.query.evaluator : query;
import kdl.schema.rules;
import kdl.schema.types;
import kdl.types : KdlDocument, KdlNode, KdlProperty;
import kdl.value : KdlValue;

import std.algorithm.searching : canFind;
import std.range : empty;

/**
 * Parse a schema from KDL text.
 */
SchemaDocument parseSchema(string text)
{
    auto doc = KdlDocument.parseString(text);
    return parseSchemaDocument(doc);
}

/**
 * Parse a schema from a file on disk.
 */
SchemaDocument parseSchemaFile(string path)
{
    import std.file : readText;
    return parseSchema(readText(path));
}

/**
 * Parse a schema from an already-parsed KDL document.
 *
 * Expects exactly one top-level `document` node.
 */
SchemaDocument parseSchemaDocument(KdlDocument doc)
{
    SchemaParser p;
    return p.parse(doc);
}

private struct SchemaParser
{
    KdlDocument src;
    SchemaDocument schema;

    SchemaDocument parse(KdlDocument doc)
    {
        src = doc;

        size_t docIndex = size_t.max;
        foreach (i, ref n; doc.nodes)
        {
            if (n.name == "document")
            {
                if (docIndex != size_t.max)
                    throw new KdlSchemaException("Only one 'document' node is allowed");
                docIndex = i;
            }
        }
        if (docIndex == size_t.max)
            throw new KdlSchemaException("Expected a top-level 'document' node");

        auto dn = doc.nodes[docIndex];
        foreach (ref child; dn.children)
        {
            if (child.name == "info")
                parseInfo(schema.info, child);
            else if (child.name == "node")
                schema.nodes ~= parseNode(child);
            else if (child.name == "tag")
                schema.tags ~= parseTag(child);
            else if (child.name == "definitions")
                parseDefinitions(schema.definitions, child);
            else if (child.name == "other-nodes-allowed")
            {
                schema.hasOtherNodesAllowed = true;
                schema.otherNodesAllowed = argBool(child);
            }
            else if (child.name == "other-tags-allowed")
            {
                schema.hasOtherTagsAllowed = true;
                schema.otherTagsAllowed = argBool(child);
            }
            else if (child.name == "node-names")
                schema.nodeNameValidations ~= parseValidationRules(child);
            else if (child.name == "tag-names")
                schema.tagNameValidations ~= parseValidationRules(child);
        }

        resolveDocumentRefs();
        return schema;
    }

    // ----- info -----

    static void parseInfo(ref SchemaInfo info, ref KdlNode node)
    {
        foreach (ref child; node.children)
        {
            switch (child.name)
            {
            case "title":
                info.titles ~= SchemaTitle(argStr(child), propStr(child, "lang"));
                break;
            case "description":
                info.descriptions ~= SchemaDescription(argStr(child), propStr(child, "lang"));
                break;
            case "author":
                info.authors ~= parsePerson(child);
                break;
            case "contributor":
                info.contributors ~= parsePerson(child);
                break;
            case "link":
                info.links ~= parseLink(child);
                break;
            case "license":
                info.licenses ~= parseLicense(child);
                break;
            case "version":
                info.schemaVersion = argStr(child);
                break;
            case "published":
                info.published = argStr(child);
                info.publishedTime = propStr(child, "time");
                break;
            case "modified":
                info.modified = argStr(child);
                info.modifiedTime = propStr(child, "time");
                break;
            default:
                break;
            }
        }
    }

    static SchemaAuthor parsePerson(ref KdlNode node)
    {
        SchemaAuthor p;
        p.name = argStr(node);
        p.orcid = propStr(node, "orcid");
        foreach (ref child; node.children)
            if (child.name == "link")
                p.links ~= parseLink(child);
        return p;
    }

    static SchemaLink parseLink(ref KdlNode node)
    {
        return SchemaLink(argStr(node), propStr(node, "rel"), propStr(node, "lang"));
    }

    static SchemaLicense parseLicense(ref KdlNode node)
    {
        SchemaLicense l;
        l.name = argStr(node);
        l.spdx = propStr(node, "spdx");
        foreach (ref child; node.children)
            if (child.name == "link")
            l.links ~= parseLink(child);
        return l;
    }

    // ----- nodes -----

    SchemaNode parseNode(ref KdlNode node)
    {
        SchemaNode sn;
        if (node.arguments.length)
        {
            sn.hasName = true;
            sn.name = argStr(node);
        }
        sn.description = propStr(node, "description");
        sn.id = propStr(node, "id");
        sn.refQuery = propStr(node, "ref");

        foreach (ref child; node.children)
        {
            if (child.name == "value")
            {
                auto v = parseValue(child);
                if (sn.hasValues)
                    mergeValue(sn.values, v);
                else
                {
                    sn.values = v;
                    sn.hasValues = true;
                }
            }
            else if (child.name == "prop")
                sn.properties ~= parseProperty(child);
            else if (child.name == "children")
            {
                auto c = parseChildren(child);
                if (sn.hasChildren)
                    mergeChildren(sn.children, c);
                else
                {
                    sn.children = c;
                    sn.hasChildren = true;
                }
            }
            else if (child.name == "other-props-allowed")
            {
                sn.hasOtherPropsAllowed = true;
                sn.otherPropsAllowed = argBool(child);
            }
            else if (child.name == "prop-names")
                sn.propNameValidations ~= parseValidationRules(child);
            else if (child.name == "node-names")
                sn.nodeNameValidations ~= parseValidationRules(child);
            else if (auto r = tryParseValidationRule(child))
                sn.rules ~= r;
        }
        return sn;
    }

    SchemaProperty parseProperty(ref KdlNode node)
    {
        SchemaProperty sp;
        if (node.arguments.length)
        {
            sp.hasKey = true;
            sp.key = argStr(node);
        }
        sp.description = propStr(node, "description");
        sp.id = propStr(node, "id");
        sp.refQuery = propStr(node, "ref");

        foreach (ref child; node.children)
        {
            if (child.name == "required")
            {
                sp.required = argBool(child);
                sp.rules ~= new RequiredRule();
            }
            else if (auto r = tryParseValidationRule(child))
                sp.rules ~= r;
        }
        return sp;
    }

    SchemaValue parseValue(ref KdlNode node)
    {
        SchemaValue sv;
        sv.description = propStr(node, "description");
        sv.id = propStr(node, "id");
        sv.refQuery = propStr(node, "ref");

        foreach (ref child; node.children)
        {
            if (child.name == "min")
            {
                sv.hasMin = true;
                sv.min = argCount(child);
            }
            else if (child.name == "max")
            {
                sv.hasMax = true;
                sv.max = argCount(child);
            }
            else if (auto r = tryParseValidationRule(child))
                sv.rules ~= r;
        }
        return sv;
    }

    SchemaChildren parseChildren(ref KdlNode node)
    {
        SchemaChildren sc;
        sc.description = propStr(node, "description");
        sc.id = propStr(node, "id");
        sc.refQuery = propStr(node, "ref");

        foreach (ref child; node.children)
        {
            if (child.name == "node")
                sc.nodes ~= parseNode(child);
            else if (child.name == "node-names")
                sc.nodeNameValidations ~= parseValidationRules(child);
            else if (child.name == "other-nodes-allowed")
            {
                sc.hasOtherNodesAllowed = true;
                sc.otherNodesAllowed = argBool(child);
            }
        }
        return sc;
    }

    SchemaTag parseTag(ref KdlNode node)
    {
        SchemaTag st;
        if (node.arguments.length)
            st.name = argStr(node);
        st.refQuery = propStr(node, "ref");

        foreach (ref child; node.children)
        {
            if (child.name == "node")
                st.nodes ~= parseNode(child);
            else if (child.name == "node-names")
                st.nodeNameValidations ~= parseValidationRules(child);
            else if (child.name == "other-nodes-allowed")
            {
                st.hasOtherNodesAllowed = true;
                st.otherNodesAllowed = argBool(child);
            }
        }
        return st;
    }

    void parseDefinitions(ref SchemaDefinitions defs, ref KdlNode node)
    {
        foreach (ref child; node.children)
        {
            string id = propStr(child, "id");
            if (id.length == 0)
                continue;
            if (child.name == "node")
            {
                defs.nodeDefinitions[id] = parseNode(child);
                schema.hasDefinitions = true;
            }
            else if (child.name == "prop")
            {
                defs.propertyDefinitions[id] = parseProperty(child);
                schema.hasDefinitions = true;
            }
            else if (child.name == "value")
            {
                defs.valueDefinitions[id] = parseValue(child);
                schema.hasDefinitions = true;
            }
            else if (child.name == "children")
            {
                defs.childrenDefinitions[id] = parseChildren(child);
                schema.hasDefinitions = true;
            }
            else if (child.name == "tag")
            {
                defs.tagDefinitions[id] = parseTag(child);
                schema.hasDefinitions = true;
            }
        }
    }

    static ValidationRule[] parseValidationRules(ref KdlNode node)
    {
        ValidationRule[] outRules;
        foreach (ref child; node.children)
            if (auto r = tryParseValidationRule(child))
                outRules ~= r;
        return outRules;
    }

    static ValidationRule tryParseValidationRule(ref KdlNode node)
    {
        switch (node.name)
        {
        case "type":
            return new TypeRule(argStr(node));
        case "tag":
            return new TagRule(argStr(node));
        case "enum":
            return new EnumRule(node.arguments);
        case "required":
            return new RequiredRule();
        case "pattern":
            string[] pats;
            foreach (a; node.arguments)
            {
                auto s = a.asString();
                if (!s.isNull)
                    pats ~= s.get;
            }
            return new PatternRule(pats);
        case "min-length":
            return new MinLengthRule(argCount(node));
        case "max-length":
            return new MaxLengthRule(argCount(node));
        case "format":
            string[] formats;
            foreach (a; node.arguments)
            {
                auto s = a.asString();
                if (!s.isNull)
                    formats ~= s.get;
            }
            return new FormatRule(formats);
        case "%":
            return new ModuloRule(node.arguments);
        case ">":
            return new GreaterThanRule(firstArg(node));
        case ">=":
            return new GreaterOrEqualRule(firstArg(node));
        case "<":
            return new LessThanRule(firstArg(node));
        case "<=":
            return new LessOrEqualRule(firstArg(node));
        case "min":
            return new MinRule(argCount(node));
        case "max":
            return new MaxRule(argCount(node));
        default:
            return null;
        }
    }

    static KdlValue firstArg(ref KdlNode node)
    {
        if (node.arguments.length == 0)
            throw new KdlSchemaException("Node '" ~ node.name ~ "' requires a value argument");
        return node.arguments[0];
    }

    // ----- ref resolution -----
    //
    // Refs are resolved idempotently. A referenced definition is parsed and
    // merged at every referencing site, but its subtree is only *recursively
    // resolved the first time* its query is seen. The resolved result is cached
    // per query, and the first resolution runs with the query on an in-progress
    // stack: any re-entry of a query already on the stack is a cycle and is cut
    // without merging (leaving that site with only its own inline content).
    // Tree walks iterate only the nodes that existed before a ref merge, so
    // merged-in content (already fully resolved) is never re-traversed. This
    // makes resolution always terminate, letting the official self-describing
    // `kdl-schema.kdl` example parse correctly, which a strict throw-on-cycle
    // approach cannot.

    private string[] nodeStack;
    private string[] valueStack;
    private string[] propStack;
    private string[] childrenStack;
    private string[] tagStack;

    private SchemaNode[string] nodeCache;
    private SchemaValue[string] valueCache;
    private SchemaProperty[string] propCache;
    private SchemaChildren[string] childrenCache;
    private SchemaTag[string] tagCache;

    void resolveDocumentRefs()
    {
        foreach (ref n; schema.nodes)
            resolveNodeTree(n);
        foreach (ref t; schema.tags)
            resolveTagTree(t);
    }

    void resolveNodeTree(ref SchemaNode sn)
    {
        size_t propCount = sn.properties.length;
        if (sn.refQuery.length)
            resolveNodeRefContent(sn);
        if (sn.hasValues)
            resolveValueTree(sn.values);
        foreach (i; 0 .. propCount)
            resolvePropertyTree(sn.properties[i]);
        if (sn.hasChildren)
            resolveChildrenTree(sn.children);
    }

    void resolveTagTree(ref SchemaTag st)
    {
        size_t nodeCount = st.nodes.length;
        if (st.refQuery.length)
            resolveTagRefContent(st);
        foreach (i; 0 .. nodeCount)
            resolveNodeTree(st.nodes[i]);
    }

    void resolveNodeRefContent(ref SchemaNode sn)
    {
        auto q = sn.refQuery;
        if (auto pc = q in nodeCache)
        {
            mergeNode(sn, *pc);
            return;
        }
        if (nodeStack.canFind(q))
        {
            sn.refQuery = null;
            return;
        }
        nodeStack ~= q;
        scope (exit) nodeStack.length--;

        bool any;
        SchemaNode resolved;
        auto nodes = query(src, q);
        if (nodes.length)
        {
            resolved = parseNode(nodes[0]);
            any = true;
        }
        string id = extractId(q);
        if (auto found = (id.length ? id in schema.definitions.nodeDefinitions : null))
        {
            if (any)
                mergeNode(resolved, *found);
            else
            {
                resolved = *found;
                any = true;
            }
        }
        if (!any)
            return;
        resolveNodeTree(resolved);
        nodeCache[q] = resolved;
        mergeNode(sn, resolved);
    }

    void resolveValueTree(ref SchemaValue sv)
    {
        if (sv.refQuery.length)
            resolveValueRefContent(sv);
    }

    void resolveValueRefContent(ref SchemaValue sv)
    {
        auto q = sv.refQuery;
        if (auto pc = q in valueCache)
        {
            mergeValue(sv, *pc);
            return;
        }
        if (valueStack.canFind(q))
        {
            sv.refQuery = null;
            return;
        }
        valueStack ~= q;
        scope (exit) valueStack.length--;

        bool any;
        SchemaValue resolved;
        auto nodes = query(src, q);
        if (nodes.length)
        {
            resolved = parseValue(nodes[0]);
            any = true;
        }
        string id = extractId(q);
        if (auto found = (id.length ? id in schema.definitions.valueDefinitions : null))
        {
            if (any)
                mergeValue(resolved, *found);
            else
            {
                resolved = *found;
                any = true;
            }
        }
        if (!any)
            return;
        resolveValueTree(resolved);
        valueCache[q] = resolved;
        mergeValue(sv, resolved);
    }

    void resolvePropertyTree(ref SchemaProperty sp)
    {
        if (sp.refQuery.length)
            resolvePropertyRefContent(sp);
    }

    void resolvePropertyRefContent(ref SchemaProperty sp)
    {
        auto q = sp.refQuery;
        if (auto pc = q in propCache)
        {
            mergeProperty(sp, *pc);
            return;
        }
        if (propStack.canFind(q))
        {
            sp.refQuery = null;
            return;
        }
        propStack ~= q;
        scope (exit) propStack.length--;

        bool any;
        SchemaProperty resolved;
        auto nodes = query(src, q);
        if (nodes.length)
        {
            resolved = parseProperty(nodes[0]);
            any = true;
        }
        string id = extractId(q);
        if (auto found = (id.length ? id in schema.definitions.propertyDefinitions : null))
        {
            if (any)
                mergeProperty(resolved, *found);
            else
            {
                resolved = *found;
                any = true;
            }
        }
        if (!any)
            return;
        resolvePropertyTree(resolved);
        propCache[q] = resolved;
        mergeProperty(sp, resolved);
    }

    void resolveChildrenTree(ref SchemaChildren sc)
    {
        size_t nodeCount = sc.nodes.length;
        if (sc.refQuery.length)
            resolveChildrenRefContent(sc);
        foreach (i; 0 .. nodeCount)
            resolveNodeTree(sc.nodes[i]);
    }

    void resolveChildrenRefContent(ref SchemaChildren sc)
    {
        auto q = sc.refQuery;
        if (auto pc = q in childrenCache)
        {
            mergeChildren(sc, *pc);
            return;
        }
        if (childrenStack.canFind(q))
        {
            sc.refQuery = null;
            return;
        }
        childrenStack ~= q;
        scope (exit) childrenStack.length--;

        bool any;
        SchemaChildren resolved;
        auto nodes = query(src, q);
        if (nodes.length)
        {
            resolved = parseChildren(nodes[0]);
            any = true;
        }
        string id = extractId(q);
        if (auto found = (id.length ? id in schema.definitions.childrenDefinitions : null))
        {
            if (any)
                mergeChildren(resolved, *found);
            else
            {
                resolved = *found;
                any = true;
            }
        }
        if (!any)
            return;
        resolveChildrenTree(resolved);
        childrenCache[q] = resolved;
        mergeChildren(sc, resolved);
    }

    void resolveTagRefContent(ref SchemaTag st)
    {
        auto q = st.refQuery;
        if (auto pc = q in tagCache)
        {
            mergeTag(st, *pc);
            return;
        }
        if (tagStack.canFind(q))
        {
            st.refQuery = null;
            return;
        }
        tagStack ~= q;
        scope (exit) tagStack.length--;

        bool any;
        SchemaTag resolved;
        auto nodes = query(src, q);
        if (nodes.length)
        {
            resolved = parseTag(nodes[0]);
            any = true;
        }
        string id = extractId(q);
        if (auto found = (id.length ? id in schema.definitions.tagDefinitions : null))
        {
            if (any)
                mergeTag(resolved, *found);
            else
            {
                resolved = *found;
                any = true;
            }
        }
        if (!any)
            return;
        resolveTagTree(resolved);
        tagCache[q] = resolved;
        mergeTag(st, resolved);
    }

    static string extractId(string q)
    {
        import std.regex : matchFirst, regex;
        auto m = matchFirst(q, regex(`\[id="([^"]+)"\]`));
        if (m)
            return m[1];
        return "";
    }

    // ----- merging (local wins, referenced schema fills gaps) -----

    static void mergeNode(ref SchemaNode target, ref SchemaNode from)
    {
        foreach (ref fp; from.properties)
        {
            bool exists;
            foreach (ref tp; target.properties)
                if (tp.hasKey && fp.hasKey && tp.key == fp.key)
                {
                    exists = true;
                    break;
                }
            if (!exists)
                target.properties ~= fp;
        }
        mergeRules(target.rules, from.rules);
        mergeRules(target.nodeNameValidations, from.nodeNameValidations);
        mergeRules(target.propNameValidations, from.propNameValidations);
        if (!target.hasValues && from.hasValues)
        {
            target.values = from.values;
            target.hasValues = true;
        }
        if (from.hasChildren)
        {
            if (!target.hasChildren)
            {
                target.children = from.children;
                target.hasChildren = true;
            }
            else
                mergeChildren(target.children, from.children);
        }
        if (!target.hasOtherPropsAllowed && from.hasOtherPropsAllowed)
        {
            target.hasOtherPropsAllowed = true;
            target.otherPropsAllowed = from.otherPropsAllowed;
        }
    }

    static void mergeProperty(ref SchemaProperty target, ref SchemaProperty from)
    {
        mergeRules(target.rules, from.rules);
        target.required = target.required || from.required;
    }

    static void mergeValue(ref SchemaValue target, ref SchemaValue from)
    {
        mergeRules(target.rules, from.rules);
        if (!target.hasMin && from.hasMin)
        {
            target.hasMin = true;
            target.min = from.min;
        }
        if (!target.hasMax && from.hasMax)
        {
            target.hasMax = true;
            target.max = from.max;
        }
    }

    static void mergeChildren(ref SchemaChildren target, ref SchemaChildren from)
    {
        foreach (ref fn; from.nodes)
        {
            bool exists;
            foreach (ref tn; target.nodes)
                if (tn.hasName && fn.hasName && tn.name == fn.name)
                {
                    exists = true;
                    break;
                }
            if (!exists)
                target.nodes ~= fn;
        }
        mergeRules(target.nodeNameValidations, from.nodeNameValidations);
        if (!target.hasOtherNodesAllowed && from.hasOtherNodesAllowed)
        {
            target.hasOtherNodesAllowed = true;
            target.otherNodesAllowed = from.otherNodesAllowed;
        }
    }

    static void mergeTag(ref SchemaTag target, ref SchemaTag from)
    {
        foreach (ref fn; from.nodes)
        {
            bool exists;
            foreach (ref tn; target.nodes)
                if (tn.hasName && fn.hasName && tn.name == fn.name)
                {
                    exists = true;
                    break;
                }
            if (!exists)
                target.nodes ~= fn;
        }
        mergeRules(target.nodeNameValidations, from.nodeNameValidations);
        if (!target.hasOtherNodesAllowed && from.hasOtherNodesAllowed)
        {
            target.hasOtherNodesAllowed = true;
            target.otherNodesAllowed = from.otherNodesAllowed;
        }
    }

    static void mergeRules(ref ValidationRule[] target, ref ValidationRule[] from)
    {
        foreach (r; from)
        {
            bool exists;
            foreach (t; target)
                if (t.ruleName == r.ruleName)
                {
                    exists = true;
                    break;
                }
            if (!exists)
                target ~= r;
        }
    }

    // ----- KDL value accessors -----

    static string argStr(ref KdlNode n, size_t i = 0)
    {
        if (i >= n.arguments.length)
            return "";
        auto s = n.arguments[i].asString();
        return s.isNull ? "" : s.get;
    }

    static bool argBool(ref KdlNode n, size_t i = 0)
    {
        if (i >= n.arguments.length)
            return false;
        auto b = n.arguments[i].asBool();
        return b.isNull ? false : b.get;
    }

    static long argCount(ref KdlNode n, size_t i = 0)
    {
        if (i >= n.arguments.length)
            return 0;
        auto l = n.arguments[i].asLong();
        return l.isNull ? 0 : l.get;
    }

    static string propStr(ref KdlNode n, string name)
    {
        auto p = n.getProperty(name);
        if (p is null)
            return "";
        auto s = p.value.asString();
        return s.isNull ? "" : s.get;
    }
}
