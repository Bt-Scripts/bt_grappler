local config = require 'config'
local models = require 'data.models'
local pose = require 'shared.grappler_pose'

local mount = {}

local GROUND_PROBE_UP = 1.0

local ZERO = vec3(0.0, 0.0, 0.0)
local byModel = {}

function mount.of(vehicle)
  local model = GetEntityModel(vehicle)
  local known = byModel[model]

  if known then return known end

  local min, max = GetModelDimensions(model)
  local nudge = config.offsets and config.offsets[model] or ZERO

  known = {
    offset = vec3(nudge.x, max.y - config.barInset + nudge.y, min.z + config.barClearance + nudge.z),
    rot = ZERO,
  }

  byModel[model] = known

  return known
end

function mount.hingeLocal(vehicle)
  return mount.of(vehicle).offset + models.hinge
end

function mount.anchorLocal(vehicle)
  return mount.of(vehicle).offset + models.tetherAnchor
end

function mount.anchorWorld(vehicle)
  local point = mount.anchorLocal(vehicle)

  return GetOffsetFromEntityInWorldCoords(vehicle, point.x, point.y, point.z)
end

function mount.originWorld(vehicle)
  local offset = mount.of(vehicle).offset

  return GetOffsetFromEntityInWorldCoords(vehicle, offset.x, offset.y, offset.z)
end

function mount.hingeHeight(vehicle)
  local hinge = mount.hingeLocal(vehicle)
  local world = GetOffsetFromEntityInWorldCoords(vehicle, hinge.x, hinge.y, hinge.z)
  local found, groundZ = GetGroundZFor_3dCoord(world.x, world.y, world.z + GROUND_PROBE_UP, false)

  if found then return math.max(world.z - groundZ, 0.0) end

  local min = GetModelDimensions(GetEntityModel(vehicle))

  return math.max(hinge.z - min.z, 0.0)
end

function mount.deployedArm(vehicle)
  return pose.deployedArm(math.max(mount.hingeHeight(vehicle) - config.armTipClearance, 0.0), models.armLength)
end

function mount.net(vehicle, liveArm)
  local hinge = mount.hingeLocal(vehicle)
  local height = mount.hingeHeight(vehicle)
  local arm = liveArm or mount.deployedArm(vehicle)

  return {
    hingeY = hinge.y + models.armLength * math.cos(math.rad(arm)),
    length = models.netLength,
    halfNear = models.armX,
    halfFar = models.netHalfWidthFar,
    groundZ = hinge.z - height,
  }
end

return mount
