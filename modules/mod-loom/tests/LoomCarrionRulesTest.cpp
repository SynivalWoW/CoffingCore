#include "../src/LoomCarrionRules.h"

static_assert(Loom::CarrionCount(1, 0, 20, 0) == 1);
static_assert(Loom::CarrionCount(1, 1, 20, 0) == 2);
static_assert(Loom::CarrionCount(1, 1, 20, 1) == 1);
static_assert(Loom::CarrionCount(3, 10, 20, 9) == 6);
static_assert(Loom::CarrionCount(3, 20, 20, 9) == 9);
static_assert(Loom::CarrionCount(3, 255, 20, 0) == 9);
static_assert(Loom::CarrionCount(9, 20, 20, 0) == 20);
static_assert(Loom::CarrionCount(100, 20, 999, 0) == 255);
