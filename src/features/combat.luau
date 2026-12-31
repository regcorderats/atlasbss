const Types = require("@s/types")
const State = require("@s/state")
const Context = State.Context
const StateConfig = require("@s/core/config").State

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat

const Remotes = require("@s/remotes")
const Items = require("@s/listeners/state").Items
const KillTimes = Items.KillTime

const Field = require("@s/movement/field")
const SetField = Field.Set
const FindField = Field.Find
const Materials = require("@s/features/materials").Run
const Farm = require("@s/tasks").Farm

const BABY_LOVE_DURATION = 30
const BABY_LOVE_TIMEOUT = 90
const DAY_SECONDS = 86400

local daily_day = -1
local vicious_daily_claimed = false
local windy_daily_kills = 0
local windy_degraded = false

const function sync_day()
	const today = math.floor(workspace:GetServerTimeNow() / DAY_SECONDS)
	if today ~= daily_day then
		daily_day = today
		vicious_daily_claimed = false
		windy_daily_kills = 0
		windy_degraded = false
	end
end

const function MarkViciousDaily()
	sync_day()
	vicious_daily_claimed = true
end

const function HasViciousDaily(): boolean
	sync_day()
	return vicious_daily_claimed
end

const function MarkWindyDegraded()
	sync_day()
	windy_degraded = true
end

const function IsWindyDegraded(): boolean
	sync_day()
	return windy_degraded
end

const function GetWindyDailyKills(): number
	sync_day()
	return windy_daily_kills
end

const function OnMonsterKill(mob_type: string, amount: number?)
	sync_day()
	if mob_type == "Windy Bee" then
		windy_daily_kills += amount or 1
	elseif string.find(mob_type, "Vicious Bee", 1, true) then
		vicious_daily_claimed = true
	end
end

const function GetMondoTimeLeft(): number
	if Items.Mondo and Items.Mondo.Parent then
		return 0
	end

	const clock_part = workspace:FindFirstChild("Clock")
	const surface = if clock_part then clock_part:FindFirstChild("SurfaceGui") else nil
	const label = if surface then surface:FindFirstChild("TextLabel") else nil

	if label and label:IsA("TextLabel") then
		const mins, secs = string.match(label.Text, "(%d+):(%d+)")
		const m = if mins then tonumber(mins) else nil
		const s = if secs then tonumber(secs) else nil

		if m and s then
			return m * 60 + s
		end
	end

	return 3600 - (math.floor(workspace:GetServerTimeNow()) % 3600)
end

const function FindWindyCloud(): (BasePart?, string?)
	const npc_bees = workspace:FindFirstChild("NPCBees")
	if not npc_bees then
		return nil, nil
	end

	for _, child in npc_bees:GetChildren() do
		if child.Name == "Windy" then
			const part = if child:IsA("BasePart")
				then child
				elseif child:IsA("Model") then child:FindFirstChild("HumanoidRootPart") or child.PrimaryPart
				else nil

			if part and part:IsA("BasePart") then
				const field = FindField(part.Position)
				if field then
					return part, field
				end
			end
		end
	end

	return nil, nil
end

const function GetActiveWindyField(): string?
	for mob in Items.WindyMob do
		if mob.Parent and mob:IsA("Model") then
			const root = mob:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				const field = FindField(root.Position)
				if field then
					return field
				end
			end
		end
	end

	return nil
end

const function GetRemaining(spawner: string): number?
	const remaining, total = Remotes.GetMobCooldown(spawner)
	if remaining == nil or total == nil then
		return nil
	end

	const killed = KillTimes[spawner]
	if killed then
		const now = workspace:GetServerTimeNow()
		const kill_remaining = math.max(0, total - (now - killed))
		if kill_remaining > remaining then
			return kill_remaining
		end
	end

	return remaining
end

const function IsReady(spawner: string): boolean
	const remaining = GetRemaining(spawner)
	return remaining ~= nil and remaining <= 0
end

const function HasBabyLove(min_left: number?): boolean
	const start = Remotes.GetBuffInfo("Baby Love")
	if not start then
		return false
	end

	const left = BABY_LOVE_DURATION - (workspace:GetServerTimeNow() - start)
	return left >= (min_left or 5)
end

const function CheckBabyLove(boss_name: string): boolean
	if not StateConfig.baby_love or HasBabyLove(10) then
		return true
	end

	if not StateConfig.baby_love_farm then
		return false
	end

	const console = assert(State.Console)
	console.Status(nil, "Farming Baby Love for", boss_name)
	SetField(StateConfig.field, true)

	const end_time = os.clock() + BABY_LOVE_TIMEOUT
	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.baby_love
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and os.clock() < end_time
	do
		if HasBabyLove(10) then
			return true
		end

		Farm()
		Heartbeat:Wait()
	end

	return HasBabyLove(5)
end

const function UseMaterials(context: Types.Context, boss_name: string)
	const stingers = if StateConfig.stingers then StateConfig.stingers_wl[boss_name] else nil
	const starsaw = if StateConfig.starsaw then StateConfig.starsaw_wl[boss_name] else nil

	if stingers or starsaw then
		Materials(context, {
			Skip = true,
			Stingers = stingers,
			StarSaw = starsaw,
		})
	end
end

const function CollectLoot(origin: Vector3, field: string?, range: number?, duration: number?): boolean
	const options: Types.Context = {
		Origin = origin,
		Range = range or (if field then 35 else 55),
		SkipFlower = true,
		SkipMask = true,
		SkipMats = true,
		SkipConvert = true,
		SkipSprinklers = true,
		SkipStatus = true,

		NoFarm = true,
		LootOnly = true,
		LootTreats = true,
		IgnorePrioBuff = true,
		IgnoreTokenLink = true,
	}

	if field then
		SetField(field)
		options.Range = range
	else
		options.NoField = true
		options.IgnorePrio = true
		options.IgnoreHeight = true
	end

	const old = table.clone(Context)
	const bucket = assert(Items.Field[field or "None"])
	const end_time = os.clock() + (duration or (if field then 4 else 8))
	const idle_limit = if field and range then 1.5 else 2.5
	local last_loot: number?

	while
		State.Active
		and StateConfig.autofarm
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and os.clock() < end_time
	do
		const has_sticker = next(bucket.Sticker) ~= nil
		if field then
			options.Range = if has_sticker then nil else range
		end

		if has_sticker or next(bucket.ItemToken) or next(bucket.TreatToken) then
			last_loot = os.clock()
		elseif last_loot and os.clock() - last_loot > idle_limit then
			break
		end

		Farm(options)
		Heartbeat:Wait()
	end

	if Context.Cancelled then
		return false
	end

	table.clear(Context)
	for key, value in old do
		Context[key] = value
	end

	return true
end

const function GetFlyingEntityPos(entry: unknown): Vector3?
	if type(entry) ~= "table" then
		return nil
	end

	const raw = entry :: any
	const entity = if raw.Entity then raw.Entity else raw
	if type(entity) ~= "table" or entity.Alive == false then
		return nil
	end

	if typeof(entity.Pos) == "Vector3" then
		return entity.Pos
	elseif typeof(entity.Part) == "Instance" and (entity.Part :: Instance):IsA("BasePart") then
		return (entity.Part :: BasePart).Position
	end

	return nil
end

const function IsRoboPartyActive(): boolean
	const screen = Services.LocalPlayer.PlayerGui:FindFirstChild("ScreenGui")
	const info = if screen then screen:FindFirstChild("RoboPartyInfo") else nil
	if info and info:IsA("GuiObject") and info.Visible then
		return true
	end

	return next(Items.PartyCog) ~= nil
		or next(Items.PartyCogTurret) ~= nil
		or next(Items.PartyMech) ~= nil
		or next(Items.PartyMegaMech) ~= nil
end

return {
	GetRemaining = GetRemaining,
	IsReady = IsReady,
	HasBabyLove = HasBabyLove,
	CheckBabyLove = CheckBabyLove,
	UseMaterials = UseMaterials,
	CollectLoot = CollectLoot,

	MarkViciousDaily = MarkViciousDaily,
	HasViciousDaily = HasViciousDaily,
	MarkWindyDegraded = MarkWindyDegraded,
	IsWindyDegraded = IsWindyDegraded,
	GetWindyDailyKills = GetWindyDailyKills,
	OnMonsterKill = OnMonsterKill,

	GetMondoTimeLeft = GetMondoTimeLeft,
	FindWindyCloud = FindWindyCloud,
	GetActiveWindyField = GetActiveWindyField,
	GetFlyingEntityPos = GetFlyingEntityPos,
	IsRoboPartyActive = IsRoboPartyActive,
}
