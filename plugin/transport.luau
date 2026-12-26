local Catalog = require("./catalog")
local M = {}

-- 'zeron tool' requires an agent environment. The stdio client also works in a window.
local handshake = [[{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"codebuddy-credits","version":"0.1.0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}
]]
function M.input(encode, device)
    return handshake .. encode({
        jsonrpc = "2.0", id = 2, method = "tools/call",
        params = { name = "list_models", arguments = { harness = Catalog.provider, device = device } },
    }) .. "\n"
end

function M.read(decode, output)
    if type(output) ~= "string" then return nil end
    for line in output:gmatch("[^\r\n]+") do
        local ok, reply = pcall(decode, line)
        if not ok or type(reply) ~= "table" or reply.id ~= 2 then continue end
        local result = reply.result
        if type(result) ~= "table" or result.isError then return nil end
        local data = result.structuredContent
        if type(data) ~= "table" or type(data.models) ~= "table" then
            local part = type(result.content) == "table" and result.content[1]
            if type(part) ~= "table" or type(part.text) ~= "string" then return nil end
            ok, data = pcall(decode, part.text)
            if not ok then return nil end
        end
        if type(data) ~= "table" or data.harness ~= Catalog.provider then return nil end
        return Catalog.build(data.models)
    end
    return nil
end

return M
