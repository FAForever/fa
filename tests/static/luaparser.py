"""A parser for the Lua dialect of the game, for the checks in this folder.

The dialect is Lua 5.0 with the additions that `docs/development-start-here/lua-syntax.md` describes: `!=`, comments
that start with `#`, `continue`, bitwise operators and `{&h&a}` to pre-allocate a table. Long strings and comments
nest, as they do in Lua 5.0.

`parse` returns a tree of the classes below. Names are resolved to their declaration while parsing: `Name.decl` is
the `Decl` of the local, or None when the name is a global. Every node has the line that it starts at.
"""

import re


class LuaSyntaxError(Exception):
    """The source isn't valid. `line` is where the parser noticed it."""

    def __init__(self, message: str, line: int):
        super().__init__(message)
        self.line = line


# region Tree


class Node:
    __slots__ = ("line",)


class Decl(Node):
    """A local name. `kind` is one of local, function, parameter, and loop."""

    __slots__ = ("name", "kind", "function", "value", "assigned")

    def __init__(self, name, line, kind, function):
        self.name, self.line, self.kind, self.function = name, line, kind, function
        self.value = None  # the expression in `local name = expression`
        self.assigned = False  # whether something is assigned to it later on


class Name(Node):
    __slots__ = ("name", "decl", "function")

    def __init__(self, name, line, decl, function):
        self.name, self.line, self.decl, self.function = name, line, decl, function


class String(Node):
    """`raw` is the text between the quotes, escape sequences are kept as they are."""

    __slots__ = ("raw", "long")

    def __init__(self, raw, line, long):
        self.raw, self.line, self.long = raw, line, long

    @property
    def value(self):
        return self.raw if self.long else unescape(self.raw)


class Number(Node):
    __slots__ = ("text",)

    def __init__(self, text, line):
        self.text, self.line = text, line

    @property
    def value(self):
        return int(self.text, 16) if self.text[:2] in ("0x", "0X") else float(self.text)


class Constant(Node):
    """`nil`, `true` or `false`"""

    __slots__ = ("name",)

    def __init__(self, name, line):
        self.name, self.line = name, line


class Vararg(Node):
    __slots__ = ()

    def __init__(self, line):
        self.line = line


class Index(Node):
    """`object.key` and `object[key]`, `key` is a String for the first form.

    `tokens` are the numbers of three tokens: the first one of the object, the `.` or `[`, and the name or `]`. It is
    None in the name of a function, `function a.b() end`.
    """

    __slots__ = ("object", "key", "tokens")

    def __init__(self, obj, key, line, tokens=None):
        self.object, self.key, self.line, self.tokens = obj, key, line, tokens


class Call(Node):
    """`function(arguments)`"""

    __slots__ = ("function", "arguments")

    def __init__(self, function, arguments, line):
        self.function, self.arguments, self.line = function, arguments, line


class MethodCall(Node):
    """`object:name(arguments)`"""

    __slots__ = ("object", "name", "arguments")

    def __init__(self, obj, name, arguments, line):
        self.object, self.name, self.arguments, self.line = obj, name, arguments, line


class Function(Node):
    __slots__ = ("parameters", "vararg", "body", "parent")

    def __init__(self, line, parent):
        self.line, self.parent = line, parent
        self.parameters, self.vararg, self.body = [], False, None


class Binary(Node):
    __slots__ = ("operator", "left", "right")

    def __init__(self, operator, left, right, line):
        self.operator, self.left, self.right, self.line = operator, left, right, line


class Unary(Node):
    __slots__ = ("operator", "operand")

    def __init__(self, operator, operand, line):
        self.operator, self.operand, self.line = operator, operand, line


class Parenthesis(Node):
    __slots__ = ("expression",)

    def __init__(self, expression, line):
        self.expression, self.line = expression, line


class Field(Node):
    """An entry of a table. `key` is None for `{ value }`, a String for `{ key = value }`, else an expression."""

    __slots__ = ("key", "value")

    def __init__(self, key, value, line):
        self.key, self.value, self.line = key, value, line


class Table(Node):
    __slots__ = ("fields",)

    def __init__(self, fields, line):
        self.fields, self.line = fields, line


class Local(Node):
    __slots__ = ("names", "values")

    def __init__(self, names, values, line):
        self.names, self.values, self.line = names, values, line


class LocalFunction(Node):
    __slots__ = ("name", "function")

    def __init__(self, name, function, line):
        self.name, self.function, self.line = name, function, line


class Assign(Node):
    """Also `function a.b:c() end`, whose target is an Index and whose value is a Function."""

    __slots__ = ("targets", "values")

    def __init__(self, targets, values, line):
        self.targets, self.values, self.line = targets, values, line


class Do(Node):
    __slots__ = ("body",)

    def __init__(self, body, line):
        self.body, self.line = body, line


class Expression(Node):
    """A call that is used as a statement."""

    __slots__ = ("call",)

    def __init__(self, call, line):
        self.call, self.line = call, line


class While(Node):
    __slots__ = ("condition", "body")

    def __init__(self, condition, body, line):
        self.condition, self.body, self.line = condition, body, line


class Repeat(Node):
    __slots__ = ("body", "condition")

    def __init__(self, body, condition, line):
        self.body, self.condition, self.line = body, condition, line


class If(Node):
    """`branches` are pairs of a condition and a block, the condition of `else` is None."""

    __slots__ = ("branches",)

    def __init__(self, branches, line):
        self.branches, self.line = branches, line


class For(Node):
    """`for name = a, b, c do` when `numeric`, else `for names in values do`"""

    __slots__ = ("names", "values", "numeric", "body")

    def __init__(self, names, values, numeric, body, line):
        self.names, self.values, self.numeric, self.body, self.line = names, values, numeric, body, line


class Return(Node):
    __slots__ = ("values",)

    def __init__(self, values, line):
        self.values, self.line = values, line


class Jump(Node):
    """`break` or `continue`"""

    __slots__ = ("name",)

    def __init__(self, name, line):
        self.name, self.line = name, line


# endregion
# region Tokens

KEYWORDS = frozenset(
    "and break continue do else elseif end false for function if in local nil not or repeat return then true until "
    "while".split()
)

TOKEN = re.compile(
    r"""(?P<space>[ \t\r\n\f\v\ufeff\xa0]+)
    |(?P<name>[A-Za-z_][A-Za-z_0-9]*)
    |(?P<long>(?:--)?\[\[)
    |(?P<comment>(?:--|\#)[^\n]*)
    |(?P<string>"(?:[^"\\\n]|\\(?:.|\n))*"|'(?:[^'\\\n]|\\(?:.|\n))*')
    |(?P<number>0[xX][0-9a-fA-F]+|(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][-+]?[0-9]+)?)
    |(?P<operator>\.\.\.|\.\.|==|~=|!=|<=|>=|<<|>>|[-+*/^&|<>=(){}\[\];:,.])""",
    re.VERBOSE,
)
LONG_BRACKET = re.compile(r"\[\[|\]\]")

ESCAPE = re.compile(r"\\(\d{1,3}|\r?\n|.)", re.DOTALL)
ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}


def unescape(raw: str) -> str:
    """The value of a string with escape sequences such as `\\n` and `\\065`."""

    def value(match):
        text = match[1]
        if text.isdigit():
            return chr(int(text))
        return "\n" if text.endswith("\n") else ESCAPES.get(text, text)

    return ESCAPE.sub(value, raw) if "\\" in raw else raw


def tokenize(source: str):
    """The kinds, texts, lines, and offsets of the tokens. The kind of a keyword or an operator is its text."""
    kinds, texts, lines, offsets = [], [], [], []
    position, line, length = 0, 1, len(source)
    match_token = TOKEN.match
    while position < length:
        match = match_token(source, position)
        if not match:
            raise LuaSyntaxError(f"unexpected {source[position]!r}", line)
        offset, kind, text, position = position, match.lastgroup, match.group(), match.end()
        if kind == "space":
            line += text.count("\n")
            continue
        if kind == "comment":
            continue
        if kind == "long":
            start, depth = position, 1
            while depth:
                bracket = LONG_BRACKET.search(source, position)
                if not bracket:
                    raise LuaSyntaxError("a long string or comment has no end", line)
                depth += 1 if bracket.group() == "[[" else -1
                position = bracket.end()
            body = source[start : position - 2]
            if text == "[[":
                # The first line break isn't part of the string
                kinds.append("long"), texts.append(re.sub(r"\A\r?\n", "", body))
                lines.append(line), offsets.append(offset)
            line += body.count("\n")
            continue
        if kind == "operator" or (kind == "name" and text in KEYWORDS):
            kind = text
        elif kind == "string":
            kinds.append(kind), texts.append(text[1:-1]), lines.append(line), offsets.append(offset)
            line += text.count("\n")
            continue
        kinds.append(kind), texts.append(text), lines.append(line), offsets.append(offset)
    kinds.append("end of file"), texts.append(""), lines.append(line), offsets.append(length)
    return kinds, texts, lines, offsets


# endregion
# region Parser

# The priorities of the operators, left and right. `..` is right associative
BINARY = {
    "or": (1, 1),
    "and": (2, 2),
    "<": (3, 3), ">": (3, 3), "<=": (3, 3), ">=": (3, 3), "~=": (3, 3), "!=": (3, 3), "==": (3, 3),
    "|": (4, 4), "^": (4, 4), "&": (4, 4), "<<": (4, 4), ">>": (4, 4),
    "..": (6, 5),
    "+": (7, 7), "-": (7, 7),
    "*": (8, 8), "/": (8, 8),
}  # fmt: skip
UNARY_PRIORITY = 9
BLOCK_END = frozenset(("end", "else", "elseif", "until", "end of file"))


class Parser:
    def __init__(self, source: str):
        self.kinds, self.texts, self.lines, self.offsets = tokenize(source)
        self.index = 0
        self.function = Function(1, None)
        self.function.vararg = True
        self.scopes = [{}]

    def error(self, message):
        text = self.texts[self.index] or self.kinds[self.index]
        raise LuaSyntaxError(f"{message} near '{text[:40]}'", self.lines[self.index])

    def expect(self, kind, opened=None):
        if self.kinds[self.index] != kind:
            where = f" (to close '{opened[0]}' at line {opened[1]})" if opened else ""
            self.error(f"'{kind}' expected{where}")
        self.index += 1

    def accept(self, kind):
        if self.kinds[self.index] == kind:
            self.index += 1
            return True
        return False

    def name(self):
        if self.kinds[self.index] != "name":
            self.error("name expected")
        self.index += 1
        return self.texts[self.index - 1]

    # scopes

    def declare(self, name, line, kind):
        decl = Decl(name, line, kind, self.function)
        self.scopes[-1][name] = decl
        return decl

    def resolve(self, name, line):
        for scope in reversed(self.scopes):
            if name in scope:
                return Name(name, line, scope[name], self.function)
        return Name(name, line, None, self.function)

    # statements

    def chunk(self):
        self.function.body = self.block()
        if self.kinds[self.index] != "end of file":
            self.error("'end of file' expected")
        return self.function

    def scoped_block(self):
        self.scopes.append({})
        body = self.block()
        self.scopes.pop()
        return body

    def block(self):
        statements = []
        kinds = self.kinds
        while kinds[self.index] not in BLOCK_END:
            statements.append(self.statement())
            self.accept(";")
        return statements

    def statement(self):
        kind, line = self.kinds[self.index], self.lines[self.index]
        handler = STATEMENTS.get(kind)
        if handler:
            self.index += 1
            return handler(self, line)
        expression = self.suffixed()
        if self.kinds[self.index] in ("=", ","):
            targets = [expression]
            while self.accept(","):
                targets.append(self.suffixed())
            self.expect("=")
            for target in targets:
                self.check_target(target)
            return Assign(targets, self.expressions(), line)
        if not isinstance(expression, (Call, MethodCall)):
            self.error("syntax error")
        return Expression(expression, line)

    def check_target(self, target):
        if isinstance(target, Name):
            if target.decl:
                target.decl.assigned = True
        elif not isinstance(target, Index):
            self.error("syntax error, can't assign to this")

    def do_statement(self, line):
        body = self.scoped_block()
        self.expect("end", ("do", line))
        return Do(body, line)

    def while_statement(self, line):
        condition = self.expression()
        self.expect("do")
        body = self.scoped_block()
        self.expect("end", ("while", line))
        return While(condition, body, line)

    def repeat_statement(self, line):
        body = self.scoped_block()
        self.expect("until", ("repeat", line))
        return Repeat(body, self.expression(), line)  # doesn't see the locals of the body, unlike in later versions

    def if_statement(self, line):
        branches = []
        condition = self.expression()
        self.expect("then")
        branches.append((condition, self.scoped_block()))
        while self.accept("elseif"):
            condition = self.expression()
            self.expect("then")
            branches.append((condition, self.scoped_block()))
        if self.accept("else"):
            branches.append((None, self.scoped_block()))
        self.expect("end", ("if", line))
        return If(branches, line)

    def for_statement(self, line):
        names = [(self.name(), self.lines[self.index - 1])]
        numeric = self.accept("=")
        if not numeric:
            while self.accept(","):
                names.append((self.name(), self.lines[self.index - 1]))
            self.expect("in")
        values = self.expressions()
        self.expect("do")
        self.scopes.append({})
        decls = [self.declare(name, at, "loop") for name, at in names]
        body = self.scoped_block()
        self.scopes.pop()
        self.expect("end", ("for", line))
        return For(decls, values, numeric, body, line)

    def function_statement(self, line):
        target = self.resolve(self.name(), self.lines[self.index - 1])
        method = False
        while self.kinds[self.index] in (".", ":"):
            method = self.kinds[self.index] == ":"
            self.index += 1
            at = self.lines[self.index]
            target = Index(target, String(self.name(), at, True), at)
            if method:
                break
        self.check_target(target)
        return Assign([target], [self.function_body(line, method)], line)

    def local_statement(self, line):
        if self.accept("function"):
            decl = self.declare(self.name(), line, "function")
            function = self.function_body(line, False)
            decl.value = function
            return LocalFunction(decl, function, line)
        names = [(self.name(), self.lines[self.index - 1])]
        while self.accept(","):
            names.append((self.name(), self.lines[self.index - 1]))
        values = self.expressions() if self.accept("=") else []
        decls = [self.declare(name, at, "local") for name, at in names]
        for decl, value in zip(decls, values):
            decl.value = value
        return Local(decls, values, line)

    def return_statement(self, line):
        values = []
        if self.kinds[self.index] not in BLOCK_END and self.kinds[self.index] != ";":
            values = self.expressions()
        self.accept(";")
        if self.kinds[self.index] not in BLOCK_END:
            self.error("'return' has to be the last statement of a block")
        return Return(values, line)

    def jump_statement(self, line):
        return Jump(self.kinds[self.index - 1], line)

    # expressions

    def expressions(self):
        values = [self.expression()]
        while self.accept(","):
            values.append(self.expression())
        return values

    def expression(self, limit=0):
        kind, line = self.kinds[self.index], self.lines[self.index]
        if kind in ("not", "-"):
            self.index += 1
            left = Unary(kind, self.expression(UNARY_PRIORITY), line)
        else:
            left = self.simple(kind, line)
        priorities = BINARY.get(self.kinds[self.index])
        while priorities and priorities[0] > limit:
            operator, line = self.kinds[self.index], self.lines[self.index]
            self.index += 1
            left = Binary("~=" if operator == "!=" else operator, left, self.expression(priorities[1]), line)
            priorities = BINARY.get(self.kinds[self.index])
        return left

    def simple(self, kind, line):
        if kind == "name" or kind == "(":
            return self.suffixed()
        self.index += 1
        if kind == "string" or kind == "long":
            return String(self.texts[self.index - 1], line, kind == "long")
        if kind == "number":
            return Number(self.texts[self.index - 1], line)
        if kind in ("nil", "true", "false"):
            return Constant(kind, line)
        if kind == "{":
            return self.table(line)
        if kind == "function":
            return self.function_body(line, False)
        if kind == "...":
            return Vararg(line)
        self.index -= 1
        return self.error("unexpected symbol")

    def suffixed(self):
        first = self.index
        kind, line = self.kinds[first], self.lines[first]
        if kind == "name":
            self.index += 1
            expression = self.resolve(self.texts[self.index - 1], line)
        elif kind == "(":
            self.index += 1
            expression = Parenthesis(self.expression(), line)
            self.expect(")", ("(", line))
        else:
            self.error("unexpected symbol")
        while True:
            opened = self.index
            kind, line = self.kinds[opened], self.lines[opened]
            if kind == ".":
                self.index += 1
                key = String(self.name(), self.lines[self.index - 1], True)
                expression = Index(expression, key, line, (first, opened, self.index - 1))
            elif kind == "[":
                self.index += 1
                key = self.expression()
                self.expect("]", ("[", line))
                expression = Index(expression, key, line, (first, opened, self.index - 1))
            elif kind == ":":
                self.index += 1
                name = self.name()
                expression = MethodCall(expression, name, self.arguments(), line)
            elif kind in ("(", "string", "long", "{"):
                expression = Call(expression, self.arguments(), line)
            else:
                return expression

    def arguments(self):
        kind, line = self.kinds[self.index], self.lines[self.index]
        self.index += 1
        if kind == "(":
            values = [] if self.kinds[self.index] == ")" else self.expressions()
            self.expect(")", ("(", line))
            return values
        if kind == "{":
            return [self.table(line)]
        if kind in ("string", "long"):
            return [String(self.texts[self.index - 1], line, kind == "long")]
        self.index -= 1
        return self.error("function arguments expected")

    def table(self, opened):
        fields = []
        while self.accept("&"):  # {&h&a}, both are numbers
            self.expect("number")
        while self.kinds[self.index] != "}":
            kind, line = self.kinds[self.index], self.lines[self.index]
            if kind == "name" and self.kinds[self.index + 1] == "=":
                key = String(self.texts[self.index], line, True)
                self.index += 2
                fields.append(Field(key, self.expression(), line))
            elif kind == "[":
                self.index += 1
                key = self.expression()
                self.expect("]", ("[", line))
                self.expect("=")
                fields.append(Field(key, self.expression(), line))
            else:
                fields.append(Field(None, self.expression(), line))
            if not (self.accept(",") or self.accept(";")):
                break
        self.expect("}", ("{", opened))
        return Table(fields, opened)

    def function_body(self, line, method):
        function = Function(line, self.function)
        self.function = function
        self.scopes.append({})
        if method:
            function.parameters.append(self.declare("self", line, "parameter"))
        opened = self.lines[self.index]
        self.expect("(")
        while self.kinds[self.index] != ")":
            if self.accept("..."):
                function.vararg = True
                self.declare("arg", line, "parameter")
                break
            name = self.name()
            function.parameters.append(self.declare(name, self.lines[self.index - 1], "parameter"))
            if not self.accept(","):
                break
        self.expect(")", ("(", opened))
        function.body = self.scoped_block()
        self.expect("end", ("function", line))
        self.scopes.pop()
        self.function = function.parent
        return function


STATEMENTS = {
    "do": Parser.do_statement,
    "while": Parser.while_statement,
    "repeat": Parser.repeat_statement,
    "if": Parser.if_statement,
    "for": Parser.for_statement,
    "function": Parser.function_statement,
    "local": Parser.local_statement,
    "return": Parser.return_statement,
    "break": Parser.jump_statement,
    "continue": Parser.jump_statement,
}


def parse(source: str) -> Function:
    """The main function of a file."""
    return Parser(source).chunk()


# endregion
# region Walking the tree


def children(node):
    """The nodes directly below `node`."""
    kind = type(node)
    if kind in CHILDREN:
        return CHILDREN[kind](node)
    return ()


CHILDREN = {
    Index: lambda n: (n.object, n.key),
    Call: lambda n: (n.function, *n.arguments),
    MethodCall: lambda n: (n.object, *n.arguments),
    Function: lambda n: n.body,
    Binary: lambda n: (n.left, n.right),
    Unary: lambda n: (n.operand,),
    Parenthesis: lambda n: (n.expression,),
    Table: lambda n: n.fields,
    Field: lambda n: (n.key, n.value) if n.key else (n.value,),
    Local: lambda n: n.values,
    LocalFunction: lambda n: (n.function,),
    Assign: lambda n: (*n.targets, *n.values),
    Do: lambda n: n.body,
    Expression: lambda n: (n.call,),
    While: lambda n: (n.condition, *n.body),
    Repeat: lambda n: (*n.body, n.condition),
    If: lambda n: [x for condition, body in n.branches for x in ((condition, *body) if condition else body)],
    For: lambda n: (*n.values, *n.body),
    Return: lambda n: n.values,
}


def walk(node):
    """All nodes of the tree below and including `node`, in the order of the source."""
    stack = [node]
    while stack:
        node = stack.pop()
        yield node
        get = CHILDREN.get(type(node))
        if get:
            stack.extend(reversed(get(node)))


# endregion
