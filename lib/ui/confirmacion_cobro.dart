/// Pantalla de confirmación de operación a pantalla completa.
///
/// Bloque 4 (T5/T6, 1.23): UNA sola gramática de éxito para
/// cobrar y vender — marca animada (350 ms), ticket con el monto
/// destacado que cuenta hasta su valor ([MontoAnimado]), filas
/// de detalle, comprobante y acción extra opcionales, y la
/// misma salida («Entendido»). [ConfirmacionOperacionScreen] es
/// la pantalla compartida; [ConfirmacionCobroScreen] queda como
/// envoltorio fino del recibo de cobro para no romper a sus
/// llamadores (preview_cobro.dart).
///
/// Bloque 1 (Argón AMARILLO, 2026-10-24): el recibo del cobro es
/// el Paso B (DESPUÉS de guardar). Si viene [opUuid], muestra
/// «Deshacer» durante 15 segundos exactos. Deshacer solo
/// funciona si la op sigue en el teléfono (estado
/// pendiente/error): la borra porque nunca subió. Si ya subió,
/// se esconde y la corrección queda solo en el panel separado
/// del dueño. Al cerrar la pantalla, la ventana termina. El
/// Deshacer solo lo usa el cobro (único llamador con opUuid).
/// 1.31 (Yunque A, Pieza 3): con [ConfirmacionOperacionScreen.comprobantePie]
/// el ticket se firma al pie (la línea oficial y el 58191577
/// dentro del papel) y ese texto es el que acompaña a la imagen.
/// 1.38 (CAMPO-G18, reporte de Jc 2026-11-21): la foto del
/// ticket («Enviar comprobante») se RETIRA — pisaba a la
/// tarjeta: las dos eran la misma imagen del recibo con el
/// mismo texto y las dos salían por el selector genérico, sin
/// número. La imagen única que queda es la TARJETA póster
/// («Enviar tarjeta»); el envío principal es el texto por
/// wa.me AL NÚMERO DEL CLIENTE (lo compone el llamador).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../localdb.dart';
import '../tiempo.dart';
import '../negocio.dart'
    show
        fmtMonto,
        guardarFotoOpDeshecha,
        invalidarFotoOpDeshecha,
        restaurarUltimaOpDeshecha;
import 'componentes.dart';
import 'diseno.dart';
import 'tarjeta_imagen.dart';
import 'transversales.dart';
import 'tarjetas_wa.dart' show mostrarCompartirTarjetaWa;

/// SL-4 · G10-6: genera los bytes PNG de [imagen] (el ticket
/// a resolución 3.0), los pasa a [usar] y libera la imagen
/// SIEMPRE (finally): también si [usar] falla a mitad del
/// envío. Antes la imagen creada en cada envío nunca se
/// liberaba — fuga de memoria nativa por envío.
Future<T> conImagenTicket<T>(
    ui.Image imagen, Future<T> Function(Uint8List bytes) usar) async {
  try {
    final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
    if (datos == null) throw StateError('sin imagen');
    return await usar(datos.buffer.asUint8List());
  } finally {
    imagen.dispose();
  }
}

/// Acción extra opcional de la pantalla de confirmación (p. ej.
/// «Enviar por WhatsApp» con el comprobante de la venta). Se
/// muestra a ancho completo bajo el ticket y el comprobante.
class AccionExtraConfirmacion {
  final String texto;
  final IconData icono;
  final VoidCallback alPulsar;

  /// 20×20 T3 · S05-96: rótulo que sustituye a [texto]
  /// cuando la acción ya se ejecutó una vez (p. ej.
  /// «Agregar teléfono y enviar recibo» pasa a «Enviar
  /// recibo por WhatsApp» cuando el teléfono ya quedó
  /// guardado). Null = el rótulo no cambia.
  final String? textoTrasUso;

  const AccionExtraConfirmacion({
    required this.texto,
    required this.icono,
    required this.alPulsar,
    this.textoTrasUso,
  });
}

/// F3B-05 (1.48): el esqueleto ÚNICO del ticket del cobro,
/// compartido por sus tres fases — la revisión
/// (PreviewCobroScreen), la tarjeta de transferencia que
/// vive dentro de la revisión y el éxito
/// (ConfirmacionOperacionScreen): papel centrado con la
/// cabecera opcional, el importe HÉROE arriba, el corte
/// punteado, solo las filas que existen (el llamador ya
/// filtró las vacías), un slot extra (avisos / tarjeta de
/// transferencia) y el pie firmado opcional. Antes cada
/// fase armaba su propio papel y la jerarquía saltaba de
/// sitio entre revisar y confirmar.
/// La barra inferior fija de cada fase (Confirmar cobro /
/// salida) NO vive aquí: es la primitiva de barra fija de
/// F3B-02 (E-F3B-TRANS), que cada pantalla monta en su
/// Scaffold; este esqueleto es solo el papel.
/// ⚠️ PROPUESTA para el veredicto visual de Jc sobre
/// capturas reales del banco; no se cierra por compilar.
class TicketCobro extends StatelessWidget {
  /// Cabecera del papel (la grafito de la casa en el
  /// éxito; la fila del cliente en la revisión).
  final Widget? cabecera;

  /// El importe héroe, arriba del corte.
  final Widget heroe;

  /// Las filas de detalle, ya filtradas (sin vacías).
  final List<Widget> filas;

  /// Slot bajo las filas: avisos del cálculo o la tarjeta
  /// de datos para transferir.
  final Widget? extra;

  /// Pie del papel (la firma del recibo en el éxito).
  final Widget? pie;

  const TicketCobro({
    super.key,
    this.cabecera,
    required this.heroe,
    this.filas = const [],
    this.extra,
    this.pie,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        borderRadius: BorderRadius.circular(AppRadio.lg),
        border: Border.all(color: AppColores.bordeTarjeta(context)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cabecera != null) cabecera!,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: heroe,
          ),
          const SizedBox(height: AppEspacio.xs),
          const _CorteTicket(),
          if (filas.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < filas.length; i++) ...[
                    if (i > 0) const Divider(),
                    filas[i],
                  ],
                ],
              ),
            ),
          if (extra != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: extra!,
            ),
          if (pie != null) pie!,
        ],
      ),
    );
  }
}

/// Pantalla compartida de éxito de una operación (cobro, venta).
class ConfirmacionOperacionScreen extends StatefulWidget {
  /// Título de la confirmación («¡Cobro registrado!»,
  /// «¡Venta registrada!»).
  final String titulo;

  /// Monto destacado del ticket, ya formateado. Es el texto que
  /// se muestra si no viene [montoValor].
  final String monto;

  /// T6: valor numérico del monto. Si viene, el ticket lo pinta
  /// con [MontoAnimado] (cuenta hasta su valor) usando
  /// [montoFormato]; si es null, se muestra [monto] fijo, como
  /// hacían los llamadores históricos.
  final double? montoValor;
  final String Function(double)? montoFormato;

  /// Etiqueta de la fila del monto ('Monto' en el cobro,
  /// 'Total' en la venta).
  final String etiquetaMonto;

  /// Filas de detalle del ticket, bajo la línea de corte.
  final List<({String etiqueta, String valor})> detalles;

  /// Bloque opcional con el texto del comprobante (la venta lo
  /// trae; el cobro no). [comprobanteTitulo] por defecto es
  /// «Comprobante».
  final String? comprobanteTitulo;
  final String? comprobanteTexto;

  /// Acción extra opcional (WhatsApp en la venta).
  final AccionExtraConfirmacion? accionExtra;

  /// 1.31 (Yunque A, Pieza 3): pie de texto del recibo. Si
  /// viene, el ticket se firma al pie con la línea oficial
  /// (PieTarjetaImagen) y este texto es el pie por defecto
  /// de la tarjeta. 1.38 (CAMPO-G18): ya NO activa ningún
  /// botón — la foto del ticket se retiró por redundante
  /// con la tarjeta.
  final String? comprobantePie;

  /// Op local del cobro. null = confirmación sin deshacer.
  final String? opUuid;

  /// 1.36 (136-291…294): la TARJETA de WhatsApp de la
  /// operación (recibo/comprobante ya pintado por el
  /// llamador). Si viene, la pantalla ofrece «Enviar
  /// tarjeta»: el motor la captura a PNG y la comparte
  /// imagen+texto por la hoja del sistema (wa.me no
  /// adjunta). El texto es [tarjetaTexto] o, en su
  /// defecto, el pie del comprobante / el comprobante.
  final Widget? tarjetaWa;
  final String? tarjetaTexto;
  final String tarjetaNombreArchivo;

  const ConfirmacionOperacionScreen({
    super.key,
    required this.titulo,
    required this.monto,
    this.montoValor,
    this.montoFormato,
    this.etiquetaMonto = 'Monto',
    this.detalles = const [],
    this.comprobanteTitulo,
    this.comprobanteTexto,
    this.accionExtra,
    this.comprobantePie,
    this.opUuid,
    this.tarjetaWa,
    this.tarjetaTexto,
    this.tarjetaNombreArchivo = 'tarjeta_wa',
  });

  @override
  State<ConfirmacionOperacionScreen> createState() =>
      _ConfirmacionOperacionScreenState();
}

/// P-GES-14 (1.48, B09-P7): la máquina de estados del
/// deshacer de la confirmación de cobro, con palabra y
/// acción por estado — antes eran tres booleanos sueltos
/// y al vencer la ventana la zona quedaba en blanco
/// («nada»): el usuario no sabía si aún podía deshacer.
enum EstadoDeshacerConfirmacion {
  comprobando,
  puede,
  vencida,
  fueraDeCola,
  sinComprobar,
}

/// PURO: el estado del deshacer desde el estado leído de
/// la op y la ventana. [estadoOp] null = la op ya no está
/// en la cola (salió: fueraDeCola); 'desconocido' = la
/// lectura falló (sinComprobar); sin lectura aún =
/// comprobando.
EstadoDeshacerConfirmacion estadoDeshacerConfirmacion({
  required bool verificado,
  required String? estadoOp,
  required bool ventanaViva,
}) {
  if (!verificado) return EstadoDeshacerConfirmacion.comprobando;
  if (estadoOp == 'desconocido') {
    return EstadoDeshacerConfirmacion.sinComprobar;
  }
  if (estadoOp == 'pendiente' || estadoOp == 'error') {
    return ventanaViva
        ? EstadoDeshacerConfirmacion.puede
        : EstadoDeshacerConfirmacion.vencida;
  }
  return EstadoDeshacerConfirmacion.fueraDeCola;
}

/// 1.50 A5b-17: segundos que quedan de ventana de Deshacer,
/// derivados del `retener_hasta` REAL de la op (su
/// `proximo_reintento` al encolar: encolado + 15 s), no del
/// momento en que esta pantalla terminó de leer la BD —
/// antes la cuenta nacía tarde y regalaba ventana ya
/// vencida en el servidor de la cola. Sin sello legible se
/// usa la ventana nominal. Nunca negativo.
int segundosRestantesDeshacer(
  DateTime? retenerHasta,
  DateTime ahora, {
  int ventanaSegundos = 15,
}) {
  if (retenerHasta == null) return ventanaSegundos;
  final ms = retenerHasta.difference(ahora).inMilliseconds;
  if (ms <= 0) return 0;
  return (ms / 1000).ceil();
}

/// 1.50 A5b-17: la clave de la zona de Deshacer del
/// AnimatedSwitcher, con LA MISMA prioridad con la que el
/// hijo elige su rama (antes la clave juzgaba `_yaSubio`
/// antes que `_vencida` y el hijo al revés: la animación
/// podía cambiar a un estado distinto del pintado). Única
/// fuente visual: la máquina y esta clave mandan; los
/// booleanos solo alimentan esta derivación.
String claveZonaDeshacer({
  required bool montoDifiere,
  required bool deshecho,
  required bool puedeDeshacer,
  required bool vencida,
  required bool sinComprobar,
  required bool comprobando,
  required bool yaSubio,
  bool fueraDeCola = false,
}) {
  if (montoDifiere) return 'montodifiere';
  if (deshecho) return 'deshecho';
  if (puedeDeshacer) return 'deshacer';
  if (vencida) return 'vencida';
  if (sinComprobar) return 'sincomprobar';
  if (comprobando) return 'comprobando';
  if (yaSubio) return 'subio';
  // 20×20 T3 · S05-72: fuera de cola tiene su clave —
  // no comparte la de «subió».
  if (fueraDeCola) return 'fueradecola';
  return 'nada';
}

/// DIN2-5-09 (1.49): ¿el importe que el ticket enseña
/// difiere del que la op GUARDÓ? La confirmación recibía
/// el monto como texto y como double, ambos del llamador,
/// y ninguna salida (héroe, texto de deshacer, WhatsApp)
/// se derivaba del payload de la op: el comprobante del
/// cliente y el asiento podían contar importes distintos
/// sin detector. PURO: tolerancia de medio centavo (los
/// importes del negocio son CUP enteros).
bool montoConfirmacionDifiereDeOp(double? montoValor, double? montoOp) {
  if (montoValor == null || montoOp == null) return false;
  if (!montoValor.isFinite || !montoOp.isFinite) return true;
  return (montoValor - montoOp).abs() > 0.005;
}

/// 1.50 B3-18 (PURO): la afirmación positiva de guardado
/// local del recibo — el recibo decía el estado del
/// DESHACER pero nunca afirmaba que el cobro quedó
/// guardado en este teléfono. Según las banderas vivas:
/// ya subió → se dice; no se pudo comprobar → se dice;
/// en cola retenida → «se subirá solo».
/// 20×20 T3 · S05-72 + S05-73: dos estados más, honestos:
/// fueraDeCola (salió de la cola local SIN acuse del
/// servidor comprobado — no es «ya subido», DIN2-5-10) y
/// montoDifiere (con el importe discrepante no se
/// promete subida automática).
String textoGuardadoLocalConfirmacion({
  required bool yaSubio,
  required bool sinComprobar,
  bool fueraDeCola = false,
  bool montoDifiere = false,
}) =>
    montoDifiere
        ? 'Guardado en este teléfono; su subida no se '
            'afirma hasta revisar el importe.'
        : yaSubio
            ? 'Guardado en este teléfono y ya subido.'
            : fueraDeCola
                ? 'Guardado en este teléfono; ya no está '
                    'en la cola de este teléfono.'
                : sinComprobar
                    ? 'Guardado en este teléfono; su subida no se '
                        'pudo comprobar.'
                    : 'Guardado en este teléfono · se subirá solo.';

/// La palabra de cada estado (la que la pantalla enseña).
String palabraEstadoDeshacer(EstadoDeshacerConfirmacion e) => switch (e) {
      EstadoDeshacerConfirmacion.comprobando =>
        'Comprobando si aún se puede deshacer…',
      EstadoDeshacerConfirmacion.puede =>
        'Si deshaces, el cobro se borra del teléfono porque '
            'aún no subió.',
      EstadoDeshacerConfirmacion.vencida =>
        'La ventana para deshacer venció: el cobro sigue '
            'su curso y cualquier corrección es del dueño.',
      EstadoDeshacerConfirmacion.fueraDeCola =>
        // DIN2-5-10 (1.49): sin fila en la cola NO es un
        // acuse del servidor — la op pudo aplicarse y salir
        // de la cola, pero esta pantalla no lo comprobó
        // contra el servidor: se dice lo que se sabe.
        'El cobro ya no está en la cola de este teléfono: '
            'cualquier corrección posterior es solo del dueño.',
      EstadoDeshacerConfirmacion.sinComprobar =>
        'No se pudo comprobar si el cobro ya subió.',
    };

class _ConfirmacionOperacionScreenState
    extends State<ConfirmacionOperacionScreen> {
  static const _ventanaSegundos = 15;
  Timer? _timer;
  // 1.49 (A5b-06): la cuenta atrás vive en un ValueNotifier y
  // solo la etiqueta del botón y la barra la escuchan — antes
  // el Timer hacía setState en la RAÍZ cada segundo y el
  // ticket entero se reconstruía por segundo. El vencimiento
  // (una sola vez) sigue haciendo setState en la raíz, como
  // antes, y los mismos valores se pintan.
  final ValueNotifier<int> _segundosVN =
      ValueNotifier<int>(_ventanaSegundos);

  int get _segundos => _segundosVN.value;
  set _segundos(int v) => _segundosVN.value = v;
  bool _puedeDeshacer = false;
  bool _yaSubio = false;
  // 20×20 T3 · S05-72: la op ya no está en la cola local
  // al comprobar — hecho distinto de «ya subió» (sin
  // acuse del servidor, DIN2-5-10): tiene su bandera y
  // su palabra, no hereda la afirmación de subida.
  bool _fueraDeCola = false;
  // 1.37 (137-13, ADJ-09 K1-D1): la comprobación del estado
  // de la op FALLÓ — no se afirma subida ni se ofrece
  // deshacer: la pantalla lo dice tal cual.
  bool _sinComprobar = false;
  // P-GES-14: la ventana vencida tiene estado y palabra
  // propios (antes la zona quedaba en blanco).
  bool _vencida = false;
  // 1.44 (GES-10): vuelo único del Deshacer de esta
  // pantalla y marca de «ya deshecho» — sin ellas, un
  // doble toque corría dos pasadas: la primera borraba la
  // op y la segunda, al no encontrar la fila, anunciaba
  // «El cobro ya subió», que es falso (lo deshizo la
  // primera).
  bool _deshaciendo = false;
  bool _deshecho = false;
  // 20×20 T3 · S05-96: la acción extra ya se ejecutó —
  // su rótulo pasa a textoTrasUso si la acción lo trae.
  bool _extraUsada = false;

  /// DIN2-5-13 (1.49): la comprobación del estado de la op
  /// aún no resolvió — la zona del deshacer enseña su
  /// palabra («Comprobando…», que la máquina P-GES-14 ya
  /// tenía) en vez de caer en la clave `nada` (columna
  /// vacía bajo el check de éxito).
  bool get _comprobando =>
      widget.opUuid != null &&
      !_deshecho &&
      !_puedeDeshacer &&
      !_yaSubio &&
      !_fueraDeCola &&
      !_sinComprobar &&
      !_vencida &&
      !_montoDifiere;

  /// DIN2-5-09: el importe del ticket NO coincide con el
  /// guardado en la op — se dice en la pantalla y el
  /// Deshacer no se ofrece (deshacer a ciegas sobre un
  /// importe divergente esconde el descuadre).
  bool _montoDifiere = false;

  @override
  void initState() {
    super.initState();
    if (widget.opUuid != null) _verificarDeshacer();
  }

  Future<void> _verificarDeshacer() async {
    final estado = await _estadoOp();
    if (!mounted || _deshecho) return;
    // DIN2-5-09: el ticket se coteja contra el importe
    // GUARDADO en la op; si difieren, queda en bitácora,
    // se enseña en la pantalla y no se ofrece deshacer.
    final montoOp = await _montoOpGuardado();
    if (!mounted || _deshecho) return;
    if (montoConfirmacionDifiereDeOp(widget.montoValor, montoOp)) {
      AppLog.error('ui', 'confirmacion_monto_difiere_op',
          d: 'ticket=${widget.montoValor} op=$montoOp');
      setState(() => _montoDifiere = true);
      return;
    }
    // 1.50 A5b-17: la ventana se juzga contra el
    // retener_hasta real de la op, y el contador nace de él.
    final retenerHasta = await _retenerHastaOp();
    if (!mounted || _deshecho) return;
    final restantes = segundosRestantesDeshacer(
        retenerHasta, ahoraHabana(),
        ventanaSegundos: _ventanaSegundos);
    // P-GES-14: la resolución pasa por la máquina de
    // estados única.
    final maquina = estadoDeshacerConfirmacion(
        verificado: true, estadoOp: estado, ventanaViva: restantes > 0);
    if (maquina == EstadoDeshacerConfirmacion.sinComprobar) {
      // La lectura falló: ni «ya subió» ni deshacer.
      setState(() => _sinComprobar = true);
      return;
    }
    if (maquina == EstadoDeshacerConfirmacion.puede) {
      // 1.50 A5b-17: el contador nace del retener_hasta.
      _segundos = restantes;
      setState(() => _puedeDeshacer = true);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (_segundos <= 1) {
          _timer?.cancel();
          setState(() {
            _segundos = 0;
            _puedeDeshacer = false;
            // P-GES-14: vencer tiene palabra, no blanco.
            _vencida = true;
          });
        } else {
          // A5b-06: tick sin setState en la raíz — lo oyen
          // solo la etiqueta y la barra (ValueListenableBuilder).
          _segundos--;
        }
      });
    } else if (maquina == EstadoDeshacerConfirmacion.vencida) {
      setState(() => _vencida = true);
    } else {
      // 20×20 T3 · S05-72: fueraDeCola NO es «ya subió»
      // — la máquina lo distingue (DIN2-5-10) y la
      // pantalla también: su bandera, no la de subida.
      setState(() => _fueraDeCola = true);
    }
  }

  /// DIN2-5-09: el importe GUARDADO en el payload de la
  /// op (o null si no se puede leer): el detector contra
  /// el que se coteja el importe del ticket.
  Future<double?> _montoOpGuardado() async {
    final uuid = widget.opUuid;
    if (uuid == null) return null;
    try {
      final db = await LocalDb.instance.db;
      final rows = await db.query('ops_queue',
          columns: ['payload'],
          where: 'op_uuid = ?',
          whereArgs: [uuid],
          limit: 1);
      if (rows.isEmpty) return null;
      final raw = rows.first['payload'];
      final p = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      return (p['monto'] as num?)?.toDouble();
    } catch (_) {
      return null;
    }
  }

  /// 1.50 A5b-17: el `retener_hasta` de la op (guardado en
  /// `proximo_reintento` al encolar retenida). Null si la
  /// fila no está o el sello no se puede leer/parsear.
  Future<DateTime?> _retenerHastaOp() async {
    final uuid = widget.opUuid;
    if (uuid == null) return null;
    try {
      final db = await LocalDb.instance.db;
      final rows = await db.query('ops_queue',
          columns: ['proximo_reintento'],
          where: 'op_uuid = ?',
          whereArgs: [uuid],
          limit: 1);
      if (rows.isEmpty) return null;
      return DateTime.tryParse('${rows.first['proximo_reintento'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  Future<String?> _estadoOp() async {
    final uuid = widget.opUuid;
    if (uuid == null) return null;
    try {
      final db = await LocalDb.instance.db;
      final rows = await db.query('ops_queue',
          columns: ['estado'],
          where: 'op_uuid = ?',
          whereArgs: [uuid],
          limit: 1);
      if (rows.isEmpty) return null;
      return '${rows.first['estado']}';
    } catch (e) {
      // 1.37 (137-13): «sin fila» (la op ya salió de la cola:
      // subió) NO es lo mismo que «no se pudo leer». El
      // fallo devuelve el centinela 'desconocido' y queda en
      // bitácora; antes ambos eran null y el llamador
      // anunciaba «ya subió» sobre una lectura rota.
      AppLog.error('ui', 'confirmacion_estado_op_fallo', d: '$e');
      return 'desconocido';
    }
  }

  /// P-GES-25 (1.48): el objetivo NOMBRADO del deshacer —
  /// la operación, su importe y su cliente/producto, desde
  /// el propio ticket. La reversión se confirma y se
  /// anuncia con este nombre, no con un «Deshacer» a secas.
  String get _objetivoDeshacer {
    var detalle = '';
    for (final d in widget.detalles) {
      if (d.etiqueta == 'Cliente' ||
          d.etiqueta == 'Producto' ||
          d.etiqueta == 'Comprador') {
        detalle = d.valor;
        break;
      }
    }
    final esVenta = widget.titulo.toLowerCase().contains('venta');
    return '${esVenta ? 'esta venta' : 'este cobro'} de ${widget.monto}'
        '${detalle.isNotEmpty ? ' ($detalle)' : ''}';
  }

  /// P-GES-25 (1.48): recuperar la op deshecha desde su
  /// foto — vuelve a la cola tal cual y la pantalla sale
  /// con 'recuperado' (el llamador lo trata como guardado:
  /// el cobro/venta queda en pie otra vez).
  /// DIN2-5-13 (1.49): reintento de la comprobación del
  /// estado de la op — hasta esta pieza `_sinComprobar` se
  /// fijaba y la corrección quedaba imposible en el momento,
  /// con el cliente delante. Reintentar vuelve a leer la op
  /// y rearma la ventana si aún procede.
  Future<void> _reintentarComprobacion() async {
    if (!mounted) return;
    setState(() => _sinComprobar = false);
    await _verificarDeshacer();
  }

  // DIN2-5-07 (b) (1.49): vuelo único de «Recuperar» — la
  // capa de negocio ya es idempotente, pero el doble toque
  // producía un «No se pudo recuperar» falso tras recuperar
  // bien con el primer toque.
  bool _recuperando = false;

  Future<void> _recuperar() async {
    if (_recuperando) return;
    _recuperando = true;
    try {
      final r = await restaurarUltimaOpDeshecha();
      if (!mounted) return;
      if (r.ok) {
        Navigator.of(context).pop('recuperado');
      } else {
        mostrarSnack(context,
            'No se pudo recuperar ${r.objetivo.isEmpty ? 'la operación' : r.objetivo}.',
            significado: SignificadoChip.error);
      }
    } finally {
      _recuperando = false;
    }
  }

  Future<void> _deshacer() async {
    if (_deshaciendo || _deshecho) return;
    // DIN2-5-06 (1.49): el vuelo se PINTA (setState) para
    // que la barra fija deshabilite «Entendido» mientras
    // el borrado está en vuelo — antes se podía salir a
    // mitad y el llamador seguía como «guardado» con el
    // resultado aún sin decidir.
    setState(() => _deshaciendo = true);
    try {
      await _deshacerFlujo();
    } catch (e) {
      // 1.50 A5b-18: el flujo de deshacer (foto + borrado)
      // ya no falla en silencio: si algo lanza entre guardar
      // la foto y borrar la op, queda bitácora y aviso — sin
      // esto, una foto persistida con la op viva podía
      // «recuperarse» después y duplicar el cobro.
      AppLog.error('ui', 'confirmacion_deshacer_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo deshacer el cobro: inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) {
        setState(() => _deshaciendo = false);
      } else {
        _deshaciendo = false;
      }
    }
  }

  Future<void> _deshacerFlujo() async {
    final uuid = widget.opUuid;
    if (uuid == null) return;
    // DIN2-5-05 (1.49): la ventana se RE-JUZGA aquí dentro.
    // Hasta esta pieza el flujo solo revalidaba el estado
    // de la op: con una BD lenta el temporizador aún no
    // había arrancado (arranca tras la lectura asíncrona) y
    // se podía deshacer fuera de los 15 s con la ventana
    // «viva» solo en la UI. Vencida la ventana, no se borra:
    // la retención real de la op es la segunda barrera,
    // esta es la de la pantalla.
    if (_vencida || _segundos <= 0) {
      _timer?.cancel();
      if (!mounted) return;
      setState(() {
        _puedeDeshacer = false;
        _vencida = true;
      });
      mostrarSnack(
          context,
          'La ventana para deshacer venció: el cobro sigue '
          'su curso y cualquier corrección es del dueño.',
          significado: SignificadoChip.alerta);
      return;
    }
    final estado = await _estadoOp();
    if (!mounted) return;
    if (estado == 'desconocido') {
      // 1.37 (137-13): sin comprobación no se afirma nada:
      // ni se borra ni se anuncia subida.
      mostrarSnack(
          context,
          'No se pudo comprobar si el cobro ya subió: '
          'inténtalo de nuevo en un momento.',
          significado: SignificadoChip.alerta);
      return;
    }
    if (estado != 'pendiente' && estado != 'error') {
      // Ya subió (o se forzó la sincronización): no se puede borrar
      // del teléfono porque el servidor ya la tiene.
      _timer?.cancel();
      setState(() {
        _puedeDeshacer = false;
        _yaSubio = true;
      });
      mostrarSnack(
          context,
          'El cobro ya subió: la corrección queda solo '
          'en el panel del dueño.',
          significado: SignificadoChip.alerta);
      return;
    }
    // P-GES-25 (1.48): la FOTO de la op antes de borrarla —
    // la reversión es recuperable desde esta misma pantalla
    // (rama «deshecho» de abajo), no un borrado sin rastro.
    // DIN2-5-14 (1.49): el bool de la foto MANDA — si la
    // foto falló, deshacer sería un borrado SIN red de
    // recuperación (el reverso exacto de P-GES-25, invisible
    // hasta esta pieza): no se borra y se dice por qué.
    final fotoOk = await guardarFotoOpDeshecha(uuid, _objetivoDeshacer);
    if (!fotoOk) {
      if (!mounted) return;
      AppLog.error('ui', 'confirmacion_foto_deshacer_fallo',
          d: 'uuid=$uuid');
      mostrarSnack(
          context,
          'No se pudo guardar la copia de seguridad del '
          'cobro: no se deshace sin ella. Inténtalo de nuevo.',
          significado: SignificadoChip.error);
      return;
    }
    // SA-03: si el borrado no tocó la fila, un push forzado la
    // subió entre la comprobación y aquí: no se anuncia deshecho.
    // 1.50 (A2-27·B): cancelOp en vez de deleteOp — la
    // reversión nace atómica (embudo de efectos en la misma
    // transacción); la foto de arriba queda como RESPALDO de
    // recuperación, no como mecanismo de reversión.
    final canceladaBool = await LocalDb.instance.cancelOp(uuid);
    final borradas = canceladaBool ? 1 : 0;
    _timer?.cancel();
    if (borradas == 0) {
      // DIN2-5-14: la op SÍ subió — la foto recién guardada
      // se invalida: dejarla viva permitiría «recuperar»
      // una op que el servidor ya tiene (duplicado).
      await invalidarFotoOpDeshecha(uuid);
    }
    if (!mounted) return;
    if (borradas == 0) {
      setState(() {
        _puedeDeshacer = false;
        _yaSubio = true;
      });
      mostrarSnack(
          context,
          'El cobro ya subió: la corrección queda solo '
          'en el panel del dueño.',
          significado: SignificadoChip.alerta);
      return;
    }
    // P-GES-25 (1.48): la pantalla NO sale aún: enseña el
    // objetivo deshecho con su «Recuperar» — «Entendido»
    // cierra con 'deshecho', como siempre.
    setState(() {
      _deshecho = true;
      _puedeDeshacer = false;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _segundosVN.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2A-14, ALTA): las filas del ticket con valor
    // vacío o «—» no se pintan (028: filas vacías fuera).
    final detallesVisibles = widget.detalles
        .where((d) => d.valor.trim().isNotEmpty && d.valor.trim() != '—')
        .toList();
    return Scaffold(
      backgroundColor: AppColores.fondo(context),
      // 1.48 (F2A-14, ALTA): la salida principal
      // («Entendido») vive en una BARRA FIJA inferior —
      // nunca enterrada al final del scroll bajo las
      // acciones secundarias (028-01).
      // Integración R3 (reconciliación CLI↔TRANS): la barra
      // fija local pasa a la primitiva común BarraAccionFija
      // (F3B-02) — misma acción, mismo texto y mismo resultado
      // al salir; solo cambia la cáscara (superficie + borde
      // superior de la casa en vez del Padding suelto).
      bottomNavigationBar: BarraAccionFija(
        textoAccion: 'Entendido',
        // DIN2-5-06: con el Deshacer en vuelo, «Entendido»
        // espera: el resultado ('deshecho' o no) se decide
        // al terminar el borrado, no a mitad.
        onAccion: _deshaciendo
            ? null
            : () => Navigator.of(context)
                .pop(_deshecho ? 'deshecho' : null),
        cargando: _deshaciendo,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: AppEspacio.xl),
                // Check grande animado (M9/T6): entra escalando en
                // 350 ms; confirmación visual inmediata.
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.5, end: 1.0),
                  duration: AppMovimiento.larga,
                  curve: AppMovimiento.curvaPop,
                  builder: (context, escala, hijo) =>
                      Transform.scale(scale: escala, child: hijo),
                  // 1.35 (UX-05): la marca de hecho vive
                  // dentro del anillo naranja de marca; el
                  // check conserva su color de estado
                  // (norma de la casa: el estado no se
                  // tiñe de marca).
                  child: Container(
                    // DES-FL-06 (aprobada por Jc 2026-11-21):
                    // la celebración se recoge — círculo de
                    // 72 dp e icono de 44 — para que el ticket
                    // (el protagonista) suba; la animación de
                    // entrada se conserva.
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppColores.naranja.withValues(alpha: 0.08),
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColores.naranja, width: 3),
                    ),
                    child: const Icon(
                      Icons.check_circle_rounded,
                      size: 44,
                      color: AppColores.exito,
                    ),
                  ),
                ),
                const SizedBox(height: AppEspacio.xxl),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppEspacio.xxl),
                  child: Text(
                    widget.titulo,
                    textAlign: TextAlign.center,
                    style: AppTexto.displayPequeno
                        .copyWith(color: AppColores.texto(context)),
                  ),
                ),
                const SizedBox(height: AppEspacio.xl),
                // Datos de la operación, como ticket (M3): el
                // importe arriba y la línea de corte punteada lo
                // separa del detalle.
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppEspacio.xxl),
                  child: RepaintBoundary(
                    // El ticket se aísla en su propia capa: el
                    // monto animado repinta sin arrastrar al
                    // resto de la pantalla.
                    // F3B-05 (1.48): el papel es el
                    // esqueleto compartido TicketCobro —
                    // la misma anatomía que la revisión:
                    // cabecera grafito de la plantilla
                    // «tarjeta Iron Body» (1.35 UX-05/07:
                    // la foto del comprobante la hereda),
                    // importe héroe, corte y solo las filas
                    // existentes.
                    child: TicketCobro(
                      cabecera: const CabeceraTarjetaIron(),
                      heroe: _filaMonto(context),
                      filas: [
                        for (final d in detallesVisibles)
                          _fila(context, d.etiqueta, d.valor),
                      ],
                      // 1.32 (Fase 3): cuando el ticket es
                      // un comprobante compartible (hay
                      // pie de recibo), la FOTO firma al
                      // pie con la línea oficial y el
                      // 58191577 (plano §6 y pieza
                      // premium 7): el número viaja EN
                      // la imagen, no solo en el texto
                      // que la acompaña. Sin comprobante
                      // (confirmaciones internas) el
                      // ticket no se firma.
                      pie: widget.comprobantePie == null
                          ? null
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(height: AppEspacio.xs),
                                SizedBox(
                                  height: 1.2,
                                  width: double.infinity,
                                  child: CustomPaint(
                                    painter: _PunteadaPainter(
                                        AppColores.borde(context)),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      16, 8, 16, 12),
                                  child: PieTarjetaImagen(
                                    colorPrincipal:
                                        AppColores.texto(context),
                                    colorSuave: AppColores.textoSecundario(
                                        context),
                                    // 1.36 H-C1 (136-389): SIN
                                    // wordmark — la cabecera del
                                    // ticket ya lo pinta; salía
                                    // dos veces en el comprobante.
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
                if (widget.comprobanteTexto != null) ...[
                  const SizedBox(height: AppEspacio.xl),
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppEspacio.xxl),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: AppColores.superficie(context),
                        borderRadius: BorderRadius.circular(AppRadio.lg),
                        border:
                            Border.all(color: AppColores.bordeTarjeta(context)),
                      ),
                      padding: const EdgeInsets.all(AppEspacio.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.receipt_long_rounded,
                                  size: 18,
                                  color: AppColores.textoSecundario(context)),
                              const SizedBox(width: AppEspacio.sm),
                              Text(
                                widget.comprobanteTitulo ?? 'Comprobante',
                                style: AppTexto.secundario
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppEspacio.sm),
                          Text(widget.comprobanteTexto!,
                              style: AppTexto.cuerpo),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppEspacio.xxl),
                if (widget.accionExtra != null) ...[
                  Padding(
                    // 1.54 (H1): el margen de las acciones es el
                    // token del ticket y del título (xxl=32), no
                    // un 48 fijo que las dejaba más estrechas.
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppEspacio.xxl),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        icon: Icon(widget.accionExtra!.icono),
                        // S05-96: tras ejecutarla, la
                        // acción enseña su rótulo de «ya
                        // hecha» si lo trae.
                        label: Text(_extraUsada &&
                                widget.accionExtra!.textoTrasUso != null
                            ? widget.accionExtra!.textoTrasUso!
                            : widget.accionExtra!.texto),
                        onPressed: () {
                          widget.accionExtra!.alPulsar();
                          if (widget.accionExtra!.textoTrasUso !=
                                  null &&
                              !_extraUsada) {
                            setState(() => _extraUsada = true);
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: AppEspacio.lg),
                ],
                // 1.38 (CAMPO-G18): aquí vivía «Enviar
                // comprobante» (la foto del ticket): fuera
                // por redundante con la tarjeta — las dos
                // eran la imagen del recibo con el mismo
                // texto. La imagen única es la tarjeta.
                // 1.36 (136-291…294): la tarjeta de WhatsApp
                // de la operación, imagen+texto por la hoja
                // de compartir (el motor de tarjetas_wa);
                // wa.me no adjunta imágenes, por eso la
                // imagen sale por la hoja y el TEXTO es el
                // que va dirigido al número del cliente.
                if (widget.tarjetaWa != null) ...[
                  Padding(
                    // 1.54 (H1): mismo token xxl que el ticket.
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppEspacio.xxl),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.image_rounded),
                        label: const Text('Enviar tarjeta'),
                        onPressed: () => mostrarCompartirTarjetaWa(
                          context,
                          tarjeta: widget.tarjetaWa!,
                          texto: widget.tarjetaTexto ??
                              widget.comprobantePie ??
                              widget.comprobanteTexto ??
                              '',
                          nombreArchivo: widget.tarjetaNombreArchivo,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppEspacio.lg),
                ],
                // 1.48 (F2A-14): la salida «Entendido» ya no
                // vive al final del scroll: está en la barra
                // fija inferior del Scaffold (ver arriba).
                const SizedBox(height: AppEspacio.xl),
              ],
            ),
          ),
        ),
            ),
            // 1.50 B3-18: la afirmación de guardado local,
            // fija con la zona de Deshacer (solo en
            // confirmaciones con op: las que encolaron).
            if (widget.opUuid != null)
              Padding(
                padding: const EdgeInsets.only(
                    top: AppEspacio.sm,
                    left: AppEspacio.xxl,
                    right: AppEspacio.xxl),
                child: Text(
                  textoGuardadoLocalConfirmacion(
                      yaSubio: _yaSubio,
                      sinComprobar: _sinComprobar,
                      fueraDeCola: _fueraDeCola,
                      montoDifiere: _montoDifiere),
                  textAlign: TextAlign.center,
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.exito),
                ),
              ),
            // 1.50 B3-17: la zona de Deshacer, FIJA bajo el
            // scroll — la ventana de 15 s ya no puede vencer
            // fuera de pantalla bajo el ticket, las acciones
            // y el WhatsApp (ver _zonaDeshacer).
            _zonaDeshacer(context),
          ],
        ),
      ),
    );
  }

  /// 1.50 B3-17: la zona de Deshacer del recibo, fuera del
  /// scroll: es la única vía de deshacer un cobro erróneo
  /// y su cuenta atrás manda sobre su visibilidad — nace
  /// visible al abrir el recibo y sigue visible mientras
  /// la ventana viva, sin depender de cuánto se bajó.
  Widget _zonaDeshacer(BuildContext context) {
    return // 1.36 H-B2 (136-612): el bloque de deshacer
                // entra/sale animado en altura y fundido al
                // pasar de «puede deshacer» a «ya subió».
                AnimatedSize(
                  duration:
                      AppMovimiento.resuelta(context, AppMovimiento.media),
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration:
                        AppMovimiento.resuelta(context, AppMovimiento.media),
                    child: KeyedSubtree(
                      // 1.50 A5b-17: la clave sale de la
                      // ÚNICA derivación, con la prioridad
                      // del hijo (ver claveZonaDeshacer).
                      key: ValueKey(claveZonaDeshacer(
                        montoDifiere: _montoDifiere,
                        deshecho: _deshecho,
                        puedeDeshacer: _puedeDeshacer,
                        vencida: _vencida,
                        sinComprobar: _sinComprobar,
                        comprobando: _comprobando,
                        yaSubio: _yaSubio,
                        fueraDeCola: _fueraDeCola,
                      )),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                                    if (_montoDifiere) ...[
                            // DIN2-5-09: la divergencia de
                            // importe se DICE, no se esconde.
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                'El importe de este recibo no '
                                'coincide con el importe guardado '
                                'del cobro: no se ofrece deshacer '
                                'hasta revisarlo.',
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_deshecho) ...[
                            // P-GES-25 (1.48): la reversión hecha se
                            // NOMBRA y se puede RECUPERAR aquí mismo.
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                'Deshecho: $_objetivoDeshacer.',
                                textAlign: TextAlign.center,
                                style: AppTexto.secundario,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.sm),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 48),
                              child: SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.restore_rounded, size: 18),
                                  label: const Text('Recuperar'),
                                  onPressed: _recuperar,
                                ),
                              ),
                            ),
                            const SizedBox(height: AppEspacio.sm),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                'Recuperar lo devuelve a la cola tal cual '
                                'estaba: la operación queda en pie otra vez.',
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_puedeDeshacer) ...[
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 48),
                              child: SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon:
                                      const Icon(Icons.undo_rounded, size: 18),
                                  label: ValueListenableBuilder<int>(
                                    valueListenable: _segundosVN,
                                    builder: (_, seg, __) =>
                                        Text('Deshacer ($seg s)'),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColores.error),
                                  onPressed: _deshacer,
                                ),
                              ),
                            ),
                            // 1.28 (M4-C6): barra de tiempo de la
                            // ventana — el contador en texto solo se
                            // nota si se lee; la barra se VE vaciarse.
                            // Se anima suave hacia cada segundo (el
                            // Timer ya baja de 1 en 1).
                            const SizedBox(height: 10),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 48),
                              child: ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(AppRadio.sm),
                                child: ValueListenableBuilder<int>(
                                  valueListenable: _segundosVN,
                                  builder: (_, seg, __) =>
                                      TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                      end: (seg / 15).clamp(0.0, 1.0)),
                                  // 1.35 (UI-13): NO es un token a
                                  // propósito: la barra sigue a la
                                  // cuenta atrás real de 15 s.
                                  duration: const Duration(milliseconds: 950),
                                  builder: (_, v, __) =>
                                      LinearProgressIndicator(
                                    value: v,
                                    minHeight: 4,
                                    color: AppColores.error,
                                    backgroundColor: AppColores.borde(context),
                                  ),
                                ),
                                ),
                              ),
                            ),
                            const SizedBox(height: AppEspacio.sm),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                // P-GES-25 (1.48): la leyenda nombra el
                                // objetivo que se borraría.
                                'Si deshaces, se borra $_objetivoDeshacer '
                                'porque aún no subió. Podrás recuperarlo '
                                'aquí mismo.',
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_vencida) ...[
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                palabraEstadoDeshacer(
                                    EstadoDeshacerConfirmacion.vencida),
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_sinComprobar) ...[
                            // 1.37 (137-13): la tercera rama honesta —
                            // ni deshacer ni «ya subió»: no se sabe.
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                'No se pudo comprobar si el cobro ya subió.',
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.sm),
                            // DIN2-5-13 (1.49): con REINTENTO —
                            // la corrección ya no queda imposible
                            // en el momento por una lectura rota.
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 48),
                              child: SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                  label: const Text('Reintentar comprobación'),
                                  onPressed: _reintentarComprobacion,
                                ),
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_comprobando) ...[
                            // DIN2-5-13 (1.49): la palabra de la
                            // máquina de estados, pintada al fin.
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                palabraEstadoDeshacer(
                                    EstadoDeshacerConfirmacion.comprobando),
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_yaSubio) ...[
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                // 20×20 T2 · S05-75: la subida ya la
                                // afirma la línea fija de guardado
                                // (B3-18, sobre esta zona); aquí solo
                                // va el hecho nuevo — de quién es la
                                // corrección — sin repetirla.
                                'Cualquier corrección posterior es '
                                'solo del dueño.',
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ] else if (_fueraDeCola) ...[
                            // 20×20 T3 · S05-72: la palabra de
                            // la máquina para fuera de cola —
                            // lo que se sabe, sin afirmar
                            // acuse del servidor.
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 48),
                              child: Text(
                                palabraEstadoDeshacer(
                                    EstadoDeshacerConfirmacion.fueraDeCola),
                                textAlign: TextAlign.center,
                                style: AppTexto.metadato,
                              ),
                            ),
                            const SizedBox(height: AppEspacio.lg),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
  }

  Widget _fila(BuildContext context, String etiqueta, String valor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(etiqueta, style: AppTexto.secundario),
          const SizedBox(width: AppEspacio.lg),
          Flexible(
            child: Text(
              valor,
              style: AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w600),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  /// V21: el monto del recibo es el ancla visual (metrica).
  /// T6: con [ConfirmacionOperacionScreen.montoValor] cuenta
  /// hasta su valor con [MontoAnimado]; sin él, texto fijo.
  Widget _filaMonto(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(widget.etiquetaMonto, style: AppTexto.secundario),
          const SizedBox(width: AppEspacio.lg),
          Flexible(
            // 1.35 (UX-05): el monto es el protagonista
            // del recibo — sube de métrica a display.
            child: widget.montoValor != null
                ? MontoAnimado(
                    valor: widget.montoValor!,
                    // 1.36 H-B2 (136-612): el formato por
                    // defecto es fmtMonto (el de la casa), no
                    // la cadena ya formateada del llamador.
                    formato: widget.montoFormato ?? (v) => fmtMonto(v),
                    style: AppTexto.displayPequeno,
                  )
                : Text(
                    widget.monto,
                    style: AppTexto.displayPequeno.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()]),
                    textAlign: TextAlign.right,
                  ),
          ),
        ],
      ),
    );
  }
}

/// Recibo del cobro de mensualidad (Bloque 1): envoltorio fino
/// de [ConfirmacionOperacionScreen] con el título, las filas y
/// el Deshacer del cobro. La API histórica se conserva intacta
/// para preview_cobro.dart y demás llamadores.
class ConfirmacionCobroScreen extends StatelessWidget {
  final String nombreCliente;
  final String monto;
  final String nuevoVencimiento;

  /// Op local del cobro. null = recibo sin deshacer (llamadas viejas).
  final String? opUuid;

  /// T6 (opcional): valor numérico del monto para pintarlo con
  /// [MontoAnimado]. Los llamadores que no lo pasen conservan el
  /// texto fijo de [monto].
  final double? montoValor;
  final String Function(double)? montoFormato;

  /// 1.25 T66: el escalón que rigió el precio, como fila
  /// del ticket del recibo (el Preview lo lleva de chip).
  final String? escalonTexto;

  /// 1.25 T69: acción extra bajo el ticket (enviar el
  /// recibo por WhatsApp), la misma vía de la venta.
  final AccionExtraConfirmacion? accionExtra;

  /// 1.50 B3-16: método, período y fecha del cobro, como
  /// filas del recibo — el recibo solo traía Cliente,
  /// Nuevo vencimiento y Precio según, y el documento que
  /// se le enseña al cliente no decía ni cómo pagó ni por
  /// qué período. Los textos ya los calcula el preview
  /// (metodoTextoPreview/periodoTextoPreview); aquí solo
  /// se pintan si vienen.
  final String? metodoTexto;
  final String? periodoTexto;
  final String? fechaTexto;

  /// 1.31 (Yunque A, Pieza 3): pie del recibo (el texto del
  /// recibo): firma el ticket y acompaña a la tarjeta.
  /// 1.38 (CAMPO-G18): ya no activa el botón de la foto del
  /// ticket, retirado por redundante con la tarjeta.
  final String? comprobantePie;

  /// 1.36 (136-292): la tarjeta de recibo ya pintada.
  final Widget? tarjetaWa;
  final String? tarjetaTexto;

  const ConfirmacionCobroScreen({
    super.key,
    required this.nombreCliente,
    required this.monto,
    required this.nuevoVencimiento,
    this.opUuid,
    this.montoValor,
    this.montoFormato,
    this.escalonTexto,
    this.metodoTexto,
    this.periodoTexto,
    this.fechaTexto,
    this.accionExtra,
    this.comprobantePie,
    this.tarjetaWa,
    this.tarjetaTexto,
  });

  @override
  Widget build(BuildContext context) {
    return ConfirmacionOperacionScreen(
      titulo: '¡Cobro registrado!',
      monto: monto,
      montoValor: montoValor,
      montoFormato: montoFormato,
      detalles: [
        (etiqueta: 'Cliente', valor: nombreCliente),
        // 1.50 B3-16: método, período y fecha en el recibo.
        if (metodoTexto != null)
          (etiqueta: 'Método', valor: metodoTexto!),
        if (periodoTexto != null)
          (etiqueta: 'Período', valor: periodoTexto!),
        if (fechaTexto != null)
          (etiqueta: 'Fecha del pago', valor: fechaTexto!),
        (etiqueta: 'Nuevo vencimiento', valor: nuevoVencimiento),
        // 1.25 T66: el sello del precio también en el
        // recibo, como fila del ticket.
        if (escalonTexto != null)
          (etiqueta: 'Precio según', valor: escalonTexto!),
      ],
      opUuid: opUuid,
      accionExtra: accionExtra,
      comprobantePie: comprobantePie,
      tarjetaWa: tarjetaWa,
      tarjetaTexto: tarjetaTexto,
      tarjetaNombreArchivo: 'tarjeta_recibo',
    );
  }
}

/// 1.35 (UX-05): el corte del ticket — la línea
/// punteada con las dos muescas laterales del papel
/// rasgado: círculos del color del fondo de la
/// pantalla que «muerden» los bordes del ticket (el
/// ticket no se recorta: las muescas se pintan encima
/// de sus esquinas del corte).
class _CorteTicket extends StatelessWidget {
  const _CorteTicket();

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B2 (136-612): la muesca SIN borde — un círculo
    // del color del fondo se lee como el mordisco del papel
    // rasgado; con borde parecía una pegatina sobre el ticket.
    Widget muesca() => Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: AppColores.fondo(context),
            shape: BoxShape.circle,
          ),
        );
    return SizedBox(
      height: 14,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          SizedBox(
            height: 1.2,
            width: double.infinity,
            child: CustomPaint(
              painter: _PunteadaPainter(AppColores.borde(context)),
            ),
          ),
          Positioned(left: -7, child: muesca()),
          Positioned(right: -7, child: muesca()),
        ],
      ),
    );
  }
}

/// M3: línea punteada de corte del ticket del comprobante.
class _PunteadaPainter extends CustomPainter {
  final Color color;
  const _PunteadaPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    const dash = 6.0;
    const gap = 4.0;
    var x = 0.0;
    while (x < size.width) {
      final fin = (x + dash).clamp(0.0, size.width);
      canvas.drawLine(Offset(x, 0), Offset(fin, 0), paint);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_PunteadaPainter oldDelegate) =>
      oldDelegate.color != color;
}
