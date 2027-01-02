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
	BeforeTargetSeq: number,
	BeforeAnySeq: number,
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

const DICE_COOLDOWNS: { [DiceName]: number } = {
	["Field Dice"] = 1.35,
	["Smooth Dice"] = 2.35,
	["Loaded Dice"] = 2.35,
}

const DICE_FIELD_COUNT: { [DiceName]: number } = {
	["Field Dice"] = 1,
	["Smooth Dice"] = 2,
	["Loaded Dice"] = 3,
}

-- Max wait for ServerBuffEvent / ReceiveAlert before declaring a roll missed on high-latency links
const DICE_RESULT_TIMEOUT: { [DiceName]: number } = {
	["Field Dice"] = 3.0,
	["Smooth Dice"] = 3.5,
	["Loaded Dice"] = 3.5,
}

local next_wake = 0
local next_watch = 0
local smart_busy = false
local smart_hit_cooldown_until = 0
local smart_stagger_field: string? = nil
local smart_stagger_at = 0
local last_staggered_glitter_ts: number? = nil
local last_staggered_glitter_seq: number? = nil
local pending_smart_roll: PendingSmartRoll? = nil

-- Exact local monotonic state fed directly by ServerBuffEvent & PlayerActivesCommand
-- (eliminates client-server GetServerTimeNow() clock skew and ClientStatCache overwrite races)
const field_boost_seq: { [string]: number } = {}
const field_boost_seen_clock: { [string]: number } = {}
const field_boost_seen_dur: { [string]: number } = {}
const field_boost_seen_stacks: { [string]: number } = {}
local last_any_field_boost_seq = 0
local server_time_offset = 0
local server_time_calibrated = false
local local_glitter_used_clock: number? = nil
local local_glitter_seq = 0
const last_dice_sent_clock: { [string]: number } = {}

const failures: { [string]: number } = {}
const retry_at: { [string]: number } = {}

const function get_server_now(): number
	return workspace:GetServerTimeNow() - server_time_offset
end

const function toy_failed(name: string)
	const times = (failures[name] or 0) + 1
	failures[name] = times
	retry_at[name] = os.clock() + math.min(60 * 2 ^ (times - 1), 1800)
end

const function get_best_boost(blacklist: { [string]: boolean? }): (string?, number, number)
	const now = get_server_now()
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
	const seen_clock = field_boost_seen_clock[field]
	if seen_clock then
		const dur = field_boost_seen_dur[field] or 900
		const age = os.clock() - seen_clock
		const rem = dur - age
		if rem > 0 and (tile ~= nil or age < 1.5) then
			const stacks = if tile
					and type(tile.Combo) == "number"
					and tile.Combo > 0
				then tile.Combo
				else (field_boost_seen_stacks[field] or 1)
			const start_ts = if tile and type(tile.TimerStart) == "number" then tile.TimerStart else 0
			return stacks, rem, start_ts
		end
		if rem <= 0 or tile == nil then
			field_boost_seen_clock[field] = nil
			field_boost_seen_dur[field] = nil
			field_boost_seen_stacks[field] = nil
		end
	end

	if not tile or type(tile.TimerStart) ~= "number" or type(tile.TimerDur) ~= "number" then
		return 0, 0, 0
	end

	const rem = tile.TimerDur - (get_server_now() - tile.TimerStart)
	if rem <= 0 then
		return 0, 0, 0
	end

	return tile.Combo or 0, rem, tile.TimerStart
end

const function get_glitter_state(data: Types.ClientStatCache): (number, number, number?)
	const last_glitter = data.PlayerActiveTimes.Glitter
	if local_glitter_used_clock then
		const elapsed = math.max(0, os.clock() - local_glitter_used_clock)
		const cd = math.max(0, GLITTER_COOLDOWN - elapsed)
		return elapsed, cd, last_glitter
	end
	if type(last_glitter) == "number" and last_glitter > 0 then
		const elapsed = math.max(0, get_server_now() - last_glitter)
		const cd = math.max(0, GLITTER_COOLDOWN - elapsed)
		return elapsed, cd, last_glitter
	end
	return math.huge, 0, nil
end

const function has_boost_updated(
	target: string,
	before_stacks: number,
	before_start: number,
	before_seq: number?
): boolean
	if before_seq ~= nil and (field_boost_seq[target] or 0) > before_seq then
		return true
	end
	const stacks, rem, start_ts = get_field_boost(target)
	if stacks <= 0 or rem <= 0 then
		return false
	end
	return stacks > before_stacks or (before_start > 0 and start_ts > before_start + 0.5)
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
	const before_seq = field_boost_seq[target] or 0
	const console = assert(State.Console)
	console.Status(true, `Smart Booster: Using Glitter in {target} ({reason})`)
	console.Log(`Smart Booster: Using Glitter in {target} ({reason})`)

	const times = data.PlayerActiveTimes
	const prev_ts = times.Glitter
	const sent_at = get_server_now()
	Remotes.Event.PlayerActivesCommand({ Name = "Glitter" })
	times.Glitter = sent_at

	WaitWhile(function()
		return not context.Cancelled and not has_boost_updated(target, before_stacks, before_start, before_seq)
	end, 3.0)

	if context.Cancelled then
		return false
	end

	const ok = has_boost_updated(target, before_stacks, before_start, before_seq)
	if ok then
		const after_stacks, after_rem, after_start = get_field_boost(target)
		if after_start > 0 then
			times.Glitter = after_start
		end
		local_glitter_used_clock = os.clock()
		local_glitter_seq += 1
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

const function clear_stale_stagger(target: string, stacks: number, boost_rem: number, glitter_cd: number)
	if smart_stagger_field and (smart_stagger_field ~= target or stacks ~= 1 or boost_rem > glitter_cd + 12) then
		smart_stagger_field = nil
		smart_stagger_at = 0
	end
end

const function send_remote_dice(
	data: Types.ClientStatCache,
	chosen: DiceName,
	target: string,
	phase: "initial" | "stagger" | "refresh",
	reason: string
): boolean
	if pending_smart_roll ~= nil then
		return false
	end

	const now_clock = os.clock()
	const cd = DICE_COOLDOWNS[chosen]
	const last_sent = last_dice_sent_clock[chosen]
	const wait_cd = if last_sent then cd - (now_clock - last_sent) else 0
	if wait_cd > 0 then
		next_wake = now_clock + math.clamp(wait_cd, 0.2, cd)
		return false
	end

	const before_stacks, _, before_start = get_field_boost(target)
	const before_target_seq = field_boost_seq[target] or 0
	const before_any_seq = last_any_field_boost_seq
	const prev_alert = Items.LastDiceAlert
	const prev_alert_time = if prev_alert then prev_alert.Time else 0

	pending_smart_roll = {
		Target = target,
		Phase = phase,
		Dice = chosen,
		BeforeStacks = before_stacks,
		BeforeStart = before_start,
		BeforeTargetSeq = before_target_seq,
		BeforeAnySeq = before_any_seq,
		SentAt = now_clock,
		PrevAlertTime = prev_alert_time,
	}
	last_dice_sent_clock[chosen] = now_clock
	data.PlayerActiveTimes[chosen] = get_server_now()
	next_wake = now_clock + cd

	const console = assert(State.Console)
	console.Status(true, `Smart Booster: Rolling {chosen} for {target} ({reason})`)
	Remotes.Event.PlayerActivesCommand({ Name = chosen })
	return true
end

const function mark_smart_dice_hit(
	target: string,
	dice: DiceName,
	phase: string,
	last_glitter: number?,
	next_threshold: number,
	override_stacks: number?,
	override_rem: number?
)
	const live_stacks, live_rem = get_field_boost(target)
	const stacks = if live_stacks > 0 then live_stacks else (override_stacks or 1)
	const boost_rem = if live_rem > 0 then live_rem else (override_rem or 900)
	const console = assert(State.Console)
	console.Log(`Smart Booster: {dice} hit {target} (x{stacks}, {math.floor(boost_rem)}s left, {phase})`)

	-- Unconditionally clear pending & stagger state and lock anti-double-roll cooldown
	pending_smart_roll = nil
	smart_stagger_field = nil
	smart_stagger_at = 0
	last_staggered_glitter_ts = last_glitter
	last_staggered_glitter_seq = local_glitter_seq
	smart_hit_cooldown_until = os.clock() + 20
	next_wake = os.clock() + math.clamp(boost_rem - next_threshold, 15, 45)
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

	-- 1. Authoritative hit via ServerBuffEvent seq or BuffTile update
	if has_boost_updated(target, pending.BeforeStacks, pending.BeforeStart, pending.BeforeTargetSeq) then
		mark_smart_dice_hit(target, pending.Dice, pending.Phase, last_glitter, next_threshold)
		return "hit"
	end

	-- 2. Secondary check via ReceiveAlert ("The dice boosted the ...")
	const alert = Items.LastDiceAlert
	if alert and alert.Time > pending.PrevAlertTime then
		if string.find(alert.Text, target, 1, true) ~= nil then
			-- Alert confirmed this Dice hit target! Wait briefly for BuffTile then mark hit; NEVER roll another Dice!
			if now_clock - alert.Time < 0.6 then
				next_wake = now_clock + 0.15
				return "waiting"
			end
			mark_smart_dice_hit(target, pending.Dice, pending.Phase, last_glitter, next_threshold)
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

	-- 3. Authoritative miss via ServerBuffEvent (all expected field boosts from this dice landed on OTHER fields)
	const expected_fields = DICE_FIELD_COUNT[pending.Dice]
	if last_any_field_boost_seq >= pending.BeforeAnySeq + expected_fields then
		if elapsed < cd then
			next_wake = pending.SentAt + cd
			return "waiting"
		end

		pending_smart_roll = nil
		return "done"
	end

	-- 4. Neither ServerBuffEvent nor ReceiveAlert has arrived yet: wait full result_timeout before assuming miss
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
	reason: string,
	next_threshold: number
): boolean
	const times = data.PlayerActiveTimes
	const console = assert(State.Console)
	const before_stacks, _, before_start = get_field_boost(target)
	const before_target_seq = field_boost_seq[target] or 0

	for _ = 1, MAX_SMART_URGENT_ROLLS do
		if context.Cancelled then
			return false
		end

		if has_boost_updated(target, before_stacks, before_start, before_target_seq) then
			mark_smart_dice_hit(target, "Field Dice", "urgent", times.Glitter, next_threshold)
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
		const last_sent = last_dice_sent_clock[chosen]
		const wait_cd = if last_sent then cd - (os.clock() - last_sent) else 0
		if wait_cd > 0 then
			WaitWhile(function()
				return not context.Cancelled
					and not has_boost_updated(target, before_stacks, before_start, before_target_seq)
			end, wait_cd)
			if context.Cancelled then
				return false
			end
		end

		-- Re-check AFTER cooldown wait so a late ServerBuffEvent from the previous roll never triggers an extra dice
		if has_boost_updated(target, before_stacks, before_start, before_target_seq) then
			mark_smart_dice_hit(target, chosen, "urgent", times.Glitter, next_threshold)
			return true
		end

		const prev_alert = Items.LastDiceAlert
		const prev_alert_time = if prev_alert then prev_alert.Time else 0
		const before_any_seq = last_any_field_boost_seq
		const expected_fields = DICE_FIELD_COUNT[chosen]
		const sent_at = os.clock()
		last_dice_sent_clock[chosen] = sent_at
		times[chosen] = get_server_now()
		console.Status(true, `Smart Booster: Rolling {chosen} for {target} ({reason})`)
		Remotes.Event.PlayerActivesCommand({ Name = chosen })

		const result_timeout = DICE_RESULT_TIMEOUT[chosen]
		WaitWhile(function()
			if context.Cancelled then
				return false
			end
			if has_boost_updated(target, before_stacks, before_start, before_target_seq) then
				return false
			end
			const now_clock = os.clock()
			const alert = Items.LastDiceAlert
			if alert and alert.Time > prev_alert_time then
				if string.find(alert.Text, target, 1, true) ~= nil then
					return now_clock - alert.Time < 0.5
				end
				return now_clock - sent_at < cd
			end
			if last_any_field_boost_seq >= before_any_seq + expected_fields then
				return now_clock - sent_at < cd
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
		if has_boost_updated(target, before_stacks, before_start, before_target_seq) or alert_hit then
			mark_smart_dice_hit(target, chosen, "urgent", times.Glitter, next_threshold)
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

	const glitter_elapsed, glitter_cd, last_glitter = get_glitter_state(data)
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

	clear_stale_stagger(target, stacks, boost_rem, glitter_cd)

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
				last_staggered_glitter_seq = nil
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
		and (last_staggered_glitter_seq == nil or last_staggered_glitter_seq ~= local_glitter_seq)
		and last_glitter ~= last_staggered_glitter_ts
		and boost_rem <= glitter_cd + 12
		and boost_rem > math.max(glitter_refresh, dice_refresh) + 60
	then
		smart_stagger_field = target
		smart_stagger_at = os.clock() + math.max(0, stagger_delay - glitter_elapsed)
	end

	-- Phase 2: Initial stagger Dice (ONLY at x1 after opening Glitter, so boost_rem outlasts glitter_cd)
	if smart_stagger_field == target and stacks == 1 and boost_rem <= glitter_cd + 12 then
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
				const hit = roll_smart_dice_urgent(
					context,
					data,
					smart_dice,
					target,
					`urgent refresh x{stacks}`,
					next_threshold
				)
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

-- Direct ServerBuffEvent listener: exact zero-skew Field Boost timers, instant hit/miss tracking,
-- and immediate pending-roll settlement the millisecond the server confirms a target hit.
const buff_event = Remotes.Events:FindFirstChild("ServerBuffEvent")
if buff_event and buff_event:IsA("RemoteEvent") then
	Listeners.Add(
		"smart_booster_buffs",
		buff_event.OnClientEvent:Connect(
			function(action: unknown, buff_name: unknown, start_ts: unknown, dur_arg: unknown, combo_arg: unknown)
				if action == "RemoveAll" then
					table.clear(field_boost_seen_clock)
					table.clear(field_boost_seen_dur)
					table.clear(field_boost_seen_stacks)
					return
				end

				if type(buff_name) ~= "string" then
					return
				end

				-- Calibrate client-vs-server GetServerTimeNow() offset on fresh short non-FillDur buffs
				-- (excludes long saved buffs sent on rejoin/load that could have an old Start timestamp)
				if
					action == "Apply"
					and type(start_ts) == "number"
					and start_ts > 1000000000
					and type(dur_arg) == "number"
					and dur_arg > 0
					and (dur_arg <= 60 or pending_smart_roll ~= nil)
				then
					const ok_def, buff_def = pcall(Remotes.BuffsModule.Get, buff_name)
					if
						ok_def
						and type(buff_def) == "table"
						and not buff_def.FillDur
						and not buff_def.FixedDur
						and not buff_def.VariableDur
					then
						const sample = workspace:GetServerTimeNow() - start_ts
						if math.abs(sample) <= 90 then
							if not server_time_calibrated or math.abs(sample - server_time_offset) > 5 then
								server_time_offset = sample
								server_time_calibrated = true
							elseif sample < server_time_offset then
								server_time_offset = server_time_offset * 0.5 + sample * 0.5
							else
								server_time_offset = server_time_offset * 0.9 + sample * 0.1
							end
						end
					end
				end

				if string.sub(buff_name, -6) ~= " Boost" then
					return
				end

				const field = string.sub(buff_name, 1, -7)
				if not FieldNames[field] then
					return
				end

				if action == "Apply" then
					const now_clock = os.clock()
					const dur = if type(dur_arg) == "number" and dur_arg > 0 then dur_arg else 900
					const stacks = if type(combo_arg) == "number" and combo_arg > 0 then combo_arg else 1
					field_boost_seq[field] = (field_boost_seq[field] or 0) + 1
					last_any_field_boost_seq += 1
					field_boost_seen_clock[field] = now_clock
					field_boost_seen_dur[field] = dur
					field_boost_seen_stacks[field] = stacks

					-- Settle active pending roll IMMEDIATELY on server confirmation (even if off-field/frozen)
					const pending = pending_smart_roll
					if pending and pending.Target == field then
						const data = Remotes.Cache()
						const dice_refresh = math.clamp(StateConfig.boosters_smart_dice_refresh, 30, 300)
						mark_smart_dice_hit(
							field,
							pending.Dice,
							pending.Phase,
							data.PlayerActiveTimes.Glitter,
							dice_refresh,
							stacks,
							dur
						)
					end
				elseif action == "Remove" or action == "ChangeStartTime" then
					field_boost_seen_clock[field] = nil
					field_boost_seen_dur[field] = nil
					field_boost_seen_stacks[field] = nil
				end
			end
		)
	)
end

-- Direct PlayerActivesCommand listener: exact monotonic Glitter & Dice usage timestamps immune to clock skew
const actives_event = Remotes.Events:FindFirstChild("PlayerActivesCommand")
if actives_event and actives_event:IsA("RemoteEvent") then
	Listeners.Add(
		"smart_booster_actives",
		actives_event.OnClientEvent:Connect(function(msg: unknown)
			if type(msg) ~= "table" then
				return
			end
			const payload = msg :: { Action: unknown, Name: unknown }
			if payload.Action ~= "Use" then
				return
			end
			const name = payload.Name
			if name == "Glitter" then
				local_glitter_used_clock = os.clock()
				local_glitter_seq += 1
			elseif type(name) == "string" and (DICE_COOLDOWNS :: { [string]: number? })[name] ~= nil then
				last_dice_sent_clock[name] = os.clock()
			end
		end)
	)
end

-- Background Heartbeat watcher for Smart Booster:
-- 1. On Glitter refresh window while off-field (quests, mobs, planters, toys, convert): interrupts lower-priority
--    tasks immediately so the character flies back to the target field, refreshes with Glitter, and resumes.
-- 2. On Dice refresh window (or x1 stagger): rolls Field/Smooth Dice directly from ANYWHERE on the map without even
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
		const glitter_refresh = math.clamp(StateConfig.boosters_smart_glitter_refresh, 15, 150)
		const dice_refresh = math.clamp(StateConfig.boosters_smart_dice_refresh, 30, 300)
		const _, glitter_cd, last_glitter = get_glitter_state(data)
		const has_glitter = (data.Eggs.Glitter or 0) > 0
		const glitter_will_save = has_glitter and glitter_cd <= boost_rem - GLITTER_SAFE_MARGIN
		const next_threshold = if glitter_will_save then glitter_refresh else dice_refresh

		const settle = settle_pending_roll(target, last_glitter, next_threshold)
		if settle == "hit" or settle == "waiting" then
			return
		end

		clear_stale_stagger(target, stacks, boost_rem, glitter_cd)

		if stacks <= 0 then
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

		-- Case 2: Dice refresh window (or ready x1 stagger) -> roll Field/Smooth Dice remotely from anywhere!
		const in_dice_refresh = boost_rem <= dice_refresh
		const in_ready_stagger = smart_stagger_field == target
			and stacks == 1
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
	last_staggered_glitter_seq = nil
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
