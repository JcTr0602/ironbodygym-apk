/// T4 (1.20): conciliación de transferencias — estado que el
/// dueño pone a cada pago por transferencia tras comprobar si
/// el dinero llegó a su cuenta (pendiente / comprobada /
/// problema / rechazada). Es CONTROL, no contabilidad: la
/// transferencia pendiente sigue extendiendo la vigencia,
/// como aprobó Jc; esto solo hace visible lo no comprobado.
///
/// El estado inicial lo impone el servidor al registrar el
/// pago (el payload no puede traerlo). Los pagos anteriores
/// a T4 llegan con el campo en NULL: el lector los resuelve
/// con la misma regla que el backfill del servidor.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'auth.dart';
import 'localdb.dart';
import 'negocio.dart';
import 'sync.dart';

/// Estado de conciliación de una fila de pagos (espejo).
/// NULL o vacío -> transferencia: 'historico'; otro método:
/// 'no_aplica'.
String estadoConciliacion(Map<String, dynamic> pago) {
  final v = '${pago['conciliacion'] ?? ''}'.trim();
  if (v.isNotEmpty) return v;
  return '${pago['metodo'] ?? ''}' == 'transferencia'
      ? 'historico'
      : 'no_aplica';
}

/// 1.50 A5a-33: normalización SOLO para UI/accionabilidad
/// (trim + minúsculas). El valor que viaja como CAS al
/// servidor (`estado_esperado`) sigue siendo el crudo de
/// [estadoConciliacion], sin tocar.
String estadoConciliacionNormalizado(String estado) =>
    estado.trim().toLowerCase();

/// Estados de conciliación conocidos por la app.
const kEstadosConciliacionConocidos = {
  'pendiente',
  'comprobada',
  'problema',
  'rechazada',
  'historico',
  'no_aplica',
};

/// Etiqueta corta para chips y listas.
String etiquetaConciliacion(String estado) {
  switch (estadoConciliacionNormalizado(estado)) {
    case 'pendiente':
      return 'Por comprobar';
    case 'comprobada':
      return 'Comprobada';
    case 'problema':
      return 'Con problema';
    case 'rechazada':
      return 'Rechazada';
    case 'historico':
      return 'Sin conciliar (histórico)';
    case 'no_aplica':
    case '':
      return 'No aplica';
    default:
      // 1.50 A5a-33: un estado no vacío desconocido NO es
      // «No aplica»: se nombra como desconocido para que la
      // fila no desaparezca de la bandeja en silencio.
      return 'Estado desconocido';
  }
}

/// ¿El estado admite acción del dueño en la bandeja?
/// (pendientes y con problema son el trabajo vivo; comprobada
/// y rechazada se ven como resueltas recientes.)
/// 1.50 A5a-33: todo estado no vacío DESCONOCIDO también es
/// accionable/visible — antes un estado nuevo o en mayúsculas
/// del servidor caía fuera del conjunto exacto y la fila se
/// volvía invisible como «No aplica».
bool conciliacionAccionable(String estado) {
  final n = estadoConciliacionNormalizado(estado);
  if (n == 'pendiente' || n == 'problema') return true;
  if (n.isEmpty || kEstadosConciliacionConocidos.contains(n)) {
    return false;
  }
  return true;
}

/// 1.30 (Oleada 10, FICHA-11): la transferencia por
/// conciliar más reciente de una lista de pagos (la de
/// UN cliente): la primera por transferencia cuyo estado
/// crudo sigue accionable (pendiente o con problema —
/// el mismo criterio de la bandeja, ver
/// [conciliacionAccionable]). La lista manda en su
/// orden: la ficha la trae por fecha descendente. Null
/// si no hay ninguna. Pura.
Map<String, dynamic>? ultimaTransferenciaPorConciliar(
    List<Map<String, dynamic>> pagos) {
  for (final p in pagos) {
    // Yunque 4 (L5-2): un pago anulado no se ofrece para
    // conciliar — el servidor borra la fila al aplicar la
    // anulación. La función es pura (no lee la cola): la
    // marca del JSON cubre el camino de este teléfono,
    // que es el de la ficha.
    if (p['anulado'] == 1 || p['anulado'] == true) continue;
    if ('${p['metodo'] ?? ''}' == 'transferencia' &&
        conciliacionAccionable(estadoConciliacion(p))) {
      return p;
    }
  }
  return null;
}

/// Servicio de conciliación: encola la op del dueño (el
/// servidor valida dueño, CAS por estado esperado y la nota
/// obligatoria en problema/rechazada).
class ConciliacionService {
  ConciliacionService._();
  static final ConciliacionService instance =
      ConciliacionService._();
  final LocalDb _db = LocalDb.instance;

  /// 1.39 (Argón M6-04): costura de test para la guarda de
  /// dueño de [marcar] (patrón de la casa: cf.
  /// servicioInvitadosParaTest). En producción vale null y
  /// manda la sesión real.
  @visibleForTesting
  static bool Function()? duenoParaTest;

  static bool get _esDueno {
    final t = duenoParaTest;
    if (t != null) return t();
    try {
      return AuthService().isOwner;
    } catch (_) {
      return false;
    }
  }

  /// (M2-A A10) marca de conciliación AÚN EN COLA para un
  /// pago: pagoId → estado destino de la ÚLTIMA op encolada.
  /// La bandeja la pinta sobre el espejo para que lo ya
  /// marcado no siga saliendo «por comprobar» hasta que el
  /// sync baje la fila nueva.
  /// 1.49 (A5a-17): extracción ÚNICA de la marca de una op
  /// `marcar_conciliacion` (pago_id + estado destino del
  /// payload). Los dos escáneres —el de la cola viva
  /// [_marcasEnCola] y el detallado por estado de op
  /// [_marcasDetalladas]— decodificaban el payload cada uno
  /// por su cuenta: si el formato cambiaba en uno, la guarda
  /// y el overlay divergían. Cada escáner conserva SU fuente
  /// y SU criterio de estados; solo la extracción se comparte.
  static (int, String)? _marcaDeOp(Map<String, dynamic> op) {
    try {
      // 1.50 A5a-34: el payload puede venir ya como Map (lo
      // demostrado en tarifas): antes el cast `as String`
      // lanzaba y la marca se perdía en silencio, con su
      // guarda anti-duplicado.
      final crudo = op['payload'];
      final p = crudo is Map
          ? Map<String, dynamic>.from(crudo)
          : jsonDecode(crudo as String) as Map<String, dynamic>;
      final id = (p['pago_id'] as num?)?.toInt();
      final est = '${p['estado'] ?? ''}';
      if (id == null || est.isEmpty) return null;
      return (id, est);
    } catch (e) {
      // 1.50 A5a-34: el descarte ya no es mudo.
      AppLog.error('conciliacion', 'marca_payload_ilegible',
          d: 'op=${op['op_uuid']}: $e');
      return null;
    }
  }

  Future<Map<int, String>> _marcasEnCola({DatabaseExecutor? txn}) async {
    final out = <int, String>{};
    for (final op in await _db.pendingOpsLectura(txn: txn)) {
      if ('${op['tipo']}' != 'marcar_conciliacion') continue;
      final marca = _marcaDeOp(op);
      if (marca != null) out[marca.$1] = marca.$2;
    }
    return out;
  }

  /// 1.39 (Argón M6-04): marcas de conciliación con el
  /// ESTADO DE LA OP incluido — el mapa viejo perdía si la
  /// op seguía viva, estaba en error o el servidor ya la
  /// había RECHAZADO, y la bandeja pintaba el destino como
  /// estado final en los tres casos (una marca en error
  /// salía en «Resueltas recientes» con chip verde).
  /// pagoId → (destino, estadoOp, motivo del servidor).
  /// Manda la ÚLTIMA op por creada_ts.
  Future<Map<int, ({String destino, String estadoOp, String? motivo})>>
      _marcasDetalladas() async {
    final out =
        <int, ({String destino, String estadoOp, String? motivo})>{};
    final ops = await _db.opsDeTipo('marcar_conciliacion',
        estados: const ['pendiente', 'enviada', 'error', 'rechazada']);
    for (final op in ops) {
      final marca = _marcaDeOp(op);
      if (marca == null) continue;
      final (id, est) = marca;
      final estadoOp = '${op['estado'] ?? ''}';
      out[id] = (
        destino: est,
        estadoOp: estadoOp,
        motivo: (estadoOp == 'error' || estadoOp == 'rechazada')
            ? LocalDb.motivoServidorDeOp(op)
            : null,
      );
    }
    return out;
  }

  Future<void> marcar({
    required int pagoId,
    required String estado,
    required String estadoEsperado,
    String? nota,
    // 1.50 A5a-08: el lote encola todas sus marcas y empuja
    // UNA sola vez al final; el llamador individual empuja
    // como siempre.
    bool empujar = true,
  }) async {
    // 1.39 (Argón M6-04): validaciones EN EL SERVICIO (la
    // raíz), no solo en el diálogo — la ficha ofrece el
    // mismo diálogo y cualquier llamador futuro hereda las
    // reglas: solo el dueño concilia; 'pendiente' NO es un
    // destino (desmarcaría el pago y lo sacaría de la
    // bandeja sin dejar rastro); y de una 'comprobada' no
    // se sale desde aquí (el servidor la protege con su
    // CAS: el intento nacería muerto).
    if (!_esDueno) {
      throw StateError(
          'Solo el dueño puede conciliar transferencias.');
    }
    if (estado == 'pendiente') {
      throw ArgumentError(
          'El destino no puede ser «pendiente»: elige '
          'comprobada, problema o rechazada.');
    }
    if (estado != 'comprobada' &&
        estado != 'problema' &&
        estado != 'rechazada') {
      throw ArgumentError('Destino de conciliación no válido: '
          '$estado.');
    }
    // F1D-19: el servidor exige nota para problema/rechazada.
    if ((estado == 'problema' || estado == 'rechazada') &&
        (nota == null || nota.trim().isEmpty)) {
      throw ArgumentError(
          'Para marcar «$estado» hay que escribir la nota.');
    }
    if (estadoEsperado == 'comprobada') {
      throw StateError(
          'Ese pago ya está comprobado: no se puede volver '
          'a marcar.');
    }
    // (M2-A A10) anti-duplicado: el doble toque encolaba dos
    // marcas para el mismo pago; la segunda rebotaba en el
    // servidor (su CAS espera el estado crudo del espejo, que
    // la primera ya había movido) y caía a revisión como
    // incidencia fantasma.
    // Corrección A3-D1 (auditorías 1.28): la comprobación y
    // el encolado van en UNA transacción leyendo solo por
    // txn — antes eran check-then-act en pasos separados y
    // dos marcadas concurrentes (el lote y el diálogo, o un
    // doble toque del lote) podían pasar ambas el check y
    // encolar dos ops para el mismo pago.
    final d = await _db.db;
    await d.transaction((txn) async {
      if ((await _marcasEnCola(txn: txn)).containsKey(pagoId)) {
        throw StateError(
            'Este pago ya tiene una marca de conciliación en '
            'cola de sincronización: espera a que sincronice.');
      }
      await _db.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'marcar_conciliacion',
        payload: {
          'pago_id': pagoId,
          'estado': estado,
          'estado_esperado': estadoEsperado,
          if (nota != null && nota.trim().isNotEmpty)
            'nota': nota.trim(),
        },
        txn: txn,
      );
    });
    // 1.23 (auditoría extra P3): sin await — no congelar la UI.
    // Delta panel M2: helper compartido (consume el error
    // asíncrono; el try/catch de antes no lo veía).
    // 1.50 A5a-08: en lote, el empuje lo hace el lote una vez.
    if (empujar) SyncEngine.instance.pushEnSegundoPlano();
  }

  /// (M2-BC B4) Conciliación EN LOTE: marca como
  /// «comprobada» una lista de filas de la bandeja en una
  /// sola pasada. Cada fila se marca por la vía normal
  /// ([marcar], con su CAS por el estado CRUDO del espejo y
  /// su anti-duplicado): la que ya tenía marca en cola o
  /// falla por cualquier causa se OMITE y se cuenta, sin
  /// tumbar el lote entero. Devuelve cuántas se marcaron y
  /// cuántas se omitieron.
  Future<({int marcadas, int omitidas})> marcarLoteComprobadas(
      List<Map<String, dynamic>> filas) async {
    var marcadas = 0;
    var omitidas = 0;
    for (final f in filas) {
      final id = (f['id'] as num?)?.toInt();
      if (id == null) {
        omitidas++;
        continue;
      }
      try {
        // 1.50 A5a-08: sin empuje por fila — N marcas ya no
        // disparan N pushes ni N pasadas del motor; el lote
        // empuja una sola vez al final si marcó algo.
        await marcar(
          pagoId: id,
          estado: 'comprobada',
          estadoEsperado: estadoConciliacion(f),
          empujar: false,
        );
        marcadas++;
      } catch (_) {
        omitidas++;
      }
    }
    if (marcadas > 0) SyncEngine.instance.pushEnSegundoPlano();
    return (marcadas: marcadas, omitidas: omitidas);
  }

  /// Pagos por transferencia del espejo con su estado ya
  /// resuelto, ordenados por fecha descendente.
  /// (M2-A A10) Overlay de la cola: si hay una marca
  /// `marcar_conciliacion` sin sincronizar para el pago, el
  /// estado MOSTRADO es el de la op (con `_conciliacionEnCola`)
  /// — antes lo marcado seguía contando «por comprobar» en la
  /// bandeja y en el badge hasta que bajaba el espejo. El
  /// estado CRUDO del espejo sigue disponible con
  /// [estadoConciliacion] sobre la fila: es el que el CAS del
  /// servidor espera como `estado_esperado`.
  /// 1.39 (Argón M6-04): el overlay SOLO viste el destino
  /// cuando la op sigue VIVA ('pendiente'/'enviada'). Si la
  /// op está en 'error' o el servidor la RECHAZÓ, el destino
  /// NO se pinta como estado: la fila conserva su estado
  /// real y expone `_conciliacionEstadoOp`,
  /// `_conciliacionDestinoEnCola` y `_conciliacionErrorOp`
  /// para que la bandeja la enseñe como lo que es (pendiente
  /// de sincronizar / con error / rechazada), no resuelta.
  Future<List<Map<String, dynamic>>> transferencias() async {
    final rows = await _db.mirrorFiltrado(
        'pagos', {'metodo': 'transferencia'});
    // Yunque 4 (L5-2): fuera las transferencias anuladas
    // (marca + anulación viva en cola, el par de la casa):
    // la bandeja, el badge y el lote no deben ofrecer
    // conciliar un pago que el servidor borra al aplicar
    // la anulación (la op nacería muerta).
    final anuladosCola = await _db.pagosAnuladosEnCola();
    final vigentes = [
      for (final r in rows)
        if (!esPagoAnulado(r, anuladosCola)) r,
    ];
    final marcas = await _marcasDetalladas();
    final res = <Map<String, dynamic>>[];
    for (final r in vigentes) {
      final id = (r['id'] as num?)?.toInt();
      final marca = id == null ? null : marcas[id];
      final fila = <String, dynamic>{...r};
      if (marca == null) {
        fila['_conciliacion'] = estadoConciliacion(r);
      } else {
        final viva =
            marca.estadoOp == 'pendiente' || marca.estadoOp == 'enviada';
        fila['_conciliacion'] =
            viva ? marca.destino : estadoConciliacion(r);
        fila['_conciliacionEstadoOp'] = marca.estadoOp;
        fila['_conciliacionDestinoEnCola'] = marca.destino;
        if (marca.estadoOp == 'error' ||
            marca.estadoOp == 'rechazada') {
          if (marca.motivo != null) {
            fila['_conciliacionErrorOp'] = marca.motivo;
          }
        }
        // En cola = la marca aún puede llegar (viva o en
        // error reintentable); una rechazada ya tuvo su
        // respuesta y no bloquea una marca nueva.
        if (marca.estadoOp != 'rechazada') {
          fila['_conciliacionEnCola'] = true;
        }
      }
      res.add(fila);
    }
    res.sort((a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
    return res;
  }

  /// Cuántas transferencias esperan comprobación
  /// (pendientes + con problema), para el badge del dueño.
  Future<int> conteoPorComprobar() async {
    final rows = await transferencias();
    return rows
        .where((r) => conciliacionAccionable(
            r['_conciliacion'] as String))
        .length;
  }
}
