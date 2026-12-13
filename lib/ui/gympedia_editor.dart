// lib/ui/gympedia_editor.dart
// v1.4.4 (v33): editor de artículos GymPedia (solo dueño).
// Trabaja SIEMPRE sobre un borrador local; Publicar encola la op
// gympedia_upsert_publicado (el servidor asigna revision e
// imagen_rev) y actualiza el espejo de forma optimista. Si el
// artículo publicado cambió desde que se abrió el borrador
// (revision del espejo > base_revision), se avisa antes de pisar
// (adenda de Argón, ajuste 3).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../auth.dart';
import '../config.dart';
import '../errores_sync.dart';
import '../contenido_publicacion.dart';
import '../gympedia_almacen.dart';
import '../gympedia_validacion.dart';
import '../localdb.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'componentes.dart';
import 'foto_elegir.dart';
import 'editor_contenido.dart';

class _RefEdit {
  final titulo = TextEditingController();
  final fuente = TextEditingController();
  final url = TextEditingController();
  _RefEdit([Map<String, dynamic>? m]) {
    if (m != null) {
      titulo.text = '${m['titulo'] ?? ''}';
      fuente.text = '${m['fuente'] ?? ''}';
      url.text = '${m['url'] ?? ''}';
    }
  }

  void dispose() {
    titulo.dispose();
    fuente.dispose();
    url.dispose();
  }
}

class GympediaEditorScreen extends StatefulWidget {
  final Map<String, dynamic>? publicado;
  final Map<String, dynamic>? borrador;
  final Set<String> slugsPublicados;

  /// Solicitud de la bandeja que esta publicación cierra (1.19).
  /// El servidor la marca publicada DESPUÉS de persistir el
  /// artículo; ante conflicto la op se completa con aviso y el
  /// artículo NO se revierte.
  final String? solicitudId;

  /// 1.30 Oleada 6 (§8.3): costura de almacenamiento de la
  /// imagen del artículo. En producción es null y manda la
  /// implementación HTTP real; los tests inyectan una falsa.
  final AlmacenImagenesGympedia? almacen;

  const GympediaEditorScreen({
    super.key,
    this.publicado,
    this.borrador,
    required this.slugsPublicados,
    this.solicitudId,
    this.almacen,
  });

  @override
  State<GympediaEditorScreen> createState() => _GympediaEditorScreenState();
}

class _GympediaEditorScreenState extends State<GympediaEditorScreen> {
  final _db = LocalDb.instance;

  AlmacenImagenesGympedia get _almacen =>
      widget.almacen ?? const AlmacenImagenesGympediaHttp();
  final _slug = TextEditingController();
  final _titulo = TextEditingController();
  final _esencial = TextEditingController();
  final _explicacion = TextEditingController();
  String _categoria = 'entrenamiento';
  String _sello = 'verde';
  // v1.7.0 (A++): nivel de acceso del artículo — 'esencial'
  // (gratis para invitados) o 'plus' (App Plus o cliente activo).
  String _nivel = 'plus';
  final List<TextEditingController> _pasos = [];
  final List<TextEditingController> _errores = [];
  final List<_RefEdit> _refs = [];
  Set<String> _relacionados = {};
  bool _tieneImagen = false;
  bool _imagenCambiada = false;
  // Ruta local de la imagen NUEVA del borrador (panel 2026-10-21):
  // se guarda en el teléfono y se sube SOLO al publicar, para que
  // un borrador nunca altere la imagen ya publicada.
  String _imagenLocal = '';
  int _baseRevision = 0;
  int _imagenRev = 0;
  bool _slugBloqueado = false;
  bool _hayPublicado = false;
  bool _listo = false;
  bool _vistaPrevia = false;
  bool _ocupado = false;

  /// 1.22 GY-09: huella del contenido al cargar/guardar;
  /// si el contenido actual difiere, hay cambios sin guardar
  /// y el botón atrás pregunta antes de salir.
  String _huella = '';

  String _huellaActual() {
    final b = _borradorActual()..remove('actualizado_ts');
    return jsonEncode(b);
  }

  bool get _sucio => _listo && _huellaActual() != _huella;

  @override
  void initState() {
    super.initState();
    _init();
  }

  bool _falloInit = false;

  Future<void> _init() async {
    // Ronda 17 M3-H1: sin dueño no se inicializa el editor.
    if (!AuthService().isOwner) return;
    try {
      await _initDatos();
    } catch (e) {
      // (1.36 H-B4 136-953) un fallo al abrir el editor se
      // VE con reintento; antes _listo nunca subía y la
      // carga era eterna.
      AppLog.error('ui', 'gympedia_editor_init_fallo', d: '$e');
      if (mounted) setState(() => _falloInit = true);
    }
  }

  Future<void> _initDatos() async {
    Map<String, dynamic>? fuente = widget.borrador;
    var desdeBorrador = fuente != null;
    if (fuente == null && widget.publicado != null) {
      // Si ya hay borrador de este artículo, manda el borrador.
      final b = await _db.gympediaBorrador('${widget.publicado!['id']}');
      if (b != null) {
        fuente = b;
        desdeBorrador = true;
      } else {
        fuente = widget.publicado;
      }
    }
    if (fuente != null) {
      if (desdeBorrador) {
        // 1.22 GY-04: si lo publicado ya avanzó más que la
        // base de este borrador, PREGUNTAR antes de cargar el
        // borrador viejo (antes entraba en silencio y el
        // aviso recién saltaba al publicar).
        final slugB = '${fuente['slug'] ?? ''}';
        final pub = slugB.isEmpty
            ? null
            : await _db.gympediaPublicado(slugB);
        // Panel Pieza 7: tras cada await, si el editor se
        // desmontó no se aplica nada ni se borra nada.
        if (!mounted) return;
        final revPub = (pub?['revision'] as num?)?.toInt() ?? 0;
        final baseB =
            (fuente['base_revision'] as num?)?.toInt() ?? 0;
        var usarPublicado = false;
        if (pub != null && revPub > baseB && mounted) {
          usarPublicado = await preguntarCargarPublicadoAlAbrir(
              context, base: baseB, rev: revPub);
        }
        if (!mounted) return;
        if (usarPublicado && pub != null) {
          final rutaVieja = '${fuente['imagen_local'] ?? ''}';
          _aplicarPublicado(pub);
          await _db.gympediaEliminarBorrador(slugB);
          await _db.setMeta('gympedia_en_cola_$slugB', '');
          if (rutaVieja.isNotEmpty) {
            await _db.gympediaBorrarImagenLocal(rutaVieja);
          }
        } else {
          _aplicarBorrador(fuente);
        }
      } else {
        _aplicarPublicado(fuente);
      }
    } else {
      _refs.addAll([_RefEdit(), _RefEdit()]);
      _pasos.add(TextEditingController());
      _errores.add(TextEditingController());
    }
    _huella = _huellaActual();
    if (mounted) setState(() => _listo = true);
  }

  List<dynamic> _lista(dynamic v) {
    if (v is List) return v;
    if (v is String && v.isNotEmpty) {
      try {
        final d = jsonDecode(v);
        if (d is List) return d;
      } catch (_) {}
    }
    return const [];
  }

  // 1.22 GY-10: los valores de catálogo se sanean contra el
  // catálogo vigente al cargar (un espejo/borrador con una
  // categoría o sello retirado dejaba el dropdown en un valor
  // inexistente y el editor reventaba o publicaba basura).
  static String _categoriaSegura(Object? v) =>
      GympediaValidacion.categorias.contains('$v')
          ? '$v'
          : 'entrenamiento';
  static String _selloSeguro(Object? v) =>
      const {'verde', 'amarillo', 'gris'}.contains('$v')
          ? '$v'
          : 'verde';
  static String _nivelSeguro(Map<String, dynamic> m) {
    final n = LocalDb.nivelGympediaDe(m);
    return const {'esencial', 'plus'}.contains(n) ? n : 'plus';
  }

  void _aplicarPublicado(Map<String, dynamic> p) {
    _slug.text = '${p['id'] ?? ''}';
    _slugBloqueado = true;
    _hayPublicado = true;
    _titulo.text = '${p['titulo'] ?? ''}';
    _categoria = _categoriaSegura(p['categoria']);
    _esencial.text = '${p['lo_esencial'] ?? ''}';
    _explicacion.text = '${p['explicacion_md'] ?? ''}';
    _sello = _selloSeguro(p['sello']);
    _nivel = _nivelSeguro(p);
    _baseRevision = (p['revision'] as num?)?.toInt() ?? 0;
    _imagenRev = (p['imagen_rev'] as num?)?.toInt() ?? 0;
    _tieneImagen = p['tiene_imagen'] == true || p['tiene_imagen'] == 1;
    _imagenCambiada = false;
    _imagenLocal = '';
    _cargarListas(p);
  }

  /// P-GES-69: uuid estable de la publicación en curso.
  String? _opUuidPublicar;

  /// P-GES-69: slug del borrador tal como quedó persistido;
  /// al guardar con otro slug (editable hasta publicar) la
  /// clave del borrador migra y la vieja se elimina.
  String _slugBorradorPersistido = '';

  void _aplicarBorrador(Map<String, dynamic> b) {
    _slug.text = '${b['slug'] ?? ''}';
    _slugBorradorPersistido = _slug.text;
    // P-GES-69: en borrador el slug SIGUE editable (la clave
    // migra al guardar); solo lo publicado lo bloquea.
    _slugBloqueado = false;
    _titulo.text = '${b['titulo'] ?? ''}';
    _categoria = _categoriaSegura(b['categoria']);
    _esencial.text = '${b['lo_esencial'] ?? ''}';
    _explicacion.text = '${b['explicacion_md'] ?? ''}';
    _sello = _selloSeguro(b['sello']);
    _nivel = _nivelSeguro(
        {'id': '${b['slug'] ?? ''}', 'nivel': b['nivel']});
    _baseRevision = (b['base_revision'] as num?)?.toInt() ?? 0;
    _tieneImagen = b['tiene_imagen'] == 1 || b['tiene_imagen'] == true;
    _imagenCambiada =
        b['imagen_cambiada'] == 1 || b['imagen_cambiada'] == true;
    _imagenLocal = '${b['imagen_local'] ?? ''}';
    _cargarListas(b);
    // ¿Sigue publicado en el espejo?
    _db.gympediaPublicado(_slug.text).then((p) {
      if (mounted && p != null) {
        setState(() {
          _hayPublicado = true;
          // P-GES-69: publicado ⇒ slug bloqueado de verdad.
          _slugBloqueado = true;
          _imagenRev = (p['imagen_rev'] as num?)?.toInt() ?? 0;
        });
      }
    });
  }

  void _cargarListas(Map<String, dynamic> m) {
    for (final c in _pasos) {
      c.dispose();
    }
    for (final c in _errores) {
      c.dispose();
    }
    for (final r in _refs) {
      r.dispose();
    }
    _pasos.clear();
    _errores.clear();
    _refs.clear();
    for (final s in _lista(m['pasos'])) {
      _pasos.add(TextEditingController(text: '$s'));
    }
    if (_pasos.isEmpty) _pasos.add(TextEditingController());
    for (final s in _lista(m['errores'])) {
      _errores.add(TextEditingController(text: '$s'));
    }
    if (_errores.isEmpty) _errores.add(TextEditingController());
    for (final r in _lista(m['referencias'])) {
      if (r is Map) {
        _refs.add(_RefEdit(Map<String, dynamic>.from(r)));
      }
    }
    while (_refs.length < 2) {
      _refs.add(_RefEdit());
    }
    _relacionados =
        _lista(m['related_ids']).map((e) => '$e').toSet();
  }

  @override
  void dispose() {
    _slug.dispose();
    _titulo.dispose();
    _esencial.dispose();
    _explicacion.dispose();
    for (final c in _pasos) {
      c.dispose();
    }
    for (final c in _errores) {
      c.dispose();
    }
    for (final r in _refs) {
      r.dispose();
    }
    super.dispose();
  }

  String _slugDesdeTitulo(String t) {
    var s = t.toLowerCase().trim();
    const con = 'áéíóúüñ';
    const sin = 'aeiouun';
    for (var i = 0; i < con.length; i++) {
      s = s.replaceAll(con[i], sin[i]);
    }
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    s = s.replaceAll(RegExp(r'^-+|-+$'), '');
    if (s.length > 80) {
      // (1.36 H-B4 136-955) tras recortar a 80, volver a
      // limpiar los guiones de los extremos: el corte puede
      // dejar un '-' final que la validación rechaza.
      s = s.substring(0, 80).replaceAll(RegExp(r'^-+|-+$'), '');
    }
    return s;
  }

  Map<String, dynamic> _articuloActual() {
    List<String> limpios(List<TextEditingController> cs) => cs
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    return {
      'id': _slug.text.trim(),
      'titulo': _titulo.text.trim(),
      'categoria': _categoria,
      'lo_esencial': _esencial.text.trim(),
      'explicacion_md': _explicacion.text.trim(),
      'pasos': limpios(_pasos),
      'errores': limpios(_errores),
      'referencias': [
        for (final r in _refs)
          if (r.titulo.text.trim().isNotEmpty ||
              r.fuente.text.trim().isNotEmpty ||
              r.url.text.trim().isNotEmpty)
            {
              'titulo': r.titulo.text.trim(),
              'fuente': r.fuente.text.trim(),
              'url': r.url.text.trim(),
            },
      ],
      'sello': _sello,
      // v1.7.0: el nivel viaja en la proyección del artículo
      // (sync_gympedia.data.nivel) y lo respeta el paywall de S2.
      'nivel': _nivel,
      'related_ids': _relacionados.toList()..sort(),
      'tiene_imagen': _tieneImagen,
      'imagen_cambiada': _imagenCambiada,
    };
  }

  Map<String, dynamic> _borradorActual() =>
      _borradorDesdeArticulo(_articuloActual());

  /// A10-24·j: el borrador persistido se construye DESDE
  /// un artículo dado (la instantánea al publicar), no
  /// releyendo los controladores vivos: lo que se publica
  /// y lo que queda guardado como limpio es lo mismo.
  Map<String, dynamic> _borradorDesdeArticulo(
      Map<String, dynamic> a) {
    return {
      'slug': a['id'],
      'titulo': a['titulo'],
      'categoria': a['categoria'],
      'lo_esencial': a['lo_esencial'],
      'explicacion_md': a['explicacion_md'],
      'pasos': jsonEncode(a['pasos']),
      'errores': jsonEncode(a['errores']),
      'referencias': jsonEncode(a['referencias']),
      'sello': a['sello'],
      'nivel': a['nivel'],
      'related_ids': jsonEncode(a['related_ids']),
      'tiene_imagen': _tieneImagen ? 1 : 0,
      'imagen_cambiada': _imagenCambiada ? 1 : 0,
      'imagen_local': _imagenLocal,
      'base_revision': _baseRevision,
      'actualizado_ts': isoHabana(ahoraHabana()),
    };
  }

  void _aviso(String msg) {
    if (!mounted) return;
    mostrarSnack(context, msg);
  }

  /// G13-03 (1.39): devuelve si el borrador PERSISTIÓ.
  /// Antes devolvía void en todos los caminos y quien
  /// llamaba cerraba el editor aunque no se hubiera
  /// guardado nada: el artículo escrito se perdía.
  Future<bool> _guardarBorrador() async {
    // Ronda 17 M3-H1.
    if (!AuthService().isOwner) return false;
    // (136-954) guardar también es «operación en curso»: sin
    // esta guarda, un doble toque guardaba dos veces y el
    // botón quedaba vivo durante el guardado de otra op.
    if (_ocupado) return false;
    setState(() => _ocupado = true);
    try {
      return await _guardarBorradorFlujo();
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<bool> _guardarBorradorFlujo() async {
    if (_slug.text.trim().isEmpty) {
      final s = _slugDesdeTitulo(_titulo.text);
      if (s.isEmpty) {
        _aviso('Escribe un título o un identificador primero.');
        return false;
      }
      _slug.text = s;
    }
    // Yunque 3 (K7-5), espejo de R5-M6-6 en guia_editor: un
    // fallo local de guardado (BD bloqueada) era silencio
    // total; ahora va a bitácora y el aviso nombra la causa.
    // P-GES-69: validación del slug EN LÍNEA al guardar el
    // borrador (antes solo saltaba al publicar).
    final slugNuevo = _slug.text.trim();
    if (!GympediaValidacion.slugValido(slugNuevo)) {
      _aviso('El identificador debe ser minúsculas, números y '
          'guiones, sin espacios ni tildes (máx. 80).');
      return false;
    }
    try {
      await _db.gympediaGuardarBorrador(_borradorActual());
      // P-GES-69: migración de clave — el borrador persistido
      // con el slug anterior se elimina SOLO tras guardar el
      // nuevo (nunca antes: no se pierde el texto).
      final vieja = claveBorradorAMigrar(
          slugAnteriorPersistido: _slugBorradorPersistido,
          slugNuevo: slugNuevo,
          hayPublicado: _hayPublicado);
      if (vieja != null) {
        await _db.gympediaEliminarBorrador(vieja);
        await _db.setMeta('gympedia_en_cola_$vieja', '');
      }
      _slugBorradorPersistido = slugNuevo;
      // 1.22 GY-04: una edición nueva guardada ya no es «lo
      // que está en cola»: la marca de publicación se retira.
      await _db.setMeta('gympedia_en_cola_${_slug.text.trim()}', '');
      _huella = _huellaActual();
      _aviso('Borrador guardado en este teléfono.');
      setState(() {});
      return true;
    } catch (e) {
      AppLog.error('ui', 'gympedia_borrador_fallo', d: '$e');
      _aviso('No se pudo guardar el borrador: ${mensajeErrorAmable(e)}');
      return false;
    }
  }

  Future<bool> _chequearObsoleto() async {
    final actual = await _db.gympediaPublicado(_slug.text.trim());
    if (actual == null) return true;
    final rev = (actual['revision'] as num?)?.toInt() ?? 0;
    if (rev <= _baseRevision) return true;
    if (!mounted) return false;
    final recargar = await preguntarRecargaAlPublicar(context,
        titulo: 'El artículo cambió', base: _baseRevision, rev: rev);
    if (recargar == true) {
      // La recarga también reemplaza el borrador PERSISTIDO
      // (panel 2026-10-21): si solo cambiara la memoria, al salir
      // sin guardar reaparecería el borrador obsoleto.
      final rutaVieja = _imagenLocal;
      setState(() => _aplicarPublicado(actual));
      await _db.gympediaEliminarBorrador('${actual['id']}');
      if (rutaVieja.isNotEmpty) {
        await _db.gympediaBorrarImagenLocal(rutaVieja);
      }
      _aviso('Borrador recargado con la versión publicada.');
    }
    return false;
  }

  /// A10-14·j: fase de validación de _publicar — valida el
  /// artículo contra el espejo ACTUAL de publicados y, si
  /// hay errores, los muestra en el diálogo de siempre.
  /// Devuelve false si no se puede seguir publicando.
  Future<bool> _validarAntesDePublicar(Map<String, dynamic> a) async {
    // Relacionados contra el espejo ACTUAL (panel 2026-10-21),
    // no contra la foto de slugs capturada al navegar.
    final publicados = await _db.gympediaPublicados();
    final slugs = {for (final p in publicados) '${p['id']}'};
    final errores =
        GympediaValidacion.validar(a, slugsPublicados: slugs);
    // related_ids no puede apuntar al propio artículo aunque la
    // validación ya lo marca; los slugs ofrecidos ya lo excluyen.
    if (errores.isEmpty) return true;
    if (!mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Falta corregir'),
        content: SingleChildScrollView(
            child: Text(errores.map((e) => '• $e').join('\n'))),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Entendido')),
        ],
      ),
    );
    return false;
  }

  Future<void> _publicar() async {
    // Ronda 17 M3-H1.
    if (!AuthService().isOwner) return;
    if (_ocupado) return;
    if (_slug.text.trim().isEmpty) {
      _slug.text = _slugDesdeTitulo(_titulo.text);
    }
    setState(() => _ocupado = true);
    // A10-23·j: ¿la op de ESTE intento llegó a encolarse?
    // Decide el texto honesto del catch.
    var opEncolada = false;
    try {
      if (!await _chequearObsoleto()) return;
      var a = _articuloActual();
      // A10-14·j: la fase de validación vive en
      // _validarAntesDePublicar (mismo orden y diálogo).
      if (!await _validarAntesDePublicar(a)) return;
      // Imagen nueva: se sube AHORA, al publicar (panel): un
      // borrador jamás toca el objeto público. Si la subida falla,
      // no se encola nada y el borrador queda intacto.
      final slug = '${a['id']}';
      // 1.30 Oleada 6 (§8.2.1): ¿lo publicado tenía imagen?
      // Se lee del espejo ANTES de la actualización optimista:
      // si este publicar la quita, el objeto del bucket se
      // borra en esta misma operación. La ruta sale del propio
      // artículo (su slug), nunca de texto libre.
      final previo = await _db.gympediaPublicado(slug);
      final teniaImagenPublicada = previo != null &&
          (previo['tiene_imagen'] == true || previo['tiene_imagen'] == 1);
      if (_imagenCambiada && _tieneImagen && _imagenLocal.isNotEmpty) {
        if (!await _subirImagen(slug)) {
          // A10-28·j (1.50): con imagen DECIDIDA cuya subida
          // falla NO se publica en silencio: se avisa, el
          // borrador se conserva, y publicar SIN imagen es
          // solo una elección expresa del dueño aquí.
          if (!mounted) return;
          final sinImagen = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('La imagen no se pudo subir'),
              content: const Text(
                  'El artículo no se ha publicado y tu borrador '
                  'se conserva. Puedes intentarlo de nuevo o '
                  'publicar el artículo sin la imagen.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('No publicar')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('Publicar sin imagen')),
              ],
            ),
          );
          if (sinImagen != true) return;
          _tieneImagen = false;
          _imagenCambiada = false;
          a = _articuloActual();
        }
      }
      // CAS (panel): la op declara la revisión sobre la que se
      // editó; el servidor rechaza si otro dispositivo publicó
      // entretanto, y el borrador (que se conserva) permite
      // reintentar tras recargar.
      // P-GES-69: publicar corre sobre una INSTANTÁNEA
      // inmutable con opUuid ESTABLE — si la cadena falla a
      // mitad y se reintenta, la op reusa el mismo uuid y la
      // instantánea original, no relee el editor.
      final instantanea = InstantaneaPublicacion.crear(
          a, _opUuidPublicar ??= const Uuid().v4());
      final payload = instantanea.payload(
          baseRevision: _baseRevision, solicitudId: widget.solicitudId);
      await _db.queueOp(
        opUuid: instantanea.opUuid,
        tipo: 'gympedia_upsert_publicado',
        payload: payload,
      );
      // A10-23·j: el uuid NO se suelta aquí: si un paso
      // local posterior falla, el reintento manual reusa
      // ESTE uuid y queueOp (idempotente por uuid) no crea
      // una segunda op condenada por CAS. Se suelta solo
      // al completar la cadena entera.
      opEncolada = true;
      // Espejo optimista: el pull lo confirmará con la revision del
      // servidor; imagen_rev lo asigna SOLO el servidor.
      final optimista = Map<String, dynamic>.from(a)
        ..remove('imagen_cambiada')
        ..['revision'] = _baseRevision + 1
        ..['imagen_rev'] = _imagenRev;
      await _db.upsertMirrorTexto(
          'gympedia_articulos', slug, optimista, 0);
      // El borrador se CONSERVA con la base ya actualizada: si el
      // servidor rechaza la op, el contenido no se pierde; y no
      // salta un falso aviso de obsoleto porque el espejo también
      // quedó en base+1.
      final rutaSubida = _imagenLocal;
      _baseRevision = _baseRevision + 1;
      _imagenCambiada = false;
      _imagenLocal = '';
      // A10-24·j: el borrador que queda se construye desde
      // la INSTANTÁNEA publicada, y la huella se calcula
      // sobre ESE borrador: antes salían de los
      // controladores vivos y un cambio tecleado durante
      // la operación quedaba marcado como limpio sin
      // haberse publicado.
      final borradorPublicado =
          _borradorDesdeArticulo(instantanea.articulo);
      await _db.gympediaGuardarBorrador(borradorPublicado);
      if (rutaSubida.isNotEmpty) {
        await _db.gympediaBorrarImagenLocal(rutaSubida);
      }
      // 1.22 GY-04: marca «en cola de publicación» + huella
      // al día (salir tras publicar no pregunta por cambios).
      await _db.setMeta('gympedia_en_cola_$slug', '1');
      // A10-23·j: cadena completa — el uuid se suelta y el
      // próximo publicar nace con uno nuevo.
      _opUuidPublicar = null;
      _huella = jsonEncode(Map<String, dynamic>.from(borradorPublicado)
        ..remove('actualizado_ts'));
      // 1.30 Oleada 6 (§8.2.1-2, cierra GY-03): si el artículo
      // quedó SIN imagen habiéndola tenido publicada, el objeto
      // del bucket se borra en ESTA misma operación — la
      // decisión 1.22 de no tocarlo aquí queda supersedida por
      // el plan 1.30, que corta la hemorragia de huérfanos en
      // el origen. Si el borrado falla tras el reintento, el
      // aviso lo dice claro y el barrido del puente lo recoge:
      // nunca queda silencioso. En el REEMPLAZO no hay nada
      // que borrar: la subida hace upsert sobre el MISMO
      // objeto (`<slug>.webp`), la imagen vieja muere al
      // aterrizar la nueva y el artículo jamás se queda sin
      // imagen a mitad de camino.
      // P-GES-69: palabras honestas — encolar no es publicar.
      var avisoFinal = kTextoEncoladaPublicar;
      if (teniaImagenPublicada && !_tieneImagen) {
        if (!await _borrarObjetoImagen(slug)) {
          avisoFinal = 'El artículo se guardó; la imagen '
              'anterior se limpiará en el próximo barrido.';
        }
      }
      _aviso(avisoFinal);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      // Yunque 3 (K7-5), espejo de R5-M6-6 en guia_editor:
      // publicar encola y escribe en cadena; un fallo local a
      // mitad (BD bloqueada) era silencio total (try/finally
      // sin catch), con el riesgo de re-publicar a ciegas y
      // encolar una segunda op condenada por CAS. El fallo va
      // a bitácora y el aviso nombra la causa.
      AppLog.error('ui', 'gympedia_publicar_fallo', d: '$e');
      // A10-23·j: si la op YA encoló, «No se pudo publicar»
      // es falso y empuja a un reintento duplicado: se dice
      // la verdad (quedó en cola; el fallo fue local).
      _aviso(opEncolada
          ? 'La publicación quedó en cola, pero un paso local '
              'falló: ${mensajeErrorAmable(e)}. No vuelvas a '
              'publicar: se enviará al sincronizar.'
          : 'No se pudo publicar: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  /// Sube el webp local del borrador al objeto público del bucket.
  /// Devuelve false (con aviso) si la subida no se logró.
  Future<bool> _subirImagen(String slug) async {
    // Ronda 17 M3-H1: subir al bucket público es solo del dueño.
    if (!AuthService().isOwner) return false;
    // 1.30 Oleada 6: la subida va por la costura de
    // almacenamiento (la misma petición HTTP de siempre); el
    // código devuelto conserva los dos avisos históricos.
    final int codigo;
    try {
      final bytes = await File(_imagenLocal).readAsBytes();
      codigo = await _almacen.subir(slug, bytes);
    } catch (_) {
      _aviso('La subida de la imagen falló. No se publicó nada; '
          'revisa la conexión e inténtalo de nuevo.');
      return false;
    }
    if (codigo == 200 || codigo == 201) return true;
    _aviso('La subida de la imagen falló. No se publicó nada; '
        'revisa la conexión e inténtalo de nuevo.');
    return false;
  }

  /// 1.30 Oleada 6 (§8.2.1-2, GY-03): borra del bucket el
  /// objeto `<slug>.webp` de un artículo que se publica SIN
  /// imagen habiéndola tenido. 1 reintento inmediato con
  /// backoff corto dentro de la misma operación; SIN tabla ni
  /// cola de reintento persistente (BAJA-01 de Argón): si los
  /// dos intentos fallan, lo recoge el barrido del puente, que
  /// contrasta el bucket contra las referencias vivas.
  Future<bool> _borrarObjetoImagen(String slug) async {
    for (var intento = 0; intento < 2; intento++) {
      if (intento > 0) {
        await Future.delayed(const Duration(milliseconds: 600));
      }
      if (await _almacen.borrar(slug)) return true;
    }
    return false;
  }

  Future<void> _retirar() async {
    // Ronda 17 M3-H1.
    if (!AuthService().isOwner) return;
    // (136-954) retirar tampoco corre dos veces ni durante
    // otra operación.
    if (_ocupado) return;
    final slug = _slug.text.trim();
    if (slug.isEmpty || !_hayPublicado) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Retirar artículo'),
        content: Text(
            '«${_titulo.text}» dejará de verse en la app de clientes '
            'en cuanto se sincronice. El borrador local también se '
            'elimina. ¿Seguro?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar')),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: AppColores.error),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Retirar')),
        ],
      ),
    );
    if (ok != true) return;
    // (136-954) la cadena de retirar corre como operación.
    setState(() => _ocupado = true);
    // Yunque 3 (K7-5), espejo de R5-M6-6 en guia_editor: la
    // cadena de retirar (encolar + espejo + borrador) fallaba
    // en silencio ante una excepción local; ahora va a
    // bitácora y el aviso nombra la causa.
    // A10-29·j (1.50): mismo contrato que en guia_editor —
    // «retirada/encolada» solo tras queueOp correcto; un
    // fallo posterior al encolado no se anuncia como «no se
    // pudo» (la retirada viajará); si queueOp falló, el
    // artículo se mantiene con error y reintento.
    var encolada = false;
    try {
      await _db.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'gympedia_retirar',
        // CAS: no retirar una revisión más nueva que la vista aquí.
        payload: {'id': slug, 'base_revision': _baseRevision},
      );
      encolada = true;
      await _db.deleteMirrorTexto('gympedia_articulos', slug);
      await _db.gympediaEliminarBorrador(slug);
      // Panel Pieza 7: retirar también apaga la marca de
      // «en cola de publicación» de ese slug.
      await _db.setMeta('gympedia_en_cola_$slug', '');
      _aviso(kTextoEncoladaRetirar);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      AppLog.error('ui', 'gympedia_retirar_fallo', d: '$e');
      if (encolada) {
        _aviso(kTextoEncoladaRetirar);
        if (mounted) Navigator.of(context).pop(true);
      } else {
        _aviso('No se pudo retirar: ${mensajeErrorAmable(e)}');
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _elegirImagen() async {
    // 1.22 GY-08: sin slug, se autogenera desde el título
    // (antes obligaba a definirlo a mano primero) y queda
    // BLOQUEADO tras elegir imagen: la imagen local se guarda
    // POR slug, así que cambiarlo después la huérfana.
    var slug = _slug.text.trim();
    if (slug.isEmpty) {
      slug = _slugDesdeTitulo(_titulo.text);
      if (slug.isNotEmpty) _slug.text = slug;
    }
    if (!GympediaValidacion.slugValido(slug)) {
      _aviso('Escribe un título primero para generar el '
          'identificador del artículo.');
      return;
    }
    // Tope real de 1024 px (panel): el selector ya entrega la
    // imagen acotada y la compresión no la agranda.
    // Cierre §17 (×10): por la vía segura de la casa
    // (foto_elegir.dart). El pickImage vivía FUERA del try de
    // la compresión: un fallo del selector (already_active)
    // salía del handler sin aviso.
    // A10-15·j: elegir + comprimir, compartido con la
    // Guía (elegirYComprimirFotoContenido).
    final eleccion = await elegirYComprimirFotoContenido(context);
    if (eleccion.cancelada || !mounted) return;
    final bytes = eleccion.bytes;
    if (bytes == null) {
      _aviso('No se pudo procesar la imagen.');
      return;
    }
    setState(() => _ocupado = true);
    try {
      // SOLO se guarda en el teléfono (panel): el objeto público
      // no se toca hasta publicar.
      final rutaVieja = _imagenLocal;
      final ruta = await _db.gympediaGuardarImagenLocal(slug, bytes);
      if (rutaVieja.isNotEmpty && rutaVieja != ruta) {
        await _db.gympediaBorrarImagenLocal(rutaVieja);
      }
      setState(() {
        _tieneImagen = true;
        _imagenCambiada = true;
        _imagenLocal = ruta;
        // GY-08: el slug queda fijo desde que hay imagen.
        _slugBloqueado = true;
      });
      _aviso('Imagen lista. Se subirá al publicar.');
    } catch (_) {
      _aviso('No se pudo guardar la imagen en el teléfono.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _quitarImagen() async {
    // Solo marcas del borrador (panel): el objeto público se
    // borra al publicar, no ahora. La app de clientes, al ver
    // tiene_imagen=false, limpia su caché local.
    final rutaVieja = _imagenLocal;
    setState(() {
      _tieneImagen = false;
      _imagenCambiada = true;
      _imagenLocal = '';
    });
    if (rutaVieja.isNotEmpty) {
      await _db.gympediaBorrarImagenLocal(rutaVieja);
    }
    _aviso('Imagen desvinculada. Se aplica al publicar.');
  }

  Widget _campoTexto(String etiqueta, TextEditingController c,
      {int lineas = 1,
      String? ayuda,
      bool mono = false,
      bool soloLectura = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: TextField(
        controller: c,
        maxLines: lineas,
        readOnly: soloLectura,
        // A10-24·j: durante una operación (_ocupado) los
        // campos se congelan: editar mientras _publicar
        // vuela dejaba cambios fuera de la instantánea
        // marcados como limpios.
        enabled: !soloLectura && !_ocupado,
        style: mono ? AppTexto.codigo : null,
        decoration: InputDecoration(
          labelText: etiqueta,
          helperText: ayuda,
          border: const OutlineInputBorder(),
          alignLabelWithHint: lineas > 1,
        ),
      ),
    );
  }

  Widget _listaEditable(
      String titulo, List<TextEditingController> cs, String singular) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(titulo, style: AppTexto.subtitulo)),
            IconButton(
              icon: const Icon(Icons.add_circle_outline_rounded),
              tooltip: 'Añadir $singular',
              onPressed: cs.length >= 10 || _ocupado
                  ? null
                  : () => setState(() => cs.add(TextEditingController())),
            ),
          ],
        ),
        for (var i = 0; i < cs.length; i++)
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                  child: TextField(
                    controller: cs[i],
                    maxLines: 2,
                    // A10-24·j: congelada durante _ocupado.
                    enabled: !_ocupado,
                    decoration: InputDecoration(
                      labelText: '$singular ${i + 1}',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.remove_circle_outline_rounded),
                onPressed: cs.length <= 1 || _ocupado
                    ? null
                    : () => setState(() {
                          cs[i].dispose();
                          cs.removeAt(i);
                        }),
              ),
            ],
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Ronda 17 M3-H1: el editor es solo del dueño (igual que
    // GympediaScreen): sin gate, un no-dueño podía publicar,
    // retirar y tocar imágenes del bucket público.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Artículo GymPedia'),
        body: const Center(
            child: Text('Solo el dueño administra la GymPedia.')),
      );
    }
    if (_falloInit) {
      return Scaffold(
        appBar: appBarIron( 'Artículo GymPedia'),
        body: EstadoError(
          titulo: 'No se pudo abrir el editor',
          detalle: 'La lectura del artículo falló en este '
              'teléfono. Reinténtalo.',
          onReintentar: () {
            setState(() => _falloInit = false);
            _init();
          },
        ),
      );
    }
    if (!_listo) {
      return Scaffold(
        appBar: appBarIron( 'Artículo GymPedia'),
        body: const EstadoCargando(texto: 'Cargando editor…'),
      );
    }
    final candidatosRel = widget.slugsPublicados
        .where((s) => s != _slug.text.trim())
        .toList()
      ..sort();
    // 1.22 GY-09: atrás con cambios sin guardar pregunta
    // (Guardar / Descartar / Cancelar) en vez de perderlos
    // en silencio.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // (1.36 H-A2 136-954) con una operación en curso NO se
        // sale: antes el _ocupado entraba en la rama de salida
        // directa y descartaba los cambios a mitad de un
        // guardado/publicación.
        if (_ocupado) {
          _aviso('Espera a que termine la operación en curso.');
          return;
        }
        if (!_sucio) {
          if (mounted) Navigator.of(context).pop();
          return;
        }
        final accion = await showDialog<String>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Cambios sin guardar'),
            content: const Text(
                'Tienes cambios que no están guardados ni '
                'siquiera como borrador en este teléfono.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, 'cancelar'),
                  child: const Text('Seguir editando')),
              TextButton(
                  onPressed: () => Navigator.pop(c, 'descartar'),
                  child: const Text('Descartar')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, 'guardar'),
                  child: const Text('Guardar borrador')),
            ],
          ),
        );
        if (!mounted) return;
        if (accion == 'guardar') {
          // G13-03: solo se sale si el borrador persistió;
          // si falló, el editor sigue abierto con el texto.
          final persistio = await _guardarBorrador();
          if (persistio && mounted) Navigator.of(context).pop();
        } else if (accion == 'descartar') {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      appBar: appBarIron(
        _hayPublicado || _slugBloqueado ? 'Editar artículo' : 'Nuevo artículo',
        acciones: [
          IconButton(
            icon: Icon(_vistaPrevia ? Icons.edit_rounded : Icons.visibility_rounded),
            tooltip: _vistaPrevia ? 'Editar explicación' : 'Vista previa',
            onPressed: () =>
                setState(() => _vistaPrevia = !_vistaPrevia),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                _campoTexto('Identificador (slug)', _slug,
                    ayuda: _slugBloqueado
                        ? 'El identificador no se puede cambiar.'
                        : 'Minúsculas y guiones: tecnica-sentadilla',
                    mono: true,
                    soloLectura: _slugBloqueado),
                _campoTexto('Título', _titulo),
                Row(
                  children: [
                    Expanded(
                      child: SelectorIronForm<String>(
                        // (136-954) la clave atada a la revisión
                        // base fuerza remontar el selector tras
                        // una recarga desde lo publicado: muestra
                        // el valor recargado, no el anterior.
                        key: ValueKey('gym-cat-$_baseRevision'),
                        valorInicial: _categoria,
                        etiqueta: 'Categoría',
                        opciones: [
                          for (final c in GympediaValidacion.categorias)
                            OpcionSelector(
                                c,
                                GympediaValidacion.nombreCategoria[c] ??
                                    c),
                        ],
                        alCambiar: (v) =>
                            setState(() => _categoria = v ?? _categoria),
                        // A10-24·j: congelado durante _ocupado.
                        habilitado: !_ocupado,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SelectorIronForm<String>(
                        key: ValueKey('gym-sello-$_baseRevision'),
                        valorInicial: _sello,
                        etiqueta: 'Sello de respaldo',
                        opciones: const [
                          OpcionSelector('verde', '🟢 Respaldo sólido'),
                          OpcionSelector('amarillo', '🟡 Con matices'),
                          OpcionSelector('gris', '⚪ Sin respaldo'),
                        ],
                        alCambiar: (v) =>
                            setState(() => _sello = v ?? _sello),
                        habilitado: !_ocupado,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // v1.7.0 (A++): nivel de acceso del artículo.
                SelectorIronForm<String>(
                  key: ValueKey('gym-nivel-$_baseRevision'),
                  valorInicial: _nivel,
                  etiqueta: 'Nivel de acceso (App Plus)',
                  textoAyuda: 'Esencial: gratis para invitados · '
                      'Plus: solo App Plus o clientes con '
                      'mensualidad activa',
                  opciones: const [
                    OpcionSelector('esencial', 'Esencial (gratis)'),
                    OpcionSelector('plus', 'Plus (de pago)'),
                  ],
                  alCambiar: (v) =>
                      setState(() => _nivel = v ?? _nivel),
                  habilitado: !_ocupado,
                ),
                const SizedBox(height: 12),
                _campoTexto('Lo esencial (resumen corto)', _esencial,
                    lineas: 3, ayuda: 'Máx. 500 bytes.'),
                if (_vistaPrevia)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppEspacio.md),
                      child: MarkdownBody(
                          data: _explicacion.text.isEmpty
                              ? '_(sin explicación todavía)_'
                              : _explicacion.text),
                    ),
                  )
                else
                  _campoTexto('Explicación (Markdown)', _explicacion,
                      lineas: 12, ayuda: 'Máx. 8192 bytes.'),
                _listaEditable('En la práctica (pasos)', _pasos, 'Paso'),
                _listaEditable('Errores comunes', _errores, 'Error'),
                const Text('Referencias (2 a 6)', style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                for (var i = 0; i < _refs.length; i++)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppEspacio.md),
                      child: Column(
                        children: [
                          _campoTexto('Título del estudio/artículo',
                              _refs[i].titulo),
                          _campoTexto(
                              'Fuente (revista, año)', _refs[i].fuente),
                          Row(
                            children: [
                              Expanded(
                                  child: _campoTexto(
                                      'Enlace (https://…)', _refs[i].url,
                                      mono: true)),
                              IconButton(
                                icon:
                                    const Icon(Icons.remove_circle_outline_rounded),
                                onPressed: _refs.length <= 2 || _ocupado
                                    ? null
                                    : () => setState(() {
                                          _refs[i].dispose();
                                          _refs.removeAt(i);
                                        }),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_refs.length < 6)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _ocupado
                          ? null
                          : () => setState(() => _refs.add(_RefEdit())),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Añadir referencia'),
                    ),
                  ),
                const SizedBox(height: 8),
                const Text('Artículos relacionados',
                    style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                if (candidatosRel.isEmpty)
                  Text('Aún no hay otros artículos publicados.',
                      // 1.38 (DES-PR-02): token de la casa.
                      style: TextStyle(
                          color: AppColores.textoSecundario(context)))
                else
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final s in candidatosRel)
                        FilterChip(
                          label: Text(s, style: AppTexto.metadato),
                          selected: _relacionados.contains(s),
                          onSelected: _ocupado
                              ? null
                              : (sel) => setState(() {
                            if (sel) {
                              if (_relacionados.length < 6) {
                                _relacionados.add(s);
                              }
                            } else {
                              _relacionados.remove(s);
                            }
                          }),
                        ),
                    ],
                  ),
                const SizedBox(height: 16),
                const Text('Imagen del artículo',
                    style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                if (_tieneImagen)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadio.sm),
                    child: _imagenLocal.isNotEmpty
                        ? Image(
                            image: providerFotoAcotada(
                                FileImage(File(_imagenLocal)),
                                ancho: 1080),
                            height: 160,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            // 1.22 GY-11: la vista previa no
                            // decodifica la imagen a tamaño
                            // completo (ahorro de memoria). El
                            // acotado va SIN deformar (hotfix
                            // campo: cacheWidth+cacheHeight
                            // estiraba la foto).
                            errorBuilder: (_, __, ___) => const Padding(
                              padding: EdgeInsets.all(AppEspacio.sm),
                              child:
                                  Text('Imagen local (sin vista previa)'),
                            ),
                          )
                        : Image(
                            image: providerFotoAcotada(
                                NetworkImage(
                                    '${AppConfig.supabaseUrl}/storage/v1/object/public/'
                                    '${AppConfig.bucketGympedia}/${_slug.text.trim()}.webp'
                                    '?v=$_imagenRev'),
                                ancho: 1080),
                            height: 160,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Padding(
                              padding: EdgeInsets.all(AppEspacio.sm),
                              child:
                                  Text('Imagen enlazada (sin vista previa)'),
                            ),
                          ),
                  ),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _ocupado ? null : _elegirImagen,
                      icon: const Icon(Icons.image_rounded),
                      label: Text(_tieneImagen
                          ? 'Cambiar imagen'
                          : 'Elegir imagen'),
                    ),
                    if (_tieneImagen) ...[
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: _ocupado ? null : _quitarImagen,
                        icon: const Icon(Icons.link_off_rounded),
                        label: const Text('Quitar'),
                      ),
                    ],
                  ],
                ),
                Text(
                  'La imagen se guarda en este teléfono y se sube al '
                  'publicar (ese paso sí necesita conexión).',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context)),
                ),
                // F3B-21 (1.48): la destructiva en su zona
                // separada al final del scroll, como en el
                // resto de editores de contenido.
                if (_hayPublicado)
                  ZonaDestructivaEditor(
                    hijos: [
                      ListTile(
                        leading: const Icon(
                            Icons.visibility_off_rounded,
                            color: AppColores.error),
                        title: const Text('Retirar artículo',
                            style: TextStyle(color: AppColores.error)),
                        subtitle: const Text(
                            'Deja de verse en la app de clientes al sincronizar.'),
                        onTap: _ocupado ? null : _retirar,
                      ),
                    ],
                  ),
              ],
            ),
          ),
          // F3B-21 (1.48): el pie fijo pasa por la
          // cáscara común de editores de contenido.
          PieFijoEditorContenido(
            child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _ocupado ? null : _guardarBorrador,
                      icon: const Icon(Icons.save_rounded),
                      label: const Text('Guardar borrador'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _ocupado ? null : _publicar,
                      icon: _ocupado
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.publish_rounded),
                      label: const Text('Publicar'),
                    ),
                  ),
                ],
              ),
          ),
        ],
      ),
    ),
    );
  }
}
