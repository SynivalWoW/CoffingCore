// Standalone compile-time contract; does not link or build the server.
#include "../src/LoomGatherPolicy.h"
static_assert(LoomGatherSpell(3, true, 65, 65) == 2575);  // Mining, minimum skill.
static_assert(LoomGatherSpell(3, true, 64, 65) == 0);
static_assert(LoomGatherSpell(2, true, 1, 1) == 2366);   // Herbalism.
static_assert(LoomGatherSpell(2, false, 300, 1) == 0);
static_assert(LoomGatherSpell(5, false, 0, 0) == 3365);  // Ordinary opening.
static_assert(LoomGatherSpell(1, true, 450, 1) == 1804);  // Pick Lock, rogue with skill.
static_assert(LoomGatherSpell(1, false, 0, 1) == 0);
