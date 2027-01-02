const State = require("@s/state")
const StateConfig = require("@s/core/config").State
const Manager = require("@s/core/manager")
const Events = require("@s/remotes").Events
const Combat = require("@s/features/combat")
const Field = require("@s/movement/field")

const StateHooks = require("@s/listeners/state")
const Hooks = StateHooks.List
const Items = StateHooks.Items

const func = getconnections(Events.ReceiveAlert.OnClientEvent)[1].Function
local original: (...unknown) -> ...unknown

const function on_event(text: string, ...: unknown): ...unknown
	if text == "The Gummy Bee wants Gumdrops" then
		Items.GummyBee = os.clock()

		task.spawn(function()
			const root = State.Root
			const claimer = workspace.Toys:FindFirstChild("Gummy Bee Claimer")
			const platform = if claimer then claimer:FindFirstChild("Platform") else nil

			if platform and platform:IsA("BasePart") then
				while (root.Position - platform.Position).Magnitude < 50 do
					task.wait(1)
				end
			end

			Items.GummyBee = nil
		end)
	elseif string.find(text, "Daily Bonus", 1, true) and string.find(text, "Vicious", 1, true) then
		Combat.MarkViciousDaily()
	elseif
		string.find(text, "Windy Bee", 1, true)
		and (string.find(text, "degraded", 1, true) or string.find(text, "less", 1, true))
	then
		Combat.MarkWindyDegraded()
	elseif string.find(text, "Sights Set on", 1, true) then
		for field_name in Field.FieldNames do
			if string.find(text, field_name, 1, true) then
				Items.GummyBeaconField = field_name
				Items.GummyBeaconEnd = os.clock() + 65
				Manager.Cancel("gummy_beacon", StateConfig.gummy_beacon, State.Task1, "Cancelled")
				break
			end
		end
	elseif string.find(text, "Gummy Siege", 1, true) and string.find(text, "over", 1, true) then
		Items.GummyBeaconField = nil
		Items.GummyBeaconEnd = nil
	elseif type(text) == "string" then
		const lower = string.lower(text)
		if string.find(lower, "dice", 1, true) and string.find(lower, "boost", 1, true) then
			for field_name in Field.FieldNames do
				if string.find(text, field_name, 1, true) then
					Items.LastDiceAlert = {
						Text = text,
						Time = os.clock(),
					}
					break
				end
			end
		end
	end

	return original(text, ...)
end

if func then
	original = hookfunction(func, newcclosure(on_event))
	Hooks[func] = true
end
return nil
