const Manager = require("@s/core/manager")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const FarmParticle = require("@s/movement").FarmParticle
const GroundY = require("@s/movement/walk").GroundY
const CheckRange = require("@s/tasks/farm/utils/check_range")
const Hit = require("@s/tasks/farm/utils/hit")
const GetBuffTile = require("@s/remotes").GetBuffTile

const Items = require("@s/listeners/state").Items
const Bucket = Items.Field
const TokensIdMap = Items.TokensIdMap

const CoreStats = require("@s/services").LocalPlayer.CoreStats
const Pollen = CoreStats.Pollen
const Capacity = CoreStats.Capacity

const LINK_TOKEN_THRESHOLD = 6

const BUFF_MAX_STACKS: { [string]: number? } = {
	Precision = 10,
	Focus = 10,
	["Red Boost"] = 10,
	["Blue Boost"] = 10,
}

const function get_buff_state(name: string, server_time: number): (number, number)
	const tile = GetBuffTile(name)
	if not tile then
		return 0, 0
	end
	return tile.Combo or 0, math.max(0, tile.TimerDur - (server_time - tile.TimerStart))
end

const function should_prio_precise_at_10x(field: any, server_time: number): boolean
	if not StateConfig.precise_smart_10x then
		return false
	end

	-- 1. Bag needs Precise Crosshair conversion
	if StateConfig.convert_precise_stand then
		const bag_pct = Pollen.Value / math.max(1, Capacity.Value) * 100
		if bag_pct >= StateConfig.convert_precise_stand_at then
			return true
		end
	end

	-- 2. Many tokens on field -> treat Target Practice like a Token Link
	local count = 0
	for _ in field.Token do
		count += 1
	end
	for _ in field.PriorityToken do
		count += 1
	end
	for _ in field.BuffToken do
		count += 1
	end
	if count >= LINK_TOKEN_THRESHOLD then
		return true
	end

	-- 3. Need Precise Mark stacks
	if StateConfig.precise_mark then
		local marks = 0
		for _ in Items.PreciseMark do
			marks += 1
		end
		if marks < 3 then
			return true
		end
	end

	-- 4. Need Red Boost or Focus stacks (Precise targets spawn Focus + Red Boost)
	const red_combo, red_rem = get_buff_state("Red Boost", server_time)
	if red_combo < 10 or red_rem <= 8 then
		return true
	end

	const focus_combo, focus_rem = get_buff_state("Focus", server_time)
	if focus_combo < 10 or focus_rem <= 8 then
		return true
	end

	return false
end

Manager.Add("prio_token", function(context)
	const field_name = State.FieldName
	const field = if field_name then Bucket[field_name] else nil

	if not field then
		return false
	end

	const root = State.Root
	const start_pos = root.Position
	const ref_y = GroundY(start_pos)

	const speed = State.Humanoid.WalkSpeed
	const now = os.clock()

	local id_bucket
	local id, nearest, nearestd

	if context.HasteOnly then
		const server_time = workspace:GetServerTimeNow()
		const haste_combo, haste_rem = get_buff_state("Haste", server_time)
		if haste_combo < 10 or haste_rem <= 6 then
			for _, hb in { field.Token, field.PriorityToken } do
				for i, pos in hb do
					const token = TokensIdMap[i]
					if not token or not token.IsHaste then
						continue
					end

					if not context.IgnoreHeight and math.abs(pos.Y - ref_y) > 6 then
						continue
					end

					const dx = pos.X - start_pos.X
					const dz = pos.Z - start_pos.Z
					const distance = dx * dx + dz * dz

					if
						nearestd and distance >= nearestd
						or context.Origin and context.Range and not CheckRange(pos, context.Origin, context.Range)
						or context.Avoid and Hit(context.Avoid, start_pos, pos)
					then
						continue
					end

					if token.End - now - 0.5 < math.sqrt(distance) / speed then
						continue
					end

					id_bucket = hb
					id = i
					nearest = pos
					nearestd = distance
				end
			end
		end

		return if nearest and id then FarmParticle(nearest, 2.4, id_bucket, id, true) else true
	end

	const loot_wl = context.LootWhitelist
	const bucket_sticker = field.Sticker
	if not loot_wl or loot_wl.Sticker then
		for i, pos in bucket_sticker do
			if not context.IgnoreHeight and math.abs(pos.Y - ref_y) > 6 then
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
	end

	const loot_only = context.LootOnly
	const bucket_prio = field.PriorityToken
	const bucket_items = field.ItemToken

	for i, pos in bucket_prio do
		if loot_only and not bucket_items[i] then
			continue
		end

		const token = TokensIdMap[i]
		if loot_wl and (not token or not token.ItemKey or not loot_wl[token.ItemKey]) then
			continue
		end

		if not context.IgnoreHeight and math.abs(pos.Y - ref_y) > 6 then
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

		if token and token.End - now - 0.5 < math.sqrt(distance) / speed then
			continue
		end

		id_bucket = bucket_prio
		id = i
		nearest = pos
		nearestd = distance
	end

	const puff_prio = context.PuffLootPriority
	if puff_prio and not loot_only then
		const puff_wl = if type(puff_prio) == "table" then puff_prio else nil
		const puff_buckets: { { [number]: Vector3? } } = { bucket_items }
		if not puff_wl or puff_wl.Treat then
			table.insert(puff_buckets, field.TreatToken)
		end

		for _, pb in puff_buckets do
			for i, pos in pb do
				const token = TokensIdMap[i]
				if not token then
					continue
				end

				if pb == field.TreatToken and token.ItemKey ~= "Treat" then
					continue
				end

				if puff_wl and (not token.ItemKey or not puff_wl[token.ItemKey]) then
					continue
				end

				if not context.IgnoreHeight and math.abs(pos.Y - ref_y) > 6 then
					continue
				end

				const dx = pos.X - start_pos.X
				const dz = pos.Z - start_pos.Z
				const distance = dx * dx + dz * dz

				if nearestd and distance >= nearestd or context.Avoid and Hit(context.Avoid, start_pos, pos) then
					continue
				end

				if token.End - now - 0.5 < math.sqrt(distance) / speed then
					continue
				end

				id_bucket = pb
				id = i
				nearest = pos
				nearestd = distance
			end
		end
	end

	if not context.IgnorePrioBuff then
		const bucket_buff = field.BuffToken
		local best_score: number?
		local buff_dist: number?

		const server_time = workspace:GetServerTimeNow()
		const prio_dist = nearestd
		local precise_10x_useful: boolean? = nil

		for i, data in bucket_buff do
			const pos = data.Pos
			if not context.IgnoreHeight and math.abs(pos.Y - ref_y) > 6 then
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
			const refresh_window = if data.Name == "Precision" then StateConfig.precise_refresh_sec else 6

			local useful_at_max = false
			if data.Name == "Precision" and not needs_stack and time_left > refresh_window then
				if precise_10x_useful == nil then
					precise_10x_useful = should_prio_precise_at_10x(field, server_time)
				end
				useful_at_max = precise_10x_useful == true
			end

			if not needs_stack and not useful_at_max and time_left > refresh_window then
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

			-- Lower score = higher urgency: expiring buffs first, then unmaxed stack buffs, then smart 10x Precise
			local score: number
			if time_left <= refresh_window then
				score = if tile and tile.TimerDur > 0 then (time_left / tile.TimerDur) else 0
			elseif data.Name == "Precision" and needs_stack then
				score = 1 + combo / 100
			elseif needs_stack then
				score = 2 + (if max_stacks then combo / max_stacks else 0)
			else
				score = 3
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
