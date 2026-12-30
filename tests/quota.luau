local Quota = require("../plugin/quota")
local Catalog = require("../plugin/catalog")

-- Model classification
assert(Quota.is_free("hy4.1-flash"))
assert(Quota.is_free("hy4flash-free"))
assert(not Quota.is_free("hy4.1-flash-paid"))
assert(not Quota.is_free("deepseek-v4.1-flash"))
assert(not Quota.is_free(nil))
assert(Quota.is_paid("hy4.1-flash-paid"))
assert(not Quota.is_paid("hy4.1-flash"))

assert(Quota.target(nil) == "hy4.1-flash-paid")
local catalog_with_paid = Catalog.build({
    { id = "hy4.1-flash", label = "Hy4.1 flash", description = "x0.00 credits" },
    { id = "hy4.1-flash-paid", label = "Hy4.1 flash", description = "x0.03 credits" },
    { id = "hy4flash-free", label = "hy4flash-free" },
})
local catalog_no_paid = Catalog.build({
    { id = "hy4.1-flash", label = "Hy4.1 flash", description = "x0.00 credits" },
})
assert(Quota.target(catalog_with_paid) == "hy4.1-flash-paid")
assert(Quota.target(catalog_no_paid) == nil)
assert(Quota.free_target("hy4flash-free", catalog_with_paid) == "hy4flash-free")
assert(Quota.free_target("unknown", catalog_with_paid) == "hy4.1-flash")
assert(Quota.free_target(nil, nil) == "hy4.1-flash")

-- Error classification (verbatim real CodeBuddy messages)
local rate_msg = "RequestError: Quota exceeded: 429 您的使用量已超出频率限制，将在 2026-12-27 18:39:55 UTC+8 重置，您也可以切换其他模型继续使用。"
local exhausted_msg = "RequestError: Quota exceeded: 429 额度已用尽，请访问以下链接，购买加量包以获取更多额度：https://www.codebuddy.cn/profile/usage"
assert(Quota.is_rate_limit(rate_msg))
assert(not Quota.is_exhausted(rate_msg))
assert(Quota.is_exhausted(exhausted_msg))
assert(not Quota.is_rate_limit(exhausted_msg))
assert(Quota.is_rate_limit("HTTP 429 rate limit exceeded, resets in 2h"))
assert(not Quota.is_rate_limit("network timeout"))
assert(not Quota.is_rate_limit(nil))

-- Reset timestamp parsing (Gregorian + timezone)
local parsed_utc8 = Quota.parse_reset(rate_msg)
assert(parsed_utc8 == 1798367995000, "got " .. tostring(parsed_utc8))
local parsed_2 = Quota.parse_reset("将在 2026-12-23 01:37:31 UTC+8 重置")
assert(parsed_2 == 1797961051000, "got " .. tostring(parsed_2))
assert(Quota.parse_reset("2026-12-27 10:39:55 Z") == 1798367995000)
assert(Quota.parse_reset("2026-12-27 05:39:55 UTC-5") == 1798367995000)
assert(Quota.parse_reset("no timestamp here") == nil)

-- Cooldown checks (free & paid)
local now = 1798360000000
assert(Quota.is_limited({ limited = true, reset_at = 1798367995000, detected_at = now - 1000 }, now))
assert(not Quota.is_limited({ limited = true, reset_at = 1798350000000, detected_at = now - 1000 }, now))
assert(Quota.is_limited({ limited = true, detected_at = now - 60000 }, now))
assert(not Quota.is_limited({ limited = true, detected_at = now - 7200000 }, now))
assert(not Quota.is_limited({ limited = false }, now))

assert(Quota.is_paid_exhausted({ paid_exhausted = true, paid_until = now + 60000 }, now))
assert(not Quota.is_paid_exhausted({ paid_exhausted = true, paid_until = now - 1 }, now))
assert(Quota.is_paid_exhausted({ paid_exhausted = true, paid_detected_at = now - 60000 }, now))
assert(not Quota.is_paid_exhausted({ paid_exhausted = true, paid_detected_at = now - 3600000 }, now))

-- Reconcile: both limit + recovery checked cleanly without masking
local payload = {
    now = now,
    rate_limit = {
        key = "req-1", ts = now - 5000, model = "hy4.1-flash",
        req = "req-1", session = "sess-1", reset_at = now + 3600000,
    },
    exhausted = {
        key = "ex-1", ts = now - 2000, model = "hy4.1-flash-paid",
    },
    free_ok_ts = 0,
    paid_ok_ts = 0,
}
local r1 = Quota.reconcile(payload, {}, now)
assert(r1.free_limit and r1.free_limit.key == "req-1")
assert(r1.paid_exhausted and r1.paid_exhausted.key == "ex-1")

-- Dedupe same event keys
local r2 = Quota.reconcile(payload, {
    limited = true, last_limit_key = "req-1", detected_at = now - 5000, reset_at = now + 3600000,
    paid_exhausted = true, last_exhausted_key = "ex-1", paid_detected_at = now - 2000, paid_until = now + 1800000,
}, now)
assert(not r2.free_limit and not r2.paid_exhausted and not r2.recover_free and not r2.recover_paid)

-- Ignore rate limit on non-free model
local d3 = Quota.decide({
    now = now,
    rate_limit = { key = "req-paid", ts = now - 1000, model = "hy4.1-flash-paid", reset_at = now + 3600000 },
}, {}, now)
assert(d3.action == "none")

-- Ignore already-expired reset window
local d4 = Quota.decide({
    now = now,
    rate_limit = { key = "req-old", ts = now - 100000, model = "hy4.1-flash", reset_at = now - 1000 },
}, {}, now)
assert(d4.action == "none")

-- Early recovery clears BOTH free limit and paid exhaustion independently
local r5 = Quota.reconcile({
    now = now,
    free_ok_ts = now - 100,
    paid_ok_ts = now - 50,
}, {
    limited = true, last_limit_key = "req-1", detected_at = now - 5000, reset_at = now + 3600000,
    paid_exhausted = true, last_exhausted_key = "ex-1", paid_detected_at = now - 2000, paid_until = now + 1800000,
}, now)
assert(r5.recover_free and r5.recover_paid)

-- Parse probe ignores non-JSON noise
local parsed_probe = Quota.parse_probe(function(line)
    assert(line == '{"ok":true}')
    return { ok = true }
end, "warning\n{\"ok\":true}\n")
assert(parsed_probe and parsed_probe.ok == true)
assert(Quota.parse_probe(function() return {} end, "no json") == nil)

-- Catalog item description shows per-model status for both free and paid
local items = Catalog.items(catalog_with_paid, false, function(k) return k end, {
    ["hy4.1-flash"] = "Limited until 18:39",
    ["hy4.1-flash-paid"] = "Credits exhausted",
})
assert(items[1].value == "hy4.1-flash" and items[1].description == "Limited until 18:39 · hy4.1-flash")
assert(items[2].value == "hy4.1-flash-paid" and items[2].description == "Credits exhausted · hy4.1-flash-paid")

print("PASS  bidirectional quota rules, reset parsing, cooldowns, reconcile, recovery, catalog hints")
