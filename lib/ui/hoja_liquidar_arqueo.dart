/// 1.32 «Mostrador Táctico» — la hoja ÚNICA de «Liquidar
/// Arqueo» (S-5 absorbido por el rediseño).
///
/// La dualidad histórica desaparece del marco: ni
/// ArqueoEntregaScreen ni el botón de ArqueoScreen son ya la
/// puerta — esta hoja es LA puerta de liquidar en el Pilar 4
/// (Caja) y en el acceso rápido del Pilar 1. Por dentro es la
/// liquidación canónica de siempre, sin tocar una sola regla
/// de dinero: esperado de [pendienteArqueo], reverificación
/// en fresco antes de encolar, ids de [idsPendienteArqueo],
/// [crearLiquidacion] con todas sus guardas y el mismo
/// [ResultadoLiquidacion] que devuelve HojaLiquidar (el
/// llamador reutiliza mostrarAvisoLiquidacionConDeshacer).
///
/// Lo nuevo es el gesto, como manda el plano: conteo con PAD
/// NUMÉRICO EMPOTRADO (sin teclado del sistema tapando la
/// hoja) y CONFIRMACIÓN POR DESLIZAMIENTO (el dinero crítico
/// no se confirma con un toque accidental). Desde la
/// Oleada 2 (Fase 0) ambos viven como primitivas
/// compartidas en primitivas.dart.
///
/// Nota de alcance (Oleada 2, Fase 1 — desviación 1 del
/// veredicto de Argón sobre g132dis_): la hoja es la puerta
/// ÚNICA de liquidar, con SELECTOR DE MODO superior. El modo
/// «Entrega anticipada C1» (registrarEntregaEfectivo, op
/// liquidar_entrega_efectivo) registra el efectivo recibido
/// en mano contra el LIBRO de entregas; el modo «Liquidación
/// de cierre» es la liquidación canónica de arriba. Las dos
/// operaciones NO se funden: cada modo ejecuta la suya, con
/// sus guardas, compartiendo solo el gesto (pad + deslizar).
/// Con esta puerta, ArqueoEntregaScreen quedó sin llamadores
/// y se retiró (panel_resto_caja.dart conserva solo la
/// función de datos completarPendientesArqueoC1, con su test).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../bloque2_resto.dart';
import '../caja_reglas.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'hoja_accion.dart';
import 'hoja_liquidar.dart';
import 'recogida.dart';
import 'skeleton.dart';
import 'primitivas.dart';

// Las primitivas compartidas viven en primitivas.dart
// desde la Oleada 2 (Fase 0); este re-export conserva
// los llamadores históricos de la hoja.
export 'primitivas.dart' show PadNumerico, DeslizarConfirmar;

/// Muestra la hoja única de Liquidar Arqueo para un
/// entrenador y devuelve el [ResultadoLiquidacion] (o null
/// si se cerró sin liquidar).
/// El modo de la puerta única: qué operación ejecuta la
/// hoja al deslizar. Cada modo corre SU operación contable
/// (sin fundir mutaciones; ver la nota de alcance arriba).
enum ModoHojaArqueo { cierre, entregaC1 }

/// Lo que la hoja devuelve al cerrarse con éxito. En modo
/// cierre trae la liquidación (con su liqId para el
/// Deshacer); en modo C1 trae el op_uuid de la entrega
/// registrada, que no tiene deshacer EN ESTA HOJA: su
/// anulación vive en «Pendiente a recoger» (1.37 H4-B1,
/// op anular_entrega_efectivo).
typedef ResultadoHojaArqueo = ({
  ModoHojaArqueo modo,
  ResultadoLiquidacion? liquidacion,
  String? entregaUuid,
  double entregado,
  String moneda,
});

/// Costuras de la capa de datos de la hoja (patrón de la
/// casa: los cargadores inyectados de «Por Decidir» y el
/// PlusReportesService de panel_resto_caja). En producción
/// valen null y la hoja llama a las funciones reales; los
/// tests de widget inyectan falsas porque bajo FakeAsync las
/// lecturas FFI de LocalDb no resuelven (límite probado del
/// banco de widgets, 2026-10-31). Los efectos reales de cada
/// operación los cubren sus tests unitarios.
typedef PendienteArqueoFn = Future<({double cup, double usd})>
    Function(int telegramId);
// 1.39 (Argón H-07): el delta del libro se lee POR
// MONEDA, como los ids del arqueo — el modo C1 también
// registra recogidas en USD y su esperado es el
// pendiente USD (pendienteEntregaUsd, que ya resta el
// libro USD), no el CUP disfrazado.
typedef PendienteDeltaC1Fn = Future<double> Function(
    int telegramId, String moneda);
typedef IdsPendienteArqueoFn = Future<Map<String, List<int>>>
    Function(int telegramId, String moneda);
typedef CrearLiquidacionFn = Future<String> Function({
  required int entrenadorTelegramId,
  required String entrenadorNombre,
  required double montoEsperado,
  required double montoEntregado,
  required Map<String, List<int>> opIds,
  required String moneda,
  String? nota,
  bool abrirExpediente,
  String? explicacionExpediente,
});
typedef RegistrarEntregaFn = Future<String> Function({
  required int entrenadorTelegramId,
  required double montoEntregado,
  required int autorDuenoId,
  // Recogida sin pendiente (campo 2026-11-20): el modo
  // C1 de esta hoja registra con la marca anticipada —
  // el monto puede superar el pendiente del libro o
  // partir de cero. La falsa de los tests la acepta y la
  // registra para poder afirmarla.
  bool permitirAnticipada,
  // 1.39 (Argón H-07): la moneda de la recogida —
  // registrarEntregaEfectivo la acepta desde la 1.38 y
  // esta hoja era la única puerta que no la pasaba.
  String moneda,
});
/// 1.39 (Argón M3B-03): la cifra ACTUAL de «Recogido sin
/// aplicar» del entrenador (por moneda), para pintarla en
/// la hoja — la hoja nombraba el concepto en prospectiva
/// pero no decía cuánto hay ahora. Costura opcional como
/// las demás: sin ella, la hoja lee los mapas reales en
/// una carga aparte que NO bloquea la apertura (bajo
/// FakeAsync las lecturas FFI no resuelven y la hoja no
/// puede esperarlas para nacer).
typedef RecogidoSinAplicarFn = Future<({double cup, double usd})>
    Function(int telegramId);

Future<ResultadoHojaArqueo?> mostrarHojaLiquidarArqueo(
  BuildContext context, {
  required int telegramId,
  required String nombre,
  PendienteArqueoFn? pendienteArqueoFn,
  PendienteDeltaC1Fn? pendienteDeltaC1Fn,
  IdsPendienteArqueoFn? idsPendienteArqueoFn,
  CrearLiquidacionFn? crearLiquidacionFn,
  RegistrarEntregaFn? registrarEntregaFn,
  RecogidoSinAplicarFn? recogidoSinAplicarFn,
}) {
  // DIN2-1-18 (1.49): la guarda isOwner en ESTA puerta
  // se probó y se retiró el mismo día: las costuras de
  // la hoja (tests y llamadores) la montan sin sesión
  // de Supabase y la guarda la dejaba muerta; la
  // barrera real sigue en el motor (crearLiquidacion
  // y registrarEntregaEfectivo exigen isOwner +
  // CAMPO-15). El Detalle sí lleva su guarda (arqueo).
  return showModalBottomSheet<ResultadoHojaArqueo>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    // DIN-A-07 (1.48): el arrastre de descarte llama a
    // Navigator.pop SIN pasar por PopScope, así que no se
    // puede bloquear solo «mientras registra» desde
    // dentro: el arrastre queda desactivado siempre y la
    // hoja se descarta por barrera, atrás o la X — las
    // tres vías SÍ pasan por maybePop y el PopScope de la
    // hoja las bloquea durante el registro.
    enableDrag: false,
    builder: (_) => HojaLiquidarArqueo(
      telegramId: telegramId,
      nombre: nombre,
      pendienteArqueoFn: pendienteArqueoFn,
      pendienteDeltaC1Fn: pendienteDeltaC1Fn,
      idsPendienteArqueoFn: idsPendienteArqueoFn,
      crearLiquidacionFn: crearLiquidacionFn,
      registrarEntregaFn: registrarEntregaFn,
      recogidoSinAplicarFn: recogidoSinAplicarFn,
    ),
  );
}

class HojaLiquidarArqueo extends StatefulWidget {
  final int telegramId;
  final String nombre;
  final PendienteArqueoFn? pendienteArqueoFn;
  final PendienteDeltaC1Fn? pendienteDeltaC1Fn;
  final IdsPendienteArqueoFn? idsPendienteArqueoFn;
  final CrearLiquidacionFn? crearLiquidacionFn;
  final RegistrarEntregaFn? registrarEntregaFn;
  final RecogidoSinAplicarFn? recogidoSinAplicarFn;

  const HojaLiquidarArqueo({
    super.key,
    required this.telegramId,
    required this.nombre,
    this.pendienteArqueoFn,
    this.pendienteDeltaC1Fn,
    this.idsPendienteArqueoFn,
    this.crearLiquidacionFn,
    this.registrarEntregaFn,
    this.recogidoSinAplicarFn,
  });

  @override
  State<HojaLiquidarArqueo> createState() => _HojaLiquidarArqueoState();
}

class _HojaLiquidarArqueoState extends State<HojaLiquidarArqueo> {
  ModoHojaArqueo _modo = ModoHojaArqueo.cierre;
  bool _cargaInicial = true;
  bool _cargando = true;
  // 1.36 H-C2 (136-650): el fallo de carga se ve y se
  // reintenta (antes la hoja nacía con expectativa 0).
  bool _errorCarga = false;

  // Resolvedores de la costura: la falsa inyectada o la real.
  Future<({double cup, double usd})> _pendArqueo() =>
      widget.pendienteArqueoFn?.call(widget.telegramId) ??
      pendienteArqueo(widget.telegramId);
  // 1.39 (Argón H-07): el delta del libro POR MONEDA —
  // en USD es pendienteEntregaUsd (el espejo exacto del
  // CUP: ventas USD menos la contribución del libro
  // USD, con su arrastre); en CUP, el de siempre.
  Future<double> _pendDeltaC1(String moneda) =>
      widget.pendienteDeltaC1Fn?.call(widget.telegramId, moneda) ??
      (moneda == 'USD'
          ? pendienteEntregaUsd(widget.telegramId)
          : pendienteDeltaC1(widget.telegramId));
  Future<Map<String, List<int>>> _idsPendiente() =>
      widget.idsPendienteArqueoFn?.call(widget.telegramId, _moneda) ??
      idsPendienteArqueo(widget.telegramId, moneda: _moneda);
  Future<String> _crearLiquidacion({
    required double montoEsperado,
    required double montoEntregado,
    required Map<String, List<int>> opIds,
    required String? nota,
    bool abrirExpediente = false,
    String? explicacionExpediente,
  }) {
    final fn = widget.crearLiquidacionFn ?? crearLiquidacion;
    return fn(
      entrenadorTelegramId: widget.telegramId,
      entrenadorNombre: widget.nombre,
      montoEsperado: montoEsperado,
      montoEntregado: montoEntregado,
      opIds: opIds,
      moneda: _moneda,
      nota: nota,
      abrirExpediente: abrirExpediente,
      explicacionExpediente: explicacionExpediente,
    );
  }

  Future<String> _registrarEntrega(double montoEntregado) {
    final fn = widget.registrarEntregaFn ?? registrarEntregaEfectivo;
    return fn(
      entrenadorTelegramId: widget.telegramId,
      montoEntregado: montoEntregado,
      autorDuenoId: AuthService().telegramId ?? 0,
      // El modo C1 ES la recogida en mano contra el libro:
      // su caso central (H4) es el dinero que llega ANTES
      // de los pagos. Sin la marca, el libro rechazaba
      // todo monto por encima del pendiente vigente y,
      // con pendiente cero, esta hoja no podía registrar
      // nada (campo 2026-11-20). El libro recalcula la
      // marca contra el pendiente fresco al registrar.
      permitirAnticipada: true,
      // 1.39 (Argón H-07): la moneda elegida en el modo
      // C1 viaja a la op — la fila del libro nace en su
      // moneda, como en las demás puertas de recogida.
      moneda: _monedaC1,
    );
  }
  bool _liquidando = false;
  // 1.50 A7e-14: éxito CONTROLADO del deslizador, como
  // en la hoja de liquidar simple.
  bool? _exitoLiquidar;
  // X4-01 (Y4): la pregunta del expediente de la puerta
  // vieja (arqueo.dart) vive también aquí: el parcial es
  // arrastre normal y el expediente SOLO nace si el dueño
  // marca la casilla (con su explicación opcional).
  bool _abrirExp = false;
  final _expCtrl = TextEditingController();
  double _cup = 0;
  double _usd = 0;
  double _deltaC1 = 0;
  // 1.39 (Argón H-07): el delta del libro en USD y la
  // moneda elegida del modo C1 (la del cierre es
  // _moneda; cada modo conserva la suya).
  double _deltaC1Usd = 0;
  // 1.39 (Argón M3B-03): la cifra actual de «Recogido
  // sin aplicar» del entrenador, por moneda (carga
  // aparte vía _cargarSinAplicar: no bloquea la hoja).
  double _sinAplicarCup = 0;
  double _sinAplicarUsd = 0;
  // 1.50 (A5c-10): la lectura de «recogido sin aplicar»
  // falló: no se pinta su ausencia como verificada.
  bool _falloSinAplicar = false;
  String _moneda = 'CUP';
  String _monedaC1 = 'CUP';
  String _contado = '';
  // F2C-04 (1.48): lo contado se conserva por moneda.
  final Map<String, String> _contadoPorMoneda = {};
  // DIN2-1-07 (1.49): el selector de moneda del CIERRE
  // también conserva lo contado por moneda (antes solo el
  // C1 lo hacía): contar parcial, mirar la otra moneda y
  // volver renacía el campo en el esperado entero con
  // diferencia cero, y deslizar por hábito liquidaba el
  // total sin haber contado lo que faltaba.
  final Map<String, String> _contadoCierrePorMoneda = {};

  /// El esperado del MODO activo: en cierre manda la
  /// moneda elegida (CUP/USD del arqueo); en C1 manda el
  /// delta del libro de entregas EN SU MONEDA (1.39
  /// H-07: antes el C1 era siempre CUP y la recogida USD
  /// no podía entrar por esta pestaña).
  double get _esperado => _modo == ModoHojaArqueo.entregaC1
      ? (_monedaC1 == 'USD' ? _deltaC1Usd : _deltaC1)
      : (_moneda == 'USD' ? _usd : _cup);
  // 1.36 H-C2 (136-648): la coma decimal se normaliza
  // antes de parsear, como en las hojas hermanas (un
  // «1,5» pegado/tecleado se leía null y bloqueaba).
  double? get _contadoNum => _contado.isEmpty
      ? null
      : parsearMontoTecleado(_contado);

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _expCtrl.dispose();
    super.dispose();
  }

  // 1.49 (A5c-07): el formato compartido de caja_reglas.
  String _fmt(double v) => fmtMontoTecleado(v);

  Future<void> _cargar() async {
    // DIN-A-08 (1.48, origen DIN-8-04): TODA recarga entra
    // en estado de carga, no solo la inicial — mientras se
    // lee, el cuerpo es el esqueleto (pad y selectores
    // fuera de pantalla, no una foto vieja editable) y el
    // conteo tecleado se CONSERVA: la recarga no lo
    // sobrescribe en silencio con el esperado nuevo.
    // 1.50 (A5c-17): tras un primer FALLO, _cargaInicial
    // seguía en true (solo baja en el éxito) y el reintento
    // se clasificaba como carga inicial: no ponía
    // _cargando y la hoja enseñaba el formulario en 0,
    // interactivo, mientras recargaba. Un reintento tras
    // error ES recarga.
    final esRecarga = !_cargaInicial || _errorCarga;
    final contadoPrevio = _contado;
    // 20×20 T5 · S06-39: las monedas vigentes ANTES de la
    // recarga — si la recarga las auto-cambia, lo tecleado
    // no puede cruzar de moneda.
    final monedaPrevia = _moneda;
    final monedaC1Previa = _monedaC1;
    if (mounted) {
      setState(() {
        _errorCarga = false;
        if (esRecarga) _cargando = true;
      });
    }
    try {
      final pend = await _pendArqueo();
      // El delta C1 se lee SIEMPRE: el selector de modo
      // necesita saber si el libro de entregas tiene algo
      // que registrar (y arrancar en C1 si el arqueo está a 0
      // pero el libro no).
      // 1.39 (Argón H-07): se leen las DOS monedas del
      // libro — el selector del modo C1 cambia entre
      // ellas sin volver a leer.
      final delta = await _pendDeltaC1('CUP');
      final deltaUsd = await _pendDeltaC1('USD');
      if (!mounted) return;
      setState(() {
        _cup = pend.cup;
        _usd = pend.usd;
        _deltaC1 = delta;
        _deltaC1Usd = deltaUsd;
        if (_moneda == 'CUP' && _cup <= 0 && _usd > 0) _moneda = 'USD';
        if (_moneda == 'USD' && _usd <= 0) _moneda = 'CUP';
        // DIN-A-01 (1.48, nota DIN-8): el mismo autoajuste
        // para la moneda del modo C1 — el libro solo-USD
        // abre su selector en USD, no en un CUP vacío (la
        // mitad amable de DIN-1-02 en esta superficie).
        if (_monedaC1 == 'CUP' && _deltaC1 <= 0 && _deltaC1Usd > 0) {
          _monedaC1 = 'USD';
        }
        if (_monedaC1 == 'USD' && _deltaC1Usd <= 0) _monedaC1 = 'CUP';
        // Sin nada que cerrar (arqueo y libro en cero), el
        // único modo que puede registrar algo es el C1
        // (recogida anticipada): la hoja abre en él en vez
        // de nacer muerta en Cierre (campo 2026-11-20).
        if (_cargaInicial && _cup <= 0 && _usd <= 0) {
          _modo = ModoHojaArqueo.entregaC1;
        }
        _cargaInicial = false;
        if (!esRecarga) {
          // 20×20 T5 · S06-38: el contado NUNCA nace
          // sembrado con el esperado (decisión del grupo:
          // «nunca sembrar el total como contado») — antes
          // la carga inicial lo sembraba (DIN-A-08 lo había
          // limitado a la inicial) y deslizar liquidaba el
          // total sin haber contado un billete.
          _contado = '';
        } else if (_modo == ModoHojaArqueo.entregaC1 &&
            _monedaC1 != monedaC1Previa) {
          // 20×20 T5 · S06-39: la recarga auto-cambió la
          // moneda del libro: lo tecleado era de la moneda
          // anterior — se guarda en SU mapa y el campo nace
          // de lo tecleado en la moneda nueva (o vacío),
          // nunca el texto cruzado de moneda.
          _contadoPorMoneda[monedaC1Previa] = contadoPrevio;
          _contado = _contadoPorMoneda[_monedaC1] ?? '';
        } else if (_modo != ModoHojaArqueo.entregaC1 &&
            _moneda != monedaPrevia) {
          // S06-39: ídem para la moneda del cierre.
          _contadoCierrePorMoneda[monedaPrevia] = contadoPrevio;
          _contado = _contadoCierrePorMoneda[_moneda] ?? '';
        } else {
          // DIN-A-08: en recarga sin cambio de moneda manda
          // lo tecleado (la diferencia se repinta contra el
          // esperado nuevo).
          _contado = contadoPrevio;
        }
        // 20×20 T5 · S06-40: la recarga mueve el esperado;
        // la limpieza del expediente (que vivía solo al
        // teclear) se aplica también aquí, para que una
        // explicación armada no sobreviva a una diferencia
        // que la recarga ya extinguió.
        _limpiarExpedienteSiSinDiferencia();
        _cargando = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _cargando = false;
          _errorCarga = true;
        });
      }
    }
    // 1.39 (Argón M3B-03): la cifra de «Recogido sin
    // aplicar» llega en su propia carga, sin bloquear.
    unawaited(_cargarSinAplicar());
  }

  /// 1.39 (Argón M3B-03): resuelve la costura o lee los
  /// mapas reales de «Recogido sin aplicar» y deja la
  /// cifra del entrenador en el estado. Un fallo aquí no
  /// tumba la hoja: la línea simplemente no nace.
  Future<void> _cargarSinAplicar() async {
    try {
      final fn = widget.recogidoSinAplicarFn;
      ({double cup, double usd}) r;
      if (fn != null) {
        r = await fn(widget.telegramId);
      } else {
        // 1.49 (A5c-05): la lectura compartida del par de
        // mapas (la costura de tests de arriba se conserva).
        r = await recogidoSinAplicarDe(widget.telegramId);
      }
      if (mounted) {
        setState(() {
          _sinAplicarCup = r.cup;
          _sinAplicarUsd = r.usd;
          _falloSinAplicar = false;
        });
      }
    } catch (e) {
      AppLog.error('ui', 'hoja_arqueo_sin_aplicar_fallo', d: '$e');
      if (mounted) setState(() => _falloSinAplicar = true);
    }
  }

  /// Cambiar de modo conserva lo contado de cada modo en
  /// su mapa por moneda (DIN2-1-07) y restaura el del modo
  /// nuevo; si ese modo+moneda nunca se tecleó, el campo
  /// nace VACÍO (20×20 T5 · S06-38: nunca sembrar el total
  /// como contado).
  void _cambiarModo(ModoHojaArqueo modo) {
    if (modo == _modo || _liquidando) return;
    setState(() {
      if (_modo == ModoHojaArqueo.entregaC1) {
        _contadoPorMoneda[_monedaC1] = _contado;
      } else {
        _contadoCierrePorMoneda[_moneda] = _contado;
      }
      _modo = modo;
      final guardado = _modo == ModoHojaArqueo.entregaC1
          ? _contadoPorMoneda[_monedaC1]
          : _contadoCierrePorMoneda[_moneda];
      _contado = guardado ?? '';
      // 1.38 (ARGON-137 B4): el expediente era de la
      // diferencia del modo anterior; no viaja.
      _abrirExp = false;
      _expCtrl.clear();
    });
  }

  /// 1.38 (ARGON-137 B4): al teclear el contado, si la
  /// diferencia deja de existir (monto exacto), la marca
  /// de expediente y su explicación se reinician: la
  /// casilla desaparece de pantalla y su estado no puede
  /// quedar armado en silencio para el envío.
  void _alCambiarContado(String v) {
    setState(() {
      _contado = v;
      _limpiarExpedienteSiSinDiferencia();
    });
  }

  /// DIN2-1-19 (1.49): la marca se limpia en TODA
  /// transición a «sin diferencia» — exacto, exceso
  /// o conteo vacío/ilegible — no solo en el exacto:
  /// la explicación vieja no puede quedar armada
  /// para un faltante distinto (el re-juicio del
  /// envío en _liquidar sigue mandando). 20×20 T5 ·
  /// S06-40: la comparten el tecleo y la recarga (que
  /// mueve el esperado sin pasar por el tecleo).
  void _limpiarExpedienteSiSinDiferencia() {
    final n = _contadoNum;
    if (_abrirExp && (n == null || _esperado - n <= 0.01)) {
      _abrirExp = false;
      _expCtrl.clear();
    }
  }

  /// MODO C1: registrar el efectivo entregado en mano contra
  /// el LIBRO de entregas (registrarEntregaEfectivo). No crea
  /// la liquidación de cierre ni abre expediente: el resto
  /// simplemente sigue pendiente en el libro. CON anticipada
  /// (diseño H4 de Jc): el monto puede superar el pendiente
  /// vigente — o partir de pendiente cero — y el exceso
  /// queda como «Recogido sin aplicar» hasta que el
  /// entrenador sincronice sus pagos. Hasta el campo del
  /// 2026-11-20 esta hoja rechazaba ese exceso («la
  /// anticipada vive en otra puerta») y con pendiente cero
  /// el deslizar nacía deshabilitado: en la pestaña Caja
  /// era la única puerta y la recogida adelantada no se
  /// podía registrar.
  Future<void> _registrarEntregaC1() async {
    if (_liquidando) return;
    final entregado = _contadoNum;
    if (entregado == null || !entregado.isFinite || entregado <= 0) {
      mostrarSnack(context, 'Escribe un monto válido.',
          significado: SignificadoChip.error);
      return;
    }
    setState(() => _liquidando = true);
    try {
      // Re-lectura en fresco del pendiente del libro: el
      // monto tecleado es el efectivo físico en mano y NO
      // depende de la foto — el libro recalcula la marca
      // anticipada contra el pendiente fresco al registrar
      // y el servidor valida lo mismo. La cifra fresca solo
      // refresca lo que la hoja enseña detrás; no aborta ni
      // topa el registro (ese tope era el bloqueo de campo).
      // 1.39 (Argón H-07): la re-lectura fresca es del
      // delta DE LA MONEDA ELEGIDA y refresca su estado.
      final fresco = await _pendDeltaC1(_monedaC1);
      if (!mounted) return;
      if (_monedaC1 == 'USD') {
        if ((fresco - _deltaC1Usd).abs() > 0.01) {
          setState(() => _deltaC1Usd = fresco);
        }
      } else if ((fresco - _deltaC1).abs() > 0.01) {
        setState(() => _deltaC1 = fresco);
      }
      // DIN2-1-06 (1.49, MATIZADA): el exceso sobre el
      // pendiente ES diseño (recogida anticipada H4) y se
      // sigue aceptando; lo que faltaba era una confirmación
      // ESPECÍFICA cuando el monto supera el delta fresco del
      // libro: un cero de más al teclear (5.000 → 50.000)
      // netea cobros futuros que nunca entraron en billetes y
      // se deslizaba igual que una anticipada legítima. La
      // confirmación nombra el exceso y su destino (recogido
      // sin aplicar) para que el tecleo se revise.
      if (entregado - fresco > 0.01) {
        final exceso = entregado - fresco;
        final okAnticipada = await DialogoApp.confirmar(
          context,
          titulo: 'Recogida anticipada',
          mensaje: 'Vas a registrar ${_fmt(entregado)} $_monedaC1 '
              'pero el pendiente del libro es ${_fmt(fresco)} '
              '$_monedaC1.\n\nEl exceso de ${_fmt(exceso)} '
              '$_monedaC1 quedará como recogido sin aplicar y '
              'neteará cobros futuros del entrenador.\n\n'
              'Revisa la cifra: si es la que tienes en mano, '
              'confirma.',
          aceptar: 'Sí, es anticipada',
          icono: Icons.warning_amber_rounded,
        );
        if (!okAnticipada) {
          if (mounted) {
            setState(() {
              _liquidando = false;
              // 1.50 A7e-14: aborto — carril rearmado.
              _exitoLiquidar = false;
            });
          }
          return;
        }
        if (!mounted) return;
        // 20×20 T5 · S06-43: aceptado el diálogo de exceso,
        // se RELEE el pendiente del libro antes de
        // registrar (decisión del grupo): si cambió
        // mientras el dueño decidía, el exceso confirmado
        // ya no es el real — se actualiza la hoja y se
        // confirma de nuevo, no se registra contra la
        // foto del diálogo.
        final frescoTrasDialogo = await _pendDeltaC1(_monedaC1);
        if (!mounted) return;
        if ((frescoTrasDialogo - fresco).abs() > 0.01) {
          setState(() {
            if (_monedaC1 == 'USD') {
              _deltaC1Usd = frescoTrasDialogo;
            } else {
              _deltaC1 = frescoTrasDialogo;
            }
            _liquidando = false;
            _exitoLiquidar = false;
          });
          mostrarSnack(context,
              'El pendiente del libro cambió mientras '
              'confirmabas: ahora es ${_fmt(frescoTrasDialogo)} '
              '$_monedaC1. Revisa la cifra y confirma de nuevo.',
              significado: SignificadoChip.alerta);
          return;
        }
      }
      // DIN2-1-02 (1.49, con causa): el reintento tras
      // muerte del proceso NO se deduplica en esta
      // hoja — una consulta bloqueante a la cola aquí
      // cuelga bajo FakeAsync (la propia hoja documenta
      // que las lecturas FFI no resuelven en ese
      // entorno) y en el servicio rompería la
      // semántica R4 (la segunda llamada concurrente
      // debe fallar «supera el pendiente»). Quedan: el
      // sello persistente de la fila del libro (el
      // pendiente ya reducido y visible al re-teclear),
      // la deduplicación del servidor por op_uuid
      // (verificada en la 1.48) y la consulta
      // entregaC1EnColaIdentica como costura lista
      // para cuando exista intent_uuid de servidor.
      final uuid = await _registrarEntrega(entregado);
      if (!mounted) return;
      // 1.50 A7e-14: la entrega ya existe — éxito controlado.
      setState(() => _exitoLiquidar = true);
      Navigator.of(context).pop<ResultadoHojaArqueo>((
        modo: ModoHojaArqueo.entregaC1,
        liquidacion: null,
        entregaUuid: uuid,
        entregado: entregado,
        // 1.39 (Argón H-07): el resultado declara la
        // moneda real de la recogida (antes decía CUP
        // siempre, también mintiendo al llamador).
        moneda: _monedaC1,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _liquidando = false;
        // 1.50 A7e-14: sin éxito — carril rearmado.
        _exitoLiquidar = false;
      });
      mostrarSnack(context, mensajeErrorAmable(e),
          significado: SignificadoChip.error);
    }
  }

  Future<void> _liquidar() async {
    if (_liquidando) return;
    final entregado = _contadoNum;
    if (entregado == null || !entregado.isFinite || entregado < 0) {
      mostrarSnack(context, 'Escribe un monto válido.',
          significado: SignificadoChip.error);
      return;
    }
    final esperado = _esperado;
    if (esperado <= 0) {
      mostrarSnack(context,
          'No hay pendiente confirmado en $_moneda.',
          significado: SignificadoChip.alerta);
      return;
    }
    // P-GES-19 + titular nº 12 (1.48): entregado CERO con
    // pendiente positivo es IMPOSIBLE — se bloquea aquí, antes
    // de encolar (la regla vive en caja_reglas.dart).
    final motivoInvalido = motivoEntregadoInvalido(
        entregado: entregado, esperado: esperado);
    if (motivoInvalido != null) {
      mostrarSnack(context, motivoInvalido,
          significado: SignificadoChip.error);
      return;
    }
    setState(() => _liquidando = true);
    try {
      // Reverificación (patrón Arqueo, D2-04): si el
      // pendiente cambió con la hoja abierta, no se encola
      // sobre la foto vieja.
      final fresco = await _pendArqueo();
      final esperadoFresco = _moneda == 'USD' ? fresco.usd : fresco.cup;
      if (!mounted) return;
      if ((esperadoFresco - esperado).abs() > 0.01) {
        mostrarSnack(context,
            'El pendiente cambió: era ${fmtMonto(esperado)} '
            '$_moneda y ahora es ${fmtMonto(esperadoFresco)} '
            '$_moneda. Revisa la cifra y confirma de nuevo.',
            significado: SignificadoChip.alerta);
        await _cargar();
        return;
      }
      final opIds = await _idsPendiente();
      final resumen = resumenLiquidacionTexto(
        nombre: widget.nombre,
        fecha: ahoraHabana(),
        moneda: _moneda,
        esperado: esperado,
        entregado: entregado,
        opIds: opIds,
        nota: null,
      );
      // 1.38 (ARGON-137 B4): el expediente solo existe si
      // AHORA hay diferencia real. Aunque algún camino de
      // estado dejara la marca armada (la casilla se
      // reinicia al pasar a exacto y al cambiar de moneda),
      // el envío se juzga contra la diferencia del momento:
      // nunca sale abrirExpediente con monto exacto ni con
      // la explicación de otra diferencia.
      final diferenciaEnvio = esperado - entregado;
      final abrirExp = _abrirExp && diferenciaEnvio > 0.01;
      final liqId = await _crearLiquidacion(
        montoEsperado: esperado,
        montoEntregado: entregado,
        opIds: opIds,
        nota: 'Liquidación de arqueo (Mostrador)',
        // X4-01: la marca viaja SOLO si el dueño la pidió
        // en la casilla (el parcial por sí solo es arrastre,
        // no diferencia: 137-09).
        abrirExpediente: abrirExp,
        explicacionExpediente: abrirExp ? _expCtrl.text : null,
      );
      // DIN2-1-16 (1.49): el resumen se PERSISTE con la
      // misma clave que usa el Detalle
      // (resumen_liq_<entrenador>_<moneda>) antes del
      // pop — antes solo viajaba en el resultado y, si
      // el proceso moría antes del pop, se perdía y el
      // Detalle enseñaba la liquidación en cola sin
      // recibo para enviar/copiar.
      try {
        await LocalDb.instance.setMeta(
            'resumen_liq_${widget.telegramId}_$_moneda', resumen);
      } catch (e) {
        // 1.50 (A5c-24): ver el gemelo en el Detalle de
        // arqueo — el resumen que no se persiste se
        // registra, no se traga.
        AppLog.error('ui', 'resumen_liq_persistir_fallo',
            d: '$e');
      }
      if (!mounted) return;
      // 1.50 A7e-14: la liquidación ya existe — éxito
      // controlado antes de salir.
      setState(() => _exitoLiquidar = true);
      Navigator.of(context).pop<ResultadoHojaArqueo>((
        modo: ModoHojaArqueo.cierre,
        liquidacion: (
          liqId: liqId,
          moneda: _moneda,
          esperado: esperado,
          entregado: entregado,
          opIds: opIds,
          resumen: resumen,
        ),
        entregaUuid: null,
        entregado: entregado,
        moneda: _moneda,
      ));
    } catch (e) {
      if (mounted) {
        // 1.50 A7e-14: sin éxito — carril rearmado.
        setState(() => _exitoLiquidar = false);
        mostrarSnack(context,
            '$e'.contains('en cola de sincronización')
                ? '$e'.replaceFirst('Exception: ', '')
                : 'No se pudo liquidar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _liquidando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contado = _contadoNum;
    final diferencia =
        contado == null ? null : _esperado - contado;
    final esC1 = _modo == ModoHojaArqueo.entregaC1;
    // 1.39 (Argón H-07): en C1 la moneda vista es la
    // elegida en ESE modo (antes, fija en CUP).
    final monedaVista = esC1 ? _monedaC1 : _moneda;
    // Cierre: como siempre — nada que liquidar con
    // esperado 0 y nunca por encima de lo esperado.
    // C1: basta un monto positivo; el pendiente puede ser
    // cero o menor que lo entregado (recogida anticipada,
    // campo 2026-11-20).
    final valido = !_cargando &&
        contado != null &&
        (esC1
            ? contado > 0
            : contado >= 0 &&
                _esperado > 0 &&
                contado - _esperado <= 0.01);
    // DIN-A-07 (1.48, origen DIN-8-03): con un registro en
    // curso la hoja NO se descarta — barrera, atrás y la X
    // pasan por maybePop y este PopScope los bloquea; el
    // arrastre ya nace desactivado en mostrarHojaLiquidar
    // Arqueo. Sin esto, descartar la hoja durante el
    // registro perdía el resultado de una operación YA
    // creada (el llamador recibía null = «cerró sin
    // liquidar») y, en modo C1 — sin guarda de cola en el
    // motor — la misma recogida podía registrarse dos
    // veces. Al completar, el propio flujo hace pop con el
    // resultado: se entrega aunque el gesto llegara antes.
    return PopScope(
      canPop: !_liquidando,
      child: HojaAccion(
      titulo: 'Liquidar Arqueo · ${widget.nombre}',
      icono: Icons.account_balance_wallet_rounded,
      cuerpo: _cargando
          // 1.36 H-B2 (136-647): esqueleto, no spinner suelto.
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonTarjeta(),
            )
          : _errorCarga
              // 1.36 H-C2 (136-650): error visible con
              // reintento, no expectativa 0 engañosa.
              ? EstadoError(
                  titulo: 'No se pudo cargar el arqueo',
                  detalle:
                      'Los saldos de este entrenador no se pudieron leer.',
                  onReintentar: _cargar,
                )
              : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Selector de MODO de la puerta única: cada
                // modo ejecuta su operación, sin fundirlas.
                SegmentedButton<ModoHojaArqueo>(
                  // 136-647: sin check.
                  showSelectedIcon: false,
                  segments: const [
                    // 1.36 H-C2 (136-649): etiquetas cortas —
                    // las completas desbordaban en pantallas
                    // estrechas con texto grande.
                    ButtonSegment(
                      value: ModoHojaArqueo.cierre,
                      label: Text('Cierre'),
                    ),
                    ButtonSegment(
                      value: ModoHojaArqueo.entregaC1,
                      label: Text('Entrega C1'),
                    ),
                  ],
                  selected: {_modo},
                  onSelectionChanged: (s) => _cambiarModo(s.first),
                ),
                const SizedBox(height: AppEspacio.md),
                // 1.36 H-B2 (136-647): el cuerpo propio de
                // cada modo cruza al cambiar el selector.
                AnimatedSwitcher(
                  duration: AppMovimiento.media,
                  child: KeyedSubtree(
                    key: ValueKey(_modo),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                // 20×20 T2 · S06-45: como en la hoja de
                // liquidar (S06-33), el selector de Cierre
                // solo nace si ambas monedas tienen
                // pendiente; el de C1 NO se toca (H-07: la
                // anticipada USD nace de pendiente cero).
                if (!esC1 && _cup > 0 && _usd > 0)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'CUP', label: Text('CUP')),
                        ButtonSegment(value: 'USD', label: Text('USD')),
                      ],
                      selected: {_moneda},
                      onSelectionChanged: (s) {
                        // 20×20 T5 · S06-42: con la liquidación
                        // en vuelo, la moneda NO cambia — el
                        // cierre lee _moneda tras los await y
                        // el resultado saldría con la moneda
                        // equivocada (el modo ya se guardaba
                        // en _cambiarModo; las monedas no).
                        if (_liquidando) return;
                        setState(() {
                          // DIN2-1-07 (1.49): lo contado se
                          // conserva por moneda también en
                          // Cierre, como ya hacía el C1
                          // (F2C-04): mirar la otra moneda no
                          // borra el conteo parcial tecleado.
                          // S06-38: sin tecleo en la moneda
                          // nueva, el campo nace vacío.
                          _contadoCierrePorMoneda[_moneda] = _contado;
                          _moneda = s.first;
                          _contado =
                              _contadoCierrePorMoneda[_moneda] ?? '';
                          // 1.38 (ARGON-137 B4): la
                          // diferencia cambia de moneda; el
                          // expediente marcado no viaja.
                          _abrirExp = false;
                          _expCtrl.clear();
                        });
                      },
                    ),
                  ),
                // 1.39 (Argón H-07): el modo C1 también
                // elige moneda — SIEMPRE visible, también
                // con el libro en cero: la recogida
                // anticipada USD nace de pendiente cero,
                // como en el diálogo de recogida. Cambiar
                // conserva lo contado por moneda; sin tecleo
                // en la moneda nueva, el campo nace vacío
                // (20×20 T5 · S06-38, como en Cierre).
                if (esC1)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'CUP', label: Text('CUP')),
                        ButtonSegment(value: 'USD', label: Text('USD')),
                      ],
                      selected: {_monedaC1},
                      onSelectionChanged: (s) {
                        // S06-42: tampoco en C1 cambia la
                        // moneda con el registro en vuelo.
                        if (_liquidando) return;
                        setState(() {
                          // F2C-04 (1.48): lo contado se
                          // conserva por moneda, como en la
                          // hoja de Pendiente.
                          _contadoPorMoneda[_monedaC1] = _contado;
                          _monedaC1 = s.first;
                          _contado =
                              _contadoPorMoneda[_monedaC1] ?? '';
                        });
                      },
                    ),
                  ),
                if (esC1) ...[
                  Text(
                    'Pendiente en el libro de entregas: '
                    '${fmtMonto(_esperado)} $monedaVista',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                  // 20×20 T2 · S06-46: la explicación larga
                  // de cada modo va PLEGADA tras «Cómo
                  // funciona» — contiene las reglas del
                  // exceso/recogida (consulta ocasional), no
                  // texto permanente empujando el conteo.
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.zero,
                    title: const Text('Cómo funciona',
                        style: AppTexto.secundario),
                    children: [
                      Text(
                        _esperado > 0
                            ? 'Registra el efectivo que te entregó '
                                'en mano contra el libro de entregas. '
                                'Si supera el pendiente, el exceso '
                                'queda como recogida anticipada '
                                '(«Recogido sin aplicar») y se '
                                'descuenta solo cuando el entrenador '
                                'sincronice sus pagos. NO crea la '
                                'liquidación de cierre.'
                            : 'Este entrenador no debe nada ahora '
                                'mismo. Igual puedes registrar lo '
                                'que te entregó en mano: queda como '
                                'recogida anticipada («Recogido sin '
                                'aplicar») y se descuenta solo '
                                'cuando sincronice sus pagos.',
                        style: AppTexto.metadato.copyWith(
                            color:
                                AppColores.textoSecundario(context)),
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                    'Pendiente confirmado: ${fmtMonto(_esperado)} '
                    '$monedaVista',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.zero,
                    title: const Text('Cómo funciona',
                        style: AppTexto.secundario),
                    children: [
                      Text(
                        'Calculado solo sobre datos confirmados por el '
                        'servidor, con adelantos y arrastres ya neteados '
                        '(la misma cifra del Arqueo).',
                        style: AppTexto.metadato.copyWith(
                            color:
                                AppColores.textoSecundario(context)),
                      ),
                    ],
                  ),
                ],
                // 1.39 (Argón M3B-03): la cifra ACTUAL de
                // «Recogido sin aplicar» en la moneda del
                // modo — la hoja nombraba el concepto en
                // prospectiva («queda como recogida
                // anticipada…») pero no decía cuánto hay
                // ahora mismo de este entrenador.
                if (_falloSinAplicar) ...[
                  const SizedBox(height: AppEspacio.xs),
                  Text(
                    'El recogido sin aplicar no se pudo leer: '
                    'la cifra puede estar incompleta.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.alerta),
                  ),
                ],
                if ((monedaVista == 'USD'
                        ? _sinAplicarUsd
                        : _sinAplicarCup) >
                    0.01) ...[
                  const SizedBox(height: AppEspacio.xs),
                  Text(
                    'Recogido sin aplicar ahora mismo: '
                    '${fmtMonto(monedaVista == 'USD' ? _sinAplicarUsd : _sinAplicarCup)} '
                    '$monedaVista. Ya está en tu mano: no '
                    'entra dos veces en este cierre.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.textoSecundario(context)),
                  ),
                ],
                const SizedBox(height: AppEspacio.md),
                Row(
                  children: [
                    Expanded(
                      // 136-647: el contado se anuncia con
                      // monto y moneda.
                      child: Semantics(
                        label: 'Contado: '
                            '${_contado.isEmpty ? 'sin importe' : '$_contado $monedaVista'}',
                        child: Text(
                          _contado.isEmpty
                              ? '— $monedaVista'
                              : '$_contado $monedaVista',
                          style:
                              AppTexto.conTabulares(AppTexto.displayPequeno),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _esperado > 0
                          ? () => _alCambiarContado(_fmt(_esperado))
                          : null,
                      child: const Text('Todo'),
                    ),
                  ],
                ),
                // 1.36 H-B2 (136-651): sin importe tecleado,
                // la hoja dice qué falta (el deslizar está
                // deshabilitado y el porqué no se adivina).
                if (contado == null)
                  Text(
                    'Teclea el importe contado con el pad.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.textoSecundario(context)),
                  ),
                // 136-647: los mensajes de diferencia entran
                // y salen con AnimatedSize, no de golpe.
                AnimatedSize(
                  duration: AppMovimiento.corta,
                  alignment: Alignment.topLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                if (diferencia != null && diferencia > 0.01)
                  Text(
                    esC1
                        ? 'Quedan ${fmtMonto(diferencia)} $monedaVista '
                            'pendientes en el libro tras esta entrega.'
                        // X4-01 + 137-09: el resto parcial es
                        // ARRASTRE (sigue pendiente y se recoge
                        // en la siguiente liquidación), NO una
                        // diferencia: la hoja ya no promete un
                        // expediente que no nace solo.
                        : 'Queda de arrastre: ${fmtMonto(diferencia)} '
                            '$monedaVista — sigue pendiente y se '
                            'recoge en la siguiente liquidación.',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.textoSecundario(context)),
                  ),
                // X4-01: la MISMA pregunta de la puerta vieja
                // (Detalle de Arqueo): el expediente solo si
                // el dueño lo marca, porque la diferencia real
                // no es el arrastre normal.
                if (!esC1 && diferencia != null && diferencia > 0.01) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _abrirExp,
                    onChanged: (v) =>
                        setState(() => _abrirExp = v ?? false),
                    title: const Text(
                        'Abrir expediente por esta diferencia',
                        style: AppTexto.cuerpo),
                    // 20×20 T2 · S06-48: la glosa de dos
                    // líneas solo se despliega al marcarlo,
                    // como en el Detalle de Arqueo (S06-30).
                    subtitle: _abrirExp
                        ? const Text(
                            'Solo si NO es el arrastre normal: queda '
                            'registrada con causa y resolución.',
                            style: AppTexto.metadato)
                        : null,
                  ),
                  if (_abrirExp)
                    TextField(
                      controller: _expCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Explicación (opcional)',
                        border: OutlineInputBorder(),
                      ),
                      maxLines: 2,
                    ),
                ],
                if (diferencia != null && diferencia < -0.01)
                  Text(
                    esC1
                        ? 'Supera el pendiente en '
                            '${fmtMonto(-diferencia)} $monedaVista: ese '
                            'exceso queda como recogido sin '
                            'aplicar y se descuenta cuando el '
                            'entrenador sincronice sus pagos.'
                        : 'Lo contado supera lo esperado: ajusta '
                            'la cifra.',
                    style: AppTexto.metadato.copyWith(
                        color: esC1
                            ? AppColores.alertaTexto(context)
                            : AppColores.error),
                  ),
                    ],
                  ),
                ),
                const SizedBox(height: AppEspacio.sm),
                PadNumerico(
                  valor: _contado,
                  onCambia: _alCambiarContado,
                ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
      // 1.39 (Argón M3B-06): con error de carga el pie
      // tampoco nace — el deslizador se pintaba (aunque
      // deshabilitado por `valido`) sobre la pantalla de
      // error, como si se pudiera liquidar sobre nada.
      pie: (_cargando || _errorCarga)
          ? null
          : DeslizarConfirmar(
              texto: esC1
                  ? 'Desliza para registrar la entrega →'
                  : 'Desliza para liquidar →',
              habilitado: valido && !_liquidando,
              // 1.50 A7e-14: éxito controlado.
              exito: _exitoLiquidar,
              onConfirmar: () =>
                  esC1 ? _registrarEntregaC1() : _liquidar(),
            ),
      ),
    );
  }
}
