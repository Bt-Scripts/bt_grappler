# bt_grappler

Police grappler for Qbox and ESX. Fit a push bar to a cruiser, drop the net and drive it into a fleeing car's rear
tyre. The strap wraps the tyre and a tether drags the car back to you. Works on players and NPCs.

Install steps are in `install/INSTALL.md`.

## Usage

- Use the `grappler` item at a car's front bumper to fit it. Third-eye the front to take it off again.
- Press **Y** to lower the net, then drive into a rear tyre to grab the car. Press **Y** again to let go.
- The winch panel opens when you grab something. Hold **Alt** to use the mouse on it.

| Key | Action |
|---|---|
| Y / `/grappler` | Net down / up, release |
| U / `/tether` | Winch panel |
| K | Lock / free spool |
| PgDn / PgUp | Reel in / pay out (hold) |

Keys can be rebound in the FiveM key settings.

## Config

Everything is in `config.lua`. The ones you'll most likely change:

- `jobs` - who can use it (`nil` = everyone)
- `offsets` - nudge the bar per car model if it sits wrong
- `maxCaptureSpeed`, `maxClosingSpeed` - how fast you can be going when you grab
- `tether.stiffness`, `tether.maxTension` - how hard it pulls
- `winch.startLength`, `winch.maxLength` - rope length
- `lockWheel`, `forceHandbrake`, `capturedMaxSpeed`, `burstTyre` - extra stuff for the grabbed car, all off by default

Text is in `locales/en.json`.

## Exports

```lua
exports.bt_grappler:release(cruiserNetId)
exports.bt_grappler:isFitted(netId)
```

State bags (set by the server, read only): `btGrappler` on the cruiser, `btGrappled` on the target.

## Notes

- Nothing is saved. The bar is gone after a restart or when the car despawns.
- Bikes, boats and aircraft can't be grabbed.
- Deleting a car with the bar fitted loses the item.
