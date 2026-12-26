# Short-lived objects: what would make them cheaper

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed: a study** (measured 2026-12-26). The question: typed Havlak takes about 6 times Node's time and CD twice, although
their types are full ([faster-than-node.md](faster-than-node.md), section 5). Is a generation of young objects the answer?
**It is not, by these figures**: one was built as a trial and is slower. Proposed: the time outside the collector now, and a first mark after 4 MiB (5 to 7% of two programs); marking on another thread as the one change that could take a third off Havlak.

One machine (4 cores of a Xeon at 2.1 GHz, 2 MB of second-level cache a core), clang 18, `-O3` with link-time optimisation; processor time, the least of 5 to 9
runs. The programs are the typed Havlak and CD, Havlak without hints, a tree of lists (Storage, without hints) and a linked list of
100,000 nodes made and dropped 300 times. All **[m]** measured unless marked **[e]**.

## 1. Where the time is

| program | time | collector, of the time | of which marking | allocated |
|---|---:|---:|---:|---:|
| Havlak, typed | 0.22 s | 32-35% | 29-33% | 342 MB |
| Havlak, no hints | 0.12 s | 18-21% | 16-18% | 137 MB |
| Storage | 0.18 s | 16% | see below | 796 MB |
| linked list | 0.31 s | 31-33% | 24-27% | 915 MB |
| CD, typed | 0.045 s | 3.5% | see below | 94 MB |

(A mark that starts and ends in one step is counted under the collector alone.) So whatever is done to the collector, **CD gains at most 3.5%
and Havlak a third**. CD's 45 ms against Node's 24 are its own code, its calls' entries and its allocations.

**Memory used again is cheap whatever the size of the area.** An object of 48 bytes zeroed and written, over an area used again and again:

| area | 256 KB | 1 MB | 2 MB | 4 MB | 32 MB | 256 MB | fresh from the system |
|---|---:|---:|---:|---:|---:|---:|---:|
| ns an object | 2.1 | 2.2 | 2.7 | 3.0 | 2.8 | 7.0 | 10.0 |

The programs take longer with the collector off because memory fresh from the system costs 10 ns an object (page faults), not because
the area leaves the cache: a young area that fits the cache is worth 0.8 ns an object over today's 2 to 4 MB, 2% of Havlak **[e]**.

**Marking costs cache misses, not instructions**: 6 ns an object where objects lie in the order they refer to each other, 14 ns (10,000 objects),
32 ns (100,000) and 84 ns (a million) where they lie mixed. Havlak's are mixed.

## 2. The trial: a generation that does not move

Marks that stay (sticky mark bits): an object found by a collection is old until the next whole one. A small collection traces the roots, the
generator frames and what was remembered, and sweeps only the pages used since. Hosts' pointers and conservative roots are not touched.
Every small collection of the check runs was compared with a whole mark, and missed nothing.

| young area | Havlak | Havlak, no hints | Storage | linked list | CD |
|---|---:|---:|---:|---:|---:|
| today (no generation) | 0.224-0.241 s | 0.122-0.131 | 0.177 | 0.332 | 0.046 |
| 1 MB | 0.277 | 0.138 | 0.281 | 0.463 | 0.052 |
| 2 MB | 0.275 | 0.136 | 0.228 | 0.397 | 0.051 |
| 4 MB | 0.255 | 0.137 | 0.196 | 0.325 | 0.051 |
| 8 MB | 0.219 | 0.139 | 0.186 | 0.278 | 0.052 |

- **The barrier costs CD 10%**, which has next to nothing to gain: each store asks whether its holder is old (side table, page header, a bit), about 14
  instructions, always, where today a store asks one flag.
- **The objects do not die young enough.** Havlak marks 1.9 million objects in the small collections of 1 MB and still 1.6 million in those of
  4 MB, beside 1.2 million in 5 whole ones: what one run of the algorithm makes lives until the next replaces it. Storage's tree of
  1 MB is half alive whenever 1 MB was allocated.
- Remembering the value stored instead of its holder was tried first: 74% of what Havlak's small collections marked came from there, overwritten or not. The holder
  is right, and needs a second bit a cell (512 bytes a page).

## 3. A nursery that copies

It would allocate in about 10 instructions instead of 14, save the sweep (3% or less), and pay the same barrier. Its survivors cost a copy and
the update of every reference where the trial only set a bit, so **where the trial loses it loses more [e]**, but for one gain the trial
does not have: survivors lie together, in the order they were reached, which would make later marks cheaper (section 1: up to 84 ns to 6).

What it asks for: after every safe point the C++ code reads its references again from the shadow stack (today the locals stay in registers, and
a function without a frame has none written); a host's pointer, a handle's object, and with conservative roots every word that looks
like an address pin their block, so blocks must be able to stay (as the mini collector's do, [moving_gc.md](moving_gc.md)); `id()` by numbers is there already.
That is every generated function and the host interface, for programs that then gain little by it. **Not proposed.** It becomes interesting again if a
program is found whose objects die within 1 MB and whose collector takes more than a third of the time.

## 4. What is cheap

| change | Havlak | no hints | Storage | linked list | CD | memory |
|---|---:|---:|---:|---:|---:|---|
| first mark after 4 MiB instead of 2, the factor 2 as today | 0 | 0 | -7% | -5% | 0 | at most 2 MB |
| first mark after 4 MiB, 4 times what is live | -13% | 0 | -20% | -13% | -11% | Havlak 69 to 114 MB |
| ... after 3 MiB, 3 times | -6% | -3% | -7% | -18% | 0 | 69 to 92 MB |
| tested and rejected: buffers and strs marked without being put among the grey objects | 0 | 0 | 0 | 0 | 0 | |
| tested and rejected: the next 8 grey objects prefetched | -5% | -2% | +5% | +10% | | trees +4% |

Most of the gain is the factor's, and is paid in memory. Proposed: the program's own heap marks first after **4 MiB instead of 2**,
the factor stays 2.

**Marking on another thread.** The barrier and its log are what it needs: the program's thread logs what it stores, the marker
traces, the roots are taken at the start and again at the end. Bound: Havlak -30%, the linked list -25%, Havlak without hints -17% in elapsed time **[e]**, none for CD; the processor
time stays. The work: the marker reads fields while the program writes them, which builds with threads already have right (one word
a field, a list's block and length behind one word) and others do not: they would pay that form's cost, not measured yet. The sweep stays where it is.
Not for the mini collector, one-threaded hosts and WebAssembly. Weeks **[e]**.

## 5. Proposal

1. The time outside the collector, which is all of CD's and two thirds of Havlak's: the entry of functions on a cycle, the error flag, a list's first
   block (Havlak makes two empty lists a node, and a block for each that is used), the zeroing done twice in a constructor.
2. The floor of 4 MiB (an hour, and its tests). **Built** (memory.md, "When a mark starts").
3. Then marking on another thread, if Havlak and programs like it are still the ones that matter: first the cost of the one-word fields
   on programs without threads, which takes a day to measure.
4. No generation, moving or not.
