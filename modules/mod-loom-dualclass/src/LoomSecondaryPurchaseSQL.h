#pragma once
#include <string_view>
namespace Loom::SecondaryPurchases
{
inline constexpr std::string_view HeroPurchasePurpose = "hero.purchase";
// Runs inside the Hero debit transaction. The matching debit receipt must
// exist with the same actor, character scope 0 and purpose. A duplicate key
// or failed insert aborts the transaction and rolls the debit back.
inline constexpr std::string_view AppendHeroRank = R"SQL(
INSERT INTO loom_secondary_purchase
 (guid,secondary_class,sequence_id,build_id,source_class,entry_id,rank_no,spell_id,
  tab_id,choice_group,tp_cost,ae_cost,te_cost,operation_id)
 SELECT d.guid,d.secondary_class,{},{},{},{},{},{},{},{},{},{},{},{}
 FROM loom_dual_class d
 WHERE d.guid={} AND d.primary_class={} AND d.secondary_class={} AND d.revision={}
 AND EXISTS (SELECT 1 FROM loom_progress_debit
   WHERE operation_id='{}' AND actor_guid={} AND scope=0 AND purpose={})
)SQL";

inline constexpr std::string_view AppendRank = R"SQL(
INSERT INTO loom_secondary_purchase
 (guid,secondary_class,sequence_id,build_id,source_class,entry_id,rank_no,spell_id,
  tab_id,choice_group,tp_cost,ae_cost,te_cost,operation_id)
 SELECT d.guid,d.secondary_class,{},{},{},{},{},{},{},{},{},{},{},{}
 FROM loom_dual_class d LEFT JOIN loom_secondary_talent_spec s
 ON s.guid=d.guid AND s.secondary_class=d.secondary_class
 WHERE d.guid={} AND d.primary_class={} AND d.secondary_class={} AND d.revision={}
 AND COALESCE(s.spec_id,0)={} AND COALESCE(s.revision,0)={}
 ON DUPLICATE KEY UPDATE sequence_id=loom_secondary_purchase.sequence_id
)SQL";
}
