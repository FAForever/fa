"""Tests of the Lua check: planted mistakes that it has to find, and correct code that looks similar.

    python -m unittest discover -s tests/static
"""

import unittest

import check_lua
from fixture import TemporaryRepository
from luaparser import Binary, LuaSyntaxError, String, Unary, parse, unescape, walk

# By rule: code with exactly one mistake, which is at the line that has the comment `-- here`.
MISTAKES = {
    "undefined-global": [
        "LOG(typo) -- here",
        "local function A()\n    B() -- here\nend\nlocal function B() end\nA()",
        "do\n    local a = 1\nend\nLOG(a) -- here",
        "for k, v in {} do end\nLOG(k) -- here",
        "local a = a -- here",
        "repeat local done = true until done -- here",
        "GetFrame(0) -- here",  # only exists in the user interface, these files are in lua/sim
        "SetupUI() -- here",
        "local t = { [typo] = 1 } -- here",
    ],
    "undefined-library-function": ["LOG(table.pack(1)) -- here", "LOG(math.huge) -- here"],
    "missing-file": [
        "import('/lua/nothing.lua') -- here",
        "import('nothing.lua') -- here",
        "doscript('/lua/nothing.lua') -- here",
        "import('/lua/nothing.lua').Name() -- here",
    ],
    "undefined-import": [
        "local Module = import('/lua/module.lua')\nModule.Typo() -- here",
        "import('/lua/module.lua').Typo() -- here",
        "import('/lua/MODULE.lua').hidden() -- here",
        "local Typo = import('../module.lua').Typo -- here",
        "Module = import('/lua/module.lua')\nlocal function F() return Module.Typo end -- here",
        "local Module = lazyimport('/lua/module.lua')\nLOG(Module.Typo) -- here",
    ],
    "not-before-comparison": [
        "local a, b = 1, 2\nif not a == b then end -- here",
        "local a = {}\nif not a.b.c != 'x' then end -- here",
        "local a = 1\nif not type(a) == 'table' then end -- here",
        "local a = 1\nif not a == nil then end -- here",
        "local a, b = 1, 2\nif b and not a > b then end -- here",
    ],
    "format-values": [
        "LOG(string.format('%d of %d', 1)) -- here",
        "LOG(string.format('%d', 1, 2)) -- here",
        "LOG(string.format('100%', 1)) -- here",
        "LOG(string.format('%s is 50% done', 'it')) -- here",
        "LOG(LOCF('<LOC two>%d', 1)) -- here",  # the text of the key counts
        "LOG(LOCF('<LOC two>', 1)) -- here",
        "LOG(LOCF('<LOC new>%s and %s', 1)) -- here",
        "LOG(('%s'):format()) -- here",
    ],
    "undefined-method": [
        "local unit = {}\nunit:NoSuchMethod() -- here",
        "local a, b = {}, {}\nif a.OfAnotherEngine then\n    b:OfAnotherEngine() -- here\nend",
    ],
    "duplicate-key": [
        "local t = {\n    a = 1,\n    a = 2, -- here\n}",
        "local t = {\n    a = 1,\n    ['a'] = 2, -- here\n}",
        "local t = {\n    [1] = 1,\n    [0x1] = 2, -- here\n}",
        "local t = { b = {\n    A = function() end,\n    A = function() end, -- here\n} }",
    ],
    "duplicate-function": [
        "function A() end\nfunction A() end -- here",
        "local t = {}\nfunction t.A() end\nfunction t:A() end -- here",
        "local t = {}\nt.A = function() end\nt.A = function() end -- here",
    ],
    "undefined-callback": ["SimCallback({ Func = 'Typo', Args = {} }) -- here"],
    "unknown-category": ["local c = categories.COMMANDER -- here", "local c = categories.uel9999 * categories.LAND -- here"],
    "loop-variable-in-function": [
        "local b = {}\nfor k, v in {} do\n    b[k].OnClick = function() LOG(v) end -- here\nend",
        "for k, v in {} do\n    ForkThread(function() LOG(v) end) -- here\nend",
        "local b = {}\nfor i = 1, 3 do\n    b.Depth:Set(function() return i end) -- here\nend",
        "local b = {}\nfor i = 1, 3 do\n    b[i] = { F = function() return function() return i end end } -- here\nend",
        "local b = {}\nfor k, v in {} do\n    if v then\n        b.F = function() LOG(k) end -- here\n    end\n    LOG(v)\nend",
    ],
}

CORRECT = [
    # globals
    "LOG(Set, SetRaw, GetGameTick(), SetupSession, LOC('a'), ScenarioInfo.Env, categories.LAND)",
    "local function F(...) return arg.n, arg[1] end\nF()",
    "function A() B = 1 end\nLOG(B)",
    "local function F() return F end\nF()",
    "local done\nrepeat done = true until done",
    "LOG(rawget(_G, 'NotThere'))",
    "-- typo()\n# typo()\n--[[ typo() [[ nested ]] typo() ]]\nLOG('typo()', [[typo() [[ ]] ]])",
    "for i = 1, 3 do if i == 2 then continue end LOG(i) end",
    "LOG(5 ^ 1 | 2 & 3, 1 << 2, 8 >> 1, 1 != 2, {&1&2})",
    "local t = { typo = 1 }\nLOG(t.typo2)",
    "goto = 1\nLOG(goto)",  # no keyword in Lua 5.0
    # libraries
    "LOG(string.capitalize('a'), table.getsize({}), math.pi, table.empty({}))",
    "local table = { pack = 1 }\nLOG(table.pack)",
    # imports
    "local Module = import('/lua/module.lua')\nLOG(Module.Exported, Module.Declared, Module.Later, Module.__moduleinfo)",
    "local Module = import('/LUA/Module.lua')\nLOG(Module.LOG, Module.Exported)",  # a module falls back to the globals
    "local Module = import('/lua/module.lua')\nModule = { Other = 1 }\nLOG(Module.Other)",
    "import('/lua/module.lua').Added = 1\nLOG(import('/lua/module.lua').Added)",
    "local function F(path) import(path) import('/maps/' .. path) import('/mods/a/b.lua') end\nF()",
    "if DiskGetFileInfo('/lua/optional.lua') then import('/lua/optional.lua') end",
    "local Module = import('/lua/module.lua')\ndo local Module = { Typo = 1 } LOG(Module.Typo) end",
    # not
    "local a, b = 1, 2\nif not (a == b) then end",
    "local a, b = 1, 2\nif (not a) == b then end",
    "local a, b = 1, 2\nif not a == not b then end",
    "local a = 1\nif not a == true then end",
    "local a, b = 1, 2\nif not a and b == 1 then end",
    "local a, b = 1, 2\nif a == not b then end",
    # format strings
    "LOG(string.format('%d%% of %5.2f, %-10s', 1, 2, 'a'))",
    "local function F() end\nLOG(string.format('%d of %d', F()))",
    "LOG(string.format('%d of %d', unpack({ 1, 2 })))",
    "local function F(...) return string.format('%d of %d', unpack(arg)) end\nF()",
    "LOG(LOCF('<LOC two>', 1, 2), LOCF('<LOC missing>', 1))",
    "local f = '%d'\nLOG(string.format(f), string.format(f .. '%d', 1))",
    "LOG(LOC('<LOC two>100%'))",
    # methods
    "local unit = {}\nunit:GetHealth()\nunit:OnlyAField()",
    "local C = { Own = function(self) end }\nC:Own()",
    "local C = {}\nC.Own = 1\nC:Own()",
    "local C = {}\nC['Own'] = 1\nC:Own()",
    "LOG(('a'):lower())",
    "local C = {}\nif C.OfAnotherEngine then\n    C:OfAnotherEngine()\nend",
    "local t = { b = {} }\nLOG(t.b.OfAnotherEngine and t.b:OfAnotherEngine() or false)",
    # keys
    "local t = { a = 1, b = { a = 2 }, 1, 2, ['1'] = 3, [3] = 4 }",
    "local a, b = 1, 2\nlocal t = { [a] = 1, [b] = 2 }",
    # functions with the same name
    "function A() end\nlocal old = A\nfunction A() old() end",
    "local s, t = {}, {}\nfunction s.A() end\nfunction t.A() end",
    "local t = {}\nfunction t.A() end\nlocal first = t\nlocal t = {}\nfunction t.A() end\nLOG(first, t)",
    "if Set then\n    function A() end\nelse\n    function A() end\nend",
    "local function A() end\nlocal function A() end\nA()",
    # callbacks
    "SimCallback({ Func = 'Known' })",
    "local name = 'a'\nSimCallback({ Func = name })",
    # categories
    "LOG(categories.COMMAND * categories.uel0001 - categories.ALLUNITS)",
    "local categories = { TYPO = 1 }\nLOG(categories.TYPO)",
    "local ofMod = categories.MODDED and EntityCategoryContains(categories.MODDED, nil)",
    # loops
    "local b = {}\nfor k, v in {} do\n    local v = v\n    b.OnClick = function() LOG(v) end\nend",
    "for k, v in {} do\n    ForkThread(function(v) LOG(v) end, v)\nend",
    "for k, v in {} do\n    table.sort(v, function(a, b) return v[a] < v[b] end)\nend",
    "local b = {}\nfor k, v in {} do\n    if v then\n        b.OnClick = function() LOG(v) end\n        break\n    end\nend",
    "local b = {}\nfor k, v in {} do\n    b.OnClick = function() for k, v in {} do LOG(v) end end\nend",
    "local b = {}\nb.OnClick = function() for k, v in {} do LOG(k, v) end end",
]


class CheckLua(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.expected = {}
        files = {}
        for rule, cases in MISTAKES.items():
            for number, code in enumerate(cases):
                path = f"lua/sim/{rule.replace('-', '_')}_{number}.lua"
                line = next(i for i, text in enumerate(code.split("\n"), 1) if text.endswith("-- here"))
                files[path] = code
                cls.expected[path] = [(rule, line)]
        # These functions only exist in the user interface.
        for path in [path for path in files if "undefined_callback" in path]:
            files[path.replace("sim", "ui")] = files.pop(path)
            cls.expected[path.replace("sim", "ui")] = cls.expected.pop(path)
        for number, code in enumerate(CORRECT):
            path = f"lua/{'ui' if 'SimCallback' in code else 'sim'}/correct_{number}.lua"
            files[path] = code
            cls.expected[path] = []
        cls.files = files
        with TemporaryRepository(files) as repository:
            cls.findings = check_lua.check(check_lua.Environment(repository))

    def test_every_rule_has_a_mistake(self):
        self.assertEqual(set(MISTAKES), set(check_lua.RULES))

    def test_findings(self):
        for path, expected in self.expected.items():
            with self.subTest(path=path, code=self.files[path]):
                found = [(finding.rule, finding.line) for finding in self.findings if finding.file == path]
                self.assertEqual(found, expected)

    def test_nothing_else_is_found(self):
        self.assertEqual([finding for finding in self.findings if finding.file not in self.expected], [])

    def test_blueprints(self):
        blueprint = "UnitBlueprint{\n    Weapon = {\n        { Damage = 1, Damage = 2 },\n    },\n}\n"
        files = {"units/A/A_unit.bp": blueprint, "units/B/B_unit.bp": "UnitBlueprint{\n    Weapon = {\n}\n"}
        with TemporaryRepository(files) as repository:
            found = [(finding.rule, finding.file, finding.line) for finding in check_lua.check(check_lua.Environment(repository))]
        self.assertEqual(found, [("duplicate-key", "units/A/A_unit.bp", 3), ("syntax", "units/B/B_unit.bp", 4)])


class Parser(unittest.TestCase):
    def test_syntax_errors(self):
        for code in ("local a = ", "if a then", "for i in do end", "f(", "a", "a.b", "local 1", "return 1 a()", "x = [[ [[ ]]",
                     "x = 'a\n'", "f() = 1", "end", "a = {1 2}", "x = $", "local function a.b() end"):  # fmt: skip
            with self.subTest(code=code), self.assertRaises(LuaSyntaxError):
                parse(code)

    def test_priorities(self):
        for code, operator in {
            "a = not b == c": "==", "a = b or c and d": "or", "a = b .. c == d": "==", "a = b + c * d": "+",
            "a = b == c and d": "and", "a = -b + c": "+", "a = b | c == d": "==",
        }.items():  # fmt: skip
            with self.subTest(code=code):
                self.assertEqual(parse(code).body[0].values[0].operator, operator)
        self.assertIsInstance(parse("a = not (b == c)").body[0].values[0], Unary)

    def test_concatenation_is_right_associative(self):
        node = parse("a = b .. c .. d").body[0].values[0]
        self.assertIsInstance(node.right, Binary)

    def test_lines(self):
        strings = [n for n in walk(parse('a = "x\\\ny"\n--[[\n]]\nb = [[\nz\n]]\nc = "w"')) if isinstance(n, String)]
        self.assertEqual([(node.value, node.line) for node in strings], [("x\ny", 1), ("z\n", 5), ("w", 8)])

    def test_escape_sequences(self):
        self.assertEqual(unescape(r"a\n\065\"\\\t"), 'a\nA"\\\t')


if __name__ == "__main__":
    unittest.main()
