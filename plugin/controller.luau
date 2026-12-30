local Catalog = require("./catalog")
local Quota = require("./quota")
local Transport = require("./transport")

local MAX_AUTO_CHATS = 50

local function clone_map(src)
    local out = {}
    if type(src) == "table" then
        for k, v in pairs(src) do out[k] = v end
    end
    return out
end

local function prune_map(map, max_count)
    local count = 0
    for _ in pairs(map) do count += 1 end
    if count <= max_count then return map end
    local keys = {}
    for k in pairs(map) do table.insert(keys, k) end
    table.sort(keys)
    local drop = count - max_count
    for i = 1, drop do map[keys[i]] = nil end
    return map
end

return function(zeron, ui, route)
    local visible = ui.use_state(false)
    local current = ui.use_state(nil)
    local selected = ui.use_state(nil)
    local catalog = ui.use_state(nil)
    local switching = ui.use_state(false)
    local failed = ui.use_state(false)
    local new_chat = ui.use_state(false)
    local quota_store = if zeron.store then zeron.store("quota_state", nil) else nil
    local auto_switch_setting = if zeron.setting then zeron.setting("auto_switch_free") else nil
    local switch_default_setting = if zeron.setting then zeron.setting("switch_default_model") else nil
    local fallback_paid_setting = if zeron.setting then zeron.setting("fallback_paid_to_free") else nil
    local restore_free_setting = if zeron.setting then zeron.setting("restore_free_on_reset") else nil
    local limit_state = ui.use_state(nil)
    local chat, device
    local generation, lookup = 0, 0
    local loading = false
    local probing = false
    local disposed = false
    local switched_at = {}

    local function now_ms()
        return os.time() * 1000
    end

    local function read_setting(box, default)
        if not box then return default end
        local value = box:peek()
        if value == nil then return default end
        return value == true
    end

    local function read_quota_state()
        if quota_store then
            local saved = quota_store:peek()
            if type(saved) == "table" then return saved end
        end
        return {}
    end

    local function build_ui_limit(st)
        local now = now_ms()
        local free_lim = Quota.is_limited(st, now)
        local paid_ex = Quota.is_paid_exhausted(st, now)
        if not free_lim and not paid_ex then return nil end
        return {
            limited = free_lim,
            reset_at = if free_lim then st.reset_at else nil,
            detected_at = if free_lim then st.detected_at else nil,
            paid_exhausted = paid_ex,
            paid_until = if paid_ex then st.paid_until else nil,
        }
    end

    local function save_quota_state(next_state)
        if type(next_state.auto_switched_chats) == "table" then
            prune_map(next_state.auto_switched_chats, MAX_AUTO_CHATS)
        end
        if quota_store then quota_store:set(next_state) end
        limit_state:set(build_ui_limit(next_state))
    end

    limit_state:set(build_ui_limit(read_quota_state()))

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

    local function update_new(host)
        generation += 1
        lookup += 1
        loading = false
        chat, device = nil, host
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

    local function toast_switched(reset_at)
        local at = Quota.format_reset(reset_at, now_ms())
        if at then
            zeron.toast(zeron.s("autoSwitchedAt", { time = at }))
        else
            zeron.toast(zeron.s("autoSwitched"))
        end
    end

    local function toast_both_limited(reset_at)
        local at = Quota.format_reset(reset_at, now_ms())
        if at then
            zeron.toast(zeron.s("bothLimitedAt", { time = at }))
        else
            zeron.toast(zeron.s("bothLimited"))
        end
    end

    local function mark_auto_chat(target_chat, origin_free)
        if not target_chat or target_chat == "" then return end
        local st = clone_map(read_quota_state())
        local map = clone_map(st.auto_switched_chats)
        map[target_chat] = origin_free
        st.auto_switched_chats = map
        save_quota_state(st)
    end

    local function clear_auto_chat(target_chat)
        if not target_chat or target_chat == "" then return end
        local prev = read_quota_state()
        if type(prev.auto_switched_chats) ~= "table" or prev.auto_switched_chats[target_chat] == nil then
            return
        end
        local st = clone_map(prev)
        local map = clone_map(st.auto_switched_chats)
        map[target_chat] = nil
        st.auto_switched_chats = map
        save_quota_state(st)
    end

    local function mark_auto_default(origin_free)
        local st = clone_map(read_quota_state())
        st.auto_switched_default = origin_free
        save_quota_state(st)
    end

    local function clear_auto_default()
        local prev = read_quota_state()
        if prev.auto_switched_default == nil then return end
        local st = clone_map(prev)
        st.auto_switched_default = nil
        save_quota_state(st)
    end

    local function can_switch_chat(target_chat)
        if not target_chat or target_chat == "" then return false end
        local ts = now_ms()
        return not (switched_at[target_chat] and ts < switched_at[target_chat] + 10000)
    end

    local function switch_chat_to_paid(target_chat, reset_at, announce)
        if not can_switch_chat(target_chat) then return end
        if not read_setting(auto_switch_setting, true) then return end
        local target = Quota.target(if target_chat == chat then catalog:peek() else nil)
        if not target then return end
        zeron.chat_model(target_chat):after(function(info)
            if disposed then return end
            if not info or info.provider ~= Catalog.provider then return end
            if not Quota.is_free(info.model) then return end
            if not can_switch_chat(target_chat) then return end
            local origin_free = info.model
            switched_at[target_chat] = now_ms()
            zeron.set_model({ chat = target_chat, model = target }):after(function()
                if disposed then return end
                mark_auto_chat(target_chat, origin_free)
                if announce then toast_switched(reset_at) end
                if target_chat == chat then sync() end
            end, function()
                switched_at[target_chat] = nil
                if announce then zeron.toast(zeron.s("autoSwitchFailed")) end
            end)
        end, function() end)
    end

    local function switch_default_to_paid(reset_at, announce)
        if not read_setting(auto_switch_setting, true) then return end
        if not read_setting(switch_default_setting, true) then return end
        if not new_chat:peek() then return end
        local cur = current:peek()
        if not Quota.is_free(cur) then return end
        local target = Quota.target(catalog:peek())
        if not target or cur == target then return end
        local origin_free = cur
        zeron.set_default_model({ harness = Catalog.provider, model = target }):after(function()
            if disposed or not new_chat:peek() then return end
            mark_auto_default(origin_free)
            current:set(target)
            selected:set(target)
            if announce then toast_switched(reset_at) end
        end, function() end)
    end

    local function switch_chat_to_free(target_chat, origin_free, toast_key, only_auto)
        if not can_switch_chat(target_chat) then return end
        local target = Quota.free_target(origin_free, if target_chat == chat then catalog:peek() else nil)
        if not target then return end
        zeron.chat_model(target_chat):after(function(info)
            if disposed then return end
            if not info or info.provider ~= Catalog.provider or not Quota.is_paid(info.model) then
                if only_auto then clear_auto_chat(target_chat) end
                return
            end
            if not can_switch_chat(target_chat) then return end
            switched_at[target_chat] = now_ms()
            zeron.set_model({ chat = target_chat, model = target }):after(function()
                if disposed then return end
                clear_auto_chat(target_chat)
                if toast_key then zeron.toast(zeron.s(toast_key)) end
                if target_chat == chat then sync() end
            end, function()
                switched_at[target_chat] = nil
            end)
        end, function() end)
    end

    local function switch_default_to_free(origin_free, toast_key)
        if not read_setting(switch_default_setting, true) then return end
        if not new_chat:peek() then return end
        local cur = current:peek()
        if not Quota.is_paid(cur) then
            clear_auto_default()
            return
        end
        local target = Quota.free_target(origin_free, catalog:peek())
        if not target or cur == target then return end
        zeron.set_default_model({ harness = Catalog.provider, model = target }):after(function()
            if disposed or not new_chat:peek() then return end
            clear_auto_default()
            current:set(target)
            selected:set(target)
            if toast_key then zeron.toast(zeron.s(toast_key)) end
        end, function() end)
    end

    local function apply_limit(decision, source_chat)
        local prev = read_quota_state()
        local detected = decision.ts or now_ms()
        local next_state = clone_map(prev)
        next_state.limited = true
        next_state.reset_at = decision.reset_at
        next_state.detected_at = detected
        next_state.model = decision.model or Quota.defaultFreeModel
        next_state.last_limit_key = decision.key or prev.last_limit_key
        next_state.last_ts = math.max(detected, prev.last_ts or 0)
        save_quota_state(next_state)

        if not read_setting(auto_switch_setting, true) then return end
        if Quota.is_paid_exhausted(next_state, now_ms()) then
            toast_both_limited(decision.reset_at)
            return
        end

        local announced = false
        if source_chat and source_chat ~= "" then
            switch_chat_to_paid(source_chat, decision.reset_at, true)
            announced = true
        end
        if chat and chat ~= "" and chat ~= source_chat then
            switch_chat_to_paid(chat, decision.reset_at, not announced)
            announced = true
        end
        if new_chat:peek() and Quota.is_free(current:peek()) then
            switch_default_to_paid(decision.reset_at, not announced)
        end
    end

    local function apply_paid_exhausted(decision, source_chat)
        local prev = read_quota_state()
        local detected = decision.ts or now_ms()
        local next_state = clone_map(prev)
        next_state.paid_exhausted = true
        next_state.paid_detected_at = detected
        next_state.paid_until = detected + Quota.paidCooldownMs
        next_state.last_exhausted_key = decision.key or prev.last_exhausted_key
        next_state.last_ts = math.max(detected, prev.last_ts or 0)
        save_quota_state(next_state)

        if not read_setting(fallback_paid_setting, true) then
            zeron.toast(zeron.s("accountExhausted"))
            return
        end
        if Quota.is_limited(next_state, now_ms()) then
            toast_both_limited(next_state.reset_at)
            return
        end

        local auto_map = if type(next_state.auto_switched_chats) == "table" then next_state.auto_switched_chats else {}
        local announced = false
        if source_chat and source_chat ~= "" then
            switch_chat_to_free(source_chat, auto_map[source_chat], "paidFallbackToFree", false)
            announced = true
        end
        if chat and chat ~= "" and chat ~= source_chat then
            switch_chat_to_free(chat, auto_map[chat], if not announced then "paidFallbackToFree" else nil, false)
            announced = true
        end
        if new_chat:peek() and Quota.is_paid(current:peek()) then
            switch_default_to_free(next_state.auto_switched_default, if not announced then "paidFallbackToFree" else nil)
        elseif not announced then
            zeron.toast(zeron.s("accountExhausted"))
        end
    end

    local function restore_auto_switched(prev, announce_default)
        if not read_setting(restore_free_setting, true) then return end
        local auto_map = clone_map(prev.auto_switched_chats)
        local announced = not announce_default
        for target_chat, origin_free in pairs(auto_map) do
            if can_switch_chat(target_chat) then
                switch_chat_to_free(target_chat, origin_free, if not announced then "restoredFree" else nil, true)
                announced = true
            end
        end
        if prev.auto_switched_default then
            switch_default_to_free(prev.auto_switched_default, if not announced then "restoredFree" else nil)
        end
    end

    local function apply_recover_free(free_ok_ts)
        local prev = read_quota_state()
        local next_state = clone_map(prev)
        next_state.limited = false
        next_state.reset_at = nil
        next_state.detected_at = nil
        if type(free_ok_ts) == "number" and free_ok_ts > (next_state.last_ts or 0) then
            next_state.last_ts = free_ok_ts
        end
        save_quota_state(next_state)
        restore_auto_switched(next_state, true)
    end

    local function apply_recover_paid(paid_ok_ts)
        local prev = read_quota_state()
        local next_state = clone_map(prev)
        next_state.paid_exhausted = false
        next_state.paid_detected_at = nil
        next_state.paid_until = nil
        if type(paid_ok_ts) == "number" and paid_ok_ts > (next_state.last_ts or 0) then
            next_state.last_ts = paid_ok_ts
        end
        save_quota_state(next_state)
    end

    local function probe_quota(source_chat, allow_retry)
        if disposed or probing then return end
        local prev = read_quota_state()
        local active = Quota.is_limited(prev, now_ms()) or Quota.is_paid_exhausted(prev, now_ms())
        local enabled = read_setting(auto_switch_setting, true)
            or read_setting(fallback_paid_setting, true)
            or read_setting(restore_free_setting, true)
        if not enabled and not active then return end
        local since = if type(prev.last_ts) == "number" and prev.last_ts > 0
            then math.max(0, prev.last_ts - 60000)
            else math.max(0, now_ms() - 86400 * 1000)
        probing = true
        local ok, task = pcall(function()
            return zeron.run("python3", Quota.probe_args(since), { timeout = 10 })
        end)
        if not ok or not task then
            probing = false
            return
        end
        task:after(function(result)
            probing = false
            if disposed then return end
            if not result or result.status ~= 0 then return end
            local probe = Quota.parse_probe(ui.json.decode, result.stdout)
            if not probe then return end
            local current_state = read_quota_state()
            local r = Quota.reconcile(probe, current_state, probe.now)
            local acted = false
            if r.free_limit then
                apply_limit(r.free_limit, source_chat)
                acted = true
            end
            if r.paid_exhausted then
                apply_paid_exhausted(r.paid_exhausted, source_chat)
                acted = true
            end
            if r.recover_free then
                apply_recover_free(probe.free_ok_ts)
                acted = true
            end
            if r.recover_paid then
                apply_recover_paid(probe.paid_ok_ts)
                acted = true
            end
            if not acted and allow_retry and ui.after then
                ui.after(1500, function()
                    probe_quota(source_chat, false)
                end)
            end
        end, function()
            probing = false
        end)
    end

    local function on_turn_event(event)
        if disposed or type(event) ~= "table" then return end
        local outcome = event.outcome
        if outcome ~= "errored" and outcome ~= "limited" then return end
        if not read_setting(auto_switch_setting, true) and not read_setting(fallback_paid_setting, true) then
            return
        end
        local event_chat = event.chat
        if type(event_chat) == "string" and event_chat ~= "" then
            zeron.chat_model(event_chat):after(function(info)
                if disposed then return end
                if not info or info.provider ~= Catalog.provider then return end
                local is_free = Quota.is_free(info.model)
                local is_paid = Quota.is_paid(info.model)
                if not is_free and not is_paid then return end
                if outcome == "limited" then
                    if is_free then
                        apply_limit({
                            key = "event:" .. event_chat .. ":" .. tostring(now_ms()),
                            model = info.model,
                            ts = now_ms(),
                        }, event_chat)
                    elseif is_paid then
                        apply_paid_exhausted({
                            key = "paid:" .. event_chat .. ":" .. tostring(now_ms()),
                            model = info.model,
                            ts = now_ms(),
                        }, event_chat)
                    end
                end
                probe_quota(event_chat, true)
            end, function() end)
        else
            probe_quota(nil, true)
        end
    end

    ui.effect(function()
        local r = route()
        if r and r.name == "home" then
            local p = if type(r.project) == "string" then zeron.context_of("project", r.project) else nil
            local host = if p then p.device else nil
            if not new_chat:peek() or device ~= host then update_new(host) end
            return
        end
        local id = if r and r.name == "session" and type(r.session) == "string" then r.session else nil
        local s = if id then zeron.context_of("session", id) else nil
        local host = s and s.device
        if not new_chat:peek() and chat == id and host == device then return end
        new_chat:set(false)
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
    local off_errored = zeron.on("turn.errored", on_turn_event)
    local off_finished = zeron.on("turn.finished", on_turn_event)
    local stop = zeron.every(300, function()
        if zeron.window(true).shown then refresh() end
    end)
    local stop_quota = zeron.every(30, function()
        local st = read_quota_state()
        local now = now_ms()
        if st.limited and not Quota.is_limited(st, now) then
            apply_recover_free(0)
        elseif not Quota.is_limited(st, now) then
            restore_auto_switched(st, true)
        end
        if st.paid_exhausted and not Quota.is_paid_exhausted(st, now) then
            apply_recover_paid(0)
        end
        probe_quota(nil, false)
    end)
    ui.on_cleanup(function()
        disposed = true
        off()
        if off_errored then off_errored() end
        if off_finished then off_finished() end
        stop()
        if stop_quota then stop_quota() end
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
                clear_auto_default()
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
        local chosen_chat = chat
        switching:set(true)
        zeron.set_model({ chat = chosen_chat, model = id }):after(function()
            if generation ~= ticket then return end
            clear_auto_chat(chosen_chat)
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
        failed = failed, switching = switching, new_chat = new_chat, limit = limit_state,
        refresh = refresh, choose = choose, probe_quota = probe_quota,
    }
end
