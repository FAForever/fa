"""Check the web links in Markdown files over HTTP with lychee.

lychee extracts the links, requests each URL once, however many files link to
it, and limits the requests per host, so that a site isn't sent a burst of
requests that it may block. This script runs lychee and turns its JSON report
into annotations.

A link passes when the final response, after redirects, has a 2xx status. A link
to a missing page (404, 410) or a host that can't be reached fails. Sites
often block automated requests (401, 403, 429), and a server error (5xx) or a
timeout can be temporary, so those are reported as warnings.

Usage:
    python3 check_web_links.py --exclude docs/README.md \
        --exclude-urls https://example.com/a,https://example.com/b docs
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit, urlunsplit

from link_check_utils import annotate, line_of, markdown_files, regex_escape


# Statuses that mean the page doesn't exist. Other failing statuses may be a blocked or temporary failure.
MISSING = {404, 410}

DEFAULT_PORTS = {"http": 80, "https": 443}

# How lychee 0.24.2 describes a host that can't be reached: it doesn't resolve, refuses or drops the connection, or
# fails the TLS handshake (lychee-lib/src/utils/reqwest.rs). Redirect errors and timeouts aren't included.
CONNECTION_FAILURES = (
    "Connection failed",
    "Connection refused",
    "Connection reset",
    "Connection broken",
    "Connection closed",
    "Connection was closed",
    "DNS resolution failed",
    "DNS temporarily unavailable",
    "No route to host",
    "Network unreachable",
    "Address not available",
    "Permission denied",
    "TLS",
    "SSL certificate",
)

# lychee reports a link that isn't a valid URL with this text, and `error:` as its URL.
# The link ends at the quote before ` (Attribute`, so a link with a quote in it is read whole.
INVALID = re.compile(r'Error building URL for "(.*)" \(')


def normalize(url: str) -> str:
    """The URL as lychee writes it, which is what its exclude patterns are matched against."""
    try:
        parts = urlsplit(url)
        port = parts.port
    except ValueError:
        return url
    netloc = parts.netloc.rpartition("@")[2].lower()
    if port is not None and port == DEFAULT_PORTS.get(parts.scheme.lower()):
        netloc = netloc.rpartition(":")[0]
    return urlunsplit((parts.scheme.lower(), netloc, parts.path or "/", parts.query, parts.fragment))


def exact_pattern(url: str) -> str:
    """A lychee pattern that matches exactly the URL."""
    return "^" + regex_escape(normalize(url)) + "$"


def link_of(entry: dict) -> str:
    """The URL of a failed link in the lychee report, or the text of the link when it isn't a valid URL."""
    match = INVALID.match(entry["status"].get("text", ""))
    # lychee escapes the link like a Rust string.
    return re.sub(r"\\(.)", r"\1", match[1]) if match else entry["url"]


def classify(entry: dict) -> tuple[str, str]:
    """The severity ("error" or "warning") and the reason of a failed link in the lychee report."""
    status = entry["status"]
    code = status.get("code")
    if code is not None:
        return ("error" if code in MISSING else "warning", f"HTTP {code}")
    text = status.get("text", "")
    if INVALID.match(text):
        return "error", f"not a valid URL ({status.get('details') or text})"
    details = status.get("details") or ""
    if details.startswith(CONNECTION_FAILURES):
        return "error", details
    # Such as too many redirects: the page may still work in a browser.
    return "warning", text


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", help="folder with the Markdown files to check")
    parser.add_argument("--exclude", action="append", default=[], help="Markdown file to skip")
    parser.add_argument("--exclude-urls", action="append", default=[], help="comma-separated URLs to skip")
    parser.add_argument("--exclude-pattern", action="append", default=[], help="lychee pattern of URLs to skip")
    parser.add_argument("--retry-count", type=int, default=1, help="attempts per URL (default: 1)")
    parser.add_argument("--timeout", type=int, default=10, help="seconds per request (default: 10)")
    # GitHub answers faster requests with 503 after a few dozen pages.
    parser.add_argument("--request-interval", default="1s", help="pause between requests to one host (default: 1s)")
    parser.add_argument("--lychee", default="lychee", help="path of the lychee executable (default: lychee)")
    args = parser.parse_args()
    if args.retry_count < 1:
        parser.error("--retry-count must be at least 1")

    excluded_files = {os.path.normpath(file) for file in args.exclude}
    excluded_urls = sorted({url for value in args.exclude_urls for url in value.split(",") if url})
    files = list(markdown_files(args.folder, excluded_files))
    if not files:
        # lychee requires at least one input.
        print(f"No Markdown files to check in {args.folder}.")
        return 0

    with tempfile.TemporaryDirectory() as folder:
        report_file = os.path.join(folder, "report.json")
        command = [
            args.lychee,
            "--no-progress",
            # Adds the links that pass and the excluded links to the report, which are listed in the log.
            "--verbose",
            "--format", "json",
            "--output", report_file,
            "--scheme", "http",
            "--scheme", "https",
            "--max-retries", str(args.retry_count - 1),
            "--retry-wait-time", "2",
            "--timeout", str(args.timeout),
            "--host-concurrency", "1",
            "--host-request-interval", args.request_interval,
        ]
        # An empty pattern would match every URL, such as when a step that outputs one didn't run.
        for pattern in [exact_pattern(url) for url in excluded_urls] + [p for p in args.exclude_pattern if p]:
            command += ["--exclude", pattern]
        # lychee exits with 2 when links fail; any other failure means it didn't finish the check. Its own output
        # repeats the report, so it's only shown then.
        try:
            completed = subprocess.run(command + ["--", *files], capture_output=True, text=True, errors="replace")
        except OSError as error:
            print(f"lychee could not be started: {error}", file=sys.stderr)
            return 1
        if completed.returncode not in (0, 2) or not os.path.exists(report_file):
            print(completed.stdout + completed.stderr, file=sys.stderr)
            print(f"lychee exited with {completed.returncode} without a report", file=sys.stderr)
            return 1
        with open(report_file, encoding="utf-8") as handle:
            report = json.load(handle)

    # Failed links per file and line; timeouts may be temporary.
    failures = []
    for kind in ("error_map", "timeout_map"):
        for file, entries in report.get(kind, {}).items():
            file = file.replace(os.sep, "/")
            for entry in entries:
                url = link_of(entry)
                # lychee has a position for each link it finds in Markdown, but its report allows a link without one.
                line = (entry.get("span") or {}).get("line") or line_of(file, url)
                severity, reason = ("warning", "timeout") if kind == "timeout_map" else classify(entry)
                failures.append((file, line, url, severity, reason))
    counts = {severity: len({f[2] for f in failures if f[3] == severity}) for severity in ("error", "warning")}

    # The result of each URL, the worst when it fails in one file and passes in another.
    labels = {}
    for kind, label in (("excluded_map", "excluded"), ("success_map", "ok")):
        for entries in report.get(kind, {}).values():
            # Local links are excluded by their scheme; the site link check covers them.
            labels.update((entry["url"], label) for entry in entries if entry["url"].startswith(("http://", "https://")))
    for _, _, url, severity, _ in failures:
        if labels.get(url) != "failed":
            labels[url] = "failed" if severity == "error" else "warning"
    for url in sorted(labels):
        print(f"  {labels[url]:8}  {url}")
    print(
        f"Checked {report['unique']} URLs, linked {report['total']} times; "
        f"{report['excludes']} excluded, {counts['error']} failed, {counts['warning']} possibly blocked."
    )
    for file, line, url, severity, reason in sorted(failures):
        message = f"{url} failed: {reason}" if severity == "error" else f"{url} could not be confirmed: {reason}, possibly blocked or temporary"
        annotate(severity, file, line, message)
    return 1 if counts["error"] else 0


if __name__ == "__main__":
    sys.exit(main())
