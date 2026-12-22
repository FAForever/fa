"""A small repository on disk for the tests of the checks."""

import os
import subprocess
import tempfile

from repository import Repository

# What the checks expect in every repository
FILES = {
    "engine/Core.lua": "function LOG(out, ...) end\nfunction ForkThread(callback, ...) end\nfunction doscript(path) end\n"
    "function DiskGetFileInfo(path) end\nfunction EntityCategoryContains(category, unit) end\n",
    "engine/Library.lua": "function import(path) end\nfunction lazyimport(path) end\nfunction WARN(out, ...) end\n",
    "engine/Sim.lua": "function GetGameTick() end\nlocal Unit = {}\nfunction Unit:GetHealth() end\n---@field OnlyAField fun()\n",
    "engine/User.lua": "function SimCallback(callback, units) end\nfunction GetFrame(head) end\n",
    "engine/moho.lua": "moho = {}\n",
    "lua/simInit.lua": "doscript '/lua/shared.lua'\ndoscript '/lua/SimCallbacks.lua'\nfunction SetupSession() end\n",
    "lua/userInit.lua": "local doscript = doscript\ndoscript '/lua/shared.lua'\nfunction SetupUI() end\n",
    "lua/SessionInit.lua": "",
    "lua/RuleInit.lua": "",
    "lua/EditorInit.lua": "",
    "lua/viewerInit.lua": "",
    "lua/shared.lua": "function LOC(text) end\nfunction LOCF(...) end\nfunction string.capitalize(text) end\n_G.Set = 1\n"
    "rawset(_G, 'SetRaw', 1)\n",
    "lua/SimCallbacks.lua": "local Callbacks = {}\nCallbacks.Known = function(data) end\n",
    "lua/module.lua": "local hidden = 1\nExported = 1\nfunction Declared() Later = 1 end\n",
    "loc/US/strings_db.lua": 'two="%d of %d"\nplain="Nothing"\n',
    "units/UEL0001/UEL0001_unit.bp": "UnitBlueprint{ Categories = { 'COMMAND', 'LAND' } }\n",
    "units/UEL0001/UEL0001_script.lua": "TypeClass = 1\n",
}


class TemporaryRepository:
    """`with TemporaryRepository({path: text}) as repository`, the files are added to `FILES`."""

    def __init__(self, files: dict[str, str]):
        self.files = FILES | files

    def __enter__(self) -> Repository:
        self.folder = tempfile.TemporaryDirectory()
        root = self.folder.name
        for path, text in self.files.items():
            os.makedirs(os.path.join(root, os.path.dirname(path)), exist_ok=True)
            with open(os.path.join(root, path), "w", encoding="utf-8") as handle:
                handle.write(text)
        subprocess.run(["git", "init", "-q", root], check=True)
        return Repository(root)

    def __exit__(self, *_):
        self.folder.cleanup()
