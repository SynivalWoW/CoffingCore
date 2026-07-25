--[[ CQAdmin — Splash.lua
     The 5s 3-logo crossfade splash (design doc §5). This is the Torment watermark
     crossfade block (CoffingQuest_Torment.lua lines 84-126) copied verbatim, with:
       - LOGOS paths swapped to the CQAdmin assets
       - BASE_A = 1.0  (a true full splash, not the 0.32 dimmed watermark)
     Order: logo2 -> logo -> logo3, looping (logo3 cross-fades back to logo2 via the
     (idx % #LOGOS) + 1 wrap). Mounted on a dedicated splash frame; CQAdmin:ShowSplash()
     is called once on the first GM open of the session (see CQAdmin.lua ShowMainWindow).
]]

CQAdmin = CQAdmin or {}
local CQAdmin = CQAdmin

-- dedicated splash frame (centered, above the main window briefly)
local f = CreateFrame("Frame", "CQAdminSplash", UIParent)
f:SetSize(360, 360)
f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
f:SetFrameStrata("FULLSCREEN_DIALOG")
f:EnableMouse(false)
f:Hide()

-- caption under the logo
local caption = f:CreateFontString(nil, "OVERLAY")
if CQAdmin.MORPHEUS then
    caption:SetFont(CQAdmin.MORPHEUS, 20, "OUTLINE")
end
caption:SetPoint("BOTTOM", f, "BOTTOM", 0, -6)
caption:SetText("CQAdmin")
do
    local r, g, b = 0.83, 0.69, 0.32
    if CQAdmin.Color then r, g, b = CQAdmin:Color("gold") end
    caption:SetTextColor(r, g, b)
end

-- ── Animated logo background (design doc §5; BASE_A = 1.0 full splash) ─────────
-- Uses the shared LoomCQ helper (in !LoomShim) which STRETCHES the art to fill
-- the splash frame instead of a fixed 330x330 square. BASE_A = 1.0 keeps this a
-- true full splash (not the dimmed Torment watermark). Falls back to a single
-- static logo if the shim isn't loaded.
if LoomCQ and LoomCQ.InstallLogoCrossfade then
    LoomCQ.InstallLogoCrossfade(f, {
        logos = {
            "Interface\\AddOns\\CQAdmin\\assets\\logo2",
            "Interface\\AddOns\\CQAdmin\\assets\\logo",
            "Interface\\AddOns\\CQAdmin\\assets\\logo3",
        },
        alpha = 1.0, hold = 5.0, fade = 1.0, layer = "BORDER", inset = 14,
    })
else
    local bg = f:CreateTexture(nil, "BORDER")
    bg:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -14)
    bg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 14)
    bg:SetTexture("Interface\\AddOns\\CQAdmin\\assets\\logo")
end

CQAdmin.SplashFrame = f

-- Show the splash, auto-fading out after one full cycle (~ a few seconds). It is
-- click-through and purely cosmetic. Called on the first GM open of the session.
function CQAdmin:ShowSplash()
    local sf = self.SplashFrame
    if not sf then return end
    sf:SetAlpha(1)
    sf:Show()

    -- fade the whole splash out after ~3.5s using a small timer frame
    local timer = sf._timer
    if not timer then
        timer = CreateFrame("Frame")
        sf._timer = timer
    end
    timer._acc = 0
    timer:SetScript("OnUpdate", function(self, elapsed)
        self._acc = self._acc + (elapsed or 0)
        if self._acc < 3.5 then return end
        local over = self._acc - 3.5
        local a = 1 - (over / 0.8)   -- 0.8s fade-out
        if a <= 0 then
            sf:Hide()
            sf:SetAlpha(1)
            self:SetScript("OnUpdate", nil)
        else
            sf:SetAlpha(a)
        end
    end)
end
