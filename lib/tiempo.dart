/// v1.2.5 (3.3): hora en palabras.
///
/// Relativo ("hace 5 min") por defecto; fecha absoluta al expandir.
/// Respeta la zona horaria del dispositivo y el locale.
library;

import 'package:flutter/services.dart';

import 'perfil.dart';

/// 1.49 S-A3 (A3c-05): RegExp compartidos del módulo — antes
/// se construían dentro de las funciones, por fila/mes/ruta.
final _reZonaIso = RegExp(r'(Z|[+-]\d{2}:?\d{2})$', caseSensitive: false);
final _reFechaIso10 = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _reMesIso = RegExp(r'^\d{4}-\d{2}$');

/// "hace 5 min", "hace 2 h", "hace 3 d", o "ahora mismo".
/// Argón P1#4 (auditoría sync 2026-10-29): la diferencia se calcula
/// contra ahoraHabana() y la fecha se pasa por aHabana() si viene
/// en UTC, para no correr el "hace X" cuando el reloj o la zona del
/// teléfono no coinciden con La Habana.
String hace(DateTime? fecha) {
  if (fecha == null) return 'nunca';
  final fHab = fecha.isUtc ? aHabana(fecha) : fecha;
  // 1.39 (Argón M4A-06): la diferencia se calcula sobre
  // INSTANTES, no sobre horas de pared: restar dos
  // wall-clocks salta ±1 h al cruzar un cambio de hora
  // (un «hace 30 min» real se leía «hace 1 h» o negativo
  // en la ventana del fall-back).
  final d = instanteUtcDeHabana(ahoraHabana()).difference(
      fecha.isUtc ? fecha : instanteUtcDeHabana(fecha));
  if (d.isNegative || d.inMinutes < 1) return 'ahora mismo';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  if (d.inHours < 24) return 'hace ${d.inHours} h';
  if (d.inDays < 7) return 'hace ${d.inDays} d';
  return '${fHab.day.toString().padLeft(2, '0')}/'
      '${fHab.month.toString().padLeft(2, '0')}/'
      '${fHab.year}';
}

/// Fecha absoluta completa: "11/10/2026 14:30".
/// Argón P1#4: aHabana() en vez de toLocal() del dispositivo.
String fechaAbsoluta(DateTime? fecha) {
  if (fecha == null) return '—';
  final f = fecha.isUtc ? aHabana(fecha) : fecha;
  return '${f.day.toString().padLeft(2, '0')}/'
      '${f.month.toString().padLeft(2, '0')}/'
      '${f.year} '
      '${f.hour.toString().padLeft(2, '0')}:'
      '${f.minute.toString().padLeft(2, '0')}';
}

/// Parsea un ISO string de forma segura (null si falla).
/// 1.15 (S1.4): sin `.toLocal()`: con offset explícito el parseo ya
/// es el instante correcto; convertir a hora local del dispositivo
/// desplazaba el instante cuando la zona del teléfono no era Habana.
DateTime? parseFecha(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  return DateTime.tryParse(iso);
}

// ---------------------------------------------------------------------------
// Reloj oficial de la APK: hora de La Habana (v1.3.4, estándar de Argón).
//
// REGLA OBLIGATORIA: prohibido `DateTime.now()` crudo en lógica de
// negocio, payloads de ops_queue, filtros de pagos o cierres. Toda
// fecha de negocio nace de `ahoraHabana()` / `isoHabana()` /
// `hoyHabanaIso()`.
//
// Movido desde turno_service.dart para evitar import circular:
// turno_service.dart importa negocio.dart y localdb.dart, así que estos
// no pueden importar turno_service.dart.
// ---------------------------------------------------------------------------

/// Offset de America/Havana respecto a UTC para un instante dado.
///
/// Cuba: UTC-4 en horario de verano (segundo domingo de marzo 02:00 →
/// primer domingo de noviembre 01:00, hora local), UTC-5 el resto.
/// Sin el paquete `timezone` (no está en pubspec y descargarlo rompería
/// el build offline): se calcula por fecha.
Duration offsetHabana(DateTime utc) {
  bool enHorario(DateTime u, int year) {
    // Segundo domingo de marzo, 05:00 UTC (= 00:00 EST, que
    // salta a 01:00 CDT). H-10 (1.20): la regla anterior usaba
    // las 06:00 UTC (patrón de EEUU) y la app marcaba 1 h menos
    // que La Habana real durante esa hora; verificado contra
    // tzdata de America/Havana (lo que usa el servidor). Si
    // Cuba cambia su regla DST, esta función hay que revisarla
    // contra tzdata de nuevo.
    var d = DateTime.utc(year, 3, 8);
    while (d.weekday != DateTime.sunday) {
      d = d.add(const Duration(days: 1));
    }
    final inicio = DateTime.utc(year, 3, d.day, 5);
    // Primer domingo de noviembre, 05:00 UTC (= 01:00 EDT).
    var e = DateTime.utc(year, 11, 1);
    while (e.weekday != DateTime.sunday) {
      e = e.add(const Duration(days: 1));
    }
    final fin = DateTime.utc(year, 11, e.day, 5);
    return !u.isBefore(inicio) && u.isBefore(fin);
  }

  return enHorario(utc, utc.year)
      ? const Duration(hours: -4)
      : const Duration(hours: -5);
}

/// Instante actual expresado en hora de La Habana como wall-clock limpio
/// (isUtc == false).
///
/// v1.3.4 (Argón, veredicto final): ANTES se devolvía utc.add(offset), que
/// conserva isUtc == true con los campos desplazados -4h/-5h. Eso corrompía
/// (a) comparaciones con DateTime.parse() (UTC real) — difference daba -4h;
/// (b) isoHabana(), que podía producir '2026-10-16T10:00:00Z-04:00' (inválido).
/// Reconstruir como DateTime local elimina la bandera UTC falsa.
DateTime ahoraHabana() {
  final utc = DateTime.now().toUtc();
  final desplazado = utc.add(offsetHabana(utc));
  return DateTime(
    desplazado.year,
    desplazado.month,
    desplazado.day,
    desplazado.hour,
    desplazado.minute,
    desplazado.second,
    desplazado.millisecond,
    desplazado.microsecond,
  );
}

/// v1.4.1 (Pieza 6): convierte un instante a wall-clock de La Habana,
/// SOLO para mostrar. Los `created_at` del servidor vienen en UTC; sin
/// esta conversión, una medición de las 8pm en La Habana podía verse
/// con la fecha del día siguiente.
///
/// Blindaje (Argón 6.1): la entrada se normaliza con `toUtc()` antes de
/// aplicar el offset y el resultado se reconstruye sin bandera UTC
/// (mismo patrón que `ahoraHabana()`). No guardar el resultado ni
/// volver a convertirlo: se aplica únicamente al pintar la fecha.
DateTime aHabana(DateTime dt) {
  final u = dt.toUtc();
  final d = u.add(offsetHabana(u));
  return DateTime(
    d.year,
    d.month,
    d.day,
    d.hour,
    d.minute,
    d.second,
    d.millisecond,
    d.microsecond,
  );
}

/// 1.39 (Argón M5-04): parsea un ISO a PARED habanera con UNA
/// sola regla para todo el módulo de turnos. Si el texto trae
/// zona (Z u offset ±HH:MM), el instante se convierte a pared
/// habanera con [aHabana]; si viene ingenuo, sus dígitos YA
/// son pared y se conservan tal cual. El tryParse crudo
/// anterior mezclaba ambos mundos: un ISO con Z se leía en
/// hora del DISPOSITIVO (que puede no ser La Habana) y el
/// mismo dato se pintaba y se juzgaba con relojes distintos.
DateTime? parseParedHabana(String? iso) {
  if (iso == null) return null;
  final s = iso.trim();
  if (s.isEmpty) return null;
  final d = DateTime.tryParse(s);
  if (d == null) return null;
  final conZona = _reZonaIso
      .hasMatch(s.replaceAll(' ', ''));
  return conZona ? aHabana(d) : d;
}

/// Instante REAL actual en UTC (1.22 R-1).
///
/// Para programar alarmas y comparar contra instantes UTC.
/// [ahoraHabana] devuelve un wall-clock (isUtc == false) y su
/// `.toUtc()` reinterpreta los campos como hora LOCAL del
/// dispositivo: si la zona del teléfono no coincide con La
/// Habana, el instante sale corrido y el aviso de las 08:00
/// se programaba «al momento» en vez de a su hora. El
/// `DateTime.now()` crudo queda encapsulado en esta función.
DateTime ahoraUtcReal() => DateTime.now().toUtc();

/// Fecha corta (d/m/aaaa) de un instante, en hora de La Habana.
String fmtFechaHabana(DateTime dt) {
  final h = aHabana(dt);
  return '${h.day}/${h.month}/${h.year}';
}

/// Yunque 3 (K7-6): texto de frescura del espejo del
/// Mostrador. «actualizado a las HH:MM» a secas mentía por
/// omisión: un espejo de hace días se leía como de hoy.
/// Aquí el día se nombra cuando no es hoy («ayer» o la
/// fecha dd/MM), con la misma pauta de horaCorridaHabana
/// del Centro de sync. [ultimo] y [ahora] son instantes;
/// la comparación de día se hace en hora de La Habana.
/// PURO.
/// 1.49 S-A3 (A3c-14): el núcleo de frescura — conversión
/// habanera, HH:MM y clasificación hoy/ayer/fecha — vive una
/// sola vez; [textoFrescuraEspejo] y [textoActCorto] solo
/// aportan sus prefijos. Mismos textos resultantes.
({String hhmm, int caso, String ddmm}) _frescuraHabana(
    DateTime ultimo, DateTime ahora) {
  final h = aHabana(ultimo);
  final hoy = aHabana(ahora);
  String p(int n) => n.toString().padLeft(2, '0');
  final hhmm = '${p(h.hour)}:${p(h.minute)}';
  bool mismoDia(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  final ddmm = '${p(h.day)}/${p(h.month)}';
  if (mismoDia(h, hoy)) return (hhmm: hhmm, caso: 0, ddmm: ddmm);
  final ayer = hoy.subtract(const Duration(days: 1));
  if (mismoDia(h, ayer)) return (hhmm: hhmm, caso: 1, ddmm: ddmm);
  return (hhmm: hhmm, caso: 2, ddmm: ddmm);
}

String textoFrescuraEspejo(DateTime ultimo, DateTime ahora) {
  final f = _frescuraHabana(ultimo, ahora);
  return switch (f.caso) {
    0 => 'actualizado a las ${f.hhmm}',
    1 => 'actualizado ayer a las ${f.hhmm}',
    _ => 'actualizado el ${f.ddmm} a las ${f.hhmm}',
  };
}

/// Campo 1.35 (2026-11-17): la forma CORTA de la misma
/// frescura, para la línea de contexto del Mostrador de
/// la composición aprobada por Jc — la frescura se dice
/// UNA sola vez en la pantalla y en su rincón: «act.
/// HH:MM» hoy, «act. ayer HH:MM», «act. dd/MM HH:MM».
/// Misma pauta de días en hora de La Habana que
/// [textoFrescuraEspejo]. PURO.
String textoActCorto(DateTime ultimo, DateTime ahora) {
  // A3c-14: mismo núcleo _frescuraHabana que textoFrescuraEspejo.
  final f = _frescuraHabana(ultimo, ahora);
  return switch (f.caso) {
    0 => 'act. ${f.hhmm}',
    1 => 'act. ayer ${f.hhmm}',
    _ => 'act. ${f.ddmm} ${f.hhmm}',
  };
}

/// 1.32 (H-B7-3/B567): fecha corta dd/mm/aaaa de un
/// INSTANTE crudo del servidor (timestamptz serializado,
/// p. ej. «2026-11-01T02:00:00+00:00»), pintada en hora de
/// La Habana. Varias etiquetas de Vales cortaban los 10
/// primeros caracteres del texto (`substring(0, 10)`) y
/// pintaban el DÍA UTC: un vale reclamado a las 22:00
/// habaneras (02:00 UTC del día siguiente) salía con la
/// fecha de mañana. Si el texto no parsea como instante,
/// se respeta la fecha plana que traiga, sin inventar.
String fmtFechaDeInstanteServidor(String? crudo) {
  final t = (crudo ?? '').trim();
  if (t.isEmpty) return '';
  final d = DateTime.tryParse(t);
  if (d == null) return t.length >= 10 ? t.substring(0, 10) : t;
  final h = d.isUtc ? aHabana(d) : d;
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(h.day)}/${dos(h.month)}/${h.year}';
}

/// Instante UTC real de una hora de pared habanera (la
/// inversa de [aHabana]).
///
/// Se reinterpretan los campos como UTC y se itera el
/// offset hasta el punto fijo (instante = campos −
/// offset, con el offset vigente EN ese instante). La
/// hora ambigua del fall-back — 00:00–00:59 del primer
/// domingo de noviembre, que ocurre DOS veces: 04:00–
/// 04:59 UTC con −04:00 y 05:00–05:59 UTC con −05:00 —
/// tiene dos puntos fijos: manda la SEGUNDA ocurrencia
/// (hora estándar, −05:00), que es el offset vigente
/// cuando el reloj real ya cruzó el cambio; los sellos
/// de «ahora» nacen de [ahoraHabana] sobre el instante
/// real, así que en esa ventana el instante destino es
/// el de −05:00. (1.39, Argón M4A-06: la versión de una
/// sola re-evaluación devolvía −04:00 en esa ventana y
/// el sello denotaba un instante 1 h en el pasado.)
DateTime instanteUtcDeHabana(DateTime habana) {
  final comoUtc = DateTime.utc(
    habana.year,
    habana.month,
    habana.day,
    habana.hour,
    habana.minute,
    habana.second,
    habana.millisecond,
    habana.microsecond,
  );
  var off = offsetHabana(comoUtc);
  for (var i = 0; i < 3; i++) {
    final candidato = offsetHabana(comoUtc.subtract(off));
    if (candidato == off) break;
    off = candidato;
  }
  const offVerano = Duration(hours: -4);
  const offEstandar = Duration(hours: -5);
  if (off == offVerano &&
      offsetHabana(comoUtc.subtract(offEstandar)) == offEstandar) {
    off = offEstandar;
  }
  return comoUtc.subtract(off);
}

/// ISO-8601 con offset explícito (p. ej. 2026-10-15T14:30:00-04:00),
/// coherente con la fecha/franja calculadas en hora de La Habana
/// (auditoría ChatGPT #13).
///
/// 1.15 (S1.3): el offset se evalúa sobre EL PROPIO INSTANTE, no sobre
/// el ahora. La entrada es un wall-clock de La Habana (como devuelve
/// [ahoraHabana()]).
/// 1.39 (Argón M4A-06): el instante destino se calcula con
/// [instanteUtcDeHabana] (punto fijo + preferencia por la
/// segunda ocurrencia en la hora ambigua 00:00–00:59 del
/// fall-back) y el offset emitido es el vigente EN ese
/// instante. La versión anterior re-evaluaba una sola vez
/// y en esa ventana emitía −04:00: el sello denotaba un
/// instante 1 h en el pasado (p. ej. durante 05:00–05:59
/// UTC del primer domingo de noviembre).
/// NO se cambia la norma DST de [offsetHabana] en este fix.
/// Se mantienen split('.') / quitar 'Z' / formato.
String isoHabana(DateTime habana) {
  final off = offsetHabana(instanteUtcDeHabana(habana));
  final sign = off.isNegative ? '-' : '+';
  final h = off.inHours.abs().toString().padLeft(2, '0');
  final m = (off.inMinutes.abs() % 60).toString().padLeft(2, '0');
  final base = habana.toIso8601String().split('.').first.replaceAll('Z', '');
  return '$base$sign$h:$m';
}

/// Fecha ISO (yyyy-MM-dd) de hoy en La Habana.
String hoyHabanaIso() => isoHabana(ahoraHabana()).substring(0, 10);

/// 1.49 (A9f-12): 'YYYY-MM-DD' de los CAMPOS de [d], sin
/// conversión de zona (el formateador que comparativa
/// mensual y detalle de entrenador llevaban copiado como
/// `_iso` local pese a importar este archivo).
String isoDia(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// 1.23 AT-07 (auditoría total de Argón): la fecha de NEGOCIO
/// (YYYY-MM-DD en hora de La Habana) de un valor `fecha` crudo
/// del espejo o de un payload. Los datos que baja el servidor
/// pueden traer la fecha plana ('2026-10-31', ya es la fecha de
/// negocio y se respeta tal cual), un timestamp sin zona (hora
/// de pared ya habanera: manda su fecha escrita) o un timestamp
/// CON zona ('2026-11-01T02:30:00Z' = 31-oct 22:30 en La
/// Habana): ese instante se convierte a La Habana antes de
/// tomar la fecha. Antes, los filtros por día/mes cortaban el
/// string crudo (substring(0, 10)) y un pago de madrugada UTC
/// caía en el día/mes equivocado. Devuelve '' si el valor no
/// trae una fecha válida al frente.
/// 1.28 (M1-A10): ¿(año, mes, día) es una fecha de calendario
/// REAL? `DateTime` normaliza en silencio (2026-02-31 → 3 de
/// marzo), así que la forma con regex no basta: se valida por
/// round-trip en UTC (la aritmética de calendario va en UTC,
/// regla de la casa).
bool esFechaCalendarioReal(int anio, int mes, int dia) {
  if (mes < 1 || mes > 12 || dia < 1 || dia > 31) return false;
  final d = DateTime.utc(anio, mes, dia);
  return d.year == anio && d.month == mes && d.day == dia;
}

/// 1.28 (M4-A3): parser ESTRICTO de fecha ISO 'AAAA-MM-DD'.
/// Acepta el valor tal cual o con sufijo (timestamp): manda la
/// fecha ESCRITA en los 10 primeros caracteres, que debe tener
/// la forma exacta con guiones Y existir en el calendario.
/// Devuelve el día en UTC (medianoche) o null si el valor es
/// ilegible o inventado ('2026/11/05', '05-11-2026',
/// '2026-02-31', texto suelto). Es la ÚNICA puerta por la que
/// las pantallas y los cálculos deben leer una fecha guardada:
/// antes cada sitio partía el string a mano y un dato legado
/// mal formado lanzaba en pleno build (ficha inabrible) o se
/// cruzaba ('05-11-2026' se pintaba como 2026/11/05).
DateTime? fechaIsoEstricta(String? iso) {
  if (iso == null) return null;
  final s = iso.trim();
  if (s.length < 10) return null;
  final frente = s.substring(0, 10);
  if (!_reFechaIso10.hasMatch(frente)) return null;
  final y = int.parse(frente.substring(0, 4));
  final m = int.parse(frente.substring(5, 7));
  final d = int.parse(frente.substring(8, 10));
  if (!esFechaCalendarioReal(y, m, d)) return null;
  return DateTime.utc(y, m, d);
}

/// 1.28 (M4-A5): suma [dias] de CALENDARIO a un instante de
/// pared habanero conservando la hora del día. Sumar un
/// `Duration(days: n)` cruza el cambio de hora con 23/25 h
/// reales y la hora resultante se corre (un bloqueo «de 1 día»
/// duraba 23 o 25 horas según la época). La aritmética de
/// días va en UTC y la hora se repone intacta.
DateTime sumarDiasCalendario(DateTime habana, int dias) {
  final d = DateTime.utc(habana.year, habana.month, habana.day)
      .add(Duration(days: dias));
  return DateTime(
    d.year,
    d.month,
    d.day,
    habana.hour,
    habana.minute,
    habana.second,
  );
}

String fechaNegocioHabana(dynamic cruda) {
  final s = '${cruda ?? ''}'.trim();
  if (s.length < 10) return '';
  final frente = s.substring(0, 10);
  if (!_reFechaIso10.hasMatch(frente)) return '';
  // 1.28 (M1-A10): la fecha ESCRITA debe existir en el
  // calendario. Sin zona, '2026-02-31' se devolvía tal cual;
  // con zona, DateTime.tryParse la normalizaba a otro día:
  // la misma fila caía en días distintos según el sufijo.
  // Fecha inventada = sin fecha de negocio ('').
  if (!esFechaCalendarioReal(
    int.parse(frente.substring(0, 4)),
    int.parse(frente.substring(5, 7)),
    int.parse(frente.substring(8, 10)),
  )) {
    return '';
  }
  if (s.length == 10) return frente;
  // ¿Trae designador de zona (Z o ±hh:mm al final)? Solo
  // entonces es un instante convertible; sin zona, la fecha
  // escrita ya es la de negocio.
  final conZona = _reZonaIso
      .hasMatch(s);
  if (!conZona) return frente;
  final dt = DateTime.tryParse(s);
  if (dt == null) return frente;
  final h = aHabana(dt);
  final mm = h.month.toString().padLeft(2, '0');
  final dd = h.day.toString().padLeft(2, '0');
  return '${h.year}-$mm-$dd';
}

/// Mes de negocio (yyyy-MM) de una marca temporal cruda: el
/// de [fechaNegocioHabana]. '' si no hay fecha válida.
/// 1.37 (137-07, ADJ-22 F24): agrupar por mes con el prefijo
/// crudo de un timestamp UTC archiva la noche del 31 en el
/// mes siguiente; el mes que manda es el habanero, como en
/// la fecha visible.
String mesNegocioHabana(dynamic cruda) {
  final f = fechaNegocioHabana(cruda);
  return f.length >= 7 ? f.substring(0, 7) : '';
}

/// Mes siguiente a [mes] ('YYYY-MM'). ÚNICA definición (antes
/// vivía en adelantos.dart y se duplicaba inline en
/// comisionesPorMesDesdeVentas): solo se usan año y mes, así que
/// la hora local no afecta (el cambio de año en diciembre lo
/// resuelve DateTime solo). #7 (Argón nómina).
String mesSiguiente(String mes) {
  // 1.28 (M1-A10): entrada validada. Antes `int.parse` lanzaba
  // ante un mes malformado (tumbando el cálculo que lo llamara)
  // y un mes imposible ('2026-13') se normalizaba en silencio
  // a enero del año siguiente. Ahora: formato estricto y mes
  // real; si no, se devuelve la entrada SIN tocar (no se
  // inventa un mes ni se lanza).
  if (!_reMesIso.hasMatch(mes)) return mes;
  final y = int.parse(mes.substring(0, 4));
  final m = int.parse(mes.substring(5, 7));
  if (m < 1 || m > 12) return mes;
  final f = DateTime.utc(y, m + 1);
  return '${f.year.toString().padLeft(4, '0')}-'
      '${f.month.toString().padLeft(2, '0')}';
}

/// F-1 (1.50): ¿es [mes] un mes 'YYYY-MM' REAL? La misma
/// validación de mesSiguiente (formato estricto y mes
/// 01–12), expuesta: las cadenas históricas de nómina
/// sembraban su primer mes aceptando cualquier texto de
/// 7 caracteres ('2026-00', '2025-13', '0001-01'), y el
/// bucle mensual quedaba colgado o lanzaba miles de
/// consultas. Un mes de evento que no pase esto NO siembra
/// la cadena.
bool esMesIsoValido(String mes) {
  if (!_reMesIso.hasMatch(mes)) return false;
  final m = int.parse(mes.substring(5, 7));
  return m >= 1 && m <= 12;
}

/// F-1 (1.50): el avance GARANTIZADO de una cadena
/// mensual: el mes siguiente SOLO si es estrictamente
/// mayor; si mesSiguiente no avanza (mes inválido), null —
/// el llamador corta y marca el resultado parcial en vez
/// de girar para siempre sobre el mismo mes.
String? avanceMesCadena(String mes) {
  final s = mesSiguiente(mes);
  return s.compareTo(mes) > 0 ? s : null;
}

/// F-1 (1.50): cota dura de meses en una cadena histórica
/// de nómina (50 años): ni el negocio ni una cadena sana
/// llega ahí; pasarla es dato corrupto, no historia.
const int kMaxMesesCadenaNomina = 600;

/// Ventana «por vencer» de la casa: 7 días para TODA la app
/// (F2A-02, 1.48: ninguna superficie define la suya).
/// 20×20 (S02-122, grupo «ventana-por-vencer», decisión
/// recogida del formulario de Jc del 2026-12-16): también
/// en Listas — queda sin efecto la excepción de 3 días que
/// Listas arrastraba desde 136-248 (su pestaña, su partición
/// «al día» y el chip de la fila usan esta constante).
/// Vive aquí, junto a la aritmética de fechas, para que la
/// compartan el negocio (negocio.dart) y la UI sin duplicarla.
const int kVentanaPorVencerDias = 7;

/// Año bisiesto gregoriano. Regla de cumpleaños 29-feb → 1-mar:
/// en año no bisiesto no hay 29 de febrero y el cumple se
/// celebra el 1 de marzo.
bool esAnioBisiesto(int anio) =>
    anio % 4 == 0 && (anio % 100 != 0 || anio % 400 == 0);

/// Mes calendario 'YYYY-MM' en hora Habana de una fecha del
/// espejo (auditoría 1.21 B-09): fecha plana → su prefijo; ISO
/// con hora y zona → se convierte a Habana ANTES de tomar el
/// mes (un ISO en UTC de madrugada puede pertenecer al mes
/// anterior en Habana). Null si no se interpreta.
String? mesHabanaDe(dynamic v) {
  final s = '${v ?? ''}';
  if (s.length < 7) return null;
  // 1.28 (M1-A10): el prefijo 'YYYY-MM' debe ser un mes REAL
  // (01-12). Antes '2026-13' se devolvía tal cual y los
  // cálculos del mes agrupaban contra un mes que no existe.
  String? prefijoValido() {
    final p = s.substring(0, 7);
    if (!_reMesIso.hasMatch(p)) return null;
    final m = int.parse(p.substring(5, 7));
    return (m >= 1 && m <= 12) ? p : null;
  }

  final conZona = s.length > 10 &&
      (s.endsWith('Z') || s.contains('+') || s.lastIndexOf('-') > 9);
  if (!conZona) return prefijoValido();
  final d = DateTime.tryParse(s);
  if (d == null) return prefijoValido();
  final h = d.isUtc ? aHabana(d) : d;
  return '${h.year.toString().padLeft(4, '0')}-'
      '${h.month.toString().padLeft(2, '0')}';
}

/// Reloj del dispositivo para comparar con File.lastModified()
/// (que es hora local del dispositivo). NO usar ahoraHabana()
/// aquí: con el dispositivo fuera de Cuba desplazaría los
/// umbrales. Ronda 3-9 #10: encapsulado para cumplir la regla
/// «sin DateTime.now() crudo» sin excepciones visibles (el uso
/// crudo queda solo en esta función, documentado).
/// 1.49 (A9e-08): los nombres de mes en minúscula, ÚNICA
/// lista (antes cada pantalla de nómina llevaba la suya:
/// nomina.dart con hueco en 0 y mi_nomina.dart sin él).
const mesesEsMinuscula = [
  '',
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Nombre del mes [m] (1..12) en minúscula; '' fuera de
/// rango (el contrato que ya tenía _nombreMes de Nómina).
String nombreMesEs(int m) =>
    (m >= 1 && m <= 12) ? mesesEsMinuscula[m] : '';

DateTime ahoraDispositivoParaFs() => DateTime.now();

/// v1.2.5 (3.2): vibración háptica TRAS una confirmación real (no al tocar).
/// Respeta el ajuste del usuario y los ajustes del sistema.
Future<void> vibrarConfirmacion() async {
  try {
    if (!await PerfilService.instance.getVibracion()) return;
    await HapticFeedback.lightImpact();
  } catch (_) {}
}
