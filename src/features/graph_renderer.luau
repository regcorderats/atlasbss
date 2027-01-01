-- Pure-Luau 8-bit indexed-palette PNG encoder & StatMonitor-style graph renderer
-- Produces a crisp dark-theme multi-panel dashboard PNG directly in Luau (zero external server required).

export type GraphSample = {
	Time: number, -- unix seconds
	HoneyPerSec: number,
	CumHoney: number,
	BagPct: number, -- 0..100
	State: number, -- 1 = Gather, 2 = Convert, 3 = Other
	RedBoost: number, -- 0..10
	BlueBoost: number, -- 0..10
	Precision: number, -- 0..10
	Haste: number, -- 0..10
	Focus: number, -- 0..10
	FlameOrBloat: number, -- 0..100
	Melody: boolean,
	BabyLove: boolean,
	BearMorph: boolean,
	Passive: boolean,
}

export type SessionPoint = {
	Time: number,
	Honey: number,
}

export type PlanterSummary = {
	Name: string,
	Field: string,
	Pct: number,
}

export type GraphPayload = {
	PlayerName: string,
	WindowStart: number,
	WindowEnd: number,
	HourEarned: number,
	HourAvg: number,
	HourDurations: { number }, -- { [1]=gather, [2]=convert, [3]=other }
	CurrentHoney: number,
	SessionHoney: number,
	SessionTime: number,
	SessionDurations: { number },
	Samples: { GraphSample },
	SessionCurve: { SessionPoint },
	Nectars: { number }, -- 5 pcts: COM, MOT, SAT, REF, INV
	BuffSummary: {
		WealthClock: number,
		BalloonBlessing: number,
		BubbleBloat: number,
		Precision: number,
		PuffBlessing: number,
	},
	Planters: { PlanterSummary },
	Stats: {
		Bosses: number,
		Vicious: number,
		Bugs: number,
		Planters: number,
		Windy: number,
	},
}

const W = 1080
const H = 760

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
}

-- Indexed palette (0-based indices for PNG PLTE chunk)
const PALETTE: { { number } } = {}
const function add_color(r: number, g: number, b: number): number
	const idx = #PALETTE
	table.insert(PALETTE, { r, g, b })
	return idx
end

const C_BG = add_color(17, 18, 21) -- outer dark canvas
const C_CARD = add_color(28, 30, 35) -- panel card
const C_CARD_DARK = add_color(21, 23, 27) -- inner chart area
const C_BORDER = add_color(48, 52, 62) -- subtle border
const C_GRID = add_color(38, 41, 49) -- grid line
const C_GRID_BOLD = add_color(58, 62, 74) -- axis line
const C_TEXT = add_color(238, 240, 245) -- primary white text
const C_MUTED = add_color(152, 158, 172) -- secondary label text
const C_DIM = add_color(102, 108, 122) -- dim tick text

-- Activity colors (Gather, Convert, Other)
const C_GATHER = add_color(126, 204, 72)
const C_GATHER_FILL = add_color(48, 76, 36)
const C_CONVERT = add_color(224, 166, 44)
const C_CONVERT_FILL = add_color(86, 65, 24)
const C_OTHER = add_color(118, 134, 158)
const C_OTHER_FILL = add_color(48, 56, 68)

-- Session cumulative blue
const C_SESS_BLUE = add_color(56, 152, 236)
const C_SESS_FILL = add_color(24, 68, 112)

-- Buff waveform & bar colors
const C_RED = add_color(235, 76, 76)
const C_RED_FILL = add_color(74, 30, 32)
const C_BLUE = add_color(66, 148, 245)
const C_GREEN = add_color(58, 208, 96)
const C_GREEN_FILL = add_color(24, 68, 38)
const C_WHITE = add_color(224, 228, 236)
const C_WHITE_FILL = add_color(58, 62, 72)
const C_ORANGE = add_color(245, 146, 48)
const C_ORANGE_FILL = add_color(84, 52, 24)
const C_YELLOW = add_color(245, 212, 64)
const C_PURPLE = add_color(178, 108, 245)
const C_PINK = add_color(244, 114, 182)
const C_BROWN = add_color(168, 102, 54)
const C_CYAN = add_color(56, 198, 226)
const C_SILVER = add_color(172, 178, 188)

-- Ring track background
const C_RING_BG = add_color(50, 54, 64)

-- Backpack 10-step gradient ramp (green -> yellow -> orange -> red)
const C_BAG_RAMP: { number } = {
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

const function format_short(n: number): string
	const abs_n = math.abs(n)
	const sign = if n < 0 then "-" else ""
	if abs_n >= 1e15 then
		return string.format("%s%.1fQ", sign, abs_n / 1e15)
	elseif abs_n >= 1e12 then
		return string.format("%s%.1fT", sign, abs_n / 1e12)
	elseif abs_n >= 1e9 then
		return string.format("%s%.1fB", sign, abs_n / 1e9)
	elseif abs_n >= 1e6 then
		return string.format("%s%.1fM", sign, abs_n / 1e6)
	elseif abs_n >= 1e3 then
		return string.format("%s%.1fK", sign, abs_n / 1e3)
	end
	return string.format("%s%d", sign, math.floor(abs_n + 0.5))
end

const function format_hms(secs: number): string
	const s = math.max(0, math.floor(secs))
	const h = math.floor(s / 3600)
	const m = math.floor((s % 3600) / 60)
	const r = s % 60
	return string.format("%02d:%02d:%02d", h, m, r)
end

const function format_hm(unix_ts: number): string
	const t = os.date("*t", math.floor(unix_ts))
	return string.format("%02d:%02d", t.hour, t.min)
end

-- Canvas drawing helpers operating directly on an 8-bit indexed pixel buffer
type Canvas = {
	Buf: buffer,
	Stride: number, -- W + 1 (filter byte at col 0 of every row!)
}

const function create_canvas(): Canvas
	const stride = W + 1
	const buf = buffer.create(H * stride)
	-- Row filter byte = 0 (None), fill pixels with C_BG
	for y = 0, H - 1 do
		const row = y * stride
		buffer.writeu8(buf, row, 0)
		buffer.fill(buf, row + 1, C_BG, W)
	end
	return { Buf = buf, Stride = stride }
end

const function set_px(c: Canvas, x: number, y: number, col: number)
	if x < 0 or x >= W or y < 0 or y >= H then
		return
	end
	buffer.writeu8(c.Buf, y * c.Stride + 1 + x, col)
end

const function fill_rect(c: Canvas, x: number, y: number, w: number, h: number, col: number)
	const x0 = math.max(0, math.floor(x))
	const y0 = math.max(0, math.floor(y))
	const x1 = math.min(W - 1, math.floor(x + w - 1))
	const y1 = math.min(H - 1, math.floor(y + h - 1))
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

const function stroke_rect(c: Canvas, x: number, y: number, w: number, h: number, col: number)
	fill_rect(c, x, y, w, 1, col)
	fill_rect(c, x, y + h - 1, w, 1, col)
	fill_rect(c, x, y, 1, h, col)
	fill_rect(c, x + w - 1, y, 1, h, col)
end

const function draw_card(c: Canvas, x: number, y: number, w: number, h: number)
	fill_rect(c, x + 2, y, w - 4, h, C_CARD)
	fill_rect(c, x, y + 2, w, h - 4, C_CARD)
	fill_rect(c, x + 1, y + 1, w - 2, h - 2, C_CARD)
	stroke_rect(c, x + 1, y, w - 2, 1, C_BORDER)
	stroke_rect(c, x + 1, y + h - 1, w - 2, 1, C_BORDER)
	stroke_rect(c, x, y + 1, 1, h - 2, C_BORDER)
	stroke_rect(c, x + w - 1, y + 1, 1, h - 2, C_BORDER)
end

const function draw_line(c: Canvas, x0: number, y0: number, x1: number, y1: number, col: number, thick: number?)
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
			set_px(c, ix0, iy0, col)
		else
			fill_rect(c, ix0, iy0, t, t, col)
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

const function text_width(str: string, scale: number?): number
	const s = scale or 1
	return #str * (6 * s) - s
end

const function draw_text(c: Canvas, x: number, y: number, str: string, col: number, scale: number?)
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
							set_px(c, cx + col_bit, cy + row - 1, col)
						else
							fill_rect(c, cx + col_bit * s, cy + (row - 1) * s, s, s, col)
						end
					end
				end
			end
		end
		cx += 6 * s
	end
end

const function draw_text_right(c: Canvas, right_x: number, y: number, str: string, col: number, scale: number?)
	draw_text(c, right_x - text_width(str, scale), y, str, col, scale)
end

const function draw_text_center(c: Canvas, center_x: number, y: number, str: string, col: number, scale: number?)
	draw_text(c, center_x - math.floor(text_width(str, scale) / 2), y, str, col, scale)
end

const function draw_pie(c: Canvas, cx: number, cy: number, radius: number, durations: { number })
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
					set_px(c, cx + dx, cy + dy, C_OTHER)
				else
					-- Angle starting at top (12 o'clock) going clockwise
					local ang = math.atan2(dx, -dy)
					if ang < 0 then
						ang += math.pi * 2
					end
					const col = if ang < a1 then C_GATHER elseif ang < a2 then C_CONVERT else C_OTHER
					set_px(c, cx + dx, cy + dy, col)
				end
			end
		end
	end
end

const function draw_ring(c: Canvas, cx: number, cy: number, r_outer: number, r_inner: number, pct: number, col: number)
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
				set_px(c, cx + dx, cy + dy, if ang <= fill_ang and pct > 0 then col else C_RING_BG)
			end
		end
	end
end

const function state_colors(st: number): (number, number)
	if st == 1 then
		return C_GATHER, C_GATHER_FILL
	elseif st == 2 then
		return C_CONVERT, C_CONVERT_FILL
	end
	return C_OTHER, C_OTHER_FILL
end

const function draw_time_axis(
	c: Canvas,
	px: number,
	py: number,
	pw: number,
	t_start: number,
	t_end: number,
	ticks: number
)
	const span = math.max(1, t_end - t_start)
	for i = 0, ticks do
		const frac = i / ticks
		const x = px + math.floor(frac * pw)
		fill_rect(c, x, py, 1, 4, C_GRID_BOLD)
		const label = format_hm(t_start + frac * span)
		const lx = if i == 0
			then x
			elseif i == ticks then x - text_width(label, 1)
			else x - math.floor(text_width(label, 1) / 2)
		draw_text(c, lx, py + 7, label, C_DIM, 1)
	end
end

-- Encode canvas into standard valid PNG binary string using stored DEFLATE blocks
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

const function encode_png(c: Canvas): string
	const parts: { string } = { "\137PNG\r\n\26\n" }

	-- 1. IHDR (width, height, bit_depth=8, color_type=3 indexed, compression=0, filter=0, interlace=0)
	const ihdr = buffer.create(13)
	buffer.writestring(ihdr, 0, string.pack(">I4I4BBBBB", W, H, 8, 3, 0, 0, 0))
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
	const raw_len = H * c.Stride
	const max_block = 65535
	const num_blocks = math.max(1, math.ceil(raw_len / max_block))
	const idat_len = 2 + raw_len + num_blocks * 5 + 4
	const idat = buffer.create(idat_len)

	-- Zlib header: CMF=0x78, FLG=0x01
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

		-- Compute Adler-32 over this block in 4096-byte chunks to avoid overflow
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

const function Render(payload: GraphPayload): string
	const c = create_canvas()
	const samples = payload.Samples
	const n = #samples
	const t_start = payload.WindowStart
	const t_end = math.max(t_start + 60, payload.WindowEnd)
	const t_span = t_end - t_start

	-- =========================================================================
	-- CARD 1: HONEY/SEC (Top Left)
	-- =========================================================================
	draw_card(c, 12, 12, 746, 200)
	draw_text_center(c, 385, 22, "HONEY/SEC", C_TEXT, 1)

	const h_x, h_y, h_w, h_h = 74, 38, 668, 148
	fill_rect(c, h_x, h_y, h_w, h_h, C_CARD_DARK)
	stroke_rect(c, h_x, h_y, h_w, h_h, C_BORDER)

	local max_hps = 0
	for _, s in samples do
		if s.HoneyPerSec > max_hps then
			max_hps = s.HoneyPerSec
		end
	end
	const hps_top = if max_hps > 0 then max_hps * 1.1 else 100

	for i = 0, 4 do
		const gy = h_y + math.floor(i * h_h / 4)
		fill_rect(c, h_x + 1, gy, h_w - 2, 1, C_GRID)
		const val = hps_top * (1 - i / 4)
		draw_text_right(c, h_x - 6, gy - 3, format_short(val), C_MUTED, 1)
	end
	for i = 1, 5 do
		const gx = h_x + math.floor(i * h_w / 6)
		fill_rect(c, gx, h_y + 1, 1, h_h - 2, C_GRID)
	end

	if n >= 1 then
		local prev_x: number? = nil
		local prev_y: number? = nil
		for i, s in samples do
			const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
			const px = h_x + 1 + math.floor(frac * (h_w - 3))
			const py = h_y + h_h - 2 - math.floor(math.clamp(s.HoneyPerSec / hps_top, 0, 1) * (h_h - 4))
			const line_col, fill_col = state_colors(s.State)

			if prev_x and prev_y then
				const x0, y0 = prev_x, prev_y
				const span_x = math.max(1, px - x0)
				for cx = x0, px do
					const u = (cx - x0) / span_x
					const cy = math.floor(y0 + (py - y0) * u + 0.5)
					const bottom = h_y + h_h - 2
					if bottom > cy then
						fill_rect(c, cx, cy, 1, bottom - cy, fill_col)
					end
				end
				draw_line(c, x0, y0, px, py, line_col, 2)
			else
				fill_rect(c, px, py, 2, math.max(1, h_y + h_h - 2 - py), fill_col)
				fill_rect(c, px, py, 2, 2, line_col)
			end
			prev_x, prev_y = px, py
		end
	end
	draw_time_axis(c, h_x, h_y + h_h, h_w, t_start, t_end, 6)

	-- =========================================================================
	-- CARD 2: BACKPACK (Middle Left)
	-- =========================================================================
	draw_card(c, 12, 222, 746, 122)
	draw_text_center(c, 385, 232, "BACKPACK", C_TEXT, 1)

	const b_x, b_y, b_w, b_h = 74, 246, 668, 74
	fill_rect(c, b_x, b_y, b_w, b_h, C_CARD_DARK)
	stroke_rect(c, b_x, b_y, b_w, b_h, C_BORDER)

	for i = 0, 2 do
		const gy = b_y + math.floor(i * b_h / 2)
		fill_rect(c, b_x + 1, gy, b_w - 2, 1, C_GRID)
		const pct = 100 - i * 50
		draw_text_right(c, b_x - 6, gy - 3, `{pct}%`, C_MUTED, 1)
	end
	for i = 1, 5 do
		const gx = b_x + math.floor(i * b_w / 6)
		fill_rect(c, gx, b_y + 1, 1, b_h - 2, C_GRID)
	end

	if n >= 1 then
		local prev_x: number? = nil
		local prev_y: number? = nil
		local prev_pct = 0
		for _, s in samples do
			const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
			const px = b_x + 1 + math.floor(frac * (b_w - 3))
			const pct = math.clamp(s.BagPct, 0, 100)
			const py = b_y + b_h - 2 - math.floor(pct / 100 * (b_h - 4))
			const ramp_idx = math.clamp(math.floor(pct / 100 * (#C_BAG_RAMP - 1) + 1.5), 1, #C_BAG_RAMP)
			const top_col = C_BAG_RAMP[ramp_idx]

			if prev_x and prev_y then
				const x0, y0 = prev_x, prev_y
				const span_x = math.max(1, px - x0)
				const bottom = b_y + b_h - 2
				for cx = x0, px do
					const u = (cx - x0) / span_x
					const cy = math.floor(y0 + (py - y0) * u + 0.5)
					for fy = cy, bottom - 1 do
						const rel = 1 - (fy - b_y) / math.max(1, b_h - 2)
						const ci = math.clamp(math.floor(rel * (#C_BAG_RAMP - 1) + 1.5), 1, #C_BAG_RAMP)
						set_px(c, cx, fy, C_BAG_RAMP[ci])
					end
				end
				draw_line(c, x0, y0, px, py, top_col, 1)
			else
				fill_rect(c, px, py, 2, math.max(1, b_y + b_h - 2 - py), top_col)
			end
			prev_x, prev_y, prev_pct = px, py, pct
		end
		local _ = prev_pct
	end
	draw_time_axis(c, b_x, b_y + b_h, b_w, t_start, t_end, 6)

	-- =========================================================================
	-- CARD 3: BUFF UPTIME (Bottom Left — 8 stacked tracks)
	-- =========================================================================
	draw_card(c, 12, 354, 746, 394)
	draw_text_center(c, 385, 364, "BUFF UPTIME", C_TEXT, 1)

	const u_x, u_w = 74, 668
	const track_y0 = 380

	type WaveTrack = {
		Label: string,
		MaxVal: number,
		Color: number,
		Fill: number,
		Color2: number?,
		Getter: (GraphSample) -> number,
		Getter2: ((GraphSample) -> number)?,
	}

	const wave_tracks: { WaveTrack } = {
		{
			Label = "BOOST",
			MaxVal = 10,
			Color = C_RED,
			Fill = C_RED_FILL,
			Color2 = C_BLUE,
			Getter = function(s)
				return s.RedBoost
			end,
			Getter2 = function(s)
				return s.BlueBoost
			end,
		},
		{
			Label = "PREC",
			MaxVal = 10,
			Color = C_RED,
			Fill = C_RED_FILL,
			Getter = function(s)
				return s.Precision
			end,
		},
		{
			Label = "HASTE",
			MaxVal = 10,
			Color = C_WHITE,
			Fill = C_WHITE_FILL,
			Getter = function(s)
				return s.Haste
			end,
		},
		{
			Label = "FOCUS",
			MaxVal = 10,
			Color = C_GREEN,
			Fill = C_GREEN_FILL,
			Getter = function(s)
				return s.Focus
			end,
		},
		{
			Label = "HEAT",
			MaxVal = 100,
			Color = C_ORANGE,
			Fill = C_ORANGE_FILL,
			Getter = function(s)
				return s.FlameOrBloat
			end,
		},
	}

	const wave_h = 46
	const wave_gap = 6
	local cur_y = track_y0

	for _, tr in wave_tracks do
		fill_rect(c, u_x, cur_y, u_w, wave_h, C_CARD_DARK)
		stroke_rect(c, u_x, cur_y, u_w, wave_h, C_BORDER)
		for g = 1, 5 do
			fill_rect(c, u_x + math.floor(g * u_w / 6), cur_y + 1, 1, wave_h - 2, C_GRID)
		end

		-- Compute average for left readout
		local sum1, sum2 = 0, 0
		for _, s in samples do
			sum1 += tr.Getter(s)
			if tr.Getter2 then
				sum2 += tr.Getter2(s)
			end
		end
		const avg1 = if n > 0 then sum1 / n else 0
		const avg2 = if n > 0 and tr.Getter2 then sum2 / n else 0

		-- Colored left badge + label + average
		fill_rect(c, 22, cur_y + 4, 4, wave_h - 8, tr.Color)
		draw_text(c, 30, cur_y + 6, tr.Label, tr.Color, 1)
		const avg_str = if tr.MaxVal == 100
			then string.format("%d%%", math.floor(avg1 + 0.5))
			else string.format("X%.1f", avg1)
		draw_text(c, 30, cur_y + 18, avg_str, C_TEXT, 1)
		if tr.Getter2 and tr.Color2 then
			draw_text(c, 30, cur_y + 30, string.format("X%.1f", avg2), tr.Color2, 1)
		else
			draw_text(c, 30, cur_y + 30, `0-{tr.MaxVal}`, C_DIM, 1)
		end

		-- Draw primary waveform
		if n >= 1 then
			local px0: number? = nil
			local py0: number? = nil
			for _, s in samples do
				const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
				const px = u_x + 1 + math.floor(frac * (u_w - 3))
				const val = math.clamp(tr.Getter(s) / tr.MaxVal, 0, 1)
				const py = cur_y + wave_h - 2 - math.floor(val * (wave_h - 5))

				if px0 and py0 then
					const span_x = math.max(1, px - px0)
					const bot = cur_y + wave_h - 2
					for cx = px0, px do
						const cy = math.floor(py0 + (py - py0) * ((cx - px0) / span_x) + 0.5)
						if bot > cy then
							fill_rect(c, cx, cy, 1, bot - cy, tr.Fill)
						end
					end
					draw_line(c, px0, py0, px, py, tr.Color, 1)
				end
				px0, py0 = px, py
			end

			-- Optional secondary overlay (Blue Boost on Red/Blue track)
			if tr.Getter2 and tr.Color2 then
				local bx0: number? = nil
				local by0: number? = nil
				for _, s in samples do
					const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
					const px = u_x + 1 + math.floor(frac * (u_w - 3))
					const val = math.clamp(tr.Getter2(s) / tr.MaxVal, 0, 1)
					const py = cur_y + wave_h - 2 - math.floor(val * (wave_h - 5))

					if bx0 and by0 then
						draw_line(c, bx0, by0, px, py, tr.Color2, 1)
					end
					bx0, by0 = px, py
				end
			end
		end

		cur_y += wave_h + wave_gap
	end

	-- 4 compact binary buff bar rows (Melody, Baby Love, Bear Morph, Passive)
	type BarTrack = {
		Label: string,
		Color: number,
		Getter: (GraphSample) -> boolean,
	}

	const bar_tracks: { BarTrack } = {
		{
			Label = "MELODY",
			Color = C_SILVER,
			Getter = function(s)
				return s.Melody
			end,
		},
		{
			Label = "BABY LV",
			Color = C_PINK,
			Getter = function(s)
				return s.BabyLove
			end,
		},
		{
			Label = "BEAR",
			Color = C_BROWN,
			Getter = function(s)
				return s.BearMorph
			end,
		},
		{
			Label = "SSA",
			Color = C_YELLOW,
			Getter = function(s)
				return s.Passive
			end,
		},
	}

	const bar_h = 16
	const bar_gap = 4
	for _, bt in bar_tracks do
		fill_rect(c, u_x, cur_y, u_w, bar_h, C_CARD_DARK)
		stroke_rect(c, u_x, cur_y, u_w, bar_h, C_BORDER)
		fill_rect(c, 22, cur_y + 2, 4, bar_h - 4, bt.Color)
		draw_text(c, 30, cur_y + 4, bt.Label, bt.Color, 1)

		if n >= 1 then
			for i, s in samples do
				if bt.Getter(s) then
					const frac0 = if n == 1 then 0 else math.clamp((s.Time - t_start) / t_span, 0, 1)
					const next_t = if i < n then samples[i + 1].Time else math.min(t_end, s.Time + 15)
					const frac1 = math.clamp((next_t - t_start) / t_span, frac0, 1)
					const x0 = u_x + 1 + math.floor(frac0 * (u_w - 3))
					const x1 = math.max(x0 + 2, u_x + 1 + math.floor(frac1 * (u_w - 3)))
					fill_rect(c, x0, cur_y + 2, x1 - x0, bar_h - 4, bt.Color)
				end
			end
		end

		cur_y += bar_h + bar_gap
	end
	draw_time_axis(c, u_x, cur_y - bar_gap + 1, u_w, t_start, t_end, 6)

	-- =========================================================================
	-- RIGHT SIDEBAR (x = 768..1068, width = 300)
	-- =========================================================================
	const sx = 768
	const sw = 300

	-- CARD 4: LAST HOUR (y = 12..240)
	draw_card(c, sx, 12, sw, 228)
	draw_text_center(c, sx + 150, 22, "LAST HOUR", C_TEXT, 1)

	draw_text(c, sx + 16, 38, "HONEY EARNED", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 38, format_short(payload.HourEarned), C_TEXT, 1)

	draw_text(c, sx + 16, 52, "HOURLY AVG", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 52, format_short(payload.HourAvg), C_GATHER, 1)

	draw_pie(c, sx + 56, 102, 32, payload.HourDurations)

	const hd1 = payload.HourDurations[1] or 0
	const hd2 = payload.HourDurations[2] or 0
	const hd3 = payload.HourDurations[3] or 0
	const hdt = math.max(1, hd1 + hd2 + hd3)

	const h_leg = {
		{ Label = "GATHER", Dur = hd1, Pct = math.floor(hd1 / hdt * 100 + 0.5), Col = C_GATHER },
		{ Label = "CONVERT", Dur = hd2, Pct = math.floor(hd2 / hdt * 100 + 0.5), Col = C_CONVERT },
		{ Label = "OTHER", Dur = hd3, Pct = math.floor(hd3 / hdt * 100 + 0.5), Col = C_OTHER },
	}
	for i, row in h_leg do
		const ry = 78 + (i - 1) * 16
		fill_rect(c, sx + 102, ry, 7, 7, row.Col)
		draw_text(c, sx + 113, ry, row.Label, C_MUTED, 1)
		draw_text(c, sx + 165, ry, format_hms(row.Dur), C_TEXT, 1)
		draw_text_right(c, sx + sw - 14, ry, `{row.Pct}%`, C_MUTED, 1)
	end

	-- Mini cumulative hourly honey chart
	const mh_x, mh_y, mh_w, mh_h = sx + 52, 146, sw - 64, 68
	fill_rect(c, mh_x, mh_y, mh_w, mh_h, C_CARD_DARK)
	stroke_rect(c, mh_x, mh_y, mh_w, mh_h, C_BORDER)

	local max_cum = math.max(1, payload.HourEarned)
	for _, s in samples do
		if s.CumHoney > max_cum then
			max_cum = s.CumHoney
		end
	end
	for i = 0, 2 do
		const gy = mh_y + math.floor(i * mh_h / 2)
		fill_rect(c, mh_x + 1, gy, mh_w - 2, 1, C_GRID)
		draw_text_right(c, mh_x - 4, gy - 3, format_short(max_cum * (1 - i / 2)), C_DIM, 1)
	end
	if n >= 1 then
		local px0: number? = nil
		local py0: number? = nil
		for _, s in samples do
			const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
			const px = mh_x + 1 + math.floor(frac * (mh_w - 3))
			const py = mh_y + mh_h - 2 - math.floor(math.clamp(s.CumHoney / max_cum, 0, 1) * (mh_h - 4))
			const lc, fc = state_colors(s.State)
			if px0 and py0 then
				const span_x = math.max(1, px - px0)
				const bot = mh_y + mh_h - 2
				for cx = px0, px do
					const cy = math.floor(py0 + (py - py0) * ((cx - px0) / span_x) + 0.5)
					if bot > cy then
						fill_rect(c, cx, cy, 1, bot - cy, fc)
					end
				end
				draw_line(c, px0, py0, px, py, lc, 1)
			end
			px0, py0 = px, py
		end
	end
	draw_time_axis(c, mh_x, mh_y + mh_h, mh_w, t_start, t_end, 2)

	-- CARD 5: SESSION (y = 250..466)
	draw_card(c, sx, 250, sw, 216)
	draw_text_center(c, sx + 150, 260, "SESSION", C_TEXT, 1)

	draw_text(c, sx + 16, 275, "CURRENT HONEY", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 275, format_short(payload.CurrentHoney), C_TEXT, 1)

	draw_text(c, sx + 16, 288, "SESSION HONEY", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 288, format_short(payload.SessionHoney), C_SESS_BLUE, 1)

	draw_text(c, sx + 16, 301, "SESSION TIME", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 301, format_hms(payload.SessionTime), C_TEXT, 1)

	draw_pie(c, sx + 56, 344, 28, payload.SessionDurations)

	const sd1 = payload.SessionDurations[1] or 0
	const sd2 = payload.SessionDurations[2] or 0
	const sd3 = payload.SessionDurations[3] or 0
	const sdt = math.max(1, sd1 + sd2 + sd3)

	const s_leg = {
		{ Label = "GATHER", Dur = sd1, Pct = math.floor(sd1 / sdt * 100 + 0.5), Col = C_GATHER },
		{ Label = "CONVERT", Dur = sd2, Pct = math.floor(sd2 / sdt * 100 + 0.5), Col = C_CONVERT },
		{ Label = "OTHER", Dur = sd3, Pct = math.floor(sd3 / sdt * 100 + 0.5), Col = C_OTHER },
	}
	for i, row in s_leg do
		const ry = 322 + (i - 1) * 15
		fill_rect(c, sx + 102, ry, 7, 7, row.Col)
		draw_text(c, sx + 113, ry, row.Label, C_MUTED, 1)
		draw_text(c, sx + 165, ry, format_hms(row.Dur), C_TEXT, 1)
		draw_text_right(c, sx + sw - 14, ry, `{row.Pct}%`, C_MUTED, 1)
	end

	-- Mini session cumulative curve
	const ms_x, ms_y, ms_w, ms_h = sx + 52, 382, sw - 64, 62
	fill_rect(c, ms_x, ms_y, ms_w, ms_h, C_CARD_DARK)
	stroke_rect(c, ms_x, ms_y, ms_w, ms_h, C_BORDER)

	const scurve = payload.SessionCurve
	const sn = #scurve
	local max_sess = math.max(1, payload.SessionHoney)
	for _, pt in scurve do
		if pt.Honey > max_sess then
			max_sess = pt.Honey
		end
	end
	for i = 0, 2 do
		const gy = ms_y + math.floor(i * ms_h / 2)
		fill_rect(c, ms_x + 1, gy, ms_w - 2, 1, C_GRID)
		draw_text_right(c, ms_x - 4, gy - 3, format_short(max_sess * (1 - i / 2)), C_DIM, 1)
	end
	if sn >= 1 then
		const st0 = scurve[1].Time
		const st_span = math.max(1, scurve[sn].Time - st0)
		local px0: number? = nil
		local py0: number? = nil
		for _, pt in scurve do
			const frac = if sn == 1 then 1 else math.clamp((pt.Time - st0) / st_span, 0, 1)
			const px = ms_x + 1 + math.floor(frac * (ms_w - 3))
			const py = ms_y + ms_h - 2 - math.floor(math.clamp(pt.Honey / max_sess, 0, 1) * (ms_h - 4))
			if px0 and py0 then
				const span_x = math.max(1, px - px0)
				const bot = ms_y + ms_h - 2
				for cx = px0, px do
					const cy = math.floor(py0 + (py - py0) * ((cx - px0) / span_x) + 0.5)
					if bot > cy then
						fill_rect(c, cx, cy, 1, bot - cy, C_SESS_FILL)
					end
				end
				draw_line(c, px0, py0, px, py, C_SESS_BLUE, 1)
			end
			px0, py0 = px, py
		end
	end
	if sn >= 1 then
		draw_time_axis(c, ms_x, ms_y + ms_h, ms_w, scurve[1].Time, math.max(scurve[1].Time + 60, scurve[sn].Time), 2)
	end

	-- CARD 6: BUFFS & NECTARS (y = 476..592)
	draw_card(c, sx, 476, sw, 116)
	draw_text_center(c, sx + 150, 485, "BUFFS & NECTARS", C_TEXT, 1)

	-- 5 compact buff badges
	const bs = payload.BuffSummary
	const badges = {
		{ Label = "WC", Val = `X{bs.WealthClock}`, Col = C_YELLOW },
		{ Label = "BL", Val = `X{bs.BalloonBlessing}`, Col = C_BLUE },
		{ Label = "BLT", Val = string.format("X%.1f", bs.BubbleBloat), Col = C_CYAN },
		{ Label = "PRC", Val = `X{bs.Precision}`, Col = C_RED },
		{ Label = "PUF", Val = `X{bs.PuffBlessing}`, Col = C_ORANGE },
	}
	for i, b in badges do
		const bx = sx + 10 + (i - 1) * 57
		fill_rect(c, bx, 498, 52, 26, C_CARD_DARK)
		stroke_rect(c, bx, 498, 52, 26, C_BORDER)
		fill_rect(c, bx + 1, 499, 50, 2, b.Col)
		draw_text_center(c, bx + 26, 504, b.Label, b.Col, 1)
		draw_text_center(c, bx + 26, 514, b.Val, C_TEXT, 1)
	end

	-- 5 Nectar progress rings (COM, MOT, SAT, REF, INV)
	const n_meta = {
		{ Tag = "COM", Col = C_BLUE },
		{ Tag = "MOT", Col = C_PURPLE },
		{ Tag = "SAT", Col = C_PINK },
		{ Tag = "REF", Col = C_GREEN },
		{ Tag = "INV", Col = C_RED },
	}
	for i, nm in n_meta do
		const pct = math.clamp(payload.Nectars[i] or 0, 0, 100)
		const rcx = sx + 34 + (i - 1) * 58
		const rcy = 554
		draw_ring(c, rcx, rcy, 20, 14, pct, nm.Col)
		draw_text_center(c, rcx, rcy - 3, `{math.floor(pct + 0.5)}%`, C_TEXT, 1)
		draw_text_center(c, rcx, rcy + 23, nm.Tag, nm.Col, 1)
	end

	-- CARD 7: PLANTERS (y = 602..666)
	draw_card(c, sx, 602, sw, 64)
	draw_text_center(c, sx + 150, 610, "PLANTERS", C_TEXT, 1)

	if #payload.Planters == 0 then
		draw_text_center(c, sx + 150, 634, "NO ACTIVE PLANTERS", C_DIM, 1)
	else
		const count_p = math.min(3, #payload.Planters)
		const col_w = math.floor((sw - 20) / count_p)
		for i = 1, count_p do
			const pl = payload.Planters[i]
			const px = sx + 10 + (i - 1) * col_w
			const p_short = string.sub(string.gsub(pl.Name, " Planter$", ""), 1, 12)
			const f_short = string.sub(string.gsub(string.gsub(pl.Field, " Field$", ""), " Patch$", ""), 1, 12)
			const pct_str = if pl.Pct >= 100 then "READY" else string.format("%.0f%%", pl.Pct)
			const pct_col = if pl.Pct >= 100 then C_GATHER else C_TEXT
			draw_text_center(c, px + math.floor(col_w / 2), 625, p_short, C_MUTED, 1)
			draw_text_center(c, px + math.floor(col_w / 2), 638, f_short, C_TEXT, 1)
			draw_text_center(c, px + math.floor(col_w / 2), 651, pct_str, pct_col, 1)
		end
	end

	-- CARD 8: STATS & FOOTER (y = 676..748)
	draw_card(c, sx, 676, sw, 72)
	draw_text_center(c, sx + 150, 684, "STATS", C_TEXT, 1)

	const st = payload.Stats
	draw_text(c, sx + 16, 699, "BOSSES", C_MUTED, 1)
	draw_text_right(c, sx + 142, 699, tostring(st.Bosses), C_TEXT, 1)
	draw_text(c, sx + 158, 699, "VICIOUS", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 699, tostring(st.Vicious), C_TEXT, 1)

	draw_text(c, sx + 16, 712, "BUGS", C_MUTED, 1)
	draw_text_right(c, sx + 142, 712, tostring(st.Bugs), C_TEXT, 1)
	draw_text(c, sx + 158, 712, "PLANTERS", C_MUTED, 1)
	draw_text_right(c, sx + sw - 16, 712, tostring(st.Planters), C_TEXT, 1)

	const footer = `ATLAS BSS | {string.sub(payload.PlayerName, 1, 16)} | {format_hm(t_start)}-{format_hm(t_end)}`
	draw_text_center(c, sx + 150, 732, footer, C_DIM, 1)

	return encode_png(c)
end

return {
	Render = Render,
}
