/*
 * mod-loom — LoomBazaar.h
 *
 * The Bazaar (sibling of Ser Coffington's Trader Emporium): a ROTATING cosmetics
 * store paid for with the same two BAG-ITEM currencies the Emporium uses:
 *   1297307  Ser Coffington's Coins
 *   1297308  Soul-Shards
 *
 * Unlike the Emporium (which sells its whole catalog every day), the Bazaar
 * surfaces only a DETERMINISTIC weekly K-subset of a much larger pool
 * (mod_loom_bazaar_catalog, ~3930 rows). The current stock is a pure function of
 * the wall-clock period index + a per-category salt — no persisted rotation
 * state — so every shard and every relog agrees on "what's in stock this week".
 *
 * Catalog comes from world `mod_loom_bazaar_catalog` (entries) + per
 * (category,rarity) prices from `mod_loom_bazaar_price` (rarity 0 = fallback).
 * On purchase the server grants the asset into the SAME account-wide collections
 * the Wardrobe reads (transmog) / a Bazaar-owned ledger (mounts) and debits both
 * currency items AND the character_manastorm_currency ledger so the login
 * reconcile can never refund the spend:
 *   transmog -> account_loom_appearances     (account, display_id)
 *   mount    -> AddItem(itemId,1) + account_loom_bazaar_purchases (account, entry)
 *   bundle   -> account_loom_appearances for every member display_id
 *
 * Transport: LoomComm AAM0x9, clean 2710 opcode band (verified empty in
 * LoomComm.h + !LoomShim/net.lua; the Emporium owns 2700/2701, NPC creator
 * 2720-2726, so 2710/2711 are free).
 *   CS 2710 REQUEST_BAZAAR_CATALOG   ""           ask for stock + balances
 *   CS 2711 REQUEST_BAZAAR_PURCHASE  "<entryId>"  buy a stocked entry
 *   SS 2710 SEND_BAZAAR_CATALOG
 *       "<coinItem>,<shardItem>,<coins>,<shards>,<secondsToRotation>|
 *        P<cat>:<rarity>:<coins>:<shards>;...|
 *        <entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned>---..."
 *   SS 2711 SEND_BAZAAR_PURCHASE_RESULT  "1,<entry>" | "0,<reason>"
 */
#ifndef MOD_LOOM_BAZAAR_H
#define MOD_LOOM_BAZAAR_H

void AddSC_loom_bazaar();

#endif // MOD_LOOM_BAZAAR_H
