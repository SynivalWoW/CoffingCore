--[[ !LoomShim/atlas.lua

     Modern atlas API for the bundled Ascension UIs. Ascension's client exposes
     Texture:SetAtlas("name"), GetAtlasInfo(name) and C_Texture.GetAtlasInfo
     backed by the global AtlasInfo table (its SharedXML\AtlasInfo.lua, which we
     ship verbatim as AtlasInfo.lua — loaded just before this file). The bundled
     Ascension UIs (CharacterAdvancement, AppearanceUI, ...) call Texture:SetAtlas
     ~150+ times; without it every border/state/selection visual is missing.

     Stock 3.3.5 has NO atlas system, so we implement it here against Ascension's
     own coordinate data. Two deviations from Ascension's TypeExtensions\Texture.lua
     (which we deliberately do NOT copy): it assumes GetTextureMetatable() and the
     modern SetHorizTile/SetVertTile + math.RemapToRange helpers. We shim
     GetTextureMetatable() and use plain SetTexture + SetTexCoord (3.3.5-correct).

     AtlasInfo entry shape (classic pre-DB2 array form):
       ["name"] = { file, width, height, left, right, top, bottom, tileH, tileV }

     NOTE: the atlas BLP sheets themselves (Interface\CharacterAdvancement\...,
     Interface\Transmogrify\..., etc.) must be present in the client patch MPQ for
     the art to render; SetAtlas only points the texture at the sheet + sub-rect.
]]

-- 1) GetTextureMetatable() — Ascension framework + our SetAtlas expect it. Stock
--    3.3.5 lacks it, but every Texture shares one metatable we can fetch directly.
if type(GetTextureMetatable) ~= "function" then
    local probe = UIParent:CreateTexture()
    local mt = getmetatable(probe)
    function GetTextureMetatable() return mt end
end

local AtlasInfo = rawget(_G, "AtlasInfo")
if type(AtlasInfo) ~= "table" then
    -- AtlasInfo.lua failed to load; keep the rest of the shim alive with an empty DB.
    AtlasInfo = {}
    _G.AtlasInfo = AtlasInfo
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff5555[LoomShim]|r AtlasInfo missing — atlas art disabled.")
    end
end

local strlower = string.lower
local function lookup(atlas)
    if not atlas then return nil end
    return AtlasInfo[atlas] or AtlasInfo[strlower(atlas)]
end

-- 2) Texture:SetAtlas / GetAtlas / SetColorTexture
do
    local TexMeta = GetTextureMetatable()
    local Texture = TexMeta and TexMeta.__index
    if type(Texture) == "table" then
        if not Texture.SetAtlas then
            function Texture.SetAtlas(self, atlas, useAtlasSize)
                if not atlas then self:SetTexture(nil); return end
                self.atlas = atlas
                local info = lookup(atlas)
                if not info then
                    -- unknown atlas: clear so we don't show a stale texture
                    self:SetTexture(nil)
                    return
                end
                local tex, w, h, l, r, t, b = info[1], info[2], info[3], info[4], info[5], info[6], info[7]
                self:SetTexture(tex)
                if l and r and t and b then self:SetTexCoord(l, r, t, b) end
                if useAtlasSize and w and h then
                    self:SetWidth(w)
                    self:SetHeight(h)
                end
            end
        end
        if not Texture.GetAtlas then
            function Texture.GetAtlas(self) return self.atlas end
        end
        -- Modern alias: SetColorTexture(r,g,b,a) == 3.3.5 SetTexture(r,g,b,a) (solid fill).
        if not Texture.SetColorTexture then
            Texture.SetColorTexture = Texture.SetTexture
        end
    end
end

-- 3) GetAtlasInfo (global) + C_Texture.GetAtlasInfo — modern keyed-table form.
local function atlasInfoTable(atlas)
    local info = lookup(atlas)
    if not info then return nil end
    return {
        filename = info[1], file = info[1],
        width = info[2], height = info[3],
        leftTexCoord = info[4], rightTexCoord = info[5],
        topTexCoord = info[6], bottomTexCoord = info[7],
        tilesHorizontally = info[8], tilesVertically = info[9],
    }
end
if type(GetAtlasInfo) ~= "function" then
    function GetAtlasInfo(atlas) return atlasInfoTable(atlas) end
end
C_Texture = rawget(_G, "C_Texture") or {}
_G.C_Texture = C_Texture
-- shim.lua pre-vivified C_Texture as a stub namespace; attach the real impl over it.
C_Texture.GetAtlasInfo = function(atlas) return atlasInfoTable(atlas) end

-- 4) Button atlas helpers (SetNormalAtlas / SetPushedAtlas / SetHighlightAtlas /
--    SetDisabledAtlas / SetCheckedAtlas) used by Ascension widgets. Each maps to
--    the button's region texture + that region's SetAtlas tex-coord.
do
    local probe = CreateFrame("Button")
    local meta = getmetatable(probe)
    local Button = meta and meta.__index
    local function regionAtlas(tex, atlas, useAtlasSize)
        if tex and tex.SetAtlas then tex:SetAtlas(atlas, useAtlasSize) end
    end
    if type(Button) == "table" then
        if Button.SetNormalTexture and not Button.SetNormalAtlas then
            function Button.SetNormalAtlas(self, atlas, useAtlasSize)
                local info = lookup(atlas); if not info then return end
                self:SetNormalTexture(info[1])
                regionAtlas(self:GetNormalTexture(), atlas, useAtlasSize)
            end
        end
        if Button.SetPushedTexture and not Button.SetPushedAtlas then
            function Button.SetPushedAtlas(self, atlas, useAtlasSize)
                local info = lookup(atlas); if not info then return end
                self:SetPushedTexture(info[1])
                regionAtlas(self:GetPushedTexture(), atlas, useAtlasSize)
            end
        end
        if Button.SetHighlightTexture and not Button.SetHighlightAtlas then
            function Button.SetHighlightAtlas(self, atlas, useAtlasSize)
                local info = lookup(atlas); if not info then return end
                self:SetHighlightTexture(info[1])
                regionAtlas(self:GetHighlightTexture(), atlas, useAtlasSize)
            end
        end
        if Button.SetDisabledTexture and not Button.SetDisabledAtlas then
            function Button.SetDisabledAtlas(self, atlas, useAtlasSize)
                local info = lookup(atlas); if not info then return end
                self:SetDisabledTexture(info[1])
                regionAtlas(self:GetDisabledTexture(), atlas, useAtlasSize)
            end
        end
        if not Button.SetCheckedAtlas then
            function Button.SetCheckedAtlas(self, atlas, useAtlasSize)
                if not self.SetCheckedTexture then return end
                local info = lookup(atlas); if not info then return end
                self:SetCheckedTexture(info[1])
                if self.GetCheckedTexture then regionAtlas(self:GetCheckedTexture(), atlas, useAtlasSize) end
            end
        end
    end
end

-- 5) Const.TextureKit — Ascension mixins pass these as the useAtlasSize arg to
--    SetAtlas. Map to booleans so SetAtlas(name, Const.TextureKit.UseAtlasSize)
--    sizes and SetAtlas(name, Const.TextureKit.IgnoreAtlasSize) does not.
Const = rawget(_G, "Const") or {}
_G.Const = Const
if not Const.TextureKit then
    Const.TextureKit = { UseAtlasSize = true, IgnoreAtlasSize = false }
end

-- ── /loomatlas <name> — visual atlas probe (calibration/diagnostic). Renders the RAW sheet + the
--    AtlasInfo sub-rect side-by-side over a MAGENTA backing: if a panel stays magenta the BLP did
--    NOT load (packing/format problem); if the raw sheet shows but the sub-rect is wrong, the coords
--    are off. Also prints sheet + coords. Decisive test for "art packed + coords right offline, but
--    nothing renders in-game". ──
do
    local function ensure()
        local f = _G.LoomAtlasProbe
        if f then return f end
        f = CreateFrame("Frame", "LoomAtlasProbe", UIParent)
        f:SetSize(560, 340); f:SetPoint("CENTER"); f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMoving)
        local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetTexture(0, 0, 0, 0.9)
        f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.title:SetPoint("TOPLEFT", 10, -8)
        f.info  = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        f.info:SetPoint("TOPLEFT", 10, -26); f.info:SetJustifyH("LEFT"); f.info:SetWidth(540)
        f.rawM = f:CreateTexture(nil, "ARTWORK"); f.rawM:SetSize(230, 230); f.rawM:SetPoint("TOPLEFT", 14, -64); f.rawM:SetTexture(1, 0, 1, 1)
        f.raw  = f:CreateTexture(nil, "OVERLAY"); f.raw:SetAllPoints(f.rawM)
        local rl = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); rl:SetPoint("TOP", f.rawM, "BOTTOM", 0, -2); rl:SetText("RAW SHEET  (magenta = NOT loaded)")
        f.atM = f:CreateTexture(nil, "ARTWORK"); f.atM:SetSize(230, 230); f.atM:SetPoint("TOPRIGHT", -14, -64); f.atM:SetTexture(1, 0, 1, 1)
        f.at  = f:CreateTexture(nil, "OVERLAY"); f.at:SetAllPoints(f.atM)
        local al = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); al:SetPoint("TOP", f.atM, "BOTTOM", 0, -2); al:SetText("ATLAS sub-rect")
        _G.LoomAtlasProbe = f
        return f
    end
    SLASH_LOOMATLAS1 = "/loomatlas"
    SlashCmdList["LOOMATLAS"] = function(arg)
        arg = (arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if arg == "" then print("|cff88ccff[LoomAtlas]|r usage: /loomatlas <atlasName>  (e.g. pta-icon-border)"); return end
        local info = AtlasInfo[arg] or AtlasInfo[strlower(arg)]
        local f = ensure()
        f.title:SetText("|cff88ccff/loomatlas|r  " .. arg)
        if not info then
            f.info:SetText("|cffff5555not in AtlasInfo|r"); f.raw:SetTexture(nil); f.at:SetTexture(nil); f:Show()
            print("|cff88ccff[LoomAtlas]|r " .. arg .. ": NOT in AtlasInfo"); return
        end
        local sheet, w, h, l, r, t, b = info[1], info[2], info[3], info[4], info[5], info[6], info[7]
        f.info:SetText(sheet .. "\n" .. string.format("atlas %sx%s   texcoord L=%.4f R=%.4f T=%.4f B=%.4f",
            tostring(w), tostring(h), l or 0, r or 1, t or 0, b or 1))
        f.raw:SetTexture(sheet); f.raw:SetTexCoord(0, 1, 0, 1)
        f.at:SetTexture(sheet); if l then f.at:SetTexCoord(l, r, t, b) end
        f:Show()
        print("|cff88ccff[LoomAtlas]|r " .. arg .. " -> " .. sheet .. "  " ..
              string.format("L=%.4f R=%.4f T=%.4f B=%.4f", l or 0, r or 1, t or 0, b or 1))
    end
end
