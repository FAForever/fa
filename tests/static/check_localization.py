"""Finds mistakes in the texts of the languages, and texts in the code that no language has."""

import re

from check_lua import LOCALIZED, is_string_format
from luaparser import Assign, Binary, Call, MethodCall, Name, String
from report import Finding
from repository import OUTSIDE, Repository, constant, is_global

ENGLISH = "loc/US/strings_db.lua"
# A percent sign and what follows it, `%%` is a percent sign in the text. No text uses a space as the flag of a
# placeholder, "50% done" does look like one
PLACEHOLDER = re.compile(r"%(?:%|[-+#0]*\d*(?:\.\d*)?(.?))", re.DOTALL)
NUMBERS = "cdeEfgGiouXx"
# The place in a text at which the game puts another text, see LocExpand in lua/system/Localization.lua
INCLUDE = re.compile(r"\{i ([^{}]*)\}")

RULES = {
    "duplicate-text": "The game shows the last text with the key, the others are lost.",
    "placeholders": "The code fills in the values in the order of the English text. A placeholder that is missing hides"
    " a value, one too many and a percent sign that isn't written as %% are an error in the game.",
    "text-without-key": "Without a text in " + ENGLISH + " or behind the key the game shows the key itself."
    " Write <LOC key>Text, or add the key to the file.",
    "malformed-key": "The game expects <LOC key>Text.",
}


def expand(text: str, texts: dict[str, str], depth: int = 8) -> str:
    """The text with the texts that it includes, the game does that before the code fills in the values."""
    if depth == 0:
        return text
    return INCLUDE.sub(lambda match: expand(texts.get(match[1], ""), texts, depth - 1), text)


def placeholders(text: str) -> list[str]:
    """What every placeholder of the text shows: number, text, or what is wrong with it."""
    kinds = []
    for match in PLACEHOLDER.finditer(text):
        letter = match[1]
        if letter is None:
            continue
        if letter and letter in NUMBERS:
            kinds.append("number")
        elif letter and letter in "sq":
            kinds.append("text")
        else:
            kinds.append(f"'%{letter}'")
    return kinds


def fits(translation: list[str], english: list[str]) -> bool:
    """Whether the values for the English text can be filled into the translation. A number can be shown as text."""
    return len(translation) == len(english) and all(
        kind == expected or (kind == "text" and expected == "number") for kind, expected in zip(translation, english)
    )


def read_texts(source) -> list[tuple[str, str, int]]:
    """The keys, the texts, and the lines of the file of a language."""
    return [
        (target.name, value.value, target.line)
        for node in source.nodes[Assign]
        for target, value in zip(node.targets, node.values)
        if isinstance(target, Name) and isinstance(value, String)
    ]


def check_language(source, english: dict[str, str], formatted: dict[str, str]):
    """Yields the rule, the line, the key, and the message of each mistake in the file of a language. `formatted` has the
    texts that the code fills in."""
    # The game takes the English text when the language has none
    texts = english | {key: text for key, text, _ in read_texts(source)}
    seen = {}
    for key, text, line in read_texts(source):
        if key in seen and seen[key][0] != text:
            yield "duplicate-text", line, key, f"The key '{key}' has another text at line {seen[key][1]}."
        seen[key] = (text, line)
        expected = placeholders(expand(english.get(key, formatted.get(key, "")), english))
        # With a percent sign that isn't a placeholder the English text isn't meant to be filled in
        if (expected or key in formatted) and all(kind in ("number", "text") for kind in expected):
            found = placeholders(expand(text, texts))
            if not fits(found, expected):
                shown = [", ".join(kinds) or "none" for kinds in (expected, found)]
                message = f"The placeholders of '{key}' are: {shown[1]}. Those of the English text: {shown[0]}."
                yield "placeholders", line, key, message


def check_keys(source, english: dict[str, str]):
    """Yields the rule, the line, the key, and the message of each mistake in the texts of a Lua or blueprint file."""
    continued = {id(node.left) for node in source.nodes[Binary] if node.operator == ".."}
    for node in source.nodes[String]:
        text = constant(node)
        if not text.startswith("<LOC "):
            continue
        key, closed, rest = text[len("<LOC ") :].partition(">")
        if id(node) in continued or text == "<LOC ":
            continue  # the code adds the rest, or looks for it
        if not closed:
            yield "malformed-key", node.line, key[:40], f"'{text[:40]}' has no '>' behind the key."
        elif not rest and not key.strip():
            yield "malformed-key", node.line, key, "The key is empty."
        elif not rest and key not in english:
            yield "text-without-key", node.line, key, f"There is no text for '{key}'."


def filled_in_texts(source):
    """The texts that the code translates before it fills in the values. `string.format("<LOC key>")` isn't one of them,
    it fills in the literal."""

    def argument(call, function: str):
        if isinstance(call, Call) and is_global(call.function, function) and call.arguments:
            yield constant(call.arguments[0])

    for call in source.nodes[Call]:
        yield from argument(call, "LOCF")
        if is_string_format(call.function) and call.arguments:
            yield from argument(call.arguments[0], "LOC")
    for call in source.nodes[MethodCall]:
        if call.name == "format":
            yield from argument(call.object, "LOC")


def formatted_texts(repository: Repository) -> dict[str, str]:
    """The keys of the texts that the code fills in, with the English text that the code has behind the key."""
    texts = [text for source in repository.lua_files if source.tree for text in filled_in_texts(source) if text]
    return {match[1]: match.string[match.end() :] for match in map(LOCALIZED.match, texts) if match}


def check(repository: Repository) -> list[Finding]:
    """The mistakes in the files of the languages and in the texts of the code."""
    languages = [repository.source(path) for path in repository.select("/strings_db.lua", "loc/")]
    findings = [
        Finding("syntax", source.path, source.error.line, "", str(source.error)) for source in languages if source.error
    ]
    english = {key: text for key, text, _ in read_texts(repository.source(ENGLISH))}
    formatted = formatted_texts(repository)
    for source in languages:
        if source.tree:
            for rule, line, key, message in check_language(source, english, formatted):
                findings.append(Finding(rule, source.path, line, key, message))
    for source in (*repository.lua_files, *repository.blueprint_files):
        if source.tree and not source.path.startswith(OUTSIDE):
            for rule, line, key, message in check_keys(source, english):
                findings.append(Finding(rule, source.path, line, key, message))
    return findings
