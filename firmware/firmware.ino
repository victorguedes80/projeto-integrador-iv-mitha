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
bool linhaSerialLonga = false;
QueueHandle_t filaHoraSerial = nullptr;

void lerComandosSerial() {
  while (Serial.available() > 0) {
    char c = (char)Serial.read();

    if (c == '\n' || c == '\r') {
      if (linhaSerialLonga) {
        linhaSerialLonga = false;
        Serial.println("Comando serial muito longo");
      }
      if (tamanhoBufferSerial == 0) {
        continue;
      }
      bufferSerial[tamanhoBufferSerial] = '\0';
      tamanhoBufferSerial = 0;

      if (bufferSerial[0] == 'B' || bufferSerial[0] == 'b') {
        const char* duracao = bufferSerial + 1;
        char* fim;
        const unsigned long seg = strtoul(duracao, &fim, 10);
        if (*duracao < '0' || *duracao > '9' || *fim != '\0') {
          Serial.println("Comando invalido. Use B5, B3 ou B0.");
        } else {
          ligarBomba(min(seg, ULONG_MAX / 1000UL) * 1000UL);
        }
      } else if (filaHoraSerial == nullptr) {
        aplicarHoraSerial(bufferSerial);
      } else if (xQueueSend(filaHoraSerial, bufferSerial, 0) != pdPASS) {
        Serial.println("Fila de ajuste de hora cheia. Tente novamente.");
      }
      continue;
    }

    if (linhaSerialLonga) {
      continue;
    }
    if (tamanhoBufferSerial >= (int)sizeof(bufferSerial) - 1) {
      tamanhoBufferSerial = 0;
      linhaSerialLonga = true;
      continue;
    }

    bufferSerial[tamanhoBufferSerial++] = c;
  }
}

// Mantem o teste manual responsivo durante conexoes MQTT e consultas HTTP.
void atenderSerial(void*) {
  for (;;) {
    lerComandosSerial();
    verificarBomba();
    vTaskDelay(1);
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
  iniciarControle();
  Serial.begin(115200);

  iniciarSensores();
  iniciarServidor();
  iniciarRelogioLocal(__DATE__, __TIME__);

  filaHoraSerial = xQueueCreate(4, sizeof(bufferSerial));
  if (filaHoraSerial != nullptr &&
      xTaskCreate(atenderSerial, "serial", 4096, nullptr, 1, nullptr) != pdPASS) {
    vQueueDelete(filaHoraSerial);
    filaHoraSerial = nullptr;
  }
  if (filaHoraSerial == nullptr) {
    Serial.println("Serial no loop: comandos podem esperar pela rede.");
  }

  Serial.println("Teste da bomba: B5 liga por 5 s, B3 liga por 3 s, B0 desliga");
  Serial.println("Fuzzy DPV em observacao: primeira recomendacao apos 20 min de historico.");

  // Inicia a consulta meteorologica
  // imediatamente no primeiro loop
  tentativas = 0;
  pendente = true;

  ultimaTentativa = millis() - RETRY;
}

void loop() {
  if (filaHoraSerial == nullptr) {
    lerComandosSerial();
    verificarBomba();
  } else {
    char linhaHora[sizeof(bufferSerial)];
    while (xQueueReceive(filaHoraSerial, linhaHora, 0) == pdPASS) {
      aplicarHoraSerial(linhaHora);
    }
  }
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
