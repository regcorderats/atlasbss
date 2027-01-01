const Types = require("@s/types")
const StateConfig = require("@s/core/config").State
const Listeners = require("@s/core/listeners")

const Remotes = require("@s/remotes")
const LocalAnimation = Remotes.LocalAnimation
const Events = Remotes.Events

const Items = require("@s/listeners/state").Items

const RbcMobsIdToBucket = Items.RbcMobsIdToBucket
const GoldCog = Items.GoldCog

const Cog = Items.Cog
const CogTurret = Items.CogTurret
const Mech = Items.Mech
const MegaMech = Items.MegaMech
const PartyCog = Items.PartyCog
const PartyCogTurret = Items.PartyCogTurret
const PartyMech = Items.PartyMech
const PartyMegaMech = Items.PartyMegaMech

-- stylua: ignore
const instances_map, modules = {}, {
	"LocalCogmowers",
	"LocalCogturrets",
	"LocalMechsquitos",
	"LocalMegaMechsquitos",
}

for _, module in modules do
	const m = (require :: any)((LocalAnimation :: any)[module])
	instances_map[module] = debug.getupvalue(m.Init, 1)
end

const function resolve_bucket(type_name: string?, params: any): Types.RbcMobsBucket?
	if not type_name or type_name == "Bee" then
		return nil
	end

	const gold = params and params.Gold
	const party = params and params.Party

	if type_name == "Cogmower" then
		return if gold then GoldCog elseif party then PartyCog else Cog
	elseif type_name == "Cogturret" then
		return if party then PartyCogTurret else CogTurret
	elseif type_name == "Mechsquito" then
		return if party then PartyMech else Mech
	elseif type_name == "MegaMechsquito" or type_name == "Mega Mechsquito" then
		return if party then PartyMegaMech else MegaMech
	end

	return nil
end

const function track_entity(id: number, data: Types.EntityData?)
	if not data or not Listeners.Get("rbc_mobs_create") then
		return
	end

	const bucket = resolve_bucket(data.TypeName, data.ClientParams)
	if not bucket then
		return
	end

	const instance = Remotes.FlyingEntitiesByID[id]
	if instance then
		bucket[id] = instance
		RbcMobsIdToBucket[id] = bucket
		return
	end

	-- Defer once if our passive listener fired before LocalFlyingEntity registered the entity
	task.defer(function()
		if not Listeners.Get("rbc_mobs_create") then
			return
		end
		const ent = Remotes.FlyingEntitiesByID[id]
		if ent then
			bucket[id] = ent
			RbcMobsIdToBucket[id] = bucket
		end
	end)
end

const function on_create(id: number, _pos: Vector3?, _facing: Vector3?, data: Types.EntityData?)
	track_entity(id, data)
end

const function on_destroy(id: number)
	const bucket = RbcMobsIdToBucket[id]
	if bucket then
		bucket[id] = nil
		RbcMobsIdToBucket[id] = nil
	end
end

const function get_existing()
	for _, map in instances_map do
		for _, instance in map do
			const model = instance.Model
			const entity = instance.Entity
			if not model or not entity then
				continue
			end

			const name = model.Name
			const party = string.find(name, "Party") ~= nil
			const gold = string.find(name, "Gold") ~= nil

			local bucket: Types.RbcMobsBucket? = nil
			if string.find(name, "Cogmower") then
				bucket = if gold then GoldCog elseif party then PartyCog else Cog
			elseif string.find(name, "Cogturret") then
				bucket = if party then PartyCogTurret else CogTurret
			elseif string.find(name, "Mega Mechsquito") or string.find(name, "MegaMechsquito") then
				bucket = if party then PartyMegaMech else MegaMech
			elseif string.find(name, "Mechsquito") then
				bucket = if party then PartyMech else Mech
			end

			if bucket then
				const id = entity.ID
				bucket[id] = instance
				RbcMobsIdToBucket[id] = bucket
			end
		end
	end
end

return function()
	const enabled = StateConfig.roboparty or StateConfig.rbc_enabled or StateConfig.avoid_mobs

	if not enabled then
		Listeners.Disconnect("rbc_mobs_create")
		Listeners.Disconnect("rbc_mobs_destroy")

		table.clear(RbcMobsIdToBucket)
		table.clear(GoldCog)

		table.clear(Cog)
		table.clear(CogTurret)
		table.clear(Mech)
		table.clear(MegaMech)

		table.clear(PartyCog)
		table.clear(PartyCogTurret)
		table.clear(PartyMech)
		table.clear(PartyMegaMech)
	elseif not Listeners.Get("rbc_mobs_create") then
		get_existing()
		Listeners.Add("rbc_mobs_create", Events.FlyingEntityCreate.OnClientEvent:Connect(on_create))
		Listeners.Add("rbc_mobs_destroy", Events.FlyingEntityDestroy.OnClientEvent:Connect(on_destroy))
	end
end
