local geometry = require 'shared.geometry'

local pose = {}

local FALL_END = 0.5
local EXTEND_START = 0.45
local RETRACT_END = 0.55
local LAND_AT = 0.7
local BOUNCE_DEG = 4.0
local MAX_BOUNCE_DEG = 5.0
local MAX_BOUNCE_RATIO = 0.15
local SAME_EXTEND = 1e-6
local GROUND_LIFT = 0.005
local BLEND_SEGMENTS = 2.0
local CENTRED = 0.5
local ENDS_AT_TIP = 1.0

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end

  return v
end

local function smooth(x)
  x = clamp(x, 0.0, 1.0)

  return x * x * (3.0 - 2.0 * x)
end

local function lerp(a, b, k)
  return a + (b - a) * k
end

local function phase(t, from, to)
  return clamp((t - from) / (to - from), 0.0, 1.0)
end

local function opt(opts, key, default)
  local value = opts and opts[key]

  if value == nil then return default end

  return value
end

function pose.deployedArm(hingeHeight, armLength)
  return geometry.netPitch(hingeHeight, armLength)
end

function pose.armForGround(hinge, armLength, groundZ, clearance)
  return pose.deployedArm(hinge.z - groundZ - clearance, armLength)
end

function pose.roadPitch(dy, dz, limit)
  return clamp(math.deg(math.atan(dz, dy)), -limit, limit)
end

function pose.follow(current, target, dtMs, easeMs)
  if target >= current or easeMs <= 0.0 then return target end

  return lerp(current, target, 1.0 - math.exp(-math.max(dtMs, 0.0) / easeMs))
end

function pose.armAttachPitch(arm)
  return arm - 90.0
end

local function armFall(from, to, u, bounceDeg)
  local delta = from - to

  if delta == 0.0 then return to end

  if u < LAND_AT then
    local x = u / LAND_AT

    return lerp(from, to, x * x)
  end

  local w = (u - LAND_AT) / (1.0 - LAND_AT)
  local bounce = math.min(bounceDeg, MAX_BOUNCE_DEG, math.abs(delta) * MAX_BOUNCE_RATIO)

  return to + (delta > 0.0 and bounce or -bounce) * math.sin(math.pi * w)
end

local function easeOut(x)
  return 1.0 - (1.0 - x) * (1.0 - x)
end

function pose.at(from, to, t, opts)
  if t <= 0.0 then return { arm = from.arm, extend = from.extend } end
  if t >= 1.0 then return { arm = to.arm, extend = to.extend } end

  if math.abs(to.extend - from.extend) <= SAME_EXTEND then
    return { arm = lerp(from.arm, to.arm, smooth(t)), extend = to.extend }
  end

  if to.extend > from.extend then
    return {
      arm = armFall(from.arm, to.arm, phase(t, 0.0, FALL_END), opt(opts, 'bounce', BOUNCE_DEG)),
      extend = lerp(from.extend, to.extend, easeOut(phase(t, EXTEND_START, 1.0))),
    }
  end

  return {
    arm = lerp(from.arm, to.arm, smooth(phase(t, EXTEND_START, 1.0))),
    extend = lerp(from.extend, to.extend, smooth(phase(t, 0.0, RETRACT_END))),
  }
end

local function path(s, hinge, armLength, arm, armTop, blend, bendAt, groundLift, roadPitch)
  local a = math.rad(arm)
  local sinA, cosA = math.sin(a), math.cos(a)
  local w = blend > 0.0 and smooth((s - armLength) / blend + bendAt) or (s > armLength and 1.0 or 0.0)
  local lift = armTop * (1.0 - w)
  local road = math.rad(roadPitch or 0.0)
  local baseY, baseZ

  if s <= armLength then
    baseY, baseZ = hinge.y + s * cosA, hinge.z + s * sinA
  else
    baseY = hinge.y + armLength * cosA + (s - armLength) * math.cos(road)
    baseZ = hinge.z + armLength * sinA + (s - armLength) * math.sin(road)
  end

  return {
    y = baseY - lift * sinA,
    z = baseZ + lift * cosA + (groundLift or GROUND_LIFT) * w,
    pitch = lerp(arm, roadPitch or 0.0, w),
  }
end

function pose.netPath(s, hinge, armLength, arm, armTop, blend, groundLift, roadPitch)
  return path(s, hinge, armLength, arm, armTop, blend, CENTRED, groundLift, roadPitch)
end

function pose.netSegment(i, extend, segLen, hinge, armLength, arm, armTop, groundLift, roadPitch)
  local s = extend * (armLength + (i - 1) * segLen)

  return path(s, hinge, armLength, arm, armTop, BLEND_SEGMENTS * segLen, ENDS_AT_TIP, groundLift, roadPitch)
end

return pose
