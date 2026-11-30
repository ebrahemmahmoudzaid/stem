"""SmartGrade FastAPI application.

Run:  uvicorn app.main:app --host 0.0.0.0 --port 8000   (from backend/)
"""
import logging

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from .api import exams, grading, students, system
from .database import init_db

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
log = logging.getLogger("smartgrade")

app = FastAPI(title="SmartGrade API", version="1.0.0",
              description="Automated bubble-sheet grading (OpenCV OMR + grading engine)")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

init_db()

for r in (system.router, students.router, exams.router, grading.router):
    app.include_router(r)


@app.exception_handler(Exception)
async def unhandled(request: Request, exc: Exception):
    log.exception("Unhandled error on %s", request.url.path)
    return JSONResponse(status_code=500, content={"detail": f"Internal server error: {type(exc).__name__}"})


@app.get("/")
def root():
    return {"name": "SmartGrade API", "docs": "/docs", "health": "/api/health"}
