// The unseen-type check's host: an object of a type script code cannot see (its collector type
// has no extension pointer, as an engine type no binding exposes), handed to script code as a
// type it can see. Debug builds stop where script code reads its type.
module;

export module hidden;

import snakehead;

export namespace hidden {

struct Shown : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
};

// Left out of the stub, and not exposed: a plain collector type, with no descriptor.
struct Hidden : Shown {
    static const snakehead::GcType gc_type;
};

// A Hidden, as the Shown it derives from.
Shown* make() noexcept;

}  // namespace hidden

const snakehead::GcType hidden::Shown::gc_type = snakehead::heap_type<hidden::Shown>();
const snakehead::Descriptor hidden::Shown::descriptor = snakehead::describe<hidden::Shown>("Shown", "hidden");
const snakehead::GcType hidden::Hidden::gc_type{sizeof(hidden::Hidden)};

hidden::Shown* hidden::make() noexcept { return snakehead::make<Hidden>(); }
