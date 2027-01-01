const Types = require("@s/types")
const State = require("@s/state")
const Context = State.Context

const StateConfig = require("@s/core/config").State
const Listeners = require("@s/core/listeners")
const FindField = require("@s/movement/field").Find

const Manager = require("@s/core/manager")
const EnabledTasks = Manager.EnabledTasks

const Puffshrooms = require("@s/features/puffshrooms")
const Rarities = Puffshrooms.Rarities

const Items = require("@s/listeners/state").Items
const Bucket = Items.Puffshroom

const TIMER_COLOR = Color3.fromRGB(157, 114, 73)
const pending: { [Instance]: boolean? } = {}

const function is_timer_color(c: Color3): boolean
	return math.abs(c.R - TIMER_COLOR.R) <= 0.04
		and math.abs(c.G - TIMER_COLOR.G) <= 0.04
		and math.abs(c.B - TIMER_COLOR.B) <= 0.04
end

const function find_time_label_once(gui: Instance): TextLabel?
	for _, row in gui:GetChildren() do
		if row.Name ~= "BarRow" then
			continue
		end

		const bar = row:FindFirstChild("Bar")
		const fill = if bar then bar:FindFirstChild("FillBar") else nil
		const label = if bar then bar:FindFirstChild("NumberLabel") else nil

		if fill and label and fill:IsA("Frame") and label:IsA("TextLabel") then
			if
				is_timer_color(fill.BackgroundColor3)
				or string.find(label.Text, "[Tt]ime") ~= nil
				or string.find(label.Text, "%d+:%d+") ~= nil
				or string.find(label.Text, "%d+%s*[sS]$") ~= nil
			then
				return label
			end
		end
	end

	return nil
end

const function wait_time_label(gui: Instance, instance: Instance): TextLabel?
	const deadline = os.clock() + 2
	repeat
		const found = find_time_label_once(gui)
		if found then
			return found
		end
		task.wait(0.1)
	until not instance.Parent or os.clock() >= deadline or not Listeners.Get("puffshrooms1")

	return find_time_label_once(gui)
end

const function notify_spawned(data: Types.Puffshroom)
	const t1 = State.Task1
	if Items.PuffshroomLooting or not t1 or not Puffshrooms.IsAllowed(data) then
		return
	end

	const current = Items.PuffshroomCurrent
	const current_data = if current then Bucket[current] else nil
	const prio = Manager.Priorities.puffshrooms

	if
		t1.Name ~= "puffshrooms" and prio and prio < t1.Priority
		or t1.Name == "puffshrooms" and (not current_data or Puffshrooms.ShouldInterrupt(data, current_data))
	then
		Items.PuffshroomCurrent = nil
		Context.Cancelled = true
	end
end

const function attach_entry(
	instance: Instance,
	stem: BasePart,
	name_label: TextLabel?,
	time_label: TextLabel?,
	pos: Vector3,
	field: string
)
	const rarity_name = string.match(instance.Name, "Model(%a+)") or "Common"
	const rarity = Rarities[rarity_name] or 1
	const initial_lvl = if name_label then (Puffshrooms.ParseLevel(name_label.Text) or 1) else 1

	const data: Types.Puffshroom = {
		Rarity = rarity,
		RarityName = rarity_name,
		Level = initial_lvl,
		TimeLabel = time_label,
		NameLabel = name_label,
		Stem = stem,

		Pos = pos,
		Field = field,
	}

	Bucket[instance] = data
	EnabledTasks.puffshrooms = true

	if name_label then
		local conn: RBXScriptConnection?
		conn = name_label:GetPropertyChangedSignal("Text"):Connect(function()
			if not Bucket[instance] then
				if conn then
					conn:Disconnect()
				end
				return
			end

			const parsed = Puffshrooms.ParseLevel(name_label.Text)
			if parsed and parsed ~= data.Level then
				data.Level = parsed
				notify_spawned(data)
			end
		end)
	end

	notify_spawned(data)
end

const function try_register_sync(instance: Instance): boolean
	if Bucket[instance] or not instance.Parent then
		return true
	end

	const stem = instance:FindFirstChild("Puffball Stem")
	if not stem or not stem:IsA("BasePart") then
		return false
	end

	const pos = stem.Position
	const field = FindField(pos)
	if not field then
		return false
	end

	const top = instance:FindFirstChild("Puffball Top")
	const attachment = if top then top:FindFirstChild("Attachment") else nil
	const gui = if attachment then attachment:FindFirstChild("Gui") else nil
	const name_row = if gui then gui:FindFirstChild("NameRow") else nil
	const name_label = if name_row then name_row:FindFirstChild("TextLabel") else nil

	if not gui or not name_label or not name_label:IsA("TextLabel") then
		return false
	end

	if not Puffshrooms.ParseLevel(name_label.Text) then
		return false
	end

	const time_label = find_time_label_once(gui)
	if not time_label then
		return false
	end

	attach_entry(instance, stem, name_label, time_label, pos, field)
	return true
end

const function added(instance: Instance)
	if Bucket[instance] or pending[instance] then
		return
	end
	pending[instance] = true

	-- Match LocalPuffshrooms replication wait so stem CFrame and Gui labels are populated
	task.wait()

	if not instance.Parent or not Listeners.Get("puffshrooms1") then
		pending[instance] = nil
		return
	end

	const stem = instance:WaitForChild("Puffball Stem", 2)
	if not stem or not stem:IsA("BasePart") then
		pending[instance] = nil
		return
	end

	const top = instance:WaitForChild("Puffball Top", 2)
	const attachment = if top then top:WaitForChild("Attachment", 2) else nil
	const gui = if attachment then attachment:WaitForChild("Gui", 2) else nil
	const name_row = if gui then gui:WaitForChild("NameRow", 2) else nil
	const name_label_inst = if name_row then name_row:WaitForChild("TextLabel", 2) else nil
	const name_label = if name_label_inst and name_label_inst:IsA("TextLabel") then name_label_inst else nil

	if not gui or not name_label then
		pending[instance] = nil
		return
	end

	-- Wait briefly for NameRow text and stem position to finish replicating
	const level_deadline = os.clock() + 1
	while instance.Parent and os.clock() < level_deadline and not Puffshrooms.ParseLevel(name_label.Text) do
		task.wait(0.05)
	end

	local pos = stem.Position
	local field = FindField(pos)
	const pos_deadline = os.clock() + 1.5
	while not field and instance.Parent and os.clock() < pos_deadline do
		task.wait(0.1)
		pos = stem.Position
		field = FindField(pos)
	end

	const time_label = wait_time_label(gui, instance)
	pending[instance] = nil

	if not field or not instance.Parent or not Listeners.Get("puffshrooms1") or Bucket[instance] then
		return
	end

	attach_entry(instance, stem, name_label, time_label, pos, field)
end

const function removed(instance: Instance)
	Bucket[instance] = nil
	pending[instance] = nil
end

const function sync_puffs()
	if not Listeners.Get("puffshrooms1") then
		return
	end

	const happenings = workspace:FindFirstChild("Happenings")
	const puffs = if happenings then happenings:FindFirstChild("Puffshrooms") else nil
	if not puffs then
		return
	end

	for _, instance in puffs:GetChildren() do
		if not Bucket[instance] and not pending[instance] then
			if not try_register_sync(instance) then
				task.spawn(added, instance)
			end
		end
	end

	for instance in Bucket do
		if not instance.Parent then
			Bucket[instance] = nil
		end
	end
end

Items.PuffshroomSync = sync_puffs

return function()
	const enabled = StateConfig.puffs_enabled or StateConfig.quest_enabled and StateConfig.quest_puffs

	if enabled and not Listeners.Get("puffshrooms1") then
		const happenings = workspace:FindFirstChild("Happenings")
		const puffs = if happenings then happenings:FindFirstChild("Puffshrooms") else nil

		if puffs then
			Listeners.Add("puffshrooms1", puffs.ChildAdded:Connect(added))
			Listeners.Add("puffshrooms2", puffs.ChildRemoved:Connect(removed))

			for _, instance in puffs:GetChildren() do
				task.spawn(added, instance)
			end
		end
	elseif not enabled then
		Listeners.Disconnect("puffshrooms1")
		Listeners.Disconnect("puffshrooms2")

		table.clear(Bucket)
		table.clear(pending)
		table.clear(Items.PuffshroomSpore)
	end

	Items.PuffshroomCurrent = nil
	Items.PuffshroomLooting = nil
	Puffshrooms.SetCommittedField(nil)
	Manager.Cancel("puffshrooms", enabled, State.Task1, "Cancelled", true)
end
