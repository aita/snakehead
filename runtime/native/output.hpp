// SPDX-License-Identifier: MIT AND PSF-2.0
// The output of a compression library's call: included by its binding inside the unnamed namespace, as a
// binding is a unit of its own (of the module `snakehead` too).
//
// The blocks' sizes are those of CPython 3.14's Include/internal/pycore_blocks_output_buffer.h.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++; one
// block of C's heap that grows.

// A block of C's heap that grows by CPython's steps, as what deflate writes at level 0 depends on the room
// it is given. `limit`: at most so many bytes in all (0: no limit).
class Output {
public:
    explicit Output(std::size_t limit = 0) : limit_(limit) {}
    Output(const Output&) = delete;
    Output& operator=(const Output&) = delete;
    ~Output() { std::free(data_); }

    // Another step of room, or `first` bytes; false: no memory.
    bool grow(std::size_t first = 0)
    {
        const std::size_t by = first != 0 ? first : step();
        auto* const p = static_cast<char*>(std::realloc(data_, all_ + by));
        if (p == nullptr)
            return false;
        data_ = p;
        room_ = by;
        all_ += by;
        return true;
    }
    // The last step's room (at most 256 MiB, or `first`)
    char* block() const { return data_ + (all_ - room_); }
    std::size_t room() const { return room_; }
    // What is written, where `unused` bytes of the last step are not
    std::size_t size(std::size_t unused) const { return all_ - unused; }
    std::string_view first(std::size_t n) const { return {data_, n}; }
    std::string_view view(std::size_t unused) const { return first(size(unused)); }

private:
    std::size_t step()
    {
        static constexpr unsigned kib[] = {32,    64,    256,   1024,  4096,  8192,   16384,  16384, 32768,
                                           32768, 32768, 32768, 65536, 65536, 131072, 131072, 262144};
        const std::size_t n = std::size_t{kib[std::min(steps_, std::size(kib) - 1)]} * 1024;
        ++steps_;
        return limit_ != 0 ? std::min(n, limit_ - all_) : n;
    }

    char* data_ = nullptr;
    std::size_t all_ = 0, room_ = 0, limit_, steps_ = 0;
};
