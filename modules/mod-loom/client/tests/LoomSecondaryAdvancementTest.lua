-- Drive the real Hub, tab navigation, row click, and reply handlers using just
-- the frame operations the client provides. No test-only production hooks.
local frames, handlers, sent = {}, {}, {}
local methods = {}
local function noop() end
for _, m in ipairs({"SetPoint","SetSize","SetWidth","SetHeight","SetAllPoints","SetTexture","SetVertexColor",
    "SetTextColor","SetHighlightTexture","SetBackdrop","SetBackdropColor","SetBackdropBorderColor","SetScale",
    "SetFrameStrata","EnableMouse","SetMovable","SetClampedToScreen","RegisterForDrag","RegisterEvent",
    "SetJustifyH","SetNormalTexture","SetWordWrap"}) do methods[m] = noop end
function CreateFrame(_, name, parent)
    local f = setmetatable({scripts={}, shown=true, enabled=true, parent=parent}, {__index=methods})
    frames[#frames+1] = f
    return f
end
function methods:CreateTexture() return CreateFrame("Texture", nil, self) end
methods.CreateFontString = methods.CreateTexture
function methods:SetText(t) self.text = t end
function methods:SetScript(k,f) self.scripts[k] = f end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function methods:SetEnabled(on) self.enabled = on end
function methods:Disable() self.enabled = false end
function methods:Enable() self.enabled = true end
function methods:GetWidth() return 1920 end
function methods:GetHeight() return 1080 end
local function visible(text)
    for _, f in ipairs(frames) do
        if f:IsVisible() and (f.text == text or (f.label and f.label.text == text)) then return f end
    end
end
local function click(text)
    local b = assert(visible(text), "missing control: " .. text)
    assert(b.enabled and b.scripts.OnClick, "control disabled: " .. text)
    b.scripts.OnClick(b)
end
local function last(op)
    for i=#sent,1,-1 do if sent[i][1]==op then return sent[i][2] end end
end
local function calls(op)
    local n=0; for _, pair in ipairs(sent) do if pair[1]==op then n=n+1 end end; return n
end
LoomBridge={capabilities={dual_class=true,secondary_catalog=true,secondary_talents=true},
    on=function(k,f) handlers[k]=f end, send=function(k,s) sent[#sent+1]={k,s}; return true end}
LoomPerks={CreatePanel=noop}
UIParent=CreateFrame("Frame"); SlashCmdList={}; UISpecialFrames={}
GameTooltip={HookScript=noop, IsShown=function() return false end}
UnitLevel=function() return 35 end
GetSpellInfo=function(id) return ({[100]="Iron Guard", [101]="Frozen Needle"})[id] end
StaticPopupDialogs={}; StaticPopup_Show=function(k) StaticPopupDialogs[k].OnAccept() end
function methods:HookScript() end
function methods:SetFont() end
function methods:GetFont() return "Fonts\\FRIZQT__.TTF", 12, "" end
function methods:GetStringWidth() return 100 end
function methods:SetAlpha() end
function methods:SetShadowOffset() end
function methods:SetShadowColor() end
dofile("modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomBoardWire.lua")
dofile("modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomHub.lua")
SlashCmdList.LOOMHUB()
assert(not visible("Secondary Advancement"))
handlers[2963]("1\t11\t10\t23\n1\tWarrior\n2\tPaladin\n10\tHero\n11\tDruid")
click("Secondary Advancement")
local function nonce()
    return assert(last(2974):match("^23\t10\t1\t1\t0\t(%d+)\t0$"), "catalog request has no correlation token")
end
local old = nonce()
click("Refresh")
local live = nonce(); assert(old ~= live)
local function page(n, rev, status)
    handlers[2974]("1\t23\t10\t1\t1\t0\t2\t"..rev.."\t0\t12\t4\t"..n.."\t400\n0\t215\t100\t10\t0\t1\t1\t3\t"..status
        .."\t100\n65\t220\t101\t15\t1\t0\t0\t1\tprerequisite\t100")
end
page(old,0,"ready"); assert(not visible("Learn"))
page(live,0,"ready")
assert(visible("Frozen Needle  |  Fury  |  Lv 15  |  0/1  |  100 Loom Threads  |  Prerequisite not met"), "Hero must show the source specialization name")
click("Learn")
local purchase = last(2975)
assert(purchase and purchase:match("^23\t0\t10\t1\t215\t2\t%x+$"), "wrong class, revision or desired rank")
local request = purchase
assert(not visible("Learn") or not visible("Learn").enabled)
handlers[2975]("22\t0\t10\t1\t215\t2\tok")
assert(last(2974):match("\t" .. live .. "\t0$"), "stale receipt refreshed current purchase")
handlers[2975](request .. "\tok")
assert(nonce() ~= live)
page(nonce(),0,"owned"); assert(not visible("Learn") or not visible("Learn").enabled)
click("Learnable Spells")
click("Warrior"); assert(last(2974):match("^23\t10\t2\t0\t0\t%d+\t0$"))
handlers[2963]("1\t11\t0\t24\n1\tWarrior\n11\tDruid")
assert(not visible("Secondary Advancement"))
page(live,0,"ready"); handlers[2975](request .. "\tok")
assert(calls(2975)==1 and not visible("Learn"))
print("Secondary Advancement navigation, stale reply, mixed-source, and purchase fixtures passed")
