module kdl.schema.schema_tests;

// Ported from KdlSharp's SchemaTests (SchemaParserTests,
// SchemaValidatorTests, SchemaRefResolutionTests), adapted to the kdl-d API.

import kdl.schema;
import kdl.schema.rules;
import kdl.schema.types;
import kdl.types : KdlDocument;

import std.algorithm : map, sort, canFind;
import std.array : array;
import std.conv : to;
import std.exception : assertThrown;

bool hasRule(const ref SchemaNode n, string name)
{
    foreach (r; n.rules)
        if (r.ruleName == name)
            return true;
    return false;
}

bool hasRule(const ref SchemaProperty p, string name)
{
    foreach (r; p.rules)
        if (r.ruleName == name)
            return true;
    return false;
}

bool hasRule(const ref SchemaValue v, string name)
{
    foreach (r; v.rules)
        if (r.ruleName == name)
            return true;
    return false;
}

private static string ruleNames(const ValidationRule[] rules)
{
    import std.array : appender;
    auto buf = appender!string;
    buf.put('[');
    foreach (i, r; rules)
    {
        if (i)
            buf.put(", ");
        buf.put(r.ruleName);
    }
    buf.put(']');
    return buf.data;
}

// ================= parser tests =================

unittest
{
    // Parse_MinimalSchema_Success
    auto schema = parseSchema(`
document {
    info {
        title "Test Schema"
    }
}`);

    assert(schema.info.titles.length == 1);
    assert(schema.info.titles[0].text == "Test Schema");
}

unittest
{
    // Parse_SchemaWithNodeDefinition_Success
    auto schema = parseSchema(`
document {
    info {
        title "Package Schema"
    }
    node "package" {
        prop "name" {
            required #true
        }
        prop "version" {
            required #true
        }
    }
}`);

    assert(schema.nodes.length == 1);
    assert(schema.nodes[0].name == "package");
    assert(schema.nodes[0].properties.length == 2);

    auto nameProp = schema.nodes[0].properties[0];
    assert(nameProp.key == "name");
    assert(nameProp.required);

    auto versionProp = schema.nodes[0].properties[1];
    assert(versionProp.key == "version");
    assert(versionProp.required);
}

unittest
{
    // Parse_SchemaWithValues_Success
    auto schema = parseSchema(`
document {
    info {
        title "Config Schema"
    }
    node "setting" {
        value {
            min 1
            max 3
        }
    }
}`);

    auto sn = schema.nodes[0];
    assert(sn.hasValues);
    assert(sn.values.hasMin && sn.values.min == 1);
    assert(sn.values.hasMax && sn.values.max == 3);
}

unittest
{
    // Parse_SchemaWithChildren_Success
    auto schema = parseSchema(`
document {
    info {
        title "Nested Schema"
    }
    node "parent" {
        children {
            node "child" {
                prop "id"
            }
        }
    }
}`);

    auto sn = schema.nodes[0];
    assert(sn.hasChildren);
    assert(sn.children.nodes.length == 1);
    assert(sn.children.nodes[0].name == "child");
    assert(sn.children.nodes[0].properties.length == 1);
    assert(sn.children.nodes[0].properties[0].key == "id");
}

unittest
{
    // Parse_SchemaWithStringValidations_Success
    auto schema = parseSchema(`
document {
    info {
        title "String Validation Schema"
    }
    node "user" {
        prop "name" {
            min-length 3
            max-length 50
            pattern "^[a-zA-Z]+$"
        }
    }
}`);

    auto prop = schema.nodes[0].properties[0];
    assert(prop.rules.length == 3, ruleNames(prop.rules));
    assert(hasRule(prop, "min-length"));
    assert(hasRule(prop, "max-length"));
    assert(hasRule(prop, "pattern"));
}

unittest
{
    // Parse_SchemaWithNumberValidations_Success
    auto schema = parseSchema(`
document {
    info {
        title "Number Validation Schema"
    }
    node "config" {
        prop "port" {
            ">" 1024
            "<=" 65535
        }
    }
}`);

    auto prop = schema.nodes[0].properties[0];
    assert(prop.rules.length == 2, ruleNames(prop.rules));
    assert(hasRule(prop, ">"));
    assert(hasRule(prop, "<="));
}

unittest
{
    // Parse_SchemaWithTypeValidation_Success
    auto schema = parseSchema(`
document {
    info {
        title "Type Schema"
    }
    node "data" {
        prop "value" {
            type "string"
        }
    }
}`);

    assert(hasRule(schema.nodes[0].properties[0], "type"));
}

unittest
{
    // Parse_SchemaWithEnumValidation_Success
    auto schema = parseSchema(`
document {
    info {
        title "Enum Schema"
    }
    node "setting" {
        prop "mode" {
            enum "dev" "test" "prod"
        }
    }
}`);

    assert(hasRule(schema.nodes[0].properties[0], "enum"));
}

unittest
{
    // Parse_SchemaWithInfoMetadata_Success
    auto schema = parseSchema(`
document {
    info {
        title "Full Info Schema"
        description "A complete schema with all metadata"
        version "1.0.0"
        author "Alice"
        author "Bob"
        license "MIT"
        link "https://example.com" rel="documentation"
    }
}`);

    assert(schema.info.titles[0].text == "Full Info Schema");
    assert(schema.info.descriptions[0].text == "A complete schema with all metadata");
    assert(schema.info.schemaVersion == "1.0.0");
    assert(schema.info.authors.length == 2);
    assert(schema.info.authors[0].name == "Alice");
    assert(schema.info.authors[1].name == "Bob");
    assert(schema.info.licenses.length == 1);
    assert(schema.info.licenses[0].name == "MIT");
    assert(schema.info.links.length == 1);
    assert(schema.info.links[0].url == "https://example.com");
    assert(schema.info.links[0].rel == "documentation");
}

unittest
{
    // Parse_SchemaWithOtherNodesAllowed_Success
    auto schema = parseSchema(`
document {
    info {
        title "Permissive Schema"
    }
    other-nodes-allowed #true
}`);

    assert(schema.otherNodesAllowed);
}

unittest
{
    // Parse_SchemaWithOtherNodesNotAllowed_Success
    auto schema = parseSchema(`
document {
    info {
        title "Strict Schema"
    }
    other-nodes-allowed #false
    node "allowed"
}`);

    assert(!schema.otherNodesAllowed);
}

unittest
{
    // Parse_SchemaWithTags_Success
    auto schema = parseSchema(`
document {
    info {
        title "Tag Schema"
    }
    tag "important" {
        node "task"
    }
}`);

    assert(schema.tags.length == 1);
    assert(schema.tags[0].name == "important");
}

unittest
{
    // Parse_SchemaWithMultipleNodes_Success
    auto schema = parseSchema(`
document {
    info {
        title "Multi-Node Schema"
    }
    node "config"
    node "data"
    node "metadata"
}`);

    assert(schema.nodes.length == 3);
    assert(schema.nodes[0].name == "config");
    assert(schema.nodes[1].name == "data");
    assert(schema.nodes[2].name == "metadata");
}

unittest
{
    // Parse_SchemaWithPropertyDescriptions_Success
    auto schema = parseSchema(`
document {
    info {
        title "Described Schema"
    }
    node "user" description="User entity" {
        prop "name" description="User's full name"
    }
}`);

    assert(schema.nodes[0].description == "User entity");
    assert(schema.nodes[0].properties[0].description == "User's full name");
}

unittest
{
    // Parse_SchemaWithFormatValidation_Success
    auto schema = parseSchema(`
document {
    info {
        title "Format Schema"
    }
    node "user" {
        prop "email" {
            format "email"
        }
        prop "website" {
            format "url"
        }
    }
}`);

    assert(hasRule(schema.nodes[0].properties[0], "format"));
    assert(hasRule(schema.nodes[0].properties[1], "format"));
}

unittest
{
    // Parse_SchemaWithoutDocumentNode_Throws
    assertThrown!KdlSchemaException(
        parseSchema(`
info {
    title "Invalid Schema"
}`));
}

unittest
{
    // Parse_EmptyDocument_Success
    auto schema = parseSchema(`
document {
    info {
        title "Empty Schema"
    }
}`);

    assert(schema.nodes.length == 0);
    assert(!schema.otherNodesAllowed);
}

unittest
{
    // Parse_SchemaWithModuloValidation_Success
    auto schema = parseSchema(`
document {
    info {
        title "Modulo Schema"
    }
    node "even" {
        prop "value" {
            % 2
        }
    }
}`);

    assert(hasRule(schema.nodes[0].properties[0], "%"));
}

unittest
{
    // Parse_SchemaWithMinMaxRules_Success
    auto schema = parseSchema(`
document {
    info {
        title "MinMax Schema"
    }
    node "list" {
        min 1
        max 10
    }
}`);

    assert(hasRule(schema.nodes[0], "min"));
    assert(hasRule(schema.nodes[0], "max"));
}

// ================= validator tests =================

unittest
{
    // Validate_EmptyDocument_WithPermissiveSchema_Success
    auto schema = parseSchema(`document { other-nodes-allowed #true }`);
    auto doc = KdlDocument.parseString("");
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
    assert(result.errors.length == 0);
}

unittest
{
    // Validate_WithRequiredProperty_Missing_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "required-prop" {
            required #true
        }
    }
}`);
    auto doc = KdlDocument.parseString("node");
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors.length == 1);
    assert(result.errors[0].ruleName == "required-property");
}

unittest
{
    // Validate_WithRequiredProperty_Present_Success
    auto schema = parseSchema(`
document {
    node "node" {
        prop "required-prop" {
            required #true
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node required-prop="value"`);
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // Validate_ValueWithMinLength_TooShort_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            min-length 5
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop="ab"`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "min-length");
}

unittest
{
    // Validate_ValueWithMinLength_LongEnough_Success
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            min-length 5
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop="abcdef"`);
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // Validate_ValueWithPattern_Matching_Success
    auto schema = parseSchema(`
document {
    node "node" {
        prop "email" {
            pattern "^[^@]+@[^@]+\\.[^@]+$"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node email="test@example.com"`);
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // Validate_ValueWithPattern_NotMatching_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "email" {
            pattern "^[^@]+@[^@]+\\.[^@]+$"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node email="not-an-email"`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "pattern");
}

unittest
{
    // Validate_ValueCount_BelowMin_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        value {
            min 2
            max 5
        }
    }
}`);
    auto doc = KdlDocument.parseString("node 1");
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "min-values");
}

unittest
{
    // Validate_ValueCount_AboveMax_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        value {
            min 2
            max 5
        }
    }
}`);
    auto doc = KdlDocument.parseString("node 1 2 3 4 5 6");
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "max-values");
}

unittest
{
    // Validate_ValueCount_WithinRange_Success
    auto schema = parseSchema(`
document {
    node "node" {
        value {
            min 2
            max 5
        }
    }
}`);
    auto doc = KdlDocument.parseString("node 1 2 3");
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // Validate_UnexpectedNode_WithStrictSchema_Fails
    auto schema = parseSchema(`
document {
    node "expected"
}`);
    auto doc = KdlDocument.parseString(`
expected
unexpected
`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    bool found;
    foreach (e; result.errors)
        if (e.ruleName == "unexpected-node")
            found = true;
    assert(found);
}

unittest
{
    // Validate_ComplexSchema_Success
    auto schema = parseSchema(`
document {
    node "package" {
        prop "name" {
            required #true
        }
        prop "version" {
            required #true
        }
        children {
            node "author" {
                value { min 1 max 1 }
            }
            node "description" {
                value { min 1 max 1 }
            }
            other-nodes-allowed #false
        }
    }
}`);
    auto doc = KdlDocument.parseString(`
package name="my-app" version="1.0.0" {
    author "Alice"
    description "A test app"
}
`);
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // FormatErrors_DisplaysAllErrors
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop1" {
            required #true
        }
        prop "prop2" {
            required #true
        }
    }
}`);
    auto doc = KdlDocument.parseString("node");
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors.length == 2);

    auto formatted = result.formatErrors;
    assert(formatted.canFind("prop1"));
    assert(formatted.canFind("prop2"));
}

unittest
{
    // Validate_TypeRule_WithMatchingTypeAnnotation_Success
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            type "string"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop=(string)"value"`);
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // Validate_TypeRule_WithMismatchedTypeAnnotation_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            type "string"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop=(number)42`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "type");
}

unittest
{
    // Validate_TypeRule_WithoutTypeAnnotation_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            type "string"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop="value"`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "type");
}

unittest
{
    // Validate_TagRule_WithMatchingTagAnnotation_Success
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            tag "custom-tag"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop=(custom-tag)"value"`);
    auto result = validateDocument(doc, schema);
    assert(result.isValid);
}

unittest
{
    // Validate_TagRule_WithMismatchedTagAnnotation_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            tag "expected-tag"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop=(wrong-tag)"value"`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "tag");
}

unittest
{
    // Validate_TagRule_WithoutTagAnnotation_Fails
    auto schema = parseSchema(`
document {
    node "node" {
        prop "prop" {
            tag "expected-tag"
        }
    }
}`);
    auto doc = KdlDocument.parseString(`node prop="value"`);
    auto result = validateDocument(doc, schema);

    assert(!result.isValid);
    assert(result.errors[0].ruleName == "tag");
}

// ================= ref resolution tests =================

unittest
{
    // Parse_SchemaWithDefinitions_Success
    auto schema = parseSchema(`
document {
    info {
        title "Schema with Definitions"
    }
    definitions {
        node "common-string" id="common-string" {
            type "string"
            min-length 1
            max-length 100
        }
        prop "common-id" id="common-id" {
            required #true
            type "string"
        }
    }
    node "user" {
        prop "id" {
            required #true
        }
        prop "name" {
            min-length 1
        }
    }
}`);

    assert(schema.hasDefinitions);
    assert(schema.definitions.nodeDefinitions.length == 1);
    assert(("common-string" in schema.definitions.nodeDefinitions) !is null);
    assert(("common-id" in schema.definitions.propertyDefinitions) !is null);
}

unittest
{
    // Parse_SchemaWithRefInDefinitions_StoresDefinitions
    auto schema = parseSchema(`
document {
    info {
        title "Ref Example"
    }
    definitions {
        value id="positive-int" {
            type "integer"
            ">"  0
        }
        prop "id-prop" id="id-prop" {
            required #true
            type "string"
            pattern "^[a-z0-9-]+$"
        }
    }
}`);

    assert(schema.hasDefinitions);
    auto posInt = schema.definitions.valueDefinitions["positive-int"];
    assert(hasRule(posInt, "type"));
    assert(hasRule(posInt, ">"));

    auto idProp = schema.definitions.propertyDefinitions["id-prop"];
    assert(idProp.required);
    assert(hasRule(idProp, "type"));
    assert(hasRule(idProp, "pattern"));
}

unittest
{
    // Parse_ComplexSchemaWithMultipleDefinitions_Success
    auto schema = parseSchema(`
document {
    info {
        title "Complex Schema"
        version "1.0.0"
    }
    definitions {
        node "base-entity" id="base-entity" {
            prop "id" {
                required #true
                type "string"
            }
            prop "created" {
                type "datetime"
            }
        }
        children "audit-fields" id="audit-fields" {
            node "created-by"
            node "updated-by"
        }
    }
    node "user" {
        prop "id" {
            required #true
        }
        prop "name" {
            required #true
        }
        children {
            node "role"
        }
    }
}`);

    assert(schema.hasDefinitions);
    assert(("base-entity" in schema.definitions.nodeDefinitions) !is null);
    assert(("audit-fields" in schema.definitions.childrenDefinitions) !is null);
    assert(schema.nodes.length == 1);
    assert(schema.nodes[0].name == "user");
}

unittest
{
    // Parse_SchemaWithNestedDefinitions_ParsesCorrectly
    auto schema = parseSchema(`
document {
    info {
        title "Nested Definitions"
    }
    definitions {
        node "entity" id="entity" {
            prop "id" {
                required #true
                type "string"
            }
            children {
                node "metadata" {
                    prop "version" {
                        type "integer"
                    }
                }
            }
        }
    }
    node "document" {
        prop "title" {
            required #true
        }
    }
}`);

    assert(schema.hasDefinitions);
    auto entityDef = schema.definitions.nodeDefinitions["entity"];
    assert(entityDef.properties.length == 1);
    assert(entityDef.hasChildren);
    assert(entityDef.children.nodes.length == 1);
}

unittest
{
    // Parse_SchemaWithValueDefinition_Success
    auto schema = parseSchema(`
document {
    info {
        title "Value Definition Example"
    }
    definitions {
        value id="port-range" {
            type "integer"
            ">"  1024
            "<=" 65535
        }
    }
    node "server" {
        prop "port" {
            required #true
        }
    }
}`);

    assert(schema.hasDefinitions);
    auto portRange = schema.definitions.valueDefinitions["port-range"];
    assert(portRange.rules.length == 3, ruleNames(portRange.rules));
}

unittest
{
    // Parse_SchemaWithChildrenDefinition_Success
    auto schema = parseSchema(`
document {
    info {
        title "Children Definition Example"
    }
    definitions {
        children id="address-fields" {
            node "street" {
                prop "line1" { required #true }
                prop "line2"
            }
            node "city" { required #true }
            node "postal-code" { required #true }
        }
    }
}`);

    assert(schema.hasDefinitions);
    auto addressFields = schema.definitions.childrenDefinitions["address-fields"];
    assert(addressFields.nodes.length == 3);
}

unittest
{
    // Parse_SchemaDefinitionsWithDuplicateIds_UsesLast
    auto schema = parseSchema(`
document {
    info {
        title "Duplicate IDs"
    }
    definitions {
        node "first" id="my-id" {
            prop "a"
        }
        node "second" id="my-id" {
            prop "b"
        }
    }
}`);

    assert(schema.hasDefinitions);
    assert(("my-id" in schema.definitions.nodeDefinitions) !is null);
    auto def = schema.definitions.nodeDefinitions["my-id"];
    assert(def.name == "second");
}

unittest
{
    // Parse_DefinitionsWithoutIds_NotAddedToDictionary
    auto schema = parseSchema(`
document {
    info {
        title "No IDs"
    }
    definitions {
        node "unnamed" {
            prop "field"
        }
    }
}`);

    assert(!schema.hasDefinitions);
}

unittest
{
    // Parse_EmptyDefinitionsBlock_ReturnsNull
    auto schema = parseSchema(`
document {
    info {
        title "Empty Definitions"
    }
    definitions {
    }
}`);

    assert(!schema.hasDefinitions);
}

unittest
{
    // Parse_NodeWithRefToDefinition_MergesProperties
    auto schema = parseSchema(`
document {
    info {
        title "Ref Resolution Test"
    }
    definitions {
        node "base-entity" id="base-entity" {
            prop "id" {
                required #true
                type "string"
            }
            prop "created" {
                type "datetime"
            }
        }
    }
    node "user" ref="definitions > node[id=\"base-entity\"]" {
        prop "name" {
            required #true
        }
    }
}`);

    assert(schema.nodes.length == 1);
    auto userNode = schema.nodes[0];
    assert(userNode.name == "user");

    assert(userNode.properties.length == 3, "got " ~ to!string(userNode.properties.length));
    bool hasName, hasId, hasCreated;
    foreach (p; userNode.properties)
    {
        if (p.key == "name" && p.required)
            hasName = true;
        if (p.key == "id" && p.required)
            hasId = true;
        if (p.key == "created")
            hasCreated = true;
    }
    assert(hasName);
    assert(hasId);
    assert(hasCreated);
}

unittest
{
    // Parse_NodeWithRefToDefinition_LocalOverridesRef
    auto schema = parseSchema(`
document {
    info {
        title "Override Test"
    }
    definitions {
        node "base" id="base" {
            prop "field" {
                type "string"
            }
        }
    }
    node "derived" ref="definitions > node[id=\"base\"]" {
        prop "field" {
            required #true
            type "integer"
        }
    }
}`);

    auto derivedNode = schema.nodes[0];
    assert(derivedNode.properties.length == 1);
    assert(derivedNode.properties[0].key == "field");
    assert(derivedNode.properties[0].required);
    assert(hasRule(derivedNode.properties[0], "type"));
}

unittest
{
    // Parse_PropertyWithRef_MergesValidationRules
    auto schema = parseSchema(`
document {
    info {
        title "Property Ref Test"
    }
    definitions {
        prop "validated-string" id="validated-string" {
            type "string"
            min-length 1
            max-length 255
        }
    }
    node "config" {
        prop "name" ref="definitions > prop[id=\"validated-string\"]" {
            required #true
        }
    }
}`);

    auto nameProp = schema.nodes[0].properties[0];
    assert(nameProp.key == "name");
    assert(nameProp.required);
    assert(hasRule(nameProp, "type"));
    assert(hasRule(nameProp, "min-length"));
    assert(hasRule(nameProp, "max-length"));
}

unittest
{
    // Parse_ChildrenWithRef_MergesNodes
    auto schema = parseSchema(`
document {
    info {
        title "Children Ref Test"
    }
    definitions {
        children id="common-children" {
            node "metadata" {
                prop "version"
            }
            node "timestamps" {
                prop "created"
                prop "updated"
            }
        }
    }
    node "entity" {
        children ref="definitions > children[id=\"common-children\"]" {
            node "data" {
                prop "value"
            }
        }
    }
}`);

    auto entityNode = schema.nodes[0];
    assert(entityNode.hasChildren);

    auto names = entityNode.children.nodes.map!(n => n.name).array.sort.array;
    assert(names == ["data", "metadata", "timestamps"], names.to!string);
}

unittest
{
    // Parse_ChainedRefs_ResolvesCorrectly
    auto schema = parseSchema(`
document {
    info {
        title "Chained Ref Test"
    }
    definitions {
        node "level1" id="level1" {
            prop "a"
        }
        node "level2" id="level2" ref="definitions > node[id=\"level1\"]" {
            prop "b"
        }
    }
    node "final" ref="definitions > node[id=\"level2\"]" {
        prop "c"
    }
}`);

    auto finalNode = schema.nodes[0];
    assert(finalNode.properties.length == 3, "got " ~ to!string(finalNode.properties.length));
    auto keys = finalNode.properties.map!(p => p.key).array.sort.array;
    assert(keys == ["a", "b", "c"], keys.to!string);
}

unittest
{
    // Circular references terminate idempotently (no infinite recursion),
    // matching the self-describing official kdl-schema.kdl example.
    auto schema = parseSchema(`
document {
    info {
        title "Circular Ref Test"
    }
    definitions {
        node "a" id="a" ref="definitions > node[id=\"b\"]" {
            prop "x"
        }
        node "b" id="b" ref="definitions > node[id=\"a\"]" {
            prop "y"
        }
    }
    node "test" ref="definitions > node[id=\"a\"]"
}`);

    assert(schema.nodes.length == 1);
    // test inherits a (x), and a inherited b (y); union settles.
    auto keys = schema.nodes[0].properties.map!(p => p.key).array.sort.array;
    assert(keys == ["x", "y"], keys.to!string);
}

unittest
{
    // Parse_ValueWithRef_MergesConstraints
    auto schema = parseSchema(`
document {
    info {
        title "Value Ref Test"
    }
    definitions {
        value id="positive-int" {
            type "integer"
            ">"  0
        }
    }
    node "config" {
        value ref="definitions > value[id=\"positive-int\"]" {
            "<=" 100
        }
    }
}`);

    auto configNode = schema.nodes[0];
    assert(configNode.hasValues);

    auto valueRules = configNode.values.rules;
    assert(hasRule(configNode.values, "type"));
    assert(hasRule(configNode.values, ">"));
    assert(hasRule(configNode.values, "<="));
}

// ================= spec extras =================

unittest
{
    // other-tags-allowed, tag-names, node-names, prop-names
    auto schema = parseSchema(`
document {
    other-tags-allowed #true
    node-names {
        min-length 2
    }
    tag-names {
        max-length 10
    }
    node "app" {
        prop-names {
            min-length 1
        }
        node-names {
            max-length 5
        }
        prop "port" {
            type "number"
        }
    }
}`);

    assert(schema.otherTagsAllowed);
    assert(schema.nodeNameValidations.length == 1);
    assert(schema.tagNameValidations.length == 1);
    assert(schema.nodes[0].propNameValidations.length == 1);
    assert(schema.nodes[0].nodeNameValidations.length == 1);
}

unittest
{
    // node-names validation applies to document nodes at validation time
    auto schema = parseSchema(`
document {
    node-names {
        min-length 3
    }
    node "long" {}
}`);

    auto doc = KdlDocument.parseString("ab");
    auto result = validateDocument(doc, schema);
    assert(!result.isValid);

    bool found;
    foreach (e; result.errors)
        if (e.ruleName == "min-length")
            found = true;
    assert(found);
}

unittest
{
    // numeric ordering rules on values validate at runtime
    auto schema = parseSchema(`
document {
    node "config" {
        prop "port" {
            ">" 1024
            "<=" 65535
        }
    }
}`);

    assert(validateDocument(KdlDocument.parseString("config port=2048"), schema).isValid);
    assert(!validateDocument(KdlDocument.parseString("config port=512"), schema).isValid);
    assert(!validateDocument(KdlDocument.parseString("config port=70000"), schema).isValid);
}

unittest
{
    // modulo rule validates at runtime
    auto schema = parseSchema(`
document {
    node "even" {
        prop "value" {
            % 2
        }
    }
}`);

    assert(validateDocument(KdlDocument.parseString("even value=4"), schema).isValid);
    assert(!validateDocument(KdlDocument.parseString("even value=5"), schema).isValid);
}

unittest
{
    // child node min/max counts are enforced
    auto schema = parseSchema(`
document {
    node "list" {
        children {
            node "item" {
                min 2
                max 3
            }
        }
    }
}`);

    assert(validateDocument(KdlDocument.parseString("list {\n item 1\n}"), schema).isValid == false);
    assert(validateDocument(KdlDocument.parseString("list {\n item 1\n item 2\n}"), schema).isValid);
    assert(validateDocument(KdlDocument.parseString("list {\n item 1\n item 2\n item 3\n item 4\n}"), schema).isValid == false);
}

unittest
{
    // unexpected child node is rejected when children are specified
    auto schema = parseSchema(`
document {
    node "parent" {
        children {
            node "known"
        }
    }
}`);

    assert(validateDocument(KdlDocument.parseString("parent { known }"), schema).isValid);
    assert(!validateDocument(KdlDocument.parseString("parent { unknown }"), schema).isValid);
}

unittest
{
    // unexpected property rejected by default, allowed via other-props-allowed
    auto strict = parseSchema(`
document {
    node "n" {
        prop "known"
    }
}`);
    assert(validateDocument(KdlDocument.parseString("n known=1 unknown=2"), strict).isValid == false);

    auto permissive = parseSchema(`
document {
    node "n" {
        other-props-allowed #true
        prop "known"
    }
}`);
    assert(validateDocument(KdlDocument.parseString("n known=1 unknown=2"), permissive).isValid);
}

unittest
{
    // format rule validates common formats, unknown formats pass
    auto schema = parseSchema(`
document {
    node "user" {
        prop "email" {
            format "email"
        }
        prop "anything" {
            format "mystery-format"
        }
    }
}`);

    assert(validateDocument(KdlDocument.parseString("user email=\"a@b.com\" anything=\"x\""), schema).isValid);
    assert(!validateDocument(KdlDocument.parseString("user email=\"not-an-email\" anything=\"x\""), schema).isValid);
}

unittest
{
    // The official self-describing kdl-schema.kdl example must parse without
    // crashing. It contains circular references (e.g. `children id=validations`
    // referencing `node tag id=value-tag-node` which references back), which a
    // throw-on-cycle implementation rejects. Resolution here is idempotent:
    // each query is resolved once, cycles are cut, and the tree stays finite.
    import std.file : exists;
    import std.path : buildPath, dirName;

    string fixture = buildPath(dirName(__FILE_FULL_PATH__),
        "..", "..", "..", "..",
        "specification", "kdl", "examples", "kdl-schema.kdl");
    assert(exists(fixture), "fixture not found: " ~ fixture);

    auto schema = parseSchemaFile(fixture);

    // every node definition parsed, and the tree (with resolved refs) is finite
    auto names = collectNodeNames(schema.nodes);
    assert(names.length > 0);
    // refs got expanded: the `validations` children block pulled into
    // node-names/children nodes, and the circular back-reference stayed bounded
    assert(canFind(names, "tag"));
    assert(canFind(names, "node"));
}

// Collect all node names reachable from the top-level node definitions.
private string[] collectNodeNames(const ref SchemaNode[] nodes)
{
    import std.array : appender;
    auto names = appender!(string[]);
    foreach (ref n; nodes)
    {
        names.put(n.name);
        if (n.hasChildren)
            names.put(collectNodeNames(n.children.nodes));
    }
    return names.data;
}
