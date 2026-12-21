/// 💰 Pendiente a entregar / 📥 Pendiente a recoger.
///
/// Entrenadores: ven su propio efectivo pendiente de entregar al dueño.
/// Dueño (v1.0.15): ve el desglose por entrenador (nombre, cantidad de
/// pagos, total) y confirma el recibido de cada uno individualmente.
/// La confirmación encola la op `confirmar_entrega` y se aplica al
/// sincronizar; el espejo local se actualiza en el siguiente pull.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../bloque2_resto.dart';
import '../cobro_parcial.dart';
import '../entrenador_identidad.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import '../models/pendiente.dart';
import 'package:flutter/services.dart';
import '../sync.dart';
import 'app_bar.dart';
import 'arqueo.dart';
import 'hoja_cobrar_parcial.dart';
import 'hoja_liquidar.dart';
import 'recogida.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../app_log.dart';

/// 1.39 (G-A-17/G-A-18): la parte del listado de un
/// entrenador YA cubierta por lo recogido del libro C1:
/// la contribución completa menos el exceso que aún no
/// tiene pagos que lo cubran. Nunca negativa. PURA.

/// 1.49 (A5d-12): el BRUTO del pendiente del entrenador (la
/// suma de sus cuatro listas: mensuales por monto, diarios
/// por total, servicios por precio×cantidad y suplementos
/// CUP por monto) se calculaba dos veces con el mismo código
/// — en _cargarDatos (para el ajuste neto) y en el getter del
/// total. Una sola función pura; mismos operandos y orden.
double brutoPendienteEntrenador({
  required List<Map<String, dynamic>> mensuales,
  required List<Map<String, dynamic>> diarios,
  required List<Map<String, dynamic>> servicios,
  required List<Map<String, dynamic>> suplementos,
}) {
  double t = 0;
  for (final p in mensuales) {
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in diarios) {
    t += (d['total'] as num?)?.toDouble() ?? 0;
  }
  for (final s in servicios) {
    t += ((s['precio_unitario'] as num?)?.toDouble() ?? 0) *
        ((s['cantidad'] as num?)?.toDouble() ?? 0);
  }
  // Solo los suplementos CUP: los USD viven en el total USD.
  for (final s in suplementos) {
    if ((s['moneda'] as String? ?? 'CUP') != 'CUP') continue;
    t += (s['monto'] as num?)?.toDouble() ?? 0;
  }
  return t;
}

double cubiertoLibroC1({
  required double contribucion,
  required double exceso,
}) {
  final c = contribucion - exceso;
  return c > 0 ? c : 0;
}

/// 1.39 (G-A-17): el NETO que un entrenador aún debe
/// entregar en UNA moneda: listado + arrastre − cubierto
/// C1, con piso 0. Es la fórmula del cuadre a WhatsApp
/// (ARGON-137 M2); la tarjeta, su botón y el cuadre la
/// comparten para no afirmar tres cifras distintas de la
/// misma deuda. PURA.
/// 1.39 (Argón M3B-01, BLOQUEANTE): la base resta también
/// los ADELANTOS de gaveta — el dinero que el entrenador
/// ya sacó de su gaveta no se le puede pedir otra vez:
/// cobra 3.000 con 1.000 de adelanto → debe 2.000, no
/// 3.000. Es la misma base del arqueo (pendienteArqueo ya
/// netea adelantos); sin el término, la tarjeta y el
/// cuadre reclamaban el bruto. Los adelantos son solo
/// CUP: la llamada USD usa el defecto 0.
double netoPendienteEntrenador({
  required double listado,
  required double arrastre,
  required double contribucion,
  required double exceso,
  double adelantos = 0,
}) {
  final n = listado +
      arrastre -
      adelantos -
      cubiertoLibroC1(contribucion: contribucion, exceso: exceso);
  return n > 0 ? n : 0;
}

/// DIN-A-04 (1.48, residuo de DIN-2-04): los uids
/// ('tipo_id', el formato de [PendientePago.uid]) que ya
/// viajan en ops `confirmar_entrega` VIVAS en la cola de
/// ESTE entrenador. Es el espejo de `liquidacionEnCola`
/// para la confirmación por ids: si un pull sobrescribe
/// la marca optimista `entregado=1` del espejo antes de
/// que el servidor aplique la op, los pagos reaparecen
/// como pendientes y la re-derivación de ids vivos los
/// volvería a ofrecer — esta consulta a la cola viva es
/// la red que lo caza antes del diálogo. PURO sobre la
/// foto de la cola (pendingOpsLectura). Las ops legado
/// sin trainer_telegram_id no se atribuyen a nadie: no
/// prueban duplicado de ESTE entrenador.
Set<String> idsEnConfirmacionesEnCola(
    List<Map<String, dynamic>> ops, int trainerTelegramId) {
  const claves = {
    'pago_ids': 'mensual',
    'pago_diario_ids': 'diario',
    'suplemento_ids': 'suplemento',
    'servicio_ids': 'servicio',
    'adelanto_ids': 'adelanto',
  };
  final out = <String>{};
  for (final op in ops) {
    if ('${op['tipo']}' != 'confirmar_entrega') continue;
    try {
      final p = jsonDecode('${op['payload'] ?? ''}')
          as Map<String, dynamic>;
      if (LocalDb.normalizarTelegramId(p['trainer_telegram_id']) !=
          trainerTelegramId) {
        continue;
      }
      for (final e in claves.entries) {
        final ids = p[e.key];
        if (ids is! List) continue;
        for (final id in ids) {
          final n = (id as num?)?.toInt();
          if (n != null) out.add('${e.value}_$n');
        }
      }
    } catch (_) {}
  }
  return out;
}

class PendienteScreen extends StatefulWidget {
  /// 1.32 «Mostrador Táctico»: embebida = pestaña «A Entregar»
  /// de Mi Caja (Pilar 4), sin su AppBar.
  final bool embebida;
  const PendienteScreen({super.key, this.embebida = false});
  @override
  State<PendienteScreen> createState() => _PendienteScreenState();
}

class _PendienteScreenState extends State<PendienteScreen> {
  // Vista entrenador: su propio pendiente.
  List<Map<String, dynamic>> _mens = [];
  List<Map<String, dynamic>> _diarios = [];
  List<Map<String, dynamic>> _servicios = [];
  // Ronda 17 M4-H2: suplementos en efectivo en CUP pendientes
  // de entrega (la vista del dueño ya los incluía).
  // 1.39 (Argón M3B-03): también los USD, con su moneda en
  // la fila (antes se filtraban fuera y eran invisibles).
  List<Map<String, dynamic>> _suplementos = [];
  // 1.39 (Argón M3B-03): el «Recogido sin aplicar» PROPIO
  // del entrenador (vista entrenador): lo que el dueño ya
  // le recogió y aún no se aplica a sus pagos.
  double _sinAplicarPropioCup = 0;
  double _sinAplicarPropioUsd = 0;
  // 20×20 T3 · S01-252: la lectura del «recogido sin
  // aplicar» propio FALLÓ en esta carga — sus ceros no
  // son verdad y la vista lo dice (antes el catch era
  // mudo: ni bitácora ni marca).
  bool _sinAplicarFallo = false;
  // v1.3.0 (Pendiente v2): agrupado Entrenador > Días.
  List<EntrenadorPendiente> _entrenadores = [];
  List<Map<String, dynamic>> _crudos = [];
  // Gemini: totales USD separados (no mezclar con CUP).
  double _totalUsd = 0;
  // H11 (Argón caja): total CUP autoritativo (el mismo que usa la
  // liquidación) y su ajuste neto frente a la suma bruta de la
  // lista. Null hasta que _cargar lo calcula.
  double? _totalAutoritativoCup;
  double? _ajusteNetoCup;
  // v1.3.4 (C2d): detalle de ventas de suplementos indexado por id,
  // para el badge de "precio modificado" en el arqueo de caja.
  Map<int, Map<String, dynamic>> _detalleVentasSup = {};
  // 1.26.1 (Cobrar Parcial): saldo de arrastre vivo CUP
  // por entrenador (clave: trainerTelegramId en texto),
  // para la línea «Saldo de cobros parciales» de su
  // tarjeta y para enrutar su «Cobrar todo».
  Map<String, double> _arrastresCup = {};
  // 1.37 (H4): exceso «recogido sin aplicar» por entrenador
  // (clave: trainerTelegramId en texto): la parte de lo
  // recogido (libro C1) que aún no tiene pagos que la
  // cubran. Se muestra con su monto; nunca es un pendiente
  // negativo silencioso tras el piso 0.
  Map<String, double> _excesosCup = {};
  // 1.38 (ARGON-137 M2): contribución del libro C1 por
  // entrenador, para el Total neto del cuadre a WhatsApp.
  Map<String, double> _contribucionCup = {};
  // 1.39 (Argón M3B-01): adelantos de gaveta vivos por
  // entrenador (adelantosEnPendiente COMPLETO, con la
  // cola — la misma foto que el héroe vía
  // pendientePorEntrenador): la tarjeta y el cuadre los
  // restan de la base, como ya hace el arqueo.
  Map<String, double> _adelantosCup = {};
  // 1.39 (G-A-18 + Argón H-02): la misma contribución
  // del libro C1 en USD y el arrastre vivo USD por
  // entrenador — el cuadre netea la pata USD igual que
  // la CUP y la tarjeta del entrenador pinta su neto
  // USD. Antes solo se guardaba la CUP, el USD del
  // cuadre salía en bruto y se reclamaban dólares que
  // el dueño ya tenía en mano.
  Map<String, double> _contribucionUsd = {};
  Map<String, double> _arrastresUsd = {};
  // 1.38 (recogida USD): el mismo exceso, en USD — la
  // parte del libro C1 en USD que aún no tiene ventas USD
  // que la cubran. Cada moneda con su mapa: nunca se
  // suman entre sí.
  Map<String, double> _excesosUsd = {};
  // 1.37 (H4): tarjetas sintéticas de entrenadores que SOLO
  // tienen recogida registrada (sin pagos ni arrastre en la
  // lista): su «Cobrar todo» no confirma nada, solo explica.
  Set<String> _soloExceso = {};
  // 1.38 (ARGON-137 A1): claves con tarjeta solo-historial
  // (recogida exacta aplicada, anulable; nada que cobrar).
  Set<String> _soloHistorial = {};
  // 1.37 (H4): candado anti-doble-toque de la recogida (el
  // patrón de Admin: la serialización de datos no
  // deduplica dos registros tecleados a mano).
  bool _recogidaEnCurso = false;
  // 1.37 (H4-B1): historial de recogidas por entrenador
  // (clave: trainerTelegramId en texto) para la sección
  // «Recogidas» de su tarjeta, y su candado anti-doble.
  Map<String, List<Map<String, dynamic>>> _entregasPorTid = {};
  bool _anulacionEnCurso = false;
  bool _cargando = true;
  // 1.50 (A5d-22): token de generación de _cargar/_cargarDatos
  // — una carga vieja más lenta no pisa la foto nueva ni baja
  // _cargando antes de tiempo (patrón A5a-30/A5b-15).
  int _genCarga = 0;
  bool _confirmando = false;
  // 1.36 H-B2 (136-679): el fallo de carga se declara (sin
  // él, una lectura rota pintaba «nada pendiente»).
  bool _falloCarga = false;
  // DIN2-2-19 (1.49): hora de la última foto BUENA — con
  // datos en pantalla y refresco roto, la pantalla declara
  // la antigüedad de lo que enseña en vez de callarla.
  DateTime? _fotoDe;
  late final bool _esDueno;

  @override
  void initState() {
    super.initState();
    _esDueno = AuthService().isOwner;
    _cargar();
  }

  /// 1.26.1 (ajuste 1 de Argón): reconstruye la lista de
  /// tarjetas desde los crudos CONSERVANDO la tarjeta
  /// sintética de quien sigue debiendo solo arrastre.
  /// procesarPendientes solo ve pagos: sin esta
  /// reinyección, un cobro parcial que consume todos los
  /// pagos de un entrenador pero deja arrastre haría
  /// desaparecer su tarjeta en la vista optimista aunque
  /// el saldo siga vivo en _arrastresCup.
  List<EntrenadorPendiente> _reconstruirEntrenadores(
    List<Map<String, dynamic>> crudos,
    Map<String, double> arrastres, {
    Map<String, String> nombresPrevios = const {},
  }) =>
      reconstruirEntrenadores(crudos, arrastres,
          nombresPrevios: nombresPrevios,
          // 1.39 (Argón M3B-02): la reconstrucción
          // optimista conserva las sintéticas USD y las
          // de solo-exceso/solo-historial vigentes.
          arrastresUsd: _arrastresUsd,
          conservar: {..._soloExceso, ..._soloHistorial});

  Map<String, String> get _nombresActuales =>
      {for (final e in _entrenadores) e.trainerTelegramId: e.nombre};

  Future<void> _cargar() async {
    // A5d-22: cada arranque de carga invalida a las anteriores.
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
      // A5d-22: el fallo de una carga vieja no marca la nueva.
      if (mounted && gen == _genCarga) {
        setState(() => _falloCarga = true);
      }
    } finally {
      // A5d-22: solo la carga vigente baja la bandera.
      if (mounted && gen == _genCarga && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int gen) async {
    final auth = AuthService();
    if (_esDueno) {
      // El dueño no se cuenta a sí mismo en lo pendiente a recoger.
      final crudos = await pagosPendientesDetalle(
          excluirTid: auth.telegramId);
      // Gemini: USD separado del CUP.
      final usd = await pendienteRecogerUsd(
          excluirTelegramId: auth.telegramId);
      // H11 (Argón caja): el total autoritativo del dueño (misma
      // fuente que la liquidación) y su ajuste neto frente a la
      // suma bruta de la lista.
      final autCup =
          await pendienteRecoger(excluirTelegramId: auth.telegramId);
      final lista = procesarPendientes(crudos);
      // 1.26.1: arrastre vivo por entrenador (para la
      // línea de saldo y el enrutado de «Cobrar todo»).
      final arrastres = <String, double>{};
      for (final e in lista) {
        final t = int.tryParse(e.trainerTelegramId);
        if (t != null) {
          arrastres[e.trainerTelegramId] =
              await arrastreVivoCup(t);
        }
      }
      // 1.26.1: un entrenador que debe SOLO arrastre
      // (un parcial cubrió todos sus pagos) no sale de
      // pagosPendientesDetalle: se añade su tarjeta con
      // la línea de saldo para que el resto nunca quede
      // invisible; su cobro va por las mismas vías
      // («Cobrar parcial» con op_ids vacío, «Cobrar
      // todo» por liquidación).
      for (final e in (await arrastresVivosCup()).entries) {
        if (e.key == auth.telegramId) continue;
        final clave = '${e.key}';
        if (arrastres.containsKey(clave)) continue;
        arrastres[clave] = e.value.total;
        lista.add(EntrenadorPendiente(
          nombre:
              e.value.nombre.isNotEmpty ? e.value.nombre : 'Entrenador',
          trainerTelegramId: clave,
          dias: const [],
        ));
      }
      // 1.39 (Argón M3B-02): espejo USD del barrido de
      // arriba — quien debe SOLO arrastre USD (un parcial
      // USD cubrió todas sus ventas) tampoco sale de
      // pagosPendientesDetalle: su tarjeta sintética nace
      // aquí y el bucle de contribuciones le rellena su
      // arrastre y su neto USD.
      final enListaTrasCup = {
        for (final e in lista) e.trainerTelegramId
      };
      for (final e in (await arrastresVivosUsd()).entries) {
        if (e.key == auth.telegramId) continue;
        final clave = '${e.key}';
        if (enListaTrasCup.contains(clave)) continue;
        lista.add(EntrenadorPendiente(
          nombre:
              e.value.nombre.isNotEmpty ? e.value.nombre : 'Entrenador',
          trainerTelegramId: clave,
          dias: const [],
        ));
      }
      // 1.37 (H4): exceso «recogido sin aplicar» por
      // entrenador — lo que el libro C1 descuenta por encima
      // de su lista visible y de su arrastre. Quien SOLO
      // tiene recogida (ni pagos ni arrastre: no sale de
      // pagosPendientesDetalle) recibe tarjeta sintética,
      // como la de solo-arrastre, para que el exceso nunca
      // quede invisible tras el piso 0 del pendiente.
      final excesos = <String, double>{};
      // 1.38 (ARGON-137 M2): contribución completa del
      // libro C1 por entrenador — el cuadre a WhatsApp la
      // necesita para dar el Total NETO, no el bruto.
      final contribuciones = <String, double>{};
      // 1.39 (G-A-18 + Argón H-02): contribución y
      // arrastre del libro USD por entrenador, para el
      // neto USD del cuadre (los insumos ya se leían
      // para el exceso; ahora también se guardan).
      final contribucionesUsd = <String, double>{};
      final arrastresUsd = <String, double>{};
      final excesosUsd = <String, double>{};
      // 1.39 (Argón M3B-01): adelantos de gaveta por
      // entrenador — insumo de la base neta de la tarjeta,
      // del cuadre y de la fórmula del exceso.
      final adelantosPorTid = <String, double>{};
      final soloExceso = <String>{};
      // 1.38 (ARGON-137 A1): tarjetas que existen SOLO
      // para que su recogida exacta aplicada siga siendo
      // anulable (contribución 0, sin pagos ni exceso).
      final soloHistorial = <String>{};
      for (final e in lista) {
        final t = int.tryParse(e.trainerTelegramId);
        if (t == null) continue;
        final contribucion = await contribucionLibroC1(t);
        contribuciones[e.trainerTelegramId] = contribucion;
        // 1.39 (Argón M3B-01): adelantos COMPLETOS (con la
        // cola), como el héroe — la variante solo-espejo
        // del arqueo subestimaría la base neta.
        final adelantos = await adelantosEnPendiente(t);
        adelantosPorTid[e.trainerTelegramId] = adelantos;
        final ex = excesoRecogidoSinAplicar(
          contribucionLibro: contribucion,
          listadoCup: e.totalPorMoneda('CUP'),
          arrastreCup: arrastres[e.trainerTelegramId] ?? 0,
          adelantos: adelantos,
        );
        if (ex > 0.01) excesos[e.trainerTelegramId] = ex;
        // 1.38: la misma fórmula en USD, con SUS insumos
        // (libro USD, lista USD, arrastre USD).
        // 1.39 (G-A-18 + Argón H-02): los insumos se
        // GUARDAN en sus mapas (antes la contribución se
        // calculaba solo para el exceso y se perdía: el
        // cuadre no podía netear el USD).
        final contribucionUsd =
            await contribucionLibroC1(t, moneda: 'USD');
        contribucionesUsd[e.trainerTelegramId] = contribucionUsd;
        final arrastreUsd = await arrastreVivoUsd(t);
        arrastresUsd[e.trainerTelegramId] = arrastreUsd;
        final exUsd = excesoRecogidoSinAplicar(
          contribucionLibro: contribucionUsd,
          listadoCup: e.totalPorMoneda('USD'),
          arrastreCup: arrastreUsd,
        );
        if (exUsd > 0.01) excesosUsd[e.trainerTelegramId] = exUsd;
      }
      final enLista = {for (final e in lista) e.trainerTelegramId};
      Map<int, String> canon = const {};
      for (final t in await entrenadoresConEntregasC1()) {
        final clave = '$t';
        if (enLista.contains(clave)) continue;
        if (t == auth.telegramId) continue;
        // Sin lista: el exceso es la fórmula con listado
        // 0, pero el arrastre de CADA moneda se resta
        // igual que en la rama en-lista (ARGON-USD-APP
        // 2.2). La premisa vieja («sin lista ni arrastre»)
        // era falsa en USD: las tarjetas previas por
        // arrastre nacen solo del CUP, así que un
        // entrenador con solo arrastre USD nunca entra en
        // lista y su arrastre se convertía en exceso
        // falso. 1.38: por moneda — quien solo recogió
        // USD también recibe su tarjeta sintética.
        final contribucion = await contribucionLibroC1(t);
        contribuciones[clave] = contribucion;
        final contribucionUsd =
            await contribucionLibroC1(t, moneda: 'USD');
        // 1.39 (G-A-18 + Argón H-02): también la
        // sintética guarda su contribución USD.
        contribucionesUsd[clave] = contribucionUsd;
        // 1.39 (Argón M3B-01): la sintética también
        // registra sus adelantos (su exceso los suma).
        final adelantosSint = await adelantosEnPendiente(t);
        adelantosPorTid[clave] = adelantosSint;
        if (contribucion <= 0.01 && contribucionUsd <= 0.01) {
          // 1.38 (ARGON-137 A1): contribución 0 también es
          // el estado FINAL de la recogida exacta aplicada
          // (el servidor ya marcó sus ids entregados). Sin
          // tarjeta, su «Anular recogida» quedaba
          // inalcanzable: la tarjeta sintética la sostiene,
          // sin exceso ni pagos que cobrar. (Compuesto en
          // la integración con la recogida USD: la puerta
          // de solo-historial exige las DOS monedas en 0;
          // con exceso USD la tarjeta nace como solo-exceso
          // y la anulación sigue alcanzable desde su
          // sección de historial.)
          if (await tieneRecogidaExactaAplicada(t)) {
            if (canon.isEmpty) {
              canon = await nombresCanonEntrenadores();
            }
            soloHistorial.add(clave);
            lista.add(EntrenadorPendiente(
              nombre: (canon[t] ?? '').isNotEmpty
                  ? canon[t]!
                  : 'Entrenador',
              trainerTelegramId: clave,
              dias: const [],
            ));
          }
          continue;
        }
        if (canon.isEmpty) {
          canon = await nombresCanonEntrenadores();
        }
        final exSint = excesoRecogidoSinAplicar(
          contribucionLibro: contribucion,
          listadoCup: 0,
          arrastreCup: await arrastreVivoCup(t),
          adelantos: adelantosSint,
        );
        if (exSint > 0.01) excesos[clave] = exSint;
        final arrastreUsdSint = await arrastreVivoUsd(t);
        arrastresUsd[clave] = arrastreUsdSint;
        final exSintUsd = excesoRecogidoSinAplicar(
          contribucionLibro: contribucionUsd,
          listadoCup: 0,
          arrastreCup: arrastreUsdSint,
        );
        if (exSintUsd > 0.01) excesosUsd[clave] = exSintUsd;
        soloExceso.add(clave);
        lista.add(EntrenadorPendiente(
          nombre: (canon[t] ?? '').isNotEmpty
              ? canon[t]!
              : 'Entrenador',
          trainerTelegramId: clave,
          dias: const [],
        ));
      }
      // 1.37 (H4-B1): historial de recogidas por
      // entrenador para la sección «Recogidas» de su
      // tarjeta (con su anulación). Solo quien tiene
      // recogidas entra en el mapa.
      final entregasPorTid = <String, List<Map<String, dynamic>>>{};
      for (final e in lista) {
        final t = int.tryParse(e.trainerTelegramId);
        if (t == null) continue;
        final h = await historialEntregasC1(t);
        if (h.isNotEmpty) entregasPorTid[e.trainerTelegramId] = h;
      }
      double brutoCup = 0;
      for (final e in lista) {
        brutoCup += e.totalPorMoneda('CUP');
      }
      final ajusteCup = brutoCup - autCup;
      // v1.3.4 (C2d): espejo de ventas para el badge de precio modificado.
      // 1.49 (A5d-02): solo las ventas de los suplementos
      // pendientes pintados (mirrorPorIds por los ids de la
      // lista): el badge solo consulta esos ids y antes se
      // retenía el historial COMPLETO de ventas en memoria
      // en cada apertura/refresco.
      final idsSup = <int>{
        for (final e in lista)
          for (final d in e.dias) ...d.suplementoIds,
      };
      final ventasSup = await LocalDb.instance
          .mirrorPorIds('ventas_suplementos', idsSup.toList());
      // A5d-22: una respuesta vieja no pisa la foto nueva.
      if (mounted && gen == _genCarga) {
        setState(() {
          _crudos = crudos;
          _entrenadores = lista;
          _arrastresCup = arrastres;
          _excesosCup = excesos;
          _contribucionCup = contribuciones;
          _adelantosCup = adelantosPorTid;
          _contribucionUsd = contribucionesUsd;
          _arrastresUsd = arrastresUsd;
          _excesosUsd = excesosUsd;
          _entregasPorTid = entregasPorTid;
          _soloExceso = soloExceso;
          _soloHistorial = soloHistorial;
          _totalUsd = usd;
          _totalAutoritativoCup = autCup;
          _ajusteNetoCup = ajusteCup.abs() > 0.01 ? ajusteCup : 0;
          _detalleVentasSup = {
            for (final v in ventasSup)
              (v['id'] as num).toInt(): v
          };
          _cargando = false;
          _falloCarga = false;
          // DIN2-2-19: la foto buena lleva su hora.
          _fotoDe = ahoraHabana();
        });
      }
    } else {
      final tid = auth.telegramId;
      final (m, d, s, _) = await detallePendiente(tid);
      // Ronda 17 M4-H2: los suplementos en efectivo en CUP
      // también son pendiente a entregar (misma fuente que
      // la vista del dueño, filtrada por este entrenador).
      // Los USD ya van en _totalUsd (pendienteEntregaUsd).
      final sups = <Map<String, dynamic>>[];
      if (tid != null) {
        for (final p in await pagosPendientesDetalle()) {
          // 1.39 (Argón M3B-03): sin el filtro de moneda
          // — los suplementos USD también son pendiente
          // del entrenador y su fila pinta su moneda (los
          // totales CUP de abajo los siguen excluyendo:
          // el USD vive en _totalUsd).
          if (p['tipo'] == 'suplemento' &&
              p['trainer_telegram_id'] == tid) {
            sups.add(p);
          }
        }
      }
      // 1.39 (Argón M3B-03): su propio «Recogido sin
      // aplicar» (lectura secundaria: si falla, no nace).
      var sinAplicarPropioCup = 0.0;
      var sinAplicarPropioUsd = 0.0;
      var sinAplicarFalloCarga = false;
      if (tid != null) {
        try {
          // A5d-01: la lectura compartida del par de mapas
          // (antes dos mapas completos para leer solo [tid]).
          final propio = await recogidoSinAplicarDe(tid);
          sinAplicarPropioCup = propio.cup;
          sinAplicarPropioUsd = propio.usd;
        } catch (e) {
          // 20×20 T3 · S01-252: bitácora y marca — el
          // recogido es dinero y su cero no puede
          // pintarse como verdad.
          AppLog.error('ui', 'pendiente_sin_aplicar_fallo', d: '$e');
          sinAplicarFalloCarga = true;
        }
      }
      // Gemini: USD separado del CUP.
      final usd = await pendienteEntregaUsd(tid);
      // H11 (Argón caja): total autoritativo del entrenador (el
      // mismo que usa su liquidación: pendienteDeltaC1) y ajuste
      // neto frente a la suma bruta de sus listas.
      final autCup = tid != null ? await pendienteDeltaC1(tid) : 0.0;
      // A5d-12: el bruto sale de la función pura compartida
      // (la misma que usa el getter _totalEntrenador).
      final bruto = brutoPendienteEntrenador(
          mensuales: m, diarios: d, servicios: s, suplementos: sups);
      final ajusteCup = bruto - autCup;
      // A5d-22: una respuesta vieja no pisa la foto nueva.
      if (mounted && gen == _genCarga) {
        setState(() {
          _mens = m;
          _diarios = d;
          _servicios = s;
          _suplementos = sups;
          _sinAplicarPropioCup = sinAplicarPropioCup;
          _sinAplicarPropioUsd = sinAplicarPropioUsd;
          _sinAplicarFallo = sinAplicarFalloCarga;
          _totalUsd = usd;
          _totalAutoritativoCup = autCup;
          _ajusteNetoCup = ajusteCup.abs() > 0.01 ? ajusteCup : 0;
          _cargando = false;
          _falloCarga = false;
          // DIN2-2-19: la foto buena lleva su hora.
          _fotoDe = ahoraHabana();
        });
      }
    }
  }

  // A5d-12: el total del entrenador es el bruto compartido.
  double get _totalEntrenador => brutoPendienteEntrenador(
      mensuales: _mens,
      diarios: _diarios,
      servicios: _servicios,
      suplementos: _suplementos);

  double get _totalDueno {
    double t = 0;
    for (final e in _entrenadores) {
      t += e.totalPorMoneda('CUP');
    }
    return t;
  }

  /// DIN-A-05 (1.48): recalcula el ajuste neto CUP contra
  /// el bruto que queda en pantalla. TODO optimista que
  /// descuente del total autoritativo debe llamarla tras
  /// reconstruir la lista: sin ella, la línea explicativa
  /// «Ajuste neto…» de la cabecera quedaba descuadrada
  /// hasta el próximo _cargar() (DIN-2-05: lo hacían el
  /// cobro parcial, «Cobrar todo» y «Liquidar con
  /// arrastre»; _confirmarPorIds era el único que la
  /// recalculaba, corrección 1.36 H-A2).
  void _recalcularAjusteNetoCup() {
    if (_totalAutoritativoCup == null) return;
    final ajuste = _totalDueno - _totalAutoritativoCup!;
    _ajusteNetoCup = ajuste.abs() > 0.01 ? ajuste : 0;
  }

  /// 1.39 (Argón M3B-02): el total USD de la cabecera en
  /// NETO por entrenador (listado + arrastre USD −
  /// cubierto del libro USD), desde los mapas vigentes.
  /// Los recálculos optimistas sumaban el BRUTO de la
  /// lista: tras un cobro o una liquidación, la cabecera
  /// saltaba por encima del neto real (héroe 130 frente a
  /// tarjetas que sumaban 80) hasta la siguiente carga.
  double _totalUsdNeto() {
    var t = 0.0;
    for (final e in _entrenadores) {
      t += netoPendienteEntrenador(
        listado: e.totalPorMoneda('USD'),
        arrastre: _arrastresUsd[e.trainerTelegramId] ?? 0,
        contribucion: _contribucionUsd[e.trainerTelegramId] ?? 0,
        exceso: _excesosUsd[e.trainerTelegramId] ?? 0,
      );
    }
    return t;
  }

  /// 1.50 (A5d-19): la guarda _confirmando se toma de
  /// forma SÍNCRONA al entrar, antes de cualquier await o
  /// diálogo (antes se ponía tras el diálogo de
  /// confirmación y _liquidarConArrastre ni la ponía):
  /// el doble toque y la reentrada en hojas no modales
  /// ya no confirman dos veces.
  Future<void> _confirmarPorIds(PendienteDia dia, String nombre,
      String etiqueta, String trainerTelegramId) async {
    if (!_esDueno || _confirmando) return;
    setState(() => _confirmando = true);
    try {
      await _confirmarPorIdsReal(dia, nombre, etiqueta,
          trainerTelegramId);
    } finally {
      if (mounted && _confirmando) {
        setState(() => _confirmando = false);
      }
    }
  }

  /// v1.3.0 (Pendiente v2): confirma por lista de IDs (día o todo).
  /// Optimistic UI: actualiza al instante, persiste en background.
  Future<void> _confirmarPorIdsReal(PendienteDia dia, String nombre,
      String etiqueta, String trainerTelegramId) async {
    // Ronda 17 M4-H3: confirmar recibidos es solo del dueño
    // (la vista del entrenador es de lectura).
    if (!_esDueno) return;
    // H11 (Argón caja): la confirmación ciega por IDs NO descuenta
    // adelantos ni restos C1: con adelantos vivos o resto ≠ 0, no
    // se confirma aquí; se redirige a Arqueo, donde la liquidación
    // sí los descuenta. Sin esto, confirmar 1000 con 400 de
    // adelanto dejaba un descuadre de 400.
    // 1.49 (A5d-11): la guarda H11 es la COMPARTIDA
    // (_redirigirArqueoSiBloqueado, la que ya usaban los demás
    // flujos): esta copia en línea era la única que no la
    // usaba y podía divergir de la regla.
    final tidBloqueo = int.tryParse(trainerTelegramId);
    // DIN2-2-02 (1.49): sin entrenador identificado
    // (tidBloqueo == null, la tarjeta «Sin asignar») las
    // tres guardas de abajo no pueden correr — ni H11, ni
    // la re-derivación de ids vivos, ni el cruce con la
    // cola — y la confirmación quedaría ciega y sin
    // atribución fiable. El productor vivo nunca emite
    // filas sin tid (pagosPendientesDetalle las descarta),
    // así que este camino es hoy inalcanzable; si una
    // fuente futura lo abriera, la puerta queda CERRADA,
    // no abierta: no se confirma lo que no se puede
    // revalidar ni atribuir.
    if (tidBloqueo == null) {
      mostrarSnack(context, 'Este grupo no trae entrenador identificado: no se puede confirmar un recibido sin saber de quién es. Si el pendiente es real, regístralo desde el Arqueo cuando tenga entrenador asignado.', significado: SignificadoChip.alerta);
      return;
    }
    // A5d-11: con tid, la guarda H11 es la COMPARTIDA.
    if (await _redirigirArqueoSiBloqueado(tidBloqueo)) {
      return;
    }
    // (M2-A A2) la foto de pantalla puede estar vieja: otro
    // flujo (una liquidación, una entrega por el bot) pudo
    // cerrar parte de estos pagos tras cargar la lista, y
    // confirmar los ids de la FOTO marcaba como entregado lo
    // ya liquidado — o lo dejaba fuera del total mostrado. Se
    // re-derivan los ids vivos y el día se filtra a los que
    // SIGUEN pendientes; el diálogo de abajo ya enseña el
    // total filtrado, no el de la foto.
    // 20×20 T3 · S01-255: la foto que el dueño TOCÓ
    // (conteo y total), para que el diálogo pueda decir
    // que la re-derivación cambió la cifra — hoy enseñaba
    // el total nuevo sin explicar nada.
    final pagosFoto = dia.pagos.length;
    final totalFoto = dia.pagos.isEmpty
        ? 0.0
        : dia.totalPorMoneda(dia.pagos.first.moneda);
    var cambioAlComprobar = false;
    if (tidBloqueo != null) {
      final frescos =
          await idsPendientesEntrega(trainerId: tidBloqueo);
      final vivosPorTipo = <String, Set<int>>{
        'mensual': frescos.pagos.toSet(),
        'diario': frescos.diarios.toSet(),
        'suplemento': frescos.suplementos.toSet(),
        'servicio': frescos.servicios.toSet(),
      };
      final filtrados = [
        for (final p in dia.pagos)
          if (vivosPorTipo[p.tipo]?.contains(p.id) ?? false) p,
      ];
      if (filtrados.isEmpty) {
        if (!mounted) return;
        mostrarSnack(context, 'Ese pendiente ya cambió: recargué la lista para que confirmes con la foto actual.', significado: SignificadoChip.alerta);
        await _cargar();
        return;
      }
      if (filtrados.length != dia.pagos.length) {
        cambioAlComprobar = true;
        dia = PendienteDia(fecha: dia.fecha, pagos: filtrados);
      }
    }
    // DIN-A-04 (1.48, residuo NV de DIN-2-04): la
    // re-derivación de arriba lee el ESPEJO — si un pull
    // sobrescribió la marca optimista de una confirmación
    // aún sin sincronizar, sus ids vuelven a parecer
    // vivos y nacería una SEGUNDA op confirmar_entrega
    // sobre los mismos pagos. La cola viva es la fuente
    // que no miente: si algún id del grupo ya viaja en
    // una op de este entrenador, no se confirma otra vez.
    if (tidBloqueo != null) {
      final enCola = idsEnConfirmacionesEnCola(
          await LocalDb.instance.pendingOpsLectura(), tidBloqueo);
      if (dia.pagos.any((p) => enCola.contains(p.uid))) {
        if (!mounted) return;
        mostrarSnack(context, 'Parte de este pendiente ya viaja en una confirmación que aún no sincroniza: espera a que se aplique para no confirmarlo dos veces. Recargué la lista.', significado: SignificadoChip.alerta);
        await _cargar();
        return;
      }
    }
    // Campo 2026-11-02 (1.22): un día que no es CUP NO se
    // confirma por esta vía: confirmar_entrega valida solo
    // efectivo CUP y el servidor rechaza la op entera (la
    // venta USD #5 bloqueó la entrega de Gabriel). El USD se
    // liquida en el Arqueo principal (liquidar_caja), como los
    // adelantos de H11: se redirige en vez de encolar una op
    // condenada.
    // Autoauditoría 1.22 #1: la guarda mira CUALQUIER pago no
    // CUP del grupo, no solo el primero (un pseudo-día mezclado
    // con el primer pago en CUP colaba la venta USD igual).
    final monedaDia = dia.pagos
        .where((p) => p.moneda != 'CUP')
        .firstOrNull
        ?.moneda;
    if (monedaDia != null) {
      if (!mounted) return;
      // 20×20 T5 · S01-254: diálogo breve y navegar solo
      // al pulsar «Ir al Arqueo» (antes snack + empuje
      // inmediato, sin entrenador ni elección).
      await _irAlArqueoConEleccion(
        titulo: 'Se liquida en el Arqueo',
        mensaje: 'El pendiente en $monedaDia se liquida en el Arqueo principal, no en la confirmación de entrega.',
      );
      return;
    }
    // Fix #15 (Sol): el día ya viene separado por moneda (ver
    // procesarPendientes), pero mostramos la moneda real por seguridad.
    final moneda = dia.pagos.isEmpty
        ? 'CUP'
        : dia.pagos.first.moneda;
    final total = dia.totalPorMoneda(moneda);
    // El total CUP del día: lo usa el descuento optimista del
    // autoritativo más abajo (con la guarda de arriba, aquí
    // moneda siempre es CUP y coincide con `total`).
    final totalCup = dia.totalPorMoneda('CUP');
    // 1.49 (A5d-13): la rama «mixta» era inalcanzable — la
    // guarda de arriba ya redirige al Arqueo si CUALQUIER pago
    // del día no es CUP, así que aquí todos son de `moneda`
    // (la mezcla se liquida en Arqueo, nunca mixto). Fuera el
    // código muerto y su aviso de mezcla.
    final textoMontos = '${fmtMonto(total)} $moneda';
    // DIN2-2-20 (1.49): las ventas con PRECIO MODIFICADO
    // se enumeran EN el diálogo de confirmación — el chip
    // ámbar vive en la fila, pero la señal no llegaba al
    // momento de la firma: una venta cobrada a 200 con
    // oficial 500 se confirmaba sin fricción y los 300
    // dejaban de existir para toda reclamación. La
    // comparación es la del chip (centavos enteros).
    final lineasModificados = <String>[];
    for (final p in dia.pagos) {
      if (p.tipo != 'suplemento') continue;
      final v = _detalleVentasSup[p.id];
      if (v == null) continue;
      final oficialCent = (v['precio_oficial_centavos'] as num?)
              ?.toInt() ??
          (((v['precio_oficial'] as num?)?.toDouble() ?? 0) * 100)
              .round();
      final cobradoCent = (v['precio_venta_centavos'] as num?)
              ?.toInt() ??
          (((v['precio'] as num?)?.toDouble() ?? 0) * 100).round();
      if (oficialCent == 0 || cobradoCent == 0) continue;
      if (cobradoCent == oficialCent) continue;
      final monV = '${v['moneda'] ?? p.moneda}';
      lineasModificados.add('• ${p.descripcion}: oficial '
          '${fmtMonto(oficialCent / 100)} $monV → cobrado '
          '${fmtMonto(cobradoCent / 100)} $monV');
    }
    // P-GES-20 (1.48): los ids de ADELANTOS se derivan ANTES del
    // diálogo y quedan congelados para la op (antes se releían
    // tras confirmar, fuera del total confirmado).
    final tidPrevio = int.tryParse(trainerTelegramId);
    final adelantosCongelados = tidPrevio == null
        ? const <int>[]
        : (await idsPendientesEntrega(trainerId: tidPrevio)).adelantos;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Confirmar recibido de $nombre'),
        // 20×20 T3 · S01-256 + S01-255: el momento de
        // firma ya no es un único Text plano — el importe
        // MANDA (titular), cada dato va en su línea y, si
        // la re-derivación filtró pagos, el diálogo dice
        // que la cifra cambió respecto a la tarjeta tocada
        // (la cifra a confirmar sigue siendo la filtrada).
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(textoMontos,
                style: Theme.of(ctx)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: AppEspacio.xs),
            Text('¿Confirmas que recibiste este importe de '
                '$nombre?'),
            if (etiqueta.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(etiqueta),
            ],
            if (cambioAlComprobar) ...[
              const SizedBox(height: AppEspacio.sm),
              Text('Cambió al comprobar: la tarjeta traía '
                  '${fmtMonto(totalFoto)} $moneda en $pagosFoto '
                  'pagos; quedan ${dia.pagos.length} vivos por '
                  '$textoMontos.'),
            ],
            if (lineasModificados.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                  '⚠️ Ventas con precio modificado en este grupo:'),
              for (final l in lineasModificados) Text(l),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          BotonPrimario(
            texto: 'Confirmar',
            onPressed: () => Navigator.pop(ctx, true),
            expandido: false,
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 1.50 (A5d-21): revalidación H11 TRAS congelar y tras
    // el diálogo — si un adelanto NUEVO apareció entre la
    // guarda inicial y este momento, no está en el total
    // que el dueño confirmó en pantalla: se aborta y se
    // recarga, no se salda fuera de la foto confirmada
    // (P-GES-20 congeló los ids pero no revalidaba).
    if (tidPrevio != null) {
      final adelantosAhora =
          (await idsPendientesEntrega(trainerId: tidPrevio))
              .adelantos
              .toSet();
      final congeladosSet = adelantosCongelados.toSet();
      if (adelantosAhora.difference(congeladosSet).isNotEmpty) {
        if (!mounted) return;
        mostrarSnack(context,
            'Apareció un adelanto nuevo de $nombre mientras '
            'confirmabas: no se confirmó nada para no saldar '
            'fuera del total que viste. Recargué la lista.',
            significado: SignificadoChip.alerta);
        await _cargar();
        return;
      }
    }
    // A5d-19: la antigua comprobación `if (_confirmando)
    // return;` tras el diálogo desaparece: la guarda la
    // posee la envoltura desde la entrada (con la guarda
    // tomada al entrar, este check abortaría TODA
    // confirmación).
    // Gemini: UIDs compuestos para evitar colisión de IDs.
    final uids = dia.pagos.map((p) => p.uid).toSet();
    // Optimistic UI: quitar de la lista al instante.
    final crudosAnteriores =
        List<Map<String, dynamic>>.from(_crudos);
    // DIN2-2-04 (1.49): la foto de los DOS campos que el
    // setState optimista muta y el catch debe restaurar —
    // sin guardarlos, un fallo al guardar dejaba el héroe
    // descontado (autoritativo y ajuste) sobre una lista ya
    // restaurada: la pantalla se contradecía y el dueño
    // sub-reclamaba hasta recargar a mano.
    final autoritativoAnterior = _totalAutoritativoCup;
    final ajusteAnterior = _ajusteNetoCup;
    setState(() {
      _crudos.removeWhere((p) {
        final tipo = '${p['tipo']}';
        // DIN2-2-23 (1.49): id tolerante (num o texto) —
        // el cast duro `as int?` lanzaba con un id legado
        // en double/texto y la mutación optimista moría a
        // mitad, sin encolar el dinero.
        final id = (p['id'] as num?)?.toInt() ??
            int.tryParse('${p['id'] ?? ''}') ??
            -1;
        return uids.contains('${tipo}_$id');
      });
      _entrenadores = _reconstruirEntrenadores(_crudos, _arrastresCup,
          nombresPrevios: _nombresActuales);
      // Argón B2: recalcular _totalUsd en el setState optimista.
      _totalUsd = _totalUsdNeto();
      // (1.36 H-A2 136-670) el total autoritativo CUP también se
      // descuenta en el setState optimista, como en cobro parcial
      // y liquidación: sin esto la cabecera seguía enseñando el
      // total anterior (con los pagos ya confirmados) hasta la
      // próxima carga. El ajuste neto se recalcula contra el
      // bruto que queda en pantalla.
      if (_totalAutoritativoCup != null) {
        _totalAutoritativoCup = (_totalAutoritativoCup! - totalCup)
            .clamp(0.0, double.infinity);
        // DIN-A-05 (1.48): vía única del recálculo (antes
        // esta fórmula vivía solo aquí, en línea).
        _recalcularAjusteNetoCup();
      }
      _confirmando = true;
    });
    try {
      // Gemini: solo el guardado local va en el try.
      final tidConf = int.tryParse(trainerTelegramId);
      await confirmarEntregaPorIds(
        mensualIds: dia.mensualIds,
        diarioIds: dia.diarioIds,
        // v1.3.1 (Alto #1): incluir ventas de suplementos o reaparecen.
        suplementoIds: dia.suplementoIds,
        // Ítem 10: y las de servicios, con los ids que se ven.
        servicioIds: dia.servicioIds,
        // Argón Dinero #2: saldar también los adelantos de su
        // gaveta ya neteados en el total que se está
        // confirmando (pendientePorEntrenador los resta).
        // P-GES-20: los adelantos CONGELADOS antes del diálogo.
        adelantoIds: adelantosCongelados,
        entrenadorNombre: nombre,
        trainerTelegramId: tidConf,
      );
    } catch (e) {
      // DIN2-2-04 (1.49): el rollback restaura TAMBIÉN el
      // autoritativo y el ajuste neto (quedaban descontados
      // sobre la lista restaurada) y el fallo queda en
      // bitácora, como el resto de fallos de dinero.
      AppLog.error('ui', 'confirmar_entrega_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _crudos = crudosAnteriores;
          _entrenadores = _reconstruirEntrenadores(
              _crudos, _arrastresCup,
              nombresPrevios: _nombresActuales);
          _totalUsd = _totalUsdNeto();
          _totalAutoritativoCup = autoritativoAnterior;
          _ajusteNetoCup = ajusteAnterior;
        });
        mostrarSnack(context, 'Error al guardar, intenta de nuevo', significado: SignificadoChip.error);
      }
      return;
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
    // Gemini: push fuera del try — si falla por red, queda en cola
    // y NO revierte la UI (ya está guardado localmente).
    unawaited(SyncEngine.instance.push());
    if (!mounted) return;
    mostrarSnack(context, 'Recibido de $nombre confirmado '
            '(se aplicará al sincronizar)', significado: SignificadoChip.exito);
    // Gemini: NO llamar _cargar() aquí — el estado optimista ya está
    // actualizado. Recargar ahora haría reaparecer los pagos porque
    // el mirror aún no se actualizó (el push va en background).
  }

  /// (M2-A A1) mensaje al fallar una liquidación: si el
  /// servicio rechazó por liquidación YA EN COLA, se dice tal
  /// cual (es accionable: esperar a que sincronice); el resto
  /// conserva el genérico de siempre.
  String _msgErrorLiquidacion(Object e) =>
      '$e'.contains('en cola de sincronización')
          ? '$e'.replaceFirst('Exception: ', '')
          : 'Error al guardar, intenta de nuevo';

  /// H11 compartido (1.26.1): si el entrenador tiene
  /// adelantos vivos o resto C1 sin liquidar, avisar y
  /// llevar al Arqueo, donde la liquidación sí los
  /// descuenta. Devuelve true si redirigió (el llamador
  /// aborta su flujo). Es la misma guarda que
  /// 20×20 T5 · S01-254/259/269: ir al Arqueo desde
  /// Pendiente es una ELECCIÓN del dueño, no un empujón:
  /// un diálogo breve nombra el motivo (y la moneda) y se
  /// navega solo al pulsar «Ir al Arqueo» — antes un snack
  /// empujaba la pantalla encima y la explicación quedaba
  /// tapada; al volver del Arqueo se recarga la lista.
  Future<void> _irAlArqueoConEleccion({
    required String titulo,
    required String mensaje,
  }) async {
    if (!mounted) return;
    final ir = await DialogoApp.confirmar(
      context,
      titulo: titulo,
      mensaje: mensaje,
      aceptar: 'Ir al Arqueo',
      cancelar: 'Ahora no',
      icono: Icons.account_balance_wallet_rounded,
    );
    if (!ir || !mounted) return;
    await Navigator.push(context,
        RutaIron(builder: (_) => const ArqueoScreen()));
    if (mounted) _cargar();
  }

  /// _confirmarPorIds aplica en línea.
  Future<bool> _redirigirArqueoSiBloqueado(int tid) async {
    final adelantos = await adelantosEnPendiente(tid);
    double restoC1 = 0;
    for (final e in await historialEntregasC1(tid)) {
      restoC1 += (e['resto_sin_ids'] as num?)?.toDouble() ?? 0;
    }
    if (adelantos <= 0.01 && restoC1.abs() <= 0.01) return false;
    if (!mounted) return true;
    await _irAlArqueoConEleccion(
      titulo: 'Se liquida en el Arqueo',
      mensaje: 'Este entrenador tiene adelantos o entregas parciales sin liquidar: liquida desde Arqueo para no dejar descuadres.',
    );
    return true;
  }

  /// 1.26.1: «Cobrar parcial» — el dueño teclea cuánto
  /// recogió; el monto se compone FIFO (arrastre primero,
  /// luego los pagos más viejos) y se encola como
  /// liquidar_caja, sin partir ningún pago.
  /// 20×20 T5 · S01-260: la guarda se toma SÍNCRONA al
  /// entrar, antes de los awaits de preparación (foto,
  /// arqueo) y de abrir la hoja — antes solo se miraba
  /// _confirmando sin ponerlo hasta confirmar, y un doble
  /// toque lanzaba dos flujos de cobro parcial. Mismo
  /// patrón A5d-19 de _confirmarPorIds.
  Future<void> _abrirCobrarParcial(
      EntrenadorPendiente ent) async {
    if (!_esDueno || _confirmando) return;
    setState(() => _confirmando = true);
    try {
      await _abrirCobrarParcialReal(ent);
    } finally {
      if (mounted && _confirmando) {
        setState(() => _confirmando = false);
      }
    }
  }

  Future<void> _abrirCobrarParcialReal(
      EntrenadorPendiente ent) async {
    final tid = int.tryParse(ent.trainerTelegramId);
    // 1.36 H-C2 (136-672): sin id numérico no se sale en
    // silencio: el toque recibe su respuesta.
    if (tid == null) {
      mostrarSnack(context,
          'No se pudo identificar al entrenador de esta tarjeta.',
          significado: SignificadoChip.error);
      return;
    }
    if (await _redirigirArqueoSiBloqueado(tid)) return;
    final foto = await fotoCobroParcial(tid);
    final arq = await pendienteArqueo(tid);
    if (!mounted) return;
    if (foto.total <= 0.01) {
      mostrarSnack(context, '${ent.nombre} no tiene pendiente en CUP por recoger.', significado: SignificadoChip.alerta);
      return;
    }
    // Cruce con la cifra de la liquidación: si no
    // coinciden, el estado no es el limpio que el
    // compositor supone (ajustes C1 en vuelo) y la vía
    // segura es el Arqueo.
    if ((arq.cup - foto.total).abs() > 0.01) {
      // 20×20 T5 · S01-259: también este bloqueo va con
      // elección y recarga al volver, no con empuje seco.
      await _irAlArqueoConEleccion(
        titulo: 'Se liquida en el Arqueo',
        mensaje: 'El pendiente de ${ent.nombre} tiene ajustes en curso: liquídalo desde el Arqueo.',
      );
      return;
    }
    final monto = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HojaCobrarParcial(
          nombre: ent.nombre,
          total: foto.total,
          arrastre: foto.arrastre),
    );
    if (monto == null || !mounted) return;
    // Punto D (Argón): reverificar contra una foto
    // fresca antes de encolar. Si el pendiente cambió
    // mientras la hoja estaba abierta (llegó un sync),
    // no se encola sobre la foto vieja: se avisa y la
    // pantalla se recarga para confirmar de nuevo
    // (el patrón del Arqueo).
    final fresca = await fotoCobroParcial(tid);
    if (!mounted) return;
    var mismas = fresca.filas.length == foto.filas.length;
    if (mismas) {
      for (var i = 0; i < fresca.filas.length; i++) {
        if (fresca.filas[i].uid != foto.filas[i].uid ||
            fresca.filas[i].monto != foto.filas[i].monto) {
          mismas = false;
          break;
        }
      }
    }
    if ((fresca.total - foto.total).abs() > 0.01 || !mismas) {
      mostrarSnack(context, 'El pendiente de ${ent.nombre} cambió mientras decidías (era ${fmtMonto(foto.total)} CUP y ahora es ${fmtMonto(fresca.total)} CUP). Revísalo y confirma de nuevo.', significado: SignificadoChip.alerta);
      _cargar();
      return;
    }
    // DIN-A-03 (1.48, origen DIN-2-03): la comparación de
    // foto de arriba caza cambios en filas/total, pero un
    // ADELANTO o un resto C1 aparecido mientras la hoja
    // estaba abierta no toca ni filas ni total — y
    // crearLiquidacion no revalida ni H11 ni el cruce con
    // el arqueo. Las dos guardas de ANTES de la hoja se
    // repiten AHORA, contra la foto fresca, antes de
    // encolar.
    if (await _redirigirArqueoSiBloqueado(tid)) return;
    if (!mounted) return;
    final arqFresco = await pendienteArqueo(tid);
    if (!mounted) return;
    if ((arqFresco.cup - fresca.total).abs() > 0.01) {
      mostrarSnack(context, 'El pendiente de ${ent.nombre} tiene ajustes en curso: liquídalo desde el Arqueo.', significado: SignificadoChip.alerta);
      Navigator.push(context,
          RutaIron(builder: (_) => const ArqueoScreen()));
      return;
    }
    final comp = componerCobroParcial(
        filasFifo: fresca.filas,
        arrastre: fresca.arrastre,
        monto: monto);
    if (comp == null) {
      // 20×20 T5 · M07-12: el snack dice el MOTIVO del
      // compositor (supera el pendiente / importe no
      // positivo / fila ilegible / arrastre negativo), no
      // un «cantidad inválida» genérico.
      mostrarSnack(context,
          motivoCobroParcialInvalido(
                  filasFifo: fresca.filas,
                  arrastre: fresca.arrastre,
                  monto: monto) ??
              'Cantidad inválida para el pendiente actual.',
          significado: SignificadoChip.error);
      return;
    }
    setState(() => _confirmando = true);
    String liqIdParcial;
    try {
      liqIdParcial = await crearLiquidacion(
        entrenadorTelegramId: tid,
        entrenadorNombre: ent.nombre,
        montoEsperado: comp.montoEsperado,
        montoEntregado: comp.montoEntregado,
        opIds: comp.opIds,
        moneda: 'CUP',
        nota: 'Cobro parcial (Pendiente a recoger)',
      );
    } catch (e) {
      if (mounted) {
        mostrarSnack(context, _msgErrorLiquidacion(e), significado: SignificadoChip.error);
      }
      return;
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
    // Optimista, como _confirmarPorIds: salen los pagos
    // cubiertos y el arrastre pasa a ser el nuevo (la
    // liquidación aún no bajó al espejo; recargar
    // ahora lo desharía visualmente).
    final uids = comp.cubiertas.map((f) => f.uid).toSet();
    setState(() {
      _crudos.removeWhere(
          (p) => uids.contains('${p['tipo']}_${p['id']}'));
      // 1.26.1 (ajuste 1 de Argón): el arrastre nuevo se
      // fija ANTES de reconstruir y la reconstrucción
      // conserva la tarjeta sintética si el entrenador
      // quedó debiendo solo saldo de parciales.
      _arrastresCup[ent.trainerTelegramId] = comp.nuevoArrastre;
      _entrenadores = _reconstruirEntrenadores(_crudos, _arrastresCup,
          nombresPrevios: _nombresActuales);
      _totalUsd = _totalUsdNeto();
      if (_totalAutoritativoCup != null) {
        // DIN2-2-14 (1.49): se descuenta lo COMPUESTO
        // (comp.montoEntregado), no lo tecleado: el
        // compositor puede ajustar centavos y el héroe
        // optimista debe bajar por lo que la op lleva.
        _totalAutoritativoCup = (_totalAutoritativoCup! -
                comp.montoEntregado)
            .clamp(0.0, double.infinity);
        // DIN-A-05 (1.48): el ajuste neto se recalcula
        // también aquí (DIN-2-05). Revisión de mapas en
        // el mismo pase: contribución/exceso describen el
        // libro C1 y los adelantos la gaveta — una
        // liquidación no altera ninguno de los dos (y la
        // guarda H11/DIN-A-03 garantiza adelantos en 0 al
        // llegar aquí), así que los mapas de la carga
        // siguen siendo la foto correcta de esas patas.
        _recalcularAjusteNetoCup();
      }
    });
    unawaited(SyncEngine.instance.push());
    if (!mounted) return;
    // (M2-BC B2) el aviso del cobro parcial (una
    // liquidación) también lleva «Deshacer» mientras la op
    // siga en el teléfono.
    mostrarAvisoLiquidacionConDeshacer(
      ScaffoldMessenger.of(context),
      mensaje: 'Cobro parcial de ${fmtMonto(monto)} CUP de '
          '${ent.nombre} registrado (se aplicará al sincronizar)',
      liqId: liqIdParcial,
      alDeshacer: () async {
        if (mounted) await _cargar();
      },
    );
  }

  /// 1.26.1 (Argón, punto 1 del veredicto): «Cobrar
  /// todo» con saldo de arrastre vivo va por
  /// liquidar_caja (esperado = entregado =
  /// pendienteArqueo, con todos los IDs vivos): la vía
  /// confirmar_entrega solo marca IDs y dejaría el
  /// arrastre sucio en liquidaciones_caja para siempre.
  Future<void> _cobrarTodoConArrastre(
      EntrenadorPendiente ent) async {
    if (!_esDueno || _confirmando) return;
    final tid = int.tryParse(ent.trainerTelegramId);
    if (tid == null) return;
    // 1.26.1 (ajuste 2 de Argón): la misma guarda H11
    // que _abrirCobrarParcial y _confirmarPorIds — con
    // adelanto vivo o resto del libro C1, «Cobrar todo»
    // también se resuelve en el Arqueo, no aquí.
    if (await _redirigirArqueoSiBloqueado(tid)) return;
    var esperado = (await pendienteArqueo(tid)).cup;
    if (!mounted) return;
    if (esperado <= 0.01) {
      mostrarSnack(context, '${ent.nombre} no tiene pendiente confirmado en CUP.', significado: SignificadoChip.alerta);
      return;
    }
    final usdPendiente = ent.totalPorMoneda('USD');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cobrar todo de ${ent.nombre}'),
        content: Text(
            '¿Confirmas que recibiste ${fmtMonto(esperado)} CUP de ${ent.nombre}?\n\n'
            'Incluye el saldo de cobros parciales anteriores y se liquida con las reglas del arqueo.'
            '${usdPendiente > 0.01 ? '\n\nEl pendiente en USD (${fmtMonto(usdPendiente)} USD) no entra aquí: se liquida en el Arqueo principal.' : ''}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          BotonPrimario(
            texto: 'Confirmar',
            onPressed: () => Navigator.pop(ctx, true),
            expandido: false,
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Reverificación (patrón Arqueo): si la cifra
    // cambió desde el diálogo, no se encola sobre la
    // foto vieja.
    final fresco = (await pendienteArqueo(tid)).cup;
    if (!mounted) return;
    if ((fresco - esperado).abs() > 0.01) {
      mostrarSnack(context, 'El pendiente cambió: era ${fmtMonto(esperado)} CUP y ahora es ${fmtMonto(fresco)} CUP. La pantalla se actualizó; confirma de nuevo.', significado: SignificadoChip.alerta);
      _cargar();
      return;
    }
    esperado = fresco;
    setState(() => _confirmando = true);
    String liqIdTotal;
    // DIN2-2-15 (1.49): los ids liquidados quedan fuera del
    // try para que la retirada optimista salga SOLO por
    // ellos (ver el setState de abajo).
    Map<String, List<int>> opIdsTotal = const {};
    try {
      final opIds = await idsPendienteArqueo(tid, moneda: 'CUP');
      opIdsTotal = opIds;
      liqIdTotal = await crearLiquidacion(
        entrenadorTelegramId: tid,
        entrenadorNombre: ent.nombre,
        montoEsperado: esperado,
        montoEntregado: esperado,
        opIds: opIds,
        moneda: 'CUP',
        nota: 'Cobro total con saldo de parciales (Pendiente a recoger)',
      );
    } catch (e) {
      if (mounted) {
        mostrarSnack(context, _msgErrorLiquidacion(e), significado: SignificadoChip.error);
      }
      return;
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
    setState(() {
      // Solo sale lo CUP (lo liquidado); el pendiente
      // USD del entrenador NO se tocó y sigue visible
      // (autoauditoría 1.26.1: la retirada optimista
      // inicial borraba también sus filas USD).
      // DIN2-2-15 (1.49): la retirada es por los IDS que
      // la liquidación lleva, no por «todo lo CUP del
      // entrenador»: una fila CUP nacida tras la carga y
      // NO incluida en opIds (p. ej. un arrastre nuevo que
      // se fue por otra vía) desaparecía de la foto sin
      // estar liquidada. El libro no se tocaba (reaparecía
      // en la siguiente carga), pero la foto mentía.
      const tipoPorClaveOpIds = {
        'pagos': 'mensual',
        'pagos_diarios': 'diario',
        'ventas_suplementos': 'suplemento',
        'servicio_ventas': 'servicio',
      };
      final uidsLiquidados = <String>{
        for (final e in opIdsTotal.entries)
          if (tipoPorClaveOpIds[e.key] != null)
            for (final id in e.value) '${tipoPorClaveOpIds[e.key]}_$id',
      };
      _crudos.removeWhere((p) =>
          '${p['trainer_telegram_id'] ?? p['entrenador_id'] ?? ''}' ==
              ent.trainerTelegramId &&
          (p['moneda'] as String? ?? 'CUP') == 'CUP' &&
          uidsLiquidados.contains(
              '${p['tipo']}_${(p['id'] as num?)?.toInt() ?? -1}'));
      // 1.26.1 (ajuste 1 de Argón): mismo criterio que
      // en el cobro parcial — arrastre a 0 primero y
      // reconstrucción que conserva las tarjetas
      // sintéticas de los DEMÁS entrenadores.
      _arrastresCup[ent.trainerTelegramId] = 0;
      _entrenadores = _reconstruirEntrenadores(_crudos, _arrastresCup,
          nombresPrevios: _nombresActuales);
      _totalUsd = _totalUsdNeto();
      if (_totalAutoritativoCup != null) {
        _totalAutoritativoCup =
            (_totalAutoritativoCup! - esperado).clamp(0.0, double.infinity);
        // DIN-A-05 (1.48): ajuste neto recalculado, como
        // en _confirmarPorIds (DIN-2-05). Mapas: la guarda
        // H11 de esta vía ya exigió adelantos y resto C1
        // en cero, y la liquidación no toca el libro ni la
        // gaveta — contribución/exceso/adelantos de la
        // carga siguen vigentes.
        _recalcularAjusteNetoCup();
      }
    });
    unawaited(SyncEngine.instance.push());
    if (!mounted) return;
    // (M2-BC B2) «Deshacer» también aquí (es una
    // liquidación): mientras la op siga en el teléfono.
    mostrarAvisoLiquidacionConDeshacer(
      ScaffoldMessenger.of(context),
      // 20×20 T3 · S01-266: el aviso del cobro total dice
      // monto y moneda; fuera el «(se aplicará al
      // sincronizar)» de jerga.
      mensaje: 'Recibido de ${ent.nombre}: '
          '${fmtMonto(esperado)} CUP confirmados',
      liqId: liqIdTotal,
      alDeshacer: () async {
        if (mounted) await _cargar();
      },
    );
  }

  /// (M2-BC B6) «Liquidar con arrastre» sin salir de
  /// Pendiente: abre la hoja con la liquidación completa
  /// del entrenador (la misma del Arqueo) y, al éxito,
  /// aplica la actualización optimista de la tarjeta y el
  /// aviso con «Deshacer» (B2).
  /// 1.50 (A5d-19): _liquidarConArrastre leía la guarda
  /// _confirmando pero NUNCA la ponía en todo el método:
  /// la hoja no modal podía reentrar y liquidar dos
  /// veces. La guarda se toma al entrar y se suelta en
  /// finally, como en los demás flujos.
  Future<void> _liquidarConArrastre(EntrenadorPendiente ent) async {
    if (!_esDueno || _confirmando) return;
    setState(() => _confirmando = true);
    try {
      await _liquidarConArrastreReal(ent);
    } finally {
      if (mounted && _confirmando) {
        setState(() => _confirmando = false);
      }
    }
  }

  Future<void> _liquidarConArrastreReal(
      EntrenadorPendiente ent) async {
    final tid = int.tryParse(ent.trainerTelegramId);
    if (tid == null) {
      mostrarSnack(context,
          'No se pudo liquidar a ${ent.nombre}.',
          significado: SignificadoChip.error);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final res = await showModalBottomSheet<ResultadoLiquidacion>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HojaLiquidar(telegramId: tid, nombre: ent.nombre),
    );
    if (res == null || !mounted) return;
    // Optimista (mismo criterio que _cobrarTodoConArrastre):
    // salen los pagos cubiertos por la liquidación y el
    // arrastre CUP pasa a ser esperado − entregado.
    const tipoPorTabla = {
      'pagos': 'mensual',
      'pagos_diarios': 'diario',
      'ventas_suplementos': 'suplemento',
      'servicio_ventas': 'servicio',
    };
    final uids = <String>{
      for (final e in res.opIds.entries)
        if (tipoPorTabla[e.key] != null)
          for (final id in e.value) '${tipoPorTabla[e.key]}_$id',
    };
    setState(() {
      _crudos.removeWhere(
          (p) => uids.contains('${p['tipo']}_${p['id']}'));
      if (res.moneda == 'CUP') {
        _arrastresCup[ent.trainerTelegramId] =
            (res.esperado - res.entregado)
                .clamp(0.0, double.infinity);
        // DIN2-2-05 (1.49): la liquidación CONSUME los
        // adelantos y la contribución C1 del entrenador —
        // su esperado (pendienteArqueo) ya los neteó y sus
        // opIds incluyen los adelantos. Dejar los mapas
        // intactos restaba esas patas DOS veces en el neto
        // de la tarjeta (listado + arrastre − adelantos −
        // cubierto C1): el residual real se pintaba cobrado
        // (ej. verificado: neto optimista 0 con 3.000 aún en
        // la gaveta del entrenador). El comentario DIN-A-05
        // que afirmaba lo contrario era falso para
        // adelantos y contribución.
        _adelantosCup[ent.trainerTelegramId] = 0;
        _contribucionCup[ent.trainerTelegramId] = 0;
        _excesosCup[ent.trainerTelegramId] = 0;
        if (_totalAutoritativoCup != null) {
          _totalAutoritativoCup =
              (_totalAutoritativoCup! - res.entregado)
                  .clamp(0.0, double.infinity);
        }
      } else if (res.moneda == 'USD') {
        // 1.39 (Argón M3B-02): la liquidación USD también
        // deja su arrastre optimista (esperado − entregado)
        // en SU mapa — antes solo se tocaba el CUP y el
        // arrastre USD de la tarjeta quedaba con la foto
        // vieja hasta la siguiente carga.
        _arrastresUsd[ent.trainerTelegramId] =
            (res.esperado - res.entregado)
                .clamp(0.0, double.infinity);
        // DIN2-2-05 (1.49): igual que en CUP, la
        // contribución y el exceso del libro USD quedan
        // consumidos por la liquidación (los adelantos son
        // solo CUP).
        _contribucionUsd[ent.trainerTelegramId] = 0;
        _excesosUsd[ent.trainerTelegramId] = 0;
      }
      _entrenadores = _reconstruirEntrenadores(_crudos, _arrastresCup,
          nombresPrevios: _nombresActuales);
      _totalUsd = _totalUsdNeto();
      // DIN-A-05 (1.48): con liquidación CUP el total
      // autoritativo bajó arriba y el ajuste neto se
      // recalcula contra la lista reconstruida (DIN-2-05);
      // con liquidación USD es un no-op inocuo. Mapas:
      // DIN2-2-05 los deja en cero para el entrenador
      // liquidado (patas consumidas por la liquidación).
      _recalcularAjusteNetoCup();
    });
    mostrarAvisoLiquidacionConDeshacer(
      messenger,
      mensaje: 'Liquidación de ${ent.nombre} registrada '
          '(${fmtMonto(res.entregado)} ${res.moneda})',
      liqId: res.liqId,
      alDeshacer: () async {
        if (mounted) await _cargar();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
              _esDueno ? 'Pendiente a recoger' : 'Pendiente a entregar',
            ),
      body: Column(
        children: [
          // SL-5B G04-1: embebida en Mi Caja, la sync ya la
          // dice la cabecera del marco — el banner solo va
          // suelto (patrón de Bandeja WhatsApp).
          if (!widget.embebida) const SyncBanner(),
          // DIN2-2-19 (1.49): con datos en pantalla y el
          // refresco roto, la foto se declara RANCIA con su
          // hora — cobros y reclamaciones no se deciden
          // sobre un pendiente que ya cambió sin saberlo.
          // 1.50 (A5d-23, ADJ-150-09 acotada): la foto vieja se
          // declara si queda CUALQUIER dato en pantalla — también
          // diarios/servicios/suplementos/USD, no solo la lista
          // del dueño y los mensuales del entrenador.
          // 20×20 T2 · S01-264: «hay dato en pantalla»
          // incluye el TOTAL CUP autoritativo que pinta
          // el héroe — banner y EstadoError compartían la
          // lista de A5d-23 sin él: con solo el total CUP
          // vivo, el banner no declaraba la foto rancia y
          // el error completo sustituía la lista bajo un
          // héroe que seguía afirmando su cifra.
          if (_falloCarga &&
              !_cargando &&
              (_entrenadores.isNotEmpty ||
                  _mens.isNotEmpty ||
                  _diarios.isNotEmpty ||
                  _servicios.isNotEmpty ||
                  _suplementos.isNotEmpty ||
                  _totalUsd > 0 ||
                  (_totalAutoritativoCup ??
                          (_esDueno ? _totalDueno : _totalEntrenador)) >
                      0))
            Padding(
              padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                  AppEspacio.sm, AppEspacio.lg, 0),
              child: Text(
                'No se pudo actualizar el pendiente: estás '
                'viendo la foto de '
                '${_fotoDe == null ? 'la última carga buena' : 'las ${_fotoDe!.hour.toString().padLeft(2, '0')}:${_fotoDe!.minute.toString().padLeft(2, '0')}'}'
                '. Recarga antes de cobrar o reclamar.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.alertaTexto(context),
                    fontWeight: FontWeight.w700),
                textAlign: TextAlign.center,
              ),
            ),
          // SL-5B G04-2: la tarjeta total es héroe solo con
          // pendiente; en cero no se pinta (regla de filas
          // en cero). La cifra es la autoritativa, la misma
          // que pinta _tarjetaTotal.
          if (!_cargando &&
              ((_totalAutoritativoCup ??
                          (_esDueno ? _totalDueno : _totalEntrenador)) >
                      0 ||
                  _totalUsd > 0))
            _tarjetaTotal(),
          Expanded(
            child: CruceEstados(
              // Corrección A1-D4: fundido esqueleto→contenido
              // con el cruce de la casa (antes, ternario seco).
              estado: _cargando ? 'cargando' : 'contenido',
              child: _cargando
                  // (M2-BC C5) esqueleto estructural de la
                  // pantalla (total + tarjetas) en vez del
                  // spinner genérico.
                  ? const SkeletonPendiente()
                  // 136-679: fallo sin datos = error con
                  // reintento, nunca la calma de «nada
                  // pendiente» sobre una lectura rota.
                  // A5d-23: el error completo solo sustituye la
                  // pantalla si NO queda ningún dato que enseñar
                  // (diarios/servicios/suplementos/USD incluidos).
                  : _falloCarga &&
                          _entrenadores.isEmpty &&
                          _mens.isEmpty &&
                          _diarios.isEmpty &&
                          _servicios.isEmpty &&
                          _suplementos.isEmpty &&
                          _totalUsd <= 0 &&
                          // S01-264: tampoco hay error
                          // completo si el héroe CUP sigue
                          // vivo sobre la lista.
                          (_totalAutoritativoCup ??
                                  (_esDueno
                                      ? _totalDueno
                                      : _totalEntrenador)) <=
                              0
                      ? EstadoError(
                          titulo: 'No se pudo cargar el pendiente',
                          onReintentar: _cargar,
                        )
                      : RefrescoIron(
                      onRefresh: _cargar,
                      child: _esDueno
                          ? _listaDueno()
                          : _listaEntrenador(),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.2.1: rediseñada al estilo oscuro/naranja de la app
  /// (antes fondo beige que no combinaba).
  /// Gemini: muestra CUP y USD por separado (no mezclar monedas).
  Widget _tarjetaTotal() {
    // H11 (Argón caja): la tarjeta muestra el valor autoritativo
    // (el mismo que usa la liquidación), no la suma bruta: con
    // adelantos o parciales la suma bruta miente (ej. 1000 vs 600).
    final crudo = _esDueno ? _totalDueno : _totalEntrenador;
    final total = _totalAutoritativoCup ?? crudo;
    final hayPendiente = total > 0 || _totalUsd > 0;
    final subtitulo = _esDueno
        ? (hayPendiente
            ? 'por recoger de los entrenadores'
            : 'al día, nada que recoger')
        : (hayPendiente
            ? 'por entregar al dueño'
            : 'al día, nada pendiente');
    final colorAcento =
        hayPendiente ? AppColores.naranja : AppColores.exito;
    // Gemini: montos por moneda, sin mezclar.
    // 1.29 (Oleada 2, D-19): el pendiente total CUENTA
    // hasta su cifra cuando cambia (MontoAnimado, 300 ms)
    // en vez de saltar de golpe: al cobrar o liquidar se
    // nota al instante si el número se movió y a cuánto.
    // (1.30 D4 · UI130-13): el animado formatea SOLO el
    // CUP; el USD deja de viajar pegado en esta cadena y
    // se pinta en su propia línea bajo el total, como
    // métrica secundaria y sin animar.
    // F2C-05 (1.48): el héroe nunca pinta «0 CUP» como
    // protagonista: con solo USD manda el USD; sin nada,
    // se dice en palabras.
    String formatoTotal(double v) => v > 0
        ? '${fmtMonto(v)} CUP'
        : (_totalUsd > 0
            ? '${fmtMonto(_totalUsd)} USD'
            : 'Sin pendiente');

    return Padding(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  hayPendiente
                      ? Icons.account_balance_wallet_rounded
                      : Icons.check_circle_outline_rounded,
                  color: colorAcento,
                  size: 28,
                ),
                const SizedBox(width: AppEspacio.sm),
                Flexible(
                  child: MontoAnimado(
                    valor: total,
                    formato: formatoTotal,
                    style: AppTexto.display.copyWith(
                      color: colorAcento,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(subtitulo,
                style: AppTexto.secundario.copyWith(
                    color:
                        AppColores.textoSecundario(context))),
            // (1.30 D4 · UI130-13) USD como métrica propia:
            // su línea, sin mezclarse con el total CUP.
            // 1.39 (Argón M3B-09): con el formato de la
            // casa (fmtMonto), no con dos decimales fijos
            // en crudo («80.00» contra el «80» de todas
            // las demás cifras de la app).
            if (_totalUsd > 0 && total > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                    '${fmtMonto(_totalUsd)} USD',
                    style: AppTexto.subtitulo.copyWith(
                        color: AppColores.textoSecundario(context))),
              ),
            // H11 (Argón caja): desglose solo cuando el autoritativo
            // difiere del bruto (adelantos, parciales, arrastres).
            // DIN2-2-16 (1.49): la etiqueta ya NO bautiza TODA
            // la diferencia como adelantos/parciales/arrastres:
            // una fila descartada al leer, una mezcla de fotos
            // o un rollback también la mueven, y la coartada
            // contable genérica tapaba el descuadre real. Se
            // nombran las causas conocidas Y «otros ajustes».
            if (_ajusteNetoCup != null && _ajusteNetoCup!.abs() > 0.01)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                    'Ajuste neto ${_ajusteNetoCup! > 0 ? '-' : '+'}${fmtMonto(_ajusteNetoCup!.abs())} CUP: adelantos, entregas parciales, arrastres u otros ajustes',
                    textAlign: TextAlign.center,
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSecundario(context))),
              ),
          ],
        ),
      ),
    );
  }

  // (1.30 D4 · UI130-13) la fila del desglose vive ahora
  // en componentes.dart como FilaLibro, compartida con
  // Nómina: el libro de pendiente se lee igual en los
  // dos roles y en las dos pantallas de dinero.

  /// (1.30 D4 · UI130-13) Tarjeta de un concepto del
  /// desglose del entrenador: título y sus filas de
  /// libro, con el mismo patrón que el resto de
  /// pantallas de dinero.
  Widget _tarjetaConceptoPendiente({
    required String titulo,
    required List<Widget> filas,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(titulo, style: AppTexto.subtitulo),
            const SizedBox(height: AppEspacio.xs),
            ...filas,
          ],
        ),
      ),
    );
  }

  /// Vista del entrenador: su propio pendiente, agrupado
  /// por concepto en tarjetas con FilaLibro (UI130-13);
  /// los datos y los montos son los de siempre.
  Widget _listaEntrenador() {
    // 1.39 (Argón M3B-03): el vacío también mira el USD
    // y el «Recogido sin aplicar» propio — con solo USD
    // pendiente (o solo recogido), la vista decía «Sin
    // pagos pendientes» y ambas cifras eran invisibles.
    final haySinAplicar = _sinAplicarPropioCup > 0.01 ||
        _sinAplicarPropioUsd > 0.01;
    if (_mens.isEmpty &&
        _diarios.isEmpty &&
        _servicios.isEmpty &&
        _suplementos.isEmpty &&
        _totalUsd <= 0 &&
        !haySinAplicar &&
        // 20×20 T3 · S01-252: con la lectura del recogido
        // fallida, el vacío «Sin pagos pendientes» sería
        // una afirmación sin verificar.
        !_sinAplicarFallo) {
      return ListView(
        padding:
            const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
        children: const [
          EstadoVacio(
            icono: Icons.account_balance_wallet_rounded,
            titulo: 'Sin pagos pendientes de entrega.',
          ),
        ],
      );
    }
    final haySupUsd = _suplementos
        .any((s) => (s['moneda'] as String? ?? 'CUP') == 'USD');
    // 1.49 (A5d-04): la lista del entrenador se construye
    // PEREZOSA (ListView.builder, como la rama del dueño):
    // antes todas las tarjetas y filas nacían en el primer
    // frame. Las secciones y su orden son los mismos.
    final secciones = <Widget>[
        // 20×20 T3 · S01-252: el fallo de la lectura del
        // recogido sin aplicar se anuncia en la propia
        // vista (sus ceros no son verdad).
        if (_sinAplicarFallo)
          const Padding(
            padding: EdgeInsets.only(bottom: AppEspacio.md),
            child: Text(
              'El recogido sin aplicar no se pudo leer en '
              'esta carga: si recogiste algo que aún no se '
              'aplicó, no aparecerá aquí hasta que se '
              'pueda comprobar.',
              style: AppTexto.secundario,
            ),
          ),
        if (_mens.isNotEmpty)
          _tarjetaConceptoPendiente(
            titulo: 'Mensualidades en efectivo',
            filas: [
              for (final p in _mens)
                FilaLibro(
                  icono: Icons.payments_rounded,
                  colorIcono: AppColores.exito,
                  metodo: '${p['metodo'] ?? ''}',
                  concepto: 'Mensualidad — ${p['metodo']}',
                  detalle:
                      '${fmtFecha(p['fecha'] as String?)} · ${p['meses'] ?? 1} mes(es)',
                  monto: '${fmtMonto(p['monto'])} CUP',
                ),
            ],
          ),
        if (_diarios.isNotEmpty)
          _tarjetaConceptoPendiente(
            titulo: 'Pagos diarios',
            filas: [
              for (final d in _diarios)
                FilaLibro(
                  icono: Icons.today_rounded,
                  colorIcono: AppColores.info,
                  concepto: 'Pago diario',
                  detalle:
                      '${fmtFecha(d['fecha'] as String?)} · ${d['turno'] ?? ''} x${d['cantidad'] ?? '?'}',
                  monto: '${fmtMonto(d['total'])} CUP',
                ),
            ],
          ),
        if (_servicios.isNotEmpty)
          _tarjetaConceptoPendiente(
            titulo: 'Servicios (dosis y agua)',
            filas: [
              for (final s in _servicios)
                FilaLibro(
                  icono: Icons.bolt_rounded,
                  colorIcono: AppColores.naranja,
                  concepto: switch ('${s['tipo']}') {
                    'dosis_con_agua' => 'Dosis con agua',
                    'agua_suelta' => 'Agua',
                    _ => 'Dosis',
                  },
                  detalle: '${fmtFecha(s['fecha'] as String?)}'
                      '${'${s['cliente_nombre'] ?? ''}'.isNotEmpty ? ' · ${s['cliente_nombre']}' : ''}',
                  monto:
                      '${fmtMonto(((s['precio_unitario'] as num?)?.toDouble() ?? 0) * ((s['cantidad'] as num?)?.toDouble() ?? 0))} CUP',
                ),
            ],
          ),
        // Ronda 17 M4-H2: suplementos en efectivo en CUP.
        // 1.39 (Argón M3B-03): también los USD — la fila
        // pinta SU moneda (antes hardcodeaba CUP y el
        // filtro de carga ni siquiera los traía).
        if (_suplementos.isNotEmpty)
          _tarjetaConceptoPendiente(
            titulo: 'Suplementos en efectivo',
            filas: [
              for (final s in _suplementos)
                FilaLibro(
                  icono: Icons.shopping_bag_rounded,
                  colorIcono: AppColores.naranja,
                  concepto: 'Suplemento',
                  detalle: '${s['descripcion'] ?? 'Venta suplemento'} · '
                      '${fmtFecha(s['creada_en'] as String?)}',
                  monto:
                      '${fmtMonto(s['monto'])} ${s['moneda'] ?? 'CUP'}',
                ),
            ],
          ),
        // 1.39 (Argón M3B-03): el total USD sin filas que
        // lo detallen (p. ej. mensualidades USD) se nombra
        // en su tarjeta — si ya hay filas USD de
        // suplementos, el total vive en el héroe y no se
        // duplica aquí.
        if (_totalUsd > 0 && !haySupUsd)
          _tarjetaConceptoPendiente(
            titulo: 'Pendiente en USD',
            filas: [
              FilaLibro(
                icono: Icons.attach_money_rounded,
                colorIcono: AppColores.naranja,
                concepto: 'Total pendiente en USD',
                monto: '${fmtMonto(_totalUsd)} USD',
              ),
            ],
          ),
        // 1.39 (Argón M3B-03): su propio «Recogido sin
        // aplicar» — el entrenador también debe ver lo que
        // el dueño ya le recogió y aún no se le aplica.
        if (haySinAplicar)
          _tarjetaConceptoPendiente(
            titulo: 'Recogido sin aplicar',
            filas: [
              if (_sinAplicarPropioCup > 0.01)
                FilaLibro(
                  icono: Icons.handshake_rounded,
                  colorIcono: AppColores.textoNaranja(context),
                  concepto: 'Ya recogido por el dueño',
                  detalle:
                      'Se descuenta solo cuando sincronices tus pagos.',
                  monto: '${fmtMonto(_sinAplicarPropioCup)} CUP',
                ),
              if (_sinAplicarPropioUsd > 0.01)
                FilaLibro(
                  icono: Icons.handshake_rounded,
                  colorIcono: AppColores.textoNaranja(context),
                  concepto: 'Ya recogido por el dueño',
                  detalle:
                      'Se descuenta solo cuando sincronices tus pagos.',
                  monto: '${fmtMonto(_sinAplicarPropioUsd)} USD',
                ),
            ],
          ),
    ];
    return ListView.builder(
      padding:
          const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
      itemCount: secciones.length,
      itemBuilder: (_, i) => secciones[i],
    );
  }
  /// 1.37 (H4): registrar la recogida de ESTE entrenador
  /// desde su tarjeta. El pendiente que prellena el diálogo
  /// es el delta C1 vigente (ya descuenta el libro).
  Future<void> _registrarRecogidaDe(EntrenadorPendiente ent) async {
    if (!_esDueno || _recogidaEnCurso) return;
    final tid = int.tryParse(ent.trainerTelegramId);
    if (tid == null) {
      mostrarSnack(context, 'No se pudo registrar: falta el entrenador', significado: SignificadoChip.error);
      return;
    }
    _recogidaEnCurso = true;
    try {
      final pendiente = await pendienteDeltaC1(tid);
      // 1.38 (recogida USD): el diálogo también abre con
      // el pendiente USD del entrenador, para su selector
      // de moneda.
      final pendienteUsd = await pendienteEntregaUsd(tid);
      // ARGON-USD-APP 2.4: la advertencia anti-duplicado
      // (ARGON-138 P3-A1) también por esta puerta, en las
      // dos monedas — la vía del roster ya la traía y el
      // diálogo la enseña por moneda al cambiar el
      // selector.
      // A5d-01: la lectura compartida del par de mapas.
      final sinAplicarPar = await recogidoSinAplicarDe(tid);
      final sinAplicar = sinAplicarPar.cup;
      final sinAplicarUsd = sinAplicarPar.usd;
      if (!mounted) return;
      final ok = await mostrarRegistrarRecogida(context,
          trainerId: tid,
          nombre: ent.nombre,
          pendiente: pendiente,
          pendienteUsd: pendienteUsd,
          sinAplicar: sinAplicar,
          sinAplicarUsd: sinAplicarUsd);
      if (ok && mounted) await _cargar();
    } finally {
      _recogidaEnCurso = false;
    }
  }

  /// 1.37 (H4-B1): anular una recogida de ESTE entrenador
  /// desde su tarjeta. La fila local deja de descontar en
  /// el acto y la op viaja; si el servidor la rechaza por
  /// ya consumida en un cierre, la fila se restaura desde
  /// el espejo y la cola enseña el motivo.
  Future<void> _anularRecogidaDe(EntrenadorPendiente ent,
      Map<String, dynamic> entrega) async {
    if (!_esDueno || _anulacionEnCurso) return;
    _anulacionEnCurso = true;
    try {
      final ok = await mostrarAnularRecogida(context,
          entrega: entrega, nombre: ent.nombre);
      if (ok && mounted) await _cargar();
    } finally {
      _anulacionEnCurso = false;
    }
  }

  /// 1.37 (H4): registrar una recogida eligiendo entrenador
  /// del roster COMPLETO — también quien aún no subió
  /// ningún pago (el caso central del diseño de Jc: recoge
  /// el dinero en la tarde y se va; los pagos llegan
  /// después y el neto descuenta solo).
  Future<void> _registrarRecogidaGeneral() async {
    if (!_esDueno || _recogidaEnCurso) return;
    _recogidaEnCurso = true;
    try {
      // El flujo (selector de roster + diálogo + op) vive
      // en recogida.dart, compartido con la pestaña Caja
      // y con «Caja de hoy» (campo 2026-11-20).
      final ok = await registrarRecogidaDesdeRoster(context);
      if (ok && mounted) await _cargar();
    } finally {
      _recogidaEnCurso = false;
    }
  }

  /// 1.37 (H4): la puerta de pantalla de la recogida —
  /// visible SIEMPRE para el dueño en esta vista, también
  /// con la lista vacía: el entrenador que aún no sube sus
  /// pagos no tiene tarjeta donde colgar la acción.
  Widget _entradaRecogida() {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.handshake_rounded,
                    color: AppColores.naranja, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text('¿Te entregaron dinero en mano?',
                      style: AppTexto.subtitulo),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Registra la recogida aunque el entrenador aún no '
              'haya subido sus pagos: se descuenta solo cuando '
              'sincronice.',
              style: AppTexto.metadato,
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.handshake_rounded, size: 18),
                label: const Text('Registrar recogida…'),
                onPressed:
                    _confirmando ? null : _registrarRecogidaGeneral,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColores.textoNaranja(context),
                  side: const BorderSide(color: AppColores.naranja),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// v1.3.0 (Pendiente v2): Entrenador > Días.
  Widget _listaDueno() {
    if (_entrenadores.isEmpty) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
        children: [
          const Padding(
            padding: EdgeInsets.only(top: AppEspacio.xxl),
            child: Text(
                'Nada pendiente de recoger.',
                textAlign: TextAlign.center,
                style: AppTexto.secundario),
          ),
          // 1.37 (H4): la recogida se puede registrar aunque
          // no haya NADA pendiente (el entrenador aún no
          // subió sus pagos): la puerta no depende de la
          // lista.
          _entradaRecogida(),
        ],
      );
    }
    // 1.49 (A5d-03): los netos por entrenador y el total
    // general se calculan UNA vez antes del builder (antes
    // netoCupDe y el fold corrían por CADA tarjeta dentro
    // del itemBuilder).
    // (M2-BC C3) porción del total CUP a recoger que le
    // corresponde a este entrenador.
    // 1.39 (G-A-17): la porción se calcula sobre el NETO
    // (listado + arrastre − cubierto C1), como la cifra
    // que la tarjeta pinta — antes salía del bruto y la
    // barra no casaba con el total anunciado.
    double netoCupDe(EntrenadorPendiente e) => netoPendienteEntrenador(
          listado: e.totalPorMoneda('CUP'),
          arrastre: _arrastresCup[e.trainerTelegramId] ?? 0,
          contribucion: _contribucionCup[e.trainerTelegramId] ?? 0,
          exceso: _excesosCup[e.trainerTelegramId] ?? 0,
          // 1.39 (Argón M3B-01): la porción también
          // sale del neto CON adelantos.
          adelantos: _adelantosCup[e.trainerTelegramId] ?? 0,
        );
    final netosCup = [
      for (final e in _entrenadores) netoCupDe(e),
    ];
    final totalGeneral =
        netosCup.fold<double>(0, (s, n) => s + n);
    return ListView.builder(
      padding:
          const EdgeInsets.symmetric(horizontal: AppEspacio.lg, vertical: AppEspacio.xs),
      // 1.37 (H4): +1 = la puerta de recogida al pie.
      itemCount: _entrenadores.length + 1,
      itemBuilder: (ctx, i) {
        if (i == _entrenadores.length) return _entradaRecogida();
        final mio = netosCup[i];
        return _EntrenadorCard(
        entrenador: _entrenadores[i],
        porcion: totalGeneral > 0 ? mio / totalGeneral : 0,
        confirmando: _confirmando,
        // v1.3.4 (C2d): detalle de ventas para el badge de precio.
        detalleVentas: _detalleVentasSup,
        // 1.26.1: arrastre vivo y cobro parcial.
        arrastreCup:
            _arrastresCup[_entrenadores[i].trainerTelegramId] ?? 0,
        // 1.37 (H4): exceso «recogido sin aplicar» y la
        // acción de registrar recogida desde la tarjeta.
        excesoCup:
            _excesosCup[_entrenadores[i].trainerTelegramId] ?? 0,
        // 1.38 (recogida USD): el mismo exceso en USD.
        excesoUsd:
            _excesosUsd[_entrenadores[i].trainerTelegramId] ?? 0,
        // 1.39 (G-A-17): contribución del libro C1 por
        // moneda, para que la tarjeta pinte el NETO.
        contribucionCup:
            _contribucionCup[_entrenadores[i].trainerTelegramId] ?? 0,
        contribucionUsd:
            _contribucionUsd[_entrenadores[i].trainerTelegramId] ?? 0,
        // 1.39 (Argón M3B-01): adelantos de gaveta, para
        // su línea «Menos adelantos de gaveta» y el neto.
        adelantosCup:
            _adelantosCup[_entrenadores[i].trainerTelegramId] ?? 0,
        // 1.39 (Argón M3B-02): arrastre USD real de la
        // tarjeta (antes el neto USD se calculaba con 0).
        arrastreUsd:
            _arrastresUsd[_entrenadores[i].trainerTelegramId] ?? 0,
        // 1.37 (H4-B1): sus recogidas y la anulación.
        entregas:
            _entregasPorTid[_entrenadores[i].trainerTelegramId] ??
                const [],
        // 1.38 (ARGON-137 A1): tarjeta solo-historial.
        soloHistorial: _soloHistorial
            .contains(_entrenadores[i].trainerTelegramId),
        onAnularRecogida: (entrega) =>
            _anularRecogidaDe(_entrenadores[i], entrega),
        onRegistrarRecogida: () =>
            _registrarRecogidaDe(_entrenadores[i]),
        onCobrarParcial: () =>
            _abrirCobrarParcial(_entrenadores[i]),
        onConfirmarDia: (dia) => _confirmarPorIds(
          dia,
          _entrenadores[i].nombre,
          'Se marcarán como entregados los ${dia.pagos.length} '
          'pagos del ${dia.etiquetaFecha.toLowerCase()}.',
          _entrenadores[i].trainerTelegramId,
        ),
        onConfirmarTodo: () async {
          // 1.38 (ARGON-137 A1): tarjeta solo-historial:
          // la recogida ya se aplicó entera; no queda nada
          // por cobrar de este entrenador.
          if (_soloHistorial
              .contains(_entrenadores[i].trainerTelegramId)) {
            mostrarSnack(context, 'La recogida de ${_entrenadores[i].nombre} ya cubre todos sus pagos: no queda nada por cobrar.', significado: SignificadoChip.info);
            return;
          }
          // 1.37 (H4): tarjeta de SOLO recogida: no hay
          // pagos que confirmar — lo recogido se aplica
          // solo cuando el entrenador sincronice. Nada de
          // empujarla al mensaje de USD ni a una
          // confirmación vacía.
          if (_soloExceso
              .contains(_entrenadores[i].trainerTelegramId)) {
            mostrarSnack(context, 'Aún no hay pagos de ${_entrenadores[i].nombre} que cubran lo recogido: se descuenta solo cuando sincronice.', significado: SignificadoChip.info);
            return;
          }
          // 1.26.1 (Argón, Cobrar Parcial punto 1): con
          // saldo de arrastre vivo, «Cobrar todo» NO va
          // por confirmar_entrega (dejaría el arrastre
          // sucio): se liquida completo por liquidar_caja.
          if ((_arrastresCup[_entrenadores[i]
                      .trainerTelegramId] ??
                  0) >
              0.01) {
            _cobrarTodoConArrastre(_entrenadores[i]);
            return;
          }
          // Autoauditoría 1.22 #1 (2026-11-03): «Cobrar todo»
          // NO remezcla monedas. Los días vienen separados por
          // fecha+moneda (Fix #15) y el pseudo-día viejo los
          // volvía a juntar: con el primer pago en CUP, la venta
          // USD viajaba en la op y el servidor la rechazaba
          // ENTERA (el bug de campo de la 1B por otra puerta);
          // con el primero en USD, ni la parte CUP se confirmaba.
          // Aquí solo entra lo CUP; lo demás se avisa y sigue
          // su vía (Arqueo principal), como el día no-CUP.
          final todos = _entrenadores[i].dias
              .expand((d) => d.pagos)
              .toList();
          final cup = [
            for (final p in todos)
              if (p.moneda == 'CUP') p,
          ];
          final hayOtraMoneda = cup.length != todos.length;
          if (cup.isEmpty) {
            // 20×20 T5 · S01-269: con neto solo USD, «Cobrar
            // todo» no abre el Arqueo automáticamente: el
            // dueño elige ir (el await y la recarga al volver
            // ya los traía DIN-A-06).
            await _irAlArqueoConEleccion(
              titulo: 'Se liquida en el Arqueo',
              mensaje: 'El pendiente de ${_entrenadores[i].nombre} es en USD: se liquida en el Arqueo principal, no en la confirmación de entrega.',
            );
            return;
          }
          final pseudo = PendienteDia(
              fecha: ahoraHabana(), pagos: cup);
          _confirmarPorIds(
            pseudo,
            _entrenadores[i].nombre,
            'Se marcarán como entregados todos sus pagos pendientes en CUP.'
            '${hayOtraMoneda ? '\n\nEl pendiente en USD no entra aquí: se liquida en el Arqueo principal.' : ''}',
            _entrenadores[i].trainerTelegramId,
          );
        },
        onWhatsApp: () =>
            _copiarCuadre(_entrenadores[i]),
        onLiquidar: () async {
          final tid =
              int.tryParse(_entrenadores[i].trainerTelegramId);
          if (tid == null) {
            mostrarSnack(context,
                'No se pudo abrir el arqueo de ${_entrenadores[i].nombre}.',
                significado: SignificadoChip.error);
            return;
          }
          await Navigator.push(
            context,
            RutaIron(
              builder: (_) => DetalleArqueoScreen(
                telegramId: tid,
                nombre: _entrenadores[i].nombre,
              ),
            ),
          );
          if (mounted) _cargar();
        },
        // (M2-BC B6) liquidar con arrastre sin salir de
        // Pendiente (hoja con la liquidación completa).
        onLiquidarArrastre: () =>
            _liquidarConArrastre(_entrenadores[i]),
        );
      },
    );
  }

  /// Copia el texto de cuadre al portapapeles (Gemini #5).
  Future<void> _copiarCuadre(
      EntrenadorPendiente entrada) async {
    // DIN2-2-11 (1.49): el cuadre es en campo la
    // instrucción de cobro real y era la ÚNICA salida de
    // dinero-información compuesta sobre la foto de la
    // carga de pantalla: si otra puerta entregó parte
    // tras cargar, el texto volvía a reclamarlo. Se
    // RE-DERIVA la foto de este entrenador al tocar
    // (listado, arrastres, adelantos, libro C1) y el
    // texto lleva la hora de su foto.
    var ent = entrada;
    var arrastre = _arrastresCup[ent.trainerTelegramId] ?? 0;
    var arrastreUsd = _arrastresUsd[ent.trainerTelegramId] ?? 0;
    var adelantos = _adelantosCup[ent.trainerTelegramId] ?? 0;
    var exceso = _excesosCup[ent.trainerTelegramId] ?? 0;
    var excesoUsd = _excesosUsd[ent.trainerTelegramId] ?? 0;
    var contribucion = _contribucionCup[ent.trainerTelegramId] ?? 0;
    var contribucionUsd =
        _contribucionUsd[ent.trainerTelegramId] ?? 0;
    final tidCuadre = int.tryParse(ent.trainerTelegramId);
    if (tidCuadre != null) {
      try {
        final frescos =
            procesarPendientes(await pagosPendientesDetalle());
        for (final f in frescos) {
          if (f.trainerTelegramId == ent.trainerTelegramId) {
            ent = f;
            break;
          }
        }
        arrastre = await arrastreVivoCup(tidCuadre);
        arrastreUsd = await arrastreVivoUsd(tidCuadre);
        adelantos = await adelantosEnPendiente(tidCuadre);
        exceso =
            (await recogidoSinAplicarPorEntrenador())[tidCuadre] ?? 0;
        excesoUsd = (await recogidoSinAplicarPorEntrenador(
                moneda: 'USD'))[tidCuadre] ??
            0;
        contribucion = await contribucionLibroC1(tidCuadre);
        contribucionUsd =
            await contribucionLibroC1(tidCuadre, moneda: 'USD');
      } catch (e) {
        // La relectura falló: se compone con la foto de
        // pantalla, pero el texto lo DECLARA (foto de la
        // carga, con su antigüedad) en vez de callarlo.
        AppLog.error('ui', 'cuadre_relectura_fallo', d: '$e');
      }
    }
    final totalCup = ent.totalPorMoneda('CUP');
    final totalUsd = ent.totalPorMoneda('USD');
    final buf = StringBuffer();
    buf.writeln(
        '${ent.nombre}, pendiente a entregar:');
    for (final dia in ent.dias) {
      // Argón B2: usar moneda real del día.
      final m = dia.pagos.isEmpty
          ? 'CUP'
          : dia.pagos.first.moneda;
      buf.writeln(
          '• ${dia.etiquetaFecha}: '
          '${fmtMonto(dia.totalPorMoneda(m))} $m '
          '(${dia.pagos.length} pagos)');
    }
    if (arrastre > 0.01) {
      buf.writeln(
          '• Saldo de cobros parciales: ${fmtMonto(arrastre)} CUP');
    }
    // 1.39 (Argón H-02): el arrastre USD también es
    // dinero en su mano — se nombra y se suma a su neto,
    // como el CUP.
    if (arrastreUsd > 0.01) {
      buf.writeln(
          '• Saldo de cobros parciales: ${fmtMonto(arrastreUsd)} USD');
    }
    // 1.39 (Argón M3B-01): los adelantos de gaveta se
    // nombran restando y el Total de abajo los descuenta
    // — sin esta línea, el cuadre pedía el bruto (cobra
    // 3.000 con 1.000 de adelanto → pedía 3.000).
    if (adelantos > 0.01) {
      buf.writeln(
          '• Menos adelantos de gaveta: ${fmtMonto(adelantos)} CUP');
    }
    // 1.37 (H4): lo ya recogido y aún sin aplicar se nombra
    // (NO se suma al total: ya está en mano del dueño, no
    // es pendiente del entrenador).
    if (exceso > 0.01) {
      buf.writeln(
          '• Recogido sin aplicar: ${fmtMonto(exceso)} CUP');
    }
    // 1.38 (recogida USD): el exceso USD también se nombra
    // en el cuadre, con su moneda (no se suma a ningún
    // total: ya está en mano del dueño).
    if (excesoUsd > 0.01) {
      buf.writeln(
          '• Recogido sin aplicar: ${fmtMonto(excesoUsd)} USD');
    }
    // 1.38 (ARGON-137 M2): el Total es el NETO a entregar.
    // La parte del listado ya cubierta por lo recogido
    // (contribución del libro menos el exceso que sobra)
    // no se le puede pedir dos veces: antes el texto decía
    // «Recogido sin aplicar: 2 000» y «Total: 3 000» cuando
    // el neto real era 0, contradiciendo a la pantalla.
    final cubierto = cubiertoLibroC1(
        contribucion: contribucion, exceso: exceso);
    if (cubierto > 0.01) {
      buf.writeln(
          '• Ya recogido, aplicado a estos pagos: '
          '${fmtMonto(cubierto)} CUP');
    }
    // 1.39 (G-A-18 + Argón H-02): la pata USD netea
    // EXACTAMENTE como la CUP — la contribución del
    // libro USD menos su exceso es lo ya recogido
    // aplicado a estos pagos, y el Total pide el neto
    // con su arrastre. Antes se concatenaba el BRUTO
    // USD: con 100 USD pendientes y 150 ya recogidos,
    // el mensaje reclamaba «+ 100 USD» cuando el neto
    // era 0 (y con 40 recogidos, 100 en vez de los 60
    // reales).
    final cubiertoUsd = cubiertoLibroC1(
        contribucion: contribucionUsd, exceso: excesoUsd);
    if (cubiertoUsd > 0.01) {
      buf.writeln(
          '• Ya recogido, aplicado a estos pagos: '
          '${fmtMonto(cubiertoUsd)} USD');
    }
    // El Total se escribe una sola vez, con las dos
    // patas netas (la misma fórmula de la casa para
    // CUP y USD: listado + arrastre − cubierto, piso
    // 0). El segmento USD se nombra cuando hay
    // movimiento USD aunque el neto sea 0 — el cuadre
    // debe decir «0 USD», no callar la pata (H-02).
    final netoCup = netoPendienteEntrenador(
        listado: totalCup,
        arrastre: arrastre,
        contribucion: contribucion,
        exceso: exceso,
        // 1.39 (Argón M3B-01): la base del Total resta
        // los adelantos, como la tarjeta y el arqueo.
        adelantos: adelantos);
    buf.write('Total: ${fmtMonto(netoCup)} CUP');
    final netoUsd = netoPendienteEntrenador(
        listado: totalUsd,
        arrastre: arrastreUsd,
        contribucion: contribucionUsd,
        exceso: excesoUsd);
    if (totalUsd > 0 || arrastreUsd > 0.01 || cubiertoUsd > 0.01) {
      buf.write(' + ${fmtMonto(netoUsd)} USD');
    }
    // DIN2-2-11: la foto lleva su hora — quien recibe el
    // cuadre sabe de cuándo es la cifra que reclama.
    buf.writeln();
    buf.write('(Foto de ${fmtFechaHabana(ahoraHabana())} '
        '${ahoraHabana().hour.toString().padLeft(2, '0')}:'
        '${ahoraHabana().minute.toString().padLeft(2, '0')})');
    await Clipboard.setData(
        ClipboardData(text: buf.toString()));
    if (!mounted) return;
    mostrarSnack(context, 'Texto copiado, pégalo en WhatsApp');
  }
}

/// Tarjeta de entrenador con sus días (v1.3.0).
class _EntrenadorCard extends StatelessWidget {
  final EntrenadorPendiente entrenador;
  final bool confirmando;
  final void Function(PendienteDia dia) onConfirmarDia;
  final VoidCallback onConfirmarTodo;
  final VoidCallback onWhatsApp;

  /// 1.26.1: saldo de arrastre vivo CUP del entrenador
  /// (de cobros parciales anteriores) y la acción de
  /// cobrar parcialmente con monto tecleado.
  final double arrastreCup;
  final VoidCallback onCobrarParcial;

  /// 1.37 (H4): exceso «recogido sin aplicar» del libro
  /// C1 (lo recogido que aún no tiene pagos que lo cubran)
  /// y la acción de registrar una recogida desde la
  /// tarjeta.
  final double excesoCup;

  /// 1.38 (recogida USD): el exceso «recogido sin
  /// aplicar» del libro en USD, con su propia línea.
  final double excesoUsd;

  /// 1.39 (G-A-17): contribución completa del libro C1
  /// por moneda — con el exceso, la tarjeta calcula el
  /// cubierto y pinta el NETO, no el bruto.
  final double contribucionCup;
  final double contribucionUsd;

  /// 1.39 (Argón M3B-01): adelantos de gaveta vivos del
  /// entrenador — restan de la base del neto CUP y se
  /// pintan en su línea «Menos adelantos de gaveta»,
  /// como en el Detalle del pendiente.
  final double adelantosCup;

  /// 1.39 (Argón M3B-02): arrastre vivo USD del
  /// entrenador — el neto USD de la tarjeta lo suma
  /// (antes se calculaba con arrastre 0 fijo y la
  /// tarjeta decía menos que el héroe de la pantalla).
  final double arrastreUsd;
  final VoidCallback onRegistrarRecogida;

  /// 1.37 (H4-B1): las recogidas del libro de este
  /// entrenador (historial fusionado) y la acción de
  /// anular una. Lista vacía = la sección «Recogidas» no
  /// se pinta (las filas en cero no aparecen).
  final List<Map<String, dynamic>> entregas;
  final void Function(Map<String, dynamic> entrega)?
      onAnularRecogida;

  /// 1.38 (ARGON-137 A1): la tarjeta existe solo para
  /// sostener el historial de recogidas (la exacta ya se
  /// aplicó y sigue anulable): el subtítulo lo dice, en
  /// vez del «Solo saldo de cobros parciales» que sería
  /// falso aquí.
  final bool soloHistorial;

  /// 1.25 T70: liquidar en el arqueo de ESTE entrenador
  /// sin salir a buscar la pantalla (el paso final del
  /// flujo único «Efectivo por entregar»).
  final VoidCallback onLiquidar;

  /// (M2-BC B6) liquidar con arrastre SIN salir de
  /// Pendiente: la hoja con la liquidación completa.
  final VoidCallback onLiquidarArrastre;

  /// (M2-BC C3) porción del total a recoger que le
  /// corresponde a este entrenador (0..1): la barra de
  /// su tarjeta.
  final double porcion;
  // v1.3.4 (C2d): ventas de suplementos por id (badge precio modificado).
  final Map<int, Map<String, dynamic>> detalleVentas;

  const _EntrenadorCard({
    required this.entrenador,
    required this.confirmando,
    required this.onConfirmarDia,
    required this.onConfirmarTodo,
    required this.onWhatsApp,
    required this.onLiquidar,
    required this.onLiquidarArrastre,
    required this.onCobrarParcial,
    required this.onRegistrarRecogida,
    this.porcion = 0,
    this.arrastreCup = 0,
    this.excesoCup = 0,
    this.excesoUsd = 0,
    this.contribucionCup = 0,
    this.contribucionUsd = 0,
    this.adelantosCup = 0,
    this.arrastreUsd = 0,
    this.detalleVentas = const {},
    this.entregas = const [],
    this.onAnularRecogida,
    this.soloHistorial = false,
  });

  @override
  Widget build(BuildContext context) {
    final nombre = entrenador.nombre;
    // Argón B2: mostrar CUP y USD.
    // 1.26.1: el total de la tarjeta incluye el saldo
    // de cobros parciales (es dinero en su mano y es lo
    // que «Cobrar todo» cobra en CUP por la vía de
    // liquidación cuando hay arrastre).
    // 1.39 (G-A-17): la tarjeta pinta el NETO por moneda
    // (listado + arrastre − cubierto C1), la misma cifra
    // del héroe de la pantalla y del cuadre a WhatsApp.
    // Antes pintaba el BRUTO: una recogida ya aplicada no
    // bajaba la tarjeta y esta contradecía al héroe.
    final totalCup = netoPendienteEntrenador(
        listado: entrenador.totalPorMoneda('CUP'),
        arrastre: arrastreCup,
        contribucion: contribucionCup,
        exceso: excesoCup,
        // 1.39 (Argón M3B-01): la base resta los
        // adelantos de gaveta, como el arqueo.
        adelantos: adelantosCup);
    final totalUsd = netoPendienteEntrenador(
        listado: entrenador.totalPorMoneda('USD'),
        // 1.39 (Argón M3B-02): arrastre USD REAL (era 0
        // fijo: la tarjeta quedaba por debajo del héroe).
        arrastre: arrastreUsd,
        contribucion: contribucionUsd,
        exceso: excesoUsd);
    // 1.39 (Argón M3B-09): sin «0 CUP +» cuando solo hay
    // USD — el USD es el protagonista de la tarjeta.
    final totalTxt = totalUsd > 0
        ? (totalCup > 0.01
            ? '${fmtMonto(totalCup)} CUP + ${fmtMonto(totalUsd)} USD'
            : '${fmtMonto(totalUsd)} USD')
        : '${fmtMonto(totalCup)} CUP';
    // 1.39 (G-A-17): el botón se etiqueta SOLO con lo que
    // su vía cobra: «Cobrar todo» confirma/liquida el CUP
    // neto; el USD nunca entra por esta vía (va al Arqueo
    // principal, y el propio flujo lo avisa). Antes la
    // etiqueta sumaba el USD y prometía un cobro que el
    // botón no hace.
    final cobrarTxt = totalCup > 0.01
        ? 'Cobrar todo (${fmtMonto(totalCup)} CUP)'
        : 'Cobrar todo';
    final n = entrenador.totalPagos;
    // 1.36 H-B2 (136-680): la tarjeta del entrenador es la
    // Tarjeta de la casa (no el Card crudo) y se anuncia
    // con su resumen.
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Semantics(
        button: true,
        label: '$nombre: $totalTxt sin entregar',
        child: Tarjeta(
          padding: EdgeInsets.zero,
          child: ExpansionTile(
        leading: CircleAvatar(
          backgroundColor:
              AppColores.naranja.withValues(alpha: 0.15),
          child: Text(
            nombre.isNotEmpty
                ? nombre[0].toUpperCase()
                : '?',
            style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColores.naranja),
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(nombre,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold)),
            ),
            if (entrenador.tieneRetraso) ...[
              const SizedBox(width: 8),
              const Icon(Icons.warning_amber_rounded,
                  color: AppColores.alerta, size: 18),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ARGON-USD-APP 2.3: el exceso USD también
            // anuncia la recogida anticipada — una tarjeta
            // cuya única entrada es una anticipada USD no
            // puede decir «Solo saldo de cobros parciales».
            Text(n == 0
                ? (soloHistorial
                    ? 'Recogida aplicada · sin pendiente'
                    : (excesoCup > 0.01 || excesoUsd > 0.01) &&
                            arrastreCup > 0.01
                        ? 'Saldo de cobros parciales y recogida anticipada'
                        : (excesoCup > 0.01 || excesoUsd > 0.01)
                            ? 'Recogida anticipada sin pagos que la cubran'
                            : 'Solo saldo de cobros parciales')
                // 1.39 (Argón M3B-03): con pagos pero neto
                // 0 en ambas monedas, no son «pagos sin
                // entregar»: lo recogido ya los cubre.
                : (totalCup <= 0.01 && totalUsd <= 0.01)
                    ? 'Pagos ya cubiertos por lo recogido'
                    : '$n pago${n == 1 ? '' : 's'} sin entregar'),
            // (M2-BC C3) urgencia visible: la antigüedad del
            // día más viejo sin entregar, coloreada por nivel
            // (ámbar 2–3 días, rojo 4+; la regla de
            // PendienteDia.nivelAlerta).
            if (entrenador.diasMasViejo > 0) ...[
              const SizedBox(height: 2),
              Text(
                'Día más viejo: hace ${entrenador.diasMasViejo} '
                'día${entrenador.diasMasViejo == 1 ? '' : 's'}',
                style: AppTexto.metadato.copyWith(
                  color: entrenador.nivelAlertaMax == 2
                      ? AppColores.error
                      : entrenador.nivelAlertaMax == 1
                          ? AppColores.alerta
                          : AppColores.textoSecundario(context),
                  fontWeight: entrenador.nivelAlertaMax > 0
                      ? FontWeight.w600
                      : null,
                ),
              ),
            ],
            // (M2-BC C3) barra de porción: qué parte del
            // total a recoger le corresponde a este
            // entrenador.
            if (porcion > 0) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      // 136-680: la porción crece animada.
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                            begin: 0, end: porcion.clamp(0.0, 1.0)),
                        duration: AppMovimiento.resuelta(
                            context, AppMovimiento.media),
                        builder: (ctx, fraccion, _) =>
                            LinearProgressIndicator(
                          value: fraccion,
                          minHeight: 5,
                          backgroundColor: AppColores.borde(context)
                              .withValues(alpha: 0.3),
                          valueColor:
                              const AlwaysStoppedAnimation<Color>(
                                  AppColores.naranja),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 1.29 (GD-12, caza del test): con porción
                  // 100 % el texto fijo no cabía junto a la
                  // barra en anchos estrechos y la fila
                  // desbordaba; Flexible + elipsis.
                  Flexible(
                    child: Text(
                        '${(porcion * 100).round()}% del total',
                        overflow: TextOverflow.ellipsis,
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.textoSecundario(
                                context))),
                  ),
                ],
              ),
            ],
          ],
        ),
        trailing: Text(
          totalTxt,
          style: AppTexto.subtitulo.copyWith(
              color: AppColores.textoNaranja(context),
              fontWeight: FontWeight.bold),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.xs),
            child: Column(
              children: [
                for (final dia in entrenador.dias)
                  _DiaTile(
                    dia: dia,
                    detalleVentas: detalleVentas,
                    onConfirmar: confirmando
                        ? null
                        : () => onConfirmarDia(dia),
                  ),
                // 1.26.1 (rediseño + Cobrar Parcial): el
                // saldo de parciales se VE en su propia
                // línea — un resto sin pagos concretos
                // nunca queda invisible.
                if (arrastreCup > 0.01) ...[
                  // (1.30 D4 · UI130-13) la línea del saldo
                  // adopta la FilaLibro del libro único.
                  FilaLibro(
                    icono: Icons.autorenew_rounded,
                    colorIcono: AppColores.textoNaranja(context),
                    concepto: 'Saldo de cobros parciales',
                    monto: '${fmtMonto(arrastreCup)} CUP',
                    colorMonto: AppColores.textoNaranja(context),
                  ),
                ],
                // 1.39 (Argón M3B-02): el arrastre USD, en
                // su propia línea y con su moneda (la
                // tarjeta lo sumaba al neto sin nombrarlo).
                if (arrastreUsd > 0.01) ...[
                  FilaLibro(
                    icono: Icons.autorenew_rounded,
                    colorIcono: AppColores.textoNaranja(context),
                    concepto: 'Saldo de cobros parciales',
                    monto: '${fmtMonto(arrastreUsd)} USD',
                    colorMonto: AppColores.textoNaranja(context),
                  ),
                ],
                // 1.39 (Argón M3B-01): los adelantos de
                // gaveta se VEN restando, con la misma
                // línea del Detalle del pendiente — el
                // neto de la tarjeta ya los descuenta.
                if (adelantosCup > 0.01) ...[
                  FilaLibro(
                    icono: Icons.payments_rounded,
                    colorIcono: AppColores.error,
                    concepto: 'Menos adelantos de gaveta',
                    monto: '−${fmtMonto(adelantosCup)} CUP',
                    colorMonto: AppColores.error,
                  ),
                ],
                // 1.37 (H4): lo recogido que aún no tiene
                // pagos que lo cubran se VE con su monto —
                // nunca un pendiente negativo silencioso
                // tras el piso 0.
                if (excesoCup > 0.01) ...[
                  FilaLibro(
                    icono: Icons.handshake_rounded,
                    colorIcono: AppColores.textoNaranja(context),
                    concepto: 'Recogido sin aplicar',
                    monto: '${fmtMonto(excesoCup)} CUP',
                    colorMonto: AppColores.textoNaranja(context),
                  ),
                ],
                // 1.38 (recogida USD): el exceso USD, en su
                // propia línea y con su moneda.
                if (excesoUsd > 0.01) ...[
                  FilaLibro(
                    icono: Icons.handshake_rounded,
                    colorIcono: AppColores.textoNaranja(context),
                    concepto: 'Recogido sin aplicar',
                    monto: '${fmtMonto(excesoUsd)} USD',
                    colorMonto: AppColores.textoNaranja(context),
                  ),
                ],
                // 1.37 (H4-B1): las recogidas de este
                // entrenador, cada una con su anulación
                // (o su marca de ya anulada). Solo la
                // pasa la vista del dueño.
                if (onAnularRecogida != null &&
                    entregas.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Recogidas',
                        style: AppTexto.metadato
                            .copyWith(fontWeight: FontWeight.w600)),
                  ),
                  for (final e in entregas)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${e['fecha_habana'] ?? ''} · '
                            '${fmtMonto((e['monto_entregado'] as num?)?.toDouble() ?? 0)} ${LocalDb.monedaDe(e)}',
                            style: AppTexto.cuerpo,
                          ),
                        ),
                        if (entregaC1Anulada(e))
                          Text('Anulada',
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.textoSecundario(
                                      context)))
                        else
                          // 20×20 T3 · S01-278: «Anular
                          // recogida» lleva señal destructiva
                          // (icono y color de error) — antes
                          // era un TextButton plano junto al
                          // monto protagonista.
                          TextButton.icon(
                            onPressed: confirmando
                                ? null
                                : () => onAnularRecogida!(e),
                            icon: Icon(Icons.undo_rounded,
                                size: 16,
                                color:
                                    AppColores.errorTexto(context)),
                            label: Text('Anular recogida',
                                style: TextStyle(
                                    color: AppColores.errorTexto(
                                        context))),
                          ),
                      ],
                    ),
                ],
                // La acción principal («Cobrar todo»)
                // queda visible; las ocasionales van
                // PLEGADAS tras un solo control que las
                // resume (SL-5B G04-3, regla de Jc: nada
                // de regueros de opciones sueltas).
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.check_circle_outline_rounded,
                        size: 18),
                    label: Text(cobrarTxt),
                    onPressed: confirmando
                        ? null
                        : onConfirmarTodo,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColores.exito,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                _PliegueAcciones(
                  // 20×20 T3 · S01-276: el conteo del
                  // pliegue cuenta las acciones que de
                  // verdad nacen (la parcial y el liquidar
                  // con arrastre son condicionales).
                  titulo: 'Más acciones (${3 + ((totalCup > 0 || arrastreCup > 0.01) ? 1 : 0) + (arrastreCup > 0.01 ? 1 : 0)})',
                  children: [
                    // 1.37 (H4): registrar lo que el
                    // entrenador entrega en mano, sin salir
                    // de su tarjeta (con sobregiro permitido:
                    // la anticipada es el caso central).
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.handshake_rounded,
                            size: 18),
                        label: const Text('Registrar recogida…'),
                        onPressed:
                            confirmando ? null : onRegistrarRecogida,
                        style: OutlinedButton.styleFrom(
                          foregroundColor:
                              AppColores.textoNaranja(context),
                          side: const BorderSide(
                              color: AppColores.naranja),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (totalCup > 0 || arrastreCup > 0.01) ...[
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.payments_rounded,
                              size: 18),
                          label: const Text('Cobrar parcial'),
                          onPressed:
                              confirmando ? null : onCobrarParcial,
                          style: OutlinedButton.styleFrom(
                            foregroundColor:
                                AppColores.textoNaranja(context),
                            side: const BorderSide(
                                color: AppColores.naranja),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    // (M2-BC B6) liquidar con arrastre AQUÍ
                    // mismo: la hoja trae la liquidación
                    // completa (esperado canónico, entregado,
                    // moneda) sin navegar al Arqueo.
                    // 20×20 T3 · S01-276: la opción solo
                    // nace si HAY arrastre que liquidar con
                    // él — con arrastre en cero, el camino
                    // es «Liquidar en arqueo…» y esta fila
                    // prometía un arrastre inexistente.
                    if (arrastreCup > 0.01) ...[
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          icon: const Icon(
                              Icons.point_of_sale_rounded,
                              size: 16),
                          // 20×20 T3 · S01-274: el rótulo
                          // dice DÓNDE se liquida (aquí, sin
                          // salir) frente al de arqueo (que
                          // NAVEGA): antes diferían solo en
                          // la última palabra.
                          label: const Text(
                              'Liquidar aquí con arrastre…'),
                          onPressed:
                              confirmando ? null : onLiquidarArrastre,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    // 1.25 T70: Liquidar es el paso final del
                    // flujo en esta misma pantalla: abre el
                    // arqueo de este entrenador (adelantos,
                    // parciales y USD van por esa vía) y al
                    // volver la lista se recarga aquí.
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(
                            Icons.open_in_new_rounded,
                            size: 16),
                        label: const Text('Liquidar en arqueo…'),
                        // 1.36 H-C2 (136-673): mientras se
                        // confirma, liquidar también se apaga.
                        onPressed: confirmando ? null : onLiquidar,
                      ),
                    ),
                    // 1.26.1 (rediseño): el cuadre, acción de
                    // texto discreta al pie del pliegue.
                    Center(
                      child: TextButton.icon(
                        icon:
                            const Icon(Icons.share_rounded, size: 15),
                        label: const Text('Cuadre a WhatsApp'),
                        // 1.36 H-C2 (136-673): y el cuadre
                        // tampoco corre durante la confirmación.
                        onPressed: confirmando ? null : onWhatsApp,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
          ),
        ),
      ),
    );
  }
}

/// (SL-5B G04-3) Pliegue de acciones ocasionales: un
/// solo control con el resumen («Más acciones (5)») y
/// las acciones solo existen en el árbol al desplegarlo
/// — nada de opciones sueltas ocupando espacio
/// permanente (regla de Jc 2026-11-13).
class _PliegueAcciones extends StatefulWidget {
  final String titulo;
  final List<Widget> children;

  const _PliegueAcciones({required this.titulo, required this.children});

  @override
  State<_PliegueAcciones> createState() => _PliegueAccionesState();
}

class _PliegueAccionesState extends State<_PliegueAcciones> {
  bool _abierto = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _abierto = !_abierto),
          child: ConstrainedBox(
            // F2C-05 (1.48): el control del pliegue garantiza
            // 48 dp de alto y su conteo se calcula de las
            // acciones reales (sin espaciadores), no un
            // número fijo que miente según el estado.
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                      '${widget.titulo.replaceAll(RegExp(r'\s*\(\d+\)$'), '')} '
                      '(${widget.children.where((w) => w is! SizedBox).length})',
                      style: AppTexto.secundario),
                ),
                Icon(
                  _abierto
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 20,
                  color: AppColores.textoSecundario(context),
                ),
              ],
            ),
            ),
          ),
        ),
        if (_abierto) ...widget.children,
      ],
    );
  }
}

/// Tarjeta plana de un día (Gemini #4): sin acordeón doble.
class _DiaTile extends StatefulWidget {
  final PendienteDia dia;
  final VoidCallback? onConfirmar;
  // v1.3.4 (C2d): ventas de suplementos por id (badge precio modificado).
  final Map<int, Map<String, dynamic>> detalleVentas;

  const _DiaTile({
    required this.dia,
    this.onConfirmar,
    this.detalleVentas = const {},
  });

  @override
  State<_DiaTile> createState() => _DiaTileState();
}

class _DiaTileState extends State<_DiaTile> {
  // 1.29 (Oleada 2, GD-12): la tarjeta ya NO esconde
  // pagos tras un «Ver N pagos más...»: pinta SIEMPRE
  // todos los del día (ver el cuerpo de build).

  // 1.25 T118 (F2-13): insignia con tokens semánticos del
  // tema — antes colores Material fijos (red/amber.shade100,
  // textos black87) que en modo oscuro quedaban como un
  // parche claro sobre la tarjeta de tema.
  Color _badgeBg(int nivel) {
    if (nivel == 2) return AppColores.error.withValues(alpha: 0.15);
    if (nivel == 1) return AppColores.alerta.withValues(alpha: 0.18);
    return AppColores.bannerGrisA.withValues(alpha: 0.18);
  }

  Color _badgeFg(BuildContext context, int nivel) {
    if (nivel == 2) return AppColores.errorOscuro;
    if (nivel == 1) return AppColores.alertaOscuro;
    return AppColores.textoSecundario(context);
  }

  /// v1.3.4 (C2d): chip ámbar cuando una venta de suplemento se cobró a
  /// un precio distinto del oficial. Comparación en centavos enteros
  /// (candado a de auditoría). Muestra también la `nota_precio` si existe.
  Widget _chipPrecioModificado(PagoPendiente p) {
    if (p.tipo != 'suplemento') return const SizedBox.shrink();
    final v = widget.detalleVentas[p.id];
    if (v == null) return const SizedBox.shrink();
    // Priorizar centavos enteros (candado a); fallback a doubles.
    final oficialCent = (v['precio_oficial_centavos'] as num?)?.toInt() ??
        (((v['precio_oficial'] as num?)?.toDouble() ?? 0) * 100).round();
    final cobradoCent = (v['precio_venta_centavos'] as num?)?.toInt() ??
        (((v['precio'] as num?)?.toDouble() ?? 0) * 100).round();
    if (oficialCent == 0 || cobradoCent == 0) {
      return const SizedBox.shrink();
    }
    if (cobradoCent == oficialCent) {
      return const SizedBox.shrink();
    }
    final mon = '${v['moneda'] ?? p.moneda}';
    final nota = (v['nota_precio'] as String?)?.trim();
    return Padding(
      padding: const EdgeInsets.only(left: 20, top: 3, right: AppEspacio.xs),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.sm, vertical: 5),
        decoration: BoxDecoration(
          color: AppColores.alerta.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(AppRadio.sm),
          border: Border.all(color: AppColores.alertaOscuro),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              // 1.39 (Argón M3B-09): precios con el
              // formato de la casa (fmtMonto desde los
              // centavos), no con dos decimales en crudo.
              '⚠️ Precio modificado '
              '(Oficial: ${fmtMonto(oficialCent / 100)} $mon → '
              'Cobrado: ${fmtMonto(cobradoCent / 100)} $mon)',
              style: AppTexto.metadato.copyWith(color: AppColores.alertaOscuro, fontWeight: FontWeight.w700),
            ),
            if (nota != null && nota.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  nota,
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dia = widget.dia;
    // Argón #15: usar la moneda real del día, no 'CUP' fijo.
    final monedaDia =
        dia.pagos.isEmpty ? 'CUP' : dia.pagos.first.moneda;
    final total = dia.totalPorMoneda(monedaDia);
    // 1.25 T118 (F2-22): si el día mezcla monedas, la cabecera
    // muestra el subtotal de CADA una («100 CUP · 20 USD»);
    // antes solo se veía la del primer pago y el resto exigía
    // abrir el día fila a fila.
    final monedasDia =
        dia.pagos.map((p) => p.moneda).toSet().toList()..sort();
    final totalTexto = monedasDia.length <= 1
        ? '${fmtMonto(total)} $monedaDia'
        : monedasDia
            .map((m) => '${fmtMonto(dia.totalPorMoneda(m))} $m')
            .join(' · ');
    // 1.29 (Oleada 2, GD-12 — síntoma de campo de Jc,
    // 2026-11-07): se pintan TODOS los pagos del día, sin
    // tope. El mecanismo anterior cortaba a 3 y dejaba el
    // resto tras un enlace «Ver N pagos más...» en letra
    // pequeña al pie de la tarjeta (y la tarjeta del
    // entrenador arranca plegada): en campo, el día de
    // Gabriel enseñaba 3 pagos de 5 y el total no se
    // podía comprobar fila a fila — cobrar a ciegas.
    // P-02 del plan: sin mecanismo de expandir.
    final visibles = dia.pagos;
    // F2-13: sin emoji de semáforo — la insignia ya dice la
    // urgencia con su color y la etiqueta («HACE 4 DÍAS»);
    // dos lenguajes a la vez sobraban.

    return Container(
      margin: const EdgeInsets.only(bottom: AppEspacio.sm),
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        // 1.23 (Delta Argón 6ª): tokens del tema en vez del
        // fondo claro fijo (grey.shade50/300) — en modo oscuro
        // la tarjeta ya no queda como un parche blanco.
        color: AppColores.superficie(context),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.bordeTarjeta(context)),
      ),
      // v1.3.2 → 1.23: el texto se blinda con el TOKEN de texto
      // del tema (antes black87 fijo sobre el fondo claro fijo).
      child: DefaultTextStyle.merge(
        style: TextStyle(color: AppColores.texto(context)),
        child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
                decoration: BoxDecoration(
                  color:
                      _badgeBg(dia.nivelAlerta),
                  borderRadius:
                      BorderRadius.circular(AppRadio.sm),
                ),
                child: Text(
                  dia.etiquetaFecha,
                  style: AppTexto.metadato.copyWith(color: _badgeFg(
                        context, dia.nivelAlerta), fontWeight: FontWeight.w700),
                ),
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  totalTexto,
                  textAlign: TextAlign.end,
                  style: AppTexto.cuerpo.copyWith(color: AppColores.texto(context), fontWeight: FontWeight.bold),
                ),
              ),
              // 1.29 (Oleada 2, D-12): «Cobrar este día»
              // deja de ser un iconito compacto de ~40 px
              // sin texto y pasa a botón con su nombre y
              // objetivo ≥ 48, como mandan las acciones de
              // dinero (con las manos en el mostrador, un
              // icono de 20 px sin etiqueta se falla).
              TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: AppColores.exito,
                ),
                icon: const Icon(Icons.done_all_rounded, size: 20),
                label: const Text('Cobrar'),
                onPressed: widget.onConfirmar,
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final p in visibles)
            Padding(
              padding: const EdgeInsets.symmetric(
                  vertical: 2),
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        p.tipo == 'mensual'
                            ? Icons.calendar_month_rounded
                            : p.tipo == 'servicio'
                                ? Icons.bolt_rounded
                                : Icons.today_rounded,
                        size: 16,
                        color: AppColores.textoSecundario(context),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          // 1.26.1 (rediseño): contraste
                          // pleno — en la captura de Jc
                          // las filas salían atenuadas
                          // como si estuvieran
                          // deshabilitadas.
                          '${p.descripcion} (${p.tipo})',
                          style: AppTexto.cuerpo.copyWith(color: AppColores.texto(context)),
                          overflow:
                              TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${fmtMonto(p.monto)} ${p.moneda}',
                        style: AppTexto.cuerpo.copyWith(color: AppColores.texto(context), fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  // v1.3.4 (C2d): badge si se cobró distinto del oficial.
                  _chipPrecioModificado(p),
                ],
              ),
            ),
        ],
        ),
      ),
    );
  }
}
