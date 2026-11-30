"""Coletor MQTT: assina irrigacao/+/dados e irrigacao/+/decisao e grava no banco."""
from __future__ import annotations

import json
import logging

import paho.mqtt.client as mqtt

from . import alertas, config, regras, repositorio as repo

log = logging.getLogger("mitha.coletor")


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
    else:
        log.error("Falha ao conectar no broker: %s", reason_code)


def _ao_receber(client, userdata, message):
    try:
        resultado = processar(message.topic, message.payload)
        log.debug("%s → %s", message.topic, resultado)
    except Exception:  # noqa: BLE001 — uma mensagem ruim não pode derrubar o coletor
        log.exception("Erro ao processar %s", message.topic)


def iniciar() -> mqtt.Client:
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=config.MQTT_CLIENT_ID, clean_session=False)
    client.username_pw_set(config.MQTT_USER, config.MQTT_PASS)
    if config.MQTT_TLS:
        client.tls_set()  # CAs do sistema; o HiveMQ usa certificado Let's Encrypt
    client.on_connect = _ao_conectar
    client.on_message = _ao_receber
    client.reconnect_delay_set(min_delay=1, max_delay=60)
    client.connect_async(config.MQTT_HOST, config.MQTT_PORT, keepalive=60)
    client.loop_start()  # roda em thread própria e reconecta sozinho
    return client
