-- CoffingQuest — mod-evoker
-- spell_script_names bindings: attach each scripted Evoker spell ID to its C++
-- SpellScript / AuraScript class.  REQUIRED — without these rows the module's
-- scripts never run.
--
-- Run against `acore_world`.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
(
    -- core form + abilities + payloads
    205001, 205002, 205003, 205005, 205006, 205007, 205009, 205070, 205073,
    -- Draconic Aptitude (T1, 5)
    205100, 205101, 205102, 205103, 205104,
    -- Obsidian Scales (T1, 3)
    205110, 205111, 205112,
    -- Scintillation / Pyre gate (T2, 1)
    205120,
    -- Searing Focus (T2, 3)
    205130, 205131, 205132,
    -- Tempered Scales (T2, 5)
    205140, 205141, 205142, 205143, 205144,
    -- Living Flame (T3, 3)
    205160, 205161, 205162,
    -- Azure Strike gate (T4, 1)
    205170,
    -- Mending Flames (T4, 2)
    205180, 205181,
    -- Quickening (T4, 5)
    205190, 205191, 205192, 205193, 205194,
    -- Wing Buffet gate (T5, 1)
    205200,
    -- Eternal Magic (T5, 5)
    205210, 205211, 205212, 205213, 205214,
    -- Permeating Chill (T5, 2)
    205220, 205221,
    -- Renewing Scales (T6, 3)
    205230, 205231, 205232,
    -- Draconic Mastery (T6, 3)
    205240, 205241, 205242,
    -- Hover (T6, 2)
    205250, 205251,
    -- Tail Swipe gate (T7, 1)
    205260,
    -- Deep Breath gate (T7, 1)
    205270
);

INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
-- ===== Core form / abilities / payloads =====
(205001, 'spell_ev_form'),
(205002, 'spell_ev_pyre'),
(205003, 'spell_ev_essence'),
(205005, 'spell_ev_wing_buffet'),
(205006, 'spell_ev_azure_strike'),
(205007, 'spell_ev_tail_swipe'),
(205009, 'spell_ev_deep_breath'),
(205070, 'spell_ev_pyre_impact'),
(205073, 'spell_ev_deep_breath_tick'),

-- ===== Tier 1 — Draconic Aptitude (marker passive, 5 ranks) =====
(205100, 'spell_ev_draconic_aptitude'),
(205101, 'spell_ev_draconic_aptitude'),
(205102, 'spell_ev_draconic_aptitude'),
(205103, 'spell_ev_draconic_aptitude'),
(205104, 'spell_ev_draconic_aptitude'),

-- ===== Tier 1 — Obsidian Scales (absorb proc, 3 ranks) =====
(205110, 'spell_ev_obsidian_scales'),
(205111, 'spell_ev_obsidian_scales'),
(205112, 'spell_ev_obsidian_scales'),

-- ===== Tier 2 — Scintillation (Pyre learn gate, 1 rank) =====
(205120, 'spell_ev_scintillation'),

-- ===== Tier 2 — Searing Focus (marker passive, 3 ranks) =====
(205130, 'spell_ev_searing_focus'),
(205131, 'spell_ev_searing_focus'),
(205132, 'spell_ev_searing_focus'),

-- ===== Tier 2 — Tempered Scales (marker passive, 5 ranks) =====
(205140, 'spell_ev_tempered_scales'),
(205141, 'spell_ev_tempered_scales'),
(205142, 'spell_ev_tempered_scales'),
(205143, 'spell_ev_tempered_scales'),
(205144, 'spell_ev_tempered_scales'),

-- ===== Tier 3 — Living Flame (Fire DoT on crit, 3 ranks) =====
(205160, 'spell_ev_living_flame'),
(205161, 'spell_ev_living_flame'),
(205162, 'spell_ev_living_flame'),

-- ===== Tier 4 — Azure Strike (learn gate, 1 rank) =====
(205170, 'spell_ev_azure_learn'),

-- ===== Tier 4 — Mending Flames (heal-on-Fire proc, 2 ranks) =====
(205180, 'spell_ev_mending_flames'),
(205181, 'spell_ev_mending_flames'),

-- ===== Tier 4 — Quickening (marker passive, 5 ranks) =====
(205190, 'spell_ev_quickening'),
(205191, 'spell_ev_quickening'),
(205192, 'spell_ev_quickening'),
(205193, 'spell_ev_quickening'),
(205194, 'spell_ev_quickening'),

-- ===== Tier 5 — Wing Buffet (learn gate, 1 rank) =====
(205200, 'spell_ev_wing_buffet_learn'),

-- ===== Tier 5 — Eternal Magic (marker passive, 5 ranks) =====
(205210, 'spell_ev_eternal_magic'),
(205211, 'spell_ev_eternal_magic'),
(205212, 'spell_ev_eternal_magic'),
(205213, 'spell_ev_eternal_magic'),
(205214, 'spell_ev_eternal_magic'),

-- ===== Tier 5 — Permeating Chill (slow-on-Fire proc, 2 ranks) =====
(205220, 'spell_ev_permeating_chill'),
(205221, 'spell_ev_permeating_chill'),

-- ===== Tier 6 — Renewing Scales (marker; HoT from core, 3 ranks) =====
(205230, 'spell_ev_renewing_scales'),
(205231, 'spell_ev_renewing_scales'),
(205232, 'spell_ev_renewing_scales'),

-- ===== Tier 6 — Draconic Mastery (CAPSTONE MASTERY marker, 3 ranks) =====
(205240, 'spell_ev_draconic_mastery'),
(205241, 'spell_ev_draconic_mastery'),
(205242, 'spell_ev_draconic_mastery'),

-- ===== Tier 6 — Hover (cast-while-moving proc, 2 ranks) =====
(205250, 'spell_ev_hover'),
(205251, 'spell_ev_hover'),

-- ===== Tier 7 — Tail Swipe (learn gate, 1 rank) =====
(205260, 'spell_ev_tail_swipe_learn'),

-- ===== Tier 7 — Deep Breath (capstone learn gate, 1 rank) =====
(205270, 'spell_ev_deep_breath_learn');
