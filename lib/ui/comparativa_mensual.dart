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

/// F-2 (1.50): EL predicado de exclusión de la comparativa
/// — UNO para la suma de «Mensualidades» y para el conteo
/// de «Clientes que pagaron»: cortesía, Casa (fila o
/// cuenta), anulado (espejo o anulación en cola) y cuenta
/// de PRUEBA quedan fuera de AMBAS métricas. Antes la
/// suma no excluía la prueba y un pago de prueba inflaba
/// «Mensualidades» sin contar como cliente. PURO.
bool pagoFueraDeComparativa(Map<String, dynamic> p, Set<int> casas,
    Set<int> anuladosCola, Set<int> prueba) {
  if ((p['metodo'] as String?) == 'cortesia') return true;
  if (p['casa'] == 1 || p['casa'] == true) return true;
  final cidCrudo = p['cliente_id'];
  final cidInt = cidCrudo is num
      ? cidCrudo.toInt()
      : (cidCrudo is String ? int.tryParse(cidCrudo) : null);
  if (cidInt != null && casas.contains(cidInt)) return true;
  if (cidInt != null && prueba.contains(cidInt)) return true;
  if (esPagoAnulado(p, anuladosCola)) return true;
  return false;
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
  // 1.50 (A9f-21): el día de corte se FIJA al iniciar la
  // carga (antes la cabecera lo recalculaba en cada build
  // y el período solo se asignaba en el éxito: la primera
  // pantalla de error pintaba huecos y «0»).
  int _diaCorte = 0;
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

  // 1.49 (A9f-12): el formateador es isoDia (tiempo.dart).
  String _iso(DateTime d) => isoDia(d);

  // 1.49 (A9f-01): los conjuntos de exclusión se leen UNA vez
  // por carga y se comparten entre métricas (antes cada
  // llamada a _sumarPagos/_contarActivos los releía: 6 lecturas
  // de cada uno por carga).
  Future<({Set<int> casas, Set<int> anuladosCola, Set<int> prueba})>
      _exclusiones() async {
    return (
      casas: await LocalDb.instance.idsCuentasCasa(),
      anuladosCola: await LocalDb.instance.pagosAnuladosEnCola(),
      prueba: await idsClientesDePrueba(),
    );
  }

  /// ¿El pago queda FUERA de la suma de «Mensualidades»?
  /// Yunque R4-M4-1: las mismas exclusiones que la vía
  /// canónica (pagosDelPeriodo): la Cuenta a la Casa nunca
  /// es ingreso y un pago cuya anulación sigue en cola ya
  /// no es dinero — sin ellas, esta comparativa enseñaba
  /// una cifra de «Mensualidades» que ninguna otra
  /// superficie de la app muestra. P2#4: las cortesías no
  /// son ingreso.
  /// F-2 (1.50): el predicado es UNO — este delega en
  /// _pagoFueraDeActivos, que también excluye las cuentas
  /// de PRUEBA: la suma no las excluía y un pago de prueba
  /// inflaba «Mensualidades» mientras «Clientes que
  /// pagaron» no lo contaba.
  bool _pagoFueraDeSuma(Map<String, dynamic> p, Set<int> casas,
          Set<int> anuladosCola, Set<int> prueba) =>
      _pagoFueraDeActivos(p, casas, anuladosCola, prueba);

  Future<double> _sumarPagos(String desde, String hasta,
      Set<int> casas, Set<int> anuladosCola, Set<int> prueba) async {
    double total = 0;
    for (final p in await LocalDb.instance
        .mirrorPorFecha('pagos', 'fecha', desde, hasta)) {
      if (_pagoFueraDeSuma(p, casas, anuladosCola, prueba)) continue;
      total +=
          (p['monto'] as num?)?.toDouble() ?? 0;
    }
    return total;
  }

  /// 1.49 (A9f-01): la suma del mes anterior en sus DOS cortes
  /// (MTD y mes completo) en UNA sola lectura del rango
  /// completo: el corte MTD es un subconjunto del completo
  /// (mismo desde, hasta menor) y el día de negocio de cada
  /// fila — el mismo que mirrorPorFecha usó para filtrarla —
  /// decide a qué cortes suma. Antes se leía el rango MTD y
  /// OTRA VEZ el completo, releyendo el solape entero.
  Future<({double mtd, double total})> _sumarPagosAnterior(
      String desde,
      String hastaMTD,
      String hastaTotal,
      Set<int> casas,
      Set<int> anuladosCola,
      Set<int> prueba) async {
    double mtd = 0;
    double total = 0;
    for (final p in await LocalDb.instance
        .mirrorPorFecha('pagos', 'fecha', desde, hastaTotal)) {
      if (_pagoFueraDeSuma(p, casas, anuladosCola, prueba)) continue;
      final monto = (p['monto'] as num?)?.toDouble() ?? 0;
      total += monto;
      final dia = fechaNegocioHabana(p['fecha']);
      if (dia.compareTo(hastaMTD) <= 0) mtd += monto;
    }
    return (mtd: mtd, total: total);
  }

  /// 1.49 (A9f-01): las ventas de suplementos se leen UNA vez
  /// y se suman los tres rangos en la misma pasada (antes
  /// ventasSuplementosCup() corría entera por rango: 3 veces).
  Future<List<double>> _sumarSuplementosMulti(
      List<({String desde, String hasta})> rangos) async {
    // P2#4: ventasSuplementosCup() ya filtra CUP; se filtra por
    // rango en Dart y se usa precio*cant si falta el total. El
    // filtro de fiados lo añade otro agente en esa función, así
    // que se usa tal cual (sin duplicarlo aquí). Son métricas
    // separadas: no se inventa un total general.
    final totales = List<double>.filled(rangos.length, 0);
    for (final v in await ventasSuplementosCup()) {
      // Yunque R4-M4-3: día de negocio Habana, no el
      // substring crudo del timestamp.
      final dia = fechaNegocioHabana(v['fecha']);
      if (dia.isEmpty) continue;
      final monto = (v['total'] as num?)?.toDouble() ??
          ((v['precio'] as num?)?.toDouble() ?? 0) *
              ((v['cantidad'] as num?)?.toInt() ?? 0);
      for (var i = 0; i < rangos.length; i++) {
        if (dia.compareTo(rangos[i].desde) >= 0 &&
            dia.compareTo(rangos[i].hasta) <= 0) {
          totales[i] += monto;
        }
      }
    }
    return totales;
  }

  /// ¿El pago no hace «activo» a su cliente? (136-735) con las
  /// exclusiones canónicas de pagos, las mismas de
  /// _sumarPagos/pagosDelPeriodo: cortesía, Casa (fila o
  /// cuenta) y anulados (espejo o anulación en cola) no hacen
  /// «activo» a nadie. 1.39 (G10-08, nº 87): un pago de cuenta
  /// de prueba tampoco.
  /// F-2 (1.50): delega en el predicado ÚNICO de la pantalla
  /// (pagoFueraDeComparativa), el mismo de la suma.
  bool _pagoFueraDeActivos(Map<String, dynamic> p, Set<int> casas,
          Set<int> anuladosCola, Set<int> prueba) =>
      pagoFueraDeComparativa(p, casas, anuladosCola, prueba);

  Future<int> _contarActivos(String desde, String hasta,
      Set<int> casas, Set<int> anuladosCola, Set<int> prueba) async {
    // Clientes con pago en el rango.
    final vistos = <String>{};
    for (final p in await LocalDb.instance
        .mirrorPorFecha('pagos', 'fecha', desde, hasta)) {
      if (_pagoFueraDeActivos(p, casas, anuladosCola, prueba)) {
        continue;
      }
      final cid = '${p['cliente_id'] ?? ''}';
      if (cid.isNotEmpty) vistos.add(cid);
    }
    return vistos.length;
  }

  /// 1.49 (A9f-01): «Clientes que pagaron» del mes anterior en
  /// sus dos cortes con UNA lectura del rango completo (como
  /// _sumarPagosAnterior): el conjunto MTD es subconjunto del
  /// completo y cada fila entra en el MTD si su día de negocio
  /// no pasa del corte.
  Future<({int mtd, int total})> _contarActivosAnterior(
      String desde,
      String hastaMTD,
      String hastaTotal,
      Set<int> casas,
      Set<int> anuladosCola,
      Set<int> prueba) async {
    final vistosMTD = <String>{};
    final vistosTotal = <String>{};
    for (final p in await LocalDb.instance
        .mirrorPorFecha('pagos', 'fecha', desde, hastaTotal)) {
      if (_pagoFueraDeActivos(p, casas, anuladosCola, prueba)) {
        continue;
      }
      final cid = '${p['cliente_id'] ?? ''}';
      if (cid.isEmpty) continue;
      vistosTotal.add(cid);
      final dia = fechaNegocioHabana(p['fecha']);
      if (dia.compareTo(hastaMTD) <= 0) vistosMTD.add(cid);
    }
    return (mtd: vistosMTD.length, total: vistosTotal.length);
  }

  /// 1.49 (A9f-01): «Nuevos ingresos» de los tres rangos con
  /// UNA sola lectura del espejo de clientes (antes allMirror
  /// corría entero por rango: 3 veces).
  Future<List<int>> _contarNuevosMulti(
      List<({String desde, String hasta})> rangos) async {
    final conteos = List<int>.filled(rangos.length, 0);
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
      if (dia.isEmpty) continue;
      for (var i = 0; i < rangos.length; i++) {
        if (dia.compareTo(rangos[i].desde) >= 0 &&
            dia.compareTo(rangos[i].hasta) <= 0) {
          conteos[i]++;
        }
      }
    }
    return conteos;
  }

  // 1.50 (A9f-20): generación de carga — sin ella, dos
  // cargas solapadas (refresco sobre refresco) publicaban
  // en orden inverso y la vieja pisaba la nueva.
  int _genCarga = 0;

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    // 1.50 (A9f-21): el período INTENTADO (mes/año de
    // ambos lados y día de corte) se fija al INICIAR la
    // carga, no solo al tener éxito: la pantalla de error
    // nace rotulada con su período real.
    final hoyIni = ahoraHabana();
    final mesAntIni = hoyIni.month == 1
        ? DateTime(hoyIni.year - 1, 12, 1)
        : DateTime(hoyIni.year, hoyIni.month - 1, 1);
    const mesesIni = [
      '', 'ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul',
      'ago', 'sep', 'oct', 'nov', 'dic'
    ];
    setState(() {
      _cargando = true;
      _errorCarga = false;
      _mesActual = mesesIni[hoyIni.month];
      _mesAnterior = mesesIni[mesAntIni.month];
      _anioActual = hoyIni.year;
      _anioAnterior = mesAntIni.year;
      _diaCorte = hoyIni.day;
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

      // 1.50 (A9f-21): la tabla de meses vive ahora al
      // inicio de _cargar (mesesIni), donde se fija el
      // período intentado.

      // 1.49 (A9f-01): exclusiones leídas una vez; el mes
      // anterior se lee UNA vez por métrica en su rango
      // completo y el corte MTD sale de la misma pasada.
      final exc = await _exclusiones();
      final mensualActual = await _sumarPagos(desdeActual,
          hastaActual, exc.casas, exc.anuladosCola, exc.prueba);
      final mensualAnt = await _sumarPagosAnterior(
          desdeAnt,
          hastaAntMTD,
          hastaAntTotal,
          exc.casas,
          exc.anuladosCola,
          exc.prueba);
      final mensualAntMTD = mensualAnt.mtd;
      final mensualAntTotal = mensualAnt.total;

      final supl = await _sumarSuplementosMulti([
        (desde: desdeActual, hasta: hastaActual),
        (desde: desdeAnt, hasta: hastaAntMTD),
        (desde: desdeAnt, hasta: hastaAntTotal),
      ]);
      final suplActual = supl[0];
      final suplAntMTD = supl[1];
      final suplAntTotal = supl[2];

      final cliActual = await _contarActivos(desdeActual,
          hastaActual, exc.casas, exc.anuladosCola, exc.prueba);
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
      final cliAnt = await _contarActivosAnterior(
          desdeAnt,
          hastaAntMTD,
          hastaAntTotal,
          exc.casas,
          exc.anuladosCola,
          exc.prueba);
      final cliAntMTD = cliAnt.mtd;
      final cliAntTotal = cliAnt.total;

      final nuevos = await _contarNuevosMulti([
        (desde: desdeActual, hasta: hastaActual),
        (desde: desdeAnt, hasta: hastaAntMTD),
        (desde: desdeAnt, hasta: hastaAntTotal),
      ]);
      final nuevosActual = nuevos[0];
      final nuevosAntMTD = nuevos[1];
      final nuevosAntTotal = nuevos[2];

      // 1.50 (A9f-20): solo publica la carga vigente.
      if (mounted && gen == _genCarga) {
        setState(() {
          // 1.50 (A9f-21): el período ya quedó fijado al
          // iniciar la carga; aquí solo viajan las métricas.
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
      // 1.50 (A9f-20): el fallo de una carga superada no
      // limpia ni marca error sobre la vigente.
      if (mounted && gen == _genCarga) {
        setState(() {
          _cargando = false;
          _metricas = [];
          _errorCarga = true;
        });
      }
    }
  }

  @override
  /// 1.49 (A9f-13): la cabecera del período, ÚNICA: la
  /// pintaban copiada la rama de error y la de éxito.
  Widget _cabeceraPeriodo(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppEspacio.lg),
      child: Text(
        // 1.36 H-B3 (136-738): la cabecera dice
        // AÑO y el corte de la comparación.
        // F2F-22 (113-09): también con el error, como en
        // Entrenadores — no desaparece al fallar.
        // 20×20 (S07-21, grupo «reportes-claros», decisión
        // recogida del formulario de Jc del 2026-12-16):
        // fuera la jerga «MTD» — la cabecera dice en llano
        // la base de las cifras: cada mes se cuenta hasta
        // el mismo día.
        '$_mesActual $_anioActual (hasta el día '
        // 1.50 (A9f-21): el día fijado al cargar, no el
        // reloj recalculado en cada build.
        '$_diaCorte) vs '
        '$_mesAnterior $_anioAnterior (hasta el día '
        '$_diaCorte)',
        style: AppTexto.cuerpo.copyWith(
            color: AppColores.textoSecundario(context)),
      ),
    );
  }

  Widget build(BuildContext context) {
    // P2#4: sin guarda de dueño, un entrenador veía cifras de caja.
    if (!AuthService().isOwner) {
      // F2F-22 (113-15): el acceso solo-dueño se dice con el
      // componente de la casa, como en las hermanas.
      return pantallaSoloDueno(
          appBar: appBarIron( 'Comparativa Mensual'),
          subtitulo: 'Solo el dueño ve esta pantalla.');
    }
    return Scaffold(
      appBar: appBarIron(
        'Comparativa Mensual',
        acciones: [
          IconButton(
            // 1.36 H-B3 (136-738): tooltip del refresco.
            // 1.50 (A9f-20): deshabilitado durante la carga.
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargando ? null : _cargar,
          ),
        ],
      ),
      body: _cargando
          // F2-20: carga del sistema, como las hermanas del frente.
          ? const EstadoCargando(texto: 'Cargando comparativa…')
          : _errorCarga
              ? Column(
                  children: [
                    _cabeceraPeriodo(context),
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
                _cabeceraPeriodo(context),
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
