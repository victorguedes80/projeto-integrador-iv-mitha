#include "controle.h"

#include <Arduino.h>
#include <Ticker.h>
#include <driver/gpio.h>
#include <cmath>
#include "controlador_fuzzy.h"
#include "servidor.h"

namespace {
// Bomba: GPIO 23 -> IN do modulo rele
#define BOMBA_PIN 23

// Define a polaridade do rele. Use false para um modulo ativo em LOW.
const bool BOMBA_ATIVA_EM_HIGH = true;

// Tempo maximo que a bomba pode ficar ligada de uma vez
// (seguranca: evita alagar o vaso se algo travar)
const unsigned long BOMBA_MAX_MS = 10UL * 1000;

// Timer independente do loop: desliga a bomba no tempo certo
// mesmo se o loop estiver ocupado (consulta HTTP, conexao MQTT)
Ticker timerBomba;

bool bombaLigada = false;
unsigned long bombaInicio = 0;
unsigned long bombaDuracao = 0;

// Escreve no pino respeitando o nivel de acionamento do modulo
void escreverBomba(bool ligar) {
  digitalWrite(BOMBA_PIN, (ligar == BOMBA_ATIVA_EM_HIGH) ? HIGH : LOW);
}

void desligarBomba() {
  timerBomba.detach();
  escreverBomba(false);

  if (bombaLigada) {
    Serial.printf(
      "Bomba DESLIGADA (ficou %lu ms ligada)\n",
      millis() - bombaInicio
    );
  }

  bombaLigada = false;
}

constexpr uint32_t JANELA_MINUTOS = 20;
constexpr uint32_t JANELA_MS = JANELA_MINUTOS * 60UL * 1000;
constexpr uint32_t INTERVALO_FUZZY_MIN = 10;
constexpr uint32_t INTERVALO_FUZZY_MS = INTERVALO_FUZZY_MIN * 60UL * 1000;
constexpr uint32_t PROJECAO_MIN = 10;
constexpr double VOLUME_CALIBRACAO_ML = 55.0;
constexpr unsigned long PULSO_CALIBRACAO_MS = 3000;
// 86 L na linha de 105 m², na mesma lâmina para a parcela de 400 cm² (0,04 m²).
constexpr double DOSE_MAXIMA_ML = 86.0 * (0.04 / 105.0) * 1000.0;
constexpr double MS_POR_ML = PULSO_CALIBRACAO_MS / VOLUME_CALIBRACAO_ML;
static_assert(DOSE_MAXIMA_ML * MS_POR_ML <= BOMBA_MAX_MS,
              "A dose maxima deve caber no limite de tempo da bomba");

// Uma leitura por minuto, com espaço para as amostras antes e depois do alvo.
constexpr int TOTAL_AMOSTRAS = JANELA_MINUTOS + 2;

struct AmostraSolo {
  uint32_t ms;
  float umidade;
};

AmostraSolo historico[TOTAL_AMOSTRAS];
int proximaAmostra = 0;
int amostrasValidas = 0;
uint32_t ultimaAvaliacao = 0;
bool jaAvaliou = false;

bool calcularTendencia(const AmostraSolo& atual, float& tendencia) {
  AmostraSolo maisRecente = atual;
  for (int i = 1; i <= amostrasValidas; ++i) {
    const AmostraSolo& anterior =
      historico[(proximaAmostra + TOTAL_AMOSTRAS - i) % TOTAL_AMOSTRAS];
    const uint32_t idade = atual.ms - anterior.ms;
    if (idade >= JANELA_MS) {
      // Interpola no instante exato, mesmo com atrasos no loop ou sem NTP.
      const uint32_t intervalo = maisRecente.ms - anterior.ms;
      const float fracao = static_cast<float>(idade - JANELA_MS) / intervalo;
      const float umidadeAnterior =
        anterior.umidade + fracao * (maisRecente.umidade - anterior.umidade);
      tendencia = (atual.umidade - umidadeAnterior) / JANELA_MINUTOS;
      return true;
    }
    maisRecente = anterior;
  }
  return false;
}

void indicarIrrigacao(float umidade, float tendencia) {
  float temperatura;
  float umidadeAr;
  uint32_t idadeEstacaoMs;
  if (!obterUltimaLeituraEstacao(temperatura, umidadeAr, idadeEstacaoMs)) {
    Serial.println("Fuzzy DPV | Sem amostra da estacao | NAO ACIONAR");
    return;
  }

  const double projetada = umidade + static_cast<double>(tendencia) * PROJECAO_MIN;
  const double dpv = calcularDpv(temperatura, umidadeAr);
  const DecisaoFuzzy decisao = calcularFuzzyDpv(projetada, dpv);
  const double doseMl = DOSE_MAXIMA_ML * decisao.intensidade;
  const unsigned long duracaoMs = std::lround(doseMl * MS_POR_ML);
  Serial.printf(
    "Fuzzy DPV | Solo: %.1f %% | Projetada: %.2f %% | DPV: %.3f kPa | "
    "Ultima consulta valida ha %lu s | Centroide: %.4f | Intensidade: %.2f %% | "
    "Dose: %.2f mL | Recomendacao: %s (%.3f s)\n",
    umidade, projetada, dpv, static_cast<unsigned long>(idadeEstacaoMs / 1000),
    decisao.centroide, 100.0 * decisao.intensidade, doseMl,
    duracaoMs > 0 ? "ACIONAR" : "NAO ACIONAR", duracaoMs / 1000.0
  );
}

}  // namespace

// Liga a bomba por um tempo limitado a BOMBA_MAX_MS
void ligarBomba(unsigned long duracaoMs) {
  if (duracaoMs == 0) {
    if (!bombaLigada) {
      Serial.println("Bomba DESLIGADA");
    }
    desligarBomba();
    return;
  }

  if (duracaoMs > BOMBA_MAX_MS) {
    duracaoMs = BOMBA_MAX_MS;
  }

  bombaDuracao = duracaoMs;
  bombaInicio = millis();
  bombaLigada = true;
  escreverBomba(true);

  // Desligamento garantido pelo timer
  timerBomba.once_ms(duracaoMs, []() {
    escreverBomba(false);
  });

  Serial.printf("Bomba LIGADA por %lu ms\n", duracaoMs);
}

// Atualiza o estado e o aviso no Monitor Serial
// depois que o timer desligou o pino
void verificarBomba() {
  if (bombaLigada &&
      millis() - bombaInicio >= bombaDuracao) {
    desligarBomba();
  }
}

void iniciarControle() {
  // Carrega o nivel desligado antes de habilitar a saida.
  gpio_set_level(static_cast<gpio_num_t>(BOMBA_PIN), BOMBA_ATIVA_EM_HIGH ? 0 : 1);
  pinMode(BOMBA_PIN, OUTPUT);
}

void avaliarIrrigacao(uint32_t ms, float umidade) {
  const AmostraSolo atual{ms, umidade};
  if (!jaAvaliou || ms - ultimaAvaliacao >= INTERVALO_FUZZY_MS) {
    float tendencia;
    if (calcularTendencia(atual, tendencia)) {
      ultimaAvaliacao = ms;
      jaAvaliou = true;
      indicarIrrigacao(umidade, tendencia);
    }
  }

  historico[proximaAmostra] = atual;
  proximaAmostra = (proximaAmostra + 1) % TOTAL_AMOSTRAS;
  if (amostrasValidas < TOTAL_AMOSTRAS) {
    ++amostrasValidas;
  }
}
