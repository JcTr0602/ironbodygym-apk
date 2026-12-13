/// VER-6 (panel «Versiones de las apps»): el control del
/// dueño sobre el aviso de versión, en Administración.
///
///  * Umbrales por app (Clientes y Gestión): última,
///    mínima, inicio de la mínima (la gracia) y nota —
///    son DATOS de la configuración del gym (VER-1): se
///    guardan con guardarConfigGym, suben con la sync y
///    el puente los publica a las apps. Vacío = sin
///    fijar; sin ningún umbral, el mecanismo está
///    desarmado y nadie recibe aviso.
///  * La FLOTA de clientes: cada cliente con la versión
///    que su app registró y su último acceso (la foto de
///    AccesoAppCache, la misma de las fichas), con
///    conteos por versión, buscador y filtro por versión.
///  * Al fijar la mínima de Clientes, la pantalla dice
///    cuántos clientes quedan por debajo ANTES de
///    guardar.
///  * G41-VERSIONES (P2 del actualizador, diseño §6.2):
///    las RELEASES de Clientes (tabla app_releases) con
///    su gobierno de oleada — activar por fases con la
///    estimación de afectados antes de confirmar, pausar
///    y revocar — vía las RPC admin_releases_listar /
///    admin_release_accion (puerta de dueño en el
///    servidor). Las releases nacen en borrador desde el
///    pipeline; aquí no se sube ninguna APK.
///
/// El mecanismo SOLO notifica (decisión de Jc
/// 2026-11-26): ni aquí ni en las apps se bloquea nada;
/// la mínima solo endurece el texto del aviso. Activar
/// una release tampoco sube la mínima: son acciones
/// separadas (diseño §5.2).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../acceso_app_cache.dart';
import '../app_log.dart';
import '../bloque2_resto.dart';
import '../localdb.dart';
import '../tiempo.dart';
import '../version_aviso.dart';
import '../sis_admin.dart';
import '../versiones_flota.dart';
import '../versiones_releases.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';

class VersionesAppsScreen extends StatefulWidget {
  /// Costuras de la sección de releases (tests): si son
  /// null, la pantalla usa las RPC reales de Supabase.
  final Future<Map<String, dynamic>> Function()? cargarReleases;
  final Future<Map<String, dynamic>> Function(
      Map<String, dynamic> payload)? ejecutarAccionRelease;

  const VersionesAppsScreen({
    super.key,
    this.cargarReleases,
    this.ejecutarAccionRelease,
  });

  @override
  State<VersionesAppsScreen> createState() =>
      _VersionesAppsScreenState();
}

class _VersionesAppsScreenState extends State<VersionesAppsScreen> {
  Map<String, dynamic> _ajustes = const {};
  bool _cargando = true;
  bool _errorCarga = false;
  List<AccesoCliente>? _flota;
  bool _flotaCargando = false;

  final _busquedaCtrl = TextEditingController();
  String? _filtroVersion; // null = todas; '' = sin registrar

  // Umbrales por app: prefijo de las claves de ajustes.
  final _ctrls = <String, Map<String, TextEditingController>>{
    'clientes': {
      'ultima': TextEditingController(),
      'minima': TextEditingController(),
      'desde': TextEditingController(),
      'nota': TextEditingController(),
    },
    'gestion': {
      'ultima': TextEditingController(),
      'minima': TextEditingController(),
      'desde': TextEditingController(),
      'nota': TextEditingController(),
    },
  };
  final _estadoGuardado = <String, String>{};
  final _guardando = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    for (final m in _ctrls.values) {
      for (final c in m.values) {
        c.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final ajustes = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      setState(() {
        _ajustes = ajustes;
        _cargando = false;
        _errorCarga = false;
      });
      _rellenarCtrls();
    } catch (e) {
      AppLog.error('versiones', 'cargar_ajustes_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _errorCarga = true;
        _cargando = false;
      });
    }
    await _cargarFlota();
  }

  /// Rellena los campos desde los ajustes guardados.
  /// 1.49 (A4B-19): con [soloApp], solo se rellenan los
  /// campos de ESA app — el relleno tras guardar ya no
  /// pisa lo tecleado en la tarjeta de la otra app
  /// mientras la red respondía.
  void _rellenarCtrls({String? soloApp}) {
    for (final app in _ctrls.keys) {
      if (soloApp != null && app != soloApp) continue;
      final m = _ctrls[app]!;
      m['ultima']!.text = '${_ajustes['${app}_version_ultima'] ?? ''}';
      m['minima']!.text = '${_ajustes['${app}_version_minima'] ?? ''}';
      m['desde']!.text =
          '${_ajustes['${app}_version_minima_desde'] ?? ''}';
      m['nota']!.text = '${_ajustes['${app}_version_nota'] ?? ''}';
    }
  }

  Future<void> _cargarFlota() async {
    if (_flotaCargando) return;
    setState(() => _flotaCargando = true);
    try {
      await AccesoAppCache.instance.cargar();
    } catch (_) {
      // La foto persistida queda si la red falla.
    }
    if (!mounted) return;
    setState(() {
      _flota = AccesoAppCache.instance.todos;
      _flotaCargando = false;
    });
  }

  /// G41-VERSIONES: lectura real de las releases. Una
  /// RPC que el servidor aún no conoce (PGRST202) se
  /// traduce a SERVIDOR_SIN_SOPORTE: la sección lo dice
  /// en llano y el resto de la pantalla sigue viva.
  Future<Map<String, dynamic>> _cargarReleasesReal() async {
    try {
      final res = await Supabase.instance.client
          .rpc('admin_releases_listar')
          .timeout(const Duration(seconds: 12));
      if (res is Map) return Map<String, dynamic>.from(res);
      throw StateError(
          'admin_releases_listar: respuesta no es un mapa');
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') {
        return {'ok': false, 'error': 'SERVIDOR_SIN_SOPORTE'};
      }
      rethrow;
    }
  }

  /// G41-VERSIONES: acción real sobre una release
  /// (activar/pausar/revocar) por admin_release_accion.
  Future<Map<String, dynamic>> _ejecutarAccionReleaseReal(
      Map<String, dynamic> payload) async {
    try {
      final res = await Supabase.instance.client
          .rpc('admin_release_accion', params: payload)
          .timeout(const Duration(seconds: 12));
      if (res is Map) return Map<String, dynamic>.from(res);
      return {};
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') {
        return {'ok': false, 'error': 'SERVIDOR_SIN_SOPORTE'};
      }
      rethrow;
    }
  }

  /// Guarda los umbrales de [app] ('clientes'|'gestion').
  /// Solo viajan las claves que cambiaron; vacío = se
  /// retira el umbral. La validación es la misma del
  /// servidor (VER-1): versión juzgable o vacío; la
  /// fecha de gracia, fecha AAAA-MM-DD o instante ISO.
  Future<void> _guardarUmbrales(String app) async {
    // A4B-23 (1.49): guarda de curso al entrar — el
    // botón se deshabilita tras el rebuild, pero un
    // doble toque en la misma ventana de frame colaba
    // un segundo guardado completo.
    if (_guardando[app] == true) return;
    final m = _ctrls[app]!;
    final ultima = m['ultima']!.text.trim();
    final minima = m['minima']!.text.trim();
    final desde = m['desde']!.text.trim();
    final nota = m['nota']!.text.trim();
    String? error;
    if (ultima.isNotEmpty && !esVersionJuzgable(ultima)) {
      error = 'La «última versión» no es una versión válida '
          '(algo como 1.0 o 0.12.0).';
    } else if (minima.isNotEmpty && !esVersionJuzgable(minima)) {
      error = 'La «versión mínima» no es una versión válida '
          '(algo como 1.0 o 0.12.0).';
    } else if (desde.isNotEmpty &&
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(desde) &&
        DateTime.tryParse(desde) == null) {
      error = 'El inicio de la mínima debe ser una fecha '
          '(AAAA-MM-DD) o un instante ISO completo.';
    } else if (nota.length > 280) {
      error = 'La nota no puede pasar de 280 caracteres.';
    }
    if (error != null) {
      setState(() => _estadoGuardado[app] = error!);
      return;
    }
    final cambios = <String, dynamic>{};
    void poner(String clave, String valor) {
      final actual = '${_ajustes[clave] ?? ''}';
      if (actual != valor) cambios[clave] = valor;
    }

    poner('${app}_version_ultima', ultima);
    poner('${app}_version_minima', minima);
    poner('${app}_version_minima_desde', desde);
    poner('${app}_version_nota', nota);
    if (cambios.isEmpty) {
      setState(() => _estadoGuardado[app] = 'Sin cambios.');
      return;
    }
    setState(() => _guardando[app] = true);
    // A4B-20 (1.49): guardar y recargar son pasos
    // distintos — si el guardado ya tuvo éxito, un fallo
    // de la recarga NO se anuncia como «no se pudo
    // guardar» (falso fallo sobre los umbrales de toda
    // la flota).
    try {
      await guardarConfigGym(cambios);
    } catch (e) {
      AppLog.error('versiones', 'guardar_umbrales_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _guardando[app] = false;
        // F2G-36: el mensaje se distingue y no escupe la
        // excepción cruda (el detalle queda en el registro).
        _estadoGuardado[app] =
            'No se pudo guardar. Revisa la conexión y reinténtalo.';
      });
      return;
    }
    try {
      final ajustes = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      setState(() {
        _ajustes = ajustes;
        _guardando[app] = false;
        _estadoGuardado[app] = 'Guardado. Sube con la '
            'próxima sincronización y el aviso llega a '
            'las apps al bajarlo.';
      });
      _rellenarCtrls(soloApp: app);
    } catch (e) {
      AppLog.error('versiones', 'recargar_ajustes_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _guardando[app] = false;
        _estadoGuardado[app] = 'Guardado. La pantalla no '
            'pudo recargar los ajustes: sal y vuelve a '
            'entrar para verlos.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Versiones de las apps'),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _errorCarga
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                          'No se pudieron leer los ajustes.'),
                      TextButton(
                        onPressed: () {
                          setState(() => _cargando = true);
                          _cargar();
                        },
                        child: const Text('Reintentar'),
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(AppEspacio.md),
                  children: [
                    const Text(
                      'El aviso de versión SOLO notifica: '
                      'ninguna app se bloquea, ni siquiera '
                      'bajo la mínima. La mínima solo hace '
                      'el aviso más insistente.',
                      style: AppTexto.secundario,
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    // A4B-01 (1.49): cada tarjeta de
                    // umbrales se reconstruye SOLA al
                    // teclear (StatefulBuilder), no la
                    // pantalla entera con la flota.
                    StatefulBuilder(
                      builder: (context, refrescar) =>
                          _seccionUmbrales('clientes', 'App de Clientes',
                              refrescar: refrescar),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    StatefulBuilder(
                      builder: (context, refrescar) =>
                          _seccionUmbrales('gestion', 'App de Gestión',
                              refrescar: refrescar),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    SeccionReleasesActualizador(
                      cargarReleases: widget.cargarReleases ??
                          _cargarReleasesReal,
                      ejecutarAccion: widget.ejecutarAccionRelease ??
                          _ejecutarAccionReleaseReal,
                      flota: _flota,
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    StatefulBuilder(
                      builder: (context, refrescar) =>
                          _seccionFlota(refrescar: refrescar),
                    ),
                  ],
                ),
    );
  }

  /// F2G-36: ¿los campos de [app] difieren de lo guardado?
  bool _hayCambios(String app) {
    final m = _ctrls[app]!;
    return m['ultima']!.text.trim() !=
            '${_ajustes['${app}_version_ultima'] ?? ''}' ||
        m['minima']!.text.trim() !=
            '${_ajustes['${app}_version_minima'] ?? ''}' ||
        m['desde']!.text.trim() !=
            '${_ajustes['${app}_version_minima_desde'] ?? ''}' ||
        m['nota']!.text.trim() !=
            '${_ajustes['${app}_version_nota'] ?? ''}';
  }

  Widget _seccionUmbrales(String app, String titulo,
      {StateSetter? refrescar}) {
    final void Function(void Function()) repintar =
        refrescar ?? setState;
    final m = _ctrls[app]!;
    final minimaTxt = m['minima']!.text.trim();
    final afectados = app == 'clientes' && _flota != null
        ? afectadosPorMinima(_flota!, minimaTxt)
        : const <AccesoCliente>[];
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo, style: AppTexto.titulo),
          const SizedBox(height: AppEspacio.sm),
          // 1.49 (A4B-19): mientras esta app guarda, sus
          // campos no se tocan — lo tecleado durante la
          // espera de red se perdía en silencio al
          // rellenar con lo guardado.
          CampoTexto(
            controller: m['ultima']!,
            etiqueta: 'Última versión (la buena)',
            soloLectura: _guardando[app] == true,
            onChanged: (_) => repintar(() {}),
          ),
          CampoTexto(
            controller: m['minima']!,
            etiqueta: 'Versión mínima',
            soloLectura: _guardando[app] == true,
            onChanged: (_) => repintar(() {}),
          ),
          if (app == 'clientes' &&
              minimaTxt.isNotEmpty &&
              esVersionJuzgable(minimaTxt))
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Text(
                afectados.isEmpty
                    ? 'Ningún cliente con versión registrada '
                        'queda bajo esa mínima.'
                    : 'Bajo esa mínima quedan '
                        '${afectados.length} '
                        '${afectados.length == 1 ? 'cliente' : 'clientes'} '
                        'con versión registrada: recibirán el '
                        'aviso fuerte (sin bloqueo).',
                style: AppTexto.secundario,
              ),
            ),
          // F2G-36: la fecha se ELIGE con el selector del
          // sistema, junto a su campo (la ayuda de formato
          // queda en la etiqueta).
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: CampoTexto(
                  controller: m['desde']!,
                  etiqueta: 'La mínima rige desde (AAAA-MM-DD, '
                      'opcional: antes hay gracia)',
                  soloLectura: _guardando[app] == true,
                  onChanged: (_) => repintar(() {}),
                ),
              ),
              IconButton(
                tooltip: 'Elegir la fecha',
                icon: const Icon(Icons.calendar_month_rounded),
                // 1.49 (A4B-19): el selector también escribe
                // el campo: deshabilitado mientras se guarda.
                onPressed: _guardando[app] == true
                    ? null
                    : () async {
                  final actual =
                      DateTime.tryParse(m['desde']!.text.trim());
                  // A4B-22 (1.49): la fecha tecleada
                  // puede caer fuera del rango del
                  // selector (2023/2031): se ajusta al
                  // rango antes de abrirlo o el assert
                  // del selector rompe la pantalla.
                  var inicial = actual ?? ahoraHabana();
                  if (inicial.isBefore(DateTime(2024))) {
                    inicial = DateTime(2024);
                  }
                  if (inicial.isAfter(DateTime(2030, 12, 31))) {
                    inicial = DateTime(2030, 12, 31);
                  }
                  final elegida = await showDatePicker(
                    context: context,
                    initialDate: inicial,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2030),
                  );
                  if (elegida == null) return;
                  final mm =
                      elegida.month.toString().padLeft(2, '0');
                  final dd = elegida.day.toString().padLeft(2, '0');
                  m['desde']!.text = '${elegida.year}-$mm-$dd';
                  repintar(() {});
                },
              ),
            ],
          ),
          CampoTexto(
            controller: m['nota']!,
            etiqueta: 'Nota del aviso (opcional)',
            soloLectura: _guardando[app] == true,
            onChanged: (_) => repintar(() {}),
          ),
          if (_estadoGuardado[app] != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(_estadoGuardado[app]!,
                style: AppTexto.secundario),
          ],
          const SizedBox(height: AppEspacio.sm),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              // F2G-36: un «Guardar» por tarjeta que NOMBRA
              // su app y solo se activa con cambios reales
              // (antes: dos «Guardar umbrales» idénticos y
              // siempre habilitados).
              onPressed: _guardando[app] == true || !_hayCambios(app)
                  ? null
                  : () => _guardarUmbrales(app),
              child: _guardando[app] == true
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2),
                        ),
                        SizedBox(width: AppEspacio.sm),
                        Text('Guardando…'),
                      ],
                    )
                  : Text(app == 'clientes'
                      ? 'Guardar umbrales de Clientes'
                      : 'Guardar umbrales de Gestión'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _seccionFlota({StateSetter? refrescar}) {
    final void Function(void Function()) repintar =
        refrescar ?? setState;
    final flota = _flota;
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Flota de clientes',
                    style: AppTexto.titulo),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Actualizar la flota',
                onPressed: _flotaCargando ? null : _cargarFlota,
              ),
            ],
          ),
          if (flota == null)
            const Text(
              'La flota aún no se ha podido cargar.',
              style: AppTexto.secundario,
            )
          else ...[
            _chipsFlota(flota, repintar),
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: _busquedaCtrl,
              etiqueta: 'Buscar por nombre o teléfono',
              onChanged: (_) => repintar(() {}),
            ),
            const SizedBox(height: AppEspacio.sm),
            // A4B-02 (1.49): las filas de la flota se
            // construyen perezosamente (ListView.builder
            // con shrinkWrap dentro de la tarjeta) y cada
            // una lleva su ValueKey por cliente.
            _listaFlota(flota),
          ],
        ],
      ),
    );
  }

  Widget _chipsFlota(List<AccesoCliente> flota,
      [void Function(void Function())? repintar]) {
    final conteos = conteoPorVersion(flota);
    final sin = sinVersionRegistrada(flota);
    Widget chip(String etiqueta, String? valor) => ChoiceChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
          label: Text(etiqueta),
          selected: _filtroVersion == valor,
          onSelected: (_) => (repintar ?? setState)(
              () => _filtroVersion = valor),
        );
    return Wrap(
      spacing: AppEspacio.sm,
      runSpacing: AppEspacio.xs,
      children: [
        chip('Todas (${flota.length})', null),
        for (final c in conteos)
          if (c.clientes > 0)
            chip('${c.version} · ${c.clientes}', c.version),
        // F2G-36: un chip en cero no ocupa espacio
        // permanente.
        if (sin > 0) chip('Sin registrar · $sin', ''),
      ],
    );
  }

  Widget _listaFlota(List<AccesoCliente> flota) {
    final visibles = filtrarFlota(
      flota,
      texto: _busquedaCtrl.text,
      version: _filtroVersion,
    );
    if (visibles.isEmpty) {
      return const Text('Ningún cliente coincide con ese filtro.',
          style: AppTexto.secundario);
    }
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: visibles.length,
      itemBuilder: (context, i) => _filaFlota(visibles[i]),
    );
  }

  Widget _filaFlota(AccesoCliente a) {
    String dos(int n) => n.toString().padLeft(2, '0');
    final d = a.ultimoAccesoEn;
    final accesoTxt = d == null
        ? 'sin acceso registrado'
        : 'último acceso ${dos(d.day)}/${dos(d.month)}/${d.year} '
            '${dos(d.hour)}:${dos(d.minute)}';
    final version = versionFlotaDe(a);
    return ListTile(
      key: ValueKey<int>(a.clienteId),
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(a.nombre.isEmpty ? 'Cliente ${a.clienteId}' : a.nombre),
      subtitle: Text(accesoTxt),
      trailing: Text(
        version ?? 'sin registrar',
        style: AppTexto.cuerpo.copyWith(
          fontWeight: FontWeight.w600,
          color: version == null
              ? AppColores.textoSecundario(context)
              : AppColores.texto(context),
        ),
      ),
    );
  }
}

/// G41-VERSIONES · Sección «Actualizaciones de Clientes»
/// del panel: la lista de releases del actualizador con
/// su gobierno de oleada (diseño §6.2). Vive dentro de la
/// pantalla existente, no es otra consola. Las costuras
/// [cargarReleases]/[ejecutarAccion] son las RPC reales
/// en producción y dobles en los tests; [flota] alimenta
/// la estimación de afectados de cada fase (si aún no
/// cargó, el diálogo lo dice y no estima a ciegas).
class SeccionReleasesActualizador extends StatefulWidget {
  final Future<Map<String, dynamic>> Function() cargarReleases;
  final Future<Map<String, dynamic>> Function(
      Map<String, dynamic> payload) ejecutarAccion;
  final List<AccesoCliente>? flota;

  const SeccionReleasesActualizador({
    super.key,
    required this.cargarReleases,
    required this.ejecutarAccion,
    required this.flota,
  });

  @override
  State<SeccionReleasesActualizador> createState() =>
      _SeccionReleasesActualizadorState();
}

class _SeccionReleasesActualizadorState
    extends State<SeccionReleasesActualizador> {
  List<ReleaseActualizacion>? _releases;
  bool _cargando = true;
  String? _error;
  String? _mensaje;
  bool _actuando = false;

  /// A4B-24 (1.49): token de secuencia de las cargas —
  /// una respuesta vieja que llega tras una más nueva
  /// (o tras la recarga de una acción) no pisa la lista.
  int _secuenciaCarga = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final secuencia = ++_secuenciaCarga;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final res = await widget.cargarReleases();
      if (!mounted || secuencia != _secuenciaCarga) return;
      final codigo = errorDeRespuestaReleases(res);
      setState(() {
        _cargando = false;
        if (codigo != null) {
          _error = mensajeErrorRelease(codigo);
        } else {
          // N141-05-04: admin_releases_listar devuelve las
          // releases de TODAS las apps y esta sección solo
          // gobierna la de Clientes (su rótulo, su flota y
          // su estimación son de Clientes): el filtro vive
          // aquí, al cargar.
          _releases = releasesDeRespuesta(res)
              .where((r) => r.app == 'clientes')
              .toList();
        }
      });
    } catch (e) {
      AppLog.error('versiones', 'cargar_releases_fallo', d: '$e');
      if (!mounted || secuencia != _secuenciaCarga) return;
      setState(() {
        _cargando = false;
        _error = 'No se pudieron cargar las actualizaciones. '
            'Revisa la conexión e inténtalo de nuevo.';
      });
    }
  }

  /// Ejecuta una acción ya confirmada y deja el resultado
  /// en la sección; la lista se recarga siempre (la verdad
  /// es el servidor, también cuando la acción rebota).
  /// N141-05-02: [_actuando] se libera SOLO cuando la
  /// recarga termina — antes los botones del estado viejo
  /// quedaban interactivos durante la recarga y el
  /// resultado de la acción se juzgaba contra una lista
  /// que aún no lo reflejaba.
  Future<void> _ejecutar(
      ReleaseActualizacion r, AccionRelease accion,
      {int? porcentaje}) async {
    setState(() {
      _actuando = true;
      _mensaje = null;
    });
    // P-GES-79: el éxito NO se anuncia al responder la RPC:
    // se anuncia solo si la RECARGA lo confirma en la lista
    // (exitoReleaseConfirmado). El texto de éxito queda
    // pendiente hasta comprobarlo contra la lista nueva.
    String? exitoPendiente;
    String faseEsperada = r.estado;
    try {
      final res = await widget.ejecutarAccion(payloadAccionRelease(
          id: r.id, accion: accion, porcentaje: porcentaje));
      if (!mounted) return;
      final codigo = errorDeRespuestaReleases(res);
      if (codigo != null) {
        setState(() => _mensaje = mensajeErrorRelease(codigo));
      } else if (accion == AccionRelease.activar) {
        faseEsperada = 'activa';
        final previa = versionPausadaPrevia(res);
        exitoPendiente = 'La versión ${r.versionName} quedó activa '
            'en la fase del $porcentaje %.'
            '${previa == null ? '' : ' La versión $previa, que estaba activa, quedó pausada.'}';
      } else if (accion == AccionRelease.pausar) {
        faseEsperada = 'pausada';
        exitoPendiente = 'La versión ${r.versionName} quedó pausada: '
            'no se ofrecen descargas nuevas.';
      } else {
        faseEsperada = 'revocada';
        exitoPendiente = 'La versión ${r.versionName} quedó revocada: '
            'ningún teléfono podrá instalarla.';
      }
    } catch (e) {
      AppLog.error('versiones', 'accion_release_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _mensaje = 'No se pudo completar la acción. '
            'Revisa la conexión e inténtalo de nuevo.';
      });
    }
    await _cargar();
    if (!mounted) return;
    setState(() {
      _actuando = false;
      if (exitoPendiente != null) {
        final confirmada = exitoReleaseConfirmado(
          releaseId: r.id,
          faseEsperada: faseEsperada,
          listaRecargada: [
            for (final x in _releases ?? const <ReleaseActualizacion>[])
              {'id': x.id, 'fase': x.estado},
          ],
        );
        _mensaje = confirmada
            ? exitoPendiente
            : 'La acción se envió, pero la lista recargada aún '
                'no muestra la versión ${r.versionName} como '
                '$faseEsperada. Revisa la lista antes de darla '
                'por hecha.';
      }
    });
  }

  Future<void> _confirmarActivar(ReleaseActualizacion r) async {
    // N141-05-04 (defensa en profundidad): el servidor
    // solo pausa la activa de la MISMA app; el aviso
    // «quedará pausada» compara también la app de la fila.
    final otraActiva = _releases
        ?.where((x) => x.esActiva && x.id != r.id && x.app == r.app)
        .firstOrNull;
    // N141-05-05: el diálogo solo ofrece fases
    // ESTRICTAMENTE MAYORES que la vigente — bajar la
    // cohorte expulsaría de la oferta a quien aún no
    // entró, contra lo que el propio texto del diálogo
    // promete, y confirmar la vigente en una activa
    // sería una operación nula. Una cohorte no estándar
    // (p. ej. 10 %) se muestra como valor actual de solo
    // lectura, nunca se rebaja a 5 en silencio.
    final fasesOfrecidas = [
      for (final f in fasesReleaseSugeridas)
        if (f > r.cohortPercent) f,
    ];
    // Valor inicial: al subir fase (activa), la menor
    // fase ofrecida; al reanudar (pausada), su propia
    // fase — reanudar en la misma fase es la operación
    // legítima de «Reanudar fase…» y no lleva chip: los
    // chips solo sirven para subirla al reanudar —; al
    // nacer (borrador), la fase de arranque de siempre.
    var porcentaje = r.esActiva
        ? (fasesOfrecidas.isNotEmpty
            ? fasesOfrecidas.first
            : r.cohortPercent)
        : (r.cohortPercent > 0 ? r.cohortPercent : 5);
    final elegido = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, fijar) {
          final flota = widget.flota;
          final est = flota == null
              ? null
              : estimacionFaseRelease(
                  flota: flota, release: r, porcentaje: porcentaje);
          return DialogoApp(
            titulo:
                '${rotuloActivarRelease(r.estado).replaceAll('…', '')} '
                '· ${r.versionName}',
            contenido: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Elige qué parte de los clientes recibirá '
                  'la oferta de actualización. Puedes ampliar '
                  'la fase después; subirla solo añade '
                  'teléfonos, nunca expulsa a quien ya entró.',
                  style: AppTexto.secundario,
                ),
                if (r.cohortPercent > 0) ...[
                  const SizedBox(height: AppEspacio.md),
                  Text(
                    r.esPausada
                        ? 'Fase actual: ${r.cohortPercent} %. '
                            'Si confirmas sin elegir otra '
                            'fase, se reanuda en esa misma.'
                        : 'Fase actual: ${r.cohortPercent} %. '
                            'Solo se ofrecen fases mayores.',
                    style: AppTexto.secundario,
                  ),
                ],
                const SizedBox(height: AppEspacio.md),
                Wrap(
                  spacing: AppEspacio.sm,
                  runSpacing: AppEspacio.xs,
                  children: [
                    for (final f in fasesOfrecidas)
                      ChoiceChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                        label: Text('$f %'),
                        selected: porcentaje == f,
                        onSelected: (_) =>
                            fijar(() => porcentaje = f),
                      ),
                  ],
                ),
                const SizedBox(height: AppEspacio.md),
                if (est == null)
                  const Text(
                    'La flota aún no se ha cargado: no puedo '
                    'estimar cuántos caen en esta fase.',
                    style: AppTexto.secundario,
                  )
                else if (est.elegibles == 0)
                  const Text(
                    'Ningún cliente con versión registrada '
                    'está por debajo de esta versión: la '
                    'fase no alcanzaría a nadie conocido.',
                    style: AppTexto.secundario,
                  )
                else
                  // F2G-36: la cifra que decide (≈N) va
                  // destacada en la estimación y fuera la
                  // jerga interna («cubeta»).
                  Text.rich(
                    TextSpan(
                      style: AppTexto.secundario,
                      children: [
                        TextSpan(
                          text: 'De ${est.conVersion} clientes con '
                              'versión registrada, ${est.elegibles} '
                              'están por debajo de la ${r.versionName}; '
                              'con la fase del $porcentaje % la '
                              'recibirían ',
                        ),
                        TextSpan(
                          text: '≈${est.estimados}',
                          style: AppTexto.subtitulo.copyWith(
                              fontWeight: FontWeight.w800),
                        ),
                        TextSpan(
                          text: ' (estimación según la flota '
                              'conocida). Ya reportan esta versión '
                              'o una mayor: ${est.yaEnNueva}.',
                        ),
                      ],
                    ),
                  ),
                if (otraActiva != null) ...[
                  const SizedBox(height: AppEspacio.md),
                  Text(
                    'La versión ${otraActiva.versionName}, '
                    'hoy activa, quedará pausada.',
                    style: AppTexto.secundario,
                  ),
                ],
              ],
            ),
            acciones: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                // P-GES-79: sin flota usable (aún cargando o en
                // error) no se activa una oleada a ciegas.
                onPressed: activarFaseHabilitado(
                        flota: widget.flota == null
                            ? EstadoFlota.cargando
                            : EstadoFlota.datos)
                    ? () => Navigator.pop(ctx, porcentaje)
                    : null,
                // F2G-36: el botón que confirma dice el
                // MISMO verbo que la fila que abrió el
                // diálogo («Reanudar fase» si está pausada).
                child: Text(
                    rotuloActivarRelease(r.estado).replaceAll('…', '')),
              ),
            ],
          );
        },
      ),
    );
    if (elegido == null || !mounted) return;
    await _ejecutar(r, AccionRelease.activar, porcentaje: elegido);
  }

  Future<void> _confirmarPausar(ReleaseActualizacion r) async {
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Pausar la versión ${r.versionName}',
      mensaje: 'Mientras esté pausada no se ofrecen '
          'descargas nuevas. Quien ya descargó y verificó '
          'la APK puede instalarla. Puedes reanudar la '
          'fase cuando quieras.',
      aceptar: 'Pausar',
      icono: Icons.pause_circle_outline_rounded,
    );
    if (!ok || !mounted) return;
    await _ejecutar(r, AccionRelease.pausar);
  }

  Future<void> _confirmarRevocar(ReleaseActualizacion r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Revocar la versión ${r.versionName}',
        iconoTitulo: Icons.block_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Revocar es definitivo: ningún teléfono '
              'podrá instalar esta versión, ni siquiera '
              'con la APK ya descargada y verificada. '
              'Úsalo solo si el binario salió defectuoso '
              'o inseguro; la salida es publicar una '
              'versión superior corregida.',
              style: AppTexto.cuerpo,
            ),
            const SizedBox(height: AppEspacio.md),
            DeslizarConfirmar(
              texto: 'Desliza para revocar',
              textoConfirmando: 'Revocando…',
              habilitado: true,
              soloConsentimiento: true,
              onConfirmar: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _ejecutar(r, AccionRelease.revocar);
  }

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Actualizaciones de Clientes',
                    style: AppTexto.titulo),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Actualizar la lista',
                onPressed: (_cargando || _actuando) ? null : _cargar,
              ),
            ],
          ),
          const Text(
            'Las versiones nuevas nacen en borrador desde '
            'el pipeline. Desde aquí gobiernas la oleada: '
            'activar por fases, pausar o revocar. Activar '
            'una versión no sube la mínima.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: AppEspacio.sm),
          if (_cargando && _releases == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppEspacio.md),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null && _releases == null) ...[
            Text(_error!, style: AppTexto.secundario),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _cargar,
                child: const Text('Reintentar'),
              ),
            ),
          ] else if (_releases == null || _releases!.isEmpty)
            const Text(
              'Aún no hay actualizaciones registradas. '
              'Cuando el pipeline publique una versión, '
              'aparecerá aquí en borrador.',
              style: AppTexto.secundario,
            )
          else ...[
            // N141-05-02: con lista ya pintada, un fallo de
            // recarga no puede quedar invisible (antes el
            // error solo se pintaba sin lista): la lista
            // vieja se queda, pero AVISADA de que está vieja.
            if (_error != null) ...[
              Text(
                'No se pudo actualizar la lista; lo que ves '
                'puede estar viejo. $_error',
                style: AppTexto.secundario.copyWith(
                  color: AppColores.rojoDe(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppEspacio.xs),
            ],
            for (final r in _releases!) _filaRelease(r),
          ],
          if (_mensaje != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(_mensaje!, style: AppTexto.secundario),
          ],
        ],
      ),
    );
  }

  Widget _filaRelease(ReleaseActualizacion r) {
    final colorEstado = r.esActiva
        ? AppColores.verdeDe(context)
        : r.esPausada
            ? AppColores.ambarDe(context)
            : r.esRevocada
                ? AppColores.rojoDe(context)
                : AppColores.textoSecundario(context);
    final detalles = <String>[
      'código ${r.versionCode}',
      formatoTamanoRelease(r.sizeBytes),
      if (r.createdAt != null)
        'creada el ${formatoFechaRelease(r.createdAt)}',
      if (r.esActiva && r.activatedAt != null)
        'activa desde el ${formatoFechaRelease(r.activatedAt)}',
      if (r.esPausada && r.pausedAt != null)
        'pausada el ${formatoFechaRelease(r.pausedAt)}',
      if (r.esRevocada && r.revokedAt != null)
        'revocada el ${formatoFechaRelease(r.revokedAt)}',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Clientes ${r.versionName}',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w700)),
              ),
              Text(
                etiquetaEstadoRelease(r),
                style: AppTexto.secundario.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorEstado,
                ),
              ),
            ],
          ),
          Text(detalles.join(' · '), style: AppTexto.secundario),
          if (r.notes != null) ...[
            const SizedBox(height: AppEspacio.xs),
            Text(r.notes!, style: AppTexto.secundario),
          ],
          if (accionesDeRelease(r.estado, cohortPercent: r.cohortPercent).isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.xs,
              children: [
                for (final a in accionesDeRelease(r.estado, cohortPercent: r.cohortPercent))
                  if (a == AccionRelease.activar)
                    FilledButton(
                      onPressed: _actuando
                          ? null
                          : () => _confirmarActivar(r),
                      child: Text(rotuloActivarRelease(r.estado)),
                    )
                  else if (a == AccionRelease.pausar)
                    OutlinedButton(
                      onPressed: _actuando
                          ? null
                          : () => _confirmarPausar(r),
                      child: const Text('Pausar'),
                    )
                  else
                    TextButton(
                      onPressed: _actuando
                          ? null
                          : () => _confirmarRevocar(r),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColores.rojoDe(context),
                      ),
                      child: const Text('Revocar'),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
