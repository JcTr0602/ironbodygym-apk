/// Subpantallas de los módulos de Administración (1.14: sin letras A–G).
///
/// Cada sección agrupa contenido relacionado de la antigua pantalla
/// de scroll. El interior de cada sección conserva el diseño original;
/// solo se movió de lugar.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth.dart';
import '../app_log.dart';
import '../bloque2_resto.dart';
import '../caja_dia.dart';
import '../carga_honesta.dart';
import '../diagnostico_gravedad.dart';
import '../version_app.dart';
import '../copia_seguridad.dart';
import '../errores_sync.dart';

import '../negocio.dart';
import '../localdb.dart';
import '../sync.dart';
import '../tipos_pago.dart';
import '../tiempo.dart';
import '../ultimo_sync.dart';
import '../sis_admin.dart';
import '../visitas_invitados.dart';
import 'app_bar.dart';
import 'dialogo_gasto.dart';
import 'hoja_accion.dart';
import 'invitados.dart';
import 'componentes.dart';
import 'por_cobrar.dart';
import 'detalle_pendiente.dart';
import 'diseno.dart';
import 'historial_entrenador.dart';
import 'panel_modulos.dart';
import 'incidencias_sync.dart';
import 'arqueo.dart';
import 'liquidaciones_historial.dart';
import 'nomina.dart';
import 'panel_resto_sistema.dart' show etiquetaTablaEspejo;

/// Tarjeta de sección (mismo diseño que la antigua administración).
/// v1.3.6 (Argón, diseño): el icono del encabezado usa el badge squircle
/// del sistema (igual que Home) para no dejar dos estilos conviviendo.
/// A10-18·g: gravedad de un valor de diagnóstico. Los
/// valores `wm_*` empiezan por la marca de agua
/// («2026-… · filas=3 · ERROR: …»), así que el error se
/// busca TRAS el prefijo, no con startsWith: 0 = error,
/// 1 = sin verificar, 2 = resto.
int gravedadEstadoDiag(String valor) {
  if (valor.startsWith('ERROR') || valor.contains('· ERROR')) return 0;
  if (valor.contains('SIN VERIFICAR')) return 1;
  return 2;
}

Widget seccionAdmin(
    BuildContext context, IconData icono, String titulo, List<Widget> hijos) {
  return Padding(
    padding: const EdgeInsets.only(bottom: AppEspacio.md),
    child: Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconoModuloBadge.naranja(icono, tamanoIcono: 20),
              const SizedBox(width: AppEspacio.sm),
              Expanded(child: Text(titulo, style: AppTexto.subtitulo)),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          ...hijos,
        ],
      ),
    ),
  );
}

/// Fila etiqueta-valor (mismo diseño que la antigua administración).
Widget filaAdmin(BuildContext context, IconData? icono, String etiqueta,
    String valor, {bool negrita = false}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: AppEspacio.sm),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Pasada de Argón: la etiqueta va en Flexible — en
        // Salud la fila desbordaba 48 px porque etiqueta y
        // valor se empujaban sin que ninguno cediera; cede
        // la etiqueta (con elipsis), el valor manda.
        Flexible(
          child: Row(
            children: [
              if (icono != null) ...[
                Icon(icono,
                    size: 16,
                    color: AppColores.textoSecundario(context)),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(etiqueta,
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppEspacio.sm),
        // F2D-26 (081-01/081-02): el VALOR no se recorta —
        // importes y diagnósticos se leen enteros (envuelve
        // si hace falta); la etiqueta sigue cediendo. Y la
        // fila en negrita (el Neto) usa la cifra de fila de
        // la casa, no solo más peso al mismo tamaño.
        Flexible(
          child: Text(valor,
              textAlign: TextAlign.right,
              style: negrita
                  ? AppTexto.cifraFila
                      .copyWith(fontWeight: FontWeight.bold)
                  : const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ],
    ),
  );
}

// -- B · Cobros -------------------------------------------------------------
class SeccionCobrosScreen extends StatefulWidget {
  final Map<String, double> Function() getCaja;
  final double Function() getGastosHoy;
  final List<Map<String, dynamic>> Function() getPend;
  final Future<void> Function({int? trainerId, required String nombre})
      onConfirmarEntrega;
  // 1.15 (H4): registrar una recogida (total o parcial) desde el
  // pendiente, sin pasar por Arqueo.
  final Future<void> Function(
      {int? trainerId, required String nombre, required double pendiente})
      onRegistrarRecogida;
  // Recogida sin pendiente (campo 2026-11-20): la puerta
  // general (selector de roster completo) para cuando NO
  // hay tarjetas de pendiente: el botón por tarjeta no
  // existe sin pendiente y la recogida adelantada quedaba
  // sin puerta también en «Caja de hoy». Opcional para no
  // obligar a otros llamadores.
  final Future<void> Function()? onRegistrarRecogidaGeneral;

  // ARGON-138 P3-A1: «Recogido sin aplicar» por
  // entrenador (recogidas anticipadas que el piso 0 del
  // pendiente esconde de la lista de pendientes): la
  // sección lo nombra con su monto, para que «Nada
  // pendiente. Todo cuadrado.» nunca sea la única foto
  // cuando ya hay dinero recogido en mano. Opcional,
  // como la puerta general.
  final List<({int telegramId, String nombre, double monto})>
      Function()? getSinAplicar;

  // 1.38 (recogida USD): el «Recogido sin aplicar» en USD
  // de «Caja de hoy», en sus propias filas rotuladas USD.
  // Opcional, como el CUP.
  final List<({int telegramId, String nombre, double monto})>
      Function()? getSinAplicarUsd;
  final Future<void> Function(Widget) onIr;

  const SeccionCobrosScreen({
    super.key,
    required this.getCaja,
    required this.getGastosHoy,
    required this.getPend,
    required this.onConfirmarEntrega,
    required this.onRegistrarRecogida,
    required this.onIr,
    this.onRegistrarRecogidaGeneral,
    this.getSinAplicar,
    this.getSinAplicarUsd,
  });

  @override
  State<SeccionCobrosScreen> createState() => _SeccionCobrosScreenState();
}

class _SeccionCobrosScreenState extends State<SeccionCobrosScreen> {
  // (1.36 H-A2 136-776) guarda síncrona de dinero: confirmar
  // entregas y registrar recogidas no se duplican con un
  // doble toque mientras el primer await corre.
  bool _operandoCobros = false;

  // P-GES-25 (1.48): la foto de movimientos del día sale del
  // cargador ÚNICO (caja_dia.dart), bajo guardia de
  // generación; el alcance (Del gym/Tuya) filtra la foto en
  // memoria, sin recargar.
  final _guardiaCaja = GuardiaGeneracion();
  FotoCajaDia? _fotoCaja;
  bool _cargandoCaja = true;
  AlcanceCajaDia _alcanceCaja = AlcanceCajaDia.gym;

  @override
  void initState() {
    super.initState();
    _cargarMovimientos();
  }

  Future<void> _cargarMovimientos() async {
    final gen = _guardiaCaja.nueva();
    if (mounted) setState(() => _cargandoCaja = true);
    try {
      final r = await cargarCajaDia();
      if (!mounted || !_guardiaCaja.vigente(gen)) return;
      setState(() {
        _cargandoCaja = false;
        // Triestado: ok=false (ninguna fuente legible) NO
        // sustituye la foto buena — se conserva y la sección
        // lo dice; con ok=true la foto nueva manda, con sus
        // fallos por sección nombrados en la propia sección.
        if (r.ok) _fotoCaja = r.data;
      });
    } catch (e) {
      // A10-12·g (SOL): sin esta captura, un fallo FUERA de
      // las capturas por sección de cargarCajaDia (p. ej.
      // en la fusión de movimientos) dejaba _cargandoCaja
      // en true para siempre: «Caja de hoy» giraba sin fin
      // y el «Reintentar» (que exige !_cargandoCaja) nunca
      // salía — la pantalla quedaba inutilizable hasta
      // reentrar. La foto buena se conserva.
      AppLog.error('admin', 'cargar_movimientos_fallo', d: '$e');
      if (!mounted || !_guardiaCaja.vigente(gen)) return;
      setState(() => _cargandoCaja = false);
    }
  }

  Future<void> _confirmarYActualizar(
      {int? trainerId, required String nombre}) async {
    if (_operandoCobros) return;
    // F2D-26 (081-09): operar se VE — el candado repinta al
    // abrir y al cerrar, como en Gastos.
    setState(() => _operandoCobros = true);
    try {
      await widget.onConfirmarEntrega(
          trainerId: trainerId, nombre: nombre);
      if (mounted) setState(() {});
      unawaited(_cargarMovimientos());
    } catch (e) {
      // A10-16·g + ADJ-150-11 (ACOTADA): el fallo se captura
      // y se AVISA — la operación NO se da por hecha (no hay
      // refresco de cierre) y el error no sube sin nombre.
      AppLog.error('admin', 'confirmar_entrega_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar la operación. Revisa la caja antes de reintentar.',
            significado: SignificadoChip.error);
      }
    } finally {
      _operandoCobros = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _registrarYActualizar(
      {int? trainerId,
      required String nombre,
      required double pendiente}) async {
    if (_operandoCobros) return;
    setState(() => _operandoCobros = true);
    try {
      await widget.onRegistrarRecogida(
          trainerId: trainerId, nombre: nombre, pendiente: pendiente);
      if (mounted) setState(() {});
      unawaited(_cargarMovimientos());
    } catch (e) {
      // A10-16·g + ADJ-150-11: captura + aviso; la recogida
      // no se da por hecha.
      AppLog.error('admin', 'registrar_recogida_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar la operación. Revisa la caja antes de reintentar.',
            significado: SignificadoChip.error);
      }
    } finally {
      _operandoCobros = false;
      if (mounted) setState(() {});
    }
  }

  // ARGON-138 P3-M1: la puerta general corre con la
  // MISMA guarda que las demás acciones de cobro de la
  // pantalla (_operandoCobros) y refresca la vista al
  // terminar: llamaba directo al callback, sin candado
  // local y sin setState — la recogida registrada no se
  // veía en «Caja de hoy» hasta salir y volver a entrar.
  Future<void> _registrarGeneralYActualizar() async {
    if (_operandoCobros) return;
    setState(() => _operandoCobros = true);
    try {
      // A10-15·g (SOL): sin desreferencia forzada — el
      // callback es nullable y un null aquí tumbaba la
      // pantalla; sin callback no hay recogida que hacer.
      final registrarGeneral = widget.onRegistrarRecogidaGeneral;
      if (registrarGeneral == null) return;
      await registrarGeneral();
      if (mounted) setState(() {});
      unawaited(_cargarMovimientos());
    } catch (e) {
      // A10-16·g + ADJ-150-11: captura + aviso; la recogida
      // general no se da por hecha.
      AppLog.error('admin', 'registrar_recogida_general_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar la operación. Revisa la caja antes de reintentar.',
            significado: SignificadoChip.error);
      }
    } finally {
      _operandoCobros = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _irYActualizar(Widget w) async {
    // A10-17·g (SOL): la navegación corre con el MISMO
    // candado que las acciones de dinero de la sección —
    // sin él, un toque en «Arqueo»/«Nómina» mientras una
    // recogida corría abría la pantalla sobre la operación
    // en curso. La bandera se libera al cerrar la pantalla.
    if (_operandoCobros) return;
    setState(() => _operandoCobros = true);
    try {
      await widget.onIr(w);
      if (mounted) setState(() {});
    } finally {
      _operandoCobros = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final caja = widget.getCaja();
    final gastosHoy = widget.getGastosHoy();
    final pend = widget.getPend();
    // ARGON-138 P3-A1: lo recogido sin aplicar se lee en
    // cada build, como el pendiente: tras registrar una
    // anticipada, el refresco de la puerta general ya lo
    // trae pintado.
    final sinAplicar = widget.getSinAplicar?.call() ??
        const <({int telegramId, String nombre, double monto})>[];
    // 1.38: la foto USD se lee igual, en cada build.
    final sinAplicarUsd = widget.getSinAplicarUsd?.call() ??
        const <({int telegramId, String nombre, double monto})>[];
    // corr139-dinero nº9 (G10-07): solo saldos positivos, como
    // en la principal tras M1-01 (sección de caja del Panel).
    // A10-13·g (SOL): cast SEGURO — `e['total'] as double`
    // tumbaba el build entero de «Caja de hoy» si el total
    // venía como entero o null (el mismo campo se trata
    // como num? más abajo en este archivo).
    final totalPend = pend.fold<double>(0, (s, e) {
      final total = (e['total'] as num?)?.toDouble() ?? 0;
      return s + (total > 0 ? total : 0);
    });
    // 1.50 (A10-14·g): el botón «Confirmar todo» confirma
    // EXACTAMENTE lo que anuncia el título — solo los
    // saldos POSITIVOS pendientes de entregar. Los
    // negativos NO se netean contra ese total ni entran
    // en la lista de entregas: se muestran aparte, como
    // ajustes, más abajo.
    final pendPositivos = pend
        .where((e) => ((e['total'] as num?)?.toDouble() ?? 0) > 0)
        .toList();
    final pendNegativos = pend
        .where((e) => ((e['total'] as num?)?.toDouble() ?? 0) < 0)
        .toList();
    final cobradoHoy =
        (caja['efectivo'] ?? 0) + (caja['transferencia'] ?? 0);
    final neto = cobradoHoy - gastosHoy;
    return Scaffold(
      // 1.25 T121 (F5-13): la pantalla legada se titula por
      // lo que contiene (cierre, pendiente, arqueo, nómina
      // del día), no «Cobros».
      appBar: appBarIron( 'Caja de hoy'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          seccionAdmin(context, Icons.point_of_sale_rounded, 'Cierre de caja (hoy)', [
            // 1.38 (DES-NE-04): las filas de dinero en CERO
            // no se pintan (regla de Jc, viva en esta zona):
            // al abrir el día la sección salía con Efectivo /
            // Transferencia / Gastos / Neto todos en «0 CUP».
            // Sin ningún movimiento, una sola línea lo dice;
            // con movimientos, cada fila sale solo si su
            // cifra no es cero (el Neto, con movimientos, es
            // la cifra de la sección y se queda).
            if (cobradoHoy == 0 && gastosHoy == 0)
              Text(
                'Sin movimientos hoy todavía.',
                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
              )
            else ...[
              if ((caja['efectivo'] ?? 0) != 0)
                filaAdmin(context, Icons.payments_rounded, 'Efectivo',
                    '${fmtMonto(caja['efectivo'])} CUP'),
              if ((caja['transferencia'] ?? 0) != 0)
                filaAdmin(context, Icons.smartphone_rounded, 'Transferencia',
                    '${fmtMonto(caja['transferencia'])} CUP'),
              if (gastosHoy != 0)
                filaAdmin(context, Icons.receipt_long_rounded, 'Gastos',
                    '${fmtMonto(gastosHoy)} CUP'),
              const Divider(),
              // P-GES-17 (1.48): el Neto es dinero, no inventario:
              // icono de dinero y método protagonista en la tarjeta
              // de cierre (la fila «Gastos» nombra que no lleva
              // método de cobro).
              filaAdmin(context, Icons.account_balance_wallet_rounded,
                  'Neto', '${fmtMonto(neto)} CUP',
                  negrita: true),
            ],
          ]),
          // P-GES-25 (1.48): los movimientos del día desde el
          // cargador ÚNICO (espejo + cola + ventas, tipados y
          // deduplicados), con alcance Del gym/Tuya y totales
          // por método CONTADOS sobre la foto.
          seccionAdmin(context, Icons.receipt_rounded, 'Movimientos de hoy', [
            SegmentedButton<AlcanceCajaDia>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                    value: AlcanceCajaDia.gym, label: Text('Del gym')),
                ButtonSegment(
                    value: AlcanceCajaDia.tuya, label: Text('Tuya')),
              ],
              selected: {_alcanceCaja},
              onSelectionChanged: (s) =>
                  setState(() => _alcanceCaja = s.first),
            ),
            const SizedBox(height: AppEspacio.sm),
            if (_fotoCaja == null)
              if (_cargandoCaja)
                Text(
                  'Cargando movimientos…',
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                )
              else
                EstadoVacio(
                  icono: Icons.cloud_off_rounded,
                  titulo: 'No se pudo leer la caja del día.',
                  textoAccion: 'Reintentar',
                  onAccion: _cargarMovimientos,
                  sinMarco: true,
                )
            else ...[
              Builder(builder: (ctx) {
                final foto = _fotoCaja!;
                final miTid = AuthService().telegramId;
                final movs = filtrarAlcanceCajaDia(
                    foto.movimientos, _alcanceCaja, miTid);
                final t = totalesCajaDia(movs);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (t.efectivoCup != 0)
                      filaAdmin(ctx, Icons.payments_rounded, 'Efectivo',
                          '${fmtMonto(t.efectivoCup)} CUP'),
                    if (t.transferenciaCup != 0)
                      filaAdmin(ctx, Icons.smartphone_rounded,
                          'Transferencia', '${fmtMonto(t.transferenciaCup)} CUP'),
                    if (t.efectivoUsd != 0)
                      filaAdmin(ctx, Icons.payments_rounded, 'Efectivo USD',
                          '${fmtMonto(t.efectivoUsd)} USD'),
                    if (t.transferenciaUsd != 0)
                      filaAdmin(ctx, Icons.smartphone_rounded,
                          'Transferencia USD', '${fmtMonto(t.transferenciaUsd)} USD'),
                    if (movs.isEmpty)
                      Text(
                        'Sin movimientos en este alcance hoy.',
                        style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(ctx)),
                      ),
                    // Fallos POR SECCIÓN (P-GES-08): la foto
                    // parcial se dice parcial, con la fuente
                    // que falló nombrada.
                    if (!foto.completa)
                      Text(
                        'Foto incompleta: no se pudo leer '
                        '${foto.seccionesEnFallo.join(', ')}; '
                        'los totales son parciales.',
                        style: AppTexto.metadato.copyWith(color: AppColores.error),
                      ),
                    if (foto.opsNoValoradas > 0)
                      Text(
                        '${foto.opsNoValoradas} operación(es) en cola '
                        'sin valorar (payload ilegible).',
                        style: AppTexto.metadato.copyWith(color: AppColores.error),
                      ),
                    // 1.50 A5a-28: método sin dato/sin
                    // clasificar — no suma en los totales y
                    // la caja no cuadra hasta regularizarse.
                    if (foto.movimientosSinClasificar > 0)
                      Text(
                        '${foto.movimientosSinClasificar} movimiento(s) '
                        'sin dato/sin clasificar (método ausente o '
                        'desconocido): no cuentan en los totales y la '
                        'caja no cuadra hasta regularizarlos.',
                        style: AppTexto.metadato.copyWith(color: AppColores.error),
                      ),
                    // DIN2-3-19 (1.49): transferencias
                    // rechazadas dentro de la foto — el
                    // total las incluye (la marca es
                    // control, no contabilidad) y se avisa.
                    if (foto.transferenciasRechazadas > 0)
                      Text(
                        '${foto.transferenciasRechazadas} transferencia(s) '
                        'de hoy están marcadas RECHAZADAS en '
                        'Conciliación (el dinero no llegó al banco) y '
                        'aun así cuentan en el total de transferencias: '
                        'si no van a entrar, anula el pago para '
                        'sacarlas de la caja.',
                        style: AppTexto.metadato.copyWith(color: AppColores.error),
                      ),
                    // DIN2-3-04 (1.49): movimientos sin
                    // identificador — se conservan (nunca
                    // se borra dinero por no poder
                    // deduplicarlo), pero la foto no se
                    // afirma como exacta.
                    if (foto.tieneMovimientosSinUuid)
                      Text(
                        'Hay movimientos sin identificador: no se '
                        'pudieron contrastar contra un posible '
                        'duplicado, así que esta foto no se afirma '
                        'como exacta.',
                        style: AppTexto.metadato.copyWith(color: AppColores.error),
                      ),
                    // DIN2-3-02 (1.49): la valoración con
                    // tarifa vigente se declara — el total
                    // de esas ops es el de hoy, no
                    // necesariamente el cobrado.
                    if (foto.opsConPrecioVigente > 0)
                      Text(
                        '${foto.opsConPrecioVigente} operación(es) en cola '
                        'valoradas con la tarifa de hoy (su registro no '
                        'trae el importe cobrado): si la tarifa cambió, '
                        'su cifra puede diferir de lo cobrado.',
                        style: AppTexto.metadato.copyWith(color: AppColores.error),
                      ),
                    for (final m in movs.take(30))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(m.descripcion),
                        subtitle: Text(
                            '${m.metodo == 'transferencia' ? 'Transferencia' : 'Efectivo'}'
                            '${m.origen == OrigenMovimientoCajaDia.cola ? ' · en cola' : ''}'),
                        trailing: Text(
                          '${fmtMonto(m.monto)} ${m.moneda}',
                          style: AppTexto.cifraFila,
                        ),
                      ),
                    if (movs.length > 30)
                      Text(
                        '… y ${movs.length - 30} movimientos más.',
                        style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(ctx)),
                      ),
                  ],
                );
              }),
            ],
          ]),
          seccionAdmin(
              context,
              Icons.outbox_rounded,
              // 1.38 (DES-NE-04): el título tampoco anuncia
              // un «(0 CUP)» en cero.
              totalPend > 0
                  ? 'Pendiente a entregar (${fmtMonto(totalPend)} CUP)'
                  : 'Pendiente a entregar',
              [
                if (pend.isEmpty &&
                    (sinAplicar.isNotEmpty || sinAplicarUsd.isNotEmpty))
                  // P-GES-17 (1.48): con «Recogido sin aplicar»
                  // en CUP o USD NO hay titular de éxito: panel
                  // de aviso con salida al Arqueo.
                  EstadoVacio(
                    icono: Icons.warning_amber_rounded,
                    titulo: 'Hay recogido sin aplicar: no está '
                        'todo cuadrado.',
                    textoAccion: 'Ir al Arqueo',
                    onAccion: () =>
                        _irYActualizar(const ArqueoScreen()),
                    sinMarco: true,
                  ),
                if (pend.isEmpty &&
                    sinAplicar.isEmpty &&
                    sinAplicarUsd.isEmpty)
                  // 1.36 H-B3 (136-823): el vacío con la
                  // primitiva de la casa y su acción.
                  EstadoVacio(
                    icono: Icons.done_all_rounded,
                    titulo: 'Nada pendiente. Todo cuadrado.',
                    textoAccion: 'Abrir arqueo',
                    onAccion: () =>
                        _irYActualizar(const ArqueoScreen()),
                    sinMarco: true,
                  ),
                if (widget.onRegistrarRecogidaGeneral != null)
                  // Recogida sin pendiente (campo 2026-11-20):
                  // «todo cuadrado» no puede ser un callejón
                  // sin salida — si un entrenador entregó
                  // dinero en mano sin deber nada, la
                  // recogida se registra desde aquí con el
                  // selector de roster (anticipada).
                  // 1.39 (Argón H-06): la puerta general vive
                  // SIEMPRE, no solo con la lista vacía — el
                  // entrenador en cero no tiene tarjeta en la
                  // lista, y si la puerta solo nacía sin
                  // pendientes, quedaba inalcanzable desde
                  // «Caja de hoy» en cuanto OTRO entrenador
                  // tuviera pendiente (en el pilar Negocio
                  // la puerta está siempre). No duplica la
                  // recogida de cada fila: aquella registra
                  // para ESE entrenador con su monto; esta
                  // abre el selector de roster completo.
                  Padding(
                    padding:
                        const EdgeInsets.only(top: AppEspacio.sm),
                    child: BotonSecundario(
                      texto: 'Registrar recogida…',
                      icono: Icons.handshake_rounded,
                      onPressed: _registrarGeneralYActualizar,
                    ),
                  ),
                // F2D-26 (081-09): mientras una acción de
                // cobro corre, la pantalla lo dice.
                if (_operandoCobros)
                  const Padding(
                    padding: EdgeInsets.only(top: AppEspacio.sm),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColores.naranja),
                        ),
                        SizedBox(width: AppEspacio.sm),
                        Text('Aplicando…'),
                      ],
                    ),
                  ),
                for (final t in pendPositivos) ...[
                  ListTile(
                    dense: true,
                    title: Text('${t['nombre']}'),
                    subtitle: Text(
                        '${t['n']} '
                        '${t['n'] == 1 ? 'movimiento' : 'movimientos'} '
                        '— ${fmtMonto(t['total'])} CUP'),
                    onTap: () => _irYActualizar(DetallePendienteScreen(
                        // A10-13·g: cast seguro, como los
                        // `as int?` de las acciones de la fila.
                        trainerId: (t['id'] as num?)?.toInt() ?? 0,
                        nombre: '${t['nombre']}')),
                  ),
                  // SL-9 (G09-11): las acciones de efectivo se
                  // confirman con la forma de la casa (la de
                  // «Liquidar» del Arqueo y las demás
                  // confirmaciones de cobro: BotonPrimario, con
                  // BotonSecundario para la alternativa), no con
                  // botones de texto sueltos. La acción y su
                  // resultado no cambian.
                  Row(
                    children: [
                      Expanded(
                        child: BotonSecundario(
                          // F2D-26 (081-08/081-10): el monto
                          // vive UNA vez (el subtítulo de la
                          // fila); el botón nombra a la PERSONA
                          // y se distingue de la puerta general
                          // «Registrar recogida…».
                          texto: 'Recogida de ${t['nombre']}',
                          icono: Icons.handshake_rounded,
                          onPressed: () => _registrarYActualizar(
                              trainerId: t['id'] as int?,
                              nombre: '${t['nombre']}',
                              pendiente:
                                  (t['total'] as num?)?.toDouble() ?? 0),
                        ),
                      ),
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(
                        // F2D-26 (081-06): un solo
                        // BotonPrimario por pantalla — el de
                        // «Confirmar todo»; el de cada
                        // entrenador baja a secundario.
                        child: BotonSecundario(
                          texto: 'Confirmar entrega',
                          icono: Icons.done_rounded,
                          onPressed: () => _confirmarYActualizar(
                              trainerId: t['id'] as int?,
                              nombre: '${t['nombre']}'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppEspacio.sm),
                ],
                if (pendPositivos.isNotEmpty)
                  BotonPrimario(
                    // P-GES-07 (1.48): «Confirmar todo» también
                    // nombra su importe total ANTES de tocarlo
                    // (las tarjetas por entrenador ya llevaban
                    // el suyo desde 136-823; el total no).
                    // A10-14·g: el importe es totalPend — SOLO
                    // positivos, el mismo del título; antes
                    // sumaba también los negativos (neteados)
                    // y el botón confirmaba otra cifra de la
                    // que anunciaba la sección.
                    texto: 'Confirmar todo · '
                        '${fmtMonto(totalPend)} CUP',
                    icono: Icons.done_all_rounded,
                    onPressed: () =>
                        _confirmarYActualizar(nombre: 'todos'),
                  ),
                // A10-14·g: los saldos NEGATIVOS se muestran
                // APARTE como ajustes — no son entregas, no
                // llevan botón de confirmar/recoger y no
                // netean el total de arriba.
                if (pendNegativos.isNotEmpty) ...[
                  const Divider(),
                  Text('Ajustes (saldos negativos)',
                      style: AppTexto.etiqueta),
                  const SizedBox(height: 4),
                  for (final t in pendNegativos)
                    filaAdmin(
                        context,
                        Icons.tune_rounded,
                        '${t['nombre']}',
                        'Ajuste: '
                            '${fmtMonto((t['total'] as num?)?.toDouble() ?? 0)} CUP '
                            '— se regulariza en el Arqueo, no es una entrega.'),
                ],
                // ARGON-138 P3-A1: lo ya recogido en mano y
                // aún sin aplicar se nombra con su monto
                // dentro de la misma sección — con la
                // lista de pendientes vacía, «Todo
                // cuadrado» ya no es la única foto.
                if (sinAplicar.isNotEmpty) ...[
                  const Divider(),
                  for (final x in sinAplicar)
                    filaAdmin(
                        context,
                        Icons.handshake_rounded,
                        x.nombre,
                        'Recogido sin aplicar: '
                            '${fmtMonto(x.monto)} CUP'),
                  // F2D-26 (081-12): «Recogido sin aplicar»
                  // con TOTAL propio, como el pendiente.
                  filaAdmin(
                      context,
                      Icons.summarize_rounded,
                      'Total recogido sin aplicar',
                      '${fmtMonto(sinAplicar.fold<double>(0, (s, x) => s + x.monto))} CUP',
                      negrita: true),
                ],
                // 1.38 (recogida USD): las filas USD, con su
                // moneda — nunca sumadas a las CUP.
                if (sinAplicarUsd.isNotEmpty) ...[
                  if (sinAplicar.isEmpty) const Divider(),
                  for (final x in sinAplicarUsd)
                    filaAdmin(
                        context,
                        Icons.handshake_rounded,
                        x.nombre,
                        'Recogido sin aplicar: '
                            '${fmtMonto(x.monto)} USD'),
                ],
              ]),
          // DES-NE-09 (aprobada por Jc 2026-11-21): las
          // cuatro secciones-puerta de Cobros (párrafo +
          // botón a ancho completo cada una) pasan a la
          // anatomía común de fila-destino — icono, título,
          // detalle de una línea y chevron — en una sola
          // tarjeta con divisores. Los textos se conservan.
          Tarjeta(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                FilaModuloPanel(
                  dato: const DatoModuloPanel(
                    icono: Icons.point_of_sale_rounded,
                    tinte: AppColores.naranja,
                    titulo: 'Arqueo del día',
                    estado: 'Liquida el pendiente de cada '
                        'entrenador con monto esperado vs '
                        'entregado. Las parciales dejan saldo '
                        'de arrastre.',
                    badge: null,
                  ),
                  onTap: () =>
                      _irYActualizar(const ArqueoScreen()),
                ),
                const Divider(height: 1),
                FilaModuloPanel(
                  dato: const DatoModuloPanel(
                    icono: Icons.payments_rounded,
                    tinte: AppColores.naranja,
                    titulo: 'Nómina del mes',
                    // 1.41 (G41, A1): fuera el «Solo
                    // lectura» — era falso: desde Nómina se
                    // liquida, se registran adelantos y se
                    // agregan bonos. El texto dice lo que la
                    // pantalla hace.
                    estado: 'Proyección, liquidación y foto '
                        'del mes por entrenador: base, bonos, '
                        'comisión, adelantos y deuda.',
                    badge: null,
                  ),
                  onTap: () =>
                      _irYActualizar(const NominaScreen()),
                ),
                const Divider(height: 1),
                FilaModuloPanel(
                  dato: const DatoModuloPanel(
                    icono: Icons.receipt_long_rounded,
                    tinte: AppColores.naranja,
                    titulo: 'Historial de liquidaciones',
                    // 1.41 (G41, A2): la puerta del Panel —
                    // el historial no queda huérfano al
                    // salir del Paso 3 del cierre: vive aquí
                    // y en el mes congelado de Nómina.
                    estado: 'Las nóminas ya liquidadas, mes '
                        'a mes, con su foto y su acuse.',
                    badge: null,
                  ),
                  onTap: () => _irYActualizar(
                      const LiquidacionesHistorialScreen()),
                ),
                const Divider(height: 1),
                FilaModuloPanel(
                  dato: const DatoModuloPanel(
                    icono: Icons.account_balance_wallet_rounded,
                    tinte: AppColores.naranja,
                    titulo: 'Vencidos por cobrar',
                    estado: 'Clientes vencidos ordenados por '
                        'monto adeudado. El dinero dormido, '
                        'visible.',
                    badge: null,
                  ),
                  onTap: () =>
                      _irYActualizar(const PorCobrarScreen()),
                ),
                const Divider(height: 1),
                FilaModuloPanel(
                  dato: const DatoModuloPanel(
                    icono: Icons.history_rounded,
                    tinte: AppColores.naranja,
                    titulo: 'Historial por entrenador',
                    estado: 'Cobrado, pagos e inscripciones '
                        'del mes por entrenador.',
                    badge: null,
                  ),
                  onTap: () => _irYActualizar(
                      const HistorialEntrenadorScreen()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// -- E · Ajustes -------------------------------------------------------------
class SeccionAjustesScreen extends StatefulWidget {
  final List<TipoPago> Function() getTipos;
  final void Function(TipoPago, bool) onToggleTipo;
  final Future<void> Function(TipoPago) onEditarTipo;
  final Future<void> Function(TipoPago) onEliminarTipo;
  final Future<void> Function() onAgregarTipo;
  final Future<void> Function() onGuardarTipos;
  // 1.36 H-C2 (136-824): los campos montos/clavesMonto/
  // onGuardarMontos se fueron: la sección 'precios' dejó
  // de existir en esta pantalla en 1.25 (T99, la lista
  // única vive en el Centro de Precios de admin.dart) y
  // ningún llamador pasa ya 'precios'. Campos muertos
  // fuera.
  // v1.2.4: datos bancarios
  final Map<String, TextEditingController> bancarios;
  final Future<void> Function() onGuardarBancarios;
  final bool Function(String) esTipoFijo;
  // v1.3.9: filtrar por sección ('tipos', 'bancarios', null=todas)
  final String? seccion;

  const SeccionAjustesScreen({
    super.key,
    required this.getTipos,
    required this.onToggleTipo,
    required this.onEditarTipo,
    required this.onEliminarTipo,
    required this.onAgregarTipo,
    required this.onGuardarTipos,
    required this.bancarios,
    required this.onGuardarBancarios,
    required this.esTipoFijo,
    this.seccion,
  });

  @override
  State<SeccionAjustesScreen> createState() => _SeccionAjustesScreenState();
}

class _SeccionAjustesScreenState extends State<SeccionAjustesScreen> {
  void _toggleYActualizar(TipoPago t, bool v) {
    widget.onToggleTipo(t, v);
    setState(() {});
  }

  Future<void> _editarYActualizar(TipoPago t) async {
    await widget.onEditarTipo(t);
    if (mounted) setState(() {});
  }

  Future<void> _eliminarYActualizar(TipoPago t) async {
    await widget.onEliminarTipo(t);
    if (mounted) setState(() {});
  }

  Future<void> _agregarYActualizar() async {
    await widget.onAgregarTipo();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tipos = widget.getTipos();
    return Scaffold(
      appBar: appBarIron(
        widget.seccion == 'bancarios' ? 'Datos bancarios' : widget.seccion == 'tipos' ? 'Tipos de pago' : 'Ajustes',
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          if (widget.seccion == null || widget.seccion == 'tipos')
            seccionAdmin(context, Icons.payments_rounded, 'Tipos de pago', [
            for (final t in tipos)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(t.nombre,
                    style: AppTexto.cuerpo.copyWith(color: t.activo
                            ? null
                            : AppColores.textoSecundario(context))),
                subtitle: Text(
                    // P-GES-18 (1.48): el estado del tipo se dice
                    // con PALABRA, no solo con el interruptor.
                    '${t.activo ? 'Activo' : 'Inactivo'} · '
                    '${fmtMonto(t.monto)} CUP · ${t.dias} días'
                    '${t.soloMenores ? ' · solo menores' : ''}',
                    // 1.36 H-B3 (136-825): la fila inactiva
                    // atenúa TAMBIÉN el subtítulo.
                    style: AppTexto.metadato.copyWith(
                        color: t.activo
                            ? null
                            : AppColores.textoSecundario(context))),
                // F2D-26 (081-16/081-17): el trailing ya no
                // apila interruptor + editar + eliminar
                // (~148 dp que ahogaban el importe): quedan
                // el interruptor y un menú donde eliminar se
                // LEE como acción con consecuencia, no como
                // un icono rojo junto al de editar.
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: t.activo,
                      onChanged: (v) => _toggleYActualizar(t, v),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Acciones del tipo',
                      icon: const Icon(Icons.more_vert_rounded),
                      onSelected: (v) {
                        if (v == 'editar') _editarYActualizar(t);
                        if (v == 'eliminar') _eliminarYActualizar(t);
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'editar',
                          child: Text('Editar tipo'),
                        ),
                        if (!widget.esTipoFijo(t.id))
                          const PopupMenuItem(
                            value: 'eliminar',
                            child: Text('Eliminar tipo…'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            // F2D-26 (081-19): sin tipos, la sección lo
            // dice con el vacío del sistema, como Cobros y
            // Gastos.
            if (tipos.isEmpty)
              const EstadoVacio(
                icono: Icons.payments_rounded,
                titulo: 'Sin tipos de pago',
                subtitulo:
                    'Agrega el primer tipo para poder cobrarlo.',
              ),
            const SizedBox(height: 4),
            BotonSecundario(
              texto: 'Agregar tipo de pago',
              icono: Icons.add_rounded,
              onPressed: _agregarYActualizar,
            ),
            const SizedBox(height: 8),
            BotonPrimario(
              texto: 'Guardar tipos de pago',
              icono: Icons.save_rounded,
              onPressed: widget.onGuardarTipos,
            ),
          ]),
          // 1.25 T99: la sección «Otros precios» se eliminó
          // de esta pantalla: duplicaba las claves de
          // «Precios por método» (la lista única del Centro
          // de Precios, con la tasa USD incluida).
          // v1.2.4: datos bancarios para transferencias
          if (widget.seccion == null || widget.seccion == 'bancarios')
            seccionAdmin(context, Icons.account_balance_rounded, 'Datos bancarios', [
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: CampoTexto(
                controller: widget.bancarios['tarjeta_bandec'],
                etiqueta: 'Tarjeta BANDEC',
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: CampoTexto(
                controller: widget.bancarios['tarjeta_bpa'],
                etiqueta: 'Tarjeta BPA',
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: CampoTexto(
                controller: widget.bancarios['movil_confirmacion'],
                etiqueta: 'Móvil confirmación',
                teclado: TextInputType.phone,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: CampoTexto(
                controller: widget.bancarios['titular'],
                etiqueta: 'Titular de la cuenta',
              ),
            ),
            BotonPrimario(
              texto: 'Guardar datos bancarios',
              icono: Icons.save_rounded,
              onPressed: widget.onGuardarBancarios,
            ),
          ]),
          // v1.8.0 (decisión de Jc): la tarjeta «Usuarios APK /
          // Gestionar usuarios» salió de esta sección — aquí ya no
          // tenía sentido. La pantalla sigue viva desde Control de
          // Acceso (control_acceso.dart).
        ],
      ),
    );
  }
}

// -- F · Gastos --------------------------------------------------------------
class SeccionGastosScreen extends StatefulWidget {
  final List<Map<String, dynamic>> Function() getGastos;
  // 1.45 (GASTOS-AVISO-RENTA b): el aviso de un fijo
  // puede pedir la categoría preseleccionada en el
  // diálogo (su «Registrar» abre ya en su categoría).
  final Future<void> Function({String? categoriaInicial}) onAgregarGasto;

  /// 1.36 H-B2 (136-683): recarga por gesto opcional (la
  /// aporta la pantalla que envuelve la sección).
  final Future<void> Function()? onRecargar;

  const SeccionGastosScreen({
    super.key,
    required this.getGastos,
    required this.onAgregarGasto,
    this.onRecargar,
  });

  @override
  State<SeccionGastosScreen> createState() => _SeccionGastosScreenState();
}

class _SeccionGastosScreenState extends State<SeccionGastosScreen> {
  // H-01 (Argón 1.27): candado anti doble-toque —
  // esta es la superficie que recibe los toques (el
  // botón permanente «Agregar gasto» y los «Registrar»
  // de los avisos de fijos): check-and-set síncrono
  // antes del primer await, patrón _operacionEnCurso
  // de admin.dart. (1.45: la acción del estado vacío
  // desapareció con GASTOS-BOTON-DUP.)
  bool _operando = false;

  // 1.44 (G-02): la pantalla se ve POR MES (antes sumaba
  // TODA la historia y cortaba a 10 filas: el «total» no
  // era de ningún periodo y los meses viejos eran
  // inalcanzables).
  late DateTime _mes;
  // 1.44 (G-08): buscador por concepto, nota y categoría
  // sobre TODO el historial cargado.
  final _busquedaCtrl = TextEditingController();
  String _busqueda = '';

  // 1.49 (A10-02·g): índice de búsqueda memorizado por
  // IDENTIDAD de la lista de gastos — mientras el historial
  // no se recargue (misma lista), teclear no vuelve a pasar
  // concepto/nota/categoría de CADA gasto a minúsculas: se
  // calcula una vez y cada tecla solo hace los contains.
  // Si la lista cambia (otra instancia), el índice se
  // rehace entero: nunca se sirve un texto viejo.
  List<Map<String, dynamic>>? _indiceFuente;
  List<({Map<String, dynamic> g, String c, String n, String cat})>?
      _indiceBusqueda;

  List<({Map<String, dynamic> g, String c, String n, String cat})>
      _indiceDe(List<Map<String, dynamic>> gastos) {
    if (!identical(gastos, _indiceFuente) || _indiceBusqueda == null) {
      _indiceFuente = gastos;
      _indiceBusqueda = [
        for (final g in gastos)
          (
            g: g,
            c: '${g['concepto'] ?? ''}'.toLowerCase(),
            n: '${g['nota'] ?? ''}'.toLowerCase(),
            cat: '${g['categoria'] ?? ''}'.toLowerCase(),
          ),
      ];
    }
    return _indiceBusqueda!;
  }

  @override
  void initState() {
    super.initState();
    final hoy = ahoraHabana();
    _mes = DateTime(hoy.year, hoy.month);
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  String get _prefMes =>
      '${_mes.year.toString().padLeft(4, '0')}-'
      '${_mes.month.toString().padLeft(2, '0')}';

  bool get _esMesActual {
    final hoy = ahoraHabana();
    return _mes.year == hoy.year && _mes.month == hoy.month;
  }

  Future<void> _agregarYActualizar({String? categoriaInicial}) async {
    if (_operando) return;
    _operando = true;
    // 1.36 H-B3 (136-826): el candado se VE — los botones
    // pasan a «Registrando…» deshabilitados mientras corre.
    if (mounted) setState(() {});
    try {
      await widget.onAgregarGasto(categoriaInicial: categoriaInicial);
      if (mounted) setState(() {});
    } catch (e) {
      // A10-16·g + ADJ-150-11: captura + aviso; el gasto no
      // se da por registrado.
      AppLog.error('admin', 'agregar_gasto_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar la operación. Revisa los gastos antes de reintentar.',
            significado: SignificadoChip.error);
      }
    } finally {
      _operando = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _trasEditar() async {
    if (widget.onRecargar != null) await widget.onRecargar!();
    if (mounted) setState(() {});
  }

  /// 1.44 (G-04): tocar una fila abre su hoja — editar
  /// (si ya sincronizó y no está anulada) y anular (solo
  /// dueño). Un gasto aún pendiente de sincronizar no
  /// tiene id del servidor: la hoja lo dice, sin acciones
  /// falsas.
  Future<void> _abrirGasto(Map<String, dynamic> g) async {
    // A10-17·g (SOL): la hoja del gasto corre con el
    // candado _operando de la sección, como el alta de
    // gasto — sin él, abrir la hoja (editar/anular) no
    // competía con las acciones en curso. La bandera se
    // libera al cerrar la hoja.
    if (_operando) return;
    _operando = true;
    if (mounted) setState(() {});
    try {
      final id = (g['id'] as num?)?.toInt() ?? 0;
      final anulado = g['anulado'] == true;
      final esDueno = AuthService().isOwner;
      await showHojaIron<void>(
        context,
        titulo: '${g['concepto'] ?? 'Gasto'}',
        icono: Icons.receipt_long_rounded,
        cuerpo: Builder(
          builder: (ctxHoja) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // F2D-27 (081-28): el monto manda en la hoja —
              // su propia línea con la cifra de la casa; fecha,
              // categoría y método debajo.
              Text(
                '${fmtMonto(g['monto'])} CUP',
                style: AppTexto.cifraFila,
              ),
              Text(
                '${fmtFecha(g['fecha'] as String?)} · '
                '${g['categoria'] ?? 'Otros'} · '
                '${g['metodo'] == 'transferencia' ? 'Transferencia' : 'Efectivo'}',
                style: AppTexto.secundario,
              ),
              if ((g['nota'] as String?)?.isNotEmpty ?? false)
                Text('«${g['nota']}»', style: AppTexto.secundario),
              if (anulado)
                Text(
                  'Anulado${(g['anulado_motivo'] as String?)?.isNotEmpty ?? false ? ': ${g['anulado_motivo']}' : ''}',
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.error),
                ),
              if (id <= 0)
                const Text(
                  'Aún no se ha sincronizado: cuando suba, '
                  'podrás editarlo o anularlo.',
                  style: AppTexto.secundario,
                ),
              // F2D-27 (081-28): sin acciones no queda el
              // hueco muerto final de la hoja.
              if (id > 0 && !anulado)
                const SizedBox(height: AppEspacio.md),
              if (id > 0 && !anulado) ...[
                BotonSecundario(
                  texto: 'Editar gasto',
                  icono: Icons.edit_rounded,
                  onPressed: () async {
                    Navigator.of(ctxHoja).pop();
                    if (await editarGastoFlow(context, g)) {
                      await _trasEditar();
                    }
                  },
                ),
                if (esDueno) ...[
                  const SizedBox(height: AppEspacio.sm),
                  BotonSecundario(
                    texto: 'Anular gasto',
                    icono: Icons.block_rounded,
                    onPressed: () async {
                      Navigator.of(ctxHoja).pop();
                      if (await anularGastoFlow(context, g)) {
                        await _trasEditar();
                      }
                    },
                  ),
                ],
              ],
            ],
          ),
        ),
      );
    } finally {
      _operando = false;
      if (mounted) setState(() {});
    }
  }

  /// 1.44 (G-05): los fijos del mes en curso que aún no
  /// se han registrado. El aviso PROPONE registrarlos a
  /// un toque — jamás los registra solo: si un mes no
  /// hubo renta, un gasto fantasma sería peor que el
  /// hueco.
  /// 1.45 (GASTOS-FIJO-LINEAS): la recarga de líneas
  /// SALE de los fijos recordados (caza de Jc: «eso no
  /// tiene que ver con el gym») — queda solo la renta.
  /// La categoría «Recargas» sigue en la lista cerrada
  /// del diálogo para un gasto suelto; lo que muere es
  /// el recordatorio mensual.
  List<({String categoria, String texto})> _fijosFaltantes(
      List<Map<String, dynamic>> delMes) {
    // F2D-27 (081-24): buscar no esconde el aviso de la
    // renta — se conserva también con la búsqueda activa.
    if (!_esMesActual) return const [];
    bool hay(String cat) => delMes.any(
        (g) => g['categoria'] == cat && !esGastoAnulado(g));
    return [
      if (!hay('Renta'))
        (categoria: 'Renta', texto: 'Falta registrar la renta de este mes'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final gastos = widget.getGastos();
    final buscando = _busqueda.trim().isNotEmpty;
    final delMes = [
      for (final g in gastos)
        if ('${g['fecha'] ?? ''}'.startsWith(_prefMes)) g,
    ];
    final q = _busqueda.trim().toLowerCase();
    final visibles = buscando
        ? [
            for (final e in _indiceDe(gastos))
              if (e.c.contains(q) || e.n.contains(q) || e.cat.contains(q))
                e.g,
          ]
        : delMes;
    // 1.50 (A3b-27): el totalizador usa el predicado
    // CANÓNICO esGastoAnulado (1/true/'1') — con el chequeo
    // crudo `== true`, un anulado guardado como 1 contaba
    // en el total de esta pantalla y no en gastosDe/
    // gastosDelMes: la lista no cuadraba con los totales.
    // El filtro vive AQUÍ, en el consumidor que totaliza;
    // la lista compartida (gastosTodos) sigue mostrando
    // los anulados tachados a propósito.
    final totalMes = delMes.fold<double>(
        0,
        (a, g) =>
            a +
            (esGastoAnulado(g)
                ? 0
                : ((g['monto'] as num?)?.toDouble() ?? 0)));
    // P-GES-18 (1.48): el total se calcula sobre lo MOSTRADO
    // también al buscar (antes la búsqueda dejaba la pantalla
    // sin total y el del mes seguía siendo el titular).
    final totalVisibles = visibles.fold<double>(
        0,
        (a, g) =>
            a +
            (esGastoAnulado(g)
                ? 0
                : ((g['monto'] as num?)?.toDouble() ?? 0)));
    final fijos = _fijosFaltantes(delMes);
    final lista = ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          // 1.44 (G-08): buscador de la pantalla.
          TextField(
            controller: _busquedaCtrl,
            decoration: InputDecoration(
              hintText: 'Buscar por concepto, nota o categoría',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: _busqueda.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      tooltip: 'Limpiar búsqueda',
                      onPressed: () => setState(() {
                        _busqueda = '';
                        _busquedaCtrl.clear();
                      }),
                    ),
            ),
            onChanged: (v) => setState(() => _busqueda = v),
          ),
          const SizedBox(height: AppEspacio.md),
          // 1.44 (G-02): cabecera del mes con navegación
          // (nunca al futuro) y su nombre.
          // F2D-27 (081-24): la navegación de mes se queda
          // también al buscar — no desaparece sin aviso.
          Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded),
                  tooltip: 'Mes anterior',
                  onPressed: () => setState(
                      () => _mes = DateTime(_mes.year, _mes.month - 1)),
                ),
                Expanded(
                  child: Text(
                    nombreMesDePref(_prefMes),
                    textAlign: TextAlign.center,
                    style: AppTexto.subtitulo,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded),
                  tooltip: 'Mes siguiente',
                  onPressed: _esMesActual
                      ? null
                      : () => setState(() =>
                          _mes = DateTime(_mes.year, _mes.month + 1)),
                ),
              ],
            ),
          seccionAdmin(
              context,
              Icons.receipt_long_rounded,
              buscando
                  ? 'Resultados de la búsqueda'
                  // F2D-27 (081-23): el mes se dice UNA vez
                  // (la fila de navegación); la sección no
                  // lo repite en su título.
                  : 'Gastos del mes', [
            if (visibles.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${visibles.length} gasto${visibles.length == 1 ? '' : 's'}'
                        '${buscando ? ' en la búsqueda' : ''}',
                        style: AppTexto.secundario,
                      ),
                    ),
                    Text(
                      '${fmtMonto(buscando ? totalVisibles : totalMes)} CUP',
                      style: AppTexto.cifraFila,
                    ),
                  ],
                ),
              ),
            ],
            // 1.44 (G-05): avisos de fijos sin registrar,
            // cada uno con su registro a un toque (que
            // abre el diálogo normal: nada se asienta
            // sin que el dueño lo confirme).
            for (final f in fijos)
              ListTile(
                dense: true,
                leading: Icon(Icons.warning_amber_rounded,
                    color: AppColores.alertaOscuro),
                title: Text(f.texto),
                trailing: TextButton(
                  // 1.45 (GASTOS-AVISO-RENTA b): el
                  // «Registrar» de cada aviso abre el
                  // diálogo con SU categoría ya elegida.
                  onPressed: () =>
                      _agregarYActualizar(categoriaInicial: f.categoria),
                  child: const Text('Registrar'),
                ),
              ),
            if (visibles.isEmpty)
              // 1.45 (GASTOS-BOTON-DUP): el estado vacío
              // explica y NO actúa — la única vía de
              // crear es el botón permanente «Agregar
              // gasto» de abajo (regla de familia: así
              // lo hacen Categorías de suplemento y el
              // historial de Arqueo). Antes el vacío
              // traía su propio «Registrar gasto» y con
              // historial de otros meses se pintaban
              // DOS botones para el mismo diálogo.
              EstadoVacio(
                icono: Icons.receipt_long_rounded,
                titulo: buscando
                    ? 'Sin resultados para «${_busqueda.trim()}»'
                    : 'Sin gastos en este mes',
                subtitulo: buscando
                    ? 'Ningún gasto cargado coincide con eso.'
                    : 'Los gastos del gym (compras, servicios, '
                        'material) se anotan aquí.',
              ),
            for (final g in visibles)
              ListTile(
                dense: true,
                onTap: () => _abrirGasto(g),
                title: Text(
                  '${g['concepto'] ?? '—'}',
                  style: g['anulado'] == true
                      ? const TextStyle(
                          decoration: TextDecoration.lineThrough)
                      : null,
                ),
                subtitle: Text(
                  '${fmtFecha(g['fecha'] as String?)} · '
                  '${g['categoria'] ?? 'Otros'} · '
                  '${g['metodo'] == 'transferencia' ? 'Transferencia' : 'Efectivo'}'
                  '${(g['nota'] as String?)?.isNotEmpty ?? false ? ' · ${g['nota']}' : ''}'
                  '${g['anulado'] == true ? ' · Anulado' : ''}',
                  // F2D-27 (081-27): el anulado se trata
                  // igual en título, monto Y subtítulo.
                  style: g['anulado'] == true
                      ? TextStyle(
                          decoration: TextDecoration.lineThrough,
                          color: AppColores.textoSecundario(context))
                      : null,
                ),
                trailing: Text(
                  '${fmtMonto(g['monto'])} CUP',
                  style: AppTexto.cifraFila.copyWith(
                    decoration: g['anulado'] == true
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
            // 1.45 (GASTOS-BOTON-DUP): el botón de crear
            // es permanente — se pinta SIEMPRE, también
            // con el historial vacío (antes exigía
            // gastos.isNotEmpty y el mes vacío sin
            // historial dejaba la pantalla sin vía de
            // registro que no fuera la del vacío).
            const SizedBox(height: 8),
            BotonSecundario(
              texto: _operando ? 'Registrando…' : 'Agregar gasto',
              icono: Icons.add_rounded,
              onPressed: _operando ? null : _agregarYActualizar,
            ),
          ]),
        ],
      );
    return Scaffold(
      appBar: appBarIron( 'Gastos'),
      // 136-683: gesto de recarga cuando la pantalla lo da.
      body: widget.onRecargar == null
          ? lista
          : RefreshIndicator(
              onRefresh: () async {
                await widget.onRecargar!();
                if (mounted) setState(() {});
              },
              child: lista,
            ),
    );
  }
}

// -- G · Suplementos ----------------------------------------------------------
// 1.25 T121 (F5-23): SeccionSuplementosScreen se eliminó — era
// una pantalla intermedia de solo enlaces; sus destinos son
// tarjetas directas del módulo Suplementos del Panel.

// -- H · Diagnóstico (v1.2.4) --------------------------------------------------
/// Centro de diagnóstico: estado de sincronización, operaciones y entidades.
/// v1.2.4 (Hark): conteos con COUNT(*) (no carga tablas completas),
/// watermark vs server_seq, versión y botón "Copiar informe".
class SeccionDiagnosticoScreen extends StatefulWidget {
  const SeccionDiagnosticoScreen({super.key});

  @override
  State<SeccionDiagnosticoScreen> createState() =>
      _SeccionDiagnosticoScreenState();
}

class _SeccionDiagnosticoScreenState extends State<SeccionDiagnosticoScreen> {
  Map<String, String> _datos = {};
  String? _ultimoError;
  // Módulo 6 (estado único): filas de sync por teléfono, antes en
  // EstadoSyncScreen (F4). Solo se muestran al dueño.
  List<Map<String, dynamic>> _ultimoSync = [];
  // 1.48 F3B-39: el grupo «En orden» del Estado nace
  // PLEGADO a una línea con conteo; esto lo despliega.
  bool _verEnOrdenDiag = false;
  // 1.23 (W5): quién está en turno hoy y la hora del servidor
  // capturada en la última bajada, para clasificar la
  // antigüedad de cada teléfono sin fiarse del reloj local.
  Set<int> _enTurnoHoy = {};
  DateTime? _ahoraServidor;
  // Delta del panel (Bloque 6): telegram_ids EN TURNO sin fila
  // en el espejo (nunca sincronizaron): no pueden quedar
  // invisibles en la sección.
  Set<int> _enTurnoSinFila = {};
  // Módulo 6 (datos visibles): últimos eventos de carga/purga.
  List<Map<String, dynamic>> _eventosCarga = [];
  bool _cargando = true;
  // 1.36 H-B3 (136-808): si la última lectura FALLÓ, los
  // datos en pantalla son los de la lectura anterior y van
  // SELLADOS como «sin verificar» (no se pintan como la
  // foto vigente).
  bool _datosSinVerificar = false;
  // A10-19·g: la lectura de sync por teléfono falló — la
  // sección vacía no es «ningún usuario sincronizó».
  bool _falloSyncTelefono = false;
  // A10-21·g: guardia de generación de la carga, como en
  // Cobros — una carga vieja no pisa la foto nueva.
  final _guardiaDiag = GuardiaGeneracion();

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// 1.23 (W5): fila de un teléfono con su clase de
  /// antigüedad. La edad se mide contra la hora del servidor
  /// capturada en la última bajada (o el instante del
  /// dispositivo si aún no hay ninguna). «Atrasado» (en turno
  /// y pasado del umbral) va en error con icono: es el
  /// teléfono que puede estar operando sin que su trabajo
  /// llegue al servidor. «Inactivo» (>24 h sin turno) va en
  /// alerta. El resto conserva la fila F4 de siempre.
  /// F2D-28 (081-32): la tarjeta «Estado» se ordena por
  /// gravedad y cada fila lleva semáforo icono+palabra —
  /// fuera el muro plano donde un ERROR se veía como un OK.
  /// Las filas a cero no se pintan.
  List<MapEntry<String, String>> _datosOrdenadosDiag() {
    int rango(MapEntry<String, String> e) => gravedadEstadoDiag(e.value);
    final lista =
        _datos.entries.where((e) => e.value.trim() != '0').toList();
    lista.sort((a, b) => rango(a).compareTo(rango(b)));
    return lista;
  }

  Widget _filaEstadoDiag(String etiqueta, String valor) {
    final grave = gravedadEstadoDiag(valor) == 0;
    final sinVerificar = gravedadEstadoDiag(valor) == 1;
    final (IconData icono, Color color) = grave
        ? (Icons.error_rounded, AppColores.error)
        : sinVerificar
            ? (Icons.warning_amber_rounded, AppColores.alerta)
            : (Icons.check_circle_rounded, AppColores.exito);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Row(
        children: [
          Icon(icono, size: 18, color: color),
          const SizedBox(width: AppEspacio.sm),
          Expanded(child: Text(etiqueta)),
          Flexible(
            child: Text(valor,
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: grave || sinVerificar ? color : null)),
          ),
        ],
      ),
    );
  }

  /// 1.48 F3B-39: el Estado por GRAVEDAD — «Requiere
  /// atención» expandido y ordenado, «Revisar» solo si hay
  /// elementos y «En orden» PLEGADO a una línea con conteo
  /// (tocarla lo despliega). La clasificación es la común
  /// de [agruparPorGravedad].
  List<Widget> _estadoPorGravedad() {
    final grupos = agruparPorGravedad(
      _datosOrdenadosDiag(),
      (e) => gravedadDeValorDiagnostico(e.value),
    );
    Widget cabecera(String texto, Color color) => Padding(
          padding: const EdgeInsets.only(
              top: AppEspacio.sm, bottom: AppEspacio.xs),
          child: Text(texto,
              style: AppTexto.etiqueta.copyWith(color: color)),
        );
    final enOrden = grupos[GravedadAdmin.enOrden]!;
    return [
      if (grupos[GravedadAdmin.atencion]!.isNotEmpty) ...[
        cabecera('Requiere atención', AppColores.error),
        for (final e in grupos[GravedadAdmin.atencion]!)
          _filaEstadoDiag(e.key, e.value),
      ],
      if (grupos[GravedadAdmin.revisar]!.isNotEmpty) ...[
        cabecera('Revisar', AppColores.alerta),
        for (final e in grupos[GravedadAdmin.revisar]!)
          _filaEstadoDiag(e.key, e.value),
      ],
      if (enOrden.isNotEmpty) ...[
        InkWell(
          onTap: () =>
              setState(() => _verEnOrdenDiag = !_verEnOrdenDiag),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(vertical: AppEspacio.xs),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded,
                    size: 18, color: AppColores.exito),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                      'En orden · ${enOrden.length} '
                      '${enOrden.length == 1 ? 'comprobación' : 'comprobaciones'}',
                      style: AppTexto.cuerpo),
                ),
                Icon(
                  _verEnOrdenDiag
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: AppColores.textoSecundario(context),
                ),
              ],
            ),
          ),
        ),
        if (_verEnOrdenDiag)
          for (final e in enOrden) _filaEstadoDiag(e.key, e.value),
      ],
    ];
  }

  /// F2D-28 (081-35): «Teléfonos con sync vieja» lista SOLO
  /// los viejos, con lo grave (atrasado en turno) primero.
  List<Map<String, dynamic>> _telefonosViejosOrdenados() {
    int rango(Map<String, dynamic> f) {
      final tid = LocalDb.normalizarTelegramId(f['telegram_user_id']);
      final e = clasificarSyncTelefono(
        ultimoSyncAt: f['ultimo_sync_at'] as String?,
        ahoraServidorUtc: _ahoraServidor,
        enTurno: tid != null && _enTurnoHoy.contains(tid),
      );
      return switch (e) {
        EstadoSyncTelefono.atrasado => 0,
        EstadoSyncTelefono.sinRegistro => 1,
        // 1.51 (A1-24·d): el registro corrupto entra en la
        // lista de atención con el rango de los «sin registro
        // válido» — no queda invisible ni disfrazado.
        EstadoSyncTelefono.registroInvalido => 1,
        EstadoSyncTelefono.inactivo => 2,
        EstadoSyncTelefono.sinVerificar => 3,
        EstadoSyncTelefono.alDia => 4,
      };
    }

    final lista = _ultimoSync.where((f) => rango(f) < 4).toList();
    lista.sort((a, b) => rango(a).compareTo(rango(b)));
    return lista;
  }

  Widget _filaTelefonoSync(Map<String, dynamic> f) {
    final tid = LocalDb.normalizarTelegramId(f['telegram_user_id']);
    final estado = clasificarSyncTelefono(
      ultimoSyncAt: f['ultimo_sync_at'] as String?,
      ahoraServidorUtc: _ahoraServidor, // 1.28 M1-A11/F8: sin hora del servidor, sinVerificar (no reloj del dispositivo)
      enTurno: tid != null && _enTurnoHoy.contains(tid),
    );
    // 1.36 H-C2 (136-827): la etiqueta usa LA MISMA
    // hora de referencia que la clasificación (la del
    // servidor): con el reloj del dispositivo, un
    // teléfono podía pintarse «hace 2 h» y clasificarse
    // atrasado a la vez.
    final etiqueta =
        etiquetaUltimoSync(f, _ahoraServidor ?? ahoraHabana());
    final (Color? color, IconData? icono, String sufijo) =
        switch (estado) {
      EstadoSyncTelefono.atrasado => (
          AppColores.error,
          Icons.warning_amber_rounded,
          ' · atrasado en turno'
        ),
      EstadoSyncTelefono.inactivo => (
          AppColores.alerta,
          Icons.schedule_rounded,
          ' · inactivo'
        ),
      // 1.51 (A1-24·d): pintado propio del registro corrupto
      // (la etiqueta ya dice «Registro no válido»: aquí solo
      // el color y el icono de atención, sin sufijo duplicado).
      EstadoSyncTelefono.registroInvalido => (
          AppColores.alerta,
          Icons.error_outline_rounded,
          ''
        ),
      _ => (null, null, ''),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Row(
        children: [
          if (icono != null) ...[
            Icon(icono, size: 18, color: color),
            const SizedBox(width: AppEspacio.xs),
          ],
          Expanded(
            child: Text('${f['nombre']}',
                style: AppTexto.cuerpo.copyWith(color: color)),
          ),
          Text('$etiqueta$sufijo',
              style:
                  AppTexto.secundario.copyWith(color: color)),
        ],
      ),
    );
  }

  Future<void> _cargar() async {
    final gen = _guardiaDiag.nueva();
    setState(() => _cargando = true);
    try {
      final db = LocalDb.instance;
      final lastOk = await db.getMeta('last_sync_ok');
      final lastErr = await db.getMeta('last_sync_error');
      // Corrección A4-D3 (auditorías 1.28): el watermark y
      // el server_seq salen de las metas LOCALES — los
      // mismos valores que la foto del motor calcula con
      // ellas (getWatermarkMinimo + meta server_seq). La
      // foto además pagaba un lookup DNS de hasta 5 s por
      // un enLinea que esta pantalla no muestra: el
      // Diagnóstico ya no espera a la red para pintar.
      var esAdminDiag = false;
      try {
        esAdminDiag = AuthService().isAdmin;
      } catch (_) {}
      final wm = await db.getWatermarkMinimo(
          excluir: {'borrados'}, esAdmin: esAdminDiag);
      final ss =
          int.tryParse(await db.getMeta('server_seq') ?? '0') ?? 0;
      final versionInstalada = await VersionApp.leer();
      final datos = <String, String>{
        'Versión': '$versionInstalada (${AuthService().username})',
        'Última sync correcta': _fmt(lastOk),
        'Watermark / servidor': '$wm / $ss',
        'Ops pendientes':
            '${await db.contar('ops_queue', where: "estado IN ('pendiente','error')")}',
        'Ops rechazadas':
            '${await db.contar('ops_queue', where: "estado = 'rechazada'")}',
        'Fotos pendientes': '${await db.contar('fotos_cola', where: "estado = 'pendiente'")}',
        'Fotos con error': '${await db.contar('fotos_cola', where: "estado = 'error'")}',
        'Clientes': '${await db.contar('clientes')}',
        'Pagos': '${await db.contar('pagos')}',
        'Ventas suplementos': '${await db.contar('ventas_suplementos')}',
        'Suplementos': '${await db.contar('suplementos')}',
      };
      // v1.3.1 (Argón): valores de precios en ajustes para auditar
      // discrepancias (menores 1500 vs 2000).
      // Corrección A5-D2: el de menores sale de la FUENTE
      // ÚNICA del cobro (precioMenoresDesdeAjustes), no de la
      // clave fija legacy: el diagnóstico enseñaba la cifra
      // que NO se cobra cuando el blob manda otra.
      final aj = await db.getAjustes();
      datos['Precio mensual'] = '${aj['mensualidad'] ?? 2000}';
      final precioMenoresDiag = precioMenoresDesdeAjustes(aj);
      datos['Precio menores'] =
          precioMenoresDiag == precioMenoresDiag.roundToDouble()
              ? '${precioMenoresDiag.toInt()}'
              : '$precioMenoresDiag';
      datos['Precio transferencia'] = '${aj['transferencia'] ?? 2500}';
      // v1.3.1 (Argón): detalle de fotos atascadas en la cola.
      // Nota: sin lista columns (SELECT *) y con fallbacks por si el
      // esquema varía entre versiones.
      try {
        final fotosAtascadas = await db.db.then((d) => d.query(
              'fotos_cola',
              where: "estado IN ('pendiente','error','subiendo')",
              orderBy: 'id ASC',
              limit: 20,
            ));
        if (fotosAtascadas.isEmpty) {
          datos['Fotos en cola'] = 'ninguna atascada';
        } else {
          var i = 0;
          for (final f in fotosAtascadas) {
            i++;
            // v1.8.0: misma traducción que el estado por tabla.
            final errFoto =
                (f['ultimo_error'] ?? f['error'])?.toString() ?? '';
            datos['Foto cola #$i'] =
                'id=${f['id']} cliente=${f['cliente_id'] ?? f['suplemento_id'] ?? '-'} '
                'estado=${f['estado']} intentos=${f['intentos']} '
                'error=${errFoto.isEmpty ? '-' : resumenErrorDiagnostico(errFoto)}';
          }
        }
      } catch (_) {
        datos['Fotos en cola'] = 'no se pudo leer';
      }
      // v1.3.1 (Argón pull): desglose por tabla — watermark, filas
      // locales y estado. Es lo que permite identificar qué tabla deja
      // el mínimo en 0.
      // Yunque B (YB-SYNC-07): la lista se CONSTRUYE desde las
      // listas canónicas del motor (espejos + incidencias +
      // borrados), no a mano: la lista fija de 14 se quedó atrás
      // dos veces y dejaba fuera justo las tablas nuevas
      // (servicio_*, reservas, congelaciones…) — si una tabla
      // atascada no está en el informe copiable, ni el dueño
      // puede nombrarla.
      final tablasDiag = <String>[
        ...SyncEngine.tablasEspejo,
        ...SyncEngine.tablasIncidencias,
        'borrados',
      ];
      for (final t in tablasDiag) {
        final wmt = await db.getWatermarkTabla(t);
        var estado = 'OK';
        final err = await db.getMeta('wm_err_$t');
        if (err != null && err.isNotEmpty) {
          // v1.8.0: el error crudo (ClientException truncada, etc.)
          // no se entiende; se pinta la frase corta traducida. El
          // texto técnico sigue guardado en wm_err_ para soporte.
          estado = 'ERROR: ${resumenErrorDiagnostico(err)}';
        } else if (await db.getMeta('wm_${t}_sin_permiso') == '1') {
          estado = 'sin_permiso';
        } else if (await db.getMeta('wm_${t}_ausente') == '1') {
          estado = 'ausente';
        }
        // Pieza añadida de la oleada: la marca de atasco del
        // pull (wm_sinverificar_<tabla>, nacida en las Altas
        // con SYNC-02) también viaja en el diagnóstico
        // copiable — sin ella, el informe que el dueño pega
        // para soporte no nombra la fila que clavó la tabla.
        final sinVer = await db.getMeta('wm_sinverificar_$t');
        if (sinVer != null && sinVer.isNotEmpty) {
          estado = estado == 'OK'
              ? 'SIN VERIFICAR ($sinVer)'
              : '$estado · SIN VERIFICAR ($sinVer)';
        }
        String filas;
        // v1.3.1 (Argón pull r2): 'borrados' no es tabla local;
        // 'incidencias' en SQLite se llama incidencias_local.
        if (t == 'borrados') {
          filas = '-';
        } else {
          final tablaSql = t == 'incidencias' ? 'incidencias_local' : t;
          try {
            filas = '${await db.contar(tablaSql)}';
          } catch (_) {
            filas = '?';
          }
        }
        datos['wm_$t'] = '$wmt · filas=$filas · $estado';
      }
      if (!mounted) return;
      // Módulo 6 (estado único): sync por teléfono. Si falla, la
      // sección queda vacía pero el resto del diagnóstico se muestra.
      List<Map<String, dynamic>> ultimoSync = [];
      var enTurnoHoy = <int>{};
      DateTime? ahoraServidor;
      var falloSyncTelefono = false;
      try {
        ultimoSync = await ultimoSyncPorTelefono();
        // W5: en turno hoy (para la clase «atrasado») y la hora
        // del servidor capturada por el motor. Si algo falla,
        // la sección degrada a la lista F4 de siempre.
        final h = ahoraHabana();
        String dos(int n) => n.toString().padLeft(2, '0');
        enTurnoHoy = await LocalDb.instance.telegramIdsConTurnoAbierto(
            '${h.year}-${dos(h.month)}-${dos(h.day)}');
        ahoraServidor = await ahoraServidorUltimoSync();
      } catch (e) {
        // A10-19·g: el fallo se distingue del vacío real.
        AppLog.error('ui', 'diag_sync_telefono_fallo', d: '$e');
        ultimoSync = [];
        falloSyncTelefono = true;
      }
      final conFila = <int>{
        for (final f in ultimoSync)
          if (LocalDb.normalizarTelegramId(f['telegram_user_id'])
              case final int t)
            t,
      };
      final enTurnoSinFila = enTurnoHoy.difference(conFila);
      // Módulo 6 (datos visibles): últimos eventos de carga/purga.
      // Si falla la lectura, la sección queda vacía.
      List<Map<String, dynamic>> eventosCarga = [];
      try {
        final recientes = await AppLog.eventosRecientes(limite: 200);
        const claves = {
          'purga_reconciliacion',
          'purga_omitida',
          'cargar_fallo',
        };
        eventosCarga = recientes
            .where((f) => claves.contains('${f['evento']}'))
            .take(10)
            .toList();
      } catch (_) {
        eventosCarga = [];
      }
      // Fase 1 (INT-02): desde la 1.33 la meta guarda el
      // CÓDIGO del error, no el mensaje: el Diagnóstico lo
      // compone con sus compañeras (pierna, tablas, hora)
      // como las demás superficies, en vez de pintar el
      // código crudo («Último error: sin_conexion»). El
      // legado humano pre-1.33 se muestra tal cual.
      var ultimoErrorDiag =
          (lastErr?.isNotEmpty ?? false) ? lastErr : null;
      if (ultimoErrorDiag != null &&
          esCodigoErrorSync(ultimoErrorDiag)) {
        final piernaErr =
            await db.getMeta('last_sync_error_pierna') ?? '';
        final tablasErr =
            (await db.getMeta('last_sync_error_tablas') ?? '')
                .split(',')
                .where((t) => t.isNotEmpty)
                .toList();
        ultimoErrorDiag = textoErrorCorridaPersistido(
            codigo: ultimoErrorDiag,
            pierna: piernaErr,
            tablas: tablasErr,
            horaIso: await db.getMeta('last_sync_error_ts'));
      }
      if (!mounted || !_guardiaDiag.vigente(gen)) return;
      setState(() {
        _datos = datos;
        _ultimoError = ultimoErrorDiag;
        _ultimoSync = ultimoSync;
        _enTurnoHoy = enTurnoHoy;
        _ahoraServidor = ahoraServidor;
        _enTurnoSinFila = enTurnoSinFila;
        _eventosCarga = eventosCarga;
        _cargando = false;
        _datosSinVerificar = false;
        _falloSyncTelefono = falloSyncTelefono;
      });
    } catch (e) {
      if (!mounted || !_guardiaDiag.vigente(gen)) return;
      setState(() {
        _ultimoError = 'No se pudo leer el diagnóstico: ${mensajeErrorAmable(e)}';
        _cargando = false;
        // 1.36 H-B3 (136-808): lo que queda en pantalla es
        // la foto anterior: sellada, no vigente.
        _datosSinVerificar = _datos.isNotEmpty;
      });
    }
  }

  String _fmt(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    if (d == null) return 'Nunca';
    final m = DateTime.now().difference(d).inMinutes;
    final hace = m < 1
        ? 'ahora'
        : m < 60
            ? 'hace $m min'
            : m < 1440
                ? 'hace ${m ~/ 60} h'
                : 'hace ${m ~/ 1440} d';
    // A10-22·g: guarda de longitud como en las otras dos
    // funciones de fecha del archivo: «2026-01-01» parsea y
    // mide 10 — el substring(0, 16) incondicional lanzaba
    // RangeError y tumbaba todo el Diagnóstico.
    final corto =
        iso!.length > 16 ? iso.substring(0, 16) : iso;
    return '${corto.replaceFirst('T', ' ')} ($hace)';
  }

  Future<void> _copiar() async {
    final txt = StringBuffer('Iron Body Gym · diagnóstico\n');
    _datos.forEach((k, v) => txt.writeln('$k: $v'));
    if (_ultimoError != null) txt.writeln('Último error: $_ultimoError');
    await Clipboard.setData(ClipboardData(text: txt.toString()));
    if (!mounted) return;
    mostrarSnack(context, 'Informe copiado. Pégalo en Telegram o WhatsApp.');
  }

  /// v1.13.0 (G4): «Reparar lista de clientes» — re-descarga
  /// completa del espejo clientes (bandera forzar_redescarga +
  /// scope 'clientes'). Con ops pendientes, se NIEGA (primero hay
  /// que subir la cola: purgar con una op en vuelo podría borrar
  /// un cliente recién creado que aún no subió) y se ofrece subir.
  /// La bandera la consume el pull DESPUÉS de validar la purga
  /// (G4: si la purga se omite, la bandera sobrevive).
  // 1.36 H-B3 (136-829): la reparación deshabilita su
  // botón mientras corre (doble toque = dos reparaciones).
  bool _reparando = false;

  Future<void> _repararClientes() async {
    if (_reparando) return;
    setState(() => _reparando = true);
    try {
      await _repararClientesReal();
    } finally {
      if (mounted) setState(() => _reparando = false);
    }
  }

  Future<void> _repararClientesReal() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Reparar lista de clientes',
        iconoTitulo: Icons.build_rounded,
        contenido: const Text(
          'Vuelve a descargar la lista completa de clientes desde '
          'el servidor (para cuando la lista local quedó desfasada '
          'o con clientes que ya no existen). No borra tus '
          'operaciones pendientes.',
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          // F2D-28 (081-37): la acción va con la primitiva
          // de la casa, como el resto del archivo.
          BotonPrimario(
            texto: 'Reparar',
            expandido: false,
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final pendientes = await LocalDb.instance.countPendingOps();
    if (pendientes > 0) {
      if (!mounted) return;
      mostrarSnack(
          context, 'Primero sube la cola: hay operaciones pendientes.',
          significado: SignificadoChip.alerta,
          accion: 'Subir cola',
          alAccion: () async {
            // 1.36 H-B3 (136-829): el push de la acción
            // también puede fallar — con aviso, no mudo.
            try {
              await SyncEngine.instance.push();
            } catch (e) {
              AppLog.error('sync', 'reparar_subir_fallo', d: '$e');
              if (mounted) {
                mostrarSnack(context,
                    'No se pudo subir la cola: ${mensajeErrorAmable(e)}',
                    significado: SignificadoChip.error);
              }
              return;
            }
            await _cargar();
          });
      return;
    }
    try {
      await LocalDb.instance
          .setMeta('forzar_redescarga_clientes', '1');
      AppLog.info('sync', 'reparar_clientes_ini');
      await SyncEngine.instance.sincronizarScope('clientes');
      AppLog.info('sync', 'reparar_clientes_fin');
      await _cargar();
      // 1.14 (Fix 3): sincronizarScope traga los errores y la purga
      // puede omitirse (una op apareció tras el push, o el pull
      // falló), dejando la bandera viva. No anunciar éxito si no
      // purgó: la bandera sobrevive y el próximo ciclo con la cola
      // limpia reintenta la purga solo.
      final banderaViva =
          await LocalDb.instance.getMeta('forzar_redescarga_clientes') ==
              '1';
      final colaSucia = await LocalDb.instance.countPendingOps() > 0;
      if (mounted) {
        mostrarSnack(context, banderaViva || colaSucia
                ? 'No se completó la purga (la cola no quedó limpia). '
                    'Quedó pendiente y se reintentará sola en la '
                    'próxima sincronización.'
                : 'Lista de clientes reparada.');
      }
    } catch (e) {
      if (mounted) {
        mostrarSnack(context,
            'No se pudo reparar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Argón Acceso #3: guarda de dueño como en las pantallas
    // hermanas (Verificación/Bajada). Hoy solo se entra desde
    // el panel del dueño, pero el Diagnóstico muestra conteos
    // CRUDOS de tablas (incluye protegidos) e ids de fotos: si
    // mañana se enlaza desde otra superficie, la guarda viaja
    // con la pantalla.
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Diagnóstico de sync'),
          body: cuerpoSoloDuenoAdmin('El diagnóstico es solo del dueño.'));
    }
    return Scaffold(
      appBar: appBarIron(
        'Diagnóstico',
        acciones: [
          IconButton(
            tooltip: 'Copiar informe',
            icon: const Icon(Icons.copy_all_rounded),
            onPressed: _cargando ? null : _copiar,
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Leyendo diagnóstico…')
          : RefrescoIron(
              onRefresh: () => refrescoGeneralIron(releer: _cargar),
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  seccionAdmin(context, Icons.monitor_heart_rounded, 'Estado',
                      _estadoPorGravedad()),
                  // Módulo 6 (estado único): sync por teléfono, antes
                  // en EstadoSyncScreen (F4). Solo el dueño ve otros
                  // teléfonos; es dato de todos los usuarios.
                  if (AuthService().isOwner)
                    seccionAdmin(
                        context, Icons.phone_android_rounded, 'Teléfonos con sync vieja', [
                      const Text(
                        'Espejo sync_ultimo_sync: última sync '
                        'efectiva por usuario (solo cuentan las '
                        'operaciones aplicadas). La antigüedad '
                        'se mide contra la hora del servidor.',
                        style: AppTexto.secundario,
                      ),
                      const SizedBox(height: 8),
                      if (_ultimoSync.isEmpty)
                        Text(
                          // A10-19·g: fallo de lectura ≠ vacío
                          // verificado.
                          _falloSyncTelefono
                              ? 'No se pudo leer el registro de '
                                  'sync de los teléfonos.'
                              : 'Sin registro de sync todavía: ningún '
                                  'usuario sincronizó con éxito aún.',
                          style: AppTexto.secundario,
                        )
                      else ...[
                        // W5: el resumen de atrasados manda —
                        // si hay alguien en turno sin sincronizar,
                        // se ve antes que la lista.
                        if (_ultimoSync.any((f) =>
                            clasificarSyncTelefono(
                              ultimoSyncAt:
                                  f['ultimo_sync_at'] as String?,
                              ahoraServidorUtc: _ahoraServidor,
                              enTurno: _enTurnoHoy.contains(
                                  LocalDb.normalizarTelegramId(
                                      f['telegram_user_id'])),
                            ) ==
                            EstadoSyncTelefono.atrasado))
                          Padding(
                            padding: const EdgeInsets.only(
                                bottom: AppEspacio.sm),
                            // 1.36 H-B3 (136-828): icono del
                            // sistema con su color semántico,
                            // no el símbolo ⚠ en el texto.
                            child: Row(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                    Icons.warning_amber_rounded,
                                    size: 18,
                                    color: AppColores.error),
                                const SizedBox(width: AppEspacio.xs),
                                Expanded(
                                  child: Text(
                                    'Hay teléfonos EN TURNO pasados '
                                    'del umbral sin sincronizar: su '
                                    'trabajo puede no estar llegando '
                                    'al servidor.',
                                    style: AppTexto.secundario
                                        .copyWith(
                                            color: AppColores.error,
                                            fontWeight:
                                                FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_telefonosViejosOrdenados().isEmpty)
                          const Text(
                            'Ningún teléfono con sync vieja: '
                            'todos están al día.',
                            style: AppTexto.secundario,
                          )
                        else
                          ..._telefonosViejosOrdenados()
                              .map(_filaTelefonoSync),
                        // Delta del panel: en turno SIN fila =
                        // nunca sincronizó: riesgo visible, no
                        // ausencia silenciosa.
                        if (_enTurnoSinFila.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(
                                top: AppEspacio.sm),
                            child: Row(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                    Icons.warning_amber_rounded,
                                    size: 18,
                                    color: AppColores.error),
                                const SizedBox(width: AppEspacio.xs),
                                Expanded(
                                  child: Text(
                                    '${_enTurnoSinFila.length} '
                                    '${_enTurnoSinFila.length == 1 ? 'teléfono' : 'teléfonos'} '
                                    'EN TURNO sin ninguna '
                                    'sincronización registrada '
                                    '(${_enTurnoSinFila.join(', ')}): su '
                                    'trabajo no consta en el servidor.',
                                    style: AppTexto.secundario
                                        .copyWith(
                                            color: AppColores.error,
                                            fontWeight:
                                                FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ]),
                  if (_datosSinVerificar)
                    seccionAdmin(context, Icons.unpublished_rounded,
                        'Datos sin verificar', [
                      Text(
                          'La última lectura del diagnóstico falló: '
                          'las cifras de arriba son de la lectura '
                          'anterior, no la foto de ahora.',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.alertaTexto(context))),
                    ]),
                  if (_ultimoError != null)
                    seccionAdmin(context, Icons.error_outline_rounded, 'Último error', [
                      Text(_ultimoError!,
                          style: AppTexto.secundario.copyWith(color: AppColores.error)),
                    ]),
                  // Módulo 6 (datos visibles): si una pantalla
                  // muestra cero pero los conteos de arriba traen
                  // datos, el problema es de carga, no de sync.
                  // Es dato de este teléfono: sin guarda de dueño.
                  seccionAdmin(
                      context, Icons.visibility_rounded, 'Datos visibles', [
                    const Text(
                      'Conteos de arriba = datos en la base de este '
                      'teléfono. Si una pantalla muestra cero con '
                      'conteos mayores que cero, falló la carga, '
                      'no la sincronización. Últimos eventos:',
                      style: AppTexto.secundario,
                    ),
                    const SizedBox(height: 8),
                    if (_eventosCarga.isEmpty)
                      const Text(
                        'Sin eventos de carga o purga recientes.',
                        style: AppTexto.secundario,
                      )
                    else
                      ..._eventosCarga.map((f) => Padding(
                            padding:
                                const EdgeInsets.only(bottom: AppEspacio.sm),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                      '${f['modulo']}.${f['evento']}',
                                      style: AppTexto.cuerpo),
                                ),
                                Text(
                                  _fmt('${f['ts']}'),
                                  style: AppTexto.secundario,
                                ),
                              ],
                            ),
                          )),
                  ]),
                  // v1.13.0 (G4): reparar la lista de clientes.
                  seccionAdmin(
                      context, Icons.build_circle_rounded, 'Reparar lista', [
                    Text(
                      'Si la lista de clientes quedó desfasada, '
                      're-descárgala completa desde el servidor.',
                      style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                    ),
                    const SizedBox(height: 8),
                    BotonPrimario(
                      texto: 'Reparar lista de clientes',
                      icono: Icons.build_rounded,
                      cargando: _reparando,
                      onPressed: _reparando ? null : _repararClientes,
                    ),
                  ]),
                  // v1.3.6 (ítem 1C): cola de incidencias de sync del dueño.
                  seccionAdmin(
                      context, Icons.sync_problem_rounded, 'Incidencias de sync', [
                    Text(
                      'Operaciones rechazadas por el servidor, con '
                      'Aprobar/Descartar.',
                      style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                    ),
                    const SizedBox(height: 8),
                    BotonPrimario(
                      texto: 'Revisar incidencias de sync',
                      icono: Icons.sync_problem_rounded,
                      onPressed: () => Navigator.of(context).push(
                        RutaIron(
                            builder: (_) =>
                                const IncidenciasSyncScreen()),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Módulo 6 (historial de sync): últimos eventos del módulo 'sync'
// de la bitácora (subidas, bajadas, purgas, fallos). Es la vista
// completa; el resumen de fallos vive en Diagnóstico y en la
// tarjeta de Último error del módulo.
// ---------------------------------------------------------------------------

class HistorialSyncScreen extends StatefulWidget {
  const HistorialSyncScreen({super.key});
  @override
  State<HistorialSyncScreen> createState() => _HistorialSyncScreenState();
}

class _HistorialSyncScreenState extends State<HistorialSyncScreen> {
  List<Map<String, dynamic>> _eventos = [];
  bool _cargando = true;
  // G1: si la lectura falla, no mostrar «sin eventos» (mentira):
  // error honesto con Reintentar.
  bool _fallo = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // 1.36 H-B3 (136-830): al reintentar, la CARGA se
    // activa antes de limpiar el error — mientras releía
    // se pintaba «Sin eventos» como si fuera el vacío.
    setState(() {
      _cargando = true;
      _fallo = false;
    });
    try {
      final eventos =
          await AppLog.eventosRecientes(limite: 100, modulo: 'sync');
      if (!mounted) return;
      setState(() {
        _eventos = eventos;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _fallo = true;
        _cargando = false;
      });
    }
  }

  /// V32: nivel del evento en el vocabulario de chips.
  SignificadoChip _significadoNivel(String nivel) {
    final n = nivel.toLowerCase();
    if (n.contains('error') || n.contains('crit')) {
      return SignificadoChip.error;
    }
    if (n.contains('warn') || n.contains('avis')) {
      return SignificadoChip.alerta;
    }
    if (n.contains('ok') || n.contains('exit')) {
      return SignificadoChip.exito;
    }
    return SignificadoChip.info;
  }

  String _ts(String ts) =>
      ts.length > 16 ? ts.substring(0, 16).replaceFirst('T', ' ') : ts;

  @override
  Widget build(BuildContext context) {
    // Argón Acceso #3: guarda de dueño (el historial muestra
    // el detalle crudo de eventos de sync).
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Historial de sync'),
          body: cuerpoSoloDuenoAdmin('El historial es solo del dueño.'));
    }
    return Scaffold(
      appBar: appBarIron( 'Historial de sync'),
      body: _cargando
          ? const EstadoCargando(texto: 'Leyendo historial…')
          : _fallo
              ? EstadoError(
                  titulo: 'No se pudo leer el historial',
                  detalle: 'La lectura falló; no significa que no haya '
                      'eventos. Inténtalo de nuevo.',
                  onReintentar: _cargar,
                )
              : _eventos.isEmpty
              // 1.36 H-B3 (136-830): el vacío confirmado con
              // la primitiva de la casa.
              // F2D-28 (081-38): el vacío también se puede
              // refrescar tirando, como la rama con datos.
              ? RefrescoIron(
                  onRefresh: () => refrescoGeneralIron(releer: _cargar),
                  child: ListView(
                    children: const [
                      SizedBox(height: 120),
                      EstadoVacio(
                        icono: Icons.sync_rounded,
                        titulo: 'Sin eventos de sync recientes.',
                      ),
                    ],
                  ),
                )
              : RefrescoIron(
                  onRefresh: () => refrescoGeneralIron(releer: _cargar),
                  child: ListView.builder(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    itemCount: _eventos.length + 1,
                    itemBuilder: (context, i) {
                      // V32: resumen semántico arriba; el detalle
                      // de cada evento va plegado en su tarjeta
                      // (plegado, nunca eliminado: hace falta
                      // para soporte).
                      if (i == 0) {
                        final errores = _eventos
                            .where((e) =>
                                _significadoNivel('${e['nivel']}') ==
                                SignificadoChip.error)
                            .length;
                        final avisos = _eventos
                            .where((e) =>
                                _significadoNivel('${e['nivel']}') ==
                                SignificadoChip.alerta)
                            .length;
                        return Padding(
                          padding:
                              const EdgeInsets.only(bottom: AppEspacio.md),
                          child: Tarjeta(
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                      '${_eventos.length} eventos '
                                      'recientes',
                                      style: AppTexto.cuerpo),
                                ),
                                ChipEstado.semantico(
                                  // F2D-28 (081-39): el chip
                                  // no dice «Sin errores» en
                                  // verde con avisos vivos.
                                  texto: errores > 0
                                      ? '$errores con error'
                                      : avisos > 0
                                          ? '$avisos con aviso'
                                          : 'Sin errores ni avisos',
                                  significado: errores > 0
                                      ? SignificadoChip.error
                                      : avisos > 0
                                          ? SignificadoChip.alerta
                                          : SignificadoChip.exito,
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final f = _eventos[i - 1];
                      final nivel = '${f['nivel']}';
                      final detalle = f['detalle']?.toString();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppEspacio.md),
                        child: Tarjeta(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text('${f['evento']}',
                                        style: AppTexto.cuerpo),
                                  ),
                                  Text(
                                    _ts('${f['ts']}'),
                                    style: AppTexto.secundario,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ChipEstado.semantico(
                                texto: nivel,
                                significado:
                                    _significadoNivel(nivel),
                              ),
                              if (detalle != null &&
                                  detalle.isNotEmpty)
                                ExpansionTile(
                                  title: const Text('Detalle',
                                      style: AppTexto.metadato),
                                  tilePadding: EdgeInsets.zero,
                                  childrenPadding:
                                      const EdgeInsets.only(
                                          bottom: AppEspacio.xs),
                                  children: [
                                    Align(
                                      alignment:
                                          Alignment.centerLeft,
                                      child: Text(detalle,
                                          style:
                                              AppTexto.secundario),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

/// Módulo 6 (1.19): verificación del espejo, con alcance declarado.
///
/// Compara la CANTIDAD de filas locales por tabla antes y después de
/// un ciclo forzado de sync. Si una tabla cambia, el espejo estaba
/// desfasado y ya bajó lo nuevo; si no cambia, no hay desfase de
/// cantidad. Alcance honesto (ajuste Terra): conteos iguales NO
/// certifican integridad — dos espejos con el mismo número de filas
/// pueden diferir en contenido. Esta pantalla detecta desfases de
/// cantidad, no de contenido, y no es una reparación.
/// AU1 (estéticas 1.19): delta de filas entre dos conteos del
/// espejo — null si no hay antes o si no cambió (puro).
String? textoDeltaEspejo(int? antes, int? despues) {
  if (antes == null || despues == null) return null;
  final d = despues - antes;
  if (d == 0) return null;
  return d > 0 ? '+$d' : '$d';
}

class VerificacionEspejoScreen extends StatefulWidget {
  const VerificacionEspejoScreen({super.key});
  @override
  State<VerificacionEspejoScreen> createState() =>
      _VerificacionEspejoScreenState();
}

class _VerificacionEspejoScreenState
    extends State<VerificacionEspejoScreen> {
  // 1.50 (A10-20·g): la lista de tablas es UNA SOLA —
  // SyncEngine.tablasEspejo, la misma que usa
  // Diagnóstico. La copia fija de 10 nombres que vivía
  // aquí dejaba la verificación del espejo parcial EN
  // SILENCIO (el motor sincroniza 20+ tablas).
  static List<String> get _tablas => SyncEngine.tablasEspejo;

  bool _cargando = true;
  bool _verificando = false;
  // A10-21·g: guardia de generación de la carga, como en
  // Cobros.
  final _guardiaVerif = GuardiaGeneracion();
  // G1: si la lectura inicial falla, no pintar la tabla vacía
  // (parece «todo en cero»): error honesto con Reintentar.
  bool _fallo = false;
  Map<String, int?> _conteos = {};
  Map<String, int?> _antes = {};
  String? _ultimaPull;
  String? _errorSync;
  int _pendientes = 0;
  String? _resultado;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<Map<String, int?>> _contar() async {
    final mapa = <String, int?>{};
    for (final t in _tablas) {
      try {
        // 1.39 (G-F-07): conteo en SQL (SELECT COUNT(*), el
        // patrón de diario_sync) sin decodificar cada espejo
        // entero solo para obtener su tamaño.
        mapa[t] = await LocalDb.instance.contarFilasMirror(t);
      } catch (_) {
        mapa[t] = null;
      }
    }
    return mapa;
  }

  /// Yunque B (YB-CLI-03): el sello de la última bajada se
  /// guarda convertido a La Habana. `detalle()` parsea
  /// `last_pull_ok` (ISO con offset) como instante UTC y el
  /// `toIso8601String()` crudo lo re-serializaba en UTC:
  /// `_ts` imprimía la hora UTC (4–5 h en el futuro) justo en
  /// la pantalla de diagnóstico del espejo.
  static String? _isoEnHabana(DateTime? d) => d == null
      ? null
      : (d.isUtc ? aHabana(d) : d).toIso8601String();

  Future<void> _cargar() async {
    final gen = _guardiaVerif.nueva();
    setState(() {
      _cargando = true;
      _fallo = false;
      // 1.36 H-B3 (136-808): al RECARGAR, el resultado de
      // la verificación anterior y sus deltas (_antes) se
      // limpian — quedaban pintados como si fueran de la
      // foto nueva.
      _resultado = null;
      _antes = {};
    });
    try {
      final conteos = await _contar();
      final det = await SyncEngine.instance.detalle();
      final pend = await LocalDb.instance.countPendingOps();
      if (!mounted || !_guardiaVerif.vigente(gen)) return;
      setState(() {
        _conteos = conteos;
        _ultimaPull = _isoEnHabana(det.ultimaPull);
        _errorSync = det.error;
        _pendientes = pend;
        _cargando = false;
      });
    } catch (_) {
      if (mounted && _guardiaVerif.vigente(gen)) {
        setState(() {
          _fallo = true;
          _cargando = false;
        });
      }
    }
  }

  Future<void> _verificar() async {
    setState(() {
      _verificando = true;
      _resultado = null;
    });
    try {
      final antes = await _contar();
      await SyncEngine.instance.run(forzar: true);
      final despues = await _contar();
      // Argón Gmail_1-14 #2 + Q7: run() captura los errores
      // internamente, así que sin refrescar la cabecera seguía
      // mostrando contadores y errores viejos, y un ciclo fallido
      // por red se leía como «sin cambios». Se refresca detalle
      // y pendientes, y el resultado avisa si hubo error.
      final det = await SyncEngine.instance.detalle();
      final pend = await LocalDb.instance.countPendingOps();
      var cambiadas = 0;
      var desconocidas = 0;
      for (final t in _tablas) {
        if (antes[t] == null || despues[t] == null) {
          desconocidas++;
        } else if (antes[t] != despues[t]) {
          cambiadas++;
        }
      }
      if (!mounted) return;
      // Panel Terra (alta): null == null NO es «sin cambios», y un
      // cambio local NO prueba que el espejo previo estuviera
      // desfasado contra el servidor (el servidor pudo cambiar
      // entre lecturas, o el ciclo no completarse). El resultado
      // describe solo cambios locales observados + lo desconocido.
      setState(() {
        _antes = antes;
        _conteos = despues;
        _ultimaPull = _isoEnHabana(det.ultimaPull);
        _errorSync = det.error;
        _pendientes = pend;
        _resultado = [
          if (det.error != null && det.error!.isNotEmpty)
            'El ciclo registró un error: ${det.error}. Los conteos '
                'pueden no reflejar un ciclo completo.',
          if (desconocidas > 0)
            'Verificación parcial: $desconocidas '
                '${desconocidas == 1 ? 'tabla no se pudo' : 'tablas no se pudieron'} '
                'contar y no entran en el resultado.',
          if (cambiadas == 0 && desconocidas == 0)
            'Sin cambios locales de cantidad tras el ciclo. Esto '
                'no certifica contenido: dos espejos con el mismo '
                'número de filas pueden diferir dentro.',
          if (cambiadas > 0)
            'Cambios locales observados en $cambiadas '
                '${cambiadas == 1 ? 'tabla' : 'tablas'} '
                'tras el ciclo (cada fila muestra su delta). El '
                'espejo local ya trae lo nuevo.',
        ].join('\n');
      });
    } catch (e) {
      if (mounted) {
        setState(() => _resultado =
            'No se pudo verificar: ${mensajeErrorAmable(e)}');
      }
    } finally {
      if (mounted) setState(() => _verificando = false);
    }
  }

  String _ts(String? iso) {
    if (iso == null || iso.length < 16) return '—';
    return iso.substring(0, 16).replaceFirst('T', ' ');
  }

  /// V32: resumen semántico de la cabecera — el estado de un
  /// vistazo antes del detalle por tabla.
  SignificadoChip _significadoResumenEspejo() {
    if (_errorSync != null && _errorSync!.isNotEmpty) {
      return SignificadoChip.error;
    }
    if (_conteos.values.any((v) => v == null)) {
      return SignificadoChip.alerta;
    }
    if (_pendientes > 0) return SignificadoChip.alerta;
    return SignificadoChip.exito;
  }

  String _textoResumenEspejo() {
    if (_errorSync != null && _errorSync!.isNotEmpty) {
      return 'Error de sync';
    }
    final sinContar =
        _conteos.values.where((v) => v == null).length;
    // F2D-29 (082-07): el nulo se llama igual en el resumen
    // y en la fila — «sin espejo» en los dos sitios.
    if (sinContar > 0) return '$sinContar sin espejo';
    if (_pendientes > 0) return '$_pendientes por subir';
    return 'Espejo contado';
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Verificación del espejo'),
          body: cuerpoSoloDuenoAdmin('Verificar el espejo es solo del dueño.'));
    }
    return Scaffold(
      appBar: appBarIron(
        'Verificación del espejo',
        acciones: [
          IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _cargar,
              tooltip: 'Actualizar'),
        ],
      ),
      // 1.48 F3B-39: «Verificar» FIJO al pie con su
      // resultado justo encima — no al final del scroll.
      bottomNavigationBar: (_cargando || _fallo)
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                    AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_resultado != null) ...[
                      Text(_resultado!, style: AppTexto.cuerpo),
                      const SizedBox(height: AppEspacio.sm),
                    ],
                    BotonPrimario(
                      texto: _verificando
                          ? 'Verificando…'
                          : 'Verificar ahora (sube y baja)',
                      icono: Icons.fact_check_rounded,
                      cargando: _verificando,
                      onPressed: _verificando ? null : _verificar,
                    ),
                  ],
                ),
              ),
            ),
      body: _cargando
          ? const EstadoCargando(texto: 'Contando espejos…')
          : _fallo
              ? EstadoError(
                  titulo: 'No se pudo contar el espejo',
                  detalle: 'La lectura falló; los conteos en cero no '
                      'son reales. Inténtalo de nuevo.',
                  onReintentar: _cargar,
                )
              : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                Tarjeta(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ChipEstado.semantico(
                        texto: _textoResumenEspejo(),
                        significado: _significadoResumenEspejo(),
                      ),
                      const SizedBox(height: 8),
                      Text('Última bajada: ${_ts(_ultimaPull)}',
                          style: AppTexto.cuerpo),
                      Text('Ops pendientes de subir: $_pendientes',
                          style: AppTexto.cuerpo),
                      if (_errorSync != null &&
                          _errorSync!.isNotEmpty)
                        // 1.36 H-B3 (136-831): el último
                        // error se pinta COMO error (color e
                        // icono), no con el estilo de cuerpo.
                        Padding(
                          padding: const EdgeInsets.only(
                              top: AppEspacio.xs),
                          child: Row(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.error_outline_rounded,
                                  size: 18,
                                  color:
                                      AppColores.errorTexto(context)),
                              const SizedBox(width: AppEspacio.xs),
                              Expanded(
                                child: Text('Último error: $_errorSync',
                                    style: AppTexto.cuerpo.copyWith(
                                        color: AppColores.errorTexto(
                                            context))),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      const Text(
                        // A10-20·g: el alcance se DECLARA —
                        // solo cantidades, antes/después.
                        'Alcance: esta pantalla solo compara '
                        'CANTIDADES de filas antes y después de '
                        'forzar la sincronización. Conteos '
                        'iguales no certifican integridad: '
                        'detecta desfases de cantidad, no de '
                        'contenido.',
                        style: AppTexto.secundario,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppEspacio.md),
                // F2D-29 (082-06): el resultado vive junto al
                // botón de verificar (al final), no entre la
                // cabecera y el detalle.
                ExpansionTile(
                  title: const Text('Detalle por tabla',
                      style: AppTexto.subtitulo),
                  subtitle: Text(
                      '${_tablas.length} tablas del espejo local',
                      style: AppTexto.secundario),
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(top: AppEspacio.xs),
                  children: [
                    // 1.48 F3B-39: la misma gravedad que en
                    // Diagnóstico — las tablas que piden
                    // revisar (sin espejo, conteo nulo) van
                    // PRIMERO; el resto, en orden.
                    for (final t in [
                      ..._tablas.where((t) => _conteos[t] == null),
                      ..._tablas.where((t) => _conteos[t] != null),
                    ])
                      Padding(
                    padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: Tarjeta(
                      child: Builder(builder: (_) {
                        // AU1: delta explícito con color (verde
                        // llegaron, ámbar se fueron).
                        final delta = textoDeltaEspejo(
                            _antes[t], _conteos[t]);
                        return Row(
                          children: [
                            Expanded(
                              // SL-9 (G09-9): el nombre LEGIBLE
                              // de la tabla, por el traductor de
                              // la casa — nunca el nombre crudo
                              // de la base de datos.
                              child: Text(etiquetaTablaEspejo(t),
                                  style: AppTexto.subtitulo),
                            ),
                            if (_conteos[t] == null)
                              const Text('sin espejo',
                                  style: AppTexto.cuerpo)
                            else ...[
                              Text('${_conteos[t]} filas',
                                  style: AppTexto.cuerpo),
                              if (delta != null) ...[
                                const SizedBox(width: 8),
                                Text(
                                  delta,
                                  style: AppTexto.cuerpo.copyWith(
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ],
                                      // F2D-29 (082-09): el
                                      // delta usa los tokens
                                      // de TEXTO (Oscuro),
                                      // legibles sobre la
                                      // superficie.
                                      color: delta.startsWith('+')
                                          ? AppColores.exitoOscuro
                                          : AppColores.alertaOscuro),
                                ),
                              ],
                            ],
                          ],
                        );
                      }),
                        ),
                      ),
                  ],
                ),
                // F2D-29 (082-05) → F3B-39: el botón
                // «Verificar» y su resultado viven en la
                // barra fija del pie (bottomNavigationBar),
                // con el resultado justo encima del botón.
              ],
            ),
    );
  }
}

/// Módulo 6 (1.19): bajada completa SEGURA (21/25).
///
/// La primitiva `SyncEngine.bajadaCompleta` re-descarga todos los
/// espejos desde 0 SIN borrar nada antes: si la bajada falla a
/// mitad, los datos viejos quedan intactos y las banderas
/// reintentan solas en el próximo ciclo. La purga de filas que ya
/// no están en el servidor solo corre con las guardas H-03 (cola
/// limpia + serverSeq estable); con pendientes, el pull trae lo
/// nuevo pero no purga, y el resultado lo dice. Las ops pendientes,
/// los borradores y los datos locales nunca se tocan. Si el espejo
/// se ve vacío, primero Diagnóstico de datos visibles: en el
/// incidente del 30/10 era un fallo de carga, no de sync.
class BajadaCompletaScreen extends StatefulWidget {
  const BajadaCompletaScreen({super.key});
  @override
  State<BajadaCompletaScreen> createState() =>
      _BajadaCompletaScreenState();
}

/// 1.36 H-B3 (136-828): fila de checklist con icono
/// semántico y Semantics — sustituye a los prefijos de
/// texto ✓/○ mezclados con el sistema de iconos.
Widget _filaCheckBajada(BuildContext context,
    {required bool ok, required String texto}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: AppEspacio.xs),
    child: Semantics(
      label: '${ok ? 'Cumplido' : 'Pendiente'}: $texto',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 18,
            color: ok
                ? AppColores.exitoTexto(context)
                : AppColores.textoSecundario(context),
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(child: Text(texto, style: AppTexto.cuerpo)),
        ],
      ),
    ),
  );
}

/// 1.36 H-B3 (136-828): el estado «solo dueño» COMPARTIDO
/// de las secciones de Admin — icono de candado y
/// jerarquía de la casa en vez del Text centrado pelado
/// que repetían cinco pantallas.
Widget cuerpoSoloDuenoAdmin(String mensaje) {
  return EstadoVacio(
    icono: Icons.lock_rounded,
    titulo: 'Solo el dueño',
    subtitulo: mensaje,
  );
}

class _BajadaCompletaScreenState extends State<BajadaCompletaScreen> {
  int _pendientes = -1;
  bool _copiaEnSesion = false;
  bool _ocupado = false;

  /// F2D-29 (082-11): qué acción corre — cada botón de la
  /// Bajada enseña ocupado solo cuando trabaja ÉL.
  String? _accionEnCurso;
  String? _resultadoBajada;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final p = await LocalDb.instance.countPendingOps();
      if (mounted) setState(() => _pendientes = p);
    } catch (_) {}
  }

  void _snack(String texto) {
    if (!mounted) return;
    mostrarSnack(context, texto);
  }

  Future<void> _subir() async {
    setState(() {
      _ocupado = true;
      _accionEnCurso = 'subir';
    });
    try {
      await SyncEngine.instance.run(forzar: true);
      await _cargar();
      _snack('Ciclo forzado terminado. Revisa los pendientes.');
    } catch (e) {
      _snack('No se pudo subir: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _accionEnCurso = null;
        });
      }
    }
  }

  Future<void> _copiar() async {
    setState(() {
      _ocupado = true;
      _accionEnCurso = 'copiar';
    });
    try {
      await exportarCopiaFria();
      await registrarAccionMantenimiento(
          'f6_copia_pre_bajada', {'pendientes': _pendientes});
      if (mounted) setState(() => _copiaEnSesion = true);
      _snack('Copia local creada y registrada.');
    } catch (e) {
      _snack('No se pudo crear la copia: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _accionEnCurso = null;
        });
      }
    }
  }

  /// P-GES-74: el conteo de pendientes como int? — el -1
  /// centinela de «la lectura falló» se traduce a null, que
  /// el contrato pinta «No se pudo contar» y con el que
  /// «Bajar todo» queda deshabilitado (no se baja a ciegas).
  int? get _conteoPendientes => _pendientes < 0 ? null : _pendientes;

  /// 21/25: baja todo de nuevo con la primitiva segura.
  Future<void> _bajar() async {
    final conteo = _conteoPendientes;
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Bajar todo de nuevo',
      // P-GES-74: la confirmación nombra los N pendientes.
      mensaje: 'Vuelve a descargar todos los espejos desde el '
          'servidor. No borra tus operaciones pendientes, tus '
          'borradores ni ningún dato local: si la bajada falla a '
          'mitad, lo viejo queda intacto y se reintenta solo. Si '
          'hay operaciones sin subir, la limpieza de filas viejas '
          'queda para el próximo ciclo.'
          '${conteo != null && conteo > 0 ? ' Hay $conteo operaciones pendientes de subir.' : ''}',
      aceptar: 'Bajar todo',
      icono: Icons.download_rounded,
    );
    if (!ok) return;
    setState(() {
      _ocupado = true;
      _accionEnCurso = 'bajar';
      _resultadoBajada = null;
    });
    try {
      final r = await SyncEngine.instance.bajadaCompleta();
      await _cargar();
      if (mounted) {
        setState(
            () => _resultadoBajada = resumenBajadaCompleta(r).join('\n'));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _resultadoBajada =
            // F2D-29 (082-16): las excepciones se dicen con
            // el traductor amable de la casa, no crudas.
            'No se pudo bajar: ${mensajeErrorAmable(e)}. Las '
            'banderas quedaron marcadas y el próximo ciclo '
            'reintenta solo.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _accionEnCurso = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Bajada completa'),
          body: cuerpoSoloDuenoAdmin('La bajada completa es solo del dueño.'));
    }
    final sinPendientes = _pendientes == 0;
    return Scaffold(
      appBar: appBarIron( 'Bajada completa'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Antes de una bajada completa',
                    style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                // 1.36 H-B3 (136-828/832): la checklist con
                // ICONOS semánticos (fuera ✓/○ de texto) y
                // la línea de pendientes dice el conteo:
                // «Pendientes de subir: N» (o — si la
                // lectura falló); el check SOLO con N == 0.
                _filaCheckBajada(
                  context,
                  ok: sinPendientes,
                  // P-GES-74: conteo no fiable = «No se pudo
                  // contar», nunca un 0 ni un guion mudo.
                  texto: 'Pendientes de subir: '
                      '${textoConteoPendientes(_conteoPendientes)}',
                ),
                _filaCheckBajada(
                  context,
                  ok: _copiaEnSesion,
                  texto: 'Copia local creada en esta sesión',
                ),
                _filaCheckBajada(
                  context,
                  ok: true,
                  texto: 'Primitiva segura del motor: re-descarga '
                      'sin borrar pendientes ni datos locales (21/25).',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // SL-9 (G09-13): UNA sola acción principal — la de
          // esta pantalla, «Bajar todo de nuevo» — y las dos
          // preparatorias como secundarias de la casa (antes
          // tres botones llenos competían al mismo nivel).
          BotonSecundario(
            texto: _accionEnCurso == 'subir'
                ? 'Subiendo…'
                : 'Subir pendientes ahora',
            icono: Icons.upload_rounded,
            onPressed: (_ocupado || sinPendientes) ? null : _subir,
          ),
          // 1.36 H-B3 (136-832): el botón deshabilitado por
          // no haber pendientes lo EXPLICA junto a él.
          if (sinPendientes && !_ocupado)
            const Padding(
              padding: EdgeInsets.only(top: AppEspacio.xs),
              child: Text(
                'No hay pendientes de subir.',
                style: AppTexto.secundario,
              ),
            ),
          const SizedBox(height: 8),
          BotonSecundario(
            texto: _accionEnCurso == 'copiar'
                ? 'Creando copia…'
                : 'Crear copia local',
            icono: Icons.backup_rounded,
            onPressed: _ocupado ? null : _copiar,
          ),
          const SizedBox(height: 8),
          // 1.36 H-B3 (136-828): el botón principal con la
          // primitiva de la casa, no un FilledButton suelto.
          BotonPrimario(
            texto: _accionEnCurso == 'bajar'
                ? 'Bajando…'
                : 'Bajar todo de nuevo',
            icono: Icons.download_rounded,
            cargando: _accionEnCurso == 'bajar',
            // P-GES-74: sin conteo fiable no se baja a ciegas.
            onPressed: (_ocupado ||
                    !bajarTodoHabilitado(pendientes: _conteoPendientes))
                ? null
                : _bajar,
          ),
          if (_conteoPendientes == null && !_ocupado)
            const Padding(
              padding: EdgeInsets.only(top: AppEspacio.xs),
              child: Text(
                'No se pudo contar los pendientes de subir: la '
                'bajada queda deshabilitada hasta poder contarlos.',
                style: AppTexto.secundario,
              ),
            ),
          if (_resultadoBajada != null) ...[
            const SizedBox(height: 12),
            Tarjeta(
              child: Text(_resultadoBajada!, style: AppTexto.cuerpo),
            ),
          ],
          const SizedBox(height: 16),
          // SL-9 (G09-13): la explicación, PLEGADA tras su
          // resumen (regla de Jc: lo ocasional va plegado, no
          // ocupando espacio permanente).
          const ExpansionTile(
            title: Text('Cómo es segura esta bajada',
                style: AppTexto.subtitulo),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.only(top: AppEspacio.xs),
            children: [
              Text(
                'No borra los espejos antes de bajar: re-descarga '
                'cada tabla desde 0 y aplica por encima de lo '
                'viejo. Solo al final, con la pasada completa y '
                'la cola limpia, se purgan las filas que ya no '
                'están en el servidor. Si algo falla, lo viejo '
                'queda y el próximo ciclo reintenta solo. Subir '
                'los pendientes primero es recomendable (así la '
                'limpieza no queda diferida), pero no obligatorio.',
                style: AppTexto.cuerpo,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 1.23 (W7): invitados frecuentes — candidatos a cliente
/// según el conteo LOCAL de visitas de este teléfono
/// (lib/visitas_invitados.dart). El dueño ajusta el umbral y
/// abre la ficha del invitado para convertirlo (el flujo de
/// conversión es el de la ficha, con sus guardias).
class InvitadosFrecuentesScreen extends StatefulWidget {
  const InvitadosFrecuentesScreen({super.key});

  @override
  State<InvitadosFrecuentesScreen> createState() =>
      _InvitadosFrecuentesScreenState();
}

class _InvitadosFrecuentesScreenState
    extends State<InvitadosFrecuentesScreen> {
  bool _cargando = true;
  // A10-21·g: guardia de generación de la carga, como en
  // Cobros.
  final _guardiaInvitados = GuardiaGeneracion();
  List<Map<String, dynamic>> _candidatos = [];
  int _umbral = umbralVisitasDefecto;
  // (136-776) guarda del ajuste de umbral.
  bool _operandoUmbral = false;
  // (136-802) triestado de carga.
  String? _errorCarga;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // P-GES-74: sin ser dueño NO se cargan candidatos (la
    // guarda del build esconde la pantalla, pero la carga
    // corre desde initState: el contrato la corta aquí).
    if (!cargarCandidatosInvitadosFrecuentes(
        esDueno: AuthService().isOwner)) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    final gen = _guardiaInvitados.nueva();
    setState(() => _cargando = true);
    // (136-802) triestado: el fallo no se pinta como «sin
    // candidatos» sano.
    try {
      final umbral = await umbralVisitasInvitado();
      final lista = await candidatosInvitados();
      if (!mounted || !_guardiaInvitados.vigente(gen)) return;
      setState(() {
        _umbral = umbral;
        _candidatos = lista;
        _errorCarga = null;
        _cargando = false;
      });
    } catch (e) {
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && _guardiaInvitados.vigente(gen)) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cambiarUmbral(int delta) async {
    // (136-776) guarda síncrona antes del primer await: dos
    // toques rápidos no fijan dos umbrales en carrera.
    if (_operandoUmbral) return;
    _operandoUmbral = true;
    try {
      await fijarUmbralVisitasInvitado(_umbral + delta);
      if (!mounted) return;
      // A10-21·g: el candado se libera DESPUÉS de recargar,
      // no antes (la recarga va esperada dentro del candado).
      await _cargar();
    } finally {
      _operandoUmbral = false;
    }
  }

  String _etiquetaClave(String clave) {
    if (clave.startsWith('ci:')) return 'Carnet ${clave.substring(3)}';
    if (clave.startsWith('tel:')) return 'Tel. ${clave.substring(4)}';
    if (clave.startsWith('nom:')) return clave.substring(4);
    return clave;
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Invitados frecuentes'),
          body: cuerpoSoloDuenoAdmin(
              'Los candidatos son solo del dueño.'));
    }
    return Scaffold(
      appBar: appBarIron( 'Invitados frecuentes'),
      body: _cargando
          ? const EstadoCargando(texto: 'Buscando candidatos…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudieron buscar los candidatos',
                  detalle: _errorCarga,
                  onReintentar: _cargar,
                )
          : RefrescoIron(
              onRefresh: () => refrescoGeneralIron(releer: _cargar),
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Umbral de candidato',
                            style: AppTexto.subtitulo),
                        const SizedBox(height: AppEspacio.sm),
                        Text(
                          // F2D-30 (082-13): el número del
                          // umbral se dice UNA vez (el stepper);
                          // el párrafo ya no lo repite.
                          'Un invitado es candidato cuando suma '
                          'el umbral de visitas en '
                          '$diasVentanaVisitas días, contadas en '
                          'ESTE teléfono con el botón «Registrar '
                          'visita» de su ficha.',
                          style: AppTexto.cuerpo,
                        ),
                        const SizedBox(height: AppEspacio.md),
                        Row(
                          mainAxisAlignment:
                              MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Bajar el umbral',
                              onPressed: _umbral <= 2
                                  ? null
                                  : () => _cambiarUmbral(-1),
                              icon: const Icon(
                                  Icons.remove_circle_outline_rounded),
                            ),
                            Text('$_umbral visitas',
                                style: AppTexto.subtitulo),
                            IconButton(
                              tooltip: 'Subir el umbral',
                              onPressed: _umbral >= 30
                                  ? null
                                  : () => _cambiarUmbral(1),
                              icon: const Icon(
                                  Icons.add_circle_outline_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppEspacio.xs),
                        const Center(
                          child: Text(
                            'Entre 2 y 30 visitas.',
                            style: AppTexto.metadato,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.lg),
                  if (_candidatos.isEmpty)
                    // F2D-30 (082-15): el vacío del sistema,
                    // con texto que sirve también cuando aún
                    // no hay ninguna ficha creada.
                    const EstadoVacio(
                      icono: Icons.how_to_reg_rounded,
                      titulo:
                          'Ningún invitado llega al umbral todavía',
                      subtitulo:
                          'Registra las visitas desde la ficha de '
                          'cada invitado y los frecuentes '
                          'aparecerán aquí.',
                    )
                  else
                    for (final c in _candidatos)
                      Padding(
                        padding: const EdgeInsets.only(
                            bottom: AppEspacio.md),
                        child: Tarjeta(
                          // 1.36 H-B3 (136-833): la tarjeta
                          // SIN ficha ya no manda a la ficha
                          // que no existe: ofrece «Crear
                          // ficha» yendo a Invitados, donde
                          // la ficha se crea de verdad.
                          // F2D-30 (082-12): sin ficha, la
                          // tarjeta NO es tocable — el único
                          // gesto es su botón «Crear ficha» (no
                          // dos gestos al mismo destino).
                          onTap: c['invitado_id'] == null
                              ? null
                              : () async {
                                  await Navigator.of(context).push(
                                    RutaIron(
                                      builder: (_) =>
                                          InvitadoDetalleScreen(
                                              invitadoId:
                                                  '${c['invitado_id']}'),
                                    ),
                                  );
                                  if (!mounted) return;
                                  _cargar();
                                },
                          child: Row(
                            children: [
                              IconoModuloBadge.verde(
                                  Icons.how_to_reg_rounded),
                              const SizedBox(
                                  width: AppEspacio.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (c['nombre'] as String?)
                                                  ?.isNotEmpty ==
                                              true
                                          ? c['nombre'] as String
                                          : _etiquetaClave(
                                              '${c['clave']}'),
                                      style: AppTexto.subtitulo,
                                    ),
                                    Text(
                                      '${c['visitas']} visitas en '
                                      '$diasVentanaVisitas días · '
                                      'última: '
                                      '${haceX(c['ultima'] as String?, ahoraHabana()) ?? '—'}'
                                      '${c['invitado_id'] == null ? ' · sin ficha enlazada' : ''}',
                                      style: AppTexto.secundario,
                                      // F2D-30 (082-14): la línea
                                      // de metadatos con control
                                      // de líneas.
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              if (c['invitado_id'] != null)
                                const Icon(
                                    Icons.chevron_right_rounded)
                              else
                                TextButton(
                                  onPressed: () async {
                                    await Navigator.of(context)
                                        .push(
                                      RutaIron(
                                        builder: (_) =>
                                            const InvitadosScreen(),
                                      ),
                                    );
                                    if (!mounted) return;
                                    _cargar();
                                  },
                                  child: const Text('Crear ficha'),
                                ),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
    );
  }
}
