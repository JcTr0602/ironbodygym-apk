/// Avisos para entrenadores (v1.12.0, Bloque 3 F4 — SOLO dueño).
/// Crear, editar y desactivar avisos del espejo
/// `avisos_entrenadores`. Viajan por sync_ops (el dueño puede
/// publicarlos sin red); los entrenadores los ven en PopUp en su
/// Home. Modo 'una_vez': aparece una sola vez por teléfono.
/// Modo 'descartable': aparece hasta que se cierra. La ventana de
/// vigencia es opcional (sin fechas = siempre vigente si activo).
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../bloque3.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../app_log.dart';
import '../errores_sync.dart';
import '../negocio.dart' show fmtFecha;
import 'ventana_aviso.dart';

class AvisosEntrenadorScreen extends StatefulWidget {
  const AvisosEntrenadorScreen({super.key});
  @override
  State<AvisosEntrenadorScreen> createState() =>
      _AvisosEntrenadorScreenState();
}

class _AvisosEntrenadorScreenState
    extends State<AvisosEntrenadorScreen> {
  bool _cargando = true;
  // 1.39 G-A-49: la última carga falló — _cuerpo pinta el
  // error, no «No hay avisos» sobre una lectura rota.
  bool _errorCarga = false;
  List<AvisoEntrenador> _avisos = [];
  // GEN-10: vistos del espejo (solo bajan al dueño) —
  // viven agrupados en _vistosPorAviso desde la 1.49.
  /// A10-07·i: vistos agrupados por aviso, construidos al
  /// cargar (antes cada tarjeta filtraba _vistos entero).
  Map<String, List<VistoAviso>> _vistosPorAviso = {};
  // P-GES-68: estado efectivo de envío por aviso
  // (encolado/enviado/sin confirmar), cruzado al cargar.
  Map<String, EstadoEfectivoAviso> _estados = {};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.39 G-A-49: y se VE.
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    setState(() => _cargando = true);
    final avisos = await AvisosEntrenadorService.instance.todos();
    final vistos = await AvisosEntrenadorService.instance.vistos();
    // P-GES-68: el estado efectivo se cruza con la cola;
    // si ese cruce falla, la lista vive igual sin chips
    // (el estado es una ayuda, no un candado de la vista).
    var estados = <String, EstadoEfectivoAviso>{};
    try {
      estados = await AvisosEntrenadorService.instance
          .estadosEfectivos(avisos);
    } catch (_) {
      estados = {};
    }
    if (!mounted) return;
    setState(() {
      _avisos = avisos;
      _vistosPorAviso = agruparVistosPorAviso(vistos);
      _estados = estados;
      _errorCarga = false;
      _cargando = false;
    });
  }

  void _snack(String texto) {
    if (!mounted) return;
    mostrarSnack(context, texto);
  }

  Future<void> _editar([AvisoEntrenador? actual]) async {
    // P2#9: escritura solo-dueño.
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede crear o editar avisos.');
      return;
    }
    final datos = await showDialog<_DatosAvisoEntrenador>(
      context: context,
      builder: (ctx) => _DialogoEditarAviso(actual: actual),
    );
    if (datos == null || !mounted) return;
    // G-A-48: la ventana de vigencia debe ser coherente
    // (las fechas viajan como strings ISO yyyy-MM-dd, el
    // mismo formato que guardan los pickers).
    if (datos.desde != null &&
        datos.hasta != null &&
        datos.hasta!.compareTo(datos.desde!) < 0) {
      _snack('La fecha «hasta» no puede ser anterior a «desde».');
      return;
    }
    final titulo = datos.titulo.trim();
    final mensaje = datos.mensaje.trim();
    if (titulo.isEmpty || mensaje.isEmpty) {
      _snack('Título y mensaje son obligatorios.');
      return;
    }
    try {
      await AvisosEntrenadorService.instance.guardar(AvisoEntrenador(
        id: actual?.id ?? '',
        titulo: titulo,
        mensaje: mensaje,
        modo: datos.modo,
        // G#30 (Hy4): editar NO reactiva — un aviso
        // inactivo conserva su estado al guardarlo (antes
        // todo guardado nacía activo: true y un aviso
        // desactivado volvía a salir en silencio). Solo
        // un aviso NUEVO nace activo.
        activo: actual?.activo ?? true,
        vigenteDesde: datos.desde,
        vigenteHasta: datos.hasta,
        destinatarioTelegramId: datos.destinatario,
      ));
      _snack('Aviso guardado.');
      await _cargar();
    } catch (e) {
      _snack('No se pudo guardar: ${mensajeErrorAmable(e)}');
    }
  }

  /// A10-17·i: desactivar y reactivar son el mismo flujo
  /// (guarda de dueño, confirmación, servicio, snack y
  /// recarga); solo cambian los textos y la llamada.
  Future<void> _cambiarActivoAviso(AvisoEntrenador a,
      {required bool activo}) async {
    // P2#9: escritura solo-dueño.
    if (!AuthService().isOwner) {
      _snack(activo
          ? 'Solo el dueño puede reactivar avisos.'
          : 'Solo el dueño puede desactivar avisos.');
      return;
    }
    final ok = await DialogoApp.confirmar(
      context,
      titulo: activo ? 'Reactivar aviso' : 'Desactivar aviso',
      mensaje: activo
          ? '«${a.titulo}» volverá a aparecer en los teléfonos de los entrenadores.'
          : '«${a.titulo}» dejará de aparecer en los teléfonos de los entrenadores. No se borra el registro.',
      aceptar: activo ? 'Reactivar' : 'Desactivar',
    );
    if (ok != true || !mounted) return;
    try {
      if (activo) {
        await AvisosEntrenadorService.instance.guardar(AvisoEntrenador(
          id: a.id,
          titulo: a.titulo,
          mensaje: a.mensaje,
          modo: a.modo,
          activo: true,
          vigenteDesde: a.vigenteDesde,
          vigenteHasta: a.vigenteHasta,
          destinatarioTelegramId: a.destinatarioTelegramId,
        ));
      } else {
        await AvisosEntrenadorService.instance.desactivar(a);
      }
      _snack(activo ? 'Aviso reactivado.' : 'Aviso desactivado.');
      await _cargar();
    } catch (e) {
      _snack(
          'No se pudo ${activo ? 'reactivar' : 'desactivar'}: ${mensajeErrorAmable(e)}');
    }
  }

  Future<void> _desactivar(AvisoEntrenador a) =>
      _cambiarActivoAviso(a, activo: false);

  // G-A-48: reactivar un aviso inactivo (antes no había
  // vía: editar NO reactiva por G#30 y la lista solo
  // ofrecía Desactivar).
  Future<void> _reactivar(AvisoEntrenador a) =>
      _cambiarActivoAviso(a, activo: true);

  @override
  Widget build(BuildContext context) {
    // P2#9: pantalla SOLO dueño sin guarda. Los initialDate de
    // los pickers son solo UI y se dejan como están.
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Avisos para entrenadores'),
          body: const Center(
              child: Text('Solo el dueño ve esta pantalla.')));
    }
    return Scaffold(
      appBar: appBarIron( 'Avisos para entrenadores'),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.campaign_rounded),
        label: const Text('Nuevo aviso'),
        onPressed: () => _editar(),
      ),
      body: Column(
        children: [
          const SyncBanner(compact: true),
          Expanded(
            child: FadeEntrada(
              // 1.23 T7: cruce por tipo de estado (la key es solo
              // el tipo, nunca los datos).
              child: CruceEstados(
                estado: _cargando
                    ? 'cargando'
                    : _avisos.isEmpty
                        ? 'vacio'
                        : 'contenido',
                child: _cuerpo(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      // 1.35 (UI-09): esqueleto de lista.
      return const SkeletonLista(items: 4);
    }
    // 1.39 G-A-49: el error va ANTES de decidir vacío/lista.
    if (_errorCarga) {
      return EstadoError(
        titulo: 'No se pudieron cargar los avisos',
        onReintentar: _cargar,
      );
    }
    if (_avisos.isEmpty) {
      // 1.23 B7: vacío compartido del sistema.
      return const EstadoVacio(
        icono: Icons.campaign_rounded,
        titulo: 'No hay avisos.',
        subtitulo: 'Crea uno con el botón «Nuevo aviso»: '
            'aparecerá en el Inicio de los entrenadores.',
      );
    }
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: _avisos.length,
        itemBuilder: (ctx, i) {
          final a = _avisos[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.md),
            child: Tarjeta(
              // F3B-22 (1.48): tocar el aviso abre la
              // ventana de detalle COMÚN (cuerpo completo,
              // metadatos reales y Editar al pie).
              onTap: () => mostrarVentanaDetalleAviso(
                context,
                titulo: a.titulo,
                cuerpo: a.mensaje,
                metadatos: [
                  (
                    etiqueta: 'Estado',
                    valor: a.activo ? 'Activo' : 'Inactivo',
                  ),
                  (
                    etiqueta: 'Modo',
                    valor:
                        a.modo == 'una_vez' ? 'una vez' : 'descartable',
                  ),
                  if (a.vigenteDesde != null)
                    (
                      etiqueta: 'Desde',
                      valor: fmtFecha(a.vigenteDesde),
                    ),
                  if (a.vigenteHasta != null)
                    (
                      etiqueta: 'Hasta',
                      valor: fmtFecha(a.vigenteHasta),
                    ),
                  (
                    etiqueta: 'Para',
                    valor: nombreDestinoAviso(a.destinatarioTelegramId),
                  ),
                  (
                    etiqueta: 'Visto por',
                    valor: textoVistoPor(a, (_vistosPorAviso[a.id] ?? const [])),
                  ),
                ],
                acciones: BotonPrimario(
                  texto: 'Editar aviso',
                  icono: Icons.edit_rounded,
                  onPressed: () {
                    Navigator.pop(context);
                    _editar(a);
                  },
                ),
              ),
              color: a.activo
                  ? null
                  : AppColores.error.withValues(alpha: 0.08),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(a.titulo,
                            style: AppTexto.subtitulo),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppEspacio.sm, vertical: 3),
                        decoration: BoxDecoration(
                          color: (a.activo
                                  ? AppColores.exitoOscuro
                                  : AppColores.error)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          a.activo ? 'Activo' : 'Inactivo',
                          style: AppTexto.minuscula.copyWith(color: a.activo
                                ? AppColores.exitoOscuro
                                : AppColores.error, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(a.mensaje, style: AppTexto.cuerpo),
                  const SizedBox(height: 4),
                  Text(
                    'Modo: ${a.modo == 'una_vez' ? 'una vez' : 'descartable'}'
                    '${a.vigenteDesde != null ? ' · desde ${fmtFecha(a.vigenteDesde)}' : ''}'
                    '${a.vigenteHasta != null ? ' · hasta ${fmtFecha(a.vigenteHasta)}' : ''}'
                    ' · Para: ${nombreDestinoAviso(a.destinatarioTelegramId)}',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Visto por: '
                    '${textoVistoPor(a, (_vistosPorAviso[a.id] ?? const []))}',
                    style: AppTexto.secundario,
                  ),
                  // P-GES-68: el estado EFECTIVO de envío
                  // del aviso, como chip junto a su
                  // vigencia: en cola / enviado / sin
                  // confirmar (antes un aviso sin subir se
                  // veía igual que uno publicado).
                  if (_estados[a.id] != null) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppEspacio.sm, vertical: 3),
                        decoration: BoxDecoration(
                          color: (_estados[a.id] ==
                                      EstadoEfectivoAviso.enviado
                                  ? AppColores.exitoOscuro
                                  : AppColores.alertaOscuro)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _estados[a.id]!.palabra,
                          style: AppTexto.minuscula.copyWith(
                            color: _estados[a.id] ==
                                    EstadoEfectivoAviso.enviado
                                ? AppColores.exitoOscuro
                                : AppColores.alertaOscuro,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: AppEspacio.sm),
                  Wrap(
                    spacing: AppEspacio.sm,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.edit_rounded, size: 18),
                        label: const Text('Editar'),
                        onPressed: () => _editar(a),
                      ),
                      if (a.activo)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.block_rounded,
                              size: 18),
                          label: const Text('Desactivar'),
                          onPressed: () => _desactivar(a),
                        ),
                      if (!a.activo)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.play_arrow_rounded,
                              size: 18),
                          label: const Text('Reactivar'),
                          onPressed: () => _reactivar(a),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Datos que devuelve el diálogo de aviso al guardar.
typedef _DatosAvisoEntrenador = ({
  String titulo,
  String mensaje,
  String modo,
  String? desde,
  String? hasta,
  int? destinatario,
});

/// 1.30 (Oleada 7, clase B): editor de aviso como
/// StatefulWidget propio: posee y dispone los controladores
/// de título y mensaje (antes se creaban en el llamador y
/// nunca se liberaban). Devuelve los datos al guardar o
/// null si se cancela.
class _DialogoEditarAviso extends StatefulWidget {
  final AvisoEntrenador? actual;
  const _DialogoEditarAviso({required this.actual});

  @override
  State<_DialogoEditarAviso> createState() =>
      _DialogoEditarAvisoState();
}

class _DialogoEditarAvisoState extends State<_DialogoEditarAviso> {
  late final TextEditingController _tituloCtrl;
  late final TextEditingController _mensajeCtrl;
  late String _modo;
  late String? _desde;
  late String? _hasta;
  // 1.19: destinatario del aviso (null = todos los entrenadores).
  // Argón avisos Q5: si el destinatario guardado ya no está en
  // kEntrenadoresAviso, el Dropdown reventaría con AssertionError
  // (ningún item con ese valor); se cae a «Todos» en ese caso.
  late int? _destinatario;
  // A10-23·i: error de validación DENTRO del diálogo —
  // validar tras cerrar descartaba el texto tecleado.
  String? _errorValidacion;

  @override
  void initState() {
    super.initState();
    final actual = widget.actual;
    _tituloCtrl = TextEditingController(text: actual?.titulo ?? '');
    _mensajeCtrl = TextEditingController(text: actual?.mensaje ?? '');
    _modo = actual?.modo ?? 'una_vez';
    _desde = actual?.vigenteDesde;
    _hasta = actual?.vigenteHasta;
    _destinatario =
        kEntrenadoresAviso.containsKey(actual?.destinatarioTelegramId)
            ? actual?.destinatarioTelegramId
            : null;
  }

  @override
  void dispose() {
    _tituloCtrl.dispose();
    _mensajeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final actual = widget.actual;
    return AlertDialog(
      title: Text(actual == null ? 'Nuevo aviso' : 'Editar aviso'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _tituloCtrl,
              decoration: const InputDecoration(
                labelText: 'Título',
                border: OutlineInputBorder(),
              ),
              maxLength: 80,
            ),
            const SizedBox(height: AppEspacio.md),
            TextField(
              controller: _mensajeCtrl,
              decoration: const InputDecoration(
                labelText: 'Mensaje',
                border: OutlineInputBorder(),
              ),
              maxLines: 4,
              maxLength: 500,
            ),
            const SizedBox(height: AppEspacio.md),
            SelectorIronForm<int?>(
              valorInicial: _destinatario,
              etiqueta: 'Para',
              opciones: [
                const OpcionSelector<int?>(null, 'Todos los entrenadores'),
                for (final e in kEntrenadoresAviso.entries)
                  OpcionSelector<int?>(e.key, 'Solo ${e.value}'),
              ],
              alCambiar: (v) => setState(() => _destinatario = v),
            ),
            const SizedBox(height: AppEspacio.md),
            RadioListTile<String>(
              value: 'una_vez',
              groupValue: _modo,
              onChanged: (v) =>
                  setState(() => _modo = v ?? 'una_vez'),
              title: const Text('Una vez'),
              subtitle: const Text(
                'Aparece una sola vez por teléfono.',
                style: AppTexto.secundario,
              ),
            ),
            RadioListTile<String>(
              value: 'descartable',
              groupValue: _modo,
              onChanged: (v) =>
                  setState(() => _modo = v ?? 'una_vez'),
              title: const Text('Descartable'),
              subtitle: const Text(
                'Aparece hasta que se cierra.',
                style: AppTexto.secundario,
              ),
            ),
            const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final f = await showDatePicker(
                        context: context,
                        initialDate: ahoraHabana(),
                        firstDate: DateTime(2026),
                        lastDate: DateTime(2030),
                      );
                      if (f != null) {
                        setState(() => _desde =
                            f.toIso8601String().substring(0, 10));
                      }
                    },
                    child: Text(_desde == null
                        ? 'Desde (opcional)'
                        : 'Desde ${fmtFecha(_desde)}'),
                  ),
                ),
                // G-A-48: quitar una fecha ya puesta (antes
                // no había forma de volver a «sin fecha»).
                if (_desde != null)
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Quitar fecha',
                    onPressed: () => setState(() => _desde = null),
                  ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final f = await showDatePicker(
                        context: context,
                        initialDate: ahoraHabana(),
                        firstDate: DateTime(2026),
                        lastDate: DateTime(2030),
                      );
                      if (f != null) {
                        setState(() => _hasta =
                            f.toIso8601String().substring(0, 10));
                      }
                    },
                    child: Text(_hasta == null
                        ? 'Hasta (opcional)'
                        : 'Hasta ${fmtFecha(_hasta)}'),
                  ),
                ),
                if (_hasta != null)
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Quitar fecha',
                    onPressed: () => setState(() => _hasta = null),
                  ),
              ],
            ),
            // A10-23·i: el error de validación se lee aquí,
            // con el diálogo abierto y el texto intacto.
            if (_errorValidacion != null) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(_errorValidacion!,
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            // A10-23·i: validar ANTES de cerrar, con el
            // error visible en el propio diálogo: antes la
            // validación corría en _editar tras el pop y un
            // aviso inválido perdía todo lo tecleado.
            final titulo = _tituloCtrl.text.trim();
            final mensaje = _mensajeCtrl.text.trim();
            if (titulo.isEmpty || mensaje.isEmpty) {
              setState(() => _errorValidacion =
                  'Título y mensaje son obligatorios.');
              return;
            }
            if (_desde != null &&
                _hasta != null &&
                _hasta!.compareTo(_desde!) < 0) {
              setState(() => _errorValidacion =
                  'La fecha «hasta» no puede ser anterior a «desde».');
              return;
            }
            Navigator.of(context).pop((
              titulo: _tituloCtrl.text,
              mensaje: _mensajeCtrl.text,
              modo: _modo,
              desde: _desde,
              hasta: _hasta,
              destinatario: _destinatario,
            ));
          },
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
