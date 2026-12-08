#include <Arduino.h>
#include "controle.h"
#include "relogio.h"
#include "sensores.h"
#include "servidor.h"

namespace {
const unsigned long ESTACAO_AMOSTRAGEM =
  10UL * 60 * 1000;      // 10 minutos

const unsigned long RETRY =
  10UL * 1000;           // 10 segundos

constexpr unsigned long ESPERA_INICIAL_METEO_MS = 20000;
unsigned long inicioEsperaMeteo = 0;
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
        const bool emMilissegundos = bufferSerial[1] == 'M' || bufferSerial[1] == 'm';
        const char* duracao = bufferSerial + (emMilissegundos ? 2 : 1);
        char* fim;
        const unsigned long valor = strtoul(duracao, &fim, 10);
        if (*duracao < '0' || *duracao > '9' || *fim != '\0') {
          Serial.println("Comando invalido. Use B3 (s), BM150 (ms) ou B0.");
        } else {
          const unsigned long ms = emMilissegundos ? valor : min(valor, ULONG_MAX / 1000UL) * 1000UL;
          ligarBomba(ms);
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

void coletarLeituras(uint32_t ms) {
  LeituraSensor solo;
  LeituraSensor chuva;
  lerSensores(solo, chuva);
  const AvaliacaoFuzzy fuzzy = avaliarIrrigacao(ms, solo.percentual, chuva.percentual);
  enfileirar(ms, solo, chuva, fuzzy);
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

  Serial.println("Bomba manual: B3 liga por 3 s, BM150 liga por 150 ms, B0 desliga");
  Serial.printf("Coleta a cada %lu min; Fuzzy DPV %s.\n",
                static_cast<unsigned long>(INTERVALO_COLETA_MIN),
                FUZZY_ATIVO ? "ativo" : "desativado");

  inicioEsperaMeteo = millis();
  ultimaTentativa = inicioEsperaMeteo - RETRY;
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
  if (!inicializado && (!pendente || agora - inicioEsperaMeteo >= ESPERA_INICIAL_METEO_MS)) {
    inicializado = true;
    ultimaLeitura = agora;
    coletarLeituras(agora);
  }

  // --------------------------------
  // CONSULTA METEOROLOGICA
  // --------------------------------

  if (pendente && wifiConectado() &&
      agora - ultimaTentativa >= RETRY) {

    if (tentativas == 0) {
      ultimaConsulta = agora;
    }
    ultimaTentativa = agora;
    tentativas++;

    Serial.printf(
      "\nTentativa API %d/3\n",
      tentativas
    );

    bool sucesso = consultarMeteo();

    if (sucesso || tentativas >= 3) {
      pendente = false;
    }
  }

  if (!inicializado) {
    return;
  }

  agora = millis();

  // --------------------------------
  // SENSORES LOCAIS E FUZZY
  // --------------------------------

  if (agora - ultimaLeitura >= INTERVALO_COLETA_MS) {
    ultimaLeitura = agora;
    coletarLeituras(agora);
  }

  // --------------------------------
  // OPEN-METEO
  // --------------------------------

  if (!pendente &&
      agora - ultimaConsulta >=
      ESTACAO_AMOSTRAGEM) {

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
