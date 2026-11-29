#include <Arduino.h>
#include "controle.h"
#include "relogio.h"
#include "sensores.h"
#include "servidor.h"

namespace {
const unsigned long SENSOR_AMOSTRAGEM =
  1UL * 60 * 1000;       // 1 minuto

const unsigned long ESTACAO_AMOSTRAGEM =
  15UL * 60 * 1000;      // 15 minutos

const unsigned long RETRY =
  10UL * 1000;           // 10 segundos

unsigned long ultimaLeitura = 0;
unsigned long ultimaConsulta = 0;
unsigned long ultimaTentativa = 0;

int tentativas = 0;

bool pendente = true;
bool inicializado = false;

char bufferSerial[24];
int tamanhoBufferSerial = 0;

// Le o ajuste de hora sem bloquear o loop.
void lerHoraSerial() {
  while (Serial.available() > 0) {
    char c = (char)Serial.read();

    if (c == '\r') {
      continue;
    }

    if (c == '\n') {
      bufferSerial[tamanhoBufferSerial] = '\0';

      /* Teste manual da bomba (desativado)
      // B5 liga por 5 segundos. B0 desliga.
      if (bufferSerial[0] == 'B' || bufferSerial[0] == 'b') {
        unsigned long seg = strtoul(bufferSerial + 1, nullptr, 10);
        ligarBomba(seg * 1000UL);
        tamanhoBufferSerial = 0;
        continue;
      }
      */
      aplicarHoraSerial(bufferSerial);
      tamanhoBufferSerial = 0;
      continue;
    }

    // Linha longa demais: descarta
    if (tamanhoBufferSerial >= (int)sizeof(bufferSerial) - 1) {
      tamanhoBufferSerial = 0;
      continue;
    }

    bufferSerial[tamanhoBufferSerial++] = c;
  }
}

void coletarLeituras() {
  LeituraSensor solo;
  LeituraSensor chuva;
  uint32_t ms = millis();
  lerSensores(solo, chuva);
  enfileirar(solo, chuva);
  avaliarIrrigacao(ms, solo.percentual);
}
}  // namespace

void setup() {
  // iniciarControle();  // Teste manual da bomba
  Serial.begin(115200);

  iniciarSensores();
  iniciarServidor();
  iniciarRelogioLocal(__DATE__, __TIME__);

  // Serial.println("Teste da bomba: B3 liga por 3 s, B0 desliga");
  Serial.println("Fuzzy em observacao: resultado apos 20 min de historico.");

  // Inicia a consulta meteorologica
  // imediatamente no primeiro loop
  tentativas = 0;
  pendente = true;

  ultimaTentativa = millis() - RETRY;
}

void loop() {
  lerHoraSerial();
  // verificarBomba();  // Teste manual da bomba
  atualizarServidor();

  unsigned long agora = millis();

  // --------------------------------
  // CONSULTA METEOROLOGICA
  // --------------------------------

  if (pendente &&
      agora - ultimaTentativa >= RETRY) {

    ultimaTentativa = agora;
    tentativas++;

    Serial.printf(
      "\nTentativa API %d/3\n",
      tentativas
    );

    bool sucesso = consultarMeteo();

    if (sucesso || tentativas >= 3) {
      pendente = false;

      // Primeira sequencia:
      // API primeiro, sensores depois
      if (!inicializado) {
        inicializado = true;

        coletarLeituras();

        // Inicia os dois intervalos
        // somente apos a coleta inicial
        unsigned long inicioColetas = millis();

        ultimaLeitura = inicioColetas;
        ultimaConsulta = inicioColetas;
      }
    }
  }

  // Aguarda a primeira consulta
  // ser concluida ou esgotar tentativas
  if (!inicializado) {
    return;
  }

  agora = millis();

  // --------------------------------
  // SENSORES LOCAIS - 1 MINUTO
  // --------------------------------

  if (agora - ultimaLeitura >=
      SENSOR_AMOSTRAGEM) {

    ultimaLeitura = agora;

    coletarLeituras();
  }

  // --------------------------------
  // OPEN-METEO - 15 MINUTOS
  // --------------------------------

  if (!pendente &&
      agora - ultimaConsulta >=
      ESTACAO_AMOSTRAGEM) {

    ultimaConsulta = agora;

    tentativas = 0;
    pendente = true;

    // Permite primeira tentativa imediata
    ultimaTentativa = agora - RETRY;
  }

  // --------------------------------
  // PUBLICACAO MQTT
  // --------------------------------

  // Envia as leituras acumuladas assim que
  // houver broker conectado e relogio valido
  enviarFila();
}
