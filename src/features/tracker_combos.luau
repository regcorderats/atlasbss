-- Hive Combos, Passives (PlayerAbilityEvent / Star Saw), Pentamarks & Petals tracking
const Types = require("@s/types")
const Services = require("@s/services")
const Player = Services.LocalPlayer
const Remotes = require("@s/remotes")

type HiveComboRow = Types.HiveComboRow
type PassiveComboRow = Types.PassiveComboRow
type PetalTrackRow = Types.PetalTrackRow

type TrackedHiveCombo = {
	Name: string,
	DisplayName: string,
	Color: Color3,
	IsConditional: boolean,
	ConditionLabel: string,
	Signals: { [string]: boolean },
	Description: string,
	Triggers: number,
	LastTriggered: number?,
	LastSignalClock: number,
}

type TrackedPassive = {
	Name: string,
	Triggers: number,
	Progress: number,
	MaxProgress: number,
	CooldownUntil: number,
	LastTriggered: number?,
}

type TrackedMark = {
	Pos: Vector3,
	Radius: number,
}

type TrackedTriangulate = {
	Start: number,
	End: number,
	RootPos: Vector3,
	Part1: BasePart,
	EntityID: number?,
	MarksCaught: number,
	Credited: boolean,
}

type LivePetalInfo = {
	Color: string,
	Expires: number,
}

const PETAL_FALLBACK_COLORS: { [string]: Color3 } = {
	Red = Color3.fromRGB(249, 34, 34),
	Blue = Color3.fromRGB(33, 66, 249),
	White = Color3.fromRGB(249, 249, 249),
	Green = Color3.fromRGB(35, 232, 5),
	Black = Color3.fromRGB(58, 60, 68),
	Yellow = Color3.fromRGB(238, 204, 79),
	Scarlet = Color3.fromRGB(171, 19, 19),
	Cyan = Color3.fromRGB(29, 196, 222),
	Grey = Color3.fromRGB(127, 127, 127),
	Violet = Color3.fromRGB(124, 68, 207),
	Pink = Color3.fromRGB(255, 130, 201),
	Merigold = Color3.fromRGB(218, 168, 28),
	Periwinkle = Color3.fromRGB(150, 156, 236),
}

local paused = false

const active_hive_combos: { [string]: TrackedHiveCombo } = {}
const hive_combo_order: { string } = {}
const signal_to_combos: { [string]: { TrackedHiveCombo } } = {}
local last_hive_combo_sync = 0

const tracked_passives: { [string]: TrackedPassive } = {}
const passive_order: { string } = {}
local star_saw_active_until = 0
local star_saw_progress_known = false

-- Last known collectible totals for computing exact token deltas
const last_collectible_totals: { [string]: number } = {}
local collectibles_initialized = false

-- Exact Pentamarks detector state (live marks + local Triangulate + Star Shower guard)
const tracked_marks: { [number]: TrackedMark } = {}
const recent_triangulates: { TrackedTriangulate } = {}
local star_shower_until = 0

-- Exact Petals Caught tracking (PluckedPetal ID -> Color + PetalCollected server event)
const live_petals: { [number]: LivePetalInfo } = {}
const petals_by_color: { [string]: number } = {}
local total_petals_caught = 0
local live_petal_count = 0

const function SetPaused(state: boolean)
	paused = state
end

const function resolve_petal_color3(color_name: string): Color3
	const ptypes = Remotes.PetalTypes
	if type(ptypes) == "table" then
		const entry = ptypes[color_name]
		if type(entry) == "table" and typeof(entry.Color) == "Color3" then
			-- Slightly brighten pure-black petal swatch so it stays visible on dark UI cards
			if color_name == "Black" then
				return Color3.fromRGB(58, 60, 68)
			end
			return entry.Color
		end
	end
	return PETAL_FALLBACK_COLORS[color_name] or Color3.fromRGB(255, 150, 210)
end

-- =============================================================================
-- HIVE COMBO CLASSIFICATION & EXACT TRIGGER DETECTORS
-- =============================================================================
-- Only combos with an actual distinct trigger mechanic (e.g. Pentamarks: 5+ Marks
-- in Triangulate -> Shooting Star) are counted as triggered combos. Static /
-- buff-scaling combos (Mythic Trio, Red Faction, Walk On The Wild Side, etc.)
-- remain "Always Active" instead of fake-counting token/buff events.

const function describe_hive_combo(def: any): string
	const parts: { string } = {}
	if type(def.Display) == "string" and def.Display ~= "" then
		table.insert(parts, def.Display)
	end

	const ok, lines = pcall(function()
		const HiveComboText = require(game:GetService("ReplicatedStorage").HiveComboText :: any) :: any
		return HiveComboText.GetLines(def, false)
	end)
	if ok and type(lines) == "table" then
		for _, line in lines do
			if type(line) == "table" and type(line.Text) == "string" then
				table.insert(parts, line.Text)
			end
		end
	end

	return table.concat(parts, "\n")
end

const function classify_hive_combo(name: string, def: any): (boolean, string, { [string]: boolean }, string)
	const desc = describe_hive_combo(def)
	const low_name = string.lower(name)
	const low = string.lower(`{name}\n{desc}`)

	const signals: { [string]: boolean } = {
		[`alert:{low_name}`] = true,
	}

	-- Exact mechanic detector: Pentamarks (5+ Marks inside Triangulate -> Shooting Star)
	if
		string.find(low_name, "pentamark", 1, true)
		or (string.find(low, "shooting star", 1, true) and string.find(low, "triangulate", 1, true))
	then
		signals["combo:Pentamarks"] = true
		return true, "5+ Marks -> Shooting Star", signals, desc
	end

	return false, "Always Active", signals, desc
end

const function rebuild_signal_index()
	table.clear(signal_to_combos)
	for _, cname in hive_combo_order do
		const row = active_hive_combos[cname]
		if row then
			for sig in row.Signals do
				local bucket = signal_to_combos[sig]
				if not bucket then
					bucket = {}
					signal_to_combos[sig] = bucket
				end
				table.insert(bucket, row)
			end
		end
	end
end

const function SyncHiveCombos(force: boolean?)
	const now = os.clock()
	if not force and now - last_hive_combo_sync < 5 then
		return
	end
	last_hive_combo_sync = now

	const data = Remotes.Cache()
	const hc_data = data and (data :: any).HiveCombos
	const active_list = if type(hc_data) == "table" and type(hc_data.Active) == "table" then hc_data.Active else nil

	const seen: { [string]: boolean } = {}
	table.clear(hive_combo_order)

	if active_list then
		for _, saved in active_list do
			const raw_name = if type(saved) == "table" then (saved :: any).Name else nil
			if type(raw_name) == "string" and not seen[raw_name] then
				const name: string = raw_name
				seen[name] = true
				table.insert(hive_combo_order, name)

				const ok_def, def = pcall(Remotes.HiveCombos.Get, name)
				const resolved: any = if ok_def and type(def) == "table" then def else nil
				const display_name: string = if resolved and type(resolved.PlainName) == "string"
					then resolved.PlainName
					elseif resolved and type(resolved.DisplayName) == "string" then (string.gsub(
						resolved.DisplayName,
						'"',
						""
					))
					else name
				const color: Color3 = if resolved and typeof(resolved.Color) == "Color3"
					then resolved.Color
					else Color3.fromRGB(255, 221, 51)

				local is_cond = false
				local cond_label = "Always Active"
				local signals: { [string]: boolean } = { [`alert:{string.lower(name)}`] = true }
				local desc = ""
				if resolved then
					is_cond, cond_label, signals, desc = classify_hive_combo(name, resolved)
				elseif string.find(string.lower(name), "pentamark", 1, true) then
					-- Recognise Pentamarks immediately even before HiveComboKnown finishes syncing defs
					is_cond = true
					cond_label = "5+ Marks -> Shooting Star"
					signals["combo:Pentamarks"] = true
				end

				const existing = active_hive_combos[name]
				if existing then
					existing.DisplayName = display_name
					existing.Color = color
					existing.IsConditional = is_cond
					existing.ConditionLabel = cond_label
					existing.Signals = signals
					existing.Description = desc
				else
					active_hive_combos[name] = {
						Name = name,
						DisplayName = display_name,
						Color = color,
						IsConditional = is_cond,
						ConditionLabel = cond_label,
						Signals = signals,
						Description = desc,
						Triggers = 0,
						LastTriggered = nil,
						LastSignalClock = 0,
					}
				end
			end
		end
	end

	-- Remove combos no longer active on hive
	for cname in active_hive_combos do
		if not seen[cname] then
			active_hive_combos[cname] = nil
		end
	end

	rebuild_signal_index()
end

const function FireSignal(sig: string, count: number?)
	if paused then
		return
	end
	const bucket = signal_to_combos[sig]
	if not bucket then
		return
	end
	const now = os.clock()
	const delta = math.max(1, count or 1)
	for _, combo in bucket do
		-- Tiny 0.08s dedupe window so a single proc that emits both buff + token doesn't double-count
		if now - combo.LastSignalClock >= 0.08 or delta > 1 then
			combo.Triggers += delta
			combo.LastTriggered = now
			combo.LastSignalClock = now
		end
	end
end

-- =============================================================================
-- PASSIVES / PLAYER ABILITIES SYNC & RECORDING
-- =============================================================================

const function get_passive_max(name: string): number
	const ok, def = pcall(Remotes.PlayerAbilities.Get, name)
	if ok and type(def) == "table" and type(def.Trigger) == "table" and type(def.Trigger[1]) == "table" then
		const amt = def.Trigger[1].Amount
		if type(amt) == "number" and amt > 0 and amt < 1e9 then
			return amt
		end
	end
	return 0
end

const function get_or_create_passive(name: string): TrackedPassive
	const existing = tracked_passives[name]
	if existing then
		return existing
	end
	const p: TrackedPassive = {
		Name = name,
		Triggers = 0,
		Progress = 0,
		MaxProgress = get_passive_max(name),
		CooldownUntil = 0,
		LastTriggered = nil,
	}
	tracked_passives[name] = p
	table.insert(passive_order, name)
	return p
end

const function SyncExistingPassives()
	pcall(function()
		const TileDisplay = require(game:GetService("ReplicatedStorage").Gui.TileDisplay :: any) :: any
		const grids = debug.getupvalue(TileDisplay.Show, 1)
		if type(grids) ~= "table" or #grids == 0 then
			return
		end
		const passive_grid = grids[#grids]
		const by_tag = passive_grid and passive_grid.TilesByTag
		if type(by_tag) ~= "table" then
			return
		end
		for name, tile in by_tag do
			if type(name) == "string" then
				const p = get_or_create_passive(name)
				if type(tile) == "table" and type(tile.Progress) == "table" and type(tile.Progress[1]) == "number" then
					p.Progress = tile.Progress[1]
					if name == "Star Saw" then
						star_saw_progress_known = true
					end
				end
			end
		end
	end)
end

const function OnPassiveEvent(passives: { [string]: any })
	if type(passives) ~= "table" then
		return
	end
	const now = os.clock()
	for name, data in passives do
		if type(name) == "string" and type(data) == "table" then
			const action = data.Action
			if action == "Remove" then
				-- Keep record if it already triggered this session; otherwise remove stale entry
				const cur = tracked_passives[name]
				if cur and cur.Triggers == 0 then
					tracked_passives[name] = nil
					const idx = table.find(passive_order, name)
					if idx then
						table.remove(passive_order, idx)
					end
				end
			else
				const p = get_or_create_passive(name)
				if type(data.CooldownUntil) == "number" then
					p.CooldownUntil = data.CooldownUntil
				end
				if action == "Update" then
					if type(data.Values) == "table" and type(data.Values[1]) == "number" then
						p.Progress = data.Values[1]
						if name == "Star Saw" then
							star_saw_progress_known = true
						end
					end
				elseif action == "Use" then
					p.Progress = 0
					if name == "Star Saw" then
						star_saw_progress_known = true
						star_saw_active_until = now + 30
					end
					if not paused then
						p.Triggers += 1
						p.LastTriggered = now
					end
					if name == "Star Shower" then
						star_shower_until = now + 18
					end
					FireSignal(`passive:{name}`, 1)
				end
			end
		end
	end
end

const function OnBuffEvent(action: unknown, buff_name: unknown)
	if paused or type(buff_name) ~= "string" then
		return
	end
	if action == "Apply" or action == "Continue" or action == "ChangeCombo" then
		FireSignal(`buff:{buff_name}`, 1)
	end
end

const function OnAbilityTokenEvent(totals_map: unknown)
	if type(totals_map) ~= "table" then
		return
	end
	if not collectibles_initialized then
		collectibles_initialized = true
		for tag, val in totals_map :: { [string]: any } do
			if type(tag) == "string" and type(val) == "number" then
				last_collectible_totals[tag] = val
			end
		end
		return
	end

	for tag, val in totals_map :: { [string]: any } do
		if type(tag) == "string" and type(val) == "number" then
			const prev = last_collectible_totals[tag]
			last_collectible_totals[tag] = val
			if prev ~= nil and val > prev then
				FireSignal(`token:{tag}`, val - prev)
			end
		end
	end
end

-- =============================================================================
-- PENTAMARKS GEOMETRY, STATIONS, FX & PETALS
-- =============================================================================

const function point_dist_seg_sq(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	const abx, abz = bx - ax, bz - az
	const apx, apz = px - ax, pz - az
	const len_sq = abx * abx + abz * abz
	if len_sq <= 1e-6 then
		return apx * apx + apz * apz
	end
	const t = math.clamp((apx * abx + apz * abz) / len_sq, 0, 1)
	const cx, cz = ax + abx * t, az + abz * t
	const dx, dz = px - cx, pz - cz
	return dx * dx + dz * dz
end

const function point_in_triangle_2d(
	px: number,
	pz: number,
	ax: number,
	az: number,
	bx: number,
	bz: number,
	cx: number,
	cz: number
): boolean
	const d1 = (px - bx) * (az - bz) - (ax - bx) * (pz - bz)
	const d2 = (px - cx) * (bz - cz) - (bx - cx) * (pz - cz)
	const d3 = (px - ax) * (cz - az) - (cx - ax) * (pz - az)
	const has_neg = d1 < 0 or d2 < 0 or d3 < 0
	const has_pos = d1 > 0 or d2 > 0 or d3 > 0
	return not (has_neg and has_pos)
end

const function circle_hits_triangle_2d(
	px: number,
	pz: number,
	radius: number,
	ax: number,
	az: number,
	bx: number,
	bz: number,
	cx: number,
	cz: number
): boolean
	if point_in_triangle_2d(px, pz, ax, az, bx, bz, cx, cz) then
		return true
	end
	const r_sq = radius * radius
	return point_dist_seg_sq(px, pz, ax, az, bx, bz) <= r_sq
		or point_dist_seg_sq(px, pz, bx, bz, cx, cz) <= r_sq
		or point_dist_seg_sq(px, pz, cx, cz, ax, az) <= r_sq
end

const function count_marks_for_tri(tri: TrackedTriangulate): number
	const a = tri.RootPos
	const p1 = tri.Part1
	if not p1 or not p1.Parent then
		return 0
	end
	const b = p1.Position

	local c: Vector3? = nil
	const eid = tri.EntityID
	if eid ~= nil and type(Remotes.FlyingEntitiesByID) == "table" then
		const ent = (Remotes.FlyingEntitiesByID :: any)[eid]
		if type(ent) == "table" and typeof(ent.Pos) == "Vector3" then
			c = ent.Pos
		end
	end
	if not c then
		return 0
	end

	local hits = 0
	for _, m in tracked_marks do
		if math.abs(m.Pos.Y - a.Y) <= 18 then
			if circle_hits_triangle_2d(m.Pos.X, m.Pos.Z, m.Radius, a.X, a.Z, b.X, b.Z, c.X, c.Z) then
				hits += 1
			end
		end
	end
	return hits
end

const function OnStationEvent(payload: unknown, action: unknown)
	if type(payload) ~= "table" or type(action) ~= "string" then
		return
	end
	const data = payload :: any
	const id = data.Id
	if type(id) ~= "number" then
		return
	end

	if action == "Spawn" then
		if type(data.Targets) == "table" then
			local mine = false
			for _, target in data.Targets do
				if target == Player then
					mine = true
					break
				end
			end
			if not mine then
				return
			end
		end

		const model_raw = data.Model
		const radius = if type(data.Radius) == "number" then data.Radius else 10
		if typeof(model_raw) == "Instance" then
			const model: Instance = model_raw
			task.spawn(function()
				const base = model:FindFirstChild("Base") or model:WaitForChild("Base", 1)
				if base and base:IsA("BasePart") and model.Parent then
					tracked_marks[id] = {
						Pos = base.Position,
						Radius = radius,
					}
				end
			end)
		end
	elseif action == "AnimDestroy" then
		tracked_marks[id] = nil
	end
end

const function OnLocalFX(fx_name: unknown, payload: unknown)
	if type(fx_name) ~= "string" then
		return
	end

	const now = os.clock()

	-- Track local Star Saw active timer even while tracker is paused (used by zero-waste Auto Star Saw)
	if fx_name == "StarSaw" and type(payload) == "table" then
		const p = payload :: any
		const root_raw = p.Root
		const char = Player.Character
		if typeof(root_raw) == "Instance" and char and (root_raw :: Instance):IsDescendantOf(char) then
			local rem = 30
			const start_t = p.Start
			const st_val = workspace:FindFirstChild("ServerTick")
			if type(start_t) == "number" and st_val and st_val:IsA("NumberValue") then
				rem = math.clamp(30 - math.max(0, st_val.Value - start_t), 0, 30)
			end
			star_saw_active_until = math.max(star_saw_active_until, now + rem)
		end
	end

	-- Track spawned petal ID -> Color even while paused so unpausing mid-fall still maps exact colors
	if fx_name == "PluckedPetal" and type(payload) == "table" then
		const p = payload :: any
		const id = p.ID
		if type(id) == "number" then
			const col = if type(p.Color) == "string" and p.Color ~= "" then p.Color else "Unknown"
			const dur = if type(p.Duration) == "number" and p.Duration > 0 then p.Duration else 2
			if live_petals[id] == nil then
				live_petal_count += 1
			end
			live_petals[id] = {
				Color = col,
				Expires = now + dur + 6,
			}
			if live_petal_count > 64 then
				live_petal_count = 0
				for pid, info in live_petals do
					if now > info.Expires then
						live_petals[pid] = nil
					else
						live_petal_count += 1
					end
				end
			end
		end
	end

	if paused then
		return
	end

	if fx_name == "StarShowerGuide" then
		star_shower_until = math.max(star_shower_until, now + 18)
	elseif fx_name == "Triangulate" and type(payload) == "table" then
		const p = payload :: any
		const part1_raw = p.Part1
		const root_pos_raw = p.RootPos
		const char = Player.Character
		if typeof(part1_raw) == "Instance" and typeof(root_pos_raw) == "Vector3" and char then
			const part1_inst: Instance = part1_raw
			const root_pos: Vector3 = root_pos_raw
			if part1_inst:IsA("BasePart") and part1_inst:IsDescendantOf(char) then
				const dur = if type(p.Dur) == "number" and p.Dur > 0 then p.Dur else 3
				const tri: TrackedTriangulate = {
					Start = now,
					End = now + dur,
					RootPos = root_pos,
					Part1 = part1_inst,
					EntityID = if type(p.FlyingEntityID) == "number" then p.FlyingEntityID else nil,
					MarksCaught = 0,
					Credited = false,
				}
				table.insert(recent_triangulates, tri)

				-- Sample marks inside the triangle right as Triangulate resolves
				task.delay(math.max(0.1, dur - 0.05), function()
					const m = count_marks_for_tri(tri)
					if m > tri.MarksCaught then
						tri.MarksCaught = m
					end
				end)

				-- Prune expired triangulate records
				for i = #recent_triangulates, 1, -1 do
					if now - recent_triangulates[i].End > 6 then
						table.remove(recent_triangulates, i)
					end
				end
			end
		end
	elseif fx_name == "FallingStar" and type(payload) == "table" then
		const p = payload :: any
		local is_mine = p.Target == Player
		if not is_mine and p.Target == nil and typeof(p.Pos) == "Vector3" then
			const char = Player.Character
			const hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hrp and hrp:IsA("BasePart") and (hrp.Position - p.Pos).Magnitude <= 120 then
				is_mine = true
			end
		end

		if is_mine and signal_to_combos["combo:Pentamarks"] then
			const in_star_shower = now <= star_shower_until
			for i = #recent_triangulates, 1, -1 do
				const tri = recent_triangulates[i]
				if not tri.Credited and now >= tri.Start - 0.2 and now <= tri.End + 3.0 then
					if not in_star_shower then
						-- No Star Shower SSA active -> Shooting Star during our Triangulate is a Pentamarks proc!
						tri.Credited = true
						FireSignal("combo:Pentamarks", 1)
						break
					else
						-- Star Shower SSA active simultaneously -> verify >= 5 Marks inside our Triangulate
						const marks = math.max(tri.MarksCaught, count_marks_for_tri(tri))
						if marks >= 5 then
							tri.Credited = true
							FireSignal("combo:Pentamarks", 1)
							break
						end
					end
				end
			end
		end
	end

	FireSignal(`fx:{fx_name}`, 1)
end

const function OnPetalCollected(petal_id: unknown)
	local col = "Unknown"
	if type(petal_id) == "number" then
		const info = live_petals[petal_id]
		if info then
			col = info.Color
			live_petals[petal_id] = nil
			live_petal_count = math.max(0, live_petal_count - 1)
		end
	end

	if paused then
		return
	end

	total_petals_caught += 1
	petals_by_color[col] = (petals_by_color[col] or 0) + 1
end

const function OnAlert(text: unknown)
	if paused or type(text) ~= "string" then
		return
	end
	const low = string.lower(text)
	for _, cname in hive_combo_order do
		if string.find(low, string.lower(cname), 1, true) then
			FireSignal(`alert:{string.lower(cname)}`, 1)
		end
	end
end

const function GetStarSawState(): (number?, number)
	const p = tracked_passives["Star Saw"]
	const prog = if star_saw_progress_known and p then math.clamp(p.Progress, 0, 2) else nil
	const rem = math.max(0, star_saw_active_until - os.clock())
	return prog, rem
end

const function BuildSnapshotData(elapsed_min: number, elapsed_hr: number)
	SyncHiveCombos(false)

	const hc_rows: { HiveComboRow } = {}
	local total_hc_triggers = 0
	for _, cname in hive_combo_order do
		const c = active_hive_combos[cname]
		if c then
			total_hc_triggers += c.Triggers
			table.insert(hc_rows, {
				Name = c.Name,
				DisplayName = c.DisplayName,
				Color = c.Color,
				IsConditional = c.IsConditional,
				ConditionLabel = c.ConditionLabel,
				Triggers = c.Triggers,
				RatePerMin = c.Triggers / elapsed_min,
				LastTriggered = c.LastTriggered,
				Description = c.Description,
			})
		end
	end
	table.sort(hc_rows, function(a: HiveComboRow, b: HiveComboRow): boolean
		if a.IsConditional ~= b.IsConditional then
			return a.IsConditional
		end
		if a.Triggers ~= b.Triggers then
			return a.Triggers > b.Triggers
		end
		return a.DisplayName < b.DisplayName
	end)

	const now_unix = workspace:GetServerTimeNow()
	const p_rows: { PassiveComboRow } = {}
	local total_p_triggers = 0
	for _, pname in passive_order do
		const p = tracked_passives[pname]
		if p then
			total_p_triggers += p.Triggers
			table.insert(p_rows, {
				Name = p.Name,
				Triggers = p.Triggers,
				Progress = p.Progress,
				MaxProgress = p.MaxProgress,
				CooldownRem = math.max(0, p.CooldownUntil - now_unix),
				RatePerHr = p.Triggers / elapsed_hr,
				LastTriggered = p.LastTriggered,
			})
		end
	end
	table.sort(p_rows, function(a: PassiveComboRow, b: PassiveComboRow): boolean
		if a.Triggers ~= b.Triggers then
			return a.Triggers > b.Triggers
		end
		return a.Name < b.Name
	end)

	const petal_rows: { PetalTrackRow } = {}
	for col, cnt in petals_by_color do
		if cnt > 0 then
			table.insert(petal_rows, {
				Color = col,
				Color3 = resolve_petal_color3(col),
				Count = cnt,
				RatePerHr = cnt / elapsed_hr,
				SharePct = if total_petals_caught > 0 then (cnt / total_petals_caught) * 100 else 0,
			})
		end
	end
	table.sort(petal_rows, function(a: PetalTrackRow, b: PetalTrackRow): boolean
		if a.Count ~= b.Count then
			return a.Count > b.Count
		end
		return a.Color < b.Color
	end)

	return {
		HiveCombos = hc_rows,
		Passives = p_rows,
		TotalHiveComboTriggers = total_hc_triggers,
		TotalPassiveTriggers = total_p_triggers,
		TotalPetalsCaught = total_petals_caught,
		PetalsPerHour = total_petals_caught / elapsed_hr,
		PetalsByColor = petal_rows,
	}
end

const function Reset()
	table.clear(recent_triangulates)
	total_petals_caught = 0
	table.clear(petals_by_color)

	for _, c in active_hive_combos do
		c.Triggers = 0
		c.LastTriggered = nil
		c.LastSignalClock = 0
	end
	for _, p in tracked_passives do
		p.Triggers = 0
		p.LastTriggered = nil
	end
end

return {
	SetPaused = SetPaused,
	SyncHiveCombos = SyncHiveCombos,
	FireSignal = FireSignal,
	SyncExistingPassives = SyncExistingPassives,
	OnPassiveEvent = OnPassiveEvent,
	OnBuffEvent = OnBuffEvent,
	OnAbilityTokenEvent = OnAbilityTokenEvent,
	OnStationEvent = OnStationEvent,
	OnLocalFX = OnLocalFX,
	OnPetalCollected = OnPetalCollected,
	OnAlert = OnAlert,
	GetStarSawState = GetStarSawState,
	BuildSnapshotData = BuildSnapshotData,
	Reset = Reset,
}
