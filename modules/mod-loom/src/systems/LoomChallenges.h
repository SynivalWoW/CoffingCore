/*
 * mod-loom — LoomChallenges.h
 *
 * Challenges + custom Trials for the Ascension ChallengesUI shim
 * (!LoomAscensionShim/challenges.lua → C_Challenge + C_TrialCreator).
 *
 * Challenges are iron-man style rule sets from the world `mod_loom_challenges`
 * catalog. A character may activate any number of ungrouped challenges, but at
 * most one per exclusivity group (group_id != 0). v1 enforcement is persistence
 * + flags: the active set survives relog, best level reached while active is
 * tracked, and a completion is counted on reaching the completion level
 * (Loom.Challenges.CompleteLevel). The rule sets themselves are honor-system.
 *
 * Trials are player-authored challenge notes shared server-wide (loom_trials),
 * with a one-vote-per-account rating toggle and a per-character active trial.
 *
 * Speaks the AAM0x9 transport (LoomComm):
 *   CS 2800 challenges query | 2801 start | 2802 stop | 2803 completions query
 *      2810 trials query | 2811 activate | 2812 deactivate | 2813 save
 *      2814 delete | 2815 rate
 *   SS 2800 challenges list | 2801 challenge result | 2803 completions
 *      2810 trials list | 2811 trial result
 */
#ifndef MOD_LOOM_CHALLENGES_H
#define MOD_LOOM_CHALLENGES_H

void AddSC_loom_challenges();

#endif // MOD_LOOM_CHALLENGES_H
