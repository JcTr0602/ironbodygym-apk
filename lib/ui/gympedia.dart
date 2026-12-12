// lib/ui/gympedia.dart
// v1.4.4 (v33): GymPedia en Gestión — SOLO DUEÑO.
// Lista los artículos publicados (espejo local) y los borradores
// (100% locales). Publicar/retirar viaja como op por la cola de
// sync; el espejo se actualiza optimista y el pull lo confirma.
import 'package:flutter/material.dart';

import '../auth.dart';
import '../config.dart';
import '../gympedia_validacion.dart';
import '../localdb.dart';
import '../sync.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'diseno.dart';
import 'gympedia_editor.dart';
import '../app_log.dart';
import '../errores_sync.dart';

/// GY3 (estéticas 1.19): texto del sello de respaldo de un
/// artículo GymPedia (puro; mismo vocabulario que el editor).
String textoSelloGympedia(String sello) {
  switch (sello) {
    case 'verde':
      return 'Respaldo sólido';
    case 'amarillo':
      return 'Con matices';
    case 'gris':
      return 'Sin respaldo';
    default:
      return sello;
  }
}

/// 1.30 D1 (portadas GymPedia, asignación ALTA-02): la
/// portada de cada categoría, recortada de la lámina
/// `portadas_gympedia.jpg` de la serie ilustrada. La
/// taxonomía VIVA manda (`GympediaValidacion.categorias`):
/// las cinco con correspondencia temática directa llevan
/// su recorte; `empieza-aqui` y `mitos` quedan sin portada
/// (la lámina se diseñó con otra taxonomía — su sexto
/// recorte, «Cardio/movilidad», no tiene categoría viva a
/// la que colgar y no se embarca un activo muerto) y su
/// cabecera se pinta como siempre. Pura, testeable.
String? portadaGympediaDe(String categoria) {
  switch (categoria) {
    case 'entrenamiento':
      return 'assets/gympedia_entrenamiento.jpg';
    case 'nutricion':
      return 'assets/gympedia_nutricion.jpg';
    case 'suplementos':
      return 'assets/gympedia_suplementos.jpg';
    case 'descanso':
      return 'assets/gympedia_descanso.jpg';
    case 'tecnica':
      return 'assets/gympedia_tecnica.jpg';
    default:
      return null;
  }
}

/// Cabecera de una categoría de GymPedia (1.30 D1): con
/// portada, banda de imagen con el nombre encima; sin
/// portada (o si el activo fallara al cargar), el título
/// plano de siempre con el color de texto de la marca
/// (UI130-03: `textoNaranja`, no la marca a pelo).
/// [rutaPortada] es la costura para tests: fuerza una
/// ruta (p. ej. inexistente) en vez de resolverla por
/// categoría.
class CabeceraCategoriaGympedia extends StatelessWidget {
  final String categoria;
  final String? rutaPortada;

  const CabeceraCategoriaGympedia({
    super.key,
    required this.categoria,
    this.rutaPortada,
  });

  @override
  Widget build(BuildContext context) {
    final nombre =
        GympediaValidacion.nombreCategoria[categoria] ?? categoria;
    final portada = rutaPortada ?? portadaGympediaDe(categoria);
    if (portada == null) {
      return Text(
        nombre,
        style: AppTexto.etiqueta.copyWith(
            fontWeight: FontWeight.bold,
            color: AppColores.textoNaranja(context)),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadio.lg),
      child: SizedBox(
        height: 64,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              portada,
              fit: BoxFit.cover,
              // Sin activo (caída): banda carbón lisa, el
              // nombre sigue legible encima — nunca un
              // icono de imagen rota.
              errorBuilder: (_, __, ___) => const ColoredBox(
                  color: AppColores.carbonProfundo),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Colors.black.withValues(alpha: 0.65),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            Positioned(
              left: AppEspacio.md,
              bottom: AppEspacio.sm,
              child: Text(
                nombre,
                style: AppTexto.etiqueta.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GympediaScreen extends StatefulWidget {
  /// Si es true, se muestra sin Scaffold/AppBar (pestaña dentro de
  /// Biblioteca): el cuerpo trae sus propios botones de acción.
  final bool embebida;

  const GympediaScreen({super.key, this.embebida = false});

  @override
  State<GympediaScreen> createState() => _GympediaScreenState();
}

class _GympediaScreenState extends State<GympediaScreen> {
  final _db = LocalDb.instance;
  List<Map<String, dynamic>> _publicados = [];
  List<Map<String, dynamic>> _borradores = [];
  bool _cargando = true;
  bool _sincronizando = false;
  // 20/25: buscador (título, slug o categoría).
  String _busqueda = '';
  final _busquedaCtrl = TextEditingController();

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  /// A10-05·j: los derivados de la búsqueda se calculan
  /// UNA vez por cambio de datos o de consulta (antes cada
  /// build re-filtraba todo y _publicadoDe buscaba lineal
  /// por borrador). Mismos grupos, orden y estados.
  List<Map<String, dynamic>> _pubVisCache = [];
  List<Map<String, dynamic>> _borVisCache = [];
  List<Map<String, dynamic>> _otrasCatCache = [];
  Map<String, Map<String, dynamic>> _publicadoPorSlug = {};

  void _recalcularDerivados() {
    _pubVisCache = _publicados
        .where((p) => GympediaValidacion.coincideBusqueda(p, _busqueda))
        .toList();
    _borVisCache = _borradores
        .where((b) => GympediaValidacion.coincideBusqueda(b, _busqueda))
        .toList();
    // G-A-58: visibles cuya categoría NO está en la
    // taxonomía conocida (se cuentan pero no caían en
    // ningún bucle de categoría).
    _otrasCatCache = _pubVisCache
        .where((p) =>
            !GympediaValidacion.categorias.contains('${p['categoria']}'))
        .toList();
    _publicadoPorSlug = {
      for (final p in _publicados) '${p['id']}': p,
    };
  }

  /// Listas filtradas por la búsqueda (vacía = todo).
  List<Map<String, dynamic>> get _publicadosVisibles => _pubVisCache;

  List<Map<String, dynamic>> get _publicadosOtrasCategorias =>
      _otrasCatCache;
  List<Map<String, dynamic>> get _borradoresVisibles => _borVisCache;

  void _limpiarBusqueda() {
    _busquedaCtrl.clear();
    setState(() {
      _busqueda = '';
      _recalcularDerivados();
    });
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// 1.22 GY-04: slugs ya publicados desde este teléfono
  /// cuya op sigue en cola (marca `gympedia_en_cola_<slug>`).
  Set<String> _enCola = {};

  // (1.36 H-B4 136-951)
  bool _falloCarga = false;

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02);
    // cubre además el retorno de no-dueño, que salía SIN
    // bajarla (la hermana guia_lista sí lo hacía).
    // G13-02 (1.39): el resultado entra en setState
    // SIEMPRE (como en guia_lista): «Reintentar» tras un
    // fallo inicial repinta con lo cargado.
    var fallo = false;
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // (1.36 H-B4 136-951) y se VE: error con reintento.
      fallo = true;
    } finally {
      if (mounted) {
        setState(() {
          _falloCarga = fallo;
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cargarDatos() async {
    // Ronda 17 M3-H1 (defensa en profundidad): sin dueño no
    // se cargan publicados ni borradores aunque se invoque directo.
    if (!AuthService().isOwner) return;
    final pub = await _db.gympediaPublicados();
    final bor = await _db.gympediaBorradores();
    final marcas = await _db.metasConPrefijo('gympedia_en_cola_');
    // Panel Pieza 7: autolimpieza de la marca (borrador
    // desaparecido u op ya resuelta → la marca se apaga).
    final enCola = <String>{};
    for (final k in marcas) {
      if (k.isEmpty) continue;
      final slug = k.substring('gympedia_en_cola_'.length);
      final existeBorrador = bor.any((b) => '${b['slug']}' == slug);
      if (existeBorrador && await _db.upsertBibliotecaEnCola(slug)) {
        enCola.add(slug);
      } else {
        await _db.setMeta(k, '');
      }
    }
    if (!mounted) return;
    setState(() {
      _publicados = pub;
      _borradores = bor;
      _enCola = enCola;
      _recalcularDerivados();
      _cargando = false;
    });
  }

  Future<void> _sincronizar() async {
    if (_sincronizando) return;
    setState(() => _sincronizando = true);
    // 1.22 GY-07: scope de biblioteca (push global + pull de
    // gympedia_articulos), simétrico con Guía — antes era un
    // pull COMPLETO por un botón de una sola sección.
    // 1.22 GY-06: snack honesto según si el ciclo corrió.
    var corrio = false;
    Object? fallo;
    try {
      // P-7: con datos frescos manda el catálogo local
      // (regla de Jc); viejos → el alcance baja primero.
      corrio = await SyncEngine.instance.datosFrescos() ||
          await SyncEngine.instance.sincronizarScope('gympedia');
    } catch (e) {
      // (1.36 H-B4 136-951) el aviso nombra el error real;
      // «Sin conexión» solo cuando no hubo excepción.
      fallo = e;
      AppLog.error('ui', 'gympedia_sync_fallo', d: '$e');
    }
    await _cargar();
    if (!mounted) return;
    setState(() => _sincronizando = false);
    // G13-02: el verde solo si la recarga también salió bien.
    if (corrio && !_falloCarga) {
      mostrarSnack(context, 'GymPedia actualizada',
          significado: SignificadoChip.exito);
    } else if (corrio) {
      mostrarSnack(context,
          'Se sincronizó, pero no se pudo recargar la lista: se muestra lo que había.');
    } else if (fallo != null) {
      mostrarSnack(context,
          'No se pudo sincronizar: ${clasificarError(fallo).mensaje} '
          'Se muestra el catálogo local.');
    } else {
      mostrarSnack(context, 'Sin conexión: catálogo local');
    }
  }

  Map<String, dynamic>? _publicadoDe(String slug) =>
      _publicadoPorSlug[slug];

  bool _obsoleto(Map<String, dynamic> borrador) {
    final pub = _publicadoDe('${borrador['slug']}');
    if (pub == null) return false;
    final revPub = (pub['revision'] as num?)?.toInt() ?? 0;
    final base = (borrador['base_revision'] as num?)?.toInt() ?? 0;
    return revPub > base;
  }

  Future<void> _abrirEditor(
      {Map<String, dynamic>? publicado,
      Map<String, dynamic>? borrador}) async {
    await Navigator.of(context).push(RutaIron(
      builder: (_) => GympediaEditorScreen(
        publicado: publicado,
        borrador: borrador,
        slugsPublicados: _publicados.map((p) => '${p['id']}').toSet(),
      ),
    ));
    await _cargar();
  }

  Color _colorSello(BuildContext context, String sello) {
    switch (sello) {
      case 'verde':
        return AppColores.exito;
      case 'amarillo':
        return AppColores.alerta;
      default:
        return AppColores.textoSecundario(context);
    }
  }

  /// GY3 (estéticas 1.19): el sello con texto — mismo vocabulario
  /// que el editor («Respaldo sólido / Con matices / Sin respaldo»).
  String _textoSello(String sello) => textoSelloGympedia(sello);

  /// GY1 (estéticas 1.19): miniatura del artículo — misma URL
  /// pública que la vista previa del editor; si no hay imagen o
  /// falla, cae al punto del sello.
  Widget _miniaturaArticulo(Map<String, dynamic> p) {
    final tieneImagen =
        p['tiene_imagen'] == true || p['tiene_imagen'] == 1;
    final sello = _colorSello(context, '${p['sello']}');
    if (!tieneImagen) {
      return Icon(Icons.circle_rounded, size: 16, color: sello);
    }
    final slug = '${p['slug'] ?? p['id'] ?? ''}';
    final rev = (p['imagen_rev'] as num?)?.toInt() ?? 0;
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadio.sm),
        border: Border.all(color: AppColores.borde(context)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: Image(
          // D-02 (1.21) + hotfix campo: miniatura de 48 px,
          // decodificar acotado SIN deformar (providerFoto-
          // Acotada; con cacheWidth+cacheHeight la foto se
          // estiraba al cuadrado).
          image: providerFotoAcotada(
              NetworkImage('${AppConfig.supabaseUrl}/storage/v1/'
                  'object/public/${AppConfig.bucketGympedia}/'
                  '$slug.webp?v=$rev'),
              ancho: 288),
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          loadingBuilder: (_, hijo, progreso) => progreso == null
              ? hijo
              : Container(
                  color: AppColores.borde(context)
                      .withValues(alpha: 0.3),
                  child: Icon(Icons.menu_book_rounded,
                      size: 20,
                      color: AppColores.textoSecundario(context)),
                ),
          errorBuilder: (_, __, ___) =>
              Icon(Icons.circle_rounded, size: 16, color: sello),
        ),
      ),
    );
  }

  /// Fila de un artículo publicado (G-A-58: extraída del
  /// bucle de categorías para reutilizarla también en
  /// «Otras categorías»). G-A-63: chip de nivel junto al
  /// sello — nivel por `LocalDb.nivelGympediaDe` (único
  /// punto de verdad; ilegible → Plus, nunca se regala
  /// acceso).
  Widget _filaPublicado(Map<String, dynamic> p) {
    final esencial = LocalDb.nivelGympediaDe(p) == 'esencial';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.md),
        onTap: () => _abrirEditor(publicado: p),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _miniaturaArticulo(p),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${p['titulo']}',
                      style: AppTexto.subtitulo,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                      // (1.36 H-B4 136-952) sin
                      // «· con imagen»: la miniatura
                      // ya lo muestra.
                      'Rev. ${(p['revision'] as num?)?.toInt() ?? 1}',
                      style: AppTexto.secundario),
                  // GY3: el sello con su texto.
                  Text(_textoSello('${p['sello']}'),
                      style: AppTexto.metadato.copyWith(
                          color: _colorSello(context, '${p['sello']}'),
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  ChipEstado.semantico(
                    texto: esencial ? 'Esencial' : 'Plus',
                    significado: esencial
                        ? SignificadoChip.info
                        : SignificadoChip.neutral,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron(context, 'GymPedia'),
        body: const Center(
            child: Text('Solo el dueño administra la GymPedia.')),
      );
    }
    if (widget.embebida) return _cuerpo();
    return Scaffold(
      appBar: appBarIron(
        context,
        'GymPedia',
        acciones: [
          IconButton(
            icon: _sincronizando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync_rounded),
            tooltip: 'Actualizar (bajar cambios)',
            onPressed: _sincronizando ? null : _sincronizar,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _abrirEditor(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Nuevo artículo'),
      ),
      body: _cuerpo(),
    );
  }

  /// Cuerpo de la lista (compartido entre la pantalla propia y la
  /// pestaña embebida en Biblioteca).
  Widget _cuerpo() {
    // 1.25 T114: esqueleto con la forma de la lista.
    if (_cargando) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: const [SkeletonLista(items: 4)],
      );
    }
    if (_falloCarga) {
      return EstadoError(
        titulo: 'No se pudo cargar GymPedia',
        detalle: 'La lectura local falló en este teléfono. '
            'Reinténtalo.',
        onReintentar: _cargar,
      );
    }
    return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
        // 20/25: buscador (título, slug o categoría).
        Row(
          children: [
            Expanded(
              child: CampoTexto(
                controller: _busquedaCtrl,
                hint: 'Buscar artículo…',
                icono: Icons.search_rounded,
                onChanged: (v) =>
                    setState(() {
                      _busqueda = v.trim();
                      _recalcularDerivados();
                    }),
              ),
            ),
            if (_busqueda.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.clear_rounded),
                tooltip: 'Limpiar búsqueda',
                onPressed: _limpiarBusqueda,
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (widget.embebida) ...[
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _sincronizando ? null : _sincronizar,
                  icon: _sincronizando
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child:
                              CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync_rounded),
                  label:
                      Text(_sincronizando ? 'Actualizando…' : 'Actualizar'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _abrirEditor(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Nuevo artículo'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],

                if (_borradoresVisibles.isNotEmpty) ...[
                  Text('Borradores', style: AppTexto.subtitulo),
                  const SizedBox(height: 4),
                  Text(
                    'Solo viven en este teléfono hasta que los publiques.',
                    style: AppTexto.metadato,
                  ),
                  const SizedBox(height: 8),
                  for (final b in _borradoresVisibles)
                    // 1.30 D1 (UI130-09): la fila de borrador
                    // deja el Card+ListTile+Chip crudos (dos
                    // generaciones en la misma lista) y pasa
                    // a Tarjeta + ChipEstado, como las filas
                    // de publicados de abajo.
                    Padding(
                      padding: const EdgeInsets.only(
                          bottom: AppEspacio.sm),
                      child: Tarjeta(
                        padding:
                            const EdgeInsets.all(AppEspacio.md),
                        onTap: () => _abrirEditor(borrador: b),
                        child: Row(
                          children: [
                            Icon(Icons.edit_note_rounded,
                                color: AppColores.textoSecundario(
                                    context)),
                            const SizedBox(width: AppEspacio.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                      '${b['titulo']}'.isEmpty
                                          ? '(sin título)'
                                          : '${b['titulo']}',
                                      maxLines: 1,
                                      overflow:
                                          TextOverflow.ellipsis,
                                      style: AppTexto.subtitulo),
                                  // (1.36 H-B4 136-952) la fila
                                  // dice la categoría legible; el
                                  // slug vive en el detalle.
                                  Text(
                                      GympediaValidacion.nombreCategoria[
                                              '${b['categoria']}'] ??
                                          '${b['categoria']}',
                                      style: AppTexto.secundario),
                                ],
                              ),
                            ),
                            const SizedBox(width: AppEspacio.sm),
                            if (_obsoleto(b))
                              const Tooltip(
                                message:
                                    'El artículo publicado cambió desde que abriste este borrador',
                                child: Icon(
                                    Icons.warning_amber_rounded,
                                    color: AppColores.error),
                              )
                            else if (_enCola.contains('${b['slug']}'))
                              const ChipEstado.semantico(
                                texto: 'En cola de publicación',
                                significado: SignificadoChip.info,
                              )
                            else
                              const ChipEstado.semantico(
                                texto: 'Borrador',
                                significado: SignificadoChip.neutral,
                              ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                Text('Publicados (${_publicadosVisibles.length})',
                    style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                if (_publicadosVisibles.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppEspacio.xl),
                    child: EstadoVacio(
                      icono: Icons.menu_book_rounded,
                      titulo: _busqueda.isNotEmpty
                          ? 'Ningún artículo coincide con «$_busqueda».'
                          : 'Aún no bajó ningún artículo.',
                      subtitulo: _busqueda.isEmpty
                          ? 'Toca el botón de actualizar con conexión '
                              'y espera a que el espejo se llene.'
                          : null,
                      textoAccion: _busqueda.isNotEmpty
                          ? 'Limpiar búsqueda'
                          : 'Actualizar',
                      onAccion: _busqueda.isNotEmpty
                          ? _limpiarBusqueda
                          : _sincronizar,
                    ),
                  ),
                for (final cat in GympediaValidacion.categorias)
                  if (_publicadosVisibles.any((p) => '${p['categoria']}' == cat)) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: AppEspacio.md, bottom: AppEspacio.xs),
                      // 1.30 D1: cabecera con portada por
                      // categoría (ALTA-02); sin portada, el
                      // título plano con textoNaranja (03).
                      child: CabeceraCategoriaGympedia(categoria: cat),
                    ),
                    for (final p in _publicadosVisibles.where(
                        (p) => '${p['categoria']}' == cat))
                      _filaPublicado(p),
                  ],
                // G-A-58: un artículo con categoría fuera de
                // la taxonomía se contaba en «Publicados (N)»
                // y nunca se pintaba. Ahora cae aquí, bajo
                // cabecera plana (sin portada de categoría).
                if (_publicadosOtrasCategorias.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.only(
                        top: AppEspacio.md, bottom: AppEspacio.xs),
                    child: Text('Otras categorías',
                        style: AppTexto.subtitulo),
                  ),
                  for (final p in _publicadosOtrasCategorias)
                    _filaPublicado(p),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Los artículos se leen sin conexión en la app de '
                  'clientes. Publicar y retirar se aplica al sincronizar.',
                  style: AppTexto.secundario,
                ),
              ],
            );
  }
}
