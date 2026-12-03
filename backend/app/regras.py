"""Regras puras (sem banco): interpretação das mensagens MQTT e status do Painel.

Ficam separadas para poderem ser testadas sem PostgreSQL nem broker.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

ACOES = {"acionar", "nao_acionar", "sem_estacao", "aguardando_historico"}
CLASSES = {"nula", "baixa", "moderada", "alta", "muito_alta"}
NOME_CLASSE = {"nula": "nula", "baixa": "baixa", "moderada": "moderada", "alta": "alta", "muito_alta": "muito alta"}


def _ts(valor) -> datetime | None:
    """Timestamp Unix (s) do ESP32 → datetime UTC. Ignora valores ausentes ou absurdos."""
    if valor is None:
        return None
    try:
        v = float(valor)
    except (TypeError, ValueError):
        return None
    if v < 1_600_000_000:  # antes de 2020: relógio ainda não sincronizado
        return None
    return datetime.fromtimestamp(v, tz=timezone.utc)


def _num(valor) -> float | None:
    try:
        return None if valor is None else float(valor)
    except (TypeError, ValueError):
        return None


def _int(valor) -> int | None:
    v = _num(valor)
    return None if v is None else int(v)


def dispositivo_do_topico(topico: str) -> str | None:
    """irrigacao/esp32-01/dados → esp32-01"""
    partes = topico.split("/")
    return partes[1] if len(partes) >= 3 else None


def interpretar_dados(msg: dict, dispositivo: str) -> dict | None:
    """Mensagem de irrigacao/<disp>/dados → linha da tabela leituras (ou None se inválida)."""
    solo = msg.get("solo") or {}
    chuva = msg.get("chuva") or {}
    estacao = msg.get("estacao") or {}
    ts = _ts(solo.get("ts")) or _ts(chuva.get("ts"))
    if ts is None:
        return None
    return {
        "dispositivo": dispositivo,
        "ts": ts,
        "solo_pct": _num(solo.get("pct")),
        "solo_adc": _int(solo.get("adc")),
        "solo_do": _int(solo.get("do")),
        "chuva_pct": _num(chuva.get("pct")),
        "chuva_adc": _int(chuva.get("adc")),
        "chuva_do": _int(chuva.get("do")),
        "temp": _num(estacao.get("temp")),
        "ur": _num(estacao.get("ur")),
        "estacao_ts": _ts(estacao.get("ts")),
        "ts_reconstruido": bool(msg.get("ts_reconstruido", False)),
    }


def interpretar_decisao(msg: dict, dispositivo: str) -> dict | None:
    """Mensagem de irrigacao/<disp>/decisao → linha da tabela decisoes (ou None se inválida)."""
    ts = _ts(msg.get("ts"))
    acao = msg.get("acao")
    if ts is None or acao not in ACOES:
        return None
    classe = msg.get("classe")
    return {
        "dispositivo": dispositivo,
        "ts": ts,
        "acao": acao,
        "classe": classe if classe in CLASSES else None,
        "solo_pct": _num(msg.get("solo_pct")),
        "solo_projetado": _num(msg.get("solo_projetado")),
        "tendencia_pct_min": _num(msg.get("tendencia_pct_min")),
        "temp": _num(msg.get("temp")),
        "ur": _num(msg.get("ur")),
        "dpv_kpa": _num(msg.get("dpv_kpa")),
        "intensidade": _num(msg.get("intensidade")),
        "dose_ml": _num(msg.get("dose_ml")),
        "duracao_ms": _int(msg.get("duracao_ms")),
        "acionou": bool(msg.get("acionou", False)),
    }


# Estado da irrigação enviado pelo firmware dentro de "fuzzy" → ação usada no banco.
ESTADO_PARA_ACAO = {
    "sem_estacao": ("sem_estacao", False),
    "sem_pulso": ("nao_acionar", False),
    "iniciada": ("acionar", True),
    "ignorada": ("acionar", False),     # bomba ocupada ou comando manual
    "falha_timer": ("acionar", False),
}
DOSE_MAXIMA_ML = 86.0 * (0.04 / 105.0) * 1000.0  # igual ao firmware (controle.cpp)
MS_POR_ML = 3000 / 55                             # calibração da bomba: 55 mL em 3 s


def decisao_da_leitura(msg: dict, leitura: dict) -> dict | None:
    """O firmware manda a decisão do Fuzzy dentro da mensagem de dados (campo "fuzzy").

    Converte esse bloco numa linha da tabela decisoes, com o mesmo ts da leitura.
    Devolve None quando o fuzzy ainda não avaliou (sem histórico) ou o bloco é inválido.
    """
    fuzzy = msg.get("fuzzy")
    if not isinstance(fuzzy, dict):
        return None
    irrigacao = fuzzy.get("irrigacao") or {}
    acao, acionou = ESTADO_PARA_ACAO.get(irrigacao.get("estado"), (None, False))
    if acao is None:
        return None
    intensidade = _num(fuzzy.get("intensidade"))
    projetada = _num(fuzzy.get("umidade_projetada_pct"))
    solo = leitura.get("solo_pct")
    dose = _num(irrigacao.get("volume_estimado_ml")) or 0.0
    duracao = _int(irrigacao.get("duracao_ms")) or 0
    if not dose and intensidade:
        dose = DOSE_MAXIMA_ML * intensidade
    if not duracao and dose:
        duracao = round(dose * MS_POR_ML)
    return {
        "dispositivo": leitura["dispositivo"],
        "ts": leitura["ts"],
        "acao": acao,
        "classe": None,
        "solo_pct": solo,
        "solo_projetado": projetada,
        # o firmware projeta 1 intervalo de coleta (1 min) à frente
        "tendencia_pct_min": None if projetada is None or solo is None else projetada - solo,
        "temp": leitura.get("temp"),
        "ur": leitura.get("ur"),
        "dpv_kpa": _num(fuzzy.get("dpv_kpa")),
        "intensidade": intensidade,
        "dose_ml": dose,
        "duracao_ms": duracao,
        "acionou": acionou,
    }


def leitura_anormal(leitura: dict) -> str | None:
    """Devolve a descrição do problema se a leitura de solo parecer defeito do sensor."""
    adc, pct = leitura.get("solo_adc"), leitura.get("solo_pct")
    if adc is not None and (adc <= 0 or adc >= 4095):
        return f"Sensor de solo no limite do conversor (ADC {adc}): verifique a ligação"
    # Com a calibração (03/12/2026), 0% é solo muito seco e 50% é saturação:
    # só valores fora de 0–100% indicam defeito.
    if pct is not None and (pct < 0 or pct > 100):
        return f"Umidade do solo em {pct:.0f}%: verifique o sensor"
    return None


def formatar_dose(decisao: dict) -> str:
    seg = (decisao.get("duracao_ms") or 0) / 1000
    ml = decisao.get("dose_ml") or 0
    return f"{seg:.1f} s · {ml:.0f} mL".replace(".", ",")


def rotulo_fuzzy(decisao: dict) -> str:
    """Ex.: 'Fuzzy alta (62%)'."""
    classe = NOME_CLASSE.get(decisao.get("classe") or "", "")
    pct = round(100 * (decisao.get("intensidade") or 0))
    return f"Fuzzy {classe} ({pct}%)".replace("  ", " ")


def _minutos(delta: timedelta) -> int:
    return max(0, int(delta.total_seconds() // 60))


def calcular_status(
    ultima_leitura: dict | None,
    ultima_decisao: dict | None,
    agora: datetime,
    offline_apos_min: int = 3,
    intervalo_fuzzy_min: int = 10,
) -> dict:
    """Estado do card do Painel (Card/StatusSistema no Figma).

    estado: em_espera | irrigando | sem_dados_clima | offline
    """
    if ultima_leitura is None or agora - ultima_leitura["recebido_em"] > timedelta(minutes=offline_apos_min):
        if ultima_leitura is None:
            desc = "Nenhuma leitura recebida ainda"
        else:
            desc = f"Nenhuma leitura há {_minutos(agora - ultima_leitura['recebido_em'])} min · verifique energia e Wi-Fi"
        return {"estado": "offline", "titulo": "ESP32 sem sinal", "descricao": desc}

    if ultima_decisao is None or ultima_decisao["acao"] == "aguardando_historico":
        return {"estado": "em_espera", "titulo": "Em espera",
                "descricao": "Coletando histórico: a primeira decisão sai em poucos minutos"}

    idade = agora - ultima_decisao["ts"]
    if ultima_decisao["acao"] == "sem_estacao":
        return {"estado": "sem_dados_clima", "titulo": "Sem dados do clima",
                "descricao": "Open-Meteo indisponível · sem DPV, o fuzzy não aciona a bomba"}

    if ultima_decisao["acao"] == "acionar" and ultima_decisao.get("acionou") and idade <= timedelta(minutes=max(intervalo_fuzzy_min, 10)):
        hora = ultima_decisao["ts"].astimezone(timezone(timedelta(hours=-3))).strftime("%H:%M")
        return {"estado": "irrigando", "titulo": "Irrigação feita agora",
                "descricao": f"Às {hora} · {rotulo_fuzzy(ultima_decisao)} · {formatar_dose(ultima_decisao)}"}

    restante = intervalo_fuzzy_min - _minutos(idade)
    proxima = f"próxima decisão em {restante} min" if restante > 0 else "próxima decisão em instantes"
    return {"estado": "em_espera", "titulo": "Em espera", "descricao": f"Solo adequado · {proxima}"}
