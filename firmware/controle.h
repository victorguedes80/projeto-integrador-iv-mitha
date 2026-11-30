#pragma once

#include <stdint.h>

void iniciarControle();
void ligarBomba(unsigned long duracaoMs);
void verificarBomba();

void avaliarIrrigacao(uint32_t ms, float umidade);
