import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth.dart';
import '../premios_panel.dart';
import 'componentes.dart';
import 'diseno.dart';

/// Premios (1.27, S2/G2): pestaña «Catálogo» del hub de
/// Premios — los logros con su premio, editables sin
/// tocar SQL: meta (días verificados), premio (días
/// gratis) e interruptor. Guardar es RPC directa con
/// timeout (no mueve dinero: no necesita cola offline,
/// como el rechazo de vales); el servidor valida, exige
/// admin y deja auditoría antes→después de cada cambio.
/// Los cargadores son inyectables para los tests.
class PremiosCatalogoTab extends StatefulWidget {
  final Future<Map<String, dynamic>> Function()? cargarCatalogo;
  final Future<Map<String, dynamic>> Function(String logroId,
      int metaDias, int premioDias, bool activo)? guardarEntrada;

  /// G13-06 (1.39): costura de dueño para los tests; en
  /// la app manda AuthService().isOwner.
  final bool Function()? esDueno;

  const PremiosCatalogoTab(
      {super.key,
      this.cargarCatalogo,
      this.guardarEntrada,
      this.esDueno});

  @override
  State<PremiosCatalogoTab> createState() =>
      _PremiosCatalogoTabState();
}

class _PremiosCatalogoTabState extends State<PremiosCatalogoTab> {
  /// G13-06: la guarda de dueño de ESTA pantalla (el hub
  /// y la Bandeja ya la tenían; Clientes y Catálogo no).
  bool _esDueno() {
    final f = widget.esDueno;
    if (f != null) return f();
    try {
      return AuthService().isOwner;
    } catch (_) {
      return false;
    }
  }

  bool _cargando = true;
  bool _falloCarga = false;
  List<EntradaCatalogoPremio> _entradas = const [];

  // 1.28 (M5-A4/C-R2M5-H3): generación de carga — una
  // foto vieja que llega tarde no pisa el estado.
  int _genCarga = 0;

  // 1.28 (M5-A4/C-R2M5-H1): el editor no se apila —
  // check-and-set síncrono antes del primer await (un
  // doble toque abría dos editores y el segundo
  // guardado pisaba el primero sin avisar).
  bool _editando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<Map<String, dynamic>> _cargarReal() async {
    final res = await Supabase.instance.client
        .rpc('admin_premios_catalogo')
        .timeout(const Duration(seconds: 12));
    if (res is Map) return Map<String, dynamic>.from(res);
    return {};
  }

  Future<Map<String, dynamic>> _guardarReal(String logroId,
      int metaDias, int premioDias, bool activo) async {
    final res = await Supabase.instance.client.rpc(
      'admin_premios_catalogo_guardar',
      params: {
        'p_logro_id': logroId,
        'p_meta_dias': metaDias,
        'p_premio_dias': premioDias,
        'p_activo': activo,
      },
    ).timeout(const Duration(seconds: 12));
    if (res is Map) return Map<String, dynamic>.from(res);
    return {};
  }

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      final json = await (widget.cargarCatalogo ?? _cargarReal)();
      if (!mounted || gen != _genCarga) return;
      // 1.28 (M5-A2 ★): el éxito de admin_premios_catalogo
      // SÍ trae ok:true (s2): una respuesta sin ok no es
      // un catálogo vacío legítimo — es un fallo, y se
      // pinta como fallo, no como «sin premios».
      if (json['ok'] != true) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
        return;
      }
      setState(() {
        _entradas = parseCatalogoPremios(json);
        _cargando = false;
      });
    } catch (_) {
      if (mounted && gen == _genCarga) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  Future<void> _editar(EntradaCatalogoPremio e) async {
    if (_editando) return;
    // G13-06: revalidación de dueño DENTRO de la acción
    // (la sesión pudo cambiar a entrenador con el hub ya
    // montado), y otra vez al guardar de verdad.
    if (!_esDueno()) {
      mostrarSnack(context, 'Solo el dueño administra los premios.',
          significado: SignificadoChip.alerta);
      return;
    }
    _editando = true;
    try {
      final guardado = await showDialog<bool>(
        context: context,
        builder: (_) => _DialogoEditarPremio(
          entrada: e,
          guardar: (logroId, meta, premio, activo) async {
            if (!_esDueno()) {
              return {
                'ok': false,
                'mensaje': 'Solo el dueño administra los premios.',
              };
            }
            return await (widget.guardarEntrada ?? _guardarReal)(
                logroId, meta, premio, activo);
          },
        ),
      );
      if (guardado == true && mounted) {
        mostrarSnack(context, 'Catálogo actualizado',
            significado: SignificadoChip.exito);
        await _cargar();
      }
    } finally {
      _editando = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // G13-06: guarda de pantalla (montada fuera del hub
    // o con la sesión cambiada, no enseña el catálogo).
    if (!_esDueno()) {
      return const Center(
          child: Text('Solo el dueño administra los premios.'));
    }
    if (_cargando) {
      return const EstadoCargando(texto: 'Cargando catálogo…');
    }
    if (_falloCarga) {
      return EstadoVacio(
        icono: Icons.cloud_off_rounded,
        titulo: 'No se pudo cargar el catálogo.',
        subtitulo:
            'El catálogo vive en el servidor: hace falta conexión.',
        textoAccion: 'Reintentar',
        onAccion: _cargar,
      );
    }
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          const Text(
            'Qué gana el cliente al cumplir cada logro. '
            'La meta cuenta días entrenados verificados '
            'por el servidor; el premio son días de '
            'mensualidad gratis que tú apruebas en la '
            'bandeja cuando el cliente lo reclama.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: 12),
          // (1.36 H-B4 136-963) catálogo vacío con nombre,
          // no una pantalla con solo la intro.
          if (_entradas.isEmpty)
            const EstadoVacio(
              icono: Icons.emoji_events_outlined,
              titulo: 'Sin premios configurados',
              subtitulo: 'El servidor no devolvió ninguna '
                  'entrada del catálogo.',
            ),
          for (final e in _entradas) ...[
            Tarjeta(
              onTap: () => _editar(e),
              child: Row(
                children: [
                  Icon(
                    e.activo
                        ? Icons.emoji_events_rounded
                        : Icons.emoji_events_outlined,
                    color: e.activo
                        ? AppColores.alerta
                        : AppColores.textoSecundario(context),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.nombre,
                            style: AppTexto.cuerpo.copyWith(
                                fontWeight: FontWeight.w700)),
                        Text(e.estadoTexto,
                            style: AppTexto.secundario),
                        if (e.ultimoCambioTexto != null)
                          Text(e.ultimoCambioTexto!,
                              style: AppTexto.metadato),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

/// G-A-62: meta de la casa del logro `constancia_real`
/// (regla viva del proyecto, 2026-11-07: catálogo
/// constancia_real, meta 15 días). El diálogo la muestra
/// y cambiarla exige confirmación expresa.
const int _metaCasaConstanciaReal = 15;

/// Editor de una entrada del catálogo. StatefulWidget
/// propio con dispose (regla de la casa). Valida en
/// cliente con las mismas reglas del servidor para dar
/// el aviso al momento; el servidor revalida y su
/// mensaje manda si difieren.
class _DialogoEditarPremio extends StatefulWidget {
  final EntradaCatalogoPremio entrada;
  final Future<Map<String, dynamic>> Function(String logroId,
      int metaDias, int premioDias, bool activo) guardar;

  const _DialogoEditarPremio(
      {required this.entrada, required this.guardar});

  @override
  State<_DialogoEditarPremio> createState() =>
      _DialogoEditarPremioState();
}

class _DialogoEditarPremioState extends State<_DialogoEditarPremio> {
  late final TextEditingController _metaCtrl;
  late final TextEditingController _premioCtrl;
  late bool _activo;
  String? _error;
  // F2E-33: el error de validación va JUNTO a su campo
  // (antes un único _error compartido bajo el switch que
  // cualquier onChanged borraba entero).
  String? _errorMeta;
  String? _errorPremio;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    _metaCtrl =
        TextEditingController(text: '${widget.entrada.metaDias}');
    _premioCtrl =
        TextEditingController(text: '${widget.entrada.premioDias}');
    _activo = widget.entrada.activo;
  }

  @override
  void dispose() {
    _metaCtrl.dispose();
    _premioCtrl.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    final meta = int.tryParse(_metaCtrl.text.trim());
    final premio = int.tryParse(_premioCtrl.text.trim());
    String? error;
    if (meta == null || meta < 1 || meta > 3650) {
      error = 'La meta debe estar entre 1 y 3650 días.';
    } else if (premio == null || premio < 0 || premio > 90) {
      // Yunque 1.36 exhaustivo (EC-01): techo 90, el del
      // servidor al canjear/anular el vale (sync.py).
      error = 'El premio debe estar entre 0 y 90 días.';
    } else if (_activo && premio == 0) {
      error = 'Un premio activo con 0 días no regala nada: '
          'apágalo en vez de ponerlo en 0.';
    }
    if (error != null) {
      setState(() {
        // El error se ancla a SU campo; el del premio
        // activo en 0 va al campo del premio.
        if (meta == null || meta < 1 || meta > 3650) {
          _errorMeta = error;
        } else {
          _errorPremio = error;
        }
      });
      return;
    }
    // G-A-62: apartarse de la meta de la casa en
    // constancia_real se confirma antes de guardar.
    if (widget.entrada.logroId == 'constancia_real' &&
        meta != _metaCasaConstanciaReal) {
      final sigue = await DialogoApp.confirmar(
        context,
        titulo: 'Cambiar la meta de la casa',
        mensaje: 'La meta de la casa es '
            '$_metaCasaConstanciaReal días y la estás '
            'cambiando a $meta. ¿Guardar de todos modos?',
        aceptar: 'Guardar de todos modos',
        cancelar: 'Volver',
      );
      if (sigue != true || !mounted) return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final res = await widget.guardar(
          widget.entrada.logroId, meta!, premio!, _activo);
      if (!mounted) return;
      if (res['ok'] == true) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _guardando = false;
        _error = '${res['mensaje'] ?? res['motivo'] ?? 'No se pudo guardar.'}';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _guardando = false;
          _error = 'Sin conexión con el servidor.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: widget.entrada.nombre,
      iconoTitulo: Icons.emoji_events_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // G-A-62: la meta de la casa, visible al editar
          // constancia_real (antes nada la distinguía).
          if (widget.entrada.logroId == 'constancia_real') ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Meta de la casa: $_metaCasaConstanciaReal días',
                style: AppTexto.secundario
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 8),
          ],
          CampoTexto(
              controller: _metaCtrl,
              etiqueta: 'Meta (días entrenados verificados)',
              teclado: TextInputType.number,
              errorText: _errorMeta,
              soloLectura: _guardando,
              onChanged: (_) {
                if (_errorMeta != null) {
                  setState(() => _errorMeta = null);
                }
              }),
          const SizedBox(height: 8),
          CampoTexto(
              controller: _premioCtrl,
              etiqueta: 'Premio (días de mensualidad gratis)',
              teclado: TextInputType.number,
              errorText: _errorPremio,
              soloLectura: _guardando,
              onChanged: (_) {
                if (_errorPremio != null) {
                  setState(() => _errorPremio = null);
                }
              }),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Premio activo'),
            value: _activo,
            onChanged: _guardando
                ? null
                : (v) => setState(() => _activo = v),
          ),
          if (_error != null) ...[
            const SizedBox(height: 4),
            Text(_error!,
                style: AppTexto.secundario
                    .copyWith(color: AppColores.error)),
          ],
        ],
      ),
      acciones: [
        BotonSecundario(
          texto: 'Cancelar',
          expandido: false,
          onPressed:
              _guardando ? null : () => Navigator.pop(context, false),
        ),
        BotonPrimario(
          texto: 'Guardar',
          expandido: false,
          cargando: _guardando,
          onPressed: _guardando ? null : _guardar,
        ),
      ],
    );
  }
}
