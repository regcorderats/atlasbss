-- Shared 8-bit indexed-palette PNG canvas engine
-- Supports crisp UI shapes, 5x7 bitmap font, charts, and full-color alpha-blended RGBA sprite blitting
-- using 43 exact theme colors + a 6x7x5 (210-color) perceptual RGB cube (= 253 / 256 palette entries).

const PngDecode = require("@s/utils/png_decode")

export type Canvas = {
	Width: number,
	Height: number,
	Stride: number, -- Width + 1 (PNG filter byte at col 0 of every row)
	Buf: buffer,
}

-- Compact 5x7 uppercase/digit/symbol bitmap font (each row is 5 bits, MSB on left)
const FONT: { [string]: { number } } = {
	[" "] = { 0, 0, 0, 0, 0, 0, 0 },
	["0"] = { 14, 17, 19, 21, 25, 17, 14 },
	["1"] = { 4, 12, 4, 4, 4, 4, 14 },
	["2"] = { 14, 17, 1, 2, 4, 8, 31 },
	["3"] = { 30, 1, 1, 14, 1, 1, 30 },
	["4"] = { 2, 6, 10, 18, 31, 2, 2 },
	["5"] = { 31, 16, 30, 1, 1, 17, 14 },
	["6"] = { 14, 16, 30, 17, 17, 17, 14 },
	["7"] = { 31, 1, 2, 4, 8, 8, 8 },
	["8"] = { 14, 17, 17, 14, 17, 17, 14 },
	["9"] = { 14, 17, 17, 15, 1, 2, 12 },
	A = { 14, 17, 17, 31, 17, 17, 17 },
	B = { 30, 17, 17, 30, 17, 17, 30 },
	C = { 14, 17, 16, 16, 16, 17, 14 },
	D = { 30, 17, 17, 17, 17, 17, 30 },
	E = { 31, 16, 16, 30, 16, 16, 31 },
	F = { 31, 16, 16, 30, 16, 16, 16 },
	G = { 14, 17, 16, 23, 17, 17, 15 },
	H = { 17, 17, 17, 31, 17, 17, 17 },
	I = { 14, 4, 4, 4, 4, 4, 14 },
	J = { 7, 2, 2, 2, 18, 18, 12 },
	K = { 17, 18, 20, 24, 20, 18, 17 },
	L = { 16, 16, 16, 16, 16, 16, 31 },
	M = { 17, 27, 21, 21, 17, 17, 17 },
	N = { 17, 25, 21, 19, 17, 17, 17 },
	O = { 14, 17, 17, 17, 17, 17, 14 },
	P = { 30, 17, 17, 30, 16, 16, 16 },
	Q = { 14, 17, 17, 17, 21, 18, 13 },
	R = { 30, 17, 17, 30, 20, 18, 17 },
	S = { 15, 16, 16, 14, 1, 1, 30 },
	T = { 31, 4, 4, 4, 4, 4, 4 },
	U = { 17, 17, 17, 17, 17, 17, 14 },
	V = { 17, 17, 17, 17, 17, 10, 4 },
	W = { 17, 17, 17, 21, 21, 27, 17 },
	X = { 17, 17, 10, 4, 10, 17, 17 },
	Y = { 17, 17, 10, 4, 4, 4, 4 },
	Z = { 31, 1, 2, 4, 8, 16, 31 },
	["."] = { 0, 0, 0, 0, 0, 12, 12 },
	[","] = { 0, 0, 0, 0, 0, 4, 8 },
	[":"] = { 0, 4, 4, 0, 4, 4, 0 },
	["/"] = { 1, 2, 2, 4, 8, 8, 16 },
	["-"] = { 0, 0, 0, 14, 0, 0, 0 },
	["+"] = { 0, 4, 4, 31, 4, 4, 0 },
	["%"] = { 25, 25, 2, 4, 8, 19, 19 },
	["("] = { 2, 4, 8, 8, 8, 4, 2 },
	[")"] = { 8, 4, 2, 2, 2, 4, 8 },
	["_"] = { 0, 0, 0, 0, 0, 0, 31 },
	["|"] = { 4, 4, 4, 4, 4, 4, 4 },
	["#"] = { 10, 31, 10, 10, 31, 10, 0 },
	["&"] = { 12, 18, 20, 8, 21, 18, 13 },
	["'"] = { 4, 4, 8, 0, 0, 0, 0 },
	["!"] = { 4, 4, 4, 4, 4, 0, 4 },
	["["] = { 14, 8, 8, 8, 8, 8, 14 },
	["]"] = { 14, 2, 2, 2, 2, 2, 14 },
	["*"] = { 0, 10, 4, 31, 4, 10, 0 },
}

-- Indexed palette (0-based indices for PNG PLTE chunk)
const PALETTE: { { number } } = {}
const function add_color(r: number, g: number, b: number): number
	const idx = #PALETTE
	table.insert(PALETTE, { r, g, b })
	return idx
end

const Colors = {
	BG = add_color(17, 18, 21),
	CARD = add_color(28, 30, 35),
	CARD_DARK = add_color(21, 23, 27),
	BORDER = add_color(48, 52, 62),
	GRID = add_color(38, 41, 49),
	GRID_BOLD = add_color(58, 62, 74),
	TEXT = add_color(238, 240, 245),
	MUTED = add_color(152, 158, 172),
	DIM = add_color(102, 108, 122),

	-- Activity colors
	GATHER = add_color(126, 204, 72),
	GATHER_FILL = add_color(48, 76, 36),
	CONVERT = add_color(224, 166, 44),
	CONVERT_FILL = add_color(86, 65, 24),
	OTHER = add_color(118, 134, 158),
	OTHER_FILL = add_color(48, 56, 68),

	-- Session cumulative blue
	SESS_BLUE = add_color(56, 152, 236),
	SESS_FILL = add_color(24, 68, 112),

	-- Buff waveform & bar colors
	RED = add_color(235, 76, 76),
	RED_FILL = add_color(74, 30, 32),
	BLUE = add_color(66, 148, 245),
	GREEN = add_color(58, 208, 96),
	GREEN_FILL = add_color(24, 68, 38),
	WHITE = add_color(224, 228, 236),
	WHITE_FILL = add_color(58, 62, 72),
	ORANGE = add_color(245, 146, 48),
	ORANGE_FILL = add_color(84, 52, 24),
	YELLOW = add_color(245, 212, 64),
	PURPLE = add_color(178, 108, 245),
	PINK = add_color(244, 114, 182),
	BROWN = add_color(168, 102, 54),
	CYAN = add_color(56, 198, 226),
	SILVER = add_color(172, 178, 188),

	-- Ring track background
	RING_BG = add_color(50, 54, 64),
}

-- Backpack 10-step gradient ramp (green -> yellow -> orange -> red)
const BAG_RAMP: { number } = {
	add_color(44, 156, 72),
	add_color(52, 174, 72),
	add_color(74, 188, 66),
	add_color(114, 196, 56),
	add_color(164, 198, 48),
	add_color(212, 188, 40),
	add_color(238, 156, 36),
	add_color(242, 116, 36),
	add_color(236, 76, 42),
	add_color(224, 48, 48),
}

-- Perceptual 6x7x5 RGB color cube (210 entries -> total 43 + 210 = 253 <= 256)
const CUBE_BASE = #PALETTE
const R_LEVELS = { 0, 51, 102, 153, 204, 255 }
const G_LEVELS = { 0, 42, 85, 128, 170, 213, 255 }
const B_LEVELS = { 0, 64, 128, 191, 255 }

for ri = 1, 6 do
	for gi = 1, 7 do
		for bi = 1, 5 do
			add_color(R_LEVELS[ri], G_LEVELS[gi], B_LEVELS[bi])
		end
	end
end

const function RgbToPalette(r: number, g: number, b: number): number
	const ri = math.clamp(math.floor(r * 5 / 255 + 0.5), 0, 5)
	const gi = math.clamp(math.floor(g * 6 / 255 + 0.5), 0, 6)
	const bi = math.clamp(math.floor(b * 4 / 255 + 0.5), 0, 4)
	return CUBE_BASE + (ri * 7 + gi) * 5 + bi
end

-- Precompute CRC32 table for PNG chunks
const CRC_TABLE = table.create(256, 0)
for i = 0, 255 do
	local c = i
	for _ = 1, 8 do
		if bit32.band(c, 1) ~= 0 then
			c = bit32.bxor(0xEDB88320, bit32.rshift(c, 1))
		else
			c = bit32.rshift(c, 1)
		end
	end
	CRC_TABLE[i + 1] = c
end

const function crc32_buf(buf: buffer, offset: number, len: number): number
	local c = 0xFFFFFFFF
	for i = offset, offset + len - 1 do
		const b = buffer.readu8(buf, i)
		c = bit32.bxor(CRC_TABLE[bit32.band(bit32.bxor(c, b), 0xFF) + 1], bit32.rshift(c, 8))
	end
	return bit32.bxor(c, 0xFFFFFFFF)
end

const function Create(width: number, height: number, bg_col: number?): Canvas
	const stride = width + 1
	const buf = buffer.create(height * stride)
	const fill = bg_col or Colors.BG
	for y = 0, height - 1 do
		const row = y * stride
		buffer.writeu8(buf, row, 0)
		buffer.fill(buf, row + 1, fill, width)
	end
	return {
		Width = width,
		Height = height,
		Stride = stride,
		Buf = buf,
	}
end

const function SetPx(c: Canvas, x: number, y: number, col: number)
	if x < 0 or x >= c.Width or y < 0 or y >= c.Height then
		return
	end
	buffer.writeu8(c.Buf, y * c.Stride + 1 + x, col)
end

const function BlendPx(c: Canvas, x: number, y: number, r: number, g: number, b: number, a: number)
	if a <= 4 or x < 0 or x >= c.Width or y < 0 or y >= c.Height then
		return
	end
	const off = y * c.Stride + 1 + x
	if a >= 250 then
		buffer.writeu8(c.Buf, off, RgbToPalette(r, g, b))
		return
	end
	const bg_idx = buffer.readu8(c.Buf, off)
	const bg = PALETTE[bg_idx + 1] or PALETTE[1]
	const alpha = a / 255
	const inv = 1 - alpha
	const nr = r * alpha + bg[1] * inv
	const ng = g * alpha + bg[2] * inv
	const nb = b * alpha + bg[3] * inv
	buffer.writeu8(c.Buf, off, RgbToPalette(nr, ng, nb))
end

const function FillRect(c: Canvas, x: number, y: number, w: number, h: number, col: number)
	const x0 = math.max(0, math.floor(x))
	const y0 = math.max(0, math.floor(y))
	const x1 = math.min(c.Width - 1, math.floor(x + w - 1))
	const y1 = math.min(c.Height - 1, math.floor(y + h - 1))
	const span = x1 - x0 + 1
	if span <= 0 or y1 < y0 then
		return
	end

	const buf = c.Buf
	const stride = c.Stride
	for py = y0, y1 do
		buffer.fill(buf, py * stride + 1 + x0, col, span)
	end
end

const function StrokeRect(c: Canvas, x: number, y: number, w: number, h: number, col: number)
	FillRect(c, x, y, w, 1, col)
	FillRect(c, x, y + h - 1, w, 1, col)
	FillRect(c, x, y, 1, h, col)
	FillRect(c, x + w - 1, y, 1, h, col)
end

const function DrawCard(c: Canvas, x: number, y: number, w: number, h: number)
	FillRect(c, x + 2, y, w - 4, h, Colors.CARD)
	FillRect(c, x, y + 2, w, h - 4, Colors.CARD)
	FillRect(c, x + 1, y + 1, w - 2, h - 2, Colors.CARD)
	StrokeRect(c, x + 1, y, w - 2, 1, Colors.BORDER)
	StrokeRect(c, x + 1, y + h - 1, w - 2, 1, Colors.BORDER)
	StrokeRect(c, x, y + 1, 1, h - 2, Colors.BORDER)
	StrokeRect(c, x + w - 1, y + 1, 1, h - 2, Colors.BORDER)
end

const function DrawRoundedRect(c: Canvas, x: number, y: number, w: number, h: number, col: number, border_col: number?)
	FillRect(c, x + 1, y, w - 2, h, col)
	FillRect(c, x, y + 1, w, h - 2, col)
	if border_col then
		FillRect(c, x + 1, y, w - 2, 1, border_col)
		FillRect(c, x + 1, y + h - 1, w - 2, 1, border_col)
		FillRect(c, x, y + 1, 1, h - 2, border_col)
		FillRect(c, x + w - 1, y + 1, 1, h - 2, border_col)
	end
end

const function DrawLine(c: Canvas, x0: number, y0: number, x1: number, y1: number, col: number, thick: number?)
	local ix0, iy0 = math.floor(x0 + 0.5), math.floor(y0 + 0.5)
	const ix1, iy1 = math.floor(x1 + 0.5), math.floor(y1 + 0.5)
	const dx = math.abs(ix1 - ix0)
	const sx = if ix0 < ix1 then 1 else -1
	const dy = -math.abs(iy1 - iy0)
	const sy = if iy0 < iy1 then 1 else -1
	local err = dx + dy
	const t = thick or 1

	while true do
		if t <= 1 then
			SetPx(c, ix0, iy0, col)
		else
			FillRect(c, ix0, iy0, t, t, col)
		end

		if ix0 == ix1 and iy0 == iy1 then
			break
		end
		const e2 = 2 * err
		if e2 >= dy then
			err += dy
			ix0 += sx
		end
		if e2 <= dx then
			err += dx
			iy0 += sy
		end
	end
end

const function TextWidth(str: string, scale: number?): number
	const s = scale or 1
	if #str == 0 then
		return 0
	end
	return #str * (6 * s) - s
end

const function DrawText(c: Canvas, x: number, y: number, str: string, col: number, scale: number?)
	const s = scale or 1
	const upper = string.upper(str)
	local cx = math.floor(x)
	const cy = math.floor(y)

	for i = 1, #upper do
		const ch = string.sub(upper, i, i)
		const glyph = FONT[ch] or FONT[" "]
		for row = 1, 7 do
			const bits = glyph[row]
			if bits ~= 0 then
				for col_bit = 0, 4 do
					if bit32.band(bits, bit32.lshift(1, 4 - col_bit)) ~= 0 then
						if s == 1 then
							SetPx(c, cx + col_bit, cy + row - 1, col)
						else
							FillRect(c, cx + col_bit * s, cy + (row - 1) * s, s, s, col)
						end
					end
				end
			end
		end
		cx += 6 * s
	end
end

const function DrawTextRight(c: Canvas, right_x: number, y: number, str: string, col: number, scale: number?)
	DrawText(c, right_x - TextWidth(str, scale), y, str, col, scale)
end

const function DrawTextCenter(c: Canvas, center_x: number, y: number, str: string, col: number, scale: number?)
	DrawText(c, center_x - math.floor(TextWidth(str, scale) / 2), y, str, col, scale)
end

const function DrawPie(c: Canvas, cx: number, cy: number, radius: number, durations: { number })
	const d1 = math.max(0, durations[1] or 0)
	const d2 = math.max(0, durations[2] or 0)
	const d3 = math.max(0, durations[3] or 0)
	const total = d1 + d2 + d3

	const r_sq = radius * radius
	const a1 = if total > 0 then (d1 / total) * math.pi * 2 else 0
	const a2 = a1 + (if total > 0 then (d2 / total) * math.pi * 2 else 0)

	for dy = -radius, radius do
		for dx = -radius, radius do
			if dx * dx + dy * dy <= r_sq then
				if total <= 0 then
					SetPx(c, cx + dx, cy + dy, Colors.OTHER)
				else
					local ang = math.atan2(dx, -dy)
					if ang < 0 then
						ang += math.pi * 2
					end
					const col = if ang < a1 then Colors.GATHER elseif ang < a2 then Colors.CONVERT else Colors.OTHER
					SetPx(c, cx + dx, cy + dy, col)
				end
			end
		end
	end
end

const function DrawRing(c: Canvas, cx: number, cy: number, r_outer: number, r_inner: number, pct: number, col: number)
	const ro_sq = r_outer * r_outer
	const ri_sq = r_inner * r_inner
	const fill_ang = math.clamp(pct, 0, 100) / 100 * math.pi * 2

	for dy = -r_outer, r_outer do
		for dx = -r_outer, r_outer do
			const d2 = dx * dx + dy * dy
			if d2 <= ro_sq and d2 >= ri_sq then
				local ang = math.atan2(dx, -dy)
				if ang < 0 then
					ang += math.pi * 2
				end
				SetPx(c, cx + dx, cy + dy, if ang <= fill_ang and pct > 0 then col else Colors.RING_BG)
			end
		end
	end
end

-- Area-averaged RGBA sprite blitter with optional RGB tint (0..1)
const function BlitRGBA(
	c: Canvas,
	img: PngDecode.DecodedPng,
	dx: number,
	dy: number,
	tw: number,
	th: number,
	tint_r: number?,
	tint_g: number?,
	tint_b: number?
)
	const sw = img.Width
	const sh = img.Height
	const pix = img.Pixels
	const tr = tint_r or 1
	const tg = tint_g or 1
	const tb = tint_b or 1

	const ix = math.floor(dx)
	const iy = math.floor(dy)

	for ty = 0, th - 1 do
		const sy0 = math.floor(ty * sh / th)
		const sy1 = math.max(sy0, math.floor((ty + 1) * sh / th) - 1)
		for tx = 0, tw - 1 do
			const sx0 = math.floor(tx * sw / tw)
			const sx1 = math.max(sx0, math.floor((tx + 1) * sw / tw) - 1)

			local sum_r = 0
			local sum_g = 0
			local sum_b = 0
			local sum_a = 0
			local count = 0

			for sy = sy0, sy1 do
				const row_off = sy * sw * 4
				for sx = sx0, sx1 do
					const off = row_off + sx * 4
					const a = buffer.readu8(pix, off + 3)
					if a > 0 then
						sum_r += buffer.readu8(pix, off) * a
						sum_g += buffer.readu8(pix, off + 1) * a
						sum_b += buffer.readu8(pix, off + 2) * a
						sum_a += a
					end
					count += 1
				end
			end

			if sum_a > 0 and count > 0 then
				const avg_a = sum_a / count
				const r = (sum_r / sum_a) * tr
				const g = (sum_g / sum_a) * tg
				const b = (sum_b / sum_a) * tb
				BlendPx(c, ix + tx, iy + ty, r, g, b, avg_a)
			end
		end
	end
end

const function write_chunk(out: { string }, chunk_type: string, data_buf: buffer, data_len: number)
	const total = 4 + data_len
	const tmp = buffer.create(total)
	buffer.writestring(tmp, 0, chunk_type, 4)
	if data_len > 0 then
		buffer.copy(tmp, 4, data_buf, 0, data_len)
	end
	const crc = crc32_buf(tmp, 0, total)
	table.insert(out, string.pack(">I4", data_len))
	table.insert(out, buffer.tostring(tmp))
	table.insert(out, string.pack(">I4", crc))
end

const function EncodePng(c: Canvas): string
	const parts: { string } = { "\137PNG\r\n\26\n" }

	-- 1. IHDR (bit_depth=8, color_type=3 indexed)
	const ihdr = buffer.create(13)
	buffer.writestring(ihdr, 0, string.pack(">I4I4BBBBB", c.Width, c.Height, 8, 3, 0, 0, 0))
	write_chunk(parts, "IHDR", ihdr, 13)

	-- 2. PLTE (RGB palette)
	const plte_len = #PALETTE * 3
	const plte = buffer.create(plte_len)
	for i, rgb in PALETTE do
		const base = (i - 1) * 3
		buffer.writeu8(plte, base, rgb[1])
		buffer.writeu8(plte, base + 1, rgb[2])
		buffer.writeu8(plte, base + 2, rgb[3])
	end
	write_chunk(parts, "PLTE", plte, plte_len)

	-- 3. IDAT (zlib header + uncompressed DEFLATE stored blocks + Adler32)
	const raw = c.Buf
	const raw_len = c.Height * c.Stride
	const max_block = 65535
	const num_blocks = math.max(1, math.ceil(raw_len / max_block))
	const idat_len = 2 + raw_len + num_blocks * 5 + 4
	const idat = buffer.create(idat_len)

	buffer.writeu8(idat, 0, 0x78)
	buffer.writeu8(idat, 1, 0x01)

	local dst = 2
	local src = 0
	local s1 = 1
	local s2 = 0

	for b = 1, num_blocks do
		const chunk_len = math.min(max_block, raw_len - src)
		const bfinal = if b == num_blocks then 1 else 0
		buffer.writeu8(idat, dst, bfinal)
		buffer.writeu16(idat, dst + 1, chunk_len)
		buffer.writeu16(idat, dst + 3, bit32.bxor(chunk_len, 0xFFFF))
		dst += 5

		buffer.copy(idat, dst, raw, src, chunk_len)
		dst += chunk_len

		local k = 0
		while k < chunk_len do
			const step = math.min(4096, chunk_len - k)
			for j = src + k, src + k + step - 1 do
				s1 += buffer.readu8(raw, j)
				s2 += s1
			end
			s1 %= 65521
			s2 %= 65521
			k += step
		end

		src += chunk_len
	end

	const adler = bit32.bor(bit32.lshift(s2, 16), s1)
	buffer.writestring(idat, dst, string.pack(">I4", adler))
	write_chunk(parts, "IDAT", idat, idat_len)

	-- 4. IEND
	write_chunk(parts, "IEND", buffer.create(0), 0)
	return table.concat(parts)
end

return {
	Colors = Colors,
	BAG_RAMP = BAG_RAMP,
	RgbToPalette = RgbToPalette,
	Create = Create,
	SetPx = SetPx,
	BlendPx = BlendPx,
	FillRect = FillRect,
	StrokeRect = StrokeRect,
	DrawCard = DrawCard,
	DrawRoundedRect = DrawRoundedRect,
	DrawLine = DrawLine,
	TextWidth = TextWidth,
	DrawText = DrawText,
	DrawTextRight = DrawTextRight,
	DrawTextCenter = DrawTextCenter,
	DrawPie = DrawPie,
	DrawRing = DrawRing,
	BlitRGBA = BlitRGBA,
	EncodePng = EncodePng,
}
