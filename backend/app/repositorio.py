"""Consultas SQL usadas pelo coletor, pelos alertas e pela API."""
from __future__ import annotations

from datetime import datetime

from . import db

# ---------------------------------------------------------------- gravação

SQL_INSERIR_LEITURA = """
INSERT INTO leituras (dispositivo, ts, solo_pct, solo_adc, solo_do, chuva_pct, chuva_adc, chuva_do,
                      temp, ur, estacao_ts, ts_reconstruido, pausa_ate, bloqueio_chuva)
VALUES (%(dispositivo)s, %(ts)s, %(solo_pct)s, %(solo_adc)s, %(solo_do)s, %(chuva_pct)s, %(chuva_adc)s,
        %(chuva_do)s, %(temp)s, %(ur)s, %(estacao_ts)s, %(ts_reconstruido)s, %(pausa_ate)s, %(bloqueio_chuva)s)
ON CONFLICT (dispositivo, ts) DO NOTHING
RETURNING id
"""

SQL_INSERIR_DECISAO = """
INSERT INTO decisoes (dispositivo, ts, acao, classe, solo_pct, solo_projetado, tendencia_pct_min, temp, ur,
                      dpv_kpa, intensidade, dose_ml, duracao_ms, acionou)
VALUES (%(dispositivo)s, %(ts)s, %(acao)s, %(classe)s, %(solo_pct)s, %(solo_projetado)s, %(tendencia_pct_min)s,
        %(temp)s, %(ur)s, %(dpv_kpa)s, %(intensidade)s, %(dose_ml)s, %(duracao_ms)s, %(acionou)s)
ON CONFLICT (dispositivo, ts) DO NOTHING
RETURNING id
"""


def inserir_leitura(linha: dict) -> bool:
    """True se a leitura é nova (mensagens retidas ou reenviadas são ignoradas)."""
    return db.um(SQL_INSERIR_LEITURA, linha) is not None


def inserir_decisao(linha: dict) -> int | None:
    r = db.um(SQL_INSERIR_DECISAO, linha)
    return r["id"] if r else None


# ---------------------------------------------------------------- leitura

def ultima_leitura(dispositivo: str | None = None) -> dict | None:
    return db.um(
        """SELECT * FROM leituras WHERE (%(d)s::text IS NULL OR dispositivo = %(d)s)
           ORDER BY ts DESC LIMIT 1""",
        {"d": dispositivo},
    )


def ultima_recebida(dispositivo: str | None = None) -> dict | None:
    """Última mensagem pela hora de chegada (usada para detectar o ESP32 offline)."""
    return db.um(
        """SELECT * FROM leituras WHERE (%(d)s::text IS NULL OR dispositivo = %(d)s)
           ORDER BY recebido_em DESC LIMIT 1""",
        {"d": dispositivo},
    )


def ultima_decisao(dispositivo: str | None = None) -> dict | None:
    return db.um(
        """SELECT * FROM decisoes WHERE (%(d)s::text IS NULL OR dispositivo = %(d)s)
           ORDER BY ts DESC LIMIT 1""",
        {"d": dispositivo},
    )


def dispositivos() -> list[str]:
    return [r["dispositivo"] for r in db.todos("SELECT DISTINCT dispositivo FROM leituras")]


COLUNAS_SENSOR = {"umidade_solo": "solo_pct", "chuva": "chuva_pct", "temperatura": "temp", "umidade_ar": "ur"}


def serie(sensor: str, inicio: datetime, fim: datetime, passo: str) -> list[dict]:
    """Média por intervalo (date_bin). `passo` ex.: '10 minutes', '1 hour', '1 day'."""
    coluna = COLUNAS_SENSOR[sensor]  # valida o nome antes de montar o SQL
    return db.todos(
        f"""SELECT date_bin(%(passo)s::interval, ts, TIMESTAMPTZ '2000-01-01') AS t,
                   round(avg({coluna})::numeric, 2)::float AS valor
            FROM leituras
            WHERE ts >= %(inicio)s AND ts < %(fim)s AND {coluna} IS NOT NULL
            GROUP BY 1 ORDER BY 1""",
        {"passo": passo, "inicio": inicio, "fim": fim},
    )


def resumo(sensor: str, inicio: datetime, fim: datetime) -> dict:
    coluna = COLUNAS_SENSOR[sensor]
    return db.um(
        f"""SELECT round(min({coluna})::numeric, 1)::float AS minimo,
                   round(avg({coluna})::numeric, 1)::float AS media,
                   round(max({coluna})::numeric, 1)::float AS maximo
            FROM leituras WHERE ts >= %(inicio)s AND ts < %(fim)s""",
        {"inicio": inicio, "fim": fim},
    )


def leituras_no_momento(em: datetime) -> dict | None:
    """Leitura mais próxima de um instante (tela Detalhe do evento)."""
    return db.um(
        """SELECT * FROM leituras ORDER BY abs(extract(epoch FROM ts - %(em)s)) LIMIT 1""",
        {"em": em},
    )


def irrigacoes(inicio: datetime, fim: datetime) -> list[dict]:
    return db.todos(
        """SELECT id, ts, acao, classe, intensidade, dose_ml, duracao_ms, solo_projetado, dpv_kpa, sem_efeito
           FROM decisoes WHERE acionou AND ts >= %(inicio)s AND ts < %(fim)s ORDER BY ts DESC""",
        {"inicio": inicio, "fim": fim},
    )


def decisoes(inicio: datetime, fim: datetime) -> list[dict]:
    return db.todos(
        "SELECT * FROM decisoes WHERE ts >= %(inicio)s AND ts < %(fim)s ORDER BY ts DESC",
        {"inicio": inicio, "fim": fim},
    )


# ---------------------------------------------------------------- checagem de efeito

def decisoes_para_verificar(antes_de: datetime) -> list[dict]:
    return db.todos(
        """SELECT * FROM decisoes WHERE acionou AND NOT verificado AND ts <= %(antes)s ORDER BY ts""",
        {"antes": antes_de},
    )


def umidade_media_entre(dispositivo: str, inicio: datetime, fim: datetime) -> float | None:
    r = db.um(
        """SELECT avg(solo_pct)::float AS m FROM leituras
           WHERE dispositivo = %(d)s AND ts >= %(i)s AND ts < %(f)s AND solo_pct IS NOT NULL""",
        {"d": dispositivo, "i": inicio, "f": fim},
    )
    return r["m"] if r else None


def acionamentos_entre(dispositivo: str, inicio: datetime, fim: datetime) -> list[dict]:
    """Decisões em que a bomba ligou, com inicio < ts < fim, em ordem de tempo."""
    return db.todos(
        """SELECT * FROM decisoes WHERE dispositivo = %(d)s AND acionou
           AND ts > %(i)s AND ts < %(f)s ORDER BY ts""",
        {"d": dispositivo, "i": inicio, "f": fim},
    )


def marcar_verificado(decisao_id: int, sem_efeito: bool | None) -> None:
    db.executar(
        "UPDATE decisoes SET verificado = true, sem_efeito = %(s)s WHERE id = %(id)s",
        {"s": sem_efeito, "id": decisao_id},
    )


# ---------------------------------------------------------------- alertas

def alerta_aberto_recente(dispositivo: str, tipo: str, desde: datetime) -> dict | None:
    return db.um(
        """SELECT * FROM alertas WHERE dispositivo = %(d)s AND tipo = %(t)s
           AND resolvido_em IS NULL AND criado_em >= %(desde)s ORDER BY criado_em DESC LIMIT 1""",
        {"d": dispositivo, "t": tipo, "desde": desde},
    )


def criar_alerta(a: dict) -> dict:
    return db.um(
        """INSERT INTO alertas (dispositivo, tipo, severidade, titulo, descricao, decisao_id)
           VALUES (%(dispositivo)s, %(tipo)s, %(severidade)s, %(titulo)s, %(descricao)s, %(decisao_id)s)
           RETURNING *""",
        {"decisao_id": None, **a},
    )


def resolver_alertas(dispositivo: str, tipo: str) -> int:
    with db.conexao() as con:
        cur = con.execute(
            """UPDATE alertas SET resolvido_em = now()
               WHERE dispositivo = %(d)s AND tipo = %(t)s AND resolvido_em IS NULL""",
            {"d": dispositivo, "t": tipo},
        )
        return cur.rowcount


def listar_alertas(limite: int = 100) -> list[dict]:
    return db.todos("SELECT * FROM alertas ORDER BY criado_em DESC LIMIT %(l)s", {"l": limite})


def obter_alerta(alerta_id: int) -> dict | None:
    return db.um("SELECT * FROM alertas WHERE id = %(id)s", {"id": alerta_id})


def obter_decisao(decisao_id: int) -> dict | None:
    return db.um("SELECT * FROM decisoes WHERE id = %(id)s", {"id": decisao_id})


def marcar_lido(alerta_id: int | None = None) -> int:
    with db.conexao() as con:
        if alerta_id is None:
            cur = con.execute("UPDATE alertas SET lido = true WHERE NOT lido")
        else:
            cur = con.execute("UPDATE alertas SET lido = true WHERE id = %(id)s", {"id": alerta_id})
        return cur.rowcount


# ---------------------------------------------------------------- preferências e configurações

def preferencias() -> dict[str, bool]:
    return {r["chave"]: r["ativo"] for r in db.todos("SELECT chave, ativo FROM preferencias")}


def salvar_preferencias(valores: dict[str, bool]) -> None:
    with db.conexao() as con:
        for chave, ativo in valores.items():
            con.execute(
                """INSERT INTO preferencias (chave, ativo) VALUES (%(c)s, %(a)s)
                   ON CONFLICT (chave) DO UPDATE SET ativo = EXCLUDED.ativo""",
                {"c": chave, "a": ativo},
            )


def obter_config(chave: str) -> str | None:
    r = db.um("SELECT valor FROM configuracoes WHERE chave = %(c)s", {"c": chave})
    return r["valor"] if r else None


def salvar_config(chave: str, valor: str) -> None:
    db.executar(
        """INSERT INTO configuracoes (chave, valor) VALUES (%(c)s, %(v)s)
           ON CONFLICT (chave) DO UPDATE SET valor = EXCLUDED.valor""",
        {"c": chave, "v": valor},
    )


def obter_limite_diario() -> int | None:
    valor = obter_config("limite_diario_ml")
    if valor is None:
        return 60  # padrão nas instalações anteriores
    return int(valor) if valor else None


def salvar_limite_diario(limite_ml: int | None) -> None:
    salvar_config("limite_diario_ml", "" if limite_ml is None else str(limite_ml))


def obter_pausa() -> datetime | None:
    """Fim da pausa remota pedida pelo app (None = fuzzy ativo)."""
    valor = obter_config("pausa_ate")
    return datetime.fromisoformat(valor) if valor else None


def salvar_pausa(pausa_ate: datetime | None) -> None:
    salvar_config("pausa_ate", pausa_ate.isoformat() if pausa_ate else "")


# ---------------------------------------------------------------- usuários, sessões e push

def usuario_por_email(email: str) -> dict | None:
    return db.um("SELECT * FROM usuarios WHERE lower(email) = lower(%(e)s)", {"e": email})


def criar_usuario(email: str, senha_hash: str) -> None:
    db.executar(
        """INSERT INTO usuarios (email, senha_hash) VALUES (%(e)s, %(h)s)
           ON CONFLICT (email) DO UPDATE SET senha_hash = EXCLUDED.senha_hash""",
        {"e": email, "h": senha_hash},
    )


def criar_sessao(token: str, usuario_id: int, expira_em: datetime) -> None:
    db.executar(
        "INSERT INTO sessoes (token, usuario_id, expira_em) VALUES (%(t)s, %(u)s, %(x)s)",
        {"t": token, "u": usuario_id, "x": expira_em},
    )


def sessao_valida(token: str) -> dict | None:
    return db.um("SELECT * FROM sessoes WHERE token = %(t)s AND expira_em > now()", {"t": token})


def salvar_fcm_token(token: str, usuario_id: int) -> None:
    db.executar(
        """INSERT INTO fcm_tokens (token, usuario_id) VALUES (%(t)s, %(u)s)
           ON CONFLICT (token) DO UPDATE SET usuario_id = EXCLUDED.usuario_id, atualizado_em = now()""",
        {"t": token, "u": usuario_id},
    )


def fcm_tokens() -> list[str]:
    return [r["token"] for r in db.todos("SELECT token FROM fcm_tokens")]


def remover_fcm_token(token: str) -> None:
    db.executar("DELETE FROM fcm_tokens WHERE token = %(t)s", {"t": token})
