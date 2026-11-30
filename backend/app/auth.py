"""Login simples por e-mail e senha, com token de sessão opaco (Bearer)."""
from __future__ import annotations

import secrets
from datetime import datetime, timedelta, timezone

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from . import config, repositorio as repo
from .senhas import conferir_senha, gerar_hash  # noqa: F401 (reexportado)

_bearer = HTTPBearer(auto_error=False)


def login(email: str, senha: str) -> str | None:
    usuario = repo.usuario_por_email(email)
    if usuario is None or not conferir_senha(senha, usuario["senha_hash"]):
        return None
    token = secrets.token_urlsafe(32)
    repo.criar_sessao(token, usuario["id"], datetime.now(timezone.utc) + timedelta(days=config.SESSAO_DIAS))
    return token


def usuario_atual(cred: HTTPAuthorizationCredentials | None = Depends(_bearer)) -> int:
    """Dependência do FastAPI: exige 'Authorization: Bearer <token>'."""
    if cred is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Faça login", headers={"WWW-Authenticate": "Bearer"})
    sessao = repo.sessao_valida(cred.credentials)
    if sessao is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sessão expirada", headers={"WWW-Authenticate": "Bearer"})
    return sessao["usuario_id"]
