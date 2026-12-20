/// Detalle del pendiente a entregar de un entrenador (v1.0.16).
///
/// Desde "Pendiente por entrenador" en Administración: al tocar un
/// entrenador se ve cada movimiento pendiente (cliente, monto, fecha,
/// tipo) y se puede abrir la ficha del cliente para verificar.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../caja_reglas.dart';
import '../negocio.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'pendiente.dart';
import 'recogida.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../app_log.dart';

class DetallePendienteScreen extends StatefulWidget {
  final int trainerId;
  final String nombre;
  const DetallePendienteScreen(
      {super.key, required this.trainerId, required this.nombre});

  @override
  State<DetallePendienteScreen> createState() =>
      _DetallePendienteScreenState();
}

class _DetallePendienteScreenState extends State<DetallePendienteScreen> {
  bool _cargando = true;
  bool _restringido = false;
  // 1.36 H-B2 (136-674): el fallo de carga se declara.
  bool _errorCarga = false;
  // DIN2-2-17 (1.49): el bloque secundario (libro C1,
  // exceso, arrastre) falló a mitad: el resumen puede no
  // reconciliar y la pantalla lo DICE (antes, catch vacío
  // y un cuadre que no cuadraba sin explicación).
  bool _secundarioIncompleto = false;
  List<Map<String, dynamic>> _items = [];
  // 1.49 (A5d-05): las sumas por categoría del resumen se
  // calculan UNA vez en _cargarDatos (antes suma/sumaUsd
  // recorrían _items para seis categorías en CADA build).
  List<(String, double)> _filasResumenCup = [];
  List<(String, double)> _filasResumenUsd = [];
  double _adelantos = 0;
  // 1.22 T-01: la cabecera sale de la función CANÓNICA
  // (pendienteEntrega/pendienteEntregaUsd), no de sumar los
  // ítems: la suma de ítems ignora los adelantos de gaveta, el
  // libro C1 y el arrastre de parciales, y la cabecera decía
  // 2000 donde Mi Turno y el Arqueo decían 1500/2700 para el
  // mismo bolsillo.
  double _totalCup = 0;
  double _totalUsd = 0;
  // 1.39 (Argón M3B-03): el libro C1 de este entrenador
  // desglosado — lo ya recogido APLICADO a estos pagos
  // (cubierto), el exceso aún sin aplicar (por moneda) y
  // el arrastre de parciales: el resumen reconcilia los
  // ítems con la cifra canónica del héroe, que ya los
  // netea. Antes el detalle no enseñaba ninguna de las
  // tres cifras.
  double _cubiertoCup = 0;
  // DIN-A-02 (1.48): el cubierto también en USD — el
  // resumen reconciliaba solo la pata CUP y el arrastre
  // USD ni siquiera podía hacer nacer el resumen.
  double _cubiertoUsd = 0;
  double _excesoCup = 0;
  double _excesoUsd = 0;
  double _arrastreCup = 0;
  double _arrastreUsd = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    // 1.22 T-10: un entrenador solo puede ver SU detalle; el
    // dueño ve el de cualquiera.
    final auth = AuthService();
    if (!auth.isOwner && auth.telegramId != widget.trainerId) {
      if (mounted) {
        setState(() {
          _restringido = true;
          _cargando = false;
        });
      }
      return;
    }
    final items = await detallePendienteEntrenador(widget.trainerId);
    final adelantos = await adelantosEnPendiente(widget.trainerId);
    final totalCup = await pendienteEntrega(widget.trainerId);
    final totalUsd = await pendienteEntregaUsd(widget.trainerId);
    // 1.39 (Argón M3B-03): el desglose del libro C1 y el
    // arrastre — lecturas secundarias: si fallan, el
    // resumen simplemente no reconcilia; no tumban la
    // pantalla.
    var cubiertoCup = 0.0;
    var cubiertoUsd = 0.0;
    var excesoCup = 0.0;
    var excesoUsd = 0.0;
    var arrastreCup = 0.0;
    var arrastreUsd = 0.0;
    _secundarioIncompleto = false;
    try {
      final contribucion =
          await contribucionLibroC1(widget.trainerId);
      // A5c-05/A5d-01: el par de excesos sale de la lectura
      // compartida de los dos mapas.
      final excesos =
          await recogidoSinAplicarDe(widget.trainerId);
      excesoCup = excesos.cup;
      excesoUsd = excesos.usd;
      // 1.49 (A5d-15): el cubierto sale de la fórmula
      // COMPARTIDA cubiertoLibroC1 (contribución − exceso,
      // piso 0) — esta pantalla la reimplementaba a mano
      // para las dos monedas y podía divergir del héroe.
      cubiertoCup = cubiertoLibroC1(
          contribucion: contribucion, exceso: excesoCup);
      // DIN-A-02 (1.48): la misma reconciliación en USD,
      // con SUS insumos (libro USD y exceso USD).
      final contribucionUsd = await contribucionLibroC1(
          widget.trainerId,
          moneda: 'USD');
      cubiertoUsd = cubiertoLibroC1(
          contribucion: contribucionUsd, exceso: excesoUsd);
      arrastreCup = await arrastreVivoCup(widget.trainerId);
      arrastreUsd = await arrastreVivoUsd(widget.trainerId);
    } catch (e) {
      // DIN2-2-17: bitácora + marca visible (ver el aviso
      // bajo el héroe); el resumen sigue, incompleto.
      AppLog.error('ui', 'detalle_secundario_fallo', d: '$e');
      _secundarioIncompleto = true;
    }
    if (mounted) {
      setState(() {
        _items = items;
        final resumen = _sumasCategorias(items);
        _filasResumenCup = resumen.$1;
        _filasResumenUsd = resumen.$2;
        _adelantos = adelantos;
        _totalCup = totalCup;
        _totalUsd = totalUsd;
        _cubiertoCup = cubiertoCup;
        _cubiertoUsd = cubiertoUsd;
        _excesoCup = excesoCup;
        _excesoUsd = excesoUsd;
        _arrastreCup = arrastreCup;
        _arrastreUsd = arrastreUsd;
        _cargando = false;
        _errorCarga = false;
      });
    }
  }

  // 1.50 (A5d-24): parseo tolerante para el build de la lista,
  // mismo patrón que DIN2-2-23 aplicó en _sumasCategorias: un
  // nulo o un legado en texto degradan la fila (texto vacío /
  // monto 0) en vez de tumbar la pantalla entera.
  String _txt(dynamic v) => v is String ? v : '';
  double _num(dynamic v) =>
      v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);

  /// post-1.8.0 (ítem 10, Argón): resumen por categorías — los
  /// servicios se separan en raciones, combos y pomos de agua (no un
  /// solo saco), y al pie van los adelantos de gaveta si los hay.
  /// A5d-05: las sumas por categoría (CUP y USD) sobre los
  /// ítems — las mismas seis categorías y los mismos
  /// operandos de siempre, calculadas al cargar.
  (List<(String, double)>, List<(String, double)>)
      _sumasCategorias(List<Map<String, dynamic>> items) {
    // DIN2-2-23 (1.49): monto tolerante — el `as num` duro
    // lanzaba con un monto legado en texto y tumbaba la
    // pantalla entera; un monto ilegible suma 0 en su fila,
    // no tumba el resumen. (Integración: la tolerancia vive
    // en el cálculo al cargar de A5d-05, no en el build.)
    double montoDe(Map<String, dynamic> e) {
      // 20×20 T2 · S01-241: el cast `as num?` lanzaba con
      // un monto legado en TEXTO antes de llegar al
      // tryParse tolerante — la tolerancia de DIN2-2-23
      // era inalcanzable para justo el caso que nombra.
      // Ahora: num → su valor; texto → tryParse; el resto
      // → 0 en su fila, como documenta la nota de arriba.
      final v = e['tipo'] == 'pago' ? e['monto'] : e['total'];
      return v is num
          ? v.toDouble()
          : double.tryParse('${v ?? ''}') ?? 0;
    }
    double suma(bool Function(Map<String, dynamic>) f) => items
        .where(f)
        .fold(
            0.0,
            (s, e) =>
                s +
                montoDe(e) *
                    ((e['moneda'] as String? ?? 'CUP') == 'USD' ? 0 : 1));
    // F2C-14 (1.48): el desglose reconcilia TAMBIÉN el
    // USD — mismas categorías, su moneda (antes suma()
    // multiplicaba el USD por 0 y todo se etiquetaba CUP).
    double sumaUsd(bool Function(Map<String, dynamic>) f) =>
        items.where(f).fold(
            0.0,
            (s, e) =>
                s +
                montoDe(e) *
                    ((e['moneda'] as String? ?? 'CUP') == 'USD' ? 1 : 0));
    final filasUsd = <(String, double)>[
      ('Mensualidades USD', sumaUsd((e) => e['tipo'] == 'pago')),
      ('Pagos diarios USD', sumaUsd((e) => e['tipo'] == 'diario')),
      ('Suplementos USD', sumaUsd((e) => e['tipo'] == 'suplemento')),
      (
        'Dosis USD',
        sumaUsd((e) =>
            e['tipo'] == 'servicio' && e['servicio_tipo'] == 'dosis_sin_agua')
      ),
      (
        'Dosis con agua USD',
        sumaUsd((e) =>
            e['tipo'] == 'servicio' && e['servicio_tipo'] == 'dosis_con_agua')
      ),
      (
        'Agua USD',
        sumaUsd((e) =>
            e['tipo'] == 'servicio' && e['servicio_tipo'] == 'agua_suelta')
      ),
    ]..removeWhere((f) => f.$2 == 0);
    final filas = <(String, double)>[
      ('Mensualidades', suma((e) => e['tipo'] == 'pago')),
      ('Pagos diarios', suma((e) => e['tipo'] == 'diario')),
      ('Suplementos', suma((e) => e['tipo'] == 'suplemento')),
      (
        'Dosis',
        suma((e) =>
            e['tipo'] == 'servicio' && e['servicio_tipo'] == 'dosis_sin_agua')
      ),
      (
        'Dosis con agua',
        suma((e) =>
            e['tipo'] == 'servicio' && e['servicio_tipo'] == 'dosis_con_agua')
      ),
      (
        'Agua',
        suma((e) =>
            e['tipo'] == 'servicio' && e['servicio_tipo'] == 'agua_suelta')
      ),
    ]..removeWhere((f) => f.$2 == 0);
    return (filas, filasUsd);
  }

  /// post-1.8.0 (ítem 10, Argón): resumen por categorías — los
  /// servicios se separan en raciones, combos y pomos de agua (no un
  /// solo saco), y al pie van los adelantos de gaveta si los hay.
  Widget _resumenCategorias(BuildContext context) {
    final filas = _filasResumenCup;
    final filasUsd = _filasResumenUsd;
    // 1.25 T118 (F2-09): el desglose se muestra SIEMPRE que
    // haya algo que desglosar — antes desaparecía justo en el
    // caso simple (una sola categoría sin adelantos), que es
    // cuando más fácil era explicarlo. Solo se oculta si no
    // hay filas ni adelantos (nada que desglosar).
    // 1.39 (Argón M3B-03): el «nada que desglosar» incluye
    // ahora el libro C1 y el arrastre — con solo recogido
    // o solo arrastre, el resumen SÍ tiene qué explicar.
    // DIN-A-02 (1.48): la ocultación mira también la pata
    // USD completa — con SOLO arrastre o cubierto USD, el
    // resumen tiene qué explicar y debe nacer.
    if (filas.isEmpty &&
        filasUsd.isEmpty &&
        _adelantos <= 0 &&
        _cubiertoCup <= 0 &&
        _cubiertoUsd <= 0 &&
        _excesoCup <= 0 &&
        _excesoUsd <= 0 &&
        _arrastreCup <= 0 &&
        _arrastreUsd <= 0) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.xs, AppEspacio.lg, AppEspacio.xs),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // F2C-14 (1.48): el resumen se titula y cierra
            // con su línea de total, atada al héroe.
            const Text('Resumen', style: AppTexto.subtitulo),
            const SizedBox(height: AppEspacio.xs),
            for (final f in filas)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text(f.$1),
                    const Spacer(),
                    Text('${fmtMonto(f.$2)} CUP',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            if (_adelantos > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Menos adelantos de gaveta'),
                  const Spacer(),
                  Text('−${fmtMonto(_adelantos)} CUP',
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColores.error)),
                ],
              ),
            ],
            // 1.39 (Argón M3B-03): el libro C1 reconcilia
            // los ítems con el héroe — lo ya recogido y
            // aplicado resta; el arrastre suma; el exceso
            // se nombra SIN restar (ya está en mano del
            // dueño y no cubre ningún ítem de la lista).
            if (_cubiertoCup > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Menos ya recogido'),
                  const Spacer(),
                  Text('−${fmtMonto(_cubiertoCup)} CUP',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ],
            if (_arrastreCup > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Más saldo de cobros parciales'),
                  const Spacer(),
                  Text('+${fmtMonto(_arrastreCup)} CUP',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ],
            // DIN-A-02 (1.48): la reconciliación USD — lo
            // recogido USD ya aplicado resta y el arrastre
            // USD suma, como su espejo CUP de arriba.
            if (_cubiertoUsd > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Menos ya recogido'),
                  const Spacer(),
                  Text('−${fmtMonto(_cubiertoUsd)} USD',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ],
            if (_arrastreUsd > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Más saldo de cobros parciales'),
                  const Spacer(),
                  Text('+${fmtMonto(_arrastreUsd)} USD',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ],
            if (_excesoCup > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Recogido sin aplicar'),
                  const Spacer(),
                  Text('${fmtMonto(_excesoCup)} CUP',
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color:
                              AppColores.textoNaranja(context))),
                ],
              ),
            ],
            if (_excesoUsd > 0) ...[
              const Divider(height: 14),
              Row(
                children: [
                  const Text('Recogido sin aplicar'),
                  const Spacer(),
                  Text('${fmtMonto(_excesoUsd)} USD',
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color:
                              AppColores.textoNaranja(context))),
                ],
              ),
            ],
            for (final f in filasUsd)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text(f.$1),
                    const Spacer(),
                    Text('${fmtMonto(f.$2)} USD',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            const Divider(height: 14),
            Row(
              children: [
                const Text('Total pendiente',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                Text(
                    '${fmtMonto(_totalCup)} CUP'
                    '${_totalUsd > 0 ? ' + ${fmtMonto(_totalUsd)} USD' : ''}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700)),
              ],
            ),
            // P-GES-20 (1.48): CAMPO-15 dicho en pantalla, donde
            // se mira el pendiente a entregar.
            const Divider(height: 14),
            Text(
              kTextoCampo15,
              style: TextStyle(
                  fontSize: 12,
                  color: AppColores.textoSecundario(context)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_restringido) {
      return Scaffold(
        appBar: appBarIron( widget.nombre),
        // 136-674: restricción con el vacío de candado.
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'Solo puedes ver tu propio pendiente a entregar',
        ),
      );
    }
    // 1.22 T-01: totales canónicos (ver _totalCup en _cargar).
    final total = _totalCup;
    final totalUsd = _totalUsd;
    return Scaffold(
      appBar: appBarIron( widget.nombre),
      body: Column(
        children: [
          const SyncBanner(),
          // 1.39 (Argón M3B-06): con error de carga el héroe
          // tampoco nace — pintaba la cifra 0 (o la foto
          // vieja) sobre el EstadoError de abajo.
          if (!_cargando && !_errorCarga && _items.isNotEmpty)
            // F2-09: cabecera héroe con la cifra autoritativa,
            // como la tarjeta total de pendiente.dart (antes
            // era una fila de texto suelta y las dos pantallas
            // del mismo dinero se veían distintas).
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg,
                  AppEspacio.xs),
              child: Tarjeta(
                padding: const EdgeInsets.all(AppEspacio.md),
                child: Column(
                  children: [
                    // 136-675: la cifra héroe cuenta hasta
                    // su valor.
                    MontoAnimado(
                      valor: total,
                      // 1.39 (Argón M3B-09): sin «0 CUP +»
                      // cuando solo hay USD — el USD es el
                      // protagonista del héroe.
                      formato: (v) => v > 0.01
                          ? '${fmtMonto(v)} CUP${totalUsd > 0 ? ' + ${fmtMonto(totalUsd)} USD' : ''}'
                          : (totalUsd > 0
                              ? '${fmtMonto(totalUsd)} USD'
                              : '${fmtMonto(v)} CUP'),
                      style: AppTexto.tituloPagina.copyWith(
                          color: AppColores.naranja),
                    ),
                    Text(
                        '${_items.length} movimiento${_items.length == 1 ? '' : 's'} '
                        'pendiente${_items.length == 1 ? '' : 's'}',
                        style: AppTexto.secundario),
                  ],
                ),
              ),
            ),
          // DIN2-2-17: el bloque secundario falló — el
          // desglose puede no reconciliar y se dice.
          if (!_cargando && _secundarioIncompleto)
            const Padding(
              padding: EdgeInsets.fromLTRB(AppEspacio.lg,
                  AppEspacio.sm, AppEspacio.lg, 0),
              child: Text(
                'El desglose de recogidas y arrastre no se '
                'pudo leer completo: el resumen puede no '
                'reconciliar con el total.',
                style: AppTexto.secundario,
                textAlign: TextAlign.center,
              ),
            ),
          // DIN2-2-18 (1.49): el resumen ya no exige
          // ítems — un entrenador que SOLO debe arrastre
          // (sin pagos vivos) quedaba sin descomposición.
          // _resumenCategorias se oculta solo cuando no
          // hay nada que desglosar (su guarda interna).
          if (!_cargando) _resumenCategorias(context),
          Expanded(
            // 1.36 H-B2 (136-674/676): esqueleto al cargar,
            // error declarado y cruce entre estados.
            child: AnimatedSwitcher(
              duration: AppMovimiento.media,
              child: _cargando
                ? const Padding(
                    key: ValueKey('cargando'),
                    padding: EdgeInsets.all(AppEspacio.lg),
                    child: SkeletonLista(items: 4),
                  )
                : _errorCarga && _items.isEmpty
                    ? EstadoError(
                        key: const ValueKey('error'),
                        titulo: 'No se pudo cargar el pendiente',
                        onReintentar: _cargar,
                      )
                    : _items.isEmpty
                    ? (total > 0 || totalUsd > 0)
                        // 1.36 H-C2 (136-668): con saldo
                        // canónico > 0 la lista vacía NO es
                        // «todo entregado»: es un saldo sin
                        // movimientos componibles.
                        // 1.39 (Argón M3B-03): si el saldo ES
                        // arrastre de parciales, se dice eso
                        // — no es un fallo de composición: el
                        // arrastre no tiene movimientos
                        // sueltos que listar por diseño.
                        ? EstadoVacio(
                            icono: Icons.warning_amber_rounded,
                            titulo: 'Saldo pendiente sin movimientos',
                            subtitulo: (_arrastreCup > 0.01 ||
                                    _arrastreUsd > 0.01)
                                ? 'Ese pendiente es el saldo de '
                                    'cobros parciales de '
                                    'liquidaciones anteriores '
                                    '(arrastre): no tiene '
                                    'movimientos sueltos que '
                                    'listar en esta pantalla.'
                                : 'Hay ${fmtMonto(total)} CUP${totalUsd > 0 ? ' y ${fmtMonto(totalUsd)} USD' : ''} pendientes de entrega, pero los movimientos no se pudieron componer en esta pantalla.',
                          )
                        : const EstadoVacio(
                            icono: Icons.check_circle_rounded,
                            titulo: 'Nada pendiente',
                            subtitulo:
                                'Todo lo cobrado ya se entregó.',
                          )
                    : ListView.builder(
                        padding: const EdgeInsets.all(AppEspacio.md),
                        itemCount: _items.length,
                        itemBuilder: (c, i) {
                          final it = _items[i];
                          if (it['tipo'] == 'suplemento') {
                            return Padding(
                              padding: const EdgeInsets.only(
                                  bottom: AppEspacio.sm),
                              child: Tarjeta(
                                padding: EdgeInsets.zero,
                                child: ListTile(
                                  leading: Icon(
                                      Icons.shopping_bag_rounded,
                                      color: AppColores.textoSecundario(context),
                                      size: 24),
                                  title: Text(
                                      '${it['suplemento_nombre']} x${it['cantidad']}'),
                                  subtitle: Text(
                                      '${fmtFecha(it['fecha'])}'
                                      '${_txt(it['nota']).isNotEmpty ? ' · ${it['nota']}' : ''}'),
                                  trailing: Text(
                                      '${fmtMonto(_num(it['total']))} ${it['moneda']}',
                                      style: const TextStyle(
                                          fontWeight:
                                              FontWeight.bold)),
                                ),
                              ),
                            );
                          }
                          if (it['tipo'] == 'servicio') {
                            return Padding(
                              padding: const EdgeInsets.only(
                                  bottom: AppEspacio.sm),
                              child: Tarjeta(
                                padding: EdgeInsets.zero,
                                child: ListTile(
                                  leading: Icon(
                                      Icons.bolt_rounded,
                                      color: AppColores.textoSecundario(context),
                                      size: 24),
                                  title: Text(switch (
                                      '${it['servicio_tipo']}') {
                                    'dosis_con_agua' =>
                                      'Dosis con agua',
                                    'agua_suelta' => 'Agua',
                                    _ => 'Dosis',
                                  }),
                                  subtitle: Text(
                                      '${fmtFecha(it['fecha'])}'
                                      '${_txt(it['cliente_nombre']).isNotEmpty ? ' · ${it['cliente_nombre']}' : ''}'),
                                  trailing: Text(
                                      // A5d-25: la moneda del ítem,
                                      // no CUP fijo.
                                      '${fmtMonto(_num(it['total']))} ${it['moneda'] ?? 'CUP'}',
                                      style: const TextStyle(
                                          fontWeight:
                                              FontWeight.bold)),
                                ),
                              ),
                            );
                          }
                          if (it['tipo'] == 'diario') {
                            return Padding(
                              padding: const EdgeInsets.only(
                                  bottom: AppEspacio.sm),
                              child: Tarjeta(
                                padding: EdgeInsets.zero,
                                child: ListTile(
                                  title: Text(
                                      'Pago diario — ${it['turno']}'),
                                  subtitle: Text(
                                      '${fmtFecha(it['fecha'])} · '
                                      '${it['cantidad']} clientes'
                                      '${_txt(it['nota']).isNotEmpty ? ' · ${it['nota']}' : ''}'),
                                  trailing: Text(
                                      // A5d-25: la moneda del ítem,
                                      // no CUP fijo.
                                      '${fmtMonto(_num(it['total']))} ${it['moneda'] ?? 'CUP'}',
                                      style: const TextStyle(
                                          fontWeight:
                                              FontWeight.bold)),
                                ),
                              ),
                            );
                          }
                          final esInsc =
                              it['es_inscripcion'] == true;
                          return Padding(
                            padding:
                                const EdgeInsets.only(bottom: AppEspacio.sm),
                            child: Tarjeta(
                              padding: EdgeInsets.zero,
                              child: ListTile(
                                leading: Icon(
                                    esInsc
                                        ? Icons.person_add_rounded
                                        : Icons.payments_rounded,
                                    color: AppColores.textoSecundario(context),
                                    size: 24),
                                title: Text(
                                    '${it['cliente_nombre']}',
                                    style: const TextStyle(
                                        fontWeight:
                                            FontWeight.w500)),
                                subtitle: Text(
                                    '${esInsc ? 'Inscripción' : etiquetaPeriodo(it, detallado: true)} · '
                                    '${fmtFecha(it['fecha'])}'),
                                trailing: Text(
                                    // A5d-25: la moneda del ítem,
                                    // no CUP fijo.
                                    '${fmtMonto(_num(it['monto']))} ${it['moneda'] ?? 'CUP'}',
                                    style: const TextStyle(
                                        fontWeight:
                                            FontWeight.bold)),
                                onTap: () async {
                                  final cid =
                                      (it['cliente_id'] as num?)
                                          ?.toInt();
                                  if (cid == null ||
                                      cid == 0) {
                                    return;
                                  }
                                  // 20×20 T2 · S01-249: la
                                  // ficha se ESPERA y al
                                  // volver se recarga el
                                  // detalle: un cobro o un
                                  // período tocado en la
                                  // ficha no deja aquí los
                                  // montos anteriores.
                                  await Navigator.of(context)
                                      .push(RutaIron(
                                          builder: (_) =>
                                              FichaScreen(
                                                  clienteId:
                                                      cid)));
                                  if (!mounted) return;
                                  await _cargar();
                                },
                              ),
                            ),
                          );
                        },
                      ),
              ),
          ),
        ],
      ),
    );
  }
}
