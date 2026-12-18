# KDL-D benchmark suite.
#
# Builds and runs the parse/print throughput benchmarks for all four
# implementations on the official corpus
# (specification/kdl/tests/benchmarks/):
#
#   d       - this repository's kdl-d (dub + ldc2, release build)
#   kdlpkg  - DUB `kdl` package  (dlang-supplemental/kdl-d, dub + ldc2)
#   csharp  - KdlSharp           (dotnet 8 SDK; overrides LangVersion to 12)
#   rust    - kdl-rs             (cargo with the 1.95 toolchain)
#
# Usage:
#   make            # build and run everything (best-of-7)
#   make ITERS=15   # more iterations
#   make d kdlpkg csharp rust clean

ITERS ?= 7
CORPUS := specification/kdl/tests/benchmarks
STANDARD := $(CORPUS)/html-standard.kdl
COMPACT := $(CORPUS)/html-standard-compact.kdl

RUSTUP := $(shell command -v rustup 2>/dev/null)
CARGO := $(if $(RUSTUP),cargo +1.95,cargo)

.PHONY: all d bench-d build-d kdlpkg bench-kdlpkg csharp bench-csharp rust bench-rust clean

all: d kdlpkg csharp rust

## --- kdl-d -------------------------------------------------------------

build-d:
	dub build --config=bench --build=release --compiler=ldc2 --force

bench-d: build-d
	@echo "=== kdl-d ==="
	./kdl-bench $(ITERS)

d: bench-d

## --- DUB `kdl` package (dlang-supplemental/kdl-d) ----------------------

bench-kdlpkg:
	@echo "=== kdl (DUB package, dlang-supplemental/kdl-d) ==="
	cd bench/kdlpkg && dub run --build=release --compiler=ldc2 -- \
		../../$(CORPUS) $(ITERS)

kdlpkg: bench-kdlpkg

## --- KdlSharp (C#) ------------------------------------------------------

bench-csharp:
	@echo "=== KdlSharp (C#) ==="
	cd bench/cs/KdlBench && dotnet run -c Release -p:LangVersion=12 -- \
		../../../$(STANDARD) $(ITERS)

csharp: bench-csharp

## --- kdl-rs (Rust) ------------------------------------------------------

bench-rust:
	@echo "=== kdl-rs (Rust) ==="
	cd bench/rs && $(CARGO) run --release -- ../../$(STANDARD) $(ITERS)
	cd bench/rs && $(CARGO) run --release -- ../../$(COMPACT) $(ITERS)

rust: bench-rust

## --- housekeeping -------------------------------------------------------

clean:
	rm -f kdl-bench
	rm -f bench/kdlpkg/kdl-pkg-bench
	rm -rf bench/kdlpkg/.dub
	rm -rf bench/cs/KdlBench/bin bench/cs/KdlBench/obj
	rm -rf bench/rs/target
