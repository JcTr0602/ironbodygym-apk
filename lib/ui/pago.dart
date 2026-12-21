/// Agregar pago: caja rápida de mensualidades.
///
/// Resumen del día arriba (total, cantidad, efectivo vs transferencia),
/// deshacer último pago propio, últimos 10 cobros con hora.
/// La lista de clientes va con vencidos primero y filtro Solo vencidos;
/// el cobro se hace en 2 toques vía el diálogo unificado de pago.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../cliente_banco.dart';
import '../cliente_protegido.dart';
import '../comprobantes.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'buscar.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'dialogo_pago.dart';
import 'permisos_ui.dart';
import 'preview_cobro.dart';
import 'diseno.dart';
import 'ficha.dart';
import '../app_log.dart';

/// Un cobro del día: viene del espejo (ya sincronizado) o de una op
/// local aún en cola. Se ordenan por hora descendente.
class _Cobro {
  final String nombre;
  final double monto;
  final String metodo; // 'efectivo' | 'transferencia'
  final DateTime ts;
  final String? opUuid; // op local (pendiente/error/enviada)
  final String? estadoOp;
  final int? pagoId; // pago en el espejo (servidor)
  final int? telegramUserId; // quién lo registró (espejo)
  final int? clienteId;
  // Contrato P1#4 con preview_cobro: si la op trae
  // 'pagado_hasta_anterior', al deshacerla se restaura el espejo
  // a ese valor. [tienePagadoHastaAnterior] distingue "campo
  // ausente" (otro agente aún no lo escribe) de "anterior null".
  // corr139-dinero nº14 (G5-05): tipo de la op local que originó
  // el cobro ('pago_mensual' | 'inscribir' |
  // 'inscripcion_venta_suplemento'); null en filas del espejo.
  // El «Deshacer último» solo puede deshacer pago_mensual.
  final String? tipoOp;
  final bool tienePagadoHastaAnterior;
  final String? pagadoHastaAnterior;
  // (M2-A A12) comprobante enlazado al cobro local: al
  // deshacerlo hay que descartarlo, o la foto se sube
  // huérfana detrás de un pago que ya no existe.
  final String? comprobanteUuid;

  const _Cobro({
    required this.nombre,
    required this.monto,
    required this.metodo,
    required this.ts,
    this.opUuid,
    this.estadoOp,
    this.pagoId,
    this.telegramUserId,
    this.clienteId,
    this.tipoOp,
    this.tienePagadoHastaAnterior = false,
    this.pagadoHastaAnterior,
    this.comprobanteUuid,
  });

  bool get esLocal => opUuid != null;

  /// Solo se puede deshacer lo que cobré yo: mis ops locales
  /// (la cola es por dispositivo) o mis pagos en el espejo.
  bool esMio(int? miTelegramId) {
    if (esLocal) return true;
    if (miTelegramId == null) return false;
    return telegramUserId == miTelegramId;
  }

  String get hora =>
      '${ts.hour.toString().padLeft(2, '0')}:'
      '${ts.minute.toString().padLeft(2, '0')}';
}

class PagoScreen extends StatefulWidget {
  const PagoScreen({super.key});
  @override
  State<PagoScreen> createState() => _PagoScreenState();
}

class _PagoScreenState extends State<PagoScreen> {
  final _q = TextEditingController();
  List<Map<String, dynamic>> _res = [];
  bool _busco = false;
  bool _soloVencidos = false;
  // 1.24 Bloque 4: anti-doble-toque síncrono del diálogo de
  // cobro (la bandera se pone antes del primer await).
  bool _pagoEnCurso = false;
  List<_Cobro> _cobros = [];
  // DIN2-5-21 (1.49): importes de cobros PROTEGIDOS del
  // día, por método. La protección oculta la IDENTIDAD
  // (la fila no se pinta), pero el dinero es del propio
  // entrenador que lo tiene en la mano: hasta esta pieza
  // el `continue` de protegido se llevaba también la suma
  // y sus totales del día salían cortos contra su gaveta.
  // Las filas siguen ocultas; los totales cuentan todo.
  double _protegidoEfectivoHoy = 0;
  double _protegidoTransferHoy = 0;
  bool _cargandoCobros = true;
  // 1.36 H-B2 (136-607): el fallo de carga de cobros se
  // DECLARA (antes solo bitácora y la sección desaparecía).
  bool _errorCobros = false;
  // PagoIds del espejo con anular_pago ya en cola (ver _cargarDatos).
  Set<int> _anulacionesVivas = {};
  // 1.44 (GES-01): vuelo único del «Deshacer último» — la
  // bandera se pone ANTES del diálogo (dos toques abrían
  // dos diálogos y las dos confirmaciones encolaban dos
  // anulaciones; el servidor ya deduplica por pago, pero
  // la segunda podía caer sobre el «último» NUEVO y
  // deshacer dos cobros distintos).
  bool _deshaciendo = false;

  final _auth = AuthService();

  // Argón 1.21 AR-03: mismo patrón que BuscarScreen (D-09):
  // debounce de 200 ms al teclear y contador de generación
  // para descartar resultados obsoletos que lleguen tarde.
  int _gen = 0;
  Timer? _debounceBusqueda;

  // 1.50 A5a-30: token de generación de la carga de cobros
  // del día — dos cargas solapadas (cobrar/deshacer +
  // refresco) ya no dejan la foto vieja mandando.
  int _genDatos = 0;

  void _buscarConDebounce() {
    _debounceBusqueda?.cancel();
    _debounceBusqueda =
        Timer(const Duration(milliseconds: 200), _buscar);
  }

  @override
  void dispose() {
    // Pasada 2 de Argón (1.20): _q no se liberaba nunca.
    _debounceBusqueda?.cancel();
    _q.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _buscar();
    _cargarDatosSeguro();
  }

  String _hoyStr() => hoyHabanaIso();

  /// (Yunque R2-X1) red de seguridad de la carga de cobros:
  /// la bandera baja SIEMPRE, también si una lectura local
  /// lanza a mitad (spinner eterno: la clase de la ficha
  /// 2026-11-02). Sin esta red, un fallo dejaba el pie de
  /// caja oculto tras `_cargandoCobros` para siempre.
  Future<void> _cargarDatosSeguro() async {
    // 1.50 A5a-30: cada carga nace con su generación; una
    // carga obsoleta no pinta error ni apaga el spinner de
    // la vigente.
    final gen = ++_genDatos;
    try {
      await _cargarDatos(gen);
    } catch (e) {
      // El error NO se traga: queda en bitácora.
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && gen == _genDatos) {
        setState(() => _errorCobros = true);
      }
    } finally {
      if (mounted && gen == _genDatos && _cargandoCobros) {
        setState(() => _cargandoCobros = false);
      }
    }
  }

  /// Cobros del día: espejo + ops locales pago_mensual aún no aplicadas
  /// + ops de inscripción cobradas hoy (X4-02: inscribir e
  /// inscripcion_venta_suplemento, valoradas como en Mi Día).
  /// Incluye las pendientes aunque no haya internet (caja offline).
  Future<void> _cargarDatos(int gen) async {
    final hoyStr = _hoyStr();
    final cobros = <_Cobro>[];
    // DIN2-5-21: los agregados de protegidos nacen por carga.
    var protegidoEfectivo = 0.0;
    var protegidoTransfer = 0.0;
    void contarProtegido(double monto, String metodo) {
      if (metodo == 'transferencia') {
        protegidoTransfer += monto;
      } else {
        protegidoEfectivo += monto;
      }
    }
    // P1#3: el dueño ve todo (soloTelegramId null); el entrenador
    // solo sus cobros. Los protegidos se omiten para no-dueño.
    final esDueno = _auth.isOwner;
    final soloTid = esDueno
        ? null
        : LocalDb.normalizarTelegramId(_auth.telegramId);

    // 1) Espejo: pagos con fecha de hoy (ya pasaron por el servidor).
    // v1.3.4 (ítem 2): columna `fecha` indexada en vez de allMirror.
    final pagosHoy = await LocalDb.instance.pagosDelDia(
      hoyStr,
      soloTelegramId: soloTid,
    );

    // corr139-dinero nº13 (G5-04): el cruce con el espejo se
    // construye ANTES de la sección de cobros del día — un
    // pago_mensual en estado 'enviada' cuyo pago ya bajó al
    // espejo se contaba dos veces en «Cobrado hoy».
    final uuidsEspejo = <String>{
      for (final p in pagosHoy)
        if ('${p['op_uuid'] ?? ''}'.trim().isNotEmpty)
          '${p['op_uuid']}'.trim(),
    };

    // 1.49 (A5a-03): foto ÚNICA de la cola viva para las tres
    // secciones de esta carga (pago_mensual, anulaciones e
    // inscripciones): antes cada sección releía pendingOps +
    // opsByEstado('enviada') por su cuenta — la foto por
    // triplicado al abrir Pago y tras cada cobro.
    final opsVivas = <Map<String, dynamic>>[
      ...await LocalDb.instance.pendingOps(),
      ...await LocalDb.instance.opsByEstado('enviada'),
    ];

    // 2) Cola local: pago_mensual de hoy en pendiente/error/enviada.
    //    Una op aplicada ya está en el espejo (sin duplicados).
    final opsHoy = <Map<String, dynamic>>[];
    final opsPayload = <Map<String, dynamic>>[];
    for (final op in opsVivas) {
      if ('${op['tipo']}' != 'pago_mensual') continue;
      if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
      // 1.38 (ARGON-137 A3): la cola es multiusuario (las
      // ops de otro usuario esperan en el mismo teléfono):
      // el entrenador solo suma LAS SUYAS, como ya hace
      // cobradoHoyPorMetodo. Sin este filtro, un pago de
      // otro autor encolado en este teléfono inflaba el
      // «Cobrado hoy» de quien abriera Pago.
      if (soloTid != null &&
          LocalDb.normalizarTelegramId(op['telegram_id']) !=
              soloTid) {
        continue;
      }
      Map<String, dynamic> payload;
      try {
        payload = jsonDecode(op['payload'] as String);
      } catch (_) {
        continue;
      }
      // 1.50 A5a-30: el día se juzga como en las demás
      // ramas — fecha del payload con fallback a creada_ts
      // por fechaNegocioHabana, no startsWith a secas.
      var fechaOp = '${payload['fecha'] ?? ''}';
      if (fechaOp.length < 10) fechaOp = '${op['creada_ts'] ?? ''}';
      if (fechaOp.length < 10 ||
          fechaNegocioHabana(fechaOp) != hoyStr) {
        continue;
      }
      opsHoy.add(op);
      opsPayload.add(payload);
    }

    // Pasada 2 de Argón (1.20): pagos del espejo con una
    // anulación ya en cola NO se ofrecen otra vez en «Deshacer
    // último» (la fila sigue en el espejo hasta que el pull la
    // retira; sin esto, un segundo toque encolaba otra
    // anular_pago para el mismo pago).
    // 1.23 (auditoría extra #6): además, el pago anulado ya NO
    // entra en _cobros: deja de contar en los totales del día en
    // el acto (antes seguía sumando hasta que la anulación se
    // aplicaba y el pull retiraba la fila).
    // 1.23 (auditoría extra #6): la base del conjunto es el
    // overlay de la cola (toda anulación viva, no solo
    // pendiente/enviada): es el mismo conjunto que excluye al
    // pago de _cobros más abajo.
    // 1.50 A5a-30: si una carga más nueva ya arrancó, esta
    // foto vieja no toca el estado compartido (en especial
    // _anulacionesVivas, que manda sobre «Deshacer»).
    if (gen != _genDatos) return;
    // 20×20 T5 · S05-02: el conjunto se construye en LOCAL
    // y se asigna de una vez tras el chequeo de generación
    // — antes se asignaba el campo tras el await y se
    // mutaba con las ops, de modo que una carga vieja
    // pisaba el conjunto que _ultimoMio («Deshacer») lee
    // aunque su generación ya hubiera perdido.
    final anulacionesNuevas =
        await LocalDb.instance.pagosAnuladosEnCola();
    if (gen != _genDatos) return;
    for (final op in opsVivas) {
      if ('${op['tipo']}' != 'anular_pago') continue;
      try {
        final p = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
        final pid = (p['pago_id'] as num?)?.toInt();
        if (pid != null) anulacionesNuevas.add(pid);
      } catch (_) {}
    }
    _anulacionesVivas = anulacionesNuevas;

    // P1#15: una sola mirrorPorIds para todos los clientes, en vez
    // de un clientePorId por cobro dentro de los bucles.
    final ids = <int>{
      for (final p in pagosHoy)
        if ((p['cliente_id'] as num?) != null)
          (p['cliente_id'] as num).toInt(),
      for (final payload in opsPayload)
        if ((payload['cliente_id'] as num?) != null)
          (payload['cliente_id'] as num).toInt(),
    };
    final porId = <int, Map<String, dynamic>>{};
    for (final c in await LocalDb.instance
        .mirrorPorIds('clientes', ids.toList())) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null) porId[id] = c;
    }
    bool protegido(int cid) =>
        !esDueno && porId[cid] != null && esVistaProtegida(porId[cid]!);

    for (final p in pagosHoy) {
      final cid = (p['cliente_id'] as num?)?.toInt() ?? 0;
      if (protegido(cid)) {
        // DIN2-5-21: fila oculta, importe contado (si no
        // está anulado: la anulación viva lo retira del
        // día entero, como en las filas visibles).
        if (!esPagoAnulado(p, _anulacionesVivas)) {
          contarProtegido((p['monto'] as num?)?.toDouble() ?? 0,
              '${p['metodo'] ?? 'efectivo'}');
        }
        continue;
      }
      // 1.23 (auditoría extra #6): con anulación viva (cola o
      // marca en el JSON) el cobro ya no es del día: ni lista
      // ni totales.
      if (esPagoAnulado(p, _anulacionesVivas)) continue;
      final nombre = '${porId[cid]?['nombre'] ?? '¿?'}';
      DateTime ts;
      try {
        // Auditoría 1.21 D-01: a Habana por la regla canónica,
        // no a la zona del dispositivo (.toLocal()).
        final p0 = DateTime.parse('${p['created_at']}');
        ts = p0.isUtc ? aHabana(p0) : p0;
      } catch (_) {
        ts = ahoraHabana();
      }
      cobros.add(_Cobro(
        nombre: nombre,
        monto: (p['monto'] as num?)?.toDouble() ?? 0,
        metodo: '${p['metodo'] ?? 'efectivo'}',
        ts: ts,
        pagoId: p['id'] as int?,
        telegramUserId: (p['telegram_user_id'] as num?)?.toInt(),
        clienteId: cid,
      ));
    }

    for (var i = 0; i < opsHoy.length; i++) {
      final op = opsHoy[i];
      final payload = opsPayload[i];
      final cid = (payload['cliente_id'] as num?)?.toInt() ?? 0;
      if (protegido(cid)) {
        // DIN2-5-21: fila oculta, importe contado.
        contarProtegido((payload['monto'] as num?)?.toDouble() ?? 0,
            '${payload['metodo'] ?? 'efectivo'}');
        continue;
      }
      final nombre = '${porId[cid]?['nombre'] ?? '¿?'}';
      DateTime ts;
      try {
        final p0 = DateTime.parse('${op['creada_ts']}');
        ts = p0.isUtc ? aHabana(p0) : p0;
      } catch (_) {
        ts = ahoraHabana();
      }
      final anteriorRaw = payload['pagado_hasta_anterior'];
      cobros.add(_Cobro(
        nombre: nombre,
        monto: (payload['monto'] as num?)?.toDouble() ?? 0,
        metodo: '${payload['metodo'] ?? 'efectivo'}',
        ts: ts,
        opUuid: '${op['op_uuid']}',
        estadoOp: '${op['estado']}',
        // DIN2-5-10 (1.49): el AUTOR de la op local viaja a
        // la fila — hasta esta pieza `esMio` daba por «mía»
        // toda op local y la confirmación de deshacer del
        // dueño no nombraba al autor de un cobro ajeno
        // encolado en su teléfono.
        telegramUserId:
            LocalDb.normalizarTelegramId(op['telegram_id']),
        clienteId: cid,
        tipoOp: 'pago_mensual',
        tienePagadoHastaAnterior:
            payload.containsKey('pagado_hasta_anterior'),
        pagadoHastaAnterior: anteriorRaw == null
            ? null
            : '$anteriorRaw',
        comprobanteUuid: payload['comprobante_uuid'] as String?,
      ));
    }

    // 3) X4-02 (Y4): las INSCRIPCIONES cobradas hoy que aún
    //    viven solo en la cola. Mi Día ya las contaba en su
    //    titular vía cobradoHoyPorMetodo (montoCobradoCupOp
    //    valora inscribir e inscripcion_venta_suplemento) y
    //    Pago no: el día no cuadraba entre pantallas hasta
    //    que la op sincronizaba y el pago bajaba al espejo.
    //    Mismo criterio que cobradoHoyPorMetodo: día por la
    //    fecha del payload con fallback a creada_ts
    //    (fechaNegocioHabana), método en `metodo_pago`, y
    //    disciplina espejo+cola B-03: si el op_uuid ya bajó
    //    en un pago del espejo, la cola NO lo suma otra vez.
    //    La Casa no suma: montoCobradoCupOp la valora 0.
    // (uuidsEspejo ya se construyó arriba, antes de la sección
    // de pago_mensual — corr139-dinero nº13.)
    // 1.49 (A5a-03): los filtros síncronos dejan las
    // candidatas y las dos lecturas por op (valoración y
    // cruce con el espejo) corren EN PARALELO sobre ellas,
    // en el mismo orden: antes montoCobradoCupOp se esperaba
    // en serie, op a op. La foto es opsVivas (pendientes +
    // enviadas), la misma de las demás secciones.
    // DIN2-5-09: uuids de ops compuestas cuyo suplemento ya
    // se contó DESDE LA COLA en esta sección — la sección 4
    // (espejo) no lo cuenta otra vez.
    final suplementosContados = <String>{};
    final candidatasInsc = <
        ({
          Map<String, dynamic> op,
          String tipo,
          Map<String, dynamic> payload
        })>[];
    for (final op in opsVivas) {
      final tipo = '${op['tipo']}';
      if (tipo != 'inscribir' &&
          tipo != 'inscripcion_venta_suplemento') {
        continue;
      }
      // 1.38 (ARGON-137 A3): filtro de autor, como en la
      // sección de pago_mensual: la cola multiusuario no
      // puede sumar inscripciones ajenas en mi día.
      if (soloTid != null &&
          LocalDb.normalizarTelegramId(op['telegram_id']) !=
              soloTid) {
        continue;
      }
      Map<String, dynamic> payload;
      try {
        payload = jsonDecode(op['payload'] as String);
      } catch (_) {
        continue;
      }
      var fechaOp = '${payload['fecha'] ?? ''}';
      if (fechaOp.length < 10) fechaOp = '${op['creada_ts'] ?? ''}';
      if (fechaOp.length < 10 ||
          fechaNegocioHabana(fechaOp) != hoyStr) {
        continue;
      }
      candidatasInsc.add((op: op, tipo: tipo, payload: payload));
    }
    final valoradasInsc = await Future.wait([
      for (final c in candidatasInsc)
        () async {
          final monto = await montoCobradoCupOp(c.op);
          // 1.38 (ARGON-137 A3): el descarte por espejo ya no
          // depende de que el pago haya bajado ENTRE los de
          // hoy y con mi firma (uuidsEspejo salía solo de
          // pagosHoy): se consulta el espejo por el op_uuid de
          // esta op, sea cual sea su fecha o su autor.
          final uuidOp = '${c.op['op_uuid']}';
          final enEspejo = uuidsEspejo.contains(uuidOp) ||
              (await LocalDb.instance
                      .mirrorFiltrado('pagos', {'op_uuid': uuidOp}))
                  .isNotEmpty;
          return (monto: monto, enEspejo: enEspejo);
        }(),
    ]);
    for (var i = 0; i < candidatasInsc.length; i++) {
      final op = candidatasInsc[i].op;
      final tipo = candidatasInsc[i].tipo;
      final payload = candidatasInsc[i].payload;
      final monto = valoradasInsc[i].monto;
      if (monto <= 0) continue;
      final nombreInsc = tipo == 'inscribir'
          ? '${payload['nombre'] ?? ''}'.trim()
          : ((payload['cliente'] as Map?)?['nombre'] ?? '')
              .toString()
              .trim();
      DateTime ts;
      try {
        final p0 = DateTime.parse('${op['creada_ts']}');
        ts = p0.isUtc ? aHabana(p0) : p0;
      } catch (_) {
        ts = ahoraHabana();
      }
      final uuidOp = '${op['op_uuid']}';
      final enEspejo = valoradasInsc[i].enEspejo;
      if (tipo == 'inscripcion_venta_suplemento') {
        // 1.38 (ARGON-137 M4): la op compuesta son DOS
        // cobros reales: la mensualidad por el método de
        // la inscripción y el suplemento SIEMPRE en
        // efectivo (D-04). Antes viajaban fundidos bajo
        // «transferencia» y, al bajar el pago al espejo y
        // descartarse la op, el suplemento desaparecía del
        // día (ninguna sección de Pago lee las ventas del
        // espejo). Si el pago ya bajó, solo queda por
        // contar el suplemento.
        final sup = suplementoDeInscripcionVentaOp(payload);
        final mens = monto - sup;
        if (!enEspejo && mens > 0) {
          cobros.add(_Cobro(
            nombre: nombreInsc.isEmpty ? 'Cliente nuevo' : nombreInsc,
            monto: mens,
            metodo: '${payload['metodo_pago'] ?? 'efectivo'}',
            ts: ts,
            opUuid: uuidOp,
            estadoOp: '${op['estado']}',
            tipoOp: tipo,
          ));
        }
        if (sup > 0) {
          suplementosContados.add(uuidOp);
          cobros.add(_Cobro(
            nombre: nombreInsc.isEmpty ? 'Cliente nuevo' : nombreInsc,
            monto: sup,
            metodo: 'efectivo',
            ts: ts,
            opUuid: uuidOp,
            estadoOp: '${op['estado']}',
            tipoOp: tipo,
          ));
        }
        continue;
      }
      if (enEspejo) continue;
      cobros.add(_Cobro(
        nombre: nombreInsc.isEmpty ? 'Cliente nuevo' : nombreInsc,
        monto: monto,
        metodo: '${payload['metodo_pago'] ?? 'efectivo'}',
        ts: ts,
        opUuid: uuidOp,
        estadoOp: '${op['estado']}',
        tipoOp: tipo,
      ));
    }

    // 4) DIN2-5-09 (1.49): el suplemento de la inscripción
    //    cuando la op compuesta ya APLICÓ. La sección 3 solo
    //    lee ops en pendiente/enviada: al aplicarse, la op
    //    sale de ambas listas, el pago baja al espejo
    //    (sección 1) pero la VENTA vive en ventas_suplementos
    //    y ninguna sección la leía — el importe en efectivo
    //    desaparecía del «Cobrado hoy» al sincronizar y el
    //    entrenador entregaba de menos creyendo que cuadraba.
    //    La venta de la op compuesta comparte op_uuid con su
    //    pago (la misma llave de dedupe de la Caja del día):
    //    se cuentan las ventas del espejo de hoy con ese
    //    uuid, en efectivo (D-04), sin las ya contadas desde
    //    la cola ni las anuladas.
    try {
      for (final v in await ventasSuplementosCup()) {
        final uuidV = '${v['op_uuid'] ?? ''}'.trim();
        if (uuidV.isEmpty || !uuidsEspejo.contains(uuidV)) {
          continue;
        }
        if (suplementosContados.contains(uuidV)) continue;
        if (fechaNegocioHabana(v['fecha']) != hoyStr) continue;
        if (soloTid != null &&
            LocalDb.normalizarTelegramId(v['registrado_por']) !=
                soloTid) {
          continue;
        }
        if (esVentaSuplementoAnulada(v)) continue;
        final cidV = (v['cliente_id'] as num?)?.toInt() ?? 0;
        final montoV = totalVentaCup(v);
        if (protegido(cidV)) {
          // DIN2-5-21: fila oculta, importe contado (el
          // suplemento de inscripción es efectivo, D-04).
          if (montoV > 0) contarProtegido(montoV, 'efectivo');
          continue;
        }
        if (montoV <= 0) continue;
        DateTime tsV;
        try {
          final p0 =
              DateTime.parse('${v['created_at'] ?? v['fecha']}');
          tsV = p0.isUtc ? aHabana(p0) : p0;
        } catch (_) {
          tsV = ahoraHabana();
        }
        cobros.add(_Cobro(
          nombre: '${porId[cidV]?['nombre'] ?? 'Cliente nuevo'}',
          monto: montoV,
          metodo: 'efectivo',
          ts: tsV,
          clienteId: cidV,
        ));
      }
    } catch (e) {
      AppLog.error('pago', 'suplemento_espejo_fallo', d: '$e');
    }

    cobros.sort((a, b) => b.ts.compareTo(a.ts));
    // 1.50 A5a-30: la foto obsoleta no se pinta.
    if (mounted && gen == _genDatos) {
      setState(() {
        _cobros = cobros;
        _protegidoEfectivoHoy = protegidoEfectivo;
        _protegidoTransferHoy = protegidoTransfer;
        _totalesHoyCache = null; // A5a-05: la foto cambió.
        _cargandoCobros = false;
        _errorCobros = false;
      });
    }
  }

  // Integración A5a-05 × DIN2-5-21/25: los totales de los
  // cobros VISIBLES se calculan en UNA pasada y se memoizan
  // hasta que la lista cambia (A5a-05), con la transferencia
  // sumada EXPLÍCITA por método (DIN2-5-25, no como resto) y
  // los importes PROTEGIDOS sumados en cada getter
  // (DIN2-5-21: fila oculta, importe contado).
  (double, double, double)? _totalesHoyCache;

  (double, double, double) get _totalesHoy {
    final cache = _totalesHoyCache;
    if (cache != null) return cache;
    var total = 0.0;
    var efectivo = 0.0;
    var transfer = 0.0;
    for (final c in _cobros) {
      total += c.monto;
      if (c.metodo == 'efectivo') efectivo += c.monto;
      if (c.metodo == 'transferencia') transfer += c.monto;
    }
    return _totalesHoyCache = (total, efectivo, transfer);
  }

  // 1.50 B3-02: el resumen del día desglosa por ESTADO de
  // subida — las filas ya decían «por subir/error», pero el
  // total mezclaba lo sincronizado con lo que aún no subió
  // y el entrenador entregaba contra una cifra que el
  // servidor aún no tenía. Solo cobros visibles (los
  // protegidos no enseñan su estado en esta pantalla).
  double get _porSubirHoy {
    var t = 0.0;
    for (final c in _cobros) {
      if (c.esLocal && c.estadoOp != 'error') t += c.monto;
    }
    return t;
  }

  double get _conErrorHoy {
    var t = 0.0;
    for (final c in _cobros) {
      if (c.esLocal && c.estadoOp == 'error') t += c.monto;
    }
    return t;
  }

  double get _totalHoy =>
      _totalesHoy.$1 + _protegidoEfectivoHoy + _protegidoTransferHoy;
  double get _efectivoHoy => _totalesHoy.$2 + _protegidoEfectivoHoy;
  double get _transferHoy => _totalesHoy.$3 + _protegidoTransferHoy;

  /// El último cobro propio del día (el que se puede deshacer).
  _Cobro? get _ultimoMio {
    final miTid = _auth.telegramId;
    for (final c in _cobros) {
      if (!c.esMio(miTid)) continue;
      // corr139-dinero nº14 (G5-05): las inscripciones locales
      // quedan FUERA del «Deshacer último» — deshacer una
      // inscripción borraba la op sin revertir el cliente ni
      // la venta optimistas y dejaba un cliente fantasma.
      // Solo se deshacen pagos mensuales locales y pagos del
      // espejo (tipoOp null, vía anular_pago).
      if (c.esLocal && c.tipoOp != 'pago_mensual') continue;
      // Con anulación ya en cola no se ofrece de nuevo.
      if (c.pagoId != null && _anulacionesVivas.contains(c.pagoId)) {
        continue;
      }
      return c;
    }
    return null;
  }

  Future<void> _buscar() async {
    // Argón 1.21 AR-03: descartar resultados obsoletos.
    final gen = ++_gen;
    var r = await listaClientes(_q.text);
    if (gen != _gen) return;
    // P1#3: listaClientes('') devuelve todos los activos sin filtro
    // de protegido; el no-dueño no debe verlos ni siquiera en la
    // lista (la fuga real con "Solo vencidos": FilaCliente ya
    // oculta el botón Pagar al protegido).
    if (!_auth.isOwner) {
      r = r.where((c) => !esVistaProtegida(c)).toList();
    }
    // Vencidos primero, luego por vencer.
    // 1.49 (A5a-05): _diasRestantes se calcula UNA vez por cliente
    // y se reutiliza en el comparador y en el filtro (antes se
    // invocaba en cada comparación del sort y otra vez al filtrar).
    final diasPorCliente = <Map<String, dynamic>, int>{
      for (final c in r) c: _diasRestantes(c),
    };
    r.sort((a, b) => diasPorCliente[a]!.compareTo(diasPorCliente[b]!));
    if (_soloVencidos) {
      r = r.where((c) => diasPorCliente[c]! < 0).toList();
    }
    if (mounted) {
      setState(() {
        _res = r;
        _busco = true;
      });
    }
  }

  /// Yunque B (YB-CLI-04): delega en el cálculo CANÓNICO
  /// (`diasRestantes` de negocio, aritmética en UTC). La
  /// copia local que vivía aquí restaba medianoches LOCALES:
  /// el domingo del cambio de hora de marzo (día de 23 h) un
  /// cliente vencido AYER daba 0 («vence hoy») y desaparecía
  /// del filtro de vencidos de esta pantalla. Sin fecha
  /// legible, el canónico devuelve null y aquí vale 999
  /// («sin vencimiento»), como hacía el catch de la copia.
  int _diasRestantes(Map<String, dynamic> c) =>
      diasRestantes('${c['pagado_hasta'] ?? ''}') ?? 999;

  Future<void> _pagar(Map<String, dynamic> c) async {
    // 1.24 Bloque 4: anti-doble-toque síncrono — sin esto, dos
    // toques rápidos apilaban dos diálogos de cobro.
    if (_pagoEnCurso) return;
    _pagoEnCurso = true;
    try {
      await _pagarFlujo(c);
    } finally {
      _pagoEnCurso = false;
    }
  }

  Future<void> _pagarFlujo(Map<String, dynamic> c) async {
    // 1.39 (G-G-02): defensa en la propia pantalla de
    // cobro — con sesión del banco, cobrar a un cliente
    // que no sea «Prueba Banco …» no se confirma: aviso
    // y no se abre el diálogo (la op rebotaría en el
    // servidor y ensuciaría la corrida del banco). El
    // cobro nace de la ficha o del selector de Buscar;
    // esta es la red en el acto de confirmar.
    if (_auth.esSesionBanco &&
        !esNombreClienteBanco('${c['nombre'] ?? ''}')) {
      mostrarSnack(
          context,
          'Cuenta de prueba: solo puedes cobrar a '
          'clientes «Prueba Banco …».',
          significado: SignificadoChip.alerta);
      return;
    }
    // 1.24 Bloque 3: permiso operativo al tocar (aviso, sin
    // abrir el diálogo para un cobro que el servidor rebotará).
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canCobrarPagos, 'cobrar pagos')) {
      return;
    }
    // Bloque 1 (Argón AMARILLO): Casa no paga mensualidad, y todo
    // cobro pasa por Preview + Recibo (sin atajos).
    if (await mostrarBloqueoCasa(context, c)) return;
    if (!mounted) return;
    // 1.50 B3-14: el preview de ESTA pantalla también
    // ofrece «Cambiar período o método» (permiteCambiar):
    // corregir aquí ya no obliga a cancelar y repetir el
    // cobro entero — «cambiar» reabre el Paso 1 y el bucle
    // vuelve a la revisión, sin anunciar una cancelación
    // que no ocurrió.
    ResultadoCobro resultadoCobro;
    while (true) {
      final payload = await pagoDialogo(context, c);
      if (payload == null || !mounted) return;
      resultadoCobro = await cobrarConPreviewYRecibo(
        context: context,
        nombreCliente: '${c['nombre'] ?? ''}',
        payload: payload,
        permiteCambiar: true,
      );
      if (resultadoCobro != ResultadoCobro.cambiar) break;
      if (!mounted) return;
    }
    // v1.0.15: vibración de confirmación (caja rápida) — solo si
    // el cobro quedó guardado de verdad (1.24 Bloque 1: al
    // cancelar en el preview ya no se anuncia «Pago guardado»).
    if (resultadoCobro == ResultadoCobro.guardado) {
      HapticFeedback.lightImpact();
    }
    if (!mounted) return;
    switch (resultadoCobro) {
      case ResultadoCobro.deshecho:
        mostrarSnack(context, 'Cobro deshecho',
            significado: SignificadoChip.exito);
      case ResultadoCobro.guardado:
        // SL-4 · G10-5/G10-9: SIN snack — la pantalla
        // «¡Cobro registrado!» ya fue el anuncio final del
        // cobro (un solo anuncio por cobro, el correcto).
        // El snack «Pago de … guardado» lo duplicaba al
        // volver. Los de deshecho/cancelado se quedan: en
        // su flujo son la única señal.
        break;
      case ResultadoCobro.cancelado:
        mostrarSnack(context, 'Cobro cancelado',
            significado: SignificadoChip.neutral);
      // 1.50 B3-14: «cambiar» lo consume el bucle de
      // arriba (reabre el Paso 1); si aun así llegara aquí,
      // es un cancelado sin guardar, como el de arriba.
      case ResultadoCobro.cambiar:
        mostrarSnack(context, 'Cobro cancelado',
            significado: SignificadoChip.neutral);
      // 1.36 H-B2 (136-614): rebote por cobro en curso — el
      // aviso ya lo dio cobrarConPreviewYRecibo.
      case ResultadoCobro.enCurso:
        break;
    }
    SyncEngine.instance.push();
    _cargarDatosSeguro();
    _buscar();
  }

  /// Deshace el último cobro propio del día.
  ///
  /// - Op local pendiente/error: nunca llegó al servidor → se
  ///   cancela de la cola con cancelOp (A2-27·B: la reversión
  ///   del espejo nace atómica en la misma transacción).
  /// - Pago en espejo: se encola 'anular_pago' (op ya soportada por
  ///   el servidor).
  /// - Op 'enviada' (en camino): no se toca, se avisa que espere.
  /// 1.36 H-C2 (136-606): por qué este cobro NO se puede
  /// deshacer desde aquí (null = sí se puede). El botón se
  /// pintaba para todo _ultimoMio y el motivo solo salía
  /// tras tocar y confirmar: ahora se dice antes.
  /// 1.49 (A5a-19): la elegibilidad de deshacer se deriva en
  /// UN sitio — el último cobro propio y su motivo de bloqueo
  /// juntos. Antes _ultimoMio se recorría en el build y en el
  /// flujo, y el motivo se calculaba aparte en el botón: una
  /// sola derivación para que botón y flujo no discrepen.
  ({_Cobro? cobro, String? motivo}) get _elegibilidadDeshacer {
    final u = _ultimoMio;
    return (cobro: u, motivo: u == null ? null : _motivoNoDeshacer(u));
  }

  String? _motivoNoDeshacer(_Cobro u) {
    if (u.esLocal) {
      if (u.estadoOp == 'pendiente' || u.estadoOp == 'error') {
        return null;
      }
      return 'Ese pago se está sincronizando: espera a que '
          'suba para poder deshacerlo.';
    }
    if (u.pagoId == null) {
      return 'Este cobro no se puede deshacer desde aquí.';
    }
    if (!_auth.isOwner) {
      return 'Solo el dueño puede anular un pago ya '
          'sincronizado.';
    }
    return null;
  }

  Future<void> _deshacerUltimo() async {
    // GES-01: check-and-set SÍNCRONO al entrar, antes del
    // diálogo; la liberación va en finally.
    if (_deshaciendo) return;
    _deshaciendo = true;
    if (mounted) setState(() {});
    try {
      await _deshacerUltimoFlujo();
    } finally {
      _deshaciendo = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _deshacerUltimoFlujo() async {
    final u = _elegibilidadDeshacer.cobro;
    if (u == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Deshacer último pago',
        iconoTitulo: Icons.undo_rounded,
        contenido: Text(
            // 1.48 (F2A-16): un solo nombre para la
            // operación — «deshacer» aquí y en el botón; la
            // ANULACIÓN de un pago ya sincronizado es otra
            // operación y conserva su nombre (030).
            // DIN2-5-10 (1.49): si la op local NO es de quien
            // deshace (el dueño viendo la cola de su
            // teléfono), la confirmación lo DICE: deshacer lo
            // ajeno es potestad del dueño, pero no a ciegas.
            // 20×20 T3 · S05-07: el método del cobro
            // también va en la confirmación de deshacer
            // (existía en el dato y no se enseñaba).
            '¿Deshacer el cobro de ${u.nombre} por '
            '${fmtMonto(u.monto)} CUP '
            '(${u.metodo == 'transferencia' ? 'transferencia' : 'efectivo'}, ${u.hora})?'
            '${u.esLocal && u.telegramUserId != null && _auth.telegramId != null && u.telegramUserId != _auth.telegramId ? '\nLo registró otro usuario en este teléfono.' : ''}'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColores.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sí, deshacer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    if (u.esLocal && u.opUuid != null) {
      if (u.estadoOp == 'pendiente' || u.estadoOp == 'error') {
        // Nunca se envió: cancelar la op es seguro.
        // 1.50 (A2-27·B): cancelOp, no deleteOp — la
        // reversión del vencimiento optimista la hace el
        // embudo resolverEfectosOpMuerta DENTRO de la misma
        // transacción que el borrado (atómica); la
        // restauración manual de abajo queda como RESPALDO
        // (idempotente: fija el mismo valor anterior), no
        // como mecanismo. SA-03: comprobar el borrado antes
        // de anunciarlo (si la op ya subió, cancelOp no la
        // toca y no se anuncia deshecho).
        final cancelada =
            await LocalDb.instance.cancelOp(u.opUuid!);
        if (!mounted) return;
        if (!cancelada) {
          mostrarSnack(context, 'Ese pago se está sincronizando, intenta en unos segundos', significado: SignificadoChip.alerta);
          return;
        }
        // (M2-A A12) el comprobante del cobro deshecho se
        // descarta (la vía de la vista previa ya lo hacía;
        // esta no, y la foto se subía huérfana).
        final compUuid = u.comprobanteUuid;
        if (compUuid != null && compUuid.isNotEmpty) {
          try {
            await ComprobantesService.instance
                .descartar(compUuid);
          } catch (_) {}
        }
        // P1#4 (contrato): si la op trae 'pagado_hasta_anterior',
        // restaurar el espejo a ese valor al borrarla. Sin ese
        // campo (otro agente aún no lo escribe en preview_cobro),
        // no se inventa otro mecanismo: solo se borra la op.
        // 1.50 A5a-31: la reversión del espejo va CAPTURADA —
        // la op ya se borró; si una limpieza local lanza, el
        // flujo no puede saltarse el aviso de éxito ni la
        // recarga final (divergencia de dinero sin señal).
        try {
          if (u.tienePagadoHastaAnterior && u.clienteId != null) {
            final anterior = u.pagadoHastaAnterior;
            if (anterior != null && anterior.isNotEmpty) {
              await LocalDb.instance
                  .updateMirrorPagadoHasta(u.clienteId!, anterior);
            } else {
              // Anterior null: updateMirrorPagadoHasta no acepta
              // null, así que se quita la clave del JSON del espejo
              // (pagado_hasta no es columna dedicada, solo JSON).
              await LocalDb.instance.updateMirrorBasico(
                  u.clienteId!, {'pagado_hasta': null});
            }
          }
        // G#18 (Hy4): el sello de procedencia tampoco
        // sobrevive a la op deshecha — la vía de la vista
        // previa ya lo limpiaba (YS-5) y esta no: si el
        // sello quedara apuntando a la op borrada, un cobro
        // ANTERIOR aún en vuelo y rechazado después vería
        // la procedencia de la op deshecha y NO revertiría
        // su vencimiento falso. La limpieza es condicional
        // al uuid: si un cobro posterior ya selló el suyo,
        // no se toca.
          if (u.clienteId != null) {
            await LocalDb.instance
                .limpiarProcedenciaPago(u.clienteId!, u.opUuid!);
          }
        } catch (e) {
          // 1.50 A5a-31: el borrado ya ocurrió; el fallo de la
          // reversión local queda en bitácora y el aviso de
          // abajo (y la recarga) ocurren igual.
          AppLog.error('pago', 'deshacer_reversion_espejo_fallo',
              d: '$e');
        }
        if (!mounted) return;
        mostrarSnack(context, 'Pago deshecho (no había sido enviado)', significado: SignificadoChip.exito);
      } else {
        // 'enviada': ya va en camino al servidor, no se puede borrar.
        if (!mounted) return;
        mostrarSnack(context, 'Ese pago se está sincronizando, intenta en unos segundos', significado: SignificadoChip.alerta);
        return;
      }
    } else if (u.pagoId != null) {
      // Panel 1.9 (Luna, rebajado a MEDIO tras verificar el
      // servidor): anular_pago EXIGE dueño en el servidor
      // (_require_owner), así que ofrecerlo al entrenador solo
      // produce un mensaje engañoso de éxito y una op rechazada.
      // Sin ser dueño, avisar y no encolar.
      if (!_auth.isOwner) {
        if (!mounted) return;
        mostrarSnack(context, 'Solo el dueño puede anular un pago ya sincronizado', significado: SignificadoChip.alerta);
        return;
      }
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'anular_pago',
        payload: {'pago_id': u.pagoId},
      );
      if (!mounted) return;
      mostrarSnack(context, 'Pago anulado (se sincronizará)', significado: SignificadoChip.exito);
      SyncEngine.instance.push();
    } else {
      return;
    }
    _cargarDatosSeguro();
    _buscar();
  }

  Widget _resumenDia() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
      child: Tarjeta(
        child: Column(
          children: [
            // 1.25 T117 (F1-86): cada columna en Expanded (con
            // letra grande y montos de 6 cifras la fila
            // desbordaba) y el desglose con su etiqueta y su
            // moneda: antes eran dos montos tras un icono de
            // 14 px, sin decir cuál era cuál.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        '${fmtMonto(_totalHoy)} CUP',
                        style: AppTexto.metrica.copyWith(
                            color: AppColores.naranja),
                      ),
                      Text('Cobrado hoy',
                          style: AppTexto.etiqueta.copyWith(
                              color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        '${_cobros.length}',
                        style: AppTexto.metrica,
                      ),
                      Text('Pagos hoy',
                          style: AppTexto.etiqueta.copyWith(
                              color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      // 1.50 B3-03: un método en cero NO se
                      // pinta (el resumen nace con cobros, no
                      // por método: enseñar «Transferencia
                      // 0 CUP» junto a cobros reales era una
                      // fila en cero ocupando la tarjeta).
                      if (_efectivoHoy > 0) ...[
                        Row(children: [
                          const Icon(Icons.payments_rounded,
                              size: 14,
                              color: AppColores.exito),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                                '${fmtMonto(_efectivoHoy)} CUP',
                                style: AppTexto.cuerpo),
                          ),
                        ]),
                        Text('Efectivo',
                            style: AppTexto.metadato.copyWith(
                                color: cs.onSurfaceVariant)),
                      ],
                      if (_efectivoHoy > 0 && _transferHoy > 0)
                        const SizedBox(height: 4),
                      if (_transferHoy > 0) ...[
                        Row(children: [
                          const Icon(Icons.smartphone_rounded,
                              size: 14,
                              color: AppColores.info),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                                '${fmtMonto(_transferHoy)} CUP',
                                style: AppTexto.cuerpo),
                          ),
                        ]),
                        Text('Transferencia',
                            style: AppTexto.metadato.copyWith(
                                color: cs.onSurfaceVariant)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            // 20×20 T2 · S05-01: si hay cobros protegidos
            // contados en el total, el resumen lo DICE
            // (sin importe: la fila es oculta a propósito):
            // el desglose por estado solo suma los visibles
            // y sin esta nota el total no reconcilia con lo
            // que la pantalla enseña.
            if (_protegidoEfectivoHoy > 0 ||
                _protegidoTransferHoy > 0) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                'El total incluye cobros que no se detallan en esta lista.',
                style: AppTexto.metadato
                    .copyWith(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
            // 1.50 B3-02: la línea de estado de subida, solo
            // si hay algo que decir (en cero no aparece).
            if (_porSubirHoy > 0 || _conErrorHoy > 0) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                [
                  if (_porSubirHoy > 0)
                    'Por subir: ${fmtMonto(_porSubirHoy)} CUP',
                  if (_conErrorHoy > 0)
                    'Con error al subir: ${fmtMonto(_conErrorHoy)} CUP',
                ].join(' · '),
                style: AppTexto.metadato.copyWith(
                    color: _conErrorHoy > 0
                        ? AppColores.errorTexto(context)
                        : cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _ultimosCobros() {
    // 1.36 H-B2 (136-607): cargando enseña esqueleto y el
    // fallo, EstadoError con reintento (antes la sección
    // simplemente no estaba).
    if (_cargandoCobros) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
        child: SkeletonTarjeta(),
      );
    }
    if (_errorCobros && _cobros.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
        child: EstadoError(
          titulo: 'No se pudieron cargar los cobros de hoy',
          onReintentar: _cargarDatosSeguro,
        ),
      );
    }
    final items = _cobros.take(10).toList();
    // A5a-19: una sola derivación de elegibilidad por build.
    final elegibilidad = _elegibilidadDeshacer;
    final ultimo = elegibilidad.cobro;
    final cs = Theme.of(context).colorScheme;
    // 1.36 H-B2 (136-608): sin cobros, el vacío se ve SIN
    // desplegar la tarjeta.
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
        child: Tarjeta(
          child: EstadoVacio(
            icono: Icons.receipt_long_rounded,
            titulo: 'Aún no hay cobros hoy',
            subtitulo: 'Los cobros que registres hoy salen aquí.',
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.md, AppEspacio.sm, AppEspacio.md, 0),
      child: Tarjeta(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpansionTile(
          leading: Icon(Icons.schedule_rounded,
              color: AppColores.textoSecundario(context)),
          // 1.25 T117 (F1-85): si hay más cobros que los que
          // se muestran, el título lo dice («10 de 14»): antes
          // «Pagos hoy: 14» y «Últimos cobros (10)» parecían
          // contradecirse.
          title: Text(
              _cobros.length > items.length
                  ? 'Últimos cobros (${items.length} de ${_cobros.length})'
                  : 'Últimos cobros (${items.length})',
              style: AppTexto.cuerpo
                  .copyWith(fontWeight: FontWeight.w600)),
          children: items.isEmpty
              ? const [
                  // F1-94: vacío con el componente común, no
                  // un texto suelto.
                  EstadoVacio(
                    icono: Icons.receipt_long_rounded,
                    titulo: 'Aún no hay cobros hoy',
                    subtitulo:
                        'Los cobros que registres hoy salen aquí.',
                  ),
                ]
              : items.map((c) {
                  final mio = c.esMio(_auth.telegramId);
                  final iconoMetodo =
                      c.metodo == 'efectivo'
                          ? Icons.payments_rounded
                          : Icons.smartphone_rounded;
                  final enError = c.esLocal && c.estadoOp == 'error';
                  return ListTile(
                    dense: true,
                    // 136-608: la op en error se ve en alerta
                    // (icono y texto), no como una más.
                    leading: Icon(
                        enError
                            ? Icons.error_outline_rounded
                            : iconoMetodo,
                        size: 20,
                        color: enError
                            ? AppColores.error
                            : c.metodo == 'efectivo'
                                ? AppColores.exito
                                : AppColores.info),
                    title: Text(c.nombre,
                        style: AppTexto.cuerpo.copyWith(
                            fontWeight: mio
                                ? FontWeight.bold
                                : FontWeight.normal)),
                    subtitle: Text(
                        // 1.48 (F2A-16, ALTA): el método se
                        // dice con icono + PALABRA también en
                        // la fila — nunca solo con icono y
                        // color, y en error la palabra sigue
                        // ahí (030).
                        '${c.hora} · ${c.metodo == 'efectivo' ? 'Efectivo' : 'Transferencia'}'
                        '${enError ? ' · error al subir: se reintenta al sincronizar' : ''}'
                        '${c.esLocal && !enError && c.estadoOp != 'enviada' ? ' · por subir' : ''}'
                        '${c.esLocal && c.estadoOp == 'enviada' ? ' · subiendo' : ''}',
                        style: AppTexto.etiqueta.copyWith(
                            color: enError
                                ? AppColores.errorTexto(context)
                                : cs.onSurfaceVariant)),
                    // 1.36 (136-296/314): importe tabular.
                    trailing: Text('${fmtMonto(c.monto)} CUP',
                        style: AppTexto.cifraFila.copyWith(
                            color: AppColores.naranja)),
                  );
                }).toList(),
        ),
            // 1.48 (F2A-16): «Deshacer último» vive JUNTO
            // a su fila, en la tarjeta de Últimos cobros —
            // no como botón a todo ancho en el resumen del
            // día (030).
            if (ultimo != null) ...[
              const SizedBox(height: AppEspacio.sm),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppEspacio.md, 0, AppEspacio.md, AppEspacio.md),
                child:
              // 1.36 H-C2 (136-606): si no se puede deshacer,
              // el botón nace apagado y el motivo se lee
              // debajo, sin tener que tocar para descubrirlo.
              Builder(builder: (_) {
                final motivo = elegibilidad.motivo;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.undo_rounded, size: 18),
                      label: Text(_deshaciendo
                          ? 'Deshaciendo…'
                          : 'Deshacer último (${fmtMonto(ultimo.monto)} CUP)'),
                      onPressed: motivo == null && !_deshaciendo
                          ? _deshacerUltimo
                          : null,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColores.error,
                      ),
                    ),
                    if (motivo != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(motivo,
                            style: AppTexto.metadato.copyWith(
                                color: AppColores.alertaTexto(context))),
                      ),
                  ],
                );
              }),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Agregar pago'),
      body: Column(
        children: [
          // UI136-02: sin SyncBanner propio — el estado de sync
          // se dice una sola vez, en el marco (Regla 6).
          // DES-FL-04 (aprobada por Jc 2026-11-21): con el día
          // aún sin cobros, el resumen en cero NO se pinta —
          // «Aún no hay cobros hoy» de la sección de últimos
          // cobros ya lo dice, una sola vez (Regla 4: los
          // reportes en cero no aparecen) —; el resumen nace
          // con el primer cobro.
          Padding(
            padding: const EdgeInsets.all(AppEspacio.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: CampoTexto(
                    controller: _q,
                    hint: 'Nombre, carnet o teléfono',
                    icono: Icons.search_rounded,
                    onChanged: (_) => _buscarConDebounce(),
                  ),
                ),
                // 1.25 T117 (F1-97): fuera el botón «Buscar» —
                // el campo ya busca solo al teclear (debounce)
                // y el botón duplicaba la acción compitiendo
                // con los «Pagar» de las filas. En su lugar, un
                // ✕ para limpiar cuando hay texto.
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _q,
                  builder: (context, valor, _) => valor.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          tooltip: 'Limpiar búsqueda',
                          onPressed: () {
                            _q.clear();
                            _buscar();
                          },
                        ),
                ),
                const SizedBox(width: AppEspacio.sm),
                // UI136-03: «Solo vencidos» comparte la fila
                // del buscador — antes ocupaba una fila
                // dedicada sobre el listado (Regla 1).
                ChoiceChip(
                  label: const Text('Solo vencidos'),
                  selected: _soloVencidos,
                  onSelected: (v) {
                    setState(() => _soloVencidos = v);
                    _buscar();
                  },
                ),
              ],
            ),
          ),
          // 1.48 (F2A-16, ALTA): la tarea de cobrar (buscador
          // + lista) ABRE la pantalla; los reportes del día
          // van DEBAJO de la tarea, no sepultándola (030-01).
          if (_cobros.isNotEmpty) _resumenDia(),
          Expanded(
            child: _res.isEmpty
                ? EstadoVacio(
                    icono: Icons.search_off_rounded,
                    // 1.36 H-B2 (136-609): el vacío nombra el
                    // filtro activo y ofrece desactivarlo.
                    // 1.50 B3-04: «con ese nombre» solo si
                    // HAY nombre — _busco se pone en _buscar()
                    // aunque el texto esté vacío, y con «Solo
                    // vencidos» sin texto el título afirmaba
                    // una búsqueda que nadie hizo.
                    titulo: _soloVencidos && _busco
                        ? (_q.text.trim().isNotEmpty
                            ? 'Nadie vencido con ese nombre'
                            : 'Nadie vencido')
                        : _busco
                            ? 'Sin resultados'
                            : 'Busca un cliente',
                    subtitulo: _busco
                        ? 'Prueba con otro nombre, carnet o teléfono'
                        : null,
                    textoAccion:
                        _soloVencidos && _busco ? 'Quitar filtro' : null,
                    onAccion: _soloVencidos && _busco
                        ? () {
                            setState(() => _soloVencidos = false);
                            _buscar();
                          }
                        : null,
                  )
                : ListView.builder(
                    itemCount: _res.length,
                    itemBuilder: (ctx, i) {
                      final c = _res[i];
                      return FilaCliente(
                        cliente: c,
                        onTap: () => Navigator.of(context).push(
                            RutaIron(
                                builder: (_) => FichaScreen(
                                    clienteId:
                                        (c['id'] as int?) ??
                                            0))),
                        // 1.50 B3-05: a una Cuenta a la Casa
                        // no se le ofrece «Pagar» (el bloqueo
                        // recién salía dentro del flujo, tras
                        // tocar): la fila lo dice con su chip
                        // y no hay botón que tocar.
                        trailing: esCuentaCasa(c)
                            ? const ChipEstado.semantico(
                                texto: 'Casa · no paga',
                                significado: SignificadoChip.neutral,
                                icono: Icons.home_rounded,
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  BotonPrimario(
                                    texto: 'Pagar',
                                    icono: Icons.payments_rounded,
                                    onPressed: () => _pagar(c),
                                    expandido: false,
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          // 1.50 B3-01 (residuo de F2A-16): «Últimos cobros»
          // va DESPUÉS de la lista de clientes, no antes —
          // encima de ella, su ExpansionTile desplegado
          // aplastaba la tarea de cobrar, que es lo que
          // abre la pantalla. Abajo, al expandirse encoge
          // la lista pero nunca la sepulta.
          _ultimosCobros(),
        ],
      ),
    );
  }
}
