const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Field = require("@s/movement/field")
const FieldAvailable = require("@s/features/field_available")
const Items = require("@s/listeners/state").Items

const Remotes = require("@s/remotes")
const Toys = require("@s/features/toys")

const TOY_NAME = "Gummy Beacon"

local next_activate_wake = 0
local activate_failures = 0

const function is_beacon_busy(toy: Instance?): boolean
	const busy = if toy then toy:FindFirstChild("Busy") else nil
	return busy ~= nil and busy:IsA("BoolValue") and busy.Value
end

Manager.Add("gummy_beacon", function(context)
	const toy = workspace.Toys:FindFirstChild(TOY_NAME)

	-- Auto Activate Gummy Beacon when ready
	if StateConfig.gummy_beacon_activate and os.clock() >= next_activate_wake and toy then
		const platform = toy:FindFirstChild("Platform")
		if platform and platform:IsA("BasePart") then
			const data = Remotes.Cache()
			const cd = Toys.GetCooldown(TOY_NAME, toy, data)

			if cd > 0 then
				next_activate_wake = os.clock() + math.clamp(cd, 10, 60)
			else
				const ok = Toys.DoToy(TOY_NAME, { Instance = toy, Position = platform.Position })
				if context.Cancelled then
					return false
				end

				if ok then
					activate_failures = 0
					next_activate_wake = os.clock() + 30
				else
					activate_failures += 1
					next_activate_wake = os.clock() + math.min(60 * 2 ^ (activate_failures - 1), 1800)
				end
			end
		end
	end

	-- Farm active Gummy Beacon field
	if not StateConfig.gummy_beacon then
		return true
	end

	if toy and not is_beacon_busy(toy) then
		Items.GummyBeaconField = nil
		Items.GummyBeaconEnd = nil
		return true
	end

	const field = Items.GummyBeaconField
	const expires = Items.GummyBeaconEnd

	if not field or not expires or os.clock() >= expires then
		Items.GummyBeaconField = nil
		Items.GummyBeaconEnd = nil
		return true
	end

	if StateConfig.gummy_beacon_fields_bl[field] or not FieldAvailable(field) then
		return true
	end

	if field ~= State.FieldName then
		Field.Set(field, true, true)
	end

	const console = assert(State.Console)
	console.Status(true, `Farming {field} (Gummy Beacon)`)
	return "farm"
end)

const function refresh()
	activate_failures = 0
	next_activate_wake = 0

	const enabled = StateConfig.gummy_beacon or StateConfig.gummy_beacon_activate
	Manager.Cancel("gummy_beacon", enabled, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("gummy_beacon", refresh)
Config.OnChange("gummy_beacon_activate", refresh)
Config.OnChange("gummy_beacon_fields_bl", refresh)

return nil
