export type CacheNumberMap = { [string]: number? }
export type CacheNumberMaps = { [string]: CacheNumberMap? }

export type CacheTotals = {
	GBCRem: number?,
}

export type HiveBalloonData = {
	Pollen: number,
	LastDecayUpdate: number,
	PollenReached: number,
}

export type AbilityData = {
	StartTime: number,
	UseTime: number,
	OnCooldown: boolean,
	TriggerValues: { number },
}

export type ClientStatCache = {
	Abilities: { [string]: AbilityData? },
	Accessories: { string },
	Beequips: {
		Case: { any },
		CaseSize: number,
		Storage: { any },
		StorageSize: number,
		Inbox: { any },
		Permanents: { any },
	}?,
	Collectors: { string },
	Eggs: CacheNumberMap,
	EquippedCollector: string?,
	EquippedParachute: string,
	EquippedSprinkler: string,
	Groups: { number },
	HiveBalloon: HiveBalloonData?,
	Honeycomb: { [any]: any }?,
	MiscInfo: {
		DBDrives: { Counts: { number } }?,
		[string]: any,
	}?,
	MonsterTimes: CacheNumberMap,
	PlayerActiveTimes: CacheNumberMap,
	RoboChallenges: {
		ActiveChallenge: {
			Round: number,
			RoundState: string?,
			QuestRerolls: number,
			RoundBeeRerolls: number,
			RoundUpgradeRerolls: number,
			ActiveBees: { [any]: { [any]: any } }?,
			ActiveUpgrades: { { any } }?,
			ActiveUpgradeOptions: { any }?,
			ActiveQuest: {
				Tasks: { any },
				Reward: number?,
			}?,
		}?,
	}?,
	Quests: {
		Active: { { Name: string, StartValues: { number } } },
		Completed: { string },
		PoolTimers: CacheNumberMap,
		PoolLastQuests: { [string]: string? },
	},
	Settings: {
		PlayerActivesBar: { string }?,
		RollToGifted: boolean?,
		RollToLegendary: boolean?,
		RollToMythic: boolean?,
		MusicMuted: boolean?,
		PollenPopUps: boolean?,
		PollenTextLarge: boolean?,
		Hotkeys: boolean?,
		MConvHotkey: boolean?,
		TRequests: boolean?,
		HideGlitchFX: boolean?,
		HideOtherBees: boolean?,
		HoneysuckleOn: boolean?,
		HideAds: boolean?,
	},
	Stickers: {
		BookSize: number,
		Book: { [number]: { number }? },
		Inbox: { [number]: { number }? },

		SpreadID: number,
		SpreadEpoch: number,

		Stack: {
			IDs: { number },
			LastAddTime: number,
			LastActivateTime: number,
		},
	},
	Totals: CacheTotals,
	SystemTimes: CacheNumberMap,
	ToyTimes: CacheNumberMap,
	ToyPlaytimes: CacheNumberMap?,
	WindShrine: { WindyFavor: number? }?,
}
