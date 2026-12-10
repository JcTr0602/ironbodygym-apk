// lib/ui/comparativa_mensual.dart
// v1.3.9 Sprint 3 (#7): comparativa mes actual vs anterior.
// MTD: compara día 1-N actual vs día 1-N anterior.
import 'package:flutter/material.dart';
import '../app_log.dart';
import '../auth.dart';
import '../negocio.dart';
import '../localdb.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'componentes.dart';

class ComparativaMensual extends StatefulWidget {
  const ComparativaMensual({super.key});

  @override
  State<ComparativaMensual> createState() =>
      _ComparativaMensualState();
}

class _Metrica {
  final String titulo;
  final double actual;
  final double anteriorMTD; // mismo corte de días
  final double anteriorTotal; // mes completo
  final IconData icono;
  // 1.25 T118 (F2-15): si la métrica es dinero se dice en el
  // dato, no comparando el título — que además mentía:
  // «Clientes activos» contaba clientes CON PAGO en el rango.
  final bool esMoneda;

  _Metrica({
    required this.titulo,
    required this.actual,
    required this.anteriorMTD,
    required this.anteriorTotal,
    required this.icono,
    this.esMoneda = true,
  });

  /// (1.36 H-A2 136-735) sin base no hay porcentaje: con el
  /// período anterior en 0 el delta es null y la tarjeta pinta
  /// «Sin base» — antes un mes que arrancaba de cero enseñaba
  /// «+100 %» inventado.
  double? get deltaPct {
    if (anteriorMTD == 0) return null;
    return ((actual - anteriorMTD) / anteriorMTD) * 100;
  }
}

class _ComparativaMensualState
    extends State<ComparativaMensual> {
  bool _cargando = true;
  List<_Metrica> _metricas = [];

  /// DES-NE-11: partición de las métricas — visibles como
  /// tarjeta y plegadas a una línea (cero en el mes actual
  /// y en el anterior completo).
  List<_Metrica> get _visibles => _metricas
      .where((m) => !(m.actual == 0 && m.anteriorTotal == 0))
      .toList();
  List<_Metrica> get _plegadas => _metricas
      .where((m) => m.actual == 0 && m.anteriorTotal == 0)
      .toList();
  String _mesActual = '';
  String _mesAnterior = '';
  // 1.36 H-B3 (136-734): error de carga con reintento.
  bool _errorCarga = false;
  // 1.36 H-B3 (136-738): años de la cabecera (el corte es MTD).
  int _anioActual = 0;
  int _anioAnterior = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<double> _sumarPagos(
      String desde, String hasta) async {
    // Yunque R4-M4-1: las mismas exclusiones que la vía
    // canónica (pagosDelPeriodo): la Cuenta a la Casa nunca
    // es ingreso y un pago cuya anulación sigue en cola ya
    // no es dinero — sin ellas, esta comparativa enseñaba
    // una cifra de «Mensualidades» que ninguna otra
    // superficie de la app muestra.
    final casas = await LocalDb.instance.idsCuentasCasa();
    final anuladosCola =
        await LocalDb.instance.pagosAnuladosEnCola();
    double total = 0;
    for (final p in await LocalDb.instance
        .mirrorPorFecha('pagos', 'fecha', desde, hasta)) {
      // P2#4: las cortesías no son ingreso.
      if ((p['metodo'] as String?) == 'cortesia') continue;
      if (p['casa'] == 1 || p['casa'] == true) continue;
      final cid = p['cliente_id'];
      final cidInt = cid is num
          ? cid.toInt()
          : (cid is String ? int.tryParse(cid) : null);
      if (cidInt != null && casas.contains(cidInt)) continue;
      if (esPagoAnulado(p, anuladosCola)) continue;
      total +=
          (p['monto'] as num?)?.toDouble() ?? 0;
    }
    return total;
  }

  Future<double> _sumarSuplementos(
      String desde, String hasta) async {
    // P2#4: ventasSuplementosCup() ya filtra CUP; se filtra por
    // rango en Dart y se usa precio*cant si falta el total. El
    // filtro de fiados lo añade otro agente en esa función, así
    // que se usa tal cual (sin duplicarlo aquí). Son métricas
    // separadas: no se inventa un total general.
    double total = 0;
    for (final v in await ventasSuplementosCup()) {
      // Yunque R4-M4-3: día de negocio Habana, no el
      // substring crudo del timestamp.
      final dia = fechaNegocioHabana(v['fecha']);
      if (dia.isEmpty) continue;
      if (dia.compareTo(desde) < 0 || dia.compareTo(hasta) > 0) {
        continue;
      }
      total += (v['total'] as num?)?.toDouble() ??
          ((v['precio'] as num?)?.toDouble() ?? 0) *
              ((v['cantidad'] as num?)?.toInt() ?? 0);
    }
    return total;
  }

  Future<int> _contarActivos(
      String desde, String hasta) async {
    // Clientes con pago en el rango.
    // (136-735) con las exclusiones canónicas de pagos, las
    // mismas de _sumarPagos/pagosDelPeriodo: cortesía, Casa
    // (fila o cuenta) y anulados (espejo o anulación en cola)
    // no hacen «activo» a nadie.
    final casas = await LocalDb.instance.idsCuentasCasa();
    final anuladosCola =
        await LocalDb.instance.pagosAnuladosEnCola();
    // 1.39 (G10-08, nº 87): un pago de cuenta de prueba no hace
    // «activo» a nadie en esta comparativa.
    final prueba = await idsClientesDePrueba();
    final vistos = <String>{};
    for (final p in await LocalDb.instance
        .mirrorPorFecha('pagos', 'fecha', desde, hasta)) {
      if ((p['metodo'] as String?) == 'cortesia') continue;
      if (p['casa'] == 1 || p['casa'] == true) continue;
      final cidCrudo = p['cliente_id'];
      final cidInt = cidCrudo is num
          ? cidCrudo.toInt()
          : (cidCrudo is String ? int.tryParse(cidCrudo) : null);
      if (cidInt != null && casas.contains(cidInt)) continue;
      if (cidInt != null && prueba.contains(cidInt)) continue;
      if (esPagoAnulado(p, anuladosCola)) continue;
      final cid = '${p['cliente_id'] ?? ''}';
      if (cid.isNotEmpty) vistos.add(cid);
    }
    return vistos.length;
  }

  Future<int> _contarNuevos(
      String desde, String hasta) async {
    int count = 0;
    for (final c in await LocalDb.instance
        .allMirror('clientes')) {
      if (esClienteEliminado(c)) continue; // v1.8.0: no es persona
      // 1.39 (G10-03, nº 83): la fecha de alta es la CANÓNICA
      // (fechaAltaCliente: creado ?? fecha_inscripcion, día de
      // negocio Habana) — antes se leían created_at/fecha_ingreso,
      // campos que el espejo no trae, y «clientes nuevos» contaba
      // SIEMPRE 0 en ambos meses. Y las cuentas de prueba no son
      // clientes nuevos del negocio.
      if (esClienteDePrueba(c)) continue;
      final dia = fechaAltaCliente(c);
      if (dia.isNotEmpty &&
          dia.compareTo(desde) >= 0 &&
          dia.compareTo(hasta) <= 0) {
        count++;
      }
    }
    return count;
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _errorCarga = false;
    });
    try {
      final hoy = ahoraHabana();
      final diaN = hoy.day;

      // Rangos
      final inicioMesActual =
          DateTime(hoy.year, hoy.month, 1);
      final finMesActualMTD = hoy; // hasta hoy

      final mesAnt = hoy.month == 1
          ? DateTime(hoy.year - 1, 12, 1)
          : DateTime(hoy.year, hoy.month - 1, 1);
      final finMesAntMTD = DateTime(
          mesAnt.year, mesAnt.month, diaN);
      // Ajustar si el mes anterior tiene menos días
      final ultimoDiaMesAnt = DateTime(
              mesAnt.year, mesAnt.month + 1, 1)
          .subtract(const Duration(days: 1));
      final finMTD = finMesAntMTD.isAfter(ultimoDiaMesAnt)
          ? ultimoDiaMesAnt
          : finMesAntMTD;
      final finMesAntTotal = ultimoDiaMesAnt;

      final desdeActual = _iso(inicioMesActual);
      final hastaActual = _iso(finMesActualMTD);
      final desdeAnt = _iso(mesAnt);
      final hastaAntMTD = _iso(finMTD);
      final hastaAntTotal = _iso(finMesAntTotal);

      const meses = [
        '',
        'ene',
        'feb',
        'mar',
        'abr',
        'may',
        'jun',
        'jul',
        'ago',
        'sep',
        'oct',
        'nov',
        'dic'
      ];

      final mensualActual =
          await _sumarPagos(desdeActual, hastaActual);
      final mensualAntMTD =
          await _sumarPagos(desdeAnt, hastaAntMTD);
      final mensualAntTotal =
          await _sumarPagos(desdeAnt, hastaAntTotal);

      final suplActual = await _sumarSuplementos(
          desdeActual, hastaActual);
      final suplAntMTD = await _sumarSuplementos(
          desdeAnt, hastaAntMTD);
      final suplAntTotal = await _sumarSuplementos(
          desdeAnt, hastaAntTotal);

      final cliActual = await _contarActivos(
          desdeActual, hastaActual);
      final cliAntMTD = await _contarActivos(
          desdeAnt, hastaAntMTD);
      // ARGON-RESTO-C (C2): el «total» del mes anterior de
      // «Clientes que pagaron» es el conteo del mes
      // anterior COMPLETO, como en las demás métricas —
      // _contarActivos cuenta clientes DISTINTOS, no suma
      // pagos: nadie se cuenta dos veces por pagar dos
      // veces. Antes la fila reusaba el MTD como total y
      // su línea «mes completo» comparaba contra el mismo
      // parcial (y con 0 parciales a mitad de mes, la
      // métrica se plegaba como «sin datos en ambos
      // meses» habiendo pagado clientes el mes anterior).
      final cliAntTotal = await _contarActivos(
          desdeAnt, hastaAntTotal);

      final nuevosActual = await _contarNuevos(
          desdeActual, hastaActual);
      final nuevosAntMTD =
          await _contarNuevos(desdeAnt, hastaAntMTD);
      final nuevosAntTotal = await _contarNuevos(
          desdeAnt, hastaAntTotal);

      if (mounted) {
        setState(() {
          _mesActual = meses[hoy.month];
          _mesAnterior = meses[mesAnt.month];
          _anioActual = hoy.year;
          _anioAnterior = mesAnt.year;
          _metricas = [
            _Metrica(
              titulo: 'Mensualidades',
              actual: mensualActual,
              anteriorMTD: mensualAntMTD,
              anteriorTotal: mensualAntTotal,
              icono: Icons.payments_rounded,
            ),
            _Metrica(
              titulo: 'Suplementos',
              actual: suplActual,
              anteriorMTD: suplAntMTD,
              anteriorTotal: suplAntTotal,
              icono: Icons.fitness_center_rounded,
            ),
            _Metrica(
              titulo: 'Clientes que pagaron',
              actual: cliActual.toDouble(),
              anteriorMTD: cliAntMTD.toDouble(),
              anteriorTotal: cliAntTotal.toDouble(),
              icono: Icons.people_rounded,
              esMoneda: false,
            ),
            _Metrica(
              titulo: 'Nuevos ingresos',
              actual: nuevosActual.toDouble(),
              anteriorMTD: nuevosAntMTD.toDouble(),
              anteriorTotal: nuevosAntTotal.toDouble(),
              icono: Icons.person_add_rounded,
              esMoneda: false,
            ),
          ];
          _cargando = false;
        });
      }
    } catch (e) {
      // 1.36 H-B3 (136-734): el fallo LIMPIA las métricas
      // (antes quedaban las del período anterior pintadas) y
      // se pinta EstadoError con reintento, no solo un snack.
      AppLog.error('ui', 'comparativa_mensual_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _cargando = false;
          _metricas = [];
          _errorCarga = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // P2#4: sin guarda de dueño, un entrenador veía cifras de caja.
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron(context, 'Comparativa Mensual'),
          // F2F-22 (113-15): el acceso solo-dueño se dice con el
          // componente de la casa, como en las hermanas.
          body: const EstadoVacio(
            icono: Icons.lock_rounded,
            titulo: 'Solo el dueño',
            subtitulo: 'Solo el dueño ve esta pantalla.',
          ));
    }
    return Scaffold(
      appBar: appBarIron(
        context,
        'Comparativa Mensual',
        acciones: [
          IconButton(
            // 1.36 H-B3 (136-738): tooltip del refresco.
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargar,
          ),
        ],
      ),
      body: _cargando
          // F2-20: carga del sistema, como las hermanas del frente.
          ? const EstadoCargando(texto: 'Cargando comparativa…')
          : _errorCarga
              ? Column(
                  children: [
                    // F2F-22 (113-09): la cabecera del período se
                    // queda también con el error, como en
                    // Entrenadores — no desaparece al fallar.
                    Padding(
                      padding: const EdgeInsets.all(AppEspacio.lg),
                      child: Text(
                        '$_mesActual $_anioActual (al día '
                        '${ahoraHabana().day} · corte MTD) vs '
                        '$_mesAnterior $_anioAnterior',
                        style: AppTexto.cuerpo.copyWith(
                            color: AppColores.textoSecundario(context)),
                      ),
                    ),
                    Expanded(
                      child: EstadoError(
                        titulo: 'No se pudo cargar la comparativa',
                        // F2F-22 (113-14): lectura local, no conexión.
                        detalle: 'Los datos se leen de este teléfono. '
                            'Vuelve a intentarlo.',
                        onReintentar: _cargar,
                      ),
                    ),
                  ],
                )
              : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  child: Text(
                    // 1.36 H-B3 (136-738): la cabecera dice
                    // AÑO y que el corte es MTD (mes hasta hoy).
                    '$_mesActual $_anioActual (al día '
                    '${ahoraHabana().day} · corte MTD) vs '
                    '$_mesAnterior $_anioAnterior',
                    style: AppTexto.cuerpo.copyWith(color: AppColores.textoSecundario(context)),
                  ),
                ),
                Expanded(
                  // F2-15: antes una rejilla 2×2 con
                  // childAspectRatio fijo (1.1): con el texto
                  // del sistema grande las tarjetas
                  // desbordaban. Ahora tarjetas a ancho
                  // completo con altura por contenido.
                  // DES-NE-11 (aprobada por Jc 2026-11-21):
                  // la métrica en cero en el mes actual Y en
                  // el anterior completo no se pinta como
                  // tarjeta: se pliega a una línea «Sin X en
                  // ambos meses» al final (Regla 4).
                  child: ListView.builder(
                    padding:
                        const EdgeInsets.symmetric(
                            horizontal: AppEspacio.lg),
                    itemCount: _visibles.length + _plegadas.length,
                    itemBuilder: (ctx, i) {
                      if (i < _visibles.length) {
                        return Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.md),
                          child: _buildTarjeta(_visibles[i]),
                        );
                      }
                      final m = _plegadas[i - _visibles.length];
                      return Padding(
                        padding: const EdgeInsets.only(
                            bottom: AppEspacio.sm),
                        child: Text(
                          'Sin ${m.titulo[0].toLowerCase()}'
                          '${m.titulo.substring(1)} en ambos meses',
                          style: AppTexto.secundario,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildTarjeta(_Metrica m) {
    final delta = m.deltaPct;
    final esPositivo = (delta ?? 0) >= 0;
    // F2-15: dinero con fmtMonto + «CUP» (antes '$' a mano
    // sin moneda, fuera del formato único de la casa).
    String fmt(double v) => m.esMoneda
        ? '${fmtMonto(v)} CUP'
        : '${v.toInt()}';

    // DES-NE-11: la tarjeta es la de la casa (Tarjeta), no
    // un Card crudo.
    // H-12 (Argón 1.38): sin Padding interior —
    // Tarjeta ya acolcha lg (16) por defecto y el
    // md (12) extra sumaba 28 dp por lado.
    return Tarjeta(
      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        mainAxisAlignment:
            MainAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(m.icono,
                  size: 18,
                  color: AppColores.textoSecundario(context)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  m.titulo,
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                  maxLines: 1,
                  overflow:
                      TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.xs),
          Text(
            fmt(m.actual),
            style: AppTexto.metrica.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppEspacio.xs),
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2),
                decoration: BoxDecoration(
                  color: delta == null
                      ? AppColores.textoSecundario(context)
                          .withValues(alpha: 0.12)
                      : esPositivo
                          ? AppColores.exito.withValues(alpha: 0.12)
                          : AppColores.error.withValues(alpha: 0.12),
                  borderRadius:
                      BorderRadius.circular(AppRadio.sm),
                ),
                child: Text(
                  // (136-735) sin base: rótulo, no porcentaje.
                  delta == null
                      ? 'Sin base'
                      : '${esPositivo ? '+' : ''}${delta.toStringAsFixed(1)}%',
                  style: AppTexto.metadato.copyWith(color: delta == null
                        ? AppColores.textoSecundario(context)
                        : esPositivo
                            ? AppColores.exitoOscuro
                            : AppColores.errorOscuro, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          // 1.25 T24: la cifra «Ant» es la del MISMO
          // corte que el % (antes era el mes anterior
          // COMPLETO junto a un % calculado al corte: se
          // veía «+32 %» con un «anterior» mayor que el
          // actual). El mes completo queda como dato
          // secundario, rotulado como tal.
          Text(
            'Ant. al mismo corte: ${fmt(m.anteriorMTD)}',
            style: AppTexto.minuscula.copyWith(color: AppColores.textoSecundario(context)),
          ),
          if (m.anteriorTotal != m.anteriorMTD)
            Text(
              'Mes anterior completo: ${fmt(m.anteriorTotal)}',
              style: AppTexto.minuscula.copyWith(color: AppColores.textoSecundario(context)),
            ),
        ],
      ),
    );
  }
}
