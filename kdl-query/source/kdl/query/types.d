module kdl.query.types;

import kdl.value : KdlValue;

/**
 * AST types for the KDL Query Language, mirroring the grammar in
 * `specification/kdl/QUERY-SPEC.md` (the "next" revision).
 *
 * Following the style of the core `kdl` package, the AST is a set of plain
 * tagged structs: each node kind is a `struct` whose fields are only
 * meaningful for the relevant `kind`/flags, and matching is done with
 * `final switch` over the enums.
 */

/**
 * How the matcher groups of a selector are related.
 */
enum KqlCombinator
{
    child, // ">"
    descendant, // ">>"
    adjacentSibling, // "+"
    generalSibling, // "++"
}

/**
 * What an accessor inside `[ ... ]` addresses.
 */
enum KqlAccessorKind
{
    val, // val(n): the n-th argument
    prop, // prop(name): property with key `name`
    name, // name(): the node name
    tag, // tag(): the type annotation
    values, // values(): presence of any argument
    props, // props(): presence of any property
    bareProp, // a bare identifier, shorthand for prop(<identifier>)
}

/**
 * A single accessor with its optional parameter.
 *
 * `index` is only meaningful for `val`; `name` only for `prop` and `bareProp`.
 */
struct KqlAccessor
{
    KqlAccessorKind kind;
    long index;
    string name;
}

/**
 * A comparison operator inside an accessor matcher.
 */
enum KqlOperator
{
    eq, // "="
    ne, // "!="
    gt, // ">"
    ge, // ">="
    lt, // "<"
    le, // "<="
    startsWith, // "^="
    endsWith, // "$="
    contains, // "*="
}

/**
 * One `[ ... ]` matcher.
 *
 * Three shapes are possible:
 *  - `[]` — `isEmpty` is true, matches any element;
 *  - `[accessor]` — a presence check (`isComparison` is false);
 *  - `[accessor op value]` — a comparison (`isComparison` is true).
 *
 * For a type-annotation comparison `[accessor = (foo)]`, `isTypeMatcher` is
 * true and `typeMatcherName` holds `foo`.
 */
struct KqlAccessorMatcher
{
    bool isEmpty;
    bool isComparison;
    KqlAccessor accessor;
    KqlOperator op;
    KdlValue value;
    bool isTypeMatcher;
    string typeMatcherName;
}

/**
 * One "matchers" group: an optional type matcher, an optional node name, and
 * any number of accessor matchers.
 *
 * `isTop` marks the `top()` filter, which is only valid as the first group of
 * a selector.
 */
struct KqlMatcherGroup
{
    bool isTop;
    bool hasType; // `()` or `(foo)`
    string typeAnnotation;
    bool hasName;
    string name;
    KqlAccessorMatcher[] accessors;
}

/**
 * One selector: a first group followed by `(combinator, group)` pairs.
 */
struct KqlSelector
{
    KqlMatcherGroup first;
    KqlCombinator[] combinators;
    KqlMatcherGroup[] rest;
}

/**
 * A parsed query: the selectors joined by `||`.
 */
struct KqlQuery
{
    KqlSelector[] selectors;
}
