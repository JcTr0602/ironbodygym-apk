// lib/ui/campana_wa.dart
// v1.4.1 (Pieza 9): cola asistida de WhatsApp, 1 a 1 — NUNCA un
// envío masivo automático. El operador revisa cada mensaje y lo
// envía a mano desde SU WhatsApp (wa.me); la app solo ordena la
// tanda (tope 40), prellena el texto desde las plantillas de los
// ajustes sincronizados y registra el avance.
//
// Diseño 9.1 (adenda de Argón): el progreso se persiste en disco
// ANTES de cada salto a WhatsApp; si Android mata la app al
// abrir WhatsApp, al volver la tanda se puede reanudar justo
// donde iba ("Reanudar tanda (N/40)"). Un destinatario marcado
// "abierto" no se da por enviado: al reanudar se pregunta.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../acceso_app_cache.dart';
import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'componentes.dart';

/// Gancho de test (patrón de la casa, como
/// `cargarCatalogoRutinasParaTest`): sustituye la carga
/// de la caché de accesos en los tests de apertura de la
/// pantalla (H-B5-3: la red puede colgar PARA SIEMPRE y
/// la pantalla pinta igual con lo local). Null en
/// producción.
Future<void> Function()? cargarAccesosCampanaParaTest;

/// 1.39 G3-05: estado del ítem de la tanda tras intentar
/// abrir WhatsApp. Solo queda «abierto» si WhatsApp abrió de
/// verdad; si launchUrl devuelve false o lanza, el ítem
/// vuelve a «pendiente» (antes quedaba «abierto» igual y la
/// tanda afirmaba un avance que nunca ocurrió).
String estadoItemTrasAbrirWa({required bool abrio}) =>
    abrio ? 'abierto' : 'pendiente';

/// P-GES-65: conteos de una audiencia de la CACHÉ con sus
/// causas de exclusión, en el mismo orden en que la tanda
/// las aplica: cuentas de prueba fuera, sin teléfono
/// válido fuera, ya avisados hoy fuera y duplicados por
/// teléfono fuera. Lo que queda es lo que la tanda
/// incluiría (antes del tope de 40). PURO.
Map<String, int> conteoAudienciaCampana({
  required List<AccesoCliente> todos,
  required String audiencia,
  required Set<int> enviadosHoy,
}) {
  bool enGrupo(AccesoCliente a) => switch (audiencia) {
        'sin_activar' =>
          a.estado == 'activo' && a.ultimoAccesoEn == null,
        'activos' => a.estado == 'activo',
        _ => false,
      };
  var candidatos = 0;
  var sinTelefono = 0;
  var pruebas = 0;
  var yaEnviados = 0;
  var duplicados = 0;
  var incluidos = 0;
  final telefonos = <String>{};
  for (final a in todos) {
    if (!enGrupo(a)) continue;
    candidatos++;
    if (esClienteDePrueba({'id': a.clienteId, 'telefono': a.telefono})) {
      pruebas++;
      continue;
    }
    final tel = normalizarTelefonoWaMe(a.telefono);
    if (tel.isEmpty) {
      sinTelefono++;
      continue;
    }
    if (enviadosHoy.contains(a.clienteId)) {
      yaEnviados++;
      continue;
    }
    if (!telefonos.add(tel)) {
      duplicados++;
      continue;
    }
    incluidos++;
  }
  return {
    'candidatos': candidatos,
    'sin_telefono': sinTelefono,
    'pruebas': pruebas,
    'ya_enviados': yaEnviados,
    'duplicados': duplicados,
    'incluidos': incluidos,
  };
}

/// F3B-42: la etiqueta legible de cada audiencia de la
/// campaña (las mismas palabras de los chips del paso 1).
String etiquetaAudienciaCampana(String audiencia) => switch (audiencia) {
      'sin_acceso' => 'Sin acceso',
      'activos' => 'Activos con app',
      _ => 'Con acceso sin activar',
    };

class CampanaWaScreen extends StatefulWidget {
  const CampanaWaScreen({super.key});

  @override
  State<CampanaWaScreen> createState() => _CampanaWaScreenState();
}

class _CampanaWaScreenState extends State<CampanaWaScreen> {
  static const _clavePrefs = 'campana_wa_v1';
  static const _tope = 40;
  // Historial de enviados del día (lote 3, Argón MEDIO): al cerrar
  // una tanda se borra su estado (_clavePrefs) pero NO quién ya
  // recibió mensaje hoy. Sin esto, una segunda tanda el mismo día
  // reconstruía la audiencia desde cero y repetía los primeros 40
  // (y los del 41 en adelante nunca avanzaban).
  static const _claveEnviadosPrefijo = 'campana_wa_enviados_';

  // Yunque 1.36 exhaustivo (ED-03): los textos POR DEFECTO son
  // texto compuesto por la app y cierran con la línea
  // automática oficial, como todo mensaje del sistema. Los
  // textos que redacta el dueño en sus plantillas no se tocan.
  static const _textoActivacion =
      'Hola {nombre} 👋 Soy de Iron Body Gym. Tu acceso a la app de '
      'clientes ya está creado: entra con tu número de teléfono y la '
      'clave que te entregamos en recepción. Si aún no la tienes, '
      'pásate por recepción y te la damos al momento. ¡Te esperamos! 💪'
      '\n\n$lineaMensajeAutomatico';
  // F2F-14 (107-17): «Activos con app» tiene su texto por
  // defecto PROPIO (antes heredaba el de la selección
  // anterior y el dueño podía enviar el texto de activación
  // a quien ya usa la app).
  static const _textoActivos =
      'Hola {nombre} 👋 Soy de Iron Body Gym. Te escribimos '
      'desde la app de clientes: revisa tu plan, tus pagos y '
      'tu progreso cuando quieras. ¡Seguimos entrenando! 💪'
      '\n\n$lineaMensajeAutomatico';
  static const _textoInvitacion =
      'Hola {nombre} 👋 Soy de Iron Body Gym. Ya puedes usar nuestra '
      'app de clientes para ver tu plan, tus pagos y tu progreso. '
      'Pásate por recepción y te creamos tu acceso al momento. '
      '¡Te esperamos! 💪'
      '\n\n$lineaMensajeAutomatico';

  String _fase = 'setup'; // setup | run | fin
  // F3B-42: paso del asistente de preparación
  // (0 Audiencia · 1 Mensaje · 2 Revisión). El borrador
  // (audiencia, plantilla y texto) vive en el estado de la
  // pantalla: cambiar de paso nunca lo pierde.
  int _pasoAsistente = 0;
  String _audiencia = 'sin_activar';
  List<Map<String, dynamic>> _plantillas = [];
  String _plantillaSel = ''; // nombre de plantilla o '' = texto libre
  String _textoLibre = _textoActivacion;
  final _libreCtrl = TextEditingController(text: _textoActivacion);
  bool _cargando = true;
  String? _errorAudiencia;
  // P-GES-65: estado VISIBLE de la lista de accesos
  // (verificada / cargando / falló / sin verificar) y la
  // foto de enviados de hoy para los conteos por audiencia.
  bool _cargandoAccesos = true;
  bool _falloAccesos = false;
  Set<int> _enviadosHoySet = {};

  // Tanda persistida
  List<Map<String, dynamic>> _items = [];
  String _textoTanda = '';
  bool _hayTandaPrevia = false;
  bool _abriendoWa = false;
  // 1.44 (GES-05/GES-06): vuelos únicos de la tanda — sin
  // ellas, un doble toque iniciaba dos tandas o resolvía
  // dos veces el mismo paso mientras se guardaba.
  bool _iniciando = false;
  bool _resolviendo = false;
  int _prevResueltos = 0;
  int _prevTotal = 0;

  @override
  void initState() {
    super.initState();
    _preparar();
  }

  @override
  void dispose() {
    _libreCtrl.dispose();
    super.dispose();
  }

  /// Cambia el texto libre (y su controlador) al cambiar de grupo.
  void _ponerTextoLibre(String texto) {
    _textoLibre = texto;
    _libreCtrl.text = texto;
  }

  /// P-GES-65: el texto libre que el dueño TECLEÓ no se
  /// sobrescribe en silencio al cambiar de audiencia: el
  /// texto por defecto del grupo solo se aplica si el
  /// campo sigue llevando uno de los textos por defecto
  /// (o está vacío). Si el dueño escribió el suyo, cambiar
  /// de grupo conserva el suyo.
  bool _textoLibreTocado = false;

  void _ponerTextoDelGrupo(String texto) {
    if (_textoLibreTocado) return;
    _ponerTextoLibre(texto);
  }

  Future<void> _preparar() async {
    // 1.32 (H-B5-3/B567): la pantalla pinta PRIMERO lo
    // local — las plantillas de los ajustes del espejo y
    // la tanda previa de disco — y la caché de accesos
    // (que hace la RPC de la audiencia) carga DETRÁS, sin
    // bloquear el primer pintado: con la red colgada,
    // abrir Campañas tardaba los 12 s del timeout de la
    // RPC teniendo todo lo demás en el teléfono. La
    // audiencia se deriva de la caché al construir y se
    // marca «sin verificar» mientras no haya cargado (el
    // aviso que la pantalla ya tenía).
    try {
      final aj = await LocalDb.instance.getAjustes();
      final p = aj['plantillas_wa'];
      if (p is List) {
        _plantillas = [
          for (final e in p) Map<String, dynamic>.from(e as Map)
        ];
        // Defensa: nombres duplicados romperían el desplegable;
        // se conserva la primera de cada nombre.
        final vistos = <String>{};
        _plantillas = [
          for (final pl in _plantillas)
            if (vistos.add('${pl['nombre']}'.toLowerCase())) pl
        ];
      }
    } catch (_) {}
    await _revisarTandaPrevia();
    if (mounted) setState(() => _cargando = false);
    unawaited(_cargarAccesosDetras());
  }

  /// La carga de la caché de accesos tras el primer
  /// pintado: al completarse se repinta (la audiencia y
  /// su aviso de «sin verificar» se derivan de la caché).
  /// P-GES-65: el desenlace queda en estado visible
  /// (_cargandoAccesos/_falloAccesos) y «Reintentar ahora»
  /// vuelve a llamar ESTO (un reintento real, no un
  /// repintado).
  Future<void> _cargarAccesosDetras() async {
    if (mounted) {
      setState(() {
        _cargandoAccesos = true;
        _falloAccesos = false;
      });
    }
    try {
      final gancho = cargarAccesosCampanaParaTest;
      if (gancho != null) {
        await gancho();
      } else {
        // A10-31·i (1.50): la carga lleva TIEMPO LÍMITE — una
        // carga colgada dejaba _cargandoAccesos en true para
        // siempre y el reintento bloqueado; con el corte, el
        // fallo se pinta y «Reintentar ahora» vuelve a poder
        // correr.
        await AccesoAppCache.instance
            .cargar()
            .timeout(const Duration(seconds: 15));
      }
      _enviadosHoySet = await _enviadosHoy();
    } catch (_) {
      if (mounted) setState(() => _falloAccesos = true);
    } finally {
      if (mounted) setState(() => _cargandoAccesos = false);
    }
  }

  /// A10-31·i (1.50): la comprobación de accesos EXIGIDA
  /// antes de enviar — con tiempo límite; si la carga se
  /// cuelga o falla, NO se envía con la caché sin comprobar.
  /// Devuelve true solo con la caché verificada.
  Future<bool> _asegurarAccesosVerificados() async {
    if (AccesoAppCache.instance.cargado) return true;
    try {
      await AccesoAppCache.instance
          .cargar()
          .timeout(const Duration(seconds: 15));
    } catch (_) {}
    return AccesoAppCache.instance.cargado;
  }

  /// P-GES-65: la palabra del estado de la lista de
  /// accesos, derivada de la caché y de la carga en curso.
  String get _estadoListaAccesos {
    if (_cargandoAccesos) return 'cargando';
    if (_falloAccesos) return 'falló la carga';
    if (AccesoAppCache.instance.cargado) return 'verificada';
    return 'sin verificar';
  }

  Future<void> _revisarTandaPrevia() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_clavePrefs);
      if (raw == null || raw.isEmpty) return;
      final t = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final items = [
        for (final e in (t['items'] as List? ?? []))
          Map<String, dynamic>.from(e as Map)
      ];
      final resueltos = items
          .where((i) => i['estado'] == 'enviado' || i['estado'] == 'saltado')
          .length;
      if (items.isNotEmpty && resueltos < items.length) {
        _hayTandaPrevia = true;
        _prevResueltos = resueltos;
        _prevTotal = items.length;
        _items = items;
        _textoTanda = '${t['texto'] ?? ''}';
        _audiencia = '${t['audiencia'] ?? 'sin_activar'}';
      } else {
        await prefs.remove(_clavePrefs);
      }
    } catch (_) {}
  }

  /// Devuelve false si el guardado falló: quien llama decide si
  /// puede seguir (panel T5: jamás saltar a WhatsApp sin haber
  /// persistido el paso, garantía 9.1).
  Future<bool> _persistir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(
        _clavePrefs,
        jsonEncode({
          'version': 1,
          'audiencia': _audiencia,
          'texto': _textoTanda,
          'items': _items,
        }),
      );
    } catch (_) {
      return false;
    }
  }

  /// Recalcula el aviso "Reanudar tanda (N/M)" desde _items
  /// (panel T5: pausar una tanda de ESTA sesión también debe
  /// ofrecer reanudarla, con el contador al día).
  void _refrescarPrevia() {
    _prevResueltos = _resueltos;
    _prevTotal = _items.length;
    _hayTandaPrevia = _items.any((i) =>
        i['estado'] == 'pendiente' || i['estado'] == 'abierto');
  }

  /// F2F-14 (107-23): devuelve el último ítem resuelto a
  /// «pendiente» y lo persiste; la tanda vuelve a él.
  Future<void> _deshacerUltimoResuelto() async {
    if (_resolviendo) return;
    // A10-33·i (1.50): el deshacer exige la confirmación de
    // la persistencia local ANTES de mostrarse deshecho —
    // antes _persistir() se esperaba sin mirar su bool y la
    // UI pintaba «deshecho» aunque el avance no quedara en
    // disco (al reabrir, el ítem volvía resuelto). Si la
    // escritura local falla, se revierte y se avisa; la
    // subida al servidor no aplica aquí (la tanda es local
    // y su cola sigue su curso).
    Map<String, dynamic>? item;
    String? anterior;
    for (var i = _items.length - 1; i >= 0; i--) {
      final e = '${_items[i]['estado'] ?? ''}';
      if (e == 'enviado' || e == 'saltado') {
        item = _items[i];
        anterior = e;
        _items[i]['estado'] = 'pendiente';
        break;
      }
    }
    if (item == null) return;
    final ok = await _persistir();
    if (!ok) {
      item['estado'] = anterior;
      _refrescarPrevia();
      if (mounted) {
        setState(() {});
        mostrarSnack(context,
            'No se pudo guardar el deshacer en el dispositivo: '
            'el avance sigue como estaba.',
            significado: SignificadoChip.error);
      }
      return;
    }
    _refrescarPrevia();
    if (mounted) setState(() {});
  }

  Future<void> _descartarTanda({bool confirmar = false}) async {
    // P-GES-65: una sola operación en vuelo — descartar no
    // corre a la vez que iniciar o resolver un paso.
    if (_iniciando || _resolviendo) return;
    // F2F-14 (107-14): descartar una tanda con avance pide
    // la MISMA confirmación que iniciar otra (antes iniciar
    // confirmaba y descartar, que pierde lo mismo, no).
    if (confirmar && _hayTandaPrevia) {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: '¿Descartar la tanda?',
        mensaje:
            'Se pierde el avance (resueltos $_prevResueltos de '
            '$_prevTotal) y la tanda guardada en este teléfono.',
        aceptar: 'Descartar',
        peligro: true,
      );
      if (!ok || !mounted) return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_clavePrefs);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _hayTandaPrevia = false;
        _items = [];
        _fase = 'setup';
      });
    }
  }

  // ---------------- audiencias ----------------

  bool _telValido(String tel) => normalizarTelefonoWaMe(tel).isNotEmpty;

  // G-A-54: fila de la RPC `clientes_sin_acceso` cuyo
  // cliente_id parseado es una cuenta de prueba de la casa.
  // 1.39 G3-08: criterio COMPLETO de esClienteDePrueba (id +
  // rangos de teléfono de banco 500000xx/510000xx), no solo
  // los ids 238/239/241: una cuenta de prueba con teléfono de
  // banco e id distinto entraba en la audiencia y consumía
  // cupo del tope.
  bool _esFilaPrueba(dynamic e) {
    final m = e as Map;
    return esClienteDePrueba({
      'id': int.tryParse('${m['cliente_id'] ?? ''}'),
      'telefono': '${m['telefono'] ?? ''}',
      'movil': '${m['movil'] ?? ''}',
    });
  }

  List<Map<String, dynamic>> _audienciaDesdeCache() {
    final todos = AccesoAppCache.instance.todos ?? [];
    // Yunque R5-M1-1: el filtro es el ESTADO canónico
    // (revocado > bloqueado > inactivo > activo), no el flag
    // `activo` crudo: un acceso revocado o bloqueado con
    // `activo` aún en true recibía la campaña de activación,
    // invitando a entrar a quien el dueño acababa de sancionar.
    final sel = switch (_audiencia) {
      // G-A-54: las cuentas de prueba de la casa nunca son
      // audiencia de campaña (exclusión por id, predicado de
      // negocio.dart).
      'sin_activar' => todos.where((a) =>
          a.estado == 'activo' &&
          a.ultimoAccesoEn == null &&
          // 1.39 G3-08: esClienteDePrueba completo (también
          // excluye los teléfonos de banco), no solo los ids.
          !esClienteDePrueba(
              {'id': a.clienteId, 'telefono': a.telefono}) &&
          _telValido(a.telefono)),
      'activos' => todos.where((a) =>
          a.estado == 'activo' &&
          !esClienteDePrueba(
              {'id': a.clienteId, 'telefono': a.telefono}) &&
          _telValido(a.telefono)),
      _ => const <AccesoCliente>[],
    };
    return [
      for (final a in sel)
        {
          'cliente_id': a.clienteId,
          'nombre': a.nombre,
          'telefono': a.telefono,
          'estado': 'pendiente',
        }
    ];
  }

  Future<List<Map<String, dynamic>>> _audienciaSinAcceso() async {
    // Autoauditoría 1.22 #2: lectura con timeout (12 s): la
    // audiencia de la campaña se espera al construirla y una
    // conexión colgada la dejaba esperando sin error posible.
    final res = await Supabase.instance.client
        .rpc('clientes_sin_acceso')
        .timeout(const Duration(seconds: 12));
    return [
      for (final e in (res as List? ?? []))
        // G-A-54: excluir las cuentas de prueba ANTES de
        // construir la fila (parsear primero: una fila de
        // prueba no debe ni emitir su id en la audiencia).
        if (!_esFilaPrueba(e) &&
            _telValido('${(e as Map)['telefono'] ?? ''}'))
          {
            'cliente_id': int.tryParse('${e['cliente_id'] ?? ''}') ?? 0,
            'nombre': '${e['nombre'] ?? ''}',
            'telefono': '${e['telefono'] ?? ''}',
            'estado': 'pendiente',
          }
    ];
  }

  String get _claveEnviadosHoy =>
      '$_claveEnviadosPrefijo${hoyHabanaIso()}';

  Future<Set<int>> _enviadosHoy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_claveEnviadosHoy);
      if (raw == null || raw.isEmpty) return <int>{};
      return {
        for (final e in jsonDecode(raw) as List)
          if (e is num) e.toInt()
      };
    } catch (_) {
      return <int>{};
    }
  }

  Future<void> _registrarEnviadoHoy(int clienteId) async {
    if (clienteId <= 0) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final enviados = await _enviadosHoy();
      // Luna lote-3 MENOR: podar ANTES de la salida por id repetido;
      // antes, si el id ya estaba registrado, el return evitaba la
      // poda y las claves de días viejos se acumulaban.
      for (final k in prefs.getKeys()) {
        if (k.startsWith(_claveEnviadosPrefijo) &&
            k != _claveEnviadosHoy) {
          await prefs.remove(k);
        }
      }
      if (!enviados.add(clienteId)) return;
      await prefs.setString(
          _claveEnviadosHoy, jsonEncode(enviados.toList()));
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> _construirAudiencia() async {
    final cruda = _audiencia == 'sin_acceso'
        ? await _audienciaSinAcceso()
        : _audienciaDesdeCache();
    // Yunque R5-M1-3: sin duplicados por cliente ni por
    // teléfono compartido dentro de la misma tanda.
    final lista = _dedupAudiencia(cruda);
    // Lote 3: excluir a quienes ya recibieron mensaje hoy, ANTES del
    // tope, para que una segunda tanda avance más allá de los 40.
    final enviados = await _enviadosHoy();
    if (enviados.isNotEmpty) {
      lista.removeWhere((a) {
        final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
        return cid > 0 && enviados.contains(cid);
      });
    }
    lista.sort((a, b) =>
        '${a['nombre']}'.toLowerCase().compareTo('${b['nombre']}'.toLowerCase()));
    return lista.take(_tope).toList();
  }

  // ---------------- tanda ----------------

  /// 20×20 T3 · S16-27: la selección EFECTIVA de
  /// plantilla — si la elegida ya no existe (se borró
  /// en Plantillas), la selección es «texto libre» para
  /// TODOS (selector, rama y texto), no solo para el
  /// valor que enseña el selector: antes la rama seguía
  /// con la plantilla fantasma y enseñaba el contenedor
  /// no editable de un texto que no era el libre.
  String get _plantillaEfectiva =>
      (_plantillaSel.isNotEmpty &&
              _plantillas.any((p) => p['nombre'] == _plantillaSel))
          ? _plantillaSel
          : '';

  String get _textoElegido {
    if (_plantillaEfectiva.isEmpty) return _textoLibre;
    for (final p in _plantillas) {
      if (p['nombre'] == _plantillaEfectiva) {
        return '${p['texto'] ?? ''}';
      }
    }
    return _textoLibre;
  }

  /// Yunque R5-M1-3: deduplica la audiencia por cliente
  /// (id > 0) y, entre ids no registrables (<= 0, la vía RPC
  /// sin id parseable), por teléfono normalizado: dos filas
  /// con el mismo número (teléfono familiar compartido) no
  /// reciben dos mensajes en la misma tanda. PURO.
  /// P-GES-65: la deduplicación es SIEMPRE por teléfono
  /// cuando hay teléfono (dos clientes distintos con el
  /// mismo número familiar tampoco reciben dos mensajes);
  /// el id solo manda cuando no hay teléfono utilizable.
  static List<Map<String, dynamic>> _dedupAudiencia(
      List<Map<String, dynamic>> lista) {
    final vistos = <String>{};
    return [
      for (final a in lista)
        if (vistos.add(_claveDedup(a))) a,
    ];
  }

  static String _claveDedup(Map<String, dynamic> a) {
    final tel = normalizarTelefonoWaMe('${a['telefono'] ?? ''}');
    if (tel.isNotEmpty) return 'tel:$tel';
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    return 'id:$cid';
  }

  Future<void> _iniciarTanda() async {
    if (_iniciando) return;
    setState(() => _iniciando = true);
    try {
      await _iniciarTandaFlujo();
    } finally {
      if (mounted) setState(() => _iniciando = false);
    }
  }

  Future<void> _iniciarTandaFlujo() async {
    // Yunque 1.36 exhaustivo (ED-02): la guarda de dueño viaja
    // con la pantalla (defensa en profundidad): hoy solo se
    // llega tras puertas de dueño, pero el envío no dependía
    // de ello.
    if (!AuthService().isOwner) return;
    // No pisar una tanda sin terminar sin confirmarlo (panel T5):
    // se perdería su avance y un destinatario "abierto" podría
    // recibir el mensaje dos veces.
    if (_hayTandaPrevia) {
      final sigue = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ya hay una tanda sin terminar'),
          content: Text(
              'Resueltos $_prevResueltos de $_prevTotal. Si '
              'inicias otra, se pierde ese avance.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Iniciar otra'),
            ),
          ],
        ),
      );
      if (sigue != true || !mounted) return;
    }
    // F2F-14 (107-20): con el mensaje vacío no se inicia
    // (antes la tanda nacía y el vacío se descubría al
    // abrir el primer WhatsApp).
    if (_textoElegido.trim().isEmpty) {
      setState(() => _errorAudiencia =
          'Escribe el mensaje antes de iniciar la tanda.');
      return;
    }
    setState(() => _errorAudiencia = null);
    // A10-31·i (1.50; decide el titular nº 16 que quedó sin
    // decidir): la campaña NO se envía con la caché de
    // accesos sin comprobar — antes de construir la
    // audiencia se exige la verificación (con su tiempo
    // límite); si no se puede verificar, no se inicia y el
    // error ofrece el reintento. La audiencia «sin_acceso»
    // no sale de esta caché (va por el espejo) y no se le
    // exige.
    if (_audiencia != 'sin_acceso' &&
        !await _asegurarAccesosVerificados()) {
      if (!mounted) return;
      setState(() => _errorAudiencia =
          'La lista de accesos no se pudo verificar. Revisa '
          'la conexión y reinténtalo: la campaña no se envía '
          'sin comprobarla.');
      return;
    }
    List<Map<String, dynamic>> lista;
    try {
      lista = await _construirAudiencia();
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorAudiencia =
          'No se pudo cargar la audiencia. Revisa la conexión.');
      return;
    }
    if (!mounted) return;
    if (lista.isEmpty) {
      // Yunque R5-M1-2: una audiencia de caché VACÍA porque
      // la lista de accesos nunca se verificó (sin foto en
      // memoria ni persistida) no es «sin destinatarios»: es
      // «no se pudo saber». Error ≠ vacío.
      final sinVerificar = _audiencia != 'sin_acceso' &&
          !AccesoAppCache.instance.cargado;
      setState(() => _errorAudiencia = sinVerificar
          ? 'No se pudo cargar la lista de accesos (sin conexión). '
              'Reinténtalo cuando haya red.'
          : 'No hay destinatarios con teléfono válido en este grupo.');
      return;
    }
    _items = lista;
    _textoTanda = _textoElegido;
    // Persistir ANTES de mostrar el primer paso (diseño 9.1); si
    // el guardado falla, NO se entra a la tanda (panel T5).
    if (!await _persistir()) {
      if (mounted) {
        setState(() => _errorAudiencia =
            'No se pudo guardar la tanda en el dispositivo.');
      }
      return;
    }
    _refrescarPrevia();
    if (mounted) setState(() => _fase = 'run');
  }

  Map<String, dynamic>? get _actual {
    for (final i in _items) {
      if (i['estado'] == 'pendiente' || i['estado'] == 'abierto') {
        return i;
      }
    }
    return null;
  }

  int get _enviados =>
      _items.where((i) => i['estado'] == 'enviado').length;
  int get _saltados =>
      _items.where((i) => i['estado'] == 'saltado').length;
  int get _resueltos => _enviados + _saltados;

  // 1.25 T42: se sustituyen las DOS sintaxis, la doble
  // primero (si la simple corriera antes, {{nombre}} quedaría
  // como {Ana} con llaves y llegaba así al cliente).
  String _mensajePara(Map<String, dynamic> item) => _textoTanda
      .replaceAll('{{nombre}}', '${item['nombre'] ?? ''}')
      .replaceAll('{nombre}', '${item['nombre'] ?? ''}');

  Future<void> _abrirWhatsApp(Map<String, dynamic> item) async {
    if (!AuthService().isOwner) return; // ED-02: guarda en el método
    if (_abriendoWa) return; // doble toque (panel T5)
    _abriendoWa = true;
    try {
      // 9.1: persistir el paso ("abierto") ANTES de saltar a
      // WhatsApp. Si el guardado falla, NO se salta (panel T5):
      // sin el "abierto" persistido, al volver no se podría
      // preguntar si se envió y cabría un reenvío.
      item['estado'] = 'abierto';
      if (!await _persistir()) {
        item['estado'] = 'pendiente';
        if (mounted) {
          setState(() {});
          mostrarSnack(context, 'No se pudo guardar el avance; no se abrió WhatsApp.', significado: SignificadoChip.error);
        }
        return;
      }
      if (mounted) setState(() {});
      final wa = normalizarTelefonoWaMe('${item['telefono'] ?? ''}');
      final url = Uri.parse(
          'https://wa.me/$wa?text=${Uri.encodeComponent(_mensajePara(item))}');
      // 1.39 G3-05: launchUrl false (o excepción) = WhatsApp
      // NO abrió: el ítem revierte a «pendiente» y se persiste
      // así, en vez de quedar «abierto» como si hubiera salido.
      bool abrio;
      try {
        abrio = await launchUrl(url,
            mode: LaunchMode.externalApplication);
      } catch (_) {
        abrio = false;
      }
      if (!abrio) {
        item['estado'] = estadoItemTrasAbrirWa(abrio: false);
        await _persistir();
        if (mounted) {
          setState(() {});
          mostrarSnack(context, 'No se pudo abrir WhatsApp', significado: SignificadoChip.error);
        }
        return;
      }
    } finally {
      _abriendoWa = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _resolver(Map<String, dynamic> item, String estado) async {
    if (_resolviendo) return;
    _resolviendo = true;
    try {
      await _resolverFlujo(item, estado);
    } finally {
      _resolviendo = false;
      // Repintar: el último setState del flujo aún veía la
      // bandera puesta y dejó los botones apagados.
      if (mounted) setState(() {});
    }
  }

  Future<void> _resolverFlujo(
      Map<String, dynamic> item, String estado) async {
    // P-GES-65: la transición de fase solo se PINTA si
    // PERSISTE. Antes, con el guardado fallido, el ítem
    // quedaba «enviado» en pantalla y la tanda avanzaba (o
    // cerraba) sobre un avance que no estaba en disco: al
    // reabrir, el cliente volvía a salir y recibía el
    // mensaje dos veces. Si persistir falla, el ítem vuelve
    // a su estado anterior y la tanda NO avanza.
    final anterior = '${item['estado']}';
    item['estado'] = estado;
    // Lote 3: el envío real queda registrado en el historial del día
    // aunque falle el guardado de la tanda (el mensaje ya salió).
    if (estado == 'enviado') {
      final cid = (item['cliente_id'] as num?)?.toInt() ?? 0;
      await _registrarEnviadoHoy(cid);
    }
    final ok = await _persistir();
    if (!mounted) return;
    if (!ok) {
      item['estado'] = anterior;
      setState(() {});
      mostrarSnack(context, 'No se pudo guardar el avance en el dispositivo: la tanda no avanza. Revisa el espacio e inténtalo de nuevo.', significado: SignificadoChip.error);
      return;
    }
    _refrescarPrevia();
    if (_actual == null) {
      setState(() => _fase = 'fin');
    } else {
      setState(() {});
    }
  }

  // ---------------- plantillas (solo dueño) ----------------

  Future<bool> _guardarPlantillas(
      List<Map<String, dynamic>> nuevas) async {
    // Lote 3 (MENOR): la guarda no puede vivir solo en el botón
    // (oculto para no-dueños); el método también la exige.
    if (!AuthService().isOwner) return false;
    // A10-32·i (SOL): las DOS escrituras (la op encolada y
    // los ajustes locales) se esperan y un fallo a medias
    // NO se presenta como éxito: ni el estado en pantalla
    // cambia ni sale el «guardadas» — se avisa del fallo
    // para reintentar.
    try {
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'ajuste',
        payload: {'clave': 'plantillas_wa', 'valor': nuevas},
      );
      final aj = await LocalDb.instance.getAjustes();
      aj['plantillas_wa'] = nuevas;
      await LocalDb.instance.setAjustes(aj);
    } catch (e) {
      AppLog.error('campana_wa', 'guardar_plantillas_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudieron guardar las plantillas: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      return false;
    }
    if (mounted) {
      setState(() {
        _plantillas = nuevas;
        if (_plantillaSel.isNotEmpty &&
            !nuevas.any((p) => p['nombre'] == _plantillaSel)) {
          _plantillaSel = '';
        }
      });
      // SL-10 G04-6: sin el sufijo «(se sincronizarán)».
      mostrarSnack(context, 'Plantillas guardadas', significado: SignificadoChip.exito);
    }
    return true;
  }

  Future<void> _editarPlantilla({Map<String, dynamic>? existente}) async {
    if (!AuthService().isOwner) return;
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de sus controladores
    // (_DialogoPlantillaWa); antes se disponían nada más
    // resolver el showDialog, con la animación de salida aún
    // reconstruyendo los campos (defecto D-B1-08).
    final r = await showDialog<({String nombre, String texto})>(
      context: context,
      builder: (_) => _DialogoPlantillaWa(
        tituloDialogo:
            existente == null ? 'Nueva plantilla' : 'Editar plantilla',
        nombreInicial: existente?['nombre'] as String? ?? '',
        textoInicial: existente?['texto'] as String? ?? '',
      ),
    );
    if (r == null || !mounted) return;
    final nombre = r.nombre;
    final texto = r.texto;
    if (nombre.isEmpty || texto.isEmpty) {
      mostrarSnack(context, 'La plantilla necesita nombre y texto', significado: SignificadoChip.alerta);
      return;
    }
    // El servidor también lo rechaza, pero el estado optimista
    // local rompería el desplegable antes de sincronizar.
    final duplicada = _plantillas.any((p) =>
        p['nombre'] != existente?['nombre'] &&
        '${p['nombre']}'.toLowerCase() == nombre.toLowerCase());
    if (duplicada) {
      mostrarSnack(context, 'Ya existe una plantilla con ese nombre.', significado: SignificadoChip.alerta);
      return;
    }
    final nuevas = [
      for (final p in _plantillas)
        if (p['nombre'] != existente?['nombre']) p,
      {'nombre': nombre, 'texto': texto},
    ];
    await _guardarPlantillas(nuevas);
  }

  Future<void> _gestionarPlantillas() async {
    if (!AuthService().isOwner) return;
    await showModalBottomSheet(
      context: context,
      // F2F-14 (107-28): la hoja scrollea: con varias
      // plantillas, «Nueva plantilla» quedaba fuera.
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Plantillas de WhatsApp',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                  'Se comparten en todos los dispositivos del negocio'),
            ),
            for (final p in _plantillas)
              ListTile(
                title: Text('${p['nombre']}'),
                subtitle: Text('${p['texto']}',
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_rounded, size: 20),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _editarPlantilla(existente: p);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        // P-GES-65: borrar una plantilla
                        // compartida se CONFIRMA (peligro),
                        // no sale de un toque.
                        final ok = await DialogoApp.confirmar(
                          context,
                          titulo: '¿Eliminar la plantilla?',
                          mensaje:
                              '«${p['nombre']}» dejará de estar disponible en todos los dispositivos del negocio.',
                          aceptar: 'Eliminar',
                          peligro: true,
                        );
                        if (!ok || !mounted) return;
                        await _guardarPlantillas([
                          for (final x in _plantillas)
                            if (x['nombre'] != p['nombre']) x
                        ]);
                      },
                    ),
                  ],
                ),
              ),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('Nueva plantilla'),
              onTap: () {
                Navigator.of(ctx).pop();
                _editarPlantilla();
              },
            ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    // Yunque R5-M1-4: defensa propia (patrón de la pestaña
    // de accesos): la pantalla no depende solo de la puerta
    // de quien la monta — sin dueño no se muestra nada.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Campaña WhatsApp'),
        body: const Center(
          child: Text('Las campañas son solo del dueño.'),
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron( 'Campaña WhatsApp'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando campaña…')
          : switch (_fase) {
              'run' => _vistaRun(),
              'fin' => _vistaFin(),
              _ => _vistaSetup(),
            },
    );
  }

  Widget _vistaSetup() {
    final esDueno = AuthService().isOwner;
    return Column(
      children: [
        // F3B-42: cabecera fija del asistente en 3 pasos.
        _cabeceraPasosCampana(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(AppEspacio.lg),
            children: [
              if (_pasoAsistente == 0) ...[
        if (_hayTandaPrevia)
          // F2F-14 (107-15/107-31): reanudar es un BOTÓN con
          // la misma forma que «Iniciar tanda» (antes un
          // ListTile tocable sin forma de botón) y el
          // progreso se dice como en el resto de la pantalla
          // («Resueltos X de Y», no «N/M»).
          Card(
            color: AppColores.naranja.withValues(alpha: 0.12),
            child: Padding(
              padding: const EdgeInsets.all(AppEspacio.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Quedó una tanda sin terminar en este teléfono '
                    '(resueltos $_prevResueltos de $_prevTotal)',
                    style: AppTexto.cuerpo,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(
                              Icons.play_circle_outline_rounded),
                          label: const Text('Reanudar tanda'),
                          onPressed: () =>
                              setState(() => _fase = 'run'),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        tooltip: 'Descartar',
                        onPressed: () =>
                            _descartarTanda(confirmar: true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Text(
          'Envío asistido, uno a uno, desde tu WhatsApp. La app '
          'prepara el texto y lleva la cuenta; tú tocas enviar en '
          'cada chat. Máximo 40 por tanda.',
          style: AppTexto.secundario.copyWith(
              color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: 16),
        Text('¿A quién?',
            style: AppTexto.subtitulo
                .copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Con acceso sin activar'),
              selected: _audiencia == 'sin_activar',
              onSelected: (_) => setState(() {
                _audiencia = 'sin_activar';
                if (_plantillaSel.isEmpty) {
                  _ponerTextoDelGrupo(_textoActivacion);
                }
              }),
            ),
            ChoiceChip(
              label: const Text('Sin acceso'),
              selected: _audiencia == 'sin_acceso',
              onSelected: (_) => setState(() {
                _audiencia = 'sin_acceso';
                if (_plantillaSel.isEmpty) {
                  _ponerTextoDelGrupo(_textoInvitacion);
                }
              }),
            ),
            ChoiceChip(
              label: const Text('Activos con app'),
              selected: _audiencia == 'activos',
              onSelected: (_) => setState(() {
                _audiencia = 'activos';
                if (_plantillaSel.isEmpty) {
                  _ponerTextoDelGrupo(_textoActivos);
                }
              }),
            ),
          ],
        ),
        // F2F-14 (107-16): las audiencias se DICEN solapadas
        // (los chips parecían excluyentes y no lo son).
        const SizedBox(height: 4),
        Text(
          '«Activos con app» incluye también a los de '
          '«Con acceso sin activar».',
          style: AppTexto.secundario.copyWith(
              color: AppColores.textoSecundario(context)),
        ),
        // P-GES-65: el estado de la lista de accesos se VE
        // (verificada/cargando/falló/sin verificar) y el
        // reintento es real (vuelve a cargar la caché).
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              _estadoListaAccesos == 'verificada'
                  ? Icons.verified_rounded
                  : _estadoListaAccesos == 'falló la carga'
                      ? Icons.cloud_off_rounded
                      : Icons.hourglass_empty_rounded,
              size: 18,
              color: AppColores.textoSecundario(context),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Lista de accesos: $_estadoListaAccesos',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
            if (_estadoListaAccesos == 'falló la carga' ||
                _estadoListaAccesos == 'sin verificar')
              TextButton(
                onPressed:
                    _cargandoAccesos ? null : _cargarAccesosDetras,
                child: const Text('Reintentar ahora'),
              ),
          ],
        ),
        // P-GES-65: conteos de la audiencia elegida con sus
        // causas de exclusión (la vía «Sin acceso» viene del
        // servidor y sus conteos llegan al iniciar la tanda).
        if (_audiencia != 'sin_acceso') ...[
          const SizedBox(height: 4),
          Builder(builder: (_) {
            final c = conteoAudienciaCampana(
              todos: AccesoAppCache.instance.todos ?? const [],
              audiencia: _audiencia,
              enviadosHoy: _enviadosHoySet,
            );
            final causas = <String>[
              if (c['sin_telefono']! > 0)
                '${c['sin_telefono']} sin teléfono válido',
              if (c['pruebas']! > 0)
                '${c['pruebas']} de prueba (nunca se les escribe)',
              if (c['ya_enviados']! > 0)
                '${c['ya_enviados']} ya recibieron mensaje hoy',
              if (c['duplicados']! > 0)
                '${c['duplicados']} con teléfono repetido',
            ];
            return Text(
              'En este grupo: ${c['candidatos']} · entrarían '
              '${c['incluidos']}'
              '${causas.isEmpty ? '' : ' · fuera: ${causas.join(', ')}'}',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context)),
            );
          }),
        ],
              ],
              if (_pasoAsistente == 1) ...[
        Row(
          children: [
            Expanded(
              child: Text('Mensaje',
                  style: AppTexto.subtitulo
                      .copyWith(fontWeight: FontWeight.bold)),
            ),
            if (esDueno)
              TextButton.icon(
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: const Text('Plantillas'),
                onPressed: _gestionarPlantillas,
              ),
          ],
        ),
        if (_plantillas.isNotEmpty) ...[
          SelectorIron<String>(
            valor: _plantillaSel.isEmpty ||
                    _plantillas.any((p) => p['nombre'] == _plantillaSel)
                ? _plantillaSel
                : '',
            tituloPanel: 'Plantilla',
            opciones: [
              const OpcionSelector('', 'Texto libre (abajo)'),
              for (final p in _plantillas)
                OpcionSelector('${p['nombre']}', '${p['nombre']}'),
            ],
            alCambiar: (v) => setState(() => _plantillaSel = v ?? ''),
          ),
          const SizedBox(height: 8),
        ],
        if (_plantillaEfectiva.isEmpty)
          TextField(
            controller: _libreCtrl,
            maxLines: 5,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Escribe el mensaje… usa {nombre}',
            ),
            onChanged: (v) {
              _textoLibre = v;
              // P-GES-65: teclear marca el texto como del
              // dueño (ya no se sobrescribe al cambiar de
              // grupo); volver a un texto por defecto lo
              // desmarca.
              _textoLibreTocado = v.trim().isNotEmpty &&
                  v != _textoActivacion &&
                  v != _textoInvitacion &&
                  v != _textoActivos;
            },
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              border: Border.all(color: AppColores.bordeTarjeta(context)),
              borderRadius: BorderRadius.circular(AppRadio.sm),
            ),
            child: Text(_textoElegido),
          ),
        const SizedBox(height: 16),
        // F3B-42: el mensaje se ve como BURBUJA, tal como
        // lo recibirá el cliente (con un nombre de ejemplo).
        const Text('Así se verá',
            style: AppTexto.etiqueta),
        const SizedBox(height: 8),
        _burbujaPreviewCampana(),
              ],
              if (_pasoAsistente == 2) ...[
        // F3B-42 · Revisión: audiencia y texto, juntos,
        // antes de iniciar (sin envío real desde aquí: la
        // tanda sigue siendo asistida, uno a uno).
        Text('Revisión',
            style: AppTexto.subtitulo
                .copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text('Audiencia: ${etiquetaAudienciaCampana(_audiencia)}',
            style: AppTexto.cuerpo),
        const SizedBox(height: 12),
        _burbujaPreviewCampana(),
        if (_errorAudiencia != null) ...[
          const SizedBox(height: 12),
          Text(_errorAudiencia!,
              style: TextStyle(color: AppColores.errorTexto(context))),
        ],
              ],
            ],
          ),
        ),
        // 20×20 T3 · S16-28: el error de validación de los
        // pasos 0/1 se pinta JUNTO a la barra (donde nace),
        // no recién en Revisión.
        if (_errorAudiencia != null && _pasoAsistente < 2)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.sm, AppEspacio.lg, 0),
            child: Text(_errorAudiencia!,
                style:
                    TextStyle(color: AppColores.errorTexto(context))),
          ),
        // F3B-42: barra inferior fija en los tres pasos
        // (atrás / continuar-enviar), sin perder el borrador.
        _barraPasosCampana(),
      ],
    );
  }

  /// F3B-42: la cabecera fija «Audiencia · Mensaje ·
  /// Revisión» con el paso en curso destacado.
  Widget _cabeceraPasosCampana() {
    const pasos = ['Audiencia', 'Mensaje', 'Revisión'];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.sm),
      child: Row(
        children: [
          for (var i = 0; i < pasos.length; i++) ...[
            if (i > 0)
              Expanded(
                child: Divider(
                  color: i <= _pasoAsistente
                      ? AppColores.naranja
                      : AppColores.bordeTarjeta(context)),
              ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: i <= _pasoAsistente
                      ? AppColores.naranja
                      : AppColores.superficieElevada(context),
                  child: Text('${i + 1}',
                      style: AppTexto.minuscula.copyWith(
                          color: i <= _pasoAsistente
                              ? Colors.white
                              : AppColores.textoSecundario(context),
                          fontWeight: FontWeight.bold)),
                ),
                const SizedBox(height: 4),
                Text(pasos[i],
                    style: AppTexto.minuscula.copyWith(
                        fontWeight: i == _pasoAsistente
                            ? FontWeight.bold
                            : FontWeight.normal)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// F3B-42: la burbuja del mensaje tal como se verá en
  /// WhatsApp, con {nombre} sustituido por un ejemplo.
  Widget _burbujaPreviewCampana() {
    final texto = _textoElegido.replaceAll('{nombre}', 'Ana');
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.all(AppEspacio.md),
        decoration: BoxDecoration(
          color: AppColores.superficieElevada(context),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(AppRadio.md),
            topRight: Radius.circular(AppRadio.md),
            bottomRight: Radius.circular(AppRadio.md),
            bottomLeft: Radius.circular(2),
          ),
          border:
              Border.all(color: AppColores.bordeTarjeta(context)),
        ),
        child: Text(texto, style: AppTexto.cuerpo),
      ),
    );
  }

  /// 20×20 T3 · S16-28: salir de cada paso exige su
  /// validación — la audiencia se comprueba al salir del
  /// paso 1 (la verificación de accesos que antes solo
  /// corría al iniciar la tanda, con el error enterrado
  /// en Revisión) y el texto no vacío al salir del paso
  /// 2. El error se queda en el paso que lo produce.
  Future<void> _continuarAsistente() async {
    if (_pasoAsistente == 0) {
      if (_audiencia != 'sin_acceso' &&
          !await _asegurarAccesosVerificados()) {
        if (!mounted) return;
        setState(() => _errorAudiencia =
            'La lista de accesos no se pudo verificar. Revisa '
            'la conexión y reinténtalo: la campaña no se '
            'envía sin comprobarla.');
        return;
      }
      if (!mounted) return;
      setState(() {
        _errorAudiencia = null;
        _pasoAsistente = 1;
      });
      return;
    }
    if (_pasoAsistente == 1) {
      if (_textoElegido.trim().isEmpty) {
        setState(() => _errorAudiencia =
            'Escribe el mensaje antes de continuar.');
        return;
      }
      setState(() {
        _errorAudiencia = null;
        _pasoAsistente = 2;
      });
    }
  }

  /// F3B-42: barra inferior fija atrás / continuar; en el
  /// último paso, el botón es «Iniciar tanda» (la acción de
  /// siempre, con su estado ocupado visible — F2F-14).
  Widget _barraPasosCampana() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
            AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
        child: Row(
          children: [
            if (_pasoAsistente > 0)
              OutlinedButton.icon(
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text('Atrás'),
                onPressed: () =>
                    setState(() => _pasoAsistente--),
              ),
            if (_pasoAsistente > 0)
              const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: _pasoAsistente < 2
                  ? FilledButton.icon(
                      icon: const Icon(Icons.arrow_forward_rounded,
                          size: 18),
                      label: const Text('Continuar'),
                      // S16-28: Continuar VALIDA el paso
                      // (ver _continuarAsistente).
                      onPressed: _continuarAsistente,
                    )
                  : FilledButton.icon(
                      // F2F-14 (107-21): ocupado se VE.
                      icon: _iniciando
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2))
                          : const Icon(Icons.playlist_play_rounded),
                      label: Text(
                          _iniciando ? 'Iniciando…' : 'Iniciar tanda'),
                      onPressed: _iniciando ? null : _iniciarTanda,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _vistaRun() {
    final actual = _actual;
    if (actual == null) {
      // Todo resuelto pero la fase no cambió (p. ej. reanudada ya
      // completa): ir a fin.
      WidgetsBinding.instance
          .addPostFrameCallback((_) {
        if (mounted) setState(() => _fase = 'fin');
      });
      // F2F-14 (107-22): esto no es una carga: la tanda ya
      // terminó y la fase está cambiando a «fin».
      return const Center(child: Text('Tanda terminada'));
    }
    final abierto = actual['estado'] == 'abierto';
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        LinearProgressIndicator(
          value: _items.isEmpty ? 0 : _resueltos / _items.length,
        ),
        const SizedBox(height: 8),
        Text(
          'Resueltos $_resueltos de ${_items.length} · '
          'enviados $_enviados · saltados $_saltados',
          style: AppTexto.metadato.copyWith(
              color: AppColores.textoSecundario(context)),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${actual['nombre']}',
                    style: AppTexto.titulo),
                Text('Tel. ${actual['telefono']}',
                    style: TextStyle(
                        color: AppColores.textoSecundario(context))),
                const Divider(height: 24),
                Text(_mensajePara(actual)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (abierto) ...[
          const Text(
            'Abriste WhatsApp para este cliente. ¿Lo enviaste?',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Sí, enviado'),
                  onPressed: _resolviendo
                      ? null
                      : () => _resolver(actual, 'enviado'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: _resolviendo
                      ? null
                      : () => _resolver(actual, 'saltado'),
                  child: const Text('No, saltar'),
                ),
              ),
            ],
          ),
          // F2F-14 (107-23): tras abrir WhatsApp se puede
          // abrir OTRA VEZ para este cliente.
          TextButton.icon(
            icon: const Icon(Icons.chat_rounded, size: 16),
            label: const Text('Abrir WhatsApp otra vez'),
            onPressed:
                _abriendoWa ? null : () => _abrirWhatsApp(actual),
          ),
        ] else ...[
          // F2F-14 (107-24): la misma forma en los dos
          // estados: Abrir y Saltar comparten fila y peso.
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  icon: _abriendoWa
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child:
                              CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.chat_rounded, size: 18),
                  label: Text(
                      _abriendoWa ? 'Abriendo…' : 'Abrir WhatsApp'),
                  onPressed:
                      _abriendoWa ? null : () => _abrirWhatsApp(actual),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: _resolviendo
                      ? null
                      : () => _resolver(actual, 'saltado'),
                  child: const Text('Saltar este cliente'),
                ),
              ),
            ],
          ),
        ],
        // F2F-14 (107-23): el último resuelto se puede
        // deshacer (un toque equivocado no condena la tanda).
        if (_resueltos > 0)
          TextButton.icon(
            icon: const Icon(Icons.undo_rounded, size: 16),
            label: const Text('Deshacer el último resuelto'),
            onPressed: _resolviendo ? null : _deshacerUltimoResuelto,
          ),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () {
            _refrescarPrevia();
            setState(() => _fase = 'setup');
          },
          child: const Text(
              'Pausar tanda (queda guardada para reanudar)'),
        ),
      ],
    );
  }

  Widget _vistaFin() {
    // P-GES-65: la pantalla final lleva la LISTA REVISABLE
    // de enviados y saltados (nombre a nombre), no solo los
    // conteos; y si nadie recibió el mensaje, lo dice tal
    // cual: «Cerrada sin envíos».
    final enviados = [
      for (final i in _items)
        if (i['estado'] == 'enviado') i,
    ];
    final saltados = [
      for (final i in _items)
        if (i['estado'] == 'saltado') i,
    ];
    Widget seccion(String titulo, IconData icono,
        List<Map<String, dynamic>> filas) {
      if (filas.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppEspacio.md),
          Row(children: [
            Icon(icono, size: 18, color: AppColores.naranja),
            const SizedBox(width: 6),
            Text('$titulo (${filas.length})', style: AppTexto.etiqueta),
          ]),
          const SizedBox(height: 4),
          for (final i in filas)
            Padding(
              padding:
                  const EdgeInsets.only(left: AppEspacio.xl, bottom: 2),
              child: Text('${i['nombre'] ?? 'Sin nombre'}',
                  style: AppTexto.secundario),
            ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.all(AppEspacio.xl),
      children: [
        Icon(
          enviados.isEmpty
              ? Icons.mark_chat_read_rounded
              : Icons.check_circle_outline_rounded,
          size: 56,
          color: AppColores.exito,
        ),
        const SizedBox(height: 12),
        Text(
          enviados.isEmpty ? 'Cerrada sin envíos' : 'Tanda terminada',
          style: AppTexto.tituloPagina,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Enviados: $_enviados · Saltados: $_saltados · '
          'Total: ${_items.length}',
          textAlign: TextAlign.center,
          style: AppTexto.secundario,
        ),
        seccion('Enviados', Icons.check_circle_rounded, enviados),
        seccion('Saltados', Icons.skip_next_rounded, saltados),
        const SizedBox(height: 20),
        // F2F-14 (107-32): el botón no «cierra» sin más:
        // descarta la tanda guardada y vuelve al inicio.
        FilledButton(
          onPressed: () async {
            await _descartarTanda();
          },
          child: const Text('Descartar tanda y volver'),
        ),
      ],
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): editor de plantilla
/// de campaña como StatefulWidget DUEÑO de sus
/// controladores, dispuestos en dispose() — el patrón de la
/// casa. Devuelve los textos recortados al guardar; null al
/// cancelar.
class _DialogoPlantillaWa extends StatefulWidget {
  const _DialogoPlantillaWa({
    required this.tituloDialogo,
    required this.nombreInicial,
    required this.textoInicial,
  });

  final String tituloDialogo;
  final String nombreInicial;
  final String textoInicial;

  @override
  State<_DialogoPlantillaWa> createState() =>
      _DialogoPlantillaWaState();
}

class _DialogoPlantillaWaState extends State<_DialogoPlantillaWa> {
  late final TextEditingController _nomCtrl;
  late final TextEditingController _txtCtrl;

  @override
  void initState() {
    super.initState();
    _nomCtrl = TextEditingController(text: widget.nombreInicial);
    _txtCtrl = TextEditingController(text: widget.textoInicial);
  }

  @override
  void dispose() {
    _nomCtrl.dispose();
    _txtCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // P-GES-65: validación EN VIVO — el error va junto a
    // cada campo mientras se teclea y Guardar queda
    // deshabilitado hasta que nombre y texto valen (antes
    // el vacío se descubría al guardar, con un snack).
    final nombreOk = _nomCtrl.text.trim().isNotEmpty;
    final textoOk = _txtCtrl.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(widget.tituloDialogo),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nomCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Nombre',
                errorText: nombreOk ? null : 'El nombre es obligatorio.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _txtCtrl,
              onChanged: (_) => setState(() {}),
              maxLines: 6,
              decoration: InputDecoration(
                labelText: 'Texto (usa {nombre} para el cliente)',
                border: const OutlineInputBorder(),
                errorText: textoOk ? null : 'El texto es obligatorio.',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: (nombreOk && textoOk)
              ? () => Navigator.of(context).pop((
                    nombre: _nomCtrl.text.trim(),
                    texto: _txtCtrl.text.trim(),
                  ))
              : null,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
