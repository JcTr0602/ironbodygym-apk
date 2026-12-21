/// v1.3.6 (ítem 1C): cola de incidencias de sync.
///
/// Solo dueño. Muestra las operaciones rechazadas que el servidor guardó
/// en incidencias_sync, con botones Aprobar (aplica la op original a su
/// tabla destino) y Descartar. Al resolver, el servidor re-secuenciá la
/// fila y el pull la actualiza.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../negocio.dart';
import '../sync.dart';
import 'app_bar.dart';
import 'auditoria.dart' show descripcionOp;
import 'componentes.dart';
import 'diseno.dart';
import 'widgets.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// SL-8 (G08-5): el estado de una incidencia de sync,
/// traducido para pantalla. La BD guarda el código crudo
/// ('aprobada', 'descartada') y la tarjeta lo pintaba tal
/// cual; aquí pasa por el mismo criterio que el resto de
/// traductores de la casa y un estado desconocido jamás
/// sale crudo. Top-level para tests.
String etiquetaEstadoIncidenciaSync(String? estado) => switch (estado) {
      'pendiente' => 'Pendiente',
      'aprobada' => 'Aprobada',
      'descartada' => 'Descartada',
      _ => 'Estado no reconocido${(estado ?? '').isEmpty ? '' : ' ($estado)'}',
    };

class IncidenciasSyncScreen extends StatefulWidget {
  const IncidenciasSyncScreen({super.key});

  @override
  State<IncidenciasSyncScreen> createState() => _IncidenciasSyncScreenState();
}

class _IncidenciasSyncScreenState extends State<IncidenciasSyncScreen> {
  bool _cargando = true;
  // (1.36 H-B4 136-907) el progreso es POR incidencia: la
  // lista no se vacía mientras una tarjeta se resuelve.
  final Set<String> _procesandoIds = {};
  // Auditoría Definitiva (B-15): error de carga VISIBLE. Esta
  // pantalla no recibió la familia R2-X1: su catch solo bajaba
  // _cargando y el build decía «Sin incidencias pendientes.»
  // — un fallo de lectura se pintaba como vacío, en silencio.
  String? _errorCarga;
  List<Map<String, dynamic>> _pendientes = [];
  List<Map<String, dynamic>> _resueltas = [];
  bool _verResueltas = false;
  // 1.25 T123 (F6-05): nombres de cliente resueltos al
  // cargar, para que el resumen no enseñe «cliente_id: 123».
  Map<int, String> _nombresClientes = {};

  @override
  void initState() {
    super.initState();
    // 1.49 (A1-20·d): idem — la carga inicial solo corre
    // para el dueño, que es quien ve la pantalla.
    if (AuthService().isOwner) _cargar();
  }

  // 1.50 (A1-17·d): single-flight y generación de la
  // carga, y guarda síncrona de _sincronizar — antes las
  // cargas se solapaban (doble toque, pull-to-refresh,
  // recarga tras decidir) y ganaba la última en TERMINAR,
  // no la última en empezar.
  Future<void>? _cargaEnVueloInc;
  int _generacionCargaInc = 0;
  bool _sincronizandoInc = false;

  Future<void> _cargar() {
    return _cargaEnVueloInc ??= _cargarInterno().whenComplete(() {
      _cargaEnVueloInc = null;
    });
  }

  /// 20×20 T5 · S11-85: la recarga tras DECIDIR no se
  /// une a una carga en vuelo ANTERIOR a la decisión
  /// (pintaría el estado de antes de decidir): espera a
  /// que esa termine y carga de nuevo.
  Future<void> _cargarTrasDecision() async {
    final enVuelo = _cargaEnVueloInc;
    if (enVuelo != null) {
      try {
        await enVuelo;
      } catch (_) {
        // La carga vieja falló: la fresca lo reintenta.
      }
    }
    await _cargar();
  }

  Future<void> _cargarInterno() async {
    final generacion = ++_generacionCargaInc;
    // 1.39 (G11-07): _cargar es alcanzable tras esperas
    // (_sincronizar → await → _cargar): sin esta guarda, salir
    // de la pantalla durante la espera lanzaba setState tras
    // dispose justo en este setState inicial.
    if (!mounted) return;
    setState(() => _cargando = true);
    try {
      final p = await incidenciasSyncPendientes();
      final r = await incidenciasSyncResueltas();
      // F6-05: resolver los nombres de los clientes citados
      // en los payloads (una pasada, sin N+1 en build).
      // 1.49 (A1-04·d): los nombres se resuelven en PARALELO
      // (antes un await por cliente distinto, en serie, y la
      // pantalla no pintaba hasta acabar el último).
      final cids = <int>{};
      for (final inc in [...p, ...r]) {
        final cid = _clienteIdDe(inc);
        if (cid != null && cid > 0) cids.add(cid);
      }
      final filas = await Future.wait([
        for (final cid in cids) clientePorId(cid),
      ]);
      final nombres = <int, String>{};
      var i = 0;
      for (final cid in cids) {
        final n = (filas[i++]?['nombre'] as String?)?.trim();
        if (n != null && n.isNotEmpty) nombres[cid] = n;
      }
      if (mounted && generacion == _generacionCargaInc) {
        setState(() {
          _pendientes = p;
          _resueltas = r;
          _nombresClientes = nombres;
          _cargando = false;
          _errorCarga = null;
        });
      }
    } catch (e) {
      // B-15 (familia R2-X1): bitácora + error visible con
      // Reintentar; nunca más «vacío» por un fallo de lectura.
      AppLog.error('incidencias_sync', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _cargando = false;
          _errorCarga = mensajeErrorAmable(e);
        });
      }
    }
  }

  /// 1.49 (A1-09·d): LA decodificación del payload de una
  /// incidencia, en un solo sitio (antes _clienteIdDe y
  /// _resumenPayload decodificaban cada una por su cuenta, y
  /// el resumen se volvía a decodificar en cada build).
  Map<String, dynamic>? _payloadDe(Map<String, dynamic> inc) {
    final raw = inc['payload'];
    if (raw == null || (raw is String && raw.isEmpty)) return null;
    try {
      return raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
    } catch (_) {
      return null;
    }
  }

  /// cliente_id citado en el payload de la incidencia.
  int? _clienteIdDe(Map<String, dynamic> inc) {
    final p = _payloadDe(inc);
    if (p == null) return null;
    try {
      return (p['cliente_id'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<void> _sincronizar() async {
    // 1.50 (A1-17·d): guarda síncrona anti-solape — un
    // segundo toque o pull-to-refresh mientras corre no
    // lanza otro alcance en paralelo.
    if (_sincronizandoInc) return;
    _sincronizandoInc = true;
    // 1.34 Campo 2 (P-7): regla de Jc — fresco (≤10 min)
    // solo relee lo local; viejo baja el alcance primero.
    // 1.36 H-C2 (136-906): si la sincronización FALLA se
    // dice como aviso (antes la excepción quedaba sin
    // atrapar y la pantalla no decía nada).
    try {
      if (!await SyncEngine.instance.datosFrescos()) {
        await SyncEngine.instance.sincronizarScope('incidencias_sync');
      }
      await _cargar();
    } catch (e) {
      AppLog.error('incidencias_sync', 'sincronizar_fallo', d: '$e');
      _aviso('No se pudo sincronizar: ${mensajeErrorAmable(e)}');
    } finally {
      _sincronizandoInc = false;
    }
  }

  /// 1.49 (A1-10·d): la cola común de decidir una incidencia
  /// (ejecutar la decisión, avisar, recargar y soltar el
  /// candado pase lo que pase): _aprobar y _descartar la
  /// copiaban entera y ya habían divergido una vez en la
  /// parte del diálogo. El diálogo de cada una se queda en
  /// su sitio — esta cola empieza DESPUÉS de decidir.
  Future<void> _ejecutarDecision(
    String idInc, {
    required Future<void> Function() accion,
    required String snackOk,
    required String eventoFallo,
    required String avisoFallo,
  }) async {
    var aplicada = false;
    var recargaFallo = false;
    try {
      await accion();
      aplicada = true;
      if (mounted) {
        mostrarSnack(context, snackOk,
            significado: SignificadoChip.exito);
        await _cargarTrasDecision();
      }
    } catch (e) {
      AppLog.error('incidencias_sync', eventoFallo, d: '$e');
      if (aplicada) {
        // 20×20 T5 · S11-84: la decisión SÍ se aplicó
        // pero la recarga falló: el candado NO se
        // libera (re-decidir sería decidir dos veces
        // la misma op) y el aviso dice exactamente eso.
        recargaFallo = true;
        _aviso('La decisión se aplicó, pero no se pudo '
            'recargar la lista: sal y vuelve a entrar '
            'antes de seguir decidiendo.');
      } else {
        _aviso('$avisoFallo: ${mensajeErrorAmable(e)}');
      }
    } finally {
      if (mounted && !recargaFallo) {
        setState(() => _procesandoIds.remove(idInc));
      }
    }
  }

  Future<void> _aprobar(Map<String, dynamic> inc) async {
    // 1.39 (G11-04): el candado se toma ANTES del diálogo —
    // antes se añadía tras confirmarlo y un doble toque
    // apilaba dos diálogos (y dos decisiones) para la misma
    // incidencia.
    final idInc = '${inc['id']}';
    if (_procesandoIds.contains(idInc)) return;
    setState(() => _procesandoIds.add(idInc));
    bool? ok;
    // 1.49 (A1-09·d): el resumen se calcula UNA vez para el
    // diálogo (antes se decodificaba dos veces en el mismo Text).
    final resumenDialogo = _resumenPayload(inc);
    try {
      ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Aprobar incidencia'),
          content: Text(
            'Se aplicará la operación "${descripcionOp('${inc['tipo'] ?? ''}')}" rechazada '
            // 1.39 (GD-09): el error de la incidencia se
            // dice traducido, como ya lo dice el «Motivo:»
            // de la propia fila de esta pantalla — el
            // diálogo lo pintaba crudo.
            '(${('${inc['error'] ?? ''}').isEmpty ? 'sin detalle' : errorSyncLegible('${inc['error']}')}).'
            // P-GES-16 (1.48): el diálogo nombra CLIENTE e
            // IMPORTE (el mismo resumen de la tarjeta) —
            // aprobar a ciegas con solo el tipo de op era
            // decidir dinero sin ver de quién es.
            '${resumenDialogo.isEmpty ? '\n\nNo se pudo leer el detalle de esta operación (cliente e importe): no se puede aprobar a ciegas.' : '\n\n$resumenDialogo'}'
            '${resumenDialogo.isEmpty ? '' : ' ¿Continuar?'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            // 20×20 T5 · S11-86: sin resumen legible no
            // hay botón de aprobar — decidir dinero sin
            // ver de quién es queda cerrado, no solo
            // avisado.
            if (resumenDialogo.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Aprobar'),
              ),
          ],
        ),
      );
    } catch (_) {
      ok = null;
    }
    if (ok != true || !mounted) {
      if (mounted) setState(() => _procesandoIds.remove(idInc));
      return;
    }
    await _ejecutarDecision(idInc,
        accion: () => aprobarIncidenciaSync(idInc),
        snackOk: 'Aprobación enviada. Se aplicará al sincronizar.',
        eventoFallo: 'aprobar_fallo',
        avisoFallo: 'No se pudo aprobar');
  }

  Future<void> _descartar(Map<String, dynamic> inc) async {
    // 1.39 (G11-04): candado ANTES del diálogo, como en
    // _aprobar — doble toque no apila dos descartes.
    final idIncD = '${inc['id']}';
    if (_procesandoIds.contains(idIncD)) return;
    setState(() => _procesandoIds.add(idIncD));
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de su controlador
    // (_DialogoDescartarIncidencia). Antes se creaba aquí y
    // se disponía nada más resolver el showDialog, con la
    // animación de salida aún reconstruyendo el campo (el
    // defecto D-B1-08; la captura previa del texto de la
    // 1.25 T41 solo evitaba perder la nota, no el uso tras
    // el dispose).
    // 1.50 (A1-18·d): el diálogo va en try/catch como el
    // de _aprobar — si lanzara, el id quedaba en
    // _procesandoIds para siempre y la tarjeta se quedaba
    // en «Procesando…» hasta reentrar a la pantalla.
    String? nota;
    try {
      nota = await showDialog<String>(
        context: context,
        builder: (_) => _DialogoDescartarIncidencia(
            descripcion: descripcionOp('${inc['tipo'] ?? ''}'),
            // P-GES-16: cliente e importe también al descartar.
            resumen: _resumenPayload(inc)),
      );
    } catch (e) {
      AppLog.error('incidencias_sync', 'descartar_dialogo_fallo',
          d: '$e');
      nota = null;
    }
    if (nota == null || !mounted) {
      if (mounted) setState(() => _procesandoIds.remove(idIncD));
      return;
    }
    final notaOk = nota;
    // 1.39 (G-A-44): descartarIncidenciaSync solo ENCOLA la
    // op; la incidencia sale de Pendientes mientras su
    // decisión siga en cola (negocio.dart).
    await _ejecutarDecision(idIncD,
        accion: () => descartarIncidenciaSync(idIncD,
            nota: notaOk.isEmpty ? null : notaOk),
        snackOk: 'Descartada. Se aplicará al sincronizar.',
        eventoFallo: 'descartar_fallo',
        avisoFallo: 'No se pudo descartar');
  }

  void _aviso(String msg) {
    if (!mounted) return;
    mostrarSnack(context, msg);
  }

  /// Resumen legible del payload para la tarjeta.
  String _resumenPayload(Map<String, dynamic> inc) {
    final p = _payloadDe(inc);
    if (p == null) return '';
    try {
      // F6-05: etiquetas en llano, sin claves del payload
      // («cliente_id: 123 · monto: 2000» no dice nada al
      // decidir). El cliente sale por su NOMBRE si el
      // payload lo trae o se resolvió al cargar.
      final partes = <String>[];
      // 1.50 (A1-19·d): lecturas TOLERANTES por campo —
      // antes dos casts duros (nombre as String?,
      // cliente_id as num?) dentro de un solo try hacían
      // que UN campo sucio tumbara el resumen entero y el
      // dueño decidiera dinero sin ver cliente ni importe.
      // Ahora cada campo se lee a su manera y el resto del
      // resumen sobrevive.
      final nombrePayload =
          p['nombre'] is String ? (p['nombre'] as String).trim() : null;
      final cidCrudo = p['cliente_id'];
      final cid = cidCrudo is num
          ? cidCrudo.toInt()
          : int.tryParse('${cidCrudo ?? ''}');
      final nombre = (nombrePayload != null && nombrePayload.isNotEmpty)
          ? nombrePayload
          : (cid != null ? _nombresClientes[cid] : null);
      if (nombre != null && nombre.isNotEmpty) {
        partes.add('Cliente: $nombre');
      }
      // G#40 (Hy4): la moneda sale del payload (la op de
      // saldar fiado la trae: un fiado en USD se rotulaba
      // «CUP» y el dueño decidía sobre un monto mal
      // rotulado; el servidor sí aplica la moneda real).
      final monedaRaw = '${p['moneda'] ?? ''}'.trim();
      final moneda = monedaRaw.isEmpty ? 'CUP' : monedaRaw;
      if (p['monto'] != null) {
        partes.add('Monto: ${fmtMonto(p['monto'])} $moneda');
      }
      if (p['total'] != null) {
        partes.add('Total: ${fmtMonto(p['total'])} $moneda');
      }
      if (p['concepto'] != null) partes.add('Concepto: ${p['concepto']}');
      if (p['fecha'] != null) {
        partes.add('Fecha: ${fmtFecha('${p['fecha']}')}');
      }
      return partes.take(4).join(' · ');
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Incidencias de sync'),
        body: const Center(
            child: Text('Solo el dueño puede revisar estas incidencias.')),
      );
    }
    final lista = _verResueltas ? _resueltas : _pendientes;
    return Scaffold(
      appBar: appBarIron(
        'Incidencias de sync',
        acciones: [
          IconButton(
            tooltip: 'Sincronizar',
            icon: const Icon(Icons.sync_rounded),
            onPressed: _sincronizar,
          ),
        ],
      ),
      body: Column(
        children: [
          // P-GES-12 (1.48): fuera el SyncBanner deprecado
          // de esta pantalla — el estado de sync se dice una
          // sola vez, con el icono y la palabra de cabecera.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                    value: false,
                    label: Text('Pendientes (${_pendientes.length})')),
                ButtonSegment(
                    value: true,
                    label: Text('Resueltas (${_resueltas.length})')),
              ],
              selected: {_verResueltas},
              // 1.36 H-B1 (136-322): guarda de selección
              // vacía antes de s.first.
              onSelectionChanged: (s) {
                if (s.isEmpty) return;
                setState(() => _verResueltas = s.first);
              },
            ),
          ),
          Expanded(
            child: _cargando
                ? const EstadoCargando(texto: 'Cargando incidencias…')
                : _errorCarga != null
                    ? EstadoError(
                        titulo: 'No se pudieron cargar las incidencias',
                        detalle: _errorCarga,
                        onReintentar: _cargar,
                      )
                    : lista.isEmpty
                        ? EstadoVacio(
                            icono: _verResueltas
                                ? Icons.history_rounded
                                : Icons.check_circle_outline_rounded,
                            titulo: _verResueltas
                                ? 'Sin incidencias resueltas todavía'
                                : 'Sin incidencias pendientes',
                            subtitulo: _verResueltas
                                ? 'Las que resuelvas aparecerán aquí.'
                                : 'Nada espera tu decisión ahora.',
                          )
                        : RefrescoIron(
                            // (1.36 H-B4 136-907) bajar para
                            // actualizar SINCRONIZA el alcance,
                            // no solo relee lo local.
                            onRefresh: _sincronizar,
                            child: ListView.builder(
                              padding: const EdgeInsets.all(AppEspacio.lg),
                              itemCount: lista.length,
                              itemBuilder: (_, i) => _tarjeta(lista[i]),
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  // 1.30 D5 (UI130-19): la tarjeta adopta la anatomía común
  // [TarjetaDecision] que comparte con la incidencia
  // operativa: cabecera (icono + título + chip de estado),
  // contexto (dispositivo · fecha), el motivo en la
  // superficie de aviso y el pie con Descartar (destructiva)
  // y Aprobar (primaria) SOLO si sigue pendiente. Las
  // acciones y sus diálogos no cambian.
  Widget _tarjeta(Map<String, dynamic> inc) {
    final pendiente = (inc['estado'] as String?) == 'pendiente';
    final resumen = _resumenPayload(inc);
    final resueltaPor = (inc['resuelta_por'] as String?) ?? '';
    final resumenCompleto = [
      if (resumen.isNotEmpty) resumen,
      if (!pendiente && resueltaPor.isNotEmpty)
        // G08-5: la fecha de resolución también va formateada.
        'Resuelta por $resueltaPor · ${fmtFecha('${inc['resuelta_en'] ?? ''}')}',
    ].join('\n');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: TarjetaDecision(
        // F2E-18: el icono y su color siguen al estado —
        // una aprobada no luce «problema» en alerta.
        icono: pendiente
            ? Icons.sync_problem_rounded
            : inc['estado'] == 'aprobada'
                ? Icons.check_circle_rounded
                : Icons.cancel_rounded,
        colorIcono: pendiente
            ? AppColores.alerta
            : inc['estado'] == 'aprobada'
                ? AppColores.exito
                : AppColores.textoSecundario(context),
        // F6-05: el tipo de op traducido, no la clave cruda
        // («pago_mensual»).
        titulo: descripcionOp('${inc['tipo'] ?? ''}'),
        chipEstado: ChipEstado.semantico(
          // G08-5: estado traducido, nunca el código crudo.
          texto: etiquetaEstadoIncidenciaSync('${inc['estado'] ?? ''}'),
          significado: pendiente
              ? SignificadoChip.alerta
              : inc['estado'] == 'aprobada'
                  ? SignificadoChip.exito
                  : SignificadoChip.neutral,
        ),
        // G08-5: la fecha del contexto con fmtFecha, como el
        // resumen del payload de esta misma tarjeta.
        contexto:
            '${inc['dispositivo'] ?? '—'} · ${fmtFecha('${inc['creada_en'] ?? ''}')}',
        motivo: (inc['error'] as String?)?.isNotEmpty == true
            ? 'Motivo: ${errorSyncLegible('${inc['error']}')}'
            : null,
        resumen: resumenCompleto.isEmpty ? null : resumenCompleto,
        pie: pendiente
            ? Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  // (1.36 H-B4 136-907) progreso en ESTA tarjeta.
                  if (_procesandoIds.contains('${inc['id']}')) ...[
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    const Text('Procesando…',
                        style: AppTexto.secundario),
                    const SizedBox(width: 12),
                  ],
                  TextButton.icon(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: const Text('Descartar'),
                    onPressed: _procesandoIds.contains('${inc['id']}')
                        ? null
                        : () => _descartar(inc),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('Aprobar'),
                    onPressed: _procesandoIds.contains('${inc['id']}')
                        ? null
                        : () => _aprobar(inc),
                  ),
                ],
              )
            : null,
      ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Descartar
/// incidencia» como StatefulWidget DUEÑO de su controlador,
/// dispuesto en dispose() — el patrón de la casa. Devuelve
/// la nota tecleada (recortada) al confirmar; null al
/// cancelar.
class _DialogoDescartarIncidencia extends StatefulWidget {
  const _DialogoDescartarIncidencia(
      {required this.descripcion, this.resumen = ''});

  final String descripcion;

  /// P-GES-16: resumen con cliente e importe de la tarjeta.
  final String resumen;

  @override
  State<_DialogoDescartarIncidencia> createState() =>
      _DialogoDescartarIncidenciaState();
}

class _DialogoDescartarIncidenciaState
    extends State<_DialogoDescartarIncidencia> {
  final _notaCtrl = TextEditingController();

  @override
  void dispose() {
    _notaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // F2E-18: el diálogo de descartar es el DialogoApp de
    // la casa y la destructiva lleva su señal de peligro,
    // como en las pantallas hermanas.
    return DialogoApp(
      titulo: 'Descartar incidencia',
      iconoTitulo: Icons.block_rounded,
      colorIconoTitulo: AppColores.error,
      contenido: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Se descartará la operación "${widget.descripcion}" '
                'sin aplicarla.'
                '${widget.resumen.isEmpty ? '' : '\n\n${widget.resumen}'}'),
            const SizedBox(height: 12),
            TextField(
              controller: _notaCtrl,
              decoration: const InputDecoration(
                labelText: 'Nota (opcional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_notaCtrl.text.trim()),
          style: FilledButton.styleFrom(
            backgroundColor: AppColores.error,
            foregroundColor: Colors.white,
          ),
          child: const Text('Descartar'),
        ),
      ],
    );
  }
}
