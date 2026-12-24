// SPDX-License-Identifier: MIT AND PSF-2.0
// What the bindings of the compression libraries share, the output of a call and the call's reply: included by
// each inside the unnamed namespace, as a binding is a unit of its own (of the module `snakehead` too).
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

// What a call gives back, in C++'s memory: no heap object is made or touched under Blocked.
struct Outcome {
    native::Failure failure = native::Failure::none;
    std::string message;
    bool ended = false;
    std::int64_t left = 0;

    void fail(native::Failure f, std::string text)
    {
        failure = f;
        message = std::move(text);
    }
};

// `made`: a new stream, which `release` frees, and which takes about `held` bytes of C's heap.
Any reply(const Outcome& o, std::string_view data, void* made = nullptr, void (*release)(void*) noexcept = nullptr, std::size_t held = 0)
{
    const str message(o.message);
    const bytes out(o.failure == native::Failure::none ? data : std::string_view());
    native::Resource* resource = nullptr;
    if (made != nullptr) {
        resource = make<native::Resource>();
        resource->p = made;
        resource->release = release;
        resource->bytes = held;
        ffi::detail::outside_taken(held);
    }
    auto* const r = make<native::Reply>();
    r->failure = o.failure;
    r->ended = o.ended;
    r->left = o.left;
    r->message = snakehead::stored_new(r, message);
    r->data = snakehead::stored_new(r, out);
    r->made = snakehead::stored_new(r, resource);
    return Any::of_object(&native::Reply::descriptor, r);
}
