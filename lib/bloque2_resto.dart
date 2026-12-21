/// Bloque 2 RESTO (1.11.0): G2 + C + F + H del Panel.
///
/// Veredicto de Argón AMARILLO 2026-10-24 (adenda del diseño, 6 ajustes
/// obligatorios + ajuste 7 del núcleo para G2). Reglas que rigen todo:
///
/// - C1 liquida por DELTA: la op guarda `monto_entregado` exacto y el
///   pendiente es siempre una resta acumulada. NUNCA pendiente = 0.
///   Contablemente es un movimiento propio de custodia
///   (`entrega_efectivo_dueno`): no es gasto, no va a la bolsa de
///   adelantos de nómina, no toca C5 ni C2/C3.
///   Implementación (ver [pendienteDeltaC1]): el pendiente vigente se
///   calcula como `pendienteEntrega()` (espejo sin marcar + cola local
///   − adelantos de gaveta, la regla vigente) MENOS las entregas C1
///   registradas en el libro local `entregas_efectivo`. En el instante
///   de la transición el libro está vacío y el resultado es EXACTO al
///   pendiente viejo: las entregas viejas ya están reflejadas porque
///   sus filas quedaron marcadas entregado=1 y no suman en
///   `pendienteEntrega()`. Un cobro offline que llega DESPUÉS de
///   liquidar suma limpio (entra sin marcar) y nunca se descuenta
///   dos veces (cada entrega resta una sola vez, por su op_uuid).
/// - C5 suma TRANSACCIONES reales del rango (monto congelado de cada
///   fila), nunca el estado actual del cliente. Plus es línea propia.
/// - C6 es la ÚNICA fuente de precios que alimenta a
///   `calcularPrecioCobro()` (vía `preciosVigentes()` → meta ajustes).
///   H1 NO duplica formularios: enlaza a C6 y solo edita métodos
///   aceptados y textos base. Los cambios rigen hacia adelante: C1,
///   C2 y C5 leen montos congelados, nunca recalculan.
/// - G2: entrenadores solo crean «solo para mí»; solo el dueño crea,
///   edita o activa para otros; anti-duplicado con
///   `recordatorio_disparos_log` (PK triple); los masivos se disparan
///   SOLO en el teléfono del dueño (o vía `disparado_en_fecha_habana`
///   sincronizado).
/// - F3: sin «Descartar» para ops de datos. Descarte directo solo
///   para fotos huérfanas de ops rechazadas (regla G5).
/// - F5: «Re-descargar tabla espejo» BLOQUEADA con cola pendiente.
/// - H5: copia en frío con wal_checkpoint previo, solo .db, sin
///   fotos, con aviso fijo y contador de pendientes.
/// - H2: visor de solo lectura + «Copiar resumen en Markdown». La app
///   JAMÁS escribe el archivo maestro.
library;

import 'dart:async';
import 'dart:convert';

import 'package:sqflite/sqflite.dart' show DatabaseException;
import 'package:uuid/uuid.dart';

import 'auth.dart';
import 'localdb.dart';
import 'negocio.dart'
    show
        pendienteEntrega,
        pendienteEntregaUsd,
        contribucionLibroC1,
        idsCubiertosLibroC1,
        entregaC1Anulada,
        entregaC1Anulable,
        filaRecogidaExactaAplicada,
        adelantosEnPendiente,
        idsLiquidados,
        esPendiente,
        esPagoAnulado,
        esPagoCasa,
        esPagoDiarioEfectivo,
        fechaNacDeCarnet,
        ventasSuplementosCup,
        ventasSuplementosUsd,
        esVentaSuplementoAnulada,
        esVentaSuplementoTransferencia,
        esFiadoPendienteVenta,
        totalVentaCup,
        totalVentaUsd,
        fmtMontoConMoneda;
import 'invitados.dart' as invitados_svc;
import 'sis_admin.dart';
import 'sync.dart' show SyncEngine;
import 'tipos_pago.dart'
    show
        blobTiposConPrecioMenores,
        flagAjusteTolerante,
        montoAjusteTolerante;
import 'tiempo.dart';

// ---------------------------------------------------------------------------
// C1 — Arqueo de entrega de efectivo (delta)
// ---------------------------------------------------------------------------

/// Tipo de op nuevo de C1 (CHECK de sync_ops en la 1.11.0).
const String kTipoOpLiquidarEntrega = 'liquidar_entrega_efectivo';

/// Tipo de op de la anulación de una recogida C1 (1.37
/// H4-B1: CHECK de sync_ops pasa a 104; SOLO dueño).
const String kTipoOpAnularEntrega = 'anular_entrega_efectivo';

/// Tipo de op nuevo de C6/H1 (CHECK de sync_ops en la 1.11.0).
const String kTipoOpActualizarConfigGym = 'actualizar_config_gym';

/// Tipos de op nuevos de G2 (CHECK de sync_ops en la 1.11.0).
const String kTipoOpUpsertRecordatorio = 'upsert_recordatorio_config';
const String kTipoOpDeleteRecordatorio = 'delete_recordatorio_config';

/// Pendiente tras restar entregas C1 ya registradas.
///
/// [pendienteActual] es el pendiente vigente (espejo sin marcar +
/// cola local − adelantos de gaveta, según `pendienteEntrega()`).
/// [entregasRegistradas] es la suma del libro `entregas_efectivo`.
/// Nunca baja de 0: una entrega no puede entregar más de lo que
/// había pendiente en el momento de confirmarse (la pantalla lo
/// valida antes; esto es el seguro aritmético).
double pendienteTrasEntregas(double pendienteActual, double entregas) {
  final r = pendienteActual - entregas;
  return r < 0 ? 0 : r;
}

/// Payload de la op C1. El servidor la aplica como movimiento propio
/// de custodia `entrega_efectivo_dueno` (otra vía: handler del bot).
Map<String, dynamic> payloadLiquidarEntrega({
  required int entrenadorTelegramId,
  required double montoEntregado,
  required String fechaHoraHabana,
  required int autorDuenoId,
  Map<String, List<int>>? opIds,
  double? restoSinIds,
  // 1.15 (H4): recogida anticipada: el dueño registra efectivo antes
  // de que los pagos existan en su teléfono (el entrenador aún no
  // sincronizó). El servidor solo salta la validación de pendiente
  // cuando viene esta marca explícita; el resto de validaciones
  // (monto == marcado + resto, ids válidos) sigue intacto.
  bool? anticipada,
  // 1.38 (recogida USD): moneda de la recogida. El contrato del
  // servidor la acepta opcional (ausente = 'CUP'); la app la
  // manda siempre que la conoce, para que la op diga su moneda
  // sin depender del defecto. Con 'USD', el servidor valida
  // contra el pendiente USD y solo admite ids de ventas USD.
  String? moneda,
}) =>
    {
      'entrenador_id': entrenadorTelegramId,
      'monto_entregado': montoEntregado,
      'fecha_hora_havana': fechaHoraHabana,
      'autor_dueno_id': autorDuenoId,
      'movimiento': 'entrega_efectivo_dueno',
      // 1.15-turnos: libro con marca (ids + resto). Sin opIds, el
      // servidor aplica el legado (libro sin marca).
      if (opIds != null) 'op_ids': opIds,
      if (restoSinIds != null) 'resto_sin_ids': restoSinIds,
      if (anticipada == true) 'anticipada': true,
      if (moneda != null) 'moneda': moneda,
    };

/// Payload de la op de anulación de una recogida C1
/// (1.37 H4-B1). El servidor contrasta entrenador y monto
/// contra su libro y revierte SOLO si la recogida no fue
/// consumida por un cierre posterior; si lo fue, rechaza
/// con el motivo y la app restaura la fila local desde el
/// espejo (ver SyncEngine).
Map<String, dynamic> payloadAnularEntrega({
  required String entregaOpUuid,
  required int entrenadorTelegramId,
  required double montoEntregado,
  required String fechaHoraHabana,
  required int autorDuenoId,
  // 1.38 (recogida USD): moneda de la recogida anulada, leída
  // de su fila del libro. El servidor la contrasta con la de
  // su fila: si no coincide, rechaza («la moneda no coincide
  // con la recogida registrada») — mandar la de la fila es
  // además el seguro contra anular por la moneda equivocada.
  String? moneda,
}) =>
    {
      'entrega_op_uuid': entregaOpUuid,
      'entrenador_id': entrenadorTelegramId,
      'monto_entregado': montoEntregado,
      'fecha_hora_havana': fechaHoraHabana,
      'autor_dueno_id': autorDuenoId,
      if (moneda != null) 'moneda': moneda,
    };

/// PURO (testeable sin BD): fusiona el libro local de entregas C1
/// con el espejo bajado (sync_entregas_efectivo, Fase A 2026-10-25).
/// La llave es op_uuid en ambos lados (la fila optimista local y
/// la del servidor llevan el mismo op_uuid, así que no se duplica);
/// el espejo gana por op_uuid. Así una entrega registrada en otro
/// teléfono descuenta también aquí.
///
/// Excepción (1.37 H4-B1): si la fila LOCAL está en forma
/// ANULADA y la del espejo aún no, gana la local — la
/// anulación es una op del dueño cuyo efecto local es
/// inmediato (como el registro es local primero). El
/// veredicto del servidor lo resuelve: si aplica, el
/// espejo baja anulado; si rechaza o la op se descarta,
/// la fila local se restaura desde el espejo y la sombra
/// termina (ver LocalDb.restaurarEntregaEfectivoDesdeEspejo
/// y el embudo resolverEfectosOpMuerta).
List<Map<String, dynamic>> fusionarEntregasEfectivo(
    List<Map<String, dynamic>> locales,
    List<Map<String, dynamic>> espejo) {
  final porUuid = <String, Map<String, dynamic>>{};
  for (final l in locales) {
    porUuid['${l['op_uuid']}'] = Map<String, dynamic>.from(l);
  }
  for (final e in espejo) {
    final uuid = '${e['op_uuid'] ?? e['id'] ?? ''}';
    if (uuid.isEmpty) continue;
    final localPrevia = porUuid[uuid];
    if (localPrevia != null &&
        entregaC1Anulada(localPrevia) &&
        !entregaC1Anulada(e)) {
      continue;
    }
    porUuid[uuid] = {
      'op_uuid': uuid,
      'entrenador_telegram_id':
          LocalDb.normalizarTelegramId(e['entrenador_telegram_id']),
      'monto_entregado': (e['monto_entregado'] as num?)?.toDouble() ?? 0,
      'fecha_habana': '${e['fecha_habana'] ?? ''}',
      'autor_dueno_id': e['autor_dueno_id'],
      'movimiento': e['movimiento'],
      'creada_ts': '${e['creada_ts'] ?? ''}',
      // 1.15-turnos: el espejo trae las columnas del libro con marca.
      'op_ids_json': e['op_ids_json'],
      'resto_sin_ids': e['resto_sin_ids'],
      // 1.38 (recogida USD): la fila fusionada conserva la
      // moneda del espejo, normalizada (sin clave = 'CUP').
      'moneda': LocalDb.monedaDe(e),
    };
  }
  return porUuid.values.toList();
}

/// Libro local + espejo fusionados para un entrenador. Si el espejo
/// aún no existe (BD de test mínima), se lee solo lo local.
Future<List<Map<String, dynamic>>> _entregasFusionadas(
    int telegramId) async {
  final d = await LocalDb.instance.db;
  final locales = await d.query('entregas_efectivo',
      where: 'entrenador_telegram_id = ?', whereArgs: [telegramId]);
  List<Map<String, dynamic>> espejo = const [];
  try {
    // ARGON-USD-APP (espejo USD): la fusión lee los DOS
    // espejos — las recogidas USD de otros dispositivos
    // viven en la gemela.
    // A2-05·C: lectura filtrada por entrenador (antes se
    // barrían los dos espejos enteros para filtrar aquí).
    final todas =
        await LocalDb.instance.allMirrorEntregasDe(telegramId);
    espejo = [
      for (final e in todas)
        if (LocalDb.normalizarTelegramId(e['entrenador_telegram_id']) ==
            telegramId)
          e,
    ];
  } catch (e) {
    // 1.50 (A2-22·C, ADJ-150-07): solo la tabla ausente (BD
    // mínima) equivale a espejo vacío; un fallo real de BD se
    // PROPAGA — el dinero no se calcula en silencio solo con
    // el libro local.
    if (e is! DatabaseException ||
        !'$e'.toLowerCase().contains('no such table')) {
      rethrow;
    }
  }
  return fusionarEntregasEfectivo(
      locales.map((r) => Map<String, dynamic>.from(r)).toList(), espejo);
}

/// Suma de entregas C1 registradas en el libro local para un entrenador.
/// 1.15-turnos (mecanismo único): es la contribución con marca de
/// negocio.contribucionLibroC1 (resto + ids aún sin marcar; las
/// filas viejas sin ids restan su monto entero).
/// OJO (auditoría 1.22 #1): pendienteEntrega YA resta esta
/// contribución por dentro; restarla otra vez del canónico es
/// la doble resta que aquí se corrigió. Queda como consulta
/// informativa del libro, no como paso del cálculo.
Future<double> entregasEfectivoRegistradas(int telegramId) =>
    contribucionLibroC1(telegramId);

/// Pendiente delta C1 de un entrenador: EL pendiente canónico
/// (pendienteEntrega), que desde la caza Dinero #1 de la 1.21
/// YA resta la contribución del libro C1 no reflejada en el
/// espejo (contribucionLibroC1).
///
/// Autoauditoría 1.22 #1 (2026-11-03) — DOBLE RESTA corregida:
/// esta función restaba entregasEfectivoRegistradas (que ES
/// contribucionLibroC1) por segunda vez. Con pagos 2000+1500 y
/// una entrega C1 que cubre el de 2000 aún sin marcar, el
/// canónico dice 1500 y el delta decía 0: la tarjeta del Arqueo
/// C1 y su Liquidar negaban un pendiente real, y
/// registrarEntregaEfectivo validaba contra ese 0. La resta
/// única vive en pendienteEntrega/pendienteArqueo (invariante
/// triple de la pieza 2); el delta es ese mismo número.
Future<double> pendienteDeltaC1(int telegramId) =>
    pendienteEntrega(telegramId);

/// Historial de entregas C1 del libro local (más recientes primero).
Future<List<Map<String, dynamic>>> historialEntregasC1(
    int telegramId) async {
  final filas = await _entregasFusionadas(telegramId);
  filas.sort(
      (a, b) => '${b['creada_ts']}'.compareTo('${a['creada_ts']}'));
  return filas;
}

/// 1.38 (ARGON-137 A1): ¿el entrenador tiene una recogida
/// exacta ya aplicada y aún anulable? Ver
/// filaRecogidaExactaAplicada (negocio.dart). La usa
/// «Pendiente a recoger» para no perder la tarjeta — y
/// con ella el botón «Anular recogida» — cuando la
/// contribución del libro cae a 0 tras aplicarse.
Future<bool> tieneRecogidaExactaAplicada(int telegramId) async {
  final liquidados = await idsLiquidados(telegramId);
  for (final f in await historialEntregasC1(telegramId)) {
    if (filaRecogidaExactaAplicada(f, liquidados: liquidados)) {
      return true;
    }
  }
  return false;
}

/// 1.38 (ARGON-137 A2): ¿la confirmación DIRECTA de la
/// entrega (confirmarEntregaPorIds, la de Mi Caja) está
/// bloqueada para este entrenador? Esa vía marca los
/// pagos entregados pero NO consume el resto del libro
/// C1 ni salda los adelantos de la gaveta: con una
/// recogida anticipada viva (resto ≠ 0) o adelantos
/// pendientes, confirmar por ahí dejaba el resto intacto
/// y «Recogido sin aplicar» reaparecía como crédito
/// fantasma sin pagos que lo cubran. La vía buena es el
/// Arqueo, que sí consume el libro — es la guarda H11 de
/// «Pendiente a recoger» (1.26.1), ahora compartida.
/// 1.39 (Argón H-05): el resto se juzga SOLO en la
/// moneda de la entrega que se confirma ([moneda], CUP
/// por defecto: la vía directa de Mi Caja es la de los
/// pagos CUP). El historial fusiona los dos libros y,
/// sin el filtro, una recogida anticipada USD bloqueaba
/// para siempre la confirmación directa CUP aunque el
/// entrenador no tuviera ni un resto en CUP.
Future<({bool bloqueado, bool porAdelantos})>
    bloqueoConfirmarEntregaDirecta(int trainerId,
        {String moneda = 'CUP'}) async {
  final adelantos = await adelantosEnPendiente(trainerId);
  if (adelantos > 0.01) {
    return (bloqueado: true, porAdelantos: true);
  }
  // La moneda se normaliza a la entrada, con el
  // criterio de la casa (solo 'USD' exacto es USD).
  final monedaFiltro =
      moneda.trim().toUpperCase() == 'USD' ? 'USD' : 'CUP';
  var resto = 0.0;
  for (final f in await historialEntregasC1(trainerId)) {
    if (LocalDb.monedaDe(f) != monedaFiltro) continue;
    resto += (f['resto_sin_ids'] as num?)?.toDouble() ?? 0;
  }
  return (bloqueado: resto.abs() > 0.01, porAdelantos: false);
}

/// 1.37 (H4): telegram_ids con ALGUNA fila en el libro C1
/// (local + espejo fusionados por op_uuid). Sirve para
/// encontrar al entrenador que SOLO tiene recogida
/// registrada — sin pagos en la lista de pendientes —:
/// su exceso «recogido sin aplicar» no puede depender de
/// que aparezca en la lista por otra vía.
Future<List<int>> entrenadoresConEntregasC1() async {
  final d = await LocalDb.instance.db;
  final locales = await d.query('entregas_efectivo');
  List<Map<String, dynamic>> espejo = const [];
  try {
    espejo = await LocalDb.instance.allMirrorEntregas();
  } catch (e) {
    // 1.50 (A2-22·C, ADJ-150-07): idem _entregasFusionadas —
    // tabla ausente = espejo vacío; el resto se propaga.
    if (e is! DatabaseException ||
        !'$e'.toLowerCase().contains('no such table')) {
      rethrow;
    }
  }
  final fusion = fusionarEntregasEfectivo(
      locales.map((r) => Map<String, dynamic>.from(r)).toList(),
      espejo);
  final tids = <int>{};
  for (final e in fusion) {
    final t =
        LocalDb.normalizarTelegramId(e['entrenador_telegram_id']);
    if (t != null && t > 0) tids.add(t);
  }
  return tids.toList();
}

/// Registra una entrega C1 (solo dueño): libro local + op
/// `liquidar_entrega_efectivo` en UNA transacción, y push en segundo
/// plano. Lanza si no es dueño, si el monto no es positivo o si
/// supera el pendiente vigente (con 0.01 de tolerancia por redondeo).
/// Panel 1.15 (Terra BLOQUEANTE, R4): cadena que serializa las
/// liquidaciones de efectivo. La validación del pendiente ocurre
/// FUERA de la transacción de escritura (leer por mirror dentro de
/// una transacción sqflite es deadlock), así que dos llamadas
/// concurrentes leían el mismo pendiente y ambas registraban la
/// entrega completa. La cadena cubre leer-validar-escribir; el
/// push posterior queda fuera (la op ya está encolada). Global y
/// no por entrenador: liquidar es solo del dueño, infrecuente, y
/// la serialización total es estrictamente más segura.
Future<void> _turnoLiquidacion = Future.value();

Future<T> _enSerieLiquidacion<T>(Future<T> Function() trabajo) {
  // CORRECCIÓN (test R4 lo demostró): el enlace a la cadena DEBE
  // ser síncrono, ANTES de cualquier await. La versión anterior
  // hacía `await _turnoLiquidacion` primero: dos llamadas en el
  // mismo bloque síncrono capturaban la misma Future ya
  // completada y ambas entraban a la vez (el test mostró libro=2).
  // Aquí leer la cola anterior e instalar la nueva es síncrono:
  // el segundo llamador queda encadenado detrás del primero.
  // whenComplete completa el turno aunque el trabajo falle, para
  // que un error no atasque la cadena; el error lo recibe solo el
  // llamador que lo produjo (el turno se completa normal).
  final anterior = _turnoLiquidacion;
  final turno = Completer<void>();
  _turnoLiquidacion = turno.future;
  return anterior.then((_) => trabajo()).whenComplete(turno.complete);
}

/// DIN2-1-02 (1.49): ¿ya hay en cola una entrega C1
/// del MISMO entrenador, moneda y monto? Devuelve su
/// op_uuid. Es la red local de idempotencia del
/// reintento tras muerte del proceso: la fila del
/// libro y su op nacen en la misma transacción, así
/// que una op en cola con la misma identidad ES la
/// entrega ya registrada, no una segunda recogida.
/// (La deduplicación en servidor por op_uuid ya se
/// verificó en la 1.48; la clave intent_uuid de
/// servidor queda fuera de este árbol.)
Future<String?> entregaC1EnColaIdentica({
  required int entrenadorTelegramId,
  required String moneda,
  required double montoEntregado,
}) async {
  final monedaNorm = moneda.trim().toUpperCase();
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    if ('${op['tipo']}' != kTipoOpLiquidarEntrega) continue;
    try {
      final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      if (LocalDb.normalizarTelegramId(p['entrenador_id']) !=
          entrenadorTelegramId) {
        continue;
      }
      final m = '${p['moneda'] ?? 'CUP'}'.trim().toUpperCase();
      if (m != monedaNorm) continue;
      final monto = (p['monto_entregado'] as num?)?.toDouble();
      if (monto == null || (monto - montoEntregado).abs() > 0.005) {
        continue;
      }
      final uuid = '${op['op_uuid'] ?? ''}';
      if (uuid.isNotEmpty) return uuid;
    } catch (_) {}
  }
  return null;
}

Future<String> registrarEntregaEfectivo({
  required int entrenadorTelegramId,
  required double montoEntregado,
  required int autorDuenoId,
  // 1.15 (H4): recogida anticipada. Si es true y el monto supera el
  // pendiente visible (el entrenador aún no sincronizó esos pagos),
  // se registra igual y se marca 'anticipada' en la op: el servidor
  // salta SOLO la validación de pendiente. Sin esto, el dueño no
  // podría registrar efectivo que tiene en la mano antes de que los
  // pagos existan en su teléfono. Con false (defecto), la validación
  // de siempre: el monto no puede superar el pendiente.
  bool permitirAnticipada = false,
  // 1.38 (recogida USD): moneda de la recogida. En 'USD' la
  // cadena es el espejo exacto de la CUP: valida contra el
  // pendiente USD, compone el FIFO SOLO con ventas de
  // suplementos USD y la fila del libro nace en USD. Las
  // monedas nunca se mezclan en ningún paso.
  String moneda = 'CUP',
}) =>
    _enSerieLiquidacion(() => _registrarEntregaEfectivoImpl(
          entrenadorTelegramId: entrenadorTelegramId,
          montoEntregado: montoEntregado,
          autorDuenoId: autorDuenoId,
          permitirAnticipada: permitirAnticipada,
          moneda: moneda,
        ));

/// A2-13·C: la elegibilidad BASE compartida de las cuatro
/// fuentes de candidatos de la entrega (id presente y ni
/// cubierto por el libro ni ya liquidado): antes repetida
/// literal en cada fuente. Los predicados propios de cada
/// fuente (método, entregado, anulación, casa…) se siguen
/// aplicando en su sitio, en el mismo orden.
bool _candidatoEntregaBaseOk(Set<String> cubiertos,
        Set<String> liquidados, String tabla, int? id) =>
    id != null &&
    !cubiertos.contains('$tabla:$id') &&
    !liquidados.contains('$tabla:$id');

Future<String> _registrarEntregaEfectivoImpl({
  required int entrenadorTelegramId,
  required double montoEntregado,
  required int autorDuenoId,
  bool permitirAnticipada = false,
  String moneda = 'CUP',
}) async {
  // 1.38: normalización de la casa — solo 'USD' exacto es USD;
  // cualquier otra cosa es CUP (mismo criterio que
  // LocalDb.monedaDe, aplicado al parámetro).
  final monedaLibro = moneda.trim().toUpperCase() == 'USD'
      ? 'USD'
      : 'CUP';
  final esUsd = monedaLibro == 'USD';
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede liquidar entregas de efectivo');
  }
  // CAMPO-15: el dueño no se entrega efectivo a sí mismo
  // (tampoco por la vía anticipada): su pendiente es 0
  // por regla y esta op no existe para él.
  if (AuthService.esDelDueno(entrenadorTelegramId)) {
    throw Exception('El dueño no se liquida a sí mismo: '
        'el efectivo que él recoge no es pendiente a '
        'entregar.');
  }
  // H8 (Argón caja): el autor debe ser el Telegram ID real
  // del dueño. Los llamadores pasan `telegramId ?? 0`: con
  // sesión incompleta, el 0 llegaba al servidor, que lo
  // rechazaba («no coincide con el dueño») y la op caía en
  // revisión. Aquí se corta en local, con el motivo claro.
  if (autorDuenoId <= 0) {
    throw Exception('No se identificó al dueño en esta sesión '
        '(falta su Telegram ID). Cierra sesión y vuelve a '
        'entrar antes de liquidar.');
  }
  // Panel 1.15 (Luna MEDIO, R3): NaN pasa `<= 0` (false) y
  // `NaN - pendiente > 0.01` (false): sin isFinite, un monto
  // inválido colaba la validación. Se rechaza de entrada.
  if (!montoEntregado.isFinite || montoEntregado <= 0) {
    throw Exception('El monto entregado debe ser positivo');
  }
  // DIN2-1-02 (ajuste): la deduplicación NO vive aquí
  // — dos llamadas concurrentes legítimas a este
  // servicio deben seguir juzgándose contra el
  // pendiente (la segunda falla «supera el
  // pendiente», panel 1.15 R4). El reintento tras
  // muerte del proceso entra por la hoja, que SÍ
  // consulta entregaC1EnColaIdentica antes de llamar.
  // 1.38: cada moneda valida contra SU pendiente (el USD es
  // pendienteEntregaUsd, ya neto de su libro; el CUP, el delta
  // C1 de siempre).
  final pendiente = esUsd
      ? await pendienteEntregaUsd(entrenadorTelegramId)
      : await pendienteDeltaC1(entrenadorTelegramId);
  // 1.15 (H4): anticipada solo cuando realmente supera el pendiente
  // visible; si no, el camino es el de siempre (sin marca).
  final anticipada =
      permitirAnticipada && montoEntregado - pendiente > 0.01;
  if (!anticipada && montoEntregado - pendiente > 0.01) {
    // 20×20 T2 · M01-17: los importes del rechazo van
    // formateados y con su moneda (salían como doubles
    // crudos, «2000.0», sin unidad).
    throw Exception('Lo entregado '
        '(${fmtMontoConMoneda(montoEntregado, monedaLibro)}) supera '
        'el pendiente (${fmtMontoConMoneda(pendiente, monedaLibro)})');
  }
  // 1.15-turnos (#2, libro con marca): las filas confirmadas que
  // cubre esta entrega, en orden FIFO (las más viejas primero),
  // con ajuste completo (una fila entra entera o no entra). El
  // resto (parcial de la última fila, arrastre, ops aún sin
  // sincronizar del propio teléfono) viaja como resto_sin_ids.
  // Se excluyen las ya cubiertas por el libro y las ya incluidas
  // en otra liquidación (el servidor las rechazaría).
  // 1.38: lo cubierto se lee del libro DE ESTA MONEDA.
  final cubiertosLibro = await idsCubiertosLibroC1(
      entrenadorTelegramId,
      moneda: monedaLibro);
  final liquidados = await idsLiquidados(entrenadorTelegramId);
  // (M2-A A3) un pago con anulación en cola no es candidato:
  // su dinero ya no está en la gaveta y el pendiente contra el
  // que se valida el monto (pendienteDeltaC1) ya lo excluye;
  // marcarlo aquí dejaría la entrega cubriendo un fantasma.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // F1D-01: los pagos Casa se excluyen de candidatos: el pendiente
  // contra el que se valida (pendienteDeltaC1) ya los excluye.
  final casaIdsF1D = await LocalDb.instance.idsCuentasCasa();
  final candidatos = <({String tabla, int id, double monto, String fecha})>[];
  // 1.38: en una recogida USD solo entran ventas de
  // suplementos USD (el servidor rechaza cualquier otro id
  // en una entrega USD): las fuentes CUP iteran vacío.
  for (final p in esUsd
      ? const <Map<String, dynamic>>[]
      : await LocalDb.instance.mirrorFiltrado(
          'pagos', {'telegram_user_id': entrenadorTelegramId})) {
    final id = (p['id'] as num?)?.toInt();
    if (!_candidatoEntregaBaseOk(
            cubiertosLibro, liquidados, 'pagos', id) ||
        esPagoAnulado(p, anuladosCola) ||
        esPagoCasa(p, casaIdsF1D)) {
      continue;
    }
    if ((p['metodo'] as String?) == 'efectivo' &&
        esPendiente(p['entregado'])) {
      candidatos.add((
        tabla: 'pagos',
        id: id!,
        monto: (p['monto'] as num?)?.toDouble() ?? 0,
        fecha: '${p['fecha'] ?? ''}',
      ));
    }
  }
  // A2-06·C: pagos_diarios filtrado por registrado_por en la
  // lectura (antes: espejo entero y descarte en Dart).
  for (final d in esUsd
      ? const <Map<String, dynamic>>[]
      : await LocalDb.instance.mirrorPorCampoIdNormalizado(
          'pagos_diarios', 'registrado_por', entrenadorTelegramId)) {
    final id = (d['id'] as num?)?.toInt();
    if (!_candidatoEntregaBaseOk(
        cubiertosLibro, liquidados, 'pagos_diarios', id)) {
      continue;
    }
    if (LocalDb.normalizarTelegramId(d['registrado_por']) ==
            entrenadorTelegramId &&
        esPendiente(d['entregado']) &&
        esPagoDiarioEfectivo(d)) {
      candidatos.add((
        tabla: 'pagos_diarios',
        id: id!,
        monto: (d['total'] as num?)?.toDouble() ?? 0,
        fecha: '${d['fecha'] ?? ''}',
      ));
    }
  }
  // A2-06·C: ventas filtradas por registrado_por en la lectura
  // (ventasSuplementosPorFiltro, con su fallback de columnas
  // NULL y el mismo filtro de fiado sin saldar dentro).
  for (final v in await (esUsd
      ? ventasSuplementosUsd(registradoPor: entrenadorTelegramId)
      : ventasSuplementosCup(registradoPor: entrenadorTelegramId))) {
    final id = (v['id'] as num?)?.toInt();
    if (!_candidatoEntregaBaseOk(
        cubiertosLibro, liquidados, 'ventas_suplementos', id)) {
      continue;
    }
    // corr139-dinero nº7/nº8 (G5-02/G10-01): una venta por
    // transferencia no es efectivo que el entrenador tenga que
    // entregar, y una anulada ya no es dinero: ninguna es
    // candidata del libro C1.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) ==
            entrenadorTelegramId &&
        esPendiente(v['entregado'])) {
      candidatos.add((
        tabla: 'ventas_suplementos',
        id: id!,
        monto: esUsd ? totalVentaUsd(v) : totalVentaCup(v),
        fecha: '${v['fecha'] ?? ''}',
      ));
    }
  }
  // v61 (P1): por columnas (responsable + método); cubiertos,
  // casa y entregado siguen en Dart. Los candidatos se ordenan
  // más abajo, como antes.
  for (final v in esUsd
      ? const <Map<String, dynamic>>[]
      : await LocalDb.instance.servicioVentasPorFiltro(
          responsableId: entrenadorTelegramId, metodo: 'efectivo')) {
    final id = (v['id'] as num?)?.toInt();
    if (!_candidatoEntregaBaseOk(
        cubiertosLibro, liquidados, 'servicio_ventas', id)) {
      continue;
    }
    final resp =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp == entrenadorTelegramId &&
        (v['metodo'] as String?) == 'efectivo' &&
        (v['casa'] as num?)?.toInt() != 1 &&
        esPendiente(v['entregado'])) {
      candidatos.add((
        tabla: 'servicio_ventas',
        id: id!,
        monto: ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
            ((v['cantidad'] as num?)?.toDouble() ?? 0),
        fecha: '${v['fecha'] ?? ''}',
      ));
    }
  }
  candidatos.sort((a, b) {
    final c = a.fecha.compareTo(b.fecha);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  final opIds = <String, List<int>>{
    'pagos': [],
    'pagos_diarios': [],
    'ventas_suplementos': [],
    'servicio_ventas': [],
  };
  var marcado = 0.0;
  for (final c in candidatos) {
    if (marcado + c.monto - montoEntregado > 0.01) break;
    opIds[c.tabla]!.add(c.id);
    marcado += c.monto;
  }
  final resto = montoEntregado - marcado;
  final opIdsJson = jsonEncode(opIds);
  final opUuid = const Uuid().v4();
  // P-GES-85: el payload de la recogida se valida donde ya
  // existen AMBOS datos — autor > 0 y uuid real (nunca el
  // literal «null») — antes de tocar la base ni la cola.
  final errorPayload = validarPayloadRecogida(
      autorId: autorDuenoId, opUuid: opUuid);
  if (errorPayload != null) throw Exception(errorPayload);
  final ahora = isoHabana(ahoraHabana());
  final d = await LocalDb.instance.db;
  await d.transaction((txn) async {
    await txn.insert('entregas_efectivo', {
      'op_uuid': opUuid,
      'entrenador_telegram_id': entrenadorTelegramId,
      'monto_entregado': montoEntregado,
      'fecha_habana': hoyHabanaIso(),
      'autor_dueno_id': autorDuenoId,
      'creada_ts': ahora,
      'op_ids_json': opIdsJson,
      'resto_sin_ids': resto,
      // 1.38: la fila del libro nace con SU moneda.
      'moneda': monedaLibro,
    });
    await LocalDb.instance.queueOp(
      opUuid: opUuid,
      tipo: kTipoOpLiquidarEntrega,
      payload: payloadLiquidarEntrega(
        entrenadorTelegramId: entrenadorTelegramId,
        montoEntregado: montoEntregado,
        fechaHoraHabana: ahora,
        autorDuenoId: autorDuenoId,
        opIds: opIds,
        restoSinIds: resto,
        anticipada: anticipada,
        moneda: monedaLibro,
      ),
      txn: txn,
    );
  });
  // Push en segundo plano (patrón de crearLiquidacion).
  // ignore: discarded_futures
  SyncEngine.instance.push().then((_) {}, onError: (_) {});
  return opUuid;
}

/// Anula una recogida C1 ya registrada (solo dueño, 1.37
/// H4-B1): escribe la fila local del libro en su forma
/// anulada (ids vacíos + resto 0: deja de descontar en el
/// acto, por los lectores de siempre) y encola la op
/// `anular_entrega_efectivo`, en UNA transacción y
/// serializado con las demás liquidaciones. El servidor
/// revierte lo mismo en su libro y desmarca los ids; si
/// la recogida ya entró en un cierre de caja, la rechaza
/// con el motivo y la fila local se restaura desde el
/// espejo al procesar el rechazo (ver SyncEngine).
/// Devuelve el op_uuid de la anulación.
Future<String> anularEntregaEfectivo({
  required String entregaOpUuid,
  required int entrenadorTelegramId,
  required double montoEntregado,
  required int autorDuenoId,
}) =>
    _enSerieLiquidacion(() => _anularEntregaEfectivoImpl(
          entregaOpUuid: entregaOpUuid,
          entrenadorTelegramId: entrenadorTelegramId,
          montoEntregado: montoEntregado,
          autorDuenoId: autorDuenoId,
        ));

Future<String> _anularEntregaEfectivoImpl({
  required String entregaOpUuid,
  required int entrenadorTelegramId,
  required double montoEntregado,
  required int autorDuenoId,
}) async {
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede anular recogidas');
  }
  // CAMPO-15 (defensa): el dueño nunca es sujeto de una
  // entrega; ninguna fila suya existe que anular.
  if (AuthService.esDelDueno(entrenadorTelegramId)) {
    throw Exception('El dueño no entra al pendiente a '
        'entregar: su efectivo no se anula por esta vía.');
  }
  // H8 (espejo del registro): sin el Telegram ID real del
  // dueño, el servidor rechazaría la op; se corta en local
  // con el motivo claro.
  if (autorDuenoId <= 0) {
    throw Exception('No se identificó al dueño en esta sesión '
        '(falta su Telegram ID). Cierra sesión y vuelve a '
        'entrar antes de anular.');
  }
  if (!montoEntregado.isFinite || montoEntregado <= 0) {
    throw Exception('El monto de la recogida debe ser positivo');
  }
  // La fila vigente del libro fusionado: debe existir, no
  // estar ya anulada y cuadrar en monto con lo que la
  // pantalla muestra (el servidor contrasta lo mismo).
  Map<String, dynamic>? fila;
  for (final e in await _entregasFusionadas(entrenadorTelegramId)) {
    if ('${e['op_uuid']}' == entregaOpUuid) {
      fila = e;
      break;
    }
  }
  if (fila == null) {
    throw Exception('Esa recogida ya no está en el libro de '
        'este teléfono: recarga la lista.');
  }
  if (entregaC1Anulada(fila)) {
    throw Exception('Esa recogida ya está anulada');
  }
  final montoFila =
      (fila['monto_entregado'] as num?)?.toDouble() ?? 0;
  if ((montoFila - montoEntregado).abs() > 0.01) {
    throw Exception(
        'El monto no coincide con la recogida registrada');
  }
  // 1.38 (recogida USD): la moneda de la anulación es la de
  // la fila (la fusión la conserva del libro local o del
  // espejo; sin clave = 'CUP'). Viaja en la op: el servidor
  // la contrasta con la suya y busca el cierre que la
  // bloquea en ESA moneda.
  final monedaFila = LocalDb.monedaDe(fila);
  // Una sola anulación por recogida en la cola: dos ops
  // vivas para la misma fila sobran (la segunda la
  // respondería el servidor como ya_anulada, pero la
  // pantalla no debe encolar ruido).
  var yaEnCola = false;
  for (final op in [
    ...await LocalDb.instance.pendingOps(),
    ...await LocalDb.instance.opsByEstado('enviada'),
  ]) {
    if ('${op['tipo']}' != kTipoOpAnularEntrega) continue;
    try {
      final p = jsonDecode(op['payload'] as String);
      if (p is Map && '${p['entrega_op_uuid']}' == entregaOpUuid) {
        yaEnCola = true;
      }
    } catch (_) {}
  }
  if (yaEnCola) {
    throw Exception('La anulación de esa recogida ya está '
        'en cola de sincronización');
  }
  final opUuid = const Uuid().v4();
  final ahora = isoHabana(ahoraHabana());
  final idsVacios = jsonEncode(const {
    'pagos': <int>[],
    'pagos_diarios': <int>[],
    'ventas_suplementos': <int>[],
    'servicio_ventas': <int>[],
  });
  final d = await LocalDb.instance.db;
  await d.transaction((txn) async {
    // La fila puede vivir solo en el espejo (registrada
    // desde otro teléfono): se materializa local con sus
    // valores vigentes antes de escribirla.
    final local = await txn.query('entregas_efectivo',
        where: 'op_uuid = ?', whereArgs: [entregaOpUuid]);
    if (local.isEmpty) {
      await txn.insert('entregas_efectivo', {
        'op_uuid': entregaOpUuid,
        'entrenador_telegram_id': entrenadorTelegramId,
        'monto_entregado': montoFila,
        'fecha_habana': '${fila!['fecha_habana'] ?? ''}',
        'autor_dueno_id': fila['autor_dueno_id'],
        'creada_ts': '${fila['creada_ts'] ?? ''}',
        'op_ids_json': fila['op_ids_json'],
        'resto_sin_ids':
            (fila['resto_sin_ids'] as num?)?.toDouble() ?? 0,
        // 1.38: la fila materializada conserva su moneda.
        'moneda': monedaFila,
      });
    }
    await txn.update(
      'entregas_efectivo',
      {'op_ids_json': idsVacios, 'resto_sin_ids': 0},
      where: 'op_uuid = ?',
      whereArgs: [entregaOpUuid],
    );
    await LocalDb.instance.queueOp(
      opUuid: opUuid,
      tipo: kTipoOpAnularEntrega,
      payload: payloadAnularEntrega(
        entregaOpUuid: entregaOpUuid,
        entrenadorTelegramId: entrenadorTelegramId,
        montoEntregado: montoFila,
        fechaHoraHabana: ahora,
        autorDuenoId: autorDuenoId,
        moneda: monedaFila,
      ),
      txn: txn,
    );
  });
  // Push en segundo plano (patrón del registro).
  // ignore: discarded_futures
  SyncEngine.instance.push().then((_) {}, onError: (_) {});
  return opUuid;
}

// ---------------------------------------------------------------------------
// C5 — Reporte de ingresos por período (transacciones reales, montos
// congelados; Plus como línea propia)
// ---------------------------------------------------------------------------

/// Conceptos del desglose C5. 'plus' = Invitados Plus (1000 CUP por
/// transferencia, línea propia, separada de Mensualidades).
const kConceptosC5 = [
  'mensualidades',
  'diarios',
  'suplementos',
  'dosis',
  'agua',
  'plus',
];

/// Una fila de ingreso: monto CONGELADO de la transacción real.
/// [fechaHabana] es 'YYYY-MM-DD' (se compara lexicográficamente).
class FilaIngreso {
  final String concepto;
  final String metodo; // 'efectivo' | 'transferencia'
  final double monto;
  final String fechaHabana;
  const FilaIngreso(this.concepto, this.metodo, this.monto, this.fechaHabana);
}

class ResumenIngresos {
  final double efectivo;
  final double transferencia;
  final double total;
  final Map<String, double> porConcepto;
  const ResumenIngresos(
      this.efectivo, this.transferencia, this.total, this.porConcepto);
}

/// Suma las filas cuyo [fechaHabana] cae en [desde..hasta] (inclusive,
/// límites en America/Havana, formato YYYY-MM-DD). Las filas fuera
/// del rango o con concepto desconocido se ignoran; el monto NUNCA se
/// recalcula: se lee tal cual (congelado en la transacción).
ResumenIngresos resumenIngresos(
    List<FilaIngreso> filas, String desde, String hasta) {
  var ef = 0.0;
  var tr = 0.0;
  final porConcepto = {for (final c in kConceptosC5) c: 0.0};
  for (final f in filas) {
    if (f.fechaHabana.compareTo(desde) < 0 ||
        f.fechaHabana.compareTo(hasta) > 0) {
      continue;
    }
    if (!porConcepto.containsKey(f.concepto)) continue;
    porConcepto[f.concepto] = porConcepto[f.concepto]! + f.monto;
    if (f.metodo == 'transferencia') {
      tr += f.monto;
    } else {
      ef += f.monto;
    }
  }
  return ResumenIngresos(ef, tr, ef + tr, porConcepto);
}

/// Convierte una fila espejo en [FilaIngreso] o null si no es un
/// ingreso contable (anulada, Casa en dosis con precio 0, sin fecha).
/// [fuente] es 'pagos' | 'pagos_diarios' | 'ventas_suplementos' |
/// 'servicio_ventas'. El monto sale de la fila tal cual (congelado).
/// [casaIds]: cuentas a la Casa del espejo, para excluir los
/// pagos por pertenencia (la marca propia de la fila manda
/// siempre; sin conjunto, solo manda la marca).
/// 1.50 (A2-26·C): importe tolerante del reporte — un num o
/// su texto valen; otra cosa es 0 (la fila se juzga por su
/// monto, no revienta el reporte entero).
double _numTolIngreso(dynamic v) =>
    v is num ? v.toDouble() : (v is String ? double.tryParse(v.trim()) ?? 0 : 0);

/// Variante anulable: distingue «sin valor» de cero.
double? _numTolIngresoN(dynamic v) =>
    v is num ? v.toDouble() : (v is String ? double.tryParse(v.trim()) : null);

FilaIngreso? filaIngresoDesdeEspejo(
    String fuente, Map<String, dynamic> r,
    {Set<int>? casaIds}) {
  if (r['anulada'] == 1 ||
      r['anulada'] == true ||
      r['anulado'] == 1 ||
      r['anulado'] == true) {
    return null;
  }
  // ARG136-02: la fecha es la de NEGOCIO Habana
  // (fechaNegocioHabana), como en el resto de lectores de
  // dinero — antes salía del substring crudo y un timestamp
  // UTC de madrugada caía en el día UTC, no en el suyo.
  final fecha = fechaNegocioHabana(r['fecha']);
  if (fecha.isEmpty) return null;
  final metodo = '${r['metodo'] ?? 'efectivo'}';
  switch (fuente) {
    case 'pagos':
      // ARG136-02: la Casa tampoco suma en mensualidades
      // (la rama de servicio_ventas ya miraba su marca; esta
      // no miraba ni la marca ni la pertenencia).
      if (esPagoCasa(r, casaIds ?? const <int>{})) return null;
      final monto = _numTolIngreso(r['monto']);
      if (monto == 0) return null;
      return FilaIngreso('mensualidades', metodo, monto, fecha);
    case 'pagos_diarios':
      final monto = _numTolIngreso(r['total']);
      if (monto == 0) return null;
      // (1.36 H-B4 136-1075) el método del diario se
      // clasifica con el predicado de la casa, no con el
      // `metodo` crudo: la fila vieja sin método ES
      // efectivo y una con otro valor no lo es.
      return FilaIngreso(
          'diarios',
          esPagoDiarioEfectivo(r) ? 'efectivo' : 'transferencia',
          monto,
          fecha);
    case 'ventas_suplementos':
      // Solo CUP: el USD no entra al reporte en CUP (se muestra aparte
      // en la pantalla si hace falta; el total C5 es en CUP).
      // D2-09: moneda normalizada — 'usd' antes entraba como CUP.
      if (LocalDb.monedaDe(r) == 'USD') return null;
      // 1.15 (Panel A3): una venta fiada no es ingreso hasta saldarse.
      // Yunque 3 (K2-1): con el predicado tolerante de la
      // casa — el cast estricto explotaba con es_fiado en
      // bool (la forma que E-1 legitimó) y moría el reporte.
      if (esFiadoPendienteVenta(r)) return null;
      final monto = _numTolIngresoN(r['total']) ??
          _numTolIngreso(r['precio']) * _numTolIngreso(r['cantidad']);
      if (monto == 0) return null;
      return FilaIngreso('suplementos', metodo, monto, fecha);
    case 'servicio_ventas':
      // 1.50 (A2-26·C): casa con el flag tolerante de la casa
      // (bool/texto valen, como en anulada) y precio/cantidad
      // tolerantes: la rama ya no lanza con valores no
      // canónicos mientras las demás sí se protegían.
      if (LocalDb.flagTol(r['casa'])) return null;
      final precio = _numTolIngreso(r['precio_unitario']);
      final cant = _numTolIngreso(r['cantidad']);
      final monto = precio * cant;
      if (monto == 0) return null;
      // El tipo lo dice la fila: agua_suelta va a 'agua'; las dosis
      // (con o sin agua) van a 'dosis'. El total no depende de esto.
      final concepto =
          '${r['tipo']}' == 'agua_suelta' ? 'agua' : 'dosis';
      return FilaIngreso(concepto, metodo, monto, fecha);
  }
  return null;
}

/// 1.29 (Oleada 2, D-A2): las filas de ingreso de un
/// período [desde..hasta] ('YYYY-MM-DD', inclusive) SIN
/// cargar los espejos enteros en memoria. Es la lectura
/// de «Ingresos del período» y del «Registro mensual»:
/// antes ambas pantallas recorrían allMirror de las
/// cuatro fuentes y filtraban en Dart.
///
/// La equivalencia con el camino viejo es por
/// construcción y la vigila un test de cifras idénticas:
/// - `pagos` va por la columna indexada `fecha`
///   (pagosPorFiltro) con UN DÍA de margen por debajo:
///   la columna guarda la fecha de NEGOCIO Habana y la
///   conversión [filaIngresoDesdeEspejo] usa la misma
///   fecha de negocio (ARG136-02; antes usaba los 10
///   primeros caracteres del JSON crudo y entre ambas
///   podía haber un día de diferencia). El margen se
///   conserva como superconjunto de seguridad para
///   filas legadas; el rango EXACTO lo sigue aplicando
///   [resumenIngresos] sobre la fecha de la conversión,
///   como antes. Sobre los pagos mandan además los dos
///   cortes de los demás lectores de dinero: la
///   anulación viva en la cola de este teléfono
///   (ARG136-02: sin ella, un pago anulado offline
///   sumaba hasta que el pull retiraba la fila) y la
///   exclusión de las Cuentas a la Casa, que entra por
///   la propia conversión.
/// - Las otras tres fuentes van por `mirrorPorFecha`,
///   que pre-filtra con ventana ensanchada y filtra
///   fino con la misma fecha de negocio que usa la
///   conversión: el precorte es superconjunto, sin
///   pérdidas.
Future<List<FilaIngreso>> filasIngresoPeriodo(
    String desde, String hasta) async {
  final filas = <FilaIngreso>[];
  final d = DateTime.tryParse(desde);
  final desdePrecorte = d == null
      ? desde
      : _isoFecha(d.subtract(const Duration(days: 1)));
  final anuladosCola =
      await LocalDb.instance.pagosAnuladosEnCola();
  final casaIds = await LocalDb.instance.idsCuentasCasa();
  // 1.50 (A2-07·C): la propia función acota el período —
  // antes `pagos` solo traía cota INFERIOR (precorte −1
  // día) y las filas posteriores a `hasta` se convertían
  // y devolvían, fiando el rango exacto a que el llamador
  // filtrara después (resumenIngresos lo hace, pero la
  // función no lo garantizaba). Ahora toda fila convertida
  // fuera de [desde..hasta] se descarta aquí, en las
  // cuatro fuentes; el filtro fino de resumenIngresos
  // queda como segunda red, sin cambio de cifras.
  bool enPeriodo(FilaIngreso f) =>
      f.fechaHabana.compareTo(desde) >= 0 &&
      f.fechaHabana.compareTo(hasta) <= 0;
  for (final p
      in await LocalDb.instance.pagosPorFiltro(fechaDesde: desdePrecorte)) {
    // ARG136-02: el overlay de anulaciones en cola SOLO
    // se aplica a 'pagos' — el conjunto trae ids de esa
    // tabla y aplicarlo a otra fuente colisionaría por
    // número.
    if (esPagoAnulado(p, anuladosCola)) continue;
    final f = filaIngresoDesdeEspejo('pagos', p, casaIds: casaIds);
    if (f != null && enPeriodo(f)) filas.add(f);
  }
  for (final fuente in const [
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
  ]) {
    for (final r in await LocalDb.instance
        .mirrorPorFecha(fuente, 'fecha', desde, hasta)) {
      final f = filaIngresoDesdeEspejo(fuente, r);
      if (f != null && enPeriodo(f)) filas.add(f);
    }
  }
  return filas;
}

String _isoFecha(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

// ---------------------------------------------------------------------------
// C6/H1 — Precios por método, única fuente
// ---------------------------------------------------------------------------

/// Claves de la meta `ajustes` que C6 edita (única fuente de precios).
/// Los especiales NO están aquí: tienen su pantalla D6 del núcleo.
const kClavesPreciosC6 = [
  'mensualidad',
  'mensualidad_menores',
  'transferencia',
  'pago_diario',
  'pago_semanal',
  'pago_quincenal',
  'precio_app_plus',
  // 1.25 T99: la tasa USD vivía en «Otros precios», la
  // pantalla duplicada que el Centro de Precios elimina:
  // era su única clave exclusiva. Pasa a la fuente única.
  'tasa_usd',
];

/// 1.25 T99, PURO: parseo de UN campo de precio para el
/// autoguardado por campo: finito y > 0, o null (el 0 y
/// NaN/Infinity se rechazan, clase N-2 de la 1.22).
double? parsePrecioCampo(String texto) {
  final v = double.tryParse(texto.trim());
  if (v == null || !v.isFinite || v <= 0) return null;
  return v;
}

/// 1.25 Panel 10: claves de precio C6 sin valor válido en
/// [ajustes] — la «decisión pendiente» del módulo de
/// Precios (un precio sin fijar rompe su cobro).
/// INV-RESTOS-G142 (N4): precio_app_plus SIN fijar cuenta
/// como las demás — antes se inyectaba un 1000 silencioso
/// si la clave faltaba en el móvil y el «sin fijar» nunca
/// se veía, mientras el servidor (plus_cotizar) rechaza
/// con PLUS_NO_CONFIGURADO. La app NO inventa el precio:
/// lo marca sin fijar y la superficie avisa «precio del
/// Plus sin fijar».
List<String> clavesPrecioSinFijar(Map<String, dynamic> ajustes) {
  return [
    for (final c in kClavesPreciosC6)
      if (parsePrecioCampo('${ajustes[c] ?? ''}') == null) c,
  ];
}

/// Claves que H1 edita SIN duplicar C6: métodos aceptados y textos
/// base. Los precios y períodos viven solo en C6 (Argón ajuste 3).
const kClavesAjustesH1 = ['metodos_aceptados', 'textos_base'];

/// PLUS-TOGGLES (orden de Jc 2026-11-26): claves de ajustes de
/// los interruptores de venta del App Plus — el general y uno
/// por método (transferencia; cripto). Viajan como el precio:
/// op `actualizar_config_gym` al servidor (que los guarda como
/// flags 0/1), republicación a `info_publica` con el MISMO
/// nombre (Gestión directo + puente) y lectura en el servidor
/// por plus_cotizar/plus_estado.
/// INV-RESTOS-G142 (F4): el pago cripto NO existe y está
/// DESCARTADO por decisión de Jc (2026-11-30, no re-proponer).
/// La clave se conserva en la lista solo para seguir
/// publicando su valor forzado a '0' (ver
/// [ajustesComoInfoPublica] en invitados.dart): la app ya no
/// lo ofrece ni lo puede encender.
const kClavesVentaPlus = [
  'plus_venta_activa',
  'plus_venta_transferencia',
  'plus_venta_cripto',
];

/// PLUS-TOGGLES, PURO: el estado de los interruptores de venta
/// del Plus desde los ajustes, con los defaults del
/// comportamiento vigente cuando la clave aún no existe
/// (venta y transferencia ACTIVAS). Con la clave presente
/// manda su valor con el lector tolerante de flags de la casa.
/// YUNQUE 1.42 (Y-1): `cripto` vuelve a leer su ajuste
/// como los demás métodos — el forzado a false de F4
/// quedó derogado por la reapertura del cripto del
/// 2026-12-02 (decisión de Jc: la venta cripto nace
/// encendida con Clientes 1.2 y el interruptor es del
/// dueño). Sin la clave, el defecto es apagado: el
/// método nace dormido hasta que el dueño lo enciende.
({bool activa, bool transferencia, bool cripto}) ventaPlusDesdeAjustes(
    Map<String, dynamic> ajustes) {
  bool flag(String clave, bool defecto) {
    final v = ajustes[clave];
    return v == null ? defecto : flagAjusteTolerante(v);
  }

  return (
    activa: flag('plus_venta_activa', true),
    transferencia: flag('plus_venta_transferencia', true),
    cripto: flag('plus_venta_cripto', false),
  );
}

/// ADJ-SISG-08, PURO: la línea de estado de la puerta
/// «Venta y métodos del App Plus» del índice/buscador
/// del Panel, desde los mismos ajustes que leen los
/// interruptores (panel_resto_caja). La puerta resume;
/// los interruptores y el precio NO se mueven de sitio.
String textoEstadoVentaPlus(Map<String, dynamic> ajustes) {
  final v = ventaPlusDesdeAjustes(ajustes);
  if (!v.activa) return 'Venta apagada';
  // 20×20 T5 · M01-14 (MATIZADO): «Activa» exige
  // también un precio fijado — con el precio sin
  // fijar la puerta no puede vender aunque los
  // interruptores estén encendidos.
  final precioCrudo = ajustes['precio_app_plus'];
  final precio = precioCrudo is num
      ? precioCrudo.toDouble()
      : double.tryParse('${precioCrudo ?? ''}');
  if (precio == null || !precio.isFinite || precio <= 0) {
    return 'Activa · Precio sin fijar';
  }
  final metodos = [
    if (v.transferencia) 'Transferencia',
    if (v.cripto) 'Cripto',
  ];
  if (metodos.isEmpty) return 'Activa · Sin métodos activos';
  return 'Activa · ${metodos.join(' y ')}';
}

/// 1.25 T106, PURO: la lista de métodos aceptados desde
/// los interruptores de Ajustes del gym. La app solo
/// reconoce 'efectivo' y 'transferencia'
/// (metodosAceptadosEfectivos); el orden es el canónico.
List<String> metodosDesdeInterruptores({
  required bool efectivo,
  required bool transferencia,
}) {
  return [
    if (efectivo) 'efectivo',
    if (transferencia) 'transferencia',
  ];
}

/// 1.25 T106, PURO: el mapa textos_base desde las filas
/// (clave, texto) del editor sin sintaxis: las filas
/// sin clave no entran; si una clave se repite, gana
/// la última fila (como al escribir el mapa a mano).
Map<String, dynamic> textosBaseDesdeFilas(
    List<(String, String)> filas) {
  final out = <String, dynamic>{};
  for (final (clave, texto) in filas) {
    final k = clave.trim();
    if (k.isEmpty) continue;
    out[k] = texto;
  }
  return out;
}

/// Autoauditoría 1.22 #2 (D2-01): todo valor numérico de un
/// cambio de configuración debe ser finito. Un NaN/Infinity que
/// llegara al sumidero se guardaba en los ajustes locales y
/// DESPUÉS reventaba el jsonEncode del payload de la op: el
/// teléfono quedaba cobrando con el precio venenoso y el
/// servidor (y los demás teléfonos) nunca recibían el cambio.
/// Pura y probada; guardarConfigGym la invoca antes de tocar
/// la BD y las pantallas validan además en origen (clase N-2).
void validarCambiosConfigFinitos(Map<String, dynamic> cambios) {
  for (final e in cambios.entries) {
    final v = e.value;
    if (v is num && !v.isFinite) {
      throw Exception('Precio inválido: ${e.key}');
    }
  }
}

/// SL-X1 (ficha B): correspondencia entre las claves planas
/// de precio de C6 y el tipo del blob `tipos_pago` que las
/// respalda. Las demás claves de [kClavesPreciosC6]
/// (transferencia, pago_diario, precio_app_plus, tasa_usd) no
/// tienen tipo en el blob: su única fuente es la clave plana.
const kTipoBlobPorClavePrecio = <String, String>{
  'mensualidad': 'mensual',
  'mensualidad_menores': 'menores',
  'pago_semanal': 'semanal',
  'pago_quincenal': 'quincenal',
};

/// SL-X1 (ficha B), PURO: el blob `tipos_pago` resultante de
/// aplicar [cambios] sobre los ajustes YA fusionados
/// [nuevos], o null si ningún cambio toca un precio con tipo
/// en el blob. Es el patrón A5-D2 (el del Panel,
/// aplicarCambiosMontos) llevado a esta vía: la clave plana
/// y el blob se mueven juntos o el cobro —que lee el blob
/// primero (precioMenoresDesdeAjustes)— sigue cobrando el
/// precio viejo mientras la pantalla enseña el nuevo.
/// - Para 'menores' se reutiliza [blobTiposConPrecioMenores]
///   (materializa el blob por defecto si no lo hay e inserta
///   el tipo tras 'mensual' si falta).
/// - Para los demás tipos: si el blob no existe, se
///   materializa primero el por defecto (vía el helper de
///   menores con su precio vigente) y después se fijan los
///   montos pedidos; si el tipo falta en un blob existente,
///   se inserta con su nombre y duración canónicos.
List<Map<String, dynamic>>? blobTiposTrasCambiosPrecios(
    Map<String, dynamic> nuevos, Map<String, dynamic> cambios) {
  final pedidos = <String, double>{};
  for (final e in kTipoBlobPorClavePrecio.entries) {
    if (!cambios.containsKey(e.key)) continue;
    final monto = montoAjusteTolerante(cambios[e.key]);
    if (monto != null && monto > 0) pedidos[e.value] = monto;
  }
  if (pedidos.isEmpty) return null;
  // Base: el blob vigente o el materializado por defecto.
  var lista = blobTiposConPrecioMenores(
      nuevos, montoAjusteTolerante(nuevos['mensualidad_menores']) ?? 1500);
  const canon = <String, ({String nombre, int dias, bool soloMenores})>{
    'mensual': (nombre: 'Mensualidad', dias: 30, soloMenores: false),
    'menores': (
      nombre: 'Mensualidad menores',
      dias: 30,
      soloMenores: true
    ),
    'semanal': (nombre: 'Semana', dias: 7, soloMenores: false),
    'quincenal': (nombre: 'Quincena', dias: 15, soloMenores: false),
  };
  for (final e in pedidos.entries) {
    final i = lista.indexWhere((t) => '${t['id']}' == e.key);
    if (i >= 0) {
      lista[i]['monto'] = e.value;
    } else {
      final c = canon[e.key]!;
      final fila = <String, dynamic>{
        'id': e.key,
        'nombre': c.nombre,
        'monto': e.value,
        'dias': c.dias,
        'activo': true,
        if (c.soloMenores) 'solo_menores': true,
      };
      final iMensual =
          lista.indexWhere((t) => '${t['id']}' == 'mensual');
      lista.insert(
          e.key == 'menores' && iMensual >= 0 ? iMensual + 1 : lista.length,
          fila);
    }
  }
  return lista;
}

/// Guarda un mapa de precios/ajustes en la meta local y encola la op
/// `actualizar_config_gym` para que el cambio baje a los teléfonos de
/// los entrenadores. Solo el dueño. [cambios] se fusiona con lo
/// guardado (no se borran claves que no vienen).
Future<void> guardarConfigGym(Map<String, dynamic> cambios) =>
    // F1D-06: serializar leer-mezclar-escribir con la cadena unica.
    _enSerieLiquidacion(() => _guardarConfigGymImpl(cambios));

Future<void> _guardarConfigGymImpl(Map<String, dynamic> cambios) async {
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede cambiar la configuración');
  }
  // Autoauditoría 1.22 #2 (D2-01): validación en el SUMIDERO,
  // ANTES de escribir nada (ver validarCambiosConfigFinitos).
  validarCambiosConfigFinitos(cambios);
  final db = LocalDb.instance;
  final actuales = await db.getAjustes();
  final nuevos = {...actuales, ...cambios};
  // SL-X1 (ficha B, patrón A5-D2): si el cambio toca un
  // precio con tipo en el blob `tipos_pago`, el blob se
  // actualiza en la MISMA transacción — espejo local y una
  // op `guardar_tipos_pago` encolada junto a la de config,
  // como hace aplicarCambiosMontos en el Panel — porque el
  // cobro lee el blob primero: guardar solo la clave plana
  // dejaba la pantalla enseñando el precio nuevo y el cobro
  // aplicando el viejo (divergencia probada por SL-9). La
  // op separada es obligada: el handler de
  // `actualizar_config_gym` en el servidor IGNORA las
  // claves que no conoce, así que un 'tipos_pago' dentro de
  // `config` no bajaría a los demás teléfonos.
  final blob = blobTiposTrasCambiosPrecios(nuevos, cambios);
  if (blob != null) {
    nuevos['tipos_pago'] = blob;
  }
  // Atómico (misma auditoría): ajustes locales + op en UNA
  // transacción; si el proceso muere entre ambos, no queda ni
  // precio local sin op ni op sin precio local.
  final conn = await db.db;
  await conn.transaction((txn) async {
    await db.setAjustes(nuevos, executor: txn);
    await db.queueOp(
      opUuid: const Uuid().v4(),
      tipo: kTipoOpActualizarConfigGym,
      payload: {
        'config': cambios,
        'fecha_hora_havana': isoHabana(ahoraHabana()),
        'autor_dueno_id': AuthService().telegramId,
      },
      txn: txn,
    );
    if (blob != null) {
      await db.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'guardar_tipos_pago',
        payload: {'tipos': blob},
        txn: txn,
      );
    }
  });
  // 1.15 (Panel A4): si cambió el precio Plus, publicar el precio
  // público (la pantalla C6 no pasa por _guardarMontos, que es la
  // que hoy dispara el aviso).
  final plus = cambios['precio_app_plus'];
  if (plus != null) {
    final entero = plus is num ? plus.round() : int.tryParse('$plus');
    if (entero != null) {
      // ignore: discarded_futures
      invitados_svc.InvitadosService().guardarInfoPublicaConReintento(
          'precio_app_plus', '$entero');
    }
  }
  // ignore: discarded_futures
  SyncEngine.instance.push().then((_) {}, onError: (_) {});
}

// ---------------------------------------------------------------------------
// G2 — Recordatorios automáticos (candados del ajuste 7 del núcleo)
// ---------------------------------------------------------------------------

/// Alcances de un recordatorio: 'solo_mio' (solo el teléfono que lo
/// creó) o 'todos' (masivo; solo lo crea/edita/activa el dueño y solo
/// se dispara en el teléfono del dueño).
bool puedeCrearParaOtros({required bool esDueno}) => esDueno;

/// Un entrenador solo puede crear recordatorios «solo para mí».
bool alcancePermitido(String alcance, {required bool esDueno}) {
  if (alcance == 'solo_mio') return true;
  if (alcance == 'todos') return esDueno;
  return false;
}

/// ¿Puede este teléfono disparar un recordatorio masivo hoy?
/// Solo el teléfono del dueño, y solo si aún no quedó registrado
/// como disparado hoy (ni en el log local ni en el estado
/// sincronizado `disparado_en_fecha_habana`).
bool puedeDispararMasivo({
  required bool esTelefonoDueno,
  required String? disparadoEnFechaHabana,
  required String hoyHabana,
  // 1.36 H-C3 (136-1076, GF-115): el log LOCAL de hoy también
  // bloquea, como exige la documentación de esta función
  // (antes solo miraba el estado sincronizado: un masivo
  // disparado offline, aún no sincronizado, se podía
  // repetir el mismo día).
  bool logLocalHoy = false,
}) {
  if (!esTelefonoDueno) return false;
  if (logLocalHoy) return false;
  if (disparadoEnFechaHabana == hoyHabana) return false;
  return true;
}

/// Cumpleaños hoy desde carnet de 6 dígitos (AAMMDD → MM-DD) o desde
/// fecha_nac 'YYYY-MM-DD' si viene. [hoyMmDd] es 'MM-DD'.
/// Argón P3#10-parte: el carnet de 11 también lleva la fecha en sus
/// 6 primeros dígitos; fechaNacDeCarnet lo cubre (antes solo se
/// miraba el carnet cuando tenía exactamente 6).
/// Regla 29-feb → 1-mar (Q1 Argón cumpleaños): un nacido el 29 de
/// febrero cumple el 1 de marzo en año NO bisiesto. Sin [anioHoy]
/// se aplica la regla (mejor celebrar que olvidar); con año
/// bisiesto, el 1 de marzo NO hace match (el cumple fue el 29).
bool esCumpleanosHoy(Map<String, dynamic> cliente, String hoyMmDd,
    {int? anioHoy}) {
  String? mmDd;
  final fn = '${cliente['fecha_nac'] ?? ''}';
  if (fn.length >= 10) {
    mmDd = fn.substring(5, 10);
  } else {
    final nac = fechaNacDeCarnet('${cliente['carnet'] ?? ''}');
    if (nac == null) return false;
    mmDd =
        '${nac.month.toString().padLeft(2, '0')}-${nac.day.toString().padLeft(2, '0')}';
  }
  if (mmDd == hoyMmDd) return true;
  if (mmDd == '02-29' &&
      hoyMmDd == '03-01' &&
      (anioHoy == null || !esAnioBisiesto(anioHoy))) {
    return true;
  }
  return false;
}

/// ¿Vence dentro de la ventana? [diasAnticipacion] incluye hoy (0).
/// Comparación lexicográfica sobre 'YYYY-MM-DD'.
bool venceEnVentana(
    String? pagadoHasta, String hoyHabana, int diasAnticipacion) {
  if (pagadoHasta == null || pagadoHasta.length < 10) return false;
  final hasta = pagadoHasta.substring(0, 10);
  if (hasta.compareTo(hoyHabana) < 0) return false;
  // Yunque B (YB-CLI-08): días en UTC vía fechaIsoEstricta —
  // la resta de medianoches locales se corría un día al
  // cruzar el cambio de hora y el recordatorio disparaba mal.
  final hoy = fechaIsoEstricta(hoyHabana);
  final ven = fechaIsoEstricta(hasta);
  if (hoy == null || ven == null) return false;
  return ven.difference(hoy).inDays <= diasAnticipacion;
}

// ---------------------------------------------------------------------------
// F5 — Herramientas de mantenimiento (lista cerrada)
// ---------------------------------------------------------------------------

/// «Re-descargar tabla espejo» solo si NO hay ops pendientes de subir.
/// Con cola pendiente, pisar la tabla local en frío borraría de la
/// vista los cobros hechos sin conexión (Argón ajuste 4).
bool puedeRedescargarEspejo(int opsPendientes) => opsPendientes == 0;

/// Fotos huérfanas de ops rechazadas (regla G5): filas de fotos_cola
/// en error cuyo op_uuid padre está en estado 'rechazada'. Solo esas
/// se pueden descartar sin reconciliar, y el descarte borra SOLO la
/// fila de la cola (nunca al cliente ni a su foto).
Future<List<Map<String, dynamic>>> fotosHuerfanasDeOpsRechazadas() async {
  final d = await LocalDb.instance.db;
  return d.rawQuery(
      'SELECT f.* FROM fotos_cola f JOIN ops_queue o ON o.op_uuid = f.op_uuid '
      "WHERE o.estado = 'rechazada' AND f.estado = 'error'");
}

/// 1.50 (A2-21·C): días que una foto 'pendiente' sin op viva
/// debe llevar en la cola para ser descartable («vieja»).
const kDiasFotoPendienteVieja = 7;

/// Corte ISO (Habana) de «vieja» para fotos pendientes.
String corteFotoPendienteVieja({int dias = kDiasFotoPendienteVieja}) =>
    isoHabana(ahoraHabana().subtract(Duration(days: dias)));

/// 1.50 (A2-21·C): el conjunto DESCARTABLE completo —
/// (a) las que están en ERROR con su op rechazada (la regla
/// G5, ahora con el filtro de estado de la foto que faltaba:
/// una foto pendiente/en subida de una op rechazada NO se
/// puede descartar), más (b) las PENDIENTES sin op viva
/// (su op ya no existe o llegó a terminal) y VIEJAS
/// (≥ [kDiasFotoPendienteVieja] días en la cola): esas se
/// acumulaban para siempre sin ser descartables. «Sin op
/// viva» = sin fila de op en absoluto (la op de una foto
/// pendiente de una op rechazada sigue existiendo: esa
/// foto puede estar en subida y NO es descartable).
Future<List<Map<String, dynamic>>> fotosHuerfanasDescartables() async {
  final d = await LocalDb.instance.db;
  return d.rawQuery(
      'SELECT f.* FROM fotos_cola f WHERE '
      "(f.estado = 'error' AND EXISTS (SELECT 1 FROM ops_queue o "
      "WHERE o.op_uuid = f.op_uuid AND o.estado = 'rechazada')) "
      "OR (f.estado = 'pendiente' AND f.creado_en < ? AND NOT EXISTS "
      '(SELECT 1 FROM ops_queue o WHERE o.op_uuid = f.op_uuid))',
      [corteFotoPendienteVieja()]);
}

/// Descarta una foto huérfana: borra solo su fila de fotos_cola,
/// y SOLO si sigue siendo descartable (A2-21·C: el DELETE
/// lleva el mismo predicado que la lista — antes borraba
/// cualquier fila por id, también una en subida).
Future<void> descartarFotoHuerfana(int fotoColaId) async {
  final d = await LocalDb.instance.db;
  await d.rawDelete(
      'DELETE FROM fotos_cola WHERE id = ? AND ('
      "(estado = 'error' AND EXISTS (SELECT 1 FROM ops_queue o "
      "WHERE o.op_uuid = fotos_cola.op_uuid AND o.estado = 'rechazada')) "
      "OR (estado = 'pendiente' AND creado_en < ? AND NOT EXISTS "
      '(SELECT 1 FROM ops_queue o WHERE o.op_uuid = fotos_cola.op_uuid)))',
      [fotoColaId, corteFotoPendienteVieja()]);
}

/// Ops de datos con error o rechazadas (lo que muestra F3).
Future<List<Map<String, dynamic>>> opsConError() async {
  final d = await LocalDb.instance.db;
  return d.query('ops_queue',
      where: "estado IN ('error', 'rechazada')",
      orderBy: 'creada_ts DESC');
}

/// Tamaño de la BD local en bytes (page_count × page_size).
Future<int> tamanoBdLocal() async {
  final d = await LocalDb.instance.db;
  final pc = await d.rawQuery('PRAGMA page_count');
  final ps = await d.rawQuery('PRAGMA page_size');
  final count = (pc.first.values.first as num?)?.toInt() ?? 0;
  final size = (ps.first.values.first as num?)?.toInt() ?? 0;
  return count * size;
}

/// Registra una herramienta de F5 en la auditoría local.
Future<void> registrarAccionMantenimiento(
    String accion, Map<String, dynamic> detalle) async {
  final auth = AuthService();
  await LocalDb.instance.auditoriaInsert(
    actorId: '${auth.telegramId ?? 0}',
    actorNombre: 'Dueño',
    accion: accion,
    objetoTipo: 'mantenimiento_panel',
    objetoId: 'F5',
    detalle: detalle,
    dispositivoId: '${auth.userId ?? 'local'}',
  );
}

// ---------------------------------------------------------------------------
// H5 — Copia de seguridad (exportar solo, copia en frío)
// ---------------------------------------------------------------------------

/// Aviso fijo de H5 (texto del veredicto, sin recortar).
const kAvisoCopiaFria = 'Esta copia es para resguardo o rescate técnico '
    'externo; la app no tiene botón de restaurar en esta versión. Si '
    'tienes operaciones pendientes de subir, sincroniza antes de exportar';

// ---------------------------------------------------------------------------
// H2 — Registro mensual: visor + copiar resumen en Markdown
// ---------------------------------------------------------------------------

/// Bloque Markdown del mes, con los números exactos que la app sabe.
/// La app nunca escribe el archivo maestro: el dueño lo pega donde
/// quiera (botón «Copiar resumen en Markdown»).
String resumenMensualMarkdown({
  required String mes,
  required ResumenIngresos ingresos,
  required int pagaron,
  int? altas,
  int? bajas,
}) {
  final b = StringBuffer()
    ..writeln('# Registro mensual — $mes')
    ..writeln()
    ..writeln('## Ingresos');
  // 20×20 T3 · M01-15: los métodos y conceptos en cero
  // NO se imprimen (regla de la casa: filas en cero no
  // aparecen, también en los textos que salen); el
  // Total siempre va.
  if (ingresos.efectivo != 0) {
    b.writeln('- Efectivo: ${ingresos.efectivo.toStringAsFixed(0)} CUP');
  }
  if (ingresos.transferencia != 0) {
    b.writeln(
        '- Transferencia: ${ingresos.transferencia.toStringAsFixed(0)} CUP');
  }
  b.writeln('- Total: ${ingresos.total.toStringAsFixed(0)} CUP');
  for (final c in kConceptosC5) {
    final v = ingresos.porConcepto[c]!;
    if (v == 0) continue;
    b.writeln(
        '- ${c[0].toUpperCase()}${c.substring(1)}: ${v.toStringAsFixed(0)} CUP');
  }
  b
    ..writeln()
    ..writeln('## Clientes')
    ..writeln('- Pagaron el mes: $pagaron')
    // Altas/bajas: la app no guarda fecha de alta en el espejo, así
    // que no se inventa un número: se deja al archivo maestro.
    ..writeln(
        '- Altas: ${altas ?? '— (se dicta en el archivo maestro)'}')
    ..writeln(
        '- Bajas: ${bajas ?? '— (se dicta en el archivo maestro)'}');
  return b.toString();
}

/// Mes 'YYYY-MM' de hoy en Habana (para C2/H2 por defecto).
String mesHabanaActual() => hoyHabanaIso().substring(0, 7);

/// Convierte un ISO/fecha a 'YYYY-MM-DD' o '' si no se puede.
/// (Nombre distinto de `fechaCorta` de negocio.dart, que recorta a N
/// caracteres arbitrarios.)
String fechaCorta10(String? v) =>
    (v != null && v.length >= 10) ? v.substring(0, 10) : '';

/// Serializa un mapa de ajustes para mostrarlo en H1 (sin secretos).
/// (1.36 H-B4 136-1077) claves de ajustes VISIBLES en un
/// volcado para mostrar/compartir: precios, tasa y
/// plantillas del negocio. Todo lo demás (claves internas
/// o futuras) no sale; y cualquier clave con pinta de
/// secreto se enmascara aunque esté en la lista.
const Set<String> kClavesAjustesVisibles = {
  'tasa_usd',
  'mensualidad',
  'mensualidad_menores',
  'pago_diario',
  'pago_semanal',
  'pago_quincenal',
  'pago_entrenador_por_cliente',
  'tipos_pago',
  'metodos_aceptados',
  'servicio_precios_metodo',
  'promo_suplementos',
  'plantillas_wa',
  'textos_base',
  'horario_turnos',
  'horario_excepciones',
};

bool _claveAjusteSensible(String k) {
  final s = k.toLowerCase();
  return s.contains('token') ||
      s.contains('clave') ||
      s.contains('password') ||
      s.contains('secret') ||
      s.contains('api_key') ||
      s.contains('apikey');
}

String ajustesParaMostrar(Map<String, dynamic> ajustes) {
  final b = StringBuffer();
  for (final e in ajustes.entries) {
    if (!kClavesAjustesVisibles.contains(e.key)) continue;
    b.writeln(
        '${e.key}: ${_claveAjusteSensible(e.key) ? '••••••' : e.value}');
  }
  return b.toString();
}

/// Helper JSON tolerante (las filas espejo llegan como mapas).
Map<String, dynamic> mapaSeguro(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return v.map((k, e) => MapEntry('$k', e));
  if (v is String) {
    try {
      return jsonDecode(v) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }
  return {};
}
