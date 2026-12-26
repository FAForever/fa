#!/usr/bin/env python3
"""Adds the notes of the game's engine to the changelog snippets.

The engine is released from FAForever/scfa-re. Each of its releases is named
`<deployment>_<engine version>_<run>`, for example `fafdevelop_2026.12.005_7`,
and has a `faf-notes.json` attached:

    {"tag": "2026.12.005",
     "summary": [{"category": "Bug Fixes", "notes": ["...", "..."]}, ...], ...}

A deployment gets the notes of the engine version that it runs and of all
versions before it, except for the versions that the changelog of an earlier
patch links to. Those were part of that patch, similar to how the snippets are
deleted once they are part of a patch.

The notes are written as `<snippet type>.engine.md` next to the snippets, so
that `changelog-combine.sh` includes them in the sections of the changelog.
`engine.md` has the links to the engine releases, which list every change.

Usage: changelog_engine.py <deployment> [--snippets DIR] [--posts DIR]

Requires `gh` authenticated through GH_TOKEN. When the notes can not be read
there is a warning instead of an error, so that it does not block a deployment.
The next changelog then includes them.
"""

import argparse
import json
import re
import subprocess
from pathlib import Path

REPOSITORY = "FAForever/scfa-re"
NOTES_FILE = "faf-notes.json"
GH_TIMEOUT = 60  # seconds

# The deployment whose engine is used. The executable of FAF Develop is copied
# to FAF upon a game release, see also docs/deployment.md
ENGINE_OF = {"faf": "fafdevelop", "fafbeta": "fafbeta", "fafdevelop": "fafdevelop"}

# The categories in the notes of the engine and the matching snippet types
SNIPPET_TYPES = {
    "bug fixes": "fix",
    "balance": "balance",
    "features": "features",
    "graphics": "graphics",
    "ai": "ai",
    "performance": "performance",
    "other changes": "other",
}

VERSION = r"\d{4}\.\d{2}\.\d{3,}"
RELEASE_NAME = re.compile(rf"([a-z]+)_({VERSION})_\d+")
RELEASE_LINK = re.compile(rf"github\.com/{REPOSITORY}/releases/tag/[a-z]+_({VERSION})_\d+")

ENGINE_SECTION = """## Engine

The changes marked with an engine version are part of the game's executable. These pages list all changes of each version:

{links}

"""


def warn(message, error):
    # A failed `gh` explains itself in its error output
    lines = (getattr(error, "stderr", None) or "").strip().splitlines()
    print(f"::warning title=Engine notes::{message}: {lines[-1] if lines else repr(error)}")


def gh_api(*args):
    return subprocess.run(["gh", "api", *args], check=True, capture_output=True, text=True, encoding="utf-8",
                          timeout=GH_TIMEOUT).stdout


def list_releases():
    """The releases of the engine as dictionaries, in no particular order."""
    fields = "{name: .tag_name, url: .html_url, published: .published_at, assets: [.assets[] | {name, id}]}"
    lines = gh_api("--paginate", f"repos/{REPOSITORY}/releases?per_page=100", "--jq", f".[] | {fields}")
    return [json.loads(line) for line in lines.splitlines() if line.strip()]


def read_notes(release):
    """The notes that are attached to a release, None if there are none."""
    for asset in release["assets"]:
        if asset["name"] == NOTES_FILE:
            url = f"repos/{REPOSITORY}/releases/assets/{asset['id']}"
            return json.loads(gh_api("-H", "Accept: application/octet-stream", url))
    return None


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def released_versions(posts):
    """The engine versions that the changelogs of earlier patches link to."""
    versions = set()
    for post in posts.glob("[0-9]*.md"):
        versions.update(RELEASE_LINK.findall(post.read_text(encoding="utf-8")))
    return versions


def select_releases(releases, deployment, released):
    """One release for each engine version that is new in the deployment, as (version, release), oldest first."""
    named = []
    for release in releases:
        match = RELEASE_NAME.fullmatch(release["name"])
        if match and release["published"]:
            named.append((*match.groups(), release))

    engine_of = ENGINE_OF[deployment]
    deployed = [entry for entry in named if entry[0] == engine_of]
    if not deployed:
        return []

    # An earlier version is released again to roll back, so the last release counts and not the highest version
    current = max(deployed, key=lambda entry: entry[2]["published"])[1]

    selected = {}
    # The executable also has the changes of earlier versions that were only released for another deployment.
    # The same version can be released more than once, prefer the last release for this deployment.
    for _, version, release in sorted(named, key=lambda entry: (entry[0] == engine_of, entry[2]["published"])):
        if version_key(version) <= version_key(current) and version not in released:
            selected[version] = release
    return sorted(selected.items(), key=lambda item: version_key(item[0]))


def format_note(note, version):
    text = " ".join(note.split()).removesuffix(".")
    return f"- {text} (engine {version})."


def collect(releases, read=read_notes):
    """The changelog lines by snippet type, and the (version, link) of each release that has notes."""
    lines, links = {}, []
    for version, release in releases:
        try:
            notes = read(release)
            if notes is None:
                print(f"{release['name']} has no {NOTES_FILE}")
                continue
            found = [
                (SNIPPET_TYPES.get(section["category"].lower(), "other"), format_note(note, version))
                for section in notes["summary"]
                for note in section["notes"]
            ]
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError) as error:
            warn(f"The notes of {release['name']} can not be read and are left out", error)
            continue
        for snippet_type, line in found:
            lines.setdefault(snippet_type, []).append(line)
        links.append((version, release["url"]))
    return lines, links


def write_snippets(folder, lines, links):
    for snippet_type, entries in lines.items():
        (folder / f"{snippet_type}.engine.md").write_text("\n".join(entries) + "\n", encoding="utf-8")
    if links:
        text = "\n".join(f"- [{version}]({url})" for version, url in links)
        (folder / "engine.md").write_text(ENGINE_SECTION.format(links=text), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description="Adds the notes of the engine to the changelog snippets.")
    parser.add_argument("deployment", choices=sorted(ENGINE_OF))
    parser.add_argument("--snippets", type=Path, default=Path("."), help="Directory containing the snippets")
    parser.add_argument("--posts", type=Path, default=Path("../../docs/_posts"),
                        help="Directory containing the changelogs of earlier patches")
    args = parser.parse_args()

    try:
        releases = list_releases()
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        warn(f"The releases of {REPOSITORY} can not be read, the changelog has no engine notes", error)
        return

    selected = select_releases(releases, args.deployment, released_versions(args.posts))
    lines, links = collect(selected)
    write_snippets(args.snippets, lines, links)
    print(f"Added {sum(map(len, lines.values()))} notes of {len(links)} engine releases")


if __name__ == "__main__":
    main()
