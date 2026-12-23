// The finalizer check's host: a class whose finalizer allocates on the script heap, which a
// finalizer may not do (it runs at a collection, where only freeing is allowed).
module;

export module greedy;

import snakehead;

export namespace greedy {

struct Greedy : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
    static void finalize(snakehead::Object* o) noexcept;
};

}  // namespace greedy

void greedy::Greedy::finalize(snakehead::Object*) noexcept
{
    const snakehead::str leftover = snakehead::str("allocated ") + snakehead::str("in a finalizer");   // stops the program (debug builds)
    (void)leftover;
}

const snakehead::GcType greedy::Greedy::gc_type = snakehead::heap_type<greedy::Greedy, &greedy::Greedy::finalize>();
const snakehead::Descriptor greedy::Greedy::descriptor = snakehead::describe<greedy::Greedy>("Greedy", "greedy");
