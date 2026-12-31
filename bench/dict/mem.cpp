// SPDX-License-Identifier: MIT
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>
using i64 = std::int64_t;
struct PairHash { size_t operator()(const std::pair<i64,i64>& p) const { return std::uint64_t(p.first)*0x9E3779B97F4A7C15ull ^ std::uint64_t(p.second); } };
template <class K, class H, class M> void run(int n, int m, int build, M make) {
  std::vector<K> keys; for (i64 i = 0; i < n; ++i) keys.push_back(make(i));
  std::vector<std::unordered_map<K,i64,H>> ds;
  if (build) for (int j = 0; j < m; ++j) { std::unordered_map<K,i64,H> d; for (auto& k : keys) d[k] = 1; ds.push_back(std::move(d)); }
  std::printf("%zu %zu\n", keys.size(), ds.size());
}
int main(int, char** a) {
  std::string k = a[1]; int n = atoi(a[2]), m = atoi(a[3]), b = atoi(a[4]);
  if (k == "int") run<i64, std::hash<i64>>(n, m, b, [](i64 i) { return (i*2654435761+12345)%1073741824; });
  else if (k == "sstr") run<std::string, std::hash<std::string>>(n, m, b, [](i64 i) { return "k" + std::to_string(i); });
  else if (k == "lstr") run<std::string, std::hash<std::string>>(n, m, b, [](i64 i) { return "/usr/share/snakehead/bench/dictionary/entries/item-" + std::to_string(10000000+i); });
  else run<std::pair<i64,i64>, PairHash>(n, m, b, [](i64 i) { return std::make_pair(i%1000, i/1000); });
}
