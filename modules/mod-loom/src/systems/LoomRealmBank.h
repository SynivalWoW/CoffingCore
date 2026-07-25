/*
 * mod-loom — LoomRealmBank.h
 *
 * R2-15 "Realm Bank" — an ACCOUNT-WIDE tabbed item vault (5 tabs x 72 slots)
 * shared by every character on one account, rendered by the same client
 * voidStorage module as the per-character Void Storage (the client splits its
 * 10 tabs into 5 Personal + 5 Realm). Entry+count only; enchant/suffix/
 * durability data never crosses the wire. v1 is RETRIEVE-ONLY: there is no
 * client deposit opcode, so the only way items enter the bank is the
 * `.realmbank add` GM testing command.
 *
 * Account-keyed twin of LoomVoidStorage: rows live in
 * characters.account_loom_realm_bank keyed by account_id (NOT guid), so two
 * characters on one account share one vault and cannot collide (the account id
 * is part of the primary key — LoomCollections account-wide pattern).
 *
 * Speaks the AAM0x9 transport (LoomComm) to the voidStorage client:
 *   CS 53 set-using/open-tab | 54 retrieve slot | 55 request tab contents
 *   SS 105 tab content snapshot | 106 retrieve-result | 107 deposit-result
 */
#ifndef MOD_LOOM_REALMBANK_H
#define MOD_LOOM_REALMBANK_H

void AddSC_loom_realm_bank();

#endif // MOD_LOOM_REALMBANK_H
