const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Listeners = require("@s/core/listeners")
const State = require("@s/state")
const Items = require("@s/listeners/state").Items

const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const FieldAvailable = require("@s/features/field_available")

const Remotes = require("@s/remotes")
const GetBuffTile = Remotes.GetBuffTile
const Toys = require("@s/features/toys")
const Services = require("@s/services")
const RunService = Services.RunService
const WaitWhile = Services.WaitWhile

const MAX_ROLLS_PER_PASS = 8
const MAX_SMART_URGENT_ROLLS = 25
const GLITTER_COOLDOWN = 906
const GLITTER_SAFE_MARGIN = 15
const SMART_URGENT_SECONDS = 45
const WATCH_INTERVAL = 0.4

type DiceName = "Field Dice" | "Smooth Dice" | "Loaded Dice"

type PendingSmartRoll = {
	Target: string,
	Phase: "initial" | "stagger" | "refresh",
	Dice: DiceName,
	BeforeStacks: number,
	BeforeStart: number,
	SentAt: number,
	PrevAlertTime: number,
}

const SMART_DICE_NORMAL_ORDER: { DiceName } = { "Field Dice", "Smooth Dice", "Loaded Dice" }
const SMART_DICE_URGENT_ORDER: { DiceName } = { "Loaded Dice", "Smooth Dice", "Field Dice" }

const BOOSTER_TOYS: { { Name: string, Fields: { string } } } = {
	{
		Name = "Field Booster",
		Fields = {
			"Dandelion Field",
			"Sunflower Field",
			"Spider Field",
			"Pineapple Patch",
			"Pumpkin Patch",
			"Cactus Field",
			"Clover Field",
			"Mountain Top Field",
			"Coconut Field",
		},
	},
	{
		Name = "Blue Field Booster",
		Fields = { "Blue Flower Field", "Bamboo Field", "Pine Tree Forest", "Stump Field" },
	},
	{
		Name = "Red Field Booster",
		Fields = { "Mushroom Field", "Strawberry Field", "Rose Field", "Pepper Patch" },
	},
}

const DICE_EGG_KEYS: { [string]: string } = {
	["Field Dice"] = "FieldDice",
	["Smooth Dice"] = "SmoothDice",
	["Loaded Dice"] = "LoadedDice",
}

const DICE_COOLDOWNS: { [string]: number } = {
	["Field Dice"] = 1.35,
	["Smooth Dice"] = 2.35,
	["Loaded Dice"] = 2.35,
}

-- Max wait for ServerBuffEvent / ReceiveAlert before declaring a roll missed on high-latency links
const DICE_RESULT_TIMEOUT: { [string]: number } = {
	["Field Dice"] = 2.4,
	["Smooth Dice"] = 3.0,
	["Loaded Dice"] = 3.0,
}

local next_wake = 0
local next_watch = 0
local smart_busy = false
local smart_hit_cooldown_until = 0
local smart_stagger_field: string? = nil
local smart_stagger_at = 0
local last_staggered_glitter_ts: number? = nil
local pending_smart_roll: PendingSmartRoll? = nil
const failures: { [string]: number } = {}
const retry_at: { [string]: number } = {}

const function toy_failed(name: string)
	const times = (failures[name] or 0) + 1
	failures[name] = times
	retry_at[name] = os.clock() + math.min(60 * 2 ^ (times - 1), 1800)
end

const function get_best_boost(blacklist: { [string]: boolean? }): (string?, number, number)
	const now = workspace:GetServerTimeNow()
	const selected = StateConfig.field

	local best_field: string?
	local best_stacks = 0
	local best_time = 0

	for field in FieldNames do
		if blacklist[field] or not FieldAvailable(field) then
			continue
		end

		const tile = GetBuffTile(`{field} Boost`)
		if not tile then
			continue
		end

		const time_left = tile.TimerDur - (now - tile.TimerStart)
		if time_left <= 0 then
			continue
		end

		const stacks = tile.Combo
		const score_time = if field == selected then math.huge else time_left

		if stacks > best_stacks or (stacks == best_stacks and score_time > best_time) then
			best_field = field
			best_stacks = stacks
			best_time = score_time
		end
	end

	if best_field then
		const tile = GetBuffTile(`{best_field} Boost`)
		const actual_time = if tile then math.max(0, tile.TimerDur - (now - tile.TimerStart)) else 0
		return best_field, best_stacks, actual_time
	end

	return nil, 0, 0
end

const function has_allowed_pool(fields: { string }, blacklist: { [string]: boolean? }): boolean
	for _, field in fields do
		if not blacklist[field] and FieldAvailable(field) then
			return true
		end
	end
	return false
end

const function get_target_field(best_field: string?, blacklist: { [string]: boolean? }): string?
	if best_field then
		return best_field
	end

	const selected = StateConfig.field
	if selected and not blacklist[selected] and FieldAvailable(selected) then
		return selected
	end

	for field in FieldNames do
		if not blacklist[field] and FieldAvailable(field) then
			return field
		end
	end

	return nil
end

const function move_into_field(field_name: string): boolean
	if Field.Find(State.Root.Position) == field_name then
		return true
	end

	const zone = workspace.FlowerZones:FindFirstChild(field_name)
	if not zone or not zone:IsA("BasePart") then
		return false
	end

	return Movement.Move(zone.Position, field_name, nil, true)
end

const function is_satisfied(stacks: number, time_left: number, wanted: number, dice_time: number): boolean
	if stacks < wanted then
		return false
	end
	if dice_time > 0 and time_left <= dice_time then
		return false
	end
	return true
end

const function get_dice_order(needed: number): { DiceName }
	if needed >= 3 then
		return { "Loaded Dice", "Smooth Dice", "Field Dice" }
	elseif needed == 2 then
		return { "Smooth Dice", "Loaded Dice", "Field Dice" }
	end
	return { "Field Dice", "Smooth Dice", "Loaded Dice" }
end

const function get_field_boost(field: string): (number, number, number)
	const tile = GetBuffTile(`{field} Boost`)
	if not tile or type(tile.TimerStart) ~= "number" or type(tile.TimerDur) ~= "number" then
		return 0, 0, 0
	end

	const now = workspace:GetServerTimeNow()
	const rem = tile.TimerDur - (now - tile.TimerStart)
	if rem <= 0 then
		return 0, 0, 0
	end

	return tile.Combo or 0, rem, tile.TimerStart
end

const function has_boost_updated(target: string, before_stacks: number, before_start: number): boolean
	const stacks, rem, start_ts = get_field_boost(target)
	if stacks <= 0 or rem <= 0 then
		return false
	end
	return stacks > before_stacks or start_ts > before_start + 0.5
end

const function has_selected_smart_dice(smart_dice: { [string]: boolean? }): boolean
	return smart_dice["Field Dice"] == true or smart_dice["Smooth Dice"] == true or smart_dice["Loaded Dice"] == true
end

const function pick_smart_dice(
	smart_dice: { [string]: boolean? },
	data: Types.ClientStatCache,
	urgent: boolean
): DiceName?
	const order = if urgent then SMART_DICE_URGENT_ORDER else SMART_DICE_NORMAL_ORDER
	for _, dice_name in order do
		if smart_dice[dice_name] == true and (data.Eggs[DICE_EGG_KEYS[dice_name]] or 0) > 0 then
			return dice_name
		end
	end
	return nil
end

const function use_smart_glitter(
	context: Types.Context,
	data: Types.ClientStatCache,
	target: string,
	reason: string
): boolean
	if not move_into_field(target) then
		return false
	end
	if context.Cancelled then
		return false
	end

	const before_stacks, _, before_start = get_field_boost(target)
	const console = assert(State.Console)
	console.Status(true, `Smart Booster: Using Glitter in {target} ({reason})`)
	console.Log(`Smart Booster: Using Glitter in {target} ({reason})`)

	const times = data.PlayerActiveTimes
	const prev_ts = times.Glitter
	const sent_at = workspace:GetServerTimeNow()
	Remotes.Event.PlayerActivesCommand({ Name = "Glitter" })
	times.Glitter = sent_at

	WaitWhile(function()
		return not context.Cancelled and not has_boost_updated(target, before_stacks, before_start)
	end, 2.5)

	if context.Cancelled then
		return false
	end

	const ok = has_boost_updated(target, before_stacks, before_start)
	if ok then
		const after_stacks, after_rem, after_start = get_field_boost(target)
		-- Keep times.Glitter in the exact same server clock domain as BuffTile.TimerStart
		if after_start > 0 then
			times.Glitter = after_start
		end
		smart_hit_cooldown_until = os.clock() + 10
		console.Log(`Smart Booster: Glitter applied on {target} (x{after_stacks}, {math.floor(after_rem)}s left)`)
	else
		times.Glitter = prev_ts
	end
	return ok
end

const function is_in_rbc(data: Types.ClientStatCache): boolean
	const rc = data.RoboChallenges
	if rc and rc.ActiveChallenge ~= nil then
		return true
	end
	if Remotes.StatTools.CheckIfRoboBearChallengeIsActive(data) then
		return true
	end
	const t1 = State.Task1
	if t1 and (t1.Name == "rbc" or t1.Name == "rbc_start") then
		return true
	end
	const pending_rbc = State.RoboBearPendingUntil
	return pending_rbc ~= nil and os.clock() < pending_rbc
end

const function send_remote_dice(
	data: Types.ClientStatCache,
	chosen: DiceName,
	target: string,
	phase: "initial" | "stagger" | "refresh",
	reason: string
): boolean
	const times = data.PlayerActiveTimes
	const cd = DICE_COOLDOWNS[chosen]
	const last = times[chosen]
	const now = workspace:GetServerTimeNow()
	const wait_cd = if last then cd - (now - last) else 0
	if wait_cd > 0 then
		next_wake = os.clock() + math.clamp(wait_cd, 0.25, cd)
		return false
	end

	const before_stacks, _, before_start = get_field_boost(target)
	const prev_alert = Items.LastDiceAlert
	const prev_alert_time = if prev_alert then prev_alert.Time else 0
	const console = assert(State.Console)
	console.Status(true, `Smart Booster: Rolling {chosen} for {target} ({reason})`)
	Remotes.Event.PlayerActivesCommand({ Name = chosen })
	times[chosen] = workspace:GetServerTimeNow()

	pending_smart_roll = {
		Target = target,
		Phase = phase,
		Dice = chosen,
		BeforeStacks = before_stacks,
		BeforeStart = before_start,
		SentAt = os.clock(),
		PrevAlertTime = prev_alert_time,
	}
	next_wake = os.clock() + cd
	return true
end

const function mark_smart_dice_hit(target: string, dice: DiceName, last_glitter: number?, next_threshold: number)
	const stacks, boost_rem = get_field_boost(target)
	const console = assert(State.Console)
	console.Log(`Smart Booster: {dice} hit {target} (x{stacks}, {math.floor(boost_rem)}s left)`)

	-- Unconditionally clear pending & stagger state and lock anti-double-roll cooldown
	pending_smart_roll = nil
	smart_stagger_field = nil
	smart_stagger_at = 0
	last_staggered_glitter_ts = last_glitter
	smart_hit_cooldown_until = os.clock() + 20
	next_wake = os.clock() + math.clamp(boost_rem - next_threshold, 10, 45)
end

const function settle_pending_roll(
	target: string,
	last_glitter: number?,
	next_threshold: number
): "hit" | "waiting" | "done"
	const pending = pending_smart_roll
	if not pending then
		return "done"
	end

	if pending.Target ~= target then
		pending_smart_roll = nil
		return "done"
	end

	const now_clock = os.clock()
	const elapsed = now_clock - pending.SentAt
	const cd = DICE_COOLDOWNS[pending.Dice]
	const result_timeout = DICE_RESULT_TIMEOUT[pending.Dice]

	-- 1. Confirmed via BuffTile update
	if has_boost_updated(target, pending.BeforeStacks, pending.BeforeStart) then
		mark_smart_dice_hit(target, pending.Dice, last_glitter, next_threshold)
		return "hit"
	end

	-- 2. Check ReceiveAlert for exact Dice landing field (arrives even before BuffTile on laggy links!)
	const alert = Items.LastDiceAlert
	if alert and alert.Time > pending.PrevAlertTime then
		if string.find(alert.Text, target, 1, true) ~= nil then
			-- Alert confirmed this Dice hit target! Wait briefly for BuffTile to reflect it, never roll another Dice!
			if elapsed < result_timeout then
				next_wake = now_clock + 0.25
				return "waiting"
			end
			mark_smart_dice_hit(target, pending.Dice, last_glitter, next_threshold)
			return "hit"
		end

		-- Alert confirmed this Dice landed on a DIFFERENT field: wait only for server dice cooldown
		if elapsed < cd then
			next_wake = pending.SentAt + cd
			return "waiting"
		end

		pending_smart_roll = nil
		return "done"
	end

	-- 3. Neither BuffTile nor ReceiveAlert has arrived yet: wait full result_timeout before assuming miss
	if elapsed < result_timeout then
		next_wake = math.min(pending.SentAt + result_timeout, now_clock + 0.35)
		return "waiting"
	end

	pending_smart_roll = nil
	return "done"
end

-- Non-urgent single dice roll: sends 1 dice and returns immediately so the character keeps
-- farming during the 1.4s-2.4s cooldown, then verifies TimerStart/Combo on the next wake
-- (zero early exit before ServerBuffEvent, zero wasted extra dice, zero skipped hits).
const function roll_smart_dice_step(
	context: Types.Context,
	data: Types.ClientStatCache,
	smart_dice: { [string]: boolean? },
	target: string,
	phase: "initial" | "stagger" | "refresh",
	reason: string,
	urgent: boolean
): boolean
	const chosen = pick_smart_dice(smart_dice, data, urgent)
	if not chosen then
		return false
	end

	if chosen == "Loaded Dice" and not move_into_field(target) then
		if not context.Cancelled then
			next_wake = os.clock() + 3
		end
		return false
	end
	if context.Cancelled then
		return false
	end

	send_remote_dice(data, chosen, target, phase, reason)
	return true
end

-- Urgent refresh loop (boost <= 45s remaining): rolls continuously until target boost updates,
-- always waiting the full dice cooldown for ServerBuffEvent and re-checking BEFORE every roll.
const function roll_smart_dice_urgent(
	context: Types.Context,
	data: Types.ClientStatCache,
	smart_dice: { [string]: boolean? },
	target: string,
	reason: string
): boolean
	const times = data.PlayerActiveTimes
	const console = assert(State.Console)
	const before_stacks, _, before_start = get_field_boost(target)

	for _ = 1, MAX_SMART_URGENT_ROLLS do
		if context.Cancelled then
			return false
		end

		if has_boost_updated(target, before_stacks, before_start) then
			const stacks, rem = get_field_boost(target)
			console.Log(`Smart Booster: Dice hit {target} (x{stacks}, {math.floor(rem)}s left)`)
			return true
		end

		const chosen = pick_smart_dice(smart_dice, data, true)
		if not chosen then
			return false
		end

		if chosen == "Loaded Dice" and not move_into_field(target) then
			return false
		end
		if context.Cancelled then
			return false
		end

		const cd = DICE_COOLDOWNS[chosen]
		const last = times[chosen]
		const now = workspace:GetServerTimeNow()
		const wait_cd = if last then cd - (now - last) else 0
		if wait_cd > 0 then
			WaitWhile(function()
				return not context.Cancelled and not has_boost_updated(target, before_stacks, before_start)
			end, wait_cd)
			if context.Cancelled then
				return false
			end
		end

		-- Re-check AFTER cooldown wait so a late ServerBuffEvent from the previous roll never triggers an extra dice
		if has_boost_updated(target, before_stacks, before_start) then
			const stacks, rem = get_field_boost(target)
			console.Log(`Smart Booster: Dice hit {target} (x{stacks}, {math.floor(rem)}s left)`)
			return true
		end

		const prev_alert = Items.LastDiceAlert
		const prev_alert_time = if prev_alert then prev_alert.Time else 0
		const sent_at = os.clock()
		console.Status(true, `Smart Booster: Rolling {chosen} for {target} ({reason})`)
		Remotes.Event.PlayerActivesCommand({ Name = chosen })
		times[chosen] = workspace:GetServerTimeNow()

		const result_timeout = DICE_RESULT_TIMEOUT[chosen]
		WaitWhile(function()
			if context.Cancelled then
				return false
			end
			if has_boost_updated(target, before_stacks, before_start) then
				return false
			end
			const alert = Items.LastDiceAlert
			if alert and alert.Time > prev_alert_time then
				if string.find(alert.Text, target, 1, true) ~= nil then
					-- Alert confirmed target hit! Wait up to 0.5s for BuffTile then exit immediately
					return os.clock() - alert.Time < 0.5
				end
				-- Alert confirmed miss on another field: only wait remaining server cooldown
				return os.clock() - sent_at < cd
			end
			return true
		end, result_timeout)

		if context.Cancelled then
			return false
		end

		const alert = Items.LastDiceAlert
		const alert_hit = alert ~= nil
			and alert.Time > prev_alert_time
			and string.find(alert.Text, target, 1, true) ~= nil
		if has_boost_updated(target, before_stacks, before_start) or alert_hit then
			const after_stacks, after_rem = get_field_boost(target)
			console.Log(`Smart Booster: {chosen} hit {target} (x{after_stacks}, {math.floor(after_rem)}s left)`)
			smart_stagger_field = nil
			smart_stagger_at = 0
			last_staggered_glitter_ts = times.Glitter
			smart_hit_cooldown_until = os.clock() + 20
			return true
		end
	end

	return false
end

const function run_smart_booster(context: Types.Context, data: Types.ClientStatCache): boolean
	if is_in_rbc(data) then
		pending_smart_roll = nil
		next_wake = os.clock() + 10
		return true
	end

	const target = StateConfig.field
	if type(target) ~= "string" or target == "" or not FieldAvailable(target) then
		pending_smart_roll = nil
		next_wake = os.clock() + 15
		return true
	end

	const smart_dice = StateConfig.boosters_smart_dice
	const stagger_delay = math.clamp(StateConfig.boosters_smart_delay, 30, 180)
	const glitter_refresh = math.clamp(StateConfig.boosters_smart_glitter_refresh, 15, 150)
	const dice_refresh = math.clamp(StateConfig.boosters_smart_dice_refresh, 30, 300)

	const now = workspace:GetServerTimeNow()
	const times = data.PlayerActiveTimes
	const last_glitter = times.Glitter
	const glitter_elapsed = if last_glitter then math.max(0, now - last_glitter) else math.huge
	const glitter_cd = if last_glitter then math.max(0, GLITTER_COOLDOWN - glitter_elapsed) else 0
	const has_glitter = (data.Eggs.Glitter or 0) > 0
	const dice_selected = has_selected_smart_dice(smart_dice)
	const has_dice = pick_smart_dice(smart_dice, data, false) ~= nil

	const stacks, boost_rem = get_field_boost(target)
	const glitter_will_save = has_glitter and glitter_cd <= boost_rem - GLITTER_SAFE_MARGIN
	const next_threshold = if glitter_will_save then glitter_refresh else dice_refresh

	-- Verify result of a previous non-blocking Smart Dice roll first
	const settle = settle_pending_roll(target, last_glitter, next_threshold)
	if settle == "hit" or settle == "waiting" then
		return true
	end

	-- Anti-double-roll guard right after a confirmed hit (unless boost is somehow missing/urgent)
	if stacks > 0 and boost_rem > SMART_URGENT_SECONDS and os.clock() < smart_hit_cooldown_until then
		next_wake = smart_hit_cooldown_until
		return true
	end

	if smart_stagger_field and (smart_stagger_field ~= target or stacks == 0 or boost_rem > glitter_cd + 12) then
		smart_stagger_field = nil
		smart_stagger_at = 0
	end

	-- Phase 1: No boost on target field -> open with Glitter FIRST
	if stacks == 0 then
		if not dice_selected then
			const console = assert(State.Console)
			console.Status(true, "Smart Booster: Select at least one dice in Smart Boost Dice")
			next_wake = os.clock() + 10
			return true
		end

		if has_glitter and glitter_cd <= 0 then
			const ok = use_smart_glitter(context, data, target, "initial boost")
			if context.Cancelled then
				return false
			end
			if ok then
				smart_stagger_field = target
				smart_stagger_at = os.clock() + stagger_delay
				last_staggered_glitter_ts = nil
				next_wake = os.clock() + math.clamp(stagger_delay, 2, 15)
			else
				next_wake = os.clock() + 5
			end
			return true
		end

		-- Wait briefly if Glitter is about to come off CD so we open with Glitter first
		if has_glitter and glitter_cd > 0 and glitter_cd <= 25 then
			next_wake = os.clock() + math.clamp(glitter_cd + 0.5, 1, 10)
			return true
		end

		-- Fallback: Glitter has long CD or out of stock -> roll Dice non-blockingly while farming
		if has_dice then
			return roll_smart_dice_step(context, data, smart_dice, target, "initial", "initial boost", false)
		end

		next_wake = os.clock() + math.clamp(if has_glitter then glitter_cd else 30, 5, 30)
		return true
	end

	-- Detect manual Glitter start (fresh x1 boost whose timer <= remaining Glitter CD)
	if
		not smart_stagger_field
		and stacks == 1
		and glitter_cd > 0
		and last_glitter ~= last_staggered_glitter_ts
		and boost_rem <= glitter_cd + 12
		and boost_rem > math.max(glitter_refresh, dice_refresh) + 60
	then
		smart_stagger_field = target
		smart_stagger_at = os.clock() + math.max(0, stagger_delay - glitter_elapsed)
	end

	-- Phase 2: Initial stagger Dice (wait stagger_delay after opening Glitter, then roll Dice so boost_rem > glitter_cd)
	if smart_stagger_field == target and boost_rem <= glitter_cd + 12 then
		const wait_stagger = smart_stagger_at - os.clock()
		if wait_stagger > 0 then
			next_wake = os.clock() + math.clamp(wait_stagger, 1, 15)
			return true
		end

		if has_dice then
			return roll_smart_dice_step(context, data, smart_dice, target, "stagger", "stagger reset", false)
		end

		next_wake = os.clock() + 20
		return true
	end

	-- Phase 3A: Glitter refresh window (Glitter is ready or will be ready safely before expiry)
	if glitter_will_save then
		if boost_rem <= glitter_refresh then
			if glitter_cd <= 0 then
				const ok = use_smart_glitter(context, data, target, `refresh x{stacks}`)
				if context.Cancelled then
					return false
				end
				next_wake = os.clock() + if ok then 15 else 2
				return true
			end

			-- Glitter coming off CD with safe cushion before boost expires -> wait for Glitter instead of spending Dice
			next_wake = os.clock() + math.clamp(glitter_cd + 0.5, 0.5, 5)
			return true
		end

		next_wake = os.clock() + math.clamp(boost_rem - glitter_refresh, 2, 45)
		return true
	end

	-- Phase 3B: Dice refresh window (Glitter cannot save this boost -> roll Dice using its own dedicated timer)
	if boost_rem <= dice_refresh then
		if has_dice then
			if boost_rem <= SMART_URGENT_SECONDS then
				const hit = roll_smart_dice_urgent(context, data, smart_dice, target, `urgent refresh x{stacks}`)
				if context.Cancelled then
					return false
				end
				next_wake = os.clock() + if hit then 15 else 1
				return true
			end

			return roll_smart_dice_step(context, data, smart_dice, target, "refresh", `refresh x{stacks}`, false)
		end

		next_wake = os.clock() + 5
		return true
	end

	-- Phase 4: Boost healthy -> sleep until dice refresh window
	next_wake = os.clock() + math.clamp(boost_rem - dice_refresh, 2, 45)
	return true
end

-- Background Heartbeat watcher for Smart Booster:
-- 1. On Glitter refresh window while off-field (quests, mobs, planters, toys, convert): interrupts lower-priority
--    tasks immediately so the character flies back to the target field, refreshes with Glitter, and resumes.
-- 2. On Dice refresh window (or stagger): rolls Field/Smooth Dice directly from ANYWHERE on the map without even
--    needing to stand on the target field or interrupt quests/converts; only interrupts to move to field if Loaded Dice
--    is needed.
Listeners.Add(
	"smart_booster_watcher",
	RunService.Heartbeat:Connect(function()
		if not State.Active or not StateConfig.autofarm or not StateConfig.boosters_smart or smart_busy then
			return
		end

		const now_clock = os.clock()
		if now_clock < next_watch then
			return
		end
		next_watch = now_clock + WATCH_INTERVAL

		if State.Humanoid.Health <= 0 or Remotes.IsPlayerFrozen() then
			return
		end

		const t1 = State.Task1
		if t1 and (t1.Name == "boosters" or t1.Name == "menus" or t1.Name == "hive") then
			return
		end

		const data = Remotes.Cache()
		if is_in_rbc(data) then
			return
		end

		const target = StateConfig.field
		if type(target) ~= "string" or target == "" or not FieldAvailable(target) then
			return
		end

		const stacks, boost_rem = get_field_boost(target)
		if stacks <= 0 then
			return
		end

		const glitter_refresh = math.clamp(StateConfig.boosters_smart_glitter_refresh, 15, 150)
		const dice_refresh = math.clamp(StateConfig.boosters_smart_dice_refresh, 30, 300)
		const now = workspace:GetServerTimeNow()
		const times = data.PlayerActiveTimes
		const last_glitter = times.Glitter
		const glitter_elapsed = if last_glitter then math.max(0, now - last_glitter) else math.huge
		const glitter_cd = if last_glitter then math.max(0, GLITTER_COOLDOWN - glitter_elapsed) else 0
		const has_glitter = (data.Eggs.Glitter or 0) > 0
		const glitter_will_save = has_glitter and glitter_cd <= boost_rem - GLITTER_SAFE_MARGIN
		const next_threshold = if glitter_will_save then glitter_refresh else dice_refresh

		const settle = settle_pending_roll(target, last_glitter, next_threshold)
		if settle == "hit" or settle == "waiting" then
			return
		end

		if boost_rem > SMART_URGENT_SECONDS and now_clock < smart_hit_cooldown_until then
			return
		end

		-- Case 1: Glitter refresh window -> interrupt lower-priority tasks to return to target field & cast Glitter
		if glitter_will_save then
			if boost_rem <= glitter_refresh and glitter_cd <= 0 then
				next_wake = 0
				Manager.CancelTask1("boosters")
			end
			return
		end

		-- Case 2: Dice refresh window (or ready stagger) -> roll Field/Smooth Dice remotely from anywhere!
		const in_dice_refresh = boost_rem <= dice_refresh
		const in_ready_stagger = smart_stagger_field == target
			and boost_rem <= glitter_cd + 12
			and now_clock >= smart_stagger_at

		if not in_dice_refresh and not in_ready_stagger then
			return
		end

		const smart_dice = StateConfig.boosters_smart_dice
		const urgent = in_dice_refresh and boost_rem <= SMART_URGENT_SECONDS
		const chosen = pick_smart_dice(smart_dice, data, urgent)
		if not chosen then
			return
		end

		const on_target = Field.Find(State.Root.Position) == target
		if chosen == "Loaded Dice" and not on_target then
			-- Loaded Dice benefits from standing in target field: interrupt lower-priority task to fly there first
			next_wake = 0
			Manager.CancelTask1("boosters")
			return
		end

		const phase: "stagger" | "refresh" = if in_dice_refresh then "refresh" else "stagger"
		const reason = if in_dice_refresh then `remote refresh x{stacks}` else "remote stagger"
		send_remote_dice(data, chosen, target, phase, reason)
	end)
)

Manager.Add("boosters", function(context, rbc)
	if os.clock() < next_wake and not rbc then
		return true
	end

	if StateConfig.boosters_smart and not rbc then
		smart_busy = true
		const ok, result = pcall(run_smart_booster, context, Remotes.Cache())
		smart_busy = false
		if not ok then
			error(result, 0)
		end
		return result
	end

	if StateConfig.rbc_booster_srbc and not rbc then
		return true
	end

	const allowed = StateConfig.boosters_allowed
	const blacklist = StateConfig.boosters_fields_bl
	const wanted = StateConfig.boosters_wanted
	const dice_time = StateConfig.boosters_dice_time
	const require_booster = StateConfig.boosters_required

	local best_field, best_stacks, best_time = get_best_boost(blacklist)
	if is_satisfied(best_stacks, best_time, wanted, dice_time) then
		const margin = if dice_time > 0 then best_time - dice_time else best_time
		next_wake = os.clock() + math.clamp(margin, 5, 60)
		return true
	end

	const data = Remotes.Cache()
	local min_toy_cd = 60

	-- Phase 1: Free Field Booster toys
	for _, entry in BOOSTER_TOYS do
		const name = entry.Name
		if not allowed[name] or not has_allowed_pool(entry.Fields, blacklist) then
			continue
		end

		const toy = workspace.Toys:FindFirstChild(name)
		const plat = if toy then toy:FindFirstChild("Platform") else nil
		if not toy or not plat or not plat:IsA("BasePart") then
			continue
		end

		const retry_cd = (retry_at[name] or 0) - os.clock()
		const cd = math.max(Toys.GetCooldown(name, toy, data), retry_cd)

		if cd > 0 then
			min_toy_cd = math.min(min_toy_cd, cd)
			continue
		end

		const ok = Toys.DoToy(name, { Instance = toy, Position = plat.Position })
		if context.Cancelled then
			return false
		end

		if not ok then
			toy_failed(name)
			continue
		end
		failures[name] = nil

		WaitWhile(function()
			const _, new_stacks, new_time = get_best_boost(blacklist)
			return not context.Cancelled and new_stacks == best_stacks and math.abs(new_time - best_time) < 5
		end, 2)

		if context.Cancelled then
			return false
		end

		best_field, best_stacks, best_time = get_best_boost(blacklist)
		if is_satisfied(best_stacks, best_time, wanted, dice_time) then
			const margin = if dice_time > 0 then best_time - dice_time else best_time
			next_wake = os.clock() + math.clamp(margin, 5, 60)
			return true
		end
	end

	if require_booster and best_stacks == 0 then
		next_wake = os.clock() + math.clamp(min_toy_cd, 10, 60)
		return true
	end

	const times = data.PlayerActiveTimes
	const console = assert(State.Console)

	-- Phase 2: Glitter (guaranteed +1 stack & 15m refresh on standing field)
	if allowed.Glitter and (data.Eggs.Glitter or 0) > 0 then
		const now = workspace:GetServerTimeNow()
		const last = times.Glitter
		if not last or now - last >= GLITTER_COOLDOWN then
			const target = get_target_field(best_field, blacklist)
			if target and move_into_field(target) then
				if context.Cancelled then
					return false
				end

				console.Status(true, `Using Glitter in {target}`)
				Remotes.Event.PlayerActivesCommand({ Name = "Glitter" })
				times.Glitter = workspace:GetServerTimeNow()

				WaitWhile(function()
					const _, new_stacks, new_time = get_best_boost(blacklist)
					return not context.Cancelled and new_stacks == best_stacks and math.abs(new_time - best_time) < 5
				end, 2)

				if context.Cancelled then
					return false
				end

				best_field, best_stacks, best_time = get_best_boost(blacklist)
				if is_satisfied(best_stacks, best_time, wanted, dice_time) then
					const margin = if dice_time > 0 then best_time - dice_time else best_time
					next_wake = os.clock() + math.clamp(margin, 5, 60)
					return true
				end
			elseif context.Cancelled then
				return false
			end
		end
	end

	-- Phase 3: Dice (Loaded Dice biased toward standing field)
	const has_loaded = allowed["Loaded Dice"] and (data.Eggs.LoadedDice or 0) > 0
	const has_smooth = allowed["Smooth Dice"] and (data.Eggs.SmoothDice or 0) > 0
	const has_field = allowed["Field Dice"] and (data.Eggs.FieldDice or 0) > 0

	if not (has_loaded or has_smooth or has_field) then
		next_wake = os.clock() + math.clamp(min_toy_cd, 15, 60)
		return true
	end

	if has_loaded then
		const target = get_target_field(best_field, blacklist)
		if target and not move_into_field(target) then
			if context.Cancelled then
				return false
			end
		end
	end

	for _ = 1, MAX_ROLLS_PER_PASS do
		if context.Cancelled then
			return false
		end

		best_field, best_stacks, best_time = get_best_boost(blacklist)
		if is_satisfied(best_stacks, best_time, wanted, dice_time) then
			const margin = if dice_time > 0 then best_time - dice_time else best_time
			next_wake = os.clock() + math.clamp(margin, 5, 60)
			return true
		end

		const needed = if best_stacks < wanted then wanted - best_stacks else 1
		const order = get_dice_order(needed)

		local chosen: ("Field Dice" | "Smooth Dice" | "Loaded Dice")?
		for _, dice_name in order do
			if allowed[dice_name] and (data.Eggs[DICE_EGG_KEYS[dice_name]] or 0) > 0 then
				chosen = dice_name
				break
			end
		end

		if not chosen then
			break
		end

		const cd = DICE_COOLDOWNS[chosen]
		const last = times[chosen]
		const now = workspace:GetServerTimeNow()
		const wait_cd = if last then cd - (now - last) else 0

		if wait_cd > 0 then
			WaitWhile(function()
				return not context.Cancelled
			end, wait_cd)

			if context.Cancelled then
				return false
			end
		end

		console.Status(true, `Rolling {chosen}`)
		Remotes.Event.PlayerActivesCommand({ Name = chosen })
		times[chosen] = workspace:GetServerTimeNow()

		WaitWhile(function()
			const _, new_stacks, new_time = get_best_boost(blacklist)
			return not context.Cancelled and new_stacks == best_stacks and math.abs(new_time - best_time) < 5
		end, 2.2)
	end

	next_wake = os.clock() + 15
	return not context.Cancelled
end, { "Passive" })

const function refresh()
	table.clear(failures)
	table.clear(retry_at)
	next_wake = 0
	smart_hit_cooldown_until = 0
	smart_stagger_field = nil
	smart_stagger_at = 0
	last_staggered_glitter_ts = nil
	pending_smart_roll = nil

	const smart = StateConfig.boosters_smart
	const enabled = StateConfig.boosters_enabled or smart
	Manager.Cancel("boosters", enabled, State.Task1, "Cancelled", true)
	Manager.Cancel("field_boost", StateConfig.boosters_enabled and not smart, State.Task1, "Cancelled", true)
end

refresh()
for _, key in
	{
		"boosters_enabled",
		"boosters_required",
		"boosters_fields_bl",
		"boosters_allowed",
		"boosters_min",
		"boosters_wanted",
		"boosters_dice_time",
		"boosters_smart",
		"boosters_smart_dice",
		"boosters_smart_delay",
		"boosters_smart_glitter_refresh",
		"boosters_smart_dice_refresh",
		"field",
	}
do
	Config.OnChange(key, refresh)
end

return nil
