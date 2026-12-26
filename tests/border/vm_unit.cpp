// The VM, as a program compiled to C++ holds it (built with SNAKEHEAD_VM_BORDER: tests/border_test.py)
// (with the desktop profile's options, as `snakehead build` gives them)
#define SNAKEHEAD_VM_IMAGE_RAM 1
#define SNAKEHEAD_VM_QUICKEN 1
#define SNAKEHEAD_VM_CACHES 1
#include "../../runtime/vm/vm.cpp"
