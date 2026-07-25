--[[ !LoomAscensionShim/compat.lua

     Retail-style UI-framework helpers that stock 3.3.5 lacks but the Ascension
     mixin-based UIs rely on. They use the LUA helpers (CreateFromMixins / Mixin)
     rather than the XML `mixin=` attribute, so providing these functions is
     enough — no client FrameXML modification required. Loads first (in the "!"
     shim) so the bundled UIs see them at load time.
]]

if not Mixin then
    function Mixin(object, ...)
        for i = 1, select("#", ...) do
            local mixin = select(i, ...)
            if mixin then
                for k, v in pairs(mixin) do object[k] = v end
            end
        end
        return object
    end
end

if not CreateFromMixins then
    function CreateFromMixins(...)
        return Mixin({}, ...)
    end
end

if not CreateAndInitFromMixin then
    function CreateAndInitFromMixin(mixin, ...)
        local o = CreateFromMixins(mixin)
        if o.Init then o:Init(...) end
        return o
    end
end

-- Common Blizzard math globals (retail) used by the Ascension UIs.
if not Clamp then
    function Clamp(v, lo, hi)
        if v < lo then return lo elseif v > hi then return hi end
        return v
    end
end
if not math.clamp then math.clamp = Clamp end
if not Saturate then function Saturate(v) return Clamp(v, 0, 1) end end
if not Lerp then function Lerp(a, b, t) return a + (b - a) * t end end
if not math.round then function math.round(v) return math.floor(v + 0.5) end end

-- string helpers occasionally used
if not string.trim then
    function string.trim(s) return (s:gsub("^%s*(.-)%s*$", "%1")) end
end
