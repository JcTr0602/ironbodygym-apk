// Inscripción + venta de suplemento en una sola operación.
//
// Para el comprador externo que quiere inscribirse en el gym al momento
// de comprar: crea el cliente (con su mensualidad inicial) y registra
// la venta en una única op 'inscripcion_venta_suplemento'. El servidor
// aplica la promo "mes gratis" si está activa y marca la venta con
// via_inscripcion=1.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../clientes_cli.dart';
import '../negocio.dart';
import '../localdb.dart';
import '../permisos_entrenador.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'permisos_ui.dart';
import 'widgets.dart';
import '../errores_sync.dart';
import '../app_log.dart';
import 'foto_resuelta.dart';

/// Construye el payload de la op 'inscripcion_venta_suplemento'.
///
/// Función pura (testeable sin montar la pantalla): el método de pago
/// del tope ('metodo_pago') es SOLO de la inscripción. El suplemento
/// se cobra aparte (D-04, cierre 1.23, decisión de Jc 2026-11-04):
/// la venta NO hereda ese método — el servidor usa el método propio
/// del sub-payload 'venta' si algún día trae 'metodo' explícito, y
/// si no, 'efectivo' (cobro de mostrador). Por eso este constructor
/// no pone 'metodo' en 'venta'.
Map<String, dynamic> payloadInscripcionVentaSuplemento({
  required String nombre,
  String? telefono,
  String? sexo,
  String? carnet,
  required int suplementoId,
  required int cantidad,
  required double precio,
  required String moneda,
  required double precioOficial,
  String? notaPrecio,
  double? usdTasa,
  required String fecha,
  required String metodoPago,
}) {
  // Lote 3 (BLOQUEANTE): USD sin tasa válida no se puede encolar
  // (antes se omitía usd_tasa en silencio y la venta quedaba en USD
  // sin conversión, igual que el bloqueo de la venta simple del
  // lote 1). La pantalla además avisa antes de confirmar.
  // Luna lote-3 MEDIO: NaN e infinito pasaban `<= 0` (NaN no es
  // menor ni mayor que 0; infinito tampoco es <= 0). Se exige
  // finito explícito.
  if (moneda == 'USD' &&
      (usdTasa == null || !usdTasa.isFinite || usdTasa <= 0)) {
    throw ArgumentError(
        'Venta en USD sin tasa válida (usdTasa requerido)');
  }
  // 20×20 T3 · S04-121: la misma frontera para cantidad y
  // precios — un negativo o un no finito (NaN/∞) no puede
  // entrar en una operación de dinero ni como red: cantidad
  // entera > 0 y precios finitos >= 0 (el precio 0 es la
  // venta gratuita legítima; el oficial también puede ser
  // 0 si el suplemento no trae precio de lista).
  if (cantidad <= 0) {
    throw ArgumentError('Cantidad de la venta inválida: $cantidad');
  }
  if (!precio.isFinite || precio < 0) {
    throw ArgumentError('Precio de la venta inválido: $precio');
  }
  if (!precioOficial.isFinite || precioOficial < 0) {
    throw ArgumentError(
        'Precio oficial de la venta inválido: $precioOficial');
  }
  // Yunque B (YB-CLI-09/10): FRONTERA del payload — lo que
  // viaja a clientes.telefono/carnet va limpio pase lo que
  // pase en la pantalla: el teléfono sanitizado a sus 8
  // dígitos (si no sanitiza a un móvil válido, se omite
  // antes que guardarlo sucio) y el carnet solo dígitos.
  // La pantalla valida antes de llegar aquí; esto es la red
  // que hace imposible el dato sucio en esta op.
  final telLimpio =
      telefono == null ? null : sanitizarTelefono(telefono);
  final carnetLimpio =
      carnet?.replaceAll(RegExp(r'[^0-9]'), '');
  // 20×20 T3 · S04-123: el nombre también viaja
  // normalizado en la frontera (recortado y con los
  // espacios internos colapsados) y el sexo solo si es
  // un valor completo ('M'/'F') — un '' o un valor
  // parcial no ensucia la ficha nueva.
  final nombreLimpio =
      nombre.trim().replaceAll(RegExp(r'\s+'), ' ');
  final sexoLimpio = (sexo == 'M' || sexo == 'F') ? sexo : null;
  return {
    'cliente': {
      'nombre': nombreLimpio,
      if (telLimpio != null && telLimpio.isNotEmpty)
        'telefono': telLimpio,
      if (sexoLimpio != null) 'sexo': sexoLimpio,
      if (carnetLimpio != null && carnetLimpio.isNotEmpty) 'carnet': carnetLimpio,
    },
    'venta': {
      'suplemento_id': suplementoId,
      'cantidad': cantidad,
      'precio': precio,
      'moneda': moneda,
      'precio_oficial': precioOficial,
      if (notaPrecio != null && notaPrecio.isNotEmpty)
        'nota_precio': notaPrecio,
      if (usdTasa != null && usdTasa > 0) 'usd_tasa': usdTasa,
    },
    'fecha': fecha,
    'metodo_pago': metodoPago,
  };
}

class VentaSuplementoInscripcionScreen extends StatefulWidget {
  final Map<String, dynamic> suplemento;
  final int cantidad;
  final double precio;
  final String moneda;
  final double? usdTasa;
  final double precioOficial;
  final String? notaPrecio;

  const VentaSuplementoInscripcionScreen({
    super.key,
    required this.suplemento,
    required this.cantidad,
    required this.precio,
    required this.moneda,
    this.usdTasa,
    required this.precioOficial,
    this.notaPrecio,
  });

  @override
  State<VentaSuplementoInscripcionScreen> createState() =>
      _VentaSuplementoInscripcionScreenState();
}

class _VentaSuplementoInscripcionScreenState
    extends State<VentaSuplementoInscripcionScreen> {
  final _nombre = TextEditingController();
  final _telefono = TextEditingController();
  final _carnet = TextEditingController();
  String? _sexo; // 'M' | 'F' | null (sin especificar)
  // Fase A 1.9: método de pago real de la inscripción. Antes no se
  // elegía ni se enviaba y el servidor caía en 'efectivo' por
  // omisión, descuadrando la caja al pagar por transferencia. El
  // servidor ya acepta 'metodo_pago' (B2).
  // D-04 (cierre 1.23): es SOLO de la inscripción — el suplemento
  // se cobra aparte, en efectivo (ver el constructor del payload).
  String _metodo = 'efectivo'; // 'efectivo' | 'transferencia'
  bool _promoActiva = false;
  // 20×20 T2 · S04-120: «aún no cargado» no es «no activa /
  // sin importe»: hasta que la lectura de ajustes se
  // asienta (éxito o error), la promo y las mensualidades
  // se desconocen y «Revisar» queda bloqueado — antes el
  // botón vivía desde el primer frame con la promo en
  // false y la mensualidad en null, y la revisión podía
  // abrirse sobre esos valores de arranque.
  bool _ajustesCargados = false;
  // 20×20 T5 · S04-124: la lectura de ajustes FALLÓ (distinto
  // de «aún cargando»): «Revisar» no se habilita con un total
  // al que le falta la mensualidad; el botón pasa a reintentar.
  bool _ajustesFallo = false;
  // F2B-13 (046-01 ALTA): la mensualidad inicial SÍ se cobra al
  // inscribir: su importe se lee de los ajustes y se pinta en
  // la pantalla y en la confirmación (antes no aparecía en
  // ninguna parte).
  double? _mensualEfectivo;
  double? _mensualTransferencia;
  double? get _mensualidadActual =>
      _metodo == 'efectivo' ? _mensualEfectivo : _mensualTransferencia;
  bool _guardando = false;
  // F3B-13 (1.48): el paso «Revisar» vive EN la pantalla
  // (sin modal): _revisando pinta el recibo en vez del
  // formulario, con los datos ya validados capturados y
  // los posibles duplicados entre el resumen y los
  // botones.
  bool _revisando = false;
  List<Map<String, dynamic>> _dupsRevision = const [];
  String _revNombre = '';
  String _revTel = '';
  String _revCarnet = '';
  // Yunque Exhaustivo 1.37 (X3-01): identidad del intento de
  // guardado, patrón de Inscribir (_opUuidIntento): la op
  // compuesta se encola con ESTE uuid; si el flujo falla tras
  // encolar (o el usuario reintenta con el MISMO payload), el
  // reintento reutiliza el uuid y el servidor deduplica por
  // op_uuid — ni cliente ni venta se duplican. Con un payload
  // DISTINTO nace un intento nuevo; al completar, se limpia.
  String? _opUuidIntento;
  String? _payloadIntentoJson;

  double get _total => widget.precio * widget.cantidad;

  @override
  void initState() {
    super.initState();
    // 20×20 T3 · S04-129: la venta (tasa, cantidad, precios
    // y stock) se valida AL ABRIR, antes de teclear al
    // cliente: esos datos vienen de la pantalla anterior y
    // descubrir su invalidez tras llenar el formulario
    // obligaba a volver atrás perdiendo lo tecleado.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _validarVentaAlAbrir());
    _cargarAjustes();
  }

  /// Lee los ajustes de la pantalla (promo y mensualidades).
  /// 1.50 A8d-18: si la lectura falla, el error se registra y
  /// se AVISA — antes la mensualidad quedaba null en silencio
  /// y se confirmaba un total sin ella.
  /// 20×20 T5 · S04-124: con fallo la carga NO se da por
  /// asentada (la decisión S04-120 queda derogada por la de
  /// este grupo): sin la mensualidad vigente no se confirma
  /// un total incompleto; el botón queda en reintento.
  void _cargarAjustes() {
    LocalDb.instance.getAjustes().then((aj) {
      if (mounted) {
        setState(() {
          // Yunque 3 (K6-3): lector tolerante de flags A2-D2.
          _promoActiva = flagAjusteTolerante(aj['promo_suplementos']);
          // 1.49 DIN2-4-09 (a): sin literal de reserva — si la
          // clave falta en ajustes, la mensualidad queda null y
          // la pantalla lo dice (el servidor calcula el precio
          // de inscripción); antes pintaba 2000/2500 inventados
          // y el asiento podía diferir de lo mostrado.
          _mensualEfectivo = montoAjusteTolerante(aj['mensualidad']);
          _mensualTransferencia =
              montoAjusteTolerante(aj['transferencia']);
          _ajustesCargados = true;
          _ajustesFallo = false;
        });
      }
    }, onError: (Object e) {
      AppLog.error('venta_suplemento_inscripcion', 'ajustes_fallo',
          d: '$e');
      if (mounted) {
        setState(() => _ajustesFallo = true);
        mostrarSnack(context,
            'No se pudo leer la mensualidad vigente: sin ella '
            'no se puede revisar ni confirmar esta venta',
            significado: SignificadoChip.error);
      }
    });
  }

  @override
  void dispose() {
    _nombre.dispose();
    _telefono.dispose();
    _carnet.dispose();
    super.dispose();
  }

  // X3-01 (ALTA): guarda de reentrada a la ENTRADA del flujo,
  // como en Inscribir: la bandera se activa ANTES del primer
  // await (permiso, validaciones y diálogos) y el envoltorio
  // la limpia en TODAS las salidas. En la base, _guardando se
  // activaba recién tras el diálogo de confirmación y un
  // doble toque abría dos flujos completos en paralelo (dos
  // ops distintas: cliente duplicado, venta duplicada y
  // stock descontado dos veces).
  Future<void> _confirmar() async {
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      await _confirmarAhora();
    } catch (e) {
      // 1.50 A8d-19: un fallo de BD en las lecturas del
      // confirmar (duplicados, stock) se registra y se
      // avisa — antes era un toque mudo.
      AppLog.error('venta_suplemento_inscripcion', 'confirmar_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar la operación: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _confirmarAhora() async {
    // Pieza añadida de la oleada (hermana de YB-SER-01): la
    // op compuesta inscripcion_venta_suplemento exige en el
    // servidor inscribir Y VENDER; la entrada de Inscribir
    // solo comprueba el permiso de inscribir. Sin esta
    // segunda guarda, un entrenador con inscribir pero sin
    // vender suplementos completaba el flujo, veía éxito y
    // el servidor rebotaba la op ENTERA (ni cliente ni
    // venta). Guarda dentro del flujo, antes de cualquier
    // diálogo, como en ventaRapidaSuplemento.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canVenderSuplementos,
        'vender suplementos')) {
      return;
    }
    if (!mounted) return;
    // 1.39 (G4-04): la op compuesta también INSCRIBE — sin el
    // permiso de inscribir, el servidor la rebota entera. La
    // ruta de entrada (venta_suplemento.dart) ya lo exige al
    // abrir; esta es la revalidación al confirmar.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canInscribirClientes,
        'inscribir clientes')) {
      return;
    }
    if (!mounted) return;
    final nombre = _nombre.text.trim();
    if (nombre.isEmpty) {
      await DialogoApp.confirmar(context,
          titulo: 'Falta el nombre',
          mensaje: 'Escribe el nombre del nuevo cliente.',
          aceptar: 'Entendido',
          cancelar: null);
      return;
    }
    final carnet = _carnet.text.trim();
    // 1.37.1 (rectificación de Jc 2026-11-20): el formato
    // del carnet NO se comprueba en esta alta tampoco —
    // nunca bloquea una inscripción (ver validarCarnet).
    // El aviso de fecha dudosa y el chequeo de duplicados
    // siguen su curso más abajo, como en Inscribir.
    // Argón Clientes #1: teléfono con formato válido (el alta
    // normal SÍ lo exige) y chequeo de DUPLICADOS antes de
    // tocar el stock: sin esto, un comprador ya inscrito (o un
    // teléfono de 7 dígitos) creaba un cliente duplicado o la
    // op rebotaba en el servidor con el stock ya descontado
    // en el teléfono.
    // Yunque 2.34 (D-5): se valida el teléfono SANITIZADO
    // (la regla de la casa, como en Inscribir): teclear o
    // pegar «5358191577» es el mismo número que «58191577»
    // con prefijo, y la validación sobre el crudo lo
    // rechazaba. El payload de más abajo ya sanitizaba; la
    // validación y el chequeo de duplicados quedaban con el
    // valor sin limpiar.
    final telCrudo = _telefono.text.trim();
    final tel =
        telCrudo.isEmpty ? '' : (sanitizarTelefono(telCrudo) ?? '');
    if (telCrudo.isNotEmpty && !validarTelefono(tel)) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa el teléfono',
          mensaje: 'El teléfono debe tener 8 dígitos empezando '
              'con 5 o 6 (o déjalo vacío).',
          aceptar: 'Entendido',
          cancelar: null);
      return;
    }
    final dups = await posiblesDuplicados(
        nombre: nombre,
        carnet: carnet.isEmpty ? null : carnet,
        telefono: tel.isEmpty ? null : tel,
        incluirNoActivos: true);
    if (!mounted) return;
    final carnetDigitos = carnet.replaceAll(RegExp(r'[^0-9]'), '');
    // Yunque 1.37 (E-02): unicidad sobre el valor completo
    // (6 u 11), la misma que Inscribir — esta alta con venta
    // usaba la regla vieja de solo-11.
    final carnetDuplicado =
        carnetBloqueaInscripcion(carnetDigitos, dups);
    if (carnetDuplicado) {
      final dueno = dups.firstWhere(
          (d) => d['_motivo'] == 'mismo carnet');
      await DialogoApp.confirmar(context,
          titulo: 'Carnet duplicado',
          mensaje: 'El carnet $carnet ya pertenece a '
              '"${dueno['nombre']}"${coletillaEstadoDuplicado(dueno)}. '
              'Cada carnet corresponde a '
              'un solo cliente: no se puede inscribir de nuevo.',
          aceptar: 'Entendido',
          cancelar: null);
      return;
    }
    // F3B-13: el posible duplicado ya NO abre un modal:
    // viaja a la revisión en pantalla, entre el resumen y
    // los botones, con la acción prudente primero. El
    // carnet duplicado (arriba) sigue bloqueando aquí:
    // eso no es un aviso, es una imposibilidad.

    // Lote 3 (BLOQUEANTE, espejo del bloqueo USD de la venta simple):
    // sin tasa válida no se puede confirmar una venta en USD.
    // Luna lote-3 MEDIO: NaN e infinito también pasan `<= 0`.
    if (widget.moneda == 'USD' &&
        (widget.usdTasa == null ||
            !widget.usdTasa!.isFinite ||
            widget.usdTasa! <= 0)) {
      await DialogoApp.confirmar(context,
          titulo: 'Revisa la valoración',
          mensaje: 'Esta venta es en USD pero no hay una tasa válida. '
              'Vuelve a la pantalla anterior y revisa la valoración '
              'antes de inscribir.',
          aceptar: 'Entendido',
          cancelar: null);
      return;
    }

    // Argón P1#2-parte: pre-chequeo de stock antes del diálogo de
    // confirmación (la transacción ya lo valida, pero tarde).
    if (widget.cantidad < 1) {
      await DialogoApp.confirmar(context,
          titulo: 'Stock insuficiente',
          mensaje: 'Indica una cantidad mayor que 0.',
          aceptar: 'Entendido',
          cancelar: null);
      return;
    }
    {
      final sidPre =
          (widget.suplemento['id'] as num?)?.toInt();
      // 20×20 T3 · S04-130: sin id o sin fila NO se pasa en
      // silencio a la revisión (el fallo solo aparecía tras
      // confirmar, dentro de la transacción): bloqueo
      // previo nombrando la causa.
      if (sidPre == null) {
        await DialogoApp.confirmar(context,
            titulo: 'Suplemento no verificado',
            mensaje: 'No se pudo identificar el suplemento '
                'de esta venta: no se puede confirmar sin '
                'verificar su stock. Vuelve a la pantalla '
                'anterior y elígelo de nuevo.',
            aceptar: 'Entendido',
            cancelar: null);
        return;
      }
      final dbPre = await LocalDb.instance.db;
      final rowsPre = await dbPre.query('suplementos',
          columns: ['data'], where: 'id = ?', whereArgs: [sidPre]);
      // 1.36 H-B3 (136-716): tras el await del pre-chequeo
      // se comprueba mounted antes de abrir el diálogo
      // siguiente (el contexto puede estar desmontado).
      if (!mounted) return;
      if (rowsPre.isEmpty) {
        await DialogoApp.confirmar(context,
            titulo: 'Suplemento no verificado',
            mensaje: 'El suplemento de esta venta ya no '
                'está en el catálogo local: no se puede '
                'confirmar sin verificar su stock. Vuelve '
                'a la pantalla anterior y elígelo de nuevo.',
            aceptar: 'Entendido',
            cancelar: null);
        return;
      }
      final dataPre = jsonDecode(rowsPre.first['data'] as String)
          as Map<String, dynamic>;
      final stockPre = (dataPre['stock'] as num?)?.toInt() ?? 0;
      if (widget.cantidad > stockPre) {
        await DialogoApp.confirmar(context,
            titulo: 'Stock insuficiente',
            mensaje:
                'Solo quedan $stockPre en stock.',
            aceptar: 'Entendido',
            cancelar: null);
        return;
      }
    }

    // F3B-13 (1.48): la confirmación ya no es un modal —
    // la revisión se pinta en ESTA pantalla (recibo con
    // mensualidad y suplemento con sus importes, total
    // héroe y método una sola vez; el posible duplicado
    // entre el resumen y los botones). El registro solo
    // ocurre desde el «Confirmar…» de esa vista.
    if (!mounted) return;
    setState(() {
      _revNombre = nombre;
      _revTel = tel;
      _revCarnet = carnet;
      _dupsRevision = dups;
      _revisando = true;
    });
  }

  /// 20×20 T3 · S04-129 (+ S04-130 al abrir): chequeo de
  /// la venta heredada ANTES de que el usuario teclee al
  /// cliente. Si algo no vale — tasa USD, cantidad,
  /// precios, suplemento identificable o stock — se dice
  /// aquí y se vuelve a la pantalla anterior a corregirlo,
  /// sin formulario perdido. El chequeo de _confirmar se
  /// conserva como revalidación (el stock puede moverse
  /// mientras se llena el formulario).
  Future<void> _validarVentaAlAbrir() async {
    if (!mounted) return;
    String? problema;
    if (widget.moneda == 'USD' &&
        (widget.usdTasa == null ||
            !widget.usdTasa!.isFinite ||
            widget.usdTasa! <= 0)) {
      problema = 'Esta venta es en USD pero no hay una tasa '
          'válida. Vuelve a la pantalla anterior y revisa '
          'la valoración antes de inscribir.';
    } else if (widget.cantidad < 1) {
      problema = 'La cantidad de la venta no es válida. '
          'Vuelve a la pantalla anterior y corrígela.';
    } else if (!widget.precio.isFinite ||
        widget.precio < 0 ||
        !widget.precioOficial.isFinite ||
        widget.precioOficial < 0) {
      problema = 'El precio de la venta no es válido. '
          'Vuelve a la pantalla anterior y corrígelo.';
    } else {
      final sid = (widget.suplemento['id'] as num?)?.toInt();
      if (sid == null) {
        problema = 'No se pudo identificar el suplemento '
            'de esta venta. Vuelve a la pantalla anterior '
            'y elígelo de nuevo.';
      } else {
        final db = await LocalDb.instance.db;
        final rows = await db.query('suplementos',
            columns: ['data'], where: 'id = ?', whereArgs: [sid]);
        if (!mounted) return;
        if (rows.isEmpty) {
          problema = 'El suplemento de esta venta ya no '
              'está en el catálogo local. Vuelve a la '
              'pantalla anterior y elígelo de nuevo.';
        } else {
          final data = jsonDecode(rows.first['data'] as String)
              as Map<String, dynamic>;
          final stock = (data['stock'] as num?)?.toInt() ?? 0;
          if (widget.cantidad > stock) {
            problema = 'Solo quedan $stock en stock y la '
                'venta pide ${widget.cantidad}. Vuelve a la '
                'pantalla anterior y ajusta la cantidad.';
          }
        }
      }
    }
    if (problema == null || !mounted) return;
    await DialogoApp.confirmar(context,
        titulo: 'Revisa la venta',
        mensaje: problema,
        aceptar: 'Volver',
        cancelar: null);
    if (mounted) Navigator.of(context).pop();
  }

  /// F3B-13: el registro efectivo de la inscripción +
  /// venta, disparado SOLO desde el «Confirmar…» de la
  /// revisión en pantalla, con su guarda de reentrada
  /// propia (la de _confirmar ya se liberó al entrar en
  /// la revisión).
  Future<void> _registrarRevision() async {
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      await _registrarRevisionAhora();
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _registrarRevisionAhora() async
    {
      // v1.4.0 (Argón §8): fecha de negocio en hora de La Habana.
      final hoy = hoyHabanaIso();
      // Yunque B (YB-CLI-09/10): lo que se GUARDA va limpio —
      // la validación limpia solo para comprobar y el payload
      // recibía el texto crudo («5819 1577» nacía sucio en
      // clientes.telefono, contra la regla de la casa). El
      // teléfono se sanitiza a sus 8 dígitos y el carnet a
      // dígitos, como en Inscribir y en la ficha.
      // 1.36 H-B3 (136-718): el payload lleva el teléfono YA
      // validado en la fase de formulario (capturado en
      // _revTel, sanitizado y comprobado), no una
      // re-sanitización del texto crudo del campo.
      final telefono = _revTel;
      final carnetLimpio = _revCarnet.replaceAll(RegExp(r'[^0-9]'), '');
      // Argón #9 (ALTO): verificación de stock + descuento + encolado
      // en UNA sola transacción, igual que registrarVentaSuplemento.
      // Antes eran tres pasos sueltos sin validar stock: una venta
      // con cantidad > stock se encolaba igual y el stock quedaba
      // clampado a 0. Y NO se inserta fila optimista en
      // ventas_suplementos: ese espejo es puro (lo puebla el pull);
      // las lectoras de caja (ventasSuplementosCup/Usd) no filtraban
      // optimista == 1, así que la fila optimista contaba doble
      // mientras la op seguía en cola. La venta aparece en el
      // historial al sincronizar, igual que una venta normal.
      // (limpiarOptimista sigue limpiando filas optimistas viejas.)
      try {
      final payload = payloadInscripcionVentaSuplemento(
        nombre: _revNombre,
        telefono: telefono,
        sexo: _sexo,
        carnet: carnetLimpio,
        suplementoId: widget.suplemento['id'],
        cantidad: widget.cantidad,
        precio: widget.precio,
        moneda: widget.moneda,
        precioOficial: widget.precioOficial,
        notaPrecio: widget.notaPrecio,
        usdTasa: widget.usdTasa,
        fecha: hoy,
        metodoPago: _metodo,
      );
      // X3-01: mismo payload = mismo uuid de intento (un
      // reintento tras un fallo no duplica la op); payload
      // distinto = intento nuevo, como en Inscribir.
      final payloadIntentoJson = jsonEncode(payload);
      if (_opUuidIntento == null ||
          _payloadIntentoJson != payloadIntentoJson) {
        _opUuidIntento = const Uuid().v4();
        _payloadIntentoJson = payloadIntentoJson;
      }
      final opUuid = _opUuidIntento!;
        final sid = (widget.suplemento['id'] as num?)?.toInt();
        if (sid == null) throw Exception('Suplemento sin identificador');
        final db = await LocalDb.instance.db;
        await db.transaction((txn) async {
          final rows = await txn.query('suplementos',
              columns: ['data'], where: 'id = ?', whereArgs: [sid]);
          if (rows.isEmpty) throw Exception('Suplemento no encontrado');
          final data =
              jsonDecode(rows.first['data'] as String) as Map<String, dynamic>;
          final stockActual = (data['stock'] as num?)?.toInt() ?? 0;
          if (widget.cantidad > stockActual) {
            throw Exception(
                'Stock insuficiente (quedan $stockActual)');
          }
          data['stock'] = stockActual - widget.cantidad;
          await txn.update('suplementos', {'data': jsonEncode(data)},
              where: 'id = ?', whereArgs: [sid]);
          await LocalDb.instance.queueOp(
            opUuid: opUuid,
            tipo: 'inscripcion_venta_suplemento',
            payload: payload,
            txn: txn,
          );
        });
      } catch (e) {
        if (mounted) {
          AppLog.error('venta_suplemento_inscripcion', 'registrar_fallo', d: '$e');
          mostrarSnack(context, 'No se registró: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
        }
        return;
      }
      // Lote 3 (MEDIO): sin conexión (o antes del pull) el cliente
      // recién inscrito aún no existe en el espejo local: no aparece
      // en la lista ni en Control de Acceso hasta sincronizar. Se
      // avisa antes de salir, en vez de dejarlo descubrirlo.
      // 1.36 H-B3 (136-718): el aviso va ANTES de lanzar el push
      // (antes el push salía primero y el aviso de «en cola»
      // llegaba cuando el envío ya estaba en marcha: el texto
      // ahora describe el estado real al confirmarse — encolado
      // y pendiente de sincronizar).
      if (mounted) {
        await DialogoApp.confirmar(context,
            titulo: 'Inscripción en cola',
            // Yunque Exhaustivo 1.37 (X3-04): el cierre se
            // condiciona a la MISMA señal que el banner
            // (_promoActiva): sin promo activa no se promete
            // el mes gratis que el servidor no va a otorgar.
            mensaje: _promoActiva
                ? 'Cliente, mes gratis y venta quedaron encolados. '
                    'El cliente aparecerá en la lista de clientes, en '
                    'Control de Acceso y en la gaveta del turno cuando el '
                    'teléfono sincronice.'
                : 'Cliente y venta quedaron encolados. '
                    'El cliente aparecerá en la lista de clientes, en '
                    'Control de Acceso y en la gaveta del turno cuando el '
                    'teléfono sincronice.',
            aceptar: 'Entendido',
            cancelar: null);
      }
      // X3-01: guardado completo — el intento se cierra.
      _opUuidIntento = null;
      _payloadIntentoJson = null;
      unawaited(SyncEngine.instance.push());
      if (mounted) Navigator.pop(context, true);
    }

  @override
  Widget build(BuildContext context) {
    // 1.50 A8d-21: como la venta completa — mientras la op
    // compuesta se encola, Atrás no sale (salir y reintentar
    // duplicaba cliente/venta).
    return PopScope(
      canPop: !_guardando,
      child: Scaffold(
      appBar: appBarIron( 'Nuevo cliente y venta de suplemento'),
      // F3B-13: en revisión, el cuerpo es el recibo en la
      // misma pantalla; el formulario vuelve con «Volver
      // y revisar» de la barra inferior.
      body: _revisando
          ? _vistaRevision()
          : ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          const SyncBanner(compact: true),
          const SizedBox(height: AppEspacio.md),
          // Rediseño 1.20 (§D, solo presentación): la banda
          // del producto va PRIMERA — qué se vende y por
          // cuánto se ve mientras se rellena el formulario.
          const EncabezadoSeccion(
              titulo: 'Venta del suplemento'),
          Tarjeta(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1.25 T120 (F4-19): la banda lleva la foto del
                // producto, como en el resto de pantallas de
                // venta (antes era solo texto).
                _FotoBandaVenta(sup: widget.suplemento),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text('${widget.suplemento['nombre']}',
                          style: AppTexto.subtitulo),
                      const SizedBox(height: 4),
                      Text(
                        _lineaVenta(),
                        style: AppTexto.cuerpo,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const EncabezadoSeccion(
              titulo: 'Datos del cliente'),
          CampoTexto(
            controller: _nombre,
            etiqueta: 'Nombre completo *',
            icono: Icons.person_outline_rounded,
          ),
          const SizedBox(height: AppEspacio.sm),
          CampoTexto(
            controller: _telefono,
            etiqueta: 'Teléfono (opcional)',
            icono: Icons.phone_rounded,
            teclado: TextInputType.phone,
          ),
          const SizedBox(height: AppEspacio.sm),
          // SL-6 (G05-12): el sexo se elige con el
          // SelectorIron de la casa (antes, ChoiceChip a
          // pelo solo en esta pantalla).
          SelectorIron<String?>(
            valor: _sexo,
            etiqueta: 'Sexo',
            pista: 'Sin especificar',
            tituloPanel: 'Sexo',
            opciones: const [
              OpcionSelector<String?>(null, 'Sin especificar'),
              OpcionSelector<String?>('M', 'Masculino'),
              OpcionSelector<String?>('F', 'Femenino'),
            ],
            alCambiar: (v) => setState(() => _sexo = v),
          ),
          const SizedBox(height: AppEspacio.sm),
          CampoTexto(
            controller: _carnet,
            // 1.25 T120 (F4-05): la etiqueta prometía «6
            // dígitos» pero la validación acepta también el
            // de 11 (los invitados traen 11): quien inscribía
            // a un invitado creía que su carnet no servía.
            // 1.37.1: sin longitudes en la etiqueta — el
            // formato no es una puerta (rectificación de Jc).
            etiqueta: 'Carnet (opcional)',
            icono: Icons.badge_rounded,
            teclado: TextInputType.number,
            onChanged: (_) => setState(() {}),
          ),
          // v1.5.0 (Bloque G): aviso de fecha imposible (no bloquea).
          if (carnetFechaInvalida(_carnet.text))
            const AvisoFechaCarnet(),
          const EncabezadoSeccion(
              titulo: 'Método de pago'),
          const Text(
              'La inscripción se paga con este método; el suplemento '
              'se cobra aparte, en efectivo.',
              style: AppTexto.secundario),
          const SizedBox(height: 4),
          // SL-6 (G05-12): el método, también con
          // SelectorIron de la casa.
          SelectorIron<String>(
            valor: _metodo,
            etiqueta: 'Método de pago',
            tituloPanel: 'Método de pago',
            opciones: const [
              OpcionSelector<String>('efectivo', 'Efectivo'),
              OpcionSelector<String>(
                  'transferencia', 'Transferencia'),
            ],
            alCambiar: (v) {
              // P-GES-47: método normalizado en UN sitio.
              if (v != null) {
                setState(() => _metodo = metodoNormalizadoVenta(v));
              }
            },
          ),
          const EncabezadoSeccion(
              titulo: 'Mensualidad inicial'),
          Tarjeta(
            child: Row(
              children: [
                Icon(Icons.payments_rounded,
                    color: AppColores.textoSecundario(context)),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    // F2B-13: con su IMPORTE, no solo el método.
                    _mensualidadActual == null
                        ? 'Se cobrará la mensualidad vigente '
                            '${_metodo == 'efectivo' ? 'en efectivo' : 'por transferencia'} al inscribir.'
                        : 'Se cobrará la mensualidad vigente: '
                            '${fmtMonto(_mensualidadActual)} CUP '
                            '${_metodo == 'efectivo' ? 'en efectivo' : 'por transferencia'} al inscribir.',
                    style: AppTexto.cuerpo,
                  ),
                ),
              ],
            ),
          ),
          // 1.36 H-B3 (136-718): el banner de promo entra con
          // transición (antes aparecía de golpe tras getAjustes
          // y desplazaba el formulario). 136-717: icono y texto
          // con el token de marca sobre el tinte naranja (antes
          // textoSecundario, que no es color de marca).
          AnimatedSize(
            duration: AppMovimiento.media,
            alignment: Alignment.topCenter,
            child: !_promoActiva
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.md),
                    child: Container(
                      padding: const EdgeInsets.all(AppEspacio.md),
                      decoration: BoxDecoration(
                        color: AppColores.naranja.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadio.md),
                        border: Border.all(
                            color: AppColores.naranja.withValues(alpha: 0.4)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.card_giftcard_rounded,
                              color: AppColores.textoNaranja(context)),
                          const SizedBox(width: AppEspacio.sm),
                          Expanded(
                            child: Text(
                              'Se le asignará 1 mes gratis por la promo.',
                              style: AppTexto.cuerpo.copyWith(
                                  color: AppColores.textoNaranja(context)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          // 1.36 H-B3 (136-718): la tasa USD se valida EN LÍNEA
          // al pintar la pantalla, no recién al confirmar.
          if (widget.moneda == 'USD' &&
              (widget.usdTasa == null ||
                  !widget.usdTasa!.isFinite ||
                  widget.usdTasa! <= 0)) ...[
            const SizedBox(height: AppEspacio.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 20, color: AppColores.alertaTexto(context)),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    'Venta en USD sin una tasa válida: vuelve a la '
                    'pantalla anterior y revisa la valoración antes '
                    'de inscribir.',
                    style: AppTexto.cuerpo.copyWith(
                        color: AppColores.alertaTexto(context)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      // 1.25 T120 (F4-19): el botón de confirmar va FIJO abajo,
      // como en el detalle y la venta completa — antes quedaba
      // al final del scroll y había que recorrer todo el
      // formulario para alcanzarlo.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
              AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
          child: _revisando
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // F3B-13: la acción PRUDENTE va antes
                    // que la irreversible — con un posible
                    // duplicado a la vista, lo primero que
                    // se alcanza es volver y revisar.
                    BotonSecundario(
                      texto: 'Volver y revisar',
                      icono: Icons.arrow_back_rounded,
                      onPressed: _guardando
                          ? null
                          : () => setState(() => _revisando = false),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                    BotonPrimario(
                      texto: _guardando
                          ? 'Registrando…'
                          : 'Confirmar inscripción + venta',
                      cargando: _guardando,
                      onPressed: _guardando ? null : _registrarRevision,
                    ),
                  ],
                )
              : Builder(builder: (context) {
            final stockSnap =
                (widget.suplemento['stock'] as num?)?.toInt() ?? 0;
            // 1.36 H-B3 (136-718): el botón deshabilitado por
            // stock EXPLICA el motivo junto al botón (antes se
            // apagaba en silencio).
            final motivoStock = _guardando
                ? null
                : stockSnap < 1
                    ? 'Sin stock disponible de este suplemento.'
                    : widget.cantidad > stockSnap
                        ? 'La cantidad (${widget.cantidad}) supera el '
                            'stock disponible ($stockSnap).'
                        : null;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (motivoStock != null) ...[
                  Text(
                    motivoStock,
                    textAlign: TextAlign.center,
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.alertaTexto(context)),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                ],
                BotonPrimario(
                  texto: _guardando
                      ? 'Revisando…'
                      // S04-124: con la lectura fallida, el
                      // botón lo dice y reintenta la lectura.
                      : _ajustesFallo
                          ? 'Sin mensualidad vigente: reintentar'
                          // S04-120: sin los ajustes leídos, el
                          // botón lo dice y no abre la revisión.
                          : !_ajustesCargados
                              ? 'Leyendo la mensualidad…'
                          // F3B-13 (1.48): el primario del
                          // formulario ya no confirma: abre el
                          // paso «Revisar» en la misma pantalla.
                          // El importe de la venta sigue a la
                          // vista en la banda del producto y en
                          // el recibo de la revisión (P-GES-47
                          // se conserva ahí: el «Confirmar…»
                          // nombra la acción completa).
                          : 'Revisar la inscripción + venta',
                  // 1.36 H-B3 (136-718): progreso visible al
                  // registrar (indicador del botón de la casa).
                  cargando: _guardando,
                  // Argón P1#2-parte: deshabilitado sin stock o si la
                  // cantidad supera el stock del snapshot (el pre-chequeo
                  // en _confirmar relee el stock vivo antes de confirmar).
                  onPressed: (_guardando || motivoStock != null)
                      ? null
                      : _ajustesFallo
                          ? _cargarAjustes
                          : !_ajustesCargados
                              ? null
                              : _confirmar,
                ),
              ],
            );
          }),
        ),
      ),
    ),
    );
  }

  /// F3B-13 (1.48): una fila del recibo de la revisión.
  Widget _filaRevision(String concepto, String valor,
      {bool heroe = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(concepto,
                style: heroe
                    ? AppTexto.subtitulo
                    : AppTexto.secundario),
          ),
          Flexible(
            child: Text(
              valor,
              textAlign: TextAlign.end,
              style: (heroe ? AppTexto.titulo : AppTexto.cuerpo)
                  .copyWith(fontFeatures: const [
                FontFeature.tabularFigures()
              ]),
            ),
          ),
        ],
      ),
    );
  }

  /// F3B-13 (1.48): el paso «Revisar» EN la pantalla —
  /// el recibo de la inscripción + venta (mensualidad y
  /// suplemento con sus importes, total héroe y el método
  /// dicho UNA sola vez) y, si hay posible duplicado, su
  /// aviso ENTRE el resumen y los botones de la barra
  /// inferior (donde la acción prudente va primero).
  Widget _vistaRevision() {
    final totalTxt =
        textoTotalVenta(_total, widget.moneda, widget.usdTasa);
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        const EncabezadoSeccion(titulo: 'Revisar antes de confirmar'),
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _filaRevision('Cliente', _revNombre),
              _filaRevision(
                'Suplemento',
                '${widget.suplemento['nombre']} × ${widget.cantidad} = $totalTxt',
              ),
              if (_mensualidadActual != null)
                _filaRevision('Mensualidad inicial',
                    '${fmtMonto(_mensualidadActual)} CUP'),
              // El método se dice UNA sola vez en el recibo.
              _filaRevision(
                'Método',
                _metodo == 'efectivo' ? 'Efectivo' : 'Transferencia',
              ),
              const Divider(height: 20),
              _filaRevision(
                'Total a cobrar ahora',
                _mensualidadActual != null && widget.moneda == 'CUP'
                    ? '${fmtMonto(_mensualidadActual! + _total)} CUP'
                    : totalTxt,
                heroe: true,
              ),
              const SizedBox(height: 4),
              Text(
                'El suplemento se cobra aparte, en efectivo.',
                style: AppTexto.secundario,
              ),
              if (_promoActiva)
                Padding(
                  padding: const EdgeInsets.only(top: AppEspacio.xs),
                  child: Text(
                    'Se le asignará 1 mes de mensualidad gratis (promo activa).',
                    style: AppTexto.secundario,
                  ),
                ),
            ],
          ),
        ),
        if (_dupsRevision.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.md),
          Container(
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              color: AppColores.alerta.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadio.md),
              border: Border.all(
                  color: AppColores.alerta.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.person_search_rounded,
                        size: 20,
                        color: AppColores.alertaTexto(context)),
                    const SizedBox(width: AppEspacio.sm),
                    Text(
                      'Posible duplicado',
                      style: AppTexto.subtitulo.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ],
                ),
                const SizedBox(height: AppEspacio.sm),
                for (final d in _dupsRevision)
                  Text(
                    '• ${d['nombre']} (${d['_motivo']}'
                    '${coletillaEstadoDuplicado(d)})',
                    style: AppTexto.cuerpo,
                  ),
                const SizedBox(height: AppEspacio.sm),
                Text(
                  'Si es la misma persona, vuelve y revisa '
                  'antes de confirmar: inscribirla de nuevo '
                  'la duplicaría.',
                  style: AppTexto.secundario,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  String _lineaVenta() {
    final base =
        '${widget.cantidad} x ${widget.precio.toStringAsFixed(2)} ${widget.moneda}';
    final t = widget.usdTasa;
    final tasaTxt = (t != null && t > 0) ? ' (tasa ${t.toStringAsFixed(2)})' : '';
    return '$base$tasaTxt\n'
        'Total: ${textoTotalVenta(_total, widget.moneda, widget.usdTasa)}';
  }
}

/// F4-19: miniatura del producto en la banda de la venta —
/// mismo patrón de resolución que la del catálogo
/// (resolverFotoSuplemento, en fotos.dart).
// 1.49 (A8d-12): la resolución vive en FotoResueltaSuplemento;
// aquí queda solo la presentación.
class _FotoBandaVenta extends StatelessWidget {
  final Map<String, dynamic> sup;
  const _FotoBandaVenta({required this.sup});

  @override
  Widget build(BuildContext context) {
    return FotoResueltaSuplemento(
      sup: sup,
      builder: (ctx, f, estado, error) {
        // 1.36 H-B3 (136-716): mientras carga NO se pinta
        // «sin foto» (parpadeo): hay un estado de carga propio
        // del mismo tamaño.
        if (estado == ConnectionState.waiting) {
          return const SizedBox(
            width: 56,
            height: 56,
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColores.naranja),
              ),
            ),
          );
        }
        if (f == null) {
          // SL-6 (G05-13): la marca de «sin foto» es la
          // única de la casa (PlaceholderSuplemento).
          return const SizedBox(
            width: 56,
            height: 56,
            child: PlaceholderSuplemento(alto: 56),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.md),
          child: Image(
            image: providerFotoAcotada(FileImage(f), ancho: 256),
            width: 56,
            height: 56,
            fit: BoxFit.cover,
            // 1.36 H-B3 (136-716): el error conserva el MISMO
            // tamaño 56×56 (antes el placeholder sin SizedBox
            // rompía el Row) y la imagen entra con crossfade.
            errorBuilder: (_, __, ___) => const SizedBox(
              width: 56,
              height: 56,
              child: PlaceholderSuplemento(alto: 56),
            ),
            frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded) return child;
              return AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: AppMovimiento.corta,
                child: child,
              );
            },
          ),
        );
      },
    );
  }
}
