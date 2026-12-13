import pytest
from evaluate_grades import evaluate


def test_boundary_and_missing():
    rows = [dict(submission=str(i), subject="Physics", maximum="50", teacher="40",
                 automatic="41.5") for i in range(50)]
    rows[-1]["automatic"] = ""
    summary = evaluate(rows)["overall"]
    assert summary["missing"] == 1
    assert summary["agreement_percent"] == 98
    assert summary["meets_numeric_target"]
    rows[0]["automatic"] = "41.5001"
    assert not evaluate(rows)["overall"]["meets_numeric_target"]
    with pytest.raises(ValueError):
        evaluate([rows[0], rows[0]])
