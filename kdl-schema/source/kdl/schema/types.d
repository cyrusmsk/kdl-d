module kdl.schema.types;

import kdl.types : KdlNode;
import kdl.value : KdlValue;

/**
 * Thrown when a KDL schema document cannot be interpreted (structural errors,
 * missing `document` root, circular `ref` chains, ...).
 */
class KdlSchemaException : Exception
{
    this(string msg, string file = __FILE__, size_t line = __LINE__,
        Throwable next = null)
    {
        super(msg, file, line, next);
    }
}

/**
 * Base class for schema validation rules.
 *
 * A rule can apply to three kinds of subject: a value (prop/value checks), a
 * node (node-level checks), or a plain string (name validations). The default
 * implementation reports the rule as satisfied, so a rule that does not apply
 * to a particular subject simply passes.
 */
abstract class ValidationRule
{
    abstract string ruleName() const;

    /// A human-readable description of what the rule expects.
    string expected() const
    {
        return ruleName;
    }

    bool validateValue(const KdlValue v) const { return true; }
    bool validateNode(const KdlNode n) const { return true; }
    bool validateString(string s) const { return true; }
}

struct SchemaTitle
{
    string text;
    string lang;
}

struct SchemaDescription
{
    string text;
    string lang;
}

struct SchemaLink
{
    string url;
    string rel;
    string lang;
}

struct SchemaAuthor
{
    string name;
    string orcid;
    SchemaLink[] links;
}

struct SchemaLicense
{
    string name;
    string spdx;
    SchemaLink[] links;
}

/**
 * The `info` child of `document` describes the schema itself.
 */
struct SchemaInfo
{
    SchemaTitle[] titles;
    SchemaDescription[] descriptions;
    SchemaAuthor[] authors;
    SchemaAuthor[] contributors;
    SchemaLink[] links;
    SchemaLicense[] licenses;
    string schemaVersion;
    string published;
    string publishedTime;
    string modified;
    string modifiedTime;
}

/**
 * A `value` definition: constrains the number of values on a node and/or
 * applies validation rules to each value.
 */
struct SchemaValue
{
    bool hasMin;
    long min;
    bool hasMax;
    long max;
    string description;
    string id;
    string refQuery;
    ValidationRule[] rules;
}

/**
 * A `prop` definition. An unnamed prop (no key value) applies to every
 * property of its parent.
 */
struct SchemaProperty
{
    string key;
    bool hasKey;
    bool required;
    string description;
    string id;
    string refQuery;
    ValidationRule[] rules;
}

/**
 * A `children` definition constraining the direct children of a node.
 */
struct SchemaChildren
{
    SchemaNode[] nodes;
    ValidationRule[] nodeNameValidations;
    bool hasOtherNodesAllowed;
    bool otherNodesAllowed;
    string description;
    string id;
    string refQuery;
}

/**
 * A `node` definition. An unnamed node (no name value) applies to every child
 * of its parent. `rules` may contain count constraints (`min`/`max`), which
 * bound how many children of the parent may match this definition.
 */
struct SchemaNode
{
    string name;
    bool hasName;
    string description;
    string id;
    string refQuery;
    SchemaValue values;
    bool hasValues;
    SchemaProperty[] properties;
    SchemaChildren children;
    bool hasChildren;
    ValidationRule[] nodeNameValidations;
    ValidationRule[] propNameValidations;
    ValidationRule[] rules;
    bool hasOtherPropsAllowed;
    bool otherPropsAllowed;
}

/**
 * A `tag` definition: what tags are allowed and which nodes they may appear
 * on.
 */
struct SchemaTag
{
    string name;
    string refQuery;
    SchemaNode[] nodes;
    ValidationRule[] nodeNameValidations;
    bool hasOtherNodesAllowed;
    bool otherNodesAllowed;
}

/**
 * Named definitions referenced by `ref="..."` queries, keyed by `id`.
 */
struct SchemaDefinitions
{
    SchemaNode[string] nodeDefinitions;
    SchemaProperty[string] propertyDefinitions;
    SchemaValue[string] valueDefinitions;
    SchemaChildren[string] childrenDefinitions;
    SchemaTag[string] tagDefinitions;
}

/**
 * A parsed KDL schema.
 */
struct SchemaDocument
{
    SchemaInfo info;
    SchemaNode[] nodes;
    SchemaTag[] tags;
    SchemaDefinitions definitions;
    bool hasDefinitions;
    ValidationRule[] nodeNameValidations;
    ValidationRule[] tagNameValidations;
    bool otherNodesAllowed;
    bool otherTagsAllowed;
    bool hasOtherNodesAllowed;
    bool hasOtherTagsAllowed;
}

/**
 * A single validation failure.
 */
struct ValidationError
{
    string path;
    string ruleName;
    string message;
}

/**
 * The result of validating a document against a schema.
 */
struct ValidationResult
{
    ValidationError[] errors;

    bool isValid() const
    {
        return errors.length == 0;
    }

    /**
     * Render all errors as `[ruleName] path: message` lines.
     */
    string formatErrors() const
    {
        import std.array : appender;
        import std.format : format;
        auto buf = appender!string;
        foreach (e; errors)
            buf.put("[%s] %s: %s\n".format(e.ruleName, e.path, e.message));
        return buf.data;
    }
}
