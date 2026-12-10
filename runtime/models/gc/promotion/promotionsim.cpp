// promotionsim: a model test of run-time promotion (task HG11), written before any engine code.
//
// It extends the heap/globals study's shared-space model (sharedsim.cpp, posted) with the
// promotion design of the study's revision 3, section 3.3, as the owner decided it (N1 (b), N3 (a),
// N4 (a), N2 (i)). See README.md beside this file for what is modelled, what is not, and the results.
//
// Single-threaded: a parallel phase is an arbitrary interleaving of the regions' operations, and the
// one window that matters for a race (a reference loaded from a shared object, then its header read
// and the compare-and-swap) is split into two steps that other operations can come between.
//
// Usage:
//   promotionsim scenarios                         the scripted cases (each one needs one part)
//   promotionsim run [key=value ...]               random interleavings
//     seeds=N ops=N mut=M f1=0|1|2 gate=0|1|2 between=0|1 offd=D endrate=N pbudget=N a1=0|1
//                    arenas=0|1 msgs=0|1 sbudget=N rbudget=N brate=N debug=0|1
//     mut   0 the design as a whole; 1..29 one part removed (`promotionsim mutants` lists them)
//     f1    what a store into an unscanned promoted holder does with the unpromoted object it overwrites:
//           0 nothing (section 3.3 as written), 1 the owner's deletion barrier when the storer owns it
//           and a promotion otherwise, 2 promote it or add it to the inbound set (the fix)
//     gate  when a region's sweep may free: 0 when its mark is done, 1 at or after the boundary that
//           follows the mark's start (section 3.3's rule), 2 only once every load check begun before
//           the mark's start has finished (the acknowledgement form; default)
//     between  1: region collector steps also run between boundaries, as units of the region's pipe
//           (XD-GC (b)); 0: only at boundaries (R1 (c) as built first)
//     offd  0: every region is in-frame; D > 0: one region per seed is off-frame and its load check
//           may stay half done across up to D boundaries
//     endrate  region ends per 1000 boundaries
//     pbudget  objects the walk handles per collector step (12; 1 keeps objects unscanned for long)
//     arenas, msgs  0 turns arenas / messages off; debug=1 prints the path to the first violations
//     a1    1 (default): objects of an arena() before move() are local, a shared store of one raises
//0: they are promoted like any object (the analysis without A1)
//     sbudget, rbudget  the shared marker's / a region marker's objects per boundary step (60, 40)
//     brate boundaries per 1000 operations (20)
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>

namespace {

constexpr int F = 3;                 // reference fields per object
constexpr int NROOT = 8;             // root slots per region (locals, stack, node fields)
constexpr int PAGE = 8;              // objects per region page
constexpr int NUL = -1, TOMB = -2, ABORT = -3;
constexpr int SHARED_HOME = -1;      // home of objects in the shared heap's reserved range

int MUT = 0, F1 = 2, GATE = 2, BETWEEN = 1, OFFD = 0, ENDRATE = 25, ARENAS = 1, MSGS = 1, A1 = 1;
int SBUDGET = 60, RBUDGET = 40, PBUDGET = 12, BRATE = 20;
bool walk_in_step = true;            // scripted cases turn the walk off to place it themselves

const char *kMutants[] = {
    "none: the design as a whole",
    "no promotion at the store (the value is stored as it is)",
    "no load check (a reference loaded from a shared object is used as it is)",
    "the walk marks objects scanned but does not promote their children",
    "a region's marker does not take its promotion queue as roots",
    "a region's sweep does not skip promoted objects",
    "the page filter is not set when an object of the page is promoted",
    "the page filter alone gives the holder's kind (the header bit is not read)",
    "an object promoted during a shared cycle is not shaded",
    "a region's marker does not shade the promoted objects it meets (W2 for promoted)",
    "a region's marker does not trace through unscanned promoted objects",
    "region-bound objects are promoted like data (N3 off)",
    "local(...) objects are promoted like data by the walk and the load check",
    "the message copier reads without the load check",
    "a region ends without finishing the promotion walk of its queue",
    "a region's end frees its promoted objects (no hand-over to the shared heap)",
    "no inbound set (region-bound objects referenced from shared objects are not roots)",
    "an ended region's pages are released at once (not after the next shared cycle)",
    "W1 without its deletion half",
    "W1 without its insertion half",
    "shared-heap objects are not born marked during a cycle (W4)",
    "queue entries added during a mark are never shaded (the queue is a root only at the mark's start)",
    "move() does not hand the arena's queue entries to the receiver (they stay in the old owner's queue)",
    "move() does not hand the arena's inbound entries to the receiver",
    "adopting a moved arena during a shared cycle does not shade its shared references",
    "move() leaves the arena's pages with the sender until adoption (no transit id in the side table)",
    "a region's marker reads mark-stack entries whose pages another region has adopted",
    "an ended region's pages are released without waiting for load checks begun before its tombstoning cycle ended",
    "the inbound set's refresh ignores entries added during the cycle (only what the cycle reached is kept)",
    "the shared tracer does not tombstone references into ended regions",
};
constexpr int NMUT = (int)(sizeof(kMutants) / sizeof(kMutants[0]));

uint64_t rs;
uint32_t rnd(uint32_t n) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)((rs >> 11) % n); }

enum Kind : uint8_t { DATA = 0, LOCAL = 1, BOUND = 2 };  // BOUND: nodes, tasks, generators (N3)
enum RState : uint8_t { LIVE, ENDING, DRAINED, RELEASED };

struct Obj {
    int f[F] = {NUL, NUL, NUL};
    int home = SHARED_HOME;  // region id (the dense side table's answer for its page), or the shared range
    int page = -1;
    Kind kind = DATA;
    bool shared = false;     // the header bit: promoted (only meaningful for objects in region pages)
    bool scanned = true;     // a promoted object stays unscanned until the walk has handled its fields
    bool rmark = false;      // the owning region's mark bit
    bool freed = false;
    bool inb = false;        // in its region's inbound set
    uint32_t smark = 0;      // the shared cycle's mark (the cycle number)
    uint32_t reached = 0;    // the shared cycle that last reached this region object from a shared one
    uint32_t inb_added = 0;  // the shared cycle during which it was added to the inbound set
    int arena = -1;          // the arena it was built in (with arena() as a:), if any
    int freed_by = -9, home_at_free = -9; uint64_t freed_at = 0;  // debugging
};
struct Page { int region; bool mayhold; };

struct Region {
    int id = 0;
    RState state = LIVE;
    bool offframe = false;
    int roots[NROOT];
    std::vector<int> objs;               // allocated here and not freed (compacted at sweeps)
    int cur_page = -1, page_used = PAGE;
    bool marking = false;
    std::vector<int> grey;
    uint32_t mark_cycle = 0, done_cycle = 0;
    uint64_t mark_start_boundary = 0, mark_start_stamp = 0;
    int since_mark = 0;
    std::deque<int> queue;               // promoted, unscanned objects of this region (multi-producer)
    std::vector<int> inbound;
    int pending = NUL;                   // a load check begun, its header read not done yet
    uint64_t pending_stamp = 0;
    int pending_hold = 0;                // boundaries the off-frame region may still keep it
    uint32_t drained_cycle = 0;
    uint64_t release_stamp = 0;          // set when the tombstoning cycle has ended (0: not yet)
    int building = -1;                   // the arena this region is building, if any
    Region() { for (int &r : roots) r = NUL; }
};

std::vector<Obj> O;
std::vector<Page> P;
std::vector<Region> regs;            // every region ever created; ids are never reused
std::vector<int> slot;               // the regions running now (one per slot)
std::vector<int> shared_list;        // objects the shared sweep must look at (shared heap + promoted)
int G0 = -1, G1 = -1;                // two shared objects that stand for the module-level slots
struct MsgNode { int f[F]; };
struct Msg { int to; std::vector<MsgNode> nodes; };
std::deque<Msg> msgs;
// An arena: pages of one region built for a move(); in transit after move() until the receiver adopts
// its pages at a boundary (the pages' side-table entries change owner, O(pages)).
struct Arena { int owner; int to = -1; int state = 0; std::vector<int> pages; std::vector<int> objs; int used = PAGE; int root = NUL; };  // root: what move() was given
std::vector<Arena> arenas;
uint32_t cycle = 0; bool active = false;
std::vector<int> sgrey;
uint64_t nboundary = 0, stamp = 0;

// statistics
uint64_t violations = 0, v_kind[16] = {};
uint64_t promotions_store = 0, promotions_walk = 0, promotions_load = 0, promotions_old = 0, refused_local = 0,
         refused_bound = 0, refused_ended = 0, msgs_sent = 0, msgs_failed = 0, region_ends = 0, releases = 0,
         shared_cycles = 0, region_sweeps = 0, freed_private = 0, freed_shared = 0, tombstoned = 0, touches = 0,
         mixed_page_stores = 0, gate_waits = 0, moves = 0, escapes_refused = 0, adopted_promoted = 0,
         pages_total = 0, pages_mixed = 0, a1_refused = 0, stores_shared = 0, f1_fires = 0;
bool quiet = false;
const char *vname[16] = {"a freed object was used by a mutator",
                         "a region used another region's private object",
                         "a region used another region's region-bound or local object",
                         "a reachable object was freed by a region's sweep",
                         "a reachable object was freed by the shared sweep",
                         "a promoted object was freed by its old region's collector",
                         "a region-bound or local object was promoted",
                         "a collector read a freed object",
                         "a reachable object was freed when its ended region was released",
                         "a scanned shared object points to an unpromoted data object",
                         "a data object reachable from a shared object was lost at its region's end",
                         "the load check read the header of a freed object",
                         "assertion: fix 1 met a scanned or shared-heap holder with an unpromoted old value",
                         "", "", ""};
void fail(int k)
{
    violations++; v_kind[k]++;
    if (!quiet && v_kind[k] <= 2) std::printf("    violation: %s (boundary %llu, cycle %u)\n", vname[k], (unsigned long long)nboundary, cycle);
}

bool is_shared(int v) { return O[v].home == SHARED_HOME || O[v].shared; }
// The region the side table names for v's page: from move() until adoption an arena's pages carry a
// transit id, so even the sender reaches them only through the load check.
constexpr int TRANSIT = -5;
int side(int v)
{
    const Obj &o = O[v];
    if (o.arena >= 0 && arenas[o.arena].state == 1 && MUT != 25) return TRANSIT;
    return o.home;
}
Region &owner(int v) { return regs[O[v].home]; }
// The oracle's own view of ownership: from move() until adoption an arena belongs to nobody. It reads
// the arena's state, not the design's side table, so a design that forgets the transit id is caught.
int true_owner(int v)
{
    const Obj &o = O[v];
    if (o.arena >= 0 && arenas[o.arena].state == 1) return TRANSIT;
    return o.home;
}

// --- the true-reachability oracle ---------------------------------------------------------------
std::vector<uint32_t> reach; uint32_t reach_epoch = 0;
std::vector<int> parent; int DEBUG = 0;
void compute_reach()
{
    reach.resize(O.size(), 0); reach_epoch++;
    if (DEBUG) parent.assign(O.size(), -1);
    std::vector<int> st; int from = -1;
    auto add = [&](int v) { if (v >= 0 && reach[v] != reach_epoch) { reach[v] = reach_epoch; st.push_back(v); if (DEBUG) parent[v] = from; } };
    add(G0); add(G1);
    for (auto &r : regs) {
        if (r.state != LIVE) continue;
        for (int v : r.roots) add(v);
        add(r.pending);
    }
    for (auto &a : arenas) if (a.state == 1) add(a.root);
    while (!st.empty()) {
        int i = st.back(); st.pop_back(); from = i;
        // A region-bound or local object of an ended region is dead: every load of it raises "region X has
        // ended", so nothing can reach through it. It still counts as referenced (its memory must outlive
        // the references to it until they are tombstoned), but what it points to is not kept alive by it.
        const Obj &o = O[i];
        if (o.kind != DATA && o.home != SHARED_HOME && !o.shared && regs[o.home].state != LIVE) continue;
        for (int v : o.f) add(v);
    }
}
void dump(int v)
{
    for (int d = 0; v >= 0 && d < 12; d++, v = parent[v]) {
        const Obj &o = O[v];
        std::printf("      #%d home %d side %d kind %d shared %d scanned %d rmark %d smark %u freed %d arena %d(state %d) page-mayhold %d\n", v, o.home, side(v), o.kind, o.shared, o.scanned,
                    o.rmark, o.smark, o.freed, o.arena, o.arena >= 0 ? arenas[o.arena].state : -1, o.page >= 0 ? P[o.page].mayhold : -1);
        if (o.freed) std::printf("         freed by %d (home then %d) at boundary %llu; now boundary %llu; arena owner %d to %d\n", o.freed_by, o.home_at_free,
                                 (unsigned long long)o.freed_at, (unsigned long long)nboundary, o.arena >= 0 ? arenas[o.arena].owner : -1, o.arena >= 0 ? arenas[o.arena].to : -1);
    }
}
bool reachable(int v) { return reach[v] == reach_epoch; }

// --- allocation ---------------------------------------------------------------------------------
int new_obj(int home, Kind k, int arena = -1)
{
    int i = (int)O.size(); O.emplace_back();  // ids are never reused, so a stale reference is always caught
    Obj &o = O[i]; o.home = home; o.kind = k;
    if (home == SHARED_HOME) {
        o.smark = (active && MUT != 20) ? cycle : 0;  // W4
        shared_list.push_back(i);
    } else {
        Region &r = regs[home];
        if (arena >= 0) {
            Arena &a = arenas[arena];
            if (a.used == PAGE) { a.pages.push_back((int)P.size()); P.push_back(Page{home, false}); a.used = 0; }
            o.page = a.pages.back(); a.used++; o.arena = arena; a.objs.push_back(i);
        } else {
            if (r.page_used == PAGE) { r.cur_page = (int)P.size(); P.push_back(Page{home, false}); r.page_used = 0; }
            o.page = r.cur_page; r.page_used++;
        }
        o.rmark = r.marking;  // born marked during the region's mark
        r.objs.push_back(i);
    }
    return i;
}

// --- access checks (the oracle on every use) ----------------------------------------------------
void touch(Region &r, int v)
{
    touches++;
    const Obj &o = O[v];
    if (o.freed) { fail(0); return; }
    if (true_owner(v) == r.id) return;
    if (o.kind != DATA) { fail(2); if (DEBUG && v_kind[2] == 1) { std::printf("    region %d touched:", r.id); compute_reach(); dump(v); } return; }       // region-bound and local objects: owner-only, always
    if (o.home == SHARED_HOME || o.shared) return;
    fail(1);
}
const char *ctx = "";
void touch_c(int v) { if (O[v].freed) { fail(7); if (DEBUG && v_kind[7] <= 2) { std::printf("    collector (%s) read:", ctx); compute_reach(); dump(v); } } }

// --- the shared cycle's shading -----------------------------------------------------------------
void shade_shared(int v)
{
    if (!active || v < 0 || !is_shared(v)) return;
    Obj &o = O[v];
    if (o.smark != cycle) { o.smark = cycle; sgrey.push_back(v); }
}

// --- a region's marker --------------------------------------------------------------------------
// What a region's marker traces: its own objects that are not shared, and its own promoted objects
// whose fields the walk has not handled yet (they can still point to its private objects).
bool traceable(const Region &r, int v)
{
    const Obj &o = O[v];
    if (o.home != r.id) return false;
    if (!o.shared) return true;
    return !o.scanned && MUT != 10;
}
void shade_region(Region &r, int v)
{
    if (v < 0) return;
    if (traceable(r, v) && !O[v].rmark) { O[v].rmark = true; r.grey.push_back(v); }
    if (is_shared(v) && !(MUT == 9 && O[v].home != SHARED_HOME)) shade_shared(v);  // W2
}

void inbound_add(Region &q, int v)
{
    if (MUT == 16) return;
    Obj &o = O[v];
    if (!o.inb) { o.inb = true; q.inbound.push_back(v); }
    if (active) o.inb_added = cycle;
    if (q.marking) shade_region(q, v);  // a root added during a mark is shaded at once
}

// --- promotion ----------------------------------------------------------------------------------
// Mark v shared in place, O(1): set its header bit and its page's filter bit, and post it to its
// owner's queue; the walk does the rest in the owner's time boxes.
void promote(int v)
{
    Obj &o = O[v];
    if (o.shared) return;  // the compare-and-swap lost: someone else promoted it
    Region &q = owner(v);
    if (o.kind != DATA) fail(6);
    o.shared = true; o.scanned = false;
    if (MUT != 6) P[o.page].mayhold = true;
    q.queue.push_back(v);
    shared_list.push_back(v);
    if (MUT != 8) shade_shared(v);  // promoted during a cycle: treated like an object born marked
    if (q.marking && MUT != 21) shade_region(q, v);
}
bool promotable(int v)
{
    Kind k = O[v].kind;
    return k == DATA || (k == BOUND && MUT == 11) || (k == LOCAL && MUT == 12);
}

// The store entry's view of a holder (XD-R1' under N1 (b)): its page's region id from the side
// table; for a region page, the page filter, and only if the filter is set, the header bit.
bool holder_shared(int h)
{
    const Obj &o = O[h];
    if (o.home == SHARED_HOME) return true;
    if (!P[o.page].mayhold) return false;
    mixed_page_stores++;
    if (MUT == 7) return true;
    return o.shared;
}

// What a store into a shared holder does with the value it overwrites, if that is a region's
// object that is not shared (it can only be a child of an unscanned promoted holder).
void overwritten(Region &r, int old)
{
    if (old < 0 || is_shared(old) || O[old].home == SHARED_HOME) return;
    Region &q = owner(old);
    if (F1 == 0) return;
    f1_fires++;
    if (F1 == 1 && q.id == r.id) { if (r.marking) shade_region(r, old); return; }
    if (promotable(old)) { promote(old); promotions_old++; }
    else inbound_add(q, old);
}

// One reference store, by region r, of v into h.f[k]. Returns false when the store raises.
bool store(Region &r, int h, int k, int v)
{
    touch(r, h);
    if (v == TOMB) v = NUL;
    if (holder_shared(h)) {
        int old = O[h].f[k];
        if (old == TOMB) old = NUL;
        stores_shared++;
        // A1: an object of a user arena() before move() is local; storing it into a shared holder raises
        if (A1 && v >= 0 && O[v].arena >= 0 && arenas[O[v].arena].state == 0) { a1_refused++; return false; }
        if (v >= 0 && !is_shared(v)) {
            Kind kd = O[v].kind;
            if (kd == LOCAL && MUT != 12) { refused_local++; return false; }   // N2 (i): RuntimeError at the store
            if (kd == BOUND && MUT != 11) inbound_add(owner(v), v);            // N3 (a): kept, owner-only
            else if (MUT != 1) { promote(v); promotions_store++; }
        }
        // Fix 1, the walk's deletion barrier: only an unscanned promoted holder can hold an unpromoted
        // child, so only a store into one looks at the old value. The unscanned bit is the third header
        // bit, read on the mixed-page path where the header is read anyway; shared-heap and scanned
        // holders pay nothing.
        bool unscanned_holder = O[h].home != SHARED_HOME && O[h].shared && !O[h].scanned;
        if (unscanned_holder) overwritten(r, old);
        else if (is_shared(h) && old >= 0 && !is_shared(old) && O[old].home != SHARED_HOME && O[old].kind == DATA) fail(12);
        if (active) {  // W1
            if (MUT != 18 && old >= 0) shade_shared(old);
            if (MUT != 19 && v >= 0) shade_shared(v);
        }
        O[h].f[k] = v;
    } else {
        // the arena's escape check: an arena being built is referenced only from roots, its own objects
        // and shared holders, and refers only to its own objects and shared ones
        auto building = [&](int x) { return x >= 0 && O[x].arena >= 0 && arenas[O[x].arena].state == 0; };
        if (v >= 0 && building(v) && O[h].arena != O[v].arena) { escapes_refused++; return false; }
        if (v >= 0 && building(h) && !is_shared(v) && O[h].arena != O[v].arena) { escapes_refused++; return false; }
        if (r.marking) shade_region(r, O[h].f[k] == TOMB ? NUL : O[h].f[k]);  // the region's deletion barrier (+W2)
        O[h].f[k] = v;
    }
    return true;
}

// --- loads and the load check -------------------------------------------------------------------
// A reference loaded from any object: if the side table says it is in another region's page, the
// header must be read (the bit tells whether it is shared); that read and the compare-and-swap are
// a separate step (resolve), so other operations can come between the load and the check.
int load(Region &r, int c)
{
    if (c == TOMB || c < 0) return NUL;
    if (MUT == 2) return c;
    const Obj &o = O[c];
    if (o.home == SHARED_HOME || side(c) == r.id) return c;
    // also for an ended region's page: it may hold handed-over (promoted) objects, so the header is read
    r.pending = c; r.pending_stamp = ++stamp;
    r.pending_hold = r.offframe && OFFD > 0 ? (int)rnd((uint32_t)OFFD + 1) : 0;
    return ABORT;
}
// The second half of a load check: read the header, and promote with a compare-and-swap.
// Returns the value the region may now use, or NUL if the load raised.
int check_header(Region &, int c, bool &raised)
{
    raised = false;
    if (O[c].freed) { fail(11); raised = true; return NUL; }
    Obj &o = O[c];
    if (o.shared && o.kind == DATA) return c;
    Region &q = owner(c);
    if (o.shared) return c;  // only under mutants 11 and 12
    if (q.state == DRAINED || q.state == RELEASED) {
        refused_ended++; raised = true;  // RuntimeError: region X has ended
        if (o.kind == DATA) fail(10);
        return NUL;
    }
    if (promotable(c)) { promote(c); promotions_load++; return c; }
    refused_bound++; raised = true;  // N3 (a): RuntimeError naming the region; use a Handle
    return NUL;
}
void resolve(Region &r)
{
    int c = r.pending;
    if (c < 0) return;
    r.pending = NUL;
    bool raised;
    int v = check_header(r, c, raised);
    if (v >= 0) r.roots[rnd(NROOT)] = v;
}

// A value region r can reach: a root, then up to three fields deep. NUL if a load check was begun.
int walk(Region &r)
{
    int v = r.roots[rnd(NROOT)];
    for (int d = (int)rnd(4); d > 0 && v >= 0; d--) {
        touch(r, v);
        if (O[v].freed) return NUL;
        v = load(r, O[v].f[rnd(F)]);
        if (v == ABORT) return NUL;
    }
    if (v >= 0) touch(r, v);
    return v >= 0 && !O[v].freed ? v : NUL;
}

// --- the promotion walk: paced boxes of the owning region's collector unit -----------------------
void promo_step(Region &q, int budget)
{
    while (budget-- > 0 && !q.queue.empty()) {
        int p = q.queue.front(); q.queue.pop_front();
        ctx = "walk"; touch_c(p);
        if (O[p].freed) continue;
        for (int k = 0; k < F; k++) {
            int c = O[p].f[k];
            if (c < 0 || O[c].home != q.id || O[c].shared) continue;
            ctx = "walk child"; touch_c(c);
            if (promotable(c)) { if (MUT != 3) { promote(c); promotions_walk++; } }
            else inbound_add(q, c);  // region-bound and local children stay, owner-only
        }
        O[p].scanned = true;
    }
}

// --- a region's mark and sweep ------------------------------------------------------------------
void region_mark_start(Region &r)
{
    r.marking = true; r.grey.clear();
    r.mark_cycle = active ? cycle : 0;
    r.mark_start_boundary = nboundary; r.mark_start_stamp = stamp;
    for (int i : r.objs) O[i].rmark = false;
    for (int v : r.roots) shade_region(r, v);
    for (int v : r.inbound) shade_region(r, v);
    if (MUT != 4) for (int v : r.queue) shade_region(r, v);
    for (auto &a : arenas) if (a.state == 1 && a.owner == r.id) shade_region(r, a.root);  // in transit: the channel holds it
}
bool gate_open(const Region &r)
{
    if (GATE == 1) return nboundary > r.mark_start_boundary;
    if (GATE == 2) {
        for (auto &x : regs) if (x.pending >= 0 && x.pending_stamp <= r.mark_start_stamp) return false;
        return true;
    }
    return true;
}
void region_sweep(Region &r)
{
    region_sweeps++;
    compute_reach();
    std::vector<int> keep;
    for (int i : r.objs) {
        Obj &o = O[i];
        if (o.freed) continue;
        if (o.shared && MUT != 5) { keep.push_back(i); continue; }  // promoted: the shared heap's now
        if (o.rmark) { keep.push_back(i); continue; }
        if (o.shared) fail(5);
        if (reachable(i)) { fail(3); if (DEBUG && v_kind[3] == 1) { std::printf("    region %d sweeps; path (object, then who points to it):\n", r.id); dump(i); } }
        o.freed = true; o.freed_by = r.id; o.freed_at = nboundary; o.home_at_free = o.home; freed_private++;
    }
    r.objs.swap(keep);
    r.marking = false; r.since_mark = 0;
    if (active && r.mark_cycle == cycle) r.done_cycle = cycle;
}
void region_step(Region &r, int budget)
{
    if (r.state == RELEASED || r.state == DRAINED) return;
    if (walk_in_step) promo_step(r, PBUDGET);
    if (!r.marking) return;
    if (MUT != 4 && MUT != 21) for (int v : r.queue) shade_region(r, v);  // entries posted since the last step
    while (budget-- > 0 && !r.grey.empty()) {
        int i = r.grey.back(); r.grey.pop_back();
        if (O[i].home != r.id && MUT != 26) continue;  // its page was adopted by another region: the side table says so
        ctx = "region mark"; touch_c(i);
        for (int v : O[i].f) if (v >= 0) shade_region(r, v);
    }
    if (!r.grey.empty()) return;
    if (!gate_open(r)) { gate_waits++; return; }
    region_sweep(r);
}

// --- the shared cycle ---------------------------------------------------------------------------
void release_region(Region &q);
void try_releases();
void shared_cycle_start()
{
    active = true; cycle++; shared_cycles++; sgrey.clear();
    shade_shared(G0); shade_shared(G1);
}
void shared_step(int budget)
{
    if (!active) return;
    while (budget-- > 0 && !sgrey.empty()) {
        int i = sgrey.back(); sgrey.pop_back();
        ctx = "shared mark"; touch_c(i);
        for (int k = 0; k < F; k++) {
            int c = O[i].f[k];
            if (c < 0) continue;
            if (is_shared(c)) { shade_shared(c); continue; }
            Obj &x = O[c]; Region &q = owner(c);
            if (x.kind != DATA) {
                x.reached = cycle;  // the inbound set's refresh
                if (q.state != LIVE && MUT != 29) { O[i].f[k] = TOMB; tombstoned++; }  // a reference into an ended region
            }
            // an unpromoted data child of an unscanned promoted object: its owner's walk will get to it
        }
    }
    for (int id : slot) if (regs[id].done_cycle != cycle) return;
    for (auto &q : regs) if (q.state == ENDING && q.done_cycle != cycle) return;
    if (!sgrey.empty()) return;
    // the cycle is over: the oracle, then the sweep
    compute_reach();
    std::vector<int> keep;
    for (int i : shared_list) {
        Obj &o = O[i];
        if (o.freed || !is_shared(i)) continue;
        if (o.smark == cycle || i == G0 || i == G1) {
            keep.push_back(i);
            if (o.scanned) for (int c : o.f)
                if (c >= 0 && !is_shared(c) && O[c].kind == DATA && !O[c].freed) fail(9);
            continue;
        }
        if (reachable(i)) { fail(4); if (DEBUG && v_kind[4] <= 2) { std::printf("    shared sweep (cycle %u) frees:\n", cycle); dump(i); } }
        o.freed = true; o.freed_by = -1; o.freed_at = nboundary; freed_shared++;
    }
    shared_list.swap(keep);
    for (auto &q : regs) {
        if (q.state == RELEASED) continue;
        std::vector<int> in;
        for (int v : q.inbound) {
            Obj &o = O[v];
            if (!o.freed && (o.reached == cycle || (o.inb_added == cycle && MUT != 28))) in.push_back(v); else o.inb = false;
        }
        q.inbound.swap(in);
    }
    active = false;
    for (auto &q : regs) if (q.state == DRAINED && cycle > q.drained_cycle && !q.release_stamp) q.release_stamp = stamp;
    try_releases();
}

// --- a region's end -----------------------------------------------------------------------------
// Its id is marked ended; its queue is walked to the end by its collector (no mutator any more);
// then its pages wait for the next shared cycle, whose marker tombstones every reference into them,
// and are released; promoted objects in them are handed to the shared heap.
void drained(Region &q)
{
    q.state = DRAINED; q.drained_cycle = cycle;
    q.marking = false;
    if (MUT == 17) release_region(q);
}
// A load check reads the header of an object in an ended region's page whenever the page filter says
// the page may hold promoted (handed-over) objects. So the pages are released only once every load
// check begun before the tombstoning cycle ended has finished (later loads cannot find a reference).
void try_releases()
{
    for (auto &q : regs) {
        if (q.state != DRAINED || !q.release_stamp) continue;
        bool wait = false;
        if (MUT != 27) for (auto &x : regs) if (x.pending >= 0 && x.pending_stamp <= q.release_stamp) wait = true;
        if (!wait) release_region(q);
    }
}
void release_region(Region &q)
{
    compute_reach();
    for (int i : q.objs) {
        Obj &o = O[i];
        if (o.freed) continue;
        if (o.shared && MUT != 15) continue;  // handed over to the shared heap
        if (reachable(i)) {
            fail(8);
            if (DEBUG && v_kind[8] <= 2) {
                std::printf("    region %d released; still referenced:\n", q.id); dump(i);
                for (auto &x : regs) if (x.pending == i) std::printf("      (held by region %d's half-done load check)\n", x.id);
            }
        }
        o.freed = true; o.freed_by = -2; o.freed_at = nboundary;
    }
    q.objs.clear(); q.inbound.clear();
    q.state = RELEASED; releases++;
}
int new_region(bool offframe)
{
    int id = (int)regs.size(); regs.emplace_back();
    regs[id].id = id; regs[id].offframe = offframe;
    return id;
}
void end_region(int s)
{
    Region &q = regs[slot[s]];
    region_ends++;
    for (int &v : q.roots) v = NUL;
    q.pending = NUL;
    q.state = ENDING;
    if (MUT == 14) { for (int v : q.queue) O[v].scanned = true; q.queue.clear(); }
    if (q.queue.empty() && !q.marking) drained(q);
    slot[s] = new_region(q.offframe);
}

// --- arenas: move() and adoption ----------------------------------------------------------------
void move_arena(Region &r)
{
    if (r.building < 0 || slot.size() < 2) return;
    int ai = r.building;
    Arena &a = arenas[ai];
    int root = NUL;
    for (int v : r.roots) if (v >= 0 && !O[v].freed && O[v].arena == ai) { root = v; break; }
    if (root < 0) return;
    int to; do { to = slot[rnd((uint32_t)slot.size())]; } while (to == r.id);
    a.root = root; a.state = 1; a.to = to; r.building = -1; moves++;
    for (int &v : r.roots) if (v >= 0 && O[v].arena == ai) v = NUL;  // the sender's references are detached
}
void adopt(int ai)
{
    Arena &a = arenas[ai];
    Region &from = regs[a.owner];
    int qi = regs[a.to].state == LIVE ? a.to : -1;
    a.state = 2;
    if (qi < 0) return;  // the receiver has ended: the pages stay with the sender, as garbage
    Region &q = regs[qi];
    for (int pg : a.pages) P[pg].region = q.id;  // the side table's entries: O(pages)
    std::vector<int> keep;
    for (int i : from.objs) if (O[i].arena != ai) keep.push_back(i);
    from.objs.swap(keep);
    for (int i : a.objs) {
        Obj &o = O[i];
        if (o.freed) continue;
        o.home = q.id; q.objs.push_back(i);
        o.rmark = q.marking;  // adopted black, like objects born during the mark
        if (o.shared) adopted_promoted++;
        if (active && MUT != 24) { shade_shared(i); for (int c : o.f) if (c >= 0) shade_shared(c); }  // the adoption shade
    }
    if (MUT != 22) {
        std::deque<int> stay;
        for (int v : from.queue) { if (O[v].arena == ai) { q.queue.push_back(v); if (q.marking) shade_region(q, v); } else stay.push_back(v); }
        from.queue.swap(stay);
    }
    if (MUT != 23) {
        std::vector<int> stay;
        for (int v : from.inbound) { if (O[v].arena == ai) { q.inbound.push_back(v); if (q.marking) shade_region(q, v); } else stay.push_back(v); }
        from.inbound.swap(stay);
    }
    ctx = "adoption"; touch_c(a.root);
    q.roots[rnd(NROOT)] = a.root;
}

// --- messages: a copy (N4), adopted by the receiver at a boundary --------------------------------
void send(Region &r)
{
    int v = walk(r);
    if (v < 0) return;
    std::vector<int> src;
    std::vector<std::pair<int, int>> todo;  // (object, index in the message)
    Msg m; m.to = slot[rnd((uint32_t)slot.size())];
    auto visit = [&](int o) -> int {  // returns the node's index, -1 if over the bound, -2 if the send raises
        for (size_t j = 0; j < src.size(); j++) if (src[j] == o) return (int)j;
        if (src.size() >= 12) return -1;
        if (O[o].kind == BOUND) return -2;  // not sendable
        src.push_back(o); m.nodes.push_back(MsgNode{{NUL, NUL, NUL}}); todo.push_back({o, (int)src.size() - 1});
        return (int)src.size() - 1;
    };
    if (visit(v) == -2) { msgs_failed++; return; }
    while (!todo.empty()) {
        auto [o, j] = todo.back(); todo.pop_back();
        touch(r, o);
        if (O[o].freed) { msgs_failed++; return; }
        for (int k = 0; k < F; k++) {
            int c = O[o].f[k];
            if (c < 0) continue;
            if (MUT != 13 && O[c].home != SHARED_HOME && side(c) != r.id) {  // the copier's load check
                bool raised;
                c = check_header(r, c, raised);
                if (raised) { msgs_failed++; return; }
            }
            if (c < 0) continue;
            touch(r, c);
            int n = visit(c);
            if (n == -2) { msgs_failed++; return; }
            m.nodes[j].f[k] = n;
        }
    }
    msgs.push_back(std::move(m)); msgs_sent++;
}
void deliver()
{
    while (!msgs.empty()) {
        Msg m = std::move(msgs.front()); msgs.pop_front();
        Region &r = regs[m.to];
        if (r.state != LIVE) continue;
        std::vector<int> ids;
        for (size_t j = 0; j < m.nodes.size(); j++) ids.push_back(new_obj(r.id, DATA));
        for (size_t j = 0; j < m.nodes.size(); j++)
            for (int k = 0; k < F; k++) if (m.nodes[j].f[k] >= 0) O[ids[j]].f[k] = ids[m.nodes[j].f[k]];
        r.roots[rnd(NROOT)] = ids[0];
    }
}

// --- the mutator --------------------------------------------------------------------------------
int targeted = 0;
void mutate(Region &r)
{
    if (r.pending >= 0) {
        if (r.pending_hold > 0) return;  // off-frame, still between its load and its check
        resolve(r); return;
    }
    switch (rnd(20)) {
    case 19: {  // targeted (off-frame): load an ended region's node or local object from a global
        if (!r.offframe) break;
        for (int g : {G0, G1}) for (int k = 0; k < F; k++) { int p = O[g].f[k];
            if (p < 0 || O[p].home == SHARED_HOME || O[p].shared || O[p].kind == DATA || regs[O[p].home].state == LIVE) continue;
            touch(r, g); int v = load(r, p); if (v >= 0) r.roots[rnd(NROOT)] = v; targeted++; return; }
        break; }
    case 16: case 17: {  // build in an arena
        if (!ARENAS) break;
        if (r.building < 0) { r.building = (int)arenas.size(); arenas.push_back(Arena{r.id, -1, 0, {}, {}, PAGE}); }
        int o = new_obj(r.id, rnd(4) ? DATA : BOUND, r.building);
        int w = NUL; for (int i = 0; i < NROOT; i++) { int x = r.roots[i]; if (x >= 0 && !O[x].freed && O[x].arena == r.building) { w = x; break; } }
        if (w >= 0) store(r, o, 0, w);
        r.roots[rnd(NROOT)] = o; break; }
    case 18: { if (ARENAS && rnd(3) == 0) move_arena(r); break; }
    case 0: case 1: { int o = new_obj(r.id, DATA); int w = walk(r); if (w >= 0) store(r, o, (int)rnd(F), w); r.roots[rnd(NROOT)] = o; break; }
    case 2: { int o = new_obj(SHARED_HOME, DATA);  // allocated shared from birth (the analysis said it escapes)
              for (int k = 0; k < 2; k++) { int w = walk(r); if (w >= 0) store(r, o, k, w); }
              r.roots[rnd(NROOT)] = o; break; }
    case 3: case 4: case 5: { int h = walk(r), v = walk(r); if (h >= 0) store(r, h, (int)rnd(F), v); break; }
    case 6: { r.roots[rnd(NROOT)] = rnd(4) ? walk(r) : NUL; break; }
    case 7: { int v = walk(r); store(r, rnd(2) ? G0 : G1, (int)rnd(F), v); break; }
    case 8: { int g = rnd(2) ? G0 : G1; touch(r, g); int v = load(r, O[g].f[rnd(F)]); if (v >= 0) r.roots[rnd(NROOT)] = v; break; }
    case 9: { if (MSGS) send(r); break; }
    case 10: { int h = walk(r); if (h >= 0) store(r, h, (int)rnd(F), NUL); break; }
    case 11: { int o = new_obj(r.id, rnd(2) ? BOUND : LOCAL); int w = walk(r); if (w >= 0 && rnd(2)) store(r, o, 0, w); r.roots[rnd(NROOT)] = o; break; }
    case 12: {  // targeted: take an unpromoted child out of an unscanned promoted object of one's own, then clear the field
        for (int i = 0; i < NROOT; i++) { int p = r.roots[i]; if (p < 0 || O[p].freed || side(p) != r.id || !O[p].shared || O[p].scanned) continue;
            for (int k = 0; k < F; k++) { int x = O[p].f[k]; if (x >= 0 && !is_shared(x) && side(x) == r.id) {
                if (rnd(2)) r.roots[rnd(NROOT)] = x; else { int q = new_obj(r.id, DATA); if (!store(r, q, 0, x)) break; r.roots[rnd(NROOT)] = q; }
                store(r, p, k, NUL); targeted++; return; } } }
        break; }
    case 13: {  // targeted: load an unpromoted child out of another region's unscanned promoted object reachable from a global
        for (int g : {G0, G1}) for (int k = 0; k < F; k++) { int p = O[g].f[k]; if (p < 0 || O[p].home == SHARED_HOME || O[p].home == r.id || O[p].scanned || O[p].freed) continue;
            touch(r, g); touch(r, p);
            int x = O[p].f[rnd(F)]; if (x >= 0) { int v = load(r, x); if (v >= 0) r.roots[rnd(NROOT)] = v; targeted++; return; } }
        break; }
    case 14: {  // a store of a fresh private graph into a shared holder (the common promotion)
        int a = new_obj(r.id, DATA), b = new_obj(r.id, DATA);
        O[a].f[0] = b; int w = walk(r); if (w >= 0 && !is_shared(w)) store(r, b, 1, w);
        int h = rnd(3) ? (rnd(2) ? G0 : G1) : walk(r);
        if (h >= 0) store(r, h, (int)rnd(F), a);
        r.roots[rnd(NROOT)] = rnd(2) ? a : r.roots[rnd(NROOT)];
        break; }
    case 15: { int h = walk(r); if (h >= 0) { int v = walk(r); if (v >= 0) store(r, h, (int)rnd(F), v); } break; }
    }
}

// --- boundaries ---------------------------------------------------------------------------------
void boundary()
{
    nboundary++;
    for (int id : slot) {  // in-frame regions are at a safe point; an off-frame one may still be mid-check
        Region &r = regs[id];
        if (r.pending < 0) continue;
        if (r.pending_hold > 0) { r.pending_hold--; continue; }
        resolve(r);
    }
    deliver();
    for (size_t ai = 0; ai < arenas.size(); ai++) if (arenas[ai].state == 1) adopt((int)ai);
    if (ENDRATE > 0 && rnd(1000) < (uint32_t)ENDRATE) end_region((int)rnd((uint32_t)slot.size()));
    try_releases();
    if (!active && rnd(6) == 0) shared_cycle_start();
    for (auto &q : regs) {
        if (q.state != LIVE && q.state != ENDING) continue;
        q.since_mark++;
        bool owes = active && q.done_cycle != cycle && !q.marking;
        if (!q.marking && q.pending < 0 && (rnd(10) == 0 || (owes && (rnd(3) == 0 || q.since_mark > 12)))) region_mark_start(q);
        if (q.state == ENDING) promo_step(q, 64);
        region_step(q, (int)rnd((uint32_t)RBUDGET));
        if (q.state == ENDING && q.queue.empty() && !q.marking) drained(q);
    }
    shared_step((int)rnd((uint32_t)SBUDGET));
}

void reset(int R, bool offframe)
{
    O.clear(); P.clear(); regs.clear(); arenas.clear(); slot.clear(); shared_list.clear(); msgs.clear(); sgrey.clear();
    cycle = 0; active = false; nboundary = 0; stamp = 0;
    G0 = new_obj(SHARED_HOME, DATA); G1 = new_obj(SHARED_HOME, DATA);
    for (int i = 0; i < R; i++) slot.push_back(new_region(offframe && i == 0));
}

int run(int seeds, int ops)
{
    int bad = 0, first_bad = -1;
    uint64_t total_objs = 0;
    for (int s = 1; s <= seeds; s++) {
        rs = 0x9E3779B97F4A7C15ull * (uint64_t)s + 12345;
        reset(2 + s % 4, OFFD > 0);
        uint64_t before = violations;
        for (int i = 0; i < ops; i++) {
            Region &r = regs[slot[rnd((uint32_t)slot.size())]];
            uint32_t k = rnd(1000);
            if (k < (uint32_t)BRATE) boundary();
            else if (BETWEEN && k < (uint32_t)BRATE + 60) region_step(r, (int)rnd(6));
            else mutate(r);
        }
        total_objs += O.size();
        for (auto &pg : P) { pages_total++; if (pg.mayhold) pages_mixed++; }
        if (violations != before) { bad++; if (first_bad < 0) first_bad = s; }
    }
    std::printf("mut %2d f1 %d gate %d between %d offd %d endrate %d a1 %d pbudget %d: %d seeds x %d ops: %d seeds with violations (%llu; first bad seed %d)\n",
                MUT, F1, GATE, BETWEEN, OFFD, ENDRATE, A1, PBUDGET, seeds, ops, bad, (unsigned long long)violations, first_bad);
    std::printf("    region pages %llu, of which mixed (filter set) %llu = %.1f%% | moves %llu, promoted objects adopted %llu, arena escapes refused %llu\n",
                (unsigned long long)pages_total, (unsigned long long)pages_mixed, pages_total ? 100.0 * pages_mixed / pages_total : 0.0,
                (unsigned long long)moves, (unsigned long long)adopted_promoted, (unsigned long long)escapes_refused);
    std::printf("    stores into shared holders %llu; fix 1 fired on %llu of them; A1 refused %llu arena stores\n",
                (unsigned long long)stores_shared, (unsigned long long)f1_fires, (unsigned long long)a1_refused);
    for (int k = 0; k < 13; k++) if (v_kind[k]) std::printf("      %-70s %llu\n", vname[k], (unsigned long long)v_kind[k]);
    std::printf("    promotions: at the store %llu, by the walk %llu, by the load check %llu, of overwritten values %llu | refused: local at a shared store %llu, region-bound loads %llu, ended-region loads %llu\n",
                (unsigned long long)promotions_store, (unsigned long long)promotions_walk, (unsigned long long)promotions_load, (unsigned long long)promotions_old,
                (unsigned long long)refused_local, (unsigned long long)refused_bound, (unsigned long long)refused_ended);
    std::printf("    shared cycles %llu, region sweeps %llu, freed private %llu, freed shared %llu, tombstoned %llu, region ends %llu, released %llu, messages %llu (%llu raised), mixed-page stores %llu, gate waits %llu, targeted %d, objects %llu, touches %llu\n",
                (unsigned long long)shared_cycles, (unsigned long long)region_sweeps, (unsigned long long)freed_private, (unsigned long long)freed_shared,
                (unsigned long long)tombstoned, (unsigned long long)region_ends, (unsigned long long)releases, (unsigned long long)msgs_sent, (unsigned long long)msgs_failed,
                (unsigned long long)mixed_page_stores, (unsigned long long)gate_waits, targeted, (unsigned long long)total_objs, (unsigned long long)touches);
    return bad;
}

}  // namespace

// --- scripted cases -----------------------------------------------------------------------------
namespace {
struct Saved { int mut, f1, gate, offd; };
Saved save() { return {MUT, F1, GATE, OFFD}; }
void restore(Saved s) { MUT = s.mut; F1 = s.f1; GATE = s.gate; OFFD = s.offd; }
int mismatches = 0;
void verdict(const char *name, const char *setting, uint64_t v0, bool expect_violation)
{
    bool got = violations != v0;
    if (got != expect_violation) mismatches++;
    std::printf("  %-62s %-18s %-9s (expected %s)%s\n", name, setting, got ? "VIOLATION" : "sound", expect_violation ? "violation" : "sound",
                got != expect_violation ? "  MISMATCH" : "");
}
void run_mark(Region &r) { for (int i = 0; i < 50 && r.marking; i++) region_step(r, 1000); }

// A: the owner moves an unpromoted child of its unscanned promoted object to a root, then clears the
// field, while it is marking. Needs f1 >= 1 (section 3.3 as written has no barrier for it).
void scenario_A(int f1)
{
    Saved sv = save(); F1 = f1; GATE = 0; quiet = true;
    reset(1, false); uint64_t v0 = violations;
    Region &a = regs[slot[0]];
    int p = new_obj(a.id, DATA), x = new_obj(a.id, DATA);
    O[p].f[0] = x; a.roots[0] = p;
    region_mark_start(a);
    store(a, G0, 0, p);               // p promoted, queued, grey
    a.roots[1] = O[p].f[0];           // the owner loads its own child (no check: its own page)
    store(a, p, 0, NUL);              // and clears the field: the store entry sees a shared holder
    run_mark(a);
    touch(a, a.roots[1]);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "f1=%d", f1); verdict("A  owner moves a child of its unscanned promoted object", set, v0, f1 == 0);
    restore(sv);
}
// B: another region's load check stays half done (off-frame) across the owner's mark start; the owner
// overwrote the field meanwhile while not marking.
void scenario_B(int f1, int gate)
{
    Saved sv = save(); F1 = f1; GATE = gate; quiet = true;
    reset(2, true); uint64_t v0 = violations;
    Region &b = regs[slot[0]]; Region &a = regs[slot[1]];  // b is the off-frame one
    int p = new_obj(a.id, DATA), x = new_obj(a.id, DATA);
    O[p].f[0] = x; a.roots[0] = p;
    store(a, G0, 0, p);                       // p promoted, unscanned
    int v = load(b, O[p].f[0]); (void)v;      // b: side table says a's page; header read pending
    b.pending_hold = 3;
    store(a, p, 0, NUL);                      // a clears the field (a not marking)
    nboundary++; region_mark_start(a);        // boundary k: a's mark starts; b is still mid-check
    nboundary++; run_mark(a);                 // boundary k+1
    nboundary++; run_mark(a);                 // boundary k+2
    b.pending_hold = 0; resolve(b);           // b's header read and compare-and-swap
    if (b.pending < 0) for (int r : b.roots) if (r >= 0) touch(b, r);
    run_mark(a);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "f1=%d gate=%d", f1, gate); verdict("B  an off-frame load check across the owner's mark", set, v0, f1 == 1 && gate < 2);
    restore(sv);
}
// C: the shared marker has traced an unscanned promoted p; the owner's mark for this cycle is over;
// then the walk promotes p's child x. Without the shade at promotion x is swept while p points to it.
void scenario_C(int mut)
{
    Saved sv = save(); MUT = mut; F1 = 2; GATE = 0; quiet = true;
    reset(1, false); uint64_t v0 = violations;
    Region &a = regs[slot[0]];
    int p = new_obj(a.id, DATA), x = new_obj(a.id, DATA);
    O[p].f[0] = x;
    store(a, G0, 0, p);              // p promoted and queued
    a.roots[0] = NUL;
    walk_in_step = false;
    shared_cycle_start();
    shared_step(1000);               // the shared marker traces g0 and p (x is skipped: unpromoted)
    region_mark_start(a); run_mark(a);   // a's mark for this cycle: x marked by a, p shaded (W2)
    promo_step(a, 10);               // the walk promotes x, a not marking
    shared_step(1000);               // the cycle ends and sweeps
    walk_in_step = true;
    touch(a, G0); int pp = O[G0].f[0]; touch(a, pp); int xx = O[pp].f[0]; bool r; if (xx >= 0) check_header(a, xx, r);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "mut=%d", mut); verdict("C  a child promoted after the shared marker passed", set, v0, mut == 8);
    restore(sv);
}
// D: a region-bound node stored into a shared object; another region loads it.
void scenario_D(int mut)
{
    Saved sv = save(); MUT = mut; GATE = 0; quiet = true;
    reset(2, false); uint64_t v0 = violations;
    Region &a = regs[slot[0]]; Region &b = regs[slot[1]];
    int n = new_obj(a.id, BOUND), d = new_obj(a.id, DATA);
    O[d].f[0] = n;
    store(a, G0, 0, d);
    promo_step(a, 10);
    region_mark_start(a); run_mark(a);  // n is reachable only through d: the inbound set keeps it
    touch(b, G0); int dd = load(b, O[G0].f[0]); if (dd == ABORT) resolve(b);
    for (int r : b.roots) if (r >= 0) { touch(b, r); int v = load(b, O[r].f[0]); if (v == ABORT) resolve(b); }
    for (int r : b.roots) if (r >= 0) touch(b, r);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "mut=%d", mut); verdict("D  a node in a promoted object, loaded elsewhere", set, v0, mut != 0);
    restore(sv);
}
// E: a promoted object in a page whose filter is not set; another region stores its private graph in it.
void scenario_E(int mut)
{
    Saved sv = save(); MUT = mut; GATE = 0; quiet = true;
    reset(2, false); uint64_t v0 = violations;
    Region &a = regs[slot[0]]; Region &b = regs[slot[1]];
    int p = new_obj(a.id, DATA);
    store(a, G0, 0, p); promo_step(a, 10);
    a.roots[0] = NUL;
    int y = new_obj(b.id, DATA);
    touch(b, G0); int pp = load(b, O[G0].f[0]); if (pp == ABORT) { resolve(b); }
    pp = O[G0].f[0];
    store(b, pp, 0, y);               // b's store entry must see a shared holder in a's page
    b.roots[0] = NUL; for (int &r : b.roots) r = NUL;
    region_mark_start(b); run_mark(b);  // b's sweep: y must survive
    touch(a, G0); int v = load(a, O[pp].f[0]); if (v == ABORT) resolve(a);
    for (int r : a.roots) if (r >= 0) touch(a, r);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "mut=%d", mut); verdict("E  a foreign store into a promoted object (page filter)", set, v0, mut == 6);
    restore(sv);
}
// G: an off-frame region's load check of a node held by a global; the global is overwritten, the
// shared cycle's refresh drops the node from the inbound set, and its owner sweeps it before the
// check reads the header. Fix 1 does not apply (the global is not an unscanned promoted holder);
// the acknowledgement gate (gate 2) does.
void scenario_G(int gate)
{
    Saved sv = save(); GATE = 0; quiet = true;
    reset(2, true); uint64_t v0 = violations;
    Region &b = regs[slot[0]]; Region &a = regs[slot[1]];  // b is the off-frame one
    int n = new_obj(a.id, BOUND);
    store(a, G0, 0, n);                         // kept by reference, in a's inbound set
    a.roots[0] = NUL;
    shared_cycle_start();
    region_mark_start(b); run_mark(b);          // b's mark for this cycle is done
    region_mark_start(a); run_mark(a);
    touch(b, G0); int v = load(b, O[G0].f[0]); (void)v;   // b: a's page; header read pending
    b.pending_hold = 3;
    store(a, G0, 0, NUL);                       // the global is overwritten
    shared_step(1000);                          // the cycle ends; the refresh drops n
    GATE = gate;
    nboundary++; region_mark_start(a); run_mark(a);
    nboundary++; run_mark(a);
    nboundary++; run_mark(a);
    b.pending_hold = 0; resolve(b);
    run_mark(a);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "gate=%d", gate); verdict("G  an off-frame check of a node whose global was overwritten", set, v0, gate < 2);
    restore(sv);
}
// H: a private object in a mixed page (its neighbour was promoted). The owner, marking, moves the
// object's child to a root and clears the field. The page filter alone would call the holder shared
// and skip the region's deletion barrier; the header bit says it is private.
void scenario_H(int mut)
{
    Saved sv = save(); MUT = mut; GATE = 0; quiet = true;
    reset(1, false); uint64_t v0 = violations;
    Region &a = regs[slot[0]];
    int d = new_obj(a.id, DATA), q = new_obj(a.id, DATA), x = new_obj(a.id, DATA);  // one page
    store(a, G0, 0, d); promo_step(a, 10);  // d promoted: the page filter is set
    O[q].f[0] = x; a.roots[0] = q;
    region_mark_start(a);                    // q grey, x not yet
    a.roots[1] = O[q].f[0];
    store(a, q, 0, NUL);                     // a private holder: the region's deletion barrier must run
    run_mark(a);
    touch(a, a.roots[1]);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "mut=%d", mut); verdict("H  a private object in a mixed page, its child moved to a root", set, v0, mut == 7);
    restore(sv);
}
// F: an off-frame region's load check of an ended region's node, in a page that also holds a promoted
// (handed-over) object, so the check must read the header; the region's pages are released meanwhile.
void scenario_F(int mut)
{
    Saved sv = save(); MUT = mut; GATE = 0; quiet = true;
    reset(2, true); uint64_t v0 = violations;
    int bi = slot[0], ai = slot[1];   // slot 0 is the off-frame one
    int n = new_obj(ai, BOUND), d = new_obj(ai, DATA);   // the same page
    store(regs[ai], G0, 0, n);        // the node, kept by reference (N3 (a))
    store(regs[ai], G0, 1, d);        // d promoted: the page filter is set
    promo_step(regs[ai], 10);
    end_region(1);                    // a ends; a new region takes its slot
    if (regs[ai].queue.empty() && regs[ai].state == ENDING && !regs[ai].marking) drained(regs[ai]);
    shared_cycle_start();
    for (int id : slot) { region_mark_start(regs[id]); run_mark(regs[id]); }
    touch(regs[bi], G0);
    int v = load(regs[bi], O[G0].f[0]); (void)v;   // b: an ended region's page with the filter set: read the header
    regs[bi].pending_hold = 3;
    shared_step(1000);                // the cycle tombstones G0.f0 and ends: a's pages may be released
    try_releases();
    regs[bi].pending_hold = 0; resolve(regs[bi]);
    quiet = false;
    char set[64]; std::snprintf(set, sizeof set, "mut=%d", mut); verdict("F  an off-frame check of an ended region's node (mixed page)", set, v0, mut == 27);
    restore(sv);
}
}  // namespace

int main(int argc, char **argv)
{
    if (argc > 1 && std::strcmp(argv[1], "mutants") == 0) { for (int m = 0; m < NMUT; m++) std::printf("%2d %s\n", m, kMutants[m]); return 0; }
    if (argc > 1 && std::strcmp(argv[1], "scenarios") == 0) {
        std::printf("scripted cases:\n");
        for (int f1 : {0, 1, 2}) scenario_A(f1);
        for (int f1 : {1, 2}) for (int gate : {0, 1, 2}) scenario_B(f1, gate);
        for (int m : {0, 8}) scenario_C(m);
        for (int m : {0, 11, 16}) scenario_D(m);
        for (int m : {0, 6}) scenario_E(m);
        for (int m : {0, 27}) scenario_F(m);
        for (int g : {0, 1, 2}) scenario_G(g);
        for (int m : {0, 7}) scenario_H(m);
        std::printf("%d mismatches\n", mismatches);
        return mismatches ? 1 : 0;
    }
    int seeds = 300, ops = 200000;
    for (int i = 2; i < argc; i++) {
        std::string a = argv[i]; size_t e = a.find('='); if (e == std::string::npos) continue;
        std::string k = a.substr(0, e); int v = std::atoi(a.c_str() + e + 1);
        if (k == "seeds") seeds = v; else if (k == "ops") ops = v; else if (k == "mut") MUT = v;
        else if (k == "f1") F1 = v; else if (k == "gate") GATE = v; else if (k == "between") BETWEEN = v;
        else if (k == "offd") OFFD = v; else if (k == "endrate") ENDRATE = v;
        else if (k == "debug") DEBUG = v; else if (k == "a1") A1 = v;
        else if (k == "arenas") ARENAS = v; else if (k == "msgs") MSGS = v;
        else if (k == "pbudget") PBUDGET = v;
        else if (k == "sbudget") SBUDGET = v; else if (k == "rbudget") RBUDGET = v; else if (k == "brate") BRATE = v;
    }
    if (MUT < 0 || MUT >= NMUT) { std::printf("unknown mutant\n"); return 2; }
    std::printf("[%s]\n", kMutants[MUT]);
    int bad = run(seeds, ops);
    return bad ? 1 : 0;
}
