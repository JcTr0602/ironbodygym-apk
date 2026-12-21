// Ficha del suplemento (v1.2.1).
//
// Al tocar un producto del catálogo se abre su detalle: foto grande,
// descripción, precio en su moneda (CUP o USD según el suplemento) y,
// si es USD, su equivalente en CUP según la tasa del
// día, categoría y stock. Acciones: Vender, Venta rápida y Compartir.
//
// También expone los helpers reutilizables [ventaRapidaSuplemento] y
// [compartirSuplemento] para usarlos desde la lista.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app_log.dart';
import '../auth.dart';
import '../cliente_protegido.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tipos_pago.dart';
import '../permisos_entrenador.dart';
import 'permisos_ui.dart';
import '../servicios.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'aviso_duplicado.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'reporte_margenes.dart';
import 'suplementos.dart';
import 'tarjetas_wa.dart';
import 'venta_suplemento.dart';
import 'widgets.dart';
import '../errores_sync.dart';

/// Venta rápida rediseñada (v1.3.4, pedido Jc 2026-10-16).
///
/// Diálogo "Vender <producto>" con cantidad y precio (oficial por defecto)
/// + buscador de cliente del gym:
/// - CON cliente seleccionado y promo `promo_suplementos` activa: la venta
///   queda asociada (`comprador_tipo: 'cliente'`, `cliente_id`) y SÍ aplica
///   la promo de 1 mes gratis (el servidor la procesa en
///   `_op_venta_suplemento`).
/// - SIN cliente: advertencia imposible de pasar por alto + aceptación
///   explícita (checkbox); la venta sale como `externo`, sin promo.
///
/// Devuelve true si se registró la venta. Usa el camino único
/// `registrarVentaSuplemento` (transacción atómica: stock JSON + op).
/// 20×20 T5 · m020-02: apertura ÚNICA de la venta rápida
/// compartida — un doble toque (tarjeta, detalle, ficha)
/// apilaba dos diálogos y dos ventas; la guarda vive en
/// la función compartida, se toma síncrona y se suelta
/// al cerrar el flujo.
bool _ventaRapidaEnCurso = false;

Future<bool> ventaRapidaSuplemento(
    BuildContext context, Map<String, dynamic> s,
    [double? tasaUsd, int? clienteId, String? clienteNombre]) async {
  if (_ventaRapidaEnCurso) return false;
  _ventaRapidaEnCurso = true;
  try {
    return await _ventaRapidaSuplementoReal(
        context, s, tasaUsd, clienteId, clienteNombre);
  } finally {
    _ventaRapidaEnCurso = false;
  }
}

Future<bool> _ventaRapidaSuplementoReal(
    BuildContext context, Map<String, dynamic> s,
    [double? tasaUsd, int? clienteId, String? clienteNombre]) async {
  // Yunque B (YB-SER-01): el servidor exige
  // can_vender_suplementos para venta_suplemento. Esta es
  // la función compartida de venta rápida (detalle,
  // catálogo, ficha): la guarda vive aquí dentro (H-02) y
  // ningún llamador vende sin permiso enseñando éxito.
  if (!await permisoOperativoOkConRefresco(context,
      () => PermisosEntrenador().canVenderSuplementos,
      'vender suplementos')) {
    return false;
  }
  if (!context.mounted) return false;
  // 1.39 (G4-03): inactivo o eliminado no se vende, aunque
  // tenga stock (la transacción de negocio también lo
  // rechaza; aquí se avisa sin abrir el diálogo).
  if (estadoStockSuplemento(s) == EstadoStockSuplemento.inactivo) {
    mostrarSnack(context,
        'Este suplemento está inactivo: no se puede vender',
        significado: SignificadoChip.alerta);
    return false;
  }
  final stock = (s['stock'] as num?)?.toInt() ?? 0;
  if (stock <= 0) {
    mostrarSnack(context, 'Sin stock disponible para venta rápida', significado: SignificadoChip.alerta);
    return false;
  }
  if (!context.mounted) return false;
  final res = await showDialog<bool>(
    context: context,
    // 1.50 A8d-20: la barrera no cierra el diálogo — cerrar
    // a mitad de un guardado se leía como «no vendí» y
    // provocaba reventa. Cancelar sigue vivo antes de
    // confirmar (y el PopScope del diálogo bloquea Atrás
    // mientras _guardando).
    barrierDismissible: false,
    // 1.23 AT-15: la tasa que los llamadores ya pasaban se
    // perdía aquí y la venta rápida en USD viajaba sin ella
    // (el servidor la exige para valorar la venta).
    builder: (ctx) => _DialogoVentaRapida(
        sup: s,
        stock: stock,
        tasaUsd: tasaUsd,
        clienteInicialId: clienteId,
        clienteInicialNombre: clienteNombre),
  );
  // 1.35 (UI-02): la venta rápida guardada se siente.
  if (res == true) Tacto.confirmacion();
  return res == true;
}

/// Diálogo de venta rápida: cantidad + precio + selector de cliente.
///
/// Diseñado para que el vendedor no pierda la promo por accidente: el
/// selector de cliente es visible y, sin cliente, la advertencia de
/// "sin promo" exige aceptación explícita antes de confirmar.
/// 1.36 H-B3 (136-752): el mensaje de «margen no calculable»
/// nombra lo que FALTA de verdad — antes decía «Sin costo
/// registrado» también cuando el que faltaba era el precio.
String mensajeSinMargenSuplemento({
  required bool faltaCosto,
  required bool faltaPrecio,
}) {
  if (faltaCosto && faltaPrecio) {
    return 'Sin costo ni precio registrados: el margen no se '
        'puede calcular.';
  }
  if (faltaCosto) {
    return 'Sin costo registrado: el margen no se puede calcular.';
  }
  return 'Sin precio registrado: el margen no se puede calcular.';
}

class _DialogoVentaRapida extends StatefulWidget {
  final Map<String, dynamic> sup;
  final int stock;
  // 1.23 AT-15: tasa del día para valorar la venta en USD.
  final double? tasaUsd;
  // 1.25 T12: cliente preseleccionado (desde Buscar: el
  // deslizable «Venta» actúa sobre ESE cliente).
  final int? clienteInicialId;
  final String? clienteInicialNombre;

  const _DialogoVentaRapida(
      {required this.sup,
      required this.stock,
      this.tasaUsd,
      this.clienteInicialId,
      this.clienteInicialNombre});

  @override
  State<_DialogoVentaRapida> createState() =>
      _DialogoVentaRapidaState();
}

class _DialogoVentaRapidaState extends State<_DialogoVentaRapida> {
  int _cantidad = 1;
  final _precio = TextEditingController();
  final _notaPrecio = TextEditingController();
  // 1.25 T91: la venta rápida converge con la completa:
  // nota libre y fiado (la función de negocio ya los
  // soportaba; solo la completa los ofrecía).
  final _nota = TextEditingController();
  bool _esFiado = false;
  // P-GES-04 (1.48): método de pago de la venta rápida, SIN
  // preselección: obligatorio en ventas pagadas; el fiado
  // va sin método.
  String? _metodoPago;
  final _busqueda = TextEditingController();

  int? _clienteId;
  String _clienteNombre = '';
  bool _promoActiva = false;
  bool _aceptaSinPromo = false;
  bool _guardando = false;
  // (1.36 H-B3 136-751) la antigua _confirmandoPrecio se
  // fundió en _guardando: una sola bandera de envío desde
  // el primer toque de Confirmar hasta el pop.
  // (1.36 H-A2 136-750) la promo y los clientes cargan async:
  // hasta que _cargar termina (o falla), Confirmar está
  // bloqueado — antes se podía vender con la promo aún sin
  // leer (se perdía el mes gratis) o sin clientes cargados.
  bool _cargandoDatos = true;
  String? _errorCargaDatos;
  List<Map<String, dynamic>> _clientes = [];

  // Lote 1 Argón: lectura estricta del oficial, igual que la pantalla
  // de venta. Antes caía al campo legado `precio` y la venta rápida
  // precargaba un valor distinto al que muestra el detalle.
  // F2B-01: la venta rápida lee el MISMO precio visible que la
  // ficha pinta (precioVisibleSuplemento: oficial → legado →
  // ninguno). Sin precio visible, _precioOficial vale 0 solo
  // como centinela y la UI dice «Consultar precio»: nunca se
  // fabrica un «0.00» vendible.
  double get _precioOficial =>
      precioVisibleSuplemento(widget.sup).precio ?? 0;

  bool get _sinPrecioVisible =>
      precioVisibleSuplemento(widget.sup).precio == null;

  /// v1.4.6: la venta rápida se registra en la moneda del
  /// suplemento (antes 'USD' fijo: un suplemento en CUP habría
  /// quedado vendido como si fuera en USD).
  String get _monedaSup => LocalDb.monedaDe(widget.sup);

  // Autoauditoría 1.22 #2 (clase N-2): precio no finito = sin
  // precio (NaN hacía _puedeVender true y la venta rápida
  // operaba con NaN hasta reventar en los centavos).
  double? get _precioVenta {
    // 20×20 T5 · m035-05/m049b-04: parser ÚNICO de la
    // casa (parsearMontoTeclado): «1.500» y «1,500» son
    // mil quinientos — el tryParse con coma→punto los
    // leía como 1.5 (factor 1000 silencioso).
    final v = parsearMontoTeclado(_precio.text);
    return (v != null && v.isFinite) ? v : null;
  }

  /// v1.3.4 (candado a): comparación en centavos enteros.
  bool get _precioDifiere {
    final p = _precioVenta;
    if (p == null) return false;
    return precioDifiereEnCentavos(p, _precioOficial);
  }

  bool get _conCliente => _clienteId != null;

  List<Map<String, dynamic>> get _coincidencias {
    final q = _busqueda.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _clientes
        .where(
            (c) => '${c['nombre'] ?? ''}'.toLowerCase().contains(q))
        .toList();
  }

  bool get _puedeConfirmar {
    // (136-750) sin promo/clientes cargados (o con su carga
    // fallida) no se confirma.
    if (_cargandoDatos || _errorCargaDatos != null) return false;
    if (_guardando) return false;
    final p = _precioVenta;
    if (p == null || p <= 0) return false;
    if (_cantidad < 1 || _cantidad > widget.stock) return false;
    // Sin cliente: la advertencia debe aceptarse
    // explícitamente — solo si la promo está activa
    // (136-752: sin promo no hay advertencia que aceptar).
    if (!_conCliente && _promoActiva && !_aceptaSinPromo) return false;
    // P-GES-04: venta pagada sin método elegido no se
    // confirma (el fiado efectivo no lleva método).
    final fiadoEfectivo = _esFiado && _conCliente && _monedaSup == 'CUP';
    if (!fiadoEfectivo && _metodoPago == null) return false;
    // Candado b: precio distinto + no dueño → nota_precio obligatoria.
    if (_precioDifiere &&
        !AuthService().isOwner &&
        _notaPrecio.text.trim().length < 5) {
      return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    // B3-Invariante: el precio propone SIEMPRE el oficial, jamás
    // ultimo_precio.
    _precio.text = _sinPrecioVisible ? '' : fmtMontoEditable(_precioOficial);
    // 1.25 T12: si la venta viene de la fila de un cliente
    // (Buscar), ese cliente nace elegido; cambiarlo sigue
    // siendo posible en el selector de siempre.
    _clienteId = widget.clienteInicialId;
    // 20×20 T5 · m032a-01: id y nombre iniciales son UNA
    // pareja — un nombre sin id (o al revés) no nace como
    // comprador fantasma: sin id no hay nombre que adoptar.
    _clienteNombre = widget.clienteInicialId == null
        ? ''
        : (widget.clienteInicialNombre ?? '');
    _cargar();
  }

  Future<void> _cargar() async {
    // (136-750) si LocalDb falla, el diálogo lo dice con
    // reintento en vez de vender a ciegas sin promo ni clientes.
    try {
      final aj = await LocalDb.instance.getAjustes();
      final clientes = await LocalDb.instance.allMirror('clientes');
      if (!mounted) return;
      setState(() {
        // Yunque 3 (K6-3): lector tolerante de flags A2-D2.
        _promoActiva = flagAjusteTolerante(aj['promo_suplementos']);
        _clientes = clientes
            .where((c) => (c['estado'] as String?) == 'activo')
            .toList()
          ..sort(compararPorNombre);
        // P-GES-54: el cliente PRESELECCIONADO se valida
        // contra la lista cargada — si ya no está activo (o
        // no existe en este teléfono), la selección se retira
        // en vez de vender a nombre de una foto vieja.
        if (_clienteId != null &&
            !_clientes
                .any((c) => (c['id'] as num?)?.toInt() == _clienteId)) {
          _clienteId = null;
          _clienteNombre = '';
        }
        // 1.49 DIN2-4-06 (b): el preseleccionado también se
        // revalida contra la vista PROTEGIDA (el toque en la
        // lista sí bloquea protegidos; la preselección no lo
        // hacía y la venta a un protegido rebotaba en el
        // servidor tras descontar stock local).
        if (_clienteId != null) {
          final preseleccionado = _clientes
              .where(
                  (c) => (c['id'] as num?)?.toInt() == _clienteId)
              .firstOrNull;
          if (preseleccionado != null &&
              esVistaProtegida(preseleccionado)) {
            _clienteId = null;
            _clienteNombre = '';
          }
        }
        _cargandoDatos = false;
        _errorCargaDatos = null;
      });
    } catch (e) {
      AppLog.error('detalle_suplemento', 'venta_rapida_cargar_fallo',
          d: '$e');
      if (!mounted) return;
      setState(() {
        _cargandoDatos = false;
        _errorCargaDatos = 'No se pudieron cargar la promo ni '
            'los clientes de este teléfono.';
      });
    }
  }

  @override
  void dispose() {
    _precio.dispose();
    _notaPrecio.dispose();
    _nota.dispose();
    _busqueda.dispose();
    super.dispose();
  }

  Future<void> _confirmar() async {
    if (!_puedeConfirmar || _guardando) return;
    // 1.36 H-B3 (136-751): UNA sola bandera de envío, activa
    // desde el primer toque hasta el pop — cubre la vista
    // previa, el aviso de duplicado y el guardado. Antes
    // _confirmandoPrecio se liberaba al cerrar la vista
    // previa y _guardando nacía tras el aviso de duplicado:
    // entre ambos diálogos las dos estaban en false y un
    // segundo toque abría otra alta.
    setState(() => _guardando = true);
    try {
      await _confirmarTrasBandera();
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _confirmarTrasBandera() async {
    // 1.25 T91: la confirmación ES la vista previa del
    // comprobante, como en la venta completa (v1.8.1):
    // el mismo texto que recibirá el cliente, con el
    // aviso de precio distinto dentro si lo hay. Antes
    // la rápida solo confirmaba aparte cuando el precio
    // difería, y sin comprobante.
    final ok = await _confirmarConVistaPrevia();
    if (!ok || !mounted) return;
    // T16 (1.20, FIN-16 de Argón): la venta rápida también pasa
    // por el detector de duplicados, con la misma huella que la
    // venta completa (suplemento + cantidad + precio unitario).
    final sidPre = (widget.sup['id'] as num?)?.toInt();
    if (sidPre != null) {
      final centavosUnit = (_precioVenta! * 100).round();
      final fiadoRapida =
          _esFiado && _conCliente && _monedaSup == 'CUP';
      final sigue = await confirmarSiPareceDuplicado(
        context,
        tipo: 'venta_suplemento',
        coincide: (p) => huellaVentaSuplementoCoincide(
          p,
          suplementoId: sidPre,
          cantidad: _cantidad,
          precioVentaCentavos: centavosUnit,
          clienteId: _conCliente ? _clienteId : null,
          metodoPago: fiadoRapida ? null : _metodoPago,
          esFiado: fiadoRapida,
        ),
        descripcion:
            'una venta de ${widget.sup['nombre']} x$_cantidad',
      );
      if (!sigue || !mounted) return;
    }
    // (136-750) el stock se RELEE del espejo al confirmar: la
    // foto del widget pudo quedar vieja (otra venta, un ajuste)
    // y vender sobre ella descuenta un stock que ya no hay.
    {
      final sidStock = (widget.sup['id'] as num?)?.toInt();
      if (sidStock != null) {
        // 1.49 (A8d-03): el stock se relee por PK, no con el
        // espejo entero de suplementos.
        final filas = await LocalDb.instance
            .mirrorPorIds('suplementos', [sidStock]);
        final fila = filas
            .where((f) => (f['id'] as num?)?.toInt() == sidStock)
            .firstOrNull;
        final stockVigente =
            (fila?['stock'] as num?)?.toInt() ?? widget.stock;
        if (!mounted) return;
        if (_cantidad > stockVigente) {
          mostrarSnack(context,
              'El stock cambió: quedan $stockVigente. Ajusta la cantidad.',
              significado: SignificadoChip.error);
          return;
        }
      }
    }
    // (136-751) sin segundo setState de _guardando: la
    // bandera la posee _confirmar de principio a fin.
    try {
      final sid = (widget.sup['id'] as num?)?.toInt();
      if (sid == null) throw Exception('Suplemento sin identificador');
      final notaPrecio = _notaPrecio.text.trim();
      await registrarVentaSuplemento(
        suplementoId: sid,
        cantidad: _cantidad,
        precioOficial: _precioOficial,
        precioVenta: _precioVenta!,
        moneda: _monedaSup,
        // 1.23 AT-15: sin esto, la venta rápida en USD caía al
        // centinela 1.0 (registrarVentaSuplemento ahora la
        // exige y lanza si falta: el catch de abajo lo muestra).
        usdTasa: widget.tasaUsd,
        compradorTipo: _conCliente ? 'cliente' : 'externo',
        clienteId: _clienteId,
        compradorNombre:
            _conCliente ? _clienteNombre : 'Cliente externo',
        // T91: la nota del vendedor viaja con la marca
        // del camino (la trazabilidad del extracto no
        // cambia); sin nota, la marca a secas.
        nota: _nota.text.trim().isEmpty
            ? 'venta rápida'
            : 'venta rápida · ${_nota.text.trim()}',
        notaPrecio:
            _precioDifiere && notaPrecio.isNotEmpty ? notaPrecio : null,
        // T91: fiado como en la completa (solo con
        // cliente; la función de negocio lo exige).
        // G#22: y solo en CUP (defensa en el consumo,
        // además de no ofrecer el switch en USD).
        esFiado: _esFiado && _conCliente && _monedaSup == 'CUP',
        // P-GES-04: el método viaja en la op; el fiado, sin
        // método.
        metodoPago: (_esFiado && _conCliente && _monedaSup == 'CUP')
            ? null
            : _metodoPago,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        AppLog.error('detalle_suplemento', 'registrar_venta_fallo', d: '$e');
        mostrarSnack(context, 'No se registró la venta: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
    }
  }

  /// 1.25 T91: ventana de revisión con el comprobante
  /// tal y como lo recibirá el cliente (la misma
  /// función pura y la misma burbuja que la venta
  /// completa, v1.8.1). Devuelve true solo si el
  /// vendedor confirma.
  Future<bool> _confirmarConVistaPrevia() async {
    final precio = _precioVenta!;
    final total = precio * _cantidad;
    // G#22: la vista previa tampoco anuncia fiado en USD.
    final esFiado = _esFiado && _conCliente && _monedaSup == 'CUP';
    final conPromo = conPromoVentaSuplemento(
      promoActiva: _promoActiva,
      tipoComprador: _conCliente ? 'cliente' : 'externo',
      esFiado: esFiado,
    );
    String? nuevoVencimiento;
    if (conPromo) {
      final cli = _clientes.cast<Map<String, dynamic>?>()
          .firstWhere(
            (c) => (c?['id'] as num?)?.toInt() == _clienteId,
            orElse: () => null,
          );
      final hasta = '${cli?['pagado_hasta'] ?? ''}'.trim();
      nuevoVencimiento =
          previewHasta(hasta.isEmpty ? null : hasta, 1);
    }
    final texto = textoComprobanteCompra(
      nombreProducto: '${widget.sup['nombre'] ?? ''}',
      cantidad: _cantidad,
      precio: precio,
      moneda: _monedaSup,
      total: total,
      nombreComprador:
          _conCliente ? _clienteNombre : 'Cliente externo',
      fechaIso: hoyHabanaIso(),
      conPromo: conPromo,
      nuevoVencimientoIso: nuevoVencimiento,
      esFiado: esFiado,
      // P-GES-04: el comprobante dice el método real; el
      // fiado sale como Fiado, sin método.
      metodo: esFiado ? null : _metodoPago,
      vendedor: AuthService().displayName,
    );
    if (!mounted) return false;
    // 1.49 (A8d-09): la ventana vive en
    // confirmarVentaConVistaPrevia (componentes.dart),
    // compartida con la venta completa; este flujo aporta
    // su texto y su aviso (con su emoji y su formato).
    return confirmarVentaConVistaPrevia(
      context,
      textoComprobante: texto,
      avisoPrecioDistinto: _precioDifiere
          ? '⚠️ Precio distinto al oficial '
              '(${fmtPrecioCasa(_precioOficial)} $_monedaSup).'
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.50 A8d-20: mientras se registra, Atrás no cierra.
    return PopScope(
      canPop: !_guardando,
      child: DialogoApp(
      titulo: 'Vender ${widget.sup['nombre'] ?? 'suplemento'}',
      iconoTitulo: Icons.flash_on_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Precio oficial: ${fmtPrecioCasa(_precioOficial)} $_monedaSup',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: AppEspacio.md),
            _stepperCantidad(),
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: _precio,
              etiqueta: 'Precio por unidad ($_monedaSup)',
              teclado: const TextInputType.numberWithOptions(
                  decimal: true),
              onChanged: (_) => setState(() {}),
            ),
            if (_precioDifiere) _alertaPrecio(),
            if (_precioDifiere) ...[
              const SizedBox(height: AppEspacio.sm),
              CampoTexto(
                controller: _notaPrecio,
                etiqueta: AuthService().isOwner
                    ? 'Motivo del precio distinto (opcional para el dueño)'
                    : 'Motivo del precio distinto (obligatorio)',
                hint: 'Ej: Autorizado por Jc',
                icono: Icons.edit_note_rounded,
                // F2B-02: el motivo que apaga Confirmar se dice
                // JUNTO al campo, con su contador en vivo.
                errorText: (!AuthService().isOwner &&
                        _notaPrecio.text.trim().length < 5)
                    ? 'Faltan ${5 - _notaPrecio.text.trim().length} '
                        'caracteres para poder confirmar'
                    : null,
                onChanged: (_) => setState(() {}),
              ),
            ],
            const EncabezadoSeccion(
                titulo: 'Cliente del gym (opcional)'),
            if (!_conCliente) ...[
              CampoTexto(
                controller: _busqueda,
                hint: 'Buscar cliente por nombre…',
                icono: Icons.person_search_rounded,
                onChanged: (_) => setState(() {}),
              ),
              ..._coincidencias.map((c) {
                    // Argón #9 (ALTO): venta rápida sin candado A3:
                    // un cliente protegido se podía asociar aquí y
                    // el servidor rechazaba la venta en el sync, con
                    // el stock ya descontado. Igual que
                    // venta_suplemento.dart: candado + aviso, sin
                    // seleccionar.
                    // P-GES-54 + 1.49 (A8d-13): la fila es la
                    // compartida FilaClienteBuscadorSuplemento
                    // (avatar, nombre, teléfono y «Protegido»
                    // en palabra; el protegido se intercepta
                    // con candado + aviso, sin seleccionar).
                    return FilaClienteBuscadorSuplemento(
                      cliente: c,
                      conIconoAlta: true,
                      paddingCero: true,
                      alElegir: (elegido) {
                        setState(() {
                          _clienteId =
                              (elegido['id'] as num?)?.toInt();
                          _clienteNombre = '${elegido['nombre'] ?? ''}';
                          _busqueda.clear();
                        });
                      },
                    );
                  }),
            ] else
              _clienteSeleccionado(),
            const SizedBox(height: AppEspacio.sm),
            // (136-750) carga de promo/clientes en curso o
            // fallida: se dice aquí y Confirmar queda bloqueado.
            if (_cargandoDatos)
              const Text('Cargando promo y clientes…',
                  style: AppTexto.secundario)
            else if (_errorCargaDatos != null) ...[
              Text(_errorCargaDatos!,
                  style: AppTexto.cuerpo.copyWith(
                      color: AppColores.errorTexto(context))),
              TextButton.icon(
                onPressed: () => setState(() {
                  _cargandoDatos = true;
                  _errorCargaDatos = null;
                  _cargar();
                }),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Reintentar'),
              ),
            ],
            // La promo solo aplica con cliente asociado.
            // (136-750 + regla de Jc) con FIADO activo la promo
            // NO aplica nunca: el aviso de «mes gratis» se
            // oculta y se dice lo contrario, sin ambigüedad.
            if (_conCliente && _promoActiva && !_esFiado)
              _infoPromo()
            else if (_conCliente && _promoActiva && _esFiado)
              const Text(
                'Venta fiada: no aplica la promo de 1 mes gratis.',
                style: AppTexto.secundario,
              )
            else if (!_conCliente && _promoActiva)
              // 1.36 H-B3 (136-752): la advertencia de promo
              // solo existe si la promo está ACTIVA — con la
              // promo apagada no hay nada que advertir ni que
              // aceptar.
              _advertenciaSinPromo(),
            // 1.25 T91: fiado y nota, como en la venta
            // completa (el fiado exige cliente y apaga
            // la promo, misma regla de negocio).
            // G#22 (Hy4): el fiado SOLO existe en CUP
            // (regla 1.15 V1 de la venta completa,
            // mostrarSwitchFiadoVenta): con un suplemento
            // en USD el switch ni se ofrece — la rápida lo
            // enseñaba sin mirar la moneda y el servidor
            // aceptaba el fiado en USD.
            if (_conCliente && _monedaSup == 'CUP') ...[
              const SizedBox(height: AppEspacio.sm),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fiado (se cobra después)'),
                subtitle: const Text(
                    'No cuenta como cobrado hasta saldarse y no aplica la promo.'),
                value: _esFiado,
                onChanged: _guardando
                    ? null
                    : (v) => setState(() => _esFiado = v),
              ),
            ],
            // P-GES-04: método obligatorio en la venta pagada.
            if (!(_esFiado && _conCliente && _monedaSup == 'CUP')) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text('Método de pago:'),
              const SizedBox(height: AppEspacio.xs),
              Row(
                children: [
                  ChoiceChip(
                    label: const Text('Efectivo'),
                    avatar:
                        const Icon(Icons.payments_rounded, size: 18),
                    selected: _metodoPago == 'efectivo',
                    onSelected: _guardando
                        ? null
                        : (_) =>
                            setState(() => _metodoPago = 'efectivo'),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  ChoiceChip(
                    label: const Text('Transferencia'),
                    avatar: const Icon(Icons.smartphone_rounded,
                        size: 18),
                    selected: _metodoPago == 'transferencia',
                    onSelected: _guardando
                        ? null
                        : (_) => setState(
                            () => _metodoPago = 'transferencia'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppEspacio.sm),
            CampoTexto(
              controller: _nota,
              etiqueta: 'Nota de la venta (opcional)',
              hint: 'Ej: lo recoge el viernes',
              icono: Icons.sticky_note_2_rounded,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      // SL-6 (G05-5/G05-7): total y confirmar viven en la
      // barra inferior FIJA del diálogo (las acciones de
      // DialogoApp no ruedan con el contenido ni las tapa
      // el teclado, como pasaba con el total dentro del
      // scroll), y «Confirmar venta» es el BotonPrimario de
      // la casa, igual que en la venta completa.
      acciones: [
        _totalFijoRapida(),
        TextButton(
          onPressed:
              _guardando ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        BotonPrimario(
          texto: _guardando ? 'Registrando…' : 'Confirmar venta',
          expandido: false,
          onPressed: _puedeConfirmar ? _confirmar : null,
        ),
      ],
    ),
    );
  }

  /// SL-6 (G05-5): el total de la rápida en su barra fija:
  /// compacto (etiqueta + importe en vivo), sin la tarjeta
  /// que antes rodaba dentro del scroll.
  Widget _totalFijoRapida() {
    final p = _precioVenta;
    return Padding(
      padding: const EdgeInsets.only(right: AppEspacio.sm),
      child: Text(
        p == null
            ? 'Total: —'
            // 1.37 (137-23, ADJ-09): fmtMonto, no el `.00` crudo.
            : 'Total: ${fmtMonto(p * _cantidad)} $_monedaSup',
        style: AppTexto.subtitulo
            .copyWith(color: AppColores.naranja),
      ),
    );
  }

  Widget _stepperCantidad() {
    return Tarjeta(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.remove_circle_outline_rounded),
                onPressed: _cantidad > 1 && !_guardando
                    ? () => setState(() => _cantidad--)
                    : null,
              ),
              Text('$_cantidad', style: AppTexto.displayPequeno),
              IconButton(
                icon: const Icon(Icons.add_circle_outline_rounded),
                onPressed: _cantidad < widget.stock && !_guardando
                    ? () => setState(() => _cantidad++)
                    : null,
              ),
              const SizedBox(width: AppEspacio.sm),
              Text('de ${widget.stock} disp.', style: AppTexto.secundario),
            ],
          ),
          // SL-6 (G05-14): la misma frase de la venta
          // completa — el stock que quedará tras vender.
          Text(
            'Quedan ${widget.stock - _cantidad} unidades tras esta venta',
            style: AppTexto.minuscula,
          ),
        ],
      ),
    );
  }

  // 1.49 (A8d-11): el contenedor vive en
  // alertaPrecioDistintoSuplemento (componentes.dart).
  Widget _alertaPrecio() => alertaPrecioDistintoSuplemento(
      '${fmtPrecioCasa(_precioOficial)} $_monedaSup');

  Widget _clienteSeleccionado() {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      decoration: BoxDecoration(
        color: AppColores.exito.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.exito.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.person_rounded, color: AppColores.exito),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(_clienteNombre, style: AppTexto.cuerpo),
          ),
          IconButton(
            icon: const Icon(Icons.clear_rounded),
            tooltip: 'Quitar cliente',
            onPressed: _guardando
                ? null
                : () => setState(() {
                      _clienteId = null;
                      _clienteNombre = '';
                      _aceptaSinPromo = false;
                      _esFiado = false;
                    }),
          ),
        ],
      ),
    );
  }

  Widget _infoPromo() {
    return Container(
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.exito.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.exito.withValues(alpha: 0.4)),
      ),
      child: const Row(
        children: [
          Icon(Icons.card_giftcard_rounded, color: AppColores.exito),
          SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              'Se le asignará 1 mes de mensualidad gratis (promo activa).',
              style: AppTexto.secundario,
            ),
          ),
        ],
      ),
    );
  }

  /// Advertencia imposible de pasar por alto: sin cliente no hay promo,
  /// y hay que aceptarlo explícitamente para poder confirmar.
  Widget _advertenciaSinPromo() {
    return Container(
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.alerta.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded,
                  color: AppColores.alerta),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(
                  'Venta rápida: no se asocia ningún cliente del gym, '
                  'por lo que NO aplica la promo de 1 mes gratis por compra.',
                  style: AppTexto.cuerpo
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          // Cierre §17 (×30): el tile va sobre un Material
          // transparente PROPIO. Sin él, Flutter avisa (y en
          // debug afirma) que el fondo y la tinta del
          // CheckboxListTile caen tras la caja tintada de la
          // advertencia y pueden no verse: la aserción
          // «ListTile background color» que D5 documentó.
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              value: _aceptaSinPromo,
              onChanged: _guardando
                  ? null
                  : (v) =>
                      setState(() => _aceptaSinPromo = v == true),
              title: const Text(
                'Entiendo: esta venta no aplica la promo',
                style: AppTexto.secundario,
              ),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// 1.39 (G-A-37): formato de la casa para pintar un
/// precio al cliente: miles con punto y decimales con
/// coma, siempre dos decimales («1.500,50»). PURA.
String fmtPrecioCasa(double v) {
  final signo = v < 0 ? '-' : '';
  final centavos = (v.abs() * 100).round();
  final entero = '${centavos ~/ 100}';
  final dec = (centavos % 100).toString().padLeft(2, '0');
  final buf = StringBuffer(signo);
  for (var i = 0; i < entero.length; i++) {
    if (i > 0 && (entero.length - i) % 3 == 0) buf.write('.');
    buf.write(entero[i]);
  }
  return '$buf,$dec';
}

/// Comparte la info del suplemento (foto + precio) por WhatsApp
/// u otra app mediante la hoja de compartir del sistema.
Future<void> compartirSuplemento(BuildContext context,
    Map<String, dynamic> s, double? tasaUsd) async {
  final nombre = '${s['nombre'] ?? 'Suplemento'}';
  // 1.39 (G-A-37): el precio que se comparte es el VISIBLE
  // (oficial → legacy → ninguno), el mismo de las tarjetas
  // del catálogo. Antes se leía solo el oficial con caída
  // a 0 y el cliente recibía «Precio: 0.00».
  final visible = precioVisibleSuplemento(s);
  final precio = visible.precio;
  // v1.4.6: la etiqueta es la moneda del propio suplemento;
  // el equivalente en CUP solo existe si el precio está en USD.
  final moneda = visible.moneda;
  // Argón menos auditados MEDIO: el equivalente CUP debe usar el
  // mismo redondeo a decenas que la venta (precioOficialEn), o el
  // catálogo y la caja muestran números distintos.
  final cup = precio != null &&
          moneda == 'USD' &&
          tasaUsd != null &&
          tasaUsd > 1.0
      ? ' (≈ ${fmtMonto(precioOficialEn('CUP', precio, tasaUsd)!)} CUP)'
      : '';
  // 1.25 T120 (F4-13): SIN stock, como el catálogo compartido
  // (criterio de Jc 2026-10-17: el cliente no necesita verlo).
  // Este compartir incluía «Disponibles: N» — dos criterios
  // opuestos para el mismo gesto.
  // Yunque 1.36 exhaustivo (EC-03 + ED-04): la descripción
  // viaja como en el catálogo compartido, y el texto cierra
  // con la línea automática oficial, como todo mensaje que
  // la app compone.
  final desc = '${s['descripcion'] ?? ''}'.trim();
  // 1.39 (G-A-37): sin precio visible, el texto dice
  // «Consultar precio» (la frase del catálogo compartido);
  // con precio, va en el formato de la casa.
  final texto = 'Iron Body Gym — Suplementos\n\n'
      '$nombre\n'
      '${desc.isNotEmpty ? '$desc\n' : ''}'
      '${precio != null ? 'Precio: ${fmtPrecioCasa(precio)} $moneda$cup' : 'Precio: Consultar precio'}\n\n'
      '$lineaMensajeAutomatico';
  try {
    // v1.3.3: preferir la foto local recién tomada (offline) si existe.
    File? archivo;
    final fotoLocal = s['foto_local'] as String?;
    if (fotoLocal != null && fotoLocal.isNotEmpty) {
      final f = File(fotoLocal);
      if (await f.exists()) archivo = f;
    }
    archivo ??=
        await FotoCache.instance.obtener(s['foto_storage'] as String?);
    if (archivo != null && context.mounted) {
      // H-13a (Argón 1.38): la precarga de la casa, como
      // la tarjeta de regalo (ARGON-RESTO-B en ficha.dart)
      // — sin ella, la captura del póster puede salir sin
      // la foto aún decodificada o con el hueco de un
      // archivo corrupto. El fallo de decodificación se
      // lee del onError; si la foto no decodifica, el
      // póster cae a su panel de marca.
      var precargaFallo = false;
      try {
        await precacheImage(
          FileImage(archivo),
          context,
          onError: (_, __) => precargaFallo = true,
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        precargaFallo = true;
      }
      if (precargaFallo) archivo = null;
    }
    // DES-TI-03 (aprobada por Jc 2026-11-21): lo que sale
    // es la TARJETA PÓSTER del producto (lienzo de la casa
    // con logo, foto, nombre, presentación y precio), no
    // la foto cruda; el texto de arriba la acompaña, como
    // en el comprobante de venta.
    if (!context.mounted) return;
    await mostrarCompartirTarjetaWa(
      context,
      tarjeta: TarjetaWaProducto(
        nombre: nombre,
        presentacion: desc,
        precio: precio,
        moneda: moneda,
        equivalenteCup: cup.isEmpty
            ? null
            : '≈ ${fmtMonto(precioOficialEn('CUP', precio!, tasaUsd)!)} CUP',
        foto: archivo,
      ),
      texto: texto,
      nombreArchivo: 'tarjeta_suplemento',
    );
  } catch (_) {
    // Si ni el diálogo de la tarjeta abrió, el texto solo
    // sigue siendo mejor que nada.
    try {
      await Share.share(texto);
    } catch (_) {
      if (context.mounted) {
        mostrarSnack(context, 'No se pudo compartir',
            significado: SignificadoChip.error);
      }
    }
  }
}

/// 1.25 T120 (F4-06): visor de la foto a pantalla completa
/// (mismo patrón que el de la ficha del cliente, con zoom).
/// 1.36 H-B3 (136-753): el visor comparte el Hero de la
/// portada ([tagHero]) — la foto VUELA hasta el visor en vez
/// de aparecer de golpe.
void _verFotoGrande(BuildContext context, File f,
    {required Object tagHero}) {
  showDialog(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(AppEspacio.lg),
      child: GestureDetector(
        onTap: () => Navigator.of(ctx).pop(),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.lg),
          child: InteractiveViewer(
            child: Hero(
              tag: tagHero,
              // 1.50 A8d-07: decodificación acotada también
              // en el visor (la portada ya la usaba): una
              // foto de cámara completa no se decodifica a
              // tamaño real; el techo es generoso y solo
              // afecta al zoom extremo.
              child: Image(
                image: providerFotoAcotada(FileImage(f), ancho: 2048),
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// P-GES-53: snapshot NORMALIZADO de la ficha de un
/// suplemento — copia propia con los tipos saneados (stock y
/// precios como números tolerantes, nombre como texto): la
/// ficha pinta desde esta foto y no desde la fila cruda del
/// espejo, que puede traer textos donde van números. PURO.
Map<String, dynamic> snapshotSuplemento(Map<String, dynamic> crudo) {
  final s = Map<String, dynamic>.from(crudo);
  s['nombre'] = '${crudo['nombre'] ?? 'Sin nombre'}';
  for (final k in const ['stock', 'precio', 'precio_cup', 'costo']) {
    final v = crudo[k];
    if (v is String) {
      // 20×20 T5 · m025a-04: el snapshot parsea con el
      // parser único («1.250,50» = 1250.50; el reemplazo
      // coma→punto lo dejaba en «1.250.50» ilegible y el
      // String crudo viajaba como precio/stock/costo).
      s[k] = parsearMontoTeclado(v) ?? v;
    }
  }
  // 1.50 A8d-15: `activo` también se normaliza aquí (como
  // stock/precios): un flag bool/texto/double del espejo
  // tumbaba la ficha en el build, que lo lee con cast duro.
  if (crudo.containsKey('activo')) {
    final a = crudo['activo'];
    s['activo'] =
        a is bool ? (a ? 1 : 0) : SyncEngine.enteroTolerante(a);
  }
  return s;
}

class DetalleSuplementoScreen extends StatefulWidget {
  final Map<String, dynamic> suplemento;
  final String categoriaNombre;
  final double? tasaUsd;

  const DetalleSuplementoScreen({
    super.key,
    required this.suplemento,
    required this.categoriaNombre,
    this.tasaUsd,
  });

  @override
  State<DetalleSuplementoScreen> createState() =>
      _DetalleSuplementoScreenState();
}

class _DetalleSuplementoScreenState
    extends State<DetalleSuplementoScreen> {
  /// P-GES-53: la ficha es StatefulWidget con su snapshot
  /// normalizado: si el widget se recicla para OTRO producto
  /// (o la fila cambia bajo la ficha), la foto se rehace en
  /// didUpdateWidget en vez de seguir pintando el producto
  /// anterior.
  late Map<String, dynamic> _snapshot;

  // 1.49 (A8d-04): el future de la foto de portada se crea
  // UNA vez por foto_storage — antes nacía en build y cada
  // rebuild relanzaba la resolución y parpadeaba a
  // «Cargando foto…».
  Future<File?>? _fotoPortadaFuture;
  String? _fotoPortadaClave;

  Map<String, dynamic> get suplemento => _snapshot;
  String get categoriaNombre => widget.categoriaNombre;
  double? get tasaUsd => widget.tasaUsd;

  @override
  void initState() {
    super.initState();
    _snapshot = snapshotSuplemento(widget.suplemento);
  }

  @override
  void didUpdateWidget(covariant DetalleSuplementoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 1.49 DIN2-4-12 (b): la foto también se rehace si cambió el
    // PRECIO o la MONEDA (antes solo id/stock/foto: un widget
    // reciclado con precio nuevo vendía con el viejo).
    // 1.50 A8d-22: un mapa NUEVO (la fila bajó por sync con
    // nombre/costo/descripción/activo corregidos) rehace la
    // foto entera — la lista de campos sueltos dejaba fuera
    // esos campos y la ficha abierta vendía con valores
    // viejos.
    if (!identical(oldWidget.suplemento, widget.suplemento) ||
        oldWidget.suplemento['id'] != widget.suplemento['id'] ||
        oldWidget.suplemento['stock'] != widget.suplemento['stock'] ||
        oldWidget.suplemento['precio_oficial'] !=
            widget.suplemento['precio_oficial'] ||
        oldWidget.suplemento['precio'] != widget.suplemento['precio'] ||
        oldWidget.suplemento['moneda'] !=
            widget.suplemento['moneda'] ||
        oldWidget.suplemento['foto_local'] !=
            widget.suplemento['foto_local'] ||
        oldWidget.suplemento['foto_storage'] !=
            widget.suplemento['foto_storage']) {
      _snapshot = snapshotSuplemento(widget.suplemento);
    }
  }

  Future<void> _vender(BuildContext context) async {
    // 1.39 (G4-03): la venta completa tampoco abre para un
    // suplemento inactivo o eliminado.
    if (estadoStockSuplemento(suplemento) ==
        EstadoStockSuplemento.inactivo) {
      mostrarSnack(context,
          'Este suplemento está inactivo: no se puede vender',
          significado: SignificadoChip.alerta);
      return;
    }
    final vendido = await Navigator.push<bool>(
      context,
      RutaIron(
        builder: (_) =>
            VentaSuplementoScreen(suplemento: suplemento),
      ),
    );
    if (vendido == true && context.mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _ventaRapida(BuildContext context) async {
    // v1.3.1: un solo diálogo (el de ventaRapidaSuplemento).
    final ok =
        await ventaRapidaSuplemento(context, suplemento, tasaUsd);
    if (!context.mounted) return;
    if (ok) {
      mostrarSnack(context, 'Venta registrada', significado: SignificadoChip.exito);
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nombre = '${suplemento['nombre'] ?? 'Sin nombre'}';
    final descripcion =
        '${suplemento['descripcion'] ?? ''}'.trim();
    // 1.39 (G-A-37): la cabecera pinta el precio VISIBLE
    // (oficial → legacy → ninguno ⇒ «Consultar precio»),
    // como las tarjetas del catálogo. `precio` conserva el
    // valor numérico (0 si no hay visible) SOLO para los
    // cálculos internos del dueño (margen/equivalente);
    // nunca se pinta tal cual.
    final visible = precioVisibleSuplemento(suplemento);
    final precio = visible.precio ?? 0;
    final stock =
        (suplemento['stock'] as num?)?.toInt() ?? 0;
    final inactivo = (suplemento['activo'] as int?) != 1;
    // 1.39 (G4-03): vendible exige activo y no eliminado
    // (regla única estadoStockSuplemento, tolerante a flags
    // bool/int del espejo) además de stock.
    final vendible = estadoStockSuplemento(suplemento) !=
        EstadoStockSuplemento.inactivo;
    final foto = suplemento['foto_storage'] as String?;
    if (_fotoPortadaClave != foto) {
      _fotoPortadaClave = foto;
      _fotoPortadaFuture = FotoCache.instance.obtener(foto);
    }
    // v1.3.3: foto local recién tomada (offline) tiene prioridad.
    final fotoLocal = suplemento['foto_local'] as String?;
    // Fuente única (fotos.dart): el MISMO archivo que
    // resuelve la tarjeta — el Hero vuela sin parpadeo.
    final archivoLocal = archivoFotoLocalSuplemento(suplemento);
    // v1.4.6: el equivalente en CUP solo aplica si el precio
    // oficial está en USD (moneda del propio suplemento).
    final monedaSup = visible.moneda;
    // 1.39 (G-A-37): sin precio visible no hay equivalente
    // que pintar (antes salía «≈ 0 CUP» bajo el «0.00»).
    final cup = visible.precio != null &&
            monedaSup == 'USD' &&
            tasaUsd != null &&
            tasaUsd! > 1.0
        ? '≈ ${fmtMonto(precioOficialEn('CUP', precio, tasaUsd)!)} CUP'
        : null;
    // v1.4.3: presentación del envase (la misma que ve el
    // cliente en su catálogo). Rediseño 1.20: el cálculo vive
    // en textoPresentacion (negocio.dart), compartido con las
    // tarjetas de la lista.
    final presentacion = textoPresentacion(suplemento);

    return Scaffold(
      // SL-6 (G05-8): la barra de la casa (appBarIron), como
      // la de su sección — antes esta ficha armaba una
      // AppBar directa, la única de Suplementos.
      appBar: appBarIron(
        nombre,
        acciones: [
          IconButton(
            icon: const Icon(Icons.share_rounded),
            // 1.36 H-B3 (136-752): el tooltip dice lo que el
            // botón hace — abre la hoja de compartir del
            // sistema, no WhatsApp directamente.
            tooltip: 'Compartir suplemento',
            onPressed: () =>
                compartirSuplemento(context, suplemento, tasaUsd),
          ),
          // Rediseño 1.20: Editar y Eliminar viven en el
          // menú ⋮ (solo dueño); Compartir queda visible.
          if (AuthService().isOwner)
            PopupMenuButton<String>(
              popUpAnimationStyle: estiloAparicionMenuDe(context),
              icon: const Icon(Icons.more_vert_rounded),
              tooltip: 'Más opciones',
              onSelected: (v) async {
                if (v == 'duplicar') {
                  // F12: crear desde plantilla (sin id ni foto).
                  final creado = await Navigator.push<bool>(
                    context,
                    RutaIron(
                      builder: (_) => EditarSuplementoScreen(
                          plantilla: suplemento),
                    ),
                  );
                  if (creado == true && context.mounted) {
                    Navigator.pop(context, true);
                  }
                } else if (v == 'editar') {
                  final editado = await Navigator.push<bool>(
                    context,
                    RutaIron(
                      builder: (_) => EditarSuplementoScreen(
                          suplemento: suplemento),
                    ),
                  );
                  if (editado == true && context.mounted) {
                    Navigator.pop(context, true);
                  }
                } else if (v == 'ajustar') {
                  // F5: ajuste de stock con motivo.
                  final ajustado = await _ajustarStock(
                      context, suplemento);
                  if (ajustado == true && context.mounted) {
                    Navigator.pop(context, true);
                  }
                } else if (v == 'eliminar') {
                  _eliminarSuplemento(context, suplemento);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'duplicar',
                  child: Row(
                    children: [
                      Icon(Icons.copy_rounded, size: 20),
                      SizedBox(width: 12),
                      Text('Duplicar suplemento'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'ajustar',
                  child: Row(
                    children: [
                      Icon(Icons.inventory_2_rounded, size: 20),
                      SizedBox(width: 12),
                      Text('Ajustar stock'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'editar',
                  child: Row(
                    children: [
                      Icon(Icons.edit_rounded, size: 20),
                      SizedBox(width: 12),
                      Text('Editar suplemento'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'eliminar',
                  child: Row(
                    children: [
                      const Icon(Icons.delete_outline_rounded,
                          size: 20, color: AppColores.error),
                      const SizedBox(width: 12),
                      Text('Eliminar suplemento',
                          style: AppTexto.cuerpo.copyWith(
                              color: AppColores.errorTexto(context))),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      body: ListView(
        // 1.35 (UX-13): sin padding global — la portada
        // va a todo ancho; el resto recupera su margen
        // en la columna acolchada tras ella.
        padding: EdgeInsets.zero,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.lg, AppEspacio.lg, 0),
            child: SyncBanner(compact: true),
          ),
          const SizedBox(height: AppEspacio.md),
          // Foto grande.
          // v1.3.3: foto local recién tomada (offline) tiene prioridad
          // sobre la remota (aún no subida o sin descargar).
          // 1.35 (UX-13): la foto abre como PORTADA a todo
          // ancho (sin radio): el vuelo del Hero aterriza
          // en ella. Sin foto propia, el marcador genérico
          // recibe el mismo escenario.
          // 1.38 (DES-TI-01): la portada baja de 300 a
          // 220 dp y PIERDE el velo con nombre y precio
          // compuestos sobre la foto — la regla 7 de la
          // casa prohíbe texto sobre imágenes ocupadas y
          // la regla 1 reserva el protagonismo al resto
          // de la ficha; nombre y precio viven ahora al
          // inicio de la columna acolchada, sobre la
          // superficie limpia.
          if (archivoLocal != null)
            Hero(
              tag: tagHeroSuplemento(suplemento['id']),
              flightShuttleBuilder: shuttleHeroFoto,
              child: ClipRRect(
              borderRadius: BorderRadius.zero,
              // 1.25 T120 (F4-06): la foto del escaparate crece
              // (200 → 264) y se amplía al toque.
              child: GestureDetector(
                onTap: () => _verFotoGrande(context, archivoLocal,
                    tagHero: tagHeroSuplemento(suplemento['id'])),
                child: Image(
                  image: providerFotoAcotada(
                      FileImage(archivoLocal),
                      ancho: 1080),
                  height: 220,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      // 1.35 (UI-14): placeholder compartido.
                      const PlaceholderSuplemento(
                    alto: 220,
                    radio: 0,
                    tamanoIcono: 72,
                  )),
                ),
              ),
            )
          else
            // Panel Bloque 2 Paso 2 (Media): el Hero envuelve
            // al FutureBuilder, NO a su resultado — el
            // HeroController empareja origen y destino al
            // INICIAR la transición; si el Hero solo existe
            // cuando la foto ya bajó, el vuelo nunca arranca
            // en la rama FotoCache (la habitual). Montado
            // siempre, durante la carga pinta el marcador.
            Hero(
              tag: tagHeroSuplemento(suplemento['id']),
              flightShuttleBuilder: shuttleHeroFoto,
              child: FutureBuilder(
                future: _fotoPortadaFuture,
                builder: (ctx, snap) {
                  // F2B-05: cargando ≠ sin foto ≠ error — tres
                  // estados, tres pinturas (antes colapsaban en
                  // el mismo placeholder de 220 dp).
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      height: 220,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: AppEspacio.sm),
                            Text('Cargando foto…'),
                          ],
                        ),
                      ),
                    );
                  }
                  final f = snap.data;
                  if (f == null) {
                    // 1.35 (UI-14): placeholder compartido.
                    return const PlaceholderSuplemento(
                      alto: 220,
                      radio: 0,
                      tamanoIcono: 72,
                    );
                  }
                  return ClipRRect(
                    borderRadius: BorderRadius.zero,
                    child: GestureDetector(
                      onTap: () => _verFotoGrande(context, f,
                          tagHero:
                              tagHeroSuplemento(suplemento['id'])),
                      child: Image(
                          image: providerFotoAcotada(FileImage(f),
                              ancho: 1080),
                          height: 220,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          // 1.36 H-B3 (136-752): la rama remota
                          // también lleva errorBuilder (la local
                          // ya lo tenía): una caché corrupta no
                          // deja la imagen rota en la portada.
                          errorBuilder: (_, __, ___) =>
                              const PlaceholderSuplemento(
                            alto: 220,
                            radio: 0,
                            tamanoIcono: 72,
                          )),
                    ),
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.md, AppEspacio.lg, AppEspacio.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
          // 1.38 (DES-TI-01): nombre y precio abren el
          // cuerpo (antes iban en el velo sobre la foto).
          Text(nombre,
              style: AppTexto.titulo,
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          // 1.39 (G-A-37): precio visible en formato de la
          // casa, o «Consultar precio» — nunca «0.00».
          Text(
              visible.precio != null
                  ? '${fmtPrecioCasa(visible.precio!)} $monedaSup'
                  : 'Consultar precio',
              style: AppTexto.displayPequeno),
          if (cup != null)
            Text(cup,
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.naranja,
                    fontWeight: FontWeight.bold)),
          // Rediseño 1.20: foto_local presente = foto nueva
          // aún no confirmada por el servidor (el pull la
          // limpia); se avisa sin bloquear nada.
          // 1.36 H-B3 (136-768): el aviso se decide por la
          // COLA REAL de fotos (el chip compartido consulta
          // fotos_cola), no solo por foto_local.
          if (fotoLocal != null &&
              fotoLocal.isNotEmpty &&
              suplemento['id'] is num) ...[
            const SizedBox(height: AppEspacio.sm),
            ChipFotoPendienteSuplemento(
                suplementoId: (suplemento['id'] as num).toInt()),
          ],
          const SizedBox(height: AppEspacio.md),
          // El chip de inactivo, en su sitio de siempre
          // (el nombre ya abre la columna, DES-TI-01).
          if (inactivo)
            const Align(
              alignment: Alignment.centerLeft,
              child: ChipEstado.semantico(
                  texto: 'Inactivo',
                  significado: SignificadoChip.neutral),
            ),
          const SizedBox(height: AppEspacio.xs),
          ChipEstado.libre(
              texto: categoriaNombre,
              color: AppColores.naranja),
          if (descripcion.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.md),
            Text(descripcion, style: AppTexto.cuerpo),
          ],
          if (presentacion.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.xs),
            Text('Presentación: $presentacion', style: AppTexto.cuerpo),
          ],
          const SizedBox(height: AppEspacio.md),
          // Cuánto queda — el precio y su equivalente
          // CUP abren la columna (DES-TI-01); esta
          // tarjeta queda para el stock.
          Tarjeta(
            child: Row(
              children: [
                Icon(Icons.inventory_2_rounded,
                    color: AppColores.textoSecundario(context), size: 32),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text('Cuánto queda',
                          style: AppTexto.metadato.copyWith(
                              color: AppColores.textoSecundario(
                                  context))),
                      const SizedBox(height: 4),
                      ChipEstado.semantico(
                        texto: textoEstadoStock(suplemento),
                        significado:
                            switch (estadoStockSuplemento(suplemento)) {
                          EstadoStockSuplemento.agotado =>
                            SignificadoChip.error,
                          EstadoStockSuplemento.bajo =>
                            SignificadoChip.alerta,
                          EstadoStockSuplemento.disponible =>
                            SignificadoChip.exito,
                          EstadoStockSuplemento.inactivo =>
                            SignificadoChip.neutral,
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // v1.3.7 (Fase B §6.2): margen por bote, SOLO dueño.
          // Argón #9 (MEDIO): el costo es USD y el precio está en
          // la moneda del suplemento. En CUP se convierte con la
          // tasa; sin tasa válida no se muestra (un margen CUP-USD
          // sería un número falso etiquetado USD).
          if (AuthService().isOwner)
            Builder(builder: (ctx) {
              final costo =
                  (suplemento['costo'] as num?)?.toDouble() ?? 0;
              if (costo <= 0 || precio <= 0) {
                // 1.25 T120 (F4-06): antes el bloque desaparecía
                // en silencio y «sin margen calculable» se leía
                // como margen cero.
                // 1.36 H-B3 (136-752): el mensaje nombra lo que
                // falta (costo, precio o ambos).
                return Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.md),
                  child: Text(
                    mensajeSinMargenSuplemento(
                        faltaCosto: costo <= 0,
                        faltaPrecio: precio <= 0),
                    style: AppTexto.secundario,
                  ),
                );
              }
              // G05-2 (Jc, 2026-11-17): el margen sale de la
              // función ÚNICA compartida con el reporte
              // (margenSuplementoUsd): % SOBRE EL PRECIO DE
              // VENTA — antes este detalle lo calculaba sobre
              // el costo y el mismo bote daba dos verdades.
              final m = margenSuplementoUsd(
                  s: suplemento, tasaUsd: tasaUsd);
              if (m.margenUnitario == null || m.pct == null) {
                return const Padding(
                  padding: EdgeInsets.only(top: AppEspacio.md),
                  child: Text(
                    'Sin tasa USD válida: el margen no se puede '
                    'calcular.',
                    style: AppTexto.secundario,
                  ),
                );
              }
              final margen = m.margenUnitario!;
              final pct = m.pct!;
              // 1.36 H-B3 (136-752): un margen NEGATIVO se
              // pinta como lo que es — flecha hacia abajo y
              // color de error (antes salía en verde con
              // trending_up, como si fuera ganancia).
              // P-GES-58: el margen CERO va neutro (ni verde
              // ni rojo) y el % se rotula «s/ venta».
              final negativo = margen < 0;
              final colorMargen = negativo
                  ? AppColores.errorTexto(ctx)
                  : margen == 0
                      ? AppColores.textoSecundario(ctx)
                      : AppColores.exito;
              return Column(
                children: [
                  const SizedBox(height: AppEspacio.md),
                  Tarjeta(
                    child: Row(
                      children: [
                        Icon(
                            negativo
                                ? Icons.trending_down_rounded
                                : Icons.trending_up_rounded,
                            color: colorMargen,
                            size: 32),
                        const SizedBox(width: AppEspacio.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(
                                  'Margen: ${fmtMonto(margen)} USD '
                                  '(${pct.toStringAsFixed(0)}% s/ venta)',
                                  style: AppTexto.cuerpo.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: colorMargen)),
                              Text(
                                  'Costo: ${fmtMonto(costo)} USD',
                                  style: AppTexto.secundario),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }),
          // F5 (1.20): historial de ajustes de stock.
          const EncabezadoSeccion(titulo: 'Movimientos de stock'),
          _MovimientosStock(
              suplementoId:
                  (suplemento['id'] as num?)?.toInt() ?? 0),
              ],
            ),
          ),
        ],
      ),
      // Rediseño 1.20: barra de venta FIJA — la acción
      // dominante es la venta rápida de 1 unidad (la misma
      // del botón de la tarjeta); la completa queda como
      // secundaria visible.
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
              AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BotonPrimario(
                // 1.39 (G4-03): inactivo/eliminado dice por qué
                // no se vende y ambos botones nacen apagados.
                texto: !vendible
                    ? 'Inactivo — no se puede vender'
                    : stock > 0
                        ? 'Vender 1 unidad'
                        : 'Sin stock',
                icono: Icons.flash_on_rounded,
                onPressed: vendible && stock > 0
                    ? () => _ventaRapida(context)
                    : null,
              ),
              const SizedBox(height: AppEspacio.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: Icon(Icons.receipt_long_rounded,
                      color: AppColores.textoSecundario(context)),
                  label: const Text('Registrar venta completa'),
                  onPressed: vendible && stock > 0
                      ? () => _vender(context)
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// F5 (1.20): diálogo de ajuste de stock con motivo.
/// Devuelve true si se ajustó.
Future<bool> _ajustarStock(BuildContext context,
    Map<String, dynamic> suplemento) async {
  final stockActual =
      (suplemento['stock'] as num?)?.toInt() ?? 0;
  // 1.29 (Oleada 4, barrido): el diálogo vive en un
  // StatefulWidget dueño de sus controladores
  // (_DialogoAjustarStock); antes se disponían nada más
  // resolver el showDialog, con la animación de salida aún
  // reconstruyendo los campos (defecto D-B1-08).
  // 20×20 T3 · m028b-02: si el SERVICIO rebota (p. ej. el
  // stock se movió entretanto, DIN2-4-13), el diálogo
  // REABRE con lo tecleado — antes el await corría tras
  // cerrar y el fallo perdía stock, nota y motivo.
  var stockIni = '$stockActual';
  var notaIni = '';
  var motivoIni = 'error_conteo';
  while (true) {
    final r = await showDialog<
        ({String stockTexto, String nota, String motivo})>(
      context: context,
      builder: (_) => _DialogoAjustarStock(
        stockActual: stockActual,
        stockTextoIni: stockIni,
        notaIni: notaIni,
        motivoIni: motivoIni,
      ),
    );
    if (r == null) return false;
    final nuevo = int.tryParse(r.stockTexto.trim());
    final notaTexto = r.nota;
    final motivo = r.motivo;
    if (nuevo == null || nuevo < 0) {
      if (context.mounted) {
        mostrarSnack(context, 'Escribe un stock válido (0 o más).',
            significado: SignificadoChip.alerta);
      }
      return false;
    }
    if (nuevo == stockActual) {
      if (context.mounted) {
        mostrarSnack(context, 'El stock no cambió.');
      }
      return false;
    }
    try {
      await ajustarStockSuplemento(
        suplementoId: (suplemento['id'] as num?)!.toInt(),
        nuevoStock: nuevo,
        motivo: motivo,
        nota: notaTexto,
        // DIN2-4-13 (b): el conteo confirmado es el esperado; si
        // el stock se movió entretanto, el servicio rebota.
        stockEsperado: stockActual,
      );
      if (context.mounted) {
        mostrarSnack(
            context, 'Stock ajustado: $stockActual → $nuevo',
            significado: SignificadoChip.exito);
      }
      return true;
    } catch (e) {
      if (!context.mounted) return false;
      AppLog.error('detalle_suplemento', 'ajustar_fallo', d: '$e');
      mostrarSnack(context, 'No se pudo ajustar: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
      // Reabrir con lo tecleado para corregir y reintentar.
      stockIni = r.stockTexto;
      notaIni = r.nota;
      motivoIni = r.motivo;
    }
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Ajustar stock»
/// como StatefulWidget DUEÑO de sus controladores,
/// dispuestos en dispose() — el patrón de la casa. Devuelve
/// los textos y el motivo elegidos; null al cancelar. El
/// parseo, las validaciones y el ajuste siguen en
/// _ajustarStock, como siempre.
class _DialogoAjustarStock extends StatefulWidget {
  const _DialogoAjustarStock({
    required this.stockActual,
    this.stockTextoIni,
    this.notaIni = '',
    this.motivoIni = 'error_conteo',
  });

  final int stockActual;
  // 20×20 T3 · m028b-02: valores tecleados a conservar
  // cuando el diálogo reabre tras un rebote del servicio.
  final String? stockTextoIni;
  final String notaIni;
  final String motivoIni;

  @override
  State<_DialogoAjustarStock> createState() =>
      _DialogoAjustarStockState();
}

class _DialogoAjustarStockState extends State<_DialogoAjustarStock> {
  late final TextEditingController _ctrl;
  late final TextEditingController _notaCtrl;
  // F2B-05: el motivo NO nace en «merma»: un ajuste por conteo
  // no debe quedar registrado como merma por defecto.
  late String _motivo;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
        text: widget.stockTextoIni ?? '${widget.stockActual}');
    _notaCtrl = TextEditingController(text: widget.notaIni);
    _motivo = widget.motivoIni;
    // 1.36 H-B3 (136-753): la validación es EN LÍNEA — el
    // diálogo repinta con cada tecla y el error vive bajo el
    // campo (antes validaba el llamador tras cerrar, con un
    // snack, y el dato tecleado se perdía).
    _ctrl.addListener(_repintar);
  }

  void _repintar() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_repintar);
    _ctrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  int? get _nuevoStock => int.tryParse(_ctrl.text.trim());

  bool get _stockValido {
    final n = _nuevoStock;
    return n != null && n >= 0;
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Ajustar stock',
      iconoTitulo: Icons.inventory_2_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Stock actual: ${widget.stockActual}',
              style: AppTexto.cuerpo),
          const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _ctrl,
            etiqueta: 'Nuevo stock',
            teclado: TextInputType.number,
            errorText: _ctrl.text.trim().isNotEmpty && !_stockValido
                ? 'Escribe un stock válido (0 o más).'
                : null,
          ),
          const SizedBox(height: AppEspacio.md),
          SelectorIron<String>(
            valor: _motivo,
            tituloPanel: 'Motivo',
            opciones: [
              for (final m in kMotivosAjusteStock)
                OpcionSelector(m, etiquetaMotivoAjuste(m)),
            ],
            // 20×20 T5 · m029a-03: un null del selector
            // CONSERVA el motivo elegido — antes se
            // atribuía «error_conteo» en silencio y ese
            // motivo falso era el que luego enseñaba el
            // historial de inventario.
            alCambiar: (v) => setState(() => _motivo = v ?? _motivo),
          ),
          const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _notaCtrl,
            etiqueta: 'Nota (opcional)',
          ),
          if (_stockValido && _nuevoStock == widget.stockActual)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text(
                'El stock no cambia: no hay ajuste que registrar.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // 1.36 H-B3 (136-753): la acción principal es el
        // BotonPrimario de la casa y nace deshabilitada si el
        // stock tecleado no es válido.
        BotonPrimario(
          // F2B-05: sin cambio de stock no hay ajuste que registrar.
          texto: 'Ajustar',
          expandido: false,
          onPressed: (_stockValido &&
                  _nuevoStock != widget.stockActual)
              ? () => Navigator.pop(context, (
                    stockTexto: _ctrl.text,
                    nota: _notaCtrl.text,
                    motivo: _motivo,
                  ))
              : null,
        ),
      ],
    );
  }
}

/// F5 (1.20): movimientos de stock del suplemento desde el
/// espejo de ajustes (antes → después, motivo y autor).
class _MovimientosStock extends StatefulWidget {
  final int suplementoId;
  const _MovimientosStock({required this.suplementoId});

  @override
  State<_MovimientosStock> createState() =>
      _MovimientosStockState();
}

class _MovimientosStockState extends State<_MovimientosStock> {
  List<Map<String, dynamic>> _movs = [];
  bool _listo = false;
  // SL-6 (G05-11): el fallo de lectura es un estado
  // propio, no un vacío más.
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    List<Map<String, dynamic>> filas = const [];
    try {
      filas = (await LocalDb.instance
              .allMirror('suplemento_ajustes'))
          .where((a) =>
              (a['suplemento_id'] as num?)?.toInt() ==
              widget.suplementoId)
          .toList()
        ..sort((a, b) =>
            '${b['fecha'] ?? ''}'.compareTo('${a['fecha'] ?? ''}'));
    } catch (e) {
      // SL-6 (G05-11): antes el catch mudo dejaba la lista
      // vacía y la pantalla decía «Sin movimientos
      // registrados» — un error disfrazado de vacío. El
      // detalle va a la bitácora y la pantalla enseña
      // EstadoError con Reintentar.
      AppLog.error('detalle_suplemento', 'movimientos_fallo', d: '$e');
      if (!mounted) return;
      setState(() {
        _error = true;
        _listo = true;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _movs = filas;
      _error = false;
      _listo = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_error) {
      return EstadoError(
        titulo: 'No se pudieron cargar los movimientos',
        detalle: 'Revisa el teléfono e inténtalo de nuevo.',
        onReintentar: () {
          setState(() {
            _error = false;
            _listo = false;
          });
          _cargar();
        },
      );
    }
    // 1.36 H-B3 (136-753): mientras carga hay INDICADOR —
    // antes la zona quedaba en blanco (SizedBox.shrink) y
    // parecía que no había movimientos.
    if (!_listo) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppEspacio.md),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: AppEspacio.sm),
            Text('Cargando movimientos…',
                style: AppTexto.secundario),
          ],
        ),
      );
    }
    if (_movs.isEmpty) {
      return const Text('Sin movimientos registrados.',
          style: AppTexto.secundario);
    }
    return Column(
      children: [
        for (final a in _movs)
          Padding(
            padding:
                const EdgeInsets.symmetric(vertical: AppEspacio.xs),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${a['stock_antes']} → ${a['stock_despues']} · '
                        '${etiquetaMotivoAjuste('${a['motivo'] ?? 'otro'}')}',
                        style: AppTexto.cuerpo,
                      ),
                      Text(
                        '${fmtFecha(a['fecha'] as String?)} · '
                        '${a['registrado_por_nombre'] ?? ''}'
                        '${(a['nota'] as String?)?.isNotEmpty == true ? ' · ${a['nota']}' : ''}',
                        style: AppTexto.secundario,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 1.30 (Oleada 4, §5.3 punto 1): ventas del suplemento en el
/// espejo local. La tabla local usa JSON (data TEXT), no
/// columnas. Si es > 0, la confirmación de eliminar ni se
/// ofrece: la cascada no toca las ventas (historia de dinero
/// con pagos promo enlazados) y el servidor rechaza con el
/// mismo criterio.
Future<int> ventasEspejoDeSuplemento(int suplementoId) async {
  final d = await LocalDb.instance.db;
  final ventas = await d.rawQuery(
    "SELECT COUNT(*) as n FROM ventas_suplementos WHERE json_extract(data, '\$.suplemento_id') = ?",
    [suplementoId],
  );
  return (ventas.first['n'] as int?) ?? 0;
}

/// Las cuentas de lo que se va al eliminar un suplemento
/// (1.30, Oleada 4, §5.3 punto 2).
typedef CuentasCascada = ({
  int pomos,
  int dosis,
  int botes,
  int botesAbiertos,
  int reservasVivas,
});

/// 1.30 (Oleada 4, §5.3 punto 2): cuentas desde los espejos
/// locales, calculadas ANTES de encolar la op: pomos con el Σ
/// de sus saldos derivados (la misma fórmula del servidor vía
/// saldoPomoLocal: asignadas − repartidas − ventas − salidas),
/// botes (abiertos y cerrados) y reservas vivas
/// (solicitada/reservada: las que la cascada borra; las no
/// vivas se desvinculan y no cuentan como pérdida).
Future<CuentasCascada> cuentasCascadaSuplemento(int suplementoId) async {
  final db = LocalDb.instance;
  // 1.49 (A8d-05): filas del suplemento por mirrorPorCampo
  // (filtradas en SQLite) en vez de decodificar tres espejos
  // completos, y los saldos de los pomos en PARALELO en vez
  // de un await por pomo en bucle. Mismos conteos.
  final lecturas = await Future.wait<Object?>([
    db.mirrorPorCampo('servicio_pomos', 'suplemento_id', suplementoId),
    db.mirrorPorCampo('servicio_botes', 'suplemento_id', suplementoId),
    db.mirrorPorCampo('reservas', 'suplemento_id', suplementoId),
  ]);
  final pomos = lecturas[0] as List<Map<String, dynamic>>;
  final saldos = await Future.wait([
    for (final p in pomos)
      if ((p['id'] as num?)?.toInt() != null)
        saldoPomoLocal((p['id'] as num).toInt()),
  ]);
  var dosis = 0;
  for (final s in saldos) {
    dosis += s;
  }
  final botes = lecturas[1] as List<Map<String, dynamic>>;
  final reservasVivas = (lecturas[2] as List<Map<String, dynamic>>)
      .where((r) =>
          r['estado']?.toString() == 'solicitada' ||
          r['estado']?.toString() == 'reservada')
      .length;
  return (
    pomos: pomos.length,
    dosis: dosis,
    botes: botes.length,
    botesAbiertos:
        botes.where((b) => b['estado']?.toString() == 'abierto').length,
    reservasVivas: reservasVivas,
  );
}

/// PURO (1.30, Oleada 4, §5.3 punto 2): la frase de cuentas de
/// la confirmación, en lenguaje llano. Sin nada que se vaya,
/// cadena vacía.
String textoCuentasCascada(CuentasCascada c,
    {int stockDirecto = 0, double? valorStock}) {
  final partes = <String>[];
  // 1.49 DIN2-4-21 (b): el stock DIRECTO del producto y su valor
  // también se van al eliminar — la confirmación lo omite era
  // justo el inventario principal.
  if (stockDirecto > 0) {
    partes.add('$stockDirecto '
        '${stockDirecto == 1 ? 'unidad' : 'unidades'} en stock'
        '${valorStock != null ? ' (valor ≈ ${valorStock.toStringAsFixed(2)})' : ''}');
  }
  if (c.pomos > 0) {
    partes.add('${c.pomos} ${c.pomos == 1 ? 'pomo' : 'pomos'} '
        'con ${c.dosis} dosis en total');
  }
  if (c.botes > 0) {
    partes.add('${c.botes} ${c.botes == 1 ? 'bote' : 'botes'}');
  }
  if (c.reservasVivas > 0) {
    partes.add('${c.reservasVivas} '
        '${c.reservasVivas == 1 ? 'reserva pendiente' : 'reservas pendientes'}');
  }
  if (partes.isEmpty) return '';
  final lista = partes.length == 1
      ? partes.first
      : '${partes.sublist(0, partes.length - 1).join(', ')} y ${partes.last}';
  return 'Se eliminan $lista. '
      'El historial de dosis vendidas se conserva.';
}

/// PURO: el mensaje completo de la confirmación de eliminar
/// (la pregunta de siempre + las cuentas de lo que se va).
String mensajeConfirmacionCascada(String nombre, CuentasCascada c,
    {int stockDirecto = 0, double? valorStock}) {
  final cuentas =
      textoCuentasCascada(c, stockDirecto: stockDirecto, valorStock: valorStock);
  return '¿Eliminar "$nombre" del catálogo? '
      'Esta acción no se puede deshacer.'
      '${cuentas.isEmpty ? '' : '\n\n$cuentas'}';
}

/// Elimina un suplemento (v1.3.1).
/// Pide confirmación (1.30, Oleada 4: enseñando antes las
/// cuentas de lo que se va, §5.3 punto 2), aplica la purga
/// local en cascada y encola la op en una transacción.
/// Suplementos con borrado en curso (candado de exclusión, Argón
/// menos auditados MENOR: sin él, un doble toque encolaba dos borrados).
final _eliminandoSuplementos = <int>{};

/// Yunque B (YB-SER-05): ops VIVAS que referencian al
/// suplemento, a cualquiera de sus pomos o a sus reservas
/// vivas — la guarda previa al borrado. La versión anterior
/// solo contaba venta_suplemento / inscripcion_venta_suplemento
/// / abrir_bote_servicio (suplemento_id en el payload): una
/// venta de DOSIS en cola (venta_servicio: referencia el
/// POMO), un relleno (reponer_pomo) o una decisión de reserva
/// no bloqueaban nada; el dueño veía «Suplemento eliminado»,
/// el servidor rebotaba el borrado por su guarda y el
/// suplemento «resucitaba» al sincronizar. Solo cuentan ops
/// vivas (aplicada ya está en el espejo; rechazada no se
/// aplicará).
Future<int> opsVivasQueReferencianSuplemento(
    LocalDb db, int suplementoId) async {
  final d = await db.db;
  final pomos = await db.allMirror('servicio_pomos');
  final pomoIds = <int>[
    for (final p in pomos)
      if ((p['suplemento_id'] as num?)?.toInt() == suplementoId)
        if ((p['id'] as num?)?.toInt() case final pid?) pid,
  ];
  final reservas = await db.allMirror('reservas');
  final reservaIds = <int>[
    for (final r in reservas)
      if ((r['suplemento_id'] as num?)?.toInt() == suplementoId &&
          (r['estado'] == 'solicitada' || r['estado'] == 'reservada'))
        if ((r['id'] as num?)?.toInt() case final rid?) rid,
  ];
  // 1.50 A8d-23: los conteos corren por TROZOS de ids (500
  // por consulta) y se suman — una sola cláusula IN con
  // cientos de pomos/reservas superaba el límite de 999
  // variables de SQLite y el conteo lanzaba.
  Future<int> contar(String condicion, List<Object?> args) async {
    final filas = await d.rawQuery(
      "SELECT COUNT(*) as n FROM ops_queue WHERE estado NOT IN "
      "('aplicada', 'rechazada') AND ($condicion)",
      args,
    );
    return (filas.first['n'] as int?) ?? 0;
  }

  var total = await contar(
    "(tipo IN ('venta_suplemento', 'inscripcion_venta_suplemento', "
    "'abrir_bote_servicio', 'reponer_pomo') AND "
    "(json_extract(payload, '\$.suplemento_id') = ? OR "
    "json_extract(payload, '\$.venta.suplemento_id') = ?))",
    [suplementoId, suplementoId],
  );
  for (var i = 0; i < pomoIds.length; i += 500) {
    final trozo = pomoIds.skip(i).take(500).toList();
    total += await contar(
      "(tipo IN ('venta_servicio', 'salida_servicio', "
      "'revertir_venta_servicio') AND json_extract(payload, "
      "'\$.pomo_id') IN (${trozo.map((_) => '?').join(',')}))",
      trozo,
    );
  }
  for (var i = 0; i < reservaIds.length; i += 500) {
    final trozo = reservaIds.skip(i).take(500).toList();
    total += await contar(
      "(tipo IN ('confirmar_reserva', 'rechazar_reserva', "
      "'cancelar_reserva', 'cobrar_reserva') AND "
      "json_extract(payload, '\$.reserva_id') IN "
      "(${trozo.map((_) => '?').join(',')}))",
      trozo,
    );
  }
  return total;
}

Future<void> _eliminarSuplemento(
    BuildContext context, Map<String, dynamic> s) async {
  // Argón menos auditados MENOR: guarda de dueño en el método (el
  // botón ya es solo-dueño) + id parseado seguro antes del cast final.
  if (!AuthService().isOwner) return;
  final id = (s['id'] as num?)?.toInt();
  if (id == null) return;
  final db = LocalDb.instance;

  // 1.36 H-B3 (136-753): los conteos previos corren tras un
  // diálogo de carga — antes el menú parecía muerto mientras
  // se contaban ventas, ops vivas y la cascada.
  // 1.50 A8d-16: el Navigator se captura ANTES del diálogo
  // de carga — cerrarlo no depende de resolverlo a ciegas
  // tras los conteos.
  final navCarga = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Dialog(
      child: Padding(
        padding: EdgeInsets.all(AppEspacio.lg),
        child: EstadoCargando(texto: 'Comprobando el suplemento…'),
      ),
    ),
  );
  String? bloqueo;
  CuentasCascada? cuentas;
  try {
    // Argón: verificar localmente que no tenga ventas antes de
    // borrar (guarda de ventas de §5.3 punto 1, vía helper).
    final nVentas = await ventasEspejoDeSuplemento(id);
    if (nVentas > 0) {
      bloqueo =
          'No se puede eliminar: tiene $nVentas '
              '${nVentas == 1 ? 'venta registrada' : 'ventas registradas'}.';
    } else {
      // Argón #9 (ALTO): el espejo solo trae ventas ya sincronizadas.
      // Una venta recién hecha vive en ops_queue (detrás del pull):
      // borrar ahora dejaría la op de eliminar detrás de la venta
      // pendiente y el servidor la rebotaría por su guarda de
      // ventas. Solo cuentan ops vivas (pendiente/enviada/en
      // revisión): aplicada ya está en el espejo y rechazada no se
      // aplicará.
      // 1.30 (Oleada 4): los botes abiertos YA NO bloquean — la
      // cascada los borra con el suplemento (§5.2 paso 5) y la
      // confirmación enseña antes sus cuentas (§5.3 punto 2).
      // Yunque B (YB-SER-05): el conteo vive en
      // opsVivasQueReferencianSuplemento y cubre también las ops
      // de dosis por pomo, los rellenos y las de reserva.
      final nPendientes =
          await opsVivasQueReferencianSuplemento(db, id);
      if (nPendientes > 0) {
        bloqueo = 'No se puede eliminar: tiene operaciones '
            'pendientes de sincronizar.';
      } else {
        // 1.30 (Oleada 4, §5.3 punto 2): las cuentas de lo que
        // se va, desde los espejos, ANTES de que el dueño
        // confirme.
        cuentas = await cuentasCascadaSuplemento(id);
      }
    }
  } catch (e) {
    // 1.50 A8d-16: un fallo de conteo en una operación
    // DESTRUCTIVA no muere en silencio: queda en bitácora
    // y se anuncia como bloqueo (no se elimina nada).
    AppLog.error('detalle_suplemento', 'eliminar_conteos_fallo',
        d: '$e');
    bloqueo = 'No se pudo comprobar el suplemento: no se '
        'eliminó nada. Inténtalo de nuevo.';
  } finally {
    if (context.mounted) {
      navCarga.pop();
    }
  }
  if (!context.mounted) return;
  if (bloqueo != null) {
    mostrarSnack(context, bloqueo, significado: SignificadoChip.alerta);
    return;
  }
  if (cuentas == null) {
    // F2B-05: nada de retornos silenciosos — se dice y se sale.
    mostrarSnack(context,
        'No se pudieron leer las cuentas del suplemento: no se eliminó nada. Inténtalo de nuevo.',
        significado: SignificadoChip.alerta);
    return;
  }
  final nombre = '${s['nombre'] ?? 'suplemento'}';
  final ok = await DialogoApp.confirmar(
    context,
    titulo: 'Eliminar suplemento',
    mensaje: mensajeConfirmacionCascada(nombre, cuentas,
        stockDirecto: (s['stock'] as num?)?.toInt() ?? 0,
        // 20×20 T5 · h4-03: sin precio visible NO hay
        // valor que afirmar (null = la confirmación omite
        // la cifra): el `?? 0` convertía «sin precio» en
        // «vale 0», un cero falso en una confirmación de
        // borrado.
        valorStock: ((s['stock'] as num?)?.toInt() ?? 0) > 0 &&
                precioVisibleSuplemento(s).precio != null
            ? ((s['stock'] as num?)!.toDouble() *
                precioVisibleSuplemento(s).precio!)
            : null),
    aceptar: 'Eliminar',
  );
  if (ok != true || !context.mounted) return;

  // Argón menos auditados MENOR: candado de exclusión por suplemento.
  if (!_eliminandoSuplementos.add(id)) return;
  try {
    // Marcar como eliminado localmente y encolar la op en UNA
    // transacción (panel 9/10 Luna): dos pasos separados dejaban el
    // borrado sin op si la app se cerraba entre ambos.
    await db.eliminarSuplementoLocal(id);
    AppLog.info('suplementos', 'eliminar', d: 'id=$id nombre=$nombre');

    if (!context.mounted) return;
    mostrarSnack(context, 'Suplemento «$nombre» eliminado', significado: SignificadoChip.exito);
    Navigator.of(context).pop();
    // ARG136-08: por la vía que consume el error a
    // propósito (el finally no captura el fallo asíncrono).
    SyncEngine.instance.pushEnSegundoPlano();
  } finally {
    _eliminandoSuplementos.remove(id);
  }
}
