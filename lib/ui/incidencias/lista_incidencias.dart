import 'package:flutter/material.dart';
import 'dart:async';
import '../../localdb.dart';
import '../../modelos/incidencia.dart';
import '../../sync.dart';
import '../app_bar.dart';
import '../diseno.dart';
import '../componentes.dart';
import '../hoja_accion.dart';
import '../skeleton.dart';
import 'widgets/tarjeta_incidencia.dart';
import 'detalle_incidencia.dart';
import 'tipos_incidencia.dart';
import 'editar_incidencia.dart';
import '../../auth.dart';
import '../../app_log.dart';
import '../../errores_sync.dart';
import '../../secuencia_recarga.dart';

/// Lista de incidencias con filtros, buscador y SLA visual.
/// v1.3.0
class ListaIncidenciasScreen extends StatefulWidget {
  const ListaIncidenciasScreen({super.key});

  @override
  State<ListaIncidenciasScreen> createState() => _ListaIncidenciasScreenState();
}

class _ListaIncidenciasScreenState extends State<ListaIncidenciasScreen> {
  List<Incidencia> _todas = [];
  List<TipoIncidencia> _tipos = [];
  bool _cargando = true;
  // Auditoría Definitiva (B-15): error de carga VISIBLE — la
  // lista tenía el envoltorio R2-X1 (bitácora) pero un fallo
  // de lectura se pintaba como «Sin incidencias».
  String? _errorCarga;

  // Filtros
  String _busqueda = '';
  String? _filtroEstado; // null = todas
  String? _filtroTipoId;
  String? _filtroPrioridad;
  bool _soloMias = false;

  // v1.3.2: selección múltiple para acciones en lote.
  final Set<String> _seleccionadas = {};
  bool get _modoSeleccion => _seleccionadas.isNotEmpty;

  /// A10-31·n (SOL): un lote en curso — la barra queda
  /// deshabilitada y una segunda _accionLote no entra
  /// hasta que la aplicación y la recarga del anterior
  /// terminen (el finally es quien libera, al final).
  bool _aplicandoLote = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // A10-25·n (1.50): token de secuencia de esta pantalla.
  final TokenRecarga _tokenCarga = TokenRecarga();

  Future<void> _cargar() async {
    final token = _tokenCarga.siguiente();
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una consulta local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos(token);
      // A10-25·n: el desenlace de una pasada obsoleta no se
      // pinta (ni limpia ni pone el error).
      if (!_tokenCarga.esVigente(token)) return;
      if (mounted && _errorCarga != null) {
        setState(() => _errorCarga = null);
      }
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // B-15: y además se VE, con Reintentar — no como lista
      // vacía.
      if (mounted && _tokenCarga.esVigente(token)) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
    } finally {
      if (mounted && _cargando && _tokenCarga.esVigente(token)) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int token) async {
    final db = LocalDb.instance;
    final d = await db.db;

    // Tipos activos
    final tiposRows = await d.query('incidencias_tipos',
        where: 'activo = 1', orderBy: 'orden');
    // Argón: resetear filtro si el tipo fue desactivado.
    if (_filtroTipoId != null &&
        !tiposRows.any((r) => '${r['id']}' == _filtroTipoId)) {
      _filtroTipoId = null;
    }
    // Incidencias (local + mirror combinados, local tiene prioridad)
    // Sol #8: sin UNION ALL (esquemas difieren entre tablas).
    // Se consultan por separado y se mezclan en Dart.
    final localRows = await d.query('incidencias_local');
    final localIds = localRows.map((r) => '${r['id']}').toSet();
    final List<Map<String, dynamic>> mirrorRows;
    if (localIds.isEmpty) {
      mirrorRows = await d.query('incidencias_mirror');
    } else {
      final ph = List.filled(localIds.length, '?').join(',');
      mirrorRows = await d.query(
        'incidencias_mirror',
        where: 'id NOT IN ($ph)',
        whereArgs: localIds.toList(),
      );
    }
    final incRows = [...localRows, ...mirrorRows];
    // Orden: estado > prioridad > fecha (desc).
    int ordenEstado(String? e) {
      switch (e) {
        case 'pendiente':
          return 0;
        case 'en_proceso':
          return 1;
        case 'bloqueada':
          return 2;
        default:
          return 3;
      }
    }

    int ordenPrioridad(String? p) {
      switch (p) {
        case 'alta':
          return 0;
        case 'media':
          return 1;
        default:
          return 2;
      }
    }

    incRows.sort((a, b) {
      final c1 = ordenEstado('${a['estado']}')
          .compareTo(ordenEstado('${b['estado']}'));
      if (c1 != 0) return c1;
      final c2 = ordenPrioridad('${a['prioridad']}')
          .compareTo(ordenPrioridad('${b['prioridad']}'));
      if (c2 != 0) return c2;
      return (b['creada_en'] as String? ?? '')
          .compareTo(a['creada_en'] as String? ?? '');
    });

    // A10-25·n: solo la última recarga vuelca su lista.
    if (mounted && _tokenCarga.esVigente(token)) {
      setState(() {
        _tipos = tiposRows.map((m) => TipoIncidencia.fromMap(m)).toList();
        _tiposMapCache = null;
        _todas = incRows.map((m) => Incidencia.fromMap(m)).toList();
        _cargando = false;
      });
    }
  }

  List<Incidencia> get _filtradas {
    // v1.3.3: "Solo mías" compara contra el formato compuesto
    // 'entrenador:<username>:<Nombre>' (no contra el UUID).
    final usernameActual = AuthService().username;
    return _todas.where((inc) {
      if (_soloMias &&
          !(inc.asignadoA?.startsWith('entrenador:$usernameActual:') ??
              false)) {
        return false;
      }
      if (_filtroEstado != null && inc.estado != _filtroEstado) return false;
      if (_filtroTipoId != null && inc.tipoId != _filtroTipoId) return false;
      if (_filtroPrioridad != null && inc.prioridad != _filtroPrioridad) {
        return false;
      }
      if (_busqueda.isNotEmpty) {
        final q = _busqueda.toLowerCase();
        if (!inc.descripcion.toLowerCase().contains(q) &&
            !(inc.detalle?.toLowerCase().contains(q) ?? false) &&
            !(inc.ubicacion?.toLowerCase().contains(q) ?? false)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  /// A10-07·n: el mapa de tipos se construye una vez por
  /// carga (antes el getter lo rearmaba en cada fila).
  Map<String, TipoIncidencia>? _tiposMapCache;
  Map<String, TipoIncidencia> get _tiposMap =>
      _tiposMapCache ??= {for (final t in _tipos) t.id: t};

  @override
  Widget build(BuildContext context) {
    final filtradas = _filtradas;
    // 1.30 D5 (UI130-19): el vacío distingue «no hay nada»
    // de «nada coincide con la búsqueda o los filtros».
    final hayFiltros = _busqueda.isNotEmpty ||
        _filtroEstado != null ||
        _filtroTipoId != null ||
        _filtroPrioridad != null ||
        _soloMias;
    // Los conteos por estado viven ahora en la hoja del
    // filtro de estado (ADJ-SISG-03), no en la pantalla.

    // v1.3.2 (Argón): el gesto Atrás limpia la selección en vez de
    // cerrar la pantalla cuando el modo selección está activo.
    return PopScope(
      canPop: !_modoSeleccion,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _modoSeleccion) {
          setState(() => _seleccionadas.clear());
        }
      },
      child: Scaffold(
        appBar: appBarIron(
          _modoSeleccion
              ? '${_seleccionadas.length} seleccionadas'
              : 'Incidencias',
          acciones: [
            if (AuthService().isOwner)
              IconButton(
                icon: const Icon(Icons.category_rounded),
                tooltip: 'Tipos',
                onPressed: () async {
                  await Navigator.push(
                    context,
                    RutaIron(
                      builder: (_) => const TiposIncidenciaScreen(),
                    ),
                  );
                  _cargar();
                },
              ),
            IconButton(
              icon: const Icon(IconosCasa.filtros),
              tooltip: 'Filtros',
              onPressed: _mostrarFiltros,
            ),
          ],
        ),
        body: Column(
          children: [
            // Buscador — 1.30 D5 (UI130-19): el campo crudo
            // adopta el CampoTexto del kit (D3), como el resto
            // de buscadores de la casa.
            Padding(
              padding: const EdgeInsets.all(AppEspacio.md),
              child: CampoTexto(
                hint: 'Buscar incidencia...',
                icono: Icons.search_rounded,
                onChanged: (v) => setState(() => _busqueda = v),
              ),
            ),
            // 1.40 (ADJ-SISG-03): fuera la fila permanente
            // de chips de estado — el filtro vive tras dos
            // botones con su estado resumido («Estado: …» y
            // «Filtros · N activos»), cada uno con su
            // HojaAccion. Lo ocasional va plegado.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppEspacio.md),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.filter_list_rounded, size: 18),
                      label: Text('Estado: ${_etiquetaFiltroEstado()}'),
                      onPressed: _mostrarFiltroEstado,
                    ),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(IconosCasa.filtros, size: 18),
                      label: Text(_etiquetaFiltros()),
                      onPressed: _mostrarFiltros,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // Lista — 1.30 D5 (UI130-19): cargando con el
            // esqueleto de filas de la casa y vacío con
            // EstadoVacio (antes, spinner y texto pelados).
            Expanded(
              child: _cargando
                  ? const SingleChildScrollView(
                      padding: EdgeInsets.all(AppEspacio.md),
                      child: SkeletonLista(items: 4),
                    )
                  : _errorCarga != null
                      ? EstadoError(
                          titulo: 'No se pudieron cargar las incidencias',
                          detalle: _errorCarga,
                          onReintentar: _cargar,
                        )
                      : filtradas.isEmpty
                          ? EstadoVacio(
                              icono: Icons.report_off_rounded,
                              titulo: 'Sin incidencias',
                              subtitulo: hayFiltros
                                  ? 'Ninguna incidencia coincide con la '
                                      'búsqueda o los filtros.'
                                  : 'No hay incidencias registradas.',
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 96),
                              itemCount: filtradas.length,
                              itemBuilder: (ctx, i) {
                                final inc = filtradas[i];
                                final tipo = _tiposMap[inc.tipoId];
                                final sel = _seleccionadas.contains(inc.id);
                                return TarjetaIncidencia(
                                  incidencia: inc,
                                  tipo: tipo,
                                  seleccionada: sel,
                                  onTap: () {
                                    if (_modoSeleccion) {
                                      setState(() {
                                        sel
                                            ? _seleccionadas.remove(inc.id)
                                            : _seleccionadas.add(inc.id);
                                      });
                                    } else {
                                      _irDetalle(inc);
                                    }
                                  },
                                  onLongPress: () {
                                    setState(() => _seleccionadas.add(inc.id));
                                  },
                                );
                              },
                            ),
            ),
          ],
        ),
        // v1.3.2: barra de acciones en lote (solo en modo selección).
        // v1.3.2 (Argón #22): SingleChildScrollView horizontal para que no
        // haya overflow en pantallas angostas.
        bottomNavigationBar: _modoSeleccion
            ? BottomAppBar(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Limpiar selección',
                        onPressed: () => setState(() => _seleccionadas.clear()),
                      ),
                      TextButton(
                        onPressed: _aplicandoLote
                            ? null
                            : () => _accionLote('en_proceso'),
                        child: const Text('En proceso'),
                      ),
                      TextButton(
                        onPressed: _aplicandoLote
                            ? null
                            : () => _accionLote('bloqueada'),
                        child: const Text('Bloquear'),
                      ),
                      // v1.3.2 (Argón #13): resolver en lote solo el dueño.
                      if (AuthService().isOwner)
                        TextButton(
                          onPressed: _aplicandoLote
                              ? null
                              : () => _accionLote('resuelta'),
                          child: const Text('Resolver'),
                        ),
                    ],
                  ),
                ),
              )
            : null,
        floatingActionButton: _modoSeleccion
            ? null
            : FloatingActionButton.extended(
                onPressed: _crearNueva,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Nueva'),
              ),
      ),
    );
  }

  /// 1.40 (ADJ-SISG-03): la etiqueta resumida del botón
  /// de estado («Estado: Pendientes»).
  String _etiquetaFiltroEstado() {
    switch (_filtroEstado) {
      case 'pendiente':
        return 'Pendientes';
      case 'en_proceso':
        return 'En proceso';
      case 'bloqueada':
        return 'Bloqueadas';
      case 'resuelta':
        return 'Resueltas';
      default:
        return 'Todas';
    }
  }

  /// 1.40 (ADJ-SISG-03): filtros secundarios activos
  /// (tipo, prioridad, solo mías) para el resumen del
  /// botón «Filtros · N activos».
  int get _filtrosActivos =>
      (_filtroTipoId != null ? 1 : 0) +
      (_filtroPrioridad != null ? 1 : 0) +
      (_soloMias ? 1 : 0);

  String _etiquetaFiltros() {
    final n = _filtrosActivos;
    if (n == 0) return 'Filtros';
    return 'Filtros · $n activo${n == 1 ? '' : 's'}';
  }

  /// 1.40 (ADJ-SISG-03): la hoja del filtro de estado —
  /// una opción por fila con su conteo; tocar aplica y
  /// cierra (sin «Aplicar»: la elección ES la aplicación).
  void _mostrarFiltroEstado() {
    final conteos = <String?, int>{
      null: _todas.length,
      'pendiente': _todas.where((i) => i.estado == 'pendiente').length,
      'en_proceso': _todas.where((i) => i.estado == 'en_proceso').length,
      'bloqueada': _todas.where((i) => i.estado == 'bloqueada').length,
      'resuelta': _todas.where((i) => i.estado == 'resuelta').length,
    };
    const etiquetas = <String?, String>{
      null: 'Todas',
      'pendiente': 'Pendientes',
      'en_proceso': 'En proceso',
      'bloqueada': 'Bloqueadas',
      'resuelta': 'Resueltas',
    };
    // Por showHojaIron, la vía de la casa (el censo
    // 136-276 prohíbe hojas modales crudas nuevas).
    showHojaIron<void>(
      context,
      titulo: 'Estado',
      icono: Icons.filter_list_rounded,
      cuerpo: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in etiquetas.entries)
            Builder(builder: (ctxHoja) {
              return ListTile(
                leading: Icon(
                  _filtroEstado == e.key
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: _filtroEstado == e.key ? AppColores.naranja : null,
                ),
                title: Text(e.value),
                trailing:
                    Text('${conteos[e.key] ?? 0}', style: AppTexto.secundario),
                onTap: () {
                  setState(() => _filtroEstado = e.key);
                  Navigator.pop(ctxHoja);
                },
              );
            }),
        ],
      ),
    );
  }

  Future<void> _mostrarFiltros() async {
    // Argón A4: filtros por tipo, prioridad y "solo mías".
    // 1.30 (D3, UI130-15): la hoja pasa a la superficie
    // única HojaAccion; controles y estado no cambian.
    // 1.40 (ADJ-SISG-03): sin botón «Aplicar» — los
    // cambios ya viven en el estado al tocarlos; al
    // cerrar la hoja, la lista se refiltra.
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setB) => HojaAccion(
          titulo: 'Filtros',
          icono: IconosCasa.filtros,
          cuerpo: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Tipo:'),
              SelectorIron<String?>(
                valor: _filtroTipoId,
                pista: 'Todos los tipos',
                tituloPanel: 'Tipo',
                opciones: [
                  const OpcionSelector<String?>(null, 'Todos'),
                  ..._tipos.map((t) => OpcionSelector<String?>(
                        t.id,
                        t.nombre,
                        icono: t.iconoData,
                        colorIcono: t.colorData,
                      )),
                ],
                alCambiar: (v) => setB(() => _filtroTipoId = v),
              ),
              const SizedBox(height: 8),
              const Text('Prioridad:'),
              SelectorIron<String?>(
                valor: _filtroPrioridad,
                pista: 'Todas las prioridades',
                tituloPanel: 'Prioridad',
                opciones: const [
                  OpcionSelector<String?>(null, 'Todas'),
                  OpcionSelector<String?>('alta', 'Alta'),
                  OpcionSelector<String?>('media', 'Media'),
                  OpcionSelector<String?>('baja', 'Baja'),
                ],
                alCambiar: (v) => setB(() => _filtroPrioridad = v),
              ),
              SwitchListTile(
                title: const Text('Solo mías'),
                value: _soloMias,
                onChanged: (v) => setB(() => _soloMias = v),
              ),
            ],
          ),
          pie: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    setState(() {
                      _filtroTipoId = null;
                      _filtroPrioridad = null;
                      _soloMias = false;
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('Limpiar filtros'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Listo'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Al cerrar (Listo, asa o gesto), la lista se
    // refiltra con lo elegido en la hoja.
    if (mounted) setState(() {});
  }

  void _irDetalle(Incidencia inc) {
    Navigator.push(
      context,
      RutaIron(
        builder: (_) => DetalleIncidenciaScreen(incidenciaId: inc.id),
      ),
    ).then((_) => _cargar());
  }

  void _crearNueva() {
    Navigator.push(
      context,
      RutaIron(
        builder: (_) => const EditarIncidenciaScreen(),
      ),
    ).then((_) => _cargar());
  }

  /// v1.3.2: pide la nota de resolución única para un lote a "resuelta".
  /// Valida que no esté vacía (corrección Argón). Usa variable local con
  /// onChanged en vez de TextEditingController: el dispose en el finally
  /// disparaba "used after being disposed" durante la animación de salida.
  Future<String?> _pedirNotaLote() {
    var nota = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nota de resolución'),
        content: TextField(
          maxLines: 3,
          autofocus: true,
          onChanged: (v) => nota = v,
          decoration: const InputDecoration(
            hintText: 'Se aplicará a todas las incidencias del lote',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final t = nota.trim();
              if (t.isEmpty) return;
              Navigator.pop(ctx, t);
            },
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
  }

  /// v1.3.2: aplica un cambio de estado a las incidencias seleccionadas.
  /// El lote se aplica en local al instante (offline-first); el worker
  /// sincroniza en segundo plano.
  Future<void> _accionLote(String destino) async {
    // A10-31·n: sin reentrada mientras un lote se aplica.
    if (_aplicandoLote) return;
    final ids = _seleccionadas.toList();
    if (ids.isEmpty) return;
    // P-GES-16 (1.48, B10-P7): el lote se PARTE por
    // elegibilidad ANTES de confirmar — cada seleccionada
    // se juzga con la política del detalle; las inelegibles
    // se nombran con su motivo y NO entran al cambio.
    final porId = {for (final i in _todas) i.id: i};
    final particion = partirLoteIncidencias(
      [
        for (final id in ids)
          if (porId[id] != null) porId[id]!
      ],
      destino,
      esDueno: AuthService().isOwner,
    );
    if (particion.elegibles.isEmpty) {
      final primera = particion.inelegibles.first;
      mostrarSnack(
          context,
          'Ninguna puede pasar a "$destino": '
          '«${primera.inc.descripcion}» — ${primera.motivo}',
          significado: SignificadoChip.error);
      return;
    }
    final idsAplicar = [for (final i in particion.elegibles) i.id];
    // Auditoría Definitiva (B-16): la misma política por rol
    // del detalle (puedeTransicionarAConRol) guarda también la
    // ACCIÓN, no solo el botón: resolver en lote es solo del
    // dueño (Argón #13). Si el botón no se pintó pero la acción
    // se invocara por otra vía, aquí se detiene.
    if (destino == 'resuelta' && !AuthService().isOwner) {
      mostrarSnack(context, 'Solo el dueño puede resolver',
          significado: SignificadoChip.error);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cambiar ${idsAplicar.length} a "$destino"?'),
        content: Text('Se aplicará en este teléfono al instante y se '
            'sincronizará cuando haya conexión.'
            '${particion.inelegibles.isEmpty ? '' : '\n\n'
                '${particion.inelegibles.length} no entran en el lote:\n'
                '${particion.inelegibles.map((x) => '· «${x.inc.descripcion}» — ${x.motivo}').join('\n')}'}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Aplicar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    String? nota;
    if (destino == 'resuelta') {
      nota = await _pedirNotaLote();
      if (nota == null || !mounted) return;
    }

    // A10-31·n (SOL): desde aquí el lote está EN CURSO —
    // la marca se pone antes de aplicar y SOLO la suelta
    // el finally, cuando la aplicación, la recarga y el
    // resultado ya terminaron: ni la barra ni una segunda
    // invocación pueden reentrar ni duplicar el lote.
    if (mounted) setState(() => _aplicandoLote = true);
    try {
    // Yunque de App 1.31 (familia B-15, rama escritura): si
    // el lote falla, se DICE (bitácora + snack) y la
    // selección queda puesta para reintentar.
    final int cambiadas;
    try {
      cambiadas = await LocalDb.instance.cambiarEstadoIncidenciasLote(
        ids: idsAplicar,
        nuevoEstado: destino,
        notaResolucion: nota,
        autor: autorIncidenciaActual(
          displayName: AuthService().displayName,
          telegramId: AuthService().telegramId,
        ),
        userId: AuthService().userId,
        telegramId: AuthService().telegramId,
        // Yunque de App 1.31: rol del actor para la compuerta
        // de rol del lote (resolver/reabrir solo dueño).
        esDueno: AuthService().isOwner,
      );
    } catch (e) {
      AppLog.error('incidencias', 'lote_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo aplicar el cambio en lote: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      return;
    }
    // v1.3.2: un solo disparo de sync al terminar el lote.
    unawaited(SyncEngine.instance.push());
    if (!mounted) return;
    // P-GES-16 (B10-P7): resultado POR ID — tras recargar,
    // las elegibles que NO quedaron en el destino y todas
    // las inelegibles CONSERVAN su selección (antes el lote
    // limpiaba la selección entera y el fallo parcial se
    // perdía de vista).
    await _cargar();
    if (!mounted) return;
    final estadoPorId = {for (final i in _todas) i.id: i.estado};
    final noAplicadas = [
      for (final id in idsAplicar)
        if (estadoPorId[id] != destino) id,
    ];
    setState(() {
      _seleccionadas
        ..clear()
        ..addAll(noAplicadas)
        ..addAll([for (final x in particion.inelegibles) x.inc.id]);
    });
    mostrarSnack(
        context,
        '$cambiadas de ${idsAplicar.length} pasaron a "$destino"'
        '${noAplicadas.isEmpty ? '' : '; ${noAplicadas.length} no se aplicaron y siguen seleccionadas'}'
        '${particion.inelegibles.isEmpty ? '' : '; ${particion.inelegibles.length} no eran elegibles'}',
        significado: noAplicadas.isEmpty
            ? SignificadoChip.exito
            : SignificadoChip.alerta);
    } finally {
      // A10-31·n: la liberación es lo ÚLTIMO — también en
      // las salidas tempranas (fallo del lote, desmontaje).
      _aplicandoLote = false;
      if (mounted) setState(() {});
    }
  }
}
