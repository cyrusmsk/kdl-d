module kdl.schema.validator;

import kdl.schema.rules;
import kdl.schema.types;
import kdl.types : KdlDocument, KdlNode, KdlProperty;
import kdl.value : KdlValue, KdlValueKind;

import std.conv : to;

/**
 * Validate a KDL document against a parsed schema.
 */
ValidationResult validateDocument(KdlDocument doc, const SchemaDocument schema)
{
    Validator v;
    return v.validate(doc, schema);
}

private struct Validator
{
    ValidationError[] errors;

    ValidationResult validate(KdlDocument doc, const SchemaDocument schema)
    {
        // top-level node-name validations apply to the string
        foreach (ref n; doc.nodes)
        {
            foreach (rule; schema.nodeNameValidations)
                if (!rule.validateString(n.name))
                    recordError("document", rule.ruleName,
                        "Node name '" ~ n.name ~ "' does not satisfy " ~ rule.expected);

            if (n.typeAnnotation.length)
                foreach (rule; schema.tagNameValidations)
                    if (!rule.validateString(n.typeAnnotation))
                        recordError("document", rule.ruleName,
                            "Tag '" ~ n.typeAnnotation ~ "' does not satisfy " ~ rule.expected);
        }

        foreach (ref n; doc.nodes)
            validateTopNode(n, schema, "document");

        return ValidationResult(errors);
    }

    // ----- node validation -----

    void validateTopNode(const ref KdlNode node, const SchemaDocument schema, string path)
    {
        const(SchemaNode)* match;
        foreach (i, ref sn; schema.nodes)
            if (sn.hasName && sn.name == node.name)
            {
                match = &sn;
                break;
            }

        if (match is null)
        {
            if (schema.otherNodesAllowed)
                return;
            recordError(path, "unexpected-node", "Node '" ~ node.name ~ "' is not allowed");
            return;
        }

        validateNode(node, *match, path, schema, true);
    }

    void validateNode(
        const ref KdlNode node,
        const ref SchemaNode sn,
        string path,
        const SchemaDocument schema,
        bool dispatchTags)
    {
        // Tag dispatch: if this node carries a tag, the tag's schema (if any)
        // takes over node definition.
        if (dispatchTags && node.typeAnnotation.length)
        {
            foreach (ref st; schema.tags)
            {
                if (st.name.length == 0 || st.name == node.typeAnnotation)
                {
                    const(SchemaNode)* tagMatch;
                    foreach (ref tn; st.nodes)
                        if (tn.hasName && tn.name == node.name)
                        {
                            tagMatch = &tn;
                            break;
                        }
                    if (tagMatch !is null)
                    {
                        validateNode(node, *tagMatch, path, schema, false);
                        return;
                    }
                    if (st.nodes.length)
                    {
                        // the tag is defined, but not on this node
                        if (!(st.hasOtherNodesAllowed && st.otherNodesAllowed))
                            recordError(path, "unexpected-node",
                                "Node '" ~ node.name ~ "' is not allowed with tag '"
                                ~ node.typeAnnotation ~ "'");
                        return;
                    }
                    // tag allowed generally; fall through to normal rules
                    break;
                }
            }
            // no matching tag definition
            bool hasDef;
            foreach (ref st; schema.tags)
                if (st.name.length == 0 || st.name == node.typeAnnotation)
                {
                    hasDef = true;
                    break;
                }
            if (!hasDef && !schema.otherTagsAllowed)
            {
                recordError(path, "unexpected-tag",
                    "Tag '" ~ node.typeAnnotation ~ "' is not allowed");
                return;
            }
        }

        string nodePath = path ~ "/" ~ node.name;

        // node-name validations declared on this node apply to the string
        foreach (rule; sn.nodeNameValidations)
            if (!rule.validateString(node.name))
                recordError(nodePath, rule.ruleName,
                    "Node name '" ~ node.name ~ "' does not satisfy " ~ rule.expected);

        // node-level rules (node tags, ...)
        foreach (rule; sn.rules)
            if (!rule.validateNode(node))
                recordError(nodePath, rule.ruleName,
                    "Node does not satisfy " ~ rule.expected);

        // values
        if (sn.hasValues)
        {
            if (sn.values.hasMin && node.arguments.length < sn.values.min)
                recordError(nodePath, "min-values",
                    "Node has fewer than " ~ to!string(sn.values.min) ~ " value(s)");
            if (sn.values.hasMax && node.arguments.length > sn.values.max)
                recordError(nodePath, "max-values",
                    "Node has more than " ~ to!string(sn.values.max) ~ " value(s)");

            foreach (ref v; node.arguments)
                foreach (rule; sn.values.rules)
                    if (!rule.validateValue(v))
                        recordError(nodePath, rule.ruleName,
                            "Value '" ~ valueToString(v) ~ "' does not satisfy " ~ rule.expected);
        }

        // properties
        bool propsAllowed = sn.hasOtherPropsAllowed && sn.otherPropsAllowed;

        string[string] seenProps;
        foreach (ref p; node.properties)
        {
            if (p.key in seenProps)
            {
                recordError(nodePath, "unexpected-property",
                    "Property '" ~ p.key ~ "' appears more than once");
                continue;
            }
            seenProps[p.key] = "";

            const(SchemaProperty)* propMatch;
            foreach (i, ref sp; sn.properties)
                if (sp.hasKey && sp.key == p.key)
                {
                    propMatch = &sp;
                    break;
                }

            if (propMatch is null)
            {
                if (!propsAllowed)
                    recordError(nodePath, "unexpected-property",
                        "Property '" ~ p.key ~ "' is not allowed");
                continue;
            }

            validateProp(p, *propMatch, nodePath, sn);
        }

        // required properties
        foreach (ref sp; sn.properties)
            if (sp.required && !(sp.key in seenProps))
                recordError(nodePath, "required-property",
                    "Required property '" ~ sp.key ~ "' is missing");

        // children
        if (sn.hasChildren)
        {
            // count constraints on the child node definitions
            foreach (ref cn; sn.children.nodes)
            {
                long count;
                foreach (ref c; node.children)
                    if (cn.hasName && c.name == cn.name)
                        count++;

                foreach (rule; cn.rules)
                {
                    if (auto m = cast(MinRule) rule)
                    {
                        if (count < m.getCount())
                            recordError(nodePath, "min",
                                "Expected at least " ~ to!string(m.getCount()) ~ " '"
                                ~ cn.name ~ "' node(s), found " ~ to!string(count));
                    }
                    else if (auto x = cast(MaxRule) rule)
                    {
                        if (count > x.getCount())
                            recordError(nodePath, "max",
                                "Expected at most " ~ to!string(x.getCount()) ~ " '"
                                ~ cn.name ~ "' node(s), found " ~ to!string(count));
                    }
                }
            }

            string[string] seenNodes;
            foreach (ref c; node.children)
            {
                if (c.name in seenNodes)
                    continue;
                seenNodes[c.name] = "";

                // anonymous node schemas apply to every child
                foreach (ref anon; sn.children.nodes)
                    if (!anon.hasName)
                        validateNode(c, anon, nodePath, schema, true);

                const(SchemaNode)* childMatch;
                foreach (i, ref cn; sn.children.nodes)
                    if (cn.hasName && cn.name == c.name)
                    {
                        childMatch = &cn;
                        break;
                    }

                if (childMatch is null)
                {
                    bool allowed = sn.children.hasOtherNodesAllowed && sn.children.otherNodesAllowed;
                    if (!allowed)
                        recordError(nodePath, "unexpected-node",
                            "Node '" ~ c.name ~ "' is not allowed");
                    continue;
                }

                validateNode(c, *childMatch, nodePath, schema, true);
            }
        }
        else if (node.children.length)
        {
            recordError(nodePath, "unexpected-node",
                "Node '" ~ node.children[0].name ~ "' has children, but no children are allowed");
        }
    }

    void validateProp(
        const ref KdlProperty p,
        const ref SchemaProperty sp,
        string nodePath,
        const ref SchemaNode sn)
    {
        string propPath = nodePath ~ "/@" ~ p.key;

        // prop-name validations declared on this node apply to the key string
        foreach (rule; sn.propNameValidations)
            if (!rule.validateString(p.key))
                recordError(propPath, rule.ruleName,
                    "Property name '" ~ p.key ~ "' does not satisfy " ~ rule.expected);

        foreach (rule; sp.rules)
            if (!rule.validateValue(p.value))
                recordError(propPath, rule.ruleName,
                    "Property value '" ~ valueToString(p.value) ~ "' does not satisfy "
                    ~ rule.expected);
    }

    // ----- errors -----

    void recordError(string path, string ruleName, string message)
    {
        errors ~= ValidationError(path, ruleName, message);
    }
}

/// Render a KDL value to a short string for error messages.
string valueToString(const KdlValue v)
{
    switch (v.kind)
    {
    case KdlValueKind.string:
        return v.stringValue;
    case KdlValueKind.integer:
        return to!string(v.intValue);
    case KdlValueKind.floating:
        return to!string(v.floatValue.toDouble());
    case KdlValueKind.boolean:
        return v.boolValue ? "true" : "false";
    case KdlValueKind.null_:
        return "null";
    default:
        return "";
    }
}
