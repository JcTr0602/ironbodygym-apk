// lib/ui/guia_editor.dart
// Biblioteca / Guía (v47) — SOLO DUEÑO. Editor de fichas en el
// orden en que un entrenador piensa la ficha: identificación,
// músculos/silueta, esencial, vista rápida, dosificación, ejecutar,
// errores, seguridad, regresión, imagen. Trabaja SIEMPRE sobre un
// borrador local; Publicar encola la op guia_upsert_publicado (el
// servidor asigna revision, imagen_rev, nivel y equipoNombre) y
// actualiza el espejo de forma optimista. Antes de publicar se
// muestra la vista previa en modo sala (M4) con «Confirmar y
// publicar». Retirar encola guia_retirar.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../auth.dart';
import '../config.dart';
import '../guia_validacion.dart';
import '../localdb.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'foto_elegir.dart';
import 'diseno.dart';
import 'editor_contenido.dart';

class GuiaEditorScreen extends StatefulWidget {
  final Map<String, dynamic>? publicado;
  final Map<String, dynamic>? borrador;

  const GuiaEditorScreen({super.key, this.publicado, this.borrador});

  @override
  State<GuiaEditorScreen> createState() => _GuiaEditorScreenState();
}

class _GuiaEditorScreenState extends State<GuiaEditorScreen> {
  final _db = LocalDb.instance;
  final _titulo = TextEditingController();
  final _slug = TextEditingController();

  /// A10-06·j: el título de la AppBar vive en su propio
  /// ValueNotifier — teclear título/slug ya no reconstruye
  /// el editor entero, solo la barra.
  final ValueNotifier<String> _tituloBarra = ValueNotifier('Nueva ficha');

  String _textoTituloBarra() => _titulo.text.trim().isNotEmpty
      ? _titulo.text.trim()
      : (_slug.text.isEmpty ? 'Nueva ficha' : 'Ficha');

  void _refrescarTituloBarra() {
    final t = _textoTituloBarra();
    if (_tituloBarra.value != t) _tituloBarra.value = t;
  }
  final _sinonimoNuevo = TextEditingController();
  final _muscPrinc = TextEditingController();
  final _muscSec = TextEditingController();
  final _ajuste = TextEditingController();
  final _clave1 = TextEditingController();
  final _clave2 = TextEditingController();
  final _advertencia = TextEditingController();
  final _series = TextEditingController(text: '3');
  final _repeticiones = TextEditingController();
  final _descanso = TextEditingController();
  final _pesoInicial = TextEditingController();
  final _senalParada = TextEditingController();
  final _autoVerificacion = TextEditingController();
  final _regresion = TextEditingController();

  List<String> _sinonimos = [];
  // Colisión de slug (2026-11-07): si la ficha publicada
  // declara «idCanonico» (viaja con slug alias porque otra
  // ficha comparte su slug), se conserva tal cual en el
  // payload y en el borrador: reeditar la ficha no debe
  // perder su identidad exacta de Clientes.
  String _idCanonico = '';
  String? _equipoId;
  String _silueta = 'pecho';
  bool _esencial = false;
  bool _revisado = false;
  bool _tieneImagen = false;
  bool _imagenCambiada = false;
  String _imagenLocal = '';
  int _imagenRev = 0;
  int _baseRevision = 0;

  /// A10-25·j: UUID de la op de publicación en curso: se
  /// crea en el primer intento y se REUSA en los
  /// reintentos (queueOp es idempotente por UUID: un
  /// reintento con UUID nuevo duplicaba la op); se suelta
  /// solo al completar la cadena con éxito.
  String? _opUuidPublicar;
  bool _publicadoExiste = false;
  // G13-08 (1.39): ya existe un borrador guardado con el
  // slug actual (abierto desde un borrador o guardado en
  // esta sesión): el slug queda bloqueado, porque
  // cambiarlo crearía un SEGUNDO borrador duplicado.
  bool _borradorGuardado = false;
  // G13-08: la lectura de equipos/publicadas falló — se
  // dice como error con reintento, no como selector vacío
  // (la validación D7 juzgaría sobre una foto falsa).
  bool _falloEquipos = false;
  bool _ocupado = false;
  // (1.36 H-B4 136-946) progreso con nombre en el botón.
  bool _publicando = false;
  List<Map<String, dynamic>> _equipos = [];
  int _esenciales = 0;

  List<TextEditingController> _ejecutar = [];
  List<TextEditingController> _errores = [];

  @override
  void initState() {
    super.initState();
    _titulo.addListener(_refrescarTituloBarra);
    _slug.addListener(_refrescarTituloBarra);
    // Ronda 17 M3-H1: sin dueño no se inicializa el editor
    // (antes initState ya disparaba _cargarEquipos y _cargarDoc).
    if (!AuthService().isOwner) return;
    _cargarEquipos();
    final p = widget.publicado;
    final b = widget.borrador;
    Map<String, dynamic>? doc;
    var borradorCorrupto = false;
    if (b != null) {
      try {
        doc = Map<String, dynamic>.from(
            jsonDecode('${b['data']}') as Map);
      } catch (_) {
        doc = null;
        borradorCorrupto = true;
        // A10-26·j (1.50): el borrador corrupto se descarta
        // (el editor abre en blanco), pero se AVISA una vez
        // en lenguaje llano — antes se tragaba en silencio y
        // el dueño creía que su borrador «se había perdido».
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          mostrarSnack(context,
              'El borrador guardado estaba dañado y no se pudo '
              'abrir. Se descartó; puedes empezar la ficha de '
              'nuevo.',
              significado: SignificadoChip.alerta);
        });
      }
      _slug.text = '${b['slug']}';
      _borradorGuardado = true;
      _baseRevision = (b['base_revision'] as num?)?.toInt() ?? 0;
      _tieneImagen = b['tiene_imagen'] == 1 || b['tiene_imagen'] == true;
      _imagenCambiada =
          b['imagen_cambiada'] == 1 || b['imagen_cambiada'] == true;
      _imagenLocal = '${b['imagen_local'] ?? ''}';
      if (borradorCorrupto) {
        // 20×20 T3 · GG-01: «Se descartó» ahora es verdad
        // — la fila del borrador dañado se BORRA (y su
        // imagen local si la tenía): antes el aviso lo
        // decía pero el borrador seguía guardado y
        // reaparecía al reabrir. El slug queda tecleado
        // para que la ficha nueva nazca con el mismo.
        _borradorGuardado = false;
        _tieneImagen = false;
        _imagenCambiada = false;
        final slugCorrupto = '${b['slug']}';
        final imagenCorrupta = _imagenLocal;
        _imagenLocal = '';
        unawaited(() async {
          try {
            await _db.guiaEliminarBorrador(slugCorrupto);
            if (imagenCorrupta.isNotEmpty) {
              await _db.guiaBorrarImagenLocal(imagenCorrupta);
            }
          } catch (e) {
            AppLog.error('ui', 'guia_borrador_corrupto_fallo',
                d: '$e');
          }
        }());
      }
      if (p != null) {
        _imagenRev = (p['imagen_rev'] as num?)?.toInt() ?? 0;
        _publicadoExiste = true;
      }
    } else if (p != null) {
      doc = p;
      _slug.text = '${p['id']}';
      _baseRevision = (p['revision'] as num?)?.toInt() ?? 0;
      _imagenRev = (p['imagen_rev'] as num?)?.toInt() ?? 0;
      _tieneImagen = p['tiene_imagen'] == true || p['tiene_imagen'] == 1;
      _publicadoExiste = true;
    }
    if (doc != null) _cargarDoc(doc);
    if (_ejecutar.isEmpty) _ejecutar = [TextEditingController()];
    if (_errores.isEmpty) _errores = [TextEditingController()];
    // 1.22 GY-04: abierto desde un borrador sin la ficha
    // publicada a la vista: comprobar si lo publicado ya
    // avanzó más que la base y preguntar antes de seguir.
    if (b != null && p == null) {
      _revisarBorradorViejo();
    }
  }

  /// GY-04: si la revisión publicada supera la base del
  /// borrador cargado, pregunta si cargar lo publicado
  /// (descartando el borrador viejo) o seguir con él.
  Future<void> _revisarBorradorViejo() async {
    final slug = _slug.text.trim();
    if (slug.isEmpty) return;
    final pub = await _db.guiaPublicada(slug);
    if (pub == null || !mounted) return;
    final rev = (pub['revision'] as num?)?.toInt() ?? 0;
    if (rev <= _baseRevision) return;
    final usarPublicado = await preguntarCargarPublicadoAlAbrir(
        context, base: _baseRevision, rev: rev);
    if (usarPublicado != true || !mounted) return;
    final rutaVieja = _imagenLocal;
    setState(() {
      _cargarDoc(pub);
      _baseRevision = rev;
      _imagenRev = (pub['imagen_rev'] as num?)?.toInt() ?? 0;
      _tieneImagen =
          pub['tiene_imagen'] == true || pub['tiene_imagen'] == 1;
      _imagenCambiada = false;
      _imagenLocal = '';
      _publicadoExiste = true;
    });
    await _db.guiaEliminarBorrador(slug);
    await _db.setMeta('guia_en_cola_$slug', '');
    if (rutaVieja.isNotEmpty) {
      await _db.guiaBorrarImagenLocal(rutaVieja);
    }
  }

  Future<void> _cargarEquipos() async {
    // Ronda 17 M3-H1 (defensa en profundidad).
    if (!AuthService().isOwner) return;
    // G13-08: red de error propia — antes un fallo dejaba
    // el selector vacío indistinguible de «sin equipos».
    late final List<Map<String, dynamic>> eq;
    late final List<Map<String, dynamic>> pub;
    try {
      eq = await _db.guiaEquipos();
      pub = await _db.guiaPublicadas();
    } catch (e) {
      AppLog.error('ui', 'guia_equipos_fallo', d: '$e');
      if (mounted) setState(() => _falloEquipos = true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _falloEquipos = false;
      _equipos = eq;
      _esenciales = pub
          .where((p) => p['esencial'] == true || p['esencial'] == 1)
          .length;
      // Si el borrador trae un equipo ya inactivo, se conserva en
      // la lista para mostrarlo (la validación impedirá publicar).
      if (_equipoId != null &&
          !_equipos.any((e) => '${e['equipoId']}' == _equipoId)) {
        _equipos = [
          ..._equipos,
          {
            'equipoId': _equipoId,
            'equipoNombre': '$_equipoId (inactivo)',
            'activo': false,
          }
        ];
      }
    });
  }

  void _cargarDoc(Map<String, dynamic> d) {
    // Ronda 17 M3-H3: disponer los controladores previos antes
    // de reemplazar las listas (recarga desde _chequearObsoleto).
    for (final c in _ejecutar) {
      c.dispose();
    }
    for (final c in _errores) {
      c.dispose();
    }
    _titulo.text = '${d['titulo'] ?? ''}';
    if (_slug.text.isEmpty) _slug.text = '${d['id'] ?? ''}';
    _idCanonico = '${d['idCanonico'] ?? ''}';
    _sinonimos = [for (final s in (d['sinonimos'] as List?) ?? []) '$s'];
    _equipoId = '${d['equipoId'] ?? ''}';
    _silueta = '${d['siluetaId'] ?? 'pecho'}';
    // (1.36 H-B4 136-944) banderas del espejo normalizadas
    // como en el resto (true o 1): el espejo guarda enteros.
    _esencial = d['esencial'] == true || d['esencial'] == 1;
    _revisado = d['revisado_entrenador'] == true ||
        d['revisado_entrenador'] == 1;
    _muscPrinc.text = ((d['musculosPrincipales'] as List?) ?? []).join(', ');
    _muscSec.text = ((d['musculosSecundarios'] as List?) ?? []).join(', ');
    final vr = d['vistaRapida'] as Map?;
    if (vr != null) {
      _ajuste.text = '${vr['ajusteMaquina'] ?? ''}';
      final claves = (vr['claves'] as List?) ?? [];
      if (claves.isNotEmpty) _clave1.text = '${claves[0]}';
      if (claves.length > 1) _clave2.text = '${claves[1]}';
      _advertencia.text = '${vr['advertenciaClave'] ?? ''}';
    }
    final dos = d['dosificacion'] as Map?;
    if (dos != null) {
      _series.text = '${dos['series'] ?? 3}';
      _repeticiones.text = '${dos['repeticiones'] ?? ''}';
      _descanso.text = '${dos['descanso'] ?? ''}';
      _pesoInicial.text = '${dos['pesoInicial'] ?? ''}';
    }
    _ejecutar = [
      for (final s in (d['ejecutar'] as List?) ?? [])
        TextEditingController(text: '$s')
    ];
    _errores = [
      for (final s in (d['errores'] as List?) ?? [])
        TextEditingController(text: '$s')
    ];
    final seg = d['seguridad'] as Map?;
    if (seg != null) {
      _senalParada.text = '${seg['senalParada'] ?? ''}';
      _autoVerificacion.text = '${seg['autoVerificacion'] ?? ''}';
    }
    _regresion.text = '${d['regresion'] ?? ''}';
  }

  static String _slugDesdeTitulo(String titulo) {
    const mapa = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    var s = titulo.trim().toLowerCase();
    mapa.forEach((k, v) => s = s.replaceAll(k, v));
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    s = s.replaceAll(RegExp(r'-+'), '-');
    return s.replaceAll(RegExp(r'^-|-$'), '');
  }

  List<String> _listaDeTexto(String raw) => raw
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  Map<String, dynamic> _fichaActual() {
    final claves = [_clave1.text.trim(), _clave2.text.trim()]
        .where((e) => e.isNotEmpty)
        .toList();
    return {
      'id': _slug.text.trim(),
      if (_idCanonico.isNotEmpty) 'idCanonico': _idCanonico,
      'titulo': _titulo.text.trim(),
      'sinonimos': _sinonimos,
      'equipoId': _equipoId ?? '',
      'musculosPrincipales': _listaDeTexto(_muscPrinc.text),
      'musculosSecundarios': _listaDeTexto(_muscSec.text),
      'siluetaId': _silueta,
      'esencial': _esencial,
      'revisado_entrenador': _revisado,
      'vistaRapida': {
        'ajusteMaquina': _ajuste.text.trim(),
        'claves': claves,
        'advertenciaClave': _advertencia.text.trim(),
      },
      'dosificacion': {
        'series': int.tryParse(_series.text.trim()) ?? 0,
        'repeticiones': _repeticiones.text.trim(),
        'descanso': _descanso.text.trim(),
        'pesoInicial': _pesoInicial.text.trim(),
      },
      'ejecutar': [
        for (final c in _ejecutar) c.text.trim(),
      ].where((e) => e.isNotEmpty).toList(),
      'errores': [
        for (final c in _errores) c.text.trim(),
      ].where((e) => e.isNotEmpty).toList(),
      'seguridad': {
        'senalParada': _senalParada.text.trim(),
        'autoVerificacion': _autoVerificacion.text.trim(),
      },
      'regresion': _regresion.text.trim(),
      'tiene_imagen': _tieneImagen,
    };
  }

  Map<String, dynamic> _borradorActual() => {
        'slug': _slug.text.trim(),
        'data': jsonEncode(_fichaActual()),
        'equipoId': _equipoId ?? '',
        'esencial': _esencial ? 1 : 0,
        'tiene_imagen': _tieneImagen ? 1 : 0,
        'imagen_cambiada': _imagenCambiada ? 1 : 0,
        'imagen_local': _imagenLocal,
        'base_revision': _baseRevision,
        'actualizado_ts': isoHabana(ahoraHabana()),
      };

  void _aviso(String m) {
    if (!mounted) return;
    mostrarSnack(context, m);
  }

  Future<void> _guardarBorrador() async {
    // Ronda 17 M3-H1.
    if (!AuthService().isOwner) return;
    if (_slug.text.trim().isEmpty) {
      _slug.text = _slugDesdeTitulo(_titulo.text);
    }
    if (_slug.text.trim().isEmpty) {
      _aviso('Primero escribe el título para generar el identificador.');
      return;
    }
    // Yunque R5-M6-6: un fallo local de guardado avisaba
    // con el silencio (sin try): ahora con motivo.
    try {
      await _db.guiaGuardarBorrador(_borradorActual());
      // G13-08: desde el primer guardado el slug es la
      // identidad del borrador: queda bloqueado.
      if (mounted) setState(() => _borradorGuardado = true);
      // 1.22 GY-04: edición nueva guardada: fuera la marca de
      // «en cola de publicación».
      await _db.setMeta('guia_en_cola_${_slug.text.trim()}', '');
      _aviso('Borrador guardado en este teléfono.');
    } catch (e) {
      AppLog.error('ui', 'guia_borrador_fallo', d: '$e');
      _aviso('No se pudo guardar el borrador. Inténtalo de nuevo.');
    }
  }

  Future<bool> _chequearObsoleto() async {
    final actual = await _db.guiaPublicada(_slug.text.trim());
    if (actual == null) return true;
    final rev = (actual['revision'] as num?)?.toInt() ?? 0;
    if (rev <= _baseRevision) return true;
    if (!mounted) return false;
    final recargar = await preguntarRecargaAlPublicar(context,
        titulo: 'La ficha cambió', base: _baseRevision, rev: rev);
    if (recargar == true && mounted) {
      final doc = await _db.guiaPublicada(_slug.text.trim());
      if (doc != null) {
        // Ronda 17 M3-H2: la recarga también reemplaza el borrador
        // PERSISTIDO y borra la imagen local vieja (igual que
        // GympediaEditorScreen): si no, al salir sin guardar
        // reaparece el borrador obsoleto.
        final rutaVieja = _imagenLocal;
        setState(() {
          _cargarDoc(doc);
          _baseRevision = (doc['revision'] as num?)?.toInt() ?? 0;
          _imagenRev = (doc['imagen_rev'] as num?)?.toInt() ?? 0;
          _tieneImagen =
              doc['tiene_imagen'] == true || doc['tiene_imagen'] == 1;
          _imagenCambiada = false;
          _imagenLocal = '';
        });
        await _db.guiaEliminarBorrador(_slug.text.trim());
        if (rutaVieja.isNotEmpty) {
          await _db.guiaBorrarImagenLocal(rutaVieja);
        }
      }
    }
    return false;
  }

  Future<void> _publicar() async {
    // Ronda 17 M3-H1.
    if (!AuthService().isOwner) return;
    if (_ocupado) return;
    if (_slug.text.trim().isEmpty) {
      _slug.text = _slugDesdeTitulo(_titulo.text);
    }
    setState(() {
      _ocupado = true;
      _publicando = true;
    });
    var encolada = false;
    try {
      if (!await _chequearObsoleto()) return;
      final a = _fichaActual();
      final equipos = await _db.guiaEquipos();
      final vigentes = {
        for (final e in equipos)
          if (e['activo'] == true) '${e['equipoId']}',
      };
      final errores =
          GuiaValidacion.validar(a, equiposVigentes: vigentes);
      if (errores.isNotEmpty) {
        if (!mounted) return;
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
        return;
      }
      // D7: con 0 esenciales, la primera ficha DEBE ser esencial
      // (el servidor la rechazaría si no). Se avisa antes de la
      // vista previa para no quemar una op condenada.
      if (_esenciales == 0 && !_esencial) {
        if (!mounted) return;
        final marcar = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Aún no hay esenciales'),
            content: const Text(
                'La primera ficha de la Guía debe ser esencial. '
                '¿La marcas como esencial?'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Cancelar')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('Marcar como esencial')),
            ],
          ),
        );
        if (marcar == true) {
          setState(() => _esencial = true);
          // Argón P2#12-parte: la vista previa se construye con `a`
          // (tomado antes del setState); sin esto mostraba el mapa
          // viejo sin el chip Esencial (el payload sí salía bien).
          a['esencial'] = true;
        } else {
          return;
        }
      }
      // M4: vista previa en modo sala antes de publicar.
      if (!mounted) return;
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${a['titulo']}'),
          content: SingleChildScrollView(child: _vistaPrevia(a)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Seguir editando')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Confirmar y publicar')),
          ],
        ),
      );
      if (confirmar != true) return;
      final slug = '${a['id']}';
      if (_imagenCambiada && _tieneImagen && _imagenLocal.isNotEmpty) {
        // 1.23 (#9): la foto sube con el nombre de la revisión
        // que el servidor asignará si acepta la op (_imagenRev
        // publicada + 1, el mismo cálculo del espejo optimista
        // de abajo). Si la op se rechaza, ese objeto queda
        // huérfano y la imagen viva no cambia.
        if (!await _subirImagen(slug, _imagenRev + 1)) return;
      }
      // A10-25·j: payload y espejo optimista salen de la
      // INSTANTÁNEA CONFIRMADA `a` (la de la vista previa),
      // no de releer _fichaActual() tras los diálogos y la
      // subida de imagen: una relectura podía publicar un
      // contenido distinto del confirmado.
      final payload = Map<String, dynamic>.from(a)
        ..['base_revision'] = _baseRevision
        // Argón Guía HIGH 1 (1.19): sin esta llave el servidor
        // leía imagen_cambiada=false y no subía imagen_rev al
        // reemplazar una foto existente (tiene_imagen true→true).
        ..['imagen_cambiada'] = _imagenCambiada;
      await _db.queueOp(
        opUuid: _opUuidPublicar ??= const Uuid().v4(),
        tipo: 'guia_upsert_publicado',
        payload: payload,
      );
      encolada = true;
      final optimista = Map<String, dynamic>.from(a)
        ..['revision'] = _baseRevision + 1
        // Si la imagen cambió, el servidor subirá imagen_rev en 1
        // (mismo true→true con cambio, o cambio de tiene_imagen):
        // el espejo local refleja eso al instante en vez de
        // quedarse con la foto vieja cacheada en ?v=imagen_rev.
        ..['imagen_rev'] =
            _imagenCambiada ? _imagenRev + 1 : _imagenRev;
      await _db.upsertMirrorTexto('guia_fichas', slug, optimista, 0);
      final rutaSubida = _imagenLocal;
      _baseRevision = _baseRevision + 1;
      _imagenCambiada = false;
      _imagenLocal = '';
      await _db.guiaGuardarBorrador(_borradorActual());
      if (rutaSubida.isNotEmpty) {
        await _db.guiaBorrarImagenLocal(rutaSubida);
      }
      // 1.22 GY-03: sin imagen, el .webp del bucket YA NO se
      // borra al publicar (la op puede ser rechazada y lo
      // publicado quedaría sin imagen); con tiene_imagen=
      // false las apps dejan de mostrarla.
      // 1.22 GY-04: marca «en cola de publicación».
      await _db.setMeta('guia_en_cola_$slug', '1');
      // A10-25·j: cadena completa — el UUID se suelta.
      _opUuidPublicar = null;
      _aviso('Publicado. Se enviará al servidor al sincronizar.');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      // Yunque R5-M6-6: publicar encola y escribe en cadena;
      // un fallo local a mitad (BD bloqueada) era silencio
      // total, con el riesgo de re-publicar a ciegas y
      // encolar una segunda op condenada a obsoleta. El
      // fallo va a bitácora y el aviso nombra la causa.
      AppLog.error('ui', 'guia_publicar_fallo', d: '$e');
      // SL-10 G13-4: mensaje amable; la excepción queda
      // en bitácora, no en pantalla.
      // (1.36 H-B4 136-945) si la op YA quedó encolada, el
      // aviso lo dice: no fue «no se pudo publicar».
      _aviso(encolada
          ? 'La publicación quedó encolada y se enviará al '
              'sincronizar. No la publiques otra vez.'
          : 'No se pudo publicar. Inténtalo de nuevo.');
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _publicando = false;
        });
      }
    }
  }

  Widget _vistaPrevia(Map<String, dynamic> a) {
    final vr = a['vistaRapida'] as Map;
    final dos = a['dosificacion'] as Map;
    final seg = a['seguridad'] as Map;
    final nombreEquipo = _equipos
        .where((e) => '${e['equipoId']}' == '${a['equipoId']}')
        .map((e) => '${e['equipoNombre']}')
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Argón Guía BAJA: la vista previa no mostraba la
        // imagen; se añade la miniatura con el mismo criterio
        // del editor (local si cambió, remota con rev si no).
        if (_tieneImagen && _imagenLocal.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Image(
            image: providerFotoAcotada(FileImage(File(_imagenLocal)),
                ancho: 1080),
            height: 120,
            width: double.infinity,
            fit: BoxFit.cover),
          )
        else if (_tieneImagen && _publicadoExiste)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Image(
              // 1.23 (#9): URL versionada por imagen_rev.
              image: providerFotoAcotada(
                  NetworkImage(
                      AppConfig.urlImagenGuia(_slug.text.trim(), _imagenRev)),
                  ancho: 1080),
              height: 120,
              errorBuilder: (_, __, ___) =>
                  const Text('Sin vista previa de la imagen.'),
            ),
          ),
        Text(
            '${nombreEquipo ?? a['equipoId']} · '
            '${GuiaValidacion.nombreSilueta['${a['siluetaId']}'] ?? a['siluetaId']}',
            // 1.38 (DES-PR-02): token de la casa, no
            // Colors.grey fijo (ilegible en claro).
            style: TextStyle(
                color: AppColores.textoSecundario(context))),
        if (a['esencial'] == true)
          const Chip(
              label: Text('Esencial'),
              visualDensity: VisualDensity.compact),
        const SizedBox(height: 8),
        const Text('Ajuste de máquina',
            style: TextStyle(fontWeight: FontWeight.bold)),
        Text('${vr['ajusteMaquina']}'),
        const SizedBox(height: 8),
        const Text('Claves', style: TextStyle(fontWeight: FontWeight.bold)),
        for (final c in (vr['claves'] as List)) Text('• $c'),
        const SizedBox(height: 8),
        const Text('Advertencia',
            style: TextStyle(fontWeight: FontWeight.bold)),
        Text('${vr['advertenciaClave']}'),
        const SizedBox(height: 8),
        const Text('Dosificación',
            style: TextStyle(fontWeight: FontWeight.bold)),
        Text(
            '${dos['series']} series · ${dos['repeticiones']} · '
            'descanso ${dos['descanso']} · inicio ${dos['pesoInicial']}'),
        const SizedBox(height: 8),
        const Text('Ejecución',
            style: TextStyle(fontWeight: FontWeight.bold)),
        for (var i = 0; i < (a['ejecutar'] as List).length; i++)
          Text('${i + 1}. ${(a['ejecutar'] as List)[i]}'),
        const SizedBox(height: 8),
        const Text('Seguridad',
            style: TextStyle(fontWeight: FontWeight.bold)),
        Text('Parada: ${seg['senalParada']}'),
        Text('Verificación: ${seg['autoVerificacion']}'),
        // Argón Guía BAJA: los errores comunes de la ficha
        // tampoco salían en la vista previa.
        if ((a['errores'] as List?)?.isNotEmpty ?? false) ...[
          const SizedBox(height: 8),
          const Text('Errores comunes',
              style: TextStyle(fontWeight: FontWeight.bold)),
          for (final e in (a['errores'] as List)) Text('• $e'),
        ],
        if ('${a['regresion']}'.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Regresión',
              style: TextStyle(fontWeight: FontWeight.bold)),
          Text('${a['regresion']}'),
        ],
      ],
    );
  }

  Future<bool> _subirImagen(String slug, int revDestino) async {
    // Ronda 17 M3-H1: subir al bucket público es solo del dueño.
    if (!AuthService().isOwner) return false;
    try {
      final bytes = await File(_imagenLocal).readAsBytes();
      final token = AuthService().session?.accessToken ?? '';
      final r = await http
          .post(
            Uri.parse('${AppConfig.supabaseUrl}/storage/v1/object/'
                '${AppConfig.bucketGuia}/'
                '${AppConfig.objetoImagenGuia(slug, revDestino)}'),
            headers: {
              'apikey': AppConfig.anonKey,
              if (token.isNotEmpty) 'Authorization': 'Bearer $token',
              'Content-Type': 'image/webp',
              'x-upsert': 'true',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 60));
      if (r.statusCode == 200 || r.statusCode == 201) return true;
      _aviso('La subida de la imagen falló (HTTP ${r.statusCode}). '
          'No se publicó nada; revisa la conexión e inténtalo de nuevo.');
    } catch (_) {
      _aviso('La subida de la imagen falló. No se publicó nada; '
          'revisa la conexión e inténtalo de nuevo.');
    }
    return false;
  }

  Future<void> _elegirImagen() async {
    final slug = _slug.text.trim();
    if (!GuiaValidacion.slugValido(slug)) {
      _aviso('Primero define el identificador de la ficha.');
      return;
    }
    // Cierre §17 (×30): por la vía segura de la casa
    // (foto_elegir.dart) — try/catch con aviso visible,
    // recuperación con retrieveLostData y guarda
    // anti-doble-toque. Era un pickImage pelado.
    // A10-15·j: elegir + comprimir, compartido con
    // GymPedia (elegirYComprimirFotoContenido).
    final eleccion = await elegirYComprimirFotoContenido(context);
    if (eleccion.cancelada || !mounted) return;
    final bytes = eleccion.bytes;
    if (bytes == null) {
      _aviso('No se pudo procesar la imagen.');
      return;
    }
    setState(() => _ocupado = true);
    try {
      final rutaVieja = _imagenLocal;
      final ruta = await _db.guiaGuardarImagenLocal(slug, bytes);
      if (rutaVieja.isNotEmpty && rutaVieja != ruta) {
        await _db.guiaBorrarImagenLocal(rutaVieja);
      }
      setState(() {
        _imagenLocal = ruta;
        _tieneImagen = true;
        _imagenCambiada = true;
      });
    } catch (e) {
      // Yunque R4-M6-2: el post-pick (comprimir/guardar)
      // cerraba con try/finally sin catch: un throw era
      // silencio total y el editor creía que «no pasó
      // nada». Error ≠ silencio también aquí.
      _aviso('No se pudo procesar la imagen. '
          'Inténtalo de nuevo.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _quitarImagen() async {
    // (1.36 H-B4 136-945) quitar la imagen pide
    // confirmación: al publicar, la ficha queda sin foto.
    final confirmar = await DialogoApp.confirmar(
      context,
      titulo: 'Quitar la imagen',
      mensaje: 'Al publicar, la ficha quedará sin imagen. '
          'El borrador conserva todo lo demás.',
      aceptar: 'Quitar imagen',
      peligro: true,
    );
    if (confirmar != true || !mounted) return;
    // 20×20 T3 · G-01: el fichero local NO se borra al
    // quitar — solo se marca la ficha sin imagen
    // (_tieneImagen=false: ningún consumidor enseña ni
    // sube la foto sin esa marca) y la ruta queda en
    // _imagenLocal, persistida en el borrador. El
    // borrado del fichero ocurre SOLO al publicar (la
    // vía de rutaSubida de _publicar): si nunca se
    // publica, la foto local no se perdió.
    setState(() {
      _tieneImagen = false;
      _imagenCambiada = true;
    });
  }

  Future<void> _retirar() async {
    // Ronda 17 M3-H1.
    if (!AuthService().isOwner) return;
    if (!_publicadoExiste || _ocupado) return;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Retirar ficha'),
        content: const Text(
            'La ficha dejará de verse en la app de clientes. '
            'El borrador se conserva.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Retirar')),
        ],
      ),
    );
    if (confirmar != true) return;
    setState(() => _ocupado = true);
    // A10-29·j (1.50): «retirada/encolada» solo tras queueOp
    // correcto; si el fallo es POSTERIOR al encolado, la
    // retirada SÍ viajará y se dice así (no un falso «no se
    // pudo»); si queueOp falló, el elemento se mantiene con
    // error y reintento.
    var encolada = false;
    try {
      await _db.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'guia_retirar',
        payload: {
          'id': _slug.text.trim(),
          'base_revision': _baseRevision,
        },
      );
      encolada = true;
      await _db.guiaEliminarPublicada(_slug.text.trim());
      _aviso('Retirada. Se enviará al servidor al sincronizar.');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      // Yunque R5-M6-6: mismo silencio que en publicar.
      AppLog.error('ui', 'guia_retirar_fallo', d: '$e');
      if (encolada) {
        _aviso('La retirada quedó encolada y se enviará al '
            'sincronizar.');
        if (mounted) Navigator.of(context).pop(true);
      } else {
        _aviso('No se pudo retirar. Inténtalo de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Widget _campo(TextEditingController c, String etiqueta,
      {int maxLines = 1, String? ayuda, TextInputType? tipo}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: TextField(
        controller: c,
        // F2C-10 (1.48): el título de la AppBar se refresca
        // al escribir el título de la ficha — desde la
        // 1.49 (A10-06·j) por el listener de _tituloBarra,
        // sin setState sobre todo el editor.
        maxLines: maxLines,
        keyboardType: tipo,
        decoration: InputDecoration(
          labelText: etiqueta,
          helperText: ayuda,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _seccion(String titulo, List<Widget> hijos) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(titulo, style: AppTexto.subtitulo),
        const SizedBox(height: 8),
        ...hijos,
      ],
    );
  }

  Widget _listaEditable(String titulo, List<TextEditingController> items,
      void Function(List<TextEditingController>) onCambio, int maximo) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(titulo, style: AppTexto.subtitulo)),
            Text('${items.length}/$maximo',
                // 1.38 (DES-PR-02): token de la casa.
                style: TextStyle(
                    color: AppColores.textoSecundario(context))),
            IconButton(
              tooltip: 'Añadir',
              onPressed: items.length >= maximo
                  ? null
                  : () {
                      setState(() {
                        items.add(TextEditingController());
                        onCambio(items);
                      });
                    },
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          // onReorderItem ya trae el índice ajustado (sin el -1
          // manual del onReorder viejo).
          onReorderItem: (viejo, nuevo) {
            setState(() {
              final item = items.removeAt(viejo);
              items.insert(nuevo, item);
              onCambio(items);
            });
          },
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                // (1.36 H-B4 136-946) clave estable por
                // elemento: el propio controlador, no el
                // índice (que cambia al reordenar).
                key: ValueKey(items[i]),
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Row(
                  children: [
                    const Icon(Icons.drag_handle_rounded, color: Colors.grey),
                    const SizedBox(width: 4),
                    Expanded(
                      child: TextField(
                        controller: items[i],
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: '${i + 1}',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Quitar',
                      onPressed: items.length <= 1
                          ? null
                          : () {
                              setState(() {
                                // Ronda 17 M3-H3: liberar el
                                // controlador antes de quitarlo.
                                items[i].dispose();
                                items.removeAt(i);
                                onCambio(items);
                              });
                            },
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Ficha'),
        body: const Center(
            child: Text('Solo el dueño administra la Biblioteca.')),
      );
    }
    // G13-08: también bloqueado tras guardar el primer
    // borrador (antes solo tras publicar: una ficha nueva
    // podía cambiar el slug y duplicar borradores).
    final slugBloqueado =
        _publicadoExiste || _baseRevision > 0 || _borradorGuardado;
    return Scaffold(
      // SL-10 G13-8: el título de la ficha que se corrige,
      // no su slug técnico — ahora tras ValueListenableBuilder
      // (A10-06·j) para no reconstruir el cuerpo por tecla.
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ValueListenableBuilder<String>(
          valueListenable: _tituloBarra,
          builder: (ctx, titulo, _) => appBarIron( titulo),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _seccion('Identificación', [
            _campo(_titulo, 'Título'),
            TextField(
              controller: _slug,
              readOnly: slugBloqueado,
              decoration: InputDecoration(
                // F2C-10 (1.48): sin anglicismo técnico.
                labelText: 'Identificador',
                helperText: slugBloqueado
                    ? 'Bloqueado: es la identidad de esta ficha (no se puede cambiar).'
                    : 'Se genera desde el título: minúsculas y guiones.',
                border: const OutlineInputBorder(),
              ),
              // A10-06·j: sin onChanged — el listener de
              // _slug alimenta _tituloBarra.
            ),
            const SizedBox(height: 12),
            // G13-08: el fallo de lectura de equipos se dice
            // como error con reintento, no como selector vacío.
            if (_falloEquipos) ...[
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'No se pudieron cargar los equipos. '
                      'Sin esa lista no se puede elegir equipo '
                      'ni validar la ficha.',
                      style: AppTexto.secundario,
                    ),
                  ),
                  TextButton(
                    onPressed: _cargarEquipos,
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            SelectorIronForm<String>(
              // valorInicial + clave por valor: si el borrador se
              // recarga (obsoleto), el campo se reconstruye con el
              // nuevo valor en vez de quedarse con el viejo.
              key: ValueKey('equipo_${_equipoId ?? ''}'),
              valorInicial:
                  _equipos.any((e) => '${e['equipoId']}' == _equipoId)
                      ? _equipoId
                      : null,
              etiqueta: 'Equipo (nunca texto libre)',
              opciones: [
                for (final e in _equipos)
                  OpcionSelector(
                      '${e['equipoId']}', '${e['equipoNombre']}'),
              ],
              alCambiar: (v) => setState(() => _equipoId = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sinonimoNuevo,
                    decoration: const InputDecoration(
                      labelText: 'Sinónimo (máx. 6)',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _agregarSinonimo(),
                  ),
                ),
                IconButton(
                  tooltip: 'Añadir sinónimo',
                  onPressed: _agregarSinonimo,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
            if (_sinonimos.isNotEmpty)
              Wrap(
                spacing: 6,
                children: [
                  for (final s in _sinonimos)
                    Chip(
                      label: Text(s),
                      onDeleted: () =>
                          setState(() => _sinonimos.remove(s)),
                    ),
                ],
              ),
          ]),
          _seccion('Músculos y silueta', [
            _campo(_muscPrinc, 'Músculos principales',
                ayuda: 'Separados por comas (1–6).'),
            _campo(_muscSec, 'Músculos secundarios',
                ayuda: 'Separados por comas (0–6).'),
            SelectorIronForm<String>(
              key: ValueKey('silueta_$_silueta'),
              valorInicial: GuiaValidacion.siluetas.contains(_silueta)
                  ? _silueta
                  : null,
              etiqueta: 'Silueta',
              opciones: [
                for (final s in GuiaValidacion.siluetas)
                  OpcionSelector(
                      s, GuiaValidacion.nombreSilueta[s] ?? s),
              ],
              alCambiar: (v) => setState(() => _silueta = v ?? 'pecho'),
            ),
          ]),
          _seccion('Esencial', [
            SwitchListTile(
              title: const Text('Ficha esencial'),
              value: _esencial,
              onChanged: (v) => setState(() => _esencial = v),
            ),
            Text(
              '$_esenciales esenciales publicados '
              '(recomendado 4–7; el aviso no bloquea).',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
            SwitchListTile(
              title: const Text('Revisado por entrenador'),
              value: _revisado,
              onChanged: (v) => setState(() => _revisado = v),
            ),
          ]),
          _seccion('Vista rápida', [
            _campo(_ajuste, 'Ajuste de máquina', maxLines: 3),
            _campo(_clave1, 'Clave 1'),
            _campo(_clave2, 'Clave 2 (opcional)'),
            _campo(_advertencia, 'Advertencia clave', maxLines: 3),
          ]),
          _seccion('Dosificación', [
            _campo(_series, 'Series (1–10)',
                tipo: TextInputType.number),
            _campo(_repeticiones, 'Repeticiones'),
            _campo(_descanso, 'Descanso'),
            _campo(_pesoInicial, 'Peso inicial'),
          ]),
          _listaEditable(
              'Ejecutar', _ejecutar, (l) => _ejecutar = l, 12),
          _listaEditable(
              'Errores', _errores, (l) => _errores = l, 12),
          _seccion('Seguridad', [
            _campo(_senalParada, 'Señal de parada', maxLines: 3),
            _campo(_autoVerificacion, 'Auto-verificación', maxLines: 3),
          ]),
          _seccion('Regresión', [
            _campo(_regresion, 'Regresión (si queda vacía, se avisa)',
                maxLines: 2),
            // A10-27·j (SOL): el aviso depende del texto de
            // _regresion leído en build, pero _campo no
            // reconstruye al teclear: el aviso quedaba
            // congelado (visible con texto, u oculto sin él)
            // hasta que otra cosa repintara la pantalla. Se
            // ata al propio controlador, sin rebuild global.
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _regresion,
              builder: (_, v, __) => v.text.trim().isEmpty
                  ? Text(
                      'Aviso: sin regresión, la ficha queda incompleta '
                      'para quien no pueda con la versión completa.',
                      // 1.23 (Delta Argón 6ª): naranja de la casa
                      // adaptativo en vez de Colors.orange.
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoNaranja(context)),
                    )
                  : const SizedBox.shrink(),
            ),
          ]),
          _seccion('Imagen (1 por ficha)', [
            if (_tieneImagen && _imagenLocal.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Image(
                    image: providerFotoAcotada(
                        FileImage(File(_imagenLocal)), ancho: 1080),
                    height: 160,
                    width: double.infinity,
                    fit: BoxFit.cover),
              )
            else if (_tieneImagen && _publicadoExiste)
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Image(
                  // Argón P2#14 pedía reventar la caché tras
                  // republicar: con el nombre versionado por
                  // imagen_rev (1.23 #9) cada revisión es un
                  // objeto distinto y la caché se invalida sola.
                  image: providerFotoAcotada(
                      NetworkImage(AppConfig.urlImagenGuia(
                          _slug.text.trim(), _imagenRev)),
                      ancho: 1080),
                  height: 160,
                  errorBuilder: (_, __, ___) =>
                      const Text('Sin vista previa de la imagen.'),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _ocupado ? null : _elegirImagen,
                    icon: const Icon(Icons.image_rounded),
                    label: const Text('Elegir imagen'),
                  ),
                ),
                if (_tieneImagen) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _ocupado ? null : _quitarImagen,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Quitar imagen'),
                    ),
                  ),
                ],
              ],
            ),
            Text(
              'La imagen solo se sube al publicar; un borrador '
              'nunca altera la imagen ya publicada.',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
          ]),
          // F3B-21 (1.48): la destructiva vive al final
          // del scroll, en su zona separada; Guardar y
          // Publicar van FIJOS al pie (bottomNavigationBar
          // con la cáscara común de editores).
          if (_publicadoExiste)
            ZonaDestructivaEditor(
              hijos: [
                OutlinedButton.icon(
                  onPressed: _ocupado ? null : _retirar,
                  icon: const Icon(Icons.visibility_off_rounded),
                  label: const Text('Retirar ficha'),
                ),
              ],
            ),
        ],
      ),
      bottomNavigationBar: PieFijoEditorContenido(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: _ocupado ? null : _guardarBorrador,
              icon: const Icon(Icons.save_rounded),
              label: const Text('Guardar borrador'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _ocupado ? null : _publicar,
              icon: _publicando
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.publish_rounded),
              label: Text(_publicando
                  ? 'Publicando…'
                  : 'Publicar (con vista previa)'),
            ),
          ],
        ),
      ),
    );
  }

  void _agregarSinonimo() {
    final s = _sinonimoNuevo.text.trim();
    if (s.isEmpty) return;
    if (_sinonimos.length >= 6) {
      _aviso('Como máximo 6 sinónimos.');
      return;
    }
    if (_sinonimos.contains(s)) {
      _aviso('Sinónimo repetido.');
      return;
    }
    setState(() {
      _sinonimos.add(s);
      _sinonimoNuevo.clear();
    });
  }

  @override
  void dispose() {
    _tituloBarra.dispose();
    _titulo.dispose();
    _slug.dispose();
    _sinonimoNuevo.dispose();
    _muscPrinc.dispose();
    _muscSec.dispose();
    _ajuste.dispose();
    _clave1.dispose();
    _clave2.dispose();
    _advertencia.dispose();
    _series.dispose();
    _repeticiones.dispose();
    _descanso.dispose();
    _pesoInicial.dispose();
    _senalParada.dispose();
    _autoVerificacion.dispose();
    _regresion.dispose();
    for (final c in _ejecutar) {
      c.dispose();
    }
    for (final c in _errores) {
      c.dispose();
    }
    super.dispose();
  }
}
