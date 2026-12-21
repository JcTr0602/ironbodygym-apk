/// Bloque 1 (Argón AMARILLO, 2026-10-24): flujo de cobro seguro.
///
/// Regla principal: NINGÚN cobro se registra sin un preview previo, y
/// ningún acceso rápido (ficha, pagos del día, listas, fila de Buscar)
/// se salta ese preview. Por eso los tres puntos de cobro de
/// mensualidad pasan por [cobrarConPreviewYRecibo]:
///
///   Paso A (Preview, ANTES de guardar): cliente, monto, método y nuevo
///   vencimiento, con botón explícito «Confirmar cobro».
///   Paso B (Recibo, DESPUÉS de guardar): check grande + «Deshacer»
///   durante 15 segundos exactos (ver [ConfirmacionCobroScreen]).
///
/// La op nace retenida 15 s en cola local ([LocalDb.queueOp] con
/// `retenerHastaIso`): si se cierra la app, el cobro no se pierde;
/// si pasa la ventana, el push la toma normal. Si el usuario deshace,
/// la op se borra porque nunca salió del teléfono.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../comprobantes.dart';
import '../localdb.dart';
import '../sync.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../precio_cobro.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'aviso_duplicado.dart';
import 'permisos_ui.dart';
import 'confirmacion_cobro.dart';
import 'tarjetas_wa.dart';
import 'transferencia.dart';
import 'dialogo_telefono.dart';
import 'diseno.dart';
import 'primitivas.dart';

/// Paso A: preview obligatorio antes de guardar el cobro.
/// Devuelve true solo si el usuario tocó «Confirmar cobro».
/// 1.15 (Cobro 2): Stateful con guard local: tras el primer toque
/// el botón queda deshabilitado, así un doble tap no puede hacer
/// dos pop(true) y cerrar también la ruta anterior.
class PreviewCobroScreen extends StatefulWidget {
  final String nombreCliente;
  final String montoTexto;
  final String metodoTexto;
  final String periodoTexto;
  final String nuevoVencimientoTexto;
  // 1.25 T21: la confirmación ya no es a ciegas — fecha del
  // pago (puede ser retroactiva), base aplicada cuando
  // siguió viniendo, comprobante adjunto, el escalón que
  // decidió el precio y sus avisos.
  final String fechaTexto;
  final String? baseTexto;
  final bool conComprobante;

  /// 1.50 B3-13: la ruta LOCAL de la foto del comprobante
  /// (la misma que el flujo convertirá en comprobante_uuid
  /// al confirmar): la revisión la enseña en miniatura de
  /// 56 dp — hasta aquí el flujo solo pasaba el bool
  /// [conComprobante] y la foto que se está aprobando no
  /// se podía ver en la pantalla que la aprueba.
  final String? comprobanteRuta;
  final String? escalonTexto;
  final List<String> avisos;

  /// 1.25 T65/T66: valor numérico para el monto animado
  /// del ticket y el sello corto del escalón.
  final double? montoValor;
  final String? selloTexto;

  /// 1.30 (Oleada 10, FICHA-03): el preview del REPETIR
  /// directo ofrece «Cambiar»: vuelve al Paso 1 del
  /// diálogo de pago sin perder el cobro en curso de
  /// decisión (nada se ha encolado todavía). Solo el
  /// repetir de la ficha lo activa; los demás flujos
  /// conservan Confirmar/Cancelar de siempre.
  final bool permiteCambiar;

  /// Auditoría de iconos/avatares 1.36: referencias de la
  /// foto del cliente (espejo `clientes`), si el flujo las
  /// resolvió. Con alguna presente, la cabecera del ticket
  /// pinta la miniatura (AvatarClienteConFoto) en vez de
  /// quedarse siempre en las iniciales.
  final String? fotoStorage;
  final String? fotoLocal;

  /// F3B-05 (1.48): los datos para transferir del gym
  /// (claves bandec/bpa/movil/titular) y el teléfono wa.me
  /// del cliente. Con método Transferencia, el ticket de
  /// la revisión lleva dentro la tarjeta de datos para
  /// transferir. Viajan al flujo como claves de exhibición
  /// del payload ('_datos_transferencia' / '_telefono_wa')
  /// y NUNCA en la op (se retiran al armarla, como
  /// '_escalon').
  final Map<String, String>? datosTransferencia;
  final String? telefonoClienteWa;

  const PreviewCobroScreen({
    super.key,
    required this.nombreCliente,
    required this.montoTexto,
    required this.metodoTexto,
    required this.periodoTexto,
    required this.nuevoVencimientoTexto,
    required this.fechaTexto,
    this.baseTexto,
    this.conComprobante = false,
    this.comprobanteRuta,
    this.escalonTexto,
    this.avisos = const [],
    this.montoValor,
    this.selloTexto,
    this.permiteCambiar = false,
    this.fotoStorage,
    this.fotoLocal,
    this.datosTransferencia,
    this.telefonoClienteWa,
  });

  @override
  State<PreviewCobroScreen> createState() => _PreviewCobroScreenState();
}

class _PreviewCobroScreenState extends State<PreviewCobroScreen> {
  var _confirmado = false;

  // 1.50 A5b-23: guarda ÚNICA de cierre — Confirmar ya la
  // tenía (_confirmado); Cambiar y Cancelar hacían pop sin
  // marca y un doble toque podía cerrar también la ruta
  // llamadora en mitad del flujo de cobro.
  var _cerrando = false;

  void _cerrar(String resultado) {
    if (_cerrando) return;
    _cerrando = true;
    Navigator.of(context).pop(resultado);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Revisar cobro'),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                // F3B-05 (1.48): la revisión pinta el
                // MISMO esqueleto de ticket que el éxito
                // (TicketCobro): importe héroe ARRIBA,
                // corte, y debajo solo las filas que
                // existen — el ojo no salta de sitio entre
                // revisar y confirmar.
                child: TicketCobro(
                  cabecera: Padding(
                    padding:
                        const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Row(
                      children: [
                        if (widget.fotoStorage != null ||
                            widget.fotoLocal != null)
                          AvatarClienteConFoto(
                              nombre: widget.nombreCliente,
                              fotoStorage: widget.fotoStorage,
                              fotoLocal: widget.fotoLocal,
                              tamano: TamanoAvatar.m)
                        else
                          AvatarCliente(
                              nombre: widget.nombreCliente,
                              tamano: TamanoAvatar.m),
                        const SizedBox(width: AppEspacio.md),
                        Expanded(
                          child: Text(widget.nombreCliente,
                              style: AppTexto.cuerpo.copyWith(
                                  fontWeight: FontWeight.w700)),
                        ),
                        if (widget.selloTexto != null)
                          // 1.48 (F2A-18): el sello del precio
                          // es un dato NEUTRO — no usa el
                          // color de alerta (032).
                          ChipEstado.libre(
                            texto: widget.selloTexto!,
                            color: AppColores.info,
                          ),
                      ],
                    ),
                  ),
                  heroe: _heroeMonto(context),
                  filas: [
                    _fila(context, 'Fecha del pago',
                        widget.fechaTexto),
                    _filaMetodo(context),
                    // 1.48 (F2A-18): en la REVISIÓN el
                    // comprobante aún no está en cola —
                    // no se certifica «Adjunto ✓» antes
                    // de tiempo; la fila dice lo que
                    // pasará al confirmar (032).
                    if (widget.conComprobante &&
                        widget.comprobanteRuta != null)
                      _filaComprobante(context)
                    else if (widget.conComprobante)
                      _fila(context, 'Comprobante',
                          'Se adjunta al confirmar'),
                    _fila(context, 'Período', widget.periodoTexto),
                    if (widget.baseTexto != null)
                      _fila(context, 'Base del período',
                          widget.baseTexto!),
                    _fila(context, 'Nuevo vencimiento',
                        widget.nuevoVencimientoTexto),
                  ],
                  extra: _extraTicket(context),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                children: [
                  // 1.50 B3-14: fila-resumen FIJA junto a los
                  // botones — el ticket se desplaza, pero lo
                  // que se va a confirmar (importe · método ·
                  // período) se lee sin subir a buscarlo.
                  Text(
                    '${widget.montoTexto} · ${widget.metodoTexto} · '
                    '${widget.periodoTexto}',
                    style: AppTexto.cifraFila,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  // SL-4 · G10-13: la nota que competía con el
                  // total sale de la vista previa (la sync la
                  // dice la cabecera de la app, una sola vez).
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: BotonPrimario(
                      texto: 'Confirmar cobro',
                      cargando: _confirmado,
                      onPressed: _confirmado
                          ? null
                          : () {
                              setState(() => _confirmado = true);
                              _cerrar('confirmar');
                            },
                    ),
                  ),
                  // 1.30 (Oleada 10, FICHA-03): el repetir
                  // llegó aquí SIN Paso 1; «Cambiar» es su
                  // puerta de vuelta al diálogo completo.
                  if (widget.permiteCambiar) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => _cerrar('cambiar'),
                        child: const Text('Cambiar período o método'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  // SL-4 · G10-13: «Cancelar» es la acción
                  // secundaria (texto, sin borde ni ancho que
                  // compita): la única acción que pesa aquí
                  // es «Confirmar cobro».
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () => _cerrar('cancelar'),
                      child: const Text('Cancelar'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 1.50 B3-13: la fila del comprobante en la revisión,
  /// con la foto en miniatura de 56 dp (la del Paso 1 es
  /// de 40: en la pantalla que APRUEBA el cobro la foto
  /// se tiene que poder mirar). Si el archivo no se puede
  /// leer, la fila cae al texto de siempre.
  Widget _filaComprobante(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      child: Row(
        children: [
          Text('Comprobante', style: AppTexto.secundario),
          const Spacer(),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(
              File(widget.comprobanteRuta!),
              width: 56,
              height: 56,
              fit: BoxFit.cover,
              cacheWidth: (112 *
                      MediaQuery.devicePixelRatioOf(context))
                  .round(),
              errorBuilder: (context, error, stackTrace) =>
                  const Icon(Icons.image_rounded, size: 56),
            ),
          ),
          const SizedBox(width: AppEspacio.sm),
          Flexible(
            child: Text('Se adjunta al confirmar',
                textAlign: TextAlign.end,
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600)),
          ),
        ],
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
          const SizedBox(width: 16),
          Flexible(
            child: Text(valor,
                textAlign: TextAlign.end,
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  /// F3B-05 (1.48): el monto es el HÉROE del ticket — va
  /// arriba del corte, centrado, como en el recibo del
  /// éxito (antes era una fila más en el medio: el ojo
  /// saltaba de sitio entre revisar y confirmar). V21 se
  /// conserva: el dinero se encuentra antes que ningún
  /// otro dato.
  Widget _heroeMonto(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Monto', style: AppTexto.secundario),
        const SizedBox(height: 2),
        widget.montoValor != null
            ? MontoAnimado(
                valor: widget.montoValor!,
                // 1.36 H-C2 (136-613): el formato usa el
                // valor ANIMADO (antes devolvía el texto
                // final fijo y el contador no contaba).
                formato: (v) => '${fmtMonto(v)} CUP',
                style: AppTexto.displayPequeno,
              )
            : Text(widget.montoTexto,
                textAlign: TextAlign.center,
                style: AppTexto.displayPequeno.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()])),
      ],
    );
  }

  /// F3B-05 (1.48): el slot extra del ticket de la
  /// revisión — los avisos del cálculo (1.25 T66) y, si el
  /// método es transferencia y el gym tiene datos
  /// configurados, la tarjeta de datos para transferir
  /// DENTRO del ticket: móvil de confirmación grande y
  /// «Copiar [tarjeta]» / «Enviar» nombrando acción y
  /// destino (la tarjeta de la casa, TarjetaDatosTransferir).
  /// Sin avisos ni tarjeta, el slot no nace.
  Widget? _extraTicket(BuildContext context) {
    final datos = widget.datosTransferencia;
    final conTarjeta = widget.metodoTexto == 'Transferencia' &&
        datos != null &&
        hayDatosTransferencia(
            datos['bandec'] ?? '', datos['bpa'] ?? '');
    if (widget.avisos.isEmpty && !conTarjeta) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.avisos.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              color: AppColores.alerta.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final aviso in widget.avisos)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_rounded,
                            size: 18, color: AppColores.alerta),
                        const SizedBox(width: 8),
                        Expanded(
                          // 1.48 (F2A-18): los avisos que
                          // mueven el precio no se degradan
                          // a texto secundario sobre el
                          // tinte (032).
                          child: Text(aviso, style: AppTexto.cuerpo),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (conTarjeta) ...[
          if (widget.avisos.isNotEmpty)
            const SizedBox(height: AppEspacio.md),
          TarjetaDatosTransferir(
            bandec: datos['bandec'] ?? '',
            bpa: datos['bpa'] ?? '',
            movil: datos['movil'] ?? '',
            titular: datos['titular'] ?? '',
            telefonoClienteWa: widget.telefonoClienteWa ?? '',
            montoTxt: widget.montoValor != null
                ? fmtMonto(widget.montoValor!)
                : '',
            // 1.50 A5b-25: el concepto real (el período que
            // la propia confirmación ya enseña en su fila).
            concepto: widget.periodoTexto.toLowerCase(),
          ),
        ],
      ],
    );
  }

  /// V22: el método se reconoce por icono y color semántico,
  /// igual que en el historial de la ficha (efectivo = pagos en
  /// verde; transferencia = teléfono en azul).
  Widget _filaMetodo(BuildContext context) {
    final esTransf = widget.metodoTexto == 'Transferencia';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('Método', style: AppTexto.secundario),
          const SizedBox(width: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                  esTransf
                      ? Icons.smartphone_rounded
                      : Icons.payments_rounded,
                  size: 18,
                  color: esTransf ? AppColores.info : AppColores.exito),
              const SizedBox(width: 6),
              Text(widget.metodoTexto,
                  style: AppTexto.cuerpo
                      .copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Bloque 1: una Cuenta a la Casa NO paga mensualidad. Si el cliente
/// es Casa, muestra el bloqueo y devuelve true: el llamador debe
/// retornar sin cobrar. Si no es Casa, devuelve false sin mostrar nada.
Future<bool> mostrarBloqueoCasa(
    BuildContext context, Map<String, dynamic> cliente) async {
  if (!esCuentaCasa(cliente)) return false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Cuenta a la Casa'),
      content: const Text(
          'Esta cuenta no necesita pagar: tiene acceso '
          'permanente sin vencimiento. Cobrarle un mes no cambia '
          'nada, por eso el cobro de mensualidad está bloqueado.\n\n'
          'Si hay que cobrarle, primero quita la Cuenta a la Casa '
          'desde el panel del dueño.'),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Entendido'),
        ),
      ],
    ),
  );
  return true;
}

int _diasPayload(dynamic v) =>
    v is num ? v.toInt() : int.tryParse('$v') ?? 0;

/// Texto del período para el preview (pública y probada).
/// 1.15 (M7): mensual con 'N meses' cuando meses > 1;
/// personalizado con 'N días' usando `dias`, también para
/// ofertas (que viajan como personalizado o `tipo:<id>`).
/// 1.25 T21: rótulo del escalón que decidió el precio,
/// para el Preview («Precio según»). El estándar no se
/// anuncia (es lo normal); la Casa tampoco llega aquí
/// (su cobro está bloqueado antes del Preview).
/// 1.25 T66: el sello CORTO del escalón para el chip
/// del ticket (junto al cliente, en Preview y Recibo).
/// El texto largo sigue en [escalonTextoPreview].
/// 1.39 (G-A-19): ¿el monto es exactamente la mitad del
/// estándar? Solo entonces un sello puede decir «50 %».
bool esMitadExactaDelEstandar(double? monto, double? estandar) =>
    monto != null &&
    estandar != null &&
    estandar > 0 &&
    (monto * 2 - estandar).abs() < 0.01;

/// 1.39 (G-A-19): el sello de un tipo personalizado sale
/// del tipo REAL: su nombre si viaja ([nombreTipo]); si
/// no, «50 %» solo con la mitad exacta del estándar y,
/// en cualquier otro caso, el genérico sin porcentaje.
/// Antes TODO tipo personalizado nacía 'oferta' y se
/// traducía al literal «OFERTA 50 %» aunque costara
/// 1 200 o 1 500 CUP.

/// 1.49 (A5b-10): el sello y el texto largo de la oferta
/// compartían la extracción del nombre del tipo y el chequeo
/// de la mitad exacta del estándar; una sola derivación pura
/// (nombre recortado + si es la mitad exacta) para ambos.
(String, bool) _datosOfertaPreview(
    String? nombreTipo, double? monto, double? montoEstandar) {
  final nombre = (nombreTipo ?? '').trim();
  return (
    nombre,
    nombre.isEmpty && esMitadExactaDelEstandar(monto, montoEstandar),
  );
}

String? selloPrecioPreview(String? escalon,
    {String? nombreTipo, double? monto, double? montoEstandar}) {
  switch (escalon) {
    case 'especial':
      return 'ESPECIAL';
    case 'menores':
      return 'MENORES';
    case 'oferta':
      final (nombre, esMitad) =
          _datosOfertaPreview(nombreTipo, monto, montoEstandar);
      if (nombre.isNotEmpty) return nombre.toUpperCase();
      return esMitad ? 'OFERTA 50 %' : 'OFERTA';
    default:
      return null;
  }
}

String? escalonTextoPreview(String? escalon,
    {String? nombreTipo, double? monto, double? montoEstandar}) {
  switch (escalon) {
    case 'especial':
      return 'Tarifa especial del cliente';
    case 'menores':
      return 'Tarifa de menores';
    case 'oferta':
      final (nombre, esMitad) =
          _datosOfertaPreview(nombreTipo, monto, montoEstandar);
      if (nombre.isNotEmpty) return nombre;
      return esMitad ? 'Oferta 50 %' : 'Oferta';
    default:
      return null;
  }
}


/// 1.49 (A5b-07): la etiqueta del método que ve el cliente
/// ('Transferencia'/'Efectivo') se derivaba con el mismo
/// literal en seis sitios de este archivo (preview, recibo y
/// tarjeta de WhatsApp): una divergencia entre copias enviaría
/// un método distinto según la pantalla. Una sola derivación,
/// con el mismo operando de siempre (payload['metodo']).
/// 20×20 T3 · S05-89 + M07-04: el método se nombra por su
/// nombre REAL (cortesía y promo incluidos); lo
/// desconocido es «Otros», nunca «Efectivo» por descarte.
String metodoTextoPreview(Map<String, dynamic> payload) =>
    switch ('${payload['metodo'] ?? ''}') {
      'transferencia' => 'Transferencia',
      'efectivo' => 'Efectivo',
      'cortesia' => 'Cortesía (regalo)',
      'promo' => 'Promoción',
      _ => 'Otros',
    };

String periodoTextoPreview(Map<String, dynamic> payload) {
  final periodo = '${payload['periodo'] ?? ''}';
  switch (periodo) {
    case 'mensual':
      final meses = (payload['meses'] as num?)?.toInt() ?? 1;
      if (meses > 1) return '$meses meses';
      return '${payload['tipo_id'] ?? ''}' == 'menores'
          ? 'Menores'
          : 'Mensual';
    case 'semanal':
      return 'Semanal';
    case 'quincenal':
      return 'Quincenal';
    case 'personalizado':
      final dias = _diasPayload(payload['dias']);
      return dias > 0 ? 'Personalizado ($dias días)' : 'Personalizado';
    default:
      if (periodo.startsWith('tipo:')) {
        // 20×20 T3 · S05-94: el tipo se nombra por su
        // nombre real (_tipo_nombre, que el payload ya
        // trae) — antes todo tipo caía a «Personalizado»
        // y el nombre se perdía.
        final nombreTipo =
            (payload['_tipo_nombre'] as String?)?.trim() ?? '';
        final dias = _diasPayload(payload['dias']);
        if (nombreTipo.isNotEmpty) {
          return dias > 0 ? '$nombreTipo ($dias días)' : nombreTipo;
        }
        return dias > 0 ? 'Personalizado ($dias días)' : 'Personalizado';
      }
      return periodo;
  }
}

/// 1.24 Bloque 2 (patrón Missail): ¿un pago en cola parece el
/// duplicado de otro? Ya NO se exige el mismo monto: el
/// duplicado real entró como oferta de 1000 + mensual de 1500
/// el mismo día (montos y períodos distintos, misma cobertura).
/// Lo que delata la repetición es el cliente y la FECHA del
/// pago. Si alguna de las dos ops no trae fecha, basta el
/// cliente (la ventana de opRecienteParecida ya es corta:
/// 10 min). Función pura para poder probarla sin widgets.
bool pagoPareceDuplicado(
    Map<String, dynamic> enCola, Map<String, dynamic> nuevo) {
  final idCola = (enCola['cliente_id'] as num?)?.toInt();
  final idNuevo = (nuevo['cliente_id'] as num?)?.toInt();
  if (idCola == null || idCola != idNuevo) return false;
  String diaDe(String f) => f.length >= 10 ? f.substring(0, 10) : f;
  final fNueva = '${nuevo['fecha'] ?? ''}';
  final fOtra = '${enCola['fecha'] ?? ''}';
  if (fNueva.isEmpty || fOtra.isEmpty) return true;
  return diaDe(fNueva) == diaDe(fOtra);
}

/// 1.25 T69: el texto del recibo que se ofrece enviar
/// por WhatsApp desde el Recibo. Cierra con la línea
/// automática fija de los mensajes que compone la app
/// (decisión de Jc, 2026-11-01).
String textoReciboCobroWa({
  required String nombreCliente,
  required String montoTxt,
  required String metodoTxt,
  required String periodoTxt,
  required String vencimientoTxt,
}) {
  final primerNombre = nombreCliente.trim().split(' ').first;
  // 1.28 (M5-A10/R3M5-H08): el cierre usa la constante
  // compartida lineaMensajeAutomatico (trae su propio
  // salto doble inicial): el literal duplicado podía
  // divergir de la línea oficial sin que nadie lo notara.
  // 20×20 T3 · S05-92 + S05-94: sin vencimiento, la línea
  // no sale (antes «vence el .» con el literal vacío); y
  // no dice «mensualidad» de todo período: nombra el
  // período real del pago.
  final lineaVencimiento = vencimientoTxt.trim().isEmpty
      ? ''
      : '✅ Tu ${periodoTxt.isEmpty ? 'pago' : periodoTxt} vence el $vencimientoTxt.\n';
  return '🧾 *Recibo de pago — Iron Body Gym*\n'
      'Hola, $primerNombre. Confirmamos tu pago:\n'
      '💰 Monto: $montoTxt\n'
      '💳 Método: $metodoTxt\n'
      '📅 Período: $periodoTxt\n'
      '$lineaVencimiento'
      '¡Gracias por entrenar con nosotros! 💪'
      '$lineaMensajeAutomatico';
}

/// Resultado del flujo de cobro. 1.24 Bloque 1 (botón roto de
/// cobro): el bool anterior mezclaba «cancelado» con «guardado»
/// en el mismo false y el llamador de la pantalla de pagos
/// anunciaba «Pago guardado» también al cancelar en el preview.
/// 1.30 (Oleada 10, FICHA-03): «cambiar» — el preview del
/// repetir directo devolvió la palabra al Paso 1 del diálogo
/// (no se guardó nada); solo lo produce el flujo con
/// `permiteCambiar` y solo la ficha lo consume.
enum ResultadoCobro { cancelado, guardado, deshecho, cambiar, enCurso }

/// Flujo completo de cobro de mensualidad para un [payload] ya
/// dialogado (de [pagoDialogo], en `dialogo_pago.dart`).
///
/// [ResultadoCobro.cancelado]: se canceló en el preview o se
/// declinó el aviso de posible duplicado — no se guardó nada.
/// [ResultadoCobro.guardado]: el cobro quedó encolado/guardado
/// (también si la pantalla se cerró tras encolar: la op existe).
/// [ResultadoCobro.deshecho]: se confirmó y se deshizo dentro de
/// la ventana de 15 s.
/// 1.24 Bloque 4: candado anti-doble-toque SÍNCRONO del flujo
/// de cobro. Un doble toque rápido en cualquier entrada (pago,
/// listas, ficha, buscar) lanzaba dos flujos en paralelo antes
/// de que el primero encolara. La bandera se pone ANTES del
/// primer await (en el envoltorio, sin hueco) y se limpia en
/// finally: un segundo flujo concurrente se descarta como
/// cancelado sin tocar la cola.
bool _cobroEnCurso = false;

/// 1.30 (Oleada 10, FICHA-06): la acción extra del recibo
/// según el teléfono del cliente. Con teléfono válido, la
/// de siempre: enviar el recibo por WhatsApp. Sin
/// teléfono pero con cliente identificado, el recibo
/// ofrece AGREGAR el teléfono ahí mismo (el 44 % de la
/// cartera no tiene: el cobro es el único momento con el
/// cliente delante) y enviar el recibo con el número
/// recién guardado. Sin cliente, ninguna. Pura.
String modoAccionExtraReciboCobro({
  required String? telefonoWa,
  required int? clienteId,
}) {
  if (telefonoWa != null && telefonoWa.isNotEmpty) {
    return 'whatsapp';
  }
  if (clienteId != null && clienteId > 0) return 'agregar_telefono';
  return 'ninguna';
}

/// 1.38 (CAMPO-G18, reporte de Jc 2026-11-21): la URL del
/// envío del recibo por WhatsApp — SIEMPRE al número del
/// cliente ya normalizado (con el 53, vía
/// normalizarTelefonoWaMe) y con el texto del recibo
/// precargado: el envío nace dirigido, sin buscar el
/// contacto. Pura.
String urlWaReciboCobro(String telefonoWa, String texto) =>
    'https://wa.me/$telefonoWa?text=${Uri.encodeComponent(texto)}';

Future<ResultadoCobro> cobrarConPreviewYRecibo({
  required BuildContext context,
  required String nombreCliente,
  required Map<String, dynamic> payload,
  bool permiteCambiar = false,
}) async {
  if (_cobroEnCurso) {
    // 1.36 H-B2 (136-614): el rebote por cobro en curso se
    // AVISA (antes volvía «cancelado» en silencio y el
    // llamador lo anunciaba como una cancelación del
    // usuario, que no lo era).
    if (context.mounted) {
      mostrarSnack(context,
          'Ya hay un cobro en curso: espera a que termine.',
          significado: SignificadoChip.alerta);
    }
    return ResultadoCobro.enCurso;
  }
  _cobroEnCurso = true;
  try {
    final r = await _cobrarConPreviewYReciboFlujo(
      context: context,
      nombreCliente: nombreCliente,
      payload: payload,
      permiteCambiar: permiteCambiar,
    );
    // 1.35 (UI-02): el cobro guardado se siente — un solo
    // punto para todos los llamadores (ficha, pago, listas).
    if (r == ResultadoCobro.guardado) Tacto.confirmacion();
    return r;
  } finally {
    _cobroEnCurso = false;
  }
}

/// (M2-A A12) Recotización fresca de un payload de cobro:
/// el total que se cobraría AHORA, con la MISMA construcción
/// de precios del diálogo (mapa desde getTiposPago + la
/// transferencia de preciosVigentes) y el motor compartido.
/// Null si no se puede recotizar (sin cliente en el espejo o
/// error de lectura): en ese caso el flujo sigue con el
/// precio del diálogo, como antes.
Future<
    ({
      double total,
      String escalon,
      List<String> avisos,
      Map<String, dynamic> cliente
    })?> _recotizarMonto(Map<String, dynamic> payload) async {
  try {
    final clienteId = (payload['cliente_id'] as num?)?.toInt();
    if (clienteId == null) {
      AppLog.error('preview_cobro', 'recotizacion_sin_cliente_id');
      return null;
    }
    final filas =
        await LocalDb.instance.mirrorPorIds('clientes', [clienteId]);
    if (filas.isEmpty) {
      AppLog.error('preview_cobro', 'recotizacion_cliente_ausente',
          d: 'cliente $clienteId');
      return null;
    }
    final cliente = filas.first;
    final menor = esMenor(cliente['carnet'] as String?);
    final tipos = await getTiposPago(paraMenor: menor);
    // P-GES-02 (1.48): la recotización arma el mapa SOLO con
    // precios que existen; si falta la clave que el periodo
    // necesita, el motor lanza PrecioNoDisponible, el catch
    // de abajo devuelve null (no se recotiza) y el flujo
    // sigue con el precio ya confirmado en el diálogo —
    // nunca se recotiza con literales viejos (2000/1500/
    // 2500/600/1200).
    double? montoTipo(String id) {
      for (final t in tipos) {
        if (t.id == id) return t.monto;
      }
      return null;
    }

    final pr = await preciosVigentes();
    final preciosMapa = <String, double>{
      if (montoTipo('mensual') != null) 'mensual': montoTipo('mensual')!,
      if (montoTipo('menores') != null) 'menores': montoTipo('menores')!,
      if (pr['transfer'] != null) 'transfer': pr['transfer']!,
      if (montoTipo('semanal') != null) 'semanal': montoTipo('semanal')!,
      if (montoTipo('quincenal') != null)
        'quincenal': montoTipo('quincenal')!,
    };
    final periodo = '${payload['periodo'] ?? 'mensual'}';
    final precio = await precioCobroParaCliente(
      cliente: cliente,
      periodo: periodo,
      metodo: '${payload['metodo'] ?? 'efectivo'}',
      precios: preciosMapa,
    );
    final meses = periodo == 'mensual'
        ? ((payload['meses'] as num?)?.toInt() ?? 1)
        : 1;
    return (
      total: precio.monto * meses,
      escalon: precio.escalon,
      avisos: precio.avisos,
      // 1.50 A5b-05: la fila del espejo que ya se leyó aquí
      // se devuelve para que la foto del preview no la
      // relea (eran 3 lecturas del mismo cliente por cobro).
      cliente: cliente,
    );
  } catch (e) {
    // 20×20 T5 · S05-88: el fallo de recotización ya no es
    // mudo: queda en bitácora con su causa. El flujo sigue
    // con el precio YA CONFIRMADO en el diálogo (decisión
    // asentada: recotizar es un cinturón, no una barrera —
    // bloquear el cobro por no poder recotizar dejaría sin
    // cobrar con un precio válido confirmado).
    AppLog.error('preview_cobro', 'recotizacion_fallo', d: '$e');
    return null;
  }
}

Future<ResultadoCobro> _cobrarConPreviewYReciboFlujo({
  required BuildContext context,
  required String nombreCliente,
  required Map<String, dynamic> payload,
  bool permiteCambiar = false,
}) async {
  // 1.24 Bloque 3 (cinturón del permiso operativo): TODOS los
  // cobros de mensualidad pasan por aquí; sin can_cobrar_pagos
  // no se muestra el preview ni se encola nada — el aviso sale
  // al tocar y el servidor deja de recibir ops condenadas a
  // rebotar con PERMISO_DENEGADO.
  if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canCobrarPagos, 'cobrar pagos')) {
    return ResultadoCobro.cancelado;
  }
  // (M2-A A12) RECOTIZACIÓN con aviso: el diálogo cotizó al
  // abrir; si una tarifa cambió con el diálogo abierto (una
  // especial creada o editada que sincronizó mientras tanto),
  // se cobraba el precio VIEJO en silencio. Se recotiza con
  // la foto fresca y, si el monto cambia, el cobrador decide
  // con las dos cifras a la vista ANTES del preview. Fuera
  // quedan el periodo 'personalizado' (monto tecleado a mano)
  // y el escalón 'oferta' (tipo de monto fijo elegido a
  // mano): ninguno de los dos es una cotización del motor.
  final periodoRecot = '${payload['periodo'] ?? 'mensual'}';
  final escalonRecot = '${payload['_escalon'] ?? ''}';
  // 1.50 A5b-05: fila del espejo ya leída por la recotización.
  Map<String, dynamic>? clienteRecotizado;
  if (periodoRecot != 'personalizado' && escalonRecot != 'oferta') {
    final recotizado = await _recotizarMonto(payload);
    if (recotizado != null) clienteRecotizado = recotizado.cliente;
    if (!context.mounted) return ResultadoCobro.cancelado;
    if (recotizado != null) {
      final montoViejo = (payload['monto'] as num?)?.toDouble() ?? 0;
      if ((recotizado.total - montoViejo).abs() > 0.01) {
        // 1.50 B3-15: la recotización ya NO interrumpe con
        // un modal ANTES de la revisión — el precio nuevo
        // se aplica y el cambio viaja como AVISO en el
        // propio preview (payload['_avisos'], que el ticket
        // ya pinta): el cobrador lo ve con todo el cobro a
        // la vista y decide ahí, con Cancelar a un toque.
        payload['monto'] = recotizado.total;
        payload['_escalon'] = recotizado.escalon;
        // 20×20 T5 · S05-87: los avisos que el productor
        // del payload ya traía se CONSERVAN delante: la
        // recotización añade los suyos, no los pisa.
        final avisosPrevios = payload['_avisos'];
        payload['_avisos'] = [
          if (avisosPrevios is List)
            for (final a in avisosPrevios) '$a',
          'El precio cambió mientras decidías: era '
              '${fmtMonto(montoViejo)} CUP y ahora es '
              '${fmtMonto(recotizado.total)} CUP. Se cobra '
              'el precio nuevo.',
          ...recotizado.avisos,
        ];
      }
    }
  }
  // Auditoría de avatares 1.36: la foto del cliente para
  // la cabecera del ticket, desde la misma foto del espejo
  // que usa la recotización; si no se puede leer, el
  // preview cae a las iniciales de siempre.
  String? fotoStoragePreview;
  String? fotoLocalPreview;
  final clienteIdPreview = (payload['cliente_id'] as num?)?.toInt();
  if (clienteIdPreview != null) {
    // 1.50 A5b-05: si la recotización ya leyó la fila de
    // ESTE cliente, la foto sale de ahí (sin segunda
    // lectura); solo se lee cuando no hubo recotización.
    final previa = clienteRecotizado;
    if (previa != null &&
        (previa['id'] as num?)?.toInt() == clienteIdPreview) {
      fotoStoragePreview = previa['foto_storage'] as String?;
      fotoLocalPreview = previa['foto_local'] as String?;
    } else {
      try {
        final filasPreview = await LocalDb.instance
            .mirrorPorIds('clientes', [clienteIdPreview]);
        if (filasPreview.isNotEmpty) {
          fotoStoragePreview =
              filasPreview.first['foto_storage'] as String?;
          fotoLocalPreview = filasPreview.first['foto_local'] as String?;
        }
      } catch (_) {}
    }
    if (!context.mounted) return ResultadoCobro.cancelado;
  }
  // 20×20 T2 · S05-85: un payload SIN importe (la clave
  // ausente o no numérica) no sigue al preview como un
  // «0 CUP» afirmado: ni el ticket ni el aviso de
  // duplicado pueden enseñar un cero que nadie calculó.
  // Un 0 PRESENTE y numérico (lo tecleado a mano en un
  // personalizado) no se toca: es un dato, no una
  // ausencia. La recotización de arriba ya dejó el
  // importe del motor en el payload cuando aplica.
  final montoCrudo = payload['monto'];
  if (montoCrudo is! num) {
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo determinar el importe de este cobro: '
          'no se abre la revisión. Vuelve a intentarlo.',
          significado: SignificadoChip.error);
    }
    return ResultadoCobro.cancelado;
  }
  final monto = montoCrudo;
  final vencRaw = '${payload['pagado_hasta'] ?? ''}';
  // 1.50 B3-15: el aviso de posible duplicado va ANTES de
  // la revisión (T16) — tras confirmar en el preview, el
  // cobro ya se sentía cerrado y el aviso llegaba como un
  // paso atrás; antes, es parte de decidir si este cobro
  // procede.
  final sigueCobro = await confirmarSiPareceDuplicado(
    context,
    tipo: 'pago_mensual',
    coincide: (p) => pagoPareceDuplicado(p, payload),
    // 20×20 T5 · S05-91: el aviso de duplicado identifica
    // el cobro con periodo y método, no solo cliente e
    // importe (dos cobros del mismo importe el mismo día
    // eran indistinguibles en el aviso).
    descripcion: 'otro cobro a $nombreCliente por '
        '${fmtMonto(monto)} CUP '
        '(${periodoTextoPreview(payload)}, '
        '${metodoTextoPreview(payload)})',
  );
  if (!sigueCobro || !context.mounted) return ResultadoCobro.cancelado;
  final respuestaPreview =
      await Navigator.of(context).push<String>(
    RutaIron(
      builder: (_) => PreviewCobroScreen(
        permiteCambiar: permiteCambiar,
        fotoStorage: fotoStoragePreview,
        fotoLocal: fotoLocalPreview,
        nombreCliente: nombreCliente,
        montoTexto: '${fmtMonto(monto)} CUP',
        metodoTexto:
            metodoTextoPreview(payload),
        periodoTexto: periodoTextoPreview(payload),
        nuevoVencimientoTexto:
            vencRaw.length >= 10 ? fmtFecha(vencRaw) : vencRaw,
        // 1.25 T21: fecha (puede ser retroactiva), base,
        // comprobante, escalón y avisos.
        fechaTexto: fmtFecha('${payload['fecha'] ?? ''}'),
        baseTexto: payload['base'] != null
            ? 'Vencimiento anterior '
                '(${fmtFecha('${payload['base']}')}) — siguió viniendo'
            : null,
        // 1.50 A5b-29: el preview sigue la regla REAL de
        // encolado — el comprobante solo se adjunta con
        // método transferencia; con otro método la ruta no
        // promete lo que luego se descarta en silencio.
        conComprobante: payload['_comprobante_ruta'] != null &&
            '${payload['metodo'] ?? ''}' == 'transferencia',
        // 1.50 B3-13: la ruta viaja al preview para pintar
        // la miniatura (hasta aquí solo viajaba el bool).
        comprobanteRuta: payload['_comprobante_ruta'] as String?,
        escalonTexto: escalonTextoPreview(
            '${payload['_escalon'] ?? ''}',
            nombreTipo: payload['_tipo_nombre'] as String?,
            monto: monto.toDouble(),
            montoEstandar:
                (payload['_monto_estandar'] as num?)?.toDouble()),
        // 1.25 T65/T66: monto animado y sello del precio.
        montoValor: monto.toDouble(),
        selloTexto: selloPrecioPreview('${payload['_escalon'] ?? ''}',
            nombreTipo: payload['_tipo_nombre'] as String?,
            monto: monto.toDouble(),
            montoEstandar:
                (payload['_monto_estandar'] as num?)?.toDouble()),
        // F3B-05 (1.48): la tarjeta de datos para
        // transferir dentro del ticket de la revisión.
        datosTransferencia: payload['_datos_transferencia'] is Map
            ? (payload['_datos_transferencia'] as Map)
                .map((k, v) => MapEntry('$k', '$v'))
            : null,
        telefonoClienteWa: payload['_telefono_wa'] as String?,
        avisos: (payload['_avisos'] as List?)
                ?.map((e) => '$e')
                .toList() ??
            const [],
      ),
    ),
  );
  // 1.30 (Oleada 10, FICHA-03): «Cambiar» en el preview
  // del repetir: nada se encoló; el llamador reabre el
  // diálogo por su Paso 1 con la misma intención.
  if (respuestaPreview == 'cambiar') {
    return ResultadoCobro.cambiar;
  }
  if (respuestaPreview != 'confirmar' || !context.mounted) {
    return ResultadoCobro.cancelado;
  }

  // Argón P1#4 (contrato con PagoScreen._deshacerUltimo): leer el
  // pagado_hasta anterior del espejo ANTES de encolar, aplicar la
  // actualización optimista al encolar y guardar el valor anterior
  // en el payload como 'pagado_hasta_anterior'. Si la confirmación
  // devuelve 'deshecho', se restaura ese valor anterior.
  // NO cubre una op rechazada tras la ventana de 15 s.
  final clienteId = (payload['cliente_id'] as num?)?.toInt();
  String? pagadoHastaAnterior;
  // 1.25 T69: el teléfono sale de la misma lectura del
  // espejo (para ofrecer el recibo por WhatsApp).
  String? telefonoCliente;
  if (clienteId != null) {
    try {
      final filas = await LocalDb.instance
          .mirrorPorIds('clientes', [clienteId]);
      if (filas.isNotEmpty) {
        final anterior = filas.first['pagado_hasta'] as String?;
        pagadoHastaAnterior =
            (anterior == null || anterior.isEmpty) ? null : anterior;
        // Argón 1.25 MEDIA: el teléfono se resuelve como
        // en la ficha (T17) — primero `movil`, luego
        // `telefono`, con el normalizador canónico (un
        // número con prefijo 53 o en movil ya no deja
        // sin recibo al cliente).
        final waMovil = normalizarTelefonoWaMe(
            '${filas.first['movil'] ?? ''}');
        final waTel = waMovil.isNotEmpty
            ? waMovil
            : normalizarTelefonoWaMe(
                '${filas.first['telefono'] ?? ''}');
        if (waTel.isNotEmpty) telefonoCliente = waTel;
      }
    } catch (_) {}
  }
  // F1 (1.20): la ruta local del comprobante NO viaja en la
  // op; se genera el uuid que sí viaja ('comprobante_uuid') y
  // enlaza el pago con su foto en el bucket.
  final rutaComprobante = payload['_comprobante_ruta'] as String?;
  String? comprobanteUuid;
  final payloadOp = Map<String, dynamic>.from(payload)
    ..remove('_comprobante_ruta')
    // 1.25 T21: las claves de exhibición del Preview no
    // viajan en la op.
    ..remove('_escalon')
    // 1.39 (G-A-19): las claves del sello tampoco viajan.
    ..remove('_tipo_nombre')
    ..remove('_monto_estandar')
    ..remove('_avisos')
    // F3B-05: las claves de la tarjeta de transferencia
    // del ticket tampoco viajan en la op.
    ..remove('_datos_transferencia')
    ..remove('_telefono_wa')
    ..['pagado_hasta_anterior'] = pagadoHastaAnterior;
  if (rutaComprobante != null &&
      '${payload['metodo'] ?? ''}' == 'transferencia') {
    comprobanteUuid = const Uuid().v4();
    payloadOp['comprobante_uuid'] = comprobanteUuid;
  }

  // Retención Deshacer: la op nace con 15 s de espera en cola local.
  final opUuid = const Uuid().v4();
  final retenerHasta =
      isoHabana(ahoraHabana().add(const Duration(seconds: 15)));
  // 1.50 A5b-13: el queueOp decisivo va CAPTURADO — un fallo
  // de disco/SQLite aquí es el punto de no retorno del cobro:
  // sin captura, la excepción quedaba sin dueño, sin snack ni
  // log, y el intento de cobro desaparecía invitando a
  // recobrar. Se registra, se avisa y se aborta sin avanzar.
  try {
    await LocalDb.instance.queueOp(
      opUuid: opUuid,
      tipo: 'pago_mensual',
      payload: payloadOp,
      retenerHastaIso: retenerHasta,
    );
  } catch (e) {
    AppLog.error('preview_cobro', 'queue_op_fallo', d: '$e');
    if (context.mounted) {
      mostrarSnack(
          context,
          'No se pudo guardar el cobro en este teléfono: '
          'no se registró. Inténtalo de nuevo.',
          significado: SignificadoChip.error);
    }
    return ResultadoCobro.cancelado;
  }
  // G41 (AUD-CONFIRMACIONES A1+A2): la op nace retenida
  // 15 s y este flujo no llama a push() al encolar — sin
  // estos disparos, ningún gatillo la recogía al vencer
  // la retención (caso espina 2026-11-30: 41 min encolada
  // hasta que Jc reabrió la app). A1: el temporizador de
  // vencimiento dispara el push a los ~16 s con la app
  // viva. A2: el gancho arranca el FGS si toca, para que
  // el drenado de fondo (tick de 5 s) también la recoja
  // si la app pasa a segundo plano. Son optimizaciones
  // con sus redes detrás: si fallan, la cola conserva
  // la op.
  SyncEngine.instance.arrancarSegundoPlanoSiToca();
  unawaited(SyncEngine.instance.programarEmpujeAlVencerRetencion());
  // Actualización optimista del espejo con el nuevo vencimiento.
  if (clienteId != null && vencRaw.isNotEmpty) {
    try {
      await LocalDb.instance.updateMirrorPagadoHasta(
          clienteId, vencRaw.substring(0, 10));
      // YS-5: esta op queda como la autora del vencimiento
      // pintado — si el servidor la rechaza, la reversión
      // sabrá si el vencimiento vigente sigue siendo suyo.
      await LocalDb.instance
          .registrarProcedenciaPago(clienteId, opUuid);
    } catch (_) {}
  }
  // F1: guardar la foto del comprobante en su cola local. Si
  // falla, el cobro queda sin comprobante (nunca al revés).
  if (comprobanteUuid != null) {
    try {
      await ComprobantesService.instance.encolar(
          comprobanteUuid: comprobanteUuid,
          rutaOrigen: rutaComprobante!);
    } catch (_) {}
  }
  // La op ya está encolada y el espejo actualizado: aunque la
  // pantalla se haya cerrado, el cobro EXISTE → guardado.
  if (!context.mounted) return ResultadoCobro.guardado;

  // 1.31 (Yunque A, Pieza 3): el pie del comprobante en imagen
  // es el mismo texto del recibo que se envía por WhatsApp.
  final pieComprobante = textoReciboCobroWa(
    nombreCliente: nombreCliente,
    montoTxt: '${fmtMonto(monto)} CUP',
    metodoTxt: metodoTextoPreview(payload),
    periodoTxt: periodoTextoPreview(payload),
    vencimientoTxt:
        vencRaw.length >= 10 ? fmtFecha(vencRaw) : vencRaw,
  );

  // S05-95: la fecha que estampa la TARJETA es la del
  // pago (payload), la misma que el recibo enseña; solo
  // sin fecha de pago legible se cae a hoy.
  final fechaPagoCruda = '${payload['fecha'] ?? ''}';
  final fechaPagoTarjeta =
      fechaPagoCruda.length >= 10 ? fechaPagoCruda.substring(0, 10) : hoyHabanaIso();

  final resultado = await Navigator.of(context).push<String>(
    RutaIron(
      builder: (_) => ConfirmacionCobroScreen(
        nombreCliente: nombreCliente,
        monto: '${fmtMonto(monto)} CUP',
        // 1.25 T117 (F1-82): el Recibo recibe la fecha YA
        // formateada, igual que el Preview de arriba — antes
        // le llegaba el ISO crudo (2026-12-05) y el cliente lo
        // veía así en su justificante.
        nuevoVencimiento:
            vencRaw.length >= 10 ? fmtFecha(vencRaw) : vencRaw,
        // 1.50 B3-16: el recibo también dice método,
        // período y fecha del pago (los mismos textos del
        // preview, sin una segunda derivación).
        metodoTexto: metodoTextoPreview(payload),
        periodoTexto: periodoTextoPreview(payload),
        fechaTexto: fmtFecha('${payload['fecha'] ?? ''}'),
        opUuid: opUuid,
        // Bloque 4 (T6): el monto del recibo cuenta hasta su
        // valor con MontoAnimado.
        montoValor: monto.toDouble(),
        montoFormato: (v) => '${fmtMonto(v)} CUP',
        // 1.25 T66: el escalón también en el recibo.
        // 1.39 (G-A-19): con el nombre/estándar del tipo,
        // como en el Preview.
        escalonTexto: escalonTextoPreview(
            '${payload['_escalon'] ?? ''}',
            nombreTipo: payload['_tipo_nombre'] as String?,
            monto: monto.toDouble(),
            montoEstandar:
                (payload['_monto_estandar'] as num?)?.toDouble()),
        // 1.31 (Yunque A, Pieza 3): el pie firma el ticket
        // y es el texto que acompaña a la tarjeta. 1.38
        // (CAMPO-G18): ya no hay botón de foto del ticket —
        // la imagen única del recibo es la tarjeta de abajo.
        comprobantePie: pieComprobante,
        // 1.36 (136-292): la TARJETA de recibo en el mismo
        // gesto — «Enviar tarjeta» en la confirmación la
        // comparte imagen+texto por la hoja del sistema
        // con el mismo texto del recibo (pieComprobante).
        // P-GES-64: los datos obligatorios se validan ANTES
        // de estampar «PAGADO»: sin cliente, método, importe
        // válido o vencimiento legible, la tarjeta no se
        // ofrece (null), nunca sale un documento a medias.
        // 20×20 T3 · S05-95: la tarjeta estampa la fecha
        // DEL PAGO (la del payload, que el recibo enseña),
        // no la de hoy — un pago retrofechado enseñaba
        // dos fechas distintas en recibo y tarjeta.
        tarjetaWa: erroresDatosTarjetaRecibo(
          cliente: nombreCliente,
          metodo: metodoTextoPreview(payload),
          total: monto.toDouble(),
          fechaIso: fechaPagoTarjeta,
          pagadoHastaIso:
              vencRaw.length >= 10 ? vencRaw.substring(0, 10) : vencRaw,
        ).isNotEmpty
            ? null
            : TarjetaWaRecibo(
                cliente: nombreCliente,
                concepto: periodoTextoPreview(payload),
                metodo: metodoTextoPreview(payload),
                fechaIso: fechaPagoTarjeta,
                total: monto.toDouble(),
                pagadoHastaIso: vencRaw.length >= 10
                    ? vencRaw.substring(0, 10)
                    : vencRaw,
              ),
        tarjetaTexto: pieComprobante,
        // 1.25 T69: enviar el recibo por WhatsApp si el
        // cliente tiene teléfono en su ficha.
        // 1.30 (Oleada 10, FICHA-06): sin teléfono, el
        // recibo ofrece agregarlo en el acto (diálogo
        // compartido de la casa: valida, guarda en la
        // ficha y encola la edición) y enviar el recibo
        // con el número recién guardado — saltable, el
        // cobro ya está guardado y nada lo bloquea. La
        // decisión vive en modoAccionExtraReciboCobro.
        accionExtra: switch (modoAccionExtraReciboCobro(
            telefonoWa: telefonoCliente, clienteId: clienteId)) {
          'agregar_telefono' => AccionExtraConfirmacion(
              texto: 'Agregar teléfono y enviar recibo',
              // S05-96: tras agregar el teléfono y abrir
              // WhatsApp, la acción ya no ofrece agregar
              // lo que ya se agregó.
              textoTrasUso: 'Teléfono guardado · enviar de nuevo',
              icono: Icons.phone_rounded,
              alPulsar: () async {
                final tel = await dialogoAgregarTelefono(
                  context,
                  clienteId: clienteId!,
                );
                if (tel == null || !context.mounted) return;
                final wa = normalizarTelefonoWaMe(tel);
                if (wa.isEmpty) return;
                final texto = textoReciboCobroWa(
                  nombreCliente: nombreCliente,
                  montoTxt: '${fmtMonto(monto)} CUP',
                  metodoTxt: metodoTextoPreview(payload),
                  periodoTxt: periodoTextoPreview(payload),
                  vencimientoTxt: vencRaw.length >= 10
                      ? fmtFecha(vencRaw)
                      : vencRaw,
                );
                // CAMPO-G18: al número recién guardado,
                // ya dirigido (urlWaReciboCobro).
                final url = Uri.parse(urlWaReciboCobro(wa, texto));
                try {
                  await launchUrl(url,
                      mode: LaunchMode.externalApplication);
                } catch (_) {
                  if (context.mounted) {
                    mostrarSnack(context,
                        'No se pudo abrir WhatsApp',
                        significado: SignificadoChip.error);
                  }
                }
              },
            ),
          'whatsapp' => AccionExtraConfirmacion(
                texto: 'Enviar recibo por WhatsApp',
                icono: Icons.send_rounded,
                alPulsar: () async {
                  final texto = textoReciboCobroWa(
                    nombreCliente: nombreCliente,
                    montoTxt: '${fmtMonto(monto)} CUP',
                    metodoTxt:
                        metodoTextoPreview(payload),
                    periodoTxt: periodoTextoPreview(payload),
                    vencimientoTxt: vencRaw.length >= 10
                        ? fmtFecha(vencRaw)
                        : vencRaw,
                  );
                  // telefonoCliente ya viene normalizado
                  // con el 53 (normalizarTelefonoWaMe).
                  // CAMPO-G18: el envío nace dirigido a ESE
                  // número (urlWaReciboCobro).
                  final url = Uri.parse(
                      urlWaReciboCobro(telefonoCliente!, texto));
                  try {
                    await launchUrl(url,
                        mode: LaunchMode.externalApplication);
                  } catch (_) {
                    if (context.mounted) {
                      mostrarSnack(context,
                          'No se pudo abrir WhatsApp',
                          significado: SignificadoChip.error);
                    }
                  }
                },
              ),
          _ => null,
        },
      ),
    ),
  );
  if (resultado == 'deshecho' && comprobanteUuid != null) {
    // F1: el cobro se deshizo: su comprobante se descarta.
    try {
      await ComprobantesService.instance.descartar(comprobanteUuid);
    } catch (_) {}
  }
  if (resultado == 'deshecho' && clienteId != null) {
    // Restaurar el valor anterior en el espejo (null = quitarlo).
    try {
      if (pagadoHastaAnterior == null) {
        await LocalDb.instance.updateMirrorBasico(
            clienteId, {'pagado_hasta': null});
      } else {
        await LocalDb.instance.updateMirrorPagadoHasta(
            clienteId, pagadoHastaAnterior.substring(0, 10));
      }
      // YS-5 (H6 de la revisión de Argón): el sello de
      // procedencia tampoco sobrevive a la op deshecha. Si
      // quedara apuntando a esta op (ya borrada de la cola),
      // un cobro ANTERIOR aún en vuelo y rechazado después
      // vería la procedencia de la op deshecha y NO
      // revertiría su vencimiento falso. La limpieza es
      // condicional al uuid: si un cobro posterior ya selló
      // el suyo, no se toca.
      await LocalDb.instance
          .limpiarProcedenciaPago(clienteId, opUuid);
    } catch (_) {}
  }
  return resultado == 'deshecho'
      ? ResultadoCobro.deshecho
      : ResultadoCobro.guardado;
}
