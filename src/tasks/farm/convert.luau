const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State
const ConvertPriorities = require("@s/utils/convert_priorities")

const Remotes = require("@s/remotes")
const Cache = Remotes.Cache

const Shops = require("@s/movement/shops")
const FindField = require("@s/movement/field").Find
const Move = require("@s/movement").Move

const InstantConvert = require("@s/features/instant_convert")
const Materials = require("@s/features/materials").Run
const Equip = require("@s/features/equipment").Equip
const Webhook = require("@s/features/webhook")

const State = require("@s/state")
const Context = State.Context

const Services = require("@s/services")
const WaitWhile = Services.WaitWhile
const RunService = Services.RunService
const Player = Services.LocalPlayer

local lastfull: number?
const function get_bag_percentage(): number
	const percentage = InstantConvert.GetBagPercentage()

	if StateConfig.convert_wait then
		const full_at = math.min(StateConfig.convert_hive_at, 95)

		if not lastfull and percentage >= full_at then
			lastfull = os.clock()
		elseif percentage < full_at then
			lastfull = nil
		end
	end

	return percentage
end

const function reset()
	State.Humanoid.Health = 0
	Player.CharacterAdded:Wait()
	Context.Cancelled = nil
	task.wait(1)
end

const function whirligig(times: Types.CacheNumberMap): boolean
	const spawn_pos = Player.SpawnPos.Value.Position
	const root = State.Root

	const now = workspace:GetServerTimeNow()
	const last = times["Whirligig"]

	if (not last or now - last > 180) and (spawn_pos - root.Position).Magnitude > 9 then
		Remotes.Event.PlayerActivesCommand({
			Name = "Whirligig",
		})

		const function fn()
			if Context.Cancelled or Context.Cancelled2 then
				return false
			end

			const dx = spawn_pos.X - root.Position.X
			const dz = spawn_pos.Z - root.Position.Z
			const distance = dx * dx + dz * dz
			return distance >= 81
		end

		if not WaitWhile(fn, 4) or Context.Cancelled or Context.Cancelled2 then
			return false
		end
	end

	return true
end

const function should_convert_balloon_with_bag(): boolean
	if not StateConfig.convert_balloon_bag then
		return false
	elseif not StateConfig.convert_balloon_bloat then
		return true
	end

	const tile = Remotes.GetBuffTile("Bubble Bloat")
	const bg = if tile then tile.Obj:FindFirstChild("BG") else nil
	const bar = if bg then bg:FindFirstChild("Bar") else nil
	return bar ~= nil and bar:IsA("Frame") and bar.Size.Y.Scale > 0.8
end

local priority_order = ConvertPriorities.Parse(StateConfig.convert_priorities)

Config.Subscribe("convert_priorities", function(value)
	if type(value) == "string" then
		priority_order = ConvertPriorities.Parse(value)
	end
end)

const function try_snowflake(
	cache: Types.ClientStatCache,
	times: Types.CacheNumberMap,
	bag_percentage: number,
	now: number,
	in_field: boolean
): boolean
	if
		not StateConfig.convert_honey
		or not StateConfig.convert_snowflake
		or bag_percentage < StateConfig.convert_snowflake_at
		or (cache.Eggs.Snowflake or 0) <= 0
		or (times["Snowflake"] and now - times["Snowflake"] <= 3)
		or Remotes.GetBuffInfo("Cool Breeze")
		or (StateConfig.convert_field and not in_field)
	then
		return false
	end

	Remotes.Event.PlayerActivesCommand({ Name = "Snowflake" })
	times["Snowflake"] = now
	return true
end

const function try_coconut(
	cache: Types.ClientStatCache,
	times: Types.CacheNumberMap,
	bag_percentage: number,
	now: number,
	in_field: boolean
): boolean
	if
		not StateConfig.convert_honey
		or not StateConfig.convert_coconut_stand
		or not StateConfig.convert_coconut_use
		or bag_percentage < StateConfig.convert_coconut_use_at
		or (cache.Eggs.Coconut or 0) <= 0
		or (times["Coconut"] and now - times["Coconut"] <= 10)
		or not in_field
	then
		return false
	end

	Remotes.Event.PlayerActivesCommand({ Name = "Coconut" })
	times["Coconut"] = now
	return true
end

const function prepare_balloon(instant: boolean?, character: Model, times: Types.CacheNumberMap?): "balloon" | "restart"
	if
		instant
		and StateConfig.convert_honey_mask
		and not character:FindFirstChild("Honey Mask")
		and not Equip("Honey Mask")
	then
		return "restart"
	end

	if instant and StateConfig.convert_reset then
		reset()
	elseif instant and StateConfig.convert_instant and StateConfig.convert_allowed_instants.Whirligig then
		whirligig(times or Cache().PlayerActiveTimes)
	end

	return "balloon"
end

const function should_convert(
	instant: boolean?,
	converting: boolean?,
	rbc: boolean?
): ("honey" | "balloon" | "restart")?
	if Context.Cancelled or Context.Cancelled2 then
		return nil
	end

	const bag_percentage = get_bag_percentage()
	const cache = if instant then Cache() else nil
	const times = if cache then cache.PlayerActiveTimes else nil
	const now = workspace:GetServerTimeNow()

	if times then
		const micro = times["Micro-Converter"]
		const coconut = times["Coconut"]
		const snowflake = times["Snowflake"]

		if micro and now - micro < 5 or coconut and now - coconut < 4 or snowflake and now - snowflake < 2 then
			return nil
		end
	end

	const character = State.Character
	const root = State.Root
	const balloon = if StateConfig.convert_balloon then Cache().HiveBalloon else nil

	if converting and bag_percentage > 0 and (StateConfig.convert_hive or rbc or balloon ~= nil) then
		return "honey"
	end

	if converting and balloon and should_convert_balloon_with_bag() then
		return "balloon"
	end

	if balloon then
		const start = Remotes.GetBuffInfo("Balloon Blessing")
		if not start or 3600 - (now - start) <= StateConfig.convert_balloon_at * 60 then
			return prepare_balloon(instant, character, times)
		end
	end

	const festive = Remotes.GetBuffInfo("Festive Blessing") ~= nil
	const ssa_active = instant == true
		and (
			StateConfig.pop_star and (Remotes.GetBuffInfo("Pop Star Aura") or Remotes.GetBuffInfo("Tidal Surge"))
			or StateConfig.scorching and Remotes.GetBuffInfo("Scorching Star Aura")
			or StateConfig.gummy_star and Remotes.GetBuffInfo("Gummy Star Aura")
			or festive
		)

	const field = State.FieldName
	const in_field = field ~= nil and FindField(root.Position) == field
	const can_instant = cache ~= nil
		and not rbc
		and not converting
		and not ssa_active
		and StateConfig.convert_honey
		and StateConfig.convert_instant
		and bag_percentage >= StateConfig.convert_honey_at

	for _, method in priority_order do
		if method == "snowflake" then
			if cache and times and not festive and try_snowflake(cache, times, bag_percentage, now, in_field) then
				return nil
			end
		elseif method == "coconut" then
			if cache and times and not festive and try_coconut(cache, times, bag_percentage, now, in_field) then
				return nil
			end
		elseif method == "honey_wreath" then
			if can_instant and cache and InstantConvert.TryHoneyWreath(cache) then
				return "restart"
			end
		elseif method == "micro_converter" then
			if can_instant and cache and InstantConvert.TryMicroConverter(cache, now) then
				return nil
			end
		elseif method == "ticket_converters" then
			if can_instant and cache and InstantConvert.TryTicketConverters(cache) then
				return "restart"
			end
		elseif method == "hive" then
			if ssa_active then
				continue
			end

			const full_since = lastfull
			if
				StateConfig.convert_wait
				and (not full_since or os.clock() - full_since < StateConfig.convert_wait_time)
			then
				continue
			end

			if
				(balloon or StateConfig.convert_hive)
				and bag_percentage >= StateConfig.convert_hive_at
				and (
					not StateConfig.convert_field
					or lastfull == 0
					or in_field
					or (root.Position - Shops.MasterRoomShop).Magnitude < 20
				)
			then
				if balloon and should_convert_balloon_with_bag() then
					return prepare_balloon(instant, character, times)
				end

				if StateConfig.convert_hive and not festive then
					if instant and StateConfig.convert_reset then
						reset()
					elseif
						instant
						and StateConfig.convert_instant
						and StateConfig.convert_allowed_instants.Whirligig
					then
						whirligig(times or Cache().PlayerActiveTimes)
					end

					return "honey"
				end
			end
		end
	end

	return nil
end

local hive: typeof(workspace.Honeycombs.Hive1)?

Manager.Add("convert", function(context, rbc: boolean?)
	if not hive then
		hive = Player.Honeycomb.Value
	end

	if
		not hive
		or (
			not rbc
			and not StateConfig.convert_honey
			and not StateConfig.convert_hive
			and not StateConfig.convert_balloon
		)
	then
		return true
	end

	const phase = hive.Phase
	const platform = hive.Platform.Value
	const item = should_convert(true, phase.Value ~= "Idle", rbc)

	if not item and not rbc then
		return true
	elseif item == "restart" then
		return false
	end

	const console = assert(State.Console)
	console.Status(true, "Converting", if rbc then "honey for rbc" else item)

	while should_convert(nil, true, rbc) and RunService.Heartbeat:Wait() do
		if not Move(Player.SpawnPos.Value.Position, "Hive") then
			return false
		end

		if StateConfig.webhook_graph or StateConfig.dashboard then
			Webhook.MarkConverting()
		end

		if StateConfig.convert_balloon and StateConfig.convert_enzymes and Cache().HiveBalloon then
			Materials(context, { Skip = true, Enzymes = true })
		end

		if StateConfig.convert_cool_breeze and not Remotes.GetBuffInfo("Cool Breeze") then
			const cache = Cache()
			const times = cache.PlayerActiveTimes
			const now = workspace:GetServerTimeNow()

			if (cache.Eggs.Snowflake or 0) > 0 and (not times["Snowflake"] or now - times["Snowflake"] > 3) then
				Remotes.Event.PlayerActivesCommand({ Name = "Snowflake" })
				times["Snowflake"] = now
			end
		end

		if platform and phase.Value == "Idle" then
			Remotes.Button("Hives", nil, Player, platform)

			WaitWhile(function()
				return phase.Value == "Idle"
			end, 2)

			if phase.Value == "Idle" then
				console.Error("Failed to press convert button")
			end
		end

		if StateConfig.convert_festive_gift then
			--todo use raycasts to check if can collect token
		end

		WaitWhile(function()
			return not Context.Cancelled
		end, 1)
	end

	WaitWhile(function()
		return not Context.Cancelled
	end, 5)

	return not Context.Cancelled
end, { "ComboField", "NoField", "SkipConvert" })

Manager.EnabledTasks.convert = true
return nil
