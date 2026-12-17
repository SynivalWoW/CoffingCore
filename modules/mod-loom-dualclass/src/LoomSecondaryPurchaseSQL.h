#pragma once
#include <string_view>
namespace Loom::SecondaryPurchases
{
// The buyer debits the wallet first, then appends this rank with the same
// operation id. Two snapshots of the same secondary always propose the same
// next sequence (unique across specs).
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
