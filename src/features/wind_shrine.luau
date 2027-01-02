const Types = require("@s/types")
const StateConfig = require("@s/core/config").State

const State = require("@s/state")
const Context = State.Context

const Remotes = require("@s/remotes")
const SecureCall = require("@s/remotes/secure_call")
const ServerTime = require("@s/utils/server_time")
const DebugLog = require("@s/utils/debug_log")
const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile
const FormatNum = require("@s/utils/format").FormatNum

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const WindShrineGuiModule = ReplicatedStorage.Gui.WindShrineGui
const ScreenGui = Player.PlayerGui.ScreenGui

const DEFAULT_COOLDOWN = 3600
const COOLDOWN_BUFFER = 2
const DONATE_INVOKE_TIMEOUT = 10
const REFRESH_STAT_TIMEOUT = 4

export type DonateOutcome = "donated" | "cooldown" | "failed"

local local_donate_clock: number? = nil
local server_ready_clock: number? = nil
local consecutive_timeouts = 0

const function get_shrine_cooldown(): number
	const val = ReplicatedStorage:FindFirstChild("WindShrineCooldown")
	if val and val:IsA("NumberValue") and val.Value > 0 then
		return val.Value
	end
	return DEFAULT_COOLDOWN
end

const function normalize(name: string): string
	return (string.gsub(string.lower(name), "%s", ""))
end

const function FindItem(): (string?, string?)
	const wanted = normalize(StateConfig.windshrine_item)

	for name, item in Remotes.EggTypes do
		if
			item.DonatableToWindShrine
			and (
				normalize(name) == wanted
				or normalize(item.DisplayName) == wanted
				or normalize(item.PluralDisplayName) == wanted
			)
		then
			return name, item.DisplayName
		end
	end

	return nil, nil
end

-- Parses BSS TimeString outputs ("0:3:12", "1:00:00", "45s") and human forms ("3m 12s", "1h 2m 5s")
const function parse_cooldown_seconds(text: string): number?
	const h_str, m_str, s_str = string.match(text, "(%d+):(%d+):(%d+)")
	if h_str and m_str and s_str then
		const h, m, s = tonumber(h_str), tonumber(m_str), tonumber(s_str)
		if h and m and s then
			return h * 3600 + m * 60 + s
		end
	end

	const m2_str, s2_str = string.match(text, "(%d+):(%d+)")
	if m2_str and s2_str then
		const m2, s2 = tonumber(m2_str), tonumber(s2_str)
		if m2 and s2 then
			return m2 * 60 + s2
		end
	end

	const d = tonumber(string.match(text, "(%d+)%s*d") or "") or 0
	const h = tonumber(string.match(text, "(%d+)%s*h") or "") or 0
	const m = tonumber(string.match(text, "(%d+)%s*m") or "") or 0
	const s = tonumber(string.match(text, "(%d+)%s*s") or "") or 0
	const total = d * 86400 + h * 3600 + m * 60 + s
	return if total > 0 then total else nil
end

const function flatten_response(res: unknown): string
	if type(res) == "string" then
		return res
	end
	if type(res) == "table" then
		const parts: { string } = {}
		for _, v in res :: { unknown } do
			if type(v) == "string" then
				table.insert(parts, v)
			end
		end
		return table.concat(parts, " ")
	end
	return ""
end

const function close_shrine_gui()
	const gui = ScreenGui:FindFirstChild("WindShrineGui")
	if not gui or not gui:IsA("GuiObject") or not gui.Visible then
		return
	end

	const box = gui:FindFirstChild("Box")
	const cancel_btn = if box then box:FindFirstChild("CancelButton") else nil
	if cancel_btn and cancel_btn:IsA("GuiButton") then
		for _, conn in getconnections(cancel_btn.MouseButton1Click) do
			const fn = conn.Function
			if fn then
				pcall(SecureCall, fn, WindShrineGuiModule)
			end
		end
	end

	if gui.Visible then
		gui.Visible = false
	end
end

const function refresh_system_times_bounded(timeout: number): boolean
	local done = false
	local ok = false

	task.spawn(function()
		const refreshed = Remotes.RefreshStat("SystemTimes")
		ok = refreshed
		done = true
	end)

	WaitWhile(function()
		return not done and not Context.Cancelled and State.Humanoid.Health > 0
	end, timeout)

	return done and ok
end

const function time_left(data: Types.ClientStatCache): number
	const now_clock = os.clock()
	const shrine_cd = get_shrine_cooldown()
	local remaining = 0

	if local_donate_clock then
		remaining = math.max(remaining, shrine_cd + COOLDOWN_BUFFER - (now_clock - local_donate_clock))
	end

	if server_ready_clock then
		const server_rem = server_ready_clock - now_clock
		if server_rem > 0 then
			remaining = math.max(remaining, server_rem)
		else
			server_ready_clock = nil
		end
	end

	const last = data.SystemTimes and data.SystemTimes.WindShrine
	if type(last) == "number" and last > 0 then
		const cache_rem = shrine_cd + COOLDOWN_BUFFER - (ServerTime.Now() - last)
		remaining = math.max(remaining, cache_rem)
	end

	return math.max(0, remaining)
end

const function should_donate_vials(data: Types.ClientStatCache): boolean
	const min_vials = math.max(1, math.floor(StateConfig.vials_min))
	return StateConfig.vials_donate and (data.Eggs.CloudVial or 0) >= min_vials
end

const function GetCooldown(data: Types.ClientStatCache): number
	const remaining = time_left(data)
	if remaining > 0 then
		return remaining
	end

	if should_donate_vials(data) then
		return 0
	end

	if not StateConfig.windshrine then
		return 30
	end

	const item = FindItem()
	const amount = math.floor(StateConfig.windshrine_amount)

	const can_donate = item and amount >= 1 and (data.Eggs[item] or 0) >= amount
	return if can_donate then 0 else 30
end

const function Donate(): DonateOutcome
	close_shrine_gui()

	const data = Remotes.Cache()
	local item: string?
	local display_name: string?
	local amount: number

	if should_donate_vials(data) then
		item = "CloudVial"
		display_name = "Cloud Vial"
		amount = math.min(math.floor(data.Eggs.CloudVial or 0), 10)
	else
		item, display_name = FindItem()
		amount = math.floor(StateConfig.windshrine_amount)
	end

	if not item or amount < 1 then
		return "failed"
	end

	const donate_item = item
	const before_count = data.Eggs[donate_item] or 0
	const before_ts = if data.SystemTimes then data.SystemTimes.WindShrine else nil
	const console = assert(State.Console)
	console.Status(nil, `Donating {amount}x {display_name or donate_item} to Wind Shrine`)
	DebugLog.Record("SHRINE", `Donate start: {amount}x {donate_item}`)

	-- WindShrineDonation is a RemoteFunction:InvokeServer; run asynchronously with a strict timeout
	-- so lag/packet drops can NEVER freeze the main farm loop AFK on the Wind Shrine platform.
	local invoke_done = false
	local invoke_ok = false
	local invoke_res: unknown = nil

	task.spawn(function()
		const ok, res = pcall(Remotes.Event.WindShrineDonation, donate_item, amount)
		invoke_ok = ok
		invoke_res = res
		invoke_done = true
	end)

	WaitWhile(function()
		return not invoke_done and not Context.Cancelled and State.Humanoid.Health > 0
	end, DONATE_INVOKE_TIMEOUT)

	if Context.Cancelled or State.Humanoid.Health <= 0 then
		close_shrine_gui()
		return "failed"
	end

	if not invoke_done then
		-- Request stalled under heavy lag: check server SystemTimes / egg count before retrying
		const refreshed = refresh_system_times_bounded(REFRESH_STAT_TIMEOUT)
		const cur = Remotes.Cache()
		const cur_ts = if cur.SystemTimes then cur.SystemTimes.WindShrine else nil
		const cur_count = cur.Eggs[donate_item] or 0
		const went_through = (cur_ts ~= nil and cur_ts ~= before_ts) or cur_count < before_count

		if went_through then
			consecutive_timeouts = 0
			local_donate_clock = os.clock()
			server_ready_clock = nil
			Remotes.Event.WindShrineTrigger()
			DebugLog.Record("SHRINE", `Donate success: {amount}x {donate_item}`)
			close_shrine_gui()
			return "donated"
		end

		consecutive_timeouts += 1
		const retry_delay = math.min(20 * consecutive_timeouts, 60)
		server_ready_clock = os.clock() + retry_delay
		console.Warn(
			`Wind Shrine: Donation request timed out ({if refreshed then "not accepted" else "lagging"}), retrying in {retry_delay}s`
		)
		close_shrine_gui()
		return "cooldown"
	end

	consecutive_timeouts = 0

	if not invoke_ok then
		console.Warn(`Wind Shrine: Donation call failed ({tostring(invoke_res)})`)
		close_shrine_gui()
		return "failed"
	end

	const msg = flatten_response(invoke_res)
	const lower = string.lower(msg)
	const is_cooldown_msg = string.find(lower, "once an hour", 1, true) ~= nil
		or string.find(lower, "once per hour", 1, true) ~= nil
		or string.find(lower, "come back in", 1, true) ~= nil

	if is_cooldown_msg then
		const parsed = parse_cooldown_seconds(msg)
		refresh_system_times_bounded(REFRESH_STAT_TIMEOUT)
		const synced_rem = time_left(Remotes.Cache())
		const exact_rem = if parsed and parsed > 0 then math.max(parsed, synced_rem) else math.max(synced_rem, 30)
		server_ready_clock = os.clock() + exact_rem + COOLDOWN_BUFFER
		DebugLog.Record("SHRINE", `On cooldown: {math.ceil(exact_rem)}s left (raw="{msg}")`)
		console.Log(`Wind Shrine: Still on cooldown ({math.ceil(exact_rem)}s left), rescheduling`)
		close_shrine_gui()
		return "cooldown"
	end

	const is_error_msg = string.find(lower, "cannot donate", 1, true) ~= nil
		or string.find(lower, "can't donate", 1, true) ~= nil
		or string.find(lower, "not enough", 1, true) ~= nil
		or string.find(lower, "error:", 1, true) ~= nil

	if is_error_msg then
		console.Warn(`Wind Shrine: Server rejected donation ({msg})`)
		close_shrine_gui()
		return "failed"
	end

	-- Confirmed donation! Lock local monotonic cooldown, sync cache immediately, and trigger chimes/rewards
	local_donate_clock = os.clock()
	server_ready_clock = nil
	const cache = Remotes.Cache()
	if cache.SystemTimes then
		cache.SystemTimes.WindShrine = ServerTime.Now()
	end

	Remotes.Event.WindShrineTrigger()
	DebugLog.Record("SHRINE", `Donate success: {amount}x {donate_item}`)

	-- Brief settle window for chimes/rewards without ever falsely failing if ClientStatCache is slow
	WaitWhile(function()
		return not Context.Cancelled and State.Humanoid.Health > 0
	end, 1.5)

	close_shrine_gui()
	return if Context.Cancelled or State.Humanoid.Health <= 0 then "failed" else "donated"
end

const function CheckFavour()
	const shrine = Remotes.Cache().WindShrine
	const notify = assert(State.Notify)
	notify("Wind Shrine", `Favour: {FormatNum(if shrine then shrine.WindyFavor or 0 else 0)}`)
end

return {
	FindItem = FindItem,
	GetCooldown = GetCooldown,
	Donate = Donate,
	CheckFavour = CheckFavour,
	CloseGui = close_shrine_gui,
}
