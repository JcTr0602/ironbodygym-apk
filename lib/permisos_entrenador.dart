// lib/permisos_entrenador.dart
// v1.3.9 Sprint 1 (#14): permisos granulares desde Supabase.
// El dueño (Jc) siempre tiene todo. Los entrenadores dependen del JSONB.
// FIX Argón: persistencia en SharedPreferences para modo offline.
import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth.dart';
import 'tiempo.dart';

/// Helper global de permisos granulares (v1.3.9 Sprint 1).
/// Lee el mapa cacheado; el dueño siempre retorna true.
class PermisosEntrenador {
  static final PermisosEntrenador _instance =
      PermisosEntrenador._internal();
  factory PermisosEntrenador() => _instance;

  // Argón Acceso #1 (CRÍTICO): las claves de caché llevan el
  // usuario dueño de la foto. Antes eran GLOBALES: el dueño
  // entraba en el teléfono, su foto (todo en true) quedaba
  // guardada, y el entrenador que entraba después sin red la
  // heredaba entera. Ahora cada usuario tiene SU caché y al
  // cerrar sesión la memoria se limpia (limpiar()).
  static String get _kPrefsPermisos =>
      'cache_permisos_entrenador_json@${AuthService().username}';
  static String get _kPrefsActivo =>
      'cache_entrenador_activo@${AuthService().username}';
  static String get _kPrefsHabilitado =>
      'cache_entrenador_habilitado@${AuthService().username}';
  // F1F-17: sello PERSISTIDO del último refresco válido
  // (antes _ultimoRefrescoOk vivía solo en memoria y la
  // foto cacheada no caducaba nunca).
  static String get _kPrefsRefresco =>
      'cache_permisos_refresco_epoch@${AuthService().username}';

  // A10-24·a (1.50): ancla ÚNICA de migración de la foto legada
  // sin sello. Se escribe una sola vez (la primera vez que se
  // ve la foto legada) y NUNCA se renueva en cargas siguientes:
  // el plazo de gracia corre desde esa ancla, no desde «ahora»
  // de cada carga.
  static String get _kPrefsMigracion =>
      'cache_permisos_migracion_epoch@${AuthService().username}';

  /// Vigencia de la foto cacheada sin refresco válido:
  /// pasada, los permisos granulares caen a fail-closed.
  /// Decisión de Jc (2026-12-16): 1 mes (30 días), no 72 h.
  /// El margen de 72 h dejaba a un entrenador sin cobrar, sin
  /// inscribir y sin cerrar su turno tras 3 días sin un
  /// refresco bueno (censo offline total de la 1.51); con
  /// 30 días la ventana cubre el régimen real del gym sin
  /// tocar el fail-closed de pasado el plazo.
  static const kVigenciaFotoPermisos = Duration(days: 30);
  // Claves viejas (globales, pre-1.21): al cargar se BORRAN sin
  // copiarlas a nadie (Panel final 1.21, Terra por Zen,
  // BLOQUEANTE): la foto global no lleva identidad y copiarla
  // al primer usuario que entrara tras actualizar podía
  // regalarle la foto del dueño en un teléfono compartido. El
  // costo aceptado: tras actualizar, la primera carga con red
  // siembra la foto propia; sin red, mandan los defaults
  // fail-closed.
  static const _kGlobalPermisos = 'cache_permisos_entrenador_json';
  static const _kGlobalActivo = 'cache_entrenador_activo';
  static const _kGlobalHabilitado = 'cache_entrenador_habilitado';

  Map<String, dynamic> _permisos = {};
  // Argón Acceso #2 (CRÍTICO): defaults FAIL-CLOSED. Antes
  // _activo/_habilitado nacían en true y con la caché vacía o
  // corrupta un entrenador sin habilitar (o suspendido) cuyo
  // refresco fallaba entraba a la interfaz principal.
  bool _activo = false;
  // v1.4.4: ¿existe la fila del entrenador en
  // entrenadores_autorizados? Sin fila NO es un suspendido: es una
  // cuenta aún no habilitada (la RPC vieja devolvía activo=false
  // para ambos casos y la app lo llamaba «suspendido»).
  bool _habilitado = false;
  bool _cargado = false;
  // ¿cargar() ya corrió para el usuario actual? Sin foto tras
  // intentar cargar, un no-dueño se trata como «sin habilitar»
  // (fail-closed): su primera carga con red siembra la foto.
  bool _cargaIntentada = false;
  String _ultimoUsername = '';
  // 1.25 Bloque 2: cuándo la RPC refrescó la foto por última
  // vez CON ÉXITO en esta sesión. Distingue «denegado con
  // foto fresca» (denegación real) de «denegado con foto
  // vieja o sin foto» (puede ser un fallo de red: el caso
  // Duany, «no autorizado» con todo correcto en el servidor).
  DateTime? _ultimoRefrescoOk;

  /// Último refresco de permisos confirmado por la red
  /// (null si en esta sesión la RPC nunca respondió).
  DateTime? get ultimoRefrescoOk => _ultimoRefrescoOk;

  // A10-24·a: la foto en uso es legada y vive de su único plazo
  // de migración (sin refresco real todavía): la UI puede
  // avisarlo con claridad en vez de fingir una foto fresca.
  bool _fotoLegadaEnMigracion = false;
  bool get fotoLegadaEnMigracion => _fotoLegadaEnMigracion;

  StreamSubscription<dynamic>? _subSesion;
  PermisosEntrenador._internal() {
    // Al perder la sesión (signOut en cualquier ruta), la
    // memoria se limpia sola: ninguna foto sobrevive al cambio
    // de usuario aunque cargar() tarde en correr.
    try {
      _subSesion =
          Supabase.instance.client.auth.onAuthStateChange.listen((d) {
        if (d.session == null) limpiar();
      });
    } catch (_) {
      // Sin Supabase inicializado (tests): la limpieza por
      // cambio de usuario en cargar() sigue activa.
    }
  }

  /// Cierre ordenado (A10-15·a): cancela la suscripción de
  /// sesión. Solo para tests/cierre de la app.
  Future<void> cerrar() async {
    await _subSesion?.cancel();
    _subSesion = null;
  }

  // A10-23·a: single-flight y generación de carga, el
  // mismo contrato que AccesoAppCache.cargar: dos cargar()
  // solapados comparten UN vuelo y el resultado de un
  // vuelo de la vida anterior (tras limpiar()) no se
  // aplica.
  Future<bool>? _cargaEnCurso;
  int _genCarga = 0;

  /// Limpia la foto en memoria (la caché persistida es por
  /// usuario y se conserva para SU próximo ingreso offline).
  void limpiar() {
    _genCarga++;
    _cargaEnCurso = null;
    _permisos = {};
    _activo = false;
    _habilitado = false;
    _cargado = false;
    _cargaIntentada = false;
    _ultimoUsername = '';
    _ultimoRefrescoOk = null;
    _fotoLegadaEnMigracion = false;
  }

  /// Carga los permisos desde Supabase (llamar en login/sync).
  /// Primero levanta caché local (offline), luego refresca desde Supabase.
  ///
  /// Devuelve true si la RPC respondió (foto fresca) y
  /// false si se quedó la foto de la caché (sin red o con
  /// la conexión colgada): quien deniega una acción usa
  /// ese dato para avisar con honestidad (1.25 Bloque 2).
  Future<bool> cargar() {
    // A10-23·a: single-flight — un segundo cargar() con el
    // vuelo en curso devuelve ESE futuro, sin duplicar la
    // lectura de prefs ni la RPC.
    final enCurso = _cargaEnCurso;
    if (enCurso != null) return enCurso;
    final f = _cargarReal();
    _cargaEnCurso = f;
    f.whenComplete(() {
      if (identical(_cargaEnCurso, f)) _cargaEnCurso = null;
    });
    return f;
  }

  Future<bool> _cargarReal() async {
    final prefs = await SharedPreferences.getInstance();

    // Argón Acceso #1: si cambió el usuario desde la última
    // carga, la foto anterior se descarta ANTES de leer nada.
    final usuarioActual = AuthService().username;
    if (usuarioActual != _ultimoUsername) {
      limpiar();
      _ultimoUsername = usuarioActual;
    }
    // A10-23·a (corrección): la generación del vuelo se
    // captura AQUÍ, tras la limpieza por cambio de usuario
    // y ya con prefs en la mano — capturarla en cargar()
    // dejaba que el limpiar() del evento inicial de
    // sesión (sin sesión al arrancar) abortara la primera
    // carga antes de leer la caché. Desde aquí, un
    // limpiar() con la RPC en vuelo SÍ invalida el vuelo.
    final gen = _genCarga;
    _cargaIntentada = true;

    // Migración única de las claves globales: se DESCARTAN, no
    // se copian a ningún usuario. Panel final 1.21 (Terra por
    // Zen, BLOQUEANTE): la caché global pre-1.21 no lleva
    // identidad de dueño; copiarla al primer usuario que entrara
    // tras actualizar le regalaba esa foto (p. ej. los permisos
    // del dueño) si el primer ingreso era de un entrenador
    // offline en un teléfono compartido — exactamente la fuga
    // que la foto por usuario vino a eliminar. Sin foto propia
    // mandan los defaults fail-closed hasta que responda la RPC.
    if (prefs.containsKey(_kGlobalPermisos) ||
        prefs.containsKey(_kGlobalActivo) ||
        prefs.containsKey(_kGlobalHabilitado)) {
      await prefs.remove(_kGlobalPermisos);
      await prefs.remove(_kGlobalActivo);
      await prefs.remove(_kGlobalHabilitado);
    }

    // 1. Primero levantar caché local por si estamos offline
    // (SOLO la foto de ESTE usuario; defaults fail-closed).
    if (!_cargado) {
      _activo = prefs.getBool(_kPrefsActivo) ?? false;
      _habilitado = prefs.getBool(_kPrefsHabilitado) ?? false;
      final raw = prefs.getString(_kPrefsPermisos);
      if (raw != null && raw.isNotEmpty) {
        try {
          _permisos =
              Map<String, dynamic>.from(jsonDecode(raw) as Map);
          _cargado = true;
        } catch (_) {}
      }
      // F1F-17 + A10-24·a (1.50): el sello REAL persistido
      // manda. Una foto legada SIN sello no se sella «ahora» en
      // cada carga (eso renovaba la ventana sin fin): recibe un
      // ÚNICO plazo de migración anclado en _kPrefsMigracion,
      // escrito una sola vez; pasado ese plazo (la vigencia
      // normal) sin un refresco real, la foto pasa a vencida.
      if (_cargado && _ultimoRefrescoOk == null) {
        final epoch = prefs.getInt(_kPrefsRefresco);
        if (epoch != null && epoch > 0) {
          _ultimoRefrescoOk =
              DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
        } else {
          var ancla = prefs.getInt(_kPrefsMigracion);
          if (ancla == null || ancla <= 0) {
            ancla = ahoraHabana().millisecondsSinceEpoch ~/ 1000;
            await prefs.setInt(_kPrefsMigracion, ancla);
          }
          _fotoLegadaEnMigracion = true;
          _ultimoRefrescoOk =
              DateTime.fromMillisecondsSinceEpoch(ancla * 1000);
        }
      }
    }

    // 2. Intentar refrescar desde Supabase
    try {
      // Autoauditoría 1.22 #2: con timeout. Home espera
      // cargar() en _verificarPermisos para expulsar a un
      // suspendido o no habilitado: con la conexión colgada la
      // RPC no devolvía nunca, ningún catch resolvía (un cuelgue
      // no es un error) y la verificación jamás corría en la
      // sesión. Con el corte se cae al catch y manda la foto de
      // la caché por usuario del paso 1 (fail-closed sin foto).
      // 20×20 T4 · M04-02: el corte baja de 12 s a ~4 s — la
      // caché del paso 1 ya dejó una foto usable y Home no
      // puede esperar 12 s con la red colgada para correr su
      // verificación; el refresco inmediato al volver a la
      // app (didChangeAppLifecycleState) sigue trayendo la
      // foto fresca en cuanto haya red.
      final res = await Supabase.instance.client
          .rpc('obtener_mis_permisos')
          .timeout(const Duration(seconds: 4));
      final data = Map<String, dynamic>.from(res as Map);
      // 1.28 (M5-A1 ★/R3M5-H02): la sesión pudo CAMBIAR
      // durante la espera de la RPC (hasta ~4 s, M04-02): si el
      // usuario de ahora no es el capturado al inicio,
      // esta foto NO se aplica ni se persiste — aterrizaba
      // sobre la sesión nueva (en memoria y en prefs, cuyas
      // claves se reevalúan por usuario en cada acceso) y
      // el recién entrado heredaba los permisos del
      // anterior hasta el siguiente refresco. La sesión
      // nueva hará su propia carga.
      if (AuthService().username != usuarioActual) {
        return false;
      }
      // A10-23·a: y si la generación cambió (limpiar() con
      // la RPC en vuelo), tampoco se aplica ni se persiste.
      if (gen != _genCarga) {
        return false;
      }
      // 1.28 (M5-A1 ★/R3M5-H03): la respuesta se valida
      // COMPLETA antes de sellarla como foto fresca. Sin
      // 'activo', el _activo=false de abajo se leía como
      // una suspensión VERIFICADA por el servidor y Home
      // expulsaba al entrenador aunque la RPC solo hubiera
      // respondido algo incompleto. Incompleta = como si
      // la red hubiera fallado: manda la caché del paso 1.
      if (data['es_admin'] != true &&
          (data['activo'] is! bool || data['permisos'] is! Map)) {
        return false;
      }
      if (data['es_admin'] == true) {
        _permisos = {
          'can_generate_pin': true,
          'can_edit_nutrition': true,
          'can_record_measurements': true,
          'can_view_progress': true,
          'can_view_payroll': true,
          'can_cobrar_pagos': true,
          'can_inscribir_clientes': true,
          'can_editar_fichas': true,
          'can_vender_suplementos': true,
          'can_registrar_gastos': true,
          'can_gestionar_turnos': true,
          'can_ver_todos_pagos': true,
          'can_ver_cifras': true,
          'can_ver_ranking_servicios': true,
        };
        _activo = true;
        _habilitado = true;
      } else {
        _activo = data['activo'] == true;
        // v1.4.4: la RPC nueva trae 'habilitado'; con la vieja la
        // clave no viene y se asume habilitado (comportamiento
        // anterior) hasta que el SQL nuevo se aplique.
        _habilitado = data['habilitado'] != false;
        final p = data['permisos'];
        if (p is Map) {
          _permisos = Map<String, dynamic>.from(p);
        }
      }
      _cargado = true;
      _fotoLegadaEnMigracion = false;
      _ultimoRefrescoOk = ahoraHabana();
      // 1.28 (M5-A1): las claves de prefs se capturan UNA
      // vez (son getters que reevalúan el usuario en cada
      // acceso): las tres escrituras caen así bajo el
      // MISMO usuario aunque la sesión cambiara a mitad.
      final kActivo = _kPrefsActivo;
      final kHabilitado = _kPrefsHabilitado;
      final kPermisos = _kPrefsPermisos;
      final kRefresco = _kPrefsRefresco;
      await prefs.setBool(kActivo, _activo);
      await prefs.setBool(kHabilitado, _habilitado);
      await prefs.setString(kPermisos, jsonEncode(_permisos));
      await prefs.setInt(kRefresco,
          _ultimoRefrescoOk!.millisecondsSinceEpoch ~/ 1000);
      return true;
    } catch (_) {
      // Offline: ya quedó cargado el caché de SharedPreferences del paso 1
      return false;
    }
  }

  /// Si la cuenta está suspendida: TIENE fila y está desactivada
  /// (el dueño nunca está suspendido).
  /// F1F-17: la foto cacheada está vencida (sin refresco
  /// válido dentro de su vigencia): no afirma permisos ni
  /// suspensión — está «sin comprobar».
  bool get fotoPermisosVencida {
    if (AuthService().isOwner) return false;
    return _fotoVencidaSinDueno();
  }

  /// La vigencia de la foto SIN volver a preguntar si es
  /// el dueño (A10-07·a): quien ya lo comprobó la usa
  /// directa y no paga dos veces isOwner + ahoraHabana().
  bool _fotoVencidaSinDueno() {
    if (!_cargado) return false;
    final r = _ultimoRefrescoOk;
    if (r == null) return true;
    return ahoraHabana().difference(r) > kVigenciaFotoPermisos;
  }

  bool get estaSuspendido =>
      !AuthService().isOwner &&
      _cargado &&
      _habilitado &&
      !_activo &&
      !fotoPermisosVencida;

  /// Si la cuenta aún NO tiene fila de permisos (no es una
  /// suspensión: nadie la ha habilitado todavía). Argón Acceso
  /// #2: también cuenta como «sin habilitar» el no-dueño SIN
  /// foto tras intentar cargar (caché vacía/corrupta y refresco
  /// fallido): fail-closed, no entra a la interfaz principal.
  bool get sinHabilitar =>
      !AuthService().isOwner &&
      _cargaIntentada &&
      !_habilitado &&
      (_cargado || _permisos.isEmpty);

  /// ¿Ya hay una foto de permisos (de la RPC o de la caché)?
  /// Los candados de visibilidad la exigen para restringir:
  /// sin foto no se bloquea la interfaz por un dato que nunca
  /// llegó (ver permisos_visibilidad.dart).
  bool get cargado => _cargado;

  bool _check(String key) {
    // El dueño siempre tiene permiso
    if (AuthService().isOwner) return true;
    // F1F-17: foto vencida = fail-closed (una suspensión o
    // revocación del dueño no puede quedar tapada por una
    // foto vieja con todo en true).
    if (_fotoVencidaSinDueno()) return false;
    return _permisos[key] == true;
  }

  bool get canGeneratePin => _check('can_generate_pin');
  bool get canEditNutrition => _check('can_edit_nutrition');
  bool get canRecordMeasurements =>
      _check('can_record_measurements');
  bool get canViewProgress => _check('can_view_progress');
  bool get canViewPayroll => _check('can_view_payroll');

  // Niveles 2+3 (v1.4.5)
  bool get canCobrarPagos => _check('can_cobrar_pagos');
  bool get canInscribirClientes => _check('can_inscribir_clientes');
  bool get canEditarFichas => _check('can_editar_fichas');
  bool get canVenderSuplementos => _check('can_vender_suplementos');
  bool get canRegistrarGastos => _check('can_registrar_gastos');
  bool get canGestionarTurnos => _check('can_gestionar_turnos');
  bool get canVerTodosPagos => _check('can_ver_todos_pagos');
  bool get canVerCifras => _check('can_ver_cifras');

  /// post-1.8.0 (ítem 9): ranking de compradores de Servicios.
  /// Apagado por defecto: sin la clave en su JSONB, no.
  bool get canVerRankingServicios =>
      _check('can_ver_ranking_servicios');
}
