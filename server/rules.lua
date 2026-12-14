local rules = {}

local MODE_NEXT = {
  stowed = 'deployed',
  deployed = 'stowed',
  towing = 'release',
}

local REAR_WHEELS = { wheel_lr = true, wheel_rr = true }
local SIZES = { s = true, m = true, l = true }

function rules.groupsAllowed(groups, jobs)
  if not jobs or #jobs == 0 then return true end
  if not groups then return false end

  for _, job in ipairs(jobs) do
    if groups[job] then return true end
  end

  return false
end

function rules.withinReach(a, b, reach)
  if not a or not b then return false end

  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z

  return dx * dx + dy * dy + dz * dz <= reach * reach
end

function rules.onCooldown(last, now, ms)
  if not last then return false end

  return now - last < ms
end

function rules.vehicleAllowed(vehicleType)
  return vehicleType == 'automobile'
end

function rules.nextMode(mode)
  return MODE_NEXT[mode]
end

function rules.validWheel(wheel)
  return REAR_WHEELS[wheel] == true
end

function rules.validSize(size)
  return SIZES[size] == true
end

function rules.canCapture(c)
  if not c or c.mode ~= 'deployed' then return false, 'mode' end
  if c.sameEntity then return false, 'self' end
  if not rules.vehicleAllowed(c.targetType) then return false, 'vehicle' end
  if c.targetGrappled then return false, 'already' end
  if c.targetTowing then return false, 'busy' end
  if not c.distance or not c.reach or c.distance > c.reach then return false, 'reach' end
  if not rules.validWheel(c.wheel) then return false, 'wheel' end
  if not rules.validSize(c.size) then return false, 'size' end

  return true
end

function rules.validWinchAction(action, value)
  if action == 'set' then
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
  end

  if action == 'lock' then return type(value) == 'boolean' end

  return action == 'in' or action == 'out' or action == 'stop' or action == 'release'
end

function rules.breakRoll(chance, roll)
  return roll < chance
end

return rules
