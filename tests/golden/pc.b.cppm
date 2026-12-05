// Snakehead source: pc/b.py
//
// pc.b is one module of an import cycle, whose C++ is the unit pc.b.cycle_:
// this module makes pc.b's name import it.

export module pc.b;

export import pc.b.cycle_;
