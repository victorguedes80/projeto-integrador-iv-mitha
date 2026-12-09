"""Coletor MQTT: assina irrigacao/+/dados e irrigacao/+/decisao e grava no banco.

Também publica os comandos do app (pausa remota e irrigação manual) em irrigacao/<disp>/comando.
"""
from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from threading import Lock

import paho.mqtt.client as mqtt

from . import alertas, config, regras, repositorio as repo

log = logging.getLogger("mitha.coletor")

_publicacao_controle = Lock()
_cliente: mqtt.Client | None = None


def dispositivos_alvo() -> list[str]:
    return repo.dispositivos() or [config.DISPOSITIVO_PADRAO]


def publicar_controle() -> bool:
    """Publica (retido) a pausa e o limite diário salvos no banco para cada ESP32.

    Retido: o ESP32 recebe o comando ao (re)conectar, mesmo se estava offline.
    Devolve False se o broker não aceitou agora (é reenviado ao reconectar).
    """
    if _cliente is None:
        return False
    with _publicacao_controle:
        payload = regras.comando_controle(repo.obter_pausa(), datetime.now(timezone.utc), repo.obter_limite_diario())
        ok = True
        for disp in dispositivos_alvo():
            info = _cliente.publish(f"{config.MQTT_TOPICO_BASE}/{disp}/comando", payload, qos=1, retain=True)
            ok = ok and info.rc == mqtt.MQTT_ERR_SUCCESS
    log.info("Comando de controle %s: %s", "publicado" if ok else "pendente", payload)
    return ok


def publicar_irrigacao(dose_ml: float) -> bool:
    """Pede ao ESP32 uma irrigação manual agora (não retido: não se repete ao reconectar).

    O firmware ignora pedidos com mais de 2 min, então um ESP32 offline não rega depois.
    """
    if _cliente is None:
        return False
    payload = regras.comando_irrigar(dose_ml, datetime.now(timezone.utc))
    ok = True
    for disp in dispositivos_alvo():
        info = _cliente.publish(f"{config.MQTT_TOPICO_BASE}/{disp}/comando", payload, qos=1, retain=False)
        ok = ok and info.rc == mqtt.MQTT_ERR_SUCCESS
    log.info("Irrigação manual %s: %s", "publicada" if ok else "não enviada", payload)
    return ok


def processar(topico: str, payload: bytes) -> str:
    """Processa uma mensagem. Devolve um resumo (útil em testes e logs)."""
    disp = regras.dispositivo_do_topico(topico)
    if disp is None:
        return "tópico ignorado"
    try:
        msg = json.loads(payload.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        log.warning("JSON inválido em %s", topico)
        return "json inválido"

    if topico.endswith("/dados"):
        linha = regras.interpretar_dados(msg, disp)
        if linha is None:
            return "leitura inválida"
        if not repo.inserir_leitura(linha):
            return "leitura repetida"
        alertas.ao_receber_leitura(linha)
        # Irrigação manual pedida pelo app (campo "manual" da leitura).
        manual = regras.decisao_manual(msg, disp)
        if manual is not None:
            repo.inserir_decisao(manual)
        # O firmware atual manda a decisão do Fuzzy junto com os dados.
        decisao = regras.decisao_da_leitura(msg, linha)
        if decisao is not None and repo.inserir_decisao(decisao) is not None:
            alertas.ao_receber_decisao(decisao)
            return "leitura e decisão gravadas"
        return "leitura gravada"

    if topico.endswith("/decisao"):
        linha = regras.interpretar_decisao(msg, disp)
        if linha is None:
            return "decisão inválida"
        decisao_id = repo.inserir_decisao(linha)
        if decisao_id is not None:
            alertas.ao_receber_decisao(linha)
            return "decisão gravada"
        return "decisão repetida"

    return "tópico ignorado"


def _ao_conectar(client, userdata, flags, reason_code, properties):
    if reason_code == 0:
        base = config.MQTT_TOPICO_BASE
        client.subscribe([(f"{base}/+/dados", 1), (f"{base}/+/decisao", 1)])
        log.info("Conectado ao broker %s:%s", config.MQTT_HOST, config.MQTT_PORT)
        try:
            publicar_controle()  # garante que o retido no broker bate com o banco
        except Exception:  # noqa: BLE001
            log.exception("Erro ao republicar a pausa e o limite diário")
    else:
        log.error("Falha ao conectar no broker: %s", reason_code)


def _ao_receber(client, userdata, message):
    try:
        resultado = processar(message.topic, message.payload)
        log.debug("%s → %s", message.topic, resultado)
    except Exception:  # noqa: BLE001 — uma mensagem ruim não pode derrubar o coletor
        log.exception("Erro ao processar %s", message.topic)


def iniciar() -> mqtt.Client:
    global _cliente
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=config.MQTT_CLIENT_ID, clean_session=False)
    client.username_pw_set(config.MQTT_USER, config.MQTT_PASS)
    if config.MQTT_TLS:
        client.tls_set()  # CAs do sistema; o HiveMQ usa certificado Let's Encrypt
    client.on_connect = _ao_conectar
    client.on_message = _ao_receber
    client.reconnect_delay_set(min_delay=1, max_delay=60)
    client.connect_async(config.MQTT_HOST, config.MQTT_PORT, keepalive=60)
    _cliente = client
    client.loop_start()  # roda em thread própria e reconecta sozinho
    return client
