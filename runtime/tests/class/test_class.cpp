// SPDX-License-Identifier: MIT
/*
 * snakehead::Class's tests (snakehead/runtime/tests/class): constant classes, a class made at run
 * time, the subtype test with and without a secondary list, ids and well_formed(). One
 * executable with its own runner: `python runtime/tests/class/build.py` from snakehead/ builds and
 * runs it, and prints a line per test; it exits with 1 if any check failed.
 */
#include "snakehead/class/class.hpp"

#include <cstdio>
#include <cstring>
#include <memory>

namespace {

int failures = 0;

#define CHECK(e) ((e) ? (void)0 : (++failures, (void)std::printf("  %s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #e)))

using snakehead::Class;
using snakehead::ClassFlags;

/* A constant hierarchy, as an engine's built-ins or a compiler's classes are written:
 * Object <- Node <- Node2D <- Sprite, and Object <- Image (FINAL). Declared first, so
 * that each display can name its class; no code runs at start-up. */
extern const Class OBJECT, NODE, NODE2D, SPRITE, IMAGE;
constexpr const Class *OBJECT_DISPLAY[] = {&OBJECT};
constexpr const Class *NODE_DISPLAY[] = {&OBJECT, &NODE};
constexpr const Class *NODE2D_DISPLAY[] = {&OBJECT, &NODE, &NODE2D};
constexpr const Class *SPRITE_DISPLAY[] = {&OBJECT, &NODE, &NODE2D, &SPRITE};
constexpr const Class *IMAGE_DISPLAY[] = {&OBJECT, &IMAGE};
constexpr Class OBJECT{"Object", snakehead::class_id("t", "Object"), nullptr, 0, OBJECT_DISPLAY};
constexpr Class NODE{"Node", snakehead::class_id("t", "Node"), &OBJECT, 1, NODE_DISPLAY};
constexpr Class NODE2D{"Node2D", snakehead::class_id("t", "Node2D"), &NODE, 2, NODE2D_DISPLAY};
constexpr Class SPRITE{"Sprite", snakehead::class_id("t", "Sprite"), &NODE2D, 3, SPRITE_DISPLAY};
constexpr Class IMAGE{"Image", snakehead::class_id("t", "Image"), &OBJECT, 1, IMAGE_DISPLAY, nullptr, 0,
                      ClassFlags::FINAL};

/* the id is a constant expression */
static_assert(snakehead::class_id("builtins", "int") != snakehead::class_id("builtins", "str"));
static_assert(snakehead::display_length(nullptr) == 1);

void constant_classes_are_well_formed()
{
    for (const Class *c : {&OBJECT, &NODE, &NODE2D, &SPRITE, &IMAGE})
        CHECK(snakehead::well_formed(*c));
}

void is_a_follows_the_primary_chain()
{
    CHECK(snakehead::is_a(SPRITE, SPRITE));
    CHECK(snakehead::is_a(SPRITE, NODE2D));
    CHECK(snakehead::is_a(SPRITE, NODE));
    CHECK(snakehead::is_a(SPRITE, OBJECT));
    CHECK(!snakehead::is_a(NODE2D, SPRITE));   /* deeper than it: no display read */
    CHECK(!snakehead::is_a(SPRITE, IMAGE));    /* same depth range, another branch */
    CHECK(!snakehead::is_a(IMAGE, NODE));
    CHECK(snakehead::is_a(IMAGE, OBJECT));
}

void a_class_made_at_run_time()
{
    /* as a registry makes one: the class first, then its display, which it owns */
    Class player{"Player", snakehead::class_id("__main__", "Player"), &SPRITE, SPRITE.depth + 1};
    std::size_t n = snakehead::display_length(&SPRITE);
    CHECK(n == 5);
    std::unique_ptr<const Class *[]> display(new const Class *[n]);
    snakehead::fill_display(&SPRITE, &player, display.get());
    player.display = display.get();
    CHECK(snakehead::well_formed(player));
    CHECK(display[0] == &OBJECT && display[3] == &SPRITE && display[4] == &player);
    CHECK(snakehead::is_a(player, NODE2D));
    CHECK(!snakehead::is_a(SPRITE, player));

    /* a root made at run time */
    Class root{"Root", 0, nullptr, 0};
    const Class *one[1];
    snakehead::fill_display(nullptr, &root, one);
    root.display = one;
    CHECK(snakehead::well_formed(root));
    CHECK(snakehead::is_a(root, root));
    CHECK(!snakehead::is_a(root, OBJECT));
}

void the_secondary_list_answers_the_rest()
{
    /* a field-less mixin beside the primary chain, as multiple inheritance would have it */
    Class mixin{"Mixin", 0, nullptr, 0};
    const Class *mixin_display[1];
    snakehead::fill_display(nullptr, &mixin, mixin_display);
    mixin.display = mixin_display;

    const Class *secondary[] = {&mixin};
    Class both{"Both", 0, &NODE2D, 3, nullptr, secondary, 1};
    const Class *display[4];
    snakehead::fill_display(&NODE2D, &both, display);
    both.display = display;
    CHECK(snakehead::well_formed(both));
    CHECK(snakehead::is_a(both, NODE2D));
    CHECK(snakehead::is_a(both, mixin));
    CHECK(!snakehead::is_a(both, IMAGE));
    CHECK(!snakehead::is_a(mixin, both));
}

void well_formed_finds_broken_ancestry()
{
    /* a display that does not end with the class */
    Class wrong{"Wrong", 0, &NODE, 2, NODE2D_DISPLAY};
    CHECK(!snakehead::well_formed(wrong));
    /* a depth that is not its base's plus one */
    const Class *display[3];
    Class deep{"Deep", 0, &NODE, 1};
    snakehead::fill_display(&NODE, &deep, display);
    deep.display = display;
    CHECK(!snakehead::well_formed(deep));
    deep.depth = 2;
    CHECK(snakehead::well_formed(deep));
    /* a FINAL base */
    Class under{"Under", 0, &IMAGE, 2};
    snakehead::fill_display(&IMAGE, &under, display);
    under.display = display;
    CHECK(!snakehead::well_formed(under));
    /* a secondary count with no list */
    Class missing{"Missing", 0, nullptr, 0, nullptr, nullptr, 1};
    const Class *own[1] = {&missing};
    missing.display = own;
    CHECK(!snakehead::well_formed(missing));
    /* no display at all */
    Class none{"None"};
    CHECK(!snakehead::well_formed(none));
}

void ids_are_fnv1a_of_the_qualified_name()
{
    /* FNV-1a 64 of "__main__.Shape", written out */
    std::uint64_t h = 0xcbf29ce484222325ull;
    for (const char *p = "__main__.Shape"; *p; ++p)
        h = (h ^ static_cast<unsigned char>(*p)) * 0x100000001b3ull;
    CHECK(snakehead::class_id("__main__", "Shape") == h);
    CHECK(snakehead::class_id("a", "b.c") != snakehead::class_id("a.b", "d"));
}

struct Test {
    const char *name;
    void (*fn)();
};

const Test TESTS[] = {
    {"constant_classes_are_well_formed", constant_classes_are_well_formed},
    {"is_a_follows_the_primary_chain", is_a_follows_the_primary_chain},
    {"a_class_made_at_run_time", a_class_made_at_run_time},
    {"the_secondary_list_answers_the_rest", the_secondary_list_answers_the_rest},
    {"well_formed_finds_broken_ancestry", well_formed_finds_broken_ancestry},
    {"ids_are_fnv1a_of_the_qualified_name", ids_are_fnv1a_of_the_qualified_name},
};

}  // namespace

int main(int argc, char **argv)
{
    int failed = 0, ran = 0;
    for (const Test &t : TESTS) {
        bool named = argc <= 1;
        for (int i = 1; i < argc; ++i)
            named = named || std::strcmp(argv[i], t.name) == 0;
        if (!named)
            continue;
        int before = failures;
        t.fn();
        ++ran;
        bool ok = failures == before;
        failed += ok ? 0 : 1;
        std::printf("%s %s\n", ok ? "ok  " : "FAIL", t.name);
    }
    std::printf("%d tests, %d failed\n", ran, failed);
    return failed == 0 ? 0 : 1;
}
