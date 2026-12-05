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
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../actualizacion_app.dart';
import '../actualizacion_textos.dart';
import '../actualizador_controlador.dart';
import '../actualizador_estado.dart';
import '../actualizador_fuente.dart';
import '../actualizador_telemetria.dart';
import '../estimador_descarga.dart';
import '../version_app.dart';
import '../version_aviso.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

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
Future<void> abrirActualizarApp(
  BuildContext context, {
  OfertaActualizacion? oferta,
  VeredictoVersionGestion? veredicto,
}) async {
  final gestor = GestorSesionActualizacion.instancia;
  final controlador =
      await gestor.obtener(oferta: oferta ?? gestor.ofertaConocida);
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ActualizarAppScreen(
        controlador: controlador,
        veredicto: veredicto,
      ),
    ),
  );
}

class ActualizarAppScreen extends StatefulWidget {
  final ActualizadorControlador controlador;
  final VeredictoVersionGestion? veredicto;

  const ActualizarAppScreen({
    super.key,
    required this.controlador,
    this.veredicto,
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
  int _ultimosBytesVistos = -1;
  DateTime? _ultimoAvanceEn;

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
    await _refrescar();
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
    });
    final d = await FuenteActualizacionRemota().descubrir();
    if (!mounted) return;
    if (!d.respondio) {
      setState(() {
        _comprobando = false;
        _falloComprobacion = true;
      });
      return;
    }
    await GestorSesionActualizacion.instancia
        .obtener(oferta: d.oferta);
    await _refrescar();
    if (!mounted) return;
    setState(() {
      _comprobando = false;
      _ultimaComprobacion = DateTime.now();
    });
  }

  void _evaluarLigera() {
    final oferta = _oferta;
    if (oferta == null || oferta.parche == null) {
      _ligera = false;
      return;
    }
    if (_ligeraDeRelease == oferta.releaseId && _ligera != null) return;
    _ligeraDeRelease = oferta.releaseId;
    esLigeraDisponibleAhora(oferta).then((v) {
      if (mounted) setState(() => _ligera = v);
    }).catchError((_) {
      if (mounted) setState(() => _ligera = false);
    });
  }

  @override
  void dispose() {
    _sondeo?.cancel();
    super.dispose();
  }

  /// Alimenta el estimador con la foto persistida: la
  /// clave (release + vía) reinicia la ventana cuando la
  /// descarga que se mide ya no es la misma; el avance
  /// de bytes alimenta la línea de estancamiento.
  void _alimentarEstimador(EstadoDescarga? estado) {
    if (estado == null || estado.fase != FaseDescarga.descargando) {
      return;
    }
    final clave = '${estado.releaseId}/${estado.via.name}';
    if (_claveEstimador != clave) {
      _claveEstimador = clave;
      _estimador.reiniciar();
      _ultimosBytesVistos = -1;
      _ultimoAvanceEn = null;
    }
    final esParche = estado.via == ViaDescarga.parche;
    final bytes = esParche
        ? estado.parcheDownloadedBytes
        : estado.downloadedBytes;
    _estimador.registrar(DateTime.now(), bytes);
    if (bytes != _ultimosBytesVistos) {
      _ultimosBytesVistos = bytes;
      _ultimoAvanceEn = DateTime.now();
    }
  }

  Future<void> _refrescar() async {
    final estado = await _c.refrescar();
    _alimentarEstimador(estado);
    _versionInstalada ??= await VersionApp.leer();
    if (!mounted) return;
    setState(() {
      _estado = estado;
      _cargando = false;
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
    }
    _evaluarLigera();
  }

  Future<void> _descargar({bool forzarCompleta = false}) async {
    setState(() {
      _trabajando = true;
      _errorAccion = null;
      _detalleAccion = null;
    });
    _sondeo?.cancel();
    _sondeo = Timer.periodic(const Duration(milliseconds: 700),
        (_) => unawaited(_refrescarSuave()));
    try {
      final estado = await _c.descargarOReanudar(
          wifiOnly: _wifiOnly, forzarCompleta: forzarCompleta);
      if (!mounted) return;
      setState(() => _estado = estado);
    } catch (e) {
      // 1.44 (H-21): la acción ya no muere en silencio:
      // error en llano en la pantalla y detalle al pie.
      if (!mounted) return;
      setState(() {
        _errorAccion = 'La descarga no se pudo completar. '
            'Revisa la conexión y toca «Reintentar»: sigue '
            'desde donde iba.';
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

  /// DELTA: la preparación del parche (fase parcheListo
  /// → aplicando → lista). El progreso real llega del
  /// puente por el getter del controlador; el sondeo lo
  /// repinta.
  Future<void> _aplicar() async {
    setState(() {
      _trabajando = true;
      _errorAccion = null;
      _detalleAccion = null;
    });
    _sondeo?.cancel();
    _sondeo = Timer.periodic(const Duration(milliseconds: 700),
        (_) => unawaited(_refrescarSuave()));
    try {
      final estado = await _c.aplicarParche();
      if (!mounted) return;
      setState(() => _estado = estado);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorAccion = 'La preparación no se pudo '
            'completar. Toca «Preparar la actualización» '
            'para intentarlo de nuevo.';
        _detalleAccion = e.toString();
      });
    } finally {
      _sondeo?.cancel();
      if (mounted) setState(() => _trabajando = false);
    }
    _evaluarLigera();
  }

  Future<void> _refrescarSuave() async {
    // SOLO lectura: refrescar() reconcilia (recorta el
    // parcial a lo persistido) y corrompería la pasada
    // en curso; el sondeo durante la descarga lee el
    // estado que el propio descargador va persistiendo.
    final estado = await _c.estadoPersistido();
    if (!mounted || estado == null) return;
    _alimentarEstimador(estado);
    setState(() => _estado = estado);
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
              TextButton(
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
      case 'verificacion_hash':
      case 'verificacion_tamano':
      case 'verificacion_paquete':
      case 'verificacion_version':
      case 'verificacion_certificado':
      case 'verificacion_ilegible':
      case 'verificacion_sha':
      case 'sha':
        return 'El archivo que llegó no coincide con lo que se '
            'publicó, así que NO se instala. Puedes '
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
        return 'La descarga se cortó. Revisa la conexión y '
            'toca «Reintentar»: sigue desde donde iba.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(context, 'Actualización de la app'),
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
            if (!_cargando && (_comprobando || _falloComprobacion)) ...[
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
          Text(
            'Comprobando si hay una versión nueva…',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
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
            'No se pudo comprobar ahora: el servidor no '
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
        Row(children: [
          Icon(Icons.verified_rounded,
              color: AppColores.textoSecundario(context)),
          const SizedBox(width: AppEspacio.sm),
          Text(
            'Estás al día',
            style: AppTexto.subtitulo
                .copyWith(color: AppColores.texto(context)),
          ),
        ]),
        const SizedBox(height: AppEspacio.sm),
        Text(
          'Versión instalada: '
          '${_versionInstalada ?? '…'}'
          '${comprobacion == null ? '' : ' · Última comprobación: '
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
        const SizedBox(height: AppEspacio.lg),
        _notaRespaldo(),
      ],
    );
  }

  /// La línea de velocidad/ETA (§B/FLU-4): cifra solo
  /// cuando el estimador tiene base (lapso mínimo 2 s);
  /// si la velocidad es cero o no hay avance desde hace
  /// 5 s (RF-07, solo presentación), lo dice en llano
  /// en vez de callar.
  Widget _lineaVelocidad(int restantes) {
    final avance = _ultimoAvanceEn;
    final estancada = avance != null &&
        DateTime.now().difference(avance) >=
            const Duration(seconds: 5);
    final v = _estimador.bytesPorSegundo();
    if (v == null && !estancada) return const SizedBox.shrink();
    if (estancada || v == null || v <= 0) {
      return Padding(
        padding: const EdgeInsets.only(top: AppEspacio.xs),
        child: Text('Esperando respuesta de la red…',
            style: AppTexto.cuerpo.copyWith(
                color: AppColores.textoSecundario(context))),
      );
    }
    final eta = _estimador.etaPara(restantes);
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.xs),
      child: Text(
        '~${textoTamanoActualizacion(v.round())}/s'
        '${eta == null ? '' : ' · ${textoQuedan(eta)}'}',
        style: AppTexto.cuerpo.copyWith(
            color: AppColores.textoSecundario(context)),
      ),
    );
  }

  Widget _conOferta() {
    final oferta = _oferta!;
    final estado = _estado;
    final fase = estado?.fase ?? FaseDescarga.ofrecida;
    final descargados = estado?.downloadedBytes ?? 0;
    final total = oferta.tamanoBytes;
    final hijos = <Widget>[
      Text(
        'Versión ${oferta.version ?? oferta.versionCode} disponible',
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
      // 1.44 (§D): las novedades de ESTA versión, ANTES
      // de descargar, desde el campo `notes` que el
      // servidor publica con la release — la misma
      // fuente que alimentará el «Qué hay de nuevo»
      // tras actualizar. Hasta la 1.43 la pantalla las
      // excluía por diseño y el tamaño era lo único que
      // se sabía de la versión antes de bajarla.
      if ((oferta.notes ?? '').trim().isNotEmpty) ...[
        Text(
          'Novedades de esta versión',
          style: AppTexto.subtitulo
              .copyWith(color: AppColores.texto(context)),
        ),
        const SizedBox(height: AppEspacio.sm),
        Text(
          oferta.notes!.trim(),
          style: AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: AppEspacio.lg),
      ],
    ];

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
              label: const Text('Descargar ahora'),
            ),
            const SizedBox(height: AppEspacio.sm),
            OutlinedButton(
              onPressed: _trabajando
                  ? null
                  : () {
                      setState(() => _wifiOnly = true);
                      unawaited(_descargar(forzarCompleta: true));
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
          if (fase == FaseDescarga.pausada)
            Text('Descarga en pausa: '
                '${textoTamanoActualizacion(estado?.via == ViaDescarga.parche ? (estado?.parcheDownloadedBytes ?? 0) : descargados)} de '
                '${textoTamanoActualizacion(estado?.via == ViaDescarga.parche ? (estado?.parcheSizeBytes ?? oferta.parche?.tamanoBytes ?? 0) : total)}.'),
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
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Descargar solo con Wi-Fi'),
            value: _wifiOnly,
            onChanged: _trabajando
                ? null
                : (v) => setState(() => _wifiOnly = v),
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
        ]);
      case FaseDescarga.descargando:
        final esParche = estado?.via == ViaDescarga.parche;
        final bajados = esParche
            ? (estado?.parcheDownloadedBytes ?? 0)
            : descargados;
        final totalVia = esParche
            ? (estado?.parcheSizeBytes ?? oferta.parche?.tamanoBytes ?? 0)
            : total;
        hijos.addAll([
          // P3: la etapa en palabras en AMBAS vías (la
          // completa tampoco quedaba muda de texto).
          // A-08: con la cancelación pedida, la etapa lo
          // dice («Cancelando…») aunque el motor tarde
          // en honrarla con la red muda.
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Text(
                _cancelando
                    ? 'Cancelando…'
                    : esParche
                        ? 'Descargando la actualización ligera…'
                        : 'Descargando la actualización…',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.textoSecundario(context))),
          ),
          // 1.45 · FLU-2 (RF-01) + FLU-3: UNA sola
          // escala para todo el viaje — la ligera
          // ocupa 0-80 % (la preparación cierra el
          // 80-100) y la completa 0-96 % (la
          // comprobación cierra el 96-100) — pintada
          // por la barra fluida, que interpola SOLO
          // hacia el último valor real persistido.
          Builder(builder: (_) {
            final real = totalVia > 0 ? bajados / totalVia : 0.0;
            final escala = esParche ? real * 0.8 : real * 0.96;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${(escala * 100).floor()} %',
                  style: AppTexto.subtitulo.copyWith(
                    color: AppColores.texto(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: AppEspacio.sm),
                _BarraFluida(fraccion: escala),
              ],
            );
          }),
          const SizedBox(height: AppEspacio.sm),
          Text('${textoTamanoActualizacion(bajados)} de '
              '${textoTamanoActualizacion(totalVia)}'),
          _lineaVelocidad(totalVia - bajados),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            onPressed: () => _c.pausar(),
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
        hijos.addAll([
          // 1.45 · FLU-2 (RF-01): en la vía ligera la
          // preparación ocupa el tramo 80-100 de la
          // misma escala; la barra no vuelve a cero.
          if (estado?.via == ViaDescarga.parche)
            _BarraFluida(
                fraccion: 0.8 + 0.2 * (progreso ?? 0))
          else
            LinearProgressIndicator(value: progreso),
          const SizedBox(height: AppEspacio.sm),
          Text(progreso == null
              ? 'Preparando la actualización…'
              : 'Preparando la actualización… '
                  '${(progreso * 100).round()} %'),
          const SizedBox(height: AppEspacio.sm),
          Text(
            'Todo pasa dentro del teléfono: no consume datos.',
            style: AppTexto.cuerpo
                .copyWith(color: AppColores.textoSecundario(context)),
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
          // 1.45 · FLU-2 (RF-01): la comprobación de la
          // vía completa sostiene el 96 % de la escala
          // (el 100 llega con la fase `lista`).
          if (estado?.via != ViaDescarga.parche) ...[
            const _BarraFluida(fraccion: 0.96),
            const SizedBox(height: AppEspacio.sm),
          ],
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
      'Descargado: ${estado.downloadedBytes} de '
          '${estado.sizeBytes} bytes'
          '${estado.via == ViaDescarga.parche ? ' · parche: ${estado.parcheDownloadedBytes} de ${estado.parcheSizeBytes} bytes' : ''}',
      if (estado.actualizadoEn != null)
        'Estado guardado: ${estado.actualizadoEn!.toLocal()}',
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
    final eventos = await _c.telemetria.drenar();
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
    await Clipboard.setData(ClipboardData(text: texto.toString()));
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

/// 1.45 · FLU-3 (porte del contrato de la canónica): la
/// barra fluida del viaje de actualización. Un Ticker
/// interpola la fracción pintada hacia la última
/// fracción REAL persistida con constante de tiempo
/// τ = 0,22 s — jamás más allá del valor real (RF-07:
/// no se inventa avance) —, nunca retrocede dentro de
/// la misma sesión de pantalla, arranca en el valor
/// actual (sin barrido desde cero) y el Ticker se
/// detiene al converger.
class _BarraFluida extends StatefulWidget {
  final double fraccion;
  const _BarraFluida({required this.fraccion});

  @override
  State<_BarraFluida> createState() => _BarraFluidaState();
}

class _BarraFluidaState extends State<_BarraFluida>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _mostrada = 0;
  Duration _ultimoTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _mostrada = widget.fraccion.clamp(0.0, 1.0);
    _ticker = createTicker(_alTick)..start();
  }

  void _alTick(Duration t) {
    final dt = _ultimoTick == Duration.zero
        ? 0.0
        : (t - _ultimoTick).inMicroseconds / 1e6;
    _ultimoTick = t;
    final objetivo = widget.fraccion.clamp(0.0, 1.0);
    if (objetivo <= _mostrada) {
      // Monotonicidad: nunca retrocede; si el objetivo
      // ya se alcanzó, el Ticker descansa.
      if (objetivo == _mostrada) _ticker.stop();
      return;
    }
    if (!_ticker.isActive) _ticker.start();
    // Acercamiento exponencial con τ = 0,22 s.
    final k = dt <= 0 ? 0.0 : 1 - math.exp(-dt / 0.22);
    var nueva = _mostrada + (objetivo - _mostrada) * k;
    if (objetivo - nueva < 0.001) nueva = objetivo;
    if (nueva != _mostrada) {
      setState(() => _mostrada = nueva);
    }
    if (nueva >= objetivo) _ticker.stop();
  }

  @override
  void didUpdateWidget(_BarraFluida vieja) {
    super.didUpdateWidget(vieja);
    if (widget.fraccion > _mostrada && !_ticker.isActive) {
      _ultimoTick = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: _mostrada,
      minHeight: 8,
      borderRadius: BorderRadius.circular(4),
    );
  }
}
