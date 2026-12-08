# MITHA - Mini Tomato Hydration Assistant

Projeto desenvolvido na disciplina de **Projeto Integrador IV**, integrando conhecimentos das disciplinas de **Internet das Coisas (IoT)** e **Inteligência Computacional Aplicada**.

O **MITHA (Mini Tomato Hydration Assistant)** propõe o desenvolvimento de um sistema inteligente de irrigação voltado ao cultivo de tomateiro-cereja.

## Objetivo

Desenvolver um sistema inteligente capaz de auxiliar e automatizar a irrigação de tomateiro-cereja por meio da integração entre **sensoriamento IoT**, **dados ambientais** e **técnicas de Inteligência Computacional**.

O sistema deverá monitorar as condições do cultivo, estimar sua necessidade hídrica e utilizar essas informações como apoio à decisão de irrigação.

## Inteligência Computacional

A partir das condições ambientais e do solo, será desenvolvido um modelo de Inteligência Computacional para auxiliar na identificação das situações em que a irrigação deve ser acionada.

Inicialmente, o problema será abordado como uma tarefa de **classificação binária**, considerando os estados:

- Válvula aberta;
- Válvula fechada.

## Dataset

O conjunto de dados utilizado inicialmente no desenvolvimento do modelo está disponível no **Mendeley Data**:

https://data.mendeley.com/datasets/h8sfcf9487/1

O dataset contém dados obtidos em cultivos de tomate e será utilizado como base experimental inicial para o desenvolvimento do modelo de Inteligência Computacional.

> **Observação:** o sistema MITHA tem como cultura-alvo o tomateiro-cereja. O dataset selecionado é proveniente de cultivo de tomate e será utilizado como aproximação inicial durante o desenvolvimento do modelo.

Os dados originais não são versionados neste repositório devido ao tamanho dos arquivos. Para reproduzir as análises, o dataset deve ser baixado diretamente da fonte indicada acima.

## Estrutura do Repositório

```text
.
├── data/
│   ├── raw/                 # Dados originais do Mendeley (não versionados)
│   │   ├── 2023/
│   │   ├── 2024/
│   │   └── 2025/
│   │
│   └── processed/           # Dados integrados e preparados para análise
│
├── notebooks/
│   └── 01_analise_exploratoria.ipynb
│
├── src/
│   └── data_processing/
│       ├── parse_readmes.py
│       ├── check_schema.py
│       ├── merge_m2.py
│       └── eda_descritiva.py
│
├── experiments/             # Experimentos dos modelos de IC
│
├── results/
│   ├── schema/              # Informações sobre a estrutura dos datasets
│   └── statistics/          # Estatísticas descritivas e resultados
│
├── docs/                    # Documentação e entregas da disciplina
│
├── .gitignore
├── requirements.txt
└── README.md
```

## Configuração do Ambiente

### 1. Clonar o repositório

```bash
git clone <URL_DO_REPOSITORIO>
cd projeto-integrador-iv-mitha
```

### 2. Criar um ambiente virtual

No Windows:

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
```

No Linux:

```powershell
python3 -m venv .venv
source .venv/bin/activate
```

### 3. Instalar as dependências

```powershell
pip install -r requirements.txt
```

O arquivo `requirements.txt` deve conter as bibliotecas utilizadas pelo projeto, como:

```text
pandas
numpy
matplotlib
jupyter
```

Outras dependências poderão ser adicionadas conforme o desenvolvimento dos modelos de Inteligência Computacional.

## Preparação dos Dados

### 1. Baixar o dataset

Faça o download dos arquivos disponibilizados no Mendeley Data:

https://data.mendeley.com/datasets/h8sfcf9487/1

### 2. Organizar os arquivos

Os arquivos originais devem ser mantidos com seus nomes originais e organizados por safra:

```text
data/
└── raw/
    ├── 2023/
    │   └── arquivos da safra de 2023
    │
    ├── 2024/
    │   └── arquivos da safra de 2024
    │
    └── 2025/
        └── arquivos da safra de 2025
```

Os dados presentes em `data/raw/` não são enviados ao GitHub.

## Pipeline de Processamento

Todos os comandos abaixo devem ser executados a partir da **raiz do repositório**.

### 1. Analisar os READMEs do dataset

O script `parse_readmes.py` extrai informações sobre os arquivos, campos, sensores e características das diferentes safras.

```powershell
python src/data_processing/parse_readmes.py --root data/raw --out results/schema
```

### 2. Verificar a compatibilidade dos CSVs

O script `check_schema.py` compara as colunas existentes nos arquivos das safras de 2023, 2024 e 2025.

```powershell
python src/data_processing/check_schema.py --root data/raw --out results/schema
```

Os resultados dessas verificações são armazenados em:

```text
results/schema/
```

### 3. Gerar os datasets processados

O script `merge_m2.py` integra os dados necessários para o desenvolvimento do modelo, incluindo informações ambientais, de solo, indicadores, estado da válvula e medição de água.

```powershell
python src/data_processing/merge_m2.py --root data/raw --out data/processed
```

Ao final da execução, serão gerados:

```text
data/processed/
├── dataset_m2_2023.csv
├── dataset_m2_2024.csv
└── dataset_m2_2025.csv
```

Esses arquivos possuem os dados das diferentes fontes integrados em uma estrutura adequada para a análise exploratória e desenvolvimento dos modelos.

### 4. Gerar estatísticas descritivas

O script `eda_descritiva.py` calcula estatísticas descritivas para cada safra e também para as variáveis comuns às três safras.

```powershell
python src/data_processing/eda_descritiva.py --root data/processed --out results/statistics
```

Entre os resultados gerados estão:

```text
results/statistics/
├── descritiva_2023.csv
├── descritiva_2024.csv
├── descritiva_2025.csv
├── descritiva_consolidado.csv
├── media_por_safra.csv
└── mediana_por_safra.csv
```

## Análise Exploratória

A análise exploratória dos dados é realizada no notebook:

```text
notebooks/01_analise_exploratoria.ipynb
```

O notebook utiliza como entrada os arquivos presentes em:

```text
data/processed/
```

A análise inclui, entre outros aspectos:

- estrutura e dimensão dos datasets;
- análise de valores ausentes;
- estatísticas descritivas;
- distribuição das variáveis;
- identificação e investigação de possíveis outliers;
- distribuição da variável-alvo `valve_state`;
- comparação entre as diferentes safras;
- análise das relações entre variáveis ambientais, de solo e o estado da válvula.

## Fluxo dos Dados

```text
Dataset original
      │
      ▼
data/raw/
      │
      ├── parse_readmes.py
      │         └──► results/schema/
      │
      ├── check_schema.py
      │         └──► results/schema/
      │
      ▼
  merge_m2.py
      │
      ▼
data/processed/
      │
      ├── eda_descritiva.py
      │         └──► results/statistics/
      │
      ▼
01_analise_exploratoria.ipynb
      │
      ▼
Desenvolvimento dos modelos
```

## Coleta de Dados com ESP32 (IoT)

Além do dataset do Mendeley, o MITHA coleta dados próprios em campo com um **ESP32**. As leituras são enviadas por **MQTT** para um broker **HiveMQ** hospedado na **Azure** e gravadas localmente por um script Python.

### Arquitetura

```text
┌──────────────────────┐      MQTT + TLS (8883)      ┌───────────────────────────┐
│ ESP32                │ ──────────────────────────► │ HiveMQ CE (Docker)        │
│ • sensor de solo     │  irrigacao/esp32-01/dados   │ VM Ubuntu na Azure        │
│ • sensor de chuva    │                             │ usuário/senha (File RBAC) │
│ • Open-Meteo (HTTPS) │                             └─────────────┬─────────────┘
└──────────────────────┘                                           │ MQTT + TLS
                                                                   ▼
                                                     ┌───────────────────────────┐
                                                     │ registros.py              │
                                                     │ grava em                  │
                                                     │ data/esp/dados.jsonl      │
                                                     └───────────────────────────┘
```

### Funcionamento do ESP32

Abra `firmware/firmware.ino` na IDE do Arduino. O sketch de teste da bomba continua em `src/data/geralbroker/geralbroker.ino`. Os módulos do firmware ficam na mesma pasta:

- `sensores.cpp` lê os sensores locais e converte a leitura do solo em umidade volumétrica pela curva de `calibracao_solo.h`.
- `servidor.cpp` cuida de Wi-Fi, MQTT, fila offline e Open-Meteo.
- `relogio.cpp` sincroniza o relógio e aceita o ajuste pelo Monitor Serial.
- `controle.cpp` mantém o histórico de umidade e registra a decisão do fuzzy. `controlador_fuzzy.cpp` contém as regras e a defuzzificação.

O firmware segue este ciclo:

1. Tenta conectar ao Wi-Fi em 2,4 GHz, começando pela eduroam quando configurada, e sincroniza o relógio via NTP após obter IP.
2. Consulta a API **Open-Meteo** para obter a temperatura e a umidade relativa do ar em Fortaleza. Repete a consulta a cada **10 minutos**, com até 3 tentativas enquanto houver Wi-Fi. Na partida, os sensores começam a coletar ao concluir a primeira sequência de consulta ou após 20 segundos de espera no loop.
3. Lê os sensores locais no intervalo definido por `INTERVALO_COLETA_MIN` em `firmware/controle.h` (**1 minuto**):
   - **umidade do solo**: pinos AO 36 e DO 27;
   - **chuva/molhamento**: pinos AO 39 e DO 26.
4. Monta um JSON com as leituras e a avaliação do controlador da mesma coleta e publica no tópico `irrigacao/esp32-01/dados`.
5. Se o broker estiver indisponível, guarda até 120 leituras e envia a fila assim que a conexão voltar e houver horário válido. Sem Wi-Fi, inicia um novo ciclo de conexão após quatro coletas offline (cerca de quatro minutos com coleta a cada minuto). Cada ciclo tenta até três vezes por rede, com prioridade para a eduroam.
6. A partir da terceira coleta, o Fuzzy DPV usa dois intervalos de histórico para projetar a umidade do solo um intervalo à frente. Com `INTERVALO_COLETA_MIN = 1`, a avaliação usa 2 minutos de histórico e projeta 1 minuto à frente. O primeiro pulso automático exige pelo menos 15 minutos desde a primeira coleta válida. Se a estação ficar indisponível, usa a última amostra válida em memória. Até obter a primeira amostra meteorológica válida, o firmware segue coletando sem iniciar pulsos automáticos. O fallback Baseline está desativado em `firmware/controle.cpp`.
7. Antes de ligar a bomba, confere dois bloqueios. Os dois bloqueios valem para o Fuzzy DPV e para o Baseline:
   - **Pausa remota:** o app pede ao backend, que publica `{"pausa_ate": <Unix>}` (retido) em `irrigacao/esp32-01/comando`. O ESP32 assina esse tópico, guarda a pausa na flash e só retoma a irrigação automática no horário indicado ou quando recebe `{"pausa_ate": 0}`. Sem relógio válido, uma pausa salva continua valendo.
   - **Chuva:** com `BLOQUEAR_IRRIGACAO_COM_CHUVA = true` em `firmware/controle.h`, um molhamento a partir de `CHUVA_LIMIAR_PCT` (30 %, o mesmo do app) bloqueia a irrigação, e o bloqueio dura `CHUVA_ESPERA_MIN` (60 min) depois da última leitura com chuva. Use `false` para desativar.

Na parcela de 150 cm², 100% da escala equivale a 12,29 mL, a mesma lâmina de 86 L na linha de 105 m². A [calibração da bomba](firmware/calibracao_bomba.h) usa interpolação linear por trechos entre as pesagens. A dose de 12,29 mL corresponde a cerca de 919 ms. Pedidos abaixo de 1 mL, o menor ponto medido, ficam sem pulso automático. O Monitor Serial informa a dose solicitada, a duração aplicada e o volume estimado. Os [comandos manuais](firmware/teste_bomba.md) têm prioridade sobre o fuzzy. `B<n>` (segundos) e `BM<n>` (milissegundos) substituem o pulso em andamento. `B0` desliga a bomba até a próxima avaliação automática.

Exemplo de mensagem publicada:

```json
{
  "solo":    {"ts": 1796004028, "adc": 1873, "do": 1, "mv": 1631, "pct": 20.0},
  "chuva":   {"ts": 1796004028, "adc": 4095, "do": 1, "pct": 0},
  "estacao": {"ts": 1796004000, "ts_consulta": 1796004027, "temp": 27.3, "ur": 79},
  "fuzzy": {
    "umidade_projetada_pct": 20.0,
    "dpv_kpa": 0.762,
    "centroide": 0.6256,
    "intensidade": 0.5722,
    "irrigacao": {"estado": "iniciada", "duracao_ms": 671, "volume_estimado_ml": 7.02}
  },
  "controle": {"pausa_ate": 0, "bloqueio_chuva": false}
}
```

| Campo | Descrição |
|---|---|
| `ts` | Timestamp Unix (UTC) da leitura |
| `adc` | Valor bruto do conversor analógico (0–4095) |
| `do` | Saída digital do módulo do sensor |
| `solo.mv` | Mediana de 21 leituras do AO do solo, em milivolts |
| `solo.pct` | Umidade volumétrica do solo (%), convertida de `solo.mv` pela curva de calibração (0 a 50 % medidos; até ~71 % por extrapolação além da saturação) |
| `chuva.pct` | Molhamento estimado pela calibração provisória do sensor de chuva (%) |
| `estacao.ts` | Horário dos dados informado pela Open-Meteo |
| `estacao.ts_consulta` | Horário em que o ESP fez a consulta |
| `temp` / `ur` | Temperatura (°C) e umidade relativa do ar (%) |
| `fuzzy.umidade_projetada_pct` | Entrada de umidade do solo projetada um intervalo à frente (%) |
| `fuzzy.dpv_kpa` | Entrada de déficit de pressão de vapor do ar (kPa) |
| `fuzzy.centroide` / `fuzzy.intensidade` | Saída defuzzificada em 0–1 e intensidade ajustada pelo limiar nulo em 0–1 |
| `fuzzy.irrigacao.estado` | Resultado da avaliação automática |
| `fuzzy.irrigacao.duracao_ms` | Tempo programado do pulso automático (ms) |
| `fuzzy.irrigacao.volume_estimado_ml` | Volume previsto para a duração programada, pela calibração da bomba (mL) |
| `controle.pausa_ate` | Fim da pausa remota em vigor (Unix UTC); `0` quando o fuzzy está ativo |
| `controle.bloqueio_chuva` | `true` enquanto a chuva bloqueia a irrigação automática |

Até a primeira consulta válida, `estacao` é `null`. Nas duas primeiras coletas, `fuzzy` é `null` enquanto o histórico é formado. Depois disso, cada coleta traz a avaliação correspondente. Em uma avaliação sem dados da estação, o estado é `sem_estacao` e DPV, centroide e intensidade são `null`.

Quando o estado é `iniciada`, a duração e o volume registram o pulso programado. Uma intervenção manual posterior pode alterar a duração efetiva. Os demais estados (`sem_pulso`, `ignorada`, `falha_timer`, `sem_estacao`, `pausada` e `chuva`) registram zero em duração e volume. `pausada` e `chuva` indicam que o fuzzy pediu um pulso, mas o bloqueio correspondente o impediu; a intensidade calculada continua no JSON.

### Calibração do sensor de umidade do solo

O sensor de solo é resistivo (módulo com saídas AO e DO, alimentado em 3,3 V) e o fabricante não fornece curva de conversão. A curva foi medida em 03/12/2026 pelo método gravimétrico, com o solo do vaso:

1. 500 mL de solo seco num pote, compactado como no vaso.
2. Adição de água em etapas de 25 mL (5 % do volume), com mistura e compactação a cada etapa.
3. Em cada etapa, leitura com o comando `C` do sketch de teste (`src/data/geralbroker/geralbroker.ino`): mediana de 51 leituras do AO em milivolts, registrada depois de estabilizar.
4. Umidade volumétrica de cada etapa: água acumulada ÷ volume de solo × 100. O solo encharcou com 250 mL (50 %).

![Curva de calibração do sensor de umidade do solo](data/calibracao/calibracao_solo.png)

| Umidade volumétrica | Saída AO |
|---|---|
| 0 % (seco) | 3171 mV |
| 20 % | 1631 mV |
| 25 % | 1504 mV |
| 30 % | 1434 mV |
| 50 % (saturação medida) | 1056 mV |
| ~71 % (extrapolado, água livre no vaso) | 660 mV |

Os pontos medidos ficam em `data/calibracao/calibracao_solo.csv`. O script `src/data/calibracao/ajustar_calibracao_solo.py` gera a partir deles o gráfico (`data/calibracao/calibracao_solo.png`) e o arquivo `firmware/calibracao_solo.h`, que o firmware usa para converter mV em umidade por interpolação linear entre os pontos. Acima de 3171 mV o valor fica em 0 %.

O solo saturou com 50 %. Com mais água, a leitura continuou caindo até cerca de 660 mV (vaso totalmente encharcado), mas essa água fica livre e não é retida nos poros. Para a umidade continuar subindo nessa situação, a curva é estendida até 660 mV com a inclinação do último trecho medido (opção `--extrapolar-ate-mv`), chegando a ~71 %. Valores acima de 50 % indicam excesso de água no vaso, e não umidade retida no solo. Abaixo de 660 mV o valor fica em ~71 %:

```bash
python src/data/calibracao/ajustar_calibracao_solo.py --csv data/calibracao/calibracao_solo.csv --volume-solo 500 --extrapolar-ate-mv 660 --saida-h firmware/calibracao_solo.h
```

Na faixa usada pelo fuzzy (20 a 25 %), o sensor varia cerca de 25 mV por ponto percentual, e entre 25 e 30 % só 14 mV. Por isso o firmware usa a mediana de 21 leituras. A curva vale para este solo, com o sensor no 3,3 V e na mesma profundidade. Ao trocar o solo ou o sensor, refaça a calibração.

> **Dados anteriores à calibração:** até o commit `6306aaa` (03/12/2026), o `solo.pct` era um percentual provisório entre `SOLO_SECO = 4095` e `SOLO_MOLHADO = 1600`, sem relação com a umidade volumétrica. Registros gravados antes de o firmware calibrado ser instalado no ESP não são comparáveis com os novos. A partir desta versão, as mensagens trazem o campo `solo.mv`, que identifica as leituras calibradas.

### Broker MQTT

O broker é o **HiveMQ Community Edition**, rodando em Docker numa VM Ubuntu da Azure (assinatura Azure for Students).

| Item | Valor |
|---|---|
| Host | `mitha-broker.chilecentral.cloudapp.azure.com` |
| Porta | `8883` (MQTT sobre TLS, certificado Let's Encrypt) |
| Autenticação | Usuário e senha, via extensão HiveMQ File RBAC |
| Tópico | `irrigacao/esp32-01/dados` |

Usuários e permissões:

| Usuário | Permissão | Usado por |
|---|---|---|
| `mitha-esp32` | publicar em `irrigacao/#` e assinar `irrigacao/esp32-01/comando` | ESP32 |
| `mitha-registros` | assinar `irrigacao/#` e publicar em `irrigacao/+/comando` | backend, `registros.py` e ferramentas de teste |

> As senhas **não** são versionadas. Peça-as a um integrante da equipe.

### Configurar e gravar o ESP32

1. Instale na IDE do Arduino:
   - o pacote de placas **esp32 by Espressif** (validado com a versão 4.0.0);
   - as bibliotecas **PubSubClient** e **ArduinoJson** (v7).
2. Em `firmware/`, copie `secrets.example.h` para `secrets.h` e preencha os valores:

   | Constante | Conteúdo |
   |---|---|
   | `WIFI_SSID` / `WIFI_PASS` | Nome e senha da rede reserva (2,4 GHz) |
   | `EDUROAM_IDENTITY` / `EDUROAM_PASSWORD` | Identidade no formato `CPF@ufc.br` e senha institucional |
   | `MQTT_HOST_S` | Endereço do broker |
   | `MQTT_USER_S` / `MQTT_PASS_S` | Usuário `mitha-esp32` e a senha dele |

   Com as credenciais da eduroam preenchidas, o ESP32 usa a eduroam da UFC primeiro, com o certificado CA incorporado. Depois de três falhas, tenta a rede reserva até três vezes. Cada tentativa tem até 15 segundos. Se a reserva conectar, o ESP32 permanece nela até a conexão cair. Para usar apenas a eduroam, deixe `WIFI_SSID` vazio (o valor `"eduroam"` também é aceito). Para usar apenas a rede com senha, deixe as credenciais da eduroam vazias.

3. Grave o firmware e abra o Monitor Serial em **115200**. O esperado é ver `MQTT conectado` e, a cada minuto, `--- MQTT publicado ---`.

O arquivo local `firmware/secrets.h` está no `.gitignore`.

Códigos de erro mais comuns no Monitor Serial:

| Mensagem | Causa provável |
|---|---|
| Fica em `Conectando Wi-Fi.....` | SSID ou senha errados, ou rede de 5 GHz |
| `Falha MQTT, estado: -2` | Host errado, porta 8883 bloqueada ou VM desligada |
| `Falha MQTT, estado: 4` | Senha do `mitha-esp32` incorreta |
| `Falha MQTT, estado: 5` | Usuário sem permissão (usuário errado) |

### Gravar os dados recebidos

O script `src/data/broker_mqtt/registros.py` assina o tópico e acrescenta cada mensagem como uma linha em `data/esp/dados.jsonl`. As credenciais são lidas de variáveis de ambiente.

No Windows (PowerShell):

```powershell
$env:HIVEMQ_HOST="mitha-broker.chilecentral.cloudapp.azure.com"
$env:HIVEMQ_USER="mitha-registros"
$env:HIVEMQ_PASS="<senha>"
python src/data/broker_mqtt/registros.py
```

No Linux:

```bash
export HIVEMQ_HOST="mitha-broker.chilecentral.cloudapp.azure.com"
export HIVEMQ_USER="mitha-registros"
export HIVEMQ_PASS="<senha>"
python3 src/data/broker_mqtt/registros.py
```

O script requer `paho-mqtt>=2.0`.

### Monitorar com o MQTT Explorer

O [MQTT Explorer](https://mqtt-explorer.com/) é um cliente MQTT gráfico e gratuito. Com ele, é possível ver as mensagens chegando ao broker em tempo real, sem rodar nenhum código. Ele é útil para testar o broker e o ESP32 de forma independente.

**1. Criar a conexão**

Abra o MQTT Explorer, clique em **+** (Connections) e preencha:

| Campo | Valor |
|---|---|
| Name | `Mitha (Azure)` |
| Protocol | `mqtt://` |
| Host | `mitha-broker.chilecentral.cloudapp.azure.com` |
| Port | `8883` |
| Encryption (tls) | ligado |
| Validate certificate | ligado |
| Username | `mitha-registros` |
| Password | senha do `mitha-registros` |

**2. Definir o tópico**

1. Clique em **ADVANCED**.
2. Remova os tópicos padrão (`#` e `$SYS/#`).
3. Adicione `irrigacao/#` e clique em **BACK**.

> Atenção à grafia: o tópico é `irrigacao`, **sem** cedilha, **sem** til e com **um** "r". Tópicos MQTT diferenciam cada caractere.

**3. Conectar**

Clique em **SAVE** e depois em **CONNECT**. Com o ESP32 ligado, a árvore `irrigacao → esp32-01 → dados` aparece e é atualizada a cada minuto. Clique em `dados` para ver o JSON da última leitura e o histórico de mensagens.

**Observações**

- O usuário `mitha-registros` tem permissão apenas para **ler**. Tentativas de publicar por essa conexão são recusadas pelo broker, e isso é esperado.
- Se a conexão falhar:
  - **Timeout**: confira se a VM está ligada e se a porta `8883` está liberada no grupo de segurança de rede da Azure.
  - **Not authorized / Bad username or password**: confira o usuário e a senha.
- A árvore vazia com a conexão ativa indica que o broker está funcionando, mas o ESP32 não está publicando. Nesse caso, verifique o Monitor Serial do ESP32.

## Entregas

O desenvolvimento do projeto é organizado de forma incremental ao longo da disciplina.

### M1 - Problem & Dataset (Concluído)

- Definição do problema;
- Seleção e descrição do dataset;
- Definição da hipótese inicial.

### M2 - First Model

- Exploração dos dados;
- Pré-processamento dos dados;
- Definição e implementação do baseline;
- Desenvolvimento do primeiro modelo de Inteligência Computacional;
- Avaliação dos resultados iniciais.

### M3 - Model Validation

- Avaliação experimental;
- Análise de erros;
- Seleção do modelo.

### M4 - IoT Architecture

- Definição dos sensores;
- Comunicação;
- Arquitetura Edge/Cloud.

### M5 - Prototype

- Desenvolvimento do hardware;
- Comunicação;
- Aquisição de dados.

### M6 - Final Demonstration

- Integração do sistema;
- Validação;
- Relatório técnico.

## Equipe

- **Anderson Moura Costa do Nascimento**
- **Matheus Simão Sales**
- **Victor Guedes Alves Teixeira**

## Instituição

**Universidade Federal do Ceará - UFC**

**Curso de Engenharia de Computação**

**Projeto Integrador IV**
