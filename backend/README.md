# Backend do MITHA

Um único serviço Python que:

1. **Coleta** as mensagens MQTT do ESP32 (`irrigacao/+/dados` a cada 1 min e `irrigacao/+/decisao` a cada decisão do Fuzzy DPV) e grava no PostgreSQL.
2. **Gera alertas**: ESP32 sem sinal (sem leitura há mais de 3 min), leitura anormal (sensor no limite), sem dados do clima (`acao = sem_estacao`), irrigação sem efeito (a umidade não subiu 10 min depois) e irrigação concluída.
3. **Envia push** pelo Firebase Cloud Messaging (opcional), respeitando as preferências de notificação.
4. **Serve a API** que o app usa (Histórico, Irrigações, Alertas, Configurações).

O app continua recebendo as leituras **ao vivo direto do MQTT**; a API serve o que precisa de histórico.

```
ESP32 ──MQTT/TLS──► HiveMQ (VM) ──► app (ao vivo)
                        │
                        ▼
              backend (este serviço, VM) ──► PostgreSQL (container na mesma VM)
                        │
                        ▼
              Caddy (HTTPS) ──► app: https://<domínio>/api
```

Como implantar na VM da Azure (banco, HTTPS e backup): **[IMPLANTACAO.md](IMPLANTACAO.md)**.

## Mensagens esperadas do ESP32

`irrigacao/esp32-01/dados` (já publicado hoje):

```json
{"solo": {"ts": 1791914204, "adc": 2112, "do": 1, "pct": 21.5},
 "chuva": {"ts": 1791914204, "adc": 4095, "do": 1, "pct": 0},
 "estacao": {"ts": 1791913500, "ts_consulta": 1791914202, "temp": 30, "ur": 56}}
```

`irrigacao/esp32-01/decisao` (a ser publicado pelo firmware a cada decisão):

```json
{"ts": 1791914204, "acao": "acionar", "classe": "alta", "solo_pct": 21.4, "solo_projetado": 20.9,
 "tendencia_pct_min": -0.05, "temp": 31.0, "ur": 52, "dpv_kpa": 2.16,
 "intensidade": 0.62, "dose_ml": 20.3, "duracao_ms": 1110, "acionou": true}
```

- `acao`: `acionar` | `nao_acionar` | `sem_estacao` | `aguardando_historico`
- `classe`: `nula` | `baixa` | `moderada` | `alta` | `muito_alta`
- Publicar os dois tópicos com **retain = true**. Mensagens repetidas (mesmo `ts`) são ignoradas.

Enquanto o firmware não publicar `decisao`, a API funciona com as leituras, e o status fica em "Coletando histórico".

## API

Base: `https://<domínio>/api`. Documentação interativa: `https://<domínio>/api/docs`.
Todas as rotas, exceto `/saude` e `/auth/login`, exigem `Authorization: Bearer <token>`.

| Método e rota | Tela do app | Retorno |
|---|---|---|
| `GET /saude` | — | `{ok, ultima_leitura}` |
| `POST /auth/login` `{email, senha}` | Login | `{token, expira_em_dias}` |
| `GET /status` | Painel | `{estado: em_espera\|irrigando\|sem_dados_clima\|offline\|pausado\|chuva, titulo, descricao}` |
| `GET /irrigacao/pausa` | Painel | `{pausado, pausa_ate, confirmado, limite_diario_ml}` (`confirmado`: a última leitura do ESP32 já mostra esse estado) |
| `POST /irrigacao/pausa` `{horas}` | Painel | pausa a irrigação automática por `horas` (padrão 10, até 48) e publica o comando; devolve o estado e `enviado` |
| `POST /irrigacao/retomar` | Painel | encerra a pausa e publica o comando; devolve o estado e `enviado` |
| `PUT /irrigacao/limite-diario` `{limite_diario_ml}` | Painel | aceita um inteiro positivo em mL ou `null` para sem limite. O padrão é 60 mL. Publica o limite e a pausa juntos no comando MQTT retido e devolve o estado e `enviado`. |
| `POST /irrigacao/manual` `{dose_ml}` | Irrigações | botão "Irrigar agora": publica `{"irrigar_ml", "emitido"}` (não retido) em `irrigacao/<disp>/comando`; ignora pausa e chuva, o ESP32 mantém o limite diário configurado e descarta pedidos com mais de 2 min. Devolve `{enviado, dose_ml}` |
| `GET /leituras/ultima` | Painel | última linha de `leituras` |
| `GET /dispositivo` | Painel / Configurações | `{id, online, ultima_leitura}` |
| `GET /historico?sensor=umidade_solo&periodo=dia\|semana\|safra` | Histórico | `{pontos[{t, valor}], resumo{minimo, media, maximo}, irrigacoes[{t, dose_ml}]}` |
| `GET /leituras?em=<ISO>` | Detalhe | leitura mais próxima do instante |
| `GET /irrigacoes?periodo=semana` | Irrigações | `{resumo{quantidade, total_ml}, itens[{ts, tipo: fuzzy\|sem_efeito, rotulo, ...}]}` |
| `GET /decisoes?horas=24` | — | decisões do fuzzy |
| `GET /alertas` | Alertas | `{nao_lidos, itens}` |
| `GET /alertas/{id}` | Detalhe do evento | `{alerta, decisao, leituras_no_momento, grafico}` |
| `POST /alertas/{id}/lido` · `POST /alertas/lidos` | Alertas | `{alterados}` |
| `GET\|PUT /preferencias/notificacoes` | Configurações | `{sensor_offline, leitura_anormal, sem_efeito, sem_estacao, concluida}` |
| `GET\|PUT /cultura/fase` | Configurações | `{fase: muda\|floracao\|frutificacao}` |
| `POST /dispositivos/fcm-token` `{token}` | (após login) | registra o celular para push |

## Estrutura

```
app/
  main.py          inicia API + coletor + verificador num único processo
  coletor.py       cliente MQTT (paho) → banco
  regras.py        interpretação das mensagens e status do Painel (sem banco, testável)
  alertas.py       regras de alerta e checagem periódica (offline, efeito da irrigação)
  repositorio.py   todo o SQL
  api.py           rotas
  auth.py          login e sessão (Bearer)
  senhas.py        hash PBKDF2
  push.py          Firebase Cloud Messaging (opcional)
  schema.sql       tabelas (aplicado automaticamente ao iniciar)
  criar_usuario.py cria usuário do app
tests/             pytest (regras + SQL real contra PostgreSQL)
backup.sh          backup diário do banco (cron)
docker-compose.yml db (PostgreSQL) + backend + caddy (HTTPS)
```

## Testes

```bash
pip install pytest
python -m pytest tests            # regras puras
# SQL real contra um PostgreSQL local:
PSQL_TESTE="psql -h localhost -U postgres -d mitha_teste" python -m pytest tests
```
