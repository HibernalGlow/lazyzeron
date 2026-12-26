local zeron = require("./zeron")("codebuddy-credits")
local Catalog = require("./catalog")
local Controller = require("./controller")
local Dropdown = require("@ds/dropdown")
local descending = zeron.store("descending", false)

local function toolbar()
    local state = Controller(zeron, ui)
    local function caption()
        if state.switching:get() then return zeron.s("switching") end
        if state.failed:get() then return zeron.s("failed") end
        local data = state.catalog:get()
        if not data then return zeron.s("loading") end
        local row = data.byId[state.current:get()]
        if state.new_chat:get() and not row then return zeron.s("chooseModel") end
        local name = if row then row.label else state.current:get() or "CodeBuddy"
        local rate = if row and row.badge then row.badge else zeron.s("unknown")
        return rate .. "  ·  " .. name
    end

    return ui.show(function() return state.visible:get() end, ui.row {
        items = "center", gap = "$space.2", px = "$space.2", mt = "$space.1",
        ui.text { "Credit", color = "$text.tertiary", text_size = "$font.size.xs" },
        Dropdown {
            value = state.selected, say = caption, tone = "chip", width = 320,
            label = zeron.t("title"), search = zeron.t("search"),
            placement = { side = "top", align = "start" },
            items = function()
                local data = state.catalog:get()
                return if data then Catalog.items(data, descending:get(), zeron.s) else {}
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

zeron.place { at = "#composer-toolbar", before = toolbar }
