// lib/actualizador_controlador.dart (Gestion)
// PORTE 1.43 (espec de adaptacion del actualizador delta):
// el controlador del receptor, trasplantado del de
// Clientes 1.3 con las adaptaciones adjudicadas:
//
// - SIN guarda de entreno (adaptacion 3): Gestion no
//   tiene sesion larga equivalente y no se inventa una
//   guarda de turno; instalar es accion explicita del
//   staff. `instalar()` no difiere por ninguna sonda.
// - SIN modo invitado ni Novedades de Clientes: la
//   fuente es la staff de `actualizador_fuente.dart`
//   (adaptaciones 1 y 2) y la oferta no trae `notes`
//   (adaptacion 8).
// - El resto es el contrato de Clientes intacto:
//   revocacion que manda, re-chequeo remoto antes de
//   instalar, instalacion observada, puerta de espacio,
//   decision de via con pre-validacion (tamano + SHA-256
//   del APK instalado), archivos por tramo, caida a
//   completa solo en Wi-Fi y oferta pausada con el
//   tamano real en datos, candado anti-bucle por SHA de
//   parche, `descartarOtras`/`descartarTodas` (N-07) y
//   el gestor de sesion UNICO por proceso al final del
//   archivo (N-02).
import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'actualizacion_app.dart';
import 'actualizador_descarga.dart';
import 'actualizador_descarga_hibrida.dart';
import 'actualizador_estado.dart';
import 'actualizador_fuente.dart';
import 'actualizador_nativo.dart';
import 'actualizador_telemetria.dart';
import 'actualizador_transporte.dart';
import 'actualizador_verificacion.dart';
import 'push_staff.dart';
import 'version_app.dart';

/// Las fuentes de la oferta (interfaz, contenedor,
/// remota staff y mixta reducida) viven en
/// `actualizador_fuente.dart` (pieza D5 de la espec):
/// este controlador solo las recibe por constructor.

enum ResultadoInstalacion {
  instaladorAbierto,
  revocada,
  sinPermiso,
  noLista,
  error,

  /// 1.44 (§G): el estado vivo de la release NO se pudo
  /// confirmar (sin conexión o sin respuesta) y la
  /// puerta fail-closed no dejó ni intentar abrir el
  /// instalador. Hasta la 1.43 esto volvía como `error`
  /// y la pantalla decía «No se pudo abrir el
  /// instalador», falso en ambos casos: el instalador
  /// nunca se abrió porque no se pudo COMPROBAR.
  sinConfirmar,

  /// 1.44 (§G): el APK en disco ya no es el verificado
  /// (la re-verificación P-36 al instalar no casó): se
  /// descartó y hay que descargar de nuevo. Tampoco es
  /// un «no se pudo abrir el instalador».
  corrupta,
}

/// Marcadores persistidos en `ultimo_error` cuando la
/// vía ligera se descarta y la completa queda esperando
/// (la pantalla los traduce a los textos de §3; el de
/// datos lleva la pregunta con el tamaño real).
abstract final class MarcaCaida {
  /// Caída con Wi-Fi: la completa arrancó sola; el
  /// marcador informa en la pantalla mientras tanto.
  static const wifi = 'ligera_fallo_wifi';

  /// Caída sin Wi-Fi: la completa NO arrancó; espera el
  /// toque del cliente (DECISIÓN JC de la adjudicación).
  static const datos = 'ligera_fallo_datos';
}

/// CURA · incidente del parche 113 (2026-12-16/17): el
/// error de telemetría de una verificación fallida lleva
/// el DETALLE del veredicto, no solo el nombre del
/// fallo. Con el nombre solo, el incidente no se pudo
/// adjudicar desde el registro de eventos — las ramas de
/// `certificado` se veían idénticas («sin certificado
/// legible» y «no coincide con el manifiesto» registraban
/// lo mismo) — y hubo que reproducirlo paso a paso en el
/// banco para acotar la causa. Con el detalle, el próximo
/// fallo de esta clase se adjudica desde el propio
/// registro del teléfono.
String errorTelemetriaVerificacion(ResultadoVerificacion veredicto) {
  final nombre = veredicto.fallo?.name ?? 'desconocido';
  final detalle = veredicto.detalle;
  return detalle == null ? nombre : '$nombre: $detalle';
}

class ActualizadorControlador {
  ActualizadorControlador({
    required this.fuente,
    required this.puente,
    required this.telemetria,
    this.puenteDelta,
    this.cotaEstancamientoAplicacion = const Duration(seconds: 60),
    this.duracionVigilante = const Duration(seconds: 75),
    this.intervaloVigilante = const Duration(seconds: 1),
    Future<Directory> Function()? raiz,
    DescargadorActualizacion Function()? crearDescargador,
  })  : _raiz = raiz ?? ActualizacionesRaiz.raiz,
        _crearDescargador = crearDescargador ??
            (() {
              // 0.3.3 · T1 (porte de la canónica): el
              // descargador de producción ya no comparte
              // un HttpClient por defecto: la fábrica crea
              // un cliente endurecido por pasada (carrera
              // IPv6/IPv4 con TLS propio, proxy del
              // sistema, apertura acotada) y el motor lo
              // cierra al terminarla. El mecanismo H-19
              // de la 1.44 (cola del cuerpo + carrera de
              // cabeceras) sigue como segunda red.
              final fabrica = FabricaClienteActualizador(
                sondaProxy: ActualizadorNativo.instancia.proxySistema,
              );
              return DescargadorActualizacion(
                crearCliente: fabrica.crearParaUrl,
                // M1.4: el motor lee de este holder la
                // familia ganadora para el diagnóstico
                // de cable de un flujoVacio.
                ultimaConexion: fabrica.ultimaConexion,
                sondaWifi: ActualizadorNativo.instancia.sondaWifi,
                // P-37: la sonda de espacio del
                // reinicio por 200 sale del mismo
                // puente nativo.
                sondaEspacioLibreBytes: (ruta) =>
                    ActualizadorNativo.instancia
                        .espacioLibreBytes(ruta),
              );
            });

  final FuenteActualizacion fuente;
  final PuenteActualizador puente;

  /// P4 (corrección del actualizador): si el
  /// porcentaje de aplicación del parche no avanza
  /// durante este tiempo seguido, la aplicación se
  /// declara ESTANCADA y sale por el error del
  /// aplicador (con su salida a la completa), en vez
  /// de colgar para siempre con el servicio «vivo»
  /// reportando siempre el mismo %.
  final Duration cotaEstancamientoAplicacion;

  /// 1.44 (H-19): el vigilante de pasadas zombi — si el
  /// estado persistido lleva [duracionVigilante] en fase
  /// `descargando` sin que los bytes avancen, la pasada
  /// se aborta (porte del vigilante de 75 s del motor de
  /// referencia). Es la red de último recurso: los
  /// timeouts del flujo (45 s) cazan casi todo, pero una
  /// pasada colgada FUERA del flujo (una espera sin
  /// cota) dejaba la pantalla en «descargando» eterno.
  final Duration duracionVigilante;
  final Duration intervaloVigilante;

  /// DELTA: el puente de la vía ligera. Sin él, la vía
  /// ligera no se ofrece (la decisión lo registra como
  /// `no_legible` y todo sigue por la completa).
  final PuenteDelta? puenteDelta;

  final TelemetriaActualizacion telemetria;

  final Future<Directory> Function() _raiz;
  final DescargadorActualizacion Function() _crearDescargador;

  /// Margen de espacio sobre lo que falta por bajar.
  static const int margenEspacioBytes = 256 * 1024 * 1024;

  /// Guarda local de cordura de la vía ligera (§2.2.3):
  /// el parche no puede pasar del 75 % del APK (el
  /// servidor ya cortó en 70 %; esto es el cinturón).
  static bool parcheDentroDeUmbral(ParcheOferta parche, int tamanoApk) =>
      parche.dentroDeUmbral(tamanoApk);

  DescargadorActualizacion? _descargador;
  OfertaActualizacion? _oferta;

  /// A4A-01 (1.49): orígenes ya pre-validados en ESTE
  /// proceso, por identidad completa del origen
  /// (sha+tamaño+versionCode). El APK instalado no
  /// puede cambiar dentro del proceso (instalar una
  /// versión nueva lo mata), así que repetir el SHA
  /// en cada reanudación/reintento es trabajo idéntico.
  final Set<String> _origenesValidados = <String>{};

  /// 1.50 (A4A-30): fallos TRANSITORIOS `no_legible` por
  /// release (conteo y hora, solo en memoria): no se
  /// persisten como motivoNoLigera — un tropiezo al leer
  /// el APK propio no puede cerrar la vía ligera de la
  /// release entera. Se reevalúa en la siguiente pasada
  /// con enfriamiento; los motivos estructurales
  /// (sha_origen, splits) sí se persisten como siempre.
  final Map<String, ({int veces, DateTime ultimo})> _noLegibleTransitorio =
      {};
  static const _enfriamientoNoLegible = Duration(minutes: 5);
  static const _maxNoLegibleTransitorio = 3;

  /// N-02: la operación en curso de ESTE proceso (una
  /// descarga o una aplicación), identificada por un
  /// runId creciente. Mientras exista, ninguna
  /// reconciliación trata una fase como huérfana: la
  /// pasada viva es la dueña del estado.
  int _runContador = 0;
  int? _runActivo;

  /// 1.50 (A4A-20): orden de PAUSA/CANCELACIÓN recibida
  /// mientras la escalera de auto-reintento espera entre
  /// pasadas. pausar()/cancelarDescarga() solo ponían las
  /// flags del motor/nativo — sin pasada en curso, nadie
  /// cambiaba el estado persistido que la escalera sondea
  /// (motivoPausa != corte) y la escalera reanudaba contra
  /// la orden del usuario. Esta bandera es la vía directa:
  /// la pone cualquier pausa/cancelación y la escalera la
  /// honra en su sondeo; nace limpia en cada
  /// descargarOReanudar.
  bool _detenerEscalera = false;

  bool get operacionActiva => _runActivo != null;

  /// El progreso (0–100) de la aplicación del parche en
  /// curso, para que la pantalla lo pinte sondeando —
  /// el mismo patrón con el que sondea la descarga.
  double? progresoAplicacionEnCurso;

  bool _cancelacionAplicacionPedida = false;

  /// La oferta con la que trabaja el controlador (la
  /// última vista en refrescar/descargar).
  OfertaActualizacion? get oferta => _oferta;

  /// El descargador es UNA instancia por controlador
  /// (N-02): su candado en memoria es lo que impide dos
  /// pasadas simultáneas sobre el mismo estado aunque
  /// la pantalla salga y vuelva.
  DescargadorActualizacion get _motor =>
      _descargador ??= _crearDescargador();

  /// 0.4.2 · §6 Paso 1 (porte de la canónica): el
  /// adaptador nativo-primero que envuelve al motor —
  /// las pasadas intentan la vía nativa (servicio
  /// Kotlin + OkHttp + notificación §E) y delegan al
  /// motor Dart ante cualquier fallo que no sea un
  /// desenlace legítimo.
  DescargadorHibrido? _hibridoCache;
  DescargadorHibrido get _hibrido => _hibridoCache ??=
      DescargadorHibrido(
        motor: _motor,
        puente: PuenteDescargaNativaReal(),
        sondaWifi: ActualizadorNativo.instancia.sondaWifi,
      );

  /// 1.44 (H-19): corre una pasada del motor con el
  /// vigilante de pasadas zombi: sondea el estado
  /// persistido cada [intervaloVigilante] y, si la fase
  /// sigue `descargando` sin avance de bytes durante
  /// [duracionVigilante], ordena abortarla; el desenlace
  /// (error timeoutInactividad `zombi_*`) lo persiste el
  /// propio motor. Una pasada que progresa, aunque sea
  /// lenta, jamás se toca.
  Future<ResultadoDescarga> _conVigilante(
    Future<ResultadoDescarga> pasada, {
    required AlmacenActualizacion almacen,
    required bool esParche,
  }) async {
    var viva = true;
    // F1F-07: el intervalo se mide con reloj MONÓTONO
    // (Stopwatch): un salto del reloj de pared ya no
    // aborta una pasada sana ni aplaza la detección.
    final reloj = Stopwatch()..start();
    var ultimoAvance = Duration.zero;
    int? ultimosBytes;
    unawaited(() async {
      while (viva) {
        await Future<void>.delayed(intervaloVigilante);
        if (!viva) return;
        final e = await almacen.leerEstado();
        if (e == null || e.fase != FaseDescarga.descargando) {
          ultimoAvance = reloj.elapsed;
          continue;
        }
        final bytes =
            esParche ? e.parcheDownloadedBytes : e.downloadedBytes;
        if (bytes != ultimosBytes) {
          ultimosBytes = bytes;
          ultimoAvance = reloj.elapsed;
        } else if (reloj.elapsed - ultimoAvance >= duracionVigilante) {
          _hibrido.abortarPasada();
          return;
        }
      }
    }());
    try {
      return await pasada;
    } finally {
      viva = false;
    }
  }

  Future<int> versionCodeInstalado() async {
    final info = await puente.infoInstalada();
    if (info?.versionCode != null) return info!.versionCode;
    return VersionApp.versionCodeEntero();
  }

  Future<AlmacenActualizacion> _almacenDe(
      OfertaActualizacion oferta) async {
    final raiz = await _raiz();
    return ActualizacionesRaiz.almacenEn(raiz, oferta.releaseId);
  }

  /// Refresca el estado: lee la oferta vigente, aplica
  /// revocación y detección de instalación observada, y
  /// devuelve el estado persistido reconciliado (o null
  /// si no hay oferta ni nada en disco).
  ///
  /// N-02: con una operación activa en este proceso, el
  /// refresco devuelve el estado TAL CUAL está
  /// persistido — reconciliar recortaría el parcial
  /// bajo los pies de la pasada viva.
  /// 1.50 (A4A-04): marcador MÍNIMO e independiente del
  /// evento `ofrecida` de telemetría, por release. El
  /// estado deOferta NO se persiste (la oferta no crea
  /// estado de descarga por adelantado), así que sin
  /// marcador cada sondeo sin estado registraba el
  /// evento otra vez. Se limpia al instalar, revocar o
  /// descartar la release.
  static String _claveOfrecidaTelemetria(String releaseId) =>
      'telemetria_ofrecida_$releaseId';

  Future<bool> _ofrecidaYaRegistrada(String releaseId) async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getBool(_claveOfrecidaTelemetria(releaseId)) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _marcarOfrecidaRegistrada(String releaseId) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_claveOfrecidaTelemetria(releaseId), true);
    } catch (_) {}
  }

  Future<void> _limpiarOfrecidaRegistrada(String releaseId) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_claveOfrecidaTelemetria(releaseId));
    } catch (_) {}
  }

  Future<EstadoDescarga?> refrescar() async {
    final oferta = await fuente.ofertaVigente();
    if (oferta == null) {
      _oferta = oferta;
      return null;
    }
    if (operacionActiva) {
      // F1F-04: con una operación activa de OTRA (o la
      // misma) release, _oferta NO se sustituye: el
      // sondeo lee la carpeta de la oferta en curso, no
      // la de la recién publicada, y las notas no se
      // guardan bajo la versión equivocada.
      final almacen = await _almacenDe(_oferta ?? oferta);
      return almacen.leerEstado();
    }
    _oferta = oferta;
    final almacen = await _almacenDe(oferta);
    var estado = await almacen.leerEstado();
    // 1.54 · Cura descargador (cadena B del diagnóstico
    // de la 0.7.3 de GymCuba, paridad): ningún descarte
    // de este refresco borra una carpeta bajo una
    // sesión nativa viva o reanudable — primero se
    // retira la sesión (la híbrida la cancela y espera
    // su parada real) y solo entonces se borra. La
    // consulta se memoiza: un refresco retira como
    // mucho una vez, y solo cuando hay algo que
    // descartar (una sesión pausada legítima sin
    // descarte a la vista no se toca).
    bool? descarteSeguro;
    Future<bool> puedeDescartar() async =>
        descarteSeguro ??= await _hibrido.asegurarSinSesionNativa();
    if (estado != null && !estado.coincideCon(oferta)) {
      if (!await puedeDescartar()) {
        // La sesión sigue viva tras la cota: el estado
        // se devuelve TAL CUAL está persistido (como
        // con una operación activa, N-02) y el descarte
        // queda para el siguiente refresco.
        return estado;
      }
      await almacen.descartar();
      estado = null;
    }
    // Instalación observada: la app ya corre la release
    // (o una superior) — la carpeta sobra y la banda
    // VER deja de avisar porque el veredicto se cierra
    // en el servidor al subir el app_version.
    final instalado = await versionCodeInstalado();
    if (instalado >= oferta.versionCode) {
      if (estado != null) {
        await telemetria.registrar(
          EventoActualizacion.instalacionObservada,
          releaseId: oferta.releaseId,
          versionOrigen: estado.versionCode,
          versionDestino: instalado,
        );
      }
      // N-07: lo instalado ya alcanza la oferta — no se
      // conserva NINGUNA carpeta en disco.
      // 1.54 · Cura descargador (cadena B): la limpieza
      // total también pasa por el retiro de la sesión —
      // con carpetas en disco y la sesión sin retirar,
      // la limpieza queda para el siguiente refresco.
      await _limpiarOfrecidaRegistrada(oferta.releaseId);
      final raiz = await _raiz();
      if ((await ActualizacionesRaiz.releasesEnDisco(raiz)).isEmpty ||
          await puedeDescartar()) {
        await ActualizacionesRaiz.descartarTodas(raiz);
      }
      return null;
    }
    if (oferta.estadoRelease == EstadoReleaseRemoto.revocada ||
        oferta.estadoRelease == EstadoReleaseRemoto.borrador) {
      await _limpiarOfrecidaRegistrada(oferta.releaseId);
      if (estado != null) {
        final revocado = estado.copyWith(fase: FaseDescarga.revocada);
        await almacen.guardarEstado(revocado);
        return revocado;
      }
      return EstadoDescarga.deOferta(oferta)
          .copyWith(fase: FaseDescarga.revocada);
    }
    // N-07: con oferta aplicable, las carpetas de las
    // releases superadas se descartan AQUÍ (la fuga de
    // ~130 MB por release queda cerrada).
    // 1.54 · Cura descargador (cadena B): la purga es
    // el descarte exacto de la cadena — la carpeta de
    // la release superada cuya sesión pausada seguía
    // reanudable desde su notificación —: solo purga
    // si no hay otras carpetas o si la sesión nativa
    // ya quedó retirada.
    final raiz = await _raiz();
    final conservada = ActualizacionesRaiz.almacenEn(raiz, oferta.releaseId);
    final hayOtras = (await ActualizacionesRaiz.releasesEnDisco(raiz)).any(
        (n) =>
            ActualizacionesRaiz.almacenEn(raiz, n).directorio.path !=
            conservada.directorio.path);
    if (!hayOtras || await puedeDescartar()) {
      await ActualizacionesRaiz.descartarOtras(raiz, oferta.releaseId);
    }
    if (estado == null) {
      // A4A-04: el evento `ofrecida` se registra UNA vez
      // por release (marcador independiente); el estado
      // deOferta se devuelve SIN persistir.
      if (!await _ofrecidaYaRegistrada(oferta.releaseId)) {
        await telemetria.registrar(
          EventoActualizacion.ofrecida,
          releaseId: oferta.releaseId,
          versionOrigen: instalado,
          versionDestino: oferta.versionCode,
          bytes: oferta.tamanoBytes,
        );
        await _marcarOfrecidaRegistrada(oferta.releaseId);
      }
      return EstadoDescarga.deOferta(oferta);
    }
    // DELTA (N-04): el tramo parche se reconcilia con su
    // propia identidad — un cambio del bloque parche
    // limpia SOLO el tramo; con la fase en `lista`, el
    // bloque parche ni se mira (lo verificado manda).
    if (estado.fase != FaseDescarga.lista) {
      estado = await _reconciliarTramoParche(almacen, estado, oferta);
    }
    // DELTA (N-06): muerte a mitad de APLICAR — la
    // reconciliación de la máquina de estados del tramo.
    if (estado.fase == FaseDescarga.aplicando) {
      return _reconciliarAplicando(almacen, estado, oferta);
    }
    // Una fase `descargando` persistida sin operación
    // activa es una pasada muerta (el proceso murió o la
    // pantalla se fue): queda pausada, con su progreso.
    if (estado.fase == FaseDescarga.descargando) {
      // 1.54 · Cura descargador (cadena B, sonda previa
      // — la P-S6-09 de la canónica que a Gestión le
      // faltaba): «sin operación activa» habla de
      // Dart; el SERVICIO puede seguir en curso
      // (huérfano de un proceso muerto o reanudado
      // desde su notificación). Si la sonda lo ve
      // vivo, la fase viva manda y NO se degrada: la
      // pantalla arma su sondeo con ella (H-21).
      if (await _hibrido.sondaNativaEnCurso()) {
        return almacen.reconciliar(estado);
      }
      final pausado = estado.copyWith(fase: FaseDescarga.pausada);
      await almacen.guardarEstado(pausado);
      return almacen.reconciliar(pausado);
    }
    // Yunque 1.43 (A-06): la misma muerte a mitad de
    // VERIFICAR (una excepción de E/S dentro de la
    // verificación, no un veredicto de fallo) dejaba la
    // fase en `verificando` para siempre — la pantalla
    // pintaba «Comprobando…» sin ningún botón y sin
    // transición de salida. Sin operación activa,
    // `verificando` también es una pasada muerta: queda
    // pausada con sus bytes y la reanudación re-verifica.
    if (estado.fase == FaseDescarga.verificando) {
      // 1.47 (G147-05 · F-27): la muerte entre PROMOVER
      // el archivo y guardar el estado deja el
      // definitivo promovido con la fase aún en
      // `verificando` y el parcial ido. El rescate
      // re-verifica EL DEFINITIVO con la §5.6 completa
      // (la misma del flujo de completado; el estado ya
      // coincidió con la oferta al entrar, así que la
      // huella de la oferta ES el ancla persistida) y,
      // si casa, la fase aterriza en `lista` sin
      // re-descargar y sin adoptar bytes a ciegas. Si
      // no casa o la re-verificación ni puede correr,
      // vale la regla A-06 de siempre y el binario NO
      // se descarta (la próxima promoción lo pisa).
      if (await almacen.definitivo.exists()) {
        try {
          final verificador =
              VerificadorActualizacion(puerto: puente);
          final veredicto = await verificador.verificar(
            archivo: almacen.definitivo,
            oferta: oferta,
            versionCodeInstalado: await versionCodeInstalado(),
          );
          if (veredicto.ok) {
            final lista = estado.copyWith(
              fase: FaseDescarga.lista,
              downloadedBytes: oferta.tamanoBytes,
              limpiarError: true,
            );
            await almacen.guardarEstado(lista);
            return lista;
          }
        } catch (_) {
          // Sin rescate posible: A-06 manda.
        }
      }
      final pausado = estado.copyWith(fase: FaseDescarga.pausada);
      await almacen.guardarEstado(pausado);
      return almacen.reconciliar(pausado);
    }
    // 1.54 · Cura descargador (cadena B, la otra cara
    // de la sonda): una fase `pausada` con el servicio
    // EN CURSO es una descarga reanudada desde la
    // notificación del sistema sin pasar por Dart —
    // el servicio escribe los bytes en estado.json
    // pero jamás la fase, así que sin esta promoción
    // la pantalla pintaría «en pausa» sobre una
    // descarga que se mueve. La fase viva se persiste
    // y la pantalla arma su sondeo con ella (H-21).
    if (estado.fase == FaseDescarga.pausada &&
        await _hibrido.sondaNativaEnCurso()) {
      final vivo = estado.copyWith(fase: FaseDescarga.descargando);
      await almacen.guardarEstado(vivo);
      return almacen.reconciliar(vivo);
    }
    return almacen.reconciliar(estado);
  }

  /// A4A-10 (1.49): el chequeo «archivo íntegro» en un
  /// solo sitio — existe + tamaño exacto y, solo si
  /// [shaEsperado] no es null, SHA-256. Con null se
  /// reproduce el criterio de solo-tamaño de siempre.
  Future<bool> _archivoIntegro(
      File archivo, int tamanoEsperado, String? shaEsperado) async {
    try {
      if (tamanoEsperado <= 0) return false;
      if (!await archivo.exists()) return false;
      if (await archivo.length() != tamanoEsperado) return false;
      if (shaEsperado == null) return true;
      final digest = await sha256DeArchivoEnIsolate(archivo.path);
      return digest == shaEsperado.toLowerCase();
    } catch (_) {
      return false;
    }
  }

  /// 1.47 (G147-05 · F-27): ¿el parche PROMOVIDO sigue
  /// siendo exactamente el que el estado declara?
  /// Tamaño + SHA-256 contra la huella PERSISTIDA en
  /// el propio estado (el ancla que sobrevive a la
  /// muerte del proceso). Ausente, ilegible o distinto
  /// = no íntegro.
  Future<bool> _parchePromovidoIntegro(
      AlmacenActualizacion almacen, EstadoDescarga estado) async {
    final esperado = estado.parcheSha256;
    if (esperado == null) return false;
    return _archivoIntegro(
        almacen.parcheCompleto, estado.parcheSizeBytes, esperado);
  }

  /// DELTA: si el tramo del estado ya no describe al
  /// parche de la oferta (o la oferta ya no trae
  /// parche), se limpia SOLO el tramo y su contador; el
  /// resto del estado — incluido el parcial de la vía
  /// completa — queda intacto.
  Future<EstadoDescarga> _reconciliarTramoParche(
    AlmacenActualizacion almacen,
    EstadoDescarga estado,
    OfertaActualizacion oferta,
  ) async {
    final tieneTramo =
        estado.parcheSha256 != null || estado.parcheDownloadedBytes > 0;
    if (!tieneTramo) return estado;
    if (estado.coincideConParche(oferta)) {
      // 1.47 (G147-05 · F-27): la muerte entre promover
      // el parche a completo y guardar el estado deja
      // la fase en `descargando` con el promovido ya en
      // su nombre de reposo y el parcial ido. Si el
      // promovido casa con la huella PERSISTIDA del
      // estado, se adopta como `parcheListo` sin
      // re-descargar; si no casa, manda la
      // reconciliación con su compuerta de fase (el
      // binario no se descarta desde aquí).
      if (estado.fase == FaseDescarga.descargando &&
          await _parchePromovidoIntegro(almacen, estado)) {
        final listo = estado.copyWith(
          fase: FaseDescarga.parcheListo,
          parcheDownloadedBytes: estado.parcheSizeBytes,
          limpiarError: true,
        );
        await almacen.guardarEstado(listo);
        return listo;
      }
      return almacen.reconciliarParche(estado);
    }
    await almacen.limpiarTramoParche();
    final limpio = estado.sinTramoParche();
    await almacen.guardarEstado(limpio);
    return limpio;
  }

  /// DELTA (§2.5): la reconciliación tras morir el
  /// proceso a mitad de aplicar. El reconstruido a
  /// medias se borra; con 2+ intentos el parche se
  /// descarta por su SHA y la completa queda ofrecida;
  /// con 1 intento y el parche íntegro se vuelve a
  /// `parcheListo` — y la aplicación SOLO se relanza
  /// desde una acción visible de la pantalla.
  Future<EstadoDescarga> _reconciliarAplicando(
    AlmacenActualizacion almacen,
    EstadoDescarga estado,
    OfertaActualizacion oferta,
  ) async {
    try {
      if (await almacen.reconstruido.exists()) {
        await almacen.reconstruido.delete();
      }
    } catch (_) {}
    if (estado.intentosAplicacion >= 2) {
      final shaDescartado = estado.parcheSha256;
      await almacen.limpiarTramoParche();
      var tras = estado.copyWith(
        fase: FaseDescarga.ofrecida,
        via: ViaDescarga.completa,
        limpiarError: true,
      );
      if (shaDescartado != null) {
        tras = tras.copyWith(parcheDescartadoSha256: shaDescartado);
      }
      tras = tras.sinTramoParche();
      await almacen.guardarEstado(tras);
      await telemetria.registrar(
        EventoActualizacion.parcheDescartado,
        releaseId: oferta.releaseId,
        via: 'parche',
        motivoDescarteParche: MotivoDelta.interrumpida2x,
      );
      return tras;
    }
    // 1 intento (o 0, defensivo): el parche debe seguir
    // íntegro para volver a parcheListo.
    final intacto = await _parcheIntegro(almacen, estado);
    if (intacto) {
      final listo = estado.copyWith(fase: FaseDescarga.parcheListo);
      await almacen.guardarEstado(listo);
      return listo;
    }
    await almacen.limpiarTramoParche();
    final ofrecida = estado
        .sinTramoParche()
        .copyWith(fase: FaseDescarga.ofrecida);
    await almacen.guardarEstado(ofrecida);
    return ofrecida;
  }

  /// ¿El archivo del parche en reposo es EXACTAMENTE el
  /// que el estado declara (tamaño + SHA-256)?
  /// 1.50 (A4A-29, política anti-candado): al reanudar se
  /// comprueba la HUELLA, no solo la presencia — con
  /// tamaño solo, una copia local corrupta del mismo
  /// tamaño pasaba por íntegra, la aplicación fallaba y
  /// el descarte marcaba el SHA BUENO del servidor como
  /// descartado, cerrando la vía ligera para siempre.
  /// Con la huella: si no coincide, los llamadores
  /// descartan la COPIA LOCAL y vuelven a `ofrecida`
  /// para bajarla de nuevo, sin tocar el SHA.
  Future<bool> _parcheIntegro(
          AlmacenActualizacion almacen, EstadoDescarga estado) =>
      _archivoIntegro(almacen.parcheCompleto, estado.parcheSizeBytes,
          estado.parcheSha256);

  /// Descarga o reanuda la release de la oferta vigente.
  /// Decide la vía (DELTA §2.2) salvo que la pantalla
  /// fuerce la completa (la acción secundaria discreta).
  /// Por la vía parche, al completarse la descarga se
  /// comprueba la huella del parche y el estado queda en
  /// `parcheListo`: aplicar es otra acción (§2.5).
  /// Al completarse por la vía completa verifica el APK
  /// entero y lo promueve a definitivo solo si la
  /// verificación pasa.
  Future<EstadoDescarga?> descargarOReanudar({
    bool? wifiOnly,
    bool forzarCompleta = false,
  }) async {
    if (operacionActiva) return estadoPersistido();
    final run = ++_runContador;
    _runActivo = run;
    _detenerEscalera = false;
    try {
      var estado = await _descargarOReanudar(
          wifiOnly: wifiOnly, forzarCompleta: forzarCompleta);
      // 0.4.2 · §B: auto-reintento ante cortes breves
      // (2 s → 5 s → 12 s). Si la pasada acabó pausada
      // por CORTE, se espera con la escalera y se reanuda
      // sola — un corte de red ya no obliga a tocar
      // «Seguir» cada pocos KB. La espera vigila el
      // estado persistido: si el usuario pausa de verdad
      // (motivoPausa deja de ser `corte`) o la operación
      // se abandona, la escalera se detiene. Tras el
      // tercer reintento, la pausa queda para el usuario.
      const escalera = [
        Duration(seconds: 2),
        Duration(seconds: 5),
        Duration(seconds: 12),
      ];
      for (final espera in escalera) {
        if (estado == null ||
            estado.fase != FaseDescarga.pausada ||
            estado.motivoPausa != MotivoPausaDescarga.corte.name) {
          break;
        }
        var seguir = true;
        // A4A-20: la espera se mide con Stopwatch, no con
        // reloj de pared (un salto de reloj alargaba o
        // cortaba la escalera), y honra _detenerEscalera:
        // la pausa/cancelación del usuario durante la
        // espera detiene la reanudación automática.
        final relojEspera = Stopwatch()..start();
        while (relojEspera.elapsed < espera) {
          await Future<void>.delayed(
              const Duration(milliseconds: 250));
          if (_runActivo != run || _detenerEscalera) {
            seguir = false;
            break;
          }
          final vigente = await estadoPersistido();
          if (vigente == null ||
              vigente.fase != FaseDescarga.pausada ||
              vigente.motivoPausa !=
                  MotivoPausaDescarga.corte.name) {
            seguir = false;
            break;
          }
        }
        if (!seguir || _runActivo != run) break;
        estado = await _descargarOReanudar(
            wifiOnly: wifiOnly, forzarCompleta: forzarCompleta);
      }
      await _guardarNotasSiLista(estado);
      return estado;
    } finally {
      if (_runActivo == run) _runActivo = null;
    }
  }

  /// 1.44 (§D): cuando una pasada deja la release en
  /// `lista`, las notas que el servidor publicó con
  /// ella (`app_releases.notes` — las mismas que la
  /// pantalla enseñó ANTES de descargar) quedan
  /// guardadas por nombre de versión: son la fuente
  /// del «Qué hay de nuevo» tras actualizar si la
  /// lista compilada de novedades no trae la versión.
  /// La clave la lee PerfilService.getNotasRelease.
  Future<void> _guardarNotasSiLista(EstadoDescarga? estado) async {
    if (estado == null || estado.fase != FaseDescarga.lista) return;
    final oferta = _oferta;
    final notas = (oferta?.notes ?? '').trim();
    final version = oferta?.version;
    if (oferta == null || notas.isEmpty || version == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('notas_release_$version', notas);
    } catch (_) {
      // Sin notas guardadas, el «Qué hay de nuevo»
      // cae a la lista compilada de siempre.
    }
  }

  Future<EstadoDescarga?> _descargarOReanudar({
    bool? wifiOnly,
    bool forzarCompleta = false,
  }) async {
    final oferta = await fuente.ofertaVigente() ?? _oferta;
    if (oferta == null) return null;
    _oferta = oferta;
    final almacen = await _almacenDe(oferta);
    if (oferta.estadoRelease == EstadoReleaseRemoto.revocada ||
        oferta.estadoRelease == EstadoReleaseRemoto.borrador) {
      // F1F-06: la revocación se marca AQUÍ, no vía
      // refrescar(): con _runActivo puesto, refrescar()
      // sale por la guarda de operación activa y la
      // revocación jamás se persistía.
      final previo = await almacen.leerEstado();
      if (previo != null && previo.coincideCon(oferta)) {
        final revocado = previo.copyWith(fase: FaseDescarga.revocada);
        await almacen.guardarEstado(revocado);
        return revocado;
      }
      return EstadoDescarga.deOferta(oferta)
          .copyWith(fase: FaseDescarga.revocada);
    }
    // N-07: la limpieza de releases superadas también al
    // arrancar una descarga con oferta aplicable.
    // 1.54 · Cura descargador (cadena B): los dos
    // descartes pasan por el mismo retiro de sesión
    // que en refrescar() — una sesión huérfana viva
    // escribiendo en la carpeta vieja mientras la
    // pasada nueva arranca es la misma cadena. Si la
    // sesión no se retira dentro de la cota, la pasada
    // NO arranca (fail-closed, como descartar()): se
    // devuelve el estado persistido y el siguiente
    // toque reintenta.
    final raiz = await _raiz();
    var estado = await almacen.leerEstado();
    final porDescartar =
        estado != null && !estado.coincideCon(oferta);
    final conservada = ActualizacionesRaiz.almacenEn(raiz, oferta.releaseId);
    final hayOtras = (await ActualizacionesRaiz.releasesEnDisco(raiz)).any(
        (n) =>
            ActualizacionesRaiz.almacenEn(raiz, n).directorio.path !=
            conservada.directorio.path);
    if ((hayOtras || porDescartar) &&
        !await _hibrido.asegurarSinSesionNativa()) {
      return estado;
    }
    if (hayOtras) {
      await ActualizacionesRaiz.descartarOtras(raiz, oferta.releaseId);
    }
    if (porDescartar) {
      await almacen.descartar();
      estado = null;
    }
    estado ??= EstadoDescarga.deOferta(oferta);
    if (wifiOnly != null && wifiOnly != estado.wifiOnly) {
      estado = estado.copyWith(wifiOnly: wifiOnly);
    }
    if (estado.fase == FaseDescarga.lista) return estado;

    // El tramo parche se reconcilia con su identidad
    // antes de decidir (un bloque cambiado limpia solo
    // el tramo, N-04).
    estado = await _reconciliarTramoParche(almacen, estado, oferta);

    // F1F-05: tras un `sin_espacio` AL APLICAR, el estado
    // quedó en `error` con el parche entero en disco: el
    // reintento vuelve a `parcheListo` y reaplica el
    // MISMO parche — ni re-descarga ni vía completa.
    if (!forzarCompleta &&
        estado.fase == FaseDescarga.error &&
        estado.ultimoError == 'sin_espacio' &&
        estado.via == ViaDescarga.parche &&
        estado.parcheSizeBytes > 0 &&
        estado.parcheDownloadedBytes >= estado.parcheSizeBytes) {
      estado = estado.copyWith(
        fase: FaseDescarga.parcheListo,
        limpiarError: true,
      );
      await almacen.guardarEstado(estado);
    }

    // Reanudación directa: el parche ya bajó entero en
    // una pasada anterior y espera su comprobación o su
    // aplicación.
    if (!forzarCompleta &&
        estado.via == ViaDescarga.parche &&
        estado.fase == FaseDescarga.parcheListo) {
      return estado;
    }

    // ── Decisión de vía (§2.2) ────────────────────────
    var viaParche = false;
    if (!forzarCompleta) {
      final decision = await _decidirVia(almacen, estado, oferta);
      estado = decision.estado;
      viaParche = decision.parche;
    }

    if (viaParche) {
      return _descargarParche(almacen, estado, oferta);
    }
    return _descargarCompleta(almacen, estado, oferta);
  }

  /// La decisión de vía de §2.2, en orden: bloque válido,
  /// origen == instalado, cordura de tamaño,
  /// pre-validación de los BYTES del APK instalado y
  /// puerta de espacio de la vía parche. Cualquier «no»
  /// deja la vía completa, exactamente el flujo actual;
  /// los motivos de dispositivo quedan persistidos para
  /// que las superficies no prometan lo que este
  /// teléfono no puede (§3, N-13).
  Future<({EstadoDescarga estado, bool parche})> _decidirVia(
    AlmacenActualizacion almacen,
    EstadoDescarga estado,
    OfertaActualizacion oferta,
  ) async {
    final p = oferta.parche;
    if (p == null) return (estado: estado, parche: false);
    // El candado es por parche concreto (corrección 15):
    // solo bloquea si el SHA descartado es ESTE parche.
    if (estado.parcheDescartadoSha256 != null &&
        estado.parcheDescartadoSha256 == p.sha256) {
      return (estado: estado, parche: false);
    }
    // Un motivo de dispositivo ya registrado para esta
    // release no se reintenta en cada pasada — salvo los
    // que CADUCAN:
    // 1.51 · PORTE ACT (pieza 3, M3B-D2-08 adaptada):
    // `sha_origen` caduca como los transitorios — el
    // origen SÍ puede cambiar sin cambiar el
    // versionCode: reinstalar el APK correcto por
    // USB/Bluetooth sobre una build distinta es la
    // reparación de campo habitual, y con el motivo
    // eterno la vía ligera moría para toda la release
    // aunque el teléfono ya tuviera el origen bueno.
    // `no_legible` (legado persistido antes de A4A-30) y
    // `sin_espacio` se re-evalúan igual, como en la
    // fuente. El coste es re-hashear el origen (~1 s) en
    // las pasadas mientras el motivo viva.
    if (estado.motivoNoLigera != null &&
        estado.motivoNoLigera != MotivoDelta.noLegible &&
        estado.motivoNoLigera != MotivoDelta.sinEspacio &&
        estado.motivoNoLigera != MotivoDelta.shaOrigen) {
      return (estado: estado, parche: false);
    }
    if (!parcheDentroDeUmbral(p, oferta.tamanoBytes)) {
      await telemetria.registrar(
        EventoActualizacion.viaElegida,
        releaseId: oferta.releaseId,
        via: 'completa',
        error: 'sobre_umbral',
      );
      return (estado: estado, parche: false);
    }
    final instalado = await versionCodeInstalado();
    if (p.desdeVersionCode != instalado) {
      return (estado: estado, parche: false);
    }

    // A4A-30: enfriamiento del no_legible transitorio —
    // dentro de la ventana no se reevalúa ni se persiste
    // nada: esta pasada va por la completa y la ligera
    // se reintenta cuando el enfriamiento venza.
    final falloNL = _noLegibleTransitorio[oferta.releaseId];
    if (falloNL != null &&
        (falloNL.veces >= _maxNoLegibleTransitorio ||
            DateTime.now() // ironbody-allow:datetime-now reloj interno de enfriamiento, sin payloads (patrón del actualizador)
                    .difference(falloNL.ultimo) <
                _enfriamientoNoLegible)) {
      return (estado: estado, parche: false);
    }
    // Pre-validación (§2.2.4): los bytes del APK propio
    // ANTES de pedir un byte al servidor.
    final motivo = await _prevalidarOrigen(p);
    if (motivo == MotivoDelta.noLegible) {
      // A4A-30: transitorio — se anota en memoria con
      // su hora y se cae a la completa ESTA pasada, sin
      // persistir el motivo.
      _noLegibleTransitorio[oferta.releaseId] = (
        veces: (falloNL?.veces ?? 0) + 1,
        ultimo: DateTime.now(), // ironbody-allow:datetime-now reloj interno de enfriamiento, sin payloads
      );
      await telemetria.registrar(
        EventoActualizacion.viaElegida,
        releaseId: oferta.releaseId,
        via: 'completa',
        motivoDescarteParche: motivo,
      );
      return (estado: estado, parche: false);
    }
    if (motivo != null) {
      final marcado = estado.copyWith(motivoNoLigera: motivo);
      await almacen.guardarEstado(marcado);
      await telemetria.registrar(
        EventoActualizacion.viaElegida,
        releaseId: oferta.releaseId,
        via: 'completa',
        motivoDescarteParche: motivo,
      );
      return (estado: marcado, parche: false);
    }

    // Puerta de espacio de la vía parche (§2.5): lo que
    // falta del parche + el APK destino entero (el
    // scratch de reconstrucción) + el margen vigente.
    final faltaParche = p.tamanoBytes - estado.parcheDownloadedBytes;
    final libre = await puente.espacioLibreBytes(almacen.directorio.path);
    if (libre != null &&
        libre < faltaParche + oferta.tamanoBytes + margenEspacioBytes) {
      await telemetria.registrar(
        EventoActualizacion.viaElegida,
        releaseId: oferta.releaseId,
        via: 'completa',
        error: 'sin_espacio_parche',
      );
      return (estado: estado, parche: false);
    }

    // Vía ligera: el tramo adopta la identidad del
    // parche ofrecido (si el tramo ya era de este
    // parche, su progreso se conserva).
    var adoptado = estado.copyWith(
      via: ViaDescarga.parche,
      parcheSha256: p.sha256,
      parcheSizeBytes: p.tamanoBytes,
      parcheEtag: p.etag,
      // 1.51 · PORTE ACT (M3B-D2-08): adoptar tras una
      // pre-validación buena LIMPIA el motivo viejo —
      // sin esto, un `sha_origen` ya curado seguía
      // vetando la promesa ligera en las superficies
      // (esLigeraDisponible) aunque el controlador ya
      // estuviera bajando el parche.
      limpiarMotivoNoLigera: estado.motivoNoLigera != null,
    );
    if (estado.parcheSha256 != p.sha256) {
      adoptado = adoptado.copyWith(parcheDownloadedBytes: 0);
    }
    // 1.51 · PORTE ACT (etapa 2 cura 1, adaptada): un
    // parche NUEVO (otro SHA) nace sin historial de
    // fallos del aplicador — el contador es del parche
    // concreto. La comparación no es solo contra el SHA
    // del tramo: el descarte limpia el tramo
    // (parcheSha256 queda null) y la re-adopción del
    // MISMO parche vería «SHA distinto» y resetearía el
    // contador, con lo que el candado jamás llegaba; el
    // contador se reinicia solo si el parche ofrecido
    // tampoco es el que la pareja viene contando.
    if (estado.parcheSha256 != p.sha256 &&
        estado.fallosAplicadorSha256 != p.sha256) {
      adoptado = adoptado.copyWith(
        fallosAplicador: 0,
        limpiarFallosAplicadorSha256: true,
      );
    }
    await almacen.guardarEstado(adoptado);
    await telemetria.registrar(
      EventoActualizacion.viaElegida,
      releaseId: oferta.releaseId,
      via: 'parche',
      bytes: p.tamanoBytes,
    );
    return (estado: adoptado, parche: true);
  }

  /// La pre-validación del origen (§2.2.4): null si el
  /// APK instalado ES el origen del parche; el motivo
  /// del rechazo si no. Tamaño primero (<1 ms) y SHA-256
  /// en streaming después (~1 s): si no casa, la vía
  /// ligera se descarta SIN gastar red.
  Future<String?> _prevalidarOrigen(ParcheOferta p) async {
    final claveOrigen =
        '${p.desdeSha256.toLowerCase()}|${p.desdeTamanoBytes}|${p.desdeVersionCode}';
    if (_origenesValidados.contains(claveOrigen)) return null;
    final delta = puenteDelta;
    if (delta == null) return MotivoDelta.noLegible;
    final ruta = await delta.rutaApkInstalada();
    if (ruta == null) return MotivoDelta.noLegible;
    if (ruta.haySplits) return MotivoDelta.splits;
    try {
      final archivo = File(ruta.ruta);
      if (await archivo.length() != p.desdeTamanoBytes) {
        return MotivoDelta.shaOrigen;
      }
      final digest = await sha256DeArchivoEnIsolate(archivo.path);
      if (digest != p.desdeSha256.toLowerCase()) {
        return MotivoDelta.shaOrigen;
      }
    } catch (_) {
      return MotivoDelta.noLegible;
    }
    _origenesValidados.add(claveOrigen);
    return null;
  }

  /// La pasada del tramo parche: descarga por el motor
  /// parametrizado y, al completarse, comprobación de
  /// la huella del parche. Si la huella no casa: se
  /// borra el parche, descarte por SHA y caída (§2.7).
  Future<EstadoDescarga?> _descargarParche(
    AlmacenActualizacion almacen,
    EstadoDescarga estado,
    OfertaActualizacion oferta,
  ) async {
    final p = oferta.parche!;
    var vigente = await almacen.reconciliarParche(estado);

    if (vigente.parcheDownloadedBytes < p.tamanoBytes) {
      final reanudada = vigente.parcheDownloadedBytes > 0;
      await telemetria.registrar(
        reanudada
            ? EventoActualizacion.descargaReanudada
            : EventoActualizacion.descargaIniciada,
        releaseId: oferta.releaseId,
        versionDestino: oferta.versionCode,
        bytes: vigente.parcheDownloadedBytes,
        red: await puente.tipoRed(),
        via: 'parche',
      );
      final resultado = await _conVigilante(
        _hibrido.descargarParche(
          almacen: almacen,
          estado: vigente,
          oferta: oferta,
          renovarUrl: fuente.renovarUrl,
          bytesDestinoScratch: oferta.tamanoBytes,
          margenEspacioBytes: margenEspacioBytes,
        ),
        almacen: almacen,
        esParche: true,
      );
      vigente = await almacen.leerEstado() ?? vigente;
      if (resultado.pausada) {
        await telemetria.registrar(
          EventoActualizacion.descargaPausada,
          releaseId: oferta.releaseId,
          bytes: resultado.descargados,
          via: 'parche',
          error: resultado.pausa == MotivoPausaDescarga.corte
              ? 'corte_flujo'
              : null,
        );
        return vigente;
      }
      if (resultado.fallida) {
        // C1: el fallo de la vía parche también deja
        // evento, con la clase y el detalle del motor.
        await telemetria.registrar(
          EventoActualizacion.descargaFallida,
          releaseId: oferta.releaseId,
          via: 'parche',
          error: '${resultado.error!.name}:${resultado.detalle ?? ''}',
        );
        return vigente;
      }
      if (!resultado.completa) return vigente;
    }

    // El parche está entero en disco: su huella manda
    // (§2.6.2). En streaming, como todo lo de la casa.
    // Yunque 1.43 (A-03): si el proceso murió tras
    // promover el parche y antes de persistir
    // `parcheListo`, la reconciliación adopta el tamaño
    // del COMPLETO como descargado y el `.part` ya no
    // existe: la huella se lee del archivo que haya
    // (leer el `.part` ausente lanzaba y cada reintento
    // repetía la excepción, sin salida a la completa),
    // y la promoción no se repite (borraría el bueno).
    // 1.51 · PORTE ACT (pieza 3, M3B-D2-09 adaptada): la
    // huella y la promoción van blindadas ante E/S — un
    // error de lectura transitorio (el archivo se está
    // asentando, la eMMC falla un instante) NO es un
    // parche malo: la pasada sale con el estado
    // persistido y la siguiente re-hashea; solo un SHA
    // confirmado distinto va a descarte determinista.
    // Sin el blindaje, la excepción subía sin desenlace
    // y la fase quedaba colgada.
    final bool sobreCompleto;
    final String digest;
    try {
      sobreCompleto = !await almacen.parcheParcial.exists() &&
          await almacen.parcheCompleto.exists();
      digest = await sha256DeArchivoEnIsolate((sobreCompleto
              ? almacen.parcheCompleto
              : almacen.parcheParcial)
          .path);
    } catch (_) {
      return await almacen.leerEstado() ?? vigente;
    }
    if (digest != p.sha256.toLowerCase()) {
      return _trasDescarteParche(
        almacen: almacen,
        estado: vigente,
        oferta: oferta,
        motivo: MotivoDelta.shaParche,
      );
    }
    try {
      if (!sobreCompleto) await almacen.promoverParcheACompleto();
    } catch (_) {
      return await almacen.leerEstado() ?? vigente;
    }
    final listo = vigente.copyWith(
      fase: FaseDescarga.parcheListo,
      parcheDownloadedBytes: p.tamanoBytes,
      limpiarError: true,
    );
    await almacen.guardarEstado(listo);
    await telemetria.registrar(
      EventoActualizacion.descargaCompletada,
      releaseId: oferta.releaseId,
      bytes: p.tamanoBytes,
      via: 'parche',
      bytesAhorrados: oferta.tamanoBytes - p.tamanoBytes,
    );
    return listo;
  }

  /// DELTA: aplica el parche ya descargado y verificado
  /// (`parcheListo`) y deja la release en `lista` por la
  /// cadena de verificación EXACTA de siempre. SOLO lo
  /// llama una acción visible de la pantalla (§2.5):
  /// refrescar() jamás aplica.
  Future<EstadoDescarga?> aplicarParche() async {
    if (operacionActiva) return estadoPersistido();
    final run = ++_runContador;
    _runActivo = run;
    _cancelacionAplicacionPedida = false;
    try {
      final estado = await _aplicarParche();
      await _guardarNotasSiLista(estado);
      return estado;
    } finally {
      if (_runActivo == run) _runActivo = null;
      progresoAplicacionEnCurso = null;
    }
  }

  Future<EstadoDescarga?> _aplicarParche() async {
    final oferta = _oferta ?? await fuente.ofertaVigente();
    if (oferta == null) return null;
    _oferta = oferta;
    final delta = puenteDelta;
    final almacen = await _almacenDe(oferta);
    var estado = await almacen.leerEstado();
    if (estado == null) return estado;
    // F1F-05: aplicar también es alcanzable desde el
    // `error`/`sin_espacio` de la aplicación anterior:
    // vuelve a `parcheListo` y la comprobación de
    // integridad de abajo decide si el parche sigue
    // sirviendo (si no, cae a `ofrecida`, como siempre).
    if (estado.fase == FaseDescarga.error &&
        estado.ultimoError == 'sin_espacio') {
      estado = estado.copyWith(
        fase: FaseDescarga.parcheListo,
        limpiarError: true,
      );
      await almacen.guardarEstado(estado);
    }
    if (estado.fase != FaseDescarga.parcheListo) {
      return estado;
    }
    if (delta == null || oferta.parche == null) return estado;

    // F1F-06: antes de reconstruir (y de cualquier caída
    // a la completa vía _trasDescarteParche), la release
    // se contrasta: local primero y remoto si la fuente
    // lo confirma revocado/borrador. Una revocada no se
    // aplica ni se re-descarga.
    if (oferta.estadoRelease == EstadoReleaseRemoto.revocada ||
        oferta.estadoRelease == EstadoReleaseRemoto.borrador) {
      final revocado = estado.copyWith(fase: FaseDescarga.revocada);
      await almacen.guardarEstado(revocado);
      return revocado;
    }
    final remoto = await _estadoRemotoParaInstalar(oferta.releaseId);
    if (remoto == EstadoReleaseRemoto.revocada ||
        remoto == EstadoReleaseRemoto.borrador) {
      final revocado = estado.copyWith(fase: FaseDescarga.revocada);
      await almacen.guardarEstado(revocado);
      return revocado;
    }

    // El parche en reposo debe seguir íntegro; si
    // desapareció o cambió, el tramo vuelve a ofrecida
    // para bajarlo de nuevo (no es un descarte: nadie
    // falló, el archivo no está).
    if (!await _parcheIntegro(almacen, estado)) {
      await almacen.limpiarTramoParche();
      final ofrecida = estado
          .sinTramoParche()
          .copyWith(fase: FaseDescarga.ofrecida);
      await almacen.guardarEstado(ofrecida);
      return ofrecida;
    }

    // La puerta de espacio se REVALIDA al entrar en
    // aplicando (corrección 16): entre la descarga y la
    // aplicación pueden pasar horas y el disco, llenarse.
    final libre = await puente.espacioLibreBytes(almacen.directorio.path);
    if (libre != null && libre < oferta.tamanoBytes + margenEspacioBytes) {
      final sinEspacio = estado.copyWith(
        ultimoError: 'sin_espacio',
      );
      await almacen.guardarEstado(sinEspacio);
      return sinEspacio;
    }

    final ruta = await delta.rutaApkInstalada();
    if (ruta == null) {
      // 1.50 (A4A-30): origen momentáneamente ilegible al
      // aplicar — transitorio: el parche NO se descarta
      // por SHA (ese candado es para fallos propios de la
      // vía); vuelve a parcheListo con el error anotado
      // y la aplicación se reintenta en otra pasada.
      final deNuevo = estado.copyWith(
        fase: FaseDescarga.parcheListo,
        ultimoError: MotivoDelta.noLegible,
      );
      await almacen.guardarEstado(deNuevo);
      return deNuevo;
    }
    if (ruta.haySplits) {
      return _trasDescarteParche(
        almacen: almacen,
        estado: estado,
        oferta: oferta,
        motivo: MotivoDelta.noLegible,
      );
    }

    // ANTES de arrancar: fase e intento persistidos. Si
    // el proceso muere aplicando, la reconciliación de
    // refrescar() lee exactamente esto (N-06).
    estado = estado.copyWith(
      fase: FaseDescarga.aplicando,
      intentosAplicacion: estado.intentosAplicacion + 1,
      limpiarError: true,
    );
    await almacen.guardarEstado(estado);
    await telemetria.registrar(
      EventoActualizacion.aplicacionIniciada,
      releaseId: oferta.releaseId,
      via: 'parche',
    );
    final inicio = DateTime.now();

    final arrancada = await delta.aplicarParche(
      rutaOrigen: ruta.ruta,
      rutaParche: almacen.parcheCompleto.path,
      rutaDestino: almacen.reconstruido.path,
      tamanoDestinoBytes: oferta.tamanoBytes,
    );
    if (!arrancada) {
      return _trasDescarteParche(
        almacen: almacen,
        estado: estado,
        oferta: oferta,
        motivo: MotivoDelta.errorAplicador,
      );
    }

    // Sondeo del progreso real (el servicio nativo lo
    // emite por porcentaje; Dart lo refleja para la
    // pantalla, como en la descarga).
    var inactivasSeguidas = 0;
    // P4: el avance del porcentaje, vigilado aparte de
    // la vida del servicio: un % congelado con el
    // servicio «aplicando» no es vida, es estancamiento.
    double? ultimoPorcentaje;
    // F1F-07: cota de estancamiento con reloj monótono.
    final relojAplicacion = Stopwatch()..start();
    var ultimoAvance = Duration.zero;
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (_cancelacionAplicacionPedida) {
        await delta.cancelarAplicacion();
        // A4A-18 (1.49): el reconstruido cancelado
        // jamás es utilizable: se borra, como ya se
        // hacía en sin_espacio y tras el descarte.
        try {
          if (await almacen.reconstruido.exists()) {
            await almacen.reconstruido.delete();
          }
        } catch (_) {}
        final listo = estado.copyWith(fase: FaseDescarga.parcheListo);
        await almacen.guardarEstado(listo);
        return listo;
      }
      final progreso = await delta.progresoAplicacion();
      progresoAplicacionEnCurso = progreso.porcentaje;
      if (progreso.terminada) break;
      if (progreso.cancelada) {
        // A4A-18: idem — reconstruido cancelado, fuera.
        try {
          if (await almacen.reconstruido.exists()) {
            await almacen.reconstruido.delete();
          }
        } catch (_) {}
        final listo = estado.copyWith(fase: FaseDescarga.parcheListo);
        await almacen.guardarEstado(listo);
        return listo;
      }
      if (progreso.fallida) {
        // 1.45 (DIS-1): el aplicador distingue el disco
        // lleno a mitad de la aplicación («sin_espacio»)
        // de un parche dañado: desenlace tipado propio,
        // sin descarte del parche ni caída a la vía
        // completa — la pantalla dice «sin espacio» y el
        // reintento tras liberar sitio reaplica el
        // mismo parche.
        if (progreso.error == 'sin_espacio') {
          try {
            if (await almacen.reconstruido.exists()) {
              await almacen.reconstruido.delete();
            }
          } catch (_) {}
          final sinEspacio = estado.copyWith(
            fase: FaseDescarga.error,
            ultimoError: 'sin_espacio',
          );
          await almacen.guardarEstado(sinEspacio);
          await telemetria.registrar(
            EventoActualizacion.aplicacionFallida,
            releaseId: oferta.releaseId,
            via: 'parche',
            error: 'sin_espacio',
          );
          return sinEspacio;
        }
        return _trasDescarteParche(
          almacen: almacen,
          estado: estado,
          oferta: oferta,
          motivo: MotivoDelta.errorAplicador,
        );
      }
      // P4: la cota de estancamiento del porcentaje.
      if (progreso.porcentaje != ultimoPorcentaje) {
        ultimoPorcentaje = progreso.porcentaje;
        ultimoAvance = relojAplicacion.elapsed;
      } else if (relojAplicacion.elapsed - ultimoAvance >=
          cotaEstancamientoAplicacion) {
        // Yunque 1.43 (A-04): antes de descartar, se
        // CANCELA la aplicación nativa — sin esto el
        // servicio seguía escribiendo el reconstruido
        // borrado, con su wakelock, en competencia con
        // la descarga completa que arranca tras el
        // descarte.
        await delta.cancelarAplicacion();
        return _trasDescarteParche(
          almacen: almacen,
          estado: estado,
          oferta: oferta,
          motivo: MotivoDelta.errorAplicador,
        );
      }
      if (!progreso.aplicando) {
        // Ni aplicando ni terminal: el servicio pudo
        // morir sin reportar. Unas pasadas de gracia y
        // se trata como error del aplicador (el
        // reconstruido a medias jamás se ofrece).
        inactivasSeguidas++;
        if (inactivasSeguidas >= 10) {
          return _trasDescarteParche(
            almacen: almacen,
            estado: estado,
            oferta: oferta,
            motivo: MotivoDelta.errorAplicador,
          );
        }
      } else {
        inactivasSeguidas = 0;
      }
    }
    final duracionMs = DateTime.now().difference(inicio).inMilliseconds;

    // La verificación de SIEMPRE, exacta, sobre el
    // reconstruido (§2.6.3): tamaño, huella, paquete,
    // versión y certificado.
    final verificando = estado.copyWith(fase: FaseDescarga.verificando);
    await almacen.guardarEstado(verificando);
    final verificador = VerificadorActualizacion(puerto: puente);
    final veredicto = await verificador.verificar(
      archivo: almacen.reconstruido,
      oferta: oferta,
      versionCodeInstalado: await versionCodeInstalado(),
    );
    if (!veredicto.ok) {
      await telemetria.registrar(
        EventoActualizacion.verificacionFallida,
        releaseId: oferta.releaseId,
        error: errorTelemetriaVerificacion(veredicto),
        via: 'parche',
      );
      // 1.51 · PORTE ACT (pieza 8, V-08 adaptada): un
      // fallo ILEGIBLE al verificar el reconstruido es
      // transitorio — la fase vuelve a parcheListo con
      // el error a la vista, SIN descartar el parche ni
      // quemar su SHA; el descarte determinista queda
      // para los fallos que sí hablan del contenido.
      if (veredicto.fallo == FalloVerificacion.ilegible) {
        final listo = verificando.copyWith(
          fase: FaseDescarga.parcheListo,
          ultimoError: 'verificacion_ilegible',
        );
        await almacen.guardarEstado(listo);
        return listo;
      }
      return _trasDescarteParche(
        almacen: almacen,
        estado: verificando,
        oferta: oferta,
        motivo: MotivoDelta.verificacionReconstruido,
      );
    }
    await almacen.promoverADefinitivo(origen: almacen.reconstruido);
    // Tras promover por vía parche, el tramo se limpia
    // en el acto (N-07): ni el parche ni restos quedan.
    await almacen.limpiarTramoParche();
    final lista = verificando.copyWith(
      fase: FaseDescarga.lista,
      downloadedBytes: oferta.tamanoBytes,
      limpiarError: true,
    );
    await almacen.guardarEstado(lista);
    await telemetria.registrar(
      EventoActualizacion.aplicacionCompletada,
      releaseId: oferta.releaseId,
      via: 'parche',
      duracionAplicacionMs: duracionMs,
      bytesAhorrados:
          oferta.tamanoBytes - (oferta.parche?.tamanoBytes ?? 0),
    );
    return lista;
  }

  /// Pide la cancelación de la aplicación en curso: el
  /// aplicador la honra entre bloques y el parche queda
  /// en `parcheListo` (cancelar no es fallar).
  Future<void> cancelarAplicacion() async {
    _cancelacionAplicacionPedida = true;
    await puenteDelta?.cancelarAplicacion();
  }

  /// DELTA (§2.7): el camino común tras descartar un
  /// parche por un fallo propio de la vía. Marca el
  /// descarte por el SHA concreto, limpia el tramo y:
  /// - en Wi-Fi, la completa ARRANCA en esta misma
  ///   pasada (con el marcador para la pantalla);
  /// - en otra red, la completa NO arranca: queda
  ///   ofrecida con el marcador de datos y espera el
  ///   toque del cliente (DECISIÓN JC).
  Future<EstadoDescarga?> _trasDescarteParche({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required String motivo,
  }) async {
    final p = oferta.parche;
    try {
      if (await almacen.reconstruido.exists()) {
        await almacen.reconstruido.delete();
      }
    } catch (_) {}
    await almacen.limpiarTramoParche();
    var tras = estado.sinTramoParche().copyWith(
          via: ViaDescarga.completa,
          fase: FaseDescarga.ofrecida,
        );
    // 1.51 · PORTE ACT (etapa 1 pieza 3, M3B-D2-02/D2-03 +
    // etapa 2 cura 1, adaptadas): el candado por SHA solo
    // lo ponen los motivos DETERMINISTAS (la huella del
    // parche no casa, o el reconstruido no verifica: con
    // los mismos bytes el resultado sería el mismo). Un
    // descarte TRANSITORIO (el puente no leyó el APK un
    // instante, el aplicador no arrancó o su canal se
    // congestionó) quemaba el parche para toda la release
    // y condenaba a la descarga completa por un tropiezo
    // que a la siguiente pasada ya no existe. Ahora el
    // transitorio CUENTA contra su parche (la pareja
    // contador+SHA del estado): a la primera, la vía
    // queda libre para reintentarse; al segundo fallo
    // limpio seguido contra el mismo parche, el candado
    // se pone igual que en un determinista.
    final determinista = motivo == MotivoDelta.shaParche ||
        motivo == MotivoDelta.verificacionReconstruido;
    if (p != null && determinista) {
      tras = tras.copyWith(parcheDescartadoSha256: p.sha256);
    }
    if (p != null && !determinista) {
      final fallos = (estado.fallosAplicadorSha256 == p.sha256
              ? estado.fallosAplicador
              : 0) +
          1;
      tras = tras.copyWith(
        fallosAplicador: fallos,
        fallosAplicadorSha256: p.sha256,
      );
      if (fallos >= 2) {
        tras = tras.copyWith(parcheDescartadoSha256: p.sha256);
      }
    }
    await almacen.guardarEstado(tras);
    await telemetria.registrar(
      EventoActualizacion.parcheDescartado,
      releaseId: oferta.releaseId,
      via: 'parche',
      motivoDescarteParche: motivo,
      bytesAhorrados:
          p == null ? null : oferta.tamanoBytes - p.tamanoBytes,
    );
    final red = await puente.tipoRed();
    if (red == 'wifi') {
      final marcada = tras.copyWith(ultimoError: MarcaCaida.wifi);
      await almacen.guardarEstado(marcada);
      return _descargarCompleta(almacen, marcada, oferta);
    }
    final esperando = tras.copyWith(ultimoError: MarcaCaida.datos);
    await almacen.guardarEstado(esperando);
    return esperando;
  }

  /// La pasada de la vía completa, exactamente el flujo
  /// de siempre: puerta de espacio, motor por rangos,
  /// verificación completa y promoción.
  /// 1.50 (A4A-27): rescate del definitivo YA promovido:
  /// la muerte entre promoverADefinitivo y persistir
  /// `lista` deja la fase en `verificando` con el parcial
  /// ido y el definitivo entero en disco. El rescate
  /// re-verifica EL DEFINITIVO con la §5.6 completa (la
  /// huella de la oferta es el ancla) y, si casa, aterriza
  /// en `lista` sin re-descargar. Es el mismo rescate que
  /// refrescar() aplica (F-27); la reanudación directa no
  /// lo ejecutaba y acababa verificando un parcial
  /// inexistente.
  Future<EstadoDescarga?> _rescatarDefinitivoPromovido(
    AlmacenActualizacion almacen,
    EstadoDescarga estado,
    OfertaActualizacion oferta,
  ) async {
    if (!await almacen.definitivo.exists()) return null;
    try {
      final verificador = VerificadorActualizacion(puerto: puente);
      final veredicto = await verificador.verificar(
        archivo: almacen.definitivo,
        oferta: oferta,
        versionCodeInstalado: await versionCodeInstalado(),
      );
      if (!veredicto.ok) return null;
      final lista = estado.copyWith(
        fase: FaseDescarga.lista,
        downloadedBytes: oferta.tamanoBytes,
        limpiarError: true,
      );
      await almacen.guardarEstado(lista);
      return lista;
    } catch (_) {
      return null;
    }
  }

  Future<EstadoDescarga?> _descargarCompleta(
    AlmacenActualizacion almacen,
    EstadoDescarga estadoInicial,
    OfertaActualizacion oferta,
  ) async {
    var estado = await almacen.reconciliar(estadoInicial);
    // A4A-27: con la fase en `verificando` y el definitivo
    // promovido, el rescate manda antes de gastar un byte.
    if (estado.fase == FaseDescarga.verificando) {
      final rescatado =
          await _rescatarDefinitivoPromovido(almacen, estado, oferta);
      if (rescatado != null) return rescatado;
    }

    // Puerta de espacio ANTES de pedir un solo byte.
    final restantes = estado.sizeBytes - estado.downloadedBytes;
    if (restantes > 0) {
      final libre = await puente.espacioLibreBytes(almacen.directorio.path);
      if (libre != null && libre < restantes + margenEspacioBytes) {
        final sinEspacio = estado.copyWith(
          fase: FaseDescarga.error,
          ultimoError: 'sin_espacio',
        );
        await almacen.guardarEstado(sinEspacio);
        return sinEspacio;
      }
    }

    final reanudada = estado.downloadedBytes > 0;
    await telemetria.registrar(
      reanudada
          ? EventoActualizacion.descargaReanudada
          : EventoActualizacion.descargaIniciada,
      releaseId: oferta.releaseId,
      versionDestino: oferta.versionCode,
      bytes: estado.downloadedBytes,
      red: await puente.tipoRed(),
    );

    final resultado = await _conVigilante(
      _hibrido.descargar(
        almacen: almacen,
        estado: estado,
        oferta: oferta,
        renovarUrl: fuente.renovarUrl,
      ),
      almacen: almacen,
      esParche: false,
    );

    var tras = await almacen.leerEstado() ?? estado;
    if (resultado.pausada) {
      await telemetria.registrar(
        EventoActualizacion.descargaPausada,
        releaseId: oferta.releaseId,
        bytes: resultado.descargados,
        // P-37: el corte del flujo (EOF limpio) se
        // anota como lo que es, no como pausa del
        // usuario.
        error: resultado.pausa == MotivoPausaDescarga.corte
            ? 'corte_flujo'
            : null,
      );
      return tras;
    }
    if (resultado.fallida) {
      // C1: el fallo deja evento con clase y detalle —
      // hasta hoy la telemetría solo veía pausas y
      // completadas, y un fallo era invisible.
      await telemetria.registrar(
        EventoActualizacion.descargaFallida,
        releaseId: oferta.releaseId,
        via: 'completa',
        error: '${resultado.error!.name}:${resultado.detalle ?? ''}',
      );
      return tras;
    }
    if (!resultado.completa) return tras;

    await telemetria.registrar(
      EventoActualizacion.descargaCompletada,
      releaseId: oferta.releaseId,
      bytes: resultado.descargados,
    );

    // Verificación completa ANTES de promover (§5.6).
    tras = tras.copyWith(fase: FaseDescarga.verificando);
    await almacen.guardarEstado(tras);
    final verificador = VerificadorActualizacion(puerto: puente);
    // 1.50 (A4A-26): la verificación no puede dejar la
    // pasada sin desenlace — cualquier excepción suya
    // (lectura del archivo incluida) se convierte en un
    // estado de error persistido con su telemetría.
    ResultadoVerificacion veredicto;
    try {
      veredicto = await verificador.verificar(
        archivo: almacen.parcial,
        oferta: oferta,
        versionCodeInstalado: await versionCodeInstalado(),
      );
    } catch (e) {
      veredicto = ResultadoVerificacion.fallo(
          FalloVerificacion.ilegible, 'excepcion_verificacion: $e');
    }
    if (!veredicto.ok) {
      // 1.51 · PORTE ACT (pieza 8 / etapa 2 cura 3,
      // familia V-08 adaptada): un fallo ILEGIBLE es
      // transitorio (el archivo o el puente no se dejaron
      // leer un instante) — el candidato NO se borra y no
      // hay cargo: la pasada degrada a pausada con el
      // error a la vista y la siguiente re-verifica sobre
      // los mismos bytes. Solo los deterministas (hash,
      // tamaño, paquete, versión, certificado) borran.
      if (veredicto.fallo == FalloVerificacion.ilegible) {
        final pausada = tras.copyWith(
          fase: FaseDescarga.pausada,
          ultimoError: 'verificacion_ilegible',
          limpiarMotivoPausa: true,
        );
        await almacen.guardarEstado(pausada);
        await telemetria.registrar(
          EventoActualizacion.verificacionFallida,
          releaseId: oferta.releaseId,
          error: errorTelemetriaVerificacion(veredicto),
        );
        return pausada;
      }
      // Un APK que no verifica se borra: jamás queda un
      // archivo instalable que no pasó la prueba.
      try {
        if (await almacen.parcial.exists()) {
          await almacen.parcial.delete();
        }
      } catch (_) {}
      final fallida = tras.copyWith(
        fase: FaseDescarga.error,
        downloadedBytes: 0,
        ultimoError: 'verificacion_${veredicto.fallo?.name}',
      );
      await almacen.guardarEstado(fallida);
      await telemetria.registrar(
        EventoActualizacion.verificacionFallida,
        releaseId: oferta.releaseId,
        error: errorTelemetriaVerificacion(veredicto),
      );
      return fallida;
    }
    await almacen.promoverADefinitivo();
    final lista = tras.copyWith(
      fase: FaseDescarga.lista,
      downloadedBytes: oferta.tamanoBytes,
      limpiarError: true,
    );
    await almacen.guardarEstado(lista);
    return lista;
  }

  /// El estado persistido TAL CUAL, sin reconciliar:
  /// la lectura segura MIENTRAS una pasada escribe (la
  /// reconciliación recorta el parcial a lo persistido
  /// y corrompería la descarga en curso — la pantalla
  /// sondea con esto, nunca con refrescar()).
  Future<EstadoDescarga?> estadoPersistido() async {
    final oferta = _oferta;
    if (oferta == null) return null;
    final almacen = await _almacenDe(oferta);
    return almacen.leerEstado();
  }

  /// Pausa la pasada en curso (se honra entre bloques).
  /// 1.45 (Paso 1): si la pasada corre por la vía NATIVA,
  /// la orden también viaja al servicio Kotlin (sin ella,
  /// el servicio seguiría bajando con el motor en pausa);
  /// sin pasada nativa, la llamada es un no-op.
  void pausar() {
    // A4A-20: la orden también detiene la escalera de
    // auto-reintento que pudiera estar esperando.
    _detenerEscalera = true;
    _descargador?.pedirPausa();
    unawaited(ActualizadorNativo.instancia.descargaNativaPausar());
  }

  /// P5 (corrección del actualizador): cancelar la
  /// pasada de descarga en curso — también la del
  /// parche. El motor corta entre bloques y el estado
  /// vuelve a `ofrecida` con el parcial a salvo.
  void cancelarDescarga() {
    // A4A-20: ídem — la cancelación detiene la escalera.
    _detenerEscalera = true;
    _descargador?.pedirCancelacion();
    unawaited(ActualizadorNativo.instancia.descargaNativaCancelar());
  }

  /// Abre el instalador del sistema para la release ya
  /// verificada, con las guardas del diseño (re-chequeo
  /// remoto y re-verificación barata del definitivo).
  /// SIN guarda de entreno (adaptación 3 de la espec).
  /// 1.44 (§F): el vuelo único de instalar() y la caché
  /// del estado remoto (TTL 2 min): dos toques en
  /// «Instalar» no corren dos instalaciones, y un toque
  /// repetido no repite el viaje de red ni la huella
  /// completa si el estado se confirmó hace nada.
  bool _instalando = false;
  ({String releaseId, EstadoReleaseRemoto estado, DateTime en})?
      _remotoCache;

  Future<EstadoReleaseRemoto> _estadoRemotoParaInstalar(
      String releaseId) async {
    final cache = _remotoCache;
    if (cache != null && cache.releaseId == releaseId) {
      // F1F-03: una diferencia NEGATIVA (reloj atrasado)
      // no es «fresco sin límite»: es caché caducada.
      final edad = DateTime.now().difference(cache.en);
      if (!edad.isNegative && edad < const Duration(minutes: 2)) {
        return cache.estado;
      }
    }
    // El chequeo al tocar va con timeout de 6 s: una
    // red muda no deja el toque colgado (el desenlace
    // es `desconocido` → fail-closed, como sin red).
    final remoto = await fuente
        .estadoRemoto(releaseId)
        .timeout(const Duration(seconds: 6),
            onTimeout: () => EstadoReleaseRemoto.desconocido);
    // F1F-03: `desconocido` NO se cachea — un timeout no
    // puede congelar el veredicto dos minutos.
    if (remoto != EstadoReleaseRemoto.desconocido) {
      _remotoCache =
          (releaseId: releaseId, estado: remoto, en: DateTime.now());
    }
    return remoto;
  }

  Future<ResultadoInstalacion> instalar() async {
    // §F: check-and-set SÍNCRONO antes del primer
    // await — el segundo toque devuelve noLista sin
    // tocar red ni disco (la pantalla además pinta la
    // etapa desde el primer instante).
    if (_instalando) return ResultadoInstalacion.noLista;
    _instalando = true;
    try {
      final r = await _instalar();
      // F1F-03: si el intento no llegó a abrir el
      // instalador, la caché remota no sobrevive: el
      // siguiente toque re-consulta el estado vivo.
      if (r != ResultadoInstalacion.instaladorAbierto) {
        _remotoCache = null;
      }
      return r;
    } finally {
      _instalando = false;
    }
  }

  Future<ResultadoInstalacion> _instalar() async {
    final oferta = _oferta ?? await fuente.ofertaVigente();
    if (oferta == null) return ResultadoInstalacion.noLista;
    _oferta = oferta;
    final almacen = await _almacenDe(oferta);
    final estado = await almacen.leerEstado();
    if (estado == null || estado.fase != FaseDescarga.lista) {
      return ResultadoInstalacion.noLista;
    }
    // Re-chequeo del estado remoto ANTES de instalar:
    // una release revocada — o aún en borrador (Yunque
    // 1.0, E-4) — no se instala ni verificada.
    final remoto = await _estadoRemotoParaInstalar(oferta.releaseId);
    if (remoto == EstadoReleaseRemoto.revocada ||
        remoto == EstadoReleaseRemoto.borrador) {
      await almacen.descartar();
      return ResultadoInstalacion.revocada;
    }
    // Yunque 1.43 (A-01): tampoco se instala si el
    // estado vivo NO se pudo confirmar (`desconocido`:
    // el manifiesto fresco ya no ofrece esta release —
    // la forma natural de retirarla — o no hubo
    // respuesta). Fail-closed SIN descartar: lo
    // descargado y verificado se conserva y, si la
    // release sigue viva, el siguiente refresco lo
    // confirma y el «Instalar» pasa.
    // 1.44 (§G): el resultado es `sinConfirmar`, no el
    // `error` genérico — el instalador nunca se intentó
    // abrir y la pantalla lo dice tal cual.
    if (remoto == EstadoReleaseRemoto.desconocido) {
      return ResultadoInstalacion.sinConfirmar;
    }
    // 1.1 · P-36 (ADJ-YUNQUE-6): re-verificación BARATA
    // del APK definitivo al abrir el instalador. La
    // verificación completa corrió al terminar la
    // descarga, pero entre ese día y el toque en
    // «Instalar» pueden pasar días: si el archivo se
    // corrompió o se sustituyó en disco, la fase
    // «lista» persistida ya no dice la verdad. Tamaño
    // + huella contra la oferta; si no casa, la
    // carpeta se descarta (jamás queda un archivo
    // instalable que no pasó la prueba, como en la
    // verificación de la descarga) y se devuelve
    // error: la banda ofrecerá descargar de nuevo.
    if (!await _definitivoIntegro(almacen, oferta)) {
      await telemetria.registrar(
        EventoActualizacion.verificacionFallida,
        releaseId: oferta.releaseId,
        error: 'reverificacion_instalar',
      );
      await almacen.descartar();
      return ResultadoInstalacion.corrupta;
    }
    if (!await puente.puedeInstalarPaquetes()) {
      return ResultadoInstalacion.sinPermiso;
    }
    final abierto = await puente.instalarApk(almacen.definitivo.path);
    if (!abierto) return ResultadoInstalacion.error;
    await telemetria.registrar(
      EventoActualizacion.instaladorAbierto,
      releaseId: oferta.releaseId,
      versionOrigen: await versionCodeInstalado(),
      versionDestino: oferta.versionCode,
    );
    return ResultadoInstalacion.instaladorAbierto;
  }

  /// P-36: ¿el APK definitivo en disco sigue siendo
  /// EXACTAMENTE el de la oferta (tamaño + SHA-256)?
  /// La huella se compara normalizada, como en la
  /// verificación completa (P-09). Un archivo ausente,
  /// ilegible o distinto = no íntegro.
  Future<bool> _definitivoIntegro(
          AlmacenActualizacion almacen, OfertaActualizacion oferta) =>
      _archivoIntegro(almacen.definitivo, oferta.tamanoBytes, oferta.sha256);

  /// Abre los ajustes del permiso de instalar (cuando
  /// instalar() devolvió sinPermiso).
  Future<bool> abrirAjustesInstalacion() =>
      puente.abrirAjustesInstalacion();

  /// El usuario abandona la actualización: se descarta
  /// la carpeta de la release vigente.
  ///
  /// 1.47 (G147-04 · A5-03/F-02): si la vía nativa está
  /// en curso, antes de borrar se le pide parar y se
  /// espera la parada REAL con cota (8 s): borrar la
  /// carpeta bajo un servicio vivo la resucitaba con
  /// un estado fantasma escrito por el servicio tras
  /// el borrado. Si la cota vence sin parada, NO se
  /// borra nada — el descarte queda para un intento
  /// posterior, con todo intacto.
  Future<void> descartar() async {
    final oferta = _oferta ?? await fuente.ofertaVigente();
    if (oferta == null) return;
    // F1F-04: el descarte detiene TAMBIÉN el motor Dart
    // y una aplicación de parche en curso, no solo la
    // vía nativa — borrar bajo una pasada Dart viva
    // resucitaba la carpeta igual que con el servicio.
    // 1.50 (A4A-16): cancelarDescarga() YA ordena la
    // cancelación nativa (y la del motor): la segunda
    // orden literal de cancelar lo nativo que vivía
    // aquí era una doble cancelación sobre la misma
    // pasada.
    cancelarDescarga();
    await cancelarAplicacion();
    if (!await _hibrido.esperarParadaNativa()) return;
    // 1.50 (A4A-21): el descarte también ESPERA al run
    // Dart en curso (con la misma cota de 8 s y la misma
    // regla fail-closed que la vía nativa): sin esto, una
    // pasada Dart tardía recreaba la carpeta tras el
    // borrado (guardarEstado hace asegurar()) y el
    // descarte dejaba un estado fantasma.
    if (_runActivo != null) {
      final relojRun = Stopwatch()..start();
      while (_runActivo != null &&
          relojRun.elapsed < const Duration(seconds: 8)) {
        await Future<void>.delayed(
            const Duration(milliseconds: 100));
      }
      if (_runActivo != null) return;
    }
    final almacen = await _almacenDe(oferta);
    await almacen.descartar();
    await _limpiarOfrecidaRegistrada(oferta.releaseId);
  }
}

/// DELTA (corrección N-02): el gestor de sesión de
/// actualización — UNA instancia de controlador por
/// proceso, a la que la pantalla se suscribe al abrir y
/// se desuscribe al cerrar, sin crear ni destruir nada.
/// Es lo que hace imposible el bug latente de la vía
/// completa clásica: salir y volver a la pantalla a
/// mitad de descarga ya no crea un segundo controlador
/// cuya reconciliación corrompa la pasada viva.
///
/// ADAPTACIÓN GESTIÓN: la fuente es la mixta REDUCIDA
/// (contenedor + remota staff, sin invitado — ver
/// `actualizador_fuente.dart`) y el hash de instalación
/// de la telemetría sale del `installation_id` que el
/// puente push de Gestión ya mantiene (`PushNativa`),
/// hasheado, nunca en claro.
class GestorSesionActualizacion {
  GestorSesionActualizacion._();

  static final GestorSesionActualizacion instancia =
      GestorSesionActualizacion._();

  FuenteActualizacionSimple? _simple;
  ActualizadorControlador? _controlador;

  /// F1F-04: vuelo único de creación — dos llamadas
  /// concurrentes comparten el MISMO futuro en vez de
  /// crear dos controladores (check-and-set tras awaits
  /// no era atómico).
  Future<ActualizadorControlador>? _creando;

  /// 1.45 (ACT-GEST-APERTURA): la última oferta que el
  /// contenedor conoce, sin pedir nada a la red — la
  /// que las puertas sin oferta propia pasan al abrir
  /// la pantalla, que pinta con ella al instante y ya
  /// comprueba en segundo plano.
  OfertaActualizacion? get ofertaConocida => _simple?.oferta;

  /// El controlador del proceso, creado la primera vez
  /// y reutilizado siempre. [oferta] alimenta el
  /// contenedor de descubrimiento (la cáscara la trae
  /// del manifiesto staff conocido).
  Future<ActualizadorControlador> obtener({
    required OfertaActualizacion? oferta,
  }) {
    final existente = _controlador;
    if (existente != null) {
      final simple = _simple ??= FuenteActualizacionSimple(oferta);
      simple.oferta = oferta;
      return Future.value(existente);
    }
    final enVuelo = _creando;
    if (enVuelo != null) return enVuelo;
    final futuro = _crear(oferta);
    _creando = futuro;
    return futuro.whenComplete(() {
      if (identical(_creando, futuro)) _creando = null;
    });
  }

  Future<ActualizadorControlador> _crear(
      OfertaActualizacion? oferta) async {
    final simple = _simple ??= FuenteActualizacionSimple(oferta);
    simple.oferta = oferta;
    final raiz = await ActualizacionesRaiz.raiz();
    final instalacionId = await PushNativa.instalacionId();
    final telemetria = TelemetriaActualizacion(
      directorioRaiz: raiz,
      hashInstalacion: TelemetriaActualizacion.hashDeInstalacion(
          instalacionId ?? 'gestion-sin-id'),
    );
    final creado = ActualizadorControlador(
      fuente: FuenteActualizacionMixta(
          simple: simple, remota: FuenteActualizacionRemota()),
      puente: ActualizadorNativo.instancia,
      puenteDelta: ActualizadorNativo.instancia,
      telemetria: telemetria,
    );
    _controlador = creado;
    return creado;
  }

  /// Solo para tests: olvida el controlador del proceso.
  void reiniciarParaTest() {
    _controlador = null;
    _simple = null;
    _creando = null;
  }
}
