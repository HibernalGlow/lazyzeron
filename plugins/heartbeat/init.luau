local zeron = require("./zeron")("heartbeat")
local IconButton = require("@ds/icon_button").IconButton
local Button = require("@ds/button")
local Text = require("@ds/text")

local last_run = zeron.store("last_run", 0)
local busy = false

local function interval_minutes(): number
	local value = zeron.setting("interval_minutes"):get()
	if type(value) ~= "number" then
		return 60
	end
	return math.clamp(value, 15, 360)
end

local function check_in(): boolean
	if busy then
		return false
	end
	busy = true
	local session = zeron.context("session")
	local project = if type(session) == "table" then session.project else nil
	local selected_harness = zeron.setting("harness"):get()
	local harness = if type(selected_harness) == "string" and selected_harness ~= "default" then selected_harness else nil
	local model = if harness == "acp.codebuddy-code" then "hy4.1-flash" else nil
	local prompt = table.concat({
		"Scheduled heartbeat check-in.",
		"Read HEARTBEAT.md at the project root and follow its instructions.",
		"If the file is absent or has no actionable items, reply exactly HEARTBEAT_OK and stop.",
		"For this check-in, do not edit files, run destructive commands, or contact anyone outside this chat.",
		"If there is useful work, report the finding briefly and ask before taking consequential action.",
	}, "\n")
	local ok, task = pcall(function()
		return zeron.new_chat({ prompt = prompt, project = project, harness = harness, model = model })
	end)
	if not ok or task == nil then
		busy = false
		zeron.set_status("enabled", { badge = "!", tone = "warning", text = "Heartbeat could not start a check-in" })
		return false
	end
	last_run:set(os.time())
	task:after(function()
		busy = false
		zeron.set_status("enabled", { badge = "♥", tone = "positive", text = "Heartbeat check-in started" })
	end, function(why: any)
		busy = false
		zeron.set_status("enabled", { badge = "!", tone = "warning", text = "Heartbeat check-in failed: " .. tostring(why) })
	end)
	return true
end

zeron.command {
	id = "check_now",
	title = "Run heartbeat check-in now",
	run = function()
		if check_in() then
			zeron.toast("Heartbeat check-in started")
		else
			zeron.toast("Heartbeat could not start a check-in")
		end
	end,
}

zeron.place {
	at = "#sidebar-actions",
	after = function(): Node
		return IconButton {
			icon = "heart-pulse",
			label = "Run heartbeat check-in",
			tone = "quiet",
		disabled = function(): boolean
				return busy
			end,
			on_click = function()
				if check_in() then
					zeron.toast("Heartbeat check-in started")
				else
					zeron.toast("Heartbeat could not start a check-in")
				end
			end,
		}
	end,
}

zeron.place {
	at = "#composer-toolbar",
	after = function(): Node
		return IconButton {
			icon = "heart-pulse",
			label = "Run heartbeat check-in",
			size = "sm",
			tone = "quiet",
			disabled = function(): boolean
				return busy
			end,
			on_click = function()
				if check_in() then
					zeron.toast("Heartbeat check-in started")
				else
					zeron.toast("Heartbeat could not start a check-in")
				end
			end,
		}
	end,
}

zeron.page {
	id = "heartbeat",
	title = "Heartbeat",
	icon = "heart-pulse",
	build = function(): Node
		return ui.column {
			w_full = true,
			gap = "$space.3",
			px = "$space.4",
			py = "$space.4",
			Text { "Heartbeat", style = "title", heading = 1 },
			Text { "Run a one-off check-in or enable scheduled checks in Settings → Plugins → Heartbeat.", style = "body", tone = "secondary" },
			Button {
				"Run check-in now",
				icon = "heart-pulse",
				busy = function(): boolean
					return busy
				end,
				on_click = function()
					if check_in() then
						zeron.toast("Heartbeat check-in started")
					else
						zeron.toast("Heartbeat could not start a check-in")
					end
				end,
			},
		}
	end,
}

local function update_status()
	if zeron.setting("schedule"):get() ~= true then
		zeron.set_status("schedule", { badge = "off", tone = "muted", text = "Heartbeat schedule is off" })
	else
		zeron.set_status("schedule", { badge = "♥", tone = "positive", text = "Heartbeat schedule is on" })
	end
end

update_status()
zeron.on_setting(function(id: string)
	if id == "schedule" or id == "interval_minutes" or id == "harness" then
		update_status()
	end
end)

zeron.every(30, function()
	if zeron.setting("schedule"):get() ~= true or busy then
		return
	end
	local previous = last_run:get() or 0
	if os.time() - previous >= interval_minutes() * 60 then
		check_in()
	end
end)
