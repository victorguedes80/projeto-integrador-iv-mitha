/// Formatação de números e datas em português, sem depender do pacote intl.
library;

const _diasSemana = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];

String _doisDigitos(int n) => n.toString().padLeft(2, '0');

/// 21.4 → "21,4" (casas = 1); 32.0 → "32".
String numero(num? v, {int casas = 1}) {
  if (v == null) return '--';
  final s = v.toStringAsFixed(casas);
  final zeros = '0' * casas;
  final limpo = casas > 0 && s.endsWith('.$zeros') ? s.substring(0, s.length - casas - 1) : s;
  return limpo.replaceAll('.', ',');
}

String hora(DateTime t) {
  final l = t.toLocal();
  return '${_doisDigitos(l.hour)}:${_doisDigitos(l.minute)}';
}

String diaMes(DateTime t) {
  final l = t.toLocal();
  return '${_doisDigitos(l.day)}/${_doisDigitos(l.month)}';
}

String diaSemana(DateTime t) => _diasSemana[t.toLocal().weekday - 1];

bool _mesmoDia(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "Hoje", "Ontem" ou "dd/mm".
String rotuloDia(DateTime t, {DateTime? agora}) {
  final l = t.toLocal();
  final hoje = (agora ?? DateTime.now()).toLocal();
  if (_mesmoDia(l, hoje)) return 'Hoje';
  if (_mesmoDia(l, hoje.subtract(const Duration(days: 1)))) return 'Ontem';
  return diaMes(l);
}

/// "Hoje · 06:24", "Ontem · 14:00", "27/11 · 09:10".
String quando(DateTime t, {DateTime? agora}) => '${rotuloDia(t, agora: agora)} · ${hora(t)}';

/// "agora", "há 3 min", "há 2 h", "há 5 dias".
String haQuanto(DateTime t, {DateTime? agora}) {
  final d = (agora ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'agora';
  if (d.inMinutes < 60) return 'há ${d.inMinutes} min';
  if (d.inHours < 24) return 'há ${d.inHours} h';
  return 'há ${d.inDays} dias';
}

/// 1110 ms → "1,1 s".
String segundos(int? ms) => ms == null ? '--' : '${numero(ms / 1000)} s';

/// Classe do DPV pelas mesmas faixas do fuzzy (baixo ~0,45 · médio ~1,07 · alto ~2,24 kPa).
String classeDpv(double? kpa) {
  if (kpa == null) return '';
  if (kpa < 0.76) return 'baixo';
  if (kpa < 1.65) return 'médio';
  return 'alto';
}
