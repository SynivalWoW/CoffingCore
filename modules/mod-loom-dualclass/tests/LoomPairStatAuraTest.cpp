#include "PairStatMask.h"

#include "IntegrationTestFixture.h"
#include "SpellAuras.h"
#include "SpellInfoTestHelper.h"
#include "gtest/gtest.h"

namespace
{
class LoomPairStatAuraTest : public IntegrationTestFixture
{
protected:
    // 129247..129277 spell_dbc Attributes: ability, not passive.
    static constexpr std::uint32_t PairAuraSpellDbcAttributes = 327696;

    static std::unique_ptr<SpellInfo> CreatePairAura(std::uint32_t spellId)
    {
        return SpellInfoBuilder()
            .WithId(spellId)
            .WithAttributes(PairAuraSpellDbcAttributes)
            .WithEffect(0, SPELL_EFFECT_APPLY_AURA, SPELL_AURA_MOD_TOTAL_STAT_PERCENTAGE)
            .WithEffectBasePoints(0, 4)
            .WithEffectMiscValue(0, 1)
            .BuildUnique();
    }
};
}

TEST_F(LoomPairStatAuraTest, PairStatAuraSaveRefusalStopsAtTheReservedBlock)
{
    TestPlayer* player = CreateTestPlayer();

    for (std::uint32_t spellId = LoomPairStat::FirstSpell; spellId <= LoomPairStat::LastSpell; ++spellId)
    {
        std::unique_ptr<SpellInfo> spell = CreatePairAura(spellId);
        Aura* aura = Aura::Create(spell.get(), 1, player, player, nullptr, nullptr, player->GetGUID());
        ASSERT_NE(aura, nullptr);
        EXPECT_FALSE(aura->CanBeSaved()) << "pair-stat aura " << spellId << " must not serialize";
        aura->Remove();
    }

    std::unique_ptr<SpellInfo> control = CreatePairAura(LoomPairStat::LastSpell + 1);
    Aura* aura = Aura::Create(control.get(), 1, player, player, nullptr, nullptr, player->GetGUID());
    ASSERT_NE(aura, nullptr);
    EXPECT_TRUE(aura->CanBeSaved());
    aura->Remove();
}
