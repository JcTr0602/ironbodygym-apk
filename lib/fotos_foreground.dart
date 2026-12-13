/// Foreground Service de sincronización en segundo plano.
///
/// v1.2.8 (Paso 5): nació para la subida de fotos.
/// 1.23: se ENCIENDE por fin y drena la tubería COMPLETA con
/// los sellos de Argón (veredicto en cola-123):
/// - El arranque vive en SyncEngine.push() (gancho
///   onArrancarSegundoPlano que registra main.dart), al inicio
///   y antes del candado — nunca en la capa de BD.
/// - Este isolate corre SyncEngine.push(desdeForeground: true,
///   esperarIncidencias: true): ops → fotos → comprobantes →
///   2º uploadOps → fotos de incidencias, todo esperado.
/// - CORTACIRCUITOS: la cola de ops no tiene backoff por op;
///   sin progreso en 3 ticks seguidos, el servicio se detiene
///   (no quema el presupuesto dataSync con el WakeLock puesto)
///   y deja la marca del aviso de pendientes para la UI.
/// - Bandera síncrona de arranque: isRunningService es async
///   y dejaba pasar ráfagas de push() solapados.
///
/// API: flutter_foreground_task v8. El handler NO accede a
/// memoria del isolate principal: inicializa su propio
/// Supabase (la sesión persiste en el almacenamiento de la
/// app, compartido entre isolates).

library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth.dart';
import 'aviso_pendientes.dart';
import 'config.dart';
import 'fotos_cola.dart';
import 'localdb.dart';
import 'sync.dart';

/// Debe llamarse una vez al arrancar la app.
void initForegroundFotos() {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'fotos_upload',
      channelName: 'Subida de fotos',
      channelDescription: 'Subiendo fotos de clientes y suplementos',
      channelImportance: NotificationChannelImportance.LOW,
      priority: NotificationPriority.LOW,
    ),
    iosNotificationOptions: const IOSNotificationOptions(
      showNotification: true,
      playSound: false,
    ),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.repeat(5000),
      autoRunOnBoot: false,
      allowWakeLock: true,
      allowWifiLock: true,
    ),
  );
}

bool _arrancandoFgs = false;
DateTime? _ultimoIntentoArranqueFgs;

/// F1E-19: un disparo de arranque que llega con otro en
/// vuelo (o con la app en pausa) no se consume en
/// silencio: deja un REINTENTO pendiente que el finally
/// del intento en curso dispara al liberarse.
bool _reintentoArranquePendiente = false;

/// 1.50 (A3d-12): el reintento programado vive en un Timer
/// CANCELABLE (antes un Future.delayed inalcanzable) y la
/// parada en curso se marca: mientras [detenerSubidaFotosForeground]
/// no confirma, ningún arranque nuevo puede relanzar el
/// servicio — la importación de respaldo exige el isolate
/// muerto antes de reemplazar la base.
Timer? _timerReintentoArranque;
bool _deteniendoFgs = false;

/// A3d-12: ¿hay mantenimiento activo (importación de
/// respaldo)? Con red de seguridad: un fallo al consultar
/// no bloquea el arranque normal.
Future<bool> _mantenimientoActivoSeguro() async {
  try {
    return await LocalDb.instance.mantenimientoActivo();
  } catch (_) {
    return false;
  }
}

/// 1.50 (A3d-10): ¿el reintento pendiente se programa AHORA?
/// En pausa NO: antes, la rama de pausa marcaba el
/// reintento y el finally lo reprogramaba a los 450 ms; el
/// nuevo intento volvía a marcar y reprogramar — sondeo
/// indefinido cada 450 ms mientras la app siguiera pausada.
/// En pausa el pendiente queda marcado, sin temporizador, y
/// lo recoge el próximo arranque en primer plano (la vuelta
/// a resumed dispara push y con él este arranque). Sin
/// estado conocido (null, isolates de fondo) se programa
/// como siempre. PURO, testeable.
bool reintentoArranqueDebeProgramarse({
  required bool pendiente,
  required AppLifecycleState? estado,
}) =>
    pendiente &&
    (estado == null || estado == AppLifecycleState.resumed);

/// 1.49 S-A3 (A3d-06): el userId de la sesión, tolerante a
/// AuthService aún no listo — la extracción con try/catch se
/// repetía en el arranque, en el aviso del cortacircuitos y
/// en el catch del tick.
String? _userIdFgs() {
  try {
    return AuthService().userId;
  } catch (_) {
    return null;
  }
}

/// A3d-06: el total de trabajo propio que mantiene vivo al
/// FGS (ops del usuario + fotos reclamables + comprobantes +
/// fotos de incidencias), ensamblado en UN sitio: lo usan el
/// arranque y el catch del tick con las ops de
/// conteoPendientesSync.
Future<int> _totalTrabajoFgs() async {
  final conteo =
      await LocalDb.instance.conteoPendientesSync(_userIdFgs());
  final fotos =
      await FotosColaService.instance.contarPendientesReclamables();
  final comprobantes =
      await LocalDb.instance.contarComprobantesSinSubir();
  final fotosInc =
      await LocalDb.instance.contarFotosIncidenciasPendientes();
  return conteo.porSubir + conteo.conError + fotos + comprobantes + fotosInc;
}

/// Arranca el servicio si hay trabajo reclamable (ops por
/// subir o fotos reclamables). Sellos:
/// - Bandera SÍNCRONA: dos push() en ráfaga no duplican el
///   intento (isRunningService es async y llegaba tarde).
/// - Debounce de 400 ms entre intentos.
/// - SOLO en primer plano (resumed): Android 14+ prohíbe
///   arrancar un FGS desde fondo; en los isolates de fondo el
///   lifecycle es null y el arranque se salta solo.
Future<void> iniciarSubidaFotosForeground() async {
  // A3d-12: con una parada en curso (importación de
  // respaldo), un arranque concurrente NO relanza el
  // servicio ni deja reintento: la parada manda.
  if (_deteniendoFgs) return;
  if (_arrancandoFgs) {
    // F1E-19: el disparo no se pierde: queda reintento
    // pendiente para cuando el intento en vuelo termine.
    _reintentoArranquePendiente = true;
    return;
  }
  _arrancandoFgs = true;
  try {
    // A3d-12: en mantenimiento (la base se está
    // reemplazando) no se arranca ni se consume el intento:
    // el FGS reabriría la base en pleno reemplazo.
    if (await _mantenimientoActivoSeguro()) return;
    final ahora = DateTime.now();
    final ultimo = _ultimoIntentoArranqueFgs;
    if (ultimo != null &&
        ahora.difference(ultimo) <
            const Duration(milliseconds: 400)) {
      // 1.50 (A3d-09): la rama de debounce también deja
      // reintento pendiente (F1E-19), como las de
      // concurrencia y pausa — antes retornaba sin marcar
      // y un disparo en esa ventana (p. ej. un cobro justo
      // tras una comprobación vacía) se perdía.
      _reintentoArranquePendiente = true;
      return;
    }
    if (WidgetsBinding.instance.lifecycleState !=
        AppLifecycleState.resumed) {
      // F1E-19: una llamada en pausa NO consume el intento
      // (antes fijaba _ultimoIntentoArranqueFgs y la
      // primera útil al reanudar dentro de 400 ms rebotaba
      // en el debounce): el sello solo se pone al intentar
      // el arranque de verdad, y queda reintento pendiente.
      _reintentoArranquePendiente = true;
      return;
    }
    _ultimoIntentoArranqueFgs = ahora;
    if (await FlutterForegroundTask.isRunningService) return;
    // Argón #8-7 (vigente): contar solo RECLAMABLES o el
    // servicio arrancaba para detenerse al primer tick cuando
    // solo quedaba una 'original' diferida por QoS. 1.23: las
    // ops también son motivo de arranque (el servicio drena
    // la tubería completa, no solo fotos) — y solo las del
    // USUARIO ACTUAL (delta del panel: countPendingOps cuenta
    // también las de otro usuario del mismo teléfono, que este
    // isolate no puede subir, y arrancar por ellas era ruido).
    // 1.49 S-A3 (A3d-01): los cuatro conteos del arranque se
    // lanzan a la vez y se esperan en orden (antes: cuatro
    // rondas secuenciales a la BD antes de poder arrancar).
    final fFotosReclamables =
        FotosColaService.instance.contarPendientesReclamables();
    final fConteo =
        LocalDb.instance.conteoPendientesSync(_userIdFgs());
    final fComprobantes =
        LocalDb.instance.contarComprobantesSinSubir();
    final fFotosInc =
        LocalDb.instance.contarFotosIncidenciasPendientes();
    final fotosReclamables = await fFotosReclamables;
    final conteo = await fConteo;
    final ops = conteo.porSubir + conteo.conError;
    // Auditoría Definitiva (B-12): el servicio drena la
    // tubería COMPLETA (cabecera de este archivo) pero
    // arrancaba contando solo fotos y ops: con solo
    // comprobantes o fotos de incidencias por subir, nunca
    // arrancaba. Esas dos cuentas también son motivo de
    // arranque (y de parada/progreso en el tick).
    final comprobantesSinSubir = await fComprobantes;
    final fotosIncSinSubir = await fFotosInc;
    if (fotosReclamables == 0 &&
        ops == 0 &&
        comprobantesSinSubir == 0 &&
        fotosIncSinSubir == 0) {
      return;
    }
    // A3d-16: el resultado se comprueba — un startService
    // fallido sin excepción ya no se da por arrancado.
    final rArranque = await FlutterForegroundTask.startService(
      notificationTitle: 'Sincronizando Iron Body',
      notificationText: 'Subiendo cambios pendientes…',
      callback: _foregroundCallback,
    );
    if (!resultadoPeticionServicioOk(rArranque)) {
      debugPrint('[Foreground] arranque falló: '
          '${(rArranque as ServiceRequestFailure).error}');
    }
  } catch (e) {
    // El FGS es una ayuda: si el arranque falla (permiso,
    // fabricante), la sync normal de la app sigue intacta.
    // 1.49 S-A3 (A3d-13): el fallo QUEDA REGISTRADO — antes se
    // descartaba en silencio y un fallo de permiso/OEM/BD era
    // indistinguible de «sin trabajo».
    debugPrint('[Foreground] arranque falló: $e');
  } finally {
    _arrancandoFgs = false;
    // F1E-19: el reintento pendiente se dispara una vez,
    // pasado el debounce, sin bloquear a este llamador.
    // A3d-10: solo si procede programarlo AHORA — en pausa
    // el pendiente queda marcado y sin temporizador (fuera
    // el sondeo de 450 ms en segundo plano).
    if (reintentoArranqueDebeProgramarse(
        pendiente: _reintentoArranquePendiente,
        estado: WidgetsBinding.instance.lifecycleState)) {
      _reintentoArranquePendiente = false;
      // A3d-12: Timer cancelable — detenerSubidaFotosForeground
      // lo apaga para que un reintento ya programado no
      // relance el servicio durante la importación.
      _timerReintentoArranque?.cancel();
      _timerReintentoArranque = Timer(
        const Duration(milliseconds: 450),
        () {
          _timerReintentoArranque = null;
          iniciarSubidaFotosForeground();
        },
      );
    }
  }
}

/// Detiene el servicio si corre (lo usa la importación de
/// respaldo: el FGS tiene la MISMA base abierta en su isolate
/// y no puede quedar vivo mientras el archivo se reemplaza).
/// F1E-19: devuelve si PARÓ (true también si no corría) o
/// si FALLÓ al parar (false): antes tragaba cualquier
/// fallo y devolvía void — la API no distinguía «parado»
/// de «falló al parar» en una operación que reemplaza la
/// base entera, y la importación lo exige o lo dice.
Future<bool> detenerSubidaFotosForeground() async {
  // 1.50 (A3d-12): primero se apaga todo lo que podría
  // RELANZAR el servicio — el reintento pendiente y su
  // Timer — y los arranques quedan bloqueados hasta que
  // la parada se confirma (bandera _deteniendoFgs, que
  // iniciarSubidaFotosForeground comprueba al entrar, y
  // el mantenimiento activo durante toda la importación).
  _reintentoArranquePendiente = false;
  _timerReintentoArranque?.cancel();
  _timerReintentoArranque = null;
  _deteniendoFgs = true;
  try {
    if (await FlutterForegroundTask.isRunningService) {
      // A3d-16: stopService no lanza, DEVUELVE el fallo —
      // devolver true sin mirar el resultado dejaba a la
      // importación reemplazar la base con el isolate vivo.
      // «No iniciado» al parar vale como parado.
      final r = await FlutterForegroundTask.stopService();
      return resultadoPeticionServicioOk(r, noIniciadoVale: true);
    }
    return true;
  } catch (_) {
    return false;
  } finally {
    _deteniendoFgs = false;
  }
}

/// 1.50 (A3d-16): ¿una petición al servicio se dio por
/// buena? En flutter_foreground_task 8.17.0, startService /
/// stopService / updateService NUNCA lanzan: devuelven
/// ServiceRequestSuccess o ServiceRequestFailure(error) —
/// ignorar el retorno daba por bueno un fallo reportado
/// sin excepción (la importación de respaldo se fiaba de
/// un «parado» que podía no serlo). Al parar, un
/// ServiceNotStartedException ES el estado buscado y vale
/// como éxito solo si [noIniciadoVale]. PURO, testeable.
bool resultadoPeticionServicioOk(ServiceRequestResult resultado,
    {bool noIniciadoVale = false}) {
  if (resultado is ServiceRequestSuccess) return true;
  if (resultado is ServiceRequestFailure) {
    return noIniciadoVale &&
        resultado.error is ServiceNotStartedException;
  }
  return false;
}

/// A3d-16: parada del servicio desde el handler, con el
/// resultado COMPROBADO (un stopService fallido se registra,
/// no se da por bueno en silencio). Nunca lanza.
Future<void> _pararServicioFgs() async {
  try {
    final r = await FlutterForegroundTask.stopService();
    if (!resultadoPeticionServicioOk(r, noIniciadoVale: true)) {
      debugPrint('[Foreground] stopService falló: '
          '${(r as ServiceRequestFailure).error}');
    }
  } catch (e) {
    debugPrint('[Foreground] stopService lanzó: $e');
  }
}

/// Estado REAL de la exención de batería del paquete (la
/// exención es por PAQUETE, no por usuario).
///
/// 1.24.2 (auditoría sync M3-H01/M5-A2): hasta hoy un error al
/// comprobar se disfrazaba de `false` y la app afirmaba «sin
/// exención» sin saberlo. El tercer estado lo separa.
enum EstadoExencionBateria { activa, inactiva, desconocida }

Future<EstadoExencionBateria> estadoExencionBateria() async {
  try {
    final v =
        await FlutterForegroundTask.isIgnoringBatteryOptimizations;
    return v
        ? EstadoExencionBateria.activa
        : EstadoExencionBateria.inactiva;
  } catch (_) {
    return EstadoExencionBateria.desconocida;
  }
}

/// ¿El paquete ya está exento? Solo `true` si se COMPROBÓ.
Future<bool> exencionBateriaActiva() async =>
    await estadoExencionBateria() == EstadoExencionBateria.activa;

/// Resultado de pedir la exención (para que la UI pueda decir
/// qué pasó en vez de callar).
enum ResultadoPedirExencion { yaActiva, pedida, error }

/// Pide la exención de batería y deja la meta local
/// `bateria_exencion_pedida` (sello de Argón: se verifica el
/// estado nativo y se recuerda que ya se pidió, para no
/// repetir el diálogo). NO se llama tras el login: el diálogo
/// del sistema pone la app en pausa y cortaría el arranque;
/// la pide el dueño desde Ajustes, a mano.
///
/// 1.24.2: devuelve el resultado — antes tragaba todo error
/// en un catch vacío y el botón parecía muerto (y faltaba el
/// permiso en el manifiesto, sin el cual el diálogo ni abre).
Future<ResultadoPedirExencion> solicitarExencionBateria() async {
  try {
    // 1.50 (A3d-08): el sello «pedida» se escribe SOLO tras
    // el éxito (ya activa o diálogo pedido). Antes se
    // escribía ANTES de comprobar/pedir: si algo lanzaba,
    // la función devolvía `error` pero la meta ya decía
    // «pedida» y el reintento quedaba cerrado.
    if (await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await LocalDb.instance.setMeta('bateria_exencion_pedida', '1');
      return ResultadoPedirExencion.yaActiva;
    }
    await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    await LocalDb.instance.setMeta('bateria_exencion_pedida', '1');
    return ResultadoPedirExencion.pedida;
  } catch (_) {
    return ResultadoPedirExencion.error;
  }
}

@pragma('vm:entry-point')
void _foregroundCallback() {
  FlutterForegroundTask.setTaskHandler(_SyncTaskHandler());
}

/// Qué hace el FGS tras un tick de drenado (PURO, testeable).
enum DecisionTickFgs {
  /// Hubo progreso y queda trabajo: seguir, actualizando la
  /// notificación.
  seguir,

  /// No queda trabajo reclamable: detenerse, misión cumplida.
  detenerTerminado,

  /// Sin progreso pero aún bajo el límite del cortacircuitos:
  /// seguir esperando al siguiente tick.
  contarSinProgreso,

  /// G41 (AUD-CONFIRMACIONES A3): sin progreso porque la
  /// única op viva está en su ventana de retención (aún no
  /// es reclamable): seguir esperando SIN contar el tick
  /// como sin-progreso. Sin esto, el cortacircuitos
  /// apagaba el servicio a los ~15-20 s, justo cuando la
  /// retención del cobro vencía y la op podía subir.
  esperarRetencion,

  /// Sin progreso hasta el límite: detenerse por
  /// cortacircuitos (y avisar si quedan pendientes propios).
  detenerCortacircuitos,
}

/// La regla del cortacircuitos: [progreso] = ops aplicadas +
/// fotos reclamables que bajaron en el tick; [quedan] = sigue
/// habiendo trabajo reclamable; [ticksSinProgreso] = ticks
/// seguidos sin progreso ANTES de este.
DecisionTickFgs decisionTickFgs({
  required int progreso,
  required bool quedan,
  required int ticksSinProgreso,
  int maxTicksSinProgreso = 3,
  // G41 (AUD-CONFIRMACIONES A3): la falta de progreso se
  // debe a una op en retención por vencer (ver
  // LocalDb.hayRetencionPorVencer): ese tick ESPERA, no
  // falla — no alimenta el cortacircuitos.
  bool esperandoRetencion = false,
}) {
  if (!quedan) return DecisionTickFgs.detenerTerminado;
  if (progreso > 0) return DecisionTickFgs.seguir;
  if (esperandoRetencion) return DecisionTickFgs.esperarRetencion;
  if (ticksSinProgreso + 1 >= maxTicksSinProgreso) {
    return DecisionTickFgs.detenerCortacircuitos;
  }
  return DecisionTickFgs.contarSinProgreso;
}

class _SyncTaskHandler extends TaskHandler {
  /// Reentrancia: onRepeatEvent se dispara cada 5 s; un drenado
  /// puede tardar mucho más y no deben solaparse dos corridas.
  bool _procesando = false;

  /// Cortacircuitos: ticks seguidos sin subir ninguna op ni
  /// foto. A los 3, el servicio se rinde (la red no da más) en
  /// vez de girar con WakeLock hasta agotar el presupuesto.
  int _ticksSinProgreso = 0;
  static const _maxTicksSinProgreso = 3;

  /// C-6: ticks seguidos en que push() no corrió por falta de
  /// sesión. Al llegar al mismo límite del cortacircuitos, el
  /// servicio se detiene: sin sesión no hay cura esperando.
  /// 1.50 (A3d-11): el tope cubre AHORA cualquier motivo de
  /// no-corrió (también el candado ajeno persistente): un
  /// motivo que no se cura esperando no puede dejar el
  /// servicio despertando cada 5 s para siempre.
  int _ticksSinCorrer = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // 1.35 (campo 1.34 nº 7): este isolate es de FONDO y no
    // es dueño del refresco — el pipeline de sesión
    // (AuthService) solo constatará la sesión persistida y
    // diferirá sin rotar jamás el token compartido.
    AuthService.esIsolateDeFondo = true;
    WidgetsFlutterBinding.ensureInitialized();
    try {
      // 1.32 (O2F2S, AP-5 — residual del Foreground
      // Service): MISMA forma que el isolate de
      // WorkManager (main.dart). Este isolate inicializaba
      // Supabase con las opciones por defecto
      // (autoRefreshToken: true): al recuperar la sesión
      // persistida podía refrescar y ROTAR el refresh
      // token compartido, dejando al isolate principal con
      // el token viejo en memoria — fuera del intervalo de
      // reutilización, el servidor revoca la familia
      // entera y mueren todas las sesiones (AP-5,
      // verificado contra gotrue 2.27.2).
      // - Con la sesión persistida caducada (o a ≤120 s)
      //   NO se inicializa ni se refresca: los ticks verán
      //   «sin sesión» y el cortacircuitos C-6 detiene el
      //   servicio; el refresco queda para el primer
      //   plano, dueño del token.
      // - Con sesión vigente, se inicializa SIN
      //   auto-refresco y se adopta la sesión tal cual.
      if (await sesionPersistidaCaducadaParaFondo()) return;
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.anonKey,
        authOptions:
            const FlutterAuthClientOptions(autoRefreshToken: false),
      );
    } catch (e) {
      // Si ya estaba inicializado, continuar.
      // A3d-13: con registro, como el arranque.
      debugPrint('[Foreground] onStart: inicialización con error: $e');
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // v8: onRepeatEvent es void, delegamos al async.
    _procesar();
  }

  Future<void> _procesar() async {
    if (_procesando) return;
    _procesando = true;
    try {
      // Barrera de mantenimiento (importación de respaldo):
      // este isolate no toca la base mientras se reemplaza.
      if (await LocalDb.instance.mantenimientoActivo()) {
        await _pararServicioFgs(); // A3d-16: resultado comprobado
        return;
      }
      // Auditoría Definitiva (B-11): el progreso de fotos se
      // mide por el delta de COMPLETADAS, no de reclamables —
      // una foto que entra en backoff deja de ser reclamable
      // sin haber subido y «progresaba» en falso, reiniciando
      // el cortacircuitos con la red caída. (B-12): los
      // comprobantes y las fotos de incidencias cuentan para
      // progreso y para la parada, como en el arranque.
      // A3d-01: los tres conteos previos al push, en paralelo.
      final fCompletadasAntes =
          FotosColaService.instance.contarCompletadas();
      final fComprobantesAntes =
          LocalDb.instance.contarComprobantesSinSubir();
      final fFotosIncAntes =
          LocalDb.instance.contarFotosIncidenciasPendientes();
      final completadasAntes = await fCompletadasAntes;
      final comprobantesAntes = await fComprobantesAntes;
      final fotosIncAntes = await fFotosIncAntes;
      SyncResultado? res;
      Object? fallo;
      try {
        res = await SyncEngine.instance.push(
            desdeForeground: true, esperarIncidencias: true);
      } catch (e) {
        // push() propaga el fallo de red: cuenta como un tick
        // sin progreso para el cortacircuitos.
        fallo = e;
      }
      // Delta del panel: un push que NO CORRIÓ (otro isolate
      // tiene el candado, no hay sesión o hay mantenimiento)
      // NO es un fallo de red: este tick no cuenta para el
      // cortacircuitos, no detiene el servicio y no deja
      // aviso. Se espera al siguiente tick.
      if (res != null && !res.corrio) {
        // Auditoría Definitiva (C-6): la excepción es la falta
        // de sesión PERSISTENTE — ese estado no se cura
        // esperando (nadie va a entrar desde el isolate de
        // fondo) y el servicio seguiría despertando cada 5 s
        // para siempre. Tras los mismos ticks del
        // cortacircuitos seguidos sin sesión, se detiene; el
        // próximo arranque en primer plano lo relanza si hay
        // sesión y trabajo.
        // A3d-11: cualquier motivo cuenta para el tope —
        // sinSesion (C-6) y también candado ajeno o
        // mantenimiento persistentes.
        _ticksSinCorrer++;
        if (_ticksSinCorrer >= _maxTicksSinProgreso) {
          await _pararServicioFgs(); // A3d-16
        }
        return;
      }
      _ticksSinCorrer = 0;
      // A3d-01: los cuatro conteos posteriores, en paralelo.
      final fReclamablesDespues =
          FotosColaService.instance.contarPendientesReclamables();
      final fCompletadasDespues =
          FotosColaService.instance.contarCompletadas();
      final fComprobantesDespues =
          LocalDb.instance.contarComprobantesSinSubir();
      final fFotosIncDespues =
          LocalDb.instance.contarFotosIncidenciasPendientes();
      final reclamablesDespues = await fReclamablesDespues;
      final completadasDespues = await fCompletadasDespues;
      final comprobantesDespues = await fComprobantesDespues;
      final fotosIncDespues = await fFotosIncDespues;
      // Deltas con suelo en 0: la limpieza de huérfanos puede
      // BORRAR filas completadas entre las dos lecturas, y ese
      // descenso no es progreso negativo ni positivo.
      int delta(int antes, int despues, {bool invertido = false}) {
        final d = invertido ? antes - despues : despues - antes;
        return d > 0 ? d : 0;
      }

      final fotosSubidas =
          delta(completadasAntes, completadasDespues);
      final progreso = (res?.subidos ?? 0) +
          fotosSubidas +
          delta(comprobantesAntes, comprobantesDespues,
              invertido: true) +
          delta(fotosIncAntes, fotosIncDespues, invertido: true);
      final quedanReclamables = reclamablesDespues > 0 ||
          comprobantesDespues > 0 ||
          fotosIncDespues > 0 ||
          (res != null && (res.porSubir > 0 || res.conError > 0));
      // G41 (AUD-CONFIRMACIONES A3): sin progreso, ¿la
      // causa viva es una retención por vencer? (la op del
      // cobro en su ventana de 15 s: cuenta como pendiente
      // en el resultado del push pero aún no es reclamable).
      // Solo se consulta la BD cuando el tick no progresó.
      final esperandoRetencion = progreso == 0 &&
          await LocalDb.instance.hayRetencionPorVencer();
      final decision = decisionTickFgs(
        progreso: progreso,
        // Si push() lanzó, el estado de las ops se desconoce:
        // se asume que queda trabajo y manda el cortacircuitos,
        // no una parada inmediata disfrazada de «terminado».
        quedan: res == null || quedanReclamables,
        ticksSinProgreso: _ticksSinProgreso,
        maxTicksSinProgreso: _maxTicksSinProgreso,
        esperandoRetencion: esperandoRetencion,
      );
      switch (decision) {
        case DecisionTickFgs.detenerTerminado:
          await _pararServicioFgs(); // A3d-16
        case DecisionTickFgs.esperarRetencion:
          // G41 A3: la op está en su ventana de retención:
          // el tick no cuenta como sin-progreso ni detiene
          // el servicio. Al vencer la ventana, el siguiente
          // tick la sube y el contador se reinicia por
          // progreso. (El break es necesario: un case vacío
          // caería en el cuerpo de `seguir`.)
          break;
        case DecisionTickFgs.seguir:
          _ticksSinProgreso = 0;
          // A3d-16: el resultado de updateService también se
          // comprueba (un fallo reportado no es un éxito).
          final rUpdate = await FlutterForegroundTask.updateService(
            notificationTitle: 'Sincronizando Iron Body',
            notificationText: reclamablesDespues > 0
                ? 'Quedan $reclamablesDespues fotos y cambios…'
                : 'Subiendo cambios pendientes…',
          );
          if (!resultadoPeticionServicioOk(rUpdate)) {
            debugPrint('[Foreground] updateService falló: '
                '${(rUpdate as ServiceRequestFailure).error}');
          }
        case DecisionTickFgs.contarSinProgreso:
          _ticksSinProgreso++;
        case DecisionTickFgs.detenerCortacircuitos:
          // Sello de Argón: SOLO aquí — cortacircuitos con
          // pendientes PROPIOS reclamables — nace el aviso. El
          // FGS no tiene canal de notificaciones: deja la marca
          // y la UI la muestra al volver a primer plano.
          // F1E-19: la marca nace con TODO lo que queda por
          // subir, no solo las ops — si push() lanzó (res ==
          // null) o solo quedan fotos/comprobantes/fotos de
          // incidencia, el aviso también nace: los
          // comprobantes son evidencia de pagos y creerlos
          // subidos sin estarlo es el daño.
          final propios = (res?.porSubir ?? 0) +
              (res?.conError ?? 0) +
              reclamablesDespues +
              comprobantesDespues +
              fotosIncDespues;
          if (propios > 0) {
            await AvisoPendientesSync.dejarMarca(propios,
                userId: _userIdFgs());
          }
          if (fallo != null) {
            debugPrint(
                '[Foreground] cortacircuitos tras fallo: $fallo');
          }
          await _pararServicioFgs(); // A3d-16
      }
    } catch (e) {
      debugPrint('[Foreground] error: $e');
      // F1E-19: las excepciones del tick FUERA de push()
      // (chequeo de mantenimiento, conteos previos y
      // posteriores, decisión) también alimentan el
      // cortacircuitos: antes caían solo a este debugPrint
      // y un error persistente de BD repetía el fallo cada
      // 5 s con WakeLock hasta que Android matara el
      // servicio. Al límite, se deja la marca de aviso con
      // lo que se pueda contar y el servicio se detiene.
      _ticksSinProgreso++;
      if (_ticksSinProgreso >= _maxTicksSinProgreso) {
        try {
          // A3d-06: el total sale de _totalTrabajoFgs, el
          // mismo ensamblado del arranque.
          final quedan = await _totalTrabajoFgs();
          if (quedan > 0) {
            await AvisoPendientesSync.dejarMarca(quedan,
                userId: _userIdFgs());
          }
        } catch (_) {}
        // A3d-16: la parada del cortacircuitos por error
        // también va comprobada (_pararServicioFgs no lanza).
        await _pararServicioFgs();
      }
    } finally {
      _procesando = false;
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {}

  @override
  void onNotificationButtonPressed(String id) {}
}
