#pragma once

#include <stdint.h>

struct LeituraSensor;
struct AvaliacaoFuzzy;

void iniciarServidor();
void atualizarServidor();
bool wifiConectado();
bool consultarMeteo();
bool obterUltimaLeituraEstacao(float& temperatura, float& umidadeRelativa, uint32_t& idadeMs);
void enfileirar(uint32_t ms, const LeituraSensor& solo, const LeituraSensor& chuva,
                const AvaliacaoFuzzy& fuzzy);
void enviarFila();
