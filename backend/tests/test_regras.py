from datetime import datetime, timedelta, timezone

from app import regras

AGORA = datetime(2026, 11, 29, 15, 0, tzinfo=timezone.utc)
TS = int(AGORA.timestamp())


def test_dispositivo_do_topico():
    assert regras.dispositivo_do_topico("irrigacao/esp32-01/dados") == "esp32-01"
    assert regras.dispositivo_do_topico("irrigacao") is None


def test_interpretar_dados_exemplo_do_readme():
    msg = {
        "solo": {"ts": TS, "adc": 2112, "do": 1, "pct": 79.5},
        "chuva": {"ts": TS, "adc": 4095, "do": 1, "pct": 0},
        "estacao": {"ts": TS - 700, "ts_consulta": TS - 2, "temp": 30, "ur": 56},
    }
    r = regras.interpretar_dados(msg, "esp32-01")
    assert r["ts"] == AGORA and r["solo_pct"] == 79.5 and r["temp"] == 30.0 and r["ur"] == 56.0
    assert r["ts_reconstruido"] is False


def test_interpretar_dados_estacao_nula_e_relogio_invalido():
    r = regras.interpretar_dados({"solo": {"ts": TS, "pct": 20}, "chuva": {}, "estacao": None}, "e")
    assert r["temp"] is None and r["estacao_ts"] is None
    assert regras.interpretar_dados({"solo": {"ts": 5, "pct": 20}}, "e") is None


def test_interpretar_decisao():
    msg = {"ts": TS, "acao": "acionar", "classe": "alta", "intensidade": 0.62, "dose_ml": 20.3,
           "duracao_ms": 1110, "acionou": True, "dpv_kpa": 2.16}
    d = regras.interpretar_decisao(msg, "esp32-01")
    assert d["acao"] == "acionar" and d["acionou"] is True and d["classe"] == "alta"
    assert regras.interpretar_decisao({"ts": TS, "acao": "outra"}, "e") is None


def test_leitura_anormal():
    assert regras.leitura_anormal({"solo_adc": 4095, "solo_pct": 0}) is not None
    assert regras.leitura_anormal({"solo_adc": 2100, "solo_pct": 0}) is None  # solo muito seco é válido
    assert regras.leitura_anormal({"solo_adc": 1056, "solo_pct": 50}) is None  # saturação é válida
    assert regras.leitura_anormal({"solo_adc": 2100, "solo_pct": 338}).startswith("Umidade do solo em 338%")
    assert regras.leitura_anormal({"solo_adc": 2100, "solo_pct": 24}) is None


def test_rotulo_e_dose():
    d = {"classe": "muito_alta", "intensidade": 1.0, "dose_ml": 32.76, "duracao_ms": 1787}
    assert regras.rotulo_fuzzy(d) == "Fuzzy muito alta (100%)"
    assert regras.formatar_dose(d) == "1,8 s · 33 mL"


def _leitura(min_atras):
    return {"recebido_em": AGORA - timedelta(minutes=min_atras)}


def test_status_offline():
    s = regras.calcular_status(_leitura(5), None, AGORA)
    assert s["estado"] == "offline" and "5 min" in s["descricao"]
    assert regras.calcular_status(None, None, AGORA)["estado"] == "offline"


def test_status_aguardando_historico():
    s = regras.calcular_status(_leitura(1), None, AGORA)
    assert s["estado"] == "em_espera" and "histórico" in s["descricao"]


def test_status_sem_estacao():
    d = {"acao": "sem_estacao", "ts": AGORA - timedelta(minutes=2)}
    assert regras.calcular_status(_leitura(1), d, AGORA)["estado"] == "sem_dados_clima"


def test_status_irrigando_e_espera():
    d = {"acao": "acionar", "acionou": True, "ts": AGORA - timedelta(minutes=3), "classe": "alta",
         "intensidade": 0.62, "dose_ml": 20.3, "duracao_ms": 1110}
    s = regras.calcular_status(_leitura(1), d, AGORA)
    assert s["estado"] == "irrigando" and "Fuzzy alta (62%)" in s["descricao"] and "11:57" in s["descricao"]
    d2 = {"acao": "nao_acionar", "acionou": False, "ts": AGORA - timedelta(minutes=4)}
    s2 = regras.calcular_status(_leitura(1), d2, AGORA)
    assert s2["estado"] == "em_espera" and "6 min" in s2["descricao"]


def _leitura_fuzzy(pct=40.0):
    return {"dispositivo": "esp32-01", "ts": AGORA, "solo_pct": pct, "temp": 31.0, "ur": 55.0}


def test_decisao_embutida_irrigacao_iniciada():
    msg = {"fuzzy": {"umidade_projetada_pct": 39.5, "dpv_kpa": 2.04, "centroide": 0.61, "intensidade": 0.42,
                     "irrigacao": {"estado": "iniciada", "duracao_ms": 750, "volume_estimado_ml": 13.75}}}
    d = regras.decisao_da_leitura(msg, _leitura_fuzzy())
    assert d["acao"] == "acionar" and d["acionou"] is True
    assert d["dose_ml"] == 13.75 and d["duracao_ms"] == 750 and d["ts"] == AGORA
    assert abs(d["tendencia_pct_min"] - (-0.5)) < 1e-9 and d["temp"] == 31.0


def test_decisao_embutida_sem_pulso_sem_estacao_e_ausente():
    sem_pulso = {"fuzzy": {"umidade_projetada_pct": 70, "dpv_kpa": 0.5, "intensidade": 0,
                           "irrigacao": {"estado": "sem_pulso", "duracao_ms": 0, "volume_estimado_ml": 0}}}
    d = regras.decisao_da_leitura(sem_pulso, _leitura_fuzzy(70))
    assert d["acao"] == "nao_acionar" and d["acionou"] is False and d["dose_ml"] == 0
    sem_est = {"fuzzy": {"umidade_projetada_pct": 30, "dpv_kpa": None, "intensidade": None,
                         "irrigacao": {"estado": "sem_estacao"}}}
    assert regras.decisao_da_leitura(sem_est, _leitura_fuzzy())["acao"] == "sem_estacao"
    assert regras.decisao_da_leitura({"fuzzy": None}, _leitura_fuzzy()) is None
    assert regras.decisao_da_leitura({}, _leitura_fuzzy()) is None
