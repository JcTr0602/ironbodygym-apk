import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_log.dart';
import 'auth.dart';
import 'localdb.dart';
import 'sync.dart';
import 'tiempo.dart';

/// 1.21 — Candado de acceso (diseño aprobado por Argón, paquete
/// 121B-02; ajustes CD-01..CD-03 incorporados).
///
/// El dueño puede pausar el acceso a la app (global, por rol o
/// por persona) desde Administración o desde el bot. El estado
/// vive en el servidor (gym.db) y baja por la sync normal hasta
/// el espejo local `acceso_bloqueos`. La capa visual la dibuja
/// main.dart sobre el Navigator cuando [AccesoBloqueoService]
/// reporta un bloqueo vigente para ESTA sesión.
///
/// Reglas (espejo de `evaluar_bloqueo` en el servidor):
/// - El dueño NUNCA se bloquea (exención por sesión, CD/R2).
/// - Cualquier fila activa que case bloquea; la precedencia
///   persona > rol > app > global solo decide qué mensaje y
///   caducidad se muestran (R5: no hay filas de excepción).
/// - La caducidad se juzga contra la hora DEL SERVIDOR anclada
///   en el último pull (CD-02): el reloj del teléfono mandado
///   hacia atrás nunca destraba, y el transcurrido se mide con
///   un reloj monótono desde el ancla.

/// Un bloqueo vigente ya resuelto para esta sesión.
class BloqueoVigente {
  final String alcance;
  final String? objetivo;
  final String mensaje;
  final DateTime? expiraEn;

  const BloqueoVigente({
    required this.alcance,
    required this.objetivo,
    required this.mensaje,
    required this.expiraEn,
  });
}

const String kMensajeCandadoDefecto =
    'Acceso pausado por el dueño. Cuando se reactive, '
    'continuarás normalmente.';

/// G-A-07 (1.39): plazo tras el cual hay que REEVALUAR para
/// que un bloqueo con caducidad caiga solo al expirar, sin
/// esperar al próximo pull/auth/arranque. Se calcula contra
/// la hora de servidor ESTIMADA (CD-02), nunca contra el
/// reloj crudo del teléfono. Devuelve null si el bloqueo no
/// tiene caducidad (manual: no hay nada que programar) y
/// [Duration.zero] si la caducidad ya pasó para el servidor
/// (reevaluar de inmediato). Pura.
Duration? plazoReevaluacionExpiracion(
    BloqueoVigente? bloqueo, DateTime ahoraServidor) {
  final expira = bloqueo?.expiraEn;
  if (expira == null) return null;
  final plazo = expira.difference(ahoraServidor);
  return plazo.isNegative ? Duration.zero : plazo;
}

/// Lote 1.35 (SL-1 · A-09): cota del adelanto que el reloj de
/// PARED puede aportar a la hora estimada del servidor tras
/// un reinicio. El ancla protegía el reloj ATRASADO (suelo en
/// el ancla) pero no el ADELANTADO: un salto de pared hacia
/// adelante (cambio de zona, ajuste manual, error de NTP)
/// adelantaba la estimación sin cota y una pausa temporal se
/// levantaba antes de tiempo. Regla: el transcurrido de pared
/// solo se usa si es plausible (≤ 1 h (F1D-04), el cierre corto
/// razonable entre dos aperturas de la app en el gym); ante
/// un salto implausible se devuelve el ancla SIN adelantar —
/// la estimación queda corta, nunca larga: el candado puede
/// durar de más hasta el próximo pull que refresque el ancla,
/// jamás de menos.
const Duration kMaxAdelantoAnclaPared = Duration(hours: 1); // F1D-04: acotado muy por debajo de 24 h

/// Hora estimada del servidor desde el ancla persistida y el
/// reloj de pared (función pura; ver [kMaxAdelantoAnclaPared]).
DateTime estimarHoraServidorDesdeAncla({
  required DateTime anclaServidor,
  required DateTime paredGuardada,
  required DateTime ahoraPared,
}) {
  final diff = ahoraPared.difference(paredGuardada);
  if (diff.isNegative) return anclaServidor;
  if (diff > kMaxAdelantoAnclaPared) return anclaServidor;
  return anclaServidor.add(diff);
}

bool _activoDe(dynamic v) => v == 1 || v == true;

DateTime? _parseTs(dynamic v) {
  if (v is! String || v.isEmpty) return null;
  return DateTime.tryParse(v);
}

/// Evaluación pura del candado sobre las filas del espejo
/// (forma data-jsonb: los campos van en el mapa de la fila).
/// [ahoraServidor] es la hora estimada del servidor (el llamador
/// la ancla con [AccesoBloqueoService.ahoraServidorEstimada]):
/// una fila cuya caducidad ya pasó para el servidor NO bloquea,
/// aunque siga marcada activa en el espejo.
BloqueoVigente? evaluarBloqueoLocal(
  List<Map<String, dynamic>> filas, {
  required int? telegramId,
  required DateTime ahoraServidor,
}) {
  BloqueoVigente? mejor;
  var mejorPrio = 99;
  for (final f in filas) {
    if (!_activoDe(f['activo'])) continue;
    final app = '${f['app'] ?? 'ambas'}';
    if (app != 'gestion' && app != 'ambas') continue;
    final expira = _parseTs(f['expira_ts']);
    if (expira != null && !ahoraServidor.isBefore(expira)) continue;
    final alcance = '${f['alcance'] ?? ''}';
    final objetivo = f['objetivo']?.toString();
    final int prio;
    switch (alcance) {
      case 'persona':
        // 1.23 (tipo_objetivo): con dominio declarado, esta app
        // solo se pausa con tipo 'telegram'; sin tipo (fila
        // legada) vale la coincidencia histórica contra el
        // telegram. Un candado de cliente o invitado cuyo id
        // numérico iguale por azar el telegram de la sesión ya
        // no pausa a este entrenador.
        final tipo = f['tipo_objetivo']?.toString();
        if (tipo != null && tipo != 'telegram') continue;
        if (telegramId == null || objetivo != '$telegramId') continue;
        prio = 1;
      case 'rol':
        if (objetivo != 'entrenador') continue;
        prio = 2;
      case 'app':
        prio = 3;
      case 'global':
        prio = 4;
      default:
        continue;
    }
    if (prio >= mejorPrio) continue;
    mejorPrio = prio;
    final mensajeCrudo = '${f['mensaje'] ?? ''}'.trim();
    mejor = BloqueoVigente(
      alcance: alcance,
      objetivo: objetivo,
      mensaje: mensajeCrudo.isEmpty ? kMensajeCandadoDefecto : mensajeCrudo,
      expiraEn: expira,
    );
  }
  return mejor;
}

/// Yunque B (YB-TRA-10): meta que marca el espejo de
/// bloqueos como NO fiable tras importar un respaldo
/// ('1' = pendiente del primer pull que refresque
/// acceso_bloqueos). La pone el flujo de importación, la
/// levanta el motor de sync tras la bajada y la lee
/// [AccesoBloqueoService] en cada evaluación.
const String kMetaCandadoTrasImportar = 'candado_tras_importar';

/// Servicio del candado para la app de Gestión: evalúa el espejo
/// al arrancar, al cambiar la sesión y tras cada ciclo de sync,
/// y publica el resultado en [vigente] (lo escucha main.dart).
class AccesoBloqueoService {
  AccesoBloqueoService._();
  static final AccesoBloqueoService instance = AccesoBloqueoService._();

  /// Bloqueo vigente para la sesión actual (null = acceso libre).
  final ValueNotifier<BloqueoVigente?> vigente =
      ValueNotifier<BloqueoVigente?>(null);

  /// Yunque B (YB-TRA-10): el espejo de bloqueos viene de
  /// una copia importada y aún NO lo ha refrescado ningún
  /// pull: no es fiable (un bloqueo posterior a la copia no
  /// está en él). Lo publica la evaluación y lo pinta la
  /// raíz como aviso hasta que la sync lo levante.
  final ValueNotifier<bool> espejoSinVerificar =
      ValueNotifier<bool>(false);

  static const String _kAnclaServer = 'bloqueo_ancla_server';
  static const String _kAnclaPared = 'bloqueo_ancla_pared';
  bool _iniciado = false;
  bool _despertando = false;
  // 1.28 (M4-A15): serialización de reevaluar() — la
  // evaluación en curso, la petición que llegó mientras
  // tanto y el contador de secuencia.
  bool _evaluando = false;
  bool _otraPedida = false;
  int _secuencia = 0;
  // G-A-07 (1.39): temporizador a la caducidad del bloqueo
  // vigente publicado; al vencer, reevalúa (y si el bloqueo
  // cayó, _evaluarUnaVez despierta las ops por CD-01).
  Timer? _timerExpiracion;
  // 1.39 (corr139-g6 nº41 · G6-07): el Future de la carga
  // del ancla persistida. iniciar() lo guarda y
  // _evaluarUnaVez() lo ESPERA antes de juzgar caducidades:
  // en arranque en frío, la primera evaluación ya no estima
  // la hora sin el ancla (un adelanto de reloj podía
  // levantar un candado vigente o alargar uno caducado).
  Future<void>? _anclaPersistida;
  // 1.39 (nº41): reintento corto acotado de la evaluación
  // si la primera falla (p. ej. allMirror al arrancar):
  // máximo 2 reintentos a los 2 s; un éxito lo reinicia.
  int _reintentosFallo = 0;
  Timer? _timerReintento;
  DateTime? _anclaServer;
  DateTime? _anclaPared;
  Stopwatch? _reloj;
  StreamSubscription<SyncStatus>? _subSync;
  StreamSubscription<dynamic>? _subAuth;

  /// Hora estimada del servidor (CD-02): ancla tomada del pull
  /// (la marca más reciente vista en el espejo) más el tiempo
  /// transcurrido. En la misma sesión el transcurrido es
  /// MONÓTONO (Stopwatch): mover el reloj del teléfono no
  /// adelanta la caducidad. Tras un reinicio se usa la diferencia
  /// de pared desde que se guardó el ancla, con suelo en el
  /// propio ancla: un reloj atrasado nunca estima menos que la
  /// última hora de servidor conocida. Sin ancla (nunca hubo
  /// pull con filas) se devuelve la hora del dispositivo en UTC:
  /// sin filas conocidas no hay caducidad que proteger.
  DateTime ahoraServidorEstimada() {
    final ancla = _anclaServer;
    if (ancla == null) return ahoraUtcReal();
    final reloj = _reloj;
    if (reloj != null && reloj.isRunning) {
      return ancla.add(reloj.elapsed);
    }
    final pared = _anclaPared;
    if (pared == null) return ancla;
    // A-09: el adelanto de pared va acotado (un salto
    // implausible no adelanta la estimación).
    return estimarHoraServidorDesdeAncla(
      anclaServidor: ancla,
      paredGuardada: pared,
      ahoraPared: ahoraUtcReal(),
    );
  }

  /// Adopta como ancla la marca de servidor más reciente de las
  /// filas (creada_ts/updated_at, en UTC): es una cota inferior
  /// de la hora del servidor al momento del pull.
  /// Adopción de un ancla nueva (A10-11·a): asignar,
  /// reiniciar el reloj monotónico y persistir la pareja —
  /// el bloque vivía copiado en las tres ramas de
  /// _refrescarAncla.
  void _adoptarAncla(DateTime nueva) {
    _anclaServer = nueva;
    _anclaPared = ahoraUtcReal();
    _reloj = Stopwatch()..start();
    final db = LocalDb.instance;
    // A10-25·a: las dos persistencias llevan catch con
    // bitácora: un fallo de disco en un unawaited sin
    // catch se convertía en error asíncrono no capturado
    // (falso crash fatal) en vez de un fallo registrado.
    // A10-04·a: la pareja se persiste en UNA sola escritura
    // dentro de esta misma evaluación (sin ventana sin
    // persistir y sin pareja partida si el proceso muere).
    unawaited(db.setMetas({
      _kAnclaServer: nueva.toUtc().toIso8601String(),
      _kAnclaPared: _anclaPared!.toUtc().toIso8601String(),
    }).catchError((Object e) {
      AppLog.error('candado', 'ancla_persistir_fallo', d: '$e');
    }));
  }

  void _refrescarAncla(List<Map<String, dynamic>> filas) {
    DateTime? maxTs;
    for (final f in filas) {
      for (final clave in const ['creada_ts', 'updated_at']) {
        final ts = _parseTs(f[clave]);
        if (ts != null && (maxTs == null || ts.isAfter(maxTs))) {
          maxTs = ts;
        }
      }
    }
    if (maxTs == null) {
      // F1D-03: un pull sin marcas nuevas igualmente corrobora
      // la hora: avanzar el ancla a la estimación actual y
      // persistirla, para que la caducidad no dependa solo de
      // marcas del espejo.
      if (_anclaServer != null) {
        final estimada = ahoraServidorEstimada();
        if (estimada.isAfter(_anclaServer!)) {
          _adoptarAncla(estimada);
        }
      }
      return;
    }
    if (_anclaServer != null && !maxTs.isAfter(_anclaServer!)) {
      final estimada = ahoraServidorEstimada();
      if (estimada.isAfter(_anclaServer!)) {
        _adoptarAncla(estimada);
      }
      return;
    }
    _adoptarAncla(maxTs);
  }

  Future<void> _cargarAnclaPersistida() async {
    try {
      final db = LocalDb.instance;
      final s = await db.getMeta(_kAnclaServer);
      final p = await db.getMeta(_kAnclaPared);
      final server = _parseTs(s);
      if (server == null || _anclaServer != null) return;
      _anclaServer = server;
      _anclaPared = _parseTs(p);
      // Argón Acceso #8: arrancar el reloj monotónico AQUÍ con
      // el desplazamiento ya transcurrido capturado una sola
      // vez. Antes _reloj quedaba null tras el reinicio y la
      // hora estimada dependía del reloj de pared (congelada si
      // este retrocedía) hasta que llegara una fila más nueva.
      final paredGuardada = _anclaPared;
      if (paredGuardada != null) {
        // A-09: el desplazamiento capturado al arrancar va
        // acotado por la misma regla — un salto de pared de
        // +30 días con la app cerrada minutos NO adelanta la
        // hora estimada (antes la adelantaba entera y la
        // pausa temporal se levantaba antes de tiempo).
        _anclaServer = estimarHoraServidorDesdeAncla(
          anclaServidor: server,
          paredGuardada: paredGuardada,
          ahoraPared: ahoraUtcReal(),
        );
        _anclaPared = ahoraUtcReal();
        // F1D-03: persistir la pareja corregida: sin esto cada
        // reinicio re-estimaba desde la ancla vieja y una pausa
        // vencida re-bloqueaba tras >24 h fuera.
        try {
          await db.setMeta(_kAnclaServer,
              _anclaServer!.toUtc().toIso8601String());
          await db.setMeta(
              _kAnclaPared, _anclaPared!.toUtc().toIso8601String());
        } catch (_) {}
      }
      _reloj = Stopwatch()..start();
    } catch (_) {
      // Sin ancla persistida: la primera evaluación la siembra.
    }
  }

  /// Arranca las escuchas (idempotente). Lo llama main() tras
  /// inicializar Supabase y la BD.
  void iniciar() {
    if (_iniciado) return;
    _iniciado = true;
    // 1.39 (nº41): el Future del ancla se GUARDA para que
    // la evaluación lo espere (antes corría en paralelo y
    // la primera evaluación podía perderla).
    _anclaPersistida = _cargarAnclaPersistida();
    unawaited(_anclaPersistida!);
    _subSync =
        SyncEngine.instance.statusStream.listen((_) => unawaited(reevaluar()));
    try {
      _subAuth = Supabase.instance.client.auth.onAuthStateChange
          .listen((_) => unawaited(reevaluar()));
    } catch (_) {
      // Sin Supabase inicializado (tests): solo evalúa por sync.
    }
    unawaited(reevaluar());
  }

  /// Detiene las escuchas (la app no lo usa: el servicio vive lo
  /// que vive el proceso; queda para tests y cierres ordenados).
  Future<void> detener() async {
    _timerExpiracion?.cancel();
    _timerExpiracion = null;
    _timerReintento?.cancel();
    _timerReintento = null;
    _reintentosFallo = 0;
    await _subSync?.cancel();
    await _subAuth?.cancel();
    _subSync = null;
    _subAuth = null;
    _iniciado = false;
  }

  /// G-A-07 (1.39): (re)programa la reevaluación a la
  /// caducidad del bloqueo recién publicado. Sin caducidad
  /// no hay temporizador; con la caducidad ya vencida para
  /// la hora estimada del servidor, la reevaluación es
  /// inmediata (la pasada extra serializada de reevaluar()
  /// decide con el estado fresco: no hay bucle, porque
  /// evaluarBloqueoLocal ya no devuelve vigente un bloqueo
  /// cuya caducidad pasó para esa misma hora estimada).
  void _programarExpiracion(BloqueoVigente? nuevo) {
    _timerExpiracion?.cancel();
    _timerExpiracion = null;
    final plazo =
        plazoReevaluacionExpiracion(nuevo, ahoraServidorEstimada());
    if (plazo == null) return;
    if (plazo == Duration.zero) {
      unawaited(reevaluar());
      return;
    }
    _timerExpiracion = Timer(plazo, () => unawaited(reevaluar()));
  }

  /// Reevalúa el espejo contra la sesión actual. Si el candado
  /// cae (transición bloqueado → libre), despierta las ops
  /// retenidas por la pausa y dispara un ciclo inmediato (CD-01).
  ///
  /// 1.28 (M4-A15): SERIALIZADA. Los tres disparadores (sync,
  /// auth, arranque) lanzaban evaluaciones CONCURRENTES que
  /// se entrelazaban: una evaluación vieja que terminaba
  /// tarde pisaba el resultado de una nueva (parpadeo del
  /// candado) y una evaluación de la sesión ANTERIOR podía
  /// aplicar su candado sobre la sesión nueva. Ahora: una
  /// sola evaluación a la vez; si llega otra petición en
  /// curso, al terminar corre UNA pasada más con el estado
  /// fresco (no se encolan infinitas); y el resultado solo
  /// se aplica si la sesión capturada al inicio sigue
  /// siendo la sesión al final.
  Future<void> reevaluar() async {
    _secuencia++;
    if (_evaluando) {
      _otraPedida = true;
      return;
    }
    _evaluando = true;
    try {
      do {
        _otraPedida = false;
        await _evaluarUnaVez();
      } while (_otraPedida);
    } finally {
      _evaluando = false;
    }
  }

  Future<void> _evaluarUnaVez() async {
    final secuencia = _secuencia;
    // Yunque B (YB-TRA-10): la marca de espejo sin verificar
    // se publica ANTES de tocar la sesión: no depende de que
    // haya sesión válida para ser cierta (la base importada
    // es la que es, haya quien haya entrado).
    try {
      final marca =
          await LocalDb.instance.getMeta(kMetaCandadoTrasImportar);
      final sinVerificar = marca == '1';
      if (espejoSinVerificar.value != sinVerificar) {
        espejoSinVerificar.value = sinVerificar;
      }
    } catch (_) {}
    try {
      final auth = AuthService();
      // Identidad de la sesión al INICIO de la pasada.
      final telegramAlInicio = auth.telegramId;
      final duenoAlInicio = auth.isOwner;
      final sesionAlInicio = auth.loggedIn;
      BloqueoVigente? nuevo;
      if (sesionAlInicio && !duenoAlInicio) {
        // 1.39 (nº41): la hora estimada no se usa hasta que
        // el ancla persistida aterrizó (arranque en frío).
        final ancla = _anclaPersistida;
        if (ancla != null) {
          try {
            await ancla;
          } catch (_) {}
        }
        final filas = await LocalDb.instance.allMirror('acceso_bloqueos');
        _refrescarAncla(filas);
        nuevo = evaluarBloqueoLocal(
          filas,
          telegramId: telegramAlInicio,
          ahoraServidor: ahoraServidorEstimada(),
        );
      }
      // Antes de aplicar: si llegó una petición más nueva o
      // la sesión cambió durante la pasada, este resultado
      // está viejo — se descarta y la pasada extra que ya
      // quedó pedida decide con el estado fresco.
      final authAhora = AuthService();
      if (secuencia != _secuencia ||
          authAhora.telegramId != telegramAlInicio ||
          authAhora.isOwner != duenoAlInicio ||
          authAhora.loggedIn != sesionAlInicio) {
        _otraPedida = true;
        return;
      }
      // 1.39 (nº41): la evaluación aterrizó: el contador de
      // reintentos por fallo vuelve a cero.
      _reintentosFallo = 0;
      final anterior = vigente.value;
      if (anterior != null || nuevo != null) {
        vigente.value = nuevo;
      }
      // G-A-07 (1.39): el temporizador sigue al resultado
      // APLICADO de esta pasada (si la pasada se descartó
      // por vieja, el return anterior ya salió y la pasada
      // extra programará el suyo).
      _programarExpiracion(nuevo);
      // F1D-12: despertar ops SOLO si el candado cae con la misma
      // sesion de entrenador vigente (no al pasar a sin-sesion o dueno).
      if (anterior != null &&
          nuevo == null &&
          sesionAlInicio &&
          !duenoAlInicio) {
        await _alDesbloquear();
      }
    } catch (e) {
      AppLog.error('candado', 'reevaluar_fallo', d: '$e');
      // 1.39 (nº41 · G6-07): si la evaluación falló sin
      // publicar candado y la sesión no es del dueño, un
      // reintento corto y ACOTADO (2 a los 2 s) en vez de
      // quedar abierto hasta que llegue otro evento de
      // sync/auth. Fallar cerrado: ante la duda, se vuelve
      // a mirar enseguida, no se espera.
      // La sonda de sesión de este catch NO puede lanzar:
      // leer AuthService toca Supabase.instance, que sin
      // inicializar lanza — y un catch que lanza deja el
      // fallo sin registrar y el error sin control (lo cazó
      // el test A-09 de la suite 1.39). Si la capa de auth
      // no se puede leer, se asume sesión no-dueño: el
      // reintento está acotado a 2 y fallar cerrado manda.
      var sesionNoDueno = true;
      try {
        final authFallo = AuthService();
        sesionNoDueno = authFallo.loggedIn && !authFallo.isOwner;
      } catch (_) {}
      if (vigente.value == null &&
          sesionNoDueno &&
          _reintentosFallo < 2) {
        _reintentosFallo++;
        _timerReintento?.cancel();
        _timerReintento = Timer(const Duration(seconds: 2),
            () => unawaited(reevaluar()));
      }
    }
  }

  /// CD-01: al caer el candado, las ops retenidas con
  /// ACCESO_PAUSADO despiertan ya (no a las +6 h de su red de
  /// seguridad) y salen en un ciclo forzado.
  Future<void> _alDesbloquear() async {
    if (_despertando) return;
    _despertando = true;
    try {
      final n = await LocalDb.instance.despertarOpsPausadas();
      if (n > 0) {
        unawaited(SyncEngine.instance.run(forzar: true));
      }
    } catch (e) {
      AppLog.error('candado', 'despertar_fallo', d: '$e');
    } finally {
      _despertando = false;
    }
  }
}
