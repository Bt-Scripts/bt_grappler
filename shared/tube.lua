local tube = {}

local EPSILON = 0.000001
local VERTICAL = 0.99
local TAU = math.pi * 2.0
local MIN_SIDES = 3

local function vector()
  return { x = 0.0, y = 0.0, z = 0.0 }
end

local function span(points, i, n)
  local a, b = points[math.max(i - 1, 1)], points[math.min(i + 1, n)]

  return b.x - a.x, b.y - a.y, b.z - a.z
end

local function tangents(points, n, out)
  local first

  for i = 1, n do
    local dx, dy, dz = span(points, i, n)
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    local t = out[i]

    if length > EPSILON then
      t.x, t.y, t.z = dx / length, dy / length, dz / length
      first = first or i
    elseif i > 1 then
      local prev = out[i - 1]

      t.x, t.y, t.z = prev.x, prev.y, prev.z
    else
      t.x, t.y, t.z = 0.0, 0.0, 1.0
    end
  end

  if not first then return end

  for i = 1, first - 1 do
    local t, real = out[i], out[first]

    t.x, t.y, t.z = real.x, real.y, real.z
  end
end

local function firstFrame(t, f)
  local rx, ry, rz = 0.0, 0.0, 1.0

  if math.abs(t.z) > VERTICAL then rx, ry, rz = 1.0, 0.0, 0.0 end

  local dot = rx * t.x + ry * t.y + rz * t.z
  local x, y, z = rx - dot * t.x, ry - dot * t.y, rz - dot * t.z
  local length = math.sqrt(x * x + y * y + z * z)

  f.x, f.y, f.z = x / length, y / length, z / length
end

local function transport(prev, t, f)
  local dot = prev.x * t.x + prev.y * t.y + prev.z * t.z
  local x, y, z = prev.x - dot * t.x, prev.y - dot * t.y, prev.z - dot * t.z
  local length = math.sqrt(x * x + y * y + z * z)

  if length < EPSILON then return firstFrame(t, f) end

  f.x, f.y, f.z = x / length, y / length, z / length
end

local function fit(out, n, sides)
  if out.sides ~= sides then
    out.sides, out.angles = sides, {}
    out.vertices, out.normals = {}, {}

    for s = 1, sides do
      local a = (s - 1) / sides * TAU

      out.angles[s] = { cos = math.cos(a), sin = math.sin(a) }
    end
  end

  for i = 1, n do
    out.tangents[i] = out.tangents[i] or vector()
    out.frames[i] = out.frames[i] or vector()

    if not out.vertices[i] then
      out.vertices[i], out.normals[i] = {}, {}

      for s = 1, sides do
        out.vertices[i][s], out.normals[i][s] = vector(), vector()
      end
    end
  end

  for i = n + 1, #out.tangents do
    out.vertices[i], out.normals[i], out.tangents[i], out.frames[i] = nil, nil, nil, nil
  end
end

function tube.rings(points, radius, sides, out)
  out = out or { tangents = {}, frames = {}, vertices = {}, normals = {} }
  sides = math.max(math.floor(sides), MIN_SIDES)

  local n = #points

  fit(out, n, sides)
  out.count = n
  tangents(points, n, out.tangents)

  for i = 1, n do
    local t, f, p = out.tangents[i], out.frames[i], points[i]

    if i == 1 then firstFrame(t, f) else transport(out.frames[i - 1], t, f) end

    local bx, by, bz = t.y * f.z - t.z * f.y, t.z * f.x - t.x * f.z, t.x * f.y - t.y * f.x

    for s = 1, sides do
      local cos, sin = out.angles[s].cos, out.angles[s].sin
      local nx, ny, nz = f.x * cos + bx * sin, f.y * cos + by * sin, f.z * cos + bz * sin
      local normal, vertex = out.normals[i][s], out.vertices[i][s]

      normal.x, normal.y, normal.z = nx, ny, nz
      vertex.x, vertex.y, vertex.z = p.x + nx * radius, p.y + ny * radius, p.z + nz * radius
    end
  end

  return out
end

function tube.shade(normal, light, ambient)
  local lambert = math.max(normal.x * light.x + normal.y * light.y + normal.z * light.z, 0.0)

  return math.min(math.max(ambient + (1.0 - ambient) * lambert, 0.0), 1.0)
end

return tube
