"""Findings of the checks: how they are shown, and the list of exceptions."""

import collections
import os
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


class Exceptions:
    """The findings that don't fail a check, from a file with the lines `rule | file | subject  # why`.

    The file and the subject can have a `*` for any text.
    """

    def __init__(self, path: str = EXCEPTIONS):
        self.lines = {}  # by number: rule, pattern, text
        self.used = set()
        with open(path, encoding="utf-8") as handle:
            for number, line in enumerate(handle, 1):
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                text = re.split(r"\s+#\s", line)[0]
                parts = [part.strip() for part in text.split(" | ")]
                if len(parts) != 3:
                    raise ValueError(f"{path}:{number}: expected 'rule | file | subject  # why', got: {line}")
                pattern = re.compile(" \\| ".join(re.escape(part).replace(r"\*", ".*") for part in parts[1:]), re.DOTALL)
                self.lines[number] = (parts[0], pattern, text)

    def __contains__(self, finding: Finding) -> bool:
        numbers = {
            number
            for number, (rule, pattern, _) in self.lines.items()
            if rule == finding.rule and pattern.fullmatch(f"{finding.file} | {finding.subject}")
        }
        self.used |= numbers
        return bool(numbers)

    def unused(self, rules) -> dict[int, str]:
        """The lines of these rules that no finding needed so far, by number."""
        return {n: text for n, (rule, _, text) in self.lines.items() if rule in rules and n not in self.used}


def report(findings: list[Finding], rules: dict[str, str], exceptions: Exceptions, summary: str) -> int:
    """Print the findings that aren't excepted. Returns the exit code: 1 when there are any.

    `rules` are the rules that ran, with the explanation of each.
    """
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")  # the texts of other languages aren't in the code page of Windows
    # The same mistake can be found twice at one line
    findings = sorted(set(findings), key=lambda finding: (finding.file, finding.line, finding.rule, finding.subject))
    open_findings = [finding for finding in findings if finding not in exceptions]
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
        for line in dict.fromkeys(f"  {f.rule} | {f.file} | {f.subject}  # why" for f in open_findings):
            print(line)
        print()

    for number, text in exceptions.unused(rules).items():
        # A fix and the removal of its exception may arrive in different pull requests, so this doesn't fail
        message = f"The exception '{text}' isn't needed any more, please remove it."
        print(f"tests/static/exceptions.txt:{number}: {message}")
        if on_github:
            annotate("notice", "tests/static/exceptions.txt", number, "Exception not needed", message)

    count = len(open_findings)
    result = f"{count} {'mistake' if count == 1 else 'mistakes'} found" if count else "OK"
    print(f"{summary}, {len(findings) - len(open_findings)} known exceptions: {result}.")
    return 1 if open_findings else 0
