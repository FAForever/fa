"""Converts GitHub's markdown to what Discord renders.

Discord has bold, italics, strikethrough, `#` to `###` headers, lists, code,
quotes, spoilers, subtext and masked links. It shows everything else that GitHub
renders as plain characters, and gives some of the same characters another
meaning (`__` underlines, `||` hides a spoiler, `-#` is small text). See
https://support.discord.com/hc/en-us/articles/210298617

Not converted, because balance issues and changelog snippets don't use them:
reference links, footnotes, and links relative to the repository.
"""

import re
import textwrap

FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})(.*)$")
BULLET_RE = re.compile(r"^( *)((?:[-*]|\d+[.)]) .*)$")
TABLE_RULE_RE = re.compile(r"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)+\|?\s*$")
RULE_RE = re.compile(r"^ {0,3}([-*_])(\s*\1){2,}\s*$")

# Discord shows images and videos below the message when their link isn't in `<>`
MEDIA_RE = re.compile(r"https://github\.com/(user-attachments|[^/]+/[^/]+)/assets/|https://user-images\.githubusercontent\.com/"
                      r"|https?://[^?#]+\.(png|jpe?g|gif|webp|mp4|webm|mov)([?#]|$)", re.I)

# The widest table that is shown as one. A code block wraps on a phone or in a
# narrow window, which makes a wider table unreadable
MAX_TABLE = 40

# Marks in the text while it is converted: the name of an image or video, and the
# end of a code block. TABLE is the line before and after a wide table, ROW the
# line between its rows
MEDIA, CODE_END, TABLE, ROW = "\1", "\2", "\3", "\4"
MEDIA_LINK_RE = re.compile(rf"\[{MEDIA}(?:image|video)(?:: ([^\]]*))?\]\((https?://[^)]+)\)")

# Set aside before anything else is converted
CODE_RE = re.compile(r"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)")

# Each alternative is replaced on its own in one pass, so that a reference inside
# of a link or a URL is left alone
INLINE_RE = re.compile(r"""
    !\[(?P<alt>[^\]]*)\]\(\s*<?(?P<image>[^\s)>]+)>?[^)]*\)
  | \[(?P<text>(?:[^\[\]]|\[[^\[\]]*\])*)\]\(\s*<?(?P<link>https?://[^\s)>]+)>?[^)]*\)
  | (?P<url><?https?://[^\s<>]+>?)
  | (?P<repo>\b[\w-]+/[\w.-]+)?(?<![&/])\#(?P<number>\d+)\b
  | (?<![\w@/.])@(?P<user>[A-Za-z\d](?:-?[A-Za-z\d]){0,38})\b(?!/)
  | (?P<bold>(?<!\w)__(?=\S)(?P<strong>.+?)(?<=\S)__(?!\w))
  | (?P<spoiler>\|\|)
""", re.X)


def link(text, url):
    """A masked link, with a preview only for images and videos. Discord doesn't render one whose text is
    a URL itself"""
    target = url if MEDIA_RE.match(url) else f"<{url}>"
    return target if re.match(r"\s*<?https?://", text) else f"[{text}]({target})"


def inline(line, repo):
    def replace(m):
        if m["image"]:
            return link(f"{MEDIA}image: {m['alt']}" if m["alt"] not in ("", "image", "Image") else f"{MEDIA}image", m["image"])
        if m["link"]:
            # A linked image: Discord can't nest links
            text = re.sub(r"!\[([^\]]*)\](\([^)]*\))?", lambda i: i[1] or "image", m["text"])
            return link(text.strip() or "link", m["link"])
        if m["url"]:
            if m[0].startswith("<"):
                return m[0]
            url = re.sub(r"[.,;:!?*_~'\")]+$", "", m[0]) if m[0].count("(") < m[0].count(")") else m[0].rstrip(".,;:!?*_~'\"")
            # GitHub shows the bare link of an uploaded video as a player
            kind = "image" if re.search(r"\.(png|jpe?g|gif|webp)([?#]|$)", url, re.I) else "video"
            return (link(MEDIA + kind, url) if MEDIA_RE.match(url) else f"<{url}>") + m[0][len(url):]
        if m["number"]:
            return f"[{m[0]}](<https://github.com/{m['repo'] or repo}/issues/{m['number']}>)"
        if m["user"]:
            return f"[{m[0]}](<https://github.com/{m['user']}>)"
        if m["bold"]:
            return f"**{inline(m['strong'], repo)}**"
        return r"\|\|"
    return INLINE_RE.sub(replace, line)


def html(text):
    """The tags that GitHub renders and people use in issues"""
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    text = re.sub(r"<br\s*/?>", "\n", text, flags=re.I)
    # Spaces are stripped here, because matching them takes hours on a hostile comment
    text = re.sub(r"<summary>(.*?)</summary>", lambda m: f"**{m[1].strip()}**\n", text, flags=re.S | re.I)

    def image(m):
        src = re.search(r"\bsrc=[\"']([^\"']+)", m[0])
        alt = re.search(r"\balt=[\"']([^\"']*)", m[0])
        return f"![{alt[1] if alt else ''}]({src[1]})" if src else ""
    text = re.sub(r"<img\b[^>]*>", image, text, flags=re.I)
    for tags, mark in (("b|strong", "**"), ("i|em", "*"), ("s|del|strike", "~~"), ("code|kbd", "`")):
        text = re.sub(rf"<({tags})>(.*?)</\1>", rf"{mark}\2{mark}", text, flags=re.S | re.I)
    return re.sub(r"</?(details|p|div|sub|sup|picture|source|video|ins|u|center)\b[^>]*>", "", text, flags=re.I)


def table_cells(row):
    row = re.sub(r"^\||(?<!\\)\|$", "", row.strip())
    return [cell.strip().replace("\\|", "|") for cell in re.split(r"(?<!\\)\|", row)]


def plain(text):
    """Text without the markdown that a code block would show"""
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    return re.sub(r"\*\*|__|~~|`", "", text)


def table(rows, codes, repo):
    """Discord has no tables. A narrow one becomes a code block with aligned
    columns. Of a wider one, each row becomes a text with a line for each column"""
    head, rule, *body = [table_cells(row) for row in rows]
    body = [(row + [""] * len(head))[:len(head)] for row in body]
    shown = [[plain(codes(cell)) for cell in row] for row in (head, *body)]
    widths = [max(3, *(len(row[i]) for row in shown)) for i in range(len(head))]
    if sum(widths) + 3 * len(widths) + 1 <= MAX_TABLE:
        right = [cell.endswith(":") and not cell.startswith(":") for cell in rule] + [False] * len(head)
        lines = ["| " + " | ".join(c.rjust(w) if r else c.ljust(w) for c, w, r in zip(row, widths, right)) + " |"
                 for row in shown]
        lines.insert(1, "|" + "|".join("-" * (w + 2) for w in widths) + "|")
        return ["```", *lines, "```" + CODE_END]
    items = []
    for row in body:
        values = [f"{name}: {inline(cell, repo)}" if name else inline(cell, repo)
                  for name, cell in zip(head[1:], row[1:]) if cell]
        items += [ROW, f"**{plain(codes(row[0])) or '–'}**", *values]
    return [TABLE, *items[1:], TABLE] if items else []


def convert_block(text, repo):
    """Markdown without code blocks"""
    codes, out = [], []
    # Whether the previous text is a list, and the spaces before that list
    in_list, base = False, 0

    def restore(text):
        return re.sub(r"\0(\d+)\0", lambda m: restore(codes[int(m[1])]), text)

    def set_aside(m):
        codes.append(m[0])
        return f"\0{len(codes) - 1}\0"
    # Again for the code that was written as a tag
    lines = CODE_RE.sub(set_aside, html(CODE_RE.sub(set_aside, text))).split("\n")
    i = 0
    while i < len(lines):
        line = lines[i].rstrip()
        following = lines[i + 1] if i + 1 < len(lines) else ""
        if "|" in line and TABLE_RULE_RE.match(following):
            rows = []
            while i < len(lines) and "|" in lines[i]:
                rows.append(lines[i])
                i += 1
            out += table(rows, restore, repo)
            in_list = False
            continue
        i += 1
        # Discord has one level of quotes, and needs the space also on an empty line
        quote = re.match(r"^ {0,3}>(?: ?>)* ?", line)
        prefix = "> " if quote else ""
        line = line[quote.end():] if quote else line
        if not quote and line.strip() and re.match(r"^ {0,3}(=+|-{2,})\s*$", following) \
                and not re.match(r"\s*([-*+>#]|\d+[.)])\s", line):
            line, i = ("# " if "=" in following else "## ") + line.strip(), i + 1
        elif RULE_RE.match(line):
            line = ""
        line = re.sub(r"^\[!(\w+)\]$", lambda m: f"**{m[1].capitalize()}**", line)
        line = re.sub(r"^ {0,3}#{4,6} ", "### ", line)
        line = re.sub(r"^(\s*)-# ", r"\1\\-# ", line)
        line = re.sub(r"^(\s*)\+ ", r"\1- ", line)
        line = re.sub(r"^(\s*(?:[-*]|\d+[.)]) )\[([ xX])\] ", lambda m: m[1] + ("☐ " if m[2] == " " else "☑ "), line)
        # Discord starts a list only at the start of a line: the spaces before the
        # first item would be a line of their own. So a list after a paragraph is
        # moved to the left, and a blank line before a nested item is removed, which
        # otherwise ends the list
        after_blank = bool(out) and not out[-1].strip("> ")
        bullet = BULLET_RE.match(line)
        if bullet:
            if not in_list:
                in_list, base = True, len(bullet[1])
            # A paragraph inside of an item can make a nested item the first one
            base = min(base, len(bullet[1]))
            indent = len(bullet[1]) - base
            line = " " * indent + bullet[2]
            while indent and out and not out[-1].strip("> "):
                out.pop()
        elif line.strip():
            in_list = in_list and not after_blank
            line = line[min(base, len(line) - len(line.lstrip())):]
        out.append(prefix + inline(line, repo))
    return restore("\n".join(out))


def convert(text, repo):
    """The converted text, with the marks of images, videos, and wide tables.
    `repo` is the owner/name that `#123` refers to"""
    out, block, fence = [], [], None
    for line in re.sub("[\0-\4]", "", text or "").replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        mark = FENCE_RE.match(line)
        if fence:
            closing = mark and mark[1][0] == fence[0] and len(mark[1]) >= len(fence) and not mark[2].strip()
            out.append("```" + CODE_END if closing else line.replace("```", "'''"))
            fence = None if closing else fence
        elif mark and "`" not in mark[2]:
            out += [convert_block("\n".join(block), repo)] if block else []
            block, fence = [], mark[1]
            out.append("```" + mark[2].strip())
        else:
            block.append(line)
    if fence:
        out.append("```")
    if block:
        out.append(convert_block("\n".join(block), repo))
    text = re.sub(r"\n{3,}", "\n\n", "\n".join(out))
    # Discord already leaves space below a code block
    return re.sub(f"{CODE_END}\n\n", "\n", text).replace(CODE_END, "").strip()


def to_blocks(text, repo):
    """The text split at its images, videos, and wide tables: strings, lists of
    (URL, description), and tuples with the text of each table row. The images and
    videos of one line are together, below the line"""
    blocks, lines, table_lines = [], [], None

    def add_text():
        # Without the spaces before a list, like in convert_block
        kept = textwrap.dedent("\n".join(lines)).strip()
        lines.clear()
        if kept:
            blocks.append(kept)
    for line in convert(text, repo).split("\n"):
        if line == TABLE:
            if table_lines is None:
                add_text()
                table_lines = []
            else:
                rows = "\n".join(table_lines).replace(MEDIA, "").split(f"\n{ROW}\n")
                blocks.append(tuple(rows))
                table_lines = None
            continue
        if table_lines is not None:
            table_lines.append(line)
            continue
        media = [(m[2], m[1] or "") for m in MEDIA_LINK_RE.finditer(line)]
        if not media or MEDIA_LINK_RE.sub("", line).strip(" >-*"):
            lines.append(line.replace(MEDIA, ""))
        if media:
            add_text()
            blocks.append(media)
    add_text()
    return blocks


def cut(text, limit, more):
    """Shortens converted text to the limit, ending with `more`. Doesn't leave a
    link or code block open"""
    if len(text) <= limit:
        return text
    room = limit - len(more) - len("\n```\n")
    kept = text[:room]
    # By whole lines, unless that loses much of the text
    at = kept.rfind("\n")
    kept = kept[:at if at > room / 2 else max(kept.rfind(" "), 0) or room]
    if kept.count("```") % 2:
        return f"{kept.rstrip()}\n```\n{more}"
    return re.sub(r"\[[^\[\]]*(\](\([^)]*)?)?$", "", kept).rstrip() + f"\n{more}"
