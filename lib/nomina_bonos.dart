/// Bonos manuales de nómina (Fase A 2026-10-25, A4).
///
/// ANTES los bonos vivían en SharedPreferences (clave
/// `nomina_bonos_YYYY_M`, solo en este teléfono): el servidor y
/// los demás teléfonos no los veían y se perdían al cambiar de
/// teléfono. AHORA viven en gym.db sincronizado, con el mismo
/// patrón que los adelantos (espejo + ops pendientes):
///
/// - La app encola `registrar_bono_nomina` /
///   `eliminar_bono_nomina` (ver abajo el contrato para el
///   servidor) y lee el espejo `nomina_bonos` + las ops aún
///   pendientes de ESTE teléfono, fusionadas por `bono_uuid`
///   ([fusionarBonosNomina], pura y testeable).
/// - La primera lectura del mes en curso migra los bonos que
///   queden en SharedPreferences (la UI pasa la lista vieja a
///   [migrarDesdePrefs] y luego borra las claves. 1.14 (Fix 4):
///   el sello de migración vive en la MISMA transacción SQLite
///   que las ops: si la app se cierra a mitad, o no entró nada
///   (rollback: se reintenta limpio) o entró todo con sello (la
///   UI ve el sello, no re-encola y solo borra las prefs). El
///   comentario viejo («cada bono lleva un uuid nuevo») NO
///   evitaba duplicar: un uuid nuevo por reintento DUPLICA.
///
/// CONTRATO PENDIENTE PARA EL SERVIDOR (no implementado aquí;
/// lo ejecuta el agente del servidor, no esta app):
/// - Ops `registrar_bono_nomina` {bono_uuid, mes ('YYYY-MM'),
///   entrenador ('ambos'|'duany'|'gabriel'), monto, nota?,
///   creado_en} y `eliminar_bono_nomina` {bono_uuid} en el CHECK
///   de sync_ops, con handlers que escriban en una tabla
///   `nomina_bonos` de gym.db (id = bono_uuid).
/// - Vista `sync_nomina_bonos` (plana, como las de Fase A) con
///   columnas id, bono_uuid, mes, entrenador, monto, nota,
///   creado_en, sync_seq. Si en vez de borrar la fila el
///   servidor la marca, debe publicar `eliminada = 1`: la
///   fusión descarta esas filas. Si la fila se borra del espejo,
///   la fusión la deja de ver sola (sin purga local: el espejo
///   no está en tablasPurgables a propósito, igual que
///   solicitudes_adelanto).
/// - Hasta que el servidor lo tenga, los bonos solo existen en
///   el espejo local (vacio) + las ops pendientes de este
///   teléfono: la UI los muestra igual y subirán cuando el
///   servidor acepte las ops (si el servidor rechaza una op,
///   queda en la cola como cualquier otra op y la UI la sigue
///   mostrando; NO se pierde el bono).
library;

import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'localdb.dart';
import 'nomina_calc.dart';
import 'tiempo.dart';

/// Tipos de op nuevos de A4 (van al CHECK de sync_ops ANTES de
/// que ningún teléfono los envíe, igual que los de Bloque 3).
const String kTipoOpRegistrarBonoNomina = 'registrar_bono_nomina';
const String kTipoOpEliminarBonoNomina = 'eliminar_bono_nomina';

/// PURO (testeable sin BD): fusiona el espejo `nomina_bonos` con
/// las ops pendientes de este teléfono.
///
/// - El espejo manda por `bono_uuid`: una op pendiente cuyo bono
///   ya bajó al espejo no se duplica.
/// - Una op `eliminar_bono_nomina` pendiente oculta la fila (del
///   espejo o de otra op pendiente) hasta que el servidor la
///   aplique y la fila desaparezca del espejo.
/// - Las filas del espejo marcadas `eliminada` (1/true/'1') se
///   descartan (contrato alternativo al borrado físico).
/// - La forma devuelta es la misma que usaban las preferencias
///   ({id, entrenador, monto, nota, creado_en, mes}), para que
///   [NominaCalc.bonosPara] no cambie.
/// - 1.28 (M3-A4): [opsRechazadas] trae las ops registrar en
///   estado 'rechazada' o 'necesita_revision'. Sin esto, un
///   bono RECHAZADO por el servidor DESAPARECÍA de la nómina
///   (su op sale de la lectura de pendientes y el espejo nunca
///   lo tendrá), contra el contrato de la cabecera de este
///   archivo («la UI la sigue mostrando; NO se pierde el
///   bono»). Esas entradas llevan `'rechazado': true`: se
///   MUESTRAN con el aviso, pero NominaCalc NO las suma (el
///   dinero rechazado no se paga). Sin ventana de tiempo: un
///   rechazo no caduca solo.
/// 1.49 (A9a-11): la normalización de UN bono a la forma
/// común {id, bono_uuid, mes, entrenador, monto, nota,
/// creado_en} ÚNICA: la repetían el espejo, las ops
/// pendientes y las rechazadas de [fusionarBonosNomina],
/// y la extracción de bono_uuid de las ops eliminar se
/// repetía en dos bucles. Monto tolerante (#5) en un solo
/// sitio.
Map<String, dynamic> _bonoNormalizado(
    String uuid, Map<String, dynamic> f,
    {bool rechazado = false}) {
  return {
    'id': uuid,
    'bono_uuid': uuid,
    'mes': '${f['mes'] ?? ''}',
    'entrenador': '${f['entrenador'] ?? 'ambos'}',
    // #5 (Argón nómina): monto tolerante — un monto String
    // ('500') valía 0 con el parseo directo.
    'monto': NominaCalc.montoTolerante(f['monto']) ?? 0,
    'nota': '${f['nota'] ?? ''}',
    'creado_en': '${f['creado_en'] ?? ''}',
    if (rechazado) 'rechazado': true,
  };
}

/// bono_uuid de las ops `eliminar_bono_nomina` de [ops].
Set<String> _uuidsEliminadosBonos(
    List<Map<String, dynamic>> ops) {
  final out = <String>{};
  for (final op in ops) {
    if (op['tipo'] != kTipoOpEliminarBonoNomina) continue;
    try {
      final p = jsonDecode(op['payload'] as String)
          as Map<String, dynamic>;
      final uuid = '${p['bono_uuid'] ?? ''}';
      if (uuid.isNotEmpty) out.add(uuid);
    } catch (_) {}
  }
  return out;
}

List<Map<String, dynamic>> fusionarBonosNomina({
  required List<Map<String, dynamic>> espejo,
  required List<Map<String, dynamic>> opsPendientes,
  List<Map<String, dynamic>> opsRechazadas = const [],
}) {
  final porUuid = <String, Map<String, dynamic>>{};
  for (final e in espejo) {
    // 1.28 (M3-A4): el flag puede llegar como TEXTO '1' (el
    // espejo guarda el JSON del servidor): la misma tolerancia
    // que NominaCalc (1/true/'1'). Con el cast estricto, una
    // fila eliminada con '1' RESUCITABA en la nómina.
    if (e['eliminada'] == 1 ||
        e['eliminada'] == true ||
        e['eliminada'] == '1') {
      continue;
    }
    final uuid = '${e['bono_uuid'] ?? e['id'] ?? ''}';
    if (uuid.isEmpty) continue;
    porUuid[uuid] = _bonoNormalizado(uuid, e);
  }
  final eliminados = _uuidsEliminadosBonos(opsPendientes);
  // 1.39 (Argón M5-13b): una op eliminar RECHAZADA también
  // alimenta `eliminados` — la intención del dueño quedó
  // registrada y la fila no debe resucitar en la lista solo
  // porque su eliminación salió de pendientes sin aplicarse.
  eliminados.addAll(_uuidsEliminadosBonos(opsRechazadas));
  for (final op in opsPendientes) {
    if (op['tipo'] != kTipoOpRegistrarBonoNomina) continue;
    try {
      final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final uuid = '${p['bono_uuid'] ?? ''}';
      if (uuid.isEmpty || eliminados.contains(uuid)) continue;
      // Si ya bajó al espejo, el espejo manda (no se duplica).
      if (porUuid.containsKey(uuid)) continue;
      porUuid[uuid] = _bonoNormalizado(uuid, p);
    } catch (_) {}
  }
  for (final uuid in eliminados) {
    porUuid.remove(uuid);
  }
  // 1.28 (M3-A4): los rechazados que no tienen otra fuente se
  // añaden MARCADOS (visibles, no sumables). Si el bono también
  // está en el espejo o vivo en pendientes, manda esa fuente:
  // el rechazo fue de un intento viejo ya superado.
  for (final op in opsRechazadas) {
    if (op['tipo'] != kTipoOpRegistrarBonoNomina) continue;
    try {
      final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final uuid = '${p['bono_uuid'] ?? ''}';
      if (uuid.isEmpty || eliminados.contains(uuid)) continue;
      if (porUuid.containsKey(uuid)) continue;
      porUuid[uuid] = _bonoNormalizado(uuid, p, rechazado: true);
    } catch (_) {}
  }
  final out = porUuid.values.toList()
    ..sort((a, b) => '${a['creado_en']}'.compareTo('${b['creado_en']}'));
  return out;
}

/// Servicio de bonos manuales: espejo + ops pendientes.
/// 1.50 A9a-23: token de UN intento de guardado — se crea
/// al iniciar el intento, sus reintentos lo REUTILIZAN (el
/// servidor deduplica por ese uuid) y rota tras el éxito,
/// la cancelación o un formulario nuevo. Nunca se deriva
/// del contenido: dos guardados idénticos a propósito son
/// dos intentos con tokens distintos.
class TokenIntentoGuardado {
  String? _actual;

  /// El token del intento en curso; nace si no hay uno.
  String tomar() => _actual ??= const Uuid().v4();

  /// Cierra el intento: el próximo [tomar] genera otro.
  void rotar() => _actual = null;
}

class BonosNominaService {
  BonosNominaService._();
  static final BonosNominaService instance = BonosNominaService._();
  final LocalDb _db = LocalDb.instance;

  /// 1.28 (M3-A4): las ops de bonos en TODOS los estados que la
  /// fusión necesita:
  /// - vivas (pendiente/enviada/error) vía pendingOpsLectura;
  /// - 'aplicada' de las últimas 48 h: cubren el hueco entre la
  ///   aplicación en el servidor y la bajada al espejo — sin
  ///   ellas el bono PARPADEABA (desaparecía de la nómina en
  ///   cuanto su op se aplicaba y reaparecía con el pull). La
  ///   ventana acota la resurrección de un bono borrado en el
  ///   servidor que el espejo ya no trae (la deduplicación por
  ///   bono_uuid hace que, si el espejo lo tiene, mande él);
  /// - rechazadas/necesita_revision, aparte: la fusión las
  ///   marca 'rechazado' (visibles, no sumables).
  Future<
      ({
        List<Map<String, dynamic>> ops,
        List<Map<String, dynamic>> rechazadas
      })> _opsBonos() async {
    final vivas = await _db.pendingOpsLectura();
    var aplicadas = const <Map<String, dynamic>>[];
    var rechazadas = const <Map<String, dynamic>>[];
    try {
      final d = await _db.db;
      final corte =
          isoHabana(ahoraHabana().subtract(const Duration(hours: 48)));
      // F1D-09: la ventana de 48 h se mide desde la APLICACION
      // (enviada_ts, respaldo creada_ts), no desde la creacion:
      // un bono creado offline y aplicado tarde no desaparece
      // antes de que el pull lo baje al espejo.
      // 1.49 (A9a-06, parcial): la ventana baja a SQL con el
      // mismo COALESCE que el filtro Dart de antes
      // (enviada_ts manda aunque venga vacía; creada_ts de
      // respaldo; '' al final) — la comparación de cadenas
      // ISO es la misma en SQLite y en Dart.
      aplicadas = await d.query('ops_queue',
          where: "tipo IN (?, ?) AND estado = 'aplicada' AND "
              "COALESCE(enviada_ts, creada_ts, '') >= ?",
          whereArgs: [
            kTipoOpRegistrarBonoNomina,
            kTipoOpEliminarBonoNomina,
            corte,
          ]);
      rechazadas = await d.query('ops_queue',
          where: "tipo IN (?, ?) AND estado IN "
              "('rechazada', 'necesita_revision')",
          whereArgs: [
            kTipoOpRegistrarBonoNomina,
            kTipoOpEliminarBonoNomina,
          ]);
    } catch (_) {}
    return (ops: [...vivas, ...aplicadas], rechazadas: rechazadas);
  }

  /// Bonos por mes para [entrenador] ('duany'/'gabriel'; 'ambos'
  /// cuenta para los dos), desde [desde] hasta [hasta] inclusive.
  /// #2 (Argón nómina): el libro de adelantos suma estos bonos a
  /// la capacidad de cada mes. Una sola lectura del espejo + ops
  /// para todo el rango (no una por mes).
  Future<Map<String, double>> bonosPorMes(
      String entrenador, String desde, String hasta) async {
    final out = <String, double>{};
    List<Map<String, dynamic>> todas = const [];
    try {
      todas = await _db.allMirror('nomina_bonos');
    } catch (_) {}
    final (:ops, :rechazadas) = await _opsBonos();
    final fusion = fusionarBonosNomina(
        espejo: todas, opsPendientes: ops, opsRechazadas: rechazadas);
    for (final b in fusion) {
      // 1.28 (M3-A4): un bono rechazado se MUESTRA en la
      // pantalla de Nómina pero no suma capacidad ni neto.
      if (b['rechazado'] == true) continue;
      final mes = '${b['mes'] ?? ''}';
      if (mes.length != 7 ||
          mes.compareTo(desde) < 0 ||
          mes.compareTo(hasta) > 0) {
        continue;
      }
      final para = '${b['entrenador'] ?? 'ambos'}';
      if (para != 'ambos' && para != entrenador) continue;
      out[mes] =
          (out[mes] ?? 0) + (NominaCalc.montoTolerante(b['monto']) ?? 0);
    }
    return out;
  }

  /// Bonos del mes [mes] ('YYYY-MM'): espejo + ops pendientes
  /// de este teléfono, fusionados. Si el espejo aún no existe
  /// (BD de test mínima), se leen solo las ops pendientes.
  Future<List<Map<String, dynamic>>> leerBonos(String mes) async {
    List<Map<String, dynamic>> espejo = const [];
    try {
      final todas = await _db.allMirror('nomina_bonos');
      espejo = [
        for (final e in todas)
          if ('${e['mes'] ?? ''}' == mes) e,
      ];
    } catch (_) {}
    final (:ops, :rechazadas) = await _opsBonos();
    return fusionarBonosNomina(
            espejo: espejo,
            opsPendientes: ops,
            opsRechazadas: rechazadas)
        .where((b) => '${b['mes']}' == mes)
        .toList();
  }

  /// Agrega un bono (dueño). Devuelve el bono_uuid. Solo encola
  /// la op: la lectura fusionada lo muestra al instante sin
  /// esperar al pull (mismo patrón que los adelantos).
  Future<String> agregar({
    required String mes,
    required String entrenador,
    required double monto,
    String nota = '',
    // 1.50 A9a-23: uuid del INTENTO de guardado (ver
    // TokenIntentoGuardado): el reintento del mismo
    // intento reutiliza el bono_uuid y el servidor
    // deduplica; sin él se genera uno nuevo, como siempre.
    String? bonoUuid,
  }) async {
    // F1D-18: validacion en el sumidero.
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(mes)) {
      throw StateError('Mes de bono no valido: $mes');
    }
    if (entrenador.trim().isEmpty) {
      throw StateError('Falta el entrenador del bono.');
    }
    if (!monto.isFinite || monto <= 0) {
      throw StateError('El monto del bono debe ser positivo.');
    }
    final uuid = bonoUuid ?? const Uuid().v4();
    await _db.queueOp(
      opUuid: const Uuid().v4(),
      tipo: kTipoOpRegistrarBonoNomina,
      payload: {
        'bono_uuid': uuid,
        'mes': mes,
        'entrenador': entrenador,
        'monto': monto,
        'nota': nota,
        'creado_en': isoHabana(ahoraHabana()),
      },
    );
    return uuid;
  }

  /// Elimina un bono (dueño): encola la op; la lectura fusionada
  /// lo oculta al instante (la op pendiente lo tapa).
  Future<void> eliminar(String bonoUuid) => _db.queueOp(
        opUuid: const Uuid().v4(),
        tipo: kTipoOpEliminarBonoNomina,
        payload: {'bono_uuid': bonoUuid},
      );

  /// 1.39 (Argón M5-13a): descarta la op registrar RECHAZADA
  /// de un bono. La fila marcada 'rechazado' no tiene espejo
  /// que borrar (nunca existió en el servidor): «Eliminar»
  /// sobre ella encolaba un eliminar contra un uuid
  /// inexistente y la fila seguía en la lista para siempre.
  /// Descartar la op muerta (cancelOp) la hace desaparecer
  /// de la fusión.
  Future<void> descartarRechazado(String bonoUuid) async {
    final r = await _opsBonos();
    for (final op in r.rechazadas) {
      if (op['tipo'] != kTipoOpRegistrarBonoNomina &&
          op['tipo'] != kTipoOpEliminarBonoNomina) continue;
      try {
        final p =
            jsonDecode(op['payload'] as String) as Map<String, dynamic>;
        if ('${p['bono_uuid'] ?? ''}' != bonoUuid) continue;
        final opUuid = '${op['op_uuid'] ?? ''}';
        if (opUuid.isNotEmpty) await _db.cancelOp(opUuid);
      } catch (_) {}
    }
  }

  /// Clave del sello de migración en meta (misma BD que la cola).
  static String claveSelloMigracionPrefs(String mes) =>
      'bonos_prefs_migrados_$mes';

  /// Migración desde SharedPreferences (primera lectura del mes
  /// en curso): cada bono viejo se encola como registrar con un
  /// uuid nuevo. 1.14 (Fix 4, atomicidad): las ops y el sello se
  /// escriben EN LA MISMA transacción SQLite. Un cierre a mitad
  /// deja o nada (rollback: la UI reintenta limpio) o todo con
  /// sello (la UI ve el sello, no re-encola y solo borra las
  /// prefs). Antes la UI borraba las prefs DESPUÉS de encolar y
  /// un cierre en esa ventana duplicaba los bonos del mes.
  /// Los bonos con monto 0 o sin monto se ignoran (nunca sumaban).
  Future<void> migrarDesdePrefs(
      List<Map<String, dynamic>> bonosViejos, String mes) async {
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(mes)) return;
    final sello = claveSelloMigracionPrefs(mes);
    if (await _db.getMeta(sello) == '1') return;
    final d = await _db.db;
    await d.transaction((txn) async {
      // Panel 1.14 (Luna + Kimi): el chequeo previo NO basta — dos
      // llamadas concurrentes podían pasar el chequeo antes de que
      // la primera transacción escribiera el sello y duplicar los
      // bonos. Se re-chequea DENTRO de la transacción: sqflite
      // serializa las transacciones, así que la segunda ve el sello.
      final ya = await txn.query('meta',
          columns: ['v'], where: 'k = ?', whereArgs: [sello]);
      if (ya.isNotEmpty && '${ya.first['v']}' == '1') return;
      // 1.50 A9b-17: salvamento fila a fila — una fila que
      // rompe al encolar no revierte la transacción entera
      // (se perdían también las buenas); se registra y se
      // sigue, y el sello se escribe tras el intento.
      var filasFallidas = 0;
      for (final b in bonosViejos) {
        // #5 (Argón nómina): monto tolerante (un String valía 0 y
        // el bono se descartaba como "sin monto").
        final monto = NominaCalc.montoTolerante(b['monto']) ?? 0;
        if (monto == 0) continue;
        try {
          await _db.queueOp(
          opUuid: const Uuid().v4(),
          tipo: kTipoOpRegistrarBonoNomina,
          payload: {
            'bono_uuid': const Uuid().v4(),
            'mes': mes,
            'entrenador': '${b['entrenador'] ?? 'ambos'}',
            'monto': monto,
            'nota': '${b['nota'] ?? ''}',
            'creado_en': '${b['creado_en'] ?? ''}',
          },
            txn: txn,
          );
        } catch (e) {
          filasFallidas++;
          AppLog.error('nomina', 'migracion_bono_fila_fallo',
              d: '$e');
        }
      }
      if (filasFallidas > 0) {
        AppLog.error('nomina', 'migracion_bonos_filas_descartadas',
            d: '$filasFallidas de ${bonosViejos.length}');
      }
      await txn.rawUpdate(
          "INSERT OR REPLACE INTO meta(k,v) VALUES(?,?)", [sello, '1']);
    });
  }
}
