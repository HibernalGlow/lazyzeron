local Controller = require("../plugin/controller")
local provider = require("../plugin/catalog").provider
local route, effect, cleanup, tick, quota_tick
local listeners = {}
local reads, commands, probes, writes, defaults = {}, {}, {}, {}, {}
local toasts = {}
local store_data = {}
local setting_data = {
    auto_switch_free = true,
    fallback_paid_to_free = true,
    restore_free_on_reset = true,
    switch_default_model = true,
}
local contexts = { projects = {}, sessions = {} }
local after_queue = {}

local function promise(queue, args)
    local p = { args = args }
    function p:after(ok, fail) self.ok, self.fail = ok, fail end
    table.insert(queue, p)
    return p
end
local function state(initial)
    local function get() return initial end
    return { get = get, peek = get, set = function(_, v) initial = v end }
end
local function noop() end
local fake_probe = nil
local ui = {
    use_state = state,
    effect = function(fn) effect = fn fn() end,
    on_cleanup = function(fn) cleanup = fn end,
    after = function(_, fn) table.insert(after_queue, fn) end,
    json = {
        encode = function(r) return tostring(r.params.arguments.device or "local") end,
        decode = function(raw)
            if raw:match("^%{") then return assert(fake_probe) end
            return { id = 2, result = { structuredContent = { harness = provider, models = {
                { id = "hy4.1-flash", label = "Hy4.1 flash", description = "x0.00" },
                { id = "hy4.1-flash-paid", label = "Hy4.1 flash", description = raw },
            } } } }
        end,
    },
}
local zeron = {
    context_of = function(kind, id) return contexts[kind .. "s"][id] end,
    store = function(key, default)
        return {
            get = function() return if store_data[key] == nil then default else store_data[key] end,
            peek = function() return if store_data[key] == nil then default else store_data[key] end,
            set = function(_, v) store_data[key] = v end,
        }
    end,
    setting = function(key)
        return {
            get = function() return setting_data[key] end,
            peek = function() return setting_data[key] end,
        }
    end,
    on = function(name, fn) listeners[name] = fn return noop end,
    every = function(secs, fn)
        if secs == 30 then quota_tick = fn else tick = fn end
        return noop
    end,
    window = function() return { shown = true } end,
    chat_model = function(id) return promise(reads, id) end,
    set_model = function(req) return promise(writes, req) end,
    set_default_model = function(req) return promise(defaults, req) end,
    run = function(program, args, opts)
        if program == "zeron" then
            assert(#args == 1 and args[1] == "mcp")
            return promise(commands, opts)
        end
        assert(program == "python3")
        return promise(probes, { args = args, opts = opts })
    end,
    models = function() return { after = function(_, _, fail) fail() end } end,
    toast = function(msg) table.insert(toasts, msg) end,
    s = function(key, args)
        if args and args.time then return key .. ":" .. args.time end
        return key
    end,
}

local c = Controller(zeron, ui, function() return route end)
local function visit(id)
    contexts.sessions[id] = { id = id, device = "device-" .. id }
    route = { name = "session", session = id }
    effect()
end
local function new_chat_page()
    route = { name = "home" }
    effect()
end

local free = { provider = provider, model = "hy4.1-flash" }
local paid = { provider = provider, model = "hy4.1-flash-paid" }
assert(not c.visible:get() and #reads == 0)
visit("other")
reads[1].ok({ provider = "codex" })
assert(not c.visible:get() and #commands == 0)
visit("a")
visit("b")
reads[2].ok(paid)
assert(#commands == 0)
reads[3].ok(free)
assert(c.visible:get() and commands[1].args.stdin:match("device%-b\n$"))
visit("c")
reads[4].ok(free)
commands[1].ok({ status = 0, stdout = "x0.77" })
assert(not c.catalog:get())
commands[2].ok({ status = 0, stdout = "x0.03" })
assert(c.catalog:get().byId["hy4.1-flash-paid"].badge == "×0.03")
listeners["model.changed"]({ chat = "a", model = "hy4.1-flash-paid", provider = provider })
c.choose("unknown")
c.choose("hy4.1-flash")
assert(#writes == 0)
c.selected:set("hy4.1-flash-paid")
c.choose("hy4.1-flash-paid")
c.choose("hy4.1-flash-paid")
assert(#writes == 1 and writes[1].args.chat == "c" and writes[1].args.model == "hy4.1-flash-paid")
assert(c.selected:get() == "hy4.1-flash" and c.switching:get())
writes[1].fail()
assert(toasts[#toasts] == "switchFailed" and not c.switching:get())
reads[5].ok(free)
c.choose("hy4.1-flash-paid")
writes[2].ok()
reads[6].ok(paid)
assert(c.current:get() == "hy4.1-flash-paid" and c.selected:get() == "hy4.1-flash-paid")
listeners["model.changed"]({ chat = "c", provider = provider, model = "hy4.1-flash" })
assert(c.current:get() == "hy4.1-flash")
tick()
c.refresh()
assert(#commands == 3)
commands[3].fail()
assert(c.failed:get() and not c.catalog:get())
c.refresh()
commands[4].ok({ status = 0, stdout = "x0.09" })
assert(not c.failed:get() and c.catalog:get().byId["hy4.1-flash-paid"].badge == "×0.09")

-- 1. Free -> Paid on 429 rate limit (and records chat "c" as auto-switched)
local now_ms = os.time() * 1000
listeners["turn.errored"]({ chat = "c", outcome = "errored" })
reads[7].ok(free)
assert(#probes == 1)
fake_probe = {
    now = now_ms,
    rate_limit = { key = "rl-1", ts = now_ms - 1000, model = "hy4.1-flash", reset_at = now_ms + 3600000 },
    free_ok_ts = 0, paid_ok_ts = 0,
}
probes[1].ok({ status = 0, stdout = "{}\n" })
reads[8].ok(free)
assert(#writes == 3 and writes[3].args.chat == "c" and writes[3].args.model == "hy4.1-flash-paid")
writes[3].ok()
reads[9].ok(paid)
assert(c.current:get() == "hy4.1-flash-paid")
assert(c.limit:get() and c.limit:get().limited == true)
assert(store_data.quota_state.auto_switched_chats["c"] == "hy4.1-flash")
assert(toasts[#toasts]:match("^autoSwitchedAt:"))

-- 2. Dedupe: same rl-1 key must NOT switch again
listeners["model.changed"]({ chat = "c", provider = provider, model = "hy4.1-flash" })
listeners["turn.errored"]({ chat = "c", outcome = "errored" })
reads[10].ok(free)
probes[2].ok({ status = 0, stdout = "{}\n" })
assert(#writes == 3)

-- 3. Paid exhausted WHILE free is still limited -> do NOT ping-pong!
fake_probe = {
    now = now_ms,
    exhausted = { key = "ex-1", ts = now_ms - 500, model = "hy4.1-flash-paid" },
    free_ok_ts = 0, paid_ok_ts = 0,
}
quota_tick()
probes[3].ok({ status = 0, stdout = "{}\n" })
assert(#writes == 3 and toasts[#toasts]:match("^bothLimitedAt:"))
assert(c.limit:get().paid_exhausted == true)

-- 4. Early recovery of free restores auto-switched chat "c" back to free!
-- Force past 10s per-chat debounce by simulating a later session state
store_data.quota_state.auto_switched_chats["c"] = "hy4.1-flash"
fake_probe = {
    now = now_ms + 5000,
    free_ok_ts = now_ms + 4000,
    paid_ok_ts = 0,
}
-- Visit a fresh chat "manual" to test manual paid selection is NOT restored on reset
visit("manual")
reads[11].ok(paid)
store_data.quota_state.auto_switched_chats = { manual = nil, c = "hy4.1-flash" }
quota_tick()
probes[4].ok({ status = 0, stdout = "{}\n" })
assert(c.limit:get().limited == false and c.limit:get().paid_exhausted == true)
-- Only "c" was auto-switched, so only "c" is queried for restore (within 10s debounce it skips)
assert(#writes == 3)

-- 5. Paid exhausted while free IS available -> switches paid chat "manual" back to free!
local t2 = now_ms + 20000
store_data.quota_state.auto_switched_chats = {}
store_data.quota_state.paid_exhausted = false
store_data.quota_state.paid_until = nil
store_data.quota_state.last_exhausted_key = "old-ex"
listeners["turn.errored"]({ chat = "manual", outcome = "errored" })
local r_idx = #reads
reads[r_idx].ok(paid)
fake_probe = {
    now = t2,
    exhausted = { key = "ex-2", ts = t2 - 1000, model = "hy4.1-flash-paid" },
    free_ok_ts = 0, paid_ok_ts = 0,
}
probes[#probes].ok({ status = 0, stdout = "{}\n" })
reads[#reads].ok(paid)
assert(#writes == 4 and writes[4].args.chat == "manual" and writes[4].args.model == "hy4.1-flash")
writes[4].ok()
reads[#reads].ok(free)
assert(c.current:get() == "hy4.1-flash")
assert(toasts[#toasts] == "paidFallbackToFree")
assert(c.limit:get().paid_exhausted == true)

-- 6. Ping-pong guard: free hits limit while paid is STILL exhausted -> do NOT switch back to paid!
fake_probe = {
    now = t2 + 1000,
    rate_limit = { key = "rl-blocked", ts = t2 + 500, model = "hy4.1-flash", reset_at = t2 + 3600000 },
    free_ok_ts = 0, paid_ok_ts = 0,
}
quota_tick()
probes[#probes].ok({ status = 0, stdout = "{}\n" })
assert(#writes == 4 and toasts[#toasts]:match("^bothLimitedAt:"))

-- 7. Paid recovers via HTTP 200 -> clears paid_exhausted (free remains limited from step 6)
fake_probe = {
    now = t2 + 5000,
    free_ok_ts = 0,
    paid_ok_ts = t2 + 4000,
}
quota_tick()
probes[#probes].ok({ status = 0, stdout = "{}\n" })
assert(c.limit:get().paid_exhausted == false and c.limit:get().limited == true)

-- 7b. Free also recovers via HTTP 200 -> clears limit state completely
fake_probe = {
    now = t2 + 6000,
    free_ok_ts = t2 + 5500,
    paid_ok_ts = 0,
}
quota_tick()
probes[#probes].ok({ status = 0, stdout = "{}\n" })
assert(c.limit:get() == nil)

-- 8. Auto-switch all disabled -> ignores turn errors
setting_data.auto_switch_free = false
setting_data.fallback_paid_to_free = false
setting_data.restore_free_on_reset = false
local probe_count = #probes
listeners["turn.errored"]({ chat = "manual", outcome = "errored" })
assert(#probes == probe_count)
setting_data.auto_switch_free = true
setting_data.fallback_paid_to_free = true
setting_data.restore_free_on_reset = true

-- 9. New chat default auto-switch Free -> Paid
local prev_cmds = #commands
new_chat_page()
assert(c.visible:get() and c.new_chat:get() and #commands == prev_cmds + 1)
commands[#commands].ok({ status = 0, stdout = "x0.03" })
listeners["model.changed"]({ default = true, provider = provider, model = "hy4.1-flash" })
assert(c.current:get() == "hy4.1-flash")
fake_probe = {
    now = t2 + 10000,
    rate_limit = { key = "rl-default", ts = t2 + 9500, model = "hy4.1-flash", reset_at = t2 + 3600000 },
    free_ok_ts = 0, paid_ok_ts = 0,
}
quota_tick()
probes[#probes].ok({ status = 0, stdout = "{}\n" })
assert(#defaults == 1 and defaults[1].args.model == "hy4.1-flash-paid")
defaults[1].ok()
assert(c.current:get() == "hy4.1-flash-paid")
assert(store_data.quota_state.auto_switched_default == "hy4.1-flash")

-- 10. Reset recovery restores auto-switched new-chat default back to free!
fake_probe = {
    now = t2 + 15000,
    free_ok_ts = t2 + 14000,
    paid_ok_ts = 0,
}
quota_tick()
probes[#probes].ok({ status = 0, stdout = "{}\n" })
assert(#defaults == 2 and defaults[2].args.model == "hy4.1-flash")
defaults[2].ok()
assert(c.current:get() == "hy4.1-flash")
assert(store_data.quota_state.auto_switched_default == nil)
assert(toasts[#toasts] == "restoredFree")

-- Cleanup stops late callbacks
visit("d")
cleanup()
local cmd_count = #commands
reads[#reads].ok(free)
assert(not c.visible:get() and #commands == cmd_count)
print("PASS  bidirectional free<->paid, both-limited guard, reset restore, manual protection, dedupe, recovery, toggles, cleanup")
