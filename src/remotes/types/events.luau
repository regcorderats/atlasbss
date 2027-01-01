const Types = require("@s/types")

export type ItemData = {
	Name: Types.Material
		| Types.PlanterTypeDisplayName
		| "Sprinkler Builder"
		| "Coconut"
		| "Micro-Converter"
		| "Whirligig"
		| "Magic Bean"
		| "Field Dice"
		| "Smooth Dice"
		| "Loaded Dice"
		| "Glitter"
		| "Red Drive"
		| "Blue Drive"
		| "White Drive"
		| "Glitched Drive",
}

export type EquipData = {
	Type: string,
	Category: "Accessory" | "Collector" | "Bundle" | "Eggs" | "Beequip",
	Amount: number?,
}

export type BeequipEventData = {
	BeequipIDs: { number },
}

export type Events = {
	-- RemoteEvents
	PlayerActivesCommand: (data: ItemData) -> (),
	StickerPrinterActivate: (egg_name: string) -> (),
	StickerStackActivate: (arg: string | { number }) -> (),
	StickerDiscard: (sticker: { number }, redeem: boolean) -> (),
	HiddenStickerEvent: (id: number) -> (),
	NectarCondenser: (nectar: string) -> (),
	BeequipEvent: (action: string, data: BeequipEventData) -> (),
	CyclingShopEvent: () -> (),
	RoboBearQuestSelect: (index: number) -> (),
	RoboBearBeeSelect: (index: number) -> (),
	RoboBearUpgradeSelect: (index: number) -> (),
	RoboBearUpgradeLock: (index: number, locked: boolean) -> (),
	RoboBearReroll: () -> (),
	RoboBearRoundStart: () -> (),
	RoboBearRoundEnd: (quit: boolean) -> (),
	RoboBearClaimRewards: () -> (),
	ClientRejectAmulet: (group: string, amulet_type: string) -> (),
	PlayerSettingsEvent: (setting: string, value: boolean) -> (),
	PlanterModelCollect: (actor_id: number) -> (),
	WindShrineTrigger: () -> (),

	-- RemoteFunctions
	RetrievePlayerStat: (stat: string) -> any,
	WindShrineDonation: (item: string, amount: number) -> (),
	ItemPackageEvent: (action: string, data: EquipData) -> boolean,
}
