/// Iron Body Gym — APK offline-first para entrenadores.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import 'acceso_bloqueo.dart';
import 'app_log.dart';
import 'auth.dart';
import 'aviso_pendientes.dart';
import 'config.dart';
import 'copia_automatica.dart';
import 'crash_report.dart';
import 'errores_sync.dart';
import 'fotos_cola.dart';
import 'invitados.dart';
import 'localdb.dart';
import 'notificaciones_recordatorios.dart';
import 'push_staff.dart';
import 'recordatorios.dart';
import 'refresco.dart';
import 'sync.dart';
import 'tarifa_especial.dart';
import 'tiempo.dart';
import 'version_app.dart';
import 'fotos_foreground.dart';
import 'theme.dart';
import 'ui/actividad.dart';
import 'ui/arranque_marca.dart';
import 'ui/capa_candado.dart';
import 'ui/componentes.dart';
import 'ui/diseno.dart';
import 'ui/home.dart';
import 'ui/login.dart';

final navigatorKey = GlobalKey<NavigatorState>();

/// v1.5.0 (Bloque G): gancho de fin de sync — tras cada push/pull
/// exitoso se verifican las conversiones de invitados cuya op
/// `inscribir` ya subió, para confirmarlas en Supabase SIN
/// esperar a que alguien abra la bandeja. La verificación es
/// barata: sin conversiones en curso no llama a la red.
Future<void> _verificarConversionesInvitados() async {
  try {
    await InvitadosService().verificarConversiones();
  } catch (_) {}
}

/// v1.7.0 (panel): tras cada sync exitosa se reconcilia la
/// información pública contra el ajuste local y se reintenta
/// la republicación de lo pendiente (p. ej. el precio del App
/// Plus guardado sin red). Barata: sin pendientes marcados ni
/// ajuste local que reconciliar no llama a la red.
Future<void> _republicarInfoPublicaPendiente() async {
  try {
    await InvitadosService().republicarYReconciliarInfoPublica();
  } catch (_) {}
}

/// 1.50 (A7b-04 · ADJ-150-09): un paso del gancho post-sync
/// con timeout HOLGADO y red propia. Los pasos están
/// construidos como «nunca lanzan», así que el riesgo vivo
/// era el CUELGUE: uno colgado bloqueaba a todos los que
/// venían detrás (recordatorios, copia automática). La cota
/// (30 s) duplica con margen los reintentos de candado
/// SQLite (~15 s) de la copia semanal; el orden en serie NO
/// se toca (sin paralelizar, manda la adjudicación).
Future<void> pasoTrasSyncConTimeout(String nombre, Future<void> paso,
    {Duration cota = const Duration(seconds: 30)}) async {
  try {
    await paso.timeout(cota);
  } catch (e) {
    AppLog.error('app', 'tras_sync_paso_fallo', d: '$nombre: $e');
  }
}

/// Gancho de fin de sync registrado en [SyncEngine]: las
/// verificaciones posteriores a un ciclo exitoso, en orden.
/// Cada una va con su propio try/catch y ninguna bloquea al
/// motor ni a la otra.
Future<void> _trasSyncExitosa() async {
  await pasoTrasSyncConTimeout(
      'conversiones', _verificarConversionesInvitados());
  await pasoTrasSyncConTimeout(
      'republicar', _republicarInfoPublicaPendiente());
  // Q2 (1.20): siembra local de tarifas legacy con el espejo
  // fresco (nunca lanza; la canónica nace en el servidor y
  // baja por el espejo, esto cubre el hueco entre tanto).
  await pasoTrasSyncConTimeout('tarifas', sembrarTarifasLegacy());
  // 23/25: reprogramar avisos de recordatorios con la lista fresca
  // (nunca lanza; en el isolate de fondo el canal no existe y se
  // ignora en silencio).
  await pasoTrasSyncConTimeout('avisos', AvisosRecordatorios.sincronizar());
  // 1.28 (M1-B6): copia de seguridad automática semanal.
  // Corre AQUÍ (gancho post-sync), no dentro del ciclo: la
  // copia en frío toma el candado con reintentos y dentro
  // del ciclo esperaría ~15 s para registrar un fallo
  // espurio. Ella misma decide si toca (≥7 días) y nunca
  // lanza; el fallo queda visible en la Salud del sync.
  await pasoTrasSyncConTimeout('copia', copiaAutomaticaSiToca());
}

/// Tarea en segundo plano (punto 21): sube lo pendiente aunque la app
/// esté cerrada. Todo va en try/catch: si falla, se reintenta luego.
/// 1.23 (sello de Argón): el resultado es HONESTO — si el ciclo no
/// corrió o quedaron pendientes propios, devuelve false y
/// WorkManager reintenta la tarea, en vez del «true» de siempre
/// que enterraba los fallos. Y el push ESPERA las fotos de
/// incidencias: en este isolate, el disparo sin esperar moría al
/// retornar el callback.
/// AP-5: la pre-guardia de caducidad de los isolates de
/// fondo vive en auth.dart (`sesionPersistidaCaducadaParaFondo`),
/// compartida con el Foreground Service de fotos — una
/// sola fuente para la regla.

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      // 1.35 (campo 1.34 nº 7): este isolate es de FONDO y
      // no es dueño del refresco — el pipeline de sesión
      // (AuthService) solo constatará la sesión persistida
      // y diferirá la tarea si venció, sin rotar jamás el
      // token compartido a espaldas del principal.
      AuthService.esIsolateDeFondo = true;
      WidgetsFlutterBinding.ensureInitialized();
      // AP-5 (forma condicionada de F-5): con la sesión
      // persistida caducada, este isolate NO inicializa ni
      // refresca — devuelve false (WorkManager reintenta)
      // y el refresco queda para el primer plano, dueño del
      // token. Ver sesionPersistidaCaducadaParaFondo
      // (auth.dart).
      if (await sesionPersistidaCaducadaParaFondo()) return false;
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.anonKey,
        // AP-5: sin auto-refresco en el isolate de fondo
        // (con la pre-guardia de arriba, la sesión que aquí
        // se recupera está vigente y se adopta tal cual).
        authOptions:
            const FlutterAuthClientOptions(autoRefreshToken: false),
      );
      SyncEngine.instance.onSyncExitoso = _trasSyncExitosa;
      final auth = AuthService();
      if (!auth.loggedIn) return true;
      final res = await SyncEngine.instance
          .push(esperarIncidencias: true);
      // Yunque B (YB-TRA-01): si el conteo de la cola falló,
      // la subida NO se da por hecha: WorkManager reintenta.
      if (!res.corrio ||
          res.conteoIndeterminado ||
          res.porSubir > 0 ||
          res.conError > 0) {
        return false;
      }
      // Delta del panel: el éxito también exige las OTRAS
      // colas vacías — SyncResultado solo refleja ops_queue y
      // un fallo de fotos/comprobantes tolerado por _doPush no
      // debe disfrazarse de éxito ante WorkManager.
      final fotos = await FotosColaService.instance
          .contarPendientesReclamables();
      if (fotos > 0) return false;
      if (await LocalDb.instance.contarComprobantesPendientes() >
          0) {
        return false;
      }
      if (await LocalDb.instance
              .contarFotosIncidenciasPendientes() >
          0) {
        return false;
      }
      // 1.45 (Avisos entre apps, P-6 + E-1b): tras la subida,
      // la bajada LIGERA de las tablas vigiladas — si otro
      // autor dejó actividad nueva, el aviso sale sin abrir
      // la app. Su guarda (semillas, marcas, banderas) vive
      // en el motor; si no corre, no es un fallo de la tarea.
      try {
        await SyncEngine.instance.pullLigeroAvisos();
      } catch (_) {}
      return true;
    } catch (_) {
      return false;
    }
  });
}

Future<void> _programarSubidaFondo() async {
  try {
    // Yunque B (YB-TRA-09): timeout corto sobre el canal de
    // Workmanager — un cuelgue (que no lanza) dejaba el
    // arranque en negro antes del primer pintado, porque
    // esto se espera en serie antes de runApp. Registrar la
    // tarea de fondo no es imprescindible para pintar: la
    // app ya sincroniza al abrir.
    await Workmanager()
        .initialize(callbackDispatcher)
        .timeout(const Duration(seconds: 5));
    await Workmanager().registerPeriodicTask(
      'ironbody-sync-fondo',
      'subirPendientes',
      frequency: const Duration(hours: 1),
      constraints: Constraints(networkType: NetworkType.connected),
      // 1.23 (sello de Argón): update, no keep — con keep, un
      // cambio futuro de frecuencia/restricciones jamás se
      // aplicaría a la tarea ya registrada.
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    ).timeout(const Duration(seconds: 5));
  } catch (_) {
    // sin segundo plano no se rompe nada: la app sincroniza al abrirse
  }
}

/// 1.23: tarea ÚNICA de subida en segundo plano. Se encola al
/// pasar la app a segundo plano con trabajo reclamable: si el
/// usuario cierra la app justo tras cobrar sin cobertura, el
/// sistema la corre en cuanto haya red, sin esperar a la
/// periódica de 1 h. appendOrReplace (sello de Argón): encolar
/// otra no duplica ni descarta la anterior a la fuerza.
/// 1.49 (A7b-06): el uid de la sesión leído sin lanzar
/// (sin sesión o con el cliente aún no listo devuelve
/// null): UN solo sitio para el bloque try/catch que
/// vivía copiado en los cuatro caminos de sync de este
/// archivo.
String? _uidSeguro(AuthService auth) {
  try {
    return auth.userId;
  } catch (_) {
    return null;
  }
}

/// 1.50 (A7b-16): predicado ÚNICO de «hay trabajo de sync
/// pendiente» para los tres disparos de este archivo (la
/// tarea única al pausar, el push inmediato al volver y el
/// push horario). Antes el one-off y el push al volver
/// miraban solo ops+fotos, mientras el horario miraba
/// además comprobantes, fotos de incidencias y
/// esperando-confirmación: un comprobante podía esperar
/// hasta 1 h sin necesidad. Cuando push() corre, su ciclo
/// ya cubre todas las colas (contrato SYNC-03): unificar
/// el predicado solo adelanta la subida, no cambia el
/// resultado final.
Future<bool> hayTrabajoSyncPendiente(String? uid) async {
  final conteo = await LocalDb.instance.conteoPendientesSync(uid);
  if (conteo.porSubir > 0 ||
      conteo.conError > 0 ||
      conteo.esperandoConfirmacion > 0) {
    return true;
  }
  if (await FotosColaService.instance.contarPendientesReclamables() >
      0) {
    return true;
  }
  if (await LocalDb.instance.contarComprobantesPendientes() > 0) {
    return true;
  }
  if (await LocalDb.instance.contarFotosIncidenciasPendientes() >
      0) {
    return true;
  }
  return false;
}

Future<void> programarOneOffSyncSiPendientes() async {
  try {
    final uid = _uidSeguro(AuthService());
    if (!await hayTrabajoSyncPendiente(uid)) return;
    await Workmanager().registerOneOffTask(
      'ironbody-sync-oneoff',
      'subirPendientes',
      constraints: Constraints(networkType: NetworkType.connected),
      // El sello dice appendOrReplace (no replace): en la API
      // Dart de workmanager 0.10 ese valor se llama `update`
      // (su doc: «maps to appendOrReplace in the native
      // implementation»).
      existingWorkPolicy: ExistingWorkPolicy.update,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(minutes: 10),
    );
  } catch (_) {
    // Sin segundo plano no se rompe nada: la app sincroniza al
    // abrirse y el FGS cubre el primer plano.
  }
}

/// Yunque R4-M1-5: paso de la cadena previa a runApp con
/// red de seguridad. Los pasos DEGRADABLES (bitácora,
/// centinela, tema) no pueden dejar la app en el logo para
/// siempre si un canal de plataforma (prefs/documentos) se
/// cuelga o lanza: con timeout de 10 s se sigue sin ellos y
/// el fallo queda registrado. Supabase.initialize NO pasa
/// por aquí a propósito: sin él no hay arranque posible
/// (sesión, sync y RPC cuelgan de su cliente) y un timeout
/// que lo cortara a mitad dejaría el cliente en un estado
/// peor que la espera.
Future<void> _pasoArranqueDegradable(
    String nombre, Future<void> Function() paso) async {
  try {
    await paso().timeout(const Duration(seconds: 10));
  } catch (e) {
    debugPrint('[arranque] $nombre falló o tardó demasiado: $e');
    try {
      AppLog.error('app', 'arranque_paso_fallo',
          d: '$nombre: $e');
    } catch (_) {}
  }
}

/// 1.49 (A7b-01): la carga del tema arrancada en main()
/// — se solapa con AppLog, el centinela y
/// Supabase.initialize en vez de esperarse recién en
/// _seguirArranque; allí se espera ESTE futuro con la
/// misma red degradable de siempre (timeout de 10 s y
/// puerta runApp intactas: el resultado es el mismo,
/// solo llega antes).
Future<void>? _cargaTemaEnArranque;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 1.49 (A7b-01): el tema empieza a cargar ya. El
  // catchError deja el fallo anotado sin convertirlo en
  // error asíncrono huérfano si la espera de
  // _seguirArranque aún no llegó; esa espera juzga el
  // MISMO futuro con su red degradable.
  _cargaTemaEnArranque =
      ThemeController.load().catchError((Object e) {
        debugPrint('[arranque] tema (adelantado) falló: $e');
      });

  // 1.35 (HZ-2): la tasa de refresco alta se pide UNA
  // sola vez, aquí, tras el binding — nunca por
  // pantalla (un cambio de modo en mitad de la
  // navegación parpadea). Sin await: no retrasa el
  // primer frame y su fallo va tragado dentro.
  unawaited(pedirAltaTasaDeRefresco());
  // E1-G2: la versión real del paquete se empieza a
  // leer ya, sin esperarla — cuando las superficies la
  // pidan estará en caché (VersionApp).
  VersionApp.precargar();
  // v1.3.0 (AppLog v2.0, Gemini #3): interceptores globales.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    AppLog.critico('ui', 'flutter_uncaught',
        contexto: {
          'libreria': '${details.library}',
          'resumen': details.summary.toString(),
        },
        stack: details.stack);
    // Crashlytics (debate Firebase): el mismo error sale
    // también hacia Firebase, saneado antes de cruzar el
    // canal (crash_report.dart es la única puerta).
    unawaited(CrashReport.reportar(
        'flutter', details.exception, details.stack));
  };
  // v1.3.1 (AppLog v3.0): PlatformDispatcher lo maneja AppLog.init().
  // v1.3.1 (AppLog v3.0, Argón Fix A): init DESPUÉS de los handlers
  // de main.dart, para que el encadenamiento de _instalarManejadores()
  // los envuelva en lugar de ser sobrescrito por ellos.
  await _pasoArranqueDegradable('app_log', AppLog.init);
  // Crashlytics: los errores de plataforma los recoge
  // AppLog.init() con su propio manejador encadenado; se
  // envuelve ESE manejador (sin sustituirlo) para que el
  // mismo error viaje también a Firebase, saneado.
  final manejadorPlataformaPrevio = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(CrashReport.reportar('plataforma', error, stack));
    final previo = manejadorPlataformaPrevio;
    if (previo != null) return previo(error, stack);
    return false;
  };
  // v1.3.0 (Gemini #4): verificar cierre anormal previo.
  await _pasoArranqueDegradable(
      'centinela', CentinelaApp.verificarArranque);
  // 1.36 H-C1 (136-327): el arranque mínimo va envuelto —
  // si Supabase.initialize lanza ANTES de runApp, la app ya
  // no muere en silencio: se pinta una pantalla de error
  // con Reintentar que repite SOLO este paso y, si sale,
  // continúa el arranque normal. (Sin timeout a propósito:
  // el motivo R4-M1-5 de arriba sigue mandando.)
  try {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.anonKey,
    );
  } catch (e) {
    debugPrint('[arranque] Supabase.initialize falló: $e');
    runApp(PantallaErrorArranque(
      // Yunque 1.36 (C6-01): el detalle visible sale de la
      // cura de la casa; la excepción cruda queda solo en
      // el debugPrint de arriba, nunca en pantalla.
      detalle: mensajeErrorAmable(e),
      alReintentar: () async {
        await Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: AppConfig.anonKey,
        );
        await _seguirArranque();
      },
    ));
    return;
  }
  await _seguirArranque();
}

/// Pantalla mínima de arranque fallido (1.36 H-C1,
/// 136-327): sin sesión ni datos, solo el aviso y el
/// reintento del paso que lanzó. Si el reintento también
/// falla, la pantalla se queda con el nuevo detalle.
class PantallaErrorArranque extends StatefulWidget {
  final String detalle;
  final Future<void> Function() alReintentar;
  const PantallaErrorArranque(
      {super.key, required this.detalle, required this.alReintentar});

  @override
  State<PantallaErrorArranque> createState() =>
      _PantallaErrorArranqueState();
}

class _PantallaErrorArranqueState extends State<PantallaErrorArranque> {
  bool _reintentando = false;
  String? _detalle;

  Future<void> _reintentar() async {
    if (_reintentando) return;
    setState(() => _reintentando = true);
    try {
      await widget.alReintentar();
      // Éxito: _seguirArranque ya llamó a runApp con la app
      // real y esta pantalla desaparece.
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reintentando = false;
        _detalle = mensajeErrorAmable(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.cloud_off_rounded, size: 48),
                const SizedBox(height: 16),
                const Text(
                  'La app no pudo arrancar',
                  textAlign: TextAlign.center,
                  // 1.36 (cierre de Aplica-136): el literal 20 que
                  // H-C1 dejó aquí rompía el censo de la escalera
                  // cerrada (136-313, test tipografia_136); el rol
                  // de un título de pantalla es tituloPagina (20).
                  style: AppTexto.tituloPagina,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Falló la conexión inicial con el servidor. '
                  'Revisa la conexión y reinténtalo.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  _detalle ?? widget.detalle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _reintentando ? null : _reintentar,
                  child: Text(
                      _reintentando ? 'Reintentando…' : 'Reintentar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Todo el arranque que cuelga de un Supabase ya
/// inicializado (extraído de main en 1.36 H-C1, 136-327,
/// para que el reintento de la pantalla de error continúe
/// exactamente por el mismo camino).
Future<void> _seguirArranque() async {
  // v1.2.9+46 (AppLog): arranque con versión para forense.
  // SYNC-1 B-07: la línea NO espera a la versión —
  // precargar() ya disparó la lectura en main y leer()
  // comparte ese futuro cacheado; si la caché ya trae el
  // valor se anota al momento y, si no, se anota cuando
  // aterrice. El arranque no se queda parado por un dato
  // que solo alimenta un registro.
  final versionEnCache = VersionApp.enCache;
  if (versionEnCache != null) {
    AppLog.info('app', 'inicio', d: 'IronBody Gym $versionEnCache');
  } else {
    unawaited(VersionApp.leer().then(
        (v) => AppLog.info('app', 'inicio', d: 'IronBody Gym $v')));
  }
  // 1.49 (A7b-01): se espera la carga ARRANCADA en
  // main() (solapada con los pasos previos); si por la
  // vía del reintento no hubiera futuro adelantado, se
  // carga aquí como siempre.
  await _pasoArranqueDegradable(
      'tema', () => _cargaTemaEnArranque ?? ThemeController.load());
  // Subida en segundo plano (punto 21): aunque cierren la app.
  // 1.31 (campo 2026-11-09): el registro de WorkManager SALE
  // de la cadena previa a runApp — con el canal colgado, los
  // dos timeouts de 5 s de YB-TRA-09 en serie dejaban hasta
  // ~10 s de pantalla de logo con 3G malo (sin datos, en
  // cambio, todo moría al instante y la app abría al
  // momento). Pintar nunca espera tareas de fondo: se
  // dispara sin await y el registro se completa detrás del
  // primer frame; sus timeouts quedan como cota del propio
  // registro, ya fuera del camino crítico.
  unawaited(_programarSubidaFondo());
  // Sesión vencida -> volver al login con aviso. v1.4.4: la raíz
  // (RaizSesion) ya vuelve a Login sola al desaparecer la sesión;
  // aquí solo se repliegan las pantallas apiladas y se avisa.
  SyncEngine.instance.onSessionExpired = () {
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    final ctx = navigatorKey.currentContext;
    if (ctx != null) {
      // B6/H-04: helper único sobre el messenger capturado de
      // la raíz (limpia la cola y aplica la gramática).
      final messenger = ScaffoldMessenger.of(ctx);
      mostrarSnack(ctx, 'Tu sesión venció. Entra de nuevo.',
          significado: SignificadoChip.alerta,
          messengerState: messenger);
    }
  };
  // v1.5.0 (Bloque G): confirmación automática de conversiones
  // de invitados tras cada sync exitosa (ver SyncEngine).
  // v1.7.0: el mismo gancho reintenta la republicación de la
  // información pública pendiente.
  SyncEngine.instance.onSyncExitoso = _trasSyncExitosa;
  // v1.3.1 (B4): inicializar servicio foreground de fotos.
  initForegroundFotos();
  // 1.23 (sync en 2º plano): el motor arranca el FGS por este
  // gancho al inicio de cada push() (sello de Argón).
  SyncEngine.instance.onArrancarSegundoPlano =
      iniciarSubidaFotosForeground;
  // v1.3.4 (item 3): poda diaria de ops aplicadas viejas en
  // background, guardada por fecha (meta 'ultima_poda_ops');
  // no bloquea el arranque.
  unawaited(LocalDb.instance.podaOpsDiariaSiToca());
  // Q2 (1.20): siembra local de tarifas legacy desde el espejo
  // ya guardado, para que un cobro offline justo tras
  // actualizar la app ya vea las filas seed_legacy_<id>
  // (nunca lanza; también corre tras cada sync exitosa).
  unawaited(sembrarTarifasLegacy());
  // 1.22 R-7: las mutaciones de recordatorios (crear, pausar,
  // eliminar, disparar) re-sincronizan los avisos al momento
  // vía este gancho (sin él, pausar a las 07:50 no cancelaba
  // la alarma de las 08:00 hasta el próximo sync o reinicio).
  ganchoSincronizarAvisos = AvisosRecordatorios.sincronizar;
  // 1.28 (M5-A6/R1M5-5): al cerrar sesión se cancelan
  // TODAS las alarmas de recordatorios (sobreviven al
  // cierre y no deben saltar ya sin sesión).
  // Frente push del staff: el mismo gancho DESVINCULA el
  // token push de la sesión que sale (sin deleteToken,
  // espejo de Clientes), acotado a 4 s y con el fallo
  // tragado: jamás bloquea el cierre.
  AuthService.alCerrarSesion = () async {
    // 1.50 (A7b-12): los TRES pasos van acotados igual
    // (try/catch + timeout de 4 s, el criterio del paso
    // central): antes cancelarTodos (antes) y
    // resetearGobierno (después) iban con await desnudo y
    // un cuelgue/lanzamiento de cualquiera dejaba el cierre
    // de sesión atrapado a mitad.
    try {
      await AvisosRecordatorios.cancelarTodos()
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
    try {
      await PushRegistroStaff()
          .desvincularSesion()
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
    // G-INT-08: el gobierno nativo de avisos (el «suena»
    // por familia) se resetea al salir: el de la cuenta
    // que sale no lo hereda la siguiente en este aparato.
    try {
      await PushNativa.resetearGobierno()
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  };
  // 23/25: programar avisos de recordatorios de hoy (sin sesión
  // no hace nada; tras cada sync se reprograma con lista fresca).
  unawaited(AvisosRecordatorios.sincronizar());
  // 1.21: candado de acceso — evalúa el espejo al arrancar y lo
  // reevalúa tras cada sync y cada cambio de sesión.
  AccesoBloqueoService.instance.iniciar();
  runApp(const IronBodyApp());
}

/// 1.50 (A7b-14): gancho para redisparar el consumo de la
/// ruta de avisos cuando APARECE una sesión. El consumo
/// vive en _IronBodyAppState y la aparición la ve
/// RaizSesion (su stream de auth): sin este puente, una
/// ruta tocada en arranque en frío sin sesión se quedaba
/// sin leer hasta el próximo `resumed`.
void Function()? ganchoConsumirRutaAvisos;

class IronBodyApp extends StatefulWidget {
  const IronBodyApp({super.key});
  @override
  State<IronBodyApp> createState() => _IronBodyAppState();
}

class _IronBodyAppState extends State<IronBodyApp>
    with WidgetsBindingObserver {
  Timer? _pullTimer;
  Timer? _pushTimer;
  Timer? _inicioTimer;
  final _auth = AuthService();

  // 1.50 (A7b-13 · ADJ-150-09): single-flight de la vuelta
  // a primer plano — dos `resumed` dentro de la ventana de
  // 25 s del pipeline de sesión ya no corren en paralelo
  // (registro push, conversiones y push+pull duplicados):
  // la segunda vuelta se coalesce en la que ya corre.
  bool _volverEnCurso = false;

  void _iniciarTimers() {
    _pullTimer ??= Timer.periodic(const Duration(minutes: 2), (_) {
      if (_auth.loggedIn) unawaited(_pullPeriodicoConRed());
    });
    _pushTimer ??= Timer.periodic(const Duration(minutes: 60), (_) {
      if (_auth.loggedIn) unawaited(_pushHorarioSiHayTrabajo());
    });
  }

  /// 1.39 (Fluidez E-3, adjudicación Neon F-G2): el pull del
  /// temporizador, con su red de seguridad. El pull NUNCA sube
  /// ops (su contrato no se toca); al terminar, si corrió y
  /// AHORA hay ops reclamables de verdad (el predicado exacto
  /// de LocalDb.hayOpsReclamablesAhora — jamás el conteo crudo
  /// `porSubir`, que cuenta también las retenidas por la
  /// ventana de Deshacer o por backoff), se encadena un push en
  /// segundo plano como corrida independiente, FUERA del
  /// candado del pull. Así, una op encolada durante el pull no
  /// espera a otra acción del usuario ni al push horario.
  Future<void> _pullPeriodicoConRed() async {
    try {
      final res = await SyncEngine.instance.pull();
      if (!res.corrio) return;
      final uid = _uidSeguro(_auth);
      if (await LocalDb.instance.hayOpsReclamablesAhora(uid)) {
        SyncEngine.instance.pushEnSegundoPlano();
      }
    } catch (_) {
      // El pull ya dejó su rastro (AppLog + meta de error);
      // la red no añade ruido ni puede tumbar el temporizador.
    }
  }

  /// 1.39 (G3, adjudicación N1 nº 23): salida temprana del
  /// push horario. Si no hay NADA que subir en ninguna cola
  /// (ops por subir/con error/esperando confirmación, fotos
  /// reclamables, comprobantes, fotos de incidencias) y el
  /// último error no es de la pierna de subida, el push ni
  /// se intenta: el ciclo horario dejaba de quemar red y
  /// candado cada hora sin trabajo. La comprobación vive
  /// AQUÍ, en el temporizador — NUNCA dentro de push()
  /// (SYNC-03: push() corre siempre su ciclo; sus colas
  /// secundarias — barrido de confirmación, fotos,
  /// comprobantes, fotos de incidencias — dependen de ello).
  /// Ante cualquier duda del chequeo, se empuja igual.
  Future<void> _pushHorarioSiHayTrabajo() async {
    try {
      final uid = _uidSeguro(_auth);
      final pierna = await LocalDb.instance
          .getMeta('last_sync_error_pierna');
      // 1.50 (A7b-16): el predicado de colas es el único
      // compartido; la pierna de subida con error sigue
      // forzando el push horario por su cuenta.
      if (pierna != 'subida' &&
          !await hayTrabajoSyncPendiente(uid)) {
        return;
      }
    } catch (_) {
      // El chequeo jamás bloquea un push dudoso.
    }
    await SyncEngine.instance.push();
  }

  void _detenerTimers() {
    _pullTimer?.cancel();
    _pullTimer = null;
    _pushTimer?.cancel();
    _pushTimer = null;
    // 1.50 (A7b-15): también el de arranque (2 s) — si la
    // app pasa a fondo recién abierta, ya no dispara un
    // SyncEngine.run(esArranque) huérfano en segundo plano.
    _inicioTimer?.cancel();
    _inicioTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _detenerTimers();
      // 1.23: al salir, si queda trabajo reclamable, se deja
      // encolada la tarea única de WorkManager (la red la
      // dispara en cuanto vuelve, sin esperar a la periódica).
      if (_auth.loggedIn) {
        unawaited(programarOneOffSyncSiPendientes());
      }
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_alVolverPrimerPlano());
    }
  }

  /// 1.35 (campo 1.34 nº 7): vuelta a primer plano
  /// SERIALIZADA. La 1.32 (AP-5) ya adoptaba la sesión
  /// persistida al volver, pero la disparaba `unawaited` y
  /// rearmaba timers y pushes en el mismo gesto: un
  /// refresco del motor podía presentar el refresh token
  /// viejo de memoria antes de que la adopción lo
  /// corrigiera — la carrera que el diagnóstico del campo
  /// nº 7 dejó señalada. Ahora el orden es garantizado
  /// para todo el código propio: PRIMERO el pipeline de
  /// sesión (adoptar la persistida si trae otro token y
  /// refrescar si venció) y SOLO DESPUÉS timers,
  /// verificaciones y push. El pipeline nunca lanza; la
  /// cota de 25 s es por la red hostil: vencida, se rearman
  /// los timers igual y el pipeline sigue su curso
  /// serializado detrás (ninguna pasada posterior se le
  /// adelanta).
  Future<void> _alVolverPrimerPlano() async {
    // 1.50 (A7b-13 · ADJ-150-09): single-flight — si ya hay
    // una vuelta en curso, esta se coalesce en ella.
    if (_volverEnCurso) return;
    _volverEnCurso = true;
    try {
      await _alVolverPrimerPlanoInterno();
    } finally {
      _volverEnCurso = false;
    }
  }

  Future<void> _alVolverPrimerPlanoInterno() async {
    // G-INT-09: la red pudo cambiar mientras la app
    // dormía — el memo de línea del motor caduca aquí.
    SyncEngine.instance.invalidarMemoEnLinea();
    try {
      await AuthService()
          .asegurarSesion()
          .timeout(const Duration(seconds: 25));
    } catch (_) {}
    if (!mounted) return;
    _iniciarTimers();
    // v1.5.0 (Bloque G): al volver a primer plano se verifican
    // las conversiones pendientes aunque el ciclo de sync aún
    // no haya corrido (barato: sin conversiones en curso no
    // toca la red).
    if (_auth.loggedIn) {
      // G-INT-06: el registro push se reintenta al
      // volver si el token vigente no consta registrado
      // (arranque sin red o rotación de FCM con la app
      // viva: onNewToken no avisa a Dart y el registro
      // solo corría al arrancar o al loguearse).
      unawaited(PushRegistroStaff().reintentarRegistroSiPendiente());
      unawaited(_verificarConversionesInvitados());
      // 1.23 (pieza que faltaba, sello de Argón): push
      // INMEDIATO al volver si hay reclamables — antes solo
      // se rearmaban los timers y lo pendiente podía esperar
      // hasta 60 min con la app abierta.
      // SYNC-1 B-04: y pull si la bajada está vieja — la
      // vuelta empujaba lo reclamable pero no bajaba nada:
      // los cambios de los demás entrenadores esperaban al
      // pull temporizado (2 min) o al ciclo horario aunque
      // el usuario acabara de volver tras un rato fuera.
      // G-INT-10: ambos en UN solo disparo SECUENCIAL —
      // lanzados como dos unawaited por separado competían
      // por el _conLock del motor y el segundo rebotaba
      // («en curso»), perdiendo su oportunidad inmediata
      // (con trabajo local pendiente, los cambios de los
      // compañeros no bajaban hasta el pull temporizado).
      unawaited(() async {
        await _pushSiReclamablesAlVolver();
        await _pullSiBajadaViejaAlVolver();
      }());
      // 1.23: el aviso de pendientes que el cortacircuitos
      // del FGS hubiera dejado marcado se muestra ahora.
      unawaited(AvisoPendientesSync.mostrarSiPendiente());
      // 1.45 (Avisos P-4): la notificación de actividad
      // tocada con la app viva deja su ruta guardada; al
      // volver a primer plano se consume y se navega.
      unawaited(_consumirRutaAvisos());
    }
  }

  /// SYNC-1 B-04: pull suelto al volver a primer plano si
  /// la última bajada real tiene más de 60 s (o no hubo
  /// ninguna). El pull toma su propio candado: si hay un
  /// ciclo en curso devuelve «en curso» sin tocar nada, así
  /// que dispararlo es seguro aunque coincida con el push
  /// de arriba o con el pull temporizado. Con la bajada
  /// fresca no toca la red (el temporizado de 2 min sigue
  /// cubriendo el régimen continuo; eso no se toca).
  Future<void> _pullSiBajadaViejaAlVolver() async {
    try {
      final ultima = await SyncEngine.instance.ultimaBajadaReal();
      final fresca = syncEsFresca(ultima, ahoraUtcReal(),
          ventana: const Duration(seconds: 60));
      if (fresca) return;
      await SyncEngine.instance.pull();
    } catch (_) {}
  }

  /// Push inmediato al volver a primer plano cuando hay
  /// trabajo reclamable (el predicado único de A7b-16:
  /// ops, fotos, comprobantes, fotos de incidencias y
  /// esperando-confirmación).
  /// Sin reclamables no toca la red: el pull de 2 min y el
  /// push horario cubren el resto.
  Future<void> _pushSiReclamablesAlVolver() async {
    try {
      final uid = _uidSeguro(_auth);
      if (!await hayTrabajoSyncPendiente(uid)) return;
      await SyncEngine.instance.push();
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 1.50 (A7b-14): el consumo de la ruta queda alcanzable
    // para RaizSesion cuando aparezca la sesión.
    ganchoConsumirRutaAvisos =
        () => unawaited(_consumirRutaAvisos());
    // Pull frecuente: ver cambios de otros entrenadores (cada 2 min).
    // Push: subir cambios propios cada hora o manual.
    _iniciarTimers();
    // primer intento al arrancar (si hay sesión guardada)
    // 1.31 (campo 2026-11-09): con presupuesto (esArranque):
    // en red «en negro» este ciclo aborta en segundos en vez
    // de quemar los timeouts de las ~44 tablas durante
    // minutos; el temporizador de 2 min reintenta sin corte.
    _inicioTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      if (_auth.loggedIn) SyncEngine.instance.run(esArranque: true);
    });
    // 1.45 (Avisos P-4): si la app se abrió tocando la
    // notificación de actividad, la ruta guardada por el
    // nativo se consume tras el primer frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumirRutaAvisos());
    });
  }

  /// 1.45 (Avisos entre apps, P-4): consume la ruta pendiente
  /// que dejó el intent de la notificación y navega a
  /// Actividad con el filtro del autor. Solo entiende la ruta
  /// 'actividad' (las del push del staff siguen su propio
  /// consumo y no se tocan: si la ruta no es de avisos, se
  /// descarta en silencio porque leerla ya la consumió el
  /// nativo — el push de staff no usa este canal de rutas
  /// para navegar hoy).
  Future<void> _consumirRutaAvisos() async {
    if (!_auth.loggedIn) return;
    final ruta = await PushNativa.rutaNotificacionPendiente();
    if (ruta == null || ruta.isEmpty) return;
    final uri = Uri.tryParse(ruta);
    if (uri == null || uri.path != 'actividad') return;
    final autor = uri.queryParameters['autor'];
    final desde = uri.queryParameters['desde'];
    if (!mounted) return;
    await navigatorKey.currentState?.push(
      RutaIron<void>(
        builder: (_) => ActividadScreen(
          autorTidFiltro:
              autor != null && autor != 'sistema'
                  ? int.tryParse(autor)
                  : null,
          autorSistemaFiltro: autor == 'sistema',
          desdeIsoFiltro: desde,
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (ganchoConsumirRutaAvisos != null) {
      ganchoConsumirRutaAvisos = null;
    }
    _detenerTimers();
    _inicioTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.mode,
      builder: (_, mode, __) => ValueListenableBuilder<double>(
        valueListenable: ThemeController.fontScale,
        builder: (_, escala, __) => ValueListenableBuilder<bool>(
          valueListenable: ThemeController.modoSol,
          builder: (_, solActivo, __) => ValueListenableBuilder<bool>(
          valueListenable: ThemeController.altoContraste,
          builder: (_, hc, __) => ValueListenableBuilder<bool>(
          // 1.35 (UI-20): «Reducir movimiento» de la app.
          valueListenable: ThemeController.reducirMovimiento,
          builder: (_, reducirMov, __) => MaterialApp(
            builder: (ctx, child) {
              final mq = MediaQuery.of(ctx);
              // La escala de la app se multiplica por la de accesibilidad
              // del sistema, en vez de reemplazarla.
              // Yunque 2.34 (F-9): con TECHO conjunto 1.45
              // (escalaTextoEfectiva): 1.3 × 1.3 = 1.69
              // desbordaba filas calculadas al píxel.
              final sistema = mq.textScaler.scale(1.0);
              final app = MediaQuery(
                data: mq.copyWith(
                  // 1.51 (B6c-02): el factor conjunto de
                  // siempre, servido por el escalador con
                  // suelo por rol operativo (el texto
                  // operativo nunca rinde bajo 12 px; el
                  // microtexto conserva la escala elegida
                  // y el suelo global 0,85 no se toca).
                  textScaler: EscalaTextoOperativa(
                      escalaTextoEfectiva(escala, sistema)),
                  // 1.35 (UI-20): el ajuste de la app se
                  // suma al del sistema; las primitivas
                  // que respetan disableAnimations nacen
                  // puestas con cualquiera de los dos.
                  disableAnimations:
                      mq.disableAnimations || reducirMov,
                ),
                child: child!,
              );
              // 1.21: la capa del candado va sobre el Navigator
              // entero (cubre también diálogos y pantallas
              // apiladas) sin tocar la sesión ni la cola.
              return ValueListenableBuilder<BloqueoVigente?>(
                valueListenable: AccesoBloqueoService.instance.vigente,
                builder: (_, bloqueo, __) {
                  if (bloqueo != null) {
                    return Stack(
                      children: [
                        app,
                        Positioned.fill(child: CapaCandado(bloqueo: bloqueo)),
                      ],
                    );
                  }
                  // Yunque B (YB-TRA-10): espejo del candado
                  // sin verificar tras importar una copia —
                  // aviso fino y persistente hasta que el
                  // primer pull lo refresque (sin bloquear el
                  // uso: la decisión de exigir sync antes de
                  // abrir queda como decisión de producto).
                  return ValueListenableBuilder<bool>(
                    valueListenable:
                        AccesoBloqueoService.instance.espejoSinVerificar,
                    builder: (_, sinVerificar, ___) {
                      if (!sinVerificar) return app;
                      return Stack(
                        children: [
                          app,
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: SafeArea(
                              bottom: false,
                              child: Material(
                                color: AppColores.alerta,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: AppEspacio.md,
                                      vertical: 6),
                                  child: Text(
                                    '⚠ Copia importada: el candado '
                                    'de acceso se verifica al '
                                    'sincronizar. Conéctate para '
                                    'confirmar tu acceso.',
                                    textAlign: TextAlign.center,
                                    style: AppTexto.etiqueta.copyWith(
                                        color: Colors.black87),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            },
            navigatorKey: navigatorKey,
            // 1.23 T8: scroll con inercia natural y rebote
            // suave en toda la app (ver componentes.dart).
            scrollBehavior: const ComportamientoScrollSuave(),
            title: 'Iron Body Gestión',
            // 1.32 «Mostrador Táctico»: el Modo Sol (manual, de
            // 1 toque en la cabecera) fuerza el claro táctico;
            // apagado, manda el modo elegido. El automático por
            // sensor NO existe (guarda del contraste de Argón).
            themeMode: solActivo ? ThemeMode.light : mode,
            // 1.36 H-B1 (136-326): con «Reducir movimiento» activo, el
            // cambio de tema no hace cross-fade.
            themeAnimationDuration:
                reducirMov ? Duration.zero : kThemeAnimationDuration,
            // v1.2.4: tema unificado (lib/ui/diseno.dart → AppTema).
            // 1.32: el claro pasa a ser el táctico de Papel Frío
            // (Modo Sol) y el oscuro el táctico Pizarra/Cobalto.
            // 1.36 (136-265): el alto contraste es variante
            // DEL PAR de producción y lo aplica la app en su
            // propio árbol (theme/darkTheme) cuando su ajuste
            // está activo — ya no por las ranuras de alto
            // contraste del framework, que Flutter solo honra
            // si el SISTEMA también lo pide.
            theme: hc ? AppTema.sol(altoContraste: true) : AppTema.sol(),
            darkTheme: hc
                ? AppTema.tacticoOscuro(altoContraste: true)
                : AppTema.tacticoOscuro(),
            home: const RaizSesion(),
          ),
          ),
          ),
        ),
      ),
    );
  }
}

/// v1.4.4: raíz reactiva a la sesión. Antes la raíz decidía
/// Inicio/Login UNA sola vez (un FutureBuilder al arrancar): cerrar
/// sesión mataba la sesión en el servidor, pero la app seguía
/// abierta y usable en local hasta reiniciarla — una suspensión
/// real no expulsaba a nadie y el diálogo de suspendido lo
/// comprobó Jc en campo. Ahora la raíz escucha los cambios de
/// sesión: si la sesión desaparece (cierre manual, suspensión o
/// vencimiento), vuelve a Login al momento; si aparece, entra a
/// Inicio. Los refrescos de token NO reconstruyen nada (la sesión
/// sigue existiendo: solo se reacciona al cambio de presencia).
class RaizSesion extends StatefulWidget {
  const RaizSesion({super.key});

  @override
  State<RaizSesion> createState() => _RaizSesionState();
}

class _RaizSesionState extends State<RaizSesion> {
  bool _logueado = AuthService().loggedIn;
  StreamSubscription<AuthState>? _sub;

  /// 1.32 (O2F2S, Pieza 4d): motivo visible cuando la
  /// verificación de arranque encuentra la sesión muerta.
  String? _avisoSesionMuerta;

  @override
  void initState() {
    super.initState();
    // Frente push del staff (F4): con la sesión ya viva
    // al arrancar, el token se registra/refresca solo
    // (la RPC tolera no existir aún: devuelve false).
    if (_logueado) {
      unawaited(PushRegistroStaff().registrarSesion());
    }
    _sub = Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      final hay = s.session != null;
      // Sesión nueva (login): registrar el token de esta
      // instalación a su nombre.
      if (hay && !_logueado) {
        unawaited(PushRegistroStaff().registrarSesion());
        // 1.50 (A7b-14): una ruta de aviso tocada sin
        // sesión (arranque en frío) se consume AHORA que la
        // sesión existe — _consumirRutaAvisos salía sin
        // leerla y nadie la redisparaba hasta el próximo
        // resumed. Leerla ya la consume en el nativo: no
        // puede resucitar para otra cuenta después.
        ganchoConsumirRutaAvisos?.call();
      }
      if (hay != _logueado && mounted) {
        setState(() {
          _logueado = hay;
          // Con una sesión nueva el motivo viejo caduca.
          if (hay) _avisoSesionMuerta = null;
        });
        // Panel v1.4.4: al PERDER la sesión hay que replegar la
        // pila entera hasta la raíz. Cambiar solo el contenido de
        // la ruta raíz dejaba vivas las pantallas apiladas encima
        // (una ficha, un pago) sobre el Login.
        if (!hay) {
          navigatorKey.currentState?.popUntil((r) => r.isFirst);
        }
      }
    });
    // 1.32 (O2F2S, Pieza 4d): verificación de la sesión al
    // arranque, SIN await: la raíz pinta ya (offline-first) y
    // si la sesión guardada está muerta, el desenlace llega
    // por el stream (retirada local de la sesión) + este
    // aviso.
    unawaited(_verificarSesionArranque());
  }

  Future<void> _verificarSesionArranque() async {
    final viva = await AuthService().verificarSesionAlArranque();
    if (viva || !mounted) return;
    var motivo = AuthService.textoSesionMuerta;
    try {
      final m = await LocalDb.instance
          .getMeta(AuthService.metaMotivoSesionMuerta);
      if (m != null && m.isNotEmpty) motivo = m;
      // Se muestra una vez: la meta se limpia al consumirla.
      await LocalDb.instance
          .setMeta(AuthService.metaMotivoSesionMuerta, '');
    } catch (_) {}
    if (!mounted) return;
    setState(() => _avisoSesionMuerta = motivo);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      // 1.35 (UX-14): momento de marca del arranque montado
      // sobre la pantalla real (ver arranque_marca.dart).
      EnvoltorioArranqueMarca(
        child: _logueado
            ? const HomeScreen()
            : LoginScreen(aviso: _avisoSesionMuerta),
      );
}
