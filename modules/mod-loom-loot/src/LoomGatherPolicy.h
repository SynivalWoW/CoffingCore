#pragma once

// Lock.dbc action -> ordinary Wrath gathering spell. Unknown/key-only locks stay manual.
constexpr unsigned LoomGatherSpell(unsigned action, bool trained, unsigned skill, unsigned minimum)
{
    if (action == 5)
        return 3365;
    if (!trained || skill < minimum)
        return 0;
    return action == 1 ? 1804 : action == 2 ? 2366 : action == 3 ? 2575 : 0;
}
