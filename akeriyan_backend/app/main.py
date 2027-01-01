import asyncio

from fastapi import FastAPI, Depends
from fastapi.middleware.cors import CORSMiddleware
from app.config import settings
from app.core.security import verify_token
from app.api.routes_stt import router as stt_router
from app.api.routes_nlu import router as nlu_router
from app.api.routes_market import router as market_router
from app.api.routes_tts import router as tts_router
from app.api.routes_vision import router as vision_router
from app.api.routes_crm import router as crm_router
from app.api.routes_alerts import router as alerts_router
from app.api.routes_projects import router as projects_router
from app.api.routes_meeting import router as meeting_router
from app.api.routes_rag import router as rag_router
from app.api.routes_email import router as email_router
from app.services.llm import ollama_service
from app.services.alerts import checker
from app.api import jobs

app = FastAPI(title=settings.app_name, version=settings.version)
app.include_router(jobs.router)

# Allow the Flutter web build (running in a browser on localhost) to call the
# backend cross-origin. Wide-open is fine for a personal LAN dev backend that
# already requires a device token on protected routes.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(stt_router)
app.include_router(nlu_router)
app.include_router(market_router)
app.include_router(tts_router)
app.include_router(vision_router)
app.include_router(crm_router)
app.include_router(alerts_router)
app.include_router(projects_router)
app.include_router(meeting_router)
app.include_router(rag_router)
app.include_router(email_router)


async def _alerts_loop():
    """Evaluate price/RSI alerts + the daily briefing every few minutes."""
    while True:
        try:
            await checker.check_all()
        except Exception as e:  # noqa: BLE001
            print(f"[AKERIYAN] alerts loop error: {e}")
        await asyncio.sleep(240)  # 4 minutes


async def _warmup():
    """Preload the LLM + STT models so the FIRST user request is fast, not cold."""
    try:
        await ollama_service.warmup()
    except Exception as e:  # noqa: BLE001
        print(f"[AKERIYAN] LLM warmup skipped: {e}")
    try:
        from app.services.stt import whisper_service
        await asyncio.to_thread(whisper_service.get_model)
        print("[AKERIYAN] Whisper model warm.")
    except Exception as e:  # noqa: BLE001
        print(f"[AKERIYAN] Whisper warmup skipped: {e}")


@app.on_event("startup")
async def _start_background():
    app.state.job_worker = asyncio.create_task(jobs.worker())
    asyncio.create_task(_alerts_loop())
    asyncio.create_task(_warmup())


@app.on_event("shutdown")
async def stop_worker():
    app.state.job_worker.cancel()
    await asyncio.gather(app.state.job_worker, return_exceptions=True)

@app.get("/v1/health")
async def health():
    brain = await ollama_service.is_available()
    return {
        "status": "ok",
        "app": settings.app_name,
        "version": settings.version,
        "ai_brain": "online" if brain else "offline (using fast rules)",
    }


@app.get("/v1/hello", dependencies=[Depends(verify_token)])
async def hello():
    brain = await ollama_service.is_available()
    extra = "My AI brain is online." if brain else "Running on fast rules — start Ollama for full smarts."
    return {"message": f"Yes, {settings.owner_name}. Elder Wand backend is online. {extra}"}
