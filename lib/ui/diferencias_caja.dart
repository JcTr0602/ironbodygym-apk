/// T5 (1.20): bandeja «Diferencias de caja» del dueño —
/// expedientes abiertos por diferencias al liquidar que no
/// eran el arrastre normal, y su resolución.
///
/// El entrenador no entra aquí: ve SUS expedientes en el
/// detalle de su arqueo (transparencia sin castigo; nada
/// se descuenta automáticamente).
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../caja_reglas.dart';
import '../diferencias_caja.dart';
import '../errores_sync.dart';
import '../negocio.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';

/// DIN2-1-12 (1.49): la moneda de un expediente,
/// normalizada (trim + mayúsculas): solo 'CUP' y 'USD'
/// son monedas; cualquier otra cosa (nula, vacía o
/// desconocida) es «sin moneda» y NUNCA cae al saco
/// CUP como antes.
String monedaExpediente(Map<String, dynamic> e) {
  final m = '${e['moneda'] ?? ''}'.trim().toUpperCase();
  return (m == 'CUP' || m == 'USD') ? m : 'sin moneda';
}

/// Total de [lista] SOLO en la moneda [moneda]
/// (normalizada con [monedaExpediente]).
double totalExpedientesEn(
        List<Map<String, dynamic>> lista, String moneda) =>
    lista
        .where((e) => monedaExpediente(e) == moneda)
        .fold<double>(
            0, (s, e) => s + ((e['monto'] as num?)?.toDouble() ?? 0));

/// Las líneas de total por moneda presentes en
/// [lista]: una por moneda con saldo, sin mezclar.
String totalesPorMonedaExpedientes(List<Map<String, dynamic>> lista) {
  final partes = <String>[];
  for (final m in const ['CUP', 'USD', 'sin moneda']) {
    if (lista.any((e) => monedaExpediente(e) == m)) {
      partes.add('${fmtMonto(totalExpedientesEn(lista, m))} $m');
    }
  }
  return partes.join(' · ');
}

/// Diálogo para resolver un expediente: clasificación
/// cerrada + nota (obligatoria para «Otro», el servidor
/// lo vuelve a validar). Devuelve true si se encoló.
Future<bool> mostrarDialogoResolverDiferencia(
  BuildContext context, {
  required Map<String, dynamic> expediente,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    // DIN2-1-15 (1.49): la barrera no cierra el diálogo
    // — con la resolución en curso, un toque fuera lo
    // cerraba aunque «Cancelar» estuviera deshabilitado
    // y el llamador recibía «no resuelto» sin recargar.
    // La salida es Cancelar (deshabilitado en curso) o
    // el PopScope del propio diálogo.
    barrierDismissible: false,
    builder: (ctx) => _DialogoResolverDiferencia(
      expediente: expediente,
    ),
  );
  if (ok == true && context.mounted) {
    mostrarSnack(context, 'Diferencia resuelta (se sincronizará)',
        significado: SignificadoChip.exito);
  }
  return ok == true;
}

/// 1.30 (Oleada 7, clase B): el diálogo de resolución como
/// StatefulWidget propio: posee y dispone el controlador de
/// la nota en su `dispose` (antes se creaba en la función y
/// nunca se liberaba; disponerlo tras showDialog reventaba
/// con «used after being disposed», AT-09). Devuelve true
/// si se encoló la resolución.
class _DialogoResolverDiferencia extends StatefulWidget {
  final Map<String, dynamic> expediente;
  const _DialogoResolverDiferencia({required this.expediente});

  @override
  State<_DialogoResolverDiferencia> createState() =>
      _DialogoResolverDiferenciaState();
}

class _DialogoResolverDiferenciaState
    extends State<_DialogoResolverDiferencia> {
  // P-GES-24 (1.48): la resolución nace SIN preselección —
  // antes abría en «vuelto» elegido y un toque distraído
  // resolvía con la opción equivocada.
  String? _resolucion;
  final _notaCtrl = TextEditingController();
  var _errorNota = false;
  // Yunque R4-M7-2: guarda de vuelo y error visible al
  // resolver (el servicio lanza si ya hay una resolución
  // en curso; sin esto, un doble toque era una excepción
  // asíncrona sin mensaje).
  var _resolviendo = false;
  String? _errorResolver;

  /// 20×20 T2 · S06-69: la nota solo es obligatoria en
  /// «Otro»; para las demás resoluciones va plegada tras
  /// «Añadir nota» en vez de ocupar su campo permanente.
  var _notaAbierta = false;

  @override
  void dispose() {
    _notaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expediente = widget.expediente;
    final notaObligatoria = _resolucion == 'otro';
    // DIN2-1-15: atrás tampoco cierra mientras resuelve.
    return PopScope(
      canPop: !_resolviendo,
      child: DialogoApp(
          titulo: 'Resolver diferencia',
          iconoTitulo: Icons.task_alt_rounded,
          contenido: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${expediente['entrenador_nombre'] ?? ''}',
                  style: AppTexto.subtitulo,
                ),
                Text(
                  'Faltan ${fmtMonto(expediente['monto'])} '
                  '${monedaExpediente(expediente)} · '
                  '${fmtFecha('${expediente['fecha'] ?? ''}')}',
                  style: AppTexto.secundario,
                ),
                if ('${expediente['explicacion'] ?? ''}'
                    .trim()
                    .isNotEmpty) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text('Explicación: ${expediente['explicacion']}',
                      style: AppTexto.secundario),
                ],
                const SizedBox(height: AppEspacio.lg),
                const Text('¿Qué pasó con ese dinero?',
                    style: AppTexto.etiqueta),
                const SizedBox(height: AppEspacio.sm),
                Wrap(
                  spacing: AppEspacio.sm,
                  runSpacing: AppEspacio.sm,
                  children: [
                    for (final r in kResolucionesDiferencia)
                      // 1.36 H-B2 (136-660): el chip anuncia
                      // su selección a los lectores.
                      Semantics(
                        selected: _resolucion == r,
                        button: true,
                        label: etiquetaResolucionDiferencia(r),
                        child: ChoiceChip(
                          label: Text(
                              etiquetaResolucionDiferencia(r)),
                          selected: _resolucion == r,
                          // DIN2-1-15: en curso, los chips
                          // no cambian lo ya enviado.
                          onSelected: _resolviendo
                              ? null
                              : (_) => setState(() {
                                    _resolucion = r;
                                    _errorNota = false;
                                  }),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppEspacio.lg),
                // S06-69: obligatoria («Otro») → campo
                // desplegado; opcional → plegada tras
                // «Añadir nota» (si ya hay texto o un error
                // que enseñar, el campo se queda visible).
                if (notaObligatoria || _notaAbierta || _errorNota)
                  CampoTexto(
                    controller: _notaCtrl,
                    etiqueta: notaObligatoria
                        ? 'Nota (obligatoria)'
                        : 'Nota (opcional)',
                    maxLineas: 3,
                    onChanged: (_) {
                      if (_errorNota) {
                        setState(() => _errorNota = false);
                      }
                    },
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.note_add_rounded,
                          size: 18),
                      label: const Text('Añadir nota'),
                      onPressed: _resolviendo
                          ? null
                          : () => setState(() => _notaAbierta = true),
                    ),
                  ),
                // 136-660: los errores del diálogo entran
                // con AnimatedSize, no de golpe.
                AnimatedSize(
                  duration: AppMovimiento.corta,
                  alignment: Alignment.topLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                if (_errorNota) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    'Para «Otro» hay que escribir la nota.',
                    // 1.29 (Oleada 2): rol de TEXTO de error
                    // de la Oleada 1 (el rol crudo no llegaba
                    // al contraste sobre el fondo del tema).
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ],
                if (_errorResolver != null) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    _errorResolver!,
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ],
                    ],
                  ),
                ),
              ],
            ),
          acciones: [
            TextButton(
              // 1.39 (G15-12): mientras la resolución está en
              // curso, «Cancelar» se desactiva: cerrar el
              // diálogo con la resolución ya encolada dejaba
              // la diferencia visible como abierta y el
              // segundo intento chocaba con la guarda de
              // duplicado del servicio.
              onPressed: _resolviendo
                  ? null
                  : () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              // P-GES-24: el primario queda deshabilitado hasta
              // elegir una resolución.
              onPressed: (_resolviendo ||
                      !resolucionDiferenciaElegida(_resolucion))
                  ? null
                  : () async {
                      if (notaObligatoria &&
                          _notaCtrl.text.trim().isEmpty) {
                        setState(() => _errorNota = true);
                        return;
                      }
                      // Yunque R4-M7-2: guarda de vuelo y
                      // error VISIBLE del servicio (su
                      // StateError «ya tiene una resolución
                      // en curso» llegaba como excepción
                      // asíncrona sin cazar).
                      setState(() {
                        _resolviendo = true;
                        _errorResolver = null;
                      });
                      try {
                        await DiferenciasCajaService.instance
                            .resolver(
                          expedienteId: '${expediente['id']}',
                          resolucion: _resolucion!,
                          nota: _notaCtrl.text,
                        );
                        if (context.mounted) {
                          Navigator.pop(context, true);
                        }
                      } catch (e) {
                        if (mounted) {
                          setState(() {
                            _resolviendo = false;
                            _errorResolver = mensajeErrorAmable(e);
                          });
                        }
                      }
                    },
              // 136-660: en curso se ve (spinner + rótulo).
              child: _resolviendo
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2)),
                        SizedBox(width: AppEspacio.sm),
                        Text('Resolviendo…'),
                      ],
                    )
                  : const Text('Resolver'),
            ),
          ],
        ));
  }
}

/// Chip de estado de un expediente (abierto / resuelto con
/// su clasificación), compartido con el historial de
/// liquidaciones del arqueo.
Widget chipExpedienteDiferencia(Map<String, dynamic> exp) {
  final resuelta = '${exp['estado']}' == 'resuelta';
  // 1.36 H-B2 (136-663): el chip cruza al cambiar el
  // estado del expediente (abierto → resuelto).
  return AnimatedSwitcher(
    duration: AppMovimiento.corta,
    child: ChipEstado.semantico(
      key: ValueKey(
          '${exp['estado']}|${exp['resolucion'] ?? ''}'),
      texto: resuelta
          ? 'Expediente resuelto · '
              '${etiquetaResolucionDiferencia('${exp['resolucion'] ?? ''}')}'
          : 'Expediente abierto',
      significado:
          resuelta ? SignificadoChip.exito : SignificadoChip.alerta,
    ),
  );
}

class DiferenciasCajaScreen extends StatefulWidget {
  /// 1.29 (Oleada 2, D-A4): con [soloEntrenadorTid], la
  /// pantalla es la vista del PROPIO entrenador sobre SUS
  /// expedientes (solo lectura: sin candado de dueño y
  /// sin botón Resolver). Es el destino del «y N más» de
  /// su tarjeta en el Dashboard: sin filtro, la lista
  /// completa de sus expedientes no existía en su vista
  /// (la tarjeta cortaba a 5 sin salida).
  final int? soloEntrenadorTid;

  const DiferenciasCajaScreen({super.key, this.soloEntrenadorTid});

  @override
  State<DiferenciasCajaScreen> createState() =>
      _DiferenciasCajaScreenState();
}

class _DiferenciasCajaScreenState
    extends State<DiferenciasCajaScreen> {
  bool _cargando = true;
  // SL-5 G07-1: patrón error≠vacío de la familia (ver
  // arqueo.dart): si la lectura falla, NO se afirma «No hay
  // diferencias»: se pinta EstadoError con Reintentar.
  bool _falloCarga = false;
  List<Map<String, dynamic>> _abiertas = [];
  List<Map<String, dynamic>> _resueltas = [];
  // A5d-09: totales por moneda precalculados en _cargar.
  String _totalAbiertasTxt = '';
  String _totalResueltasTxt = '';
  // P-GES-24 (1.48): las resueltas ya no se cortan en silencio
  // a 20: se muestran 20 y un «Mostrar más» trae el resto.
  bool _mostrarTodasResueltas = false;

  bool get _filtrada => widget.soloEntrenadorTid != null;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // 1.49 (A5d-27): la vista completa (no filtrada) no carga
    // datos para un no-dueño — el candado vivía solo en
    // build. La vista filtrada del entrenador sí carga (son
    // sus propios expedientes), como manda D-A4.
    if (!_filtrada && !AuthService().isOwner) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      final tid = widget.soloEntrenadorTid;
      final filas = tid != null
          ? await DiferenciasCajaService.instance.deEntrenador(tid)
          : await DiferenciasCajaService.instance.todas();
      if (mounted) {
        setState(() {
          _abiertas = filas
              .where((r) => '${r['estado']}' == 'abierta')
              .toList();
          _resueltas = filas
              .where((r) => '${r['estado']}' == 'resuelta')
              .toList();
          // 1.49 (A5d-09): los totales por moneda se calculan
          // al cargar, no con un fold dentro del build.
          _totalAbiertasTxt =
              totalesPorMonedaExpedientes(_abiertas);
          _totalResueltasTxt =
              totalesPorMonedaExpedientes(_resueltas);
          _cargando = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
      }
    }
  }

  /// F2C-14 (1.48): tocar una fila abre su ventana de
  /// detalle con la explicación y todos sus datos (regla
  /// de la casa para notificaciones y filas con estado).
  Future<void> _mostrarDetalleDiferencia(
      Map<String, dynamic> e) async {
    final resuelta = '${e['estado']}' == 'resuelta';
    final abrirResolver = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Diferencia de caja',
        iconoTitulo: Icons.receipt_long_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Entrenador: ${e['entrenador_nombre'] ?? ''}',
                style: AppTexto.cuerpo),
            Text(
                'Faltan ${fmtMonto(e['monto'])} '
                '${monedaExpediente(e)} · liquidación del '
                '${fmtFecha('${e['fecha'] ?? ''}')}',
                style: AppTexto.cuerpo),
            Text(resuelta ? 'Estado: resuelta' : 'Estado: abierta',
                style: AppTexto.cuerpo),
            if ('${e['explicacion'] ?? ''}'.trim().isNotEmpty)
              Text('Explicación: ${e['explicacion']}',
                  style: AppTexto.cuerpo),
            if (resuelta &&
                '${e['resolucion_nota'] ?? ''}'.trim().isNotEmpty)
              Text('Nota de resolución: ${e['resolucion_nota']}',
                  style: AppTexto.cuerpo),
          ],
        ),
        acciones: [
          BotonSecundario(
            texto: 'Cerrar',
            expandido: false,
            onPressed: () => Navigator.pop(ctx),
          ),
          // 20×20 T5 · S06-70: el detalle de una ABIERTA no
          // es un callejón de solo «Cerrar»: desde aquí se
          // entra a resolverla (el mismo diálogo de la fila);
          // al resolver, la lista se recarga.
          if (!resuelta)
            BotonPrimario(
              texto: 'Resolver',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true),
            ),
        ],
      ),
    );
    if (abrirResolver == true && mounted) {
      final ok = await mostrarDialogoResolverDiferencia(context,
          expediente: e);
      if (ok && mounted) _cargar();
    }
  }

  Widget _fila(Map<String, dynamic> e) {
    final resuelta = '${e['estado']}' == 'resuelta';
    final notaRes = '${e['resolucion_nota'] ?? ''}'.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        child: InkWell(
        onTap: () => _mostrarDetalleDiferencia(e),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${e['entrenador_nombre'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.subtitulo),
                ),
                chipExpedienteDiferencia(e),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Faltan ${fmtMonto(e['monto'])} '
              '${monedaExpediente(e)} · liquidación del '
              '${fmtFecha('${e['fecha'] ?? ''}')}',
              style: AppTexto.secundario,
            ),
            if ('${e['explicacion'] ?? ''}'.trim().isNotEmpty)
              Text('Explicación: ${e['explicacion']}',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context))),
            if (resuelta && notaRes.isNotEmpty)
              Text('Nota: $notaRes',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context))),
            // 1.29 (D-A4): en la vista filtrada del propio
            // entrenador no hay acción de resolver (eso lo
            // hace el dueño en su bandeja).
            if (!resuelta && !_filtrada) ...[
              const SizedBox(height: AppEspacio.sm),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.task_alt_rounded,
                      size: 18),
                  label: const Text('Resolver'),
                  onPressed: () async {
                    final ok = await mostrarDialogoResolverDiferencia(
                        context,
                        expediente: e);
                    if (ok) _cargar();
                  },
                ),
              ),
            ],
          ],
        ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.29 (D-A4): la vista filtrada es del propio
    // entrenador sobre sus expedientes: no pasa por el
    // candado de dueño (sus datos ya son los suyos; el
    // servicio filtra por su telegram_id).
    if (!_filtrada && !AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Diferencias de caja'),
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño lleva las diferencias de caja',
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron(
        _filtrada ? 'Mis diferencias de caja' : 'Diferencias de caja',
        acciones: [
          IconButton(
            // SL-5 G07-3: este botón SOLO relee lo local;
            // su nombre lo dice (no baja nada del servidor).
            // 136-661: con guarda — en curso se deshabilita
            // y gira el spinner.
            tooltip: 'Releer',
            icon: _cargando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded),
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      // 1.23 T7: cruce por tipo de estado (sin estado vacío de
      // pantalla: el «sin abiertas» es una tarjeta de sección).
      body: CruceEstados(
        estado: _cargando ? 'cargando' : 'contenido',
        child: _cargando
            // 1.36 H-B2 (136-661): esqueleto estructural.
            ? const Padding(
                padding: EdgeInsets.all(AppEspacio.lg),
                child: SkeletonLista(items: 3),
              )
            : _falloCarga
                // SL-5 G07-1: fallo de lectura con salida.
                ? EstadoError(
                    titulo: 'No se pudieron leer las diferencias',
                    detalle: 'Puede que haya expedientes sin '
                        'mostrar. Reintenta.',
                    onReintentar: _cargar,
                  )
                : RefrescoIron(
              onRefresh: _cargar,
              // 1.49 (A5d-09): construcción perezosa — antes el
              // ListView(children:) creaba abiertas + TODAS las
              // resueltas al pulsar «Mostrar más» de golpe.
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    sliver: SliverList.builder(
                      itemCount: _constructoresDiferencias.length,
                      itemBuilder: (context, i) =>
                          _constructoresDiferencias[i](),
                    ),
                  ),
                ],
              ),
            ),
        ),
    );
  }

  /// A5d-09: los constructores de la lista, en el orden de
  /// siempre: cabecera de abiertas, vacío o filas, total
  /// pendiente, cabecera de resueltas, sus filas (20 o todas)
  /// y el botón «Mostrar más».
  List<Widget Function()> get _constructoresDiferencias => [
        () => EncabezadoSeccion(
            titulo: 'Abiertas (${_abiertas.length})'),
        if (_abiertas.isEmpty)
          // SL-5 G07-4: en cero NO se pinta una
          // tarjeta: el vacío va sin marco, como
          // sección, y la calma solo se afirma con
          // la lectura hecha (ver _falloCarga).
          () => const EstadoVacio(
                sinMarco: true,
                icono: Icons.check_circle_outline_rounded,
                titulo: 'No hay diferencias de caja abiertas.',
              )
        else
          for (final e in _abiertas) () => _fila(e),
        // P-GES-24 (1.48): total pendiente por moneda
        // siempre a la vista sobre la lista.
        if (_abiertas.isNotEmpty)
          () => Tarjeta(
                child: Text(
                  // DIN2-1-12: totales estrictamente
                  // por moneda normalizada.
                  'Total pendiente: '
                  '$_totalAbiertasTxt',
                  style: AppTexto.subtitulo,
                ),
              ),
        if (_resueltas.isNotEmpty) ...[
          () => EncabezadoSeccion(
              // DIN2-1-12: las resueltas también
              // van por moneda, no un fold 1:1
              // etiquetado «en total».
              titulo: 'Resueltas · '
                  '$_totalResueltasTxt'),
          for (final e in (_mostrarTodasResueltas
              ? _resueltas
              : _resueltas.take(20).toList()))
            () => _fila(e),
          if (!_mostrarTodasResueltas && _resueltas.length > 20)
            () => BotonSecundario(
                  texto: 'Mostrar más '
                      '(${_resueltas.length - 20} más)',
                  icono: Icons.expand_more_rounded,
                  onPressed: () => setState(
                      () => _mostrarTodasResueltas = true),
                ),
        ],
      ];
}

/// 1.29 (Oleada 2, D-A4): el resumen de expedientes de la
/// tarjeta «Mis diferencias de caja» del Dashboard del
/// entrenador: pinta como máximo [maxVisibles] filas y,
/// si quedan más, el enlace «y N más» que lleva a la
/// lista completa filtrada por ese entrenador. Antes la
/// tarjeta cortaba la lista a 5 EN SILENCIO: el sexto
/// expediente en adelante no existía en su vista.
class ListaDiferenciasResumen extends StatelessWidget {
  final List<Map<String, dynamic>> expedientes;
  final VoidCallback? onVerMas;
  final int maxVisibles;

  const ListaDiferenciasResumen({
    super.key,
    required this.expedientes,
    this.onVerMas,
    this.maxVisibles = 5,
  });

  @override
  Widget build(BuildContext context) {
    final visibles = expedientes.take(maxVisibles).toList();
    final restantes = expedientes.length - visibles.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final e in visibles)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            // 1.36 H-B2 (136-662): la fila del resumen se
            // anuncia entera (monto, fecha y estado).
            child: Semantics(
              label: 'Faltan ${fmtMonto(e['monto'])} '
                  '${monedaExpediente(e)} · '
                  '${fmtFecha('${e['fecha'] ?? ''}')} · '
                  '${'${e['estado']}' == 'resuelta' ? 'resuelto' : 'abierto'}',
              child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Faltan '
                    '${fmtMonto(e['monto'])} '
                    '${monedaExpediente(e)} · '
                    '${fmtFecha('${e['fecha'] ?? ''}')}',
                    style: AppTexto.secundario,
                  ),
                ),
                chipExpedienteDiferencia(e),
              ],
              ),
            ),
          ),
        if (restantes > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onVerMas,
              icon: const Icon(Icons.expand_more_rounded, size: 18),
              label: Text('y $restantes más'),
            ),
          ),
      ],
    );
  }
}
