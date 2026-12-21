/// Adelantos a entrenadores (v1.8.0, diseño + Argón A1–A4).
///
/// Libro de eventos SIN saldos editables: registros (monto > 0) y
/// reversos (monto < 0 con reverso_de). Todo lo demás se deriva:
/// el libro corrido agrupa por `mes_nomina` (A1: fijado por el
/// servidor al crear; un mes liquidado nunca se reescribe) y
/// arrastra la deuda cuando los adelantos superan lo devengado.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'localdb.dart';
import 'nomina_calc.dart';
import 'sync.dart';
import 'tiempo.dart';

/// 1.39 (G-A-26): respaldo real de una liquidación de
/// nómina que `nominaLiquidada` da por hecha: confirmada
/// (espejo u op aplicada), solo en cola de este teléfono
/// (pendienteSync) o inexistente. La UI rotula distinto
/// cada caso: encolado no es hecho.
enum EstadoLiquidacionNomina { noLiquidada, pendienteSync, confirmada }

/// Un mes del libro corrido de un entrenador.
class MesLibroAdelantos {
  final String mes; // 'YYYY-MM'
  final double bruto;
  final double comisiones;
  final double bonos; // #2 (Argón nómina): bonos del mes, parte
  // de la capacidad: un adelanto cubierto por un bono NO genera
  // deuda saliente (antes el libro no los veía y la deuda era
  // fantasma).
  final double adelantos; // suma con signo del mes (por mes_nomina)
  final double deudaEntrante;
  final List<Map<String, dynamic>> items;
  const MesLibroAdelantos({
    required this.mes,
    required this.bruto,
    required this.comisiones,
    this.bonos = 0,
    required this.adelantos,
    required this.deudaEntrante,
    required this.items,
  });

  /// Lo devengado del mes (bruto + comisiones + bonos).
  double get devengado => bruto + comisiones + bonos;

  /// Neto a pagar: devengado − adelantos − deuda entrante.
  /// Negativo = queda deuda (se paga 0).
  double get neto => devengado - adelantos - deudaEntrante;
  double get aPagar => neto > 0 ? neto : 0;
  double get deudaSaliente => neto < 0 ? -neto : 0;
}

/// Libro corrido: un MesLibro por mes desde el primer mes con
/// datos (evento, bruto o comisión) hasta [hastaMes] inclusive.
/// La deuda se arrastra mes a mes aunque un mes no tenga datos
/// (si hay deuda viva, los meses intermedios aparecen con su
/// deuda entrante para que la cadena sea auditable; sin deuda y
/// sin datos, el mes se omite).
List<MesLibroAdelantos> libroAdelantos({
  required List<Map<String, dynamic>> eventos,
  required Map<String, double> brutoPorMes,
  required Map<String, double> comisionesPorMes,
  Map<String, double> bonosPorMes = const {},
  required String hastaMes,
}) {
  final porMes = <String, List<Map<String, dynamic>>>{};
  for (final e in eventos) {
    final mes = '${e['mes_nomina'] ?? ''}';
    if (mes.length != 7) continue;
    (porMes[mes] ??= []).add(e);
  }
  final meses = <String>{
    ...porMes.keys,
    ...brutoPorMes.keys,
    ...comisionesPorMes.keys,
    ...bonosPorMes.keys,
    hastaMes,
  }.where((m) => m.compareTo(hastaMes) <= 0).toList()
    ..sort();
  if (meses.isEmpty) return const [];
  final out = <MesLibroAdelantos>[];
  var deuda = 0.0;
  var mes = meses.first;
  while (mes.compareTo(hastaMes) <= 0) {
    final items = porMes[mes] ?? const <Map<String, dynamic>>[];
    // 1.39 (Argón M5-01, BLOQUEANTE): un adelanto con la
    // anulación AÚN EN COLA en este teléfono (la marca
    // `anulacion_pendiente` que eventosDe pone sobre la fila)
    // ya NO entra en el sumatorio del mes: la gaveta lo
    // excluye al instante (overlay.anuladosEnCola) y el
    // servidor lo anulará al aplicar la op; contarlo aquí
    // dejaba el neto de nómina por debajo de lo debido y, al
    // liquidar en esa ventana, el snapshot nacía congelando
    // el descuento fantasma. La FILA sigue en `items` (la UI
    // la muestra con su marca «anulación en curso…»): solo
    // sale del sumatorio.
    final adelantos = items.fold<double>(
        0,
        (s, e) =>
            s +
            ((e['anulacion_pendiente'] == 1 ||
                    e['anulacion_pendiente'] == true)
                ? 0.0
                // 1.39 (Argón M5-14): monto tolerante de la
                // casa (un monto en texto valía 0 con el cast).
                : (NominaCalc.montoTolerante(e['monto']) ?? 0)));
    final bruto = brutoPorMes[mes] ?? 0;
    final comisiones = comisionesPorMes[mes] ?? 0;
    final bonos = bonosPorMes[mes] ?? 0;
    // 20×20 T5 · M08-04: el mes final NO se fuerza. La
    // propia doc de esta función manda omitir el mes sin
    // deuda y sin datos; forzarlo por ser `hastaMes`
    // pintaba una fila en cero que la casa prohíbe («filas
    // en cero no aparecen»). Si el mes en curso tiene
    // datos, deuda o importes, entra por esas causas; si
    // no, el libro simplemente no lo trae y cada lector
    // usa su ausencia (nunca un MesLibro inventado).
    if (items.isNotEmpty ||
        bruto != 0 ||
        comisiones != 0 ||
        bonos != 0 ||
        deuda != 0) {
      final libro = MesLibroAdelantos(
        mes: mes,
        bruto: bruto,
        comisiones: comisiones,
        bonos: bonos,
        adelantos: adelantos,
        deudaEntrante: deuda,
        items: items,
      );
      out.add(libro);
      deuda = libro.deudaSaliente;
    }
    mes = mesSiguiente(mes);
  }
  return out;
}

/// Suma neta de los adelantos VIVOS que descuentan de la gaveta
/// de [telegramId] (panel 1.8.0, Claude): espejo (en_pendiente=1)
/// + las ops registrar_adelanto AÚN encoladas en ESTE teléfono
/// (caja_turno + efectivo + descuenta_a == telegramId), sin
/// duplicar las que ya bajaron al espejo (se cruzan por op_uuid),
/// − las anulaciones encoladas cuyo original sigue pendiente en
/// el espejo. Los reversos del espejo netan solos (monto < 0).
/// Overlay de la cola sobre el espejo de adelantos: correcciones
/// de origen encoladas (la última manda, por adelanto_id) y el
/// conjunto de adelantos con anulación encolada. Lo comparten la
/// SUMA del pendiente (sumaAdelantosPendientes) y la selección de
/// ids al confirmar una entrega (idsPendientesEntrega): ambas
/// deben decidir con el origen EFECTIVO, no con el del espejo
/// (Argón Dinero #5; Panel final 1.21, Terra por Zen).
/// F1D-17: flag tolerante unico (1/true/'1' = si).
bool flagToleranteF1D(Object? v) =>
    v == 1 || v == true || v == '1' || v == 'true';

({Map<int, Map<String, dynamic>> correcciones, Set<int> anuladosEnCola})
    overlayAdelantosEnCola(List<Map<String, dynamic>> opsPendientes) {
  final correcciones = <int, Map<String, dynamic>>{};
  final anuladosEnCola = <int>{};
  for (final op in opsPendientes) {
    final tipo = '${op['tipo']}';
    if (tipo != 'corregir_origen_adelanto' &&
        tipo != 'anular_adelanto') {
      continue;
    }
    try {
      final p = jsonDecode(op['payload'] as String)
          as Map<String, dynamic>;
      final id = SyncEngine.enteroTolerante(p['adelanto_id']);
      if (id == null) continue;
      if (tipo == 'corregir_origen_adelanto') {
        correcciones[id] = p;
      } else {
        anuladosEnCola.add(id);
      }
    } catch (_) {}
  }
  return (correcciones: correcciones, anuladosEnCola: anuladosEnCola);
}

/// (M2-A A2/A4) Adelantos del ESPEJO que descuentan de la
/// gaveta de [telegramId] según la foto completa (espejo +
/// cola): UNA sola decisión por fila, compartida por el monto
/// ([sumaAdelantosPendientes]) y por la lista de ids de la
/// liquidación (`idsPendienteArqueo` en negocio.dart). Antes la
/// lista leía el espejo CRUDO sin overlay y el par
/// (monto_esperado, op_ids) no cuadraba con la fórmula que el
/// servidor verifica al aplicar `liquidar_caja`:
/// - Anulado en cola → fuera (neto cero en ambas lecturas; el
///   servidor aplica la anulación antes que la liquidación por
///   orden de cola, así que tampoco lo resta allá).
/// - Con corrección en cola manda el origen NUEVO (Argón
///   Dinero #5): descuenta solo si pasa a (o sigue en)
///   caja_turno+efectivo y la gaveta es la de este entrenador
///   (descuenta_a de la corrección; si no viene, el del propio
///   adelanto, como hace el servidor — que al aplicar la
///   liquidación ya aplicó la corrección).
/// - Sin corrección: la gaveta cruda del espejo (el servidor
///   solo fija descuenta_a en adelantos caja_turno+efectivo).
List<({int id, double monto})> adelantosEspejoQueDescuentan({
  required List<Map<String, dynamic>> espejo,
  required List<Map<String, dynamic>> opsPendientes,
  required int telegramId,
  required int? Function(Object?) normalizarTid,
}) {
  final overlay = overlayAdelantosEnCola(opsPendientes);
  final out = <({int id, double monto})>[];
  for (final a in espejo) {
    if (!flagToleranteF1D(a['en_pendiente'])) continue;
    final id = SyncEngine.enteroTolerante(a['id']);
    if (id == null) continue;
    if (overlay.anuladosEnCola.contains(id)) continue;
    final corr = overlay.correcciones[id];
    if (corr != null) {
      final nuevoOrigen = '${corr['nuevo_origen'] ?? ''}';
      final gaveta =
          normalizarTid(corr['descuenta_a'] ?? a['descuenta_a']);
      if (nuevoOrigen == 'caja_turno' &&
          '${a['metodo'] ?? 'efectivo'}' == 'efectivo' &&
          gaveta == telegramId) {
        out.add((id: id, monto: NominaCalc.montoTolerante(a['monto']) ?? 0));
      }
      continue;
    }
    if (normalizarTid(a['descuenta_a']) == telegramId) {
      out.add((id: id, monto: NominaCalc.montoTolerante(a['monto']) ?? 0));
    }
  }
  return out;
}

double sumaAdelantosPendientes({
  required List<Map<String, dynamic>> espejo,
  required List<Map<String, dynamic>> opsPendientes,
  required int telegramId,
  required int? Function(Object?) normalizarTid,
  bool incluirRegistrosEnCola = true,
}) {
  // Parte de espejo: la decisión compartida de
  // [adelantosEspejoQueDescuentan]. (M2-A A4) Una anulación
  // encolada neta la fila a cero CON o SIN corrección: antes la
  // rama de corrección sumaba por la gaveta NUEVA y la rama de
  // anulación restaba por la VIEJA — con ambas ops en cola, un
  // entrenador descontaba de menos y otro de más (fantasma).
  var total = adelantosEspejoQueDescuentan(
    espejo: espejo,
    opsPendientes: opsPendientes,
    telegramId: telegramId,
    normalizarTid: normalizarTid,
  ).fold<double>(0, (s, e) => s + e.monto);
  if (!incluirRegistrosEnCola) return total;
  // Registros aún sin espejo (solo existen como op en cola).
  final uuidsEspejo = <String>{
    for (final a in espejo)
      if (a['op_uuid'] != null) '${a['op_uuid']}',
  };
  for (final op in opsPendientes) {
    if ('${op['tipo']}' != 'registrar_adelanto') continue;
    Map<String, dynamic> payload;
    try {
      payload = jsonDecode(op['payload'] as String)
          as Map<String, dynamic>;
    } catch (_) {
      continue;
    }
    final uuid = op['op_uuid'] ?? op['uuid'];
    if (uuid != null && uuidsEspejo.contains('$uuid')) continue;
    // LÍMITE CONOCIDO (auditoría 1.21 B-13): un registro anulado
    // antes de sincronizar no se netea aquí (la anulación
    // referencia el id de servidor, que aún no existe): el
    // pendiente queda sobreestimado hasta que el ciclo de sync
    // espeja ambas ops (ventana de un ciclo, mismo teléfono).
    if ('${payload['origen'] ?? 'caja_turno'}' == 'caja_turno' &&
        '${payload['metodo'] ?? 'efectivo'}' == 'efectivo' &&
        normalizarTid(payload['descuenta_a']) == telegramId) {
      total += NominaCalc.montoTolerante(payload['monto']) ?? 0;
    }
  }
  return total;
}

/// Servicio de adelantos: espejo + ops pendientes (este teléfono)
/// y acciones (solo dueño en el servidor; la UI también gatea).
class AdelantosService {
  AdelantosService._();
  static final AdelantosService instance = AdelantosService._();
  final LocalDb _db = LocalDb.instance;

  /// Eventos de un entrenador (por user_id APK): espejo + los
  /// registrar_adelanto aún pendientes de ESTE teléfono (con
  /// id == null = provisionales) y la marca de anulación
  /// pendiente sobre su original.
  /// Corrección panel 1.12: además de la llave APK, se acepta
  /// el telegram_id del entrenador. Los adelantos F3 aprobados
  /// llevan como clave el telegram_id autenticado (el servidor
  /// no puede resolver el id APK desde telegram_id), así que sin
  /// este segundo criterio no aparecían en su libro de nómina.
  Future<List<Map<String, dynamic>>> eventosDe(String entrenadorId,
      {int? telegramId}) async {
    final espejoCompleto = await _db.allMirror('adelantos');
    // FIN-09 de Argón (1.20): uuids ya espejados, para no
    // duplicar el provisional si el pull bajó el adelanto y la
    // op aún figura en pendingOps (ventana push→pull). Es el
    // mismo cruce que ya hacía sumaAdelantosPendientes.
    final uuidsEspejo = <String>{
      for (final a in espejoCompleto)
        if (a['op_uuid'] != null) '${a['op_uuid']}',
    };
    final filas = [
      for (final a in espejoCompleto)
        if ('${a['entrenador']}' == entrenadorId ||
            (telegramId != null &&
                LocalDb.normalizarTelegramId(
                        a['entrenador_telegram_id']) ==
                    telegramId))
          a,
    ];
    // 1.49 (A9a-10): anulaciones y correcciones en cola salen
    // de overlayAdelantosEnCola (la construcción compartida
    // de este archivo: misma decodificación, último payload
    // manda en correcciones, ids tolerantes) en vez de
    // re-decodificarlas aquí; este bucle solo añade los
    // registrar_adelanto provisionales.
    final opsLectura = await _db.pendingOpsLectura();
    final overlay = overlayAdelantosEnCola(opsLectura);
    final anulacionesPendientes = overlay.anuladosEnCola;
    final correccionesPendientes = overlay.correcciones;
    // 1.49 (A9a-01): las fuentes de «mes liquidado» se leen
    // UNA vez para todas las estimaciones de esta pasada
    // (antes cada provisional pagaba espejo + cola + ops del
    // tipo por cada mes del bucle de rodado de
    // _mesEstimadoAdelanto).
    final espejoLiq = await _db.allMirror('nomina_liquidada');
    final opsPendientesLiq = await _db.pendingOps();
    final opsLiquidarLiq = await _db.opsDeTipo('liquidar_nomina');
    for (final op in opsLectura) {
      if (op['tipo'] != 'registrar_adelanto') continue;
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if ('${p['entrenador']}' == entrenadorId &&
            '${p['entrenador']}' == entrenadorId &&
            !uuidsEspejo.contains('${op['op_uuid']}')) {
          filas.add({
            'id': null,
            'entrenador': entrenadorId,
            'entrenador_nombre': p['entrenador_nombre'],
            'monto': p['monto'],
            'fecha': p['fecha'],
            // Estimación local del mes_nomina: el servidor lo
            // fija al aplicar (puede diferir si el mes ya está
            // liquidado; el espejo manda al sincronizar).
            // Argón Dinero #9: si ESE mes ya está liquidado para
            // este entrenador, el servidor lo rueda al siguiente:
            // la estimación local hace lo mismo, para que el
            // provisional no «caiga» en un mes cerrado (donde la
            // UI ofrecería anular/corregir contra la guarda).
            'mes_nomina': _mesEstimadoAdelanto(
                '${p['fecha']}'.substring(0, 7), entrenadorId,
                espejo: espejoLiq,
                opsPendientes: opsPendientesLiq,
                opsLiquidar: opsLiquidarLiq),
            'nota': p['nota'],
            'metodo': p['metodo'],
            'origen': p['origen'],
            'pendiente': 1,
          });
        }
      } catch (_) {}
    }
    for (final f in filas) {
      final id = SyncEngine.enteroTolerante(f['id']);
      if (id != null && anulacionesPendientes.contains(id)) {
        f['anulacion_pendiente'] = 1;
      }
      final corr = id == null ? null : correccionesPendientes[id];
      if (corr != null) {
        f['origen_corregido_pendiente'] = 1;
        f['origen'] = '${corr['nuevo_origen'] ?? f['origen'] ?? ''}';
        if (corr['descuenta_a'] != null) {
          f['descuenta_a'] = corr['descuenta_a'];
        }
      }
    }
    filas.sort((a, b) =>
        '${a['fecha']}'.compareTo('${b['fecha']}'));
    return filas;
  }

  /// Mes de nómina estimado para un adelanto provisional:
  /// el de su fecha, rodado al siguiente si ya está liquidado
  /// para el entrenador (Argón Dinero #9; espejo del servidor).
  /// 1.49 (A9a-01): síncrono sobre las fuentes ya leídas por
  /// [eventosDe] — el bucle de rodado ya no relee espejo y
  /// cola por cada mes.
  String _mesEstimadoAdelanto(
    String mesFecha,
    String entrenadorId, {
    required List<Map<String, dynamic>> espejo,
    required List<Map<String, dynamic>> opsPendientes,
    required List<Map<String, dynamic>> opsLiquidar,
  }) {
    // F1D-18: rodar en bucle hasta un mes NO liquidado.
    var mes = mesFecha;
    var guard = 0;
    while (
        _liquidadaEnFuentes(mes, entrenadorId,
                espejo: espejo,
                opsPendientes: opsPendientes,
                opsLiquidar: opsLiquidar) &&
            guard < 36) {
      mes = mesSiguiente(mes);
      guard++;
    }
    return mes;
  }

  /// ¿El mes ya está liquidado para el entrenador? (espejo o la
  /// op pendiente de este teléfono).
  Future<bool> nominaLiquidada(
      String mes, String entrenadorId) async {
    return _liquidadaEnFuentes(mes, entrenadorId,
        espejo: await _db.allMirror('nomina_liquidada'),
        opsPendientes: await _db.pendingOps(),
        opsLiquidar: await _db.opsDeTipo('liquidar_nomina'));
  }

  /// 1.49 (A9a-01): el juicio de [nominaLiquidada] sobre
  /// fuentes YA leídas, para quien consulta muchos meses o
  /// muchos provisionales de una pasada (eventosDe y su
  /// rodado): las tres lecturas (espejo, cola y ops del tipo)
  /// se hacen una sola vez y cada consulta es memoria.
  bool _liquidadaEnFuentes(
    String mes,
    String entrenadorId, {
    required List<Map<String, dynamic>> espejo,
    required List<Map<String, dynamic>> opsPendientes,
    required List<Map<String, dynamic>> opsLiquidar,
  }) {
    // 1.14 (D17): la liquidación puede venir keyada por id APK/UID
    // o consultarse por telegram_id (adelantos aprobados guardan
    // el telegram_id como `entrenador`). Se compara por ambas
    // columnas, en espejo y en ops pendientes.
    bool coincide(Map<String, dynamic> fila) =>
        _coincideMesEntrenadorTexto(fila, mes, entrenadorId);
    for (final l in espejo) {
      if (coincide(l)) return true;
    }
    for (final op in opsPendientes) {
      if (op['tipo'] != 'liquidar_nomina') continue;
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if (coincide(p)) return true;
      } catch (_) {}
    }
    // T22 (1.20): también cuentan las ops ya APLICADAS (el
    // servidor aceptó la liquidación pero el espejo aún no
    // bajó: en esa ventana el botón «Marcar como pagada»
    // reaparecía). opsDeTipo trae pendiente/enviada/aplicada.
    for (final op in opsLiquidar) {
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if (coincide(p)) return true;
      } catch (_) {}
    }
    return false;
  }

  /// 1.39 (G-A-26): clasifica el respaldo REAL de una
  /// liquidación que [nominaLiquidada] da por hecha. PURO.
  ///
  /// [nominaLiquidada] devuelve true también por la op aún
  /// en cola de ESTE teléfono (pendiente/enviada/error): eso
  /// sirve para las guardas (no anular adelantos de un mes
  /// que se está liquidando), pero la UI lo pintaba como
  /// hecho consumado («Nómina pagada ✓») con la op sin
  /// aplicar en el servidor. Aquí se distingue:
  /// - [EstadoLiquidacionNomina.confirmada]: la fila ya está
  ///   en el espejo `nomina_liquidada` o la op consta
  ///   `aplicada` (el servidor la aceptó).
  /// - [EstadoLiquidacionNomina.pendienteSync]: solo la
  ///   sostiene una op en cola de este teléfono.
  /// - [EstadoLiquidacionNomina.noLiquidada]: nada.
  static EstadoLiquidacionNomina clasificarLiquidacionNomina({
    required bool enEspejo,
    required Iterable<String> estadosOps,
  }) {
    if (enEspejo) return EstadoLiquidacionNomina.confirmada;
    var enCola = false;
    for (final e in estadosOps) {
      if (e == 'aplicada') return EstadoLiquidacionNomina.confirmada;
      if (e == 'pendiente' || e == 'enviada' || e == 'error') {
        enCola = true;
      }
    }
    return enCola
        ? EstadoLiquidacionNomina.pendienteSync
        : EstadoLiquidacionNomina.noLiquidada;
  }

  /// 1.39 (G-A-26): el respaldo real de la liquidación de
  /// [mes] para [entrenadorId], con la misma coincidencia
  /// por id APK o telegram_id que [nominaLiquidada].
  Future<EstadoLiquidacionNomina> estadoLiquidacionNomina(
      String mes, String entrenadorId) async {
    bool coincide(Map<String, dynamic> fila) =>
        _coincideMesEntrenadorTexto(fila, mes, entrenadorId);
    var enEspejo = false;
    for (final l in await _db.allMirror('nomina_liquidada')) {
      if (coincide(l)) {
        enEspejo = true;
        break;
      }
    }
    final estados = <String>[];
    // opsDeTipo trae pendiente/enviada/aplicada; pendingOps
    // añade el estado 'error' (la op sigue en este teléfono).
    for (final op in await _db.opsDeTipo('liquidar_nomina')) {
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if (coincide(p)) estados.add('${op['estado'] ?? ''}');
      } catch (_) {}
    }
    for (final op in await _db.pendingOps()) {
      if (op['tipo'] != 'liquidar_nomina') continue;
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if (coincide(p)) estados.add('${op['estado'] ?? ''}');
      } catch (_) {}
    }
    return clasificarLiquidacionNomina(
        enEspejo: enEspejo, estadosOps: estados);
  }

  Future<void> _queueYEmpujar(String tipo, Map<String, dynamic> payload,
      {String? opUuid}) async {
    await _db.queueOp(
      // 1.50 A9a-23: op_uuid del intento si el llamador lo
      // trae (reintentos del mismo intento deduplican).
      opUuid: opUuid ?? const Uuid().v4(),
      tipo: tipo,
      payload: payload,
    );
    // 1.23 (auditoría extra P3): sin await — el push puede tardar
    // (red lenta) y congelaba la UI que llamó a registrar.
    // Delta panel M2: vía el helper compartido, que consume el
    // error asíncrono (el try/catch de antes no lo veía).
    SyncEngine.instance.pushEnSegundoPlano();
  }

  Future<void> registrar({
    required String entrenadorId,
    required String entrenadorNombre,
    required int? entrenadorTelegramId,
    required int monto,
    required DateTime fecha,
    String? nota,
    required String metodo,
    required String origen,
    int? descuentaA,
    // 1.50 A9a-23: uuid del intento de guardado.
    String? opUuidIntento,
  }) async {
    // 1.27 (resguardo del caso del puente 2026-10-26): si
    // la foto de usuarios llegó sin el id del entrenador,
    // la op nacía con entrenador='' y el servidor la
    // rechazaba («entrenador requerido») mientras la UI
    // anunciaba «Adelanto registrado». Se corta ANTES de
    // encolar, con el motivo en claro: nada de falsos
    // registrados.
    if (entrenadorId.trim().isEmpty) {
      throw StateError(
          'Falta el identificador de $entrenadorNombre: '
          'sincroniza la app y vuelve a intentarlo. '
          'El adelanto NO se registró.');
    }
    // Espejo de la regla del servidor (Terra 1.8.0): un
    // adelanto en efectivo desde la caja del turno SIN
    // gaveta quedaría huérfano (en_pendiente=1 que
    // ninguna consulta ve) y la op se rechaza; mejor
    // avisar aquí que encolarla muerta.
    if (origen == 'caja_turno' &&
        metodo == 'efectivo' &&
        (descuentaA == null || descuentaA <= 0)) {
      throw StateError(
          'Falta la gaveta del turno: sin el identificador '
          'del entrenador de turno no se puede registrar '
          'un adelanto en efectivo desde la caja. '
          'El adelanto NO se registró.');
    }
    final f = '${fecha.year.toString().padLeft(4, '0')}-'
        '${fecha.month.toString().padLeft(2, '0')}-'
        '${fecha.day.toString().padLeft(2, '0')}';
    return _queueYEmpujar('registrar_adelanto', opUuid: opUuidIntento, {
      'entrenador': entrenadorId,
      'entrenador_nombre': entrenadorNombre,
      'entrenador_telegram_id': entrenadorTelegramId,
      'monto': monto,
      'fecha': f,
      'nota': (nota != null && nota.trim().isNotEmpty)
          ? nota.trim()
          : null,
      'metodo': metodo,
      'origen': origen,
      'descuenta_a': origen == 'caja_turno' ? descuentaA : null,
    });
  }

  /// Anula un adelanto (solo dueño en el servidor).
  ///
  /// Fase A 2026-10-25 (M1): si el mes de nómina de ese adelanto
  /// ya está liquidado para su entrenador, se RECHAZA antes de
  /// encolar (la misma fuente de verdad que usa la UI:
  /// [nominaLiquidada], espejo `nomina_liquidada` + op
  /// `liquidar_nomina` pendiente). Sin entrenador/mes explícitos,
  /// se buscan en el espejo por id; si no se encuentran (fila
  /// provisional o espejo incompleto), se deja pasar: el servidor
  /// es la última guarda y la UI ya oculta el botón cuando sabe
  /// que el mes está liquidado.
  Future<void> anular(int adelantoId,
      {String? entrenadorId, String? mesNomina}) async {
    var ent = entrenadorId;
    var mes = mesNomina;
    String? _otraIdentidadF1D;
    if (ent == null || mes == null) {
      for (final a in await _db.allMirror('adelantos')) {
        // (M2-A A4) id tolerante: una fila con el id como texto
        // reventaba el cast duro con un TypeError crudo.
        if (SyncEngine.enteroTolerante(a['id']) == adelantoId) {
          ent ??= '${a['entrenador'] ?? a['entrenador_telegram_id'] ?? ''}';
          // F1D-10: guardar TAMBIEN la otra identidad de la fila.
          final otra = '${a['entrenador_telegram_id'] ?? ''}';
          if (otra.isNotEmpty && otra != ent) _otraIdentidadF1D = otra;
          final m = '${a['mes_nomina'] ?? ''}';
          if (mes == null && m.length == 7) mes = m;
          break;
        }
      }
    }
    if (ent != null &&
        ent.isNotEmpty &&
        mes != null &&
        (await nominaLiquidada(mes, ent) ||
            (_otraIdentidadF1D != null &&
                await nominaLiquidada(mes, _otraIdentidadF1D!)))) {
      throw StateError(
          'La nómina de $mes ya está liquidada: no se puede anular '
          'este adelanto.');
    }
    return _queueYEmpujar('anular_adelanto', {'adelanto_id': adelantoId});
  }

  /// W3 (1.20): corrige el origen de un adelanto (solo dueño
  /// en el servidor). Misma guarda previa que [anular]: si el
  /// mes de nómina ya está liquidado, se rechaza antes de
  /// encolar. [descuentaA] solo aplica al pasar a caja_turno;
  /// si es null, el servidor usa al entrenador del adelanto.
  /// Sin edición optimista del espejo: el cambio se ve al
  /// sincronizar, igual que la anulación.
  Future<void> corregirOrigen(int adelantoId,
      {required String nuevoOrigen,
      int? descuentaA,
      String? entrenadorId,
      String? mesNomina}) async {
    var ent = entrenadorId;
    var mes = mesNomina;
    String? _otraIdentidadF1D;
    // (M2-A A4) La fila del espejo se busca SIEMPRE (no solo si
    // faltan entrenador/mes): hace falta su método para la
    // guarda G2 de abajo. Id tolerante como en [anular].
    String? metodoFila;
    for (final a in await _db.allMirror('adelantos')) {
      if (SyncEngine.enteroTolerante(a['id']) == adelantoId) {
        metodoFila = '${a['metodo'] ?? 'efectivo'}';
        ent ??= '${a['entrenador'] ?? a['entrenador_telegram_id'] ?? ''}';
        final otra = '${a['entrenador_telegram_id'] ?? ''}';
        if (otra.isNotEmpty && otra != ent) _otraIdentidadF1D = otra;
        final m = '${a['mes_nomina'] ?? ''}';
        if (mes == null && m.length == 7) mes = m;
        break;
      }
    }
    if (ent != null &&
        ent.isNotEmpty &&
        mes != null &&
        (await nominaLiquidada(mes, ent) ||
            (_otraIdentidadF1D != null &&
                await nominaLiquidada(mes, _otraIdentidadF1D!)))) {
      throw StateError(
          'La nómina de $mes ya está liquidada: no se puede '
          'corregir el origen de este adelanto.');
    }
    // (M2-A A4) Guarda G2, la misma de [registrar]: corregir a
    // caja_turno un adelanto en efectivo SIN gaveta válida
    // recreaba el huérfano invisible (en_pendiente=1 que
    // ninguna consulta ve) que registrar() ya corta: el payload
    // omite descuenta_a si es null y el elegido en el diálogo
    // puede no tener telegram_id en la foto. Si la fila no está
    // en el espejo no se puede saber el método y manda el
    // servidor, como en el resto de guardas de esta clase.
    if (nuevoOrigen == 'caja_turno' &&
        metodoFila == 'efectivo' &&
        (descuentaA == null || descuentaA <= 0)) {
      throw StateError(
          'Falta la gaveta del turno: sin el identificador '
          'del entrenador de turno no se puede pasar '
          'un adelanto en efectivo a la caja. '
          'El origen NO se corrigió.');
    }
    return _queueYEmpujar('corregir_origen_adelanto', {
      'adelanto_id': adelantoId,
      'nuevo_origen': nuevoOrigen,
      if (descuentaA != null) 'descuenta_a': descuentaA,
    });
  }

  Future<void> liquidarNomina({
    required String mes,
    required String entrenadorId,
    required String entrenadorNombre,
    int? entrenadorTelegramId,
    // #3 (Argón nómina): foto de tarifa y neto al liquidar, para
    // que la historia no cambie si la tarifa cambia después.
    double? tarifaPorCliente,
    double? neto,
    // T22 (1.20): desglose completo de la foto (lo que el
    // entrenador verá al confirmar su recepción).
    double? base,
    double? bonos,
    double? comisiones,
    double? adelantos,
    double? deudaEntrante,
  }) async {
      // F1D-18: validacion en el sumidero, como registrar.
      if (entrenadorId.trim().isEmpty) {
        throw StateError('Falta el identificador del entrenador.');
      }
      if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(mes)) {
        throw StateError('Mes de nomina no valido: $mes');
      }
      for (final v in [tarifaPorCliente, neto, base, bonos, comisiones, adelantos, deudaEntrante]) {
        if (v != null && (!v.isFinite || v < 0)) {
          throw StateError('Importe de liquidacion no valido.');
        }
      }
      return _queueYEmpujar('liquidar_nomina', {
        'mes': mes,
        'entrenador': entrenadorId,
        'entrenador_nombre': entrenadorNombre,
        // 1.14 (D17): el servidor guarda el telegram_id en la
        // liquidación para que el chequeo de mes liquidado
        // funcione también desde la vía de aprobación (que solo
        // conoce el telegram_id).
        if (entrenadorTelegramId != null)
          'entrenador_telegram_id': entrenadorTelegramId,
        if (tarifaPorCliente != null)
          'tarifa_por_cliente': tarifaPorCliente,
        if (neto != null) 'neto': neto,
        if (base != null) 'base': base,
        if (bonos != null) 'bonos': bonos,
        if (comisiones != null) 'comisiones': comisiones,
        if (adelantos != null) 'adelantos': adelantos,
        if (deudaEntrante != null) 'deuda_entrante': deudaEntrante,
      });
  }

  /// 1.49 (A9a-09): coincidencia mes/entrenador en modo
  /// TEXTO, ÚNICA definición: la que usaban las clausuras
  /// idénticas de _liquidadaEnFuentes y de
  /// estadoLiquidacionNomina (comparación de texto cruda
  /// contra entrenador y entrenador_telegram_id, SIN
  /// normalizar). No confundir con [_coincideEntrenador],
  /// que normaliza el telegram_id y lo compara como entero:
  /// ese modo legado por texto se preserva tal cual.
  static bool _coincideMesEntrenadorTexto(
          Map<String, dynamic> fila, String mes, String entrenadorId) =>
      '${fila['mes']}' == mes &&
      ('${fila['entrenador']}' == entrenadorId ||
          '${fila['entrenador_telegram_id']}' == entrenadorId);

  /// T22 (1.20): coincidencia de una fila de nómina (espejo u
  /// op) con un entrenador, por id APK o por telegram_id.
  bool _coincideEntrenador(Map<String, dynamic> fila, String mes,
      String entrenadorId, int? telegramId) {
    if ('${fila['mes']}' != mes) return false;
    if ('${fila['entrenador']}' == entrenadorId) return true;
    final tid = LocalDb.normalizarTelegramId(
        fila['entrenador_telegram_id']);
    return telegramId != null && tid == telegramId;
  }

  /// T22 (1.20): la foto de liquidación de un mes (espejo
  /// nomina_liquidada_snapshot), o null si aún no bajó.
  ///
  /// Autoauditoría 1.22 #1 (2026-11-03): si el espejo aún no
  /// la trae, manda la op `liquidar_nomina` de ESTE teléfono
  /// (pendiente/enviada/aplicada): su payload lleva la misma
  /// foto (base/bonos/comisiones/tarifa) que se encoló al
  /// liquidar. Sin esto, tras liquidar OFFLINE el libro del
  /// mes seguía con tarifa y conteo VIVOS hasta que el
  /// snapshot bajara por pull (en campo esa ventana duró
  /// ~2,5 h el 2026-11-02): nominaLiquidada() ya reconocía la
  /// liquidación en la cola, pero N-5 no la veía y un cambio
  /// de tarifa en la ventana reescribía el mes cerrado en
  /// pantalla, en Mi Nómina y en el Excel.
  Future<Map<String, dynamic>?> snapshotNomina(String mes,
      {required String entrenadorId, int? telegramId}) async {
    return _snapshotEnFuentes(mes,
        entrenadorId: entrenadorId,
        telegramId: telegramId,
        espejo: await _db.allMirror('nomina_liquidada_snapshot'),
        opsLiquidar: await _db.opsDeTipo('liquidar_nomina',
            estados: const [
              'pendiente',
              'enviada',
              'aplicada',
              'error'
            ]));
  }

  /// 1.49 (A9a-01): la búsqueda de [snapshotNomina] sobre
  /// fuentes YA leídas — [aplicarFotosLibro] consulta un mes
  /// tras otro y antes pagaba el espejo de fotos y las ops de
  /// liquidación POR MES.
  Map<String, dynamic>? _snapshotEnFuentes(
    String mes, {
    required String entrenadorId,
    int? telegramId,
    required List<Map<String, dynamic>> espejo,
    required List<Map<String, dynamic>> opsLiquidar,
  }) {
    for (final s in espejo) {
      if (_coincideEntrenador(s, mes, entrenadorId, telegramId)) {
        return s;
      }
    }
    for (final op in opsLiquidar) {
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if (_coincideEntrenador(p, mes, entrenadorId, telegramId)) {
          return p;
        }
      } catch (_) {}
    }
    return null;
  }

  /// 1.32 (H-DIN-1, cerrojo (b) del Corte A): los importes de
  /// una foto de liquidación, extraídos con UNA sola regla para
  /// todas las pantallas (tarjeta de Nómina, foto del cierre,
  /// libro). Una foto SIN importes —las filas legadas del
  /// servidor traen base/neto/tarifa en NULL— NO es una foto de
  /// ceros: devuelve null y el llamador conserva su cálculo
  /// vivo, como manda la regla N-5 («sin snapshot legible no se
  /// inventa la foto»). Antes, la foto del cierre convertía
  /// esos NULL en 0 con `?? 0` y un mes liquidado se enseñaba
  /// con todas las cifras a cero. Con importes, los componentes
  /// ausentes valen 0 (una liquidación sin bonos trae la clave
  /// en null porque no hubo bonos, no porque falte el dato) y
  /// solo `base`/`tarifa`/`neto` pueden quedar null (fotos
  /// viejas que solo guardaron parte).
  static ({
    double? base,
    double? tarifa,
    double bonos,
    double comisiones,
    double adelantos,
    double deudaEntrante,
    double? neto,
  })? importesDeFotoLiquidacion(Map<String, dynamic>? snap) {
    if (snap == null) return null;
    double? n(String k) {
      final v = snap[k];
      if (v is num) return v.toDouble();
      return double.tryParse('${v ?? ''}');
    }

    final base = n('base');
    final neto = n('neto');
    if (base == null && neto == null) return null;
    return (
      base: base,
      tarifa: n('tarifa_por_cliente'),
      bonos: n('bonos') ?? 0,
      comisiones: n('comisiones') ?? 0,
      adelantos: n('adelantos') ?? 0,
      deudaEntrante: n('deuda_entrante') ?? 0,
      neto: neto,
    );
  }

  /// N-5 (1.22): aplica las fotos de liquidación a los mapas
  /// de un libro de adelantos en construcción. Para cada mes
  /// con snapshot de ESTE entrenador, bruto/bonos/comisiones
  /// salen de la FOTO (congelados al liquidar), no del cálculo
  /// vivo: antes, un cambio de tarifa reescribía los meses ya
  /// pagados y el arrastre de la cadena inventaba una deuda
  /// que nunca existió. La foto sin `base` (legado) cae a
  /// conteo × tarifa de la propia foto.
  Future<void> aplicarFotosLibro({
    required Map<String, double> brutoPorMes,
    required Map<String, double> comisionesPorMes,
    required Map<String, double> bonosPorMes,
    required Map<String, int> conteoPorMes,
    required String entrenadorId,
    int? telegramId,
  }) async {
    final meses = <String>{
      ...brutoPorMes.keys,
      ...comisionesPorMes.keys,
      ...bonosPorMes.keys,
    };
    // 1.49 (A9a-01): las fuentes de la foto se leen UNA vez
    // para todos los meses del libro (antes, espejo de fotos
    // + ops de liquidación por cada mes vía snapshotNomina).
    final espejoFotos =
        await _db.allMirror('nomina_liquidada_snapshot');
    final opsLiquidarFotos = await _db.opsDeTipo(
        'liquidar_nomina',
        estados: const ['pendiente', 'enviada', 'aplicada', 'error']);
    for (final mes in meses) {
      final snap = _snapshotEnFuentes(mes,
          entrenadorId: entrenadorId,
          telegramId: telegramId,
          espejo: espejoFotos,
          opsLiquidar: opsLiquidarFotos);
      if (snap == null) continue;
      // 1.36 H-C2 (136-807): la lectura de la foto pasa
      // por el lector tolerante ÚNICO (importesDeFoto-
      // Liquidacion acepta texto además de num): una foto
      // con importes serializados como texto ya no se
      // salta en silencio dejando el cálculo vivo.
      final imp = importesDeFotoLiquidacion(snap);
      if (imp == null) continue;
      final base = imp.base;
      final tarifaFoto = imp.tarifa;
      if (base != null) {
        brutoPorMes[mes] = base;
      } else if (tarifaFoto != null && conteoPorMes[mes] != null) {
        brutoPorMes[mes] = conteoPorMes[mes]! * tarifaFoto;
      }
      // Bonos/comisiones solo pisan el cálculo si la foto
      // TRAE la clave (la semántica previa de salto).
      if (snap.containsKey('bonos')) bonosPorMes[mes] = imp.bonos;
      if (snap.containsKey('comisiones')) {
        comisionesPorMes[mes] = imp.comisiones;
      }
    }
  }

  /// T22 (1.20): la confirmación de recepción de un mes: la
  /// fila del espejo, o una marca local si la op ya salió de
  /// este teléfono (pendiente/enviada/aplicada) y el espejo
  /// aún no bajó. Null si no hay confirmación.
  Future<Map<String, dynamic>?> confirmacionNomina(String mes,
      {required String entrenadorId, int? telegramId}) async {
    for (final c in await _db.allMirror('nomina_confirmaciones')) {
      if (_coincideEntrenador(c, mes, entrenadorId, telegramId)) {
        return c;
      }
    }
    for (final op
        in await _db.opsDeTipo('nomina_confirmar_recepcion', estados: const ['pendiente','enviada','aplicada','error'])) {
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        if (_coincideEntrenador(p, mes, entrenadorId, telegramId)) {
          return {'mes': mes, 'local': true};
        }
      } catch (_) {}
    }
    return null;
  }

  /// T22 (1.20): el entrenador confirma que recibió su
  /// nómina del mes (el servidor exige que sea él mismo y
  /// que el mes esté liquidado).
  Future<void> confirmarRecepcionNomina({
    required String mes,
    required String entrenadorId,
    required String entrenadorNombre,
    int? entrenadorTelegramId,
  }) async {
      if (entrenadorId.trim().isEmpty) {
        throw StateError('Falta el identificador del entrenador.');
      }
      if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(mes)) {
        throw StateError('Mes de nomina no valido: $mes');
      }
      return _queueYEmpujar('nomina_confirmar_recepcion', {
        'mes': mes,
        'entrenador': entrenadorId,
        'entrenador_nombre': entrenadorNombre,
        if (entrenadorTelegramId != null)
          'entrenador_telegram_id': entrenadorTelegramId,
      });
  }

  /// El mes en curso ('YYYY-MM') en hora de La Habana.
  static String mesActual() {
    final h = ahoraHabana();
    return '${h.year.toString().padLeft(4, '0')}-'
        '${h.month.toString().padLeft(2, '0')}';
  }
}
