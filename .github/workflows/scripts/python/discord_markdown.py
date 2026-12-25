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

FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})(.*)$")
TABLE_RULE_RE = re.compile(r"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)+\|?\s*$")
RULE_RE = re.compile(r"^ {0,3}([-*_])(\s*\1){2,}\s*$")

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
    """A masked link without a preview. Discord doesn't render one whose text is
    a URL itself"""
    return f"<{url}>" if re.match(r"\s*<?https?://", text) else f"[{text}](<{url}>)"


def inline(line, repo):
    def replace(m):
        if m["image"]:
            return link(f"image: {m['alt']}" if m["alt"] not in ("", "image", "Image") else "image", m["image"])
        if m["link"]:
            # A linked image: Discord can't nest links
            text = re.sub(r"!\[([^\]]*)\](\([^)]*\))?", lambda i: i[1] or "image", m["text"])
            return link(text.strip() or "link", m["link"])
        if m["url"]:
            return m[0]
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
    text = re.sub(r"<summary>\s*(.*?)\s*</summary>", r"**\1**\n", text, flags=re.S | re.I)

    def image(m):
        src = re.search(r"\bsrc=[\"']([^\"']+)", m[0])
        alt = re.search(r"\balt=[\"']([^\"']*)", m[0])
        return f"![{alt[1] if alt else ''}]({src[1]})" if src else ""
    text = re.sub(r"<img\b[^>]*>", image, text, flags=re.I)
    for tags, mark in (("b|strong", "**"), ("i|em", "*"), ("s|del|strike", "~~"), ("code|kbd", "`")):
        text = re.sub(rf"<({tags})>(.*?)</\1>", rf"{mark}\2{mark}", text, flags=re.S | re.I)
    return re.sub(r"</?(details|p|div|sub|sup|picture|source|video|ins|u|center)\b[^>]*>", "", text, flags=re.I)


def convert_block(text, repo):
    """Markdown without code blocks"""
    codes, out = [], []

    def set_aside(m):
        codes.append(m[0])
        return f"\0{len(codes) - 1}\0"
    lines = html(CODE_RE.sub(set_aside, text.replace("\0", ""))).split("\n")
    i = 0
    while i < len(lines):
        line = lines[i].rstrip()
        following = lines[i + 1] if i + 1 < len(lines) else ""
        if "|" in line and TABLE_RULE_RE.match(following):
            # Discord has no tables, a code block at least aligns the columns
            table = []
            while i < len(lines) and "|" in lines[i]:
                table.append(lines[i].strip())
                i += 1
            out += ["```", *table, "```"]
            continue
        i += 1
        # Discord has one level of quotes, and needs the space also on an empty line
        quote = re.match(r"^ {0,3}>[> ]*", line)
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
        out.append(prefix + inline(line, repo))
    return re.sub(r"\0(\d+)\0", lambda m: codes[int(m[1])], "\n".join(out))


def to_discord(text, repo):
    """`repo` is the owner/name that `#123` refers to"""
    out, block, fence = [], [], None
    for line in (text or "").replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        mark = FENCE_RE.match(line)
        if fence:
            closing = mark and mark[1][0] == fence[0] and len(mark[1]) >= len(fence) and not mark[2].strip()
            out.append("```" if closing else line.replace("```", "'''"))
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
    return re.sub(r"\n{3,}", "\n\n", "\n".join(out)).strip()


def quote(text):
    """Every line needs `> ` with the space, or Discord shows the character and
    ends the quote"""
    return "\n".join(f"> {re.sub(r'^> ', '', line)}" for line in text.split("\n"))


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
