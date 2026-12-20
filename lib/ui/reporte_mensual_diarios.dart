/// v1.3.2: resumen mensual de pagos diarios.
/// Por turno (mañana/tarde) y por entrenador, con selector de mes.
/// Solo pagos diarios: las mensualidades tienen sus propios reportes.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import '../app_log.dart';
import '../errores_sync.dart';

class ReporteMensualDiariosScreen extends StatefulWidget {
  const ReporteMensualDiariosScreen({super.key});

  @override
  State<ReporteMensualDiariosScreen> createState() =>
      _ReporteMensualDiariosScreenState();
}

class _ReporteMensualDiariosScreenState
    extends State<ReporteMensualDiariosScreen> {
  bool _cargando = true;

  /// 1.25 T72: día tocado en el gráfico diario (null =
  /// se muestra el mejor día).
  int? _diaSel;
  // Argón stats MEDIO: DateTime.now() local en vez de hora Habana
  // (el último día del mes después de las 7-8 PM abría el mes
  // siguiente en teléfonos con zona distinta).
  DateTime _mes = DateTime(
      ahoraHabana().year, ahoraHabana().month);
  Map<String, dynamic> _datos = {};
  // 1.39 G-A-46: la última carga falló — el build pinta
  // el error, no «Total del mes: 0 CUP · 0 días».
  // 1.50 (A5e-18): guarda el DIAGNÓSTICO, no un bool — la
  // lectura es de la BD local y el «Revisa la conexión…»
  // fijo era mentira para un fallo de SQLite del teléfono.
  String? _errorCarga;
  // 1.50 (A5e-15): token de generación de la carga — una
  // respuesta lenta del mes anterior no se pinta bajo el
  // rótulo del mes nuevo.
  int _genCarga = 0;

  static const _meses = [
    'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
    'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
    'Diciembre',
  ];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // A5e-15: cada arranque invalida a las cargas anteriores.
    final gen = ++_genCarga;
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos(gen);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.39 G-A-46: y se VE (espejo de comparativa_mensual).
      // A5e-15: solo si esta carga sigue vigente.
      // A5e-18: con el diagnóstico real de la lectura local.
      if (mounted && gen == _genCarga) {
        setState(() => _errorCarga =
            'No se pudieron leer los pagos diarios guardados '
            'en este teléfono: ${mensajeErrorAmable(e)}');
      }
    } finally {
      if (mounted && gen == _genCarga && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int gen) async {
    setState(() => _cargando = true);
    // A5e-15: el mes se CONGELA antes del await — si el dueño
    // cambia de mes mientras esta lectura corre, sus datos no
    // aterrizan bajo el rótulo del mes nuevo.
    final mes = _mes;
    // Argón stats MENOR: la pantalla la abre también el entrenador
    // desde Pago diario. El dueño ve todo; el entrenador, solo lo
    // suyo (resumenMensualDiarios ya soporta soloTelegramId; -1 si
    // no hay id, para no mostrar nada en vez de todo).
    final datos = await resumenMensualDiarios(mes.year, mes.month,
        soloTelegramId: AuthService().isOwner
            ? null
            : (AuthService().telegramId ?? -1));
    if (mounted && gen == _genCarga) {
      setState(() {
        _datos = datos;
        _errorCarga = null;
        _cargando = false;
      });
    }
  }

  /// 1.25 T72: las barras de los días del mes en curso.
  Widget _graficoDias(Map<String, dynamic> porDia) {
    final diasEnMes =
        DateTime(_mes.year, _mes.month + 1, 0).day;
    final serie = serieDiasReporte(porDia, _mes.year,
        _mes.month, diasEnMes);
    final mejor = mejorDiaReporte(serie);
    var maximo = 0.0;
    for (final v in serie) {
      if (v > maximo) maximo = v;
    }
    // Argón 1.25 MEDIA: una selección de un mes más
    // largo (día 31) no puede indexar la serie de un
    // mes corto (RangeError al pintar el rótulo).
    final sel = (_diaSel != null && _diaSel! <= serie.length)
        ? _diaSel
        : null;
    final diaRotulo = sel ?? (mejor >= 0 ? mejor + 1 : null);
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Diarios por día',
                    style: AppTexto.subtitulo),
              ),
              if (mejor >= 0)
                Text('★ Mejor día: ${mejor + 1}',
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.naranja,
                        fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          // 20×20 (S07-08, grupo «reportes-claros», decisión
          // recogida del formulario de Jc del 2026-12-16):
          // la selección se sigue también ARRASTRANDO el
          // dedo sobre el gráfico, no solo tocando barra a
          // barra. Un solo detector sobre la fila entera:
          // el toque y el arrastre horizontal calculan el
          // día desde la posición (diaEnGraficoDiarios).
          // SL-5B G07-9 se conserva: la zona sensible de
          // cada día sigue siendo su columna completa de
          // 64 dp de alto, no la barra visual.
          LayoutBuilder(
            builder: (ctxFila, consFila) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => setState(() => _diaSel =
                  diaEnGraficoDiarios(d.localPosition.dx,
                      consFila.maxWidth, serie.length)),
              onHorizontalDragStart: (d) => setState(() =>
                  _diaSel = diaEnGraficoDiarios(
                      d.localPosition.dx,
                      consFila.maxWidth,
                      serie.length)),
              onHorizontalDragUpdate: (d) => setState(() =>
                  _diaSel = diaEnGraficoDiarios(
                      d.localPosition.dx,
                      consFila.maxWidth,
                      serie.length)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < serie.length; i++)
                    Expanded(
                      child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 1),
                      child: SizedBox(
                        height: 64,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          // 1.36 H-C3 (136-1044, GF-080): la
                          // barra crece animada (mismo patrón
                          // que las del Dashboard).
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(
                                'rep-mensual-${_mes.year}-${_mes.month}-$i-${serie[i]}'),
                            tween: Tween(begin: 0, end: 1),
                            duration: AppMovimiento.larga,
                            curve: AppMovimiento.curvaSuave,
                            builder: (ctx, f, _) => Container(
                              // F2E-37: altura estrictamente
                              // proporcional — un día sin
                              // registro vale 0 y NO dibuja
                              // barra (fuera el suelo de 8 dp
                              // que afirmaba actividad).
                              height: (maximo > 0
                                      ? serie[i] / maximo * 64
                                      : 0) *
                                  f,
                              decoration: BoxDecoration(
                                // F2E-38: la selección manda
                                // sobre el «mejor día» (antes
                                // `i == mejor` la ocultaba).
                                color: sel == i + 1
                                    ? AppColores.naranja
                                    : i == mejor
                                        ? AppColores.naranja
                                            .withValues(alpha: 0.85)
                                        : AppColores.naranja
                                            .withValues(alpha: 0.35),
                                borderRadius:
                                    const BorderRadius.vertical(
                                        top: Radius.circular(2)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(
            diaRotulo == null
                ? 'Sin registros este mes'
                : 'Día $diaRotulo: '
                    '${fmtMonto(serie[diaRotulo - 1])} CUP'
                    '${sel == null && diaRotulo == mejor + 1 ? ' · el mejor del mes' : ''}',
            style: AppTexto.secundario,
          ),
        ],
      ),
    );
  }

  /// 1.49 (A5e-08): la tarjeta de un turno (rótulo, total y
  /// conteo) — la pintan Mañana/Tarde en la fila y Noche en
  /// su bloque propio; antes el subárbol iba copiado a mano.
  Widget _tarjetaTurno({
    required String rotulo,
    required double total,
    required int cantidad,
  }) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(rotulo, style: AppTexto.secundario),
          Text(
            '${fmtMonto(total)} CUP',
            style: AppTexto.titulo,
          ),
          Text(_conteo(cantidad, 'pago', 'pagos')),
        ],
      ),
    );
  }

  void _cambiarMes(int delta) {
    setState(() {
      _mes = DateTime(_mes.year, _mes.month + delta);
      // Argón 1.25 MEDIA: la selección de día no viaja
      // entre meses (un 31 no existe en febrero).
      _diaSel = null;
      // 1.36 H-C3 (136-1043, GF-079): el dato del mes
      // anterior se INVALIDA al cambiar: no se pinta el mes
      // viejo bajo el rótulo del nuevo mientras carga.
      _datos = {};
    });
    _cargar();
  }

  /// 1.36 H-C3 (136-1044, GF-080): salto rápido a un mes/ano
  /// concreto (antes solo flechas de a un mes).
  Future<void> _saltarAMes() async {
    var ano = _mes.year;
    final elegido = await showDialog<DateTime>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => DialogoApp(
          titulo: 'Ir a un mes',
          iconoTitulo: Icons.calendar_month_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Año anterior',
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: () => setD(() => ano--),
                  ),
                  Text('$ano', style: AppTexto.subtitulo),
                  IconButton(
                    tooltip: 'Año siguiente',
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: ano >= ahoraHabana().year
                        ? null
                        : () => setD(() => ano++),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              Wrap(
                spacing: AppEspacio.sm,
                runSpacing: AppEspacio.sm,
                children: [
                  for (var m = 1; m <= 12; m++)
                    ChoiceChip(
                      label: Text(_meses[m - 1].substring(0, 3)),
                      selected: ano == _mes.year && m == _mes.month,
                      onSelected: (_) =>
                          Navigator.pop(ctx, DateTime(ano, m)),
                    ),
                ],
              ),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ),
    );
    if (elegido == null || !mounted) return;
    final ahora = ahoraHabana();
    final limite = DateTime(ahora.year, ahora.month);
    final destino =
        elegido.isAfter(limite) ? limite : elegido;
    if (destino.year == _mes.year && destino.month == _mes.month) {
      return;
    }
    setState(() {
      _mes = destino;
      _diaSel = null;
      _datos = {};
    });
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final porTurno =
        (_datos['porTurno'] as Map<String, dynamic>?) ?? {};
    final porEntrenador =
        (_datos['porEntrenador'] as Map<String, dynamic>?) ?? {};
    final porDia =
        (_datos['porDia'] as Map<String, dynamic>?) ?? {};
    final total = (_datos['total'] as num?)?.toDouble() ?? 0;
    final diasConRegistro = porDia.keys.toList()..sort();
    // SL-5B G07-4: los turnos sin importe no se generan
    // (en cero no aparecen, regla de Jc).
    final turnosVisibles = [
      for (final t in ['mañana', 'tarde'])
        if (((porTurno[t]?['total'] as num?)?.toDouble() ?? 0) > 0) t,
    ];
    // F2E-37: los entrenadores en cero no se pintan y la
    // lista se ordena por importe descendente, con el
    // mismo criterio que los turnos y los días.
    final entrenadoresVisibles = [
      for (final e in porEntrenador.entries)
        if (((e.value['total'] as num?)?.toDouble() ?? 0) > 0) e,
    ]..sort((a, b) => ((b.value['total'] as num?)?.toDouble() ?? 0)
        .compareTo((a.value['total'] as num?)?.toDouble() ?? 0));

    return Scaffold(
      appBar: appBarIron( 'Pagos diarios del mes'),
      body: _cargando
          // 1.25 T118 (F2-20): carga del sistema (antes un
          // CircularProgressIndicator crudo; las pantallas
          // hermanas del frente usan EstadoCargando para
          // resúmenes y SkeletonLista para listas).
          ? const EstadoCargando(texto: 'Cargando pagos diarios…')
          // 1.39 G-A-46: espejo de comparativa_mensual:355 —
          // error con reintento antes de los totales en cero.
          // A5e-18: el detalle es el diagnóstico guardado.
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar el reporte',
                  detalle: _errorCarga,
                  onReintentar: _cargar,
                )
              : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                // Selector de mes
                Row(
                  mainAxisAlignment:
                      MainAxisAlignment.center,
                  children: [
                    IconButton(
                      // 1.36 H-C3 (136-1044, GF-080): las
                      // flechas se anuncian.
                      tooltip: 'Mes anterior',
                      icon: const Icon(
                          Icons.chevron_left_rounded),
                      onPressed: () => _cambiarMes(-1),
                    ),
                    // 136-1044: tocar el rótulo abre el salto
                    // rápido a mes/año.
                    InkWell(
                      onTap: _saltarAMes,
                      child: ConstrainedBox(
                        // F2E-38: señal y alto de toque de
                        // 48 dp para el salto rápido de mes.
                        constraints:
                            const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.sm,
                              vertical: AppEspacio.xs),
                          child: Center(
                            widthFactor: 1,
                            child: Text(
                              '${_meses[_mes.month - 1]} ${_mes.year}',
                              style: AppTexto.subtitulo,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Mes siguiente',
                      icon: const Icon(
                          Icons.chevron_right_rounded),
                      // F2E-38: en el mes actual la flecha
                      // se DESHABILITA a la vista (antes
                      // quedaba activa y no hacía nada al
                      // tocarla: «no hay meses futuros» se
                      // aplica igual en flecha, diálogo y
                      // chips).
                      onPressed: _mes.isBefore(DateTime(
                              ahoraHabana().year,
                              ahoraHabana().month))
                          ? () => _cambiarMes(1)
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // F2E-38: el alcance se rotula en el cuerpo
                // — para el entrenador la consulta es solo
                // la suya, no «todo el gimnasio».
                if (!AuthService().isOwner)
                  Padding(
                    padding: const EdgeInsets.only(
                        bottom: AppEspacio.sm),
                    child: Text('Solo tus diarios',
                        textAlign: TextAlign.center,
                        style: AppTexto.secundario),
                  ),
                // F2E-37: un mes vacío confirmado se
                // presenta como vacío, sin la tarjeta héroe
                // «0 CUP» con el mayor peso de la pantalla.
                if (total <= 0)
                  const Tarjeta(
                    child: Text('Sin registros este mes.',
                        textAlign: TextAlign.center,
                        style: AppTexto.cuerpo),
                  )
                else
                // Total del mes
                Tarjeta(
                  color: AppColores.naranja,
                  padding:
                      const EdgeInsets.all(AppEspacio.lg),
                  child: Column(
                    children: [
                      Text('Total del mes',
                          style: AppTexto.secundario
                              .copyWith(
                                  color: Colors.white
                                      .withValues(
                                          alpha:
                                              0.85))),
                      Text('${fmtMonto(total)} CUP',
                          style: AppTexto.display
                              .copyWith(
                                  color:
                                      Colors.white)),
                      Text(
                          _conteo(diasConRegistro.length,
                              'día con registro',
                              'días con registro'),
                          style: AppTexto.minuscula
                              .copyWith(
                                  color: Colors.white
                                      .withValues(
                                          alpha:
                                              0.85))),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // 1.25 T72: el mes en barras — un vistazo
                // al ritmo de los diarios, con el mejor
                // día marcado; tocar una barra la detalla.
                if (total > 0) ...[
                  _graficoDias(porDia),
                  const SizedBox(height: 16),
                ],
                // Por turno
                // 1.36 H-C3 (136-1043, GF-079): la sección
                // entera se oculta si ningún turno tiene
                // importe (regla de filas en cero de Jc).
                if (turnosVisibles.isNotEmpty) ...[
                const Text('Por turno',
                    style: AppTexto.subtitulo),
                const SizedBox(height: AppEspacio.sm),
                Row(
                  children: [
                    for (var i = 0; i < turnosVisibles.length; i++)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                              right: i < turnosVisibles.length - 1
                                  ? 8
                                  : 0),
                          child: _tarjetaTurno(
                            rotulo: turnosVisibles[i] == 'mañana'
                                ? 'Mañana'
                                : 'Tarde',
                            total: (porTurno[turnosVisibles[i]]
                                        ?['total'] as num?)
                                    ?.toDouble() ??
                                0,
                            cantidad: ((porTurno[turnosVisibles[i]]
                                            ?['cantidad'] as num?)
                                        ?.toDouble() ??
                                    0)
                                .toInt(),
                          ),
                        ),
                      ),
                  ],
                ),
                ],
                // Argón stats MENOR: resumenMensualDiarios agrupa
                // también 'noche'; sin tarjeta, ese dinero sumaba en
                // el total sin aparecer en ninguna tarjeta de turno.
                if (((porTurno['noche']?['total'] as num?)?.toDouble() ??
                        0) >
                    0)
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.sm),
                    child: _tarjetaTurno(
                      rotulo: 'Noche',
                      total: (porTurno['noche']?['total'] as num?)
                              ?.toDouble() ??
                          0,
                      cantidad: ((porTurno['noche']?['cantidad']
                                  as num?)
                              ?.toDouble() ??
                          0)
                          .toInt(),
                    ),
                  ),
                const SizedBox(height: 16),
                // Por entrenador
                const Text('Por entrenador',
                    style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                if (entrenadoresVisibles.isEmpty)
                  Tarjeta(
                    child: Text(
                        'Sin registros este mes.',
                        textAlign: TextAlign.center,
                        style: AppTexto.secundario
                            .copyWith(
                                color: AppColores
                                    .textoSecundario(
                                        context))),
                  )
                else
                  for (final e
                      in entrenadoresVisibles)
                    Padding(
                      padding:
                          const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                      child: Tarjeta(
                        child: ListTile(
                          contentPadding:
                              EdgeInsets.zero,
                          title: Text('${e.key}',
                              style:
                                  const TextStyle(
                                      fontWeight:
                                          FontWeight
                                              .w600)),
                          subtitle: Text(
                              _conteo(((e.value['cantidad'] as num?)?.toDouble() ?? 0).toInt(), 'pago', 'pagos')),
                          trailing: Text(
                            '${fmtMonto((e.value['total'] as num?)?.toDouble() ?? 0)} CUP',
                            style: const TextStyle(
                                fontWeight:
                                    FontWeight.bold,
                                color: AppColores
                                    .naranja),
                          ),
                        ),
                      ),
                    ),
                const SizedBox(height: 16),
                // F2E-37: UNA sola representación diaria —
                // el gráfico de barras de arriba (todos los
                // días del mes) más la lista exacta «Por
                // día». El segundo gráfico que repetía el
                // título «Diarios por día» con otra serie
                // (solo días con registro) se retira: dos
                // dibujos del mismo dinero podían no
                // coincidir.
                // Por día (colapsado)
                if (diasConRegistro.isNotEmpty)
                  Tarjeta(
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Por día',
                          style: AppTexto.subtitulo),
                      children: [
                        for (final d
                            in diasConRegistro)
                          ListTile(
                            dense: true,
                            contentPadding:
                                EdgeInsets.zero,
                            title: Text(
                                fmtFecha(d)),
                            trailing: Text(
                                '${fmtMonto((porDia[d] as num?)?.toDouble() ?? 0)} CUP',
                                style:
                                    const TextStyle(
                                        fontWeight:
                                            FontWeight
                                                .w600)),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }
}


/// F2E-38: conteo con su singular — «1 pago», «1 día
/// con registro»; nunca «1 pagos» ni «1 días».
String _conteo(int n, String singular, String plural) =>
    '$n ${n == 1 ? singular : plural}';

/// 1.25 T72: los totales de pagos diarios por día del
/// mes (índice 0 = día 1), 0 donde no hubo registro.
/// [porDia] trae las claves 'AAAA-MM-DD'.
List<double> serieDiasReporte(Map<String, dynamic> porDia,
    int anio, int mes, int diasEnMes) {
  String clave(int d) =>
      '$anio-${mes.toString().padLeft(2, '0')}-'
      '${d.toString().padLeft(2, '0')}';
  return [
    for (var d = 1; d <= diasEnMes; d++)
      (porDia[clave(d)] as num?)?.toDouble() ?? 0,
  ];
}

/// 20×20 (S07-08): el día (1-based) que corresponde a
/// una posición horizontal [dx] dentro del gráfico de
/// barras diarias de ancho [ancho] con [dias] columnas
/// de igual ancho: la columna que cae bajo el dedo, con
/// la posición acotada a la primera/última columna (el
/// arrastre puede salirse por los bordes). Puro, para
/// test; lo usan el toque y el arrastre del gráfico.
int diaEnGraficoDiarios(double dx, double ancho, int dias) {
  if (dias <= 0 || ancho <= 0) return 1;
  var i = (dx / (ancho / dias)).floor();
  if (i < 0) i = 0;
  if (i > dias - 1) i = dias - 1;
  return i + 1;
}

/// 1.25 T72: índice (0-based) del día con mayor total;
/// -1 si todos son cero.
int mejorDiaReporte(List<double> serie) {
  var mejor = -1;
  var maximo = 0.0;
  for (var i = 0; i < serie.length; i++) {
    if (serie[i] > maximo) {
      maximo = serie[i];
      mejor = i;
    }
  }
  return mejor;
}
