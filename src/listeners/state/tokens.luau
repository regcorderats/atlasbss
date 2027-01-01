const Types = require("@s/types")

export type TokenSpawnData = {
	read ID: number,
	read Pos: Vector3,
	read Dur: number?,
	read Icon: string,
	read Rainbow: boolean?,
}

export type TokenCollectData = {
	read ID: number,
}

export type BuffToken = {
	read Pos: Vector3,
	read Name: string,
}
export type Token = {
	read End: number,
	read Bucket1: TokenBucket,
	read Bucket2: TokenBucket?,
	read ItemKey: string?,
	read BuffName: string?,
	read IsHaste: boolean?,
}
export type TokenBucket = { [number]: Vector3? } | { [number]: BuffToken? }

export type PetalKey = number | Vector3

export type PetalData = {
	read ID: number?,
	read Pos: Vector3,
	read Start: number,
	read Duration: number,
	read End: number,
	read Color: string?,
}

export type PetalIdEntry = {
	read Bucket: { [PetalKey]: PetalData? },
	read Key: PetalKey,
}

export type FieldBucket = {
	read Token: { [number]: Vector3? },
	read TokenLink: { [number]: Vector3? },
	read PriorityToken: { [number]: Vector3? },
	read BuffToken: { [number]: BuffToken? },

	read Sticker: { [number]: Vector3? },
	read TreatToken: { [number]: Vector3? },
	read ItemToken: { [number]: Vector3? },

	read Petal: { [PetalKey]: PetalData? },
}

export type TokensState = {
	TokensIdMap: { [number]: Token? },
	PetalIdMap: { [number]: PetalIdEntry? },
	Field: { [string]: FieldBucket? },
	Rare: { [number]: Vector3? },
	TaskPrioTokens: { [string]: boolean? },
}

const function create_field_bucket(): FieldBucket
	return {
		Token = {},
		TokenLink = {},
		PriorityToken = {},
		BuffToken = {},

		Sticker = {},
		TreatToken = {},
		ItemToken = {},

		Petal = {},
	}
end

return function(items: Types.ItemsState)
	const fields = { None = create_field_bucket() }
	for _, field in workspace.FlowerZones:GetChildren() do
		fields[field.Name] = create_field_bucket()
	end

	items.Field = fields
	items.TokensIdMap = {}
	items.PetalIdMap = {}
	items.Rare = {}
	items.TaskPrioTokens = {}
end
