# promotionsim: a model test of run-time promotion (HG11)

The maintainer decided (N1 (b)) that a region's object that becomes
reachable from a shared object at run time is **promoted in place**: it is marked shared at
the store, O(1), and what it reaches follows in the collector's time boxes. It is never an
error. The study's revision 3, section 3.3, sketched the design and said it had no model.
This is that model, written before any engine code. `snakehead/runtime/tests/gc/build.py` does not build it
(that script only globs `snakehead/runtime/tests/gc/`).

It extends the heap/globals study's shared-space model (`sharedsim.cpp`, posted
with the study's revisions 1 and 2): R regions with incremental marks of their own, a shared
heap marked in a shared cycle, random interleavings, and an oracle that recomputes true
reachability at every sweep.

```bash
mkdir -p build                                 # build/ is ignored by the repository's .gitignore
clang++ -std=c++20 -O2 -o build/promotionsim promotionsim.cpp
build/promotionsim scenarios                   # the scripted cases; exits non-zero if one differs from its expected verdict
build/promotionsim mutants                     # the parts that can be removed
build/promotionsim run seeds=300 ops=200000    # random interleavings (key=value settings: see the file's header)
```

## What is modelled

- **Objects:** data, `local(...)` (N2) and region-bound (nodes, tasks, generators; N3).
  - Each object has three reference fields and three header bits: shared (promoted),
    unscanned (the walk has not handled its fields yet), and the region's mark. The shared
    cycle's mark is kept separately.
  - Regions allocate in pages of 8 objects, each with a page record (the side table's region
    id, the page filter). The shared heap is a separate range.
  - Two shared objects stand for the module-level slots.
- **The store entry (XD-R1′ under N1 (b)):** the holder's kind comes from the side table,
  then the page filter, and only if the filter is set, the header. A store into a shared
  holder does the following:
  - it raises for an object of an arena that has not been moved yet (A1);
  - it raises for a `local` value (N2 (i));
  - it adds a region-bound value to the maintainer's inbound set (N3 (a));
  - it promotes any other unpromoted value;
  - if the holder is an *unscanned* promoted object, it handles the value it overwrites
    (fix 1, below);
  - it runs W1 (both halves) during a shared cycle.

  A store into a region's own object runs that region's deletion barrier (plus W2).
- **Promotion:** set the header bit and the page filter, and post the object to its owner's
  queue (multi-producer). An object promoted during a shared cycle is shaded like one born
  marked. If the owner is marking, the object is shaded in its mark too.
- **The walk:** paced boxes of the maintainer's collector unit, at boundaries and (`between=1`)
  between them.
  - It pops queued objects and promotes their unpromoted data children.
  - It adds region-bound and `local` children to the inbound set.
  - It then clears the object's unscanned bit. In an engine this must be a release store, so
    that a store which sees the bit clear also sees the children promoted.
  - `pbudget` sets its pace.
- **The load check:** applied to every reference loaded from any object (finding 3).
  - The loaded value is compared with the side table. If it is in another region's page, the
    header must be read.
  - **The header read and the compare-and-swap are a separate step from the load**, so other
    operations, sweeps and boundaries can come between them.
  - Unpromoted data is then promoted.
  - A region-bound or `local` object raises (N3 (a)).
  - An ended region's unshared object raises ("region X has ended").
- **Region marks:** snapshot-at-the-beginning.
  - The roots are the region's roots, its inbound set and its promotion queue. The queue is
    rescanned at every step, so entries posted during the mark are shaded.
  - The marker traces the region's unshared objects and its *unscanned* promoted objects. It
    shades every shared or promoted object it meets (W2). New objects are born marked.
  - A region's sweep frees unmarked unshared objects and skips promoted ones.
  - It waits until every load check begun before the mark's start has finished (the
    acknowledgement, `gate=2`; finding 2).
- **The shared cycle:** revision 2's cycle.
  - It starts at a boundary and shades the globals. Every live and ending region must finish
    a mark begun after the start. It traces at boundaries and ends when nothing is grey.
  - Its tracer skips the unpromoted children of unscanned promoted objects; the walk handles
    those. It records the region-bound objects it reaches, to refresh the inbound sets, and
    tombstones references into ended regions.
  - Its sweep frees unmarked shared-heap objects and unmarked promoted objects in region
    pages.
- **Messages (N4):** the sender deep-copies the argument (up to 12 objects). The copier reads
  through the load check, and a region-bound object makes the send raise. The receiver adopts
  the copy at the next boundary as new objects of its own.
- **Region end:**
  - The roots are dropped and the region becomes *ending*. Its collector keeps marking and
    walking until the queue is empty (*drained*).
  - After the next shared cycle has tombstoned every reference into the region, and every
    load check begun before that cycle ended has finished (finding 5), its pages are released.
  - Promoted objects in those pages are handed to the shared heap.
- **Arenas and `move()` (S3; added at the design review's request):**
  - A region builds a graph in arena pages. An escape check keeps arena objects out of the
    region's other objects, and the reverse. Under A1, a shared store of an
    arena object before `move()` raises.
  - `move()` detaches the sender's roots, and from then on the side table gives the pages a
    transit id.
  - The receiver adopts the pages at the next boundary: the side table's entries change owner,
    queue and inbound entries go with the pages, the adopted objects are born black, and their
    shared references are shaded during a cycle.
  - `a1=0` models arenas without A1, where arena objects are promoted like any other.
- **Off-frame regions** (`offd=D`, coarse): one region per seed may keep a load check half
  done across up to D boundaries, and starts no mark while it does.
- **The oracle:**
  - Every sweep (region, shared, release) recomputes true reachability. The roots are the live
    regions' roots, their half-done load checks, the globals and the arenas in transit. Every
    field is followed except through dead region-bound or `local` objects of ended regions.
  - Every use by a mutator checks that the object is not freed.
  - Every use checks that the object is the region's own, or shared data. Region-bound and
    `local` objects are owner-only, always. Ownership comes from the arena's state and the
    object's region, not from the design's side table.
  - It also counts as a violation:
    - a collector reading a freed object;
    - a promoted object freed by its old region's sweep;
    - a region-bound or `local` object that gets promoted;
    - a scanned shared object that points to unpromoted data;
    - a data object that reaches "region X has ended";
    - an assertion: fix 1 meeting a scanned or shared-heap holder whose old value is
      unpromoted.

## Results

Windows 11, clang 18.1.7 `-O2`, a shared machine. Each seed runs 2 to 5 regions, with 200,000
operations, 20 boundaries per 1,000 operations, and 25 region ends per 1,000 boundaries.
Stores into shared holders are frequent by design. Settings, unless noted: `f1=2 gate=2
between=1 offd=0 a1=1 pbudget=12`.

**The design with the fixes below: 0 violations.**

| run | seeds × operations | seeds with violations |
|---|---|---|
| default settings | 4,500 × 200,000 | **0** |
| slow walk (`pbudget=1`) | 1,500 × 200,000 | **0** |
| off-frame (`offd=3`) | 1,500 × 200,000 | **0** |
| off-frame with section 3.3's rule instead (`offd=3 gate=1`) | 1,500 × 200,000 | 0 of 1,500 seeds; unsound by case G (finding 2) |
| off-frame with no sweep gate (`offd=3 gate=0`) | 1,500 × 200,000 | 2 of 1,500 seeds (finding 2) |
| collection at boundaries only (`between=0`) | 1,500 × 200,000 | **0** |
| arenas without A1 (`a1=0`) | 1,500 × 200,000 | **0** |
| the `f1=2 gate=2` cells of the f1 × gate × off-frame matrix | 300 × 200,000 each | 0 |

In the 4,500-seed run:
- 37.3M promotions at the store, 25.5M by the walk, 3.9M by the load check, 3.0M of overwritten values (fix 1);
- 2.0M `local` stores refused, 7.6M arena stores refused (A1), 0.6M region-bound loads refused;
- 1.9M shared cycles, 11.2M region sweeps, 449,831 region ends, 9.8M moves;
- 0.97G uses checked.

**Mixed pages:** 56.7% of region pages had the page filter set by a seed's end. That figure
says nothing about a game: the model stores into shared holders on a large share of its
operations, its pages hold 8 objects, and the filter is never cleared. It does show that the
store entry's slow path (filter set, header read) is well exercised: 35.8M stores took
it in the 4,500-seed run.

### Each part is needed

Each part was removed in turn (`mut=N`, 300 seeds × 200,000 operations). "Slow" is
`pbudget=1`: the walk handles one object per step. At the default pace the model's queues
drain within one mark, which hides the parts that matter while an object stays unscanned. A
real queue of 10^5 objects would stay unscanned for many marks.

| # | part removed | default pace | slow walk | other |
|---|---|---|---|---|
| 1 | no promotion at the store (the value is stored as it is) | 300 of 300 | 300 of 300 |  |
| 2 | no load check (a reference loaded from a shared object is used as it is) | 300 of 300 | 300 of 300 |  |
| 3 | the walk marks objects scanned but does not promote their children | 300 of 300 | 300 of 300 |  |
| 4 | a region's marker does not take its promotion queue as roots | 1 of 300 | 300 of 300 |  |
| 5 | a region's sweep does not skip promoted objects | 300 of 300 | 300 of 300 |  |
| 6 | the page filter is not set when an object of the page is promoted | 300 of 300 | 300 of 300 |  |
| 7 | the page filter alone gives the holder's kind (the header bit is not read) | 0 of 300 | 3 of 300 |  |
| 8 | an object promoted during a shared cycle is not shaded | 3 of 300 | 300 of 300 |  |
| 9 | a region's marker does not shade the promoted objects it meets (W2 for promoted) | 300 of 300 | 300 of 300 |  |
| 10 | a region's marker does not trace through unscanned promoted objects | 11 of 300 | 300 of 300 |  |
| 11 | region-bound objects are promoted like data (N3 off) | 300 of 300 | 300 of 300 |  |
| 12 | local(...) objects are promoted like data by the walk and the load check | 300 of 300 | 300 of 300 |  |
| 13 | the message copier reads without the load check | 300 of 300 | 300 of 300 |  |
| 14 | a region ends without finishing the promotion walk of its queue | 300 of 300 | 300 of 300 |  |
| 15 | a region's end frees its promoted objects (no hand-over to the shared heap) | 300 of 300 | 300 of 300 |  |
| 16 | no inbound set (region-bound objects referenced from shared objects are not roots) | 300 of 300 | 300 of 300 |  |
| 17 | an ended region's pages are released at once (not after the next shared cycle) | 295 of 300 | 299 of 300 |  |
| 18 | W1 without its deletion half | 155 of 300 | 135 of 300 |  |
| 19 | W1 without its insertion half | 300 of 300 | 299 of 300 |  |
| 20 | shared-heap objects are not born marked during a cycle (W4) | 300 of 300 | 300 of 300 |  |
| 21 | queue entries added during a mark are never shaded (the queue is a root only at the mark's start) | 8 of 300 | 184 of 300 |  |
| 22 | move() does not hand the arena's queue entries to the receiver | 0 of 300 | 0 of 300 | without A1 (`a1=0`): 300 / 300 of 300 |
| 23 | move() does not hand the arena's inbound entries to the receiver | 0 of 300 | 0 of 300 | without A1 (`a1=0`): 300 / 300 of 300 |
| 24 | adopting a moved arena during a shared cycle does not shade its shared references | 157 of 300 | 158 of 300 |  |
| 25 | move() leaves the arena's pages with the sender until adoption (no transit id in the side table) | 0 of 300 | 0 of 300 | without A1 (`a1=0`): 300 / 300 of 300 |
| 26 | a region's marker reads mark-stack entries whose pages another region has adopted | 168 of 300 | 206 of 300 |  |
| 27 | an ended region's pages are released without waiting for load checks begun before its tombstoning cycle ended | 0 of 300 | 0 of 300 | off-frame (`offd=3`): 0 of 300; case F |
| 28 | the inbound set's refresh ignores entries added during the cycle (only what the cycle reached is kept) | 300 of 300 | 300 of 300 | off-frame (`offd=3`): 300 of 300 |
| 29 | the shared tracer does not tombstone references into ended regions | 135 of 300 | 124 of 300 | off-frame (`offd=3`): 140 of 300 |

- Every part is caught by at least one of the two paces, by an off-frame run, or by a
  scripted case.
- Mutants 4, 10 and 21 are caught only while objects stay unscanned for long. At the default
  pace, the walk scans them before the maintainer's mark could miss their children. Mutant 8 is
  rarer at the default pace for the same reason.
- Mutants 22, 23 and 25 have nothing to do under A1: no arena object is shared before its
  move. They are needed only without A1.
- Mutant 7 (the page filter alone) is rare at random, 0 and 3 of 300. It needs a mark to
  overwrite a private object's field in a mixed page before tracing it. Case H catches it every
  time.
- Mutant 27 is caught by case F. Random search found it in 1 of 1,500 off-frame seeds with no
  sweep gate (before this revision's other changes), and in 0 of 300 here.
- Mutants 28 and 29 need ended regions met by the shared tracer.
- The fix-1 assertion fires only under mutants that already break promotion (1, 2, 3, 14, and
  22 without A1), always together with other violations.

Scripted cases (`build/promotionsim scenarios`), for orderings that the random search reaches
rarely or only under some settings. Each case asserts its expected verdict:

| case | settings | result |
|---|---|---|
| A: the owner, marking, moves a child of its unscanned promoted object to a root, then clears the field | f1=0 / 1 / 2 | **violation** / sound / sound |
| B: an off-frame region's load check spans the maintainer's mark start; the owner cleared the field while not marking | f1=1 with gate 0 / 1 / 2 | **violation** / **violation** / sound |
| | f1=2 with gate 0 / 1 / 2 | sound / sound / sound |
| C: a child promoted after the shared marker passed its parent | full / mut 8 | sound / **violation** |
| D: a node reached through a promoted object, loaded by another region | full / mut 11 / mut 16 | sound / **violation** / **violation** |
| E: another region stores into a promoted object | full / mut 6 | sound / **violation** |
| F: an off-frame load check of an ended region's node, in a page that also holds a promoted object | full / mut 27 | sound / **violation** |
| G: an off-frame load check of a node held by a global; the global is overwritten, the refresh drops the node, its owner marks and sweeps | gate 0 / 1 / 2 | **violation** / **violation** / sound |
| H: a private object in a mixed page; the owner, marking, moves its child to a root and clears the field | full / mut 7 | sound / **violation** |

### The f1 × gate × off-frame matrix (300 seeds each)

| f1 \ gate, offd | 0, 0 | 0, 3 | 1, 0 | 1, 3 | 2, 0 | 2, 3 | between=0 |
|---|---|---|---|---|---|---|---|
| 0: nothing (3.3 as written) | 113 | 255 | 87 | 200 | 113 | 114 | 161 |
| 1: the owner's barrier; promote a foreign value | 0 | 225 | 0 | 166 | 0 | 41 | 0 |
| 2: the walk's deletion barrier (the fix) | 0 | 1 | 0 | 0 | 0 | 0 | 0 |

## Design flaws found, and the fixes (tested in the model)

1. **Section 3.3 has no barrier for an overwritten child of an unscanned promoted object.**
   - Trace (case A):
     1. Region A marks (snapshot: root → P).
     2. A stores P into a global, so P is promoted and unscanned.
     3. A loads P's private child x into a root, then stores null into P.f.
     4. The store entry sees a shared holder, so it runs W1 and not A's deletion barrier. x is
        not shared, so W1 does nothing.
     5. A's marker then scans P and finds the field empty. x was not a root at the snapshot,
        so it stays unmarked, and A sweeps x while its root holds it.
   - Random search without the fix: 113 of 300 seeds at gate 2 (the default), 87 at gate 1, 113 at gate 0, 161 with collection at boundaries only.
   - **Fix (f1=2), the walk's deletion barrier:** a store into an *unscanned* promoted holder
     handles the value it overwrites. Unpromoted data is promoted; a region-bound or `local`
     object goes into its owner's inbound set.
   - **Cost, stated honestly:**
     - It needs the third per-object bit, unscanned. Revision 3 counted two bitmaps; it is now
       three bits plus the page filter. The walk clears the bit with release ordering.
     - The bit is read only on the store entry's mixed-page path, where the header is read
       anyway. So shared-heap holders, scanned promoted holders and every holder in a page
       without promoted objects pay nothing new.
     - On an unscanned holder, the store also loads the old value and compares its side-table
       id: one load from the line being written, and one compare.
     - Outside a shared cycle that load is new. W1 reads the old value only during a cycle.
     - It fired on 3.0% of the stores into shared holders (3,094,560 of 103,952,936) in the 4,500-seed run. This
       model's queues are short, its holders small and its shared stores frequent, so the
       share in a game is unknown.
   - An assertion checks that fix 1 is never needed elsewhere: a store into a scanned or
     shared-heap holder never overwrites an unpromoted data object (0 in every design run).
   - The weaker form f1=1 (the owner's own barrier when it is marking, a promotion when the
     storer is another region) is sound in-frame but not off-frame (finding 2).
2. **Section 3.3's sweep rule does not close the load check's window for off-frame regions.
   The acknowledgement does.**
   - The rule says a region's sweep frees only at or after the boundary that follows its
     mark's start. It fails whenever a half-done check spans two boundaries. Two traces:
   - Case B (an unpromoted child, f1=1):
     1. A's unscanned promoted P holds x.
     2. Off-frame B loads x (side table: A's page) and has not yet read the header.
     3. A clears P.f while not marking, so nothing happens.
     4. A's mark starts at boundary k and finishes at k+1, and A sweeps x.
     5. B then reads x's header after it was freed.

     With f1=2 (fix 1) x is promoted at the clear, so this case is sound under every gate.
   - Case G (a region-bound object; fix 1 does not apply, because the holder is not an unscanned
     promoted object):
     1. Off-frame B, whose mark for the cycle is done, loads node N from a global and has not
        yet read the header.
     2. A overwrites the global.
     3. The shared cycle ends, and its refresh drops N from A's inbound set.
     4. A's next mark misses N, and A sweeps it.
     5. B reads N's freed header.

     Random search, off-frame: 2 of 1,500 seeds with no gate, 0 of 1,500 seeds with section 3.3's rule. Random search does not reach
     that rule's failure; case G does, every time.
   - **Fix: the acknowledgement (gate 2).** No region's sweep frees until every load check
     begun before its mark's start has finished. In-frame regions finish every check before a
     boundary, so this costs them nothing. An off-frame region acknowledges at its next safe
     point, the same handshake HG7 and finding 5 need. With it, every off-frame run is sound.
   - The weaker form of fix 1 (f1=1) is not enough even with the acknowledgement. A ends and
     drains while B's check is half done, and B then meets a lost data object (41 of 300 seeds,
     off-frame, with gate 2).
   - **Recommendation:** f1=2 plus the acknowledgement. Section 3.3's rule becomes
     unnecessary.
3. **The load check applies to every reference load from a holder not proven local, not only
   to loads from shared objects.**
   - Revisions 3 and 4 priced it as "a reference loaded from a shared object's field". Under
     N1 (b) the compiler cannot know that a holder is shared: any promotable holder may have
     been promoted at run time.
   - Stores do not help either. A promoted holder that is still unscanned holds unpromoted
     children, and every other region's load of one must see the side table and promote it.
   - So the check sits on every reference load except where Snakehead proves the holder local or
     the value's kind static.
   - Mutant 2 (no load check) fails 300 of 300.
   - Cost, from revision 3: +0.05 to 0.10 ns hot; about +7 to 8 ns on a cold pointer chase,
     a figure from a loop of revision 4's R kind, with that caveat.
4. **`local` objects inside a promoted graph are not covered by N2 or section 3.3.**
   - N2 (i) checks a `local` value at the shared store. The walk, however, can meet a `local`
     object as a *child* of a promoted one, after the store has been made.
   - The model treats such an object like a region-bound one: it stays in its region, joins
     the inbound set, and another region's load of it raises. This is memory-safe, and the
     object never leaves its region. Promoting it instead (mutant 12) breaks that at once.
   - **Open for the maintainer** (visible to scripts). Options:
     - (a) The load-time error (what the model does).
     - (b) An error at the store. This needs a synchronous walk of the stored graph, which is
       unbounded and is ruled out by section 3.1.
     - (c) A hybrid: (a) in release builds, plus a synchronous walk in test modes that raises
       at the store and names the chain.
   - What (a) changes, visibly:
     - N2's "never reachable from a shared object" becomes "never loadable by another region".
     - The error comes at the other region's load and names the region, not the chain that
       made the object reachable.
     - Sending a shared graph that contains such an object raises in the sender, because the
       copier's load check refuses it.
   - Recommended: (c), so tests point at the store and release builds stay bounded.
5. **An ended region's pages may be released only after half-done load checks finish.**
   - Without promotion, a load check that finds an ended region's page in the side table can
     raise without reading the object. With promotion, that page may also hold promoted
     objects handed over to the shared heap, so whenever the page filter is set the check must
     read the header.
   - Trace (case F; random search: 1 of 1,500 off-frame seeds with no sweep gate in an earlier
     revision, 0 of 300 here):
     1. A ends, with node N kept by a global and a promoted object d in N's page.
     2. An off-frame region B, whose mark for the cycle is already done, loads N from the
        global and has not yet read the header.
     3. The shared cycle tombstones the global's field and ends, and A's pages are released.
     4. B then reads N's freed header.

     In the engine the slot would be reused for a shared allocation, and B would take the new
     object for N.
   - **Fix:** an epoch acknowledgement after the tombstoning cycle has ended. A region's pages
     are released only once every region has passed a safe point after that cycle's end, so
     every load check begun before it has finished.
     - This is the acknowledgement HG7 already needs for off-frame regions.
     - Loads after the cycle cannot find a reference into the region.
     - In-frame regions are at safe points at every boundary, so for them it costs nothing.
   - A cheaper partial measure: a check on an ended region's page with the filter clear raises
     without reading the header.
6. **Arenas and `move()`** (the design review's question 2).
   - **Under A1** (an arena's objects are local until `move()`, and a shared
     store of one raises), no arena object is promoted before its move. Two rules remain, each
     with a mutant:
     - (c) **Adoption during a shared cycle shades the adopted objects' shared references**
       (mutant 24: 157 of 300). This is revision 2's "addition 7" again, for arenas.
     - (d) **A region's marker skips mark-stack entries whose page another region has
       adopted** (a side-table compare on pop). Otherwise it reads objects the receiver may
       already have freed, and in an engine it would write mark bits into another region's
       pages (mutant 26: 168 of 300, 206 with the slow walk).
   - **Needed only without A1** (`a1=0`), where an arena object can be promoted before its
     move:
     - (a) from `move()`, the arena's pages carry a transit id in the side table (mutant 25:
       300 of 300 without A1);
     - (b) adoption hands the arena's queue and inbound entries to the receiver (mutants 22
       and 23: 300 and 300 of 300 without A1). Otherwise the old owner's walk handles an object it no
       longer owns, skips its children (now the receiver's) and marks it scanned, so nobody
       traces them. This was the review's concern that "the old owner's promotion queue still
       points into it".
   - Under A1 these three mutants find nothing (0 of 300 at both paces). The model keeps the
     rules, because they cost nothing when unused.
7. **Recorded, not flaws:**
   - The promotion queue is a root of the maintainer's marks, rescanned at every step (mutants 4
     and 21). Through the owner's W2 it is also a root of the shared cycle, so an unscanned
     object that only the queue holds is not freed under the walk.
   - An ending region keeps marking (inbound set and queue as roots) until it is drained, and
     counts among the regions the shared cycle waits for.
   - The inbound set's refresh must keep entries added during the cycle (mutant 28), and the
     shared tracer must tombstone references into ended regions (mutant 29).

The design review's question 1 (a region-bound object met inside a promoted object):
- The walk adds it to the maintainer's inbound set.
- Another region's load check refuses it (N3 (a)) and adds nothing, since that region may not
  hold it.
- Until the walk reaches the parent, the queue keeps the parent,
  and so the node, alive. If the parent's field is overwritten first, fix 1 adds the node to
  the inbound set.
- Case D and mutant 16 show that the inbound set is needed.

## What is not modelled

- **Real concurrency.** Operations interleave one at a time, and only the load check's two
  halves are split.
  - The walk and the markers scan an object atomically; races field by field against a
    concurrent store are not modelled.
  - Memory ordering is not modelled (x86-64 and arm64, HG16).
  - Races on a shared object's fields are interleavings: "wrong answers" are allowed, and
    memory safety is checked.
- **Off-frame regions** are modelled only as a load check held across boundaries. Their marks
  beside the shared cycle (HG7) are not modelled.
- **Containers** (backing arrays, locks; HG4), sizes, the pacer, budgets in time, and the
  cost of anything.
- **Frozen data** and resources.
- **Page reuse:** freed slots and released pages are never reused, so a stale reference is
  always caught, but an id reused while still referenced is not modelled. The page filter is
  never cleared.
- **The compiler's side:** placement inference, static elision of checks, and promotable
  versus proven-local sites. Every data allocation here is promotable.
- **Message copies** are bounded at 12 objects. Identity-keyed containers are not rebuilt.
- **`Handle`s.**
- **Generational collection** (R2 is deferred).
