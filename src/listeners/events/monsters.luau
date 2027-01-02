const Types = require("@s/types")
const StateConfig = require("@s/core/config").State
const Items = require("@s/listeners/state").Items

const State = require("@s/state")
const Context = State.Context

const Manager = require("@s/core/manager")
const EnabledTasks = Manager.EnabledTasks

const Player = require("@s/services").LocalPlayer
const Listeners = require("@s/core/listeners")
const FindField = require("@s/movement/field").Find
const Vicious = require("@s/features/vicious")

const Mobs = Items.Mob
const tracked_bosses: { [Instance]: BossKey? } = {}
type BossKey = "CocoCrab" | "KingBeetle" | "StumpSnail" | "TunnelBear"

const boss_keys: { read [string]: BossKey? } = {
	["Coconut Crab (Lvl 12)"] = "CocoCrab",
	["King Beetle (Lvl 7)"] = "KingBeetle",
	["Stump Snail (Lvl 6)"] = "StumpSnail",
	["Tunnel Bear (Lvl 9)"] = "TunnelBear",
}
const partial_buckets: { read [string]: Types.MonsterBucket? } = {
	Stick = Items.StickBug,
	Snowbear = Items.Snowbear,
	["Windy Bee"] = Items.WindyMob,
	["Commando Chick"] = Items.Commando,
}

const function find_bucket(name: string): Types.MonsterBucket?
	for search, bucket in partial_buckets do
		if string.find(name, search, 1, true) then
			return bucket
		end
	end

	return nil
end

const function set_boss(key: BossKey, model: Model?)
	Items[key] = model

	if key == "StumpSnail" then
		EnabledTasks.avoid_snail = if model then true else nil
	end
end

const function added(instance: Instance)
	if not instance:IsA("Model") then
		return
	end

	const name = instance.Name
	if name == "Mondo Chick (Lvl 8)" then
		Items.Mondo = instance
		EnabledTasks.avoid_mondo = true

		if State.Task1 and EnabledTasks.mondo then
			Context.Cancelled = true
		elseif State.Task2 then
			Context.Cancelled2 = true
		end

		return
	end

	const key: BossKey? = boss_keys[name]
		or if string.find(name, "Coconut Crab", 1, true)
			then "CocoCrab"
			elseif string.find(name, "King Beetle", 1, true) then "KingBeetle"
			elseif string.find(name, "Stump Snail", 1, true) then "StumpSnail"
			elseif string.find(name, "Tunnel Bear", 1, true) then "TunnelBear"
			else nil
	if key then
		const target = instance:WaitForChild("Target", 2)
		if not target or not target:IsA("ObjectValue") or not instance.Parent or not Listeners.Get("monsters1") then
			return
		end

		-- Target.Value can replicate a frame or two after the ObjectValue child is added
		if target.Value == nil then
			const deadline = os.clock() + 1.5
			while
				target.Value == nil
				and os.clock() < deadline
				and instance.Parent
				and target.Parent
				and Listeners.Get("monsters1")
			do
				task.wait(0.05)
			end
		end

		if target.Value == Player and instance.Parent then
			tracked_bosses[instance] = key
			set_boss(key, instance)
		end

		return
	end

	const bucket = find_bucket(name)
	if bucket then
		bucket[instance] = true
		if (bucket == Items.WindyMob and StateConfig.windy) or (bucket == Items.Snowbear and StateConfig.snowbear) then
			Manager.CancelTask1("rare")
		end
		return
	end

	const vicious = string.find(name, "Vicious", 1, true) ~= nil
	const aphid = not vicious and string.find(name, "Aphid", 1, true) ~= nil

	if vicious or aphid then
		const root = instance:WaitForChild("HumanoidRootPart", 2)
		if not root or not root:IsA("BasePart") or not instance.Parent or not Listeners.Get("monsters1") then
			return
		end

		local field: string? = if vicious then Vicious.ResolveField(root.Position, 45) else FindField(root.Position)
		if vicious and not field then
			const deadline = os.clock() + 0.8
			while os.clock() < deadline and instance.Parent and root.Parent and Listeners.Get("monsters1") do
				task.wait(0.1)
				field = Vicious.ResolveField(root.Position, 45)
				if field then
					break
				end
			end
		end

		if not field then
			return
		end

		if vicious then
			const vicious_data: Types.ViciousData = {
				Instance = instance,
				Gifted = string.find(name, "Gifted Vicious", 1, true) ~= nil,
				Lvl = tonumber(string.match(name, "%d+")) or 1,
				Field = field,
				Root = root,
			}
			Items.Vicious = vicious_data

			EnabledTasks.vicious = StateConfig.vicious
			EnabledTasks.avoid_vicious = true
			if StateConfig.vicious and Vicious.ShouldKill(vicious_data) then
				Manager.CancelTask1("vicious")
			end
		else
			Items.Aphid[instance] = { Field = field, Root = root }
			if StateConfig.aphid then
				EnabledTasks.avoid_aphid = true
				Manager.CancelTask1("mobs")
				Manager.CancelTask2("avoid_aphid")
			end
		end
	else
		Mobs[instance] = true
		const t1 = State.Task1

		if t1 and t1.Name == "ant_challenge" then
			Context.Cancelled = true
		end

		if
			StateConfig.avoid_mobs
			and (
				string.find(name, "Ladybug", 1, true)
				or string.find(name, "Rhino", 1, true)
				or string.find(name, "Spider", 1, true)
				or string.find(name, "Mantis", 1, true)
				or string.find(name, "Scorpion", 1, true)
				or string.find(name, "Werewolf", 1, true)
				or string.find(name, "Nymph", 1, true)
			)
		then
			if string.find(name, "Nymph", 1, true) then
				Manager.Cancel("avoid_mobs", true, State.Task2, "Cancelled2", true)
			else
				const target = instance:WaitForChild("Target", 2)
				if target and target:IsA("ObjectValue") and instance.Parent and Listeners.Get("monsters1") then
					const value = target.Value

					if value and value.Name == Player.Name then
						Manager.Cancel("avoid_mobs", true, State.Task2, "Cancelled2", true)
					end
				end
			end
		end
	end
end

const function removed(instance: Instance)
	const key = tracked_bosses[instance]
	const vicious = Items.Vicious

	if key then
		tracked_bosses[instance] = nil
		set_boss(key, nil)
	elseif Items.Mondo == instance then
		Items.Mondo = nil
		EnabledTasks.avoid_mondo = nil
	elseif vicious and vicious.Instance == instance then
		Items.Vicious = nil
		EnabledTasks.avoid_vicious = nil
		EnabledTasks.vicious = if StateConfig.vicious then true else nil
	elseif Items.Aphid[instance] then
		Items.Aphid[instance] = nil
		if not next(Items.Aphid) then
			EnabledTasks.avoid_aphid = nil
		end
	elseif Mobs[instance] then
		Mobs[instance] = nil
	elseif instance:IsA("Model") then
		const bucket = find_bucket(instance.Name)

		if bucket then
			bucket[instance] = nil
		end
	end
end

const monsters = workspace.Monsters
Listeners.Add("monsters1", monsters.ChildAdded:Connect(added))
Listeners.Add("monsters2", monsters.ChildRemoved:Connect(removed))

for _, instance in monsters:GetChildren() do
	task.spawn(added, instance)
end

return nil
