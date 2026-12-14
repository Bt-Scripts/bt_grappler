if not lib.checkDependency('ox_lib', '3.39.0', true) then return end

local config = require 'config'
local rules = require 'server.rules'
local tows = require 'server.tows'

local COOLDOWN_MS = 1000
local ENTITY_TYPE_VEHICLE = 2
local DRIVER_SEAT = -1
local WINCH_WINDOW_MS = 1000
local WINCH_MAX_CALLS = 20
local INTERACT_REACH = config.fitDistance + 6.0

local lastRequestAt = { fit = {}, remove = {}, toggle = {}, capture = {} }

local winchWindow = {}

local function isBusy(kind, src)
  local now = GetGameTimer()
  local last = lastRequestAt[kind]

  if rules.onCooldown(last[src], now, COOLDOWN_MS) then return true end

  last[src] = now

  return false
end

local function isWinchLimited(src)
  local now = GetGameTimer()
  local window = winchWindow[src]

  if not window or now - window.startedAt >= WINCH_WINDOW_MS then
    winchWindow[src] = { startedAt = now, count = 1 }

    return false
  end

  window.count = window.count + 1

  return window.count > WINCH_MAX_CALLS
end

local function hasJob(src)
  if not config.jobs or #config.jobs == 0 then return true end

  return rules.groupsAllowed(exports.ox_inventory:GetInventory(src)?.player?.groups, config.jobs)
end

local function vehicleFromNet(netId)
  if type(netId) ~= 'number' then return end

  local entity = NetworkGetEntityFromNetworkId(netId)

  if entity == 0 or GetEntityType(entity) ~= ENTITY_TYPE_VEHICLE then return end

  return entity
end

local function vehicleInReach(src, netId, reach)
  local entity = vehicleFromNet(netId)

  if not entity then
    return nil, 'vehicle'
  end

  if not rules.withinReach(GetEntityCoords(GetPlayerPed(src)), GetEntityCoords(entity), reach) then
    return nil, 'reach'
  end

  return entity
end

local function isDriver(src, vehicle)
  local ped = GetPlayerPed(src)

  return ped ~= 0 and GetPedInVehicleSeat(vehicle, DRIVER_SEAT) == ped
end

lib.callback.register('bt_grappler:fit', function(src, netId)
  if isBusy('fit', src) then
    return false, 'busy'
  end

  if not hasJob(src) then
    return false, 'job'
  end

  local entity, reason = vehicleInReach(src, netId, INTERACT_REACH)

  if not entity then
    return false, reason
  end

  if not rules.vehicleAllowed(GetVehicleType(entity)) then
    return false, 'vehicle_type'
  end

  if tows.isFitted(entity) then
    return false, 'already'
  end

  if not exports.ox_inventory:RemoveItem(src, config.item, 1) then
    return false, 'item'
  end

  tows.fit(entity, netId)

  return true
end)

lib.callback.register('bt_grappler:remove', function(src, netId)
  if isBusy('remove', src) then
    return false, 'busy'
  end

  if not hasJob(src) then
    return false, 'job'
  end

  local entity, reason = vehicleInReach(src, netId, INTERACT_REACH)

  if not entity then
    return false, reason
  end

  if not tows.isFitted(entity) then
    return false, 'not_fitted'
  end

  if not exports.ox_inventory:AddItem(src, config.item, 1) then
    return false, 'carry'
  end

  tows.release(entity, 'released')
  tows.unfit(entity)

  return true
end)

lib.callback.register('bt_grappler:toggle', function(src, netId)
  if isBusy('toggle', src) then
    return false, 'busy'
  end

  if not hasJob(src) then
    return false, 'job'
  end

  local entity = vehicleFromNet(netId)

  if not entity then
    return false, 'vehicle'
  end

  if not isDriver(src, entity) then
    return false, 'not_driver'
  end

  local mode = tows.modeOf(entity)

  if not mode then
    return false, 'not_fitted'
  end

  local nextMode = rules.nextMode(mode)

  if nextMode == 'release' then
    tows.release(entity, 'released')

    return true, 'release'
  end

  if not nextMode then
    return false, 'failed'
  end

  tows.setMode(entity, nextMode)

  return true, nextMode
end)

lib.callback.register('bt_grappler:winch', function(src, cruiserNet, action, value)
  if isWinchLimited(src) then
    return false, 'busy'
  end

  if type(cruiserNet) ~= 'number' or type(action) ~= 'string' or not rules.validWinchAction(action, value) then
    return false, 'failed'
  end

  if not hasJob(src) then
    return false, 'job'
  end

  local cruiser = vehicleFromNet(cruiserNet)

  if not cruiser then
    return false, 'vehicle'
  end

  if not isDriver(src, cruiser) then
    return false, 'not_driver'
  end

  if not tows.isTowing(cruiser) then
    return false, 'not_towing'
  end

  if action == 'release' then
    tows.release(cruiser, 'released')

    return true
  end

  local bag, reason = tows.winch(cruiser, action, value)

  if not bag then
    return false, reason
  end

  return true, bag
end)

lib.callback.register('bt_grappler:capture', function(src, cruiserNet, targetNet, wheel, size)
  if isBusy('capture', src) then
    return false, 'busy'
  end

  if not hasJob(src) then
    return false, 'job'
  end

  local cruiser = vehicleFromNet(cruiserNet)
  local target = vehicleFromNet(targetNet)

  if not cruiser or not target then
    return false, 'vehicle'
  end

  if not isDriver(src, cruiser) then
    return false, 'not_driver'
  end

  local mode = tows.modeOf(cruiser)

  if not mode then
    return false, 'not_fitted'
  end

  local ok, reason = rules.canCapture({
    mode = mode,
    sameEntity = cruiser == target,
    targetType = GetVehicleType(target),
    targetGrappled = tows.isGrappled(target),
    targetTowing = tows.isTowing(target),
    distance = #(GetEntityCoords(cruiser) - GetEntityCoords(target)),
    reach = config.captureReach,
    wheel = wheel,
    size = size,
  })

  if not ok then
    return false, reason
  end

  local targetDriver = tows.driverOf(target)

  tows.start(cruiser, target, wheel, size)

  tows.notify(src, 'captured', 'success')

  if targetDriver and targetDriver ~= src then
    tows.notify(targetDriver, 'captured_target', 'error')
  end

  return true
end)

exports('release', function(cruiserNetId)
  local cruiser = vehicleFromNet(cruiserNetId)

  if not cruiser then return false end

  return tows.release(cruiser, 'released')
end)

exports('isFitted', function(netId)
  local entity = vehicleFromNet(netId)

  return entity ~= nil and tows.isFitted(entity)
end)

AddEventHandler('entityRemoved', function(entity)
  tows.onRemoved(entity)
end)

AddEventHandler('playerDropped', function()
  local src = source

  for _, byPlayer in pairs(lastRequestAt) do
    byPlayer[src] = nil
  end

  winchWindow[src] = nil
end)

AddEventHandler('onResourceStop', function(resource)
  if resource ~= cache.resource then return end

  tows.clearAll()
end)
