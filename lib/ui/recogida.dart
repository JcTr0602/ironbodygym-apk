/// 1.37 (H4, diseño de Jc del 2026-10-27, reconfirmado el
/// 2026-11-19): flujo COMPARTIDO «Registrar recogida» —
/// el dueño anota el efectivo que un entrenador le entrega
/// EN MANO antes de subir sus pagos; al llegar los pagos,
/// el pendiente neto descuenta lo recogido (por monto,
/// más viejos primero) vía el libro C1
/// (`registrarEntregaEfectivo` con `permitirAnticipada`).
///
/// Hasta la 1.36 este flujo vivía SOLO dentro de admin.dart
/// y su única puerta era «Caja de hoy», que lista únicamente
/// entrenadores con pagos ya pendientes: el caso central de
/// H4 (el entrenador entrega el dinero ANTES de reportar su
/// primer pago, o con pendiente cero) no aparecía en ninguna
/// lista y la recogida no se podía registrar. Aquí viven el
/// diálogo, el registro y el selector de entrenador para que
/// las dos puertas (Caja de hoy y «Pendiente a recoger»)
/// corran EXACTAMENTE el mismo código.
library;

import 'package:flutter/material.dart';

import '../adelantos.dart' show sumaAdelantosPendientes;
import '../app_log.dart';
import '../auth.dart';
import '../bloque2_resto.dart';
import '../entrenador_identidad.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import '../localdb.dart';
import '../models/pendiente.dart' show procesarPendientes;
import '../sis_admin.dart';
import '../negocio.dart'
    show
        contribucionLibroC1,
        fmtFecha,
        fmtMonto,
        pagosPendientesDetalle,
        parseMontoEditable,
        pendienteEntregaUsd;
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';

/// PURO (1.37 H4): del roster `usuarios_apk`, los
/// entrenadores a los que se les puede registrar una
/// recogida: rol entrenador (la meta trae 'entrenador' por
/// defecto), con telegram_id válido, sin bloquear y NUNCA
/// el dueño (CAMPO-15: el efectivo del dueño no entra en
/// este circuito; la op además lo rechaza en app y en
/// servidor). Un entrenador sin ningún pago reportado SÍ
/// sale: es el caso central de la recogida anticipada.
List<({int telegramId, String nombre})> filtrarEntrenadoresRecogida(
  List<Map<String, dynamic>> usuarios, {
  required int? duenoTid,
}) {
  final out = <({int telegramId, String nombre})>[];
  final vistos = <int>{};
  for (final u in usuarios) {
    final tid = LocalDb.normalizarTelegramId(u['telegram_id']);
    if (tid == null || tid <= 0) continue;
    if (tid == duenoTid) continue;
    if (AuthService.esDelDueno(tid)) continue;
    final rol = '${u['rol'] ?? 'entrenador'}'.trim().toLowerCase();
    if (rol != 'entrenador') continue;
    final bloqueado = u['bloqueado'];
    if (bloqueado == true || bloqueado == 1 || bloqueado == 'true') {
      continue;
    }
    if (!vistos.add(tid)) continue;
    final nombre = '${u['nombre'] ?? ''}'.trim();
    out.add((
      telegramId: tid,
      nombre: nombre.isEmpty ? 'Entrenador' : nombre,
    ));
  }
  return out;
}

/// PURO (1.37 H4): la parte de lo recogido (libro C1) que
/// aún NO tiene pagos que la cubran — el «recogido sin
/// aplicar» que el diseño exige VISIBLE, nunca un pendiente
/// negativo silencioso. La contribución del libro descuenta
/// primero contra la lista visible del entrenador y contra
/// su saldo de cobros parciales; solo lo que sobra por
/// encima de ambos es exceso sin aplicar.
/// 1.39 (Argón M3B-01): los adelantos de gaveta REDUCEN lo
/// que la recogida tenía que cubrir (la base del neto es
/// listado + arrastre − adelantos, la misma del arqueo):
/// sin sumarlos aquí, una recogida que cubre el neto real
/// se leía como exceso menor y el «sin aplicar» visible no
/// casaba con el neto 0 de la tarjeta. Los adelantos son
/// solo CUP: la llamada USD usa el defecto 0.
double excesoRecogidoSinAplicar({
  required double contribucionLibro,
  required double listadoCup,
  required double arrastreCup,
  double adelantos = 0,
}) {
  final e = contribucionLibro - listadoCup - arrastreCup + adelantos;
  if (e <= 0) return 0;
  // DIN2-2-10 (1.49): TECHO en la contribución — el
  // «sin aplicar» es parte de lo RECOGIDO, nunca puede
  // afirmar más dinero en mano que el que el libro dice
  // que se recogió. Sin techo, adelantos mayores que
  // listado+arrastre (lista que bajó por anulaciones)
  // afirmaban en mano más de lo recogido (1.000 recogidos
  // con 2.000 de adelantos → «2.500 sin aplicar»).
  return e > contribucionLibro ? contribucionLibro : e;
}

/// «Recogido sin aplicar» VISIBLE por entrenador
/// (telegramId → monto): la MISMA fórmula de «Pendiente
/// a recoger» ([excesoRecogidoSinAplicar] sobre la
/// contribución del libro, la lista visible agrupada y
/// el arrastre vivo). Solo trae a quien tiene exceso
/// (> 0,01): es la foto que las demás superficies de
/// dinero del dueño necesitan — la pestaña Caja, «Caja
/// de hoy» y el selector de recogida — para que una
/// recogida anticipada NUNCA quede invisible tras el
/// piso 0 del pendiente (ARGON-138 P3-A1: con el
/// entrenador fuera de toda lista, en campo se invitaba
/// a registrar la misma recogida dos veces).
/// 1.38 (recogida USD): [moneda] elige la foto de ESA
/// moneda — contribución del libro, lista visible y
/// arrastre, todo de la misma moneda; nunca se mezclan.
Future<Map<int, double>> recogidoSinAplicarPorEntrenador(
    {String moneda = 'CUP'}) async {
  // ARGON-USD-APP 3.2: normalización a la entrada, como
  // en el libro: 'usd' o ' USD ' no pueden caer en la
  // foto CUP por la puerta de atrás.
  moneda = moneda.trim().toUpperCase() == 'USD' ? 'USD' : 'CUP';
  final conEntregas = await entrenadoresConEntregasC1();
  if (conEntregas.isEmpty) return const {};
  final lista = procesarPendientes(await pagosPendientesDetalle());
  final listadoPorTid = <int, double>{};
  for (final e in lista) {
    final t = int.tryParse(e.trainerTelegramId);
    if (t != null) listadoPorTid[t] = e.totalPorMoneda(moneda);
  }
  // 1.49 (A5c-01): el arrastre y los adelantos se leen UNA
  // vez para todos los entrenadores (antes cada entrenador
  // reescaneaba el espejo de liquidaciones y el de
  // adelantos + la cola, y las contribuciones se esperaban
  // en serie). Los predicados son los de
  // arrastreVivoCup/Usd y la suma pura de adelantosEnPendiente
  // (sumaAdelantosPendientes con la cola incluida), así que
  // cada cifra sale idéntica.
  final liquidaciones =
      await LocalDb.instance.allMirror('liquidaciones_caja');
  double arrastreDe(int t) {
    var total = 0.0;
    for (final l in liquidaciones) {
      if (LocalDb.normalizarTelegramId(l['entrenador_telegram_id']) !=
          t) {
        continue;
      }
      if ((l['estado'] as String?) != 'parcial') continue;
      if ((LocalDb.monedaDe(l) == 'USD') != (moneda == 'USD')) {
        continue;
      }
      total += (l['saldo_arrastre'] as num?)?.toDouble() ?? 0;
    }
    return total;
  }

  var espejoAdelantos = const <Map<String, dynamic>>[];
  var opsPendientes = const <Map<String, dynamic>>[];
  if (moneda != 'USD') {
    espejoAdelantos = await LocalDb.instance.allMirror('adelantos');
    opsPendientes = await LocalDb.instance.pendingOpsLectura();
  }
  double adelantosDe(int t) => sumaAdelantosPendientes(
        espejo: espejoAdelantos,
        opsPendientes: opsPendientes,
        telegramId: t,
        normalizarTid: LocalDb.normalizarTelegramId,
      );
  final contribuciones = await Future.wait([
    for (final t in conEntregas) contribucionLibroC1(t, moneda: moneda),
  ]);
  final out = <int, double>{};
  for (var i = 0; i < conEntregas.length; i++) {
    final t = conEntregas[i];
    final ex = excesoRecogidoSinAplicar(
      contribucionLibro: contribuciones[i],
      listadoCup: listadoPorTid[t] ?? 0,
      arrastreCup: arrastreDe(t),
      // 1.39 (Argón M3B-01): la base neta resta los
      // adelantos de gaveta (solo CUP, con la cola: la
      // misma foto que usa «Pendiente a recoger»).
      adelantos: moneda == 'USD' ? 0 : adelantosDe(t),
    );
    if (ex > 0.01) out[t] = ex;
  }
  return out;
}

/// Las opciones del selector de recogida: TODOS los
/// entrenadores del roster con su pendiente neto vigente
/// (el delta C1; 0 si aún no reportó ningún pago).
Future<List<({int telegramId, String nombre, double pendiente})>>
    cargarOpcionesRecogida() async {
  final base = filtrarEntrenadoresRecogida(
    await usuariosApk(),
    duenoTid: AuthService().telegramId,
  );
  final out = <({int telegramId, String nombre, double pendiente})>[];
  for (final t in base) {
    out.add((
      telegramId: t.telegramId,
      nombre: t.nombre,
      pendiente: await pendienteDeltaC1(t.telegramId),
    ));
  }
  return out;
}

/// 1.41 (N141-03-01): las opciones del panel «El dinero»
/// para los telegramId con «recogido sin aplicar» que
/// están FUERA del roster del selector (bloqueados o de
/// baja con exceso vivo en el libro C1). La foto de
/// [recogidoSinAplicarPorEntrenador] existe para que una
/// anticipada NUNCA quede invisible (ARGON-138 P3-A1);
/// si el panel cruzara solo el roster, ese dinero
/// desaparecería de sus filas y de su total aunque Caja
/// lo siga enseñando. El nombre se resuelve desde
/// usuarios_apk sin filtro de rol ni de bloqueo (es
/// solo el rótulo de la fila) y, en su defecto, vale el
/// genérico de la casa; el «en mano» CUP es el mismo
/// pendiente neto C1 del selector.
Future<List<({int telegramId, String nombre, double pendiente})>>
    cargarOpcionesHuerfanasRecogida(List<int> tids) async {
  if (tids.isEmpty) return const [];
  final nombrePorTid = <int, String>{};
  for (final u in await usuariosApk()) {
    final tid = LocalDb.normalizarTelegramId(u['telegram_id']);
    if (tid != null && tids.contains(tid)) {
      final n = '${u['nombre'] ?? ''}'.trim();
      if (n.isNotEmpty) nombrePorTid[tid] = n;
    }
  }
  final out = <({int telegramId, String nombre, double pendiente})>[];
  for (final tid in tids) {
    out.add((
      telegramId: tid,
      nombre: nombrePorTid[tid] ?? 'Entrenador',
      pendiente: await pendienteDeltaC1(tid),
    ));
  }
  return out;
}

/// PURO (ARGON-USD-APP 5.1): el texto de prellenado del
/// monto del diálogo — el pendiente EXACTO, con sus
/// centavos. Compone desde los centavos enteros (el
/// patrón de fmtMonto, sin artefactos binarios): entero
/// → sin decimales; con centavos → dos decimales. El
/// toStringAsFixed(0) de antes redondeaba 12.50 a '13'
/// y fabricaba una anticipada falsa de 0.50 si el dueño
/// confirmaba sin editar.
String textoPrellenadoRecogida(double monto) {
  final centavos = (monto * 100).round();
  final entero = centavos ~/ 100;
  final dec = centavos % 100;
  if (dec == 0) return '$entero';
  return '$entero.${dec.toString().padLeft(2, '0')}';
}

/// PURO (DIN-A-01, 1.48): la moneda con la que ABRE el
/// diálogo de recogida — la que tiene saldo. Un entrenador
/// solo-USD (CUP en 0 y USD positivo) abre en USD, como ya
/// hace la hoja de liquidar al cargar; antes el diálogo
/// nacía siempre en CUP y registrar la recogida USD exigía
/// que el dueño cambiara el selector a mano, con el campo
/// y el pendiente etiquetados en la moneda equivocada.
String monedaInicialRecogida({
  required double pendienteCup,
  required double pendienteUsd,
}) =>
    (pendienteCup <= 0 && pendienteUsd > 0) ? 'USD' : 'CUP';

/// Diálogo «Registrar recogida» (1.30: StatefulWidget
/// propio que posee y dispone su controlador). Devuelve el
/// monto escrito o null si se cancela. Hasta la 1.36 vivía
/// privado en admin.dart; la 1.37 lo comparte sin cambiar
/// ni su texto ni su comportamiento.
class DialogoRegistrarRecogida extends StatefulWidget {
  final String nombre;
  final double pendiente;

  /// Lo que este entrenador YA tiene recogido y aún sin
  /// aplicar (su exceso del libro C1): el diálogo lo
  /// nombra para que registrar otra recogida sea una
  /// decisión informada, no un duplicado a ciegas
  /// (ARGON-138 P3-A1). 0 = nada recogido sin aplicar.
  final double sinAplicar;

  /// 1.38 (recogida USD): el pendiente USD del entrenador
  /// y su «recogido sin aplicar» USD — las cifras que el
  /// diálogo enseña al elegir la moneda USD. La recogida
  /// anticipada en USD nace de pendiente USD cero, así
  /// que el selector de moneda se ofrece SIEMPRE, no
  /// solo cuando ya hay pendiente USD.
  final double pendienteUsd;
  final double sinAplicarUsd;

  /// 1.38: aviso de la moneda elegida ('CUP' | 'USD')
  /// cada vez que el dueño la cambia en el selector. El
  /// diálogo sigue devolviendo el monto tecleado como
  /// texto (su contrato de siempre); la moneda viaja por
  /// este canal para quien registra (mostrarRegistrar
  /// Recogida). Sin llamador que lo pase, la moneda es
  /// CUP y nada cambia.
  final ValueChanged<String>? onMonedaCambia;

  /// DIN-A-01 (1.48): la moneda con la que el diálogo
  /// ABRE (ver [monedaInicialRecogida]). Sin llamador que
  /// la pase, CUP como siempre.
  final String monedaInicial;
  const DialogoRegistrarRecogida(
      {super.key,
      required this.nombre,
      required this.pendiente,
      this.sinAplicar = 0,
      this.pendienteUsd = 0,
      this.sinAplicarUsd = 0,
      this.onMonedaCambia,
      this.monedaInicial = 'CUP'});

  @override
  State<DialogoRegistrarRecogida> createState() =>
      _DialogoRegistrarRecogidaState();
}

class _DialogoRegistrarRecogidaState
    extends State<DialogoRegistrarRecogida> {
  late final TextEditingController _montoCtrl;

  /// 1.38: la moneda de ESTA recogida. Cada moneda enseña
  /// y prellena SUS cifras; nunca se mezclan.
  String _moneda = 'CUP';

  /// DIN2-2-13 (1.49): lo tecleado por moneda — cambiar
  /// de moneda y volver NO descarta el fajo ya contado
  /// (la hoja de liquidar lo corrigió en F2C-04; este
  /// diálogo no lo heredó).
  final Map<String, String> _tecleadoPorMoneda = {};

  double get _pendienteSel =>
      _moneda == 'USD' ? widget.pendienteUsd : widget.pendiente;
  double get _sinAplicarSel =>
      _moneda == 'USD' ? widget.sinAplicarUsd : widget.sinAplicar;

  @override
  void initState() {
    super.initState();
    // DIN-A-01 (1.48): el diálogo abre en la moneda con
    // saldo y prellena EL pendiente de esa moneda.
    _moneda = widget.monedaInicial == 'USD' ? 'USD' : 'CUP';
    _montoCtrl = TextEditingController(
        text: _pendienteSel > 0
            ? textoPrellenadoRecogida(_pendienteSel)
            : '');
    // 1.41 (pieza 9c): el deslizador de confirmación se
    // habilita solo con un monto válido tecleado: el
    // diálogo repinta con cada edición del campo.
    _montoCtrl.addListener(_alEditarMonto);
  }

  void _alEditarMonto() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _montoCtrl.removeListener(_alEditarMonto);
    _montoCtrl.dispose();
    super.dispose();
  }

  /// El monto tecleado, parseado con el parser de la
  /// casa (DIN2-2-09): «7.500» — así escribe la propia
  /// app los miles en fmtMonto — vale 7500, no 7,50.
  /// Null si no es un número utilizable.
  double? get _montoTecleado => parseMontoEditable(_montoCtrl.text);

  void _cambiarMoneda(String moneda) {
    if (moneda == _moneda) return;
    setState(() {
      // DIN2-2-13: lo tecleado en la moneda saliente se
      // guarda y lo de la entrante se restaura; solo si
      // nunca se tecleó en ella manda su prellenado (el
      // pendiente de la otra no contamina el campo).
      _tecleadoPorMoneda[_moneda] = _montoCtrl.text;
      _moneda = moneda;
      _montoCtrl.text = _tecleadoPorMoneda[moneda] ??
          (_pendienteSel > 0
              ? textoPrellenadoRecogida(_pendienteSel)
              : '');
    });
    widget.onMonedaCambia?.call(moneda);
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Registrar recogida',
      iconoTitulo: Icons.handshake_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Entrenador: ${widget.nombre}',
              style: AppTexto.cuerpo),
          const SizedBox(height: 8),
          // 1.38: selector de moneda de la casa (el mismo
          // SegmentedButton de la hoja de arqueo). Siempre
          // visible: la anticipada USD nace sin pendiente.
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'CUP', label: Text('CUP')),
              ButtonSegment(value: 'USD', label: Text('USD')),
            ],
            selected: {_moneda},
            onSelectionChanged: (s) => _cambiarMoneda(s.first),
          ),
          const SizedBox(height: 8),
          Text(
              'Pendiente visible: ${fmtMonto(_pendienteSel)} $_moneda',
              style: AppTexto.cuerpo),
          if (_sinAplicarSel > 0.01)
            Text(
                'Ya recogido sin aplicar: '
                '${fmtMonto(_sinAplicarSel)} $_moneda — se '
                'descuenta cuando sincronice sus pagos.',
                style: AppTexto.cuerpo),
          const SizedBox(height: 12),
          CampoTexto(
            controller: _montoCtrl,
            etiqueta: 'Monto recogido ($_moneda)',
            teclado:
                const TextInputType.numberWithOptions(decimal: true),
          ),
          // P-GES-85: la consecuencia del monto tecleado,
          // calculada en vivo (cubre / anticipada / queda).
          if ((_montoTecleado ?? 0) > 0 &&
              (_montoTecleado?.isFinite ?? false)) ...[
            const SizedBox(height: 8),
            Text(
              consecuenciaRecogida(
                  pendiente: _pendienteSel,
                  recogido: _montoTecleado!),
              style: AppTexto.cuerpo,
            ),
          ],
          // 20×20 T2 · S06-96: el párrafo fijo de la
          // anticipada solo sale ANTES de teclear: con
          // monto, la consecuencia en vivo de arriba dice
          // lo mismo para ESTE monto y el párrafo dejaba
          // de aportar — dos textos permanentes contando
          // lo mismo.
          if (!((_montoTecleado ?? 0) > 0 &&
              (_montoTecleado?.isFinite ?? false))) ...[
            const SizedBox(height: 8),
            const Text(
              // ARGON-138 P3-M2: el texto viejo decía que el
              // pendiente «quedará en negativo», contra el
              // diseño aprobado (piso 0 + «Recogido sin
              // aplicar», nunca negativo) y contra la hoja de
              // arqueo y «Pendiente a recoger». La frase es la
              // de la hoja: el exceso es anticipada y se
              // descuenta solo al sincronizar.
              'Si el monto supera el pendiente visible, el exceso '
              'queda como recogida anticipada («Recogido sin '
              'aplicar») y se descuenta solo cuando el entrenador '
              'sincronice sus pagos. El pendiente nunca queda en '
              'negativo.',
              style: AppTexto.metadato,
            ),
          ],
          const SizedBox(height: 16),
          // 1.41 (pieza 9c): registrar una recogida es un
          // acto de dinero raro y con consecuencias — se
          // confirma DESLIZANDO, como liquidar el arqueo,
          // no con un botón que un toque accidental pulsa.
          // El deslizador vive en el contenido (ancho
          // completo), no en la fila de acciones. Devuelve
          // el mismo texto que devolvía el botón: el
          // contrato del diálogo no cambia.
          DeslizarConfirmar(
            texto: 'Desliza para registrar',
            textoConfirmando: 'Registrando…',
            soloConsentimiento: true,
            habilitado: (_montoTecleado ?? 0) > 0 &&
                (_montoTecleado?.isFinite ?? false),
            onConfirmar: () =>
                Navigator.pop(context, _montoCtrl.text),
          ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
      ],
    );
  }
}

/// El registro en sí (diálogo → validación → op C1 con
/// marca anticipada), con los mensajes de la casa. Devuelve
/// true si la recogida quedó registrada (la pantalla que
/// llama recarga su lista). La guarda de dueño y el candado
/// anti-doble-toque viven en cada pantalla, como hasta la
/// 1.36 en Admin; la op además se protege sola (solo dueño,
/// CAMPO-15, serialización de liquidaciones).
Future<bool> mostrarRegistrarRecogida(
  BuildContext context, {
  required int trainerId,
  required String nombre,
  required double pendiente,
  double sinAplicar = 0,
  // 1.38 (recogida USD): las cifras USD del entrenador,
  // para el selector de moneda del diálogo. La moneda
  // elegida viaja al registro: cada recogida nace en
  // UNA moneda y valida contra SU pendiente.
  double pendienteUsd = 0,
  double sinAplicarUsd = 0,
}) async {
  // DIN-A-01 (1.48): la moneda inicial es la que tiene
  // saldo (la misma con la que abre el diálogo): si el
  // dueño no toca el selector, la recogida se registra
  // en ESA moneda, no en un CUP por defecto.
  var monedaElegida = monedaInicialRecogida(
      pendienteCup: pendiente, pendienteUsd: pendienteUsd);
  final montoTexto = await showDialog<String>(
    context: context,
    builder: (ctx) => DialogoRegistrarRecogida(
      nombre: nombre,
      pendiente: pendiente,
      sinAplicar: sinAplicar,
      pendienteUsd: pendienteUsd,
      sinAplicarUsd: sinAplicarUsd,
      monedaInicial: monedaElegida,
      onMonedaCambia: (m) => monedaElegida = m,
    ),
  );
  if (montoTexto == null || !context.mounted) return false;
  // DIN2-2-09 (1.49): el registro parsea con el parser de
  // la casa, como el diálogo que produjo el texto.
  final monto = parseMontoEditable(montoTexto);
  if (monto == null || !monto.isFinite || monto <= 0) {
    mostrarSnack(context, 'Monto inválido',
        significado: SignificadoChip.alerta);
    return false;
  }
  // 1.50 (A5c-21): sin autor identificado no se registra
  // con el centinela 0: se detiene en la puerta.
  final autorRegistro = AuthService().telegramId;
  if (autorRegistro == null) {
    AppLog.error('ui', 'recogida_sin_autor');
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo identificar tu cuenta de dueño: '
          'vuelve a entrar e inténtalo de nuevo.',
          significado: SignificadoChip.error);
    }
    return false;
  }
  try {
    await registrarEntregaEfectivo(
      entrenadorTelegramId: trainerId,
      montoEntregado: monto,
      autorDuenoId: autorRegistro,
      permitirAnticipada: true,
      moneda: monedaElegida,
    );
  } catch (e) {
    // La excepción va a la bitácora; a la pantalla solo
    // llega el mensaje amable de la casa — nunca el crudo
    // en un flujo de efectivo (regla SL-9/G09-4).
    AppLog.error('ui', 'recogida_fallo', d: '$e');
    if (!context.mounted) return false;
    mostrarSnack(context,
        'No se pudo registrar: ${mensajeErrorAmable(e)}',
        significado: SignificadoChip.error);
    return false;
  }
  // 1.50 (A5c-20): el registro YA tuvo éxito — el contrato
  // dice que true = «quedó registrada»: si el contexto se
  // desmontó, solo se guarda el snack, no el resultado
  // (devolver false invitaba a repetir y duplicar la
  // recogida).
  if (!context.mounted) return true;
  // P-GES-85: el recibo de éxito nombra quién, cuánto y en
  // qué moneda — no un «registrada» genérico.
  mostrarSnack(context,
      'Recogida de $nombre registrada: ${fmtMonto(monto)} '
      '$monedaElegida (se sincronizará)',
      significado: SignificadoChip.exito);
  return true;
}

/// PURO: el subtítulo de una fila del selector. Quien ya
/// entregó dinero en mano lo dice («Recogido sin
/// aplicar»), aunque su pendiente sea cero: el «Sin
/// pendiente» a secas escondía la recogida ya registrada
/// e invitaba a duplicarla (ARGON-138 P3-A1).
String subtituloOpcionRecogida(double pendiente, double sinAplicar) {
  final sin = sinAplicar > 0.01
      ? 'Recogido sin aplicar: ${fmtMonto(sinAplicar)} CUP'
      : null;
  if (pendiente > 0.01) {
    return sin == null
        ? 'Pendiente: ${fmtMonto(pendiente)} CUP'
        : 'Pendiente: ${fmtMonto(pendiente)} CUP · $sin';
  }
  return sin ?? 'Sin pendiente';
}

/// PURO (1.38): la línea USD del subtítulo de una fila
/// del selector — el espejo de [subtituloOpcionRecogida]
/// en USD. Null cuando no hay nada USD que decir (ni
/// pendiente ni exceso): la fila no gana ruido por una
/// moneda en la que el entrenador no tiene nada.
String? lineaUsdOpcionRecogida(
    double pendienteUsd, double sinAplicarUsd) {
  final sin = sinAplicarUsd > 0.01
      ? 'Recogido sin aplicar: ${fmtMonto(sinAplicarUsd)} USD'
      : null;
  if (pendienteUsd > 0.01) {
    return sin == null
        ? 'Pendiente USD: ${fmtMonto(pendienteUsd)} USD'
        : 'Pendiente USD: ${fmtMonto(pendienteUsd)} USD · $sin';
  }
  return sin;
}

/// PURO (ARGON-USD-APP 2.5): la composición del
/// subtítulo de una fila del selector. Si la línea CUP
/// es el «Sin pendiente» a secas y hay línea USD, la
/// CUP se omite: decir «Sin pendiente» justo encima de
/// «Pendiente USD» se contradice en la misma fila; la
/// línea USD ya dice lo que el entrenador tiene.
String subtituloSelectorRecogida(String cup, String? usd) {
  if (usd == null) return cup;
  if (cup == 'Sin pendiente') return usd;
  return '$cup\n$usd';
}

/// Selector de entrenador para registrar una recogida sin
/// tarjeta previa: lista el roster COMPLETO (también quien
/// aún no subió ningún pago, con «Sin pendiente»).
/// F3B-18 (1.48): el conteo de cabecera del roster de
/// recogida — «recogidos/total» dicho en palabras de la
/// casa: cuántos tienen pendiente (van desplegados
/// primero) y cuántos ya entregaron (recogido sin
/// aplicar, van en una línea). PURO.
String resumenRosterRecogida({
  required int total,
  required int conPendiente,
  required int conRecogidoSinAplicar,
}) {
  final partes = <String>[
    '$conPendiente con pendiente',
    if (conRecogidoSinAplicar > 0)
      '$conRecogidoSinAplicar ya recogido'
          '${conRecogidoSinAplicar == 1 ? '' : 's'} sin aplicar',
  ];
  return '${partes.join(' · ')} · $total en total';
}

class DialogoSelectorRecogida extends StatelessWidget {
  final List<({int telegramId, String nombre, double pendiente})>
      opciones;

  /// «Recogido sin aplicar» por entrenador (telegramId →
  /// monto): la fila de quien ya entregó dinero en mano
  /// lo DICE, en vez de esconderlo tras un «Sin
  /// pendiente» (ARGON-138 P3-A1). Vacío = nadie tiene
  /// exceso (o el llamador no lo cargó).
  final Map<int, double> sinAplicarPorTid;

  /// 1.38 (recogida USD): pendiente USD y «recogido sin
  /// aplicar» USD por entrenador, para la segunda línea
  /// del subtítulo. Vacíos = la fila solo dice lo CUP,
  /// como siempre.
  final Map<int, double> pendienteUsdPorTid;
  final Map<int, double> sinAplicarUsdPorTid;
  const DialogoSelectorRecogida(
      {super.key,
      required this.opciones,
      this.sinAplicarPorTid = const {},
      this.pendienteUsdPorTid = const {},
      this.sinAplicarUsdPorTid = const {}});

  // F2C-07 (1.48): orden del selector por estado — con
  // pendiente primero, luego con recogido sin aplicar o
  // pendiente USD, y al final sin pendiente.
  List<({int telegramId, String nombre, double pendiente})>
      get _ordenadas {
    final lista = [...opciones]..sort((a, b) {
        // 20×20 T2 · S06-100: el rango usa el criterio
        // ÚNICO de «tiene algo» en CUALQUIER moneda —
        // pendiente (CUP o USD) primero, luego recogido
        // sin aplicar (CUP o USD): el sinAplicar USD no
        // contaba y un entrenador solo-USD caía al fondo.
        int rango(
                ({int telegramId, String nombre, double pendiente})
                    o) =>
            (o.pendiente > 0.01 ||
                    (pendienteUsdPorTid[o.telegramId] ?? 0) > 0.01)
                ? 0
                : ((sinAplicarPorTid[o.telegramId] ?? 0) > 0.01 ||
                        (sinAplicarUsdPorTid[o.telegramId] ?? 0) >
                            0.01)
                    ? 1
                    : 2;
        final r = rango(a).compareTo(rango(b));
        return r != 0 ? r : a.nombre.compareTo(b.nombre);
      });
    return lista;
  }

  String _subtitulo(
      ({int telegramId, String nombre, double pendiente}) o) {
    final cup = subtituloOpcionRecogida(
        o.pendiente, sinAplicarPorTid[o.telegramId] ?? 0);
    final usd = lineaUsdOpcionRecogida(
        pendienteUsdPorTid[o.telegramId] ?? 0,
        sinAplicarUsdPorTid[o.telegramId] ?? 0);
    return subtituloSelectorRecogida(cup, usd);
  }

  @override
  Widget build(BuildContext context) {
    // F3B-18 (1.48): conteo de cabecera del roster —
    // pendientes desplegados primero (fila completa) y
    // ya recogidos en una línea compacta.
    // S06-100: el conteo usa el mismo criterio único —
    // «con pendiente» incluye el pendiente USD (un
    // solo-USD no entraba en NINGUNA de las dos cubetas)
    // y «con recogido» exige sin pendiente en ambas.
    final conPendiente = opciones
        .where((o) =>
            o.pendiente > 0.01 ||
            (pendienteUsdPorTid[o.telegramId] ?? 0) > 0.01)
        .length;
    final conRecogido = opciones
        .where((o) =>
            o.pendiente <= 0.01 &&
            (pendienteUsdPorTid[o.telegramId] ?? 0) <= 0.01 &&
            ((sinAplicarPorTid[o.telegramId] ?? 0) > 0.01 ||
                (sinAplicarUsdPorTid[o.telegramId] ?? 0) > 0.01))
        .length;
    return DialogoApp(
      titulo: 'Registrar recogida',
      iconoTitulo: Icons.handshake_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Elige el entrenador que te entregó el dinero. '
            'Se puede registrar aunque aún no haya subido '
            'ningún pago: se descuenta solo cuando sincronice.',
            style: AppTexto.metadato,
          ),
          const SizedBox(height: 4),
          Text(
            resumenRosterRecogida(
                total: opciones.length,
                conPendiente: conPendiente,
                conRecogidoSinAplicar: conRecogido),
            style: AppTexto.secundario
                .copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          // F2C-07 (1.48): lista desplazable con altura
          // máxima (antes un Column sin scroll con todo
          // el roster).
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 336),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
          for (final o in _ordenadas)
            ListTile(
              // F3B-18 (1.48): quien ya recogió (o no debe
              // nada) va en UNA línea compacta; el de
              // pendiente conserva la fila completa.
              // S06-100: el pendiente USD también da fila
              // completa (dense solo miraba el CUP).
              dense: o.pendiente <= 0.01 &&
                  (pendienteUsdPorTid[o.telegramId] ?? 0) <= 0.01,
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor:
                    AppColores.naranja.withValues(alpha: 0.15),
                child: Text(
                  o.nombre.isNotEmpty
                      ? o.nombre[0].toUpperCase()
                      : '?',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColores.naranja),
                ),
              ),
              title: Text(o.nombre),
              subtitle: Text(_subtitulo(o)),
              onTap: () => Navigator.pop(context, o),
            ),
                ],
              ),
            ),
          ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
      ],
    );
  }
}


/// 1.49 (A5c-05): el par de mapas (CUP + USD) de «recogido sin
/// aplicar» y la extracción de UN entrenador se copiaba en las
/// dos hojas de liquidar y en el detalle de arqueo. Una sola
/// lectura compartida: mismos mapas, misma extracción
/// ([telegramId] con caída a 0), mismo resultado.
Future<({double cup, double usd})> recogidoSinAplicarDe(
    int telegramId) async {
  final cupMap = await recogidoSinAplicarPorEntrenador();
  final usdMap = await recogidoSinAplicarPorEntrenador(moneda: 'USD');
  return (cup: cupMap[telegramId] ?? 0, usd: usdMap[telegramId] ?? 0);
}

/// Carga el roster y abre el selector; devuelve la opción
/// elegida o null (cancelado, o roster vacío — con su
/// aviso: sin una primera sync no hay lista de
/// entrenadores en el teléfono).
// 1.50 (A5c-22): candado anti-reentrada de la puerta de
// la recogida (selector/roster): un doble toque no abre
// dos selectores ni registra dos veces.
bool _recogidaPuertaEnCurso = false;

Future<({int telegramId, String nombre, double pendiente})?>
    mostrarSelectorRecogida(BuildContext context) async {
  // ARGON-138 P3-B1: guarda de rol en el propio helper
  // compartido (defensa en profundidad): la escritura ya
  // se protegía sola y cada pantalla guardaba la puerta,
  // pero el helper cargaba roster y pendientes sin mirar
  // el rol — una puerta futura sin guarda habría ofrecido
  // el flujo entero a un no-dueño.
  if (!AuthService().isOwner) return null;
  // 1.50 (A5c-22): toda la cadena de cargas va cercada —
  // un fallo de LocalDb ya no deja ni diálogo ni snack ni
  // log: se registra y se avisa.
  try {
  final opciones = await cargarOpcionesRecogida();
  if (!context.mounted) return null;
  if (opciones.isEmpty) {
    mostrarSnack(context,
        'Este teléfono aún no conoce a ningún entrenador: '
        'sincroniza una vez para descargar la lista.',
        significado: SignificadoChip.alerta);
    return null;
  }
  // 1.49 (A5c-02): snapshot en PARALELO — antes el selector
  // esperaba en serie el «sin aplicar» CUP, el USD y el
  // pendiente USD de CADA entrenador antes de abrir. Las
  // lecturas son independientes; los resultados y el orden
  // del mapa son los mismos.
  final sinAplicarF = recogidoSinAplicarPorEntrenador();
  // 1.38 (recogida USD): la fila del selector también
  // dice su USD (pendiente y exceso), en su línea.
  final sinAplicarUsdF =
      recogidoSinAplicarPorEntrenador(moneda: 'USD');
  final pendientesUsdF = Future.wait([
    for (final o in opciones) pendienteEntregaUsd(o.telegramId),
  ]);
  final sinAplicar = await sinAplicarF;
  if (!context.mounted) return null;
  final sinAplicarUsd = await sinAplicarUsdF;
  final pendientesUsd = await pendientesUsdF;
  final pendienteUsdPorTid = <int, double>{};
  for (var i = 0; i < opciones.length; i++) {
    final u = pendientesUsd[i];
    if (u > 0.01) pendienteUsdPorTid[opciones[i].telegramId] = u;
  }
  if (!context.mounted) return null;
  return await showDialog<
      ({int telegramId, String nombre, double pendiente})>(
    context: context,
    builder: (ctx) => DialogoSelectorRecogida(
        opciones: opciones,
        sinAplicarPorTid: sinAplicar,
        pendienteUsdPorTid: pendienteUsdPorTid,
        sinAplicarUsdPorTid: sinAplicarUsd),
  );
  } catch (e) {
    AppLog.error('ui', 'selector_recogida_fallo', d: '$e');
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo cargar la lista de entrenadores: '
          '${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
    return null;
  }
}

/// Flujo completo «Registrar recogida» desde el roster:
/// selector de entrenador (también quien no debe nada)
/// → diálogo de monto → op C1 con marca anticipada.
/// Devuelve true si la recogida quedó registrada (la
/// pantalla que llama recarga su lista). El candado
/// anti-doble-toque vive en cada pantalla, como en el
/// resto de puertas; la guarda de dueño vive en cada
/// pantalla Y en el propio flujo (ARGON-138 P3-B1). Lo
/// comparten «Pendiente a recoger», la pestaña Caja de
/// Mi Caja y
/// «Caja de hoy»: el caso pendiente = 0 no puede depender
/// de que una sola pantalla lo ofrezca (campo 2026-11-20:
/// en Caja y en Caja de hoy el entrenador sin pendiente
/// no aparecía en ninguna lista y la recogida adelantada
/// no tenía puerta).
Future<bool> registrarRecogidaDesdeRoster(
    BuildContext context) async {
  // ARGON-138 P3-B1: la guarda de rol vive también aquí,
  // en la entrada del flujo completo (ver
  // mostrarSelectorRecogida).
  if (!AuthService().isOwner) return false;
  // 1.50 (A5c-22): anti-reentrada + cerco de errores de
  // las lecturas frescas del flujo (antes los llamadores
  // con try/finally sin catch dejaban el fallo sin dueño).
  if (_recogidaPuertaEnCurso) return false;
  _recogidaPuertaEnCurso = true;
  try {
  final opcion = await mostrarSelectorRecogida(context);
  if (opcion == null || !context.mounted) return false;
  // DIN-A-01 (1.48, origen DIN-1-03): el pendiente CUP se
  // REFRESCA tras elegir entrenador — opcion.pendiente es
  // la foto de cargarOpcionesRecogida(), anterior a abrir
  // el selector, mientras sinAplicar/pendienteUsd de abajo
  // ya se leían en fresco. El motor recalcula al registrar,
  // así que lo obsoleto era solo la cifra mostrada y el
  // prellenado del diálogo.
  final pendienteFresco = await pendienteDeltaC1(opcion.telegramId);
  if (!context.mounted) return false;
  // ARGON-138 P3-A1: el diálogo de monto nombra lo que
  // este entrenador ya tiene recogido sin aplicar.
  final sinAplicar =
      (await recogidoSinAplicarPorEntrenador())[opcion.telegramId] ??
          0;
  if (!context.mounted) return false;
  // 1.38 (recogida USD): el diálogo abre con las dos
  // monedas del entrenador; el selector de moneda decide
  // cuál se registra.
  final sinAplicarUsd = (await recogidoSinAplicarPorEntrenador(
          moneda: 'USD'))[opcion.telegramId] ??
      0;
  final pendienteUsd = await pendienteEntregaUsd(opcion.telegramId);
  if (!context.mounted) return false;
  return await mostrarRegistrarRecogida(
    context,
    trainerId: opcion.telegramId,
    nombre: opcion.nombre,
    pendiente: pendienteFresco,
    sinAplicar: sinAplicar,
    pendienteUsd: pendienteUsd,
    sinAplicarUsd: sinAplicarUsd,
  );
  } catch (e) {
    AppLog.error('ui', 'recogida_roster_fallo', d: '$e');
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo preparar la recogida: '
          '${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
    return false;
  } finally {
    _recogidaPuertaEnCurso = false;
  }
}

/// Diálogo «Anular recogida» (1.37 H4-B1): confirma con
/// el monto y el entrenador, y avisa de antemano de qué
/// pasa si la recogida ya entró en un cierre (el servidor
/// la rechaza con ese motivo, sin error crudo).
class DialogoAnularRecogida extends StatelessWidget {
  final String nombre;
  final double monto;
  final String fecha;

  /// 1.38 (recogida USD): la moneda de la recogida que se
  /// anula — la confirmación la nombra con SU moneda, nunca
  /// con un CUP fijo que mentiría sobre una fila USD.
  final String moneda;

  /// DIN2-2-21 (1.49): el resto de la recogida que aún NO
  /// se aplicó a pagos (resto_sin_ids del libro). Con
  /// resto > 0 la recogida está aplicada EN PARTE y el
  /// diálogo lo desglosa en vez de afirmar sin matices
  /// que todo vuelve «como si no se hubiera hecho».
  /// Null = la fila no trae el dato (no se inventa).
  final double? restoSinAplicar;
  const DialogoAnularRecogida({
    super.key,
    this.restoSinAplicar,
    required this.nombre,
    required this.monto,
    required this.fecha,
    this.moneda = 'CUP',
  });

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Anular recogida',
      iconoTitulo: Icons.undo_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Entrenador: $nombre', style: AppTexto.cuerpo),
          Text(
            // F2C-07 (1.48): la fecha de la recogida va
            // etiquetada y con el formato de la casa.
            'Recogida: ${fmtMonto(monto)} $moneda'
            '${fecha.isNotEmpty ? ' · Fecha: ${fmtFecha(fecha)}' : ''}',
            style: AppTexto.cuerpo,
          ),
          // DIN2-2-21: desglose original/aplicado/resto
          // cuando la recogida ya se aplicó en parte.
          if (restoSinAplicar != null &&
              restoSinAplicar! > 0.01 &&
              restoSinAplicar! < monto - 0.01) ...[
            const SizedBox(height: 8),
            Text(
              'De esa recogida, ${fmtMonto(monto - restoSinAplicar!)} '
              '$moneda ya se aplicaron a pagos y '
              '${fmtMonto(restoSinAplicar!)} $moneda siguen '
              'sin aplicar.',
              style: AppTexto.cuerpo,
            ),
          ],
          const SizedBox(height: 8),
          Text(
            restoSinAplicar != null && restoSinAplicar! > 0.01
                ? 'Si la anulas, el resto sin aplicar vuelve '
                    'al pendiente del entrenador; la parte ya '
                    'aplicada solo se revierte si el servidor '
                    'acepta la anulación. Si la recogida ya '
                    'entró en un cierre de caja, el servidor '
                    'no la anula y te lo avisa.'
                : 'Si la anulas, ese monto vuelve al pendiente '
                    'del entrenador, como si la recogida no se '
                    'hubiera hecho. Si la recogida ya entró en un '
                    'cierre de caja, el servidor no la anula y te '
                    'lo avisa.',
            style: AppTexto.metadato,
          ),
          const SizedBox(height: 16),
          // 1.41 (pieza 9c): anular una recogida también
          // se confirma deslizando — es el reverso de un
          // acto de dinero, no un toque. Devuelve el
          // mismo true que devolvía el botón.
          DeslizarConfirmar(
            texto: 'Desliza para anular',
            textoConfirmando: 'Anulando…',
            habilitado: true,
            soloConsentimiento: true,
            onConfirmar: () => Navigator.pop(context, true),
          ),
        ],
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

/// Flujo completo «Anular recogida» (1.37 H4-B1):
/// confirmación → op en cola (la fila local deja de
/// descontar en el acto) → aviso en lenguaje sencillo.
/// Devuelve true si la anulación quedó registrada.
Future<bool> mostrarAnularRecogida(
  BuildContext context, {
  required Map<String, dynamic> entrega,
  required String nombre,
}) async {
  // 1.50 (A5c-21): los centinelas se detienen en la
  // PUERTA, no viajan a la operación — monto ausente/0,
  // op_uuid vacío o literal «null», entrenador o autor
  // sin identificar abortan con aviso antes del diálogo
  // (antes el diálogo abría con 0 y la op nacía con
  // telegramId/autor 0).
  final monto = (entrega['monto_entregado'] as num?)?.toDouble();
  final opUuid = '${entrega['op_uuid'] ?? ''}'.trim();
  final tidAnular = LocalDb.normalizarTelegramId(
      entrega['entrenador_telegram_id']);
  final autorAnular = AuthService().telegramId;
  if (monto == null ||
      !monto.isFinite ||
      monto <= 0 ||
      opUuid.isEmpty ||
      opUuid == 'null' ||
      tidAnular == null ||
      autorAnular == null) {
    AppLog.error('ui', 'anular_recogida_datos_invalidos',
        d: 'monto=$monto uuid=$opUuid tid=$tidAnular '
            'autor=$autorAnular');
    if (context.mounted) {
      mostrarSnack(context,
          'Esta recogida no trae los datos completos para '
          'anularla: sincroniza y vuelve a intentarlo.',
          significado: SignificadoChip.error);
    }
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => DialogoAnularRecogida(
      nombre: nombre,
      monto: monto,
      fecha: '${entrega['fecha_habana'] ?? ''}',
      // 1.38: la confirmación nombra la moneda de la fila.
      moneda: LocalDb.monedaDe(entrega),
      // DIN2-2-21: el resto sin aplicar de la fila, si la
      // fila lo trae (las entregas C1 lo guardan).
      restoSinAplicar:
          (entrega['resto_sin_ids'] as num?)?.toDouble(),
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await anularEntregaEfectivo(
      entregaOpUuid: opUuid,
      entrenadorTelegramId: tidAnular,
      montoEntregado: monto,
      autorDuenoId: autorAnular,
    );
  } catch (e) {
    AppLog.error('ui', 'anulacion_recogida_fallo', d: '$e');
    if (!context.mounted) return false;
    mostrarSnack(context, 'No se pudo anular: ${mensajeErrorAmable(e)}',
        significado: SignificadoChip.error);
    return false;
  }
  // 1.50 (A5c-20): la anulación YA quedó registrada —
  // true aunque el contexto se haya desmontado; solo el
  // snack se condiciona al mounted.
  if (!context.mounted) return true;
  mostrarSnack(context, 'Recogida anulada (se sincronizará)',
      significado: SignificadoChip.exito);
  return true;
}
