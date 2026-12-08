// Snakehead source: tcheck_b.py
//
// tcheck_b is one module of an import cycle, whose C++ is the unit tcheck_b.cycle_:
// this module makes tcheck_b's name import it.

export module tcheck_b;

export import tcheck_b.cycle_;
