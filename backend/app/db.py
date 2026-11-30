"""Pool de conexões com o PostgreSQL (psycopg 3)."""
from contextlib import contextmanager
from pathlib import Path

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from . import config

# Pool pequeno: a VM tem 1 GB de RAM e o tráfego é baixo.
pool = ConnectionPool(
    config.DATABASE_URL,
    min_size=1,
    max_size=4,
    kwargs={"row_factory": dict_row, "autocommit": True},
    open=False,
)


def abrir() -> None:
    pool.open(wait=True, timeout=30)
    sql = (Path(__file__).parent / "schema.sql").read_text(encoding="utf-8")
    with pool.connection() as con:
        con.execute(sql)


def fechar() -> None:
    pool.close()


@contextmanager
def conexao():
    with pool.connection() as con:
        yield con


def um(sql: str, params: dict | tuple | None = None) -> dict | None:
    with conexao() as con:
        return con.execute(sql, params).fetchone()


def todos(sql: str, params: dict | tuple | None = None) -> list[dict]:
    with conexao() as con:
        return con.execute(sql, params).fetchall()


def executar(sql: str, params: dict | tuple | None = None) -> None:
    with conexao() as con:
        con.execute(sql, params)
