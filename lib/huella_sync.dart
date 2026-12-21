/// Huella del dispositivo en el servidor (1.32 — M5 del sistema
/// de detalle de sync, SOLO el lado app; diseño
/// sync_detalle_diseno_5modulos.md EN FIRME, adjudicación de
/// Argón aplicada).
///
/// Al cerrar cada corrida de sincronización, la app hace un
/// upsert DIRECTO de su propia fila en `public.sync_dispositivos`
/// (PK (user_id, device_tag)): un latido compacto con el resultado
/// de la corrida y los conteos locales del espejo. Es lo que
/// permite al servidor (y a Jc vía el bot) saber sin tener el
/// teléfono en la mano si bajó todo, cuándo fue su última corrida
/// completa y dónde se cortó — el caso Duany que originó el
/// sistema. Solo conteos y marcas: NINGÚN dato de clientes.
///
/// Contrato de la fila (la tabla la crea la fase de servidor; el
/// puente la lee y la vuelca en gym.db):
///   user_id (uuid), device_tag (text), corrida_id (uuid),
///   fin_epoch (bigint, fin de la corrida), latido_epoch (bigint,
///   cuándo se emitió el latido), resultado (text), subidos (int),
///   bajados (int), watermark_minimo (bigint, nullable),
///   server_seq (bigint, nullable), conteos (jsonb tabla→filas),
///   rol ('dueno'|'entrenador'), version_app (text).
///
/// Reglas duras (M5-R1/R2 + encargo del Escalón 5):
/// - Escribe SOLO su fila: el upsert va con
///   `on_conflict=user_id,device_tag` y el user_id sale de la
///   sesión activa, nunca de un parámetro libre.
/// - Fuego y olvido: NUNCA lanza, NUNCA bloquea login, sync ni
///   pantalla, y su fallo NO desella la corrida ni cuenta como
///   op golpeada (no pasa por ops_queue ni por sync_ops: no toca
///   el CHECK de tipos ni la semántica de ultimo_sync_por_usuario).
/// - La tabla puede NO existir todavía: todo error (404 de
///   PostgREST, timeout de 12 s, red caída) se traga, se registra
///   (AppLog + meta `huella_ultimo_error`) y el payload queda en
///   meta `sync_reporte_pendiente` («último gana») para emitirse
///   en el siguiente cierre con conexión.
/// - Freno de emisión (M5-R2): solo se emite si (a) la corrida es
///   manual, de instalación o una bajada completa, (b) subidos > 0
///   o bajados > 0, (c) cambió el resultado respecto al último
///   reporte confirmado, o (d) pasaron ≥ 30 min desde el último
///   confirmado. Los chequeos vacíos de 2 min no generan tráfico.
/// - Los conteos locales se calculan SOLO si la emisión procede
///   de verdad (callback perezoso del motor).
library;

import 'dart:async';
import 'dart:convert';

import 'app_log.dart';
import 'config.dart';
import 'localdb.dart';

/// Transporte de la huella: POST autenticado que devuelve el
/// código HTTP. Lo inyecta el motor (sync.dart) envolviendo su
/// `_postAuth`; los tests inyectan un falso. Puede lanzar
/// (timeout, red caída): el emisor lo traga todo.
typedef TransporteHuella = Future<int> Function(
    Uri url, Map<String, String> headers, String cuerpo);

/// Meta: payload del último reporte NO confirmado («último
/// gana»: cada cierre con algo nuevo lo sustituye, nunca
/// resucita contenido viejo). Nombre fijado por el diseño M5-T.
const metaReportePendiente = 'sync_reporte_pendiente';

/// 1.53 (enjambre de sync, D7-1 + D10-9): clave del conteo de
/// ops en revisión LOCAL dentro del JSON `conteos` de la
/// huella. NO es una tabla del espejo: es la cola de este
/// teléfono (ops en 'necesita_revision' sin veredicto del
/// servidor, las que murieron aquí y el dueño no ve en su
/// pantalla de incidencias, que lee solo la tabla remota).
/// Viaja en `conteos` porque la fila de sync_dispositivos
/// tiene columnas fijas: el JSON es el único hueco libre, y
/// el contrato SYNC-12 ya admite claves ausentes («sin
/// leer») — si el conteo falla, la clave no va, nunca un 0
/// inventado.
const claveConteoRevisionLocal = 'ops_en_revision_local';

/// Meta: época (s) del último reporte confirmado por el servidor.
const metaHuellaUltimoOkEpoch = 'huella_ultimo_ok_epoch';

/// Meta: resultado del último reporte confirmado (para el
/// freno (c): «cambió el resultado»).
const metaHuellaUltimoResultado = 'huella_ultimo_resultado';

/// Meta: último error de emisión, legible desde el Diario /
/// Salud de sync (el fallo se registra, no se disfraza).
const metaHuellaUltimoError = 'huella_ultimo_error';

/// Metas: hora y resultado del último INTENTO de emisión
/// (1.50, A1-20·c) — el freno se mide desde el intento,
/// no solo desde la confirmación: con el servidor caído,
/// cada pasada automática reintentaba la emisión entera
/// porque lo confirmado quedaba viejo para siempre.
const metaHuellaUltimoIntentoEpoch = 'huella_ultimo_intento_epoch';
const metaHuellaUltimoIntentoResultado =
    'huella_ultimo_intento_resultado';

/// Freno de emisión M5-R2 (función pura, testeable sin BD ni
/// red). [tipo]/[origen] son los literales de `sync_corridas`
/// (TipoCorrida/OrigenCorrida del diario).
bool frenoEmisionHuella({
  required String tipo,
  required String origen,
  required int subidos,
  required int bajados,
  required String resultado,
  required String? ultimoResultadoConfirmado,
  required int? ultimoConfirmadoEpoch,
  required int ahoraEpoch,
  // A1-20·c: el último intento (confirmado o no).
  String? ultimoIntentoResultado,
  int? ultimoIntentoEpoch,
}) {
  // (a) corrida con intención o con peso propio.
  if (origen == 'manual' ||
      origen == 'instalacion' ||
      tipo == 'bajada_completa') {
    return true;
  }
  // (b) movió datos.
  if (subidos > 0 || bajados > 0) return true;
  // (c) cambió el desenlace respecto a lo último conocido
  // — confirmado o, si lo hay, el del último intento
  // (incluye «nunca se supo nada»: null ≠ resultado).
  final resultadoConocido =
      ultimoIntentoResultado ?? ultimoResultadoConfirmado;
  if (resultado != resultadoConocido) return true;
  // (d) latido de presencia: ≥ 30 min desde el último
  // INTENTO (A1-20·c: también si falló — frenar la pasada
  // automática sin datos ni cambio durante 30 min desde
  // que se intentó, no desde que una vez se confirmó).
  final referencia = ultimoIntentoEpoch ?? ultimoConfirmadoEpoch;
  if (referencia == null) return true;
  return ahoraEpoch - referencia >= 30 * 60;
}

/// La fila de la huella, tal cual viaja en el cuerpo del upsert
/// (función pura). Solo conteos y marcas de la corrida.
///
/// SYNC-12 (1.35) — contrato M5 de los conteos: un conteo que
/// no se pudo leer (null en [conteosLocales]) viaja como
/// CLAVE AUSENTE en el JSON, no como null ni como 0. El
/// puente vuelca `conteos` crudo a gym.db y quién lo lee en
/// el bot no es verificable desde aquí: ausencia = «sin
/// leer» sin romper a un lector viejo que espera `int`, y 0
/// sigue siendo solo el cero real.
Map<String, dynamic> filaHuellaDispositivo({
  required String userId,
  required String deviceTag,
  required String corridaId,
  required int finEpoch,
  required int latidoEpoch,
  required String resultado,
  required int subidos,
  required int bajados,
  required int? watermarkMinimo,
  required int? serverSeqAlcanzado,
  required Map<String, int?> conteosLocales,
  required String rolActivo,
  required String versionApp,
}) {
  return {
    'user_id': userId,
    'device_tag': deviceTag,
    'corrida_id': corridaId,
    'fin_epoch': finEpoch,
    'latido_epoch': latidoEpoch,
    'resultado': resultado,
    'subidos': subidos,
    'bajados': bajados,
    'watermark_minimo': watermarkMinimo,
    'server_seq': serverSeqAlcanzado,
    'conteos': {
      for (final e in conteosLocales.entries)
        if (e.value != null) e.key: e.value,
    },
    'rol': rolActivo,
    'version_app': versionApp,
  };
}

/// Emisor de la huella. El motor lo invoca (sin await) al cerrar
/// cada corrida del diario; [registrarCierre] NUNCA lanza.
class HuellaSync {
  HuellaSync({
    required this.transporte,
    LocalDb? db,
    this.timeoutEmision = const Duration(seconds: 12),
  }) : _db = db ?? LocalDb.instance;

  final TransporteHuella transporte;
  final LocalDb _db;

  /// F1F-15: cadena de serialización de emisiones — dos
  /// cierres solapados no se pisan el pendiente ni el
  /// «último confirmado» (antes registrarCierre corría
  /// sin await desde el motor y el cierre viejo podía
  /// confirmar después que el nuevo).
  static Future<void> _cadenaEmision = Future<void>.value();

  /// Tope duro de la emisión (encargo: 12 s). Envuelve al
  /// transporte inyectado: aunque el transporte no lo respete,
  /// la espera queda acotada aquí.
  final Duration timeoutEmision;

  static Uri uriUpsert() => Uri.parse(
      '${AppConfig.supabaseUrl}/rest/v1/sync_dispositivos'
      '?on_conflict=user_id,device_tag');

  static const headersUpsert = {
    'Content-Type': 'application/json',
    // 1 fila por teléfono, fusionada por su PK: nunca crece.
    'Prefer': 'resolution=merge-duplicates,return=minimal',
  };

  /// Registra el cierre de una corrida y emite la huella si el
  /// freno lo permite (o reintenta el reporte pendiente, «último
  /// gana»). Devuelve true si el servidor confirmó un reporte
  /// en esta llamada. Cualquier fallo queda registrado y el
  /// payload conservado como pendiente; jamás lanza.
  Future<bool> registrarCierre({
    required String? userId,
    required String deviceTag,
    required String corridaId,
    required String tipo,
    required String origen,
    required String estado,
    required int subidos,
    required int bajados,
    required int? serverSeq,
    required int? watermarkMin,
    required String rol,
    required String versionApp,
    required int ahoraEpoch,
    Future<Map<String, int?>> Function()? obtenerConteos,
  }) {
    // F1F-15: serializar — cada emisión espera a la anterior.
    final resultado = _cadenaEmision.then((_) => _registrarCierreInterno(
          userId: userId,
          deviceTag: deviceTag,
          corridaId: corridaId,
          tipo: tipo,
          origen: origen,
          estado: estado,
          subidos: subidos,
          bajados: bajados,
          serverSeq: serverSeq,
          watermarkMin: watermarkMin,
          rol: rol,
          versionApp: versionApp,
          ahoraEpoch: ahoraEpoch,
          obtenerConteos: obtenerConteos,
        ));
    _cadenaEmision = resultado.then((_) {}, onError: (_) {});
    return resultado;
  }

  Future<bool> _registrarCierreInterno({
    required String? userId,
    required String deviceTag,
    required String corridaId,
    required String tipo,
    required String origen,
    required String estado,
    required int subidos,
    required int bajados,
    required int? serverSeq,
    required int? watermarkMin,
    required String rol,
    required String versionApp,
    required int ahoraEpoch,
    Future<Map<String, int?>> Function()? obtenerConteos,
  }) async {
    try {
      // Sin sesión no hay fila propia que escribir (RLS manda
      // user_id = auth.uid()): no se emite ni se encola nada.
      if (userId == null || userId.isEmpty) return false;
      // 1.36 H-C2 (136-922): con device_tag vacío la fila
      // colisionaría en la PK (user_id, device_tag) con
      // cualquier otro teléfono sin tag: no se emite y el
      // motivo queda registrado.
      if (deviceTag.isEmpty) {
        await _registrarError('device_tag vacío: emisión omitida');
        return false;
      }
      // F1F-15: el freno es POR USUARIO — las metas globales
      // solo mandan si su dueño registrado es este usuario
      // (o si aún no tienen dueño: estado legado previo a
      // esta pieza, que se adopta y se firma al confirmar).
      final duenoFreno = await _db.getMeta('huella_freno_dueno');
      final frenoEsMio = duenoFreno == null || duenoFreno == userId;
      final ultimoResultado = frenoEsMio
          ? await _db.getMeta('${metaHuellaUltimoResultado}_$userId') ??
              await _db.getMeta(metaHuellaUltimoResultado)
          : null;
      final ultimoOk = frenoEsMio
          ? int.tryParse(
              await _db.getMeta('${metaHuellaUltimoOkEpoch}_$userId') ??
                  await _db.getMeta(metaHuellaUltimoOkEpoch) ??
                  '')
          : null;
      final intentoEpoch = frenoEsMio
          ? int.tryParse(
              await _db.getMeta('${metaHuellaUltimoIntentoEpoch}_$userId') ??
                  await _db.getMeta(metaHuellaUltimoIntentoEpoch) ??
                  '')
          : null;
      final intentoResultado = frenoEsMio
          ? await _db.getMeta(
                  '${metaHuellaUltimoIntentoResultado}_$userId') ??
              await _db.getMeta(metaHuellaUltimoIntentoResultado)
          : null;
      final procede = frenoEmisionHuella(
        tipo: tipo,
        origen: origen,
        subidos: subidos,
        bajados: bajados,
        resultado: estado,
        ultimoResultadoConfirmado: ultimoResultado,
        ultimoConfirmadoEpoch: ultimoOk,
        ahoraEpoch: ahoraEpoch,
        ultimoIntentoResultado: intentoResultado,
        ultimoIntentoEpoch: intentoEpoch,
      );
      Map<String, dynamic>? aEnviar;
      if (procede) {
        // Los conteos se calculan SOLO aquí: si el freno no
        // deja emitir, ni se paga su coste (M5-R2).
        var conteos = obtenerConteos == null
            ? const <String, int?>{}
            : await obtenerConteos();
        // 1.53 (D7-1 + D10-9): el conteo de ops en revisión
        // local se suma a la foto bajo su clave propia. Un
        // fallo de lectura deja la clave AUSENTE («sin
        // leer», SYNC-12) y no tumba la emisión: la huella
        // es fuego y olvido.
        try {
          conteos = {
            ...conteos,
            claveConteoRevisionLocal:
                await _db.contarOpsEnRevisionLocal(),
          };
        } catch (e) {
          AppLog.error('sync', 'huella_conteo_revision_fallo',
              d: '$e');
        }
        aEnviar = filaHuellaDispositivo(
          userId: userId,
          deviceTag: deviceTag,
          corridaId: corridaId,
          finEpoch: ahoraEpoch,
          latidoEpoch: ahoraEpoch,
          resultado: estado,
          subidos: subidos,
          bajados: bajados,
          watermarkMinimo: watermarkMin,
          serverSeqAlcanzado: serverSeq,
          conteosLocales: conteos,
          rolActivo: rol,
          versionApp: versionApp,
        );
        // «Último gana»: el estado más reciente sustituye al
        // pendiente ANTES de intentar (si el intento falla, lo
        // que queda guardado es esto, no lo viejo).
        await _db.setMeta(metaReportePendiente, jsonEncode(aEnviar));
      } else {
        // El freno no deja emitir esta corrida, pero un reporte
        // pendiente de un cierre anterior se reintenta tal cual
        // (M5-T: se emite al cierre de la siguiente corrida con
        // conexión). Si el pendiente es de OTRO usuario (cambio
        // de sesión en el mismo teléfono), no es mi fila: se
        // descarta en silencio, jamás se escribe por otro.
        final pend = await _db.getMeta(metaReportePendiente);
        if (pend != null && pend.isNotEmpty) {
          try {
            final m = Map<String, dynamic>.from(jsonDecode(pend) as Map);
            if (m['user_id'] == userId) {
              aEnviar = m;
            } else {
              await _db.borrarMeta(metaReportePendiente);
            }
          } catch (_) {
            await _db.borrarMeta(metaReportePendiente);
          }
        }
      }
      if (aEnviar == null) return false;
      final codigo = await transporte(
        uriUpsert(),
        headersUpsert,
        jsonEncode(aEnviar),
      ).timeout(timeoutEmision);
      // A1-20·c: el intento queda registrado con su hora y
      // el resultado que llevaba, confirme o no.
      try {
        await _db.setMeta(
            metaHuellaUltimoIntentoEpoch, '$ahoraEpoch');
        await _db.setMeta(metaHuellaUltimoIntentoResultado,
            '${aEnviar['resultado']}');
        await _db.setMeta(
            '${metaHuellaUltimoIntentoEpoch}_$userId', '$ahoraEpoch');
        await _db.setMeta(
            '${metaHuellaUltimoIntentoResultado}_$userId',
            '${aEnviar['resultado']}');
      } catch (_) {}
      if (codigo >= 200 && codigo < 300) {
        // F1F-15: guarda de identidad — solo se borra el
        // pendiente que ESTA emisión envió y solo se sella
        // «último confirmado» si ningún pendiente más nuevo
        // apareció durante el vuelo.
        final pendAhora = await _db.getMeta(metaReportePendiente);
        var esElEnviado = pendAhora == null;
        if (pendAhora != null) {
          try {
            final m =
                Map<String, dynamic>.from(jsonDecode(pendAhora) as Map);
            esElEnviado = m['corrida_id'] == aEnviar['corrida_id'] &&
                m['user_id'] == aEnviar['user_id'];
          } catch (_) {
            esElEnviado = false;
          }
        }
        if (esElEnviado) {
          await _db.borrarMeta(metaReportePendiente);
          await _db.setMeta(metaHuellaUltimoOkEpoch, '$ahoraEpoch');
          await _db.setMeta(
              metaHuellaUltimoResultado, '${aEnviar['resultado']}');
          // Freno por usuario (F1F-15): copia firmada.
          await _db.setMeta(
              '${metaHuellaUltimoOkEpoch}_${aEnviar['user_id']}',
              '$ahoraEpoch');
          await _db.setMeta(
              '${metaHuellaUltimoResultado}_${aEnviar['user_id']}',
              '${aEnviar['resultado']}');
          await _db.setMeta('huella_freno_dueno', '${aEnviar['user_id']}');
        }
        await _db.borrarMeta(metaHuellaUltimoError);
        return true;
      }
      // La tabla puede no existir aún (fase de servidor
      // pendiente): 404/400 de PostgREST caen aquí y se tragan
      // igual que un corte de red.
      await _registrarError('HTTP $codigo');
      return false;
    } catch (e) {
      await _registrarError('$e');
      return false;
    }
  }

  /// El fallo queda en el diario de la casa: AppLog (visible en
  /// Diagnóstico) + meta del ecosistema del Diario de sync.
  /// Tampoco esto puede lanzar.
  Future<void> _registrarError(String detalle) async {
    try {
      await _db.setMeta(metaHuellaUltimoError, detalle);
    } catch (_) {}
    try {
      AppLog.error('sync', 'huella_fallo', d: detalle);
    } catch (_) {}
  }
}
