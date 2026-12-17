# Loom Loot

The server collects claimable loot from direct open-world creature kills, solo or grouped, without a perk,
cosmetic, companion, or installed client addon. The realm can turn it off with `LoomLoot.Enable = 0`.
Build both Loom modules as static modules to expose the optional character toggle in Loom Hub.
The native `character_settings` save path persists an explicit choice; no setting means enabled.

The kill hook queues a player-owned event for each nearby member of the corpse's tap group (or the solo owner).
It runs after death hooks can modify or suppress loot, resolves
the corpse in the same map/instance, and asks the native loot pipeline to transfer the allowed slots. Native tap,
eligibility, phase, line of sight, interaction range, inventory, and play-time restrictions are preserved. The hook
does not open or replace an existing loot window. Non-storable items stay on their corpse; there is no mailing,
item recreation, or reroll. Group Loot and Need Before Greed use native rolls, Master Loot keeps its assignment
rules, and Round Robin keeps the assigned turn even if the bags are full. Free For All uses native eligibility;
gold uses native group sharing. Roll winners and master-loot recipients receive items via the existing core path.
Pet/totem kill, gathering, container, skinning, and instanced loot remain manual
unless another existing native feature (such as a companion) handles them.

Bridge messages are `2966` (empty request; reply `1\t0`, `1\t1`, or `disabled`) and `2967` (only `0` or `1` for
the requesting character, then reply on `2966`). While disabled, `2967` cannot mutate the saved preference.

The gameplay scenario at `tests/loom-auto-loot.json` covers default pickup, opt-out persistence, invalid input,
and a full-bag fallback on the exact corpse. It needs the new server binary and the realm gate enabled on an isolated
test realm. It is not a live-server migration or configuration change.

## Remaining integration

- Affix families need a data-driven slot and item-class contract before any rolled or transferred modifier is
  granted. Use native item-instance ownership and slot rules; keep weapon-local damage/speed family effects
  separate from armor-only defense modifiers. Heroic tags and sockets need an explicit effect/stacking policy.
- Attunement needs verified baseline stat extraction per supported equipment slot and a once-per-item contribution
  of 2%, independent of bonuses it generates. Equipping, removal, inventory transfer, and relog must reconcile
  by item GUID; never add stats opportunistically from a loot packet. Integrate Loom Surveyor only when the
  attunement progression authority exists.
- Container and radius-based resource pickup needs separate eligibility for locksmithing, profession skill/tool,
  ownership, encounter/quest state, loot method, reach, and line of sight. Do not call a generic loot opener for
  unopened or locked objects. Resource banking, salvage/refunds, and the affix extraction UI are not installed here.
