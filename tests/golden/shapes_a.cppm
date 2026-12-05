// Snakehead source: shapes_a.py
//
// shapes_a is one module of an import cycle, whose C++ is the unit shapes_b.cycle_:
// this module makes shapes_a's name import it.

export module shapes_a;

export import shapes_b.cycle_;
