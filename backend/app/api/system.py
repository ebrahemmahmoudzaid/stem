import os

from fastapi import APIRouter, Depends, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..database import get_db
from ..hardware.websocket_manager import manager, now_iso
from ..models import Exam, Student, Submission
from ..schemas import DashboardStats
from ..services.omr_service import get_default_engine

router = APIRouter(tags=["system"])
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))


@router.get("/api/health")
def health():
    return {"status": "ok", "service": "SmartGrade", "timestamp": now_iso(),
            "hardware_devices": len(manager.devices),
            "omr_classifier": get_default_engine().classifier.name}


@router.get("/api/dashboard/stats", response_model=DashboardStats)
def stats(db: Session = Depends(get_db)):
    avg = db.scalar(select(func.avg(Submission.percentage)))
    return DashboardStats(
        total_students=db.scalar(select(func.count(Student.id))) or 0,
        total_exams=db.scalar(select(func.count(Exam.id))) or 0,
        total_submissions=db.scalar(select(func.count(Submission.id))) or 0,
        average_score=round(float(avg or 0.0), 2))


@router.get("/api/template/sheet.pdf")
def template_pdf():
    path = os.path.join(ROOT, "sample_data", "smartgrade_bubble_sheet.pdf")
    if not os.path.exists(path):
        import subprocess, sys
        subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "generate_bubble_sheet.py")], check=False)
    if not os.path.exists(path):
        raise HTTPException(404, "Template not generated; run scripts/generate_bubble_sheet.py")
    return FileResponse(path, media_type="application/pdf", filename="smartgrade_bubble_sheet.pdf")


# ---- Hardware ----------------------------------------------------------------
@router.get("/api/hardware/status")
def hardware_status():
    return manager.status()


@router.post("/api/hardware/events")
async def hardware_event_http(event: dict):
    """HTTP fallback for devices that cannot keep a WebSocket open."""
    try:
        return await manager.handle_device_event(event)
    except ValueError as exc:
        raise HTTPException(422, str(exc))


@router.post("/api/hardware/command")
async def hardware_command(cmd: dict):
    try:
        await manager.handle_client_command(cmd)
    except ValueError as exc:
        raise HTTPException(422, str(exc))
    return {"sent": cmd.get("command"), "devices": len(manager.devices)}


@router.websocket("/ws/hardware")
async def ws_hardware(ws: WebSocket, role: str = "client", device_id: str = "unknown"):
    role = "device" if role == "device" else "client"
    await manager.connect(ws, role, device_id)
    try:
        while True:
            data = await ws.receive_json()
            try:
                if role == "device":
                    await manager.handle_device_event(data)
                else:
                    await manager.handle_client_command(data)
            except ValueError as exc:
                await ws.send_json({"event": "ERROR", "detail": str(exc)})
    except WebSocketDisconnect:
        pass
    except Exception:  # noqa: BLE001 - malformed frames etc.
        pass
    finally:
        await manager.disconnect(ws)
