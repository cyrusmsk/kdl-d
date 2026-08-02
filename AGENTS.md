# D parser for KDL

This is the parser project in D language for KDL format.
[KDL](https://kdl.dev/) is a small, pleasant document language with XML-like node semantics that looks like you're invoking a bunch of CLI commands! It's meant to be used both as a serialization format and a configuration language, much like JSON, YAML, or XML. It looks like this:
```
package {
  name my-pkg
  version "1.2.3"

  dependencies {
    // Nodes can have standalone values as well as
    // key/value pairs.
    lodash "^3.2.1" optional=#true alias=underscore
  }

  scripts {
    // "Raw" and dedented multi-line strings are supported.
    message """
      hello
      world
      """
    build #"""
      echo "foo"
      node -c "console.log('hello, world!');"
      echo "foo" > some-file.txt
      """#
  }

  // `\` breaks up a single node across multiple lines.
  the-matrix 1 2 3 \
             4 5 6 \
             7 8 9

  // "Slashdash" comments operate at the node level,
  // with just `/-`.
  /-this-is-commented {
    this entire node {
      is gone
    }
  }
}
```

# Specification

Is available in this website: https://kdl.dev/spec/
Also markdown files in the folder "specification"

# Implementations

In the folder "other_implementations" I saved several code projects in other languages that could be close by "idea" to D and which you could use for inspiration.
Implementation ideas could be taken from these sources.
Folder has projects in C#, Java, Nim and Rust.
Check features that available in these implementations and use them for D.
Languages have similar structure to D (C#, Java), some similar metaprogramming approaches (Nim) and good performance ideas (Rust).

Also this folder contains "sdlite" project - which is fast parser for SDlang in D. And KDL had a lot of inspiration from SDlang.
So use it for ideas of parser implementation in D as well.

# Features

In addition to a spec for KDL itself, there are specifications for a KDL Query Language based on CSS selectors, and a KDL Schema Language loosely based on JSON Schema.

These 2 additions should be optional sub-configurations of the Dub package.
