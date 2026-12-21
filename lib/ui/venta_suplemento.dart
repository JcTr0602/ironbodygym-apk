// Registrar venta de suplemento (entrenadores y dueño).
//
// - Precio precargado SIEMPRE con precio_oficial (jamás ultimo_precio);
//   referencia fija "Precio oficial: X".
// - Si el precio difiere del oficial (comparación en centavos): advertencia
//   clara + confirmación explícita + nota_precio obligatoria si no es dueño.
// - Moneda CUP/USD (chips). v1.4.6: la moneda de la venta arranca
//   en la moneda del suplemento (su precio oficial está expresado
//   en ella); en USD se oculta el campo "Tasa (CUP por 1 USD)" y el
//   equivalente en CUP (pedido Jc 2026-10-16); solo aparecen si se
//   elige CUP.
// - Comprador: cliente del gym o externo.
// - Venta por el camino único registrarVentaSuplemento (transacción
//   atómica: stock JSON + op en ops_queue; nunca inserta en
//   ventas_suplementos, espejo puro por pull).
// - Si la promo "mes gratis" está activa y el comprador es cliente,
//   la confirmación avisa que se le asignará 1 mes de mensualidad.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_log.dart';
import '../errores_sync.dart';
import '../fotos.dart';

import '../localdb.dart';
import '../negocio.dart';
import '../auth.dart';
import '../permisos_entrenador.dart';
import 'permisos_ui.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import '../cliente_banco.dart';
import '../cliente_protegido.dart';

import 'app_bar.dart';
import 'componentes.dart';
import 'aviso_duplicado.dart';
import 'confirmacion_cobro.dart';
import 'tarjetas_wa.dart';
import 'suplementos.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'venta_suplemento_inscripcion.dart';
import 'widgets.dart';

class VentaSuplementoScreen extends StatefulWidget {
  final Map<String, dynamic> suplemento;

  /// 1.30 (Oleada 10, FICHA-01): comprador ya elegido al
  /// entrar (desde la ficha del cliente): la venta nace
  /// con él puesto. Null = elegir dentro, como siempre.
  final int? clienteIdInicial;
  final String? clienteNombreInicial;

  const VentaSuplementoScreen({
    super.key,
    required this.suplemento,
    this.clienteIdInicial,
    this.clienteNombreInicial,
  });

  @override
  State<VentaSuplementoScreen> createState() =>
      _VentaSuplementoScreenState();
}

/// 1.15 V1: el fiado solo existe en CUP y solo con cliente del gym.
/// El switch se muestra solo si ambas condiciones se cumplen.
bool mostrarSwitchFiadoVenta(
        {required String tipoComprador, required String moneda}) =>
    tipoComprador == 'cliente' && moneda == 'CUP';

/// 1.15 V1: al pasar a USD el fiado se apaga (un fiado en USD no
/// existe); en cualquier otro cambio se conserva el valor actual.
bool fiadoTrasCambiarMonedaVenta(
        String monedaNueva, bool esFiadoActual) =>
    monedaNueva == 'USD' ? false : esFiadoActual;

/// 1.15 V1: la promo «mes gratis» nunca se promete a un fiado:
/// ni la vista previa ni el comprobante la anuncian si la venta
/// es a fiado (el fiado no es un cobro y no genera el mes).
bool conPromoVentaSuplemento(
        {required bool promoActiva,
        required String tipoComprador,
        required bool esFiado}) =>
    promoActiva &&
    (tipoComprador == 'cliente' || tipoComprador == 'inscribir_nuevo') &&
    !esFiado;

/// P-GES-54: un precio EDITADO a mano también se convierte al
/// cambiar de moneda — conservar la cifra cruda al pasar de
/// USD a CUP cobraba 50 CUP por 50 USD. null = sin conversión
/// posible (misma moneda no convierte; sin tasa válida no se
/// inventa): el llamador avisa y no conserva la cifra. PURO.
double? precioEditadoConvertidoEntreMonedas(
  double precio, {
  required String de,
  required String a,
  required double? tasaUsd,
}) {
  if (de == a) return precio;
  if (tasaUsd == null || tasaUsd <= 0 || !tasaUsd.isFinite) {
    return null;
  }
  if (de == 'USD' && a == 'CUP') return precio * tasaUsd;
  if (de == 'CUP' && a == 'USD') return precio / tasaUsd;
  return null;
}

/// 1.15 V3: precio oficial convertido a la moneda de la venta,
/// para el camino inscripción+venta. null = referencia no
/// convertible (falta tasa válida): ese camino se BLOQUEA, no
/// se cae al crudo en silencio (un oficial CUP guardado como si
/// fuera USD falsearía el precio).
double? oficialConvertidoSuplemento(
    {required String monedaSuplemento,
    required double precioOficial,
    required String monedaVenta,
    required double? tasaUsd}) {
  if (monedaSuplemento == 'USD') {
    return precioOficialEn(monedaVenta, precioOficial, tasaUsd);
  }
  if (monedaVenta == 'CUP') return precioOficial;
  if (tasaUsd == null || tasaUsd <= 0 || !tasaUsd.isFinite) return null;
  return precioOficial / tasaUsd;
}

class _VentaSuplementoScreenState
    extends State<VentaSuplementoScreen> {
  int _cantidad = 1;
  final _precio = TextEditingController();
  final _tasa = TextEditingController();
  final _compradorNombre = TextEditingController();
  // v1.2.1: nota opcional de la venta (ej: "apartado").
  final _nota = TextEditingController();
  // v1.3.4 (B3/C-Auditoría, candado b): motivo del precio distinto al
  // oficial. Obligatorio (mín. 5 caracteres) si quien vende NO es el dueño.
  final _notaPrecio = TextEditingController();
  // DIN2-4-01 (1.49): la tasa OFICIAL (ajustes del dueño)
  // cargada al abrir — para quien no es dueño es LA tasa
  // de la venta, la tecleada no manda (ver _tasaUsd).
  double? _tasaOficial;
  // v1.4.6: la moneda inicial es la del suplemento (se asigna en
  // initState desde widget.suplemento); este valor es solo el
  // respaldo antes de initState.
  String _moneda = 'CUP';
  String _tipoComprador = 'cliente'; // cliente | externo_nombre | externo_generico | inscribir_nuevo
  int? _clienteId;
  String _clienteNombre = '';
  bool _promoActiva = false;
  bool _guardando = false;
  // 1.36 H-B3 (136-756): el stock VIGENTE vive en el State y
  // se repinta (antes el stepper y la cabecera pintaban la
  // foto del widget aunque confirmar releía el espejo: tras
  // un pull, «Quedan N» mentía). Y elegir cliente muestra
  // su espera.
  int? _stockVigenteState;
  bool _eligiendoCliente = false;
  // 20×20 T3 · m034-01: precio oficial VIGENTE adoptado en
  // la propia pantalla cuando cambia con ella abierta —
  // los getters de oficial/moneda leen primero este
  // relevo y solo si es null, la foto del widget. Antes el
  // cambio obligaba a cerrar y reabrir la venta perdiendo
  // el formulario entero.
  double? _precioOficialVigente;
  String? _monedaSupVigente;
  // (1.36 H-A2 136-754) bandera de confirmación desde el
  // PRIMER toque: cubre permiso, pre-chequeo de stock, vista
  // previa y aviso de duplicado — los awaits previos a
  // _guardando dejaban una ventana para una segunda venta.
  bool _confirmando = false;
  // v1.3.7 (Fase B §6.2): venta a fiado (solo con cliente).
  bool _esFiado = false;
  // 1.50 A8d-17: el fiado EFECTIVO — el MISMO predicado que
  // usa _confirmarFlujo. La sección de método se pintaba con
  // el flag crudo: fiado activado + comprador externo dejaba
  // la venta atrapada (sin selector de método, pero el
  // confirmar lo exigía).
  bool get _esFiadoAhora => _esFiado && _tipoComprador == 'cliente';
  // P-GES-04 (1.48): método de pago de la venta, SIN
  // preselección: obligatorio en ventas pagadas (el fiado
  // va sin método). Viaja como metodo_pago en la op.
  String? _metodoPago;

  // 1.34 Campo 2 (P-4): la miniatura de la cabecera se
  // resuelve en el State al abrir (existencia en disco +
  // caché), no dentro del build con existsSync + un
  // FutureBuilder nuevo por reconstrucción.
  File? _fotoMini;

  Future<void> _resolverFotoMini() async {
    // 1.36 H-B3 (136-755): el future nace con red — un fallo
    // de disco/caché deja el placeholder de la casa y su
    // rastro en bitácora, no un error sin capturar flotando.
    try {
      final sup = widget.suplemento;
      final fotoLocal = sup['foto_local'] as String?;
      File? f;
      if (fotoLocal != null && fotoLocal.isNotEmpty) {
        final lf = File(fotoLocal);
        if (await lf.exists()) f = lf;
      }
      f ??= await FotoCache.instance
          .obtener(sup['foto_storage'] as String?);
      if (!mounted) return;
      setState(() => _fotoMini = f);
    } catch (e) {
      AppLog.error('venta_suplemento', 'foto_mini_fallo', d: '$e');
    }
  }

  // F2B-01: mismo precio visible que la ficha (oficial → legado).
  // 20×20 T3 · m034-01: manda el vigente adoptado si lo hay.
  double get _precioOficial =>
      _precioOficialVigente ??
      precioVisibleSuplemento(widget.suplemento).precio ??
      0;

  bool get _sinPrecioVisible =>
      _precioOficialVigente == null &&
      precioVisibleSuplemento(widget.suplemento).precio == null;

  /// v1.4.6: moneda en la que está expresado el precio oficial
  /// del suplemento (fallback 'CUP').
  /// 20×20 T3 · m034-01: manda la vigente adoptada si la hay.
  String get _monedaSuplemento =>
      _monedaSupVigente ?? LocalDb.monedaDe(widget.suplemento);

  /// v1.4.6: precio oficial convertido a la moneda [m] de la venta.
  /// El oficial vive en la moneda del suplemento: si esta es USD se
  /// conserva EXACTAMENTE el comportamiento histórico (v1.2.4:
  /// [precioOficialEn], con redondeo a decenas al pasar a CUP); si
  /// es CUP, a CUP va tal cual y a USD se divide por la tasa.
  /// 1.15 V3: la conversión vive en oficialConvertidoSuplemento
  /// (testeable); este método solo la aplica al estado actual.
  double? _oficialEn(String m) => oficialConvertidoSuplemento(
        monedaSuplemento: _monedaSuplemento,
        precioOficial: _precioOficial,
        monedaVenta: m,
        tasaUsd: _tasaUsd,
      );

  /// v1.2.4: precio oficial en la moneda elegida (CUP = oficial × tasa).
  double? get _oficialEnMoneda => _oficialEn(_moneda);

  /// v1.3.4 (candado a de auditoría): la comparación se hace en centavos
  /// enteros, nunca con double directamente.
  bool get _precioDifiere {
    final p = parsearMontoTeclado(_precio.text);
    if (p == null) return false;
    final ref = _oficialEnMoneda;
    // 20×20 T5 · m033-03: sin referencia en la moneda
    // (sin oficial o sin tasa), un precio tecleado se
    // trata como DISTINTO: la nota de precio no se
    // desactiva en silencio por no tener contra qué
    // comparar.
    if (ref == null) return true;
    return precioDifiereEnCentavos(p, ref);
  }

  /// v1.2.4: al cambiar de moneda, si el precio no se tocó a mano,
  /// se rellena con el oficial convertido (evita cobrar 50 CUP por 50 USD).
  /// 1.32 (O2F2): edición de precio y tasa con la hoja del
  /// pad del mostrador; el texto vuelve al controlador de
  /// siempre y la pantalla repinta (el _precioDifiere y la
  /// nota obligatoria se recalculan solos en el build).
  Future<void> _editarPrecioConPad() async {
    final v = await mostrarHojaMontoPad(
      context,
      titulo: 'Precio por unidad ($_moneda)',
      valorInicial: _precio.text,
      sufijo: _moneda,
    );
    if (v == null || !mounted) return;
    _precio.text = v;
    setState(() {});
  }

  Future<void> _editarTasaConPad() async {
    // DIN2-4-01 (1.49): la tasa la fija el DUEÑO (ajustes).
    // Sin guarda de rol, cualquier vendedor la tecleaba:
    // 160 en vez de 320 bajaba el oficial CUP a la mitad,
    // _precioDifiere daba falso y la venta salía sin nota
    // ni rastro, con el dueño esperando el doble de lo
    // entregado. El entrenador la ve, no la toca.
    if (!AuthService().isOwner) {
      mostrarSnack(context,
          'La tasa la fija el dueño en Ajustes: se usa la '
          'oficial para esta venta.',
          significado: SignificadoChip.alerta);
      return;
    }
    final v = await mostrarHojaMontoPad(
      context,
      titulo: 'Tasa (CUP por 1 USD)',
      valorInicial: _tasa.text,
      sufijo: 'CUP',
    );
    if (v == null || !mounted) return;
    _tasa.text = v;
    setState(() {});
  }

  void _cambiarMoneda(String m) {
    final monedaVieja = _moneda;
    final anterior = _oficialEn(monedaVieja);
    final actual =
        parsearMontoTeclado(_precio.text);
    final sinTocar = actual == null ||
        (anterior != null && (actual - anterior).abs() < 0.01);
    String? aviso;
    setState(() {
      _moneda = m;
      // 1.15 V1: al pasar a USD el fiado se apaga (no hay fiado USD).
      _esFiado = fiadoTrasCambiarMonedaVenta(m, _esFiado);
      final nuevo = _oficialEn(m);
      if (sinTocar || nuevo == null) {
        // 20×20 T5 · m033-01: si se borra un precio que
        // estaba escrito por no haber conversión posible,
        // se avisa — antes solo avisaba la rama del
        // precio editado a mano.
        if (nuevo == null && _precio.text.trim().isNotEmpty) {
          aviso = 'Sin tasa válida no se puede convertir '
              'el precio: escribe el precio en $m.';
        }
        // v1.3.1: sin conversión posible, no arrastrar el importe
        // de la otra moneda (evita 50 USD -> 50 CUP).
        _precio.text = nuevo == null
            ? ''
            : (m == 'USD'
                ? nuevo.toStringAsFixed(2)
                : nuevo.toStringAsFixed(0));
      } else {
        // P-GES-54: el precio EDITADO también se convierte; si
        // no hay tasa para convertirlo, NO se conserva la
        // cifra de la otra moneda: se limpia y se avisa.
        final convertido = precioEditadoConvertidoEntreMonedas(
          actual,
          de: monedaVieja,
          a: m,
          tasaUsd: _tasaUsd,
        );
        if (convertido != null) {
          _precio.text = m == 'USD'
              ? convertido.toStringAsFixed(2)
              : convertido.toStringAsFixed(0);
          aviso = 'Precio convertido: '
              '${fmtMonto(actual)} $monedaVieja → '
              '${fmtMonto(convertido)} $m';
        } else {
          _precio.text = '';
          aviso = 'Sin tasa válida no se puede convertir el '
              'precio editado: escribe el precio en $m.';
        }
      }
    });
    if (aviso != null && mounted) {
      mostrarSnack(context, aviso!,
          significado: SignificadoChip.info);
    }
  }

  // Autoauditoría 1.22 #2 (clase N-2): la tasa no finita no es
  // una tasa (NaN pasaba las validaciones <= 0 de las dos rutas
  // de venta y viajaba en el payload).
  double? get _tasaUsd {
    // DIN2-4-01 (1.49): red en la FUENTE del valor — para
    // quien no es dueño manda la tasa oficial cargada de
    // ajustes, nunca el texto del campo (que ya no puede
    // editar, pero ningún camino futuro debe poder colar
    // otra tasa a la conversión ni a la op `usd_tasa`).
    // 20×20 T5 · m033-02: para el no-dueño manda SOLO la
    // tasa oficial cargada de ajustes (el candado
    // DIN2-4-01 sin excepción): si aún no cargó, no hay
    // tasa — el campo no se reparsea «por si acaso».
    if (!AuthService().isOwner) {
      return _tasaOficial;
    }
    final v = parsearMontoTeclado(_tasa.text);
    return (v != null && v.isFinite) ? v : null;
  }

  double get _total {
    final p =
        parsearMontoTeclado(_precio.text) ?? 0;
    return p * _cantidad;
  }

  @override
  void initState() {
    super.initState();
    // v1.4.6: el selector de moneda arranca en la moneda del
    // suplemento (el precio oficial está expresado en ella).
    _moneda = _monedaSuplemento;
    // v1.3.4 (B3-Invariante): el campo se inicializa SIEMPRE y ÚNICAMENTE
    // con precio_oficial. Jamás se lee ultimo_precio para pre-llenar.
    _precio.text = _sinPrecioVisible ? '' : fmtMontoEditable(_precioOficial);
    // 1.30 (Oleada 10, FICHA-01): desde la ficha, el
    // comprador ya viene elegido (_tipoComprador nace
    // en 'cliente').
    if (widget.clienteIdInicial != null) {
      _clienteId = widget.clienteIdInicial;
      _clienteNombre = widget.clienteNombreInicial ?? '';
      // P-GES-54: el preseleccionado se valida contra el
      // padrón cargado — si ya no es un cliente activo de
      // este teléfono, la selección se retira (la venta no
      // nace a nombre de una foto vieja).
      // 1.49 (A8d-03): un solo cliente por PK, no el padrón
      // entero (mirrorPorIds, como ya hace _stockVigente).
      final idValidado = _clienteId;
      LocalDb.instance
          .mirrorPorIds('clientes', [_clienteId!]).then((clientes) {
        // 20×20 T5 · m033-04: la validación juzga SOLO el
        // id que la lanzó — si el comprador cambió a mano
        // mientras tanto, su elección no se borra por el
        // veredicto sobre el anterior.
        if (!mounted || _clienteId != idValidado) return;
        final filaSel = clientes
            .where((c) => (c['id'] as num?)?.toInt() == _clienteId)
            .firstOrNull;
        final sigue = filaSel != null &&
            (filaSel['estado'] as String?) == 'activo' &&
            // 1.50 A8d-25: la preselección también se valida
            // contra la vista PROTEGIDA (como ya hace el
            // diálogo de detalle): vender a un protegido
            // rebotaba en el servidor con el stock local ya
            // descontado.
            !esVistaProtegida(filaSel);
        if (!sigue) {
          setState(() {
            _clienteId = null;
            _clienteNombre = '';
          });
        }
      }).onError((Object e, StackTrace _) {
        AppLog.error('venta_suplemento', 'validar_cliente_fallo',
            d: '$e');
      });
    }
    _resolverFotoMini();
    _repintarStockVigente();
    LocalDb.instance.getAjustes().then((aj) {
      if (mounted) {
        setState(() {
          // Yunque 3 (K6-3): lectores tolerantes A2-D2 — con
          // la promo en bool o la tasa en texto, el cast duro
          // tumbaba el cierre entero y la tasa nunca se
          // precargaba (toda venta USD bloqueada).
          _promoActiva = flagAjusteTolerante(aj['promo_suplementos']);
          // v1.2.4: tasa del día (Admin) como valor inicial editable.
          final t = montoAjusteTolerante(aj['tasa_usd']);
          // DIN2-4-01: la oficial queda guardada — es la
          // que manda para quien no es dueño (_tasaUsd).
          if (t != null && t > 0) _tasaOficial = t;
          if (t != null && t > 0 && _tasa.text.trim().isEmpty) {
            _tasa.text = t.toStringAsFixed(0);
          }
        });
      }
      // 1.36 H-B3 (136-755): si los ajustes no se pueden leer,
      // queda rastro en bitácora (promo/tasa quedan en sus
      // valores por defecto y las validaciones de confirmar
      // exigen la tasa: no se vende a ciegas en silencio).
    }).onError((Object e, StackTrace _) {
      AppLog.error('venta_suplemento', 'ajustes_fallo', d: '$e');
    });
  }

  @override
  void dispose() {
    _precio.dispose();
    _tasa.dispose();
    _compradorNombre.dispose();
    _nota.dispose();
    _notaPrecio.dispose();
    super.dispose();
  }

  /// 1.36 H-B3 (136-756): trae el stock vigente al State
  /// para que el stepper y la cabecera lo repinten.
  Future<void> _repintarStockVigente() async {
    try {
      final s = await _stockVigente();
      if (mounted) setState(() => _stockVigenteState = s);
    } catch (e) {
      AppLog.error('venta_suplemento', 'stock_vigente_fallo',
          d: '$e');
    }
  }

  Future<void> _elegirCliente() async {
    // 1.36 H-B3 (136-756): la espera del padrón se VE
    // (spinner en el selector) y no admite doble toque.
    if (_eligiendoCliente) return;
    setState(() => _eligiendoCliente = true);
    final List<Map<String, dynamic>> clientes;
    try {
      clientes = await LocalDb.instance.allMirror('clientes');
    } catch (e) {
      // 1.50 A8d-19: fallo de BD visible, no toque mudo (el
      // finally sigue liberando el spinner).
      AppLog.error('venta_suplemento', 'elegir_cliente_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo leer la lista de clientes',
            significado: SignificadoChip.error);
      }
      return;
    } finally {
      if (mounted) setState(() => _eligiendoCliente = false);
    }
    // 1.39 (G-G-02): el selector de comprador ofrece el
    // padrón filtrado por la sesión: con la cuenta de
    // prueba solo se vende a clientes «Prueba Banco …».
    final activos = padronOfrecibleBanco(
      clientes
          .where((c) => (c['estado'] as String?) == 'activo')
          .toList()
        ..sort(compararPorNombre),
      sesionBanco: AuthService().esSesionBanco,
    );
    if (!mounted) return;
    final sel = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => _DialogoBuscarCliente(clientes: activos),
    );
    if (sel != null && mounted) {
      setState(() {
        _clienteId = (sel['id'] as num?)?.toInt();
        _clienteNombre = '${sel['nombre'] ?? ''}';
        _tipoComprador = 'cliente';
      });
    }
  }

  /// 1.23 S-7 (Argón H-06): stock VIGENTE del suplemento,
  /// releído del espejo en el momento de confirmar. El mapa
  /// del widget es una foto de cuando se abrió la pantalla:
  /// un pull puede haber bajado el stock (hasta 0) con la
  /// pantalla abierta, y el pre-chequeo contra la foto dejaba
  /// confirmar una venta que el espejo ya no respalda.
  Future<int> _stockVigente() async {
    final sid = (widget.suplemento['id'] as num?)?.toInt();
    if (sid == null) {
      return (widget.suplemento['stock'] as num?)?.toInt() ?? 0;
    }
    final filas =
        await LocalDb.instance.mirrorPorIds('suplementos', [sid]);
    if (filas.isEmpty) {
      // 1.50 A8d-24: sin fila en el espejo NO hay stock
      // vigente — devolver el de la foto enseñaba un stock
      // fantasma en una venta que el registrador rechaza
      // con «Suplemento no encontrado».
      return 0;
    }
    return (filas.first['stock'] as num?)?.toInt() ?? 0;
  }

  /// 1.49 DIN2-4-06 (a): ¿cambió el precio oficial (o su moneda)
  /// en el espejo desde que se abrió la pantalla? El stock ya se
  /// releía (S-7) pero el precio no: si el dueño sube el precio y
  /// baja un pull con la pantalla abierta, la venta salía y se
  /// comparaba contra el precio retirado. Devuelve null si no se
  /// pudo releer (sin fila en el espejo: manda la foto, como en
  /// _stockVigente).
  /// 20×20 T3 · m034-01: la comparación es contra el oficial
  /// EFECTIVO (el vigente adoptado si lo hay, si no la foto)
  /// y devuelve la FILA FRESCA cuando hay cambio, para que
  /// el llamador pueda adoptarla sin cerrar la pantalla.
  Future<Map<String, dynamic>?> _filaFrescaSiPrecioCambio() async {
    final sid = (widget.suplemento['id'] as num?)?.toInt();
    if (sid == null) return null;
    final filas =
        await LocalDb.instance.mirrorPorIds('suplementos', [sid]);
    if (filas.isEmpty) return null;
    final fresco = filas.first;
    final precioFresco = precioVisibleSuplemento(fresco).precio;
    final precioEfectivo = _precioOficialVigente ??
        precioVisibleSuplemento(widget.suplemento).precio;
    if ((precioFresco == null) != (precioEfectivo == null)) {
      return fresco;
    }
    if (precioFresco != null &&
        precioEfectivo != null &&
        (precioFresco * 100).round() != (precioEfectivo * 100).round()) {
      return fresco;
    }
    return LocalDb.monedaDe(fresco) != _monedaSuplemento ? fresco : null;
  }

  /// 20×20 T3 · m034-01: adopta el precio oficial fresco
  /// SIN cerrar la venta: el formulario (comprador,
  /// cantidad, nota) queda intacto. El campo de precio se
  /// re-siembra con el oficial nuevo SOLO si aún llevaba
  /// el oficial anterior (nadie lo había personalizado);
  /// un precio tecleado a mano se conserva y la nota de
  /// precio se juzgará contra el oficial nuevo.
  void _adoptarPrecioFresco(Map<String, dynamic> fresco) {
    final refAnterior = _oficialEnMoneda;
    final pCampo =
        parsearMontoTeclado(_precio.text);
    final campoEraElOficial = pCampo != null &&
        refAnterior != null &&
        !precioDifiereEnCentavos(pCampo, refAnterior);
    setState(() {
      _precioOficialVigente =
          precioVisibleSuplemento(fresco).precio;
      _monedaSupVigente = LocalDb.monedaDe(fresco);
      if (campoEraElOficial) {
        final nuevoRef = _oficialEnMoneda;
        _precio.text =
            nuevoRef == null ? '' : fmtMontoEditable(nuevoRef);
      }
    });
  }

  Future<void> _confirmar() async {
    // (136-754) la bandera nace AQUÍ, antes del primer await, y
    // se libera en finally pase lo que pase: la regresión 1 de
    // Argón (botón muerto tras una validación fallida) se evita
    // porque el finally la libera SIEMPRE, no porque nazca tarde.
    if (_confirmando || _guardando) return;
    setState(() => _confirmando = true);
    try {
      await _confirmarFlujo();
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
  }

  /// 1.49 (A8d-10): validaciones comunes de la venta
  /// (stock vigente, precio y tasa) en UN sitio — el flujo
  /// simple y el de inscripción+venta las copiaban enteras.
  /// Devuelve el precio parseado o null si alguna falla (el
  /// diálogo de aviso ya se mostró). El resto de
  /// validaciones de cada flujo (comprador, método, nota,
  /// conversión) quedan en su sitio: su ORDEN difiere entre
  /// flujos y se conserva.
  Future<double?> _validarStockPrecioTasa() async {
    // Argón P1#2-parte: pre-chequeo de stock antes de confirmar
    // (la transacción ya lanza «Stock insuficiente», pero sin esto
    // el usuario llegaba al final para enterarse).
    // 1.23 S-7: contra el espejo VIGENTE, no contra la foto
    // del widget (ver _stockVigente).
    // 1.49 DIN2-4-06 (a): el precio oficial también se relee al
    // confirmar — si cambió con la pantalla abierta, no se vende
    // contra la referencia retirada.
    // 20×20 T3 · m034-01: ya no se obliga a cerrar y reabrir
    // perdiendo el formulario: se ofrece ADOPTAR el precio
    // vigente aquí mismo (el formulario queda intacto) y la
    // validación sigue con el oficial nuevo; si el usuario
    // no lo adopta, la venta no sale pero la pantalla y lo
    // tecleado quedan como estaban.
    final fresca = await _filaFrescaSiPrecioCambio();
    if (fresca != null) {
      final precioNuevo = precioVisibleSuplemento(fresca).precio;
      final adoptar = await DialogoApp.confirmar(context,
          titulo: 'El precio cambió',
          mensaje: 'El precio oficial de este suplemento cambió '
              'mientras tenías la pantalla abierta: ahora es '
              '${precioNuevo == null ? 'sin precio visible' : '${fmtMonto(precioNuevo)} ${LocalDb.monedaDe(fresca)}'}. '
              'Puedes seguir aquí con el precio vigente, sin '
              'cerrar la venta.',
          aceptar: 'Usar el precio vigente',
          cancelar: 'Ahora no');
      if (adoptar != true || !mounted) return null;
      _adoptarPrecioFresco(fresca);
    }
    final stockActual = await _stockVigente();
    if (_cantidad < 1 || _cantidad > stockActual) {
      await DialogoApp.confirmar(context,
          titulo: 'Stock insuficiente',
          mensaje: _cantidad < 1
              ? 'Indica una cantidad mayor que 0.'
              : 'Solo quedan $stockActual en stock.',
          aceptar: 'Entendido',
          cancelar: '');
      return null;
    }
    final precio =
        parsearMontoTeclado(_precio.text);
    if (precio == null || !precio.isFinite || precio <= 0) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa el precio',
          mensaje: 'Indica un precio de venta mayor que 0.',
          aceptar: 'Entendido',
          cancelar: '');
      return null;
    }
    // 1.23 AT-15: la tasa viaja siempre que haya una válida.
    // En CUP convierte el oficial; en USD el servidor la
    // EXIGE para valorar la venta (con el centinela 1.0 de
    // antes, una venta de 30 USD quedaba valorada a 30 CUP y
    // el aviso al dueño decía «tasa 1»). El campo sigue oculto
    // en USD (pedido de Jc 2026-10-16): el valor es la tasa
    // del día precargada desde Admin; sin ella no se vende.
    // 1.36 H-B3 (136-755): se valida en CUALQUIER moneda.
    final tasa = _tasaUsd;
    if (tasa == null || tasa <= 0 || !tasa.isFinite) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa la valoración',
          mensaje: _moneda == 'CUP'
              ? 'Indica a cuántos CUP equivale 1 USD para esta venta.'
              : 'Falta la tasa del día para valorar la venta en '
                  'USD. Jc la configura en Admin (tasa USD).',
          aceptar: 'Entendido',
          cancelar: '');
      return null;
    }
    return precio;
  }

  /// 20×20 T3 · m035-01: los problemas CORREGIBLES del
  /// formulario de venta, juzgados TODOS a la vez. Antes
  /// aparecían en serie — un diálogo por confirmar — y
  /// corregir uno destapaba el siguiente. No sustituye a
  /// la cadena de validación: con dos o más problemas se
  /// enseñan juntos y se vuelve al formulario; con cero o
  /// uno, el flujo sigue su cadena de siempre (que además
  /// juzga lo que depende del mundo: precio oficial que
  /// cambió, comprador que dejó de estar activo).
  Future<List<String>> _problemasCorregiblesVenta() async {
    final problemas = <String>[];
    final stockActual = await _stockVigente();
    if (_cantidad < 1) {
      problemas.add('Indica una cantidad mayor que 0.');
    } else if (_cantidad > stockActual) {
      problemas.add('Solo quedan $stockActual en stock.');
    }
    final precio =
        parsearMontoTeclado(_precio.text);
    if (precio == null || !precio.isFinite || precio <= 0) {
      problemas.add('Indica un precio de venta mayor que 0.');
    }
    final tasa = _tasaUsd;
    if (tasa == null || tasa <= 0 || !tasa.isFinite) {
      problemas.add(_moneda == 'CUP'
          ? 'Indica a cuántos CUP equivale 1 USD para esta venta.'
          : 'Falta la tasa del día para valorar la venta en USD.');
    } else if (_oficialEnMoneda == null) {
      problemas.add('No se pudo convertir el precio oficial '
          'a $_moneda sin una tasa válida.');
    }
    if (_tipoComprador == 'cliente' && _clienteId == null) {
      problemas.add('Elige el cliente del gym que compra.');
    }
    if (_tipoComprador == 'externo_nombre' &&
        _compradorNombre.text.trim().isEmpty) {
      problemas.add('Escribe el nombre del comprador externo.');
    }
    final esFiadoAhora = _esFiado && _tipoComprador == 'cliente';
    if (!esFiadoAhora && _metodoPago == null) {
      problemas
          .add('Elige si pagó en efectivo o por transferencia.');
    }
    if (_precioDifiere &&
        !AuthService().isOwner &&
        _notaPrecio.text.trim().length < 5) {
      problemas.add('Escribe la nota de precio (mín. 5 '
          'caracteres): vendes a un precio distinto al oficial.');
    }
    return problemas;
  }

  Future<void> _confirmarFlujo() async {
    // v1.3.1: guarda de reentrada (evita venta duplicada).
    if (_guardando) return;
    // Yunque B (YB-SER-01): el servidor exige
    // can_vender_suplementos para venta_suplemento y
    // rebotaría la op tras el «Venta registrada». La guarda
    // va antes de validar y registrar nada (H-02).
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canVenderSuplementos,
        'vender suplementos')) {
      return;
    }
    if (!mounted) return;
    // 20×20 T3 · m035-01: con DOS O MÁS problemas
    // corregibles, un solo aviso los nombra todos y se
    // vuelve al formulario (antes: un diálogo por intento).
    final problemas = await _problemasCorregiblesVenta();
    if (!mounted) return;
    if (problemas.length >= 2) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa la venta',
          mensaje: 'Antes de confirmar, corrige:\n\n'
              '• ${problemas.join('\n• ')}',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }
    // A8d-10: stock/precio/tasa, compartidos con el flujo
    // de inscripción (ver _validarStockPrecioTasa).
    final precio = await _validarStockPrecioTasa();
    if (precio == null) return;
    // Lote 1 Argón (bloqueante): sin conversión válida NO se vende.
    // Antes el fallback caía al precio crudo etiquetado con la moneda
    // de la venta (15000 CUP guardados como 15000 USD) y _precioDifiere
    // devolvía false (ref null), así que ni siquiera pedía nota.
    // El camino inscripción+venta ya se bloqueaba así desde 1.15 V3;
    // la venta simple queda igual.
    final oficialConvertido = _oficialEnMoneda;
    if (oficialConvertido == null) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa la valoración',
          mensaje: 'No se pudo convertir el precio oficial a '
              '$_moneda sin una tasa válida. Revisa la tasa del '
              'día antes de vender.',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }
    if (_tipoComprador == 'cliente' && _clienteId == null) {
      await DialogoApp.confirmar(context,
          titulo: 'Falta el comprador',
          mensaje: 'Elige el cliente del gym que compra.',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }
    // 1.49 DIN2-4-20 (a): revalidación EN EL INSTANTE de
    // confirmar (P-GES-54 solo validaba al preseleccionar): si
    // el cliente se dio de baja con la pantalla abierta, no se
    // vende a su nombre fiándose de la foto.
    if (_tipoComprador == 'cliente' && _clienteId != null) {
      final filasCliente = await LocalDb.instance
          .mirrorPorIds('clientes', [_clienteId!]);
      if (filasCliente.isEmpty ||
          (filasCliente.first['estado'] as String?) != 'activo') {
        await DialogoApp.confirmar(context,
            titulo: 'El comprador ya no está activo',
            mensaje: 'El cliente elegido ya no consta activo en '
                'este teléfono. Elige otro comprador.',
            aceptar: 'Entendido',
            cancelar: '');
        return;
      }
    }
    if (_tipoComprador == 'externo_nombre' &&
        _compradorNombre.text.trim().isEmpty) {
      await DialogoApp.confirmar(context,
          titulo: 'Falta el nombre',
          mensaje: 'Escribe el nombre del comprador externo.',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }
    // P-GES-04: sin método elegido no hay venta pagada.
    final esFiadoAhora = _esFiado && _tipoComprador == 'cliente';
    if (!esFiadoAhora && _metodoPago == null) {
      await DialogoApp.confirmar(context,
          titulo: 'Falta el método de pago',
          mensaje: 'Elige si pagó en efectivo o por transferencia.',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }
    // v1.3.4 (B3/C-Auditoría, candado b): si el precio difiere del oficial
    // y quien vende NO es el dueño, la nota de precio es obligatoria
    // (mín. 5 caracteres). Sin nota no se puede confirmar.
    final difiere = _precioDifiere;
    final notaPrecio = _notaPrecio.text.trim();
    if (difiere && !AuthService().isOwner && notaPrecio.length < 5) {
      await DialogoApp.confirmar(context,
          titulo: 'Falta la nota de precio',
          mensaje: 'Vas a vender a un precio distinto al oficial. '
              'Escribe el motivo (mín. 5 caracteres, '
              'ej. "Autorizado por Jc por compra de 2 botes").',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }
    final sid = (widget.suplemento['id'] as num?)?.toInt();
    if (sid == null) {
      await DialogoApp.confirmar(context,
          titulo: 'No se registró la venta',
          mensaje: 'Suplemento sin identificador válido.',
          aceptar: 'Entendido',
          cancelar: '');
      return;
    }

    final nombreComprador = _tipoComprador == 'cliente'
        ? _clienteNombre
        : _tipoComprador == 'externo_nombre'
            ? _compradorNombre.text.trim()
            : 'Cliente externo';
    final total = _total;
    final conPromo = conPromoVentaSuplemento(
      promoActiva: _promoActiva,
      tipoComprador: _tipoComprador,
      esFiado: _esFiado,
    );
    final oficialRef = oficialConvertido;

    // 20×20 T3 · m035-03: el sondeo de duplicado (T16)
    // corre ANTES de la vista previa y su aviso se PLIEGA
    // en ella: una sola confirmación con todo a la vista
    // (antes salían dos diálogos seguidos — previa y
    // duplicado — para la misma venta). El caso «no se
    // pudo comprobar» conserva su propio diálogo ANTES
    // de la previa: es otra decisión (continuar sin
    // comprobar) y no se pliega.
    final centavosUnit = (precio * 100).round();
    final descripcionDuplicado = 'una venta de '
        '${widget.suplemento['nombre']} x$_cantidad';
    final sondeo = await sondearDuplicado(
      tipo: 'venta_suplemento',
      coincide: (p) => huellaVentaSuplementoCoincide(
        p,
        suplementoId: sid,
        cantidad: _cantidad,
        precioVentaCentavos: centavosUnit,
        clienteId: _tipoComprador == 'cliente' ? _clienteId : null,
        metodoPago: esFiadoAhora ? null : _metodoPago,
        esFiado: esFiadoAhora,
      ),
      descripcion: descripcionDuplicado,
    );
    if (!mounted) return;
    if (sondeo.estado == EstadoParecida.noVerificable) {
      final sigueSinComprobar = await DialogoApp.confirmar(
        context,
        titulo: 'No se pudo comprobar',
        mensaje: 'No se pudo comprobar si ya existe una '
            'operación igual a esta ($descripcionDuplicado): '
            '${sondeo.motivoNoVerificable == 'payload_ilegible' ? 'hay registros recientes que no se pudieron leer' : 'la cola no se pudo leer'}.\n\n'
            'Si sigues y ya existía, quedará duplicada. Si fue '
            'un doble toque o un reintento, cancela.',
        aceptar: 'Continuar sin comprobar',
        cancelar: 'Cancelar',
        icono: Icons.help_outline_rounded,
        peligro: true,
      );
      if (!sigueSinComprobar) return;
    }

    // v1.8.1 (pedido de Jc tras la venta duplicada del 2026-10-23):
    // la confirmación es la VISTA PREVIA del comprobante completo,
    // tal cual saldrá por WhatsApp. Antes el resumen era genérico y
    // el comprobante solo se veía DESPUÉS de registrar: Jc entró dos
    // veces «solo a ver el mensaje» y registró la venta dos veces.
    final ok = await _confirmarConVistaPrevia(
      nombreComprador: nombreComprador,
      total: total,
      conPromo: conPromo,
      precio: precio,
      difiere: difiere,
      oficialRef: oficialRef,
      avisoDuplicado: sondeo.aviso,
    );
    if (!ok) {
      return;
    }

    // v1.3.1 (Argón regresión 1): activar _guardando solo aquí, después de
    // validaciones y confirmación. El finally lo restaura siempre.
    setState(() => _guardando = true);
    // P-GES-06 (1.48, B05-P2): el REGISTRO y el comprobante
    // son pasos separados — si armar/enseñar el comprobante
    // falla DESPUÉS de registrar, la venta ya existe y jamás
    // se anuncia «No se registró la venta» (ese aviso falso
    // invitaba a vender dos veces).
    var registrada = false;
    try {
      // v1.3.4 (B1-Unificación): ÚNICO camino de venta — transacción
      // atómica (descuento de stock en el JSON + op en ops_queue).
      // NUNCA inserta en ventas_suplementos (espejo puro por pull) ni
      // toca ultimo_precio (telemetría muerta de v18).
      await registrarVentaSuplemento(
        suplementoId: sid,
        cantidad: _cantidad,
        precioOficial: oficialRef,
        precioVenta: precio,
        moneda: _moneda,
        usdTasa: _tasaUsd,
        // ChatGPT CRÍTICO 2: el servidor solo acepta 'cliente'|'externo'.
        // 'externo_nombre' y 'externo_generico' se mapean a 'externo'.
        compradorTipo:
            _tipoComprador == 'cliente' ? 'cliente' : 'externo',
        clienteId: _clienteId,
        compradorNombre: nombreComprador,
        // v1.2.1: nota opcional.
        nota: _nota.text.trim().isEmpty ? null : _nota.text.trim(),
        // v1.3.4 (candado b): solo viaja si el precio difiere.
        notaPrecio:
            difiere && notaPrecio.isNotEmpty ? notaPrecio : null,
        // v1.3.7 (Fase B §6.2): fiado.
        esFiado: _esFiado && _tipoComprador == 'cliente',
        // P-GES-04: el método viaja en la op (el fiado, sin
        // método: registrarVentaSuplemento lo exige así).
        metodoPago: (_esFiado && _tipoComprador == 'cliente')
            ? null
            : _metodoPago,
      );
      registrada = true;
    } catch (e) {
      // v1.3.1: si falla el registro, avisar y NO cerrar (evita duplicado).
      // SL-6 (G05-1): a pantalla va SOLO el mensaje amable de
      // la casa; el detalle técnico queda en la bitácora
      // (antes salía crudo: «Inténtalo de nuevo. ($e)»).
      AppLog.error('venta_suplemento', 'registrar_venta_fallo', d: '$e');
      if (mounted) {
        await DialogoApp.confirmar(context,
            titulo: 'No se registró la venta',
            mensaje: mensajeErrorAmable(e),
            aceptar: 'Entendido',
            cancelar: '');
      }
    } finally {
      // v1.3.1 (Argón regresión 1): restaura _guardando
      // siempre... salvo con la venta YA registrada:
      // 20×20 T5 · m036-01 — la guarda se sostiene hasta
      // DESPUÉS del comprobante (antes el finally la
      // liberaba antes de enseñarlo y la pantalla quedaba
      // tocable con la venta hecha y el cierre pendiente).
      if (!registrada && mounted) {
        setState(() => _guardando = false);
      }
    }
    if (!registrada || !mounted) return;
    // v1.3.1 (Argón): pop solo si el registro tuvo éxito.
    // v1.3.7: antes de cerrar, muestra el comprobante con opción
    // de enviarlo por WhatsApp (pedido de Jc).
    // P-GES-06: el comprobante va en su PROPIO try — su fallo
    // se registra en bitácora y la pantalla cierra igual con
    // la venta hecha; nunca se disfraza de fallo de registro.
    try {
      await _mostrarComprobante(
        nombreComprador: nombreComprador,
        total: total,
        conPromo: conPromo,
        precio: precio,
      );
    } catch (e) {
      AppLog.error('venta_suplemento', 'comprobante_fallo', d: '$e');
    }
    // m036-01: con el comprobante ya resuelto (enseñado o
    // fallido y registrado), la guarda se libera y se cierra.
    if (mounted) setState(() => _guardando = false);
    if (mounted) Navigator.pop(context, true);
  }

  /// v1.8.1: arma el comprobante de la venta — lo usan la VISTA
  /// PREVIA (antes de registrar) y la pantalla de éxito
  /// «¡Venta registrada!» (Bloque 4, T5).
  /// Devuelve el texto y, si el cliente tiene móvil, el número
  /// listo para wa.me. Con promo, la nueva fecha de vencimiento
  /// sale de previewHasta sobre la ficha local: la MISMA regla
  /// que el servidor aplica al insertar el pago promo
  /// (max(vencimiento, hoy) + 30 días).
  Future<({String texto, String? waNum})> _construirComprobante({
    required String nombreComprador,
    required double total,
    required bool conPromo,
    required double precio,
  }) async {
    final nombreProd = '${widget.suplemento['nombre'] ?? ''}';
    final fecha = hoyHabanaIso();
    String? waNum;
    String? nuevoVencimiento;
    if (_tipoComprador == 'cliente' && _clienteId != null) {
      // 1.49 (A8d-03): el cliente del comprobante, por PK.
      final clientes = await LocalDb.instance
          .mirrorPorIds('clientes', [_clienteId!]);
      final cli = clientes.cast<Map<String, dynamic>?>().firstWhere(
            (c) => (c?['id'] as num?)?.toInt() == _clienteId,
            orElse: () => null,
          );
      // 1.32 (D-4, familia teléfono efectivo): el comprobante
      // va al teléfono EFECTIVO (movil primero): con el crudo,
      // al migrado no se le ofrecía enviar y al de número
      // viejo el comprobante le iba a otra persona.
      final waEfectivo = cli != null ? telefonoEfectivoWa(cli) : '';
      if (waEfectivo.isNotEmpty) waNum = waEfectivo;
      if (conPromo && cli != null) {
        // 20×20 T3 · S09 m036-03: el vencimiento de la
        // promo solo se promete con la FICHA delante —
        // sin ficha en el espejo (cli == null) el recibo
        // no inventa una fecha que nada respalda.
        final hastaActual = '${cli['pagado_hasta'] ?? ''}'.trim();
        nuevoVencimiento =
            previewHasta(hastaActual.isEmpty ? null : hastaActual, 1);
      }
    }
    final texto = textoComprobanteCompra(
      nombreProducto: nombreProd,
      cantidad: _cantidad,
      precio: precio,
      moneda: _moneda,
      total: total,
      nombreComprador: nombreComprador,
      fechaIso: fecha,
      conPromo: conPromo,
      nuevoVencimientoIso: nuevoVencimiento,
      esFiado: _esFiado && _tipoComprador == 'cliente',
      // P-GES-04 (1.48): el comprobante dice el método real
      // elegido (antes la venta no llevaba método en la app y
      // el comprobante no podía decirlo): «Pagada · método»;
      // el fiado sale como Fiado, sin método.
      metodo: (_esFiado && _tipoComprador == 'cliente')
          ? null
          : _metodoPago,
      // 13/25: el vendedor es quien vende.
      vendedor: AuthService().displayName,
    );
    return (texto: texto, waNum: waNum);
  }

  /// v1.8.1 (pedido de Jc tras la venta duplicada del 2026-10-23):
  /// ventana de revisión ANTES de registrar — muestra el
  /// comprobante completo en una burbuja estilo WhatsApp y solo
  /// al tocar «Confirmar venta» se encola la operación. Tras
  /// registrar, el botón de WhatsApp solo abre el chat (no
  /// registra nada), así que revisar el mensaje nunca duplica.
  Future<bool> _confirmarConVistaPrevia({
    required String nombreComprador,
    required double total,
    required bool conPromo,
    required double precio,
    required bool difiere,
    required double oficialRef,
    // 20×20 T3 · m035-03: aviso de duplicado plegado.
    String? avisoDuplicado,
  }) async {
    final c = await _construirComprobante(
      nombreComprador: nombreComprador,
      total: total,
      conPromo: conPromo,
      precio: precio,
    );
    if (!mounted) return false;
    // 1.49 (A8d-09): la ventana vive en
    // confirmarVentaConVistaPrevia (componentes.dart),
    // compartida con la venta rápida; este flujo aporta su
    // texto y su aviso (sin emoji, con fmtMonto — 136-756).
    return confirmarVentaConVistaPrevia(
      context,
      textoComprobante: c.texto,
      avisoPrecioDistinto: difiere
          ? 'Precio distinto al oficial '
              '(${fmtMonto(oficialRef)} $_moneda).'
          : null,
      avisoDuplicado: avisoDuplicado,
    );
  }

  /// v1.3.7: muestra el comprobante de la venta con opción de enviarlo
  /// por WhatsApp al cliente (si tiene móvil en su ficha).
  /// Pedido de Jc: comprobante + detalles de la promo (mes gratis).
  /// 1.23 Bloque 4 (T5/T6): el éxito deja de ser un diálogo y pasa
  /// a la pantalla compartida de confirmación (la misma gramática
  /// del cobro): marca animada, total que cuenta con MontoAnimado,
  /// comprobante y el botón de WhatsApp como acción extra de la
  /// pantalla. Al cerrar («Entendido») se vuelve a esta pantalla,
  /// igual que al cerrar el diálogo.
  Future<void> _mostrarComprobante({
    required String nombreComprador,
    required double total,
    required bool conPromo,
    required double precio,
  }) async {
    final c = await _construirComprobante(
      nombreComprador: nombreComprador,
      total: total,
      conPromo: conPromo,
      precio: precio,
    );
    final textoComprobante = c.texto;
    final waNum = c.waNum;
    if (!mounted) return;
    await Navigator.of(context).push(
      RutaIron(
        builder: (_) => ConfirmacionOperacionScreen(
          titulo: '¡Venta registrada!',
          etiquetaMonto: 'Total',
          monto: textoTotalVenta(
              total, _moneda, _moneda == 'CUP' ? _tasaUsd : null),
          montoValor: total,
          montoFormato: (v) => textoTotalVenta(
              v, _moneda, _moneda == 'CUP' ? _tasaUsd : null),
          detalles: [
            (
              etiqueta: 'Producto',
              valor: '${widget.suplemento['nombre']} ×$_cantidad'
            ),
            (etiqueta: 'Comprador', valor: nombreComprador),
          ],
          comprobanteTitulo: 'Comprobante',
          comprobanteTexto: textoComprobante.replaceAll('*', ''),
          // 1.36 (136-293 + TJ-14.1): la TARJETA de
          // comprobante en el mismo gesto. El fiado viaja
          // SIN sello y sin promo (conPromo ya lo excluye
          // por la regla de la casa y la tarjeta lo vuelve
          // a guardar); el texto que la acompaña es el
          // comprobante de siempre.
          tarjetaWa: TarjetaWaComprobante(
            cliente: nombreComprador,
            titulo: 'Suplemento',
            producto: '${widget.suplemento['nombre'] ?? ''}',
            cantidad: _cantidad,
            fechaIso: hoyHabanaIso(),
            total: total,
            moneda: _moneda,
            esFiado: _esFiado && _tipoComprador == 'cliente',
            conPromo: conPromo,
          ),
          tarjetaTexto: textoComprobante,
          tarjetaNombreArchivo: 'tarjeta_comprobante',
          accionExtra: waNum == null
              ? null
              : AccionExtraConfirmacion(
                  texto: 'Enviar por WhatsApp',
                  icono: Icons.send_rounded,
                  alPulsar: () async {
                    final url = Uri.parse(
                        'https://wa.me/$waNum?text=${Uri.encodeComponent(textoComprobante)}');
                    // 1.36 H-B3 (136-756): launchUrl puede
                    // devolver FALSE sin lanzar (sin app que
                    // abra el enlace): también se avisa, no
                    // solo la excepción.
                    var abierto = false;
                    try {
                      abierto = await launchUrl(url,
                          mode: LaunchMode.externalApplication);
                    } catch (_) {
                      abierto = false;
                    }
                    if (!abierto && mounted) {
                      mostrarSnack(
                          context, 'No se pudo abrir WhatsApp',
                          significado: SignificadoChip.error);
                    }
                  },
                ),
        ),
      ),
    );
  }

  /// Abre la pantalla combinada inscripción + venta con los datos
  /// ya elegidos. Si vuelve con éxito, cierra esta pantalla también.
  /// Devuelve true solo si la inscripción+venta se completó
  /// (136-755: el selector restaura el radio si no se completó).
  Future<bool> _irAInscripcionVenta() async {
    // 1.39 (G4-04): la ruta compuesta INSCRIBE y vende — exige
    // también el permiso de inscribir ANTES de abrirla (la
    // pantalla destino lo revalida al confirmar). Sin él, la
    // op rebotaba al sincronizar con el stock ya descontado
    // en local.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canInscribirClientes,
        'inscribir clientes')) {
      return false;
    }
    if (!mounted) return false;
    // A8d-10: stock/precio/tasa, compartidos con el flujo
    // simple (ver _validarStockPrecioTasa; la tasa se
    // valida en CUALQUIER moneda, 136-755).
    final precio = await _validarStockPrecioTasa();
    if (precio == null) return false;
    // Auditoría (Argón): el flujo inscribir_nuevo no puede bypassear
    // el candado de nota_precio. Misma validación que _guardar().
    final difiere = _precioDifiere;
    final notaPrecio = _notaPrecio.text.trim();
    if (difiere && !AuthService().isOwner && notaPrecio.length < 5) {
      await DialogoApp.confirmar(context,
          titulo: 'Falta la nota de precio',
          mensaje: 'Vas a vender a un precio distinto al oficial. '
              'Escribe el motivo (mín. 5 caracteres, '
              'ej. "Autorizado por Jc por compra de 2 botes").',
          aceptar: 'Entendido',
          cancelar: '');
      return false;
    }
    if (!mounted) return false;
    // 1.15 V3: el camino inscripción+venta envía el oficial
    // CONVERTIDO a la moneda de la venta, nunca el crudo. Si no
    // hay conversión válida (falta tasa para USD): BLOQUEAR la
    // navegación y pedir una valoración válida; NO caer al
    // crudo en silencio (hoy el fallback a _precioOficial vive
    // en la venta simple y en el texto de referencia, y ahí se
    // queda: este camino es el único que cambia).
    final oficialConvertido = _oficialEnMoneda;
    if (oficialConvertido == null) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa la valoración',
          mensaje: 'No se pudo convertir el precio oficial a '
              '$_moneda sin una tasa válida. Revisa la tasa del '
              'día antes de inscribir.',
          aceptar: 'Entendido',
          cancelar: '');
      return false;
    }
    final ok = await Navigator.push<bool>(
      context,
      RutaIron(
        builder: (_) => VentaSuplementoInscripcionScreen(
          suplemento: widget.suplemento,
          cantidad: _cantidad,
          precio: precio,
          moneda: _moneda,
          usdTasa: _tasaUsd,
          precioOficial: oficialConvertido,
          notaPrecio:
              difiere && notaPrecio.isNotEmpty ? notaPrecio : null,
        ),
      ),
    );
    if (ok == true && mounted) Navigator.pop(context, true);
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B3 (136-756): manda el stock vigente del State;
    // la foto del widget solo es el valor inicial.
    final stock = _stockVigenteState ??
        (widget.suplemento['stock'] as num?)?.toInt() ??
        0;
    return PopScope(
      canPop: !_guardando && !_confirmando,
      child: Scaffold(
      appBar: appBarIron( 'Registrar venta'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          const SyncBanner(compact: true),
          const SizedBox(height: AppEspacio.md),
          Tarjeta(
            child: Row(
              children: [
                _miniFotoVenta(),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text('${widget.suplemento['nombre']}',
                          style: AppTexto.subtitulo),
                      // DES-TI-05 (aprobada por Jc 2026-11-21):
                      // el precio oficial se dice UNA vez — la
                      // línea fija bajo «Cantidad y cobro» (el
                      // invariante B3 de la 1.3.4) —; la tarjeta
                      // del producto conserva nombre y stock.
                      Text('$stock disp.',
                          style: AppTexto.secundario),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const EncabezadoSeccion(titulo: 'Cantidad y cobro'),
          _stepperCantidad(stock),
          const SizedBox(height: AppEspacio.sm),
          // v1.3.4 (B3-Invariante): referencia fija del oficial, siempre
          // visible. El campo propone el oficial; jamás ultimo_precio.
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Text(
              // Lote 1 Argón: sin conversión, el oficial se muestra en
              // SU moneda (antes se mostraba el crudo etiquetado con
              // la moneda de la venta).
              'Precio oficial: ${fmtMonto(_oficialEnMoneda ?? _precioOficial)} ${_oficialEnMoneda != null ? _moneda : _monedaSuplemento}',
              style: AppTexto.secundario,
            ),
          ),
          // 1.32 (O2F2, Pieza 4 · veredicto de Argón): el
          // precio de venta de suplemento se teclea con el
          // PAD del mostrador, nunca con el teclado del
          // sistema. La validación (_precioDifiere, la nota
          // obligatoria) no cambia: el pad solo captura.
          CampoMontoPad(
            etiqueta: 'Precio por unidad',
            valor: _precio.text,
            sufijo: _moneda,
            onTap: _editarPrecioConPad,
          ),
          if (_precioDifiere) _alertaPrecio(),
          // v1.3.4 (candado b): motivo del precio distinto. Obligatorio
          // (mín. 5 caracteres) si quien vende NO es el dueño.
          if (_precioDifiere) ...[
            const EncabezadoSeccion(titulo: 'Motivo del precio distinto'),
            CampoTexto(
              controller: _notaPrecio,
              etiqueta: AuthService().isOwner
                  ? 'Motivo (opcional para el dueño)'
                  : 'Motivo (obligatorio, mín. 5 caracteres)',
              hint: 'Ej: Autorizado por Jc por compra de 2 botes',
              icono: Icons.edit_note_rounded,
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: AppEspacio.sm),
          _selectorMoneda(),
          // P-GES-54: la tasa se ve y se corrige TAMBIÉN en
          // USD (convierte el precio editado al cambiar de
          // moneda y el equivalente del comprobante) — antes
          // solo existía en CUP (v1.3.4) y en USD no había
          // forma de verla ni arreglarla sin volver a CUP.
          const SizedBox(height: AppEspacio.sm),
          // 1.32 (O2F2, Pieza 4): la tasa también va con el
          // pad — un dígito mal puesto falsea el precio en
          // USD de toda la venta.
          CampoMontoPad(
            // DIN2-4-01: para el entrenador la etiqueta dice
            // la verdad — es la tasa oficial, no editable.
            etiqueta: AuthService().isOwner
                ? 'Tasa (CUP por 1 USD) — obligatoria'
                : 'Tasa oficial (CUP por 1 USD)',
            valor: _tasa.text,
            sufijo: 'CUP',
            onTap: _editarTasaConPad,
          ),
          const EncabezadoSeccion(titulo: 'Comprador'),
          _selectorComprador(),
          const SizedBox(height: AppEspacio.xs),
          Row(
            children: [
              Icon(Icons.person_rounded,
                  size: 18,
                  color: AppColores.textoSecundario(context)),
              const SizedBox(width: AppEspacio.xs),
              Expanded(
                child: Text(_resumenComprador,
                    style: AppTexto.secundario
                        .copyWith(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          // v1.3.7 (Fase B §6.2): fiado solo con cliente del gym.
          // 1.15 V1: y solo en CUP (en USD el switch ni se muestra
          // y _cambiarMoneda ya apagó el fiado al pasar a USD).
          if (mostrarSwitchFiadoVenta(
              tipoComprador: _tipoComprador, moneda: _moneda)) ...[
            const SizedBox(height: AppEspacio.sm),
            SwitchListTile(
              value: _esFiado,
              title: const Text('Vender a fiado',
                  style: AppTexto.cuerpo),
              subtitle: const Text(
                  'Se cobra después; no suma a la caja de hoy',
                  style: AppTexto.secundario),
              onChanged: (v) =>
                  setState(() => _esFiado = v),
            ),
            if (_esFiado)
              Padding(
                padding:
                    const EdgeInsets.only(top: AppEspacio.xs),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 16, color: AppColores.alerta),
                    const SizedBox(width: AppEspacio.xs),
                    Expanded(
                      child: Text(
                          'Quedará registrada como deuda del cliente',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.alerta,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
          ],
          // P-GES-04: método de pago obligatorio en ventas
          // pagadas (efectivo O transferencia, nunca mixto);
          // el fiado no lleva método y el selector se oculta.
          // 1.50 A8d-17: con el fiado EFECTIVO, no el crudo.
          if (!_esFiadoAhora) ...[
            const EncabezadoSeccion(titulo: 'Método de pago'),
            Row(
              children: [
                ChoiceChip(
                  label: const Text('Efectivo'),
                  avatar:
                      const Icon(Icons.payments_rounded, size: 18),
                  selected: _metodoPago == 'efectivo',
                  onSelected: (_) =>
                      setState(() => _metodoPago = 'efectivo'),
                ),
                const SizedBox(width: AppEspacio.sm),
                ChoiceChip(
                  label: const Text('Transferencia'),
                  avatar:
                      const Icon(Icons.smartphone_rounded, size: 18),
                  selected: _metodoPago == 'transferencia',
                  onSelected: (_) =>
                      setState(() => _metodoPago = 'transferencia'),
                ),
              ],
            ),
            if (_metodoPago == null)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.xs),
                child: Text('Elige cómo pagó: es obligatorio.',
                    style: AppTexto.secundario),
              ),
          ],
          // v1.2.1: nota opcional de la venta.
          const EncabezadoSeccion(titulo: 'Nota de la venta (opcional)'),
          CampoTexto(
            controller: _nota,
            hint: 'Ej: apartado…',
            icono: Icons.sticky_note_2_rounded,
          ),
          const SizedBox(height: AppEspacio.sm),
        ],
      ),
      // Rediseño 1.20: barra fija con el TOTAL siempre visible
      // (en cualquier moneda; antes solo salía en CUP) y la
      // confirmación con las mismas condiciones de habilitado.
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
              AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total',
                        style: AppTexto.minuscula.copyWith(
                            color: AppColores.textoSecundario(
                                context))),
                    // F2B-04: la barra declara la condición de la
                    // venta (fiado / promo), no un cobro «normal».
                    if (_esFiado && _tipoComprador == 'cliente')
                      Text('FIADO · queda como deuda del cliente',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.errorTexto(context),
                              fontWeight: FontWeight.bold))
                    else if (_promoActiva &&
                        _tipoComprador == 'cliente')
                      Text('Con promo: mes gratis al pagar',
                          style: AppTexto.secundario.copyWith(
                              fontWeight: FontWeight.bold)),
                    Text(
                      textoTotalVenta(_total, _moneda,
                          _moneda == 'CUP' ? _tasaUsd : null),
                      style: AppTexto.titulo.copyWith(
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [
                          FontFeature.tabularFigures()
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppEspacio.md),
              if (stock < 1)
                Expanded(
                  child: Text('Sin stock: no se puede vender.',
                      style: AppTexto.secundario.copyWith(
                          color:
                              AppColores.errorTexto(context))),
                ),
              BotonPrimario(
                // F2B-02: el primer toque solo REVISAR (abre la
                // previa); quien confirma es el botón del diálogo.
                texto:
                    _guardando ? 'Registrando…' : 'Revisar venta',
                expandido: false,
                // Argón P1#2-parte: deshabilitado sin stock o si
                // la cantidad supera el stock (el pre-chequeo en
                // _confirmar cubre el mismo caso si el stock
                // cambia en caliente).
                onPressed: (_confirmando ||
                        _guardando ||
                        stock < 1 ||
                        _cantidad > stock)
                    ? null
                    : _confirmar,
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  /// Rediseño 1.20: resumen visible del comprador elegido
  /// («Comprador: María Pérez» / «Externo — Carlos» /
  /// «Cliente externo»), para no venderle a la persona
  /// equivocada por no revisar el selector.
  String get _resumenComprador {
    switch (_tipoComprador) {
      case 'cliente':
        return _clienteId == null
            ? 'Comprador: sin seleccionar'
            : 'Comprador: $_clienteNombre';
      case 'externo_nombre':
        final n = _compradorNombre.text.trim();
        return n.isEmpty
            ? 'Comprador: externo (sin nombre aún)'
            : 'Comprador: Externo — $n';
      case 'inscribir_nuevo':
        return 'Comprador: se inscribe como cliente nuevo';
      default:
        return 'Comprador: Cliente externo';
    }
  }

  /// Rediseño 1.20: miniatura del producto en la cabecera —
  /// mismo triestado que la lista (local → caché →
  /// placeholder), a 56 px. 1.34 Campo 2 (P-4): la foto la
  /// resuelve _resolverFotoMini en el State al abrir; el
  /// build solo pinta _fotoMini o el placeholder (P-1: la
  /// decodificación va acotada).
  Widget _miniFotoVenta() {
    // SL-6 (G05-13): la marca de «sin foto» es la única de
    // la casa (PlaceholderSuplemento), no una copia a mano.
    Widget placeholder() =>
        const PlaceholderSuplemento(alto: 56);
    // 1.36 H-B3 (136-756): la miniatura comparte el Hero de
    // la portada del detalle (mismo tag de la casa).
    return Hero(
      tag: tagHeroSuplemento(widget.suplemento['id']),
      child: SizedBox(
        width: 56,
        height: 56,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          child: _fotoMini != null
              ? Image.file(_fotoMini!,
                  fit: BoxFit.cover,
                  cacheWidth:
                      (56 * MediaQuery.devicePixelRatioOf(context))
                          .round(),
                  errorBuilder: (_, __, ___) => placeholder())
              : placeholder(),
        ),
      ),
    );
  }

  Widget _stepperCantidad(int stock) {
    return Tarjeta(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon:
                    const Icon(Icons.remove_circle_outline_rounded),
                onPressed: _cantidad > 1
                    ? () => setState(() => _cantidad--)
                    : null,
              ),
              Text('$_cantidad',
                  style: AppTexto.subtitulo
                      .copyWith(fontWeight: FontWeight.bold)),
              IconButton(
                icon: const Icon(Icons.add_circle_outline_rounded),
                onPressed: _cantidad < stock
                    ? () => setState(() => _cantidad++)
                    : null,
              ),
            ],
          ),
          Text(
            stock - _cantidad < 0
                ? 'Sin stock suficiente: quedan $stock unidades'
                : 'Quedan ${stock - _cantidad} unidades tras esta venta',
            style: AppTexto.secundario.copyWith(
                color: stock - _cantidad < 0
                    ? AppColores.errorTexto(context)
                    : AppColores.textoSecundario(context),
                fontWeight: stock - _cantidad < 0
                    ? FontWeight.bold
                    : FontWeight.normal),
          ),
        ],
      ),
    );
  }

  // 1.49 (A8d-11): el contenedor vive en
  // alertaPrecioDistintoSuplemento (componentes.dart).
  // Lote 1 Argón: el oficial convertido a la moneda de la
  // venta (antes mostraba el crudo con la moneda fija del
  // suplemento). 1.36 H-B3 (136-755): si no hay conversión,
  // el crudo se etiqueta con la moneda DEL SUPLEMENTO.
  Widget _alertaPrecio() => alertaPrecioDistintoSuplemento(
      _oficialEnMoneda != null
          ? '${fmtMonto(_oficialEnMoneda)} $_moneda'
          : '${fmtMonto(_precioOficial)} $_monedaSuplemento');

  // SL-6 (G05-12): la moneda se elige con el SelectorIron
  // de la casa, como el resto de selectores de la sección
  // (antes, ChoiceChip a pelo solo en esta pantalla). El
  // cambio sigue pasando por _cambiarMoneda (relleno del
  // oficial convertido y fiado apagado en USD, intactos).
  Widget _selectorMoneda() {
    return SelectorIron<String>(
      valor: _moneda,
      etiqueta: 'Moneda de la venta',
      tituloPanel: 'Moneda de la venta',
      opciones: const [
        OpcionSelector<String>('CUP', 'CUP'),
        OpcionSelector<String>('USD', 'USD'),
      ],
      alCambiar: (v) {
        if (v != null && v != _moneda) _cambiarMoneda(v);
      },
    );
  }

  Widget _selectorComprador() {
    return RadioGroup<String>(
      groupValue: _tipoComprador,
      onChanged: (v) {
        if (v == 'cliente') {
          _elegirCliente();
        } else if (v == 'inscribir_nuevo') {
          // 1.36 H-B3 (136-755): el radio se actualiza ANTES
          // de navegar (quedaba en la opción anterior durante
          // todo el flujo); si la inscripción no se completa,
          // el radio vuelve a donde estaba — «inscribir_nuevo»
          // no es un tipo de comprador confirmable aquí.
          final anterior = _tipoComprador;
          setState(() {
            _tipoComprador = 'inscribir_nuevo';
            // 20×20 T5 · m038a-03: el fiado se apaga
            // también en esta salida de «cliente» (como
            // en la de externo, A8d-17): latente,
            // reaparecía encendido al volver a cliente
            // con el switch en su valor crudo.
            _esFiado = false;
          });
          _irAInscripcionVenta().then((hecho) {
            if (!hecho && mounted) {
              setState(() => _tipoComprador = anterior);
            }
          });
        } else if (v != null) {
          // 1.50 A8d-17: al pasar a comprador externo el
          // fiado se apaga — no queda latente para reaparecer
          // al volver a «cliente» ni para atrapar la venta.
          setState(() {
            _tipoComprador = v;
            _esFiado = false;
          });
        }
      },
      child: Column(
        children: [
          RadioListTile<String>(
            value: 'cliente',
            activeColor: AppColores.naranja,
            title: GestureDetector(
              onTap: _elegirCliente,
              child: Text(
                  _clienteId == null
                      ? 'Cliente del gym — toca para seleccionar'
                      : 'Cliente: $_clienteNombre — toca para cambiar',
                  style: AppTexto.cuerpo),
            ),
            // 1.36 H-B3 (136-756): mientras el padrón carga,
            // el selector muestra el spinner.
            secondary: _eligiendoCliente
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : _clienteId == null
                    ? IconButton(
                        icon: Icon(Icons.person_search_rounded,
                            color:
                                AppColores.textoSecundario(context)),
                        onPressed: _elegirCliente,
                        tooltip: 'Seleccionar cliente',
                      )
                    : null,
          ),
          const RadioListTile<String>(
            value: 'externo_nombre',
            activeColor: AppColores.naranja,
            title: Text('Externo (con nombre)',
                style: AppTexto.cuerpo),
          ),
          if (_tipoComprador == 'externo_nombre')
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg,
                  0,
                  AppEspacio.lg,
                  AppEspacio.sm),
              child: CampoTexto(
                controller: _compradorNombre,
                hint: 'Nombre del comprador',
                icono: Icons.person_outline_rounded,
                onChanged: (_) => setState(() {}),
              ),
            ),
          const RadioListTile<String>(
            value: 'externo_generico',
            activeColor: AppColores.naranja,
            title: Text('Cliente externo',
                style: AppTexto.cuerpo),
            subtitle: Text(
                'Venta rápida sin identificar',
                style: AppTexto.secundario),
          ),
          RadioListTile<String>(
            value: 'inscribir_nuevo',
            activeColor: AppColores.naranja,
            title: Text('Inscribir como cliente nuevo',
                style: AppTexto.cuerpo),
            subtitle: Text(
                'Inscribe al comprador y registra la venta en una sola operación',
                style: AppTexto.secundario),
            secondary: Icon(Icons.person_add_rounded,
                color: AppColores.textoSecundario(context)),
          ),
        ],
      ),
    );
  }
}

/// v1.3.7: diálogo de selección de cliente con búsqueda.
/// Pedido de Jc: no solo el listado fijo, poder buscar por nombre.
class _DialogoBuscarCliente extends StatefulWidget {
  final List<Map<String, dynamic>> clientes;
  const _DialogoBuscarCliente({required this.clientes});

  @override
  State<_DialogoBuscarCliente> createState() => _DialogoBuscarClienteState();
}

class _DialogoBuscarClienteState extends State<_DialogoBuscarCliente> {
  final _ctrl = TextEditingController();
  final _foco = FocusNode();

  @override
  void initState() {
    super.initState();
    // CampoTexto no trae autofocus: se pide el foco al montar
    // (el diálogo sigue abriendo con el buscador listo).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _foco.requestFocus();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _foco.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _ctrl.text.trim().toLowerCase();
    final filtrados = q.isEmpty
        ? widget.clientes
        : widget.clientes.where((c) {
            final n = '${c['nombre'] ?? ''}'.toLowerCase();
            return n.contains(q);
          }).toList();
    return DialogoApp(
      titulo: 'Cliente del gym',
      iconoTitulo: Icons.person_search_rounded,
      contenido: SizedBox(
        width: double.maxFinite,
        // F2B-03: el alto se adapta a la pantalla/teclado, no fijo.
        height: (MediaQuery.of(context).size.height * 0.55)
            .clamp(280.0, 420.0),
        child: Column(
          children: [
            // 1.36 H-B3 (136-756): buscador con el CampoTexto
            // de la casa y vacío con EstadoVacio (antes un
            // TextField con decoración propia y un «Sin
            // resultados» plano).
            CampoTexto(
              controller: _ctrl,
              focusNode: _foco,
              hint: 'Buscar por nombre…',
              icono: Icons.search_rounded,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            // F2B-03: cuántos coinciden, sin recorte silencioso.
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                filtrados.isEmpty
                    ? 'Sin coincidencias'
                    : '${filtrados.length} cliente(s) coinciden',
                style: AppTexto.secundario,
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: filtrados.isEmpty
                  ? const EstadoVacio(
                      sinMarco: true,
                      icono: Icons.search_off_rounded,
                      titulo: 'Sin resultados',
                      subtitulo:
                          'Ningún cliente activo coincide con esa búsqueda.',
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtrados.length,
                      itemBuilder: (_, i) {
                        final c = filtrados[i];
                        // Cliente protegido (2026-10-26, A3) +
                        // P-GES-54 + 1.49 (A8d-13): la fila es
                        // la compartida
                        // FilaClienteBuscadorSuplemento — el
                        // protegido se intercepta en el acto
                        // con candado + aviso (el diálogo queda
                        // abierto); el servidor rechazaría la
                        // venta de todos modos.
                        return FilaClienteBuscadorSuplemento(
                          cliente: c,
                          alElegir: (elegido) =>
                              Navigator.pop(context, elegido),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }
}
