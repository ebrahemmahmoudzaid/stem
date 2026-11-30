"""Grading engine unit tests (no OMR involved)."""
import pytest

from app.services.grading_service import ExtractedAnswer as E, grade


KEY = {1: "A", 2: "B", 3: "C", 4: "D", 5: "A"}


def test_all_correct():
    r = grade([E(q, a) for q, a in KEY.items()], KEY, 5)
    assert (r.correct, r.wrong, r.unanswered, r.needs_review, r.percentage) == (5, 0, 0, 0, 100.0)
    assert r.score == "5/5"


def test_example_from_spec_80_percent():
    key = {q: "A" for q in range(1, 21)}
    ex = [E(q, "A") for q in range(1, 17)] + [E(q, "B") for q in (17, 18, 19)] + [E(20, None, "blank")]
    r = grade(ex, key, 20)
    assert (r.correct, r.wrong, r.unanswered, r.percentage) == (16, 3, 1, 80.0)


def test_empty_answers_are_unanswered_not_correct():
    r = grade([], KEY, 5)
    assert r.unanswered == 5 and r.correct == 0 and r.percentage == 0.0
    assert all(d.status == "unanswered" and d.selected_answer is None for d in r.details)


def test_multiple_answers_need_review_never_correct():
    r = grade([E(1, None, "multiple", 0.9, ["A", "C"])], KEY, 1)
    assert r.needs_review == 1 and r.correct == 0
    assert r.details[0].selected_answer == "A/C" and r.details[0].status == "needs_review"


def test_uncertain_low_confidence_needs_review():
    r = grade([E(1, "A", "answered", 0.3)], KEY, 1)
    assert r.needs_review == 1 and r.correct == 0
    r = grade([E(1, None, "needs_review", 0.4, ["A?"])], KEY, 1)
    assert r.needs_review == 1 and r.details[0].selected_answer == "A?"


def test_only_first_n_questions_counted():
    r = grade([E(q, "A") for q in range(1, 101)], {q: "A" for q in range(1, 101)}, 30)
    assert r.total_questions == 30 and r.correct == 30 and len(r.details) == 30


def test_invalid_total():
    with pytest.raises(ValueError):
        grade([], {}, 0)
