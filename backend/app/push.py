"""Notificações push pelo Firebase Cloud Messaging (opcional).

Só fica ativo se FIREBASE_CREDENCIAIS apontar para o JSON da conta de serviço.
Sem ele, os alertas continuam sendo gravados e aparecem no app; só não há push.
"""
from __future__ import annotations

import logging
from pathlib import Path

from . import config, repositorio as repo

log = logging.getLogger("mitha.push")
_app = None


def iniciar() -> None:
    global _app
    caminho = config.FIREBASE_CREDENCIAIS
    if not caminho or not Path(caminho).exists():
        log.info("Push desativado (FIREBASE_CREDENCIAIS não configurado)")
        return
    import firebase_admin  # importação tardia: só carrega se o push estiver ativo
    from firebase_admin import credentials

    _app = firebase_admin.initialize_app(credentials.Certificate(caminho))
    log.info("Push ativado")


def enviar(titulo: str, corpo: str, dados: dict[str, str]) -> None:
    if _app is None:
        return
    from firebase_admin import messaging

    for token in repo.fcm_tokens():
        msg = messaging.Message(
            token=token,
            notification=messaging.Notification(title=titulo, body=corpo),
            data=dados,
            # Canal "alertas" criado pelo app (MainActivity.kt) com prioridade alta: aparece no topo da tela.
            android=messaging.AndroidConfig(
                priority="high",
                notification=messaging.AndroidNotification(channel_id="alertas"),
            ),
        )
        try:
            messaging.send(msg, app=_app)
        except messaging.UnregisteredError:
            repo.remover_fcm_token(token)  # app desinstalado ou token trocado
        except Exception:  # noqa: BLE001
            log.exception("Falha ao enviar push")
