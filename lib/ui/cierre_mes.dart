import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../cierre_mes.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import '../diagnostico_espejo.dart' show textoUltimaSyncOk;
import 'ajustes.dart';
import 'app_bar.dart';
import 'arqueo.dart';
import 'cola.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'nomina.dart';
import 'skeleton.dart';
import 'pendiente.dart';

/// 1.23 (W2): pantalla del cierre de mes guiado. Una lista de
/// pasos con su estado EN VIVO (los automáticos se leen de los
/// datos; los manuales se confirman con un toque) y el botón
/// «Ir» de cada paso a su pantalla de siempre. Al estar todo
/// verificado, el dueño marca el mes como cerrado. El
/// progreso vive en la meta del mes (lib/cierre_mes.dart):
/// salir y volver deja la ruta como estaba.
class CierreMesScreen extends StatefulWidget {
  /// 1.41 (G41): mes inicial (prefijo AAAA-MM). Sin él, el
  /// mes anterior, como siempre. La puerta de Nómina abre
  /// el cierre EN el mes que se está mirando allí.
  final String? prefInicial;

  const CierreMesScreen({super.key, this.prefInicial});

  @override
  State<CierreMesScreen> createState() => _CierreMesScreenState();
}

class _CierreMesScreenState extends State<CierreMesScreen> {
  late String _pref;
  EstadoCierreMes? _estado;
  bool _cargando = true;
  // Corrección A1-D2: si la evaluación falla (dato corrupto,
  // BD…), la pantalla enseña el error con reintento en vez de
  // quedarse en «cargando» para siempre.
  bool _errorCarga = false;
  // (136-776) guarda anti doble toque de las acciones del cierre.
  bool _operando = false;
  // DIN2-3-23 (1.49): token de generación de la carga —
  // la foto de un mes lento no se pinta bajo el nombre de
  // otro mes si el dueño cambió de mes mientras tanto.
  int _generacionCarga = 0;

  static const _meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre',
    'diciembre',
  ];

  @override
  void initState() {
    super.initState();
    _pref = widget.prefInicial ?? prefMesAnterior();
    _cargar();
  }

  Future<void> _cargar() async {
    // 1.49 (A5d-27): la carga NO corre para un no-dueño — el
    // candado vivía solo en build y la evaluación de dinero
    // corría igual en initState en un rol equivocado (los
    // datos no se pintaban, pero se cargaban). Para el dueño
    // no cambia nada.
    if (!AuthService().isOwner) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    // DIN2-3-23: la carga captura SU generación y SU mes;
    // si otra carga la superó, su resultado se descarta.
    final gen = ++_generacionCarga;
    final pref = _pref;
    setState(() {
      _cargando = true;
      _errorCarga = false;
      // 1.36 H-B3 (136-808): el estado anterior se LIMPIA
      // al cargar/cambiar de mes — si la evaluación falla,
      // la pantalla enseña el error con reintento, no la
      // foto del mes anterior como si fuera la vigente.
      _estado = null;
    });
    try {
      final e = await evaluarCierreMes(pref);
      if (!mounted || gen != _generacionCarga) return;
      setState(() {
        _estado = e;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted || gen != _generacionCarga) return;
      setState(() {
        _cargando = false;
        _errorCarga = true;
      });
    }
  }

  String get _nombreMes {
    final p = _pref.split('-');
    final m = int.tryParse(p[1]) ?? 1;
    return '${_meses[m - 1]} de ${p[0]}';
  }

  void _moverMes(int delta) {
    final p = _pref.split('-');
    final d = DateTime(int.parse(p[0]), int.parse(p[1]) + delta);
    _pref =
        '${d.year}-${d.month.toString().padLeft(2, '0')}';
    _cargar();
  }

  /// 1.36 H-B3 (136-815): selector directo de mes en
  /// formato YYYY-MM (para cerrar un mes atrasado sin
  /// caminar flecha a flecha).
  Future<void> _elegirMesDirecto() async {
    // 1.49 (A5d-31): el diálogo es DUEÑO de su controlador
    // (antes se disponía nada más resolver el showDialog, con
    // la animación de salida aún reconstruyendo el campo —
    // el antipatrón de A5b-22). Mismo diálogo y resultado.
    final elegido = await showDialog<String>(
      context: context,
      // 1.36 (cierre de Aplica-136): migrado a DialogoApp — la
      // compuerta 136-264 (test compuertas_136) prohíbe
      // AlertDialog nuevos fuera de la primitiva y este diálogo
      // nació crudo en H-B3 (136-815).
      builder: (ctx) => _DialogoElegirMes(inicial: _pref),
    );
    if (elegido == null || !mounted) return;
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(elegido)) {
      mostrarSnack(context,
          'Escribe el mes como AAAA-MM (p. ej. 2026-09).',
          significado: SignificadoChip.alerta);
      return;
    }
    setState(() => _pref = elegido);
    _cargar();
  }

  Future<void> _ir(Widget pantalla) async {
    await Navigator.of(context).push(
      RutaIron(builder: (_) => pantalla),
    );
    if (!mounted) return;
    // Al volver, los pasos automáticos se re-evalúan: lo que
    // se haya resuelto en la pantalla destino se ve al momento.
    _cargar();
  }

  Widget _destinoDe(PasoCierreMes paso) =>
      // 1.36 H-B3 (136-815/809): la ruta sale del modelo
      // (destinoId).
      // 1.41 (G41, FR-14): los pasos de nómina y de
      // liquidaciones abren la Nómina EN EL MES DEL
      // CIERRE (antes abrían el mes en curso y el historial
      // suelto): liquidar y ver el historial viven en el
      // hub del mes, y el historial sigue alcanzable desde
      // el mes congelado y desde Administración (A2).
      switch (paso.destinoId ?? paso.id) {
        'sync' => const ColaScreen(),
        'nomina' => NominaScreen(mesInicial: _pref),
        'liquidaciones' => NominaScreen(mesInicial: _pref),
        'arqueo' => const ArqueoScreen(),
        'entrega' => const PendienteScreen(),
        _ => const AjustesScreen(),
      };

  Future<void> _confirmarManual(PasoCierreMes paso) async {
    // (136-776) guarda síncrona antes del primer await.
    if (_operando) return;
    // DIN2-3-23 (1.49): la guarda se toma ANTES del
    // diálogo, no después — con el diálogo abierto,
    // _operando seguía en false y otra acción del cierre
    // (cerrar el mes) podía correr en paralelo.
    _operando = true;
    try {
      // F2F-21 (112-17): confirmar un paso manual pesa como lo que
      // cuesta — pide confirmación antes de escribir la constancia
      // (el cierre del mes ya se hace deslizando).
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Confirmar paso',
        mensaje: '¿Confirmas que ya hiciste este paso? '
            '«${paso.titulo}» quedará marcado como verificado '
            'en la constancia del cierre.',
        aceptar: 'Confirmar paso',
      );
      if (ok != true || !mounted) return;
      await confirmarPasoCierreMes(_pref, paso.id);
      if (!mounted) return;
      _cargar();
    } catch (e) {
      // 1.50 (A5d-30): el fallo de BD al confirmar ya no
      // es una excepción sin dueño del botón: bitácora,
      // aviso y recarga.
      AppLog.error('ui', 'cierre_confirmar_paso_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo confirmar el paso: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
        _cargar();
      }
    } finally {
      // A5d-30: el reset va con setState (antes _operando
      // bajaba sin repintar y el botón no reflejaba el
      // estado).
      if (mounted) {
        setState(() => _operando = false);
      } else {
        _operando = false;
      }
    }
  }

  /// 20×20 T5 · M09 C-03: deshacer la confirmación manual
  /// de un paso — la gemela de _confirmarManual con su
  /// misma guarda y su misma red de error.
  Future<void> _desconfirmarManual(PasoCierreMes paso) async {
    if (_operando) return;
    _operando = true;
    try {
      await desconfirmarPasoCierreMes(_pref, paso.id);
      if (!mounted) return;
      mostrarSnack(context,
          'Confirmación retirada: «${paso.titulo}» vuelve a '
          'estar pendiente.',
          significado: SignificadoChip.alerta);
      _cargar();
    } catch (e) {
      AppLog.error('ui', 'cierre_desconfirmar_paso_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo retirar la confirmación: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
        _cargar();
      }
    } finally {
      if (mounted) {
        setState(() => _operando = false);
      } else {
        _operando = false;
      }
    }
  }

  Future<void> _cerrarMes() async {
    // 1.44 (GES-04): el cierre usa la MISMA guarda
    // `_operando` que los pasos manuales — antes corría al
    // margen y dos deslizamientos podían cerrar dos veces.
    if (_operando) return;
    setState(() => _operando = true);
    try {
      await _cerrarMesFlujo();
    } catch (e) {
      // 1.50 (A5d-30): cerrar el mes también captura —
      // marcarMesCerrado iba sin red en el flujo.
      AppLog.error('ui', 'cierre_mes_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo cerrar el mes: '
            '${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
        _cargar();
      }
    } finally {
      if (mounted) setState(() => _operando = false);
    }
  }

  Future<void> _cerrarMesFlujo() async {
    // 1.32 (O2F2, Pieza 4): el sello del mes se pone
    // DESLIZANDO, no con un toque (confirmarDeslizando);
    // la reevaluación de marcarMesCerrado no cambia.
    final ok = await confirmarDeslizando(
      context,
      titulo: 'Cerrar ${_nombreMes}',
      mensaje: 'Todos los pasos están verificados. Marcar el '
          'mes como cerrado deja constancia de que el cierre '
          'se hizo completo; no bloquea nada: podrás seguir '
          'operando y corrigiendo como siempre.',
      textoDeslizar: 'Desliza para marcar cerrado',
      textoConfirmando: 'Cerrando…',
      icono: Icons.event_available_rounded,
    );
    if (ok != true) return;
    // Delta del panel: marcarMesCerrado REEVALÚA — si algo
    // dejó de estar en verde desde que se pintó la pantalla,
    // el cierre se rechaza y se muestra el estado nuevo.
    final hecho = await marcarMesCerrado(_pref);
    if (!mounted) return;
    if (!hecho) {
      // 1.24 Bloque 5 (C-06): por el helper de la casa, no una
      // barra cruda — la cruda quedaba flotando sobre la
      // pantalla siguiente.
      mostrarSnack(
          context,
          'Algún paso dejó de estar verificado: '
          'revisa la lista actualizada antes de cerrar.',
          significado: SignificadoChip.alerta);
    }
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    // Delta del panel: la pantalla se protege a sí misma
    // (la puerta en Nómina no es la única barrera).
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Cierre guiado'),
          // F2F-21 (112-13): acceso con el componente de la casa,
          // como en Compras — no un Center+Text artesanal.
          body: const EstadoVacio(
            icono: Icons.lock_rounded,
            titulo: 'Solo el dueño',
            subtitulo: 'El cierre de mes es solo del dueño.',
          ));
    }
    final e = _estado;
    return Scaffold(
      appBar: appBarIron( 'Cierre guiado'),
      body: _cargando
          // 1.30 (Oleada D6, UI130-22): esqueleto de
          // lista en vez del spinner pelado.
          ? const SkeletonLista()
          : e == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorCarga
                              ? 'No se pudo evaluar el cierre de este mes.'
                              : 'Sin datos del cierre.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppEspacio.md),
                        FilledButton(
                          onPressed: _cargar,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefrescoIron(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  Row(
                    children: [
                      IconButton(
                        // 1.36 H-B3 (136-812): tooltip en las
                        // flechas de mes.
                        tooltip: 'Mes anterior',
                        onPressed: () => _moverMes(-1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Expanded(
                        // 1.36 H-B3 (136-815): tocar el mes
                        // abre el selector directo YYYY-MM.
                        child: Semantics(
                          // F2F-21 (112-14): el mes se anuncia como
                          // botón («Elegir mes») y se toca con la
                          // altura mínima de la casa.
                          button: true,
                          label: 'Elegir mes',
                          child: InkWell(
                            onTap: _elegirMesDirecto,
                            child: ConstrainedBox(
                              constraints:
                                  const BoxConstraints(minHeight: 48),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      'Cierre de ${_nombreMes}',
                                      style: AppTexto.titulo,
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                  const SizedBox(width: AppEspacio.sm),
                                  const Icon(Icons.edit_calendar_rounded,
                                      size: 18),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Mes siguiente',
                        onPressed: () => _moverMes(1),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppEspacio.xs),
                  Text(
                    e.cerradoEn != null && e.constanciaInvalidada
                        // DIN2-3-12 (1.49): la constancia
                        // firmada ya no cuadra con la
                        // re-evaluación en vivo: se dice
                        // INVALIDADA, no «cerrado».
                        ? 'Mes cerrado el '
                            '${textoUltimaSyncOk(e.cerradoEn)}, '
                            'pero un paso dejó de verificar '
                            'después (llegaron datos del mes '
                            'ya cerrado): la constancia quedó '
                            'INVALIDADA. Revisa el paso en rojo.'
                        : e.cerradoEn != null
                        ? 'Mes cerrado el '
                            '${textoUltimaSyncOk(e.cerradoEn)}. '
                            'Esta es la constancia del cierre.'
                        : e.constanciaInvalida
                            // 1.36 H-C2 (136-813): hay
                            // constancia pero su fecha no
                            // se puede leer: se dice, no se
                            // ofrece cerrar otra vez.
                            ? 'Este mes tiene una constancia '
                                'de cierre guardada, pero su '
                                'fecha no se puede leer. No se '
                                'ofrece cerrarlo otra vez.'
                            : '${e.verificados} de ${e.pasos.length} '
                                'pasos verificados.',
                    // F2F-21 (112-19): la constancia inválida lleva
                    // señal de alerta; el resto, el secundario de
                    // siempre.
                    style: (e.cerradoEn == null && e.constanciaInvalida) ||
                            e.constanciaInvalidada
                        ? AppTexto.secundario.copyWith(
                            color: AppColores.alertaTexto(context),
                            fontWeight: FontWeight.w700)
                        : AppTexto.secundario,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppEspacio.lg),
                  for (var i = 0; i < e.pasos.length; i++)
                    _tarjetaPaso(i, e.pasos[i]),
                  // DIN2-3-23: con constanciaInválida (hay
                  // constancia pero su fecha no se lee) el
                  // botón NO se ofrece: su propio texto dice
                  // que no se ofrece cerrar otra vez.
                  if (e.listo && e.cerradoEn == null && !e.constanciaInvalida) ...[
                    const SizedBox(height: AppEspacio.md),
                    FilledButton.icon(
                      onPressed: _operando ? null : _cerrarMes,
                      icon: const Icon(Icons.lock_rounded),
                      label: const Text('Marcar mes como cerrado'),
                    ),
                  ],
                  // F3B-44: si NO se puede cerrar, el botón
                  // existe DESHABILITADO y el motivo del
                  // bloqueo se lee SOBRE él (antes el botón
                  // simplemente no existía y el porqué había
                  // que deducirlo de la checklist).
                  if (!e.listo &&
                      e.cerradoEn == null &&
                      !e.constanciaInvalida) ...[
                    const SizedBox(height: AppEspacio.md),
                    Text(
                      motivoBloqueoCierre(e),
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context),
                          fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppEspacio.sm),
                    FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.lock_rounded),
                      label: const Text('Marcar mes como cerrado'),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _tarjetaPaso(int indice, PasoCierreMes paso) {
    final color = paso.verificado
        ? AppColores.exito
        : AppColores.textoSecundario(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  paso.verificado
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: color,
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    '${indice + 1}. ${paso.titulo}',
                    style: AppTexto.titulo,
                  ),
                ),
                // 1.41 (G41, FR-14): SIN chip de estado por
                // paso — el icono ✓/○ y el detalle ya dicen
                // el estado; el chip lo repetía en cada
                // tarjeta y competía con el badge X/6 de la
                // puerta en Nómina.
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
            Text(paso.detalle, style: AppTexto.cuerpo),
            // 1.36 H-B3 (136-815): la checklist COMPLETA de
            // bloqueos (el detalle solo resume) y la hora de
            // confirmación de los pasos manuales.
            // F2F-21 (112-18): un solo bloqueo también pinta la
            // checklist (antes length > 1 la ocultaba, contra el
            // propio comentario de este bloque).
            if (paso.bloqueos.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              for (final b in paso.bloqueos)
                Padding(
                  padding:
                      const EdgeInsets.only(bottom: AppEspacio.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.block_rounded,
                          size: 15,
                          color: AppColores.alertaTexto(context)),
                      const SizedBox(width: AppEspacio.xs),
                      Expanded(
                          child: Text(b, style: AppTexto.cuerpo)),
                    ],
                  ),
                ),
            ],
            if (paso.confirmadoEn != null) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                'Confirmado el ${textoUltimaSyncOk(paso.confirmadoEn)}',
                style: AppTexto.secundario,
              ),
            ],
            const SizedBox(height: AppEspacio.md),
            Wrap(
              spacing: AppEspacio.sm,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _ir(_destinoDe(paso)),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: Text(switch (paso.destinoId ?? paso.id) {
                    'sync' => 'Ir a la cola',
                    'nomina' => 'Ir a Nómina',
                    // 1.41 (G41): liquidar vive en la
                    // Nómina del mes del cierre.
                    'liquidaciones' => 'Ir a liquidar',
                    'arqueo' => 'Ir a Arqueo',
                    'entrega' => 'Ir a Pendientes',
                    _ => 'Ir a Ajustes',
                  }),
                ),
                // 1.36 H-C2 (136-813): con el mes ya
                // cerrado no se confirman pasos: la
                // constancia no se reescribe a posteriori.
                if (paso.esManual &&
                    !paso.verificado &&
                    _estado?.cerradoEn == null)
                  FilledButton(
                    onPressed: () => _confirmarManual(paso),
                    // F2F-21 (112-17): la etiqueta nombra QUÉ se
                    // confirma, no un «ya» sin sustantivo.
                    child: Text(paso.id == 'nomina'
                        ? 'Ya revisé la nómina'
                        : 'Ya exporté el respaldo'),
                  ),
                // 20×20 T5 · M09 C-03: la confirmación manual
                // tiene DESHACER — un toque erróneo ya no
                // queda verde hasta el cierre (con el mes
                // cerrado no se toca la constancia, como al
                // confirmar).
                if (paso.esManual &&
                    paso.verificado &&
                    _estado?.cerradoEn == null)
                  TextButton.icon(
                    onPressed: () => _desconfirmarManual(paso),
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const Text('Deshacer confirmación'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}


/// 1.49 (A5d-31): «Ir a un mes» como StatefulWidget dueño de
/// su controlador (se dispone en dispose(), tras la salida).
class _DialogoElegirMes extends StatefulWidget {
  const _DialogoElegirMes({required this.inicial});

  final String inicial;

  @override
  State<_DialogoElegirMes> createState() => _DialogoElegirMesState();
}

class _DialogoElegirMesState extends State<_DialogoElegirMes> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.inicial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Ir a un mes',
      contenido: CampoTexto(
        controller: _ctrl,
        etiqueta: 'Mes (AAAA-MM)',
        hint: '2026-09',
        teclado: TextInputType.datetime,
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Ir'),
        ),
      ],
    );
  }
}
