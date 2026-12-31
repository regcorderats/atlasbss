const Manager = require("@s/core/manager")
const State = require("@s/state")

const FarmParticle = require("@s/movement").FarmParticle
const CheckRange = require("@s/tasks/farm/utils/check_range")
const Hit = require("@s/tasks/farm/utils/hit")
const GetBuffTile = require("@s/remotes").GetBuffTile

const Items = require("@s/listeners/state").Items
const Bucket = Items.Field
const TokensIdMap = Items.TokensIdMap

const BUFF_MAX_STACKS: { [string]: number? } = {
	Precision = 10,
	Focus = 10,
	["Red Boost"] = 10,
	["Blue Boost"] = 10,
}

Manager.Add("prio_token", function(context)
	const field_name = State.FieldName
	const field = if field_name then Bucket[field_name] else nil

	if not field then
		return false
	end

	const root = State.Root
	const start_pos = root.Position

	const speed = State.Humanoid.WalkSpeed
	const now = os.clock()

	local id_bucket
	local id, nearest, nearestd

	const bucket_sticker = field.Sticker
	for i, pos in bucket_sticker do
		if not context.IgnoreHeight and math.abs(pos.Y - start_pos.Y) > 6 then
			continue
		end

		const dx = pos.X - start_pos.X
		const dz = pos.Z - start_pos.Z
		const distance = dx * dx + dz * dz

		if
			nearestd and distance >= nearestd
			or context.XFlame and not CheckRange(pos, context.Origin, context.Range)
			or context.Avoid and Hit(context.Avoid, start_pos, pos)
		then
			continue
		end

		const token = TokensIdMap[i]
		if token and token.End - now - 0.5 < math.sqrt(distance) / speed then
			continue
		end

		id_bucket = bucket_sticker
		id = i
		nearest = pos
		nearestd = distance
	end

	const loot_only = context.LootOnly
	const bucket_prio = field.PriorityToken
	const bucket_items = field.ItemToken

	for i, pos in bucket_prio do
		if loot_only and not bucket_items[i] then
			continue
		end

		if not context.IgnoreHeight and math.abs(pos.Y - start_pos.Y) > 6 then
			continue
		end

		const dx = pos.X - start_pos.X
		const dz = pos.Z - start_pos.Z
		const distance = dx * dx + dz * dz

		if
			nearestd and distance >= nearestd
			or context.XFlame and not CheckRange(pos, context.Origin, context.Range)
			or context.Avoid and Hit(context.Avoid, start_pos, pos)
		then
			continue
		end

		const token = TokensIdMap[i]
		if token and token.End - now - 0.5 < math.sqrt(distance) / speed then
			continue
		end

		id_bucket = bucket_prio
		id = i
		nearest = pos
		nearestd = distance
	end

	if not context.IgnorePrioBuff then
		const bucket_buff = field.BuffToken
		local best_score: number?
		local buff_dist: number?

		const server_time = workspace:GetServerTimeNow()
		const prio_dist = nearestd

		for i, data in bucket_buff do
			const pos = data.Pos
			if not context.IgnoreHeight and math.abs(pos.Y - start_pos.Y) > 6 then
				continue
			end

			const dx = pos.X - start_pos.X
			const dz = pos.Z - start_pos.Z
			const distance = dx * dx + dz * dz

			if prio_dist and distance >= prio_dist then
				continue
			end

			const tile = GetBuffTile(data.Name)
			const time_left = if tile then (tile.TimerDur - (server_time - tile.TimerStart)) else 0
			const combo = if tile then (tile.Combo or 0) else 0
			const max_stacks = BUFF_MAX_STACKS[data.Name]
			const needs_stack = max_stacks ~= nil and combo < max_stacks

			if not needs_stack and time_left > 6 then
				continue
			end

			if
				not CheckRange(pos, context.Origin, context.Range)
				or context.Avoid and Hit(context.Avoid, start_pos, pos)
			then
				continue
			end

			const token = TokensIdMap[i]
			if token and token.End - now - 0.5 < math.sqrt(distance) / speed then
				continue
			end

			-- Lower score = higher urgency: expiring buffs (<6s) first, then unmaxed stack buffs (Precision first)
			local score: number
			if time_left <= 6 then
				score = if tile and tile.TimerDur > 0 then (time_left / tile.TimerDur) else 0
			elseif data.Name == "Precision" then
				score = 1 + combo / 100
			else
				score = 2 + (if max_stacks then combo / max_stacks else 0)
			end

			if best_score and (score > best_score or score == best_score and buff_dist and distance >= buff_dist) then
				continue
			end

			best_score = score
			buff_dist = distance

			id_bucket = bucket_buff
			id = i
			nearest = pos
			nearestd = distance
		end
	end

	return if nearest and id then FarmParticle(nearest, 2.4, id_bucket, id, true) else true
end, { "IgnorePrio" })

Manager.EnabledTasks.prio_token = true
return nil
