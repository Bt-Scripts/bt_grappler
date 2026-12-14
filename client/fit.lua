local config = require 'config'
local mount = require 'client.mount'

local fit = {}

local STATE_KEY = 'btGrappler'
local REMOVE_OPTION = 'bt_grappler:remove'
local REMOVE_REACH_SLACK = 1.5
local SEARCH_SLACK = 4.0
local TURN_MS = 500
local PROGRESS_ANIM = { dict = 'mini@repair', clip = 'fixing_a_ped' }
local PROGRESS_DISABLE = { move = true, car = true, combat = true }

local REASON_KEYS = {
  no_vehicle = 'no_vehicle', vehicle = 'no_vehicle', already = 'already', not_fitted = 'not_fitted',
  vehicle_type = 'vehicle_type', job = 'job', reach = 'reach', busy = 'busy', carry = 'carry', towing = 'towing',
  not_driver = 'not_driver', item = 'item', on_foot = 'on_foot', not_towing = 'not_towing',
}

local blocked = {}

for _, class in ipairs(config.blockedClasses) do
  blocked[class] = true
end

local busy = false

function fit.notify(key, kind)
  lib.notify({ description = locale(key), type = kind })
end

function fit.notifyReason(reason)
  fit.notify(REASON_KEYS[reason] or 'failed', 'error')
end

local function isFitted(vehicle)
  return type(Entity(vehicle).state[STATE_KEY]) == 'table'
end

local function mountDistance(vehicle)
  return #(mount.originWorld(vehicle) - GetEntityCoords(cache.ped))
end

local function findVehicle()
  local coords = GetEntityCoords(cache.ped)
  local nearby = lib.getNearbyVehicles(coords, config.fitDistance + SEARCH_SLACK, false)
  local best, bestDistance = nil, config.fitDistance

  for i = 1, #nearby do
    local vehicle = nearby[i].vehicle
    local distance = mountDistance(vehicle)

    if distance <= bestDistance then best, bestDistance = vehicle, distance end
  end

  return best
end

local function progress(duration, label)
  return lib.progressCircle({
    duration = duration,
    label = locale(label),
    position = 'bottom',
    useWhileDead = false,
    canCancel = true,
    disable = PROGRESS_DISABLE,
    anim = PROGRESS_ANIM,
  })
end

local function facePoint(coords)
  TaskTurnPedToFaceCoord(cache.ped, coords.x, coords.y, coords.z, TURN_MS)
  Wait(TURN_MS)
end

local function netIdOf(vehicle)
  if not DoesEntityExist(vehicle) or not NetworkGetEntityIsNetworked(vehicle) then return end

  return NetworkGetNetworkIdFromEntity(vehicle)
end

local function finish(callback, vehicle, successKey)
  local netId = netIdOf(vehicle)

  if not netId then return fit.notify('no_vehicle', 'error') end

  local ok, reason = lib.callback.await(callback, false, netId)

  if ok then return fit.notify(successKey, 'success') end

  fit.notifyReason(reason)
end

local function fitFlow()
  if cache.vehicle then return fit.notify('on_foot', 'error') end

  local vehicle = findVehicle()

  if not vehicle then return fit.notify('no_vehicle', 'error') end
  if isFitted(vehicle) then return fit.notify('already', 'error') end
  if blocked[GetVehicleClass(vehicle)] then return fit.notify('vehicle_type', 'error') end

  exports.ox_inventory:closeInventory()
  facePoint(mount.originWorld(vehicle))

  if not progress(config.fitMs, 'fitting') then return end

  finish('bt_grappler:fit', vehicle, 'fitted')
end

local function removeFlow(entity)
  facePoint(mount.originWorld(entity))

  if not progress(config.removeMs, 'removing') then return end

  finish('bt_grappler:remove', entity, 'removed')
end

local function runFlow(flow, ...)
  if busy then return fit.notifyReason('busy') end

  busy = true

  local args = { ... }

  CreateThread(function()
    local ok, err = pcall(flow, table.unpack(args))

    busy = false

    if ok then return end

    lib.print.error(('grappler flow failed: %s'):format(err))
    fit.notifyReason()
  end)
end

exports('useItem', function()
  runFlow(fitFlow)
end)

local function canRemove(entity)
  if cache.vehicle or busy then return false end

  return isFitted(entity) and mountDistance(entity) <= config.fitDistance + REMOVE_REACH_SLACK
end

local function registerTarget()
  local groups = config.jobs and #config.jobs > 0 and config.jobs or nil

  exports.ox_target:addGlobalVehicle({
    {
      name = REMOVE_OPTION,
      icon = 'fas fa-wrench',
      label = locale('target_remove'),
      distance = config.fitDistance + REMOVE_REACH_SLACK,
      groups = groups,
      canInteract = canRemove,
      onSelect = function(data) runFlow(removeFlow, data.entity) end,
    },
  })
end

if GetResourceState('ox_target') == 'started' then registerTarget() end

AddEventHandler('onClientResourceStart', function(resource)
  if resource == 'ox_target' then registerTarget() end
end)

AddEventHandler('onResourceStop', function(resource)
  if resource ~= cache.resource then return end

  if GetResourceState('ox_target') == 'started' then exports.ox_target:removeGlobalVehicle({ REMOVE_OPTION }) end
end)

return fit
