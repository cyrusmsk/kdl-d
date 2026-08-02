module kdl.query.evaluator;

import kdl.number : compareKdlNumbers;
import kdl.query.parser : parseQuery;
import kdl.query.types;
import kdl.types : KdlDocument, KdlNode;
import kdl.value : KdlDecimal, KdlFloatSpecial, KdlValue, KdlValueKind;
import std.algorithm.searching : canFind;
import std.bigint : BigInt;
import std.conv : to;
import std.string : endsWith, startsWith;
import std.typecons : Nullable;

/**
 * Run a parsed query against a document.
 *
 * Matches are returned in document order, with each node appearing once even
 * when several selectors match it (kdl-rs style).
 */
KdlNode[] query(KdlDocument doc, KqlQuery q)
{
    NodeContext ctx;
    ctx.build(doc);

    bool[KdlNode*] matched;
    foreach (ref sel; q.selectors)
    {
        foreach (KdlNode* n; evalSelector(doc, ctx, sel))
            matched[n] = true;
    }

    KdlNode[] result;
    foreach (KdlNode* n; ctx.order)
    {
        if (n in matched)
            result ~= *n;
    }
    return result;
}

/**
 * Parse and run a query in one step. Throws `KqlParseException` on a bad
 * query string.
 */
KdlNode[] query(KdlDocument doc, string queryString)
{
    return query(doc, parseQuery(queryString));
}

private struct NodeContext
{
    KdlNode*[] order; // every node, pre-order (document order)
    KdlNode*[size_t] parent; // node address -> parent address (null if top-level)

    void build(ref KdlDocument doc)
    {
        void add(KdlNode* n, KdlNode* par)
        {
            order ~= n;
            parent[cast(size_t) n] = par;
            foreach (ref c; n.children)
                add(&c, n);
        }
        foreach (ref n; doc.nodes)
            add(&n, null);
    }
}

private KdlNode*[] evalSelector(ref KdlDocument doc, ref NodeContext ctx,
    const ref KqlSelector sel)
{
    KdlNode*[] cur;
    size_t start;
    if (sel.first.isTop)
    {
        // top() anchors the selector at the document. On its own it selects
        // the document's children; the first operator then selects from the
        // document itself, so `top() > X` matches top-level X nodes.
        if (sel.combinators.length == 0)
            return topNodes(doc);
        final switch (sel.combinators[0])
        {
            case KqlCombinator.child:
                foreach (ref n; doc.nodes)
                    if (matchesGroup(&n, sel.rest[0]))
                        cur ~= &n;
                break;
            case KqlCombinator.descendant:
                cur = filterMatches(ctx.order, sel.rest[0]);
                break;
            case KqlCombinator.adjacentSibling:
            case KqlCombinator.generalSibling:
                break; // the document has no siblings
        }
        start = 1;
    }
    else
    {
        cur = filterMatches(ctx.order, sel.first);
    }

    for (size_t i = start; i < sel.combinators.length; i++)
    {
        const ref group = sel.rest[i];
        KqlCombinator op = sel.combinators[i];
        KdlNode*[] next;
        foreach (KdlNode* n; cur)
        {
            KdlNode*[] cands;
            collectCandidates(op, n, doc, ctx, cands);
            foreach (KdlNode* c; cands)
            {
                if (matchesGroup(c, group))
                    next ~= c;
            }
        }
        cur = next;
    }
    return cur;
}

private KdlNode*[] topNodes(ref KdlDocument doc)
{
    KdlNode*[] r;
    foreach (ref n; doc.nodes)
        r ~= &n;
    return r;
}

private KdlNode*[] filterMatches(KdlNode*[] nodes, const ref KqlMatcherGroup g)
{
    KdlNode*[] r;
    foreach (KdlNode* n; nodes)
    {
        if (matchesGroup(n, g))
            r ~= n;
    }
    return r;
}

private void collectCandidates(KqlCombinator op, KdlNode* n, ref KdlDocument doc,
    ref NodeContext ctx, ref KdlNode*[] result)
{
    final switch (op)
    {
        case KqlCombinator.child:
            foreach (ref c; n.children)
                result ~= &c;
            break;
        case KqlCombinator.descendant:
            collectDescendants(n, ctx, result);
            break;
        case KqlCombinator.adjacentSibling:
            if (auto s = nextSibling(n, doc, ctx))
                result ~= s;
            break;
        case KqlCombinator.generalSibling:
            collectFollowingSiblings(n, doc, ctx, result);
            break;
    }
}

private void collectDescendants(KdlNode* n, ref NodeContext ctx, ref KdlNode*[] result)
{
    foreach (ref c; n.children)
    {
        result ~= &c;
        collectDescendants(&c, ctx, result);
    }
}

private KdlNode* nextSibling(KdlNode* n, ref KdlDocument doc, ref NodeContext ctx)
{
    KdlNode* par = ctx.parent[cast(size_t) n];
    KdlNode[] arr = par is null ? doc.nodes : par.children;
    foreach (i, ref c; arr)
    {
        if (&c == n)
            return i + 1 < arr.length ? &arr[i + 1] : null;
    }
    return null;
}

private void collectFollowingSiblings(KdlNode* n, ref KdlDocument doc,
    ref NodeContext ctx, ref KdlNode*[] result)
{
    KdlNode* par = ctx.parent[cast(size_t) n];
    KdlNode[] arr = par is null ? doc.nodes : par.children;
    foreach (i, ref c; arr)
    {
        if (&c == n)
        {
            for (size_t j = i + 1; j < arr.length; j++)
                result ~= &arr[j];
            break;
        }
    }
}

private bool matchesGroup(KdlNode* n, const ref KqlMatcherGroup g)
{
    if (g.hasType)
    {
        if (g.typeAnnotation.length == 0)
        {
            if (n.typeAnnotation.length == 0)
                return false; // () requires some type annotation
        }
        else if (n.typeAnnotation != g.typeAnnotation)
            return false;
    }
    if (g.hasName && n.name != g.name)
        return false;
    foreach (ref m; g.accessors)
    {
        if (!matchesAccessorMatcher(n, m))
            return false;
    }
    return true;
}

private bool matchesAccessorMatcher(KdlNode* n, const ref KqlAccessorMatcher m)
{
    if (m.isEmpty)
        return true;
    if (!m.isComparison)
    {
        final switch (m.accessor.kind)
        {
            case KqlAccessorKind.val:
                return m.accessor.index >= 0
                    && cast(size_t) m.accessor.index < n.arguments.length;
            case KqlAccessorKind.prop:
            case KqlAccessorKind.bareProp:
                return n.hasProperty(m.accessor.name);
            case KqlAccessorKind.name:
                return true;
            case KqlAccessorKind.tag:
                return n.typeAnnotation.length > 0;
            case KqlAccessorKind.values:
                return n.arguments.length > 0;
            case KqlAccessorKind.props:
                return n.properties.length > 0;
        }
    }
    return matchesComparison(n, m);
}

private bool matchesComparison(KdlNode* n, const ref KqlAccessorMatcher m)
{
    auto left = accessorValue(n, m.accessor);
    if (left.isNull)
        return false;

    if (m.isTypeMatcher)
        return m.op == KqlOperator.eq
            && left.get.typeAnnotation == m.typeMatcherName;

    auto lv = left.get;
    auto rv = m.value;
    final switch (m.op)
    {
        case KqlOperator.eq:
            return valuesEqual(lv, rv);
        case KqlOperator.ne:
            return !valuesEqual(lv, rv);
        case KqlOperator.gt:
            int c = compareValues(lv, rv);
            return c != unordered && c > 0;
        case KqlOperator.ge:
            int c = compareValues(lv, rv);
            return c != unordered && c >= 0;
        case KqlOperator.lt:
            int c = compareValues(lv, rv);
            return c != unordered && c < 0;
        case KqlOperator.le:
            int c = compareValues(lv, rv);
            return c != unordered && c <= 0;
        case KqlOperator.startsWith:
            return lv.isString() && rv.isString()
                && lv.stringValue.startsWith(rv.stringValue);
        case KqlOperator.endsWith:
            return lv.isString() && rv.isString()
                && lv.stringValue.endsWith(rv.stringValue);
        case KqlOperator.contains:
            return lv.isString() && rv.isString()
                && lv.stringValue.canFind(rv.stringValue);
    }
}

/// The value an accessor resolves to, or empty if it is absent.
private Nullable!KdlValue accessorValue(KdlNode* n, const KqlAccessor acc)
{
    Nullable!KdlValue r;
    final switch (acc.kind)
    {
        case KqlAccessorKind.val:
            if (acc.index >= 0 && cast(size_t) acc.index < n.arguments.length)
                r = n.arguments[cast(size_t) acc.index];
            break;
        case KqlAccessorKind.prop:
        case KqlAccessorKind.bareProp:
            if (auto p = n.getProperty(acc.name))
                r = p.value;
            break;
        case KqlAccessorKind.name:
            r = KdlValue.ofString(n.name);
            break;
        case KqlAccessorKind.tag:
            if (n.typeAnnotation.length)
                r = KdlValue.ofString(n.typeAnnotation);
            break;
        case KqlAccessorKind.values:
        case KqlAccessorKind.props:
            break; // collections cannot be compared
    }
    return r;
}

private static bool isNumeric(const KdlValue v)
{
    return v.kind == KdlValueKind.integer || v.kind == KdlValueKind.floating;
}

/// Value equality per the query spec: the broad type must match ("1" is never
/// coerced to 1), but integers and floats compare numerically, and type
/// annotations are ignored (test them with `= (foo)`).
private bool valuesEqual(const KdlValue a, const KdlValue b)
{
    if (a.kind == KdlValueKind.null_ && b.kind == KdlValueKind.null_)
        return true;
    if (a.kind == KdlValueKind.boolean && b.kind == KdlValueKind.boolean)
        return a.boolValue == b.boolValue;
    if (a.kind == KdlValueKind.string && b.kind == KdlValueKind.string)
        return a.stringValue == b.stringValue;
    if (isNumeric(a) && isNumeric(b))
    {
        if (a.kind == KdlValueKind.floating && b.kind == KdlValueKind.floating
            && a.floatValue.special == KdlFloatSpecial.nan
            && b.floatValue.special == KdlFloatSpecial.nan)
            return true;
        return compareNumeric(a, b) == 0;
    }
    return false;
}

/// Cross-type and unordered comparisons are represented by `int.min`.
private static const int unordered = int.min;

/// Compare two numbers exactly (integers and floats together).
private int compareNumeric(const KdlValue a, const KdlValue b)
{
    KdlDecimal da = a.kind == KdlValueKind.integer ? decimalFromBigInt(a.intValue) : a.floatValue;
    KdlDecimal db = b.kind == KdlValueKind.integer ? decimalFromBigInt(b.intValue) : b.floatValue;
    if (da.special == KdlFloatSpecial.nan || db.special == KdlFloatSpecial.nan)
        return unordered;
    return compareKdlNumbers(da, db);
}

private KdlDecimal decimalFromBigInt(const BigInt v)
{
    KdlDecimal d;
    if (v < 0)
    {
        d.negative = true;
        d.mantissa = to!string(-v);
    }
    else
        d.mantissa = to!string(v);
    return d;
}

/// Order numbers or strings; `unordered` when the kinds do not match.
private int compareValues(const KdlValue a, const KdlValue b)
{
    if (isNumeric(a) && isNumeric(b))
        return compareNumeric(a, b);
    if (a.kind == KdlValueKind.string && b.kind == KdlValueKind.string)
        return a.stringValue < b.stringValue ? -1 : a.stringValue > b.stringValue ? 1 : 0;
    return unordered;
}

version (unittest)
{
    import kdl.types : KdlDocument;

    private string[] names(KdlNode[] ns)
    {
        string[] r;
        foreach (n; ns)
            r ~= n.name;
        return r;
    }

    unittest
    {
        // The example document from QUERY-SPEC.md.
        auto doc = KdlDocument.parseString(`
package {
    name foo
    version "1.0.0"
    dependencies platform=windows {
        winapi "1.0.0" path="./crates/my-winapi-fork"
    }
    dependencies {
        miette "2.0.0" dev=#true integrity=(sri)sha512-deadbeef
    }
}
`);

        assert(names(query(doc, "package >> name")) == ["name"]);
        assert(names(query(doc, "top() > package >> name")) == ["name"]);
        assert(names(query(doc, "dependencies")) == ["dependencies", "dependencies"]);
        assert(names(query(doc, "dependencies[platform]")) == ["dependencies"]);
        assert(names(query(doc, "dependencies[prop(platform)]")) == ["dependencies"]);
        assert(names(query(doc, "dependencies > []")) == ["winapi", "miette"]);
        assert(names(query(doc, "package >> dependencies[prop(platform)] > []")) == ["winapi"]);
        assert(names(query(doc, `package >> version[val() = "1.0.0"]`)) == ["version"]);

        // || unions and dedupes in document order.
        assert(names(query(doc, "dependencies || dependencies")) == ["dependencies", "dependencies"]);
        assert(names(query(doc, "dependencies || dependencies > []")) ==
            ["dependencies", "winapi", "dependencies", "miette"]);
    }

    unittest
    {
        // Sibling combinators.
        auto doc = KdlDocument.parseString("a 1\nb 2\nc 3\n");
        assert(names(query(doc, "a + b")) == ["b"]);
        assert(names(query(doc, "a + c")) == []);
        assert(names(query(doc, "a ++ c")) == ["c"]);
        assert(names(query(doc, "a ++ []")) == ["b", "c"]);
        assert(names(query(doc, "b ++ []")) == ["c"]);
        assert(names(query(doc, "a + []")) == ["b"]);
    }

    unittest
    {
        // Sibling combinators inside children.
        auto doc = KdlDocument.parseString("parent {\n  x\n  y\n}\n");
        assert(names(query(doc, "parent > x + y")) == ["y"]);
        assert(names(query(doc, "parent >> x ++ y")) == ["y"]);
        assert(names(query(doc, "parent > x + z")) == []);
    }

    unittest
    {
        // top() returns only document-root children; top() > [] is equivalent.
        auto doc = KdlDocument.parseString("root {\n  child1\n}\nleaf\n");
        assert(names(query(doc, "top()")) == ["root", "leaf"]);
        assert(names(query(doc, "top() > []")) == ["root", "leaf"]);
        assert(names(query(doc, "top() > root")) == ["root"]);
        assert(names(query(doc, "top() > child1")) == []);
        assert(names(query(doc, "top() > root > child1")) == ["child1"]);
        assert(names(query(doc, "top() >> child1")) == ["child1"]);
    }

    unittest
    {
        auto doc = KdlDocument.parseString(`
(foo)a 1 2 x=1
b "hi" 1.5
c 2.5
d (sri)sha512
e #null
f #true
g #inf
`);

        // Type matchers.
        assert(names(query(doc, "(foo)")) == ["a"]);
        assert(names(query(doc, "()")) == ["a"]);
        assert(names(query(doc, "a[tag() = foo]")) == ["a"]);
        assert(names(query(doc, "[name() = a]")) == ["a"]);

        // Value presence.
        assert(names(query(doc, "[val()]")) == ["a", "b", "c", "d", "e", "f", "g"]);
        assert(names(query(doc, "[val(1)]")) == ["a", "b"]);
        assert(names(query(doc, "[values()]")) == ["a", "b", "c", "d", "e", "f", "g"]);
        assert(names(query(doc, "[props()]")) == ["a"]);

        // Property presence, bare and prop() forms.
        assert(names(query(doc, "[x]")) == ["a"]);
        assert(names(query(doc, "[prop(x)]")) == ["a"]);

        // Value equality (numeric across int/float, annotation-insensitive).
        assert(names(query(doc, "[val() = 1]")) == ["a"]);
        assert(names(query(doc, "[val() = 1.0]")) == ["a"]);
        assert(names(query(doc, "[val(1) = 2]")) == ["a"]);
        assert(names(query(doc, `[val() = "hi"]`)) == ["b"]);
        assert(names(query(doc, "[val() = sha512]")) == ["d"]);
        assert(names(query(doc, "[val() = #null]")) == ["e"]);
        assert(names(query(doc, "[val() = #true]")) == ["f"]);
        assert(names(query(doc, "[val() = #inf]")) == ["g"]);

        // != requires the value to exist and differ.
        assert(names(query(doc, "[val() != 1]")) == ["b", "c", "d", "e", "f", "g"]);
        assert(names(query(doc, "[name() != a]")) == ["b", "c", "d", "e", "f", "g"]);

        // Type-annotation comparison.
        assert(names(query(doc, "[val() = (sri)]")) == ["d"]);

        // Ordering (numbers across int/float, exact decimals, keyword floats).
        assert(names(query(doc, "[val() > 1]")) == ["c", "g"]);
        assert(names(query(doc, "[val() >= 1]")) == ["a", "c", "g"]);
        assert(names(query(doc, "[val() < 1.5]")) == ["a"]);
        assert(names(query(doc, "[val() <= 1.5]")) == ["a"]);

        // String operators.
        assert(names(query(doc, "[val() ^= h]")) == ["b"]);
        assert(names(query(doc, "[val() $= i]")) == ["b"]);
        assert(names(query(doc, "[val() *= i]")) == ["b"]);
        assert(names(query(doc, "[name() ^= b]")) == ["b"]);
    }

    unittest
    {
        // Cross-type comparisons never match.
        auto doc = KdlDocument.parseString("n \"1\" 1\n");
        assert(names(query(doc, "[val() = 1]")) == []); // "1" is not coerced
        assert(names(query(doc, "[val(1) = 1]")) == ["n"]); // the integer arg
        assert(names(query(doc, `[val(0) = "1"]`)) == ["n"]);
        assert(names(query(doc, "[val() > 0]")) == []); // string not orderable
        assert(names(query(doc, "[val(0) ^= 1]")) == []); // ^= needs strings
        assert(names(query(doc, `[val(0) ^= "1"]`)) == ["n"]);
    }

    unittest
    {
        // Dedupe within a single selector (overlapping descendants).
        auto doc = KdlDocument.parseString("a {\n  b {\n    c\n  }\n}\n");
        assert(names(query(doc, "[] >> []")) == ["b", "c"]);
    }

    unittest
    {
        // Empty matcher with descendant/child operators.
        auto doc = KdlDocument.parseString("package {\n  name\n  version {\n    number\n  }\n}\n");
        assert(names(query(doc, "package >> []")) == ["name", "version", "number"]);
        assert(names(query(doc, "package > []")) == ["name", "version"]);
    }

    unittest
    {
        // Chained sibling combinators.
        auto doc = KdlDocument.parseString("a\nb\nc\n");
        assert(names(query(doc, "a + b + c")) == ["c"]);
        assert(names(query(doc, "a ++ b ++ c")) == ["c"]);
        assert(names(query(doc, "a ++ b + c")) == ["c"]);
    }

    unittest
    {
        // All four combinators combined in a single selector (kdl-rs
        // all_combined equivalent).
        auto doc = KdlDocument.parseString(`
foo {
    bar {
        baz {
            foo {
                bar {
                    bar
                }
            }
            bar
            baz
            quux
            other
        }
    }
}
bar
baz
`);
        assert(names(query(doc, "foo >> baz > foo + bar ++ other")) == ["other"]);
    }

    unittest
    {
        // A parsed query can be reused across documents.
        auto q = parseQuery("name");
        auto doc1 = KdlDocument.parseString("package\nname\n");
        auto doc2 = KdlDocument.parseString("name\nversion\n");
        assert(names(query(doc1, q)) == ["name"]);
        assert(names(query(doc2, q)) == ["name"]);
    }

    unittest
    {
        // String operators always fail when either operand is not a string.
        auto doc = KdlDocument.parseString("a 1\nb \"foo\"\n");
        assert(names(query(doc, "[val() ^= 1]")) == []);
        assert(names(query(doc, "[val() $= #true]")) == []);
        assert(names(query(doc, "[val() *= (foo)]")) == []);
        assert(names(query(doc, "[val() ^= \"f\"]")) == ["b"]);
    }
}
