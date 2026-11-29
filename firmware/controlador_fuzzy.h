#pragma once

struct DecisaoFuzzy {
  float centroide;
  int minutos;
};

// Umidade em %, tendência em pontos percentuais por minuto.
DecisaoFuzzy calcularFuzzy(float umidade, float dh20min);
