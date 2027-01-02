const Listeners = require("@s/core/listeners")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State
const Remotes = require("@s/remotes")
const BuildTitle = require("@s/build_title")
const ServerTime = require("@s/utils/server_time")
const Services = require("@s/services")
const RunService = Services.RunService
const Player = Services.LocalPlayer

const MAX_ENTRIES = 250

type DebugEntry = {
	Clock: number,
	Wall: string,
	Cat: string,
	Msg: string,
}

const ring: { DebugEntry? } = {}
local head = 0
local count = 0
local session_start = os.clock()
local smoothed_fps = 60

Listeners.Add(
	"debug_log_fps",
	RunService.Heartbeat:Connect(function(dt: number)
		if dt > 0.0001 and dt < 2 then
			const inst = 1 / dt
			smoothed_fps = smoothed_fps * 0.92 + inst * 0.08
		end
	end)
)

const function Record(category: string, msg: string)
	head = (head % MAX_ENTRIES) + 1
	if count < MAX_ENTRIES then
		count += 1
	end

	const slot = ring[head]
	if slot then
		slot.Clock = os.clock()
		slot.Wall = tostring(os.date("%X"))
		slot.Cat = category
		slot.Msg = msg
	else
		ring[head] = {
			Clock = os.clock(),
			Wall = tostring(os.date("%X")),
			Cat = category,
			Msg = msg,
		}
	end
end

const function GetEntries(): { string }
	const out: { string } = {}
	const start_idx = if count < MAX_ENTRIES then 1 else (head % MAX_ENTRIES) + 1

	for i = 0, count - 1 do
		const idx = ((start_idx - 1 + i) % MAX_ENTRIES) + 1
		const e = ring[idx]
		if e then
			const rel = e.Clock - session_start
			table.insert(out, `[{e.Wall}] [+{string.format("%.1f", rel)}s] [{e.Cat}] {e.Msg}`)
		end
	end

	return out
end

const function format_pos(pos: Vector3?): string
	if not pos then
		return "nil"
	end
	return string.format("(%.1f, %.1f, %.1f)", pos.X, pos.Y, pos.Z)
end

const function BuildDump(): string
	const lines: { string } = {}
	const now_clock = os.clock()
	const uptime = now_clock - session_start

	const title = if type(BuildTitle) == "string" then BuildTitle else "Atlas"

	const ok_ping, raw_ping = pcall(function()
		return Player:GetNetworkPing()
	end)
	const ping_ms = if ok_ping and type(raw_ping) == "number" then math.floor(raw_ping * 1000 + 0.5) else -1

	const t1 = State.Task1
	const t2 = State.Task2
	const root = State.Root
	const hum = State.Humanoid
	const data = Remotes.Cache()

	local boost_summary = "none"
	const target_field = StateConfig.field
	if type(target_field) == "string" and target_field ~= "" then
		const tile = Remotes.GetBuffTile(`{target_field} Boost`)
		if tile and type(tile.TimerStart) == "number" and type(tile.TimerDur) == "number" then
			const rem = math.max(0, math.floor(tile.TimerDur - (ServerTime.Now() - tile.TimerStart)))
			boost_summary = `{target_field} x{tile.Combo or 0} ({rem}s left)`
		end
	end

	local shrine_summary = "ready"
	const shrine_ts = if data and data.SystemTimes then data.SystemTimes.WindShrine else nil
	if type(shrine_ts) == "number" and shrine_ts > 0 then
		const rem = math.max(0, math.floor(3600 - (ServerTime.Now() - shrine_ts)))
		shrine_summary = if rem > 0 then `{rem}s left` else "ready"
	end

	local rbc_summary = "inactive"
	const rc = if data then data.RoboChallenges else nil
	const ch = if rc then rc.ActiveChallenge else nil
	if ch then
		const cogs = if data and data.Eggs then data.Eggs.Cog else nil
		rbc_summary = `round={tostring(ch.Round)} state={tostring(ch.RoundState)} cogs={tostring(cogs)}`
	end

	table.insert(lines, `=== {title} Debug Dump ({os.date("%Y-%m-%d %X")}) ===`)
	table.insert(
		lines,
		string.format(
			"Uptime: %.1fs | FPS: %.1f | Ping: %dms | ClockOffset: %+.2fs | LuauMem: %dKB",
			uptime,
			smoothed_fps,
			ping_ms,
			ServerTime.Offset(),
			math.floor(gcinfo())
		)
	)
	table.insert(
		lines,
		`State: Active={tostring(State.Active)} Autofarm={tostring(StateConfig.autofarm)} Frozen={tostring(
			Remotes.IsPlayerFrozen()
		)} HP={if hum then math.floor(hum.Health) else -1}`
	)
	table.insert(
		lines,
		`Tasks: Task1={if t1 then t1.Name else "nil"} Task2={if t2 then t2.Name else "nil"} Status={tostring(
			State.Status
		)} Cancelled={tostring(State.Context.Cancelled)} Cancelled2={tostring(State.Context.Cancelled2)}`
	)
	table.insert(
		lines,
		`Field: Selected={tostring(target_field)} Current={tostring(State.FieldName)} Pos={format_pos(
			if root then root.Position else nil
		)}`
	)
	table.insert(
		lines,
		`Boosters: Smart={tostring(StateConfig.boosters_smart)} Legacy={tostring(StateConfig.boosters_enabled)} TargetBoost={boost_summary}`
	)
	table.insert(lines, `WindShrine: Enabled={tostring(StateConfig.windshrine)} Cooldown={shrine_summary}`)
	table.insert(lines, `RBC: {rbc_summary}`)

	const console = State.Console
	if console then
		const recent_console = console.GetLines(30)
		if #recent_console > 0 then
			table.insert(lines, "")
			table.insert(lines, `--- Console ({#recent_console} lines) ---`)
			for _, line in recent_console do
				table.insert(lines, line)
			end
		end
	end

	const entries = GetEntries()
	table.insert(lines, "")
	table.insert(lines, `--- Debug Ring Buffer ({#entries}/{MAX_ENTRIES} events) ---`)
	for _, entry in entries do
		table.insert(lines, entry)
	end

	return table.concat(lines, "\n")
end

const function CopyDump()
	const notify = assert(State.Notify)
	const dump = BuildDump()
	const ok, err = pcall(setclipboard, dump)
	if ok then
		notify("Console", `Debug dump copied ({count} events)`, { Type = "success" })
	else
		notify("Console", `Debug dump copy failed: {err}`, { Type = "error" })
	end
end

return {
	Record = Record,
	GetEntries = GetEntries,
	BuildDump = BuildDump,
	CopyDump = CopyDump,
}
