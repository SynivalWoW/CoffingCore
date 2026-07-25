--[[ !LoomShim/fw_shims.lua

     Globals that Ascension's ported SharedXML framework files (fw_*.lua, copied
     verbatim from the Ascension client's Interface\SharedXML) reference but a
     stock 3.3.5 client lacks. Loaded immediately before the fw_* files. Each is
     guarded so a real client global (if one exists) wins.
]]

if type(nop) ~= "function" then function nop() end end

-- tinvert(t) -> value->key. A client-baked global on Ascension.exe that stock 3.3.5
-- (CoffingQuest.exe) lacks (it only has capital-I tInvert). The real SharedXML\Enum.lua
-- calls tinvert() at file scope (line 4 EnumUtil.MakeEnum + line 83 Enum.ClassFile) and
-- ScrollList.lua calls EnumUtil.MakeEnum at load — so tinvert MUST exist before Enum.lua
-- and the Scroll framework load, or Enum builds half-way (Enum.CALearnResult nil) and
-- ScrollListMixin never forms, cascading into ~10 errors. Define it first.
if type(tinvert) ~= "function" then
    function tinvert(t)
        local inverted = {}
        for k, v in pairs(t) do inverted[v] = k end
        return inverted
    end
end

-- Modern util: returns an incrementing counter closure. CallbackRegistryMixin
-- calls CreateCounter() at file scope, so it MUST exist before that file loads.
if type(CreateCounter) ~= "function" then
    function CreateCounter(startValue)
        local c = startValue or 0
        return function() c = c + 1; return c end
    end
end

-- Ascension's CallbackRegistry iterates callback tables via secureexecuterange.
-- Plain pairs iteration is the functional equivalent here.
--
-- CRITICAL: in real WoW secureexecuterange is fault-isolated — each call is
-- effectively protected, so one erroring callback never aborts the rest of the
-- range. The original shim used a BARE loop, so a single registrant that errored
-- (e.g. the player-model handler hitting a nil global) killed the dispatch and
-- starved every later registrant on the same event — which is exactly how the
-- wardrobe grid handler was being skipped (grid never filled, "Page %s / %s"
-- stayed unrendered). pcall each call so a sibling fault can never again
-- cascade across co-registrants on a shared CallbackRegistry event.
if type(secureexecuterange) ~= "function" then
    function secureexecuterange(tbl, func, ...)
        local args = { ... }
        local n = select("#", ...)
        for k, v in pairs(tbl) do
            local ok, err = pcall(func, k, v, unpack(args, 1, n))
            if not ok then
                local h = geterrorhandler and geterrorhandler()
                if h then h(err) end
            end
        end
    end
end

-- SetModelApplyComponents(bool): on the Ascension client this toggles whether
-- SetUnit re-applies the unit's geoset components (so the wardrobe can SetUnit
-- without the player's real gear bleeding onto the preview before TryOn). Stock
-- WotLK 3.3.5 has NO such global, and the DressUpModel API it sits on already
-- clears geosets on SetUnit/Undress here — so a no-op is functionally correct.
-- It MUST exist though: it is called in the player-model + per-cell model paths
-- that co-register on AppearanceUI events, and a nil call there aborts the whole
-- shared dispatch (see secureexecuterange note above) and blanks the grid.
if type(SetModelApplyComponents) ~= "function" then
    function SetModelApplyComponents() end
end

if type(securecall) ~= "function" then
    function securecall(func, ...)
        if type(func) == "string" then func = _G[func] end
        return func(...)
    end
end

-- Remove all occurrences of `item` from array `tbl` (Timer combat-waiter cancel).
if type(tremoveItem) ~= "function" then
    function tremoveItem(tbl, item)
        for i = #tbl, 1, -1 do
            if tbl[i] == item then table.remove(tbl, i) end
        end
    end
end

if type(CallErrorHandler) ~= "function" then
    function CallErrorHandler(...)
        return geterrorhandler()(...)
    end
end

if type(wipe) ~= "function" then
    function wipe(t) for k in pairs(t) do t[k] = nil end return t end
end

-- EnumUtil (Ascension SharedXML/Enum.lua): MakeEnum(...) -> value->1-based-index
-- via stock tinvert. ScrollListMixin.UpdateType is built with this at file scope,
-- so it MUST exist before Scroll\ScrollList.lua loads.
if type(EnumUtil) ~= "table" then EnumUtil = {} end
if type(EnumUtil.MakeEnum) ~= "function" then
    function EnumUtil.MakeEnum(...) return tinvert({ ... }) end
end

-- math.NearlyEquals (Ascension SharedXML/TypeExtensions/math.lua): ScrollListMixin
-- uses it for scroll-position comparisons. Copied verbatim.
if type(math.NearlyEquals) ~= "function" then
    function math.NearlyEquals(value, target, tolerance)
        if value == target then return true end
        if not tolerance then tolerance = 0.0000001 end
        if type(value) ~= "number" then return false end
        if type(target) ~= "number" then return false end
        return abs(target - value) < tolerance
    end
end

-- C_Player:InCombat() — Ascension's Timer reads it; shim.lua's C_Player lacks it.
-- (shim.lua loads first and creates C_Player with IsDead/GetLevel/etc.)
if C_Player and not C_Player.InCombat then
    C_Player.InCombat = function()
        return (UnitAffectingCombat and UnitAffectingCombat("player")) and true or false
    end
end
