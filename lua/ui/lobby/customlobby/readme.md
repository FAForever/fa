
_Architecture spine (layers overview)_

```mermaid
flowchart TD
  Entry["lobby.lua (entry)"]
  Root["CustomLobbyInterface (root)"]
  Net["Instance + Messages (networking)"]
  Views["Views: config column · slots · social"]
  Dialogs["Editor dialogs (map/mod/option/unit/preset)"]
  Derived["Derived models (read-only projections)"]
  Catalogs["Catalogs (map/mod/unit reference data)"]
  Ctrl["Controller (host authority)"]
  Models["Authoritative models (Launch/Session/Local)"]
  Rules["Rules (pure kernel)"]

  Entry --> Root
  Entry --> Net
  Root --> Views
  Root --> Dialogs
  Root --> Ctrl
  Net --> Ctrl
  Views --> Derived
  Dialogs --> Catalogs
  Dialogs --> Ctrl
  Derived --> Catalogs
  Derived --> Rules
  Derived --> Models
  Catalogs --> Models
  Ctrl --> Models
  Ctrl -.->|deferred re-fish| Catalogs
```

_2. Config column_

```mermaid
flowchart TD
  CFG["ConfigInterface"]
  MPrev["MapPreview"]
  OP["OptionsPanel"]
  MP["ModsPanel"]
  UP["UnitsPanel"]
  MS["MapSelect"]
  OS["OptionSelect"]
  MdS["ModSelect"]
  US["UnitSelect"]
  DScen["ScenarioDerivedModel"]
  DOpt["OptionsDerivedModel"]
  DMods["ModsDerivedModel"]
  DRes["RestrictionsDerivedModel"]

  CFG --> MPrev
  CFG --> OP
  CFG --> MP
  CFG --> UP
  CFG --> MS
  CFG --> OS
  OS --> MdS
  CFG --> US
  CFG --> DScen
  CFG --> DOpt
  CFG --> DMods
  CFG --> DRes
  OP --> DOpt
  MP --> DMods
  UP --> DRes
  MPrev --> DScen
```

_3. Slot subsystem_

```mermaid
flowchart TD
  SI["SlotsInterface"]
  OCS["OneColumnSlots"]
  SRow["SlotRow"]
  SB["SlotBase"]
  DSlots["SlotsDerivedModel"]
  Rules["Rules"]
  Ctrl["Controller"]

  SI --> OCS
  SI --> Ctrl
  OCS --> SRow
  SRow --> SB
  SB --> DSlots
  SB --> Ctrl
```

_Derived layer + its sources_

```mermaid
flowchart TD
  DScen["ScenarioDerivedModel"]
  DOpt["OptionsDerivedModel"]
  DMods["ModsDerivedModel"]
  DRes["RestrictionsDerivedModel"]
  DSlots["SlotsDerivedModel"]
  LM["LaunchModel"]
  SM["SessionModel"]
  LoM["LocalModel"]
  Rules["Rules (pure kernel)"]
  MCat["MapCatalog"]

  DScen --> LM
  DScen --> MCat
  DOpt --> LM
  DOpt --> DScen
  DOpt --> MCat
  DMods --> LM
  DRes --> LM
  DSlots --> LM
  DSlots --> SM
  DSlots --> LoM
  DSlots --> DScen
  DSlots --> Rules
```

_Networking, controller & intents_

```mermaid
flowchart TD
  INST["Instance"]
  MSG["Messages"]
  Ctrl["Controller"]
  MS["MapSelect"]
  OS["OptionSelect"]
  US["UnitSelect"]
  PS["PresetSelect"]
  Menus["Menus"]
  LM["LaunchModel"]
  SM["SessionModel"]
  LoM["LocalModel"]
  SESS["Session (trashbag)"]
  PRE["Presets"]
  MCat["MapCatalog"]

  INST --> MSG
  INST --> Ctrl
  MSG --> Ctrl
  MS --> Ctrl
  OS --> Ctrl
  US --> Ctrl
  PS --> Ctrl
  Menus --> Ctrl
  Ctrl --> LM
  Ctrl --> SM
  Ctrl --> LoM
  Ctrl --> SESS
  Ctrl --> PRE
  Ctrl -.->|deferred re-fish| MCat
```

_The FAF client's themes and the link to it_

```mermaid
flowchart LR
  Client["FAF client"]
  Lobby["lobby.lua (ConnectToPeer)"]
  Link["ClientLink"]
  Feat["ClientFeatures"]
  Theme["Theme"]
  Style["Style (colours)"]
  Seats["SlotsDerivedModel"]
  Chat["ChatModel"]
  Gen["GenerateClientSkins.py"]
  Data["Themes.lua, textures/ui/client-*"]

  Client <-->|GPGNet| Lobby
  Lobby --> Link
  Link -->|GpgNetSend| Client
  Feat <--> Link
  Feat --> Theme
  Feat --> Seats
  Feat --> Chat
  Theme --> Style
  Gen --> Data
  Data --> Theme
```

## The link to the client

The lobby and the client that started the game talk over the GPGNet connection they have anyway. Every message is
JSON, `{ "type": <name>, "payload": <object> }`. Nothing of it reaches the server or another player.

| Direction | Carried by |
|---|---|
| lobby to client | `GpgNetSend('LobbyLink', <json>)`; the client takes it off the line before its ICE adapter sees it |
| client to lobby | the GPGNet command `ConnectToPeer 'LobbyLink' <json> <left>`; the engine reads into a buffer of 4096 bytes and drops the connection over what doesn't fit, so a long message comes in parts of about 1 kB, each with the number of those `left` |

1. A client that knows the link starts a custom game with `/lobbylink`.
2. The lobby opens the link with `Hello`, naming the types it understands.
3. The client answers with its own `Hello`. From then on each side only sends what the other one named.
4. When the lobby closes, also because the game starts, it says `Goodbye`, and the client falls silent.

An old client never sets the argument and an old lobby never says `Hello`, so neither gets a message it doesn't know.

| Type | From | Payload |
|---|---|---|
| `Hello` | both | `version`, `features` (the types it understands); the client also `client`, its name and version |
| `Goodbye` | lobby | nothing |
| `Theme` | client | `theme`: `forgeDark`, `forgeLight`, `javaClient` or `pythonClient`; again on every change |
| `Relations` | client | `friends`, `foes`: names; the whole lists again on every change |
| `Notice` | client | `text`: a line in the player's own chat |
| `Favorites` | client | `maps`: the folders of the favourite maps; the whole list again on every change |
| `SetFavorite` | lobby | `map` (a folder), `favorite`: the client changes its list, which comes back as `Favorites` |
| `Presets` | client | `presets` (`name`, `setup`); the whole list again on every change |
| `SavePreset` | lobby | `name`, `setup`: the client keeps the preset, in place of one of that name |
| `DeletePreset` | lobby | `name` |
| `UsePreset` | client | `name`, `setup`: the game was hosted with this preset. The host's lobby takes its options, mods and restrictions; the map is the one it was hosted on |
| `GetMapReclaim` | lobby | `map` (a folder): what is there to reclaim on it? Lua can't read the `.scmap`, which says so |
| `MapReclaim` | client | `map`, and `props` (trees, rocks) and `wrecks`, both `{ mass, energy }`; without the two for a map that hides its layout or can't be read |
| `GetMapSlopes` | lobby | `map` (a folder): where can units go on it? Sent when the player first wants to see it |
| `MapSlopes` | client | `map`, and `file`: a picture of its slopes in the colours of the FAF map editor, square like the preview; without it for a map that hides its layout or can't be read |
| `GetAvatar` | lobby | `name`: what does this player wear? Sent once for each player who sits down |
| `Avatar` | client | `name`, and `file`: the image in the client's cache; without it for a player who wears none |
| `OpenProfile` | lobby | `id`, `name`: the client shows the player's profile |
| `OpenPatchnotes` | lobby | `version`: the client shows the notes of that game version |

A `setup` is `{ map, options, mods, restrictions }`: a scenario file, the values by option key, mod uids and
restriction keys.

Favourites and presets are one list on both sides, and the client's counts. What changed in a lobby without a client
is kept as such and handed to the client the next time there is one.

### What the server is told instead

What a lobby is - its map, options, mods, who sits where or watches, who is connected - goes to the FAF server with the
messages every client passes on (`GameOption`, `GameMods`, `PlayerOption`, `AIOption`, `ClearSlot`, `LaunchStatus`,
`EstablishedPeer`). The [game service](https://github.com/FAForever/faf-game-service) builds the game list, the rejoin and
the rehost from them. So these don't cross the link, and a feature that others should see belongs there.

### Adding a feature

Here, in [client/CustomLobbyClientFeatures.lua](client/CustomLobbyClientFeatures.lua), write a function and add it to
`Features`. A UI mod can do the same with the functions of the link:

```lua
local Link = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")

Link.On('Countdown', function(payload) ... end)     -- hear something from the client
Link.Send('OpenVault', { map = scenarioFile })      -- tell it something; does nothing if it doesn't know the type
if Link.Supports('OpenVault') then ... end          -- offer something only with a client that can do it
```

In the client it is `crates/faf-app/src/services/lobby_link.rs`: what it tells the lobby is a case of `Told`, what it
does for the lobby a case in `answer`. Then add the type to the table above. A new type needs no new version.

## The client's themes

`python scripts/GenerateClientSkins.py <client>/ui/src/design-system/tokens.css <gamedata>/textures.nx2` makes the
textures and colours of all four themes from the client's design tokens. Run it again when the client changes them.
The skins are only registered while the lobby is open; the game gets its own back when it closes.

The player can switch to the game's own look ("Vanilla") in the lobby's settings. Its colours and shapes are in
`CustomLobbyVanilla.lua`, its art is the game's, in the skin of the faction. Until the player chooses, the lobby has the
client's look if the client started the game with `/lobbylink`, and the game's own otherwise.
