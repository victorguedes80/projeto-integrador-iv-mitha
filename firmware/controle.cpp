#include "controle.h"

#include <Arduino.h>
#include <Ticker.h>
#include <driver/gpio.h>
#include "controlador_fuzzy.h"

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
// Uma leitura por minuto, com espaço para as amostras antes e depois do alvo.
constexpr int TOTAL_AMOSTRAS = JANELA_MINUTOS + 2;

struct AmostraSolo {
  uint32_t ms;
  float umidade;
};

AmostraSolo historico[TOTAL_AMOSTRAS];
int proximaAmostra = 0;
int amostrasValidas = 0;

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
  float tendencia;
  if (calcularTendencia(atual, tendencia)) {
    const DecisaoFuzzy decisao = calcularFuzzy(umidade, tendencia);
    Serial.printf(
      "Fuzzy | Solo: %.1f %% | Tendencia: %.4f p.p./min | Centroide: %.3f min | Sugestao: %d min\n",
      umidade, tendencia, decisao.centroide, decisao.minutos
    );
  }

  historico[proximaAmostra] = atual;
  proximaAmostra = (proximaAmostra + 1) % TOTAL_AMOSTRAS;
  if (amostrasValidas < TOTAL_AMOSTRAS) {
    ++amostrasValidas;
  }
}
