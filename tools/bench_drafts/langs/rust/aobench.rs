// A port of Syoyo Fujita's aobench (https://github.com/syoyo/aobench), Copyright 2024 Syoyo Fujita,
// under the BSD 3-Clause License (snakehead/tools/bench_drafts/langs/LICENSE-AOBENCH).
#[path = "mt.rs"] mod mt;
use std::ops::{Add, Sub};
use std::time::Instant;
const NAO: usize = 8;
#[derive(Clone, Copy)] struct Vec3 { x: f64, y: f64, z: f64 }
impl Add for Vec3 { type Output = Vec3; fn add(self, o: Vec3) -> Vec3 { Vec3 { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z } } }
impl Sub for Vec3 { type Output = Vec3; fn sub(self, o: Vec3) -> Vec3 { Vec3 { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z } } }
impl Vec3 {
    fn new(x: f64, y: f64, z: f64) -> Vec3 { Vec3 { x, y, z } }
    fn scale(self, s: f64) -> Vec3 { Vec3::new(self.x * s, self.y * s, self.z * s) }
    fn dot(self, o: Vec3) -> f64 { self.x * o.x + self.y * o.y + self.z * o.z }
    fn cross(self, o: Vec3) -> Vec3 { Vec3::new(self.y * o.z - self.z * o.y, self.z * o.x - self.x * o.z, self.x * o.y - self.y * o.x) }
    fn normalized(self) -> Vec3 { let l = self.dot(self).sqrt(); if l > 1.0e-17 { Vec3::new(self.x / l, self.y / l, self.z / l) } else { self } }
}
struct Ray { org: Vec3, dir: Vec3 }
struct Sphere { center: Vec3, radius: f64 }
struct Plane { p: Vec3, n: Vec3 }
struct Isect { t: f64, p: Vec3, n: Vec3, hit: bool }
fn ray_sphere(is: &mut Isect, r: &Ray, s: &Sphere) {
    let rs = r.org - s.center;
    let b = rs.dot(r.dir); let c = rs.dot(rs) - s.radius * s.radius; let d = b * b - c;
    if d > 0.0 { let t = -b - d.sqrt(); if 0.0 < t && t < is.t { is.t = t; is.hit = true; is.p = r.org + r.dir.scale(t); is.n = (is.p - s.center).normalized(); } }
}
fn ray_plane(is: &mut Isect, r: &Ray, pl: &Plane) {
    let d = -pl.p.dot(pl.n); let v = r.dir.dot(pl.n);
    if v.abs() < 1.0e-17 { return; }
    let t = -(r.org.dot(pl.n) + d) / v;
    if 0.0 < t && t < is.t { is.t = t; is.hit = true; is.p = r.org + r.dir.scale(t); is.n = pl.n; }
}
fn ortho_basis(n: Vec3) -> (Vec3, Vec3) {
    let v = if -0.6 < n.x && n.x < 0.6 { Vec3::new(1.0, 0.0, 0.0) } else if -0.6 < n.y && n.y < 0.6 { Vec3::new(0.0, 1.0, 0.0) }
        else if -0.6 < n.z && n.z < 0.6 { Vec3::new(0.0, 0.0, 1.0) } else { Vec3::new(1.0, 0.0, 0.0) };
    let b0 = v.cross(n).normalized();
    (b0, n.cross(b0).normalized())
}
fn trace(is: &mut Isect, r: &Ray, sp: &[Sphere], pl: &Plane) { is.t = 1.0e17; is.hit = false; for s in sp { ray_sphere(is, r, s); } ray_plane(is, r, pl); }
fn ambient_occlusion(rng: &mut mt::Mt, is: &Isect, occ: &mut Isect, sp: &[Sphere], pl: &Plane) -> f64 {
    let p = is.p + is.n.scale(0.0001);
    let (b0, b1) = ortho_basis(is.n); let b2 = is.n;
    let mut occlusion = 0.0;
    for _ in 0..NAO * NAO {
        let theta = rng.random().sqrt(); let phi = 2.0 * std::f64::consts::PI * rng.random();
        let x = phi.cos() * theta; let y = phi.sin() * theta; let z = (1.0 - theta * theta).sqrt();
        let dir = Vec3::new(x * b0.x + y * b1.x + z * b2.x, x * b0.y + y * b1.y + z * b2.y, x * b0.z + y * b1.z + z * b2.z);
        trace(occ, &Ray { org: p, dir }, sp, pl);
        if occ.hit { occlusion += 1.0; }
    }
    ((NAO * NAO) as f64 - occlusion) / (NAO * NAO) as f64
}
fn clampi(f: f64) -> i64 { let i = (f * 255.5) as i64; i.clamp(0, 255) }
fn main() {
    let a: Vec<String> = std::env::args().collect();
    let size: usize = a.get(1).map_or(32, |s| s.parse().unwrap()); let nsub: usize = a.get(2).map_or(2, |s| s.parse().unwrap());
    let (w, h) = (size, size);
    let sp = [Sphere { center: Vec3::new(-2.0, 0.0, -3.5), radius: 0.5 }, Sphere { center: Vec3::new(-0.5, 0.0, -3.0), radius: 0.5 }, Sphere { center: Vec3::new(1.0, 0.0, -2.2), radius: 0.5 }];
    let pl = Plane { p: Vec3::new(0.0, -0.5, 0.0), n: Vec3::new(0.0, 1.0, 0.0) };
    let mut rng = mt::Mt::new(0);
    let start = Instant::now();
    let mut img: Vec<i64> = Vec::new();
    let origin = Vec3::new(0.0, 0.0, 0.0);
    let mut is = Isect { t: 0.0, p: origin, n: origin, hit: false };
    let mut occ = Isect { t: 0.0, p: origin, n: origin, hit: false };
    for y in 0..h { for x in 0..w {
        let mut col = 0.0;
        for v in 0..nsub { for u in 0..nsub {
            let px = (x as f64 + u as f64 / nsub as f64 - w as f64 / 2.0) / (w as f64 / 2.0);
            let py = -(y as f64 + v as f64 / nsub as f64 - h as f64 / 2.0) / (h as f64 / 2.0);
            trace(&mut is, &Ray { org: origin, dir: Vec3::new(px, py, -1.0).normalized() }, &sp, &pl);
            if is.hit { col += ambient_occlusion(&mut rng, &is, &mut occ, &sp, &pl); }
        } }
        img.push(clampi(col / (nsub * nsub) as f64));
    } }
    let elapsed = start.elapsed().as_secs_f64();
    let (mut total, mut weighted) = (0i64, 0i64);
    for (i, &v) in img.iter().enumerate() { total += v; weighted += (i as i64 + 1) * v; }
    println!("aobench {}x{}, {}x{} subsamples\n{} {}\n{} {} {}", size, size, nsub, nsub, total, weighted, img[0], img[img.len() / 2], img[img.len() - 1]);
    eprintln!("render: {:.4} s", elapsed);
}
