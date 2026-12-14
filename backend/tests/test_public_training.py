"""Offline checks for the public Colab notebook. No downloads, torch or GPU."""
import ast
from collections import Counter
import hashlib
import json
from pathlib import Path

from app.remote_ai import ADAPTER_PROMPT, Score, Question


def notebook_functions():
    path = Path(__file__).resolve().parents[2] / "training/SmartGrade_Public_Training.ipynb"
    notebook = json.loads(path.read_text(encoding="utf-8"))
    scope = dict(json=json, Counter=Counter, hashlib=hashlib)
    for cell in notebook["cells"]:
        if cell["cell_type"] != "code":
            continue
        assert cell["outputs"] == []
        source = "".join(cell["source"])
        if source.startswith("%pip"):
            continue
        tree = ast.parse(source)
        compile(tree, "public_colab", "exec")
        for node in tree.body:
            if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name):
                if node.targets[0].id not in ("GRADE", "SOURCES", "PROMPTS"):
                    continue
            elif not isinstance(node, ast.FunctionDef) or node.decorator_list:
                continue
            exec(compile(ast.Module(body=[node], type_ignores=[]), "public_colab", "exec"), scope)
    return scope


def test_training_examples_and_api_contract():
    f = notebook_functions()
    assert f["GRADE"] == ADAPTER_PROMPT
    assert set(f["PROMPTS"]) == set(f["SOURCES"]) == {"english","formula","feedback","essay","step"}
    f["render"] = lambda text: [text.encode()]
    essay = f["make_example"]("essay", dict(full_text="My argument", assignment="Discuss", score="4"))
    step = f["make_example"]("step", dict(prompt="2+2?", completions=["5","IGNORED"], labels=[False, True]))
    for row, expected in [(essay, 4), (step, 0)]:
        task, _, q, images, target = row
        Question.model_validate(q)
        assert Score.model_validate_json(target).points == [expected]
        assert f["check"](target, q)["points"] == [expected]
        chat = f["chat_for"](task, q, images)
        assert target not in json.dumps(chat)
        assert chat[0]["content"] == ADAPTER_PROMPT
    assert "IGNORED" not in step[-1]
    ocr = f["make_example"]("english", {"image":{"bytes":b"pixels"}, "text":"secret label"})
    assert "secret label" not in json.dumps(f["chat_for"](ocr[0], ocr[2], ocr[3]))


def test_invalid_grades_count_as_failures():
    f = notebook_functions()
    f["SOURCES"] = ["essay"]
    q = f["question"]("Essay", "Prompt", "Writing", 6)
    row = f["scored"]
    f["render"] = lambda text: [b"crop"]
    item = row("essay", "group", q, "sample", 4, "Holistic")
    for result in ["bad", item[-1].replace("[4]", "[8]")]:
        metrics = f["measure"]([item], lambda _: result)["essay"]
        assert metrics["invalid"] == 1
        assert metrics["exact_fraction"] == 0
