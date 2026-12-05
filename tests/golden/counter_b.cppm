// Snakehead source: counter_b.py
//
// counter_b is one module of an import cycle, whose C++ is the unit counter_b.cycle_:
// this module makes counter_b's name import it.

export module counter_b;

export import counter_b.cycle_;
