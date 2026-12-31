const Types = require("@s/types")
const StateConfig = require("@s/core/config").State

const State = require("@s/state")
const Context = State.Context

const Remotes = require("@s/remotes")
const WaitWhile = require("@s/services").WaitWhile
const FormatNum = require("@s/utils/format").FormatNum

const function normalize(name: string): string
	return (string.gsub(string.lower(name), "%s", ""))
end

const function FindItem(): (string?, string?)
	const wanted = normalize(StateConfig.windshrine_item)

	for name, item in Remotes.EggTypes do
		if
			item.DonatableToWindShrine
			and (
				normalize(name) == wanted
				or normalize(item.DisplayName) == wanted
				or normalize(item.PluralDisplayName) == wanted
			)
		then
			return name, item.DisplayName
		end
	end

	return nil, nil
end

const function time_left(data: Types.ClientStatCache): number
	const last = data.SystemTimes.WindShrine
	return if last then math.max(3600 - (workspace:GetServerTimeNow() - last), 0) else 0
end

const function should_donate_vials(data: Types.ClientStatCache): boolean
	const min_vials = math.max(1, math.floor(StateConfig.vials_min))
	return StateConfig.vials_donate and (data.Eggs.CloudVial or 0) >= min_vials
end

const function GetCooldown(data: Types.ClientStatCache): number
	const remaining = time_left(data)
	if remaining > 0 then
		return remaining
	end

	if should_donate_vials(data) then
		return 0
	end

	if not StateConfig.windshrine then
		return 30
	end

	const item = FindItem()
	const amount = math.floor(StateConfig.windshrine_amount)

	const can_donate = item and amount >= 1 and (data.Eggs[item] or 0) >= amount
	return if can_donate then 0 else 30
end

const function Donate(): boolean
	const data = Remotes.Cache()
	local item: string?
	local display_name: string?
	local amount: number

	if should_donate_vials(data) then
		item = "CloudVial"
		display_name = "Cloud Vial"
		amount = math.min(math.floor(data.Eggs.CloudVial or 0), 10)
	else
		item, display_name = FindItem()
		amount = math.floor(StateConfig.windshrine_amount)
	end

	if not item or amount < 1 then
		return false
	end

	const console = assert(State.Console)
	console.Status(nil, `Donating {amount}x {display_name or item} to Wind Shrine`)

	Remotes.Event.WindShrineDonation(item, amount)
	Remotes.Event.WindShrineTrigger()

	return WaitWhile(function()
		return not Context.Cancelled and time_left(Remotes.Cache()) <= 0
	end, 4) and not Context.Cancelled
end

const function CheckFavour()
	const shrine = Remotes.Cache().WindShrine
	const notify = assert(State.Notify)
	notify("Wind Shrine", `Favour: {FormatNum(if shrine then shrine.WindyFavor or 0 else 0)}`)
end

return {
	FindItem = FindItem,
	GetCooldown = GetCooldown,
	Donate = Donate,
	CheckFavour = CheckFavour,
}
