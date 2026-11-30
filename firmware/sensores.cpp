#include "sensores.h"

#include <Arduino.h>
#include "relogio.h"

namespace {
#define SOLO_AO 36
#define SOLO_DO 27

#define RAIN_AO 39
#define RAIN_DO 26

// Sensor de umidade do solo
const int SOLO_SECO = 4095;
const int SOLO_MOLHADO = 1600;

// Sensor de chuva
const int CHUVA_SECO = 4095;
const int CHUVA_MOLHADO = 1700;

float calcularUmidadeSolo(int adc) {
  float umidade = 100.0 *
    (SOLO_SECO - adc) /
    (SOLO_SECO - SOLO_MOLHADO);

  return constrain(umidade, 0.0, 100.0);
}

float calcularMolhamento(int adc) {
  float molhamento = 100.0 *
    (CHUVA_SECO - adc) /
    (CHUVA_SECO - CHUVA_MOLHADO);

  return constrain(molhamento, 0.0, 100.0);
}

}  // namespace

void iniciarSensores() {
  pinMode(SOLO_DO, INPUT);
  pinMode(RAIN_DO, INPUT);
  analogReadResolution(12);
}

void lerSensores(LeituraSensor& solo, LeituraSensor& chuva) {
  // Sem NTP, ts = 0: o horario sera
  // reconstruido antes do envio
  uint32_t ts = obterUnix();

  // Solo
  solo.ts = ts;
  solo.adc = analogRead(SOLO_AO);
  solo.digital = digitalRead(SOLO_DO);

  solo.percentual =
    calcularUmidadeSolo(solo.adc);

  // Chuva
  chuva.ts = ts;
  chuva.adc = analogRead(RAIN_AO);
  chuva.digital = digitalRead(RAIN_DO);

  chuva.percentual =
    calcularMolhamento(chuva.adc);

  Serial.println("\n--- Sensores locais ---");

  Serial.printf(
    "Solo | TS: %lu | AO: %d | DO: %d | Umidade estimada: %.1f %%\n",
    (unsigned long)solo.ts,
    solo.adc,
    solo.digital,
    solo.percentual
  );

  Serial.printf(
    "Chuva | TS: %lu | AO: %d | DO: %d | Molhamento: %.1f %%\n",
    (unsigned long)chuva.ts,
    chuva.adc,
    chuva.digital,
    chuva.percentual
  );
}
