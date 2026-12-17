-- 微信读书的 ID 和正文校验使用 MD5。按 64 字节分块，在 LuaJIT 内计算。
local bit = require("bit")
local shifts = { { 7, 12, 17, 22 }, { 5, 9, 14, 20 }, { 4, 11, 16, 23 }, { 6, 10, 15, 21 } }
local constants = {}
for i = 1, 64 do
  constants[i] = bit.tobit(math.floor(math.abs(math.sin(i)) * 2 ^ 32))
end

local function little(word)
  local hex = bit.tohex(word)
  return hex:sub(7) .. hex:sub(5, 6) .. hex:sub(3, 4) .. hex:sub(1, 2)
end

return function(data)
  local bits = #data * 8
  local tail = { 128 }
  local padding = (55 - #data) % 64
  for _ = 1, padding do
    tail[#tail + 1] = 0
  end
  for _ = 1, 8 do
    tail[#tail + 1] = bits % 256
    bits = math.floor(bits / 256)
  end
  data = data .. string.char(unpack(tail))
  local h = { 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476 }
  local words = {}
  for start = 1, #data, 64 do
    for j = 0, 15 do
      local pos = start + 4 * j
      local x, y, z, w = data:byte(pos, pos + 3)
      words[j] = x + 256 * (y + 256 * (z + 256 * w))
    end
    local a, b, c, d = unpack(h)
    for step = 0, 63 do
      local round = math.floor(step / 16) + 1
      local f, k
      if round == 1 then
        f, k = bit.bxor(d, bit.band(b, bit.bxor(c, d))), step
      elseif round == 2 then
        f, k = bit.bxor(c, bit.band(d, bit.bxor(b, c))), (5 * step + 1) % 16
      elseif round == 3 then
        f, k = bit.bxor(b, c, d), (3 * step + 5) % 16
      else
        f, k = bit.bxor(c, bit.bor(b, bit.bnot(d))), (7 * step) % 16
      end
      local rotated = bit.rol(a + f + words[k] + constants[step + 1], shifts[round][step % 4 + 1])
      a, b, c, d = d, bit.tobit(b + rotated), b, c
    end
    h[1], h[2], h[3], h[4] = bit.tobit(h[1] + a), bit.tobit(h[2] + b), bit.tobit(h[3] + c), bit.tobit(h[4] + d)
  end
  return little(h[1]) .. little(h[2]) .. little(h[3]) .. little(h[4])
end
