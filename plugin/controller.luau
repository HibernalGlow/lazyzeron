local Catalog = require("./catalog")
local Transport = require("./transport")

return function(zeron, ui)
    local session = zeron.live("session")
    local route = zeron.live("route")
    local project = zeron.live("project")
    local visible = ui.use_state(false)
    local current = ui.use_state(nil)
    local selected = ui.use_state(nil)
    local catalog = ui.use_state(nil)
    local switching = ui.use_state(false)
    local failed = ui.use_state(false)
    local new_chat = ui.use_state(false)
    local chat, device
    local generation, lookup = 0, 0
    local loading = false

    local function refresh()
        if not visible:peek() or loading then return end
        loading = true
        failed:set(false)
        local ticket = generation
        local function finish(data)
            if ticket ~= generation then return end
            loading = false
            failed:set(data == nil)
            catalog:set(data)
        end
        local function fallback()
            if ticket ~= generation then return end
            zeron.models(Catalog.provider, { device = device }):after(function(models)
                local data = Catalog.build(models)
                if data then
                    for _, row in ipairs(data.rows) do
                        if row.rate then return finish(data) end
                    end
                end
                finish(nil)
            end, function() finish(nil) end)
        end
        zeron.run("zeron", { "mcp" }, {
            stdin = Transport.input(ui.json.encode, device), timeout = 15,
        }):after(function(result)
            if ticket ~= generation then return end
            local data = if result.status == 0 then Transport.read(ui.json.decode, result.stdout) else nil
            if data then finish(data) else fallback() end
        end, fallback)
    end

    local function update(info)
        local active = info and info.provider == Catalog.provider or false
        if not active then
            generation += 1
            loading = false
            catalog:set(nil)
            switching:set(false)
        end
        visible:set(active)
        local id = if active then info.model else nil
        current:set(id)
        selected:set(id)
        local data = catalog:peek()
        if active and (not data or not data.byId[id]) then refresh() end
    end

    local function update_new()
        generation += 1
        lookup += 1
        loading = false
        local p = project()
        chat, device = nil, if p then p.device else nil
        new_chat:set(true)
        visible:set(true)
        switching:set(false)
        failed:set(false)
        current:set(nil)
        selected:set(nil)
        catalog:set(nil)
        refresh()
    end

    local function sync()
        if not chat then return end
        lookup += 1
        local request = lookup
        zeron.chat_model(chat):after(function(info)
            if request == lookup then update(info) end
        end, function()
            if request == lookup then update(nil) end
        end)
    end

    ui.effect(function()
        local s = session()
        local r = route()
        local home = r and r.name == "home" and not r.session
        if home then
            if not new_chat:peek() then update_new() elseif not catalog:peek() then refresh() end
            return
        end
        local id = s and s.id
        local host = s and s.device
        if new_chat:peek() then new_chat:set(false) end
        if chat == id and host == device then return end
        chat, device = id, host
        lookup += 1
        update(nil)
        if chat and chat ~= "" then sync() end
    end)

    local off = zeron.on("model.changed", function(event)
        if event.default and event.provider == Catalog.provider and new_chat:peek() then
            current:set(event.model)
            selected:set(event.model)
            return
        end
        if chat and event.chat == chat then
            lookup += 1
            update(event)
        end
    end)
    local stop = zeron.every(300, function()
        if zeron.window(true).shown then refresh() end
    end)
    ui.on_cleanup(function()
        off()
        stop()
        generation += 1
        lookup += 1
        chat = nil
    end)

    local function choose(id)
        -- Dropdown changes its value before on_choose. Wait for Zeron's acknowledgement.
        selected:set(current:peek())
        local data = catalog:peek()
        if not data or not data.byId[id] or switching:peek() then return end
        if new_chat:peek() then
            if id == current:peek() then return end
            switching:set(true)
            zeron.set_default_model({ harness = Catalog.provider, model = id }):after(function()
                if not new_chat:peek() then return end
                current:set(id)
                selected:set(id)
                switching:set(false)
            end, function()
                switching:set(false)
                selected:set(current:peek())
                zeron.toast(zeron.s("switchFailed"))
            end)
            return
        end
        if not chat or id == current:peek() then return end
        local ticket = generation
        switching:set(true)
        zeron.set_model({ chat = chat, model = id }):after(function()
            if generation ~= ticket then return end
            switching:set(false)
            sync()
        end, function()
            if generation ~= ticket then return end
            switching:set(false)
            zeron.toast(zeron.s("switchFailed"))
            sync()
        end)
    end

    return {
        visible = visible, current = current, selected = selected, catalog = catalog,
        failed = failed, switching = switching, new_chat = new_chat, refresh = refresh, choose = choose,
    }
end
