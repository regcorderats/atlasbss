const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Remotes = require("@s/remotes")
const Stickers = require("@s/features/stickers")

local next_stack_wake = 0
local next_discard_wake = 0
local failures = 0

Manager.Add("stacker", function(context, rbc)
	const now = os.clock()
	const data = Remotes.Cache()

	if StateConfig.stacker_discard and now >= next_discard_wake and not rbc then
		const discarded = Stickers.DiscardAll(context, data)
		if context.Cancelled then
			return false
		end

		next_discard_wake = os.clock() + if discarded > 0 then 5 else 20
	end

	const can_stack = StateConfig.stacker and (rbc == true or not StateConfig.rbc_stacker_rbc)
	if not can_stack or (os.clock() < next_stack_wake and not rbc) then
		return true
	end

	const ok, delay_s = Stickers.ActivateStack(context, data)
	if context.Cancelled then
		return false
	end

	if ok then
		failures = 0
		next_stack_wake = os.clock() + delay_s
		return true
	end

	failures += 1
	next_stack_wake = os.clock() + math.min(60 * 2 ^ (failures - 1), 1800)
	return false
end, { "Passive" })

const function refresh()
	failures = 0
	next_stack_wake = 0
	next_discard_wake = 0

	const enabled = StateConfig.stacker or StateConfig.stacker_discard
	Manager.Cancel("stacker", enabled, State.Task1, "Cancelled", true)
end

refresh()
for _, key in { "stacker", "stacker_tickets", "stacker_discard", "stacker_stickers", "discard_stickers" } do
	Config.OnChange(key, refresh)
end

return nil
