"""Findings of the checks: how they are shown, and the list of exceptions."""

import collections
import os
import posixpath
import re
import sys
from typing import NamedTuple

EXCEPTIONS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "exceptions.txt")


class Finding(NamedTuple):
    rule: str
    file: str
    line: int
    subject: str  # what it is about, such as the name. Doesn't change when lines are added above it
    message: str


def annotate(severity: str, file: str, line: int, title: str, message: str) -> None:
    """Print a workflow command that shows the message at the line of the file in the pull request."""

    def data(value):
        return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")

    def attribute(value):
        return data(value).replace(":", "%3A").replace(",", "%2C")

    print(f"::{severity} file={attribute(file)},line={line},title={attribute(title)}::{data(message)}")


class Exception_(NamedTuple):
    rule: str
    file: str
    subject: str
    count: int | None  # how many findings it stands for, None: any number
    pattern: re.Pattern | None  # when the file or the subject has a `*`

    def __str__(self) -> str:
        return f"{self.rule} | {self.file} | {self.subject}" + (f" x{self.count}" if (self.count or 1) > 1 else "")

    def matches(self, finding: Finding) -> bool:
        if finding.rule != self.rule:
            return False
        if self.pattern:
            return bool(self.pattern.fullmatch(f"{finding.file} | {finding.subject}"))
        return (finding.file, finding.subject) == (self.file, self.subject)


class Exceptions:
    """The findings that don't fail a check, from a file with the lines `rule | file | subject  # why`.

    A line stands for one finding, and with `x3` after the subject for three. The file and the subject can have a `*`
    for any text, such a line stands for any number of findings.
    """

    def __init__(self, path: str = EXCEPTIONS):
        self.path = path
        self.lines = {}  # by number
        self.changes = {}  # what the lines should be, by number. None: not needed any more
        with open(path, encoding="utf-8") as handle:
            for number, line in enumerate(handle, 1):
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                parts = [part.strip() for part in re.split(r"\s+#\s", line)[0].split(" | ")]
                if len(parts) != 3:
                    raise ValueError(f"{path}:{number}: expected 'rule | file | subject  # why', got: {line}")
                rule, file, subject = parts
                times = re.search(r"\s+x(\d+)$", subject)
                if times:
                    subject = subject[: times.start()]
                pattern = None
                if "*" in file + subject:
                    text = " \\| ".join(re.escape(part).replace(r"\*", ".*") for part in (file, subject))
                    pattern = re.compile(text, re.DOTALL)
                count = None if pattern else int(times[1]) if times else 1
                self.lines[number] = Exception_(rule, file, subject, count, pattern)

    def unknown(self, findings: list[Finding], rules, exists) -> list[Finding]:
        """The findings that no line stands for. When there are more of a kind than its line says, all of them, because
        nobody can tell which one is new. `exists` tells whether the repository has a file."""
        found = {number: [] for number in self.lines}
        unknown, too_many = [], []
        for finding in findings:
            numbers = [number for number, line in self.lines.items() if line.matches(finding)]
            for number in numbers:
                found[number].append(finding)
            if not numbers:
                unknown.append(finding)

        for number, line in self.lines.items():
            if line.rule not in rules:
                continue
            count = len(found[number])
            if line.count and count > line.count:
                known = f"{line.count} known, {count} found: one of these lines is new."
                too_many += [f._replace(message=f"{f.message} {known}") for f in found[number]]
            elif line.count and 0 < count < line.count:
                self.changes[number] = line._replace(count=count)
            elif not count:
                self.changes[number] = None if "*" in line.file or exists(line.file) else self.moved(line, unknown)
        return unknown + too_many

    def moved(self, line: Exception_, unknown: list[Finding]) -> Exception_ | None:
        """The line for the file that has the findings of a file that is gone. They are no longer unknown then."""
        name = posixpath.basename(line.file)
        # A subject with a `*` can fit to the findings of any file, so the name of the file has to be the same
        same = [
            finding
            for finding in unknown
            if line.matches(finding._replace(file=line.file)) and (line.count or posixpath.basename(finding.file) == name)
        ]
        file = same and same[0].file
        same = [finding for finding in same if finding.file == file]
        if not same or line.count and len(same) > line.count:
            return None
        for finding in same:
            unknown.remove(finding)
        return line._replace(file=file, count=line.count and len(same))

    def update(self) -> None:
        """Writes the changes to the file."""
        with open(self.path, encoding="utf-8", newline="") as handle:
            lines = handle.readlines()
        for number, changed in self.changes.items():
            text = lines[number - 1]
            rest = re.search(r"\s+#\s.*|\s*$", text, re.DOTALL)[0]  # why, and the end of the line
            lines[number - 1] = f"{changed}{rest}" if changed else ""
        with open(self.path, "w", encoding="utf-8", newline="") as handle:
            handle.writelines(lines)


def report(
    findings: list[Finding], rules: dict[str, str], exceptions: Exceptions, summary: str, exists, update: bool = False
) -> int:
    """Print the findings that aren't excepted. Returns the exit code: 1 when there are any.

    `rules` are the rules that ran, with the explanation of each. `exists` tells whether the repository has a file.
    `update` writes to the list of exceptions what this only prints otherwise.
    """
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")  # the texts of other languages aren't in the code page of Windows
    # The same mistake can be found twice at one line
    findings = sorted(set(findings), key=lambda finding: (finding.file, finding.line, finding.rule, finding.subject))
    open_findings = exceptions.unknown(findings, rules, exists)
    open_findings.sort(key=lambda finding: (finding.file, finding.line, finding.rule, finding.subject))
    on_github = os.environ.get("GITHUB_ACTIONS") == "true"

    for finding in open_findings:
        print(f"{finding.file}:{finding.line}: [{finding.rule}] {finding.message}")
        if on_github:
            annotate("error", finding.file, finding.line, finding.rule, finding.message)

    if open_findings:
        counts = collections.Counter(finding.rule for finding in open_findings)
        print()
        for rule, count in counts.most_common():
            print(f"{rule}: {count}. {rules[rule]}")
        print("\nOnly if the code is right and the check is wrong, add a line to tests/static/exceptions.txt and say why:")
        for (rule, file, subject), count in collections.Counter((f.rule, f.file, f.subject) for f in open_findings).items():
            print(f"  {Exception_(rule, file, subject, count, None)}  # why")
        print()

    for number, changed in exceptions.changes.items():
        # A fix and the change of its exception may arrive in different pull requests, so this doesn't fail
        old = exceptions.lines[number]
        if changed is None:
            message = f"The exception '{old}' isn't needed any more, please remove it."
        elif changed.file != old.file:
            message = f"The file of the exception '{old}' moved, please change it to '{changed}'."
        else:
            message = f"Only {changed.count} of the exception '{old}' left, please change it to '{changed}'."
        print(f"tests/static/exceptions.txt:{number}: {message}")
        if on_github:
            annotate("notice", "tests/static/exceptions.txt", number, "Exception to change", message)
    if exceptions.changes:
        if update:
            exceptions.update()
            print("Changed tests/static/exceptions.txt.")
        else:
            print("This changes the file for you: python tests/static/check.py --update")

    count = len(open_findings)
    result = f"{count} {'mistake' if count == 1 else 'mistakes'} found" if count else "OK"
    print(f"{summary}, {len(findings) - len(open_findings)} known exceptions: {result}.")
    return 1 if open_findings else 0
