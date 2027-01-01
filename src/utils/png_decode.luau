-- Pure-Luau PNG decoder (zlib / RFC 1951 DEFLATE + PNG scanline unfiltering)
-- Decodes standard 8-bit (and 1/2/4/16-bit) PNG files into tightly packed RGBA buffers.

export type DecodedPng = {
	Width: number,
	Height: number,
	Pixels: buffer, -- Width * Height * 4 bytes (R, G, B, A)
}

-- Bit-level reader over a buffer (LSB-first for DEFLATE)
type BitReader = {
	Buf: buffer,
	Len: number,
	Pos: number,
	Bits: number,
	Count: number,
}

const function new_reader(buf: buffer, offset: number, len: number): BitReader
	return {
		Buf = buf,
		Len = offset + len,
		Pos = offset,
		Bits = 0,
		Count = 0,
	}
end

const function ensure_bits(r: BitReader, n: number)
	while r.Count < n and r.Pos < r.Len do
		const b = buffer.readu8(r.Buf, r.Pos)
		r.Pos += 1
		r.Bits = bit32.bor(r.Bits, bit32.lshift(b, r.Count))
		r.Count += 8
	end
end

const function read_bits(r: BitReader, n: number): number
	if n == 0 then
		return 0
	end
	ensure_bits(r, n)
	const val = bit32.band(r.Bits, bit32.lshift(1, n) - 1)
	r.Bits = bit32.rshift(r.Bits, n)
	r.Count -= n
	return val
end

const function align_byte(r: BitReader)
	const drop = r.Count % 8
	if drop > 0 then
		r.Bits = bit32.rshift(r.Bits, drop)
		r.Count -= drop
	end
end

const function read_u8_aligned(r: BitReader): number
	if r.Count >= 8 then
		const v = bit32.band(r.Bits, 0xFF)
		r.Bits = bit32.rshift(r.Bits, 8)
		r.Count -= 8
		return v
	end
	if r.Pos >= r.Len then
		return 0
	end
	const v = buffer.readu8(r.Buf, r.Pos)
	r.Pos += 1
	return v
end

-- Canonical Huffman table (keyed by (length << 16) | code)
type HuffTable = {
	MinLen: number,
	MaxLen: number,
	Codes: { [number]: number },
}

const function build_huffman(lengths: { number }, num_syms: number): HuffTable?
	const bl_count = table.create(16, 0)
	local min_len = 16
	local max_len = 0

	for i = 1, num_syms do
		const len = lengths[i] or 0
		if len > 0 then
			if len > 15 then
				return nil
			end
			bl_count[len] += 1
			if len < min_len then
				min_len = len
			end
			if len > max_len then
				max_len = len
			end
		end
	end

	if max_len == 0 then
		return { MinLen = 1, MaxLen = 1, Codes = {} }
	end

	const next_code = table.create(16, 0)
	local code = 0
	for bits = 1, max_len do
		code = bit32.lshift(code + (if bits > 1 then bl_count[bits - 1] else 0), 1)
		next_code[bits] = code
	end

	const codes: { [number]: number } = {}
	for sym = 0, num_syms - 1 do
		const len = lengths[sym + 1] or 0
		if len > 0 then
			const c = next_code[len]
			next_code[len] = c + 1
			codes[bit32.bor(bit32.lshift(len, 16), c)] = sym
		end
	end

	return {
		MinLen = min_len,
		MaxLen = max_len,
		Codes = codes,
	}
end

const function decode_huffman(r: BitReader, tbl: HuffTable): number?
	const codes = tbl.Codes
	local code = 0
	for len = 1, tbl.MaxLen do
		ensure_bits(r, 1)
		const bit = bit32.band(r.Bits, 1)
		r.Bits = bit32.rshift(r.Bits, 1)
		r.Count -= 1
		code = bit32.bor(bit32.lshift(code, 1), bit)
		if len >= tbl.MinLen then
			const sym = codes[bit32.bor(bit32.lshift(len, 16), code)]
			if sym ~= nil then
				return sym
			end
		end
	end
	return nil
end

-- Fixed Huffman tables (RFC 1951 section 3.2.6)
const FIXED_LIT_LENGTHS = table.create(288, 0)
for i = 0, 143 do
	FIXED_LIT_LENGTHS[i + 1] = 8
end
for i = 144, 255 do
	FIXED_LIT_LENGTHS[i + 1] = 9
end
for i = 256, 279 do
	FIXED_LIT_LENGTHS[i + 1] = 7
end
for i = 280, 287 do
	FIXED_LIT_LENGTHS[i + 1] = 8
end
const FIXED_DIST_LENGTHS = table.create(32, 5)
const FIXED_LIT = assert(build_huffman(FIXED_LIT_LENGTHS, 288))
const FIXED_DIST = assert(build_huffman(FIXED_DIST_LENGTHS, 32))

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
const DIST_BASE = {
	1,
	2,
	3,
	4,
	5,
	7,
	9,
	13,
	17,
	25,
	33,
	49,
	65,
	97,
	129,
	193,
	257,
	385,
	513,
	769,
	1025,
	1537,
	2049,
	3073,
	4097,
	6145,
	8193,
	12289,
	16385,
	24577,
}
const DIST_EXTRA = {
	0,
	0,
	0,
	0,
	1,
	1,
	2,
	2,
	3,
	3,
	4,
	4,
	5,
	5,
	6,
	6,
	7,
	7,
	8,
	8,
	9,
	9,
	10,
	10,
	11,
	11,
	12,
	12,
	13,
	13,
}
const CL_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

const function inflate_zlib(zbuf: buffer, zlen: number, expected_size: number): buffer?
	if zlen < 6 then
		return nil
	end

	const cmf = buffer.readu8(zbuf, 0)
	const flg = buffer.readu8(zbuf, 1)
	if bit32.band(cmf, 0x0F) ~= 8 or (cmf * 256 + flg) % 31 ~= 0 then
		return nil
	end

	local start = 2
	if bit32.band(flg, 0x20) ~= 0 then
		start += 4
	end

	const r = new_reader(zbuf, start, zlen - start)
	local out_cap = math.max(256, expected_size)
	local out = buffer.create(out_cap)
	local out_pos = 0

	const function ensure_out(need: number)
		if out_pos + need > out_cap then
			const new_cap = math.max(out_cap * 2, out_pos + need + 256)
			const nb = buffer.create(new_cap)
			buffer.copy(nb, 0, out, 0, out_pos)
			out = nb
			out_cap = new_cap
		end
	end

	local bfinal = 0
	while bfinal == 0 do
		bfinal = read_bits(r, 1)
		const btype = read_bits(r, 2)

		if btype == 0 then
			align_byte(r)
			const lo = read_u8_aligned(r)
			const hi = read_u8_aligned(r)
			const nlo = read_u8_aligned(r)
			const nhi = read_u8_aligned(r)
			const len = bit32.bor(lo, bit32.lshift(hi, 8))
			const nlen = bit32.bor(nlo, bit32.lshift(nhi, 8))
			if bit32.bxor(len, nlen) ~= 0xFFFF then
				return nil
			end

			ensure_out(len)
			for _ = 1, len do
				buffer.writeu8(out, out_pos, read_u8_aligned(r))
				out_pos += 1
			end
		elseif btype == 1 or btype == 2 then
			local lit_tbl: HuffTable
			local dist_tbl: HuffTable

			if btype == 1 then
				lit_tbl = FIXED_LIT
				dist_tbl = FIXED_DIST
			else
				const hlit = read_bits(r, 5) + 257
				const hdist = read_bits(r, 5) + 1
				const hclen = read_bits(r, 4) + 4

				const cl_lens = table.create(19, 0)
				for i = 1, hclen do
					cl_lens[CL_ORDER[i] + 1] = read_bits(r, 3)
				end

				const cl_tbl = build_huffman(cl_lens, 19)
				if not cl_tbl then
					return nil
				end

				const total_lens = hlit + hdist
				const all_lens = table.create(total_lens, 0)
				local idx = 1
				while idx <= total_lens do
					const sym = decode_huffman(r, cl_tbl)
					if not sym then
						return nil
					end

					if sym < 16 then
						all_lens[idx] = sym
						idx += 1
					elseif sym == 16 then
						if idx <= 1 then
							return nil
						end
						const rep = read_bits(r, 2) + 3
						const prev = all_lens[idx - 1]
						for _ = 1, rep do
							if idx > total_lens then
								break
							end
							all_lens[idx] = prev
							idx += 1
						end
					elseif sym == 17 then
						const rep = read_bits(r, 3) + 3
						idx += rep
					elseif sym == 18 then
						const rep = read_bits(r, 7) + 11
						idx += rep
					else
						return nil
					end
				end

				const lit_lens = table.create(hlit, 0)
				for i = 1, hlit do
					lit_lens[i] = all_lens[i]
				end
				const dist_lens = table.create(hdist, 0)
				for i = 1, hdist do
					dist_lens[i] = all_lens[hlit + i]
				end

				const built_lit = build_huffman(lit_lens, hlit)
				const built_dist = build_huffman(dist_lens, hdist)
				if not built_lit or not built_dist then
					return nil
				end
				lit_tbl = built_lit
				dist_tbl = built_dist
			end

			while true do
				const sym = decode_huffman(r, lit_tbl)
				if not sym then
					return nil
				end

				if sym < 256 then
					ensure_out(1)
					buffer.writeu8(out, out_pos, sym)
					out_pos += 1
				elseif sym == 256 then
					break
				else
					const li = sym - 256
					const base_len = LEN_BASE[li]
					const extra_len = LEN_EXTRA[li]
					if not base_len or extra_len == nil then
						return nil
					end
					const length = base_len + read_bits(r, extra_len)

					const dsym = decode_huffman(r, dist_tbl)
					if not dsym then
						return nil
					end
					const base_dist = DIST_BASE[dsym + 1]
					const extra_dist = DIST_EXTRA[dsym + 1]
					if not base_dist or extra_dist == nil then
						return nil
					end
					const dist = base_dist + read_bits(r, extra_dist)
					if dist <= 0 or dist > out_pos then
						return nil
					end

					ensure_out(length)
					for _ = 1, length do
						const b = buffer.readu8(out, out_pos - dist)
						buffer.writeu8(out, out_pos, b)
						out_pos += 1
					end
				end
			end
		else
			return nil
		end
	end

	return out
end

const function paeth(a: number, b: number, c: number): number
	const p = a + b - c
	const pa = math.abs(p - a)
	const pb = math.abs(p - b)
	const pc = math.abs(p - c)
	if pa <= pb and pa <= pc then
		return a
	elseif pb <= pc then
		return b
	end
	return c
end

const function read_be32(buf: buffer, off: number): number
	return bit32.bor(
		bit32.lshift(buffer.readu8(buf, off), 24),
		bit32.lshift(buffer.readu8(buf, off + 1), 16),
		bit32.lshift(buffer.readu8(buf, off + 2), 8),
		buffer.readu8(buf, off + 3)
	)
end

const function Decode(png_bytes: string): DecodedPng?
	const total_len = #png_bytes
	if total_len < 33 then
		return nil
	end
	if string.sub(png_bytes, 1, 8) ~= "\137PNG\r\n\26\n" then
		return nil
	end

	const buf = buffer.fromstring(png_bytes)
	local pos = 8

	local width = 0
	local height = 0
	local bit_depth = 0
	local color_type = 0
	local interlace = 0

	local plte_off: number? = nil
	local plte_len = 0
	local trns_off: number? = nil
	local trns_len = 0

	const idat_offsets: { number } = {}
	const idat_lengths: { number } = {}
	local idat_total = 0

	while pos + 12 <= total_len do
		const chunk_len = read_be32(buf, pos)
		const chunk_type = buffer.readstring(buf, pos + 4, 4)
		const data_off = pos + 8
		if data_off + chunk_len + 4 > total_len then
			break
		end

		if chunk_type == "IHDR" and chunk_len >= 13 then
			width = read_be32(buf, data_off)
			height = read_be32(buf, data_off + 4)
			bit_depth = buffer.readu8(buf, data_off + 8)
			color_type = buffer.readu8(buf, data_off + 9)
			interlace = buffer.readu8(buf, data_off + 12)
		elseif chunk_type == "PLTE" then
			plte_off = data_off
			plte_len = chunk_len
		elseif chunk_type == "tRNS" then
			trns_off = data_off
			trns_len = chunk_len
		elseif chunk_type == "IDAT" then
			table.insert(idat_offsets, data_off)
			table.insert(idat_lengths, chunk_len)
			idat_total += chunk_len
		elseif chunk_type == "IEND" then
			break
		end

		pos = data_off + chunk_len + 4
	end

	-- Reject unsupported / huge images safely
	if width <= 0 or height <= 0 or width > 512 or height > 512 or interlace ~= 0 or idat_total <= 0 then
		return nil
	end

	local channels = 0
	if color_type == 0 then
		channels = 1
	elseif color_type == 2 then
		channels = 3
	elseif color_type == 3 then
		channels = 1
	elseif color_type == 4 then
		channels = 2
	elseif color_type == 6 then
		channels = 4
	else
		return nil
	end

	const bits_per_px = channels * bit_depth
	const row_bytes = math.ceil(width * bits_per_px / 8)
	const stride = row_bytes + 1
	const bpp = math.max(1, math.floor(bits_per_px / 8))

	const idat_buf = buffer.create(idat_total)
	local dst = 0
	for i = 1, #idat_offsets do
		const cl = idat_lengths[i]
		buffer.copy(idat_buf, dst, buf, idat_offsets[i], cl)
		dst += cl
	end

	const raw = inflate_zlib(idat_buf, idat_total, height * stride)
	if not raw or buffer.len(raw) < height * stride then
		return nil
	end

	-- Unfilter scanlines in place into `scan`
	const scan = buffer.create(height * row_bytes)
	for y = 0, height - 1 do
		const src_row = y * stride
		const dst_row = y * row_bytes
		const prev_row = (y - 1) * row_bytes
		const ftype = buffer.readu8(raw, src_row)

		if ftype == 0 then
			buffer.copy(scan, dst_row, raw, src_row + 1, row_bytes)
		elseif ftype == 1 then
			for x = 0, row_bytes - 1 do
				const raw_b = buffer.readu8(raw, src_row + 1 + x)
				const a = if x >= bpp then buffer.readu8(scan, dst_row + x - bpp) else 0
				buffer.writeu8(scan, dst_row + x, (raw_b + a) % 256)
			end
		elseif ftype == 2 then
			for x = 0, row_bytes - 1 do
				const raw_b = buffer.readu8(raw, src_row + 1 + x)
				const b = if y > 0 then buffer.readu8(scan, prev_row + x) else 0
				buffer.writeu8(scan, dst_row + x, (raw_b + b) % 256)
			end
		elseif ftype == 3 then
			for x = 0, row_bytes - 1 do
				const raw_b = buffer.readu8(raw, src_row + 1 + x)
				const a = if x >= bpp then buffer.readu8(scan, dst_row + x - bpp) else 0
				const b = if y > 0 then buffer.readu8(scan, prev_row + x) else 0
				buffer.writeu8(scan, dst_row + x, (raw_b + math.floor((a + b) / 2)) % 256)
			end
		elseif ftype == 4 then
			for x = 0, row_bytes - 1 do
				const raw_b = buffer.readu8(raw, src_row + 1 + x)
				const a = if x >= bpp then buffer.readu8(scan, dst_row + x - bpp) else 0
				const b = if y > 0 then buffer.readu8(scan, prev_row + x) else 0
				const c = if y > 0 and x >= bpp then buffer.readu8(scan, prev_row + x - bpp) else 0
				buffer.writeu8(scan, dst_row + x, (raw_b + paeth(a, b, c)) % 256)
			end
		else
			return nil
		end
	end

	-- Convert scanlines to tightly packed RGBA8
	const pixels = buffer.create(width * height * 4)

	if color_type == 6 and bit_depth == 8 then
		buffer.copy(pixels, 0, scan, 0, width * height * 4)
	elseif color_type == 2 and bit_depth == 8 then
		local tr, tg, tb = -1, -1, -1
		if trns_off and trns_len >= 6 then
			tr = buffer.readu8(buf, trns_off + 1)
			tg = buffer.readu8(buf, trns_off + 3)
			tb = buffer.readu8(buf, trns_off + 5)
		end
		for y = 0, height - 1 do
			const srow = y * row_bytes
			const prow = y * width * 4
			for x = 0, width - 1 do
				const si = srow + x * 3
				const pi = prow + x * 4
				const r = buffer.readu8(scan, si)
				const g = buffer.readu8(scan, si + 1)
				const b = buffer.readu8(scan, si + 2)
				const a = if r == tr and g == tg and b == tb then 0 else 255
				buffer.writeu8(pixels, pi, r)
				buffer.writeu8(pixels, pi + 1, g)
				buffer.writeu8(pixels, pi + 2, b)
				buffer.writeu8(pixels, pi + 3, a)
			end
		end
	elseif color_type == 3 and plte_off then
		const num_entries = math.floor(plte_len / 3)
		for y = 0, height - 1 do
			const srow = y * row_bytes
			const prow = y * width * 4
			for x = 0, width - 1 do
				local idx = 0
				if bit_depth == 8 then
					idx = buffer.readu8(scan, srow + x)
				elseif bit_depth == 4 then
					const byte = buffer.readu8(scan, srow + math.floor(x / 2))
					idx = if x % 2 == 0 then bit32.rshift(byte, 4) else bit32.band(byte, 0x0F)
				elseif bit_depth == 2 then
					const byte = buffer.readu8(scan, srow + math.floor(x / 4))
					const shift = (3 - (x % 4)) * 2
					idx = bit32.band(bit32.rshift(byte, shift), 0x03)
				elseif bit_depth == 1 then
					const byte = buffer.readu8(scan, srow + math.floor(x / 8))
					const shift = 7 - (x % 8)
					idx = bit32.band(bit32.rshift(byte, shift), 0x01)
				end
				const pi = prow + x * 4
				if idx < num_entries then
					const poff = plte_off + idx * 3
					buffer.writeu8(pixels, pi, buffer.readu8(buf, poff))
					buffer.writeu8(pixels, pi + 1, buffer.readu8(buf, poff + 1))
					buffer.writeu8(pixels, pi + 2, buffer.readu8(buf, poff + 2))
					const a = if trns_off and idx < trns_len then buffer.readu8(buf, trns_off + idx) else 255
					buffer.writeu8(pixels, pi + 3, a)
				end
			end
		end
	elseif color_type == 4 and bit_depth == 8 then
		for y = 0, height - 1 do
			const srow = y * row_bytes
			const prow = y * width * 4
			for x = 0, width - 1 do
				const si = srow + x * 2
				const pi = prow + x * 4
				const v = buffer.readu8(scan, si)
				const a = buffer.readu8(scan, si + 1)
				buffer.writeu8(pixels, pi, v)
				buffer.writeu8(pixels, pi + 1, v)
				buffer.writeu8(pixels, pi + 2, v)
				buffer.writeu8(pixels, pi + 3, a)
			end
		end
	elseif color_type == 0 and bit_depth == 8 then
		const tgray = if trns_off and trns_len >= 2 then buffer.readu8(buf, trns_off + 1) else -1
		for y = 0, height - 1 do
			const srow = y * row_bytes
			const prow = y * width * 4
			for x = 0, width - 1 do
				const v = buffer.readu8(scan, srow + x)
				const pi = prow + x * 4
				buffer.writeu8(pixels, pi, v)
				buffer.writeu8(pixels, pi + 1, v)
				buffer.writeu8(pixels, pi + 2, v)
				buffer.writeu8(pixels, pi + 3, if v == tgray then 0 else 255)
			end
		end
	elseif (color_type == 6 or color_type == 2) and bit_depth == 16 then
		for y = 0, height - 1 do
			const srow = y * row_bytes
			const prow = y * width * 4
			for x = 0, width - 1 do
				const si = srow + x * channels * 2
				const pi = prow + x * 4
				buffer.writeu8(pixels, pi, buffer.readu8(scan, si))
				buffer.writeu8(pixels, pi + 1, buffer.readu8(scan, si + 2))
				buffer.writeu8(pixels, pi + 2, buffer.readu8(scan, si + 4))
				buffer.writeu8(pixels, pi + 3, if color_type == 6 then buffer.readu8(scan, si + 6) else 255)
			end
		end
	else
		return nil
	end

	return {
		Width = width,
		Height = height,
		Pixels = pixels,
	}
end

return {
	Decode = Decode,
}
