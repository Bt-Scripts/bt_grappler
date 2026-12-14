local geometry = {}

local MAX_PITCH_RATIO = 0.95
local FRONT_EDGE_FACTOR = 0.3
local SIDE_SLACK = 0.05
local HEIGHT_SLACK = 0.35
local EXIT_REACH = 0.75
local EXIT_DROP = 0.6
local EXIT_EPSILON = 0.0001

local WRAP_SMALL_BELOW = 0.335
local WRAP_MEDIUM_BELOW = 0.395

local WHEEL_INDEX = {
  wheel_lf = 0,
  wheel_rf = 1,
  wheel_lr = 4,
  wheel_rr = 5,
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end

  return v
end

function geometry.netPitch(hingeHeight, length)
  if hingeHeight <= 0 then return 0 end

  local ratio = clamp(hingeHeight / length, 0, MAX_PITCH_RATIO)

  return -math.deg(math.asin(ratio))
end

function geometry.inNet(p, net, wheelRadius)
  local edge = p.y - wheelRadius * FRONT_EDGE_FACTOR
  if edge < net.hingeY or edge > net.hingeY + net.length then return false end

  local t = clamp((p.y - net.hingeY) / net.length, 0, 1)
  local halfWidth = net.halfNear + (net.halfFar - net.halfNear) * t + SIDE_SLACK
  if math.abs(p.x) > halfWidth then return false end

  return p.z - net.groundZ <= wheelRadius + HEIGHT_SLACK
end

function geometry.closingSpeed(cruiserVel, targetVel)
  local dx, dy, dz = cruiserVel.x - targetVel.x, cruiserVel.y - targetVel.y, cruiserVel.z - targetVel.z

  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function geometry.tension(distance, length, separationSpeed, p)
  if distance <= length then return 0 end

  local pull = p.stiffness * (distance - length) + p.damping * math.max(separationSpeed, 0)

  return math.min(p.maxTension, pull)
end

function geometry.tetherExit(centre, anchor, radius)
  local dx, dy = anchor.x - centre.x, anchor.y - centre.y
  local flat = math.sqrt(dx * dx + dy * dy)
  local reach = flat > EXIT_EPSILON and radius * EXIT_REACH / flat or 0

  return { x = centre.x + dx * reach, y = centre.y + dy * reach, z = centre.z - radius * EXIT_DROP }
end

function geometry.wrapSize(radius)
  if not radius or radius <= 0 then return 'm' end
  if radius < WRAP_SMALL_BELOW then return 's' end
  if radius < WRAP_MEDIUM_BELOW then return 'm' end

  return 'l'
end

function geometry.wheelIndex(bone)
  return WHEEL_INDEX[bone]
end

local REAR_SIDE = { wheel_lr = 0, wheel_rr = 1 }

function geometry.wheelSlot(bone, wheelCount)
  local side = REAR_SIDE[bone]

  if not side or type(wheelCount) ~= 'number' or wheelCount < 4 or wheelCount % 2 ~= 0 then return end

  return wheelCount - 2 + side
end

return geometry
