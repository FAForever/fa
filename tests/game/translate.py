"""Rewrites the game's Lua code so that the plain Lua interpreter runs it like the game does.

In the game, reading a field of nil, of a number, or of a boolean gives nil. The plain interpreter raises an error, so
`a.b.c` becomes `__get(__get(a,"b"),"c")`, see `__get` in engine.lua. The plain interpreter doesn't know `{&h&a}`
either, which allocates a table, so it becomes `{}`. Everything stays at its line, which keeps error messages right.
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "static"))

from luaparser import Assign, Index, Parser, walk  # noqa: E402


def translate(source: str) -> str:
    parser = Parser(source)
    nodes = list(walk(parser.chunk()))
    # `a.b.c = 1` only reads `a.b`
    targets = {id(target) for node in nodes if isinstance(node, Assign) for target in node.targets}

    # The text of a token and what comes in front of it, by the number of the token
    replaced, calls = {}, {}
    for node in nodes:
        if isinstance(node, Index) and node.tokens and id(node) not in targets:
            first, opened, closed = node.tokens
            calls[first] = calls.get(first, 0) + 1
            replaced[opened] = ","
            replaced[closed] = ")" if parser.kinds[closed] == "]" else f'"{parser.texts[closed]}")'
    for number, kind in enumerate(parser.kinds):
        if kind == "{":
            while parser.kinds[number + 1] == "&":
                replaced[number + 1] = replaced[number + 2] = ""
                number += 2

    parts, position = [], 0
    for number in sorted(replaced.keys() | calls.keys()):
        offset = parser.offsets[number]
        parts.append(source[position:offset])
        parts.append("__get(" * calls.get(number, 0))
        position = offset
        if number in replaced:
            parts.append(replaced[number])
            position += len(parser.texts[number])
    parts.append(source[position:])
    return "".join(parts)
