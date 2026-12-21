/// (M2-BC B6) «Liquidar con arrastre» sin salir de Pendiente:
/// la misma liquidación del Arqueo (esperado canónico de
/// [pendienteArqueo], ids frescos de [idsPendienteArqueo] y
/// [crearLiquidacion] con todas sus guardas, incluida la de
/// M2-A A1) en una hoja sobre la tarjeta del entrenador. El
/// Arqueo sigue existiendo para el detalle, el historial y
/// los expedientes; esto solo le mueve la puerta al gesto.
///
/// (M2-BC B2) La hoja devuelve también el aviso compartido
/// [mostrarAvisoLiquidacionConDeshacer]: tras liquidar, la
/// barra de éxito lleva «Deshacer» mientras la op siga en el
/// teléfono (la ventana visual de la casa, 8 s; la de negocio
/// es «mientras la op no haya sincronizado»).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../caja_reglas.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'hoja_accion.dart';
import 'hoja_dinero.dart';
import 'recogida.dart';
import 'skeleton.dart';
import 'primitivas.dart';

/// Lo que la hoja devuelve al liquidar con éxito: lo que
/// Pendiente necesita para su actualización optimista, su
/// aviso con Deshacer y el resumen de WhatsApp (B1).
typedef ResultadoLiquidacion = ({
  String liqId,
  String moneda,
  double esperado,
  double entregado,
  Map<String, List<int>> opIds,
  String resumen,
});

/// (M2-BC B2) Aviso de liquidación registrada con acción
/// «Deshacer»: pasa por el mecanismo central de avisos (P2,
/// protegida) con la duración visual de la casa. Deshacer
/// borra la op SOLO si sigue en cola ([deshacerLiquidacion]);
/// si ya sincronizó, el aviso lo dice y no se toca nada.
void mostrarAvisoLiquidacionConDeshacer(
  ScaffoldMessengerState messenger, {
  required String mensaje,
  required String liqId,
  required Future<void> Function() alDeshacer,
  // P-GES-25 (1.48): el objetivo NOMBRADO de la reversión
  // («la liquidación de Duany (7.500 CUP)»). Si el llamador
  // no lo pasa, se compone desde la foto que
  // deshacerLiquidacion guardó de la propia op.
  String? objetivo,
}) {
  mostrarSnackControladoEnMessenger(
    messenger,
    mensaje,
    significado: SignificadoChip.exito,
    duracion: kDuracionVisualDeshacer,
    accion: 'Deshacer',
    alAccion: () async {
      // 1.50 (A5c-19): las acciones ya no van sin captura —
      // un fallo al deshacer/recuperar se registra y se
      // dice, no se traga en la barra de aviso.
      try {
      final ok = await deshacerLiquidacion(liqId);
      if (ok) {
        await alDeshacer();
        // P-GES-25 (1.48): el aviso de la reversión NOMBRA
        // el objetivo y ofrece RECUPERARLO: deshacer guardó
        // la foto de la op (negocio.dart) y recuperarla la
        // devuelve a la cola tal cual — la reversión es
        // recuperable, no un borrado sin rastro.
        final nombre = objetivo ?? await _objetivoFotoOpDeshecha();
        mostrarSnackControladoEnMessenger(
          messenger,
          'Deshecha $nombre.',
          significado: SignificadoChip.exito,
          duracion: kDuracionVisualDeshacer,
          accion: 'Recuperar',
          alAccion: () async {
            try {
            // 1.50 (A5c-19): la foto global debe ser de
            // ESTA liquidación — si otra reversión la
            // sustituyó antes de tocar «Recuperar», no se
            // restaura una liquidación ajena.
            final uuidFoto = await _uuidFotoOpDeshecha();
            if (uuidFoto != liqId) {
              mostrarSnackEnMessenger(
                messenger,
                'Esa liquidación ya no es la última deshecha: '
                'no se recuperó nada para no restaurar otra.',
                significado: SignificadoChip.error,
              );
              return;
            }
            final r = await restaurarUltimaOpDeshecha();
            if (r.ok) {
              mostrarSnackEnMessenger(
                  messenger, 'Recuperada ${r.objetivo}: vuelve a la cola.');
              await alDeshacer();
            } else {
              mostrarSnackEnMessenger(
                messenger,
                'No se pudo recuperar ${r.objetivo.isEmpty ? 'la liquidación' : r.objetivo}.',
                significado: SignificadoChip.error,
              );
            }
            } catch (e) {
              AppLog.error('ui', 'recuperar_liquidacion_fallo',
                  d: '$e');
              mostrarSnackEnMessenger(
                messenger,
                'No se pudo recuperar la liquidación.',
                significado: SignificadoChip.error,
              );
            }
          },
        );
      } else {
        mostrarSnackEnMessenger(
          messenger,
          'Ya no se puede deshacer: la liquidación ya sincronizó.',
          significado: SignificadoChip.error,
        );
      }
      } catch (e) {
        AppLog.error('ui', 'deshacer_liquidacion_fallo', d: '$e');
        mostrarSnackEnMessenger(
          messenger,
          'No se pudo deshacer la liquidación.',
          significado: SignificadoChip.error,
        );
      }
    },
  );
}

/// 1.50 (A5c-19): el uuid de la op de la foto global de
/// deshecha (null si no hay foto legible): la recuperación
/// de una liquidación solo procede si la foto ES de ella.
Future<String?> _uuidFotoOpDeshecha() async {
  try {
    final crudo =
        await LocalDb.instance.getMeta(kMetaUltimaOpDeshecha);
    if (crudo == null || crudo.isEmpty) return null;
    final snap = jsonDecode(crudo) as Map<String, dynamic>;
    final fila = snap['fila'];
    if (fila is! Map) return null;
    final uuid = '${fila['op_uuid'] ?? ''}'.trim();
    return uuid.isEmpty ? null : uuid;
  } catch (_) {
    return null;
  }
}

/// El objetivo nombrado de la foto de op deshecha, si la
/// hay (para nombrar la reversión cuando el llamador no lo
/// trae). Vacío → el nombre genérico de siempre.
Future<String> _objetivoFotoOpDeshecha() async {
  try {
    final crudo =
        await LocalDb.instance.getMeta(kMetaUltimaOpDeshecha);
    if (crudo == null || crudo.isEmpty) return 'la liquidación';
    final snap = jsonDecode(crudo) as Map<String, dynamic>;
    final o = '${snap['objetivo'] ?? ''}'.trim();
    return o.isEmpty ? 'la liquidación' : o;
  } catch (_) {
    return 'la liquidación';
  }
}

class HojaLiquidar extends StatefulWidget {
  final int telegramId;
  final String nombre;

  const HojaLiquidar(
      {super.key, required this.telegramId, required this.nombre});

  @override
  State<HojaLiquidar> createState() => _HojaLiquidarState();
}

class _HojaLiquidarState extends State<HojaLiquidar> {
  bool _cargando = true;
  // 1.39 G-A-21: la carga falló — la hoja pinta el error,
  // no «Pendiente confirmado: 0 CUP» (nombre espejo de
  // hoja_liquidar_arqueo.dart).
  bool _errorCarga = false;
  bool _liquidando = false;
  // 1.50 A7e-14: éxito CONTROLADO del deslizador — el ✓
  // solo llega cuando la liquidación existe (justo antes
  // de salir); cualquier aborto lo pone en false y el
  // carril se rearma.
  bool? _exitoLiquidar;
  double _cup = 0;
  double _usd = 0;
  // 1.39 (Argón M3B-03): «Recogido sin aplicar» de este
  // entrenador, por moneda — la hoja no lo enseñaba en
  // ninguna parte. Llega en carga aparte (_cargarSinAplicar).
  double _sinAplicarCup = 0;
  double _sinAplicarUsd = 0;
  // 1.50 (A5c-10): la lectura de «recogido sin aplicar»
  // falló: no se pinta su ausencia como verificada.
  bool _falloSinAplicar = false;
  // 20×20 T5 · S06-36: marca PERSISTENTE del aborto por
  // pendiente cambiado al confirmar (el snack caduca; la
  // marca vive en la hoja hasta teclear o reintentar).
  String? _avisoPendienteCambiado;
  String _moneda = 'CUP';
  // F2C-04 (1.48): lo tecleado se conserva por moneda —
  // cambiar de moneda no borra en silencio lo contado.
  final Map<String, String> _tecleadoPorMoneda = {};
  final _entregadoCtrl = TextEditingController();
  final _notaCtrl = TextEditingController();

  double get _esperado => _moneda == 'USD' ? _usd : _cup;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _entregadoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final pend = await pendienteArqueo(widget.telegramId);
      if (!mounted) return;
      // DIN2-2-06 (1.49): lo TECLEADO se vuelca a
      // _tecleadoPorMoneda antes de recargar — la recarga
      // tras un mismatch de foto fresca no puede pisarlo.
      // 20×20 T5 · S06-37: la hoja ya NO siembra el total
      // como entregado (decisión del grupo: «nunca sembrar
      // el total como contado»): el campo nace vacío y solo
      // vive lo tecleado. Sin semilla, todo texto no vacío
      // ES tecleo y se vuelca a su moneda (antes se
      // reconocía por diferir de la semilla anterior).
      final tecleadoPrevio = _entregadoCtrl.text;
      if (tecleadoPrevio.isNotEmpty) {
        _tecleadoPorMoneda[_moneda] = tecleadoPrevio;
      }
      setState(() {
        _cup = pend.cup;
        _usd = pend.usd;
        if (_moneda == 'CUP' && _cup <= 0 && _usd > 0) {
          _moneda = 'USD';
        }
        if (_moneda == 'USD' && _usd <= 0) _moneda = 'CUP';
        _entregadoCtrl.text = _tecleadoPorMoneda[_moneda] ?? '';
        _errorCarga = false;
        _cargando = false;
      });
    } catch (e) {
      // 1.39 G-A-21: el fallo queda en bitácora y se VE;
      // antes la hoja afirmaba «Pendiente confirmado: 0
      // CUP · calculado solo sobre datos confirmados».
      AppLog.error('ui', 'hoja_liquidar_carga_fallo', d: '$e');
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

  /// 1.39 (Argón M3B-03): lee los mapas de «Recogido sin
  /// aplicar» y deja la cifra de ESTE entrenador en el
  /// estado. Un fallo aquí no tumba la hoja: la línea
  /// simplemente no nace.
  Future<void> _cargarSinAplicar() async {
    try {
      // 1.49 (A5c-05): la lectura compartida del par de mapas.
      final r = await recogidoSinAplicarDe(widget.telegramId);
      if (mounted) {
        setState(() {
          _sinAplicarCup = r.cup;
          _sinAplicarUsd = r.usd;
          _falloSinAplicar = false;
        });
      }
    } catch (e) {
      AppLog.error('ui', 'hoja_liquidar_sin_aplicar_fallo', d: '$e');
      if (mounted) setState(() => _falloSinAplicar = true);
    }
  }

  Future<void> _liquidar() async {
    if (_liquidando) return;
    // DIN2-2-09 (1.49): parser de la casa — «7.500» vale
    // 7500 (miles con punto, como escribe fmtMonto), no
    // 7,50: el tryParse crudo dejaba 7.492,50 de
    // pendiente fantasma reclamable otra vez.
    // (Integración A5c-07: su parseo compartido era el
    // tryParse verbatim y queda sustituido por este parser
    // de la casa en los tres sitios de la hoja.)
    final entregado = parseMontoEditable(_entregadoCtrl.text);
    if (entregado == null || !entregado.isFinite || entregado < 0) {
      mostrarSnack(context, 'Escribe un monto válido.',
          significado: SignificadoChip.error);
      return;
    }
    // DIN2-2-25 (1.49): la regla P-GES-19 también en esta
    // puerta (la más usada): entregado 0 con pendiente no
    // convierte todo en arrastre sin que pase un billete.
    // El motor ya lo rechazaba (DIN2-1-03); la hoja lo
    // dice ANTES, con el motivo de la casa.
    final motivoInvalido = motivoEntregadoInvalido(
        entregado: entregado, esperado: _esperado);
    if (motivoInvalido != null) {
      mostrarSnack(context, motivoInvalido,
          significado: SignificadoChip.error);
      return;
    }
    final esperado = _esperado;
    // S06-36: un intento nuevo limpia la marca anterior;
    // si el pendiente volvió a cambiar, el aborto la repone.
    if (_avisoPendienteCambiado != null) {
      setState(() => _avisoPendienteCambiado = null);
    }
    if (esperado <= 0) {
      mostrarSnack(context,
          'No hay pendiente confirmado en $_moneda.',
          significado: SignificadoChip.alerta);
      return;
    }
    if (entregado - esperado > 0.01) {
      mostrarSnack(context,
          'Lo entregado no puede superar lo esperado '
          '(${fmtMonto(esperado)} $_moneda).',
          significado: SignificadoChip.error);
      return;
    }
    setState(() {
      _liquidando = true;
      _exitoLiquidar = null;
    });
    try {
      // Reverificación (patrón Arqueo, D2-04): la foto de la
      // hoja puede estar vieja si entró un sync con la hoja
      // abierta; si el pendiente cambió, no se encola sobre
      // la foto vieja.
      final fresco = await pendienteArqueo(widget.telegramId);
      final esperadoFresco = _moneda == 'USD' ? fresco.usd : fresco.cup;
      if (!mounted) return;
      if ((esperadoFresco - esperado).abs() > 0.01) {
        mostrarSnack(context,
            'El pendiente cambió: era ${fmtMonto(esperado)} '
            '$_moneda y ahora es ${fmtMonto(esperadoFresco)} '
            '$_moneda. Revisa la cifra y confirma de nuevo.',
            significado: SignificadoChip.alerta);
        // 20×20 T5 · S06-36: y la marca persistente en la
        // hoja (el snack solo no basta para dinero).
        if (mounted) {
          setState(() => _avisoPendienteCambiado =
              'El pendiente cambió mientras confirmabas: ahora '
              'es ${fmtMonto(esperadoFresco)} $_moneda. Revisa '
              'la cifra y confirma de nuevo.');
        }
        // 1.50 A7e-14: aborto — el carril se rearma.
        if (mounted) setState(() => _exitoLiquidar = false);
        await _cargar();
        return;
      }
      final opIds =
          await idsPendienteArqueo(widget.telegramId, moneda: _moneda);
      final nota = _notaCtrl.text.trim();
      // (M2-BC B1) el resumen se compone con la MISMA foto
      // que viaja en la op, antes de encolarla.
      final resumen = resumenLiquidacionTexto(
        nombre: widget.nombre,
        fecha: ahoraHabana(),
        moneda: _moneda,
        esperado: esperado,
        entregado: entregado,
        opIds: opIds,
        nota: nota.isEmpty ? null : nota,
      );
      final liqId = await crearLiquidacion(
        entrenadorTelegramId: widget.telegramId,
        entrenadorNombre: widget.nombre,
        montoEsperado: esperado,
        montoEntregado: entregado,
        opIds: opIds,
        moneda: _moneda,
        nota: nota.isEmpty
            ? 'Liquidación con arrastre (Pendiente a recoger)'
            : nota,
      );
      if (!mounted) return;
      // 1.50 A7e-14: la liquidación YA existe: éxito
      // controlado antes de salir.
      setState(() => _exitoLiquidar = true);
      Navigator.of(context).pop((
        liqId: liqId,
        moneda: _moneda,
        esperado: esperado,
        entregado: entregado,
        opIds: opIds,
        resumen: resumen,
      ));
    } catch (e) {
      if (mounted) {
        // 1.50 A7e-14: sin éxito — el carril se rearma.
        setState(() => _exitoLiquidar = false);
        mostrarSnack(context,
            mensajeErrorAmable(e),
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _liquidando = false);
    }
  }

  /// 1.36 H-B2 (136-645): error en línea del entregado —
  /// vacío no dice nada (aún no se teclea); inválido o por
  /// encima del esperado se dice bajo el campo.
  String? _errorEntregadoEnLinea() {
    final texto = _entregadoCtrl.text.trim();
    if (texto.isEmpty) return null;
    // DIN2-2-09: el mismo parser de la casa que _liquidar.
    final v = parseMontoEditable(texto);
    if (v == null || !v.isFinite || v < 0) {
      return 'Escribe un monto válido.';
    }
    // DIN2-2-25: el 0 con pendiente se dice en línea,
    // antes del deslizamiento.
    if (v == 0 && _esperado > 0) {
      return 'No se puede entregar 0 con pendiente: '
          'escribe el importe realmente entregado.';
    }
    if (v - _esperado > 0.01) {
      return 'Supera el pendiente confirmado '
          '(${fmtMonto(_esperado)} $_moneda).';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // F3B-18 (1.48): el entregado tecleado, parseado UNA
    // vez para el resumen vivo de tres columnas y para el
    // aviso de parcial (mismo parseo de siempre; ninguna
    // fórmula de dinero cambia).
    // DIN2-2-09: parser de la casa también en el resumen
    // vivo (el texto inválido ya no cae a «esperado» en
    // silencio vía un parseo distinto del de _liquidar:
    // parseMontoEditable devuelve null y SOLO entonces se
    // usa el esperado como foto neutra del resumen).
    // 1.50 (A5c-18, ADJ-150-09): campo vacío o inválido ya
    // NO cae al esperado — el resumen pinta «—» en
    // Entregado/Queda y nunca un «Completo» falso sin
    // haber contado nada (_liquidar ya impedía enviarlo;
    // esto es la veracidad del preview).
    final entregadoParseado = parseMontoEditable(_entregadoCtrl.text);
    final entregadoSinDato = entregadoParseado == null;
    final entregadoTecleado = entregadoParseado ?? 0;
    final parcial = !_cargando &&
        !entregadoSinDato &&
        entregadoTecleado < _esperado - 0.01;
    // 1.30 (D3, UI130-15): la hoja compone HojaAccion (asa,
    // cabecera y pie fijo de la casa); la superficie y el
    // radio los da el bottomSheetTheme. El monto pasa por
    // CampoMoneda y la nota por CampoTexto; el parseo y las
    // validaciones de _liquidar no cambian.
    // 1.50 (A5c-16): durante crearLiquidacion la hoja no
    // se descarta (patrón DIN-A-07 de la hoja de arqueo):
    // cerrar ahí perdía el ResultadoLiquidacion con la op
    // ya en cola e invitaba a repetir la liquidación.
    return PopScope(
      canPop: !_liquidando,
      child: HojaAccion(
      titulo: 'Liquidar con arrastre · ${widget.nombre}',
      icono: Icons.account_balance_wallet_rounded,
      cuerpo: _cargando
          // 1.36 H-B2 (136-645): esqueleto, no spinner suelto.
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonTarjeta(),
            )
          // 1.39 G-A-21: espejo de hoja_liquidar_arqueo —
          // error visible con reintento, no un «Pendiente
          // confirmado: 0» calculado sobre nada.
          : _errorCarga
              ? EstadoError(
                  titulo: 'No se pudo cargar la liquidación',
                  detalle:
                      'El pendiente de este entrenador no se pudo leer.',
                  onReintentar: _cargar,
                )
              : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 20×20 T2 · S06-33: el selector solo nace
                // si AMBAS monedas tienen pendiente — con
                // una sola, su segmento en cero era una
                // elección muerta (y _cargar ya deja _moneda
                // en la moneda con importe).
                if (_cup > 0 && _usd > 0)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: SegmentedButton<String>(
                      // 136-645: sin check.
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                            value: 'CUP', label: Text('CUP')),
                        ButtonSegment(
                            value: 'USD', label: Text('USD')),
                      ],
                      selected: {_moneda},
                      onSelectionChanged: (s) {
                        setState(() {
                          _tecleadoPorMoneda[_moneda] =
                              _entregadoCtrl.text;
                          _moneda = s.first;
                          // 20×20 T5 · S06-37: cambiar de
                          // moneda sin tecleo previo en ella
                          // deja el campo VACÍO — antes se
                          // sembraba el esperado completo de
                          // la otra moneda y deslizar liquidaba
                          // el total sin haberlo contado.
                          _entregadoCtrl.text =
                              _tecleadoPorMoneda[_moneda] ?? '';
                        });
                      },
                    ),
                  ),
                // 136-646: el pendiente se anuncia con
                // monto y moneda.
                Semantics(
                  label: 'Pendiente confirmado: '
                      '${fmtMonto(_esperado)} $_moneda',
                  child: Text(
                    'Pendiente confirmado: ${fmtMonto(_esperado)} $_moneda',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                // F3B-18 (1.48): resumen vivo de tres
                // columnas de la hoja de dinero única —
                // esperado · entregado · lo que queda, con
                // las cifras que la hoja ya calculaba.
                if (_esperado > 0) ...[
                  const SizedBox(height: AppEspacio.sm),
                  ResumenDineroTresColumnas(
                    esperado: _esperado,
                    entregado: entregadoTecleado,
                    // 20×20 T5 · S06-35: SIN clamp — con el
                    // clamp, teclear de más leía «Completo»
                    // (queda 0) y el exceso se disimulaba; la
                    // pieza (B9b-13) pinta el sobrante con su
                    // signo cuando la cifra llega sin recortar.
                    queda: _esperado - entregadoTecleado,
                    moneda: _moneda,
                    entregadoSinDato: entregadoSinDato,
                  ),
                  const SizedBox(height: AppEspacio.sm),
                ],
                // 20×20 T5 · S06-36: el cambio de pendiente
                // detectado al confirmar queda MARCADO en la
                // hoja hasta que el dueño teclea o reintenta —
                // antes solo lo decía un snack que caduca.
                if (_avisoPendienteCambiado != null)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: Text(
                      _avisoPendienteCambiado!,
                      style: AppTexto.cuerpo.copyWith(
                          color: AppColores.alerta,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                Text(
                  // F2C-04 (1.48): sin jerga contable ni
                  // referencias al servidor en la hoja.
                  'Es la misma cifra del Arqueo, con adelantos '
                  'y arrastres ya descontados.',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context)),
                ),
                // 1.39 (Argón M3B-03): lo ya recogido en
                // mano que aún no se aplica, en la moneda
                // elegida — esta hoja no lo enseñaba.
                if (_falloSinAplicar)
                  Padding(
                    padding:
                        const EdgeInsets.only(top: AppEspacio.xs),
                    child: Text(
                      'El recogido sin aplicar no se pudo leer: '
                      'la cifra puede estar incompleta.',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.alerta),
                    ),
                  ),
                if ((_moneda == 'USD'
                        ? _sinAplicarUsd
                        : _sinAplicarCup) >
                    0.01)
                  Padding(
                    padding:
                        const EdgeInsets.only(top: AppEspacio.xs),
                    child: Text(
                      'Recogido sin aplicar: '
                      '${fmtMonto(_moneda == 'USD' ? _sinAplicarUsd : _sinAplicarCup)} '
                      '$_moneda. Ya está en tu mano: no entra '
                      'en esta liquidación.',
                      style: AppTexto.metadato.copyWith(
                          color:
                              AppColores.textoSecundario(context)),
                    ),
                  ),
                const SizedBox(height: AppEspacio.sm),
                // 1.36 H-B2 (136-646): atajos del importe.
                if (_esperado > 0)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: Wrap(
                      spacing: AppEspacio.sm,
                      children: [
                        ActionChip(
                          label: const Text('Todo'),
                          onPressed: () => setState(() =>
                              _entregadoCtrl.text =
                                  _esperado.toStringAsFixed(_esperado ==
                                          _esperado.roundToDouble()
                                      ? 0
                                      : 2)),
                        ),
                        ActionChip(
                          label: const Text('Mitad'),
                          onPressed: () => setState(() =>
                              _entregadoCtrl.text = (_esperado / 2)
                                  .toStringAsFixed((_esperado / 2) ==
                                          (_esperado / 2)
                                              .roundToDouble()
                                      ? 0
                                      : 2)),
                        ),
                      ],
                    ),
                  ),
                CampoMoneda(
                  controller: _entregadoCtrl,
                  etiqueta: 'Monto entregado ($_moneda)',
                  moneda: _moneda,
                  // 136-645: validación EN LÍNEA del
                  // entregado (la de _liquidar, con snack,
                  // se conserva como red al deslizar).
                  errorText: _errorEntregadoEnLinea(),
                  onChanged: (_) => setState(() {
                    // S06-36: al teclear, la marca del cambio
                    // de pendiente ya cumplió su función.
                    _avisoPendienteCambiado = null;
                  }),
                ),
                const SizedBox(height: AppEspacio.sm),
                CampoTexto(
                  controller: _notaCtrl,
                  etiqueta: 'Nota (opcional)',
                ),
                // 136-646: el aviso de parcial/arrastre
                // entra y sale animado.
                AnimatedSwitcher(
                  duration: AppMovimiento.corta,
                  child: parcial
                      ? Padding(
                          key: const ValueKey('parcial'),
                          padding: const EdgeInsets.only(
                              top: AppEspacio.sm),
                          child: Text(
                            'Liquidación parcial: el resto '
                            'queda como saldo de arrastre.',
                            style: AppTexto.metadato
                                .copyWith(color: AppColores.alerta),
                          ),
                        )
                      : const SizedBox.shrink(
                          key: ValueKey('completa')),
                ),
              ],
            ),
      // G07-6 (desbloqueo lote 141): liquidar se confirma
      // DESLIZANDO en las tres superficies — esta hoja era
      // la del toque. La validación sigue en _liquidar:
      // el control va habilitado (salvo liquidando) para
      // que deslizar con el monto vacío/erróneo avise,
      // como avisaba el toque.
      // 1.39 (Argón M3B-06): con error de carga el pie
      // tampoco nace — deslizar sobre una hoja que no
      // pudo leer el pendiente no puede ni pintarse.
      pie: (_cargando || _errorCarga)
          ? null
          : DeslizarConfirmar(
              texto: 'Desliza para liquidar →',
              habilitado: !_liquidando,
              // 1.50 A7e-14: éxito controlado.
              exito: _exitoLiquidar,
              onConfirmar: _liquidar,
            ),
      ),
    );
  }
}
