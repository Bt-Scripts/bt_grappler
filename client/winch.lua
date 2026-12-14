local config = require 'config'
local fit = require 'client.fit'
local tether = require 'client.tether'

local winch = {}

local STATE_KEY = 'btGrappler'
local TOWING_MODE = 'towing'
local DRIVER_SEAT = -1
local STATE_MS = 200
local LOOK_CONTROL = 19
local LOOK_AXES = { 1, 2 }
local PANEL_CONTROLS = { 24, 25, 199, 200 }
local KEY_REPEAT_MS = 300
local LOCK_DEBOUNCE_MS = 300
local KEY_BINDINGS = {
  lock = { name = 'bt_grappler_lock', default = config.winch.lockKey },
  reelIn = { name = 'bt_grappler_reel_in', default = config.winch.reelInKey },
  payOut = { name = 'bt_grappler_pay_out', default = config.winch.payOutKey },
}
local DEAD_REASONS = { not_towing = true, not_driver = true, vehicle = true }

local panel = nil
local typing = false
local looking = false
local keyHold = nil
local lastLockAt = 0
local towingSeen = {}

local function modeOf(vehicle)
  local bag = Entity(vehicle).state[STATE_KEY]

  return type(bag) == 'table' and bag.mode or nil
end

local function close()
  if not panel then return end

  panel = nil
  typing = false
  looking = false

  SendNUIMessage({ action = 'close' })
  SetNuiFocus(false, false)
  SetNuiFocusKeepInput(false)
end

local function sendState(cruiser)
  local info = tether.info(cruiser)

  if not info then return false end

  SendNUIMessage({
    action = 'state',
    data = {
      length = info.length, min = info.min, max = info.max, distance = info.distance,
      locked = info.locked, rate = info.rate, speed = config.winch.speed,
    },
  })

  return true
end

local function disablePanelControls()
  for i = 1, #PANEL_CONTROLS do DisableControlAction(0, PANEL_CONTROLS[i], true) end

  if not looking then
    for i = 1, #LOOK_AXES do DisableControlAction(0, LOOK_AXES[i], true) end
  end

  if typing then DisableAllControlActions(0) end
end

local function setLooking(active)
  if looking == active then return end

  looking = active

  SendNUIMessage({ action = 'look', data = { active = active } })
  SetNuiFocus(not active, not active)
  SetNuiFocusKeepInput(not active)
end

local function panelLoop(token)
  local cruiser = token.cruiser
  local nextState = 0

  while panel == token do
    DisableControlAction(0, LOOK_CONTROL, true)

    if not typing then setLooking(IsDisabledControlPressed(0, LOOK_CONTROL)) end

    disablePanelControls()

    local now = GetGameTimer()

    if now >= nextState then
      nextState = now + STATE_MS

      if not DoesEntityExist(cruiser) or modeOf(cruiser) ~= TOWING_MODE then
        close()
      else
        sendState(cruiser)
      end
    end

    Wait(0)
  end
end

local function drivenCruiser()
  local vehicle = cache.vehicle

  if not vehicle or cache.seat ~= DRIVER_SEAT or modeOf(vehicle) ~= TOWING_MODE then return end

  return vehicle
end

local function winchAction(action, value)
  local cruiser = drivenCruiser()

  if not cruiser then return false, 'not_towing' end

  if action == 'lock' and value == nil then
    local now = GetGameTimer()

    if now - lastLockAt < LOCK_DEBOUNCE_MS then return true end

    local info = tether.info(cruiser)

    if not info then return false, 'busy' end

    lastLockAt = now
    value = not info.locked
  end

  if not NetworkGetEntityIsNetworked(cruiser) then return false, 'vehicle' end

  local ok, reason = lib.callback.await('bt_grappler:winch', false, NetworkGetNetworkIdFromEntity(cruiser), action,
    value)

  if ok then
    if action == 'release' and panel then close() end

    return true
  end

  if reason ~= 'busy' then fit.notifyReason(reason) end
  if DEAD_REASONS[reason] and panel then close() end

  return false, reason
end

local function startKeyHold(direction)
  if (keyHold and keyHold.direction == direction) or not drivenCruiser() then return end

  local token = { direction = direction }

  keyHold = token

  CreateThread(function()
    while keyHold == token and drivenCruiser() do
      local ok, reason = winchAction(direction)

      if not ok and reason ~= 'busy' then break end

      Wait(KEY_REPEAT_MS)
    end

    if keyHold == token then keyHold = nil end
  end)
end

local function stopKeyHold(direction)
  local token = keyHold

  if not token or (direction and token.direction ~= direction) then return end

  keyHold = nil
  winchAction('stop')
end

local function localeStrings()
  return {
    title = locale('winch_title'), length = locale('winch_length'), distance = locale('winch_distance'),
    locked = locale('winch_locked'), free = locale('winch_free'), reelIn = locale('reel_in'),
    payOut = locale('pay_out'), setLength = locale('set_length'), set = locale('set'),
    release = locale('release_button'), close = locale('close'), lookHint = locale('look_hint'),
  }
end

local function currentKeys()
  local keys = {}

  for id, binding in pairs(KEY_BINDINGS) do
    local button = GetControlInstructionalButton(0, joaat('+' .. binding.name) | 0x80000000, true)

    keys[id] = type(button) == 'string' and button:match('^t_(.+)$') or binding.default
  end

  return keys
end

local function openPanel(vehicle)
  local token = { cruiser = vehicle }

  panel = token
  looking = false

  if keyHold then
    keyHold = nil

    CreateThread(function() winchAction('stop') end)
  end

  SendNUIMessage({ action = 'open', data = { locale = localeStrings(), keys = currentKeys() } })
  SetNuiFocus(true, true)
  SetNuiFocusKeepInput(true)
  sendState(vehicle)

  CreateThread(function() panelLoop(token) end)
end

local function open()
  local vehicle = cache.vehicle

  if not vehicle or cache.seat ~= DRIVER_SEAT then return end

  local mode = modeOf(vehicle)

  if not mode then return end
  if mode ~= TOWING_MODE then return fit.notifyReason('not_towing') end

  openPanel(vehicle)
end

local function toggle()
  if panel then return close() end

  open()
end

RegisterNUICallback('winch', function(data, cb)
  if not panel or type(data) ~= 'table' or type(data.action) ~= 'string' then
    return cb({ ok = false, reason = 'failed' })
  end

  local ran, ok, reason = pcall(winchAction, data.action, data.value)

  if not ran then
    lib.print.error(('grappler winch request failed: %s'):format(ok))
    fit.notifyReason()

    return cb({ ok = false, reason = 'failed' })
  end

  cb({ ok = ok, reason = reason })
end)

RegisterNUICallback('close', function(_, cb)
  close()
  cb({ ok = true })
end)

RegisterNUICallback('typing', function(data, cb)
  typing = panel ~= nil and type(data) == 'table' and data.active == true
  cb({ ok = true })
end)

tether.onChange(function()
  if panel then sendState(panel.cruiser) end
end)

local function isDriverOf(vehicle)
  return vehicle and vehicle ~= 0 and GetPedInVehicleSeat(vehicle, DRIVER_SEAT) == cache.ped or false
end

local function tryAutoOpen(vehicle, mode)
  if not config.winch.autoOpen or panel or not isDriverOf(vehicle) then return end
  if (mode or modeOf(vehicle)) ~= TOWING_MODE then return end

  openPanel(vehicle)
end

lib.onCache('seat', function(seat)
  if panel and seat ~= DRIVER_SEAT then return close() end

  if seat == DRIVER_SEAT then tryAutoOpen(GetVehiclePedIsIn(cache.ped, false)) end
end)

lib.onCache('vehicle', function(vehicle)
  if panel and vehicle ~= panel.cruiser then return close() end

  tryAutoOpen(vehicle)
end)

AddStateBagChangeHandler(STATE_KEY, nil, function(bagName, _, value)
  local isTowing = type(value) == 'table' and value.mode == TOWING_MODE
  local wasTowing = towingSeen[bagName]

  towingSeen[bagName] = isTowing or nil

  if not isTowing and not panel then return end

  local entity = GetEntityFromStateBagName(bagName)

  if entity == 0 then return end

  if isTowing then
    if not wasTowing then tryAutoOpen(entity, TOWING_MODE) end
  elseif panel and entity == panel.cruiser then
    close()
  end
end)

lib.addKeybind({
  name = 'bt_grappler_winch',
  description = locale('winch_key'),
  defaultKey = config.winch.key,
  onPressed = toggle,
})

lib.addKeybind({
  name = KEY_BINDINGS.lock.name,
  description = locale('lock_key'),
  defaultKey = KEY_BINDINGS.lock.default,
  onPressed = function()
    if drivenCruiser() then winchAction('lock') end
  end,
})

lib.addKeybind({
  name = KEY_BINDINGS.reelIn.name,
  description = locale('reel_in_key'),
  defaultKey = KEY_BINDINGS.reelIn.default,
  onPressed = function() startKeyHold('in') end,
  onReleased = function() stopKeyHold('in') end,
})

lib.addKeybind({
  name = KEY_BINDINGS.payOut.name,
  description = locale('pay_out_key'),
  defaultKey = KEY_BINDINGS.payOut.default,
  onPressed = function() startKeyHold('out') end,
  onReleased = function() stopKeyHold('out') end,
})

RegisterCommand('tether', toggle, false)

AddEventHandler('onResourceStop', function(resource)
  if resource == cache.resource then close() end
end)

return winch
