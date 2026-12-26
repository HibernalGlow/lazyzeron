local Catalog = require("../plugin/catalog")
local Transport = require("../plugin/transport")

for input, expected in pairs({
    ["x0.00 credits"] = "×0.00", ["x0.53"] = "×0.53", [" x0.7 Credits "] = "×0.70",
    ["× 1"] = "×1.00", ["X0.001 credit"] = "×0.001", ["x10"] = "×10.00",
}) do
    local _, badge = Catalog.rate(input)
    assert(badge == expected, input)
end
for _, value in ipairs({false, {}, "free", "", "x-1", "x1..0", "x0 credits + fee", "x1 per token", "2x RAM"}) do
    assert(Catalog.rate(value) == nil)
end
assert(Catalog.rate(nil) == nil)
local models = {
    {id = "unknown", label = "No data"},
    {id = "a-paid", label = "A", description = "x0.03 credits"},
    {id = "a", label = "A", description = "x0.00 credits"},
    {id = "big", description = "x10"},
    {id = "two", description = "x2"},
    {id = "two", description = "x9"},
    {id = "action:1"}, {},
}
local catalog = Catalog.build(models)
local function identity(v) return v end
local asc = Catalog.items(catalog, false, identity)
local desc = Catalog.items(catalog, true, identity)
assert(#asc == 5 and asc[1].value == "a" and asc[2].value == "a-paid")
assert(asc[1].label == "A · free" and asc[2].label == "A · paid")
assert(asc[3].tag == "×2.00" and desc[1].value == "big")
assert(asc[5].tag == "unknown" and desc[5].tag == "unknown")
local data = {harness = Catalog.provider, models = models}
local replies = {
    init = {id = 1}, payload = data,
    modern = {id = 2, result = {structuredContent = data}},
    legacy = {id = 2, result = {content = {{text = "payload"}}}},
    wrong = {id = 2, result = {structuredContent = {harness = "other", models = models}}},
    refused = {id = 2, result = {isError = true, structuredContent = data}},
}
local function decode(key) return assert(replies[key]) end
assert(Transport.read(decode, "noise\ninit\r\nmodern\n").byId["a"].rate == 0)
assert(Transport.read(decode, "legacy").byId["two"].rate == 2)
assert(not Transport.read(decode, "wrong") and not Transport.read(decode, "refused"))
local input = Transport.input(function(r)
    assert(r.id == 2 and r.params.name == "list_models" and r.params.arguments.device == "dev")
    assert(r.params.arguments.harness == Catalog.provider)
    return "query"
end, "dev")
assert(input:match("notifications/initialized") and input:match("query\n$"))
print("PASS  rates, unknowns, duplicate names, sort order, MCP requests and responses")
