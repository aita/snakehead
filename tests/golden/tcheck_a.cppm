// Snakehead source: tcheck_a.py
//
// tcheck_a is one module of an import cycle, whose C++ is the unit tcheck_b.cycle_:
// this module makes tcheck_a's name import it.

export module tcheck_a;

export import tcheck_b.cycle_;
