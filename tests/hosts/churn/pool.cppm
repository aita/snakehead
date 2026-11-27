// The churn test's host (hand-written host code): a host class whose objects own something
// outside the script heap, released by its finalizer when the collector frees them.
module;

#include <cstdint>

export module pool;

import snakehead;

export namespace pool {

// Holds no script-heap fields (so its descriptor has no trace function); its finalizer counts
// releases.
struct Resource : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    std::int64_t handle = 0;
    static void finalize(snakehead::Object* o) noexcept;
};

// For the driver: how many Resources the collector has finalized.
std::int64_t released() noexcept;

}  // namespace pool

namespace pool {

namespace {
std::int64_t released_count = 0;
}  // namespace

void Resource::finalize(snakehead::Object*) noexcept
{
    released_count += 1;   // a real host would close a file or free a texture here
}

std::int64_t released() noexcept { return released_count; }

}  // namespace pool

const snakehead::GcType pool::Resource::gc_type = snakehead::heap_type<pool::Resource, &pool::Resource::finalize>();
const snakehead::Descriptor pool::Resource::descriptor = snakehead::describe<pool::Resource>("Resource", "pool");
