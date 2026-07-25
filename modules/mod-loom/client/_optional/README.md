# client/_optional — not shipped by default

## Loom (skillTree reskin)
A partial CoffingQuest-themed reskin of the Ebonhold **skillTree** only. It was
moved out of the ship tree because `ProjectEbonhold` already ships a `skillTree`
module that matches the `AAM0x9` protocol the `LoomSkillTree` server speaks —
shipping both would put two skill-tree UIs on the same messages.

To use this reskin instead of ProjectEbonhold's skillTree:
1. Confirm `Loom`'s skillTree uses the same AAM0x9 opcodes as `LoomSkillTree.cpp`
   (it may have been built on a different `LoomNet` transport — verify before relying on it).
2. Move `Loom` back into `client/Interface/AddOns/`.
3. Delete the four `modules\skillTree\*` lines from
   `Interface\AddOns\ProjectEbonhold\projectebonhold.toc`.

Until verified, ProjectEbonhold's skillTree is the safe, protocol-correct choice.
