# Teste manual da bomba

O teste completo está no [sketch original](../src/data/geralbroker/geralbroker.ino). Os trechos do teste estão comentados em `firmware/`. O diff abaixo registra a remoção original.

## Comandos do Monitor Serial

- `B<n>` ligava a bomba por `n` segundos, com limite de 10 segundos. `B3` e `B5` pediam 3 e 5 segundos, respectivamente.
- `B0` desligava a bomba imediatamente. O prefixo `b` minúsculo também era aceito.
- Saiu também a mensagem de inicialização que anunciava os comandos. O ajuste de hora pelo Serial permanece disponível.

## Timer de desligamento

- `Ticker timerBomba` e `timerBomba.once_ms(...)` desligavam o relé após o prazo, mesmo durante uma operação de rede no `loop()`.
- `verificarBomba()` conferia o tempo decorrido, e `desligarBomba()` cancelava o timer, desligava o relé e atualizava o estado usado pelo firmware.

## Acionamento do relé

- `BOMBA_PIN` apontava para o GPIO 23, ligado à entrada IN do módulo relé. No teste, `BOMBA_ATIVA_EM_HIGH = true` configurava HIGH para ligar e LOW para desligar.
- `escreverBomba()` aplicava essa polaridade ao GPIO. A inicialização escrevia o nível de desligado antes de configurar o pino como saída.
- `ligarBomba()` acionava o relé, limitava a duração e programava o desligamento.

No firmware atual, o fuzzy registra o centroide e a sugestão de irrigação no Monitor Serial.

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
