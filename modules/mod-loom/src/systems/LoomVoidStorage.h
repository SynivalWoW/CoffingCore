/*
 * mod-loom — LoomVoidStorage.h
 *
 * Project Ebonhold "Void Storage" — a 10-tab x 72-slot per-character vault
 * rendered by the client voidStorage module (entry+count only; enchant/suffix/
 * durability data never crosses the wire). v1 is RETRIEVE-ONLY: the client has
 * no deposit opcode (the original design intercepted bank deposits server-side
 * while the CS 50 flag was set — that client hook is commented out), so the
 * only way items enter the vault today is the `.void add` GM testing command.
 *
 * Speaks the AAM0x9 transport (LoomComm) to the Ebonhold voidStorage client:
 *   CS 50 set-using/open-tab | 51 retrieve slot | 52 request tab contents
 *   SS 100 tab content snapshot
 */
#ifndef MOD_LOOM_VOIDSTORAGE_H
#define MOD_LOOM_VOIDSTORAGE_H

void AddSC_loom_voidstorage();

#endif // MOD_LOOM_VOIDSTORAGE_H
