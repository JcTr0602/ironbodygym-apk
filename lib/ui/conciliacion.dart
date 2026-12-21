/// T4 (1.20): bandeja «Transferencias por comprobar» del
/// dueño + diálogo compartido de conciliación (lo usan la
/// bandeja y la ficha del cliente).
///
/// La conciliación es CONTROL, no contabilidad: marcar una
/// transferencia no toca la vigencia ni el dinero (la
/// semántica aprobada por Jc: la transferencia pendiente
/// extiende la vigencia igual). El servidor valida dueño,
/// estado esperado (CAS) y nota obligatoria en
/// problema/rechazada; si el estado ya cambió en otro
/// teléfono, la op rebota y llega por incidencias.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../comprobantes.dart';
import '../conciliacion.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../sync.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// Color semántico del chip de cada estado de conciliación.
SignificadoChip significadoConciliacion(String estado) {
  switch (estado) {
    case 'pendiente':
      return SignificadoChip.alerta;
    case 'comprobada':
      return SignificadoChip.exito;
    case 'problema':
    case 'rechazada':
      return SignificadoChip.error;
    default:
      return SignificadoChip.neutral;
  }
}

/// Diálogo para conciliar UN pago por transferencia.
/// Devuelve true si se encoló la marca (el espejo se
/// actualiza al sincronizar; no hay edición optimista).
Future<bool> mostrarDialogoConciliar(
  BuildContext context, {
  required Map<String, dynamic> pago,
  String? nombreCliente,
}) async {
  // 1.29 (Oleada 4, barrido): el diálogo vive en un
  // StatefulWidget dueño de su controlador (_DialogoConciliar);
  // ver su doc. El aviso de éxito sigue aquí, como siempre.
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _DialogoConciliar(pago: pago, nombreCliente: nombreCliente),
  );
  if (ok == true && context.mounted) {
    mostrarSnack(context, 'Conciliación guardada (se sincronizará)',
        significado: SignificadoChip.exito);
  }
  return ok == true;
}

/// 1.50 A5b-27: guarda de vuelo de la resolución del
/// comprobante — toques repetidos no lanzan resoluciones
/// paralelas ni apilan diálogos.
bool _verComprobanteEnVuelo = false;

/// Ver la foto del comprobante de una transferencia (misma
/// cadena de resolución que la ficha: archivo local → ruta
/// guardada → ruta determinista vía FotoCache).
Future<void> verComprobanteTransferencia(
    BuildContext context, String uuid) async {
  // 1.50 A5b-27 (acotada: indicador + guarda, SIN timeout
  // nuevo): la resolución puede tardar (descarga) y el toque
  // parecía muerto; ahora hay indicador visible y un segundo
  // toque no entra.
  if (_verComprobanteEnVuelo) return;
  _verComprobanteEnVuelo = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator()),
  ));
  try {
    await _verComprobanteResuelto(context, uuid);
  } finally {
    _verComprobanteEnVuelo = false;
    if (context.mounted) Navigator.of(context).pop();
  }
}

Future<void> _verComprobanteResuelto(
    BuildContext context, String uuid) async {
  File? local;
  // DIN2-3-25 (1.49): cada ruta se intenta en SU try — un
  // solo try/catch envolvía la ruta exacta y el bucle de
  // rutas deterministas, y si obtener(exacta) lanzaba, el
  // bucle nunca corría: el comprobante existía en otra
  // ruta y el dueño no podía verlo.
  try {
    final fila = await ComprobantesService.instance.filaDe(uuid);
    final ruta = fila?['ruta_local'] as String?;
    if (ruta != null) {
      final f = File(ruta);
      if (await f.exists() && await f.length() > 0) local = f;
    }
    if (local == null) {
      final exacta = fila?['storage_path'] as String?;
      if (exacta != null && exacta.isNotEmpty) {
        try {
          local = await FotoCache.instance.obtener(exacta);
        } catch (e) {
          AppLog.error('conciliacion', 'comprobante_fallo',
              d: 'ruta exacta: $e');
        }
      }
    }
    if (local == null) {
      for (final ext in ['webp', 'jpg']) {
        try {
          local = await FotoCache.instance
              .obtener(rutaStorageComprobante(uuid, ext));
        } catch (e) {
          AppLog.error('conciliacion', 'comprobante_fallo',
              d: 'ruta $ext: $e');
        }
        if (local != null) break;
      }
    }
  } catch (e) {
    // 1.36 H-B2 (136-666): el fallo de resolución del
    // comprobante queda en bitácora (antes, silencio).
    AppLog.error('conciliacion', 'comprobante_fallo', d: '$e');
  }
  if (!context.mounted) return;
  if (local == null) {
    mostrarSnack(context,
        'El comprobante aún no está disponible en este teléfono',
        significado: SignificadoChip.alerta);
    return;
  }
  final archivo = local;
  await showDialog<void>(
    context: context,
    builder: (ctx) => DialogoApp(
      titulo: 'Comprobante de la transferencia',
      iconoTitulo: Icons.image_rounded,
      // FIN-02 de Argón (1.20): zoom con pellizco — los números
      // de confirmación bancaria tienen tipografía pequeña.
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 136-666: la ayuda del gesto de zoom se dice.
          const Padding(
            padding: EdgeInsets.only(bottom: AppEspacio.sm),
            child: Text('Pellizca para ampliar el comprobante.',
                style: AppTexto.secundario),
          ),
          Flexible(
            child: InteractiveViewer(
        minScale: 1.0,
        maxScale: 4.0,
        // 1.32 (S-G3/Paso 0): NO es una lista — es el
        // comprobante a pantalla con zoom ×4, donde la
        // legibilidad bancaria manda: la cota es generosa
        // (1600 px) y solo evita decodificar una foto de
        // 100+ MP entera; el detalle del zoom no se toca.
        child: Image.file(archivo,
            cacheWidth: 1600,
            errorBuilder: (context, error, stackTrace) => const Text(
                'No se pudo mostrar la imagen del comprobante.')),
            ),
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}

/// Bandeja del dueño: transferencias pendientes de
/// comprobación (y con problema) + resueltas recientes.
/// Los pagos históricos (anteriores a T4) no entran.
class ConciliacionScreen extends StatefulWidget {
  const ConciliacionScreen({super.key});

  @override
  State<ConciliacionScreen> createState() =>
      _ConciliacionScreenState();
}

class _ConciliacionScreenState extends State<ConciliacionScreen> {
  bool _cargando = true;
  // Yunque de App 1.31 (C1-2): el fallo de carga se PINTA
  // como error, no como «no hay transferencias esperando».
  String? _falloCarga;
  List<Map<String, dynamic>> _porComprobar = [];
  List<Map<String, dynamic>> _resueltas = [];
  int _resueltasTotal = 0;
  // DIN2-3-18 (1.49): filas cuyo estado no es ninguno de
  // los conocidos (ni accionable ni resuelta): antes no
  // entraban en NINGUNA sección y una transferencia con
  // un estado raro quedaba fuera de la vista del dueño.
  List<Map<String, dynamic>> _otrosEstados = [];
  Map<int, String> _nombres = {};
  // (M2-BC B4) conciliación en lote: modo selección sobre
  // las «por comprobar» y el conjunto de ids elegidos.
  bool _seleccionando = false;
  final Set<int> _seleccion = {};

  void _alternarSeleccion(int id, bool? v) {
    setState(() {
      if (v == true) {
        _seleccion.add(id);
      } else {
        _seleccion.remove(id);
      }
    });
  }

  /// Corrección A3-D1 (auditorías 1.28): guarda de vuelo
  /// del lote — el marcado tarda segundos (una op por
  /// fila) y el botón quedaba vivo con la selección
  /// intacta: un segundo toque abría otro diálogo y
  /// lanzaba un SEGUNDO lote concurrente.
  bool _marcandoLote = false;

  /// (M2-BC B4) marca las seleccionadas como comprobadas
  /// en una sola pasada (servicio: [marcarLoteComprobadas])
  /// y reporta marcadas/omitidas con honestidad.
  Future<void> _marcarLote() async {
    if (_marcandoLote) return;
    setState(() => _marcandoLote = true);
    try {
      await _marcarLoteReal();
    } finally {
      if (mounted) setState(() => _marcandoLote = false);
    }
  }

  Future<void> _marcarLoteReal() async {
    final filas = [
      for (final p in _porComprobar)
        if (_seleccion.contains((p['id'] as num?)?.toInt())) p,
    ];
    if (filas.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Conciliar en lote'),
        content: Text(
            '¿Marcar ${filas.length} '
            '${filas.length == 1 ? 'transferencia' : 'transferencias'} '
            'como comprobadas? Solo entran las que siguen «por '
            'comprobar»; las que ya tengan marca en cola se '
            'omiten.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          BotonPrimario(
            texto: 'Marcar comprobadas',
            onPressed: () => Navigator.pop(ctx, true),
            expandido: false,
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // P-GES-27 (1.48): el lote tenía el await SIN catch — un
    // fallo del servicio moría como excepción asíncrona y la
    // bandeja no decía nada. Ahora el fallo se ve y se nombra.
    late final ({int marcadas, int omitidas}) r;
    try {
      r = await ConciliacionService.instance
          .marcarLoteComprobadas(filas);
    } catch (e) {
      AppLog.error('conciliacion', 'lote_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(context,
          'No se pudo conciliar el lote: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
      return;
    }
    if (!mounted) return;
    setState(() {
      _seleccion.clear();
      _seleccionando = false;
    });
    mostrarSnack(
      context,
      r.omitidas == 0
          ? '${r.marcadas} transferencias marcadas como comprobadas'
          : '${r.marcadas} marcadas · ${r.omitidas} omitidas '
              '(ya tenían marca en cola)',
      significado: r.omitidas == 0
          ? SignificadoChip.exito
          : SignificadoChip.alerta,
    );
    _cargar();
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final filas =
          await ConciliacionService.instance.transferencias();
      // 1.49 (A5b-01): el mapa id→nombre solo necesita los
      // clientes de ESTAS transferencias, no el espejo entero
      // de clientes (mirrorPorIds, la vía que ya usan otros
      // flujos). El mapa resultante es el mismo para esos ids.
      final idsClientes = <int>{
        for (final r in filas)
          if (r['cliente_id'] is num) (r['cliente_id'] as num).toInt(),
      };
      final clientes = await LocalDb.instance
          .mirrorPorIds('clientes', idsClientes.toList());
      if (mounted) {
        setState(() {
          _nombres = {
            for (final c in clientes)
              if (c['id'] is num)
                (c['id'] as num).toInt(): '${c['nombre'] ?? ''}',
          };
          _porComprobar = filas
              .where((r) => conciliacionAccionable(
                  r['_conciliacion'] as String))
              .toList();
          final resueltasTodas = filas
              .where((r) =>
                  r['_conciliacion'] == 'comprobada' ||
                  r['_conciliacion'] == 'rechazada')
              .toList();
          // F2F-23 (113-27): el corte a 20 se cuenta y se avisa
          // en la cabecera de la sección, no es silencioso.
          _resueltasTotal = resueltasTodas.length;
          _resueltas = resueltasTodas.take(20).toList();
          // DIN2-3-18: todo lo que no es accionable ni
          // resuelta conocida va a «Otros estados» —
          // 'historico' y cualquier estado desconocido
          // quedan a la vista, no en un limbo.
          _otrosEstados = filas
              .where((r) =>
                  !conciliacionAccionable(
                      r['_conciliacion'] as String) &&
                  r['_conciliacion'] != 'comprobada' &&
                  r['_conciliacion'] != 'rechazada')
              .toList();
          // 1.36 H-C2 (136-665): la selección se poda a los
          // ids que siguen por comprobar (antes el contador
          // contaba filas ya fuera de la lista).
          final presentes = {
            for (final p in _porComprobar)
              if ((p['id'] as num?) != null) (p['id'] as num).toInt(),
          };
          _seleccion.removeWhere((id) => !presentes.contains(id));
          _falloCarga = null;
          _cargando = false;
        });
      }
    } catch (e) {
      // Yunque de App 1.31 (C1-2): bitácora + error visible.
      // Antes el fallo se leía como «todas comprobadas» y el
      // dueño podía cerrar el día creyendo que no quedaba
      // nada por comprobar.
      AppLog.error('conciliacion', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _falloCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  String _nombreDe(Map<String, dynamic> p) {
    final id = p['cliente_id'];
    // F2F-23 (113-19): el desconocido no se disfraza de un
    // «Cliente» genérico igual para todos.
    if (id is num) return _nombres[id.toInt()] ?? 'Cliente sin identificar';
    return 'Sin cliente';
  }

  /// A5b-02: los constructores de la bandeja, en el orden de
  /// siempre: cabecera, aviso de selección, filas por comprobar
  /// (o el vacío), cabecera de resueltas y sus filas (máx. 20),
  /// y la sección de otros estados (DIN2-3-18).
  List<Widget Function()> get _constructoresBandeja => [

                        () => EncabezadoSeccion(
                            titulo:
                                'Por comprobar (${_porComprobar.length})'),
                        if (_seleccionando)
                          () => Builder(
                                builder: (context) => Padding(
                                  padding: const EdgeInsets.only(
                                      bottom: AppEspacio.sm),
                                  child: Text(
                                    'Toca las casillas de las que ya '
                                    'comprobaste en tu cuenta y márcalas '
                                    'todas de una vez.',
                                    style: AppTexto.metadato.copyWith(
                                        color:
                                            AppColores.textoSecundario(
                                                context)),
                                  ),
                                ),
                              ),
                        if (_porComprobar.isEmpty)
                          // 1.30 (Oleada D6, UI130-22): la
                          // cola por revisar vacía pasa del
                          // texto plano en tarjeta al
                          // EstadoVacio sin marco, con el
                          // calendario de la lámina. (La
                          // FranjaPorRevisar no pinta nada
                          // sin ítems, por diseño D-23.)
                          () => const EstadoVacio(
                                sinMarco: true,
                                ilustracion:
                                    'assets/vacio_calendario.webp',
                                icono: Icons.event_available_rounded,
                                titulo: 'No hay transferencias '
                                    'esperando comprobación.',
                              )
                        else
                          for (final p in _porComprobar) () => _fila(p),
                        if (_resueltas.isNotEmpty) ...[
                          () => EncabezadoSeccion(
                              titulo: _resueltasTotal > _resueltas.length
                                  ? 'Resueltas recientes '
                                      '(${_resueltas.length} de '
                                      '$_resueltasTotal)'
                                  : 'Resueltas recientes'),
                          for (final p in _resueltas) () => _fila(p),
                        ],
                        // DIN2-3-18: la sección que recoge
                        // lo que no encaja en ninguna otra.
                        // (Integración: vive en los constructores
                        // perezosos de A5b-02, no en el build.)
                        if (_otrosEstados.isNotEmpty) ...[
                          () => EncabezadoSeccion(
                              titulo: 'Otros estados '
                                  '(${_otrosEstados.length})'),
                          () => const Padding(
                            padding: EdgeInsets.only(
                                bottom: AppEspacio.sm),
                            child: Text(
                              'Transferencias con un estado '
                              'que la bandeja no clasifica '
                              '(históricas o un estado '
                              'desconocido): quedan a la vista '
                              'para que ninguna se pierda.',
                              style: AppTexto.metadato,
                            ),
                          ),
                          for (final p in _otrosEstados) () => _fila(p),
                        ],
  ];

  Widget _fila(Map<String, dynamic> p) {
    final estado = p['_conciliacion'] as String;
    final uuid = '${p['comprobante_uuid'] ?? ''}';
    final nota = '${p['conciliacion_nota'] ?? ''}'.trim();
    final cobradoPor =
        '${p['registrado_por_nombre'] ?? p['registrado_por'] ?? ''}';
    final idFila = (p['id'] as num?)?.toInt();
    // 1.39 (Argón M6-04): la marca en cola se enseña con SU
    // estado, no con el destino como si ya fuera el estado
    // del pago: viva → «por sincronizar»; en error → error
    // con motivo y reintento; rechazada → el aviso y la fila
    // vuelve a ser accionable.
    final estadoOp = p['_conciliacionEstadoOp'] as String?;
    final destinoEnCola =
        p['_conciliacionDestinoEnCola'] as String?;
    final enCola = p['_conciliacionEnCola'] == true;
    final textoChip = switch (estadoOp) {
      'error' => 'Error al sincronizar',
      _ when enCola =>
        '${etiquetaConciliacion(estado)} · por sincronizar',
      _ => etiquetaConciliacion(estado),
    };
    final significadoChipFila = estadoOp == 'error'
        ? SignificadoChip.error
        : enCola
            ? SignificadoChip.alerta
            : significadoConciliacion(estado);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      // 136-669: la fila se anuncia con su resumen.
      child: Semantics(
        label: '${_nombreDe(p)}: ${fmtMonto(p['monto'])} CUP · '
            '${etiquetaConciliacion(estado)}',
        child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // (M2-BC B4) casilla del lote: solo en modo
                // selección y solo en las accionables (las
                // resueltas no entran al lote).
                // 1.39 (Argón M6-04): con una marca viva en
                // cola tampoco entra (el servicio la
                // rechazaría por duplicada).
                if (_seleccionando &&
                    conciliacionAccionable(estado) &&
                    !enCola &&
                    idFila != null)
                  Checkbox(
                    value: _seleccion.contains(idFila),
                    onChanged: (v) => _alternarSeleccion(idFila, v),
                  ),
                Expanded(
                  child: Text(_nombreDe(p),
                      // F2F-23 (113-19): el nombre no empuja al chip
                      // fuera de la fila a 360 dp.
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.subtitulo),
                ),
                // 136-669: el chip cruza al cambiar el
                // estado de la transferencia.
                AnimatedSwitcher(
                  duration: AppMovimiento.corta,
                  child: ChipEstado.semantico(
                    key: ValueKey(textoChip),
                    texto: textoChip,
                    significado: significadoChipFila,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(
              '${fmtMonto(p['monto'])} CUP · '
              '${fmtFecha('${p['fecha'] ?? ''}')}', 
              // F2F-23 (113-17): importe y fecha son la clave
              // bancaria de la fila — van con peso de dinero, no
              // en el secundario más débil.
              style: AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w700),
            ),
            if (cobradoPor.isNotEmpty)
              Text('Cobrado por $cobradoPor',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context))),
            // FIN-02 de Argón (1.20): la nota se muestra siempre
            // que exista (también en comprobadas: puede ser una
            // aclaración útil); en error solo para problema y
            // rechazada.
            if (nota.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text('Nota: $nota',
                    // 1.29 (Oleada 2): rol de TEXTO de error
                    // de la Oleada 1 en la nota de problema.
                    style: AppTexto.metadato.copyWith(
                        color: (estado == 'problema' ||
                                estado == 'rechazada')
                            ? AppColores.errorTexto(context)
                            : AppColores.textoSecundario(context))),
              ),
            // 1.39 (Argón M6-04): el destino de la marca y
            // el estado de su op, en palabras: nada de
            // destinos pintados como hechos.
            if (estadoOp == 'pendiente' || estadoOp == 'enviada')
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                    'Marca «${etiquetaConciliacion(destinoEnCola ?? '')}» '
                    'pendiente de sincronizar.',
                    style: AppTexto.metadato.copyWith(
                        color:
                            AppColores.textoSecundario(context))),
              ),
            if (estadoOp == 'error')
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'La marca '
                        '«${etiquetaConciliacion(destinoEnCola ?? '')}» '
                        'no pudo subirse.',
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.errorTexto(context)),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        SyncEngine.instance.pushEnSegundoPlano();
                        mostrarSnack(context,
                            'Reintentando la sincronización…');
                      },
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            if (estadoOp == 'rechazada')
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                  'El servidor rechazó la marca '
                  '«${etiquetaConciliacion(destinoEnCola ?? '')}». '
                  'Puedes volver a conciliar.',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.errorTexto(context)),
                ),
              ),
            const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                if (uuid.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.image_rounded, size: 18),
                    label: const Text('Comprobante'),
                    onPressed: () =>
                        verComprobanteTransferencia(context, uuid),
                  ),
                const Spacer(),
                // 1.36 H-C2 (136-664): «Conciliar» solo en
                // filas accionables y fuera del modo lote —
                // en resueltas abría un diálogo con destino
                // pendiente incoherente con su estado.
                // 1.39 (Argón M6-04): con una marca viva en
                // cola tampoco (el servicio la rechaza por
                // duplicada: mejor no ofrecer el gesto).
                if (conciliacionAccionable(estado) &&
                    !enCola &&
                    !_seleccionando)
                  ElevatedButton.icon(
                    icon:
                        const Icon(Icons.fact_check_rounded, size: 18),
                    label: const Text('Conciliar'),
                    onPressed: () async {
                      final ok = await mostrarDialogoConciliar(
                        context,
                        pago: p,
                        nombreCliente: _nombreDe(p),
                      );
                      if (ok) _cargar();
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Transferencias'),
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño concilia transferencias',
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron(
        'Transferencias por comprobar',
        acciones: [
          // (M2-BC B4) entrar/salir del modo de conciliación
          // en lote (solo si hay algo por comprobar).
          if (_porComprobar.isNotEmpty)
            IconButton(
              icon: Icon(_seleccionando
                  ? Icons.close_rounded
                  : Icons.checklist_rounded),
              tooltip: _seleccionando
                  ? 'Salir del lote'
                  : 'Conciliar en lote',
              onPressed: () => setState(() {
                _seleccionando = !_seleccionando;
                if (!_seleccionando) _seleccion.clear();
              }),
            ),
          IconButton(
            // 136-669: refresco con guarda.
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
      body: _cargando
          // 1.36 H-B2 (136-669): esqueleto estructural.
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonLista(items: 3),
            )
          : _falloCarga != null
              ? EstadoError(
                  detalle: _falloCarga,
                  onReintentar: _cargar,
                )
              : Column(
              children: [
                Expanded(
                  child: RefrescoIron(
                    onRefresh: _cargar,
                    // 1.49 (A5b-02): construcción PEREZOSA de la
                    // bandeja — antes el ListView(children:)
                    // creaba todas las filas en el primer frame.
                    // La lista de constructores es ligera
                    // (cierres) y cada widget nace solo cuando
                    // el sliver lo pide; contenido y orden, los
                    // mismos de siempre.
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding:
                              const EdgeInsets.all(AppEspacio.lg),
                          sliver: SliverList.builder(
                            itemCount:
                                _constructoresBandeja.length,
                            itemBuilder: (context, i) =>
                                _constructoresBandeja[i](),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // (M2-BC B4) barra del lote con la selección.
                if (_seleccionando && _seleccion.isNotEmpty)
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.all(AppEspacio.md),
                      child: BotonPrimario(
                        texto: 'Marcar comprobadas '
                            '(${_seleccion.length})',
                        icono: Icons.fact_check_rounded,
                        // Corrección A3-D1: mientras el lote
                        // corre, el botón se deshabilita y
                        // enseña el indicador.
                        onPressed: _marcandoLote ? null : _marcarLote,
                        cargando: _marcandoLote,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Conciliar
/// transferencia» como StatefulWidget DUEÑO de su
/// controlador, dispuesto en dispose() — el patrón de la
/// casa. Antes el controlador se creaba en la función y se
/// disponía nada más resolver el showDialog, con la
/// animación de salida aún reconstruyendo el campo
/// (defecto D-B1-08). El cuerpo del diálogo (chips de
/// estado, nota obligatoria según destino, guardado en
/// vuelo con su error visible) se movió verbatim; devuelve
/// true solo si la marca se guardó.
class _DialogoConciliar extends StatefulWidget {
  const _DialogoConciliar({required this.pago, this.nombreCliente});

  final Map<String, dynamic> pago;
  final String? nombreCliente;

  @override
  State<_DialogoConciliar> createState() => _DialogoConciliarState();
}

class _DialogoConciliarState extends State<_DialogoConciliar> {
  late final String _actual;
  late final List<String> _opciones;
  late final TextEditingController _notaCtrl;
  // P-GES-27 (1.48): el destino nace SIN preselección (antes
  // abría en «comprobada» elegido).
  String? _destino;
  bool _errorNota = false;
  // (M2-A A10) guarda en vuelo del Guardar + error de
  // servicio visible sin cerrar el diálogo.
  bool _guardando = false;
  String? _errorGuardado;

  /// 1.39 (Argón M6-04): de una comprobada no se sale desde
  /// este diálogo (el servicio lo rechaza y el servidor lo
  /// protege con su CAS).
  bool get _yaComprobada => _actual == 'comprobada';

  /// 1.39 (Argón M6-04): la fila ya trae una marca viva en
  /// cola (la bandeja la bloquea antes; la ficha puede
  /// llegar aquí con la marca puesta desde otro camino).
  bool get _marcaEnCola => widget.pago['_conciliacionEnCola'] == true;

  bool get _bloqueado => _yaComprobada || _marcaEnCola;

  @override
  void initState() {
    super.initState();
    _actual = estadoConciliacion(widget.pago);
    // 1.39 (Argón M6-04): 'pendiente' ya NO es un destino:
    // desmarcaría el pago y lo sacaría de la bandeja sin
    // dejar rastro (el servicio también lo rechaza).
    const destinos = ['comprobada', 'problema', 'rechazada'];
    _opciones = destinos.where((d) => d != _actual).toList();
    _destino = null;
    // FIN-02 de Argón (1.20): la nota previa se precarga (si la
    // transferencia ya tenía una, el dueño la ve al reabrir).
    _notaCtrl = TextEditingController(
        text: '${widget.pago['conciliacion_nota'] ?? ''}');
  }

  @override
  void dispose() {
    _notaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notaObligatoria =
        _destino == 'problema' || _destino == 'rechazada';
    // 1.50 A5b-16: mientras se guarda, el diálogo no se
    // cierra (PopScope + Cancelar deshabilitado): antes
    // «Cancelar» cerraba sin condición con marcar() en
    // vuelo y la conciliación quedaba marcada sin refresco
    // ni aviso — una conciliación fantasma.
    return PopScope(
      canPop: !_guardando,
      child: DialogoApp(
          titulo: 'Conciliar transferencia',
          iconoTitulo: Icons.fact_check_rounded,
          contenido: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // F3B-46: el movimiento que se concilia va
                // FIJADO arriba del diálogo en su tarjeta
                // (importe héroe, fecha y concepto/cliente):
                // no se pierde de vista mientras se elige el
                // destino, y el resto del contenido cuelga
                // debajo de esta tarjeta.
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppEspacio.md),
                  decoration: BoxDecoration(
                    color: AppColores.superficieElevada(context),
                    borderRadius:
                        BorderRadius.circular(AppRadio.md),
                    border: Border.all(
                        color: AppColores.bordeTarjeta(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${fmtMonto(widget.pago['monto'])} CUP',
                        style: AppTexto.titulo.copyWith(
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [
                            FontFeature.tabularFigures()
                          ],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${fmtFecha('${widget.pago['fecha'] ?? ''}')}'
                        '${widget.nombreCliente != null && widget.nombreCliente!.isNotEmpty ? ' · ${widget.nombreCliente}' : ''}',
                        style: AppTexto.secundario,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppEspacio.sm),
                Row(
                  children: [
                    const Text('Estado actual: ',
                        style: AppTexto.secundario),
                    ChipEstado.semantico(
                      texto: etiquetaConciliacion(_actual),
                      significado: significadoConciliacion(_actual),
                    ),
                  ],
                ),
                if (_yaComprobada) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    'Este pago ya está comprobado: su estado no '
                    'se cambia desde aquí.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ],
                if (_marcaEnCola) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    'Ya hay una marca de este pago esperando '
                    'sincronización.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ],
                const SizedBox(height: AppEspacio.lg),
                const Text('Nuevo estado',
                    style: AppTexto.etiqueta),
                const SizedBox(height: AppEspacio.sm),
                Wrap(
                  spacing: AppEspacio.sm,
                  runSpacing: AppEspacio.sm,
                  children: [
                    for (final d in _opciones)
                      ChoiceChip(
                        label: Text(etiquetaConciliacion(d)),
                        selected: _destino == d,
                        onSelected: _bloqueado
                            ? null
                            : (_) => setState(() {
                                  _destino = d;
                                  _errorNota = false;
                                }),
                      ),
                  ],
                ),
                // F3B-46: la selección se DICE (check +
                // palabra), no solo se pinta el chip; y si
                // falta, el motivo vive junto al primario
                // deshabilitado de abajo.
                if (_destino != null) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          size: 16, color: AppColores.exito),
                      const SizedBox(width: 6),
                      Text(
                        'Elegido: ${etiquetaConciliacion(_destino!)}',
                        style: AppTexto.secundario.copyWith(
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ] else if (!_bloqueado) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    'Elige el nuevo estado para poder conciliar.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.textoSecundario(context)),
                  ),
                ],
                const SizedBox(height: AppEspacio.lg),
                CampoTexto(
                  controller: _notaCtrl,
                  // 20×20 T3 · S06-146: con el diálogo
                  // bloqueado (ya comprobada o marca en
                  // cola) la nota NO se edita: escribir en un
                  // campo cuyo guardado está bloqueado hacía
                  // creer que la nota se guardaría.
                  soloLectura: _bloqueado,
                  etiqueta: notaObligatoria
                      ? 'Nota (obligatoria)'
                      : 'Nota (opcional)',
                  hint: 'Qué pasó con esta transferencia',
                  maxLineas: 3,
                  onChanged: (_) {
                    if (_errorNota) setState(() => _errorNota = false);
                  },
                ),
                if (_errorNota) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    'Para marcar «Con problema» o «Rechazada» '
                    'hay que escribir la nota.',
                    // 1.29 (Oleada 2): rol de TEXTO de error
                    // de la Oleada 1 (contraste sobre el
                    // fondo del tema en claro y en oscuro).
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ],
                if (_errorGuardado != null) ...[
                  const SizedBox(height: AppEspacio.sm),
                  Text(
                    _errorGuardado!,
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                ],
              ],
            ),
          acciones: [
            TextButton(
              // 1.50 A5b-16: durante el guardado, Cancelar
              // tampoco cierra.
              onPressed:
                  _guardando ? null : () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              // (M2-A A10) deshabilitado durante el guardado:
              // el doble toque encolaba la marca dos veces (la
              // segunda rebotaba en el servidor y caía a
              // revisión). El servicio además la rechaza.
              // 1.39 (Argón M6-04): también bloqueado si el
              // pago ya está comprobado o ya tiene una marca
              // viva en cola.
              onPressed: (_guardando || _bloqueado || _destino == null)
                  ? null
                  : () async {
                      if (notaObligatoria &&
                          _notaCtrl.text.trim().isEmpty) {
                        setState(() => _errorNota = true);
                        return;
                      }
                      setState(() => _guardando = true);
                      try {
                        await ConciliacionService.instance.marcar(
                          pagoId: (widget.pago['id'] as num).toInt(),
                          estado: _destino!,
                          estadoEsperado: _actual,
                          nota: _notaCtrl.text,
                        );
                        if (mounted) Navigator.pop(context, true);
                      } catch (e) {
                        if (mounted) {
                          setState(() {
                            _guardando = false;
                            AppLog.error('conciliacion', 'guardar_fallo', d: '$e');
                            _errorGuardado = mensajeErrorAmable(e);
                          });
                        }
                      }
                    },
              // F2F-23 (113-25): el primario nombra la acción
              // del flujo («Conciliar»), no un «Guardar» genérico.
              child: const Text('Conciliar'),
            ),
          ],
        ),
    );
  }
}
