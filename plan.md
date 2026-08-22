# Phase 5 — KDL v1 Support: Implementation Plan

Reference facts established from SPEC_v1.md + kdl4j (`Kdl1Lexer`, `Kdl1CharHelper`,
`Kdl1Parser`, `Kdl1PrinterContext`):

| Area | v1 (target) | v2 (current) |
|---|---|---|
| Keywords | bare `true`/`false`/`null`; `inf`/`-inf`/`nan` are ordinary identifiers; no `#` keywords | `#true`…`#nan`; bare keywords rejected |
| Newlines | CR LF CRLF NEL(U+0085) FF(U+000C) LS PS — **VT(U+000B) excluded** (frozen spec quirk) | includes VT |
| Whitespace | v2 set **plus BOM U+FEFF anywhere** | BOM only at file start |
| Strings | literal newlines **allowed** in quoted/raw strings; no `"""`; no `\`-ws continuation in strings; escapes have `\/`, lack `\s` | multiline `"""`; `\s`; no `\/`; no literal newlines |
| Raw strings | **require `r` prefix**: `r"…"`, `r#"…"#` (single scanner, newlines allowed) | `#"…"#`, `#"""…"""#` |
| Identifier chars | additionally exclude `<` `>`; **allow `#`** | allows `< >`, excludes `#` |
| Numbers | identical (underscores **allowed** — stale note in todo.md P5.1 will be corrected) | — |

## Tasks

### T1. `identifier.d` — version-aware character classes
Add `import kdl.types : KdlVersion` (no import cycle: types.d imports only
errors/value). Give all four functions a trailing `KdlVersion version =
KdlVersion.v2` default parameter so every existing call site keeps compiling:

- `isNewlineChar`: drop VT (0x0B) for v1
- `isWhitespaceChar`: add FEFF (0xFEFF) for v1
- `isIdentifierChar`: exclude `<` and `>` for v1 (FEFF excluded via ws-rule)
- `isValidBareIdentifier`: reject only `true/false/null` as keywords for v1
  (`inf/-inf/nan` become legal identifiers)

Unit tests per delta.

### T2. `lexer.d` — version plumbing + newline/whitespace deltas
`lex(src, filename = null, version = V2)`; `Lexer` gains a `version` field plus
local `isWsDchar/isNlDchar` shims; replace classifier call sites (nextToken,
whitespaceToken, slashdashToken, esclineToken, consumeEscapedWhitespace,
readLinePrefix, wsRunContainsNewline, isNewlineByte, consumeIdentChars,
isAsciiIdentChar). BOM: keep `pos == 0` special-case for v2, allow anywhere for
v1. VT under v1 falls through to "unexpected character". Tests: each v1 newline
kind, VT error, BOM mid-file.

### T3. `lexer.d` — v1 strings
`stringToken`: multiline branch gated to v2. `singleLineQuotedString`: permit
literal newlines for v1 (delete the throw; line accounting is offset-based);
`\` + whitespace → hard error for v1 (no escaped-whitespace concept);
`appendEscape` / `resolveStringEscapes` become version-dependent (`\s`
v2-only, `\/` v1-only). Tests: `\/` accepted v1/rejected v2, `\s` inverse,
newline-in-string, `"""` in v1 lexes as adjacent empty + content strings.

### T4. `lexer.d` — v1 raw strings + `#`
`nextToken` case `'#'`: dispatch to `hashToken` for v2; for v1 treat `#` as an
identifier start char (it is a legal v1 identifier character). New case `r`:
for v1 when followed by `"` or `#` → new `rawStringToken` (consume `r`, count
`#`s, require `"`, scan to matching `"####…` close; literal newlines allowed;
no escape processing); otherwise fall through to identifier lexing. `hashToken`
stays v2-only. Tests: `r"..\""`, `r#"q"#`, `r##"x"##`, bare `r` identifier,
`red` identifier.

### T5. `lexer.d` — v1 keywords
`identifierToken`/`checkKeywords`: under v1, text `true/false/null` → emit
`TokenKind.keyword` (text kept verbatim, parser maps it); `inf/-inf/nan` pass
through as identifiers (skip the v2 rejection). The `-inf` sign path in
`signOrDotToken` becomes a plain v1 identifier via the same checkKeywords.
Tests: token kinds for `n true false null inf -inf nan` under both versions.

### T6. `parser.d` — version threading + value mapping
Public `parseDocument(src, filename = null, version = V2)` overload; `Parser`
gains `version`; `doc.kdlVersion` initialized from the parameter before nodes
are parsed (a `/- kdl-version N` marker still overrides — documents
self-describe). `parseValue` keyword switch: `nan/inf/-inf` gated to v2 with a
defensive fail under v1. Tests: v1 doc `node true x=null y=inf` → boolean/null/
string("inf"); same input fails under v2.

### T7. Version selection API (explicit / marker / auto-detect)
- Overloads: `parseDocument(src, filename, version)`; `KdlDocument.parseString/
  parseFile/tryParseString/tryParseFile` version overloads; `*Auto` variants.
- `detectVersionMarker(src) → Nullable!KdlVersion` in parser.d: skip BOM/
  linespace/comments, match `/- kdl-version [12]` + terminator.
- Auto semantics: marker → parse strictly as that version; else try v2, on
  failure try v1; if both fail rethrow the v2 error (primary). Result
  `.kdlVersion` reflects the version actually used.
- Tests: unmarked v1 doc auto-parses (`a true`), unmarked v2 doc auto-parses
  (`a #true`), marked docs forced, garbage input reports the v2 error.

### T8. `printer.d` — v1 mode
Thread `KdlVersion` through `kdlToText` (uses `doc.kdlVersion`),
`printNode`, `printValue`, `printBareOrQuoted`, `isBareIdentifier` (lex with
the document's version). `kdlToInlineText(node, version = V2)` optional param.
Null/boolean words become version-dependent (`null` vs `#null`). Float
specials (`inf/nan`) under v1 throw `Exception` like kdl4j's unsupported
operations. Existing escaping is already v1-safe (no `\s` or `\/` emitted).
Tests: string value "true" prints quoted in both versions; `a<b` bare in v2 /
quoted in v1; round-trip parse → print → re-parse equality for v1 docs.

### T9. Regression sweep + docs
Root `dub test` 338/338 corpus + unit tests; `kdl-query`, `kdl-schema`,
`kdl-decoder` unit tests green; `test/run_kdl_test.sh` 336/336 (decoder uses
default v2). Mine kdl4j `Kdl1LexerTest`/`Kdl1ParserRoundTripTest` for any extra
edge cases worth adding. Update todo.md: tick P5.1–P5.4, correct the stale
"no `_` in numbers" note.
