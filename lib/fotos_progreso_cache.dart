import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// 1.39 (G4, adjudicación H1 — pieza final): caché en DISCO
/// de las fotos de progreso de la ficha (las de la nube, que
/// la sección baja por la EF una a una). Primer nivel sigue
/// siendo la RAM de la sección (24 MB / 40 fotos); este es
/// el segundo: reabrir la ficha no vuelve a bajar los bytes.
///
/// Reglas fijadas por la adjudicación (no negociables):
/// 1. PARTICIÓN por cliente desde el nacimiento:
///    `fotos_progreso_cache/<clienteId>/<fotoId>`. Ninguna
///    operación toca la caché entera salvo la purga total
///    de logout — una lista de B jamás borra fotos de A.
/// 2. TOPE de 60 MB totales con LRU global por último
///    acceso (touch en cada lectura, patrón FotoCache).
///    Techo combinado con FotoCache: 200 + 60 = 260 MB.
/// 3. PURGA POR LISTA acotada y condicionada: solo tras una
///    lista cargada con éxito (la vía de _cargarReal: 200 +
///    ok:true + lista válida) y solo en la partición de ESE
///    cliente, borrando los fotoId ausentes de la lista.
/// 4. GENERACIÓN por partición (porte de G12-02 de
///    FotoCache): la suben la purga por lista de ese
///    cliente y la purga total. Cada descarga la captura al
///    salir y la compara antes de escribir: si cambió, el
///    temporal se descarta y nada aterriza.
///
/// Todo método traga sus errores: la caché es una mejora,
/// nunca una dependencia — si el disco falla, la sección
/// baja de la red como siempre.
///
/// El IO de archivos es SÍNCRONO a propósito: los futuros
/// de dart:io no completan bajo el reloj falso de los
/// tests de widgets (la celda quedaría en spinner eterno
/// y pumpAndSettle no asienta jamás); las miniaturas son
/// pequeñas y el trabajo está acotado por el tope. Solo
/// la resolución del directorio raíz (canal de
/// plataforma) es asíncrona, como en FotoCache.
class FotosProgresoCache {
  FotosProgresoCache._();
  static final FotosProgresoCache instance = FotosProgresoCache._();

  /// Tope total de la caché (fijación nº 2 de la pieza).
  static const int maxBytes = 60 * 1024 * 1024;

  static const String nombreDir = 'fotos_progreso_cache';

  /// Directorio base inyectable para tests (sustituye a
  /// Documentos; dentro se crea `fotos_progreso_cache/`).
  Directory? dirBasePruebas;

  /// Tope inyectable para tests (el LRU real es [maxBytes];
  /// probarlo a 60 MB sería escribir 60 MB por test).
  int? maxBytesPruebas;

  int get _tope => maxBytesPruebas ?? maxBytes;

  final _generacionPorCliente = <int, int>{};
  bool _evictando = false;

  /// 1.49 (A3d-02): total de bytes conocido de la caché,
  /// mantenido de forma incremental. Antes, tras CADA foto
  /// aterrizada, [_aplicarLRU] recorría TODAS las particiones
  /// con listSync()/lengthSync() en el isolate principal:
  /// coste cuadrático al bajar la ficha entera. Ahora el
  /// barrido completo solo ocurre cuando el total conocido
  /// supera el tope (o aún no se conoce: primer LRU del
  /// proceso, que siembra el contador con el barrido).
  /// Toda mutación de disco pasa por esta clase: guardar
  /// ajusta el contador; las purgas (por lista, por foto y
  /// total) lo invalidan a null y el siguiente LRU re-siembra
  /// con un barrido — las purgas no son por-foto, así que el
  /// coste queda acotado igual que antes en esa vía.
  int? _totalBytesConocido;

  /// Generación vigente de la partición (visible para tests).
  int generacionDe(int clienteId) =>
      _generacionPorCliente[clienteId] ?? 0;

  /// Captura la generación al SALIR una descarga y registra
  /// la partición como conocida (la purga total sube la
  /// generación de toda partición registrada: una descarga
  /// en vuelo de la sesión saliente se descarta al volver).
  int capturarGeneracion(int clienteId) {
    _generacionPorCliente.putIfAbsent(clienteId, () => 0);
    return _generacionPorCliente[clienteId]!;
  }

  void _subirGeneracion(int clienteId) {
    _generacionPorCliente[clienteId] = generacionDe(clienteId) + 1;
  }

  Future<Directory> _dirRaiz() async {
    // 1.49 S-A3 (A3d-04): la raíz conocida se REUTILIZA (antes
    // solo alimentaba al LRU y cada acceso volvía a pedir el
    // directorio de documentos al canal de plataforma).
    final conocida = _raizConocida;
    if (dirBasePruebas == null && conocida != null) {
      if (!conocida.existsSync()) conocida.createSync(recursive: true);
      return conocida;
    }
    final base =
        dirBasePruebas ?? await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/$nombreDir');
    if (!d.existsSync()) d.createSync(recursive: true);
    if (dirBasePruebas == null) _raizConocida = d;
    return d;
  }

  Future<Directory> _dirCliente(int clienteId) async {
    final raiz = await _dirRaiz();
    final d = Directory('${raiz.path}/$clienteId');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// Nombre de archivo de una foto dentro de su partición:
  /// el fotoId saneado (los ids reales son uuid; el saneado
  /// blinda contra rutas con separadores).
  String _nombreArchivo(String fotoId) =>
      fotoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  /// Bytes de disco, o null si no están. Con acierto hace
  /// touch (mtime a ahora): el LRU global expulsa por
  /// último acceso, no por llegada.
  Future<Uint8List?> leer(int clienteId, String fotoId) async {
    try {
      final d = await _dirCliente(clienteId);
      final f = File('${d.path}/${_nombreArchivo(fotoId)}');
      if (!f.existsSync()) return null;
      final bytes = f.readAsBytesSync();
      try {
        f.setLastModifiedSync(DateTime.now());
      } catch (_) {}
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Aterriza los bytes de una descarga SI la generación de
  /// la partición sigue siendo [generacionSalida] (porte
  /// G12-02: captura a la salida, comparación antes de
  /// escribir, escritura atómica tmp+rename). Devuelve si
  /// aterrizó; si la generación cambió, el temporal se
  /// descarta y NADA queda en disco.
  Future<bool> guardarSiVigente(int clienteId, String fotoId,
      Uint8List bytes, int generacionSalida) async {
    if (generacionDe(clienteId) != generacionSalida) return false;
    File? tmpPendiente;
    try {
      final d = await _dirCliente(clienteId);
      final f = File('${d.path}/${_nombreArchivo(fotoId)}');
      final tmp = File(
          '${f.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
      tmpPendiente = tmp;
      tmp.writeAsBytesSync(bytes, flush: true);
      if (generacionDe(clienteId) != generacionSalida) {
        try {
          tmp.deleteSync();
        } catch (_) {}
        return false;
      }
      // A3d-02: ajuste incremental del total conocido —
      // si la foto ya existía, su tamaño viejo sale antes
      // de sumar el nuevo (el rename lo sustituye).
      final conocido = _totalBytesConocido;
      if (conocido != null) {
        var t = conocido + bytes.length;
        if (f.existsSync()) {
          try {
            t -= f.lengthSync();
          } catch (_) {}
        }
        _totalBytesConocido = t;
      }
      tmp.renameSync(f.path);
      tmpPendiente = null;
      _aplicarLRU();
      return true;
    } catch (_) {
      // A3d-02: un aterrizaje fallido puede haber dejado el
      // ajuste incremental a medias: el total se invalida y
      // el siguiente LRU re-siembra con un barrido.
      _totalBytesConocido = null;
      // F1F-15: un fallo de escritura/rename no deja el
      // .tmp huérfano en disco (el LRU los excluye de su
      // cómputo y solo la purga por lista los recogía).
      final t = tmpPendiente;
      if (t != null) {
        try {
          if (t.existsSync()) t.deleteSync();
        } catch (_) {}
      }
      return false;
    }
  }

  /// Purga por lista (fijación nº 3): borra de la partición
  /// de [clienteId] los archivos cuyo fotoId no está en
  /// [idsVigentes], y sube la generación de la partición
  /// (las descargas en vuelo de fotos ya fuera de la lista
  /// no resucitan su archivo al aterrizar). SOLO se llama
  /// tras una lista cargada con éxito; ninguna otra
  /// partición se toca.
  Future<void> purgarSegunLista(
      int clienteId, Iterable<String> idsVigentes) async {
    _subirGeneracion(clienteId);
    _totalBytesConocido = null; // A3d-02: la purga invalida el total.
    try {
      final vigentes = {
        for (final id in idsVigentes) _nombreArchivo(id),
      };
      final d = await _dirCliente(clienteId);
      for (final e in d.listSync()) {
        if (e is! File) continue;
        final nombre =
            e.path.split(Platform.pathSeparator).last;
        // Los .tmp son restos de aterrizajes cortados: fuera.
        if (nombre.endsWith('.tmp') ||
            !vigentes.contains(nombre)) {
          try {
            e.deleteSync();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Borra UNA foto de su partición (moderación: la foto
  /// eliminada en el servidor no puede seguir sirviéndose
  /// de disco) y sube la generación de la partición.
  Future<void> borrarFoto(int clienteId, String fotoId) async {
    _subirGeneracion(clienteId);
    _totalBytesConocido = null; // A3d-02: el borrado invalida el total.
    try {
      final d = await _dirCliente(clienteId);
      final f = File('${d.path}/${_nombreArchivo(fotoId)}');
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Purga TOTAL al cerrar sesión (fijación nº 5): borra el
  /// directorio entero y sube la generación de toda
  /// partición registrada — una descarga que aterriza tras
  /// el logout no deja archivo (su generación capturada ya
  /// no coincide). Enganchada junto a FotoCache.limpiarTodo
  /// en el cierre de sesión, JAMÁS en _sesionVencidaEncadenada
  /// (una sesión que se renueva sola no es un cierre).
  Future<void> limpiarTodo() async {
    _totalBytesConocido = null; // A3d-02: la purga total invalida el total.
    for (final k in _generacionPorCliente.keys.toList()) {
      _generacionPorCliente[k] = _generacionPorCliente[k]! + 1;
    }
    try {
      final raiz = await _dirRaiz();
      if (raiz.existsSync()) {
        raiz.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  /// LRU global: si el total supera [maxBytes], expulsa los
  /// archivos menos usados (mtime más viejo) de CUALQUIER
  /// partición hasta volver bajo el tope.
  void _aplicarLRU() {
    if (_evictando) return;
    // A3d-02: con total conocido y bajo el tope no hay nada
    // que expulsar — salir SIN tocar el disco (antes este
    // era el barrido completo tras cada foto).
    final conocido = _totalBytesConocido;
    if (conocido != null && conocido <= _tope) return;
    _evictando = true;
    try {
      // Raíz SIN canal: el LRU corre tras una escritura
      // que ya resolvió el directorio; si la base es la
      // de pruebas se compone directa, y en producción
      // se reutiliza la última raíz conocida.
      final base = dirBasePruebas;
      final raiz = base != null
          ? Directory('${base.path}/$nombreDir')
          : _raizConocida;
      if (raiz == null || !raiz.existsSync()) return;
      final archivos = <File>[];
      var total = 0;
      for (final part in raiz.listSync()) {
        if (part is! Directory) continue;
        for (final e in part.listSync()) {
          // 1.49 S-A3 (A3d-14): los *.tmp TAMBIÉN cuentan y
          // pueden expulsarse — antes quedaban fuera del
          // cómputo y del borrado, y un temporal huérfano de
          // una escritura interrumpida solo lo recogía una
          // purga. El orden por mtime expulsa primero los
          // viejos (los huérfanos); un tmp en vuelo es el más
          // reciente y sale el último.
          if (e is File) {
            archivos.add(e);
            total += e.lengthSync();
          }
        }
      }
      // A3d-02: el barrido siembra/actualiza el total
      // conocido con la cifra real de disco.
      _totalBytesConocido = total;
      if (total <= _tope) return;
      final conFecha = <(File, DateTime, int)>[];
      for (final f in archivos) {
        final st = f.statSync();
        conFecha.add((f, st.modified, st.size));
      }
      conFecha.sort((a, b) => a.$2.compareTo(b.$2));
      for (final (f, _, size) in conFecha) {
        if (total <= _tope) break;
        try {
          f.deleteSync();
          total -= size;
        } catch (_) {}
      }
      _totalBytesConocido = total;
    } catch (_) {
      // Un barrido fallido no deja un total a medias: el
      // siguiente LRU vuelve a barrer.
      _totalBytesConocido = null;
    } finally {
      _evictando = false;
    }
  }

  /// Última raíz de producción resuelta por el canal
  /// (el LRU síncrono la reutiliza sin re-preguntar).
  Directory? _raizConocida;
}
