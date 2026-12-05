// Snakehead source: cyclepkg/world.py
//
// cyclepkg.world is one module of an import cycle, whose C++ is the unit cyclepkg.units.cycle_:
// this module makes cyclepkg.world's name import it.

export module cyclepkg.world;

export import cyclepkg.units.cycle_;
