const Types = require("@s/types")
const Manager = require("@s/core/manager")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State
const GetBuffTile = require("@s/remotes").GetBuffTile

const Services = require("@s/services")
const CoreStats = Services.LocalPlayer.CoreStats
const Capacity = CoreStats.Capacity
const Pollen = CoreStats.Pollen

const FindField = require("@s/movement/field").Find
const BearMorphIcons = require("@s/utils/constants/bear_morph")

const AbilityTokens = require("@s/utils/constants/priority/duped")
const PriorityTokens = require("@s/utils/constants/priority/tokens")

const StateHooks = require("@s/listeners/state")
const Hooks = StateHooks.List
const Items = StateHooks.Items

const Fields = Items.Field
const TokensIdMap = Items.TokensIdMap
const TaskPrioTokens = Items.TaskPrioTokens

const token_names: { [string]: string? } = {}
for _, list in { AbilityTokens, PriorityTokens.Ability, PriorityTokens.Loot, PriorityTokens.Treats } do
	for _, token in list do
		token_names[`rbxassetid://{token.Icon}`] = token.Name
		token_names[`http://www.roblox.com/asset/?id={token.Icon}`] = token.Name
	end
end

const icon_to_morph: { [string]: boolean? } = {}
for _, icon in BearMorphIcons do
	icon_to_morph[icon] = true
end

const item_icons: { [string]: string? } = {}
for _, decal in require("@s/services").ReplicatedStorage.EggTypes:GetChildren() do
	if decal:IsA("Decal") then
		const key = string.gsub(decal.Name, "Icon$", "")
		item_icons[decal.Texture] = key
	end
end

const buff_tokens: { read [string]: string? } = {
	["rbxassetid://1629649299"] = "Focus",
	["rbxassetid://1472256444"] = "Baby Love",
	["rbxassetid://4097473201"] = "Dark Heat",
	["http://www.roblox.com/asset/?id=253828517"] = "Melody",
	["http://www.roblox.com/asset/?id=4528208186"] = "Flame Fuel",
	["rbxassetid://8173559749"] = "Precision",
	["rbxassetid://1442859163"] = "Red Boost",
	["rbxassetid://1442863423"] = "Blue Boost",
}

const HONEY = "rbxassetid://1472135114"
const TREAT = "rbxassetid://2028574353"
const TOKEN_LINK = "rbxassetid://1629547638"

const Events = require("@s/remotes").Events
const func = getconnections(Events.CollectibleEvent.OnClientEvent)[1].Function
local original: (...unknown) -> ...unknown

const function on_event(name: string, t: unknown): ...unknown
	if name == "Spawn" then
		const data = t :: Types.TokenSpawnData
		const dur, pos, id, icon = data.Dur, data.Pos, data.ID, data.Icon
		const rainbow = data.Rainbow

		if not dur or not pos or not id or not icon then
			return original(name, data)
		end

		const field = FindField(pos) or "None"
		const field_bucket = Fields[field]

		if field_bucket then
			local bucket1: { [number]: any } = field_bucket.Token
			local bucket2: { [number]: any }?
			local value: any = pos
			local item_key: string? = nil
			local buff_name: string? = nil

			if icon == HONEY or icon == TREAT then
				bucket1 = field_bucket.TreatToken
				if icon == TREAT then
					item_key = "Treat"
				end
			elseif icon == TOKEN_LINK then
				bucket1 = field_bucket.TokenLink
			elseif rainbow then
				bucket1 = field_bucket.PriorityToken
				bucket2 = field_bucket.Sticker
				item_key = "Sticker"
			elseif icon_to_morph[icon] then
				bucket1 = field_bucket.PriorityToken
			else
				buff_name = buff_tokens[icon]
				local token_name = token_names[icon]

				if token_name and (StateConfig.priority_tokens[token_name] or TaskPrioTokens[token_name]) then
					bucket1 = field_bucket.PriorityToken
				elseif buff_name then
					bucket1 = field_bucket.BuffToken
					value = { Pos = pos, Name = buff_name }
				end

				const egg_key = item_icons[icon]
				if egg_key then
					bucket2 = field_bucket.ItemToken
					item_key = egg_key
				end
			end

			bucket1[id] = value
			if bucket2 then
				bucket2[id] = pos
			end

			TokensIdMap[id] = {
				End = os.clock() + dur,
				Bucket1 = bucket1,
				Bucket2 = bucket2,
				ItemKey = item_key,
				BuffName = buff_name,
			}

			if buff_name == "Precision" and field == State.FieldName then
				const tile = GetBuffTile("Precision")
				const server_now = workspace:GetServerTimeNow()
				const combo = if tile then (tile.Combo or 0) else 0
				const time_left = if tile then math.max(0, tile.TimerDur - (server_now - tile.TimerStart)) else 0
				const bag_pct = Pollen.Value / math.max(1, Capacity.Value) * 100

				if
					StateConfig.precise and (combo < 10 or time_left <= StateConfig.precise_refresh_sec)
					or StateConfig.convert_precise_stand
						and bag_pct > 90
						and bag_pct >= StateConfig.convert_precise_stand_at
				then
					Manager.CancelTask2("precise_maintain")
				end
			end
		end

		if not StateConfig.hide_tokens or StateConfig.hide_honey_tokens and icon ~= HONEY then
			return original(name, data)
		end
	elseif name == "Collect" then
		const data = t :: Types.TokenCollectData
		const id = data.ID
		const token = TokensIdMap[id]

		if token then
			TokensIdMap[id] = nil
			token.Bucket1[id] = nil

			const bucket2 = token.Bucket2
			if bucket2 then
				bucket2[id] = nil
			end
		end
	end

	if name ~= "Spawn" then
		return original(name, t)
	end
end

if func then
	original = hookfunction(func, newcclosure(on_event))
	Hooks[func] = true
end
return nil
