// Snakehead source: shapes_b.py
//
// shapes_b is one module of an import cycle, whose C++ is the unit shapes_b.cycle_:
// this module makes shapes_b's name import it.

export module shapes_b;

export import shapes_b.cycle_;
