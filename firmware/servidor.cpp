#include "servidor.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <PubSubClient.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <cmath>
#include "controle.h"
#include "relogio.h"
#include "secrets.h"
#include "sensores.h"

namespace {
const char* ssid = WIFI_SSID; //  rede de 2.4ghz
const char* password = WIFI_PASS;

// Broker HiveMQ na Azure (TLS)
const char* MQTT_HOST = MQTT_HOST_S;
const int MQTT_PORT = 8883;
const char* MQTT_USER = MQTT_USER_S;
const char* MQTT_PASS = MQTT_PASS_S;

const char* MQTT_CLIENT_ID = "esp32-irrigacao-01";
constexpr char MQTT_TOPIC[] = "irrigacao/esp32-01/dados";
constexpr uint16_t BUFFER_JSON = 640;
constexpr uint16_t BUFFER_MQTT = BUFFER_JSON + MQTT_MAX_HEADER_SIZE + 2 + sizeof(MQTT_TOPIC) - 1;

WiFiClientSecure mqttWifi;
PubSubClient mqtt(mqttWifi);

const unsigned long MQTT_RETRY = 5UL * 1000;

unsigned long ultimaTentativaMQTT = 0;
bool primeiraTentativaMQTT = true;

const char* url =
  "https://api.open-meteo.com/v1/forecast"
  "?latitude=-3.73&longitude=-38.53"
  "&current=temperature_2m,relative_humidity_2m"
  "&timezone=America%2FFortaleza"
  "&timeformat=unixtime";       // horarios em Unix UTC

struct LeituraEstacao {
  uint32_t ts = 0;
  uint32_t tsConsulta = 0;      // 0 = relogio ainda nao sincronizado
  uint32_t msConsulta = 0;      // millis() no momento da consulta
  float temperatura = 0;
  float umidadeRelativa = 0;
  bool disponivel = false;
};

LeituraEstacao estacao;

// Cada registro guarda uma leitura completa.
// Sem NTP, ts fica 0 e o horario e reconstruido
// depois a partir de ms (millis() da leitura).

struct Registro {
  uint32_t ms = 0;
  LeituraSensor solo;
  LeituraSensor chuva;
  LeituraEstacao estacao;
  AvaliacaoFuzzy fuzzy;
};

// Até 120 coletas durante uma interrupção do MQTT.
const int FILA_MAX = 120;

// Maximo de envios por volta do loop,
// para nao travar as leituras
const int ENVIOS_POR_LOOP = 5;

Registro fila[FILA_MAX];
int filaInicio = 0;
int filaTamanho = 0;

void verificarMQTT() {
  if (WiFi.status() != WL_CONNECTED) {
    return;
  }

  if (mqtt.connected()) {
    mqtt.loop();
    return;
  }

  unsigned long agora = millis();

  if (!primeiraTentativaMQTT &&
      agora - ultimaTentativaMQTT < MQTT_RETRY) {
    return;
  }

  primeiraTentativaMQTT = false;
  ultimaTentativaMQTT = agora;

  Serial.println("Conectando ao MQTT...");

  if (mqtt.connect(MQTT_CLIENT_ID, MQTT_USER, MQTT_PASS)) {
    Serial.println("MQTT conectado");
  } else {
    Serial.printf(
      "Falha MQTT, estado: %d\n",
      mqtt.state()
    );
  }
}

const char* nomeEstadoIrrigacao(EstadoIrrigacao estado) {
  switch (estado) {
    case EstadoIrrigacao::NaoAvaliada: return "nao_avaliada";
    case EstadoIrrigacao::SemEstacao: return "sem_estacao";
    case EstadoIrrigacao::SemPulso: return "sem_pulso";
    case EstadoIrrigacao::Iniciada: return "iniciada";
    case EstadoIrrigacao::Ignorada: return "ignorada";
    case EstadoIrrigacao::FalhaTimer: return "falha_timer";
  }
  return "desconhecido";
}

void adicionarFuzzy(JsonDocument& doc, const AvaliacaoFuzzy& avaliacao) {
  if (avaliacao.estado == EstadoIrrigacao::NaoAvaliada) {
    doc["fuzzy"] = nullptr;
    return;
  }

  JsonObject fuzzy = doc["fuzzy"].to<JsonObject>();
  fuzzy["umidade_projetada_pct"] = avaliacao.umidadeProjetada;
  if (avaliacao.estado == EstadoIrrigacao::SemEstacao) {
    fuzzy["dpv_kpa"] = nullptr;
    fuzzy["centroide"] = nullptr;
    fuzzy["intensidade"] = nullptr;
  } else {
    fuzzy["dpv_kpa"] = avaliacao.dpvKpa;
    fuzzy["centroide"] = avaliacao.centroide;
    fuzzy["intensidade"] = avaliacao.intensidade;
  }

  JsonObject irrigacao = fuzzy["irrigacao"].to<JsonObject>();
  irrigacao["estado"] = nomeEstadoIrrigacao(avaliacao.estado);
  irrigacao["duracao_ms"] = avaliacao.duracaoMs;
  irrigacao["volume_estimado_ml"] = avaliacao.volumeEstimadoMl;
}

bool publicarMQTT(Registro& r) {
  if (!mqtt.connected()) {
    return false;
  }

  // Completa os timestamps de leituras feitas
  // antes de o relogio sincronizar
  bool reconstruido = false;

  if (r.solo.ts == 0) {
    uint32_t ts = reconstruirUnix(r.ms);

    // Relogio ainda sem NTP: espera para enviar
    if (ts == 0) {
      return false;
    }

    r.solo.ts = ts;
    r.chuva.ts = ts;
    reconstruido = true;
  }

  if (r.estacao.disponivel &&
      r.estacao.tsConsulta == 0) {
    r.estacao.tsConsulta =
      reconstruirUnix(r.estacao.msConsulta);
  }

  JsonDocument doc;

  // SOLO
  doc["solo"]["ts"] = r.solo.ts;
  doc["solo"]["adc"] = r.solo.adc;
  doc["solo"]["do"] = r.solo.digital;
  doc["solo"]["pct"] =
    roundf(r.solo.percentual * 10.0f) / 10.0f;

  // CHUVA
  doc["chuva"]["ts"] = r.chuva.ts;
  doc["chuva"]["adc"] = r.chuva.adc;
  doc["chuva"]["do"] = r.chuva.digital;
  doc["chuva"]["pct"] =
    roundf(r.chuva.percentual * 10.0f) / 10.0f;

  // ESTACAO
  if (r.estacao.disponivel) {
    doc["estacao"]["ts"] = r.estacao.ts;

    doc["estacao"]["ts_consulta"] =
      r.estacao.tsConsulta;

    doc["estacao"]["temp"] =
      roundf(r.estacao.temperatura * 10.0f) / 10.0f;

    doc["estacao"]["ur"] =
      roundf(r.estacao.umidadeRelativa * 10.0f) / 10.0f;
  } else {
    doc["estacao"] = nullptr;
  }

  adicionarFuzzy(doc, r.fuzzy);

  // Indica que o horario foi calculado depois
  // (leitura feita sem NTP)
  if (reconstruido) {
    doc["ts_reconstruido"] = true;
  }

  char mensagem[BUFFER_JSON];

  size_t tamanho = serializeJson(
    doc,
    mensagem,
    sizeof(mensagem)
  );

  if (tamanho == 0 ||
      tamanho >= sizeof(mensagem)) {
    Serial.println("Erro: JSON muito grande");

    // Descarta o registro para nao travar a fila
    return true;
  }

  bool sucesso = mqtt.publish(
    MQTT_TOPIC,
    (const uint8_t*)mensagem,
    tamanho,
    false
  );

  if (sucesso) {
    Serial.println("\n--- MQTT publicado ---");
    Serial.println(mensagem);
  } else {
    Serial.println("Falha ao publicar MQTT");
  }

  return sucesso;
}

}  // namespace

void iniciarServidor() {
  // Configura MQTT (TLS)
  mqttWifi.setInsecure();          // prototipo: nao valida o certificado
  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setBufferSize(BUFFER_MQTT);
  mqtt.setSocketTimeout(10);       // TLS precisa de mais tempo

  // Wi-Fi
  WiFi.mode(WIFI_STA);
  WiFi.begin(ssid, password);

  Serial.print("Conectando Wi-Fi");

  unsigned long inicio = millis();

  while (
    WiFi.status() != WL_CONNECTED &&
    millis() - inicio < 15000
  ) {
    delay(500);
    Serial.print(".");
  }

  if (WiFi.status() == WL_CONNECTED) {
    Serial.println("\nWi-Fi conectado");

    iniciarNTP();

    struct tm horario;

    if (getLocalTime(&horario, 10000)) {
      Serial.println(
        &horario,
        "Horario: %Y-%m-%d %H:%M:%S"
      );
    } else {
      Serial.println("Falha ao sincronizar NTP");
    }

    // Primeira tentativa MQTT
    verificarMQTT();

  } else {
    Serial.println("\nFalha na conexao Wi-Fi");
  }
}

void atualizarServidor() {
  // Se o ESP ligou sem Wi-Fi, inicia o NTP
  // assim que a conexao aparecer
  if (WiFi.status() == WL_CONNECTED) {
    iniciarNTP();
  }

  // Mantem o MQTT conectado
  verificarMQTT();
}

bool consultarMeteo() {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("Wi-Fi desconectado");
    return false;
  }

  WiFiClientSecure client;

  // Apenas para prototipo
  client.setInsecure();

  HTTPClient http;

  http.setTimeout(10000);
  http.useHTTP10(true);

  if (!http.begin(client, url)) {
    return false;
  }

  // Instante de inicio da consulta
  // (tsConsulta = 0 se ainda nao houver NTP)
  uint32_t tsConsulta = obterUnix();
  uint32_t msConsulta = millis();

  int status = http.GET();

  Serial.printf("HTTP: %d\n", status);

  if (status != 200) {
    http.end();
    return false;
  }

  JsonDocument doc;

  DeserializationError erro =
    deserializeJson(doc, http.getStream());

  http.end();

  if (erro) {
    Serial.printf(
      "Erro JSON: %s\n",
      erro.c_str()
    );

    return false;
  }

  JsonVariant tempJson =
    doc["current"]["temperature_2m"];

  JsonVariant umidJson =
    doc["current"]["relative_humidity_2m"];

  if (!tempJson.is<float>() &&
      !tempJson.is<int>()) {
    return false;
  }

  if (!umidJson.is<float>() &&
      !umidJson.is<int>()) {
    return false;
  }

  // Com timeformat=unixtime, a API ja envia
  // o horario como timestamp Unix (UTC)
  uint32_t tsDados =
    doc["current"]["time"] | 0UL;

  if (tsDados == 0) {
    Serial.println("Timestamp meteorologico invalido");
    return false;
  }

  const float temperatura = tempJson.as<float>();
  const float umidadeRelativa = umidJson.as<float>();
  if (!std::isfinite(temperatura) || temperatura <= -237.3f ||
      !std::isfinite(umidadeRelativa) || umidadeRelativa < 0.0f || umidadeRelativa > 100.0f) {
    Serial.println("Temperatura ou umidade meteorologica invalida");
    return false;
  }

  // Atualiza somente com resposta valida
  estacao.ts = tsDados;
  estacao.tsConsulta = tsConsulta;
  estacao.msConsulta = msConsulta;

  estacao.temperatura = temperatura;
  estacao.umidadeRelativa = umidadeRelativa;
  estacao.disponivel = true;

  Serial.println("\n--- Open-Meteo ---");

  Serial.printf(
    "Timestamp consulta: %lu\n",
    (unsigned long)estacao.tsConsulta
  );

  Serial.printf(
    "Timestamp dados API: %lu\n",
    (unsigned long)estacao.ts
  );

  Serial.printf(
    "Temperatura: %.1f C\n",
    estacao.temperatura
  );

  Serial.printf(
    "Umidade relativa: %.1f %%\n",
    estacao.umidadeRelativa
  );

  return true;
}

bool obterUltimaLeituraEstacao(float& temperatura, float& umidadeRelativa, uint32_t& idadeMs) {
  if (!estacao.disponivel) {
    return false;
  }

  temperatura = estacao.temperatura;
  umidadeRelativa = estacao.umidadeRelativa;
  idadeMs = millis() - estacao.msConsulta;
  return true;
}

void enfileirar(uint32_t ms, const LeituraSensor& solo, const LeituraSensor& chuva,
                const AvaliacaoFuzzy& fuzzy) {
  // Fila cheia: descarta a leitura mais antiga
  if (filaTamanho == FILA_MAX) {
    filaInicio = (filaInicio + 1) % FILA_MAX;
    filaTamanho--;

    Serial.println("Fila cheia: leitura mais antiga descartada");
  }

  int fim = (filaInicio + filaTamanho) % FILA_MAX;

  fila[fim].ms = ms;
  fila[fim].solo = solo;
  fila[fim].chuva = chuva;
  fila[fim].estacao = estacao;
  fila[fim].fuzzy = fuzzy;

  filaTamanho++;

  Serial.printf(
    "Leituras na fila: %d/%d\n",
    filaTamanho,
    FILA_MAX
  );
}

// Envia as leituras na ordem em que foram feitas.
// Para no primeiro erro e tenta de novo no proximo loop.

void enviarFila() {
  int enviados = 0;

  while (filaTamanho > 0 &&
         enviados < ENVIOS_POR_LOOP &&
         mqtt.connected()) {

    if (!publicarMQTT(fila[filaInicio])) {
      break;
    }

    filaInicio = (filaInicio + 1) % FILA_MAX;
    filaTamanho--;
    enviados++;

    // Processa o MQTT entre envios seguidos
    mqtt.loop();
  }
}
