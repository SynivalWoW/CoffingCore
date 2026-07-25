local addon, ns = ...

-- Safe item query.
--
-- The original implementation used GetItemInfo + a hidden-tooltip SetHyperlink("item:...")
-- to FORCE a server item fetch, then polled GetItemInfo every frame until it resolved. Both
-- GetItemInfo and SetHyperlink load the FULL item record and dereference its name/description
-- string fields, which HARD-CRASHES the 3.3.5 client on a custom appearance item whose record
-- the client item DB lacks (no Lua error — the client just closes). That is the Wardrobe /
-- model-preview crash.
--
-- GetItemIcon is icon-only (no string-field deref) and is safe on any id: it returns the icon
-- path for a known item or nil otherwise. We use it as the "is this item known?" probe and
-- report success/failure synchronously. Unknown (uncached/custom) items report failure instead
-- of being crash-fetched — the preview shows its "query failed" placeholder rather than dying.
function ns.QueryItem(itemId, handler)
    if type(itemId) ~= "number" then return end
    local known = (GetItemIcon and GetItemIcon(itemId)) ~= nil
    if handler ~= nil then
        -- handler may be a plain function OR a callable functable (metatable __call);
        -- calling it directly works for both.
        handler(itemId, known)
    end
end
