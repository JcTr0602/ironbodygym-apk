/// Bandeja de solicitudes GymPedia (1.19, v49).
///
/// Pestañas: Pendientes, Publicadas, Descartadas, Borradores y
/// Permisos (esta última solo la ve el dueño). La ve el dueño
/// siempre y cada entrenador solo con permiso otorgado (ver
/// `lib/bandeja.dart`): ver + descartar + borradores; publicar
/// sigue siendo solo dueño.
///
/// Las acciones encolan ops: el cambio se refleja al instante en
/// la lista (fusión con ops pendientes) y se confirma al sincronizar.
library;

import '../app_log.dart';
import 'package:flutter/material.dart';

import '../auth.dart';
import '../bandeja.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'gympedia_editor.dart';

class BandejaScreen extends StatefulWidget {
  const BandejaScreen({super.key});
  @override
  State<BandejaScreen> createState() => _BandejaScreenState();
}

class _BandejaScreenState extends State<BandejaScreen>
    with SingleTickerProviderStateMixin {
  final _db = LocalDb.instance;
  bool _cargando = true;
  // A10-26·i (1.50): refresco con datos ya visibles — la lista
  // se mantiene (y su scroll) con un indicador pequeño, sin
  // volver al spinner completo.
  bool _refrescando = false;
  bool _hayDatos() =>
      _solicitudes.isNotEmpty || _borradores.isNotEmpty || _entrenadores.isNotEmpty;
  bool _acceso = false;
  bool _errorCarga = false;
  bool _esDueno = false;
  int? _miTid;
  bool _guardandoPermiso = false;
  List<Map<String, dynamic>> _solicitudes = [];
  List<Map<String, dynamic>> _borradores = [];

  /// A10-07·i: primer título de borrador por solicitud,
  /// derivado de _borradores en cada carga.
  Map<String, String> _tituloBorradorPorSolicitud = {};
  List<Map<String, dynamic>> _entrenadores = [];
  Map<String, String> _clientes = {};
  Map<String, String> _nombresTid = {};
  late final List<String> _tabs;
  late final TabController _tab;

  @override
  void initState() {
    super.initState();
    _esDueno = AuthService().isOwner;
    _miTid = AuthService().telegramId;
    _tabs = [
      'Pendientes',
      'Publicadas',
      'Descartadas',
      'Borradores',
      if (_esDueno) 'Permisos',
    ];
    _tab = TabController(length: _tabs.length, vsync: this);
    _cargar();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  /// 1.34 Campo 2 (P-7): la Bandeja gana el gesto de
  /// bajar-para-actualizar en sus listas (no lo tenía):
  /// alcance propio 'bandeja' con la regla de Jc
  /// (fresco = solo local) y relectura. El botón ⟳ de la
  /// barra hace lo mismo (antes solo releía lo local).
  Future<void> _actualizarBandeja() async {
    try {
      await refrescoScopeIron('bandeja');
    } catch (_) {
      // Sin red: se relee lo local igualmente.
    }
    await _cargar();
  }

  Future<void> _cargar() async {
    // 1.39 (G11-07): guarda mounted al inicio — _cargar es
    // alcanzable tras esperas (refresco de la bandeja) y este
    // setState inicial lanzaba tras dispose.
    if (!mounted) return;
    setState(() {
      // A10-26·i: spinner completo SOLO en la primera carga
      // sin datos; con lista visible, refresco discreto.
      if (_hayDatos()) {
        _refrescando = true;
      } else {
        _cargando = true;
      }
      _errorCarga = false;
    });
    // Panel Terra (alta): la puerta VA ANTES de las lecturas — un
    // entrenador sin permiso no debe ver ni el conteo del título.
    // Si la puerta misma falla (sin espejo), es error de lectura,
    // no «sin permiso»: se muestra el estado de error.
    bool acceso;
    try {
      acceso = await tieneAccesoBandeja();
    } catch (_) {
      if (mounted) {
        setState(() {
          _acceso = true;
          _errorCarga = true;
          _cargando = false;
          _refrescando = false;
          // (1.36 H-B4 136-971) sin foto buena no quedan
          // listas viejas ni conteos en el título.
          _solicitudes = [];
          _borradores = [];
          _entrenadores = [];
        });
      }
      return;
    }
    if (!mounted) return;
    if (!acceso) {
      setState(() {
        _acceso = false;
        _solicitudes = [];
        _borradores = [];
        _entrenadores = [];
        _cargando = false;
          _refrescando = false;
      });
      return;
    }
    try {
      // A10-05·i: las cuatro lecturas son independientes —
      // van en paralelo y se aplican en el mismo orden.
      final lecturas = await Future.wait<Object?>([
        solicitudesBandeja(),
        borradoresBandeja(),
        _esDueno
            ? entrenadoresBandeja()
            : Future.value(const <Map<String, dynamic>>[]),
        mapaNombresBandeja(),
      ]);
      final solicitudes = lecturas[0] as List<Map<String, dynamic>>;
      final borradores = lecturas[1] as List<Map<String, dynamic>>;
      final entrenadores = lecturas[2] as List<Map<String, dynamic>>;
      // Argón Gmail-15 #3: los nombres de autores se resuelven
      // para TODOS los que ven la bandeja, no solo para el dueño
      // (antes, un entrenador veía «Entrenador <id>» en borradores
      // de su compañero porque _entrenadores quedaba vacío).
      final nombresTid = lecturas[3] as Map<String, String>;
      final clientes = <String, String>{};
      try {
        // A10-04·i: solo se resuelven los nombres de los
        // clientes citados por las solicitudes cargadas —
        // lectura por ids (mirrorPorIds), no todo el espejo.
        final idsClientes = <int>{
          for (final sol in solicitudes)
            if ((sol['cliente_id'] as num?)?.toInt() != null)
              (sol['cliente_id'] as num).toInt(),
        };
        for (final c
            in await _db.mirrorPorIds('clientes', idsClientes.toList())) {
          // 1.39 (G11-14): un no-dueño NO recibe el nombre de
          // un cliente protegido en este mapa (antes se
          // construía con TODO el espejo y la solicitud de un
          // protegido enseñaba su nombre real a cualquier
          // entrenador con acceso a la bandeja).
          if (!_esDueno && esVistaProtegida(c, esDueno: false)) {
            continue;
          }
          clientes['${c['id']}'] = '${c['nombre'] ?? ''}';
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _acceso = true;
        _solicitudes = solicitudes;
        _borradores = borradores;
        // Primer borrador por solicitud (putIfAbsent =
        // el break de la búsqueda lineal de antes).
        _tituloBorradorPorSolicitud = {};
        for (final b in borradores) {
          final sid = '${b['solicitud_id'] ?? ''}';
          if (sid.isEmpty) continue;
          _tituloBorradorPorSolicitud.putIfAbsent(
              sid, () => '${b['titulo'] ?? ''}');
        }
        _entrenadores = entrenadores;
        _clientes = clientes;
        _nombresTid = nombresTid;
        _cargando = false;
          _refrescando = false;
      });
    } catch (_) {
      // Panel Terra (media): error ≠ lista vacía. Un fallo de
      // lectura no se presenta como «Sin solicitudes».
      // (1.36 H-B4 136-971) y las listas se LIMPIAN: los
      // conteos/badge no sobreviven a una carga fallida.
      if (mounted) {
        setState(() {
          _acceso = true;
          _errorCarga = true;
          _cargando = false;
          _refrescando = false;
          _solicitudes = [];
          _borradores = [];
          _entrenadores = [];
          _clientes = {};
          _nombresTid = {};
        });
      }
    }
  }

  void _snack(String texto) {
    if (!mounted) return;
    mostrarSnack(context, texto);
  }

  /// (1.36 H-B4 136-973) mutación de bandeja: si el
  /// encolado falla, snack de ERROR y ninguna confirmación
  /// (antes el throw quedaba sin aviso tras el diálogo).
  // A10-25·i (1.50): guarda SÍNCRONA anti-doble-toque de las
  // mutaciones — se toma antes del primer await, así un
  // segundo toque con la op en vuelo se descarta y la op no
  // se encola dos veces (publicación/archivado idempotentes
  // desde la UI). El archivado/descartado es LOCAL (op en
  // cola marcada «pendiente de sincronizar» por el overlay):
  // sin red no se bloquea, sube al sincronizar.
  bool _mutando = false;

  Future<void> _mutar(
      Future<void> Function() op, String textoOk) async {
    if (_mutando) return;
    _mutando = true;
    try {
      await op();
    } catch (e) {
      AppLog.error('ui', 'bandeja_mutacion_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar el cambio. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    } finally {
      _mutando = false;
    }
    _snack(textoOk);
    await _cargar();
  }

  // SL-X1 (G04-4): sin nombre en el espejo, el fallback es
  // el genérico legible — el id interno NUNCA va a pantalla.
  String _nombreCliente(dynamic clienteId) {
    final nombre = _clientes['$clienteId'] ?? '';
    return nombre.isNotEmpty ? nombre : 'Cliente';
  }

  String _nombreAutor(dynamic tid) {
    if ('$tid' == '$_miTid') return 'Tú';
    return _nombresTid['$tid'] ?? 'Entrenador';
  }

  String _fecha(String? iso) {
    if (iso == null || iso.length < 10) return '';
    return iso.substring(0, 10);
  }

  Future<void> _descartar(Map<String, dynamic> s) async {
    // A10-13·i (LIM): la confirmación usa la primitiva de
    // la casa (DialogoApp.confirmar) en vez de un
    // AlertDialog hecho a mano; el desenlace es el mismo.
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Descartar solicitud',
      mensaje: '«${s['tema'] ?? ''}» quedará marcada como '
          'descartada y ya no aparecerá en pendientes.',
      aceptar: 'Descartar',
      icono: Icons.delete_sweep_rounded,
      peligro: true,
    );
    if (!ok) return;
    await _mutar(() => descartarSolicitudBandeja('${s['id']}'),
        'Se descartará al sincronizar.');
  }

  /// A10-12·i: abrir el editor GymPedia (cargar publicados,
  /// construir la ruta y empujarla) en un solo sitio; lo
  /// usan «escribir artículo» y «abrir borrador en editor».
  /// Devuelve lo que devuelva el editor (true si publicó).
  Future<bool?> _abrirEditorGympedia({
    required Map<String, dynamic> borrador,
    String? solicitudId,
  }) async {
    final publicados = await _db.gympediaPublicados();
    final slugs = {for (final p in publicados) '${p['id']}'};
    if (!mounted) return null;
    return Navigator.push<bool>(
      context,
      RutaIron(
        builder: (_) => GympediaEditorScreen(
          borrador: borrador,
          solicitudId: solicitudId,
          slugsPublicados: slugs,
        ),
      ),
    );
  }

  /// Dueño: abre el editor pre-llenado con el tema; al publicar, la
  /// op lleva solicitud_id y el servidor cierra la solicitud.
  Future<void> _escribirArticulo(Map<String, dynamic> s) async {
    await _abrirEditorGympedia(
      borrador: {
        'slug': slugBandeja('${s['tema'] ?? ''}'),
        'titulo': '${s['tema'] ?? ''}',
      },
      solicitudId: '${s['id']}',
    );
    await _cargar();
  }

  /// A10-18·i: la invocación del diálogo de borrador, en
  /// un solo sitio (crear y editar comparten widget,
  /// controladores y disposición).
  Future<({String titulo, String texto})?> _pedirBorrador({
    required String tituloDialogo,
    required String tituloInicial,
    String? textoInicial,
    required String etiquetaTexto,
    // A10-24·i: validación DENTRO del diálogo (devuelve el
    // error a mostrar o null si el título vale).
    String? Function(String titulo)? validadorTitulo,
  }) {
    return showDialog<({String titulo, String texto})>(
      context: context,
      builder: (_) => _DialogoBorradorBandeja(
        tituloDialogo: tituloDialogo,
        tituloInicial: tituloInicial,
        textoInicial: textoInicial ?? '',
        etiquetaTexto: etiquetaTexto,
        validadorTitulo: validadorTitulo,
      ),
    );
  }

  /// A10-24·i: las validaciones del título de un borrador
  /// NUEVO, como texto de error para el propio diálogo:
  /// vacío, sin letras ni números (slug vacío) o choque de
  /// slug con un borrador existente. Antes corrían tras
  /// cerrar y el texto tecleado se perdía.
  String? _errorTituloBorradorNuevo(String titulo) {
    if (titulo.isEmpty) return 'El borrador necesita un título.';
    final slug = slugBandeja(titulo);
    if (slug.isEmpty) {
      return 'El título debe tener alguna letra o número.';
    }
    for (final b in _borradores) {
      if ('${b['id']}' == slug) {
        return '${b['autor_telegram_id']}' == '$_miTid'
            ? 'Ya tienes un borrador con ese título: edítalo '
                'desde la lista o cambia este título.'
            : 'Ya hay un borrador con ese título, de '
                '${_nombreAutor(b['autor_telegram_id'])}. '
                'Cambia el título para no duplicarlo.';
      }
    }
    return null;
  }

  /// Entrenador con permiso: borrador compartido en texto (el dueño
  /// lo abre luego en el editor y lo publica).
  Future<void> _crearBorrador(Map<String, dynamic> s) async {
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de sus controladores
    // (_DialogoBorradorBandeja); antes se disponían nada más
    // resolver el showDialog, con la animación de salida aún
    // reconstruyendo los campos (defecto D-B1-08).
    final r = await _pedirBorrador(
      tituloDialogo: 'Borrador compartido',
      tituloInicial: '${s['tema'] ?? ''}',
      etiquetaTexto: 'Texto (opcional)',
      validadorTitulo: _errorTituloBorradorNuevo,
    );
    if (r == null) return;
    final titulo = r.titulo;
    final texto = r.texto;
    if (titulo.isEmpty) {
      _snack('El borrador necesita un título.');
      return;
    }
    // Panel Terra (baja): un título sin letras ni números da un
    // slug vacío y encolaría una op sin borrador representable.
    final slug = slugBandeja(titulo);
    if (slug.isEmpty) {
      _snack('El título debe tener alguna letra o número.');
      return;
    }
    // Argón Gmail-15 Q7.1: dos borradores con el mismo slug
    // chocan en el servidor (el segundo autor es rechazado).
    // Si ya existe uno con este slug: el mío se edita, el ajeno
    // se avisa para no duplicar trabajo.
    Map<String, dynamic>? existente;
    for (final b in _borradores) {
      if ('${b['id']}' == slug) {
        existente = b;
        break;
      }
    }
    if (existente != null) {
      if ('${existente['autor_telegram_id']}' == '$_miTid') {
        await _editarBorrador(existente);
      } else {
        _snack('Ya hay un borrador con ese título, de '
            '${_nombreAutor(existente['autor_telegram_id'])}. '
            'Cambia el título para no duplicarlo.');
      }
      return;
    }
    await _mutar(
        () => guardarBorradorBandeja(
              slug: slug,
              titulo: titulo,
              texto: texto,
              solicitudId: '${s['id']}',
            ),
        'Borrador guardado. Se subirá al sincronizar.');
  }

  Future<void> _editarBorrador(Map<String, dynamic> b) async {
    // 1.29 (Oleada 4, barrido): mismo StatefulWidget dueño
    // que _crearBorrador (_DialogoBorradorBandeja).
    final r = await _pedirBorrador(
      tituloDialogo: 'Editar borrador',
      tituloInicial: '${b['titulo'] ?? ''}',
      textoInicial: '${b['texto'] ?? ''}',
      etiquetaTexto: 'Texto',
      // A10-24·i: al editar, el slug no cambia (manda el
      // id guardado); solo el título vacío se valida
      // dentro, para no perder el texto al fallar.
      validadorTitulo: (titulo) =>
          titulo.isEmpty ? 'El borrador necesita un título.' : null,
    );
    if (r == null) return;
    final titulo = r.titulo;
    final texto = r.texto;
    if (titulo.isEmpty) {
      _snack('El borrador necesita un título.');
      return;
    }
    await _mutar(
        () => guardarBorradorBandeja(
              slug: '${b['id']}',
              titulo: titulo,
              texto: texto,
            ),
        'Borrador actualizado. Se subirá al sincronizar.');
  }

  Future<void> _eliminarBorrador(Map<String, dynamic> b) async {
    // A10-13·i (LIM): misma primitiva que _descartar.
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Eliminar borrador',
      mensaje: '«${b['titulo'] ?? ''}» se marcará como '
          'eliminado en todos los teléfonos.',
      aceptar: 'Eliminar',
      icono: Icons.delete_outline_rounded,
      peligro: true,
    );
    if (!ok) return;
    await _mutar(() => eliminarBorradorBandeja('${b['id']}'),
        'Se eliminará al sincronizar.');
  }

  Future<void> _abrirBorradorEnEditor(Map<String, dynamic> b) async {
    final publicado = await _abrirEditorGympedia(
      borrador: {
        'slug': '${b['id']}',
        'titulo': '${b['titulo'] ?? ''}',
        'explicacion_md': '${b['texto'] ?? ''}',
      },
      solicitudId: '${b['solicitud_id'] ?? ''}'.isNotEmpty
          ? '${b['solicitud_id']}'
          : null,
    );
    // Argón Gmail-15 #1 (2ª parte): al publicar desde un borrador
    // compartido, el borrador ya cumplió su función y quedaba vivo
    // para siempre en la pestaña. Se archiva solo (soft-delete, el
    // texto se conserva en el servidor y se puede restaurar).
    if (publicado == true) {
      await eliminarBorradorBandeja('${b['id']}');
      _snack('Publicado. El borrador compartido se archiva al '
          'sincronizar.');
    }
    await _cargar();
  }

  /// (1.36 H-B4 136-972) vacío de la casa: EstadoVacio
  /// dentro de RefrescoIron (también en vacío se puede
  /// tirar para refrescar), no un Center con texto crudo.
  Widget _vacio(String texto) {
    final partes = texto.split('\n');
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.xl),
        children: [
          const SizedBox(height: 48),
          EstadoVacio(
            icono: Icons.inbox_rounded,
            titulo: partes.first,
            subtitulo: partes.length > 1 ? partes.sublist(1).join(' ') : null,
          ),
        ],
      ),
    );
  }

  Widget _tarjetaSolicitud(Map<String, dynamic> s, String estado) {
    final tema = '${s['tema'] ?? ''}';
    final detalle = '${s['detalle'] ?? ''}';
    final pendiente = estado == kBandejaPendiente;
    // Argón Gmail-15 Q7.2: si ya hay un borrador para esta
    // solicitud, se avisa para no redactar dos veces lo mismo.
    // A10-07·i: la correspondencia solicitud→borrador se
    // resuelve sobre el mapa construido al cargar (primer
    // borrador por solicitud, como hacía el break).
    final tituloBorrador = _tituloBorradorPorSolicitud['${s['id']}'];
    // Argón Gmail-15 #2: la publicación optimista (op en cola)
    // llega aquí con estado 'publicada' y 'pendiente': true.
    final publicacionEnCola =
        !pendiente && s['pendiente'] == true;
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tema, style: AppTexto.subtitulo),
          const SizedBox(height: 4),
          Text(
            '${_nombreCliente(s['cliente_id'])} · '
            '${_fecha('${s['creada_en'] ?? ''}')}',
            style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
          ),
          if (detalle.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(detalle),
          ],
          if (pendiente && tituloBorrador != null) ...[
            const SizedBox(height: 8),
            Text(
              'Con borrador: «$tituloBorrador»',
              style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
            ),
          ],
          if (!pendiente) ...[
            const SizedBox(height: 8),
            Text(
              publicacionEnCola
                  ? 'Publicación en cola · Por subir'
                  : estado == kBandejaPublicada
                      ? 'Publicada'
                          ' · ${_fecha('${s['cerrada_en'] ?? ''}')}'
                      : 'Descartada · ${_fecha('${s['cerrada_en'] ?? ''}')}',
              style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
            ),
          ],
          if (pendiente) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: () => _descartar(s),
                  child: const Text('Descartar'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _esDueno
                      ? () => _escribirArticulo(s)
                      : () => _crearBorrador(s),
                  child: Text(_esDueno
                      ? 'Escribir artículo'
                      : 'Crear borrador'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _listaSolicitudes(String estado) {
    final lista = solicitudesPorEstado(_solicitudes, estado);
    if (lista.isEmpty) {
      return _vacio(estado == kBandejaPendiente
          ? 'Sin solicitudes pendientes.\nLas nuevas llegan al sincronizar.'
          : estado == kBandejaPublicada
              ? 'Aún no se publicó ningún artículo desde la bandeja.'
              : 'Ninguna solicitud descartada.');
    }
    // A10-03·i: construcción perezosa (antes ListView con
    // todos los hijos construidos de golpe).
    return RefrescoIron(
      onRefresh: _actualizarBandeja,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: lista.length,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _tarjetaSolicitud(lista[i], estado),
        ),
      ),
    );
  }

  Widget _listaBorradores() {
    if (_borradores.isEmpty) {
      return _vacio('Sin borradores compartidos.\nCrea uno desde una '
          'solicitud pendiente.');
    }
    // A10-03·i: construcción perezosa con la tarjeta
    // extraída a _tarjetaBorrador.
    return RefrescoIron(
      onRefresh: _actualizarBandeja,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: _borradores.length,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _tarjetaBorrador(_borradores[i]),
        ),
      ),
    );
  }

  Widget _tarjetaBorrador(Map<String, dynamic> b) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('${b['titulo'] ?? ''}', style: AppTexto.subtitulo),
              ),
              if (b['pendiente'] == true) const Chip(label: Text('Por subir')),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${_nombreAutor(b['autor_telegram_id'])} · '
            '${_fecha('${b['actualizado_en'] ?? ''}')}'
            '${'${b['solicitud_id'] ?? ''}'.isNotEmpty ? ' · De una solicitud' : ''}',
            style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
          ),
          if ('${b['texto'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${b['texto']}', maxLines: 3, overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              // Argón Gmail-15 #1 (1ª parte): el dueño también
              // edita y elimina borradores (antes solo veía
              // «Abrir en editor» y no podía limpiar basura
              // de los entrenadores). El servidor conserva el
              // autor original cuando edita el dueño.
              if (_esDueno) ...[
                FilledButton(
                  onPressed: () => _abrirBorradorEnEditor(b),
                  child: const Text('Abrir en editor'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _editarBorrador(b),
                  child: const Text('Editar'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _eliminarBorrador(b),
                  child: const Text('Eliminar'),
                ),
              ] else if ('${b['autor_telegram_id']}' == '$_miTid') ...[
                TextButton(
                  onPressed: () => _editarBorrador(b),
                  child: const Text('Editar'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _eliminarBorrador(b),
                  child: const Text('Eliminar'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _listaPermisos() {
    if (_entrenadores.isEmpty) {
      return _vacio('Sin entrenadores registrados en la app.');
    }
    // A10-03·i: construcción perezosa; el índice 0 es la
    // nota de cabecera y el resto, un entrenador por ítem.
    return RefrescoIron(
      onRefresh: _actualizarBandeja,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: _entrenadores.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return const Padding(
              padding: EdgeInsets.only(bottom: AppEspacio.md),
              child: Text('Con permiso, el entrenador ve la bandeja, '
                  'descarta solicitudes y crea borradores. Publicar '
                  'sigue siendo solo tuyo.'),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _tarjetaPermiso(_entrenadores[i - 1]),
          );
        },
      ),
    );
  }

  Widget _tarjetaPermiso(Map<String, dynamic> e) {
    return Tarjeta(
      child: Row(
        children: [
          Expanded(
            child: Text('${e['nombre']}', style: AppTexto.subtitulo),
          ),
          Switch(
            value: e['permiso'] == true,
            // Argón Gmail-15 Q7.3: el onChanged es async y
            // cada toque encolaba una op antes de que
            // terminara _cargar. Doble toque = cola sucia.
            onChanged: (_cargando || _guardandoPermiso)
                ? null
                : (v) async {
                    final tid = int.tryParse('${e['telegram_id']}');
                    if (tid == null) return;
                    setState(() => _guardandoPermiso = true);
                    try {
                      // G-A-51: por _mutar — antes el
                      // try/finally NO tenía catch y un
                      // fallo del encolado rebotaba en
                      // silencio. _mutar avisa del error,
                      // confirma el éxito y recarga.
                      await _mutar(
                        () => cambiarPermisoBandeja(tid, v),
                        v
                            ? 'Permiso otorgado. Se aplicará al sincronizar.'
                            : 'Permiso revocado. Se aplicará al sincronizar.',
                      );
                    } finally {
                      if (mounted) {
                        setState(() => _guardandoPermiso = false);
                      }
                    }
                  },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Sin acceso, el título no muestra conteos (panel Terra).
    final pendientes = _acceso
        ? solicitudesPorEstado(_solicitudes, kBandejaPendiente).length
        : 0;
    return Scaffold(
      // 1.25 T122 (F6-17): appBarIron, la barra compartida
      // de la casa (antes AppBar crudo).
      appBar: appBarIron(
        'Bandeja GymPedia${pendientes > 0 ? ' ($pendientes)' : ''}',
        acciones: [
          // A10-26·i: indicador pequeño de refresco con la
          // lista visible (el scroll no se pierde).
          if (_refrescando)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _actualizarBandeja,
            tooltip: 'Actualizar',
          ),
        ],
        bottom: TabBar(
          controller: _tab,
          isScrollable: true,
          tabs: [for (final t in _tabs) Tab(text: t)],
        ),
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando bandeja…')
          : !_acceso
              ? _vacio('No tienes permiso para ver la bandeja.\n'
                  'Pídele al dueño que te lo otorgue.')
              : _errorCarga
                  ? _vacio('No se pudo leer la bandeja.\n'
                      'Toca Actualizar para reintentar.')
                  : TabBarView(
                      controller: _tab,
                      children: [
                        _listaSolicitudes(kBandejaPendiente),
                        _listaSolicitudes(kBandejaPublicada),
                        _listaSolicitudes(kBandejaDescartada),
                        _listaBorradores(),
                        if (_esDueno) _listaPermisos(),
                      ],
                    ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): editor de borrador
/// de la bandeja (crear y editar) como StatefulWidget
/// DUEÑO de sus controladores, dispuestos en dispose() —
/// el patrón de la casa. Devuelve los textos recortados al
/// guardar; null al cancelar.
class _DialogoBorradorBandeja extends StatefulWidget {
  const _DialogoBorradorBandeja({
    required this.tituloDialogo,
    required this.tituloInicial,
    this.textoInicial = '',
    required this.etiquetaTexto,
    this.validadorTitulo,
  });

  final String tituloDialogo;
  final String tituloInicial;
  final String textoInicial;
  final String etiquetaTexto;

  /// A10-24·i: validación del título ANTES de cerrar
  /// (null = válido). Sin ella, el error salía tras el
  /// pop y el texto del borrador se perdía.
  final String? Function(String titulo)? validadorTitulo;

  @override
  State<_DialogoBorradorBandeja> createState() =>
      _DialogoBorradorBandejaState();
}

class _DialogoBorradorBandejaState extends State<_DialogoBorradorBandeja> {
  late final TextEditingController _tituloCtrl;
  late final TextEditingController _textoCtrl;
  String? _errorValidacion;

  @override
  void initState() {
    super.initState();
    _tituloCtrl = TextEditingController(text: widget.tituloInicial);
    _textoCtrl = TextEditingController(text: widget.textoInicial);
  }

  @override
  void dispose() {
    _tituloCtrl.dispose();
    _textoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.tituloDialogo),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: _tituloCtrl,
                decoration: const InputDecoration(labelText: 'Título')),
            const SizedBox(height: 8),
            TextField(
                controller: _textoCtrl,
                maxLines: 5,
                decoration: InputDecoration(labelText: widget.etiquetaTexto)),
            // A10-24·i: el error se lee aquí, con el
            // diálogo abierto y el texto intacto.
            if (_errorValidacion != null) ...[
              const SizedBox(height: 8),
              Text(_errorValidacion!,
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: () {
              final titulo = _tituloCtrl.text.trim();
              final error = widget.validadorTitulo?.call(titulo);
              if (error != null) {
                setState(() => _errorValidacion = error);
                return;
              }
              Navigator.pop(context, (
                titulo: titulo,
                texto: _textoCtrl.text.trim(),
              ));
            },
            child: const Text('Guardar')),
      ],
    );
  }
}
