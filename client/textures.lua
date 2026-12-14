local braid = require 'shared.braid'

local textures = {
  DICT = 'bt_grappler',
  ROPE = 'rope',
}

local OPAQUE = 255

local result

local MISSING_TEXTURE_SIZE = 4.0

local function build(txd)
  local width, height = braid.WIDTH, braid.HEIGHT
  local texture = CreateRuntimeTexture(txd, textures.ROPE, width, height)

  if not texture or texture == 0 then return false end

  local values = braid.generate()

  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local grey = values[y * width + x + 1]

      SetRuntimeTexturePixel(texture, x, y, grey, grey, grey, OPAQUE)
    end
  end

  CommitRuntimeTexture(texture)

  return true
end

function textures.ensure()
  if result ~= nil then return result end

  if GetTextureResolution(textures.DICT, textures.ROPE).x > MISSING_TEXTURE_SIZE then
    result = true
    return result
  end

  result = build(CreateRuntimeTxd(textures.DICT))

  if not result then lib.print.error('could not create the tether texture') end

  return result
end

return textures
