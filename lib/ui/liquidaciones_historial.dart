/// (M2-BC B5) «Últimas liquidaciones»: vista ÚNICA del
/// historial de liquidaciones de caja de todos los
/// entrenadores (antes vivía solo dentro del detalle de
/// cada uno), con búsqueda por entrenador y filtro por mes.
/// Responder «¿cuándo liquidó Gabriel lo de la semana
/// pasada?» deja de exigir entrar entrenador por entrenador.
/// Solo lectura: tocar una fila abre el arqueo de ese
/// entrenador, donde vive el detalle y la acción.
library;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../caja_reglas.dart';
import '../errores_sync.dart';
import '../negocio.dart';
import '../nomina_calc.dart';
import '../tiempo.dart' show mesNegocioHabana;
import 'app_bar.dart';
import 'arqueo.dart';
import 'componentes.dart';
import 'diseno.dart';

class LiquidacionesHistorialScreen extends StatefulWidget {
  const LiquidacionesHistorialScreen({super.key});

  @override
  State<LiquidacionesHistorialScreen> createState() =>
      _LiquidacionesHistorialScreenState();
}

class _LiquidacionesHistorialScreenState
    extends State<LiquidacionesHistorialScreen> {
  bool _cargando = true;
  // Yunque de App 1.31 (C1-3): el fallo de carga se PINTA
  // como error, no como «sin liquidaciones».
  String? _falloCarga;
  List<Map<String, dynamic>> _todas = [];
  final _busquedaCtrl = TextEditingController();
  String _mes = ''; // '' = todos los meses

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final filas = await todasLasLiquidaciones();
      if (mounted) {
        setState(() {
          _todas = filas;
          _falloCarga = null;
          _cargando = false;
        });
      }
    } catch (e) {
      // Yunque de App 1.31 (C1-3): bitácora + error visible.
      AppLog.error('liquidaciones', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          // 1.36 H-B3 (136-812): el detalle del EstadoError
          // va amable; el crudo ya quedó en la bitácora.
          _falloCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  /// Meses presentes en el historial (yyyy-MM, descendente).
  /// 1.37 (137-07, ADJ-22 F24): el mes sale de la fecha de
  /// negocio (La Habana), no del prefijo crudo de `creada_en`
  /// (UTC): una liquidación del 31 por la noche pertenece al
  /// mes habanero del 31, como la fecha que se pinta.
  List<String> get _meses {
    final s = <String>{
      for (final h in _todas)
        if (mesNegocioHabana(h['creada_en']).isNotEmpty)
          mesNegocioHabana(h['creada_en']),
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    return s;
  }

  List<Map<String, dynamic>> get _visibles {
    final q = _busquedaCtrl.text.trim().toLowerCase();
    return [
      for (final h in _todas)
        if ((_mes.isEmpty ||
                mesNegocioHabana(h['creada_en']) == _mes) &&
            (q.isEmpty ||
                '${h['entrenador_nombre'] ?? ''}'
                    .toLowerCase()
                    .contains(q)))
          h,
    ];
  }

  String _etiquetaMes(String mes) {
    // yyyy-MM → «MM/yyyy» sin depender de intl.
    if (mes.length < 7) return mes;
    return '${mes.substring(5, 7)}/${mes.substring(0, 4)}';
  }

  /// 1.34 (C-48 · G-04): nombre del mes para el botón y la
  /// hoja («Octubre 2026»): la forma que el diseño C-48 usa
  /// en su ejemplo («Mes · Octubre 2026»).
  String _nombreMes(String mes) {
    const nombres = [
      'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
      'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
      'Diciembre',
    ];
    if (mes.length < 7) return mes;
    final m = int.tryParse(mes.substring(5, 7)) ?? 0;
    if (m < 1 || m > 12) return _etiquetaMes(mes);
    return '${nombres[m - 1]} ${mes.substring(0, 4)}';
  }

  /// G07-7 (desbloqueo lote 141): el selector de meses es
  /// el SelectorIron de la casa (patrón DIS-05), en la fila
  /// del buscador — fuera el botón propio con su hoja de
  /// radios a mano (C-48). El panel del SelectorIron ya
  /// trae radio, elegida en marca y cierre al tocar; los
  /// meses van en el mismo orden descendente de siempre y
  /// la opción '' se lee «Todos».
  Widget _selectorMes() {
    return SelectorIron<String>(
      valor: _mes,
      etiqueta: 'Mes',
      tituloPanel: 'Mes',
      opciones: [
        const OpcionSelector('', 'Todos'),
        // F2G-18 (124-11): la forma CORTA documentada en este
        // archivo (nombreMesBoton) — a 360 dp el nombre entero
        // elidía el año.
        for (final m in _meses) OpcionSelector(m, nombreMesBoton(m)),
      ],
      alCambiar: (v) => setState(() => _mes = v ?? ''),
    );
  }

  Widget _fila(Map<String, dynamic> h) {
    // P-GES-21 (1.48): el dato AUSENTE ya no se convierte en
    // 0/CUP — se pinta «sin dato»; y el estado pasa por la
    // etiqueta cerrada de caja_reglas (un estado desconocido
    // o anulado jamás se pinta «Liquidado»).
    final entregado = montoHistorial(h['monto_entregado']);
    final esperado = montoHistorial(h['monto_esperado']);
    final arrastreDato = montoHistorial(h['saldo_arrastre']);
    final arrastre = arrastreDato ?? 0;
    // DIN2-2-24 (1.49): la moneda AUSENTE se pinta «sin
    // dato», como los montos (P-GES-21) — una liquidación
    // USD legada sin campo moneda se auditaba como CUP.
    final monedaCruda = '${h['moneda'] ?? ''}'.trim();
    final moneda = monedaCruda.isEmpty ? 'sin dato' : monedaCruda;
    // DIN2-2-24: fila que no cuadra — con los tres datos
    // presentes, esperado − entregado debe ser el
    // arrastre guardado; si no, la fila se SEÑALA en la
    // auditoría en vez de parecer cuadrada.
    final noCuadra = esperado != null &&
        entregado != null &&
        arrastreDato != null &&
        ((esperado - entregado) - arrastreDato).abs() > 0.01;
    final etiquetaEstado =
        etiquetaEstadoLiquidacion('${h['estado'] ?? ''}');
    final parcial = etiquetaEstado == 'Parcial';
    final falta = parcial
        ? faltaLiquidacion(esperado: esperado, entregado: entregado)
        : null;
    final tid =
        int.tryParse('${h['entrenador_telegram_id'] ?? ''}');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        onTap: tid == null
            ? null
            : () async {
                await Navigator.of(context).push(
                  RutaIron(
                    builder: (_) => DetalleArqueoScreen(
                      telegramId: tid,
                      nombre: '${h['entrenador_nombre'] ?? ''}',
                    ),
                  ),
                );
                _cargar();
              },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${h['entrenador_nombre'] ?? 'Entrenador'}',
                    style: AppTexto.subtitulo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  entregado == null
                      ? 'sin dato'
                      : '${fmtMonto(entregado)} $moneda',
                  // UI136-06: cifras tabulares (tnum).
                  // F2G-18 (124-12): con el TOKEN de cifra de la
                  // casa, no un TextStyle desnudo sin tamaño/color.
                  style: AppTexto.conTabulares(AppTexto.subtitulo
                      .copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: AppEspacio.sm),
                // SL-5 G07-8: chip de estado de la casa
                // (ChipEstado), no un Container a mano.
                // P-GES-21: la palabra sale de la etiqueta
                // cerrada; solo «Liquidado» va en éxito.
                ChipEstado.semantico(
                  texto: etiquetaEstado,
                  significado: etiquetaEstado == 'Liquidado'
                      ? SignificadoChip.exito
                      : etiquetaEstado == 'Anulado'
                          ? SignificadoChip.error
                          : SignificadoChip.alerta,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Esperado: ${esperado == null ? 'sin dato' : '${fmtMonto(esperado)} $moneda'}'
              '${falta != null ? ' · Falta: ${fmtMonto(falta)} $moneda' : ''}'
              '${arrastre > 0 ? ' · Arrastre: ${fmtMonto(arrastre)} $moneda' : ''}',
              // UI136-06: cifras tabulares (tnum).
              style: AppTexto.conTabulares(AppTexto.metadato
                  .copyWith(
                      color: AppColores.textoSecundario(context))),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            // DIN2-2-24: la fila inconsistente se señala.
            if (noCuadra)
              Text(
                '⚠️ Los importes no cuadran: esperado − '
                'entregado no es el arrastre guardado.',
                style: AppTexto.metadato.copyWith(
                    color: AppColores.alertaTexto(context),
                    fontWeight: FontWeight.w700),
              ),
            Text(
              '${fmtFecha('${h['creada_en'] ?? ''}')}'
              '${(h['nota'] as String?)?.isNotEmpty == true ? ' · ${h['nota']}' : ''}',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            // F2G-18 (124-14): la tarjeta sin detalle navegable
            // lo DICE — no es idéntica a las tocables en silencio.
            if (tid == null)
              Text(
                'Sin detalle disponible',
                style: AppTexto.minuscula.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron(context, 'Últimas liquidaciones'),
        body: const EstadoVacio(
            icono: Icons.lock_rounded,
            titulo: 'Solo el dueño',
            subtitulo:
                'Solo el dueño puede ver el historial de liquidaciones.'),
      );
    }
    final visibles = _visibles;
    return Scaffold(
      appBar: appBarIron(context, 'Últimas liquidaciones'),
      body: Column(
        children: [
          // UI136-02: sin SyncBanner propio — el estado de sync
          // se dice una sola vez, en el marco (Regla 6).
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.md, AppEspacio.lg, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
              controller: _busquedaCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Buscar por entrenador',
                prefixIcon: Icon(Icons.search_rounded),
                border: OutlineInputBorder(),
              ),
                  ),
                ),
                // F2G-18 (124-11): el selector no aparece y
                // desaparece con los datos: estable si hay meses.
                if (_meses.isNotEmpty) ...[
                  const SizedBox(width: AppEspacio.sm),
                  Flexible(child: _selectorMes()),
                ],
              ],
            ),
          ),
          Expanded(
            child: _cargando
                ? const EstadoCargando(
                    texto: 'Cargando liquidaciones…')
                : _falloCarga != null
                    ? EstadoError(
                        detalle: _falloCarga,
                        onReintentar: _cargar,
                      )
                    : RefrescoIron(
                    onRefresh: _cargar,
                    child: visibles.isEmpty
                        ? ListView(
                            children: [
                              // F2G-18 (124-09): el vacío distingue
                              // nunca-hubo de búsqueda/mes sin
                              // coincidencias, con su salida.
                              if (_busquedaCtrl.text.trim().isNotEmpty)
                                EstadoVacio(
                                  icono: Icons.search_off_rounded,
                                  titulo:
                                      'Sin liquidaciones para esa búsqueda.',
                                  textoAccion: 'Limpiar búsqueda',
                                  onAccion: () {
                                    _busquedaCtrl.clear();
                                    setState(() {});
                                  },
                                )
                              else if (_mes.isNotEmpty)
                                EstadoVacio(
                                  icono: Icons.receipt_long_rounded,
                                  titulo:
                                      'Sin liquidaciones en ese mes.',
                                  textoAccion: 'Ver todos los meses',
                                  onAccion: () =>
                                      setState(() => _mes = ''),
                                )
                              else
                                const EstadoVacio(
                                  icono: Icons.receipt_long_rounded,
                                  titulo:
                                      'Todavía no hay liquidaciones.',
                                ),
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.all(AppEspacio.lg),
                            itemCount: visibles.length,
                            itemBuilder: (_, i) => _fila(visibles[i]),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Yunque 2.34 (F-7): nombre del mes para el BOTÓN de
/// Liquidaciones — si el nombre supera 8 letras se abrevia
/// a 3 («septiembre» → «sep 2026»): con el nombre entero, el
/// año se elidía del botón a 360 dp × 1.3 («Mes ·
/// Septiembre 20…»). La hoja de meses conserva los nombres
/// completos. PURO.
String nombreMesBoton(String mes) {
  const nombres = [
    'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
    'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
    'Diciembre',
  ];
  const cortos = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun',
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];
  if (mes.length < 7) return mes;
  final m = int.tryParse(mes.substring(5, 7)) ?? 0;
  // Fuera de rango: la misma salida de _etiquetaMes.
  if (m < 1 || m > 12) {
    return '${mes.substring(5, 7)}/${mes.substring(0, 4)}';
  }
  final nombre = nombres[m - 1];
  final anio = mes.substring(0, 4);
  return nombre.length > 8 ? '${cortos[m - 1]} $anio' : '$nombre $anio';
}
