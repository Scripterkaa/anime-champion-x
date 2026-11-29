# ACX Auto Farm

Auto farm script for the Roblox game **Anime Champions X**. Tested executor: Volt.

## Load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Scripterkaa/anime-champion-x/main/autofarm.lua"))()
```

Hide / show the window: **RightShift**.

## Features

| Tab | What it does |
|---|---|
| Farm | Engages enemy packs, multi-select enemies across all worlds, travels to the right world, collects drops, opens chests, smart abilities (learns skill damage and cast time, purify, boss all-in) |
| Raid | Auto raid: lobby -> raid portal -> pick raid / tier -> boon cards -> retry / next / lobby |
| Stats | Packs, kills, chests, raids, kills per hour |
| Summon | Auto summon with luck boosters, stop rules (rarity / shiny / keep gems / storage full), instant summon without the cutscene |
| Bosses | Per-account boss chest cooldowns, travel to a boss when its chest is ready |
| Settings | Movement (tween / teleport, flight boost), anti-AFK, resume on rejoin |

Settings are saved in the executor workspace under `ACX/`.

## Config

Settings > Config > **Export config** copies your current setup as a `getgenv().config` table
(**Export with loadstring** adds the loader line too). Put it above the loadstring and the script starts with
those settings, which also get saved, so raid-server reloads keep them:

```lua
getgenv().config = {
    farm = true,
    abilityMode = "smart",
    farmWorld = "auto",
    selected = { "cursed_spirit" },
    -- ... everything else from Export config
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/Scripterkaa/anime-champion-x/main/autofarm.lua"))()
```

Keys you leave out keep their saved value. `getgenv().ACX_CONFIG` works too (wins over `config`).

## Auto Raid needs autoexec

Raids run on another server, so the script must start there by itself. Run `install_autoexec.bat` once on each
machine (`install_autoexec.bat remove` uninstalls). The autoexec loader uses `workspace/ACX/autofarm.lua` if it
exists, otherwise it downloads the latest version from this repo.

## Files

| File | Purpose |
|---|---|
| `autofarm.lua` | The script |
| `loadstring.lua` | The one-line loader above |
| `autoexec_loader.lua`, `install_autoexec.*` | Autoexec for Auto Raid |
| `loader.lua`, `sync_to_volt.*` | Dev: run the local copy from the Volt workspace |
| `dump.lua`, `find.lua`, `charinfo.lua`, `roles.lua`, `recon.lua` | Dev: dump game modules / probe live data (roles = enemy class, front/back slot, stats) |
