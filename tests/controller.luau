local Controller = require("../plugin/controller")
local provider = require("../plugin/catalog").provider
local session, route, effect, cleanup, changed, toast, tick
local reads, commands, writes, defaults = {}, {}, {}, {}
local function promise(queue, args)
    local p = { args = args }
    function p:after(ok, fail) self.ok, self.fail = ok, fail end
    table.insert(queue, p)
    return p
end
local function state(initial)
    local function get() return initial end
    return {get = get, peek = get, set = function(_, v) initial = v end}
end
local function noop() end
local ui = {
    use_state = state, effect = function(fn) effect = fn fn() end,
    on_cleanup = function(fn) cleanup = fn end,
    json = {
        encode = function(r) return tostring(r.params.arguments.device or "local") end,
        decode = function(rate)
            return {id = 2, result = {structuredContent = {harness = provider, models = {
                {id = "flash", description = "x0.00"}, {id = "flash-paid", description = rate},
            }}}}
        end,
    },
}
local zeron = {
    live = function(name)
        return function()
            return if name == "route" then route else session
        end
    end,
    on = function(_, fn) changed = fn return noop end,
    every = function(_, fn) tick = fn return noop end,
    window = function() return {shown = true} end,
    chat_model = function(id) return promise(reads, id) end,
    set_model = function(req) return promise(writes, req) end,
    set_default_model = function(req) return promise(defaults, req) end,
    run = function(program, args, opts)
        assert(program == "zeron" and #args == 1 and args[1] == "mcp")
        return promise(commands, opts)
    end,
    models = function() return {after = function(_, _, fail) fail() end} end,
    toast = function(msg) toast = msg end, s = function(key) return key end,
}
local c = Controller(zeron, ui)
local function visit(id)
    route = {name = "session", session = id}
    session = {id = id, device = "device-" .. id}
    effect()
end
local function new_chat_page()
    route = {name = "home"}
    session = nil
    effect()
end
local free = {provider = provider, model = "flash"}
local paid = {provider = provider, model = "flash-paid"}
assert(not c.visible:get() and #reads == 0)
visit("other")
reads[1].ok({provider = "codex"})
assert(not c.visible:get() and #commands == 0)
visit("a")
visit("b")
reads[2].ok(paid)
assert(#commands == 0)
reads[3].ok(free)
assert(c.visible:get() and commands[1].args.stdin:match("device%-b\n$"))
visit("c")
reads[4].ok(free)
commands[1].ok({status = 0, stdout = "x0.77"})
assert(not c.catalog:get())
commands[2].ok({status = 0, stdout = "x0.03"})
assert(c.catalog:get().byId["flash-paid"].badge == "×0.03")
changed({chat = "a", model = "flash-paid", provider = provider})
c.choose("unknown")
c.choose("flash")
assert(#writes == 0)
c.selected:set("flash-paid")
c.choose("flash-paid")
c.choose("flash-paid")
assert(#writes == 1 and writes[1].args.chat == "c" and writes[1].args.model == "flash-paid")
assert(c.selected:get() == "flash" and c.switching:get())
writes[1].fail()
assert(toast == "switchFailed" and not c.switching:get())
reads[5].ok(free)
c.choose("flash-paid")
writes[2].ok()
reads[6].ok(paid)
assert(c.current:get() == "flash-paid" and c.selected:get() == "flash-paid")
changed({chat = "c", provider = provider, model = "flash"})
assert(c.current:get() == "flash")
tick()
c.refresh()
assert(#commands == 3)
commands[3].fail()
assert(c.failed:get() and not c.catalog:get())
c.refresh()
commands[4].ok({status = 0, stdout = "x0.09"})
assert(not c.failed:get() and c.catalog:get().byId["flash-paid"].badge == "×0.09")
visit("d")
cleanup()
reads[7].ok(free)
assert(not c.visible:get() and #commands == 4)
new_chat_page()
assert(c.visible:get() and c.new_chat:get() and #commands == 5)
commands[5].ok({status = 0, stdout = "x0.03"})
assert(c.catalog:get().byId["flash-paid"])
c.choose("flash-paid")
assert(#defaults == 1 and defaults[1].args.harness == provider and defaults[1].args.model == "flash-paid")
defaults[1].ok()
assert(c.current:get() == "flash-paid" and c.selected:get() == "flash-paid")
visit("e")
assert(not c.new_chat:get() and not c.visible:get())
print("PASS  existing chat, new chat default selection, device routing, late responses, switching, rejection, refresh, cleanup")
