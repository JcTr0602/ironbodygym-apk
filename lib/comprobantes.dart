/// F1 (1.20): foto del comprobante de un pago por transferencia.
///
/// Servicio propio y ligero, deliberadamente FUERA de fotos_cola:
/// aquella cola está especializada (y auditada) para fotos de
/// clientes y suplementos, con variantes, QoS y vinculación a sus
/// espejos. El comprobante es UNA imagen por pago, sin variantes.
///
/// Vínculo: el uuid viaja en el payload de la op `pago_mensual`
/// (`comprobante_uuid`); el servidor lo guarda en `pagos` y baja
/// con el espejo. La foto sube al bucket de fotos con ruta
/// determinista `comprobantes/<uuid>.webp` (o `.jpg` si la
/// compresión WebP falla), así cualquier teléfono puede verla
/// con FotoCache sin conocer la fila local de este servicio.
/// La tabla local `comprobantes_pago` solo controla la subida
/// pendiente en ESTE teléfono.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'auth.dart';
import 'localdb.dart';
import 'sync.dart'
    show SyncEngine, EstadoSubida, CorteManifiesto, TokenCancelacionSubidaFoto;
import 'tiempo.dart';

/// 1.24.2 (auditoría sync M5-A3): backoff entre reintentos de
/// subida de un comprobante, en segundos: 60, 120, 240, 480,
/// 960 y tope de 1800. Pura y testeable.
int backoffComprobanteSegundos(int intentos) {
  final n = intentos < 1 ? 1 : intentos;
  final s = 60 << (n - 1);
  return s > 1800 ? 1800 : s;
}

/// Ruta en el bucket para un comprobante (determinista).
String rutaStorageComprobante(String uuid, String ext) =>
    'comprobantes/$uuid.$ext';

/// 1.34 (comprobantes): comprime el comprobante a WebP dejando
/// asiento del fallo. Hasta 1.33 la llamada moría SIEMPRE en el
/// validador del plugin — el destino temporal terminaba en
/// `.tmp` y el validador exige que el nombre TERMINE en `.webp`
/// (misma causa raíz que las variantes de fotos, informe 134) —
/// y el catch de encolar lo tragaba con un debugPrint; con un
/// null del plugin ni eso: el WebP nunca nació y todo
/// comprobante fue la copia JPG del original, sin una sola
/// línea en la bitácora. Ahora TODO fallo (null o excepción)
/// queda en AppLog con uuid, causa y parámetros. Devuelve el
/// resultado del plugin, o null si el WebP no nació (encolar
/// decide el fallback: la copia JPG de siempre — ninguna
/// imagen se pierde por un fallo de compresión).
Future<XFile?> _comprimirComprobanteWebp({
  required String comprobanteUuid,
  required String rutaOrigen,
  required String rutaDestino,
}) async {
  try {
    final res = await FlutterImageCompress.compressAndGetFile(
      rutaOrigen,
      rutaDestino,
      minWidth: 1600,
      minHeight: 1600,
      quality: 80,
      format: CompressFormat.webp,
    );
    if (res == null) {
      AppLog.error('comprobantes', 'compresion_fallo',
          d: 'uuid=$comprobanteUuid causa=null formato=webp '
              'objetivo=1600x1600 q=80');
    }
    return res;
  } catch (e) {
    AppLog.error('comprobantes', 'compresion_fallo',
        d: 'uuid=$comprobanteUuid causa=excepcion formato=webp '
            'objetivo=1600x1600 q=80 detalle=$e');
    return null;
  }
}

class ComprobantesService {
  ComprobantesService._();
  static final ComprobantesService instance = ComprobantesService._();

  bool _procesando = false;

  /// Yunque de App 1.31 (gancho de test de YC-4): se invoca
  /// dentro de [purgarSubidosViejos] tras leer el snapshot de
  /// filas viejas y antes de borrar la primera — permite
  /// sembrar el re-encolado intercalado que la purga no debe
  /// llevarse. En producción queda en null.
  static Future<void> Function()? ganchoTrasSnapshotPurga;

  /// Auditoría Definitiva (C-12): marca del último barrido de
  /// archivos huérfanos de [purgarSubidosViejos] (tope 1/24 h).
  static DateTime? _ultimoBarridoHuerfanos;

  /// 1.36 (136-940): cadena de encoladas EN CURSO por uuid.
  /// La ruta local es determinista ($uuid.$ext) y la
  /// generación se asigna en la transacción POSTERIOR al
  /// rename: dos encoladas concurrentes del mismo uuid
  /// podían cruzar los papeles (la segunda renombraba SUS
  /// bytes sobre la ruta y la primera transacción sellaba
  /// SU generación apuntando a ellos). En serie por uuid,
  /// rename y asignación quedan atados dentro de este
  /// isolate; entre isolates manda el CAS por generación
  /// del worker y la revalidación de los borrados (abajo).
  static final Map<String, Future<void>> _encolarEnSerie = {};

  /// P-GES-11 (1.48, B-08): candado ÚNICO de mutaciones de
  /// la cola de comprobantes (descartar, descartar-error,
  /// reactivar, purgar): antes corrían fuera de toda serie
  /// y solo el CAS por generación mitigaba las carreras
  /// entre ellas. En este isolate, una mutación a la vez.
  ///
  /// FIX-TIMERS (1.48): la cadena de Futures guardada
  /// (_cadenaMutaciones.then…) quedó VARADA entre tests:
  /// probado con sonda en argon_m2_01 — el eslabón creado en
  /// la zona FakeAsync de un testWidgets ya cerrado nunca
  /// entrega su terminación a los oyentes del test
  /// siguiente, y la purga del segundo ciclo de sync
  /// esperaba para siempre (el ciclo quedaba vivo con su
  /// latido de 60 s y el test cerraba con temporizador
  /// pendiente). El estado «libre» pasa a ser un BOOL (sin
  /// futuro de por medio) y la espera, una cola de
  /// Completer creados por cada esperante en SU zona: la
  /// semántica no cambia (serie FIFO, una a la vez, el
  /// error de una acción es solo de su llamador y no
  /// envenena la serie — la liberación va en finally).
  static bool _candadoMutacionesOcupado = false;
  static final List<Completer<void>> _candadoMutacionesCola = [];

  static Future<T> _conCandadoMutaciones<T>(Future<T> Function() accion) async {
    if (_candadoMutacionesOcupado) {
      final turno = Completer<void>();
      _candadoMutacionesCola.add(turno);
      await turno.future;
      // El relevo ya nos traspasó la ocupación: no se
      // vuelve a marcar, el finally la cede igual.
    } else {
      _candadoMutacionesOcupado = true;
    }
    try {
      return await accion();
    } finally {
      if (_candadoMutacionesCola.isNotEmpty) {
        // Relevo: la ocupación pasa al siguiente SIN
        // ventana libre intermedia.
        _candadoMutacionesCola.removeAt(0).complete();
      } else {
        _candadoMutacionesOcupado = false;
      }
    }
  }

  /// Guarda la foto elegida (comprimida a máx. 1600 px, WebP
  /// q80; si la compresión falla, copia el original como .jpg)
  /// y deja la fila 'pendiente' de subida. [baseDir] solo lo
  /// usan los tests; en producción es el directorio de
  /// documentos de la app.
  Future<void> encolar({
    required String comprobanteUuid,
    required String rutaOrigen,
    Directory? baseDir,
  }) async {
    final previa = _encolarEnSerie[comprobanteUuid];
    final actual = () async {
      // La encolada anterior pudo fallar: su error es SUYO;
      // esta corre igual (la cadena no se envenena).
      if (previa != null) {
        try {
          await previa;
        } catch (_) {}
      }
      await _encolarInterno(
        comprobanteUuid: comprobanteUuid,
        rutaOrigen: rutaOrigen,
        baseDir: baseDir,
      );
    }();
    _encolarEnSerie[comprobanteUuid] = actual;
    try {
      await actual;
    } finally {
      if (identical(_encolarEnSerie[comprobanteUuid], actual)) {
        _encolarEnSerie.remove(comprobanteUuid);
      }
    }
  }

  Future<void> _encolarInterno({
    required String comprobanteUuid,
    required String rutaOrigen,
    Directory? baseDir,
  }) async {
    final base = baseDir ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/comprobantes');
    if (!await dir.exists()) await dir.create(recursive: true);

    // Auditoría Definitiva (B-18): el contenido NUEVO se prepara
    // primero en un archivo de staging y se VERIFICA (existe y
    // no está vacío); solo entonces se retira lo anterior. El
    // orden viejo borraba los archivos y las claves TUS ANTES
    // de comprimir/copiar: si la copia del origen fallaba tras
    // el borrado, la fila vieja quedaba apuntando a un archivo
    // ausente y el próximo ciclo la marcaba 'error'
    // (archivo_ausente) — el comprobante se perdía sin haber
    // llegado nunca el reemplazo.
    var ext = 'webp';
    // Yunque de App 1.31 (YC-5): staging ÚNICO por llamada
    // (sufijo aleatorio): dos encolar concurrentes del mismo
    // uuid compartían el staging fijo — una podía renombrar
    // el de la otra o quedarse sin él.
    final sufijoStaging = const Uuid().v4().substring(0, 8);
    // 1.34 (comprobantes): el staging WebP se llama
    // `<uuid>.<rand>.tmp.webp` — el `.tmp` en el MEDIO, nunca al
    // final. Con el nombre viejo (`<uuid>.webp.<rand>.tmp`) el
    // destino no terminaba en `.webp` y el validador del plugin
    // lanzaba antes de comprimir: el WebP jamás nació (ver el
    // helper _comprimirComprobanteWebp).
    // corr139-dinero nº66 (G5-09): el staging JPG sigue la MISMA
    // regla — `.tmp` en el medio y `.jpg` AL FINAL. Con el nombre
    // viejo (`<uuid>.jpg.<rand>.tmp`) el plugin rechazaba el
    // fallback JPEG y el flujo acababa copiando la foto original
    // sin comprimir con extensión .jpg.
    final stagingWebp =
        File('${dir.path}/$comprobanteUuid.$sufijoStaging.tmp.webp');
    final stagingJpg =
        File('${dir.path}/$comprobanteUuid.$sufijoStaging.tmp.jpg');
    File? staging;
    final res = await _comprimirComprobanteWebp(
      comprobanteUuid: comprobanteUuid,
      rutaOrigen: rutaOrigen,
      rutaDestino: stagingWebp.path,
    );
    if (res != null &&
        await stagingWebp.exists() &&
        await stagingWebp.length() > 0) {
      staging = stagingWebp;
    } else {
      debugPrint('Comprobantes: compresión no produjo WebP; se '
          'copia el original');
    }
    if (staging == null) {
      ext = 'jpg';
      // (1.36 H-B4 136-941) antes de copiar el original tal
      // cual (podía ser un PNG pesado con extensión .jpg
      // mentirosa), se intenta una compresión JPEG real.
      try {
        final resJpeg = await FlutterImageCompress.compressAndGetFile(
          rutaOrigen,
          stagingJpg.path,
          minWidth: 1600,
          minHeight: 1600,
          quality: 85,
          format: CompressFormat.jpeg,
        );
        if (resJpeg != null &&
            await stagingJpg.exists() &&
            await stagingJpg.length() > 0) {
          staging = stagingJpg;
        }
      } catch (e) {
        AppLog.error('comprobantes', 'compresion_fallo',
            d: 'uuid=$comprobanteUuid causa=excepcion formato=jpeg '
                'detalle=$e');
      }
    }
    if (staging == null) {
      // Último recurso: copiar el original. Si el origen no
      // se puede copiar, la excepción sube con la fila y el
      // archivo anteriores INTACTOS.
      await File(rutaOrigen).copy(stagingJpg.path);
      if (await stagingJpg.exists() && await stagingJpg.length() > 0) {
        staging = stagingJpg;
      }
    }
    if (staging == null) {
      // Ni la compresión ni la copia produjeron un archivo
      // válido: se limpia el staging y lo anterior queda como
      // estaba (la llamada falla, el comprobante viejo no).
      for (final s in [stagingWebp, stagingJpg]) {
        try {
          if (await s.exists()) await s.delete();
        } catch (_) {}
      }
      throw StateError('No se pudo preparar el comprobante $comprobanteUuid');
    }

    // Caza Fotos L3-MEDIA (Argón): re-encolar el MISMO uuid (la
    // fila se reemplaza por conflictAlgorithm.replace) dejaba el
    // archivo de la extensión anterior huérfano en disco y las
    // claves TUS apuntando a la subida vieja (la reanudación
    // chocaba con 409).
    // 1.31 (H-05 residuo B-18, yunque de app): el borrado de lo
    // viejo va DESPUÉS del rename y del insert confirmados —
    // el orden intermedio borraba archivos y claves TUS antes
    // del rename/insert: si alguno fallaba, la fila vieja
    // apuntaba a un archivo borrado. Se captura primero qué
    // hay que retirar (rutas ajenas a la nueva y las claves).
    final rutaLocal = '${dir.path}/$comprobanteUuid.$ext';
    // 1.50 A5a-25: la ventana corta rename + transacción va
    // bajo el MISMO candado que descartar/purgar — antes
    // encolar usaba solo su cadena por uuid y un descarte
    // concurrente podía borrar los bytes recién renombrados
    // aún sin fila sellada. La compresión queda fuera (larga).
    final db = await LocalDb.instance.db;
    final stagingListo = staging;
    // 1.53 (enjambre de sync, D5-4 pieza 2): sello de autor
    // de la fila — el nombre de sesión de quien adjunta el
    // comprobante (el mismo que la Cola compara como
    // _miActor), para que el entrenador vea SUS comprobantes
    // fallidos y no solo el dueño vea todos. Sin sesión no
    // hay sello (NULL): la fila queda no acreditable y solo
    // la ve el dueño, la regla honesta de ASYNC-06 para lo
    // que no se puede atribuir. Un fallo leyendo la sesión
    // jamás tumba el encolado: se va sin sello.
    String? selloAutor;
    try {
      final auth = AuthService();
      if (auth.userId != null) selloAutor = auth.displayName;
    } catch (_) {}
    await _conCandadoMutaciones(() async {
      await stagingListo.rename(rutaLocal);
      // Auditoría Definitiva (A-5): cada encolado SUBE la
      // generación de la fila. El worker sella su resultado con
      // CAS sobre la generación que leyó al reclamar: si esta
      // fila (bytes nuevos) reemplaza a la que está en vuelo, el
      // sello del worker viejo toca 0 filas y se descarta.
      // Yunque de App 1.31 (YC-5): lectura de la generación e
      // inserción en UNA transacción — dos encolar concurrentes
      // calculaban la MISMA generación nueva fuera de
      // transacción, y el CAS dejaba de distinguir la fila nueva
      // de la vieja justo en el camino que lo alimenta.
      await db.transaction((txn) async {
        final previas = await txn.query(
          'comprobantes_pago',
          columns: ['generacion'],
          where: 'comprobante_uuid = ?',
          whereArgs: [comprobanteUuid],
          limit: 1,
        );
        final generacion =
            (previas.isEmpty ? 0 : (previas.first['generacion'] as int? ?? 0)) +
                1;
        await txn.insert(
          'comprobantes_pago',
          {
            'comprobante_uuid': comprobanteUuid,
            'ruta_local': rutaLocal,
            'storage_path': rutaStorageComprobante(comprobanteUuid, ext),
            'estado': 'pendiente',
            'creado_en': isoHabana(ahoraHabana()),
            'generacion': generacion,
            // 1.53 (D5-4): el sello calculado arriba; en un
            // re-encolado la fila nueva lleva el autor de
            // ESTA encarnación, como manda el CAS por
            // generación para el resto de campos.
            'creado_por': selloAutor,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });
    });
    // 1.31 (H-05): SOLO con el reemplazo ya confirmado se
    // retira lo viejo: el archivo de la OTRA extensión (la
    // ruta nueva jamás se toca: si la extensión coincide,
    // el rename ya la sustituyó) y las claves TUS de la
    // subida anterior. Un fallo aquí deja basura, nunca
    // una fila apuntando a un archivo ausente.
    for (final extPrevia in const ['webp', 'jpg']) {
      if (extPrevia == ext) continue;
      // 136-940: con revalidación — si otra encolada (otro
      // isolate) acaba de dejar la fila vigente apuntando a
      // esta ruta, no se toca.
      await _borrarArchivoSiNoReferenciado(
          db, '${dir.path}/$comprobanteUuid.$extPrevia');
    }
    await _borrarClavesTus(db, comprobanteUuid, tolerarErrores: true);
    // El staging que no ganó (un parcial de compresión) no
    // queda huérfano (FIN-01 de Argón, 1.20).
    for (final s in [stagingWebp, stagingJpg]) {
      if (s.path != staging.path) {
        try {
          if (await s.exists()) await s.delete();
        } catch (_) {}
      }
    }
    AppLog.info('comprobantes', 'encolado',
        d: 'uuid=$comprobanteUuid ext=$ext');
  }

  /// 1.36 (136-940): borra el archivo [ruta] SOLO si ninguna
  /// fila VIGENTE lo referencia. La ruta local es
  /// determinista por uuid ($uuid.$ext): una re-encolada
  /// concurrente deja la fila nueva apuntando a la MISMA
  /// ruta que una purga/descarte de la generación vieja
  /// quiere borrar — el CAS por generación protege la FILA,
  /// pero sin esta revalidación el archivo de los bytes
  /// vigentes desaparecía bajo la fila nueva.
  /// 1.49 (A5a-16): las claves TUS de reanudación de un
  /// comprobante (el par tus_loc_/tus_offset_) se borran en UN
  /// solo sitio. Antes el par estaba copiado en tres mutaciones
  /// (reemplazo, descarte y descarte de error): una clave nueva
  /// se habría olvidado en alguna. [tolerarErrores] reproduce el
  /// matiz del reemplazo, que envolvía cada borrado en try/catch;
  /// los descartes dejan propagar, como hacían.
  Future<void> _borrarClavesTus(
    DatabaseExecutor db,
    String comprobanteUuid, {
    bool tolerarErrores = false,
  }) async {
    for (final clave in [
      'tus_loc_${comprobanteUuid}_comp',
      'tus_offset_${comprobanteUuid}_comp',
    ]) {
      if (tolerarErrores) {
        try {
          await db.delete('meta', where: 'k = ?', whereArgs: [clave]);
        } catch (_) {}
      } else {
        await db.delete('meta', where: 'k = ?', whereArgs: [clave]);
      }
    }
  }

  Future<void> _borrarArchivoSiNoReferenciado(Database db, String? ruta) async {
    if (ruta == null) return;
    try {
      final refs = await db.query('comprobantes_pago',
          columns: ['comprobante_uuid'],
          where: 'ruta_local = ?',
          whereArgs: [ruta],
          limit: 1);
      if (refs.isNotEmpty) return;
      final f = File(ruta);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Descarta el comprobante (el cobro se deshizo dentro de la
  /// ventana de Deshacer): borra la fila y el archivo local.
  /// Si ya se había subido, el objeto del bucket queda huérfano
  /// pero invisible (nadie conoce su uuid).
  Future<void> descartar(String comprobanteUuid) =>
      _conCandadoMutaciones(() => _descartarInterno(comprobanteUuid));

  Future<void> _descartarInterno(String comprobanteUuid) async {
    final db = await LocalDb.instance.db;
    final filas = await db.query(
      'comprobantes_pago',
      columns: ['ruta_local', 'generacion'],
      where: 'comprobante_uuid = ?',
      whereArgs: [comprobanteUuid],
      limit: 1,
    );
    // 1.36 (136-940): el descarte va con CAS por generación
    // y el archivo solo se borra revalidando la referencia
    // vigente: si el comprobante se re-encoló tras la
    // lectura (generación nueva, bytes nuevos en la misma
    // ruta determinista), este descarte de la encarnación
    // vieja no se lleva ni la fila ni los bytes nuevos.
    if (filas.isNotEmpty) {
      final generacion = filas.first['generacion'] as int? ?? 0;
      final borradas = await db.delete(
        'comprobantes_pago',
        where: 'comprobante_uuid = ? AND generacion = ?',
        whereArgs: [comprobanteUuid, generacion],
      );
      if (borradas == 0) return;
      // P-GES-11 (1.48, A-10): el descarte deja RASTRO en la
      // bitácora (antes era un DELETE mudo: ni uuid ni
      // motivo quedaban en ningún registro).
      AppLog.info('comprobantes', 'descartado', d: 'uuid=$comprobanteUuid');
      await _borrarArchivoSiNoReferenciado(
          db, filas.first['ruta_local'] as String?);
    }
    // Caza Fotos L3-ALTA (Argón): las claves TUS de reanudación
    // también se borran. Sin esto, un descarte a mitad de subida
    // dejaba tus_loc_/tus_offset_ huérfanas en meta para siempre,
    // y un re-encolado posterior con el mismo uuid reanudaba la
    // subida descartada.
    await _borrarClavesTus(db, comprobanteUuid);
  }

  /// Fila local de un comprobante (o null si este teléfono no
  /// lo encoló: el comprobante se adjuntó en otro teléfono).
  Future<Map<String, dynamic>?> filaDe(String comprobanteUuid) async {
    final db = await LocalDb.instance.db;
    final filas = await db.query(
      'comprobantes_pago',
      where: 'comprobante_uuid = ?',
      whereArgs: [comprobanteUuid],
      limit: 1,
    );
    return filas.isEmpty ? null : filas.first;
  }

  /// Comprobantes en estado 'error' (auditoría 1.21 A-03, patrón
  /// H-12 de fotos): visibles para que el dueño decida.
  /// 1.37 (A-01): cada fila lleva `recuperable`: true si el
  /// archivo local aún existe (un reintento tiene sentido) y
  /// false si ya no está en este teléfono (irrecuperable
  /// aquí) — la misma marca que fotosIncidenciasEnError pone
  /// a las fotos de incidencia, para que la fila de «Qué
  /// falló» decida su acción (Reintentar o Descartar).
  Future<List<Map<String, dynamic>>> comprobantesEnError() async {
    final db = await LocalDb.instance.db;
    final filas = await db.query(
      'comprobantes_pago',
      where: "estado = 'error'",
      orderBy: 'creado_en ASC',
    );
    // 1.49 (A5a-06): la existencia se comprueba ASÍNCRONA
    // (antes existsSync() por fila bloqueaba el isolate en
    // cada apertura de «Qué falló»).
    final salida = <Map<String, dynamic>>[];
    for (final f in filas) {
      final ruta = f['ruta_local'] as String?;
      salida.add({
        ...f,
        'recuperable': ruta != null && await File(ruta).exists(),
      });
    }
    return salida;
  }

  /// 1.37 (A-01): descarta un comprobante en 'error' cuyo
  /// archivo ya no está en el teléfono (no recuperable):
  /// borra SOLO su fila local y sus claves TUS de
  /// reanudación. El comprobante nunca llegó al servidor
  /// (su subida agotó los intentos), así que no hay nada
  /// remoto que deshacer; sin esta salida la fila contaba
  /// en el héroe y en «Qué falló» para siempre (el callejón
  /// que ASYNC-05 cerró para las fotos de incidencia).
  /// Devuelve true si se borró: la guarda de estado (con
  /// CAS por generación, como el resto del servicio)
  /// protege de borrar un comprobante que entre tanto se
  /// reactivó o se re-encoló.
  Future<bool> descartarComprobanteError(String comprobanteUuid) =>
      _conCandadoMutaciones(
          () => _descartarComprobanteErrorInterno(comprobanteUuid));

  Future<bool> _descartarComprobanteErrorInterno(String comprobanteUuid) async {
    final db = await LocalDb.instance.db;
    final filas = await db.query(
      'comprobantes_pago',
      columns: ['generacion', 'ruta_local'],
      where: "comprobante_uuid = ? AND estado = 'error'",
      whereArgs: [comprobanteUuid],
      limit: 1,
    );
    if (filas.isEmpty) return false;
    final generacion = filas.first['generacion'] as int? ?? 0;
    final borradas = await db.delete(
      'comprobantes_pago',
      where: "comprobante_uuid = ? AND estado = 'error' "
          'AND generacion = ?',
      whereArgs: [comprobanteUuid, generacion],
    );
    if (borradas == 0) return false;
    // P-GES-11 (1.48, B-09): el descarte también limpia el
    // ARCHIVO descartado (si ninguna fila viva lo
    // referencia): antes la fila moría y los bytes quedaban
    // huérfanos hasta el barrido de 24 h.
    await _borrarArchivoSiNoReferenciado(
        db, filas.first['ruta_local'] as String?);
    // Como en descartar(): las claves TUS de reanudación
    // también se borran, para no dejar huérfanas en meta.
    await _borrarClavesTus(db, comprobanteUuid);
    AppLog.info('comprobantes', 'error_descartado', d: 'uuid=$comprobanteUuid');
    return true;
  }

  /// Reactiva los comprobantes en 'error' cuyo archivo local
  /// SIGUE existiendo (acción deliberada desde la Cola): un
  /// 'error' por archivo ausente no se reactiva (no hay nada
  /// que subir). Devuelve cuántos volvieron a 'pendiente'.
  Future<int> reactivarComprobantesError() =>
      _conCandadoMutaciones(_reactivarComprobantesErrorInterno);

  Future<int> _reactivarComprobantesErrorInterno() async {
    final db = await LocalDb.instance.db;
    var n = 0;
    for (final f in await comprobantesEnError()) {
      final ruta = f['ruta_local'] as String?;
      if (ruta == null || !await File(ruta).exists()) continue;
      // SA-05: la reactivación deliberada también resetea el
      // contador (si no, el próximo fallo lo devuelve a 'error'
      // al instante por el tope ya alcanzado).
      // Yunque de App 1.31 (YC-4): CAS por generación — si
      // la fila se re-encoló mientras tanto (bytes nuevos,
      // generación+1), esta reactivación del snapshot viejo
      // no la toca.
      final tocadas = await db.update(
        'comprobantes_pago',
        // 1.24.2: la reactivación también limpia el backoff
        // (si no, la fila reactivada seguiría dormida).
        {'estado': 'pendiente', 'intentos': 0, 'proximo_intento_en': 0},
        where: 'comprobante_uuid = ? AND generacion = ?',
        whereArgs: [f['comprobante_uuid'], f['generacion']],
      );
      if (tocadas == 0) continue;
      n++;
    }
    if (n > 0) {
      AppLog.info('comprobantes', 'errores_reactivados', d: 'n=$n');
    }
    return n;
  }

  /// Poda de locales 'subido' con más de [dias] días (FIN-01b /
  /// A-03): borra la fila y el archivo local. El comprobante
  /// sigue en el bucket y el visor de la ficha lo baja por
  /// FotoCache (ruta exacta o determinista), así que podar el
  /// local no quita la capacidad de verlo.
  Future<int> purgarSubidosViejos({int dias = 30}) =>
      _conCandadoMutaciones(() => _purgarSubidosViejosInterno(dias: dias));

  Future<int> _purgarSubidosViejosInterno({int dias = 30}) async {
    final db = await LocalDb.instance.db;
    final corte = isoHabana(ahoraHabana().subtract(Duration(days: dias)));
    // P-GES-11 (1.48, A-08): la purga se mide desde la
    // SUBIDA (subido_en), no desde la creación: un
    // comprobante creado hace 40 días pero subido ayer no
    // se poda hoy. Las filas viejas sin sello (previas a
    // v79) caen a creado_en por COALESCE.
    final viejos = await db.query(
      'comprobantes_pago',
      columns: ['comprobante_uuid', 'ruta_local', 'generacion'],
      where: "estado = 'subido' AND COALESCE(subido_en, creado_en) < ?",
      whereArgs: [corte],
    );
    // P-GES-11 (1.48, A-05): el conteo devuelto es el REAL
    // (filas borradas de verdad), no el tamaño del snapshot:
    // el CAS salta las re-encoladas y contarlas mentía.
    var purgados = 0;
    final ganchoPurga = ganchoTrasSnapshotPurga;
    if (ganchoPurga != null) await ganchoPurga();
    for (final f in viejos) {
      // Yunque de App 1.31 (YC-4): el borrado va con CAS por
      // generación y SOLO si la fila sigue siendo la del
      // snapshot se borra su archivo: si el comprobante se
      // re-encoló entre la query y aquí (fila nueva, bytes
      // nuevos en la misma ruta determinista), la purga no
      // puede llevarse ni la fila nueva ni su archivo.
      final borradas = await db.delete(
        'comprobantes_pago',
        where: 'comprobante_uuid = ? AND generacion = ?',
        whereArgs: [f['comprobante_uuid'], f['generacion']],
      );
      if (borradas == 0) continue;
      purgados++;
      // 136-940: el CAS protegía la fila, no el ARCHIVO: la
      // ruta es determinista y una re-encolada con la misma
      // extensión deja la fila vigente apuntando a esta
      // misma ruta. Solo se borra si ya nadie la referencia.
      await _borrarArchivoSiNoReferenciado(db, f['ruta_local'] as String?);
    }
    // Caza Fotos L1-MEDIA (Argón): barrido de archivos huérfanos
    // del directorio (descartes a mitad de escritura, cambios de
    // extensión viejos): un archivo que ninguna fila referencia y
    // lleva más de 2 h en disco se borra. Las filas en 'error' NO
    // se podan aquí: son visibles y reactivables a propósito
    // (A-03); su archivo sigue referenciado y no se toca.
    // Auditoría Definitiva (C-12): el barrido lista el
    // directorio ENTERO con lastModified por archivo y corría
    // en CADA ciclo de procesar(); ahora corre como mucho una
    // vez cada 24 h (la poda de filas de arriba, que es SQL
    // acotada, sigue en cada llamada).
    final ahoraBarrido = ahoraHabana();
    // P-GES-11 (1.48): la marca del barrido se PERSISTE en
    // meta — la static en RAM moría con el proceso y tras
    // cada reinicio el barrido completo corría de nuevo.
    var ultimo = _ultimoBarridoHuerfanos;
    if (ultimo == null) {
      try {
        final m = await LocalDb.instance.getMeta('comprobantes_ultimo_barrido');
        if (m != null && m.isNotEmpty) ultimo = DateTime.tryParse(m);
      } catch (_) {}
    }
    if (ultimo != null &&
        ahoraBarrido.difference(ultimo) < const Duration(hours: 24)) {
      return purgados;
    }
    _ultimoBarridoHuerfanos = ahoraBarrido;
    try {
      await LocalDb.instance
          .setMeta('comprobantes_ultimo_barrido', isoHabana(ahoraBarrido));
    } catch (_) {}
    try {
      final base = await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/comprobantes');
      if (await dir.exists()) {
        final todas =
            await db.query('comprobantes_pago', columns: ['ruta_local']);
        final referenciadas =
            todas.map((r) => r['ruta_local'] as String?).toSet();
        final umbral =
            ahoraDispositivoParaFs().subtract(const Duration(hours: 2));
        await for (final e in dir.list()) {
          if (e is File && !referenciadas.contains(e.path)) {
            try {
              if ((await e.lastModified()).isBefore(umbral)) {
                await e.delete();
              }
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    return purgados;
  }

  /// Sube los comprobantes pendientes (máx. 10 por ciclo).
  /// Reutiliza la subida TUS de las fotos (con su pausa QoS:
  /// si entra un cobro, el comprobante espera al próximo
  /// ciclo). Devuelve cuántos quedaron subidos.
  Future<int> procesar(
      {bool Function()? lockVivo, CorteManifiesto? corte}) async {
    if (_procesando) return 0;
    _procesando = true;
    try {
      return await _procesarInterno(lockVivo: lockVivo, corte: corte);
    } finally {
      // Auditoría Definitiva (A-4): la bandera se libera en TODA
      // salida, sin excepción. Antes solo la soltaban el catch
      // de aquí (si _procesarInterno LANZABA) y el finally
      // INTERNO de _procesarInterno — pero la puerta QoS de la
      // Regla de Hierro que el Yunque R3-M3-4 puso a la ENTRADA
      // de _procesarInterno hace `return 0` NORMAL antes de ese
      // try: la bandera quedaba pegada toda la vida del isolate
      // y ningún comprobante volvía a subir en la sesión, en
      // silencio. El finally interno ya no la toca (queda solo
      // para el lease, que sí es suyo).
      _procesando = false;
    }
  }

  Future<int> _procesarInterno(
      {bool Function()? lockVivo, CorteManifiesto? corte}) async {
    var subidos = 0;
    // Caza Fotos L4-CRÍTICA (Argón): el booleano en RAM solo
    // protege DENTRO de un isolate, pero procesar() corre en tres
    // sitios (la pantalla de la Cola, el motor de sync y el
    // Foreground Service): dos isolates subían las mismas filas en
    // paralelo, con PATCH TUS sobre el mismo offset → 409, offset
    // corrupto y los 10 intentos quemados hasta 'error'. Lease en
    // meta como el de fotos_cola ('comprobantes_worker_lease'),
    // reclamado atómicamente y liberado solo por su dueño.
    final db = await LocalDb.instance.db;
    // YS-2 (H1-residual de la revisión de Argón): la
    // anotación de las ops exentas de la puerta también sale
    // de ESTE worker, una vez por corrida (helper compartido
    // del motor; el de incidencias ya lo hacía solo).
    await SyncEngine.instance.anotarOpsExentasPuerta();
    // Yunque R3-M3-4: puerta de la Regla de Hierro a la
    // ENTRADA. Antes la guarda solo vivía dentro de la subida
    // por chunk: con ops de cobro pendientes, los disparos
    // directos (Cola, Ajustes) igualmente reclamaban el lease
    // y generaban la red previa de TUS (creación y consulta
    // de offset) antes del primer chequeo. «Las fotos nunca
    // compiten con los cobros» se honra desde la puerta,
    // como en fotos_cola.
    if (await LocalDb.instance.countPendingOpsNoFoto() > 0) {
      AppLog.aviso('comprobantes', 'pausa_qos_puerta',
          d: 'hay operaciones de cobro pendientes; ciclo omitido');
      return 0;
    }
    final workerId = const Uuid().v4();
    var leaseValor =
        '$workerId|${isoHabana(ahoraHabana().add(const Duration(minutes: 10)))}';
    try {
      await db.rawInsert("INSERT OR IGNORE INTO meta (k, v) VALUES "
          "('comprobantes_worker_lease', '')");
      final reclamado = await db.rawUpdate(
        "UPDATE meta SET v = ? WHERE k = 'comprobantes_worker_lease' "
        "AND (v = '' OR v NOT LIKE '%|%' OR "
        "COALESCE(CAST(strftime('%s', substr(v, instr(v, '|') + 1)) "
        'AS INTEGER), 0) < ?)',
        // El epoch va como ENTERO, nunca como texto: SQLite
        // compara INTEGER < TEXT siempre verdadero (orden por
        // tipo) y el reclamo pasaría con cualquier lease ajeno
        // vigente. (Mismo defecto corregido en el lease de
        // fotos_cola, donde vivía desde SA-04.)
        // Yunque Y-06: el epoch nace de ahoraUtcReal(),
        // como en el resto del subsistema de fotos —
        // el reloj crudo está prohibido en lógica
        // (estándar 2 de la casa).
        [leaseValor, ahoraUtcReal().millisecondsSinceEpoch ~/ 1000],
      );
      if (reclamado != 1) {
        AppLog.aviso('comprobantes', 'worker_activo',
            d: 'otro proceso tiene el lease; ciclo omitido');
        return 0;
      }
      await purgarSubidosViejos();
      // 1.24.2 (auditoría sync M5-A3): el lote honra el backoff
      // por fila — sin él, cada tick del FGS (5 s) reintentaba
      // TODOS los pendientes y un corte transitorio quemaba el
      // tope de 10 intentos en minutos. El epoch va como ENTERO
      // (regla de la casa: como texto, SQLite ordena por tipo y
      // la comparación sale siempre verdadera).
      final ahoraEpoch = ahoraUtcReal().millisecondsSinceEpoch ~/ 1000;
      final filas = await db.query(
        'comprobantes_pago',
        where: "estado = 'pendiente' AND proximo_intento_en <= ?",
        whereArgs: [ahoraEpoch],
        orderBy: 'creado_en ASC',
        limit: 10,
      );
      for (final f in filas) {
        // 1.32 (O2F2S, adjudicación F-25): punto de control
        // por iteración — si el ciclo del motor perdió el
        // lock (o arrancó una purga), la cola se detiene.
        if (lockVivo != null && !lockVivo()) break;
        // 1.39 (GS-06 sub-pieza ii): el presupuesto de la
        // corrida también manda en la tanda — agotado, los
        // comprobantes restantes esperan al próximo ciclo.
        if (corte != null && corte.agotado) {
          AppLog.aviso('comprobantes', 'tanda_cortada_presupuesto',
              d: 'presupuesto de la corrida agotado; la '
                  'tanda se detiene');
          break;
        }
        // Refrescar el lease en cada iteración (una subida larga
        // no debe dejarlo caducar a mitad del ciclo).
        final leaseNuevo =
            '$workerId|${isoHabana(ahoraHabana().add(const Duration(minutes: 10)))}';
        final refrescado = await db.rawUpdate(
          "UPDATE meta SET v = ? WHERE k = 'comprobantes_worker_lease' "
          'AND v = ?',
          [leaseNuevo, leaseValor],
        );
        if (refrescado != 1) break;
        leaseValor = leaseNuevo;
        // Caza Fotos L3-ALTA: si la fila se descartó (Deshacer)
        // después de leído el lote, no se sube: el objeto quedaba
        // en el bucket pese al cobro deshecho.
        final vigente = await db.query(
          'comprobantes_pago',
          // A-5: 'generacion' entra en la lectura de vigencia —
          // sin ella la comparación de abajo leía null (=0) y
          // saltaba TODA fila con generación ≥ 1.
          columns: [
            'comprobante_uuid',
            'ruta_local',
            'storage_path',
            'generacion'
          ],
          where: 'comprobante_uuid = ?',
          whereArgs: [f['comprobante_uuid']],
          limit: 1,
        );
        if (vigente.isEmpty) continue;
        // Panel final 1.21 (Terra por Zen): si la fila se
        // REEMPLAZÓ tras leer el lote (mismo uuid, otro archivo u
        // otro destino), la copia en memoria ya no es la vigente:
        // subirla marcaría como subido un archivo que nunca
        // subió. Se salta; el próximo ciclo procesa la fila nueva.
        // Auditoría Definitiva (A-5): la comparación incluye la
        // GENERACIÓN — ruta y destino son deterministas por uuid
        // y un re-encolado con la misma extensión los conserva
        // idénticos; la generación es lo único que distingue la
        // fila nueva de la vieja.
        final generacion = f['generacion'] as int? ?? 0;
        if (vigente.first['ruta_local'] != f['ruta_local'] ||
            vigente.first['storage_path'] != f['storage_path'] ||
            (vigente.first['generacion'] as int? ?? 0) != generacion) {
          continue;
        }
        final uuid = f['comprobante_uuid'] as String;
        final ruta = f['ruta_local'] as String?;
        final storagePath = f['storage_path'] as String?;
        if (ruta == null || storagePath == null) {
          await _marcar(db, uuid, 'error', generacion);
          continue;
        }
        final file = File(ruta);
        if (!await file.exists()) {
          await _marcar(db, uuid, 'error', generacion);
          AppLog.error('comprobantes', 'archivo_ausente', d: 'uuid=$uuid');
          continue;
        }
        // P-GES-11 (1.48, A-07/B-04): tope de tamaño del
        // worker — sin él, un archivo gigante se leía entero
        // a RAM y se subía sin límite. 25 MB es holgado para
        // un comprobante comprimido (WebP ~cientos de KB).
        if (await file.length() > 25 * 1024 * 1024) {
          await _marcar(db, uuid, 'error', generacion);
          AppLog.error('comprobantes', 'archivo_demasiado_grande',
              d: 'uuid=$uuid');
          continue;
        }
        try {
          final bytes = await file.readAsBytes();
          // P-GES-11 (1.48, A-13/B-04): timeout por subida —
          // una subida colgada no retiene el lease para
          // siempre; el lease y el CAS acotan el resto.
          // 1.50 A5a-26: el timeout de 5 min se mantiene,
          // pero ahora CANCELA la subida subyacente vía
          // token (antes el timeout de Dart la dejaba
          // huérfana consumiendo red; el lease+CAS se
          // conservan como red final).
          final tokenSubida = TokenCancelacionSubidaFoto();
          final res = await SyncEngine.instance
              .subirFotoCola(
                opUuid: uuid,
                tipo: 'comp',
                objectPath: storagePath,
                bytes: bytes,
                claveTusLoc: 'tus_loc_${uuid}_comp',
                claveTusOffset: 'tus_offset_${uuid}_comp',
                debePausarPorCobro: () async =>
                    await LocalDb.instance.countPendingOpsNoFoto() > 0,
                tokenCancelacion: tokenSubida,
              )
              .timeout(const Duration(minutes: 5), onTimeout: () {
            tokenSubida.cancelar();
            throw TimeoutException(
                'subida de comprobante sin terminar en 5 min');
          });
          // Auditoría Definitiva (C-3): si el lease caducó
          // DURANTE esta subida y otro worker ya tomó el
          // relevo, el resultado NO se sella (el dueño nuevo
          // reprocesa la fila) y el ciclo se detiene.
          if (!await _leaseSigueMio(db, leaseValor)) {
            AppLog.aviso('comprobantes', 'lease_perdido_en_vuelo',
                d: 'uuid=$uuid');
            break;
          }
          switch (res.estado) {
            case EstadoSubida.subida:
              // El contador solo suma sellos que ATERRIZARON:
              // con el CAS descartado (fila cambiada en vuelo)
              // la subida vieja no cuenta como subida de la
              // fila vigente.
              if (await _marcar(db, uuid, 'subido', generacion)) {
                subidos++;
              }
            case EstadoSubida.permanente:
              await _marcar(db, uuid, 'error', generacion);
              AppLog.error('comprobantes', 'error_permanente',
                  d: 'uuid=$uuid error=${res.error}');
            case EstadoSubida.pausadaPorQos:
              // P-GES-11 (1.48, B-06): la pausa QoS DETIENE
              // el bucle (tras el switch): seguir iterando
              // quemaba red previa de TUS fila a fila contra
              // la misma puerta cerrada.
              // Panel de cierre 1.21: la pausa por QoS es una
              // ESPERA deliberada (hay ops de cobro pendientes y
              // la foto no compite con ellas), NO un fallo: queda
              // 'pendiente' SIN contar intento. Contarla quemaba
              // el tope de 10 sin un solo fallo real y el
              // comprobante caía en 'error' solo por esperar.
              break;
            case EstadoSubida.sesionExpirada:
              // 1.39 (GS-03, pata 4): sesión muerta — el
              // comprobante queda 'pendiente' SIN contar
              // intento y la tanda se detiene tras el switch:
              // cada subida siguiente chocaría con la misma
              // sesión muerta.
              AppLog.aviso('comprobantes', 'tanda_abortada_sesion',
                  d: 'uuid=$uuid: sesión expirada; la tanda se '
                      'detiene sin quemar intentos');
              break;
            case EstadoSubida.reintentable:
            case EstadoSubida.permitirFallback:
              // Queda 'pendiente': el próximo ciclo reintenta
              // (la subida TUS reanuda en su offset). SA-05
              // (auditoría sync 1.21): con TOPE — un fallo
              // reintentable pero permanente (p. ej. el bucket
              // rechaza siempre igual) ya no se reintenta en cada
              // ciclo para siempre: a los 10 intentos pasa a
              // 'error', visible y reactivable desde la ficha.
              await _contarIntento(db, f);
              break;
          }
          // 1.39 (GS-03, pata 4): con la sesión muerta la
          // tanda se detiene aquí (la fila ya quedó
          // 'pendiente' sin intento contado en su case).
          if (res.estado == EstadoSubida.sesionExpirada) break;
          // P-GES-11 (1.48, B-06): la pausa QoS también.
          if (res.estado == EstadoSubida.pausadaPorQos) break;
        } catch (e) {
          AppLog.error('comprobantes', 'excepcion_subida',
              d: 'uuid=$uuid error=$e');
          // C-3: sin lease vigente, ni siquiera el intento se
          // contabiliza sobre la fila (es del dueño nuevo).
          if (await _leaseSigueMio(db, leaseValor)) {
            await _contarIntento(db, f);
          }
        }
      }
    } finally {
      // Liberar el lease solo si sigue siendo nuestro (si otro
      // worker ya tomó el relevo, su valor no se toca). La
      // bandera _procesando la libera el finally de procesar()
      // (A-4): este finally corre ANTES si el try llegó a
      // abrirse, y los return previos a él (puerta QoS, lease
      // ajeno) ya no dejan nada pegado.
      try {
        await db.rawUpdate(
          "UPDATE meta SET v = '' WHERE k = 'comprobantes_worker_lease' "
          'AND v = ?',
          [leaseValor],
        );
      } catch (_) {}
    }
    return subidos;
  }

  /// C-3 (Auditoría Definitiva): ¿el lease del worker sigue
  /// siendo de ESTE ciclo? La subida de una fila puede durar
  /// minutos (TUS por chunks o PUT con reintentos); si el lease
  /// caducó en vuelo y otro worker tomó el relevo, sellar el
  /// resultado pisaría su trabajo.
  Future<bool> _leaseSigueMio(Database db, String leaseValor) async {
    try {
      final r = await db.query(
        'meta',
        columns: ['v'],
        where: 'k = ?',
        whereArgs: ['comprobantes_worker_lease'],
        limit: 1,
      );
      return r.isNotEmpty && r.first['v'] == leaseValor;
    } catch (_) {
      return false;
    }
  }

  /// SA-05: suma un intento fallido; al llegar a 10 la fila pasa
  /// a 'error' (deja de reintentarse sola en cada ciclo).
  /// Auditoría Definitiva (A-5): la escritura va con CAS por
  /// generación — si la fila se re-encoló durante el vuelo, el
  /// conteo toca 0 filas y la fila NUEVA no hereda los intentos
  /// del intento anterior.
  Future<void> _contarIntento(Database db, Map<String, Object?> f) async {
    final uuid = f['comprobante_uuid'] as String;
    final generacion = f['generacion'] as int? ?? 0;
    final intentos = (f['intentos'] as int? ?? 0) + 1;
    if (intentos >= 10) {
      // Panel de cierre 1.21: estado e intentos se guardan
      // JUNTOS (antes la fila quedaba en 'error' con intentos=9
      // y el contador no reflejaba el motivo del estado).
      final n = await db.update(
        'comprobantes_pago',
        {'estado': 'error', 'intentos': intentos},
        where: 'comprobante_uuid = ? AND generacion = ?',
        whereArgs: [uuid, generacion],
      );
      if (n == 0) return; // la fila cambió en vuelo (A-5)
      AppLog.error('comprobantes', 'tope_intentos',
          d: 'uuid=$uuid intentos=$intentos: pasa a error');
    } else {
      // 1.24.2 (auditoría sync M5-A3): el fallo agenda el
      // próximo intento con backoff creciente en vez de
      // reintentar en el siguiente tick.
      await db.update(
        'comprobantes_pago',
        {
          'intentos': intentos,
          'proximo_intento_en':
              // Yunque Y-06: ahoraUtcReal(), como el lease.
              (ahoraUtcReal().millisecondsSinceEpoch ~/ 1000) +
                  backoffComprobanteSegundos(intentos),
        },
        where: 'comprobante_uuid = ? AND generacion = ?',
        whereArgs: [uuid, generacion],
      );
    }
  }

  /// Auditoría Definitiva (A-5): el sello va con CAS por
  /// generación. Si la fila se re-encoló (generación nueva) o
  /// se descartó (fila borrada) durante la subida, la
  /// actualización toca 0 filas y el resultado del vuelo se
  /// descarta en silencio: la fila nueva la procesa el próximo
  /// ciclo con SUS bytes, no con los viejos. Devuelve si el
  /// sello aterrizó.
  Future<bool> _marcar(
      Database db, String uuid, String estado, int generacion) async {
    final n = await db.update(
      'comprobantes_pago',
      {
        'estado': estado,
        // P-GES-11 (1.48): el sello de subida efectiva —
        // la purga se mide desde este instante.
        if (estado == 'subido') 'subido_en': isoHabana(ahoraHabana()),
      },
      where: 'comprobante_uuid = ? AND generacion = ?',
      whereArgs: [uuid, generacion],
    );
    if (n == 0) {
      AppLog.aviso('comprobantes', 'sello_descartado_cas',
          d: 'uuid=$uuid estado=$estado: la fila cambió en vuelo');
      return false;
    }
    return true;
  }
}
