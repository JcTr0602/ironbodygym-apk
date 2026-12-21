// lib/ui/guia_lista.dart
// Biblioteca / Guía (v47) — SOLO DUEÑO. Lista de fichas agrupada
// POR EQUIPO en orden canónico, con borradores locales, buscador,
// botón de publicar todos los borradores válidos y actividad
// reciente de este teléfono. Publicar/retirar viaja como op por
// la cola de sync; el espejo se actualiza optimista y el pull lo
// confirma (mismo patrón que GymPedia).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../anuncios_admin.dart';
import '../auth.dart';
import '../config.dart';
import '../guia_validacion.dart';
import '../localdb.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'guia_editor.dart';
import 'guia_equipos.dart';
import 'componentes.dart';
import 'skeleton.dart';
import '../app_log.dart';

/// 1.22 GY-05 (PURO): esenciales que quedarían tras publicar
/// [candidatosDoc], fusionando POR SLUG sobre [publicadas]:
/// un candidato que edita una ficha ya publicada la REEMPLAZA
/// (antes sumaba: la publicada esencial + el mismo borrador
/// contaban dos veces y la regla D7 se evaluaba mal), y el
/// flag esencial se lee del DOCUMENTO del borrador
/// (_docBorrador), no de la fila cruda.
/// G13-05 (1.39, PURO): el lote de publicación encola las
/// fichas ESENCIALES primero. En el primer lote, una no
/// esencial que llegaba antes que la esencial que la
/// sostiene rebotaba en el servidor por la regla D7 con
/// el espejo local ya marcado. Orden estable: dentro de
/// cada grupo se conserva el orden original.
List<T> ordenarEsencialesPrimero<T>(
    List<T> items, bool Function(T) esEsencial) {
  return [
    for (final e in items)
      if (esEsencial(e)) e,
    for (final e in items)
      if (!esEsencial(e)) e,
  ];
}

/// 1.50 (A10-22·k): LA fuente única del flag esencial de
/// la Guía — el flag PERSISTIDO (true o 1), leído por la
/// misma función al mostrar y al publicar en lote. Antes
/// vivía dos veces (local en esencialesTrasPublicar y
/// copia _esEsencial en la pantalla): dos copias idénticas
/// hoy, una divergencia mañana.
bool flagEsencialGuia(Object? v) => v == true || v == 1;

/// A10-24·k (1.50, PURO): un borrador cuyo documento no se
/// pudo decodificar está DAÑADO — se marca con esta clave al
/// decodificar, para mostrarlo como dañado/no disponible y
/// no disfrazado de «ficha sin título».
const kDocBorradorDanado = '__danado';
bool docBorradorDanado(Map<String, dynamic> doc) =>
    doc[kDocBorradorDanado] == true;

int esencialesTrasPublicar({
  required List<Map<String, dynamic>> publicadas,
  required List<Map<String, dynamic>> candidatosDoc,
}) {
  final porSlug = <String, bool>{
    for (final p in publicadas) '${p['id']}': flagEsencialGuia(p['esencial']),
  };
  for (final doc in candidatosDoc) {
    porSlug['${doc['id']}'] = flagEsencialGuia(doc['esencial']);
  }
  return porSlug.values.where((e) => e).length;
}

/// 1.25 T111: agrupa las fichas por equipo en el orden
/// canónico dado; las de un equipo ya no vigente caen
/// en «Otros». Lo usan la lista agrupada y la portada
/// de conteos (la misma agrupación, una sola cara).
Map<String, List<Map<String, dynamic>>> agruparFichasPorEquipo(
    List<Map<String, dynamic>> fichas, List<String> equiposOrden) {
  final porGrupo = <String, List<Map<String, dynamic>>>{};
  for (final p in fichas) {
    final eq = '${p['equipoId'] ?? ''}';
    final clave = equiposOrden.contains(eq) ? eq : 'Otros';
    (porGrupo[clave] ??= []).add(p);
  }
  return porGrupo;
}

class GuiaScreen extends StatefulWidget {
  const GuiaScreen({super.key});

  @override
  State<GuiaScreen> createState() => _GuiaScreenState();
}

class _GuiaScreenState extends State<GuiaScreen> {
  final _db = LocalDb.instance;
  List<Map<String, dynamic>> _publicadas = [];
  List<Map<String, dynamic>> _borradores = [];
  List<Map<String, dynamic>> _equipos = [];
  List<Map<String, dynamic>> _actividad = [];
  bool _cargando = true;
  bool _sincronizando = false;
  bool _publicandoLote = false;
  bool _soloEsenciales = false;
  String _busqueda = '';
  // 1.25 T111: el buscador usa el CampoTexto compartido
  // con GymPedia (una sola cara), con su controlador.
  final _busquedaCtrl = TextEditingController();

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  void _limpiarBusqueda() {
    _busquedaCtrl.clear();
    setState(() {
      _busqueda = '';
      _soloEsenciales = false;
      _grupoFiltro = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// 1.22 GY-04: slugs de borradores ya publicados desde
  /// este teléfono cuya op sigue en cola (marca en meta
  /// `guia_en_cola_<slug>`, la pone el editor/lote al publicar
  /// y la quita una nueva edición guardada).
  Set<String> _enCola = {};

  bool _falloCarga = false;

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // G13-02 (1.39): el resultado (fallo o éxito) entra en
    // setState SIEMPRE, no solo en la primera carga: antes
    // «Reintentar» tras un fallo inicial cargaba bien pero
    // la pantalla seguía en «No se pudo cargar» porque
    // _falloCarga se limpiaba fuera de setState y el
    // finally solo repintaba si _cargando seguía en pie.
    var fallo = false;
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // (1.36 H-B4 136-948) y se VE: error con reintento,
      // no una lista vacía que parece «sin fichas».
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
    // 1.22 GY-02: sin dueño no se carga nada (defensa en
    // profundidad; build ya lo bloquea visualmente).
    if (!AuthService().isOwner) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    // A10-03·k: las cinco lecturas locales son
    // independientes — en paralelo, mismo orden de uso.
    final lecturas = await Future.wait<Object?>([
      _db.guiaPublicadas(),
      _db.guiaBorradores(),
      _db.guiaEquipos(),
      _db.opsRecientesBiblioteca(),
      _db.metasConPrefijo('guia_en_cola_'),
    ]);
    final pub = lecturas[0] as List<Map<String, dynamic>>;
    final bor = lecturas[1] as List<Map<String, dynamic>>;
    final eq = lecturas[2] as List<Map<String, dynamic>>;
    final act = lecturas[3] as List<Map<String, dynamic>>;
    final marcas = lecturas[4] as List<String>;
    // Panel Pieza 7: la marca se AUTOLIMPIA al cargar si el
    // borrador ya no existe o su op ya se resolvió (aplicada
    // o rechazada): sin esto quedaba pegada para siempre y
    // el lote excluía el slug eternamente.
    // A10-03·k: la limpieza de marcas también va en
    // paralelo (cada marca es independiente); el conjunto
    // resultante es el mismo.
    final slugsBorrador = {for (final b in bor) '${b['slug']}'};
    final limpieza = await Future.wait<bool>([
      for (final k in marcas)
        if (k.isEmpty)
          Future.value(false)
        else if (slugsBorrador.contains(k.substring('guia_en_cola_'.length)))
          _db.upsertBibliotecaEnCola(k.substring('guia_en_cola_'.length))
        else
          _db.setMeta(k, '').then((_) => false),
    ]);
    final enCola = <String>{};
    for (var i = 0; i < marcas.length; i++) {
      final k = marcas[i];
      if (k.isEmpty) continue;
      final slug = k.substring('guia_en_cola_'.length);
      if (!slugsBorrador.contains(slug)) {
        continue; // su meta ya se limpió en el lote paralelo
      }
      if (limpieza[i]) {
        enCola.add(slug);
      } else {
        await _db.setMeta(k, '');
      }
    }
    if (!mounted) return;
    // 1.49 (A10-01·k): derivados calculados UNA vez por
    // carga — antes cada rebuild (y cada tecla del
    // buscador) re-decodificaba los JSON de borrador,
    // recreaba el Set de equipos por ficha en _grupoDe,
    // escaneaba _equipos por nombre y re-normalizaba los
    // textos de búsqueda de cada ficha. Mismos resultados:
    // los derivados salen de las mismas filas cargadas.
    final docPorSlug = <String, Map<String, dynamic>>{
      for (final b in bor) '${b['slug']}': _decodificarDocBorrador(b),
    };
    // Como _nombreEquipo: gana la PRIMERA fila del equipo.
    final nombrePorEquipo = <String, String>{};
    for (final e in eq) {
      nombrePorEquipo.putIfAbsent(
          '${e['equipoId']}', () => '${e['equipoNombre']}');
    }
    final activos = <String>{
      for (final e in eq)
        if (e['activo'] == true) '${e['equipoId']}',
    };
    List<String> normDe(Map<String, dynamic> ficha) => [
          _sinAcentos('${ficha['titulo'] ?? ''}'),
          _sinAcentos(
              nombrePorEquipo['${ficha['equipoId'] ?? ''}'] ??
                  '${ficha['equipoId'] ?? ''}'),
          _sinAcentos(
              ((ficha['musculosPrincipales'] as List?) ?? []).join(' ')),
          _sinAcentos(((ficha['sinonimos'] as List?) ?? []).join(' ')),
        ];
    final normBusqueda = <Map<String, dynamic>, List<String>>{
      for (final p in pub) p: normDe(p),
      for (final b in bor) docPorSlug['${b['slug']}']!: normDe(docPorSlug['${b['slug']}']!),
    };
    setState(() {
      _publicadas = pub;
      _borradores = bor;
      _equipos = eq;
      _actividad = act;
      _enCola = enCola;
      _docPorSlug = docPorSlug;
      _nombrePorEquipoId = nombrePorEquipo;
      _equiposActivos = activos;
      _normBusqueda = normBusqueda;
      _cargando = false;
    });
  }

  /// 1.49 (A10-01·k): derivados de la última carga (ver
  /// _cargarDatos). Vacíos hasta la primera carga.
  Map<String, Map<String, dynamic>> _docPorSlug = {};
  Map<String, String> _nombrePorEquipoId = {};
  Set<String> _equiposActivos = {};
  Map<Map<String, dynamic>, List<String>> _normBusqueda = {};

  Future<void> _sincronizar() async {
    // A10-17·k: la sync también se bloquea durante el
    // lote (misma razón que el editor).
    if (_sincronizando || _publicandoLote) return;
    setState(() => _sincronizando = true);
    // 1.22 GY-06: snack honesto — «actualizada» solo si el
    // ciclo corrió; si no, se dice que manda el catálogo local.
    var corrio = false;
    try {
      // P-7: con datos frescos manda el catálogo local
      // (regla de Jc) y el aviso de éxito cubre la
      // relectura; viejos → el alcance baja primero.
      corrio = await SyncEngine.instance.datosFrescos() ||
          await SyncEngine.instance.sincronizarScope('guia');
    } catch (e) {
      // A10-23·k: el fallo de sync no se traga en silencio.
      AppLog.error('ui', 'guia_sincronizar_fallo', d: '$e');
    }
    await _cargar();
    if (!mounted) return;
    setState(() => _sincronizando = false);
    // G13-02: «actualizada» solo si el ciclo corrió Y la
    // recarga posterior también salió bien.
    if (corrio && !_falloCarga) {
      mostrarSnack(context, 'Guía actualizada',
          significado: SignificadoChip.exito);
    } else if (corrio) {
      mostrarSnack(context,
          'Se sincronizó, pero no se pudo recargar la lista: se muestra lo que había.');
    } else {
      mostrarSnack(context, 'Sin conexión: catálogo local');
    }
  }

  Map<String, dynamic>? _publicadaDe(String slug) {
    for (final p in _publicadas) {
      if ('${p['id']}' == slug) return p;
    }
    return null;
  }

  bool _obsoleto(Map<String, dynamic> borrador) {
    final pub = _publicadaDe('${borrador['slug']}');
    if (pub == null) return false;
    final revPub = (pub['revision'] as num?)?.toInt() ?? 0;
    final base = (borrador['base_revision'] as num?)?.toInt() ?? 0;
    return revPub > base;
  }

  // A10-01·k: el conjunto se calcula una vez por carga
  // (antes se recreaba en cada acceso y por ficha).
  Set<String> get _equiposVigentes => _equiposActivos;

  /// 1.25 T111: la miniatura de la ficha, con la misma
  /// cara que la de GymPedia (48 px, foto pública de la
  /// revisión vigente); sin imagen, el punto de color en
  /// una caja del mismo tamaño para que las filas
  /// queden alineadas.
  Widget _miniaturaFicha(Map<String, dynamic> p) {
    final tieneImagen =
        p['tiene_imagen'] == true || p['tiene_imagen'] == 1;
    // F2C-11 (1.48): la marca de esencial usa la MISMA
    // regla que el conteo y el filtro (`1` y `true`): una
    // ficha esencial con flag numérico ya no pierde su
    // marca en la fila.
    final colorPunto = flagEsencialGuia(p['esencial'])
        ? AppColores.naranja
        : AppColores.textoSecundario(context);
    if (!tieneImagen) {
      return Container(
        width: 48,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          border: Border.all(color: AppColores.borde(context)),
        ),
        child: Icon(Icons.circle_rounded, size: 14, color: colorPunto),
      );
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
          image: providerFotoAcotada(
              NetworkImage(AppConfig.urlImagenGuia(slug, rev)),
              ancho: 288),
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          loadingBuilder: (_, hijo, progreso) => progreso == null
              ? hijo
              : Container(
                  color: AppColores.borde(context).withValues(alpha: 0.3),
                  child: Icon(Icons.menu_book_rounded,
                      size: 20,
                      color: AppColores.textoSecundario(context)),
                ),
          errorBuilder: (_, __, ___) => Center(
              child:
                  Icon(Icons.circle_rounded, size: 14, color: colorPunto)),
        ),
      ),
    );
  }

  String _nombreEquipo(String equipoId) {
    // A10-01·k: mapa calculado en la carga (primera fila
    // del equipo, como el barrido de antes).
    return _nombrePorEquipoId[equipoId] ?? equipoId;
  }

  // 1.50 (A10-10·k): plegado de búsqueda = el canónico
  // de la app (plegarTextoBusqueda).
  static String _sinAcentos(String s) => plegarTextoBusqueda(s);

  // (1.36 H-B4 136-949) filtro por GRUPO (equipo activo u
  // «Otros» = equipos inactivos/desconocidos), separado del
  // buscador de texto: el chip «Otros» ya no teclea «Otros»
  // en el buscador (eso solo encontraba fichas con la
  // palabra «otros» en el título).
  String? _grupoFiltro;

  // 1.50 (A10-22·k): la copia local _esEsencial se BORRA —
  // la fuente ÚNICA del flag esencial es el flag
  // persistido leído por `flagEsencialGuia` (arriba), la
  // misma al mostrar y al publicar en lote.

  String _grupoDe(Map<String, dynamic> ficha) {
    final eq = '${ficha['equipoId'] ?? ''}';
    // A10-01·k: conjunto cacheado en la carga.
    return _equiposActivos.contains(eq) ? eq : 'Otros';
  }

  bool _coincideBusqueda(Map<String, dynamic> ficha) {
    if (_busqueda.trim().isEmpty) return true;
    final q = _sinAcentos(_busqueda.trim());
    // A10-01·k: textos normalizados precalculados en la
    // carga; si la ficha no está en el mapa (no vino de
    // las listas cargadas), se normaliza al momento como
    // antes.
    final norm = _normBusqueda[ficha] ??
        [
          _sinAcentos('${ficha['titulo'] ?? ''}'),
          _sinAcentos(_nombreEquipo('${ficha['equipoId'] ?? ''}')),
          _sinAcentos(
              ((ficha['musculosPrincipales'] as List?) ?? []).join(' ')),
          _sinAcentos(((ficha['sinonimos'] as List?) ?? []).join(' ')),
        ];
    return norm[0].contains(q) ||
        norm[1].contains(q) ||
        norm[2].contains(q) ||
        norm[3].contains(q);
  }

  Map<String, dynamic> _docBorrador(Map<String, dynamic> b) {
    // A10-01·k: documento decodificado una vez en la
    // carga; la decodificación al momento queda como
    // red para un borrador fuera de la lista cargada.
    return _docPorSlug['${b['slug']}'] ?? _decodificarDocBorrador(b);
  }

  Map<String, dynamic> _decodificarDocBorrador(Map<String, dynamic> b) {
    try {
      final m = Map<String, dynamic>.from(
          jsonDecode('${b['data']}') as Map);
      m['id'] = '${b['slug']}';
      return m;
    } catch (_) {
      // A10-24·k: corrupto ≠ sin título: se marca dañado y el
      // original se CONSERVA hasta que el usuario decida
      // (descartarlo o empezar uno nuevo, de forma explícita).
      return {'id': '${b['slug']}', 'titulo': '', kDocBorradorDanado: true};
    }
  }

  Future<void> _abrirEditor(
      {Map<String, dynamic>? publicado,
      Map<String, dynamic>? borrador}) async {
    // 1.50 (A10-17·k): durante _publicarLote el editor NO
    // se abre — el lote está encolando los borradores y
    // una edición concurrente podría sobrescribir lo que
    // el lote acaba de publicar. Aviso breve y vuelta; al
    // terminar el lote, la edición se reactiva sola.
    if (_publicandoLote) {
      if (mounted) {
        mostrarSnack(context,
            'Espera a que termine la publicación en lote '
            'para editar.');
      }
      return;
    }
    await Navigator.of(context).push(RutaIron(
      builder: (_) => GuiaEditorScreen(
        publicado: publicado,
        borrador: borrador,
      ),
    ));
    await _cargar();
  }

  /// SL-10 G13-4: el nombre VISIBLE de un borrador en
  /// los listados del lote — su título, nunca el slug.
  String _nombreBorrador(Map<String, dynamic> b) {
    final doc = _docBorrador(b);
    if (docBorradorDanado(doc)) return 'Borrador dañado';
    final t = '${doc['titulo'] ?? ''}'.trim();
    return t.isEmpty ? 'Ficha sin título' : t;
  }

  /// A10-24·k: el borrador dañado NO se abre en el editor ni
  /// se borra solo: se explica y el usuario elige descartarlo
  /// o empezar uno nuevo; el original queda hasta entonces.
  Future<void> _mostrarBorradorDanado(Map<String, dynamic> b) async {
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Borrador dañado'),
        content: const Text(
            'Este borrador no se pudo leer y no está disponible. '
            'Se conserva tal cual hasta que decidas: puedes '
            'descartarlo o empezar un borrador nuevo.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('conservar'),
            child: const Text('Conservar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('nuevo'),
            child: const Text('Empezar uno nuevo'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('descartar'),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (accion == 'descartar') {
      await _db.guiaEliminarBorrador('${b['slug']}');
      await _cargar();
      if (!mounted) return;
      // 20×20 T3 · GL-05: descartar el borrador dañado
      // sale con Deshacer en el aviso — antes se borraba
      // definitivamente al momento, sin vuelta atrás.
      mostrarSnackControladoEnMessenger(
        ScaffoldMessenger.of(context),
        'Borrador dañado descartado',
        accion: 'Deshacer',
        alAccion: () async {
          await _db.guiaGuardarBorrador(
              Map<String, dynamic>.from(b));
          if (mounted) await _cargar();
        },
      );
    } else if (accion == 'nuevo') {
      await _abrirEditor();
    }
  }

  /// A10-11·k (LIM): la evaluación de UN borrador para el
  /// lote (en cola de publicación / obsoleto / validación)
  /// vive UNA sola vez: el pre-paso y el bucle de encolado
  /// de [_publicarLote] la llevaban copiada. Devuelve el
  /// motivo de exclusión (null = candidato) y el documento
  /// ya decodificado; [varianteObsoleto] conserva la
  /// redacción propia de cada bucle («obsoleto» en el
  /// pre-paso, «borrador obsoleto» al encolar).
  ({String? motivo, Map<String, dynamic> doc}) _evaluarParaLote(
      Map<String, dynamic> b,
      {required bool varianteObsoleto}) {
    // 1.22 GY-04: ya publicado desde este teléfono (op en
    // cola): no se vuelve a encolar.
    if (_enCola.contains('${b['slug']}')) {
      return (
        motivo:
            '${_nombreBorrador(b)}: ya está en cola de publicación.',
        doc: _docBorrador(b),
      );
    }
    if (_obsoleto(b)) {
      return (
        motivo: '${_nombreBorrador(b)}: '
            '${varianteObsoleto ? 'borrador obsoleto' : 'obsoleto'} '
            '(hay una versión publicada más reciente).',
        doc: _docBorrador(b),
      );
    }
    final doc = _docBorrador(b);
    final errores =
        GuiaValidacion.validar(doc, equiposVigentes: _equiposVigentes);
    if (errores.isNotEmpty) {
      return (motivo: '${_nombreBorrador(b)}: ${errores.first}', doc: doc);
    }
    return (motivo: null, doc: doc);
  }

  Future<void> _publicarLote() async {
    // 1.22 GY-02: publicar en lote es solo del dueño.
    if (!AuthService().isOwner) return;
    if (_publicandoLote || _borradores.isEmpty) return;
    // Argón Guía HIGH 2 (1.19), pre-paso: candidatos reales (no
    // obsoletos + válidos) y regla D7. Sin este pre-paso el lote
    // encolaba a ciegas: si quedaban 0 esenciales, el servidor
    // rechazaba las ops y el espejo optimista ya las daba por
    // publicadas. Sin esenciales tras el lote, se aborta antes
    // de encolar nada.
    final candidatos = <Map<String, dynamic>>[];
    final motivos = <String>[];
    for (final b in _borradores) {
      final ev = _evaluarParaLote(b, varianteObsoleto: false);
      if (ev.motivo != null) {
        motivos.add(ev.motivo!);
        continue;
      }
      candidatos.add(b);
    }
    // 1.22 GY-05: fusión por slug con el flag del documento.
    final esencialesTras = esencialesTrasPublicar(
      publicadas: _publicadas,
      candidatosDoc: [for (final b in candidatos) _docBorrador(b)],
    );
    if (esencialesTras == 0) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Falta una ficha esencial'),
          content: const Text(
              'El lote no trae ninguna ficha esencial y aún no hay '
              'esenciales publicadas. Marca al menos una como esencial '
              'antes de publicar en lote.'),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Entendido')),
          ],
        ),
      );
      return;
    }
    if (candidatos.isEmpty) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Ningún borrador pasa la validación'),
          content: SingleChildScrollView(
            child: Text(motivos.map((f) => '• $f').join('\n')),
          ),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Entendido')),
          ],
        ),
      );
      return;
    }
    // Resumen de contenido antes de confirmar (HIGH 2, segunda
    // mitad): el diálogo anterior solo daba el conteo; ahora el
    // dueño ve QUÉ va a publicar, con su marca de esencial.
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Publicar ${candidatos.length} borradores'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final b in candidatos)
                Text(
                    '• ${_docBorrador(b)['titulo']} '
                    '${flagEsencialGuia(b['esencial']) ? '(Esencial)' : ''}'),
              if (motivos.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                    'Se quedan como borradores (${motivos.length}):\n'
                    '${motivos.map((f) => '• $f').join('\n')}'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Publicar')),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;
    setState(() => _publicandoLote = true);
    var ok = 0;
    final fallos = <String>[];
    try {
      // G13-05: esenciales primero al encolar (ver
      // ordenarEsencialesPrimero).
      for (final b in ordenarEsencialesPrimero(
          List.of(_borradores),
          (b) => flagEsencialGuia(_docBorrador(b)['esencial']))) {
        try {
        // A10-11·k: la misma evaluación del pre-paso
        // (_evaluarParaLote) — cubre GY-04 (en cola no se
        // re-encola) y P2#13 (un obsoleto no se encola ni
        // pierde su imagen local; queda en fallos).
        final ev = _evaluarParaLote(b, varianteObsoleto: true);
        if (ev.motivo != null) {
          fallos.add(ev.motivo!);
          continue;
        }
        final doc = ev.doc;
        final slug = '${doc['id']}';
        final tieneImagen = b['tiene_imagen'] == 1 || b['tiene_imagen'] == true;
        final cambioImagen =
            b['imagen_cambiada'] == 1 || b['imagen_cambiada'] == true;
        final local = '${b['imagen_local'] ?? ''}';
        // imagen_rev base: la publicada para este slug (0 si es
        // nueva). Se resuelve ANTES de subir la imagen porque el
        // objeto subido lleva el nombre de la revisión destino
        // (1.23 #9: revPub + 1, la que el servidor asignará si
        // acepta la op; si la rechaza, queda huérfano y la
        // imagen viva no se toca).
        var revPub = 0;
        for (final p in _publicadas) {
          if ('${p['id']}' == slug) {
            revPub = (p['imagen_rev'] as num?)?.toInt() ?? 0;
            break;
          }
        }
        if (cambioImagen && tieneImagen && local.isNotEmpty) {
          if (!await _subirImagen(slug, local, revPub + 1)) {
            fallos.add('${_nombreBorrador(b)}: la imagen no se pudo subir.');
            continue;
          }
        }
        final base = (b['base_revision'] as num?)?.toInt() ?? 0;
        final payload = Map<String, dynamic>.from(doc)
          ..['base_revision'] = base
          // Argón Guía HIGH 1 (1.19): igual que en el editor, sin
          // esta llave el servidor no subía imagen_rev al
          // reemplazar una foto existente.
          ..['imagen_cambiada'] = cambioImagen;
        // A10-18·k: UUID ESTABLE por (slug, base_revision)
        // fijado en meta ANTES de encolar, y la marca
        // «en cola» también va ANTES de las escrituras que
        // pueden fallar tras el encolado: un fallo intermedio
        // ya no deja la op encolada sin marca (al reintentar,
        // GY-04 la ve en cola y no duplica la op).
        final claveOp = 'guia_op_uuid_${slug}_$base';
        var opUuid = await _db.getMeta(claveOp);
        if (opUuid == null || opUuid.isEmpty) {
          opUuid = const Uuid().v4();
          await _db.setMeta(claveOp, opUuid);
        }
        await _db.setMeta('guia_en_cola_$slug', '1');
        try {
          await _db.queueOp(
            opUuid: opUuid,
            tipo: 'guia_upsert_publicado',
            payload: payload,
          );
        } catch (_) {
          // El encolado mismo falló: sin op no hay marca.
          await _db.setMeta('guia_en_cola_$slug', '');
          rethrow;
        }
        // El espejo optimista refleja la imagen_rev que el
        // servidor asignará (revPub ya resuelta arriba, antes
        // de la subida versionada).
        final optimista = Map<String, dynamic>.from(doc)
          ..['revision'] = base + 1
          ..['imagen_rev'] = cambioImagen ? revPub + 1 : revPub;
        await _db.upsertMirrorTexto('guia_fichas', slug, optimista, 0);
        await _db.guiaGuardarBorrador({
          ...b,
          'base_revision': base + 1,
          'imagen_cambiada': 0,
          'imagen_local': '',
          'actualizado_ts': isoHabana(ahoraHabana()),
        });
        // 1.22 GY-03: NO borrar el .webp del bucket al
        // publicar: la op aún no viajó y si el servidor la
        // rechaza, la ficha publicada quedaría apuntando a
        // una imagen borrada. Con tiene_imagen=false las apps
        // dejan de mostrarla; el objeto huérfano se limpia en
        // el servidor (pendiente anotado), nunca por adelantado.
        // A10-18·k: la imagen LOCAL se borra al final de la
        // secuencia asentada (op encolada + espejo + borrador
        // + marca), no antes de confirmarse el encolado.
        if (local.isNotEmpty) await _db.guiaBorrarImagenLocal(local);
        ok++;
        } catch (e) {
          // Yunque R5-M6-6: un fallo local a mitad del lote
          // (BD bloqueada tras encolar algunas fichas)
          // abortaba SIN el diálogo resumen: nadie sabía
          // qué quedó encolado. Ahora la ficha entra en
          // fallos con el motivo y el lote sigue.
          AppLog.error('ui', 'guia_lote_fallo', d: '$e');
          fallos.add('${_nombreBorrador(b)}: error al publicar.');
        }
      }
    } finally {
      if (mounted) setState(() => _publicandoLote = false);
    }
    await _cargar();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Publicación en lote'),
        content: SingleChildScrollView(
          child: Text(
            'Publicados: $ok.\n'
            '${fallos.isEmpty ? 'Sin fallos.' : 'Fallos:\n${fallos.map((f) => '• $f').join('\n')}'}',
          ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Entendido')),
        ],
      ),
    );
  }

  Future<bool> _subirImagen(String slug, String local, int revDestino)
      async {
    // 1.22 GY-02: subir al bucket público es solo del dueño.
    if (!AuthService().isOwner) return false;
    try {
      // A10-08·k: la foto sube en STREAMING desde el archivo
      // (antes se cargaba entera en memoria con readAsBytes);
      // misma URL, mismas cabeceras y mismos bytes.
      final archivo = File(local);
      final token = AuthService().session?.accessToken ?? '';
      final req = http.StreamedRequest(
        'POST',
        Uri.parse('${AppConfig.supabaseUrl}/storage/v1/object/'
            '${AppConfig.bucketGuia}/'
            '${AppConfig.objetoImagenGuia(slug, revDestino)}'),
      );
      req.headers['apikey'] = AppConfig.anonKey;
      if (token.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $token';
      }
      req.headers['Content-Type'] = 'image/webp';
      req.headers['x-upsert'] = 'true';
      req.contentLength = await archivo.length();
      archivo.openRead().listen(
        req.sink.add,
        onError: req.sink.addError,
        onDone: req.sink.close,
      );
      final r = await req.send().timeout(const Duration(seconds: 60));
      await r.stream.drain<void>();
      return r.statusCode == 200 || r.statusCode == 201;
    } catch (e) {
      // A10-23·k: el fallo de subida queda en bitácora.
      AppLog.error('ui', 'guia_subir_imagen_fallo', d: '$e');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      // (1.36 H-B4 136-948) la vista de no-dueño va en su
      // Scaffold con appBarIron, no un Center suelto.
      return Scaffold(
        appBar: appBarIron( 'Guía'),
        body: const Center(
            child: Text('Solo el dueño administra la Biblioteca.')),
      );
    }
    if (_cargando) {
      // 1.25 T114: esqueleto con la forma de la lista.
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: const [SkeletonLista(items: 4)],
      );
    }
    if (_falloCarga) {
      return EstadoError(
        titulo: 'No se pudo cargar la Guía',
        detalle: 'La lectura local falló en este teléfono. '
            'Reinténtalo.',
        onReintentar: _cargar,
      );
    }
    // (1.36 H-B4 136-950) esenciales con la bandera
    // normalizada (true o 1), como el resto de la pantalla.
    final esenciales = _publicadas.where((p) => flagEsencialGuia(p['esencial'])).length;
    final publicadasFiltradas = _publicadas.where((p) {
      if (_soloEsenciales && !flagEsencialGuia(p['esencial'])) return false;
      if (_grupoFiltro != null && _grupoDe(p) != _grupoFiltro) {
        return false;
      }
      return _coincideBusqueda(p);
    }).toList();
    final borradoresFiltrados = _borradores.where((b) {
      final doc = _docBorrador(b);
      if (_soloEsenciales && !flagEsencialGuia(doc['esencial'])) return false;
      if (_grupoFiltro != null && _grupoDe(doc) != _grupoFiltro) {
        return false;
      }
      return _coincideBusqueda(doc);
    }).toList();
    // Grupos: equipos activos en orden canónico; las fichas de un
    // equipo que ya no está vigente caen en «Otros» al final.
    final grupos = <String>[];
    for (final e in _equipos) {
      if (e['activo'] == true) grupos.add('${e['equipoId']}');
    }
    final porGrupo = agruparFichasPorEquipo(publicadasFiltradas, grupos);
    if (porGrupo.containsKey('Otros')) grupos.add('Otros');
    // 1.25 T111: la portada resume la biblioteca ENTERA
    // (sin el filtro de la búsqueda).
    final conteosPortada = agruparFichasPorEquipo(_publicadas, [
      for (final e in _equipos)
        if (e['activo'] == true) '${e['equipoId']}',
    ]);
    // SL-10 G13-6: el alta va en el sitio de la casa —
    // el FAB extendido abajo a la derecha, como en
    // Incidencias, Plantillas, Anuncios y Avisos (la
    // Guía era la excepción con un botón en la fila de
    // cabecera). La pantalla es un cuerpo embebido sin
    // Scaffold propio: el FAB se ancla sobre la lista.
    // 1.49 (A10-02·k): construcción perezosa — cada fila
    // de la lista es una fábrica y el ListView.builder
    // solo construye las que entran en pantalla (antes el
    // ListView con hijos construía borradores, publicadas
    // y actividad enteros en cada rebuild). Mismo orden,
    // mismo contenido y mismos espaciados.
    final items = <Widget Function()>[
        () => Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _sincronizando ? null : _sincronizar,
                // (1.36 H-B4 136-950) spinner sobre el botón.
                icon: _sincronizando
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child:
                            CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync_rounded),
                label: Text(_sincronizando ? 'Actualizando…' : 'Actualizar'),
              ),
            ),
          ],
        ),
        () => const SizedBox(height: 8),
        () => Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .push(RutaIron(
                        builder: (_) => const GuiaEquiposScreen()))
                    .then((_) => _cargar()),
                icon: const Icon(Icons.fitness_center_rounded),
                label: const Text('Equipamiento'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed:
                    _publicandoLote || _borradores.isEmpty ? null : _publicarLote,
                icon: const Icon(Icons.publish_rounded),
                label: Text(_publicandoLote
                    ? 'Publicando…'
                    : 'Publicar borradores (${_borradores.length})'),
              ),
            ),
          ],
        ),
        () => const SizedBox(height: 12),
        // 1.25 T111: el MISMO CampoTexto que GymPedia.
        () => Row(
          children: [
            Expanded(
              child: CampoTexto(
                controller: _busquedaCtrl,
                hint: 'Buscar (título, equipo, músculo, sinónimo)',
                icono: Icons.search_rounded,
                onChanged: (v) => setState(() => _busqueda = v),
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
        () => const SizedBox(height: 8),
        () => Row(
          children: [
            FilterChip(
              label: const Text('Solo esenciales'),
              selected: _soloEsenciales,
              onSelected: (v) => setState(() => _soloEsenciales = v),
            ),
            const SizedBox(width: 8),
            Text(
              '$esenciales esenciales (recomendado 4–7)',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
          ],
        ),
        () => const SizedBox(height: 12),
        // 1.25 T111: portada por equipo con conteos —
        // tocar un equipo lo busca (el buscador ya mira
        // el equipo).
        if (_publicadas.isNotEmpty) ...[
          () => Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Autoauditoría 1.25: «Otros» es un cajón,
                // no un equipo — el titular cuenta solo
                // los equipos de verdad y nombra el cajón.
                Text(
                  '${_publicadas.length} fichas en '
                  '${conteosPortada.keys.where((g) => g != 'Otros').length} equipos'
                  '${conteosPortada.containsKey('Otros') ? ' · ${conteosPortada['Otros']!.length} en Otros' : ''}',
                  style: AppTexto.subtitulo,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final g in conteosPortada.keys)
                      // 1.38 (DES-PR-03): FilterChip con su
                      // estado — como ActionChip el chip
                      // filtraba sin ENSEÑAR qué filtro estaba
                      // activo (el estado solo se adivinaba
                      // por el resultado).
                      FilterChip(
                        label: Text(
                            '${g == 'Otros' ? 'Otros' : _nombreEquipo(g)} · ${conteosPortada[g]!.length}'),
                        selected: _grupoFiltro == g,
                        onSelected: (_) {
                          // (1.36 H-B4 136-949) filtrar por
                          // el grupo, no teclear su nombre.
                          setState(() => _grupoFiltro =
                              _grupoFiltro == g ? null : g);
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          () => const SizedBox(height: 12),
        ],
        if (borradoresFiltrados.isNotEmpty) ...[
          () => const Text('Borradores', style: AppTexto.subtitulo),
          () => const SizedBox(height: 4),
          () => Text(
            'Solo viven en este teléfono hasta que los publiques.',
            style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
          ),
          () => const SizedBox(height: 8),
          // SL-10 G13-7: los borradores se construyen
          // con la pieza de la casa, como las publicadas
          // de esta misma pantalla — Tarjeta con su
          // separación, no un Card crudo pegado al
          // siguiente.
          for (final b in borradoresFiltrados)
            () => Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Tarjeta(
                padding: EdgeInsets.zero,
                onTap: () => docBorradorDanado(_docBorrador(b))
                    ? _mostrarBorradorDanado(b)
                    : _abrirEditor(borrador: b),
                child: ListTile(
                leading: Icon(Icons.edit_note_rounded,
                    color: AppColores.textoSecundario(context)),
                title: Text(
                    docBorradorDanado(_docBorrador(b))
                        ? 'Borrador dañado — no disponible'
                        : '${_docBorrador(b)['titulo']}'.isEmpty
                            ? '(sin título)'
                            : '${_docBorrador(b)['titulo']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    // SL-10 G13-10: la silueta por su
                    // NOMBRE (como en las publicadas), no
                    // su id crudo.
                    '${_nombreEquipo('${_docBorrador(b)['equipoId'] ?? ''}')}'
                    ' · ${GuiaValidacion.nombreSilueta['${_docBorrador(b)['siluetaId'] ?? ''}'] ?? ''}'),
                trailing: _obsoleto(b)
                    ? const Tooltip(
                        message:
                            'La ficha publicada cambió desde que abriste este borrador',
                        child: Icon(Icons.warning_amber_rounded,
                            color: AppColores.error),
                      )
                    : _enCola.contains('${b['slug']}')
                        ? const Chip(
                            label: Text('En cola de publicación',
                                style: AppTexto.metadato),
                            visualDensity: VisualDensity.compact,
                          )
                        : const Chip(
                            label: Text('Borrador',
                                style: AppTexto.metadato),
                            visualDensity: VisualDensity.compact,
                          ),
                ),
              ),
            ),
          () => const SizedBox(height: 16),
        ],
        () => Text('Publicadas (${publicadasFiltradas.length})',
            style: AppTexto.subtitulo),
        () => const SizedBox(height: 8),
        if (publicadasFiltradas.isEmpty)
          // 1.25 T111: vacío CON ACCIÓN y según la causa
          // (sin fichas aún / filtro sin resultados).
          () => _publicadas.isEmpty
              ? EstadoVacio(
                  icono: Icons.menu_book_rounded,
                  titulo: 'Aún no bajó ninguna ficha',
                  subtitulo:
                      'Actualiza con conexión para bajar las fichas publicadas.',
                  textoAccion: 'Actualizar',
                  onAccion: _sincronizando ? null : _sincronizar,
                )
              : EstadoVacio(
                  icono: Icons.search_off_rounded,
                  titulo: 'Sin fichas para este filtro',
                  subtitulo:
                      'Ninguna ficha coincide con la búsqueda o el filtro de esenciales.',
                  textoAccion: 'Limpiar búsqueda',
                  onAccion: _limpiarBusqueda,
                ),
        for (final g in grupos)
          if ((porGrupo[g] ?? []).isNotEmpty) ...[
            () => Padding(
              padding: const EdgeInsets.only(top: AppEspacio.md, bottom: AppEspacio.xs),
              child: Text(
                g == 'Otros' ? 'Otros' : _nombreEquipo(g),
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppColores.naranja),
              ),
            ),
            for (final p in porGrupo[g]!)
              // 1.25 T111: TARJETA CON MINIATURA, como
              // GymPedia (fuera el «· con imagen» de texto:
              // la imagen se ve, no se nombra).
              () => Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Tarjeta(
                  padding: const EdgeInsets.all(AppEspacio.md),
                  onTap: () => _abrirEditor(publicado: p),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _miniaturaFicha(p),
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${p['titulo'] ?? ''}',
                                style: AppTexto.subtitulo,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            const SizedBox(height: 2),
                            Text(
                                '${GuiaValidacion.nombreSilueta['${p['siluetaId']}'] ?? p['siluetaId'] ?? ''}'
                                ' · ${((p['musculosPrincipales'] as List?) ?? []).isNotEmpty ? (p['musculosPrincipales'] as List).first : ''}'
                                ' · Rev. ${(p['revision'] as num?)?.toInt() ?? 1}',
                                style: AppTexto.secundario),
                          ],
                        ),
                      ),
                      if (p['esencial'] == true)
                        const Chip(
                          label: Text('Esencial',
                              style: AppTexto.metadato),
                          visualDensity: VisualDensity.compact,
                        )
                      else
                        const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              ),
          ],
        () => const SizedBox(height: 16),
        () => const Text('Actividad reciente', style: AppTexto.subtitulo),
        () => const SizedBox(height: 4),
        () => Text(
          'Ops aplicadas de este teléfono (GymPedia y Guía).',
          style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
        ),
        () => const SizedBox(height: 8),
        if (_actividad.isEmpty)
          () => Text('Sin actividad todavía.',
              style: TextStyle(
                  color: AppColores.textoSecundario(context))),
        for (final a in _actividad)
          () => ListTile(
            dense: true,
            leading: const Icon(Icons.history_rounded, size: 18),
            title: Text(_tituloActividad(a),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${_tipoActividadLegible('${a['tipo']}')} · ${_fechaCorta('${a['creada_ts']}')}'),
          ),
        () => const SizedBox(height: 12),
        () => Text(
          'Las fichas se leen sin conexión en la app de clientes. '
          'Publicar y retirar se aplica al sincronizar.',
          style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
        ),
    ];
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemCount: items.length,
          itemBuilder: (ctx, i) => items[i](),
        ),
        Positioned(
          right: AppEspacio.lg,
          bottom: AppEspacio.lg,
          child: FloatingActionButton.extended(
            onPressed: () => _abrirEditor(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Nueva ficha'),
          ),
        ),
      ],
    );
  }

  String _tituloActividad(Map<String, dynamic> a) {
    try {
      final payload =
          Map<String, dynamic>.from(jsonDecode('${a['payload']}') as Map);
      final titulo = '${payload['titulo'] ?? payload['id'] ?? ''}';
      if (titulo.isNotEmpty) return titulo;
    } catch (_) {}
    return _tipoActividadLegible('${a['tipo']}');
  }

  /// 1.25 T123 (F6-05): el tipo de op de la guía en llano
  /// (antes salía la clave cruda «guia_upsert_publicado»).
  String _tipoActividadLegible(String tipo) =>
      const {
        'guia_upsert_publicado': 'Ficha publicada',
        'guia_upsert_borrador': 'Borrador actualizado',
        'guia_equipo_upsert': 'Equipo actualizado',
        'guia_retirar': 'Ficha retirada',
      }[tipo] ??
      tipo;

  String _fechaCorta(String iso) {
    try {
      final d = DateTime.parse(iso);
      return '${d.day}/${d.month}/${d.year}';
    } catch (_) {
      return iso;
    }
  }
}
