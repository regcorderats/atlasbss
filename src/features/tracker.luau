-- Live Bee Honey Estimator & All-Combo Trigger Tracker (Facade)
-- Delegates to:
--   - tracker_pollen.luau: ServerItemPackEvent pollen/honey & bag-convert attribution
--   - tracker_combos.luau: Hive Combos, Passives/Star Saw, Pentamarks & Petals
--   - tracker_report.luau: Plain-text clipboard report formatting

const Services = require("@s/services")
const Player = Services.LocalPlayer
const TrackerPollen = require("@s/features/tracker_pollen")
const TrackerCombos = require("@s/features/tracker_combos")
const TrackerReport = require("@s/features/tracker_report")

export type HoneyEntry = {
	Key: string, -- Bee name (e.g. "Precise") or Source name (e.g. "Flame", "Tool")
	Label: string, -- Display label (e.g. "Precise Bee", "Flame")
	Kind: "Bee" | "Source",
	RawPollen: number,
	BagPollen: number,
	InstantHoney: number,
	ConvertedBagHoney: number,
	DirectHoney: number,
	Hits: number,
	Crits: number,
	SuperCrits: number,
}

export type HoneyRow = {
	Key: string,
	Label: string,
	Kind: "Bee" | "Source",
	BeeCount: number,
	GiftedCount: number,
	EstimatedHoney: number,
	AvgPerBee: number,
	SharePct: number,
	RawPollen: number,
	InstantHoney: number,
	ConvertedBagHoney: number,
	DirectHoney: number,
	Hits: number,
	Crits: number,
	SuperCrits: number,
}

export type HiveComboRow = {
	Name: string,
	DisplayName: string,
	Color: Color3,
	IsConditional: boolean,
	ConditionLabel: string,
	Triggers: number,
	RatePerMin: number,
	LastTriggered: number?,
	Description: string,
}

export type PassiveComboRow = {
	Name: string,
	Triggers: number,
	Progress: number,
	MaxProgress: number,
	CooldownRem: number,
	RatePerHr: number,
	LastTriggered: number?,
}

export type PetalTrackRow = {
	Color: string,
	Color3: Color3,
	Count: number,
	RatePerHr: number,
	SharePct: number,
}

export type PollenCategoryRow = {
	Name: string,
	Pollen: number,
	SharePct: number,
}

export type AbilityPollenRow = {
	Name: string,
	Pollen: number,
	SharePct: number,
}

export type TrackerSnapshot = {
	Paused: boolean,
	Elapsed: number,
	SessionHoney: number,
	TotalEstimatedHoney: number,
	TotalRawPollen: number,
	TotalInstantHoney: number,
	TotalConvertedBagHoney: number,
	TotalDirectHoney: number,
	Bees: { HoneyRow },
	Sources: { HoneyRow },
	All: { HoneyRow },
	PollenCategories: { PollenCategoryRow },
	TopAbilities: { AbilityPollenRow },
	HiveCombos: { HiveComboRow },
	Passives: { PassiveComboRow },
	TotalHiveComboTriggers: number,
	TotalPassiveTriggers: number,
	TotalPetalsCaught: number,
	PetalsPerHour: number,
	PetalsByColor: { PetalTrackRow },
}

const honey_val = Player.CoreStats.Honey

local paused = false
local start_clock = os.clock()
local paused_accum = 0
local pause_started: number? = nil
local start_honey = honey_val.Value

const function get_elapsed(): number
	const now = os.clock()
	const extra_pause = if pause_started then now - pause_started else 0
	return math.max(1, now - start_clock - paused_accum - extra_pause)
end

const function OnItemPackEvent(action: unknown, pack: unknown)
	TrackerPollen.OnItemPackEvent(action, pack, paused, TrackerCombos.FireSignal)
end

const function GetSnapshot(): TrackerSnapshot
	const elapsed = get_elapsed()
	const elapsed_min = math.max(1 / 60, elapsed / 60)
	const elapsed_hr = math.max(1 / 3600, elapsed / 3600)
	const session_honey = math.max(0, honey_val.Value - start_honey)

	const pollen = TrackerPollen.BuildSnapshotData()
	const combos = TrackerCombos.BuildSnapshotData(elapsed_min, elapsed_hr)

	return {
		Paused = paused,
		Elapsed = elapsed,
		SessionHoney = session_honey,
		TotalEstimatedHoney = pollen.TotalEstimatedHoney,
		TotalRawPollen = pollen.TotalRawPollen,
		TotalInstantHoney = pollen.TotalInstantHoney,
		TotalConvertedBagHoney = pollen.TotalConvertedBagHoney,
		TotalDirectHoney = pollen.TotalDirectHoney,
		Bees = pollen.Bees,
		Sources = pollen.Sources,
		All = pollen.All,
		PollenCategories = pollen.PollenCategories,
		TopAbilities = pollen.TopAbilities,
		HiveCombos = combos.HiveCombos,
		Passives = combos.Passives,
		TotalHiveComboTriggers = combos.TotalHiveComboTriggers,
		TotalPassiveTriggers = combos.TotalPassiveTriggers,
		TotalPetalsCaught = combos.TotalPetalsCaught,
		PetalsPerHour = combos.PetalsPerHour,
		PetalsByColor = combos.PetalsByColor,
	}
end

const function Reset()
	start_clock = os.clock()
	paused_accum = 0
	pause_started = if paused then start_clock else nil
	start_honey = honey_val.Value

	TrackerPollen.Reset()
	TrackerCombos.Reset()
end

const function SetPaused(state: boolean)
	if paused == state then
		return
	end
	paused = state
	TrackerCombos.SetPaused(state)
	const now = os.clock()
	if paused then
		pause_started = now
	elseif pause_started then
		paused_accum += now - pause_started
		pause_started = nil
	end
end

const function TogglePause(): boolean
	SetPaused(not paused)
	return paused
end

const function IsPaused(): boolean
	return paused
end

const function BuildTextReport(): string
	return TrackerReport.BuildTextReport(GetSnapshot())
end

return {
	OnItemPackEvent = OnItemPackEvent,
	OnPassiveEvent = TrackerCombos.OnPassiveEvent,
	OnBuffEvent = TrackerCombos.OnBuffEvent,
	OnAbilityTokenEvent = TrackerCombos.OnAbilityTokenEvent,
	OnStationEvent = TrackerCombos.OnStationEvent,
	OnLocalFX = TrackerCombos.OnLocalFX,
	OnPetalCollected = TrackerCombos.OnPetalCollected,
	OnAlert = TrackerCombos.OnAlert,
	SyncHiveCombos = TrackerCombos.SyncHiveCombos,
	SyncExistingPassives = TrackerCombos.SyncExistingPassives,
	GetStarSawState = TrackerCombos.GetStarSawState,
	GetSnapshot = GetSnapshot,
	Reset = Reset,
	SetPaused = SetPaused,
	TogglePause = TogglePause,
	IsPaused = IsPaused,
	BuildTextReport = BuildTextReport,
}
