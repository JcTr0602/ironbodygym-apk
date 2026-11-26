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
///
/// El mecanismo SOLO notifica (decisión de Jc
/// 2026-11-26): ni aquí ni en las apps se bloquea nada;
/// la mínima solo endurece el texto del aviso.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../acceso_app_cache.dart';
import '../app_log.dart';
import '../bloque2_resto.dart';
import '../localdb.dart';
import '../version_aviso.dart';
import '../versiones_flota.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

class VersionesAppsScreen extends StatefulWidget {
  const VersionesAppsScreen({super.key});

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

  void _rellenarCtrls() {
    for (final app in _ctrls.keys) {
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

  /// Guarda los umbrales de [app] ('clientes'|'gestion').
  /// Solo viajan las claves que cambiaron; vacío = se
  /// retira el umbral. La validación es la misma del
  /// servidor (VER-1): versión juzgable o vacío; la
  /// fecha de gracia, fecha AAAA-MM-DD o instante ISO.
  Future<void> _guardarUmbrales(String app) async {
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
    try {
      await guardarConfigGym(cambios);
      final ajustes = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      setState(() {
        _ajustes = ajustes;
        _guardando[app] = false;
        _estadoGuardado[app] = 'Guardado. Sube con la '
            'próxima sincronización y el aviso llega a '
            'las apps al bajarlo.';
      });
      _rellenarCtrls();
    } catch (e) {
      AppLog.error('versiones', 'guardar_umbrales_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _guardando[app] = false;
        _estadoGuardado[app] = 'No se pudo guardar: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(context, 'Versiones de las apps'),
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
                    _seccionUmbrales('clientes', 'App de Clientes'),
                    const SizedBox(height: AppEspacio.lg),
                    _seccionUmbrales('gestion', 'App de Gestión'),
                    const SizedBox(height: AppEspacio.lg),
                    _seccionFlota(),
                  ],
                ),
    );
  }

  Widget _seccionUmbrales(String app, String titulo) {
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
          CampoTexto(
            controller: m['ultima']!,
            etiqueta: 'Última versión (la buena)',
            onChanged: (_) => setState(() {}),
          ),
          CampoTexto(
            controller: m['minima']!,
            etiqueta: 'Versión mínima',
            onChanged: (_) => setState(() {}),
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
          CampoTexto(
            controller: m['desde']!,
            etiqueta: 'La mínima rige desde (AAAA-MM-DD, '
                'opcional: antes hay gracia)',
            onChanged: (_) => setState(() {}),
          ),
          CampoTexto(
            controller: m['nota']!,
            etiqueta: 'Nota del aviso (opcional)',
            onChanged: (_) => setState(() {}),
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
              onPressed: _guardando[app] == true
                  ? null
                  : () => _guardarUmbrales(app),
              child: Text(_guardando[app] == true
                  ? 'Guardando…'
                  : 'Guardar umbrales'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _seccionFlota() {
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
            _chipsFlota(flota),
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: _busquedaCtrl,
              etiqueta: 'Buscar por nombre o teléfono',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppEspacio.sm),
            ..._filasFlota(flota),
          ],
        ],
      ),
    );
  }

  Widget _chipsFlota(List<AccesoCliente> flota) {
    final conteos = conteoPorVersion(flota);
    final sin = sinVersionRegistrada(flota);
    Widget chip(String etiqueta, String? valor) => ChoiceChip(
          label: Text(etiqueta),
          selected: _filtroVersion == valor,
          onSelected: (_) =>
              setState(() => _filtroVersion = valor),
        );
    return Wrap(
      spacing: AppEspacio.sm,
      runSpacing: AppEspacio.xs,
      children: [
        chip('Todas (${flota.length})', null),
        for (final c in conteos)
          chip('${c.version} · ${c.clientes}', c.version),
        chip('Sin registrar · $sin', ''),
      ],
    );
  }

  List<Widget> _filasFlota(List<AccesoCliente> flota) {
    final visibles = filtrarFlota(
      flota,
      texto: _busquedaCtrl.text,
      version: _filtroVersion,
    );
    if (visibles.isEmpty) {
      return const [
        Text('Ningún cliente coincide con ese filtro.',
            style: AppTexto.secundario),
      ];
    }
    String dos(int n) => n.toString().padLeft(2, '0');
    String accesoTxt(AccesoCliente a) {
      final d = a.ultimoAccesoEn;
      if (d == null) return 'sin acceso registrado';
      return 'último acceso ${dos(d.day)}/${dos(d.month)}/${d.year} '
          '${dos(d.hour)}:${dos(d.minute)}';
    }

    return [
      for (final a in visibles)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(a.nombre.isEmpty ? 'Cliente ${a.clienteId}' : a.nombre),
          subtitle: Text(accesoTxt(a)),
          trailing: Text(
            versionFlotaDe(a) ?? 'sin registrar',
            style: AppTexto.cuerpo.copyWith(
              fontWeight: FontWeight.w600,
              color: versionFlotaDe(a) == null
                  ? AppColores.textoSecundario(context)
                  : AppColores.texto(context),
            ),
          ),
        ),
    ];
  }
}
