import 'dart:async';
import '../app_log.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth.dart';
import '../comunidad_panel.dart';
import '../sis_admin.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'diseno.dart'
    show AppColores, AppEspacio, AppRadio, AppTexto, RutaIron;
import 'componentes.dart';
import 'ficha.dart';
import 'panel_modulos.dart';

/// 1.27 (Comunidad MVP, Pieza G): «Comunidad» del
/// Panel — los perfiles que los clientes han hecho
/// visibles y el botón de ocultarlos.
///
/// 1.29 (Comunidad C3, DF-18): la pantalla pasa a
/// tres pestañas — Perfiles · Reportes · Historial —
/// para resolver un reporte en menos de un minuto
/// sin salir de su tarjeta: la cola trae la
/// proyección pública compacta del reportado, su
/// Nick anterior si lo hubo y quién reporta. Perfiles
/// gana el denominador «de N clientes» (COM-24), el
/// chip de nuevos de la semana (COM-25), «Ver como
/// lo ven los clientes» (COM-26) y «Borrar Nick»;
/// Historial lee el registro de moderación (COM-27);
/// y el bloqueo al resolver es POR TARJETA, no
/// global. Al abrir la pantalla, los reportes
/// pendientes quedan marcados como vistos por su id
/// mayor (DF-27; A1-M5-01: antes era el conteo y las
/// resoluciones lo movían): la tarjeta del Panel
/// solo volverá a enseñar la cifra cuando entren
/// reportes con ids nuevos.
///
/// El cliente manda sobre sus datos: esta pantalla
/// NO puede encender la vitrina de nadie ni ver lo
/// que el cliente apagó (eso ni siquiera sale del
/// servidor); solo puede OCULTAR un perfil del
/// directorio (p. ej. un nombre inadecuado), borrar
/// un Nick inadecuado y deshacer la ocultación. Las
/// RPC admin_comunidad_* validan es_admin en el
/// servidor. Cargadores inyectables para los tests.
class ComunidadPanelScreen extends StatefulWidget {
  final Future<Map<String, dynamic>> Function()? cargarPerfiles;
  final Future<Map<String, dynamic>> Function(
      int clienteId, bool ocultar)? ocultarPerfil;
  final Future<Map<String, dynamic>> Function()? cargarReportes;
  final Future<Map<String, dynamic>> Function(
      int reporteId, String accion)? resolverReporte;
  final Future<Map<String, dynamic>> Function()? cargarHistorial;
  final Future<Map<String, dynamic>> Function(int clienteId)?
      verPerfil;
  final Future<Map<String, dynamic>> Function(int clienteId)?
      borrarNick;

  /// 1.29 (Oleada 6, FB-20): abrir la ficha del cliente
  /// al tocar su tarjeta de perfil (costura para los
  /// tests; por defecto navega a FichaScreen).
  final void Function(int clienteId)? abrirFicha;

  /// 1.29 (Oleada 8, FB-20 reverso): texto inicial del
  /// buscador al abrir el panel ya filtrado (la ficha del
  /// cliente salta aquí con su nombre).
  final String? busquedaInicial;

  const ComunidadPanelScreen({
    super.key,
    this.cargarPerfiles,
    this.ocultarPerfil,
    this.cargarReportes,
    this.resolverReporte,
    this.cargarHistorial,
    this.verPerfil,
    this.borrarNick,
    this.abrirFicha,
    this.busquedaInicial,
  });

  @override
  State<ComunidadPanelScreen> createState() =>
      _ComunidadPanelScreenState();
}

class _ComunidadPanelScreenState extends State<ComunidadPanelScreen> {
  bool _cargando = true;
  bool _falloCarga = false;
  List<PerfilComunidadAdmin> _perfiles = const [];
  int _totalClientes = 0;

  /// A1-M5-01: los ids de los reportes pendientes
  /// (la marca de vistos se ancla al id mayor).
  List<int> _idsReportesPendientes = const [];

  List<ReporteComunidadAdmin> _reportes = const [];
  bool _reportesCargados = false;
  bool _falloReportes = false;

  List<EventoModeracionComunidad> _historial = const [];
  bool _historialCargado = false;
  bool _falloHistorial = false;

  /// Bloqueo POR TARJETA (DF-18): ids en curso
  /// ('p<clienteId>' perfiles, 'r<reporteId>'
  /// reportes, 'n<clienteId>' nick).
  final Set<String> _ocupados = {};

  // 1.28 (M5-B4): el buscador de la lista (con dispose,
  // regla de la casa para controladores en diálogos y
  // pantallas).
  final _busquedaCtrl = TextEditingController();
  String _consulta = '';

  @override
  void initState() {
    super.initState();
    // FB-20 (reverso): el panel puede nacer ya filtrado
    // por un nombre (salto desde la ficha del cliente).
    final inicial = widget.busquedaInicial?.trim() ?? '';
    if (inicial.isNotEmpty) {
      _busquedaCtrl.text = inicial;
      _consulta = inicial;
    }
    // Sin sesión de dueño ni siquiera se disparan las
    // RPC de administración (ver la guarda en build).
    if (AuthService().isOwner) {
      // A10-27·l (1.50): las tres secciones cargan EN
      // PARALELO con error independiente por sección.
      unawaited(_cargarTodo());
    }
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  // ── Cargadores reales (Supabase, timeout 12 s) ──

  Future<Map<String, dynamic>> _rpcReal(
      String nombre, [Map<String, dynamic>? params]) async {
    final res = await Supabase.instance.client
        .rpc(nombre, params: params)
        .timeout(const Duration(seconds: 12));
    if (res is Map) return Map<String, dynamic>.from(res);
    // 1.28 (M5-A2 ★): una respuesta que no es un mapa
    // es un FALLO, no un vacío legítimo.
    throw StateError('$nombre: respuesta no es un mapa');
  }

  Future<Map<String, dynamic>> _cargarReal() =>
      _rpcReal('admin_comunidad_perfiles');

  Future<Map<String, dynamic>> _ocultarReal(
          int clienteId, bool ocultar) =>
      _rpcReal('admin_comunidad_ocultar', {
        'p_cliente_id': clienteId,
        'p_ocultar': ocultar,
      });

  Future<Map<String, dynamic>> _reportesReal() =>
      _rpcReal('admin_comunidad_reportes');

  Future<Map<String, dynamic>> _resolverReal(
          int reporteId, String accion) =>
      _rpcReal('admin_comunidad_resolver_reporte', {
        'p_reporte_id': reporteId,
        'p_accion': accion,
      });

  Future<Map<String, dynamic>> _historialReal() =>
      _rpcReal('admin_comunidad_historial');

  Future<Map<String, dynamic>> _verReal(int clienteId) =>
      _rpcReal('admin_comunidad_ver_perfil', {
        'p_cliente_id': clienteId,
      });

  Future<Map<String, dynamic>> _borrarNickReal(int clienteId) =>
      _rpcReal('admin_comunidad_borrar_nick', {
        'p_cliente_id': clienteId,
      });

  // ── Cargas ──

  /// 1.34 Campo 2 (P-7): el Panel gana el gesto de
  /// bajar-para-actualizar en sus tres pestañas. Sus
  /// datos no son espejo: el cargador ES una consulta
  /// viva al servidor, así que el gesto re-consulta
  /// (perfiles, reportes e historial) sin pasar por la
  /// regla de frescura de los espejos.
  /// A10-27·l (1.50): la carga de las TRES secciones en
  /// paralelo — cada una aplica su resultado en cuanto
  /// llega (reportes en cuanto estén, historial cuando
  /// llegue) y cada una conserva su propio estado de
  /// error: el fallo de una no tumba ni espera a las demás.
  Future<void> _cargarTodo() async {
    await Future.wait([_cargar(), _cargarReportes(), _cargarHistorial()]);
  }

  Future<void> _refrescarPanel() async {
    // A10-05·l (OPT) + A10-27·l: el refresco usa la misma
    // carga paralela por secciones independientes.
    await _cargarTodo();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      final json = await (widget.cargarPerfiles ?? _cargarReal)();
      if (!mounted) return;
      final raiz = parseRaizComunidad(json);
      // F1E-09: ok:true con partes malformadas (parser en
      // null) es «no se pudo saber»: se pinta como fallo de
      // carga, no como ceros.
      final perfiles = parsePerfilesComunidad(json);
      final ids = parseIdsReportesPendientes(json);
      setState(() {
        // A10-28·l (1.50): ante fallo o forma inesperada se
        // CONSERVA lo ya cargado (no se vacía la sección) y
        // el fallo queda como aviso no bloqueante con su
        // reintento; solo una respuesta confirmada sustituye
        // los datos.
        if (perfiles != null) _perfiles = perfiles;
        _totalClientes = raiz?.totalClientes ?? _totalClientes;
        if (ids != null) _idsReportesPendientes = ids;
        _cargando = false;
        // 1.28 (M5-A2 ★): un {ok:false} ES un fallo de
        // carga aunque el mapa venga vacío.
        _falloCarga = json['ok'] != true ||
            perfiles == null ||
            ids == null ||
            raiz == null;
      });
      // A10-28·l: los vistos se marcan SOLO con la lista de
      // pendientes CONFIRMADA (ids parseados): con la forma
      // rota no se toca la marca (antes un ids null marcaba
      // maxId 0 y «desveía» lo ya visto).
      if (json['ok'] == true && ids != null) {
        _marcarReportesVistos(_idsReportesPendientes);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  /// DF-27: al abrir la lista, los reportes pendientes
  /// actuales quedan como «vistos» en este teléfono;
  /// la tarjeta del Panel enseña solo los que entren
  /// después. A1-M5-01: la marca es el ID MAYOR
  /// pendiente (no el conteo: las resoluciones movían
  /// el conteo y fabricaban «nuevos» ya vistos).
  Future<void> _marcarReportesVistos(List<int> idsConfirmados) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var maxId = 0;
      for (final id in idsConfirmados) {
        if (id > maxId) maxId = id;
      }
      // A10-28·l: la marca solo se da por hecha si la
      // escritura confirma (setInt true); si no, queda en
      // bitácora y la próxima apertura lo reintenta.
      final ok = await prefs.setInt(
        claveReportesComunidadVistos(
            AuthService().telegramId ?? 0),
        maxId,
      );
      if (!ok) {
        AppLog.error('comunidad', 'marcar_vistos_no_persistio');
      }
    } catch (e) {
      AppLog.error('comunidad', 'marcar_vistos_fallo', d: '$e');
    }
  }

  Future<void> _cargarReportes() async {
    try {
      final json =
          await (widget.cargarReportes ?? _reportesReal)();
      if (!mounted) return;
      // F1E-09: parser en null (ok:true malformado) = fallo.
      final reportes = parseReportesComunidad(json);
      setState(() {
        // A10-28·l: con la forma rota se conserva lo ya
        // cargado; el fallo se avisa con su reintento.
        if (reportes != null) _reportes = reportes;
        _reportesCargados = true;
        // INTEGRACIÓN 1.48: F1E-09 (ok:true malformado = fallo)
        // + F-SIS-2 (badge vía badgeReportesComunidad).
        _falloReportes = json['ok'] != true || reportes == null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _reportesCargados = true;
          _falloReportes = true;
        });
      }
    }
  }

  Future<void> _cargarHistorial() async {
    try {
      final json =
          await (widget.cargarHistorial ?? _historialReal)();
      if (!mounted) return;
      // F1E-09: parser en null (ok:true malformado) = fallo.
      final historial = parseHistorialComunidad(json);
      setState(() {
        // A10-28·l: misma regla — lo ya cargado se conserva.
        if (historial != null) _historial = historial;
        _historialCargado = true;
        _falloHistorial = json['ok'] != true || historial == null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _historialCargado = true;
          _falloHistorial = true;
        });
      }
    }
  }

  // ── Acciones ──

  Future<void> _alternarOculto(PerfilComunidadAdmin p) async {
    final nuevo = !p.ocultoAdmin;
    final clave = 'p${p.clienteId}';
    setState(() => _ocupados.add(clave));
    try {
      final res = await (widget.ocultarPerfil ?? _ocultarReal)(
          p.clienteId, nuevo);
      if (!mounted) return;
      if (res['ok'] == true) {
        setState(() {
          _perfiles = [
            for (final x in _perfiles)
              if (x.clienteId == p.clienteId)
                x.conOculto(nuevo)
              else
                x,
          ];
        });
        _cargarHistorial();
      } else {
        _avisar('El servidor no aplicó el cambio. '
            'Inténtalo de nuevo.');
      }
    } catch (_) {
      if (mounted) {
        _avisar('Sin conexión no se pudo cambiar. '
            'Inténtalo de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _ocupados.remove(clave));
    }
  }

  Future<void> _borrarNick(PerfilComunidadAdmin p) async {
    // P-GES-78: toda acción destructiva de moderación pasa
    // por el DialogoApp de la casa, que nombra al cliente y
    // la consecuencia, y por la puerta del contrato.
    final confirma = await DialogoApp.confirmar(
      context,
      titulo: '¿Borrar el Nick?',
      mensaje: '«${p.nick}» dejará de verse y ${p.nombre} '
          'pasará a verse con su nombre en la '
          'Comunidad. Podrá elegir otro Nick cuando '
          'quiera. Su antigüedad y su vitrina no se '
          'tocan.',
      aceptar: 'Borrar Nick',
      peligro: true,
    );
    if (!moderacionDestructivaConfirmada(confirmo: confirma) ||
        !mounted) {
      return;
    }
    final clave = 'n${p.clienteId}';
    setState(() => _ocupados.add(clave));
    try {
      final res =
          await (widget.borrarNick ?? _borrarNickReal)(p.clienteId);
      if (!mounted) return;
      if (res['ok'] == true) {
        setState(() {
          _perfiles = [
            for (final x in _perfiles)
              if (x.clienteId == p.clienteId) x.sinNick() else x,
          ];
        });
        _avisar('Nick retirado. El cliente verá el '
            'aviso en su vitrina.');
        _cargarHistorial();
      } else {
        _avisar('El servidor no retiró el Nick. '
            'Inténtalo de nuevo.');
      }
    } catch (_) {
      if (mounted) {
        _avisar('Sin conexión no se pudo retirar. '
            'Inténtalo de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _ocupados.remove(clave));
    }
  }

  Future<void> _resolver(ReporteComunidadAdmin r,
      String accion) async {
    // P-GES-78: resolver ocultando el perfil es destructivo:
    // DialogoApp ANTES de decidir, nombrando al reportado y
    // su proyección pública (lo que dejará de verse).
    if (accion == 'ocultar') {
      final bloques = r.bloquesProyeccion;
      final confirma = await DialogoApp.confirmar(
        context,
        titulo: 'Ocultar el perfil de ${r.reportadoNombreReal}',
        mensaje: 'El perfil de ${r.reportadoNombreReal} '
            'dejará de verse en la Comunidad'
            '${bloques.isEmpty ? '' : ' (hoy comparte: ${bloques.join(', ')})'}'
            '. Sus datos y su cuenta no se borran: podrás '
            'volver a mostrarlo desde Perfiles.',
        aceptar: 'Ocultar perfil',
        peligro: true,
      );
      if (!moderacionDestructivaConfirmada(confirmo: confirma) ||
          !mounted) {
        return;
      }
    }
    final clave = 'r${r.id}';
    setState(() => _ocupados.add(clave));
    try {
      final res = await (widget.resolverReporte ?? _resolverReal)(
          r.id, accion);
      if (!mounted) return;
      if (res['ok'] == true) {
        setState(() {
          _reportes = [
            for (final x in _reportes)
              if (x.id != r.id) x,
          ];
          if (accion == 'ocultar') {
            _perfiles = [
              for (final x in _perfiles)
                if (x.clienteId == r.reportadoId)
                  x.conOculto(true)
                else
                  x,
            ];
          }
        });
        _avisar(accion == 'ocultar'
            ? 'Perfil ocultado por el reporte.'
            : 'Reporte descartado.');
        _cargarHistorial();
      } else {
        _avisar('El servidor no resolvió el reporte. '
            'Inténtalo de nuevo.');
      }
    } catch (_) {
      if (mounted) {
        _avisar('Sin conexión no se pudo resolver. '
            'Inténtalo de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _ocupados.remove(clave));
    }
  }

  Future<void> _verComoCliente(PerfilComunidadAdmin p) async {
    await Navigator.of(context).push(RutaIron(
      builder: (_) => _VerPerfilComunidadScreen(
        perfil: p,
        cargar: widget.verPerfil ?? _verReal,
        ocultar: (ocultar) async {
          final res =
              await (widget.ocultarPerfil ?? _ocultarReal)(
                  p.clienteId, ocultar);
          return res['ok'] == true;
        },
      ),
    ));
    // Al volver, la ocultación pudo cambiar dentro.
    if (mounted) _cargar();
  }

  // SL-10 G13-7: el aviso de la casa, no SnackBar crudo.
  void _avisar(String texto) {
    mostrarSnack(context, texto);
  }

  @override
  Widget build(BuildContext context) {
    // Delta Argón 1.27 (#5): guarda defensiva de
    // dueño, el mismo patrón de PremiosHubScreen.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Comunidad'),
        body: const Center(
            child: Text('Solo el dueño administra la comunidad.')),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: appBarIron( 'Comunidad'),
        body: Column(
          children: [
            TabBar(
              tabs: [
                const Tab(text: 'Perfiles'),
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Reportes'),
                      // P-GES-78: el badge se DERIVA de la lista
                      // cargada; sin lista no hay badge, nunca un
                      // contador guardado aparte.
                      if ((badgeReportesComunidad(
                                  _reportesCargados ? _reportes : null) ??
                              0) >
                          0) ...[
                        const SizedBox(width: 6),
                        // F2E-31: el badge usa la pastilla
                        // ya corregida de la casa
                        // (BadgeModuloPanel: texto sobre
                        // errorFondo, 6,54:1) — fuera el
                        // blanco sobre colorScheme.error
                        // (3,76:1, condenado en el archivo
                        // hermano panel_modulos.dart).
                        BadgeModuloPanel(
                          valor:
                              badgeReportesComunidad(_reportes) ?? 0,
                        ),
                      ],
                    ],
                  ),
                ),
                const Tab(text: 'Historial'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _cuerpoPerfiles(),
                  _cuerpoReportes(),
                  _cuerpoHistorial(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cuerpoPerfiles() {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_falloCarga) {
      return _mensaje(
          'No se pudieron cargar los perfiles. '
          'Inténtalo de nuevo.',
          reintento: _cargar);
    }
    if (_perfiles.isEmpty) {
      return _mensaje('Ningún cliente ha creado su '
          'vitrina todavía. Cuando alguien la '
          'encienda en su app, aparecerá aquí.');
    }
    return _listaConBuscador();
  }

  /// Cabecera con los CONTEOS de la comunidad (con
  /// su denominador, COM-24) y el buscador por
  /// nombre; debajo, la lista filtrada. Los conteos
  /// son de la lista COMPLETA (no del filtro).
  /// 1.49 (A10-02·l): derivados de la lista de perfiles
  /// (conteos, filtrados y nuevos) calculados al cambiar
  /// `_perfiles` o `_consulta` y guardados en el estado —
  /// antes se recalculaban enteros en cada build, y cada
  /// tecla del buscador reconstruye la pantalla. La clave
  /// es la IDENTIDAD de la lista (toda mutación de
  /// perfiles la reasigna) más el texto de búsqueda.
  List<PerfilComunidadAdmin>? _perfilesClaveDerivados;
  String? _consultaClaveDerivados;
  ({int conVitrina, int visibles, int ocultosPorTi})? _conteosDerivados;
  List<PerfilComunidadAdmin> _visiblesDerivados = const [];
  int _nuevosDerivados = 0;

  void _asegurarDerivadosPerfiles() {
    if (identical(_perfiles, _perfilesClaveDerivados) &&
        _consulta == _consultaClaveDerivados) {
      return;
    }
    _perfilesClaveDerivados = _perfiles;
    _consultaClaveDerivados = _consulta;
    _conteosDerivados = conteosComunidad(_perfiles);
    _visiblesDerivados = filtrarPerfilesComunidad(_perfiles, _consulta);
    // Yunque B (YB-FLU-05): esNuevo compara instantes: el
    // instante real UTC, no la hora de pared habanera.
    _nuevosDerivados =
        _perfiles.where((p) => p.esNuevo(ahoraUtcReal())).length;
  }

  Widget _listaConBuscador() {
    _asegurarDerivadosPerfiles();
    final conteos = _conteosDerivados!;
    final visibles = _visiblesDerivados;
    final nuevos = _nuevosDerivados;
    // SL-10 G13-5: la cabecera va INTEGRADA en el scroll
    // (antes quedaba fija sobre la lista y empujaba la
    // primera tarjeta muy abajo en pantallas de 360 dp):
    // al bajar, la cabecera se va con la lista.
    final cabecera = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'El cliente manda sobre sus datos: '
            'desde aquí solo puedes ocultar un '
            'perfil del directorio (y deshacerlo) '
            'y retirar un Nick inadecuado. '
            'Lo que cada cliente apagó no se ve '
            'ni aquí.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: 10),
          Text(
            '${conteos.conVitrina} con vitrina '
            'de $_totalClientes clientes · '
            '${conteos.visibles} visibles en el directorio · '
            '${conteos.ocultosPorTi} ocultos por ti',
            style: AppTexto.secundario
                .copyWith(fontWeight: FontWeight.w700),
          ),
          if (nuevos > 0) ...[
            const SizedBox(height: AppEspacio.sm),
            // F2E-32: fuera el Chip ornamental sin
            // onPressed — el contador va en la pastilla
            // de la casa, en la misma línea de conteos.
            Row(children: [
              BadgeModuloPanel(valor: nuevos),
              const SizedBox(width: AppEspacio.sm),
              Text(
                nuevos == 1
                    ? 'perfil nuevo esta semana'
                    : 'perfiles nuevos esta semana',
                style: AppTexto.secundario,
              ),
            ]),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _busquedaCtrl,
            decoration: InputDecoration(
              labelText: 'Buscar por nombre',
              hintText: 'Buscar por nombre…',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _consulta.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpiar búsqueda',
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _busquedaCtrl.clear();
                        setState(() => _consulta = '');
                      },
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _consulta = v),
          ),
          const SizedBox(height: AppEspacio.xs),
        ],
      ),
    );
    if (visibles.isEmpty) {
      return Column(
        children: [
          cabecera,
          Expanded(
            child: _mensaje(
              'Ningún perfil coincide con «$_consulta».',
              reintento: () {
                _busquedaCtrl.clear();
                setState(() => _consulta = '');
              },
              accionTexto: 'Limpiar búsqueda',
            ),
          ),
        ],
      );
    }
    return RefrescoIron(
      onRefresh: _refrescarPanel,
      // 1.49 (A10-02·l): construcción perezosa — la
      // cabecera es el ítem 0 y cada tarjeta se construye
      // al entrar en pantalla (antes el ListView con
      // hijos construía todas las tarjetas de la
      // comunidad en cada build). El hueco horizontal de
      // 16 y el aire superior de 8 de la primera tarjeta
      // son los del Padding+Column anteriores.
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: visibles.length + 1,
        itemBuilder: (ctx, i) {
          if (i == 0) return cabecera;
          return Padding(
            padding: EdgeInsets.fromLTRB(16, i == 1 ? 8 : 0, 16, 0),
            child: _tarjeta(visibles[i - 1]),
          );
        },
      ),
    );
  }

  String _fechaCorta(String? iso) => fechaCortaHabana(iso);

  /// FB-20: el destino al tocar una tarjeta de perfil —
  /// la ficha del cliente en Gestión.
  void _abrirFichaDe(PerfilComunidadAdmin p) {
    final abrir = widget.abrirFicha;
    if (abrir != null) {
      abrir(p.clienteId);
      return;
    }
    Navigator.of(context).push(RutaIron(
      builder: (_) => FichaScreen(clienteId: p.clienteId),
    ));
  }

  Widget _tarjeta(PerfilComunidadAdmin p) {
    final estado = p.ocultoAdmin
        ? 'Oculto por administración'
        : p.visible
            ? 'Visible en el directorio'
            : 'Vitrina apagada (no aparece)';
    final ocupada = _ocupados.contains('p${p.clienteId}') ||
        _ocupados.contains('n${p.clienteId}');
    // 1.40 (ADJ-SISG-10): Tarjeta de la casa (su InkWell
    // propio sustituye al Card+InkWell a mano).
    // FB-20: tocar la tarjeta abre la ficha del cliente;
    // los botones de la tarjeta (Ver perfil, Borrar
    // Nick, Ocultar/Mostrar) siguen siendo suyos y no
    // disparan la navegación.
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Tarjeta(
        // F2E-32: con la tarjeta ocupada, también su
        // toque se inmoviliza (no solo sus botones).
        onTap: ocupada ? null : () => _abrirFichaDe(p),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    p.nick == null
                        ? p.nombre
                        : '${p.nombre} · «${p.nick}»',
                    style: AppTexto.subtitulo
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                ChipEstado.semantico(
                  texto: estado,
                  significado: p.ocultoAdmin
                      ? SignificadoChip.error
                      : p.visible
                          ? SignificadoChip.exito
                          : SignificadoChip.neutral,
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${p.bloquesActivos.isEmpty ? '' : 'Comparte: ${p.bloquesActivos.join(', ')}\n'}'
              '${p.altaEn == null ? '' : 'En la Comunidad desde el ${_fechaCorta(p.altaEn)}'}',
              style: const TextStyle(height: 1.35),
            ),
            Row(
              children: [
                TextButton(
                  onPressed:
                      ocupada ? null : () => _verComoCliente(p),
                  child: const Text('Ver perfil'),
                ),
                const Spacer(),
                if (p.nick != null)
                  TextButton(
                    onPressed:
                        ocupada ? null : () => _borrarNick(p),
                    style: TextButton.styleFrom(
                        foregroundColor:
                            AppColores.errorTexto(context)),
                    child: const Text('Borrar Nick'),
                  ),
                TextButton(
                  onPressed:
                      ocupada ? null : () => _alternarOculto(p),
                  child: Text(p.ocultoAdmin ? 'Mostrar' : 'Ocultar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cuerpoReportes() {
    if (!_reportesCargados) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_falloReportes) {
      return _mensaje(
          'No se pudo cargar la cola de reportes. '
          'Inténtalo de nuevo.',
          reintento: _cargarReportes);
    }
    if (_reportes.isEmpty) {
      return _mensaje('Sin reportes pendientes. '
          'Cuando un cliente reporte un perfil, '
          'aparecerá aquí para resolverlo.');
    }
    return RefrescoIron(
      onRefresh: _refrescarPanel,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _reportes.length,
        itemBuilder: (context, i) => _tarjetaReporte(_reportes[i]),
      ),
    );
  }

  /// La tarjeta autocontenida del reporte (DF-18):
  /// quién, por qué, qué comparte y quién reporta —
  /// y las dos resoluciones sin salir de ella.
  Widget _tarjetaReporte(ReporteComunidadAdmin r) {
    final ocupado = _ocupados.contains('r${r.id}');
    // 1.40 (ADJ-SISG-10): Tarjeta de la casa; fuera la
    // Card cruda (la lógica remota no se toca).
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Tarjeta(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              // F2E-32: la identidad se nombra como en
              // Perfiles — Nombre real · «nick».
              r.reportadoNick == null
                  ? r.reportadoNombreReal
                  : '${r.reportadoNombreReal} · '
                      '«${r.reportadoNick}»',
              style: AppTexto.subtitulo
                  .copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            // F2E-32: el motivo —lo que hay que resolver—
            // va primero y con su peso; fecha y reportante
            // van debajo, en secundario.
            Text(
              motivoReporteTexto(r.motivo),
              style: AppTexto.cuerpo
                  .copyWith(fontWeight: FontWeight.w600),
            ),
            Text(
              '${r.creadoEn == null ? '' : '${_fechaCorta(r.creadoEn)} · '}'
              'Reporta: ${r.reportanteNick ?? r.reportanteNombreReal}'
              '${r.bloquesProyeccion.isEmpty ? '' : '\nComparte: ${r.bloquesProyeccion.join(', ')}'}'
              '${r.reportadoNickAnterior == null ? '' : '\nNick anterior retirado: «${r.reportadoNickAnterior}»'}',
              style: AppTexto.secundario,
            ),
            Row(
              children: [
                const Spacer(),
                TextButton(
                  onPressed: ocupado
                      ? null
                      : () => _resolver(r, 'descartar'),
                  child: const Text('Descartar'),
                ),
                const SizedBox(width: AppEspacio.xs),
                FilledButton(
                  onPressed: ocupado
                      ? null
                      : () => _resolver(r, 'ocultar'),
                  child: const Text('Ocultar perfil'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cuerpoHistorial() {
    if (!_historialCargado) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_falloHistorial) {
      return _mensaje(
          'No se pudo cargar el historial. '
          'Inténtalo de nuevo.',
          reintento: _cargarHistorial);
    }
    if (_historial.isEmpty) {
      return _mensaje('Todavía no hay movimientos '
          'de moderación. Las ocultaciones, los '
          'Nicks retirados y los reportes '
          'resueltos quedarán registrados aquí.');
    }
    return RefrescoIron(
      onRefresh: _refrescarPanel,
      child: ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: _historial.length,
      itemBuilder: (context, i) {
        final e = _historial[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Tarjeta(
            padding: EdgeInsets.zero,
            child: ListTile(
              title: Text(e.accionTexto),
              subtitle: Text(
                '${e.nombreReal ?? 'Cliente'}'
                '${e.nick == null ? '' : ' · «${e.nick}»'}'
                '${e.creadoEn == null ? '' : ' · ${_fechaCorta(e.creadoEn)}'}',
              ),
            ),
          ),
        );
      },
      ),
    );
  }

  Widget _mensaje(String texto,
      {VoidCallback? reintento, String accionTexto = 'Reintentar'}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(texto,
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.4)),
            if (reintento != null) ...[
              const SizedBox(height: 14),
              FilledButton(
                  onPressed: reintento, child: Text(accionTexto)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 1.32 (H-B7-2/B567): la fecha corta (d/m/aaaa) de un
/// instante del servidor, compuesta en hora de La Habana:
/// antes se componía del día/mes/año del instante UTC
/// crudo y un alta de las 21:30 habaneras se pintaba con
/// el día siguiente. Función pura.
String fechaCortaHabana(String? iso) {
  final d = DateTime.tryParse(iso ?? '');
  if (d == null) return '';
  final h = d.isUtc ? aHabana(d) : d;
  return '${h.day}/${h.month}/${h.year}';
}

/// 1.29 (Comunidad C3, COM-25 + DF-27): cuántos
/// reportes de la Comunidad son NUEVOS para el
/// dueño — los pendientes por encima de la marca de
/// vistos que la pantalla de Comunidad guarda al
/// abrirse — para el distintivo de su tarjeta en el
/// Panel sin obligar a entrar. null = no se pudo
/// saber (sin conexión o respuesta degradada):
/// quien llama NO enseña un 0 mentiroso.
Future<int?> contarReportesComunidadNuevos() async {
  try {
    final res = await Supabase.instance.client
        .rpc('admin_comunidad_perfiles')
        .timeout(const Duration(seconds: 12));
    final prefs = await SharedPreferences.getInstance();
    final vistos = prefs.getInt(claveReportesComunidadVistos(
            AuthService().telegramId ?? 0)) ??
        0;
    // 1.32 (H-RPC-5/B1-H5): el {ok:false} devuelve null
    // vía la función pura (antes degradaba a un 0 falso).
    return reportesNuevosDesdeRespuesta(res, vistos);
  } catch (_) {
    return null;
  }
}

/// COM-26: el perfil TAL COMO lo ven los clientes —
/// la proyección pública del servidor, no una
/// reconstrucción local. Si está ocultado, la
/// franja lo dice y la proyección sigue disponible
/// para juzgar antes de «Mostrar». Una sola acción
/// de moderación: Ocultar/Mostrar.
class _VerPerfilComunidadScreen extends StatefulWidget {
  final PerfilComunidadAdmin perfil;
  final Future<Map<String, dynamic>> Function(int clienteId)
      cargar;
  final Future<bool> Function(bool ocultar) ocultar;

  const _VerPerfilComunidadScreen({
    required this.perfil,
    required this.cargar,
    required this.ocultar,
  });

  @override
  State<_VerPerfilComunidadScreen> createState() =>
      _VerPerfilComunidadScreenState();
}

class _VerPerfilComunidadScreenState
    extends State<_VerPerfilComunidadScreen> {
  bool _cargando = true;
  bool _fallo = false;
  bool _aplicando = false;
  Map<String, dynamic> _proyeccion = const {};
  List<String> _apagados = const [];
  late bool _oculto;

  /// A10-29·l (SOL): si el perfil es visible en el
  /// directorio según la respuesta (el flag del propio
  /// cliente, hermano de ocultoAdmin): la pantalla lo
  /// ignoraba y pintaba la proyección como «así lo ven
  /// los clientes» aunque el cliente lo tuviera oculto.
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _oculto = widget.perfil.ocultoAdmin;
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final json = await widget.cargar(widget.perfil.clienteId);
      if (!mounted) return;
      final v = parseVerPerfilComunidad(json);
      setState(() {
        _proyeccion = v.proyeccion;
        _apagados = v.apagados;
        _oculto = v.ocultoAdmin;
        _visible = v.visible;
        _fallo = !v.ok;
        _cargando = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _fallo = true;
          _cargando = false;
        });
      }
    }
  }

  Future<void> _alternar() async {
    setState(() => _aplicando = true);
    // (1.36 H-B4 136-969) el estado se libera SIEMPRE
    // (finally) y un fallo de transporte también avisa:
    // antes un throw dejaba el botón muerto en
    // «Aplicando…» para siempre y sin decir nada.
    bool ok;
    try {
      ok = await widget.ocultar(!_oculto);
    } catch (e) {
      AppLog.error('ui', 'comunidad_alternar_fallo', d: '$e');
      ok = false;
    } finally {
      if (mounted) setState(() => _aplicando = false);
    }
    if (!mounted) return;
    setState(() {
      if (ok) _oculto = !_oculto;
    });
    // SL-10 G13-7: el aviso de la casa, no SnackBar crudo.
    mostrarSnack(
      context,
      ok
          ? (_oculto
              ? 'Perfil ocultado del directorio.'
              : 'Perfil visible de nuevo.')
          : 'El servidor no aplicó el cambio. '
              'Inténtalo de nuevo.',
      significado:
          ok ? SignificadoChip.exito : SignificadoChip.error,
    );
  }

  String _resumenBloque(String clave, dynamic v) {
    if (v is Map) {
      switch (clave) {
        case 'marcas':
          final lista = v['lista'];
          return lista is List
              ? '${lista.length} marcas publicadas'
              : 'Marcas publicadas';
        case 'actividad':
          return v['ultima'] != null
              ? 'Última sesión: ${v['ultima']}'
              : 'Actividad reciente';
        case 'rutina':
          return 'Rutina: ${v['nombre'] ?? 'sin nombre'}';
        case 'constancia':
          return 'Constancia verificada'
              '${v['dias'] != null ? ' · ${v['dias']} días' : ''}';
        case 'nivel':
          return 'Nivel: ${v['etiqueta'] ?? v['nivel'] ?? ''}';
        case 'logros':
          final s = v['sello'];
          final n = s is List ? s.length : 0;
          final vales = v['vales'];
          final nv = vales is List ? vales.length : 0;
          return '$n insignias · $nv vales';
      }
    }
    return 'Compartido';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.perfil;
    return Scaffold(
      appBar: appBarIron( 'Así lo ven los clientes'),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _fallo
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'No se pudo cargar la vista '
                          'pública de este perfil.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: () {
                            setState(() => _cargando = true);
                            _cargar();
                          },
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding:
                      const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    if (_oculto)
                      Container(
                        padding:
                            const EdgeInsets.all(AppEspacio.md),
                        margin: const EdgeInsets.only(
                            bottom: AppEspacio.md),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .errorContainer,
                          borderRadius: BorderRadius.circular(
                              AppRadio.md),
                        ),
                        child: const Text(
                          'Oculto por administración: '
                          'los clientes NO ven este '
                          'perfil. Esto es lo que se '
                          'vería si lo muestras.',
                        ),
                      ),
                    if (!_visible)
                      Container(
                        padding:
                            const EdgeInsets.all(AppEspacio.md),
                        margin: const EdgeInsets.only(
                            bottom: AppEspacio.md),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .errorContainer,
                          borderRadius: BorderRadius.circular(
                              AppRadio.md),
                        ),
                        child: const Text(
                          'No visible en el directorio: '
                          'el cliente no comparte su '
                          'perfil, así que los clientes '
                          'NO ven este perfil ni sus '
                          'bloques.',
                        ),
                      ),
                    Text(
                      '${_proyeccion['identidad'] ?? p.nombre}',
                      style: AppTexto.titulo,
                    ),
                    Text(
                      'Nombre real: ${p.nombre}'
                      '${p.nick == null ? '' : ' · Nick: «${p.nick}»'}',
                      style: const TextStyle(height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    if (_visible &&
                        _proyeccion.entries.any((e) => !const {
                          'cliente_id',
                          'color_idx',
                          'identidad',
                          'foto',
                          'es_nuevo',
                          'reducido',
                          'ok',
                        }.contains(e.key))) ...[
                      Text(
                        'LO QUE COMPARTE',
                        style: AppTexto.etiqueta.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6),
                      ),
                      const SizedBox(height: 6),
                    ],
                    for (final e in _proyeccion.entries)
                      if (_visible &&
                          !const {
                            'cliente_id',
                            'color_idx',
                            'identidad',
                            'foto',
                            'es_nuevo',
                            'reducido',
                            'ok',
                          }.contains(e.key))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          // SL-10 G13-1: etiqueta humana
                          // por clave, no la clave cruda.
                          title: Text(
                              etiquetaBloqueComunidad(e.key)),
                          subtitle:
                              Text(_resumenBloque(e.key, e.value)),
                        ),
                    if (_visible && _apagados.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        'APAGADO POR EL CLIENTE: NO SE COMPARTE',
                        style: AppTexto.etiqueta.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6),
                      ),
                      const SizedBox(height: 6),
                      // SL-10 G13-1: también en humano.
                      Text(_apagados
                          .map(etiquetaBloqueComunidad)
                          .join(', ')),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _aplicando ? null : _alternar,
                      child: Text(
                          _oculto ? 'Mostrar' : 'Ocultar'),
                    ),
                  ],
                ),
    );
  }
}
