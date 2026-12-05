// Snakehead source: pc/a.py
//
// pc.a is one module of an import cycle, whose C++ is the unit pc.b.cycle_:
// this module makes pc.a's name import it.

export module pc.a;

export import pc.b.cycle_;
