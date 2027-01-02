const StateConfig = require("@s/core/config").State
const Items = require("@s/listeners/state").Items
const Listeners = require("@s/core/listeners")

const State = require("@s/state")
const Context = State.Context

const Manager = require("@s/core/manager")
const EnabledTasks = Manager.EnabledTasks
const Cancel = Manager.Cancel
const CancelTask1 = Manager.CancelTask1
const CancelTask2 = Manager.CancelTask2

const Vicious = require("@s/features/vicious")
const DistanceSq = require("@s/movement/walk").HorizontalDistanceSquared

const avoid = Items.Avoid
const guiding = Items.Guiding
const fuzz_bombs = Items.Fuzzbomb
const waiting_thorns = Items.WaitingThorn
const warning_disks: { [Instance]: Vector3? } = {}
const thorn_parts: { [Instance]: BasePart? } = {}

const clock = os.clock
const task_delay = task.delay
local last_cancel = clock() - 10

const function resolve_thorn_part(instance: Instance): BasePart?
	if instance:IsA("BasePart") then
		return instance
	elseif instance:IsA("Model") then
		const primary = instance.PrimaryPart
		if primary then
			return primary
		end
		const child = instance:FindFirstChildWhichIsA("BasePart")
		if child then
			return child
		end
	end
	return nil
end

const function track_waiting_thorn(instance: Instance)
	const part = resolve_thorn_part(instance)
	if not part then
		return
	end

	thorn_parts[instance] = part

	const function register(): boolean
		if not instance.Parent or not part.Parent or not Listeners.Get("particles1") then
			return true
		end

		const field = Vicious.ResolveField(part.Position, 35)
		if not field then
			return false
		end

		waiting_thorns[part] = field
		if StateConfig.vicious and Vicious.CanFieldMatch(field) then
			EnabledTasks.vicious = true
			CancelTask1("vicious")
		end
		return true
	end

	if register() then
		return
	end

	task.spawn(function()
		const deadline = clock() + 1
		while clock() < deadline do
			task.wait(0.1)
			if register() then
				return
			end
		end
	end)
end

const function untrack_waiting_thorn(instance: Instance)
	const part = thorn_parts[instance]
	if part then
		thorn_parts[instance] = nil
		waiting_thorns[part] = nil
	elseif instance:IsA("BasePart") then
		waiting_thorns[instance] = nil
	end
end

const function attach_wts(wts: Instance)
	if Listeners.Get("wts1") then
		return
	end

	Listeners.Add("wts1", wts.ChildAdded:Connect(track_waiting_thorn))
	Listeners.Add("wts2", wts.ChildRemoved:Connect(untrack_waiting_thorn))

	for _, child in wts:GetChildren() do
		track_waiting_thorn(child)
	end
end

const function added(instance: Instance)
	if instance.Name == "WTs" then
		attach_wts(instance)
		return
	end

	if not instance:IsA("BasePart") and not instance:IsA("Folder") then
		return
	end

	const name = instance.Name
	if name == "WarningDisk" and instance:IsA("BasePart") then
		const size_x = instance.Size.X
		if size_x >= 6 and size_x <= 14 then
			const pos = instance.Position
			const radius = size_x * 0.5 + 3
			warning_disks[instance] = pos
			avoid[pos] = radius

			if State.Status == "farm" or Items.Vicious ~= nil then
				const now = clock()
				const root = State.Root
				const immediate = root ~= nil and DistanceSq(root.Position, pos) <= (radius + 3) * (radius + 3)
				const min_gap = if immediate then 0.25 else 1

				if now - last_cancel > min_gap then
					last_cancel = now
					Context.Cancelled2 = true
				end
			end
		end
	elseif name == "Guiding Star" then
		guiding[instance] = {}
		Cancel("guiding", StateConfig.guiding, State.Task1, "Cancelled", true)
	elseif name == "DustBunnyInstance" and StateConfig.fuzz_bombs and instance:IsA("BasePart") then
		const plane = instance:WaitForChild("Plane", 2)

		if plane and plane:IsA("BasePart") and instance.Parent and Listeners.Get("particles1") then
			fuzz_bombs[instance] = {
				Plane = plane,
			}

			EnabledTasks.fuzz_bombs = true
			CancelTask2("fuzz_bombs")
		end
	end
end

const function removed(instance: Instance)
	if not instance:IsA("BasePart") and not instance:IsA("Folder") then
		return
	end

	const name = instance.Name
	if name == "WarningDisk" then
		const pos = warning_disks[instance]
		warning_disks[instance] = nil
		if pos then
			task_delay(1.8, function()
				avoid[pos] = nil
			end)
		end
	elseif name == "Guiding Star" then
		guiding[instance] = nil
	elseif name == "DustBunnyInstance" then
		fuzz_bombs[instance] = nil
	end
end

const particles = workspace.Particles
Listeners.Add("particles1", particles.ChildAdded:Connect(added))
Listeners.Add("particles2", particles.ChildRemoved:Connect(removed))

const existing_wts = particles:FindFirstChild("WTs")
if existing_wts then
	attach_wts(existing_wts)
end

return nil
