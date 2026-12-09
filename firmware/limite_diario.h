#pragma once

#include <cmath>
#include <stdint.h>
#include "calibracao_bomba.h"

namespace limiteDiario {
constexpr uint32_t TETO_UL = 60000;  // padrão de fábrica
constexpr uint32_t TETO_PADRAO_ML = TETO_UL / 1000;
constexpr uint32_t SEGUNDOS_DIA = 86400;
constexpr uint32_t DESLOCAMENTO_FORTALEZA = 3 * 3600;

struct Consumo {
  uint32_t dia;
  uint32_t volumeUl;
};

enum class Estado { Permitido, SemSaldo, SemHora, ForaDaCurva, Virada };

inline Estado calcularReserva(uint32_t unixUtc, unsigned long duracaoMs,
                              Consumo anterior, Consumo& reserva, uint32_t tetoMl = TETO_PADRAO_ML) {
  if (unixUtc < DESLOCAMENTO_FORTALEZA) {
    return Estado::SemHora;
  }
  const uint32_t local = unixUtc - DESLOCAMENTO_FORTALEZA;
  const uint32_t dia = local / SEGUNDOS_DIA;
  if (dia < anterior.dia) {
    return Estado::SemHora;  // Um ajuste para trás não reabre um saldo anterior.
  }
  const double volumeMl = calibracaoBomba::estimarVolumeMl(duracaoMs);
  if (!std::isfinite(volumeMl) || duracaoMs == 0) {
    return Estado::ForaDaCurva;
  }
  const uint32_t usado = dia == anterior.dia ? anterior.volumeUl : 0;
  const uint32_t pulso = static_cast<uint32_t>(std::ceil(volumeMl * 1000));
  const uint64_t total = static_cast<uint64_t>(usado) + pulso;
  if (total > UINT32_MAX || (tetoMl != 0 && total > static_cast<uint64_t>(tetoMl) * 1000)) {
    return Estado::SemSaldo;
  }
  // O relógio informa segundos inteiros. Só admitir pulsos que cabem hoje.
  if (duracaoMs > (SEGUNDOS_DIA - 1 - local % SEGUNDOS_DIA) * 1000UL) {
    return Estado::Virada;
  }
  reserva = {dia, usado + pulso};
  return Estado::Permitido;
}
}  // namespace limiteDiario
