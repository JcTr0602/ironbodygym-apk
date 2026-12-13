/// T5 (1.20): expediente de diferencia de caja — cuando al
/// liquidar el pendiente de un entrenador falta dinero y
/// NO es el arrastre normal, el dueño abre un expediente
/// con la causa y su resolución. Nada se descuenta solo:
/// el expediente es registro y transparencia.
///
/// El expediente lo crea el SERVIDOR con los datos de la
/// liquidación (monto, entrenador, moneda, fecha): la app
/// solo manda el liquidacion_id (al liquidar, la marca va
/// dentro de la propia op liquidar_caja). Abrir y resolver
/// son ops solo del dueño; el servidor las vuelve a exigir.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'localdb.dart';
import 'sync.dart';

/// 1.50 A5a-34: decodifica el payload de una op aceptando
/// Map o String JSON (antes `jsonDecode(op['payload'] as
/// String)` descartaba en silencio las ops cuyo payload ya
/// venía como Map, perdiendo overlays y guardas
/// anti-duplicado). Null si es ilegible, CON bitácora.
Map<String, dynamic>? payloadOpDiferencias(
    Map<String, dynamic> op) {
  final crudo = op['payload'];
  if (crudo is Map) return Map<String, dynamic>.from(crudo);
  try {
    final d = jsonDecode(crudo as String);
    if (d is Map) return Map<String, dynamic>.from(d);
  } catch (e) {
    AppLog.error('diferencias', 'payload_ilegible',
        d: 'op=${op['op_uuid']} tipo=${op['tipo']}: $e');
    return null;
  }
  AppLog.error('diferencias', 'payload_ilegible',
      d: 'op=${op['op_uuid']} tipo=${op['tipo']}: no es un mapa');
  return null;
}

/// Clasificaciones cerradas de resolución (las mismas que
/// valida el servidor).
const kResolucionesDiferencia = [
  'vuelto',
  'retiro',
  'marcado',
  'sobrante',
  'ajuste',
  'otro',
];

/// Etiqueta legible de cada clasificación de resolución.
String etiquetaResolucionDiferencia(String? resolucion) {
  switch (resolucion) {
    case 'vuelto':
      return 'Vuelto mal dado';
    case 'retiro':
      return 'Retiro no registrado';
    case 'marcado':
      return 'Cobro mal marcado';
    case 'sobrante':
      return 'Apareció el dinero';
    case 'ajuste':
      return 'Ajuste del dueño';
    case 'otro':
      return 'Otro';
    default:
      return 'Sin resolver';
  }
}

/// Diferencia de una liquidación (esperado − entregado −
/// arrastre); <= 0.01 se considera que cuadra (misma tolerancia
/// que el servidor).
/// 1.37 (137-09, ADJ-22 F32-2): el `saldo_arrastre` NO es
/// diferencia — es el resto normal de una liquidación parcial
/// que sigue pendiente y se recoge en la siguiente; contarlo
/// como diferencia pintaba como pérdida lo que solo era
/// arrastre.
double? diferenciaDeLiquidacion(Map<String, dynamic> liq) {
  // 1.50 A5a-29: null HONESTO cuando falta el esperado o el
  // entregado — antes el ausente valía 0 y una liquidación
  // incompleta pintaba diferencia 0 («cuadrada») y hasta
  // ofrecía expediente sobre una cifra inventada. Como
  // `montoHistorial`/`faltaLiquidacion` de caja_reglas.
  final espN = liq['monto_esperado'];
  final entN = liq['monto_entregado'];
  if (espN is! num || entN is! num) return null;
  final esp = espN.toDouble();
  final ent = entN.toDouble();
  final arr = (liq['saldo_arrastre'] as num?)?.toDouble() ?? 0;
  // F1D-19: comparar redondeado a 2 decimales (centimos).
  final d = ((esp - ent - arr) * 100).roundToDouble() / 100;
  // Auditoría 1.21 B-06: la tolerancia vive DENTRO de la función
  // (antes el doc la prometía y cada llamador debía acordarse):
  // un residuo binario de restar montos «iguales» no es diferencia.
  return d.abs() <= 0.01 ? 0 : d;
}

class DiferenciasCajaService {
  DiferenciasCajaService._();
  static final DiferenciasCajaService instance =
      DiferenciasCajaService._();
  final LocalDb _db = LocalDb.instance;
  // F1D-19: cadena que serializa check+queue de abrir/resolver
  // (equivalente local a la transaccion de conciliacion.marcar).
  static Future<void> _cadenaDif = Future.value();
  static Future<T> _enSerieDif<T>(Future<T> Function() f) {
    final anterior = _cadenaDif;
    final c = Completer<void>();
    _cadenaDif = c.future;
    return anterior.then((_) => f()).whenComplete(c.complete);
  }

  /// Todos los expedientes del espejo: abiertas primero,
  /// después por fecha (la de la liquidación), recientes
  /// primero.
  /// Argón Dinero #14: con overlay de la cola — una resolución
  /// encolada marca el expediente como resuelto AQUÍ también
  /// (antes seguía «Abierta» hasta el pull y el badge contaba
  /// de más; y desde dos teléfonos se podía resolver dos
  /// veces en la ventana), y una apertura encolada aparece
  /// como expediente provisional.
  // 1.49 (A5a-09): deduplicación de cargas CONCURRENTES de
  // [todas]. El badge (conteoAbiertas), el historial, el mapa
  // por liquidación y la vista del entrenador pedían cada uno
  // su propia lectura completa del espejo + overlay de la cola
  // aunque se lanzaran a la vez; ahora las llamadas que se
  // solapan comparten UNA ejecución. Las llamadas secuenciales
  // siguen leyendo fresco (la deduplicación muere al completar),
  // así que ningún resultado cambia ni se sirve una foto vieja.
  Future<List<Map<String, dynamic>>>? _todasEnVuelo;

  Future<List<Map<String, dynamic>>> todas() {
    final enVuelo = _todasEnVuelo;
    if (enVuelo != null) return enVuelo;
    final f = _todasFrescas();
    _todasEnVuelo = f;
    f.whenComplete(() {
      if (identical(_todasEnVuelo, f)) _todasEnVuelo = null;
    }).ignore();
    return f;
  }

  Future<List<Map<String, dynamic>>> _todasFrescas() async {
    final rows = await _db.allMirror('diferencias_caja');
    // DIN2-1-14: el espejo ya confirma estos
    // expedientes — sus lápidas locales se retiran
    // (valor '' = sin lápida).
    try {
      for (final r in rows) {
        final liqId = '${r['liquidacion_id'] ?? ''}';
        if (liqId.isNotEmpty &&
            await _db.getMeta('dif_tomb_abrir_$liqId') == '1') {
          await _db.setMeta('dif_tomb_abrir_$liqId', '');
        }
        if ('${r['estado']}' == 'resuelta' &&
            await _db.getMeta('dif_tomb_resolver_${r['id']}') == '1') {
          await _db.setMeta('dif_tomb_resolver_${r['id']}', '');
        }
      }
    } catch (_) {}
    // DIN2-1-13 (1.49): las liquidaciones locales (espejo y,
    // si aún no bajó, la op liquidar_caja en cola) para
    // derivar los datos del expediente provisional — la op
    // diferencia_abrir solo lleva el liquidacion_id.
    final liquidacionesPorId = <String, Map<String, dynamic>>{};
    try {
      for (final l in await _db.allMirror('liquidaciones_caja')) {
        final id = '${l['id'] ?? ''}';
        if (id.isNotEmpty) liquidacionesPorId[id] = l;
      }
    } catch (_) {}
    try {
      final ops = await _db.pendingOpsLectura();
      for (final op in ops) {
        if ('${op['tipo']}' != 'liquidar_caja') continue;
        // 1.50 A5a-34: payload tolerante (Map o String).
        final p = payloadOpDiferencias(op);
        if (p != null) {
          final id = '${p['liquidacion_id'] ?? ''}';
          if (id.isNotEmpty) {
            liquidacionesPorId.putIfAbsent(id, () => p);
          }
        }
      }
      final porId = <String, Map<String, dynamic>>{
        for (final r in rows) '${r['id']}': r,
      };
      final porLiquidacionId = <String, Map<String, dynamic>>{
        for (final r in rows)
          if ('${r['liquidacion_id'] ?? ''}'.isNotEmpty)
            '${r['liquidacion_id']}': r,
      };
      for (final op in ops) {
        // 1.50 A5a-34: payload tolerante (Map o String).
        final p = payloadOpDiferencias(op);
        if (p == null) continue;
        if ('${op['tipo']}' == 'diferencia_resolver') {
          final exp = porId['${p['expediente_id'] ?? ''}'];
          if (exp != null && '${exp['estado']}' == 'abierta') {
            exp['estado'] = 'resuelta';
            exp['resolucion'] = p['resolucion'];
            if (p['resolucion_nota'] != null) {
              exp['resolucion_nota'] = p['resolucion_nota'];
            }
            exp['resolucion_pendiente_sync'] = 1;
          }
        } else if ('${op['tipo']}' == 'diferencia_abrir') {
          final liqId = '${p['liquidacion_id'] ?? ''}';
          if (liqId.isNotEmpty &&
              !porLiquidacionId.containsKey(liqId)) {
            // DIN2-1-13 (1.49): el provisional nacía SOLO con
            // id/liquidacion_id/estado/fecha/explicacion —
            // sin monto, moneda ni entrenador: la bandeja lo
            // sumaba como 0, el total de abiertas lo ignoraba
            // y deEntrenador() lo excluía (filtra por un
            // entrenador_telegram_id ausente). Se derivan de
            // la liquidación local (espejo o su op en cola);
            // el servidor deriva los definitivos al aplicar,
            // pero la foto local ya no miente mientras tanto.
            final liq = liquidacionesPorId[liqId];
            final prov = <String, dynamic>{
              'id': 'pendiente-${op['op_uuid']}',
              'liquidacion_id': liqId,
              'estado': 'abierta',
              'fecha': '${liq?['creada_en'] ?? liq?['fecha'] ?? op['creada_ts'] ?? ''}',
              'explicacion': p['explicacion'],
              'pendiente_sync': 1,
              if (liq != null) ...{
                // 1.50 A5a-29: sin diferencia calculable no se
                // inventa el monto del expediente provisional.
                if (diferenciaDeLiquidacion(liq) != null)
                  'monto': diferenciaDeLiquidacion(liq),
                'moneda': LocalDb.monedaDe(liq),
                'entrenador_telegram_id':
                    liq['entrenador_telegram_id'],
                'entrenador_nombre': liq['entrenador_nombre'],
              },
            };
            rows.add(prov);
            porLiquidacionId[liqId] = prov;
          }
        }
      }
    } catch (e) {
      // 1.36 H-B2 (136-659): el overlay de ops en cola NO
      // se traga en silencio: si falla, las diferencias
      // recién abiertas/resueltas en este teléfono no se
      // verían (o se verían dos veces) sin dejar rastro.
      AppLog.error('diferencias', 'overlay_fallo', d: '$e');
    }
    rows.sort((a, b) {
      final ea = '${a['estado']}' == 'abierta' ? 0 : 1;
      final eb = '${b['estado']}' == 'abierta' ? 0 : 1;
      if (ea != eb) return ea.compareTo(eb);
      return '${b['fecha']}'.compareTo('${a['fecha']}');
    });
    return rows;
  }

  /// Cuántos expedientes siguen abiertos (badge del dueño).
  /// Con el mismo overlay que [todas] (#14).
  Future<int> conteoAbiertas() async {
    final rows = await todas();
    return rows.where((r) => '${r['estado']}' == 'abierta').length;
  }

  /// El expediente de una liquidación, si existe.
  Future<Map<String, dynamic>?> deLiquidacion(
      String liquidacionId) async {
    // F1D-19: con el overlay de todas() (aperturas en cola).
    final rows = await todas();
    for (final r in rows) {
      if ('${r['liquidacion_id'] ?? ''}' == liquidacionId) return r;
    }
    return null;
  }

  /// Mapa liquidacion_id -> expediente, para pintar el
  /// historial de liquidaciones sin una consulta por fila.
  /// Yunque R4-M7-1: con el MISMO overlay de [todas] para
  /// las aperturas encoladas — sin él, el historial leía
  /// solo el espejo y, tras abrir un expediente y recargar,
  /// el botón «Abrir expediente» reaparecía en la misma
  /// sesión para la misma liquidación.
  /// 1.39 (Argón M3B-11): se construye DESDE [todas] —
  /// esta copia solo aplicaba el overlay de ABRIR y no el
  /// de RESOLVER: un expediente resuelto en este teléfono
  /// (op aún en cola) seguía «abierta» en el historial de
  /// liquidaciones, contradiciendo a la bandeja que sí
  /// usa [todas]. Una sola fuente, los dos overlays.
  Future<Map<String, Map<String, dynamic>>> porLiquidacion()
      async {
    final rows = await todas();
    return <String, Map<String, dynamic>>{
      for (final r in rows)
        if ('${r['liquidacion_id'] ?? ''}'.isNotEmpty)
          '${r['liquidacion_id']}': r,
    };
  }

  /// Expedientes de un entrenador (su vista de resumen:
  /// abiertas y cómo se resolvieron las suyas).
  Future<List<Map<String, dynamic>>> deEntrenador(
      int telegramId) async {
    final rows = await todas();
    return rows
        .where((r) =>
            LocalDb.normalizarTelegramId(
                r['entrenador_telegram_id']) ==
            telegramId)
        .toList();
  }

  Future<void> _queueYEmpujar(
      String tipo, Map<String, dynamic> payload) async {
    await _db.queueOp(
      opUuid: const Uuid().v4(),
      tipo: tipo,
      payload: payload,
    );
    // 1.23 (auditoría extra P3): sin await — no congelar la UI.
    // Delta panel M2: helper compartido (consume el error
    // asíncrono; el try/catch de antes no lo veía).
    SyncEngine.instance.pushEnSegundoPlano();
  }

  /// Abrir el expediente de una liquidación ya hecha. El
  /// servidor deriva monto, entrenador, moneda y fecha.
  Future<void> abrir({
    required String liquidacionId,
    String? explicacion,
  }) =>
      _enSerieDif(() => _abrirImpl(
          liquidacionId: liquidacionId, explicacion: explicacion));

  Future<void> _abrirImpl({
    required String liquidacionId,
    String? explicacion,
  }) async {
    // Yunque R4-M7-1: anti-duplicado, simétrico al de
    // resolver() — una segunda apertura para la misma
    // liquidación no se encola (el espejo ya la tiene, o
    // ya hay una apertura esperando sincronizar). Sin la
    // guarda, el botón del historial reaparecía tras
    // recargar (el mapa no llevaba overlay) y un segundo
    // toque mandaba un segundo diferencia_abrir al
    // servidor.
    if (await deLiquidacion(liquidacionId) != null) {
      throw StateError(
          'Esta liquidación ya tiene su expediente.');
    }
    for (final op in await _db.pendingOpsLectura()) {
      if ('${op['tipo']}' != 'diferencia_abrir') continue;
      // 1.50 A5a-34: payload tolerante (Map o String).
      final p = payloadOpDiferencias(op);
      if (p != null &&
          '${p['liquidacion_id'] ?? ''}' == liquidacionId) {
        throw StateError(
            'Esta liquidación ya tiene un expediente en '
            'curso (esperando sincronizar).');
      }
    }
    // DIN2-1-14 (1.49): lápida local de la intención —
    // si una apertura anterior ya salió de la cola
    // (ack) pero el espejo aún no la trae, la guarda de
    // espejo+cola no la ve y se encolaría una segunda.
    // La lápida vive hasta que el espejo confirma el
    // expediente (la limpia todas()).
    if (await _db.getMeta('dif_tomb_abrir_$liquidacionId') == '1') {
      throw StateError(
          'Esta liquidación ya tiene un expediente en '
          'curso (esperando sincronizar).');
    }
    await _queueYEmpujar('diferencia_abrir', {
      'liquidacion_id': liquidacionId,
      if (explicacion != null && explicacion.trim().isNotEmpty)
        'explicacion': explicacion.trim(),
    });
    try {
      await _db.setMeta('dif_tomb_abrir_$liquidacionId', '1');
    } catch (_) {}
  }

  /// Resolver un expediente abierto con su clasificación
  /// (la nota es obligatoria para 'otro'; el servidor lo
  /// vuelve a validar, con CAS sobre estado='abierta').
  Future<void> resolver({
    required String expedienteId,
    required String resolucion,
    String? nota,
  }) =>
      _enSerieDif(() => _resolverImpl(
          expedienteId: expedienteId, resolucion: resolucion, nota: nota));

  Future<void> _resolverImpl({
    required String expedienteId,
    required String resolucion,
    String? nota,
  }) async {
    // F1D-19: clasificacion cerrada y nota obligatoria en 'otro'.
    if (!kResolucionesDiferencia.contains(resolucion)) {
      throw ArgumentError('Resolucion no valida: $resolucion');
    }
    if (resolucion == 'otro' && (nota == null || nota.trim().isEmpty)) {
      throw ArgumentError('La resolucion «otro» exige una nota.');
    }
    // Argón Dinero #14: no encolar una SEGUNDA resolución del
    // mismo expediente mientras la primera sigue en la cola
    // (el servidor la rechazaría por CAS, pero la op quedaría
    // como ruido de revisión).
    for (final op in await _db.pendingOpsLectura()) {
      if ('${op['tipo']}' != 'diferencia_resolver') continue;
      // 1.50 A5a-34: payload tolerante (Map o String).
      final p = payloadOpDiferencias(op);
      if (p != null &&
          '${p['expediente_id'] ?? ''}' == expedienteId) {
        throw StateError(
            'Este expediente ya tiene una resolución en curso '
            '(esperando sincronizar).');
      }
    }
    // DIN2-1-14: lápida simétrica de la resolución.
    if (await _db.getMeta('dif_tomb_resolver_$expedienteId') == '1') {
      throw StateError(
          'Este expediente ya tiene una resolución en curso '
          '(esperando sincronizar).');
    }
    await _queueYEmpujar('diferencia_resolver', {
      'expediente_id': expedienteId,
      'resolucion': resolucion,
      if (nota != null && nota.trim().isNotEmpty)
        'resolucion_nota': nota.trim(),
    });
    try {
      await _db.setMeta('dif_tomb_resolver_$expedienteId', '1');
    } catch (_) {}
  }
}
