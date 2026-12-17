import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'localdb.dart';
import 'tiempo.dart';

/// v1.3.9 (F1/F2): caché en memoria de los accesos a la App de Clientes.
/// Se carga una vez por sesión vía el RPC `listar_accesos_clientes`
/// (solo dueño). Indexado por cliente_id para consulta O(1) desde ficha.dart.
///
/// Reglas (Argón):
/// - Invalidación inmediata: tras generar/revocar un acceso, llamar a
///   [invalidar] o [actualizar] en ese mismo instante.
/// - Tolerancia offline: si no hay conexión y el caché está vacío,
///   [obtener] retorna null y la UI muestra "Sin conexión para verificar".
class AccesoCliente {
  final int clienteId;
  final String nombre;
  final String telefono;
  final bool activo;
  final int intentosFallidos;
  final DateTime? bloqueadoHasta;
  final bool estaBloqueado;
  final DateTime? ultimoAccesoEn;
  final DateTime? createdAt;

  // v1.4.0 Paso 2 (Control de Acceso): campos nuevos del RPC extendido.
  // Todos con default seguro si el servidor aún devuelve el JSON viejo.
  final bool debeCambiarPin;
  final bool forzarCambioPin;
  final bool bloqueadoManual;
  // Auditoría OpenCode 2026-10-20: el servidor ahora separa
  // 'esta_bloqueado' (semántica desplegada) de 'bloqueo_manual_vigente'.
  // Si el JSON no trae la clave nueva, se deriva localmente.
  final bool bloqueoManualVigente;
  final String? motivoBloqueo;
  final bool revocado;
  final DateTime? revocadoEn;
  final int totalAccesos;
  final String? ultimoDispositivo;
  final String? ultimaAppVersion;
  final DateTime? pinCambiadoEn;
  final DateTime? ultimoIntentoFallidoEn;
  final int tokenVersion;
  final bool tieneSesion;
  final String? creadoPor;

  /// Cura offline de acceso (post-1.51): true si el estado que
  /// se ve incluye una decisión del dueño aún EN COLA (la op de
  /// acceso no ha subido o el servidor no la ha confirmado).
  /// Solo lo fija el reflejo local de la cura (accesoTrasOp /
  /// el overlay de ops pendientes); la foto del servidor llega
  /// siempre con false.
  final bool pendienteSync;

  AccesoCliente({
    required this.clienteId,
    required this.nombre,
    required this.telefono,
    required this.activo,
    required this.intentosFallidos,
    required this.bloqueadoHasta,
    required this.estaBloqueado,
    required this.ultimoAccesoEn,
    required this.createdAt,
    this.debeCambiarPin = false,
    this.forzarCambioPin = false,
    this.bloqueadoManual = false,
    this.bloqueoManualVigente = false,
    this.motivoBloqueo,
    this.revocado = false,
    this.revocadoEn,
    this.totalAccesos = 0,
    this.ultimoDispositivo,
    this.ultimaAppVersion,
    this.pinCambiadoEn,
    this.ultimoIntentoFallidoEn,
    this.tokenVersion = 1,
    this.tieneSesion = false,
    this.creadoPor,
    this.pendienteSync = false,
  });

  static const Object _sinCambio = Object();

  /// Copia con cambios puntuales. Los campos anulables con
  /// centinela (bloqueadoHasta, motivoBloqueo, revocadoEn)
  /// distinguen «no tocar» de «poner a null».
  AccesoCliente copiaCon({
    String? telefono,
    bool? activo,
    int? intentosFallidos,
    bool? estaBloqueado,
    bool? debeCambiarPin,
    bool? forzarCambioPin,
    bool? bloqueadoManual,
    bool? bloqueoManualVigente,
    bool? revocado,
    bool? tieneSesion,
    int? tokenVersion,
    bool? pendienteSync,
    Object? bloqueadoHasta = _sinCambio,
    Object? motivoBloqueo = _sinCambio,
    Object? revocadoEn = _sinCambio,
  }) {
    return AccesoCliente(
      clienteId: clienteId,
      nombre: nombre,
      telefono: telefono ?? this.telefono,
      activo: activo ?? this.activo,
      intentosFallidos: intentosFallidos ?? this.intentosFallidos,
      bloqueadoHasta: identical(bloqueadoHasta, _sinCambio)
          ? this.bloqueadoHasta
          : bloqueadoHasta as DateTime?,
      estaBloqueado: estaBloqueado ?? this.estaBloqueado,
      ultimoAccesoEn: ultimoAccesoEn,
      createdAt: createdAt,
      debeCambiarPin: debeCambiarPin ?? this.debeCambiarPin,
      forzarCambioPin: forzarCambioPin ?? this.forzarCambioPin,
      bloqueadoManual: bloqueadoManual ?? this.bloqueadoManual,
      bloqueoManualVigente:
          bloqueoManualVigente ?? this.bloqueoManualVigente,
      motivoBloqueo: identical(motivoBloqueo, _sinCambio)
          ? this.motivoBloqueo
          : motivoBloqueo as String?,
      revocado: revocado ?? this.revocado,
      revocadoEn: identical(revocadoEn, _sinCambio)
          ? this.revocadoEn
          : revocadoEn as DateTime?,
      totalAccesos: totalAccesos,
      ultimoDispositivo: ultimoDispositivo,
      ultimaAppVersion: ultimaAppVersion,
      pinCambiadoEn: pinCambiadoEn,
      ultimoIntentoFallidoEn: ultimoIntentoFallidoEn,
      tokenVersion: tokenVersion ?? this.tokenVersion,
      tieneSesion: tieneSesion ?? this.tieneSesion,
      creadoPor: creadoPor,
      pendienteSync: pendienteSync ?? this.pendienteSync,
    );
  }

  /// Serialización con las MISMAS claves que lee [fromJson]:
  /// la foto persistida del caché se reescribe con el reflejo
  /// local de la cura sin perder campos.
  Map<String, dynamic> toJson() => {
        'cliente_id': clienteId,
        'nombre': nombre,
        'telefono': telefono,
        'activo': activo,
        'intentos_fallidos': intentosFallidos,
        'bloqueado_hasta': bloqueadoHasta?.toUtc().toIso8601String(),
        'esta_bloqueado': estaBloqueado,
        'ultimo_acceso_en': ultimoAccesoEn?.toUtc().toIso8601String(),
        'created_at': createdAt?.toUtc().toIso8601String(),
        'debe_cambiar_pin': debeCambiarPin,
        'forzar_cambio_pin': forzarCambioPin,
        'bloqueado': bloqueadoManual,
        'bloqueo_manual_vigente': bloqueoManualVigente,
        'motivo_bloqueo': motivoBloqueo,
        'revocado': revocado,
        'revocado_en': revocadoEn?.toUtc().toIso8601String(),
        'total_accesos': totalAccesos,
        'ultimo_dispositivo': ultimoDispositivo,
        'ultima_app_version': ultimaAppVersion,
        'pin_cambiado_en': pinCambiadoEn?.toUtc().toIso8601String(),
        'ultimo_intento_fallido_en':
            ultimoIntentoFallidoEn?.toUtc().toIso8601String(),
        'token_version': tokenVersion,
        'tiene_sesion': tieneSesion,
        'creado_por': creadoPor,
        'pendiente_sync': pendienteSync,
      };

  /// 1.28 (M4-A6/R1M4-B8): parseo TOLERANTE por fila. Antes
  /// `(j['cliente_id'] as num)` lanzaba si el id venía como
  /// texto y UNA fila mala tumbaba la carga ENTERA (las
  /// pantallas lo traducían como «sin conexión»). Devuelve
  /// null si la fila no trae un cliente_id utilizable: el
  /// llamador la salta y sigue con las demás.
  static AccesoCliente? intentarDesdeJson(Map<String, dynamic> j) {
    final crudo = j['cliente_id'];
    final id = crudo is num
        ? crudo.toInt()
        : (crudo is String ? int.tryParse(crudo.trim()) : null);
    if (id == null || id <= 0) return null;
    try {
      return AccesoCliente.fromJson(j);
    } catch (_) {
      return null;
    }
  }

  factory AccesoCliente.fromJson(Map<String, dynamic> j) {
    // A10-27·a (SOL): los contadores aceptan num o texto
    // numérico, como ya hacía cliente_id — con el cast
    // `(j[...] as num?)` una fila válida con los contadores
    // en texto lanzaba y intentarDesdeJson la descartaba:
    // desaparecía del panel del dueño.
    int contador(dynamic v, int defecto) {
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v.trim()) ?? defecto;
      return defecto;
    }

    DateTime? parseFecha(dynamic v) {
      if (v == null) return null;
      // Argón P3#7: hora de La Habana, no la del dispositivo.
      final parsed = DateTime.tryParse('$v');
      return parsed == null ? null : aHabana(parsed);
    }

    // 1.28 (M4-A6): el id acepta num o texto numérico (la
    // guarda dura vive en intentarDesdeJson).
    final crudoId = j['cliente_id'];
    // G-A-05 (1.39): el instante CRUDO de bloqueado_hasta se
    // deriva UNA vez y sin forzar — el `!` anterior sobre el
    // tryParse era una mina: su seguridad dependía de que
    // parseFecha devolviera null exactamente en los mismos
    // casos, y si algún día divergen, la fila entera se
    // perdía en intentarDesdeJson. Fecha ilegible = null =
    // bloqueo vigente (lado seguro), como ya juzgaba la
    // primera rama de la expresión.
    final hastaBloqueo = DateTime.tryParse('${j['bloqueado_hasta']}');
    return AccesoCliente(
      clienteId: crudoId is num
          ? crudoId.toInt()
          : (int.tryParse('${crudoId ?? ''}') ?? 0),
      nombre: '${j['nombre'] ?? ''}',
      telefono: '${j['telefono'] ?? ''}',
      activo: j['activo'] == true,
      intentosFallidos: contador(j['intentos_fallidos'], 0),
      bloqueadoHasta: parseFecha(j['bloqueado_hasta']),
      estaBloqueado: j['esta_bloqueado'] == true,
      ultimoAccesoEn: parseFecha(j['ultimo_acceso_en']),
      createdAt: parseFecha(j['created_at']),
      debeCambiarPin: j['debe_cambiar_pin'] == true,
      forzarCambioPin: j['forzar_cambio_pin'] == true,
      bloqueadoManual: j['bloqueado'] == true,
      // F1D-23: aunque la clave nueva venga, re-juzgar la
      // caducidad: bloqueado_hasta vencido = ya no vigente.
      bloqueoManualVigente: j['bloqueo_manual_vigente'] != null
          ? (j['bloqueo_manual_vigente'] == true &&
              (hastaBloqueo == null ||
                  hastaBloqueo.toUtc().isAfter(ahoraUtcReal())))
          : (j['bloqueado'] == true &&
              (hastaBloqueo == null ||
                  // 1.24 Bloque 2 (auditoría de reloj, hallazgo 2):
                  // bloqueado_hasta es un INSTANTE (el servidor lo
                  // manda con zona) y se compara contra el instante
                  // real, no contra el wall-clock de ahoraHabana():
                  // mezclarlos desplazaba la vigencia del bloqueo
                  // por la diferencia de zonas del teléfono (podía
                  // expirar horas antes o durar horas de más).
                  // 1.24.1 (Argón G-03): la comparación se hace con
                  // el instante CRUDO en UTC — parseFecha devuelve
                  // el wall-clock Habana (isUtc=false) y Dart lo
                  // reinterpretaba en la zona del SO al compararlo
                  // con ahoraUtcReal(), deshaciendo el arreglo.
                  hastaBloqueo.toUtc().isAfter(ahoraUtcReal()))),
      motivoBloqueo: j['motivo_bloqueo']?.toString(),
      revocado: j['revocado'] == true,
      revocadoEn: parseFecha(j['revocado_en']),
      totalAccesos: contador(j['total_accesos'], 0),
      ultimoDispositivo: j['ultimo_dispositivo']?.toString(),
      ultimaAppVersion: j['ultima_app_version']?.toString(),
      pinCambiadoEn: parseFecha(j['pin_cambiado_en']),
      ultimoIntentoFallidoEn: parseFecha(j['ultimo_intento_fallido_en']),
      tokenVersion: contador(j['token_version'], 1),
      tieneSesion: j['tiene_sesion'] == true,
      creadoPor: j['creado_por']?.toString(),
      pendienteSync: j['pendiente_sync'] == true,
    );
  }

  /// Estado principal para chips y filtros del panel.
  /// revocado > bloqueado > inactivo > activo.
  /// 1.28 (M4-A6): «revocado» es SOLO el revocado de verdad.
  /// Antes todo acceso simplemente inactivo se etiquetaba
  /// 'revocado' y las pantallas ofrecían «reactivar» lo que
  /// nunca se revocó (y lo contaban como revocado).
  String get estado {
    if (revocado) return 'revocado';
    if (estaBloqueado || bloqueoManualVigente) return 'bloqueado';
    if (!activo) return 'inactivo';
    return 'activo';
  }

  bool get pinPendiente => debeCambiarPin || forzarCambioPin;
}

/// Cura offline de acceso (post-1.51): genera el PIN temporal
/// con el algoritmo EXACTO de la RPC viva
/// `resetear_pin_cliente`: 3 bytes seguros, rechazo si
/// n >= 16200000 (sin sesgo módulo) y nunca 123456. Vive aquí,
/// junto al resto de piezas puras de la cura, para poder
/// testearlo sin arrastrar el motor de sync.
String generarPinTemporalAcceso() {
  final rng = Random.secure();
  while (true) {
    final n = (rng.nextInt(256) << 16) |
        (rng.nextInt(256) << 8) |
        rng.nextInt(256);
    if (n >= 16200000) continue;
    final pin = 100000 + (n % 900000);
    if (pin == 123456) continue;
    return pin.toString();
  }
}

/// Cura offline de acceso (post-1.51): los ocho tipos de op de
/// las acciones de acceso. Viven aquí porque el reflejo local
/// (este archivo) y el servicio que encola
/// (acceso_offline.dart) comparten la lista.
const List<String> kTiposOpsAcceso = [
  'acceso_bloquear',
  'acceso_desbloquear',
  'acceso_revocar',
  'acceso_reactivar',
  'acceso_forzar_cambio_pin',
  'acceso_cerrar_sesion',
  'acceso_cambiar_telefono',
  'acceso_resetear_pin',
];

/// El reflejo local de una op de acceso sobre la foto conocida:
/// lo que la app del gym ve como HECHO en el mismo instante en
/// que la op se encola. Replica el efecto de la RPC viva que el
/// servidor aplicará al subir (la autoridad final es suya: si
/// rechaza, la foto se invalida y se recarga de la verdad).
/// Función pura: testeable sin red ni base de datos.
AccesoCliente accesoTrasOp(
    AccesoCliente a, String tipo, Map<String, dynamic> p) {
  switch (tipo) {
    case 'acceso_bloquear':
      final hastaTxt = p['hasta']?.toString();
      final hasta =
          (hastaTxt == null || hastaTxt.isEmpty) ? null : DateTime.tryParse(hastaTxt);
      return a.copiaCon(
        bloqueadoManual: true,
        bloqueoManualVigente: true,
        estaBloqueado: true,
        bloqueadoHasta: hasta,
        motivoBloqueo: p['motivo']?.toString(),
        pendienteSync: true,
      );
    case 'acceso_desbloquear':
      return a.copiaCon(
        bloqueadoManual: false,
        bloqueoManualVigente: false,
        estaBloqueado: false,
        bloqueadoHasta: null,
        motivoBloqueo: null,
        pendienteSync: true,
      );
    case 'acceso_revocar':
      return a.copiaCon(
        revocado: true,
        revocadoEn: ahoraHabana(),
        tieneSesion: false,
        pendienteSync: true,
      );
    case 'acceso_reactivar':
      return a.copiaCon(
        revocado: false,
        revocadoEn: null,
        activo: true,
        pendienteSync: true,
      );
    case 'acceso_forzar_cambio_pin':
      return a.copiaCon(forzarCambioPin: true, pendienteSync: true);
    case 'acceso_cerrar_sesion':
      return a.copiaCon(tieneSesion: false, pendienteSync: true);
    case 'acceso_cambiar_telefono':
      final tel = p['telefono']?.toString();
      return tel == null || tel.isEmpty
          ? a
          : a.copiaCon(telefono: tel, pendienteSync: true);
    case 'acceso_resetear_pin':
      // Como la RPC viva: PIN temporal por cambiar, intentos a
      // cero, sesión muerta, token_version+1; y el bloqueo
      // manual SOLO se limpia si ya estaba vencido.
      final limpiaBloqueo = a.bloqueadoManual && !a.bloqueoManualVigente;
      return a.copiaCon(
        debeCambiarPin: true,
        forzarCambioPin: false,
        intentosFallidos: 0,
        tieneSesion: false,
        tokenVersion: a.tokenVersion + 1,
        bloqueadoManual: limpiaBloqueo ? false : null,
        bloqueoManualVigente: limpiaBloqueo ? false : null,
        estaBloqueado: limpiaBloqueo ? false : null,
        bloqueadoHasta: limpiaBloqueo ? null : AccesoCliente._sinCambio,
        motivoBloqueo: limpiaBloqueo ? null : AccesoCliente._sinCambio,
        pendienteSync: true,
      );
    default:
      return a;
  }
}

class AccesoAppCache {
  StreamSubscription<dynamic>? _subSesion;
  AccesoAppCache._() {
    // Yunque B (YB-SER-04): al perderse la sesión por
    // CUALQUIER vía (vencimiento incluido, no solo el
    // «Cerrar sesión» de signOut), la foto de accesos se
    // limpia sola — el mismo patrón que PermisosEntrenador.
    // Sin esto, en el teléfono compartido la lista
    // solo-dueño sobrevivía al vencimiento de la sesión del
    // dueño y el siguiente usuario la veía en las fichas.
    //
    // Cierre de la oleada (regresión cazada por la suite
    // completa, test P3 de permisos_115b): la limpieza va
    // SOLO en la TRANSICIÓN sesión → sin sesión (el mismo
    // criterio que la raíz en main.dart). El stream emite
    // su evento inicial con sesión null al arrancar sin
    // sesión guardada; limpiar ahí subía la generación y
    // abortaba cualquier cargar() en vuelo (devolvía
    // false), rompiendo la carga legítima sin sesión
    // previa que perder.
    var huboSesion = false;
    try {
      _subSesion =
          Supabase.instance.client.auth.onAuthStateChange.listen((d) {
        if (d.session != null) {
          huboSesion = true;
        } else if (huboSesion) {
          huboSesion = false;
          limpiar();
        }
      });
    } catch (_) {
      // Sin Supabase inicializado (tests): la limpieza por
      // signOut() explícito sigue activa.
    }
  }
  static final AccesoAppCache instance = AccesoAppCache._();

  /// Cierre ordenado (A10-15·a): cancela la suscripción de
  /// sesión. Solo para tests/cierre de la app.
  Future<void> cerrar() async {
    await _subSesion?.cancel();
    _subSesion = null;
  }

  Map<int, AccesoCliente>? _porCliente;

  /// Carga en curso, si la hay: quien llame a cargar()
  /// mientras otra pantalla ya está cargando ESPERA esa
  /// misma carga y recibe su resultado real. Antes devolvía
  /// false («falló») aunque la carga concurrente terminara
  /// bien, y un llamador podía marcar «sin conexión» por
  /// error (panel Terra por Zen, 2026-11-02).
  Future<bool>? _enCurso;

  /// 1.28 (M4-A6): generación de los DATOS. Sube con cada
  /// mutación ([actualizar], [invalidar], [limpiar]). Un
  /// vuelo de carga captura la suya: si al aterrizar ya no
  /// coincide, su foto es ANTERIOR a una mutación y se
  /// descarta — antes una recarga pedida tras generar un PIN
  /// podía unirse al vuelo previo y aplicar la foto vieja, y
  /// la pantalla enseñaba el acceso como si nada hubiera
  /// cambiado. Y [cargar] solo se une al vuelo en curso si
  /// su generación sigue vigente.
  int _genDatos = 0;
  int _genEnCurso = -1;

  /// 1.28 (M4-A14): persistencia de la última lista VERIFICADA
  /// en la meta de LocalDb, para pintar Control de Acceso y
  /// las fichas en frío y sin conexión, con su sello.
  static const String _kMeta = 'acceso_app_cache_v1';
  DateTime? _verificadoEn;
  bool _esPersistido = false;

  /// 1.36 H-C1 (136-450): el motivo del ÚLTIMO fallo de
  /// carga (la excepción tal cual), expuesto para quien
  /// quiera decirlo en vez del genérico «sin conexión».
  /// null si la última carga salió bien o aún no hubo.
  Object? _ultimoErrorCarga;
  Object? get ultimoErrorCarga => _ultimoErrorCarga;

  /// true si el caché ya se cargó en esta sesión (aunque esté vacío).
  bool get cargado => _porCliente != null;

  /// Cuándo se verificó la lista contra el servidor (de esta
  /// sesión o de la persistida). null si nunca.
  DateTime? get verificadoEn => _verificadoEn;

  /// true si lo cargado es la foto persistida y aún no se ha
  /// verificado en esta sesión: la UI lo rotula («verificado
  /// hace X») en vez de presentarlo como dato fresco.
  bool get esPersistido => _esPersistido && _porCliente != null;

  /// Todos los accesos (para el panel F2/F8). null si no cargado.
  List<AccesoCliente>? get todos =>
      _porCliente?.values.toList();

  /// Carga el caché desde el servidor. Retorna true si tuvo éxito.
  /// Si falla (offline), deja el caché como estaba y retorna false.
  Future<bool> cargar() {
    final enCurso = _enCurso;
    if (enCurso != null && _genEnCurso == _genDatos) return enCurso;
    final gen = _genDatos;
    final f = _cargarInterno(gen);
    _enCurso = f;
    _genEnCurso = gen;
    f.whenComplete(() {
      if (identical(_enCurso, f)) _enCurso = null;
    });
    return f;
  }

  Future<bool> _cargarInterno(int gen) async {
    // A14: en frío (sin foto en memoria), la persistida pinta
    // ya; la red refresca encima en esta misma llamada.
    if (_porCliente == null) {
      await _restaurarPersistido();
      // Corrección A3-X1 (auditorías 1.28): si limpiar() (o
      // una mutación) ganó la carrera DURANTE la
      // restauración, la foto restaurada es de la vida
      // anterior y no puede repoblar la caché recién
      // limpiada: se deshace la restauración y este vuelo
      // se descarta, como ya hacía el chequeo de
      // generación tras la RPC.
      if (gen != _genDatos) {
        _porCliente = null;
        _verificadoEn = null;
        _esPersistido = false;
        return false;
      }
    }
    try {
      // Timeout propio (12 s, la norma de lectura de
      // Gestión desde la 1.32): sin conexión, una RPC sin
      // timeout puede no devolver nunca, y hay llamadores que
      // la esperan para pintar (la ficha lo hacía y se quedaba
      // en el spinner; reporte de Jc 2026-11-02). Al vencer,
      // TimeoutException cae en el catch y devuelve false.
      final res = await Supabase.instance.client
          .rpc('listar_accesos_clientes')
          .timeout(const Duration(seconds: 12));
      // A6/R1M4-B8: fila a fila tolerante — una fila mala se
      // salta; no tumba la carga ni se disfraza de «sin
      // conexión».
      final lista = <AccesoCliente>[];
      for (final e in (res as List)) {
        try {
          final a = AccesoCliente.intentarDesdeJson(
              Map<String, dynamic>.from(e as Map));
          if (a != null) lista.add(a);
        } catch (_) {}
      }
      // A6: si una mutación ganó la carrera mientras esta
      // carga volaba, la foto es vieja: se descarta y este
      // llamador recibe false (el llamador post-mutación ya
      // lanzó su propio vuelo con la generación nueva).
      if (gen != _genDatos) return false;
      // Cura offline de acceso: sobre la foto FRESCA del
      // servidor se reaplican las ops de acceso aún en cola —
      // la decisión del dueño no «retrocede» visualmente
      // mientras su op no haya subido y confirmado.
      final conPendientes =
          await _conPendientes({for (final a in lista) a.clienteId: a});
      if (gen != _genDatos) return false;
      _porCliente = conPendientes;
      _verificadoEn = ahoraHabana();
      _esPersistido = false;
      _ultimoErrorCarga = null;
      unawaited(_persistir(res, gen));
      return true;
    } catch (e) {
      // 1.36 H-C1 (136-450): el motivo queda expuesto.
      _ultimoErrorCarga = e;
      return false;
    }
  }

  /// A14: guarda la respuesta cruda verificada + su instante.
  ///
  /// 1.39 (corr139-g6 nº39 · G6-04 pata b): la persistencia
  /// captura la generación del vuelo que la pidió. Si una
  /// mutación o un limpiar() ganó mientras la escritura
  /// volaba, esta foto es de la vida anterior: no se escribe
  /// (y si la escritura ya aterrizó, se deshace) — antes una
  /// persistencia tardía reescribía _kMeta tras el borrado
  /// de limpiar() y la sesión siguiente restauraba la lista
  /// solo-dueño del usuario anterior.
  Future<void> _persistir(dynamic resCrudo, int gen) async {
    if (gen != _genDatos) return;
    // A10-22·a: la persistencia se ENCADENA con el borrado
    // persistido de limpiar(): sin esto, un _persistir
    // viejo que aterrizaba DESPUÉS del borrado volvía a
    // escribir la foto de la sesión anterior (y el borrado
    // podía caer sobre una foto nueva). Se espera el
    // borrado en curso y se revalida la generación.
    final borrado = _borradoPersistido;
    if (borrado != null) {
      await borrado;
      if (gen != _genDatos) return;
    }
    try {
      await LocalDb.instance.setMeta(
        _kMeta,
        jsonEncode({
          'verificado_en': isoHabana(ahoraHabana()),
          'filas': resCrudo,
        }),
      );
      if (gen != _genDatos) {
        await LocalDb.instance.setMeta(_kMeta, '');
      }
    } catch (_) {}
  }

  /// A14: restaura la última lista verificada (arranque en
  /// frío). Nunca lanza: sin meta o con meta sucia, el caché
  /// queda como estaba.
  Future<void> _restaurarPersistido() async {
    // F1D-22: generacion al inicio; si limpiar()/mutacion gano
    // durante la lectura, la foto restaurada se descarta.
    final genInicioF1D = _genDatos;
    // Corrección A3-X1: si un limpiar() está borrando la
    // foto persistida, se espera a que el borrado aterrice
    // antes de leer: sin esto, una restauración de la
    // sesión NUEVA podía leer la foto de la anterior.
    final borrado = _borradoPersistido;
    if (borrado != null) {
      await borrado;
      if (identical(_borradoPersistido, borrado)) {
        _borradoPersistido = null;
      }
    }
    try {
      final crudo = await LocalDb.instance.getMeta(_kMeta);
      if (crudo == null || crudo.isEmpty) return;
      final j = jsonDecode(crudo);
      if (j is! Map) return;
      final filas = j['filas'];
      if (filas is! List) return;
      final mapa = <int, AccesoCliente>{};
      for (final e in filas) {
        try {
          final a = AccesoCliente.intentarDesdeJson(
              Map<String, dynamic>.from(e as Map));
          if (a != null) mapa[a.clienteId] = a;
        } catch (_) {}
      }
      if (genInicioF1D != _genDatos) return;
      // Cura offline de acceso: la foto persistida también se
      // pinta con las ops de acceso aún en cola encima.
      final conPendientes = await _conPendientes(mapa);
      if (genInicioF1D != _genDatos) return;
      _porCliente = conPendientes;
      final v = j['verificado_en'];
      _verificadoEn = v is String ? DateTime.tryParse(v) : null;
      _esPersistido = true;
    } catch (_) {}
  }

  /// Cura offline de acceso: reaplica sobre [base] las ops de
  /// acceso que siguen 'pendiente' en ops_queue, en su orden
  /// de creación. Nunca lanza: sin cola o con error de lectura,
  /// devuelve la base tal cual.
  Future<Map<int, AccesoCliente>> _conPendientes(
      Map<int, AccesoCliente> base) async {
    try {
      final ops =
          await LocalDb.instance.pendingOps(tipos: kTiposOpsAcceso);
      if (ops.isEmpty) return base;
      final salida = Map<int, AccesoCliente>.from(base);
      for (final op in ops) {
        // pendingOps devuelve la fila cruda: el payload viaja
        // como TEXTO JSON en la columna, no decodificado.
        var crudoPayload = op['payload'];
        if (crudoPayload is String) {
          try {
            crudoPayload = jsonDecode(crudoPayload);
          } catch (_) {
            continue;
          }
        }
        final p = crudoPayload;
        if (p is! Map) continue;
        final crudoId = p['cliente_id'];
        final cid = crudoId is num
            ? crudoId.toInt()
            : int.tryParse('${crudoId ?? ''}');
        final actual = cid == null ? null : salida[cid];
        if (cid == null || actual == null) continue;
        salida[cid] = accesoTrasOp(actual, '${op['tipo']}',
            Map<String, dynamic>.from(p));
      }
      return salida;
    } catch (_) {
      return base;
    }
  }

  /// Yunque R3-M6-3: restaura la foto PERSISTIDA sin red,
  /// para que una pantalla pueda pintar al instante y luego
  /// enriquezca con [cargar]. Si ya hay foto en memoria, es
  /// no-op. La guarda de generación de _cargarInterno no
  /// aplica aquí a propósito: esto SOLO lee el persistido
  /// (nunca escribe sobre datos más nuevos que la foto) y
  /// respeta un borrado en curso, como _restaurarPersistido.
  Future<void> restaurarPersistidoSiFalta() async {
    if (_porCliente != null) return;
    await _restaurarPersistido();
  }

  /// Obtiene el acceso de un cliente. null = sin acceso o no cargado.
  AccesoCliente? obtener(int clienteId) => _porCliente?[clienteId];

  /// Invalidación inmediata tras generar/revocar (Argón).
  /// Si se pasa el acceso actualizado, lo reemplaza; si es null, lo elimina.
  void actualizar(int clienteId, AccesoCliente? acceso) {
    _genDatos++;
    final m = _porCliente;
    if (m == null) return;
    if (acceso == null) {
      m.remove(clienteId);
    } else {
      m[clienteId] = acceso;
    }
  }

  /// 1.28 (M4-A6): invalida sin tocar la foto en memoria —
  /// para DESPUÉS de una mutación (generar/revocar PIN,
  /// bloquear…): el próximo [cargar] NO se une a un vuelo
  /// anterior a la mutación ni aplica su resultado.
  void invalidar() {
    _genDatos++;
  }

  /// Cura offline de acceso: aplica YA en la foto (memoria y
  /// persistida) el reflejo local de una decisión del dueño
  /// que acaba de encolarse. La foto persistida conserva el
  /// sello `verificado_en` del servidor: lo que cambia es el
  /// contenido de la fila tocada, marcado pendienteSync.
  void aplicarCambioLocal(AccesoCliente nuevo) {
    _genDatos++;
    final m = _porCliente ??= <int, AccesoCliente>{};
    m[nuevo.clienteId] = nuevo;
    unawaited(_persistirFotoLocal());
  }

  Future<void> _persistirFotoLocal() async {
    final m = _porCliente;
    if (m == null) return;
    try {
      await LocalDb.instance.setMeta(
        _kMeta,
        jsonEncode({
          'verificado_en':
              _verificadoEn == null ? null : isoHabana(_verificadoEn!),
          'filas': [for (final a in m.values) a.toJson()],
        }),
      );
    } catch (_) {}
  }

  /// Corrección A3-X1: el borrado de la foto persistida
  /// que [limpiar] deja en curso; [_restaurarPersistido]
  /// lo espera antes de leer la meta.
  Future<void>? _borradoPersistido;

  /// Limpia el caché (al cerrar sesión): memoria, foto
  /// persistida y vuelos en curso quedan invalidados — la
  /// sesión siguiente no hereda un aterrizaje zombi como
  /// dato suyo (A6).
  void limpiar() {
    _genDatos++;
    _porCliente = null;
    _enCurso = null;
    _genEnCurso = -1;
    _verificadoEn = null;
    _esPersistido = false;
    _borradoPersistido = () async {
      try {
        await LocalDb.instance.setMeta(_kMeta, '');
      } catch (_) {}
    }();
    unawaited(_borradoPersistido!);
  }
}
