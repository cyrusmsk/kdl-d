# KDL-D Roadmap & Task List

D parser for KDL (https://kdl.dev). KDL v2 first, then optional sub-packages for
Query and Schema, then v1 support, then performance.

Corpus: `specification/kdl/tests/test_cases` — 338 inputs = 243 round-trip
(`expected_kdl/<name>.kdl`) + 95 must-fail (`*_fail.kdl`). Exact-string
pretty-printer round-trip is the conformance test.

Toolchain: dub + ldc2 (LDC at /Users/cyrus_msk/Documents/Files/Software/ldc-osx-arm64).
Numbers: arbitrary precision (`std.bigint.BigInt` for ints, exact-significand
`KdlDecimal` for floats) — required by corpus (`0xABCDEF0123456789abcdef`,
`1.23E-1000`).

---

## Phase 1 — Core KDL v2 parser + printer ✅ DONE (338/338 corpus tests pass)

- [x] P1.1 Package scaffolding
  - [x] Convert `dub.json` to a library with `library`/`app`/`unittest` configurations
  - [x] Create `source/kdl/` + umbrella `package.d` re-exporting core modules
  - [x] `source/app.d` demo CLI (parses a file, prints pretty KDL)
- [x] P1.2 Core types
  - [x] `errors.d`: `KdlParseException : Exception` w/ `Location` (file, line, column, offset)
  - [x] `types.d`: `KdlDocument`, `KdlNode`, `KdlProperty`, `Location`, `KdlVersion` (structs)
  - [x] `value.d`: `KdlValue` tagged struct — kinds `null_|boolean|integer|floating|string` + optional `(type)` annotation
  - [x] `number.d`: integer via `std.bigint.BigInt` (dec/hex via ctor; `0b`/`0o` manual accumulation); `KdlDecimal { special, negative, mantissa, hasExponent, exponent }`; parse + format
  - [x] `identifier.d`: identifier-char / whitespace / newline classification; `isValidBareIdentifier` (+ keyword disambiguation)
- [x] P1.3 Lexer (`lexer.d`)
  - [x] Byte-based scanner → materialized `Token[]` (random access for parser `peek(n)`)
  - [x] Swallow non-newline whitespace, `//` comments, nested `/* */`, `\` line continuations
  - [x] Emit `Newline` tokens; `Slashdash` token consumes its own trailing whitespace/comments/newlines
  - [x] Quoted strings + escapes (`\n \r \t \\ \" \b \f \s`, `\u{1..6 hex}`, `\` whitespace-escapes)
  - [x] `"""` multiline strings with dedent-by-closing-line-prefix; `#`-hashed raw strings (single + multi-line)
  - [x] Identifier scanning + disallowed keywords (`true/false/null/inf/-inf/nan` bare → error in v2)
  - [x] Number scanning per v2 ABNF (sign, `.`, exponent, `_` separators, `0x/0o/0b`), number-followed-by-ident-char rejection
  - [x] `#true/#false/#null/#inf/#-inf/#nan` keyword tokens; `( ) { } = ;` tokens; `eof`
- [x] P1.4 Parser (`parser.d`)
  - [x] Recursive descent over token array; `document → nodes`
  - [x] `node`: optional `(type)`, name, args/props loop, children block, node-terminator enforcement (`newline|;|eof|}`)
  - [x] Property vs argument disambiguation (identifier followed by `=`)
  - [x] Slashdash skipping for node / arg / prop / children block; single real children block (2nd → error)
  - [x] Value parsing: `type?` + string/number/keyword; slashdash-after-type → error
  - [x] Errors → `KdlParseException` with position
- [x] P1.5 Printer (`printer.d`) — implements test-suite translation rules
  - [x] Comments removed, empty lines removed, trailing newline (even for empty docs), 4-space indents
  - [x] Props deduped (rightmost wins) + alphabetized + `key=value`
  - [x] Args in order; identifiers unquoted unless they must be; strings re-escaped as plain quoted
  - [x] Ints → decimal; floats → preserved E-notation (`1.0e-10`→`1.0E-10`, `1e10`→`1E+10`) or plain form (`0.0`, `11.0`)
  - [x] `(type)` annotations preserved (node, arg, prop)
- [x] P1.6 Test runner + green
  - [x] `test/official_test_runner.d`: walk corpus; `*_fail` must throw; others round-trip byte-identical to `expected_kdl/`
  - [x] Run `dub test`; get all 338 passing

## Phase 2 — Public API polish ✅ DONE
- [x] P2.1 `KdlDocument.parseString`, `parseFile`, `tryParseString`, `tryParseFile`; public `KdlParseResult { doc, error, isSuccess }`
- [x] P2.2 UTF-8 BOM stripping in `parseDocument`/`decodeUtf8Input`; UTF-16/32 rejection; version marker already handled (`tryVersionMarker` → `doc.kdlVersion`)
- [x] P2.3 DOM convenience: `getProperty` (rightmost) / `hasProperty`; `KdlValue` typed accessors returning `Nullable!T` (`asBool/asLong/asDouble/asBigInt/asString`) + `isX` helpers; `KdlDecimal.toDouble` (strtod-based saturation)
- [x] P2.4 DOM mutation/builders: `KdlNode` ctors + `addArgument`/`addProperty`/`addChild`; `KdlDocument.addNode`; deep-copy `dup()`; structural `opEquals`
- [x] P2.5 `KdlPrinterSettings` (indent/newline/useSemicolons/printVersionMarker/omitEmptyChildren/sortProperties); `kdlToText(doc, settings)` defaults byte-identical to corpus; `kdlToInlineText(node)`

> Note: LDC's `-unittest` runtime skips `main` when any `unittest` blocks exist, so
> `test/official_test_runner.d` runs the corpus from both `main` and a `unittest`
> block; `dub test` = unit tests + all 338 corpus cases.

## Phase 3 — `kdl-query` sub-package ✅ DONE
- [x] P3.1 Dub sub-package `kdl-query/` (`dub.json`, modules under `source/kdl/query/`); root `dub.json` lists `subPackages`
- [x] P3.2 Query AST (`types.d`): tagged structs — `KqlQuery`/`KqlSelector`/`KqlMatcherGroup`/`KqlAccessorMatcher`/`KqlAccessor`; enums `KqlCombinator` (`> >> + ++`), `KqlAccessorKind` (name/val/prop/bareProp/values/props/tag), `KqlOperator` (`= != > < >= <= ^= $= *=`)
- [x] P3.3 Query parser (`parser.d`): recursive descent; `KqlParseException` (Location); `parseQuery`/`tryParseQuery`; `top()` only as first matcher; RHS = KDL literal or `(type)`
- [x] P3.4 Evaluator (`evaluator.d`): `query(doc, q)` / `query(doc, string)`; document order + dedupe (kdl-rs style, pointer identity); top() anchored at document; exact numeric comparison via `compareKdlNumbers`
- [x] P3.5 Tests: QUERY-SPEC.md example document + combinators/accessors/operators/type matchers/`||` dedupe; `cd kdl-query && dub test` green

> Core addition: `compareKdlNumbers` (exact, arbitrary-exponent, ±inf aware) in `source/kdl/number.d`.
> Query value semantics: broad-kind strict ("1" != 1), but int/float compare numerically, type annotations ignored in `=` (use `= (foo)`); ordering on numbers (incl. `#inf`/`#-inf`, `#nan` unordered) and strings.

## Phase 4 — `kdl-schema` sub-package (SCHEMA-SPEC.md)
- [x] P4.1 Dub sub-package `kdl-schema/` depending on root + `kdl-query`
- [x] P4.2 Schema data model: document/info/node/prop/value/children/tag/definitions + validations
- [x] P4.3 Schema parser (KDL document → schema model)
- [x] P4.4 Validator engine: rules (required, enum, type, format, modulo, min/max, pattern, ref)
- [x] P4.5 `ValidationResult`/`ValidationError`; `ref` resolution via query (circular-ref detection)
- [x] P4.6 Tests (examples from SCHEMA-SPEC.md)

## Phase 5 — KDL v1 support ✅ DONE
- [x] P5.1 v1 lexer differences: bare `true/false/null` keywords; no `#` keywords; v1
  newline/whitespace sets (VT excluded, BOM anywhere); literal newlines in strings;
  `\s`/`\/` escape split; `"""` gated to v2; `r"…"`/`r#"…"#` raw strings (v1-only);
  `#` legal in identifiers, `<`/`>` excluded. Numbers identical in both versions
  (`_` separators allowed in v1 too).
- [x] P5.2 v1 parser differences: keyword→value mapping per version (`true/false/null`
  booleans/null, `inf/-inf/nan` plain strings); defensive fail on `#inf`-style tokens
  under v1
- [x] P5.3 Version selection: explicit version param through `lex`/`parseDocument`/
  `KdlDocument.parse*`; `/- kdl-version N` marker detection (`detectVersionMarker`,
  error-tolerant prefix lexing); auto-detect (`parseDocumentAuto`, `*Auto` variants:
  marker → strict, else try v2 then v1, rethrow v2 error)
- [x] P5.4 v1 printer mode: bare `true/false/null`, `<`/`>`-containing strings
  re-quoted, float specials throw under v1; round-trip parse→print→re-parse equality

## Phase 6 — KDL-test check ✅ DONE
- [x] P6.1 `kdl-decoder` sub-package (`source/app.d`): KDL on stdin → kdl-test JSON protocol on stdout; non-zero exit on invalid input. Protocol details: two-level `{type, value}` entries for args/props, exact decimal expansion of numbers (BigInt ints get `.0`, E-notation floats fully expanded, trailing fractional zeros trimmed), keyword floats `inf`/`-inf`/`nan`, absent type annotation = JSON null vs quoted-empty annotation `("")` = empty string
- [x] P6.2 `test/run_kdl_test.sh`: builds kdl-test from source (`other_implementations/kdl-test-source`, cargo +1.95) and runs it against our decoder — **336/336 pass** (241 valid JSON-compare + 95 invalid must-fail)


## Phase 7 — Performance (in progress)
- [x] P7.1 `bench/benchmark.d` + `dub build --config=bench` (`kdl-bench [iters]`);
  parse/print MB/s over `specification/kdl/tests/benchmarks/` (html-standard,
  html-standard-compact). Reference harnesses: kdl-rs
  `examples/bench_official.rs` (cargo +1.95), KdlSharp `bench/cs/KdlBench`
  (dotnet 8, `-p:LangVersion=12`).
- [x] P7.2 Zero-copy/lazy lexer (round 2): `Token` slimmed from 136 to 88 bytes
  (`TokenKind` is `ubyte`-backed; per-token `Location` removed — positions are
  materialized on demand by the parser via its monotonic line cursor, fed by
  the lexer's table through package-level `lexFull`/`LexResult`). A full lazy
  forward-range lexer remains optional.
- [ ] P7.3 Bump-allocator/arena for per-node arrays — attempted fixed-chunk
  reservation in `parseNodes`, reverted: it also fires for every children
  block (1024-node reserve each) and cost tens of GB on html-standard. The
  remaining win (per-node argument/property small arrays) still needs a real
  arena design that keeps GC-visible results.
- [x] P7.4 Fast-path char skipping: escape-free ASCII strings sliced directly from
  source; monotonic line cursor replaces per-token binary search in `locationAt`.
- [x] P7.5 Compared against C# (KdlSharp) and Rust (kdl-rs) on html-standard corpus:
  see bench results below.

Round 2 benchmarks (Apple M1 Pro, ldc2 release, best-of-7, two consecutive runs
agreed within ~3%):

| scenario | round 1 | round 2 (Token slimming + lazy locations) | KdlSharp | kdl-rs |
|---|---|---|---|---|
| parse html-standard | 29.0 MB/s | **46.5–47.0 MB/s (+61%)** | 23.0 MB/s | 2.4 MB/s |
| parse compact | 51.8 MB/s | **57.7–59.5 MB/s (+12%)** | 20.9 MB/s | 2.5 MB/s |
| print html-standard | 150.2 MB/s | 151 MB/s (unchanged) | — | — |
| print compact | 122.3 MB/s | 125 MB/s (unchanged) | — | — |

GC note: html-standard parse now peaks at ~830 MB GC heap for a 21 MB file
(5.24M tokens), down from >1 GB; the failed chunk-reserve experiment peaked
at 40 GB before being reverted.

Remaining hotspots: per-node argument/property array growth and conservative
GC mark scans of the token stream — the honest P7.3 arena work.


---

## Cross-cutting
- [ ] `.editorconfig` (LF, tabs, UTF-8) matching D community standard
- [ ] CI workflow (`dub test` on ldc/dmd matrix) once repo is a git repo
- [ ] README with usage + feature matrix (core/query/schema/v1/v2)
