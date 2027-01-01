const Manager = require("@s/core/manager")
const State = require("@s/state")

const QuestTasks = require("@s/features/quests").State.Tasks
const Bucket = require("@s/listeners/state").Items.Bloom
const StateConfig = require("@s/core/config").Values

const GetField = require("@s/listeners/get_item_field")
const FarmParticle = require("@s/movement").FarmParticle
const Hit = require("@s/tasks/farm/utils/hit")

const function get_bloom_prio(petals: { string }?, quest_blooms: boolean?, quest_color: string?): number?
	if not petals or #petals == 0 then
		return 0
	end

	local best: number? = nil
	for _, petal in petals do
		const key = string.lower(petal)
		if quest_color and key == quest_color then
			return 100
		end

		if not StateConfig[`blooms_{key}`] then
			continue
		end

		const raw_prio = StateConfig[`blooms_{key}_prio`]
		const prio = if type(raw_prio) == "number" then raw_prio else 1

		if not best or prio > best then
			best = prio
		end
	end

	if not best and quest_blooms then
		return 0
	end

	return best
end

Manager.Add("blooms", function(context)
	if not next(Bucket) then
		Manager.EnabledTasks.blooms = nil
		return true
	end

	if not StateConfig.blooms and not QuestTasks.Blooms then
		return true
	end

	-- stylua: ignore start
	const field = State.FieldName
	if not field then return false end
	-- stylua: ignore end

	const root = State.Root
	const start_pos = root.Position
	const quest_blooms = QuestTasks.Blooms
	const quest_color = QuestTasks.PetalColor
	local nearest: Vector3?
	local nearestd: number?
	local best_prio = -1

	for i, data in Bucket do
		const pos = data.Position

		if GetField(pos, data, Bucket, i) ~= field then
			continue
		end

		const prio = get_bloom_prio(data.Petals, quest_blooms, quest_color)
		if not prio then
			continue
		end

		const dx = pos.X - start_pos.X
		const dz = pos.Z - start_pos.Z
		const distance = dx * dx + dz * dz

		if
			prio < best_prio
			or (prio == best_prio and nearestd and distance >= nearestd)
			or context.Avoid and Hit(context.Avoid, start_pos, pos)
		then
			continue
		end

		nearest = pos
		best_prio = prio
		nearestd = distance
	end

	if nearest then
		if context.QuestFocus and nearestd and nearestd > 100 then
			if not FarmParticle(nearest, 8) then
				return false
			end
		end

		context.Origin = nearest
		context.Range = if context.QuestFocus then 12 else 25
	end

	return true
end, { "Avoid", "NoFarm", "Range", "Origin", "Passive" })
return nil
