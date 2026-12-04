"""Configuração lida de variáveis de ambiente (arquivo .env na VM)."""
import os


def _env(nome: str, padrao: str | None = None, obrigatorio: bool = False) -> str:
    valor = os.environ.get(nome, padrao)
    if obrigatorio and not valor:
        raise RuntimeError(f"Variável de ambiente obrigatória ausente: {nome}")
    return valor or ""


# Banco (sslmode=require se o banco for externo)
DATABASE_URL = _env("DATABASE_URL", obrigatorio=True)

# Broker MQTT (HiveMQ na mesma VM ou pelo domínio público)
MQTT_HOST = _env("MQTT_HOST", "mitha-broker.chilecentral.cloudapp.azure.com")
MQTT_PORT = int(_env("MQTT_PORT", "8883"))
MQTT_TLS = _env("MQTT_TLS", "true").lower() == "true"
MQTT_USER = _env("MQTT_USER", obrigatorio=True)
MQTT_PASS = _env("MQTT_PASS", obrigatorio=True)
MQTT_CLIENT_ID = _env("MQTT_CLIENT_ID", "mitha-backend")
MQTT_TOPICO_BASE = _env("MQTT_TOPICO_BASE", "irrigacao")  # assina irrigacao/+/dados e irrigacao/+/decisao
# ESP32 que recebe os comandos do app (irrigacao/<id>/comando) antes da primeira leitura chegar
DISPOSITIVO_PADRAO = _env("DISPOSITIVO_PADRAO", "esp32-01")

# Regras de alerta
OFFLINE_APOS_MIN = int(_env("OFFLINE_APOS_MIN", "3"))
VERIFICAR_EFEITO_APOS_MIN = int(_env("VERIFICAR_EFEITO_APOS_MIN", "10"))
AUMENTO_MINIMO_PCT = float(_env("AUMENTO_MINIMO_PCT", "0.5"))  # pontos percentuais
INTERVALO_FUZZY_MIN = int(_env("INTERVALO_FUZZY_MIN", "1"))

# Sessões do app
SESSAO_DIAS = int(_env("SESSAO_DIAS", "30"))

# Push (opcional): caminho do JSON da conta de serviço do Firebase
FIREBASE_CREDENCIAIS = _env("FIREBASE_CREDENCIAIS", "")
