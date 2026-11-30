import os
import sys
import tempfile

import pytest

_tmp = tempfile.mkdtemp(prefix="smartgrade_test_")
os.environ["SMARTGRADE_DB_URL"] = f"sqlite:///{os.path.join(_tmp, 'test.db')}"
os.environ["SMARTGRADE_UPLOAD_DIR"] = os.path.join(_tmp, "uploads")

BACKEND = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(BACKEND)
sys.path.insert(0, BACKEND)
sys.path.insert(0, os.path.join(ROOT, "scripts"))
sys.path.insert(0, os.path.join(ROOT, "hardware"))


@pytest.fixture(scope="session")
def client():
    from fastapi.testclient import TestClient
    from app.main import app
    with TestClient(app) as c:
        yield c


@pytest.fixture(scope="session")
def sample_meta():
    import generate_test_sheets
    return generate_test_sheets.build()


@pytest.fixture(scope="session")
def sheets_dir():
    return os.path.join(ROOT, "sample_data", "answer_sheets")
