/// Copia de seguridad H5 (1.14, M6.30): copia en frío de la BD.
/// Vuelca el WAL a la BD antes de copiar, para que el archivo no
/// salga incompleto ni corrupto. NUNCA VACUUM sobre la BD activa.
/// Solo se copia ironbody.db: las fotos viven fuera de la BD.
///
/// 1.29 (Oleada 6, D-B3-06): el destino es DURADERO — el
/// directorio de documentos del teléfono, subcarpeta
/// `copias_manuales`, con nombre fechado — y exportar NO
/// borra la copia anterior. Antes la copia iba al temporal
/// del sistema y cada exportación borraba el directorio
/// entero: la pantalla decía «Copia guardada en el
/// teléfono» y el sistema podía barrerla en cualquier
/// momento (y la siguiente exportación la destruía seguro).
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'auth.dart';
import 'localdb.dart';
import 'tiempo.dart';

/// Aviso de rebote de la exportación (X2-02): el mismo texto que
/// pinta la puerta guardada de la pantalla «Copia de seguridad»
/// (`panel_resto_config.dart`: «Exportar la BD es solo el dueño.»).
const String avisoExportarSoloDueno = 'Exportar la BD es solo el dueño.';

/// ¿Puede quien llama exportar la BD? Regla de Jc: exportar el
/// respaldo SOLO el dueño. Falla CERRADO: si el rol no se puede
/// resolver (sin sesión / Auth no disponible) no se exporta.
bool puedeExportarCopiaFria() {
  try {
    return AuthService().isOwner;
  } catch (_) {
    return false;
  }
}

/// Nombre de una copia manual: con la fecha y hora (Habana)
/// en el propio nombre, para que dos exportaciones no se
/// pisen y el dueño las distinga en el explorador.
String nombreCopiaManual(DateTime ahora) {
  String d2(int n) => n.toString().padLeft(2, '0');
  return 'ironbody-${ahora.year}${d2(ahora.month)}${d2(ahora.day)}'
      '-${d2(ahora.hour)}${d2(ahora.minute)}${d2(ahora.second)}.db';
}

/// Copia la BD al directorio de documentos y devuelve el
/// archivo copiado (la pantalla lo comparte y audita; la
/// copia automática semanal lo re-copia a su carpeta con
/// su rotación propia).
///
/// [destinoDirecto] (Yunque B, YB-TRA-03): si se pasa, la
/// copia en frío se escribe DIRECTAMENTE ahí y no queda
/// ninguna copia intermedia en `copias_manuales` — la vía
/// automática dejaba una BD completa sin rotar por semana
/// y teléfono, para siempre.
Future<File> exportarCopiaFria(
    {File? destinoDirecto, void Function()? onEsperandoSync}) async {
  // Yunque exhaustivo 1.37 (X2-02): guarda de rol DENTRO de la
  // función — hasta aquí las dos vías manuales se apoyaban solo
  // en la guarda de `build` de sus pantallas y un llamador nuevo
  // sin puerta habría exportado la BD entera con cualquier rol.
  // La vía automática no se rompe: copia_automatica.dart ya
  // verifica el rol (solo corre en el teléfono del dueño) antes
  // de llamar, y aquí se re-verifica el mismo hecho.
  if (!puedeExportarCopiaFria()) {
    throw StateError(avisoExportarSoloDueno);
  }
  // 1.24 Bloque 5 (F5): el mismo rigor que el export de Ajustes
  // y que la importación — candado de sync tomado durante el
  // checkpoint y la copia (ningún ciclo hace checkpoint a
  // media copia) y volcado exigido COMPLETO (busy == 0 Y
  // log == checkpointed; antes aquí solo se pedía busy == 0).
  String? candado;
  var avisoEsperaDado = false;
  for (var i = 0; i < 25 && candado == null; i++) {
    candado = await LocalDb.instance.adquirirSyncLock();
    if (candado == null) {
      // 1.36 H-C3 (136-1047, GF-083): la espera del candado
      // (hasta ~15 s) AVISA una vez a la pantalla: esperar
      // a que termine la sincronización no es lo mismo que
      // estar copiando, y el usuario lo distingue.
      if (!avisoEsperaDado) {
        avisoEsperaDado = true;
        onEsperandoSync?.call();
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }
  if (candado == null) {
    throw StateError('Hay una sincronización en curso; '
        'espera a que termine y reintenta');
  }
  try {
    // 1.28 (M1-A12/R2M1-F10): la copia corre con el LATIDO
    // del lock (conLatidoSyncLock): antes el candado se tomaba
    // sin renovar y, si el volcado+copia superaban los 3 min
    // de expiración, otro isolate robaba el lock y un
    // checkpoint automático a media copia mezclaba páginas de
    // dos instantes. Si el lock se pierde, la copia se aborta.
    return await LocalDb.instance.conLatidoSyncLock(
        candado, () => _copiarConCandado(destinoDirecto: destinoDirecto));
  } finally {
    try {
      await LocalDb.instance.liberarSyncLock(candado);
    } catch (_) {}
  }
}

/// El volcado del WAL y la copia del archivo, ya con el
/// candado de sync tomado (ver [exportarCopiaFria]).
Future<File> _copiarConCandado({File? destinoDirecto}) async {
    final d = await LocalDb.instance.db;
    // Panel 1.14 (Luna + Kimi): si el WAL no se puede volcar (otra
    // conexión leyendo), NO se comparte una copia sin los últimos
    // commits. El pragma puede devolver busy == 1 o lanzar por
    // bloqueo según la plataforma; ambos casos se normalizan a
    // StateError (la pantalla ya muestra el error si se lanza).
    try {
      final res = await d.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (res.isEmpty) {
        throw StateError('No se pudo preparar la copia; espera un momento y reintenta');
      }
      final fila = res.first;
      final busy = (fila['busy'] as num?)?.toInt() ?? 1;
      final log = (fila['log'] as num?)?.toInt() ?? -1;
      final checkpointed = (fila['checkpointed'] as num?)?.toInt() ?? -2;
      if (busy != 0 || log != checkpointed) {
        throw StateError(
            'No se pudo preparar la copia; espera un momento y reintenta');
      }
    } catch (e) {
      if (e is StateError) rethrow;
      throw StateError('No se pudo preparar la copia; espera un momento y reintenta');
    }
    // La ruta sale de LocalDb.dbPath() (única fuente): antes se
    // reconstruía a mano como getDatabasesPath() + 'ironbody.db',
    // lo que en los tests paralelos (P1) apuntaba a otro archivo.
    final origen = File(await LocalDb.instance.dbPath());
    // Yunque B (YB-TRA-03): destino directo (la vía
    // automática): se escribe ahí y NO queda copia en
    // copias_manuales.
    if (destinoDirecto != null) {
      final dirD = destinoDirecto.parent;
      if (!await dirD.exists()) await dirD.create(recursive: true);
      // F1E-21: publicación atómica verificada (ver
      // _copiarVerificado): la vía automática tampoco
      // escribe directo al nombre final.
      await _copiarVerificado(origen, destinoDirecto);
      return destinoDirecto;
    }
    // 1.29 (Oleada 6, D-B3-06): destino DURADERO en el
    // directorio de documentos (el mismo hogar que la copia
    // automática semanal de la 1.28), subcarpeta propia
    // `copias_manuales` para que la rotación de las
    // automáticas no las toque. NO se borra nada: la
    // exportación anterior queda. Si dos exportaciones
    // caen en el mismo segundo, la segunda lleva sufijo
    // en vez de pisar a la primera.
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'copias_manuales'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final base = nombreCopiaManual(ahoraHabana());
    var destino = File(p.join(dir.path, base));
    var n = 2;
    while (await destino.exists()) {
      destino = File(p.join(
          dir.path, base.replaceFirst('.db', '-$n.db')));
      n++;
    }
    // F1E-21: publicación atómica verificada.
    await _copiarVerificado(origen, destino);
    return destino;
}

/// F1E-21: copia [origen] a [destino] con publicación
/// ATÓMICA VERIFICADA — el mismo patrón que la importación
/// ya usa (YB-TRA-02): se copia a un temporal EN EL MISMO
/// directorio, se le pasa `PRAGMA integrity_check` y solo
/// entonces se renombra sobre el nombre final. Antes ambas
/// vías copiaban directo al nombre final: si la copia moría
/// a mitad, el parcial quedaba con nombre válido, contaba
/// en la rotación de la vía automática y podía expulsar
/// una copia buena. Un parcial nunca lleva el nombre final
/// ni cuenta en la rotación.
Future<void> _copiarVerificado(File origen, File destino) async {
  // 1.50 (A2-28·C): temporal ÚNICO por invocación — el fijo
  // '.tmp-copia' hacía que dos copias solapadas al mismo
  // destino se pisaran el temporal (y una podía publicar el
  // parcial de la otra).
  final tmp = File('${destino.path}'
      '.tmp-copia-${ahoraHabana().microsecondsSinceEpoch}');
  try {
    if (await tmp.exists()) await tmp.delete();
    await origen.copy(tmp.path);
    final chkDb = await openDatabase(tmp.path, readOnly: true);
    try {
      final integ = await chkDb.rawQuery('PRAGMA integrity_check');
      final integOk = integ.isNotEmpty &&
          '${integ.first.values.first}'.toLowerCase() == 'ok';
      if (!integOk) {
        throw StateError(
            'La copia quedó dañada al escribirla; no se guardó.');
      }
    } finally {
      await chkDb.close();
    }
    // 1.50 (P150-C D-B3-06): la apertura WAL del temporal
    // deja sidecars `-wal`/`-shm` con su nombre; al renombrar
    // solo se mueve el `.db` y los sidecars quedaban
    // huérfanos en la carpeta de copias tras cada
    // exportación. Se retiran ANTES de publicar: la copia
    // verificada ya pasó el integrity_check y el temporal
    // está cerrado.
    await _borrarSidecars(tmp);
    await tmp.rename(destino.path);
  } catch (e) {
    try {
      if (await tmp.exists()) await tmp.delete();
      await _borrarSidecars(tmp);
    } catch (_) {}
    rethrow;
  }
}

/// 1.50 (P150-C D-B3-06): retira los sidecars WAL (`-wal` y
/// `-shm`) de un archivo de BD si existen; no-op si no hay.
Future<void> _borrarSidecars(File f) async {
  for (final suf in ['-wal', '-shm']) {
    final s = File('${f.path}$suf');
    if (await s.exists()) await s.delete();
  }
}
