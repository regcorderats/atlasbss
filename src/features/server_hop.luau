const Config = require("@s/core/config")
const StateConfig = Config.State
const State = require("@s/state")
const Listeners = require("@s/core/listeners")

const Services = require("@s/services")
const HttpService = Services.HttpService
const TeleportService = Services.TeleportService :: any
const Player = Services.LocalPlayer

const HISTORY_FILE = "atlas/_server_hop_history.json"
const HISTORY_TTL = 1800 -- 30 minutes
const MAX_HISTORY = 25
const MAX_PAGES = 3
const MAX_RETRIES = 4
const RELOAD_SCRIPT =
	`loadstring(game:HttpGet("https://github.com/regcorderats/atlasbss/releases/latest/download/script.lua?t=" .. os.time()))()`

type ServerInfo = {
	id: string,
	playing: number,
	maxPlayers: number,
	ping: number?,
	fps: number?,
}

local hopping = false
local queued_reload = false
local memory_history: { [string]: number } = {}

const function notify(title: string, message: string, kind: ("info" | "warn" | "error")?)
	const fn = State.Notify
	if fn then
		fn(title, message, if kind then { Type = kind } else nil)
	end
end

const function load_history(): { [string]: number }
	const now = os.time()
	const result: { [string]: number } = {}

	for id, ts in memory_history do
		if now - ts < HISTORY_TTL then
			result[id] = ts
		end
	end

	if isfile(HISTORY_FILE) then
		const ok, raw = pcall(readfile, HISTORY_FILE)
		if ok and type(raw) == "string" and #raw > 0 then
			const dec_ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
			if dec_ok and type(decoded) == "table" then
				for id, ts in decoded do
					if type(id) == "string" and type(ts) == "number" and now - ts < HISTORY_TTL then
						result[id] = math.max(result[id] or 0, ts)
					end
				end
			end
		end
	end

	return result
end

const function save_history(history: { [string]: number })
	type HistoryEntry = { id: string, ts: number }
	const entries: { HistoryEntry } = {}
	for id, ts in history do
		table.insert(entries, { id = id, ts = ts })
	end

	table.sort(entries, function(a: HistoryEntry, b: HistoryEntry)
		return a.ts > b.ts
	end)

	const trimmed: { [string]: number } = {}
	for i = 1, math.min(#entries, MAX_HISTORY) do
		const e = entries[i]
		trimmed[e.id] = e.ts
	end

	memory_history = trimmed

	if not isfolder("atlas") then
		pcall(makefolder, "atlas")
	end

	const ok, encoded = pcall(HttpService.JSONEncode, HttpService, trimmed)
	if ok and type(encoded) == "string" then
		pcall(writefile, HISTORY_FILE, encoded)
	end
end

const function ClearHistory()
	memory_history = {}
	if isfile(HISTORY_FILE) then
		pcall(delfile, HISTORY_FILE)
	end

	const console = State.Console
	if console then
		console.Log("Server Hop history cleared")
	end
	notify("Server Hop", "Cleared visited server history.", "info")
end

const function get_friend_servers(): { [string]: boolean }
	const blocked: { [string]: boolean } = {}
	const ok, friends = pcall(function()
		return (Player :: any):GetFriendsOnline(200)
	end)

	if ok and type(friends) == "table" then
		for _, friend in friends do
			if type(friend) == "table" and friend.PlaceId == game.PlaceId and type(friend.GameId) == "string" then
				blocked[friend.GameId] = true
			end
		end
	end

	return blocked
end

const function http_get_json(url: string): (any?, string?)
	const req_fn = request or http_request
	local last_err: string? = nil

	if req_fn then
		const ok, res = pcall(req_fn, {
			Url = url,
			Method = "GET",
			Headers = {
				Accept = "application/json",
			},
		})

		if ok and type(res) == "table" then
			if res.StatusCode == 200 and type(res.Body) == "string" then
				const dec_ok, decoded = pcall(HttpService.JSONDecode, HttpService, res.Body)
				if dec_ok and type(decoded) == "table" then
					return decoded, nil
				end
				last_err = "Invalid JSON response"
			elseif res.StatusCode == 429 then
				last_err = "Rate limited (HTTP 429)"
			else
				last_err = `HTTP {res.StatusCode or "?"}`
			end
		else
			last_err = tostring(res)
		end
	end

	-- Fallback to game:HttpGet in case executor routes request() differently on VNG
	const ok_get, body = pcall(game.HttpGet, game, url)
	if ok_get and type(body) == "string" and #body > 0 then
		const dec_ok, decoded = pcall(HttpService.JSONDecode, HttpService, body)
		if dec_ok and type(decoded) == "table" then
			return decoded, nil
		end
		last_err = "Invalid JSON from HttpGet"
	elseif not last_err then
		last_err = tostring(body)
	end

	return nil, last_err or "HTTP request failed"
end

const function fetch_servers(
	sort_order: "Asc" | "Desc",
	excluded: { [string]: boolean },
	max_players: number
): ({ ServerInfo }, string?)
	const servers: { ServerInfo } = {}
	const seen: { [string]: boolean } = {}
	local cursor: string? = nil
	local last_err: string? = nil
	local good_low_count = 0

	for page = 1, MAX_PAGES do
		local url =
			`https://games.roblox.com/v1/games/{game.PlaceId}/servers/Public?sortOrder={sort_order}&limit=100&excludeFullGames=true`
		if cursor and #cursor > 0 then
			url ..= `&cursor={HttpService:UrlEncode(cursor)}`
		end

		const payload, err = http_get_json(url)
		if not payload then
			last_err = err
			break
		end

		const list = payload.data
		if type(list) == "table" then
			for _, item in list do
				if type(item) ~= "table" or type(item.id) ~= "string" then
					continue
				end

				const id = item.id
				const playing = if type(item.playing) == "number" then item.playing else 0
				const max_p = if type(item.maxPlayers) == "number" then item.maxPlayers else 6

				if seen[id] or excluded[id] or playing <= 0 or playing >= max_p then
					continue
				end

				seen[id] = true
				const info: ServerInfo = {
					id = id,
					playing = playing,
					maxPlayers = max_p,
					ping = if type(item.ping) == "number" then item.ping else nil,
					fps = if type(item.fps) == "number" then item.fps else nil,
				}
				table.insert(servers, info)

				if playing <= max_players and (info.fps == nil or info.fps >= 55) then
					good_low_count += 1
				end
			end
		end

		const next_cursor = payload.nextPageCursor
		if type(next_cursor) ~= "string" or #next_cursor == 0 or good_low_count >= 12 then
			break
		end

		cursor = next_cursor
		if page < MAX_PAGES then
			task.wait(0.35)
		end
	end

	return servers, last_err
end

const function score_server(s: ServerInfo, mode: string, max_players: number): number
	const fps = s.fps or 58
	const ping = s.ping or 150
	const over_limit = math.max(0, s.playing - max_players)

	if mode == "Lowest Ping" then
		local score = -ping - over_limit * 65
		if fps < 54 then
			score -= (54 - fps) * 8
		end
		score -= s.playing * 8
		return score
	end

	-- Default: "Low Players & Smooth" (best for BSS: fewest bees + highest server FPS + low ping)
	local score = 0
	score -= over_limit * 160
	score -= s.playing * 22
	score += math.min(fps, 60) * 3.5
	if fps < 55 then
		score -= (55 - fps) * 10
	end
	score -= math.min(ping, 500) * 0.35
	return score
end

const function rank_servers(servers: { ServerInfo }, mode: string, max_players: number): { ServerInfo }
	if mode == "Random Public" then
		const preferred: { ServerInfo } = {}
		const rest: { ServerInfo } = {}
		for _, s in servers do
			if s.playing <= max_players then
				table.insert(preferred, s)
			else
				table.insert(rest, s)
			end
		end

		const function shuffle(t: { ServerInfo })
			for i = #t, 2, -1 do
				const j = math.random(1, i)
				t[i], t[j] = t[j], t[i]
			end
		end

		shuffle(preferred)
		shuffle(rest)
		for _, s in rest do
			table.insert(preferred, s)
		end
		return preferred
	end

	table.sort(servers, function(a, b)
		return score_server(a, mode, max_players) > score_server(b, mode, max_players)
	end)

	return servers
end

const function format_server(s: ServerInfo): string
	const fps_str = if s.fps then string.format("%.1f FPS", s.fps) else "? FPS"
	const ping_str = if s.ping then `{math.floor(s.ping)}ms` else "?ms"
	return `{s.playing}/{s.maxPlayers} players, {fps_str}, {ping_str}`
end

const function queue_atlas_reload()
	if not StateConfig.server_hop_auto_exec or queued_reload then
		return
	end

	const qot = queue_on_teleport or queueonteleport
	if qot then
		const ok = pcall(qot, RELOAD_SCRIPT)
		if ok then
			queued_reload = true
		end
	end
end

const function Hop()
	if hopping then
		notify("Server Hop", "A server hop is already in progress.", "warn")
		return
	end
	hopping = true

	task.spawn(function()
		const console = State.Console
		const mode = StateConfig.server_hop_mode
		const max_players = StateConfig.server_hop_max_players

		Config.SaveConfig(true)

		if console then
			console.Log(`Server Hop: searching ({mode}, max {max_players} players)...`)
		end
		notify("Server Hop", `Searching public servers ({mode})...`, "info")

		const history = load_history()
		const now = os.time()
		if type(game.JobId) == "string" and #game.JobId > 0 then
			history[game.JobId] = now
		end

		const excluded: { [string]: boolean } = {}
		for id in history do
			excluded[id] = true
		end

		const friend_servers = get_friend_servers()
		local friend_count = 0
		for id in friend_servers do
			excluded[id] = true
			friend_count += 1
		end

		if console and friend_count > 0 then
			console.Log(`Server Hop: excluding {friend_count} friend server(s)`)
		end

		local servers, err = fetch_servers("Asc", excluded, max_players)
		if #servers == 0 then
			const desc_servers, desc_err = fetch_servers("Desc", excluded, max_players)
			if #desc_servers > 0 then
				servers = desc_servers
			elseif not err then
				err = desc_err
			end
		end

		if #servers == 0 then
			hopping = false
			const reason: string = if err then err else "No eligible public servers found (try clearing hop history)"
			if console then
				console.Warn(`Server Hop failed: {reason}`)
			end
			notify("Server Hop Failed", reason, "error")
			return
		end

		const ranked = rank_servers(servers, mode, max_players)
		queue_atlas_reload()

		local attempt = 0
		local try_next: () -> ()

		Listeners.Add(
			"server_hop_failed",
			TeleportService.TeleportInitFailed:Connect(
				function(failed_player: Player, result: Enum.TeleportResult, msg: string)
					if failed_player ~= Player or not hopping then
						return
					end

					if console then
						console.Warn(`Server Hop rejected ({result.Name}): {msg}`)
					end

					if attempt < MAX_RETRIES and attempt < #ranked then
						task.delay(1.5, function()
							if hopping then
								try_next()
							end
						end)
					else
						Listeners.Disconnect("server_hop_failed")
						hopping = false
						notify("Server Hop Failed", `Teleport failed ({result.Name}): {msg}`, "error")
					end
				end
			)
		)

		try_next = function()
			attempt += 1
			const target = ranked[attempt]
			if not target then
				Listeners.Disconnect("server_hop_failed")
				hopping = false
				notify("Server Hop Failed", "Ran out of candidate servers to try.", "error")
				return
			end

			history[target.id] = os.time()
			save_history(history)

			const summary = format_server(target)
			if console then
				console.Log(`Server Hop [{attempt}/{math.min(MAX_RETRIES, #ranked)}]: {summary} ({target.id})`)
			end
			notify("Server Hop", `Joining server ({summary})...`, "info")

			pcall(TeleportService.TeleportCancel, TeleportService)
			const tp_ok, tp_err =
				pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, target.id, Player)

			if not tp_ok then
				if console then
					console.Warn(`TeleportToPlaceInstance error: {tp_err}`)
				end

				if attempt < MAX_RETRIES and attempt < #ranked then
					task.delay(1.5, function()
						if hopping then
							try_next()
						end
					end)
				else
					Listeners.Disconnect("server_hop_failed")
					hopping = false
					notify("Server Hop Failed", tostring(tp_err), "error")
				end
			end
		end

		try_next()
	end)
end

return {
	Hop = Hop,
	ClearHistory = ClearHistory,
}
