const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Remotes = require("@s/remotes")
const GetBuffTile = Remotes.GetBuffTile
const WaitWhile = require("@s/services").WaitWhile

const NECTAR_COST = 43200
const NECTAR_BUFFER = 43205
const MAX_VIALS = 10
const USE_COOLDOWN = 5.5
const BEE_REQ = 35
const TOY_NAME = "Nectar Condenser"

local next_wake = 0
local last_use = 0
local failures = 0

const function get_nectar_time(nectar: string): number
	const tile = GetBuffTile(`{nectar} Nectar`)
	if not tile then
		return 0
	end

	return math.max(0, tile.TimerStart + tile.TimerDur - workspace:GetServerTimeNow())
end

const function get_ready_nectars(data: any): { string }
	const ready: { string } = {}
	const enabled = StateConfig.condenser_nectars

	for nectar, active in enabled do
		if not active then
			continue
		end

		const vials = data.Eggs[`{nectar}Vial`] or 0
		if vials >= MAX_VIALS then
			continue
		end

		if get_nectar_time(nectar) >= NECTAR_BUFFER then
			table.insert(ready, nectar)
		end
	end

	return ready
end

Manager.Add("nectar_condenser", function(context)
	if os.clock() < next_wake then
		return true
	end

	if State.Bees < BEE_REQ then
		next_wake = os.clock() + 60
		return true
	end

	const data = Remotes.Cache()
	const ready = get_ready_nectars(data)
	if #ready == 0 then
		next_wake = os.clock() + 30
		return true
	end

	const toy = workspace.Toys:FindFirstChild(TOY_NAME)
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	if not platform or not platform:IsA("BasePart") then
		next_wake = os.clock() + 60
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Moving to Nectar Condenser")

	if not Movement.Move(platform.Position, TOY_NAME, nil, true) then
		if not context.Cancelled then
			failures += 1
			next_wake = os.clock() + math.min(60 * 2 ^ (failures - 1), 1800)
		end
		return false
	end

	if context.Cancelled then
		return false
	end
	failures = 0

	for _, nectar in ready do
		while not context.Cancelled do
			const vials_before = data.Eggs[`{nectar}Vial`] or 0
			const time_before = get_nectar_time(nectar)

			if vials_before >= MAX_VIALS or time_before < NECTAR_BUFFER then
				break
			end

			const wait_cd = USE_COOLDOWN - (os.clock() - last_use)
			if wait_cd > 0 then
				WaitWhile(function()
					return not context.Cancelled
				end, wait_cd)

				if context.Cancelled then
					return false
				end
			end

			console.Status(true, `Condensing {nectar} Nectar`)
			Remotes.Event.NectarCondenser(nectar)
			last_use = os.clock()

			const updated = WaitWhile(function()
				if context.Cancelled then
					return false
				end

				const cur_vials = data.Eggs[`{nectar}Vial`] or 0
				const cur_time = get_nectar_time(nectar)
				return cur_vials <= vials_before and time_before - cur_time < NECTAR_COST - 600
			end, 3)

			if context.Cancelled or not updated then
				break
			end
		end
	end

	next_wake = os.clock() + 20
	return not context.Cancelled
end, { "Passive" })

const function refresh()
	failures = 0
	next_wake = 0
	Manager.Cancel("nectar_condenser", StateConfig.condenser, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("condenser", refresh)
Config.OnChange("condenser_nectars", refresh)

return nil
