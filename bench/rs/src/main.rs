//! Parse throughput benchmark over the official corpus using the vendored
//! kdl-rs checkout.
//!
//! Usage: cargo +1.95 run --release [-- <path-to-kdl> [iterations]]
//! With no arguments, both official benchmark files are measured.

use std::env;
use std::fs;
use std::time::Instant;

fn bench(name: &str, bytes: f64, iters: usize, f: impl Fn()) {
    f(); // warm-up
    let mut best = f64::MAX;
    for _ in 0..iters {
        let start = Instant::now();
        f();
        let d = start.elapsed().as_secs_f64() * 1000.0;
        if d < best {
            best = d;
        }
    }
    println!(
        "{:<36} {:>10.1} ms  {:>9.1} MB/s",
        format!("{}:", name),
        best,
        bytes / 1e6 / (best / 1000.0)
    );
}

fn bench_file(path: &str, iters: usize) {
    let src = fs::read_to_string(path)
        .unwrap_or_else(|e| panic!("cannot read {}: {}", path, e));
    let bytes = src.len() as f64;
    let name = std::path::Path::new(path)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(path);
    bench(&format!("parse {}", name), bytes, iters, || {
        let doc = kdl::KdlDocument::parse(&src).unwrap();
        std::hint::black_box(&doc);
    });
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.len() {
        0 => {
            let base = "specification/kdl/tests/benchmarks";
            bench_file(&format!("{}/html-standard.kdl", base), 5);
            bench_file(&format!("{}/html-standard-compact.kdl", base), 5);
        }
        1 => bench_file(&args[0], 5),
        _ => bench_file(&args[0], args[1].parse().unwrap_or(5)),
    }
}
