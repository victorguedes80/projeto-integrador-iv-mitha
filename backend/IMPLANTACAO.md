# Implantação do backend do MITHA na Azure

Arquitetura escolhida para a VM de **1 GB de RAM**:

- **Banco:** Azure Database for PostgreSQL (servidor flexível, gerenciado). Fica fora da VM, então não disputa memória com o HiveMQ, e tem backup automático. É gratuito nos 12 primeiros meses da conta (750 h/mês da instância B1ms + 32 GB).
- **Backend + Caddy (HTTPS):** containers Docker na mesma VM do HiveMQ (cerca de 120 MB de RAM no total).

Tempo estimado: 40 a 60 minutos.

---

## Parte 0 — Antes de tudo: troque a senha vazada

O arquivo `src/data/geralbroker/secrets.h` foi enviado ao repositório público com a senha real do usuário MQTT `mitha-esp32` (e a do Wi-Fi).

1. Na VM, troque a senha do `mitha-esp32` no arquivo de credenciais do HiveMQ (extensão File RBAC) e reinicie o container do HiveMQ.
2. Atualize o `secrets.h` local do ESP32 e grave o firmware de novo.
3. Apague `src/data/geralbroker/secrets.h` do repositório e acrescente essa linha ao `.gitignore` da raiz.

---

## Parte 1 — Criar o banco (portal da Azure)

1. Entre em **portal.azure.com** com a conta do **Azure for Students**.
2. Na busca do topo, digite **Azure Database for PostgreSQL flexible servers** e clique em **+ Criar** (se aparecer, escolha **Servidor flexível**).
3. Aba **Básico**:
   - **Assinatura:** Azure for Students.
   - **Grupo de recursos:** o mesmo da VM do HiveMQ.
   - **Nome do servidor:** `mitha-db` (ou outro livre; vira `mitha-db.postgres.database.azure.com`).
   - **Região:** a mesma da VM (Chile Central). Se a opção gratuita não estiver disponível nela, use **Brazil South**.
   - **Versão do PostgreSQL:** 16.
   - **Tipo de carga de trabalho:** Desenvolvimento.
   - **Computação + armazenamento → Configurar servidor:**
     - Camada: **Com intermitência (Burstable)**;
     - Tamanho: **Standard_B1ms**;
     - Armazenamento: **32 GiB**;
     - **Desmarque** "Crescimento automático do armazenamento" (passar de 32 GB sai da faixa gratuita);
     - Alta disponibilidade: **desativada**.

     Clique em **Salvar**.
   - **Autenticação:** somente PostgreSQL. Usuário administrador `mithaadmin` e uma senha forte. **Anote os dois.**
4. Aba **Rede**:
   - Método de conectividade: **Acesso público (endereços IP permitidos)**.
   - Em **Regras de firewall**, clique em **+ Adicionar regra de firewall**: nome `vm-hivemq`, IP inicial e final = **IP público da VM** (está na página *Visão geral* da VM).
   - Opcional: **+ Adicionar endereço IP do cliente atual**, para testar do seu computador.
5. **Revisar + criar**. Confira se a estimativa de custo indica a oferta gratuita e clique em **Criar**. Leva de 5 a 10 minutos.
6. Com o servidor pronto, abra-o e vá em **Bancos de dados → + Adicionar**. Nome: `mitha`. **Salvar**.
7. Em **Visão geral**, copie o **Nome do servidor** (ex.: `mitha-db.postgres.database.azure.com`).

Recomendado: em **Gerenciamento de custos → Orçamentos**, crie um orçamento de US$ 5 com alerta por e-mail, para ser avisado se algo sair da faixa gratuita.

---

## Parte 2 — Preparar a VM

### 2.1 Abrir as portas 80 e 443

Portal → sua VM → **Rede** (ou *Configurações de rede*) → **+ Criar regra de porta → Regra de porta de entrada**:

| Nome | Porta | Protocolo | Ação |
|---|---|---|---|
| `http` | 80 | TCP | Permitir |
| `https` | 443 | TCP | Permitir |

A porta 80 é usada só para o Let's Encrypt emitir o certificado HTTPS.

### 2.2 Entrar na VM

```bash
ssh azureuser@mitha-broker.chilecentral.cloudapp.azure.com
```

### 2.3 Criar 1 GB de swap (memória de reserva)

Com 1 GB de RAM, o swap evita que o sistema mate um container durante o build.

```bash
sudo fallocate -l 1G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
free -h        # deve mostrar "Swap: 1.0Gi"
```

### 2.4 Conferir o Docker Compose

```bash
docker compose version
```

Se der erro, instale o plugin: `sudo apt update && sudo apt install -y docker-compose-plugin`.

### 2.5 Ver se a porta 80 está livre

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

Depois de subir o backend (Parte 3), teste com `sudo certbot renew --dry-run`.

---

## Parte 3 — Subir o backend

### 3.1 Levar o código para o GitHub (no seu computador, com o GitHub Desktop)

1. Copie a pasta `backend/` (deste pacote) para a **raiz** do repositório local `projeto-integrador-iv-mitha`.
2. No GitHub Desktop, confira que **não aparece** nenhum arquivo `.env` na lista de mudanças. Faça o commit "Adiciona backend (coletor MQTT + API)" e clique em **Push origin**.

### 3.2 Baixar na VM

```bash
cd ~
git clone https://github.com/victorguedes80/projeto-integrador-iv-mitha.git   # na primeira vez
# nas próximas vezes:  cd ~/projeto-integrador-iv-mitha && git pull
cd ~/projeto-integrador-iv-mitha/backend
```

### 3.3 Configurar as variáveis

```bash
cp .env.example .env
nano .env
chmod 600 .env
```

Preencha:

- `DATABASE_URL`: `postgresql://mithaadmin:SENHA@mitha-db.postgres.database.azure.com:5432/mitha?sslmode=require`
  - Se a senha tiver `@`, `:`, `/`, `#` ou `?`, troque pelo código: `@` → `%40`, `:` → `%3A`, `/` → `%2F`, `#` → `%23`, `?` → `%3F`.
- `MQTT_USER` / `MQTT_PASS`: o usuário só de leitura (`mitha-registros`) e a senha dele.
- `DOMINIO`: já vem preenchido com o domínio da VM.

No `nano`, salve com **Ctrl+O, Enter** e saia com **Ctrl+X**.

### 3.4 Subir

```bash
docker compose up -d --build
```

O primeiro build leva alguns minutos. Depois acompanhe o log:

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

### 3.5 Criar o usuário do app

```bash
docker compose exec backend python -m app.criar_usuario seu.email@exemplo.com
```

O comando pede a senha duas vezes (mínimo 8 caracteres). Crie um usuário por integrante, se quiser.

### 3.6 Testar

No navegador:

- `https://mitha-broker.chilecentral.cloudapp.azure.com/api/saude` deve mostrar `{"ok":true,"ultima_leitura":"..."}`.
- `https://mitha-broker.chilecentral.cloudapp.azure.com/api/docs` abre a documentação interativa:
  1. Use **POST /auth/login** e copie o `token`.
  2. Clique em **Authorize** e cole o token.
  3. Teste **GET /status** e **GET /historico**.

Pelo terminal:

```bash
curl -s -X POST https://mitha-broker.chilecentral.cloudapp.azure.com/api/auth/login \
  -H 'Content-Type: application/json' -d '{"email":"seu.email@exemplo.com","senha":"SUA_SENHA"}'
```

Para conferir a memória: `docker stats --no-stream` e `free -h`.

---

## Parte 4 — Notificações push (opcional, pode ficar para depois)

1. Em **console.firebase.google.com**, crie um projeto `mitha` (plano gratuito Spark).
2. **Configurações do projeto → Contas de serviço → Gerar nova chave privada**. Isso baixa um `.json`, que é **segredo**: não vai para o GitHub.
3. Do seu computador, envie para a VM:
   ```bash
   scp chave.json azureuser@mitha-broker.chilecentral.cloudapp.azure.com:~/projeto-integrador-iv-mitha/backend/segredos/firebase.json
   ```
   Se a pasta não existir, crie antes, na VM: `mkdir -p ~/projeto-integrador-iv-mitha/backend/segredos`.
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

---

## Parte 6 — Operação do dia a dia

| Tarefa | Comando (na pasta `backend/` da VM) |
|---|---|
| Atualizar depois de um `git push` | `git pull && docker compose up -d --build` |
| Ver logs | `docker compose logs -f backend` |
| Reiniciar | `docker compose restart backend` |
| Parar | `docker compose down` |
| Consultar o banco | `docker run --rm -it postgres:16-alpine psql "$(grep ^DATABASE_URL .env \| cut -d= -f2-)"` |

**Backup:** o Azure faz backup automático diário do banco (7 dias de retenção por padrão). Para restaurar, use o servidor no portal → **Visão geral → Restaurar**.

**Exportar os dados para os notebooks de IC:**

```sql
\copy (SELECT * FROM leituras ORDER BY ts) TO 'leituras.csv' CSV HEADER
```

---

## Problemas comuns

| Sintoma | Causa provável | Solução |
|---|---|---|
| Caddy não obtém o certificado (log do caddy com `challenge failed`) | Portas 80/443 fechadas no NSG ou porta 80 ocupada | Parte 2.1 e 2.5 |
| `connection timeout` ao conectar no banco | IP da VM fora do firewall do PostgreSQL | Parte 1, passo 4 |
| `password authentication failed` | Usuário ou senha errados, ou caractere especial não codificado | Parte 3.3 |
| `Falha ao conectar no broker: Not authorized` | `MQTT_USER`/`MQTT_PASS` errados | Conferir no RBAC do HiveMQ |
| Container reinicia sozinho, ou `Killed` no build | Falta de memória | Conferir o swap (Parte 2.3) |
| `/api/status` sempre "Coletando histórico" | Firmware ainda não publica `decisao` | Parte 5 |
