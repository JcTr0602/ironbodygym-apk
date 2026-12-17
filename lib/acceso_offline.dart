import 'dart:async';

import 'package:uuid/uuid.dart';

import 'acceso_app_cache.dart';
import 'localdb.dart';
import 'sync.dart';

/// Cura offline de acceso (post-1.51): las acciones de acceso a
/// la app de Clientes (bloquear, desbloquear, revocar,
/// reactivar, forzar cambio de PIN, cerrar sesión, cambiar el
/// teléfono y resetear el PIN) dejan de ser una RPC directa que
/// moría sin red y pasan a ser OPS de la cola, como el resto de
/// escrituras de la casa:
///
/// 1. La decisión se encola en ops_queue (pendiente) y en el
///    mismo gesto se refleja en la foto local de accesos: la
///    app del gym la ve HECHA al momento, con su marca de
///    «pendiente de aplicar».
/// 2. El push sale sin esperar (patrón de la casa); con red, el
///    servidor aplica la MISMA RPC de siempre y la op queda
///    aplicada. Sin red, queda pendiente y sube sola al volver
///    la conexión, en orden con las demás.
/// 3. La autoridad sigue siendo del servidor: si la RPC
///    rechaza (el cliente ya no tiene acceso, el teléfono ya
///    es de otro…), la op cae en la cola de incidencias con su
///    motivo y el reflejo optimista local se revierte.
///
/// El reseteo de PIN es el caso delicado: el cliente está EN
/// PERSONA y hay que entregarle el PIN en el acto. El teléfono
/// lo genera con el mismo algoritmo de la RPC viva (uniforme
/// 100000–999999, nunca 123456), lo enseña al momento y lo
/// manda dentro de la op; el servidor lo fija tal cual con la
/// RPC gemela `resetear_pin_cliente_fijado`. Los reintentos
/// fijan siempre el MISMO PIN: el entregado.

/// Resultado triestado de una acción de acceso encolada
/// (estándar de la casa: nada de null ambiguo).
class ResultadoAccesoOffline {
  /// La op subió y el servidor la confirmó en este mismo gesto.
  final bool aplicada;

  /// La op quedó en cola (sin red o sin confirmación aún): la
  /// decisión se ve hecha en local, marcada pendiente.
  final bool pendiente;

  /// El servidor la rechazó: motivo en llano, ya revertido el
  /// reflejo local. [error] trae el motivo.
  final String? error;

  /// PIN temporal fijado en local (solo reseteo de PIN): es el
  /// que se entrega al cliente; el servidor fijará este mismo.
  final String? pinTemporal;

  const ResultadoAccesoOffline._({
    this.aplicada = false,
    this.pendiente = false,
    this.error,
    this.pinTemporal,
  });

  factory ResultadoAccesoOffline.aplicada({String? pinTemporal}) =>
      ResultadoAccesoOffline._(aplicada: true, pinTemporal: pinTemporal);

  factory ResultadoAccesoOffline.pendiente({String? pinTemporal}) =>
      ResultadoAccesoOffline._(pendiente: true, pinTemporal: pinTemporal);

  factory ResultadoAccesoOffline.rechazada(String motivo) =>
      ResultadoAccesoOffline._(error: motivo);

  bool get rechazada => error != null;
}

class AccesoOfflineService {
  AccesoOfflineService._();
  static final AccesoOfflineService instance = AccesoOfflineService._();

  /// Gancho de test: si no es null, sustituye al push real
  /// (los tests simulan «sin red», «el servidor confirma» o
  /// «el servidor rechaza» sin tocar Supabase).
  static Future<void> Function()? pushParaTest;

  Future<void> _empujar() async {
    final gancho = pushParaTest;
    if (gancho != null) {
      await gancho();
      return;
    }
    await SyncEngine.instance.push();
  }

  /// Encola la acción, refleja el cambio en la foto local y
  /// dispara el push. Es el corazón de la cura; los envoltorios
  /// tipados de abajo solo arman el payload.
  ///
  /// [esperarConfirmacion]: la UI de estas acciones ya esperaba
  /// la RPC (spinner «Procesando…»); aquí se espera al push con
  /// el mismo tope histórico (12 s) para poder decir la verdad:
  /// aplicada, pendiente o rechazada con su motivo.
  Future<ResultadoAccesoOffline> ejecutar(
    String tipo,
    Map<String, dynamic> payload, {
    String? pinTemporal,
    bool esperarConfirmacion = true,
  }) async {
    final antes = AccesoAppCache.instance.obtener(
        (payload['cliente_id'] as num).toInt());
    final opUuid = const Uuid().v4();
    await LocalDb.instance.queueOp(
        opUuid: opUuid, tipo: tipo, payload: payload);
    // Reflejo local en el mismo gesto que encola: la app ve la
    // decisión hecha, marcada pendiente de aplicar.
    if (antes != null) {
      AccesoAppCache.instance
          .aplicarCambioLocal(accesoTrasOp(antes, tipo, payload));
    } else {
      AccesoAppCache.instance.invalidar();
    }
    if (!esperarConfirmacion) {
      unawaited(_empujar().then((_) {}, onError: (_) {}));
      return ResultadoAccesoOffline.pendiente(pinTemporal: pinTemporal);
    }
    try {
      await _empujar().timeout(const Duration(seconds: 12));
    } catch (_) {
      // Sin red o push lento: la op queda pendiente, que es
      // justo el comportamiento pedido. No es un error.
    }
    final estado = await LocalDb.instance.estadoOp(opUuid);
    if (estado == 'aplicada') {
      return ResultadoAccesoOffline.aplicada(pinTemporal: pinTemporal);
    }
    if (estado == 'rechazada' ||
        estado == 'descartada' ||
        estado == 'necesita_revision') {
      final motivo = await LocalDb.instance.errorOp(opUuid);
      // La autoridad es del servidor: su «no» deshace el
      // reflejo optimista (vuelve la foto previa a ESTA
      // acción) y la foto se recarga de la verdad en cuanto
      // haya red — la op queda además en la cola de
      // incidencias con su motivo, como todas las demás.
      if (antes != null) {
        AccesoAppCache.instance.aplicarCambioLocal(antes);
      }
      AccesoAppCache.instance.invalidar();
      unawaited(AccesoAppCache.instance.cargar());
      return ResultadoAccesoOffline.rechazada(
          (motivo == null || motivo.trim().isEmpty)
              ? 'El servidor no aplicó el cambio.'
              : motivo.trim());
    }
    // 'pendiente' / 'enviada' / 'error' (reintentable): la
    // decisión sigue en pie en local y subirá sola.
    return ResultadoAccesoOffline.pendiente(pinTemporal: pinTemporal);
  }

  /// [hastaIso]: el instante de fin del bloqueo YA formateado
  /// por la UI con isoHabana (hora de calendario de La Habana,
  /// como hacía la RPC directa), o null = indefinido.
  Future<ResultadoAccesoOffline> bloquear(
    int clienteId, {
    String? hastaIso,
    String? motivo,
  }) =>
      ejecutar('acceso_bloquear', {
        'cliente_id': clienteId,
        'hasta': hastaIso,
        'motivo': motivo,
      });

  Future<ResultadoAccesoOffline> desbloquear(int clienteId) =>
      ejecutar('acceso_desbloquear', {'cliente_id': clienteId});

  Future<ResultadoAccesoOffline> revocar(int clienteId) =>
      ejecutar('acceso_revocar', {'cliente_id': clienteId});

  Future<ResultadoAccesoOffline> reactivar(int clienteId) =>
      ejecutar('acceso_reactivar', {'cliente_id': clienteId});

  Future<ResultadoAccesoOffline> forzarCambioPin(int clienteId) =>
      ejecutar('acceso_forzar_cambio_pin', {'cliente_id': clienteId});

  Future<ResultadoAccesoOffline> cerrarSesion(int clienteId) =>
      ejecutar('acceso_cerrar_sesion', {'cliente_id': clienteId});

  Future<ResultadoAccesoOffline> cambiarTelefono(
          int clienteId, String telefono) =>
      ejecutar('acceso_cambiar_telefono', {
        'cliente_id': clienteId,
        'telefono': telefono,
      });

  /// Reseteo de PIN: fija el PIN en local (generado aquí, con
  /// el algoritmo del servidor) y lo encola dentro de la op.
  /// El PIN devuelto en el resultado es el que se entrega al
  /// cliente, suba la op ahora o dentro de una hora.
  Future<ResultadoAccesoOffline> resetearPin(int clienteId) {
    final pin = generarPinTemporalAcceso();
    return ejecutar(
      'acceso_resetear_pin',
      {'cliente_id': clienteId, 'pin': pin},
      pinTemporal: pin,
    );
  }
}
