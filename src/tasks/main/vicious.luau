const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat
const WaitWhile = Services.WaitWhile

const Field = require("@s/movement/field")
const SetField = Field.Set

const Combat = require("@s/features/combat")
const Vicious = require("@s/features/vicious")
const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const WalkTo = Walk.WalkTo
const Farm = require("@s/tasks").Farm

const THORN_FAIL_COOLDOWN = 120

-- Per-thorn cooldown if a WaitingThorn fails to wake (e.g. server-locked or stuck)
const ignored_thorns: { [Instance]: number? } = {}

const function prune_ignored_thorns(now: number)
	for inst, until_ts in ignored_thorns do
		if not inst.Parent or now >= until_ts then
			ignored_thorns[inst] = nil
		end
	end
end

const function resolve_thorn_part(instance: Instance): BasePart?
	if instance:IsA("BasePart") then
		return instance
	elseif instance:IsA("Model") then
		return instance.PrimaryPart or instance:FindFirstChildWhichIsA("BasePart")
	end
	return nil
end

-- Instant global detection of WaitingThorn ("gai nhỏ") inside workspace.Particles.WTs.
-- Zero field-hopping / zero night patrolling needed: BSS replicates WTs across the entire map.
const function find_waiting_thorn(): (BasePart?, string?)
	const now = os.clock()
	prune_ignored_thorns(now)

	const root = State.Root
	const player_pos = if root then root.Position else Vector3.zero
	local best_thorn: BasePart? = nil
	local best_field: string? = nil
	local best_dist_sq = math.huge

	const function consider(thorn: BasePart, cached_field: string?)
		if not thorn.Parent then
			return
		end

		const blocked_until = ignored_thorns[thorn]
		if blocked_until and now < blocked_until then
			return
		end

		const field = cached_field or Vicious.ResolveField(thorn.Position, 35)
		if not field or not Vicious.CanFieldMatch(field) then
			return
		end

		const d_sq = DistanceSq(player_pos, thorn.Position)
		if d_sq < best_dist_sq then
			best_dist_sq = d_sq
			best_thorn = thorn
			best_field = field
		end
	end

	for thorn, field in Items.WaitingThorn do
		consider(thorn, field)
	end

	-- Live fallback scan in case WTs had a child added before listener attached
	const wts = workspace.Particles:FindFirstChild("WTs")
	if wts then
		for _, child in wts:GetChildren() do
			const part = resolve_thorn_part(child)
			if part then
				consider(part, Items.WaitingThorn[part])
			end
		end
	end

	return best_thorn, best_field
end

const function wake_thorn(thorn: BasePart, field: string): boolean
	const console = assert(State.Console)
	console.Status(true, "Waking Vicious Bee in", field)
	console.Log(`Vicious: Detected WaitingThorn in {field}, heading straight there`)
	SetField(field)

	if not Move(thorn.Position, field) then
		if not Context.Cancelled and thorn.Parent then
			ignored_thorns[thorn] = os.clock() + 30
		end
		return false
	end

	if Context.Cancelled or State.Humanoid.Health <= 0 then
		return false
	end

	if Items.Vicious then
		return true
	end

	-- If thorn vanished while traveling (another player woke it or daytime despawned it),
	-- wait briefly for workspace.Monsters to replicate before giving up.
	if not thorn.Parent then
		WaitWhile(function()
			return not Context.Cancelled and State.Humanoid.Health > 0 and Items.Vicious == nil
		end, 0.8)
		return Items.Vicious ~= nil
	end

	-- Move() stops within 9 studs, while WaitingThorn wake radius is tighter (~4-6 studs).
	-- Walk directly onto thorn.Position to guarantee waking it on first pass.
	WalkTo(State.Humanoid, State.Root, thorn.Position, 2.5, true)

	WaitWhile(function()
		return not Context.Cancelled and State.Humanoid.Health > 0 and Items.Vicious == nil and thorn.Parent ~= nil
	end, 2.0)

	if Items.Vicious == nil and thorn.Parent ~= nil and not Context.Cancelled and State.Humanoid.Health > 0 then
		-- One quick pass directly across the thorn hitbox in case we grazed the edge
		WalkTo(State.Humanoid, State.Root, thorn.Position + Vector3.new(2.5, 0, 0), 1.5, true)
		if thorn.Parent ~= nil and Items.Vicious == nil and not Context.Cancelled then
			WalkTo(State.Humanoid, State.Root, thorn.Position, 1.5, true)
			WaitWhile(function()
				return not Context.Cancelled
					and State.Humanoid.Health > 0
					and Items.Vicious == nil
					and thorn.Parent ~= nil
			end, 2.0)
		end
	end

	if Items.Vicious == nil and thorn.Parent ~= nil and not Context.Cancelled then
		ignored_thorns[thorn] = os.clock() + THORN_FAIL_COOLDOWN
		console.Log(`Vicious: WaitingThorn in {field} did not wake, skipping for {THORN_FAIL_COOLDOWN}s`)
	end

	return Items.Vicious ~= nil
end

Manager.Add("vicious", function(_context)
	if not StateConfig.vicious then
		return true
	end

	const vicious = Items.Vicious
	if vicious and vicious.Instance.Parent and vicious.Root.Parent then
		if not Vicious.ShouldKill(vicious) then
			return true
		end

		const console = assert(State.Console)
		const label = `{if vicious.Gifted then "Gifted " else ""}Vicious Bee (Lvl {vicious.Lvl})`
		console.Status(true, "Killing", label)
		console.Log(`Vicious: Fighting {label} in {vicious.Field}`)

		local fight_field = vicious.Field
		SetField(fight_field, true)
		Manager.EnabledTasks.avoid_vicious = true

		local last_pos = vicious.Root.Position
		const options: Types.Context = {
			SkipConvert = true,
			SkipSprinklers = true,
			SkipMask = true,
			SkipMats = true,
		}

		while
			State.Active
			and StateConfig.autofarm
			and StateConfig.vicious
			and State.Humanoid.Health > 0
			and not Context.Cancelled
		do
			const active = Items.Vicious
			if not active or not active.Instance.Parent or not active.Root.Parent then
				break
			end

			last_pos = active.Root.Position
			const live_field = Vicious.ResolveField(last_pos, 45)
			if live_field and live_field ~= fight_field then
				fight_field = live_field
				SetField(fight_field, true)
			end

			Farm(options)
			Heartbeat:Wait()
		end

		if not Items.Vicious and State.Humanoid.Health > 0 and not Context.Cancelled then
			Combat.CollectLoot(last_pos, fight_field, 35, 3)
		end

		return false
	end

	if not Vicious.CanSearch() then
		return true
	end

	const thorn, thorn_field = find_waiting_thorn()
	if thorn and thorn_field then
		wake_thorn(thorn, thorn_field)
		return false
	end

	return true
end, { "Passive" })

const function refresh()
	table.clear(ignored_thorns)
	Manager.Cancel("vicious", StateConfig.vicious, State.Task1, "Cancelled", true)
end

refresh()
for _, key in
	{
		"vicious",
		"vicious_daily",
		"vicious_gifted",
		"vicious_ignore",
		"vicious_min",
		"vicious_max",
	}
do
	Config.OnChange(key, refresh)
end

return nil
