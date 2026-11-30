"""Cria (ou troca a senha de) um usuário do app.

Uso na VM:  docker compose exec backend python -m app.criar_usuario email@exemplo.com
"""
import getpass
import sys

from . import db, repositorio as repo
from .senhas import gerar_hash


def main() -> None:
    if len(sys.argv) != 2:
        print("Uso: python -m app.criar_usuario <email>")
        sys.exit(1)
    email = sys.argv[1]
    senha = getpass.getpass("Senha: ")
    if len(senha) < 8 or senha != getpass.getpass("Repita a senha: "):
        print("As senhas não conferem ou têm menos de 8 caracteres.")
        sys.exit(1)
    db.abrir()
    repo.criar_usuario(email, gerar_hash(senha))
    db.fechar()
    print(f"Usuário {email} salvo.")


if __name__ == "__main__":
    main()
