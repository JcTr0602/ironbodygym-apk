/// Auditoría total por persona (v1.8.0) — núcleo puro.
///
/// Vista consultiva (diseño DISENO_AUDITORIA_PERSONA + adenda de
/// Argón P1–P4): NUNCA recalcula nómina ni corrige nada; deriva
/// turnos, dinero y anomalías de los registros existentes.
///
/// Reglas de Argón incorporadas:
/// - P1: la tardanza se mide contra la hora del EVENTO (reloj del
///   dispositivo al abrir), jamás contra la hora de sincronizar.
/// - P2: la cobertura se declara contra la marca de agua GLOBAL
///   del espejo (no por filas del actor): dentro de la ventana
///   sincronizada, 0 filas del actor = 0 actividad real.
/// - P3: prohibido cruzar aperturas ↔ cobros por horas: el dinero
///   se atribuye por `registrado_por`; los arqueos, por quien
///   cerró. Cada bloque lee solo su clave.
/// - P4: resolver de doble clave, solo lectura: manda el id
///   (uuid o telegram_id) cuando la fila lo trae; el nombre SOLO
///   se usa cuando la fila no trae ninguna clave de actor.
library;

import 'tiempo.dart';
import 'turnos_resolucion.dart';

/// Una persona auditable (usuario APK).
class PersonaApk {
  final String id; // uuid del usuario APK
  final int? telegramId;
  final String nombre;
  final bool activo;
  const PersonaApk({
    required this.id,
    required this.telegramId,
    required this.nombre,
    this.activo = true,
  });
}

int? _comoEntero(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// 1.28 (M4-A4/B14 + R3M4-H9): tolerancia de tipos — un
/// flag que llega como bool o un número como texto NO puede
/// tumbar la auditoría a pantalla en blanco (los casts duros
/// `as num?`/`as int?` lanzaban con datos sucios del espejo).
double _numTolerante(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? 0;
  return 0;
}

bool _flagUno(dynamic v) => v == 1 || v == true || v == '1';

/// Total de una venta de suplementos con la regla histórica:
/// la columna `total` si la fila la trae; si no, precio ×
/// cantidad. Todo tolerante a tipos.
double _totalVentaSuplemento(Map<String, dynamic> v) {
  if (v['total'] != null) return _numTolerante(v['total']);
  return _numTolerante(v['precio']) * _numTolerante(v['cantidad']);
}

/// Resolver P4: ¿la fila pertenece a la persona?
/// - Si la fila trae id de usuario (uuid) → decide el uuid.
/// - Si trae telegram_id → decide el telegram_id.
/// - Si no trae ninguna clave → respaldo por nombre normalizado.
bool filaEsDePersona(Map<String, dynamic> fila, PersonaApk p) {
  final uuid = fila['entrenador_id'] ?? fila['actor_id'] ?? fila['user_id'];
  if (uuid is String && uuid.trim().isNotEmpty) {
    return uuid.trim() == p.id;
  }
  final tg = _comoEntero(
      fila['telegram_id'] ?? fila['registrado_por'] ?? fila['cerrado_por']);
  if (tg != null) {
    return p.telegramId != null && tg == p.telegramId;
  }
  // F1E-01: `registrado_por` también es respaldo de nombre
  // (así lo reconoce nombreEntrenadorDeFila): si el único
  // rastro del actor es ese campo con un nombre, la fila se
  // atribuye por él en vez de quedar huérfana.
  final nombre = fila['registrado_por_nombre'] ??
      fila['entrenador_nombre'] ??
      fila['registrado_por'];
  if (nombre is String && nombre.trim().isNotEmpty) {
    return normalizarNombreTurno(nombre) ==
        normalizarNombreTurno(p.nombre);
  }
  return false;
}

/// Un turno programado auditado (o una cobertura fuera de plan).
class TurnoAuditado {
  final DateTime fecha;
  final String franja;
  final bool eraSuyo; // estaba programado para esta persona
  final DateTime? aperturaEn; // hora del EVENTO (P1)
  final int? tardanzaMin; // > 0 si abrió tarde (contra el evento)
  final bool noApertura; // programado y no abrió
  final bool cubrioFueraDePlan; // abrió sin estar programado
  final DateTime? cierreEn;
  final int? duracionMin;
  final double? diferenciaArqueo; // del cierre de ESTA persona (P3b)
  const TurnoAuditado({
    required this.fecha,
    required this.franja,
    required this.eraSuyo,
    this.aperturaEn,
    this.tardanzaMin,
    this.noApertura = false,
    this.cubrioFueraDePlan = false,
    this.cierreEn,
    this.duracionMin,
    this.diferenciaArqueo,
  });

  bool get tarde => (tardanzaMin ?? 0) > 15;
  bool get corto => duracionMin != null && duracionMin! < 30;
}

DateTime? _instante(dynamic v) {
  if (v is String && v.isNotEmpty) {
    final dt = DateTime.tryParse(v);
    if (dt == null) return null;
    // 1.23 (deuda del panel 2026-10-24): hora Habana EXPLÍCITA.
    // Los instantes guardados llevan offset (-04:00) y
    // tryParse los deja en la zona LOCAL del teléfono: en un
    // teléfono fuera de Cuba la tardanza salía desplazada por
    // el offset (260 en vez de 20 en la VM, UTC). aHabana
    // normaliza los campos a wall-clock de La Habana — el
    // mismo marco de `dia`/`inicio` en esta auditoría — y el
    // resultado solo alimenta diferencias y pintado, nunca se
    // guarda ni se reconvierte.
    return aHabana(dt);
  }
  return null;
}

/// Bloque 1 — Turnos del período, con la resolución de Turnos
/// (patrón ⊕ excepciones) y las aperturas/cierres del espejo.
List<TurnoAuditado> auditarTurnosPersona({
  required PersonaApk persona,
  required DateTime desde,
  required DateTime hasta,
  required Map<int, Map<String, String?>> patron,
  required Map<String, Map<String, String?>> excepciones,
  required List<Map<String, dynamic>> aperturas,
  required List<Map<String, dynamic>> cierres,
  required List<PersonaApk> usuarios,
}) {
  final records = [
    for (final u in usuarios)
      (id: u.id, nombre: u.nombre, activo: u.activo),
  ];
  final out = <TurnoAuditado>[];
  // A10-05·b: índice fecha×franja construido UNA vez — antes
  // cada día×franja reescaneaba aperturas y cierres enteros
  // con toLowerCase() por fila. Una fila cae en cada cubo
  // cuya marca contiene, como en el escaneo original.
  Map<String, List<Map<String, dynamic>>> indexarTurnos(
      List<Map<String, dynamic>> filas, String campoFecha) {
    final idx = <String, List<Map<String, dynamic>>>{};
    for (final f in filas) {
      final turno = '${f['turno'] ?? ''}'.toLowerCase();
      for (final marca in const ['ma', 'tarde']) {
        if (turno.contains(marca)) {
          idx
              .putIfAbsent('${f[campoFecha] ?? ''}|$marca', () => [])
              .add(f);
        }
      }
    }
    return idx;
  }

  final aperturasIdx = indexarTurnos(aperturas, 'fecha_turno');
  final cierresIdx = indexarTurnos(cierres, 'fecha');
  // 1.28 (M4-A4/R1M4-A3): la iteración del período va en
  // UTC, como _diasDelPeriodo — con DateTime local + add de
  // 24 h, el día del cambio de hora de primavera quedaba
  // FUERA del período (amanecía a la 01:00 y `ultimo` a las
  // 00:00 lo daba por pasado) y el de otoño se procesaba
  // DOS veces con sus horas sumadas doble.
  var dia = DateTime.utc(desde.year, desde.month, desde.day);
  final ultimo = DateTime.utc(hasta.year, hasta.month, hasta.day);
  while (!dia.isAfter(ultimo)) {
    final fechaIso = isoFechaTurno(dia);
    for (final franja in const ['manana', 'tarde']) {
      final ventana = ventanaFranja(dia, franja);
      final progNombre = programadoEn(
          fecha: dia,
          franja: franja,
          patron: patron,
          excepciones: excepciones);
      final progId = progNombre == null
          ? null
          : resolverIdPorNombre(progNombre, records);
      final eraSuyo = progId != null && progId == persona.id;
      // Aperturas de ESTA persona en la fecha/franja (la fila ya
      // declara su franja; la identidad manda, no la hora — P3).
      final marca = franja == 'manana' ? 'ma' : 'tarde';
      final suyas = [
        for (final a in aperturasIdx['$fechaIso|$marca'] ?? const [])
          if (filaEsDePersona(a, persona)) a,
      ];
      final cierresSuyos = [
        for (final c in cierresIdx['$fechaIso|$marca'] ?? const [])
          if (filaEsDePersona(c, persona)) c,
      ];
      // 1.28 (M4-A4/M15): antes la franja sin ventana se
      // saltaba ANTES de mirar las aperturas — un turno REAL
      // de domingo o sábado tarde no contaba ni como día
      // trabajado. Ahora: sin ventana y sin actividad real
      // no hay nada que auditar; con apertura real, el turno
      // entra (su tardanza queda null: no hay ventana contra
      // la que medirla).
      if (suyas.isEmpty && !eraSuyo) continue;
      final ap = suyas.isEmpty ? null : suyas.first;
      // 1.28 (M4-A4/B15): el cierre que CORRESPONDE a la
      // apertura elegida (turno_id exacto, o fecha+franja+
      // actor), no «el primero que aparezca»; si ninguno
      // corresponde, el primero, como antes.
      Map<String, dynamic>? cierreSuyo;
      if (cierresSuyos.isNotEmpty) {
        cierreSuyo = ap == null
            ? cierresSuyos.first
            : (cierresSuyos
                    .where((c) => cierreCorrespondeApertura(c, ap))
                    .firstOrNull ??
                cierresSuyos.first);
      }
      final aperturaEn = _instante(ap?['hora_apertura']);
      int? tardanza;
      if (aperturaEn != null && ventana != null) {
        final inicio = DateTime(dia.year, dia.month, dia.day)
            .add(Duration(minutes: ventana.inicio));
        final dif = aperturaEn.difference(inicio).inMinutes;
        tardanza = dif > 0 ? dif : 0;
      }
      final cierreEn = _instante(cierreSuyo?['cerrado_en']);
      final duracionCruda =
          (aperturaEn != null && cierreEn != null)
              ? cierreEn.difference(aperturaEn).inMinutes
              : null;
      out.add(TurnoAuditado(
        fecha: dia,
        franja: franja,
        eraSuyo: eraSuyo,
        aperturaEn: aperturaEn,
        tardanzaMin: aperturaEn == null ? null : tardanza,
        // Sin ventana no se juzga la NO apertura (la franja
        // no opera ese día); con ventana, como siempre.
        noApertura:
            ventana != null && eraSuyo && suyas.isEmpty,
        cubrioFueraDePlan: !eraSuyo && suyas.isNotEmpty,
        cierreEn: cierreEn,
        // 1.28 (M4-A4/R3M4-H9): suelo 0 — un cierre anterior
        // a la apertura (datos sucios) daba duración
        // NEGATIVA que marcaba «corto» falso y restaba
        // horas del resumen.
        duracionMin: duracionCruda == null
            ? null
            : (duracionCruda < 0 ? 0 : duracionCruda),
        diferenciaArqueo: cierreSuyo == null
            ? null
            : _numTolerante(cierreSuyo['diferencia']),
      ));
    }
    dia = dia.add(const Duration(days: 1));
  }
  return out;
}

/// Bloque 2 — Dinero que movió (P3: cobros por registrado_por;
/// arqueos por cerrado_por; sin cruces por horas).
class DineroAuditado {
  int pagosMes = 0;
  double mensualEfectivo = 0;
  double mensualTransferencia = 0;
  int pagosDiarios = 0;
  double diarioTotal = 0;
  int ventasSuplementos = 0;
  double suplementosTotal = 0;
  int ventasDosis = 0;
  double dosisTotal = 0;
  double comisionDosis = 0;
  double pendienteGenerado = 0; // efectivo cobrado y aún no entregado
  double entregadoConfirmado = 0; // efectivo ya entregado al dueño
  int arqueos = 0;
  double diferenciaArqueos = 0; // suma con signo de SUS cierres

  double get totalCobrado =>
      mensualEfectivo +
      mensualTransferencia +
      diarioTotal +
      suplementosTotal +
      dosisTotal;
}

bool _enPeriodo(Map<String, dynamic> fila, String desde, String hasta) {
  final f = '${fila['fecha'] ?? ''}';
  return f.length >= 10 &&
      f.substring(0, 10).compareTo(desde) >= 0 &&
      f.substring(0, 10).compareTo(hasta) <= 0;
}

/// Yunque 2.34 (D-7): ¿el pago está anulado a efectos de
/// dinero? Réplica en línea de `esPagoAnulado` (negocio.dart)
/// — esta librería no importa negocio — con sus dos fuentes:
/// la marca del propio JSON y la anulación viva en la cola
/// de este teléfono ([anuladosEnCola], de
/// LocalDb.pagosAnuladosEnCola). Sin esto, la Auditoría de
/// persona sumaba como cobrado un pago ya anulado en el
/// teléfono (la superficie que Jc usa para juzgar a un
/// entrenador contaba dinero que no existía).
/// 1.39 (G11-09): ¿venta de suplemento al fiado SIN saldar?
/// No es dinero cobrado: queda fuera de los totales de la
/// Auditoría por Persona (misma regla que negocio.dart
/// `esFiadoPendienteVenta`; esta librería no importa negocio
/// y replica la forma tolerante con [_flagUno]).
bool _esFiadoSinSaldarAuditoria(Map<String, dynamic> v) {
  if (!_flagUno(v['es_fiado'])) return false;
  return !_flagUno(v['fiado_saldado']);
}

bool _pagoAnuladoAuditoria(
    Map<String, dynamic> p, Set<int> anuladosEnCola) {
  // F1E-01: mismo chequeo tolerante que el resto del
  // archivo (_flagUno acepta también el texto '1').
  if (_flagUno(p['anulado'])) return true;
  final id = p['id'];
  if (id is num) return anuladosEnCola.contains(id.toInt());
  if (id is String) {
    final n = int.tryParse(id);
    if (n != null) return anuladosEnCola.contains(n);
  }
  return false;
}

/// ¿Esta venta de suplemento CUENTA como cobro? (A10-13·b:
/// la regla — estado/claves de anulación, solo CUP y el
/// fiado sin saldar de G11-09 — vivía replicada en
/// auditarDineroPersona y en serieCobrosPorDia.)
bool _ventaSuplementoCuentaAuditoria(Map<String, dynamic> v) {
  if ('${v['estado'] ?? ''}' == 'anulada') return false;
  if (_flagUno(v['anulada']) || _flagUno(v['anulado'])) return false;
  final moneda = '${v['moneda'] ?? ''}';
  if (moneda.isNotEmpty && moneda != 'CUP') return false;
  if (_esFiadoSinSaldarAuditoria(v)) return false;
  return true;
}

DineroAuditado auditarDineroPersona({
  required PersonaApk persona,
  required String desdeIso,
  required String hastaIso,
  required List<Map<String, dynamic>> pagos,
  required List<Map<String, dynamic>> pagosDiarios,
  required List<Map<String, dynamic>> ventasSuplementos,
  required List<Map<String, dynamic>> ventasServicios,
  required List<Map<String, dynamic>> cierres,
  Set<int> anuladosEnCola = const {},
  // F1E-01: CAMPO-15 también en esta réplica — el dueño no
  // se entrega efectivo a sí mismo, así que su propio
  // efectivo nunca genera «pendiente a entregar».
  bool esDueno = false,
}) {
  final d = DineroAuditado();
  for (final p in pagos) {
    if (_pagoAnuladoAuditoria(p, anuladosEnCola)) continue;
    if (!_enPeriodo(p, desdeIso, hastaIso)) continue;
    if (!filaEsDePersona(p, persona)) continue;
    final monto = _numTolerante(p['monto']);
    d.pagosMes++;
    if ('${p['metodo']}' == 'transferencia') {
      d.mensualTransferencia += monto;
    } else {
      d.mensualEfectivo += monto;
      // «Pendiente a entregar»: solo el efectivo (las
      // transferencias van directo a la cuenta del dueño).
      if (_flagUno(p['entregado'])) {
        d.entregadoConfirmado += monto;
      } else if (!esDueno) {
        d.pendienteGenerado += monto;
      }
    }
  }
  for (final p in pagosDiarios) {
    if (!_enPeriodo(p, desdeIso, hastaIso)) continue;
    if (!filaEsDePersona(p, persona)) continue;
    d.pagosDiarios++;
    d.diarioTotal += _numTolerante(p['total']);
  }
  for (final v in ventasSuplementos) {
    if (!_enPeriodo(v, desdeIso, hastaIso)) continue;
    if (!filaEsDePersona(v, persona)) continue;
    // Argón P3#3: la columna es `precio` (no `precio_unitario`, que
    // es de servicio_ventas). La elegibilidad (anuladas, solo
    // CUP, fiado sin saldar de G11-09) es la compartida
    // _ventaSuplementoCuentaAuditoria (A10-13·b).
    if (!_ventaSuplementoCuentaAuditoria(v)) continue;
    d.ventasSuplementos++;
    d.suplementosTotal += _totalVentaSuplemento(v);
  }
  for (final v in ventasServicios) {
    if (!_enPeriodo(v, desdeIso, hastaIso)) continue;
    if (!filaEsDePersona(v, persona)) continue;
    if (_flagUno(v['casa'])) continue; // Casa no es dinero
    final cant = _numTolerante(v['cantidad']);
    // 1.39 (G11-09, segunda pata): el reverso de dosis
    // (cantidad negativa) también descuenta el CONTEO de
    // ventas, no solo el importe.
    d.ventasDosis += cant >= 0 ? 1 : -1;
    d.dosisTotal += _numTolerante(v['precio_unitario']) * cant;
    d.comisionDosis += _numTolerante(v['comision_unitaria']) * cant;
  }
  for (final c in cierres) {
    if (!_enPeriodo(c, desdeIso, hastaIso)) continue;
    if (!filaEsDePersona(c, persona)) continue;
    d.arqueos++;
    d.diferenciaArqueos += _numTolerante(c['diferencia']);
  }
  return d;
}

/// Bloque 5 — Resumen del período.
class ResumenAuditoria {
  final int diasTrabajados;
  final int horasRealesMin;
  final double totalCobrado;
  final int accionesSensibles;
  final int anomalias;
  const ResumenAuditoria({
    required this.diasTrabajados,
    required this.horasRealesMin,
    required this.totalCobrado,
    required this.accionesSensibles,
    required this.anomalias,
  });
}

ResumenAuditoria resumirAuditoria({
  required List<TurnoAuditado> turnos,
  required DineroAuditado dinero,
  required int accionesSensibles,
}) {
  final dias = <String>{};
  var minutos = 0;
  var anomalias = 0;
  for (final t in turnos) {
    if (t.aperturaEn != null) dias.add(isoFechaTurno(t.fecha));
    if (t.duracionMin != null) minutos += t.duracionMin!;
    if (t.noApertura || t.tarde || t.corto) anomalias++;
  }
  if (dinero.diferenciaArqueos != 0) anomalias++;
  return ResumenAuditoria(
    diasTrabajados: dias.length,
    horasRealesMin: minutos,
    totalCobrado: dinero.totalCobrado,
    accionesSensibles: accionesSensibles,
    anomalias: anomalias,
  );
}

/// 1.25 T115: el período en fecha LEGIBLE («1 nov →
/// 30 nov 2026»), en vez del ISO crudo. Si cruza de año,
/// el año va en los dos lados.
String textoPeriodoLegible(String desdeIso, String hastaIso) {
  const meses = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun',
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];
  String una(String iso, {required bool conAno}) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    final base = '${d.day} ${meses[d.month - 1]}';
    return conAno ? '$base ${d.year}' : base;
  }

  final a = DateTime.tryParse(desdeIso);
  final b = DateTime.tryParse(hastaIso);
  if (a == null || b == null) return '$desdeIso → $hastaIso';
  if (desdeIso == hastaIso) return una(desdeIso, conAno: true);
  final cruzaAno = a.year != b.year;
  return '${una(desdeIso, conAno: cruzaAno)} → ${una(hastaIso, conAno: true)}';
}

/// Los días del período como filas {fecha, total: 0}
/// listas para rellenar (el formato del componente de
/// barras diarias).
List<Map<String, dynamic>> _diasDelPeriodo(
    String desdeIso, String hastaIso) {
  final a = DateTime.tryParse(desdeIso);
  final b = DateTime.tryParse(hastaIso);
  if (a == null || b == null) return const [];
  final out = <Map<String, dynamic>>[];
  var d = DateTime.utc(a.year, a.month, a.day);
  final fin = DateTime.utc(b.year, b.month, b.day);
  while (!d.isAfter(fin)) {
    out.add({'fecha': isoFechaTurno(d), 'total': 0});
    d = d.add(const Duration(days: 1));
  }
  return out;
}

/// 1.25 T115: minutos trabajados por día del período
/// (la serie del mini-gráfico; suma mañana y tarde).
List<Map<String, dynamic>> serieMinutosPorDia({
  required List<TurnoAuditado> turnos,
  required String desdeIso,
  required String hastaIso,
}) {
  final dias = _diasDelPeriodo(desdeIso, hastaIso);
  final porFecha = {for (final d in dias) '${d['fecha']}': d};
  for (final t in turnos) {
    if (t.duracionMin == null) continue;
    final fila = porFecha[isoFechaTurno(t.fecha)];
    if (fila != null) {
      fila['total'] = (fila['total'] as int) + t.duracionMin!;
    }
  }
  return dias;
}

/// 1.25 T115: cobros por día del período (CUP), con
/// LAS MISMAS reglas de auditarDineroPersona (mensual
/// + diario + suplementos sin anuladas ni otra moneda
/// + dosis sin Casa). Precisión (autoauditoría 1.25):
/// la serie acumula en double y redondea POR DÍA; con
/// montos enteros (el caso real en CUP) la suma de la
/// serie ES el total del resumen; con fraccionarios,
/// puede diferir en menos de medio peso por día.
List<Map<String, dynamic>> serieCobrosPorDia({
  required PersonaApk persona,
  required String desdeIso,
  required String hastaIso,
  required List<Map<String, dynamic>> pagos,
  required List<Map<String, dynamic>> pagosDiarios,
  required List<Map<String, dynamic>> ventasSuplementos,
  required List<Map<String, dynamic>> ventasServicios,
  Set<int> anuladosEnCola = const {},
}) {
  final dias = _diasDelPeriodo(desdeIso, hastaIso);
  // Autoauditoría 1.25: se acumula en double y se
  // redondea una sola vez POR DÍA (antes: por fila).
  final sumas = <String, double>{};
  void suma(Map<String, dynamic> fila, double monto) {
    if (!_enPeriodo(fila, desdeIso, hastaIso)) return;
    if (!filaEsDePersona(fila, persona)) return;
    final fecha = '${fila['fecha'] ?? ''}'.substring(0, 10);
    sumas[fecha] = (sumas[fecha] ?? 0) + monto;
  }

  for (final p in pagos) {
    // Yunque 2.34 (D-7): la serie promete «las mismas reglas
    // de auditarDineroPersona»: el pago anulado tampoco suma
    // aquí (antes sumaba en las DOS superficies).
    if (_pagoAnuladoAuditoria(p, anuladosEnCola)) continue;
    suma(p, _numTolerante(p['monto']));
  }
  for (final p in pagosDiarios) {
    suma(p, _numTolerante(p['total']));
  }
  for (final v in ventasSuplementos) {
    // A10-13·b: la misma elegibilidad compartida — el fiado
    // sin saldar (G11-09) tampoco pinta el gráfico diario.
    if (!_ventaSuplementoCuentaAuditoria(v)) continue;
    suma(v, _totalVentaSuplemento(v));
  }
  for (final v in ventasServicios) {
    if (_flagUno(v['casa'])) continue;
    final cant = _numTolerante(v['cantidad']);
    suma(v, _numTolerante(v['precio_unitario']) * cant);
  }
  for (final d in dias) {
    d['total'] = (sumas['${d['fecha']}'] ?? 0).round();
  }
  return dias;
}

/// P2 — Texto de cobertura del espejo de aperturas: se decide
/// contra la ventana GLOBAL sincronizada (fecha más vieja del
/// espejo), nunca por las filas de la persona.
String? avisoCoberturaAperturas({
  required String desdeIso,
  required String? minFechaEspejo,
}) {
  if (minFechaEspejo == null) {
    return 'Sin datos de aperturas en el espejo de este teléfono: '
        'sincroniza para auditar turnos.';
  }
  if (desdeIso.compareTo(minFechaEspejo) < 0) {
    return 'El espejo de aperturas de este teléfono llega hasta '
        '$minFechaEspejo: los días anteriores no tienen datos de '
        'aperturas (no significa que no se trabajara).';
  }
  return null;
}
