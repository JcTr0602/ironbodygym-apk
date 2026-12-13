/// Caché local de fotos de clientes.
///
/// Las fotos subidas a Supabase Storage (bucket `fotos-clientes`) se
/// descargan bajo demanda con la sesión del entrenador y se guardan en
/// el almacenamiento de la app. En las listas solo se usa el caché
/// (sin descargas automáticas); la ficha descarga si hace falta.
///
/// 1.31 (campo 2026-11-09): la cabecera vuelve a ser verdad. Las
/// listas pintan SOLO desde disco (foto_local → caché) y piden la
/// red a través de la cola de precarga de [FotoCache] (concurrencia
/// baja, timeout corto, caché negativa con backoff, deduplicación
/// en vuelo); [FotoCache.obtener] queda para la ficha, que es la
/// descarga deliberada. Antes la fila descargaba con un GET de
/// 30 s relanzado en cada reconstrucción: con 3G de 1–5 KB/s la
/// foto moría a mitad de cuerpo y el avatar quedaba en iniciales
/// toda la sesión, inundando además el enlace malo.
///
/// 1.33 (campo 2026-11-12, vaivén de fotos): la política de la
/// cola se rehace a la altura del enlace real — el timeout por
/// descarga pasa a ser el de la ficha (30 s: una foto de 36 KB
/// a 2,5 KB/s necesita ~15 s y con 10 s NUNCA aterrizaba), el
/// backoff por fallo baja de 3 min a 45 s y una ruta recién
/// aterrizada no se re-descarga en una ventana de 3 min. Y dos
/// defensas de la caché: la invalidación entre variantes de la
/// MISMA foto (display→original) ya no borra la copia buena
/// hasta que la nueva variante esté en disco, y al arrancar se
/// migran los nombres de archivo anteriores al 2026-10-15
/// (siempre .jpg) al nombre canónico con su extensión real.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' as http_io;
import 'package:path_provider/path_provider.dart';

import 'app_log.dart';
import 'auth.dart';
import 'config.dart';

/// v1.2.8 (Paso 3): LRU real con límite de 200MB.
/// Corrección Gemini: escaneo O(N) único de metadatos (no statSync en el
/// comparador), tocar() en cada lectura para LRU real (no FIFO).
class _CacheItem {
  final File file;
  final int size;
  final DateTime lastAccessed;
  _CacheItem(this.file, this.size, this.lastAccessed);
}

/// Fuente ÚNICA de la foto de un suplemento (tarjeta y
/// detalle): la foto local recién tomada manda si existe
/// en disco; si no, manda la remota vía FotoCache. Es
/// compartida a propósito: el Hero de T2 solo vuela sin
/// parpadeo si AMBOS extremos construyen el FileImage
/// desde el MISMO archivo; si cada pantalla eligiera por
/// su lado y las rutas difirieran, el vuelo mostraría
/// otra imagen (panel delta-2, Media).
File? archivoFotoLocalSuplemento(Map<String, dynamic> sup) {
  final local = sup['foto_local'] as String?;
  if (local != null && local.isNotEmpty && File(local).existsSync()) {
    return File(local);
  }
  return null;
}

/// La foto vigente de un suplemento: local si existe;
/// si no, la de FotoCache (o null si tampoco hay remota).
Future<File?> resolverFotoSuplemento(
    Map<String, dynamic> sup) async {
  final local = archivoFotoLocalSuplemento(sup);
  if (local != null) return local;
  final storage = sup['foto_storage'] as String?;
  if (storage == null || storage.isEmpty) return null;
  return FotoCache.instance.obtener(storage);
}

/// Cola ÚNICA de precarga de fotos (1.31, campo 2026-11-09):
/// las descargas que piden las LISTAS pasan por aquí, nunca
/// directas desde la fila. Política:
/// - concurrencia baja ([concurrencia], 3 por defecto): la
///   lista no inunda el enlace;
/// - timeout por descarga ([timeoutDescarga]): 10 s en la
///   1.31; 1.33 lo sube a 30 s, el presupuesto de la ficha —
///   a 2,5 KB/s (campo real) una foto de 36 KB tarda ~15 s
///   y con 10 s la cola la mataba SIEMPRE, así que la lista
///   jamás la mostraba aunque la ficha sí pudiera;
/// - deduplicación en vuelo: la misma ruta no se descarga
///   dos veces a la vez ni se encola dos veces;
/// - deduplicación por aterrizaje ([ventanaAterrizaje],
///   3 min): una ruta que acaba de aterrizar no se vuelve
///   a descargar si una fila la re-pide enseguida (la sirve
///   la caché); pasada la ventana, la ruta se puede re-pedir
///   con normalidad (p. ej. si el LRU expulsó el archivo);
/// - caché negativa con backoff corto ([backoffFallo]):
///   3 min en la 1.31; 1.33 lo baja a 45 s — una fila que
///   sigue visible y re-pide no queda castigada minutos
///   por un fallo de cuando el enlace estaba en negro;
/// - aviso de aterrizaje ([aterrizajes]): cuando una foto
///   llega, las filas visibles repintan por escucha.
/// La descarga real la inyecta FotoCache; la política se
/// prueba sola, sin red ni disco.

/// 1.34 (FOTOS-07): reloj MONOTÓNICO para políticas de
/// duración intra-proceso (backoff y ventana de
/// aterrizaje de la cola). Devuelve instantes como
/// DateTime desde un Stopwatch: solo valen sus
/// DIFERENCIAS, que es lo único que la cola calcula. Con
/// el reloj de pared, un retroceso manual de la hora del
/// teléfono dejaba diferencias negativas y la ruta quedaba
/// «dentro de ventana» mucho más allá de los 45 s/3 min;
/// un adelanto las expiraba al instante. Los instantes no
/// se persisten ni salen del dispositivo: los dos mapas de
/// la cola viven en RAM dentro del proceso.
DateTime Function() relojMonotonico() {
  final sw = Stopwatch()..start();
  return () => DateTime.fromMillisecondsSinceEpoch(
      sw.elapsedMilliseconds,
      isUtc: true);
}

/// 1.34 Campo 2 (P-3): la ruta de [ruta] con la variante
/// [variante] (`original`, `display` o `thumb`), o null si
/// [ruta] no es una ruta de variante reconocible. Las
/// variantes de una foto cuelgan del mismo raíz:
/// `clientes/<id>/<uuid>_original.jpg` ↔ `..._display.jpg`
/// ↔ `..._thumb.jpg` (la extensión se conserva: las
/// hermanas con otra extensión no se adivinan).
final _reVarianteRuta =
    RegExp(r'_(original|display|thumb)(\.[a-z0-9]+)$');
final _reNoAlfanumerico = RegExp(r'[^a-zA-Z0-9]');
final _reExtFoto = RegExp(r'\.(jpg|jpeg|png|webp)$');
final _reSufijoVariante = RegExp(r'_(display|original|thumb)$');

String? rutaConVariante(String ruta, String variante) {
  final m = _reVarianteRuta.firstMatch(ruta.toLowerCase());
  if (m == null || m.group(1) == variante) return null;
  final corte = ruta.length - m.group(0)!.length;
  return '${ruta.substring(0, corte)}_$variante${m.group(2)}';
}

/// ¿[ruta] es una variante LIGERA (display o thumb)?
bool esRutaVarianteLigera(String ruta) {
  final p = ruta.toLowerCase();
  return p.contains('_display.') || p.contains('_thumb.');
}

class ColaPrecargaFotos {
  ColaPrecargaFotos({
    required Future<File?> Function(String ruta, Duration timeout)
        descargador,
    this.concurrencia = 3,
    this.timeoutDescarga = const Duration(seconds: 30),
    this.backoffFallo = const Duration(seconds: 45),
    this.ventanaAterrizaje = const Duration(minutes: 3),
    DateTime Function()? ahora,
    bool Function(String ruta)? esFalloSinCastigo,
    String? Function(String ruta)? respaldoDe,
  })  : _descargador = descargador,
        _ahora = ahora ?? DateTime.now,
        _esFalloSinCastigo = esFalloSinCastigo,
        _respaldoDe = respaldoDe;

  final Future<File?> Function(String ruta, Duration timeout)
      _descargador;
  final bool Function(String ruta)? _esFalloSinCastigo;

  /// 1.34 Campo 2 (P-3): ruta de RESPALDO de una ruta que
  /// acaba de fallar (la ligera → su original). Si la hay,
  /// la cola la encola tras registrar el fallo de la
  /// primera: la fila acaba recibiendo la foto que exista,
  /// y el castigo (caché negativa) queda solo sobre la
  /// ruta que falló, nunca sobre el respaldo.
  final String? Function(String ruta)? _respaldoDe;
  final int concurrencia;
  final Duration timeoutDescarga;
  final Duration backoffFallo;
  final Duration ventanaAterrizaje;
  final DateTime Function() _ahora;

  // 1.49 S-A3 (A3c-04): la cola es una Queue (removeFirst O(1),
  // antes removeAt(0) sobre List) con su Set espejo para que
  // pendiente() no haga contains() lineal por ruta (O(N²) al
  // encolar una lista larga). Ambos se mueven juntos en
  // encolar/_bombear/limpiarTodo.
  final _cola = Queue<String>();
  final _enColaSet = <String>{};
  final _enCurso = <String, Future<File?>>{};
  final _falloEn = <String, DateTime>{};
  final _aterrizadaEn = <String, DateTime>{};
  final _avisos = StreamController<String>.broadcast();

  /// Rutas cuya foto acaba de aterrizar en la caché.
  Stream<String> get aterrizajes => _avisos.stream;

  /// ¿La ruta falló hace menos que el backoff?
  bool enBackoff(String ruta) {
    final f = _falloEn[ruta];
    return f != null && _ahora().difference(f) < backoffFallo;
  }

  /// ¿La ruta está encolada o descargándose ahora mismo?
  bool pendiente(String ruta) =>
      _enCurso.containsKey(ruta) || _enColaSet.contains(ruta);

  /// Registra un fallo venido de fuera de la cola (la ficha
  /// con obtener): las listas tampoco reintentan esa ruta
  /// hasta que pase el backoff.
  void registrarFallo(String ruta) => _falloEn[ruta] = _ahora();

  /// Olvida el fallo de una ruta (foto nueva o invalidación
  /// explícita): el próximo encolado puede reintentar ya.
  void olvidarFallo(String ruta) => _falloEn.remove(ruta);

  /// ¿La ruta aterrizó hace menos que la ventana de
  /// aterrizaje? Entonces re-pedirla no descarga nada: la
  /// foto está en la caché y la fila debe resolver de disco.
  bool recienAterrizada(String ruta) {
    final a = _aterrizadaEn[ruta];
    return a != null && _ahora().difference(a) < ventanaAterrizaje;
  }

  /// Registra que la ruta ya está en la caché (la bajó la
  /// propia cola o la ficha con obtener): limpia su fallo
  /// y abre la ventana de aterrizaje.
  void registrarAterrizaje(String ruta) {
    _falloEn.remove(ruta);
    _aterrizadaEn[ruta] = _ahora();
  }

  /// Olvida el aterrizaje de una ruta (invalidación
  /// explícita o expulsión del LRU): la próxima vez que una
  /// fila la pida, la cola puede volver a descargarla.
  void olvidarAterrizaje(String ruta) => _aterrizadaEn.remove(ruta);

  /// F1E-15: generación de limpieza total. Las descargas
  /// EN CURSO la capturan al salir; si al volver la
  /// generación cambió, su resultado se descarta SIN
  /// efectos: ni aterrizaje, ni castigo, ni caída al
  /// respaldo (antes, una descarga en vuelo que volvía
  /// null tras la limpieza encolaba el respaldo `original`
  /// — una descarga NUEVA nacida después de la limpieza —
  /// y el castigo de 45 s se repoblaba para la sesión
  /// siguiente: la limpieza dejaba de ser concluyente).
  int _generacionLimpieza = 0;

  /// 1.39 (G12-05): vacía la cola y sus castigos/ventanas —
  /// lo usa la limpieza total de la caché al cerrar sesión.
  void limpiarTodo() {
    _generacionLimpieza++;
    _cola.clear();
    _enColaSet.clear();
    // 1.50 (A3c-20): también _enCurso — sin vaciarlo, tras
    // el logout pendiente() seguía viendo las rutas en
    // vuelo de la sesión saliente y encolar() descartaba
    // las peticiones de la nueva hasta que el futuro viejo
    // acabara. Los futuros en vuelo siguen vivos, pero su
    // resultado ya se descarta por generación (F1E-15) y
    // su whenComplete ya no retira la entrada ajena
    // (guarda identical de _bombear).
    _enCurso.clear();
    _falloEn.clear();
    _aterrizadaEn.clear();
  }

  void encolar(Iterable<String> rutas) {
    for (final r in rutas) {
      if (r.isEmpty || pendiente(r) || enBackoff(r) || recienAterrizada(r)) {
        continue;
      }
      _cola.add(r);
      _enColaSet.add(r);
    }
    _bombear();
  }

  void _bombear() {
    while (_enCurso.length < concurrencia && _cola.isNotEmpty) {
      final ruta = _cola.removeFirst();
      _enColaSet.remove(ruta);
      final fut = _descargarUna(ruta);
      _enCurso[ruta] = fut;
      fut.whenComplete(() {
        // A3c-20: solo se retira la entrada si sigue siendo
        // ESTE futuro — tras un limpiarTodo, la ruta puede
        // estar en curso otra vez con un futuro nuevo de la
        // sesión entrante y el viejo no puede llevárselo.
        if (identical(_enCurso[ruta], fut)) {
          _enCurso.remove(ruta);
        }
        _bombear();
      });
    }
  }

  Future<File?> _descargarUna(String ruta) async {
    // F1E-15: generación de limpieza al salir (ver
    // limpiarTodo).
    final genSalida = _generacionLimpieza;
    File? f;
    try {
      f = await _descargador(ruta, timeoutDescarga);
    } catch (_) {
      f = null;
    }
    if (_generacionLimpieza != genSalida) {
      // La limpieza total ocurrió en vuelo: el resultado
      // (éxito o fallo) pertenece a la sesión saliente y no
      // deja rastro en la nueva.
      return f;
    }
    if (f != null) {
      registrarAterrizaje(ruta);
      if (!_avisos.isClosed) _avisos.add(ruta);
    } else {
      if (!(_esFalloSinCastigo?.call(ruta) ?? false)) {
        _falloEn[ruta] = _ahora();
      }
      // P-3: caída al respaldo (la original de una ligera
      // que no existe o no bajó): se encola con las reglas
      // de siempre (deduplicación y su PROPIO backoff).
      final respaldo = _respaldoDe?.call(ruta);
      if (respaldo != null && respaldo != ruta) {
        encolar([respaldo]);
      }
    }
    return f;
  }
}

/// 1.50 (A3c-01): contador INCREMENTAL de bytes de la caché
/// de fotos. Antes, `_descargarRed` llamaba a `_aplicarLRU()`
/// tras CADA descarga y este listaba + hacía `stat()` de todo
/// el directorio aunque el total estuviera muy por debajo de
/// los 200 MB. Ahora el total se mantiene sumando cada
/// descarga y el escaneo completo (que lo refija con la
/// verdad de disco) solo corre al CRUZAR el umbral — o cuando
/// el total se desconoce (arranque, invalidación), caso en el
/// que hay que escanear para saberlo. PURO, testeable.
class ContadorBytesCacheFotos {
  int? _total;

  /// Total conocido, o null si aún no se ha escaneado.
  int? get total => _total;

  /// Registra una descarga de [bytes]. Devuelve true si toca
  /// aplicar el LRU: total desconocido o umbral cruzado.
  bool registrarDescarga(int bytes, int maxBytes) {
    final t = _total;
    if (t == null) return true;
    _total = t + bytes;
    return _total! > maxBytes;
  }

  /// El escaneo de disco fija el total real.
  void fijarTotal(int total) => _total = total;

  /// Un borrado ajeno al LRU (invalidación) deja el total
  /// sin saber: el próximo LRU re-escanea en vez de fiarse.
  void desconocer() => _total = null;

  /// Caché vaciada por completo (limpieza total).
  void vaciar() => _total = 0;
}

class FotoCache {
  FotoCache._();
  static final FotoCache instance = FotoCache._();

  /// v1.2.8: límite de 200MB (~2,500 fotos display WebP).
  static const int maxBytes = 200 * 1024 * 1024;

  /// 1.50 (A3c-21): tope de UNA descarga (20 MB, holgado
  /// para una foto): la bajada va en STREAMING a un
  /// temporal y al superarlo se descarta el temporal sin
  /// cachear — antes `Response.bodyBytes` cargaba el
  /// cuerpo entero en memoria y un archivo corrupto o
  /// gigante podía tumbar la app en un teléfono modesto.
  static const int maxBytesDescarga = 20 * 1024 * 1024;

  final _auth = AuthService();
  final _memoria = <String, File>{};

  /// A3c-01: total incremental de la caché (ver la clase).
  final _contadorCache = ContadorBytesCacheFotos();
  // Fix Luna 8: lock simple para evitar evicciones concurrentes.
  bool _evictando = false;

  /// 1.39 (fluidez F-G6, adjudicación Hydrogen de superficies):
  /// cliente HTTP PERSISTENTE de las descargas. Antes cada
  /// descarga (y cada reintento tras 401) pagaba un cliente
  /// nuevo — y con él el apretón de manos TCP+TLS completo
  /// (0,6–1,8 s a 300–600 ms de RTT) — para bajar unos pocos
  /// KB. El cliente no guarda sesión: las cabeceras (apikey y
  /// Authorization) viajan POR PETICIÓN, así que reutilizarlo
  /// no toca la semántica del reintento tras 401. idleTimeout
  /// de 15 s: es el valor de fábrica de dart:io, el mismo con
  /// el que el cliente persistente del motor de sync ya opera
  /// en producción sobre la red de ETECSA (cuyos NAT cierran
  /// los sockets ociosos a los 30–60 s); por encima de ese
  /// umbral un socket reutilizado quedaría colgado hasta el
  /// timeout de la descarga. Se cierra y anula en
  /// [limpiarTodo] (ningún socket sobrevive al cierre de
  /// sesión) y se descarta ante un SocketException (socket
  /// half-open tras un cambio de celda): la siguiente descarga
  /// lo recrea perezosamente.
  http.Client? _clienteDescarga;

  http.Client get _cliente =>
      _clienteDescarga ??= http_io.IOClient(
        HttpClient()
          ..idleTimeout = const Duration(seconds: 15)
          ..connectionTimeout = const Duration(seconds: 15),
      );

  void _descartarClienteDescarga() {
    final c = _clienteDescarga;
    _clienteDescarga = null;
    if (c != null) {
      try {
        c.close();
      } catch (_) {}
    }
  }

  /// 1.31: descargas de red en vuelo, por ruta (deduplicación:
  /// la ficha y la cola nunca descargan lo mismo a la vez).
  final _enVuelo = <String, Future<File?>>{};

  /// 1.39 (G12-02): generación por ruta. [invalidar] sube la
  /// generación y suelta la entrada en vuelo: una descarga
  /// que ya viajaba cuando la foto se reemplazó o se borró
  /// NO puede aterrizar encima de la nueva — al completarse,
  /// [_descargarRed] compara la generación capturada al
  /// salir con la vigente y descarta el resultado si cambió.
  final _generacionPorRuta = <String, int>{};

  int _generacionDe(String storagePath) =>
      _generacionPorRuta[storagePath] ?? 0;

  /// Generación vigente de una ruta (visible para tests).
  int generacionDe(String storagePath) => _generacionDe(storagePath);

  void _subirGeneracion(String storagePath) {
    _generacionPorRuta[storagePath] = _generacionDe(storagePath) + 1;
  }

  /// 1.31 (IMP-18, yunque de app): rutas cuyo último fallo
  /// de red fue un 401 (JWT vencido). Un 401 NO es un
  /// fallo de la foto: la sesión puede refrescarse
  /// enseguida, así que esas rutas NO entran en la caché
  /// negativa (_falloEn) del llamador.
  final _fallo401 = <String>{};

  /// 1.33: invalidaciones DIFERIDAS por cambio de variante
  /// (ruta vieja → ruta nueva): cuando el pull cambia
  /// foto_storage entre variantes de la MISMA foto
  /// (display→original), la copia vieja NO se borra hasta
  /// que la nueva esté en disco (ver [invalidarCambioFoto]).
  final _invalidacionesDiferidas = <String, String>{};

  /// 1.31: la cola de precarga de las listas (ver su doc). Su
  /// descargador mira primero la caché (la ruta pudo aterrizar
  /// por otra vía entre el encolado y el turno) y luego baja
  /// con el timeout de la cola (30 s desde la 1.33).
  late final ColaPrecargaFotos _colaPrecarga = ColaPrecargaFotos(
    descargador: (String ruta, Duration t) async {
      // Fase 1 (FOTOS-01): el chequeo de la cola es DIRECTO:
      // con la caída de enCache, la variante vieja preservada
      // haría las veces de «ya está» y la nueva no bajaría
      // nunca por esta vía (la caída es para PINTAR, no para
      // dar por descargada la ruta vigente).
      final File? c = await _enCacheDirecto(ruta);
      if (c != null) return c;
      return _descargaCompartida(ruta, timeout: t);
    },
    // IMP-18: un fallo por 401 (JWT vencido) no entra en
    // la caché negativa de la cola.
    esFalloSinCastigo: (String ruta) => _fallo401.contains(ruta),
    // 1.34 Campo 2 (P-3): la ligera que no existe o no
    // baja cae a su ORIGINAL (las fotos viejas no tienen
    // variantes: la fila no se queda sin foto por pedir
    // primero la ligera).
    respaldoDe: (String ruta) => esRutaVarianteLigera(ruta)
        ? rutaConVariante(ruta, 'original')
        : null,
    // 1.34 (FOTOS-07): la instancia de producción mide
    // sus duraciones (backoff, ventana de aterrizaje)
    // con el reloj monotónico, inmune a los saltos
    // manuales de la hora del teléfono.
    ahora: relojMonotonico(),
  );

  final _avisosLista = StreamController<String>.broadcast();
  bool _avisosConectados = false;

  /// Rutas cuya foto acaba de aterrizar (las filas repintan
  /// por escucha al llegar la suya). 1.34 Campo 2 (P-3):
  /// cuando aterriza una variante LIGERA pedida por una
  /// lista, se avisa TAMBIÉN la ruta original: la fila que
  /// pidió la original repinta y resuelve la ligera de
  /// disco con [enCacheParaLista].
  Stream<String> get aterrizajes {
    if (!_avisosConectados) {
      _avisosConectados = true;
      _colaPrecarga.aterrizajes.listen((r) {
        if (_avisosLista.isClosed) return;
        _avisosLista.add(r);
        if (esRutaVarianteLigera(r)) {
          final orig = rutaConVariante(r, 'original');
          if (orig != null) _avisosLista.add(orig);
        }
      });
    }
    return _avisosLista.stream;
  }

  /// 1.31: pide la descarga de fondo de [rutas] para las
  /// listas (sin esperar nada: el resultado llega por
  /// [aterrizajes] y por la caché). Respeta la caché
  /// negativa y la deduplicación de la cola.
  /// 1.34 Campo 2 (P-3): si la ruta es la ORIGINAL de una
  /// foto con variantes, la lista pide primero la hermana
  /// DISPLAY (lo que un avatar de 40–56 dp necesita); si
  /// la ligera no existe o no baja, la cola cae a la
  /// original por su respaldo, y si la ligera está en
  /// backoff se pide la original directamente.
  void precargar(Iterable<String> rutas) {
    for (final r in rutas) {
      final ligera = r.toLowerCase().contains('_original.')
          ? rutaConVariante(r, 'display')
          : null;
      if (ligera == null || _colaPrecarga.enBackoff(ligera)) {
        _colaPrecarga.encolar([r]);
      } else {
        _colaPrecarga.encolar([ligera]);
      }
    }
  }

  /// 1.34 Campo 2 (P-3): resolución de DISCO para listas.
  /// Como [enCache], pero si la ruta pedida es la original
  /// y no está, sirve la hermana ligera (display, luego
  /// thumb) que SÍ esté en el teléfono: la fila pinta la
  /// copia ligera en vez de las iniciales. La descarga
  /// deliberada (la ficha, [obtener]) NO pasa por aquí:
  /// sigue trayendo la ruta pedida tal cual.
  Future<File?> enCacheParaLista(String? storagePath) async {
    final directo = await enCache(storagePath);
    if (directo != null ||
        storagePath == null ||
        storagePath.isEmpty) {
      return directo;
    }
    for (final v in const ['display', 'thumb']) {
      final sib = rutaConVariante(storagePath, v);
      if (sib == null) continue;
      final f = await _enCacheDirecto(sib);
      if (f != null) return f;
    }
    return null;
  }

  /// 1.23 (Delta Argón 3ª#7): tope de entradas del índice en
  /// memoria. El Map conserva el orden de inserción y
  /// [_recordar] reinserta al final en cada uso: el índice es
  /// un LRU y al pasar del tope cae la entrada más vieja (el
  /// ARCHIVO sigue en disco; solo se olvida el atajo).
  static const int _maxEntradasMemoria = 300;

  void _recordar(String storagePath, File f) {
    _memoria.remove(storagePath);
    _memoria[storagePath] = f;
    while (_memoria.length > _maxEntradasMemoria) {
      _memoria.remove(_memoria.keys.first);
    }
    // 1.33: si esta ruta era la variante nueva que una
    // invalidación diferida esperaba, la variante vieja ya
    // sobra: se invalida ahora, con la nueva SÍ en disco.
    final cumplidas = <String>[
      for (final e in _invalidacionesDiferidas.entries)
        if (e.value == storagePath) e.key,
    ];
    for (final vieja in cumplidas) {
      _invalidacionesDiferidas.remove(vieja);
      unawaited(invalidar(vieja));
    }
  }

  /// 1.33: la migración de nombres legados corre una sola
  /// vez por proceso, en el primer acceso al directorio.
  bool _migracionLegadoHecha = false;

  /// 1.49 S-A3 (A3c-03): el directorio de la caché se resuelve
  /// UNA vez por proceso (antes: una llamada de canal por cada
  /// acceso a _dir()).
  Directory? _dirCache;

  Future<Directory> _dir() async {
    final cache = _dirCache;
    if (cache != null) return cache;
    final base = await getApplicationDocumentsDirectory();
    // NOTA: 'fotos_cache' es distinto de 'fotos/' (cola de subida).
    // El LRU nunca toca el directorio de la cola (Fix Luna 9).
    final d = Directory('${base.path}/fotos_cache');
    if (!await d.exists()) await d.create(recursive: true);
    if (!_migracionLegadoHecha) {
      _migracionLegadoHecha = true;
      await _migrarNombresLegado(d);
    }
    return _dirCache = d;
  }

  /// 1.33: el nombre canónico de un archivo legado, o null
  /// si [nombre] no es un legado con extensión distinta.
  /// Antes del 2026-10-15 (commit 7d4cc31) todo archivo de
  /// la caché se guardaba como <saneado>.jpg; desde entonces
  /// se busca <saneado>.<extensión real>. Para rutas .jpg
  /// ambos nombres coinciden; para .webp/.png el archivo
  /// viejo quedaba invisible para [enCache] pese a estar en
  /// el teléfono.
  String? _nombreCanonicoDesdeLegado(String nombre) {
    if (!nombre.endsWith('.jpg')) return null;
    final sinExt = nombre.substring(0, nombre.length - '.jpg'.length);
    if (sinExt.endsWith('_webp')) return '$sinExt.webp';
    if (sinExt.endsWith('_png')) return '$sinExt.png';
    return null;
  }

  /// 1.33: el nombre legado (<saneado>.jpg) de una ruta, o
  /// null si coincide con el canónico (rutas .jpg).
  String? _nombreLegado(String storagePath) {
    final legado = '${_nombreArchivo(storagePath)}.jpg';
    final canonico =
        '${_nombreArchivo(storagePath)}${_extDeStorage(storagePath)}';
    return legado == canonico ? null : legado;
  }

  /// 1.33: barrido único que renombra los archivos legados
  /// a su nombre canónico cuando el destino no existe. Lo
  /// que el barrido no alcance lo cubre el rescate puntual
  /// de [enCache].
  Future<void> _migrarNombresLegado(Directory d) async {
    try {
      await for (final e in d.list()) {
        if (e is! File) continue;
        final nombre = e.path.split(Platform.pathSeparator).last;
        final canonico = _nombreCanonicoDesdeLegado(nombre);
        if (canonico == null) continue;
        final destino = File('${d.path}/$canonico');
        if (await destino.exists()) continue;
        try {
          await e.rename(destino.path);
        } catch (_) {}
      }
    } catch (_) {}
  }

  String _nombreArchivo(String storagePath) =>
      storagePath.replaceAll(_reNoAlfanumerico, '_');

  /// v1.3.3: extrae la extensión real del storagePath (.webp, .png).
  /// Por defecto .jpg para rutas sin extensión reconocible.
  String _extDeStorage(String storagePath) {
    final p = storagePath.toLowerCase();
    if (p.endsWith('.webp')) return '.webp';
    if (p.endsWith('.png')) return '.png';
    return '.jpg';
  }

  /// v1.3.3: construye el File del caché preservando la extensión
  /// original (no fuerza .jpg, para no romper con archivos .webp).
  File _archivoCache(Directory d, String storagePath) =>
      File('${d.path}/${_nombreArchivo(storagePath)}${_extDeStorage(storagePath)}');

  /// Foto ya descargada (sin red). Null si no está en caché.
  /// v1.2.8: hace touch para LRU real.
  ///
  /// Fase 1 (FOTOS-01): si la ruta pedida es la variante
  /// NUEVA de un cambio de foto_storage aún no aterrizado
  /// (hay una invalidación diferida que la espera), la
  /// resolución cae a la copia VIEJA preservada: la
  /// superficie pinta la foto que el teléfono SÍ tiene en
  /// vez de las iniciales mientras la nueva baja. Sin esta
  /// caída, la diferida conservaba el archivo pero ninguna
  /// superficie lo pintaba (todas resuelven por la ruta
  /// vigente) y el vaivén seguía visible.
  /// A10-27·h (1.50): la fecha de cambio del archivo de una
  /// foto EN CACHÉ (null si no está cacheada): es la señal
  /// local de «la foto cambió» que un pull trae al
  /// reemplazar el archivo. Sin archivo no hay red: la
  /// caché se conserva tal cual cuando no hay pull nuevo.
  Future<DateTime?> fechaCambioEnCache(String? storagePath) async {
    final f = await _enCacheDirecto(storagePath);
    if (f == null) return null;
    try {
      return await f.lastModified();
    } catch (_) {
      return null;
    }
  }

  Future<File?> enCache(String? storagePath) async {
    final directo = await _enCacheDirecto(storagePath);
    if (directo != null ||
        storagePath == null ||
        storagePath.isEmpty) {
      return directo;
    }
    for (final e in _invalidacionesDiferidas.entries) {
      if (e.value == storagePath) {
        final vieja = await _enCacheDirecto(e.key);
        if (vieja != null) return vieja;
      }
    }
    return null;
  }

  /// La resolución directa de una ruta (memoria → nombre
  /// canónico → rescate legado), SIN la caída a la variante
  /// preservada de [enCache]. La usa invalidarCambioFoto
  /// para saber si la variante nueva está en disco DE
  /// VERDAD (con la caída, la vieja haría las veces de
  /// nueva y la diferida se cancelaría antes de tiempo).
  /// F1E-15: longitud de un archivo que puede desaparecer
  /// entre el exists() y el length() (LRU o invalidación
  /// concurrente): el FileSystemException se convierte en
  /// «no usable» (-1) en vez de subir por enCache/obtener
  /// como un fallo de la pantalla.
  Future<int> _longitudSegura(File f) async {
    try {
      // A3c-03: UN stat en vez de exists()+length() (dos
      // llamadas al sistema sobre el mismo archivo); un
      // directorio en la ruta vale -1, como cuando length()
      // lanzaba FileSystemException.
      final st = await f.stat();
      if (st.type == FileSystemEntityType.notFound ||
          st.type == FileSystemEntityType.directory) {
        return -1;
      }
      return st.size;
    } on FileSystemException {
      return -1;
    }
  }

  Future<File?> _enCacheDirecto(String? storagePath) async {
    if (storagePath == null || storagePath.isEmpty) return null;
    final mem = _memoria[storagePath];
    if (mem != null) {
      // Argón #8-6: un caché truncado (0 bytes) no vale: forzar
      // re-descarga en vez de devolverlo siempre.
      final largoMem = await _longitudSegura(mem);
      if (largoMem > 0) {
        _recordar(storagePath, mem); // LRU 3ª#7: uso = más reciente.
        await _tocar(mem);
        return mem;
      }
      if (largoMem == 0) {
        _memoria.remove(storagePath);
        try {
          await mem.delete();
        } catch (_) {}
      }
    }
    final d = await _dir();
    final f = _archivoCache(d, storagePath);
    final largoF = await _longitudSegura(f);
    if (largoF > 0) {
      _recordar(storagePath, f);
      await _tocar(f);
      return f;
    }
    if (largoF == 0) {
      try {
        await f.delete();
      } catch (_) {}
    }
    // 1.33: rescate del nombre legado (descargas anteriores
    // al 2026-10-15, siempre .jpg): si el canónico no está
    // pero el legado sí, se renombra al canónico y vale —
    // la foto estaba en el teléfono y no se veía.
    final legadoNombre = _nombreLegado(storagePath);
    if (legadoNombre != null) {
      final legado = File('${d.path}/$legadoNombre');
      final largoLegado = await _longitudSegura(legado);
      if (largoLegado > 0) {
        try {
          await legado.rename(f.path);
        } catch (_) {}
        if (await f.exists()) {
          _recordar(storagePath, f);
          await _tocar(f);
          return f;
        }
        _recordar(storagePath, legado);
        return legado;
      }
      if (largoLegado == 0) {
        try {
          await legado.delete();
        } catch (_) {}
      }
    }
    return null;
  }

  /// Descarga la foto si no está en caché. Null si falla.
  /// v1.0.9: mejor manejo de errores.
  /// v1.2.8: aplica LRU tras guardar.
  /// 1.31: SOLO para descargas deliberadas (la ficha): las
  /// listas usan [precargar]. Deduplica en vuelo con la cola
  /// y alimenta su caché negativa si falla (las listas no
  /// deben reintentar tras el fallo de la ficha).
  Future<File?> obtener(String? storagePath) async {
    if (storagePath == null || storagePath.isEmpty) return null;
    // F1E-16: la descarga deliberada (la ficha) comprueba
    // la ruta EXACTA primero. enCache cae a la variante
    // preservada por la invalidación diferida: si el
    // servidor promovió la foto de display a original, la
    // ficha recibía la display PARA SIEMPRE y la original
    // nunca se descargaba — contra el contrato de
    // enCacheParaLista («la descarga deliberada sigue
    // trayendo la ruta pedida tal cual»). La copia
    // preservada solo vale como respaldo si la descarga
    // de la pedida falla.
    final directo = await _enCacheDirecto(storagePath);
    if (directo != null) return directo;
    final preservada = await enCache(storagePath);
    final f = await _descargaCompartida(storagePath,
        timeout: const Duration(seconds: 30));
    if (f != null) {
      // 1.33: la ficha deja la ruta marcada como aterrizada
      // en la cola (limpia el fallo y abre la ventana de
      // aterrizaje: las listas no la re-descargan).
      _colaPrecarga.registrarAterrizaje(storagePath);
      return f;
    }
    if (!_fallo401.contains(storagePath)) {
      // IMP-18: un 401 no castiga la ruta.
      _colaPrecarga.registrarFallo(storagePath);
    }
    return preservada;
  }

  /// Descarga compartida en vuelo: si la ruta ya se está
  /// bajando (la ficha o la cola), el llamador se une a ESE
  /// futuro en vez de abrir otra descarga (manda el timeout
  /// del que llegó primero). Null si falla.
  Future<File?> _descargaCompartida(String storagePath,
      {required Duration timeout}) {
    final enVuelo = _enVuelo[storagePath];
    if (enVuelo != null) return enVuelo;
    final fut = _descargarRed(storagePath, timeout: timeout);
    _enVuelo[storagePath] = fut;
    // G12-02: al completarse solo se retira SU entrada — si
    // una invalidación la soltó y otra descarga ocupó el
    // hueco, el futuro viejo no puede llevársela por delante.
    fut.whenComplete(() {
      if (identical(_enVuelo[storagePath], fut)) {
        _enVuelo.remove(storagePath);
      }
    });
    return fut;
  }

  /// La descarga de red en sí (sin caché previa ni negativa:
  /// de eso se encargan [obtener] y la cola). Null si falla.
  Future<File?> _descargarRed(String storagePath,
      {required Duration timeout}) async {
    // G12-02: la generación al SALIR; si [invalidar] la sube
    // mientras esta descarga viaja, el resultado es de la
    // foto VIEJA y se descarta antes de tocar disco/memoria.
    final generacionSalida = _generacionDe(storagePath);
    _fallo401.remove(storagePath);
    // F1E-15: el temporal vive fuera del try para poder
    // borrarlo también cuando writeAsBytes/rename fallan
    // (antes solo se borraba en la rama de generación
    // cambiada y el resto quedaba huérfano hasta el
    // barrido de 24 h, sin contar para el LRU).
    File? tmp;
    try {
      // F-G6: ambas llamadas (la inicial y el reintento tras
      // 401) van por el cliente persistente de la caché; la
      // cabecera Authorization se construye por petición, así
      // que el reintento con el token nuevo reutiliza incluso
      // la conexión caliente.
      // A3c-21: la petición va en streaming (send), no con
      // el cuerpo entero en memoria.
      Future<http.StreamedResponse> pedir(String token) {
        final req = http.Request(
            'GET',
            Uri.parse('${AppConfig.supabaseUrl}/storage/v1/object/'
                '${AppConfig.bucketFotos}/$storagePath'))
          ..headers['apikey'] = AppConfig.anonKey;
        if (token.isNotEmpty) {
          req.headers['Authorization'] = 'Bearer $token';
        }
        return _cliente.send(req).timeout(timeout);
      }
      final tokenInicial = _auth.session?.accessToken ?? '';
      var r = await pedir(tokenInicial);
      // 1.31 (IMP-18): ante un 401 (JWT vencido), refrescar
      // la sesión y reintentar UNA vez — el patrón _reqAuth
      // de sync. Si el refresh falla (sin red), se conserva
      // la respuesta original: un fallo de red no es un
      // vencimiento.
      // 1.35 (campo 1.34 nº 7): el refresco va por el
      // pipeline de sesión (AuthService.tokenTras401), como
      // en _reqAuth — serializado, adopción de la persistida
      // primero, sin re-presentar a ciegas tras un corte (el
      // timeout de 20 s de A-1/G-1 vive ahora en el
      // pipeline) y en un isolate de fondo NUNCA: el pipeline
      // devuelve null y se conserva el 401 original, la
      // degradación de siempre ante un refresco imposible.
      if (r.statusCode == 401) {
        // A3c-21: el cuerpo del 401 no se consume; se suelta
        // el stream antes de reintentar.
        unawaited(r.stream.drain<void>().catchError((_) {}));
        final nuevo = await _auth.tokenTras401(tokenInicial);
        if (nuevo != null && nuevo.isNotEmpty) {
          // Yunque 3.34 (K1-2): el REINTENTO va FUERA de
          // cualquier try, espejo de A-2 en sync.dart
          // (_reqAuth). Dentro, su propio timeout (el del
          // llamador, 30 s) caía en el catch del refresco y
          // quedaba en pie el 401 original: un corte de
          // transporte se disfrazaba de fallo de
          // autenticación (la ruta entraba en _fallo401, sin
          // el castigo de la caché negativa, y el log decía
          // «HTTP 401»). Fuera, el error del reintento lo
          // trata el catch exterior de _descargarRed como lo
          // que es: un fallo de descarga genérico.
          r = await pedir(nuevo);
        }
      }
      if (r.statusCode == 401) {
        _fallo401.add(storagePath);
      }
      if (r.statusCode != 200) {
        // AA2: a la bitácora, no print (queda en diagnóstico).
        unawaited(r.stream.drain<void>().catchError((_) {}));
        AppLog.error('fotos', 'cache_http',
            d: 'HTTP ${r.statusCode} para $storagePath');
        return null;
      }
      // A3c-21: tope por Content-Length ANTES de gastar un
      // byte de disco, y tope corrido durante el streaming.
      final declarado = r.contentLength ?? -1;
      if (declarado > maxBytesDescarga) {
        unawaited(r.stream.drain<void>().catchError((_) {}));
        AppLog.error('fotos', 'foto_demasiado_grande',
            d: '$storagePath declara $declarado B '
                '(tope $maxBytesDescarga)');
        return null;
      }
      final d = await _dir();
      // v1.3.3: preservar la extensión original (el servidor sube .webp).
      final f = _archivoCache(d, storagePath);
      // Argón #8-6: escritura atómica (tmp + rename) o un corte a
      // mitad dejaba un archivo truncado que enCache devolvía siempre.
      tmp = File(
          '${f.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
      var totalBytes = 0;
      var excedida = false;
      final sink = tmp.openWrite();
      try {
        await for (final chunk in r.stream) {
          totalBytes += chunk.length;
          if (totalBytes > maxBytesDescarga) {
            excedida = true;
            break;
          }
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (excedida) {
        try {
          await tmp.delete();
        } catch (_) {}
        tmp = null;
        AppLog.error('fotos', 'foto_demasiado_grande',
            d: '$storagePath superó $maxBytesDescarga B '
                'a mitad de descarga');
        return null;
      }
      if (totalBytes == 0) {
        try {
          await tmp.delete();
        } catch (_) {}
        tmp = null;
        AppLog.error('fotos', 'cache_http',
            d: 'HTTP 200 sin cuerpo para $storagePath');
        return null;
      }
      // G12-02: la foto cambió mientras bajaba — el temporal
      // se tira y NADA aterriza: ni archivo ni índice.
      if (_generacionDe(storagePath) != generacionSalida) {
        try {
          await tmp.delete();
        } catch (_) {}
        return null;
      }
      await tmp.rename(f.path);
      // F1E-15: la generación se re-comprueba TRAS el
      // rename — una invalidación durante ese await dejaba
      // aterrizar y recordar el contenido viejo.
      if (_generacionDe(storagePath) != generacionSalida) {
        try {
          await f.delete();
        } catch (_) {}
        return null;
      }
      _recordar(storagePath, f);
      // A3c-01: el LRU solo corre si el contador incremental
      // cruzó el umbral (o el total se desconoce); bajo el
      // umbral, una descarga ya no paga el listado + stat()
      // de todo el directorio.
      if (_contadorCache.registrarDescarga(totalBytes, maxBytes)) {
        await _aplicarLRU();
      }
      return f;
    } catch (e) {
      // F1E-15: el temporal no sobrevive a un fallo de
      // escritura/rename.
      final t = tmp;
      if (t != null) {
        try {
          await t.delete();
        } catch (_) {}
      }
      // F-G6: un SocketException delata un socket half-open
      // en el pool (cambio de celda, corte de datos): el
      // cliente persistente se descarta UNA vez y la próxima
      // descarga lo recrea. El fallo en sí se trata como el
      // fallo de descarga de siempre, sin reintentos en bucle.
      if (e is SocketException) _descartarClienteDescarga();
      AppLog.error('fotos', 'cache_descarga',
          d: 'error descargando $storagePath: $e');
      return null;
    }
  }

  /// Invalida el caché para una ruta (fuerza re-descarga).
  /// v1.3.3: preserva la extensión original al buscar el archivo.
  Future<void> invalidar(String? storagePath) async {
    if (storagePath == null || storagePath.isEmpty) return;
    // A3c-01: la invalidación borra un archivo de tamaño no
    // contabilizado aquí: el total incremental deja de ser
    // fiable y el próximo LRU re-escanea.
    _contadorCache.desconocer();
    // G12-02: la invalidación sube la generación y suelta la
    // descarga en vuelo de esta ruta — su resultado, al
    // llegar, se descarta por generación vieja y el próximo
    // pedido abre una descarga nueva.
    _subirGeneracion(storagePath);
    _enVuelo.remove(storagePath);
    // 1.33: una invalidación directa cancela la diferida
    // que hubiera pendiente sobre esta misma ruta.
    // Fase 1 (FOTOS-06c): también las diferidas donde esta
    // ruta es la variante ESPERADA (el valor): si la nueva
    // se invalida, la vieja deja de estar «preservada para
    // ella» y su borrado ya no espera a un aterrizaje que
    // nadie quiere.
    _invalidacionesDiferidas
        .removeWhere((k, v) => k == storagePath || v == storagePath);
    _memoria.remove(storagePath);
    // 1.31: una foto invalidada (nueva en la misma ruta) no
    // hereda el backoff de la anterior.
    _colaPrecarga.olvidarFallo(storagePath);
    // 1.33: tampoco hereda la ventana de aterrizaje: si la
    // ruta se invalida, la cola debe poder re-descargarla.
    _colaPrecarga.olvidarAterrizaje(storagePath);
    try {
      final d = await _dir();
      final f = _archivoCache(d, storagePath);
      if (await f.exists()) await f.delete();
      // F1E-15: el nombre LEGADO también se borra — si
      // coexistían canónico y legado, la invalidación solo
      // borraba el canónico y _enCacheDirecto resucitaba la
      // copia legada en la siguiente solicitud.
      final legadoNombre = _nombreLegado(storagePath);
      if (legadoNombre != null) {
        final legado = File('${d.path}/$legadoNombre');
        if (await legado.exists()) await legado.delete();
      }
    } catch (_) {}
  }

  /// 1.39 (G12-05, privacidad): limpieza TOTAL de la caché
  /// al cerrar sesión — disco e índice en memoria. Las fotos
  /// vistas con la sesión del dueño (incluidas las de
  /// clientes protegidos) no pueden quedar en el teléfono
  /// para el entrenador que entre después. Las generaciones
  /// de todo lo conocido suben: una descarga en vuelo de la
  /// sesión saliente se descarta al aterrizar (G12-02).
  /// Solo toca el directorio de la caché (`fotos_cache`),
  /// nunca el de la cola de subida (`fotos/`).
  Future<void> limpiarTodo() async {
    // F-G6: el cliente persistente se cierra con la sesión —
    // ningún socket del pool sobrevive al cierre; la próxima
    // sesión lo recrea perezosamente. Cerrar con descargas en
    // vuelo es inocuo: sus resultados se descartan por
    // generación (G12-02) como hasta ahora.
    _descartarClienteDescarga();
    final rutas = <String>{
      ..._memoria.keys,
      ..._enVuelo.keys,
      ..._generacionPorRuta.keys,
      ..._invalidacionesDiferidas.keys,
      ..._invalidacionesDiferidas.values,
    };
    for (final r in rutas) {
      _subirGeneracion(r);
    }
    _enVuelo.clear();
    _memoria.clear();
    _invalidacionesDiferidas.clear();
    _fallo401.clear();
    _colaPrecarga.limpiarTodo();
    try {
      final d = await _dir();
      if (await d.exists()) {
        await for (final e in d.list()) {
          if (e is File) {
            try {
              await e.delete();
            } catch (_) {}
          }
        }
      }
      // A3c-01: directorio vaciado, el contador vuelve a 0.
      _contadorCache.vaciar();
    } catch (_) {
      // A3c-01: si la limpieza falló a medias, el total ya
      // no se conoce (nunca un 0 falso).
      _contadorCache.desconocer();
    }
  }

  /// 1.33: ¿[a] y [b] son dos variantes de la MISMA foto?
  /// Las variantes de una foto cuelgan del mismo foto_uuid
  /// (`clientes/<id>/<uuid>_display.jpg`, `..._original.jpg`,
  /// `..._thumb.jpg`): coinciden si al quitar la extensión y
  /// el sufijo de variante queda la misma raíz. Una foto
  /// DISTINTA (otro uuid, otra carpeta) nunca coincide.
  static bool _esVarianteDeLaMismaFoto(String a, String b) {
    String raiz(String p) {
      var s = p.toLowerCase();
      s = s.replaceFirst(_reExtFoto, '');
      s = s.replaceFirst(_reSufijoVariante, '');
      return s;
    }

    return a != b && raiz(a) == raiz(b);
  }

  /// 1.33: invalidación al cambiar foto_storage en un pull
  /// (la llaman los tres sitios de localdb y el de
  /// suplementos en sync, con la ruta vieja y la nueva).
  ///
  /// - Si vieja y nueva son variantes de la MISMA foto, la
  ///   copia vieja NO se borra: sigue sirviendo hasta que la
  ///   nueva variante esté descargada y verificada en disco;
  ///   al aterrizar, [_recordar] ejecuta la invalidación
  ///   diferida. Así el cliente nunca se queda sin foto por
  ///   un cambio de enlace entre variantes — el vaivén de
  ///   la 1.32: el servidor promovía display→original y el
  ///   pull borraba la display ya descargada, dejando la
  ///   fila a merced de bajar la original por un enlace malo.
  /// - Si la nueva ya está en disco, la vieja sobra ya.
  /// - Cualquier otro cambio (otra foto, foto quitada) se
  ///   comporta como [invalidar] de siempre.
  Future<void> invalidarCambioFoto(String? vieja, String? nueva) async {
    if (vieja == null || vieja.isEmpty || vieja == nueva) return;
    if (nueva != null &&
        nueva.isNotEmpty &&
        _esVarianteDeLaMismaFoto(vieja, nueva)) {
      // La ruta que manda ahora nunca puede quedar como
      // víctima de una invalidación diferida anterior.
      _invalidacionesDiferidas.remove(nueva);
      // 1.34 (FOTOS-06, carrera registro/aterrizaje): la
      // diferida se registra ANTES de comprobar, no
      // después. En el orden viejo, si la nueva aterrizaba
      // durante el await de la comprobación, su _recordar
      // corría sin entrada que cumplir y la entrada nacía
      // ya cumplida: la vieja quedaba pegada hasta un
      // futuro _recordar de la misma ruta (que puede no
      // llegar en la sesión). Registrada ya, cualquier
      // aterrizaje en la ventana la ejecuta al momento.
      _invalidacionesDiferidas[vieja] = nueva;
      // Fase 1 (FOTOS-01): la comprobación es DIRECTA — con
      // la caída de enCache, la copia vieja de OTRA diferida
      // haría las veces de «la nueva ya está» y esta se
      // invalidaría sin estar en disco. Todo retorno no
      // nulo de _enCacheDirecto recuerda la ruta: si ese
      // _recordar ejecutó esta diferida (la entrada ya no
      // está), no hay nada más que hacer; si la entrada
      // sigue viva pese al acierto, se invalida aquí.
      if (await _enCacheDirecto(nueva) != null &&
          _invalidacionesDiferidas.remove(vieja) != null) {
        await invalidar(vieja);
      }
      return;
    }
    await invalidar(vieja);
  }

  /// Actualiza la marca de tiempo (para LRU real por acceso).
  Future<void> _tocar(File file) async {
    try {
      await file.setLastModified(DateTime.now());
    } catch (_) {}
  }

  /// Expulsa los archivos más viejos hasta estar bajo maxBytes.
  /// Corrección Gemini: un solo escaneo O(N), sort en memoria sin I/O.
  /// Fix Luna 8: lock anti-reentrancia. Fix Luna 9: solo archivos del
  /// caché (nunca toca otros directorios). v1.3.3: .jpg, .webp y .png.
  Future<void> _aplicarLRU() async {
    if (_evictando) return;
    _evictando = true;
    try {
      final d = await _dir();
      if (!await d.exists()) return;
      final entities = await d.list().toList();
      final items = <_CacheItem>[];
      int totalBytes = 0;

      // Escaneo O(N) único. Solo archivos del caché (Fix Luna 9).
      // v1.3.3: también .webp y .png (preservamos la extensión original).
      for (final entity in entities) {
        if (entity is File &&
            (entity.path.endsWith('.jpg') ||
                entity.path.endsWith('.webp') ||
                entity.path.endsWith('.png'))) {
          try {
            final stat = await entity.stat();
            totalBytes += stat.size;
            items.add(_CacheItem(entity, stat.size, stat.modified));
          } catch (_) {}
        } else if (entity is File && entity.path.endsWith('.tmp')) {
          // SB-09 (auditoría sync 1.21): los .tmp de escrituras
          // atómicas interrumpidas quedaban fuera del LRU para
          // siempre (no cuentan ni se expulsan): se borran los
          // de más de 24 h en este mismo barrido.
          try {
            final stat = await entity.stat();
            if (DateTime.now().difference(stat.modified).inHours >=
                24) {
              await entity.delete();
            }
          } catch (_) {}
        }
      }

      // A3c-01: el escaneo refija el contador incremental
      // con la verdad de disco.
      _contadorCache.fijarTotal(totalBytes);
      if (totalBytes <= maxBytes) return;

      items.sort((a, b) => a.lastAccessed.compareTo(b.lastAccessed));

      // 1.23 (Delta Argón 3ª#7): mapa inverso ruta→clave UNA
      // vez (O(N) total); antes cada expulsión hacía un
      // removeWhere O(N) sobre el índice en memoria.
      final clavePorRuta = <String, String>{
        for (final e in _memoria.entries) e.value.path: e.key,
      };
      for (final item in items) {
        if (totalBytes <= maxBytes) break;
        totalBytes -= item.size;
        try {
          // Verificar que aún existe antes de borrar (Fix Luna 8:
          // otro proceso pudo haberlo tocado).
          if (await item.file.exists()) {
            await item.file.delete();
          }
        } catch (_) {}
        final clave = clavePorRuta[item.file.path];
        if (clave != null) {
          _memoria.remove(clave);
          // 1.33: el archivo expulsado ya no está en disco;
          // la cola olvida su aterrizaje para poder re-bajarlo.
          _colaPrecarga.olvidarAterrizaje(clave);
        }
      }
      // A3c-01: el total tras la expulsión también refija el
      // contador (totalBytes ya descuenta lo expulsado).
      _contadorCache.fijarTotal(totalBytes);
    } catch (_) {}
    finally {
      _evictando = false;
    }
  }
}
