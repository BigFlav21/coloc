from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import HTMLResponse, JSONResponse

from .. import llm, markdown
from ..auth import current_user
from ..models import User
from ..templating import render

router = APIRouter(prefix="/assistant")


def _check(request: Request, user: User):
    if not llm.allowed(request.app.state.settings, user):
        raise HTTPException(404)


@router.get("", response_class=HTMLResponse)
def page(request: Request, user: User = Depends(current_user)):
    _check(request, user)
    return render(request, "assistant.html", user=user, active="assistant")


@router.post("")
async def send(request: Request, user: User = Depends(current_user)):
    _check(request, user)
    try:
        payload = await request.json()
        messages = llm.clean_history(payload.get("messages") if isinstance(payload, dict) else None)
    except ValueError as exc:
        return JSONResponse({"error": str(exc) or "Requête invalide."}, status_code=400)
    try:
        reply = await run_in_threadpool(llm.complete, request.app.state.settings, messages)
    except llm.LLMError as exc:
        return JSONResponse({"error": str(exc)}, status_code=502)
    return {"reply": reply, "html": markdown.render(reply)}
