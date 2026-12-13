"""CPU contract checks for notebook data, prompting and scoring."""
import ast
import json
from pathlib import Path

from app.remote_ai import ADAPTER_PROMPT

NOTEBOOK = Path(__file__).resolve().parents[2] / "training" / "SmartGrade_Colab.ipynb"


def test_colab_contract():
    cells = json.loads(NOTEBOOK.read_text(encoding="utf-8"))["cells"]
    scope = {"json": json}
    for cell in cells:
        if cell["cell_type"] != "code":
            continue
        source = "".join(cell["source"])
        if source.startswith("%pip"):
            continue
        module = ast.parse(source)
        compile(module, "SmartGrade_Colab", "exec")
        for node in module.body:
            if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name):
                if node.targets[0].id in ("GRADE", "OCR"):
                    scope[node.targets[0].id] = ast.literal_eval(node.value)
            if isinstance(node, ast.FunctionDef) and node.name in ("messages", "measure", "check_score"):
                exec(compile(ast.Module(body=[node], type_ignores=[]), "notebook", "exec"), scope)
    assert scope["GRADE"] == ADAPTER_PROMPT
    q = {"answer": "secret", "rubric": [{"points": 2}]}
    assert "secret" not in json.dumps(scope["messages"](q, [1], "ocr"))
    assert "secret" in json.dumps(scope["messages"](q, [1], "grade"))
    scope["Levenshtein"] = type("Distance", (), {"distance": staticmethod(lambda a, b: int(a != b))})
    gold = dict(transcript="X", points=[2], explanation="Correct", estimated=False)
    data = [(q, [1], gold)]
    good = scope["measure"](data, lambda q, b, t: "X" if t == "ocr" else json.dumps(gold))
    assert good["exact_total_fraction"] == 1 and good["cer"] == 0
    bad = scope["measure"](data, lambda q, b, t: "Y" if t == "ocr" else json.dumps(dict(gold, points=[3])))
    assert bad["invalid"] == 1 and bad["exact_total_fraction"] == 0 and bad["cer"] == 1
