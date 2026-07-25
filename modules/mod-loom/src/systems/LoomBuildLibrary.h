/*
 * mod-loom — LoomBuildLibrary.h
 *
 * Project Ascension "Build Library" — a server-wide library of shared character
 * builds (advancement-grid loadouts). Players publish a build (name + class/spec
 * tag + "<entry>:<rank>;..." node list) from the build editor, browse everyone's
 * builds, rate them (one toggle-upvote per account), bookmark them per character,
 * and delete their own. The server stores the node payload opaquely; the client
 * stages it onto the advancement engine itself (C_CharacterAdvancement).
 *
 * Speaks the AAM0x9 transport (LoomComm) to !LoomAscensionShim/buildcreator.lua:
 *   CS 2900 query | 2901 get | 2902 save | 2903 rate | 2904 delete | 2905 bookmark
 *   SS 2900 list  | 2901 detail | 2902 result (the client's universal refresh signal)
 */
#ifndef MOD_LOOM_BUILDLIBRARY_H
#define MOD_LOOM_BUILDLIBRARY_H

void AddSC_loom_buildlibrary();

#endif // MOD_LOOM_BUILDLIBRARY_H
