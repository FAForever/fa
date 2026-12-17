"""
Checks whether a balance pull request has the approvals the Balance Team statute requires, and posts
the result as the `Balance Team approvals` check run on the pull request's head commit.

The rule: a PR labelled `balance: needs review` needs 2 approvals from Balance Team Senior Members.
The author counts as one if they are a Balance Team Senior Member, and the Balance Team Lead counts as
a Balance Team Senior Member. A member's latest "changes requested" review blocks the PR until it is
dismissed or replaced by an approval. A PR that changes this check's own files needs an approval from
the Balance Team Lead, whatever its labels.

Membership comes from two GitHub teams: `balance-team` (Balance Team Senior Members) and its child
team `balance-team-lead` (the Balance Team Lead). Both the team reads and the check run use the
Balance Team GitHub App's token (`APP_TOKEN`). Posting as the App lets the required check accept
results from the App only, so nobody can fake the result with their own token or a workflow in their
own branch. Pull requests are read with the workflow's own token (`GITHUB_TOKEN`), which also posts
the error result when the App token is missing, so the problem shows on the PR.

This script only talks to the GitHub API. It never reads files from the pull request.

Usage:
    python balance_approvals.py --pr 1234
    python balance_approvals.py --head owner:branch
    python balance_approvals.py --balance
    python balance_approvals.py --all
"""

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from typing import Dict, Iterable, List, Optional, Sequence, Set, Tuple

BALANCE_LABEL = "balance: needs review"
CHECK_NAME = "Balance Team approvals"
REQUIRED_APPROVALS = 2
MEMBER_TEAM = "balance-team"
LEAD_TEAM = "balance-team-lead"
MAX_DESCRIPTION_LENGTH = 140

# Files that make up this check. A PR that changes any of them needs the Balance Team Lead's approval,
# so the check can't be weakened through a PR that it would otherwise pass as "not a balance PR".
CHECK_FILES = frozenset(
    {
        ".github/CODEOWNERS",
        ".github/workflows/balance-approvals.yaml",
        ".github/workflows/balance-approvals-review.yaml",
        ".github/workflows/balance-approvals-tests.yaml",
        ".github/workflows/scripts/python/balance_approvals.py",
        ".github/workflows/scripts/python/test_balance_approvals.py",
    }
)

API_URL = "https://api.github.com"


@dataclass
class Review:
    login: str
    state: str
    submitted_at: Optional[str]


@dataclass
class Result:
    state: str  # "success", "failure", or "error"
    description: str
    summary: List[str] = field(default_factory=list)


def _latest_states(reviews: Iterable[Review]) -> Dict[str, Review]:
    """Each reviewer's latest review that decides anything, keyed by lowercase login.

    Comments don't replace an earlier state, and pending reviews aren't submitted yet. A dismissed
    review does replace it: dismissing a changes request lifts the block, dismissing an approval
    removes it.
    """
    deciding = [r for r in reviews if r.state in ("APPROVED", "CHANGES_REQUESTED", "DISMISSED") and r.submitted_at]
    # ISO 8601 timestamps in UTC sort correctly as strings; sorted() is stable for equal times.
    deciding.sort(key=lambda r: r.submitted_at)
    latest: Dict[str, Review] = {}
    for review in deciding:
        latest[review.login.lower()] = review
    return latest


def _shorten(text: str) -> str:
    if len(text) <= MAX_DESCRIPTION_LENGTH:
        return text
    return text[: MAX_DESCRIPTION_LENGTH - 3].rstrip(", ") + "..."


def evaluate(
    author: str,
    labels: Sequence[str],
    reviews: Iterable[Review],
    members: Iterable[str],
    leads: Iterable[str],
    changed_files: Iterable[str],
) -> Result:
    """Decides the result for one pull request. Pure: no API calls."""
    lead_set: Set[str] = {login.lower() for login in leads}
    member_set: Set[str] = {login.lower() for login in members} | lead_set
    author_key = author.lower()

    is_balance = BALANCE_LABEL in labels
    changes_check = bool(CHECK_FILES.intersection(changed_files))

    latest = _latest_states(reviews)

    summary = [
        f"Author: `{author}`" + (" (Balance Team Senior Member)" if author_key in member_set else ""),
        f"Balance PR (`{BALANCE_LABEL}`): {'yes' if is_balance else 'no'}",
        f"Changes this check's files: {'yes' if changes_check else 'no'}",
        "",
        "| Reviewer | Latest review | Balance Team role | Counted |",
        "|---|---|---|---|",
    ]
    for key, review in latest.items():
        if key in lead_set:
            role = "Balance Team Lead"
        elif key in member_set:
            role = "Balance Team Senior Member"
        else:
            role = "no"
        counted = "approval" if review.state == "APPROVED" and key in member_set and key != author_key else ""
        if review.state == "CHANGES_REQUESTED" and key in member_set:
            counted = "blocks"
        summary.append(f"| `{review.login}` | {review.state.lower()} | {role} | {counted} |")
    if not latest:
        summary.append("| (none) | | | |")
    summary.append("")

    if not is_balance and not changes_check:
        return Result("success", "Not a balance PR", summary)

    blockers = [r.login for key, r in latest.items() if r.state == "CHANGES_REQUESTED" and key in member_set]
    if blockers:
        return Result("failure", _shorten("Changes requested by " + ", ".join(blockers)), summary)

    approvers = [r.login for key, r in latest.items() if r.state == "APPROVED" and key in member_set and key != author_key]

    if changes_check:
        lead_approved = author_key in lead_set or any(login.lower() in lead_set for login in approvers)
        if not lead_approved:
            return Result("failure", "Changes the approval check: needs Balance Team Lead approval", summary)
        if not is_balance:
            return Result("success", "Not a balance PR; check change approved by the Balance Team Lead", summary)

    names = ([f"{author} (as author)"] if author_key in member_set else []) + approvers
    count = len(names)
    description = f"{count}/{REQUIRED_APPROVALS}"
    if names:
        description += ": approved by " + ", ".join(names)
    state = "success" if count >= REQUIRED_APPROVALS else "failure"
    return Result(state, _shorten(description), summary)


# --- GitHub API ------------------------------------------------------------------------------------


class GitHub:
    def __init__(self, token: str):
        self.token = token

    def _request(self, method: str, url: str, body: Optional[dict] = None):
        if not url.startswith("http"):
            url = API_URL + url
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(url, data=data, method=method)
        request.add_header("Accept", "application/vnd.github+json")
        request.add_header("X-GitHub-Api-Version", "2022-11-28")
        request.add_header("Authorization", f"Bearer {self.token}")
        if data is not None:
            request.add_header("Content-Type", "application/json")
        with urllib.request.urlopen(request) as response:
            payload = json.loads(response.read() or b"null")
            return payload, response.headers.get("Link", "")

    def get(self, url: str):
        return self._request("GET", url)[0]

    def post(self, url: str, body: dict):
        return self._request("POST", url, body)[0]

    def get_all(self, url: str) -> list:
        """Follows `next` links, 100 items per page, so busy PRs don't lose their latest reviews."""
        url += ("&" if "?" in url else "?") + "per_page=100"
        items: list = []
        while url:
            page, link = self._request("GET", url)
            items.extend(page)
            match = re.search(r'<([^>]+)>;\s*rel="next"', link)
            url = match.group(1) if match else ""
        return items


def team_logins(api: GitHub, org: str, team: str) -> List[str]:
    return [member["login"] for member in api.get_all(f"/orgs/{org}/teams/{team}/members")]


def changed_paths(files: Iterable[dict]) -> List[str]:
    """Every path a PR touches. A rename lists the new path in `filename` and the old one in
    `previous_filename`, and both count: renaming a check file away must still need the lead."""
    paths: List[str] = []
    for f in files:
        paths.append(f["filename"])
        if f.get("previous_filename"):
            paths.append(f["previous_filename"])
    return paths


SEVERITY = {"success": 0, "failure": 1, "error": 2}


def combine(results: List[Tuple[int, Result]]) -> Result:
    """One result for a commit that is the head of several PRs: the most restrictive one wins.

    A check run belongs to a commit, not to a PR, so without this an unlabelled PR with the same head
    commit could post "Not a balance PR" over a balance PR's failing result.
    """
    number, worst = max(results, key=lambda item: SEVERITY[item[1].state])
    if len(results) == 1:
        return worst
    summary: List[str] = []
    for other, result in results:
        summary += [f"### #{other}: {result.state}, {result.description}", ""] + result.summary
    return Result(worst.state, _shorten(f"#{number}: {worst.description}"), summary)


def pr_result(api: GitHub, repo: str, pr: dict, members: List[str], leads: List[str], roster_error: str) -> Result:
    number = pr["number"]
    try:
        reviews = [
            Review(r["user"]["login"], r["state"], r.get("submitted_at"))
            for r in api.get_all(f"/repos/{repo}/pulls/{number}/reviews")
            if r.get("user")
        ]
        files = changed_paths(api.get_all(f"/repos/{repo}/pulls/{number}/files"))
    except (urllib.error.URLError, OSError) as error:
        return Result("error", "Could not read the pull request", [f"Error: {error}"])
    labels = [label["name"] for label in pr["labels"]]
    result = evaluate(pr["user"]["login"], labels, reviews, members, leads, files)
    if roster_error and result.description != "Not a balance PR":
        # Without the roster a balance PR can't be judged: report an error instead of a count.
        return Result("error", "Could not read the Balance Team members", result.summary)
    return result


def post_check(api: GitHub, repo: str, sha: str, result: Result, details_url: str):
    """Posts the result as a completed check run. Its title is the one-line result shown in the PR's
    checks box, and its summary, shown in the Checks tab, lists every reviewer's latest review."""
    body = {
        "name": CHECK_NAME,
        "head_sha": sha,
        "status": "completed",
        "conclusion": "success" if result.state == "success" else "failure",
        "output": {"title": _shorten(result.description), "summary": "\n".join(result.summary)},
    }
    if details_url:
        body["details_url"] = details_url
    api.post(f"/repos/{repo}/check-runs", body)


def write_summary(lines: List[str]):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    text = "\n".join(lines) + "\n"
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(text)
    else:
        print(text)


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    which = parser.add_mutually_exclusive_group(required=True)
    which.add_argument("--pr", type=int, help="pull request number")
    which.add_argument("--head", help="check the open pull requests from this `owner:branch` (after a review)")
    which.add_argument("--balance", action="store_true", help="check every open balance pull request (hourly)")
    which.add_argument("--all", action="store_true", help="check every open pull request")
    args = parser.parse_args(argv)

    repo = os.environ["GITHUB_REPOSITORY"]
    org = repo.split("/")[0]
    api = GitHub(os.environ["GITHUB_TOKEN"])
    app_token = os.environ.get("APP_TOKEN", "")
    check_api = GitHub(app_token) if app_token else api
    run_url = ""
    if os.environ.get("GITHUB_RUN_ID"):
        run_url = f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{repo}/actions/runs/{os.environ['GITHUB_RUN_ID']}"

    default_branch = os.environ.get("DEFAULT_BRANCH") or api.get(f"/repos/{repo}")["default_branch"]
    # Only PRs into the default branch: the required check applies there, and other PRs are checked
    # once they're retargeted.
    open_prs = api.get_all(f"/repos/{repo}/pulls?state=open&base={urllib.parse.quote(default_branch, safe='')}")

    def head_of(pr: dict) -> str:
        owner = (pr["head"].get("repo") or {}).get("owner", {}).get("login", "")
        return f"{owner}:{pr['head']['ref']}"

    if args.pr:
        targets = [pr for pr in open_prs if pr["number"] == args.pr]
    elif args.head:
        # Reviews on fork PRs don't say which PR they were on, but their run says which branch.
        targets = [pr for pr in open_prs if head_of(pr).lower() == args.head.lower()]
    elif args.balance:
        targets = [pr for pr in open_prs if any(label["name"] == BALANCE_LABEL for label in pr["labels"])]
    else:
        targets = open_prs
    if not targets:
        write_summary(["No matching open pull request into the default branch.", ""])

    roster_error = ""
    members: List[str] = []
    leads: List[str] = []
    try:
        if not app_token:
            raise RuntimeError("APP_TOKEN is not set")
        team_api = GitHub(app_token)
        leads = team_logins(team_api, org, LEAD_TEAM)
        members = sorted(set(team_logins(team_api, org, MEMBER_TEAM)) | set(leads))
        write_summary(
            [
                f"Balance Team Lead: {', '.join(f'`{login}`' for login in leads) or '(none)'}",
                f"Balance Team Senior Members: {', '.join(f'`{login}`' for login in members) or '(none)'}",
                "",
            ]
        )
    except (RuntimeError, urllib.error.HTTPError) as error:
        roster_error = str(error)
        write_summary([f"Could not read the Balance Team: {roster_error}", ""])

    failed = False
    for sha in dict.fromkeys(pr["head"]["sha"] for pr in targets):
        sharing = [pr for pr in open_prs if pr["head"]["sha"] == sha]
        result = combine([(pr["number"], pr_result(api, repo, pr, members, leads, roster_error)) for pr in sharing])
        failed = failed or result.state == "error"
        try:
            post_check(check_api, repo, sha, result, run_url)
        except (urllib.error.URLError, OSError) as error:
            write_summary([f"Could not post the check on {sha}: {error}", ""])
            failed = True
        numbers = ", ".join(f"#{pr['number']}" for pr in sharing)
        write_summary([f"## {numbers}: {result.state}, {result.description}", ""] + result.summary)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
