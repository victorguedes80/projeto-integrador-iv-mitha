#include "../../firmware/limite_diario.h"
#include <cassert>

int main() {
  using namespace limiteDiario;
  const uint32_t hoje = DESLOCAMENTO_FORTALEZA + SEGUNDOS_DIA;
  Consumo consumo{};
  assert(calcularReserva(hoje, 1000, consumo, consumo, 14) == Estado::Permitido);
  assert(calcularReserva(hoje, 300, consumo, consumo, 14) == Estado::SemSaldo);
  assert(calcularReserva(hoje, 3000, consumo, consumo, 0) == Estado::Permitido);
  assert(consumo.volumeUl == 65000);
  assert(calcularReserva(hoje, 500, consumo, consumo, 50) == Estado::SemSaldo);
  assert(calcularReserva(hoje, 500, consumo, consumo, 69) == Estado::Permitido);
  assert(calcularReserva(hoje + SEGUNDOS_DIA, 500, consumo, consumo, 4) == Estado::Permitido);
  assert(consumo.volumeUl == 4000);
}
