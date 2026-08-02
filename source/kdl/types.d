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
 * A parsed KDL document: the top level collection of nodes.
 */
struct KdlDocument
{
    KdlNode[] nodes;
    KdlVersion kdlVersion = KdlVersion.v2;
    string filename;
}

/**
 * A key/value property of a node, in declaration order.
 */
struct KdlProperty
{
    string key;
    KdlValue value;
    Location position;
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
}
