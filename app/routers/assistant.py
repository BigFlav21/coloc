from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse

from .. import llm, markdown
from ..auth import current_user
from ..models import User
from ..templating import render
from ..tools import ToolError, Workspace

router = APIRouter(prefix="/assistant")


def _check(request: Request, user: User):
    if not llm.allowed(request.app.state.settings, user):
        raise HTTPException(404)


def _workspace(request: Request, user: User) -> Workspace:
    return Workspace(request.app.state.settings.files_dir, user.id)


@router.get("/files/{name}")
def download(name: str, request: Request, user: User = Depends(current_user)):
    _check(request, user)
    try:
        path = _workspace(request, user).path(name)
    except ToolError as exc:
        raise HTTPException(404) from exc
    if not path.is_file():
        raise HTTPException(404)
    return FileResponse(path, filename=name, media_type="application/octet-stream",
                        headers={"X-Content-Type-Options": "nosniff", "Cache-Control": "private, no-store"})


@router.get("", response_class=HTMLResponse)
def page(request: Request, user: User = Depends(current_user)):
    _check(request, user)
    return render(request, "assistant.html", user=user, active="assistant",
                  files=_workspace(request, user).files())


@router.post("")
async def send(request: Request, user: User = Depends(current_user)):
    _check(request, user)
    try:
        payload = await request.json()
        messages = llm.clean_history(payload.get("messages") if isinstance(payload, dict) else None)
    except ValueError as exc:
        return JSONResponse({"error": str(exc) or "Requête invalide."}, status_code=400)
    try:
        workspace = _workspace(request, user)
        reply = await run_in_threadpool(llm.complete, request.app.state.settings, messages, workspace)
    except llm.LLMError as exc:
        return JSONResponse({"error": str(exc)}, status_code=502)
    return {"reply": reply, "html": markdown.render(reply), "files": workspace.files()}
