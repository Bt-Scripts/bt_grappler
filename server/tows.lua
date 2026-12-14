local config = require 'config'
local rules = require 'server.rules'
local winch = require 'shared.winch'

local CRUISER_KEY = 'btGrappler'
local TARGET_KEY = 'btGrappled'
local TETHER_KEY = 'btTether'
local DRIVER_SEAT = -1
local MS_PER_SECOND = 1000
local MAX_STEP_SECONDS = 0.5

local tows = {}

local fitted = {}

local active = {}
local cruiserOfTarget = {}

local watcherRunning = false

local function setBag(entity, key, value)
  if not DoesEntityExist(entity) then return end

  Entity(entity).state:set(key, value, true)
end

local function driverOf(vehicle)
  if not DoesEntityExist(vehicle) then return end

  local ped = GetPedInVehicleSeat(vehicle, DRIVER_SEAT)

  if ped == 0 or not IsPedAPlayer(ped) then return end

  local src = NetworkGetEntityOwner(ped)

  if not src or src <= 0 then return end

  return src
end

function tows.notify(src, key, type)
  if not src or GetPlayerPed(src) == 0 then return end

  TriggerClientEvent('ox_lib:notify', src, { description = locale(key), type = type })
end

function tows.isFitted(entity)
  return fitted[entity] ~= nil
end

function tows.modeOf(entity)
  return fitted[entity]?.mode
end

function tows.isTowing(entity)
  return active[entity] ~= nil
end

function tows.isGrappled(entity)
  return cruiserOfTarget[entity] ~= nil
end

function tows.driverOf(entity)
  return driverOf(entity)
end

function tows.fit(entity, netId)
  fitted[entity] = { netId = netId, mode = 'stowed' }

  setBag(entity, CRUISER_KEY, { mode = 'stowed' })
end

function tows.setMode(entity, mode)
  local fit = fitted[entity]

  if not fit then return end

  fit.mode = mode

  setBag(entity, CRUISER_KEY, { mode = mode })
end

function tows.unfit(entity)
  if not fitted[entity] then return end

  fitted[entity] = nil

  setBag(entity, CRUISER_KEY, nil)
end

function tows.release(cruiser, reasonKey)
  local tow = active[cruiser]

  if not tow then return false end

  active[cruiser] = nil
  cruiserOfTarget[tow.target] = nil

  setBag(tow.target, TARGET_KEY, nil)
  setBag(tow.target, TETHER_KEY, nil)

  if fitted[cruiser] then
    fitted[cruiser].mode = 'stowed'

    setBag(cruiser, CRUISER_KEY, { mode = 'stowed' })
  end

  tows.notify(driverOf(cruiser), reasonKey, 'inform')

  lib.print.info(('released: cruiser %s, target %s (%s)'):format(tow.cruiserNet, tow.targetNet, reasonKey))

  return true
end

local function towDistance(cruiser, tow)
  if not DoesEntityExist(cruiser) or not DoesEntityExist(tow.target) then return end

  return #(GetEntityCoords(cruiser) - GetEntityCoords(tow.target))
end

local function setWinch(tow, state)
  tow.winch = state

  setBag(tow.target, TETHER_KEY, state)
end

local function needsFastTick(tow)
  return tow.winch.rate ~= 0 or not tow.winch.locked
end

local function stepWinch(tow, now, distance)
  local state = tow.winch
  local holdExpired = false

  if tow.holdAt and now - tow.holdAt > config.winch.holdTimeoutMs then
    tow.holdAt = nil
    holdExpired = true
    state = winch.stop(state)
  end

  if not (holdExpired or needsFastTick(tow)) then
    tow.lastStep = now

    return
  end

  local dt = math.min((now - tow.lastStep) / MS_PER_SECOND, MAX_STEP_SECONDS)
  local stepped, changed = winch.step(state, dt, distance, config.winch.payoutHysteresis)

  tow.lastStep = now

  if changed or holdExpired then setWinch(tow, stepped) end
end

local function snapReason(tow, now, distance)
  if not distance then
    return 'released'
  end

  if distance > config.tether.snapDistance then
    return 'snapped'
  end

  if config.tether.breakChance <= 0 then return end

  if now - tow.lastBreakCheck < config.tether.breakCheckMs then return end

  tow.lastBreakCheck = now

  if rules.breakRoll(config.tether.breakChance, math.random() * 100) then
    return 'snapped'
  end
end

local function runWatcher()
  watcherRunning = true

  CreateThread(function()
    while next(active) do
      local now = GetGameTimer()

      local ending = {}

      local fast = false

      for cruiser, tow in pairs(active) do
        local distance = towDistance(cruiser, tow)
        local reasonKey = snapReason(tow, now, distance)

        ending[cruiser] = reasonKey

        if not reasonKey then
          stepWinch(tow, now, distance)

          fast = fast or needsFastTick(tow)
        end
      end

      for cruiser, reasonKey in pairs(ending) do
        tows.release(cruiser, reasonKey)
      end

      Wait(fast and config.winch.tickMs or config.snapCheckMs)
    end

    watcherRunning = false
  end)
end

function tows.start(cruiser, target, wheel, size)
  local cruiserNet = fitted[cruiser].netId
  local targetNet = NetworkGetNetworkIdFromEntity(target)

  fitted[cruiser].mode = 'towing'

  active[cruiser] = {
    cruiserNet = cruiserNet,
    targetNet = targetNet,
    target = target,
    lastBreakCheck = GetGameTimer(),
    winch = winch.new(config.winch),
    lastStep = GetGameTimer(),
  }
  cruiserOfTarget[target] = cruiser

  setBag(target, TARGET_KEY, { by = cruiserNet, wheel = wheel, size = size })
  setBag(target, TETHER_KEY, active[cruiser].winch)
  setBag(cruiser, CRUISER_KEY, { mode = 'towing', target = targetNet })

  lib.print.info(('captured: cruiser %s, target %s, %s %s'):format(cruiserNet, targetNet, wheel, size))

  if not watcherRunning then runWatcher() end
end

function tows.winch(cruiser, action, value)
  local tow = active[cruiser]

  if not tow then return nil, 'not_towing' end

  local now = GetGameTimer()
  local state = tow.winch

  if action == 'in' or action == 'out' then
    if (action == 'in' and state.length <= state.min) or (action == 'out' and state.length >= state.max) then
      return state
    end

    if state.rate == 0 then tow.lastStep = now end

    tow.holdAt = now
    state = winch.hold(state, action, config.winch.speed)
  elseif action == 'stop' then
    tow.holdAt = nil
    state = winch.stop(state)
  elseif action == 'set' then
    tow.holdAt = nil
    tow.lastStep = now
    state = winch.setTarget(state, value, config.winch.speed)
  elseif action == 'lock' then
    state = winch.setLocked(state, value)
  else
    return nil, 'failed'
  end

  setWinch(tow, state)

  return state
end

function tows.onRemoved(entity)
  local cruiser = active[entity] and entity or cruiserOfTarget[entity]

  if cruiser then
    tows.release(cruiser, 'released')
  end

  local fit = fitted[entity]

  if not fit then return end

  fitted[entity] = nil

  lib.print.warn(('vehicle %s was deleted with a grappler fitted, the item is lost'):format(fit.netId))
end

function tows.clearAll()
  for cruiser in pairs(active) do
    tows.release(cruiser, 'released')
  end

  for entity in pairs(fitted) do
    tows.unfit(entity)
  end
end

return tows
