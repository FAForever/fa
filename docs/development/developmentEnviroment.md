---
layout: page
title: Setting up Development Environment
parent: Development
permalink: development/development-environment
---

## Instructions to set up your development environment

A collection of useful information to help you set up your development environment. There is also a video on [Youtube](https://www.youtube.com/watch?v=KoewR3193_U) to help guide you through this article.

Read this in other languages: [English](https://github.com/FAForever/fa/blob/develop/setup/setup-english.md), [Russian](https://github.com/FAForever/fa/blob/develop/setup/setup-russian.md)

## Running the game with your changes

_There is a section about Git in the FAQ if you're unfamiliar with it._

Fork the repository. Clone your fork to your system using your favourite Git tool. We refer to the `repository` directory as the location of your repository on your system. We refer to the `bin` directory as the `bin` folder in the data location, as defined in the client settings. By default this is:

- `C:/ProgramData/FAForever/bin`

Copy the contents of `repository/setup/bin` into the `bin` folder. Open `init_local_development.lua` now found in the `bin` folder. At the top it states:

```lua
-- change this to the location of the repository on your disk. Note that `\` is used
-- for escaping characters and you can just use `/` in your path instead.
local locationOfRepository = 'your-fa-repository-location'
```

Change that to match the path to the `repository` on your system. You can start the game by calling `dev_windows.bat` or `dev_linux.sh`. You can inspect them to find out what they do. When you use the scripts the game will start with your `repository` as a source.

## Base game files

The repository doesn't contain all the base game blueprint and / or script files. This is due to licensing issues. You'll need the remaining files when you work with the repository. This is useful to search for a file that is being imported or to search for examples. You can see this pattern in the initialisation file you copied in the previous step:

```lua
-- mount in development branch
MountDirectory(locationOfRepository, '/')

-- load in any .nxt that matches the whitelist / blacklist in FAF gamedata
MountAllowedContent(InitFileDir .. '/../gamedata/', '*.nx5', allowedAssetsNxy)
MountAllowedContent(InitFileDir .. '/../gamedata/', '*.nxt', allowedAssetsNxt)

-- load in any .scd that matches the whitelist / blacklist in FA gamedata
MountAllowedContent(fa_path .. '/gamedata/', '*.scd', allowedAssetsScd)
```

We load the fork of the repository, files set by FAF and then the base game files. The first file it finds is the file that the game will read from. As an example, the file `/lua/sim/unit.lua` is in the repository on your system, in `lua.nx5` and in `lua.scd`. The first file found is used - and in this case that is the file in your repository.

You can extract the remaining files by unpacking the relevant files in the gamedata folder of your installation:

- `projectiles.scd`
- `props.scd`
- `units.scd`
- `lua.scd`
- `mohodata.scd`
- `moholua.scd`
- `schook.scd`

You can copy the file, change the extension to `zip` and unpack it using your favourite compression software. We recommend you to create a separate folder that stores the unpacked folders. You can launch a separate instance of Visual Studio Code to search through the base game code. You can also add an additional folder to a workspace in Visual Studio Code if you do not want multiple instances.

## Branching

We have two type of patches: a balance patch and a development patch. The former is done by the balance team and they branch from `deploy/fafbeta`. The latter is done by the game team and they branch from `deploy/fafdevelop`. The `fafbeta` branch is used for balance changes, a typical example is the tweaking of statistics of units such as hitpoints, movement speed and damage. The `fafdevelop` branch is used for game changes in general, such as performance improvements, fixing of bugs and the introduction of (new) mechanics.

## Development environment

When you're new to programming then you may not have a work environment. This is often referred to as an Integrated Development Environment (IDE). We recommend you to use [Visual Studio Code](https://code.visualstudio.com/) (VSC).

If you're unfamiliar with Visual Studio Code then it will save you time to familiarize yourself with it. There is an excellent [introductionary series](https://code.visualstudio.com/docs/getstarted/introvideos) provided by Visual Studio Code themselves. Note that you do **not** need to do what the videos tell you to do. As an example, you do **not** need to install Python. We don't use Python for the game repository. The videos show you what is possible - it shows you how the tool works.

Other useful information:

- [Shortcuts](https://code.visualstudio.com/shortcuts/keyboard-shortcuts-windows.pdf) for Visual Studio Code

Shortcuts can significantly improve your workflow. You do not need to familiarize yourself with each and every shortcut. We recommend you to look at this sheet every month and see if there is a common action that you've been doing that can be done by a shortcut instead.

Useful extensions in general:

- [Git graph](https://marketplace.visualstudio.com/items?itemName=mhutchie.git-graph): useful for graph visualizations
- [Gitlens](https://marketplace.visualstudio.com/items?itemName=eamodio.gitlens): useful for seeing who made what change
- [Peacock](https://marketplace.visualstudio.com/items?itemName=johnpapa.vscode-peacock): useful for coloring your workspaces when you have multiple
- [Code Spell Checker](https://marketplace.visualstudio.com/items?itemName=streetsidesoftware.code-spell-checker)

Useful extensions if you intent to work with shaders:

- [Shader languages support for VS Code](https://marketplace.visualstudio.com/items?itemName=slevesque.shader)
- [HLSL Tools](https://marketplace.visualstudio.com/items?itemName=TimGJones.hlsltools)
- [Hex editor](https://marketplace.visualstudio.com/items?itemName=ms-vscode.hexeditor)

## Setup the FA Lua Extension

Releases can be found [here](https://github.com/FAForever/fa-lua-vscode-extension/releases).

To setup you will want to download the `.vsix` file and install it in VS Code. Follow the steps in the image and you will be able to select the extension file downloaded.  
![Extension install]({{ 'assets/images/development/lua/extension-01.png' | relative_url }})

> Note: Whenever there is a new version of the extension you will have to download it and install it again

Once you have it installed you're good to go for the FAF repo. For mod/map folders will be a different setup process (TODO, write guide for maps/mods).

## Using the in game debugger

[Thanks to Ejsstiil](https://github.com/FAForever/fa/pull/3938) the in-game debugger is working again.

### To invoke the Lua debugger, you can use:

- <kbd>Alt</kbd> + <kbd>F9</kbd> - the default keybind (this sometimes works only after you invoked binds menu (<kbd>F1</kbd>) first)
- in game console `SC_LuaDebugger`
- on cmdline `/debug` (most convenient for dev)

### Controls

- <kbd>double</kbd> <kbd>click</kbd> on the line sets the breakpoint
- <kbd>F5</kbd> resume execution
- <kbd>F10</kbd> step-in (can't find any way how to do step-over)
- <kbd>Ctrl</kbd> + <kbd>G</kbd> goto line
- <kbd>Ctrl</kbd> + <kbd>R</kbd> reloads the file

Tips:

- If you have a breakpoint set in the frequently used includes, it can significantly slow the game in general, even when your breakpoint is not being hit, better you disable or delete all breakpoints, then set it just before you need it
- due to the above, sometimes game seems froze-up, but you can just wait (or kill game) and clear all breakpoints right after

![preview](https://github.com/assets/36369441/8ab2b65c-d208-48d7-87d0-2676093e8ebd)

## Attaching the debugger

_This step is optional and only required when you intend to investigate an exception / crash to desktop._

With thanks to KionX we have a [debugger](https://github.com/FAForever/FADeepProbe). When an exception occurs it can trace the exception to a line of Lua code. A compiled executable is available in each [release](https://github.com/FAForever/FADeepProbe/releases). Store the executable in your `bin` folder. This is the same `bin` folder as defined earlier. We need to adapt the bat / bash files to use the debugger. As an example we change the bat file from:

```bat
ForgedAlliance.exe /init "init_local_development.lua" /EnableDiskWatch /showlog /log "dev.log"
```

To:

```bat
FADeepProbe.exe /init "init_local_development.lua" /EnableDiskWatch /showlog /log "dev.log"
```

The arguments are passed along by the debugger. The change to the bash script is similar. When the game crashes the debugger will try and inform you in the log what happened.

## Running a replay

If you want to investigate a bug in a replay, you can run it with the debugger and your own debug code. This requires two steps:
### Acquire the replay:
FAF downloads `.fafreplay` files, but the game only recognizes `.scfareplay` files. 
- You can unpack `.fafreplay` into `.scfareplay` by starting the replay from the client and then immediately closing it, resulting in a temporary reply file at `C:/ProgramData/FAForever/cache/temp.scfareplay`.

- Alternatively, you can download `.fafreplay` from `https://replay.faforever.com/<REPLAY_ID>` and unpack it using the [Rust FAF replay parser](https://crates.io/crates/faf-replay-parser) with `fafreplay unpack <REPLAY>`.

    - Storing the unpacked replay here allows the in-game replay dialog to see it: `%USERPROFILE%/Documents/My Games/Gas Powered Games/Supreme Commander Forged Alliance/replays/%PROFILE_NAME%`

        `%PROFILE_NAME%` is the in-game profile name.

### Matching game data
After you acquire the replay, you need to match the game version to run it. This has two parts:
1. **Matching the Lua repository version.**

    Simply checkout the repository to the correct branch for the game type:
    - `FAF`: `deploy/faf`
    - `FAF Beta`: `deploy/fafbeta`
    - `FAF Develop`: `deploy/fafdevelop`

    For older game versions, you can check out easily by git tag: `git checkout <version_number>`

    For example: `git checkout 3834`

2. **Matching the game version numbers**

    The game version numbers in the replay file header and in `../fa_path.lua` (a file one directory down from the game exe) must match.

    - The simplest way is to run the replay using the client, and then launching the replay's game exe with the dev init file. In addition to correcting the version number, this downloads the correct version of the patched exe for the replay.

        Example command (uses debugger and immediately launches replay):
        ```cmd
        "C:\ProgramData\FAForever\replaydata\bin\FADeepProbe.exe" ForgedAlliance.exe /init "init_local_development.lua" /EnableDiskWatch /nomovie /showlog /log "dev.log" /replay "C:/ProgramData/FAForever/cache/temp.scfareplay"
        ```
        
        Make sure to add `init_local_development.lua` to the replay directory, or change the path to the init file in the normal game directory.

    - Alternatively you can modify the `fa_path.lua` game version number directly, but this doesn't change the version of binary patches applied to the exe.

### Running the replay
After you have done the two steps above, you can launch the game with an additional command line argument to launch straight into the replay:

- `/replay "C:/ProgramData/FAForever/cache/temp.scfareplay"`

If your game is already open, you can launch the replay using this script that runs from your clipboard (`Ctrl+Shift+V`):
```lua
local replay = "C:/ProgramData/FAForever/cache/temp.scfareplay"
if LaunchReplaySession(replay) then
	SetFrontEndData('replay_filename', replay)
else
	WARN(string.format('Issue starting replay "%s"', replay))
end
```

## In-Depth Desync Debugging

All desync-related data can be acquired from the engine by using the `/synclog <folder_path>` command line argument. For every game session (i.e. replay or skirmish), it creates a new folder that has logs for sim beat 0 (rule init sync, such as blueprint data) and the last `checksum_period + 20` (normally 70) sim beats. You can pause when the desync occurs to prevent deleting old sim beats, or in the game console, you can use `sim_KeepAllLogFiles` to retain all sim beats. When using sync logging, keep in mind the file sizes are large and it performs a lot of disk write operations, so it should only be used as necessary.

By comparing logs from desynced game sessions, you can find exactly what action caused the desync, and then continue debugging in the Lua code. If working on binary code, the `/p` argument for the FADeepProbe debugger can help by logging Lua calls to a binary address.

## Starting a singleplayer session quickly

You can start a singleplayer session quickly by adding the following command line arguments to your launch script or shortcut:

- `/map <pathOrFolder>`: the local path to the scenario file of the map you want to launch (ex: `"/maps/scmp_001/scmp_001_scenario.lua"`), or the folder name (ex: `"scmp_001"`). It is case insensitive.
- `/noAi`: removes the AI that fill the map by default.

### Launching from a config file

`/autorun <configPath>` starts a single-player session from a Lua file instead of opening the main menu. Use a path the game has mounted, such as `/mods/my_ai/test/quick_match.lua`. The file sets a global `config` table. Its fields are annotated as `AutorunConfig` in [lua/AutorunSession.lua](https://github.com/FAForever/fa/blob/develop/lua/AutorunSession.lua).

```lua
config = {
    mapName = "SCMP_007",
    -- game options to change. The rest are the lobby's defaults, except that cheats are on and
    -- there is no timeout limit
    options = { Victory = "demoralization" },
    armies = {
        -- the army without `aiKey` is the human player
        { spawn = 1, faction = 1, team = 1 },
        { spawn = 2, aiKey = "rush", faction = 2, team = 2, data = { difficulty = "hard" } },
    },
    -- run at game speed +10 and end the session after 15 minutes of game time
    session = { targetSpeed = 10, maxGameSeconds = 900 },
    -- sim module that can define `OnBeginSession(ScenarioInfo)`, which runs once the armies and their starting units exist
    script = "/mods/my_ai/test/quick_match_hooks.lua",
    -- read in the sim with `GetGlobalData()` from `/lua/sim/autorun.lua`. Per-army `data` is read with its `GetAIBrainData(brain)`
    data = { logLevel = "verbose" },
    -- close the game when the session ends, instead of leaving the ended session open
    exitOnEnd = true,
}
```

Add `/nomovie` to skip the intro movies. When a time limit ends the session, the game stays on the ended session until you leave it, unless `exitOnEnd` is set. A replay of the session runs `script` again, so keep it at the same path, such as in a mod folder.

The log records how any session goes, autorun or not:

| Log line | When |
|---|---|
| `Army result: <army index> <result> <name>` | an army wins, loses, or draws |
| `Session end: maxGameTime` or `maxRealTime` | an autorun time limit ends the session, followed by `gameOver` |
| `Session end: quit` | someone quits before the game is over |
| `Session end: gameOver` | the game is over, including after `quit` or when a replay runs out |
| `Session end: menu` | the game is left for the main menu |
| `Session end: restart` | the session is restarted |
| `Session end: launchFailed` | an autorun session fails to launch |

## Multiple instances

You can start several processes at once when the debug facilities are enabled. You can do this by adding the following line to your preference file:

- `debug = { enable_debug_facilities = true }`

The preference file can be found here:

- `%userprofile%\AppData\Local\Gas Powered Games\Supreme Commander Forged Alliance\Game.prefs`

## Hooking

All files in the `schook` directory hook files in the `lua` folder. A mod applies a similar hooking strategy. Hooking means concatenating files: one file is appended to the next. This allows you to add code to a file. As an example, say we have this base game file:

- `lua/sim/unit.lua`

And say we are trying to hook it with both:

- `schook/lua/unit.lua`
- `mods/my-mod/hook/lua/unit.lua`

Then what happens is:

- `lua/sim/unit.lua` = `lua/sim/unit.lua` + `schook/lua/unit.lua` + `mods/my-mod/hook/lua/unit.lua`

Where the addition operator should be interpreted as appending one text (source) file to the other text (source) file. this extents the unit file. This hooking is done when a file is imported for the first time. The directory that is used for hooks can be configured in the initialization files.

## Tips

Helpful hotkeys and resource you can use in game

- <kbd>Alt</kbd> + <kbd>F2</kbd> to show the unit creation dialog, great for cheating in units or taking control of an AI.
- <kbd>F9</kbd> to open the log window if you close it or it's not open for whatever reason.
- <kbd>~</kbd> to Open the Console.
- In the Console run `ren_ShowNetworkStats` for the sim rate / package drops, on the top right.
- In the Console run `ShowStats` for engine stats, on the left.
- Use <kbd>Ctrl</kbd> + <kbd>Shift</kbd> + <kbd>C</kbd> to copy selected units to the clipboard, so that you can spawn them again ("paste" them) with <kbd>Ctrl</kbd> + <kbd>Shift</kbd> + <kbd>V</kbd>.
  - In general, <kbd>Ctrl</kbd> + <kbd>Shift</kbd> + <kbd>V</kbd> runs Lua UI code from your clipboard.
- In the Console run `SimLua` with Lua code to test Sim code, and `UI_Lua` to test UI code.
- The Sim-side global function `SelectUnit()` gives the sim-side of the currently selected unit; useful for testing scripts or logging information.
- In the Console run `ui_SelectAnything` to be able to select enemy units; useful for copying test scenarios or debugging selected units.
- In the Console run `ui_DebugAltClick` to be able to quickly switch armies by <kbd>Alt</kbd> + left-clicking a unit in the army you want to switch to.

## Frequently asked Questions (FAQ)

There is more specific information on the [wiki](https://github.com/FAForever/fa/wiki) about the structure of the repository or how a release works.

| What is Git?                                                   | Git is software for tracking changes in a set of files. This is particular useful for source files. It is an industry standard. It is a good time investment to familiarize yourself with it. There are various sources to learn git. You can learn using Git via the command line, via Github Desktop or via Visual Studio Code. At first it is important to understand what a fork is, how to stage, commit or push your files and how you can make a pull request. More advanced topics like merging strategies or rebasing get relevant as you become more involved with the project. |
| -------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Can I play the game with other people that include my changes? | You can not - this will cause a desync. As an example: if one changes the amount of damage that is applied then that happens only on your version of the simulation.                                                                                                                                                                                                                                                                                                                                                                                                                      |
| I have no .nx5 files.                                          | Launch a game with the client using FAF Develop as your game type. An .nx5 file is part of the FAF Develop game type. The client will download them accordingly. This may take a while.                                                                                                                                                                                                                                                                                                                                                                                                   |
| My moholog settings keep resetting                             | This is done on purpose - you will need to enable debug facilities to prevent this. See the section on running multiple instances.                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
