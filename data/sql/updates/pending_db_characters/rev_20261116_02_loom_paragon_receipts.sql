-- A tree purchase uses the same transaction as its Loom XP debit. This
-- generated key prevents two operations from claiming the same rank slot.
-- The three wing roots for a class also share one exclusive receipt slot.
-- Other Loom wallet features retain their existing receipt semantics.
ALTER TABLE `loom_progress_debit`
  ADD COLUMN `loom_tree_slot` VARBINARY(64)
    GENERATED ALWAYS AS (
      CASE
        WHEN `purpose` LIKE 'loomtree.%.root.%' THEN SUBSTRING_INDEX(`purpose`, '.', 3)
        WHEN `purpose` LIKE 'loomtree.%' THEN `purpose`
        ELSE NULL
      END
    ) STORED,
  ADD UNIQUE KEY `uq_loom_tree_rank_slot` (`actor_guid`, `loom_tree_slot`);
