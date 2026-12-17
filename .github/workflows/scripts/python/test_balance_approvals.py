"""
Unit tests for the counting rules in balance_approvals.py. No API calls.

Run from this directory:
    python -m unittest test_balance_approvals
"""

import unittest

from balance_approvals import BALANCE_LABEL, MAX_DESCRIPTION_LENGTH, Result, Review, changed_paths, combine, evaluate

LEAD = "Lead"
SENIORS = ["SeniorA", "SeniorB", "SeniorC"]
ASSOCIATE = "Associate"
INACTIVE = "Inactive"  # removed from the team, so just another non-member to the check
BALANCE = [BALANCE_LABEL]
BALANCE_FILES = ["units/UEL0001/UEL0001_unit.bp"]

_clock = 0


def review(login, state):
    """A review submitted one second after the previous one."""
    global _clock
    _clock += 1
    return Review(login, state, f"2026-12-13T00:{_clock // 60:02d}:{_clock % 60:02d}Z")


def dismissed(r):
    """GitHub dismisses a review in place: the same review, state DISMISSED, original time."""
    return Review(r.login, "DISMISSED", r.submitted_at)


def run(author, reviews, labels=BALANCE, files=BALANCE_FILES, members=SENIORS, leads=(LEAD,)):
    return evaluate(author, labels, reviews, members, leads, files)


class EvaluateTests(unittest.TestCase):
    def test_non_balance_pr_passes(self):
        result = run(ASSOCIATE, [], labels=["area: ui"])
        self.assertEqual((result.state, result.description), ("success", "Not a balance PR"))

    def test_old_balance_labels_do_not_count(self):
        self.assertEqual(run(ASSOCIATE, [], labels=["area: balance"]).description, "Not a balance PR")

    def test_non_member_author_one_approval(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED")])
        self.assertEqual((result.state, result.description), ("failure", "1/2: approved by SeniorA"))

    def test_non_member_author_two_approvals(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), review("SeniorB", "APPROVED")])
        self.assertEqual((result.state, result.description), ("success", "2/2: approved by SeniorA, SeniorB"))

    def test_non_member_author_no_approvals(self):
        result = run(ASSOCIATE, [])
        self.assertEqual((result.state, result.description), ("failure", "0/2"))

    def test_member_author_one_other_approval(self):
        result = run("SeniorA", [review("SeniorB", "APPROVED")])
        self.assertEqual((result.state, result.description), ("success", "2/2: approved by SeniorA (as author), SeniorB"))

    def test_member_author_no_approvals(self):
        result = run("SeniorA", [])
        self.assertEqual((result.state, result.description), ("failure", "1/2: approved by SeniorA (as author)"))

    def test_author_self_approval_not_counted_twice(self):
        result = run("SeniorA", [review("SeniorA", "APPROVED")])
        self.assertEqual((result.state, result.description), ("failure", "1/2: approved by SeniorA (as author)"))

    def test_lead_approval_counts(self):
        result = run(ASSOCIATE, [review(LEAD, "APPROVED"), review("SeniorA", "APPROVED")])
        self.assertEqual(result.state, "success")

    def test_lead_as_author_counts(self):
        result = run(LEAD, [review("SeniorA", "APPROVED")])
        self.assertEqual((result.state, result.description), ("success", "2/2: approved by Lead (as author), SeniorA"))

    def test_lead_listed_only_in_child_team_counts(self):
        result = run(ASSOCIATE, [review(LEAD, "APPROVED")], members=SENIORS, leads=[LEAD])
        self.assertEqual(result.description, "1/2: approved by Lead")

    def test_lead_listed_in_both_teams_counts_once(self):
        result = run(ASSOCIATE, [review(LEAD, "APPROVED")], members=SENIORS + [LEAD], leads=[LEAD])
        self.assertEqual(result.description, "1/2: approved by Lead")

    def test_associate_and_inactive_approvals_do_not_count(self):
        result = run(ASSOCIATE, [review(ASSOCIATE, "APPROVED"), review(INACTIVE, "APPROVED")])
        self.assertEqual((result.state, result.description), ("failure", "0/2"))

    def test_approve_then_request_changes_cancels_and_blocks(self):
        result = run("SeniorA", [review("SeniorB", "APPROVED"), review("SeniorB", "CHANGES_REQUESTED")])
        self.assertEqual((result.state, result.description), ("failure", "Changes requested by SeniorB"))

    def test_dismissed_approval_not_counted(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), dismissed(review("SeniorB", "APPROVED"))])
        self.assertEqual((result.state, result.description), ("failure", "1/2: approved by SeniorA"))

    def test_same_member_approving_twice_counts_once(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), review("SeniorA", "APPROVED")])
        self.assertEqual(result.description, "1/2: approved by SeniorA")

    def test_comment_after_approval_keeps_it(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), review("SeniorA", "COMMENTED"), review("SeniorB", "APPROVED")])
        self.assertEqual(result.state, "success")

    def test_pending_review_ignored(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), Review("SeniorA", "PENDING", None)])
        self.assertEqual(result.description, "1/2: approved by SeniorA")

    def test_member_changes_request_blocks_two_approvals(self):
        reviews = [review("SeniorA", "APPROVED"), review("SeniorB", "APPROVED"), review("SeniorC", "CHANGES_REQUESTED")]
        result = run(ASSOCIATE, reviews)
        self.assertEqual((result.state, result.description), ("failure", "Changes requested by SeniorC"))

    def test_dismissed_changes_request_lifts_block_without_counting(self):
        reviews = [
            dismissed(review("SeniorC", "CHANGES_REQUESTED")),
            review("SeniorA", "APPROVED"),
            review("SeniorB", "APPROVED"),
        ]
        result = run(ASSOCIATE, reviews)
        self.assertEqual((result.state, result.description), ("success", "2/2: approved by SeniorA, SeniorB"))

    def test_dismissed_changes_request_does_not_restore_earlier_approval(self):
        reviews = [review("SeniorC", "APPROVED"), dismissed(review("SeniorC", "CHANGES_REQUESTED"))]
        result = run(ASSOCIATE, reviews)
        self.assertEqual((result.state, result.description), ("failure", "0/2"))

    def test_approval_after_dismissed_changes_request_counts(self):
        reviews = [dismissed(review("SeniorC", "CHANGES_REQUESTED")), review("SeniorC", "APPROVED")]
        self.assertEqual(run(ASSOCIATE, reviews).description, "1/2: approved by SeniorC")

    def test_non_member_changes_request_does_not_block(self):
        reviews = [review("SeniorA", "APPROVED"), review("SeniorB", "APPROVED"), review(ASSOCIATE, "CHANGES_REQUESTED")]
        self.assertEqual(run("Someone", reviews).state, "success")

    def test_logins_compared_case_insensitively(self):
        result = run(ASSOCIATE, [review("seniora", "APPROVED"), review("SENIORB", "APPROVED")])
        self.assertEqual(result.state, "success")

    def test_reviews_ordered_by_time_not_by_input_order(self):
        later = Review("SeniorA", "CHANGES_REQUESTED", "2026-12-14T00:00:00Z")
        earlier = Review("SeniorA", "APPROVED", "2026-12-13T00:00:00Z")
        self.assertEqual(run(ASSOCIATE, [later, earlier]).description, "Changes requested by SeniorA")


class CheckFilesTests(unittest.TestCase):
    FILES = [".github/workflows/scripts/python/balance_approvals.py"]

    def test_non_balance_pr_changing_check_needs_lead(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED")], labels=[], files=self.FILES)
        self.assertEqual((result.state, result.description), ("failure", "Changes the approval check: needs Balance Team Lead approval"))

    def test_non_balance_pr_changing_check_passes_with_lead(self):
        result = run(ASSOCIATE, [review(LEAD, "APPROVED")], labels=[], files=self.FILES)
        self.assertEqual(result.state, "success")

    def test_lead_authored_check_change_passes(self):
        self.assertEqual(run(LEAD, [], labels=[], files=self.FILES).state, "success")

    def test_balance_pr_changing_check_needs_lead_and_count(self):
        result = run(ASSOCIATE, [review(LEAD, "APPROVED")], files=self.FILES)
        self.assertEqual((result.state, result.description), ("failure", "1/2: approved by Lead"))
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), review("SeniorB", "APPROVED")], files=self.FILES)
        self.assertEqual(result.description, "Changes the approval check: needs Balance Team Lead approval")


class ApiHelperTests(unittest.TestCase):
    def test_rename_counts_old_and_new_path(self):
        files = [{"filename": ".github/workflows/x.yaml", "previous_filename": ".github/workflows/balance-approvals-review.yaml"}]
        paths = changed_paths(files)
        self.assertIn(".github/workflows/balance-approvals-review.yaml", paths)
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), review("SeniorB", "APPROVED")], labels=[], files=paths)
        self.assertEqual(result.description, "Changes the approval check: needs Balance Team Lead approval")

    def test_shared_head_commit_takes_most_restrictive_result(self):
        balance = (1, Result("failure", "0/2"))
        unlabelled = (2, Result("success", "Not a balance PR"))
        result = combine([unlabelled, balance])
        self.assertEqual((result.state, result.description), ("failure", "#1: 0/2"))

    def test_error_beats_failure(self):
        result = combine([(1, Result("failure", "0/2")), (2, Result("error", "Could not read the pull request"))])
        self.assertEqual(result.state, "error")

    def test_single_result_unchanged(self):
        only = Result("success", "Not a balance PR")
        self.assertIs(combine([(1, only)]), only)


class DescriptionTests(unittest.TestCase):
    def test_description_fits_status_limit(self):
        members = [f"AVeryLongGitHubUserName{i:02d}" for i in range(12)]
        for state in ("APPROVED", "CHANGES_REQUESTED"):
            reviews = [review(login, state) for login in members]
            result = run(members[0], reviews, members=members)
            self.assertLessEqual(len(result.description), MAX_DESCRIPTION_LENGTH)
            self.assertTrue(result.description.endswith("..."))

    def test_summary_lists_each_reviewer(self):
        result = run(ASSOCIATE, [review("SeniorA", "APPROVED"), review(ASSOCIATE, "APPROVED")])
        text = "\n".join(result.summary)
        self.assertIn("| `SeniorA` | approved | Balance Team Senior Member | approval |", text)
        self.assertIn("| `Associate` | approved | no |  |", text)


if __name__ == "__main__":
    unittest.main()
