const Types = require("@s/types")
const Manager = require("@s/core/manager")

const State = require("@s/state")
const Context = State.Context

const StateConfig = require("@s/core/config").State
const RunService = require("@s/services").RunService

const Quests = require("@s/features/quests")
const Puffshrooms = require("@s/features/puffshrooms")

const Field = require("@s/movement/field")
const SetField = Field.Set
const FindField = Field.Find
const FarmParticle = require("@s/movement").FarmParticle
const GroundY = require("@s/movement/walk").GroundY
const CheckRange = require("@s/tasks/farm/utils/check_range")
const Farm = require("@s/tasks").Farm

const Items = require("@s/listeners/state").Items
const Bucket = Items.Puffshroom
const Spores = Items.PuffshroomSpore

const function get_distance(pos: Vector3): number
	const start_pos = State.Root.Position
	const dx = pos.X - start_pos.X
	const dz = pos.Z - start_pos.Z
	return dx * dx + dz * dz
end

const function get_best_puff(): (Instance?, Types.Puffshroom?)
	const sync = Items.PuffshroomSync
	if sync then
		sync()
	end

	const origin = State.Root.Position
	const cur_field = FindField(origin) or State.FieldName
	const committed = Puffshrooms.GetCommittedField()

	local committed_id: Instance?
	local committed_best: Types.Puffshroom?
	local any_id: Instance?
	local any_best: Types.Puffshroom?

	for instance, data in Bucket do
		if not instance.Parent then
			Bucket[instance] = nil
			continue
		end

		if not Puffshrooms.IsAllowed(data) then
			continue
		end

		if committed and data.Field == committed then
			if not committed_best or Puffshrooms.IsBetter(data, committed_best, committed, origin) then
				committed_id = instance
				committed_best = data
			end
		end

		if not any_best or Puffshrooms.IsBetter(data, any_best, cur_field, origin) then
			any_id = instance
			any_best = data
		end
	end

	-- Stay in the committed field until every allowed puffshroom in it is cleared
	if committed_id and committed_best then
		return committed_id, committed_best
	end

	if any_id and any_best then
		Puffshrooms.SetCommittedField(any_best.Field)
		return any_id, any_best
	end

	Puffshrooms.SetCommittedField(nil)
	return nil, nil
end

const function get_spore_field(): string?
	local field: string?
	local best_rank = -1
	local nearestd: number?
	const cur_field = FindField(State.Root.Position) or State.FieldName

	for pos, data in Spores do
		if not Puffshrooms.IsFieldAllowed(data.Field) then
			continue
		end

		const rank = if Puffshrooms.IsPriorityField(data.Field)
			then 2
			elseif cur_field and data.Field == cur_field then 1
			else 0
		const distance = get_distance(pos)

		if rank > best_rank or (rank == best_rank and (not nearestd or distance < nearestd)) then
			field = data.Field
			best_rank = rank
			nearestd = distance
		end
	end

	return field
end

const LOOT_EDGE_RANGE = 45

const function is_token_reachable(
	id: number,
	pos: Vector3,
	origin: Vector3?,
	range: number?,
	start_pos: Vector3,
	ref_y: number,
	speed: number,
	now: number
): boolean
	if math.abs(pos.Y - ref_y) > 6 then
		return false
	end

	if not CheckRange(pos, origin, range) then
		return false
	end

	const token = Items.TokensIdMap[id]
	if token then
		const dx = pos.X - start_pos.X
		const dz = pos.Z - start_pos.Z
		if token.End - now - 0.5 < math.sqrt(dx * dx + dz * dz) / speed then
			return false
		end
	end

	return true
end

const function bucket_has_matching_loot(
	bucket: Types.FieldBucket,
	wl: { [string]: boolean? }?,
	origin: Vector3?,
	range: number?,
	start_pos: Vector3,
	ref_y: number,
	speed: number,
	now: number
): (boolean, boolean)
	const id_map = Items.TokensIdMap

	if not wl or wl.Sticker == true then
		for id, pos in bucket.Sticker do
			if is_token_reachable(id, pos, nil, nil, start_pos, ref_y, speed, now) then
				return true, true
			end
		end
	end

	for id, pos in bucket.ItemToken do
		const token = id_map[id]
		if wl and (not token or not token.ItemKey or not wl[token.ItemKey]) then
			continue
		end

		if is_token_reachable(id, pos, origin, range, start_pos, ref_y, speed, now) then
			return false, true
		end
	end

	if not wl or wl.Treat == true then
		for id, pos in bucket.TreatToken do
			const token = id_map[id]
			if not token or token.ItemKey ~= "Treat" then
				continue
			end

			if is_token_reachable(id, pos, origin, range, start_pos, ref_y, speed, now) then
				return false, true
			end
		end
	end

	return false, false
end

const function has_matching_loot(
	field_bucket: Types.FieldBucket,
	none_bucket: Types.FieldBucket?,
	wl: { [string]: boolean? }?,
	origin: Vector3
): (boolean, boolean)
	const start_pos = State.Root.Position
	const ref_y = GroundY(start_pos)
	const speed = math.max(1, State.Humanoid.WalkSpeed)
	const now = os.clock()

	const s1, a1 = bucket_has_matching_loot(field_bucket, wl, origin, nil, start_pos, ref_y, speed, now)
	if a1 then
		return s1, true
	end

	if none_bucket and none_bucket ~= field_bucket then
		const s2, a2 = bucket_has_matching_loot(none_bucket, wl, origin, LOOT_EDGE_RANGE, start_pos, ref_y, speed, now)
		if a2 then
			return s2, true
		end
	end

	return false, false
end

const function collect_loot(data: Types.Puffshroom)
	if not StateConfig.puffs_loot then
		return
	end

	const wl = if StateConfig.puffs_loot_filter then StateConfig.puffs_loot_items else nil
	const options: Types.Context = {
		Origin = data.Pos,
		SkipFlower = true,

		NoFarm = true,
		LootOnly = true,
		LootWhitelist = wl,
		IncludeNoneField = true,
		LootEdgeRange = LOOT_EDGE_RANGE,
		IgnorePrioBuff = true,
		IgnoreTokenLink = true,
	}

	const bucket = assert(Items.Field[data.Field])
	const none_bucket = Items.Field.None
	const start_time = os.clock()
	const end_time = start_time + 4.5
	local last_loot: number? = nil

	while not Context.Cancelled and os.clock() < end_time and RunService.Heartbeat:Wait() do
		const _, any_loot = has_matching_loot(bucket, none_bucket, wl, data.Pos)
		options.IgnoreTokenLink = not any_loot

		if any_loot then
			last_loot = os.clock()
		else
			const seen = last_loot
			if seen and os.clock() - seen > 0.35 then
				break
			elseif not seen and os.clock() - start_time > 0.65 then
				break
			end
		end

		Farm(options)
	end
end

const function farm_puff(instance: Instance, data: Types.Puffshroom)
	Puffshrooms.RefreshData(data)
	const console = assert(State.Console)
	console.Status(
		nil,
		`Farming lvl {Puffshrooms.GetLevel(data)} {string.lower(data.RarityName)} puffshroom in {data.Field}`
	)
	SetField(data.Field, true)

	const options: Types.Context = {
		OneSprinkler = true,
		SkipOverlap = true,
		Origin = data.Pos,
		Range = 25,
		PuffLootPriority = if StateConfig.puffs_loot
			then (if StateConfig.puffs_loot_filter then StateConfig.puffs_loot_items else true)
			else nil,
	}

	local reached_field = FindField(State.Root.Position) == data.Field

	while instance.Parent and not Context.Cancelled and RunService.Heartbeat:Wait() do
		const physical_field = FindField(State.Root.Position)

		-- While still traveling to the committed field, only bail if this target disappeared/became invalid
		-- (never jump away to another field just because a different puffshroom spawned elsewhere).
		if physical_field ~= data.Field then
			if not Puffshrooms.IsAllowed(data) then
				Items.PuffshroomCurrent = nil
				return
			end
		else
			reached_field = true
			if get_distance(data.Pos) > 400 then
				FarmParticle(data.Pos, 12)
				if Context.Cancelled or not instance.Parent then
					break
				end
			end
		end

		Farm(options)
	end

	if Context.Cancelled then
		if FindField(State.Root.Position) ~= data.Field then
			Puffshrooms.SetCommittedField(nil)
		end
		return
	end

	Items.PuffshroomCurrent = nil
	if reached_field then
		Items.PuffshroomLooting = true
		collect_loot(data)
		Items.PuffshroomLooting = nil
	end
end

Manager.Add("puffshrooms", function()
	const sync = Items.PuffshroomSync
	if sync then
		sync()
	end

	if not next(Bucket) and not next(Spores) then
		Puffshrooms.SetCommittedField(nil)
		Manager.EnabledTasks.puffshrooms = nil
		return true
	end

	if StateConfig.quest_enabled and StateConfig.quest_puffs then
		Quests.Refresh()
	end

	local current = Items.PuffshroomCurrent
	local data = if current and current.Parent then Bucket[current] else nil

	if not data or not Puffshrooms.IsAllowed(data) then
		current, data = get_best_puff()
		Items.PuffshroomCurrent = current
	else
		Puffshrooms.SetCommittedField(data.Field)
	end

	if current and data then
		farm_puff(current, data)
		return false
	end

	--wait for the puff to spawn
	const field = get_spore_field()

	if field then
		SetField(field, true)
		return "farm"
	end

	return true
end)
return nil
