/// G2 (v1.7.0): bandeja «Reportes A++» — reportes de pago del
/// App Plus de los invitados, pendientes de decisión.
///
/// Visible para entrenadores (ven los reportes), pero Confirmar y
/// Rechazar son SOLO del dueño (decisión cerrada de Jc; gate
/// fail-closed con [puedeDecidirReportesPlus]). La decisión se
/// encola como op (confirmar y rechazar son ops distintas:
/// `plus_confirmar_reporte` / `plus_rechazar_reporte`) y la
/// aplica el servidor al sincronizar: esta pantalla nunca finge
/// que el Plus ya quedó activo, solo que la decisión va en
/// camino. Si el reporte ya se resolvió en otro dispositivo, el
/// servidor responde REPORTE_YA_RESUELTO y la op se ve como
/// aviso en «Incidencias de sync», sin cuelgues.
///
/// La lista viene de la RPC `plus_reportes_listar` (contrato en
/// lib/plus_reportes.dart): sin conexión muestra error con
/// reintento, nunca una bandeja «vacía» falsa.
library;

import '../app_log.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../carga_honesta.dart';
import '../invitados.dart' show InvitadosService;
import '../localdb.dart';
import '../negocio.dart';
import '../plus_reportes.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'widgets.dart';

/// 1.43 (YUNQUE 1.42 · B-09): el mapa invitadoId → clienteId
/// de los invitados YA convertidos, PAGINANDO
/// `invitados_listar` hasta agotar (páginas de 500, dedup
/// por id y guarda de progreso, el mismo patrón que
/// pendientes()). Antes se leía UNA sola página de 500:
/// un convertido más allá no se marcaba «Ya es cliente»,
/// el botón volvía a ser el «Confirmar» primario y la
/// confirmación rebotaba en el servidor como
/// INVITADO_YA_CLIENTE. Función de nivel superior (con el
/// servicio inyectado) para poder fijarla en tests.
Future<Map<String, int?>> convertidosDesdeServidorPaginado(
    InvitadosService svc) async {
  const limite = 500;
  final convertidos = <String, int?>{};
  final vistos = <String>{};
  var desde = 0;
  while (true) {
    // A10-04·l (OPT): el filtro va al SERVIDOR
    // (`filtro: 'convertidos'`, el mismo que ya usa
    // tarjeta_invitados_plus): antes se paginaban TODOS
    // los invitados (hasta 50×500 filas) para quedarse
    // solo con los convertidos en el teléfono. La guarda
    // `i.convertido` de abajo se conserva por si una fila
    // viniera marcada de otra forma.
    final pagina = await svc.listar(
        filtro: 'convertidos', limite: limite, desde: desde);
    var nuevos = 0;
    for (final i in pagina) {
      if (!vistos.add(i.id)) continue;
      nuevos++;
      if (i.convertido) convertidos[i.id] = i.clienteId;
    }
    if (pagina.length < limite) break;
    if (nuevos == 0) break;
    if (desde ~/ limite >= 50) break;
    desde += limite;
  }
  return convertidos;
}

/// 1.50 A7f-09: tope global generoso de las lecturas
/// paginadas de esta pantalla (60 s por fuente, vía el
/// timeout opcional de CargadorFuente): una lectura local
/// colgada ya no deja la fuente «cargando» para siempre.
const kTimeoutLecturaReportesPlus = Duration(seconds: 60);

class ReportesPlusScreen extends StatefulWidget {
  /// Inyectables en tests: servicio de listado y si el usuario es
  /// el dueño. Null = se resuelven de la sesión real.
  final PlusReportesService? servicio;
  final bool? esDueno;

  /// 1.42 INV-BANDEJA (D4): el reporte que debe abrir
  /// RESALTADO al llegar desde la ficha del invitado (salto
  /// con foco). Null = apertura normal de la bandeja.
  final String? reporteDestacadoId;

  /// 1.42 INV-BANDEJA (HD5/X2): mapa invitadoId → clienteId
  /// de los invitados YA convertidos, para marcar sus
  /// reportes en la bandeja. Inyectable en tests; null = se
  /// deriva de `invitados_listar` (tolerante: si falla, la
  /// bandeja sigue sin marcas, nunca se bloquea por esto).
  final Future<Map<String, int?>> Function()? cargarConvertidos;

  /// 1.42 INV-BANDEJA (HD4): la base por mes VIGENTE del
  /// precio App Plus, para comparar contra el monto
  /// reportado cuando la cotización venció. Inyectable en
  /// tests; null = se lee del ajuste local `precio_app_plus`.
  final Future<double?> Function()? cargarPrecioBasePlus;

  const ReportesPlusScreen({
    super.key,
    this.servicio,
    this.esDueno,
    this.reporteDestacadoId,
    this.cargarConvertidos,
    this.cargarPrecioBasePlus,
  });

  @override
  State<ReportesPlusScreen> createState() => _ReportesPlusScreenState();
}

class _ReportesPlusScreenState extends State<ReportesPlusScreen> {
  late final PlusReportesService _svc =
      widget.servicio ?? PlusReportesService();
  List<ReportePlus> _reportes = [];

  /// PLUS-IMPL-5 (G2): vencidos de los últimos 7 días
  /// para la sección plegada de conciliación (solo
  /// lectura). Vacía = la sección no se pinta.
  List<ReportePlus> _vencidos = [];
  bool _verVencidos = false;
  Set<String> _conOpPendiente = {};

  /// P-GES-50 (1.48): cada APOYO de la bandeja con su
  /// propio estado del contrato de carga honesta
  /// (P-GES-08): cargando/datos/error por fuente y
  /// reintento propio. Un apoyo en error conserva su
  /// último dato bueno y NO tumba la bandeja; antes las
  /// cuatro lecturas tolerantes tragaban el fallo en
  /// silencio (`catch (_) {}`) y su pieza «simplemente no
  /// se pintaba», indistinguible de «no hay».
  final _fConvertidos = CargadorFuente<Map<String, int?>>();
  final _fPrecioBase = CargadorFuente<double?>();
  final _fDecididos = CargadorFuente<List<ReportePlus>>();
  final _fVencidos = CargadorFuente<List<ReportePlus>>();

  /// P-GES-50: el mapa de ops de decisión por reporte
  /// (estado/decisión/monto/error), de la misma lectura
  /// de la cola que alimenta [_conOpPendiente].
  Map<String, EstadoOpReportePlus> _opsPorReporte = {};

  /// Decisiones encolándose AHORA (bloqueo sincrónico local, como
  /// en ReservasScreen): un segundo toque no puede encolar una
  /// decisión contradictoria sobre el mismo reporte.
  final Set<String> _enCurso = {};

  /// F2D-17 (076-03): reportes en fase de DECISIÓN (refresco
  /// previo + diálogo abierto): la tarjeta se bloquea con
  /// progreso visible durante todo el proceso — antes los
  /// toques no tenían feedback y la tarjeta podía pintar un
  /// estado «encolada» antes de encolar nada.
  final Set<String> _decidiendo = {};

  /// F2D-17 (076-19): reintentos de envío en curso por
  /// reporte — el botón se deshabilita y el fallo se dice.
  final Set<String> _reintentando = {};
  bool _cargando = true;
  String? _error;

  /// 1.42 INV-BANDEJA (HD5/X2): invitadoId → clienteId de
  /// los invitados ya convertidos (vacío si la lectura
  /// tolerante falló: sin marca, la bandeja sigue).
  Map<String, int?> _convertidos = const {};

  /// 1.42 INV-BANDEJA (HD4): base por mes vigente del Plus
  /// (ajuste local); null = no se pudo leer y la comparación
  /// de precio cambiado no se ofrece.
  double? _precioBasePlus;

  /// 1.42 INV-BANDEJA (ND8): decididos de HOY según el
  /// servidor (confirmados + rechazados del día).
  List<ReportePlus> _decididosHoyServidor = const [];

  /// 1.42 INV-BANDEJA (D8 + ND8): decisiones tomadas EN
  /// ESTA pantalla que aún no bajan del servidor — alimentan
  /// el «Bandeja limpia ✓» y la lista «Decidido hoy» sin
  /// esperar a la sync.
  final List<({ReportePlus reporte, bool confirmado, num monto})>
      _decididosSesion = [];

  /// 1.42 INV-BANDEJA (D4): el reporte resaltado unos
  /// segundos al llegar desde la ficha, y la llave de su
  /// tarjeta para desplazarla a la vista.
  String? _destacadoId;

  /// F2D-19 (076-17): el aviso «ese reporte ya no está
  /// pendiente» se dice una sola vez por llegada.
  bool _destacadoAvisado = false;
  final Map<String, GlobalKey> _clavesTarjeta = {};

  @override
  void dispose() {
    super.dispose();
  }

  /// HD5/X2 (fuente real): los convertidos salen de
  /// `invitados_listar` (la RPC de reportes no trae el
  /// estado del invitado — hueco anotado en el informe).
  /// 1.43 (B-09): la lectura PAGINA hasta agotar vía
  /// [convertidosDesdeServidorPaginado] — con una sola
  /// página de 500, un convertido más allá quedaba sin
  /// marca y su confirmación rebotaba en el servidor.
  Future<Map<String, int?>> _convertidosDesdeServidor() =>
      convertidosDesdeServidorPaginado(InvitadosService());

  Future<double?> _precioBaseDesdeAjustes() async {
    final aj = await LocalDb.instance.getAjustes();
    final v = aj['precio_app_plus'];
    final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    return (n != null && n.isFinite && n > 0) ? n : null;
  }

  bool get _puedeDecidir => puedeDecidirReportesPlus(
      esDueno: widget.esDueno ?? AuthService().isOwner);

  // 20×20 T5 · S07-54: el bloqueo cubre TODAS las
  // fases en curso — decidiendo y reintentando también
  // (nacieron para bloquear durante la decisión y el
  // predicado no los incluía: algunos caminos solo
  // miraban _bloqueado).
  bool _bloqueado(ReportePlus r) =>
      _enCurso.contains(r.id) ||
      _conOpPendiente.contains(r.id) ||
      _decidiendo.contains(r.id) ||
      _reintentando.contains(r.id);

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  int _genCarga = 0;

  Future<void> _cargar() async {
    // 1.36 H-C3 (136-1039, GF-075): token de generación —
    // una carga vieja que termina tarde NO pisa el
    // resultado de la más reciente.
    final gen = ++_genCarga;
    // A10-03·l (OPT): las lecturas independientes se
    // LANZAN a la vez y se esperan en el orden de siempre:
    // antes _cargar encadenaba en serie 5 RPC y 2 lecturas
    // locales antes del único setState de cierre. El cierre
    // (y el camino de error de las ops) no cambia: solo se
    // solapa la espera.
    final fLista = () async {
      try {
        return (lista: await _svc.pendientes(), error: null);
      } catch (_) {
        return (
          lista: null,
          error: 'Sin conexión o error del servidor. '
              'Los reportes se consultan en vivo; inténtalo de nuevo.'
        );
      }
    }();
    // PLUS-IMPL-5 + P-GES-50: los vencidos recientes de la
    // sección de conciliación, por SU fuente: si falla, la
    // fuente queda en error con su último dato bueno y la
    // banda de apoyos lo nombra con su reintento; la
    // bandeja no depende de ella.
    final fVencidos = _fVencidos.cargar(() async =>
        vencidosRecientesPlus(await _svc.vencidos(), ahoraHabana()),
        timeout: kTimeoutLecturaReportesPlus);
    // (1.36 H-B4 136-1038) la lectura de ops va blindada:
    // si lanza, hay estado de error y la bandera baja
    // (antes un throw dejaba la pantalla cargando para
    // siempre, sin error).
    final fOps = () async {
      try {
        return await LocalDb.instance.pendingOpsLectura();
      } catch (e) {
        AppLog.error('ui', 'reportes_plus_ops_fallo', d: '$e');
        return null;
      }
    }();
    final resLista = await fLista;
    final lista = resLista.lista;
    final error = resLista.error;
    await fVencidos;
    final vencidos = _fVencidos.estado.valor ?? const <ReportePlus>[];
    final ops = await fOps;
    if (ops == null) {
      if (!mounted || gen != _genCarga) return;
      setState(() {
        if (lista != null) _reportes = lista;
        _vencidos = vencidos;
        _error = error ??
            'No se pudo leer el estado de los reportes en '
                'este teléfono. Inténtalo de nuevo.';
        _cargando = false;
      });
      return;
    }
    // Yunque 3 (K5-2): lectura AMPLIA (pendingOpsLectura:
    // pendiente + enviada + error), no la del push — el gemelo
    // del arreglo de Reservas D-B2-02 (1.29) que aquí no se
    // había propagado. Con pendingOps, en cuanto la decisión
    // salía del teléfono (estado 'enviada', aún sin aplicar el
    // puente) la tarjeta se desbloqueaba y admitía la decisión
    // CONTRARIA sobre el mismo reporte, que luego rebotaba en
    // el servidor como REPORTE_YA_RESUELTO.
    // 1.42 INV-BANDEJA + P-GES-50: lecturas de apoyo — los
    // convertidos (HD5/X2), la base de precio vigente (HD4)
    // y los decididos de hoy (ND8) — cada una por SU
    // CargadorFuente: ninguna bloquea la bandeja, el fallo
    // queda en su estado (con el último dato bueno) y la
    // banda de apoyos lo nombra con reintento propio.
    // A10-03·l: las tres fuentes de apoyo también se
    // solapan (y dentro de decididos, confirmados y
    // rechazados salen en paralelo conservando el orden
    // de concatenación de siempre).
    await Future.wait([
      _fConvertidos.cargar(
          () => (widget.cargarConvertidos ?? _convertidosDesdeServidor)(),
          timeout: kTimeoutLecturaReportesPlus),
      _fPrecioBase.cargar(
          () => (widget.cargarPrecioBasePlus ?? _precioBaseDesdeAjustes)(),
          timeout: kTimeoutLecturaReportesPlus),
      _fDecididos.cargar(() async {
        final par = await Future.wait(
            [_svc.confirmados(), _svc.rechazados()]);
        return decididosDelDiaPlus(
            [...par[0], ...par[1]], ahoraHabana());
      }, timeout: kTimeoutLecturaReportesPlus),
    ]);
    final convertidos =
        _fConvertidos.estado.valor ?? _convertidos;
    final precioBase = _fPrecioBase.estado.fase == FaseCarga.datos
        ? _fPrecioBase.estado.valor
        : _precioBasePlus;
    final decididosHoy =
        _fDecididos.estado.valor ?? _decididosHoyServidor;
    if (!mounted || gen != _genCarga) return;
    setState(() {
      // D3: la bandeja ordena por la ventana que se acaba.
      if (lista != null) _reportes = ordenarPorVentanaPlus(lista);
      _vencidos = vencidos;
      _error = error;
      // P-GES-50: el mapa de ops por reporte y el conjunto
      // de bloqueadas salen de la MISMA lectura de la cola.
      _opsPorReporte = mapaOpsReportesPlus(ops);
      _conOpPendiente = _opsPorReporte.keys.toSet();
      _convertidos = convertidos;
      _precioBasePlus = precioBase;
      _decididosHoyServidor = decididosHoy;
      _cargando = false;
    });
    _aplicarDestacado();
  }

  /// 1.42 INV-BANDEJA (D4): si se llegó desde la ficha con
  /// un reporte elegido, su tarjeta se desplaza a la vista y
  /// queda resaltada (borde de marca) unos segundos.
  void _aplicarDestacado() {
    final id = widget.reporteDestacadoId;
    if (id == null || _cargando || _error != null) return;
    if (!_reportes.any((r) => r.id == id)) {
      // F2D-19 (076-17): llegar desde la ficha a un reporte
      // que YA no está pendiente se dice, no se ignora en
      // silencio.
      if (!_destacadoAvisado) {
        _destacadoAvisado = true;
        mostrarSnack(context,
            'Ese reporte ya no está pendiente: puede haberse '
            'decidido o vencido.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    // A10-09·l (OPT): el desplazamiento solo ocurre al
    // CAMBIAR la selección destacada — _aplicarDestacado
    // corre al final de CADA _cargar y antes cada recarga
    // volvía a arrastrar la vista al destacado (saltos y
    // layouts repetidos) aunque el dueño ya hubiera
    // navegado a otra parte de la bandeja.
    final cambioSeleccion = _destacadoId != id;
    setState(() => _destacadoId = id);
    if (!cambioSeleccion) return;
    // F2D-19 (076-17): la marca NO caduca sola a los 4 s
    // por un temporizador de color — permanece mientras la
    // tarjeta siga en la bandeja.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _clavesTarjeta[id]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            // UI-13: superviviente documentado — el
            // desplazamiento al reporte destacado (D4) usa
            // 350 ms, entre el token larga (300) y el de
            // desplazamiento (450): es un viaje corto y
            // local, no una transición de pantalla.
            duration: const Duration(milliseconds: 350),
            alignment: 0.15);
      }
    });
  }

  /// P-GES-50: reintento PROPIO de un apoyo — recarga solo
  /// esa fuente y repinta; la bandeja y los demás apoyos
  /// no se tocan.
  Future<void> _reintentarApoyo(String fuente) async {
    switch (fuente) {
      case 'convertidos':
        await _fConvertidos.cargar(
            () => (widget.cargarConvertidos ?? _convertidosDesdeServidor)(),
            timeout: kTimeoutLecturaReportesPlus);
        if (mounted && _fConvertidos.estado.valor != null) {
          setState(() => _convertidos = _fConvertidos.estado.valor!);
        }
      case 'precioBase':
        await _fPrecioBase.cargar(
            () => (widget.cargarPrecioBasePlus ?? _precioBaseDesdeAjustes)(),
            timeout: kTimeoutLecturaReportesPlus);
        if (mounted && _fPrecioBase.estado.fase == FaseCarga.datos) {
          setState(() => _precioBasePlus = _fPrecioBase.estado.valor);
        }
      case 'decididos':
        await _fDecididos.cargar(() async {
          final conf = await _svc.confirmados();
          final rech = await _svc.rechazados();
          return decididosDelDiaPlus(
              [...conf, ...rech], ahoraHabana());
        }, timeout: kTimeoutLecturaReportesPlus);
        if (mounted && _fDecididos.estado.valor != null) {
          setState(
              () => _decididosHoyServidor = _fDecididos.estado.valor!);
        }
      case 'vencidos':
        await _fVencidos.cargar(
            () async => vencidosRecientesPlus(
                await _svc.vencidos(), ahoraHabana()),
            timeout: kTimeoutLecturaReportesPlus);
        if (mounted && _fVencidos.estado.valor != null) {
          setState(() => _vencidos = _fVencidos.estado.valor!);
        }
    }
    if (mounted) setState(() {});
  }

  /// P-GES-50: la banda de apoyos sin verificar — una línea
  /// por fuente en error, con su reintento propio. Sin
  /// errores no pinta nada (cero filas muertas).
  Widget _bandaApoyosSinVerificar() {
    final filas = <(String, String)>[
      if (_fConvertidos.estado.conError)
        ('convertidos', 'Convertidos sin verificar'),
      if (_fPrecioBase.estado.conError)
        ('precioBase', 'Precio base del Plus sin verificar'),
      if (_fDecididos.estado.conError)
        ('decididos', '«Decidido hoy» sin verificar'),
      if (_fVencidos.estado.conError)
        ('vencidos', 'Reportes vencidos sin verificar'),
    ];
    if (filas.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (fuente, texto) in filas)
              Row(
                children: [
                  const Icon(Icons.cloud_off_rounded,
                      size: 16, color: AppColores.alerta),
                  const SizedBox(width: AppEspacio.xs),
                  Expanded(
                      child: Text(texto, style: AppTexto.secundario)),
                  TextButton(
                    onPressed: () => _reintentarApoyo(fuente),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// 1.42 INV-BANDEJA (ND8): decididos de hoy = los del
  /// servidor + los decididos en esta sesión que aún no
  /// bajan (sin duplicar por id cuando la sync ya los trae).
  List<({String nombre, String estado, num monto})>
      get _decididosHoyVista {
    final vistos = <String>{};
    final filas =
        <({String nombre, String estado, num monto})>[];
    // 20×20 T5 · S07-57: el SERVIDOR manda — si ya bajó
    // la fila resuelta, esa es la que se enseña; la de
    // la sesión solo cubre lo que el servidor aún no
    // trae (antes la sesión deduplicaba primero y una
    // fila ya resuelta seguía «en camino»).
    for (final r in _decididosHoyServidor) {
      if (!vistos.add(r.id)) continue;
      filas.add((
        nombre: r.nombre,
        estado: r.estado == 'rechazado' ? 'Rechazado' : 'Confirmado',
        monto: r.monto,
      ));
    }
    for (final d in _decididosSesion.reversed) {
      if (!vistos.add(d.reporte.id)) continue;
      // P-GES-50: la fila dice el estado REAL de su op en
      // la cola (en camino / enviada / con error), no un
      // «en camino» genérico para siempre.
      final op = _opsPorReporte[d.reporte.id];
      final palabraOp = op?.palabra ?? 'en camino';
      filas.add((
        nombre: d.reporte.nombre,
        estado:
            '${d.confirmado ? 'Confirmado' : 'Rechazado'} · $palabraOp',
        monto: d.monto,
      ));
    }
    return filas;
  }

  /// 1.43 (YUNQUE 1.42 · B-08): rechazados de hoy en la
  /// vista (del servidor o de la sesión): la tarjeta de
  /// cierre los rotula como lo que son en vez de dejar que
  /// el día parezca un «Confirmado hoy: 0 CUP».
  int get _rechazadosHoyVista => _decididosHoyVista
      .where((f) => f.estado.startsWith('Rechazado'))
      .length;

  /// P-GES-50: los totales de hoy separados por fuente de
  /// verdad (servidor / en camino), de la función pura.
  ({num servidor, num enCamino}) get _totalesHoy =>
      totalesDecididoHoyPlus(
        servidor: _decididosHoyServidor,
        sesion: _decididosSesion,
      );

  /// F2D-18 (076-14): total pendiente de la bandeja, para
  /// que el agregado de cabecera lleve la cifra principal.
  num get _totalPendiente =>
      _reportes.fold<num>(0, (s, r) => s + r.monto);

  /// Total confirmado hoy (para el «Bandeja limpia ✓» de
  /// D8): confirmados del servidor de hoy + los confirmados
  /// en esta sesión que aún no bajan.
  num get _totalConfirmadoHoy {
    final vistos = <String>{};
    num total = 0;
    for (final d in _decididosSesion) {
      if (d.confirmado && vistos.add(d.reporte.id)) total += d.monto;
    }
    for (final r in _decididosHoyServidor) {
      if (r.estado != 'rechazado' && vistos.add(r.id)) {
        total += r.monto;
      }
    }
    return total;
  }

  /// PLUS-IMPL-5: la línea «vigente → resultante» de la
  /// tarjeta y del diálogo de confirmación: qué pasa con
  /// la vigencia si el dueño confirma ESTE reporte, con
  /// la proyección D1 que calculó el servidor. Sin
  /// proyección (respuesta anterior al contrato), null:
  /// no se inventa una fecha.
  String? _textoImpacto(ReportePlus r) {
    final proy = r.activoHastaProyectado;
    if (proy == null) return null;
    final paquete = r.meses == 1 ? '1 mes' : '${r.meses} meses';
    final hastaProy = fmtFechaHabana(proy);
    final tipo = r.tipoEfectivo(ahoraHabana());
    if (tipo == 'extension' && r.activoHasta != null) {
      return 'Vigente hasta: ${fmtFechaHabana(r.activoHasta!)} → '
          'si confirmas (+$paquete): pasa al $hastaProy';
    }
    if (tipo == 'renovacion' && r.activoHasta != null) {
      return 'Sin Plus activo (venció el '
          '${fmtFechaHabana(r.activoHasta!)}) → si confirmas '
          '(+$paquete): activo hasta el $hastaProy';
    }
    return 'Sin Plus activo → si confirmas (+$paquete): '
        'activo hasta el $hastaProy';
  }

  Future<void> _decidir(ReportePlus r, bool confirmar,
      {String? motivo, num? montoCup}) async {
    if (_bloqueado(r) || !_puedeDecidir) return;
    // Bloqueo SINCRÓNICO, antes del primer await.
    setState(() => _enCurso.add(r.id));
    try {
      await encolarDecisionPlus(
        LocalDb.instance,
        reporte: r,
        confirmar: confirmar,
        motivo: motivo,
        montoCup: montoCup,
        opUuid: const Uuid().v4(),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _enCurso.remove(r.id));
        mostrarSnack(context, 'No se pudo guardar la decisión. '
                'Inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _enCurso.remove(r.id);
      _conOpPendiente = {..._conOpPendiente, r.id};
      // 1.42 INV-BANDEJA (D8): flujo continuo — la tarjeta
      // decidida SALE y la siguiente sube sin recargar la
      // pantalla; la decisión queda registrada en la sesión
      // para el «Bandeja limpia ✓» y el «Decidido hoy» (ND8).
      // (Sustituye el «Decisión encolada» congelado de H-05:
      // ya no hay tarjeta que descongelar.)
      _reportes = [for (final x in _reportes) if (x.id != r.id) x];
      _decididosSesion.add((
        reporte: r,
        confirmado: confirmar,
        monto: montoCup ?? r.monto,
      ));
    });
    // P-GES-50: el snack de la decisión nombra persona e
    // importe. SIN «Deshacer»: descartar una decisión Plus
    // ya encolada es el titular de decisión nº 15, aún NO
    // decidido por Jc — queda INTACTO y anotado aquí; no se
    // ofrece un deshacer que no exista ni se descarta la op
    // por esta vía hasta que el titular se decida.
    mostrarSnack(context, confirmar
            ? 'Confirmación encolada para ${r.nombre}: '
                '${fmtMonto(montoCup ?? r.monto)} CUP — el Plus se '
                'activa al sincronizar'
            : 'Rechazo encolado para ${r.nombre}: se aplica al '
                'sincronizar', significado: SignificadoChip.exito);
    // El push sale en segundo plano SIN recargar la bandeja
    // (D8): si la op aún no se aplicó al volver a entrar, el
    // reporte reaparece bloqueado por _conOpPendiente, como
    // siempre; si ya se aplicó, el servidor ya no lo lista.
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
  }

  /// 1.39 (Argón M6-01, residuo — el hallazgo mayor era
  /// FALSO: el servidor SÍ caduca el reporte a las 24 h al
  /// listar y rechaza confirmar/rechazar vencidos): con la
  /// tarjeta abierta desde antes de cruzar las 24 h, la
  /// app aún podía ENCOLAR el intento (el diálogo trae el
  /// bypass de «acepto vencida») y el servidor lo rebotaba
  /// después. Ahora, si la cotización ya cruzó las 24 h,
  /// la bandeja se refresca ANTES de decidir: si el
  /// reporte ya no viene en la lista fresca, venció — se
  /// avisa y no se abre el diálogo. Si el refresco falla
  /// (sin red), se sigue con la tarjeta: el servidor sigue
  /// siendo el juez final. Devuelve el reporte FRESCO a
  /// decidir, o null si ya venció.
  Future<ReportePlus?> _refrescarSiVencida(ReportePlus r) async {
    // YUNQUE 1.42 (B-02): manda la evidencia de la RPC
    // (veredicto/expira_en de la cotización), no solo la
    // cota de las 24 h del reporte.
    final vencida = r.cotizacionVencidaEfectiva(ahoraHabana());
    if (!vencida) return r;
    try {
      final frescos = await _svc.pendientes();
      for (final f in frescos) {
        if (f.id == r.id) return f;
      }
      if (mounted) {
        mostrarSnack(context,
            'Esta cotización ya venció (24 h): el reporte '
            'salió de la bandeja.',
            significado: SignificadoChip.alerta);
        await _cargar();
      }
      return null;
    } catch (_) {
      return r;
    }
  }

  /// 1.42 INV-BANDEJA (HD4): el precio vigente del paquete
  /// de este reporte según la base actual; null si la base
  /// no se pudo leer.
  num? _precioVigentePaquete(ReportePlus r) => _precioBasePlus == null
      ? null
      : precioVigentePaquetePlus(base: _precioBasePlus!, meses: r.meses);

  /// HD4 acotado: cotización vencida seguro y precio del
  /// paquete cambiado desde el reporte.
  bool _hd4Aplica(ReportePlus r) => cotizacionVencidaConPrecioCambiadoPlus(
        creadoEn: r.creadoEn,
        ahora: ahoraHabana(),
        montoReportado: r.monto,
        precioVigentePaquete: _precioVigentePaquete(r),
        // YUNQUE 1.42 (B-02): el vencimiento real de la
        // cotización según la RPC (F5-servidor).
        vencidaServidor: r.cotizacionVencidaServidor,
        expiraEn: r.cotizacionExpiraEn,
      );

  /// 1.42 INV-BANDEJA (HD5/X2): el invitado de este reporte
  /// ya es cliente (convertido) — confirmar acredita el Plus
  /// RESIDUAL, no una compra nueva.
  bool _esConvertido(ReportePlus r) => _convertidos.containsKey(r.invitadoId);

  Future<void> _confirmar(ReportePlus r0) async {
    if (_bloqueado(r0) || _decidiendo.contains(r0.id)) return;
    // F23: con el identificador dañado no se abre ni el
    // diálogo (la guarda dura está en encolarDecisionPlus).
    if (!idReportePlusValido(r0.id)) return;
    // F2D-17: la tarjeta se bloquea con progreso desde el
    // primer toque (refresco previo incluido).
    setState(() => _decidiendo.add(r0.id));
    try {
      await _confirmarInterno(r0);
    } finally {
      if (mounted) setState(() => _decidiendo.remove(r0.id));
    }
  }

  Future<void> _confirmarInterno(ReportePlus r0) async {
    final r = await _refrescarSiVencida(r0);
    if (r == null || !mounted || _bloqueado(r)) return;
    // El contrato pide `monto_cup` en la confirmación: el dueño
    // puede ajustarlo si la transferencia difiere de lo cotizado
    // (por defecto, el monto del reporte).
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de su controlador
    // (_DialogoConfirmarPlus); antes se disponía al resolver
    // el showDialog con el campo aún reconstruyéndose en la
    // animación de salida (defecto D-B1-08).
    final hd4 = _hd4Aplica(r);
    final monto = await showDialog<double>(
      context: context,
      builder: (_) => _DialogoConfirmarPlus(
        nombre: r.nombre,
        monto: r.monto,
        referencia: r.referencia,
        meses: r.meses,
        // PLUS-IMPL-5: la resultante exacta del servidor,
        // para confirmar con la fecha a la vista.
        impacto: _textoImpacto(r),
        // Yunque B (YB-FLU-03): con la cotización vencida el
        // diálogo exige aceptarlo expresamente (checkbox)
        // antes de habilitar «Confirmar».
        cotizacionVencida: r.cotizacionVencidaEfectiva(ahoraHabana()),
        // 1.42 (HD4 acotado): con la cotización vencida y el
        // precio cambiado, el campo nace en el precio
        // VIGENTE y el descuadre se mide contra él.
        precioVigente: hd4 ? _precioVigentePaquete(r) : null,
        // 1.42 (HD5/X2): el diálogo de un convertido dice
        // que lo que se acredita es el Plus residual.
        esResidual: _esConvertido(r),
      ),
    );
    if (monto != null && mounted) {
      await _decidir(r, true, montoCup: monto);
    }
  }

  Future<void> _rechazar(ReportePlus r0) async {
    if (_bloqueado(r0) || _decidiendo.contains(r0.id)) return;
    if (!idReportePlusValido(r0.id)) return; // F23
    setState(() => _decidiendo.add(r0.id));
    try {
      await _rechazarInterno(r0);
    } finally {
      if (mounted) setState(() => _decidiendo.remove(r0.id));
    }
  }

  Future<void> _rechazarInterno(ReportePlus r0) async {
    // 1.39 (Argón M6-01, residuo): el mismo refresco
    // previo que al confirmar (ver _refrescarSiVencida).
    final r = await _refrescarSiVencida(r0);
    if (r == null || !mounted || _bloqueado(r)) return;
    // 1.29 (Oleada 4, barrido): StatefulWidget dueño de su
    // controlador (_DialogoRechazarPlus); antes se disponía
    // al resolver el showDialog (defecto D-B1-08).
    final motivo = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoRechazarPlus(
        nombre: r.nombre,
        monto: r.monto,
        referencia: r.referencia,
        meses: r.meses,
      ),
    );
    if (motivo != null && mounted) {
      await _decidir(r, false, motivo: motivo);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Reportes Plus'),
      body: Column(
        children: [
          // 1.38 (DES-FL-01): banda compacta, como el resto de
          // pantallas de la zona — la variante grande era un
          // cartel invasivo para un estado (Reglas 2 y 10).
          const SyncBanner(compact: true),
          // 1.48 F3B-23: cabecera FIJA de la bandeja — el
          // total pendiente no se va con el scroll.
          if (!_cargando && _error == null && _reportes.isNotEmpty)
            _cabeceraFija(),
          Expanded(
            // 1.36 H-C3 (136-1042, GF-078): los estados se
            // cruzan con la animación de la casa.
            child: CruceEstados(
              estado: _cargando
                  ? 'cargando'
                  : _error != null
                      ? 'error'
                      : 'contenido',
              child: _cuerpo(),
            ),
          ),
        ],
      ),
    );
  }

  /// 1.48 F3B-23: la cabecera fija «n pendientes · total»
  /// de la bandeja. El tiempo restante SOLO aparece si la
  /// ventana más urgente aprieta (≤ 2 h, ver
  /// [ventanaPlusAprieta]): con margen, el plazo vive en
  /// cada tarjeta y la cabecera no grita.
  Widget _cabeceraFija() {
    final ahora = ahoraHabana();
    final resto = restoVentanaMasUrgentePlus(_reportes, ahora);
    final aprieta = ventanaPlusAprieta(resto);
    // La lista está ordenada por ventana (D3): el primero
    // es el más urgente y su rótulo de plazo es el de la
    // cabecera.
    final urgente = aprieta && _reportes.isNotEmpty
        ? textoQuedanParaDecidirPlus(
            creadoEn: _reportes.first.creadoEn,
            ahora: ahora,
            expiraEn: _reportes.first.cotizacionExpiraEn)
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _reportes.length == 1
                  ? '1 reporte por decidir · '
                      '${fmtMonto(_totalPendiente)} CUP'
                  : '${_reportes.length} reportes por decidir · '
                      '${fmtMonto(_totalPendiente)} CUP',
              style: AppTexto.titulo,
            ),
          ),
          if (urgente != null) ...[
            const Icon(Icons.timer_rounded,
                size: 16, color: AppColores.alerta),
            const SizedBox(width: AppEspacio.xs),
            Flexible(
              child: Text(urgente,
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.alerta,
                      fontWeight: FontWeight.w600)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const EstadoCargando(texto: 'Cargando reportes…');
    }
    if (_error != null) {
      // 1.36 H-C3 (136-1040, GF-076): el cuerpo de error es
      // DESLIZABLE (en pantallas bajas el botón Reintentar
      // quedaba fuera del Center fijo).
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded,
                  size: 40, color: AppColores.textoSecundario(context)),
              const SizedBox(height: AppEspacio.md),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario),
              const SizedBox(height: AppEspacio.md),
              FilledButton.icon(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Reintentar'),
                onPressed: () {
                  setState(() => _cargando = true);
                  _cargar();
                },
              ),
            ],
          ),
        ),
      );
    }
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          // P-GES-50: apoyos en error, nombrados por fuente
          // con su reintento (sin filas si todo verificó).
          _bandaApoyosSinVerificar(),
          if (!_puedeDecidir)
            const Padding(
              padding: EdgeInsets.only(bottom: AppEspacio.md),
              child: Tarjeta(
                child: Row(
                  children: [
                    Icon(Icons.lock_rounded,
                        color: AppColores.naranja),
                    SizedBox(width: AppEspacio.sm),
                    Expanded(
                      child: Text(
                        'Puedes ver los reportes; confirmar o '
                        'rechazar el pago es solo del dueño.',
                        style: AppTexto.secundario,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          // 1.42 INV-BANDEJA (F2) + F2D-18: el total de
          // pendientes vive desde 1.48 F3B-23 en la cabecera
          // FIJA sobre la lista (ver _cabeceraFija), no en
          // el scroll.
          if (_reportes.isEmpty)
            // 1.42 INV-BANDEJA (D8): al vaciar la bandeja
            // decidiendo, el cierre es positivo y con cifra,
            // no un vacío mudo.
            if (_decididosHoyVista.isNotEmpty)
              Tarjeta(
                // F2D-19: la tarjeta limpia abre la misma
                // hoja de «Decidido hoy» que el pie.
                onTap: _mostrarHojaDecididosHoy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.check_circle_rounded,
                            color: AppColores.exito),
                        const SizedBox(width: AppEspacio.sm),
                        const Expanded(
                          child: Text('Bandeja limpia ✓',
                              style: AppTexto.titulo),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppEspacio.xs),
                    // 1.43 (YUNQUE 1.42 · B-08): la línea de
                    // dinero solo se pinta si suma de verdad
                    // (regla de la casa: filas en cero no se
                    // pintan); un día de solo rechazos se
                    // rotula con sus rechazos, sin un
                    // «Confirmado hoy: 0 CUP» falso.
                    // P-GES-50: el total de hoy SEPARADO —
                    // lo del servidor y lo que sigue en
                    // camino no se suman en una sola cifra
                    // que haría pasar lo encolado por hecho.
                    if (_totalConfirmadoHoy > 0)
                      Text(
                        // 20×20 T5 · S07-61: cada fragmento
                        // solo con su cifra — si hoy solo
                        // hay en camino, ya no sale un
                        // «0 CUP en el servidor» falso.
                        'Confirmado hoy: '
                        '${_totalesHoy.servidor > 0 ? '${fmtMonto(_totalesHoy.servidor)} CUP en el servidor' : ''}'
                        '${_totalesHoy.servidor > 0 && _totalesHoy.enCamino > 0 ? ' · ' : ''}'
                        '${_totalesHoy.enCamino > 0 ? '${fmtMonto(_totalesHoy.enCamino)} CUP en camino' : ''}',
                        style: AppTexto.secundario,
                      ),
                    if (_rechazadosHoyVista > 0)
                      Text(
                        _rechazadosHoyVista == 1
                            ? '1 reporte rechazado hoy'
                            : '$_rechazadosHoyVista reportes '
                                'rechazados hoy',
                        style: AppTexto.secundario,
                      ),
                  ],
                ),
              )
            else
              const EstadoVacio(
                icono: Icons.star_outline_rounded,
                titulo: 'Sin reportes pendientes',
                subtitulo:
                    'Cuando un invitado reporte el pago de su App '
                    'Plus, aparecerá aquí para que el dueño lo '
                    'confirme.',
              )
          else
            for (final r in _reportes) _tarjeta(r),
          // PLUS-IMPL-5 (G2): los vencidos de la semana,
          // PLEGADOS y de solo lectura — conciliar un
          // ingreso huérfano sin ensuciar la bandeja de
          // pendientes. Sin vencidos, la sección no
          // existe (cero espacios muertos).
          if (_vencidos.isNotEmpty) _seccionVencidos(),
          // 1.42 INV-BANDEJA (ND8): al pie, los decididos
          // del día — solo si los hay (fila en cero no se
          // pinta).
          // F2D-18 (076-13): con la bandeja vacía, la
          // tarjeta «Bandeja limpia» YA resume lo de hoy y
          // abre la hoja — el pie no lo repite en el mismo
          // scroll.
          if (_decididosHoyVista.isNotEmpty && _reportes.isNotEmpty)
            _pieDecididosHoy(),
        ],
      ),
    );
  }

  /// F2D-19 (076-11): la hoja «Decidido hoy» con scroll
  /// propio y tope de altura — con muchos decididos o el
  /// teclado abierto el contenido se desplaza, no se corta.
  /// La foto es la de la vista actual (se lee al abrir).
  void _mostrarHojaDecididosHoy() {
    final filas = _decididosHoyVista;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Decidido hoy', style: AppTexto.titulo),
                const SizedBox(height: AppEspacio.sm),
                for (final f in filas)
                  Padding(
                    padding:
                        const EdgeInsets.only(top: AppEspacio.xs),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(f.nombre,
                              style: AppTexto.etiqueta),
                        ),
                        Text(f.estado, style: AppTexto.metadato),
                        const SizedBox(width: AppEspacio.sm),
                        Text('${fmtMonto(f.monto)} CUP',
                            style: AppTexto.metadato),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// ND8: la fila «Decidido hoy (N) ›» y su hoja con cada
  /// decisión del día, su estado y su monto.
  Widget _pieDecididosHoy() {
    final filas = _decididosHoyVista;
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.md),
      child: Tarjeta(
        onTap: _mostrarHojaDecididosHoy,
        child: Row(
          children: [
            Icon(Icons.history_rounded,
                color: AppColores.textoSecundario(context)),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text('Decidido hoy (${filas.length})',
                  style: AppTexto.titulo),
            ),
            Icon(Icons.chevron_right_rounded,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }

  /// PLUS-IMPL-5 (G2): la sección plegada «Vencidos
  /// recientes (7 días)»: filas compactas de solo lectura
  /// (sin botones de decisión: su ventana ya cerró).
  Widget _seccionVencidos() {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () =>
                  setState(() => _verVencidos = !_verVencidos),
              // F2D-19: los desplegables de la bandeja usan
              // un solo patrón — fila de 48 dp.
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Icon(
                      _verVencidos
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: AppColores.textoSecundario(context),
                    ),
                    const SizedBox(width: AppEspacio.sm),
                    const Expanded(
                      child: Text('Vencidos recientes (7 días)',
                          style: AppTexto.titulo),
                    ),
                    Text('${_vencidos.length}',
                        style: AppTexto.metadato),
                  ],
                ),
              ),
            ),
            if (_verVencidos) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Solo lectura: la ventana de 24 h cerró sin '
                'decisión. Si un ingreso de la tarjeta no '
                'cuadra, puede ser uno de estos: el invitado '
                'debe cotizar y re-reportar con la misma '
                'referencia.',
                style: AppTexto.secundario,
              ),
              for (final v in _vencidos) _filaVencido(v),
            ],
          ],
        ),
      ),
    );
  }

  Widget _filaVencido(ReportePlus v) {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(v.nombre, style: AppTexto.etiqueta)),
              Text('${fmtMonto(v.monto)} CUP',
                  style: AppTexto.metadato),
            ],
          ),
          _fila(Icons.receipt_long_rounded,
              'Referencia: ${v.referencia} · ${v.rotuloPaquete}'),
          if (v.instanteVencimiento != null)
            _fila(Icons.timer_off_rounded,
                'Venció el ${fmtFechaHabana(v.instanteVencimiento!)}'),
        ],
      ),
    );
  }

  Widget _tarjeta(ReportePlus r) {
    final bloqueado = _bloqueado(r);
    // PLUS-IMPL-5: el tipo de la operación, calculado una
    // vez para el chip y la línea de impacto.
    final tipo = r.tipoEfectivo(ahoraHabana());
    // 1.42 INV-BANDEJA: HD4 (precio cambiado con cotización
    // vencida), HD5/X2 (ya cliente) y F23 (id dañado).
    final hd4 = _hd4Aplica(r);
    final convertido = _esConvertido(r);
    final idValido = idReportePlusValido(r.id);
    final destacado = _destacadoId == r.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        key: _clavesTarjeta.putIfAbsent(r.id, () => GlobalKey()),
        colorBorde: destacado ? AppColores.naranja : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.48 F3B-23: la persona manda en la primera
            // línea y el importe es el HÉROE de la tarjeta
            // (display pequeño, naranja de la casa) en la
            // suya — decidir es mirar primero cuánto es.
            Text(r.nombre, style: AppTexto.titulo),
            const SizedBox(height: AppEspacio.xs),
            // M13-03: sin importe legible, el héroe de la
            // tarjeta es el error, no un «0 CUP» inventado.
            if (r.montoIlegible)
              Text('Importe no legible en el reporte',
                  style: AppTexto.displayPequeno
                      .copyWith(color: AppColores.alerta))
            else if (hd4)
              // 20×20 T5 · S07-64: en HD4 el héroe es el
              // importe que se va a COBRAR (el vigente,
              // por el que confirma el botón), no el
              // reportado — el reportado queda en el
              // aviso de abajo con ambos precios.
              Text(
                  '${fmtMonto(_precioVigentePaquete(r))} CUP',
                  style: AppTexto.displayPequeno
                      .copyWith(color: AppColores.naranja))
            else
              Text('${fmtMonto(r.monto)} CUP',
                  style: AppTexto.displayPequeno
                      .copyWith(color: AppColores.naranja)),
            const SizedBox(height: AppEspacio.xs),
            // PLUS-IMPL-5: el TIPO de la operación y el
            // historial del invitado, de un vistazo — una
            // extensión sobre un Plus vivo no se decide
            // como una primera compra, ni la compra #5 de
            // un buen pagador como la #1.
            Row(
              children: [
                ChipEstado.semantico(
                  texto: rotuloTipoReportePlus(tipo),
                  // F2D-18 (076-06): el color no cambia de
                  // significado — una compra nueva aún sin
                  // decidir va NEUTRA, no en verde de éxito.
                  significado: switch (tipo) {
                    'extension' => SignificadoChip.info,
                    'renovacion' => SignificadoChip.alerta,
                    _ => SignificadoChip.neutral,
                  },
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    r.comprasPrevias > 0
                        ? 'Compra #${r.numeroCompra} de este invitado'
                        : 'Primera compra de este invitado',
                    style: AppTexto.metadato,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            // F2D-18 (076-09): las filas vacías no se
            // pintan — sin teléfono o sin referencia, la
            // fila no existe (no «Sin teléfono» ni
            // «Referencia: » en blanco).
            if (r.telefono.isNotEmpty)
              _fila(Icons.phone_rounded, r.telefono),
            if (r.referencia.isNotEmpty)
              _fila(Icons.receipt_long_rounded,
                  'Referencia: ${r.referencia}'),
            // Multimes (pieza 4 de Gestión): el paquete va EN
            // LA FILA, junto al monto — con paquetes de varios
            // meses, el monto solo ya no dice qué se aprueba.
            _fila(Icons.inventory_2_rounded,
                'Paquete: ${r.rotuloPaquete}'),
            // PLUS-IMPL-5: la proyección D1 del servidor en
            // la fila — vigente → resultante si confirma.
            if (_textoImpacto(r) case final impacto?)
              _fila(Icons.event_rounded, impacto),
            if (r.banco.isNotEmpty)
              _fila(Icons.account_balance_rounded, r.banco),
            if (r.movilOrigen.isNotEmpty)
              _fila(Icons.smartphone_rounded,
                  'Desde el móvil ${r.movilOrigen}'),
            // 1.42 INV-BANDEJA (D3): el dato operativo es
            // cuánto queda para decidir, no hace cuánto se
            // reportó (la antigüedad sigue visible en el
            // texto cuando la ventana ya cerró).
            if (r.creadoEn != null)
              _fila(Icons.schedule_rounded,
                  '${textoQuedanParaDecidirPlus(creadoEn: r.creadoEn, ahora: ahoraHabana(), expiraEn: r.cotizacionExpiraEn)}'
                  ' · reportado ${hace(r.creadoEn)}'),
            // Alerta del servidor (ajuste 1 de Argón): la
            // referencia ya apareció en un reporte rechazado. Se
            // avisa; NO se bloquea la confirmación.
            if (r.alertaReferenciaRechazada)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ojo: esta referencia ya apareció en un '
                        'reporte rechazado. Revísala bien antes de '
                        'confirmar.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // PLUS-IMPL-5: re-reporte de una referencia cuya
            // solicitud VENCIDA caducó — la transferencia se
            // busca en la fecha de aquella solicitud, no en
            // la de este reporte. Se avisa; no se bloquea.
            if (r.alertaReferenciaVencida)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.history_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Esta referencia ya estuvo en una '
                        'solicitud que venció sin confirmarse. '
                        'Busca la transferencia en la fecha de '
                        'aquella solicitud, no en la de este '
                        'reporte.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // Yunque B (YB-FLU-03): la cotización de este
            // reporte venció: se avisa en la tarjeta y el
            // diálogo de confirmación exigirá aceptarlo
            // expresamente. YUNQUE 1.42 (B-02): el
            // vencimiento se afirma con la evidencia de la
            // RPC (veredicto/expira_en), no solo con la cota
            // de las 24 h del reporte.
            // 1.42: si además el precio cambió, manda la
            // fila HD4 de abajo (confirmar por el vigente),
            // no esta (que acepta el monto reportado).
            if (!bloqueado && !hd4 &&
                r.cotizacionVencidaEfectiva(ahoraHabana()))
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.timer_off_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'La cotización de este reporte ya venció: '
                        'el precio puede haber '
                        'cambiado. Al confirmar aceptas el monto '
                        'reportado tal cual.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // 1.42 INV-BANDEJA (HD4 acotado): cotización
            // vencida y precio del paquete cambiado — la
            // tarjeta enseña ambos precios y el botón de
            // confirmar pasa a ser por el VIGENTE.
            if (hd4)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.sell_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'La cotización venció y el precio cambió: '
                        'Reportado: ${fmtMonto(r.monto)} CUP · '
                        'Vigente: ${fmtMonto(_precioVigentePaquete(r))} CUP',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // 1.42 INV-BANDEJA (HD5/X2): el invitado ya es
            // cliente — se marca y confirmar deja de ser el
            // gesto primario (abajo, «Confirmar residual»).
            if (convertido)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.person_rounded,
                        size: 16, color: AppColores.info),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ya es cliente: si confirmas, el pago '
                        'acredita su Plus residual (Plan y '
                        'Progreso), no una compra nueva.',
                        style: AppTexto.metadato.copyWith(color: AppColores.info, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // 1.42 INV-BANDEJA (F23): identificador dañado —
            // la decisión se rechaza en el teléfono y no
            // viaja al servidor; sin botones.
            if (!idValido)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Este reporte llegó con un identificador '
                        'dañado: no se puede decidir desde el '
                        'teléfono.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // F2D-18 (076-21): el hueco previo a las
            // acciones solo existe si hay acciones o estado
            // que mostrar — sin espacio muerto al pie.
            if (bloqueado || _decidiendo.contains(r.id) || _puedeDecidir)
              const SizedBox(height: AppEspacio.sm),
            if (bloqueado)
              Row(
                children: [
                  Icon(Icons.sync_rounded,
                      size: 16, color: AppColores.info),
                  SizedBox(width: 8),
                  // 1.36 H-C3 (136-1040, GF-076): el texto
                  // va en Expanded (no desborda en pantallas
                  // estrechas).
                  Expanded(
                    child: Text(
                        'Decisión encolada: se aplica al sincronizar',
                        style: AppTexto.metadato.copyWith(color: AppColores.info, fontWeight: FontWeight.w600)),
                  ),
                  // 1.36 H-C3 (136-1042, GF-078): con la op
                  // aún pendiente, la tarjeta ofrece
                  // reintentar el envío sin salir.
                  // F2D-17 (076-19): sin toques repetidos
                  // mientras envía y el fallo SE DICE.
                  if (_conOpPendiente.contains(r.id) &&
                      !_enCurso.contains(r.id))
                    TextButton(
                      onPressed: _reintentando.contains(r.id)
                          ? null
                          : () async {
                              setState(
                                  () => _reintentando.add(r.id));
                              try {
                                await SyncEngine.instance.push();
                                if (mounted) _cargar();
                              } catch (_) {
                                if (mounted) {
                                  mostrarSnack(context,
                                      'No se pudo reintentar el '
                                      'envío. Revisa la conexión.',
                                      significado:
                                          SignificadoChip.error);
                                }
                              } finally {
                                if (mounted) {
                                  setState(() =>
                                      _reintentando.remove(r.id));
                                }
                              }
                            },
                      child: Text(_reintentando.contains(r.id)
                          ? 'Enviando…'
                          : 'Reintentar envío'),
                    ),
                ],
              )
            // F2D-17 (076-03): decidiendo — la tarjeta se
            // bloquea con progreso visible; ningún estado
            // «encolada» se pinta antes de encolar.
            else if (_decidiendo.contains(r.id))
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColores.naranja),
                    ),
                    SizedBox(width: AppEspacio.sm),
                    Text('Comprobando el reporte…',
                        style: AppTexto.secundario),
                  ],
                ),
              )
            else if (_puedeDecidir && !idValido)
              const SizedBox.shrink()
            else if (_puedeDecidir && convertido)
              // HD5: «Confirmar» baja a secundario
              // («Confirmar residual») y aparece «Ver
              // cliente ›» — aprobar ya no es el gesto por
              // inercia en un reporte de quien ya es cliente.
              // F2D-17 (076-01): Confirmar y Rechazar ya NO
              // son dos Expanded gemelos del mismo peso —
              // Rechazar (destructiva, dinero) va separada
              // debajo y con peso de peligro.
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BotonSecundario(
                    // 20×20 T5 · S07-70: el botón del
                    // convertido también nombra su
                    // importe (la rama normal lo hace con
                    // la regla HD4): «Confirmar residual
                    // por X CUP».
                    texto: 'Confirmar residual por '
                        '${fmtMonto(hd4 ? _precioVigentePaquete(r) : r.monto)} CUP',
                    icono: Icons.check_rounded,
                    onPressed: () => _confirmar(r),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  BotonPeligro(
                    texto: 'Rechazar',
                    icono: Icons.close_rounded,
                    onPressed: () => _rechazar(r),
                  ),
                  // F2D-18 (076-18): «Ver cliente» entra en
                  // la parrilla de acciones, no como enlace
                  // suelto alineado a la derecha.
                  if (_convertidos[r.invitadoId] != null) ...[
                    const SizedBox(height: AppEspacio.sm),
                    BotonSecundario(
                      texto: 'Ver cliente',
                      icono: Icons.person_rounded,
                      onPressed: () => Navigator.of(context).push(
                        RutaIron(
                          builder: (_) => FichaScreen(
                              clienteId: _convertidos[r.invitadoId]!),
                        ),
                      ),
                    ),
                  ],
                ],
              )
            else if (_puedeDecidir)
              // F2D-17 (076-01/076-02): Confirmar manda a
              // ancho completo y con el importe SIEMPRE en
              // la etiqueta (la misma que usa el diálogo);
              // Rechazar va separado debajo, con peso de
              // peligro — fuera los Expanded gemelos y la
              // inversión de peso tarjeta→diálogo.
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BotonPrimario(
                    // HD4: el botón dice el monto VIGENTE
                    // cuando la cotización venció y el
                    // precio cambió; si no, el reportado.
                    texto: 'Confirmar por '
                        '${fmtMonto(hd4 ? _precioVigentePaquete(r) : r.monto)} CUP',
                    icono: Icons.check_rounded,
                    onPressed: () => _confirmar(r),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  BotonPeligro(
                    texto: 'Rechazar',
                    icono: Icons.close_rounded,
                    onPressed: () => _rechazar(r),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _fila(IconData icono, String texto) {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.xs),
      child: Row(
        children: [
          Icon(icono,
              size: 16, color: AppColores.textoSecundario(context)),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(texto, style: AppTexto.secundario),
          ),
        ],
      ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Confirmar pago App
/// Plus» como StatefulWidget DUEÑO de su controlador,
/// dispuesto en dispose() — el patrón de la casa. La
/// validación del monto (finito y > 0) vive dentro, como
/// antes con el StatefulBuilder. Devuelve el monto
/// confirmado; null al cancelar.
class _DialogoConfirmarPlus extends StatefulWidget {
  const _DialogoConfirmarPlus({
    required this.nombre,
    required this.monto,
    required this.referencia,
    this.meses = 1,
    this.cotizacionVencida = false,
    this.impacto,
    this.precioVigente,
    this.esResidual = false,
  });

  final String nombre;
  final double monto;
  final String referencia;

  /// 1.42 INV-BANDEJA (HD4 acotado): con la cotización
  /// vencida y el precio cambiado, el precio VIGENTE del
  /// paquete: el campo nace en él y el descuadre se mide
  /// contra él (confirmar por el vigente es lo correcto,
  /// no un descuadre). Null = caso normal.
  final num? precioVigente;

  /// 1.42 INV-BANDEJA (HD5/X2): el invitado ya es cliente;
  /// el diálogo lo dice: se acredita el Plus residual.
  final bool esResidual;

  /// PLUS-IMPL-5: la línea «vigente → resultante» con la
  /// proyección del servidor (la misma de la tarjeta);
  /// null si la respuesta no trajo proyección.
  final String? impacto;

  /// Multimes (pieza 4 de Gestión): paquete del reporte. El
  /// diálogo nombra SUS días (meses × 30), no un «30 días»
  /// fijo, y el aviso de descuadre lo compara contra el
  /// precio de ESTE paquete (el monto reportado).
  final int meses;

  /// Yunque B (YB-FLU-03): la cotización del reporte venció
  /// seguro (>24 h): el diálogo lo dice y exige marcar la
  /// aceptación expresa antes de confirmar.
  final bool cotizacionVencida;

  @override
  State<_DialogoConfirmarPlus> createState() =>
      _DialogoConfirmarPlusState();
}

class _DialogoConfirmarPlusState extends State<_DialogoConfirmarPlus> {
  late final TextEditingController _ctrl;
  bool _errorMonto = false;
  bool _aceptoVencida = false;

  /// 1.42 INV-BANDEJA (F3): con un descuadre GRAVE, el
  /// primer toque en «Confirmar» no confirma: arma la
  /// segunda confirmación expresa.
  bool _exigeSegunda = false;

  /// El precio contra el que se mide el descuadre: el
  /// VIGENTE si HD4 lo trae; si no, el reportado (el precio
  /// congelado de la cotización, como siempre).
  num get _precioBase => widget.precioVigente ?? widget.monto;

  @override
  void initState() {
    super.initState();
    final inicial = _precioBase;
    _ctrl = TextEditingController(
        text: inicial % 1 == 0 ? '${inicial.toInt()}' : '$inicial');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 1.42 (F3): el monto tecleado se lee con el parser de
  /// dinero de la casa — «1,000» vale mil, no uno.
  double? get _montoTeclado => parsearMontoTeclado(_ctrl.text);

  void _confirmar() {
    final v = _montoTeclado;
    // Finito y > 0: el parser ya rechaza «NaN»/«Infinity»
    // (no finitos) y la validez de rango se exige aquí.
    if (!montoConfirmacionPlusValido(v)) {
      setState(() => _errorMonto = true);
      return;
    }
    // F3: descuadre grave (un cero de menos/más) = segunda
    // confirmación expresa antes de otorgar el paquete.
    if (!_exigeSegunda &&
        descuadreMontoPlusGrave(
            montoReportado: _precioBase, montoEditado: v)) {
      setState(() => _exigeSegunda = true);
      return;
    }
    Navigator.pop(context, v);
  }

  int get _dias => widget.meses * 30;

  String get _rotuloPaquete => widget.meses == 1
      ? '1 mes · 30 días'
      : '${widget.meses} meses · $_dias días';

  /// Multimes (D3): el monto tecleado ya no coincide con el
  /// precio del paquete cotizado (el monto del reporte). El
  /// diálogo lo avisa EN VIVO, mientras se edita: los días
  /// del paquete se otorgan igual y el monto solo ajusta el
  /// ingreso. Texto ilegible o inválido no es descuadre (lo
  /// marca el error del campo al confirmar).
  bool get _descuadra {
    return montoPlusDescuadrado(
        montoReportado: _precioBase, montoEditado: _montoTeclado);
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Confirmar pago App Plus',
      iconoTitulo: Icons.star_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // P-GES-50: el diálogo va en dos secciones —
          // RESUMEN (lo que se decide) y DECISIÓN (el monto).
          const Text('Resumen', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.xs),
          // 20×20 T5 · S07-72: la consecuencia del párrafo
          // principal es la que aplica de verdad — para
          // un convertido (residual) NO promete días
          // sumados: acredita el Plus residual, como
          // dice su aviso (antes ambos textos se
          // contradecían en el mismo diálogo).
          Text('${widget.nombre} reportó ${fmtMonto(widget.monto)} CUP '
              'por transferencia (referencia ${widget.referencia}).'
              '\n\nPaquete: $_rotuloPaquete.'
              '${widget.esResidual ? '\n\nAl confirmar, el pago acredita su Plus residual (Plan y Progreso): no es una compra nueva ni suma días.' : '\n\nAl confirmar, el invitado recibe $_dias días de App Plus, sumados al final de su Plus actual si aún lo tiene vigente, desde que el servidor procese la confirmación.'}'),
          // PLUS-IMPL-5: la resultante exacta, con la
          // fecha a la vista al decidir.
          if (widget.impacto != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(widget.impacto!,
                style: AppTexto.secundario
                    .copyWith(fontWeight: FontWeight.w600)),
          ],
          // 1.42 (HD4 acotado): reportado vs vigente, a la
          // vista antes de teclear nada.
          if (widget.precioVigente != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Reportado: ${fmtMonto(widget.monto)} CUP · Vigente: '
              '${fmtMonto(widget.precioVigente)} CUP — el monto '
              'nace en el precio vigente.',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alerta,
                  fontWeight: FontWeight.w600),
            ),
          ],
          // Yunque B (YB-FLU-03): reconfirmación expresa con
          // la cotización vencida — sin marcarla, «Confirmar»
          // queda deshabilitado.
          if (widget.cotizacionVencida) ...[
            const SizedBox(height: AppEspacio.md),
            Text(
              '⚠️ La cotización de este reporte ya venció '
              '(pasaron más de 24 h desde el reporte): el '
              'precio pudo haber cambiado.',
              // 1.36 H-C3 (136-1041, GF-077): tokens de la
              // casa, no TextStyle crudo.
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alerta,
                  fontWeight: FontWeight.w600),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _aceptoVencida,
              onChanged: (v) =>
                  setState(() => _aceptoVencida = v ?? false),
              title: Text(widget.precioVigente != null
                  ? 'Confirmo de todos modos, al precio vigente'
                  : 'Confirmo de todos modos, al monto reportado'),
            ),
          ],
          const SizedBox(height: AppEspacio.md),
          const Text('Decisión', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.xs),
          // P-GES-50: el monto se teclea en el CampoMoneda de
          // la casa (antes un TextField suelto del diálogo).
          // Multimes: repintar al teclear para que el aviso
          // de descuadre aparezca en vivo. 1.42 (F3): un
          // cambio de texto desarma la segunda confirmación
          // — hay que volver a pedirla para el monto nuevo.
          CampoMoneda(
            controller: _ctrl,
            etiqueta: 'Monto confirmado',
            moneda: 'CUP',
            onChanged: (_) => setState(() {
                  _exigeSegunda = false;
                  // 20×20 T5 · S07-76: el error se
                  // limpia al teclear (antes quedaba
                  // pegado tras corregirlo).
                  _errorMonto = false;
                }),
            // 20×20 T5 · S07-76: el error se ve EN VIVO
            // — con el monto inválido el botón nace
            // apagado (GF-077) pero _errorMonto solo se
            // armaba en _confirmar, inalcanzable con el
            // botón apagado: la causa no se veía nunca.
            errorText: (_errorMonto ||
                    (_ctrl.text.trim().isNotEmpty &&
                        !montoConfirmacionPlusValido(
                            _montoTeclado)))
                ? 'Escribe un monto válido mayor que 0'
                : null,
          ),
          // Multimes (D3): aviso de descuadre — editar el
          // monto NO cambia los días del paquete; solo el
          // ingreso. Para el pago que no corresponde, la vía
          // es Rechazar con motivo.
          if (_descuadra) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Ojo: el monto no coincide con el paquete de '
              '${widget.meses == 1 ? '1 mes' : '${widget.meses} meses'} '
              '(${fmtMonto(_precioBase)} CUP): el invitado '
              'recibirá igualmente los $_dias días del paquete '
              'y el ingreso quedará por el monto que confirmes.',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alerta,
                  fontWeight: FontWeight.w600),
            ),
          ],
          // 1.42 (F3): la segunda confirmación, ya armada —
          // el próximo toque confirma DE VERDAD por el monto
          // tecleado, muy distinto del precio del paquete.
          if (_exigeSegunda) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              '⚠️ El monto tecleado '
              '(${fmtMonto(_montoTeclado)} CUP) es muy distinto '
              'del precio del paquete '
              '(${fmtMonto(_precioBase)} CUP). Si es un error '
              'de tecleo, corrígelo; si es el monto real, '
              'toca «Confirmar» otra vez.',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.error,
                  fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        // F2D-17 (076-02): el diálogo usa la primitiva de
        // la casa y la MISMA etiqueta con importe que la
        // tarjeta — la jerarquía no se invierte al abrir.
        BotonPrimario(
          texto: _exigeSegunda
              ? 'Confirmar de todos modos'
              : 'Confirmar por ${fmtMonto(_montoTeclado ?? _precioBase)} CUP',
          expandido: false,
          // Yunque B (YB-FLU-03): con la cotización vencida,
          // sin la aceptación expresa no se confirma.
          // 1.36 H-C3 (136-1041, GF-077): la validez del monto
          // se recalcula EN VIVO (onChanged ya repinta): con
          // el monto inválido el botón nace deshabilitado, no
          // espera al toque para decirlo. 1.42 (F3): la
          // validez usa el parser de dinero de la casa.
          onPressed: (widget.cotizacionVencida && !_aceptoVencida) ||
                  !montoConfirmacionPlusValido(_montoTeclado)
              ? null
              : _confirmar,
        ),
      ],
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Rechazar reporte
/// App Plus» como StatefulWidget DUEÑO de su controlador,
/// dispuesto en dispose() — el patrón de la casa. El motivo
/// es obligatorio (error en línea, como antes). Devuelve el
/// motivo recortado; null al cancelar.
class _DialogoRechazarPlus extends StatefulWidget {
  const _DialogoRechazarPlus({
    required this.nombre,
    required this.monto,
    required this.referencia,
    this.meses = 1,
  });

  final String nombre;
  final double monto;
  final String referencia;

  /// Multimes (pieza 4 de Gestión): paquete del reporte; el
  /// resumen del rechazo también lo nombra (quien decide un
  /// rechazo también debe saber qué paquete está tumbando).
  final int meses;

  @override
  State<_DialogoRechazarPlus> createState() =>
      _DialogoRechazarPlusState();
}

class _DialogoRechazarPlusState extends State<_DialogoRechazarPlus> {
  final _ctrl = TextEditingController();
  bool _errorMotivo = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _rechazar() {
    if (_ctrl.text.trim().isEmpty) {
      setState(() => _errorMotivo = true);
      return;
    }
    Navigator.pop(context, _ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Rechazar reporte App Plus',
      iconoTitulo: Icons.star_border_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // P-GES-50: secciones Resumen + Decisión, como el
          // diálogo de confirmar.
          const Text('Resumen', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.xs),
          Text('${widget.nombre} · ${fmtMonto(widget.monto)} CUP · '
              'ref. ${widget.referencia} · '
              'Paquete: ${widget.meses == 1 ? '1 mes · 30 días' : '${widget.meses} meses · ${widget.meses * 30} días'}'),
          const SizedBox(height: AppEspacio.md),
          const Text('Decisión', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.xs),
          TextField(
            controller: _ctrl,
            // 1.36 H-C3 (136-1041, GF-077): la validez se
            // recalcula al teclear: «Rechazar» solo se
            // habilita con el motivo escrito.
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Motivo (obligatorio, lo ve el invitado)',
              border: const OutlineInputBorder(),
              errorText:
                  _errorMotivo ? 'Escribe el motivo del rechazo' : null,
            ),
            maxLength: 200,
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        // P-GES-50: rechazar va con el BotonPeligro de la
        // casa (es la acción destructiva del diálogo).
        BotonPeligro(
          texto: 'Rechazar',
          onPressed: _ctrl.text.trim().isEmpty ? null : _rechazar,
        ),
      ],
    );
  }
}
