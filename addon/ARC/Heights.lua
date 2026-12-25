-- ARC ground heights: the real height of the ground, from the game's terrain tiles
-- (data/Heights_*.lua, made by tools/heights_extract.py). Used to stand things on the ground
-- in the world drawing. Buildings, bridges and caves are not terrain and not included.
--
-- Tiles are 533.33 yards; tile (col, row) has its north-west corner at world
-- x = (32 - row) * TILE (x points north) and y = (32 - col) * TILE (y points west).
-- Each tile holds 129 x 129 heights, every TILE/128 yards, decoded the first time it is used.
local _, A = ...

local H = {}
A.Heights = H

local TILE = 1600 / 3
local STEP = TILE / 128
local N = 129
local floor = math.floor

local encoded, decoded = {}, {}
local VALUE = {}
do
	local alpha = "0123456789abcdefghijklmnopqrstuvwxyz!#$%&()*+,-./:;<=>?@^`{|}~[]"
	for i = 1, 64 do VALUE[alpha:byte(i)] = i - 1 end
end

function H.Register(tiles)
	for _, t in ipairs(tiles) do
		encoded[t[1] * 64 + t[2]] = { lo = t[3], data = t[4] }
	end
end

local function tile(key)
	local d = decoded[key]
	if d then return d end
	local e = encoded[key]
	if not e then return end
	d = {}
	local s, lo, byte = e.data, e.lo, string.byte
	for i = 0, N * N - 1 do
		local a, b, c = byte(s, i * 3 + 1, i * 3 + 3)
		d[i] = lo + (VALUE[a] * 4096 + VALUE[b] * 64 + VALUE[c]) / 10
	end
	decoded[key] = d
	return d
end

-- the ground height at world x, y in yards, or nil where ARC has no data
function H.At(x, y)
	local col, row = floor(32 - y / TILE), floor(32 - x / TILE)
	local d = tile(col * 64 + row)
	if not d then return end
	local u = ((32 - col) * TILE - y) / STEP -- east steps from the tile's west edge
	local v = ((32 - row) * TILE - x) / STEP -- south steps from its north edge
	local i, j = floor(u), floor(v)
	if i >= N - 1 then i = N - 2 end
	if j >= N - 1 then j = N - 2 end
	local fu, fv = u - i, v - j
	local h00, h10 = d[j * N + i], d[j * N + i + 1]
	local h01, h11 = d[(j + 1) * N + i], d[(j + 1) * N + i + 1]
	return (h00 * (1 - fu) + h10 * fu) * (1 - fv) + (h01 * (1 - fu) + h11 * fu) * fv
end

function H.Has(x, y)
	return encoded[floor(32 - y / TILE) * 64 + floor(32 - x / TILE)] ~= nil
end
