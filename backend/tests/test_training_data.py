import json
import pytest
from prepare_training import prepare


def test_training_separation(tmp_path):
    records = []
    for split in ("train", "evaluation"):
        name = split + ".jpg"
        (tmp_path / name).write_bytes(b"\xff\xd8\xff" + split.encode())
        records.append(dict(split=split, approved=True, images=[name], student_group="s-"+split,
                            exam_group="e-"+split,
                            question=dict(kind="Numerical", prompt="1+1?", marks=1, answer="2",
                                          rubric=[dict(label="Sum", points=1)]),
                            label=dict(transcript="2", explanation="Correct", points=[1], estimated=False)))
    result = prepare(records, tmp_path)
    assert "s-train" not in json.dumps(result)
    for key in ("student_group", "exam_group", "images", "approved"):
        changed = dict(records[1])
        changed[key] = False if key == "approved" else records[0][key]
        with pytest.raises(ValueError):
            prepare([records[0], changed], tmp_path)
