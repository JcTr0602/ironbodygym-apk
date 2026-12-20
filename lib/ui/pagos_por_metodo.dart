// lib/ui/pagos_por_metodo.dart
// v1.3.9 Sprint 3 (#6): desglose de pagos por método.
// SegmentedButton: Hoy | Mes Actual | Mes Anterior
import 'package:flutter/material.dart';
import '../auth.dart';
import '../negocio.dart';
import '../tiempo.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

/// Totales USD de suplementos por método en un rango (PURO, sin mezclar
/// con CUP): solo las ventas de suplementos en USD; transferencia
/// aparte, el resto a efectivo. Las al fiado sin saldar ya vienen
/// filtradas por ventasSuplementosUsd. Los pagos, diarios y servicios
/// son solo CUP, así que no aportan USD.
({double efectivo, double transferencia}) totalesUsdPorMetodo({
  required List<Map<String, dynamic>> ventasUsd,
  required String desde,
  required String hasta,
}) {
  var efectivo = 0.0;
  var transferencia = 0.0;
  for (final v in ventasUsd) {
    final f = '${v['fecha'] ?? ''}';
    if (f.length < 10) continue;
    final dia = f.substring(0, 10);
    if (dia.compareTo(desde) < 0 || dia.compareTo(hasta) > 0) continue;
    final monto = totalVentaUsd(v);
    if ('${v['metodo'] ?? ''}'.toLowerCase().contains('transfer')) {
      transferencia += monto;
    } else {
      efectivo += monto;
    }
  }
  return (efectivo: efectivo, transferencia: transferencia);
}

class PagosPorMetodo extends StatefulWidget {
  const PagosPorMetodo({super.key});

  @override
  State<PagosPorMetodo> createState() =>
      _PagosPorMetodoState();
}

class _PagosPorMetodoState
    extends State<PagosPorMetodo> {
  int _periodoIdx = 0; // 0=Hoy, 1=Mes, 2=Mes anterior
  bool _cargando = true;
  // 1.36 H-C2 (136-628): la última carga falló: los totales
  // del periodo anterior no se pintan como si fueran del
  // nuevo.
  bool _falloCarga = false;
  double _efectivo = 0;
  double _transferencia = 0;
  // P-GES-04: antes «_mixto» — el cobro mixto no existe; lo
  // no reconocido se etiqueta «Sin método válido».
  double _sinMetodoValido = 0;
  double _efectivoUsd = 0;
  double _transferenciaUsd = 0;
  // 1.25 T118 (F2-08): operaciones por método (CUP): el monto
  // solo no distingue «muchos pagos chicos» de «pocos grandes».
  int _nEfectivo = 0;
  int _nTransferencia = 0;
  int _nSinMetodoValido = 0;
  // 1.36 H-B2 (136-631): tras la primera carga, cambiar de
  // periodo conserva la lista (franja de progreso encima).
  bool _yaCargo = false;

  static const _periodos = [
    'hoy',
    'mes',
    'mes_anterior'
  ];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // 1.50 A5b-15: token de generación de la carga — dos
  // cambios rápidos de periodo ya no dejan que la respuesta
  // lenta del periodo anterior sobrescriba los totales bajo
  // la etiqueta del nuevo.
  int _genCarga = 0;

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    setState(() => _cargando = true);
    try {
      final periodo = _periodos[_periodoIdx];
      // P-GES-04 (1.48, B01-P22): UN SOLO MOTOR para los tres
      // periodos — resumenPagosPorMetodo(desde, hasta) de
      // negocio.dart, con las mismas cribas (Casa fuera,
      // anulados en cola fuera, cortesía/promo y montos en
      // cero fuera) y la clasificación única: lo no
      // reconocido es «Sin método válido», nunca «Mixto» ni
      // efectivo por defecto. Antes «Mes anterior» traía su
      // propia copia de las cuatro fuentes (~200 líneas) con
      // cribas y clasificación divergentes.
      final hoy = ahoraHabana();
      String iso(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}-'
          '${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';
      final (desde, hasta) = switch (periodo) {
        'hoy' => (iso(hoy), iso(hoy)),
        'mes_anterior' => (
            iso(DateTime(hoy.year, hoy.month - 1, 1)),
            iso(DateTime(hoy.year, hoy.month, 0)),
          ),
        _ => (
            iso(DateTime(hoy.year, hoy.month, 1)),
            iso(DateTime(hoy.year, hoy.month + 1, 0)),
          ),
      };
      final resumen = await resumenPagosPorMetodo(desde, hasta);
      final efectivo = resumen.efectivo;
      final transferencia = resumen.transferencia;
      final sinMetodoValido = resumen.sinMetodoValido;
      final nEfectivo = resumen.nEfectivo;
      final nTransferencia = resumen.nTransferencia;
      final nSinMetodoValido = resumen.nSinMetodoValido;
      // USD (2/25): suplementos en USD por método, sin
      // mezclar con CUP, en el mismo rango del periodo.
      final usdRango = totalesUsdPorMetodo(
        ventasUsd: await ventasSuplementosUsd(),
        desde: desde,
        hasta: hasta,
      );
      final efectivoUsd = usdRango.efectivo;
      final transferenciaUsd = usdRango.transferencia;

      // 1.50 A5b-15: respuesta obsoleta, fuera.
      if (mounted && gen == _genCarga) {
        setState(() {
          _efectivo = efectivo;
          _transferencia = transferencia;
          _sinMetodoValido = sinMetodoValido;
          _efectivoUsd = efectivoUsd;
          _transferenciaUsd = transferenciaUsd;
          _nEfectivo = nEfectivo;
          _nTransferencia = nTransferencia;
          _nSinMetodoValido = nSinMetodoValido;
          _cargando = false;
          _yaCargo = true;
          _falloCarga = false;
        });
      }
    } catch (e) {
      if (mounted && gen == _genCarga) {
        // 1.36 H-C2 (136-628): el fallo deja el estado de
        // error (con reintento), no los totales anteriores.
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
        // SL-5 G07-5: nada crudo a pantalla — el aviso usa
        // el mensaje amable de la casa, no la excepción.
        mostrarSnack(context, mensajeErrorAmable(e), significado: SignificadoChip.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Argón P1#8: pantalla solo dueño.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Pagos por Método'),
        // 1.36 H-B2 (136-630): acceso no-dueño con el
        // componente de la casa e icono de bloqueo.
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo el dueño',
          subtitulo:
              'Solo el dueño puede ver los pagos por método.',
        ),
      );
    }
    final total =
        _efectivo + _transferencia + _sinMetodoValido;

    return Scaffold(
      appBar: appBarIron( 'Pagos por Método'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: SegmentedButton<int>(
              // 1.36 H-B2 (136-630/631): sin check sobre la
              // etiqueta y rótulos «Mes actual»/«Mes anterior».
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                    value: 0,
                    label: Text('Hoy')),
                ButtonSegment(
                    value: 1,
                    label: Text('Mes actual')),
                ButtonSegment(
                    value: 2,
                    label: Text('Mes anterior')),
              ],
              selected: {_periodoIdx},
              onSelectionChanged: (s) {
                setState(
                    () => _periodoIdx = s.first);
                _cargar();
              },
            ),
          ),
          if (_falloCarga && !_cargando)
            // 1.36 H-C2 (136-628): fallo tras cambiar de
            // periodo → error con reintento, no los totales
            // del periodo anterior.
            Expanded(
              child: EstadoError(
                titulo: 'No se pudo cargar el desglose',
                detalle:
                    'Los totales de este periodo no se pudieron leer.',
                onReintentar: _cargar,
              ),
            )
          else if (_cargando && !_yaCargo)
            const Expanded(
              child: EstadoCargando(texto: 'Cargando desglose…'),
            )
          // 1.36 H-B2 (136-630): periodo en cero → EstadoVacio
          // con el periodo nombrado, sin barras ni total en 0.
          else if (!_cargando &&
              total <= 0 &&
              _efectivoUsd + _transferenciaUsd <= 0)
            Expanded(
              child: EstadoVacio(
                icono: Icons.payments_rounded,
                titulo: [
                  'Sin cobros hoy',
                  'Sin cobros este mes',
                  'Sin cobros el mes anterior'
                ][_periodoIdx],
                subtitulo:
                    'Cuando haya cobros, el desglose por método '
                    'sale aquí.',
              ),
            )
          else
            Expanded(
              // 1.36 H-B2 (136-631): la lista (y su scroll) se
              // conserva al cambiar de periodo; la recarga se
              // anuncia con la franja superior.
              child: ListView(
                key: const PageStorageKey('pagos-por-metodo'),
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.lg),
                children: [
                  if (_cargando)
                    const Padding(
                      padding: EdgeInsets.only(bottom: AppEspacio.sm),
                      child: LinearProgressIndicator(),
                    ),
                  // 20×20 T2 · S05-116: el TOTAL abre la
                  // sección (antes quedaba enterrado tras
                  // las barras): la cifra protagonista
                  // primero, el desglose debajo.
                  // S05-115: con el total CUP en cero (y USD
                  // con importe abajo), la tarjeta «Total 0
                  // CUP» no se pinta: manda la del USD.
                  if (total > 0) ...[
                    // 1.48 (F2A-17): el mismo total de dinero
                    // tiene el mismo rango (metrica) en el
                    // registro, el reporte diario y aquí —
                    // antes aquí salía en tituloPagina (031).
                    Tarjeta(
                      child: Row(
                        mainAxisAlignment:
                            MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total',
                            style: AppTexto.titulo,
                          ),
                          Text(
                            '${fmtMonto(total)} CUP',
                            style: AppTexto.metrica.copyWith(color: AppColores.naranja, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                  // 136-630: MISMA regla de ocultación para
                  // todos los métodos: la barra en cero no se
                  // pinta (antes solo Mixto y Transf. USD se
                  // ocultaban; Efectivo/Transferencia salían
                  // en cero).
                  if (_efectivo > 0)
                    _buildBarra(
                      'Efectivo',
                      _efectivo,
                      total,
                      AppColores.metodoEfectivo,
                      Icons.money_rounded,
                      operaciones: _nEfectivo,
                    ),
                  if (_efectivo > 0 && _transferencia > 0)
                    const SizedBox(height: 12),
                  if (_transferencia > 0)
                    _buildBarra(
                      'Transferencia',
                      _transferencia,
                      total,
                      AppColores.metodoTransferencia,
                      Icons.credit_card_rounded,
                      operaciones: _nTransferencia,
                    ),
                  if (_sinMetodoValido > 0) ...[
                    const SizedBox(height: 12),
                    _buildBarra(
                      'Sin método válido',
                      _sinMetodoValido,
                      total,
                      AppColores.naranja,
                      Icons.help_outline_rounded,
                      operaciones: _nSinMetodoValido,
                    ),
                  ],
                  if (_efectivoUsd + _transferenciaUsd > 0) ...[
                    const SizedBox(height: 24),
                    Text(
                      'USD (solo suplementos)',
                      style: AppTexto.titulo.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    // S05-116: también en USD el total abre
                    // su desglose.
                    Tarjeta(
                      child: Row(
                        mainAxisAlignment:
                            MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total USD',
                            style: AppTexto.titulo,
                          ),
                          Text(
                            '${fmtMonto(_efectivoUsd + _transferenciaUsd)} USD',
                            style: AppTexto.metrica.copyWith(color: AppColores.naranja, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_efectivoUsd > 0)
                      _buildBarra(
                        'Efectivo USD',
                        _efectivoUsd,
                        _efectivoUsd + _transferenciaUsd,
                        AppColores.metodoEfectivo,
                        Icons.money_rounded,
                        moneda: 'USD',
                      ),
                    if (_efectivoUsd > 0 && _transferenciaUsd > 0)
                      const SizedBox(height: 12),
                    if (_transferenciaUsd > 0)
                      _buildBarra(
                        'Transferencia USD',
                        _transferenciaUsd,
                        _efectivoUsd + _transferenciaUsd,
                        AppColores.metodoTransferencia,
                        Icons.credit_card_rounded,
                        moneda: 'USD',
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBarra(String titulo, double monto,
      double total, Color color, IconData icono,
      {String moneda = 'CUP', int? operaciones}) {
    final pct =
        total > 0 ? (monto / total * 100) : 0.0;
    // C1: Tarjeta del sistema (el Card crudo no adaptaba borde
    // ni sombra) y grises del sistema en la barra y el porcentaje.
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icono, color: color, size: 20),
              const SizedBox(width: 8),
              Text(
                titulo,
                style: AppTexto.titulo.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              // 1.36 H-B2 (136-631): el monto cuenta hasta
              // su valor al cambiar de periodo.
              MontoAnimado(
                valor: monto,
                formato: (v) => '${fmtMonto(v)} $moneda',
                style: AppTexto.titulo.copyWith(color: color),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadio.sm),
            // 136-631: la barra crece hasta su fracción.
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(
                  begin: 0, end: total > 0 ? monto / total : 0),
              duration: AppMovimiento.resuelta(
                  context, AppMovimiento.media),
              builder: (context, fraccion, _) =>
                  LinearProgressIndicator(
                value: fraccion,
                minHeight: 12,
                backgroundColor:
                    AppColores.borde(context).withValues(alpha: 0.3),
                valueColor:
                    AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            // F2-08: el % y, si se conoce, cuántas operaciones
            // forman la cifra.
            operaciones == null
                ? '${pct.toStringAsFixed(1)}%'
                : '${pct.toStringAsFixed(1)}% · $operaciones '
                    'pago${operaciones == 1 ? '' : 's'}',
            style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
          ),
        ],
      ),
    );
  }
}
