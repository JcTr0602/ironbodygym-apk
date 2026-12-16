// lib/actualizador_descarga.dart (Gestion)
// ACTUALIZADOR R4 (diseño §5.5): descargador por rangos
// en streaming hacia disco. Nunca carga la APK en
// memoria; el estado persistido (R3) manda y cada
// bloque solo cuenta tras escribirse con flush.
//
// Protocolo de reanudación (§5.5):
// 1. Se reconcilia el parcial con el estado (R3).
// 2. Sin URL viva, se renueva por release_id ANTES de
//    pedir bytes; el parcial no depende de la URL.
// 3. GET con Range: bytes=<descargados>-.
// 4. Se exige 206 y un Content-Range cuyo inicio sea
//    exactamente el offset y cuyo total sea size_bytes.
// 5. Un 200 a una petición con rango NO se anexa: se
//    trunca y se reinicia desde cero con esa respuesta.
// 6. Un 416 con descargados == tamaño = ya está entera
//    (a verificación); con otro offset, el parcial no
//    es válido para ese objeto: se descarta.
// 7. Si el ETag del objeto cambia, el parcial se
//    descarta: el objeto es inmutable por diseño.
// 8. Timeout de inactividad (sin bytes), no total: una
//    descarga lenta pero viva no se mata. El mismo
//    timeout cubre la espera de las cabeceras.
// 9. Error de red = pausa con el progreso persistido;
//    el reintento con retroceso lo gobierna el
//    controlador, con botón manual «Reanudar».
// 10. Con «solo Wi-Fi» activo, si la red deja de ser
//     Wi-Fi la descarga se pausa (no se queman datos).
//
// DELTA (1.3, corrección N-09): el motor se parametriza
// con [ObjetivoDescarga]: el MISMO protocolo de
// rangos/ETag/416/200/timeout sirve a `descarga.apk.part`
// (vía completa) y a `parche.bsdiff.part` (vía ligera)
// sin pisar los campos de estado del otro tramo. Lo que
// cambia por tramo es solo el adaptador: qué archivo,
// qué contador de bytes del estado, qué identidad se
// comprueba tras renovar, qué se descarta cuando el
// objeto cambia (la carpeta entera en la vía completa —
// su comportamiento de siempre —; SOLO el tramo parche
// en la ligera) y contra qué total se valida el espacio
// en el reinicio por 200.
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'actualizacion_app.dart';
import 'actualizador_transporte.dart';
import 'actualizador_estado.dart';

/// La espera de cabeceras perdió la carrera contra el
/// despertador de pausa/cancelación/aborto (H-19): no
/// es un error de red, es una orden que aterriza.
class _AterrizajeInmediato implements Exception {
  const _AterrizajeInmediato();
}

/// Clase de error de la descarga, en el vocabulario que
/// la UX traduce a lenguaje llano (§5.8).
enum ClaseErrorDescarga {
  sinConexion,
  urlCaducada,
  renovacionFallida,
  http,
  rangoInvalido,
  etagCambiado,
  timeoutInactividad,
  escritura,
  sinEspacio,

  /// 0.3.3 · M1.4 (P10): el flujo se cerró con CERO
  /// bytes nuevos desde el offset de la pasada (EOF
  /// limpio o error de flujo): no es una pausa — es un
  /// fallo visible con Reintentar, y su detalle trae el
  /// diagnóstico de cable sin la URL firmada. El
  /// teléfono real del 2026-12-03 murió así en las dos
  /// vías y se disfrazó de pausa.
  flujoVacio,
}

/// Por qué se detuvo una descarga sin completar.
/// 1.1 · P-37 (ADJ-YUNQUE-6): `corte` — el flujo se
/// cerró antes del total sin error declarado (EOF
/// limpio): no fue el usuario, y registrarlo como su
/// pausa mentía en la telemetría.
enum MotivoPausaDescarga { usuario, wifi, corte }

/// El resultado de una pasada del descargador.
class ResultadoDescarga {
  /// downloaded_bytes == size_bytes al terminar.
  final bool completa;
  final MotivoPausaDescarga? pausa;
  final ClaseErrorDescarga? error;

  /// Detalle técnico corto para el estado (nunca la URL:
  /// es una credencial temporal, §5.3).
  final String? detalle;

  /// Bytes en disco al terminar la pasada.
  final int descargados;

  /// La pasada se cortó porque el usuario CANCELÓ
  /// (corrección del actualizador, P5): el parcial
  /// queda a salvo y el estado vuelve a `ofrecida` —
  /// no es pausa (no hay «seguir» pendiente) ni error.
  final bool cancelada;

  const ResultadoDescarga({
    required this.descargados,
    this.completa = false,
    this.pausa,
    this.error,
    this.detalle,
    this.cancelada = false,
  });

  bool get pausada => pausa != null;
  bool get fallida => error != null;
}

/// DELTA (§2.8): el objetivo concreto de una pasada del
/// motor — un archivo, su tamaño total, su ETag y los
/// bytes con los que arranca. El motor no sabe si está
/// bajando el APK entero o el parche: eso lo decide el
/// adaptador de tramo que lo construye.
class ObjetivoDescarga {
  final File archivo;
  final int tamanoBytes;
  final String? etag;
  final int bytesActuales;

  const ObjetivoDescarga({
    required this.archivo,
    required this.tamanoBytes,
    required this.etag,
    required this.bytesActuales,
  });
}

/// Parsea un Content-Range «bytes <ini>-<fin>/<total>».
/// Devuelve null si no tiene esa forma exacta.
({int inicio, int total})? parsearContentRange(String? valor) {
  if (valor == null) return null;
  final m = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(valor.trim());
  if (m == null) return null;
  return (inicio: int.parse(m[1]!), total: int.parse(m[3]!));
}

/// El adaptador de UN tramo sobre el estado compartido:
/// cómo se leen/escriben SUS bytes, qué identidad se
/// exige tras una renovación, de dónde sale SU URL y
/// qué se descarta cuando su objeto cambia.
class _Tramo {
  final ObjetivoDescarga objetivo;

  /// Lee los bytes del tramo desde el estado.
  final int Function(EstadoDescarga) leerBytes;

  /// El estado con los bytes del tramo sustituidos.
  final EstadoDescarga Function(EstadoDescarga, int) conBytes;

  /// ¿El estado sigue describiendo a la oferta renovada
  /// (identidad del tramo: objeto/ETag o bloque parche)?
  final bool Function(EstadoDescarga, OfertaActualizacion) coincide;

  /// La URL viva del tramo dentro de una oferta.
  final String? Function(OfertaActualizacion) urlDe;

  /// ¿La URL del tramo sigue viva a ese instante?
  final bool Function(OfertaActualizacion, DateTime) urlVivaDe;

  /// Descarta lo que el tramo invalida (vía completa: la
  /// carpeta; vía parche: solo el tramo).
  final Future<void> Function() alDescartar;

  /// Contra qué total se valida el espacio libre en un
  /// reinicio por HTTP 200 (vía completa: el total del
  /// APK, P-37; vía parche: total del parche + APK
  /// destino + margen, §2.5).
  final int bytesRequeridosReinicio200;

  /// Al completarse el tramo, ¿se persiste la fase
  /// `verificando`? La vía completa sí (su cadena sigue
  /// en el verificador); el tramo parche no: su siguiente
  /// fase la decide el controlador tras comprobar la
  /// huella del parche (`parcheListo`).
  final bool persisteVerificandoAlCompletar;

  /// F1F-10: ¿es el tramo del parche? Sus descartes
  /// persisten el tramo a cero en el mismo acto.
  final bool esParche;

  const _Tramo({
    required this.objetivo,
    required this.leerBytes,
    required this.conBytes,
    required this.coincide,
    required this.urlDe,
    required this.urlVivaDe,
    required this.alDescartar,
    required this.bytesRequeridosReinicio200,
    required this.persisteVerificandoAlCompletar,
    this.esParche = false,
  });
}

class DescargadorActualizacion {
  DescargadorActualizacion({
    http.Client? cliente,
    Future<http.Client> Function(String url)? crearCliente,
    this.timeoutInactividad = const Duration(seconds: 45),
    this.intervaloVolcado = const Duration(milliseconds: 500),
    this.sondaWifi,
    this.sondaEspacioLibreBytes,
    this.ultimaConexion,
    DateTime Function()? ahora,
  })  : _clienteInyectado = cliente,
        _crearCliente = crearCliente,
        _ahora = ahora ?? DateTime.now {
    // Una de las dos costuras: el cliente fijo de
    // siempre (tests con MockClient y el doble del
    // controlador) o la fábrica por pasada de la 0.3.3
    // (T1). Sin ninguna, el motor no puede pedir un
    // solo byte.
    assert(cliente != null || crearCliente != null,
        'DescargadorActualizacion necesita cliente o crearCliente');
  }

  /// El cliente inyectado (tests): se usa tal cual y NO
  /// se cierra jamás — no es propiedad del motor.
  final http.Client? _clienteInyectado;

  /// 0.3.3 · T1: la fábrica de clientes por pasada. Si
  /// manda, cada pasada crea su cliente con la URL del
  /// tramo y lo cierra al terminarla (en el finally del
  /// candado): ningún socket zombi sobrevive a un
  /// timeout ni a un Cancelar.
  final Future<http.Client> Function(String url)? _crearCliente;

  /// El cliente de la pasada en curso creado por la
  /// fábrica (null fuera de pasada o con cliente
  /// inyectado): pedirPausa/pedirCancelacion/abortar lo
  /// cierran para que el flujo muera en el acto (T1.3),
  /// como segunda red del gancho H-19.
  http.Client? _clienteEnCurso;

  /// El cliente con el que se pide en esta pasada.
  http.Client get _clienteActivo => _clienteEnCurso ?? _clienteInyectado!;

  /// 0.3.3 · M1.4: el holder de la fábrica de transporte
  /// con la familia de la última conexión ganadora: el
  /// diagnóstico de cable de un `flujoVacio` la lee de
  /// aquí (package:http no expone la conexión).
  final UltimaConexionTransporte? ultimaConexion;

  /// 0.3.5 · P0-5 (F4): la etapa en curso de la pasada
  /// — `apertura`, `sonda_proxy`, `cabeceras`,
  /// `cuerpo`, `persistiendo` —: el vigilante del
  /// controlador (F1) la nombra en el detalle del zombi
  /// y la pantalla puede decir dónde está la pasada en
  /// vez de un «Conectando…» genérico.
  String _etapaActual = 'apertura';

  String get etapaActual => _etapaActual;

  /// Sin bytes durante este tiempo = conexión colgada
  /// (red hostil: timeout COLGADO, no «sin conexión»).
  final Duration timeoutInactividad;

  /// Corrección del actualizador (P2): el estado se
  /// vuelca a disco también por TIEMPO, no solo al
  /// acumular 1 MB — un tramo pequeño (el parche) deja
  /// de ser invisible para el sondeo de la pantalla.
  final Duration intervaloVolcado;

  /// Sonda de red: true = Wi-Fi, false = otra red,
  /// null = no se sabe (no se bloquea por ignorancia).
  final Future<bool?> Function()? sondaWifi;

  /// 1.1 · P-37: sonda de espacio libre (bytes) de la
  /// carpeta del almacén; null = no se sabe (no se
  /// bloquea por ignorancia, como la puerta del
  /// controlador). Solo se consulta en el reinicio por
  /// HTTP 200, donde la pasada va a escribir el objetivo
  /// ENTERO y la puerta inicial solo validó el tramo
  /// que faltaba.
  final Future<int?> Function(String rutaCarpeta)?
      sondaEspacioLibreBytes;

  final DateTime Function() _ahora;

  bool _pausaPedida = false;
  bool _cancelacionPedida = false;
  bool _enCurso = false;

  /// 1.44 (H-19, Paso 0): el despertador de la espera de
  /// cabeceras y la cola del cuerpo de la pasada en
  /// curso. Pausar, cancelar y abortar ATERRIZAN EN EL
  /// ACTO también con la red muda: hasta la 1.43 la
  /// cancelación se honraba entre bloques y, con la red
  /// muda antes de responder, tardaba hasta el timeout
  /// de inactividad (45 s) en notarse — el «Cancelar
  /// muerto» del fallo de campo. Porte del mecanismo
  /// del motor de referencia (GymCuba 0.3.5), adaptado:
  /// allí se cierra el cliente por pasada; aquí el
  /// cliente es del controlador y lo que se cierra es
  /// la cola del cuerpo y la carrera de cabeceras.
  Completer<void>? _despertarCabeceras;
  StreamController<List<int>>? _colaCuerpo;
  bool _abortada = false;

  void _aterrizarAhora() {
    final d = _despertarCabeceras;
    if (d != null && !d.isCompleted) d.complete();
    final cola = _colaCuerpo;
    if (cola != null && !cola.isClosed) cola.close();
  }

  /// Envuelve el cuerpo de la respuesta: la cola es el
  /// gancho por el que [_aterrizarAhora] corta la
  /// espera sin leer un byte más (con pausa/reanudación
  /// encadenadas, la presión trasera se conserva).
  Stream<List<int>> _cuerpoConGancho(Stream<List<int>> fuente) {
    late StreamSubscription<List<int>> sub;
    late StreamController<List<int>> cola;
    cola = StreamController<List<int>>(
      onListen: () {
        sub = fuente.listen(cola.add,
            onError: cola.addError, onDone: cola.close);
        _colaCuerpo = cola;
      },
      onPause: () => sub.pause(),
      onResume: () => sub.resume(),
      onCancel: () async {
        if (identical(_colaCuerpo, cola)) _colaCuerpo = null;
        await sub.cancel();
      },
    );
    return cola.stream;
  }

  /// Descarta una respuesta SIN leer su cuerpo. Hasta
  /// la 1.43 era un `drain()` sin cota: un cuerpo que
  /// nunca manda EOF colgaba la pasada para siempre,
  /// fuera del alcance de los timeouts, y un 200 de
  /// 107 MB rechazado por ETag se bajaba ENTERO para
  /// tirarlo. Cancelar la suscripción mata la lectura
  /// en el acto (porte de GymCuba 0.3.5 · P0-3).
  static Future<void> _descartarCuerpo(
      http.StreamedResponse respuesta) async {
    try {
      await respuesta.stream.listen((_) {}).cancel();
    } catch (_) {}
  }

  /// Pide la pausa de la pasada en curso: el bucle la
  /// honra entre bloques, con el progreso ya persistido,
  /// y la espera en curso aterriza en el acto.
  void pedirPausa() {
    _pausaPedida = true;
    _clienteEnCurso?.close();
    _aterrizarAhora();
  }

  /// Pide la cancelación de la pasada en curso (P5):
  /// el bucle la honra entre bloques y el estado vuelve
  /// a `ofrecida` con el parcial a salvo.
  void pedirCancelacion() {
    _cancelacionPedida = true;
    _clienteEnCurso?.close();
    _aterrizarAhora();
  }

  /// 1.44 (H-19): aborta la pasada por orden del
  /// vigilante del controlador (sin avance persistido
  /// en 75 s = pasada zombi). La pasada muere en el
  /// acto y su desenlace lo persiste ella misma como
  /// timeoutInactividad con detalle `zombi_*`.
  void abortarPasada() {
    _abortada = true;
    _clienteEnCurso?.close();
    _aterrizarAhora();
  }

  bool get enCurso => _enCurso;

  /// Una pasada de descarga (o reanudación) de la
  /// release de [oferta] sobre su [almacen], por la vía
  /// COMPLETA. [estado] es el estado persistido vigente;
  /// [renovarUrl] devuelve la oferta con una URL fresca
  /// (misma release) o null si el servidor no la renueva.
  /// [alProgreso] se llama tras cada bloque persistido.
  Future<ResultadoDescarga> descargar({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    void Function(EstadoDescarga)? alProgreso,
  }) async {
    return _conCandado(
      almacen: almacen,
      estado: estado,
      oferta: oferta,
      renovarUrl: renovarUrl,
      alProgreso: alProgreso,
      reconciliar: almacen.reconciliar,
      leerBytesEntrada: (e) => e.downloadedBytes,
      construirTramo: (vigente) => _Tramo(
        objetivo: ObjetivoDescarga(
          archivo: almacen.parcial,
          tamanoBytes: vigente.sizeBytes,
          etag: vigente.objectEtag,
          bytesActuales: vigente.downloadedBytes,
        ),
        leerBytes: (e) => e.downloadedBytes,
        conBytes: (e, n) => e.copyWith(downloadedBytes: n),
        coincide: (e, o) => e.coincideCon(o),
        urlDe: (o) => o.urlDescarga,
        urlVivaDe: (o, ahora) => o.urlVivaEn(ahora),
        // El descarte de siempre de la vía completa: la
        // carpeta entera (su comportamiento no cambia).
        alDescartar: almacen.descartar,
        bytesRequeridosReinicio200: vigente.sizeBytes,
        persisteVerificandoAlCompletar: true,
      ),
    );
  }

  /// DELTA: una pasada de descarga del PARCHE de la
  /// oferta, sobre `parche.bsdiff.part`, con el mismo
  /// motor. [bytesDestinoScratch] es el tamaño del APK
  /// destino: el reinicio por 200 del tramo se valida
  /// contra (total del parche + APK destino + margen),
  /// extendiendo la sonda de P-37 (§2.5).
  Future<ResultadoDescarga> descargarParche({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    required int bytesDestinoScratch,
    required int margenEspacioBytes,
    void Function(EstadoDescarga)? alProgreso,
  }) async {
    final parche = oferta.parche;
    if (parche == null) {
      return ResultadoDescarga(
          descargados: estado.parcheDownloadedBytes,
          error: ClaseErrorDescarga.rangoInvalido,
          detalle: 'sin_bloque_parche');
    }
    return _conCandado(
      almacen: almacen,
      estado: estado,
      oferta: oferta,
      renovarUrl: renovarUrl,
      alProgreso: alProgreso,
      reconciliar: almacen.reconciliarParche,
      leerBytesEntrada: (e) => e.parcheDownloadedBytes,
      construirTramo: (vigente) => _Tramo(
        objetivo: ObjetivoDescarga(
          archivo: almacen.parcheParcial,
          tamanoBytes: parche.tamanoBytes,
          etag: parche.etag,
          bytesActuales: vigente.parcheDownloadedBytes,
        ),
        leerBytes: (e) => e.parcheDownloadedBytes,
        conBytes: (e, n) => e.copyWith(parcheDownloadedBytes: n),
        coincide: (e, o) => e.coincideConParche(o),
        urlDe: (o) => o.parche?.urlDescarga,
        urlVivaDe: (o, ahora) => o.parche?.urlVivaEn(ahora) ?? false,
        // El descarte del tramo parche SOLO limpia el
        // tramo: el parcial de la completa sobrevive.
        alDescartar: almacen.limpiarTramoParche,
        esParche: true,
        bytesRequeridosReinicio200:
            parche.tamanoBytes + bytesDestinoScratch + margenEspacioBytes,
        persisteVerificandoAlCompletar: false,
      ),
    );
  }

  Future<ResultadoDescarga> _conCandado({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    required void Function(EstadoDescarga)? alProgreso,
    required Future<EstadoDescarga> Function(EstadoDescarga) reconciliar,
    required int Function(EstadoDescarga) leerBytesEntrada,
    required _Tramo Function(EstadoDescarga) construirTramo,
  }) async {
    if (_enCurso) {
      // Candado en memoria (§5.5): dos pasadas jamás
      // escriben a la vez — ni del mismo tramo ni de
      // tramos distintos sobre el mismo estado. La
      // reconciliación va DENTRO del candado por la
      // misma razón: reconciliar recorta el parcial a
      // lo persistido y corrompería la pasada en curso.
      return ResultadoDescarga(
          descargados: leerBytesEntrada(estado),
          pausa: MotivoPausaDescarga.usuario,
          detalle: 'ya_en_curso');
    }
    _enCurso = true;
    _pausaPedida = false;
    _cancelacionPedida = false;
    _abortada = false;
    // Yunque 1.43 (A-02): la reconciliación inicial va
    // DENTRO del try — si la E/S de reconciliar lanza
    // (fallo transitorio de disco), el candado se libera
    // igual; fuera, `_enCurso` quedaba puesto para
    // siempre y toda pasada posterior moría en
    // `ya_en_curso` hasta reiniciar la app.
    try {
      var vigente = await reconciliar(estado);
      final tramo = construirTramo(vigente);
      return await _pasada(
        almacen: almacen,
        estado: vigente,
        oferta: oferta,
        renovarUrl: renovarUrl,
        alProgreso: alProgreso,
        fijarEstado: (e) => vigente = e,
        tramo: tramo,
      );
    } finally {
      _enCurso = false;
      // T1.3: el cliente de la pasada muere con ella.
      final enCurso = _clienteEnCurso;
      _clienteEnCurso = null;
      enCurso?.close();
    }
  }

  Future<ResultadoDescarga> _pasada({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    required void Function(EstadoDescarga)? alProgreso,
    required void Function(EstadoDescarga) fijarEstado,
    required _Tramo tramo,
    // 1.50 (A4A-34): queda UNA renovación forzada ante un
    // 401/403 con la URL creída viva (ver la rama de
    // respuesta): la reentrada la consume.
    bool renovacionForzadaDisponible = true,
  }) async {
    var est = estado;
    final total = tramo.objetivo.tamanoBytes;
    _etapaActual = 'apertura';
    // 1.50 (A4A-25): el despertador de cabeceras se arma
    // AL NACER la pasada, no tras la renovación y la
    // creación del cliente: pedirPausa/pedirCancelacion/
    // abortarPasada llaman _aterrizarAhora(), que sin
    // completer era un no-op — la orden no se perdía (la
    // flag quedaba puesta y el cuerpo la honra), pero el
    // DESPERTADOR sí: con la red muda en la preparación,
    // la pausa esperaba al timeout de inactividad.
    _despertarCabeceras = Completer<void>();

    Future<EstadoDescarga> persistir(EstadoDescarga e) async {
      final previa = _etapaActual;
      _etapaActual = 'persistiendo';
      try {
        // F1F-10: se propaga el estado CON el sello que
        // quedó en disco, no la foto sin sellar.
        e = await almacen.guardarEstado(e);
      } finally {
        if (_etapaActual == 'persistiendo') _etapaActual = previa;
      }
      fijarEstado(e);
      alProgreso?.call(e);
      return e;
    }

    // 1.51 · PORTE ACT (pieza 9, M1A-D2-04 adaptada): la
    // renovación blindada — si el renovador LANZA (un
    // socket o un timeout en su propia llamada), el
    // desenlace es el de «sin renovación» de cada sitio
    // (renovacionFallida / urlCaducada), no una excepción
    // sin desenlace que tumba la pasada.
    Future<OfertaActualizacion?> renovarSeguro(
        OfertaActualizacion o) async {
      try {
        return await renovarUrl(o);
      } catch (_) {
        return null;
      }
    }

    Future<ResultadoDescarga> fallar(
        ClaseErrorDescarga clase, String detalle) async {
      // 1.50 (A4A-31): el persistir del propio fallo va
      // protegido — si la persistencia es lo que falla
      // (el mismo disco lleno que causó el error de
      // escritura), la pasada devolvía una EXCEPCIÓN en
      // vez del resultado con su clase, y el error
      // clasificado se perdía justo cuando más importa.
      final estadoFallido = est.copyWith(
        fase: FaseDescarga.error,
        intentos: est.intentos + 1,
        ultimoError: '${clase.name}:$detalle',
      );
      try {
        est = await persistir(estadoFallido);
      } catch (_) {
        est = estadoFallido;
      }
      return ResultadoDescarga(
          descargados: tramo.leerBytes(est),
          error: clase,
          detalle: detalle);
    }

    // Ya está entera: nada que pedir.
    if (tramo.leerBytes(est) >= total) {
      if (tramo.persisteVerificandoAlCompletar) {
        est = await persistir(est.copyWith(fase: FaseDescarga.verificando));
      }
      return ResultadoDescarga(
          descargados: tramo.leerBytes(est), completa: true);
    }

    // «Solo Wi-Fi» antes de gastar un byte.
    if (est.wifiOnly && sondaWifi != null) {
      final wifi = await sondaWifi!();
      if (wifi == false) {
        // F1F-10: la causa queda persistida, como en la
        // vía híbrida — al releer el estado no se pierde.
        est = await persistir(est.copyWith(
          fase: FaseDescarga.pausada,
          motivoPausa: MotivoPausaDescarga.wifi.name,
        ));
        return ResultadoDescarga(
            descargados: tramo.leerBytes(est),
            pausa: MotivoPausaDescarga.wifi);
      }
    }

    // URL viva o renovación (§5.5.2). DELTA (§1.4): la
    // renovación devuelve la oferta entera con AMBAS
    // URLs frescas; cada tramo lee la suya.
    var of = oferta;
    // A4A-34: ¿el reloj local creía viva la URL al
    // arrancar? Si el servidor la rechaza aun así
    // (401/403), hay UNA renovación forzada por pasada.
    final urlCreidaViva = tramo.urlVivaDe(of, _ahora().toUtc());
    if (!urlCreidaViva) {
      final renovada = await renovarSeguro(of);
      if (renovada == null ||
          renovada.releaseId != of.releaseId ||
          !tramo.urlVivaDe(renovada, _ahora().toUtc())) {
        return fallar(ClaseErrorDescarga.renovacionFallida, 'sin_url');
      }
      of = renovada;
      // La renovación puede traer el ETag vigente: si
      // cambió, el parcial ya no es de este objeto.
      if (!tramo.coincide(est, of)) {
        await tramo.alDescartar();
        if (tramo.esParche) {
          // F1F-10: el descarte del tramo parche persiste
          // el tramo A CERO en el mismo acto: estado.json
          // no conserva bytes/SHA/ETag de un parche borrado.
          est = await persistir(est.sinTramoParche());
        }
        return ResultadoDescarga(
            descargados: 0,
            error: ClaseErrorDescarga.etagCambiado,
            detalle: 'etag_distinto');
      }
    }

    // T1: con fábrica, la pasada crea AHORA su cliente
    // (con la URL ya viva del tramo: la sonda de proxy
    // consulta sobre ella) y el candado lo cierra al
    // terminar la pasada. Con cliente inyectado, este
    // paso no existe.
    if (_crearCliente != null) {
      // F4: crear el cliente ES la sonda de proxy de
      // la pasada (la fábrica la consulta antes de
      // hornear el findProxy).
      _etapaActual = 'sonda_proxy';
      try {
        _clienteEnCurso = await _crearCliente(tramo.urlDe(of)!);
      } catch (e) {
        return fallar(
            ClaseErrorDescarga.sinConexion, e.runtimeType.toString());
      }
    }
    _etapaActual = 'cabeceras';

    final offset = tramo.leerBytes(est);
    // 1.50 (A4A-26): la URL del tramo se parsea con red —
    // una URL ausente o malformada es un desenlace de
    // error de la pasada (sin_url), no una excepción sin
    // desenlace que tumba la descarga entera.
    final urlTexto = tramo.urlDe(of);
    final urlPasada = urlTexto == null ? null : Uri.tryParse(urlTexto);
    if (urlPasada == null) {
      return fallar(ClaseErrorDescarga.renovacionFallida, 'sin_url');
    }
    final peticion = http.Request('GET', urlPasada);
    if (offset > 0) {
      peticion.headers['Range'] = 'bytes=$offset-';
    }

    // P2 (corrección del actualizador): la fase
    // `descargando` se persiste ANTES de pedir el
    // primer byte. La espera de cabeceras — la red que
    // se queda muda — también tiene fase pintada, y el
    // sondeo de la pantalla deja de ver `ofrecida` con
    // el botón apagado durante toda la pasada (en la
    // vía parche, con el umbral viejo de 1 MB, la fase
    // no se persistía NUNCA: el parche entero cabe en
    // ese umbral).
    est = await persistir(tramo.conBytes(est, offset).copyWith(
      fase: FaseDescarga.descargando,
      limpiarError: true,
    ));

    http.StreamedResponse respuesta;
    // A4A-25: se REUSA el despertador armado al nacer la
    // pasada (si una orden llegó durante la preparación,
    // ya está completado y la carrera de cabeceras lo ve
    // en el acto).
    final despertar = _despertarCabeceras ?? Completer<void>();
    _despertarCabeceras = despertar;
    final envio = _clienteActivo.send(peticion);
    try {
      // El timeout de inactividad también cubre la
      // espera de CABECERAS: sin él, una red que se
      // queda muda antes de responder colgaba la
      // pasada para siempre, sin error ni telemetría
      // (banco GymCuba 0.2, 2026-12-03). El desenlace
      // es el MISMO timeoutInactividad que protege el
      // cuerpo: no hay camino de error nuevo.
      // 1.44 (H-19): la espera CORRE contra el
      // despertador de pausa/cancelación/aborto — con
      // la red muda, Cancelar aterriza en el acto, no
      // a los 45 s del timeout.
      respuesta = await Future.any([
        envio,
        despertar.future.then<http.StreamedResponse>(
            (_) => throw const _AterrizajeInmediato()),
      ]).timeout(timeoutInactividad);
    } on _AterrizajeInmediato {
      // La respuesta tardía se descarta sin leerla.
      unawaited(envio.then<void>(_descartarCuerpo,
          onError: (_) {}));
      if (_abortada) {
        return fallar(
            ClaseErrorDescarga.timeoutInactividad, 'zombi_cabeceras');
      }
      if (_cancelacionPedida) {
        est = await persistir(tramo.conBytes(est, offset).copyWith(
          fase: FaseDescarga.ofrecida,
          limpiarError: true,
        ));
        return ResultadoDescarga(descargados: offset, cancelada: true);
      }
      est = await persistir(est.copyWith(
          fase: FaseDescarga.pausada,
          motivoPausa: MotivoPausaDescarga.usuario.name));
      return ResultadoDescarga(
          descargados: offset, pausa: MotivoPausaDescarga.usuario);
    } on TimeoutException {
      return fallar(ClaseErrorDescarga.timeoutInactividad, 'sin_cabeceras');
    } catch (e) {
      return fallar(ClaseErrorDescarga.sinConexion, e.runtimeType.toString());
    } finally {
      if (identical(_despertarCabeceras, despertar)) {
        _despertarCabeceras = null;
      }
    }

    // ETag del objeto servido: si el servidor lo declara
    // y difiere del que el parcial espera, el parcial se
    // descarta (§5.5.7). 1.44 (H-19): la comparación es
    // en forma canónica (etagsCoinciden) — el header de
    // R2 trae comillas y el manifiesto no, y ese
    // dialecto NO es un cambio de objeto.
    final etagRespuesta = respuesta.headers['etag'];
    final etagEsperado = tramo.objetivo.etag;
    if (etagRespuesta != null &&
        etagEsperado != null &&
        !etagsCoinciden(etagRespuesta, etagEsperado)) {
      await _descartarCuerpo(respuesta);
      await tramo.alDescartar();
      if (tramo.esParche) {
        // F1F-10: tramo parche persistido a cero en el acto.
        est = await persistir(est.sinTramoParche());
      }
      return ResultadoDescarga(
          descargados: 0,
          error: ClaseErrorDescarga.etagCambiado,
          detalle: 'etag_respuesta');
    }

    var desde = offset;
    if (respuesta.statusCode == 200) {
      // Sin rango (o rango ignorado): jamás anexar. Si
      // había parcial, se trunca y esta misma respuesta
      // reinicia desde cero (§5.5.5).
      desde = 0;
    } else if (respuesta.statusCode == 206) {
      final rango = parsearContentRange(respuesta.headers['content-range']);
      if (rango == null || rango.inicio != offset || rango.total != total) {
        await _descartarCuerpo(respuesta);
        return fallar(ClaseErrorDescarga.rangoInvalido,
            'content_range:${respuesta.headers['content-range']}');
      }
    } else if (respuesta.statusCode == 416) {
      await _descartarCuerpo(respuesta);
      if (offset >= total) {
        if (tramo.persisteVerificandoAlCompletar) {
          est = await persistir(est.copyWith(fase: FaseDescarga.verificando));
        }
        return ResultadoDescarga(
            descargados: tramo.leerBytes(est), completa: true);
      }
      // El parcial no es válido para ese objeto.
      await tramo.alDescartar();
      if (tramo.esParche) {
        // F1F-10: tramo parche persistido a cero en el acto.
        est = await persistir(est.sinTramoParche());
      }
      return ResultadoDescarga(
          descargados: 0,
          error: ClaseErrorDescarga.rangoInvalido,
          detalle: '416');
    } else if (respuesta.statusCode == 401 ||
        respuesta.statusCode == 403 ||
        respuesta.statusCode == 404) {
      await _descartarCuerpo(respuesta);
      // 1.50 (A4A-34): 401/403 con la URL creída viva
      // según el reloj local (desfase de reloj o caducidad
      // anticipada del servidor): UNA renovación forzada
      // y reintento dentro de la misma pasada. Si la
      // renovada también falla, el error visible es el
      // de siempre.
      // 1.51 · PORTE ACT (pieza 9 adaptada): el 404 de una
      // URL firmada es la misma familia (la firma murió o
      // el objeto se movió de ruta): entra en la misma
      // renovación forzada en vez de caer al error http
      // genérico sin reintento.
      if (urlCreidaViva && renovacionForzadaDisponible) {
        final renovada = await renovarSeguro(of);
        if (renovada != null &&
            renovada.releaseId == of.releaseId &&
            tramo.urlVivaDe(renovada, _ahora().toUtc()) &&
            tramo.coincide(est, renovada)) {
          final enCurso = _clienteEnCurso;
          _clienteEnCurso = null;
          enCurso?.close();
          return _pasada(
            almacen: almacen,
            estado: est,
            oferta: renovada,
            renovarUrl: renovarUrl,
            alProgreso: alProgreso,
            fijarEstado: fijarEstado,
            tramo: tramo,
            renovacionForzadaDisponible: false,
          );
        }
      }
      return fallar(ClaseErrorDescarga.urlCaducada,
          'http_${respuesta.statusCode}');
    } else {
      await _descartarCuerpo(respuesta);
      return fallar(
          ClaseErrorDescarga.http, 'http_${respuesta.statusCode}');
    }

    // 1.1 · P-37 (H2-M7-V2): reinicio por 200 con
    // parcial — esta pasada va a escribir el objetivo
    // ENTERO desde cero, pero la puerta de espacio del
    // controlador validó solo el tramo que faltaba.
    // Antes de truncar nada se valida contra el total
    // que el tramo declara (la vía completa: el APK
    // entero; el tramo parche: parche + destino +
    // margen): sin sitio, la pasada falla como
    // sinEspacio y el parcial queda intacto.
    if (respuesta.statusCode == 200 &&
        offset > 0 &&
        sondaEspacioLibreBytes != null) {
      final libre =
          await sondaEspacioLibreBytes!(almacen.directorio.path);
      if (libre != null && libre < tramo.bytesRequeridosReinicio200) {
        await _descartarCuerpo(respuesta);
        return fallar(ClaseErrorDescarga.sinEspacio,
            'reinicio_200:libre=$libre<total=${tramo.bytesRequeridosReinicio200}');
      }
    }

    // Escritura en streaming: anexar en el offset
    // exacto (tras reconciliar, el fin del archivo ES
    // el offset). En el reinicio por 200, el parcial se
    // trunca ANTES de abrir el handle de anexado: un
    // truncate sobre el handle append deja la posición
    // en el fin viejo y los bytes nuevos caerían tras
    // un hueco de ceros.
    await almacen.asegurar();
    if (desde == 0 && offset > 0) {
      try {
        // A4A-17 (1.49): el handle se cierra en un
        // finally independiente: si truncate() lanza,
        // close() corre igual (antes quedaba abierto).
        final previo =
            await tramo.objetivo.archivo.open(mode: FileMode.writeOnly);
        try {
          await previo.truncate(0);
        } finally {
          await previo.close();
        }
        est = tramo.conBytes(est, 0);
      } catch (e) {
        await _descartarCuerpo(respuesta);
        return fallar(
            ClaseErrorDescarga.escritura, e.runtimeType.toString());
      }
    }
    RandomAccessFile raf;
    try {
      raf = await tramo.objetivo.archivo.open(mode: FileMode.writeOnlyAppend);
    } catch (e) {
      await _descartarCuerpo(respuesta);
      return fallar(ClaseErrorDescarga.escritura, e.runtimeType.toString());
    }

    var escritos = desde;
    var sinFlushear = 0;
    DateTime? ultimaSondaWifi;
    ClaseErrorDescarga? errorFlujo;
    String? detalleFlujo;
    MotivoPausaDescarga? pausaFlujo;
    var canceladaFlujo = false;

    // P2: el volcado deja de ser solo «al llegar a
    // 1 MB»: en tramos pequeños (< 4 MB) es por
    // fracción (64 KB) y en todos también por tiempo
    // (intervaloVolcado). Un parche de 648 KB produce
    // progreso persistido desde el primer bloque.
    var ultimoVolcado = _ahora();
    final umbralVolcado =
        total < 4 * 1024 * 1024 ? 64 * 1024 : 1024 * 1024;

    Future<void> volcar() async {
      await raf.flush();
      sinFlushear = 0;
      ultimoVolcado = _ahora();
      est = await persistir(tramo.conBytes(est, escritos).copyWith(
        fase: FaseDescarga.descargando,
        limpiarError: true,
        limpiarMotivoPausa: true,
      ));
    }

    _etapaActual = 'cuerpo';
    try {
      await for (final bloque in _cuerpoConGancho(
          respuesta.stream.timeout(timeoutInactividad))) {
        if (_cancelacionPedida) {
          canceladaFlujo = true;
          break;
        }
        if (_pausaPedida) {
          pausaFlujo = MotivoPausaDescarga.usuario;
          break;
        }
        if (est.wifiOnly && sondaWifi != null) {
          final ahora = _ahora();
          if (ultimaSondaWifi == null ||
              ahora.difference(ultimaSondaWifi!) >
                  const Duration(seconds: 5)) {
            ultimaSondaWifi = ahora;
            if (await sondaWifi!() == false) {
              pausaFlujo = MotivoPausaDescarga.wifi;
              break;
            }
          }
        }
        // Nunca escribir más allá del tamaño declarado:
        // lo que sobre no es de esta release.
        final restante = total - escritos;
        if (restante <= 0) break;
        final util =
            bloque.length <= restante ? bloque : bloque.sublist(0, restante);
        await raf.writeFrom(util);
        escritos += util.length;
        sinFlushear += util.length;
        if (sinFlushear >= umbralVolcado ||
            (sinFlushear > 0 &&
                !_ahora()
                    .isBefore(ultimoVolcado.add(intervaloVolcado)))) {
          await volcar();
        }
      }
    } on TimeoutException {
      errorFlujo = ClaseErrorDescarga.timeoutInactividad;
      detalleFlujo = 'sin_bytes';
    } on FileSystemException catch (e) {
      // 1.50 (A4A-31): un fallo de ESCRITURA (disco lleno,
      // permiso) NO es sinConexion — su política de
      // reintento (esperar red nueva) es inútil contra un
      // disco lleno; la clase `escritura` ya existía en el
      // enum sin que este catch la produjera jamás.
      errorFlujo = ClaseErrorDescarga.escritura;
      detalleFlujo = e.runtimeType.toString();
    } catch (e) {
      errorFlujo = ClaseErrorDescarga.sinConexion;
      detalleFlujo = e.runtimeType.toString();
    } finally {
      // A4A-17: flush y close en try independientes —
      // si flush() lanza, close() corre igual.
      try {
        await raf.flush();
      } catch (_) {
        // El cierre no inventa un error nuevo: los
        // bytes contados son los que el flush confirmó.
      }
      try {
        await raf.close();
      } catch (_) {}
    }

    if (escritos != tramo.leerBytes(est)) {
      est = await persistir(tramo.conBytes(est, escritos));
    }

    if (canceladaFlujo || _cancelacionPedida) {
      // P5: la cancelación manda sobre pausa y error —
      // es la intención del usuario. El estado vuelve a
      // `ofrecida` con los bytes a salvo: la pantalla
      // enseña la oferta y una pasada futura reanuda
      // desde el parcial.
      est = await persistir(tramo.conBytes(est, escritos).copyWith(
        fase: FaseDescarga.ofrecida,
        limpiarError: true,
        limpiarMotivoPausa: true,
      ));
      return ResultadoDescarga(descargados: escritos, cancelada: true);
    }

    if (_abortada) {
      // 1.44 (H-19): el vigilante declaró la pasada
      // zombi (75 s sin avance persistido): el desenlace
      // es el error de inactividad, persistido por la
      // propia pasada vía fallar().
      return fallar(
          ClaseErrorDescarga.timeoutInactividad, 'zombi_cuerpo');
    }

    // F1F-08: una pausa PEDIDA que llega cuando el
    // cuerpo ya se cerró (pedirPausa aterriza la cola y
    // el `await for` termina sin bloque nuevo) no dejó
    // pausaFlujo asignada: se honra igual que la
    // cancelación y el aborto — jamás cae en flujoVacio
    // ni en pausa por corte.
    if (pausaFlujo == null && _pausaPedida) {
      pausaFlujo = MotivoPausaDescarga.usuario;
    }

    if (pausaFlujo != null) {
      // M1.3: la causa de la pausa queda en el estado.
      est = await persistir(est.copyWith(
          fase: FaseDescarga.pausada, motivoPausa: pausaFlujo.name));
      return ResultadoDescarga(
          descargados: escritos, pausa: pausaFlujo);
    }
    // M1.4 (P10): el invariante manda — si el flujo se
    // cerró (limpio o con error) con CERO bytes nuevos
    // desde el offset de la pasada, no es una pausa
    // corte: es un FALLO visible con Reintentar, y el
    // parcial queda intacto (el reintento reanuda). El
    // timeout NO entra aquí: su flujo no se cerró, se
    // quedó mudo, y conserva su clase. El detalle trae
    // el diagnóstico de cable sin la URL firmada.
    if (errorFlujo != ClaseErrorDescarga.timeoutInactividad &&
        escritos == desde &&
        escritos < total) {
      final detalle = 'http=${respuesta.statusCode};bytes=0;'
          'cl=${(respuesta.contentLength ?? -1) >= 0 ? respuesta.contentLength : '-'};'
          'te=${respuesta.headers['transfer-encoding'] ?? '-'};'
          'cf=${respuesta.headers.containsKey('cf-ray') ? 1 : 0};'
          'ip=${ultimaConexion?.familia ?? '-'};'
          // F4: la etapa de apertura de la fábrica
          // (lookup/tcp/tls) viaja en el mismo detalle.
          'et=${ultimaConexion?.etapaApertura ?? '-'};'
          // 1.50 (A4A-36): y el resto de la foto de
          // apertura — cuántas direcciones dio el lookup,
          // de qué familias, el error de apertura y el
          // host — que ya existían en el holder y no
          // llegaban a la telemetría.
          'lk=${ultimaConexion?.direccionesLookup ?? '-'};'
          'fm=${ultimaConexion?.familiasLookup ?? '-'};'
          'ea=${ultimaConexion?.errorApertura ?? '-'};'
          'ho=${ultimaConexion?.host ?? '-'}';
      return fallar(ClaseErrorDescarga.flujoVacio, detalle);
    }
    if (errorFlujo != null) {
      return fallar(errorFlujo, detalleFlujo ?? '');
    }
    if (escritos >= total) {
      if (tramo.persisteVerificandoAlCompletar) {
        est = await persistir(est.copyWith(
            fase: FaseDescarga.verificando, limpiarMotivoPausa: true));
      }
      return ResultadoDescarga(descargados: escritos, completa: true);
    }
    // El flujo se cerró antes del total sin error
    // declarado: queda pausada con el progreso a salvo.
    // P-37 (H2-M7-V3): el motivo es CORTE, no pausa del
    // usuario — el usuario no tocó nada; la telemetría
    // deja de mentir sobre quién detuvo la descarga.
    est = await persistir(est.copyWith(
        fase: FaseDescarga.pausada,
        motivoPausa: MotivoPausaDescarga.corte.name));
    return ResultadoDescarga(
        descargados: escritos, pausa: MotivoPausaDescarga.corte);
  }
}
