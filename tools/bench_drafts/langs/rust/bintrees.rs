// binary-trees after the Computer Language Benchmarks Game's program, under its Revised BSD
// license: Copyright (c) 2004-2008 Brent Fulgham, 2005-2025 Isaac Gouy (snakehead/tools/bench_drafts/langs/LICENSE-BENCHMARKS-GAME).
use std::time::Instant;
struct Node { left: Option<Box<Node>>, right: Option<Box<Node>> }
fn make(d: u32) -> Box<Node> { if d == 0 { Box::new(Node { left: None, right: None }) } else { Box::new(Node { left: Some(make(d - 1)), right: Some(make(d - 1)) }) } }
fn check(n: &Node) -> i64 { match (&n.left, &n.right) { (Some(l), Some(r)) => 1 + check(l) + check(r), _ => 1 } }
fn main() {
    let n: u32 = std::env::args().nth(1).map_or(10, |s| s.parse().unwrap());
    let min_depth = 4; let max_depth = std::cmp::max(min_depth + 2, n);
    let start = Instant::now();
    let stretch = max_depth + 1;
    println!("stretch tree of depth {}\t check: {}", stretch, check(&make(stretch)));
    let long_lived = make(max_depth);
    let mut d = min_depth;
    while d <= max_depth {
        let iters = 1i64 << (max_depth - d + min_depth);
        let mut total = 0;
        for _ in 0..iters { total += check(&make(d)); }
        println!("{}\t trees of depth {}\t check: {}", iters, d, total);
        d += 2;
    }
    println!("long lived tree of depth {}\t check: {}", max_depth, check(&long_lived));
    eprintln!("time: {:.4} s", start.elapsed().as_secs_f64());
}
