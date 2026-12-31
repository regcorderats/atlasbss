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

	local id: Instance?
	local best: Types.Puffshroom?

	for instance, data in Bucket do
		if not instance.Parent then
			Bucket[instance] = nil
			continue
		end

		if Puffshrooms.IsAllowed(data) and (not best or Puffshrooms.IsBetter(data, best, cur_field, origin)) then
			id = instance
			best = data
		end
	end

	return id, best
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

const function has_matching_loot(bucket: Types.FieldBucket, wl: { [string]: boolean? }?): (boolean, boolean)
	const id_map = Items.TokensIdMap
	const has_sticker = next(bucket.Sticker) ~= nil and (not wl or wl.Sticker == true)

	if not wl then
		return has_sticker, has_sticker or next(bucket.ItemToken) ~= nil
	end

	if has_sticker then
		return true, true
	end

	for id in bucket.ItemToken do
		const token = id_map[id]
		if token and token.ItemKey and wl[token.ItemKey] then
			return false, true
		end
	end

	if wl.Treat then
		for id in bucket.TreatToken do
			const token = id_map[id]
			if token and token.ItemKey == "Treat" then
				return false, true
			end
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
		IgnorePrioBuff = true,
		IgnoreTokenLink = true,
	}

	const bucket = assert(Items.Field[data.Field])
	const start_time = os.clock()
	const end_time = start_time + 5
	local last_loot: number? = nil

	while not Context.Cancelled and os.clock() < end_time and RunService.Heartbeat:Wait() do
		const sticker_loot, any_loot = has_matching_loot(bucket, wl)
		options.Range = if sticker_loot then nil else 25

		if any_loot then
			last_loot = os.clock()
		else
			const seen = last_loot
			if seen and os.clock() - seen > (if wl then 0.8 else 2) then
				break
			elseif not seen and wl and os.clock() - start_time > 1.5 then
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
		PuffLootPriority = if StateConfig.puffs_loot and StateConfig.puffs_loot_filter
			then StateConfig.puffs_loot_items
			else nil,
	}

	while instance.Parent and not Context.Cancelled and RunService.Heartbeat:Wait() do
		const physical_field = FindField(State.Root.Position)

		-- While still traveling to another field, re-check if a strictly better puffshroom is available
		if physical_field ~= data.Field then
			if not Puffshrooms.IsAllowed(data) then
				Items.PuffshroomCurrent = nil
				return
			end

			const better_inst, better_data = get_best_puff()
			if better_inst and better_data and better_inst ~= instance then
				Items.PuffshroomCurrent = better_inst
				return
			end
		elseif get_distance(data.Pos) > 400 then
			FarmParticle(data.Pos, 12)
			if Context.Cancelled or not instance.Parent then
				break
			end
		end

		Farm(options)
	end

	if Context.Cancelled then
		return
	end

	Items.PuffshroomCurrent = nil
	Items.PuffshroomLooting = true
	collect_loot(data)
	Items.PuffshroomLooting = nil
end

Manager.Add("puffshrooms", function()
	const sync = Items.PuffshroomSync
	if sync then
		sync()
	end

	if not next(Bucket) and not next(Spores) then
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
