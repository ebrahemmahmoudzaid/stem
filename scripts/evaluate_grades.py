"""Evaluate the frozen, uncorrected exam scores against independent teacher marks."""
import csv
import json
import sys
from collections import defaultdict
from decimal import Decimal
from pathlib import Path


def evaluate(rows):
    seen = set()
    groups = defaultdict(list)
    for row in rows:
        key = row["submission"].strip()
        subject = row["subject"].strip()
        if not key or key in seen or not subject:
            raise ValueError("Supply unique submission codes and a subject")
        seen.add(key)
        total, teacher = Decimal(row["maximum"]), Decimal(row["teacher"])
        automatic = row["automatic"].strip()
        score = Decimal(automatic) if automatic else None
        if not total.is_finite() or total <= 0 or not teacher.is_finite() or not 0 <= teacher <= total:
            raise ValueError("Invalid teacher mark or maximum")
        if score is not None and (not score.is_finite() or not 0 <= score <= total):
            raise ValueError("Invalid automatic mark")
        error = None if score is None else abs(score - teacher) * 100 / total
        groups[subject].append(error)
    if not seen:
        raise ValueError("No validation data")

    def summarize(errors):
        hits = sum(e is not None and e <= 3 for e in errors)
        n = len(errors)
        return {"count": n, "within_3pp": hits, "missing": errors.count(None),
                "over_10pp": sum(e is not None and e > 10 for e in errors),
                "agreement_percent": hits * 100 / n, "meets_numeric_target": hits * 100 >= 98 * n}

    return {"overall": summarize([e for group in groups.values() for e in group]),
            "subjects": {subject: summarize(group) for subject, group in groups.items()}}


if __name__ == "__main__":
    with Path(sys.argv[1]).open(encoding="utf-8-sig", newline="") as stream:
        report = evaluate(csv.DictReader(stream))
    print(json.dumps(report, indent=2))
    sys.exit(0 if report["overall"]["meets_numeric_target"] else 1)
