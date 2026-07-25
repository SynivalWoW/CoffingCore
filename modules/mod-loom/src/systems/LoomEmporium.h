/*
 * mod-loom — LoomEmporium.h
 *
 * Ser Coffington's Trader Emporium (R2-16): a cosmetics store that EXTENDS the
 * shop model but is paid for with two BAG-ITEM currencies instead of account DP:
 *   1297307  Ser Coffington's Coins
 *   1297308  Soul-Shards
 *
 * Catalog comes from world `mod_loom_emporium_catalog` (entries) + flat
 * per-category prices from `mod_loom_emporium_price`. On purchase the server
 * debits both currency items from the buyer's bags (DestroyItemCount, after a
 * HasEnough probe) and grants the cosmetic into the SAME account-wide collection
 * the Wardrobe / Illusions panels read:
 *   transmog  -> account_loom_appearances (account, display_id)
 *   illusion  -> account_loom_illusions   (account, enchant_id)
 *
 * Transport: LoomComm AAM0x9, clean 2700 opcode band (no collision — verified
 * against LoomComm.h + !LoomShim/net.lua; 27xx is otherwise empty in the opcode
 * space, only used as item/spell/node IDs elsewhere).
 *   CS 2700 REQUEST_EMPORIUM_CATALOG   ""           ask for catalog + balances
 *   CS 2701 REQUEST_EMPORIUM_PURCHASE  "<entryId>"  buy a catalog entry
 *   SS 2700 SEND_EMPORIUM_CATALOG      "<coinItem>,<shardItem>,<coins>,<shards>|
 *                                       P<cat>:<coins>:<shards>;...|
 *                                       <entry>#<cat>#<cosmeticId>#<owned0|1>---..."
 *   SS 2701 SEND_EMPORIUM_PURCHASE_RESULT  "1,<entry>" | "0,<reason>"
 */
#ifndef MOD_LOOM_EMPORIUM_H
#define MOD_LOOM_EMPORIUM_H

void AddSC_loom_emporium();

#endif // MOD_LOOM_EMPORIUM_H
