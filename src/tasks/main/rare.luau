const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Player = Services.LocalPlayer
const Heartbeat = Services.RunService.Heartbeat
const WaitWhile = Services.WaitWhile

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const SetField = Field.Set
const FindField = Field.Find

const Remotes = require("@s/remotes")
const Toys = require("@s/features/toys")
const FieldAvailable = require("@s/features/field_available")
const Combat = require("@s/features/combat")
const RBCMobsToggle = require("@s/listeners/hooks/rbc_mobs")

const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const Farm = require("@s/tasks").Farm

const CHECK_INTERVAL = 1
const CLOUD_RETRY = 15
const TOY_RETRY = 30

local next_check = 0
local cloud_retry_at = 0
local snowbear_retry_at = 0
local party_retry_at = 0

type PartyBucket = {
	read Name: string,
	read Bucket: Types.RbcMobsBucket,
}

const PARTY_BUCKETS: { PartyBucket } = {
	{ Name = "Party Mega Mechsquito", Bucket = Items.PartyMegaMech },
	{ Name = "Party Mechsquito", Bucket = Items.PartyMech },
	{ Name = "Party Cogturret", Bucket = Items.PartyCogTurret },
	{ Name = "Party Cogmower", Bucket = Items.PartyCog },
}

const function can_farm_windy(): boolean
	if not StateConfig.windy then
		return false
	end

	if StateConfig.windy_degrade and Combat.IsWindyDegraded() then
		return false
	end

	if Combat.GetWindyDailyKills() >= StateConfig.windy_max_kills then
		return false
	end

	return true
end

const function find_active_windy(): (Model?, BasePart?, string?, number?)
	for mob in Items.WindyMob do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		const lvl = tonumber(string.match(mob.Name, "%d+")) or 1
		if lvl < StateConfig.windy_min or lvl > StateConfig.windy_max then
			continue
		end

		const root = mob:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			continue
		end

		const field = FindField(root.Position)
		if field and FieldNames[field] and FieldAvailable(field) then
			return mob, root, field, lvl
		end
	end

	return nil, nil, nil, nil
end

const function collect_tornadoes(): Types.AvoidMap?
	local avoid: Types.AvoidMap?

	for _, child in workspace.Particles:GetChildren() do
		if string.find(child.Name, "Tornado", 1, true) then
			const part = if child:IsA("BasePart")
				then child
				elseif child:IsA("Model") then child.PrimaryPart or child:FindFirstChildWhichIsA("BasePart")
				else nil

			if part and part:IsA("BasePart") then
				const map = avoid or {}
				avoid = map
				map[part] = 18
			end
		end
	end

	return avoid
end

const function wake_windy_cloud(part: BasePart, field: string)
	const console = assert(State.Console)
	console.Status(true, "Waking Windy Bee in", field)
	SetField(field)

	if not Move(part.Position, "Windy Cloud") then
		if not Context.Cancelled then
			cloud_retry_at = os.clock() + CLOUD_RETRY
		end
		return
	end

	const end_time = os.clock() + 4
	while
		State.Active
		and StateConfig.autofarm
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and not next(Items.WindyMob)
		and part.Parent ~= nil
		and os.clock() < end_time
	do
		if not Walk.InAir(State.Character, State.Humanoid) then
			Walk.Jump()
		end
		Walk.MoveTowardFor(State.Humanoid, State.Root, part.Position, 0.4)
		Heartbeat:Wait()
	end

	State.Humanoid:Move(Vector3.zero, false)

	if not next(Items.WindyMob) and not Context.Cancelled then
		cloud_retry_at = os.clock() + CLOUD_RETRY
	end
end

const function find_active_snowbear(): (Model?, BasePart?, string?)
	for mob in Items.Snowbear do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		const root = mob:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			continue
		end

		const field = FindField(root.Position) or "Spider Field"
		if FieldNames[field] and FieldAvailable(field) then
			return mob, root, field
		end
	end

	return nil, nil, nil
end

const function fight_snowbear(context: Types.Context, mob: Model, snow_root: BasePart, field: string)
	const console = assert(State.Console)
	console.Status(true, "Killing", "Snowbear")
	SetField(field, true)

	local last_pos = snow_root.Position
	const options: Types.Context = {
		Origin = last_pos,
		Range = 40,
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
	}

	const end_time = os.clock() + 65
	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.snowbear
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and mob.Parent ~= nil
		and snow_root.Parent ~= nil
		and os.clock() < end_time
	do
		Combat.UseMaterials(context, "Snowbear")
		last_pos = snow_root.Position
		options.Origin = last_pos
		options.Avoid = { [snow_root] = 22 }

		Farm(options)
		Heartbeat:Wait()
	end

	if not mob.Parent and State.Humanoid.Health > 0 and not Context.Cancelled then
		console.Status(true, "Collecting", "Snowbear loot")
		Combat.CollectLoot(last_pos, field, 45, 5)
	end
end

const function summon_snowbear(): boolean
	if not Remotes.IsBeesmas or not StateConfig.snowbear or State.Bees < 5 or os.clock() < snowbear_retry_at then
		return false
	end

	const toy = workspace.Toys:FindFirstChild("Snowbear")
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	if not toy or not platform or not platform:IsA("BasePart") then
		return false
	end

	if Toys.GetCooldown("Snowbear", toy, Remotes.Cache()) > 0 then
		return false
	end

	const console = assert(State.Console)
	console.Status(true, "Summoning", "Snowbear")

	if not Move(platform.Position, "Snowbear") then
		if not Context.Cancelled then
			snowbear_retry_at = os.clock() + TOY_RETRY
		end
		return true
	end

	Remotes.Button("Toys", nil, Player, toy)
	WaitWhile(function()
		return not Context.Cancelled and State.Humanoid.Health > 0 and next(Items.Snowbear) == nil
	end, 4)

	if next(Items.Snowbear) == nil and not Context.Cancelled then
		snowbear_retry_at = os.clock() + TOY_RETRY
	end

	return true
end

const function find_party_target(): (Types.RbcMobsBucket?, number?, Vector3?, string?, string?)
	const player_pos = State.Root.Position
	const blacklist = StateConfig.roboparty_mobs_bl

	for _, group in PARTY_BUCKETS do
		if blacklist[group.Name] then
			continue
		end

		local best_id: number?
		local best_pos: Vector3?
		local best_field: string?
		local best_dist = math.huge

		for id, entry in group.Bucket do
			const pos = Combat.GetFlyingEntityPos(entry)
			if not pos then
				continue
			end

			const field = FindField(pos)
			if not field or not FieldNames[field] or not FieldAvailable(field) then
				continue
			end

			const d = DistanceSq(player_pos, pos)
			if d < best_dist then
				best_id = id
				best_pos = pos
				best_field = field
				best_dist = d
			end
		end

		if best_id and best_pos and best_field then
			return group.Bucket, best_id, best_pos, best_field, group.Name
		end
	end

	return nil, nil, nil, nil, nil
end

const function build_party_avoid(): Types.AvoidMap?
	local avoid: Types.AvoidMap?

	for _, bucket in { Items.PartyCog, Items.PartyCogTurret } do
		for _, entry in bucket do
			const pos = Combat.GetFlyingEntityPos(entry)
			if pos then
				const map = avoid or {}
				avoid = map
				map[pos] = 16
			end
		end
	end

	return avoid
end

const function fight_robo_party(context: Types.Context): boolean
	if not Remotes.IsBeesmas or not StateConfig.roboparty or not Combat.IsRoboPartyActive() then
		return false
	end

	const bucket, id, pos, field, label = find_party_target()
	if not bucket or not id or not pos or not field or not label then
		return false
	end

	const console = assert(State.Console)
	console.Status(true, "Killing", `{label} in {field}`)
	SetField(field, true)

	const is_cogmower = bucket == Items.PartyCog
	local last_pos = pos
	const options: Types.Context = {
		Origin = last_pos,
		Range = if is_cogmower then 26 else 25,
		CogAggro = is_cogmower or nil,
		CogAggroPos = if is_cogmower then last_pos else nil,
		NoFarm = is_cogmower or nil,
		HasteOnly = is_cogmower or nil,
		IgnoreTokenLink = is_cogmower or nil,
		SkipFlower = is_cogmower or nil,
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
	}

	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.roboparty
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and Combat.IsRoboPartyActive()
	do
		const entry = bucket[id]
		const current_pos = if entry then Combat.GetFlyingEntityPos(entry) else nil
		if not current_pos then
			break
		end

		const current_field = FindField(current_pos)
		if current_field and current_field ~= field then
			break
		end

		Combat.UseMaterials(context, "Robo Party")
		last_pos = current_pos
		options.Origin = current_pos
		if is_cogmower then
			options.CogAggroPos = current_pos
		end
		options.Avoid = build_party_avoid()

		Farm(options)
		Heartbeat:Wait()
	end

	if State.Humanoid.Health > 0 and not Context.Cancelled then
		Combat.CollectLoot(last_pos, field, 30, 2.5)
	end

	return true
end

const function spawn_robo_party(): boolean
	if
		not Remotes.IsBeesmas
		or not StateConfig.roboparty_spawn
		or Combat.IsRoboPartyActive()
		or os.clock() < party_retry_at
	then
		return false
	end

	const toy = workspace.Toys:FindFirstChild("Robo Party Cake")
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	const busy = if toy then toy:FindFirstChild("Busy") else nil

	if not toy or not platform or not platform:IsA("BasePart") or (busy and busy:IsA("BoolValue") and busy.Value) then
		return false
	end

	if Toys.GetCooldown("Robo Party Cake", toy, Remotes.Cache()) > 0 then
		return false
	end

	const console = assert(State.Console)
	console.Status(true, "Spawning", "Robo Party")

	if not Move(platform.Position, "Robo Party Cake") then
		if not Context.Cancelled then
			party_retry_at = os.clock() + TOY_RETRY
		end
		return true
	end

	Remotes.Button("Toys", nil, Player, toy)
	WaitWhile(function()
		return not Context.Cancelled and State.Humanoid.Health > 0 and not Combat.IsRoboPartyActive()
	end, 5)

	if not Combat.IsRoboPartyActive() and not Context.Cancelled then
		party_retry_at = os.clock() + TOY_RETRY
	end

	return true
end

Manager.Add("rare", function(context)
	if Remotes.IsBeesmas and StateConfig.snowbear then
		const snow_mob, snow_root, snow_field = find_active_snowbear()
		if snow_mob and snow_root and snow_field then
			fight_snowbear(context, snow_mob, snow_root, snow_field)
			return false
		end
	end

	if fight_robo_party(context) then
		return false
	end

	if can_farm_windy() then
		const mob, windy_root, field, lvl = find_active_windy()
		if mob and windy_root and field and lvl then
			const console = assert(State.Console)
			console.Status(true, "Killing", `Windy Bee (Lvl {lvl}) in {field}`)
			SetField(field, true)

			local last_pos = windy_root.Position
			const options: Types.Context = {
				Origin = last_pos,
				Range = 45,
				SkipConvert = true,
				SkipSprinklers = true,
				SkipMask = true,
				SkipMats = true,
			}

			while
				State.Active
				and StateConfig.autofarm
				and can_farm_windy()
				and State.Humanoid.Health > 0
				and not Context.Cancelled
				and mob.Parent ~= nil
				and Items.WindyMob[mob] ~= nil
				and windy_root.Parent ~= nil
			do
				const pos = windy_root.Position
				const current_field = FindField(pos)
				if current_field and current_field ~= field then
					break
				end

				last_pos = pos
				options.Origin = pos
				options.Avoid = collect_tornadoes()

				Farm(options)
				Heartbeat:Wait()
			end

			if StateConfig.windy and State.Humanoid.Health > 0 and not Context.Cancelled then
				console.Status(true, "Collecting", "Windy Bee loot")
				Combat.CollectLoot(last_pos, field, nil, 6)
			end

			return false
		end
	end

	if os.clock() < next_check then
		return true
	end

	if summon_snowbear() then
		return false
	end

	if spawn_robo_party() then
		return false
	end

	if can_farm_windy() and os.clock() >= cloud_retry_at then
		const cloud_part, cloud_field = Combat.FindWindyCloud()
		if cloud_part and cloud_field and FieldNames[cloud_field] and FieldAvailable(cloud_field) then
			wake_windy_cloud(cloud_part, cloud_field)
			return false
		end
	end

	next_check = os.clock() + CHECK_INTERVAL
	return true
end, { "Passive" })

const function refresh()
	next_check = 0
	cloud_retry_at = 0
	snowbear_retry_at = 0
	party_retry_at = 0

	RBCMobsToggle()

	const enabled = StateConfig.windy
		or (Remotes.IsBeesmas and (StateConfig.snowbear or StateConfig.roboparty or StateConfig.roboparty_spawn))
	Manager.Cancel("rare", enabled, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("windy", refresh)
Config.OnChange("snowbear", refresh)
Config.OnChange("roboparty", refresh)
Config.OnChange("roboparty_spawn", refresh)
return nil
