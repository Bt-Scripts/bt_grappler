# Install

Works on Qbox and ESX. Needs OneSync, `ox_lib`, `ox_target` and `ox_inventory` (set up for your framework).
No SQL.

1. Drop `bt_grappler` into your resources. Don't rename it, the item export depends on the name.
2. Paste the entry from `install/ox_inventory/items.lua` into `ox_inventory/data/items.lua`.
3. Copy `install/ox_inventory/web/images/grappler.png` into `ox_inventory/web/images/`.
4. Add `ensure bt_grappler` to your server.cfg after your framework, ox_lib, ox_target and ox_inventory.
5. Restart, then `/giveitem <id> grappler 1` to test.

Anyone can use it by default. To lock it to police, set `jobs = { 'police' }` in `config.lua`.
