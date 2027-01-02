// SPDX-License-Identifier: MIT
// What the runtime and its programs call of libstdc++'s compiled part, so that a board's firmware
// links without the library (build.py --no-libstdcxx; docs/design/consoles.md, section 8): the
// headers are still used. A function that is missing here fails the link by its name.
//
// The library's own functions throw; here nothing can be thrown (-fno-exceptions), so what would
// throw is a fatal error with its reason. Above all, that is the C heap's end, for which newlib's
// build of the library aborts without a word.
#include <bits/functexcept.h>

#include <chrono>
#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <map>
#include <new>
#include <string>
#include <unordered_map>
#include <utility>

#include "../freertos/snakehead_freertos.h"

namespace {

// (no allocation and no printf: there may be no memory left)
[[noreturn, gnu::noinline]] void stop(const char* kind, const char* reason)
{
    for (const char* text : {"Fatal error: ", kind, "\n", reason, "\n"})
        snakehead_board_write(text, std::strlen(text));
    snakehead_board_exit(1);
    for (;;) {
    }
}

[[noreturn]] void no_memory() { stop("memory exhaustion", "the C heap is exhausted"); }
[[noreturn]] void broken(const char* what) { stop("the C++ library", what); }

}  // namespace

// -- memory ------------------------------------------------------------------------------------

const std::nothrow_t std::nothrow{};

void* operator new(std::size_t n, const std::nothrow_t&) noexcept { return std::malloc(n != 0 ? n : 1); }
void* operator new(std::size_t n)
{
    void* const p = std::malloc(n != 0 ? n : 1);
    if (p == nullptr)
        no_memory();
    return p;
}
void* operator new(std::size_t n, std::align_val_t align)
{
    void* const p = aligned_alloc(static_cast<std::size_t>(align), n != 0 ? n : 1);
    if (p == nullptr)
        no_memory();
    return p;
}
void* operator new[](std::size_t n) { return operator new(n); }
void* operator new[](std::size_t n, const std::nothrow_t& t) noexcept { return operator new(n, t); }
void operator delete(void* p) noexcept { std::free(p); }
void operator delete(void* p, std::size_t) noexcept { std::free(p); }
void operator delete(void* p, const std::nothrow_t&) noexcept { std::free(p); }
void operator delete(void* p, std::align_val_t) noexcept { std::free(p); }
void operator delete(void* p, std::size_t, std::align_val_t) noexcept { std::free(p); }
void operator delete[](void* p) noexcept { std::free(p); }
void operator delete[](void* p, std::size_t) noexcept { std::free(p); }
void operator delete[](void* p, const std::nothrow_t&) noexcept { std::free(p); }

namespace std {

// -- what the headers call where they would throw ------------------------------------------------

void __throw_bad_alloc() { no_memory(); }
void __throw_bad_array_new_length() { no_memory(); }
void __throw_length_error(const char* what) { broken(what); }
void __throw_logic_error(const char* what) { broken(what); }
void __throw_out_of_range(const char* what) { broken(what); }
void __throw_out_of_range_fmt(const char* what, ...) { broken(what); }   // (its numbers left out)
void __throw_invalid_argument(const char* what) { broken(what); }
void __throw_bad_function_call() { broken("an empty std::function was called"); }

// -- std::map and std::set: a red-black tree ------------------------------------------------------
//
// The header node, the end of the iteration, has the root as its parent, the first node as its
// left and the last as its right child, and is red, which tells it from a root (black).

namespace {

using Node = _Rb_tree_node_base;

void rotate(Node* x, bool left, Node*& root)
{
    Node* const y = left ? x->_M_right : x->_M_left;   // takes x's place
    Node*& inner = left ? y->_M_left : y->_M_right;
    (left ? x->_M_right : x->_M_left) = inner;
    if (inner != nullptr)
        inner->_M_parent = x;
    y->_M_parent = x->_M_parent;
    if (x == root)
        root = y;
    else if (x == x->_M_parent->_M_left)
        x->_M_parent->_M_left = y;
    else
        x->_M_parent->_M_right = y;
    inner = x;
    x->_M_parent = y;
}

// The next node in order (forward) or the one before it.
Node* step(Node* x, bool forward)
{
    Node* Node::*const ahead = forward ? &Node::_M_right : &Node::_M_left;
    Node* Node::*const behind = forward ? &Node::_M_left : &Node::_M_right;
    if (!forward && x->_M_color == _S_red && x->_M_parent != nullptr && x->_M_parent->_M_parent == x)
        return x->_M_right;   // back from the end: the last node
    if (x->*ahead != nullptr) {
        x = x->*ahead;
        while (x->*behind != nullptr)
            x = x->*behind;
        return x;
    }
    Node* above = x->_M_parent;
    while (x == above->*ahead) {
        x = above;
        above = above->_M_parent;
    }
    // (from the last node, which is the root with nothing ahead, x is the header by now)
    return x->*ahead != above ? above : x;
}

}  // namespace

Node* _Rb_tree_increment(Node* x) throw() { return step(x, true); }
const Node* _Rb_tree_increment(const Node* x) throw() { return step(const_cast<Node*>(x), true); }
Node* _Rb_tree_decrement(Node* x) throw() { return step(x, false); }
const Node* _Rb_tree_decrement(const Node* x) throw() { return step(const_cast<Node*>(x), false); }

void _Rb_tree_insert_and_rebalance(const bool insert_left, Node* x, Node* parent, Node& header) throw()
{
    x->_M_parent = parent;
    x->_M_left = x->_M_right = nullptr;
    x->_M_color = _S_red;
    if (parent == &header) {   // the first node
        header._M_parent = header._M_left = header._M_right = x;
    } else if (insert_left) {
        parent->_M_left = x;
        if (parent == header._M_left)
            header._M_left = x;
    } else {
        parent->_M_right = x;
        if (parent == header._M_right)
            header._M_right = x;
    }
    Node*& root = header._M_parent;
    while (x != root && x->_M_parent->_M_color == _S_red) {
        Node* const grand = x->_M_parent->_M_parent;   // (a red node is not the root)
        const bool left = x->_M_parent == grand->_M_left;
        Node* const uncle = left ? grand->_M_right : grand->_M_left;
        if (uncle != nullptr && uncle->_M_color == _S_red) {
            x->_M_parent->_M_color = uncle->_M_color = _S_black;
            grand->_M_color = _S_red;
            x = grand;
            continue;
        }
        if (x == (left ? x->_M_parent->_M_right : x->_M_parent->_M_left)) {
            x = x->_M_parent;
            rotate(x, left, root);
        }
        x->_M_parent->_M_color = _S_black;
        grand->_M_color = _S_red;
        rotate(grand, !left, root);
    }
    root->_M_color = _S_black;
}

// -- std::unordered_map and std::unordered_set: the number of buckets ------------------------------
//
// An odd number without a divisor, found by trial, for a load of at most 1 (max_load_factor() is
// not read: nothing here sets it).

namespace __detail {

size_t _Prime_rehash_policy::_M_next_bkt(size_t n) const
{
    const auto divides = [&n] {
        for (size_t d = 3; d * d <= n; d += 2)
            if (n % d == 0)
                return true;
        return false;
    };
    for (n = n < 13 ? 13 : n | 1; divides(); n += 2) {
    }
    _M_next_resize = n;
    return n;
}

pair<bool, size_t> _Prime_rehash_policy::_M_need_rehash(size_t buckets, size_t elements, size_t added) const
{
    const size_t wanted = elements + added;
    if (wanted <= _M_next_resize)
        return {false, 0};
    return {true, _M_next_bkt(wanted > buckets * 2 ? wanted : buckets * 2)};
}

}  // namespace __detail

// -- the clocks: both from the board's, which starts with the program ------------------------------

chrono::steady_clock::time_point chrono::steady_clock::now() noexcept
{
    return time_point(chrono::microseconds(snakehead_board_micros()));
}
chrono::system_clock::time_point chrono::system_clock::now() noexcept
{
    return time_point(chrono::microseconds(snakehead_board_micros()));
}

// -- std::string: the members the header leaves to the library (the linker drops the unused) --------

template class __cxx11::basic_string<char>;

}  // namespace std
