-- CoffingQuest_Advancement_Grid :: Pool.lua  (Stage 1)
-- Minimal frame/texture pool lifted from skillTree.lua's nodePool/linkPool pattern.
--
-- The skill tree's pools are FILE-LOCAL upvalues keyed by ARRAY INDEX (1..N), not
-- by id, and release just hides the surplus tail (no frame destruction). That is
-- what makes re-skinning cheap when the data set changes. We export a tiny
-- factory (CQAdvPool.New) so each consumer (nodes, link textures) gets its own
-- index-keyed pool with the same acquire-or-create / hide-the-tail semantics.
--
-- 3.3.5 safe: plain tables-as-objects via assignment, no mixins/Enum/CreateLine.

CQAdvPool = CQAdvPool or {}

-- New(factory, reset) -> pool
--   factory(index, pool)  : called ONCE per index to build a new pooled object.
--                           Must return the object (a Frame, Texture, or table).
--   reset(obj)            : optional; called on each object hidden during release.
-- The pool stores live objects in pool.items[1..n] and never shrinks that array;
-- surplus objects are merely hidden, exactly like skillTree.lua:3152-3160.
function CQAdvPool.New(factory, reset)
    local pool = {
        items   = {},   -- [index] = object (persists across rebuilds)
        used    = 0,    -- how many were acquired since the last Reset()
        factory = factory,
        reset   = reset,
    }

    -- Acquire the next object for this rebuild pass. Creates lazily on first use
    -- of each index; thereafter returns the existing object (re-skin in place).
    function pool:Acquire()
        self.used = self.used + 1
        local i = self.used
        local obj = self.items[i]
        if not obj then
            obj = self.factory(i, self)
            self.items[i] = obj
        end
        return obj, i
    end

    -- Begin a fresh rebuild pass: just resets the high-water mark. Call Release()
    -- AFTER acquiring everything this pass needs to hide the unused tail.
    function pool:Reset()
        self.used = 0
    end

    -- Hide every object beyond the high-water mark of the current pass. Mirrors
    -- the skill tree's "hide the tail" release — no destruction, so the next pass
    -- can reuse them. Safe to call when used == 0 (hides the whole pool).
    function pool:Release()
        for i = self.used + 1, #self.items do
            local obj = self.items[i]
            if obj then
                if self.reset then self.reset(obj) end
                if obj.Hide then obj:Hide() end
            end
        end
    end

    -- Convenience: hide ALL objects (e.g. when the owning frame hides).
    function pool:HideAll()
        for i = 1, #self.items do
            local obj = self.items[i]
            if obj then
                if self.reset then self.reset(obj) end
                if obj.Hide then obj:Hide() end
            end
        end
        self.used = 0
    end

    return pool
end
