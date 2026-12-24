// SPDX-License-Identifier: MIT
// runtime/mcu/bare/libstdcxx.cpp, what a microcontroller's build has in place of libstdc++'s
// compiled part, on this host: maps and unordered maps built with its functions against sorted
// arrays, and the red-black tree's rules after each insertion.
#include <string>

#if defined(__GLIBCXX__)
#include "../../runtime/mcu/bare/libstdcxx.cpp"

#include <algorithm>
#include <cstdint>
#include <vector>

extern "C" void snakehead_board_write(const char* text, size_t n) { std::fwrite(text, 1, n, stderr); }
extern "C" void snakehead_board_exit(int status) { std::_Exit(status); }
extern "C" std::uint64_t snakehead_board_micros(void) { return 0; }

namespace {

using Node = std::_Rb_tree_node_base;

[[noreturn]] void wrong(const char* what)
{
    std::printf("wrong: %s\n", what);
    std::exit(1);
}

// The black nodes on each way down from x, all equal; no red node with a red child.
int black_height(const Node* x)
{
    if (x == nullptr)
        return 0;
    for (const Node* child : {x->_M_left, x->_M_right})
        if (child != nullptr && (child->_M_parent != x || (x->_M_color == std::_S_red && child->_M_color == std::_S_red)))
            wrong("a link, or a red node below a red one");
    const int left = black_height(x->_M_left);
    if (left != black_height(x->_M_right))
        wrong("the black heights");
    return left + (x->_M_color == std::_S_black);
}

std::uint32_t state = 1;
std::uint32_t next_random() { return state = state * 1664525u + 1013904223u; }

void tree(int n, int kind)
{
    std::map<std::uint32_t, int> m;
    std::vector<std::uint32_t> keys;
    for (int i = 0; i < n; ++i) {
        const std::uint32_t key = kind == 0 ? static_cast<std::uint32_t>(i) : kind == 1 ? static_cast<std::uint32_t>(n - i) : next_random() >> 20;
        if (m.emplace(key, i).second)
            keys.insert(std::lower_bound(keys.begin(), keys.end(), key), key);
        const Node* root = m.begin()._M_node;
        while (root->_M_parent->_M_parent != root)
            root = root->_M_parent;
        if (root->_M_color != std::_S_black)
            wrong("the root's colour");
        black_height(root);
        std::size_t at = 0;
        for (const auto& [k, v] : m)
            if (at == keys.size() || keys[at++] != k)
                wrong("the order forward");
        if (at != keys.size() || m.size() != at)
            wrong("the number of nodes");
        for (auto it = m.end(); it != m.begin();)
            if ((--it)->first != keys[--at])
                wrong("the order backward");
    }
}

void table(int n)
{
    std::unordered_map<std::uint32_t, int> m;
    for (int i = 0; i < n; ++i) {
        m[static_cast<std::uint32_t>(i) * 2654435761u] = i;
        if (m.size() > m.bucket_count())
            wrong("a table's load");
        for (std::size_t d = 2; i % 64 == 0 && d * d <= m.bucket_count(); ++d)
            if (m.bucket_count() % d == 0)
                wrong("a number of buckets that is no prime");
    }
    for (int i = 0; i < n; ++i)
        if (m.at(static_cast<std::uint32_t>(i) * 2654435761u) != i || m.count(static_cast<std::uint32_t>(n + i) * 2654435761u) != 0)
            wrong("a table's entry");
}

}  // namespace

int main()
{
    for (int kind = 0; kind < 3; ++kind)
        for (const int n : {1, 2, 3, 7, 400})
            tree(n, kind);
    table(20000);
    std::string text;
    for (int i = 0; i < 1000; ++i)
        text.replace(text.size() / 2, i % 3 == 0 && !text.empty() ? 1 : 0, "abc");
    if (text.size() != 3000 - 333)
        wrong("a string's length");
    std::printf("ok\n");
}
#else
#include <cstdio>
int main() { std::printf("ok (not libstdc++)\n"); }
#endif
