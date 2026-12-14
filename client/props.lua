local config = require 'config'
local models = require 'data.models'
local mount = require 'client.mount'
local pose = require 'shared.grappler_pose'

local props = {}

local STATE_KEY = 'btGrappler'
local TICK_MS = 500
local RESOLVE_TIMEOUT_MS = 2000
local MODEL_TIMEOUT_MS = 5000
local FOLLOW_EPSILON = 0.15
local MAX_ROAD_PITCH = 20.0
local PROBE_UP = 1.0
local MS_PER_SECOND = 1000.0
local EXTENDED_EPSILON = 0.001
local ATTACH_BONE = 0
local ROTATION_ORDER = 2
local STOWED_ARM = 90.0
local RETRACTED = 0.0
local EXTENDED = 1.0
local DEPLOY_SOUND = { name = 'Beep_Red', set = 'DLC_HEIST_HACKING_SNAKE_SOUNDS' }
local LAND_SOUND = { name = 'CLICK_BACK', set = 'WEB_NAVIGATION_SOUNDS_PHONE' }
local PROP_KEYS = { 'bar', 'armLeft', 'armRight' }

local MODES = { stowed = true, deployed = true, towing = true }

local tracked = {}
local ticking = false
local animating = false
local following = false

local function isFitted(value)
  return type(value) == 'table' and MODES[value.mode] == true
end

local function loadModel(name)
  local hash = joaat(name)
  local ok = pcall(lib.requestModel, hash, MODEL_TIMEOUT_MS)

  if not ok then return end

  return hash
end

local function spawnProp(name, coords)
  local hash = loadModel(name)

  if not hash then return end

  local obj = CreateObjectNoOffset(hash, coords.x, coords.y, coords.z, false, false, false)

  SetModelAsNoLongerNeeded(hash)

  if obj == 0 then return end

  SetEntityCollision(obj, false, false)
  SetEntityCanBeDamaged(obj, false)

  return obj
end

local function attachBar(bar, vehicle)
  local m = mount.of(vehicle)

  AttachEntityToEntity(bar, vehicle, ATTACH_BONE, m.offset.x, m.offset.y, m.offset.z, m.rot.x, m.rot.y, m.rot.z,
    false, false, false, false, ROTATION_ORDER, true)
end

local function attachArms(entry)
  local hinge = models.hinge
  local pitch = pose.armAttachPitch(entry.pose.arm)

  AttachEntityToEntity(entry.armLeft, entry.bar, ATTACH_BONE, -models.armX, hinge.y, hinge.z, pitch, 0.0, 0.0,
    false, false, false, false, ROTATION_ORDER, true)
  AttachEntityToEntity(entry.armRight, entry.bar, ATTACH_BONE, models.armX, hinge.y, hinge.z, pitch, 0.0, 0.0,
    false, false, false, false, ROTATION_ORDER, true)
end

local function attachNet(entry)
  local visible = entry.mode ~= 'towing' and entry.pose.extend >= config.netShowAt

  for i = 1, #entry.segments do
    local segment = entry.segments[i]
    local at = pose.netSegment(i, entry.pose.extend, models.netSegmentLength, models.hinge, models.armLength,
      entry.pose.arm, models.armTop, config.netGroundLift, entry.roadPitch)

    AttachEntityToEntity(segment, entry.bar, ATTACH_BONE, 0.0, at.y, at.z, at.pitch, 0.0, 0.0,
      false, false, false, false, ROTATION_ORDER, true)
    SetEntityVisible(segment, visible, false)
  end
end

local function attachMoving(entry)
  attachArms(entry)
  attachNet(entry)
end

local function targetPose(vehicle, mode)
  if mode == 'stowed' then return { arm = STOWED_ARM, extend = RETRACTED } end
  if mode == 'towing' then return { arm = config.towingArmsPitch, extend = RETRACTED } end

  return { arm = mount.deployedArm(vehicle), extend = EXTENDED }
end

local function deleteProps(entry)
  for i = 1, #PROP_KEYS do
    local key = PROP_KEYS[i]

    if entry[key] then
      if DoesEntityExist(entry[key]) then DeleteEntity(entry[key]) end

      entry[key] = nil
    end
  end

  for i = #entry.segments, 1, -1 do
    if DoesEntityExist(entry.segments[i]) then DeleteEntity(entry.segments[i]) end

    entry.segments[i] = nil
  end

  entry.startedAt = nil
  entry.roadPitch = 0.0
  entry.groundTip, entry.groundFront = nil, nil
  entry.followArm, entry.followPitch = nil, nil
end

local function startMove(entry, to, durationMs)
  entry.from = entry.pose
  entry.to = to
  entry.durationMs = durationMs
  entry.landing = entry.from.extend < EXTENDED and to.extend >= EXTENDED
  entry.startedAt = GetGameTimer()
end

local function playSound(vehicle, sound)
  if not config.sounds or cache.vehicle ~= vehicle then return end

  PlaySoundFrontend(-1, sound.name, sound.set, true)
end

local function moveFrame(vehicle, entry, now)
  local t = math.min((now - entry.startedAt) / entry.durationMs, 1.0)

  entry.pose = pose.at(entry.from, entry.to, t)

  if entry.landing and entry.pose.extend >= EXTENDED - EXTENDED_EPSILON then
    entry.landing = false

    playSound(vehicle, LAND_SOUND)
  end

  attachMoving(entry)

  if t < 1.0 then return end

  entry.startedAt = nil
end

local function animate()
  if animating then return end

  animating = true

  CreateThread(function()
    local busy = true

    while busy do
      busy = false

      local now = GetGameTimer()

      for vehicle, entry in pairs(tracked) do
        if entry.startedAt then
          if DoesEntityExist(vehicle) and entry.bar then moveFrame(vehicle, entry, now) else entry.startedAt = nil end

          busy = busy or entry.startedAt ~= nil
        end
      end

      if busy then Wait(0) end
    end

    animating = false
  end)
end

local function spawnAll(entry, coords)
  entry.bar = spawnProp(models.bar, coords)
  entry.armLeft = entry.bar and spawnProp(models.arm, coords)
  entry.armRight = entry.armLeft and spawnProp(models.arm, coords)

  for i = 1, #models.netSegments do
    if not entry.armRight then break end

    entry.segments[i] = spawnProp(models.netSegments[i], coords)

    if not entry.segments[i] then break end
  end

  if entry.armRight and #entry.segments == #models.netSegments then return true end

  deleteProps(entry)

  return false
end

local function spawnEntry(vehicle, entry)
  if not spawnAll(entry, GetEntityCoords(vehicle)) then return end

  attachBar(entry.bar, vehicle)
  entry.pose = targetPose(vehicle, entry.mode)
  attachMoving(entry)
end

local function setMode(vehicle, entry, mode)
  if entry.mode == mode then return end

  local previous = entry.mode

  entry.mode = mode

  if mode == 'deployed' and previous ~= 'deployed' then playSound(vehicle, DEPLOY_SOUND) end

  if not entry.bar then return end

  if mode == 'deployed' then
    entry.roadPitch = 0.0
    entry.followArm, entry.followPitch = nil, nil
  end

  startMove(entry, targetPose(vehicle, mode), config.deployMs)
  attachNet(entry)
  animate()

  if mode == 'deployed' then follow() end
end

local function groundUnder(bar, y, z)
  local world = GetOffsetFromEntityInWorldCoords(bar, 0.0, y, z)
  local found, groundZ = GetGroundZFor_3dCoord(world.x, world.y, world.z + PROBE_UP, false)

  if not found then return end

  return GetOffsetFromEntityGivenWorldCoords(bar, world.x, world.y, groundZ)
end

local function probeGround(entry)
  local hinge = models.hinge
  local a = math.rad(entry.pose.arm)
  local tipY, tipZ = hinge.y + models.armLength * math.cos(a), hinge.z + models.armLength * math.sin(a)

  entry.groundTip = groundUnder(entry.bar, tipY, tipZ) or entry.groundTip
  entry.groundFront = groundUnder(entry.bar, tipY + models.netLength, tipZ) or entry.groundFront

  return entry.groundTip ~= nil and entry.groundFront ~= nil
end

local function followFrame(entry, dtMs)
  if not probeGround(entry) then return end

  local tip, front = entry.groundTip, entry.groundFront
  local arm = pose.armForGround(models.hinge, models.armLength, tip.z, config.armTipClearance)
  local pitch = pose.roadPitch(front.y - tip.y, front.z - tip.z, MAX_ROAD_PITCH)

  entry.followArm = pose.follow(entry.followArm or arm, arm, dtMs, config.followEaseMs)
  entry.followPitch = pose.follow(entry.followPitch or pitch, pitch, dtMs, config.followEaseMs)

  if entry.startedAt then
    entry.to = { arm = entry.followArm, extend = entry.to.extend }
    entry.roadPitch = entry.followPitch

    return
  end

  if math.abs(entry.followArm - entry.pose.arm) <= FOLLOW_EPSILON
    and math.abs(entry.followPitch - entry.roadPitch) <= FOLLOW_EPSILON then return end

  entry.pose = { arm = entry.followArm, extend = entry.pose.extend }
  entry.roadPitch = entry.followPitch
  attachMoving(entry)
end

local function isFollowing(vehicle, entry, origin)
  return entry.mode == 'deployed' and entry.bar ~= nil and DoesEntityExist(vehicle)
    and #(GetEntityCoords(vehicle) - origin) <= config.followDistance
end

local function follow()
  if following then return end

  following = true

  CreateThread(function()
    local busy = true

    while busy do
      busy = false

      local origin = GetEntityCoords(cache.ped)
      local dtMs = GetFrameTime() * MS_PER_SECOND

      for vehicle, entry in pairs(tracked) do
        if isFollowing(vehicle, entry, origin) then
          followFrame(entry, dtMs)

          busy = true
        end
      end

      if busy then Wait(0) end
    end

    following = false
  end)
end

function props.armOf(vehicle)
  local entry = tracked[vehicle]

  if not entry or entry.mode ~= 'deployed' or not entry.bar then return end

  return entry.pose.arm
end

local function tickVehicle(vehicle, entry, origin)
  if not DoesEntityExist(vehicle) then
    deleteProps(entry)
    tracked[vehicle] = nil

    return
  end

  local distance = #(GetEntityCoords(vehicle) - origin)

  if distance > config.propDistance then return deleteProps(entry) end

  if not entry.bar then spawnEntry(vehicle, entry) end

  if entry.mode == 'deployed' and entry.bar and distance <= config.followDistance then follow() end
end

local function startTicking()
  if ticking then return end

  ticking = true

  CreateThread(function()
    while next(tracked) do
      local origin = GetEntityCoords(cache.ped)

      for vehicle, entry in pairs(tracked) do
        tickVehicle(vehicle, entry, origin)
      end

      Wait(TICK_MS)
    end

    ticking = false
  end)
end

local function track(vehicle, value)
  local entry = tracked[vehicle]

  if not isFitted(value) then
    if entry then deleteProps(entry) end

    tracked[vehicle] = nil

    return
  end

  if entry then return setMode(vehicle, entry, value.mode) end

  local rest = { arm = STOWED_ARM, extend = RETRACTED }

  tracked[vehicle] = {
    mode = value.mode, pose = rest, from = rest, to = rest, segments = {},
    landing = false, durationMs = config.deployMs, roadPitch = 0.0,
  }
  startTicking()
end

local function resolveLater(bagName)
  CreateThread(function()
    local ok, entity = pcall(lib.waitFor, function()
      local handle = GetEntityFromStateBagName(bagName)

      if handle ~= 0 then return handle end
    end, 'grappler vehicle did not stream in', RESOLVE_TIMEOUT_MS)

    if not ok then return end

    track(entity, Entity(entity).state[STATE_KEY])
  end)
end

AddStateBagChangeHandler(STATE_KEY, nil, function(bagName, _, value)
  local entity = GetEntityFromStateBagName(bagName)

  if entity ~= 0 then return track(entity, value) end

  if not isFitted(value) then return end

  resolveLater(bagName)
end)

for _, vehicle in ipairs(GetGamePool('CVehicle')) do
  local value = Entity(vehicle).state[STATE_KEY]

  if isFitted(value) then track(vehicle, value) end
end

AddEventHandler('onResourceStop', function(resource)
  if resource ~= cache.resource then return end

  for _, entry in pairs(tracked) do
    deleteProps(entry)
  end

  tracked = {}
end)

return props
