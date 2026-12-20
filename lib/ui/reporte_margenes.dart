import 'package:flutter/material.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../negocio.dart' show fmtMonto;
import '../tipos_pago.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import '../app_log.dart';

/// Margen en USD de un suplemento del espejo (Argón #9 BLOQUEANTE).
/// El espejo `suplementos` es JSON (data), sin columnas: el precio vivo
/// es `precio_oficial` en la moneda del suplemento y el costo siempre
/// en USD. Si la moneda es CUP y hay tasa válida (> 1.0), el precio se
/// convierte a USD; si es CUP sin tasa válida, no hay margen en USD
/// que mostrar (null) en vez de un número falso mezclando CUP con USD.
/// Si el precio convertible es <= 0, tampoco hay margen. PURO.
///
/// G05-2 (definición de Jc, 2026-11-17): el % de margen se calcula
/// SOBRE EL PRECIO DE VENTA — (precio − costo) / precio × 100; p. ej.
/// costo 1000 y precio 1500 → 33,3 %, no 50 %. Y SIN costo válido
/// (null o <= 0) no hay margen que enseñar ni sumar: antes un costo
/// de 0 se leía como «todo es margen» (100 %) y se sumaba al total.
/// Esta es la ÚNICA función de margen de suplementos: la usan el
/// reporte y el detalle del suplemento.
({double? precioUsd, double? margenUnitario, double? margenPotencial, double? pct, String? causaSinMargen}) margenSuplementoUsd({
  required Map<String, dynamic> s,
  double? tasaUsd,
}) {
  final precioOficial = (s['precio_oficial'] as num?)?.toDouble() ?? 0;
  final costo = (s['costo'] as num?)?.toDouble();
  final stock = (s['stock'] as num?)?.toInt() ?? 0;
  final moneda = LocalDb.monedaDe(s);
  double? precioUsd;
  if (moneda == 'USD') {
    precioUsd = precioOficial;
  } else if (tasaUsd != null && tasaUsd > 1.0) {
    precioUsd = precioOficial / tasaUsd;
  }
  // 1.50 A8e-30: el precio convertible AUSENTE queda null
  // (antes un 0 inventado que pintaba «≈ \$0.00 USD») y la
  // causa de exclusión se NOMBRA por separado — sin precio,
  // sin tasa o sin costo no son lo mismo y los contadores
  // de la pantalla los cuentan por su causa.
  if (precioUsd == null || precioUsd <= 0) {
    return (
      precioUsd: null,
      margenUnitario: null,
      margenPotencial: null,
      pct: null,
      causaSinMargen:
          (moneda == 'CUP' && (tasaUsd == null || tasaUsd <= 1.0))
              ? 'sin_tasa'
              : 'sin_precio',
    );
  }
  // G05-2: sin costo válido no se inventa margen (ni se suma).
  if (costo == null || costo <= 0 || !costo.isFinite) {
    return (
      precioUsd: precioUsd,
      margenUnitario: null,
      margenPotencial: null,
      pct: null,
      causaSinMargen: 'sin_costo',
    );
  }
  final margen = precioUsd - costo;
  return (
    precioUsd: precioUsd,
    margenUnitario: margen,
    // 1.49 DIN2-4-25 (c): un stock NEGATIVO (dato roto) no resta
    // potencial del KPI total: el potencial se calcula sobre el
    // stock vendible, con suelo 0.
    margenPotencial: margen * (stock < 0 ? 0 : stock),
    pct: margen / precioUsd * 100,
    causaSinMargen: null,
  );
}

/// v1.2.9+47: reporte de márgenes de suplementos (solo dueño).
/// Decisión Jc: margen SOLO en reportes, nunca en tarjetas.
/// Revisado por Gemini 2026-10-13.
class ReporteMargenesScreen extends StatefulWidget {
  const ReporteMargenesScreen({super.key});

  @override
  State<ReporteMargenesScreen> createState() =>
      _ReporteMargenesScreenState();
}

class _ReporteMargenesScreenState
    extends State<ReporteMargenesScreen> {
  List<Map<String, dynamic>> _datos = [];
  // P-GES-58: la tasa aplicada en ESTA foto del reporte —
  // se muestra en pantalla (un margen en USD sin decir a
  // qué tasa salió no se puede contrastar).
  double? _tasaAplicada;
  bool _cargando = true;
  // 1.36 H-B3 (136-763): el fallo de carga se pinta con
  // reintento, no como «Sin productos».
  String? _errorCarga;
  // 1.49 (A8e-26): la puerta (solo dueño) se evalúa ANTES
  // de cargar — antes initState leía el espejo entero y
  // los ajustes aunque el build fuera a denegar.
  bool _sinPermiso = false;
  // A8e-27: token de generación de carga.
  int _genCarga = 0;
  // A8e-10: total del inventario calculado al cargar, no
  // re-sumado en cada build.
  double _totalMargenInventario = 0;

  @override
  void initState() {
    super.initState();
    _sinPermiso = !AuthService().isOwner;
    if (!_sinPermiso) _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
      if (mounted) setState(() => _errorCarga = null);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = mensajeErrorAmable(e));
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    final gen = ++_genCarga;
    // Argón #9 (BLOQUEANTE): la tabla espejo suplementos es JSON
    // (id, data, sync_seq, ultimo_precio, moneda): NO existen las
    // columnas nombre/costo/precio/stock/activo y el rawQuery viejo
    // reventaba con «no such column» al abrir la pantalla. Se lee
    // del espejo decodificado y el margen se calcula en Dart, con
    // conversión CUP→USD por tasa (nunca mezclando monedas).
    final espejo = await LocalDb.instance.allMirror('suplementos');
    final aj = await LocalDb.instance.getAjustes();
    // Yunque 3 (K6-3, clase completa): lector tolerante — con
    // la tasa en texto el cast duro la dejaba en null y el
    // reporte perdía la conversión a USD en silencio.
    final tasa = montoAjusteTolerante(aj['tasa_usd']);
    final datos = <Map<String, dynamic>>[];
    for (final s in espejo) {
      final activo = s['activo'];
      if (!(activo == 1 || activo == true)) continue;
      final moneda = LocalDb.monedaDe(s);
      final m = margenSuplementoUsd(s: s, tasaUsd: tasa);
      datos.add({
        'nombre': '${s['nombre'] ?? ''}',
        // P-GES-58: costo/precio/stock AUSENTES quedan null
        // en la foto — la fila los lee «sin costo / sin
        // precio / sin stock», no como un 0 inventado.
        'costo': (s['costo'] as num?)?.toDouble(),
        'precio': (s['precio_oficial'] as num?)?.toDouble(),
        'precio_usd': m.precioUsd,
        'moneda': moneda,
        // A8e-30: la causa viene de la función única, no se
        // re-deriva aquí mezclando causas.
        'causa_sin_margen': m.causaSinMargen,
        'sin_tasa': m.causaSinMargen == 'sin_tasa',
        'stock': (s['stock'] as num?)?.toInt(),
        'margen_unitario': m.margenUnitario,
        'margen_potencial': m.margenPotencial,
        'pct': m.pct,
      });
    }
    // 20×20 T2 · S07-42: el orden es por margen
    // POTENCIAL (unitario × stock), no por unitario:
    // ordenar por unitario escondía al producto con más
    // dinero dormido en stock bajo uno de unitario alto
    // y stock mínimo. Los sin margen calculable siguen
    // al final.
    datos.sort((a, b) {
      final ma = a['margen_potencial'] as double?;
      final mb = b['margen_potencial'] as double?;
      if (ma == null && mb == null) return 0;
      if (ma == null) return 1;
      if (mb == null) return -1;
      return mb.compareTo(ma);
    });
    if (mounted && gen == _genCarga) {
      setState(() {
        _datos = datos;
        _tasaAplicada = tasa;
        // A8e-10: el total nace con los datos.
        _totalMargenInventario = datos.fold(
            0.0,
            (acc, r) =>
                acc + ((r['margen_potencial'] as num?)?.toDouble() ?? 0.0));
        _cargando = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Argón stats MEDIO: el docstring dice solo dueño, pero no había
    // gate (un entrenador por ruta veía costos USD y márgenes).
    // A8e-26: la decisión se tomó en initState, antes de
    // cargar; el build solo la pinta. A8e-10: el total se
    // lee del campo calculado al cargar.
    if (_sinPermiso) {
      return Scaffold(
          appBar: appBarIron( 'Márgenes de Suplementos'),
          body: const Center(
              child: Text('Solo el dueño ve este reporte.')));
    }
    final totalMargenInventario = _totalMargenInventario;

    return Scaffold(
      appBar: appBarIron(
        'Márgenes de Suplementos',
        acciones: [
          // 1.36 H-B3 (136-763): recalcular sin salir — si la
          // tasa USD cambió en Admin, el reporte se relee aquí.
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Recalcular',
            onPressed: _cargando
                ? null
                : () {
                    setState(() => _cargando = true);
                    _cargar();
                  },
          ),
        ],
      ),
      body: _cargando
          // 1.36 H-B3 (136-763): EstadoCargando de la casa,
          // no el spinner crudo.
          ? const EstadoCargando(texto: 'Calculando márgenes…')
          : _errorCarga != null && _datos.isEmpty
              ? EstadoError(
                  titulo: 'No se pudo cargar el reporte',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
          // F4-16: sin productos activos la pantalla quedaba
          // en blanco como si estuviera rota.
          : _datos.isEmpty
              ? const EstadoVacio(
                  icono: Icons.trending_up_rounded,
                  titulo: 'Sin productos para calcular',
                  subtitulo:
                      // F2E-36: el vacío dice el filtro que
                      // de verdad se aplica (activos), no
                      // «con costo»: un activo sin costo SÍ
                      // aparece, con su «Sin costo».
                      'No hay suplementos activos en '
                      'este teléfono todavía.',
                )
          : Column(
              children: [
                // 1.50 A8e-29: si un «Recalcular» falló con
                // datos previos en pantalla, el fallo se VE
                // sobre el reporte viejo — antes el error solo
                // se pintaba sin datos y el reporte anterior
                // pasaba por el nuevo.
                if (_errorCarga != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                        AppEspacio.lg, AppEspacio.lg, 0),
                    child: Tarjeta(
                      color: AppColores.alerta.withValues(alpha: 0.12),
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded,
                              size: 18,
                              color: AppColores.alertaTexto(context)),
                          const SizedBox(width: AppEspacio.sm),
                          Expanded(
                            child: Text(
                              'No se pudo recalcular: se muestran '
                              'los datos anteriores. $_errorCarga',
                              style: AppTexto.secundario.copyWith(
                                  color:
                                      AppColores.alertaTexto(context)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // F2E-36: el KPI usa la Tarjeta de la casa,
                // como sus pantallas hermanas.
                Padding(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  child: Tarjeta(
                  child: Row(
                    mainAxisAlignment:
                        MainAxisAlignment.spaceAround,
                    children: [
                      _kpi('Productos',
                          '${_datos.length}'),
                      // 20×20 T2 · S07-45: si NINGÚN
                      // producto tiene margen potencial
                      // calculable, el total no es 0: es
                      // «sin dato» (el pliegue sumaba los
                      // nulos como 0 y el KPI afirmaba
                      // «$0.00»).
                      _kpi('Margen en stock',
                          _datos.any((r) =>
                                  r['margen_potencial'] != null)
                              ? '\$${totalMargenInventario.toStringAsFixed(2)} USD'
                              : '—'),
                    ],
                  ),
                  ),
                ),
                // P-GES-58: la tasa aplicada se muestra.
                if (_tasaAplicada != null &&
                    _datos.any((r) => r['moneda'] == 'CUP'))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      'Tasa aplicada: ${fmtMonto(_tasaAplicada!)} CUP por 1 USD.',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(context)),
                    ),
                  ),
                // F2E-36: la nota de exclusión cubre a TODOS
                // los excluidos del total, también los que
                // no tienen costo válido (cuentan en
                // «Productos» pero no en el margen).
                if (_datos.any((r) =>
                    r['causa_sin_margen'] == 'sin_costo' ||
                    r['causa_sin_margen'] == 'sin_precio'))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      '${_datos.where((r) => r['causa_sin_margen'] == 'sin_costo' || r['causa_sin_margen'] == 'sin_precio').length} '
                          '${_datos.where((r) => r['causa_sin_margen'] == 'sin_costo' || r['causa_sin_margen'] == 'sin_precio').length == 1 ? 'producto sin costo o precio válido' : 'productos sin costo o precio válido'}: '
                          'fuera del total.',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(context)),
                    ),
                  ),
                if (_datos.any((r) => r['sin_tasa'] == true))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      '${_datos.where((r) => r['sin_tasa'] == true).length} '
                          '${_datos.where((r) => r['sin_tasa'] == true).length == 1 ? 'producto' : 'productos'} '
                          'en CUP sin tasa USD: fuera del total.',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(context)),
                    ),
                  ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                        AppEspacio.lg, 0, AppEspacio.lg,
                        AppEspacio.lg),
                    itemCount: _datos.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppEspacio.sm),
                    itemBuilder: (ctx, i) {
                      final r = _datos[i];
                      final margenUnit =
                          (r['margen_unitario'] as num?)?.toDouble();
                      // 1.25 T120 (F4-16): el margen potencial
                      // (unitario × stock) se calculaba y solo
                      // alimentaba el KPI total: ahora cada fila
                      // enseña cuánto margen hay dormido en ESE
                      // producto, que es el dato para reponer.
                      final margenPot =
                          (r['margen_potencial'] as num?)
                              ?.toDouble();
                      final pct =
                          (r['pct'] as num?)?.toDouble();
                      // P-GES-58: ausente ≠ cero.
                      final stock = (r['stock'] as num?)?.toInt();
                      final costo = (r['costo'] as num?)?.toDouble();
                      final precio =
                          (r['precio'] as num?)?.toDouble();
                      final precioUsd =
                          (r['precio_usd'] as num?)?.toDouble();
                      final moneda = '${r['moneda'] ?? 'CUP'}';
                      final sinTasa = r['sin_tasa'] == true;

                      // F2E-36: cada producto en su Tarjeta
                      // de la casa, como las pantallas
                      // hermanas (fuera la lista plana con
                      // divisores y el TextStyle inline).
                      return Tarjeta(
                        padding: EdgeInsets.zero,
                        child: ListTile(
                        title: Text('${r['nombre']}',
                            style: AppTexto.cuerpo.copyWith(
                                fontWeight:
                                    FontWeight.w600)),
                        subtitle: Text(
                          // P-GES-58: «sin costo / sin precio /
                          // sin stock» cuando el dato no existe.
                          '${costo == null ? 'Sin costo' : 'Costo: \$${costo.toStringAsFixed(2)} USD'} · '
                          '${precio == null ? 'Sin precio' : moneda == 'CUP' ? 'Precio: ${fmtMonto(precio)} CUP' : 'Precio: \$${precio.toStringAsFixed(2)} USD'}'
                          '${moneda == 'CUP' && precioUsd != null ? ' (≈ \$${precioUsd.toStringAsFixed(2)} USD)' : ''}'
                          '${sinTasa ? ' · sin tasa USD' : ''} '
                          '${stock == null ? '(sin stock)' : '($stock disp.)'}'
                          // 20×20 T2 · S07-41: con stock 0 el
                          // potencial es 0 y la línea
                          // «Margen en stock: $0.00» no se
                          // pinta (un potencial negativo sí:
                          // es pérdida real con stock).
                          '${margenPot != null && margenPot != 0 ? '\nMargen en stock: \$${margenPot.toStringAsFixed(2)} USD' : ''}',
                          style: AppTexto.metadato.copyWith(
                              color: AppColores.textoSecundario(ctx)),
                        ),
                        // F2E-36: sin margen, una sola línea
                        // que lo dice («Sin margen») en vez
                        // de dos «—» apilados; con margen, el
                        // trailing se etiqueta «por unidad».
                        trailing: margenUnit == null
                            ? Text('Sin margen',
                                style: AppTexto.metadato.copyWith(
                                    color: AppColores
                                        .textoSecundario(ctx)))
                            : Column(
                          mainAxisAlignment:
                              MainAxisAlignment.center,
                          crossAxisAlignment:
                              CrossAxisAlignment.end,
                          children: [
                            Text(
                              margenUnit < 0
                                      ? '-\$${(-margenUnit).toStringAsFixed(2)}'
                                      : margenUnit == 0
                                          ? '\$${margenUnit.toStringAsFixed(2)}'
                                          : '+\$${margenUnit.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight:
                                    FontWeight.bold,
                                // P-GES-58: el margen CERO no es
                                // una pérdida — va neutro, no rojo
                                // y sin firmar «+» (F2E-36).
                                color: margenUnit == 0
                                    ? AppColores.textoSecundario(ctx)
                                    : margenUnit > 0
                                        ? AppColores.exito
                                        : AppColores.errorTexto(ctx),
                              ),
                            ),
                            Text(
                                pct == null
                                    ? 'margen por unidad'
                                    // P-GES-58: la base del %
                                    // va rotulada (sobre el
                                    // precio de venta, G05-2).
                                    : '${pct.toStringAsFixed(1)}% s/ venta · por unidad',
                                style: AppTexto.metadato),
                          ],
                        ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _kpi(String label, String valor) {
    // F2E-36: orden etiqueta→cifra, como la métrica de
    // Mantenimiento (antes valor→etiqueta, al revés que
    // su pantalla hermana).
    return Column(
      children: [
        Text(label,
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context))),
        const SizedBox(height: 2),
        Text(valor,
            style: AppTexto.titulo),
      ],
    );
  }
}
