// lib/actualizador_transporte.dart (Gestion) — porte verbatim de la canonica GymCuba (ley de paridad del actualizador)
// ACTUALIZADOR 0.3.3 · Pieza T1: la fábrica de transporte
// endurecida del descargador (debate del actualizador,
// adjudicación de Hydrogen §2). Sustituye al HttpClient
// por defecto de dart:io — HTTP/1.1 puro, sin proxy del
// sistema, sin carrera de direcciones, con sockets que
// sobreviven entre pasadas — por un cliente NUEVO por
// pasada, configurado así:
//
// - connectionTimeout de 15 s sobre TODA la apertura
//   (DNS+TCP+TLS van dentro del futuro de la tarea de
//   conexión, T1.2). La inactividad entre bytes la sigue
//   guardando el timeoutInactividad del motor (45 s):
//   idleTimeout NO se toca (su rol es expulsar ociosas
//   del pool y con cliente por pasada es irrelevante).
// - autoUncompress = false: no se ofrece gzip en
//   binarios .apk/.bsdiff (y se elimina el descuadre
//   bytes-escritos vs total si alguna vez llegara gzip).
// - findProxy horneado con la cadena PAC que la sonda
//   nativa (T2) consultó ANTES de crear el cliente
//   (findProxy es síncrono; el canal no lo es).
// - connectionFactory con carrera Happy Eyeballs
//   (RFC 8305 simplificada) y TLS PROPIO: contrato
//   verificado del SDK — el socket que devuelve la
//   fábrica ES el transporte; dart:io NO hace TLS
//   después (solo en el túnel CONNECT por proxy, donde
//   la fábrica devuelve el socket en plano y no toca
//   nada). Sin badCertificateCallback en esta vía: la
//   validación es la del SecurityContext por defecto.
//
// El cliente de cada pasada se cierra al terminarla
// (IOClient.close → HttpClient.close): sus sockets
// mueren con él y ningún socket zombi sobrevive a un
// timeout o a un Cancelar (T1.3).
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// La foto de la última conexión ganadora de la
/// fábrica: la familia de la dirección que conectó
/// (`ipv4`/`ipv6`), el host y el instante. La pieza M1
/// la lee al componer el diagnóstico de cable de un
/// `flujoVacio` (package:http no expone
/// HttpConnectionInfo: la familia sale de la fábrica,
/// no de la respuesta).
class UltimaConexionTransporte {
  String? familia;
  String? host;
  DateTime? instante;

  /// 0.3.5 · P0-5 (F4): la apertura de la ÚLTIMA
  /// conexión intentada, por etapas: `lookup` (con el
  /// nº de direcciones y sus familias), `tcp_ok` /
  /// `tcp_error`, `tls_ok` / `tls_error`, y el error
  /// resumido (solo el tipo: sin URLs ni direcciones
  /// completas). El detalle de un `flujoVacio` o de un
  /// `timeoutInactividad` la incorpora: el próximo
  /// fallo de campo dirá en qué etapa murió la
  /// apertura sin extraer archivos del teléfono.
  String? etapaApertura;
  int? direccionesLookup;
  String? familiasLookup;
  String? errorApertura;

  /// El TCP ganó: la foto de siempre (familia/host/
  /// instante) y la etapa de apertura en `tcp_ok`.
  void registrar(InternetAddress direccion, String anfitrion) {
    familia = direccion.type == InternetAddressType.IPv6 ? 'ipv6' : 'ipv4';
    host = anfitrion;
    instante = DateTime.now().toUtc();
    etapaApertura = 'tcp_ok';
    errorApertura = null;
  }

  /// El lookup resolvió: cuántas direcciones y de qué
  /// familias (la materia del diagnóstico cuando la
  /// red solo devuelve una familia rota).
  void registrarLookup(
      List<InternetAddress> direcciones, String anfitrion) {
    host = anfitrion;
    etapaApertura = 'lookup';
    direccionesLookup = direcciones.length;
    final familias = <String>{
      for (final d in direcciones)
        d.type == InternetAddressType.IPv6 ? 'ipv6' : 'ipv4',
    };
    familiasLookup = familias.isEmpty ? null : familias.join('+');
    errorApertura = null;
    instante = DateTime.now().toUtc();
  }

  /// El handshake TLS terminó bien sobre el socket
  /// ganador.
  void registrarTlsOk() {
    etapaApertura = 'tls_ok';
    errorApertura = null;
    instante = DateTime.now().toUtc();
  }

  /// Una etapa de la apertura murió: [etapa] es
  /// `lookup`, `tcp_error` o `tls_error`.
  /// 1.50 (A4A-36): el HOST del fallo viaja con el error
  /// cuando el llamador lo conoce — registrar() y
  /// registrarLookup() ya lo fijaban en sus desenlaces;
  /// el error quedaba sin host si la foto anterior era
  /// de otra conexión.
  void registrarErrorApertura(String etapa, Object error,
      {String? host}) {
    etapaApertura = etapa;
    errorApertura = error.runtimeType.toString();
    if (host != null && host.isNotEmpty) this.host = host;
    instante = DateTime.now().toUtc();
  }

  void limpiar() {
    familia = null;
    host = null;
    instante = null;
    etapaApertura = null;
    direccionesLookup = null;
    familiasLookup = null;
    errorApertura = null;
  }
}

/// La fábrica de clientes del descargador: un
/// [http.Client] nuevo y desechable por pasada.
class FabricaClienteActualizador {
  FabricaClienteActualizador({
    required this.sondaProxy,
    UltimaConexionTransporte? ultimaConexion,
    this.retardoCarrera = const Duration(milliseconds: 250),
    this.timeoutApertura = const Duration(seconds: 15),
    this.contextoSeguridad,
    Future<List<InternetAddress>> Function(String host)? buscarDirecciones,
  })  : ultimaConexion = ultimaConexion ?? UltimaConexionTransporte(),
        _buscarDirecciones = buscarDirecciones ??
            ((host) => InternetAddress.lookup(host));

  /// La sonda del proxy del sistema (T2): la URL del
  /// tramo → la cadena PAC («PROXY h:p» o «DIRECT»).
  /// Inyectable en tests.
  final Future<String> Function(String url) sondaProxy;

  /// El holder compartido donde la carrera deja la
  /// familia ganadora para la telemetría de cable.
  final UltimaConexionTransporte ultimaConexion;

  /// Retardo RFC 8305 entre intentos de la carrera.
  final Duration retardoCarrera;

  /// La apertura entera (DNS+TCP+TLS) acotada por el
  /// connectionTimeout del HttpClient.
  final Duration timeoutApertura;

  /// El contexto con el que la fábrica hace su TLS.
  /// Null en producción = el por defecto del sistema
  /// (la validación estándar de la plataforma). Solo lo
  /// inyectan los tests, para su certificado local.
  final SecurityContext? contextoSeguridad;

  final Future<List<InternetAddress>> Function(String host)
      _buscarDirecciones;

  /// Crea el cliente de UNA pasada hacia [url]: consulta
  /// el proxy antes (asíncrono) y lo hornea en el
  /// findProxy (síncrono) del HttpClient nuevo.
  Future<http.Client> crearParaUrl(String url) async {
    // 1.50 (A4A-36): cada pasada nace con la foto de la
    // última conexión LIMPIA — el flujoVacio de una
    // pasada no puede heredar el lookup/error de la
    // anterior y culpar a la conexión equivocada.
    ultimaConexion.limpiar();
    final proxy = await sondaProxy(url);
    final httpClient = HttpClient()
      ..connectionTimeout = timeoutApertura
      ..autoUncompress = false;
    // Sin cascada tras el lambda: el parser lo leería
    // como parte de su cuerpo.
    httpClient.findProxy = (_) => proxy;
    httpClient.connectionFactory = _conectar;
    return IOClient(httpClient);
  }

  /// La connectionFactory: con proxy, socket EN PLANO al
  /// proxy (dart:io hace el túnel CONNECT y su propio
  /// SecureSocket.secure sobre él); sin proxy, la
  /// carrera con TLS propio para https.
  Future<ConnectionTask<Socket>> _conectar(
      Uri uri, String? proxyHost, int? proxyPort) {
    if (proxyHost != null) {
      return Socket.startConnect(proxyHost, proxyPort!);
    }
    final carrera = _Carrera(
      host: uri.host,
      puerto: uri.port,
      retardo: retardoCarrera,
      buscar: _buscarDirecciones,
      alGanar: (direccion) => ultimaConexion.registrar(direccion, uri.host),
      // F4: la apertura deja su rastro por etapas en
      // el holder (lookup y error de TCP; el TLS lo
      // registra la fábrica aquí debajo).
      alLookup: (direcciones) =>
          ultimaConexion.registrarLookup(direcciones, uri.host),
      alErrorApertura: (etapa, error) => ultimaConexion
          .registrarErrorApertura(etapa, error, host: uri.host),
    );
    final futuro = carrera.correr().then((plano) async {
      if (uri.scheme == 'https') {
        // El TLS lo hace la fábrica (contrato del SDK):
        // SNI y validación con el SecurityContext (el
        // por defecto del sistema si no se inyectó otro),
        // sobre el socket ganador.
        //
        // 0.3.5 · P0-4/P0-8 (falsado en banco de tests):
        // un handshake COLGADO no se puede matar desde
        // fuera — `SecureSocket.secure` desacopla el
        // socket crudo al arrancar y `destroy()` sobre
        // el envoltorio plano es un no-op probado (el
        // futuro no se mueve y el servidor ni ve el
        // cierre). El primer diseño de P0-4 registraba
        // el plano «en vuelo» para destruirlo al
        // cancelar: decorativo. Lo que SÍ desenlaza la
        // TAREA — que es lo que el motor espera — es la
        // cota: el handshake compite contra
        // [timeoutApertura] en esta misma fábrica (el
        // connectionTimeout de dart:io acota la tarea
        // desde el otro lado con el mismo valor), y si
        // el TLS llega TARDE a una tarea ya abandonada,
        // el socket seguro se destruye al llegar: jamás
        // queda un TLS vivo sin dueño. El FD de un
        // handshake que NUNCA completa lo retiene la
        // plataforma hasta que el par hable o cierre:
        // limitación de dart:io, declarada, no oculta.
        var abandonado = false;
        final handshake = SecureSocket.secure(plano,
            host: uri.host, context: contextoSeguridad);
        handshake.then((seguro) {
          if (abandonado) seguro.destroy();
        }, onError: (_) {});
        try {
          final seguro = await handshake.timeout(timeoutApertura,
              onTimeout: () => throw TimeoutException(
                  'handshake TLS sin respuesta', timeoutApertura));
          ultimaConexion.registrarTlsOk();
          return seguro;
        } catch (e) {
          abandonado = true;
          // F4: el TLS también deja su desenlace.
          ultimaConexion.registrarErrorApertura('tls_error', e,
              host: uri.host);
          rethrow;
        }
      }
      return plano;
    });
    return Future.value(
        ConnectionTask.fromSocket<Socket>(futuro, carrera.cancelar));
  }
}

/// Una carrera de conexión RFC 8305 simplificada:
/// lookup, intercalado de familias (IPv6 primero si
/// existe), primer intento inmediato y los siguientes a
/// los [retardo] — o en el acto si todos los lanzados ya
/// fallaron. Gana la primera conexión completa; las
/// perdedoras se cancelan y sus sockets se destruyen.
class _Carrera {
  _Carrera({
    required this.host,
    required this.puerto,
    required this.retardo,
    required this.buscar,
    required this.alGanar,
    required this.alLookup,
    required this.alErrorApertura,
  });

  final String host;
  final int puerto;
  final Duration retardo;
  final Future<List<InternetAddress>> Function(String host) buscar;
  final void Function(InternetAddress direccion) alGanar;

  /// F4: el lookup resolvió (nº de direcciones y
  /// familias quedan en el holder de la fábrica).
  final void Function(List<InternetAddress> direcciones) alLookup;

  /// F4: una etapa de la apertura murió (`lookup` o
  /// `tcp_error`) con su error resumido.
  final void Function(String etapa, Object error) alErrorApertura;

  final List<ConnectionTask<Socket>> _tareas = [];
  Timer? _temporizador;
  List<InternetAddress> _direcciones = const [];
  int _lanzadas = 0;
  int _fallidas = 0;
  bool _cancelada = false;
  bool _resuelta = false;
  Completer<Socket>? _completer;

  Future<Socket> correr() {
    final completer = Completer<Socket>();
    _completer = completer;
    // Si el futuro de la tarea se abandona (cancelación
    // de dart:io), un error tardío no debe filtrarse
    // como error no manejado: esta escucha lo traga; la
    // escucha real es la de ConnectionTask.fromSocket.
    completer.future.then((_) {}, onError: (_) {});
    unawaited(_arrancar(completer));
    return completer.future;
  }

  Future<void> _arrancar(Completer<Socket> completer) async {
    List<InternetAddress> encontradas;
    try {
      encontradas = await buscar(host);
    } catch (e) {
      // F4: la muerte del lookup también queda.
      alErrorApertura('lookup', e);
      if (!_resuelta && !_cancelada) {
        _resuelta = true;
        completer.completeError(e);
      }
      return;
    }
    if (_cancelada || _resuelta) return;
    alLookup(encontradas);
    _direcciones = _intercalar(encontradas);
    if (_direcciones.isEmpty) {
      _resuelta = true;
      alErrorApertura('lookup',
          SocketException('sin direcciones para $host'));
      completer
          .completeError(SocketException('sin direcciones para $host'));
      return;
    }
    _lanzarSiguiente();
  }

  /// Intercala familias empezando por IPv6 si existe
  /// (la preferencia de RFC 8305 sin serializar: la
  /// carrera decide por velocidad, no por orden).
  static List<InternetAddress> _intercalar(
      List<InternetAddress> direcciones) {
    final v6 = [
      for (final d in direcciones)
        if (d.type == InternetAddressType.IPv6) d,
    ];
    final v4 = [
      for (final d in direcciones)
        if (d.type != InternetAddressType.IPv6) d,
    ];
    if (v6.isEmpty || v4.isEmpty) return [...v6, ...v4];
    final salida = <InternetAddress>[];
    var i = 0, j = 0;
    var turnoV6 = true;
    while (i < v6.length || j < v4.length) {
      if (turnoV6 && i < v6.length) {
        salida.add(v6[i++]);
      } else if (!turnoV6 && j < v4.length) {
        salida.add(v4[j++]);
      } else if (i < v6.length) {
        salida.add(v6[i++]);
      } else {
        salida.add(v4[j++]);
      }
      turnoV6 = !turnoV6;
    }
    return salida;
  }

  void _lanzarSiguiente() {
    if (_cancelada || _resuelta) return;
    if (_lanzadas >= _direcciones.length) return;
    final direccion = _direcciones[_lanzadas++];
    // startConnect devuelve el FUTURO de la tarea: la
    // tarea existe cuando ese futuro se completa, y el
    // desenlace viaja en tarea.socket.
    Socket.startConnect(direccion, puerto).then((tarea) {
      if (_cancelada || _resuelta) {
        tarea.cancel();
        return;
      }
      _tareas.add(tarea);
      tarea.socket.then((socket) {
        _tareas.remove(tarea);
        if (_cancelada || _resuelta) {
          // Perdedora tardía o carrera cancelada: el
          // socket no se entrega jamás; se destruye.
          socket.destroy();
          return;
        }
        _resuelta = true;
        alGanar(direccion);
        _limpiarPendientes();
        _completer!.complete(socket);
      }, onError: (Object e) {
        _tareas.remove(tarea);
        _fallo(e);
      });
    }, onError: (Object e) {
      _fallo(e);
    });
    if (_lanzadas < _direcciones.length) {
      _temporizador?.cancel();
      _temporizador = Timer(retardo, _lanzarSiguiente);
    }
  }

  void _fallo(Object e) {
    _fallidas++;
    if (_cancelada || _resuelta) return;
    if (_lanzadas < _direcciones.length) {
      if (_fallidas >= _lanzadas) {
        // Todas las lanzadas fallaron: la siguiente
        // sale ya, sin esperar al retardo.
        _temporizador?.cancel();
        _lanzarSiguiente();
      }
    } else if (_fallidas >= _direcciones.length) {
      _resuelta = true;
      // F4: todas las direcciones rechazaron el TCP.
      alErrorApertura('tcp_error', e);
      _completer!.completeError(e);
    }
  }

  void _limpiarPendientes() {
    _temporizador?.cancel();
    _temporizador = null;
    for (final tarea in _tareas.toList()) {
      tarea.cancel();
    }
    _tareas.clear();
  }

  /// El onCancel de la ConnectionTask: cancela las
  /// tareas pendientes y COMPLETA el futuro de la
  /// carrera con error. El contrato de ConnectionTask
  /// — el mismo que cumple Socket.startConnect — es
  /// que al cancelar, task.socket RECHAZA: sin esta
  /// compleción, el consumidor que cancelara sin un
  /// timeout externo quedaba colgado para siempre,
  /// porque todas las ramas de la carrera salían con
  /// `return` al ver la cancelación sin completar
  /// jamás. (El handshake TLS en curso, si lo hay, no
  /// se puede destruir desde aquí — secure() ya
  /// desacopló el socket; su desenlace lo da la cota
  /// de la fábrica, ver _conectar.)
  void cancelar() {
    _cancelada = true;
    _limpiarPendientes();
    final completer = _completer;
    if (completer != null && !completer.isCompleted) {
      completer
          .completeError(const SocketException('conexión cancelada'));
    }
  }
}
