local config = require 'config'
local models = require 'data.models'
local geometry = require 'shared.geometry'
local rope = require 'shared.rope'
local winch = require 'shared.winch'
local tube = require 'shared.tube'
local textures = require 'client.textures'
local mount = require 'client.mount'

local tether = {}

local DrawPoly = DrawPoly
local DrawSpritePoly = DrawSpritePoly
local GetClockHours, GetClockMinutes = GetClockHours, GetClockMinutes
local GetWorldPositionOfEntityBone = GetWorldPositionOfEntityBone
local GetEntityVelocity = GetEntityVelocity
local GetGroundZFor_3dCoord = GetGroundZFor_3dCoord
local ApplyForceToEntity = ApplyForceToEntity
local sqrt, min, floor = math.sqrt, math.min, math.floor

local STATE_KEY = 'btGrappled'
local TETHER_KEY = 'btTether'
local SCAN_MS = 500
local RESOLVE_TIMEOUT_MS = 2000
local MODEL_TIMEOUT_MS = 5000
local GROUND_PROBE_UP = 1.5
local MAX_FRAME_S = 1 / 30
local EPSILON = 0.0001
local STOP_SPEED = 0.5
local UNCAPPED_SPEED = 500.0
local BRAKE_ACTION = 27
local BRAKE_MS = 10000
local FORCE_TYPE = 1
local BURST_DAMAGE = 1000.0
local ATTACH_ROTATION_ORDER = 2
local LIGHT_DIR = { x = 0.2, y = 0.28, z = 0.8 }
local AMBIENT = 0.45
local NIGHT_LEVEL = 0.3
local NIGHT_FALL_START, NIGHT_START, NIGHT_END, NIGHT_RISE_END = 20.0, 21.0, 5.0, 6.0

local tows = {}
local tethers = {}
local listeners = {}
local info = {}
local running = false

local function isTow(value)
  return type(value) == 'table' and type(value.by) == 'number' and type(value.size) == 'string'
    and geometry.wheelIndex(value.wheel) ~= nil
end

local function isBag(value)
  return type(value) == 'table' and type(value.length) == 'number' and type(value.min) == 'number'
    and type(value.max) == 'number' and type(value.rate) == 'number' and type(value.locked) == 'boolean'
end

local function storeTether(target, value)
  tethers[target] = isBag(value) and { bag = value, receivedAt = GetGameTimer() } or nil

  for i = 1, #listeners do listeners[i](target) end
end

local function slackLength(target, distance)
  local entry = tethers[target]

  if not entry then return config.winch.startLength end

  return winch.effectiveLength(entry.bag, GetGameTimer() - entry.receivedAt, distance)
end

local function deleteWrap(tow)
  if tow.wrap and DoesEntityExist(tow.wrap) then DeleteEntity(tow.wrap) end

  tow.wrap = nil
end

local function restore(tow)
  local target = tow.target

  if not tow.applied or not DoesEntityExist(target) then return end

  tow.applied = false

  SetEntityMaxSpeed(target, UNCAPPED_SPEED)
  SetVehicleHandbrake(target, false)

  if tow.engineOff then SetVehicleEngineOn(target, true, true, false) end
end

local function release(target)
  local tow = tows[target]

  if not tow then return end

  tows[target] = nil
  deleteWrap(tow)
  restore(tow)
end

local function spawnWrap(tow)
  local name = models.wrap[tow.size]

  if not name then return end

  if tow.spawning then return end

  local hash = joaat(name)

  tow.spawning = true

  CreateThread(function()
    local loaded = pcall(lib.requestModel, hash, MODEL_TIMEOUT_MS)
    local obj = loaded and CreateObjectNoOffset(hash, 0.0, 0.0, 0.0, false, false, false) or 0

    if loaded then SetModelAsNoLongerNeeded(hash) end

    tow.spawning = false

    if obj == 0 then return end

    if tows[tow.target] ~= tow or tow.wrap or not DoesEntityExist(tow.target) then return DeleteEntity(obj) end

    SetEntityCollision(obj, false, false)
    SetEntityCanBeDamaged(obj, false)
    AttachEntityToEntity(obj, tow.target, tow.boneIndex, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
      false, false, false, false, ATTACH_ROTATION_ORDER, true)

    tow.wrap = obj
  end)
end

local function resolveCruiser(tow)
  if tow.cruiser and DoesEntityExist(tow.cruiser) then return end

  tow.cruiser = nil

  if not NetworkDoesEntityExistWithNetworkId(tow.by) then return end

  local entity = NetworkGetEntityFromNetworkId(tow.by)

  if DoesEntityExist(entity) then tow.cruiser = entity end
end

local function scan()
  local origin = GetEntityCoords(cache.ped)
  local live = {}

  for target, tow in pairs(tows) do
    if not DoesEntityExist(target) then
      release(target)
      tethers[target] = nil
    else
      local distance = #(GetEntityCoords(target) - origin)

      resolveCruiser(tow)

      tow.visible = tow.cruiser ~= nil and distance <= config.drawDistance
      tow.live = tow.cruiser ~= nil
        and (tow.visible or NetworkHasControlOfEntity(target) or NetworkHasControlOfEntity(tow.cruiser))

      if not tow.visible then tow.rope = nil end

      if distance > config.propDistance then deleteWrap(tow) elseif not tow.wrap then spawnWrap(tow) end

      if tow.live then live[#live + 1] = tow end
    end
  end

  return live
end

local function strap(x1, y1, z1, x2, y2, z2, ox, oy, oz, colour)
  local ax, ay, az = x1 + ox, y1 + oy, z1 + oz
  local bx, by, bz = x1 - ox, y1 - oy, z1 - oz
  local cx, cy, cz = x2 - ox, y2 - oy, z2 - oz
  local dx, dy, dz = x2 + ox, y2 + oy, z2 + oz
  local r, g, b, a = colour[1], colour[2], colour[3], colour[4]

  DrawPoly(ax, ay, az, bx, by, bz, cx, cy, cz, r, g, b, a)
  DrawPoly(ax, ay, az, cx, cy, cz, bx, by, bz, r, g, b, a)
  DrawPoly(ax, ay, az, cx, cy, cz, dx, dy, dz, r, g, b, a)
  DrawPoly(ax, ay, az, dx, dy, dz, cx, cy, cz, r, g, b, a)
end

local function drawRibbon(points)
  local half = config.tether.radius
  local colour = config.tether.colour

  for i = 1, #points - 1 do
    local p, q = points[i], points[i + 1]
    local dx, dy = q.x - p.x, q.y - p.y
    local flat = sqrt(dx * dx + dy * dy)
    local sx, sy = half, 0.0

    if flat > EPSILON then sx, sy = -dy / flat * half, dx / flat * half end

    strap(p.x, p.y, p.z, q.x, q.y, q.z, sx, sy, 0.0, colour)
    strap(p.x, p.y, p.z, q.x, q.y, q.z, 0.0, 0.0, half, colour)
  end
end

local function normalise(v)
  local length = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)

  v.x, v.y, v.z = v.x / length, v.y / length, v.z / length
end

normalise(LIGHT_DIR)

local function lerp(a, b, t)
  return a + (b - a) * t
end

local function daylight()
  local hour = GetClockHours() + GetClockMinutes() / 60.0
  local dark = 0.0

  if hour >= NIGHT_START or hour < NIGHT_END then
    dark = 1.0
  elseif hour >= NIGHT_FALL_START then
    dark = (hour - NIGHT_FALL_START) / (NIGHT_START - NIGHT_FALL_START)
  elseif hour < NIGHT_RISE_END then
    dark = (NIGHT_RISE_END - hour) / (NIGHT_RISE_END - NIGHT_END)
  end

  return 1.0 - (1.0 - NIGHT_LEVEL) * dark
end

local function shadeRings(tow, rings)
  local shades = tow.shades or {}

  for i = 1, rings.count do
    local row = shades[i] or {}
    local normals = rings.normals[i]

    for s = 1, rings.sides do row[s] = tube.shade(normals[s], LIGHT_DIR, AMBIENT) end

    shades[i] = row
  end

  tow.shades = shades
end

local function lightFaces(tow, i, sides, level)
  local faces = tow.faces or {}
  local a, b = tow.shades[i], tow.shades[i + 1]

  for s = 1, sides do
    local n = s % sides + 1

    faces[s] = (a[s] + a[n] + b[s] + b[n]) * 0.25 * level
  end

  tow.faces = faces
end

local function drawBand(a, b, t0, t1, v0, v1, faces)
  local colour = config.tether.colour
  local r, g, blue, alpha = colour[1], colour[2], colour[3], colour[4]
  local sides = #a
  local dict, name = textures.DICT, textures.ROPE

  for s = 1, sides do
    local n = s % sides + 1
    local a0, a1, b0, b1 = a[s], a[n], b[s], b[n]
    local u0, u1 = (s - 1) / sides, s / sides
    local light = faces[s]
    local cr, cg, cb = floor(r * light + 0.5), floor(g * light + 0.5), floor(blue * light + 0.5)

    local x00, y00, z00 = lerp(a0.x, b0.x, t0), lerp(a0.y, b0.y, t0), lerp(a0.z, b0.z, t0)
    local x10, y10, z10 = lerp(a1.x, b1.x, t0), lerp(a1.y, b1.y, t0), lerp(a1.z, b1.z, t0)
    local x11, y11, z11 = lerp(a1.x, b1.x, t1), lerp(a1.y, b1.y, t1), lerp(a1.z, b1.z, t1)
    local x01, y01, z01 = lerp(a0.x, b0.x, t1), lerp(a0.y, b0.y, t1), lerp(a0.z, b0.z, t1)

    DrawSpritePoly(x00, y00, z00, x10, y10, z10, x11, y11, z11, cr, cg, cb, alpha, dict, name,
      u0, v0, 1.0, u1, v0, 1.0, u1, v1, 1.0)
    DrawSpritePoly(x00, y00, z00, x11, y11, z11, x01, y01, z01, cr, cg, cb, alpha, dict, name,
      u0, v0, 1.0, u1, v1, 1.0, u0, v1, 1.0)
  end
end

local function drawSegment(tow, i, v0, v1)
  local a, b = tow.rings.vertices[i], tow.rings.vertices[i + 1]
  local repeats = floor(v0)
  local t0, start = 0.0, v0

  while v1 > repeats + 1 and v1 - v0 > EPSILON do
    local edge = repeats + 1
    local t1 = (edge - v0) / (v1 - v0)

    drawBand(a, b, t0, t1, start - repeats, 1.0, tow.faces)
    t0, start, repeats = t1, edge, edge
  end

  drawBand(a, b, t0, 1.0, start - repeats, v1 - repeats, tow.faces)
end

local function drawTube(tow, points)
  local settings = config.tether
  local braid = settings.rope.braidLength
  local curve, count = rope.smooth(points, settings.rope.smooth, tow.curve)
  local rings = tube.rings(curve, settings.radius, settings.rope.sides, tow.rings)
  local level = daylight()
  local travelled = 0.0

  tow.curve, tow.rings = curve, rings

  shadeRings(tow, rings)

  for i = 1, count - 1 do
    local p, q = curve[i], curve[i + 1]
    local dx, dy, dz = q.x - p.x, q.y - p.y, q.z - p.z
    local v0 = travelled / braid

    travelled = travelled + sqrt(dx * dx + dy * dy + dz * dz)

    lightFaces(tow, i, rings.sides, level)
    drawSegment(tow, i, v0, travelled / braid)
  end
end

local function applyPull(tow, anchor, wheel, slack, dt, ownsTarget, ownsCruiser)
  local target, cruiser = tow.target, tow.cruiser
  local tv, cv = GetEntityVelocity(target), GetEntityVelocity(cruiser)
  local dx, dy, dz = wheel.x - anchor.x, wheel.y - anchor.y, wheel.z - anchor.z
  local distance = sqrt(dx * dx + dy * dy + dz * dz)

  if distance < EPSILON then return end

  local ux, uy, uz = dx / distance, dy / distance, dz / distance
  local separation = (tv.x - cv.x) * ux + (tv.y - cv.y) * uy + (tv.z - cv.z) * uz
  local impulse = geometry.tension(distance, slack, separation, config.tether) * dt

  if impulse <= 0.0 then return end

  if ownsTarget then
    local at = GetOffsetFromEntityGivenWorldCoords(target, wheel.x, wheel.y, wheel.z)

    ApplyForceToEntity(target, FORCE_TYPE, -ux * impulse, -uy * impulse, -uz * impulse, at.x, at.y, at.z,
      0, false, true, false, false, true)
  end

  if ownsCruiser then
    local at = mount.anchorLocal(cruiser)

    ApplyForceToEntity(cruiser, FORCE_TYPE, ux * impulse, uy * impulse, uz * impulse, at.x, at.y, at.z,
      0, false, true, false, false, true)
  end
end

local function applyLocks(tow)
  local target = tow.target

  if config.lockWheel and tow.wheelSlot then
    tow.applied = true
    SetVehicleWheelRotationSpeed(target, tow.wheelSlot, 0.0)
  end

  if config.forceHandbrake then
    tow.applied = true
    SetVehicleHandbrake(target, true)
  end

  if config.capturedMaxSpeed then
    tow.applied = true
    SetEntityMaxSpeed(target, config.capturedMaxSpeed)
  end
end

local function applyCapture(tow)
  local target = tow.target

  if config.burstTyre and not tow.burst then
    tow.burst = true
    SetVehicleTyreBurst(target, tow.wheelIndex, false, BURST_DAMAGE)
  end

  if not config.npcStop then return end

  local driver = GetPedInVehicleSeat(target, -1)

  if driver == 0 or IsPedAPlayer(driver) then return end

  if not tow.braked then
    tow.braked = true
    TaskVehicleTempAction(driver, target, BRAKE_ACTION, BRAKE_MS)
  elseif not tow.engineOff and GetEntitySpeed(target) < STOP_SPEED then
    tow.engineOff = true
    tow.applied = true
    SetVehicleEngineOn(target, false, true, true)
  end
end

local function probeGround(tow)
  local r = tow.rope
  local interior = #r.points - 2

  for _ = 1, config.tether.rope.groundProbesPerFrame do
    tow.probe = tow.probe % interior + 2

    local p = r.points[tow.probe]
    local found, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + GROUND_PROBE_UP, false)

    if found then r.ground[tow.probe] = z end
  end
end

local function drawTether(tow, anchor, wheel, slack, dt)
  local settings = config.tether.rope
  local radius = models.wrapRadius[tow.size] or models.wrapRadius.m
  local exit = geometry.tetherExit(wheel, anchor, radius)

  if not tow.rope then tow.rope = rope.new(anchor, exit, settings.segments) end

  probeGround(tow)
  rope.step(tow.rope, anchor, exit, slack, dt, settings)
  if textures.ensure() then drawTube(tow, tow.rope.points) else drawRibbon(tow.rope.points) end
end

local function step(tow, dt)
  local anchor = mount.anchorWorld(tow.cruiser)
  local wheel = GetWorldPositionOfEntityBone(tow.target, tow.boneIndex)
  local ownsTarget = NetworkHasControlOfEntity(tow.target)
  local ownsCruiser = NetworkHasControlOfEntity(tow.cruiser)
  local slack = slackLength(tow.target, #(wheel - anchor))

  if ownsTarget or ownsCruiser then applyPull(tow, anchor, wheel, slack, dt, ownsTarget, ownsCruiser) end

  if tow.visible then drawTether(tow, anchor, wheel, slack, dt) end

  if not ownsTarget then return restore(tow) end

  applyLocks(tow)
  applyCapture(tow)
end

local function run()
  if running then return end

  running = true

  CreateThread(function()
    local live = {}
    local nextScan = 0

    while next(tows) do
      local now = GetGameTimer()

      if now >= nextScan then
        live = scan()
        nextScan = now + SCAN_MS
      end

      if #live == 0 then
        Wait(SCAN_MS)
        nextScan = 0
      else
        local dt = min(GetFrameTime(), MAX_FRAME_S)

        for i = 1, #live do
          local tow = live[i]

          if tows[tow.target] == tow and tow.cruiser and DoesEntityExist(tow.cruiser) then step(tow, dt) end
        end

        Wait(0)
      end
    end

    running = false
  end)
end

local function track(target, value)
  release(target)

  if not isTow(value) then return end

  local boneIndex = GetEntityBoneIndexByName(target, value.wheel)

  if boneIndex == -1 then return end

  tows[target] = {
    target = target, by = value.by, bone = value.wheel, size = value.size,
    wheelIndex = geometry.wheelIndex(value.wheel), boneIndex = boneIndex,
    wheelSlot = geometry.wheelSlot(value.wheel, GetVehicleNumberOfWheels(target)), spawning = false,
    visible = false, live = false, probe = 1,
    applied = false, burst = false, braked = false, engineOff = false,
  }

  run()
end

local function resolveLater(bagName, key, apply)
  CreateThread(function()
    local ok, entity = pcall(lib.waitFor, function()
      local handle = GetEntityFromStateBagName(bagName)

      if handle ~= 0 then return handle end
    end, 'tethered vehicle did not stream in', RESOLVE_TIMEOUT_MS)

    if not ok then return end

    apply(entity, Entity(entity).state[key])
  end)
end

AddStateBagChangeHandler(STATE_KEY, nil, function(bagName, _, value)
  local entity = GetEntityFromStateBagName(bagName)

  if entity ~= 0 then return track(entity, value) end

  if not isTow(value) then return end

  resolveLater(bagName, STATE_KEY, track)
end)

AddStateBagChangeHandler(TETHER_KEY, nil, function(bagName, _, value)
  local entity = GetEntityFromStateBagName(bagName)

  if entity ~= 0 then return storeTether(entity, value) end

  if not isBag(value) then return end

  resolveLater(bagName, TETHER_KEY, storeTether)
end)

for _, vehicle in ipairs(GetGamePool('CVehicle')) do
  local value = Entity(vehicle).state[STATE_KEY]

  if isTow(value) then track(vehicle, value) end

  local bag = Entity(vehicle).state[TETHER_KEY]

  if isBag(bag) then storeTether(vehicle, bag) end
end

AddEventHandler('onResourceStop', function(resource)
  if resource ~= cache.resource then return end

  for target in pairs(tows) do
    release(target)
  end

  tethers = {}
end)

function tether.onChange(fn)
  listeners[#listeners + 1] = fn
end

function tether.info(cruiser)
  for target, tow in pairs(tows) do
    if tow.cruiser == cruiser and DoesEntityExist(target) then
      local anchor = mount.anchorWorld(cruiser)
      local wheel = GetWorldPositionOfEntityBone(target, tow.boneIndex)
      local distance = #(wheel - anchor)
      local entry = tethers[target]
      local bag = entry and entry.bag

      info.target = target
      info.length = slackLength(target, distance)
      info.min = bag and bag.min or config.winch.minLength
      info.max = bag and bag.max or config.winch.maxLength
      info.rate = bag and bag.rate or 0
      info.locked = bag == nil or bag.locked
      info.distance = distance

      return info
    end
  end
end

return tether
