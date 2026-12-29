"""The lab must fail if the backend finishes but expected work was lost."""
import pytest

from assess import meets_expectations, supported, topics


def test_completed_source_with_one_task_is_insufficient():
    summary = topics("PDF invoices, testing, logout, staging.")
    observed = dict(exactQuotes=1, tasks=1, requirements=0, pdfRequirement=False, pdfTestAssigned=False,
                    logoutFix=False, stagingTask=True, csvTask=False, csvDraft=False, pdfDraft=False, published=0)
    assert not meets_expectations(observed, summary, 1)


@pytest.mark.parametrize("missing", ["logoutFix", "pdfTestAssigned", "pdfDraft", "pdfRequirement", "stagingTask", "excludedCSV"])
def test_require_all_expected_results_and_no_publication(missing):
    summary = topics("PDF invoices, logout, staging.")
    good = dict(exactQuotes=6, tasks=3, requirements=2, pdfRequirement=True, pdfTestAssigned=True,
                logoutFix=True, stagingTask=True, csvTask=False, csvDraft=False, pdfDraft=True, excludedCSV=True, published=0)
    assert meets_expectations(good, summary, 6)
    assert not meets_expectations(dict(good, **{missing: False}), summary, 6)
    assert not meets_expectations(dict(good, published=1), summary, 6)
    assert not meets_expectations(dict(good, csvDraft=True), summary, 6)
    assert not meets_expectations(good, topics("PDF invoices"), 6)


def test_ordered_quotes_only():
    item = {"evidence": "First ... Second", "evidenceLines": [1, 2]}
    assert supported(item, {1: "First", 2: "Second"})
    assert not supported(item, {1: "Second", 2: "First"})


@pytest.mark.parametrize("phrase", ["Unexpected logout", "A bug logs users out", "Logging the user out", "Users are logged out"])
def test_logout_phrasings(phrase):
    assert topics(phrase)[5] == 1
    assert topics("A bug causes a lookout")[5] == 0
