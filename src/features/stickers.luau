const Types = require("@s/types")
const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Remotes = require("@s/remotes")
const StickerTypes = Remotes.StickerTypes
const GetBuffTile = Remotes.GetBuffTile
const WaitWhile = require("@s/services").WaitWhile

const TICKET_COST = 25

const id_to_name: { [number]: string } = {}
for name, def in StickerTypes do
	if type(def.ID) == "number" then
		id_to_name[def.ID] = name
	end
end

const function ensure_file(raw: any): any
	if raw.GetTypeDef then
		return raw
	end
	return Remotes.StickerFile.FromData(raw)
end

const function is_safe_sticker(name: string): boolean
	const def = StickerTypes[name :: any]
	if not def then
		return false
	end

	return def.CosmeticType == "Sticker"
		and not def.Test
		and not def.System
		and not def.HiddenFromIndex
		and not string.find(name, "Star Sign", 1, true)
end

const function get_stack_set(data: Types.ClientStatCache): { [number]: boolean }
	const in_stack: { [number]: boolean } = {}
	const stickers = data.Stickers
	const stack = if stickers then stickers.Stack else nil

	if stack and stack.IDs then
		for _, id in stack.IDs do
			in_stack[id] = true
		end
	end

	return in_stack
end

const function GetStackTimeLeft(): number
	const tile = GetBuffTile("Sticker Stack")
	if not tile then
		return 0
	end

	return math.max(0, tile.TimerDur - (workspace:GetServerTimeNow() - tile.TimerStart))
end

const function IsStackAnimating(): boolean
	const machine = Remotes.StickerStackMachine
	return machine ~= nil and machine.IsAnimating() == true
end

const function FindStackable(data: Types.ClientStatCache): (any?, string?)
	const stickers = data.Stickers
	if not stickers or not stickers.Book then
		return nil, nil
	end

	const allowed = Config.Values.stacker_stickers
	if type(allowed) ~= "table" or not next(allowed) then
		return nil, nil
	end

	const in_stack = get_stack_set(data)

	for _, entry in stickers.Book do
		const sf = ensure_file(entry)
		if sf:IsPlaced() then
			continue
		end

		const type_id = sf.TypeID
		const name = if type(type_id) == "number" then id_to_name[type_id] else nil
		if not name or in_stack[type_id] or not allowed[name] or not is_safe_sticker(name) then
			continue
		end

		const def = StickerTypes[name :: any]
		if def and def.StackBuffDesc then
			return sf, name
		end
	end

	return nil, nil
end

type DiscardEntry = {
	File: any,
	Name: string,
}

const function FindDiscardable(data: Types.ClientStatCache): { DiscardEntry }
	const results: { DiscardEntry } = {}
	const stickers = data.Stickers
	if not stickers then
		return results
	end

	const discard_list = Config.Values.discard_stickers
	if type(discard_list) ~= "table" or not next(discard_list) then
		return results
	end

	const stacker_list = Config.Values.stacker_stickers
	const reserve_for_stack: { [number]: boolean } = {}
	if StateConfig.stacker and type(stacker_list) == "table" then
		const in_stack = get_stack_set(data)
		for name, enabled in stacker_list do
			if enabled then
				const def = StickerTypes[name :: any]
				if def and type(def.ID) == "number" and not in_stack[def.ID] then
					reserve_for_stack[def.ID] = true
				end
			end
		end
	end

	const lists = { stickers.Book, stickers.Inbox }
	for _, list in lists do
		if not list then
			continue
		end

		for _, entry in list do
			const sf = ensure_file(entry)
			if sf:IsPlaced() then
				continue
			end

			const type_id = sf.TypeID
			const name = if type(type_id) == "number" then id_to_name[type_id] else nil
			if not name or not discard_list[name] or not is_safe_sticker(name) then
				continue
			end

			if reserve_for_stack[type_id] then
				reserve_for_stack[type_id] = nil
				continue
			end

			table.insert(results, { File = sf, Name = name })
		end
	end

	return results
end

const function DiscardAll(context: Types.Context, data: Types.ClientStatCache): number
	const list = FindDiscardable(data)
	if #list == 0 then
		return 0
	end

	const console = assert(State.Console)
	local count = 0

	for _, item in list do
		if context.Cancelled then
			break
		end

		console.Log("Discarding sticker:", item.Name)
		Remotes.Event.StickerDiscard(item.File, false)
		count += 1

		WaitWhile(function()
			return not context.Cancelled
		end, 0.35)
	end

	return count
end

const function ActivateStack(context: Types.Context, data: Types.ClientStatCache): (boolean, number)
	const time_left = GetStackTimeLeft()
	if time_left > 0 then
		return true, math.clamp(time_left, 5, 60)
	end

	if IsStackAnimating() then
		return true, 10
	end

	const sticker, sticker_name = FindStackable(data)
	const use_tickets = not sticker and StateConfig.stacker_tickets and (data.Eggs.Ticket or 0) >= TICKET_COST

	if not sticker and not use_tickets then
		return true, 30
	end

	const toy = workspace.Toys:FindFirstChild("Sticker Stack")
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	if not platform or not platform:IsA("BasePart") then
		return true, 60
	end

	const console = assert(State.Console)
	console.Status(true, "Moving to Sticker Stack")

	if not Movement.Move(platform.Position, "Sticker Stack", nil, true) then
		return false, 60
	end

	if context.Cancelled then
		return false, 0
	end

	if GetStackTimeLeft() > 0 or IsStackAnimating() then
		return true, 15
	end

	if sticker and sticker_name then
		console.Status(true, `Adding {sticker_name} to Sticker Stack`)
		Remotes.Event.StickerStackActivate(sticker)
	else
		console.Status(true, "Activating Sticker Stack (25 Tickets)")
		Remotes.Event.StickerStackActivate("Tickets")
	end

	WaitWhile(function()
		return not context.Cancelled and GetStackTimeLeft() <= 0 and not IsStackAnimating()
	end, 5)

	return not context.Cancelled, 15
end

return {
	GetStackTimeLeft = GetStackTimeLeft,
	IsStackAnimating = IsStackAnimating,
	FindStackable = FindStackable,
	FindDiscardable = FindDiscardable,
	DiscardAll = DiscardAll,
	ActivateStack = ActivateStack,
}
