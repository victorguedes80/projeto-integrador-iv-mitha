"""Criação de alertas a partir das mensagens e checagens periódicas."""
from __future__ import annotations

import logging
import threading
from datetime import datetime, timedelta, timezone

from . import config, push, regras, repositorio as repo

log = logging.getLogger("mitha.alertas")

# Tipos de alerta → severidade, título e rota do app
TIPOS = {
    "sensor_offline": ("critico", "ESP32 sem sinal", "/painel"),
    "leitura_anormal": ("atencao", "Leitura estranha", "/alertas"),
    "sem_efeito": ("critico", "Irrigação sem efeito", "/alertas/{id}"),
    "sem_estacao": ("atencao", "Sem dados do clima", "/painel"),
    "concluida": ("info", "Irrigação concluída", "/irrigacoes"),
}


def agora() -> datetime:
    return datetime.now(timezone.utc)


def emitir(dispositivo: str, tipo: str, descricao: str, decisao_id: int | None = None,
           repetir_apos: timedelta | None = timedelta(hours=1)) -> dict | None:
    """Cria o alerta (sem repetir o mesmo tipo aberto no período) e envia push se a preferência permitir."""
    if repetir_apos is not None and repo.alerta_aberto_recente(dispositivo, tipo, agora() - repetir_apos):
        return None
    severidade, titulo, rota = TIPOS[tipo]
    alerta = repo.criar_alerta({"dispositivo": dispositivo, "tipo": tipo, "severidade": severidade,
                                "titulo": titulo, "descricao": descricao, "decisao_id": decisao_id})
    log.info("Alerta %s: %s", tipo, descricao)
    if repo.preferencias().get(tipo, False):
        push.enviar(titulo, descricao, {"tipo": tipo, "alerta_id": str(alerta["id"]),
                                        "rota": rota.format(id=alerta["id"])})
    return alerta


# ---------------------------------------------------------------- chamadas pelo coletor

def ao_receber_leitura(leitura: dict) -> None:
    # O ESP32 voltou: encerra o alerta de offline em aberto
    repo.resolver_alertas(leitura["dispositivo"], "sensor_offline")
    problema = regras.leitura_anormal(leitura)
    if problema:
        emitir(leitura["dispositivo"], "leitura_anormal", problema)


def ao_receber_decisao(decisao: dict) -> None:
    if decisao["acao"] == "sem_estacao":
        emitir(decisao["dispositivo"], "sem_estacao", "Open-Meteo indisponível: o fuzzy não aciona a bomba sem o DPV")
    else:
        repo.resolver_alertas(decisao["dispositivo"], "sem_estacao")


# ---------------------------------------------------------------- checagens periódicas

def checar_offline() -> None:
    for disp in repo.dispositivos():
        ultima = repo.ultima_recebida(disp)
        if ultima and agora() - ultima["recebido_em"] > timedelta(minutes=config.OFFLINE_APOS_MIN):
            minutos = int((agora() - ultima["recebido_em"]).total_seconds() // 60)
            # repetir_apos=None: um único alerta por queda, até o ESP32 voltar
            if not repo.alerta_aberto_recente(disp, "sensor_offline", datetime(2000, 1, 1, tzinfo=timezone.utc)):
                emitir(disp, "sensor_offline", f"Nenhuma leitura há {minutos} min. Verifique energia e Wi-Fi.",
                       repetir_apos=None)


def _rajada(d: dict, espera: timedelta) -> list[dict]:
    """Pulsos seguidos (um a menos de `espera` do outro) que terminam em `d`, do primeiro ao último.

    O firmware decide a cada minuto, então uma rega costuma ser vários pulsos pequenos.
    """
    rajada = [d]
    for p in reversed(repo.acionamentos_entre(d["dispositivo"], d["ts"] - timedelta(hours=6), d["ts"])):
        if rajada[0]["ts"] - p["ts"] > espera:
            break
        rajada.insert(0, p)
    return rajada


def checar_efeito() -> None:
    """Desativado: não gera mais o alerta "Irrigação sem efeito".

    As doses do protótipo são pequenas (4 a 15 mL, cerca de 1 ponto percentual a
    cada 10 mL) e a sonda volta perto do valor anterior em poucos minutos, então a
    comparação antes/depois dava falso alarme em quase toda rega. As decisões só
    são marcadas como verificadas, sem o rótulo de sem efeito.
    """
    espera = timedelta(minutes=config.VERIFICAR_EFEITO_APOS_MIN)
    for d in repo.decisoes_para_verificar(agora() - espera):
        repo.marcar_verificado(d["id"], None)


def iniciar_verificador(parar: threading.Event, intervalo_s: int = 60) -> threading.Thread:
    def laco():
        while not parar.wait(intervalo_s):
            for tarefa in (checar_offline, checar_efeito):
                try:
                    tarefa()
                except Exception:  # noqa: BLE001 — o laço não pode morrer
                    log.exception("Falha em %s", tarefa.__name__)

    t = threading.Thread(target=laco, name="verificador", daemon=True)
    t.start()
    return t
