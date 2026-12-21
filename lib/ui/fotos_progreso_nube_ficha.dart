import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../auth.dart';
import '../config.dart';
import '../fotos_progreso_cache.dart';
import '../negocio.dart' show fmtFecha;
import '../tiempo.dart' show parseFecha;
import 'componentes.dart';
import 'ficha_secciones.dart' show mesesEsFicha;
import 'diseno.dart';

/// 1.39 (G4, adjudicación H1 nº 6): la llamada REAL de
/// listado, extraída del State para poder dispararla como
/// PRECARGA al abrir la ficha (antes de que la sección se
/// monte): es la misma llamada que la sección hará, con el
/// mismo contrato de éxito (200 + ok:true + lista válida;
/// cualquier fallo lanza, y un fallo de sesión se distingue
/// como tal).
Future<List<Map<String, dynamic>>> cargarFotosProgresoNubeReal(
    int clienteId) async {
  final token = AuthService().session?.accessToken ?? '';
  if (token.isEmpty) {
    throw const _ErrorSesionFotos();
  }
  final r = await http
      .post(
        Uri.parse(
            '${AppConfig.supabaseUrl}/functions/v1/cliente-foto-progreso'),
        headers: {
          'apikey': AppConfig.anonKey,
          'Authorization': 'Bearer $token',
          'x-accion': 'admin_listar',
          'x-cliente-id': '$clienteId',
        },
      )
      .timeout(const Duration(seconds: 12));
  if (r.statusCode == 401 || r.statusCode == 403) {
    throw const _ErrorSesionFotos();
  }
  if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
  final j = jsonDecode(r.body);
  if (j is! Map || j['ok'] != true) throw Exception('respuesta');
  final fotos = j['fotos'];
  if (fotos is! List) throw Exception('respuesta');
  return [
    for (final f in fotos)
      if (f is Map) Map<String, dynamic>.from(f),
  ];
}

/// 1.39 (G4, adjudicación H1 nº 6): precarga del LISTADO al
/// abrir la ficha — se dispara en segundo plano al abrirse
/// y la sección consume el resultado en vuelo al montarse,
/// en vez de esperar su propia llamada (el spinner inicial
/// de la sección era la latencia de esta lista). No se
/// precargan BYTES: los bytes salen de la caché en disco
/// bajo demanda. Un solo vuelo por cliente; si la sección
/// nunca llega, el resultado se descarta en silencio.
class PrecargaFotosProgreso {
  PrecargaFotosProgreso._();

  static Future<List<Map<String, dynamic>>>? _enVuelo;
  static int? _clienteEnVuelo;

  static void precargar(int clienteId) {
    if (_clienteEnVuelo == clienteId && _enVuelo != null) return;
    _clienteEnVuelo = clienteId;
    final f = cargarFotosProgresoNubeReal(clienteId);
    _enVuelo = f;
    // Sin observador no debe quedar un error sin manejar:
    // la limpieza cuelga del futuro YA tratado. Colgarla
    // del futuro crudo (whenComplete directo) dejaba un
    // futuro derivado sin nadie escuchando y su error
    // escapaba como error asíncrono no manejado
    // (CAZA-FICHA400: en producción AppLog lo volcaba a
    // last_crash.json como crash fantasma; en tests
    // tumbaba el test que abría la ficha).
    f.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_enVuelo, f)) {
        _enVuelo = null;
        _clienteEnVuelo = null;
      }
    });
  }

  /// El futuro en vuelo para [clienteId], si lo hay: la
  /// sección lo consume en vez de llamar otra vez.
  static Future<List<Map<String, dynamic>>>? tomar(int clienteId) =>
      _clienteEnVuelo == clienteId ? _enVuelo : null;
}

/// 1.27 (Fotos de progreso en la nube, Pieza G): las
/// fotos que el cliente decidió guardar EN LA NUBE,
/// vistas desde su ficha.
///
/// SOLO el dueño: la ficha monta este widget solo si
/// isOwner, y da igual lo que la UI haga — la puerta
/// es la Edge Function cliente-foto-progreso, que
/// verifica es_dueno() por UID en el servidor para
/// cada acción (listar, ver, eliminar). El bucket es
/// privado y sin policies: ni siquiera hay URL que
/// firmar desde aquí.
///
/// Eliminar aquí es moderación: borra objeto y fila en
/// el servidor, y la app del cliente lo refleja en su
/// próxima fusión. Cargadores inyectables para tests.
class SeccionFotosProgresoNube extends StatefulWidget {
  final int clienteId;
  final Future<List<Map<String, dynamic>>> Function()? cargarFotos;
  final Future<Uint8List?> Function(String fotoId)? descargarFoto;
  final Future<bool> Function(String fotoId)? eliminarFoto;

  const SeccionFotosProgresoNube({
    super.key,
    required this.clienteId,
    this.cargarFotos,
    this.descargarFoto,
    this.eliminarFoto,
  });

  @override
  State<SeccionFotosProgresoNube> createState() =>
      _SeccionFotosProgresoNubeState();
}

/// 1.28 (M4-A13): la llamada de listado falló por SESIÓN
/// (sin token o 401/403), no por red: el aviso al dueño es
/// otro («vuelve a entrar»), no «sin conexión».
class _ErrorSesionFotos implements Exception {
  const _ErrorSesionFotos();
}

/// 1.28 (M4-C5): un mes de la galería — título legible y
/// sus fotos, en el orden en que llegaron.
class GrupoFotosMes {
  final String titulo;
  final List<Map<String, dynamic>> fotos;
  const GrupoFotosMes(this.titulo, this.fotos);
}

// 1.49 (A6b-15): los nombres de mes salen de la ÚNICA
// definición compartida (mesesEsFicha, con índice 0 vacío:
// el mes 1..12 indexa directo), no de una copia local.

/// 1.28 (M4-C5, PURA): agrupa las fotos por mes de su
/// fecha, del mes más reciente al más viejo (el orden de
/// entrada se conserva DENTRO de cada mes). Las fotos sin
/// fecha legible van al grupo final «Sin fecha». Función
/// pura para poder probarla sin widgets.
List<GrupoFotosMes> agruparFotosPorMes(
    List<Map<String, dynamic>> fotos) {
  final porClave = <String, List<Map<String, dynamic>>>{};
  final titulos = <String, String>{};
  final sinFecha = <Map<String, dynamic>>[];
  for (final f in fotos) {
    final fecha = DateTime.tryParse(f['fecha']?.toString() ?? '');
    if (fecha == null) {
      sinFecha.add(f);
      continue;
    }
    final clave =
        '${fecha.year.toString().padLeft(4, '0')}-${fecha.month.toString().padLeft(2, '0')}';
    porClave.putIfAbsent(clave, () => []).add(f);
    titulos[clave] =
        '${mesesEsFicha[fecha.month]} ${fecha.year}';
  }
  final claves = porClave.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final k in claves)
      GrupoFotosMes(
          '${titulos[k]} · ${porClave[k]!.length} '
          '${porClave[k]!.length == 1 ? 'foto' : 'fotos'}',
          porClave[k]!),
    if (sinFecha.isNotEmpty)
      GrupoFotosMes('Sin fecha · ${sinFecha.length} '
          '${sinFecha.length == 1 ? 'foto' : 'fotos'}', sinFecha),
  ];
}

class _SeccionFotosProgresoNubeState
    extends State<SeccionFotosProgresoNube> {
  bool _cargando = true;
  bool _error = false;
  bool _errorSesion = false;
  // 1.36 H-C1 (136-541): el aviso de sesión vencida en
  // descargas sueltas se da una sola vez por sección.
  bool _avisoSesionDado = false;
  List<Map<String, dynamic>> _fotos = const [];

  // 1.50 (A6b-05 · ADJ-150-10 acotada): grupos por mes
  // MEMOIZADOS — agruparFotosPorMes re-parseaba cada fecha en
  // cada build; ahora solo se recalcula cuando la lista de
  // fotos cambia de identidad. (La virtualización de la
  // galería NO entra en esta pieza.)
  List<Map<String, dynamic>>? _fotosMemoRef;
  List<GrupoFotosMes>? _gruposMemo;

  List<GrupoFotosMes> _gruposFotosMemo() {
    if (!identical(_fotosMemoRef, _fotos)) {
      _fotosMemoRef = _fotos;
      _gruposMemo = agruparFotosPorMes(_fotos);
    }
    return _gruposMemo!;
  }

  // 1.28 (M4-A13): descargas en vuelo por foto y caché de
  // BYTES con tope (LRU por orden de inserción): antes cada
  // miniatura era la foto ENTERA retenida sin límite
  // (~100 fotos × 2 MB) y la celda quedaba atada al futuro
  // fallido aunque el visor sí hubiera descargado la foto.
  final Map<String, Future<Uint8List?>> _enVuelo = {};
  final Map<String, Uint8List> _bytesCache = {};
  int _bytesCacheTotal = 0;
  static const int _maxBytesCache = 24 * 1024 * 1024;
  static const int _maxFotosCache = 40;

  // 1.28 (M4-A13): caché NEGATIVA con pausa (reloj
  // monótono): una foto que falla no se re-descarga en
  // cada reconstrucción; el toque explícito la reintenta
  // al momento (forzar), como manda H-08.
  final Stopwatch _reloj = Stopwatch()..start();
  final Map<String, int> _falloEnMs = {};
  final Map<String, Future<Uint8List?>> _futuroFallo = {};
  static const int _pausaFalloMs = 30000;

  // 1.28 (M4-A13): semáforo de descargas reales a la vez.
  static const int _maxDescargas = 4;
  int _descargasActivas = 0;
  final List<Completer<void>> _esperaDescarga = [];

  bool _dispuesto = false;
  int _cargaGen = 0;
  String? _viendoId;

  // H-06 (Argón 1.27): fotos con la eliminación de
  // moderación EN VUELO (la llamada puede tardar
  // segundos): su celda se congela con un indicador y
  // no admite otro toque que dispare un segundo
  // admin_eliminar sobre la misma foto.
  final Set<String> _eliminandoIds = {};

  // 1.28 (M4-C5): proporción real (ancho/alto) de cada
  // foto, resuelta al descargar sus bytes: la rejilla
  // pinta cada celda con la forma de SU foto en vez de
  // recortar todas al mismo rectángulo.

  // 1.28 (M4-B6): selección para moderar por tandas
  // (pulsación larga entra en el modo; vacío = modo
  // normal).
  final Set<String> _seleccion = {};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // 1.28 (M4-A13/R1M4-M9): si la ficha reutiliza la sección
  // para OTRO cliente, fuera la foto del anterior: reset
  // completo y recarga.
  @override
  void didUpdateWidget(SeccionFotosProgresoNube oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clienteId != widget.clienteId) {
      _bytesCache.clear();
      _bytesCacheTotal = 0;
      _enVuelo.clear();
      _falloEnMs.clear();
      _futuroFallo.clear();
      _eliminandoIds.clear();
      _seleccion.clear();
      _viendoId = null;
      _fotos = const [];
      _cargar();
    }
  }

  // 1.28 (M4-A13/C-R2M4-H3): al salir, las descargas en
  // vuelo se descartan (el http no se puede cancelar) y
  // los que esperan hueco se despiertan para terminar.
  @override
  void dispose() {
    _dispuesto = true;
    for (final c in _esperaDescarga) {
      if (!c.isCompleted) c.complete();
    }
    _esperaDescarga.clear();
    _bytesCache.clear();
    super.dispose();
  }

  Map<String, String> _cabeceras(Map<String, String> extra) {
    final token = AuthService().session?.accessToken ?? '';
    return {
      'apikey': AppConfig.anonKey,
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      ...extra,
    };
  }

  Uri get _uri => Uri.parse(
      '${AppConfig.supabaseUrl}/functions/v1/cliente-foto-progreso');

  // 1.39 (G4): el listado real vive en la función de nivel
  // superior cargarFotosProgresoNubeReal (la misma que la
  // precarga de la ficha dispara al abrirse). Su contrato
  // de éxito es el de siempre (M4-A13: sin token = sesión
  // vencida; Yunque R4-M6-5: un 200 con el campo fotos
  // corrupto es fallo de contrato, no «sin fotos»).
  Future<List<Map<String, dynamic>>> _cargarReal() =>
      cargarFotosProgresoNubeReal(widget.clienteId);

  Future<Uint8List?> _descargarReal(String fotoId) async {
    final r = await http
        .post(
          _uri,
          headers: _cabeceras({
            'x-accion': 'admin_descargar',
            'x-foto-id': fotoId,
          }),
        )
        .timeout(const Duration(seconds: 30));
    // 1.36 H-C1 (136-541): 401/403 en la descarga suelta
    // también es sesión vencida, no «foto rota».
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw const _ErrorSesionFotos();
    }
    if (r.statusCode != 200) return null;
    final tipo = r.headers['content-type'] ?? '';
    if (!tipo.startsWith('image/')) return null;
    return r.bodyBytes;
  }

  Future<bool> _eliminarReal(String fotoId) async =>
      (await _eliminarRealDetallado(fotoId)).ok;

  /// 20×20 T3 · S03-203: el borrado distingue tres
  /// salidas — borrada (ok), NO borrada confirmada (el
  /// servidor respondió y dijo que no) e INCIERTA (la
  /// petición no volvió: timeout/red — el borrado pudo
  /// completarse sin confirmación y afirmarlo negado
  /// era mentir).
  Future<({bool ok, bool incierto})> _eliminarRealDetallado(
      String fotoId) async {
    // 1.28 (M4-A13/C-R1M4-H2): el http/timeout va envuelto
    // — sin red, la excepción escapaba y el aviso «El
    // servidor no eliminó la foto» nunca se alcanzaba.
    try {
      final r = await http
          .post(
            _uri,
            headers: _cabeceras({
              'x-accion': 'admin_eliminar',
              'x-foto-id': fotoId,
            }),
          )
          .timeout(const Duration(seconds: 12));
      // 1.36 H-C1 (136-541): 401/403 al eliminar también
      // es sesión vencida y se propaga como tal.
      if (r.statusCode == 401 || r.statusCode == 403) {
        throw const _ErrorSesionFotos();
      }
      if (r.statusCode != 200) return (ok: false, incierto: false);
      final j = jsonDecode(r.body);
      return (ok: j is Map && j['ok'] == true, incierto: false);
    } on _ErrorSesionFotos {
      // 1.39 (Argón M2-12): la sesión vencida NO se traga
      // aquí: se propaga para que quien llama la diga
      // como tal.
      rethrow;
    } catch (_) {
      // S03-203: sin respuesta no hay confirmación en
      // ningún sentido.
      return (ok: false, incierto: true);
    }
  }

  Future<void> _cargar() async {
    // 1.28 (M4-A13): guarda anti-doble-carga (el Reintentar
    // podía apilar dos listados) y generación por cliente.
    if (_cargando && _fotos.isNotEmpty) return;
    final id = widget.clienteId;
    final gen = ++_cargaGen;
    setState(() {
      _cargando = true;
      _error = false;
      _errorSesion = false;
    });
    try {
      // 1.39 (G4): si la ficha precargó el listado al
      // abrirse, se consume ESE vuelo en vez de llamar
      // otra vez (los cargadores inyectados de tests
      // mandan sobre la precarga).
      final Future<List<Map<String, dynamic>>> futuroLista;
      if (widget.cargarFotos != null) {
        futuroLista = widget.cargarFotos!();
      } else {
        futuroLista =
            PrecargaFotosProgreso.tomar(id) ?? _cargarReal();
      }
      final fotos = await futuroLista;
      if (!mounted || gen != _cargaGen || widget.clienteId != id) {
        return;
      }
      // 1.39 (G4, fijación nº 3): SOLO con la lista cargada
      // con éxito, la caché en disco purga la partición de
      // ESTE cliente (los fotoId que ya no están). Un fallo
      // de lista no purga nada, y ninguna otra partición se
      // toca. En segundo plano: la sección no espera al disco.
      unawaited(FotosProgresoCache.instance.purgarSegunLista(
        id,
        fotos.map((f) => f['id']?.toString() ?? ''),
      ));
      setState(() {
        _fotos = fotos;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted || gen != _cargaGen || widget.clienteId != id) {
        return;
      }
      setState(() {
        _cargando = false;
        _error = true;
        _errorSesion = e is _ErrorSesionFotos;
      });
    }
  }

  void _guardarEnCache(String fotoId, Uint8List bytes) {
    final viejo = _bytesCache.remove(fotoId);
    if (viejo != null) _bytesCacheTotal -= viejo.length;
    _bytesCache[fotoId] = bytes;
    _bytesCacheTotal += bytes.length;
    while ((_bytesCacheTotal > _maxBytesCache ||
            _bytesCache.length > _maxFotosCache) &&
        _bytesCache.isNotEmpty) {
      final primera = _bytesCache.keys.first;
      _bytesCacheTotal -= _bytesCache.remove(primera)!.length;
    }
  }

  Future<void> _adquirirDescarga() async {
    if (_descargasActivas < _maxDescargas) {
      _descargasActivas++;
      return;
    }
    final c = Completer<void>();
    _esperaDescarga.add(c);
    await c.future;
    _descargasActivas++;
  }

  void _liberarDescarga() {
    _descargasActivas--;
    if (_esperaDescarga.isNotEmpty) {
      _esperaDescarga.removeAt(0).complete();
    }
  }

  Future<Uint8List?> _descargarConLimite(String fotoId) async {
    // 1.39 (G4): segundo nivel en DISCO, antes de la red y
    // sin consumir hueco del semáforo. La generación de la
    // partición se captura AQUÍ, a la salida: si una purga
    // (por lista o de logout) la sube mientras la descarga
    // viaja, los bytes pintan esta vez pero NO aterrizan
    // en disco ni quedan en la RAM de la sección.
    // 1.39 (Yunque Y-04): el CLIENTE también se captura a
    // la salida. didUpdateWidget limpia los futuros en
    // curso pero no los cancela: al completar, comparar y
    // escribir contra el widget.clienteId VIGENTE dejaba
    // los bytes de A en la partición de B si las dos
    // generaciones coincidían numéricamente (ambas 0 en
    // una sesión fresca). La RAM de la sección solo se
    // toca si la sección sigue siendo la del cliente de
    // salida.
    final clienteSalida = widget.clienteId;
    final cacheDisco = FotosProgresoCache.instance;
    final genSalida = cacheDisco.capturarGeneracion(clienteSalida);
    final deDisco = await cacheDisco.leer(clienteSalida, fotoId);
    if (deDisco != null) {
      if (_dispuesto) return null;
      _falloEnMs.remove(fotoId);
      _futuroFallo.remove(fotoId);
      if (widget.clienteId == clienteSalida) {
        _guardarEnCache(fotoId, deDisco);
      }
      return deDisco;
    }
    await _adquirirDescarga();
    try {
      if (_dispuesto) return null;
      final bytes =
          await (widget.descargarFoto ?? _descargarReal)(fotoId);
      if (_dispuesto) return null;
      if (bytes == null) {
        _falloEnMs[fotoId] = _reloj.elapsedMilliseconds;
      } else {
        _falloEnMs.remove(fotoId);
        _futuroFallo.remove(fotoId);
        if (cacheDisco.generacionDe(clienteSalida) ==
            genSalida) {
          if (widget.clienteId == clienteSalida) {
            _guardarEnCache(fotoId, bytes);
          }
          unawaited(cacheDisco.guardarSiVigente(
              clienteSalida, fotoId, bytes, genSalida));
        }
        // 1.36 FICHA (136-208): ya NO se resuelve la
        // proporción por foto: cada resolución hacía
        // setState de toda la sección y las alturas
        // cambiaban bajo el dedo. Las celdas son de
        // proporción fija y estable (ver _celdaFoto).
      }
      return bytes;
    } catch (e) {
      _falloEnMs[fotoId] = _reloj.elapsedMilliseconds;
      // 1.36 H-C1 (136-541): la sesión vencida en una
      // descarga individual se AVISA (una vez), no se
      // degrada en silencio a miniatura rota.
      if (e is _ErrorSesionFotos && mounted && !_avisoSesionDado) {
        _avisoSesionDado = true;
        mostrarSnack(context,
            'La sesión venció. Vuelve a entrar para ver las fotos.',
            significado: SignificadoChip.error);
      }
      return null;
    } finally {
      _liberarDescarga();
    }
  }

  /// Miniatura de [fotoId]: bytes cacheados, descarga en
  /// vuelo compartida o caché negativa con pausa. Con
  /// [forzar] (toque explícito) la pausa se ignora: H-08.
  Future<Uint8List?> _miniatura(String fotoId, {bool forzar = false}) {
    final cacheados = _bytesCache[fotoId];
    if (cacheados != null) {
      // Tocar la entrada la mueve al final (LRU).
      _bytesCache.remove(fotoId);
      _bytesCache[fotoId] = cacheados;
      return Future.value(cacheados);
    }
    final enVuelo = _enVuelo[fotoId];
    if (enVuelo != null) return enVuelo;
    if (!forzar) {
      final fallo = _falloEnMs[fotoId];
      if (fallo != null &&
          _reloj.elapsedMilliseconds - fallo < _pausaFalloMs) {
        // Futuro completado ESTABLE: la celda pinta la
        // marca de rota sin re-disparar la descarga.
        return _futuroFallo.putIfAbsent(
            fotoId, () => Future<Uint8List?>.value(null));
      }
    } else {
      _falloEnMs.remove(fotoId);
      _futuroFallo.remove(fotoId);
    }
    final futuro = _descargarConLimite(fotoId);
    _enVuelo[fotoId] = futuro;
    futuro.whenComplete(() {
      if (identical(_enVuelo[fotoId], futuro)) {
        _enVuelo.remove(fotoId);
      }
    });
    return futuro;
  }

  /// 1.28 (M4-C5): el visor es una GALERÍA — se abre en
  /// la foto tocada y se hojea con PageView, sin cerrar
  /// y reabrir por foto. Devuelve el id a eliminar (la
  /// confirmación vive dentro; el borrado lo ejecuta la
  /// sección tras cerrarse el visor, como manda H-06).
  Future<void> _verGrande(int indice) async {
    if (indice < 0 || indice >= _fotos.length) return;
    final fotoId = _fotos[indice]['id']?.toString() ?? '';
    // O-01 (delta 1.27): si esta foto ya se está eliminando,
    // ni siquiera abrir el visor — blinda también una futura
    // entrada directa que no pase por el onTap de la rejilla.
    if (_eliminandoIds.contains(fotoId)) return;
    // 1.28 (M4-A13/C-R1M4-H4): la guarda O-01 solo miraba
    // «eliminando» — dos toques abrían DOS visores de la
    // misma foto. El visor en curso se recuerda.
    if (_viendoId == fotoId) return;
    _viendoId = fotoId;
    try {
      final aBorrar = await showDialog<String>(
        context: context,
        builder: (ctx) => _VisorFotosNube(
          fotos: _fotos,
          indiceInicial: indice,
          descargar: (id) => _miniatura(id, forzar: true),
        ),
      );
      if (aBorrar == null || !mounted) return;
      await _eliminarFotoModeracion(aBorrar);
    } finally {
      _viendoId = null;
    }
  }

  /// H-06 (Argón 1.27): la celda queda marcada como
  /// «eliminando» ANTES del await (que puede tardar
  /// hasta el timeout): el grid la congela y un
  /// segundo toque no dispara otro admin_eliminar.
  /// Devuelve si el servidor borró la foto.
  Future<bool> _eliminarFotoModeracion(String fotoId) async {
    if (_eliminandoIds.contains(fotoId)) return false;
    // 1.50 (A6b-30): el cliente se captura a la salida, como
    // en _descargarConLimite: el de la foto manda al borrar.
    final clienteSalida = widget.clienteId;
    setState(() => _eliminandoIds.add(fotoId));
    bool ok;
    // 1.39 (Argón M2-12): si ESTA eliminación ya avisó, se
    // recuerda aquí — no en _avisoSesionDado, que es la
    // bandera de las MINIATURAS: un fallo de borrado con
    // la bandera ya dada por una miniatura se quedaba SIN
    // ningún aviso.
    var avisoDadoAqui = false;
    // S03-203: el borrado real distingue lo incierto.
    var incierto = false;
    try {
      if (widget.eliminarFoto != null) {
        ok = await widget.eliminarFoto!(fotoId);
      } else {
        final r = await _eliminarRealDetallado(fotoId);
        ok = r.ok;
        incierto = r.incierto;
      }
    } on _ErrorSesionFotos {
      // 1.36 H-C1 (136-541): sesión vencida al eliminar:
      // se dice como tal, no como «no se eliminó».
      ok = false;
      avisoDadoAqui = true;
      _avisoSesionDado = true;
      if (mounted) {
        mostrarSnack(context,
            'La sesión venció. Vuelve a entrar e inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } catch (_) {
      // 1.36 H-C1 (136-542): ninguna excepción del loader
      // escapa sin aviso: ok=false y el aviso de abajo.
      ok = false;
    } finally {
      _eliminandoIds.remove(fotoId);
      if (mounted) setState(() {});
    }
    // 1.50 (A6b-30): el borrado local corre AUNQUE la sección
    // ya no esté montada (antes el return por !mounted lo
    // saltaba y la foto borrada quedaba en disco).
    if (ok) {
      _borrarFotoLocal(fotoId, clienteId: clienteSalida);
    }
    if (!mounted) return ok;
    if (!ok && !avisoDadoAqui) {
      mostrarSnack(
          context,
          // S03-203: sin confirmación no se afirma que
          // el servidor NO la eliminó.
          incierto
              ? 'No se pudo confirmar el borrado: puede que '
                  'la foto ya no esté en la nube. Actualiza '
                  'la lista antes de reintentar.'
              : 'El servidor no eliminó la foto. Inténtalo de nuevo.',
          significado: SignificadoChip.error);
    }
    return ok;
  }

  /// Retira la foto de la vista y de todas las cachés
  /// (bytes, proporción, fallos y selección).
  void _borrarFotoLocal(String fotoId, {int? clienteId}) {
    // 1.39 (G4): también fuera de la caché en disco — la
    // moderación la borró del servidor y no puede seguir
    // sirviéndose desde el teléfono.
    // 1.50 (A6b-30): el borrado de disco usa el cliente DE LA
    // FOTO (capturado a la salida de la moderación), no el
    // widget.clienteId vivo tras la RPC.
    unawaited(FotosProgresoCache.instance
        .borrarFoto(clienteId ?? widget.clienteId, fotoId));
    // 1.50 (A6b-30): el setState solo si la sección vive; el
    // borrado de disco de arriba corre siempre.
    if (!mounted) return;
    setState(() {
      _fotos = [
        for (final f in _fotos)
          if (f['id']?.toString() != fotoId) f,
      ];
      final quitados = _bytesCache.remove(fotoId);
      if (quitados != null) _bytesCacheTotal -= quitados.length;
      _falloEnMs.remove(fotoId);
      _futuroFallo.remove(fotoId);
      _seleccion.remove(fotoId);
    });
  }

  // ── 1.28 (M4-B6): moderación por tandas ─────────────

  void _alternarSeleccion(String fotoId, bool entra) {
    setState(() {
      if (entra) {
        _seleccion.add(fotoId);
      } else {
        _seleccion.remove(fotoId);
      }
    });
  }

  String get _rangoSeleccion {
    // 20×20 T3 · S03-201: el rango se construye SOLO con
    // fechas que parsean, ordenadas por instante — antes
    // se ordenaban los textos crudos ('' o formatos
    // mezclados) y la frase podía salir vacía,
    // desordenada o sugerir que se borraba todo lo
    // comprendido entre dos fechas que no lo eran.
    final fechas = <DateTime>[];
    for (final f in _fotos) {
      if (_seleccion.contains(f['id']?.toString())) {
        final p = parseFecha(f['fecha']?.toString());
        if (p != null) fechas.add(p);
      }
    }
    if (fechas.isEmpty) return '';
    fechas.sort();
    final primera = fmtFecha(fechas.first.toIso8601String());
    final ultima = fmtFecha(fechas.last.toIso8601String());
    return primera == ultima ? primera : 'del $primera al $ultima';
  }

  /// UNA confirmación para toda la tanda (con el conteo
  /// y el rango de fechas) y borrado secuencial con el
  /// mismo candado H-06 por foto; el resultado se resume
  /// en un solo aviso.
  // 1.50 (A6b-28): guarda del borrado EN LOTE (las bajas
  // individuales ya tenían _eliminandoIds): sin ella, un
  // segundo toque abría otra confirmación y otro bucle de
  // borrado en paralelo con falsos errores parciales.
  bool _eliminandoSeleccion = false;

  Future<void> _eliminarSeleccion() async {
    if (_eliminandoSeleccion) return;
    _eliminandoSeleccion = true;
    try {
      await _eliminarSeleccionFlujo();
    } finally {
      _eliminandoSeleccion = false;
    }
  }

  Future<void> _eliminarSeleccionFlujo() async {
    final ids = [
      for (final f in _fotos)
        if (_seleccion.contains(f['id']?.toString()))
          f['id']?.toString() ?? '',
    ]..removeWhere((id) => id.isEmpty);
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c2) => AlertDialog(
        title: Text('¿Eliminar ${ids.length} '
            '${ids.length == 1 ? 'foto' : 'fotos'}?'),
        content: Text(
            // S03-201: sin fechas legibles, la frase del
            // rango no se pinta (no se sugiere un rango
            // inventado).
            '${_rangoSeleccion.isEmpty ? '' : 'Fotos $_rangoSeleccion. '}'
            'Se borran de la nube y el cliente dejará de '
            'verlas en su app. No se puede deshacer.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c2).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(c2).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 20×20 T3 · S03-204: el lote enseña su progreso
    // («Eliminando N de M») y se puede DETENER — antes
    // era secuencial a ciegas, hasta 12 s por foto, sin
    // salida.
    var borradas = 0;
    var hechas = 0;
    var detenido = false;
    final progreso = ValueNotifier<int>(0);
    final dialogoProgreso = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c3) => AlertDialog(
        title: const Text('Eliminando fotos'),
        content: ValueListenableBuilder<int>(
          valueListenable: progreso,
          builder: (_, v, __) =>
              Text('Eliminando $v de ${ids.length}…'),
        ),
        actions: [
          TextButton(
            onPressed: () => detenido = true,
            child: const Text('Detener'),
          ),
        ],
      ),
    );
    for (final id in ids) {
      if (detenido || !mounted) break;
      if (await _eliminarFotoModeracion(id)) borradas++;
      hechas++;
      progreso.value = hechas;
    }
    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    await dialogoProgreso;
    progreso.dispose();
    if (!mounted) return;
    // 20×20 T3 · S03-202: tras un fallo parcial la
    // selección CONSERVA las que fallaron (las borradas
    // ya salieron de _fotos y de la selección por
    // _borrarFotoLocal): reintentar no exige volver a
    // marcarlas una a una. Solo el éxito total limpia.
    if (borradas == ids.length) {
      setState(() => _seleccion.clear());
    }
    mostrarSnack(
      context,
      detenido && hechas < ids.length
          ? 'Detenido: se eliminaron $borradas de ${ids.length}. '
              'Las que quedan siguen seleccionadas.'
          : borradas == ids.length
              ? '${ids.length} ${ids.length == 1 ? 'foto eliminada' : 'fotos eliminadas'} de la nube'
              : 'Se eliminaron $borradas de ${ids.length}; las que '
                  'fallaron siguen seleccionadas para reintentar.',
      significado: borradas == ids.length
          ? SignificadoChip.exito
          : SignificadoChip.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Tarjeta(
        child: FilaVerificandoFicha(
          texto: 'Verificando sus fotos en la nube…',
          expandido: false,
          separacion: 10,
        ),
      );
    }
    if (_error) {
      return Tarjeta(
        child: Row(
          children: [
            Expanded(
              // 1.28 (M4-A13/C-R1M4-H6): sesión vencida no es
              // «sin conexión» — el aviso dice la causa.
              child: Text(_errorSesion
                  ? 'Sesión vencida: vuelve a entrar para ver '
                      'sus fotos en la nube.'
                  // 1.36 H-B1 (136-319): el resto de fallos
                  // no se atribuye a la conexión.
                  : 'No se pudieron verificar sus fotos en '
                      'la nube.'),
            ),
            TextButton(onPressed: _cargar, child: const Text('Reintentar')),
          ],
        ),
      );
    }
    // Sin fotos en la nube, la sección no ocupa espacio
    // (patrón de la foto personal).
    if (_fotos.isEmpty) return const SizedBox.shrink();
    // 1.28 (M4-C5): la rejilla pasa a GALERÍA — fotos
    // agrupadas por mes con su cabecera, cada celda con
    // la proporción real de su foto. M4-B6: pulsación
    // larga = selección para moderar por tandas.
    final enSeleccion = _seleccion.isNotEmpty;
    final grupos = _gruposFotosMemo();
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Fotos de progreso (nube)',
              style: AppTexto.titulo),
          const SizedBox(height: 4),
          const Text(
            'Las que el cliente decidió guardar en la nube. '
            'Solo tú puedes verlas.',
            // 136-545: texto por token de la casa.
            style: AppTexto.secundario,
          ),
          if (!enSeleccion) ...[
            const SizedBox(height: 4),
            // 136-546: la vía de selección se descubre sin
            // probar: pista visible bajo el subtítulo.
            const Text(
              'Mantén pulsada una foto para seleccionar varias.',
              style: AppTexto.secundario,
            ),
          ],
          // F3B-06 (1.48): la barra de selección ya no va
          // AQUÍ arriba (apretaba la cabecera de la
          // sección): vive al PIE de la sección, tras la
          // rejilla — ver BarraSeleccionFotos abajo.
          for (final g in grupos) ...[
            const SizedBox(height: 14),
            Text(g.titulo, style: AppTexto.subtitulo),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (ctx, cons) {
                final ancho = (cons.maxWidth - 16) / 3;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final f in g.fotos)
                      SizedBox(
                        width: ancho,
                        child: _celdaFoto(f),
                      ),
                  ],
                );
              },
            ),
          ],
          // F3B-06 (1.48): en modo selección, la barra va
          // al pie de la sección (lo más cerca del pulgar
          // que la sección embebida permite), con el
          // contador centrado y «Eliminar» con palabra.
          if (enSeleccion) ...[
            const SizedBox(height: 14),
            BarraSeleccionFotos(
              cantidad: _seleccion.length,
              textoEliminar: 'Eliminar de la nube',
              alEliminar: _eliminarSeleccion,
              alCancelar: () => setState(() => _seleccion.clear()),
            ),
          ],
        ],
      ),
    );
  }

  /// Una celda de la galería: imagen con la proporción
  /// real de la foto (o la de por defecto mientras no se
  /// conoce), fecha debajo y, según el modo, toque para
  /// abrir el visor o para (des)seleccionar; la pulsación
  /// larga entra en el modo selección (M4-B6).
  Widget _celdaFoto(Map<String, dynamic> f) {
    final fotoId = f['id']?.toString() ?? '';
    // H-06: celda congelada mientras su eliminación está
    // en vuelo.
    final eliminando = _eliminandoIds.contains(fotoId);
    final seleccionada = _seleccion.contains(fotoId);
    final enSeleccion = _seleccion.isNotEmpty;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: eliminando
          ? null
          : () {
              if (enSeleccion) {
                _alternarSeleccion(fotoId, !seleccionada);
              } else {
                _verGrande(_fotos.indexOf(f));
              }
            },
      onLongPress: eliminando
          ? null
          : () => _alternarSeleccion(fotoId, true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            // 136-208: proporción ÚNICA y estable de la
            // rejilla (1:1): ninguna foto recoloca la
            // galería al llegar.
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              // 136-547: Hero por fotoId entre rejilla y visor.
              child: Hero(
                tag: 'foto-nube-$fotoId',
                child: Stack(
                fit: StackFit.expand,
                children: [
                  _imagenCelda(fotoId),
                  if (seleccionada)
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: AppColores.naranja, width: 3),
                        borderRadius: BorderRadius.circular(10),
                        color:
                            AppColores.naranja.withValues(alpha: 0.15),
                      ),
                      alignment: Alignment.topRight,
                      padding: const EdgeInsets.all(4),
                      child: const Icon(Icons.check_circle_rounded,
                          color: AppColores.naranja, size: 20),
                    ),
                  if (eliminando)
                    Container(
                      color: Colors.black38,
                      child: const Center(
                        child:
                            CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            fmtFecha(f['fecha']?.toString() ?? ''),
            // 136-545: fecha por token de la casa.
            style: AppTexto.metadato
                .copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  /// La imagen de una celda: bytes cacheados directos o
  /// el futuro de la descarga (M4-A13, sin cambios).
  Widget _imagenCelda(String fotoId) {
    // 1.28 (M4-A13): con los bytes ya en caché (p. ej. los
    // bajó el visor), la celda pinta directo; si no, el
    // futuro de la descarga. La decodificación va acotada
    // al ancho real de la celda.
    if (_bytesCache[fotoId] != null) {
      return LayoutBuilder(
        builder: (ctx, cons) => Image.memory(
          _bytesCache[fotoId]!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          cacheWidth:
              (cons.maxWidth * MediaQuery.devicePixelRatioOf(ctx))
                  .round(),
          errorBuilder: (_, __, ___) => Container(
            color: AppColores.superficieHundida(ctx),
            child: const Center(
              child: Icon(IconosCasa.imagenRota),
            ),
          ),
        ),
      );
    }
    return FutureBuilder<Uint8List?>(
      future: _miniatura(fotoId),
      builder: (ctx, snap) {
        final bytes = snap.data;
        if (bytes == null) {
          return Container(
            color: AppColores.superficieHundida(ctx),
            child: Center(
              child: snap.connectionState == ConnectionState.waiting
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : const Icon(IconosCasa.imagenRota),
            ),
          );
        }
        return LayoutBuilder(
          builder: (ctx2, cons) => Image.memory(
            bytes,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: (cons.maxWidth *
                    MediaQuery.devicePixelRatioOf(ctx2))
                .round(),
            errorBuilder: (_, __, ___) => Container(
              color: AppColores.superficieHundida(ctx),
              child: const Center(
                child: Icon(IconosCasa.imagenRota),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// F3B-06 (1.48, PURO): ¿esta foto está pendiente de
/// sincronizar? La frase de sync solo se dice en el VISOR
/// y solo para ESE archivo (fuera insignias por
/// miniatura): la foto de la nube llega del servidor, así
/// que solo se afirma pendiente si el propio registro lo
/// trae marcado.
bool fotoNubePendienteSync(Map<String, dynamic> f) =>
    f['pendiente_sync'] == true ||
    f['pendiente'] == true ||
    '${f['estado_sync'] ?? ''}' == 'pendiente';

/// F3B-06 (1.48): la barra del modo selección de fotos —
/// contador CENTRADO, «Cancelar» a un lado y «Eliminar»
/// como acción con palabra (nunca un icono solo) al otro.
/// Vive al pie de la sección, en zona de pulgar.
class BarraSeleccionFotos extends StatelessWidget {
  final int cantidad;
  final String textoEliminar;
  final VoidCallback alEliminar;
  final VoidCallback alCancelar;

  const BarraSeleccionFotos({
    super.key,
    required this.cantidad,
    required this.textoEliminar,
    required this.alEliminar,
    required this.alCancelar,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColores.naranja.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadio.sm),
      ),
      // El contador va centrado sobre la barra ENTERA
      // (Stack), no en el hueco entre botones de ancho
      // distinto.
      child: Stack(
        alignment: Alignment.center,
        children: [
          Row(
            children: [
              TextButton(
                onPressed: alCancelar,
                child: const Text('Cancelar'),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: alEliminar,
                icon: const Icon(IconosCasa.eliminar,
                    size: 18, color: AppColores.error),
                label: Text(textoEliminar,
                    style: const TextStyle(color: AppColores.error)),
              ),
            ],
          ),
          Text(
            '$cantidad seleccionada${cantidad == 1 ? '' : 's'}',
            textAlign: TextAlign.center,
            style: AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// 1.28 (M4-C5): el visor como galería hojeable — se abre
/// en la foto tocada y se pasa de una a otra con el dedo
/// (PageView); cada página descarga con el mismo
/// cargador de la sección (toque explícito: reintenta al
/// momento, H-08). «Eliminar de la nube» actúa sobre la
/// foto EN PANTALLA: confirma y CIERRA el visor
/// devolviendo su id; el borrado lo ejecuta la sección
/// (H-06: la celda se congela fuera, con el visor ya
/// cerrado).
class _VisorFotosNube extends StatefulWidget {
  final List<Map<String, dynamic>> fotos;
  final int indiceInicial;
  final Future<Uint8List?> Function(String fotoId) descargar;

  const _VisorFotosNube({
    required this.fotos,
    required this.indiceInicial,
    required this.descargar,
  });

  @override
  State<_VisorFotosNube> createState() => _VisorFotosNubeState();
}

class _VisorFotosNubeState extends State<_VisorFotosNube> {
  late final PageController _paginas;
  late int _indice;
  // 1.36 H-B2 (136-543): el Future de cada foto se memoiza
  // por fotoId (antes build pedía widget.descargar(id) en
  // línea: cada rebuild relanzaba la descarga y el visor no
  // respetaba la pausa de fallo de la rejilla, que sí pasa
  // por el cargador con memoria de la sección).
  final Map<String, Future<Uint8List?>> _futuros = {};

  // 1.50 (A6b-06): ventana de futuros del visor — al hojear
  // se expulsan los futuros fuera de ±2 páginas del índice:
  // antes _futuros retenía los bytes de CADA foto hojeada
  // sin límite, sorteando el tope de 24 MB de la rejilla.
  void _podarFuturos() {
    final conservar = <String>{};
    for (var i = _indice - 2; i <= _indice + 2; i++) {
      if (i >= 0 && i < widget.fotos.length) {
        conservar.add(widget.fotos[i]['id']?.toString() ?? '');
      }
    }
    _futuros.removeWhere((id, _) => !conservar.contains(id));
  }
  // La confirmación de eliminar DENTRO del visor no
  // tenía guarda: doble toque, dos confirmaciones
  // apiladas (M4-A13/C-R2M4-H1).
  bool _confirmando = false;

  @override
  void initState() {
    super.initState();
    _indice = widget.indiceInicial;
    _paginas = PageController(initialPage: widget.indiceInicial);
  }

  @override
  void dispose() {
    _paginas.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _foto => widget.fotos[_indice];

  Future<void> _pedirEliminar() async {
    if (_confirmando) return;
    // 1.36 H-C1 (136-548): el estado se PINTA (setState):
    // el botón de eliminar se deshabilita mientras la
    // confirmación está abierta.
    setState(() => _confirmando = true);
    try {
      final fotoId = _foto['id']?.toString() ?? '';
      final ok = await showDialog<bool>(
        context: context,
        builder: (c2) => AlertDialog(
          title: const Text('¿Eliminar esta foto?'),
          content: const Text(
              'Se borra de la nube y el cliente '
              'dejará de verla en su app. No se '
              'puede deshacer.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(c2).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              // 20×20 T3 · S03-215: «Eliminar» (destructivo
              // e irreversible) va en color de error, no en
              // el primario normal; «Cancelar» queda neutro.
              style: FilledButton.styleFrom(
                backgroundColor: AppColores.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(c2).pop(true),
              child: const Text('Eliminar'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) {
        Navigator.of(context).pop(fotoId);
      }
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // F3B-06 (1.48): el visor ya no lleva cabecera
          // arriba — la fecha y el contador van CENTRADOS
          // ABAJO y el cierre vive en la zona de pulgar
          // (abajo a la derecha, 48 dp), junto a Eliminar.
          Flexible(
            child: PageView.builder(
              controller: _paginas,
              itemCount: widget.fotos.length,
              onPageChanged: (i) => setState(() {
                _indice = i;
                // 1.50 (A6b-06): la ventana de futuros sigue
                // al índice.
                _podarFuturos();
              }),
              itemBuilder: (ctx, i) {
                final id = widget.fotos[i]['id']?.toString() ?? '';
                return FutureBuilder<Uint8List?>(
                  future: _futuros.putIfAbsent(
                      id, () => widget.descargar(id)),
                  builder: (ctx, snap) {
                    final bytes = snap.data;
                    if (bytes == null) {
                      return Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: snap.connectionState ==
                                  ConnectionState.waiting
                              ? const CircularProgressIndicator(
                                  strokeWidth: 2)
                              : const Icon(
                                  IconosCasa.imagenRota,
                                  size: 40),
                        ),
                      );
                    }
                    // Decodificación acotada al ancho
                    // pintado y marca visible si los bytes
                    // no decodifican (M4-A13).
                    return Hero(
                      tag: 'foto-nube-$id',
                      child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      cacheWidth: (MediaQuery.sizeOf(context).width *
                              MediaQuery.devicePixelRatioOf(context))
                          .round(),
                      errorBuilder: (_, __, ___) => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Icon(IconosCasa.imagenRota,
                            size: 40),
                      ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          // F3B-06 (1.48): el pie del visor — fecha y
          // contador centrados; la sync solo se dice
          // aquí, una vez, y solo si ESTA foto está
          // pendiente (fotoNubePendienteSync).
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Foto del '
                  '${fmtFecha(_foto['fecha']?.toString() ?? '')}',
                  textAlign: TextAlign.center,
                  style: AppTexto.subtitulo
                      .copyWith(fontWeight: FontWeight.w700),
                ),
                if (widget.fotos.length > 1) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${_indice + 1} de ${widget.fotos.length}',
                    textAlign: TextAlign.center,
                    style: AppTexto.secundario,
                  ),
                ],
                if (fotoNubePendienteSync(_foto)) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Pendiente de sincronizar',
                    textAlign: TextAlign.center,
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.alertaTexto(context)),
                  ),
                ],
                const SizedBox(height: 4),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed:
                          _confirmando ? null : _pedirEliminar,
                      icon: const Icon(IconosCasa.eliminar,
                          color: AppColores.error),
                      label: const Text('Eliminar de la nube',
                          style:
                              TextStyle(color: AppColores.error)),
                    ),
                    const Spacer(),
                    // El cierre: 48 dp en zona de pulgar.
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: IconButton(
                        tooltip: 'Cerrar',
                        icon: const Icon(IconosCasa.cerrar),
                        onPressed: () =>
                            Navigator.of(context).pop(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
