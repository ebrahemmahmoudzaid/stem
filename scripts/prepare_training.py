"""Validate explicitly approved labels and prepare local multimodal JSONL. No uploads."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))
from app.remote_ai import Question, Score


def prepare(records, folder):
    splits = {"train": [], "evaluation": []}
    membership = {}
    folder = folder.resolve()
    for record in records:
        split = record["split"]
        if split not in splits or record.get("approved") is not True:
            raise ValueError("An approved split is required for every example")
        question = Question.model_validate(record["question"])
        score = Score.model_validate(record["label"])
        if question.kind == "Choice" or len(score.points) != len(question.rubric) or any(
            p < 0 or p > c.points for p, c in zip(score.points, question.rubric)
        ):
            raise ValueError("Check written question and criterion marks")
        groups = [(field, record[field].strip()) for field in ("student_group", "exam_group")]
        content = [{"type": "text", "text": question.model_dump_json()}]
        if not 1 <= len(record["images"]) <= 4:
            raise ValueError("One to four ordered JPEG crops required")
        for image in record["images"]:
            path = (folder / image).resolve()
            if not path.is_relative_to(folder) or path.stat().st_size > 3000000:
                raise ValueError("Invalid crop location or size")
            data = path.read_bytes()
            if not data.startswith(b"\xff\xd8\xff"):
                raise ValueError("JPEG crop required")
            groups.append(("image", hashlib.sha256(data).hexdigest()))
            url = "data:image/jpeg;base64," + base64.b64encode(data).decode()
            content.append({"type": "image_url", "image_url": {"url": url}})
        for key in groups:
            if not key[1] or membership.setdefault(key, split) != split:
                raise ValueError("Missing or overlapping student, exam or image groups")
        splits[split].append({"messages": [
            {"role": "system", "content": "Transcribe the handwritten answer and score each rubric criterion in order. Return JSON."},
            {"role": "user", "content": content},
            {"role": "assistant", "content": score.model_dump_json()},
        ]})
    if not all(splits.values()):
        raise ValueError("Both splits must contain samples")
    return splits


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with args.manifest.open(encoding="utf-8-sig") as source:
        splits = prepare((json.loads(line) for line in source if line.strip()), args.manifest.parent)
    args.output.mkdir(mode=0o700, exist_ok=False)
    for name, examples in splits.items():
        with (args.output / (name + ".jsonl")).open("x", encoding="utf-8") as target:
            for example in examples:
                target.write(json.dumps(example) + "\n")
        print(name, len(examples))
