-- Shared 24-bit Truecolor RGB anti-aliased PNG canvas engine
-- Supports SDF anti-aliased rounded cards, smooth curves & gradient areas, AA pies/rings,
-- proportional anti-aliased Segoe UI typography, full-color bilinear RGBA sprite blitting,
-- and fast RFC-1951 Fixed-Huffman DEFLATE PNG compression (Sub filter + RLE).

const PngDecode = require("@s/utils/png_decode")
const FontData = require("@s/utils/font_data")

export type Canvas = {
	Width: number,
	Height: number,
	Stride: number, -- Width * 3 (tightly packed RGB)
	Buf: buffer,
}

const function Rgb(r: number, g: number, b: number): number
	const ri = math.clamp(math.floor(r + 0.5), 0, 255)
	const gi = math.clamp(math.floor(g + 0.5), 0, 255)
	const bi = math.clamp(math.floor(b + 0.5), 0, 255)
	return bit32.bor(bit32.lshift(ri, 16), bit32.lshift(gi, 8), bi)
end

const function LerpColor(c1: number, c2: number, t: number): number
	const u = math.clamp(t, 0, 1)
	const r1 = bit32.rshift(c1, 16)
	const g1 = bit32.band(bit32.rshift(c1, 8), 0xFF)
	const b1 = bit32.band(c1, 0xFF)
	const r2 = bit32.rshift(c2, 16)
	const g2 = bit32.band(bit32.rshift(c2, 8), 0xFF)
	const b2 = bit32.band(c2, 0xFF)
	return Rgb(r1 + (r2 - r1) * u, g1 + (g2 - g1) * u, b1 + (b2 - b1) * u)
end

-- Modern gumtune-inspired dark palette (24-bit 0xRRGGBB)
const Colors = {
	BG = 0x111318,
	CARD = 0x171A21,
	CARD_ALT = 0x1C2029,
	CARD_DARK = 0x13161C,
	BORDER = 0x262B36,
	GRID = 0x20242E,
	GRID_BOLD = 0x303646,
	TEXT = 0xF1F3F7,
	TEXT_SOFT = 0xCFD4DF,
	MUTED = 0x9097A6,
	DIM = 0x626978,

	-- Activity colors
	GATHER = 0x4ADE80,
	GATHER_DEEP = 0x22C55E,
	GATHER_FILL = 0x1E462C,
	CONVERT = 0xF59E0B,
	CONVERT_FILL = 0x5A3D12,
	OTHER = 0x64748B,
	OTHER_FILL = 0x27303D,

	-- Session cumulative / accent colors
	SESS_BLUE = 0x38BDF8,
	SESS_FILL = 0x16425B,
	KPI_GREEN = 0x4ADE80,
	KPI_PURPLE = 0xC084FC,
	KPI_AMBER = 0xFBBF24,
	KPI_GOLD = 0xFACC15,
	KPI_RED = 0xF87171,

	-- Buff waveform & bar colors
	RED = 0xEF4444,
	RED_FILL = 0x5B1F24,
	BLUE = 0x3B82F6,
	BLUE_FILL = 0x1B3660,
	GREEN = 0x22C55E,
	GREEN_FILL = 0x174428,
	WHITE = 0xD8DEE9,
	WHITE_FILL = 0x3B404D,
	ORANGE = 0xF97316,
	ORANGE_FILL = 0x5E2F14,
	YELLOW = 0xFACC15,
	YELLOW_FILL = 0x574814,
	PURPLE = 0xA855F7,
	PURPLE_FILL = 0x422164,
	PINK = 0xF472B6,
	PINK_FILL = 0x592643,
	BROWN = 0xC88A53,
	BROWN_FILL = 0x4E3620,
	CYAN = 0x22D3EE,
	CYAN_FILL = 0x144954,
	SILVER = 0xCBD5E1,
	LIME = 0xA3E635,

	-- Ring / progress track background
	RING_BG = 0x282D39,
}

-- Backpack smooth gradient stops (0% green -> yellow -> orange -> 100% red)
const BAG_RAMP: { number } = {
	0x22C55E,
	0x4ADE80,
	0x84CC16,
	0xBEF264,
	0xEAB308,
	0xF59E0B,
	0xF97316,
	0xFB6A2C,
	0xEF4444,
	0xDC2626,
}

const function sample_bag_color(rel: number): number
	const u = math.clamp(rel, 0, 1) * (#BAG_RAMP - 1)
	const idx = math.floor(u)
	const frac = u - idx
	const c1 = BAG_RAMP[idx + 1] or BAG_RAMP[#BAG_RAMP]
	const c2 = BAG_RAMP[math.min(#BAG_RAMP, idx + 2)] or c1
	return LerpColor(c1, c2, frac)
end

-- =============================================================================
-- PRECOMPUTED TABLES FOR CRC32 & RFC-1951 FIXED-HUFFMAN DEFLATE
-- =============================================================================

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

const function rev_bits(val: number, nbits: number): number
	local out = 0
	local v = val
	for _ = 1, nbits do
		out = bit32.bor(bit32.lshift(out, 1), bit32.band(v, 1))
		v = bit32.rshift(v, 1)
	end
	return out
end

-- Literal codes (0..255) bit-reversed for LSB-first DEFLATE writer
const LIT_CODE = table.create(256, 0)
const LIT_BITS = table.create(256, 0)
for s = 0, 143 do
	LIT_CODE[s + 1] = rev_bits(48 + s, 8)
	LIT_BITS[s + 1] = 8
end
for s = 144, 255 do
	LIT_CODE[s + 1] = rev_bits(400 + (s - 144), 9)
	LIT_BITS[s + 1] = 9
end

-- Length codes (3..258) combined with 5-bit fixed distance code (dist=1 -> 0)
const LEN_BASE = {
	3,
	4,
	5,
	6,
	7,
	8,
	9,
	10,
	11,
	13,
	15,
	17,
	19,
	23,
	27,
	31,
	35,
	43,
	51,
	59,
	67,
	83,
	99,
	115,
	131,
	163,
	195,
	227,
	258,
}
const LEN_EXTRA = {
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	1,
	1,
	1,
	1,
	2,
	2,
	2,
	2,
	3,
	3,
	3,
	3,
	4,
	4,
	4,
	4,
	5,
	5,
	5,
	5,
	0,
}

const MATCH_D1_CODE = table.create(258, 0)
const MATCH_D1_BITS = table.create(258, 0)

for i = 1, #LEN_BASE do
	const sym = 256 + i -- 257..285
	const base = LEN_BASE[i]
	const extra = LEN_EXTRA[i]
	const h_bits = if sym <= 279 then 7 else 8
	const h_code = if sym <= 279 then rev_bits(sym - 256, 7) else rev_bits(192 + (sym - 280), 8)
	const max_off = if sym == 285 then 0 else bit32.lshift(1, extra) - 1

	for off = 0, max_off do
		const length = base + off
		if length <= 258 then
			const len_val = bit32.bor(h_code, bit32.lshift(off, h_bits))
			const len_nbits = h_bits + extra
			-- dist=1 -> fixed code 0 (5 bits: 00000 -> rev 0)
			MATCH_D1_CODE[length] = len_val
			MATCH_D1_BITS[length] = len_nbits + 5
		end
	end
end

const function crc32_buf(buf: buffer, offset: number, len: number): number
	const readu8 = buffer.readu8
	const bxor = bit32.bxor
	const band = bit32.band
	const rshift = bit32.rshift
	local c = 0xFFFFFFFF
	for i = offset, offset + len - 1 do
		const b = readu8(buf, i)
		c = bxor(CRC_TABLE[band(bxor(c, b), 0xFF) + 1], rshift(c, 8))
	end
	return bxor(c, 0xFFFFFFFF)
end

-- =============================================================================
-- CANVAS CORE & PIXEL BLENDING
-- =============================================================================

const function Create(width: number, height: number, bg_col: number?): Canvas
	const stride = width * 3
	const buf = buffer.create(height * stride)
	const col = bg_col or Colors.BG
	const r = bit32.rshift(col, 16)
	const g = bit32.band(bit32.rshift(col, 8), 0xFF)
	const b = bit32.band(col, 0xFF)

	-- Fill row 0 once, then memcpy to all remaining rows
	for x = 0, width - 1 do
		const off = x * 3
		buffer.writeu8(buf, off, r)
		buffer.writeu8(buf, off + 1, g)
		buffer.writeu8(buf, off + 2, b)
	end
	for y = 1, height - 1 do
		buffer.copy(buf, y * stride, buf, 0, stride)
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
	const off = y * c.Stride + x * 3
	const buf = c.Buf
	buffer.writeu8(buf, off, bit32.rshift(col, 16))
	buffer.writeu8(buf, off + 1, bit32.band(bit32.rshift(col, 8), 0xFF))
	buffer.writeu8(buf, off + 2, bit32.band(col, 0xFF))
end

const function BlendPx(c: Canvas, x: number, y: number, r: number, g: number, b: number, a: number)
	if a <= 0.5 or x < 0 or x >= c.Width or y < 0 or y >= c.Height then
		return
	end
	const off = y * c.Stride + x * 3
	const buf = c.Buf
	if a >= 254.5 then
		buffer.writeu8(buf, off, math.clamp(math.floor(r + 0.5), 0, 255))
		buffer.writeu8(buf, off + 1, math.clamp(math.floor(g + 0.5), 0, 255))
		buffer.writeu8(buf, off + 2, math.clamp(math.floor(b + 0.5), 0, 255))
		return
	end
	const alpha = a * (1 / 255)
	const inv = 1 - alpha
	const br = buffer.readu8(buf, off)
	const bg = buffer.readu8(buf, off + 1)
	const bb = buffer.readu8(buf, off + 2)
	buffer.writeu8(buf, off, math.floor(r * alpha + br * inv + 0.5))
	buffer.writeu8(buf, off + 1, math.floor(g * alpha + bg * inv + 0.5))
	buffer.writeu8(buf, off + 2, math.floor(b * alpha + bb * inv + 0.5))
end

const function BlendColor(c: Canvas, x: number, y: number, col: number, a: number)
	if a <= 0.5 or x < 0 or x >= c.Width or y < 0 or y >= c.Height then
		return
	end
	const r = bit32.rshift(col, 16)
	const g = bit32.band(bit32.rshift(col, 8), 0xFF)
	const b = bit32.band(col, 0xFF)
	const off = y * c.Stride + x * 3
	const buf = c.Buf
	if a >= 254.5 then
		buffer.writeu8(buf, off, r)
		buffer.writeu8(buf, off + 1, g)
		buffer.writeu8(buf, off + 2, b)
		return
	end
	const alpha = a * (1 / 255)
	const inv = 1 - alpha
	const br = buffer.readu8(buf, off)
	const bg = buffer.readu8(buf, off + 1)
	const bb = buffer.readu8(buf, off + 2)
	buffer.writeu8(buf, off, math.floor(r * alpha + br * inv + 0.5))
	buffer.writeu8(buf, off + 1, math.floor(g * alpha + bg * inv + 0.5))
	buffer.writeu8(buf, off + 2, math.floor(b * alpha + bb * inv + 0.5))
end

const function FillRect(c: Canvas, x: number, y: number, w: number, h: number, col: number)
	const x0 = math.max(0, math.floor(x))
	const y0 = math.max(0, math.floor(y))
	const x1 = math.min(c.Width - 1, math.floor(x + w - 1))
	const y1 = math.min(c.Height - 1, math.floor(y + h - 1))
	const span_px = x1 - x0 + 1
	if span_px <= 0 or y1 < y0 then
		return
	end

	const buf = c.Buf
	const stride = c.Stride
	const r = bit32.rshift(col, 16)
	const g = bit32.band(bit32.rshift(col, 8), 0xFF)
	const b = bit32.band(col, 0xFF)

	const row0 = y0 * stride + x0 * 3
	for i = 0, span_px - 1 do
		const off = row0 + i * 3
		buffer.writeu8(buf, off, r)
		buffer.writeu8(buf, off + 1, g)
		buffer.writeu8(buf, off + 2, b)
	end
	const span_bytes = span_px * 3
	for py = y0 + 1, y1 do
		buffer.copy(buf, py * stride + x0 * 3, buf, row0, span_bytes)
	end
end

const function FillRectAlpha(c: Canvas, x: number, y: number, w: number, h: number, col: number, alpha: number)
	if alpha <= 0.5 then
		return
	end
	if alpha >= 254.5 then
		FillRect(c, x, y, w, h, col)
		return
	end
	const x0 = math.max(0, math.floor(x))
	const y0 = math.max(0, math.floor(y))
	const x1 = math.min(c.Width - 1, math.floor(x + w - 1))
	const y1 = math.min(c.Height - 1, math.floor(y + h - 1))
	if x1 < x0 or y1 < y0 then
		return
	end

	const buf = c.Buf
	const stride = c.Stride
	const r = bit32.rshift(col, 16)
	const g = bit32.band(bit32.rshift(col, 8), 0xFF)
	const b = bit32.band(col, 0xFF)
	const a = alpha * (1 / 255)
	const inv = 1 - a
	const ra = r * a
	const ga = g * a
	const ba = b * a

	for py = y0, y1 do
		const row = py * stride
		for px = x0, x1 do
			const off = row + px * 3
			buffer.writeu8(buf, off, math.floor(ra + buffer.readu8(buf, off) * inv + 0.5))
			buffer.writeu8(buf, off + 1, math.floor(ga + buffer.readu8(buf, off + 1) * inv + 0.5))
			buffer.writeu8(buf, off + 2, math.floor(ba + buffer.readu8(buf, off + 2) * inv + 0.5))
		end
	end
end

const function StrokeRect(c: Canvas, x: number, y: number, w: number, h: number, col: number)
	FillRect(c, x, y, w, 1, col)
	FillRect(c, x, y + h - 1, w, 1, col)
	FillRect(c, x, y, 1, h, col)
	FillRect(c, x + w - 1, y, 1, h, col)
end

-- =============================================================================
-- SDF ANTI-ALIASED SHAPES (ROUNDED RECT, CARDS, CIRCLES, TRIANGLES, PIES, RINGS)
-- =============================================================================

const function DrawRoundedRectAA(
	c: Canvas,
	x: number,
	y: number,
	w: number,
	h: number,
	radius: number,
	fill_col: number?,
	border_col: number?,
	fill_alpha: number?
)
	if w <= 0 or h <= 0 then
		return
	end
	const r = math.min(radius, w * 0.5, h * 0.5)
	const fa = fill_alpha or 255
	const ix = math.floor(x)
	const iy = math.floor(y)
	const iw = math.floor(w)
	const ih = math.floor(h)
	const ri = math.ceil(r) + 1

	const cx = ix + iw * 0.5
	const cy = iy + ih * 0.5
	const bx = iw * 0.5 - r
	const by = ih * 0.5 - r

	const function eval_region(px0: number, py0: number, px1: number, py1: number)
		const x0 = math.max(0, px0)
		const y0 = math.max(0, py0)
		const x1 = math.min(c.Width - 1, px1)
		const y1 = math.min(c.Height - 1, py1)
		for py = y0, y1 do
			const dy = math.abs((py + 0.5) - cy) - by
			const qy = math.max(dy, 0)
			for px = x0, x1 do
				const dx = math.abs((px + 0.5) - cx) - bx
				const qx = math.max(dx, 0)
				const d = math.sqrt(qx * qx + qy * qy) + math.min(math.max(dx, dy), 0) - r

				const outer_cov = math.clamp(0.5 - d, 0, 1)
				if outer_cov <= 0 then
					continue
				end

				const bc = border_col
				const fc = fill_col
				if bc then
					const inner_cov = math.clamp(-0.5 - d, 0, 1)
					if fc and inner_cov > 0 then
						BlendColor(c, px, py, fc, inner_cov * fa)
					end
					const border_cov = outer_cov - inner_cov
					if border_cov > 0 then
						BlendColor(c, px, py, bc, border_cov * 255)
					end
				elseif fc then
					BlendColor(c, px, py, fc, outer_cov * fa)
				end
			end
		end
	end

	if iw <= ri * 2 or ih <= ri * 2 then
		eval_region(ix, iy, ix + iw - 1, iy + ih - 1)
		return
	end

	-- Disjoint fast interior + straight edges (every pixel touched exactly once)
	if border_col then
		if fill_col then
			FillRectAlpha(c, ix + ri, iy + 1, iw - ri * 2, ih - 2, fill_col, fa)
			FillRectAlpha(c, ix + 1, iy + ri, ri - 1, ih - ri * 2, fill_col, fa)
			FillRectAlpha(c, ix + iw - ri, iy + ri, ri - 1, ih - ri * 2, fill_col, fa)
		end
		FillRect(c, ix + ri, iy, iw - ri * 2, 1, border_col)
		FillRect(c, ix + ri, iy + ih - 1, iw - ri * 2, 1, border_col)
		FillRect(c, ix, iy + ri, 1, ih - ri * 2, border_col)
		FillRect(c, ix + iw - 1, iy + ri, 1, ih - ri * 2, border_col)
	elseif fill_col then
		FillRectAlpha(c, ix + ri, iy, iw - ri * 2, ih, fill_col, fa)
		FillRectAlpha(c, ix, iy + ri, ri, ih - ri * 2, fill_col, fa)
		FillRectAlpha(c, ix + iw - ri, iy + ri, ri, ih - ri * 2, fill_col, fa)
	end

	-- 4 strictly disjoint SDF corner boxes
	eval_region(ix, iy, ix + ri - 1, iy + ri - 1)
	eval_region(ix + iw - ri, iy, ix + iw - 1, iy + ri - 1)
	eval_region(ix, iy + ih - ri, ix + ri - 1, iy + ih - 1)
	eval_region(ix + iw - ri, iy + ih - ri, ix + iw - 1, iy + ih - 1)
end

const function DrawCard(c: Canvas, x: number, y: number, w: number, h: number)
	DrawRoundedRectAA(c, x, y, w, h, 6, Colors.CARD, Colors.BORDER)
end

const function DrawRoundedRect(c: Canvas, x: number, y: number, w: number, h: number, col: number, border_col: number?)
	DrawRoundedRectAA(c, x, y, w, h, 4, col, border_col)
end

const function DrawCircleAA(c: Canvas, cx: number, cy: number, r: number, col: number, alpha: number?)
	const a_max = alpha or 255
	const x0 = math.max(0, math.floor(cx - r - 1))
	const y0 = math.max(0, math.floor(cy - r - 1))
	const x1 = math.min(c.Width - 1, math.ceil(cx + r + 1))
	const y1 = math.min(c.Height - 1, math.ceil(cy + r + 1))

	for py = y0, y1 do
		const dy = (py + 0.5) - cy
		const dy2 = dy * dy
		for px = x0, x1 do
			const dx = (px + 0.5) - cx
			const dist = math.sqrt(dx * dx + dy2)
			const cov = math.clamp(r + 0.5 - dist, 0, 1)
			if cov > 0 then
				BlendColor(c, px, py, col, cov * a_max)
			end
		end
	end
end

const function DrawTriangleAA(
	c: Canvas,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	x2: number,
	y2: number,
	col: number
)
	const min_x = math.max(0, math.floor(math.min(x0, x1, x2) - 1))
	const min_y = math.max(0, math.floor(math.min(y0, y1, y2) - 1))
	const max_x = math.min(c.Width - 1, math.ceil(math.max(x0, x1, x2) + 1))
	const max_y = math.min(c.Height - 1, math.ceil(math.max(y0, y1, y2) + 1))

	-- Ensure CCW winding for signed edge distances
	const area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
	local ax, ay, bx, by, cx, cy = x0, y0, x1, y1, x2, y2
	if area < 0 then
		bx, by, cx, cy = cx, cy, bx, by
	end

	const function edge_dist(px: number, py: number, ux: number, uy: number, vx: number, vy: number): number
		const ex = vx - ux
		const ey = vy - uy
		const len = math.sqrt(ex * ex + ey * ey)
		if len <= 1e-6 then
			return -10
		end
		return ((px - ux) * ey - (py - uy) * ex) / len
	end

	for py = min_y, max_y do
		const sy = py + 0.5
		for px = min_x, max_x do
			const sx = px + 0.5
			const d1 = edge_dist(sx, sy, ax, ay, bx, by)
			const d2 = edge_dist(sx, sy, bx, by, cx, cy)
			const d3 = edge_dist(sx, sy, cx, cy, ax, ay)
			const d = math.max(d1, d2, d3)
			const cov = math.clamp(0.5 - d, 0, 1)
			if cov > 0 then
				BlendColor(c, px, py, col, cov * 255)
			end
		end
	end
end

const function DrawProgressBarAA(
	c: Canvas,
	x: number,
	y: number,
	w: number,
	h: number,
	frac: number,
	fill_col: number,
	bg_col: number?
)
	const rad = math.min(h * 0.5, 3)
	DrawRoundedRectAA(c, x, y, w, h, rad, bg_col or Colors.RING_BG)
	const fw = math.clamp(frac, 0, 1) * w
	if fw >= 1.5 then
		DrawRoundedRectAA(c, x, y, math.max(h, fw), h, rad, fill_col)
	end
end

-- =============================================================================
-- ANTI-ALIASED LINES, SMOOTH SPLINES & GRADIENT AREA CHARTS
-- =============================================================================

const function DrawLineAA(
	c: Canvas,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	col: number,
	thick: number?,
	alpha: number?
)
	const half_t = (thick or 1.4) * 0.5
	const a_max = alpha or 255
	const pad = half_t + 1.0

	const min_x = math.max(0, math.floor(math.min(x0, x1) - pad))
	const max_x = math.min(c.Width - 1, math.ceil(math.max(x0, x1) + pad))
	const min_y = math.max(0, math.floor(math.min(y0, y1) - pad))
	const max_y = math.min(c.Height - 1, math.ceil(math.max(y0, y1) + pad))

	const dx = x1 - x0
	const dy = y1 - y0
	const len_sq = dx * dx + dy * dy
	const r_outer = half_t + 0.5
	const r_outer_sq = r_outer * r_outer

	const r = bit32.rshift(col, 16)
	const g = bit32.band(bit32.rshift(col, 8), 0xFF)
	const b = bit32.band(col, 0xFF)
	const buf = c.Buf
	const stride = c.Stride

	if len_sq < 1e-6 then
		DrawCircleAA(c, x0, y0, half_t, col, a_max)
		return
	end
	const inv_len_sq = 1 / len_sq

	for py = min_y, max_y do
		const sy = py + 0.5 - y0
		const row = py * stride
		for px = min_x, max_x do
			const sx = px + 0.5 - x0
			const t = math.clamp((sx * dx + sy * dy) * inv_len_sq, 0, 1)
			const ex = sx - dx * t
			const ey = sy - dy * t
			const d2 = ex * ex + ey * ey
			if d2 < r_outer_sq then
				const cov = math.clamp(r_outer - math.sqrt(d2), 0, 1)
				if cov > 0 then
					const a = cov * a_max * (1 / 255)
					const off = row + px * 3
					if a >= 0.996 then
						buffer.writeu8(buf, off, r)
						buffer.writeu8(buf, off + 1, g)
						buffer.writeu8(buf, off + 2, b)
					else
						const inv = 1 - a
						buffer.writeu8(buf, off, math.floor(r * a + buffer.readu8(buf, off) * inv + 0.5))
						buffer.writeu8(buf, off + 1, math.floor(g * a + buffer.readu8(buf, off + 1) * inv + 0.5))
						buffer.writeu8(buf, off + 2, math.floor(b * a + buffer.readu8(buf, off + 2) * inv + 0.5))
					end
				end
			end
		end
	end
end

const function DrawLine(c: Canvas, x0: number, y0: number, x1: number, y1: number, col: number, thick: number?)
	DrawLineAA(c, x0, y0, x1, y1, col, thick or 1.35, 255)
end

-- Monotone cubic interpolation (Fritsch-Carlson) to smooth curves cleanly with ZERO overshoot!
const function build_monotone_slopes(xs: { number }, ys: { number }, n: number): { number }
	const m = table.create(n, 0)
	if n < 2 then
		return m
	end
	const d = table.create(n - 1, 0)
	for i = 1, n - 1 do
		const dx = xs[i + 1] - xs[i]
		d[i] = if dx > 1e-4 then (ys[i + 1] - ys[i]) / dx else 0
	end
	m[1] = d[1]
	m[n] = d[n - 1]
	for i = 2, n - 1 do
		if d[i - 1] * d[i] <= 0 then
			m[i] = 0
		else
			m[i] = (d[i - 1] + d[i]) * 0.5
		end
	end
	for i = 1, n - 1 do
		const di = d[i]
		if math.abs(di) < 1e-6 then
			m[i] = 0
			m[i + 1] = 0
		else
			const a = m[i] / di
			const b = m[i + 1] / di
			const s2 = a * a + b * b
			if s2 > 9 then
				const tau = 3 / math.sqrt(s2)
				m[i] = tau * a * di
				m[i + 1] = tau * b * di
			end
		end
	end
	return m
end

const function eval_hermite(x: number, x0: number, x1: number, y0: number, y1: number, m0: number, m1: number): number
	const h = x1 - x0
	if h <= 1e-5 then
		return y0
	end
	const t = math.clamp((x - x0) / h, 0, 1)
	const t2 = t * t
	const t3 = t2 * t
	const h00 = 2 * t3 - 3 * t2 + 1
	const h10 = t3 - 2 * t2 + t
	const h01 = -2 * t3 + 3 * t2
	const h11 = t3 - t2
	return h00 * y0 + h10 * h * m0 + h01 * y1 + h11 * h * m1
end

-- Renders a smooth anti-aliased curve + optional vertical gradient fill (with optional per-point colors)
-- Single-pass per-column rendering with perpendicular distance AA stroke (zero segment-joint artifacts, 5x faster!)
const function DrawSmoothArea(
	c: Canvas,
	xs: { number },
	ys: { number },
	n: number,
	top_y: number,
	bot_y: number,
	line_col: number,
	fill_col: number?,
	alpha_top: number?,
	alpha_bot: number?,
	line_thick: number?,
	smooth: boolean?,
	point_colors: { number }?
)
	if n < 1 then
		return
	end
	if n == 1 then
		const px = math.floor(xs[1])
		const py = math.floor(ys[1])
		if fill_col and bot_y > py then
			FillRectAlpha(c, px, py, 2, bot_y - py, fill_col, alpha_top or 90)
		end
		DrawCircleAA(c, xs[1], ys[1], (line_thick or 1.5) * 0.7, line_col)
		return
	end

	const use_smooth = smooth ~= false
	const slopes = if use_smooth then build_monotone_slopes(xs, ys, n) else nil
	const a_top = alpha_top or 96
	const a_bot = alpha_bot or 14
	const half_t = (line_thick or 1.45) * 0.5
	const do_fill = fill_col ~= nil or point_colors ~= nil

	const buf = c.Buf
	const stride = c.Stride
	const ch = c.Height
	const readu8 = buffer.readu8
	const writeu8 = buffer.writeu8
	const rshift = bit32.rshift
	const band = bit32.band
	const floor = math.floor
	const clamp = math.clamp
	const sqrt = math.sqrt
	const abs = math.abs

	const cx_start = math.max(0, floor(xs[1]))
	const cx_end = math.min(c.Width - 1, floor(xs[n]))
	const iy_bot = math.min(ch - 1, floor(bot_y))
	const py_top_clip = math.max(0, floor(top_y - half_t - 1))
	local seg = 1

	const function eval_y(sx: number): number
		const x0, x1 = xs[seg], xs[seg + 1]
		const y0, y1 = ys[seg], ys[seg + 1]
		if slopes then
			return clamp(eval_hermite(sx, x0, x1, y0, y1, slopes[seg], slopes[seg + 1]), top_y, bot_y)
		end
		const u = if x1 > x0 then clamp((sx - x0) / (x1 - x0), 0, 1) else 0
		return clamp(y0 + (y1 - y0) * u, top_y, bot_y)
	end

	local prev_fy: number? = nil

	for cx = cx_start, cx_end do
		const sample_x = cx + 0.5
		while seg < n - 1 and xs[seg + 1] < sample_x do
			seg += 1
		end

		const fy = eval_y(sample_x)
		const fy_l = if prev_fy then prev_fy else eval_y(sample_x - 0.5)
		const fy_r = eval_y(math.min(xs[n], sample_x + 0.5))
		prev_fy = fy

		const dy_dx = (fy_r - fy_l)
		const inv_norm = 1 / sqrt(1 + dy_dx * dy_dx)
		const v_reach = (half_t + 0.75) / math.max(0.08, inv_norm)

		const lc = if point_colors then (point_colors[seg] or line_col) else line_col
		const lr = rshift(lc, 16)
		const lg = band(rshift(lc, 8), 0xFF)
		const lb = band(lc, 0xFF)

		-- 1. Vertical gradient area fill strictly below the curve
		if do_fill then
			const fc = if point_colors then lc else (fill_col or line_col)
			const fr = rshift(fc, 16)
			const fg = band(rshift(fc, 8), 0xFF)
			const fb = band(fc, 0xFF)
			const iy_start = math.max(0, floor(fy))
			const span_f = math.max(1, bot_y - fy)
			const inv_span = 1 / span_f
			const a_diff = a_bot - a_top

			for py = iy_start, iy_bot do
				const rel = clamp((py - fy) * inv_span, 0, 1)
				const a = (a_top + a_diff * rel) * (1 / 255)
				if a > 0.004 then
					const off = py * stride + cx * 3
					const inv = 1 - a
					writeu8(buf, off, floor(fr * a + readu8(buf, off) * inv + 0.5))
					writeu8(buf, off + 1, floor(fg * a + readu8(buf, off + 1) * inv + 0.5))
					writeu8(buf, off + 2, floor(fb * a + readu8(buf, off + 2) * inv + 0.5))
				end
			end
		end

		-- 2. Crisp constant-thickness perpendicular AA stroke along curve
		const sy0 = math.max(py_top_clip, floor(math.min(fy, fy_l, fy_r) - v_reach))
		const sy1 = math.min(iy_bot, math.ceil(math.max(fy, fy_l, fy_r) + v_reach))
		for py = sy0, sy1 do
			const dist_p = abs((py + 0.5) - fy) * inv_norm
			const cov = clamp(half_t + 0.5 - dist_p, 0, 1)
			if cov > 0.01 then
				const off = py * stride + cx * 3
				if cov >= 0.995 then
					writeu8(buf, off, lr)
					writeu8(buf, off + 1, lg)
					writeu8(buf, off + 2, lb)
				else
					const inv = 1 - cov
					writeu8(buf, off, floor(lr * cov + readu8(buf, off) * inv + 0.5))
					writeu8(buf, off + 1, floor(lg * cov + readu8(buf, off + 1) * inv + 0.5))
					writeu8(buf, off + 2, floor(lb * cov + readu8(buf, off + 2) * inv + 0.5))
				end
			end
		end
	end
end

-- Backpack smooth vertical rainbow gradient chart (0% green -> yellow -> orange -> 100% red)
const function DrawBackpackArea(c: Canvas, xs: { number }, ys: { number }, n: number, top_y: number, bot_y: number)
	if n < 1 then
		return
	end
	const buf = c.Buf
	const stride = c.Stride
	const y_span = math.max(1, bot_y - top_y)
	const cx_start = math.max(0, math.floor(xs[1]))
	const cx_end = math.min(c.Width - 1, math.floor(xs[n]))

	-- Precompute rainbow RGB per vertical pixel row inside chart
	const row_r = {}
	const row_g = {}
	const row_b = {}
	const py_min = math.max(0, math.floor(top_y))
	const py_max = math.min(c.Height - 1, math.floor(bot_y))
	for py = py_min, py_max do
		const rel = 1 - math.clamp((py - top_y) / y_span, 0, 1)
		const col = sample_bag_color(rel)
		row_r[py] = bit32.rshift(col, 16)
		row_g[py] = bit32.band(bit32.rshift(col, 8), 0xFF)
		row_b[py] = bit32.band(col, 0xFF)
	end

	local seg = 1
	for cx = cx_start, cx_end do
		const sx = cx + 0.5
		while seg < n - 1 and xs[seg + 1] < sx do
			seg += 1
		end
		const x0 = xs[seg]
		const x1 = xs[math.min(n, seg + 1)]
		const y0 = ys[seg]
		const y1 = ys[math.min(n, seg + 1)]
		const u = if x1 > x0 then math.clamp((sx - x0) / (x1 - x0), 0, 1) else 0
		const fy = math.clamp(y0 + (y1 - y0) * u, top_y, bot_y)

		const iy_top = math.floor(fy)
		const top_frac = 1 - (fy - iy_top)
		if iy_top >= py_min and iy_top <= py_max and top_frac > 0.01 then
			const rr = row_r[iy_top] or 34
			const rg = row_g[iy_top] or 197
			const rb = row_b[iy_top] or 94
			const a = 0.88 * top_frac
			const inv = 1 - a
			const off = iy_top * stride + cx * 3
			buffer.writeu8(buf, off, math.floor(rr * a + buffer.readu8(buf, off) * inv + 0.5))
			buffer.writeu8(buf, off + 1, math.floor(rg * a + buffer.readu8(buf, off + 1) * inv + 0.5))
			buffer.writeu8(buf, off + 2, math.floor(rb * a + buffer.readu8(buf, off + 2) * inv + 0.5))
		end

		for py = math.max(py_min, iy_top + 1), py_max do
			const rr = row_r[py] or 34
			const rg = row_g[py] or 197
			const rb = row_b[py] or 94
			const depth = math.clamp((py - top_y) / y_span, 0, 1)
			const a = 0.90 - depth * 0.25
			const inv = 1 - a
			const off = py * stride + cx * 3
			buffer.writeu8(buf, off, math.floor(rr * a + buffer.readu8(buf, off) * inv + 0.5))
			buffer.writeu8(buf, off + 1, math.floor(rg * a + buffer.readu8(buf, off + 1) * inv + 0.5))
			buffer.writeu8(buf, off + 2, math.floor(rb * a + buffer.readu8(buf, off + 2) * inv + 0.5))
		end
	end
end

const function DrawPie(
	c: Canvas,
	cx: number,
	cy: number,
	radius: number,
	durations: { number },
	slice_cols: { number }?
)
	const d1 = math.max(0, durations[1] or 0)
	const d2 = math.max(0, durations[2] or 0)
	const d3 = math.max(0, durations[3] or 0)
	const total = d1 + d2 + d3

	const col1 = if slice_cols and slice_cols[1] then slice_cols[1] else Colors.GATHER
	const col2 = if slice_cols and slice_cols[2] then slice_cols[2] else Colors.CONVERT
	const col3 = if slice_cols and slice_cols[3] then slice_cols[3] else Colors.OTHER

	const a1 = if total > 0 then (d1 / total) * math.pi * 2 else 0
	const a2 = a1 + (if total > 0 then (d2 / total) * math.pi * 2 else 0)

	const x0 = math.max(0, math.floor(cx - radius - 1))
	const y0 = math.max(0, math.floor(cy - radius - 1))
	const x1 = math.min(c.Width - 1, math.ceil(cx + radius + 1))
	const y1 = math.min(c.Height - 1, math.ceil(cy + radius + 1))

	const function pick_slice(dx: number, dy: number): number
		if total <= 0 then
			return col3
		end
		local ang = math.atan2(dx, -dy)
		if ang < 0 then
			ang += math.pi * 2
		end
		return if ang < a1 then col1 elseif ang < a2 then col2 else col3
	end

	const subs = { -0.25, 0.25 }
	for py = y0, y1 do
		const dy_c = (py + 0.5) - cy
		for px = x0, x1 do
			const dx_c = (px + 0.5) - cx
			const dist = math.sqrt(dx_c * dx_c + dy_c * dy_c)
			const outer_cov = math.clamp(radius + 0.5 - dist, 0, 1)
			if outer_cov <= 0 then
				continue
			end

			-- 2x2 supersampling on slice edges for razor-smooth interior dividers
			local sr, sg, sb = 0, 0, 0
			for _, oy in subs do
				for _, ox in subs do
					const sc = pick_slice(dx_c + ox, dy_c + oy)
					sr += bit32.rshift(sc, 16)
					sg += bit32.band(bit32.rshift(sc, 8), 0xFF)
					sb += bit32.band(sc, 0xFF)
				end
			end
			BlendPx(c, px, py, sr * 0.25, sg * 0.25, sb * 0.25, outer_cov * 255)
		end
	end
end

const function DrawRing(c: Canvas, cx: number, cy: number, r_outer: number, r_inner: number, pct: number, col: number)
	const fill_ang = math.clamp(pct, 0, 100) / 100 * math.pi * 2
	const x0 = math.max(0, math.floor(cx - r_outer - 1))
	const y0 = math.max(0, math.floor(cy - r_outer - 1))
	const x1 = math.min(c.Width - 1, math.ceil(cx + r_outer + 1))
	const y1 = math.min(c.Height - 1, math.ceil(cy + r_outer + 1))

	for py = y0, y1 do
		const dy = (py + 0.5) - cy
		const dy2 = dy * dy
		for px = x0, x1 do
			const dx = (px + 0.5) - cx
			const dist = math.sqrt(dx * dx + dy2)
			const cov = math.clamp(math.min(r_outer + 0.5 - dist, dist - r_inner + 0.5), 0, 1)
			if cov > 0 then
				local ang = math.atan2(dx, -dy)
				if ang < 0 then
					ang += math.pi * 2
				end
				const use_col = if pct > 0 and ang <= fill_ang then col else Colors.RING_BG
				BlendColor(c, px, py, use_col, cov * 255)
			end
		end
	end
end

-- =============================================================================
-- ANTI-ALIASED PROPORTIONAL SEGOE UI TYPOGRAPHY
-- =============================================================================

const function MeasureFontText(str: string, size_key: string?): number
	const face = FontData.GetFace(size_key or "sm")
	const glyphs = face.Glyphs
	local w = 0
	for i = 1, #str do
		const code = string.byte(str, i)
		const g = glyphs[code] or glyphs[32]
		if g then
			w += g.Adv
		end
	end
	return w
end

const function FontLineHeight(size_key: string?): number
	return FontData.GetFace(size_key or "sm").LineHeight
end

const function DrawFontText(
	c: Canvas,
	x: number,
	y: number,
	str: string,
	col: number,
	size_key: string?,
	alpha: number?
)
	const face = FontData.GetFace(size_key or "sm")
	const glyphs = face.Glyphs
	const gdata = face.Data
	const buf = c.Buf
	const stride = c.Stride
	const cw = c.Width
	const ch = c.Height

	const r = bit32.rshift(col, 16)
	const g_col = bit32.band(bit32.rshift(col, 8), 0xFF)
	const b = bit32.band(col, 0xFF)
	const a_scale = (alpha or 255) * (1 / (15 * 255))

	local pen_x = math.floor(x + 0.5)
	const pen_y = math.floor(y + 0.5)

	for i = 1, #str do
		const code = string.byte(str, i)
		const gl = glyphs[code] or glyphs[32]
		if not gl then
			continue
		end
		const gw = gl.W
		const gh = gl.H
		if gw > 0 and gh > 0 then
			const gx0 = pen_x + gl.XOff
			const gy0 = pen_y + gl.YOff
			const data_off = gl.Off
			local pi = 0
			for gy = 0, gh - 1 do
				const py = gy0 + gy
				if py >= 0 and py < ch then
					const row_off = py * stride
					for gx = 0, gw - 1 do
						const byte_val = buffer.readu8(gdata, data_off + bit32.rshift(pi, 1))
						const q = if bit32.band(pi, 1) == 0 then bit32.rshift(byte_val, 4) else bit32.band(byte_val, 15)
						if q > 0 then
							const px = gx0 + gx
							if px >= 0 and px < cw then
								const a = q * a_scale
								const off = row_off + px * 3
								if a >= 0.996 then
									buffer.writeu8(buf, off, r)
									buffer.writeu8(buf, off + 1, g_col)
									buffer.writeu8(buf, off + 2, b)
								else
									const inv = 1 - a
									buffer.writeu8(buf, off, math.floor(r * a + buffer.readu8(buf, off) * inv + 0.5))
									buffer.writeu8(
										buf,
										off + 1,
										math.floor(g_col * a + buffer.readu8(buf, off + 1) * inv + 0.5)
									)
									buffer.writeu8(
										buf,
										off + 2,
										math.floor(b * a + buffer.readu8(buf, off + 2) * inv + 0.5)
									)
								end
							end
						end
						pi += 1
					end
				else
					pi += gw
				end
			end
		end
		pen_x += gl.Adv
	end
end

const function DrawFontTextRight(
	c: Canvas,
	right_x: number,
	y: number,
	str: string,
	col: number,
	size_key: string?,
	alpha: number?
)
	DrawFontText(c, right_x - MeasureFontText(str, size_key), y, str, col, size_key, alpha)
end

const function DrawFontTextCenter(
	c: Canvas,
	center_x: number,
	y: number,
	str: string,
	col: number,
	size_key: string?,
	alpha: number?
)
	DrawFontText(c, center_x - math.floor(MeasureFontText(str, size_key) * 0.5), y, str, col, size_key, alpha)
end

-- Backwards-compatible text API (used by status_card_renderer.luau / bss_icons.luau) -> now smooth Segoe UI!
const function scale_to_face(scale: number?): (string, number)
	const s = scale or 1
	if s >= 2 then
		return "lg", -5
	end
	return "xs", -3
end

const function TextWidth(str: string, scale: number?): number
	const fk = scale_to_face(scale)
	return MeasureFontText(str, fk)
end

const function DrawText(c: Canvas, x: number, y: number, str: string, col: number, scale: number?)
	const fk, y_adj = scale_to_face(scale)
	DrawFontText(c, x, y + y_adj, str, col, fk)
end

const function DrawTextRight(c: Canvas, right_x: number, y: number, str: string, col: number, scale: number?)
	const fk, y_adj = scale_to_face(scale)
	DrawFontTextRight(c, right_x, y + y_adj, str, col, fk)
end

const function DrawTextCenter(c: Canvas, center_x: number, y: number, str: string, col: number, scale: number?)
	const fk, y_adj = scale_to_face(scale)
	DrawFontTextCenter(c, center_x, y + y_adj, str, col, fk)
end

-- =============================================================================
-- TRUECOLOR AREA-AVERAGED RGBA SPRITE BLITTER (ZERO QUANTIZATION!)
-- =============================================================================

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

	const ix = math.floor(dx + 0.5)
	const iy = math.floor(dy + 0.5)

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

-- =============================================================================
-- FAST TRUECOLOR 24-BIT PNG ENCODER (PNG SUB FILTER + FIXED-HUFFMAN RLE DEFLATE)
-- =============================================================================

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

	-- 1. IHDR (bit_depth=8, color_type=2 Truecolor RGB)
	const ihdr = buffer.create(13)
	buffer.writestring(ihdr, 0, string.pack(">I4I4BBBBB", c.Width, c.Height, 8, 2, 0, 0, 0))
	write_chunk(parts, "IHDR", ihdr, 13)

	-- 2. IDAT (zlib header + Fixed-Huffman DEFLATE with PNG Sub filter + fast u32 zero-run RLE + fused Adler32)
	const h = c.Height
	const stride = c.Stride
	const raw = c.Buf
	const row_len = stride + 1 -- 1 filter byte + Width*3 filtered RGB bytes
	const row_buf = buffer.create(row_len + 4) -- +4 safe guard for readu32 zero-run probing

	local out_cap = math.max(65536, math.floor((h * row_len) * 0.40) + 16384)
	local out_buf = buffer.create(out_cap)
	local out_pos = 2
	buffer.writeu8(out_buf, 0, 0x78)
	buffer.writeu8(out_buf, 1, 0x01)

	const readu8 = buffer.readu8
	const readu32 = buffer.readu32
	const writeu8 = buffer.writeu8
	const bor = bit32.bor
	const band = bit32.band
	const lshift = bit32.lshift
	const rshift = bit32.rshift
	const min = math.min

	local bit_acc = 3 -- BFINAL=1, BTYPE=01 (Fixed Huffman)
	local bit_cnt = 3
	local s1 = 1
	local s2 = 0

	const function ensure_cap(extra: number)
		if out_pos + extra > out_cap then
			const new_cap = math.max(out_cap * 2, out_pos + extra + 32768)
			const nb = buffer.create(new_cap)
			buffer.copy(nb, 0, out_buf, 0, out_pos)
			out_buf = nb
			out_cap = new_cap
		end
	end

	const yield_wait: (() -> ())? = if type(task) == "table" and type((task :: any).wait) == "function"
		then (task :: any).wait
		else nil

	for y = 0, h - 1 do
		-- Yield gently every 240 rows on Roblox so gameplay stays 60 FPS
		if yield_wait and y > 0 and y % 240 == 0 then
			yield_wait()
		end

		-- Fused PNG Sub filter (type 1, bpp = 3) + Adler32 accumulation in ONE pass!
		const src_row = y * stride
		writeu8(row_buf, 0, 1)
		s1 += 1
		s2 += s1

		if stride >= 3 then
			local pr = readu8(raw, src_row)
			local pg = readu8(raw, src_row + 1)
			local pb = readu8(raw, src_row + 2)
			writeu8(row_buf, 1, pr)
			writeu8(row_buf, 2, pg)
			writeu8(row_buf, 3, pb)
			s1 += pr
			s2 += s1
			s1 += pg
			s2 += s1
			s1 += pb
			s2 += s1

			local i = 3
			while i < stride do
				const cr = readu8(raw, src_row + i)
				const cg = readu8(raw, src_row + i + 1)
				const cb = readu8(raw, src_row + i + 2)
				if cr == pr and cg == pg and cb == pb then
					writeu8(row_buf, i + 1, 0)
					writeu8(row_buf, i + 2, 0)
					writeu8(row_buf, i + 3, 0)
					s2 += s1 * 3
				else
					const dr = if cr >= pr then cr - pr else cr - pr + 256
					const dg = if cg >= pg then cg - pg else cg - pg + 256
					const db = if cb >= pb then cb - pb else cb - pb + 256
					writeu8(row_buf, i + 1, dr)
					writeu8(row_buf, i + 2, dg)
					writeu8(row_buf, i + 3, db)
					s1 += dr
					s2 += s1
					s1 += dg
					s2 += s1
					s1 += db
					s2 += s1
					pr, pg, pb = cr, cg, cb
				end
				i += 3
			end
		end
		s1 %= 65521
		s2 %= 65521

		ensure_cap(math.ceil(row_len * 1.2) + 32)

		-- Encode filtered scanline with Fixed Huffman + 4-byte accelerated zero-run RLE
		local i = 0
		local prev_b = -1
		while i < row_len do
			const b0 = readu8(row_buf, i)
			if b0 == prev_b then
				local run = 1
				const limit = min(258, row_len - i)
				if b0 == 0 then
					while run + 4 <= limit and readu32(row_buf, i + run) == 0 do
						run += 4
					end
				end
				while run < limit and readu8(row_buf, i + run) == b0 do
					run += 1
				end
				if run >= 3 then
					bit_acc = bor(bit_acc, lshift(MATCH_D1_CODE[run], bit_cnt))
					bit_cnt += MATCH_D1_BITS[run]
					while bit_cnt >= 8 do
						writeu8(out_buf, out_pos, band(bit_acc, 0xFF))
						out_pos += 1
						bit_acc = rshift(bit_acc, 8)
						bit_cnt -= 8
					end
					i += run
					continue
				end
			end

			bit_acc = bor(bit_acc, lshift(LIT_CODE[b0 + 1], bit_cnt))
			bit_cnt += LIT_BITS[b0 + 1]
			while bit_cnt >= 8 do
				writeu8(out_buf, out_pos, band(bit_acc, 0xFF))
				out_pos += 1
				bit_acc = rshift(bit_acc, 8)
				bit_cnt -= 8
			end
			prev_b = b0
			i += 1
		end
	end

	-- End-of-block symbol 256 (7 zero bits) + flush partial byte + 4-byte Adler32
	ensure_cap(16)
	bit_cnt += 7
	while bit_cnt >= 8 do
		writeu8(out_buf, out_pos, band(bit_acc, 0xFF))
		out_pos += 1
		bit_acc = rshift(bit_acc, 8)
		bit_cnt -= 8
	end
	if bit_cnt > 0 then
		writeu8(out_buf, out_pos, band(bit_acc, 0xFF))
		out_pos += 1
	end

	const adler = bor(lshift(s2, 16), s1)
	buffer.writestring(out_buf, out_pos, string.pack(">I4", adler), 4)
	out_pos += 4

	write_chunk(parts, "IDAT", out_buf, out_pos)

	-- 3. IEND
	write_chunk(parts, "IEND", buffer.create(0), 0)
	return table.concat(parts)
end

return {
	Colors = Colors,
	BAG_RAMP = BAG_RAMP,
	Rgb = Rgb,
	RgbToPalette = Rgb,
	LerpColor = LerpColor,
	Create = Create,
	SetPx = SetPx,
	BlendPx = BlendPx,
	BlendColor = BlendColor,
	FillRect = FillRect,
	FillRectAlpha = FillRectAlpha,
	StrokeRect = StrokeRect,
	DrawCard = DrawCard,
	DrawRoundedRect = DrawRoundedRect,
	DrawRoundedRectAA = DrawRoundedRectAA,
	DrawCircleAA = DrawCircleAA,
	DrawTriangleAA = DrawTriangleAA,
	DrawProgressBarAA = DrawProgressBarAA,
	DrawLine = DrawLine,
	DrawLineAA = DrawLineAA,
	DrawSmoothArea = DrawSmoothArea,
	DrawBackpackArea = DrawBackpackArea,
	TextWidth = TextWidth,
	DrawText = DrawText,
	DrawTextRight = DrawTextRight,
	DrawTextCenter = DrawTextCenter,
	MeasureFontText = MeasureFontText,
	FontLineHeight = FontLineHeight,
	DrawFontText = DrawFontText,
	DrawFontTextRight = DrawFontTextRight,
	DrawFontTextCenter = DrawFontTextCenter,
	DrawPie = DrawPie,
	DrawRing = DrawRing,
	BlitRGBA = BlitRGBA,
	EncodePng = EncodePng,
}
