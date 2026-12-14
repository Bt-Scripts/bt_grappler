local config = require 'config'
local geometry = require 'shared.geometry'
local mount = require 'client.mount'
local fit = require 'client.fit'
local props = require 'client.props'

local drive = {}

local STATE_KEY = 'btGrappler'
local GRAPPLED_KEY = 'btGrappled'
local DRIVER_SEAT = -1
local NET_SEARCH_RADIUS = 4.0
local NET_REFRESH_MS = 250
local DEFAULT_TYRE_RADIUS = 0.35
local WHEEL_BONES = { 'wheel_lr', 'wheel_rr' }

local SILENT_REASONS = {
  busy = true, mode = true, vehicle = true, reach = true, already = true, self = true, wheel = true, size = true,
}

local TOGGLE_MESSAGES = { deployed = 'deployed', stowed = 'stowed', release = 'released' }

local blocked = {}

for _, class in ipairs(config.blockedClasses) do
  blocked[class] = true
end

local scan = nil
local toggling = false
local nextCapture = 0

local function modeOf(vehicle)
  local bag = Entity(vehicle).state[STATE_KEY]

  return type(bag) == 'table' and bag.mode or nil
end

local function toggleFlow()
  local vehicle = cache.vehicle

  if not vehicle or cache.seat ~= DRIVER_SEAT then return end

  local previous = modeOf(vehicle)

  if not previous then return end
  if not NetworkGetEntityIsNetworked(vehicle) then return fit.notifyReason() end

  local ok, result = lib.callback.await('bt_grappler:toggle', false, NetworkGetNetworkIdFromEntity(vehicle))

  if not ok then return fit.notifyReason(result) end

  if result == 'release' then return end

  fit.notify(TOGGLE_MESSAGES[result] or 'stowed', 'inform')
end

local function toggle()
  if toggling then return end

  toggling = true

  local ok, err = pcall(toggleFlow)

  toggling = false

  if ok then return end

  lib.print.error(('grappler toggle failed: %s'):format(err))
  fit.notifyReason()
end

local function wheelInNet(cruiser, target, net)
  for i = 1, #WHEEL_BONES do
    local bone = WHEEL_BONES[i]
    local boneIndex = GetEntityBoneIndexByName(target, bone)

    if boneIndex ~= -1 then
      local world = GetWorldPositionOfEntityBone(target, boneIndex)
      local inCruiser = GetOffsetFromEntityGivenWorldCoords(cruiser, world.x, world.y, world.z)
      local slot = geometry.wheelSlot(bone, GetVehicleNumberOfWheels(target))
      local radius = slot and GetVehicleWheelTireColliderSize(target, slot) or 0.0
      local reach = radius > 0.0 and radius or DEFAULT_TYRE_RADIUS

      if geometry.inNet(inCruiser, net, reach) then return bone, reach end
    end
  end
end

local function isCandidate(cruiser, target)
  if target == cruiser or blocked[GetVehicleClass(target)] then return false end
  if GetVehicleType(target) ~= 'automobile' then return false end

  return Entity(target).state[GRAPPLED_KEY] == nil
end

local function findContact(cruiser, net)
  local centre = GetOffsetFromEntityInWorldCoords(cruiser, 0.0, net.hingeY + net.length * 0.5, net.groundZ)
  local nearby = lib.getNearbyVehicles(centre, NET_SEARCH_RADIUS, false)

  for i = 1, #nearby do
    local target = nearby[i].vehicle

    if isCandidate(cruiser, target) then
      local bone, radius = wheelInNet(cruiser, target, net)
      local closing = geometry.closingSpeed(GetEntityVelocity(cruiser), GetEntityVelocity(target))

      if bone and closing <= config.maxClosingSpeed then return { target = target, bone = bone, radius = radius } end
    end
  end
end

local function networkIdOf(vehicle)
  if not NetworkGetEntityIsNetworked(vehicle) then NetworkRegisterEntityAsNetworked(vehicle) end

  local netId = NetworkGetNetworkIdFromEntity(vehicle)

  if netId ~= 0 then return netId end
end

local function capture(cruiser, contact)
  local cruiserId = networkIdOf(cruiser)
  local targetId = networkIdOf(contact.target)

  if not cruiserId or not targetId then return end

  local size = geometry.wrapSize(contact.radius)
  local ok, reason = lib.callback.await('bt_grappler:capture', false, cruiserId, targetId, contact.bone, size)

  if ok or SILENT_REASONS[reason] then return end

  fit.notifyReason(reason)
end

local function contactLoop(token, cruiser)
  local net = nil
  local nextRefresh = 0

  while scan == token and DoesEntityExist(cruiser) do
    local now = GetGameTimer()

    if not net or now >= nextRefresh then
      net = mount.net(cruiser, props.armOf(cruiser))
      nextRefresh = now + NET_REFRESH_MS
    end

    if now >= nextCapture and GetEntitySpeed(cruiser) <= config.maxCaptureSpeed then
      local contact = findContact(cruiser, net)

      if contact then
        nextCapture = now + config.captureDebounceMs
        capture(cruiser, contact)
      end
    end

    Wait(0)
  end
end

local function evaluate(vehicle, seat, mode)
  if not vehicle or seat ~= DRIVER_SEAT or mode ~= 'deployed' then
    scan = nil

    return
  end

  if scan and scan.vehicle == vehicle then return end

  local token = { vehicle = vehicle }

  scan = token

  CreateThread(function() contactLoop(token, vehicle) end)
end

local function evaluateFor(vehicle, seat)
  evaluate(vehicle, seat, vehicle and modeOf(vehicle) or nil)
end

AddStateBagChangeHandler(STATE_KEY, nil, function(bagName, _, value)
  local entity = GetEntityFromStateBagName(bagName)

  if entity == 0 or entity ~= cache.vehicle then return end

  evaluate(entity, cache.seat, type(value) == 'table' and value.mode or nil)
end)

lib.onCache('vehicle', function(vehicle) evaluateFor(vehicle, cache.seat) end)
lib.onCache('seat', function(seat) evaluateFor(cache.vehicle, seat) end)

lib.addKeybind({
  name = 'bt_grappler',
  description = locale('keybind'),
  defaultKey = config.key,
  onPressed = toggle,
})

RegisterCommand('grappler', toggle, false)

evaluateFor(cache.vehicle, cache.seat)

AddEventHandler('onResourceStop', function(resource)
  if resource == cache.resource then scan = nil end
end)

return drive
