// Snakehead source: counter_a.py
//
// counter_a is one module of an import cycle, whose C++ is the unit counter_b.cycle_:
// this module makes counter_a's name import it.

export module counter_a;

export import counter_b.cycle_;
