"""Ponto de entrada: API + coletor MQTT + verificador de alertas num único processo.

Um processo só economiza memória (a VM tem 1 GB e também roda o HiveMQ).
Rodar com: uvicorn app.main:app --host 0.0.0.0 --port 8000
"""
import logging
import threading
from contextlib import asynccontextmanager

from fastapi import FastAPI

from . import alertas, api, coletor, db, push

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


@asynccontextmanager
async def ciclo_de_vida(_app: FastAPI):
    db.abrir()
    push.iniciar()
    parar = threading.Event()
    cliente_mqtt = coletor.iniciar()
    alertas.iniciar_verificador(parar)
    yield
    parar.set()
    cliente_mqtt.loop_stop()
    cliente_mqtt.disconnect()
    db.fechar()


app = FastAPI(title="MITHA API", version="1.0", lifespan=ciclo_de_vida)
app.include_router(api.publico)
app.include_router(api.rotas)
