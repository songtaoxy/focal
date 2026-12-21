-- Hammerspoon lightweight hotkey bridge for Focal deep links.
-- Supported routes:
--   focal://capture
--   focal://view/today
--   focal://view/inbox_triage
--   focal://undo

local M = {}

M.bindings = {}

M.config = {
    capture = { mods = { "cmd", "shift" }, key = "space", useClipboardWhenEmpty = false },
    today = { mods = { "cmd", "ctrl", "alt" }, key = "t" },
    inboxTriage = { mods = { "cmd", "ctrl", "alt" }, key = "i" },
    undo = { mods = { "cmd", "ctrl", "alt" }, key = "z" },
}

local function urlEncode(value)
    if not value or value == "" then
        return ""
    end
    return tostring(value):gsub("([^%w%-_%.~])", function(ch)
        return string.format("%%%02X", string.byte(ch))
    end)
end

function M.openRoute(url)
    hs.urlevent.openURL(url)
end

function M.capture(text, source)
    local params = {}
    if text and text ~= "" then
        table.insert(params, "text=" .. urlEncode(text))
    end
    if source and source ~= "" then
        table.insert(params, "source=" .. urlEncode(source))
    end
    local query = #params > 0 and ("?" .. table.concat(params, "&")) or ""
    M.openRoute("focal://capture" .. query)
end

function M.openToday()
    M.openRoute("focal://view/today")
end

function M.openInboxTriage()
    M.openRoute("focal://view/inbox_triage")
end

function M.undo()
    M.openRoute("focal://undo")
end

function M.unbind()
    for _, hk in ipairs(M.bindings) do
        hk:delete()
    end
    M.bindings = {}
end

function M.bind(overrides)
    M.unbind()
    local cfg = overrides or M.config

    if cfg.capture then
        local hk = hs.hotkey.bind(cfg.capture.mods, cfg.capture.key, function()
            local text = nil
            if cfg.capture.useClipboardWhenEmpty then
                text = hs.pasteboard.getContents()
            end
            M.capture(text, "hammerspoon")
        end)
        table.insert(M.bindings, hk)
    end

    if cfg.today then
        table.insert(M.bindings, hs.hotkey.bind(cfg.today.mods, cfg.today.key, M.openToday))
    end

    if cfg.inboxTriage then
        table.insert(M.bindings, hs.hotkey.bind(cfg.inboxTriage.mods, cfg.inboxTriage.key, M.openInboxTriage))
    end

    if cfg.undo then
        table.insert(M.bindings, hs.hotkey.bind(cfg.undo.mods, cfg.undo.key, M.undo))
    end

    return M
end

return M
