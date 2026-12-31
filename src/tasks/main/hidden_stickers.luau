const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Remotes = require("@s/remotes")
const WaitWhile = require("@s/services").WaitWhile

const CLICK_RANGE = 48
const RETRY_DELAY = 300

type HiddenStickerEntry = {
	Type: string,
	ID: number,
	Part: BasePart,
}

local next_wake = 0
const retry_at: { [number]: number } = {}

const ray_params = RaycastParams.new()
ray_params.FilterType = Enum.RaycastFilterType.Exclude

const function get_entries(): { HiddenStickerEntry }?
	const hs = Remotes.HiddenStickers
	if not hs or not hs.ShowSeekerStickers then
		return nil
	end

	const ok, list = pcall(debug.getupvalue, hs.ShowSeekerStickers, 1)
	if ok and type(list) == "table" then
		return list :: any
	end
	return nil
end

const function get_ground_pos(pos: Vector3): Vector3
	const filter: { Instance } = {}
	if State.Character then
		table.insert(filter, State.Character)
	end
	const folder = workspace:FindFirstChild("HiddenStickers")
	if folder then
		table.insert(filter, folder)
	end
	ray_params.FilterDescendantsInstances = filter

	const hit = workspace:Raycast(pos + Vector3.new(0, 2, 0), Vector3.new(0, -40, 0), ray_params)
	if hit then
		return hit.Position + Vector3.new(0, 3, 0)
	end
	return pos
end

Manager.Add("hidden_stickers", function(context)
	if os.clock() < next_wake then
		return true
	end

	const entries = get_entries()
	const folder = workspace:FindFirstChild("HiddenStickers")
	if not entries or not folder or #entries == 0 then
		next_wake = os.clock() + 10
		return true
	end

	const hs = Remotes.HiddenStickers
	const has_seeker = hs.HasStickerSeekerEquipped() == true
	const root_pos = State.Root.Position
	const now = os.clock()

	local best: HiddenStickerEntry?
	local best_dist = math.huge

	for _, entry in entries do
		const part = entry.Part
		if not part or part.Parent ~= folder then
			continue
		end

		if entry.Type == "Seeker" and not has_seeker then
			continue
		end

		if (retry_at[entry.ID] or 0) > now then
			continue
		end

		const dist = (root_pos - part.Position).Magnitude
		if dist < best_dist then
			best = entry
			best_dist = dist
		end
	end

	if not best then
		next_wake = now + 15
		return true
	end

	const part = best.Part
	const console = assert(State.Console)

	if (State.Root.Position - part.Position).Magnitude > CLICK_RANGE - 4 then
		console.Status(true, "Collecting Hidden Sticker")
		const target = get_ground_pos(part.Position)

		if not Movement.Move(target, "Hidden Sticker", nil, true) then
			if not context.Cancelled then
				retry_at[best.ID] = os.clock() + RETRY_DELAY
			end
			return false
		end

		if context.Cancelled then
			return false
		end
	end

	if part.Parent == folder and (State.Root.Position - part.Position).Magnitude <= CLICK_RANGE then
		console.Status(true, "Clicking Hidden Sticker")
		Remotes.Event.HiddenStickerEvent(best.ID)

		WaitWhile(function()
			return not context.Cancelled and part.Parent == folder
		end, 2.5)

		if part.Parent == folder then
			retry_at[best.ID] = os.clock() + RETRY_DELAY
		end
	else
		retry_at[best.ID] = os.clock() + RETRY_DELAY
	end

	next_wake = os.clock() + 1
	return not context.Cancelled
end, { "Passive" })

const function refresh()
	table.clear(retry_at)
	next_wake = 0
	Manager.Cancel("hidden_stickers", StateConfig.hidden_stickers, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("hidden_stickers", refresh)

return nil
