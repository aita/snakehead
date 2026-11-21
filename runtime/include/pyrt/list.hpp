// py::list<T>: a handle to a list on the script heap. Copying the handle copies the
// reference, as assigning a list does in Python. Indexing does not check: the
// generated code writes the check (py::check_index) on the line before, with
// the Python site, so the compiler can leave it out where it proves the index.
#pragma once

#include <cstdint>
#include <vector>

#include "core.hpp"

namespace py {

template <class T>
struct ListObject : Object {
    static const Descriptor descriptor;
    std::vector<T> items;
};

template <class T>
const Descriptor ListObject<T>::descriptor{"list", nullptr, sizeof(ListObject<T>)};

template <class T>
class list {
public:
    list() : o_(make<ListObject<T>>()) {}
    list(std::initializer_list<T> items) : o_(make<ListObject<T>>()) { o_->items = items; }

    std::int64_t size() const { return static_cast<std::int64_t>(o_->items.size()); }
    T& operator[](std::int64_t i) const { return o_->items[static_cast<std::size_t>(i)]; }
    void append(T value) const { o_->items.push_back(value); }   // barrier: shade value

    // Iteration as CPython does it: by index, rereading the length each step, so
    // appending inside the loop is safe.
    class iterator {
    public:
        iterator(ListObject<T>* o, std::size_t i) : o_(o), i_(i) {}
        T& operator*() const { return o_->items[i_]; }
        iterator& operator++()
        {
            ++i_;
            return *this;
        }
        bool operator!=(const iterator&) const { return i_ < o_->items.size(); }

    private:
        ListObject<T>* o_;
        std::size_t i_;
    };
    iterator begin() const { return {o_, 0}; }
    iterator end() const { return {o_, 0}; }

private:
    ListObject<T>* o_;
};

}  // namespace py
