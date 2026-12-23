// lib/ui/actualizar_app_screen.dart (Gestion)
// PORTE 1.43 · P4: la habitación única de la
// actualización de Gestión — espejo de la de Clientes
// adaptado al registro staff: enseña el estado real de
// la release ofrecida y deja hacer el flujo entero sin
// salir de la app (descargar con pausa y reanudación,
// preparar la ligera, comprobar e instalar).
//
// Adaptaciones de Gestión (espec):
// - SIN guarda de entreno (adaptación 3): no hay sesión
//   larga equivalente; instalar es acción explícita
//   del staff y `instalar()` no difiere por sonda.
// - SIN WhatsApp ni Firebase en texto alguno
//   (rectificación de Jc, 2026-12-03: Firebase queda
//   FUERA de la distribución de Gestión). El respaldo
//   que se dice es el real: la descarga completa en la
//   misma pantalla (1.45: fuera el pie del ZIP — las
//   updates llegan por parche, decisión de Jc
//   2026-12-04).
// - SIN notas de la release (adaptación 8): la oferta
//   de Gestión no trae `notes`.
//
// Nada aquí bloquea la app: la pantalla se puede
// abandonar en cualquier momento; la actualización se
// ofrece, no se impone.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../actualizacion_app.dart';
import '../actualizacion_textos.dart';
import '../actualizador_controlador.dart';
import '../actualizador_descarga.dart';
import '../actualizador_estado.dart';
import '../actualizador_fuente.dart';
import '../actualizador_telemetria.dart';
import '../estimador_descarga.dart';
import '../foto_progreso.dart';
import '../version_app.dart';
import '../version_aviso.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'tarjeta_descarga_heroe.dart';

/// La sesión de actualización vigente según el gestor
/// ÚNICO por proceso (N-02): descubre la oferta por la
/// fuente staff (RPC del manifiesto) y se la entrega al
/// contenedor del gestor, que es quien la renueva. Es
/// el enganche de home (tras el pull) y de Ajustes:
/// ninguna puerta fabrica su propio controlador ni su
/// propio ciclo de refresco. (1.45: la PANTALLA ya no
/// lo usa al abrir — ACT-GEST-APERTURA: abre con lo
/// conocido y comprueba dentro, en segundo plano.)
Future<({ActualizadorControlador controlador, OfertaActualizacion? oferta})>
    sesionActualizacionVigente() async {
  final oferta = await FuenteActualizacionRemota().ofertaVigente();
  final controlador =
      await GestorSesionActualizacion.instancia.obtener(oferta: oferta);
  return (controlador: controlador, oferta: oferta);
}

/// Abre la habitación única con EL controlador de la
/// sesión (N-02): el gestor crea UNA instancia por
/// proceso y la comparte con la banda, la ventana y
/// Ajustes — la pantalla ya no fabrica un controlador
/// efímero que pisaba el estado de la descarga en
/// curso. Si el llamador ya conoce la oferta (la banda
/// de home), la pasa.
/// 1.45 (ACT-GEST-APERTURA): si NO la conoce, la puerta
/// ya NO descubre por la red antes de navegar — esa
/// espera (la RPC del manifiesto con su timeout de
/// 30 s, tragado en silencio) era la demora que Jc
/// cazó al abrir desde el menú de perfil: el toque
/// parecía muerto durante segundos. Se pasa la última
/// oferta conocida del contenedor (o ninguna) y la
/// pantalla pinta al instante con el último estado
/// conocido; la comprobación viva corre dentro, en
/// segundo plano, con su línea de estado.
/// A4B-12 (1.49): apertura en curso — dos toques
/// concurrentes no apilan dos rutas de la misma
/// pantalla (obtener() ya comparte el controlador por
/// su vuelo único F1F-04; lo que se apilaba era la
/// ruta al completar ambos el mismo futuro).
bool _abriendoActualizarApp = false;

/// 1.54 (banco 1.53, H3): el texto que la pausa por Wi-Fi
/// pinta bajo el héroe — la causa de la pausa, en llano.
const textoPausaPorWifi =
    'Esperando Wi-Fi — la descarga sigue sola cuando te '
    'conectes a una red Wi-Fi.';

/// 1.54 (H3): ¿la pausa persistida es la de Wi-Fi? Función
/// PURA para tests: la pantalla nunca leía estado.motivoPausa
/// y la pausa nacía muda, sin decir por qué.
bool pausaPorWifi(EstadoDescarga? e) =>
    e?.motivoPausa == MotivoPausaDescarga.wifi.name;

Future<void> abrirActualizarApp(
  BuildContext context, {
  OfertaActualizacion? oferta,
  VeredictoVersionGestion? veredicto,
}) async {
  if (_abriendoActualizarApp) return;
  _abriendoActualizarApp = true;
  try {
    final gestor = GestorSesionActualizacion.instancia;
    // Con tope: un canal de raíz/instalación colgado ya
    // no deja el toque muerto sin aviso.
    final controlador = await gestor
        .obtener(oferta: oferta ?? gestor.ofertaConocida)
        .timeout(const Duration(seconds: 20));
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ActualizarAppScreen(
          controlador: controlador,
          veredicto: veredicto,
        ),
      ),
    );
  } catch (_) {
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo abrir la actualización. Inténtalo de nuevo.');
    }
  } finally {
    _abriendoActualizarApp = false;
  }
}

class ActualizarAppScreen extends StatefulWidget {
  final ActualizadorControlador controlador;
  final VeredictoVersionGestion? veredicto;

  /// Puertos de la comprobación viva (1.47 · G147-01):
  /// en producción son el descubrimiento por la RPC
  /// del manifiesto y la alimentación del gestor de
  /// sesión; los tests inyectan dobles para colgar o
  /// romper cada etapa y probar que la pantalla
  /// siempre sale del «Buscando…».
  final Future<({OfertaActualizacion? oferta, bool respondio})>
      Function()? descubrirOferta;
  final Future<void> Function(OfertaActualizacion? oferta)?
      alimentarSesion;

  /// Tope de cada etapa POSTERIOR al descubrimiento
  /// (alimentar la sesión y refrescar): la etapa RPC ya
  /// trae su timeout de 30 s en la fuente; estos
  /// canales (raíz de archivos, id de instalación,
  /// puente nativo del controlador) no traían ninguno.
  final Duration topeTrasDescubrimiento;

  const ActualizarAppScreen({
    super.key,
    required this.controlador,
    this.veredicto,
    this.descubrirOferta,
    this.alimentarSesion,
    this.topeTrasDescubrimiento = const Duration(seconds: 20),
  });

  @override
  State<ActualizarAppScreen> createState() => _ActualizarAppScreenState();
}

class _ActualizarAppScreenState extends State<ActualizarAppScreen> {
  EstadoDescarga? _estado;
  bool _cargando = true;
  bool _trabajando = false;

  /// Yunque 1.43 (A-08): «Cancelar» tocado con la red
  /// muda — la cancelación se honra entre bloques o al
  /// saltar el timeout de inactividad (hasta 45 s); sin
  /// esta bandera la pantalla seguía diciendo
  /// «Descargando…» sin respuesta visible al toque.
  bool _cancelando = false;
  bool _wifiOnly = true;
  Timer? _sondeo;

  /// 1.44 (H-21): el error de la última ACCIÓN de la
  /// pantalla (descargar/preparar), en llano y con su
  /// detalle técnico para el pie: hasta la 1.43 esas
  /// acciones no tenían catch y una excepción dejaba la
  /// pantalla muda, sin error ni detalle.
  String? _errorAccion;
  String? _detalleAccion;

  /// 1.44 (§F): «Instalar» en curso y su etapa en
  /// palabras desde el primer instante — entre el toque
  /// y la ventana de Android corren el chequeo remoto y
  /// la huella del APK entero, y hasta la 1.43 el botón
  /// quedaba mudo y tocable (doble toque = dos viajes).
  bool _instalando = false;
  String? _etapaInstalar;

  /// 1.44 (enlace permanente): la versión instalada y
  /// la última comprobación de ESTA pantalla, para el
  /// estado «Estás al día» — hasta la 1.43, sin oferta
  /// la pantalla no enseñaba ni la versión ni cuándo
  /// se comprobó, ni dejaba buscar a mano.
  String? _versionInstalada;
  DateTime? _ultimaComprobacion;

  /// 1.45 (ACT-GEST-APERTURA): la comprobación viva de
  /// fondo y su desenlace. La pantalla abre con el
  /// último estado conocido (memoria + disco, sin red)
  /// y esta comprobación corre detrás: mientras corre,
  /// la línea de estado lo dice; si el servidor no
  /// responde, la línea lo dice en llano con su
  /// Reintentar — el «Estás al día» solo se pinta como
  /// comprobado cuando la comprobación respondió.
  bool _comprobando = false;
  bool _falloComprobacion = false;

  /// A4B-14 (1.49): el fallo de la comprobación fue de
  /// una etapa LOCAL (alimentar la sesión / refrescar:
  /// disco o puente), no del servidor — la línea lo
  /// dice como lo que es, no como fallo de red.
  bool _falloComprobacionLocal = false;

  /// 1.45 · §B/FLU-4 (porte de la canónica): el
  /// estimador de velocidad/ETA de la capa de
  /// presentación — se alimenta SOLO del estado
  /// persistido que el sondeo va leyendo, el mismo que
  /// pinta la notificación del sistema. Lapso mínimo de
  /// 2 s (FLU-4): con menos base no se dice una cifra.
  final EstimadorDescarga _estimador =
      EstimadorDescarga(lapsoMinimo: const Duration(seconds: 2));
  String? _claveEstimador;

  /// 1.45 · RF-07 (solo presentación): el último avance
  /// de bytes visto por el sondeo, para la línea de
  /// estancamiento a los 5 s. El timeout de inactividad
  /// del motor (45 s) no se toca.
  // (1.47: el rastreo del avance vive ahora en el
  // estimador — foto única de progreso.)

  /// DELTA (N-13): la vía ligera según el predicado
  /// único, evaluado contra disco y puente al abrir (y
  /// reevaluado si la oferta cambia). Null = aún no
  /// evaluado: la pantalla pinta la vía completa hasta
  /// saberlo — nunca promete el tamaño ligero sin
  /// comprobar.
  bool? _ligera;
  String? _ligeraDeRelease;

  ActualizadorControlador get _c => widget.controlador;
  OfertaActualizacion? get _oferta => _c.oferta;

  @override
  void initState() {
    super.initState();
    unawaited(_abrir());
  }

  /// 1.45 (ACT-GEST-APERTURA): la apertura en dos
  /// tiempos — primero la pintura con el último estado
  /// conocido (el refresco de siempre, que lee el
  /// contenedor en memoria y el estado persistido: sin
  /// red) y detrás la comprobación viva contra el
  /// servidor, que actualiza la pantalla si trae una
  /// oferta nueva.
  Future<void> _abrir() async {
    // 1.49 (A4B-09): el refresco inicial ya no puede
    // matar la comprobación viva: si la lectura local
    // lanza, la comprobación corre igual detrás.
    try {
      await _refrescar();
    } catch (_) {}
    await _comprobarEnFondo();
  }

  /// La comprobación viva de fondo: descubre la oferta
  /// por la RPC del manifiesto, alimenta el contenedor
  /// de la sesión y reconcilia la pantalla. Si el
  /// servidor no responde (red muda, timeout, sin
  /// sesión), la línea de estado lo dice — nunca se
  /// disfraza de «Estás al día».
  Future<void> _comprobarEnFondo() async {
    if (_comprobando) return;
    setState(() {
      _comprobando = true;
      _falloComprobacion = false;
      _falloComprobacionLocal = false;
    });
    // 1.47 (G147-01 · ACT-G146-BUSCANDO): hasta la 1.46
    // esta comprobación no llevaba try/finally ni topes
    // tras el descubrimiento: si alimentar la sesión o
    // el refresco LANZABAN o un canal nativo se colgaba
    // sin responder, `_comprobando` quedaba en true
    // para siempre — la pantalla se quedaba en
    // «Buscando…» con el botón deshabilitado y sin
    // Reintentar: sin salida. Ahora TODA salida (éxito,
    // no-respuesta, excepción o timeout de etapa) pasa
    // por el finally, que apaga el «buscando» y, si la
    // comprobación no se completó, pinta el fallo con
    // su Reintentar. El timeout no cancela el trabajo
    // de fondo: si la etapa tardía aterriza después, su
    // propio refresco reconcilia la pantalla.
    var completa = false;
    var falloLocal = false;
    try {
      final descubrir = widget.descubrirOferta ??
          () => FuenteActualizacionRemota().descubrir();
      final d = await descubrir();
      if (!mounted) return;
      if (!d.respondio) return;
      // A4B-14: desde aquí todo es canal LOCAL (raíz de
      // archivos, puente nativo) con su propio tope: un
      // fallo suyo se marca local, no «de servidor».
      try {
        final alimentar = widget.alimentarSesion ??
            (oferta) async {
              await GestorSesionActualizacion.instancia
                  .obtener(oferta: oferta);
            };
        await alimentar(d.oferta)
            .timeout(widget.topeTrasDescubrimiento);
        await _refrescar().timeout(widget.topeTrasDescubrimiento);
      } catch (_) {
        falloLocal = true;
        rethrow;
      }
      completa = true;
    } catch (_) {
      completa = false;
    } finally {
      if (mounted) {
        setState(() {
          _comprobando = false;
          if (completa) {
            _ultimaComprobacion = DateTime.now();
            _falloComprobacionLocal = false;
          } else {
            _falloComprobacion = true;
            _falloComprobacionLocal = falloLocal;
          }
        });
      }
    }
  }

  void _evaluarLigera() {
    final oferta = _oferta;
    if (oferta == null || oferta.parche == null) {
      _ligera = false;
      return;
    }
    // 1.50 (A4B-16): la clave incluye el SHA del parche
    // (como la banda) y el resultado solo se aplica si
    // la oferta sigue siendo ESA al aterrizar; un error
    // de evaluación NO se cachea como `false` — se
    // suelta la clave y la siguiente revisión reevalúa
    // (antes un fallo transitorio de lectura dejaba la
    // vía ligera apagada para toda la release).
    final clave = '${oferta.releaseId}:${oferta.parche!.sha256}';
    if (_ligeraDeRelease == clave && _ligera != null) return;
    // 1.51 · PORTE ACT (pieza 6, LV-01 adaptada): al
    // cambiar la clave, la evaluación anterior se ANULA
    // (queda sin resolver, null) — la pantalla no pinta
    // la ligera de la oferta anterior aplicada a la
    // nueva mientras la de esta aterriza. El resultado
    // en vuelo solo aterriza si su clave sigue vigente
    // (eso ya lo hacía A4B-16).
    if (_ligeraDeRelease != clave) _ligera = null;
    _ligeraDeRelease = clave;
    esLigeraDisponibleAhora(oferta).then((v) {
      if (mounted && _ligeraDeRelease == clave) {
        setState(() => _ligera = v);
      }
    }).catchError((_) {
      if (_ligeraDeRelease == clave) _ligeraDeRelease = null;
    });
  }

  @override
  void dispose() {
    _sondeo?.cancel();
    super.dispose();
  }

  /// Alimenta el estimador con la foto persistida: la
  /// clave (release + vía) reinicia la ventana cuando la
  /// descarga que se mide ya no es la misma. El avance
  /// de bytes lo rastrea el propio estimador (1.47:
  /// foto única de progreso — el estancamiento se lee
  /// de él, no de un rastreo paralelo de la pantalla).
  void _alimentarEstimador(EstadoDescarga? estado) {
    if (estado == null || estado.fase != FaseDescarga.descargando) {
      return;
    }
    final clave = '${estado.releaseId}/${estado.via.name}';
    if (_claveEstimador != clave) {
      _claveEstimador = clave;
      _estimador.reiniciar();
    }
    final esParche = estado.via == ViaDescarga.parche;
    final bytes = esParche
        ? estado.parcheDownloadedBytes
        : estado.downloadedBytes;
    _estimador.registrar(DateTime.now(), bytes);
  }

  Future<void> _refrescar() async {
    // 1.49 (A4B-09): el cuerpo corre bajo try/finally —
    // si `_c.refrescar()` o `VersionApp.leer()` lanzan,
    // el finally baja `_cargando`: sin él, la pantalla
    // quedaba en el spinner eterno sin salida. La
    // excepción se PROPAGA como antes (la comprobación
    // de fondo la juzga con su propio catch).
    try {
      final estado = await _c.refrescar();
      _alimentarEstimador(estado);
      _versionInstalada ??= await VersionApp.leer();
      if (!mounted) return;
      setState(() {
        _estado = estado;
        _cargando = false;
        // A4B-13 (1.49): un refresco que aterriza con
        // datos frescos limpia el fallo de la
        // comprobación — antes la línea «el servidor no
        // respondió» convivía con la oferta recién
        // pintada tras el timeout tardío.
        _falloComprobacion = false;
        // 1.45 (ACT-GEST-APERTURA): la «última
        // comprobación» ya no se sella aquí — este
        // refresco lee memoria y disco, sin red; sellarla
        // sería el «Estás al día» que puede mentir. La
        // sella solo la comprobación viva cuando el
        // servidor responde (_comprobarEnFondo).
        if (estado != null) _wifiOnly = estado.wifiOnly;
      });
      // 1.44 (H-21): al ENTRAR con una pasada viva (la
      // descarga sigue en el gestor de sesión aunque se
      // saliera de la pantalla), el sondeo arranca desde
      // la entrada: hasta la 1.43 solo nacía en
      // _descargar/_aplicar y la pantalla quedaba
      // congelada en la foto de entrada.
      final fase = estado?.fase;
      if (fase == FaseDescarga.descargando ||
          fase == FaseDescarga.aplicando) {
        _sondeo?.cancel();
        _sondeo = Timer.periodic(const Duration(milliseconds: 700),
            (_) => unawaited(_refrescarSuave()));
      } else {
        // A4B-05 (1.49): al salir de la fase activa el
        // sondeo se cancela aquí — antes una descarga
        // iniciada fuera de la pantalla lo dejaba vivo
        // cada 700 ms hasta el dispose.
        _sondeo?.cancel();
        _sondeo = null;
      }
      _evaluarLigera();
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  /// A4B-07 (1.49): el esqueleto común de las acciones
  /// con sondeo (_descargar/_aplicar): guarda de curso,
  /// flags, temporizador de 700 ms, try/catch con el
  /// texto de cada acción y el cierre común. Antes
  /// estaba copiado en ambas.
  Future<void> _ejecutarConSondeo({
    required Future<EstadoDescarga?> Function() accion,
    required String Function() textoError,
  }) async {
    if (_trabajando) return;
    setState(() {
      _trabajando = true;
      _errorAccion = null;
      _detalleAccion = null;
    });
    _sondeo?.cancel();
    _sondeo = Timer.periodic(const Duration(milliseconds: 700),
        (_) => unawaited(_refrescarSuave()));
    try {
      final estado = await accion();
      if (!mounted) return;
      setState(() => _estado = estado);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorAccion = textoError();
        _detalleAccion = e.toString();
      });
    } finally {
      _sondeo?.cancel();
      if (mounted) {
        setState(() {
          _trabajando = false;
          _cancelando = false;
        });
      }
    }
    _evaluarLigera();
  }

  Future<void> _descargar({bool forzarCompleta = false}) async {
    // A4B-11: la guarda síncrona vive en _ejecutarConSondeo.
    await _ejecutarConSondeo(
      accion: () => _c.descargarOReanudar(
          wifiOnly: _wifiOnly, forzarCompleta: forzarCompleta),
      // A4B-17: sin atribuir la causa a la conexión.
      textoError: () => 'La descarga no se pudo completar. '
          'Toca el botón de descarga '
          'de esta pantalla («Descargar actualización» o '
          '«Seguir descargando»): sigue desde donde iba.',
    );
  }

  /// DELTA: la preparación del parche (fase parcheListo
  /// → aplicando → lista). El progreso real llega del
  /// puente por el getter del controlador; el sondeo lo
  /// repinta.
  Future<void> _aplicar() async {
    await _ejecutarConSondeo(
      accion: () => _c.aplicarParche(),
      textoError: () => 'La preparación no se pudo '
          'completar. Toca «Seguir preparando» '
          'para intentarlo de nuevo.',
    );
  }

  /// A4B-15: el sondeo suave en curso (guarda anti-solape).
  bool _suaveEnCurso = false;

  Future<void> _refrescarSuave() async {
    // A4B-15 (1.49): guarda de curso y catch — las
    // lecturas solapadas con disco lento podían pintar
    // una foto vieja sobre la nueva, y un error se
    // repetía como excepción no atrapada en cada tick.
    if (_suaveEnCurso) return;
    _suaveEnCurso = true;
    try {
      return await _refrescarSuaveInterno();
    } catch (_) {
      // El sondeo es best-effort: el siguiente tick o el
      // desenlace de la acción vuelven a leer.
    } finally {
      _suaveEnCurso = false;
    }
  }

  Future<void> _refrescarSuaveInterno() async {
    // SOLO lectura: refrescar() reconcilia (recorta el
    // parcial a lo persistido) y corrompería la pasada
    // en curso; el sondeo durante la descarga lee el
    // estado que el propio descargador va persistiendo.
    final estado = await _c.estadoPersistido();
    if (!mounted || estado == null) return;
    _alimentarEstimador(estado);
    setState(() {
      _estado = estado;
      // 1.49 (A4B-10): si la pasada ya no está
      // descargando, la cancelación pedida ya se honró
      // (o la pasada murió): la bandera se limpia aquí,
      // que es quien observa el desenlace cuando la
      // pasada la inició el gestor de sesión y esta
      // pantalla entró por _refrescar — sin esto, la
      // siguiente descarga pintaba «Cancelando…» con el
      // Cancelar deshabilitado para siempre.
      if (estado.fase != FaseDescarga.descargando) {
        _cancelando = false;
      }
    });
  }

  Future<void> _instalar() async {
    // 1.44 (§F): guarda síncrona y etapa visible desde
    // el primer instante — el botón deja de estar mudo
    // y tocable mientras corren el chequeo remoto y la
    // huella del APK (GES-02 vive aquí también).
    if (_instalando) return;
    setState(() {
      _instalando = true;
      _etapaInstalar = 'Comprobando la actualización…';
    });
    ResultadoInstalacion r;
    try {
      r = await _c.instalar();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _instalando = false;
        _etapaInstalar = null;
        _detalleAccion = e.toString();
      });
      _snack('No se pudo comprobar la actualización. '
          'Revisa la conexión e inténtalo de nuevo.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _instalando = false;
      _etapaInstalar = null;
    });
    switch (r) {
      case ResultadoInstalacion.instaladorAbierto:
        _snack('Sigue los pasos del instalador para terminar.');
      case ResultadoInstalacion.sinConfirmar:
        // §G: el instalador nunca se intentó abrir: no
        // se pudo comprobar que la release sigue viva.
        _snack('No se pudo comprobar con el servidor que '
            'esta actualización sigue vigente. Revisa la '
            'conexión y toca «Instalar» de nuevo: lo '
            'descargado se conserva.');
      case ResultadoInstalacion.corrupta:
        _snack('El archivo descargado ya no coincide con '
            'el publicado y se descartó. Descarga la '
            'actualización de nuevo.');
        unawaited(_refrescar());
      case ResultadoInstalacion.sinPermiso:
        await showDialog<void>(
          context: context,
          builder: (ctx) => DialogoApp(
            titulo: 'Falta un permiso',
            iconoTitulo: Icons.install_mobile_rounded,
            contenido: const Text(
                'Android pide que permitas a esta app instalar '
                'su propia actualización. Te llevamos al ajuste: '
                'actívalo y vuelve para tocar «Instalar».'),
            acciones: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Luego'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  unawaited(_c.abrirAjustesInstalacion());
                },
                child: const Text('Ir al ajuste'),
              ),
            ],
          ),
        );
      case ResultadoInstalacion.revocada:
        _snack('Esta actualización se retiró: ya no se instala.');
        unawaited(_refrescar());
      case ResultadoInstalacion.noLista:
        _snack('Primero descarga la actualización.');
        unawaited(_refrescar());
      case ResultadoInstalacion.error:
        _snack('No se pudo abrir el instalador. Inténtalo de nuevo.');
    }
  }

  void _snack(String texto) => mostrarSnack(context, texto);

  String _textoError(String? error) {
    // DELTA (corrección N-14, que aquí nace corregida):
    // el error llega a veces como código pelado y a
    // veces como «código: detalle» (el detalle técnico
    // del descargador, p. ej. «sin_espacio: solo quedan
    // X MB») — se normaliza a la CLAVE antes de mapear,
    // y el mapa cubre las dos grafías históricas de sin
    // espacio, la renovación y los motivos delta: un
    // código sin mapear ya no cae en el genérico de
    // conexión mintiendo sobre la causa.
    final clave = (error ?? '').split(':').first.trim();
    switch (clave) {
      case 'sin_espacio':
      case 'sinEspacio':
        return 'No hay espacio suficiente en el teléfono. '
            'Libera algo de espacio y vuelve a intentarlo.';
      case 'verificacion_ilegible':
        // 1.51 · PORTE ACT (etapa 2 cura 4 + etapa 3
        // pieza 4, adaptadas): el ilegible tiene texto
        // propio y honesto — no se pudo LEER/comprobar
        // esta vez; no es que el archivo no coincida.
        // Fuera del texto de corrupción de abajo.
        return 'No se pudo comprobar el archivo esta vez '
            '(un fallo de lectura). Lo que ya bajó sigue '
            'en el teléfono: toca «Reintentar» y se '
            'comprueba de nuevo, sin bajarlo otra vez.';
      case 'verificacion_hash':
      case 'verificacion_tamano':
      case 'verificacion_paquete':
      case 'verificacion_version':
      case 'verificacion_certificado':
      case 'verificacion_sha':
      case 'sha':
        return 'El archivo que llegó no coincide con lo que se '
            'publicó, así que no se instala. Puedes '
            'intentarlo de nuevo.';
      case 'urlCaducada':
        return 'El enlace de descarga caducó. Toca «Reintentar» '
            'para pedir uno nuevo.';
      case 'renovacionFallida':
        return 'No se pudo pedir un enlace nuevo al servidor. '
            'Revisa la conexión y toca «Reintentar».';
      case MarcaCaida.wifi:
        return 'La actualización ligera no funcionó en este '
            'teléfono; se baja la versión completa.';
      case MarcaCaida.datos:
        return 'La actualización ligera no funcionó en este '
            'teléfono.';
      default:
        // Los motivos delta (MotivoDelta.*) y cualquier
        // código propio de la vía ligera caen aquí con
        // su texto: la ligera se descartó y la completa
        // es el camino.
        if (clave.startsWith('delta_') ||
            clave == MotivoDelta.shaParche ||
            clave == MotivoDelta.shaOrigen ||
            clave == MotivoDelta.noLegible ||
            clave == MotivoDelta.splits ||
            clave == MotivoDelta.errorAplicador ||
            clave == MotivoDelta.verificacionReconstruido ||
            clave == MotivoDelta.interrumpida2x) {
          return 'La actualización ligera no se pudo usar en '
              'este teléfono. Puedes bajar la versión completa.';
        }
        // A4B-17 (1.49): código desconocido o nulo — el
        // texto no prescribe un remedio de conexión que
        // puede ser mentira (sin_espacio SÍ está mapeado
        // arriba, corrección N-14).
        // 1.51 · PORTE ACT (pieza 6, PA-07 adaptada):
        // fuera también «sigue desde donde iba» del
        // error genérico — con un código desconocido no
        // se sabe si la reanudación conserva lo bajado.
        return 'La descarga se cortó. Toca «Reintentar» '
            'para intentarlo de nuevo.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Actualización de la app'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppEspacio.lg),
          children: [
            if (_cargando)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.xxl),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_oferta == null)
              _sinOferta()
            else
              _conOferta(),
            // 1.45 (ACT-GEST-APERTURA): la línea de la
            // comprobación de fondo — en curso o fallida,
            // siempre dicha; jamás un silencio que se
            // lea como «comprobado».
            // 1.47 (G147-01): mientras comprueba SIN
            // veredicto previo y sin oferta, el héroe de
            // _sinOferta ya dice «Buscando
            // actualizaciones…» — la línea no duplica el
            // estado (un solo estado visual); la línea
            // queda para el fallo (con su Reintentar) y
            // para la vista con oferta.
            if (!_cargando &&
                (_falloComprobacion ||
                    (_comprobando &&
                        (_oferta != null ||
                            _ultimaComprobacion != null)))) ...[
              const SizedBox(height: AppEspacio.lg),
              _lineaComprobacion(),
            ],
          ],
        ),
      ),
    );
  }

  /// 1.45 (ACT-GEST-APERTURA): la línea de estado de la
  /// comprobación viva de fondo.
  Widget _lineaComprobacion() {
    if (_comprobando) {
      return Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              'Comprobando si hay una versión nueva…',
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        Icon(Icons.cloud_off_rounded,
            size: 18, color: AppColores.alertaOscuro),
        const SizedBox(width: AppEspacio.sm),
        Expanded(
          child: Text(
            _falloComprobacionLocal
                ? 'No se pudo comprobar ahora: falló una '
                    'lectura del propio teléfono. Se enseña '
                    'lo último sabido.'
                : 'No se pudo comprobar ahora: el servidor no '
                    'respondió. Se enseña lo último sabido.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        ),
        TextButton(
          onPressed: () => unawaited(_comprobarEnFondo()),
          child: const Text('Reintentar'),
        ),
      ],
    );
  }

  Widget _sinOferta() {
    final comprobacion = _ultimaComprobacion;
    String dos(int n) => n.toString().padLeft(2, '0');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1.44 (enlace permanente): el estado sin oferta
        // dice «Estás al día» con la versión instalada,
        // la última comprobación y el botón de buscar —
        // hasta la 1.43 era un texto sin datos ni acción.
        // 1.47 (G147-01): el héroe SOLO afirma «Estás al
        // día» con una comprobación respondida en esta
        // sesión; mientras comprueba dice «Buscando
        // actualizaciones…» y si la comprobación falló
        // sin veredicto previo dice «Sin comprobar
        // todavía» — nunca dos estados contradictorios
        // a la vez (el «al día» junto al «comprobando»
        // era la otra cara de ACT-G146-BUSCANDO).
        Row(children: [
          if (_comprobando && comprobacion == null)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
                comprobacion == null
                    ? Icons.update_rounded
                    : Icons.verified_rounded,
                color: AppColores.textoSecundario(context)),
          const SizedBox(width: AppEspacio.sm),
          Text(
            comprobacion != null
                ? 'Estás al día'
                : _comprobando
                    ? 'Buscando actualizaciones…'
                    : 'Sin comprobar todavía',
            style: AppTexto.subtitulo
                .copyWith(color: AppColores.texto(context)),
          ),
        ]),
        const SizedBox(height: AppEspacio.sm),
        Text(
          'Versión instalada: '
          '${_versionInstalada ?? '…'}'
          '${comprobacion == null ? '' : ' · Última comprobación: '
              '${comprobacion.day}/${comprobacion.month} '
              '${dos(comprobacion.hour)}:${dos(comprobacion.minute)}'}',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: AppEspacio.sm),
        Text(
          'Cuando se publique una versión nueva de Gestión, '
          'aparecerá aquí y en la pantalla principal.',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: AppEspacio.lg),
        OutlinedButton.icon(
          // 1.45 (ACT-GEST-APERTURA): buscar de verdad —
          // hasta la 1.44 este botón solo releía el
          // contenedor en memoria (la oferta que la
          // cáscara ya conocía): nunca preguntaba al
          // servidor. Ahora corre la comprobación viva
          // de fondo, la misma de la apertura.
          onPressed: _comprobando
              ? null
              : () => unawaited(_comprobarEnFondo()),
          icon: _comprobando
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded),
          label: Text(
              _comprobando ? 'Buscando…' : 'Buscar actualizaciones'),
        ),
      ],
    );
  }

  /// 1.47 (G147-02): la velocidad como VALOR de la fila
  /// de datos del héroe, leída de la FOTO de progreso
  /// (única fuente de la pintura). 1.48 (P-GES-93): el
  /// llamador SOLO la invoca con velocidad viva en la
  /// foto — sin ella la fila entera no se pinta; el
  /// «—» queda como guarda interna inalcanzada desde
  /// la pantalla.
  String _textoVelocidad(FotoProgresoActualizacion? foto) {
    final v = foto?.bytesPorSegundo;
    if (v == null || v <= 0) return '—';
    return '~${textoTamanoActualizacion(v.round())}/s';
  }

  /// El tiempo que queda como VALOR de la fila de
  /// datos: la ETA de la foto o «—» sin base.
  String _textoQueda(FotoProgresoActualizacion? foto) {
    final eta = foto?.eta;
    return eta == null ? '—' : textoQuedan(eta);
  }

  /// El valor «bajado de total» de la fila de datos,
  /// con la regla «sin 100 % falso» de la instrucción
  /// del anillo (Fase 3.3): si el redondeo a un decimal
  /// hace que lo bajado se LEA igual que el total sin
  /// serlo, lo bajado se pinta con dos decimales —
  /// la fila y el anillo salen de los mismos números
  /// y no pueden prometer el fin antes de tiempo.
  String _textoBajadosDe(int bajados, int total) {
    final deTotal = textoTamanoActualizacion(total);
    var deBajados = textoTamanoActualizacion(bajados);
    if (bajados < total && deBajados == deTotal) {
      deBajados = _textoTamanoFino(bajados);
    }
    return '$deBajados de $deTotal';
  }

  /// El mismo formato de la casa con dos decimales,
  /// solo para desempatar la colisión de redondeo.
  String _textoTamanoFino(int bytes) {
    if (bytes < 1000) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1000).toStringAsFixed(2).replaceAll('.', ',')} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2).replaceAll('.', ',')} MB';
  }

  /// El menta de la casa según el brillo: esmeralda en
  /// oscuro, verde bosque en Modo Sol.
  Color _menta(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? AppColores.esmeralda
          : AppColores.verdeBosque;

  static String _versionCorta(String? v) {
    if (v == null || v.trim().isEmpty) return '…';
    final mas = v.indexOf('+');
    return mas >= 0 ? v.substring(0, mas) : v;
  }

  /// 1.47 (G147-02 · variante A «el anillo»): la ruta
  /// del salto que encabeza la tarjeta héroe, con el
  /// ahorro SOLO si la vía en curso es el parche y el
  /// parche es de verdad más ligero (instrucción del
  /// anillo, Fase 3.4): tras una caída a la completa
  /// la vía ya no es parche y el ahorro no se promete.
  String _rutaSalto({required bool mostrarAhorro}) {
    final oferta = _oferta!;
    final ahorro = mostrarAhorro &&
            oferta.parche != null &&
            oferta.tamanoBytes > oferta.parche!.tamanoBytes
        ? ' · Te ahorras ${textoTamanoActualizacion(oferta.tamanoBytes - oferta.parche!.tamanoBytes)}'
        : '';
    return 'Gestión ${_versionCorta(_versionInstalada)} → '
        '${_versionCorta(oferta.version)}$ahorro';
  }

  /// La paleta de la casa inyectada en el módulo
  /// portable del anillo (§6): la superficie teñida de
  /// menta sobre el fondo de tarjeta, el menta como
  /// anillo y ruta, y los textos de la casa.
  TemaTarjetaDescarga _temaHeroe() {
    final menta = _menta(context);
    final fondoTarjeta = Theme.of(context).cardTheme.color ??
        Theme.of(context).colorScheme.surface;
    return TemaTarjetaDescarga(
      superficie: Color.alphaBlend(
          menta.withValues(alpha: 0.10), fondoTarjeta),
      anillo: menta,
      texto: AppColores.texto(context),
      textoSecundario: AppColores.textoSecundario(context),
      ruta: menta,
      radioBorde: AppRadio.lg,
    );
  }

  /// El héroe de progreso: el módulo portable
  /// [TarjetaDescargaHeroe] alimentado por la FOTO
  /// única de progreso — el anillo, la fila de datos y
  /// la línea de estancamiento salen de la misma foto
  /// y no pueden contradecirse. Las opciones viven
  /// FUERA (las añade cada fase).
  Widget _heroeDesdeFoto({
    required FotoProgresoActualizacion? foto,
    required String titular,
    required String pieAnillo,
    required List<(String, String)> datos,
    String? lineaEstado,
    int? porcentajeEntero,
    bool porcentajeExplicito = false,
    bool mostrarAhorro = false,
    bool atenuado = false,
  }) {
    return TarjetaDescargaHeroe(
      datos: DatosTarjetaDescarga(
        titular: titular,
        ruta: _rutaSalto(mostrarAhorro: mostrarAhorro),
        // La fase de aplicación pasa su % explícito
        // (que puede ser null = indeterminado); el
        // resto de fases lee el de la foto.
        porcentajeEntero: porcentajeExplicito
            ? porcentajeEntero
            : foto?.porcentajeEntero,
        pieAnillo: pieAnillo,
        datos: datos,
        lineaEstado: lineaEstado,
        atenuado: atenuado,
      ),
      tema: _temaHeroe(),
    );
  }

  /// A4B-06 (1.49): la tarjeta de novedades en un solo
  /// sitio — antes duplicada antes/después del switch
  /// de fases, coordinada por una bandera.
  Widget _tarjetaNovedades(OfertaActualizacion oferta) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Novedades de la versión '
            '${oferta.version ?? oferta.versionCode}',
            style: AppTexto.subtitulo
                .copyWith(color: AppColores.texto(context)),
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(
            oferta.notes!.trim(),
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        ],
      ),
    );
  }

  /// A4B-08 (1.49): cabecera de _conOferta — titular
  /// por fase, línea de tamaño/vía ligera y, en las
  /// fases que ya deciden, la tarjeta de novedades
  /// ANTES de la acción (F2E-01).
  ({List<Widget> hijos, bool novedadesYaPintadas}) _hijosCabecera({
    required OfertaActualizacion oferta,
    required FaseDescarga fase,
    required int total,
    required String titularFase,
  }) {
    final hijos = <Widget>[
      Text(
        titularFase,
        style: AppTexto.subtitulo
            .copyWith(color: AppColores.texto(context)),
      ),
      const SizedBox(height: AppEspacio.sm),
      // DELTA (§3): con la vía ligera disponible, el
      // tamaño que manda es el del parche y el ahorro va
      // en la misma línea; sin ella, el texto de siempre.
      if (_ligera == true && oferta.parche != null)
        Text(
          'Actualización ligera: ${textoTamanoActualizacion(oferta.parche!.tamanoBytes)} '
          '(la completa serían ${textoTamanoActualizacion(total)}; te ahorras '
          '${textoTamanoActualizacion(total - oferta.parche!.tamanoBytes)}). Solo se '
          'descarga el cambio y se prepara dentro del teléfono.',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        )
      else
        Text(
          'Tamaño: ${textoTamanoActualizacion(total)}. La descarga se guarda en el '
          'teléfono: si se corta, sigue desde donde iba.',
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
      const SizedBox(height: AppEspacio.lg),
      // 1.47 (G147-02): las novedades bajan a su propia
      // tarjeta BAJO el estado (las añade el cierre de
      // _conOferta, tras el switch de fases) — en la
      // variante A el héroe manda y las novedades no
      // compiten con él en la cabecera.
    ];

    // F2E-01 (resto): las novedades, tituladas con su
    // versión, van ANTES de la acción cuando la fase ya
    // decide (lista/ofrecida/pausada): la información
    // precede al botón que la usa.
    var novedadesYaPintadas = false;
    if ((oferta.notes ?? '').trim().isNotEmpty &&
        (fase == FaseDescarga.lista ||
            fase == FaseDescarga.ofrecida ||
            fase == FaseDescarga.pausada)) {
      novedadesYaPintadas = true;
      hijos.addAll([
        _tarjetaNovedades(oferta),
        const SizedBox(height: AppEspacio.lg),
      ]);
    }

    // P3 (corrección del actualizador): mientras se
    // trabaja y la fase aún no tiene pintura propia,
    // la etapa va EN PALABRAS junto a un indicador —
    // ningún botón apagado sin texto de estado al
    // lado. `ofrecida`/`pausada` trabajando = se está
    // pidiendo el enlace (oferta, renovación, decisión
    // de vía); `parcheListo` trabajando = se está
    // comprobando el parche antes de preparar.
    if (_trabajando &&
        (fase == FaseDescarga.ofrecida ||
            fase == FaseDescarga.pausada ||
            fase == FaseDescarga.parcheListo)) {
      hijos.addAll([
        Row(children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              fase == FaseDescarga.parcheListo
                  ? 'Comprobando la actualización ligera…'
                  : 'Pidiendo el enlace…',
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
          ),
        ]),
        const SizedBox(height: AppEspacio.md),
      ]);
    }

    // 1.44 (H-21): el error de la última acción, en
    // llano y visible en cualquier fase (el detalle
    // técnico va al pie, plegado).
    if (_errorAccion != null) {
      hijos.addAll([
        Text(_errorAccion!,
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.errorTexto(context))),
        const SizedBox(height: AppEspacio.md),
      ]);
    }

    return (hijos: hijos, novedadesYaPintadas: novedadesYaPintadas);
  }

  Widget _conOferta() {
    final oferta = _oferta!;
    final estado = _estado;
    final fase = estado?.fase ?? FaseDescarga.ofrecida;
    final descargados = estado?.downloadedBytes ?? 0;
    final total = oferta.tamanoBytes;
    // 1.47 (G147-02 · foto única de progreso): la foto
    // de ESTE estado — el anillo, la fila de datos y la
    // línea de estancamiento de las fases con progreso
    // salen de ella, calculada sobre la misma
    // instancia que alimenta el estimador.
    final foto = estado == null
        ? null
        : FotoProgresoActualizacion.desde(
            estado: estado,
            estimador: _estimador,
            ahora: DateTime.now(), // ironbody-allow:datetime-now reloj del estimador de descarga: solo mide estancamiento/velocidad contra marcas del mismo reloj en sesión; no es lógica ni payload
            progresoAplicacion: _c.progresoAplicacionEnCurso,
          );
    // F2E-01 (resto): la cabecera se deriva de la fase —
    // en revocada no promete «disponible», en lista no
    // habla de descargar y en curso habla de actualizar.
    final titularFase = switch (fase) {
      FaseDescarga.revocada =>
        'Versión ${oferta.version ?? oferta.versionCode} retirada',
      FaseDescarga.lista =>
        'Versión ${oferta.version ?? oferta.versionCode} lista para instalar',
      FaseDescarga.descargando ||
      FaseDescarga.aplicando ||
      FaseDescarga.verificando =>
        'Actualizando a la versión ${oferta.version ?? oferta.versionCode}',
      FaseDescarga.error =>
        'La actualización a la versión ${oferta.version ?? oferta.versionCode} se detuvo',
      _ =>
        'Versión ${oferta.version ?? oferta.versionCode} disponible',
    };
    // A4B-08 (1.49): la cabecera (titular, tamaño y las
    // novedades previas a la acción) vive en su propio
    // método; _conOferta conserva el switch de fases.
    final cabecera = _hijosCabecera(
      oferta: oferta,
      fase: fase,
      total: total,
      titularFase: titularFase,
    );
    final hijos = cabecera.hijos;
    final novedadesYaPintadas = cabecera.novedadesYaPintadas;

    switch (fase) {
      case FaseDescarga.ofrecida:
      case FaseDescarga.pausada:
        // DELTA: la caída en datos móviles pregunta con
        // el tamaño REAL antes de bajar la completa
        // (decisión de Jc): dos botones con la respuesta,
        // nada arranca solo.
        if (estado?.ultimoError == MarcaCaida.datos) {
          hijos.addAll([
            Text(
              'La actualización ligera no funcionó en este '
              'teléfono. La versión completa es de '
              '${textoTamanoActualizacion(total)}. ¿Descargarla ahora con '
              'tus datos?',
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.texto(context)),
            ),
            const SizedBox(height: AppEspacio.md),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Descargar solo con Wi-Fi'),
              value: _wifiOnly,
              onChanged: _trabajando
                  ? null
                  : (v) => setState(() => _wifiOnly = v),
            ),
            const SizedBox(height: AppEspacio.sm),
            FilledButton.icon(
              onPressed: _trabajando
                  ? null
                  : () {
                      // «Ahora con tus datos»: la pasada
                      // va SIN la guarda de solo-Wi-Fi,
                      // aunque el interruptor la tuviera.
                      setState(() => _wifiOnly = false);
                      unawaited(_descargar(forzarCompleta: true));
                    },
              icon: const Icon(Icons.download_rounded),
              label: Text('Descargar ahora '
                  '(${textoTamanoActualizacion(total)})'),
            ),
            const SizedBox(height: AppEspacio.sm),
            OutlinedButton(
              onPressed: _trabajando
                  ? null
                  : () {
                      // F2E-02: «Esperar al Wi-Fi» ESPERA:
                      // activa la guarda y no descarga nada.
                      setState(() => _wifiOnly = true);
                      _snack('Queda esperando al Wi-Fi: '
                          'la descarga seguirá solo con Wi-Fi.');
                    },
              child: const Text('Esperar al Wi-Fi'),
            ),
          ]);
          break;
        }
        hijos.addAll([
          // 1.44 (H-21): la pausa pinta los contadores
          // de SU vía — con la ligera pausada, hasta la
          // 1.43 se pintaban los de la completa (0 de
          // 107 MB con el parche a medias en disco).
          // 1.47 (G147-02 · variante A): la pausa entra
          // en la tarjeta héroe — el anillo amanece FIJO
          // en el % persistido (sin barrer desde 0),
          // atenuado, con velocidad y ETA en «—» (sin
          // muestras vivas no se inventan cifras).
          if (fase == FaseDescarga.pausada) ...[
            // La foto trae los contadores DE LA VÍA
            // (H-21): con la ligera pausada, el anillo
            // amanece fijo en su % persistido.
            _heroeDesdeFoto(
              foto: foto,
              titular: 'Descarga en pausa',
              pieAnillo: 'en pausa',
              atenuado: true,
              mostrarAhorro: estado?.via == ViaDescarga.parche,
              // 1.48 (P-GES-93 · B08-P16): datos SOLO
              // cuando existen — en pausa no hay
              // velocidad ni ETA vivas: sus filas no se
              // pintan (fuera los «—»), y «Descargado»
              // solo con un total real (fuera el
              // «0 B de 0 B»).
              datos: [
                if ((foto?.total ?? 0) > 0)
                  (
                    'Descargado',
                    _textoBajadosDe(foto?.bajados ?? 0, foto?.total ?? 0)
                  ),
              ],
            ),
            const SizedBox(height: AppEspacio.md),
          ],
          // 1.54 (H3): la pausa por Wi-Fi dice su causa bajo
          // el héroe — antes la tarjeta quedaba «en pausa»
          // sin decir por qué.
          if (pausaPorWifi(estado))
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                textoPausaPorWifi,
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
          if (estado?.ultimoError == MarcaCaida.wifi)
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                'La actualización ligera no funcionó en este '
                'teléfono; se baja la versión completa.',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
          // 1.51 · PORTE ACT (etapa 3 pieza 4, adaptada):
          // la pausa por ilegible dice su causa — el
          // controlador la emite en `pausada` y la tarjeta
          // no debe dejarla en la pausa genérica.
          if (estado?.ultimoError == 'verificacion_ilegible')
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                'No se pudo comprobar lo bajado esta vez '
                '(un fallo de lectura). Sigue entero en el '
                'teléfono: al seguir, se comprueba de nuevo '
                'sin bajarlo otra vez.',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Descargar solo con Wi-Fi'),
            value: _wifiOnly,
            onChanged: _trabajando
                ? null
                : (v) {
                    setState(() => _wifiOnly = v);
                    // 1.54 (H3): apagar el interruptor con la
                    // descarga pausada POR WI-FI la reanuda en
                    // la misma pantalla — antes había que
                    // salir y volver a entrar.
                    if (v == false &&
                        fase == FaseDescarga.pausada &&
                        pausaPorWifi(estado)) {
                      unawaited(_descargar());
                    }
                  },
          ),
          const SizedBox(height: AppEspacio.md),
          // DELTA (§3): UN botón primario — el ligero con
          // su tamaño cuando la vía está disponible, con
          // el subtítulo del respaldo — y la completa
          // como secundaria discreta debajo.
          if (_ligera == true && oferta.parche != null) ...[
            FilledButton.icon(
              onPressed: _trabajando ? null : () => _descargar(),
              icon: const Icon(Icons.download_rounded),
              label: Text('Descargar actualización ligera '
                  '(${textoTamanoActualizacion(oferta.parche!.tamanoBytes)})'),
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Si la ligera no sirve en este teléfono, la app '
              'baja la completa sola con Wi-Fi y pregunta antes '
              'con datos.',
              style: AppTexto.metadato
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
            const SizedBox(height: AppEspacio.sm),
            TextButton(
              onPressed: _trabajando
                  ? null
                  : () => _descargar(forzarCompleta: true),
              child: Text(
                  'Descargar la completa (${textoTamanoActualizacion(total)})'),
            ),
          ] else
            FilledButton.icon(
              onPressed: _trabajando ? null : () => _descargar(),
              icon: const Icon(Icons.download_rounded),
              label: Text(fase == FaseDescarga.pausada
                  ? 'Seguir descargando'
                  : 'Descargar actualización'),
            ),
          if (fase == FaseDescarga.pausada) ...[
            const SizedBox(height: AppEspacio.sm),
            OutlinedButton.icon(
              onPressed: _trabajando
                  ? null
                  : () {
                      _c.cancelarDescarga();
                      unawaited(_refrescar());
                    },
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Descartar lo descargado'),
            ),
          ],
        ]);
      case FaseDescarga.descargando:
        final esParche = estado?.via == ViaDescarga.parche;
        final bajados = esParche
            ? (estado?.parcheDownloadedBytes ?? 0)
            : descargados;
        final totalVia = esParche
            ? (estado?.parcheSizeBytes ?? oferta.parche?.tamanoBytes ?? 0)
            : total;
        // 1.47 (G147-02 · variante A «el anillo», elegida
        // por Jc el 2026-12-05): la descarga deja la
        // columna plana — tarjeta héroe teñida de menta
        // con el titular de fase, la ruta del salto y el
        // ahorro; el ANILLO grande con la cifra dentro
        // como único protagonista; la fila de datos con
        // etiquetas bajo una regla; y las opciones FUERA
        // de la tarjeta, a ancho completo (Pausar lleno
        // en menta, Cancelar en contorno). La cifra del
        // anillo es el % REAL de la vía: muere la escala
        // mezclada de FLU-2 (la ligera se leía como
        // 80 %), que era parte de la cazada de Jc.
        // A-08 sigue: con la cancelación pedida, el
        // titular lo dice («Cancelando…»).
        hijos.addAll([
          _heroeDesdeFoto(
            foto: foto,
            titular: _cancelando
                ? 'Cancelando…'
                : esParche
                    ? 'Descargando el parche'
                    : 'Descargando la actualización',
            pieAnillo: 'descargado',
            mostrarAhorro: esParche,
            // 1.48 (P-GES-93 · B08-P16): cada dato entra
            // SOLO si la foto lo trae — sin velocidad
            // viva no hay fila «Velocidad —», sin ETA no
            // hay «Queda —», y sin total no hay
            // «0 B de 0 B».
            datos: [
              if ((foto?.total ?? totalVia) > 0)
                (
                  'Descargado',
                  _textoBajadosDe(foto?.bajados ?? bajados,
                      foto?.total ?? totalVia)
                ),
              if (foto?.bytesPorSegundo != null &&
                  foto!.bytesPorSegundo! > 0)
                ('Velocidad', _textoVelocidad(foto)),
              if (foto?.eta != null) ('Queda', _textoQueda(foto)),
            ],
            lineaEstado: foto?.redEstancada == true
                ? 'Esperando respuesta de la red…'
                : null,
          ),
          const SizedBox(height: AppEspacio.md),
          FilledButton.icon(
            onPressed: _cancelando ? null : () => _c.pausar(),
            icon: const Icon(Icons.pause_rounded),
            label: const Text('Pausar'),
          ),
          const SizedBox(height: AppEspacio.sm),
          // P5: Cancelar operativo también durante la
          // descarga del parche (con P2 la fase
          // `descargando` ya es alcanzable en esa vía):
          // corta la pasada y vuelve a la oferta con el
          // parcial a salvo.
          OutlinedButton.icon(
            onPressed: _cancelando
                ? null
                : () {
                    setState(() => _cancelando = true);
                    _c.cancelarDescarga();
                  },
            icon: const Icon(Icons.close_rounded),
            label: const Text('Cancelar'),
          ),
        ]);
      case FaseDescarga.parcheListo:
        hijos.addAll([
          // 1.51 · PORTE ACT (etapa 3 pieza 4, adaptada):
          // si se llegó aquí desde un ilegible del
          // reconstruido, la causa se dice antes que la
          // invitación a preparar.
          if (estado?.ultimoError == 'verificacion_ilegible')
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                'La comprobación anterior no se pudo leer '
                'hasta el final (un fallo de lectura). El '
                'parche sigue entero: al preparar, se '
                'comprueba de nuevo.',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
          Text(
            'La actualización ligera ya está en el teléfono. '
            'Ahora se prepara la versión nueva aquí dentro: '
            'no consume datos.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: AppEspacio.md),
          FilledButton.icon(
            onPressed: _trabajando ? null : _aplicar,
            icon: const Icon(Icons.build_rounded),
            label: Text((estado?.intentosAplicacion ?? 0) > 0
                ? 'Seguir preparando'
                : 'Preparar la actualización'),
          ),
        ]);
      case FaseDescarga.aplicando:
        final progreso = _c.progresoAplicacionEnCurso;
        // 1.47 (G147-02): la preparación comparte el
        // héroe de la variante A — el anillo mide ESTA
        // fase (la preparación, 0-100 de sí misma), sin
        // tramos de una escala mezclada. Sin cifra del
        // nativo aún, el anillo gira indeterminado.
        hijos.addAll([
          _heroeDesdeFoto(
            foto: foto,
            titular: 'Preparando la actualización',
            // El % de ESTA fase es el del aplicador, no
            // el de la descarga (explícito: null aquí
            // significa indeterminado, no «el de la
            // foto»).
            porcentajeEntero: progreso == null
                ? null
                : (progreso * 100).round().clamp(0, 100),
            porcentajeExplicito: true,
            pieAnillo: 'preparado',
            mostrarAhorro: estado?.via == ViaDescarga.parche,
            datos: const [],
            lineaEstado:
                'Todo pasa dentro del teléfono: no consume datos.',
          ),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            onPressed: () => _c.cancelarAplicacion(),
            icon: const Icon(Icons.close_rounded),
            label: const Text('Cancelar preparación'),
          ),
        ]);
      case FaseDescarga.verificando:
        hijos.addAll([
          // 1.47 (G147-02): fuera la barra al 96 % de la
          // escala mezclada de FLU-2 — la fase se dice
          // con su fila de siempre (indicador + texto).
          const Row(children: [
            CircularProgressIndicator(),
            SizedBox(width: AppEspacio.md),
            Expanded(
                child: Text('Comprobando que el archivo es '
                    'exactamente el que se publicó…')),
          ]),
        ]);
      case FaseDescarga.lista:
        hijos.addAll([
          Text(
            'Ya está descargada y comprobada. Al instalar, '
            'Android pedirá confirmación: es el último paso.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: AppEspacio.md),
          FilledButton.icon(
            onPressed: _instalando ? null : _instalar,
            icon: const Icon(Icons.system_update_rounded),
            label: const Text('Instalar'),
          ),
          // §F: la etapa del toque, en palabras, desde el
          // primer instante (comprobación + huella).
          if (_instalando) ...[
            const SizedBox(height: AppEspacio.sm),
            Row(children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(
                  _etapaInstalar ?? 'Comprobando la actualización…',
                  style: AppTexto.cuerpo.copyWith(
                      color: AppColores.textoSecundario(context)),
                ),
              ),
            ]),
          ],
        ]);
      case FaseDescarga.error:
        hijos.addAll([
          Text(_textoError(estado?.ultimoError),
              style: AppTexto.cuerpo.copyWith(
                  color: AppColores.errorTexto(context))),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            onPressed: _trabajando ? null : () => _descargar(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Reintentar'),
          ),
        ]);
      case FaseDescarga.revocada:
        hijos.add(
          Text(
            'Esta actualización se retiró: ya no se puede '
            'instalar.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        );
    }

    // 1.44 (§D) + 1.47 (G147-02): las novedades de ESTA
    // versión, desde el campo `notes` que el servidor
    // publica con la release — la misma fuente que
    // alimentará el «Qué hay de nuevo» tras actualizar
    // — en su PROPIA tarjeta bajo el estado, como manda
    // la variante A (hasta la 1.46 iban como texto
    // plano en la cabecera, compitiendo con la fase).
    if ((oferta.notes ?? '').trim().isNotEmpty &&
        !novedadesYaPintadas) {
      hijos.addAll([
        const SizedBox(height: AppEspacio.lg),
        _tarjetaNovedades(oferta),
      ]);
    }

    hijos.addAll([
      const SizedBox(height: AppEspacio.xl),
      _comoFunciona(),
      const SizedBox(height: AppEspacio.md),
      _notaRespaldo(),
      // 1.44 (H-21): el pie técnico, plegado — lo que el
      // soporte necesita (fase, error crudo, sello de
      // frescura) sin ocupar la pantalla.
      if (estado != null) ...[
        const SizedBox(height: AppEspacio.md),
        _pieTecnico(estado),
      ],
    ]);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: hijos);
  }

  /// El detalle técnico de la actualización, plegado:
  /// fase, último error en crudo, detalle de la última
  /// acción de la pantalla y cuándo se escribió el
  /// estado por última vez (con H-08, el sello es el de
  /// la ÚLTIMA escritura, no el de la primera).
  Widget _pieTecnico(EstadoDescarga estado) {
    final lineas = <String>[
      'Fase: ${estado.fase.name}',
      if (estado.ultimoError != null)
        'Último error: ${estado.ultimoError}',
      if (_detalleAccion != null) 'Detalle: $_detalleAccion',
      'Release: ${estado.releaseId} · versión ${estado.versionCode}',
      'Descargado: ${textoTamanoActualizacion(estado.downloadedBytes)} de '
          '${textoTamanoActualizacion(estado.sizeBytes)}'
          '${estado.via == ViaDescarga.parche ? ' · parche: ${textoTamanoActualizacion(estado.parcheDownloadedBytes)} de ${textoTamanoActualizacion(estado.parcheSizeBytes)}' : ''}',
      if (estado.actualizadoEn != null)
        'Estado guardado: ${estado.actualizadoEn!.day}/'
            '${estado.actualizadoEn!.month}/${estado.actualizadoEn!.year} '
            '${estado.actualizadoEn!.hour.toString().padLeft(2, '0')}:'
            '${estado.actualizadoEn!.minute.toString().padLeft(2, '0')}',
    ];
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Detalle técnico'),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SelectableText(
            lineas.join('\n'),
            style: AppTexto.metadato
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _copiarDiagnostico(estado),
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copiar diagnóstico'),
          ),
        ),
      ],
    );
  }

  /// 1.45 · §B (porte de la canónica): el diagnóstico
  /// en un toque — estado persistido + los eventos de
  /// telemetría drenados — para pegarlo en el mensaje
  /// al soporte sin dictar códigos por teléfono.
  Future<void> _copiarDiagnostico(EstadoDescarga estado) async {
    // A4B-18 (1.49): se LEE sin drenar y solo se drena
    // tras copiar con éxito — antes, si la copia
    // fallaba, los eventos ya drenados se perdían y el
    // reintento copiaba un diagnóstico vacío.
    final eventos = await _c.telemetria.leerEventos();
    final texto = StringBuffer()
      ..writeln('Gestión ${_versionInstalada ?? ''}')
      ..writeln('Fase: ${estado.fase.name}')
      ..writeln('Vía: ${estado.via.name}')
      ..writeln('Error: ${estado.ultimoError ?? '—'}')
      ..writeln('Release: ${estado.releaseId}')
      ..writeln('Bytes: ${estado.downloadedBytes}/${estado.sizeBytes}'
          ' · parche: ${estado.parcheDownloadedBytes}/'
          '${estado.parcheSizeBytes}')
      ..writeln('Eventos: ${eventos.length}');
    for (final e in eventos) {
      texto.writeln('- $e');
    }
    try {
      await Clipboard.setData(ClipboardData(text: texto.toString()));
    } catch (_) {
      if (!mounted) return;
      _snack('No se pudo copiar el diagnóstico. Inténtalo de nuevo.');
      return;
    }
    await _c.telemetria.drenar();
    if (!mounted) return;
    _snack('Diagnóstico copiado: pégalo en el mensaje al soporte.');
  }

  /// «Cómo funciona», plegado: la explicación corta del
  /// flujo, sin ocupar la pantalla hasta que se pide.
  Widget _comoFunciona() {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Cómo funciona'),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'La app descarga la actualización aquí dentro, la '
            'comprueba contra lo publicado y al final Android '
            'pide confirmación para instalarla encima: no se '
            'pierde ningún dato ni la sesión. Con la '
            'actualización ligera solo baja el cambio (mucho '
            'menos que la app entera) y el teléfono prepara '
            'la versión nueva sin gastar más datos. Si algo '
            'falla a mitad, lo bajado se conserva y la '
            'descarga sigue desde donde iba.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
        ),
      ],
    );
  }

  /// La nota del respaldo: el de verdad — si la vía
  /// ligera falla, la propia app ofrece la descarga
  /// completa en esta misma pantalla. (1.45, PAN-1 «pie
  /// falso eliminado» + decisión de Jc 2026-12-04: las
  /// actualizaciones llegan por parche dentro de la
  /// app; el ZIP quedó solo para la primera instalación
  /// y ya no se promete aquí.)
  Widget _notaRespaldo() {
    return Text(
      'Si la descarga desde aquí falla, la app te ofrece '
      'la descarga completa en esta misma pantalla.',
      style: AppTexto.metadato
          .copyWith(color: AppColores.textoSecundario(context)),
    );
  }
}
