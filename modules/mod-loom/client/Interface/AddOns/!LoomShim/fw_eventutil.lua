--[[ !LoomShim/fw_eventutil.lua  (SLICE 2 — framework)

     Event-dispatch helpers the Ascension AppearanceUI templates wire up.

       * OnEventToMethod(self, event, ...) — the generic <OnEvent function="OnEventToMethod"/>
         handler. Dispatches an event to a same-named method on the frame, i.e.
         frame:APPLY_PENDING_APPEARANCE_RESULT(...). Ported verbatim from
         Ascension SharedXML\SharedConstants.lua.

       * HookEvent(frame, event, callback) / frame:HookEvent(...) — registers the
         event (so the frame's OnEvent fires) and stores a per-event callback list.
         Ascension's real HookEvent lives on the EventRegistry/Frame meta; the
         AppearanceUI only needs the "register + remember a handler" behaviour, so
         we provide a small, load-safe stand-in. Also installed as a Frame method
         so `frame:HookEvent(...)` works.

     Pure Lua 5.1, load-safe at file scope. Loads after the fw_* core.
]]

-- OnEventToMethod: event -> self[event](self, ...)   (faithful port)
if type(OnEventToMethod) ~= "function" then
    function OnEventToMethod(self, event, ...)
        if self[event] then
            self[event](self, ...)
        end
    end
end

-- A standalone HookEvent(frame, event, callback): ensure the frame listens for
-- the event, remember the callback, and make sure an OnEvent dispatcher exists
-- that fans the event out to (a) the same-named method and (b) hooked callbacks.
local function ensureDispatcher(frame)
    if frame.__loomHookEventInstalled then return end
    frame.__loomHookEventInstalled = true
    frame.__loomHookedEvents = frame.__loomHookedEvents or {}

    -- Compose with any existing OnEvent without clobbering it.
    local existing = frame.GetScript and frame:GetScript("OnEvent")
    local function dispatch(self, event, ...)
        if existing then existing(self, event, ...) end
        -- same-named method (mirrors OnEventToMethod)
        if self[event] then
            self[event](self, ...)
        end
        local list = self.__loomHookedEvents and self.__loomHookedEvents[event]
        if list then
            for i = 1, #list do
                list[i](self, ...)
            end
        end
    end
    if frame.SetScript then
        frame:SetScript("OnEvent", dispatch)
    end
end

if type(HookEvent) ~= "function" then
    function HookEvent(frame, event, callback)
        if not frame or not event then return end
        ensureDispatcher(frame)
        if frame.RegisterEvent then
            -- pcall: some pseudo-events are not real CombatLog events on 3.3.5
            pcall(frame.RegisterEvent, frame, event)
        end
        if callback then
            frame.__loomHookedEvents[event] = frame.__loomHookedEvents[event] or {}
            table.insert(frame.__loomHookedEvents[event], callback)
        end
        return frame
    end
end

-- Frame method form: frame:HookEvent(event, callback)
do
    local probe = CreateFrame("Frame")
    local meta = getmetatable(probe)
    local Frame = meta and meta.__index
    if type(Frame) == "table" and not Frame.HookEvent then
        function Frame.HookEvent(self, event, callback)
            return HookEvent(self, event, callback)
        end
    end
end
