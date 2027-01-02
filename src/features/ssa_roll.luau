-- Auto Roll Supreme Star Amulet (SSA)
-- Supports 2 rolling modes:
--   1. "Double Passive Auto (500B)"       -> clicks Yes on BSS's 500B Guaranteed Double Passive prompt
--   2. "Roll Chay -> Double Passive (10B)" -> clicks No on the 500B prompt and rolls 10B until a matching Double Passive hits
-- Evaluates exact server-offered SSA mods (ServerOfferReward / RewardsPopUp) against Passive & Stats filters,
-- automatically rejects non-matches (Keep Old), and stops with RewardsPopUp open on match so the player can safely click Replace.

const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State
const Tasks = require("@s/core/tasks")
const Listeners = require("@s/core/listeners")

const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

const Remotes = require("@s/remotes")
const Movement = require("@s/movement")
const Webhook = require("@s/features/webhook")
const FormatNum = require("@s/utils/format").FormatNum

const COST_SINGLE = 10_000_000_000
const COST_GUARANTEED_DOUBLE = 500_000_000_000
const MODE_GUARANTEED = "Double Passive Auto (500B)"

const PASSIVES = {
	"Pop Star",
	"Scorching Star",
	"Gummy Star",
	"Star Saw",
	"Star Shower",
	"Guiding Star",
}

const STATS = {
	"Red Pollen",
	"Blue Pollen",
	"White Pollen",
	"Pollen",
	"Bee Gather Pollen",
	"Instant Conversion",
	"Convert Rate",
	"Critical Chance",
	"Bee Ability Rate",
}

type ParsedSSA = {
	Passives: { string },
	Stats: { [string]: number },
	Summary: string,
	FullLines: { string },
}

local run_token = 0
local pending_seq = 0
local pending_offer: any = nil

const function set_label(id: string, text: string)
	const update = Config.GetUpdateEvent(id)
	if update then
		update(text)
	end
end

const function notify(title: string, msg: string, kind: ("info" | "success" | "warn" | "error")?, persistent: boolean?)
	const fn = State.Notify
	if fn then
		fn(title, msg, { Type = kind, Persistent = persistent })
	end
end

const function log_console(...: any)
	const console = State.Console
	if console then
		console.Log(...)
	end
end

const function stop_switch()
	if StateConfig.ssa_roll then
		Config.Set("ssa_roll", false)
	end
end

const function fire_button(btn: GuiButton): boolean
	const ok, conns = pcall(getconnections, btn.MouseButton1Click)
	if not ok or type(conns) ~= "table" or #conns == 0 then
		return false
	end

	local fired = false
	for _, conn in conns do
		if conn.Enabled ~= false then
			if type(conn.Fire) == "function" then
				pcall(conn.Fire, conn)
				fired = true
			elseif type(conn.Function) == "function" then
				task.spawn(conn.Function)
				fired = true
			end
		end
	end
	return fired
end

const function mod_to_stat_name(mod: any): (string?, string?)
	if type(mod) ~= "table" then
		return nil, nil
	end

	const mtype = mod.Type
	const val = tonumber(mod.Value) or 0
	const params = if type(mod.Params) == "table" then mod.Params else nil

	if mtype == "BaseProductionRate" then
		return "Convert Rate", string.format("x%.2f Convert Rate", val)
	elseif mtype == "BeeAbilityRate" then
		return "Bee Ability Rate", string.format("+%d%% Bee Ability Rate", math.floor(val * 100 + 0.5))
	elseif mtype == "CriticalChance" then
		return "Critical Chance", string.format("+%d%% Critical Chance", math.floor(val * 100 + 0.5))
	elseif mtype == "PollenConversion" then
		return "Instant Conversion", string.format("+%d%% Instant Conversion", math.floor(val * 100 + 0.5))
	elseif mtype == "PollenBonus" then
		if params and type(params.Color) == "string" then
			const cname = `{params.Color} Pollen`
			return cname, string.format("+%d%% %s", math.floor(val * 100 + 0.5), cname)
		elseif params and params.Tag == "Bee Gather" then
			return "Bee Gather Pollen", string.format("+%d%% Bee Gather Pollen", math.floor(val * 100 + 0.5))
		elseif not params then
			return "Pollen", string.format("+%d%% Pollen", math.floor(val * 100 + 0.5))
		end
	end

	return nil, nil
end

const function parse_ssa_offer(offer: any): ParsedSSA
	const passives: { string } = {}
	const stats: { [string]: number } = {}
	const stat_texts: { string } = {}
	const full_lines: { string } = {}

	if type(offer) == "table" and type(offer.Mods) == "table" then
		for _, mod in offer.Mods do
			if type(mod) ~= "table" then
				continue
			end

			if mod.Type == "PlayerAbility" and type(mod.Params) == "table" and type(mod.Params.Ability) == "string" then
				const pname = mod.Params.Ability
				table.insert(passives, pname)
			else
				const sname, sdesc = mod_to_stat_name(mod)
				if sname and sdesc then
					stats[sname] = tonumber(mod.Value) or 1
					table.insert(stat_texts, sdesc)
					table.insert(full_lines, sdesc)
				end
			end
		end
	end

	for _, p in passives do
		table.insert(full_lines, `+Passive: {p}`)
	end

	const p_str = if #passives > 0 then table.concat(passives, " + ") else "No Passive"
	const short_stats = table.concat(stat_texts, ", ")
	const summary = `[{p_str}] {short_stats}`

	return {
		Passives = passives,
		Stats = stats,
		Summary = summary,
		FullLines = full_lines,
	}
end

const function matches_filters(parsed: ParsedSSA): (boolean, string)
	-- Both modes require a Double Passive SSA
	if #parsed.Passives < 2 then
		return false, "Single Passive"
	end

	-- 1. Passive filter
	const p_filter = StateConfig.ssa_passives
	local p_selected = 0
	if type(p_filter) == "table" then
		for _, enabled in p_filter do
			if enabled then
				p_selected += 1
			end
		end
	end

	if p_selected > 0 and type(p_filter) == "table" then
		local p_matched = 0
		for _, rolled_p in parsed.Passives do
			if p_filter[rolled_p] then
				p_matched += 1
			end
		end

		const req_p = if p_selected == 1 then 1 else 2
		if p_matched < req_p then
			return false, `Passive mismatch ({table.concat(parsed.Passives, " + ")})`
		end
	end

	-- 2. Stats filter (empty = accept ANY stats!)
	const s_filter = StateConfig.ssa_stats
	local s_selected = 0
	if type(s_filter) == "table" then
		for _, enabled in s_filter do
			if enabled then
				s_selected += 1
			end
		end
	end

	if s_selected > 0 and type(s_filter) == "table" then
		local s_matched = 0
		for stat_name, enabled in s_filter do
			if enabled and parsed.Stats[stat_name] ~= nil then
				s_matched += 1
			end
		end

		const min_cfg = StateConfig.ssa_min_stats or 0
		const req_s = if min_cfg <= 0 then math.min(s_selected, 5) else math.min(min_cfg, s_selected, 5)
		if s_matched < req_s then
			return false, `Stats {s_matched}/{req_s}`
		end
	end

	return true, "Matched"
end

const function get_popup_pending_amulet(): (any?, number?)
	const popup = Remotes.RewardsPopUp
	if not popup or type(popup.Show) ~= "function" then
		return nil, nil
	end

	const ok, upvalues = pcall(debug.getupvalues, popup.Show)
	if not ok or type(upvalues) ~= "table" then
		return nil, nil
	end

	for idx, val in upvalues do
		if type(val) == "table" and val.Category == "Amulet" and type(val.Type) == "string" then
			return val, idx
		end
	end

	return nil, nil
end

const function reject_pending_ssa(offer_type: string)
	const group = Remotes.Amulets.GetGroup(offer_type) or "Star"
	Remotes.Event.ClientRejectAmulet(group, offer_type)

	const popup = Remotes.RewardsPopUp
	if popup then
		const _, idx = get_popup_pending_amulet()
		if idx then
			pcall(debug.setupvalue, popup.Show, idx, nil)
		end
		pcall(popup.Close)
	end
end

const function is_ssa_double_prompt(qbox: Instance): boolean
	const box = qbox:FindFirstChild("Box")
	const tb = if box then box:FindFirstChild("TextBox") else nil
	if not tb or not tb:IsA("TextLabel") then
		return false
	end
	const low = string.lower(tb.Text)
	return string.find(low, "2 passive", 1, true) ~= nil
		or string.find(low, "500 billion", 1, true) ~= nil
		or string.find(low, "passive abilities", 1, true) ~= nil
end

const function answer_double_prompt(qbox: Instance, want_yes: boolean): boolean
	const box = qbox:FindFirstChild("Box")
	if not box then
		return false
	end

	const btn_name = if want_yes then "YesButton" else "NoButton"
	const btn = box:FindFirstChild(btn_name)
	if not btn or not btn:IsA("GuiButton") then
		return false
	end

	-- QuestionBox.Ask waits 0.2s before unlocking u4 = false
	task.wait(0.24)
	if not (qbox :: GuiObject).Visible then
		return true
	end

	for _ = 1, 8 do
		if not (qbox :: GuiObject).Visible then
			return true
		end
		fire_button(btn)
		task.wait(0.1)
	end

	return not (qbox :: GuiObject).Visible
end

const function ensure_offer_listener()
	if Listeners.Get("ssa_roll_offer") then
		return
	end
	const offer_ev = Remotes.Events:FindFirstChild("ServerOfferReward")
	if offer_ev and offer_ev:IsA("RemoteEvent") then
		Listeners.Add(
			"ssa_roll_offer",
			offer_ev.OnClientEvent:Connect(function(rewards: any)
				if type(rewards) ~= "table" then
					return
				end
				for _, item in rewards do
					if type(item) == "table" and item.Category == "Amulet" and item.Type == "Supreme Star Amulet" then
						pending_offer = item
						pending_seq += 1
						break
					end
				end
			end)
		)
	end
end

const function Stop(reason: string?)
	run_token += 1
	Tasks.Cancel("ssa_roll")
	if reason then
		set_label("ssa_roll_status", `Status: {reason}`)
	else
		set_label("ssa_roll_status", "Status: Idle")
	end
end

const function Start()
	run_token += 1
	const my_token = run_token
	Tasks.Cancel("ssa_roll")

	-- Pause Autofarm cleanly so it does not fight Star Hall movement while rolling SSA
	if StateConfig.autofarm then
		Config.Set("autofarm", false)
		notify("Auto Roll SSA", "Paused Autofarm while rolling Supreme Star Amulets.", "info")
	end

	ensure_offer_listener()

	Tasks.Add("ssa_roll", function()
		local rolls = 0
		local doubles = 0
		local spent = 0

		const function alive(): boolean
			return State.Active and StateConfig.ssa_roll == true and run_token == my_token and State.Humanoid.Health > 0
		end

		const function update_counter()
			set_label("ssa_roll_counter", `Rolls: {rolls} | Double Passives: {doubles} | Spent: {FormatNum(spent)}`)
		end

		const toy = workspace.Toys:FindFirstChild("Supreme Star Amulet Generator")
		const platform_raw = if toy then toy:FindFirstChild("Platform") else nil
		const platform = if platform_raw and platform_raw:IsA("BasePart") then platform_raw else nil

		if not toy or not platform then
			notify("Auto Roll SSA", "Supreme Star Amulet Generator not found in workspace!", "error")
			set_label("ssa_roll_status", "Status: Generator not found")
			stop_switch()
			return
		end

		-- Check gifted bee types requirement
		const data0 = Remotes.Cache()
		const gifted_req_val = toy:FindFirstChild("GiftedReq")
		const gifted_req = if gifted_req_val and gifted_req_val:IsA("IntValue") then gifted_req_val.Value else 40
		const discovered = Remotes.StatTools.GetDiscoveredGiftedTypesCount(data0) or 0
		if discovered < gifted_req then
			notify(
				"Auto Roll SSA",
				`Need {gifted_req} Gifted Bee Types discovered (currently {discovered}/{gifted_req}).`,
				"error"
			)
			set_label("ssa_roll_status", `Status: Need {gifted_req} Gifted Types ({discovered}/{gifted_req})`)
			stop_switch()
			return
		end

		-- Refuse to auto-reject an already open amulet popup
		const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
		const rewards_ui = if gui then gui:FindFirstChild("RewardsPopUp") else nil
		if rewards_ui and rewards_ui:IsA("GuiObject") and rewards_ui.Visible then
			notify("Auto Roll SSA", "Please close the open Amulet dialog before starting Auto Roll SSA.", "warn")
			set_label("ssa_roll_status", "Status: Close open Amulet dialog first")
			stop_switch()
			return
		end

		-- Move to Star Hall / Supreme Star Amulet Generator if not already standing there
		if (State.Root.Position - platform.Position).Magnitude > 10 then
			set_label("ssa_roll_status", "Status: Moving to Star Hall...")
			log_console("Auto Roll SSA: Moving to Supreme Star Amulet Generator")
			State.Context.Cancelled = nil
			const moved = Movement.Move(platform.Position, "Supreme Star Amulet Generator")
			if not alive() then
				return
			end
			if not moved or (State.Root.Position - platform.Position).Magnitude > 12 then
				notify(
					"Auto Roll SSA",
					"Could not reach Supreme Star Amulet Generator (try enabling Use Red Cannon or walking to Star Hall).",
					"error"
				)
				set_label("ssa_roll_status", "Status: Failed to reach Star Hall")
				stop_switch()
				return
			end
		end

		const honey_val = Player.CoreStats.Honey
		const qbox = if gui then gui:FindFirstChild("QuestionBox") else nil
		update_counter()

		while alive() do
			const mode = StateConfig.ssa_roll_mode or MODE_GUARANTEED
			const guaranteed = mode == MODE_GUARANTEED
			const required_honey = if guaranteed then COST_GUARANTEED_DOUBLE else COST_SINGLE

			if honey_val.Value < required_honey then
				const need_str = FormatNum(required_honey)
				notify("Auto Roll SSA", `Stopped: not enough Honey (need {need_str}).`, "warn", true)
				set_label("ssa_roll_status", `Status: Out of Honey (need {need_str})`)
				stop_switch()
				return
			end

			-- Keep player on the generator platform
			if (State.Root.Position - platform.Position).Magnitude > 11 then
				set_label("ssa_roll_status", "Status: Returning to SSA Generator...")
				if not Movement.Move(platform.Position, "Supreme Star Amulet Generator") or not alive() then
					set_label("ssa_roll_status", "Status: Lost position at Star Hall")
					stop_switch()
					return
				end
			end

			set_label(
				"ssa_roll_status",
				if guaranteed
					then "Status: Rolling 500B Double Passive..."
					else "Status: Rolling 10B (seeking Double)..."
			)

			const seq_before = pending_seq
			const honey_before = honey_val.Value
			pending_offer = nil

			Remotes.Button("Toys", false, Player, toy)

			-- Wait for QuestionBox (when Honey >= 500B) and/or ServerOfferReward
			local answered_prompt = false
			const deadline = os.clock() + 10
			while alive() and pending_seq == seq_before and os.clock() < deadline do
				if qbox and qbox:IsA("GuiObject") and qbox.Visible and not answered_prompt then
					if is_ssa_double_prompt(qbox) then
						answered_prompt = true
						if not answer_double_prompt(qbox, guaranteed) then
							notify(
								"Auto Roll SSA",
								"Could not answer the 500B Double Passive prompt. Stopping safely.",
								"warn"
							)
							set_label("ssa_roll_status", "Status: Prompt failed — stopped")
							stop_switch()
							return
						end
					end
				end

				-- Fallback: if popup became visible with SSA offer without triggering our event listener
				if pending_seq == seq_before and rewards_ui and rewards_ui:IsA("GuiObject") and rewards_ui.Visible then
					const up_offer = get_popup_pending_amulet()
					if up_offer and up_offer.Type == "Supreme Star Amulet" then
						pending_offer = up_offer
						pending_seq += 1
						break
					end
				end

				task.wait(0.05)
			end

			if not alive() then
				return
			end

			const offer = pending_offer
			if not offer then
				notify("Auto Roll SSA", "Timed out waiting for SSA offer from server. Stopping safely.", "warn")
				set_label("ssa_roll_status", "Status: Server timeout — stopped")
				stop_switch()
				return
			end

			rolls += 1
			const roll_cost = math.max(0, honey_before - honey_val.Value)
			spent += roll_cost

			const parsed = parse_ssa_offer(offer)
			if #parsed.Passives >= 2 then
				doubles += 1
			end

			update_counter()
			set_label("ssa_roll_last", `Last: {parsed.Summary}`)

			const matched, reason = matches_filters(parsed)
			if matched then
				log_console("Auto Roll SSA MATCHED after", rolls, "rolls:", parsed.Summary)
				set_label("ssa_roll_status", "Status: MATCH FOUND! Click Replace or Keep Old")
				notify(
					"SSA Match Found!",
					`Roll #{rolls} ({FormatNum(spent)} spent): {parsed.Summary}`,
					"success",
					true
				)

				if StateConfig.ssa_roll_webhook ~= false then
					task.spawn(function()
						Webhook.SendSsaMatch(rolls, doubles, spent, parsed.Passives, parsed.FullLines)
					end)
				end

				-- Leave RewardsPopUp open so player can verify and click Replace safely!
				stop_switch()
				return
			end

			-- Non-match: log double passives that missed filter for visibility, then reject (Keep Old)
			if #parsed.Passives >= 2 then
				log_console(`Auto Roll SSA #{rolls} skipped ({reason}):`, parsed.Summary)
			end

			-- Wait briefly for RewardsPopUp.Show to finish registering pending amulet, then cleanly reject
			if rewards_ui and rewards_ui:IsA("GuiObject") then
				WaitWhile(function()
					return alive() and not rewards_ui.Visible
				end, 1.0)
			end
			task.wait(0.1)

			reject_pending_ssa(offer.Type or "Supreme Star Amulet")

			if rewards_ui and rewards_ui:IsA("GuiObject") then
				WaitWhile(function()
					return alive() and rewards_ui.Visible
				end, 0.5)
			end

			const delay_ms = StateConfig.ssa_roll_delay or 250
			task.wait(math.clamp(delay_ms, 100, 1500) / 1000)
		end
	end)
end

return {
	PASSIVES = PASSIVES,
	STATS = STATS,
	MODE_GUARANTEED = MODE_GUARANTEED,
	Start = Start,
	Stop = Stop,
}
