// Snakehead source: cyclepkg/units.py
//
// cyclepkg.units is one module of an import cycle, whose C++ is the unit cyclepkg.units.cycle_:
// this module makes cyclepkg.units's name import it.

export module cyclepkg.units;

export import cyclepkg.units.cycle_;
