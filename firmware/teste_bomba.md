# Teste manual da bomba

O teste manual está ativo em `firmware/` e também está disponível no [sketch original](../src/data/geralbroker/geralbroker.ino). O diff abaixo registra a remoção anterior.

## Comandos do Monitor Serial

- `B<n>` solicita segundos e `BM<n>` solicita milissegundos. Por exemplo, `B1` solicita 14 mL e `BM500` solicita 4 mL pela curva medida.
- `B0` desliga a bomba imediatamente, inclusive durante um pulso automático. O prefixo `b` minúsculo também é aceito.
- Use o Monitor Serial a 115200 baud com final de linha configurado para nova linha. O ajuste de hora pelo Serial permanece disponível.

Para medir apenas os pulsos manuais, configure `FUZZY_ATIVO = false` em [controle.h](controle.h) e mantenha `BASELINE_ATIVO = false` em [controle.cpp](controle.cpp). Após recompilar e gravar o firmware, o Serial informa que o Fuzzy DPV está desativado. A coleta continua a cada minuto. Use `FUZZY_ATIVO = true` e grave novamente para retomar o automático.

## Estimativa de volume

A [curva da bomba](calibracao_bomba.h) interpola as pesagens para pulsos de 300 a 3.000 ms. Por exemplo, `BM1500` deve mostrar **23,00 mL estimados** no Serial. No ensaio de verificação, cinco disparos entregaram de 22 a 23 mL, com média de 22,8 mL. O limite diário padrão é **60 mL**. No painel do app é possível alterar o volume ou escolher **Sem limite**. O consumo soma os comandos manuais, fuzzy e baseline, inclusive durante o modo sem limite, e recomeça às 00h de Fortaleza. Um pulso que exceda o saldo, saia da curva medida ou possa atravessar a meia-noite é recusado por inteiro. Um pedido menor ainda pode usar o saldo disponível.

O firmware grava a reserva em flash antes de ligar a bomba, arredondando o volume para cima ao microlitro. A reserva integral permanece contabilizada se o pulso for interrompido, faltar energia ou o temporizador falhar depois da gravação. Sem hora válida ou sem acesso ao registro de consumo, o acionamento fica bloqueado. O comando `B0` continua disponível.

## Timer de desligamento

- Um temporizador do ESP32 desliga o relé após o prazo, mesmo durante uma operação de rede no `loop()`.
- `verificarBomba()` confere o prazo e informa no Monitor Serial quando o pulso termina.

## Acionamento do relé

- `BOMBA_PIN` apontava para o GPIO 23, ligado à entrada IN do módulo relé. No teste, `BOMBA_ATIVA_EM_HIGH = true` configurava HIGH para ligar e LOW para desligar.
- `escreverBomba()` aplicava essa polaridade ao GPIO. A inicialização escrevia o nível de desligado antes de configurar o pino como saída.
- `ligarBomba()` acionava o relé, limitava a duração e programava o desligamento.

O Fuzzy DPV é avaliado junto com a coleta dos sensores, após dois intervalos de histórico. Com `INTERVALO_COLETA_MIN = 1`, a primeira decisão sai após 2 minutos e as próximas saem a cada minuto. Com `10`, a primeira sai após 20 minutos e as próximas a cada 10 minutos. O Monitor Serial informa a dose, o tempo e a ação executada. Um comando manual substitui o pulso em andamento e tem prioridade sobre a avaliação em curso. O primeiro pulso automático exige 15 minutos desde a primeira coleta válida. Cada desligamento efetivo, inclusive por `B0`, inicia outra espera de 15 minutos. A coleta continua durante as esperas. O fuzzy descarta doses abaixo de 4 mL e converte as demais pela curva medida da bomba (4 mL correspondem a 500 ms).

## Diff da remoção

As linhas com `-` foram retiradas do firmware novo. As linhas com `+` mostram o ajuste de hora que ficou no sketch.

### `firmware.ino`

```diff
--- a/firmware/firmware.ino
+++ b/firmware/firmware.ino
@@ -27,9 +27,6 @@
 int tamanhoBufferSerial = 0;
 
-// Le a serial sem bloquear o loop.
-// Aceita a hora e comandos da bomba:
-//   B5 = liga a bomba por 5 s (maximo 10 s)
-//   B0 = desliga a bomba
-void lerComandosSerial() {
+// Le o ajuste de hora sem bloquear o loop.
+void lerHoraSerial() {
   while (Serial.available() > 0) {
     char c = (char)Serial.read();
@@ -42,12 +39,5 @@
       bufferSerial[tamanhoBufferSerial] = '\0';
 
-      // "B5" = bomba por 5 s; "B0" = desliga
-      if (bufferSerial[0] == 'B' || bufferSerial[0] == 'b') {
-        unsigned long seg = strtoul(bufferSerial + 1, nullptr, 10);
-        ligarBomba(seg * 1000UL);
-      } else {
-        aplicarHoraSerial(bufferSerial);
-      }
-
+      aplicarHoraSerial(bufferSerial);
       tamanhoBufferSerial = 0;
       continue;
@@ -75,5 +65,4 @@
 
 void setup() {
-  iniciarControle();
   Serial.begin(115200);
 
@@ -82,5 +71,4 @@
   iniciarRelogioLocal(__DATE__, __TIME__);
 
-  Serial.println("Teste da bomba: digite B3 para ligar por 3 s, B0 para desligar");
   Serial.println("Fuzzy em observacao: resultado apos 20 min de historico.");
 
@@ -94,10 +82,5 @@
 
 void loop() {
-  // Hora e comandos da bomba pelo Monitor Serial
-  lerComandosSerial();
-
-  // Desliga a bomba quando o tempo acabar
-  verificarBomba();
-
+  lerHoraSerial();
   atualizarServidor();
 
```

### `controle.cpp`

```diff
--- a/firmware/controle.cpp
+++ b/firmware/controle.cpp
@@ -2,45 +2,7 @@
 
 #include <Arduino.h>
-#include <Ticker.h>
 #include "controlador_fuzzy.h"
 
 namespace {
-// Bomba: GPIO 23 -> IN do modulo rele
-#define BOMBA_PIN 23
-
-// Define a polaridade do rele. Use false para um modulo ativo em LOW.
-const bool BOMBA_ATIVA_EM_HIGH = true;
-
-// Tempo maximo que a bomba pode ficar ligada de uma vez
-// (seguranca: evita alagar o vaso se algo travar)
-const unsigned long BOMBA_MAX_MS = 10UL * 1000;
-
-// Timer independente do loop: desliga a bomba no tempo certo
-// mesmo se o loop estiver ocupado (consulta HTTP, conexao MQTT)
-Ticker timerBomba;
-
-bool bombaLigada = false;
-unsigned long bombaInicio = 0;
-unsigned long bombaDuracao = 0;
-
-// Escreve no pino respeitando o nivel de acionamento do modulo
-void escreverBomba(bool ligar) {
-  digitalWrite(BOMBA_PIN, (ligar == BOMBA_ATIVA_EM_HIGH) ? HIGH : LOW);
-}
-
-void desligarBomba() {
-  timerBomba.detach();
-  escreverBomba(false);
-
-  if (bombaLigada) {
-    Serial.printf(
-      "Bomba DESLIGADA (ficou %lu ms ligada)\n",
-      millis() - bombaInicio
-    );
-  }
-
-  bombaLigada = false;
-}
-
 constexpr uint32_t JANELA_MINUTOS = 20;
 constexpr uint32_t JANELA_MS = JANELA_MINUTOS * 60UL * 1000;
@@ -79,43 +41,4 @@
 }  // namespace
 
-// Liga a bomba por um tempo limitado a BOMBA_MAX_MS
-void ligarBomba(unsigned long duracaoMs) {
-  if (duracaoMs == 0) {
-    desligarBomba();
-    return;
-  }
-
-  if (duracaoMs > BOMBA_MAX_MS) {
-    duracaoMs = BOMBA_MAX_MS;
-  }
-
-  bombaDuracao = duracaoMs;
-  bombaInicio = millis();
-  bombaLigada = true;
-  escreverBomba(true);
-
-  // Desligamento garantido pelo timer
-  timerBomba.once_ms(duracaoMs, []() {
-    escreverBomba(false);
-  });
-
-  Serial.printf("Bomba LIGADA por %lu ms\n", duracaoMs);
-}
-
-// Atualiza o estado e o aviso no Monitor Serial
-// depois que o timer desligou o pino
-void verificarBomba() {
-  if (bombaLigada &&
-      millis() - bombaInicio >= bombaDuracao) {
-    desligarBomba();
-  }
-}
-
-void iniciarControle() {
-  // Define o nivel desligado antes de configurar o pino como saida.
-  escreverBomba(false);
-  pinMode(BOMBA_PIN, OUTPUT);
-}
-
 void avaliarIrrigacao(uint32_t ms, float umidade) {
   const AmostraSolo atual{ms, umidade};
@@ -123,5 +46,4 @@
   if (calcularTendencia(atual, tendencia)) {
     const DecisaoFuzzy decisao = calcularFuzzy(umidade, tendencia);
-    // A decisão em minutos é observada pelo Serial. A bomba segue em teste manual.
     Serial.printf(
       "Fuzzy | Solo: %.1f %% | Tendencia: %.4f p.p./min | Centroide: %.3f min | Sugestao: %d min\n",
```

### `controle.h`

```diff
--- a/firmware/controle.h
+++ b/firmware/controle.h
@@ -3,6 +3,3 @@
 #include <stdint.h>
 
-void iniciarControle();
-void ligarBomba(unsigned long duracaoMs);
-void verificarBomba();
 void avaliarIrrigacao(uint32_t ms, float umidade);
```
