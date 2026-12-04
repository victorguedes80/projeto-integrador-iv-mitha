# Implantação do backend do MITHA na VM da Azure

Tudo roda na **mesma VM do HiveMQ** (Ubuntu, 1 GB de RAM), em containers Docker:

| Container | Função | Memória |
|---|---|---|
| `db` | PostgreSQL 16 (configuração enxuta), sem porta aberta para a internet | ~60–100 MB |
| `backend` | API + coletor MQTT + alertas (um processo Python) | ~80 MB |
| `caddy` | HTTPS automático (Let's Encrypt) para `https://<domínio>/api` | ~20 MB |

Tempo estimado: 30 a 45 minutos.

---

## Parte 0 — Antes de tudo: troque a senha vazada

O arquivo `src/data/geralbroker/secrets.h` foi enviado ao repositório público com a senha real do usuário MQTT `mitha-esp32` (e a do Wi-Fi).

1. Na VM, troque a senha do `mitha-esp32` no arquivo de credenciais do HiveMQ (extensão File RBAC) e reinicie o container do HiveMQ.
2. Atualize o `secrets.h` local do ESP32 e grave o firmware de novo.
3. Apague `src/data/geralbroker/secrets.h` do repositório e acrescente essa linha ao `.gitignore` da raiz.

---

## Parte 1 — Preparar a VM

### 1.1 Abrir as portas 80 e 443 (portal da Azure)

Portal → **Máquinas virtuais** → sua VM → **Rede** (ou *Configurações de rede*) → **+ Criar regra de porta → Regra de porta de entrada**:

| Nome | Porta | Protocolo | Ação |
|---|---|---|---|
| `http` | 80 | TCP | Permitir |
| `https` | 443 | TCP | Permitir |

A porta 80 é usada só para o Let's Encrypt emitir o certificado HTTPS. A porta do PostgreSQL (5432) **não** deve ser aberta.

### 1.2 Entrar na VM

```bash
ssh azureuser@mitha-broker.chilecentral.cloudapp.azure.com
```

### 1.3 Criar 1 GB de swap (obrigatório)

Com 1 GB de RAM, o swap evita que o sistema mate o HiveMQ ou o Postgres num pico de memória.

```bash
sudo fallocate -l 1G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
free -h        # deve mostrar "Swap: 1.0Gi"
```

Se `free -h` já mostrava swap antes, pule este passo.

### 1.4 Conferir a memória que o HiveMQ já usa

```bash
free -h
docker stats --no-stream
```

- Na linha `Mem:`, a coluna **available** deve ter pelo menos uns **350 MB** livres.
- Se o container do HiveMQ estiver usando mais de **500 MB**, me avise antes de seguir. Dá para limitar a memória da JVM dele.

### 1.5 Conferir o Docker Compose

```bash
docker compose version
```

Se der erro, instale o plugin: `sudo apt update && sudo apt install -y docker-compose-plugin`.

### 1.6 Ver se a porta 80 está livre

```bash
sudo ss -ltnp | grep -E ':80 |:443 '
```

- **Sem resultado:** tudo certo.
- **Aparece algo:** algum serviço já usa a porta. Pare-o antes de seguir.

O certificado do HiveMQ provavelmente foi gerado pelo **certbot**. Veja como:

```bash
sudo grep authenticator /etc/letsencrypt/renewal/*.conf
```

Se aparecer `authenticator = standalone`, a renovação automática do certificado do HiveMQ vai precisar da porta 80, que passará a ser do Caddy. Acrescente estas duas linhas na seção `[renewalparams]` do mesmo arquivo `.conf`:

```
pre_hook = docker stop backend-caddy-1
post_hook = docker start backend-caddy-1
```

Depois de subir o backend (Parte 2), teste com `sudo certbot renew --dry-run`.

---

## Parte 2 — Subir o backend

### 2.1 Levar o código para o GitHub (no seu computador, com o GitHub Desktop)

1. Copie a pasta `backend/` para a **raiz** do repositório local `projeto-integrador-iv-mitha`, ao lado de `firmware/` e `src/`.
2. No GitHub Desktop, confira que **não aparece** nenhum arquivo `.env` na lista de mudanças. Faça o commit "Adiciona backend (coletor MQTT + API + PostgreSQL)" e clique em **Push origin**.

### 2.2 Baixar na VM

```bash
cd ~
git clone https://github.com/victorguedes80/projeto-integrador-iv-mitha.git   # na primeira vez
# nas próximas vezes:  cd ~/projeto-integrador-iv-mitha && git pull
cd ~/projeto-integrador-iv-mitha/backend
```

### 2.3 Configurar as variáveis

Gere uma senha para o banco:

```bash
openssl rand -hex 16
```

Copie o resultado e edite o `.env`:

```bash
cp .env.example .env
nano .env
chmod 600 .env
```

Preencha:

- `DB_SENHA` com a senha gerada.
- `DATABASE_URL`: troque `TROQUE-POR-UMA-SENHA-FORTE` pela **mesma** senha. O resto da linha fica igual (`@db:5432/mitha`).
- `MQTT_USER` / `MQTT_PASS`: o usuário só de leitura (`mitha-registros`) e a senha dele.
- `DOMINIO`: já vem preenchido com o domínio da VM.

No `nano`, salve com **Ctrl+O, Enter** e saia com **Ctrl+X**.

### 2.4 Subir

```bash
docker compose up -d --build
```

O primeiro build leva alguns minutos. Confira se os três containers estão `running` (o `db` deve aparecer como `healthy`):

```bash
docker compose ps
```

Depois acompanhe o log:

```bash
docker compose logs -f backend
```

Você deve ver:

```
... mitha.push: Push desativado (FIREBASE_CREDENCIAIS não configurado)
... mitha.coletor: Conectado ao broker mitha-broker...:8883
... Application startup complete.
```

Saia do log com **Ctrl+C** (os containers continuam rodando).

### 2.5 Criar o usuário do app

```bash
docker compose exec backend python -m app.criar_usuario seu.email@exemplo.com
```

O comando pede a senha duas vezes (mínimo 8 caracteres). Crie um usuário por integrante, se quiser.

### 2.6 Testar

No navegador:

- `https://mitha-broker.chilecentral.cloudapp.azure.com/api/saude` deve mostrar `{"ok":true,"ultima_leitura":"..."}`. Com o ESP32 ligado, `ultima_leitura` é preenchido em até 1 minuto.
- `https://mitha-broker.chilecentral.cloudapp.azure.com/api/docs` abre a documentação interativa:
  1. Use **POST /auth/login** e copie o `token`.
  2. Clique em **Authorize** e cole o token.
  3. Teste **GET /status** e **GET /historico**.

Para ver as leituras chegando no banco:

```bash
docker compose exec db psql -U mitha -d mitha -c "SELECT ts, solo_pct, temp, ur FROM leituras ORDER BY ts DESC LIMIT 5;"
```

Para conferir a memória depois de tudo no ar: `free -h` e `docker stats --no-stream`.

---

## Parte 3 — Backup automático

Os dados ficam no disco da VM (volume `pgdata`). O script `backup.sh` gera um arquivo compactado e guarda os últimos 14.

### 3.1 Testar o backup manualmente

```bash
cd ~/projeto-integrador-iv-mitha/backend
./backup.sh
ls -lh ~/backups
```

### 3.2 Agendar todo dia às 3h30 (horário da VM)

```bash
crontab -e
```

Se perguntar o editor, escolha `nano` (opção 1). Acrescente esta linha no fim do arquivo:

```
30 3 * * * /home/azureuser/projeto-integrador-iv-mitha/backend/backup.sh >> /home/azureuser/backups/backup.log 2>&1
```

Salve e saia. No dia seguinte, confira com `cat ~/backups/backup.log`.

### 3.3 Guardar uma cópia fora da VM (recomendado, semanal)

Do **seu computador**:

```bash
scp "azureuser@mitha-broker.chilecentral.cloudapp.azure.com:~/backups/*.sql.gz" ./backups-mitha/
```

Se a VM for apagada ou o disco falhar, essa cópia é o que sobra.

### 3.4 Restaurar um backup

```bash
cd ~/projeto-integrador-iv-mitha/backend
docker compose stop backend
gunzip -c ~/backups/mitha-AAAA-MM-DD_HHMM.sql.gz | docker compose exec -T db psql -U mitha -d mitha
docker compose start backend
```

Para restaurar sobre um banco que já tem dados, apague-os antes:
`docker compose exec db psql -U mitha -d mitha -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;"`

---

## Parte 4 — Notificações push (opcional, pode ficar para depois)

1. Em **console.firebase.google.com**, crie um projeto `mitha` (plano gratuito Spark).
2. **Configurações do projeto → Contas de serviço → Gerar nova chave privada**. Isso baixa um `.json`, que é **segredo**: não vai para o GitHub.
3. Na VM, crie a pasta `mkdir -p ~/projeto-integrador-iv-mitha/backend/segredos`. Depois, do seu computador, envie o arquivo:
   ```bash
   scp chave.json azureuser@mitha-broker.chilecentral.cloudapp.azure.com:~/projeto-integrador-iv-mitha/backend/segredos/firebase.json
   ```
4. Na VM, ajuste as permissões e ative o push:
   ```bash
   chmod 644 segredos/firebase.json
   # no .env:  FIREBASE_CREDENCIAIS=/segredos/firebase.json
   docker compose up -d
   ```
5. O log deve mostrar `Push ativado`. O app registra o celular em `POST /dispositivos/fcm-token` depois do login.

---

## Parte 5 — O que o firmware precisa publicar

O backend já grava as leituras de `irrigacao/esp32-01/dados`. Para o status, as irrigações e o alerta "sem efeito", o ESP32 precisa publicar a decisão do Fuzzy DPV em `irrigacao/esp32-01/decisao`. O formato está no [README](README.md#mensagens-esperadas-do-esp32).

- Publique **os dois tópicos com retain**.
- O usuário `mitha-esp32` já pode publicar em `irrigacao/#`, então não há mudança no HiveMQ.

### 5.1 Pausa remota pelo app (tópico de comandos)

O botão **Pausar 10 h** do Painel grava o fim da pausa no banco, e o backend publica `{"pausa_ate": <Unix>}` **com retain** em `irrigacao/esp32-01/comando` (`{"pausa_ate": 0}` para retomar). O ESP32 assina esse tópico. Como a mensagem é retida, ele recebe o último comando sempre que se conecta, mesmo se estava offline na hora do clique. A cada reconexão ao broker, o backend republica o estado salvo no banco.

Isso exige duas permissões novas no HiveMQ:

1. Na VM, abra o arquivo de credenciais da extensão File RBAC (o mesmo da Parte 0).
2. No papel (`<role>`) usado pelo `mitha-esp32`, acrescente dentro de `<permissions>`:

   ```xml
   <permission>
       <topic>irrigacao/esp32-01/comando</topic>
       <activity>SUBSCRIBE</activity>
   </permission>
   ```

3. No papel usado pelo `mitha-registros` (o usuário do backend), acrescente:

   ```xml
   <permission>
       <topic>irrigacao/+/comando</topic>
       <activity>PUBLISH</activity>
   </permission>
   ```

4. Salve. A extensão relê o arquivo sozinha em cerca de 1 minuto; para aplicar na hora, reinicie o container do HiveMQ.
5. Atualize o backend (`git pull` e `docker compose up -d --build`). O esquema do banco ganha as colunas novas automaticamente ao iniciar.
6. Teste: toque em **Pausar 10 h** no app. No log do backend aparece `Comando de pausa publicado`, e no Monitor Serial do ESP32 aparece `Irrigacao automatica PAUSADA ate ...`. Em até 1 min o Painel troca "Aguardando o ESP32 confirmar" por "O ESP32 confirmou a pausa".

| Sintoma | Causa provável |
|---|---|
| ESP32 não recebe (`Falha ao assinar o topico de comandos` ou nada no Serial) | falta a permissão `SUBSCRIBE` do passo 2 |
| App mostra "O ESP32 recebe o comando quando o servidor reconectar" | o broker recusou ou o backend está desconectado; confira a permissão `PUBLISH` do passo 3 e o log |

---

## Parte 6 — Operação do dia a dia

Todos os comandos rodam na pasta `~/projeto-integrador-iv-mitha/backend`.

| Tarefa | Comando |
|---|---|
| Atualizar depois de um `git push` | `git pull && docker compose up -d --build` |
| Ver logs | `docker compose logs -f backend` |
| Ver estado dos containers | `docker compose ps` |
| Reiniciar o backend | `docker compose restart backend` |
| Parar tudo (os dados são mantidos) | `docker compose down` |
| Abrir o banco (SQL) | `docker compose exec db psql -U mitha -d mitha` |
| Ver memória | `free -h` e `docker stats --no-stream` |

**Nunca use `docker compose down -v`:** o `-v` apaga o volume `pgdata`, ou seja, **todos os dados**.

**Exportar os dados para os notebooks de IC:**

```bash
docker compose exec -T db psql -U mitha -d mitha -c "\copy (SELECT * FROM leituras ORDER BY ts) TO STDOUT CSV HEADER" > leituras.csv
docker compose exec -T db psql -U mitha -d mitha -c "\copy (SELECT * FROM decisoes ORDER BY ts) TO STDOUT CSV HEADER" > decisoes.csv
```

Depois baixe no seu computador com `scp`.

---

## Problemas comuns

| Sintoma | Causa provável | Solução |
|---|---|---|
| Caddy não obtém o certificado (log do caddy com `challenge failed`) | Portas 80/443 fechadas no NSG ou porta 80 ocupada | Partes 1.1 e 1.6 |
| `password authentication failed for user "mitha"` | Senha diferente em `DB_SENHA` e `DATABASE_URL` | Corrigir o `.env`. Se o banco já foi criado com a senha errada: `docker compose down`, `docker volume rm backend_pgdata` (apaga os dados) e subir de novo |
| `db` não fica `healthy` | Pouca memória | Conferir o swap (Parte 1.3) e `docker compose logs db` |
| `Falha ao conectar no broker: Not authorized` | `MQTT_USER`/`MQTT_PASS` errados | Conferir no RBAC do HiveMQ |
| Container reinicia sozinho, ou `Killed` no build | Falta de memória | Conferir o swap (Parte 1.3) e a memória do HiveMQ (Parte 1.4) |
| `/api/status` sempre "Coletando histórico" | Firmware ainda não publica `decisao` | Parte 5 |
