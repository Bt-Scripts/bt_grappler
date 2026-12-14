local braid = {}

braid.WIDTH = 64
braid.HEIGHT = 256

local STRANDS = 3
local TWIST = 5
local YARN_TURNS = 12
local YARN_LEAN = 6
local GROOVE = 70
local CORE = 214
local CREST_SHAPE = 0.55
local YARN_DEPTH = 18
local NOISE_DEPTH = 16
local NOISE_CELL = 4
local SEED = 7

local function random(seed)
  local state = seed

  return function()
    state = (state * 1103515245 + 12345) % 2147483648

    return state / 2147483648
  end
end

local function smooth(t)
  return t * t * (3.0 - 2.0 * t)
end

local function periodicNoise(rand)
  local cols, rows = braid.WIDTH // NOISE_CELL, braid.HEIGHT // NOISE_CELL
  local grid = {}

  for row = 0, rows - 1 do
    grid[row] = {}

    for col = 0, cols - 1 do grid[row][col] = rand() end
  end

  return function(x, y)
    local gx, gy = x / NOISE_CELL, y / NOISE_CELL
    local x0, y0 = math.floor(gx) % cols, math.floor(gy) % rows
    local x1, y1 = (x0 + 1) % cols, (y0 + 1) % rows
    local fx, fy = smooth(gx - math.floor(gx)), smooth(gy - math.floor(gy))
    local top = grid[y0][x0] * (1.0 - fx) + grid[y0][x1] * fx
    local bottom = grid[y1][x0] * (1.0 - fx) + grid[y1][x1] * fx

    return top * (1.0 - fy) + bottom * fy
  end
end

local function pixel(x, y, coarse, fine)
  local u, v = x / braid.WIDTH, y / braid.HEIGHT
  local phase = (STRANDS * u + TWIST * v) % 1.0

  local crest = math.sin(math.pi * phase) ^ CREST_SHAPE
  local value = GROOVE + (CORE - GROOVE) * crest

  value = value + YARN_DEPTH * math.sin(2.0 * math.pi * (YARN_TURNS * u - YARN_LEAN * v)) * crest

  value = value + NOISE_DEPTH * (coarse(x, y) - 0.5 + 0.5 * (fine(x, y) - 0.5)) * (0.4 + 0.6 * crest)

  return math.max(0, math.min(255, math.floor(value + 0.5)))
end

function braid.generate(out)
  local values = out or {}
  local rand = random(SEED)
  local coarse, fine = periodicNoise(rand), periodicNoise(rand)
  local width = braid.WIDTH

  for y = 0, braid.HEIGHT - 1 do
    for x = 0, width - 1 do values[y * width + x + 1] = pixel(x, y, coarse, fine) end
  end

  return values
end

return braid
