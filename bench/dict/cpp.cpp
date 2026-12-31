// SPDX-License-Identifier: MIT
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>
using i64 = std::int64_t;
template <class T> static inline void sink(T const& v) { asm volatile("" : : "g"(&v) : "memory"); }
static std::vector<i64> shuffled(i64 n, i64 x) {
    std::vector<i64> o(n);
    for (i64 i = 0; i < n; ++i) o[i] = i;
    for (i64 i = n - 1; i > 0; --i) { x = (x * 1103515245 + 12345) % 2147483648; std::swap(o[i], o[x % (i + 1)]); }
    return o;
}
struct PairHash {
    size_t operator()(const std::pair<i64, i64>& p) const {
        std::uint64_t h = std::uint64_t(p.first) * 0x9E3779B97F4A7C15ull;
        h ^= std::uint64_t(p.second) + 0x9E3779B97F4A7C15ull + (h << 6) + (h >> 2);
        return h;
    }
};
static i64 klen(i64 k) { return k & 7; }
static i64 klen(const std::string& k) { return k.size(); }
static i64 klen(const std::pair<i64, i64>& k) { return k.first; }
template <class K, class H, class Make>
static void bench(i64 n, const std::string& ops, i64 target, Make make) {
    using D = std::unordered_map<K, i64, H>;
    D d;
    for (i64 i = 0; i < n; ++i) d[make(i)] = i;
    std::vector<K> hits, misses, stream;
    for (i64 i : shuffled(n, 1)) hits.push_back(make(i));
    for (i64 i : shuffled(n, 2)) misses.push_back(make(i + n));
    for (i64 i : shuffled(n * 4, 3)) stream.push_back(make(i % n));
    i64 warm = 0;
    for (auto& k : hits) warm += d.at(k);
    for (auto& k : misses) if (d.count(k)) ++warm;
    for (auto& k : stream) warm += d.at(k);
    std::printf("sum warm %lld\n", (long long)warm);
    i64 reps = target / n; if (reps < 1) reps = 1;
    size_t at = 0;
    while (at < ops.size()) {
        size_t end = ops.find(',', at); if (end == std::string::npos) end = ops.size();
        std::string op = ops.substr(at, end - at); at = end + 1;
        i64 r = reps;
        if (op == "count") { r = reps / 4; if (r < 1) r = 1; }
        else if ((op == "insert" || op == "copy" || op == "del") && n >= 100000) r = 1;
        for (int timed = 0; timed < 2; ++timed) {
            i64 rr = r;
            if (!timed) { rr = r / 5; if (rr == 0 && n < 100000) rr = 1; }
            i64 s = 0;
            auto t0 = std::chrono::steady_clock::now();
#define LOOP for (i64 rep = 0; rep < rr; ++rep, sink(d))
            if (op == "get_hit") { LOOP for (auto& k : hits) { auto it = d.find(k); s += it == d.end() ? 0 : it->second; } }
            else if (op == "get_miss") { LOOP for (auto& k : misses) { auto it = d.find(k); s += it == d.end() ? 1 : it->second; } }
            else if (op == "read") { LOOP for (auto& k : hits) s += d.at(k); }
            else if (op == "write") { LOOP for (auto& k : hits) d[k] = rep; }
            else if (op == "in_hit") { LOOP for (auto& k : hits) { if (d.count(k)) ++s; } }
            else if (op == "in_miss") { LOOP for (auto& k : misses) { if (!d.count(k)) ++s; } }
            else if (op == "keys") { LOOP for (auto& kv : d) s += klen(kv.first); }
            else if (op == "values") { LOOP for (auto& kv : d) s += kv.second; }
            else if (op == "items") { LOOP for (auto& kv : d) s += kv.second + klen(kv.first); }
            else if (op == "insert") { LOOP { D e; for (auto& k : hits) e[k] = 1; s += e.size(); sink(e); } }
            else if (op == "copy") { LOOP { D e = d; s += e.size(); sink(e); } }
            else if (op == "del") { LOOP { D e = d; for (auto& k : hits) e.erase(k); s += e.size() + 1; sink(e); } }
            else if (op == "count") { LOOP { D c; for (auto& k : stream) c[k] += 1; s += c.size(); sink(c); } }
            double dt = std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t0).count();
            sink(s);
            if (timed) {
                std::printf("res %s %lld %f\n", op.c_str(), (long long)n, dt / double(r * n * (op == "count" ? 4 : 1)));
                std::printf("sum %s %lld\n", op.c_str(), (long long)s);
            }
        }
    }
}
int main(int, char** argv) {
    std::string kind = argv[1]; i64 n = atoll(argv[2]); std::string ops = argv[3]; i64 target = atoll(argv[4]);
    if (kind == "int") bench<i64, std::hash<i64>>(n, ops, target, [](i64 i) { return (i * 2654435761 + 12345) % 1073741824; });
    else if (kind == "sstr") bench<std::string, std::hash<std::string>>(n, ops, target, [](i64 i) { return "k" + std::to_string(i); });
    else if (kind == "lstr") bench<std::string, std::hash<std::string>>(n, ops, target, [](i64 i) { return "/usr/share/snakehead/bench/dictionary/entries/item-" + std::to_string(10000000 + i); });
    else bench<std::pair<i64, i64>, PairHash>(n, ops, target, [](i64 i) { return std::make_pair(i % 1000, i / 1000); });
}
