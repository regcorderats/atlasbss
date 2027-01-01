-- Original BSS Game Icon Resolver, Disk Cache & PNG Sprite Blitter
-- Reads live Roblox Asset IDs directly from Bee Swarm Simulator's ReplicatedStorage modules,
-- resolves real HTTPS PNG URLs via Roblox Thumbnails API (for Discord embeds),
-- and decodes + caches 50x50 PNG sprites locally (for crisp PNG webhook cards & graphs).

const Services = require("@s/services")
const HttpService = Services.HttpService
const Remotes = require("@s/remotes")
const PngDecode = require("@s/utils/png_decode")
const PngCanvas = require("@s/utils/png_canvas")

export type IconSpec = {
	AssetId: string?, -- numeric Roblox asset id, e.g. "2908769405"
	Texture: string?, -- raw rbxassetid://... for Roblox UI ImageLabels
	Tint: Color3?, -- optional tint (used by Nectars / Buffs)
	BgColor: Color3?, -- optional backdrop color
}

const CACHE_DIR = "atlas/_bss_icons_v1"
const request_fn: any = request or http_request

const FIELD_IDS: { [string]: string } = {
	["Dandelion Field"] = "2908769047",
	["Sunflower Field"] = "2908769405",
	["Mushroom Field"] = "2908769124",
	["Clover Field"] = "2908768973",
	["Blue Flower Field"] = "2908768899",
	["Bamboo Field"] = "2908768829",
	["Spider Field"] = "2908769301",
	["Strawberry Field"] = "2908769330",
	["Pineapple Patch"] = "2908769153",
	["Stump Field"] = "2908769372",
	["Cactus Field"] = "2908768937",
	["Pumpkin Patch"] = "2908769220",
	["Pine Tree Forest"] = "2908769190",
	["Rose Field"] = "2908818982",
	["Mountain Top Field"] = "2908769086",
	["Coconut Field"] = "2908769010",
	["Pepper Patch"] = "3835712489",
}

const PLANTER_IDS: { [string]: string } = {
	Paper = "8310368347",
	["Paper Planter"] = "8310368347",
	Ticket = "8346910600",
	["Ticket Planter"] = "8346910600",
	Sticker = "15742519363",
	["Sticker Planter"] = "15742519363",
	Festive = "8310370747",
	["Festive Planter"] = "8310370747",
	Plastic = "8284642158",
	["Plastic Planter"] = "8284642158",
	Candy = "8284643507",
	["Candy Planter"] = "8284643507",
	["Red Clay"] = "8284644329",
	["Red Clay Planter"] = "8284644329",
	["Blue Clay"] = "8284645953",
	["Blue Clay Planter"] = "8284645953",
	Tacky = "8284648621",
	["Tacky Planter"] = "8284648621",
	Pesticide = "8284650236",
	["Pesticide Planter"] = "8284650236",
	Petal = "8284657454",
	["Petal Planter"] = "8284657454",
	["Heat-Treated"] = "8284652694",
	["Heat-Treated Planter"] = "8284652694",
	Hydroponic = "8284655951",
	["Hydroponic Planter"] = "8284655951",
	Plenty = "8310373847",
	["Planter Of Plenty"] = "8310373847",
	["The Planter Of Plenty"] = "8310373847",
}

const DRIVE_IDS: { [string]: string } = {
	Red = "11782094454",
	RedDrive = "11782094454",
	White = "11782092199",
	WhiteDrive = "11782092199",
	Blue = "11782096305",
	BlueDrive = "11782096305",
	Glitched = "11782097887",
	GlitchedDrive = "11782097887",
}

const KNOWN_BUFF_IDS: { [string]: string } = {
	Honey = "1472135114",
	Treat = "2028574353",
	["Token Link"] = "1629547638",
	Focus = "1629649299",
	["Baby Love"] = "1472256444",
	Melody = "253828517",
	Precision = "8173559749",
	["Precise Mark"] = "8173559749",
	["Red Boost"] = "1442859163",
	["Blue Boost"] = "1442863423",
	Haste = "65867881",
	["Flame Heat"] = "4528208186",
	["Dark Heat"] = "4097473201",
	Inspire = "2000457501",
	["Brown Bear Morph"] = "1472425802",
	["Bear Morph"] = "1472425802",
	["Science Enhancement"] = "247421250",
	["Beesmas Cheer"] = "2652364563",
	["Festive Blessing"] = "2652424740",
	["Field Corruption"] = "5877939956",
	["Glitched"] = "5877939956",
	Ticket = "1674871631",
	Cog = "11804999942",
	Snowflake = "6087969886",
}

const NECTAR_FALLBACK_COLORS: { [string]: Color3 } = {
	Invigorating = Color3.fromRGB(255, 128, 116),
	Refreshing = Color3.fromRGB(172, 255, 167),
	Motivating = Color3.fromRGB(210, 178, 255),
	Comforting = Color3.fromRGB(180, 225, 255),
	Satisfying = Color3.fromRGB(255, 217, 238),
}

-- Caches
const url_cache_50: { [string]: string } = {}
const url_cache_150: { [string]: string } = {}
const sprite_cache: { [string]: PngDecode.DecodedPng } = {}
const failed_ids: { [string]: number } = {}
local cache_dir_ready = false

const function ensure_cache_dir()
	if cache_dir_ready then
		return
	end
	cache_dir_ready = true
	if type(isfolder) == "function" and type(makefolder) == "function" then
		pcall(function()
			if not isfolder("atlas") then
				makefolder("atlas")
			end
			if not isfolder(CACHE_DIR) then
				makefolder(CACHE_DIR)
			end
		end)
	end
end

const function ExtractAssetId(tex: unknown): string?
	if type(tex) ~= "string" or tex == "" then
		return nil
	end
	const id = string.match(tex, "(%d+)")
	if id and #id >= 5 then
		return id
	end
	return nil
end

const function ToTexture(id: string?): string?
	if not id or id == "" then
		return nil
	end
	return `rbxassetid://{id}`
end

const function http_get_body(url: string): string?
	if type(request_fn) == "function" then
		const ok, res = pcall(request_fn, {
			Method = "GET",
			Url = url,
		})
		if ok and res and res.Success and res.StatusCode == 200 and type(res.Body) == "string" then
			return res.Body
		end
	end

	const ok2, body2 = pcall(function()
		return game:HttpGet(url)
	end)
	if ok2 and type(body2) == "string" and #body2 > 0 then
		return body2
	end
	return nil
end

const function BatchResolveUrls(asset_ids: { string }, size: string?): { [string]: string }
	const sz = size or "50x50"
	const cache = if sz == "150x150" then url_cache_150 else url_cache_50
	const now = os.clock()

	const missing: { string } = {}
	const seen: { [string]: boolean } = {}
	for _, raw_id in asset_ids do
		const id = ExtractAssetId(raw_id) or raw_id
		if id ~= "" and not seen[id] and not cache[id] then
			const fail_ts = failed_ids[id]
			if not fail_ts or now - fail_ts > 300 then
				seen[id] = true
				table.insert(missing, id)
			end
		end
	end

	local i = 1
	while i <= #missing do
		const batch: { string } = {}
		const last = math.min(#missing, i + 49)
		for j = i, last do
			table.insert(batch, missing[j])
		end
		i = last + 1

		const url =
			`https://thumbnails.roblox.com/v1/assets?assetIds={table.concat(batch, ",")}&size={sz}&format=Png&isCircular=false`
		const body = http_get_body(url)
		if body then
			const ok, parsed = pcall(HttpService.JSONDecode, HttpService, body)
			if ok and type(parsed) == "table" and type(parsed.data) == "table" then
				for _, entry in parsed.data do
					if type(entry) == "table" and entry.state == "Completed" and type(entry.imageUrl) == "string" then
						const tid = tostring(entry.targetId)
						cache[tid] = entry.imageUrl
						failed_ids[tid] = nil
					end
				end
			end
		end

		for _, bid in batch do
			if not cache[bid] then
				failed_ids[bid] = now
			end
		end
	end

	return cache
end

const function GetThumbUrl(asset_id: string?, size: string?): string?
	const id = ExtractAssetId(asset_id)
	if not id then
		return nil
	end
	const sz = size or "150x150"
	const cache = if sz == "150x150" then url_cache_150 else url_cache_50
	if cache[id] then
		return cache[id]
	end
	BatchResolveUrls({ id }, sz)
	return cache[id]
end

const function read_cached_png(id: string): string?
	if type(isfile) ~= "function" or type(readfile) ~= "function" then
		return nil
	end
	const path = `{CACHE_DIR}/{id}.png`
	const ok, exists = pcall(isfile, path)
	if not ok or not exists then
		return nil
	end
	const ok2, content = pcall(readfile, path)
	if ok2 and type(content) == "string" and #content > 32 then
		return content
	end
	return nil
end

const function write_cached_png(id: string, bytes: string)
	if type(writefile) ~= "function" then
		return
	end
	ensure_cache_dir()
	pcall(writefile, `{CACHE_DIR}/{id}.png`, bytes)
end

const function PreloadSprites(asset_ids: { string })
	const need_fetch: { string } = {}
	const seen: { [string]: boolean } = {}
	const now = os.clock()

	for _, raw_id in asset_ids do
		const id = ExtractAssetId(raw_id)
		if id and not seen[id] and not sprite_cache[id] then
			seen[id] = true
			const cached = read_cached_png(id)
			if cached then
				const decoded = PngDecode.Decode(cached)
				if decoded then
					sprite_cache[id] = decoded
					continue
				end
			end

			const fail_ts = failed_ids[id]
			if not fail_ts or now - fail_ts > 300 then
				table.insert(need_fetch, id)
			end
		end
	end

	if #need_fetch == 0 then
		return
	end

	const urls = BatchResolveUrls(need_fetch, "50x50")
	for _, id in need_fetch do
		const img_url = urls[id]
		if img_url then
			const bytes = http_get_body(img_url)
			if bytes then
				const decoded = PngDecode.Decode(bytes)
				if decoded then
					sprite_cache[id] = decoded
					write_cached_png(id, bytes)
				else
					failed_ids[id] = now
				end
			else
				failed_ids[id] = now
			end
		end
	end
end

const function GetSprite(asset_id: string?): PngDecode.DecodedPng?
	const id = ExtractAssetId(asset_id)
	if not id then
		return nil
	end
	return sprite_cache[id]
end

-- =============================================================================
-- LIVE BSS GAME ASSET LOOKUPS
-- =============================================================================

const function GetFieldIcon(field_name: string): IconSpec
	const id = FIELD_IDS[field_name]
	return { AssetId = id, Texture = ToTexture(id) }
end

const function GetPlanterIcon(planter_name: string): IconSpec
	const id = PLANTER_IDS[planter_name]
	return { AssetId = id, Texture = ToTexture(id) }
end

const function GetDriveIcon(drive_name: string): IconSpec
	const id = DRIVE_IDS[drive_name]
	return { AssetId = id, Texture = ToTexture(id) }
end

const function GetNectarIcon(nectar_name: string): IconSpec
	const clean = string.gsub(nectar_name, " Nectar$", "")
	const ok, types = pcall(function()
		return Remotes.NectarTypes.GetTypes()
	end)
	if ok and type(types) == "table" and types[clean] then
		const def = types[clean]
		const id = ExtractAssetId(def.Icon)
		const tint = if typeof(def.Color) == "Color3" then def.Color else NECTAR_FALLBACK_COLORS[clean]
		return {
			AssetId = id,
			Texture = if type(def.Icon) == "string" and def.Icon ~= "" then def.Icon else ToTexture(id),
			Tint = tint,
		}
	end
	return { Tint = NECTAR_FALLBACK_COLORS[clean] }
end

const function GetBuffIcon(buff_name: string): IconSpec
	const ok, def = pcall(function()
		return Remotes.BuffsModule.Get(buff_name)
	end)
	if ok and type(def) == "table" then
		const tex = if type(def.Icon) == "string" and def.Icon ~= "" then def.Icon else nil
		const id = ExtractAssetId(tex) or KNOWN_BUFF_IDS[buff_name]
		return {
			AssetId = id,
			Texture = tex or ToTexture(id),
			Tint = if typeof(def.IconColor) == "Color3" then def.IconColor else nil,
			BgColor = if typeof(def.Color) == "Color3" then def.Color else nil,
		}
	end
	const fid = KNOWN_BUFF_IDS[buff_name]
	return { AssetId = fid, Texture = ToTexture(fid) }
end

const function GetPassiveIcon(passive_name: string): IconSpec
	const ok, child = pcall(function()
		return Remotes.PassiveTileFolder:FindFirstChild(`{passive_name} Icon`)
	end)
	if ok and child and child:IsA("Decal") then
		const id = ExtractAssetId(child.Texture)
		return { AssetId = id, Texture = child.Texture }
	end
	const bspec = GetBuffIcon(passive_name)
	if bspec.AssetId then
		return bspec
	end
	return {}
end

const function GetBeequipIcon(beequip_type: string): IconSpec
	const def = Remotes.BeequipTypes[beequip_type]
	if type(def) == "table" and type(def.Icon) == "string" then
		const id = ExtractAssetId(def.Icon)
		return { AssetId = id, Texture = def.Icon }
	end
	return {}
end

const function GetItemIcon(item_key: string): IconSpec
	const def: any = (Remotes.EggTypes :: any)[item_key]
	if type(def) == "table" and type(def.Icon) == "string" then
		const id = ExtractAssetId(def.Icon)
		return { AssetId = id, Texture = def.Icon }
	end
	const kid = KNOWN_BUFF_IDS[item_key] or DRIVE_IDS[item_key]
	return { AssetId = kid, Texture = ToTexture(kid) }
end

const function GetStickerIcon(sticker_name: string): IconSpec
	const def: any = (Remotes.StickerTypes :: any)[sticker_name]
	if type(def) == "table" then
		const img = if type(def.Image) == "string" and def.Image ~= ""
			then def.Image
			elseif type(def.Icon) == "string" and def.Icon ~= "" then def.Icon
			else nil
		if img then
			const id = ExtractAssetId(img)
			return { AssetId = id, Texture = img }
		end
	end
	return {}
end

export type BeeVisual = {
	Thumbnail: string?,
	ThumbId: string?,
	FaceOutline: string?,
	FaceId: string?,
	BodyColor: Color3,
	FaceColor: Color3,
	StripeColor: Color3?,
}

const function GetBeeVisual(bee_type: string, gifted: boolean?): BeeVisual
	const ok, def = pcall(function()
		return Remotes.BeeTypes:Get(bee_type)
	end)
	if ok and type(def) == "table" then
		const thumb = if gifted
				and type(def.GiftedThumbnail) == "string"
				and def.GiftedThumbnail ~= ""
			then def.GiftedThumbnail
			elseif type(def.Thumbnail) == "string" and def.Thumbnail ~= "" then def.Thumbnail
			else nil
		const face = if type(def.FaceOutline) == "string" and def.FaceOutline ~= "" then def.FaceOutline else nil
		const body_col = if gifted and typeof(def.GiftedBodyColor) == "Color3"
			then def.GiftedBodyColor
			elseif typeof(def.BodyColor) == "Color3" then def.BodyColor
			else Color3.fromRGB(229, 207, 56)
		const face_col = if gifted and typeof(def.GiftedFaceColor) == "Color3"
			then def.GiftedFaceColor
			elseif typeof(def.FaceColor) == "Color3" then def.FaceColor
			else Color3.fromRGB(255, 255, 255)
		return {
			Thumbnail = thumb,
			ThumbId = ExtractAssetId(thumb),
			FaceOutline = face,
			FaceId = ExtractAssetId(face),
			BodyColor = body_col,
			FaceColor = face_col,
			StripeColor = if typeof(def.StripeColor) == "Color3" then def.StripeColor else nil,
		}
	end

	return {
		BodyColor = Color3.fromRGB(229, 207, 56),
		FaceColor = Color3.fromRGB(255, 255, 255),
	}
end

const function GetSourceIcon(source_name: string): IconSpec
	const low = string.lower(source_name)
	if string.find(low, "flame", 1, true) then
		return GetBuffIcon("Flame Heat")
	elseif string.find(low, "star saw", 1, true) then
		return GetPassiveIcon("Star Saw")
	elseif string.find(low, "scorch", 1, true) then
		return GetPassiveIcon("Scorching Star")
	elseif string.find(low, "pop star", 1, true) or string.find(low, "bubble", 1, true) then
		return GetPassiveIcon("Pop Star")
	elseif string.find(low, "gummy", 1, true) then
		return GetPassiveIcon("Gummy Star")
	elseif string.find(low, "shower", 1, true) then
		return GetPassiveIcon("Star Shower")
	elseif string.find(low, "balloon", 1, true) then
		return GetBuffIcon("Balloon Blessing")
	elseif string.find(low, "token link", 1, true) then
		return { AssetId = KNOWN_BUFF_IDS["Token Link"], Texture = ToTexture(KNOWN_BUFF_IDS["Token Link"]) }
	elseif string.find(low, "mark", 1, true) then
		return GetBuffIcon("Precise Mark")
	elseif string.find(low, "honey", 1, true) or string.find(low, "convert", 1, true) then
		return { AssetId = KNOWN_BUFF_IDS.Honey, Texture = ToTexture(KNOWN_BUFF_IDS.Honey) }
	end
	const buff = GetBuffIcon(source_name)
	if buff.AssetId then
		return buff
	end
	return { AssetId = KNOWN_BUFF_IDS.Honey, Texture = ToTexture(KNOWN_BUFF_IDS.Honey) }
end

-- =============================================================================
-- CANVAS DRAWING HELPERS (WITH GRACEFUL FALLBACKS)
-- =============================================================================

const function DrawSpecIcon(
	c: PngCanvas.Canvas,
	spec: IconSpec,
	x: number,
	y: number,
	size: number,
	fallback_col: number?
): boolean
	const sprite = if spec.AssetId then sprite_cache[spec.AssetId] else nil
	if sprite then
		if spec.Tint then
			PngCanvas.BlitRGBA(c, sprite, x, y, size, size, spec.Tint.R, spec.Tint.G, spec.Tint.B)
		else
			PngCanvas.BlitRGBA(c, sprite, x, y, size, size)
		end
		return true
	end

	-- Fallback colored badge if sprite couldn't be fetched
	const col = if spec.Tint
		then PngCanvas.RgbToPalette(spec.Tint.R * 255, spec.Tint.G * 255, spec.Tint.B * 255)
		elseif spec.BgColor then PngCanvas.RgbToPalette(
			spec.BgColor.R * 255,
			spec.BgColor.G * 255,
			spec.BgColor.B * 255
		)
		else fallback_col or PngCanvas.Colors.YELLOW
	PngCanvas.DrawRoundedRect(c, x + 1, y + 1, size - 2, size - 2, col, PngCanvas.Colors.BORDER)
	return false
end

const function DrawBeeIcon(c: PngCanvas.Canvas, bee_type: string, x: number, y: number, size: number, gifted: boolean?)
	const vis = GetBeeVisual(bee_type, gifted)

	-- Prefer official BSS pre-rendered Bee Thumbnail PNG
	const thumb_sprite = if vis.ThumbId then sprite_cache[vis.ThumbId] else nil
	if thumb_sprite then
		PngCanvas.BlitRGBA(c, thumb_sprite, x, y, size, size)
		return
	end

	-- Otherwise composite BodyColor + FaceOutline (exact BeeFaceGui look)
	const body_col = PngCanvas.RgbToPalette(vis.BodyColor.R * 255, vis.BodyColor.G * 255, vis.BodyColor.B * 255)
	const border = if gifted then PngCanvas.Colors.YELLOW else PngCanvas.Colors.BORDER
	PngCanvas.DrawRoundedRect(c, x, y, size, size, body_col, border)

	const face_sprite = if vis.FaceId then sprite_cache[vis.FaceId] else nil
	if face_sprite then
		PngCanvas.BlitRGBA(
			c,
			face_sprite,
			x + 1,
			y + 1,
			size - 2,
			size - 2,
			vis.FaceColor.R,
			vis.FaceColor.G,
			vis.FaceColor.B
		)
	else
		-- Clean 2-letter monogram fallback if no texture
		const abbr = string.sub(string.upper(bee_type), 1, 2)
		PngCanvas.DrawTextCenter(
			c,
			x + math.floor(size / 2),
			y + math.floor((size - 7) / 2),
			abbr,
			PngCanvas.Colors.TEXT,
			1
		)
	end
end

return {
	KNOWN_BUFF_IDS = KNOWN_BUFF_IDS,
	FIELD_IDS = FIELD_IDS,
	PLANTER_IDS = PLANTER_IDS,
	DRIVE_IDS = DRIVE_IDS,
	ExtractAssetId = ExtractAssetId,
	ToTexture = ToTexture,
	BatchResolveUrls = BatchResolveUrls,
	GetThumbUrl = GetThumbUrl,
	PreloadSprites = PreloadSprites,
	GetSprite = GetSprite,
	GetFieldIcon = GetFieldIcon,
	GetPlanterIcon = GetPlanterIcon,
	GetDriveIcon = GetDriveIcon,
	GetNectarIcon = GetNectarIcon,
	GetBuffIcon = GetBuffIcon,
	GetPassiveIcon = GetPassiveIcon,
	GetBeequipIcon = GetBeequipIcon,
	GetItemIcon = GetItemIcon,
	GetStickerIcon = GetStickerIcon,
	GetBeeVisual = GetBeeVisual,
	GetSourceIcon = GetSourceIcon,
	DrawSpecIcon = DrawSpecIcon,
	DrawBeeIcon = DrawBeeIcon,
}
