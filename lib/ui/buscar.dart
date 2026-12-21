/// Búsqueda de clientes (consulta/gestión): lista completa por defecto,
/// filtrado por nombre, carnet, teléfono y —opcional— notas.
/// El tap abre la ficha del cliente. El cobro vive en "Agregar pago".
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_log.dart';
import '../auth.dart';
import '../caja_reglas.dart';
import '../clientes_cli.dart' hide clientePorId; // INTEGRACIÓN 1.48: se usa el clientePorId async de negocio.dart
import '../congelaciones_gestion.dart';
import '../fotos.dart';
import '../fotos_cola.dart';
import '../localdb.dart';
import '../perfil.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../tiempo.dart';
import '../sync.dart';
import '../cliente_banco.dart';
import '../cliente_protegido.dart';
import '../errores_sync.dart';
import 'acciones_acceso.dart';
import 'actividad.dart';
import 'app_bar.dart';
import 'diagnostico_espejo_card.dart';
import 'componentes.dart';
import 'permisos_ui.dart';
import 'skeleton.dart';
import 'aviso_persistente.dart';
import 'dialogo_pago.dart';
import 'hoja_accion.dart';
import 'pago_diario.dart';
import 'preview_cobro.dart';
import 'suplementos.dart';
import 'inscribir.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'widgets.dart';

/// FIN-28 de Argón (1.20): ultimo_pull_ts se guarda con
/// isoHabana() (con offset) y tryParse lo devuelve en UTC;
/// ahoraHabana() es reloj de pared. Sin normalizar, el cartel
/// de «lista desactualizada» se desplazaba 4-5 h según la zona
/// del teléfono. Devuelve el instante en pared Habana.
DateTime? _pullEnHabana(String ts) {
  final d = DateTime.tryParse(ts);
  if (d == null) return null;
  return d.isUtc ? aHabana(d) : d;
}

/// 1.36 H-C2 (136-594, pura): ¿el error de sync [errEnPared]
/// (ya en pared Habana) es POSTERIOR a la última bajada
/// buena [realInstante] (instante del motor)? La comparación
/// se hace con ambos en pared Habana: comparar la pared
/// contra el instante crudo desfasa 4-5 h según la zona
/// del teléfono. Sin bajada buena, todo error cuenta.
/// A10-21·d: lecturas tolerantes de fila en Buscar — el id
/// vale como num o como texto parseable (la misma
/// tolerancia que _ejecutarSwipe ya admitía) y los textos
/// (pagado_hasta, foto_*, estado) valen con su forma
/// textual si no bajan como String. Puras.
int? idSeguroBuscar(Object? v) =>
    v is num ? v.toInt() : int.tryParse('${v ?? ''}');

String? textoSeguroBuscar(Object? v) =>
    v == null ? null : (v is String ? v : '$v');

bool errorSyncPosteriorABajada(DateTime? errEnPared, DateTime? realInstante) {
  if (errEnPared == null) return false;
  if (realInstante == null) return true;
  final realHab =
      realInstante.isUtc ? aHabana(realInstante) : realInstante;
  return errEnPared.isAfter(realHab);
}

/// 1.39 (G1-04, nº74 del consolidado): partición ESTABLE de
/// resultados de búsqueda — los marcados `aproximado` (el
/// fallback tipográfico de buscarClientes) van SIEMPRE tras
/// los exactos, sea cual sea el orden elegido; dentro de cada
/// grupo se conserva el orden previo. PURO: testeable sin
/// pantalla.
List<Map<String, dynamic>> aproximadosAlFinal(
    List<Map<String, dynamic>> filas) {
  final exactos = <Map<String, dynamic>>[];
  final aproximados = <Map<String, dynamic>>[];
  for (final c in filas) {
    (c['aproximado'] == true ? aproximados : exactos).add(c);
  }
  return [...exactos, ...aproximados];
}


/// 1.50 (B4a-01): la franja y la hoja de filtros NO afirman
/// un cero antes de la primera búsqueda: sin buscar, los
/// conteos aún no existen y se dice «cargando», no «0».
String textoFranjaBuscar({
  required bool busco,
  required int total,
  required int filtrados,
  required bool hayFiltro,
}) {
  if (!busco) return 'Cargando clientes…';
  if (hayFiltro) return '$filtrados de $total clientes';
  return '$total clientes';
}

/// 1.50 (B4a-01): el conteo de una opción de la hoja de
/// filtros antes de buscar es «…», nunca «0».
String conteoHojaBuscar(bool busco, int n) => busco ? '$n' : '…';


/// 1.50 (B4a-04): destino del pre-llenado de Inscribir
/// desde el vacío de Buscar: una consulta de solo dígitos
/// es un teléfono SOLO si puede serlo; el resto, un
/// nombre. PURO.
/// 20×20 T3 · S02-02: antes bastaban ≥7 dígitos para
/// llamarlo teléfono — un carnet de 11 (o un fragmento
/// de 7) se prellenaba como teléfono y el alta nacía
/// con el dato en el campo equivocado. Ahora manda la
/// vara de la casa: sanitizarTelefono (8 dígitos 5/6,
/// con o sin prefijo 53) o no es teléfono.
({String? nombre, String? telefono}) prellenadoInscribirBuscar(
    String consulta) {
  final q = consulta.trim();
  if (q.isEmpty) return (nombre: null, telefono: null);
  final digitos = q.replaceAll(RegExp(r'\D'), '');
  final soloDigitos =
      q.replaceAll(RegExp(r'[\d\s+-]'), '').isEmpty;
  if (soloDigitos && sanitizarTelefono(digitos) != null) {
    return (nombre: null, telefono: sanitizarTelefono(digitos));
  }
  return (nombre: q, telefono: null);
}


/// 1.50 (B4a-10): el nombre corto del orden vigente de
/// Buscar — se pinta junto al menú «más» para que el
/// orden no viva solo dentro del menú. PURO.
String etiquetaOrdenBuscar(String orden) => switch (orden) {
      'venceAntes' => 'Vence antes',
      'vencidosPrimero' => 'Vencidos primero',
      'recientes' => 'Recientes',
      _ => 'Nombre',
    };


/// 1.50 (B4a-11): las lentes activas del Directorio como
/// datos — la fila de chips activos (con × por lente) se
/// pinta SOLO si hay alguna: sin filtros no ocupa espacio
/// permanente (regla de chips de Jc). PURO.
List<({String lente, String etiqueta})> lentesActivasBuscar({
  required String filtro,
  required String etiquetaFiltro,
  required String rangoEdad,
  required bool enNotas,
}) {
  final edadTxt = switch (rangoEdad) {
    'menores' => '<18 · Menores',
    '18-25' => 'Edad 18–25',
    '26-35' => 'Edad 26–35',
    '36-50' => 'Edad 36–50',
    '50+' => 'Edad 50+',
    _ => '',
  };
  return [
    if (filtro != 'todos') (lente: 'filtro', etiqueta: etiquetaFiltro),
    if (rangoEdad != 'todas') (lente: 'edad', etiqueta: edadTxt),
    if (enNotas) (lente: 'notas', etiqueta: 'En notas'),
  ];
}


/// 1.50 (B4a-13): segmentos del nombre con la parte que
/// casa con la consulta marcada — el resaltado se pinta
/// en menta sobre la fila. Casa por tokens sin tildes;
/// sin coincidencia, un solo segmento sin resaltar. PURO.
List<({String texto, bool resaltar})> segmentosResaltadosNombre(
    String nombre, String consulta) {
  final q = sinTildes(consulta.trim()).toLowerCase();
  if (q.isEmpty || nombre.isEmpty) {
    return [(texto: nombre, resaltar: false)];
  }
  final nombreN = sinTildes(nombre).toLowerCase();
  for (final token in q.split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    final i = nombreN.indexOf(token);
    if (i < 0) continue;
    return [
      if (i > 0) (texto: nombre.substring(0, i), resaltar: false),
      (
        texto: nombre.substring(i, i + token.length),
        resaltar: true
      ),
      if (i + token.length < nombre.length)
        (texto: nombre.substring(i + token.length), resaltar: false),
    ];
  }
  return [(texto: nombre, resaltar: false)];
}

/// 1.50 (B4a-13): extracto de la nota alrededor de la
/// coincidencia (la fusión de notas traía la fila sin
/// enseñar QUÉ casó). Null si la consulta no está en la
/// nota. PURO.
String? extractoNotaBuscar(String notas, String consulta,
    {int ventana = 30}) {
  final q = sinTildes(consulta.trim()).toLowerCase();
  if (q.isEmpty || notas.isEmpty) return null;
  final n = sinTildes(notas).toLowerCase();
  final i = n.indexOf(q);
  if (i < 0) return null;
  final desde = (i - ventana) < 0 ? 0 : i - ventana;
  final hasta =
      (i + q.length + ventana) > notas.length ? notas.length : i + q.length + ventana;
  final trozo = notas.substring(desde, hasta).replaceAll(RegExp(r'\s+'), ' ').trim();
  return '${desde > 0 ? '…' : ''}$trozo${hasta < notas.length ? '…' : ''}';
}


/// 1.50 (B4a-16): ¿hay que re-buscar tras un cobro desde
/// Buscar? Solo si el cobro se guardó Y hay filtros
/// activos (la fila puede salir de la lente). Sin
/// filtros, la fila se parchea en memoria con su sello
/// «Cobrado» (patrón de Listas); si se deshizo o se
/// canceló, nada cambió que la lista no sepa. PURO.
bool debeRebuscarTrasCobroBuscar({
  required bool guardado,
  required bool sinFiltros,
}) =>
    guardado && !sinFiltros;

class BuscarScreen extends StatefulWidget {
  /// 1.32 «Mostrador Táctico»: embebida = vista «Directorio»
  /// del Pilar 2 (sin su AppBar) y [filtroInicial] = el filtro
  /// de estado con el que nace (el Pulso del Día salta aquí
  /// con «vencidos»/«aldia» ya puesto: D-3 absorbido).
  final bool embebida;
  final String? filtroInicial;

  /// 1.50 (B4a-14): consulta con la que nace el Directorio
  /// (la lupa salta aquí con «Ver todos» trayendo su
  /// texto), con el patrón de [filtroInicial].
  final String? consultaInicial;
  const BuscarScreen(
      {super.key,
      this.embebida = false,
      this.filtroInicial,
      this.consultaInicial});
  @override
  State<BuscarScreen> createState() => _BuscarScreenState();
}

class _BuscarScreenState extends State<BuscarScreen>
    with WidgetsBindingObserver {
  final _q = TextEditingController();
  List<Map<String, dynamic>> _res = [];

  // 1.25 T11: conteo de nombres entre los resultados para
  // desambiguar homónimos (memoizado por la lista vigente:
  // _res se reasigna en cada búsqueda).
  List<Map<String, dynamic>>? _resContados;
  Map<String, int> _conteoNombres = {};
  Map<String, int> get conteoNombres {
    if (!identical(_resContados, _res)) {
      _resContados = _res;
      final m = <String, int>{};
      for (final c in _res) {
        final n = '${c['nombre'] ?? ''}'.trim().toLowerCase();
        m[n] = (m[n] ?? 0) + 1;
      }
      _conteoNombres = m;
    }
    return _conteoNombres;
  }
  bool _busco = false;
  // 1.50 (B4a-09): búsqueda EN CURSO — con resultados
  // viejos visibles no había señal de que la nueva
  // búsqueda corre; la pinta una línea de 2 dp bajo el
  // campo mientras _buscar no cierra.
  bool _buscando = false;
  // 1.36 H-C2 (136-597): la última búsqueda falló (lectura
  // del espejo): el vacío no debe fingir «sin resultados».
  bool _falloBusqueda = false;
  String _filtro = 'todos'; // todos | aldia | vencidos | porvencer |
  // sinfoto | sinmovil | sincarnet
  bool _enNotas = false; // v1.0.15: búsqueda avanzada en notas
  // 1.49 (A10-02·d): memo de notas normalizadas para la vía
  // de notas — sinTildes+minúsculas es función pura del texto
  // de la nota: con la misma nota el resultado es el mismo y
  // no se recalcula por cliente en cada debounce. Acotado:
  // al pasar de 2000 entradas se vacía (la nota editada entra
  // como texto nuevo, nunca se sirve una versión vieja).
  final Map<String, String> _notasNormCache = {};

  String _notasNorm(String notas) {
    final hit = _notasNormCache[notas];
    if (hit != null) return hit;
    final v = sinTildes(notas).toLowerCase();
    if (_notasNormCache.length >= 2000) _notasNormCache.clear();
    _notasNormCache[notas] = v;
    return v;
  }
  String _rangoEdad = 'todas'; // todas | menores | 18-25 | 26-35 | 36-50 | 50+
  // Bloque 1: contadores por estado (siempre visibles), frescura
  // de la lista, deslizables configurables y salto por letra.
  Map<String, int> _conteos = {};
  DateTime? _ultimoPull;
  // 1.35 (SP-00): la última bajada PARCIAL con filas
  // aplicadas (sello aparte del motor) y si la corrida
  // vigente murió por presupuesto — el cartel los nombra
  // en vez de gritar «sin bajar cambios» a secas.
  DateTime? _ultimoPullParcial;
  bool _bajadaCortadaPorPresupuesto = false;
  // SL-X2 (G02-2): la última corrida de sync dejó un error
  // VIGENTE (posterior a la última bajada buena, o sin
  // ninguna bajada buena): el espejo vacío de este teléfono
  // no prueba que no haya clientes — puede ser una sync
  // fallida, y el vacío no debe invitar a inscribir
  // duplicados.
  bool _syncFalloVigente = false;
  String _swipeDer = 'cobrar';
  String _swipeIzq = 'ninguna';
  // B1 (estéticas 1.19): aviso único del gesto deslizar.
  bool _mostrarAvisoSwipe = false;
  final _scroll = ScrollController();
  // 1.24.2 (paquete Buscar): orden a elegir, densidad compacta,
  // búsqueda avanzada plegada tras el botón de embudo y selección
  // múltiple para avisar por WhatsApp. Orden y densidad se
  // recuerdan entre visitas (meta local).
  String _orden = 'nombre'; // nombre | venceAntes | vencidosPrimero | recientes
  bool _compacta = false;
  bool _mostrarAvanzada = false;
  bool _modoSeleccion = false;
  final Set<int> _seleccionados = {};
  // Yunque de cambios 1.31 (M1): pausados en curso de la
  // última búsqueda (para el chip/anillo de la fila).
  Set<int> _pausados = {};
  // 1.50 (B4a-05): la última búsqueda no pudo verificar
  // las pausas (triestado F1E-23 sin salida persistente):
  // la franja vive hasta que una búsqueda las verifique.
  bool _pausasSinVerificar = false;
  // 1.36 H-B2 (136-603): ids que YA se animaron al entrar:
  // una fila nueva anima una vez; las conocidas no repiten
  // el fundido en cada búsqueda.
  final Set<int> _idsAnimados = {};
  // 1.25 T116 (F1-55): ids con aviso de WhatsApp YA
  // registrado hoy (el registro del día de la bandeja):
  // la fila lo enseña y el flujo en lote los salta.
  Set<int> _avisadosHoyIds = {};
  // 1.50 (B4a-16): cobrados en esta visita desde Buscar
  // (sello «Cobrado» de la fila, sin re-buscar).
  final Set<int> _cobradosSesionBuscar = {};
  // 1.35 (UI-06): últimos clientes abiertos desde el
  // Directorio (solo local, sin sync): con el campo vacío
  // se enseñan como fila «Recientes» sobre la lista.
  List<Map<String, dynamic>> _recientes = [];
  static const _kRecientesDirectorio = 'directorio_recientes_v1';
  static const _kMaxRecientesDirectorio = 5;

  Future<void> _cargarRecientes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = prefs.getStringList(_kRecientesDirectorio) ?? const [];
      if (ids.isEmpty) return;
      // 1.36 FICHA (136-211): Recientes resuelve sus
      // ≤5 ids UNO a uno (clientePorId), sin releer el
      // padrón entero en cada retorno a Buscar.
      // (Toca archivo del carril de campo: portar al fundir.)
      final porId = <int, Map<String, dynamic>>{};
      for (final s in ids) {
        final id = int.tryParse(s);
        if (id == null) continue;
        final c = await clientePorId(id);
        if (c != null) porId[id] = c;
      }
      if (!mounted) return;
      setState(() {
        // 1.39 (G-G-02): los recientes también son
        // padrón ofrecido: con sesión del banco solo
        // pasan los de prueba (filtro de pintura; el
        // guardado en prefs no se toca).
        // 1.39 (G1-11, nº78 del consolidado): ni ELIMINADOS
        // (clientePorId resuelve la fila del espejo aunque su
        // estado sea 'eliminado') ni PROTEGIDOS para el
        // no-dueño — la clave de prefs es compartida entre
        // sesiones del mismo teléfono y el reciente del dueño
        // reaparecía en la del entrenador. Filtro de pintura:
        // el guardado no se toca.
        _recientes = padronOfrecibleBanco(
          [
            for (final s in ids)
              if (porId[int.tryParse(s)] != null)
                porId[int.tryParse(s)]!,
          ]
              .where((c) =>
                  !LocalDb.esEliminadoDe(c) && !esVistaProtegida(c))
              .toList(),
          sesionBanco: AuthService().esSesionBanco,
        );
      });
    } catch (_) {
      // Sin recientes legibles, el Directorio abre como
      // siempre: la lista completa.
    }
  }

  Future<void> _registrarReciente(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = [
        '$id',
        ...(prefs.getStringList(_kRecientesDirectorio) ?? const [])
            .where((s) => s != '$id'),
      ].take(_kMaxRecientesDirectorio).toList();
      await prefs.setStringList(_kRecientesDirectorio, ids);
      await _cargarRecientes();
    } catch (_) {}
  }

  void _abrirFichaReciente(Map<String, dynamic> c) {
    final id = idSeguroBuscar(c['id']);
    if (id == null) return;
    _registrarReciente(id);
    Navigator.of(context)
        .push(RutaIron(
            builder: (_) =>
                FichaScreen(clienteId: id, origenHero: 'buscar')))
        .then((_) {
      if (mounted) {
        _buscar();
        _cargarRecientes();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    // 1.32: el filtro pedido por el marco (salto con contexto
    // desde el Pulso del Día) se aplica ANTES de la primera
    // búsqueda; un valor desconocido se ignora.
    final f = widget.filtroInicial;
    if (f != null &&
        const {
          'todos',
          'aldia',
          'vencidos',
          'porvencer',
          'sinfoto',
          'sinmovil',
          'sincarnet'
        }.contains(f)) {
      _filtro = f;
    }
    // 1.50 (B4a-14): la consulta inicial se escribe antes
    // de la primera búsqueda (que la lee de _q).
    if ((widget.consultaInicial ?? '').trim().isNotEmpty) {
      _q.text = widget.consultaInicial!.trim();
    }
    _cargarConfig();
    _buscar(); // lista completa por defecto
    _cargarRecientes(); // 1.35 (UI-06)
    // 1.35 (SP-00): el sello de frescura se relee al
    // volver a la app (la pantalla vive en un IndexedStack
    // y su initState no vuelve a correr tras una sync de
    // fondo: el cartel medía la foto del nacimiento).
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(BuscarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 1.35 (SP-00): la cáscara reconstruye el pilar al
    // reactivarlo (didUpdateWidget): releer el sello.
    unawaited(_refrescarSello());
    // 1.36 H-C2 (136-595): si el marco salta con OTRO
    // filtro inicial (Pulso del Día con la vista ya
    // montada), se aplica y se rebusca: antes solo valía
    // el de initState y el salto caía en el filtro viejo.
    final f = widget.filtroInicial;
    if (f != oldWidget.filtroInicial &&
        f != null &&
        const {
          'todos',
          'aldia',
          'vencidos',
          'porvencer',
          'sinfoto',
          'sinmovil',
          'sincarnet'
        }.contains(f) &&
        f != _filtro) {
      setState(() => _filtro = f);
      unawaited(_buscar());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refrescarSello());
      // 1.50 (B4a-08): los recientes también se releen al
      // volver a la app — la pantalla vive en un
      // IndexedStack y su foto (nombre/foto del reciente)
      // quedaba congelada en la del initState aunque la
      // sync hubiera traído datos nuevos.
      unawaited(_cargarRecientes());
    }
  }

  /// 1.35 (SP-00): relee la foto de frescura ENTERA con el
  /// criterio único del motor (ultimaBajadaReal: la más
  /// reciente entre la sync completa buena y la bajada
  /// limpia), la última bajada parcial y si la corrida
  /// vigente murió por presupuesto.
  // A10-09·d (OPT): generación del sello — se lanza desde
  // varios sitios (initState, didUpdateWidget, resumed,
  // tras buscar…) sin dedupe: dos refrescos solapados
  // podían terminar en orden inverso y el VIEJO pisaba la
  // foto más reciente. Cada llamada captura su generación
  // y solo aplica si sigue siendo la última.
  int _genSello = 0;

  Future<void> _refrescarSello() async {
    final gen = ++_genSello;
    try {
      final real = await SyncEngine.instance.ultimaBajadaReal();
      final parcialTs =
          await LocalDb.instance.getMeta('ultimo_pull_parcial_ts');
      final errCodigo =
          await LocalDb.instance.getMeta('last_sync_error');
      final errTs = await LocalDb.instance.getMeta('last_sync_error_ts');
      if (!mounted || gen != _genSello) return;
      final parcial =
          parcialTs == null ? null : _pullEnHabana(parcialTs);
      final errEn = errTs == null ? null : _pullEnHabana(errTs);
      // 1.36 H-C2 (136-594): errEn está en PARED Habana y
      // `real` es un instante: compararlos tal cual desfasa
      // 4-5 h según la zona del teléfono. La comparación se
      // hace con AMBOS en pared Habana.
      final realHab =
          real == null ? null : (real.isUtc ? aHabana(real) : real);
      setState(() {
        // FIN-28: el instante del motor viene de tryParse
        // (UTC si trae offset); se normaliza a pared
        // Habana como hacía la lectura directa de la meta.
        _ultimoPull = realHab;
        _ultimoPullParcial = parcial;
        // La corrida cortada solo «vigente» si su error es
        // posterior a la última bajada buena (si no, ya la
        // tapó una bajada limpia y no hay nada que decir).
        _bajadaCortadaPorPresupuesto =
            errCodigo == 'presupuesto_agotado' &&
                errorSyncPosteriorABajada(errEn, real);
        // SL-X2 (G02-2): cualquier error de corrida vigente
        // (no solo el de presupuesto) marca la lista como no
        // verificada a efectos del estado vacío.
        _syncFalloVigente = errCodigo != null &&
            errCodigo.isNotEmpty &&
            errorSyncPosteriorABajada(errEn, real);
      });
    } catch (_) {
      // A10-24·d: el catch vacío conservaba la foto vieja
      // como VERIFICADA — frescura falsa que invita a
      // inscribir duplicados. Si la lectura falla, el
      // sello pasa a «sin verificar» (el estado existente:
      // _ultimoPull en null), no se queda el verificado
      // anterior.
      if (mounted && gen == _genSello) {
        setState(() {
          _ultimoPull = null;
          _syncFalloVigente = true;
        });
      }
    }
  }

  /// Bloque 1: config local de deslizables + última bajada
  /// registrada por el motor de sync (meta ultimo_pull_ts).
  /// Un valor guardado fuera de la lista cerrada se ignora y
  /// vuelve al default (nunca se ejecuta una acción desconocida).
  Future<void> _cargarConfig() async {
    // Yunque Exhaustivo 1.35 (hallazgo de contraste de suite):
    // esta carga de preferencias nace sin red desde initState —
    // si una lectura falla (BD cerrándose, espejo en migración),
    // el futuro sin catch quedaba como error asíncrono sin
    // dueño y la pantalla perdía sus defaults en silencio. La
    // carga es de preferencias: ante cualquier fallo se queda
    // con los valores por defecto, como hace el método hermano
    // de arriba (catch vacío deliberado).
    try {
      await _cargarConfigInterno();
    } catch (_) {}
  }

  Future<void> _cargarConfigInterno() async {
    final ordenPrevio = _orden;
    const cerrada = {'ninguna', 'cobrar', 'diario', 'venta', 'editar'};
    final der = await PerfilService.instance.getSwipeBuscarDer();
    final izq = await PerfilService.instance.getSwipeBuscarIzq();
    final ordenGuardado =
        await LocalDb.instance.getMeta('buscar_orden');
    final compactaGuardada =
        await LocalDb.instance.getMeta('buscar_compacta');
    if (!mounted) return;
    setState(() {
      _swipeDer = cerrada.contains(der) ? der : 'cobrar';
      _swipeIzq = cerrada.contains(izq) ? izq : 'ninguna';
      const ordenes = {
        'nombre',
        'venceAntes',
        'vencidosPrimero',
        'recientes'
      };
      if (ordenGuardado != null && ordenes.contains(ordenGuardado)) {
        _orden = ordenGuardado;
      }
      _compacta = compactaGuardada == '1';
    });
    // 1.36 H-C2 (136-596): si el orden guardado difiere del
    // usado en la carga ya pintada, se reaplica sobre los
    // resultados presentes (antes la lista nacía con el
    // orden por defecto y el guardado solo valía en la
    // siguiente búsqueda). Con notas manda la relevancia,
    // como en _buscar.
    if (_orden != ordenPrevio &&
        _res.isNotEmpty &&
        !(_enNotas && _q.text.trim().isNotEmpty)) {
      final r = [..._res];
      _aplicarOrden(r);
      if (mounted) setState(() => _res = r);
    }
    // B1 (estéticas 1.19): aviso único la primera vez que hay
    // deslizables configurados. Se marca visto al mostrarse, así
    // no vuelve aunque no lo cierre.
    final visto = await LocalDb.instance.getMeta('aviso_swipe_visto');
    if (!mounted) return;
    if ((visto ?? '').isEmpty &&
        (_swipeDer != 'ninguna' || _swipeIzq != 'ninguna')) {
      // A10-25·d (1.50): el aviso se marca visto DESPUÉS de
      // mostrarlo, no antes — antes el setMeta iba primero y
      // un fallo (o morir la pantalla entre medias) dejaba el
      // aviso marcado sin haberse visto nunca. Si la
      // escritura falla, no queda marcado: se reintenta en la
      // próxima carga, sin bloquear.
      setState(() => _mostrarAvisoSwipe = true);
      try {
        await LocalDb.instance.setMeta('aviso_swipe_visto', '1');
      } catch (e) {
        AppLog.error('buscar', 'aviso_swipe_marcar_fallo', d: '$e');
      }
    }
    // 1.35 (SP-00): la foto de frescura, con el criterio
    // único del motor (antes esta pantalla leía la meta
    // cruda una sola vez al nacer).
    await _refrescarSello();
  }

  /// A10-25·d (1.50): persistir una preferencia de Buscar con
  /// confirmación honesta — si la escritura falla, se revierte
  /// el cambio en pantalla y se avisa discreto, en vez de
  /// descartar el futuro de setMeta y darlo por guardado.
  Future<void> _guardarMetaBuscar(
      String clave, String valor, VoidCallback revertir) async {
    try {
      await LocalDb.instance.setMeta(clave, valor);
    } catch (e) {
      AppLog.error('buscar', 'guardar_meta_fallo', d: '$e');
      if (!mounted) return;
      setState(revertir);
      mostrarSnack(context,
          'No se pudo guardar esa preferencia en este teléfono.',
          significado: SignificadoChip.alerta);
    }
  }

  int _gen = 0;

  // D-09 (1.21): debounce de tecleo — buscar en cada tecla
  // cargaba el espejo completo varias veces por palabra.
  Timer? _debounceBusqueda;

  void _buscarConDebounce() {
    // 1.36 H-B2 (136-605): al cambiar la consulta, la
    // selección anterior deja de tener sentido (sus filas
    // pueden ni estar): se limpia en vez de quedar invisible
    // con el contador vivo en otra lista.
    if (_seleccionados.isNotEmpty) {
      setState(() {
        _seleccionados.clear();
        _modoSeleccion = false;
      });
    }
    _debounceBusqueda?.cancel();
    _debounceBusqueda =
        Timer(const Duration(milliseconds: 200), _buscar);
  }

  void _limpiarSeleccionPorFiltro() {
    if (_seleccionados.isNotEmpty) {
      _seleccionados.clear();
      _modoSeleccion = false;
    }
  }

  /// 1.36 H-C2 (136-597): red de error de la búsqueda —
  /// un fallo de lectura no deja la lista vieja ni el vacío
  /// mudo: con lista presente avisa en sencillo y sin lista
  /// levanta el estado de error con reintento.
  Future<void> _buscar() async {
    // A10-20·d: la generación vigente al entrar — _buscarInterno
    // suma UNA (la suya); si al salir hay más, una búsqueda
    // POSTERIOR ya manda y ni el éxito ni el catch de esta
    // tocan su estado (fuera el snack de fallo obsoleto).
    final genPrevia = _gen;
    bool obsoleta() => _gen > genPrevia + 1;
    if (mounted && !_buscando) setState(() => _buscando = true);
    try {
      await _buscarInterno();
      if (obsoleta()) return;
      if (mounted && _falloBusqueda) {
        setState(() => _falloBusqueda = false);
      }
    } catch (e) {
      if (obsoleta()) return;
      if (!mounted) return;
      if (_res.isNotEmpty) {
        mostrarSnack(context, mensajeErrorAmable(e),
            significado: SignificadoChip.error);
      } else {
        setState(() => _falloBusqueda = true);
      }
    } finally {
      // 1.50 (B4a-09): solo apaga el indicador la búsqueda
      // vigente (una posterior ya lo mantiene encendido).
      if (mounted && !obsoleta() && _buscando) {
        setState(() => _buscando = false);
      }
    }
  }

  Future<void> _buscarInterno() async {
    // v1.3.1: descartar resultados obsoletos (race condition).
    final gen = ++_gen;
    final q = _q.text.trim();
    // Argón Clientes #12: si lo pegado es un TELÉFONO con
    // formato (+53 5819 1577, 5 819 1577…), la búsqueda va por
    // sus 8 dígitos limpios (así se guarda en la ficha): con
    // los espacios y el prefijo no coincidía con nada.
    var qBusqueda = q;
    final digitos = q.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitos.length == 10 && digitos.startsWith('53')) {
      qBusqueda = digitos.substring(2);
    } else if (digitos.length == 8 && q != digitos) {
      qBusqueda = digitos;
    }
    // 1.28 (M4-A9): con texto, la búsqueda es la tolerante
    // de la casa (buscarClientes: multi-token insensible a
    // tildes, FTS5 y respaldo de typos en isolate) —
    // listaClientes(q) era subcadena simple y «jose perez»
    // no encontraba a «José Pérez». Sin texto se conserva
    // la foto completa del padrón (buscarClientes('') = []).
    var r = qBusqueda.isEmpty
        ? await listaClientes('')
        : await buscarClientes(qBusqueda);
    if (gen != _gen) return;
    // 1.39 (G-G-02): con sesión del banco, el padrón
    // ofrecido es solo el de prueba — el filtro va en la
    // CARGA, antes de la fusión de notas, de los conteos
    // y de los filtros de estado (no ocultando filas ya
    // pintadas): un cliente real ni siquiera entra en la
    // foto sobre la que esta pantalla cuenta y clasifica.
    final sesionBanco = AuthService().esSesionBanco;
    r = padronOfrecibleBanco(r, sesionBanco: sesionBanco);
    // D-09 (1.21): la lista completa se carga UNA vez por
    // búsqueda aunque la pidan dos rutas (notas e id exacto).
    List<Map<String, dynamic>>? todosCache;
    Future<List<Map<String, dynamic>>> todos() async =>
        todosCache ??= padronOfrecibleBanco(await listaClientes(''),
            sesionBanco: sesionBanco);
    // v1.0.15: búsqueda avanzada — también en notas.
    if (_enNotas && q.isNotEmpty) {
      // 1.37 (137-24): la vía de notas casa como la de
      // nombres — sin tildes en ambos lados («camion»
      // encuentra «camión» en la nota). Era el residuo
      // literal de la misma pieza que Listas.
      final nq = sinTildes(q).toLowerCase();
      final todosL = await todos();
      if (gen != _gen) return;
      final vistos = <dynamic>{for (final c in r) c['id']};
      // Cliente protegido (2026-10-26, Protegido 2 H2): las notas
      // de un protegido nunca lo hacen aparecer en la búsqueda.
      final extra = todosL.where((c) =>
          !vistos.contains(c['id']) &&
          !esVistaProtegida(c) &&
          _notasNorm('${c['notas'] ?? ''}').contains(nq));
      r = [...r, ...extra];
      r.sort(
          compararPorNombre);
      // 1.39 (G1-04): también en la vía de notas los
      // aproximados quedan tras los exactos.
      r = aproximadosAlFinal(r);
    }
    // 1.29 (FB-02 · D-B1-01): la BASE de los conteos de
    // cabecera se captura AQUÍ — tras la fusión de notas y
    // ANTES de todo filtro. Los filtros reasignan `r` a
    // listas nuevas, así que la referencia queda intacta.
    final baseConteos = r;
    // 20×20 T2 · S02-11: el predicado de banda de edad,
    // compartido por el filtro de la lista y por la base
    // de conteos: los conteos corrían sobre la base SIN
    // la banda y no describían lo que la lista enseña
    // con la edad puesta.
    bool cumpleBandaEdad(Map<String, dynamic> c) {
      // Cliente protegido (2026-10-26, Protegido 2 H2): la edad
      // sale del carnet, que es dato protegido.
      if (esVistaProtegida(c)) return false;
      final edad = edadDeCarnet('${c['carnet'] ?? ''}');
      if (edad == null) return false;
      switch (_rangoEdad) {
        // 1.25 T116 (F1-53): los menores existen como
        // categoría (tarifa propia) y no se podían aislar:
        // los rangos empezaban en 18.
        case 'menores':
          return edad < 18;
        case '18-25':
          return edad >= 18 && edad <= 25;
        case '26-35':
          return edad >= 26 && edad <= 35;
        case '36-50':
          return edad >= 36 && edad <= 50;
        case '50+':
          // P-GES-37: «50+» INCLUYE los 50 (antes era > 50).
          return edadEnBanda(edad, '50+');
        default:
          return true;
      }
    }
    // Yunque de cambios 1.31 (M1): el conjunto de pausados en
    // curso (espejo solo-dueño; en el teléfono del entrenador
    // sale vacío y nada cambia) para que el filtro «vencidos»
    // y los conteos del directorio no clasifiquen como vencido
    // a quien está en pausa aprobada — la misma exclusión de
    // los predicados centrales de negocio.dart.
    // F1E-23: triestado — con el espejo ilegible el
    // conjunto sale vacío PERO marcado sin verificar, y
    // la carga lo dice: nadie se clasifica «vencido» a
    // ciegas sin que quede constancia en pantalla.
    final pausadosR = await CongelacionesService.instance
        .idsCongeladosEnCurso(ahoraHabana());
    final pausados = pausadosR.datos;
    if (gen != _gen) return;
    if (!pausadosR.ok && mounted) {
      mostrarSnack(
          context,
          'Las pausas por congelación quedaron sin '
          'verificar en esta carga (fallo de lectura '
          'local).',
          significado: SignificadoChip.alerta);
    }
    // Filtros de estado de mensualidad.
    // v1.3.1: sin fecha = vencido (no "al día").
    // 1.43: la familia «ficha incompleta» (sinfoto,
    // sinmovil, sincarnet) NO entra por esta puerta — no
    // es estado de mensualidad; tiene su bloque propio
    // más abajo, tras el de edad.
    if (_filtro != 'todos' &&
        _filtro != 'sinfoto' &&
        _filtro != 'sinmovil' &&
        _filtro != 'sincarnet') {
      r = r.where((c) {
        // Cliente protegido (2026-10-26, Protegido 2 H2): ningún
        // filtro de estado lo deja pasar (su estado no se revela).
        if (esVistaProtegida(c)) return false;
        // FIN-28 de Argón (1.20): la Casa pasa el filtro «al
        // día» y ningún otro de estado.
        if (esCuentaCasa(c)) return _filtro == 'aldia';
        // Yunque de cambios 1.31 (M1): el cliente en pausa
        // aprobada en curso no es «vencido» en el directorio
        // (misma regla que los predicados de Listas): queda
        // fuera de ese filtro; en «todos» y en los demás
        // filtros sigue saliendo por su fecha, como antes.
        final dias = diasRestantes(textoSeguroBuscar(c['pagado_hasta']));
        switch (_filtro) {
          case 'aldia':
            return dias != null && dias > kVentanaPorVencerDias;
          case 'vencidos':
            return (dias == null || dias < 0) &&
                !pausados.contains(idSeguroBuscar(c['id']));
          case 'porvencer':
            // Yunque 1.34 (C5-1): la pausa en curso TAMBIÉN
            // sale de «por vencer» (la rama de vencidos ya la
            // excluía desde M1; esta quedó atrás y la pantalla
            // se contradecía con la ficha y con Listas).
            return dias != null &&
                dias >= 0 &&
                dias <= kVentanaPorVencerDias &&
                !pausados.contains(idSeguroBuscar(c['id']));
          default:
            return true;
        }
      }).toList();
    }
    // v1.0.15: filtro por rango de edad (edad desde el carnet).
    // S02-11: el predicado es cumpleBandaEdad (arriba),
    // compartido con la base de conteos.
    if (_rangoEdad != 'todas') {
      r = r.where(cumpleBandaEdad).toList();
    }
    // v1.1 fix: solo clientes sin foto asignada. Antes verificaba
    // el caché local, así que clientes CON foto pero sin descargar
    // aparecían erróneamente aquí. Yunque 3 (K5-8): el criterio es
    // el predicado compartido clienteSinFotoBuscar — sin foto en el
    // servidor Y sin foto local de este teléfono.
    // 1.43: el bloque juzga TODA la familia «ficha incompleta»
    // (sin foto, sin móvil, sin carnet), cada una con su
    // predicado compartido con el contador.
    if (_filtro == 'sinfoto' ||
        _filtro == 'sinmovil' ||
        _filtro == 'sincarnet') {
      r = r.where((c) {
        // Ronda 17 M7-H2: la familia de completitud tampoco
        // deja pasar protegidos (como el filtro sinfoto).
        if (esVistaProtegida(c)) return false;
        switch (_filtro) {
          case 'sinmovil':
            return clienteSinMovilBuscar(c);
          case 'sincarnet':
            return clienteSinCarnetBuscar(c);
          default:
            // Yunque 3 (K5-8): «sin foto» con el predicado
            // compartido (también foto_local).
            return clienteSinFotoBuscar(c);
        }
      }).toList();
    }
    // 1.24.2: orden a elegir (antes del rescate por id exacto,
    // que siempre manda y deja su cliente primero). Con la
    // búsqueda en notas activa manda la relevancia (nombre
    // primero, notas después), no el orden elegido.
    if (!(_enNotas && q.isNotEmpty)) {
      _aplicarOrden(r);
    }
    // F11 (1.20): si lo escrito es un número que coincide
    // EXACTO con el id de un cliente, ese cliente va PRIMERO
    // (y entra aunque la búsqueda normal no lo trajera):
    // abrir la ficha desde un id copiado de una captura, de
    // la nómina o de un error. La ficha aplica la vista
    // protegida si corresponde, como siempre.
    // Argón Clientes #2: con un FILTRO activo (estado, edad o
    // sin foto) el rescate NO inyecta desde fuera: el filtro
    // es una lente deliberada y colar un «al día» bajo el chip
    // «Vencidos» (o un protegido que el filtro excluye)
    // contradice lo que la pantalla está afirmando. Sin
    // filtros, el rescate sigue como se diseñó.
    final sinFiltros = _filtro == 'todos' && _rangoEdad == 'todas';
    if (RegExp(r'^\d+$').hasMatch(q)) {
      final idBuscado = int.tryParse(q);
      if (idBuscado != null) {
        final i = r.indexWhere(
            (c) => idSeguroBuscar(c['id']) == idBuscado);
        if (i > 0) {
          r.insert(0, r.removeAt(i));
        } else if (i < 0 && sinFiltros) {
          // 1.49 (A10-03·d): el rescate resuelve el id concreto
          // con clientePorId en vez de releer el padrón entero.
          // Se conservan las dos lentes que el padrón aplicaba:
          // solo entra un cliente ACTIVO (listaClientes sale de
          // mirrorPorEstado 'activo': estado 'activo' o sin
          // estado) y, con sesión del banco, solo si es
          // ofrecible (padronOfrecibleBanco, como en todos()).
          final porIdCrudo = await clientePorId(idBuscado);
          if (gen != _gen) return;
          final porId = porIdCrudo == null ||
                  !(porIdCrudo['estado'] == 'activo' ||
                      porIdCrudo['estado'] == null)
              ? const <Map<String, dynamic>>[]
              : padronOfrecibleBanco([porIdCrudo],
                  sesionBanco: sesionBanco);
          if (porId.isNotEmpty) r = [...porId, ...r];
        }
      }
    }
    // 1.28 (M4-A9/R1M4-B1): los conteos se calculan AQUÍ,
    // DESPUÉS del rescate por id exacto y de la fusión
    // de notas — antes el rescate podía AÑADIR un cliente
    // tras contar y la cabecera decía N enseñando N+1.
    // Bloque 1: contadores por estado (sobre la búsqueda,
    // ANTES del filtro de estado: siempre visibles).
    // 1.29 (FB-02 · D-B1-01): esa promesa se cumple por fin
    // del todo — el cálculo (puro, conteosDeBuscar) corre
    // sobre la BASE capturada antes de los filtros cuando
    // hay alguno activo; sin filtros, la lista final (con
    // el rescate ya aplicado) ES la base y se cuenta ella,
    // conservando la corrección de la 1.28.
    // S02-11: con banda de edad activa, la base de los
    // conteos lleva la banda aplicada (el filtro de
    // ESTADO no: los conteos por estado describen la
    // búsqueda dentro de la banda, como FB-02 promete
    // para el estado).
    final conteos = conteosDeBuscar(
        sinFiltros
            ? r
            : _rangoEdad == 'todas'
                ? baseConteos
                : baseConteos.where(cumpleBandaEdad).toList(),
        congelados: pausados);
    // 1.25 T116 (F1-55): ids ya avisados hoy según el
    // registro del día (SQLite de la bandeja).
    final tocados =
        await LocalDb.instance.avisosWaContactados(hoyHabanaIso());
    final idsHoy = <int>{
      for (final k in tocados)
        if (int.tryParse(k.split('_').last) != null)
          int.parse(k.split('_').last),
    };
    if (mounted && gen == _gen) {
      setState(() {
        _res = r;
        _busco = true;
        _conteos = conteos;
        _avisadosHoyIds = idsHoy;
        _pausados = pausados;
        _pausasSinVerificar = !pausadosR.ok;
      });
    }
  }

  /// 1.25 T116 (F1-52): el estado vacío según la causa —
  /// antes todo vacío culpaba a la búsqueda («prueba con
  /// otro nombre») aunque lo causara un filtro o un espejo
  /// aún sin clientes, y no ofrecía salida.
  /// SL-X2 (G02-2): la lista no está verificada si nunca
  /// bajó una sync completa o si la última corrida dejó un
  /// error vigente: el espejo vacío puede ser una sync
  /// fallida, no un gym sin clientes.
  bool get _sinVerificar => _ultimoPull == null || _syncFalloVigente;

  Widget _vacioBuscar() {
    // 1.36 H-C2 (136-597): el fallo de búsqueda se dice
    // como fallo, con reintento — no como «sin resultados».
    if (_falloBusqueda) {
      return EstadoError(
        titulo: 'No se pudo buscar',
        detalle: 'La lista no se pudo leer en este teléfono.',
        onReintentar: () => unawaited(_buscar()),
      );
    }
    // 1.36 H-B2 (136-598): antes de la primera búsqueda no
    // hay vacío que afirmar: esqueleto de carga.
    if (!_busco) {
      return const Padding(
        padding: EdgeInsets.all(AppEspacio.lg),
        child: SkeletonLista(items: 3),
      );
    }
    final totalEspejo = _conteos['todos'] ?? 0;
    final conFiltros = _filtro != 'todos' || _rangoEdad != 'todas';
    // 136-598: «sin verificar» se evalúa ANTES que la rama de
    // filtros (con filtros activos y espejo sin verificar, el
    // vacío culpaba al filtro de un espejo que no bajó).
    // 1.50 (B4a-04): «sin verificar» ya no exige la
    // consulta vacía — con texto tecleado y el espejo sin
    // verificar, el vacío caía en «Sin resultados» e
    // invitaba a inscribir a quien puede existir ya.
    if (_busco && totalEspejo == 0 && _sinVerificar) {
      // SL-X2 (G02-2): sin verificar NO se invita a
      // inscribir (duplicaría clientes que sí existen en
      // el servidor): se dice la verdad y la salida es
      // reintentar la verificación.
      return EstadoVacio(
        icono: Icons.cloud_off_rounded,
        titulo: 'Lista sin verificar',
        subtitulo:
            'Este teléfono aún no ha podido bajar la lista del servidor: puede haber clientes que aquí no se ven. Revisa la conexión y reinténtalo antes de inscribir a nadie.',
        textoAccion: 'Reintentar',
        onAccion: () {
          unawaited(_refrescarSello());
          _buscar();
        },
      );
    }
    if (_busco &&
        totalEspejo == 0 &&
        !conFiltros &&
        _q.text.trim().isEmpty) {
      return EstadoVacio(
        icono: Icons.people_outline_rounded,
        titulo: 'Aún no hay clientes en este teléfono',
        subtitulo:
            'Actualiza la lista o inscribe el primero.',
        textoAccion: 'Inscribir cliente',
        onAccion: () => Navigator.of(context)
            .push(RutaIron(
                builder: (_) => const InscribirScreen()))
            .then((_) => _buscar()),
      );
    }
    if (conFiltros) {
      // 1.50 (B4a-04): con búsqueda tecleada, esta rama ya
      // no la tapa: el subtítulo la nombra y la acción
      // limpia TAMBIÉN la consulta y el modo notas (antes
      // «Quitar filtros» dejaba la búsqueda puesta y el
      // vacío parecía no responder).
      final conTexto = _q.text.trim().isNotEmpty;
      return EstadoVacio(
        icono: Icons.filter_alt_off_rounded,
        titulo: 'Nadie cumple este filtro',
        subtitulo: conTexto
            ? 'Ningún cliente coincide con «${_q.text.trim()}» '
                'y los filtros elegidos.'
            : 'Ningún cliente coincide con los filtros elegidos.',
        textoAccion: conTexto ? 'Quitar filtros y búsqueda' : 'Quitar filtros',
        onAccion: () {
          setState(() {
            _filtro = 'todos';
            _rangoEdad = 'todas';
            if (conTexto) {
              _q.clear();
              _enNotas = false;
            }
          });
          _buscar();
        },
      );
    }
    return EstadoVacio(
      ilustracion: 'assets/vacio_lupa.webp',
      icono: Icons.search_off_rounded,
      titulo: _busco ? 'Sin resultados' : 'Busca un cliente',
      subtitulo: _busco
          // 1.28 (M4-C4): sin resultados con búsqueda
          // activa, el vacío ofrece la salida natural:
          // ¿es un cliente nuevo?
          ? 'Prueba con otro nombre, carnet o teléfono. '
              '¿Es un cliente nuevo?'
          : null,
      textoAccion: _busco ? 'Inscribir a esta persona' : null,
      onAccion: _busco
          ? () {
              // 1.50 (B4a-04): Inscribir nace con lo
              // tecleado (nombre o teléfono según su forma).
              final pre = prellenadoInscribirBuscar(_q.text);
              Navigator.of(context)
                  .push(RutaIron(
                      builder: (_) => InscribirScreen(
                          nombreInicial: pre.nombre,
                          telefonoInicial: pre.telefono)))
                  .then((_) => _buscar());
            }
          : null,
    );
  }

  /// 1.25 T116 (F1-51): el texto del aviso del gesto, desde
  /// las acciones configuradas (vacío en una dirección =
  /// esa dirección no hace nada y no se nombra).
  String _textoAvisoSwipe() {
    // 1.36 H-B2 (136-602): el rótulo dice la dirección de
    // cada acción configurada («→ Cobrar · ← Venta»).
    final partes = <String>[
      if (_etiquetaSwipeAccion(_swipeDer).isNotEmpty)
        '→ ${_etiquetaSwipeAccion(_swipeDer)}',
      if (_etiquetaSwipeAccion(_swipeIzq).isNotEmpty)
        '← ${_etiquetaSwipeAccion(_swipeIzq)}',
    ];
    if (partes.isEmpty) {
      return 'Desliza una fila para ver sus acciones';
    }
    return 'Desliza una fila: ${partes.join(' · ')}';
  }

  /// 1.24.2: aplica el orden elegido a la lista ya filtrada.
  /// Comparadores por clave (transitivos): el protegido nunca
  /// revela su estado por la posición — en «vence antes» va al
  /// final por nombre y en «vencidos primero» cae en su propio
  /// grupo final, también por nombre.
  void _aplicarOrden(List<Map<String, dynamic>> r) {
    switch (_orden) {
      case 'venceAntes':
        // 1.49 (A10-01·d): decorate-sort — la clave se calcula
        // UNA vez por cliente (antes: esVistaProtegida/
        // esCuentaCasa por cada comparación del sort). Mismo
        // comparador final, mismo orden.
        final decorados = <({Map<String, dynamic> c, String clave})>[
          for (final c in r)
            (
              c: c,
              // 1.28 (M4-A9/R1M4-B2): la Cuenta a la Casa tampoco
              // «vence antes» — no vence nunca; con clave '' (sin
              // fecha) encabezaba la lista. Va al final, como el
              // protegido, desempatando por nombre.
              clave: (esVistaProtegida(c) || esCuentaCasa(c))
                  ? '~~~~'
                  : '${c['pagado_hasta'] ?? ''}',
            ),
        ];
        decorados.sort((a, b) {
          final cmp = a.clave.compareTo(b.clave);
          return cmp != 0 ? cmp : compararPorNombre(a.c, b.c);
        });
        r.setAll(0, [for (final d in decorados) d.c]);
      case 'vencidosPrimero':
        // 1.49 (A10-01·d): decorate-sort — grupo y fecha se
        // calculan UNA vez por cliente (antes: diasRestantes
        // por cada comparación). Mismo orden final.
        int grupoDe(Map<String, dynamic> c) {
          if (esVistaProtegida(c)) return 4;
          if (esCuentaCasa(c)) return 3;
          final d = diasRestantes(textoSeguroBuscar(c['pagado_hasta']));
          if (d == null || d < 0) return 0;
          if (d <= kVentanaPorVencerDias) return 1;
          return 2;
        }

        final decorados = <({Map<String, dynamic> c, int grupo, String ph})>[
          for (final c in r)
            (
              c: c,
              grupo: grupoDe(c),
              ph: '${c['pagado_hasta'] ?? ''}',
            ),
        ];
        decorados.sort((a, b) {
          if (a.grupo != b.grupo) return a.grupo.compareTo(b.grupo);
          if (a.grupo <= 1) {
            final cmp = a.ph.compareTo(b.ph);
            if (cmp != 0) return cmp;
          }
          return compararPorNombre(a.c, b.c);
        });
        r.setAll(0, [for (final d in decorados) d.c]);
      case 'recientes':
        r.sort((a, b) {
          final ia = idSeguroBuscar(a['id']) ?? 0;
          final ib = idSeguroBuscar(b['id']) ?? 0;
          final cmp = ib.compareTo(ia);
          return cmp != 0 ? cmp : compararPorNombre(a, b);
        });
      default:
        r.sort(compararPorNombre);
    }
    // 1.39 (G1-04): tras el orden elegido, los aproximados
    // bajan tras los exactos (partición estable: el orden
    // elegido manda DENTRO de cada grupo).
    final particion = aproximadosAlFinal(r);
    r.setAll(0, particion);
  }

  /// Botón "Actualizar": baja cambios del servidor y recarga la lista.
  // 1.36 H-B2 (136-604): actualización en curso — el botón
  // de refresco se liga a este estado (progreso + disabled)
  // y un segundo toque no duplica la corrida.
  bool _actualizando = false;

  Future<void> _actualizar() async {
    if (_actualizando) return;
    setState(() => _actualizando = true);
    try {
      await _actualizarFlujo();
      // 1.50 (B4a-08): tras actualizar, los recientes se
      // releen con los datos nuevos (su foto no se queda
      // en la del nacimiento de la pantalla).
      unawaited(_cargarRecientes());
    } finally {
      if (mounted) setState(() => _actualizando = false);
    }
  }

  Future<void> _actualizarFlujo() async {
    // v1.3.1: manejar fallo de red (offline-first en Cuba).
    try {
      // 1.34 Campo 2 (P-7): regla de Jc — con datos
      // frescos (≤10 min) el gesto solo relee lo local
      // (el aviso «Lista actualizada» cubre la relectura,
      // como manda la regla); viejos → pull real primero.
      if (await SyncEngine.instance.datosFrescos()) {
        // 1.35 (SP-00): el sello se relee con el criterio
        // único (el mismo instante que datosFrescos juzgó).
        await _refrescarSello();
        await _buscar();
        if (!mounted) return;
        // 136-604: copy honesto — en la rama local no bajó
        // nada: la lista se RELEYÓ, no se actualizó.
        mostrarSnack(context, 'Lista releída', significado: SignificadoChip.exito);
        return;
      }
      final res = await SyncEngine.instance.pull();
      // 1.23.1 (bug de campo 2026-11-04): si el pull NO corrió
      // (otra sincronización en curso o sin sesión), NO se anuncia
      // «Lista actualizada»: no bajó nada y los carteles de
      // novedades/desactualizada seguirían visibles, en
      // contradicción con el aviso. El motor ya trae el resumen
      // veraz (resumenCorto); se muestra como alerta y la lista
      // se relee igual (datos locales).
      if (!res.corrio) {
        await _buscar();
        if (!mounted) return;
        mostrarSnack(context, res.resumenCorto,
            significado: SignificadoChip.alerta);
        return;
      }
      // Bloque 1: la bajada quedó registrada; el sello se
      // relee con el criterio único (SP-00).
      await _refrescarSello();
      await _buscar();
      if (!mounted) return;
      mostrarSnack(context, 'Lista actualizada', significado: SignificadoChip.exito);
    } catch (_) {
      await _buscar();
      if (!mounted) return;
      mostrarSnack(context, 'Sin conexión: mostrando datos locales', significado: SignificadoChip.alerta);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounceBusqueda?.cancel();
    _q.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Frescura de la lista para la franja de resumen.
  /// 1.35 (SP-00): la frase dice lo que el instante ES —
  /// la última bajada COMPLETA confirmada (el criterio
  /// único del motor) — no un «Actualizado» genérico.
  String get _frescura {
    final u = _ultimoPull;
    if (u == null) return 'Sin bajada completa registrada';
    final d = ahoraHabana().difference(u);
    if (d.inMinutes < 1) return 'Última bajada completa: ahora mismo';
    if (d.inMinutes < 60) {
      return 'Última bajada completa: hace ${d.inMinutes} min';
    }
    if (d.inHours < 24) return 'Última bajada completa: hace ${d.inHours} h';
    return 'Última bajada completa: hace ${d.inDays} d';
  }

  /// 1.35 (SP-00): el texto del cartel de lista vieja dice
  /// la verdad que se sepa: si la corrida vigente murió
  /// por presupuesto, se nombra como tal (no como «sin
  /// bajar cambios»); si después de la última completa
  /// bajaron cambios en una bajada parcial, se dice.
  String get _textoCartelViejo {
    if (_bajadaCortadaPorPresupuesto) {
      return 'La última bajada se detuvo antes de completarse '
          '(se acabó el tiempo de la corrida). La última '
          'bajada completa fue hace más de 24 h.';
    }
    final parcial = _ultimoPullParcial;
    if (parcial != null &&
        _ultimoPull != null &&
        parcial.isAfter(_ultimoPull!)) {
      return 'La última bajada completa fue hace más de 24 h; '
          'después bajaron cambios (bajada parcial) ${hace(parcial)}.';
    }
    return 'Lista desactualizada: la última bajada completa '
        'fue hace más de 24 h';
  }

  @override
  Widget build(BuildContext context) {
    // 1.38 (auditoría de diseño, DES-BU-01): con la lista
    // vieja (≥24 h sin bajada completa) el CARTEL de abajo
    // ya dice «la última bajada completa fue hace más de
    // 24 h» y trae el botón Actualizar: la franja de
    // resumen NO repite el mismo dato («Última bajada
    // completa: hace 1 d») justo encima — el estado se
    // dice una sola vez por pantalla (regla 6 de Jc).
    final listaVieja = _ultimoPull != null &&
        ahoraHabana().difference(_ultimoPull!).inHours >= 24;
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
        'Buscar cliente',
        acciones: [
          IconButton(
            tooltip: 'Actualizar (bajar cambios)',
            // 136-604: ligado a _actualizando (spinner y
            // deshabilitado durante la corrida).
            icon: _actualizando
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: _actualizando ? null : _actualizar,
          ),
        ],
      ),
      // 1.32 (Oleada 2, Fase 0 — residuo 9a del veredicto
      // g132dis_): la cabecera de BuscarScreen vive DENTRO
      // del scroll (antes fija sobre la lista: desbordaba
      // al 200 % y comía alto permanente). Un solo
      // CustomScrollView: la cabecera como slivers y la
      // lista como SliverList — la cabecera nunca se
      // remonta al cruzar de vacío a resultados (el campo
      // conserva foco y texto) y el RefreshIndicator, que
      // antes solo envolvía la lista, ahora cubre la vista
      // entera, también en vacío.
      // 1.48 (F2A-01): buscador, franja, filtros, cartel de
      // frescura, avanzada y barra de selección viven FUERA
      // del scroll, en una cabecera fija sobre la lista — no
      // se pierden al bajar (revierte la decisión 1.32 por
      // mandato de la adjudicación F2-A1; el veredicto visual
      // final es de Jc en banco). El RefreshIndicator sigue
      // envolviendo la lista.
      body: Column(
        children: [
            // 1.24.2 (cabecera compacta): banner en su variante
            // estrecha y buscador con las acciones en la misma fila
            // (embudo = búsqueda avanzada, orden, densidad y
            // selección múltiple). La lista gana ~90 px de alto.
            // 1.35 (campo nº 13): embebida en el pilar, el
            // estado de sync lo dice UNA sola vez la
            // píldora de la cabecera de la app — la banda
            // no se repite aquí. Suelta (ruta propia, sin
            // cabecera del marco) la banda se queda: es su
            // única voz de sync.
            if (!widget.embebida)
              const 
                SyncBanner(compact: true),
            
              Padding(
            // 1.38 (G14): la fila del buscador pierde el
            // aire vertical que no aportaba (el campo manda
            // en el alto; los iconos van en densidad
            // compacta). ARGON-RESTO-A (D1): el aire
            // superior también sale — el botón «Filtros»
            // ya rinde su objetivo completo (48 por el
            // suelo del tema) y la cabecera conserva su
            // presupuesto de G14 recortando aire, no
            // objetivos.
            // 1.39 (GC-02): el buscador nace en el eje de
            // la casa (lg, 16) como el resto de la
            // cabecera — vivía a 12/8 y se veía «metido»
            // respecto a las tarjetas y a los filtros.
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                0, AppEspacio.lg, 0),
            child: Row(
              children: [
                Expanded(
                  child: CampoTexto(
                    controller: _q,
                    hint: 'Nombre, carnet o teléfono',
                    icono: Icons.search_rounded,
                    onChanged: (_) => _buscarConDebounce(),
                  ),
                ),
                // 1.50 (B4a-09): hueco de 48 dp reservado
                // SIEMPRE para limpiar la búsqueda (como
                // Listas, F2G-16): el campo no se estrecha
                // bajo el dedo al teclear.
                SizedBox(
                  width: 48,
                  child: _q.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          tooltip: 'Limpiar búsqueda',
                          onPressed: () {
                            _q.clear();
                            _buscarConDebounce();
                          },
                        )
                      : null,
                ),
                IconButton(
                  tooltip: 'Búsqueda avanzada',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.tune_rounded,
                      // 1.50 (B4a-17, MATIZADA): el filtro
                      // activo se tiñe de info — el naranja
                      // queda para la acción principal
                      // (F2S-01: un significado por color).
                      color: (_mostrarAvanzada ||
                              _enNotas ||
                              _rangoEdad != 'todas')
                          ? AppColores.info
                          : null),
                  onPressed: () => setState(
                      () => _mostrarAvanzada = !_mostrarAvanzada),
                ),
                // 1.30 (Oleada D6, UI130-20): la fila de
                // iconos pasa de 4 a 2 — embudo de avanzada
                // y UN menú «más» con ordenar (las 4
                // opciones, con su marca), la vista
                // compacta/normal y seleccionar varios.
                // Todo se conserva; cambia dónde vive.
                // 1.50 (B4a-10): el orden vigente se lee
                // junto al menú, no solo dentro de él.
                Text(etiquetaOrdenBuscar(_orden),
                    style: AppTexto.secundario),
                PopupMenuButton<String>(
                  popUpAnimationStyle: estiloAparicionMenuDe(context),
                  tooltip: 'Más acciones',
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (sel) {
                    if (sel.startsWith('orden:')) {
                      final v = sel.substring(6);
                      final previo = _orden;
                      setState(() => _orden = v);
                      // A10-25·d: setMeta esperado y confirmado
                      // (helper de la pieza), no futuro tirado.
                      unawaited(_guardarMetaBuscar('buscar_orden', v,
                          () => _orden = previo));
                      _buscar();
                    } else if (sel == 'vista') {
                      final previo = _compacta;
                      setState(() => _compacta = !_compacta);
                      unawaited(_guardarMetaBuscar('buscar_compacta',
                          _compacta ? '1' : '0', () => _compacta = previo));
                    } else if (sel == 'seleccionar') {
                      setState(() => _modoSeleccion = true);
                    }
                  },
                  itemBuilder: (ctx) => [
                    CheckedPopupMenuItem(
                        value: 'orden:nombre',
                        checked: _orden == 'nombre',
                        child: const Text('Por nombre (A–Z)')),
                    CheckedPopupMenuItem(
                        value: 'orden:venceAntes',
                        checked: _orden == 'venceAntes',
                        child:
                            const Text('Vence antes primero')),
                    CheckedPopupMenuItem(
                        value: 'orden:vencidosPrimero',
                        checked: _orden == 'vencidosPrimero',
                        child: const Text('Vencidos primero')),
                    CheckedPopupMenuItem(
                        value: 'orden:recientes',
                        checked: _orden == 'recientes',
                        child: const Text(
                            'Más recientes primero')),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                        value: 'vista',
                        child: Text(_compacta
                            ? 'Vista normal'
                            : 'Vista compacta')),
                    if (!_modoSeleccion)
                      const PopupMenuItem(
                          value: 'seleccionar',
                          child: Text(
                              'Seleccionar varios para avisar')),
                  ],
                ),
              ],
            ),
          ),
            
              // 1.30 (Oleada D6, UI130-20): fuera el héroe
          // carbón de la 1.25 T51 — en su lugar, la franja
          // de resumen de UNA línea (total + frescura);
          // los conteos por estado viven en el botón
          // «Filtros» y su hoja (1.38 G14: la fila de
          // chips se plegó).
          // 1.50 (B4a-09): búsqueda en curso sobre
          // resultados viejos visibles: línea de 2 dp.
          if (_buscando)
            const LinearProgressIndicator(
              minHeight: 2,
              color: AppColores.naranja,
              backgroundColor: Colors.transparent,
            ),
          FranjaResumenLista(
            // 1.48 (F2A-01): con filtro, búsqueda o rango de
            // edad activos la franja cuenta lo FILTRADO sobre
            // el total, no el total a pelo sobre una lista
            // filtrada (013-02).
            principal: textoFranjaBuscar(
                busco: _busco,
                total: _conteos['todos'] ?? 0,
                filtrados: _res.length,
                hayFiltro: _filtro != 'todos' ||
                    _rangoEdad != 'todas' ||
                    _q.text.trim().isNotEmpty),
            // DES-BU-01: con lista vieja manda el cartel.
            secundario: listaVieja ? null : _frescura,
          ),
          // 1.50 (B4a-05): franja persistente de pausas
          // sin verificar, con reintento de la búsqueda.
          if (_pausasSinVerificar)
            FranjaPausasSinVerificar(
                onReintentar: () => unawaited(_buscar())),
          // 1.50 (B4a-11): fila de lentes activas con ×
          // por lente — solo existe con filtros activos:
          // el «Filtros» se teñía por una edad que no se
          // nombraba en ningún sitio visible.
          if (lentesActivasBuscar(
                  filtro: _filtro,
                  etiquetaFiltro: _etiquetaFiltro(_filtro),
                  rangoEdad: _rangoEdad,
                  enNotas: _enNotas)
              .isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                  0, AppEspacio.lg, AppEspacio.xs),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final l in lentesActivasBuscar(
                      filtro: _filtro,
                      etiquetaFiltro: _etiquetaFiltro(_filtro),
                      rangoEdad: _rangoEdad,
                      enNotas: _enNotas))
                    InputChip(
                      key: ValueKey('lente-activa-${l.lente}'),
                      label: Text(l.etiqueta,
                          style: AppTexto.metadato),
                      onDeleted: () {
                        _limpiarSeleccionPorFiltro();
                        setState(() {
                          if (l.lente == 'filtro') _filtro = 'todos';
                          if (l.lente == 'edad') _rangoEdad = 'todas';
                          if (l.lente == 'notas') _enNotas = false;
                        });
                        _buscar();
                      },
                    ),
                ],
              ),
            ),
            
              Padding(
            // 1.38 (G14): los filtros de estado van
            // PLEGADOS (regla de Jc del 2026-11-13: lo
            // ocasional no ocupa fila permanente). Fuera la
            // fila de chips; queda UN botón que resume el
            // filtro activo con su conteo y abre la hoja
            // con las cinco opciones y sus conteos — los
            // conteos por estado viven en el botón y en la
            // hoja, no en una fila eterna.
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                0, AppEspacio.lg, AppEspacio.sm),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const ValueKey('directorio-filtros'),
                // ARGON-RESTO-A (D1): sin densidad compacta
                // ni objetivo encogido — con ambos, el
                // botón de 36 dp nominales se renderizaba
                // en 28. Hoy: 40 dp reales con objetivo
                // acolchado, como las acciones del pilar.
                // (D3): con un filtro activo el botón se
                // tiñe de naranja (borde y tinta), la misma
                // señal que usa la búsqueda avanzada.
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.md),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  textStyle: AppTexto.etiqueta
                      .copyWith(fontWeight: FontWeight.w600),
                  // 1.50 (B4a-17, MATIZADA): filtro activo
                  // en info, no en naranja (ver tune arriba).
                  foregroundColor:
                      (_filtro != 'todos' || _rangoEdad != 'todas')
                          ? AppColores.info
                          : null,
                  side: (_filtro != 'todos' || _rangoEdad != 'todas')
                      ? const BorderSide(color: AppColores.info)
                      : null,
                ),
                onPressed: _abrirHojaFiltros,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.filter_list_rounded, size: 18),
                    const SizedBox(width: AppEspacio.sm),
                    // Con la fuente escalada el resumen se
                    // encoge (FittedBox) antes que desbordar
                    // el botón: nunca se corta ni se sale.
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                            'Filtros · ${_etiquetaFiltro(_filtro)}',
                            maxLines: 1,
                            softWrap: false),
                      ),
                    ),
                    const SizedBox(width: AppEspacio.xs),
                    const Icon(Icons.expand_more_rounded, size: 18),
                  ],
                ),
              ),
            ),
          ),
            // Bloque 1: cartel de lista vieja a las 24 h sin bajar
            // cambios (12 h alertaría cada mañana; 24 h no).
            // DES-BU-01: la condición es [listaVieja], calculada
            // al inicio del build (la misma que silencia la
            // frescura de la franja).
            if (listaVieja)
              
                Padding(
              // 1.39 (GC-02): eje de la casa (lg), como el
              // buscador y las tarjetas de esta pantalla.
              padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                  AppEspacio.sm, AppEspacio.lg, 0),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.md, vertical: AppEspacio.sm),
                decoration: BoxDecoration(
                  color: AppColores.alerta.withValues(alpha: 0.12),
                  borderRadius:
                      BorderRadius.circular(AppRadio.md),
                  border: Border.all(color: AppColores.alerta),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 18, color: AppColores.alerta),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          _textoCartelViejo,
                          style: AppTexto.etiqueta),
                    ),
                    TextButton(
                      onPressed: _actualizar,
                      child: const Text('Actualizar'),
                    ),
                  ],
                ),
              ),
            ),
            // v1.0.15: búsqueda avanzada (notas + rango de edad).
            // 1.24.2: vive tras el botón de embudo de la cabecera
            // (antes un ExpansionTile siempre visible que comía
            // alto de lista aunque no se usara).
            if (_mostrarAvanzada)
              
                SwitchListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              title: const Text('Buscar también en notas',
                  style: AppTexto.secundario),
              value: _enNotas,
              onChanged: (v) {
                setState(() => _enNotas = v);
                _buscar();
              },
            ),
            if (_mostrarAvanzada)
              
                Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Rango de edad',
                      style: AppTexto.metadato),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    // 1.48 (F2A-01): aire vertical entre filas
                    // de chips de edad (013-19).
                    runSpacing: 6,
                    children: [
                      _chipEdad('todas', 'Todas'),
                      _chipEdad('menores', '<18 · Menores'),
                      _chipEdad('18-25', '18–25'),
                      _chipEdad('26-35', '26–35'),
                      _chipEdad('36-50', '36–50'),
                      _chipEdad('50+', '50+'),
                    ],
                  ),
                ],
              ),
            ),
            // 1.24.2: barra de selección múltiple para avisar.
            if (_modoSeleccion)
              
                Container(
              // 1.50 (B4a-17, MATIZADA): la barra de
              // selección va en info — el naranja es de la
              // acción principal, no de la selección.
              color: AppColores.info.withValues(alpha: 0.12),
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md, vertical: AppEspacio.xs),
              child: Row(
                children: [
                  // Pasada (Argón): el contador va en
                  // Flexible: con la fuente escalada es él
                  // quien cede, no el botón de avisar.
                  Flexible(
                    child: Text(
                        '${_seleccionados.length} '
                            '${_seleccionados.length == 1 ? 'seleccionado' : 'seleccionados'}',
                        style: AppTexto.etiqueta,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const Spacer(),
                  // 1.48 (F2A-01): la acción principal de la
                  // barra de selección es un botón LLENO, no un
                  // fantasma (013-14).
                  FilledButton.icon(
                    icon: const Icon(Icons.chat_rounded, size: 18),
                    label: const Text('Avisar por WhatsApp'),
                    onPressed: _seleccionados.isEmpty
                        ? null
                        : _avisarSeleccionados,
                  ),
                  IconButton(
                    tooltip: 'Salir de la selección',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                      _modoSeleccion = false;
                      _seleccionados.clear();
                    }),
                  ),
                ],
              ),
            ),
            // 1.23 (W1): si el espejo de clientes está vacío
            // habiendo tenido clientes, la tarjeta de diagnóstico
            // va sobre la lista (se auto-oculta si está sano).
            const 
              TarjetaDiagnosticoEspejo(),
          Expanded(
            child: RefrescoIron(
              onRefresh: _actualizar,
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
            // 1.35 (UI-06): «Recientes» — los últimos
            // clientes abiertos, solo con el campo vacío y
            // fuera del modo selección; al teclear manda el
            // resultado normal y la fila desaparece.
            // ARGON-RESTO-A (D4): el panel es la vista SIN
            // filtrar — con un filtro de estado o de edad
            // activo también desaparece (antes quedaba
            // visible sobre el listado filtrado y parecía
            // parte de su resultado).
            if (_q.text.trim().isEmpty &&
                !_modoSeleccion &&
                _filtro == 'todos' &&
                _rangoEdad == 'todas' &&
                _recientes.isNotEmpty)
              SliverToBoxAdapter(
                // 1.38 (G12): el bloque es un PANEL cerrado
                // — superficie hundida, borde y radio de la
                // casa — para que los recientes se lean como
                // UNA unidad y no como «más filas» del
                // listado: antes el rótulo nacía en x=0
                // (EncabezadoSeccion en variante sección no
                // acolcha: supone un contenedor que sí lo
                // hace, y la Column no acolchaba) y las
                // tarjetas eran idénticas a las del
                // directorio, sin cierre ni separación.
                child: Container(
                  key: const ValueKey('directorio-recientes-panel'),
                  // 1.39 (GC-02): el borde exterior del panel
                  // nace en el eje de la casa (lg), alineado
                  // con las tarjetas de resultados; su
                  // acolchado INTERNO sigue a md (anatomía
                  // del panel cerrado de G12).
                  margin: const EdgeInsets.fromLTRB(AppEspacio.lg,
                      AppEspacio.sm, AppEspacio.lg, AppEspacio.lg),
                  padding: const EdgeInsets.fromLTRB(AppEspacio.md,
                      AppEspacio.md, AppEspacio.md, AppEspacio.sm),
                  decoration: BoxDecoration(
                    color: AppColores.superficieHundida(context),
                    borderRadius: BorderRadius.circular(AppRadio.lg),
                    border:
                        Border.all(color: AppColores.bordeTarjeta(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // El rótulo vive DENTRO del panel, con
                      // el rol tipográfico de los demás
                      // encabezados de sección (cabeceraSeccion,
                      // el que pinta EncabezadoSeccion) y
                      // alineado con las tarjetas del bloque.
                      // No se usa EncabezadoSeccion porque su
                      // ritmo (24 dp sobre el rótulo) es de
                      // sección en flujo de página: dentro de
                      // un panel cerrado rompería la unidad.
                      const Padding(
                        padding: EdgeInsets.fromLTRB(AppEspacio.xs, 0,
                            AppEspacio.xs, AppEspacio.sm),
                        child: Text('RECIENTES',
                            style: AppTexto.cabeceraSeccion),
                      ),
                      for (final c in _recientes)
                        // 136-602: el mismo contenedor (Card con
                        // el radio de la casa) que las filas de
                        // resultados, no una fila suelta. Dentro
                        // del panel, el margen horizontal lo
                        // pone el panel; la tarjeta conserva su
                        // anatomía, su superficie y su borde.
                        Card(
                          margin: const EdgeInsets.symmetric(
                              vertical: AppEspacio.xs),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(AppRadio.md),
                            side: BorderSide(
                                color: AppColores.bordeTarjeta(context)),
                          ),
                          child: FilaCliente(
                            cliente: c,
                            // 1.48 (F2A-01): Recientes usa la
                            // MISMA fila que el resultado — misma
                            // densidad elegida y su acción
                            // principal (cobro por fila) — no una
                            // fila compacta sin cobro (013-03).
                            compacta: _compacta,
                            diasRestantesPre:
                                diasRestantes(textoSeguroBuscar(c['pagado_hasta'])),
                            accionPrincipal: _accionFilaBuscar(c,
                                dias: diasRestantes(
                                    textoSeguroBuscar(c['pagado_hasta'])),
                                protegido: esVistaProtegida(c)),
                            desambiguar: !esVistaProtegida(c),
                            // ARGON-RESTO-A (D4): la fila
                            // del panel recibe la MISMA
                            // marca de pausa que la de
                            // resultados (antes el panel
                            // nunca la pintaba).
                            enPausa: _enPausaFila(c),
                            onTap: () => _abrirFichaReciente(c),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            // 1.25 T116 (F1-52): el vacío dice SU causa
            // (espejo vacío, filtro o búsqueda) y da la
            // salida de cada una.
            if (_res.isEmpty)
              // El vacío fluye como un sliver más (sin
              // SliverFillRemaining: ese sliver pide las
              // dimensiones intrínsecas del hijo y el
              // EstadoVacio elástico, LayoutBuilder, no
              // puede responderlas — reventaba en layout).
              SliverToBoxAdapter(child: _vacioBuscar())
            else ...[
              // B1 (estéticas 1.19): aviso único del gesto.
              if (_mostrarAvisoSwipe)
                SliverToBoxAdapter(
                  child:                         Padding(
                          padding: const EdgeInsets.fromLTRB(
                              12, 0, 12, 4),
                          child: Tarjeta(
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
                            child: Row(
                              children: [
                                const Icon(Icons.swipe_rounded,
                                    size: 18,
                                    color: AppColores.info),
                                const SizedBox(width: 8),
                                Expanded(
                                  // 1.25 T116 (F1-51): el aviso
                                  // compone las acciones
                                  // CONFIGURADAS en Ajustes —
                                  // el texto fijo prometía
                                  // «cobrar, vender o editar»
                                  // aunque el gesto hiciera
                                  // otra cosa (o nada).
                                  child: Text(
                                    _textoAvisoSwipe(),
                                    style: AppTexto.secundario,
                                  ),
                                ),
                                InkWell(
                                  onTap: () => setState(() =>
                                      _mostrarAvisoSwipe = false),
                                  child: const Icon(Icons.close_rounded,
                                      size: 18),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
              SliverList.builder(
                itemCount: _res.length,
                itemBuilder: (context, i) {
                  // 136-603: clave estable por id y fundido
                  // SOLO la primera vez que el id aparece.
                  final cid = idSeguroBuscar(_res[i]['id']);
                  var fila = _filaResultado(context, i);
                  // 1.39 (G1-04): rótulo «Coincidencias
                  // aproximadas» sobre la PRIMERA fila marcada
                  // aproximada — el grupo va tras los exactos
                  // (aproximadosAlFinal) y se anuncia, para que
                  // nadie cobre desde una coincidencia por typo
                  // creyéndola exacta.
                  if (_res[i]['aproximado'] == true &&
                      (i == 0 ||
                          _res[i - 1]['aproximado'] != true)) {
                    fila = Column(
                      key: const ValueKey(
                          'buscar-rotulo-aproximadas'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Padding(
                          padding: EdgeInsets.fromLTRB(
                              AppEspacio.lg,
                              AppEspacio.md,
                              AppEspacio.lg,
                              AppEspacio.xs),
                          child: Text('Coincidencias aproximadas',
                              style: AppTexto.secundario),
                        ),
                        fila,
                      ],
                    );
                  }
                  if (cid == null || _idsAnimados.contains(cid)) {
                    return KeyedSubtree(
                        key: ValueKey('buscar-fila-$cid'), child: fila);
                  }
                  _idsAnimados.add(cid);
                  return FadeEntrada(
                      key: ValueKey('buscar-fila-$cid'),
                      indice: i,
                      child: fila);
                },
              ),
            ],
          ],
        ),
      ),
          ),
        ],
      ),
    );
  }

  /// Fila de resultado: la tarjeta del cliente con su
  /// deslizamiento configurado (la unidad del SliverList).
  /// 1.32 (Oleada 2, Fase 0): sale del build al pasar la
  /// lista a slivers; el fundido de bloque que envolvía la
  /// lista entera ahora envuelve cada fila al montar (ver
  /// el itemBuilder del SliverList).
  Widget _filaResultado(BuildContext context, int i) {
    final c = _res[i];
    final cidFila =
        idSeguroBuscar(c['id']);
    final protegidoFila =
        esVistaProtegida(c);
    final diasFila = diasRestantes(
        textoSeguroBuscar(c['pagado_hasta']));
    // 1.29 (FB-01): teléfono EFECTIVO
    // (movil primero) — el de `telefono`
    // a pelo dejaba sin WhatsApp al
    // migrado y «con teléfono» al carnet.
    final telWaFila =
        telefonoEfectivoWa(c).isNotEmpty;
    // Bloque 1 (A1): cada fila es una
    // tarjeta; el tap abre la ficha.
    // v1.3.1: ValueKey por id.
    final fila = Card(
      // 1.39 (GC-02): la tarjeta nace en el eje de la
      // casa (lg, 16) — a md (12) la misma FilaCliente
      // cambiaba de eje según la pantalla que la hospeda
      // (en Lupa y Listas va a 16).
      margin: const EdgeInsets.symmetric(
          horizontal: AppEspacio.lg, vertical: AppEspacio.xs),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(
                AppRadio.md),
        side: BorderSide(
            // YUNQUE 1.42 (E-01): la fila de resultados
            // quedó con el borde viejo al migrar el resto
            // de la pantalla al enmarcado C11 — misma
            // tarjeta, mismo borde que recientes.
            color: AppColores.bordeTarjeta(
                context)),
      ),
      child: FilaCliente(
        cliente: c,
        diasRestantesPre: diasFila,
        enPausa: cidFila != null && _enPausaFila(c),
        origenHero: 'buscar',
        compacta: _compacta,
        // 1.25 T116 (F1-55): rastro
        // visible de quién ya fue
        // avisado hoy.
        avisoChip: cidFila != null &&
                _cobradosSesionBuscar.contains(cidFila)
            ? 'Cobrado'
            : !protegidoFila &&
                    cidFila != null &&
                    _avisadosHoyIds.contains(cidFila)
                ? 'Avisado hoy'
                : null,
        // 1.50 (B4a-13): resaltado de la consulta y
        // extracto de la nota que casó.
        consultaResaltar: _q.text.trim().isEmpty
            ? null
            : _q.text.trim(),
        // 20×20 T4 · S02-32: el extracto lleva la MISMA
        // guarda de protegido que el chip de avisado y la
        // desambiguación de esta fila — era el único extra
        // sin ella: buscar en notas enseñaba el texto de
        // las notas de un protegido a un no-dueño.
        extractoNota: _enNotas && !protegidoFila
            ? extractoNotaBuscar(
                '${c['notas'] ?? ''}', _q.text.trim())
            : null,
        // 1.25 T11: homónimos en los
        // resultados o búsqueda por
        // teléfono → la fila enseña su
        // contacto. Nunca en protegidos.
        desambiguar: !protegidoFila &&
            (_q.text
                        .replaceAll(
                            RegExp(
                                r'[^0-9]'),
                            '')
                        .length >=
                    4 ||
                (conteoNombres['${c['nombre'] ?? ''}'
                        .trim()
                        .toLowerCase()] ??
                    0) >
                    1),
        leading: (_modoSeleccion &&
                !protegidoFila &&
                cidFila != null)
            ? Checkbox(
                value: _seleccionados
                    .contains(cidFila),
                onChanged: (_) =>
                    _alternarSeleccion(c),
              )
            : null,
        // 1.24.2: botón WhatsApp directo
        // en vencidos y por vencer (con
        // teléfono válido y sin ser Casa:
        // la Casa no vence).
        // 1.25 T52: próxima acción
        // según el estado (la fila
        // protegida o en selección
        // no la lleva).
        accionPrincipal: _accionFilaBuscar(
            c,
            dias: diasFila,
            protegido: protegidoFila),
        // 1.37 (CAMPO-G6): el botón circular de cobro va
        // SIEMPRE en la fila del Directorio — el cliente al
        // día también cobra desde su fila, sin entrar a la
        // ficha ni ir a buscarlo a la pantalla Cobrar. El
        // destino es el flujo completo de siempre
        // (_cobrarDesdeBuscar: permiso, bloqueo de Casa,
        // diálogo y Preview). No se ofrece a la Casa (no
        // cobra mensualidad, como en todas las vías), ni en
        // pausa (regla D-4 de esta superficie: sin acción
        // fantasma), ni en modo selección ni sin id.
        accionCobro: (_modoSeleccion ||
                protegidoFila ||
                cidFila == null ||
                esCuentaCasa(c) ||
                _enPausaFila(c))
            ? null
            : () => _cobrarDesdeBuscar(c),
        // P-GES-25 (1.48): la fila dice si se puede cobrar
        // y por qué no — el mismo juicio que apaga el botón
        // de arriba, con su motivo en palabras (en modo
        // selección la fila selecciona, no cobra: sin motivo).
        motivoNoCobro: _modoSeleccion
            ? null
            : motivoNoCobrableFila(
                tieneId: cidFila != null,
                protegido: protegidoFila,
                esCasa: esCuentaCasa(c),
                enPausa: cidFila != null && _enPausaFila(c),
              ),
        // 1.36 H-B2 (136-605): el menú rápido (antes solo por
        // pulsación larga, invisible) tiene affordance
        // persistente en las filas sin botón de WhatsApp.
        // 1.37 (CAMPO-G6): pasa como pieza propia de la fila
        // (accionMenu), con su misma condición — antes era el
        // trailing entero y tapaba la pastilla de cobro del
        // vencido sin teléfono.
        accionMenu: (_modoSeleccion ||
                protegidoFila ||
                (telWaFila &&
                    !esCuentaCasa(c) &&
                    !_enPausaFila(c) &&
                    (diasFila == null || diasFila <= kVentanaPorVencerDias)))
            ? null
            : () => _menuRapido(c),
        accionWhatsapp: (!_modoSeleccion &&
                !protegidoFila &&
                !esCuentaCasa(c) &&
                // Yunque 1.34 (C5-1): sin aviso de vencimiento
                // a quien está en pausa aprobada en curso.
                !_enPausaFila(c) &&
                telWaFila &&
                (diasFila == null ||
                    diasFila <= kVentanaPorVencerDias))
            ? () => _abrirWhatsapp(c)
            : null,
        onLongPress: (_modoSeleccion ||
                protegidoFila)
            ? null
            : () => _menuRapido(c),
        onTap: _modoSeleccion
            ? () => _alternarSeleccion(c)
            : () {
                if (cidFila == null) {
                  return;
                }
                // 1.35 (UI-06): abrir la ficha lo deja en
                // los recientes del Directorio.
                _registrarReciente(cidFila);
                Navigator.of(context)
                    .push(RutaIron(
                        builder: (_) =>
                            FichaScreen(
                                clienteId:
                                    cidFila,
                                origenHero:
                                    'buscar')))
                    .then((_) {
                  if (mounted) {
                    _buscar();
                    _cargarRecientes();
                  }
                });
              },
      ),
    );
    // Ronda 17 M7-H1: cliente protegido
    // nunca se envuelve en Dismissible:
    // el gesto abriría cobro o edición
    // saltándose el bloqueo visual.
    // 1.24.2: en modo selección tampoco
    // (el toque selecciona, no desliza).
    if (protegidoFila || _modoSeleccion) {
      return fila;
    }
    // Bloque 1: deslizables configurables
    // desde Ajustes (lista cerrada). Sin
    // acción configurada no hay Dismissible.
    final tieneDer =
        _swipeDer != 'ninguna';
    final tieneIzq =
        _swipeIzq != 'ninguna';
    if (!tieneDer && !tieneIzq) {
      return fila;
    }
    final dir = tieneDer && tieneIzq
        ? DismissDirection.horizontal
        : tieneDer
            ? DismissDirection
                .startToEnd
            : DismissDirection
                .endToStart;
    return Dismissible(
      key: ValueKey(
          'buscar_${c['id']}'),
      direction: dir,
      background: _fondoSwipe(
          _swipeDer, true),
      secondaryBackground: _fondoSwipe(
          _swipeIzq, false),
      // La fila nunca se borra: la acción
      // se ejecuta y la fila se queda.
      confirmDismiss: (d) async {
        // 1.36 H-B2 (136-599): se devuelve false DE INMEDIATO
        // y la acción corre tras el frame (antes el gesto
        // esperaba a que la acción terminara para soltar la
        // fila, con la fila colgando a medio deslizar).
        final accion = d ==
                DismissDirection
                    .startToEnd
            ? _swipeDer
            : _swipeIzq;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_ejecutarSwipe(accion, c));
        });
        return false;
      },
      child: fila,
    );
  }

  String _etiquetaSwipeAccion(String v) => switch (v) {
        'cobrar' => 'Cobrar mes',
        // 1.25 T12: el pago diario es ANÓNIMO por diseño (sin
        // cliente): el gesto no promete actuar sobre la fila;
        // dice «Ir a…». La venta SÍ preselecciona al cliente.
        'diario' => 'Ir a Pago diario',
        'venta' => 'Venta',
        'editar' => 'Editar',
        _ => '',
      };

  Widget _fondoSwipe(String accion, bool derecha) {
    Color color;
    IconData icono;
    switch (accion) {
      case 'cobrar':
        color = AppColores.exito;
        icono = Icons.payments_rounded;
      case 'diario':
        color = AppColores.info;
        icono = Icons.today_rounded;
      case 'venta':
        color = AppColores.naranja;
        icono = Icons.shopping_bag_rounded;
      case 'editar':
        // 136-602: token de contraste de la casa, no Colors.grey.
        color = AppColores.textoSecundario(context);
        icono = Icons.edit_rounded;
      default:
        color = AppColores.textoSecundario(context);
        icono = Icons.block_rounded;
    }
    return Container(
      color: color,
      alignment:
          derecha ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Text(_etiquetaSwipeAccion(accion),
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  /// Bloque 1: ejecuta la acción al deslizar. Cobrar pasa por el
  /// Preview obligatorio (nunca cobra directo); el resto navega
  /// a su pantalla (Editar abre la ficha directo en Editar).
  Future<void> _ejecutarSwipe(
      String accion, Map<String, dynamic> c) async {
    // Ronda 17 M7-H1 (defensa en profundidad): aunque la fila
    // protegida ya no lleva Dismissible, el swipe nunca actúa
    // sobre un cliente protegido.
    if (esVistaProtegida(c)) {
      if (mounted) {
        mostrarSnack(context, mensajeClienteProtegido, significado: SignificadoChip.alerta);
      }
      return;
    }
    switch (accion) {
      case 'cobrar':
        // 1.26 (auditoría de botones, MEDIA 2): el swipe y
        // el menú rápido cobran por el MISMO camino que el
        // botón de la fila (_cobrarDesdeBuscar), que trae
        // la guarda _pagoEnCursoBuscar. Antes este caso
        // duplicaba el flujo SIN guarda: un doble gesto
        // apilaba dos pagoDialogo y completar ambos
        // encolaba dos cobros del mismo cliente.
        await _cobrarDesdeBuscar(c);
        return;
      case 'diario':
        if (!mounted) return;
        await Navigator.of(context).push(
            RutaIron(builder: (_) => const PagoDiarioScreen()));
        if (mounted) await _buscar();
        return;
      case 'venta':
        if (!mounted) return;
        // 1.25 T12: la venta nace con ESTE cliente elegido
        // en el selector de comprador (antes abría la tienda
        // genérica y había que buscarlo otra vez, con riesgo
        // de venderle a otro).
        await Navigator.of(context).push(RutaIron(
            builder: (_) => SuplementosScreen(
                clienteInicialId: idSeguroBuscar(c['id']),
                clienteInicialNombre: '${c['nombre'] ?? ''}')));
        if (mounted) await _buscar();
        return;
      case 'editar':
        final id = c['id'];
        final cid = id is int ? id : int.tryParse('$id');
        if (cid == null || !mounted) return;
        await Navigator.of(context).push(RutaIron(
            builder: (_) =>
                FichaScreen(
                    clienteId: cid,
                    editarAlAbrir: true,
                    origenHero: 'buscar')));
        if (mounted) await _buscar();
        return;
      default:
        return;
    }
  }

  // ==================================================================
  // 1.24.2 (paquete Buscar): menú rápido, WhatsApp directo y
  // selección múltiple para avisar.
  // ==================================================================

  void _alternarSeleccion(Map<String, dynamic> c) {
    if (esVistaProtegida(c)) return;
    final cid = idSeguroBuscar(c['id']);
    if (cid == null) return;
    setState(() {
      if (!_seleccionados.remove(cid)) _seleccionados.add(cid);
    });
  }

  /// 1.36 H-B2 (136-601): EL predicado de pausa de Buscar —
  /// aprobadas en curso (_pausados) O legado 'congelado' en
  /// el estado del cliente. Lo usan la fila, su botón de
  /// WhatsApp, _abrirWhatsapp y la cadena de avisos (antes
  /// cada sitio miraba solo una de las dos fuentes).
  bool _enPausaFila(Map<String, dynamic> c) =>
      _pausados.contains(idSeguroBuscar(c['id'])) ||
      textoSeguroBuscar(c['estado']) == 'congelado';

  /// Abre WhatsApp con el aviso que corresponde al estado del
  /// cliente (o el chat pelado si no hace falta aviso).
  // A10-19·d: guardas de reentrada de WhatsApp y de la
  // pasada de avisos a seleccionados.
  bool _waEnCurso = false;
  bool _avisandoSeleccionados = false;

  Future<void> _abrirWhatsapp(Map<String, dynamic> c,
      {bool conMensaje = true}) async {
    if (_waEnCurso) return;
    _waEnCurso = true;
    try {
      await _abrirWhatsappInterno(c, conMensaje: conMensaje);
    } finally {
      _waEnCurso = false;
    }
  }

  Future<void> _abrirWhatsappInterno(Map<String, dynamic> c,
      {bool conMensaje = true}) async {
    // Congelación 0.5 · Yunque B (YB-FLU-02): con mensaje de
    // vencimiento, el cliente en pausa NO se avisa (está en
    // pausa aprobada, no vencido). El chat pelado (sin
    // mensaje) no se toca: hablar con él sigue permitido.
    if (conMensaje) {
      final cid = idSeguroBuscar(c['id']);
      // F1E-23: triestado — sin poder verificar la pausa,
      // el aviso de vencimiento NO sale: se dice «sin
      // verificar» en vez de dar por hecho que no hay
      // congelación.
      final congeladosR = await CongelacionesService.instance
          .idsCongeladosEnCurso(ahoraHabana());
      if (!mounted) return;
      if (!congeladosR.ok) {
        mostrarSnack(
            context,
            'No se pudo verificar si este cliente está en '
            'congelación; el aviso no se envió.',
            significado: SignificadoChip.alerta);
        return;
      }
      final congelados = congeladosR.datos;
      // 136-601: también el legado 'congelado', no solo las
      // aprobadas que devuelve el servicio.
      if ((cid != null && congelados.contains(cid)) ||
          textoSeguroBuscar(c['estado']) == 'congelado') {
        mostrarSnack(
            context,
            'Este cliente está en congelación aprobada: '
            'no le corresponde aviso de vencimiento.',
            significado: SignificadoChip.alerta);
        return;
      }
    }
    // 1.29 (FB-01): teléfono efectivo (movil primero).
    final wa = telefonoEfectivoWa(c);
    if (wa.isEmpty) {
      if (mounted) {
        mostrarSnack(
            context, 'Este cliente no tiene teléfono válido registrado.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    final url = Uri.parse(conMensaje
        ? 'https://wa.me/$wa?text=${Uri.encodeComponent(mensajeWaSegunEstado(c))}'
        : 'https://wa.me/$wa');
    // 1.36 H-B1 (136-320): el false de launchUrl también
    // se avisa (antes solo la excepción).
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp.',
          significado: SignificadoChip.alerta);
    }
  }

  /// Menú rápido al mantener presionada una fila: las acciones
  /// del deslizable sin deslizar, más WhatsApp, llamada y la
  /// entrada a la selección múltiple.
  Future<void> _menuRapido(Map<String, dynamic> c) async {
    if (esVistaProtegida(c)) return;
    // 1.50 (A10-22·d): sin id local NO se navega con un 0
    // inventado — ficha y acceso quedan no disponibles
    // con el aviso; crear un cliente es solo la acción
    // explícita de crear, nunca este menú.
    final idMenu = idSeguroBuscar(c['id']);
    // 1.29 (FB-01): teléfono efectivo (movil primero).
    final telOk = telefonoEfectivoWa(c).isNotEmpty;
    // SL-X2 (G02-3, familia UI-12): el menú rápido se
    // presenta con la hoja de la casa (showHojaIron), como
    // unificó SL-3 en listas.dart — antes era una hoja
    // cruda con SafeArea propio. El contrato de retorno
    // no cambia.
    final accion = await showHojaIron<String>(
      context,
      titulo: '${c['nombre'] ?? 'Cliente'}',
      icono: Icons.touch_app_rounded,
      cuerpo: Builder(
        builder: (ctx) {
          // 1.45 (Acciones rápidas, variante A elegida por
          // Jc): grupos en tarjetas con la explicación a la
          // vista, Cobrar de héroe y la fila nueva «Ver
          // ficha y plan». El contrato de retorno (las
          // claves de acción) NO cambia: solo cambia la
          // presentación. El importe del cobro no se pinta
          // en el héroe: la hoja no tiene el motor de
          // tarifas y un importe posiblemente falso en el
          // botón de cobrar es peor que ninguno — el flujo
          // de cobro lo calcula al abrir, como siempre.
          final d = diasRestantes(textoSeguroBuscar(c['pagado_hasta']));
          final casa = esCuentaCasa(c);
          final urgente = !casa && (d == null || d <= kVentanaPorVencerDias);
          // 1.48 (F2A-02): el vencimiento se dice con el
          // MISMO formato de la fila (chipEstadoFila) — un
          // solo formato en toda la app (014-02). La Casa
          // conserva su texto propio.
          final chipMenu = chipEstadoFila(
              dias: d,
              pagadoHasta: textoSeguroBuscar(c['pagado_hasta']),
              enPausa: _enPausaFila(c));
          final estado = casa
              ? 'Cuenta a la Casa · no paga mensualidad'
              : chipMenu.fecha == null
                  ? chipMenu.texto
                  : '${chipMenu.texto} ${chipMenu.fecha}';
          final telLocal = telefonoEfectivoLocal(c);
          final telFmt = telefonoAgrupado4(telLocal);
          final primerNombre =
              '${c['nombre'] ?? 'el cliente'}'.split(' ').first;

          Widget fila(IconData icono, String titulo, String? sub,
              String accion,
              {Color? colorIcono, Widget? trailing, bool habilitada = true}) {
            return ListTile(
              enabled: habilitada,
              leading: Icon(icono, color: colorIcono),
              title: Text(titulo),
              subtitle: sub == null ? null : Text(sub),
              trailing: trailing,
              onTap: habilitada ? () => Navigator.pop(ctx, accion) : null,
            );
          }

          Widget grupo(String titulo, List<Widget> filas) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: AppEspacio.md),
                Text(titulo,
                    style: AppTexto.etiqueta.copyWith(
                        color:
                            AppColores.textoSecundario(context))),
                const SizedBox(height: AppEspacio.xs),
                Tarjeta(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: filas),
                ),
              ],
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 20×20 T2 · S02-36: con Casa o pausa, el
              // bloque héroe de abajo ES el estado («Cuenta
              // a la Casa · no se le cobra…» / «En
              // congelación · el cobro está en pausa»): la
              // línea de estado de arriba lo repetía. Solo
              // se pinta cuando el héroe es el botón de
              // cobrar.
              if (!casa && !_enPausaFila(c)) ...[
                Text(estado, style: AppTexto.secundario),
                const SizedBox(height: AppEspacio.md),
              ],
              // 1.48 (F2A-02, ALTA): el héroe de cobro SOLO
              // existe si el cliente es cobrable — la Cuenta
              // a la Casa no paga mensualidad y la pausa
              // aprobada frena el cobro; para ellos el héroe
              // es el estado, sin acción de cobro (014-01).
              if (casa || _enPausaFila(c))
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.lg,
                      vertical: AppEspacio.md),
                  decoration: BoxDecoration(
                    color: AppColores.superficieHundida(ctx),
                    borderRadius:
                        BorderRadius.circular(AppRadio.md),
                    border: Border.all(
                        color: AppColores.bordeTarjeta(ctx)),
                  ),
                  child: Text(
                      casa
                          ? 'Cuenta a la Casa · no se le cobra mensualidad'
                          : 'En congelación · el cobro está en pausa',
                      style: AppTexto.etiqueta),
                )
              else
              // El héroe: Cobrar, a un toque y con el
              // estado de la mensualidad debajo.
              InkWell(
                borderRadius: BorderRadius.circular(AppRadio.md),
                onTap: () => Navigator.pop(ctx, 'cobrar'),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.lg,
                      vertical: AppEspacio.md),
                  decoration: BoxDecoration(
                    color: AppColores.naranja,
                    borderRadius:
                        BorderRadius.circular(AppRadio.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('COBRAR MES',
                          style: TextStyle(
                              color: AppColores.sobreMarca,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                              letterSpacing: 0.4)),
                      const SizedBox(height: 2),
                      Text(estado,
                          style: const TextStyle(
                              color: AppColores.sobreMarca,
                              fontSize: 12.5)),
                    ],
                  ),
                ),
              ),
              grupo('DINERO', [
                fila(
                    Icons.today_rounded,
                    'Ir a Pago diario',
                    // 1.25 T12: el diario es anónimo; no
                    // promete registrarle el día a ESTE
                    // cliente.
                    'Cobro del día, sin nombre — no se anota '
                        'a $primerNombre',
                    'diario'),
                fila(
                    Icons.shopping_bag_rounded,
                    'Vender suplemento',
                    'Venta a nombre de ${c['nombre'] ?? 'el cliente'}',
                    'venta'),
              ]),
              if (telOk)
                grupo('COMUNICACIÓN', [
                  fila(
                      Icons.chat_rounded,
                      'WhatsApp',
                      urgente
                          ? '$telFmt · lleva el aviso de vencimiento'
                          : telFmt,
                      'whatsapp',
                      colorIcono: AppColores.whatsapp),
                  fila(Icons.call_rounded, 'Llamar', telFmt,
                      'llamar'),
                ]),
              grupo('SU CUENTA Y SU PLAN', [
                fila(
                  Icons.badge_rounded,
                  'Ver ficha y plan',
                  // A10-22·d: sin id, la fila se presenta
                  // no disponible con su motivo.
                  idMenu == null
                      ? 'Falta el registro local de este cliente'
                      : 'Su ficha completa, plan y progreso',
                  'ficha',
                  habilitada: idMenu != null,
                  // 1.50 (B4a-17): fuera el «NUEVA» fijo —
                  // una novedad permanente no dice nada y
                  // gastaba el naranja en decoración.
                ),
                fila(Icons.edit_rounded, 'Editar cliente',
                    'Datos, tarifa y foto', 'editar'),
                // 1.28 (M4-B1): el acceso también desde el
                // menú rápido de Buscar (solo dueño — el
                // helper compartido decide según el estado
                // verificado del acceso qué se puede hacer).
                if (AuthService().isOwner)
                  fila(
                      Icons.key_rounded,
                      'Acceso a la app',
                      idMenu == null
                          ? 'Falta el registro local de este cliente'
                          : 'Solo dueño',
                      'acceso',
                      habilitada: idMenu != null),
              ]),
              const SizedBox(height: AppEspacio.sm),
              ListTile(
                leading: const Icon(Icons.checklist_rounded),
                title: const Text('Seleccionar varios para avisar'),
                onTap: () => Navigator.pop(ctx, 'seleccionar'),
              ),
            ],
          );
        },
      ),
    );
    if (accion == null || !mounted) return;
    // A10-22·d: defensa en la navegación — ficha/acceso
    // sin id no se abren con un 0: aviso breve y fuera.
    if ((accion == 'ficha' || accion == 'acceso') && idMenu == null) {
      mostrarSnack(
          context,
          'Falta el registro local de este cliente: no se puede '
          'abrir su ficha ni su acceso.',
          significado: SignificadoChip.alerta);
      return;
    }
    switch (accion) {
      case 'ficha':
        // 1.45 (variante A): la fila nueva abre la ficha
        // completa (sin el modo edición de 'editar').
        await Navigator.of(context).push(RutaIron(
            builder: (_) =>
                FichaScreen(clienteId: idMenu!, origenHero: 'buscar')));
        if (mounted) await _buscar();
      case 'cobrar':
      case 'diario':
      case 'venta':
      case 'editar':
        await _ejecutarSwipe(accion, c);
      case 'whatsapp':
        // 1.48 (F2A-02): la vía manual respeta el mismo
        // corte «ya avisado hoy» que la cadena guiada
        // (014-07): no se le escribe dos veces el mismo día.
        final cidWa = idSeguroBuscar(c['id']);
        if (cidWa != null && _avisadosHoyIds.contains(cidWa)) {
          mostrarSnack(context, 'Ya fue avisado hoy.',
              significado: SignificadoChip.alerta);
          break;
        }
        final d = diasRestantes(textoSeguroBuscar(c['pagado_hasta']));
        final urgente =
            !esCuentaCasa(c) && (d == null || d <= kVentanaPorVencerDias);
        await _abrirWhatsapp(c, conMensaje: urgente);
      case 'llamar':
        // 1.29 (FB-01): se llama al teléfono EFECTIVO (movil
        // primero, 8 dígitos limpios): antes se tomaban los
        // últimos 8 dígitos de `telefono` crudo — en un migrado
        // eso era la cola de su carnet, no su número.
        final telLocal = telefonoEfectivoLocal(c);
        if (telLocal != '—') {
          // 136-320: bool comprobado también al llamar.
          final ok =
              await launchUrl(Uri.parse('tel:+53$telLocal'));
          if (!ok && mounted) {
            mostrarSnack(context, 'No se pudo abrir el marcador.',
                significado: SignificadoChip.alerta);
          }
        }
      case 'seleccionar':
        setState(() => _modoSeleccion = true);
        _alternarSeleccion(c);
      case 'acceso':
        // 1.28 (M4-B1): menú de acceso del helper
        // compartido, sin salir de Buscar.
        await abrirMenuAccesoDesdeLista(
          context,
          clienteId: idMenu!,
          alTerminar: () async {
            if (mounted) await _buscar();
          },
          alAbrirFicha: () async {
            await Navigator.of(context).push(RutaIron(
                builder: (_) => FichaScreen(
                    clienteId: idMenu, origenHero: 'buscar')));
            if (mounted) await _buscar();
          },
          alDarAcceso: () async {
            await Navigator.of(context).push(RutaIron(
                builder: (_) => FichaScreen(
                    clienteId: idMenu,
                    origenHero: 'buscar',
                    irAAccesoAlAbrir: true)));
            if (mounted) await _buscar();
          },
        );
    }
  }

  /// Cadena de avisos a los seleccionados: uno por uno, en orden
  /// de urgencia (sin fecha/vencido primero). Cada paso muestra
  /// el cliente y espera confirmación — abrir WhatsApp no cuenta
  /// como avisado hasta que el usuario dice «Ya avisé».
  /// 1.25 T116 (F1-55): el tipo de aviso de la bandeja
  /// según los días — la marca del lote cae en el MISMO
  /// registro del día que usa la Bandeja WhatsApp.
  String _tipoAvisoPorDias(int? d) =>
      d == 0 ? 'vence_hoy' : (d != null && d > 0) ? 'por_vencer' : 'vencido';

  Future<void> _avisarSeleccionados() async {
    if (_avisandoSeleccionados) return;
    _avisandoSeleccionados = true;
    try {
      await _avisarSeleccionadosInterno();
    } finally {
      _avisandoSeleccionados = false;
    }
  }

  Future<void> _avisarSeleccionadosInterno() async {
    // 1.25 T116 (F1-54): la base es la SELECCIÓN, no la
    // lista filtrada visible — un seleccionado que dejó de
    // pasar el filtro actual desaparecía del flujo en
    // silencio aunque la barra lo seguía contando. Y las
    // exclusiones se CUENTAN Y SE NOMBRAN: antes todo
    // terminaba en «sin teléfono válido», falso cuando la
    // causa era ser Casa o protegido.
    // 1.49 (A10-03·d): la base se resuelve id a id
    // (clientePorId) en vez de cargar el padrón entero para
    // quedarse con los seleccionados. Se reproduce la foto
    // que listaClientes('') daba de ellos: solo ACTIVOS
    // (estado 'activo' o sin estado, como mirrorPorEstado)
    // y en su orden (compararPorNombre), porque el orden de
    // entrada alimenta el orden de la cadena tras el sort
    // por pagado_hasta de abajo.
    final todosL = <Map<String, dynamic>>[];
    for (final cid in _seleccionados) {
      final c = await clientePorId(cid);
      if (c != null &&
          (c['estado'] == 'activo' || c['estado'] == null)) {
        todosL.add(c);
      }
    }
    todosL.sort(compararPorNombre);
    if (!mounted) return;
    final hoy = hoyHabanaIso();
    final tocados = await LocalDb.instance.avisosWaContactados(hoy);
    // Congelación 0.5 · Yunque B (YB-FLU-02): el cliente con
    // la pausa aprobada EN CURSO queda fuera de la cadena (y
    // se cuenta y se nombra, como las demás exclusiones).
    // G-A-11 (1.39): el predicado es _enPausaFila — el mismo
    // de la fila y su botón — que suma el legado
    // estado='congelado' a las aprobadas en curso; antes la
    // cadena miraba solo las aprobadas y un congelado legado
    // seleccionado RECIBÍA el aviso. _pausados lo puebla
    // _buscar desde el mismo servicio de congelaciones.
    var nProtegidos = 0, nCasa = 0, nSinTel = 0, nYaHoy = 0, nPausa = 0;
    final conTel = <Map<String, dynamic>>[];
    for (final c in todosL) {
      final cid = idSeguroBuscar(c['id']);
      if (cid == null || !_seleccionados.contains(cid)) continue;
      if (esVistaProtegida(c)) {
        nProtegidos++;
      } else if (esCuentaCasa(c)) {
        nCasa++;
      } else if (_enPausaFila(c)) {
        nPausa++;
      } else if (telefonoEfectivoWa(c).isEmpty) {
        // 1.29 (FB-01): sin teléfono EFECTIVO (movil primero):
        // el migrado con número en `movil` SÍ entra en la cadena.
        nSinTel++;
      } else if (tocados.contains(
          '${_tipoAvisoPorDias(diasRestantes(textoSeguroBuscar(c['pagado_hasta'])))}_$cid')) {
        // F1-55: ya avisado hoy (por aquí o por la bandeja):
        // no se le escribe dos veces.
        nYaHoy++;
      } else {
        conTel.add(c);
      }
    }
    conTel.sort((a, b) => '${a['pagado_hasta'] ?? ''}'
        .compareTo('${b['pagado_hasta'] ?? ''}'));
    String causas() {
      final p = <String>[
        if (nSinTel > 0) '$nSinTel sin teléfono',
        if (nCasa > 0) '$nCasa Cuenta a la Casa',
        if (nPausa > 0) '$nPausa en congelación',
        if (nProtegidos > 0)
          '$nProtegidos ${nProtegidos == 1 ? 'protegido' : 'protegidos'}',
        if (nYaHoy > 0)
          '$nYaHoy ya ${nYaHoy == 1 ? 'avisado' : 'avisados'} hoy',
      ];
      return p.join(' · ');
    }

    if (conTel.isEmpty) {
      mostrarSnack(context,
          'Sin avisos posibles: ${causas().isEmpty ? 'la selección quedó vacía' : causas()}',
          significado: SignificadoChip.alerta);
      return;
    }
    if (causas().isNotEmpty) {
      mostrarSnack(context,
          'Se avisará a ${conTel.length}; quedan fuera: ${causas()}',
          significado: SignificadoChip.alerta);
    }
    var i = 0;
    var avisados = 0;
    // 20×20 T3 · S02-49: el paso solo se puede cerrar
    // como avisado tras ABRIR WhatsApp en este paso.
    var abrioWaPaso = false;
    while (mounted && i < conTel.length) {
      final c = conTel[i];
      final d = diasRestantes(textoSeguroBuscar(c['pagado_hasta']));
      final detalle = d == null
          ? 'Sin fecha de vencimiento'
          : d < 0
              ? 'Vencido hace ${d.abs()} '
                  '${d.abs() == 1 ? 'día' : 'días'}'
              : d == 0
                  ? 'Vence hoy'
                  : 'Vence en $d ${d == 1 ? 'día' : 'días'}';
      // SL-X2 (G02-3, familia UI-12): la presentación es la
      // hoja de la casa (HojaAccion). LÍMITE documentado:
      // showHojaIron no expone isDismissible, y esta pasada
      // guiada DEBE seguir siendo no-descartable (tocar
      // fuera o volver atrás no la cierra: cada paso se
      // resuelve con un botón) — así que la HojaAccion se
      // compone sobre el mismo showModalBottomSheet con
      // isDismissible: false, conservando la descartabilidad
      // intacta y unificando solo la presentación visual.
      // La X de la hoja equivale a «Terminar avisos» ('fin').
      final r = await showModalBottomSheet<String>(
        context: context,
        isDismissible: false,
        // 1.36 H-C2 (136-600): isDismissible no gobierna el
        // arrastre: sin enableDrag:false la pasada guiada
        // se cerraba arrastrando pese a ser no-descartable.
        enableDrag: false,
        isScrollControlled: true,
        builder: (ctx) => HojaAccion(
          titulo: 'Aviso ${i + 1} de ${conTel.length}',
          icono: Icons.chat_rounded,
          onCerrar: () => Navigator.pop(ctx, 'fin'),
          cuerpo: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${c['nombre'] ?? 'Cliente'}',
                  style: AppTexto.subtitulo),
              Text(detalle, style: AppTexto.secundario),
              // 1.48 (F2A-02): la pasada enseña el teléfono al
              // que se escribe (014-05), con el mismo formato
              // agrupado del menú rápido.
              Builder(builder: (_) {
                final telP = telefonoEfectivoLocal(c);
                final telFmtP = telefonoAgrupado4(telP);
                return Text('WhatsApp · $telFmtP',
                    style: AppTexto.secundario);
              }),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.chat_rounded),
                  label: const Text('Abrir WhatsApp'),
                  onPressed: () => Navigator.pop(ctx, 'abrir'),
                ),
              ),
              const SizedBox(height: 8),
              // 1.48 (F2A-02): el registro «Ya avisé» es la
              // acción que cierra el paso — botón lleno
              // principal, no secundario bajo «Abrir
              // WhatsApp» (014-06).
              // S02-49: sin haber abierto WhatsApp en este
              // paso, el botón nace APAGADO y la hoja dice
              // por qué: el aviso solo se registra tras el
              // envío.
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: abrioWaPaso
                      ? () => Navigator.pop(ctx, 'avise')
                      : null,
                  child: const Text('Ya avisé · Siguiente'),
                ),
              ),
              if (!abrioWaPaso) ...[
                const SizedBox(height: 4),
                Text(
                  'Abre WhatsApp primero: «Ya avisé» se '
                  'activa al volver, con el envío hecho.',
                  style: AppTexto.metadato,
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx, 'saltar'),
                  child: const Text('Saltar'),
                ),
              ),
              Center(
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, 'fin'),
                  child: const Text('Terminar avisos'),
                ),
              ),
            ],
          ),
        ),
      );
      if (r == 'abrir') {
        abrioWaPaso = true;
        await _abrirWhatsapp(c);
        // Sin avanzar: al volver de WhatsApp el mismo paso se
        // muestra otra vez para confirmar con «Ya avisé».
        continue;
      }
      if (r == 'avise') {
        // 20×20 T3 · S02-53: primero se PERSISTE y solo
        // tras persistir se cuenta — antes avisados++
        // iba delante y, con id nulo, el paso avanzaba y
        // contaba sin dejar rastro.
        final cidOk = idSeguroBuscar(c['id']);
        var registrado = false;
        if (cidOk != null) {
          try {
            await LocalDb.instance.marcarAvisoWaContactado(
                cidOk, _tipoAvisoPorDias(d), hoy);
            registrado = true;
          } catch (e) {
            AppLog.error('buscar', 'aviso_wa_registro_fallo',
                d: '$e');
          }
        }
        if (!registrado) {
          if (mounted) {
            mostrarSnack(
                context,
                'No se pudo registrar el aviso de '
                '${c['nombre'] ?? 'este cliente'}: no quedó '
                'marcado. Reinténtalo o salta el paso.',
                significado: SignificadoChip.error);
          }
          continue; // mismo paso: ni cuenta ni avanza
        }
        avisados++;
        // 1.25 T116 (F1-55): el «Ya avisé» deja RASTRO en
        // el registro del día — si el flujo se interrumpe,
        // al reabrirlo esos clientes se saltan y su fila
        // enseña «Avisado hoy».
        if (mounted) {
          setState(() => _avisadosHoyIds.add(cidOk!));
        }
      }
      if (r == 'avise' || r == 'saltar') {
        abrioWaPaso = false;
        i++;
        continue;
      }
      break; // 'fin' o cierre inesperado
    }
    if (!mounted) return;
    setState(() {
      _modoSeleccion = false;
      _seleccionados.clear();
    });
    mostrarSnack(
        context,
        avisados > 0
            ? 'Avisos completados: $avisados de ${conTel.length}'
            : 'Avisos cancelados',
        significado:
            avisados > 0 ? SignificadoChip.exito : SignificadoChip.alerta);
  }

  /// 1.25 T52: la acción fantasma de una fila de Buscar,
  /// ya resuelta a botón (o null). La decisión (qué acción
  /// toca) vive en la función pura accionPrincipalBuscar.
  ({String texto, IconData icono, VoidCallback alTocar})?
      _accionFilaBuscar(Map<String, dynamic> c,
          {required int? dias, required bool protegido}) {
    final cual = accionPrincipalBuscar(
      dias: dias,
      esCasa: esCuentaCasa(c),
      protegido: protegido,
      seleccion: _modoSeleccion,
      // 1.29 (FB-01): teléfono efectivo (movil primero).
      tieneTelefonoWa: telefonoEfectivoWa(c).isNotEmpty,
      // Yunque 2.34 (D-4): pausa en curso (sistema nuevo) o
      // congelado legado: sin acción fantasma.
      enPausa: _enPausaFila(c),
    );
    return switch (cual) {
      'cobrar' => (
          texto: 'Cobrar',
          icono: Icons.payments_rounded,
          alTocar: () => _cobrarDesdeBuscar(c)
        ),
      'avisar' => (
          texto: 'Avisar',
          icono: Icons.chat_rounded,
          alTocar: () => _abrirWhatsapp(c)
        ),
      _ => null,
    };
  }

  bool _pagoEnCursoBuscar = false;

  /// 1.25 T52: cobrar desde la fila de Buscar — el MISMO
  /// flujo que el cobro rápido de Listas (permiso con
  /// refresco, bloqueo de Casa, diálogo, Preview con
  /// Recibo y Deshacer). Nada de un segundo camino.
  Future<void> _cobrarDesdeBuscar(Map<String, dynamic> c) async {
    if (_pagoEnCursoBuscar) return;
    _pagoEnCursoBuscar = true;
    try {
      if (!await permisoOperativoOkConRefresco(context,
          () => PermisosEntrenador().canCobrarPagos, 'cobrar pagos')) {
        return;
      }
      if (await mostrarBloqueoCasa(context, c)) return;
      if (!mounted) return;
      final payload = await pagoDialogo(context, c);
      if (payload == null || !mounted) return;
      final r = await cobrarConPreviewYRecibo(
        context: context,
        nombreCliente: '${c['nombre'] ?? ''}',
        payload: payload,
      );
      if (!mounted) return;
      if (r == ResultadoCobro.deshecho) {
        mostrarSnack(context, 'Cobro deshecho',
            significado: SignificadoChip.exito);
      }
      // 1.50 (B4a-16): ya no se re-busca siempre al
      // volver — si se deshizo, nada cambió; si se
      // guardó y NO hay filtros, la fila se parchea en
      // memoria (nuevo pagado_hasta del payload) y lleva
      // el sello «Cobrado», como en Listas. Solo con
      // filtros activos (la fila puede salir de la
      // lente) se re-busca.
      final sinFiltros = _filtro == 'todos' &&
          _rangoEdad == 'todas' &&
          !_enNotas;
      if (debeRebuscarTrasCobroBuscar(
          guardado: r == ResultadoCobro.guardado,
          sinFiltros: sinFiltros)) {
        _buscar();
      } else if (r == ResultadoCobro.guardado) {
        final idCob = idSeguroBuscar(c['id']);
        if (idCob != null && mounted) {
          setState(() {
            _cobradosSesionBuscar.add(idCob);
            final i = _res.indexWhere(
                (x) => idSeguroBuscar(x['id']) == idCob);
            if (i >= 0 && payload['pagado_hasta'] != null) {
              _res[i] = {
                ..._res[i],
                'pagado_hasta': payload['pagado_hasta'],
              };
            }
          });
        }
      }
      // ARG136-08: por la vía que consume el error a
      // propósito (el finally no captura el fallo asíncrono).
      SyncEngine.instance.pushEnSegundoPlano();
    } catch (e) {
      // A10-17·d (SOL): el try/finally no capturaba — un
      // fallo del cobro (permiso, diálogo, cobro con
      // recibo) subía sin nombre a los llamadores void y
      // el dueño no sabía si cobró o no. Captura con
      // bitácora + aviso amable; SIN reintento automático
      // (la guarda _pagoEnCursoBuscar no se toca).
      AppLog.error('buscar', 'cobrar_desde_buscar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar el cobro. Revisa el cliente antes de reintentar.',
            significado: SignificadoChip.error);
      }
    } finally {
      _pagoEnCursoBuscar = false;
    }
  }

  /// 1.38 (G14): las opciones de filtro del Directorio
  /// con su conteo y su punto de color — UNA sola
  /// definición: la pintan el botón «Filtros» (la activa,
  /// como resumen) y la hoja de filtros (todas).
  /// Sustituye a la fila permanente de chips (la regla de
  /// Jc del 2026-11-13: lo ocasional va plegado).
  /// 1.43: las opciones viven en DOS grupos — el estado
  /// de mensualidad y la familia «ficha incompleta»
  /// (sin foto, sin móvil, sin carnet), que la hoja
  /// separa con su divisor rotulado; el resumen del
  /// botón no distingue grupos: enseña la activa, sea
  /// del grupo que sea.
  List<({String valor, String etiqueta, Color? punto})>
      get _opcionesFiltroEstado => [
            (
              valor: 'todos',
              etiqueta: 'Todos (${conteoHojaBuscar(_busco, _conteos['todos'] ?? 0)})',
              punto: null,
            ),
            (
              valor: 'aldia',
              etiqueta: 'Al día (${conteoHojaBuscar(_busco, _conteos['aldia'] ?? 0)})',
              punto: AppColores.exito,
            ),
            (
              valor: 'porvencer',
              etiqueta: 'Por vencer (${conteoHojaBuscar(_busco, _conteos['porvencer'] ?? 0)})',
              punto: AppColores.alerta,
            ),
            (
              valor: 'vencidos',
              etiqueta: 'Vencidos (${conteoHojaBuscar(_busco, _conteos['vencidos'] ?? 0)})',
              punto: AppColores.error,
            ),
          ];

  List<({String valor, String etiqueta, Color? punto})>
      get _opcionesFiltroFicha => [
            (
              valor: 'sinfoto',
              etiqueta: 'Sin foto (${conteoHojaBuscar(_busco, _conteos['sinfoto'] ?? 0)})',
              punto: null,
            ),
            (
              valor: 'sinmovil',
              etiqueta: 'Sin móvil (${conteoHojaBuscar(_busco, _conteos['sinmovil'] ?? 0)})',
              punto: null,
            ),
            (
              valor: 'sincarnet',
              etiqueta: 'Sin carnet (${conteoHojaBuscar(_busco, _conteos['sincarnet'] ?? 0)})',
              punto: null,
            ),
          ];

  /// La lista plana de siempre (los dos grupos seguidos):
  /// la consume el resumen del botón «Filtros».
  List<({String valor, String etiqueta, Color? punto})>
      get _opcionesFiltro =>
          [..._opcionesFiltroEstado, ..._opcionesFiltroFicha];

  String _etiquetaFiltro(String valor) => _opcionesFiltro
      .firstWhere((o) => o.valor == valor,
          orElse: () => _opcionesFiltro.first)
      .etiqueta;

  /// Una fila de la hoja de filtros: punto de color (o su
  /// hueco), etiqueta con conteo y la marca en la activa.
  /// Cierra con el contexto de la HOJA (Builder), como
  /// manda showHojaIron.
  Widget _filaHojaFiltro(
      ({String valor, String etiqueta, Color? punto}) o) {
    return Builder(
      builder: (ctx) => ListTile(
        leading: o.punto == null
            ? const SizedBox(width: 10)
            : Icon(Icons.circle_rounded, size: 10, color: o.punto),
        title: Text(o.etiqueta),
        trailing: _filtro == o.valor
            ? const Icon(Icons.check_rounded,
                color: AppColores.naranja)
            : null,
        onTap: () => Navigator.pop(ctx, o.valor),
      ),
    );
  }

  /// 1.38 (G14): la hoja de filtros — las opciones con su
  /// conteo y el punto de color de siempre; la activa
  /// lleva la marca. Elegir aplica y cierra, con la
  /// semántica que tenían los chips.
  /// 1.43: la hoja ya no filtra «por estado» a secas —
  /// título «Filtrar clientes» y dos grupos: primero el
  /// estado y, tras un divisor rotulado «Ficha
  /// incompleta», las tres de completitud.
  Future<void> _abrirHojaFiltros() async {
    final elegido = await showHojaIron<String>(
      context,
      titulo: 'Filtrar clientes',
      icono: Icons.filter_list_rounded,
      cuerpo: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in _opcionesFiltroEstado) _filaHojaFiltro(o),
          const Divider(height: AppEspacio.lg),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.md, 0, AppEspacio.md, AppEspacio.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Ficha incompleta',
                style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          for (final o in _opcionesFiltroFicha) _filaHojaFiltro(o),
        ],
      ),
    );
    if (elegido == null || elegido == _filtro || !mounted) return;
    // 136-605: cambiar el filtro también limpia la selección.
    _limpiarSeleccionPorFiltro();
    setState(() => _filtro = elegido);
    _buscar();
  }

  /// v1.0.15: chip de rango de edad (búsqueda avanzada).
  Widget _chipEdad(String valor, String etiqueta) {
    final activo = _rangoEdad == valor;
    return ChoiceChip(
      label: Text(etiqueta, style: AppTexto.metadato),
      selected: activo,
      // 1.32 (integración, RD-5): densidad NO compacta y
      // objetivo de 48, como los antiguos chips de filtro.
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: (_) {
        _limpiarSeleccionPorFiltro();
        setState(() => _rangoEdad = valor);
        _buscar();
      },
    );
  }
}

/// Fila de cliente con mini foto (reutilizable en listas).
class FilaCliente extends StatelessWidget {
  final Map<String, dynamic> cliente;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final Widget? leading;

  /// T2 (Bloque 2): origen del Hero de la foto ('buscar',
  /// 'listas'…). Sin origen, la fila no vuela.
  final String? origenHero;

  /// 1.24.2 (Buscar): densidad compacta — avatar más pequeño y
  /// menos aire vertical. Por defecto la fila de siempre.
  final bool compacta;

  /// 1.24.2 (Buscar): si viene, la fila muestra el botón directo
  /// de WhatsApp (aviso según el estado del cliente) en vez del
  /// chevron. Un [trailing] explícito sigue mandando.
  final VoidCallback? accionWhatsapp;

  /// 1.25 T11: enseñar la línea de contacto (teléfono o cola
  /// del carnet) para distinguir homónimos. El llamador la
  /// apaga en filas protegidas: nunca filtra el contacto de
  /// un protegido a un no-dueño.
  final bool desambiguar;

  /// 1.25 T116 (F1-26): texto del chip «Avisado · 12/10»
  /// cuando el llamador (Listas) sabe que la marca sigue
  /// vigente; null = sin chip. La marca deja de decirse
  /// solo con color y borde.
  final String? avisoChip;

  /// 1.25 T46: días de atraso (> 0) para pintar la barra de
  /// antigüedad bajo la fila (la pasan las pestañas de
  /// atrasados de Listas). Null = sin barra.
  final int? diasAtraso;

  /// 1.25 T52: la «próxima acción» probable de la fila,
  /// como botón fantasma bajo el chip de estado (Buscar la
  /// calcula por estado: cobrar si vencido, avisar si por
  /// vencer). Null = sin botón.
  final ({String texto, IconData icono, VoidCallback alTocar})?
      accionPrincipal;

  /// 1.37 (CAMPO-G6): el botón circular de cobro rápido de
  /// la fila (BotonCobroRapidoFila, el patrón de Listas) como
  /// pieza propia de la zona de acciones — el Directorio lo
  /// ofrece SIEMPRE (no solo cuando el estado lo convierte
  /// en «próxima acción»). Si la [accionPrincipal] es
  /// «Cobrar», el círculo la sustituye (mismo destino, sin
  /// duplicar el botón). Un [trailing] explícito sigue
  /// mandando entero: quien lo pasa (Listas) no ve el
  /// círculo por esta vía. Null = sin botón.
  final VoidCallback? accionCobro;

  /// 1.37 (CAMPO-G6): el menú rápido (⋮) como pieza propia
  /// al final de la zona de acciones, para que conviva con
  /// el botón de cobro en vez de taparlo como hacía al ir
  /// de [trailing]. Null = sin menú.
  final VoidCallback? accionMenu;

  /// 1.29 (D-13): el importe de la fila, en cifras TABULARES
  /// alineadas a la derecha (la columna de importes no baila
  /// entre filas). Es el hueco que le faltaba a la fila única
  /// para servir también en «por cobrar», que componía su
  /// propia fila con el importe a su manera. [importeEtiqueta]
  /// es la palabra bajo el importe («tarifa mensual»).
  final String? importeTexto;
  final String? importeEtiqueta;

  /// Yunque de cambios 1.31 (M1): en pausa aprobada en curso
  /// (solo lo pasa el directorio de Buscar, que tiene el
  /// conjunto): la fila dice pausa, no vencido.
  final bool enPausa;

  /// 1.34 Campo 2 (P-5): días restantes ya calculados
  /// por el llamador (el directorio los calcula para el
  /// deslizamiento): la fila no los recalcula en su build.
  final int? diasRestantesPre;

  /// 1.36 (136-248): ventana «por vencer» del anillo y del
  /// chip en ESTA superficie (Listas: 3, la de su pestaña;
  /// defecto de la casa: 7).
  final int umbralPorVencer;

  /// 1.36 (136-244): reservar el alto de la barra de
  /// antigüedad aunque la fila no la lleve (alto único en
  /// las pestañas de atrasados de Listas).
  final bool reservarBarra;

  /// P-GES-25 (1.48): por qué esta fila NO se puede cobrar
  /// (null = se puede). Ver `motivoNoCobrableFila`.
  final String? motivoNoCobro;

  /// 1.50 (B4a-13): la consulta que trajo la fila — su
  /// coincidencia se resalta en menta en el nombre.
  final String? consultaResaltar;

  /// 1.50 (B4a-13): extracto de la nota que casó (vía de
  /// notas), para enseñar qué trajo a la fila.
  final String? extractoNota;

  /// 1.51 (Pieza B de campo): el [trailing] explícito baja a
  /// una SEGUNDA línea bajo el nombre, subordinado, en vez de
  /// competir con él en la misma fila. Lo pide la Papelera:
  /// a 360 dp, checkbox + avatar + «Recuperar»/«Renovar» en
  /// la misma fila dejaban al nombre ~8 dp («Al…») y el badge
  /// de estado salía como una píldora vacía. Sin este flag
  /// (defecto), la fila es la de siempre en todas las demás
  /// superficies.
  final bool accionesAbajo;

  const FilaCliente(
      {super.key,
      required this.cliente,
      this.diasRestantesPre,
      this.enPausa = false,
      this.onTap,
      this.onLongPress,
      this.trailing,
      this.leading,
      this.origenHero,
      this.compacta = false,
      this.desambiguar = false,
      this.avisoChip,
      this.diasAtraso,
      this.accionPrincipal,
      this.accionCobro,
      this.accionMenu,
      this.accionWhatsapp,
      this.importeTexto,
      this.importeEtiqueta,
      this.umbralPorVencer = 7,
      this.motivoNoCobro,
      this.consultaResaltar,
      this.extractoNota,
      this.accionesAbajo = false,
      this.reservarBarra = false});

  @override
  Widget build(BuildContext context) => _FilaCliente(
      key: ValueKey(cliente['id']),
      cliente: cliente,
      diasRestantesPre: diasRestantesPre,
      enPausa: enPausa,
      onTap: onTap,
      onLongPress: onLongPress,
      trailing: trailing,
      leading: leading,
      origenHero: origenHero,
      compacta: compacta,
      desambiguar: desambiguar,
      avisoChip: avisoChip,
      diasAtraso: diasAtraso,
      accionPrincipal: accionPrincipal,
      accionCobro: accionCobro,
      accionMenu: accionMenu,
      accionWhatsapp: accionWhatsapp,
      importeTexto: importeTexto,
      importeEtiqueta: importeEtiqueta,
      umbralPorVencer: umbralPorVencer,
      motivoNoCobro: motivoNoCobro,
      consultaResaltar: consultaResaltar,
      extractoNota: extractoNota,
      accionesAbajo: accionesAbajo,
      reservarBarra: reservarBarra);
}

class _FilaCliente extends StatefulWidget {
  /// Yunque de cambios 1.31 (M1): el cliente está en pausa
  /// aprobada en curso (conjunto del directorio): su chip y
  /// su anillo dicen pausa, no vencido.
  final bool enPausa;
  final int? diasRestantesPre;
  final Map<String, dynamic> cliente;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final Widget? leading;
  final String? origenHero;
  final bool compacta;
  final bool desambiguar;
  final String? avisoChip;
  final int? diasAtraso;
  final ({String texto, IconData icono, VoidCallback alTocar})?
      accionPrincipal;
  final VoidCallback? accionCobro;
  final VoidCallback? accionMenu;
  final VoidCallback? accionWhatsapp;
  final String? importeTexto;
  final String? importeEtiqueta;
  final int umbralPorVencer;
  final bool reservarBarra;
  final String? consultaResaltar;
  final String? extractoNota;

  /// 1.51 (Pieza B): ver [FilaCliente.accionesAbajo].
  final bool accionesAbajo;

  /// P-GES-25 (1.48): por qué esta fila NO se puede cobrar
  /// (de `motivoNoCobrableFila`), en palabras bajo el chip
  /// de estado. Null = se puede cobrar (la fila lleva su
  /// botón y no dice nada).
  final String? motivoNoCobro;
  const _FilaCliente(
      {super.key,
      required this.cliente,
      this.diasRestantesPre,
      this.enPausa = false,
      this.onTap,
      this.onLongPress,
      this.trailing,
      this.leading,
      this.origenHero,
      this.compacta = false,
      this.desambiguar = false,
      this.avisoChip,
      this.diasAtraso,
      this.accionPrincipal,
      this.accionCobro,
      this.accionMenu,
      this.accionWhatsapp,
      this.importeTexto,
      this.importeEtiqueta,
      this.umbralPorVencer = 7,
      this.motivoNoCobro,
      this.consultaResaltar,
      this.extractoNota,
      this.accionesAbajo = false,
      this.reservarBarra = false});

  @override
  State<_FilaCliente> createState() => _FilaClienteState();
}

class _FilaClienteState extends State<_FilaCliente> {
  File? _foto;
  String? _resueltoPara;

  /// FOTO-IMPL-4: estado de confirmación de la foto en el
  /// servidor (microindicador del avatar); null = confirmada
  /// o sin foto en la cola.
  String? _estadoFoto;
  String? _estadoResueltoPara;

  // 1.31 (campo 2026-11-09): escucha de aterrizajes de la
  // cola de precarga — cuando la foto de ESTA fila llega a
  // la caché, se re-resuelve desde disco y la miniatura
  // aparece sin esperar a un scroll o a volver de la ficha.
  StreamSubscription<String>? _subFoto;

  // 1.49 (A10-05·d): consultas EN VUELO compartidas entre
  // filas — al hacer scroll, el framework recrea estados y
  // la misma foto/uuid se resolvía varias veces a la vez
  // (disco y BD por fila). Compartir SOLO la consulta en
  // curso (al completarse, la entrada sale del mapa: la
  // siguiente resolución vuelve a leer fresco, como antes)
  // no cambia ningún resultado: cada fila aplica el suyo
  // con sus guardas de siempre.
  static final Map<String, Future<String?>> _estadoFotoEnVuelo = {};
  static final Map<String, Future<File?>> _fotoDiscoEnVuelo = {};

  static Future<String?> _estadoFotoCompartido(String uuid) {
    final enVuelo = _estadoFotoEnVuelo[uuid];
    if (enVuelo != null) return enVuelo;
    final f = () async {
      try {
        return await FotosColaService.instance
            .estadoConfirmacionFoto(uuid);
      } finally {
        _estadoFotoEnVuelo.remove(uuid);
      }
    }();
    _estadoFotoEnVuelo[uuid] = f;
    return f;
  }

  /// Fases de DISCO de la resolución de foto (local, luego
  /// caché): null si la foto no está en el teléfono.
  static Future<File?> _fotoEnDisco(
      String? local, String? sp) async {
    if (local != null && local.isNotEmpty) {
      final f = File(local);
      if (await f.exists()) return f;
    }
    if (sp == null || sp.isEmpty) return null;
    return FotoCache.instance.enCacheParaLista(sp);
  }

  static Future<File?> _fotoDiscoCompartida(String? local, String? sp) {
    final clave = '${local ?? ''}|${sp ?? ''}';
    final enVuelo = _fotoDiscoEnVuelo[clave];
    if (enVuelo != null) return enVuelo;
    final f = () async {
      try {
        return await _fotoEnDisco(local, sp);
      } finally {
        _fotoDiscoEnVuelo.remove(clave);
      }
    }();
    _fotoDiscoEnVuelo[clave] = f;
    return f;
  }

  @override
  void initState() {
    super.initState();
    _subFoto = FotoCache.instance.aterrizajes.listen((ruta) {
      if (ruta == _resueltoPara && _foto == null) _resolverFoto();
    });
    _resolverFoto();
    _resolverEstadoFoto();
  }

  /// FOTO-IMPL-4: proyecta el estado de confirmación de la
  /// foto de esta fila (una consulta pequeña por fila con
  /// foto en la cola; sin foto_uuid no hay nada que
  /// proyectar). El resultado alimenta el microindicador
  /// del avatar: la lista deja de enseñar como definitiva
  /// una foto que el servidor aún no confirmó.
  Future<void> _resolverEstadoFoto({bool forzar = false}) async {
    final uuid = textoSeguroBuscar(widget.cliente['foto_uuid']);
    if (uuid == null || uuid.isEmpty) {
      if (_estadoFoto != null && mounted) {
        setState(() => _estadoFoto = null);
      }
      _estadoResueltoPara = uuid;
      return;
    }
    // A10-23·d: con forzar, el mismo uuid se re-resuelve:
    // un pull puede cambiar foto_storage (la foto ya subió)
    // sin tocar foto_uuid, y el estado de confirmación de
    // la cola ya no es el que se resolvió al montar.
    if (uuid == _estadoResueltoPara && !forzar) return;
    _estadoResueltoPara = uuid;
    String? estado;
    try {
      estado = await _estadoFotoCompartido(uuid);
    } catch (_) {
      estado = null;
    }
    if (!mounted || _estadoResueltoPara != uuid) return;
    setState(() => _estadoFoto = estado);
  }

  @override
  void dispose() {
    _subFoto?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(_FilaCliente old) {
    super.didUpdateWidget(old);
    // 1.34 Campo 2 (P-4): solo se re-resuelve si cambió la
    // ruta (foto_storage o foto_local). Antes se re-chequeaba
    // disco en CADA reconstrucción del padre para las filas
    // aún sin foto. La intención original de v1.1 (la foto
    // descargada en la ficha aparece al volver) la cubre la
    // escucha de aterrizajes de la cola: FotoCache.obtener
    // registra el aterrizaje y esta fila re-resuelve sola.
    if (old.cliente['foto_storage'] != widget.cliente['foto_storage'] ||
        old.cliente['foto_local'] != widget.cliente['foto_local']) {
      _resolverFoto();
      // A10-23·d: el cambio de foto_storage tras un pull
      // también re-resuelve el ESTADO (mismo uuid): el
      // indicador no se queda con la confirmación vieja.
      _resolverEstadoFoto(forzar: true);
    }
    if (old.cliente['foto_uuid'] != widget.cliente['foto_uuid']) {
      _resolverEstadoFoto();
    }
  }

  /// Resuelve la foto en DOS FASES (1.31, campo 2026-11-09):
  /// la fila solo espera DISCO — primero `foto_local` (la foto
  /// recién tomada en ESTE teléfono, el paso que la ficha
  /// tiene desde 1.28 y la lista nunca heredó) y luego la
  /// caché de FotoCache. Si no está en disco, la red va por
  /// la cola de precarga (concurrencia baja, timeout corto,
  /// caché negativa) y la miniatura entra por la escucha de
  /// aterrizajes. Antes la fila esperaba un GET de 30 s que
  /// con 3G malo moría a mitad y dejaba iniciales toda la
  /// sesión, relanzado en cada reconstrucción.
  Future<void> _resolverFoto() async {
    final sp = textoSeguroBuscar(widget.cliente['foto_storage']);
    // D-09 (1.21): si ESTA foto ya está resuelta y mostrada, la
    // re-comprobación de disco por reconstrucción no aporta
    // nada y se salta. Si aún no hay foto, se sigue re-chequeando
    // (la miniatura aparece al volver de la ficha, intención
    // original de v1.1).
    if (sp == _resueltoPara && _foto != null) return;
    // Argón: limpiar siempre que cambie el cliente, antes de async.
    if (sp != _resueltoPara && _foto != null && mounted) {
      setState(() => _foto = null);
    }
    _resueltoPara = sp;
    // FASES DE DISCO (compartidas en vuelo, A10-05·d):
    // 1: la foto local de este teléfono manda (vale aunque
    // foto_storage aún sea null: no ha subido). 2: la caché
    // descargada — 1.34 Campo 2 (P-3): resolución de lista,
    // si la original no está pero su hermana ligera sí, se
    // pinta la ligera.
    final local = textoSeguroBuscar(widget.cliente['foto_local']);
    final enDisco = await _fotoDiscoCompartida(local, sp);
    if (!mounted || _resueltoPara != sp) return;
    if (enDisco != null) {
      setState(() => _foto = enDisco);
      return;
    }
    if (sp == null || sp.isEmpty) return;
    // FASE RED (fuera de la fila): precarga encolada.
    FotoCache.instance.precargar([sp]);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cliente;
    final ph = textoSeguroBuscar(c['pagado_hasta']);
    // P-5: una sola vez por fila — si el directorio ya lo
    // calculó para el deslizamiento, se reutiliza.
    final d = widget.diasRestantesPre ?? diasRestantes(ph);
    // Iniciales para el placeholder (ej: "Juan Pérez" -> "JP")
    // 1.28 (M4-A9/R3M4-H10): nombre visible de la casa — una
    // fila sin nombre se pinta «Sin nombre», no «null».
    final nombre = nombreVisibleCliente(c);
    // A10-15·d: las «iniciales» que se calculaban aquí no
    // las leía nadie (AvatarCliente recibe el nombre).
    // Foto (mismo widget en la rama normal y en la protegida).
    final foto = AvatarCliente(
      nombre: nombre,
      foto: _foto,
      tamano: TamanoAvatar.l,
      heroTag: widget.origenHero == null
          ? null
          : tagHeroCliente(widget.origenHero!, c['id']),
    );
    // 1.24.2 (Buscar): semáforo en el avatar de la rama normal —
    // el anillo dice el estado sin leer la fila: verde al día,
    // ámbar por vencer (≤7 días), rojo vencido o sin fecha y
    // dorado para la Cuenta a la Casa. La rama protegida no lo
    // lleva (no debe filtrar el estado).
    final esCasaAnillo = esCuentaCasa(c);
    final colorSemaforo = esCasaAnillo
        ? AppColores.casaIcono
        : widget.enPausa
            ? AppColores.info
            : (d == null || d < 0)
                ? AppColores.error
                // 1.36 (136-248): el umbral ámbar es el de
                // la superficie (Listas pasa 3, su ventana
                // «Por vencer»): a 4–7 días en Listas el
                // anillo ya es verde, como su pestaña.
                : d <= widget.umbralPorVencer
                    ? AppColores.alerta
                    : AppColores.exito;
    final fotoSemaforo = AvatarCliente(
      nombre: nombre,
      foto: _foto,
      tamano: widget.compacta ? TamanoAvatar.m : TamanoAvatar.l,
      heroTag: widget.origenHero == null
          ? null
          : tagHeroCliente(widget.origenHero!, c['id']),
      colorBorde: colorSemaforo,
      grosorBorde: 2.5,
      // FOTO-IMPL-4: microindicador de confirmación (solo la
      // rama normal; la protegida no filtra estados).
      estadoFoto: _estadoFoto,
    );
    final tieneNotas =
        '${c['notas'] ?? ''}'.trim().isNotEmpty;
    // Cliente protegido (2026-10-26, A1 Argón): el entrenador solo
    // ve avatar, nombre y candado. Sin badge, sin días, sin
    // leading (selección de papelera) y sin trailing (acciones
    // rápidas como cobro o WhatsApp). El onTap se conserva: abrir
    // la ficha muestra la vista bloqueada (foto + nombre).
    if (esVistaProtegida(c)) {
      return InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
          child: Row(
            children: [
              foto,
              const SizedBox(width: AppEspacio.md),
              Expanded(
                child: Text(nombre,
                    style:
                        AppTexto.subtitulo),
              ),
              // 1.36 H-B2 (136-602): el candado se anuncia.
              Tooltip(
                message: 'Cliente protegido',
                child: Semantics(
                  label: 'Cliente protegido',
                  child: Icon(Icons.lock_rounded,
                      color: AppColores.naranja),
                ),
              ),
            ],
          ),
        ),
      );
    }
    // v1.1: badge según días restantes (con icono + texto, nunca solo color)
    // FIN-28 de Argón (1.20): la Cuenta a la Casa no vence —
    // distintivo dorado «Casa» (patrón de Control de Acceso) en
    // vez del badge de días, que la pintaba «Vencido»/«Sin
    // fecha» por su pagado_hasta nulo o viejo.
    final esCasa = esCuentaCasa(c);
    // 1.25 T47: UN solo chip con el estado Y la fecha —
    // la insignia corta y la línea de días se funden (la
    // fecha exacta de F1-21 vive ahora dentro del chip).
    // Sin fecha: chip «SIN PAGOS» gris (el truco de
    // convertir null en 999999 días pintaba «AL DÍA» a
    // quien nunca pagó; T04 lo curó en el modelo y aquí
    // llega a la fila).
    final chipFila = chipEstadoFila(
        dias: d,
        pagadoHasta: ph,
        enPausa: widget.enPausa,
        umbralPorVencer: widget.umbralPorVencer);
    // 1.25 T47: el texto de días vive dentro del chip
    // (chipEstadoFila); Casa conserva su chip dorado con
    // el texto completo.
    final textoDiasCasa = 'Cuenta a la Casa · sin vencimiento';
    // 1.25 T11: línea de contacto para desambiguar homónimos
    // (teléfono si hay; si no, la cola del carnet).
    // 1.29 (FB-01 · D-B1-02): el teléfono que se pinta es el
    // EFECTIVO (movil primero, 8 dígitos limpios): antes se
    // tomaban los dígitos crudos de `telefono` y, en un
    // migrado, la línea «📞» enseñaba la cola de su CARNET
    // como si fuera su número.
    String? lineaContacto;
    if (widget.desambiguar) {
      final telLocal = telefonoEfectivoLocal(c);
      if (telLocal != '—') {
        lineaContacto = '📞 $telLocal';
      } else {
        final carnet =
            '${c['carnet'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');
        if (carnet.length >= 4) {
          lineaContacto =
              'Carnet ··${carnet.substring(carnet.length - 4)}';
        }
      }
    }
    // Campo 1.35 (2026-11-17): el chip de estado y el
    // chip de avisado se arman como locales y comparten
    // UNA fila en la columna de la fila (ver más abajo):
    // el avisado ocupaba una línea propia y la fila
    // crecía solo en los avisados.
    final Widget elChipEstado = esCasa
        ? Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.sm,
                vertical: AppEspacio.xs),
            decoration: BoxDecoration(
              color: AppColores.casaFondo,
              borderRadius:
                  BorderRadius.circular(AppRadio.circular),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.home_rounded,
                    size: 16, color: AppColores.casaIcono),
                const SizedBox(width: 4),
                // Jornada 1 de la 1.34: el texto
                // completo desbordaba 3,1 px en la fila
                // con los dos botones del trailing
                // (Listas); flexible con elipsis en vez
                // de recorte seco.
                Flexible(
                  child: Text(textoDiasCasa,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.etiqueta.copyWith(
                          color: AppColores.casaTexto)),
                ),
              ],
            ),
          )
        : BadgeEstado(
            estado: chipFila.estado,
            texto: chipFila.texto,
            fecha: chipFila.fecha);
    // 1.25 T116 (F1-26): el chip de avisado en TEXTO,
    // junto a los días.
    final Widget? elChipAvisado = widget.avisoChip == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.sm,
                vertical: AppEspacio.xs),
            decoration: BoxDecoration(
              color: AppColores.exito.withValues(alpha: 0.14),
              borderRadius:
                  BorderRadius.circular(AppRadio.circular),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_rounded,
                    size: 13,
                    color: AppColores.exitoTexto(context)),
                const SizedBox(width: 3),
                // Campo 1.35 (2026-11-17): flexible con
                // elipsis — al compartir la fila con el
                // chip de estado, el avisado también cede
                // si la columna es estrecha (fila con
                // acción ancha en el trailing), en vez de
                // desbordar la fila.
                Flexible(
                  child: Text(widget.avisoChip!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.etiqueta.copyWith(
                          // Pasada (Argón): el texto
                          // del chip (12 px) va en el
                          // token resuelto, no en el
                          // exito de relleno.
                          color: AppColores.exitoTexto(context),
                          fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          );
    // 1.51 (Pieza B): con accionesAbajo y trailing explícito,
    // el trailing sale de la fila principal y baja a una
    // segunda línea bajo el nombre (ver FilaCliente).
    final accionesAbajoActivas =
        widget.accionesAbajo && widget.trailing != null;
    final filaPrincipal = InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: AppEspacio.lg,
            vertical: widget.compacta ? AppEspacio.xs : AppEspacio.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
            // v1.1 papelera: el leading (checkbox) convive con la foto,
            // no la reemplaza.
            if (widget.leading != null) ...[
              widget.leading!,
              const SizedBox(width: AppEspacio.sm),
            ],
            // Foto con semáforo (la rama protegida usa la pelada).
            fotoSemaforo,
            const SizedBox(width: AppEspacio.md),
            // Nombre (+ icono si tiene notas) + badge + días
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        // 1.50 (B4a-13): la coincidencia
                        // con la consulta se resalta en
                        // menta dentro del nombre.
                        child: Text.rich(
                          TextSpan(children: [
                            for (final seg in segmentosResaltadosNombre(
                                nombre,
                                widget.consultaResaltar ?? ''))
                              TextSpan(
                                  text: seg.texto,
                                  style: seg.resaltar
                                      ? const TextStyle(
                                          color: AppColores.exito,
                                          fontWeight: FontWeight.w800)
                                      : null),
                          ]),
                          style: AppTexto.subtitulo,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (tieneNotas) ...[
                        const SizedBox(width: 6),
                        Icon(IconosCasa.nota,
                            size: 15,
                            color: AppColores.textoSecundario(
                                context)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  // 1.25 T47: un solo chip de estado con
                  // fecha (Casa: su chip dorado de siempre,
                  // con el texto completo).
                  // Campo 1.35 (2026-11-17): el chip de
                  // avisado comparte ESTA fila, a la
                  // derecha del de estado (armados arriba
                  // como locales) — ocupaba una línea
                  // propia bajo el estado y la fila crecía
                  // 18 dp solo en los avisados: parte de
                  // las alturas disparejas del Directorio
                  // que marcó Jc. El de estado va flexible
                  // flojo: conserva su tamaño y solo cede
                  // (con su elipsis interna) si ambos no
                  // caben.
                  Row(
                    children: [
                      Flexible(
                          fit: FlexFit.loose, child: elChipEstado),
                      if (elChipAvisado != null) ...[
                        const SizedBox(width: AppEspacio.sm),
                        Flexible(
                            fit: FlexFit.loose, child: elChipAvisado),
                      ],
                      // 1.50 (B4a-13): la marca de
                      // aproximada vive en CADA fila, no
                      // solo en el rótulo del grupo.
                      if (c['aproximado'] == true) ...[
                        const SizedBox(width: AppEspacio.sm),
                        Flexible(
                          fit: FlexFit.loose,
                          child: Container(
                            key: const ValueKey('fila-aproximada'),
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppEspacio.sm,
                                vertical: AppEspacio.xs),
                            decoration: BoxDecoration(
                              color: AppColores.exito
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(
                                  AppRadio.circular),
                            ),
                            child: const Text('Aproximada',
                                style: AppTexto.metadato),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (lineaContacto != null) ...[
                    const SizedBox(height: 2),
                    Text(lineaContacto,
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.textoSecundario(
                                context))),
                  ],
                  // 1.50 (B4a-13): el extracto de la nota
                  // que casó, bajo el contacto.
                  if (widget.extractoNota != null) ...[
                    const SizedBox(height: 2),
                    Text('Nota: ${widget.extractoNota}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.textoSecundario(
                                context))),
                  ],
                  // P-GES-25 (1.48): la fila que no se puede
                  // cobrar lo DICE (y por qué), en vez de
                  // limitarse a no pintar el botón.
                  if (widget.motivoNoCobro != null) ...[
                    const SizedBox(height: 2),
                    Text(widget.motivoNoCobro!,
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.textoSecundario(
                                context))),
                  ],
                  // 1.25 T52: la próxima acción probable
                  // (avisar/cobrar) — Campo 1.35
                  // (2026-11-17): ya NO vive aquí como
                  // botón fantasma bajo el estado: esa
                  // línea condicional hacía la fila 42 dp
                  // más alta que sus vecinas (las alturas
                  // disparejas del Directorio que marcó
                  // Jc). La acción pasa a la zona trailing
                  // como pastilla, con su objetivo de 48
                  // de UI-24 intacto (ver el trailing de
                  // esta misma fila).
                  // 1.25 T116 (F1-26): el chip de avisado
                  // en TEXTO, junto a los días — Campo
                  // 1.35: junto de verdad, en la fila del
                  // chip de estado (arriba), no en una
                  // línea propia.
                ],
              ),
            ),
            // 1.29 (D-13): la columna de importe de la fila
            // única — cifras tabulares alineadas a la derecha
            // (no bailan entre filas) y su palabra debajo
            // cuando el llamador la da («tarifa mensual»).
            if (widget.importeTexto != null) ...[
              const SizedBox(width: AppEspacio.sm),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    widget.importeTexto!,
                    // 1.36 (136-310/314): en la fila el dinero
                    // MANDA — mismo escalón que el nombre pero
                    // negrita y tabular (antes Δ peso = 0).
                    style: AppTexto.conTabulares(AppTexto.subtitulo
                        .copyWith(fontWeight: FontWeight.bold)),
                  ),
                  if (widget.importeEtiqueta != null)
                    Text(
                      widget.importeEtiqueta!,
                      style: AppTexto.minuscula.copyWith(
                          color:
                              AppColores.textoSecundario(context)),
                    ),
                ],
              ),
            ],
            // Acción rápida, botón de WhatsApp (1.24.2) o chevron.
            // Campo 1.35 (2026-11-17): la acción principal
            // (avisar/cobrar, T52) vive AQUÍ como pastilla —
            // la fila mide lo mismo con acción y sin ella.
            // Si la acción ES «Avisar», la pastilla ES el
            // botón de WhatsApp (su alTocar es el mismo
            // destino que accionWhatsapp en el Directorio):
            // no se duplica el botón de chat; con otra
            // acción («Cobrar»), el chat acompaña a la
            // pastilla. Un trailing explícito del llamador
            // manda como siempre (Listas no cambia).
            // 1.37 (CAMPO-G6): la zona admite además el
            // botón circular de cobro (accionCobro) al frente
            // y el menú rápido (accionMenu) al final, como
            // piezas propias. Si la acción principal ES
            // «Cobrar» y el círculo viene, la pastilla no se
            // pinta: el círculo la sustituye (mismo destino,
            // sin dos botones de cobro en la misma fila); el
            // chat acompaña igual que acompañaba a la
            // pastilla. Sin ninguna pieza, el chevron de
            // siempre.
            if (!accionesAbajoActivas)
            widget.trailing ??
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.accionCobro != null)
                      BotonCobroRapidoFila(
                          onPressed: widget.accionCobro),
                    if (widget.accionPrincipal != null &&
                        !(widget.accionCobro != null &&
                            widget.accionPrincipal!.texto ==
                                'Cobrar')) ...[
                      if (widget.accionCobro != null)
                        const SizedBox(width: AppEspacio.sm),
                      TextButton.icon(
                        icon: Icon(widget.accionPrincipal!.icono,
                            size: 16),
                        label: Text(widget.accionPrincipal!.texto),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.sm),
                          // 1.35 (UI-24): el objetivo de
                          // 48 de la casa, declarado —
                          // crece la caja, no el contenido.
                          minimumSize: const Size(64, 48),
                          tapTargetSize:
                              MaterialTapTargetSize.padded,
                          foregroundColor: AppColores.naranja,
                        ),
                        onPressed: widget.accionPrincipal!.alTocar,
                      ),
                    ],
                    if (widget.accionWhatsapp != null &&
                        widget.accionPrincipal?.texto != 'Avisar')
                      IconButton(
                        icon: const Icon(Icons.chat_rounded,
                            color: AppColores.whatsapp),
                        tooltip: 'Avisar por WhatsApp',
                        // 1.35 (UI-24): sin densidad
                        // compacta — el botón medía 40 dp
                        // de alto tocable; a densidad
                        // estándar toca los 48 de la casa
                        // sin cambiar el glifo ni la fila.
                        onPressed: widget.accionWhatsapp,
                      ),
                    if (widget.accionMenu != null)
                      IconButton(
                        icon: const Icon(Icons.more_vert_rounded),
                        tooltip: 'Acciones rápidas',
                        onPressed: widget.accionMenu,
                      ),
                    if (widget.accionCobro == null &&
                        widget.accionPrincipal == null &&
                        widget.accionWhatsapp == null &&
                        widget.accionMenu == null)
                      Icon(Icons.chevron_right_rounded,
                          color:
                              AppColores.textoSecundario(context)),
                  ],
                ),
              ],
            ),
            // 1.51 (Pieza B): la segunda línea de acciones,
            // alineada con la columna del nombre (tras el
            // leading y el avatar): el nombre manda en la
            // primera línea y las acciones quedan
            // subordinadas, sin botones comiéndose la fila.
            if (accionesAbajoActivas) ...[
              const SizedBox(height: AppEspacio.sm),
              Padding(
                padding: EdgeInsets.only(
                    left: (widget.leading != null
                            ? 48 + AppEspacio.sm
                            : 0) +
                        (widget.compacta ? 44 : 56) +
                        AppEspacio.md),
                child: widget.trailing!,
              ),
            ],
          ],
        ),
      ),
    );
    // 1.25 T46: barra de antigüedad bajo la fila (solo la
    // piden las pestañas de atrasados): el largo crece con
    // los días de atraso hasta los 60 y el color pasa de
    // ámbar a rojo a los 30, como el semáforo de siempre.
    final atraso = widget.diasAtraso;
    if (atraso == null || atraso <= 0) {
      // 1.36 (136-244): en las pestañas de atrasados, la
      // fila sin barra (el sin-fecha) reserva el MISMO
      // alto que la barra ocupa en sus vecinas — un solo
      // alto de fila por pestaña.
      if (widget.reservarBarra) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [filaPrincipal, const SizedBox(height: 10)],
        );
      }
      return filaPrincipal;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        filaPrincipal,
        // 1.36 (136-234): la barra queda ROTULADA para
        // accesibilidad y lectura asistida («Antigüedad
        // del atraso: N días; la barra se llena a los 60»)
        // y su umbral de color es el de la pestaña +30d.
        Semantics(
          label: 'Antigüedad del atraso: $atraso días; '
              'la barra se llena a los 60 días',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(84, 0, 16, 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadio.sm),
              child: SizedBox(
                height: 4,
                child: Row(
                  children: [
                    Expanded(
                      flex: (fraccionBarraAtraso(atraso) * 1000).round(),
                      child: Container(
                        color: barraAtrasoEsRoja(atraso)
                            ? AppColores.error
                            : AppColores.alerta,
                      ),
                    ),
                    Expanded(
                      flex: 1000 -
                          (fraccionBarraAtraso(atraso) * 1000).round(),
                      child: Container(color: AppColores.borde(context)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 1.25 T46: fracción de la barra de antigüedad — crece
/// lineal con los días de atraso y se llena a los 60 días
/// (más allá, todos se leen «muy atrasado» por igual).
double fraccionBarraAtraso(int dias) =>
    dias <= 0 ? 0.0 : (dias / 60).clamp(0.0, 1.0);

/// 1.25 T47: el chip único de estado de la fila — estado
/// (para el color/icono de BadgeEstado) y texto completo
/// con la fecha exacta. Sin fecha de vencimiento: estado
/// sinPagos (gris), nunca «AL DÍA».
/// 1.39 (GC-03): la fecha del chip va CORTA (dd/mm, sin
/// año — [fmtFechaCorta]) y viaja APARTE, en [fecha]: el
/// badge la pinta como segmento FIJO que nunca se
/// recorta. Con el año, la píldora recortaba la fecha
/// con elipsis de forma sistemática a 360 dp en las
/// filas con botón de cobro (Directorio, Agregar pago);
/// y ni sin año cabía el texto entero del vencido en la
/// columna que dejan avatar y acciones (medido: 158 dp
/// naturales contra 96). Lo que cede ahora es el verbo
/// de la frase («Hace 14 días… 08/11»): el dato de
/// urgencia y la fecha se leen siempre completos. El
/// año completo vive en la ficha.
/// 1.36 (136-233): el texto va DATO-PRIMERO — el dato de
/// urgencia («hace N días» / «en N días») abre el chip y
/// la fecha va detrás: a 1 línea con ellipsis, lo que se
/// corta es la cola (la fecha), nunca el dato de trabajo.
/// 1.36 (136-248): [umbralPorVencer] es la ventana que
/// pinta el estado porVencer.
/// 1.48 (F2A-02): UNA ventana de «por vencer» para toda la
/// app: 7 días. Ninguna superficie define la suya (014-10).
/// 20×20 (S02-122): la constante vive en tiempo.dart
/// (`kVentanaPorVencerDias`) y Listas la usa como todas —
/// su excepción de 3 días quedó sin efecto por la decisión
/// recogida del formulario de Jc del 2026-12-16.

/// Teléfono local agrupado 4+4 (A10-16·d): el formato que
/// enseñan el menú rápido y la hoja de avisos en cadena.
String telefonoAgrupado4(String tel) => tel.length == 8
    ? '${tel.substring(0, 4)} ${tel.substring(4)}'
    : tel;

({EstadoMembresia estado, String texto, String? fecha}) chipEstadoFila({
  required int? dias,
  required String? pagadoHasta,
  bool enPausa = false,
  int umbralPorVencer = kVentanaPorVencerDias,
}) {
  // Yunque de cambios 1.31 (M1): en pausa aprobada en curso
  // el chip dice la pausa, no el vencimiento que no corre.
  if (enPausa) {
    return (
      estado: EstadoMembresia.congelado,
      texto: 'EN CONGELACIÓN · no vence mientras dura',
      fecha: null
    );
  }
  if (dias == null) {
    return (
      estado: EstadoMembresia.sinPagos,
      texto: 'SIN PAGOS · sin fecha',
      fecha: null
    );
  }
  final fecha = fmtFechaCorta(pagadoHasta);
  if (dias < 0) {
    final n = -dias;
    return (
      estado: EstadoMembresia.vencido,
      texto: 'Hace $n ${n == 1 ? 'día' : 'días'} · venció',
      fecha: fecha
    );
  }
  if (dias == 0) {
    return (
      estado: EstadoMembresia.porVencer,
      texto: 'Vence hoy ·',
      fecha: fecha
    );
  }
  if (dias <= umbralPorVencer) {
    return (
      estado: EstadoMembresia.porVencer,
      texto: 'En $dias ${dias == 1 ? 'día' : 'días'} · vence',
      fecha: fecha
    );
  }
  return (
    estado: EstadoMembresia.alDia,
    texto: 'Al día · vence',
    fecha: fecha
  );
}

/// 1.36 (136-234): la barra de antigüedad se pinta roja
/// SOLO desde 31 días, el umbral de la pestaña «Atrasados
/// +30d» (antes pintaba roja a los 30, que aún vive en
/// «-30d»). Función pura para test.
bool barraAtrasoEsRoja(int dias) => dias >= 31;

/// 1.25 T52: la «próxima acción» probable de una fila de
/// Buscar según su estado. Vencido o sin fecha → cobrar;
/// por vencer (≤7 días, hoy incluido) con teléfono →
/// avisar; al día → ninguna (el toque ya abre la ficha).
/// Casa, protegidos y el modo selección nunca llevan
/// acción.
String? accionPrincipalBuscar({
  required int? dias,
  required bool esCasa,
  required bool protegido,
  required bool seleccion,
  required bool tieneTelefonoWa,
  bool enPausa = false,
}) {
  if (protegido || seleccion || esCasa) return null;
  // Yunque 2.34 (D-4): en pausa no hay acción fantasma — la
  // fila ya pinta «EN PAUSA» y el envío/cobro se frenaba
  // dentro, dejando un botón muerto («Avisar»/«Cobrar» que
  // no hacía nada). Simétrico a C5-1 (el botón de WhatsApp
  // de esta misma fila ya excluía la pausa).
  if (enPausa) return null;
  if (dias == null || dias < 0) return 'cobrar';
  if (dias <= kVentanaPorVencerDias) {
    return tieneTelefonoWa ? 'avisar' : null;
  }
  return null;
}

/// 1.29 (Oleada 3, FB-02 · D-B1-01): los conteos de la
/// cabecera de Buscar, como función PURA sobre la BASE de la
/// búsqueda (el resultado tras la fusión de notas y ANTES de
/// los filtros de estado, edad y sin-foto). Antes se contaba
/// sobre la lista YA filtrada: con el chip «Vencidos» puesto,
/// la cabecera enseñaba como total el propio subconjunto
/// filtrado y los demás chips salían a cero o al resto
/// filtrado — los conteos se movían al tocar un chip, cuando
/// su promesa («sobre la búsqueda, antes del filtro») es que
/// sean estables. Reglas vivas que se conservan: el protegido
/// no alimenta ningún contador (su estado no se revela); la
/// Cuenta a la Casa cuenta como al día y también alimenta
/// «sin foto»; sin fecha = vencido.

/// Yunque 3 (K5-8): «sin foto» para Buscar = `foto_storage`
/// vacío Y `foto_local` vacío. El criterio v1.1 (solo
/// foto_storage) dejaba fuera la señal simétrica: la foto
/// tomada EN este teléfono aún no subida vive en foto_local,
/// y ese cliente entraba en el filtro y en el contador «Sin
/// foto» mientras su propia fila — que resuelve primero la
/// local, como la ficha (FB-04) — mostraba su foto. Lo usan
/// el filtro `sinfoto` y el contador de [conteosDeBuscar]
/// para que ambos juzguen igual.
bool clienteSinFotoBuscar(Map<String, dynamic> c) {
  final ref = textoSeguroBuscar(c['foto_storage']);
  final local = textoSeguroBuscar(c['foto_local']);
  return (ref == null || ref.isEmpty) &&
      (local == null || local.isEmpty);
}

/// 1.43 (pedido de Jc, 2026-12-03): «sin móvil» para
/// Buscar = NI `telefono` NI `movil` con dígitos válidos
/// (la regla de la casa, [validarTelefono]: 8 dígitos
/// empezando por 5/6). El caso que lo destapó: la ficha
/// de Freddy Soler Pacheco, sin ninguno de los dos — sin
/// este filtro no había forma de aislar los registros a
/// los que no se les puede escribir. Que UN campo venga
/// vacío no basta: el otro puede ser el válido. Lo usan
/// el filtro `sinmovil` y el contador de [conteosDeBuscar]
/// para que ambos juzguen igual, como el de sin foto.
bool clienteSinMovilBuscar(Map<String, dynamic> c) {
  // Yunque 1.43 (C-01): «sin móvil» = sin teléfono
  // EFECTIVO según la ÚNICA regla de la app
  // ([telefonoEfectivoWa]): un número guardado con el
  // prefijo 53 (10 dígitos, p. ej. en filas migradas)
  // SÍ es alcanzable por WhatsApp y no debe caer en
  // esta lista, que existe para aislar a los que no se
  // les puede escribir. `validarTelefono` solo acepta
  // los 8 dígitos locales y lo juzgaba mal.
  return telefonoEfectivoWa(c).isEmpty;
}

/// 1.43 (pedido de Jc, 2026-12-03): «sin carnet» para
/// Buscar = carnet vacío o nulo. Lo usan el filtro
/// `sincarnet` y el contador de [conteosDeBuscar].
bool clienteSinCarnetBuscar(Map<String, dynamic> c) {
  return '${c['carnet'] ?? ''}'.trim().isEmpty;
}

Map<String, int> conteosDeBuscar(List<Map<String, dynamic>> base,
    {Set<int> congelados = const {}}) {
  final conteos = <String, int>{
    // Yunque Exhaustivo 1.35 (C-7, solo comentario): «todos» es
    // el tamaño de la lista TAL CUAL se pinta, protegidos
    // incluidos — en «Todos» el protegido SÍ aparece como fila
    // protegida (foto y nombre). Los contadores de ESTADO de
    // abajo son los que excluyen protegidos, porque su estado
    // de pago no es visible para el rol; por eso la suma de los
    // chips de estado puede ser menor que «todos» para un
    // entrenador, y es correcto: no falta ningún cliente
    // visible, faltan los estados que no puede ver.
    'todos': base.length,
    'aldia': 0,
    'porvencer': 0,
    'vencidos': 0,
    'sinfoto': 0,
    'sinmovil': 0,
    'sincarnet': 0,
  };
  for (final c in base) {
    // Cliente protegido (2026-10-26, Protegido 2 H2): su estado
    // de pago no alimenta los contadores DE ESTADO (revelaría si
    // pagó); sí cuenta en «todos», como la fila protegida que la
    // lista enseña (ver la nota de C-7 sobre 'todos').
    if (!esVistaProtegida(c)) {
      // FIN-28 de Argón (1.20): una Cuenta a la Casa nunca
      // vence — cuenta como al día (como clientesAlDia()).
      // Sin continue: el conteo de «sin foto» de abajo también
      // debe alimentarse de las cuentas Casa.
      if (esCuentaCasa(c)) {
        conteos['aldia'] = conteos['aldia']! + 1;
      } else {
        final dias = diasRestantes(textoSeguroBuscar(c['pagado_hasta']));
        // Yunque de cambios 1.31 (M1): en pausa aprobada en
        // curso no cuenta como vencido (sigue en «todos» y en
        // «sin foto» si le toca): el directorio no lo clasifica
        // como moroso, igual que Listas.
        final enPausa =
            congelados.contains(idSeguroBuscar(c['id']));
        if (dias != null && dias > kVentanaPorVencerDias) {
          conteos['aldia'] = conteos['aldia']! + 1;
        } else if (dias != null &&
            dias >= 0 &&
            dias <= kVentanaPorVencerDias &&
            !enPausa) {
          // Yunque 1.34 (C5-1): el contador de «por vencer»
          // tampoco suma pausas en curso (como el de vencidos).
          conteos['porvencer'] = conteos['porvencer']! + 1;
        } else if ((dias == null || dias < 0) && !enPausa) {
          conteos['vencidos'] = conteos['vencidos']! + 1;
        }
      }
    }
    // Ronda 17 M7-H2: el contador sinfoto tampoco se alimenta
    // con protegidos (igual que aldia/porvencer/vencidos).
    // Yunque 3 (K5-8): el predicado compartido con el filtro.
    if (clienteSinFotoBuscar(c) && !esVistaProtegida(c)) {
      conteos['sinfoto'] = conteos['sinfoto']! + 1;
    }
    // 1.43: la familia «ficha incompleta» entera sigue la
    // misma regla que sinfoto — el protegido tampoco
    // alimenta «sin móvil» ni «sin carnet» (su teléfono y
    // su carnet son datos protegidos: el contador no debe
    // revelar que le faltan). Predicados compartidos con
    // sus filtros, para que ambos juzguen igual.
    if (clienteSinMovilBuscar(c) && !esVistaProtegida(c)) {
      conteos['sinmovil'] = conteos['sinmovil']! + 1;
    }
    if (clienteSinCarnetBuscar(c) && !esVistaProtegida(c)) {
      conteos['sincarnet'] = conteos['sincarnet']! + 1;
    }
  }
  return conteos;
}
