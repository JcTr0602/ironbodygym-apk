/// Resolución ÚNICA de turnos (v1.8.0, Editor único de Turnos).
///
/// Dos capas, un contrato (DISENO_TURNOS §3): el PATRÓN semanal
/// (ajuste `horario_turnos`, día ISO → franja → nombre) y las
/// EXCEPCIONES por fecha (ajuste `horario_excepciones`, fecha →
/// franja → nombre | null). La misma función resuelve en Gestión
/// y en la app de Clientes; el servidor replica la semántica en
/// `invitado_entrenador_turno` para el paquete del invitado.
///
/// Semántica de visualización (§4 de Jc + adenda de Argón):
/// se muestra al PROGRAMADO desde el inicio de su franja aunque
/// no haya abierto; solo lo desplaza una apertura AJENA **viva**
/// (sin cierre) ligada a esa franja (T2), y la vinculación
/// apertura↔franja admite un colchón de pre-apertura de 45 min
/// (T1). Con programado null (franja anulada o sin asignar), una
/// apertura viva se muestra como cobertura.
library;

import 'tiempo.dart';

/// Una apertura real relevante para la resolución.
typedef AperturaTurno = ({
  String nombre,
  DateTime aperturaEn, // hora del DISPOSITIVO (timestamp_evento)
  bool viva, // sin cierre registrado
  String? cubreA, // F9 (1.20): titular cubierto, si lo hay
});

/// Normaliza un nombre para compararlo (las aperturas guardan a
/// veces el sufijo « (APK)» y capitalizaciones distintas).
String normalizarNombreTurno(String n) =>
    n.replaceAll(' (APK)', '').trim().toLowerCase();

String isoFechaTurno(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// 1.36 H-C2 (136-792, pura): el día de negocio de un
/// sello de turno — 'YYYY-MM-DD' si el texto empieza por
/// una fecha ISO válida (con hora o sin ella); si no, el
/// texto tal cual (la comparación seguirá fallando contra
/// una fecha bien formada, como debe ser).
String fechaDiaTurno(dynamic v) {
  final s = '${v ?? ''}'.trim();
  if (s.length >= 10) {
    final p = s.substring(0, 10);
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(p)) return p;
  }
  return s;
}

/// F1F-32: token ÚNICO de franja para todo el archivo —
/// 'manana' | 'tarde' | 'noche' | '' (sin reconocer).
/// Acepta las épocas legadas de la misma franja
/// ('mañana', 'manana' y el token corto 'ma'); 'noche' es
/// su propia franja y jamás se clasifica como mañana.
String tokenFranjaTurno(dynamic v) {
  final s = '${v ?? ''}'.trim().toLowerCase();
  if (s.isEmpty) return '';
  if (s.contains('tard')) return 'tarde';
  if (s.contains('noch')) return 'noche';
  if (s.contains('mañ') ||
      s.contains('manana') ||
      s == 'ma' ||
      RegExp(r'(^|[^a-z])ma([^a-z]|$)').hasMatch(s)) {
    return 'manana';
  }
  return '';
}

/// Ventanas de franja de UN día derivadas del horario del gym
/// (1.25 T30): bloque 1 del día = mañana, bloque 2 = tarde;
/// null = ese bloque no existe ese día.
typedef VentanasDiaTurno = ({
  ({int inicio, int fin})? manana,
  ({int inicio, int fin})? tarde,
});

Map<int, VentanasDiaTurno> _ventanasDesdeHorarioGym = const {};

/// Fija las ventanas de franja desde el horario del gym
/// GUARDADO (gym_horarios). Antes las franjas eran constantes
/// escritas en el código y editar el «Horario del Gym» no
/// movía ningún turno: el horario que ve el cliente y el turno
/// real podían separarse. Quien carga el horario canónico
/// (horario_gym.dart) llama aquí; sin siembra, mandan las
/// constantes de fábrica, que reproducen el horario vigente
/// al nacer esta costura.
void fijarVentanasDesdeHorarioGym(
    Map<int, VentanasDiaTurno> porDia) {
  _ventanasDesdeHorarioGym = porDia;
}

/// Vuelve a las constantes de fábrica (tests).
void restablecerVentanasFranja() {
  _ventanasDesdeHorarioGym = const {};
}

/// Ventana oficial de una franja en minutos desde medianoche.
/// null = la franja no existe ese día (domingo; tarde de sábado).
/// Si hay horario del gym sembrado (T30), manda el del día.
({int inicio, int fin})? ventanaFranja(DateTime fecha, String franja) {
  final delHorario = _ventanasDesdeHorarioGym[fecha.weekday];
  if (delHorario != null) {
    if (franja == 'manana') return delHorario.manana;
    if (franja == 'tarde') return delHorario.tarde;
    return null;
  }
  final wd = fecha.weekday; // 1 Lun .. 7 Dom
  if (wd == 7) return null;
  if (franja == 'manana') {
    return wd == 6 ? (inicio: 420, fin: 720) : (inicio: 360, fin: 720);
  }
  if (franja == 'tarde') {
    return wd == 6 ? null : (inicio: 840, fin: 1200);
  }
  return null;
}

/// 1.25 T82: minutos desde medianoche como 'HH:MM'
/// para los extremos de la línea de tiempo del día.
String horaMinutosLinea(int minutos) {
  // Autoauditoría 1.25 ronda 2: normalizar al día
  // (1500 -> '01:00', -30 -> '23:30'); sin la vuelta,
  // un valor fuera de 0..1439 pintaba '25:00'.
  final t = minutos % 1440;
  final h = (t ~/ 60).toString().padLeft(2, '0');
  final m = (t % 60).toString().padLeft(2, '0');
  return '$h:$m';
}

/// Franja en curso en [instante] (hora local habanera del
/// negocio), o null fuera de horario.
String? franjaDeInstante(DateTime instante) {
  for (final f in const ['manana', 'tarde']) {
    final v = ventanaFranja(instante, f);
    if (v == null) continue;
    final mins = instante.hour * 60 + instante.minute;
    if (mins >= v.inicio && mins < v.fin) return f;
  }
  return null;
}

/// 1.39 (campo de Jc, 2026-11-23), PURO: ¿la fila de turno
/// sigue ABIERTA en el registro pasada ya la hora de cierre
/// programada de su franja? El estado del turno se pinta del
/// REGISTRO, no del reloj (decisión 1.25 T08): si el turno se
/// abrió y nadie lo cerró en la app, el chip decía «Abierto»
/// a cualquier hora — también a las 12:35 con la franja de
/// mañana acabada a las 12:00. Las 12:00 son el fin
/// PROGRAMADO de la franja, no un cierre automático: pasado
/// ese fin con el registro abierto, lo veraz es «Sin cerrar».
/// Solo juzga las filas abiertas (local o sincronizada);
/// cualquier otro estado devuelve false (su pintura no
/// cambia). Sin ventana ese día (domingo, tarde de sábado)
/// no hay cierre programado que juzgar: false.
bool turnoSinCerrarPasadaSuHora(
    Map<String, dynamic> turno, DateTime ahora) {
  final estado = '${turno['estado'] ?? ''}';
  if (estado != 'abierto_local' && estado != 'abierto_sincronizado') {
    return false;
  }
  // 1.39 (Argón M1-09) + F1F-32: la franja se reconoce por
  // el token único (incluido el corto 'ma'); 'noche' y lo
  // no reconocido no tienen ventana que juzgar: false.
  final franja = tokenFranjaTurno(turno['turno']);
  if (franja != 'manana' && franja != 'tarde') {
    return false;
  }
  final fecha = DateTime.tryParse('${turno['fecha_turno'] ?? ''}') ??
      DateTime(ahora.year, ahora.month, ahora.day);
  final v = ventanaFranja(fecha, franja);
  if (v == null) return false;
  final fin = instanteParedDeMinutos(fecha, v.fin);
  return !ahora.isBefore(fin);
}

/// Parsea el patrón desde el JSON de ajustes (tolerante).
Map<int, Map<String, String?>> parsePatronTurnos(dynamic j) {
  final out = <int, Map<String, String?>>{};
  if (j is Map) {
    j.forEach((dia, franjas) {
      final d = int.tryParse('$dia');
      if (d == null || franjas is! Map) return;
      final m = <String, String?>{};
      franjas.forEach((franja, nombre) {
        if (nombre is String && nombre.trim().isNotEmpty) {
          m['$franja'] = nombre.trim();
        }
      });
      if (m.isNotEmpty) out[d] = m;
    });
  }
  return out;
}

/// P-GES-60, PURO: ¿el patrón guardado (ajuste
/// `horario_turnos` en crudo) tiene FORMA válida? La lectura
/// tolerante de [parsePatronTurnos] sirve para pintar, pero
/// el editor del patrón necesita saber si lo guardado es
/// representable SIN PERDER nada: si la forma no es válida,
/// el editor activa el MISMO bloqueo que el fallo de
/// lectura (guardar pisaría o perdería el patrón real).
///
/// Forma válida: null (sin patrón guardado) o un mapa cuyas
/// claves son días ISO 1..7, cada valor es un mapa de
/// franjas ⊆ {manana, tarde} con valores String o null.
/// Inválido: día fuera de 1..7, domingo con franjas, tarde
/// de sábado (el editor no la representa: guardarla la
/// perdería), franja desconocida o nombre que no es texto.
bool patronTurnosFormaValida(dynamic j) {
  if (j == null) return true;
  if (j is! Map) return false;
  for (final e in j.entries) {
    final d = int.tryParse('${e.key}');
    if (d == null || d < 1 || d > 7) return false;
    final franjas = e.value;
    if (franjas is! Map) return false;
    if (d == 7 && franjas.isNotEmpty) return false;
    for (final f in franjas.entries) {
      final franja = '${f.key}';
      if (franja != 'manana' && franja != 'tarde') return false;
      if (d == 6 && franja == 'tarde') return false;
      final nombre = f.value;
      if (nombre != null && nombre is! String) return false;
    }
  }
  return true;
}

/// Parsea las excepciones desde el JSON de ajustes (tolerante):
/// el null EXPLÍCITO se conserva (es la anulación).
Map<String, Map<String, String?>> parseExcepcionesTurnos(dynamic j) {
  final out = <String, Map<String, String?>>{};
  if (j is Map) {
    j.forEach((fecha, franjas) {
      if (franjas is! Map) return;
      final m = <String, String?>{};
      franjas.forEach((franja, nombre) {
        if (nombre == null) {
          m['$franja'] = null;
        } else if (nombre is String && nombre.trim().isNotEmpty) {
          m['$franja'] = nombre.trim();
        }
      });
      if (m.isNotEmpty) out['$fecha'] = m;
    });
  }
  return out;
}

/// ¿La fecha tiene excepción para la franja? (aunque sea null:
/// la clave presente MANDA sobre el patrón).
bool hayExcepcion(
  Map<String, Map<String, String?>> excepciones,
  DateTime fecha,
  String franja,
) {
  final delDia = excepciones[isoFechaTurno(fecha)];
  return delDia != null && delDia.containsKey(franja);
}

/// El programado de una fecha/franja: excepción (aunque sea
/// null) ⊕ patrón. null = sin nadie programado.
String? programadoEn({
  required DateTime fecha,
  required String franja,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
}) {
  if (hayExcepcion(excepciones, fecha, franja)) {
    return excepciones[isoFechaTurno(fecha)]![franja];
  }
  return patron[fecha.weekday]?[franja];
}

/// 1.28 (M3-A7), PURO: el instante de PARED de [minutos]
/// contados desde la medianoche de [fecha] (puede ser negativo
/// o pasar de 1440: cruza al día vecino). Se construye con
/// hora/minuto explícitos en vez de sumar un Duration: sumar
/// duraciones es aritmética de INSTANTES y los días de cambio
/// de hora en Cuba (2026-03-08, 2026-11-01) la ventana de una
/// franja salía desplazada una hora de la pared real.
DateTime instanteParedDeMinutos(DateTime fecha, int minutos) {
  final dias = (minutos / 1440).floor();
  final resto = minutos - dias * 1440;
  return DateTime(
      fecha.year, fecha.month, fecha.day + dias, resto ~/ 60, resto % 60);
}

/// Lo que se MUESTRA como «entrenador de turno» (§4 + T1 + T2).
({String? nombre, bool cubriendo}) mostradoEn({
  required DateTime fecha,
  required String franja,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<AperturaTurno> aperturas,
}) {
  final programado = programadoEn(
      fecha: fecha, franja: franja, patron: patron, excepciones: excepciones);
  final v = ventanaFranja(fecha, franja);
  if (v == null) return (nombre: programado, cubriendo: false);
  final desde = instanteParedDeMinutos(fecha, v.inicio - 45); // T1
  // 1.36 H-B3 (136-793): el fin lleva el MISMO colchón de
  // +45 min que turnoIdDe (turno_service): una apertura
  // rezagada contaba para el id del turno pero no aquí.
  final hasta = instanteParedDeMinutos(fecha, v.fin + 45);
  // Aperturas ligadas a la franja (colchón incluido) y vivas.
  final vivas = [
    for (final a in aperturas)
      if (a.viva &&
          !a.aperturaEn.isBefore(desde) &&
          a.aperturaEn.isBefore(hasta))
        a,
  ]..sort((a, b) => b.aperturaEn.compareTo(a.aperturaEn));
  final progNorm =
      programado == null ? null : normalizarNombreTurno(programado);
  for (final a in vivas) {
    if (progNorm == null ||
        normalizarNombreTurno(a.nombre) != progNorm) {
      // Apertura ajena viva (o franja sin programado): cubre.
      return (nombre: a.nombre, cubriendo: true);
    }
  }
  return (nombre: programado, cubriendo: false);
}

/// Poda móvil de 180 días (T3): conserva hoy − 180 en adelante.
/// La aplica el editor al guardar (el servidor poda también).
Map<String, Map<String, String?>> podarExcepciones(
  Map<String, Map<String, String?>> excepciones, {
  DateTime? hoy,
}) {
  final h = hoy ?? ahoraHabana();
  final corte = DateTime(h.year, h.month, h.day)
      .subtract(const Duration(days: 180));
  final corteIso = isoFechaTurno(corte);
  return {
    for (final e in excepciones.entries)
      if (e.key.compareTo(corteIso) >= 0) e.key: e.value,
  };
}

/// Resuelve el nombre programado al user_id del usuario APK
/// (T4): exige nombres únicos entre usuarios ACTIVOS; devuelve
/// null si no hay coincidencia o si el nombre es ambiguo.
String? resolverIdPorNombre(
  String nombre,
  List<({String id, String nombre, bool activo})> usuarios,
) {
  final objetivo = normalizarNombreTurno(nombre);
  final hallados = [
    for (final u in usuarios)
      if (u.activo && normalizarNombreTurno(u.nombre) == objetivo) u.id,
  ];
  return hallados.length == 1 ? hallados.single : null;
}

/// Parseo tolerante de un telegram_id (num o texto numérico).
/// Local a este archivo PURO: la normalización de LocalDb no se
/// importa aquí para no crear un ciclo.
int? _telegramTolerante(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim());
}

/// 24/25, PURO: ¿un cierre del espejo corresponde a una apertura?
/// Primero por turno_id (exacto, cuando ambos lo traen); si no,
/// por fecha + franja + entrenador (telegram_id si ambos lo
/// traen; si no, nombre normalizado).
bool cierreCorrespondeApertura(
    Map<String, dynamic> cierre, Map<String, dynamic> apertura) {
  final tidCierre = cierre['turno_id'];
  final tidApertura = apertura['turno_id'];
  if (tidCierre is String &&
      tidCierre.isNotEmpty &&
      tidApertura is String &&
      tidApertura.isNotEmpty) {
    return tidCierre == tidApertura;
  }
  // 1.36 H-C2 (136-792): la fecha se casa por su día
  // normalizado, no por el texto crudo (una fila legada
  // con hora no dejaba de corresponder a su apertura).
  if (fechaDiaTurno(cierre['fecha']) !=
      fechaDiaTurno(apertura['fecha_turno'])) {
    return false;
  }
  // F1F-32: la franja casa por TOKEN, no por igualdad
  // exacta ('ma' y 'mañana' son la misma franja legada).
  final turnoCierre = tokenFranjaTurno(cierre['turno']);
  final turnoApertura = tokenFranjaTurno(apertura['turno']);
  if (turnoCierre.isEmpty ||
      turnoApertura.isEmpty ||
      turnoCierre != turnoApertura) {
    return false;
  }
  final tgCierre = _telegramTolerante(cierre['telegram_id']);
  final tgApertura = _telegramTolerante(apertura['telegram_id']);
  // 1.28 (M3-A9): si AMBOS lados traen telegram (aunque uno
  // venga como TEXTO), manda el telegram. Antes la comparación
  // exigía `is num` en los dos: un lado en texto caía a
  // comparar NOMBRES y una apertura podía quedar «viva para
  // siempre» en el hub porque su cierre no le correspondía.
  if (tgCierre != null && tgApertura != null) {
    return tgCierre == tgApertura;
  }
  final nomCierre =
      '${cierre['entrenador_nombre'] ?? cierre['cerrado_por'] ?? ''}';
  final nomApertura = '${apertura['entrenador_nombre'] ?? ''}';
  if (nomCierre.trim().isEmpty || nomApertura.trim().isEmpty) {
    return false;
  }
  return normalizarNombreTurno(nomCierre) ==
      normalizarNombreTurno(nomApertura);
}

/// 24/25, PURO: aperturas del espejo de un día con `viva`
/// resuelta contra los cierres del espejo. Una apertura está
/// viva si ningún cierre le corresponde. Las filas sin
/// hora_apertura válida se ignoran (no se puede ubicarlas en
/// la ventana de su franja).
List<AperturaTurno> aperturasHoyConViva({
  required List<Map<String, dynamic>> aperturas,
  required List<Map<String, dynamic>> cierres,
  required String fechaIso,
}) {
  final out = <AperturaTurno>[];
  for (final a in aperturas) {
    // F1F-32: el día se compara NORMALIZADO (una fila
    // legada con hora en la fecha no desaparece del filtro
    // mientras su cierre sí casa en otro lector).
    if (fechaDiaTurno(a['fecha_turno']) != fechaIso) continue;
    final nombre = '${a['entrenador_nombre'] ?? ''}'.trim();
    if (nombre.isEmpty) continue;
    // 1.39 (Argón M5-04): pared habanera, no tryParse crudo
    // (un ISO con Z se leía en hora del dispositivo).
    final en = parseParedHabana('${a['hora_apertura'] ?? ''}');
    if (en == null) continue;
    final viva = !cierres.any((c) => cierreCorrespondeApertura(c, a));
    final cubre = '${a['cubre_a'] ?? ''}'.trim();
    out.add((
      nombre: nombre,
      aperturaEn: en,
      viva: viva,
      cubreA: cubre.isEmpty ? null : cubre,
    ));
  }
  return out;
}

/// 1.25 T81, PURO: la marca de lo que PASÓ de verdad un
/// día del calendario, contra lo programado:
/// - 'abrio': abrieron TODOS los programados.
/// - 'parcial': abrió algún programado pero faltó otro
///   (cierre de autoauditoría 1.25: antes este caso se
///   pintaba 'abrio' y la ausencia quedaba invisible).
/// - 'distinto': abrió otro (cubriendo o fuera del plan).
/// - 'no_abrio': había programado y nadie abrió.
/// - null: sin programado ese día (nada que auditar).
/// 1.39 (Argón M5-14): la cuenta es POR FRANJA
/// ([programadosPorFranja]): el mismo entrenador
/// programado en mañana y tarde que abre solo una salía
/// 'abrio' con el conteo por nombre. Las aperturas sin
/// campo 'turno' (filas legadas) casan por nombre contra
/// cualquier franja programada a ese nombre.
String? marcaRealDiaCalendario({
  required Map<String, String> programadosPorFranja,
  required List<Map<String, dynamic>> aperturasDia,
}) {
  if (programadosPorFranja.isEmpty) return null;
  final progPorFranja = <String, String>{
    for (final e in programadosPorFranja.entries)
      e.key: normalizarNombreTurno(e.value),
  };
  final franjasCubiertas = <String>{};
  var huboApertura = false;
  var huboDistinto = false;
  var huboAmbigua = false;
  for (final a in aperturasDia) {
    final nombre =
        normalizarNombreTurno('${a['entrenador_nombre'] ?? ''}');
    if (nombre.isEmpty) continue;
    huboApertura = true;
    final turnoTxt = '${a['turno'] ?? ''}'.trim();
    if (turnoTxt.isNotEmpty) {
      final franja = _franjaDeFilaTurno(a);
      if (progPorFranja[franja] == nombre) {
        franjasCubiertas.add(franja);
      } else {
        huboDistinto = true;
      }
    } else {
      final franjas = progPorFranja.entries
          .where((e) => e.value == nombre)
          .map((e) => e.key)
          .toList();
      if (franjas.length == 1) {
        franjasCubiertas.add(franjas.single);
      } else if (franjas.length > 1) {
        // F1F-32: apertura legada sin franja y el nombre
        // programado en VARIAS franjas: no se sabe cuál
        // cubrió — antes marcaba TODAS como cubiertas.
        huboAmbigua = true;
      } else {
        huboDistinto = true;
      }
    }
  }
  if (!huboApertura) return 'no_abrio';
  if (huboDistinto) return 'distinto';
  if (franjasCubiertas.length >= progPorFranja.length) {
    return 'abrio';
  }
  if (huboAmbigua) return 'parcial';
  if (franjasCubiertas.isEmpty) return 'no_abrio';
  return 'parcial';
}

/// 24/25, PURO: estado de una franja para el hub.
/// - 'abierto': hay una apertura viva en la ventana.
/// - 'cerrado': no hay viva pero sí un cierre de la franja hoy.
/// - 'sin_abrir': ni viva ni cierre.
String estadoFranjaHub({
  required bool hayVivaEnVentana,
  required bool hayCierreFranja,
}) {
  if (hayVivaEnVentana) return 'abierto';
  if (hayCierreFranja) return 'cerrado';
  return 'sin_abrir';
}

/// Dashboard 1.19 (Q1 Argón), PURO: aperturas de un día SIN cierre
/// que les corresponda (turnos abiertos olvidados). A diferencia de
/// `aperturasHoyConViva` no exige `hora_apertura` válida: un turno
/// olvidado de ayer sigue siendo olvidado aunque su fila no traiga
/// hora ubicable en ventana. Devuelve las filas tal cual, en el
/// orden del espejo, para que la UI pinte nombre + franja.
List<Map<String, dynamic>> aperturasSinCierre({
  required List<Map<String, dynamic>> aperturas,
  required List<Map<String, dynamic>> cierres,
}) {
  final out = <Map<String, dynamic>>[];
  for (final a in aperturas) {
    if (cierres.any((c) => cierreCorrespondeApertura(c, a))) continue;
    out.add(a);
  }
  return out;
}

/// 24/25, PURO: ¿hay un cierre del espejo para (fecha, franja)?
/// El turno del cierre se compara por token ('ma'/'tarde'), como
/// hace la auditoría por persona.
bool hayCierreFranja(
    List<Map<String, dynamic>> cierres, String fechaIso, String franja) {
  // F1F-32: día normalizado y franja por token único
  // (antes el día se comparaba en crudo y la franja por
  // contención de 'ma', que también casa 'manana' pero no
  // distinguía épocas con la misma regla que el resto).
  return cierres.any((c) =>
      fechaDiaTurno(c['fecha']) == fechaIso &&
      tokenFranjaTurno(c['turno']) == franja);
}

/// 24/25, PURO: estado completo de una franja para el hub: quién
/// estaba programado, quién se muestra (con cobertura si una
/// apertura ajena viva lo desplaza) y en qué estado está. La
/// ventana (con colchón de 45 min) vive aquí, no en la pantalla,
/// para no divergir de `mostradoEn`.
({String? programado, String? mostrado, bool cubriendo, String estado})
    estadoFranjaCompleto({
  required DateTime fecha,
  required String franja,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<AperturaTurno> aperturas,
  required List<Map<String, dynamic>> cierres,
}) {
  final fechaIso = isoFechaTurno(fecha);
  final m = mostradoEn(
      fecha: fecha,
      franja: franja,
      patron: patron,
      excepciones: excepciones,
      aperturas: aperturas);
  final v = ventanaFranja(fecha, franja);
  var hayViva = false;
  if (v != null) {
    final desde = instanteParedDeMinutos(fecha, v.inicio - 45);
    // 1.36 H-B3 (136-793): fin + 45, como turnoIdDe.
    final hasta = instanteParedDeMinutos(fecha, v.fin + 45);
    hayViva = aperturas.any((a) =>
        a.viva &&
        !a.aperturaEn.isBefore(desde) &&
        a.aperturaEn.isBefore(hasta));
  }
  return (
    programado: programadoEn(
        fecha: fecha,
        franja: franja,
        patron: patron,
        excepciones: excepciones),
    mostrado: m.nombre,
    cubriendo: m.cubriendo,
    estado: estadoFranjaHub(
        hayVivaEnVentana: hayViva,
        hayCierreFranja: hayCierreFranja(cierres, fechaIso, franja)),
  );
}

/// 1.28 (M3-A7), PURO: ¿hubo ALGUNA apertura (viva o ya
/// cerrada) en la ventana de la franja ese día? Para el mapa
/// de calor semanal del hub: la celda de un día pasado debe
/// contar lo que de verdad pasó ese día — con las aperturas
/// DEL DÍA, no con las de hoy. Ignora `viva` a propósito: una
/// apertura que ya cerró también «pasó».
bool huboAperturaEnFranja({
  required DateTime fecha,
  required String franja,
  required List<AperturaTurno> aperturas,
}) {
  final v = ventanaFranja(fecha, franja);
  if (v == null) return false;
  final desde = instanteParedDeMinutos(fecha, v.inicio - 45);
  // 1.36 H-B3 (136-793): fin + 45, como turnoIdDe.
  final hasta = instanteParedDeMinutos(fecha, v.fin + 45);
  return aperturas.any((a) =>
      !a.aperturaEn.isBefore(desde) && a.aperturaEn.isBefore(hasta));
}

/// 1.28 (M3-B2), PURO: el texto del resultado de «Comprobar
/// cierres con el servidor» (el botón a demanda del hub y de
/// Mi Turno). Tres verdades posibles y ninguna otra: no se
/// pudo comprobar (sin conexión: lo local NO cambia), bajaron
/// cierres, o ya estaba todo cuadrado.
String textoComprobacionCierres({
  required bool ok,
  required int marcados,
}) {
  if (!ok) {
    return 'No se pudo comprobar con el servidor (sin '
        'conexión). Tus turnos locales no cambian.';
  }
  if (marcados > 0) {
    return 'Se bajó $marcados cierre${marcados == 1 ? '' : 's'} '
        'del servidor: todo cuadrado.';
  }
  return 'Todo cuadrado: no había cierres pendientes de bajar.';
}

/// 'HH:mm' de un ISO o de un 'HH:mm' ya corto; '' si no se
/// puede. Local a este archivo puro (horaCorta vive en
/// turno_service, que importa este archivo: no al revés).
/// 1.39 (Argón M5-04): el ISO se interpreta con
/// parseParedHabana — el substring anterior pintaba la hora
/// UTC de un ISO con Z como si fuera habanera.
String _hhmmTurno(String? iso) {
  if (iso == null) return '';
  final s = iso.trim();
  if (s.length >= 5 && s[2] == ':') return s.substring(0, 5);
  final d = parseParedHabana(s);
  if (d == null) return '';
  return '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';
}

/// Franja normalizada de una fila de apertura/cierre del
/// espejo ('manana' | 'tarde'): el token viaja como 'manana',
/// 'mañana', 'ma' o 'tarde' según la época de la fila.
String _franjaDeFilaTurno(Map<String, dynamic> fila) {
  // F1F-32: token único — 'noche' ya no cuenta como mañana.
  final token = tokenFranjaTurno(fila['turno']);
  return token.isEmpty ? 'manana' : token;
}

/// Una apertura real de un día, para el detalle del hub
/// (M3-B5): quién abrió, a qué hora, si cerró (y a qué
/// hora, si el cierre la trae) y a quién cubría.
typedef EntradaDiaTurno = ({
  String nombre,
  String apertura,
  String? cierre,
  bool cerrado,
  String? cubreA,
});

/// El detalle de una franja en el día del hub (M3-B5).
typedef DetalleFranjaTurno = ({
  String franja,
  String? programado,
  List<EntradaDiaTurno> entradas,
});

/// 1.28 (M3-B5), PURO: el detalle REAL de un día para el
/// hub: por franja, el programado y las aperturas que de
/// verdad ocurrieron (del espejo de ESE día, no las de
/// hoy), con su cierre casado por [cierreCorrespondeApertura]
/// y la marca de suplencia. Una apertura sin cierre que le
/// corresponda queda `cerrado == false`: «sin cerrar».
/// Domingo: sin franjas (lista vacía); sábado: solo mañana.
List<DetalleFranjaTurno> detalleDiaTurnos({
  required DateTime fecha,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<Map<String, dynamic>> aperturasDia,
  required List<Map<String, dynamic>> cierres,
}) {
  if (fecha.weekday == 7) return const [];
  final franjas = ['manana', if (fecha.weekday != 6) 'tarde'];
  final out = <DetalleFranjaTurno>[];
  for (final f in franjas) {
    final entradas = <EntradaDiaTurno>[];
    final delDia = [
      for (final a in aperturasDia)
        if (_franjaDeFilaTurno(a) == f) a,
    ]..sort((a, b) =>
        '${a['hora_apertura']}'.compareTo('${b['hora_apertura']}'));
    for (final a in delDia) {
      final nombre = '${a['entrenador_nombre'] ?? ''}'.trim();
      if (nombre.isEmpty) continue;
      Map<String, dynamic>? cierre;
      for (final c in cierres) {
        if (cierreCorrespondeApertura(c, a)) {
          cierre = c;
          break;
        }
      }
      // 1.36 H-B3 (136-794): la hora de cierre sale SOLO
      // de hora_cierre — fabricarla desde creada_en pintaba
      // la hora de creación como si fuera la del cierre.
      // Sin hora, la entrada queda cierre=null y la UI la
      // rotula «cierre administrativo».
      final horaCierre = cierre == null
          ? ''
          : _hhmmTurno('${cierre['hora_cierre'] ?? ''}');
      final cubre = '${a['cubre_a'] ?? ''}'.trim();
      entradas.add((
        nombre: nombre,
        apertura: _hhmmTurno('${a['hora_apertura'] ?? ''}'),
        cierre: horaCierre.isEmpty ? null : horaCierre,
        cerrado: cierre != null,
        cubreA: cubre.isEmpty ? null : cubre,
      ));
    }
    out.add((
      franja: f,
      programado: programadoEn(
          fecha: fecha, franja: f, patron: patron, excepciones: excepciones),
      entradas: entradas,
    ));
  }
  return out;
}

/// 1.28 (M3-C2), PURO: el resumen de una celda del mapa
/// semanal del hub, con su LENGUAJE: los días pasados y hoy
/// cuentan lo REAL (aperturas que ocurrieron: `esReal`), los
/// futuros cuentan lo PROGRAMADO. Es la misma semántica que
/// la oleada A7 fijó para el conteo; aquí se devuelve también
/// la clase para que la celda se pinte sólido (real) o en
/// contorno (programado) sin que la UI reimplemente la regla.
({int asignadas, int total, bool esReal}) resumenCeldaSemana({
  required DateTime dia,
  required DateTime hoy,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<AperturaTurno> aperturasDia,
  required List<Map<String, dynamic>> cierres,
}) {
  if (dia.weekday == 7) {
    return (asignadas: 0, total: 0, esReal: true);
  }
  final franjas = ['manana', if (dia.weekday != 6) 'tarde'];
  final yaPaso =
      !dia.isAfter(DateTime(hoy.year, hoy.month, hoy.day));
  var asignadas = 0;
  for (final f in franjas) {
    if (yaPaso) {
      if (huboAperturaEnFranja(
          fecha: dia, franja: f, aperturas: aperturasDia)) {
        asignadas++;
      }
    } else {
      final m = estadoFranjaCompleto(
        fecha: dia,
        franja: f,
        patron: patron,
        excepciones: excepciones,
        aperturas: aperturasDia,
        cierres: cierres,
      ).mostrado;
      if (m != null && m.isNotEmpty) asignadas++;
    }
  }
  return (asignadas: asignadas, total: franjas.length, esReal: yaPaso);
}

/// La cobertura de UNA franja de un día, resuelta de una
/// sola vez (P-GES-59): quién estaba programado, quién se
/// muestra (con cobertura si una apertura ajena viva lo
/// desplaza), en qué estado está la franja y las entradas
/// reales que ocurrieron en ella. Es la fusión de
/// [estadoFranjaCompleto] y [detalleDiaTurnos]: el hub
/// pinta la línea de tiempo, las tarjetas de franja, las
/// suplencias y la hoja del día DESDE esta misma lista,
/// sin resolver el día dos veces por caminos distintos.
typedef CoberturaFranjaTurno = ({
  String franja,
  String? programado,
  String? mostrado,
  bool cubriendo,
  String estado,
  List<EntradaDiaTurno> entradas,
});

/// La cobertura completa de UN día (P-GES-59): sus franjas
/// resueltas una sola vez y las suplencias vivas del día
/// (quién cubre a quién), derivadas de las mismas
/// aperturas que alimentan las franjas.
typedef CoberturaDiaTurno = ({
  DateTime fecha,
  List<CoberturaFranjaTurno> franjas,
  List<({String nombre, String cubreA})> suplencias,
});

/// P-GES-59, PURO: resuelve la cobertura de [fecha] UNA
/// sola vez. [aperturas] son las aperturas del día ya
/// resueltas con su `viva` (ver [aperturasHoyConViva]; para
/// hoy, el hub pasa la lista compuesta con el turno local
/// vivo incluido) y [aperturasDia] las filas crudas del
/// espejo de ese día (para las entradas reales de la hoja).
/// Domingo: sin franjas; sábado: solo mañana — la misma
/// regla que [detalleDiaTurnos].
CoberturaDiaTurno resolverCoberturaDia({
  required DateTime fecha,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<AperturaTurno> aperturas,
  required List<Map<String, dynamic>> aperturasDia,
  required List<Map<String, dynamic>> cierres,
}) {
  final detalle = detalleDiaTurnos(
    fecha: fecha,
    patron: patron,
    excepciones: excepciones,
    aperturasDia: aperturasDia,
    cierres: cierres,
  );
  return (
    fecha: fecha,
    franjas: [
      for (final d in detalle)
        () {
          final est = estadoFranjaCompleto(
            fecha: fecha,
            franja: d.franja,
            patron: patron,
            excepciones: excepciones,
            aperturas: aperturas,
            cierres: cierres,
          );
          return (
            franja: d.franja,
            programado: est.programado,
            mostrado: est.mostrado,
            cubriendo: est.cubriendo,
            estado: est.estado,
            entradas: d.entradas,
          );
        }(),
    ],
    suplencias: [
      for (final a in aperturas)
        if (a.cubreA != null) (nombre: a.nombre, cubreA: a.cubreA!),
    ],
  );
}

/// P-GES-59, PURO: las franjas de [dia] que aún admiten
/// registrar una suplencia (excepción) en el instante
/// [ahora]: solo días futuros, o las franjas de HOY que
/// todavía no han empezado. Un día pasado, una franja ya
/// empezada o un día sin franjas (domingo) no admiten
/// ninguna: reescribir lo que ya pasó falsearía el día.
List<String> franjasSuplenciables(DateTime dia, DateTime ahora) {
  final hoy = DateTime(ahora.year, ahora.month, ahora.day);
  final fecha = DateTime(dia.year, dia.month, dia.day);
  if (fecha.isBefore(hoy)) return const [];
  if (dia.weekday == 7) return const [];
  final franjas = ['manana', if (dia.weekday != 6) 'tarde'];
  if (fecha.isAfter(hoy)) return franjas;
  final ahoraMin = ahora.hour * 60 + ahora.minute;
  return [
    for (final f in franjas)
      if (ventanaFranja(dia, f) != null &&
          ahoraMin < ventanaFranja(dia, f)!.inicio)
        f,
  ];
}

const _diasSemanaContexto = [
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábado',
  'domingo',
];

const _mesesContexto = [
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

/// 1.35 (UI-23), PURO: la línea de contexto del Mostrador
/// — día y fecha de hoy y quién está de turno ahora,
/// resuelto con la misma semántica de visualización del
/// hub (§4: el programado se muestra desde el inicio de
/// su franja; una apertura ajena viva lo desplaza).
/// «sábado 14 de noviembre · Turno de Duany hasta las
/// 12:00»; sin franja en curso o sin nadie mostrado, la
/// línea lo dice tal cual: «… · Sin turno abierto».
/// Es contexto, no una sección: la pinta el Mostrador en
/// texto secundario, sin tarjeta propia.
String lineaContextoMostrador({
  required DateTime ahora,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<AperturaTurno> aperturas,
}) {
  final fecha = '${_diasSemanaContexto[ahora.weekday - 1]} '
      '${ahora.day} de ${_mesesContexto[ahora.month - 1]}';
  final franja = franjaDeInstante(ahora);
  if (franja == null) return '$fecha · Sin turno abierto';
  final mostrado = mostradoEn(
    fecha: ahora,
    franja: franja,
    patron: patron,
    excepciones: excepciones,
    aperturas: aperturas,
  );
  final nombre = (mostrado.nombre ?? '').trim();
  if (nombre.isEmpty) return '$fecha · Sin turno abierto';
  final ventana = ventanaFranja(ahora, franja);
  if (ventana == null) return '$fecha · Turno de $nombre';
  return '$fecha · Turno de $nombre hasta las '
      '${horaMinutosLinea(ventana.fin)}';
}
