local M = { provider = "acp.codebuddy-code" }

-- Only accept an explicit multiplier. A missing description never means zero.
function M.rate(description)
    if type(description) ~= "string" then return nil end
    local text = description:lower():match("^%s*(.-)%s*$")
    text = text:gsub("×", "x"):gsub("%s*credits?$", "")
    local number = text:match("^x%s*(%d+%.%d+)$") or text:match("^x%s*(%d+)$")
    if not number then return nil end
    local rate = tonumber(number)
    if not rate or rate >= math.huge or (rate == 0 and number:find("[1-9]")) then return nil end
    local whole, fraction = number:match("^(%d+)%.?(%d*)$")
    return rate, "×" .. whole .. "." .. fraction .. string.rep("0", math.max(0, 2 - #fraction))
end

function M.build(models)
    local rows, byId, counts = {}, {}, {}
    if type(models) ~= "table" then return nil end
    for _, model in ipairs(models) do
        if type(model) ~= "table" then continue end
        local id = model.id
        if type(id) ~= "string" or id == "" or byId[id] or id:match("^action:") then continue end
        local label = type(model.label) == "string" and model.label ~= "" and model.label or id
        local rate, badge = M.rate(model.description)
        local row = { id = id, label = label, rate = rate, badge = badge }
        counts[label] = (counts[label] or 0) + 1
        byId[id] = row
        table.insert(rows, row)
    end
    if #rows == 0 then return nil end
    return { rows = rows, byId = byId, counts = counts }
end

function M.items(catalog, descending, translate, limit_info)
    local sorted = table.clone(catalog.rows)
    table.sort(sorted, function(a, b)
        if a.rate == b.rate then
            if a.label == b.label then return a.id < b.id end
            return a.label < b.label
        end
        if a.rate == nil then return false end
        if b.rate == nil then return true end
        if descending then return a.rate > b.rate end
        return a.rate < b.rate
    end)
    local items = {}
    for _, row in ipairs(sorted) do
        local label = row.label
        if catalog.counts[label] > 1 then
            local kind = if row.rate == nil then "unknown" elseif row.rate == 0 then "free" else "paid"
            label ..= " · " .. translate(kind)
        end
        local parts = {}
        local status = limit_info and limit_info[row.id]
        if type(status) == "string" and status ~= "" then
            table.insert(parts, status)
        end
        if catalog.counts[row.label] > 1 then
            table.insert(parts, row.id)
        end
        table.insert(items, {
            value = row.id, label = label, tag = row.badge or translate("unknown"),
            description = if #parts > 0 then table.concat(parts, " · ") else nil,
        })
    end
    return items
end

return M
