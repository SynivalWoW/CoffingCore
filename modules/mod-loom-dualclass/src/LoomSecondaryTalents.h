#ifndef LOOM_SECONDARY_TALENTS_H
#define LOOM_SECONDARY_TALENTS_H
#include "Define.h"
class Player;
namespace Loom::DualClass
{
uint32 GetSecondaryTalentSpec(Player const* player);
void RefreshSecondaryTalentSpec(Player* player);
void SendSecondaryTalentSnapshot(Player* player);
using SecondaryTalentSpecChangedHandler = void (*)(Player*);
void SetSecondaryTalentSpecChangedHandler(SecondaryTalentSpecChangedHandler handler);
}
void AddSC_loom_secondary_talents();
#endif
