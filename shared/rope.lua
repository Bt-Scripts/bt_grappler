local rope = {}

local GRAVITY = -9.81
local EPSILON = 0.0001
local TAUT_BLEND = 0.1

local function straighten(r, a, b)
  local points, prev = r.points, r.prev
  local last = #points

  for i = 1, last do
    local t = (i - 1) / (last - 1)
    local x, y, z = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t
    local p, q = points[i], prev[i]

    p.x, p.y, p.z = x, y, z
    q.x, q.y, q.z = x, y, z
  end

  r.ax, r.ay, r.az = a.x, a.y, a.z
  r.bx, r.by, r.bz = b.x, b.y, b.z
end

function rope.new(a, b, segments)
  segments = math.max(math.floor(segments), 1)

  local r = { points = {}, prev = {}, ground = {} }

  for i = 1, segments + 1 do
    r.points[i] = { x = 0.0, y = 0.0, z = 0.0 }
    r.prev[i] = { x = 0.0, y = 0.0, z = 0.0 }
  end

  straighten(r, a, b)

  return r
end

local function jumped(r, a, b, limit)
  local ax, ay, az = a.x - r.ax, a.y - r.ay, a.z - r.az
  local bx, by, bz = b.x - r.bx, b.y - r.by, b.z - r.bz

  return ax * ax + ay * ay + az * az > limit * limit or bx * bx + by * by + bz * bz > limit * limit
end

local function integrate(r, damping, gravity, dt)
  local points, prev = r.points, r.prev
  local pull = gravity * dt * dt

  for i = 2, #points - 1 do
    local p, q = points[i], prev[i]
    local x, y, z = p.x, p.y, p.z

    p.x = x + (x - q.x) * damping
    p.y = y + (y - q.y) * damping
    p.z = z + (z - q.z) * damping + pull

    q.x, q.y, q.z = x, y, z
  end
end

local function constrain(r, rest)
  local points = r.points
  local last = #points

  for i = 1, last - 1 do
    local p, q = points[i], points[i + 1]
    local dx, dy, dz = q.x - p.x, q.y - p.y, q.z - p.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

    if distance > EPSILON then
      local share = (distance - rest) / distance
      local pShare = i == 1 and 0.0 or (i + 1 == last and 1.0 or 0.5)
      local qShare = i + 1 == last and 0.0 or (i == 1 and 1.0 or 0.5)

      p.x, p.y, p.z = p.x + dx * share * pShare, p.y + dy * share * pShare, p.z + dz * share * pShare
      q.x, q.y, q.z = q.x - dx * share * qShare, q.y - dy * share * qShare, q.z - dz * share * qShare
    end
  end
end

local function rest(r, lift)
  local points, prev, ground = r.points, r.prev, r.ground

  for i = 2, #points - 1 do
    local floor = ground[i]

    if floor and points[i].z < floor + lift then
      points[i].z = floor + lift
      prev[i].z = points[i].z
    end
  end
end

function rope.step(r, a, b, length, dt, opts)
  if jumped(r, a, b, opts.resetDistance) then straighten(r, a, b) end

  local points = r.points
  local last = #points
  local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
  local span = math.sqrt(dx * dx + dy * dy + dz * dz)
  local segment = math.max(length, span) / (last - 1)

  r.ax, r.ay, r.az = a.x, a.y, a.z
  r.bx, r.by, r.bz = b.x, b.y, b.z

  points[1].x, points[1].y, points[1].z = a.x, a.y, a.z
  points[last].x, points[last].y, points[last].z = b.x, b.y, b.z

  local slack = math.min(math.max((length - span) / math.max(length * TAUT_BLEND, EPSILON), 0.0), 1.0)

  integrate(r, opts.damping, (opts.gravity or GRAVITY) * slack, dt)

  for _ = 1, opts.iterations do
    constrain(r, segment)
    rest(r, opts.lift)
  end
end

local function spline(p0, p1, p2, p3, t)
  local t2 = t * t
  local t3 = t2 * t

  return 0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3)
end

local function neighbour(p, from, across)
  if p then return p.x, p.y, p.z end

  return 2 * from.x - across.x, 2 * from.y - across.y, 2 * from.z - across.z
end

function rope.smooth(points, subdivisions, out)
  out = out or {}
  subdivisions = math.max(math.floor(subdivisions), 1)

  local n = #points
  local count = (n - 1) * subdivisions + 1

  for k = 1, count do
    out[k] = out[k] or { x = 0.0, y = 0.0, z = 0.0 }
  end

  for k = count + 1, #out do out[k] = nil end

  for i = 1, n - 1 do
    local p0, p1, p2, p3 = points[i - 1], points[i], points[i + 1], points[i + 2]

    local x0, y0, z0 = neighbour(p0, p1, p2)
    local x3, y3, z3 = neighbour(p3, p2, p1)

    for j = 0, subdivisions - 1 do
      local t = j / subdivisions
      local q = out[(i - 1) * subdivisions + j + 1]

      q.x = spline(x0, p1.x, p2.x, x3, t)
      q.y = spline(y0, p1.y, p2.y, y3, t)
      q.z = spline(z0, p1.z, p2.z, z3, t)
    end
  end

  local last, q = points[n], out[count]

  q.x, q.y, q.z = last.x, last.y, last.z

  return out, count
end

return rope
