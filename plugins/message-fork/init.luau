local zeron = require("./zeron")("message-fork")
local IconButton = require("@ds/icon_button").IconButton
local PanelRow = require("@ds/panel_home").Row

local MAX_CONTEXT = 480000
local busy = false
local roles = { user = "User", assistant = "Assistant" }

-- During generation the active text block is updated separately from chat.messages.
local function visible_text(item: any, live: any): string
	local text = item.text or ""
	if not item.streaming or not live or live.id ~= item.id then return text end
	local tail = live.part_text or live.text
	if type(tail) ~= "string" or tail == "" then return text end
	if not live.part then return tail end
	local parts = {}
	local replaced = false
	for _, block in item.blocks or {} do
		if block.kind == "text" then
			local active = block.id == live.part
			table.insert(parts, if active then tail else block.text or "")
			replaced = replaced or active
		end
	end
	if replaced then return table.concat(parts, "\n\n") end
	if text == "" or text == tail then return tail end
	if string.sub(text, -#tail) == tail then return text end
	return text .. "\n\n" .. tail
end

local function markdown_through(selected: string?): string?
	local chunks = {}
	local live = ui.shared("chat.draft", {} :: any):get()
	local boundary = nil
	local partial = false
	for _, item in ui.shared("chat.messages", {}):get() do
		local label = roles[item.role]
		if label then
			local text = visible_text(item, live)
			if text ~= "" then
				table.insert(chunks, "## " .. label .. "\n\n" .. text)
				boundary = item.id
				partial = item.streaming == true
			end
		end
		if item.id == selected then break end
	end
	if not boundary or (selected and boundary ~= selected) then return nil end

	local body = table.concat(chunks, "\n\n")
	body = body:gsub("\r\n?", "\n"):gsub("%z", "�")
	local header = zeron.s("fork.markdown", { id = boundary })
	if partial then header ..= "\n\n" .. zeron.s("fork.partial") end
	if #body > MAX_CONTEXT then
		local start = #body - MAX_CONTEXT + 1
		while start <= #body and bit32.band(string.byte(body, start), 192) == 128 do
			start += 1
		end
		body = zeron.s("fork.clipped") .. "\n\n" .. string.sub(body, start)
	end
	return header .. "\n\n" .. body .. "\n"
end

local function fail(step: string, reason: any)
	busy = false
	if type(reason) == "table" then
		reason = reason.message or reason.reason or reason.status
	end
	local detail = tostring(reason or zeron.s("fork.unexpected"))
	print("message-fork " .. step .. " " .. detail)
	zeron.toast(zeron.s("fork.failed", { step = zeron.s("fork." .. step), reason = detail }))
end

local function stop(key: string)
	busy = false
	zeron.toast(zeron.s("fork." .. key))
end

local page = ui.shared("zeron.page_session", nil :: string?)
local owner = ui.shared("chat.composer.here", "")
local drafts = ui.shared("chat.composer.drafts", {} :: { [string]: any })

local function occupied(): boolean
	local draft = drafts:peek()[""]
	return draft ~= nil and ((draft.text or "") ~= "" or #(draft.cargo or {}) > 0
		or #(draft.atoms or {}) > 0 or next(draft.quotes or {}) ~= nil)
end

-- Use the same command as Cmd/Ctrl+N. It also focuses the composer.
-- Some templates only expose SDK navigation.
local route = ui.shared("zeron.route", {} :: any)
local commands = ui.shared("app.menu_commands", {} :: { any })
local cargo = ui.shared("chat.composer.cargo", {} :: { any })

local function new_chat(): boolean
	for _, command in commands:peek() do
		if command.id == "shell.new_chat" then
			local ok, result = pcall(ui.invoke, "app.run_menu_command", command.id)
			if ok and result ~= false then return true end
			break
		end
	end
	zeron.open("home")
	return false
end

local function navigate(source: string, file: any)
	local native = new_chat()
	local function matches(items: any): boolean
		local item = items and items[1]
		return item ~= nil and item.id == file.id and item.path == file.path
	end
	local function check(final: boolean)
		local name = route:peek().name
		if name == "home" and owner:peek() == "" then
			if matches(cargo:peek()) then zeron.toast(zeron.s("fork.ready")) end
			return
		end
		local pending = drafts:peek()[""]
		if not pending or not matches(pending.cargo) or owner:peek() ~= source then return end
		local at_source = name == "session" and page:peek() == source
		if not at_source and name ~= "home" then return end
		if final then return zeron.toast(zeron.s("fork.saved")) end
		-- Fall back only if the menu command did nothing and our draft is still waiting.
		if native and at_source then zeron.open("home") end
		ui.after(1200, function() check(true) end)
	end
	ui.after(450, function() check(false) end)
end

-- ChatShared.show("") loads the regular New Chat draft when navigation completes.
-- Stage it first so a slow transition cannot attach to the source or time out.
local function open_draft(session: any, tag: string, path: string)
	if page:peek() ~= session.id or owner:peek() ~= session.id then return stop("changed") end
	if occupied() then return stop("occupied") end
	local all = table.clone(drafts:peek())
	local draft = table.clone(all[""] or { atoms = {}, quotes = {} })
	local file = {
		id = "context-" .. tag, kind = "file", name = "context.md", mention = 1,
		path = session.cwd:gsub("[/\\]+$", "") .. "/" .. path, on_host = true,
	}
	draft.text = zeron.s("fork.prompt")
	draft.cargo = { file }
	all[""] = draft
	drafts:set(all)
	local saved = drafts:peek()[""]
	if not saved or saved.text ~= draft.text or not saved.cargo or not saved.cargo[1]
		or saved.cargo[1].path ~= file.path then return fail("attach", nil) end
	navigate(session.id, file)
	busy = false
end

local function prepare(session: any, markdown: string)
	if occupied() then return stop("occupied") end
	local root = session.cwd
	if type(root) ~= "string" or root == "" then return fail("workspace", "cwd") end
	local target = { chat = session.id, device = session.device, root = root }
	local tag = string.format("%06x%06x", math.random(0, 16777215), math.random(0, 16777215))
	local path = ".zeron-message-forks-" .. tag .. ".md"
	local step = "workspace"
	local function request(stage: string, action: string, args: any, accept: (any) -> boolean): any
		step = stage
		args.target = target
		local result = ui.call("files." .. action, args):await()
		if type(result) ~= "table" or not accept(result) then
			fail(stage, result)
			return nil
		end
		return result
	end

	local ok, err = pcall(function()
		local folder = request("workspace", "list", { dir = "" }, function(v)
			return type(v.checkout) == "string" and v.checkout ~= ""
		end)
		if not folder then return end
		local checkout = folder.checkout
		if page:peek() ~= session.id or owner:peek() ~= session.id then return stop("changed") end
		if not request("create", "create", { path = path, dir = false, checkout = checkout }, function(v)
			return v.status == "applied"
		end) then return end

		-- Empty content has a real hash. Never overwrite a file that has since changed.
		local empty = request("read", "read", { path = path }, function(v)
			return v.checkout == checkout and v.size == 0 and type(v.hash) == "string" and v.hash ~= ""
		end)
		if not empty then return end
		local saved = request("write", "write", {
			path = path, checkout = checkout, hash = empty.hash, text = markdown,
		}, function(v)
			return v.status == "written" and v.size == #markdown
		end)
		if not saved then return end
		if not request("verify", "read", { path = path }, function(v)
			return v.checkout == checkout and v.hash == saved.hash and v.text == markdown
		end) then return end

		step = "open"
		open_draft(session, tag, path)
	end)
	if not ok then fail(step, err) end
end

local function fork_from(session_id: string?, selected: string?)
	if busy then return zeron.toast(zeron.s("fork.busy")) end
	if not session_id then return stop("no_chat") end
	busy = true
	local function capture(left: number)
		local source = ui.shared("chat.session", nil :: any):get()
		if page:get() == session_id and owner:get() == session_id and source and source.id == session_id then
			local markdown = markdown_through(selected)
			if markdown then
				ui.task(function() prepare(source, markdown) end)
				return
			end
			if selected then return stop("message_unavailable") end
		end
		if left <= 0 then return stop("loading") end
		ui.after(50, function() capture(left - 1) end)
	end
	if page:get() ~= session_id then
		zeron.open { session = session_id }
	end
	capture(100)
end

local function current()
	local id = page:get()
	if not id and route:peek().name == "home" and owner:peek() ~= "" and occupied() then
		new_chat()
		return
	end
	fork_from(id, nil)
end

local function message_button(): Node
	local message = zeron.need("message")
	local session = zeron.need("session")
	return IconButton {
		icon = "git-branch",
		label = zeron.t("fork.button"),
		tooltip = zeron.t("fork.button"),
		size = "sm",
		tone = "quiet",
		mt = "$space.1",
		on_click = function() fork_from(session.id, message.id) end,
	}
end

zeron.place { at = ".message-actions", after = message_button }

zeron.menu {
	kind = "session", id = "continue-here", label = zeron.s("fork.current"),
	run = function(context) fork_from(context.id, nil) end,
}

zeron.place {
	at = "#panel-open-fork",
	after = function()
		return PanelRow {
			icon = "chat-add", label = zeron.t("fork.current"),
			tooltip = zeron.s("fork.hint"), on_click = current,
		}
	end,
}

zeron.command { id = "continue-here", title = zeron.s("fork.current"), menu = "File", run = current }
