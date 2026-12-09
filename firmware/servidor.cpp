#include "servidor.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <PubSubClient.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <atomic>
#include <cmath>
#include <cstring>
#include <esp_eap_client.h>
#include <esp_wifi.h>
#include "controle.h"
#include "eduroam_ca.h"
#include "relogio.h"
#include "secrets.h"
#include "sensores.h"

namespace {
constexpr char SSID_EDUROAM[] = "eduroam";
constexpr char DOMINIO_EDUROAM[] = "eduroam.ufc.br";

// Broker HiveMQ na Azure (TLS)
const char* MQTT_HOST = MQTT_HOST_S;
const int MQTT_PORT = 8883;
const char* MQTT_USER = MQTT_USER_S;
const char* MQTT_PASS = MQTT_PASS_S;

const char* MQTT_CLIENT_ID = "esp32-irrigacao-01";
constexpr char MQTT_TOPIC[] = "irrigacao/esp32-01/dados";
// Comandos do app (via backend):
//   {"pausa_ate": <Unix>, "limite_diario_ml": <mL ou null>}  retido; 0 retoma o controle automatico.
//   {"irrigar_ml": <mL>, "emitido": <Unix>}  nao retido; irrigacao manual na hora.
constexpr char MQTT_TOPIC_COMANDO[] = "irrigacao/esp32-01/comando";
// Pedido de irrigacao manual vale por este tempo depois de emitido pelo servidor.
constexpr uint32_t IRRIGAR_VALIDADE_S = 120;
constexpr uint16_t BUFFER_JSON = 896;
constexpr uint16_t BUFFER_MQTT = BUFFER_JSON + MQTT_MAX_HEADER_SIZE + 2 + sizeof(MQTT_TOPIC) - 1;

WiFiClientSecure mqttWifi;
PubSubClient mqtt(mqttWifi);

const unsigned long MQTT_RETRY = 5UL * 1000;
constexpr int COLETAS_POR_RECONEXAO_WIFI = 4;
constexpr int TENTATIVAS_POR_REDE = 3;
constexpr int MAX_RECUSAS_WIFI = 2;
constexpr unsigned long TIMEOUT_WIFI_MS = 15000;
constexpr unsigned long TIMEOUT_DESCONEXAO_WIFI_MS = 2000;

enum class RedeWifi { Nenhuma, Eduroam, Reserva };
enum class EstadoTentativaWifi { Ociosa, Conectando, Cancelando, Reiniciando };
enum class EventoDesconexaoWifi { Nenhum, RepeticaoDoCore, Encerramento, Falha };

unsigned long ultimaTentativaMQTT = 0;
bool primeiraTentativaMQTT = true;
bool interfaceWifiIniciada = false;
bool wifiEstavaConectado = false;
int coletasSemWifi = 0;
RedeWifi redeEmTentativa = RedeWifi::Nenhuma;
RedeWifi redeConfigurada = RedeWifi::Nenhuma;
int tentativasWifi = 0;
int recusasWifi = 0;
unsigned long inicioTentativaWifi = 0;
unsigned long inicioCancelamentoWifi = 0;
EstadoTentativaWifi estadoTentativaWifi = EstadoTentativaWifi::Ociosa;
std::atomic<EventoDesconexaoWifi> eventoDesconexaoWifi{EventoDesconexaoWifi::Nenhum};

#if defined(EDUROAM_IDENTITY) && defined(EDUROAM_PASSWORD)
constexpr char IDENTIDADE_EDUROAM[] = EDUROAM_IDENTITY;
constexpr char SENHA_EDUROAM[] = EDUROAM_PASSWORD;
constexpr bool TEM_EDUROAM = IDENTIDADE_EDUROAM[0] != '\0' && SENHA_EDUROAM[0] != '\0';
#else
constexpr bool TEM_EDUROAM = false;
#endif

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

bool configurarEduroam() {
#if defined(EDUROAM_IDENTITY) && defined(EDUROAM_PASSWORD)
  if (TEM_EDUROAM) {
    const auto* identidadeEap = reinterpret_cast<const uint8_t*>(IDENTIDADE_EDUROAM);
    const auto* senhaEap = reinterpret_cast<const uint8_t*>(SENHA_EDUROAM);
    wifi_config_t config{};
    memcpy(config.sta.ssid, SSID_EDUROAM, sizeof(SSID_EDUROAM));
    config.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
    config.sta.threshold.rssi = -127;
    config.sta.threshold.authmode = WIFI_AUTH_WPA2_ENTERPRISE;
    config.sta.pmf_cfg.capable = true;

    const auto verificar = [](const char* etapa, esp_err_t erro) {
      if (erro != ESP_OK) {
        Serial.printf("Eduroam: falha em %s (%s)\n", etapa, esp_err_to_name(erro));
      }
      return erro == ESP_OK;
    };

    // O SDK do Arduino-ESP32 4.0.0 negocia a fase 2 do PEAP com o servidor.
    if (!verificar("configurar a rede", esp_wifi_set_config(WIFI_IF_STA, &config)) ||
        !verificar("selecionar PEAP", esp_eap_client_set_eap_methods(ESP_EAP_TYPE_PEAP)) ||
        !verificar("carregar o certificado CA", esp_eap_client_set_ca_cert(
          reinterpret_cast<const uint8_t*>(CA_EDUROAM_PEM), sizeof(CA_EDUROAM_PEM))) ||
        !verificar("configurar o dominio", esp_eap_client_set_domain_name(DOMINIO_EDUROAM)) ||
        !verificar("configurar a identidade EAP", esp_eap_client_set_identity(identidadeEap, sizeof(IDENTIDADE_EDUROAM) - 1)) ||
        !verificar("configurar o usuario", esp_eap_client_set_username(identidadeEap, sizeof(IDENTIDADE_EDUROAM) - 1)) ||
        !verificar("configurar a senha", esp_eap_client_set_password(senhaEap, sizeof(SENHA_EDUROAM) - 1)) ||
        !verificar("ativar WPA2-Enterprise", esp_wifi_sta_enterprise_enable())) {
      return false;
    }

    return true;
  }
#endif

  return false;
}

bool iniciarInterfaceWifi() {
  if (!WiFi.STA.begin()) {
    Serial.println("Falha ao iniciar Wi-Fi");
    return false;
  }
  // O firmware agenda a reconexão conforme o número de coletas.
  WiFi.setAutoReconnect(false);
#if SOC_WIFI_SUPPORT_5G
  if (!WiFi.setBandMode(WIFI_BAND_MODE_2G_ONLY)) {
    Serial.println("Falha ao selecionar Wi-Fi de 2,4 GHz");
    return false;
  }
#endif
  return WiFi.STA.config();
}

bool temRedeReserva() {
  return WIFI_SSID[0] != '\0' && strcmp(WIFI_SSID, SSID_EDUROAM) != 0;
}

void iniciarCicloWifi() {
  coletasSemWifi = 0;
  tentativasWifi = 0;
  recusasWifi = 0;
  redeEmTentativa = TEM_EDUROAM ? RedeWifi::Eduroam
                               : (temRedeReserva() ? RedeWifi::Reserva : RedeWifi::Nenhuma);
  if (redeEmTentativa == RedeWifi::Nenhuma) {
    Serial.println("Nenhuma rede Wi-Fi configurada em secrets.h");
  }
}

bool prepararRedeWifi(RedeWifi rede) {
  if (redeConfigurada == rede) {
    return true;
  }
  redeConfigurada = RedeWifi::Nenhuma;
  if (rede == RedeWifi::Eduroam) {
    if (!configurarEduroam()) {
      return false;
    }
  } else {
    const esp_err_t erro = esp_wifi_sta_enterprise_disable();
    if (erro != ESP_OK) {
      Serial.printf("Falha ao desativar WPA2-Enterprise (%s)\n", esp_err_to_name(erro));
      return false;
    }
    if (!WiFi.STA.connect(WIFI_SSID, WIFI_PASS, 0, nullptr, false)) {
      return false;
    }
  }
  redeConfigurada = rede;
  return true;
}

void cancelarTentativaWifi() {
  inicioCancelamentoWifi = millis();
  estadoTentativaWifi = EstadoTentativaWifi::Cancelando;
  WiFi.STA.disconnect();
}

void reiniciarInterfaceWifi() {
  estadoTentativaWifi = EstadoTentativaWifi::Reiniciando;
  inicioCancelamentoWifi = millis();
  Serial.println("Wi-Fi: reiniciando interface antes de tentar novamente");
  if (WiFi.STA.end()) {
    interfaceWifiIniciada = false;
    redeConfigurada = RedeWifi::Nenhuma;
    estadoTentativaWifi = EstadoTentativaWifi::Ociosa;
  }
}

void acompanharCancelamentoWifi() {
  const auto evento = eventoDesconexaoWifi.exchange(EventoDesconexaoWifi::Nenhum);
  if (evento == EventoDesconexaoWifi::Encerramento || evento == EventoDesconexaoWifi::Falha) {
    estadoTentativaWifi = EstadoTentativaWifi::Ociosa;
    return;
  }
  if (evento != EventoDesconexaoWifi::RepeticaoDoCore &&
      millis() - inicioCancelamentoWifi < TIMEOUT_DESCONEXAO_WIFI_MS) {
    return;
  }

  reiniciarInterfaceWifi();
}

void avancarCicloWifi() {
  if (estadoTentativaWifi == EstadoTentativaWifi::Conectando) {
    const auto evento = eventoDesconexaoWifi.exchange(EventoDesconexaoWifi::Nenhum);
    if (evento == EventoDesconexaoWifi::Falha) {
      estadoTentativaWifi = EstadoTentativaWifi::Ociosa;
    } else if (millis() - inicioTentativaWifi >= TIMEOUT_WIFI_MS) {
      cancelarTentativaWifi();
    }
    return;
  }

  if (tentativasWifi >= TENTATIVAS_POR_REDE || recusasWifi >= MAX_RECUSAS_WIFI) {
    if (redeEmTentativa == RedeWifi::Eduroam && temRedeReserva()) {
      redeEmTentativa = RedeWifi::Reserva;
      tentativasWifi = 0;
      recusasWifi = 0;
    } else {
      redeEmTentativa = RedeWifi::Nenhuma;
      coletasSemWifi = 0;
      Serial.println("Ciclo Wi-Fi esgotado; aguardando quatro novas coletas");
      return;
    }
  }

  const char* rede = redeEmTentativa == RedeWifi::Eduroam ? SSID_EDUROAM : WIFI_SSID;
  if (!interfaceWifiIniciada) {
    interfaceWifiIniciada = iniciarInterfaceWifi();
  }
  eventoDesconexaoWifi.store(EventoDesconexaoWifi::Nenhum);
  const esp_err_t erro = interfaceWifiIniciada && prepararRedeWifi(redeEmTentativa)
                        ? esp_wifi_connect()
                        : ESP_FAIL;
  if (erro != ESP_OK) {
    ++recusasWifi;
    Serial.printf("Wi-Fi %s: solicitacao de conexao recusada (%s, %d/%d)\n",
                  rede, esp_err_to_name(erro), recusasWifi, MAX_RECUSAS_WIFI);
    reiniciarInterfaceWifi();
    return;
  }

  recusasWifi = 0;
  ++tentativasWifi;
  inicioTentativaWifi = millis();
  estadoTentativaWifi = EstadoTentativaWifi::Conectando;
  Serial.printf("Wi-Fi %s: tentativa %d/%d\n", rede, tentativasWifi, TENTATIVAS_POR_REDE);
}

void registrarEventoWifi() {
  WiFi.onEvent([](arduino_event_id_t, arduino_event_info_t info) {
    const auto motivo = static_cast<wifi_err_reason_t>(info.wifi_sta_disconnected.reason);
    Serial.printf("Wi-Fi desconectado (%u, %s)\n",
                  static_cast<unsigned>(motivo), WiFi.disconnectReasonName(motivo));
    // O Arduino-ESP32 4.0.0 repete a primeira falha internamente.
    static bool primeiraFalha = true;
    if (primeiraFalha && motivo != WIFI_REASON_ASSOC_LEAVE) {
      primeiraFalha = false;
      eventoDesconexaoWifi.store(EventoDesconexaoWifi::RepeticaoDoCore);
      return;
    }
    // O encerramento da tentativa anterior não representa falha da atual.
    const bool encerramento = motivo == WIFI_REASON_ASSOC_LEAVE || motivo == WIFI_REASON_STA_LEAVING;
    eventoDesconexaoWifi.store(encerramento ? EventoDesconexaoWifi::Encerramento
                                           : EventoDesconexaoWifi::Falha);
  }, ARDUINO_EVENT_WIFI_STA_DISCONNECTED);
}

void verificarMQTT() {
  if (!wifiConectado()) {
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
    // O broker entrega logo o ultimo comando retido (pausa em vigor ou nao).
    if (!mqtt.subscribe(MQTT_TOPIC_COMANDO, 1)) {
      Serial.println("Falha ao assinar o topico de comandos");
    }
  } else {
    Serial.printf(
      "Falha MQTT, estado: %d\n",
      mqtt.state()
    );
  }
}

// Chamado dentro de mqtt.loop(), na tarefa do loop.
void aoReceberMQTT(char* topico, uint8_t* payload, unsigned int tamanho) {
  if (strcmp(topico, MQTT_TOPIC_COMANDO) != 0) {
    return;
  }
  if (tamanho == 0) {
    return;  // retido apagado no broker
  }
  JsonDocument doc;
  if (deserializeJson(doc, payload, tamanho)) {
    Serial.println("Comando MQTT invalido (JSON)");
    return;
  }
  JsonVariant irrigar = doc["irrigar_ml"];
  if (irrigar.is<float>()) {
    // Um pedido atrasado (rede lenta, reconexao) nao deve regar fora de hora.
    const uint32_t emitido = doc["emitido"] | 0u;
    const uint32_t agora = obterUnix();
    if (emitido == 0 || agora == 0 || agora > emitido + IRRIGAR_VALIDADE_S || emitido > agora + IRRIGAR_VALIDADE_S) {
      Serial.println("Irrigacao pelo app ignorada: pedido expirado ou sem hora valida");
      return;
    }
    irrigarManual(irrigar.as<float>());
    return;
  }
  // Mensagens antigas de pausa preservam o limite configurado.
  if (doc["limite_diario_ml"].is<JsonVariant>()) {
    JsonVariant limite = doc["limite_diario_ml"];
    if (limite.isNull()) {
      definirLimiteDiario(0);
    } else if (limite.is<uint32_t>() && limite.as<uint32_t>() > 0) {
      definirLimiteDiario(limite.as<uint32_t>());
    }
  }
  JsonVariant pausa = doc["pausa_ate"];
  if (pausa.is<uint32_t>()) {
    definirPausa(pausa.as<uint32_t>());
  }
}

const char* nomeEstadoIrrigacao(EstadoIrrigacao estado) {
  switch (estado) {
    case EstadoIrrigacao::NaoAvaliada: return "nao_avaliada";
    case EstadoIrrigacao::SemPulso: return "sem_pulso";
    case EstadoIrrigacao::Iniciada: return "iniciada";
    case EstadoIrrigacao::Ignorada: return "ignorada";
    case EstadoIrrigacao::FalhaTimer: return "falha_timer";
    case EstadoIrrigacao::Pausada: return "pausada";
    case EstadoIrrigacao::BloqueioDiario: return "bloqueio_diario";
    case EstadoIrrigacao::EsperaInicial: return "espera_inicial";
    case EstadoIrrigacao::EsperaPosPulso: return "espera_pos_pulso";
    case EstadoIrrigacao::Chuva: return "chuva";
  }
  return "desconhecido";
}

void adicionarFuzzy(JsonDocument& doc, const AvaliacaoFuzzy& avaliacao) {
  if (avaliacao.estado == EstadoIrrigacao::NaoAvaliada) {
    doc["fuzzy"] = nullptr;
    return;
  }

  JsonObject fuzzy = doc["fuzzy"].to<JsonObject>();
  fuzzy["controlador"] = avaliacao.baseline ? "baseline" : "fuzzy_dpv";
  if (avaliacao.baseline) {
    fuzzy["umidade_projetada_pct"] = nullptr;
    fuzzy["dpv_kpa"] = nullptr;
    fuzzy["dose_solicitada_ml"] = nullptr;
    fuzzy["centroide"] = nullptr;
    fuzzy["intensidade"] = nullptr;
  } else {
    fuzzy["umidade_projetada_pct"] = avaliacao.umidadeProjetada;
    fuzzy["dpv_kpa"] = avaliacao.dpvKpa;
    fuzzy["dose_solicitada_ml"] = avaliacao.doseSolicitadaMl;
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
  // Mediana em mV usada na calibracao: permite recalcular a umidade
  // se a curva de calibracao_solo.h for refeita
  doc["solo"]["mv"] = r.solo.mv;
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

  // Bloqueios em vigor na coleta (o backend confirma a pausa pedida pelo app)
  doc["controle"]["pausa_ate"] = r.fuzzy.pausaAte;
  doc["controle"]["bloqueio_chuva"] = r.fuzzy.bloqueioChuva;

  // Irrigacao manual pedida pelo app desde a leitura anterior
  if (r.fuzzy.manual.ts != 0) {
    JsonObject manual = doc["manual"].to<JsonObject>();
    manual["ts"] = r.fuzzy.manual.ts;
    manual["dose_ml"] = roundf(r.fuzzy.manual.doseMl * 10.0f) / 10.0f;
    manual["duracao_ms"] = r.fuzzy.manual.duracaoMs;
    manual["estado"] = r.fuzzy.manual.estado;
  }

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
  mqtt.setCallback(aoReceberMQTT);
  mqtt.setSocketTimeout(10);       // TLS precisa de mais tempo

  registrarEventoWifi();
  iniciarCicloWifi();
}

bool wifiConectado() {
  return estadoTentativaWifi != EstadoTentativaWifi::Cancelando &&
         estadoTentativaWifi != EstadoTentativaWifi::Reiniciando &&
         WiFi.status() == WL_CONNECTED && WiFi.STA.hasIP();
}

void atualizarServidor() {
  if (estadoTentativaWifi == EstadoTentativaWifi::Cancelando) {
    acompanharCancelamentoWifi();
    return;
  }
  if (estadoTentativaWifi == EstadoTentativaWifi::Reiniciando) {
    if (millis() - inicioCancelamentoWifi >= TIMEOUT_DESCONEXAO_WIFI_MS) {
      reiniciarInterfaceWifi();
    }
    return;
  }
  if (wifiConectado()) {
    if (!wifiEstavaConectado) {
      Serial.printf("Wi-Fi conectado: %s\n", WiFi.SSID().c_str());
      wifiEstavaConectado = true;
      redeEmTentativa = RedeWifi::Nenhuma;
      estadoTentativaWifi = EstadoTentativaWifi::Ociosa;
    }
    coletasSemWifi = 0;
    iniciarNTP();
    verificarMQTT();
    return;
  }

  if (wifiEstavaConectado) {
    wifiEstavaConectado = false;
    mqttWifi.stop();
    primeiraTentativaMQTT = true;
    // Uma perda de IP também conta como queda, mesmo se o rádio ainda estiver associado.
    if (WiFi.STA.connected()) {
      eventoDesconexaoWifi.store(EventoDesconexaoWifi::Nenhum);
      cancelarTentativaWifi();
      return;
    }
  }
  if (redeEmTentativa == RedeWifi::Nenhuma && coletasSemWifi >= COLETAS_POR_RECONEXAO_WIFI) {
    Serial.printf("Tentando reconectar Wi-Fi apos %d coletas offline\n", COLETAS_POR_RECONEXAO_WIFI);
    iniciarCicloWifi();
  }
  if (redeEmTentativa != RedeWifi::Nenhuma) {
    avancarCicloWifi();
  }
}

bool consultarMeteo() {
  if (!wifiConectado()) {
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
  if (!wifiConectado()) {
    ++coletasSemWifi;
  }

  Serial.printf(
    "Leituras na fila: %d/%d\n",
    filaTamanho,
    FILA_MAX
  );
}

// Envia as leituras na ordem em que foram feitas.
// Para no primeiro erro e tenta de novo no proximo loop.

void enviarFila() {
  if (!wifiConectado()) {
    return;
  }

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
