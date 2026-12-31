const Types = require("@s/types")

export type Puffshroom = {
	read Rarity: number,
	read RarityName: string,
	Level: number,
	TimeLabel: TextLabel?,
	read NameLabel: TextLabel?,
	read Stem: BasePart?,

	Pos: Vector3,
	Field: string,
}

export type PuffshroomSporeEventData = {
	read Start: Vector3,
	read End: Vector3,
}

export type PuffshroomSpore = {
	read End: number,
	read Field: string,
}

export type PuffshroomsState = {
	Puffshroom: { [Instance]: Puffshroom? },
	PuffshroomSpore: { [Vector3]: PuffshroomSpore? },
	PuffshroomCurrent: Instance?,
	PuffshroomLooting: boolean?,
	PuffshroomSync: (() -> ())?,
}

return function(items: Types.ItemsState)
	items.Puffshroom = {}
	items.PuffshroomSpore = {}
end
