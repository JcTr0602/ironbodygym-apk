/// Bloque G de Invitados (v1.5.0): bandeja de Gestión.
///
/// Lista y detalle de los invitados registrados desde la app de
/// clientes. TODO vive en Supabase y se lee por RPC de staff
/// (lib/invitados.dart): la bandeja necesita conexión; a cambio no
/// hay espejo local que se desactualice. La lista NO muestra datos
/// corporales (diseño §8); las medidas autodeclaradas viven en el
/// detalle, visibles ANTES de Convertir junto con la última sync
/// (ajuste 5 de Argón).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_log.dart';
import '../auth.dart';
import '../bloque3.dart';
import '../invitados.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../plus_reportes.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../visitas_invitados.dart';
import 'app_bar.dart';
import 'editor_plan_nutricional.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'hoja_accion.dart';
import 'horario_gym.dart';
import 'inscribir.dart';
import 'reportes_plus.dart';
import 'skeleton.dart';
import 'widgets.dart';

// ---------------------------------------------------------------------------
// Bandeja (lista)
// ---------------------------------------------------------------------------

/// F2D-01 (073-19): el texto ÚNICO de la banda offline de
/// Invitados (lista y ficha lo comparten). Dice qué SÍ se
/// puede (consultar e inscribir, que es lo que la
/// conversión sin conexión permite) y qué no (el resto
/// espera a la sincronización) — fuera el «solo consulta
/// (puedes inscribirlo)» que se contradecía en una frase.
String textoBandaOfflineInvitados(DateTime? guardadosEn) =>
    '📴 Sin conexión · datos guardados '
    '${guardadosEn != null ? hace(guardadosEn) : ''} · '
    'puedes consultar e inscribir; el resto se aplica al '
    'sincronizar';

class InvitadosScreen extends StatefulWidget {
  /// v1.6.0: embebida como pestaña de «Usuarios» (sin Scaffold ni
  /// AppBar propios; las acciones de la AppBar van en una fila).
  final bool embebido;

  /// Filtro con el que abre la bandeja ('todos' por defecto).
  final String filtroInicial;

  const InvitadosScreen(
      {super.key, this.embebido = false, this.filtroInicial = 'todos'});
  @override
  State<InvitadosScreen> createState() => _InvitadosScreenState();
}

/// v1.8.0: ciclo del op_id de los lotes COMPARTIDO por la lista
/// y el detalle (la huella distingue cada intención).
final _loteInvitados = AccionLoteInvitados();

/// Dorado de la pastilla y la línea Plus (rango «Invitado Plus»).
/// 1.43 (YUNQUE 1.42 · E-03): NO es una constante: el dorado
/// tiene par declarado por brillo (claro 0xFF9A7B0A / oscuro
/// 0xFFD4AF37, [AppColores.doradoPlusDe]) — la constante
/// anterior pintaba el de claro también en tema oscuro,
/// donde se apaga sobre grafito. Cada consumidor resuelve
/// el par con su contexto.

/// 1.29 (FB-05 · D-B1-05): costuras de test (patrón de la casa,
/// cf. leerNominaPermisosParaTest en panel_permisos.dart): el
/// servicio de la bandeja y la fuente del conteo de reportes
/// Plus, inyectables. En producción valen null y manda lo real.
@visibleForTesting
InvitadosService? servicioInvitadosParaTest;

@visibleForTesting
Future<int> Function()? conteoReportesPlusParaTest;

/// 1.42 (INV-LISTA · F7): fuente de la LISTA de reportes
/// pendientes (no solo el conteo): de ella salen los ids de
/// invitados con reporte por confirmar, que la fila marca.
/// Inyectable por la misma razón que el conteo.
@visibleForTesting
Future<List<ReportePlus>> Function()? reportesPendientesParaTest;

/// 1.49 (A9c-09): la verificación de conversiones en
/// SEGUNDO PLANO, ÚNICA: lista y detalle llevaban copias
/// idénticas del método (llamar al servicio, contar
/// confirmadas y recargar sin re-verificar si la
/// generación sigue vigente). Cada pantalla aporta su
/// guarda de vigencia y su recarga.
Future<void> verificarConversionesEnFondoCompartido({
  required InvitadosService svc,
  required bool Function() sigueVigente,
  required Future<void> Function() recargar,
}) async {
  int confirmadas = 0;
  try {
    confirmadas = await svc.verificarConversiones();
  } catch (_) {}
  if (confirmadas <= 0) return;
  if (!sigueVigente()) return;
  await recargar();
}

/// 1.49 (A9c-08): la persistencia del resultado de un
/// lote, ÚNICA: lista y detalle copiaban el bloque entero
/// (serializar el resultado y guardarlo con
/// guardarResultadoLote ANTES de pintarlo, v1.12.0 E4).
/// 1.50 A9c-30: ya NO traga el fallo de escritura —
/// reintenta una vez, lo registra y devuelve si la copia
/// local quedó guardada; el resumen se muestra igual y,
/// si la copia no se guardó, el llamador lo avisa (no se
/// afirma una durabilidad que no hubo).
Future<bool> persistirResultadoLoteCompartido({
  required String loteId,
  required String accion,
  required ResultadoLote res,
}) async {
  final resultadoJson = jsonEncode({
    'accion': res.accion,
    'aplicados': res.aplicados,
    'omitidos': res.omitidos,
    'fallidos': res.fallidos,
    'repetida': res.repetida,
    'items': [
      for (final it in res.items)
        {
          'id': it.id,
          'ok': it.ok,
          'codigo': it.codigo,
          'motivo': it.motivo,
          'plus_hasta': it.plusHasta?.toIso8601String(),
          'caduca_en': it.caducaEn?.toIso8601String(),
        },
    ],
  });
  for (var intento = 0; intento < 2; intento++) {
    try {
      await LocalDb.instance.guardarResultadoLote(
        loteId: loteId,
        accion: accion,
        resultadoJson: resultadoJson,
      );
      return true;
    } catch (e) {
      AppLog.error('invitados', 'resumen_lote_persistir_fallo',
          d: 'intento=$intento $e');
    }
  }
  return false;
}

/// 1.49 (A9c-12): la fila etiqueta/valor de las fichas,
/// ÚNICA: la llevaban copiada el detalle del invitado y
/// el diálogo de clave (mismo cuerpo, mismo ancho 130).
Widget lineaEtiquetaValorInvitado(String etiqueta, String valor) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
            width: 130,
            child: Text(etiqueta, style: AppTexto.secundario)),
        Expanded(child: Text(valor, style: AppTexto.cuerpo)),
      ],
    ),
  );
}

/// 1.49 (A9c-13): el lanzamiento de WhatsApp/llamada de
/// un invitado, ÚNICO: lista y detalle copiaban el flujo
/// (normalizar, launchUrl externo, captura con log). Lo
/// que NO se unifica es el aviso: cada superficie
/// conserva el suyo (la lista, snack con guarda mounted;
/// el detalle, su _snack y su aviso de número no válido
/// antes de llamar aquí).
Future<void> abrirWhatsappInvitadoCompartido(
  String telefono, {
  required String tagLog,
  required void Function() alFallo,
}) async {
  final num = normalizarTelefonoWaMe(telefono);
  if (num.isEmpty) return;
  try {
    final ok = await launchUrl(Uri.parse('https://wa.me/$num'),
        mode: LaunchMode.externalApplication);
    if (!ok) alFallo();
  } catch (e) {
    AppLog.error('invitados', tagLog, d: '$e');
    alFallo();
  }
}

/// La llamada, gemela de [abrirWhatsappInvitadoCompartido].
Future<void> abrirLlamadaInvitadoCompartido(
  String telefono, {
  required String tagLog,
  required void Function() alFallo,
}) async {
  final uri = uriLlamadaInvitado(telefono);
  if (uri == null) return;
  try {
    final ok = await launchUrl(Uri.parse(uri),
        mode: LaunchMode.externalApplication);
    if (!ok) alFallo();
  } catch (e) {
    AppLog.error('invitados', tagLog, d: '$e');
    alFallo();
  }
}

class _InvitadosScreenState extends State<InvitadosScreen> {
  final _svcReal = InvitadosService();
  InvitadosService get _svc => servicioInvitadosParaTest ?? _svcReal;
  // 1.44 (Invitados V3 §2.1): los filtros viven en la hoja
  // «Filtrar invitados», en dos grupos. Grupo «Estado»:
  // todos · nuevos · por_expirar · caducados · convertidos.
  // Grupo «Tipo»: plus · plus_por_vencer (del servidor) y los
  // locales candidatos/con_reporte (ver _abrirHojaFiltros).
  // Nombres de la V3: «Cuenta por vencer» (antes «Cuenta por
  // expirar») y «Vencidos» (antes «Caducados»).
  static const _filtros = <({String id, String etiqueta})>[
    (id: 'todos', etiqueta: 'Todos'),
    (id: 'nuevos', etiqueta: 'Nuevos'),
    (id: 'por_expirar', etiqueta: 'Cuenta por vencer'),
    (id: 'caducados', etiqueta: 'Vencidos'),
    (id: 'plus', etiqueta: 'Plus'),
    (id: 'plus_por_vencer', etiqueta: 'Plus por vencer'),
    (id: 'convertidos', etiqueta: 'Convertidos'),
  ];
  String _filtro = 'todos';
  bool _cargando = true;
  String? _error;
  // 1.39 (Argón M6-08): paginación incremental de la
  // lista (el servidor pagina de 50 en 50 y la pantalla
  // solo pedía la primera página: las filas 51+ eran
  // inalcanzables aunque el chip anunciara el total) y
  // guarda de ejecución del lote compartido.
  bool _cargandoMas = false;
  bool _ejecutandoLote = false;
  // 1.44 (V3 §3.2): ¿la última página vino COMPLETA (50)?
  // Sin total conocido, es la única señal honesta de que
  // pueden quedar más: la paginación deja de depender de
  // que el servidor mande el total.
  bool _ultimaPaginaCompleta = false;
  // 1.44 (V3 §6.2): el error que dejó la lista vacía ¿fue
  // de red o del servidor? La pantalla de error no le echa
  // la culpa a la conexión cuando el servidor respondió.
  bool _errorFueRed = false;
  // 1.44 (V3 §3.1): auto-carga de páginas mientras se
  // busca — temporizador y contador de intentos (tope: 10
  // páginas por búsqueda).
  Timer? _timerAutoBusqueda;
  int _autoCargasBusqueda = 0;
  // 1.28 (M4-A11): generación de carga de la lista — una
  // carga vieja que termina tarde no pisa la foto nueva.
  int _cargaGen = 0;
  List<InvitadoResumen> _lista = [];
  Map<String, ConversionInvitado> _locales = {};
  // 1.25 T87: visitas (30 días) por invitado, para la
  // insignia de candidato SIN entrar uno a uno. Se
  // cargan tras la lista, sin bloquear la pintura.
  Map<String, int> _visitasLista = {};

  /// F2D-02 (073-20): las visitas de la lista ya cargaron —
  /// sin esto, los conteos locales se afirmaban con las
  /// visitas aún en vuelo.
  bool _visitasListaCargadas = false;

  /// F2D-02 (073-03): la copia guardada está pintada y la
  /// lectura fresca sigue en curso — se declara
  /// «actualizando» en vez de sustituir en silencio.
  bool _actualizando = false;

  /// F2D-02 (073-02): el filtro al que pertenece la lista
  /// pintada; al cambiar de filtro, las filas del anterior
  /// no se enseñan como si fueran del nuevo.
  String _filtroPintado = 'todos';

  /// F2D-02 (073-11): el párrafo de contexto de la cabecera
  /// se puede plegar (la cabecera fija come lista).
  bool _contextoExpandido = true;
  int _umbralLista = umbralVisitasDefecto;
  // v1.6.0: ids de clientes de la base LOCAL, para contar la historia
  // completa del convertido (si su cliente ya no existe aquí, fue
  // eliminado después de la conversión).
  // v1.12.0 (B3/B4): mapa id → fila del espejo (para leer estado y
  // fecha de eliminación) + fechas del registro local de bajas.
  Map<String, Map<String, dynamic>> _clientesPorId = {};
  Map<int, String> _fechasEliminados = {};
  // v1.8.0: conteos de cabecera (del servidor), modo offline de
  // SOLO LECTURA (J3/G1) y multiselección para acciones en lote.
  InvitadosConteos? _conteos;
  bool _offline = false;
  DateTime? _cacheAt;
  final Set<String> _seleccion = {};
  // 1.44 (Invitados V3 §5.1 · N-07.1): el modo selección es un
  // ESTADO explícito, no un derivado de «hay elegidos»: se
  // entra con CERO elegidos (botón «Seleccionar» de la línea
  // de ayuda o pulsación larga) y la barra de lote solo se
  // pinta con 1+ elegidos.
  bool _seleccionActiva = false;
  bool get _modoSeleccion => _seleccionActiva;
  // v1.12.0 (A): buscador, orden y barra de letras sobre la página
  // cargada (la bandeja pagina en el servidor: se ordena y busca
  // sobre lo cargado y se muestra «X de Y cargados»).
  final _busquedaCtrl = TextEditingController();
  final _scroll = ScrollController();
  // 1.25 T119 (F3-30): el salto por letra estimaba 120 px por
  // tarjeta que miden ~170 (el propio comentario lo decía):
  // ahora el alto se MIDE de la primera tarjeta pintada.
  // 1.36 H-B3 (136-706): clave estable por invitado para que
  // el salto por letra use ensureVisible sobre la fila real
  // cuando ya está construida (sin estimar altos).
  String _busqueda = '';
  String _orden = 'servidor';
  // v1.12.0 (C5): reportes Plus por atender (best-effort; null si
  // no se pudo consultar: no se pinta nada en vez de un 0 falso).
  int? _reportesPlusPendientes;
  // 1.42 (INV-LISTA · F6): la consulta de reportes FALLÓ — la
  // lista lo dice con su reintento en vez de esconder el chip
  // en silencio (un null a secas era indistinguible de «sin
  // pendientes» y la ventana de 24 h podía cerrarse invisible).
  bool _conteoReportesFallo = false;
  // 1.42 (INV-LISTA · F7): ids de invitados con un reporte
  // Plus por confirmar, de la misma lectura que el contador:
  // la fila de ESE invitado se marca, sin emparejar a ojo
  // contra la bandeja.
  Set<String> _idsConReportePendiente = {};
  // 1.42 (INV-LISTA · F13): filtro LOCAL sobre lo cargado
  // (como la búsqueda, no es vocabulario del servidor):
  // 'candidatos' | 'con_reporte' | null.
  String? _filtroLocal;

  @override
  void dispose() {
    _timerAutoBusqueda?.cancel();
    _busquedaCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Lista visible: filtro de caducados defensivo (si el servidor
  /// aún no soporta el filtro, las filas que no son caducadas se
  /// descartan aquí en vez de mostrarse como caducadas) + búsqueda
  /// + orden. Los conteos de cabecera NO se recalculan desde aquí:
  /// siguen siendo los del servidor (F4).
  // 1.49 (A9c-05): la derivación visible se memoriza por
  // sus insumos (antes cada rebuild re-filtraba y
  // re-ordenaba la lista entera varias veces: el getter
  // se lee en el cuerpo, en la banda y en el pie).
  List<InvitadoResumen>? _visibleCache;
  List<InvitadoResumen>? _visibleCacheDeLista;
  String? _visibleCacheFiltro;
  String? _visibleCacheFiltroLocal;
  String? _visibleCacheBusqueda;
  String? _visibleCacheOrden;
  Map<String, int>? _visibleCacheVisitas;
  int? _visibleCacheUmbral;
  Set<String>? _visibleCacheReportes;

  List<InvitadoResumen> get _listaVisible {
    final cache = _visibleCache;
    if (cache != null &&
        identical(_visibleCacheDeLista, _lista) &&
        _visibleCacheFiltro == _filtro &&
        _visibleCacheFiltroLocal == _filtroLocal &&
        _visibleCacheBusqueda == _busqueda &&
        _visibleCacheOrden == _orden &&
        identical(_visibleCacheVisitas, _visitasLista) &&
        _visibleCacheUmbral == _umbralLista &&
        identical(_visibleCacheReportes, _idsConReportePendiente)) {
      return cache;
    }
    final visible = _derivarListaVisible();
    _visibleCache = visible;
    _visibleCacheDeLista = _lista;
    _visibleCacheFiltro = _filtro;
    _visibleCacheFiltroLocal = _filtroLocal;
    _visibleCacheBusqueda = _busqueda;
    _visibleCacheOrden = _orden;
    _visibleCacheVisitas = _visitasLista;
    _visibleCacheUmbral = _umbralLista;
    _visibleCacheReportes = _idsConReportePendiente;
    return visible;
  }

  List<InvitadoResumen> _derivarListaVisible() {
    var lista = _lista;
    if (_filtro == 'caducados') {
      lista = [for (final i in lista) if (i.caducado) i];
    }
    // 1.42 (F13): el filtro local corre sobre lo cargado,
    // antes de la búsqueda, con las visitas ya leídas.
    if (_filtroLocal == 'candidatos') {
      lista = filtrarInvitadosCandidatos(lista,
          visitasPorId: _visitasLista, umbral: _umbralLista);
    } else if (_filtroLocal == 'con_reporte') {
      lista = filtrarInvitadosConReporte(lista,
          idsConReporte: _idsConReportePendiente);
    }
    lista = filtrarInvitadosBusqueda(lista, _busqueda);
    if (_orden != 'servidor') lista = ordenarInvitados(lista, _orden);
    return lista;
  }

  /// 1.42 (F13/ND6): conteos LOCALES de los chips de filtro
  /// local, sobre la lista cargada (no son cifras del
  /// servidor: por eso el chip se esconde en cero en vez de
  /// prometer un total que la paginación no respalda).
  int get _conteoCandidatos => filtrarInvitadosCandidatos(_lista,
          visitasPorId: _visitasLista, umbral: _umbralLista)
      .length;
  int get _conteoConReporte => filtrarInvitadosConReporte(_lista,
          idsConReporte: _idsConReportePendiente)
      .length;

  /// Estado B3/B4 de un convertido de la lista (veredicto de Argón:
  /// 3 estados, nunca «eliminado» falso por retraso del espejo).
  ({EstadoConvertido estado, String? eliminadoEn}) _estadoConvertidoLista(
      InvitadoResumen inv) {
    final local = _locales[inv.id];
    final enCurso = local != null &&
        (local.estado == EstadoConversion.preparada ||
            local.estado == EstadoConversion.opEncolada);
    final fila = inv.clienteId == null
        ? null
        : _clientesPorId['${inv.clienteId}'];
    final fecha = inv.clienteId == null
        ? null
        : _fechasEliminados[inv.clienteId];
    return resolverEstadoConvertido(
      conversionEnCurso: enCurso,
      filaCliente: fila,
      enRegistroEliminados: fecha != null,
      fechaRegistroEliminados: fecha,
    );
  }

  @override
  void initState() {
    super.initState();
    _filtro = widget.filtroInicial;
    _cargar();
  }

  /// 1.44 (V3 §5): vaciar la selección SALE del modo
  /// selección (el estado es explícito: sin esta salida, un
  /// cambio de filtro o de búsqueda dejaría el modo activo
  /// con cero elegidos y la cabecera sustituida para
  /// siempre).
  void _vaciarSeleccion() {
    _seleccion.clear();
    _seleccionActiva = false;
  }

  void _limpiarSeleccion() {
    if (_seleccion.isNotEmpty || _seleccionActiva) {
      setState(_vaciarSeleccion);
    }
  }

  Future<void> _cargar(
      {bool verificar = true,
      bool conservarSeleccion = false}) async {
    final gen = ++_cargaGen;
    setState(() {
      _cargando = true;
      _error = null;
      // F2D-02: la carga nueva invalida las visitas de la
      // lista anterior hasta que las suyas carguen.
      _visitasListaCargadas = false;
    });
    // 1.32 (H-B5-2): el cierre de conversiones SALE del camino
    // de pintado. verificarConversiones puede disparar
    // confirmarConversion, una ESCRITURA sin timeout a
    // propósito (un corte del lado cliente no debe fingir que
    // el servidor no aplicó): esperarla aquí dejaba el spinner
    // eterno con la red colgada, antes de pintar nada. Ahora
    // va en segundo plano y, si confirma alguna conversión, la
    // lista se recarga sola (sin re-verificar).
    if (verificar) {
      unawaited(_verificarConversionesEnFondo(gen));
    }
    // 1.32 (H-B5-1): la caché local pinta en el primer frame
    // (la vista «Todos», la única cacheada): la lista ya no
    // espera a la RPC (12 s) para enseñar lo que el teléfono
    // ya sabe. Se pinta en modo sin conexión (solo lectura) y
    // la respuesta fresca la sustituye al llegar, como la
    // ficha. Antes la caché solo entraba en el catch, tras el
    // timeout entero.
    var pintoCache = false;
    if (_filtro == 'todos') {
      final cache = await _svc.leerCacheInvitados();
      if (!mounted || gen != _cargaGen) return;
      if (cache != null && cache.lista.isNotEmpty) {
        pintoCache = true;
        setState(() {
          _lista = cache.lista;
          _conteos = cache.resumen;
          _offline = true;
          _cacheAt = cache.cachedAt;
          if (!conservarSeleccion) _vaciarSeleccion();
          _cargando = false;
          _error = null;
          // F2D-02 (073-03): la copia se presenta como lo
          // que es — una foto mientras se actualiza.
          _actualizando = true;
          _filtroPintado = 'todos';
        });
        // Jornada 2 · 1.35: las visitas son dato LOCAL
        // (tabla visitas_invitados + umbral en meta): el
        // conteo de candidato también corre sobre la lista
        // en caché. Sin esta llamada, el chip de candidato
        // —la conversión que la banda offline de la lista
        // promete— no se pintaba jamás sin conexión y la
        // rama offline de _convertirDesdeLista era código
        // inalcanzable: la banda decía «conversión
        // disponible» y desde la lista no se podía.
        _cargarVisitasLista(cache.lista);
        // 1.39 (Argón M6-03): y las conversiones locales,
        // por la misma razón (ver _cargarLocalesCache).
        _cargarLocalesCache();
      }
    }
    try {
      // 1.49 (A9c-03): listar, resumen, conversiones locales
      // y clientes son independientes: se lanzan JUNTOS en
      // vez de pagarse en serie antes del primer pintado
      // fresco (los resultados se consumen en el mismo
      // orden y con las mismas guardas de generación).
      final fLista = _svc.listar(filtro: _filtro);
      final fConteos = _svc.resumen();
      final fLocales = ConversionInvitadoStore().todas();
      final lista = await fLista;
      final conteos = await fConteos;
      final locales = await fLocales;
      // 1.49 (A9c-02): los clientes que esta carga consume
      // son los de la lista (su mapa por id) y las shells
      // 'eliminado' por sellar: se leen POR IDS (los de las
      // shells salen de una consulta SQL por estado), no
      // el espejo entero.
      final idsShells =
          await LocalDb.instance.idsClientesPorEstadoJson('eliminado');
      final idsClientes = <int>{
        for (final inv in lista)
          if (inv.clienteId != null) inv.clienteId!,
        ...idsShells,
      };
      final clientes = await LocalDb.instance
          .mirrorPorIds('clientes', idsClientes.toList());
      // v1.12.0 (B4): fechas de bajas ya registradas + sellar las
      // shells estado='eliminado' que se ven por primera vez (solo
      // las que faltan: INSERT OR IGNORE, sin reescribir fechas).
      var fechas = await LocalDb.instance.fechasClientesEliminados();
      var hayShellEliminada = false;
      for (final c in clientes) {
        if ('${c['estado'] ?? ''}' != 'eliminado') continue;
        hayShellEliminada = true;
        final cid = (c['id'] as num?)?.toInt();
        if (cid == null || fechas.containsKey(cid)) continue;
        await LocalDb.instance.registrarClienteEliminadoVisto(cid);
      }
      if (hayShellEliminada) {
        fechas = await LocalDb.instance.fechasClientesEliminados();
      }
      // 1.29 (FB-05 · D-B1-05): el conteo de reportes Plus ya
      // NO se espera aquí: es una RPC con su propio timeout y
      // la lista — que ya está disponible — pintaba tras ella
      // (hasta 12 s de «cargando» con todo en local). Se pide
      // en segundo plano tras pintar (ver
      // _actualizarConteoReportes); la insignia aparece sola.
      if (!mounted || gen != _cargaGen) return;
      // G1: la caché guarda SOLO el par {resumen, lista «Todos»}.
      // 1.50 (A9c-15): el filtro de ESTA carga se congela antes
      // del await y la generación se re-chequea tras él: una
      // carga vieja no pinta su éxito sobre el filtro nuevo.
      final filtroDeEstaCarga = _filtro;
      if (_filtro == 'todos') {
        await _svc.guardarCacheInvitados(
            resumen: conteos, listaTodos: lista);
      }
      if (!mounted || gen != _cargaGen) return;
      _ultimaPaginaCompleta = lista.length >= 50;
      setState(() {
        _lista = lista;
        _conteos = conteos;
        _offline = false;
        _cacheAt = null;
        // 1.50 (A9c-22): la recarga post-lote CONSERVA la
        // selección (los fallidos que el diálogo prometió
        // dejar seleccionados para reintentar), intersectada
        // con la lista nueva; el resto de recargas vacía.
        if (conservarSeleccion) {
          final idsNuevos = {for (final i in lista) i.id};
          _seleccion.retainWhere(idsNuevos.contains);
          _seleccionActiva = _seleccion.isNotEmpty;
        } else {
          _vaciarSeleccion();
        }
        _locales = {for (final c in locales) c.invitadoId: c};
        _clientesPorId = {
          for (final c in clientes) '${c['id']}': c,
        };
        _fechasEliminados = fechas;
        _cargando = false;
        _actualizando = false;
        _filtroPintado = filtroDeEstaCarga;
      });
      _cargarVisitasLista(lista);
      // 1.36 H-B3 (136-711): filas omitidas por sucias ya no
      // se tragan: la bandeja avisa de datos parciales.
      if (_svc.omitidasUltimaLista > 0 && mounted) {
        mostrarSnack(context,
            'Datos parciales: ${_svc.omitidasUltimaLista} '
            'registro(s) no se pudieron leer y no se muestran.',
            significado: SignificadoChip.alerta);
      }
      // 1.29 (FB-05): con la lista YA pintada, el conteo de
      // reportes Plus se pide en segundo plano.
      unawaited(_actualizarConteoReportes(gen));
    } catch (e) {
      if (!mounted || gen != _cargaGen) return;
      // 1.32 (H-B5-1): con la caché ya pintada en solo lectura,
      // un fallo al refrescar no tumba la vista a la pantalla
      // de error: se conserva la copia y se avisa.
      if (pintoCache) {
        setState(() {
          _cargando = false;
          _actualizando = false;
        });
        // P-GES-48: con caché pintada, el fallo se dice
        // «actualizando datos guardados» — no «sin
        // conexión» sin prueba (el mensaje crudo del error
        // de red lo afirmaba) — y la ruta de caché TAMBIÉN
        // refresca el conteo de reportes, como la de éxito.
        mostrarSnack(context,
            textoErrorConCacheInvitados(
                fueRed: e is InvitadoError && e.codigo == 'RED'),
            significado: SignificadoChip.alerta);
        unawaited(_actualizarConteoReportes(gen));
        return;
      }
      // 1.28 (M4-A11/R2M4-H6): si la pantalla YA enseña datos
      // frescos, un fallo de red de una recarga NO los pisa
      // con la caché vieja ni resetea el filtro elegido: se
      // conserva la vista y se avisa. La caché solo manda
      // cuando no hay nada fresco que conservar.
      if (e is InvitadoError && e.codigo == 'RED' && _lista.isNotEmpty) {
        setState(() {
          _cargando = false;
          _actualizando = false;
        });
        // 136-319: «RED» del clasificador es «red O
        // servidor» — el aviso no atribuye la causa.
        mostrarSnack(context,
            'No se pudo actualizar: se mantiene la última '
            'lista cargada.',
            significado: SignificadoChip.alerta);
        return;
      }
      // J3/G1: sin conexión, la caché manda en SOLO LECTURA y la
      // vista se clava en «Todos». 1.42 (F16): los chips, la
      // búsqueda y el orden YA NO se ocultan en este modo —
      // corren sobre los datos guardados; lo que sigue
      // clavado es la FUENTE (solo la vista «Todos» se cachea).
      if (e is InvitadoError && e.codigo == 'RED') {
        final cache = await _svc.leerCacheInvitados();
        if (!mounted || gen != _cargaGen) return;
        if (cache != null && cache.lista.isNotEmpty) {
          setState(() {
            _lista = cache.lista;
            _conteos = cache.resumen;
            _offline = true;
            _cacheAt = cache.cachedAt;
            _filtro = 'todos';
            _filtroPintado = 'todos';
            _actualizando = false;
            if (!conservarSeleccion) _vaciarSeleccion();
            _cargando = false;
            _error = null;
          });
          // Jornada 2 · 1.35: la misma carga local de
          // visitas que en la pintura de primer frame —
          // el chip de candidato también vive en esta
          // vía de caché.
          _cargarVisitasLista(cache.lista);
          // 1.39 (Argón M6-03): y las conversiones
          // locales (ver _cargarLocalesCache).
          _cargarLocalesCache();
          return;
        }
      }
      setState(() {
        _errorFueRed = e is InvitadoError && e.codigo == 'RED';
        _error = e is InvitadoError
            ? e.mensaje
            : 'No se pudo cargar la lista de invitados.';
        _cargando = false;
        _actualizando = false;
      });
    }
  }

  /// 1.32 (H-B5-2): el cierre de conversiones en SEGUNDO
  /// PLANO (ver _cargar): la escritura de confirmación no
  /// lleva timeout a propósito y jamás espera en el camino de
  /// pintado. Si confirma alguna, la lista se recarga (sin
  /// re-verificar) para reflejar al convertido; la guarda de
  /// generación descarta el aterrizaje si la carga que lo
  /// lanzó ya fue superada.
  Future<void> _verificarConversionesEnFondo(int gen) =>
      verificarConversionesEnFondoCompartido(
        svc: _svc,
        sigueVigente: () => mounted && gen == _cargaGen,
        recargar: () => _cargar(verificar: false),
      );

  /// 1.29 (FB-05 · D-B1-05): el conteo de reportes Plus por
  /// atender, en SEGUNDO PLANO tras pintar la lista (antes
  /// _cargar lo esperaba y la pantalla quedaba en «cargando»
  /// con la lista ya disponible). La guarda de generación
  /// descarta el aterrizaje de una carga ya superada.
  /// 1.42 (F6/F7): la lectura trae la LISTA de pendientes:
  /// de ella salen el contador y los ids que marcan cada
  /// fila (F7). Si la lectura FALLA, ya no se esconde: el
  /// conteo queda en null y _conteoReportesFallo pinta el
  /// aviso «sin verificar» con su reintento (F6).
  Future<void> _actualizarConteoReportes(int gen) async {
    try {
      final fuenteLista = reportesPendientesParaTest;
      final fuenteConteo = conteoReportesPlusParaTest;
      if (fuenteLista != null) {
        final pendientes = await fuenteLista();
        if (!mounted || gen != _cargaGen) return;
        setState(() {
          _reportesPlusPendientes = pendientes.length;
          _idsConReportePendiente = {
            for (final r in pendientes) r.invitadoId,
          };
          _conteoReportesFallo = false;
        });
      } else if (fuenteConteo != null) {
        final n = await fuenteConteo();
        if (!mounted || gen != _cargaGen) return;
        setState(() {
          _reportesPlusPendientes = n;
          _conteoReportesFallo = false;
        });
      } else {
        final pendientes = await PlusReportesService().pendientes();
        if (!mounted || gen != _cargaGen) return;
        setState(() {
          _reportesPlusPendientes = pendientes.length;
          _idsConReportePendiente = {
            for (final r in pendientes) r.invitadoId,
          };
          _conteoReportesFallo = false;
        });
      }
    } catch (_) {
      if (!mounted || gen != _cargaGen) return;
      setState(() {
        _reportesPlusPendientes = null;
        _conteoReportesFallo = true;
        // 1.43 (YUNQUE 1.42 · B-07): las marcas de fila de la
        // lectura anterior se RETIRAN con el fallo — se
        // presentaban como vigentes en la misma pantalla
        // que declara la fuente «sin verificar» (chip F6).
        // Sin lectura buena no hay marca que afirmar.
        _idsConReportePendiente = {};
      });
    }
  }

  /// 1.42 (X8): abrir la bandeja y, AL VOLVER, recargar la
  /// lista: el contador de reportes y las insignias de fila
  /// llegan actualizados, sin refresco manual. Antes el push
  /// no se esperaba y la lista volvía con las cifras viejas.
  Future<void> _abrirBandejaReportes() async {
    await Navigator.of(context).push(
      RutaIron(builder: (_) => const ReportesPlusScreen()),
    );
    if (mounted) _cargar();
  }

  String? _badgeLocal(ConversionInvitado? c) {
    if (c == null) return null;
    switch (c.estado) {
      case EstadoConversion.preparada:
        // v1.12.0 (B5): wording del veredicto.
        return 'Conversión en curso';
      case EstadoConversion.opEncolada:
        // 1.31 (Yunque A): con un fallo de confirmación ya
        // registrado, la insignia dice el problema, no un
        // genérico «en curso».
        // 1.44 (V3 filas 28/29): sin «conversión» ni
        // «sincronizar»: la inscripción, en llano.
        return confirmacionConversionPendiente(c)
            ? 'Inscripción sin confirmar todavía'
            : 'Inscripción en curso';
      case EstadoConversion.confirmada:
        // 1.44 (V3 fila 27): no «convertido» — la
        // inscripción se PREPARÓ aquí; el alta la cierra
        // el flujo de inscripción.
        return 'Inscripción preparada en este teléfono';
      case EstadoConversion.opRechazada:
        // 1.44 (V3 fila 30): quién rechazó, dicho.
        return 'El servidor rechazó la inscripción';
      case EstadoConversion.cancelada:
        return null;
    }
  }

  // ─────────────────────────────────────────────────────────
  // 1.44 · Invitados V3: fila dual (filtros + orden) y hojas
  // ─────────────────────────────────────────────────────────

  /// Órdenes de la hoja «Ordenar la lista» (V3 §2.2/§3.3).
  /// «servidor» es el orden1 de la RPC (solicitudes primero,
  /// luego lo accionable): por eso se llama «Orden sugerido»
  /// y NO «Orden del servidor». Los demás son locales, sobre
  /// lo ya bajado.
  static const _ordenes = <({String id, String etiqueta, String corta})>[
    (id: 'servidor', etiqueta: 'Orden sugerido', corta: 'Sugerido'),
    (id: 'registro', etiqueta: 'Más nuevos primero', corta: 'Más nuevos'),
    (id: 'nombre', etiqueta: 'Nombre (A–Z)', corta: 'Nombre A–Z'),
    (id: 'caduca', etiqueta: 'Cuenta vence antes', corta: 'Vence cuenta'),
    (id: 'plus_vence', etiqueta: 'Plus vence antes', corta: 'Vence Plus'),
  ];

  String get _etiquetaOrdenCorta => _ordenes
      .firstWhere((o) => o.id == _orden, orElse: () => _ordenes.first)
      .corta;

  /// Conteo prometible de un filtro del SERVIDOR (regla
  /// A-02: el servidor manda; sin conteos, sin número).
  int? _conteoServidor(String id) {
    final c = _conteos;
    if (c == null) return null;
    return switch (id) {
      'todos' => c.total,
      'nuevos' => c.nuevos,
      'por_expirar' => c.porExpirar,
      'caducados' => c.caducados,
      'plus' => c.plus,
      'plus_por_vencer' => c.plusPorVencer,
      'convertidos' => c.convertidos,
      _ => null,
    };
  }

  /// Los conteos LOCALES solo se prometen con «Todos»
  /// activo y la carga completa (A-02): sobre una vista
  /// parcial serían un subconjunto disfrazado de total.
  bool get _conteosLocalesFiables =>
      _filtro == 'todos' &&
      !_hayMasInvitados &&
      _conteos != null &&
      // F2D-02 (073-20): también con las visitas cargadas.
      _visitasListaCargadas;

  int? _conteoFiltroActivo() {
    if (_filtroLocal == 'candidatos') {
      return _conteosLocalesFiables ? _conteoCandidatos : null;
    }
    if (_filtroLocal == 'con_reporte') {
      return _conteosLocalesFiables ? _conteoConReporte : null;
    }
    return _conteoServidor(_filtro);
  }

  String get _etiquetaFiltroActiva {
    // F2D-06 (073-08): UN nombre por filtro en botón, hoja
    // y línea de conteo — los de la hoja.
    if (_filtroLocal == 'candidatos') return 'Listos para inscribir';
    if (_filtroLocal == 'con_reporte') return 'Con pago por revisar';
    return _filtros
        .firstWhere((f) => f.id == _filtro, orElse: () => _filtros.first)
        .etiqueta;
  }

  /// 1.44 (V3 §3.4 · A-05): la línea de conteo con los dos
  /// denominadores SEPARADOS — el total del servidor para
  /// los filtros del servidor, y «los que ya bajaron» para
  /// la búsqueda y los filtros locales (que solo corren
  /// sobre lo cargado). Nunca «X de Y cargados» a secas.
  String _textoConteoLista(int visibles) {
    final q = _busqueda.trim();
    if (q.isNotEmpty) {
      return '$visibles de los ${_lista.length} invitados que ya '
          'bajaron coinciden con «$q»';
    }
    if (_filtroLocal != null) {
      final nombre = _filtroLocal == 'candidatos'
          ? 'Listos para inscribir'
          : 'Con pago por revisar';
      return '$visibles de los ${_lista.length} invitados que ya '
          'bajaron son «$nombre»';
    }
    final t = _totalFiltroActual;
    if (t != null) {
      return 'Ves $visibles de $t invitados en '
          '«$_etiquetaFiltroActiva»';
    }
    return 'Ves $visibles invitados';
  }

  /// Etiqueta del botón de filtros: «{etiqueta} ({n})» y,
  /// cuando el conteo no se puede prometer, SIN paréntesis
  /// (la rama nula de §2.1: nunca «(…)» ni «(0)» falso).
  String get _textoBotonFiltros {
    final n = _conteoFiltroActivo();
    return n == null
        ? _etiquetaFiltroActiva
        : '$_etiquetaFiltroActiva ($n)';
  }

  void _aplicarFiltroServidor(String id) {
    if (_offline && id != 'todos') {
      mostrarSnack(context,
          'Sin conexión: solo está guardada la lista '
          'completa; los filtros necesitan conexión.',
          significado: SignificadoChip.alerta);
      return;
    }
    // F2D-08 (073-16): si había búsqueda, limpiarla al
    // cambiar de filtro de servidor se AVISA — antes
    // desaparecía en silencio y la lista «cambiaba sola».
    final teniaBusqueda = _busqueda.trim().isNotEmpty;
    setState(() {
      _filtro = id;
      _filtroLocal = null;
      _vaciarSeleccion();
      // La búsqueda no sobrevive al cambio de filtro
      // (regla que ya tenía la fila de chips).
      _busqueda = '';
      _busquedaCtrl.clear();
    });
    if (teniaBusqueda) {
      mostrarSnack(context,
          'La búsqueda se limpió al cambiar de filtro.',
          significado: SignificadoChip.info);
    }
    if (!_offline) _cargar();
  }

  /// N-01 (desacople): activar un filtro LOCAL no pide la
  /// misma página otra vez: la lista vuelve a «Todos»
  /// (recarga SOLO si el servidor traía otro filtro, porque
  /// los conteos locales solo son honestos sobre la vista
  /// completa) y el filtro local corre sobre lo cargado.
  void _aplicarFiltroLocal(String? id) {
    final necesitaRecarga = id != null && _filtro != 'todos';
    setState(() {
      _filtroLocal = id;
      if (id != null) _filtro = 'todos';
      _vaciarSeleccion();
    });
    if (necesitaRecarga && !_offline) _cargar();
  }

  /// Fila de opción de las hojas de la V3, con la gramática
  /// de la hoja de la casa: punto a la izquierda, conteo
  /// dentro de la etiqueta y ✓ a la derecha si es la activa.
  Widget _filaOpcionHoja({
    required String etiqueta,
    required bool activa,
    int? conteo,
    required VoidCallback onTap,
  }) {
    return ListTile(
      // F2D-06 (073-14): diana de 48 dp declarada y UNA
      // sola señal de activa (el radio) — fuera el doble
      // radio+check redundante y el dense sin mínimo.
      minTileHeight: 48,
      leading: Icon(
        activa
            ? Icons.radio_button_checked
            : Icons.radio_button_unchecked,
        color: activa
            ? AppColores.naranja
            : AppColores.textoSecundario(context),
      ),
      title: Text(conteo == null ? etiqueta : '$etiqueta ($conteo)'),
      onTap: onTap,
    );
  }

  Widget _grupoHoja(String titulo) => Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.md, AppEspacio.lg, AppEspacio.xs),
        child: Text(
          titulo,
          style: AppTexto.secundario
              .copyWith(fontWeight: FontWeight.w700),
        ),
      );

  /// F2D-06 (073-07): una opción de servidor con conteo
  /// cero FIABLE no se pinta (como ya hacían las locales);
  /// la activa y «todos» siempre se pintan (salir de la
  /// vista debe seguir siendo posible).
  bool _opcionServidorVisible(String id, {required bool activa}) {
    if (activa || id == 'todos') return true;
    final c = _conteoServidor(id);
    return c == null || c > 0;
  }

  Future<void> _abrirHojaFiltros() async {
    // N-13: una opción local con conteo fiable en cero NO
    // se pinta (salvo la activa: salir de ella debe seguir
    // siendo posible).
    final verCandidatos = _filtroLocal == 'candidatos' ||
        !_conteosLocalesFiables ||
        _conteoCandidatos > 0;
    final verConReporte = _filtroLocal == 'con_reporte' ||
        !_conteosLocalesFiables ||
        _conteoConReporte > 0;
    await showHojaIron<void>(
      context,
      titulo: 'Filtrar invitados',
      icono: Icons.filter_alt_rounded,
      cuerpo: Builder(
        builder: (ctxHoja) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _grupoHoja('Estado'),
            for (final f in _filtros)
              if (f.id != 'plus' &&
                  f.id != 'plus_por_vencer' &&
                  _opcionServidorVisible(f.id,
                      activa: _filtroLocal == null && _filtro == f.id))
                _filaOpcionHoja(
                  etiqueta: f.etiqueta,
                  conteo: _conteoServidor(f.id),
                  activa: _filtroLocal == null && _filtro == f.id,
                  onTap: () {
                    Navigator.of(ctxHoja).pop();
                    _aplicarFiltroServidor(f.id);
                  },
                ),
            _grupoHoja('Tipo'),
            for (final f in _filtros)
              if ((f.id == 'plus' || f.id == 'plus_por_vencer') &&
                  _opcionServidorVisible(f.id,
                      activa: _filtroLocal == null && _filtro == f.id))
                _filaOpcionHoja(
                  etiqueta: f.etiqueta,
                  conteo: _conteoServidor(f.id),
                  activa: _filtroLocal == null && _filtro == f.id,
                  onTap: () {
                    Navigator.of(ctxHoja).pop();
                    _aplicarFiltroServidor(f.id);
                  },
                ),
            if (verCandidatos)
              _filaOpcionHoja(
                etiqueta: 'Listos para inscribir',
                conteo:
                    _conteosLocalesFiables ? _conteoCandidatos : null,
                activa: _filtroLocal == 'candidatos',
                onTap: () {
                  Navigator.of(ctxHoja).pop();
                  _aplicarFiltroLocal(
                      _filtroLocal == 'candidatos' ? null : 'candidatos');
                },
              ),
            if (verConReporte)
              _filaOpcionHoja(
                etiqueta: 'Con pago por revisar',
                conteo:
                    _conteosLocalesFiables ? _conteoConReporte : null,
                activa: _filtroLocal == 'con_reporte',
                onTap: () {
                  Navigator.of(ctxHoja).pop();
                  _aplicarFiltroLocal(
                      _filtroLocal == 'con_reporte' ? null : 'con_reporte');
                },
              ),
          ],
        ),
      ),
      // F2D-06 (073-22): fuera el pie «Ver todos los
      // invitados» — duplicaba la fila «Todos» del grupo
      // Estado con el mismo destino.
    );
  }

  Future<void> _abrirHojaOrden() async {
    await showHojaIron<void>(
      context,
      titulo: 'Ordenar la lista',
      icono: Icons.sort_rounded,
      cuerpo: Builder(
        builder: (ctxHoja) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final o in _ordenes)
              _filaOpcionHoja(
                etiqueta: o.etiqueta,
                activa: _orden == o.id,
                onTap: () {
                  Navigator.of(ctxHoja).pop();
                  setState(() => _orden = o.id);
                },
              ),
          ],
        ),
      ),
    );
  }

  /// 1.25 T87: conteos de visitas de la lista cargada
  /// (best-effort, en segundo plano): la insignia de
  /// candidato se ve SIN abrir cada invitado.
  Future<void> _cargarVisitasLista(
      List<InvitadoResumen> lista) async {
    try {
      final umbral = await umbralVisitasInvitado();
      // 1.49 (A9c-01): UNA consulta agrupada para toda la
      // lista (antes un await por invitado, y _cargarMas la
      // relanzaba sobre la lista fusionada entera tras cada
      // página: O(n²) con la autopaginación). El mapa
      // resultante es el mismo: solo entran los no
      // convertidos con conteo > 0.
      final conteos = await conteosVisitasInvitadosPorIds([
        for (final inv in lista)
          if (!inv.convertido) inv.id,
      ]);
      final mapa = <String, int>{};
      for (final inv in lista) {
        if (inv.convertido) continue;
        final n = conteos[inv.id] ?? 0;
        if (n > 0) mapa[inv.id] = n;
      }
      if (!mounted || !identical(_lista, lista)) return;
      setState(() {
        _visitasLista = mapa;
        _umbralLista = umbral;
        _visitasListaCargadas = true;
      });
    } catch (e) {
      // 1.50 (A9c-29 · ADJ-150-11 acotada): el fallback se
      // conserva (sin insignias), pero el fallo local ya no
      // se traga en silencio: queda en el registro.
      AppLog.error('invitados', 'visitas_lista_fallo', d: '$e');
    }
  }

  /// 1.39 (Argón M6-03): carga las conversiones locales
  /// del store en las rutas de CACHÉ de la lista. La ruta
  /// de éxito las leía (ConversionInvitadoStore().todas())
  /// y las de caché no: sin conexión, una conversión
  /// preparada en este teléfono no enseñaba su insignia
  /// ni su «reanudar» en la lista — el registro durable
  /// seguía existiendo, pero invisible, y una conversión
  /// nueva lo pisaba.
  Future<void> _cargarLocalesCache() async {
    try {
      final todas = await ConversionInvitadoStore().todas();
      if (!mounted) return;
      setState(() {
        _locales = {for (final c in todas) c.invitadoId: c};
      });
    } catch (e) {
      // 1.50 (A9c-29 · ADJ-150-11 acotada): fallback conservado
      // (sin insignias locales), fallo registrado.
      AppLog.error('invitados', 'locales_cache_fallo', d: '$e');
    }
  }

  /// 1.39 (Argón M6-08): el total del filtro activo según
  /// los conteos del servidor (el mismo mapa que rotula
  /// los chips). Null si aún no hay conteos: sin total
  /// conocido no se ofrece paginar a ciegas.
  // 1.49 (A9c-12): era el switch de _conteoServidor
  // copiado con _filtro fijo: es esa misma llamada.
  int? get _totalFiltroActual => _conteoServidor(_filtro);

  /// ¿Quedan páginas por cargar del filtro activo?
  /// 1.44 (V3 §3.2): con total conocido, manda el total;
  /// sin total, manda la última página: si vino completa
  /// (50), pueden quedar más — la paginación ya no muere
  /// cuando el servidor no manda el total.
  bool get _hayMasInvitados {
    if (_offline) return false;
    final t = _totalFiltroActual;
    if (t != null) return _lista.length < t;
    return _ultimaPaginaCompleta;
  }

  /// 1.39 (Argón M6-08): trae la siguiente página del
  /// filtro activo y la ANEXA (la búsqueda y el orden
  /// corren sobre lo cargado: cargar más es también la
  /// vía para encontrar a los de las páginas siguientes).
  Future<void> _cargarMas() async {
    if (_cargandoMas || !_hayMasInvitados) return;
    // 1.44 (V3 §3.2): guarda de generación — la página que
    // aterriza pertenece a la búsqueda/filtro que la pidió;
    // si el usuario cambió de filtro o de texto mientras
    // bajaba, se DESCARTA en vez de anexarse a otra vista.
    final gen = _cargaGen;
    final busquedaAlSalir = _busqueda;
    setState(() => _cargandoMas = true);
    try {
      final mas =
          await _svc.listar(filtro: _filtro, desde: _lista.length);
      if (!mounted) return;
      if (gen != _cargaGen || busquedaAlSalir != _busqueda) return;
      _ultimaPaginaCompleta = mas.length >= 50;
      if (mas.isNotEmpty) {
        // P-GES-48: fusión POR ID — la página nueva no
        // duplica filas que ya estaban pintadas.
        final nueva = fusionarPaginaInvitados(_lista, mas);
        setState(() => _lista = nueva);
        _cargarVisitasLista(nueva);
      }
    } catch (e) {
      // P-GES-48: ningún handler mudo — el fallo queda en
      // el registro además del aviso.
      AppLog.error('invitados', 'cargar_mas_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudieron cargar más invitados.',
            significado: SignificadoChip.error);
      }
      // 1.50 (A9c-21): tras un FALLO no se reprograma la
      // auto-búsqueda (antes el finally disparaba hasta 10
      // RPC fallidas y 10 snacks por término); el botón
      // manual «Seguir buscando» sigue disponible.
      if (mounted) setState(() => _cargandoMas = false);
      return;
    }
    if (mounted) setState(() => _cargandoMas = false);
    // La auto-carga de la búsqueda sigue sola mientras
    // puedan bajar más páginas (con su tope): solo tras éxito.
    _quizasAutoCargarParaBusqueda();
  }

  /// 1.44 (V3 §3.1): mientras haya texto de búsqueda y
  /// puedan bajar más páginas, la lista sigue trayendo
  /// páginas SOLA (retardo de 375 ms entre páginas, tope
  /// de 10 por búsqueda): buscar deja de ser sinónimo de
  /// «entre los primeros 50». El botón «Seguir buscando»
  /// de los estados intermedios cubre el resto.
  void _quizasAutoCargarParaBusqueda() {
    // 1.50 (A9c-17): no agendar timers desde una pantalla muerta.
    if (!mounted) return;
    _timerAutoBusqueda?.cancel();
    if (_busqueda.trim().isEmpty ||
        !_hayMasInvitados ||
        _cargandoMas ||
        _autoCargasBusqueda >= 10) {
      return;
    }
    _timerAutoBusqueda = Timer(const Duration(milliseconds: 375), () {
      if (!mounted) return;
      _autoCargasBusqueda++;
      _cargarMas();
    });
  }

  // ── 1.44 (Invitados V3 §4.2): acciones de la tarjeta ──

  /// WhatsApp solo si el número es alcanzable por wa.me
  /// (cubano de 8 o internacional completo, fase 1).
  bool _whatsDe(InvitadoResumen inv) =>
      normalizarTelefonoWaMe(inv.telefono).isNotEmpty;

  /// Llamar solo si el número se puede marcar.
  bool _llamarDe(InvitadoResumen inv) =>
      uriLlamadaInvitado(inv.telefono) != null;

  Future<void> _abrirDetalleInvitado(InvitadoResumen inv) async {
    await Navigator.of(context).push(RutaIron(
      builder: (_) => InvitadoDetalleScreen(invitadoId: inv.id),
    ));
    if (mounted) _cargar();
  }

  Future<void> _whatsappInvitado(InvitadoResumen inv) =>
      abrirWhatsappInvitadoCompartido(
        inv.telefono,
        tagLog: 'whatsapp_lista_fallo',
        alFallo: () {
          if (mounted) {
            mostrarSnack(context, 'No se pudo abrir WhatsApp.',
                significado: SignificadoChip.error);
          }
        },
      );

  Future<void> _llamarInvitado(InvitadoResumen inv) =>
      abrirLlamadaInvitadoCompartido(
        inv.telefono,
        tagLog: 'llamar_lista_fallo',
        alFallo: () {
          if (mounted) {
            mostrarSnack(context, 'No se pudo abrir el marcador.',
                significado: SignificadoChip.error);
          }
        },
      );

  /// LA acción principal de la tarjeta (una sola), con la
  /// prioridad y el rol de la tabla §4.2: dueño+reporte →
  /// «Revisar pago» lleno; conversión preparada → «Reanudar
  /// inscripción» lleno; candidato sin solicitud →
  /// «Convertir en cliente» lleno (convierte en un toque
  /// con el flujo de siempre); activo normal → «Ver ficha»
  /// discreto. Convertido o vencido: sin acción.
  ///
  /// F2D-03 (073-04): una etiqueta = un destino = un peso.
  /// Antes «Convertir en cliente» convertía en un toque
  /// para el candidato pero solo ABRÍA la ficha para la
  /// solicitud o el teléfono ya cliente, y «Convertir»
  /// discreto también abría la ficha: la misma palabra
  /// prometía dos cosas. Ahora «Convertir en cliente» es
  /// SOLO la conversión en un toque; lo que abre la ficha
  /// se llama como lo que hace («Revisar solicitud» /
  /// «Revisar en la ficha» / «Ver ficha»).
  Widget? _accionTarjeta(
    InvitadoResumen inv, {
    required bool esDueno,
    required bool reporte,
    required bool preparada,
    required bool candidato,
  }) {
    if (inv.convertido || inv.caducado) return null;
    if (esDueno && reporte) {
      return FilledButton.icon(
        icon: const Icon(Icons.star_rounded, size: 16),
        label: Text('Revisar pago',
            maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
        onPressed: () => _abrirDetalleInvitado(inv),
      );
    }
    if (preparada) {
      return FilledButton.icon(
        icon: const Icon(Icons.play_arrow_rounded, size: 16),
        label: Text('Reanudar inscripción',
            maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
        onPressed: () => _abrirDetalleInvitado(inv),
      );
    }
    if (inv.tieneSolicitudPendiente || candidato) {
      if (inv.telefonoYaCliente) {
        // F2D-03: abre la ficha (el número ya es de un
        // cliente: la conversión se resuelve ahí) — no se
        // viste de conversión en un toque.
        return OutlinedButton(
          onPressed: () => _abrirDetalleInvitado(inv),
          child: Text('Revisar en la ficha',
          maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
        );
      }
      if (candidato && !inv.tieneSolicitudPendiente) {
        // La ÚNICA «Convertir en cliente» de la tarjeta:
        // convierte en un toque, siempre lo mismo.
        // 1.50 (A9c-33): el vuelo se VE — mientras una
        // conversión corre, el botón se deshabilita y el de
        // la fila en curso muestra la rueda: un toque
        // ignorado en silencio era indistinguible de un
        // cuelgue.
        final convirtiendoEsta = _convirtiendoId == inv.id;
        return FilledButton(
          onPressed:
              _convirtiendoId == null ? () => _convertirDesdeLista(inv) : null,
          child: convirtiendoEsta
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('Convertir en cliente',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis),
        );
      }
      // Con solicitud pendiente, la acción abre la ficha
      // donde la solicitud se atiende: se llama así.
      return FilledButton.icon(
        icon: const Icon(Icons.assignment_rounded, size: 16),
        label: Text('Revisar solicitud',
            maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
        onPressed: () => _abrirDetalleInvitado(inv),
      );
    }
    return OutlinedButton(
      onPressed: () => _abrirDetalleInvitado(inv),
      child: Text('Ver ficha',
          maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
    );
  }

  // 1.28 (M4-B2): invitado cuya conversión arrancó desde
  // la lista (guarda de un solo vuelo: el toque en el chip
  // no apila dos preparaciones).
  String? _convirtiendoId;

  /// 1.28 (M4-B2): «convertir en un toque» desde la lista:
  /// el chip de candidato abre el MISMO flujo que el
  /// detalle (prepararConversion → Inscribir con los datos
  /// del invitado), sin pasar por la pantalla de detalle.
  /// Guardas en el mismo orden que _convertir del detalle
  /// y el caducado se extiende antes. Desde 1.35 (campo
  /// nº 14 de Clientes) sin conexión se convierte con el
  /// detalle en caché y preparación local.
  Future<void> _convertirDesdeLista(InvitadoResumen inv) async {
    // Lote 1.35 (SL-1 · A-17, BLOQUEANTE): la guarda se activa
    // en la PRIMERA línea, antes de cualquier await y del
    // diálogo. Antes solo se activaba tras el diálogo y la
    // lectura de caché de la rama offline: dos toques rápidos
    // pasaban la guarda (aún null), abrían dos flujos y nacían
    // dos conversiones del mismo invitado. La liberación va en
    // finally: ningún camino de salida la deja puesta.
    if (_convirtiendoId != null) return;
    setState(() => _convirtiendoId = inv.id);
    try {
      await _convertirDesdeListaFlujo(inv);
    } finally {
      if (mounted) setState(() => _convirtiendoId = null);
    }
  }

  Future<void> _convertirDesdeListaFlujo(InvitadoResumen inv) async {
    // 1.35 (campo nº 14 de Clientes): sin conexión también
    // se convierte, con el detalle guardado en caché (el
    // mismo flujo sin red del detalle). Sin caché no hay
    // datos del invitado en el teléfono y no se inventan.
    if (_offline) {
      final cache = await _svc.leerDetalleCache(inv.id);
      if (!mounted) return;
      if (cache == null) {
        mostrarSnack(
            context,
            'Sin conexión y sin datos guardados de este '
            'invitado: ábrelo una vez con conexión antes de '
            'convertirlo.',
            significado: SignificadoChip.alerta);
        return;
      }
      final det = cache.detalle;
      if (det.caducado) {
        mostrarSnack(
            context,
            'Este invitado está caducado: extiende su vida antes '
            'de convertirlo.',
            significado: SignificadoChip.alerta);
        return;
      }
      // 1.39 (Argón M6-03): si YA vive una conversión
      // local de este invitado, no se prepara otra:
      // prepararConversionLocal genera un UUID nuevo
      // siempre y el store sobrescribe la clave — la
      // conversión anterior se pisaba y la inscripción
      // podía duplicarse. Se reutiliza la viva: la lista
      // la refleja y el detalle ofrece reanudarla.
      final previa = await ConversionInvitadoStore().leer(det.id);
      if (!mounted) return;
      if (previa != null &&
          (previa.estado == EstadoConversion.preparada ||
              previa.estado == EstadoConversion.opEncolada)) {
        setState(() {
          _locales = {..._locales, det.id: previa};
        });
        mostrarSnack(
            context,
            'Ya hay una conversión de ${det.nombre} preparada '
            'en este teléfono: ábrela para reanudar la '
            'inscripción.',
            significado: SignificadoChip.alerta);
        return;
      }
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Convertir sin conexión',
        mensaje: 'Se convierte ahora en este teléfono y el '
            'acceso a su app se crea cuando haya conexión.',
        aceptar: 'Convertir',
        cancelar: 'Ahora no',
        icono: Icons.person_add_rounded,
      );
      if (ok != true || !mounted) return;
      // A-17: sin setState propio — la guarda ya la activó
      // _convertirDesdeLista al entrar y la libera su finally.
      final datos = await _svc.prepararConversionLocal(det);
      if (!mounted) return;
      await Navigator.of(context).push(RutaIron(
        builder: (_) => InscribirScreen(conversion: datos),
      ));
      await _cargar();
      return;
    }
    if (inv.caducado) {
      mostrarSnack(
          context,
          'Este invitado está caducado: extiende su vida antes '
          'de convertirlo.',
          significado: SignificadoChip.alerta);
      return;
    }
    // A-17: la guarda ya va activa desde _convertirDesdeLista.
    try {
      final detalle = await _svc.detalle(inv.id);
      if (!mounted) return;
      if (detalle.caducado) {
        mostrarSnack(
            context,
            'Este invitado está caducado: extiende su vida antes '
            'de convertirlo.',
            significado: SignificadoChip.alerta);
        return;
      }
      // 20×20 T4 · S04-60: la rama EN LÍNEA comprueba la
      // conversión local previa como la rama sin conexión
      // (M6-03 arriba): sin esta puerta, la preparación del
      // servidor podía nacer otra distinta para el mismo
      // invitado y pisar la viva de este teléfono.
      final previaEnLinea =
          await ConversionInvitadoStore().leer(detalle.id);
      if (!mounted) return;
      if (previaEnLinea != null &&
          (previaEnLinea.estado == EstadoConversion.preparada ||
              previaEnLinea.estado == EstadoConversion.opEncolada)) {
        setState(() {
          _locales = {..._locales, detalle.id: previaEnLinea};
        });
        mostrarSnack(
            context,
            'Ya hay una conversión de ${detalle.nombre} preparada '
            'en este teléfono: ábrela para reanudar la '
            'inscripción.',
            significado: SignificadoChip.alerta);
        return;
      }
      final datos = await _svc.prepararConversion(detalle);
      if (!mounted) return;
      await Navigator.of(context).push(RutaIron(
        builder: (_) => InscribirScreen(conversion: datos),
      ));
      await _cargar();
    } on InvitadoError catch (e) {
      if (mounted) {
        mostrarSnack(context, e.mensaje,
            significado: SignificadoChip.error);
      }
    } catch (_) {
      if (mounted) {
        mostrarSnack(
            context, 'No se pudo abrir la conversión. '
            'Revisa la conexión.',
            significado: SignificadoChip.error);
      }
    }
    // A-17: la guarda la libera el finally de
    // _convertirDesdeLista, único dueño del ciclo.
  }

  /// Barra inferior del modo selección: SOLO las tres acciones de
  /// lote del diseño (Plus = dueño; vida = staff). Jamás convertir,
  /// ajustar clave ni eliminar en masa.
  Widget _barraLote() {
    final esDueno = AuthService().isOwner;
    // 1.39 (campo, Jc 2026-11-22): la barra de lote deja de
    // ser una franja a todo ancho pegada al Dock (mismo
    // grafito que él, sombra negra al 8 % invisible sobre
    // pizarra, sin SafeArea) y pasa a ser una pieza flotante
    // de la casa, con la anatomía de las celdas del Dock
    // (icono sobre etiqueta, etiqueta que se encoge con
    // FittedBox): la fila anterior de TextButton.icon
    // DESBORDABA a 360 dp con las tres acciones del dueño
    // (medido: su Row pedía ~390 dp reales). Mismas
    // acciones, mismos iconos, mismos destinos.
    final colorAccion = Theme.of(context).colorScheme.primary;
    // 1.39 (Argón M6-08): con un lote en curso, las celdas
    // quedan deshabilitadas (onTap null): la barra no
    // puede apilar otra confirmación sobre la RPC en
    // vuelo del ejecutor compartido.
    Widget celda(IconData icono, String etiqueta, VoidCallback? alTocar) {
      return Expanded(
        child: Semantics(
          button: true,
          label: etiqueta,
          child: InkWell(
            onTap: alTocar,
            borderRadius: BorderRadius.circular(AppRadio.lg),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: AppEspacio.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icono, size: 20, color: colorAccion),
                  const SizedBox(height: AppEspacio.xs),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      etiqueta,
                      style: AppTexto.etiqueta.copyWith(
                          color: colorAccion,
                          fontWeight: FontWeight.w600),
                      maxLines: 1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
            AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(AppRadio.lg),
            border: Border.all(color: AppColores.bordeTarjeta(context)),
            boxShadow: AppElevacion.sombra(context, 2),
          ),
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
          child: Row(
            children: [
              if (esDueno)
                celda(
                    Icons.star_rounded,
                    'Dar Plus',
                    _ejecutandoLote
                        ? null
                        : () => _confirmarLote('plus_cortesia')),
              if (esDueno)
                celda(
                    Icons.star_border_rounded,
                    'Quitar Plus',
                    _ejecutandoLote
                        ? null
                        : () => _confirmarLote('plus_quitar')),
              celda(
                  Icons.event_available_rounded,
                  // 1.44 (V3 §5.3): en la barra, la forma
                  // corta «Dar más días» (el diálogo y la
                  // ficha conservan «Dar más días de
                  // cuenta»). Es la única celda del
                  // entrenador: su barra ES su rol.
                  'Dar más días',
                  _ejecutandoLote
                      ? null
                      : () => _confirmarLote('vida_extender')),
            ],
          ),
        ),
      ),
    );
  }

  /// 1.39 (Argón M6-08): puerta del lote — una ejecución
  /// a la vez. Mientras la RPC del ejecutor compartido
  /// sigue en vuelo, la barra quedaba disponible y una
  /// segunda confirmación pisaba la huella/op_id de la
  /// primera (el ejecutor ahora también se niega, en
  /// [AccionLoteInvitados.ejecutar]).
  Future<void> _confirmarLote(String accion) async {
    // 1.43 (YUNQUE 1.42 · F-01): re-chequeo de rol DENTRO del
    // manejador, como en _eliminar/_ajustarClave: las acciones
    // Plus (plus_cortesia / plus_quitar) son solo del dueño
    // aunque un llamador futuro monte la celda para staff.
    // vida_extender NO entra: es de staff por diseño (su
    // celda se construye para todos y la RPC la declara de
    // staff) — una guarda ciega la rompería para entrenadores.
    if (accion != 'vida_extender' && !AuthService().isOwner) return;
    if (_ejecutandoLote || _loteInvitados.enVuelo) return;
    setState(() => _ejecutandoLote = true);
    try {
      await _confirmarLoteReal(accion);
    } finally {
      if (mounted) setState(() => _ejecutandoLote = false);
    }
  }

  /// Hoja de confirmación del lote con auto-exclusión EXPLICADA
  /// (diseño §4): los no aplicables se listan con nombre y motivo
  /// y NO bloquean al resto.
  Future<void> _confirmarLoteReal(String accion) async {
    final seleccionados = [
      for (final inv in _lista)
        if (_seleccion.contains(inv.id)) inv,
    ];
    if (seleccionados.isEmpty) return;
    // 1.22 IG-01: el lote ve también las conversiones locales.
    final parte =
        partirLote(seleccionados, accion, locales: _locales);
    final aplicables = parte.aplicables;
    final excluidos = parte.excluidos;
    // 136-700: con 0 destinatarios aplicables el diálogo
    // de lote NO se abre (antes se abría vacío y el
    // descarte era silencioso).
    if (aplicables.isEmpty) {
      mostrarSnack(context,
          'Ninguno de los seleccionados admite esta acción.',
          significado: SignificadoChip.alerta);
      return;
    }
    final params = await showDialog<({int dias, String motivo})>(
      context: context,
      builder: (_) => _DialogoLote(
        accion: accion,
        aplicables: aplicables,
        excluidos: excluidos,
      ),
    );
    if (params == null || !mounted || aplicables.isEmpty) return;
    await _ejecutarLote(
      ids: [for (final i in aplicables) i.id],
      accion: accion,
      dias: params.dias,
      motivo: params.motivo,
      nombres: {for (final i in _lista) i.id: i.nombre},
    );
  }

  Future<void> _ejecutarLote({
    required List<String> ids,
    required String accion,
    required int dias,
    required String motivo,
    required Map<String, String> nombres,
  }) async {
    ResultadoLote? res;
    String? error;
    try {
      res = await _loteInvitados.ejecutar(
        _svc,
        ids: ids,
        accion: accion,
        dias: accion == 'plus_quitar' ? null : dias,
        motivo: motivo.isEmpty ? null : motivo,
      );
    } catch (e) {
      error = e is InvitadoError
          ? e.mensaje
          : 'No se pudo aplicar el lote.';
    }
    if (!mounted) return;
    if (error != null || res == null) {
      mostrarSnack(context, error ?? 'Sin respuesta.', significado: SignificadoChip.error);
      return;
    }
    // v1.12.0 (E4): el resumen se persiste en SQLite ANTES de
    // pintarlo, para que sobreviva a muerte del proceso.
    final resumenPersistido =
        await persistirResultadoLoteCompartido(
      loteId: _loteInvitados.opIdActual,
      accion: accion,
      res: res,
    );
    // 1.50 (A9c-17): re-chequeo tras el await, antes del setState.
    if (!mounted) return;
    // Los fallidos quedan seleccionados para reintento (con op_id
    // NUEVO, G4.3: la respuesta ya consumió la intención).
    final fallidos = {
      for (final it in res.items)
        if (!it.ok && it.codigo == 'error') it.id,
    };
    setState(() {
      _seleccion
        ..clear()
        ..addAll(fallidos);
    });
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _DialogoResultadoLote(res: res!, nombres: nombres),
    );
    // 1.50 A9c-30: el resumen se mostró igual; si la copia
    // local no se guardó, se dice — no se afirma una
    // durabilidad que no hubo.
    if (!resumenPersistido && mounted) {
      mostrarSnack(context,
          'El lote se aplicó, pero no se pudo guardar la '
          'copia local del resumen en este teléfono.',
          significado: SignificadoChip.alerta);
    }
    // 1.50 (A9c-22): la recarga inmediata conserva los fallidos.
    if (mounted) _cargar(conservarSeleccion: true);
  }

  /// v1.12.0 (F1): limpiar caducados en un toque. NO es un lote:
  /// una sola RPC del dueño (`invitados_purgar_vencidos`, contrato
  /// servidor 59f2ffd) que purga las cuentas vencidas; las ya
  /// convertidas se conservan 90 días desde la conversión. La
  /// confirmación previa explica el alcance con el conteo.
  /// F2D-08 (073-18): la purga espera la lectura fresca
  /// del total antes del diálogo — ese espera se refleja
  /// en su disparador.
  bool _purgando = false;

  Future<void> _limpiarCaducados() async {
    // 1.50 (A9c-28): la purga es irreversible: re-chequeo de rol
    // DENTRO del manejador, como sus hermanas (:1637, :6004) — el
    // gating de UI no basta si la sesión cambió con la pantalla viva.
    if (!AuthService().isOwner) return;
    if (_purgando) return;
    setState(() => _purgando = true);
    try {
      await _limpiarCaducadosInterno();
    } finally {
      if (mounted) setState(() => _purgando = false);
    }
  }

  Future<void> _limpiarCaducadosInterno() async {
    // Lote 1.35 (SL-1 · A-18): la RPC purga TODOS los vencidos
    // del servidor, no la página visible (≤50): confirmar con
    // el conteo de la vista era confirmar 3 y purgar 7. El
    // diálogo pide el TOTAL fresco al servidor (resumen) y lo
    // muestra antes de confirmar; si la lectura falla, manda
    // el último conteo conocido de cabecera. Sin total fiable
    // NO se purga: confirmar un número menor que el real es
    // el defecto, no un detalle de forma.
    // P-GES-05 (1.48): SOLO manda el total FRESCO verificado
    // en este momento. Si el resumen fresco falla o viene
    // sin total, la purga se BLOQUEA: antes caía al conteo
    // anterior de cabecera (_conteos) y se confirmaba una
    // cifra que ya no era la del servidor.
    int? total;
    try {
      final fresco = await _svc.resumen();
      total = fresco?.caducados;
    } catch (_) {
      total = null;
    }
    if (!mounted) return;
    if (total == null) {
      mostrarSnack(
          context,
          'No se pudo confirmar cuántos caducados hay en el '
          'servidor: la limpieza purga TODOS, no solo los que '
          'ves. Revisa la conexión e inténtalo de nuevo.',
          significado: SignificadoChip.error);
      return;
    }
    final n = total;
    final conBusqueda = _busqueda.isNotEmpty;
    // F2D-04 (073-05): la confirmación de la purga usa el
    // sistema de peligro de la casa (DialogoApp.confirmar
    // con peligro) y el botón nombra la consecuencia con
    // su cifra — fuera el AlertDialog a mano con un
    // FilledButton neutro.
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Limpiar cuentas vencidas',
      mensaje: 'Se eliminarán las $n cuentas vencidas que hay en '
          'el servidor — también las que no ves en esta lista '
          '(aquí se ven ${_listaVisible.length}).'
          '${conBusqueda ? '\n\nOjo: tienes una búsqueda activa, '
              'pero la purga es global: no se limita a lo que '
              'ves.' : ''}\n\nLas ya convertidas en clientes '
          'se conservan 90 días desde su conversión y no se tocan '
          'aquí. Esta acción no se puede deshacer.',
      aceptar: 'Limpiar las $n cuentas',
      icono: Icons.delete_sweep_rounded,
      peligro: true,
    );
    if (ok != true || !mounted) return;
    try {
      final res = await _svc.purgarVencidos();
      if (!mounted) return;
      // Yunque R3-M6-7c: ok:false (p. ej. respuesta malformada
      // del servidor) no es «limpieza completada con 0»: es
      // fallo y se dice como tal, sin diálogo de éxito.
      // 1.39 (Argón M6, nota menor): con el motivo que el
      // servicio pobló (motivoUltimoPurgar), si lo hay.
      if (!res.ok) {
        mostrarSnack(context,
            _svc.motivoUltimoPurgar ??
                'No se pudo confirmar la limpieza. Revisa la '
                    'conexión e inténtalo de nuevo.',
            significado: SignificadoChip.error);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Limpieza completada'),
          content: Text(
            res.purgados > 0
                ? 'Se eliminaron ${res.purgados} cuentas '
                    'vencidas.'
                : 'No quedaba ninguna cuenta vencida por eliminar.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      mostrarSnack(context, e is InvitadoError
              ? e.mensaje
              : 'No se pudo limpiar los caducados.', significado: SignificadoChip.error);
      return;
    }
    if (mounted) _cargar();
  }

  /// Acciones de la cabecera (información pública y actualizar):
  /// en la AppBar en modo pantalla y en una fila propia en modo
  /// embebido, para no perder ninguna función al integrar la
  /// bandeja como pestaña de «Usuarios» (v1.6.0).
  List<Widget> _acciones(bool esAdmin) {
    return [
      if (esAdmin)
        IconButton(
          tooltip: 'Lo que ve el público de la app',
          icon: const Icon(Icons.public_rounded),
          onPressed: () => Navigator.of(context).push(
            RutaIron(builder: (_) => const InfoPublicaScreen()),
          ),
        ),
      IconButton(
        tooltip: 'Actualizar',
        icon: const Icon(Icons.refresh_rounded),
        // F2D-09: en estado de error, el único reintento
        // visible es el botón central del estado — el icono
        // de actualizar no lo duplica.
        onPressed: (_cargando || _error != null) ? null : _cargar,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final esAdmin = AuthService().isAdmin;
    final cuerpo = Column(
      children: [
        // 1.35 (campo nº 13): embebida en el pilar, sin
        // banda — el estado de sync lo dice una sola vez
        // la píldora de la cabecera de la app.
        // F2D-01: sync/conexión se dice UNA vez — con la
        // banda offline visible, el SyncBanner se retira
        // (antes se apilaban dos bandas del mismo hecho).
        if (!widget.embebido && !_offline)
          const SyncBanner(compact: true),
        if (_offline)
          Container(
            width: double.infinity,
            color: AppColores.alerta.withValues(alpha: 0.15),
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
            child: Text(
              // F2D-01 (073-19): fuera la contradicción
              // «solo consulta (puedes inscribirlo)» — la
              // banda dice qué sí y qué no se puede.
              textoBandaOfflineInvitados(_cacheAt),
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alertaOscuro,
                  fontWeight: FontWeight.w600),
            ),
          ),
        // F2D-02 (073-03): con la copia guardada pintada y
        // la lectura fresca en curso, el estado visible es
        // «actualizando» — la sustitución no llega en
        // silencio.
        if (_actualizando)
          const Padding(
            padding: EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColores.naranja),
                ),
                SizedBox(width: AppEspacio.sm),
                Text('Actualizando con el servidor…',
                    style: AppTexto.secundario),
              ],
            ),
          ),
        if (_modoSeleccion && !_offline)
          Container(
            width: double.infinity,
            color: AppColores.naranja.withValues(alpha: 0.12),
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.lg, vertical: AppEspacio.xs),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        // 1.44 (V3 §5.2): la banda dice cuántos
                        // van elegidos con su plural real, y con
                        // cero lo dice también (el modo existe
                        // aunque aún no haya elegidos).
                        _seleccion.isEmpty
                            ? 'Ningún invitado elegido todavía'
                            : _seleccion.length == 1
                                ? '1 invitado elegido'
                                : '${_seleccion.length} invitados '
                                    'elegidos',
                        style: AppTexto.secundario
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                      // F2D-08 (073-15): entrar en selección
                      // ya no hace desaparecer el contexto —
                      // el filtro y la búsqueda vigentes se
                      // siguen viendo en la banda.
                      Text(
                        'En «$_etiquetaFiltroActiva»'
                        '${_busqueda.trim().isNotEmpty ? ' · búsqueda: «${_busqueda.trim()}»' : ''}',
                        style: AppTexto.metadato,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                // 1.39 (campo): el botón va en Flexible con
                // elipsis — la fila desbordaba a 360 dp (el
                // contador es Expanded pero el botón pedía
                // su ancho intrínseco siempre).
                Flexible(
                  child: TextButton(
                    // 20×20 T2 · S04-66: «Elegir visibles»
                    // filtra primero los NO elegidos: el
                    // take(hueco) contaba ya elegidos y el
                    // botón parecía activo sin añadir nada
                    // (o añadía menos del hueco real). Y
                    // sin nada nuevo que elegir, el botón
                    // se apaga.
                    onPressed: _listaVisible.any(
                            (i) => !_seleccion.contains(i.id))
                        ? () => setState(() {
                              // 136-700: el tope de 50 cuenta la
                              // selección PREVIA (antes: 30 previos +
                              // 50 cargados = 80).
                              final hueco = 50 - _seleccion.length;
                              if (hueco > 0) {
                                _seleccion.addAll([
                                  for (final i in _listaVisible
                                      .where((i) =>
                                          !_seleccion.contains(i.id))
                                      .take(hueco))
                                    i.id,
                                ]);
                              }
                            })
                        : null,
                    child: const Text(
                      // 1.44 (V3 §5.2): «Elegir visibles» —
                      // elige los que se VEN (con el filtro y
                      // la búsqueda puestos), no «los
                      // cargados», que era jerga de paginación.
                      'Elegir visibles',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Salir de la selección',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _limpiarSeleccion,
                ),
              ],
            ),
          ),
        // 1.44 (Invitados V3 §1): la cabecera en su orden —
        // línea de contexto, buscador, fila dual, Reportes,
        // línea de ayuda y franja de limpieza. En modo
        // selección, la banda de selección sustituye a TODA
        // esta zona (§5.1).
        if (!_modoSeleccion) ...[
          // 1 · Línea de contexto: qué es esta bandeja y qué
          // se hace aquí (sustituye a «Registros desde la app
          // de clientes», que nombraba el origen y no la
          // acción). En modo embebido conserva las acciones.
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Personas registradas en la app del gym. '
                    'Aquí las contactas o las inscribes como '
                    'clientes.',
                    style: AppTexto.secundario,
                    // F2D-02 (073-11): contexto plegable —
                    // la cabecera fija no come lista para
                    // siempre.
                    maxLines: _contextoExpandido ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: _contextoExpandido
                      ? 'Plegar el contexto'
                      : 'Ver el contexto',
                  icon: Icon(_contextoExpandido
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded),
                  onPressed: () => setState(
                      () => _contextoExpandido = !_contextoExpandido),
                ),
                if (widget.embebido) ..._acciones(esAdmin),
              ],
            ),
          ),
          // 2 · Buscador a todo ancho (la fila partida con el
          // selector de orden desaparece: el orden vive en su
          // botón de la fila dual).
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
            child: TextField(
              controller: _busquedaCtrl,
              // F2D-02 (073-02): durante la carga inicial o
              // el error, la cabecera no finge estar activa.
              enabled: !((_cargando && _lista.isEmpty) ||
                  _error != null),
              decoration: InputDecoration(
                // F2D-02 (073-12): rótulo persistente — al
                // escribir, el hint desaparece y el campo
                // quedaba sin nombre.
                labelText: 'Buscar invitado',
                hintText: _offline
                    ? 'Buscar en la copia guardada '
                        '(nombre o teléfono)'
                    : 'Buscar por nombre o teléfono',
                prefixIcon:
                    const Icon(Icons.search_rounded, size: 20),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: _busqueda.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded,
                            size: 18),
                        tooltip: 'Limpiar búsqueda',
                        onPressed: () => setState(() {
                          _busqueda = '';
                          _busquedaCtrl.clear();
                          _vaciarSeleccion();
                        }),
                      ),
              ),
              onChanged: (v) {
                setState(() {
                  _busqueda = v;
                  _vaciarSeleccion();
                });
                // Nueva búsqueda: el contador de páginas
                // automáticas vuelve a cero y la auto-carga
                // se programa (§3.1).
                _autoCargasBusqueda = 0;
                _quizasAutoCargarParaBusqueda();
              },
            ),
          ),
          // 3 · Fila dual: filtros (~60 %) y orden (~40 %),
          // cada uno abre su hoja. Sustituye a la fila de
          // chips deslizante (7 del servidor + 2 locales: el
          // último nunca se descubría sin deslizar).
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      // F2D-06 (073-13): diana de 48 dp en
                      // los botones duales de la cabecera.
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6),
                    ),
                    icon: const Icon(Icons.filter_alt_rounded,
                        size: 18),
                    label: Text(
                      _textoBotonFiltros,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // F2D-02 (073-02): cabecera inerte
                    // durante carga inicial/error.
                    onPressed: ((_cargando && _lista.isEmpty) ||
                            _error != null)
                        ? null
                        : _abrirHojaFiltros,
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  flex: 2,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6),
                    ),
                    icon: const Icon(Icons.sort_rounded,
                        size: 18),
                    label: Text(
                      _etiquetaOrdenCorta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: ((_cargando && _lista.isEmpty) ||
                            _error != null)
                        ? null
                        : _abrirHojaOrden,
                  ),
                ),
              ],
            ),
          ),
          // Nota del orden local (§3.3): un orden que no es
          // el sugerido solo ordena lo ya bajado, y lo dice.
          if (_orden != 'servidor' && _hayMasInvitados)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Ordenando los ${_lista.length} que ya '
                  'bajaron; pueden bajar más.',
                  style: AppTexto.secundario,
                ),
              ),
            ),
          // 4 · Reportes Plus, pegada a la fila dual (su
          // urgencia manda): solo con algo que atender, o
          // con el fallo de la consulta, que no se esconde
          // (la ventana de 24 h puede estar corriendo).
          // F2D-05 (073-06): fuera el ActionChip pequeño —
          // la señal urgente va en una pastilla de 48 dp
          // garantizados, con la estrella en el dorado
          // resuelto de la casa (doradoPlusDe) y peso de
          // aviso; el hueco se anima con AnimatedSize para
          // que su aparición no desplace la lista de golpe.
          AnimatedSize(
            duration: AppMovimiento.media,
            alignment: Alignment.topCenter,
            child: ((_reportesPlusPendientes ?? 0) > 0)
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Material(
                        color: AppColores.alerta.withValues(alpha: 0.12),
                        borderRadius:
                            BorderRadius.circular(AppRadio.md),
                        child: InkWell(
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                          onTap: _abrirBandejaReportes,
                          child: ConstrainedBox(
                            constraints:
                                const BoxConstraints(minHeight: 48),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: AppEspacio.md,
                                  vertical: AppEspacio.sm),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.star_rounded,
                                      size: 20,
                                      color: AppColores.doradoPlusDe(
                                          context)),
                                  const SizedBox(width: AppEspacio.sm),
                                  Text(
                                      'Reportes Plus por atender '
                                      '($_reportesPlusPendientes)',
                                      style: AppTexto.subtitulo),
                                  const SizedBox(width: AppEspacio.xs),
                                  const Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : (_conteoReportesFallo && !_offline)
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                            AppEspacio.sm, AppEspacio.lg, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Material(
                            color:
                                AppColores.alerta.withValues(alpha: 0.12),
                            borderRadius:
                                BorderRadius.circular(AppRadio.md),
                            child: InkWell(
                              borderRadius:
                                  BorderRadius.circular(AppRadio.md),
                              onTap: () => _actualizarConteoReportes(
                                  _cargaGen),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                    minHeight: 48),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: AppEspacio.md,
                                      vertical: AppEspacio.sm),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                          Icons.warning_amber_rounded,
                                          size: 20,
                                          color: AppColores.alerta),
                                      SizedBox(width: AppEspacio.sm),
                                      Text(
                                          'Reportes Plus: sin verificar '
                                          '· Reintentar',
                                          style: AppTexto.subtitulo),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
          ),
          // 5 · Línea de ayuda con la puerta VISIBLE a la
          // selección: «Seleccionar» es un botón de texto, no
          // una palabra dentro de una frase (antes la única
          // puerta era la pulsación larga, indescubrible).
          // Sin conexión no se ofrece: el lote no puede
          // salir.
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Toca una tarjeta para ver su ficha.',
                    style: AppTexto.secundario,
                  ),
                ),
                if (!_offline && _lista.isNotEmpty)
                  TextButton(
                    onPressed: () =>
                        setState(() => _seleccionActiva = true),
                    child: const Text('Seleccionar'),
                  ),
              ],
            ),
          ),
          // 6 · Franja condicional de limpieza: solo dueño,
          // solo en «Vencidos», solo con algo visible. En
          // modo selección va colapsada con el resto de la
          // cabecera.
          if (!_offline &&
              AuthService().isOwner &&
              _filtro == 'caducados' &&
              _listaVisible.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  // F2D-04 (073-05): la purga global e
                  // irreversible no se viste de botón neutro
                  // de filtro — lleva la señal de peligro a
                  // plena intensidad desde la puerta.
                  icon: const Icon(
                      Icons.delete_sweep_rounded,
                      size: 18,
                      color: AppColores.error),
                  // SIN número: la purga es GLOBAL en el
                  // servidor y el conteo visible (filtrado)
                  // mentiría el alcance real.
                  // F2D-08 (073-18): mientras consulta el
                  // total fresco, el botón lo dice y se
                  // deshabilita.
                  label: Text(
                      _purgando
                          ? 'Consultando el total…'
                          : 'Limpiar cuentas vencidas',
                      style: const TextStyle(color: AppColores.error)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColores.error),
                  ),
                  onPressed: _purgando ? null : _limpiarCaducados,
                ),
              ),
            ),
        ],
        // DES-FL-05: las franjas propias del enlace a
        // Reportes Plus y de «Limpiar caducados» se
        // retiraron de aquí — viven junto a los filtros y en
        // la cabecera de la vista de caducados (arriba).
        // v1.12.0 (G3): entrada suave transversal.
        // 1.36 H-B3 (136-706): los estados (carga/error/vacío/
        // lista) cruzan con AnimatedSwitcher en vez de
        // sustituirse en seco, y la barra de lote entra/sale
        // con AnimatedSize (sin salto vertical).
        Expanded(
          child: AnimatedSwitcher(
            duration: AppMovimiento.media,
            child: KeyedSubtree(
              key: ValueKey(_cargando &&
                      (_lista.isEmpty || _filtroPintado != _filtro)
                  ? 'cargando'
                  : _error != null
                      ? 'error'
                      : _listaVisible.isEmpty
                          ? 'vacio'
                          : 'lista'),
              child: FadeEntrada(child: _cuerpo()),
            ),
          ),
        ),
        AnimatedSize(
          duration: AppMovimiento.media,
          alignment: Alignment.topCenter,
          // 1.44 (V3 §5.3): la barra de lote solo existe
          // con 1+ elegidos; con cero, la banda basta (una
          // barra con todo atenuado era ruido).
          child: (_modoSeleccion && !_offline && _seleccion.isNotEmpty)
              ? _barraLote()
              : const SizedBox.shrink(),
        ),
      ],
    );
    if (widget.embebido) return cuerpo;
    return Scaffold(
      appBar: appBarIron(
        'Invitados',
        acciones: _acciones(esAdmin),
      ),
      body: cuerpo,
    );
  }

  Widget _cuerpo() {
    // 1.49 (A9c-06): el rol se lee UNA vez por cuerpo, no
    // por fila visible del itemBuilder.
    final esDuenoFila = AuthService().isOwner;
    // F2D-02 (073-02): al cambiar de filtro, las filas del
    // filtro anterior no se enseñan como si fueran del
    // nuevo ni aparece un falso vacío: esqueleto mientras
    // carga la vista pedida. Con el MISMO filtro, el
    // refresco conserva la lista pintada.
    if (_cargando && (_lista.isEmpty || _filtroPintado != _filtro)) {
      // 1.36 H-B3 (136-706): la carga inicial pinta el
      // esqueleto de tarjetas de la casa, no un spinner
      // aislado. Con lista ya pintada, el refresco la
      // conserva (no vuelve al esqueleto).
      return const Padding(
        padding: EdgeInsets.all(AppEspacio.lg),
        child: SkeletonLista(items: 4),
      );
    }
    if (_error != null) {
      // 1.44 (V3 §6.2): el error vacío NO le echa la culpa
      // a la conexión cuando el servidor SÍ respondió: red
      // y servidor se pintan distinto, con su frase.
      final fueRed = _errorFueRed;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                  fueRed
                      ? Icons.cloud_off_rounded
                      : Icons.error_outline_rounded,
                  size: 40,
                  // F2D-09: red y servidor no comparten
                  // tampoco el color de la señal.
                  color: fueRed
                      ? AppColores.alerta
                      : AppColores.error),
              const SizedBox(height: AppEspacio.md),
              Text(
                  // F2D-09 (073-21): el error que no es de
                  // red enseña SU mensaje útil — antes se
                  // descartaba por el genérico «El servidor
                  // devolvió un error.».
                  _error!,
                  textAlign: TextAlign.center),
              const SizedBox(height: AppEspacio.sm),
              Text(
                fueRed
                    ? 'Sin conexión y sin copia guardada: la '
                        'bandeja necesita conexión para cargar.'
                    : 'Reintenta; si sigue, avisa al soporte.',
                textAlign: TextAlign.center,
                style: AppTexto.secundario,
              ),
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                  texto: 'Reintentar',
                  icono: Icons.refresh_rounded,
                  onPressed: _cargar),
            ],
          ),
        ),
      );
    }
    if (_listaVisible.isEmpty) {
      // 1.28 (M4-C4): el vacío pasa del texto plano al
      // patrón EstadoVacio de la casa (icono, título,
      // subtítulo y, si la vista es un filtro, la acción
      // que lo deshace).
      // 1.36 H-B3 (136-705): con búsqueda activa, el vacío
      // ofrece LIMPIARLA (antes ni «Ver todos» la limpiaba y
      // la vista parecía vacía sin salida).
      // 1.42 (D9 · ND3): los TRES vacíos se pintan distintos —
      // sin invitados (qué es un invitado, en una frase),
      // búsqueda sin resultados («Sin resultados para "X"»)
      // y filtro en cero — en vez de un único texto genérico.
      final conBusqueda = _busqueda.trim().isNotEmpty;
      if (conBusqueda) {
        // 1.44 (V3 §6.3/§3.1): con páginas por bajar, el
        // vacío de búsqueda es un estado INTERMEDIO, no el
        // definitivo: ofrece seguir buscando (la auto-carga
        // corre sola hasta su tope; el botón cubre el
        // resto). Sin conexión, el vacío es sobre la copia.
        if (_hayMasInvitados) {
          return EstadoVacio(
            ilustracion: 'assets/vacio_recepcion.webp',
            icono: Icons.search_rounded,
            titulo: 'Sin resultados para "${_busqueda.trim()}"',
            subtitulo: 'Todavía pueden bajar más invitados: '
                'la búsqueda sigue sobre lo que va bajando.',
            textoAccion: 'Seguir buscando',
            onAccion: _cargarMas,
          );
        }
        return EstadoVacio(
          ilustracion: 'assets/vacio_recepcion.webp',
          icono: Icons.search_off_rounded,
          titulo: 'Sin resultados para "${_busqueda.trim()}"',
          subtitulo: _offline
              ? 'En la copia guardada no aparece nadie con '
                  'ese nombre o teléfono.'
              : 'Nada coincide con esa búsqueda en los '
                  'invitados cargados.',
          textoAccion: 'Limpiar búsqueda',
          onAccion: () => setState(() {
            _busqueda = '';
            _busquedaCtrl.clear();
            _vaciarSeleccion();
          }),
        );
      }
      if (_filtroLocal != null || _filtro != 'todos') {
        // 1.44 (V3 §6.3): el vacío de un filtro LOCAL con
        // páginas por bajar también es intermedio (un
        // candidato puede estar en la página siguiente).
        if (_filtroLocal != null && _hayMasInvitados) {
          return EstadoVacio(
            ilustracion: 'assets/vacio_recepcion.webp',
            icono: Icons.filter_alt_rounded,
            titulo: 'Sin invitados en este filtro',
            subtitulo: 'Entre los que ya bajaron no hay '
                'ninguno así; todavía pueden bajar más.',
            textoAccion: 'Seguir buscando',
            onAccion: _cargarMas,
          );
        }
        return EstadoVacio(
          ilustracion: 'assets/vacio_recepcion.webp',
          icono: Icons.filter_alt_off_rounded,
          // 1.44 (V3 §6.3 · N-14): el vacío definitivo
          // nombra el filtro puesto.
          titulo: 'Sin invitados en este filtro',
          subtitulo: 'No hay invitados en '
              '«$_etiquetaFiltroActiva» ahora mismo.',
          textoAccion: 'Ver todos',
          onAccion: () {
            final eraServidor = _filtro != 'todos';
            setState(() {
              _filtro = 'todos';
              _filtroLocal = null;
              _busqueda = '';
              _busquedaCtrl.clear();
              _vaciarSeleccion();
            });
            if (eraServidor && !_offline) _cargar();
          },
        );
      }
      // 1.50 A9c-24: con datos NO fiables (quedan páginas
      // por bajar o los conteos del servidor nunca
      // llegaron) el vacío NO es definitivo: se declara
      // «Sin verificar» con reintento, sin tumbar la
      // pantalla — antes se afirmaba «Todavía no hay
      // invitados» sobre una carga incompleta.
      if (_hayMasInvitados || _conteos == null) {
        return EstadoVacio(
          ilustracion: 'assets/vacio_recepcion.webp',
          icono: Icons.cloud_off_rounded,
          titulo: 'Sin verificar',
          subtitulo: 'La lista de invitados aún no se pudo '
              'confirmar completa en este teléfono: puede '
              'haber invitados que todavía no bajaron.',
          textoAccion: 'Reintentar',
          onAccion: _cargar,
        );
      }
      return EstadoVacio(
        ilustracion: 'assets/vacio_recepcion.webp',
        icono: Icons.people_outline_rounded,
        titulo: 'Todavía no hay invitados',
        subtitulo: 'Un invitado es quien se registra en la '
            'app de clientes antes de inscribirse en el gym: '
            'cuando se registre, aparecerá aquí y podrás '
            'convertirlo en cliente.',
        // D9 pide además ofrecer compartir el enlace/QR de
        // invitado: en Gestión NO existe hoy ninguna fuente
        // de ese enlace (el alta es el autorregistro desde la
        // app de Clientes; el alta manual es pieza P3 ND4) —
        // hueco documentado en el informe del carril, sin
        // botón inventado.
        textoAccion: null,
        onAccion: null,
      );
    }
    final visible = _listaVisible;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _textoConteoLista(visible.length),
              style: AppTexto.secundario,
            ),
          ),
        ),
        Expanded(
          child: RefrescoIron(
            onRefresh: _cargar,
            child: ListView.builder(
              controller: _scroll,
                    // 1.44 (Invitados V3 · adenda de Jc): el
                    // riel de letras SALE de la pantalla — la
                    // lista recupera el ancho completo.
                    padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                        AppEspacio.lg, AppEspacio.lg, AppEspacio.lg),
                    // 1.39 (Argón M6-08): +1 = el pie
                    // «Cargar más» cuando el servidor
                    // anuncia más filas de las cargadas.
                    itemCount:
                        visible.length + (_hayMasInvitados ? 1 : 0),
                    itemBuilder: (ctx, i) {
                      if (i == visible.length) {
                        return Padding(
                          padding: const EdgeInsets.only(
                              top: AppEspacio.sm,
                              bottom: AppEspacio.md),
                          child: OutlinedButton.icon(
                            onPressed:
                                _cargandoMas ? null : _cargarMas,
                            icon: _cargandoMas
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child:
                                        CircularProgressIndicator(
                                            strokeWidth: 2),
                                  )
                                : const Icon(
                                    Icons.expand_more_rounded),
                            // 1.44 (V3 §3.2): «Ver más
                            // invitados» (no «Cargar más»:
                            // la línea de conteo de arriba
                            // lleva los denominadores).
                            label: Text(_cargandoMas
                                ? 'Cargando…'
                                : 'Ver más invitados'),
                          ),
                        );
                      }
                      final inv = visible[i];
                      final badge = _badgeLocal(_locales[inv.id]);
                      // v1.12.0 (B3/B4): estado del convertido por el
                      // resolver (3 estados, nunca «eliminado» falso).
                      final estConv = inv.convertido
                          ? _estadoConvertidoLista(inv)
                          : null;
                      // 1.44 (Invitados V3 §4.1): plan de la
                      // tarjeta — señal principal + UN
                      // secundario según la tabla cerrada; el
                      // resto, a metadatos (función pura en
                      // bloque3.dart). La solicitud pendiente
                      // y el aviso de teléfono de cliente NO
                      // entran en el plan: son líneas propias
                      // que se pintan siempre (§4.1/§4.3).
                      final planFila = planTarjetaInvitadoV3(
                        estadoEspecial: inv.convertido
                            ? null
                            : inv.enConversion
                                ? 'En conversión'
                                : inv.caducado
                                    ? 'Caducado'
                                    : inv.caducaPronto
                                        ? 'Caduca en '
                                            '${inv.diasRestantes} '
                                            '${inv.diasRestantes == 1 ? 'día' : 'días'}'
                                        : null,
                        reportePendiente:
                            _idsConReportePendiente.contains(inv.id),
                        conversionLocal: badge,
                        autoConvertido: inv.autoConvertido,
                        candidato: esCandidatoInvitado(inv,
                            visitas: _visitasLista[inv.id] ?? 0,
                            umbral: _umbralLista),
                        estadoConvertido: estConv == null
                            ? null
                            : estConv.estado ==
                                    EstadoConvertido.eliminado
                                ? 'Cliente eliminado'
                                : estConv.estado ==
                                        EstadoConvertido
                                            .sincronizandoFicha
                                    ? 'Su ficha de cliente se '
                                        'está creando'
                                    : null,
                        visitas: _visitasLista[inv.id] ?? 0,
                        plusDiasRestantes:
                            inv.plusActivo ? inv.plusDiasRestantes : null,
                      );
                      Color colorInsignia(InsigniaFilaInvitado ins) {
                        switch (ins.clave) {
                          // F2D-10 (074-06): un color por
                          // significado — reporte (dinero por
                          // revisar) en alerta, candidato en
                          // éxito y SOLO el Plus en dorado;
                          // antes los tres compartían dorado
                          // y la insignia no distinguía.
                          case 'reporte':
                            return AppColores.alertaOscuro;
                          case 'candidato':
                            return AppColores.exitoOscuro;
                          case 'plus':
                            return AppColores.doradoPlusDe(context);
                          case 'estado':
                            if (inv.caducado) return AppColores.error;
                            if (inv.caducaPronto) {
                              return AppColores.alertaOscuro;
                            }
                            return AppColores.infoOscuro;
                          case 'convertido':
                            return estConv?.estado ==
                                    EstadoConvertido.eliminado
                                ? AppColores.error
                                : AppColores.infoOscuro;
                          default:
                            return AppColores.infoOscuro;
                        }
                      }
          final seleccionado = _seleccion.contains(inv.id);
          void alternar() => setState(() {
                if (seleccionado) {
                  // 1.44 (V3 §5.1): desmarcar el último NO
                  // sale del modo: el modo es un estado, no
                  // el derivado de «hay elegidos».
                  _seleccion.remove(inv.id);
                } else if (_seleccion.length < 50) {
                  _seleccionActiva = true;
                  _seleccion.add(inv.id);
                } else {
                  mostrarSnack(context, 'Máximo 50 invitados por lote.', significado: SignificadoChip.alerta);
                }
              });
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: GestureDetector(
              onLongPress: _offline ? null : alternar,
              child: Tarjeta(
              // 1.39 (campo): la seleccionada se TIÑE sobre
              // su superficie (alphaBlend), no la SUSTITUYE:
              // el naranja translúcido a pelo componía sobre
              // la pizarra un marrón que no es de la casa y
              // la tarjeta perdía el grafito de sus hermanas.
              color: seleccionado
                  ? Color.alphaBlend(
                      AppColores.naranja.withValues(alpha: 0.07),
                      Theme.of(ctx).cardTheme.color ??
                          AppColores.superficie(ctx))
                  : null,
              onTap: () async {
                // 1.39 (Argón M6-03): sin conexión el detalle
                // SÍ abre — pinta su caché en solo lectura,
                // que es lo que la banda offline promete
                // («solo lectura (conversión disponible)»).
                // Antes la tarjeta se negaba a abrirlo y la
                // promesa de la banda era falsa.
                if (_modoSeleccion) {
                  alternar();
                  return;
                }
                await Navigator.of(context).push(RutaIron(
                  builder: (_) =>
                      InvitadoDetalleScreen(invitadoId: inv.id),
                ));
                if (mounted) _cargar();
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (_modoSeleccion)
                        Checkbox(
                          value: seleccionado,
                          onChanged: (_) => alternar(),
                        )
                      else
                        // 1.44 (V3 §4): avatar con la inicial
                        // del nombre (la foto del invitado NO
                        // viaja en la lista: el círculo es
                        // tipográfico, sin hueco vacío).
                        CircleAvatar(
                          radius: 16,
                          backgroundColor:
                              AppColores.superficieElevada(context),
                          child: Text(
                            inv.nombre.trim().isEmpty
                                ? '?'
                                : inv.nombre.trim()[0].toUpperCase(),
                            style: AppTexto.subtitulo.copyWith(
                                color: AppColores.textoSecundario(
                                    context)),
                          ),
                        ),
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(
                        child: Text(inv.nombre,
                            style: AppTexto.subtitulo,
                            // F2D-10 (074-02): el nombre es la
                            // identidad de la fila — no se
                            // corta a una línea mientras la
                            // acción se encoge; dos líneas
                            // antes de elidir.
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ),
                      // La tarjeta entera abre la ficha; el
                      // chevron lo dice (fuera de selección).
                      if (!_modoSeleccion)
                        Icon(Icons.chevron_right_rounded,
                            color:
                                AppColores.textoSecundario(context)),
                    ],
                  ),
                  const SizedBox(height: AppEspacio.xs),
                  // F2D-10 (074-07/074-08): fuera los emojis
                  // interpolados en el texto — icono de la
                  // casa teñible, y la fecha de registro con
                  // el mismo formato relativo que el resto
                  // de líneas de la tarjeta.
                  Row(
                    children: [
                      Icon(Icons.phone_iphone_rounded,
                          size: 14,
                          color: AppColores.textoSecundario(context)),
                      const SizedBox(width: AppEspacio.xs),
                      Expanded(
                        child: Text(
                          '${inv.telefono} · Registrado '
                          '${inv.creadoEn != null ? hace(inv.creadoEn) : '—'}',
                          style: AppTexto.secundario,
                        ),
                      ),
                    ],
                  ),
                  // 1.44 (V3 §4.1): la señal SUPERIOR de la
                  // tarjeta — pidió inscribirse desde su app.
                  // Se pinta siempre que exista, fuera de la
                  // regla 1+1: es lo primero que el staff
                  // debe ver de esta fila.
                  if (inv.tieneSolicitudPendiente) ...[
                    const SizedBox(height: AppEspacio.xs),
                    // F2D-10: la solicitud MANDA en la
                    // tarjeta (es la señal superior) — icono
                    // propio y peso mayor que el resto de
                    // líneas, sin emoji en el texto.
                    Row(
                      children: [
                        Icon(Icons.assignment_rounded,
                            size: 16,
                            color: AppColores.doradoPlusDe(context)),
                        const SizedBox(width: AppEspacio.xs),
                        Expanded(
                          child: Text(
                            'Pidió inscribirse desde su app'
                            '${inv.solicitudDesde != null ? ' · ${hace(inv.solicitudDesde)}' : ''}',
                            style: AppTexto.cuerpo.copyWith(
                              color: AppColores.doradoPlusDe(context),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  // 1.44 (V3 §4.1): principal + UN secundario
                  // del plan; el resto vive en metadatos.
                  if (planFila.principal != null ||
                      planFila.secundario != null) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final ins in [
                          planFila.principal,
                          planFila.secundario
                        ].whereType<InsigniaFilaInvitado>())
                          _chip(ins.texto, colorInsignia(ins)),
                      ],
                    ),
                  ],
                  if (planFila.metadatos.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      planFila.metadatos.join(' · '),
                      style: AppTexto.secundario,
                    ),
                  ],
                  // v1.12.0 (B3/B4): la línea del convertido según su
                  // estado (sin enlace roto cuando fue eliminado).
                  if (inv.convertido) ...[
                    const SizedBox(height: 4),
                    Text(
                      // 1.44 (V3 fila 36): el convertido se
                      // lee como lo que es — un cliente.
                      switch (estConv?.estado) {
                        EstadoConvertido.eliminado =>
                          'Fue cliente'
                          '${estConv!.eliminadoEn != null ? ' · eliminado el ${fechaAbsoluta(parseFecha(estConv.eliminadoEn))}' : ''}',
                        EstadoConvertido.sincronizandoFicha =>
                          'Ya es cliente · su ficha se está creando',
                        _ =>
                          // F2D-07: fuera el «Cliente #id»
                          // de la UI — la persona se nombra,
                          // no se numera.
                          'Ya es cliente'
                          '${inv.convertidoEn != null ? ' · el ${fechaAbsoluta(inv.convertidoEn)}' : ''}',
                      },
                      style: AppTexto.secundario,
                    ),
                  ],
                  // v1.8.0: línea Plus (el residual de un convertido
                  // NO se pinta: es inerte, diseño §2).
                  if (inv.plusActivo && !inv.convertido) ...[
                    const SizedBox(height: AppEspacio.xs),
                    // F2D-10 (074-07): la estrella es un Icon
                    // de la casa, no un emoji en el texto.
                    Row(
                      children: [
                        Icon(Icons.star_rounded,
                            size: 14,
                            color: inv.plusPorVencer
                                ? AppColores.alertaOscuro
                                : AppColores.doradoPlusDe(context)),
                        const SizedBox(width: AppEspacio.xs),
                        Expanded(
                          child: Text(
                            // 1.42 (D5): plantilla ÚNICA de
                            // metadatos del Plus, en orden
                            // fijo (fecha · origen).
                            lineaPlusInvitado(fechaHasta: inv.plusHasta != null ? fmtFecha(inv.plusHasta!.toIso8601String()) : '—', origen: inv.plusOrigen),
                            style: AppTexto.secundario.copyWith(
                              color: inv.plusPorVencer
                                  ? AppColores.alertaOscuro
                                  : AppColores.doradoPlusDe(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    // v1.12.0 (C2): aviso urgente a 3 días, distinto
                    // del filtro de exploración a 7 días.
                    if (inv.plusPorVencerPronto)
                      const SizedBox(height: AppEspacio.xs),
                    if (inv.plusPorVencerPronto)
                      Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded,
                              size: 14, color: AppColores.alertaOscuro),
                          const SizedBox(width: AppEspacio.xs),
                          Expanded(
                            child: Text(
                              'El Plus vence en '
                              '${inv.plusDiasRestantes} '
                                  '${inv.plusDiasRestantes == 1 ? 'día' : 'días'}: avísale '
                              'antes de que se le acabe.',
                              style: AppTexto.secundario.copyWith(
                                color: AppColores.alertaOscuro,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                  // 1.44 (V3 §4.3): el aviso de teléfono que
                  // ya es de un cliente, en ámbar y como
                  // línea propia (antes era una insignia más
                  // que competía por los 2 huecos).
                  if (inv.telefonoYaCliente && !inv.convertido) ...[
                    const SizedBox(height: AppEspacio.xs),
                    Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded,
                            size: 14, color: AppColores.alertaOscuro),
                        const SizedBox(width: AppEspacio.xs),
                        Expanded(
                          child: Text(
                            'Este número ya es de un cliente',
                            style: AppTexto.secundario.copyWith(
                              color: AppColores.alertaOscuro,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  // 1.44 (V3 §4.2): la fila de acciones —
                  // contacto a la izquierda (SOLO con número
                  // válido: WhatsApp si wa.me lo acepta,
                  // Llamar si se puede marcar) y UNA acción
                  // principal a la derecha según la tabla de
                  // prioridad y rol. En selección no hay
                  // fila: manda la banda.
                  if (!_modoSeleccion &&
                      !inv.convertido &&
                      (_whatsDe(inv) ||
                          _llamarDe(inv) ||
                          !inv.caducado)) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Row(
                      children: [
                        // Contacto SOLO con icono (con su
                        // nombre en el tooltip): con etiqueta
                        // de texto, WhatsApp + Llamar + la
                        // acción principal desbordan la
                        // tarjeta a 360 dp (medido: 346 px).
                        // La acción principal conserva su
                        // etiqueta entera.
                        if (_whatsDe(inv))
                          Tooltip(
                            message: 'WhatsApp',
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                // F2D-11 (074-01): diana de
                                // 48 dp — fuera el 40×40 con
                                // shrinkWrap.
                                minimumSize: const Size(48, 48),
                                tapTargetSize:
                                    MaterialTapTargetSize.padded,
                              ),
                              onPressed: () => _whatsappInvitado(inv),
                              child: const Icon(Icons.chat_rounded,
                                  size: 20),
                            ),
                          ),
                        if (_whatsDe(inv) && _llamarDe(inv))
                          const SizedBox(width: AppEspacio.sm),
                        if (_llamarDe(inv))
                          Tooltip(
                            message: 'Llamar',
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(48, 48),
                                tapTargetSize:
                                    MaterialTapTargetSize.padded,
                              ),
                              onPressed: () => _llamarInvitado(inv),
                              child: const Icon(Icons.call_rounded,
                                  size: 20),
                            ),
                          ),
                        const Spacer(),
                        // La acción va en Flexible con
                        // elipsis (precedente de la banda de
                        // selección de la 1.39): a 360 dp la
                        // fila completa no cabe con las
                        // métricas anchas y la etiqueta se
                        // recorta ANTES que desbordar.
                        if (_accionTarjeta(inv,
                                esDueno: esDuenoFila,
                                reporte: _idsConReportePendiente
                                    .contains(inv.id),
                                preparada: _locales[inv.id]?.estado ==
                                    EstadoConversion.preparada,
                                candidato: esCandidatoInvitado(inv,
                                    visitas: _visitasLista[inv.id] ?? 0,
                                    umbral: _umbralLista))
                            case final accion?)
                          Flexible(child: accion),
                      ],
                    ),
                  ],
                ],
              ),
              ),
            ),
          );
        },
                    ),
                  ),
                ),
        ],
      );
    }
}

/// 1.36 (136-270): el chip de Invitados ES la primitiva
/// de la casa (ChipEstado), con el frente resuelto por
/// brillo a los papeles de texto — la pastilla artesanal
/// anterior ponía el color crudo como texto sobre su
/// propio tinte y fallaba el contraste en ambos temas
/// (1,96–3,50 en claro; 2,31–4,08 en oscuro).
Widget _chip(String texto, Color color) {
  return Builder(builder: (context) {
    final Color frente;
    if (color == AppColores.alerta || color == AppColores.alertaOscuro) {
      frente = AppColores.alertaTexto(context);
    } else if (color == AppColores.exitoOscuro) {
      frente = AppColores.exitoTexto(context);
    } else if (color == AppColores.infoOscuro) {
      frente = AppColores.infoTexto(context);
    } else if (color == AppColores.error) {
      frente = AppColores.errorTexto(context);
    } else if (color == AppColores.doradoPlus ||
        color == AppColores.doradoPlusOscuro) {
      frente = AppColores.textoNaranja(context);
    } else {
      frente = color;
    }
    return ChipEstado.libre(texto: texto, color: frente);
  });
}

String _n(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

/// Auto-exclusión del lote (diseño §4): parte la selección en
/// aplicables y excluidos CON MOTIVO, para que la hoja de
/// confirmación lo explique con nombres. Los excluidos no
/// bloquean al resto. (La guardia real es el servidor; esto es
/// solo la explicación previa.)
({List<InvitadoResumen> aplicables, List<(InvitadoResumen, String)> excluidos})
    partirLote(List<InvitadoResumen> seleccion, String accion,
        {Map<String, ConversionInvitado> locales = const {},
        bool permitirSumarCortesiaActivo = false}) {
  final aplicables = <InvitadoResumen>[];
  final excluidos = <(InvitadoResumen, String)>[];
  for (final inv in seleccion) {
    // 1.22 IG-01: el estado LOCAL de conversión manda igual
    // que el del resumen del servidor. Sin esto, a un invitado
    // cuya inscripción ya estaba encolada en ESTE teléfono se
    // le podía quitar el Plus, y al subir la inscripción
    // perdía su Plus residual.
    final local = locales[inv.id];
    if (inv.convertido ||
        local?.estado == EstadoConversion.confirmada) {
      excluidos.add((inv, 'ya es cliente'));
    } else if ((inv.enConversion ||
            (local != null &&
                (local.estado == EstadoConversion.preparada ||
                    local.estado == EstadoConversion.opEncolada))) &&
        accion != 'vida_extender') {
      excluidos.add((inv, 'conversión en curso'));
    } else if (accion == 'plus_quitar' && !inv.plusActivo) {
      excluidos.add((inv, 'no tiene Plus activo'));
    } else if (accion == 'plus_cortesia' &&
        inv.plusActivo &&
        !permitirSumarCortesiaActivo) {
      // 1.28 (M4-A11/R1M4-B20): dar cortesía a quien YA tiene
      // Plus activo era aplicable en el lote (el detalle sí
      // lo impedía): la cortesía pisaba el Plus pagado.
      // G142 · EF1: la RPC viva ya APILA sobre el vencimiento
      // (no pisa), así que la FICHA pasa
      // permitirSumarCortesiaActivo para su «Sumar cortesía»;
      // el lote de la lista sigue excluyendo, como hasta hoy.
      excluidos.add((inv, 'ya tiene Plus activo'));
    } else {
      aplicables.add(inv);
    }
  }
  return (aplicables: aplicables, excluidos: excluidos);
}

String tituloLote(String accion) => switch (accion) {
      'plus_cortesia' => 'Dar Plus de cortesía',
      'plus_quitar' => 'Quitar el Plus',
      _ => 'Dar más días de cuenta',
    };

/// G142 — días personalizados (1–365) en el diálogo de lote.
/// v1.12.0 (F3) los abrió solo para 'vida_extender'; G142 los
/// abre también para 'plus_cortesia' (el servidor ya acepta
/// 1–365 en ambas). 'plus_quitar' no lleva días: no muestra
/// ni presets ni campo. Puro: el diálogo delega aquí y los
/// tests cazan la decisión sin bombear el widget privado.
@visibleForTesting
bool admiteDiasPersonalizadosLote(String accion) =>
    accion == 'vida_extender' || accion == 'plus_cortesia';

/// G142: días efectivos — el personalizado (1–365) manda sobre
/// el preset; vacío o inválido fuera de rango cae al preset
/// (el botón se bloquea por [diasPersonalizadoInvalidoLote],
/// no por aquí). Puro.
@visibleForTesting
int diasEfectivosLote({
  required String accion,
  required int preset,
  required String texto,
}) {
  final n = int.tryParse(texto.trim());
  if (admiteDiasPersonalizadosLote(accion) &&
      n != null &&
      n >= 1 &&
      n <= 365) {
    return n;
  }
  return preset;
}

/// G142: ¿el texto personalizado bloquea Confirmar? — Puro.
/// Vacío = usa el preset (el campo es opcional, igual que en
/// F3); no numérico o fuera de 1–365 = inválido. Solo aplica
/// a acciones con días personalizados.
@visibleForTesting
bool diasPersonalizadoInvalidoLote({
  required String accion,
  required String texto,
}) {
  final t = texto.trim();
  if (!admiteDiasPersonalizadosLote(accion) || t.isEmpty) return false;
  final n = int.tryParse(t);
  return n == null || n < 1 || n > 365;
}

/// Hoja de confirmación de una acción (individual o en lote):
/// presets de días cerrados (J2) y motivo OBLIGATORIO en las
/// acciones Plus (chips + texto corto).
class _DialogoLote extends StatefulWidget {
  final String accion;
  final List<InvitadoResumen> aplicables;
  final List<(InvitadoResumen, String)> excluidos;
  // G142 · EF1: la ficha suma cortesía SOBRE un Plus activo
  // (rótulo y aviso propios). El lote de la lista no lo pasa.
  final bool sumarSobreActivo;
  // G142 · D21 reformulado: al quitar un Plus de PAGO, el
  // diálogo avisa cuánto se pagó (junto al botón, nada).
  final double? montoPagadoPlus;
  const _DialogoLote({
    required this.accion,
    required this.aplicables,
    required this.excluidos,
    this.sumarSobreActivo = false,
    this.montoPagadoPlus,
  });
  @override
  State<_DialogoLote> createState() => _DialogoLoteState();
}

class _DialogoLoteState extends State<_DialogoLote> {
  int _dias = 30;
  String? _motivoChip;
  final _motivoCtrl = TextEditingController();
  // v1.12.0 (F3): vida personalizada al extender (contrato
  // servidor 59f2ffd: vida_extender acepta 1–365 días). Si el
  // campo trae un número válido, manda sobre los presets.
  // G142: el mismo campo vale para la cortesía (plus_cortesia
  // también acepta 1–365 en el servidor).
  final _diasCtrl = TextEditingController();

  @override
  void dispose() {
    _motivoCtrl.dispose();
    _diasCtrl.dispose();
    super.dispose();
  }

  List<int> get _presets =>
      widget.accion == 'vida_extender' ? const [30, 90] : const [15, 30];
  bool get _motivoObligatorio => widget.accion != 'vida_extender';

  String get _motivo {
    final partes = [
      if (_motivoChip != null) _motivoChip!,
      _motivoCtrl.text.trim(),
    ].where((s) => s.isNotEmpty);
    return partes.join(': ');
  }

  /// v1.12.0 (F3): días efectivos — el personalizado (1–365) manda
  /// sobre el preset; vacío o inválido fuera de rango bloquea el
  /// botón (el servidor rechazaría fuera de 1–365 de todos modos).
  /// G142: también para 'plus_cortesia'. Delega en
  /// [diasEfectivosLote] (puro, cazado en test).
  int get _diasEfectivos => diasEfectivosLote(
        accion: widget.accion,
        preset: _dias,
        texto: _diasCtrl.text,
      );

  bool get _diasInvalido => diasPersonalizadoInvalidoLote(
        accion: widget.accion,
        texto: _diasCtrl.text,
      );

  @override
  Widget build(BuildContext context) {
    final n = widget.aplicables.length;
    return AlertDialog(
      // 1.44 (V3 fila 22): el título nombra la acción Y a
      // cuántos — «Dar Plus de cortesía a 3 invitados».
      title: Text(widget.sumarSobreActivo &&
              widget.accion == 'plus_cortesia'
          ? 'Sumar cortesía'
          : '${tituloLote(widget.accion)} a $n '
              '${n == 1 ? 'invitado' : 'invitados'}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(n == 1
                ? 'Para ${widget.aplicables.first.nombre}.'
                // F2D-08 (074-11): plural real, fuera el
                // «invitado(s)» de plantilla.
                : 'Para $n invitados.'),
            if (widget.accion == 'plus_cortesia') ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                widget.sumarSobreActivo
                    ? 'Se suman los días sobre el vencimiento '
                        'vigente, sin pisar lo pagado. Es una '
                        'cortesía: sin cobro en caja, sin pago '
                        'registrado y NO da derecho a entrenar '
                        'en el gym.'
                    : 'Es una cortesía: sin cobro en caja, sin '
                        'pago registrado y NO da derecho a '
                        'entrenar en el gym.',
                style: AppTexto.secundario,
              ),
            ],
            if (widget.accion == 'plus_quitar') ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'El Plus se revoca desde ahora. El historial de '
                'pagos y reportes NO se toca.',
                style: AppTexto.secundario,
              ),
              // G142 · D21 reformulado: el aviso del dinero
              // vive SOLO aquí, con el monto confirmado.
              if (widget.montoPagadoPlus != null) ...[
                const SizedBox(height: AppEspacio.sm),
                Text(
                  '⚠ Este Plus se pagó: se confirmaron '
                  '${fmtMonto(widget.montoPagadoPlus!)} CUP por '
                  'él. Quitarlo no devuelve ese pago.',
                  style: AppTexto.cuerpo.copyWith(
                      color: AppColores.alertaOscuro,
                      fontWeight: FontWeight.w600),
                ),
              ],
            ],
            if (widget.excluidos.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                // F2D-08 (074-11): plural real.
                widget.excluidos.length == 1
                    ? '1 no aplica:'
                    : '${widget.excluidos.length} no aplican:',
                style: AppTexto.secundario
                    .copyWith(fontWeight: FontWeight.w600),
              ),
              // F2D-08 (074-12): la lista de excluidos va
              // ACOTADA con su propio scroll — sin cota,
              // un lote grande empujaba el formulario
              // fuera de pantalla.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 144),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (inv, motivo) in widget.excluidos)
                        Text('· ${inv.nombre} — $motivo',
                            style: AppTexto.secundario),
                    ],
                  ),
                ),
              ),
            ],
            if (widget.accion != 'plus_quitar') ...[
              const SizedBox(height: AppEspacio.md),
              const Text('Días', style: AppTexto.secundario),
              const SizedBox(height: AppEspacio.xs),
              Wrap(
                spacing: AppEspacio.sm,
                children: [
                  for (final d in _presets)
                    ChoiceChip(
                      label: Text('$d días'),
                      // F2D-08 (074-10): la selección se lee
                      // de los días EFECTIVOS — con un
                      // personalizado válido, ningún preset
                      // puede parecer activo a la vez.
                      selected: _diasEfectivos == d,
                      onSelected: (_) => setState(() {
                        _dias = d;
                        // Elegir un preset retira el
                        // personalizado: un solo activo.
                        _diasCtrl.clear();
                      }),
                    ),
                ],
              ),
              // v1.12.0 (F3): días personalizados (1–365) solo al
              // extender vida; vacío = usa el preset elegido.
              // G142: también en la cortesía (plus_cortesia).
              if (admiteDiasPersonalizadosLote(widget.accion)) ...[
                const SizedBox(height: AppEspacio.sm),
                TextField(
                  controller: _diasCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Otros días (1–365)',
                    // 136-703: el rango se valida EN el campo
                    // y el valor efectivo queda visible.
                    errorText: _diasInvalido
                        ? 'Entre 1 y 365 días'
                        : null,
                    helperText: _diasCtrl.text.trim().isEmpty
                        ? null
                        : 'Días efectivos: $_diasEfectivos',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ],
            const SizedBox(height: AppEspacio.md),
            Text(
                _motivoObligatorio
                    ? 'Motivo (obligatorio)'
                    : 'Motivo (opcional)',
                style: AppTexto.secundario),
            // F2D-08: el motivo obligatorio se EXPLICA junto
            // al campo, no solo en el botón deshabilitado.
            if (_motivoObligatorio && _motivo.isEmpty) ...[
              const SizedBox(height: AppEspacio.xs),
              const Text(
                'Elige un motivo o escribe uno corto: sin '
                'motivo no se puede aplicar.',
                style: AppTexto.secundario,
              ),
            ],
            const SizedBox(height: AppEspacio.xs),
            Wrap(
              spacing: AppEspacio.sm,
              children: [
                for (final m in const [
                  'Cortesía',
                  'Promo',
                  'Compensación',
                  'Error mío',
                ])
                  ChoiceChip(
                    label: Text(m),
                    selected: _motivoChip == m,
                    onSelected: (sel) =>
                        setState(() => _motivoChip = sel ? m : null),
                  ),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            TextField(
              controller: _motivoCtrl,
              // 136-703: sin onChanged el botón Confirmar no
              // se enteraba de que el motivo ya existe.
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Nota corta (opcional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              maxLength: 80,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        // F2D-04 (074-09): para «Quitar el Plus» el botón
        // NO es el «Confirmar» genérico de la cortesía —
        // es el BotonPeligro de la casa y nombra la acción
        // (con un Plus pagado, el aviso del dinero no
        // reembolsable ya vive en el primer viewport del
        // contenido, sobre este botón).
        if (widget.accion == 'plus_quitar')
          BotonPeligro(
            texto: 'Quitar el Plus',
            expandido: false,
            onPressed: n == 0 ||
                    (_motivoObligatorio && _motivo.isEmpty) ||
                    _diasInvalido
                ? null
                : () => Navigator.of(context)
                    .pop((dias: _diasEfectivos, motivo: _motivo)),
          )
        else
          FilledButton(
            onPressed: n == 0 ||
                    (_motivoObligatorio && _motivo.isEmpty) ||
                    _diasInvalido
                ? null
                : () => Navigator.of(context)
                    .pop((dias: _diasEfectivos, motivo: _motivo)),
            child: const Text('Confirmar'),
          ),
      ],
    );
  }
}

/// F2D-07 (074-13): traducción de los códigos de resultado
/// del lote a lenguaje llano (patrón G12-7: lo conocido con
/// su texto; lo desconocido, «No se pudo aplicar» — jamás
/// el código crudo a pantalla).
String motivoCodigoLote(String codigo) => switch (codigo) {
      'error' => 'Falló al aplicarlo',
      'ya_convertido' => 'Ya es cliente',
      'caducado' => 'La cuenta ya caducó',
      'sin_plus' => 'No tiene Plus activo',
      _ => 'No se pudo aplicar',
    };

/// Resultado del lote construido desde la RESPUESTA de la RPC:
/// aunque la recarga de la lista falle después, el dueño ve qué
/// pasó con cada invitado.
class _DialogoResultadoLote extends StatelessWidget {
  final ResultadoLote res;
  final Map<String, String> nombres;
  const _DialogoResultadoLote({required this.res, required this.nombres});

  @override
  Widget build(BuildContext context) {
    String nombreDe(ItemLote it) => nombres[it.id] ?? 'Invitado';
    // F2D-08 (074-14): el resultado usa el DialogoApp de
    // la casa, como el resto de diálogos de la ficha.
    return DialogoApp(
      titulo: '${tituloLote(res.accion)} — resultado',
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              // 1.44 (V3 fila 24): la primera línea dice el
              // resultado en llano; el detalle por invitado
              // va debajo, como siempre.
              // F2D-08: sin aplicados NO se dice «Listo», y
              // los plurales son reales (fuera «(s)»).
              res.aplicados == 0
                  ? 'No se aplicó a ningún invitado.'
                  : 'Listo: se aplicó a ${res.aplicados} de '
                      '${res.aplicados + res.omitidos + res.fallidos} '
                      'invitados.'
                      '${res.omitidos > 0 ? ' ${res.omitidos} ${res.omitidos == 1 ? 'omitido' : 'omitidos'}.' : ''}'
                      '${res.fallidos > 0 ? ' ${res.fallidos} ${res.fallidos == 1 ? 'fallido' : 'fallidos'}.' : ''}',
              style: AppTexto.secundario
                  .copyWith(fontWeight: FontWeight.w600),
            ),
            if (res.repetida)
              const Text(
                'Esta operación ya se había aplicado: se muestra '
                'el resultado original, sin duplicar.',
                style: AppTexto.secundario,
              ),
            const SizedBox(height: AppEspacio.sm),
            for (final it in res.items)
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.xs),
                child: Text(
                  it.ok
                      ? '✅ ${nombreDe(it)}'
                          '${it.plusHasta != null ? ' — Plus hasta el ${fmtFecha(it.plusHasta!.toIso8601String())}' : ''}'
                          '${it.caducaEn != null ? ' — caduca el ${fmtFecha(it.caducaEn!.toIso8601String())}' : ''}'
                      : '${it.codigo == 'error' ? '❌' : '⏭'} '
                          // F2D-07 (074-13): nunca el código
                          // crudo a pantalla — traducción o
                          // frase llana.
                          '${nombreDe(it)} — ${it.motivo ?? motivoCodigoLote(it.codigo)}',
                  style: AppTexto.secundario,
                ),
              ),
            if (res.fallidos > 0)
              const Text(
                'Los fallidos quedan seleccionados para reintentar.',
                style: AppTexto.secundario,
              ),
          ],
        ),
      acciones: [
        BotonPrimario(
          texto: 'Entendido',
          expandido: false,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Detalle
// ---------------------------------------------------------------------------

class InvitadoDetalleScreen extends StatefulWidget {
  final String invitadoId;
  const InvitadoDetalleScreen({super.key, required this.invitadoId});
  @override
  State<InvitadoDetalleScreen> createState() =>
      _InvitadoDetalleScreenState();
}

/// F3-20: traducción del estado crudo del invitado a
/// lenguaje llano para la tarjeta de Datos.
/// Lote 1.35 (SL-1 · G12-7): la rama por defecto ya no
/// devuelve la clave cruda — un estado futuro se lee como
/// «Estado registrado», no como su nombre interno.
String _estadoLegibleInvitado(String estado) => switch (estado) {
      'activo' => 'Activo',
      'en_conversion' => 'Convirtiéndose en cliente',
      'convertido' => 'Ya es cliente',
      'caducado' => 'Caducado',
      _ => 'Estado registrado',
    };

/// Lote 1.35 (SL-1 · G12-7): traducción de una acción del
/// equipo sobre el invitado a lenguaje llano (la tarjeta
/// «Acciones del equipo»). La rama por defecto era la clave
/// cruda (`resetear_pin` y cualquier acción futura salían tal
/// cual a pantalla): ahora las conocidas tienen su texto y
/// las desconocidas se leen «Acción registrada».
String textoAccionStaffInvitado(AccionStaffInvitado a) {
  final motivo = a.detalle['motivo'] as String?;
  final dias = (a.detalle['dias'] as num?)?.toInt();
  final base = switch (a.accion) {
    'plus_cortesia' => '🎁 Dio Plus de cortesía'
        '${dias != null ? ' ($dias días)' : ''}',
    'plus_quitar' => '🚫 Quitó el Plus',
    'vida_extender' => '⏳ Extendió la vida'
        '${dias != null ? ' (+$dias días)' : ''}',
    'eliminar_invitado' => '🗑 Eliminó la cuenta',
    'resetear_pin' => '🔑 Restableció el PIN de acceso',
    'ajustar_clave' => '🔑 Ajustó la clave de acceso',
    'resetear_pin_cliente' => '🔑 Restableció el PIN de acceso',
    'revocar' => '🚫 Revocó el acceso',
    'reactivar' => '✅ Reactivó el acceso',
    _ => 'Acción registrada',
  };
  return '$base'
      '${a.actor != null ? ' · ${a.actor}' : ''}'
      '${a.fecha != null ? ' · ${fmtFecha(a.fecha!.toIso8601String())}' : ''}'
      '${motivo != null ? ' · «$motivo»' : ''}';
}

/// G142 · HD9: «Plus por vencer» en la FICHA son 7 días, el
/// mismo umbral que el servidor y las demás pantallas de la
/// sección (el aviso urgente de 3 días de la lista,
/// kDiasAvisoPlusPorVencer, es otra señal y no se toca aquí).
/// 1.44 (Invitados V3 §8.1): el umbral del AVISO «Plus por
/// vencer» es UNO solo en lista y ficha: el compartido
/// (≤3 días, [kDiasAvisoPlusPorVencer]). Hasta la 1.43 la
/// ficha avisaba a 7 con un comentario que decía «igual que
/// en las demás pantallas» — era falso: la lista avisaba a
/// 3 y el mismo Plus se pintaba urgente en una pantalla y
/// tranquilo en la otra. El FILTRO «Plus por vencer» sigue
/// explorando a 7: explorar ≠ avisar.
const int kDiasPlusPorVencerFicha = kDiasAvisoPlusPorVencer;

/// G142 · D15: edad calculada desde la fecha de nacimiento
/// ('YYYY-MM-DD' o ISO). Puro: [hoy] lo pasa la UI desde
/// ahoraHabana(); null si la fecha no se puede leer o aún no
/// ha nacido.
@visibleForTesting
int? edadDesdeFechaNac(String? fechaNac, DateTime hoy) {
  if (fechaNac == null || fechaNac.length < 10) return null;
  final nac = DateTime.tryParse(fechaNac.substring(0, 10));
  if (nac == null) return null;
  var edad = hoy.year - nac.year;
  if (hoy.month < nac.month ||
      (hoy.month == nac.month && hoy.day < nac.day)) {
    edad--;
  }
  return edad < 0 ? null : edad;
}

/// G142 · D15: «15/02/2003 · 23 años» (sin edad si no se
/// puede calcular).
@visibleForTesting
String textoNacimientoConEdad(String? fechaNac, DateTime hoy) {
  final base = fmtFecha(fechaNac);
  final edad = edadDesdeFechaNac(fechaNac, hoy);
  if (edad == null) return base;
  return '$base · $edad ${edad == 1 ? 'año' : 'años'}';
}

/// G142 · D14: URI de llamada del teléfono del invitado
/// (tel:+53 + 8 dígitos locales); null si no hay un número
/// local utilizable.
@visibleForTesting
/// 1.49 (A9c-06): el patrón de «no dígito» se compila UNA
/// vez (uriLlamadaInvitado corre varias veces por fila
/// visible: _whatsDe/_llamarDe y la acción de la tarjeta).
final _reNoDigitoInvitado = RegExp(r'\D');

String? uriLlamadaInvitado(String telefono) {
  var digitos = telefono.replaceAll(_reNoDigitoInvitado, '');
  if (digitos.length == 10 && digitos.startsWith('53')) {
    digitos = digitos.substring(2);
  }
  if (digitos.length != 8) return null;
  return 'tel:+53$digitos';
}

/// G142 · F18 ampliado + X7: traductor del historial del Plus
/// a lenguaje llano (vive fuera de la tarjeta: la línea de
/// tiempo única D19 lo reusa). Confirmado/rechazado dicen
/// QUIÉN decidió (actor) si el servidor lo trae; el reporte
/// vencido sin decidir se nombra con su monto, no cae en el
/// genérico «Acción registrada».
@visibleForTesting
String textoHistorialPlusInvitado(PlusHistorialItem h) {
  final fecha =
      h.fecha != null ? fmtFecha(h.fecha!.toIso8601String()) : '—';
  switch (h.tipo) {
    case 'plus_cortesia':
      return '🎁 Cortesía de ${h.dias ?? ''} días · $fecha'
          '${h.actor != null ? ' · ${h.actor}' : ''}'
          '${h.motivo != null ? ' · «${h.motivo}»' : ''}';
    case 'plus_quitar':
      return '🚫 Revocado · $fecha'
          '${h.actor != null ? ' · ${h.actor}' : ''}'
          '${h.motivo != null ? ' · «${h.motivo}»' : ''}';
    case 'reporte_confirmado':
      return '💳 Pago confirmado · $fecha'
          '${h.montoCup != null ? ' · ${fmtMonto(h.montoCup!)} CUP' : ''}'
          '${h.actor != null ? ' · confirmado por ${h.actor}' : ''}'
          '${h.hasta != null ? ' → Plus hasta el ${fmtFecha(h.hasta!.toIso8601String())}' : ''}';
    case 'reporte_pendiente':
      return '⏳ Reporte de pago pendiente · $fecha'
          '${h.montoCup != null ? ' · ${fmtMonto(h.montoCup!)} CUP' : ''}';
    case 'reporte_rechazado':
      return '↩️ Reporte rechazado · $fecha'
          '${h.actor != null ? ' · rechazado por ${h.actor}' : ''}'
          '${h.motivo != null ? ' · «${h.motivo}»' : ''}';
    case 'reporte_vencido':
      return '⌛ Reporte vencido sin decidir · $fecha'
          '${h.montoCup != null ? ' · ${fmtMonto(h.montoCup!)} CUP' : ''}';
    case 'resetear_pin':
      return '🔑 PIN de acceso restablecido · $fecha';
    default:
      // G12-7: nunca la clave cruda a pantalla.
      return 'Acción registrada · $fecha';
  }
}

/// G142 · D21: cuánto se pagó por el Plus vigente — el monto
/// del último reporte confirmado del historial (el diálogo
/// de Quitar lo avisa; junto al botón no va texto de dinero).
@visibleForTesting
double? montoPagadoPlus(List<PlusHistorialItem> historial) {
  // YUNQUE 1.42 (B-05): el historial baja del servidor en
  // orden DESC por fecha. Entre los pagos CON fecha manda
  // la mayor; un pago SIN fecha no puede pisar a uno
  // fechado ni a otro sin fecha anterior en la lista —
  // antes, con todas las fechas en null, la función
  // devolvía el ÚLTIMO de la lista (el pago más viejo) y
  // el aviso de «Quitar Plus» llevaba la cifra equivocada.
  double? monto;
  DateTime? fechaMonto;
  double? montoSinFecha;
  for (final h in historial) {
    if (h.tipo != 'reporte_confirmado' || h.montoCup == null) {
      continue;
    }
    if (h.fecha == null) {
      montoSinFecha ??= h.montoCup;
      continue;
    }
    if (fechaMonto == null || h.fecha!.isAfter(fechaMonto)) {
      monto = h.montoCup;
      fechaMonto = h.fecha;
    }
  }
  return monto ?? montoSinFecha;
}

/// Un evento de la línea de tiempo única de la ficha (G142 ·
/// D19·EF5·HD10): solo eventos del SERVIDOR (historial del
/// Plus + acciones del equipo). Las visitas NO entran: son
/// de este teléfono y viven solo en su tarjeta (HD8).
class EventoLineaInvitado {
  final String texto;
  final DateTime? fecha;
  final String tipo;
  // G142 · D4: monto del evento (para desempatar el reporte
  // pendiente al resolver su id camino a la bandeja).
  final double? montoCup;
  const EventoLineaInvitado({
    required this.texto,
    required this.tipo,
    this.fecha,
    this.montoCup,
  });

  /// El reporte pendiente es la acción primaria de la ficha
  /// (G142 · D7·F8): su fila resaltada lleva a la bandeja.
  bool get esReportePendiente => tipo == 'reporte_pendiente';
}

/// G142 · D19·EF5: UNA línea de tiempo con los eventos del
/// servidor, ordenada de más nuevo a más viejo y SIN
/// duplicados: la cortesía y la revocación viven en el
/// historial del Plus y en las acciones del equipo a la vez,
/// y aquí se cuentan una sola vez (manda el historial).
@visibleForTesting
List<EventoLineaInvitado> lineaTiempoInvitado(
  List<PlusHistorialItem> historial,
  List<AccionStaffInvitado> staff,
) {
  final eventos = <EventoLineaInvitado>[];
  final claves = <String>{};
  String clave(String tipo, DateTime? fecha) =>
      '$tipo|${fecha?.toIso8601String() ?? ''}';
  for (final h in historial) {
    claves.add(clave(h.tipo, h.fecha));
    eventos.add(EventoLineaInvitado(
      texto: textoHistorialPlusInvitado(h),
      tipo: h.tipo,
      fecha: h.fecha,
      montoCup: h.montoCup,
    ));
  }
  for (final a in staff) {
    // Las acciones de staff de Plus usan el mismo nombre
    // que el historial: si ya están contadas, no se repiten.
    if (claves.contains(clave(a.accion, a.fecha))) continue;
    eventos.add(EventoLineaInvitado(
      texto: textoAccionStaffInvitado(a),
      tipo: a.accion,
      fecha: a.fecha,
    ));
  }
  eventos.sort((a, b) {
    if (a.fecha == null && b.fecha == null) return 0;
    if (a.fecha == null) return 1;
    if (b.fecha == null) return -1;
    return b.fecha!.compareTo(a.fecha!);
  });
  return eventos;
}

/// P-GES-48 (1.48): TODOS los eventos de reporte pendiente
/// de la ficha, no solo el primero — cada uno se pinta en
/// su tarjeta y es decidible por su propio destacado en la
/// bandeja. Puro.
@visibleForTesting
List<EventoLineaInvitado> reportesPendientesDe(InvitadoDetalle d) {
  return [
    for (final e in lineaTiempoInvitado(
        d.plus?.historial ?? const [], d.staffAcciones))
      if (e.esReportePendiente) e,
  ];
}

/// P-GES-48 (1.48): fusión de una página nueva de la lista
/// con lo ya cargado, POR ID: una fila que el servidor
/// repite entre páginas (la lista se movió entre lecturas)
/// no se duplica; gana la copia ya pintada. Puro.
@visibleForTesting
List<InvitadoResumen> fusionarPaginaInvitados(
    List<InvitadoResumen> actual, List<InvitadoResumen> nueva) {
  final vistos = {for (final i in actual) i.id};
  return [
    ...actual,
    for (final i in nueva)
      if (vistos.add(i.id)) i,
  ];
}

/// P-GES-48 (1.48): el texto del fallo cuando la pantalla
/// sigue pintando la caché — se dice «actualizando datos
/// guardados», nunca «sin conexión» sin prueba de que la
/// causa sea la red. Puro.
@visibleForTesting
String textoErrorConCacheInvitados({required bool fueRed}) => fueRed
    ? 'Actualizando datos guardados: no se pudo refrescar la '
        'lista; se muestra la última guardada.'
    : 'No se pudo actualizar: se muestra la última lista '
        'guardada.';

/// G142 · D4 (llamador de la ficha): el detalle NO trae el
/// id del reporte pendiente (el historial del Plus no lleva
/// reporte_id — verificado en la definición viva de
/// invitado_detalle), así que el id se resuelve contra la
/// bandeja: los pendientes DE ESTE invitado; con varios,
/// gana el de igual monto y fecha más cercana al evento
/// tocado. null = la bandeja abre sin destacado (degradado
/// limpio, nunca un id inventado). Puro.
@visibleForTesting
String? idReportePendienteDestacado({
  required String invitadoId,
  required List<ReportePlus> pendientes,
  double? montoCup,
  DateTime? fecha,
}) {
  final delInvitado = [
    for (final r in pendientes)
      if (r.invitadoId == invitadoId) r,
  ];
  if (delInvitado.isEmpty) return null;
  if (delInvitado.length == 1) return delInvitado.single.id;
  // 1.50 (A9c-26): nadie puntúa -> NO hay destacado (antes
  // mejorPuntos=-1 devolvía el primero con 0 puntos: un
  // reporte de pago arbitrario destacado).
  ReportePlus? mejor;
  var mejorPuntos = 0;
  for (final r in delInvitado) {
    var puntos = 0;
    if (montoCup != null && r.monto == montoCup) puntos += 2;
    if (fecha != null && r.creadoEn != null) {
      final dif = r.creadoEn!.difference(fecha).inMinutes.abs();
      if (dif <= 5) puntos += 2;
    }
    if (puntos > mejorPuntos) {
      mejorPuntos = puntos;
      mejor = r;
    }
  }
  return mejor?.id;
}

/// G142 · X6: fin de la ventana residual de Plan y Progreso
/// de un convertido: el fin REAL del Plus + 90 días, fijo
/// (decisión congelada H07; ni «en pausa» ni «revive»).
/// YUNQUE 1.42 (B-04): con el Plus REVOCADO no hay
/// residual que prometer — F11 del servidor cortó los
/// 90 días al quitar la cortesía (acceso, caducidad y
/// purga), así que la ficha no puede anunciar una ventana
/// que la app del cliente no abrirá.
@visibleForTesting
DateTime? finVentanaResidualPlus(DateTime? hasta,
    {String? estado}) {
  if (estado == 'revocado') return null;
  if (hasta == null) return null;
  // Suma de CALENDARIO (no Duration): cruzar el cambio de
  // hora no debe mover la hora de pared del vencimiento.
  return DateTime(hasta.year, hasta.month, hasta.day + 90,
      hasta.hour, hasta.minute, hasta.second);
}

class _InvitadoDetalleScreenState extends State<InvitadoDetalleScreen> {
  // 1.32 (H-B5-1): la misma costura de test que la lista —
  // sin ella el detalle no se puede probar con RPC simulada.
  final _svcReal = InvitadosService();
  InvitadosService get _svc => servicioInvitadosParaTest ?? _svcReal;
  bool _cargando = true;
  bool _actuando = false;
  String? _error;
  InvitadoDetalle? _d;
  ConversionInvitado? _local;
  // v1.12.0 (B3/B4): estado del convertido por el resolver (3
  // estados) + fecha de la baja si se conoce. D5: detalle en caché
  // con marca de frescura cuando no hay conexión.
  EstadoConvertido? _estadoConvertido;
  String? _eliminadoEn;
  bool _offlineCache = false;
  DateTime? _cacheAt;
  // 1.50 A9c-25: el último refresco de la ficha falló y se
  // mantiene lo pintado (caché o la carga anterior): aviso
  // discreto «sin actualizar» sin bloquear la pantalla.
  bool _sinActualizar = false;
  // 1.50 A9c-25: existencia LOCAL de la ficha del cliente
  // convertido (null = aún no comprobada): «Ver ficha»
  // solo se habilita con la ficha en este teléfono.
  bool? _fichaLocalExiste;
  // 1.23 (W7): visitas locales del invitado (ventana 30 días)
  // y el umbral de candidato vigente.
  int _visitas30 = 0;

  /// F2D-15 (075-12): el conteo de visitas ya cargó (o
  /// falló declarándose) — antes un fallo tragado pintaba
  /// el 0 como si fuera el conteo real.
  bool _visitasCargadas = false;
  bool _visitasError = false;
  int _umbralVisitas = umbralVisitasDefecto;
  String _claveVisitas = '';
  // 1.28 (M4-A1/R2M4-H8): registro de visita en curso.
  bool _registrandoVisita = false;
  // G-A-60: ya hay visita registrada hoy (solo avisa; el
  // conteo de dos el mismo día sigue siendo válido).
  bool _yaVisitoHoy = false;
  // 1.32 (H-B5-1): guarda de generación de la carga (la lista
  // ya la tenía; el detalle solo miraba mounted y una carga
  // vieja podía pintar sobre la nueva).
  int _cargaGen = 0;
  // 20×20 T4 · S04-80: época de la conversión local
  // FRESCA — la carga desde caché captura la época al
  // salir y solo publica su lectura si la época no se
  // movió; la vía fresca la avanza al publicar la suya
  // (reconciliada). Sin esto, ambas compartían solo la
  // generación de carga y la lectura de caché, iniciada
  // antes de reconciliar, aterrizaba después y resucitaba
  // la conversión anterior.
  int _localEpoch = 0;
  // G142 · D19·HD10: la línea de tiempo única va plegada a
  // los últimos 3 eventos hasta que se pide completa.
  bool _verHistorialCompleto = false;
  // G142 · EF2·D18: «Datos sincronizados» en cero va plegado
  // a una línea; las explicaciones viven en el desplegable.
  bool _syncExpandido = false;
  // G142 · D13: precio vigente del Plus desde los ajustes
  // locales (la misma fuente que Precios); solo se pinta
  // como DATO y solo sin Plus activo. null = sin fijar o sin
  // cargar: no se pinta nada (no se asume una cifra).
  double? _precioPlus;

  @override
  void initState() {
    super.initState();
    _cargar();
    unawaited(_cargarPrecioPlus());
  }

  /// G142 · D13: el precio del Plus se lee de los ajustes
  /// locales sincronizados (sin RPC nueva; el detalle del
  /// servidor no lo trae — hueco documentado en el informe).
  Future<void> _cargarPrecioPlus() async {
    try {
      final aj = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      final v = aj['precio_app_plus'];
      setState(() => _precioPlus =
          v is num ? v.toDouble() : double.tryParse('${v ?? ''}'));
    } catch (e) {
      // P-GES-48: sin precio no se pinta nada (no se inventa
      // una cifra), pero el fallo queda registrado.
      AppLog.error('invitados', 'precio_plus_ficha_fallo', d: '$e');
    }
  }

  Future<void> _cargar({bool verificar = true}) async {
    final gen = ++_cargaGen;
    setState(() {
      // F2D-12 (074-15): refrescar NO borra la ficha — con
      // datos ya pintados, la carga va en silencio y la
      // ficha (y su barra de acción) se quedan.
      _cargando = _d == null;
      _error = null;
    });
    // 1.32 (H-B5-2): como en la lista, el cierre de
    // conversiones va en segundo plano: su escritura de
    // confirmación (sin timeout a propósito) ya no espera en
    // el camino de pintado de la ficha del invitado.
    if (verificar) {
      unawaited(_verificarConversionesEnFondo(gen));
    }
    // 1.32 (H-B5-1): el detalle cacheado pinta en el primer
    // frame, en solo lectura con su marca de frescura (la
    // misma foto que el fallback del catch), y la RPC lo
    // sustituye al llegar. Antes la caché solo entraba tras
    // agotar el timeout de la RPC.
    var pintoCache = false;
    final cachePrevia = await _svc.leerDetalleCache(widget.invitadoId);
    if (!mounted || gen != _cargaGen) return;
    // F2D-12: en un REFRESCO (la ficha ya está pintada) la
    // caché no entra por piezas — pisaría tarjetas con la
    // foto vieja y haría saltar la pantalla; la RPC fresca
    // sustituye de una vez al llegar.
    if (cachePrevia != null && _d == null) {
      pintoCache = true;
      setState(() {
        _d = cachePrevia.detalle;
        _local = null;
        _estadoConvertido = null;
        _eliminadoEn = null;
        _offlineCache = true;
        _cacheAt = cachePrevia.cachedAt;
        _cargando = false;
        _error = null;
      });
      // 1.39 (Argón M6-03): la foto cacheada también trae
      // la conversión local del store y las visitas (dato
      // local): sin esto, «Reanudar inscripción» no
      // existía en la vista cacheada aunque la conversión
      // siguiera viva en el store.
      unawaited(
          _cargarLocalYVisitasCache(cachePrevia.detalle, gen));
    }
    try {
      final d = await _svc.detalle(widget.invitadoId);
      var local =
          await ConversionInvitadoStore().leer(widget.invitadoId);
      // G1(b): si este teléfono preparó la conversión y el
      // registro local se perdió (cierre entre la RPC y el
      // guardado), se adopta la preparación que ve el servidor.
      local ??= await _svc.adoptarConversionDelServidor(d);
      // G3: una preparación local cuyo lock venció (o que ya no
      // existe en el servidor) se cierra como cancelada: el
      // detalle no ofrecerá «Reanudar» con un uuid muerto y se
      // podrá preparar una conversión nueva.
      if (local != null) {
        local = await _svc.reconciliarPreparadaObsoleta(d, local);
      }
      // v1.12.0 (B3/B4): estado del convertido por el resolver.
      // El espejo de clientes puede traer la shell estado=
      // 'eliminado' (entonces se sella la baja en el registro
      // local) o no traer la fila (tombstone ya procesado: el
      // registro local es la única constancia que queda).
      EstadoConvertido? estadoConvertido;
      String? eliminadoEn;
      // 1.50 (A9c-16): el bloque del espejo de clientes y el
      // sellado va en su PROPIO try: si SQLite falla ahí, la ficha
      // fresca ya recibida se pinta igual (sin estado de convertido)
      // en vez de perderse por el catch principal.
      try {
        if (d.convertido && d.clienteId != null) {
          // 1.49 (A9c-02): la fila del cliente convertido se
          // lee POR ID (antes el espejo entero para una fila).
          final filasId = await LocalDb.instance
              .mirrorPorIds('clientes', [d.clienteId!]);
          Map<String, dynamic>? fila;
          for (final c in filasId) {
            if ('${c['id']}' == '${d.clienteId}') {
              fila = c;
              break;
            }
          }
          if (fila != null && '${fila['estado'] ?? ''}' == 'eliminado') {
            await LocalDb.instance
                .registrarClienteEliminadoVisto(d.clienteId!);
          }
          final fechas =
              await LocalDb.instance.fechasClientesEliminados();
          final fecha = fechas[d.clienteId];
          final res = resolverEstadoConvertido(
            conversionEnCurso: local != null &&
                (local.estado == EstadoConversion.preparada ||
                    local.estado == EstadoConversion.opEncolada),
            filaCliente: fila,
            enRegistroEliminados: fecha != null,
            fechaRegistroEliminados: fecha,
          );
          estadoConvertido = res.estado;
          eliminadoEn = res.eliminadoEn;
          // 1.50 A9c-25: la ficha existe localmente si su
          // fila está en el espejo de este teléfono.
          _fichaLocalExiste = fila != null;
        }
      } catch (e) {
        AppLog.error('invitados', 'espejo_detalle_fallo', d: '$e');
      }
      if (!mounted || gen != _cargaGen) return;
      setState(() {
        _d = d;
        // 20×20 T4 · S04-80: esta es la conversión
        // RECONCILIADA — la época avanza con su
        // publicación y toda lectura de caché aún en
        // vuelo queda invalidada.
        _localEpoch++;
        _local = local;
        _estadoConvertido = estadoConvertido;
        _eliminadoEn = eliminadoEn;
        _offlineCache = false;
        _cacheAt = null;
        _cargando = false;
        _sinActualizar = false;
      });
      // 1.23 (W7): conteo local de visitas (no bloquea la
      // ficha: se pinta cuando llega).
      _cargarVisitas(d);
    } catch (e) {
      if (!mounted || gen != _cargaGen) return;
      // 1.32 (H-B5-1): con la copia cacheada ya pintada en
      // solo lectura, el fallo al refrescar no tumba la
      // ficha: se queda la copia (el fallback de abajo
      // pintaría esa misma caché, tras el timeout).
      if (pintoCache) {
        // 1.50 A9c-25: la caché se mantiene pintada y el
        // fallo del refresco se dice en discreto.
        setState(() => _sinActualizar = true);
        return;
      }
      // F2D-12: refresco fallido con la ficha pintada — el
      // error va SOBRE los datos (aviso), no en su lugar.
      if (_d != null) {
        setState(() {
          _cargando = false;
          _sinActualizar = true;
        });
        _snack('No se pudo actualizar la ficha: se mantiene '
            'la última cargada.');
        return;
      }
      // v1.12.0 (D5): sin conexión, el detalle en caché se muestra
      // en SOLO LECTURA con su marca de frescura (nunca acciones).
      if (e is InvitadoError && e.codigo == 'RED') {
        final cache = await _svc.leerDetalleCache(widget.invitadoId);
        if (!mounted || gen != _cargaGen) return;
        if (cache != null) {
          setState(() {
            _d = cache.detalle;
            // 1.22 IG-05: el fallback offline limpia el estado
            // local de conversión (solo lectura de verdad: sin
            // una conversión local colgando de una carga vieja).
            _local = null;
            _estadoConvertido = null;
            _eliminadoEn = null;
            _offlineCache = true;
            _cacheAt = cache.cachedAt;
            _cargando = false;
            _error = null;
          });
          // 1.39 (Argón M6-03): …y acto seguido se lee la
          // conversión REAL del store (no la de una carga
          // vieja: el store, ahora): IG-05 limpiaba el
          // estado para no colgar datos de otra carga, pero
          // el efecto neto era que una conversión viva se
          // volvía invisible sin conexión y re-convertir
          // la pisaba. Las acciones siguen gated por
          // _offlineCache; reanudar solo procede si la
          // conversión nació offline (regla del build).
          unawaited(_cargarLocalYVisitasCache(cache.detalle, gen));
          return;
        }
      }
      setState(() {
        _error = e is InvitadoError
            ? e.mensaje
            : 'Sin conexión o error del servidor.';
        _cargando = false;
      });
    }
  }

  /// 1.32 (H-B5-2): el cierre de conversiones en SEGUNDO
  /// PLANO (ver _cargar): si confirma alguna, la ficha se
  /// recarga (sin re-verificar) para reflejar al convertido.
  Future<void> _verificarConversionesEnFondo(int gen) =>
      verificarConversionesEnFondoCompartido(
        svc: _svc,
        sigueVigente: () => mounted && gen == _cargaGen,
        recargar: () => _cargar(verificar: false),
      );

  /// 1.39 (Argón M6-03): en las rutas de CACHÉ del detalle,
  /// la conversión local se lee del store y las visitas se
  /// cargan — la ruta de éxito hacía ambas cosas y las de
  /// caché ninguna: la conversión durable quedaba
  /// invisible sin conexión (sin «Reanudar inscripción»)
  /// y el conteo de visitas no se pintaba.
  Future<void> _cargarLocalYVisitasCache(
      InvitadoDetalle d, int gen) async {
    // 20×20 T4 · S04-80: la época se captura AL SALIR —
    // si la vía fresca publica la suya (reconciliada)
    // mientras esta lectura viaja, la época se mueve y
    // esta lectura ya no pisa nada.
    final epoch = _localEpoch;
    ConversionInvitado? local;
    try {
      local = await ConversionInvitadoStore().leer(widget.invitadoId);
    } catch (e) {
      // 1.50 (A9c-29 · ADJ-150-11 acotada): fallback conservado
      // (sin conversión local visible), fallo registrado.
      AppLog.error('invitados', 'local_detalle_cache_fallo',
          d: '$e');
    }
    if (!mounted || gen != _cargaGen || epoch != _localEpoch) {
      return;
    }
    if (local != null) setState(() => _local = local);
    _cargarVisitas(d);
  }

  void _snack(String texto) {
    if (!mounted) return;
    mostrarSnack(context, texto);
  }

  Future<void> _whatsapp() async {
    final d = _d!;
    final num = normalizarTelefonoWaMe(d.telefono);
    if (num.isEmpty) {
      _snack('El teléfono del invitado no es válido para WhatsApp.');
      return;
    }
    // 1.36 H-B2 (136-701): el lanzamiento puede lanzar
    // (plataforma) además de devolver false — con captura
    // y snack, no excepción sin dueño (en el compartido).
    await abrirWhatsappInvitadoCompartido(
      d.telefono,
      tagLog: 'whatsapp_fallo',
      alFallo: () => _snack('No se pudo abrir WhatsApp.'),
    );
  }

  /// G142 · D14: llamar desde la propia fila del teléfono.
  Future<void> _llamar() async {
    final uri = uriLlamadaInvitado(_d?.telefono ?? '');
    if (uri == null) {
      _snack('El teléfono del invitado no es válido para llamar.');
      return;
    }
    await abrirLlamadaInvitadoCompartido(
      _d?.telefono ?? '',
      tagLog: 'llamar_fallo',
      alFallo: () => _snack('No se pudo abrir el marcador.'),
    );
  }

  /// G142 · D14: copiar el teléfono desde su propia fila.
  Future<void> _copiarTelefono() async {
    final tel = _d?.telefono ?? '';
    if (tel.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: tel));
    } catch (e) {
      // 1.50 (A9c-18): captura genérica con registro.
      AppLog.error('invitados', 'copiar_telefono_fallo', d: '$e');
      _snack('No se pudo copiar el teléfono.');
      return;
    }
    _snack('Teléfono copiado');
  }

  Future<void> _convertir() async {
    final d = _d!;
    // 1.35 (campo nº 14 de Clientes): la conversión es la
    // UNA acción que la caché de solo lectura sí permite —
    // el invitado confirma en persona en el gym y convertir
    // no puede esperar a que vuelva la conexión. Se prepara
    // local con los datos del detalle en caché, la
    // inscripción se encola como cualquier op y el acceso
    // a su app se crea al confirmarse la conversión ya con
    // red. El resto de acciones sigue en solo lectura.
    if (_offlineCache) {
      if (d.caducado) {
        _snack(
            'Este invitado está caducado: extiende su vida antes de convertirlo.');
        return;
      }
      // 1.50 (A9c-23): re-leer el store EN EL PUNTO DE USO,
      // como ya hace la lista: si vive una conversión
      // preparada/encolada, no se prepara otra encima (se
      // pisaba la viva y su UUID durable).
      final previa =
          await ConversionInvitadoStore().leer(widget.invitadoId);
      if (!mounted) return;
      if (previa != null &&
          (previa.estado == EstadoConversion.preparada ||
              previa.estado == EstadoConversion.opEncolada)) {
        setState(() => _local = previa);
        _snack('Ya hay una conversión preparada en este '
            'teléfono: reanúdala desde la ficha.');
        return;
      }
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Convertir sin conexión',
        mensaje: 'Se convierte ahora en este teléfono y el '
            'acceso a su app se crea cuando haya conexión.',
        aceptar: 'Convertir',
        cancelar: 'Ahora no',
        icono: Icons.person_add_rounded,
      );
      if (ok != true || !mounted) return;
      setState(() => _actuando = true);
      try {
        final datos = await _svc.prepararConversionLocal(d);
        if (!mounted) return;
        await Navigator.of(context).push(RutaIron(
          builder: (_) => InscribirScreen(conversion: datos),
        ));
        // El registro local manda ahora en la tarjeta de
        // conversión (la caché no lo traía): se relee para
        // pintar su estado real al volver del formulario.
        final local =
            await ConversionInvitadoStore().leer(widget.invitadoId);
        if (mounted) setState(() => _local = local);
      } on InvitadoError catch (e) {
        // 136-701: la rama offline no capturaba — el error
        // de la preparación local escapaba sin snack.
        _snack(e.mensaje);
      } catch (e) {
        AppLog.error('invitados', 'conversion_offline_fallo',
            d: '$e');
        _snack('No se pudo preparar la conversión sin '
            'conexión.');
      } finally {
        if (mounted) setState(() => _actuando = false);
      }
      return;
    }
    // AA3 F-I1: la RPC no rechaza al invitado caducado (calcula el
    // flag pero no lo usa como guarda); la vía prevista es extenderle
    // la vida primero. Corte local con mensaje claro.
    if (d.caducado) {
      _snack(
          'Este invitado está caducado: extiende su vida antes de convertirlo.');
      return;
    }
    setState(() => _actuando = true);
    try {
      final datos = await _svc.prepararConversion(d);
      if (!mounted) return;
      await Navigator.of(context).push(RutaIron(
        builder: (_) => InscribirScreen(conversion: datos),
      ));
      // 1.50 (A9c-17): al volver del formulario, la ficha pudo morir.
      if (!mounted) return;
      await _cargar();
    } on InvitadoError catch (e) {
      _snack(e.mensaje);
    } catch (e) {
      // 1.50 (A9c-18): captura genérica con registro.
      AppLog.error('invitados', 'conversion_fallo', d: '$e');
      _snack('No se pudo preparar la conversión.');
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }

  /// «Reanudar inscripción»: reabre Inscribir con el MISMO
  /// conversion_uuid durable (el formulario se cerró a mitad).
  Future<void> _reanudar() async {
    // Autoauditoría 1.22 #1 (2026-11-03): las guardias van
    // ANTES de desenvolver _d/_local. La propia IG-05 hizo
    // alcanzable el null: su fallback offline pone _local=null,
    // y con el orden anterior un _reanudar invocado en ese
    // estado reventaba con el force-unwrap en vez de mostrar
    // el snack de solo lectura (hoy el botón no se ofrece en
    // offline, pero la guarda no puede depender de eso).
    // (136-708) la conversión preparada NACIDA OFFLINE sí se
    // reanuda sin conexión (nació en este teléfono); el resto de
    // reanudaciones en modo caché sigue en solo lectura.
    final localPre = _local;
    if (_offlineCache &&
        !(localPre != null &&
            localPre.nacidaOffline &&
            localPre.estado == EstadoConversion.preparada)) {
      _snack('Sin conexión: el detalle está en solo lectura.');
      return;
    }
    final d = _d;
    final local = _local;
    if (d == null || local == null) {
      _snack('No hay una conversión preparada para reanudar.');
      return;
    }
    // 1.22 IG-05: las mismas guardias que _convertir (aquí
    // faltaban: se podía reanudar desde la caché de solo
    // lectura o con el invitado caducado).
    if (d.caducado) {
      _snack(
          'Este invitado está caducado: extiende su vida antes de reanudar la conversión.');
      return;
    }
    final datos = DatosConversionInvitado(
      invitadoId: d.id,
      conversionUuid: local.conversionUuid,
      nombre: d.nombre,
      telefono: d.telefono,
      fechaNac: d.fechaNac,
      carnet: d.carnet,
      medidas: d.mediciones,
      // (136-708) la marca de nacimiento offline viaja en la
      // reanudación: sin ella la op perdía la marca y la
      // verificación confirmaba con un uuid que el servidor no
      // conoce.
      nacidaOffline: local.nacidaOffline,
    );
    await Navigator.of(context).push(RutaIron(
      builder: (_) => InscribirScreen(conversion: datos),
    ));
    await _cargar();
  }

  Future<void> _cancelarConversion() async {
    final local = _local;
    if (local == null) return;
    // (136-699) cancelar una conversión del SERVIDOR exige red;
    // la nacida offline se cancela local y sí se permite.
    if (_offlineCache && !local.nacidaOffline) {
      _snack('Sin conexión: cancelar esta conversión necesita '
          'conexión. El detalle está en solo lectura.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Cancelar conversión',
        iconoTitulo: Icons.cancel_rounded,
        contenido: const Text(
            'Se cancela la preparación en el servidor y el '
            'invitado vuelve a estar activo normal. Podrás '
            'convertirlo de nuevo cuando quieras.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Volver')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColores.error,
                foregroundColor: Colors.white,
              ),
              child: const Text('Cancelar conversión')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _actuando = true);
    try {
      await _svc.cancelarConversion(local.conversionUuid,
          invitadoId: widget.invitadoId);
      _snack('Conversión cancelada');
      await _cargar();
    } on InvitadoError catch (e) {
      _snack(e.mensaje);
    } catch (e) {
      // 1.50 (A9c-18): captura genérica con registro.
      AppLog.error('invitados', 'cancelar_conversion_fallo',
          d: '$e');
      _snack('No se pudo cancelar la conversión.');
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }

  Future<void> _sincronizarAhora() async {
    setState(() => _actuando = true);
    try {
      await SyncEngine.instance.push();
      await _svc.verificarConversiones();
      await _cargar();
      // 1.31 (Yunque A): si la confirmación de la conversión
      // sigue pendiente por un fallo registrado, el aviso lo
      // dice con su motivo en vez de un genérico «revisada».
      final reg = await ConversionInvitadoStore()
          .leer(widget.invitadoId);
      if (!mounted) return;
      if (confirmacionConversionPendiente(reg)) {
        _snack('La conversión sigue pendiente de confirmar: '
            '${reg!.errorConfirmacion}');
      } else {
        _snack('Sincronización revisada');
      }
    } catch (e) {
      // 136-701: el push/verificación sin captura dejaba
      // el fallo mudo (solo el finally limpiaba el estado).
      AppLog.error('invitados', 'sincronizar_fallo', d: '$e');
      _snack('No se pudo sincronizar ahora.');
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }

  /// 1.25 T119 (F3-20): barra de acción fija del detalle.
  /// Lote 1.35 (SL-1 · G12-3): ya no lleva WhatsApp ni
  /// Convertir (duplicaban la tarjeta de acciones y la de
  /// conversión); solo «Reanudar inscripción» cuando una
  /// conversión quedó preparada (T87).
  Widget? _barraAccionesDetalle() {
    final d = _d;
    // F2D-12: la barra de acción fija está presente
    // también durante un refresco (solo falta sin ficha).
    if (d == null) return null;
    final reanudar = reanudarPara(
        local: _local, enServidor: d.conversionPreparada);
    // Lote 1.35 (SL-1 · G12-3, VIS aprobada por Jc): la barra
    // REPETÍA WhatsApp y Convertir, que ya viven en la
    // tarjeta de acciones y en la tarjeta de conversión —
    // tres superficies para las mismas dos acciones. Queda
    // UNA superficie por acción: Convertir en su tarjeta y
    // WhatsApp en la de acciones. La barra conserva solo
    // «Reanudar inscripción» (1.25 T87), la acción del
    // momento cuando una conversión quedó preparada, que no
    // duplica a ninguna de las dos.
    // (136-708) en modo caché solo se ofrece reanudar la
    // conversión nacida offline (la única reanudable sin red).
    final puedeReanudar =
        reanudar == ReanudarConversion.abrirInscribir &&
            (!_offlineCache || (_local?.nacidaOffline ?? false));
    if (!puedeReanudar) {
      return null;
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
        child: Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow_rounded,
                    size: 18),
                label: Text('Reanudar inscripción',
            maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
                onPressed: _actuando ? null : _reanudar,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // G142 · D16: el nombre manda en la cabecera (como en
      // la ficha del cliente); antes de cargar, el título
      // genérico.
      appBar: appBarIron( _d?.nombre ?? 'Ficha del invitado'),
      body: Column(
        children: [
          // F2D-01: con la ficha servida desde la caché
          // offline, la banda de la propia ficha es la ÚNICA
          // superficie que dice la conexión; el SyncBanner
          // no se apila sobre ella.
          if (!_offlineCache) const SyncBanner(compact: true),
          // 1.50 A9c-25: aviso discreto de ficha sin
          // actualizar (se mantiene lo último cargado).
          if (_sinActualizar && _d != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, 0),
              child: Text('Sin actualizar: se muestra lo último cargado.',
                  style: AppTexto.metadato),
            ),
          // v1.12.0 (G3): entrada suave transversal.
          Expanded(child: FadeEntrada(child: _cuerpo())),
        ],
      ),
      bottomNavigationBar: _barraAccionesDetalle(),
    );
  }

  Widget _cuerpo() {
    // F2D-12: el spinner a pantalla completa es solo de
    // la PRIMERA carga (sin ficha que conservar).
    if (_cargando && _d == null) {
      return const Center(
          child: CircularProgressIndicator(color: AppColores.naranja));
    }
    if (_error != null || _d == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded,
                  size: 40, color: AppColores.alerta),
              const SizedBox(height: AppEspacio.md),
              Text(_error ?? 'Sin datos', textAlign: TextAlign.center),
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                  texto: 'Reintentar',
                  icono: Icons.refresh_rounded,
                  onPressed: _cargar),
            ],
          ),
        ),
      );
    }
    final d = _d!;
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          // v1.12.0 (D5): caché en solo lectura con su frescura.
          if (_offlineCache)
            Container(
              padding: const EdgeInsets.all(AppEspacio.md),
              margin: const EdgeInsets.only(bottom: AppEspacio.md),
              decoration: BoxDecoration(
                color: AppColores.alerta.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadio.md),
              ),
              child: Text(
                // F2D-01: la misma banda que la lista, con
                // el texto único sin contradicción.
                textoBandaOfflineInvitados(_cacheAt),
                style: AppTexto.cuerpo.copyWith(
                    fontWeight: FontWeight.w600),
              ),
            ),
          // 1.44 (Invitados V3 §7.1): el orden de la ficha
          // es el de la propuesta — Datos → Reporte
          // pendiente → Convertir → Visitas → Plus → Sus
          // medidas → Línea de tiempo → Acciones → Acceso y
          // cuenta. Convertir sube (es la acción principal
          // de la pantalla; vivía quinta) y el reporte
          // pendiente sale de la línea de tiempo a bloque
          // propio, segundo.
          _tarjetaDatos(d),
          // P-GES-48: TODOS los reportes pendientes de la
          // ficha, cada uno en su tarjeta y decidible (antes
          // solo se pintaba el primero y el resto quedaba
          // invisible hasta entrar a la bandeja).
          // 1.49 (A9c-04): la línea de tiempo se calcula
          // UNA vez por build de la ficha (antes tres:
          // reportesPendientesDe, la guarda de la tarjeta
          // y la propia tarjeta, cada una re-ordenando y
          // re-formateando el historial entero).
          for (final reporte in _eventosLinea(d)
              .where((e) => e.esReportePendiente)) ...[
            const SizedBox(height: AppEspacio.md),
            _tarjetaReportePendiente(reporte),
          ],
          const SizedBox(height: AppEspacio.md),
          _tarjetaConversion(d),
          if (!d.convertido) ...[
            const SizedBox(height: AppEspacio.md),
            _tarjetaVisitas(d),
          ],
          if (d.plus != null) ...[
            const SizedBox(height: AppEspacio.md),
            _tarjetaPlus(d),
          ],
          const SizedBox(height: AppEspacio.md),
          _tarjetaSync(d),
          // G142 · D19: UNA línea de tiempo (historial del
          // Plus + acciones del equipo, sin duplicados ni
          // visitas) en vez de las dos tarjetas de antes.
          // 1.44: el reporte pendiente ya no se pinta aquí
          // (vive en su bloque, arriba).
          if (_eventosLinea(d)
              .where((e) => !e.esReportePendiente)
              .isNotEmpty) ...[
            const SizedBox(height: AppEspacio.md),
            _tarjetaLineaTiempo(d, eventosYa: _eventosLinea(d)),
          ],
          // G142 · D14: sin WhatsApp en Acciones, la tarjeta
          // solo vive si queda una acción (Extender vida,
          // que no aplica a un convertido).
          // 1.44 (V3 §8.2): en modo CACHÉ la tarjeta Acciones
          // se oculta ENTERA — sus acciones encolan ops que
          // la banda promete que no salen; prometer
          // «inscribirlo» y pintar «Dar más días» a la vez
          // era la contradicción que la §8.2 cierra.
          if (!d.convertido && !_offlineCache) ...[
            const SizedBox(height: AppEspacio.md),
            _tarjetaAcciones(d),
          ],
          // v1.12.0 (D6): tarjeta separada del dueño. El gate exterior
          // incluye admins: Ajustar acceso es de admin (no solo del
          // dueño); Eliminar sigue gated por isOwner dentro.
          // 20×20 T4 · S04-85: en modo CACHÉ la tarjeta se
          // oculta entera, como Acciones (§8.2) — sus dos
          // acciones son escritura sin vía offline y sus
          // handlers ya se negaban tras el toque; la
          // presentación no promete lo que la banda veda.
          if ((AuthService().isOwner || AuthService().isAdmin) &&
              !d.convertido &&
              !_offlineCache) ...[
            const SizedBox(height: AppEspacio.md),
            _tarjetaAccionesDueno(d),
          ],
        ],
      ),
    );
  }

  Widget _tarjetaDatos(InvitadoDetalle d) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // G142 · D16·D17·EF3: el nombre manda en la cabecera
          // de la tarjeta y el estado va como CHIP junto a él;
          // desaparece la fila «Estado» sin icono.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.person_rounded,
                  color: AppColores.textoSecundario(context)),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                  child: Text(d.nombre, style: AppTexto.titulo)),
              const SizedBox(width: AppEspacio.sm),
              _chip(_estadoLegibleInvitado(d.estado),
                  // F2D-15 (075-06): chip y fila «Caduca» con
                  // la MISMA prioridad — convertido manda
                  // sobre caducado en los dos sitios.
                  d.convertido
                      ? AppColores.exitoOscuro
                      : d.caducado
                          ? AppColores.error
                          : AppColores.infoOscuro),
            ],
          ),
          const SizedBox(height: AppEspacio.xs),
          // G142 · F9: fuera el aviso permanente «teléfono no
          // verificado» (un chip que nunca se puede quitar);
          // queda la explicación.
          // v1.12.0 (D1): texto aprobado por Jc (letra pequeña).
          const Text(
            'Esta cuenta de invitado no está asociada a una '
            'inscripción del gym.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: AppEspacio.sm),
          // G142 · D14·HD2: el teléfono es accionable EN su
          // fila — WhatsApp, llamar y copiar viven SOLO aquí
          // (fuera el botón de la tarjeta Acciones).
          // F2D-14 (075-04): las etiquetas de dato van sin
          // emoji — texto llano en la columna de la casa.
          _linea('Teléfono', d.telefono),
          // F2D-11 (075-02/075-03): las acciones del
          // teléfono van EN su fila, a 48 dp y con peso por
          // intención — contactar (WhatsApp/Llamar) en
          // botón con borde; copiar, discreto.
          Wrap(
            spacing: AppEspacio.xs,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.chat_rounded, size: 18),
                label: const Text('WhatsApp'),
                onPressed: _whatsapp,
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.call_rounded, size: 18),
                label: const Text('Llamar'),
                onPressed: _llamar,
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copiar'),
                onPressed: _copiarTelefono,
              ),
            ],
          ),
          // G142 · D15: nacimiento con la edad calculada.
          if (d.fechaNac != null)
            _linea('Nacimiento',
                textoNacimientoConEdad(d.fechaNac, ahoraHabana())),
          // F2D-15 (075-05): sin carnet, la fila no se
          // pinta — fuera las filas con cero datos.
          if (d.carnet != null) _linea('Carnet', d.carnet!),
          // Ronda 3-9 #9: aviso si el carnet existe pero no tiene
          // 11 dígitos o su fecha AAMMDD no es real (no bloquea).
          if (d.carnet != null && !validarCarnetInvitado11(d.carnet))
            // F2D-14 (075-11): un solo tratamiento por clase
            // de aviso — icono + color semántico + peso,
            // como los demás avisos de la ficha.
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 16, color: AppColores.alertaOscuro),
                  const SizedBox(width: AppEspacio.xs),
                  Expanded(
                    child: Text(
                      'Carnet inválido: debe tener 11 dígitos y '
                      'una fecha real.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaOscuro,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          _linea('Registrado', fechaAbsoluta(d.creadoEn)),
          // G142 · EF4: «Caduca» solo enseña la fecha, sin hora.
          _linea(
              'Caduca',
              d.convertido
                  ? 'ya convertido'
                  : '${fmtFecha(d.caducaEn?.toIso8601String())}${d.caducado ? ' (caducado)' : ''}'),
          // G142 · F19 ampliado (ficha): el aviso de teléfono
          // compartido con un cliente ya vivía aquí; se queda.
          if (d.telefonoYaCliente)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_rounded,
                      size: 16, color: AppColores.infoOscuro),
                  const SizedBox(width: AppEspacio.xs),
                  Expanded(
                    child: Text(
                      'Este teléfono también es de un cliente. '
                      'El Plus y las acciones aplican solo a '
                      'la cuenta de invitado.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.infoOscuro,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _linea(String etiqueta, String valor) =>
      lineaEtiquetaValorInvitado(etiqueta, valor);

  /// Ajuste 5 de Argón: lo sincronizado se ve ANTES de convertir;
  /// lo que siga en el teléfono del invitado se pierde al revocar.
  Widget _tarjetaSync(InvitadoDetalle d) {
    // G142 · EF2·D18: en cero (sin medidas y contador en 0)
    // la tarjeta se pliega a UNA línea; las explicaciones
    // viven dentro del desplegable, no permanentes.
    final enCero = d.mediciones.isEmpty && d.medicionesSincronizadas == 0;
    if (enCero && !_syncExpandido) {
      return Tarjeta(
        child: InkWell(
          onTap: () => setState(() => _syncExpandido = true),
          child: Row(
            children: [
              Icon(Icons.sync_rounded,
                  color: AppColores.textoSecundario(context)),
              const SizedBox(width: AppEspacio.sm),
              const Expanded(
                child: Text(
                    'Sus medidas y datos · Aún no ha sincronizado medidas',
                    style: AppTexto.cuerpo),
              ),
              const Icon(Icons.expand_more_rounded),
            ],
          ),
        ),
      );
    }
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sync_rounded, color: AppColores.textoSecundario(context)),
              SizedBox(width: AppEspacio.sm),
              Text('Sus medidas y datos', style: AppTexto.subtitulo),
              if (enCero) ...[
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.expand_less_rounded),
                  tooltip: 'Plegar',
                  onPressed: () =>
                      setState(() => _syncExpandido = false),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          // F2D-07: fuera el anglicismo «sync» de las
          // filas visibles. F2D-15 (075-05): sin sync, la
          // fila no se pinta con un «—»; y el contador de
          // medidas no se pinta en cero (la línea plegada
          // ya lo dice).
          if (d.ultimaSync != null)
            _linea('Última sincronización', hace(d.ultimaSync)),
          if (d.medicionesSincronizadas > 0)
            _linea('Medidas sincronizadas',
                '${d.medicionesSincronizadas}'),
          if (d.mediciones.isEmpty)
            const Text(
              'Aún no ha sincronizado medidas.',
              style: AppTexto.secundario,
            )
          else
            for (final m in d.mediciones) ...[
              const Divider(height: 16),
              _linea(fmtFecha(m.fecha),
                  m.resumen.isEmpty ? 'medida registrada' : m.resumen),
              if (_detalleMedida(m).isNotEmpty)
                Text(_detalleMedida(m), style: AppTexto.secundario),
              if (m.notas != null && m.notas!.isNotEmpty)
                Text('«${m.notas}»', style: AppTexto.secundario),
            ],
          const SizedBox(height: AppEspacio.sm),
          const Text(
            'Medidas autodeclaradas por el invitado en su app. '
            'Al convertirlo, su acceso de invitado se revoca: las '
            'medidas que aún estén en su teléfono SIN sincronizar '
            'se pierden.',
            style: AppTexto.secundario,
          ),
          // v1.12.0 (D3): solo lectura — el entrenador NO escribe
          // medidas aquí (D4 queda diferido a la 1.13.0).
          const SizedBox(height: AppEspacio.xs),
          const Text(
            'Las medidas se consultan aquí; no se editan '
            'desde Gestión.',
            style: AppTexto.secundario,
          ),
        ],
      ),
    );
  }

  String _detalleMedida(MedidaInvitado m) {
    final p = <String>[];
    if (m.pechoCm != null) p.add('pecho ${_n(m.pechoCm!)}');
    if (m.brazoCm != null) p.add('brazo ${_n(m.brazoCm!)}');
    if (m.cinturaCm != null) p.add('cintura ${_n(m.cinturaCm!)}');
    if (m.caderaCm != null) p.add('cadera ${_n(m.caderaCm!)}');
    if (m.musloCm != null) p.add('muslo ${_n(m.musloCm!)}');
    return p.isEmpty ? '' : '${p.join(' · ')} cm';
  }

  Widget _tarjetaConversion(InvitadoDetalle d) {
    if (d.convertido) {
      return Tarjeta(
        color: AppColores.exito.withValues(alpha: 0.10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.verified_rounded,
                    color: AppColores.exitoOscuro),
                SizedBox(width: AppEspacio.sm),
                Text('Ya es cliente', style: AppTexto.subtitulo),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Convertido ${d.convertidoEn != null ? fechaAbsoluta(d.convertidoEn) : ''}.',
              style: AppTexto.cuerpo,
            ),
            // 1.40 (conversión automática): la conversión la
            // hizo el sistema al inscribirlo el staff con su
            // mismo teléfono (origen 'auto_inscripcion'), no
            // la vía manual de esta ficha.
            if (d.autoConvertido) ...[
              const SizedBox(height: AppEspacio.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: _chip('🤖 Auto-convertido',
                    AppColores.infoOscuro),
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Su cuenta subió a cliente sola cuando el '
                'equipo lo inscribió con este mismo número de '
                'teléfono.',
                style: AppTexto.secundario,
              ),
            ],
            if (_estadoConvertido == EstadoConvertido.eliminado) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                'El cliente vinculado fue eliminado.'
                '${_eliminadoEn != null ? ' (baja registrada el ${fechaAbsoluta(parseFecha(_eliminadoEn))})' : ''}',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.error, fontWeight: FontWeight.w600),
              ),
            ],
            if (_estadoConvertido ==
                EstadoConvertido.sincronizandoFicha) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Convertido (sincronizando ficha...): el cliente '
                'existe pero su ficha aún no baja a este teléfono.',
                style: AppTexto.secundario,
              ),
            ],
            if (_local?.resultadoMedidas != null) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(_local!.resultadoMedidas!.texto,
                  style: AppTexto.secundario),
            ],
            // Ver ficha solo si el cliente está activo en este
            // teléfono (eliminado → sin enlace roto; sincronizando
            // o en curso → la ficha aún no está aquí).
            if (d.clienteId != null &&
                // 1.50 A9c-25: sin la ficha en el espejo
                // local no se ofrece el salto (enlace roto).
                _fichaLocalExiste != false &&
                _estadoConvertido != EstadoConvertido.eliminado &&
                _estadoConvertido !=
                    EstadoConvertido.sincronizandoFicha &&
                _estadoConvertido != EstadoConvertido.enCurso) ...[
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                texto: 'Ver ficha del cliente',
                icono: Icons.badge_rounded,
                onPressed: () => Navigator.of(context).push(
                  RutaIron(
                      builder: (_) =>
                          FichaScreen(clienteId: d.clienteId!)),
                ),
              ),
            ],
          ],
        ),
      );
    }

    final reanudar = reanudarPara(
        local: _local, enServidor: d.conversionPreparada);
    switch (reanudar) {
      case ReanudarConversion.abrirInscribir:
        return Tarjeta(
          color: AppColores.info.withValues(alpha: 0.10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.swap_horiz_rounded,
                      color: AppColores.infoOscuro),
                  SizedBox(width: AppEspacio.sm),
                  Text('Conversión preparada',
                      style: AppTexto.subtitulo),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'La inscripción quedó a mitad en este teléfono. '
                'Reanúdala con el mismo registro preparado: no se '
                'duplica.',
                style: AppTexto.cuerpo,
              ),
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                texto: 'Reanudar inscripción',
                icono: Icons.play_arrow_rounded,
                // 20×20 T4 · S04-85: en caché solo se
                // ofrece accionable lo que el handler
                // aceptaría — reanudar exige la conversión
                // nacida offline (136-708).
                onPressed: (_actuando ||
                        (_offlineCache &&
                            !(_local?.nacidaOffline ?? false)))
                    ? null
                    : _reanudar,
              ),
              const SizedBox(height: AppEspacio.sm),
              OutlinedButton.icon(
                icon: const Icon(Icons.cancel_rounded),
                label: const Text('Cancelar conversión'),
                // 20×20 T4 · S04-85: cancelar en caché
                // solo la nacida offline (136-699).
                onPressed: (_actuando ||
                        (_offlineCache &&
                            !(_local?.nacidaOffline ?? false)))
                    ? null
                    : _cancelarConversion,
              ),
            ],
          ),
        );
      case ReanudarConversion.esperandoSync:
        return Tarjeta(
          color: AppColores.alerta.withValues(alpha: 0.10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.cloud_upload_rounded,
                      color: AppColores.alertaOscuro),
                  SizedBox(width: AppEspacio.sm),
                  Text('Inscripción guardada',
                      style: AppTexto.subtitulo),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'La inscripción ya se guardó en este teléfono y '
                'está esperando sincronizarse. Al subirse, la '
                'conversión se confirma sola y aquí verás el '
                'resultado de las medidas.',
                style: AppTexto.cuerpo,
              ),
              // 1.31 (Yunque A): la confirmación en el servidor
              // ya se intentó y FALLÓ (el mensaje quedó
              // guardado): se enseña aquí, con el motivo, junto
              // al reintento de abajo.
              if (confirmacionConversionPendiente(_local)) ...[
                const SizedBox(height: AppEspacio.sm),
                Text(
                  '⚠ Conversión pendiente de confirmar',
                  style: AppTexto.cuerpo.copyWith(
                      color: AppColores.error,
                      fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppEspacio.xs),
                Text(
                  'El cliente ya se creó, pero la confirmación '
                  'en el servidor falló: '
                  '${_local!.errorConfirmacion} En su app aún '
                  'no aparece como cliente. Reinténtalo con el '
                  'botón de abajo.',
                  style: AppTexto.cuerpo,
                ),
              ],
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                texto: 'Sincronizar / verificar ahora',
                icono: Icons.sync_rounded,
                // 20×20 T4 · S04-85: en caché (la red
                // acaba de fallar) sincronizar no puede
                // cumplir: se pinta deshabilitado, no
                // accionable.
                onPressed:
                    (_actuando || _offlineCache) ? null : _sincronizarAhora,
              ),
            ],
          ),
        );
      case ReanudarConversion.verResultado:
        return Tarjeta(
          color: AppColores.exito.withValues(alpha: 0.10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.verified_rounded,
                      color: AppColores.exitoOscuro),
                  SizedBox(width: AppEspacio.sm),
                  Text('Conversión confirmada',
                      style: AppTexto.subtitulo),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              if (_local?.resultadoMedidas != null)
                Text(_local!.resultadoMedidas!.texto,
                    style: AppTexto.cuerpo)
              else
                const Text('El invitado ya es cliente.',
                    style: AppTexto.cuerpo),
            ],
          ),
        );
      case ReanudarConversion.revisarFallo:
        return Tarjeta(
          color: AppColores.error.withValues(alpha: 0.10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.error_outline_rounded,
                      color: AppColores.errorOscuro),
                  SizedBox(width: AppEspacio.sm),
                  Text('La inscripción fue rechazada',
                      style: AppTexto.subtitulo),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'El servidor rechazó la operación de inscripción '
                '(revisa la cola de operaciones para el motivo). '
                'Cancela esta conversión para poder intentarlo de '
                'nuevo.',
                style: AppTexto.cuerpo,
              ),
              const SizedBox(height: AppEspacio.md),
              OutlinedButton.icon(
                icon: const Icon(Icons.cancel_rounded),
                label: const Text('Cancelar conversión'),
                // 20×20 T4 · S04-85: como en la tarjeta de
                // preparada — en caché, solo la nacida
                // offline se puede cancelar.
                onPressed: (_actuando ||
                        (_offlineCache &&
                            !(_local?.nacidaOffline ?? false)))
                    ? null
                    : _cancelarConversion,
              ),
            ],
          ),
        );
      case ReanudarConversion.ninguna:
        final enSrv = d.conversionPreparada;
        return Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.swap_horiz_rounded,
                      color: AppColores.textoSecundario(context)),
                  SizedBox(width: AppEspacio.sm),
                  Text('Convertir en cliente',
                      style: AppTexto.subtitulo),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              // F2D-13 (075-01/075-10): la acción principal
              // va ANTES de los párrafos procedimentales (no
              // enterrada tras ellos), y con un bloqueo
              // vigente NO invita a convertir: se deshabilita
              // y la explicación dice la salida válida.
              BotonPrimario(
                texto: 'Convertir en cliente',
                icono: Icons.person_add_rounded,
                onPressed: (_actuando || (enSrv?.lockVigente ?? false))
                    ? null
                    : _convertir,
              ),
              if (enSrv?.lockVigente ?? false) ...[
                const SizedBox(height: AppEspacio.xs),
                const Text(
                  'No disponible mientras dure el bloqueo: '
                  'termina la conversión en el teléfono que '
                  'la preparó o espera a que venza.',
                  style: AppTexto.secundario,
                ),
              ],
              const SizedBox(height: AppEspacio.sm),
              if (enSrv != null)
                Text(
                  enSrv.lockVigente
                      ? 'Hay una conversión preparada'
                          '${enSrv.preparadaPor != null ? ' por ${enSrv.preparadaPor}' : ''} '
                          'con bloqueo hasta '
                          '${enSrv.expiraLockEn != null ? fechaAbsoluta(enSrv.expiraLockEn) : '—'}. '
                          'Si la preparaste tú en otro teléfono, termínala allá; '
                          'si intentas convertir ahora, el servidor lo rechazará '
                          'hasta que venza el bloqueo.'
                      : 'Hubo una conversión preparada cuyo bloqueo '
                          'ya venció: al convertir se emitirá una nueva.',
                  style: AppTexto.cuerpo,
                )
              else
                const Text(
                  'Abre la inscripción pre-llenada con sus datos. '
                  'Al sincronizarse, el invitado pasa a cliente y '
                  'sus medidas sincronizadas se envían al servidor '
                  'para verificarlas: se importan solo las que el '
                  'servidor confirme como suyas, y el resultado se '
                  'verá al confirmarse la conversión.',
                  style: AppTexto.cuerpo,
                ),
              // G142 · ND1 (decisión congelada H07): el texto
              // de convertir dice la verdad del residual —
              // conserva Plan y Progreso hasta 90 días después
              // del fin de su Plus, fijo; ni «en pausa» ni
              // «revive».
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Si tiene Plus, al convertirse lo conserva como '
                'cliente hasta su fin, y su Plan y su Progreso '
                'siguen abiertos hasta 90 días después del fin '
                'de su Plus.',
                style: AppTexto.secundario,
              ),
            ],
          ),
        );
    }
  }

  // ------------------------------------------------------------------
  // 1.23 (W7): visitas del invitado — registro mínimo local.
  // ------------------------------------------------------------------

  Future<void> _cargarVisitas(InvitadoDetalle d) async {
    final clave = claveIdentidadInvitado(
        carnet: d.carnet, telefono: d.telefono, nombre: d.nombre);
    var conteo = 0;
    var umbral = umbralVisitasDefecto;
    var yaHoy = false;
    var fallo = false;
    try {
      if (clave.isNotEmpty) {
        conteo = await conteoVisitasInvitado(clave);
        yaHoy = await yaVisitoHoyInvitado(clave);
      }
      umbral = await umbralVisitasInvitado();
    } catch (_) {
      // F2D-15 (075-12): el fallo se DECLARA — no se traga
      // pintando un cero como conteo real.
      fallo = true;
    }
    if (!mounted) return;
    setState(() {
      _claveVisitas = clave;
      _visitas30 = conteo;
      _umbralVisitas = umbral;
      _yaVisitoHoy = yaHoy;
      _visitasCargadas = true;
      _visitasError = fallo;
    });
  }

  Future<void> _registrarVisita() async {
    final d = _d;
    if (d == null || _claveVisitas.isEmpty || _offlineCache) return;
    // 1.28 (M4-A1/R2M4-H8): guarda síncrona anti-doble-toque
    // (dos toques contaban dos visitas) y el id viaja CRUDO:
    // es un UUID; el int.tryParse anterior lo dejaba en null
    // y la visita quedaba sin ficha.
    if (_registrandoVisita) return;
    // G-A-60: si ya visitó hoy, la segunda visita del día
    // se confirma expresamente (contará como una más: la
    // decisión de conteo no cambia, solo deja de ser un
    // toque ciego).
    if (_yaVisitoHoy) {
      final otra = await DialogoApp.confirmar(
        context,
        titulo: 'Ya vino hoy',
        mensaje: 'Ya registraste su visita hoy. ¿Registrar '
            'otra visita el mismo día? Contará como una '
            'visita más.',
        aceptar: 'Registrar otra',
      );
      if (otra != true || !mounted) return;
    }
    _registrandoVisita = true;
    int n;
    try {
      n = await registrarVisitaInvitadoAhora(
        clave: _claveVisitas,
        invitadoId: d.id,
        nombre: d.nombre,
      );
    } catch (e) {
      // 1.50 (A9c-18): el fallo se registra y se avisa, no escapa.
      AppLog.error('invitados', 'registrar_visita_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo registrar la visita.',
            significado: SignificadoChip.error);
      }
      return;
    } finally {
      _registrandoVisita = false;
    }
    if (!mounted) return;
    setState(() {
      _visitas30 = n;
      _yaVisitoHoy = true;
      // 1.50 (A9c-32): el registro con éxito trae el conteo
      // REAL: la tarjeta sale del estado de error/carga en
      // el acto, no al recargar la ficha.
      _visitasCargadas = true;
      _visitasError = false;
    });
    // 1.24 Bloque 5 (B-12): por el helper de la casa, no una
    // barra cruda que flotaba sobre la pantalla siguiente.
    mostrarSnack(
        context,
        n >= _umbralVisitas
            ? 'Visita registrada. Ya suma $n en 30 días: es '
                'candidato a cliente.'
            : 'Visita registrada ($n en 30 días en este teléfono).',
        significado: SignificadoChip.exito);
  }

  Widget _tarjetaVisitas(InvitadoDetalle d) {
    // F2D-15 (075-12): candidato solo con el conteo
    // CARGADO de verdad (ni en vuelo ni fallido).
    final candidato = _visitasCargadas &&
        !_visitasError &&
        _claveVisitas.isNotEmpty &&
        _visitas30 >= _umbralVisitas;
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.directions_walk_rounded,
                  color: AppColores.textoSecundario(context)),
              const SizedBox(width: AppEspacio.sm),
              const Text('Visitas', style: AppTexto.subtitulo),
              const Spacer(),
              if (candidato)
                // F2D-14 (075-13): el chip de la casa
                // (_chip/ChipEstado), como en la lista —
                // fuera el Container hecho a mano con el
                // verde claro que no usa el resto.
                _chip('Listo para inscribirse',
                    AppColores.exitoOscuro),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(
            // F2D-15 (075-12): sin cargar o con fallo, el
            // conteo se dice como lo que es — nunca un cero
            // pintado como real.
            !_visitasCargadas
                ? 'Cargando el conteo de visitas…'
                : _visitasError
                    ? 'No se pudo cargar el conteo de visitas.'
                    : _claveVisitas.isEmpty
                        ? 'Sin carnet, teléfono ni nombre '
                            'utilizables: no se puede llevar su '
                            'conteo de visitas.'
                        : '$_visitas30 visita(s) en los últimos '
                            '$diasVentanaVisitas días en este '
                            'teléfono (el conteo no viaja entre '
                            'teléfonos). El umbral de candidato '
                            'es $_umbralVisitas.',
            style: AppTexto.cuerpo,
          ),
          // F2D-15 (075-20): el modo solo lectura por caché
          // se señaliza igual en toda la ficha — también
          // aquí, donde el botón desaparece.
          if (_offlineCache) ...[
            const SizedBox(height: AppEspacio.sm),
            const Text(
              'Solo lectura (copia guardada): registrar '
              'visitas espera a que vuelva la conexión.',
              style: AppTexto.secundario,
            ),
          ],
          if (_claveVisitas.isNotEmpty && !_offlineCache) ...[
            // G-A-60: aviso visible de que hoy ya vino
            // (antes solo se veía el total de 30 días).
            if (_yaVisitoHoy) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                'Ya registraste su visita hoy.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.alertaTexto(context)),
              ),
            ],
            const SizedBox(height: AppEspacio.md),
            BotonSecundario(
              texto: 'Registrar visita',
              icono: Icons.how_to_reg_rounded,
              // 1.28 (M4-A1/R2M4-H8): deshabilitado mientras
              // el registro anterior sigue en curso.
              onPressed: _registrandoVisita ? null : _registrarVisita,
            ),
          ],
        ],
      ),
    );
  }

  /// v1.8.0 — Bloque Plus del detalle (diseño §5.4): estado con
  /// su nombre (revocado ≠ vencido, G5), origen e historial.
  /// Las acciones son del dueño (dinero) y van por la MISMA RPC
  /// de lote con un array de 1.
  Widget _tarjetaPlus(InvitadoDetalle d) {
    final p = d.plus!;
    final esDueno = AuthService().isOwner;
    // 1.22 IG-02: con una conversión en curso, los botones
    // Plus quedan bloqueados (el mismo criterio que ya
    // bloquea Eliminar: eliminarInvitadoBloqueado). Extender
    // vida NO se bloquea (vive en la tarjeta de Acciones).
    final plusBloqueado = eliminarInvitadoBloqueado(
        local: _local, enServidor: d.conversionPreparada);
    // G142 · D20: el estado del Plus se ESTRUCTURA, no se
    // narra en una frase corrida: estado en su línea, fecha
    // y días en la siguiente, y el origen como chip.
    final textoEstado = switch (p.estado) {
      'activo' => 'Activo',
      'vencido' => 'Vencido',
      'revocado' => 'Revocado (lo quitó el dueño; no venció solo)',
      _ => 'Sin Plus',
    };
    // F2D-15 (075-14): el estado del Plus se codifica por
    // color, como el resto de tarjetas de la ficha.
    final colorEstado = switch (p.estado) {
      'activo' => AppColores.doradoPlusDe(context),
      'vencido' => AppColores.alertaOscuro,
      'revocado' => AppColores.error,
      _ => AppColores.textoSecundario(context),
    };
    final finResidual =
        finVentanaResidualPlus(p.hasta, estado: p.estado);
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // F2D-15 (075-14): la tarjeta Plus lleva la
          // cabecera de la casa — icono inicial, como sus
          // hermanas de la ficha.
          Row(
            children: [
              Icon(Icons.workspace_premium_rounded,
                  color: AppColores.doradoPlusDe(context)),
              const SizedBox(width: AppEspacio.sm),
              const Text('Invitado Plus', style: AppTexto.subtitulo),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(textoEstado,
              style: AppTexto.cuerpo.copyWith(
                  fontWeight: FontWeight.w700, color: colorEstado)),
          // P-GES-48: el REVOCADO no pinta «Hasta el…» — su
          // fecha no es una vigencia que corra: el dueño lo
          // quitó. Solo activo/vencido nombran su fecha.
          if (p.hasta != null && p.estado != 'revocado') ...[
            const SizedBox(height: AppEspacio.xs),
            Text(
              p.estado == 'vencido'
                  ? 'Venció el ${fmtFecha(p.hasta!.toIso8601String())}'
                  : 'Hasta el ${fmtFecha(p.hasta!.toIso8601String())}'
                      '${p.diasRestantes != null ? ' · quedan ${p.diasRestantes} ${p.diasRestantes == 1 ? 'día' : 'días'}' : ''}',
              style: AppTexto.cuerpo,
            ),
          ],
          // F2D-15 (075-16): el origen es un DATO para
          // cobrar/decidir, no un adorno — va como fila de
          // dato con su etiqueta, junto al precio.
          if (p.origen != null) ...[
            const SizedBox(height: AppEspacio.sm),
            _linea('Origen',
                p.origen == 'cortesia' ? 'Cortesía' : 'Pago'),
          ],
          // 1.44 (V3 §8.1): el aviso de la ficha usa el
          // umbral compartido (≤3), como la lista.
          if (p.activo &&
              p.diasRestantes != null &&
              p.diasRestantes! <= kDiasPlusPorVencerFicha)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.xs),
              child: Text(
                '⚠ El Plus vence en ${p.diasRestantes} '
                    '${p.diasRestantes == 1 ? 'día' : 'días'}: '
                'avísale antes de que se le acabe.',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.alertaOscuro,
                    fontWeight: FontWeight.w600),
              ),
            ),
          if (d.convertido) ...[
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.xs),
              child: Text(
                // G142 · X6 (sustituye al texto «revive» de
                // v1.12.0 C1, que contradecía H07): la ficha
                // del invitado y la del cliente cuentan la
                // misma historia — el Plus REAL con su fecha
                // y, aparte, la ventana extra de Plan y
                // Progreso (+90 días, fija).
                'Ya es cliente: su Plus sigue vigente hasta su '
                'vencimiento sin dar crédito (la mensualidad '
                'manda). No se puede quitar desde la app.'
                '${finResidual != null ? ' Aparte, su Plan y su Progreso quedan abiertos hasta el ${fmtFecha(finResidual.toIso8601String())} (90 días después del fin de su Plus).' : ''}',
                style: AppTexto.secundario,
              ),
            ),
          ],
          // G142 · D13·EF6: fuera la ACCIÓN global «Editar
          // precio del Plus» de la ficha. El precio queda
          // solo como DATO y solo sin Plus activo (con Plus
          // activo vive en el diálogo de cotizar/renovar de
          // la app del invitado, no aquí).
          if (!p.activo && _precioPlus != null) ...[
            const SizedBox(height: AppEspacio.sm),
            // F2D-15 (075-16): el precio también es fila de
            // dato. YUNQUE 1.42 (C-4): un precio en 0 es
            // «sin fijar», no un «0 CUP» con apariencia de
            // precio.
            _linea(
                'Precio',
                _precioPlus! > 0
                    ? '${fmtMonto(_precioPlus!)} CUP · se cambia '
                        'en Precios'
                    : 'Sin fijar · se fija en Precios'),
          ],
          // G142 · EF1·HD3: con Plus activo, la cortesía se
          // puede SUMAR sobre el vencimiento (la RPC ya
          // apila; no pisa lo pagado). La acción se rotula
          // «Sumar cortesía» — NO «Sumar tiempo» — con su
          // aviso «sin cobro en caja» en el diálogo. Va a
          // ancho completo; «Quitar Plus» debajo, separado
          // y con estilo tenue de peligro (sin texto de
          // dinero junto al botón: D21 vive en el diálogo).
          if (esDueno && !d.convertido) ...[
            const SizedBox(height: AppEspacio.md),
            if (!p.activo)
              FilledButton.icon(
                icon: const Icon(Icons.star_rounded, size: 18),
                label: const Text('Dar Plus de cortesía'),
                onPressed: _actuando || plusBloqueado
                    ? null
                    : () => _accionUnica('plus_cortesia'),
              ),
            if (p.activo) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.star_rounded, size: 18),
                  label: const Text('Sumar cortesía'),
                  onPressed: _actuando || plusBloqueado
                      ? null
                      : () => _accionUnica('plus_cortesia',
                          sumarSobreActivo: true),
                ),
              ),
              const SizedBox(height: AppEspacio.md),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  // F2D-04 (075-17): la señal de peligro va
                  // a plena intensidad — fuera los alfas
                  // rebajados (0.75/0.85/0.45) que la
                  // dejaban a medio decir.
                  icon: const Icon(Icons.star_border_rounded,
                      size: 18, color: AppColores.error),
                  label: const Text('Quitar Plus',
                      style: TextStyle(color: AppColores.error)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColores.error),
                  ),
                  onPressed: _actuando || plusBloqueado
                      ? null
                      : () => _accionUnica('plus_quitar'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// G142 · D7·F8 + D4: tocar la fila del reporte pendiente
  /// lleva a la bandeja con ESE reporte destacado. El id se
  /// resuelve contra los pendientes vivos (el detalle no lo
  /// trae); si la resolución falla, la bandeja abre igual,
  /// sin destacado. Al volver, la ficha se recarga (la
  /// decisión pudo cambiar el Plus y el historial).
  // 1.50 (A9c-31): marca de vuelo de la apertura de la
  // bandeja — sin ella, un doble toque durante la RPC
  // apilaba DOS bandejas de decisión de pagos Plus.
  bool _abriendoReporte = false;

  Future<void> _abrirReportePendiente(EventoLineaInvitado e) async {
    if (_abriendoReporte) return;
    _abriendoReporte = true;
    try {
      String? id;
      try {
        final pendientes = await PlusReportesService().pendientes();
        id = idReportePendienteDestacado(
          invitadoId: widget.invitadoId,
          pendientes: pendientes,
          montoCup: e.montoCup,
          fecha: e.fecha,
        );
      } catch (e) {
        // P-GES-48: fallo con registro (la bandeja abre igual,
        // sin destacado: degradado limpio, pero no mudo).
        AppLog.error('invitados', 'destacado_reporte_fallo', d: '$e');
        id = null;
      }
      if (!mounted) return;
      // F2D-14 (075-19): si el reporte no se pudo destacar,
      // se AVISA — antes la bandeja abría genérica en
      // silencio y el toque prometía un destino destacado.
      if (id == null) {
        _snack('No se pudo destacar ese reporte en la bandeja: '
            'búscalo en la lista.');
      }
      await Navigator.of(context).push(RutaIron(
        builder: (_) => ReportesPlusScreen(reporteDestacadoId: id),
      ));
      if (mounted) await _cargar();
    } finally {
      _abriendoReporte = false;
    }
  }

  /// G142 · D19·EF5·HD10: UNA línea de tiempo con los
  /// eventos del servidor (historial del Plus + acciones
  /// del equipo, sin duplicados), plegada a los últimos 3
  /// con «Ver historial completo (N)». Las visitas NO
  /// entran (HD8): son de este teléfono y viven en su
  /// tarjeta. Con reporte pendiente, su fila resaltada ES
  /// la acción primaria (D7·F8): toca y lleva a la bandeja,
  /// sin botón duplicado.
  /// 1.44 (V3 §7.1): el bloque «Reporte pendiente» de la
  /// ficha — la fila que vivía dentro de la línea de
  /// tiempo, extraída a tarjeta propia en segunda
  /// posición: es lo más urgente de la ficha y no puede
  /// quedar enterrado entre el historial.
  Widget _tarjetaReportePendiente(EventoLineaInvitado e) {
    return Tarjeta(
      child: InkWell(
        onTap: () => _abrirReportePendiente(e),
        child: Row(
          children: [
            Icon(Icons.star_rounded,
                color: AppColores.doradoPlusDe(context)),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Reporte de pago por revisar',
                      style: AppTexto.subtitulo),
                  Text(e.texto, style: AppTexto.secundario),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }

  // 1.49 (A9c-04): caché de la línea de tiempo por
  // IDENTIDAD del detalle cargado: un mismo build la pide
  // hasta tres veces y cada cálculo re-ordena y
  // re-formatea el historial.
  List<EventoLineaInvitado>? _lineaCache;
  InvitadoDetalle? _lineaCacheDe;

  List<EventoLineaInvitado> _eventosLinea(InvitadoDetalle d) {
    final cache = _lineaCache;
    if (cache != null && identical(_lineaCacheDe, d)) return cache;
    final eventos = lineaTiempoInvitado(
        d.plus?.historial ?? const [], d.staffAcciones);
    _lineaCache = eventos;
    _lineaCacheDe = d;
    return eventos;
  }

  Widget _tarjetaLineaTiempo(InvitadoDetalle d,
      {List<EventoLineaInvitado>? eventosYa}) {
    // 1.44 (V3 §7.1): sin el reporte pendiente (bloque
    // propio arriba); el resto del historial, igual.
    final eventos = (eventosYa ?? _eventosLinea(d))
        .where((e) => !e.esReportePendiente)
        .toList();
    final visibles =
        _verHistorialCompleto ? eventos : eventos.take(3).toList();
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Historial', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.sm),
          // F2D-14 (075-18): estado vacío propio y filas sin
          // cajas grises anidadas. La rama de reporte
          // pendiente que vivía aquí era MUERTA (los
          // eventos llegan ya filtrados: el pendiente vive
          // en su bloque propio, arriba).
          if (visibles.isEmpty)
            const Text(
              'Sin movimientos todavía.',
              style: AppTexto.secundario,
            ),
          for (final e in visibles)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text(e.texto, style: AppTexto.secundario),
            ),
          if (!_verHistorialCompleto && eventos.length > 3) ...[
            const SizedBox(height: AppEspacio.sm),
            TextButton(
              onPressed: () =>
                  setState(() => _verHistorialCompleto = true),
              child:
                  Text('Ver historial completo (${eventos.length})'),
            ),
          ],
          if (_verHistorialCompleto && eventos.length > 3) ...[
            const SizedBox(height: AppEspacio.sm),
            TextButton(
              onPressed: () =>
                  setState(() => _verHistorialCompleto = false),
              child: const Text('Ver menos'),
            ),
          ],
        ],
      ),
    );
  }

  /// Acción individual por la RPC de lote (array de 1): mismo
  /// diálogo, mismo resultado y mismo ciclo de op_id que la
  /// multiselección de la lista.
  Future<void> _accionUnica(String accion,
      {bool sumarSobreActivo = false}) async {
    // 1.43 (YUNQUE 1.42 · F-01): re-chequeo de rol DENTRO del
    // manejador, como en _eliminar/_ajustarClave: las acciones
    // Plus (plus_cortesia / plus_quitar) son solo del dueño
    // aunque la sesión cambie a mitad o un llamador futuro
    // monte el botón para staff. vida_extender NO entra: es
    // de staff por diseño (la RPC la declara de staff).
    if (accion != 'vida_extender' && !AuthService().isOwner) return;
    final d = _d;
    if (d == null) return;
    // 1.39 (Argón M6-08): el ejecutor es compartido con
    // la lista: si un lote suyo está en vuelo, la acción
    // individual espera (pisaría su huella/op_id).
    if (_loteInvitados.enVuelo) {
      _snack('Ya hay una acción de lote en curso: espera a '
          'que termine.');
      return;
    }
    // v1.12.0 (D5): en caché de solo lectura no hay acciones.
    if (_offlineCache) {
      _snack('Sin conexión: el detalle está en solo lectura.');
      return;
    }
    final resumen = InvitadoResumen(
      id: d.id,
      nombre: d.nombre,
      telefono: d.telefono,
      estado: d.estado,
      plusActivo: d.plus?.activo ?? false,
    );
    // 1.22 IG-02: la acción individual pasa por el MISMO
    // partirLote que la multiselección (antes iba directa al
    // diálogo con aplicables=[resumen] y excluidos vacío: desde
    // el detalle se podía quitar el Plus con la conversión en
    // curso, el hueco de IG-01 por la puerta de al lado).
    final parte = partirLote([resumen], accion,
        locales: _local == null ? const {} : {d.id: _local!},
        permitirSumarCortesiaActivo: sumarSobreActivo);
    if (parte.aplicables.isEmpty) {
      _snack('No se puede aplicar: ${parte.excluidos.first.$2}.');
      return;
    }
    final params = await showDialog<({int dias, String motivo})>(
      context: context,
      builder: (_) => _DialogoLote(
        accion: accion,
        aplicables: parte.aplicables,
        excluidos: parte.excluidos,
        // G142 · EF1/D21: la cortesía sobre un Plus activo se
        // rotula «Sumar cortesía» y el diálogo de Quitar un
        // Plus de pago avisa cuánto se pagó.
        sumarSobreActivo: sumarSobreActivo,
        montoPagadoPlus: accion == 'plus_quitar' &&
                (d.plus?.origen == 'pago')
            ? montoPagadoPlus(d.plus?.historial ?? const [])
            : null,
      ),
    );
    if (params == null || !mounted) return;
    setState(() => _actuando = true);
    // 20×20 T3 · S04-97: la RPC va en su PROPIO try — su
    // fallo sí es «no se pudo aplicar». Tras una RPC
    // aplicada, la persistencia del resumen corre
    // SIEMPRE (aunque la pantalla haya desaparecido) y
    // ningún fallo posterior (diálogo, recarga) puede
    // anunciarse como si la acción no se hubiera hecho.
    ResultadoLote res;
    try {
      res = await _loteInvitados.ejecutar(
        _svc,
        ids: [d.id],
        accion: accion,
        dias: accion == 'plus_quitar' ? null : params.dias,
        motivo: params.motivo.isEmpty ? null : params.motivo,
      );
    } catch (e) {
      if (mounted) {
        mostrarSnack(context, e is InvitadoError
                ? e.mensaje
                : 'No se pudo aplicar la acción.', significado: SignificadoChip.error);
      }
      if (mounted) setState(() => _actuando = false);
      return;
    }
    // v1.12.0 (E4): el resumen se persiste en SQLite ANTES de
    // pintarlo, para que sobreviva a muerte del proceso.
    // S04-97: sin guarda mounted — persistir es capa de
    // datos y se debe a la RPC ya aplicada.
    final resumenPersistido =
        await persistirResultadoLoteCompartido(
      loteId: _loteInvitados.opIdActual,
      accion: accion,
      res: res,
    );
    if (!mounted) {
      _actuando = false;
      return;
    }
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => _DialogoResultadoLote(
            res: res, nombres: {d.id: d.nombre}),
      );
      // 1.50 A9c-30: mismo aviso que en la lista.
      if (!resumenPersistido && mounted) {
        mostrarSnack(context,
            'La acción se aplicó, pero no se pudo guardar '
            'la copia local del resumen en este teléfono.',
            significado: SignificadoChip.alerta);
      }
      if (mounted) _cargar();
    } catch (e) {
      // S04-97: la acción YA se aplicó — un fallo de la
      // presentación jamás se anuncia como «no se pudo
      // aplicar»; queda en bitácora.
      AppLog.error('invitados', 'post_accion_presentacion_fallo',
          d: '$e');
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }

  Widget _tarjetaAcciones(InvitadoDetalle d) {
    // G142 · D14·HD2 (sustituye a SL-1): WhatsApp ya NO vive
    // aquí — su única puerta es la fila del teléfono, con
    // llamar y copiar. Aquí queda Extender vida.
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Acciones', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.md),
          OutlinedButton.icon(
            icon: const Icon(Icons.restaurant_menu_rounded),
            // Plan nutricional del invitado: el MISMO editor
            // de planes del cliente, con el invitado como
            // destinatario sellado (carga con
            // obtener_plan_invitado; guarda con
            // guardar_plan_invitado y el servidor marca
            // atendida su solicitud pendiente). A3: si ya se
            // convirtió en cliente, el editor abre BLOQUEADO
            // explicando que su plan ya es el de cliente.
            // (El botón de WhatsApp que traía la rama NO entra:
            // D14 lo eliminó de Acciones — vive solo en la fila
            // del teléfono.)
            label: const Text('Plan nutricional'),
            onPressed: () => Navigator.of(context).push(
              RutaIron(
                builder: (_) => EditorPlanNutricional.invitado(
                  invitadoId: d.id,
                  nombreInvitado: d.nombre,
                  invitadoConvertido: d.convertido,
                ),
              ),
            ),
          ),
          if (!d.convertido) ...[
            const SizedBox(height: AppEspacio.sm),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_available_rounded),
              // 1.36 H-B3 (136-705): la etiqueta dice lo que
              // el diálogo ofrece de verdad (1–365 días).
              label: const Text('Extender vida (1–365 días)'),
              onPressed: _actuando
                  ? null
                  : () => _accionUnica('vida_extender'),
            ),
          ],
        ],
      ),
    );
  }

  /// v1.12.0 (D6): acciones del dueño en tarjeta SEPARADA (patrón
  /// del Panel del dueño): ajustar acceso y eliminar no se mezclan
  /// con las acciones generales.
  Widget _tarjetaAccionesDueno(InvitadoDetalle d) {
    final esAdmin = AuthService().isAdmin;
    // G4: con una conversión sin resolver, Eliminar queda
    // deshabilitado (la op podría crear el cliente después y la
    // conversión quedaría imposible de confirmar).
    final eliminarBloqueado = eliminarInvitadoBloqueado(
        local: _local, enServidor: d.conversionPreparada);
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1.44 (V3 §7.1): título ÚNICO «Acceso y
          // cuenta» para dueño y admin (antes la tarjeta
          // se llamaba «Acciones del dueño» aunque un
          // admin la estuviera usando).
          const Text('Acceso y cuenta', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.md),
          if (esAdmin && !d.convertido) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.key_rounded),
              label: const Text('Cambiar su clave de acceso'),
              onPressed: _actuando ? null : _ajustarClave,
            ),
            const SizedBox(height: AppEspacio.sm),
          ],
          // J1 (v1.8.0): eliminar invitado es SOLO del dueño; el
          // servidor lo refuerza con el error limpio 42501 (G2).
          if (AuthService().isOwner && !d.convertido) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.delete_outline_rounded,
                  color: AppColores.error),
              label: const Text('Eliminar invitado',
                  style: TextStyle(color: AppColores.error)),
              onPressed:
                  (_actuando || eliminarBloqueado) ? null : _eliminar,
            ),
            if (eliminarBloqueado) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'No se puede eliminar mientras haya una '
                'conversión en curso: termínala o cancélala '
                'primero.',
                style: AppTexto.secundario,
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// Regla anti-fuga (§12.3): el ajuste de clave SOLO procede si
  /// la persona confirma el nombre registrado y la fecha de
  /// creación. Si el nombre no coincide con quien reclama, NO se
  /// resetea: se elimina (libera el número) o se inscribe directo.
  Future<void> _ajustarClave() async {
    // Ronda 3-9 #10: ajustar acceso es de dueño o admin (la UI ya
    // lo oculta; esto frena un cambio de sesión a mitad).
    if (!AuthService().isOwner && !AuthService().isAdmin) return;
    // Lote 1.35 (SL-1 · A-22): la MISMA guarda offline que sus
    // hermanas (_accionUnica, _eliminar). Era la
    // única acción destructiva del detalle sin ella: con la
    // ficha en caché (datos sin verificar) se podía revocar el
    // acceso del invitado y dejarlo fuera con una clave nueva
    // asentada sobre datos viejos.
    if (_offlineCache) {
      _snack('Sin conexión: el detalle está en solo lectura.');
      return;
    }
    final d = _d!;
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de su controlador
    // (_DialogoAjustarClaveInvitado); antes se disponía al
    // resolver el showDialog con el campo aún
    // reconstruyéndose en la animación de salida (defecto
    // D-B1-08). Devuelve la clave nueva ya recortada.
    final claveNueva = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoAjustarClaveInvitado(
        nombre: d.nombre,
        registradoEl: fechaAbsoluta(d.creadoEn),
      ),
    );
    if (claveNueva == null || !mounted) return;
    setState(() => _actuando = true);
    try {
      await _svc.ajustarClave(widget.invitadoId, claveNueva);
      _snack('Clave ajustada. Las sesiones del invitado se '
          'revocaron: debe entrar con la clave nueva y cambiarla.');
      await _cargar();
    } on InvitadoError catch (e) {
      _snack(e.mensaje);
    } catch (e) {
      // 1.50 (A9c-18): captura genérica con registro.
      AppLog.error('invitados', 'ajustar_clave_fallo', d: '$e');
      _snack('No se pudo ajustar la clave.');
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }

  Future<void> _eliminar() async {
    final d = _d!;
    // Ronda 3-9 #10: eliminar invitado es SOLO del dueño (J1).
    if (!AuthService().isOwner) return;
    // v1.12.0 (D5): en caché de solo lectura no hay acciones.
    if (_offlineCache) {
      _snack('Sin conexión: el detalle está en solo lectura.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Eliminar invitado',
        iconoTitulo: Icons.delete_outline_rounded,
        contenido: Text(
            'Se elimina a «${d.nombre}» con sus medidas y '
            'sesiones de invitado, y el número ${d.telefono} '
            'queda libre al instante (también se resetea su '
            'límite de registro). Esta acción no se puede '
            'deshacer.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          // F2D-04: la destructiva usa el BotonPeligro de
          // la casa, como las demás de la familia.
          BotonPeligro(
              texto: 'Eliminar',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _actuando = true);
    try {
      await _svc.eliminar(widget.invitadoId);
      if (!mounted) return;
      Navigator.of(context).pop();
    } on InvitadoError catch (e) {
      _snack(e.mensaje);
    } catch (e) {
      // 1.50 (A9c-18): una excepción genérica ya no deja
      // _actuando pegado ni la ficha bloqueada.
      AppLog.error('invitados', 'eliminar_fallo', d: '$e');
      _snack('No se pudo eliminar el invitado.');
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }
}

// ---------------------------------------------------------------------------
// Información pública (panel del dueño): lo que la app de
// clientes muestra al invitado. Cambiar un enlace o un número
// aquí NO exige actualizar la app (diseño §10.2). Vacío = la
// clave se borra y el dato/botón no se muestra.
// ---------------------------------------------------------------------------

class InfoPublicaScreen extends StatefulWidget {
  const InfoPublicaScreen({super.key});
  @override
  State<InfoPublicaScreen> createState() => _InfoPublicaScreenState();
}

class _InfoPublicaScreenState extends State<InfoPublicaScreen> {
  final _svc = InvitadosService();
  final Map<String, TextEditingController> _ctrls = {};
  // 20×20 T3 · S04-104: foco y llave por campo, para que el
  // diálogo de una clave pendiente pueda llevar al campo
  // exacto a corregir (cerrar, desplazar y dar foco).
  final Map<String, FocusNode> _focosInfo = {};
  final Map<String, GlobalKey> _llavesCampoInfo = {};
  // 20×20 T3 · S04-102: generación de carga — una carga
  // vieja que termina tarde NO pisa _originales ni lo
  // tecleado en los controladores.
  int _genCargaInfo = 0;
  Map<String, String> _originales = {};
  bool _cargando = true;
  bool _guardando = false;
  String? _error;
  // Lote 1.35 (SL-1 · A-20): claves del último guardado en
  // bloque que NO se aplicaron (pendientes de publicar, con
  // reintento durable): se enseñan en la pantalla, no solo en
  // un aviso pasajero.
  Map<String, String> _pendientesInfo = {};
  // 20×20 T3 · S04-101: la lectura durable de pendientes
  // FALLÓ en esta carga — el {} resultante no es «sin
  // pendientes»: la pantalla lo anuncia con reintento.
  bool _pendientesInfoSinComprobar = false;
  // v1.6.0 (Jc): el horario ya NO se edita en esta pantalla: la
  // fuente única es el horario del sistema («Horario del Gym»).
  // Aquí se muestra en solo lectura y al guardar se republica como
  // «horario_texto» para que el invitado vea el horario real.
  List<DiaHorario> _horarioSistema = [];

  @override
  void initState() {
    super.initState();
    for (final c in clavesInfoPublica) {
      // 1.49 (A9c-11): «horario_texto» NO lleva controlador:
      // no es un campo editable (su valor sale del horario
      // del sistema al guardar) y el suyo se creaba, se
      // rellenaba al cargar y jamás se leía — todos los
      // lectores ya lo saltaban con su continue.
      if (c.clave == 'horario_texto') continue;
      _ctrls[c.clave] = TextEditingController();
      _focosInfo[c.clave] = FocusNode();
      _llavesCampoInfo[c.clave] = GlobalKey();
      // P-GES-49: listener por controlador — _hayCambiosInfo
      // deja de depender de que algo fuerce un rebuild: cada
      // tecla reevalúa el estado (y el PopScope de salida).
      _ctrls[c.clave]!.addListener(_alEditarInfo);
    }
    _cargar();
  }

  // 1.49 (A9c-07): la refrescada al editar se AGREGA por
  // frame (antes un setState de pantalla completa por
  // tecla y otro por controlador al cargar: rellenar los
  // campos disparaba un rebuild por campo). El resultado
  // visible es el mismo: _hayCambiosInfo se reevalúa al
  // pintar; solo cambia cuántas veces se pinta de más.
  bool _editRefreshPendiente = false;
  bool _cargandoInfoPublica = false;

  void _alEditarInfo() {
    if (!mounted || _cargandoInfoPublica) return;
    if (_editRefreshPendiente) return;
    _editRefreshPendiente = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _editRefreshPendiente = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.removeListener(_alEditarInfo);
      c.dispose();
    }
    for (final f in _focosInfo.values) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _cargar() async {
    // 20×20 T3 · S04-102: cada carga lleva su generación;
    // solo la ÚLTIMA puede aplicar su resultado.
    final gen = ++_genCargaInfo;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final info = await _svc.infoPublica();
      // v1.6.0: el horario canónico del sistema (caché local o la
      // misma RPC que usa «Horario del Gym»); [] si no se pudo.
      final horario = await cargarHorarioCanonico();
      // F02-PB (z03_invitados-2): los pendientes DURABLES se
      // cargan también al entrar: el banner no puede depender
      // solo del último _guardar de esta misma visita.
      Map<String, String> pendientesDurables = {};
      var pendientesSinComprobar = false;
      try {
        pendientesDurables =
            await LocalDb.instance.infoPublicaPendientes();
      } catch (e) {
        // 1.50 (A9c-29 · ADJ-150-11 acotada): fallback conservado
        // (banner sin pendientes), fallo registrado.
        // 20×20 T3 · S04-101: y MARCADO — el {} de un fallo
        // no puede leerse como «todo publicado».
        AppLog.error('invitados', 'pendientes_info_carga_fallo',
            d: '$e');
        pendientesDurables = {};
        pendientesSinComprobar = true;
      }
      // 20×20 T3 · S04-102: si una carga más nueva ya
      // arrancó, esta NO aplica nada (ni originales ni
      // controladores): lo tecleado manda.
      if (!mounted || gen != _genCargaInfo) return;
      // A9c-07: rellenar no es «editar»: los listeners no
      // refrescan durante la carga (el setState de abajo
      // ya pinta el resultado).
      _cargandoInfoPublica = true;
      setState(() {
        _originales = info;
        for (final c in clavesInfoPublica) {
          // A9c-11: sin controlador (horario_texto) no hay
          // nada que rellenar.
          _ctrls[c.clave]?.text = info[c.clave] ?? '';
        }
        _horarioSistema = horario;
        _pendientesInfo = pendientesDurables;
        _pendientesInfoSinComprobar = pendientesSinComprobar;
        _cargando = false;
      });
      _cargandoInfoPublica = false;
    } catch (e) {
      if (!mounted || gen != _genCargaInfo) return;
      setState(() {
        _error = e is InvitadoError
            ? e.mensaje
            : 'Sin conexión o error del servidor.';
        _cargando = false;
      });
    }
  }

  Future<void> _guardar() async {
    // Ronda 3-9 #10: la información pública la edita un admin
    // (la entrada a esta pantalla ya exige isAdmin).
    if (!AuthService().isAdmin) return;
    final cambios = <String, String>{};
    for (final c in clavesInfoPublica) {
      // v1.6.0: «horario_texto» no sale de un campo editable (ver
      // el bloque siguiente); el resto, como siempre.
      if (c.clave == 'horario_texto') continue;
      // G6: las claves de teléfono se comparan y guardan
      // NORMALIZADAS (8 dígitos); el resto, como texto libre.
      final v =
          valorAGuardarInfoPublica(c.clave, _ctrls[c.clave]!.text);
      if (v != (_originales[c.clave] ?? '')) cambios[c.clave] = v;
    }
    // v1.6.0 (Jc, fuente única): el horario que ve el invitado se
    // REPUBLICA desde el horario del sistema al guardar esta
    // pantalla, para que nunca quede un horario viejo tecleado a
    // mano. Si el canónico no cargó, no se toca el valor guardado.
    final textoHorario = textoHorarioCanonico(_horarioSistema);
    if (textoHorario.isNotEmpty &&
        textoHorario != (_originales['horario_texto'] ?? '')) {
      cambios['horario_texto'] = textoHorario;
    }
    if (cambios.isEmpty) {
      mostrarSnack(context, 'Sin cambios que guardar');
      return;
    }
    // G6: un teléfono que no cumple (8 dígitos) frena TODO el
    // guardado con aviso claro: nada llega a info_publica_guardar
    // a medias.
    for (final c in clavesInfoPublica) {
      if (!cambios.containsKey(c.clave)) continue;
      // El horario republicado no es texto tecleado: no se valida.
      if (c.clave == 'horario_texto') continue;
      final error = validarValorInfoPublica(
          c.clave, _ctrls[c.clave]!.text);
      if (error != null) {
        mostrarSnack(context, '«${c.etiqueta}» $error', significado: SignificadoChip.error);
        return;
      }
    }
    setState(() => _guardando = true);
    try {
      // Lote 1.35 (SL-1 · A-20): guardado EN BLOQUE con
      // reintento durable (antes: una RPC inmediata por clave
      // y un corte a mitad dejaba claves mezcladas en
      // silencio). Lo no aplicado queda pendiente, visible
      // aquí y en el aviso, y la sync lo reintenta sola.
      final quedan = await _svc.guardarInfoPublicaEnBloque(cambios);
      if (!mounted) return;
      // 1.36 H-B2 (136-702): las claves APLICADAS se
      // fusionan en _originales en el acto — sin esto, el
      // estado «sin guardar» (y el aviso al salir) seguía
      // contando como pendientes las que SÍ se guardaron.
      for (final c in cambios.keys) {
        if (!quedan.containsKey(c)) _originales[c] = cambios[c]!;
      }
      setState(() => _pendientesInfo = quedan);
      if (quedan.isEmpty) {
        mostrarSnack(context, 'Información pública actualizada: la app de '
                'clientes la verá en su próxima sincronización', significado: SignificadoChip.exito);
        // P-GES-49: el éxito actualiza el estado SIN recargar
        // la pantalla entera (los _originales ya se fusionaron
        // arriba): lo tecleado se queda como está y la marca
        // de «sin guardar» se apaga sola.
        setState(() {});
      } else {
        mostrarSnack(context,
            'Se guardó una parte y ${quedan.length} '
            '${quedan.length == 1 ? 'clave quedó' : 'claves quedaron'} '
            '${quedan.length == 1 ? 'pendiente' : 'pendientes'} de '
            'publicar: se reintentan solas con '
            'la próxima sincronización. Nada quedó a medias en '
            'silencio.',
            significado: SignificadoChip.alerta);
      }
    } on InvitadoError catch (e) {
      if (!mounted) return;
      mostrarSnack(context, e.mensaje, significado: SignificadoChip.error);
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// P-GES-49: la etiqueta legible de una clave de info
  /// pública (la del catálogo; la clave cruda si no está).
  String _etiquetaClaveInfo(String clave) {
    for (final c in clavesInfoPublica) {
      if (c.clave == clave) return c.etiqueta;
    }
    return clave;
  }

  /// P-GES-49: reintento del banner de pendientes — republica
  /// lo durable y refresca SOLO el banner (sin recargar la
  /// pantalla): lo que siga pendiente se queda nombrado.
  Future<void> _reintentarPendientesInfo() async {
    // 1.50 (A9c-28): re-chequeo de rol y de vuelo DENTRO del
    // manejador, como sus hermanas — republicar info pública es
    // acción de admin y un segundo toque no debe solaparla.
    if (_guardando) return;
    if (!AuthService().isAdmin) return;
    setState(() => _guardando = true);
    try {
      await _svc.republicarInfoPublicaPendiente();
      final quedan =
          await LocalDb.instance.infoPublicaPendientes();
      if (!mounted) return;
      setState(() => _pendientesInfo = quedan);
      mostrarSnack(context,
          quedan.isEmpty
              ? 'Información pública al día: todo quedó publicado.'
              : 'Siguen ${quedan.length} '
                  '${quedan.length == 1 ? 'clave pendiente' : 'claves pendientes'} '
                  'de publicar.',
          significado: quedan.isEmpty
              ? SignificadoChip.exito
              : SignificadoChip.alerta);
    } catch (e) {
      AppLog.error('invitados', 'reintento_info_publica_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo reintentar la publicación. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// P-GES-49: el diálogo de ajuste de UNA clave pendiente:
  /// nombra la clave, el valor que se publicará y —si es de
  /// teléfono— el teléfono a contrastar.
  Future<void> _dialogoAjusteClaveInfo(
      String clave, String valor) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: _etiquetaClaveInfo(clave),
        iconoTitulo: Icons.publish_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Clave pendiente de publicar: $clave',
                style: AppTexto.secundario),
            const SizedBox(height: AppEspacio.sm),
            Text('Valor a publicar: $valor',
                style: AppTexto.cuerpo),
            const SizedBox(height: AppEspacio.sm),
            Text(textoContrasteClaveInfoPublica(clave, valor),
                style: AppTexto.cuerpo),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
          // 20×20 T3 · S04-104: corregir el VALOR, no solo
          // reintentar publicar el mismo texto: cierra el
          // diálogo, desplaza hasta el campo de la clave y
          // le da el foco (solo si la clave tiene campo
          // editable en esta pantalla).
          if (_ctrls.containsKey(clave))
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _irAlCampoInfo(clave);
              },
              child: const Text('Corregir el valor'),
            ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _reintentarPendientesInfo();
            },
            child: const Text('Reintentar publicación'),
          ),
        ],
      ),
    );
  }

  /// 20×20 T3 · S04-104: lleva al campo de [clave] en el
  /// formulario (desplaza y da foco) tras cerrar el diálogo
  /// de ajuste de la clave pendiente.
  void _irAlCampoInfo(String clave) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctxCampo = _llavesCampoInfo[clave]?.currentContext;
      if (ctxCampo != null) {
        Scrollable.ensureVisible(ctxCampo,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
            alignment: 0.2);
      }
      _focosInfo[clave]?.requestFocus();
    });
  }

  /// 1.25 T89: ¿hay texto tecleado sin guardar? Mismo
  /// cálculo que _guardar (con su normalización de
  /// teléfonos), para que salir no lo pierda en
  /// silencio — el tercer editor con el mismo aviso
  /// (patrón semanal F3-11 y Horario del Gym T89).
  bool get _hayCambiosInfo {
    for (final c in clavesInfoPublica) {
      if (c.clave == 'horario_texto') continue;
      final v =
          valorAGuardarInfoPublica(c.clave, _ctrls[c.clave]!.text);
      if (v != (_originales[c.clave] ?? '')) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hayCambiosInfo || _guardando,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final salir = await DialogoApp.confirmar(
          context,
          titulo: 'Cambios sin guardar',
          mensaje:
              'Tienes cambios en la información pública que aún no se han guardado.',
          aceptar: 'Salir sin guardar',
          cancelar: 'Seguir editando',
          icono: Icons.warning_amber_rounded,
          peligro: true,
        );
        if (salir && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: appBarIron( 'Información pública'),
        body: Column(
          children: [
            const SyncBanner(compact: true),
            Expanded(child: _cuerpo()),
          ],
        ),
        // F2D-16: «Guardar» FIJO en la barra inferior —
        // siempre alcanzable sin desplazar hasta el final
        // del formulario; durante el guardado la barra
        // dice «Guardando…» y el formulario NO se sustituye
        // por un spinner (conserva scroll y lo tecleado).
        bottomNavigationBar: (_cargando || _error != null)
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                      AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
                  child: AnimatedSwitcher(
                    duration: AppMovimiento.media,
                    child: _guardando
                        ? const Row(
                            key: ValueKey('guardando-info'),
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColores.naranja),
                              ),
                              SizedBox(width: AppEspacio.sm),
                              Text('Guardando…',
                                  style: AppTexto.subtitulo),
                            ],
                          )
                        : BotonPrimario(
                            key: const ValueKey('guardar-info'),
                            texto: 'Guardar información pública',
                            icono: Icons.save_rounded,
                            onPressed: _guardar,
                          ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const Center(
          child: CircularProgressIndicator(color: AppColores.naranja));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded,
                  size: 40, color: AppColores.alerta),
              const SizedBox(height: AppEspacio.md),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: AppEspacio.md),
              BotonPrimario(
                  texto: 'Reintentar',
                  icono: Icons.refresh_rounded,
                  onPressed: _cargar),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        const Text(
          'Esto es lo que ve el invitado en su portada: redes, '
          'contactos, precios estándar, horario y ubicación. '
          'Deja un campo vacío para que no se muestre.',
          style: AppTexto.secundario,
        ),
        // A-20: el pendiente de publicación se VE aquí hasta
        // que se aplique (la sync lo reintenta sola); no es un
        // aviso que pasa y se olvida.
        // 20×20 T3 · S04-101: si la lectura durable falló,
        // la pantalla lo dice con reintento — la ausencia
        // del banner de abajo NO afirma «todo publicado».
        if (_pendientesInfoSinComprobar) ...[
          const SizedBox(height: AppEspacio.md),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              color: AppColores.alerta.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '⏳ Las claves pendientes de publicar no '
                    'se pudieron comprobar en esta carga.',
                    style: AppTexto.cuerpo,
                  ),
                ),
                TextButton(
                  onPressed: _cargando ? null : _cargar,
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        ],
        if (_pendientesInfo.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.md),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              color: AppColores.alerta.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  // F2D-01 (075-25): la sincronización la
                  // dice el SyncBanner de la pantalla; este
                  // banner dice SOLO el hecho propio (qué
                  // claves faltan) y su reintento.
                  '⏳ ${_pendientesInfo.length} '
                  '${_pendientesInfo.length == 1 ? 'clave pendiente' : 'claves pendientes'} '
                  'de publicar: el resto sí se aplicó.',
                  style: AppTexto.cuerpo.copyWith(
                      fontWeight: FontWeight.w600),
                ),
                // P-GES-49: el banner nombra CADA clave con su
                // valor (tocar una abre su diálogo de ajuste,
                // con el teléfono a contrastar si es de
                // teléfono) y ofrece reintento propio.
                for (final e in _pendientesInfo.entries)
                  InkWell(
                    onTap: () => _dialogoAjusteClaveInfo(e.key, e.value),
                    child: Padding(
                      padding:
                          const EdgeInsets.only(top: AppEspacio.xs),
                      child: Text(
                        '• ${_etiquetaClaveInfo(e.key)}: ${e.value}',
                        style: AppTexto.secundario,
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed:
                        _guardando ? null : _reintentarPendientesInfo,
                    child: const Text('Reintentar ahora'),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppEspacio.md),
        for (final c in clavesInfoPublica) ...[
          // v1.6.0 (Jc): el horario ya no es un campo editable
          // aquí; se muestra el del sistema en solo lectura.
          if (c.clave == 'horario_texto')
            _tarjetaHorarioSistema()
          else
            CampoTexto(
              // 20×20 T3 · S04-104: llave y foco por clave
              // para poder llevar al campo desde el diálogo
              // de clave pendiente.
              key: _llavesCampoInfo[c.clave],
              focusNode: _focosInfo[c.clave],
              controller: _ctrls[c.clave],
              etiqueta: c.etiqueta,
              hint: c.ayuda,
              // P-GES-49: campos bloqueados durante el
              // guardado — nada cambia bajo la foto que se
              // está publicando.
              soloLectura: _guardando,
            ),
          const SizedBox(height: AppEspacio.md),
        ],
        // F2D-16: el botón de guardar vive FIJO en la
        // barra inferior de la pantalla (ver build), no al
        // final del scroll.
        const SizedBox(height: AppEspacio.lg),
      ],
    );
  }

  /// v1.6.0 (Jc): el horario del gym en SOLO LECTURA dentro de la
  /// Información pública. La fuente única es el horario del
  /// sistema; aquí no se teclea nada.
  Widget _tarjetaHorarioSistema() {
    final texto = textoHorarioCanonico(_horarioSistema);
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule_rounded,
                  size: 18, color: AppColores.textoSecundario(context)),
              SizedBox(width: AppEspacio.sm),
              Text('Horario del gym', style: AppTexto.subtitulo),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          // 20×20 T3 · S04-110: el fallo de carga del
          // horario se distingue VISUALMENTE de un horario
          // válido (icono y color de alerta) — antes era
          // un texto más entre los datos, camuflado.
          if (texto.isEmpty)
            Row(
              children: [
                Icon(Icons.cloud_off_rounded,
                    size: 18,
                    color: AppColores.alertaTexto(context)),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    'No se pudo cargar el horario del sistema.',
                    style: AppTexto.cuerpo.copyWith(
                        color: AppColores.alertaTexto(context)),
                  ),
                ),
              ],
            )
          else
            Text(texto, style: AppTexto.cuerpo),
          const SizedBox(height: AppEspacio.xs),
          const Text(
            'Este es el horario del sistema; se edita en su '
            'sección («Horario del Gym»). Al guardar esta pantalla '
            'se republica tal cual para los invitados.',
            style: AppTexto.secundario,
          ),
        ],
      ),
    );
  }
}

class _DialogoAjustarClaveInvitado extends StatefulWidget {
  const _DialogoAjustarClaveInvitado({
    required this.nombre,
    required this.registradoEl,
  });

  final String nombre;
  final String registradoEl;

  @override
  State<_DialogoAjustarClaveInvitado> createState() =>
      _DialogoAjustarClaveInvitadoState();
}

class _DialogoAjustarClaveInvitadoState
    extends State<_DialogoAjustarClaveInvitado> {
  final _ctrl = TextEditingController();
  bool _confirmado = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool get _claveValida =>
      RegExp(r'^\S{6,32}$').hasMatch(_ctrl.text.trim());

  Widget _linea(String etiqueta, String valor) =>
      lineaEtiquetaValorInvitado(etiqueta, valor);

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Ajustar acceso del invitado',
      iconoTitulo: Icons.key_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'El teléfono del invitado NO está verificado. '
              'Solo ajusta la clave si la persona confirma '
              'estos datos:',
              style: AppTexto.cuerpo,
            ),
            const SizedBox(height: AppEspacio.md),
            _linea('Nombre registrado', widget.nombre),
            _linea('Registrado el', widget.registradoEl),
            const SizedBox(height: AppEspacio.sm),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _confirmado,
              onChanged: (v) =>
                  setState(() => _confirmado = v ?? false),
              title: const Text(
                  'La persona confirmó su nombre y su fecha '
                  'de registro',
                  style: AppTexto.cuerpo),
            ),
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: _ctrl,
              etiqueta: 'Clave nueva (6–32, sin espacios)',
              icono: Icons.lock_rounded,
              obscure: true,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppEspacio.sm),
            const Text(
              'Si quien reclama dice que el teléfono es suyo '
              'pero el nombre NO coincide, no ajustes la '
              'clave: elimina el invitado (libera el número '
              'al instante) o inscribe a la persona '
              'directamente como cliente.',
              style: AppTexto.secundario,
            ),
            // F2D-14 (075-22): el botón deshabilitado
            // EXPLICA qué falta — antes había dos causas
            // posibles y ninguna se decía.
            if (!(_confirmado && _claveValida)) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                !_confirmado
                    ? 'Para ajustar la clave, marca primero '
                        'la confirmación de la persona.'
                    : 'Escribe una clave válida: de 6 a 32 '
                        'caracteres, sin espacios.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.alertaOscuro,
                    fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // F2D-14: la acción primaria del diálogo es el
        // BotonPrimario de la casa, no un ElevatedButton
        // con receta propia.
        BotonPrimario(
          texto: 'Ajustar clave',
          expandido: false,
          onPressed: _confirmado && _claveValida
              ? () => Navigator.pop(context, _ctrl.text.trim())
              : null,
        ),
      ],
    );
  }
}
