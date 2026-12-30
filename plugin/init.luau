local zeron = require("./zeron")("codebuddy-credits")
local Catalog = require("./catalog")
local Controller = require("./controller")
local Quota = require("./quota")
local Dropdown = require("@ds/dropdown")
local Button = require("@ds/button")
local Icon = require("@ds/icon")
local descending = zeron.store("descending", false)

-- A sibling of #chat-composer does not inherit the composer's session.
-- Bind to the window's route before entering either placement.
local route = zeron.live("route")

local function toolbar()
    local state = Controller(zeron, ui, route)
    local function active_limit()
        local info = state.limit:get()
        if not info then return nil end
        local now = os.time() * 1000
        local free_lim = Quota.is_limited(info, now)
        local paid_ex = Quota.is_paid_exhausted(info, now)
        if not free_lim and not paid_ex then return nil end
        return {
            free_limited = free_lim,
            reset_at = if free_lim then info.reset_at else nil,
            paid_exhausted = paid_ex,
            paid_until = if paid_ex then info.paid_until else nil,
        }
    end
    local function caption()
        if state.switching:get() then return zeron.s("switching") end
        if state.failed:get() then return zeron.s("failed") end
        local data = state.catalog:get()
        if not data then return zeron.s("loading") end
        local cur = state.current:get()
        local row = data.byId[cur]
        if state.new_chat:get() and not row then return zeron.s("chooseModel") end
        local name = if row then row.label else cur or "CodeBuddy"
        local rate = if row and row.badge then row.badge else zeron.s("unknown")
        local info = active_limit()
        if info and info.free_limited and Quota.is_free(cur) then
            local at = Quota.format_reset(info.reset_at, os.time() * 1000)
            local badge = if at then zeron.s("limitedChipAt", { time = at }) else zeron.s("limitedChip")
            return badge .. "  ·  " .. name
        end
        if info and info.paid_exhausted and Quota.is_paid(cur) then
            return zeron.s("exhaustedChip") .. "  ·  " .. name
        end
        return rate .. "  ·  " .. name
    end

    return ui.show(function() return state.visible:get() end, ui.row {
        items = "center", rounded = "$radius.full", bg = "$zeron.composer.solid",
        Dropdown {
            value = state.selected, say = caption, tone = "chip", width = 320,
            label = zeron.t("title"), search = zeron.t("search"),
            placement = { side = "top", align = "start", offset = 6 },
            trigger = function(menu)
                return Button {
                    label = zeron.t("title"), tone = "secondary", size = "sm", shape = "pill",
                    on_click = menu.toggle,
                    ui.text { "Credit", color = "$text.secondary", text_size = "$font.size.xs" },
                    ui.text { caption, literal = true, max_w = 180, truncate = true },
                    Icon { name = "alt-arrow-down", size = 12 },
                }
            end,
            items = function()
                local data = state.catalog:get()
                if not data then return {} end
                local info = active_limit()
                local status_by_id = nil
                if info then
                    status_by_id = {}
                    if info.free_limited then
                        local at = Quota.format_reset(info.reset_at, os.time() * 1000)
                        local text = if at then zeron.s("limitedAt", { time = at }) else zeron.s("limited")
                        for id in pairs(Quota.freeModels) do status_by_id[id] = text end
                    end
                    if info.paid_exhausted then
                        status_by_id[Quota.paidModel] = zeron.s("exhaustedItem")
                    end
                end
                return Catalog.items(data, descending:get(), zeron.s, status_by_id)
            end,
            on_open = state.refresh,
            on_choose = state.choose,
            empty = function()
                if state.failed:get() then return { title = zeron.s("failed"), hint = zeron.s("retry") } end
                return { title = zeron.s(if state.catalog:get() then "noResults" else "loading") }
            end,
            actions = {
                {
                    icon = "list",
                    label = function() return zeron.s(if descending:get() then "asc" else "desc") end,
                    on_click = function() descending:set(not descending:peek()) end,
                },
                { icon = "refresh", label = zeron.t("refresh"), on_click = state.refresh },
            },
        },
    })
end

-- Prefer Heartbeat's inline slot. With Heartbeat disabled, mount the same
-- picker above the composer without leaving a second model listener running.
local hosted = ui.state("plugin.codebuddy-credits.hosted", false)
zeron.place {
    at = "slot:heartbeat.composer",
    after = function()
        local picker = toolbar()
        hosted:set(true)
        ui.on_cleanup(function() hosted:set(false) end)
        return picker
    end,
}
zeron.place {
    at = "#chat-composer",
    before = function()
        return ui.div {
            relative = true, w = 0, h = 0, shrink = 0, pointer_events = "none",
            ui.presence(function() return if hosted:get() then "hosted" else "standalone" end, function(key)
                if key == "hosted" then return ui.div {} end
                return ui.row { absolute = true, left = 0, bottom = 8, pointer_events = "auto", toolbar() }
            end),
        }
    end,
}
