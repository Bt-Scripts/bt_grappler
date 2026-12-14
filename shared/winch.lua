local winch = {}

local CHANGE_EPSILON = 0.01
local CLEAR = {}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end

  return v
end

local function with(state, changes)
  local copy = {}

  for k, v in pairs(state) do copy[k] = v end

  for k, v in pairs(changes) do
    if v == CLEAR then
      copy[k] = nil
    else
      copy[k] = v
    end
  end

  return copy
end

function winch.new(cfg)
  return {
    length = clamp(cfg.startLength, cfg.minLength, cfg.maxLength),
    locked = cfg.startLocked ~= false,
    rate = 0,
    target = nil,
    min = cfg.minLength,
    max = cfg.maxLength,
  }
end

function winch.stop(state)
  return with(state, { rate = 0, target = CLEAR })
end

function winch.hold(state, direction, speed)
  if direction == 'in' then
    return with(state, { rate = -speed, target = state.min })
  end

  if direction == 'out' then
    return with(state, { rate = speed, target = state.max })
  end

  return winch.stop(state)
end

function winch.setTarget(state, length, speed)
  local target = clamp(length, state.min, state.max)

  if target == state.length then return winch.stop(state) end

  return with(state, { rate = target > state.length and speed or -speed, target = target })
end

function winch.setLocked(state, locked)
  return with(state, { locked = locked })
end

local function hasArrived(state, length)
  if state.rate > 0 then
    return length >= state.max or (state.target ~= nil and length >= state.target)
  end

  return length <= state.min or (state.target ~= nil and length <= state.target)
end

function winch.step(state, dt, distance, hysteresis)
  local result = state

  if state.rate ~= 0 then
    local length = clamp(state.length + state.rate * dt, state.min, state.max)

    result = with(state, { length = length })

    if hasArrived(state, length) then
      local stopAt = state.target and clamp(state.target, state.min, state.max) or length

      result = with(result, { length = stopAt, rate = 0, target = CLEAR })
    end
  end

  if not result.locked and result.rate >= 0 and distance and distance > result.length + hysteresis then
    result = with(result, { length = math.min(distance, result.max) })
  end

  local changed = math.abs(result.length - state.length) >= CHANGE_EPSILON
    or result.rate ~= state.rate
    or result.target ~= state.target
    or result.locked ~= state.locked

  return result, changed
end

function winch.effectiveLength(bag, elapsedMs, distance)
  local length = bag.length

  if bag.rate ~= 0 then
    length = clamp(bag.length + bag.rate * math.max(elapsedMs, 0) / 1000, bag.min, bag.max)

    if bag.target then
      length = bag.rate > 0 and math.min(length, bag.target) or math.max(length, bag.target)
    end
  end

  if bag.locked or bag.rate < 0 or not distance then return length end

  return math.max(length, math.min(distance, bag.max))
end

return winch
