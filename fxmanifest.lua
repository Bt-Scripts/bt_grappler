fx_version 'cerulean'
use_experimental_fxv2_oal 'yes'
lua54 'yes'
game 'gta5'

name 'bt_grappler'
author 'butterr'
description 'Police grappler - a bumper net that wraps a fleeing car\'s rear tyre and tethers it to the cruiser'
version '1.0.0'

dependencies {
  'ox_lib',
  'ox_target',
  'ox_inventory',
}

shared_script '@ox_lib/init.lua'

ox_libs {
  'locale',
}

client_script 'client/init.lua'

server_script 'server/init.lua'

data_file 'DLC_ITYP_REQUEST' 'stream/bt_grappler.ytyp'

ui_page 'web/build/index.html'

files {
  'config.lua',
  'data/*.lua',
  'shared/*.lua',
  'client/*.lua',
  'locales/*.json',
  'web/build/index.html',
  'web/build/**/*',
}
