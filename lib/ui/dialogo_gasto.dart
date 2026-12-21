import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../localdb.dart';
import '../permisos_entrenador.dart';
import '../sync.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// 1.44 (G-01): las categorías CERRADAS del gasto — la
/// misma lista que valida el puente
/// (ironbody/sync.py · CATEGORIAS_GASTO): lo que no esté
/// aquí, el servidor lo guarda como «Otros».
const List<String> kCategoriasGasto = [
  'Renta',
  'Limpieza',
  'Mantenimiento',
  'Trámites',
  'Recargas',
  'Compras',
  'Otros',
];

/// Los datos completos de un gasto tal como los recoge
/// el diálogo (registro y edición comparten el formulario).
typedef DatosGasto = ({
  String fecha,
  String concepto,
  double monto,
  String categoria,
  String metodo,
  String nota,
});

/// 1.27: flujo ÚNICO de registrar un gasto (op sync
/// 'gasto'), compartido por el Panel del dueño
/// (AdminScreen) y la pantalla de Gastos del entrenador
/// con el permiso can_registrar_gastos. Antes el flujo
/// vivía solo dentro de AdminScreen con guarda de
/// dueño: el permiso existía en la lista y el servidor
/// lo verificaba (permisos_ops: 'gasto' →
/// can_registrar_gastos), pero ningún entrenador podía
/// llegar a él — permiso sin efecto real.
///
/// Devuelve true si el gasto quedó encolado.
/// 1.45 (GASTOS-AVISO-RENTA b): [categoriaInicial]
/// preselecciona la categoría del diálogo — la usa el
/// «Registrar» de cada aviso de fijo de la pantalla de
/// Gastos, que antes abría el flujo genérico sin
/// preselección y obligaba a elegir a mano justo la
/// categoría que el aviso ya sabía.

/// 1.49 (A5b-08): el esqueleto queueOp + log + snack + push
/// se repetía en los tres flujos de gasto (agregar, editar,
/// anular) — solo cambian el tipo de op, el payload, la
/// etiqueta de la bitácora y los textos. Un solo esqueleto;
/// cada flujo conserva sus guardas y sus textos verbatim.
/// Devuelve el mismo bool que devolvían los flujos: false si
/// el encolado falló (con su snack de error), true si quedó
/// encolado (con su snack de éxito y el empuje pedidos).
Future<bool> _encolarGasto(
  BuildContext context, {
  required String tipo,
  required Map<String, dynamic> payload,
  required String etiquetaFallo,
  required String Function(Object e) textoError,
  required String textoExito,
}) async {
  try {
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: tipo,
      payload: payload,
    );
  } catch (e) {
    if (context.mounted) {
      AppLog.error('dialogo_gasto', etiquetaFallo, d: '$e');
      mostrarSnack(context, textoError(e),
          significado: SignificadoChip.error);
    }
    return false;
  }
  if (!context.mounted) return true;
  mostrarSnack(context, textoExito,
      significado: SignificadoChip.exito);
  SyncEngine.instance.push();
  return true;
}

Future<bool> agregarGastoFlow(BuildContext context,
    {String? categoriaInicial}) async {
  // H-02 (Argón 1.27): guarda de permiso DENTRO del
  // flujo compartido, antes de abrir el diálogo. Las
  // pantallas que lo llaman pueden quedar abiertas en
  // segundo plano con el permiso ya revocado: sin esta
  // guarda, el entrenador seguía registrando y veía el
  // falso «Gasto guardado (se sincronizará)» mientras
  // el servidor rebotaba la op. El servidor sigue
  // siendo el cinturón final (permisos_ops).
  if (!AuthService().isOwner &&
      !PermisosEntrenador().canRegistrarGastos) {
    mostrarSnack(
        context,
        'No tienes permiso para registrar gastos. '
        'Pídeselo al dueño.',
        significado: SignificadoChip.error);
    return false;
  }
  final datos = await showDialog<DatosGasto>(
    context: context,
    builder: (_) => DialogoAgregarGasto(categoriaInicial: categoriaInicial),
  );
  if (datos == null || !context.mounted) return false;
  // (M2-A A7) re-chequeo DECISIVO justo antes de encolar: el
  // chequeo de arriba leyó la foto en caché al ABRIR; si el
  // permiso se revocó con el diálogo abierto, el «Gasto
  // guardado» era falso (el servidor rebotaba la op en
  // silencio). Aquí se corta con el motivo en claro.
  if (!AuthService().isOwner &&
      !PermisosEntrenador().canRegistrarGastos) {
    mostrarSnack(
        context,
        'Tu permiso para registrar gastos cambió mientras '
        'escribías: el gasto NO se guardó.',
        significado: SignificadoChip.error);
    return false;
  }
  // (M2-A A7) el encolado también puede fallar: nada de
  // silencio — sin op en cola no hay gasto, y el snack de
  // éxito de abajo sería mentira.
  return _encolarGasto(
    context,
    tipo: 'gasto',
    payload: {
      // 1.44 (G-03): la fecha la elige quien registra
      // (por defecto hoy; nunca futura: el diálogo la
      // limita). Antes el gasto nacía SIEMPRE con la
      // fecha del teléfono y un gasto de ayer era
      // imposible de asentar en su día.
      'fecha': datos.fecha,
      'concepto': datos.concepto,
      'monto': datos.monto,
      'categoria': datos.categoria,
      'metodo': datos.metodo,
      if (datos.nota.isNotEmpty) 'nota': datos.nota,
    },
    etiquetaFallo: 'guardar_fallo',
    textoError: (e) =>
        'No se pudo guardar el gasto: ${mensajeErrorAmable(e)}',
    textoExito: 'Gasto guardado (se sincronizará)',
  );
}

/// 1.44 (G-04): flujo de EDITAR un gasto ya sincronizado
/// (op 'editar_gasto'). El mismo diálogo, precargado. El
/// servidor decide la autoría (dueño: cualquiera;
/// entrenador: solo los suyos) — la app no finge el
/// veredicto: si la op rebota, la incidencia lo dice.
/// [gasto] es la fila del espejo (con su id del servidor).
Future<bool> editarGastoFlow(
    BuildContext context, Map<String, dynamic> gasto) async {
  final id = (gasto['id'] as num?)?.toInt() ?? 0;
  if (id <= 0) {
    mostrarSnack(
        context,
        'Este gasto aún no se ha sincronizado: cuando '
        'suba, podrás editarlo.',
        significado: SignificadoChip.alerta);
    return false;
  }
  final datos = await showDialog<DatosGasto>(
    context: context,
    builder: (_) => DialogoAgregarGasto(inicial: gasto),
  );
  if (datos == null || !context.mounted) return false;
  return _encolarGasto(
    context,
    tipo: 'editar_gasto',
    payload: {
      'gasto_id': id,
      'fecha': datos.fecha,
      'concepto': datos.concepto,
      'monto': datos.monto,
      'categoria': datos.categoria,
      'metodo': datos.metodo,
      'nota': datos.nota,
    },
    etiquetaFallo: 'editar_fallo',
    textoError: (e) =>
        'No se pudo guardar la corrección: ${mensajeErrorAmable(e)}',
    textoExito: 'Gasto corregido (se sincronizará)',
  );
}

/// 1.44 (G-04): flujo de ANULAR un gasto (op
/// 'anular_gasto', solo dueño — la puerta del servidor
/// lo exige; la pantalla ni ofrece la acción a quien no
/// es dueño). Pide el motivo (opcional pero ofrecido:
/// queda en la fila para siempre) y confirma con el
/// resumen del gasto: anular no borra, marca.
Future<bool> anularGastoFlow(
    BuildContext context, Map<String, dynamic> gasto) async {
  final id = (gasto['id'] as num?)?.toInt() ?? 0;
  if (id <= 0) {
    mostrarSnack(
        context,
        'Este gasto aún no se ha sincronizado: cuando '
        'suba, podrás anularlo.',
        significado: SignificadoChip.alerta);
    return false;
  }
  final motivo = await showDialog<String>(
    context: context,
    builder: (_) => _DialogoAnularGasto(gasto: gasto),
  );
  if (motivo == null || !context.mounted) return false;
  return _encolarGasto(
    context,
    tipo: 'anular_gasto',
    payload: {
      'gasto_id': id,
      if (motivo.isNotEmpty) 'motivo': motivo,
    },
    etiquetaFallo: 'anular_fallo',
    textoError: (e) =>
        'No se pudo anular el gasto: ${mensajeErrorAmable(e)}',
    textoExito: 'Gasto anulado (se sincronizará)',
  );
}

/// Diálogo de anulación: resumen del gasto + motivo
/// opcional. StatefulWidget propio por su controlador
/// (regla de la casa).
class _DialogoAnularGasto extends StatefulWidget {
  final Map<String, dynamic> gasto;

  const _DialogoAnularGasto({required this.gasto});

  @override
  State<_DialogoAnularGasto> createState() =>
      _DialogoAnularGastoState();
}

class _DialogoAnularGastoState extends State<_DialogoAnularGasto> {
  final _motivoCtrl = TextEditingController();
  bool _anulando = false;

  @override
  void dispose() {
    _motivoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.gasto;
    return DialogoApp(
      titulo: 'Anular gasto',
      iconoTitulo: Icons.block_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '«${g['concepto'] ?? '—'}» · ${fmtFechaHabana(g['fecha'])} · '
            '${fmtMonto(g['monto'])} CUP dejará de contar en los '
            'totales. El gasto NO se borra: queda marcado '
            'como anulado, con tu motivo.',
          ),
          const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _motivoCtrl,
            etiqueta: 'Motivo (opcional)',
          ),
        ],
      ),
      acciones: [
        // 1.50 (B9b-08): la salida se llama «Cancelar»
        // como en todos los diálogos de la casa (este era
        // el único «Volver») y va en el botón secundario.
        BotonSecundario(
            texto: 'Cancelar',
            expandido: false,
            onPressed:
                _anulando ? null : () => Navigator.pop(context)),
        // P-GES-18 (1.48): anular va con BotonPeligro de la
        // casa (el diálogo ya nombra concepto e importe).
        BotonPeligro(
          texto: 'Anular gasto',
          icono: Icons.block_rounded,
          onPressed: _anulando
              ? null
              : () {
                  setState(() => _anulando = true);
                  Navigator.pop(context, _motivoCtrl.text.trim());
                },
        ),
      ],
    );
  }
}

/// 1.50 (B9b-10): la pregunta de la lectura ambigua del
/// gasto («1.500»: ¿1,5 o 1500?), extraída de _guardar
/// para que viva y se pruebe sola. Devuelve la lectura
/// elegida o null si se cancela.
Future<double?> preguntarLecturaAmbiguaGasto(
  BuildContext context, {
  required String crudo,
  required double comoDecimal,
  required double comoMiles,
}) {
  return showDialog<double>(
        context: context,
        // 1.36 H-B2 (136-688): el diálogo de ambigüedad
        // con el DialogoApp de la casa, no un AlertDialog
        // crudo.
        builder: (ctx) => DialogoApp(
          titulo: '¿Cuánto es?',
          iconoTitulo: Icons.help_outline_rounded,
          // 1.50 (B9b-10): las dos lecturas van con el
          // formato de la casa (fmtMonto: miles con '.' y
          // decimales con ',') — con toStringAsFixed las
          // dos se escribían casi igual y la elección que
          // decide el importe se leía al revés.
          contenido: Text('Escribiste «$crudo». Eso puede ser '
              '${fmtMonto(comoDecimal)} CUP o '
              '${fmtMonto(comoMiles)} CUP. '
              'Elige el monto correcto:'),
          acciones: [
            // 1.50 (B9b-10): salir sin elegir se VE —
            // «Cancelar» explícito (antes solo existía
            // tocando fuera, invisible).
            BotonSecundario(
              texto: 'Cancelar',
              expandido: false,
              onPressed: () => Navigator.pop(ctx),
            ),
            // 1.36 H-B2 (136-686): las dos lecturas con el
            // MISMO peso visual (antes una era botón de
            // texto y la otra, el botón principal).
            FilledButton(
              onPressed: () => Navigator.pop(ctx, comoDecimal),
              child: Text('${fmtMonto(comoDecimal)} CUP'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, comoMiles),
              child: Text('${fmtMonto(comoMiles)} CUP'),
            ),
          ],
        ),
      );
}

/// Diálogo de captura del gasto. StatefulWidget propio
/// con dispose de controladores en State.dispose()
/// (regla de la casa para diálogos con
/// TextEditingController).
class DialogoAgregarGasto extends StatefulWidget {
  /// 1.44 (G-04): fila del espejo a editar; null = gasto
  /// nuevo. El diálogo nace precargado con sus datos.
  final Map<String, dynamic>? inicial;

  /// 1.45 (GASTOS-AVISO-RENTA b): categoría con la que
  /// nace elegido el selector cuando el gasto es nuevo
  /// (la edición manda su propia fila y la ignora).
  final String? categoriaInicial;

  const DialogoAgregarGasto({super.key, this.inicial, this.categoriaInicial});

  @override
  State<DialogoAgregarGasto> createState() =>
      _DialogoAgregarGastoState();
}

class _DialogoAgregarGastoState extends State<DialogoAgregarGasto> {
  final _conceptoCtrl = TextEditingController();
  final _montoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();
  // 1.36 H-B2 (136-686): errores EN LÍNEA de cada campo
  // (antes todo era un snack genérico «Concepto o monto
  // inválidos» que no decía cuál campo fallaba).
  String? _errorConcepto;
  String? _errorMonto;

  // 1.44 (G-03/G-01/G-09): fecha elegible (por defecto
  // hoy), categoría de la lista cerrada y método.
  late DateTime _fecha;
  String _categoria = 'Otros';
  String _metodo = 'efectivo';

  bool get _editando => widget.inicial != null;

  @override
  void initState() {
    super.initState();
    final hoy = ahoraHabana();
    _fecha = DateTime(hoy.year, hoy.month, hoy.day);
    final ini = widget.inicial;
    if (ini != null) {
      _conceptoCtrl.text = '${ini['concepto'] ?? ''}';
      final m = (ini['monto'] as num?)?.toDouble();
      if (m != null) {
        _montoCtrl.text =
            m == m.roundToDouble() ? '${m.toInt()}' : '$m';
      }
      final f = DateTime.tryParse('${ini['fecha'] ?? ''}');
      if (f != null) _fecha = DateTime(f.year, f.month, f.day);
      final cat = '${ini['categoria'] ?? ''}';
      // 20×20 T5 · S06-127: la categoría guardada se conserva
      // TAL CUAL aunque ya no esté en la lista cerrada — el
      // selector la enseña como valor fuera de lista
      // (P-GES-91), visible, y guardar la mantiene; antes una
      // categoría fuera de lista se convertía en silencio en
      // «Otros» al guardar la edición.
      if (cat.isNotEmpty) _categoria = cat;
      // 20×20 T5 · S06-127: ídem el método — solo las dos
      // formas de la casa se fuerzan; cualquier otro valor
      // guardado se conserva y se enseña fuera de lista, no
      // se reclasifica a «efectivo» en silencio.
      final metGuardado = '${ini['metodo'] ?? ''}';
      if (metGuardado == 'transferencia') {
        _metodo = 'transferencia';
      } else if (metGuardado == 'efectivo') {
        _metodo = 'efectivo';
      } else if (metGuardado.isNotEmpty) {
        _metodo = metGuardado;
      }
      _notaCtrl.text = '${ini['nota'] ?? ''}';
    } else if (widget.categoriaInicial != null &&
        kCategoriasGasto.contains(widget.categoriaInicial)) {
      // 1.45 (GASTOS-AVISO-RENTA b): gasto nuevo con la
      // categoría del aviso que lo pidió ya elegida.
      _categoria = widget.categoriaInicial!;
    }
  }

  // Delta Argón 1.27 (#2): un doble toque en
  // «Guardar» no debe disparar dos Navigator.pop: el
  // segundo cerraría la pantalla que abrió el
  // diálogo. La bandera se toma síncrona al entrar
  // (antes de cualquier rebuild) y el botón queda
  // deshabilitado tras el primer toque válido.
  bool _guardando = false;

  @override
  void dispose() {
    _conceptoCtrl.dispose();
    _montoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  String get _fechaIso =>
      '${_fecha.year.toString().padLeft(4, '0')}-'
      '${_fecha.month.toString().padLeft(2, '0')}-'
      '${_fecha.day.toString().padLeft(2, '0')}';

  Future<void> _elegirFecha() async {
    final hoy = ahoraHabana();
    final elegida = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2020),
      lastDate: DateTime(hoy.year, hoy.month, hoy.day),
    );
    if (elegida == null || !mounted) return;
    setState(() =>
        _fecha = DateTime(elegida.year, elegida.month, elegida.day));
  }

  /// 1.32 (O2F2): el monto se compone en la hoja del pad;
  /// vuelve al controlador y _guardar valida como siempre.
  Future<void> _editarMontoConPad() async {
    final v = await mostrarHojaMontoPad(
      context,
      titulo: 'Monto del gasto (CUP)',
      valorInicial: _montoCtrl.text,
      sufijo: 'CUP',
    );
    if (v == null || !mounted) return;
    _montoCtrl.text = v;
    setState(() {});
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    final concepto = _conceptoCtrl.text.trim();
    final crudo = _montoCtrl.text.trim();
    // (M2-A A7) captura estricta: solo dígitos con UN
    // separador decimal. El tryParse de antes aceptaba la
    // notación científica ('1e5' = 100000) y dejaba pasar
    // formatos que nadie escribió a propósito.
    if (concepto.isEmpty ||
        !RegExp(r'^\d+([.,]\d+)?$').hasMatch(crudo)) {
      setState(() {
        _errorConcepto =
            concepto.isEmpty ? 'Escribe el concepto del gasto.' : null;
        _errorMonto = crudo.isEmpty ||
                !RegExp(r'^\d+([.,]\d+)?$').hasMatch(crudo)
            ? 'Escribe el monto con el pad (solo números).'
            : null;
      });
      return;
    }
    var monto = double.tryParse(crudo.replaceAll(',', '.'));
    // Clase N-2 (1.22 #2): NaN/Infinity pasaban el <= 0 y
    // el payload reventaba al codificarse a JSON.
    if (monto == null || !monto.isFinite || monto <= 0) {
      setState(() =>
          _errorMonto = 'El monto debe ser mayor que cero.');
      return;
    }
    setState(() => _guardando = true);
    // (M2-A A7) separador de miles ambiguo: «1.500» puede ser
    // 1.50 o 1500 — el parse crudo lo dejaba en 1.5 SIN AVISO
    // y un gasto de 1500 CUP quedaba registrado como 1.50.
    // Se pregunta, con las dos lecturas en claro.
    if (RegExp(r'^\d{1,3}[.,]\d{3}$').hasMatch(crudo)) {
      final comoMiles =
          double.parse(crudo.replaceAll(RegExp(r'[.,]'), ''));
      final comoDecimal = monto;
      final elegido = await preguntarLecturaAmbiguaGasto(
        context,
        crudo: crudo,
        comoDecimal: comoDecimal,
        comoMiles: comoMiles,
      );
      if (elegido == null || !mounted) {
        setState(() => _guardando = false);
        return;
      }
      monto = elegido;
    }
    // Redondeo a centavos y tope de cordura (un gasto del gym
    // no pasa de decenas de millones; más que eso es un error
    // de captura, no un gasto).
    monto = (monto * 100).round() / 100;
    if (monto <= 0 || monto > 99999999) {
      mostrarSnack(
          context,
          monto <= 0
              ? 'Concepto o monto inválidos'
              : 'Ese monto es demasiado grande para un gasto: '
                  'revisa si sobra algún cero.',
          significado: SignificadoChip.alerta);
      setState(() => _guardando = false);
      return;
    }
    if (!mounted) return;
    Navigator.pop(
        context,
        (
          fecha: _fechaIso,
          concepto: concepto,
          monto: monto,
          categoria: _categoria,
          metodo: _metodo,
          nota: _notaCtrl.text.trim(),
        ));
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: _editando ? 'Editar gasto' : 'Agregar gasto',
      iconoTitulo: Icons.receipt_long_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1.44 (G-03): la fecha se toca y se cambia; por
          // defecto, hoy; nunca una fecha futura.
          // 1.50 (B9b-04): la fecha lleva la piel ÚNICA del
          // campo de fecha de los diálogos de dinero — la
          // caja con borde, calendario y lápiz del Paso 1
          // del cobro — no un ListTile con chevron: la
          // misma acción diaria no tiene dos pieles.
          InkWell(
            onTap: _elegirFecha,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md, vertical: 10),
              decoration: BoxDecoration(
                border:
                    Border.all(color: AppColores.borde(context)),
                borderRadius:
                    BorderRadius.circular(AppRadio.sm),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_rounded,
                      size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Fecha: ${fmtFechaHabana(_fecha)}',
                      style: AppTexto.subtitulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.edit_rounded,
                      size: 16,
                      color: AppColores.textoSecundario(context)),
                ],
              ),
            ),
          ),
          CampoTexto(
              controller: _conceptoCtrl,
              etiqueta: 'Concepto (ej: pago de la luz)',
              errorText: _errorConcepto,
              onChanged: (_) {
                if (_errorConcepto != null) {
                  setState(() => _errorConcepto = null);
                }
              }),
          const SizedBox(height: 8),
          // 20×20 T2 · S06-134: el MONTO sube tras el
          // concepto (antes iba tras Categoría y Método):
          // el importe es el protagonista del gasto y los
          // dos selectores son su clasificación, no su
          // antesala. La validación no cambia.
          // 1.32 (O2F2, Pieza 4): el monto del gasto se
          // teclea con el pad del mostrador. La validación
          // de _guardar (incluida la guarda de ambigüedad
          // «1.500») queda intacta.
          CampoMontoPad(
            etiqueta: 'Monto (CUP)',
            valor: _montoCtrl.text,
            sufijo: 'CUP',
            onTap: () async {
              setState(() => _errorMonto = null);
              await _editarMontoConPad();
            },
          ),
          if (_errorMonto != null)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.xs),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_errorMonto!,
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.errorTexto(context))),
              ),
            ),
          const SizedBox(height: 8),
          // 1.44 (G-01/G-09): categoría de la lista
          // cerrada y método de pago.
          SelectorIron<String>(
            valor: _categoria,
            tituloPanel: 'Categoría del gasto',
            opciones: [
              for (final c in kCategoriasGasto) OpcionSelector(c, c),
            ],
            alCambiar: (v) {
              // 20×20 T5 · S06-131: sin sustitución silenciosa
              // ante un null — se conserva el valor actual.
              if (v != null) setState(() => _categoria = v);
            },
          ),
          const SizedBox(height: 8),
          // F2G-02 (118-18): Método con el MISMO patrón de
          // elección única que Categoría (SelectorIron), no
          // ChoiceChip en Wrap con otra forma.
          SelectorIron<String>(
            valor: _metodo,
            tituloPanel: 'Método de pago',
            opciones: const [
              OpcionSelector('efectivo', 'Efectivo'),
              OpcionSelector('transferencia', 'Transferencia'),
            ],
            alCambiar: (v) {
              // 20×20 T5 · S06-131: ídem categoría — un null
              // no reclasifica el método a «efectivo».
              if (v != null) setState(() => _metodo = v);
            },
          ),
          const SizedBox(height: 8),
          CampoTexto(
              controller: _notaCtrl,
              etiqueta: 'Nota (opcional)'),
        ],
      ),
      acciones: [
        // (M2-A A7) Cancelar también respeta la guarda: con
        // el guardado en vuelo, un Cancelar cerraba el
        // diálogo y el pop del guardado caía sobre la
        // pantalla de abajo.
        // 1.50 (B9b-08): las acciones son los botones de
        // la casa, como en el resto de diálogos (fuera el
        // TextButton/ElevatedButton con receta propia).
        BotonSecundario(
            texto: 'Cancelar',
            expandido: false,
            onPressed: _guardando
                ? null
                : () => Navigator.pop(context)),
        // 136-685: en curso se ve — el BotonPrimario de la
        // casa ya trae su spinner y su rótulo de carga.
        BotonPrimario(
          texto: 'Guardar',
          textoCargando: 'Guardando…',
          cargando: _guardando,
          expandido: false,
          onPressed: _guardando ? null : _guardar,
        ),
      ],
    );
  }
}
