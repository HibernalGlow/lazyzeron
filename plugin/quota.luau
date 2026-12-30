local M = {
    provider = "acp.codebuddy-code",
    defaultFreeModel = "hy4.1-flash",
    paidModel = "hy4.1-flash-paid",
    freeModels = {
        ["hy4.1-flash"] = true,
        ["hy4flash-free"] = true,
    },
    fallbackCooldownMs = 3600 * 1000,
    paidCooldownMs = 30 * 60 * 1000,
    exhaustedRecentMs = 300 * 1000,
}

-- Only read ~/.codebuddy/logs/ (no credentials, no network, no writes).
-- Scans recent log tails and prints one JSON summary line.
M.probeScript = [=[
import glob, json, os, re, sys, time
from datetime import datetime, timedelta, timezone

since_ms = 0
if len(sys.argv) > 1:
    try:
        since_ms = max(0, int(sys.argv[1]))
    except ValueError:
        since_ms = 0

TS_RE = re.compile(r"^\[(\d{1,2})/(\d{1,2})/(\d{4}),\s+(\d{1,2}):(\d{2}):(\d{2})\s+(AM|PM)\.(\d{3})\]")
RESET_RE = re.compile(r"(\d{4})-(\d{2})-(\d{2})\s+(\d{2}):(\d{2}):(\d{2})\s*(?:UTC([+-]\d+)|(Z))?")
IDS_RE = re.compile(r"\(([0-9a-f-]+)/([0-9a-f-]+)\)")
FREE_MODELS = ("hy4.1-flash", "hy4flash-free")
PAID_MODEL = "hy4.1-flash-paid"
MAX_TAIL = 1_000_000
MAX_FILES = 10

def field_val(line, name):
    token = name + "="
    idx = line.find(token)
    if idx == -1:
        return None
    start = idx + len(token)
    end = len(line)
    for sep in (",", " ", "\t"):
        pos = line.find(sep, start)
        if pos != -1 and pos < end:
            end = pos
    val = line[start:end].strip()
    return val or None

def parse_ts(line):
    m = TS_RE.match(line)
    if not m:
        return None
    mo, d, y, h, mi, s, ap, ms = (
        int(m[1]), int(m[2]), int(m[3]), int(m[4]),
        int(m[5]), int(m[6]), m[7], int(m[8]),
    )
    if ap == "PM" and h != 12:
        h += 12
    elif ap == "AM" and h == 12:
        h = 0
    try:
        return int(datetime(y, mo, d, h, mi, s, ms * 1000).astimezone().timestamp() * 1000)
    except Exception:
        return None

def parse_reset(text):
    m = RESET_RE.search(text)
    if not m:
        return None
    y, mo, d, h, mi, s = (int(m[i]) for i in range(1, 7))
    if m[7]:
        tz = timezone(timedelta(hours=int(m[7])))
    elif m[8]:
        tz = timezone.utc
    else:
        tz = timezone(timedelta(hours=8))
    try:
        return int(datetime(y, mo, d, h, mi, s, tzinfo=tz).timestamp() * 1000)
    except Exception:
        return None

def is_exhausted(text):
    return ("额度已用尽" in text) or ("购买加量包" in text) or ("profile/usage" in text)

def is_rate_limit(text):
    if is_exhausted(text):
        return False
    if "超出频率限制" in text:
        return True
    low = text.lower()
    if ("frequency limit" in low or "rate limit" in low) and ("429" in low or "quota" in low) and ("reset" in low or "重置" in text):
        return True
    return False

def read_tail_lines(path):
    size = os.path.getsize(path)
    with open(path, "rb") as fh:
        if size > MAX_TAIL:
            fh.seek(size - MAX_TAIL)
            raw = fh.read()
            nl = raw.find(b"\n")
            if nl != -1:
                raw = raw[nl + 1:]
        else:
            raw = fh.read()
    return raw.decode("utf-8", errors="ignore").splitlines()

root = os.path.expanduser("~/.codebuddy/logs")
now_ms = int(time.time() * 1000)
latest_limit = None
latest_exhausted = None
latest_free_ok = 0
latest_paid_ok = 0

if os.path.isdir(root):
    day_dirs = sorted(
        (d for d in os.listdir(root) if re.match(r"^\d{4}-\d{2}-\d{2}$", d)),
        reverse=True,
    )[:3]
    files = []
    for dd in day_dirs:
        for p in glob.glob(os.path.join(root, dd, "*.log")):
            try:
                mt = os.path.getmtime(p)
                if since_ms > 0 and (mt * 1000) < (since_ms - 60000):
                    continue
                files.append((mt, p))
            except OSError:
                pass
    files.sort(key=lambda x: x[0], reverse=True)
    for _, path in files[:MAX_FILES]:
        try:
            lines = read_tail_lines(path)
        except OSError:
            continue
        models_by_req = {}
        for line in lines:
            if "Sending request:" in line:
                req = field_val(line, "requestId")
                model = field_val(line, "model")
                if req and model:
                    models_by_req[req] = model
                continue
            if "qua.end:" in line:
                has_free = ('"hy4.1-flash"' in line) or ('"hy4flash-free"' in line)
                has_paid = ('"hy4.1-flash-paid"' in line)
                has_429 = '"http_end_status_code":"429"' in line
                if has_free or has_paid or has_429:
                    jstart = line.find("{")
                    if jstart != -1:
                        try:
                            obj = json.loads(line[jstart:])
                            mid = obj.get("message_id")
                            model = obj.get("model")
                            if mid and model:
                                models_by_req[mid] = model
                            if str(obj.get("http_end_status_code")) == "200":
                                if model in FREE_MODELS:
                                    ts = parse_ts(line)
                                    if ts and ts > latest_free_ok:
                                        latest_free_ok = ts
                                elif model == PAID_MODEL:
                                    ts = parse_ts(line)
                                    if ts and ts > latest_paid_ok:
                                        latest_paid_ok = ts
                        except Exception:
                            pass
                continue
            if ("Error executing prompt:" in line or "Prompt refused:" in line) and ("429" in line or "Quota" in line or "超出频率限制" in line or "额度已用尽" in line):
                ts = parse_ts(line)
                if not ts:
                    continue
                ids = IDS_RE.search(line)
                req = ids[1] if ids else None
                sess = ids[2] if ids else None
                model = models_by_req.get(req) if req else None
                key = req or f"{ts}:{sess or os.path.basename(path)}"
                if is_rate_limit(line):
                    item = {
                        "key": key,
                        "ts": ts,
                        "model": model,
                        "req": req,
                        "session": sess,
                        "reset_at": parse_reset(line),
                    }
                    if not latest_limit or ts > latest_limit["ts"]:
                        latest_limit = item
                elif is_exhausted(line):
                    item = {
                        "key": key,
                        "ts": ts,
                        "model": model,
                        "req": req,
                        "session": sess,
                    }
                    if not latest_exhausted or ts > latest_exhausted["ts"]:
                        latest_exhausted = item

print(json.dumps({
    "now": now_ms,
    "rate_limit": latest_limit,
    "exhausted": latest_exhausted,
    "free_ok_ts": latest_free_ok,
    "paid_ok_ts": latest_paid_ok,
}, separators=(",", ":")))
]=]

function M.is_free(model_id)
    return type(model_id) == "string" and M.freeModels[model_id] == true
end

function M.is_paid(model_id)
    return model_id == M.paidModel
end

function M.target(catalog)
    if type(catalog) == "table" and type(catalog.byId) == "table" then
        if catalog.byId[M.paidModel] then return M.paidModel end
        return nil
    end
    return M.paidModel
end

function M.free_target(origin_model, catalog)
    local preferred = if M.is_free(origin_model) then origin_model else M.defaultFreeModel
    if type(catalog) == "table" and type(catalog.byId) == "table" then
        if catalog.byId[preferred] then return preferred end
        if catalog.byId[M.defaultFreeModel] then return M.defaultFreeModel end
        for id in pairs(M.freeModels) do
            if catalog.byId[id] then return id end
        end
        return nil
    end
    return preferred
end

function M.is_exhausted(text)
    if type(text) ~= "string" then return false end
    return text:find("额度已用尽", 1, true) ~= nil
        or text:find("购买加量包", 1, true) ~= nil
        or text:find("profile/usage", 1, true) ~= nil
end

function M.is_rate_limit(text)
    if type(text) ~= "string" or M.is_exhausted(text) then return false end
    if text:find("超出频率限制", 1, true) ~= nil then return true end
    local low = text:lower()
    local has_limit = low:find("frequency limit", 1, true) ~= nil or low:find("rate limit", 1, true) ~= nil
    local has_quota = low:find("429", 1, true) ~= nil or low:find("quota", 1, true) ~= nil
    local has_reset = low:find("reset", 1, true) ~= nil or text:find("重置", 1, true) ~= nil
    return has_limit and has_quota and has_reset
end

-- Howard Hinnant's civil-from-days inverse: days since 1970-01-01 UTC.
local function days_from_civil(y, m, d)
    if m <= 2 then y -= 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = if m > 2 then m - 3 else m + 9
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

function M.parse_reset(text)
    if type(text) ~= "string" then return nil end
    local y, mo, d, h, mi, s = text:match("(%d%d%d%d)%-(%d%d)%-(%d%d)%s+(%d%d):(%d%d):(%d%d)")
    if not y then return nil end
    local offset_hours = 8
    local rest = text:match("%d%d%d%d%-%d%d%-%d%d%s+%d%d:%d%d:%d%d%s*(.*)$") or ""
    local signed = rest:match("^UTC([%+%-]%d+)")
    if signed then
        offset_hours = tonumber(signed) or 8
    elseif rest:match("^Z") then
        offset_hours = 0
    end
    local days = days_from_civil(tonumber(y), tonumber(mo), tonumber(d))
    local secs = days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(s) - offset_hours * 3600
    return secs * 1000
end

function M.is_limited(state, now_ms)
    if type(state) ~= "table" or not state.limited then return false end
    local now = now_ms or (os.time() * 1000)
    if type(state.reset_at) == "number" then
        return now < state.reset_at
    end
    if type(state.detected_at) == "number" then
        return now < (state.detected_at + M.fallbackCooldownMs)
    end
    return false
end

function M.is_paid_exhausted(state, now_ms)
    if type(state) ~= "table" or not state.paid_exhausted then return false end
    local now = now_ms or (os.time() * 1000)
    if type(state.paid_until) == "number" then
        return now < state.paid_until
    end
    if type(state.paid_detected_at) == "number" then
        return now < (state.paid_detected_at + M.paidCooldownMs)
    end
    return false
end

function M.format_reset(reset_at_ms, now_ms)
    if type(reset_at_ms) ~= "number" or reset_at_ms <= 0 then return nil end
    local reset_sec = math.floor(reset_at_ms / 1000)
    local now_sec = math.floor((now_ms or (os.time() * 1000)) / 1000)
    local ok_same, same = pcall(function()
        return os.date("%Y-%m-%d", reset_sec) == os.date("%Y-%m-%d", now_sec)
    end)
    if ok_same and same then
        return os.date("%H:%M", reset_sec)
    end
    return os.date("%m-%d %H:%M", reset_sec)
end

function M.probe_args(since_ms)
    return { "-c", M.probeScript, tostring(math.max(0, math.floor(since_ms or 0))) }
end

function M.parse_probe(decode, output)
    if type(output) ~= "string" then return nil end
    local last_line = nil
    for line in output:gmatch("[^\r\n]+") do
        if line:match("^%s*{") then last_line = line end
    end
    if not last_line then return nil end
    local ok, data = pcall(decode, last_line)
    if not ok or type(data) ~= "table" then return nil end
    return data
end

-- Decide all quota transitions from a probe payload without one event masking another.
-- Returns { free_limit = ...?, paid_exhausted = ...?, recover_free = bool, recover_paid = bool }
function M.reconcile(probe, state, now_ms)
    local out = { recover_free = false, recover_paid = false }
    if type(probe) ~= "table" then return out end
    local now = now_ms or (type(probe.now) == "number" and probe.now) or (os.time() * 1000)
    local prev = if type(state) == "table" then state else {}
    local rl = if type(probe.rate_limit) == "table" then probe.rate_limit else nil
    local ex = if type(probe.exhausted) == "table" then probe.exhausted else nil
    local free_ok_ts = if type(probe.free_ok_ts) == "number" then probe.free_ok_ts else 0
    local paid_ok_ts = if type(probe.paid_ok_ts) == "number" then probe.paid_ok_ts else 0

    if rl and type(rl.key) == "string" and type(rl.ts) == "number" then
        local model_ok = rl.model == nil or M.is_free(rl.model)
        local active = if type(rl.reset_at) == "number"
            then now < rl.reset_at
            else now < (rl.ts + M.fallbackCooldownMs)
        if model_ok and active and free_ok_ts <= rl.ts and rl.key ~= prev.last_limit_key then
            out.free_limit = {
                key = rl.key,
                model = rl.model,
                ts = rl.ts,
                reset_at = rl.reset_at,
                event = rl,
            }
        end
    end

    if ex and type(ex.key) == "string" and type(ex.ts) == "number" then
        local recent = now < (ex.ts + M.exhaustedRecentMs)
        if recent and paid_ok_ts <= ex.ts and ex.key ~= prev.last_exhausted_key then
            out.paid_exhausted = {
                key = ex.key,
                model = ex.model,
                ts = ex.ts,
                event = ex,
            }
        end
    end

    if not out.free_limit and prev.limited then
        local detected_at = type(prev.detected_at) == "number" and prev.detected_at or 0
        if free_ok_ts > detected_at or not M.is_limited(prev, now) then
            out.recover_free = true
        end
    end

    if not out.paid_exhausted and prev.paid_exhausted then
        local detected_at = type(prev.paid_detected_at) == "number" and prev.paid_detected_at or 0
        if paid_ok_ts > detected_at or not M.is_paid_exhausted(prev, now) then
            out.recover_paid = true
        end
    end

    return out
end

-- Legacy single-decision helper kept for compatibility with simpler callers.
function M.decide(probe, state, now_ms)
    local r = M.reconcile(probe, state, now_ms)
    if r.free_limit then
        return {
            action = "limit",
            key = r.free_limit.key,
            model = r.free_limit.model,
            ts = r.free_limit.ts,
            reset_at = r.free_limit.reset_at,
            event = r.free_limit.event,
        }
    end
    if r.paid_exhausted then
        return {
            action = "exhausted",
            key = r.paid_exhausted.key,
            model = r.paid_exhausted.model,
            ts = r.paid_exhausted.ts,
            event = r.paid_exhausted.event,
        }
    end
    if r.recover_free then
        return { action = "recover" }
    end
    return { action = "none" }
end

function M.should_switch_model(model_id, catalog, enabled)
    if not enabled then return false end
    if not M.is_free(model_id) then return false end
    return M.target(catalog) ~= nil
end

return M
