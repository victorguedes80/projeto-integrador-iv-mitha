-- Esquema do banco do MITHA (PostgreSQL 14+). É idempotente: roda a cada início do serviço.

CREATE TABLE IF NOT EXISTS leituras (
    id              BIGSERIAL PRIMARY KEY,
    dispositivo     TEXT        NOT NULL,
    ts              TIMESTAMPTZ NOT NULL,          -- horário da leitura no ESP32 (solo.ts)
    recebido_em     TIMESTAMPTZ NOT NULL DEFAULT now(),
    solo_pct        REAL,
    solo_adc        INTEGER,
    solo_do         SMALLINT,
    chuva_pct       REAL,
    chuva_adc       INTEGER,
    chuva_do        SMALLINT,
    temp            REAL,                          -- estacao.temp (°C), pode ser nulo
    ur              REAL,                          -- estacao.ur (%), pode ser nulo
    estacao_ts      TIMESTAMPTZ,
    ts_reconstruido BOOLEAN     NOT NULL DEFAULT false,
    UNIQUE (dispositivo, ts)                       -- evita duplicar mensagens retidas/reenviadas
);
-- Bloqueios informados pelo firmware em cada leitura (campo "controle").
ALTER TABLE leituras ADD COLUMN IF NOT EXISTS pausa_ate      TIMESTAMPTZ;  -- pausa remota em vigor no ESP32
ALTER TABLE leituras ADD COLUMN IF NOT EXISTS bloqueio_chuva BOOLEAN;      -- irrigação bloqueada pela chuva
CREATE INDEX IF NOT EXISTS leituras_ts_idx ON leituras (dispositivo, ts DESC);
CREATE INDEX IF NOT EXISTS leituras_recebido_idx ON leituras (recebido_em DESC);

CREATE TABLE IF NOT EXISTS decisoes (
    id                BIGSERIAL PRIMARY KEY,
    dispositivo       TEXT        NOT NULL,
    ts                TIMESTAMPTZ NOT NULL,
    recebido_em       TIMESTAMPTZ NOT NULL DEFAULT now(),
    acao              TEXT        NOT NULL,        -- acionar | nao_acionar | sem_estacao | aguardando_historico | pausada | chuva | manual
    classe            TEXT,                        -- nula | baixa | moderada | alta | muito_alta
    solo_pct          REAL,
    solo_projetado    REAL,
    tendencia_pct_min REAL,
    temp              REAL,
    ur                REAL,
    dpv_kpa           REAL,
    intensidade       REAL,                        -- 0 a 1
    dose_ml           REAL,
    duracao_ms        INTEGER,
    acionou           BOOLEAN     NOT NULL DEFAULT false,
    verificado        BOOLEAN     NOT NULL DEFAULT false,  -- já checado se a umidade subiu
    sem_efeito        BOOLEAN,                             -- resultado da checagem
    UNIQUE (dispositivo, ts)
);
CREATE INDEX IF NOT EXISTS decisoes_ts_idx ON decisoes (dispositivo, ts DESC);

CREATE TABLE IF NOT EXISTS alertas (
    id          BIGSERIAL PRIMARY KEY,
    dispositivo TEXT        NOT NULL,
    tipo        TEXT        NOT NULL,              -- sensor_offline | leitura_anormal | sem_efeito | sem_estacao | concluida
    severidade  TEXT        NOT NULL,              -- info | atencao | critico
    titulo      TEXT        NOT NULL,
    descricao   TEXT        NOT NULL,
    criado_em   TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolvido_em TIMESTAMPTZ,
    lido        BOOLEAN     NOT NULL DEFAULT false,
    decisao_id  BIGINT REFERENCES decisoes(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS alertas_criado_idx ON alertas (criado_em DESC);

CREATE TABLE IF NOT EXISTS preferencias (
    chave TEXT PRIMARY KEY,                        -- mesmo nome do tipo de alerta
    ativo BOOLEAN NOT NULL
);
INSERT INTO preferencias (chave, ativo) VALUES
    ('sensor_offline', true), ('leitura_anormal', true), ('sem_efeito', true),
    ('sem_estacao', false), ('concluida', false)
ON CONFLICT (chave) DO NOTHING;

CREATE TABLE IF NOT EXISTS configuracoes (
    chave TEXT PRIMARY KEY,
    valor TEXT NOT NULL
);
INSERT INTO configuracoes (chave, valor) VALUES ('fase_cultura', 'frutificacao')
ON CONFLICT (chave) DO NOTHING;
-- 'pausa_ate': fim da pausa remota (ISO 8601, UTC) ou vazio quando o fuzzy está ativo.

CREATE TABLE IF NOT EXISTS usuarios (
    id         BIGSERIAL PRIMARY KEY,
    email      TEXT UNIQUE NOT NULL,
    senha_hash TEXT        NOT NULL,
    criado_em  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS sessoes (
    token      TEXT PRIMARY KEY,
    usuario_id BIGINT      NOT NULL REFERENCES usuarios(id) ON DELETE CASCADE,
    criado_em  TIMESTAMPTZ NOT NULL DEFAULT now(),
    expira_em  TIMESTAMPTZ NOT NULL
);

CREATE TABLE IF NOT EXISTS fcm_tokens (
    token       TEXT PRIMARY KEY,
    usuario_id  BIGINT REFERENCES usuarios(id) ON DELETE CASCADE,
    atualizado_em TIMESTAMPTZ NOT NULL DEFAULT now()
);
