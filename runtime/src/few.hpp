// SPDX-License-Identifier: MIT
// A few values in a frame (the runtime's own and the VM's, not installed).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cstddef>
#include <memory>
#include <type_traits>
#include <vector>
#endif

namespace snakehead::detail {

// A few values of a call (its arguments, the names of those by keyword), in the frame itself: a raise leaves
// by a jump that runs no destructor, so that what a std::vector held would be lost at each. (Past N, which
// hardly a call has, they are in one.)
template <class T, std::size_t N = 16>
    requires std::is_trivially_destructible_v<T>
class Few {
public:
    Few() {}
    explicit Few(std::size_t n) : size_(n)
    {
        if (n > N) [[unlikely]]
            more_.resize(n);
        else
            std::uninitialized_value_construct_n(few(), n);
    }
    std::size_t size() const { return size_; }
    bool empty() const { return size_ == 0; }
    T* data() { return size_ > N ? more_.data() : few(); }
    const T* data() const { return size_ > N ? more_.data() : few(); }
    T& operator[](std::size_t i) { return data()[i]; }
    const T& operator[](std::size_t i) const { return data()[i]; }
    T* begin() { return data(); }
    T* end() { return data() + size_; }
    const T* begin() const { return data(); }
    const T* end() const { return data() + size_; }
    void push_back(const T& x)
    {
        if (size_ >= N) [[unlikely]] {
            if (size_ == N)
                more_.assign(few(), few() + N);
            more_.push_back(x);
        } else
            std::construct_at(few() + size_, x);
        size_++;
    }

private:
    T* few() { return reinterpret_cast<T*>(raw_); }
    const T* few() const { return reinterpret_cast<const T*>(raw_); }

    std::size_t size_ = 0;
    alignas(T) std::byte raw_[N * sizeof(T)];   // (the first size_ of them made: every dynamic call has one)
    std::vector<T> more_;
};

}  // namespace snakehead::detail
