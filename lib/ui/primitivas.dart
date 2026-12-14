/// 1.32 «Mostrador Táctico» — PRIMITIVAS TRANSVERSALES del
/// mostrador (Oleada 2, Fase 0): el pad numérico empotrado,
/// la confirmación por deslizamiento y el motor de lenguaje
/// háptico, como componentes COMPARTIDOS reutilizables.
///
/// Nacieron al servicio de la hoja «Liquidar Arqueo»
/// (Oleada 1) y la Fase 0 de la Oleada 2 los promueve a
/// primitivas de toda la app SIN cambiar su comportamiento
/// probado: las fases siguientes (cobros, gastos, teléfonos,
/// adelantos y cierres críticos) los consumen desde aquí;
/// la hoja de Liquidar los sigue usando vía re-export.
library;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'diseno.dart';
import '../perfil.dart';

/// El LENGUAJE HÁPTICO del mostrador: un solo punto de
/// verdad para que toda la app responda al tacto con el
/// mismo vocabulario. Las pantallas y primitivas llaman a
/// estas intenciones, nunca a HapticFeedback directamente:
///
/// - [seleccion]: el clic sutil de elegir (chips, listas).
/// - [ligero]: toque leve de tecla (pad numérico, pasos).
/// - [confirmacion]: el golpe medio de cerrar un gesto
///   deliberado (el deslizamiento que confirma dinero).
/// - [exito]: el golpe firme de «operación terminada».
/// - [error]: la vibración de sistema de «eso no vale».
abstract final class Tacto {
  /// 1.35 (UI-02): el ajuste «Vibración» de Ajustes manda
  /// sobre TODA la capa háptica. La preferencia se lee una
  /// vez (perezosa) y queda en caché; el interruptor de
  /// Ajustes la fija al momento con [fijarHabilitado].
  static bool? _habilitado;
  static bool _leyendo = false;

  /// 1.36 H-B1 (136-349): mientras la preferencia guardada
  /// no se ha LEÍDO, no se vibra — antes el provisional
  /// «true» vibraba contra un ajuste de vibración apagada
  /// si el primer tacto llegaba antes que la lectura.
  static bool get _on {
    final h = _habilitado;
    if (h != null) return h;
    if (!_leyendo) {
      _leyendo = true;
      PerfilService.instance.getVibracion().then((v) {
        _habilitado = v;
        _leyendo = false;
      }, onError: (_) {
        // 1.50 (A7e-21): la lectura que falla ya no fija
        // _habilitado=true para toda la sesión ni deja
        // _leyendo clavado: se libera la marca y el
        // próximo tacto REINTENTA la lectura (este tacto
        // no vibra, como manda la regla de la foto no
        // leída).
        _leyendo = false;
      });
    }
    return false;
  }

  static void fijarHabilitado(bool v) => _habilitado = v;

  static void seleccion() {
    if (_on) HapticFeedback.selectionClick();
  }

  static void ligero() {
    if (_on) HapticFeedback.lightImpact();
  }

  static void confirmacion() {
    if (_on) HapticFeedback.mediumImpact();
  }

  static void exito() {
    if (_on) HapticFeedback.heavyImpact();
  }

  static void error() {
    if (_on) HapticFeedback.vibrate();
  }
}

/// 1.35 (UI-01): el cambio del [indice] visible de un
/// IndexedStack (pilares de la cáscara, segmentos de un
/// pilar) se marca sin remontar el hijo: el stack y sus
/// hijos son la misma instancia.
///
/// 1.45 (F-06): la forma del gesto es la de las
/// hermanas — CORTINA PLANA, no fundido del subárbol.
/// Hasta la 1.44 un Opacity animado cubría el stack
/// ENTERO (un saveLayer por frame sobre todo lo
/// montado, 240 ms); ahora el hijo no se toca y un velo
/// plano del color de fondo se retira sobre él en
/// 120 ms (AppMovimiento.cortePestana): la capa de
/// opacidad cubre un rectángulo plano, no la pantalla.
/// El velo es SUAVE (decisión de la familia): nunca
/// cubre del todo — tope 0,42 en oscuro y 0,30 en
/// claro — para que se lea como un velo que pasa y no
/// como un fundido a negro. Con «reducir movimiento»
/// del sistema el cambio es instantáneo, sin velo.
class FundidoAlCambiar extends StatefulWidget {
  final int indice;
  final Widget child;

  const FundidoAlCambiar({
    super.key,
    required this.indice,
    required this.child,
  });

  @override
  State<FundidoAlCambiar> createState() => _FundidoAlCambiarState();
}

/// La opacidad del velo de la cortina para un progreso
/// de animación dado (0 = sin velo, 1 = velo máximo):
/// función pura, espejo de la de las hermanas.
double opacidadCortina(double progreso, {required bool esClaro}) =>
    progreso.clamp(0.0, 1.0).toDouble() * (esClaro ? 0.30 : 0.42);

/// 1.49 (A7c-09): la pila de segmentos visitados de los
/// tres pilares (Clientes, Negocio, Tienda) en UN sitio:
/// FundidoAlCambiar + IndexedStack + KeyedSubtree por
/// segmento, montando solo los visitados y un hueco
/// vacío por los demás — antes el esqueleto vivía
/// copiado en los tres pilares, con su indexOf/
/// indexWhere repetido por build.
class PilaVisitados extends StatelessWidget {
  final List<String> ids;
  final String actual;
  final Set<String> visitados;
  final String prefijoKey;
  final Widget Function(String id) builder;

  const PilaVisitados({
    super.key,
    required this.ids,
    required this.actual,
    required this.visitados,
    required this.prefijoKey,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    // 1.50 (A7c-20): si `actual` no está en `ids` (el rol
    // cambió y la selección quedó huérfana), indexOf da -1
    // y el IndexedStack reventaba: se acota a la primera
    // vista mientras el dueño de la selección la revalida
    // (didUpdateWidget de los pilares).
    final crudo = ids.indexOf(actual);
    final i = crudo < 0 ? 0 : crudo;
    return FundidoAlCambiar(
      indice: i,
      child: IndexedStack(
        index: i,
        children: [
          for (final id in ids)
            if (visitados.contains(id))
              KeyedSubtree(
                  key: ValueKey('$prefijoKey-$id'), child: builder(id))
            else
              const SizedBox.shrink(),
        ],
      ),
    );
  }
}

class _FundidoAlCambiarState extends State<FundidoAlCambiar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMovimiento.cortePestana,
    value: 1,
  );

  @override
  void didUpdateWidget(FundidoAlCambiar old) {
    super.didUpdateWidget(old);
    if (old.indice == widget.indice) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _ctrl.value = 1;
    } else {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final esClaro =
        Theme.of(context).brightness == Brightness.light;
    final fondo = AppColores.fondo(context);
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                final op = opacidadCortina(1 - _ctrl.value,
                    esClaro: esClaro);
                if (op <= 0) return const SizedBox.shrink();
                return ColoredBox(
                    color: fondo.withValues(alpha: op));
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Pad numérico empotrado del mostrador: edita un importe
/// como texto (dígitos y un punto decimal) sin abrir el
/// teclado del sistema. Reutilizable por los demás cobros
/// en la Oleada 2.
///
/// 1.32 (O2F2): [decimales] = false para importes ENTEROS
/// (los adelantos son «pesos enteros»): la tecla del punto
/// se pinta apagada y no compone nada.
class PadNumerico extends StatelessWidget {
  final String valor;
  final void Function(String nuevo) onCambia;
  final bool decimales;

  const PadNumerico({
    super.key,
    required this.valor,
    required this.onCambia,
    this.decimales = true,
  });

  void _tecla(String t) {
    var v = valor;
    if (t == '⌫') {
      v = v.isEmpty ? v : v.substring(0, v.length - 1);
    } else if (t == 'C') {
      v = '';
    } else if (t == '.') {
      if (!decimales) return;
      if (!v.contains('.')) v = v.isEmpty ? '0.' : '$v.';
    } else {
      // Tope sano de mostrador: 9 enteros y 2 decimales.
      final partes = v.split('.');
      if (partes.length == 2 && partes[1].length >= 2) return;
      if (partes[0].length >= 9 && !v.contains('.')) return;
      v = '$v$t';
    }
    // 1.48 (F2S-05, nota DIS-03-03): el tacto suena SOLO
    // si la tecla cambió el valor — antes sonaba también
    // en las teclas rechazadas por los topes.
    if (v != valor) Tacto.ligero();
    onCambia(v);
  }

  @override
  Widget build(BuildContext context) {
    Widget tecla(String t, {bool ancha = false}) {
      // Sin decimales, la tecla '.' queda apagada y muda.
      final apagada = t == '.' && !decimales;
      // 1.36 H-B1 (136-352): las teclas de acción se nombran
      // para el lector de pantalla (el glifo no se lee).
      final etiquetaSem = switch (t) {
        '⌫' => 'Borrar',
        '.' => 'Punto decimal',
        'C' => 'Limpiar',
        _ => null,
      };
      return Expanded(
        flex: ancha ? 2 : 1,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadio.sm),
            child: InkWell(
              key: ValueKey('pad-$t'),
              borderRadius: BorderRadius.circular(AppRadio.sm),
              onTap: apagada ? null : () => _tecla(t),
              child: SizedBox(
                // 1.48 (F2S-06): objetivo táctil de 48 dp
                // ÚTILES dentro del InkWell — eran 42 y el
                // comentario sumaba el padding EXTERIOR de
                // la celda (3 por lado), que no es zona de
                // toque de la tecla.
                // 1.50 (B10a-01): el útil sube a 56 — el pad
                // es la superficie de cobro del mostrador y
                // se pulsa con prisa, a menudo sin mirar.
                height: 56,
                child: Center(
                  child: Semantics(
                    button: true,
                    // 1.48 (F2S-07): la tecla apagada se
                    // ANUNCIA deshabilitada, no solo se
                    // atenúa a la vista.
                    enabled: !apagada,
                    label: etiquetaSem,
                    excludeSemantics: etiquetaSem != null,
                    // 1.50 (B6a-07): jerarquía del pad —
                    // los dígitos van en subtitulo tabular
                    // y «⌫» deja de ser un glifo de texto:
                    // es el icono de borrar de Material,
                    // como en cualquier teclado.
                    child: t == '⌫'
                        ? Icon(Icons.backspace_outlined,
                            size: 20,
                            color: apagada
                                ? AppColores.textoSecundario(context)
                                    .withValues(alpha: 0.35)
                                : null)
                        : Text(t,
                            style: AppTexto.conTabulares(
                                    AppTexto.subtitulo)
                                .copyWith(
                                    color: apagada
                                        ? AppColores.textoSecundario(
                                                context)
                                            .withValues(alpha: 0.35)
                                        : null)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [tecla('1'), tecla('2'), tecla('3')]),
        Row(children: [tecla('4'), tecla('5'), tecla('6')]),
        Row(children: [tecla('7'), tecla('8'), tecla('9')]),
        // 1.50 (B10a-01): sin decimales, la tecla del punto
        // NO se pinta apagada ocupando un cuarto de la fila:
        // su hueco lo hereda «⌫» ANCHA (el parámetro `ancha`
        // existía sin ningún llamador) — borrar es la tecla
        // que más se pulsa al componer un importe entero.
        if (decimales)
          Row(children: [tecla('C'), tecla('0'), tecla('.'), tecla('⌫')])
        else
          Row(children: [tecla('C'), tecla('0'), tecla('⌫', ancha: true)]),
      ],
    );
  }
}

/// Confirmación por deslizamiento para dinero crítico: hay
/// que arrastrar el pulgar hasta el final del carril; si se
/// suelta antes, vuelve solo. Un toque NO confirma nada.
///
/// 1.41 (pieza 9a, pulido pedido por Jc tras enamorarse del
/// gesto en el Arqueo): el pulgar sigue al dedo 1:1 (posición
/// absoluta del arrastre, no suma de deltas), el carril se
/// va rellenando de naranja tras el pulgar (solo transform/
/// opacidad: 60 fps), al cruzar el ~70 % suena una háptica
/// suave y al completar una firme, soltar antes del umbral
/// rebota con elástica, un flick rápido hacia el final
/// también confirma, y al confirmar la barra se transforma
/// en su estado de éxito (relleno completo + ✓ en el
/// pulgar) sin diálogo aparte. Con reducir-movimiento, la
/// vía de siempre: toque/semántica, sin animaciones.
class DeslizarConfirmar extends StatefulWidget {
  final String texto;
  final bool habilitado;
  final VoidCallback onConfirmar;

  /// 1.32 (O2F2): el rótulo mientras la confirmación viaja
  /// («Liquidando…» en la hoja de arqueo, la cuna de la
  /// primitiva; «Anulando…», «Cerrando…» en los demás
  /// flujos de dinero que la adoptan).
  /// 1.48 (F2S-05): el defecto deja de ser «Liquidando…»
  /// (el verbo del arqueo) y pasa a ser el neutro del
  /// helper hermano — cada flujo nombra SU verbo.
  final String textoConfirmando;

  /// 1.48 (F2S-05): el ÉXITO controlado por el padre.
  /// null (defecto histórico) = la primitiva muestra el
  /// ✓ al volver de [onConfirmar]. Con un valor, el ✓ y
  /// la háptica de éxito SOLO aparecen cuando el padre
  /// pone [exito] en true (la operación existe de
  /// verdad); si lo pone en false tras confirmar, el
  /// carril se rearma. Mientras tanto la primitiva está
  /// en estado «confirmando», sin afirmar éxito.
  final bool? exito;

  /// 1.50 A7e-14: el deslizamiento es SOLO el
  /// consentimiento del gesto (la hoja se cierra con un
  /// valor y la operación ocurre fuera): nunca se pinta
  /// el ✓ ni suena la háptica de éxito, porque aquí no
  /// hay ninguna operación que haya tenido éxito.
  final bool soloConsentimiento;

  const DeslizarConfirmar({
    super.key,
    required this.texto,
    required this.habilitado,
    required this.onConfirmar,
    this.textoConfirmando = 'Un momento…',
    this.exito,
    this.soloConsentimiento = false,
  });

  @override
  State<DeslizarConfirmar> createState() => _DeslizarConfirmarState();
}

class _DeslizarConfirmarState extends State<DeslizarConfirmar>
    with SingleTickerProviderStateMixin {
  double _progreso = 0; // 0..1

  /// 1.48 (F2S-05): dos estados distintos que antes eran
  /// uno solo — «confirmando» (el gesto se completó y la
  /// operación viaja; NO es éxito) y «éxito mostrado»
  /// (el ✓, solo cuando la operación existe: al volver
  /// de onConfirmar sin prop controlada, o cuando el
  /// padre pone exito=true con la prop controlada).
  bool _confirmando = false;
  bool _exitoMostrado = false;

  /// 1.36 H-B1 (136-359): el retroceso y la llegada se
  /// animan con el token corto de la casa, no saltan.
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: AppMovimiento.corta,
  );
  double _animDesde = 0;
  double _animHasta = 0;
  bool _confirmarAlLlegar = false;

  /// 1.41 (pieza 9a): la curva de la animación en curso —
  /// el rebote al soltar usa la elástica de la casa de
  /// hecho (elasticOut), la llegada confirma con easeOut.
  Curve _curva = Curves.linear;

  /// 1.41 (pieza 9a): arrastre absoluto — dónde agarró el
  /// dedo y con qué progreso, para que el pulgar lo siga
  /// 1:1; y si la háptica del 70 % ya sonó en ESTE
  /// arrastre (con histéresis: se rearma bajo el 60 %).
  double _inicioDx = 0;
  double _inicioProgreso = 0;
  bool _aviso70 = false;

  /// El recorrido útil en píxeles, medido en el build: lo
  /// consume el manejador del arrastre absoluto.
  double _recorridoPx = 1;

  /// 1.42 (G142): SUELO del flick — el gesto rápido solo
  /// confirma si el pulgar ya PASÓ el 40 % del carril.
  /// Reconcilia el hallazgo N141-06-04 con la decisión de
  /// diseño de la pieza 9a (G41_SUELTAS §P9a): el flick
  /// sigue existiendo (no se retira el gesto), pero su
  /// suelo sube del 25 % al 40 %. Medido en la
  /// adjudicación (ADJ_N141-06 §N141-06-04): en un
  /// diálogo de dinero a 360 dp el carril mide 232 dp y
  /// el recorrido útil 176 px, así que el 40 % son
  /// ~70 px — el suelo absoluto que la propia
  /// adjudicación sugería como vía de endurecimiento —
  /// frente a los ~44 px del 25 % anterior, que un
  /// flick de 55 dp a 700 px/s ya cruzaba (0,31 del
  /// carril) y confirmaba dinero. Estricto (`>`): soltar
  /// JUSTO en el suelo NO confirma; hay que pasarlo.
  /// El umbral de velocidad (600 px/s) NO cambia: sigue
  /// siendo lo que impide que un arrastre cuidadoso que
  /// se suelta a mitad confirme sin querer. El arrastre
  /// lento sigue exigiendo el 92 % de siempre.
  static const _sueloFlick = 0.40;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      // 1.50 (A7e-18): guarda mounted — un tick que llega
      // tras el dispose no toca un State muerto.
      if (!mounted) return;
      setState(() {
        _progreso = _animDesde +
            (_animHasta - _animDesde) * _curva.transform(_anim.value);
      });
    });
    _anim.addStatusListener((s) {
      if (!mounted) return;
      if (s == AnimationStatus.completed && _confirmarAlLlegar) {
        _confirmarAlLlegar = false;
        _confirmar();
      }
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _animarA(double destino,
      {bool confirmar = false, bool rebote = false}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _progreso = destino;
      if (confirmar) {
        _confirmar();
      } else {
        setState(() {});
      }
      return;
    }
    _animDesde = _progreso;
    _animHasta = destino;
    _confirmarAlLlegar = confirmar;
    // 1.41 (pieza 9a): el rebote al soltar antes del
    // umbral es elástico y un poco más largo que el token
    // corto; la llegada que confirma, corta y easeOut.
    // 1.45 (F-09): duración y curvas salen de los
    // tokens de la casa (antes, 450 ms y las curvas
    // escritas a mano en la primitiva).
    _anim.duration = rebote
        ? AppMovimiento.reboteDeslizar
        : AppMovimiento.corta;
    _curva = rebote
        ? AppMovimiento.curvaElastica
        : (confirmar ? AppMovimiento.curva : Curves.linear);
    _anim.forward(from: 0);
  }

  void _confirmar() {
    // 1.50 (A7e-18): guarda mounted al inicio, como en los
    // listeners de la animación.
    if (!mounted) return;
    if (_confirmando || _exitoMostrado) return;
    // 1.48 (F2S-05): el gesto completo pone el estado
    // «confirmando» — SIN ✓ y SIN háptica de éxito — y
    // llama a la operación. El éxito se muestra solo
    // cuando la operación existe: al volver de
    // onConfirmar (vía histórica) o cuando el padre
    // pone la prop [DeslizarConfirmar.exito] en true.
    setState(() {
      _progreso = 1;
      _confirmando = true;
    });
    widget.onConfirmar();
    // 1.50 A7e-14: en modo soloConsentimiento el gesto no
    // afirma ningún éxito (no hay operación en esta hoja).
    if (widget.exito == null && !widget.soloConsentimiento && mounted) {
      setState(() => _exitoMostrado = true);
      Tacto.exito();
    }
  }

  /// 1.32 (Corte B, H-CB-2 — Argón): si la hoja ABORTA tras
  /// la confirmación (la guarda de reverificación D2-04 de
  /// Liquidar Arqueo pide revisar la cifra, o el intento
  /// lanzó) el padre deshabilita y luego REHABILITA el
  /// control sin cerrar la hoja: el carril debe nacer de
  /// nuevo. Sin esto quedaba clavado al final con el rótulo
  /// de «confirmando» y ningún arrastre volvía a confirmar.
  /// Cambiar el texto (p. ej. la hoja cambia de modo) tras
  /// confirmar también reinicia: aquella confirmación era
  /// para OTRO rótulo.
  @override
  void didUpdateWidget(DeslizarConfirmar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!oldWidget.habilitado && widget.habilitado) ||
        oldWidget.texto != widget.texto) {
      _anim.stop();
      _confirmando = false;
      _exitoMostrado = false;
      _progreso = 0;
    }
    // 1.48 (F2S-05): la prop de éxito controlada manda —
    // true tras confirmar muestra el ✓ (y su háptica)
    // por primera vez; false tras confirmar rearma el
    // carril (la operación no existió).
    if (widget.exito == true && _confirmando && !_exitoMostrado) {
      _exitoMostrado = true;
      Tacto.exito();
    } else if (widget.exito == false && _confirmando) {
      _anim.stop();
      _confirmando = false;
      _exitoMostrado = false;
      _progreso = 0;
    }
    // 1.36 H-C1 (136-357): al pasar a DESHABILITADO el
    // progreso parcial también se reinicia (antes quedaba
    // pintado a medias tras el control apagado) y una
    // llegada animada en curso ya no confirma en apagado.
    if (oldWidget.habilitado && !widget.habilitado) {
      _anim.stop();
      _confirmarAlLlegar = false;
      _progreso = 0;
    }
  }

  /// 1.41 (pieza 9c): la llave del carril para MEDIR su
  /// ancho tras el frame (ver el build).
  final _claveMedida = GlobalKey();
  // 1.49 (A7e-04): una sola medición post-frame programada.
  bool _medicionProgramada = false;
  double? _anchoCarril;

  /// El alto del carril (la medida de siempre).
  static const _altoCarril = 56.0;

  void _medir() {
    final rb =
        _claveMedida.currentContext?.findRenderObject() as RenderBox?;
    final w = (rb != null && rb.hasSize) ? rb.size.width : null;
    if (w != null && mounted) {
      // El recorrido se actualiza AQUÍ, no solo en el
      // build: un arrastre que empieza antes del siguiente
      // frame (el caso de los tests y de un dedo rápido)
      // ya calcula con la medida exacta.
      _recorridoPx = (w - _altoCarril).clamp(1.0, double.infinity);
      if (w != _anchoCarril) {
        setState(() => _anchoCarril = w);
      }
    }
  }

  /// 1.49 (A7e-10): el build de _DeslizarConfirmarState
  /// (~240 líneas) partido en sus tres piezas pintadas —
  /// extracción mecánica, misma pintura y mismos gestos.
  Widget _rellenoCarril(double alto) {
    return       Positioned.fill(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(alto / 2),
          child: Transform(
            alignment: Alignment.centerLeft,
            transform: Matrix4.identity()
              ..scaleByDouble(
                  _progreso.clamp(0.0, 1.0), 1, 1, 1),
            child: ColoredBox(
              color: AppColores.naranja.withValues(
                  alpha: _exitoMostrado ? 0.9 : 0.35),
            ),
          ),
        ),
      );
  }

  Widget _rotuloCarril() {
    return     Center(
      // 1.37 (137-06 · G-13): el rótulo va acotado —
      // una línea, encogido si no cabe. Sin acotar,
      // un texto largo o la escala grande del
      // sistema desbordaba el carril de 56 dp.
      // 1.41 (pieza 9a): el rótulo se funde con el
      // avance (opacidad) para que el relleno
      // respire; confirmado vuelve a pleno con su
      // texto de «confirmando».
      child: Opacity(
        // 1.48 (F2S-05): el rótulo ya NO se funde
        // a invisible en el tramo crítico (antes
        // desaparecía desde ~67 % del arrastre,
        // cuando el gesto exige ~92 %): conserva
        // un suelo legible de 0,4 y vuelve a pleno
        // al entrar en «confirmando».
        opacity: (_confirmando || _exitoMostrado)
            ? 1
            : (1 - _progreso * 0.6).clamp(0.4, 1.0),
        child: Padding(
          // 1.50 (B6a-04): el rótulo RESERVA la zona del
          // pulgar (56 + sm) — antes se centraba sobre
          // TODO el carril y el pulgar lo pisaba al
          // arrancar. El suelo de opacidad 0,4 de F2S-05
          // no se toca: no era un descuido.
          padding: const EdgeInsets.only(
              left: _altoCarril + AppEspacio.sm,
              right: AppEspacio.md),
          // 1.48 (F2S-05): sin FittedBox scaleDown
          // — el rótulo no se encoge con la fuente
          // grande; si no cabe, elide al final.
          child: Text(
            (_confirmando || _exitoMostrado)
                ? widget.textoConfirmando
                : widget.texto,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            // 1.50 (B6a-04): el rótulo sube un escalón
            // (etiqueta → subtitulo).
            style: AppTexto.subtitulo.copyWith(
              fontWeight: FontWeight.w700,
              color: widget.habilitado
                  ? null
                  : AppColores.textoSecundario(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pulgarCarril(double alto, double recorrido) {
    return     Positioned(
      left: 0,
      top: 0,
      bottom: 0,
      child: Transform.translate(
        offset:
            Offset(_progreso.clamp(0.0, 1.0) * recorrido, 0),
        child: GestureDetector(
          key: const ValueKey('deslizar-pulgar'),
          // 1.50 (B10a-02): el agarre ya no exige acertar
          // el círculo exacto de 56 — la zona de gesto se
          // ensancha 24 dp a la derecha del pulgar (opaca,
          // para que el hueco transparente también agarre)
          // y el círculo queda alineado a la izquierda de
          // esa zona: se pinta donde siempre, se agarra
          // con margen.
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart:
              widget.habilitado && !_confirmando && !_exitoMostrado
                  ? (d) {
                      _anim.stop();
                      // La medida exacta antes
                      // de anclar el arrastre
                      // absoluto (pieza 9c).
                      _medir();
                      _inicioDx = d.globalPosition.dx;
                      _inicioProgreso = _progreso;
                      _aviso70 = _progreso >= 0.7;
                    }
                  : null,
          onHorizontalDragUpdate:
              widget.habilitado && !_confirmando && !_exitoMostrado
                  ? (d) {
                      // 1.41 (pieza 9a): posición
                      // ABSOLUTA del arrastre — el
                      // pulgar va exactamente donde
                      // va el dedo (1:1), no por
                      // suma de deltas.
                      final nuevo = (_inicioProgreso +
                              (d.globalPosition.dx -
                                      _inicioDx) /
                                  _recorridoPx)
                          .clamp(0.0, 1.0);
                      // Háptica suave al cruzar el
                      // ~70 % (una vez por pasada;
                      // se rearma bajo el 60 %).
                      if (nuevo >= 0.7 && !_aviso70) {
                        _aviso70 = true;
                        // 1.48 (F2S-05): al
                        // cruzar el umbral suena
                        // la háptica de
                        // CONFIRMACIÓN, la del
                        // gesto deliberado.
                        Tacto.confirmacion();
                      } else if (nuevo < 0.6) {
                        _aviso70 = false;
                      }
                      setState(() => _progreso = nuevo);
                    }
                  : null,
          onHorizontalDragEnd:
              widget.habilitado && !_confirmando && !_exitoMostrado
                  ? (d) {
                      // 1.36 H-B1 (136-359): llegada
                      // y retroceso animados.
                      // 1.41 (pieza 9a): un flick
                      // rápido hacia el final con un
                      // cuarto del carril recorrido
                      // también confirma (600 px/s:
                      // un arrastre cuidadoso que se
                      // suelta a mitad no llega); soltar
                      // antes del umbral rebota con
                      // la elástica.
                      // 1.42 (G142): el suelo del
                      // flick sube al 40 % del
                      // carril (ver `_sueloFlick`):
                      // un gesto rápido que no pasa
                      // el suelo NO confirma, por
                      // rápido que sea.
                      final velocidad =
                          d.primaryVelocity ?? 0;
                      if (_progreso >= 0.92 ||
                          (velocidad > 600 &&
                              _progreso > _sueloFlick)) {
                        _animarA(1, confirmar: true);
                      } else {
                        _animarA(0, rebote: true);
                      }
                    }
                  : null,
          // 1.50 (A7e-18): un gesto CANCELADO (el sistema
          // lo interrumpe: llamada, gesto del SO, scroll
          // padre) ya no deja el pulgar clavado a mitad —
          // rebota al inicio como al soltar antes del
          // umbral, y jamás confirma.
          onHorizontalDragCancel:
              widget.habilitado && !_confirmando && !_exitoMostrado
                  ? () => _animarA(0, rebote: true)
                  : null,
          child: SizedBox(
            width: alto + 24,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
            width: alto,
            height: alto,
            decoration: BoxDecoration(
              // 1.48 (F2S-07): deshabilitado, el
              // pulgar también se atenúa — antes
              // quedaba en naranja pleno con el
              // carril apagado.
              color: widget.habilitado
                  ? AppColores.naranja
                  : AppColores.naranja
                      .withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            child: _exitoMostrado
                ? const Icon(Icons.check_rounded,
                    color: AppColores.sobreMarca, size: 30)
                : _confirmando
                    // Confirmando ≠ éxito: el pulgar
                    // muestra espera, no el ✓.
                    ? const SizedBox(
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: AppColores.sobreMarca,
                        ),
                      )
                    : const Icon(
                        Icons.chevron_right_rounded,
                        color: AppColores.sobreMarca,
                        size: 30),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const alto = _altoCarril;
    // 1.41 (pieza 9c): el carril ya NO se mide con un
    // LayoutBuilder. Un LayoutBuilder no puede responder
    // dimensiones intrínsecas, y el AlertDialog de la casa
    // las pregunta: el deslizador no podía vivir dentro
    // de un diálogo (la nota vieja de la ficha lo
    // documentaba y la pieza 9c lo sufrió en los diálogos
    // de recogida). Ahora el ancho se mide tras el frame
    // con la llave (el patrón de ScrollHorizontalConPista)
    // y se vuelve a medir al empezar cada arrastre; el
    // primer frame estima con el ancho de la pantalla.
    // 1.49 (A7e-04): la medición tras el frame se
    // programa UNA vez por ciclo — antes cada rebuild
    // apilaba otro callback idéntico.
    if (!_medicionProgramada) {
      _medicionProgramada = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _medicionProgramada = false;
        _medir();
      });
    }
    final ancho =
        _anchoCarril ?? (MediaQuery.sizeOf(context).width - 32);
    final recorrido = (ancho - alto).clamp(1.0, double.infinity);
    _recorridoPx = recorrido;
    // 1.36 H-B1 (136-355): quien no puede arrastrar
    // (lector de pantalla) confirma con la acción
    // semántica equivalente.
    return SizedBox(
      key: _claveMedida,
      height: alto,
      child: Semantics(
          // 1.50 (B10a-02): el carril se ANUNCIA como lo
          // que es — un botón con estado habilitado — no
          // solo una acción personalizada suelta: quien
          // navega por semántica oye «Confirmar» como
          // botón y sabe si está apagado.
          button: true,
          enabled: widget.habilitado,
          customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
            const CustomSemanticsAction(label: 'Confirmar'): () {
              if (widget.habilitado && !_confirmando && !_exitoMostrado) _confirmar();
            },
          },
          child: Container(
          key: const ValueKey('deslizar-carril'),
          height: alto,
          decoration: BoxDecoration(
            color: widget.habilitado
                ? AppColores.naranja.withValues(alpha: 0.16)
                : Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(alto / 2),
            // 1.36 H-B1 (136-356): deshabilitado atenúa
            // también el borde, no solo el fondo.
            border: Border.all(
                color: widget.habilitado
                    ? AppColores.naranja
                    : AppColores.naranja.withValues(alpha: 0.35)),
          ),
          child: Stack(
            children: [
              // 1.41 (pieza 9a): el relleno progresivo —
              // naranja que crece tras el pulgar con un
              // Transform.scaleX (sin layout: 60 fps). Al
              // confirmar se asienta casi pleno: la barra
              // ya es su estado de éxito.
              if (widget.habilitado) _rellenoCarril(alto),
              _rotuloCarril(),
              _pulgarCarril(alto, recorrido),
            ],
          ),
          ),
        ),
    );
  }
}

/// 1.41 (pieza 9b): el significado de un sello de
/// veredicto. UN color por significado en TODA la app —
/// es la ley que Jc fijó al ver el «EN COLA» del Arqueo:
/// naranja = pendiente / en tránsito · verde = confirmado
/// / pagado · rojo = problema / vencido · dorado = SOLO
/// Cuenta a la Casa y logros.
enum SignificadoSello { pendiente, confirmado, problema, dorado }

/// 1.41 (pieza 9b): el MOLDE del sello de veredicto —
/// inclinado (−0,18 rad), borde y texto en el color de su
/// significado, tipografía metadato en negrita. Nace del
/// sello «EN COLA» hecho a mano en el Arqueo (que Jc
/// elogió en campo) para que cualquier pantalla estampe
/// su veredicto con la misma forma y el mismo color, en
/// vez de reinventarlo.
///
/// REGLA DURA: el sello siempre dice la verdad. Solo se
/// estampa el estado que el sistema puede afirmar: nada
/// de «VERIFICADA» donde el staff no validó, nada de
/// «PAGADO» sin pago confirmado, nada de dorado fuera de
/// Casa y logros.
class SelloVeredicto extends StatelessWidget {
  /// El texto del sello, tal cual («EN COLA», «PAGADO»…);
  /// se pinta en mayúsculas.
  final String texto;
  final SignificadoSello significado;

  /// Con entrada animada (escala 1,5→1 + fundido, la del
  /// sello original del Arqueo); con reducir-movimiento
  /// del sistema, nace quieto.
  final bool animado;

  /// Escala tipográfica del sello (1 = el tamaño del
  /// Arqueo).
  final double escala;

  const SelloVeredicto({
    super.key,
    required this.texto,
    required this.significado,
    this.animado = false,
    this.escala = 1,
  });

  /// El color del significado. El dorado es el de la
  /// casa: en tema oscuro, el #D9A441 fijado para Casa
  /// por la auditoría de la ficha; en claro, casaMarco
  /// (#B8860B), que es el que se lee sobre fondo claro.
  Color colorEn(BuildContext context) {
    // 1.45 (F-12): los significados de estado eligen la
    // variante por brillo, como ya hacía el dorado —
    // hasta la 1.44 devolvían SIEMPRE la variante
    // *Oscuro (pensada para leerse sobre papel claro) y
    // sobre el grafito del tema oscuro el sello quedaba
    // por debajo de AA.
    final oscuro =
        Theme.of(context).brightness == Brightness.dark;
    switch (significado) {
      case SignificadoSello.pendiente:
        return oscuro ? AppColores.alerta : AppColores.alertaOscuro;
      case SignificadoSello.confirmado:
        return oscuro ? AppColores.exito : AppColores.exitoOscuro;
      case SignificadoSello.problema:
        return oscuro ? AppColores.error : AppColores.errorOscuro;
      case SignificadoSello.dorado:
        return oscuro ? AppColores.casaDorado : AppColores.casaMarco;
    }
  }

  Widget _sello(BuildContext context) {
    final color = colorEn(context);
    return Transform.rotate(
      angle: -0.18,
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: 8 * escala, vertical: 3 * escala),
        decoration: BoxDecoration(
          // 1.48 (F2S-07): el borde ESCALA con el sello
          // (era 1,6 fijo a cualquier escala).
          border: Border.all(color: color, width: 1.6 * escala),
          borderRadius: BorderRadius.circular(AppRadio.sm),
        ),
        child: Text(
          texto.toUpperCase(),
          // 1.50 (B6a-09): el sello es UNA línea con
          // elipsis — un veredicto largo no puede crecer
          // el sello ni desbordar su fila rotada.
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTexto.metadato.copyWith(
            color: color,
            // 1.41 (integración): bold (w700) — los pesos
            // de la UI están cerrados (136-315) y Barlow ni
            // siquiera trae un w800 real.
            fontWeight: FontWeight.bold,
            letterSpacing: 1.2,
            fontSize: (AppTexto.metadato.fontSize ?? 12) * escala,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!animado || MediaQuery.disableAnimationsOf(context)) {
      return _sello(context);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: AppMovimiento.larga,
      // 1.45 (F-09): la entrada corría con la duración
      // del token pero SIN curva (lineal); la de la
      // casa es la suave.
      curve: AppMovimiento.curvaSuave,
      builder: (ctx, t, _) => Opacity(
        opacity: t,
        child: Transform.scale(scale: 1.5 - 0.5 * t, child: _sello(ctx)),
      ),
    );
  }
}

/// 1.32 (Oleada 2 Fase 2): HOJA DE IMPORTE con el pad del
/// mostrador — la puerta ÚNICA para teclear dinero sin el
/// teclado del sistema en los flujos que viven dentro de
/// otros diálogos o formularios (precio de suplemento, gasto,
/// adelanto, cobro personalizado, editar pago, entregado del
/// arqueo, compra). Muestra el importe en grande, los
/// atajos opcionales (los importes rápidos del plano:
/// 200/600/1200/1500/2000/2500 en los cobros) y el
/// [PadNumerico]; devuelve el texto compuesto o null si se
/// cancela. La validación del importe sigue siendo la de
/// cada flujo: la hoja solo captura.
Future<String?> mostrarHojaMontoPad(
  BuildContext context, {
  required String titulo,
  required String valorInicial,
  String? sufijo,
  bool decimales = true,
  List<({String etiqueta, String valor})>? rapidos,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _HojaMontoPad(
      titulo: titulo,
      valorInicial: valorInicial,
      sufijo: sufijo,
      decimales: decimales,
      rapidos: rapidos,
    ),
  );
}

/// 1.48 (F2S-10): agrupación de miles SOLO para MOSTRAR
/// un importe del pad — el valor que viaja sigue siendo
/// el tecleado, sin agrupar (el tecleo en campo conserva
/// su gramática vigente: el punto es a la vez separador
/// de miles y decimal en la casa, y agrupar tecleando
/// sería ambiguo contra parseMonedaMiles). Agrupa la
/// parte entera con «.» y conserva la parte decimal tal
/// cual se escribió.
String agruparImportePad(String valor) {
  if (valor.isEmpty) return valor;
  var entero = valor;
  var resto = '';
  final iPunto = valor.indexOf('.');
  final iComa = valor.indexOf(',');
  final i = iPunto >= 0 ? iPunto : iComa;
  if (i >= 0) {
    entero = valor.substring(0, i);
    resto = valor.substring(i);
  }
  if (entero.length <= 3) return valor;
  final buf = StringBuffer();
  for (var k = 0; k < entero.length; k++) {
    if (k > 0 && (entero.length - k) % 3 == 0) buf.write('.');
    buf.write(entero[k]);
  }
  return '$buf$resto';
}

class _HojaMontoPad extends StatefulWidget {
  final String titulo;
  final String valorInicial;
  final String? sufijo;
  final bool decimales;
  final List<({String etiqueta, String valor})>? rapidos;

  const _HojaMontoPad({
    required this.titulo,
    required this.valorInicial,
    this.sufijo,
    this.decimales = true,
    this.rapidos,
  });

  @override
  State<_HojaMontoPad> createState() => _HojaMontoPadState();
}

class _HojaMontoPadState extends State<_HojaMontoPad> {
  late String _valor = widget.valorInicial;

  // 1.49 (A7e-15): la salida de la hoja es de UN solo
  // disparo — un doble toque rápido en Aceptar/Cancelar
  // no puede hacer dos pop (el segundo caería sobre la
  // ruta de debajo).
  bool _yaSalio = false;

  void _salir([String? valor]) {
    if (_yaSalio) return;
    _yaSalio = true;
    Navigator.pop(context, valor);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: AppEspacio.lg,
        right: AppEspacio.lg,
        top: AppEspacio.sm,
        // 1.49 (A7e-06): solo el aspecto viewInsets —
        // el subárbol ya no se reconstruye con cualquier
        // cambio de MediaQuery (el patrón de la casa:
        // AppMovimiento.resuelta usa viewInsetsOf).
        bottom: MediaQuery.viewInsetsOf(context).bottom +
            AppEspacio.lg,
      ),
      // 1.36 H-C1 (136-353): la columna va en scroll — con
      // el teclado abierto en una pantalla corta la hoja ya
      // no desborda por abajo.
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1.50 (B6a-10): la hoja titula en titulo, como
          // su hermana confirmarDeslizando (dos hojas de
          // dinero hermanas, una sola escala de título).
          Text(widget.titulo, style: AppTexto.titulo),
          const SizedBox(height: AppEspacio.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              border: Border.all(color: AppColores.borde(context)),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            // 1.36 H-C1 (136-353): un importe muy largo se
            // acota encogiendo (FittedBox), no envolviendo.
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  // 1.48 (F2S-10): el vacío NO pinta un
                  // «0» que nadie escribió (la hoja
                  // devolvía ese 0 como importe) — pinta
                  // «—»; y el importe se muestra AGRUPADO
                  // por miles (el valor que viaja sigue
                  // sin agrupar).
                  _valor.isEmpty ? '—' : agruparImportePad(_valor),
                  maxLines: 1,
                  style: AppTexto.display.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: _valor.isEmpty
                        ? AppColores.textoSecundario(context)
                        : null,
                  ),
                  textAlign: TextAlign.end,
                ),
              ),
            ),
          ),
          if (widget.sufijo != null) ...[
            // 1.50 (B6a-06): aire vertical entre el
            // contenedor del importe y su sufijo (antes
            // pegado, sin SizedBox).
            const SizedBox(height: AppEspacio.xs),
            Align(
              alignment: Alignment.centerRight,
              child: Text(widget.sufijo!,
                  style: AppTexto.metadato),
            ),
          ],
          if (widget.rapidos != null && widget.rapidos!.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              spacing: AppEspacio.sm,
              // 1.48 (F2S-07): separación también entre
              // filas del Wrap (faltaba runSpacing).
              runSpacing: AppEspacio.sm,
              children: [
                for (final r in widget.rapidos!)
                  ChoiceChip(
                    // 1.48 (F2S-06): objetivo táctil con
                    // relleno — el chip de hoja garantiza
                    // sus 48 dp, no hereda el del tema.
                    materialTapTargetSize:
                        MaterialTapTargetSize.padded,
                    // 1.50 (B6a-06): los rápidos llevan
                    // estilo propio, con tabulares.
                    label: Text(r.etiqueta,
                        style: AppTexto.conTabulares(
                            AppTexto.etiqueta)),
                    // 1.48 (F2S-07): el rápido elegido se
                    // MARCA como seleccionado (antes no
                    // quedaba rastro tras pulsarlo).
                    selected: _valor == r.valor,
                    // 1.36 H-B1 (136-324): elegir un importe
                    // rápido se siente, como todo segmento/chip.
                    onSelected: (_) {
                      Tacto.seleccion();
                      setState(() => _valor = r.valor);
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppEspacio.sm),
          PadNumerico(
            valor: _valor,
            decimales: widget.decimales,
            onCambia: (v) => setState(() => _valor = v),
          ),
          const SizedBox(height: AppEspacio.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _salir(),
                  // 1.50 (B10a-03): los botones de la hoja
                  // llevaban la receta pelada del tema; la
                  // de la casa (la de BotonSecundario,
                  // B5b-01) se escribe aquí — borde 1,5,
                  // radio md y suelo 64×48 — porque la
                  // primitiva no puede importar
                  // componentes.dart sin ciclo.
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                        color: AppColores.borde(context), width: 1.5),
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppRadio.md)),
                    minimumSize: const Size(64, 48),
                  ),
                  child: const Text('Cancelar'),
                ),
              ),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: FilledButton(
                  // 1.48 (F2S-10): con el importe vacío,
                  // Aceptar está deshabilitado — antes
                  // devolvía '' y el llamador lo leía
                  // como un importe válido.
                  onPressed:
                      _valor.isEmpty ? null : () => _salir(_valor),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppRadio.md)),
                    minimumSize: const Size(64, 48),
                  ),
                  child: const Text('Aceptar'),
                ),
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }
}

/// Campo de importe SIN teclado: se ve como un campo de la
/// casa (misma decoración que CampoTexto) y al tocarlo abre
/// [mostrarHojaMontoPad]. El llamador guarda el texto
/// devuelto en su controlador de siempre y repinta; todas
/// las validaciones del flujo quedan donde estaban.
class CampoMontoPad extends StatelessWidget {
  final String etiqueta;
  final String valor;
  final String? sufijo;
  final IconData? icono;
  final VoidCallback onTap;

  const CampoMontoPad({
    super.key,
    required this.etiqueta,
    required this.valor,
    this.sufijo,
    this.icono,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B1 (136-360): tinta y semántica de botón, como
    // el resto de campos tocables de la casa (antes era un
    // GestureDetector mudo, sin ripple ni anuncio).
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: Semantics(
          button: true,
          label: etiqueta,
          child: InputDecorator(
        isEmpty: valor.isEmpty,
        decoration: InputDecoration(
          labelText: etiqueta,
          suffixText: sufijo,
          // 1.50 (B6a-05): el sufijo lleva estilo propio
          // (secundario), no el heredado del tema.
          suffixStyle: AppTexto.secundario
              .copyWith(color: AppColores.textoSecundario(context)),
          prefixIcon: icono != null ? Icon(icono) : null,
          suffixIcon: const Icon(Icons.dialpad_rounded, size: 20),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
            borderSide: BorderSide(color: AppColores.borde(context)),
          ),
          filled: true,
          fillColor: AppColores.superficie(context),
          contentPadding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.md),
        ),
        child: Text(
          // 1.48 (F2S-10): el importe se muestra agrupado
          // por miles, como en la hoja.
          valor.isEmpty
              ? 'Toca para escribir el importe'
              : agruparImportePad(valor),
          // 1.50 (B6a-05): la frase del campo va a UNA
          // línea con elipsis (antes sin maxLines).
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          // 1.36 H-B1 (136-361): con valor, el importe se
          // pinta con la cifra de la casa (metrica tabular);
          // el marcador vacío sigue en cuerpo secundario.
          style: valor.isEmpty
              ? AppTexto.cuerpo.copyWith(
                  color: AppColores.textoSecundario(context))
              : AppTexto.conTabulares(AppTexto.metrica),
        ),
          ),
        ),
      ),
    );
  }
}

/// Confirmación de dinero crítico por DESLIZAMIENTO (la
/// hermana de DialogoApp.confirmar para los cierres y
/// anulaciones del plano transversal): el mensaje se lee y
/// la confirmación exige arrastrar el pulgar — un toque
/// accidental no cierra una caja ni anula un pago. Devuelve
/// true SOLO si se deslizó hasta el final.
///
/// Es una HOJA modal, no un AlertDialog, a propósito:
/// DeslizarConfirmar se mide tras el frame con su llave
/// (desde la pieza 9c ya NO usa LayoutBuilder, que no
/// respondía dimensiones intrínsecas y el AlertDialog las
/// pide al medir título/contenido); en la hoja el carril
/// ya vive probado desde la Fase 1.
/// (1.48, F2S-05: este comentario afirmaba lo contrario
/// — documentación interna contradictoria corregida al
/// tocar la primitiva.)
Future<bool> confirmarDeslizando(
  BuildContext context, {
  required String titulo,
  required String mensaje,
  required String textoDeslizar,
  String textoConfirmando = 'Un momento…',
  IconData icono = Icons.help_outline_rounded,
}) async {
  // 1.49 (A7e-15): la salida de la hoja es de UN solo
  // disparo (ver _HojaMontoPad): ni el deslizamiento ni
  // Cancelar pueden hacer dos pop.
  var yaSalio = false;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      void salir(bool v) {
        if (yaSalio) return;
        yaSalio = true;
        Navigator.pop(ctx, v);
      }

      return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.lg),
      // 1.48 (F2S-07): las hojas hermanas de dinero
      // comparten patrón — esta también va en scroll
      // (la de monto ya lo hacía) y su «Cancelar» es el
      // mismo OutlinedButton de la hoja de monto, no un
      // TextButton suelto alineado.
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icono, color: AppColores.textoSecundario(ctx)),
              const SizedBox(width: AppEspacio.sm),
              Expanded(child: Text(titulo, style: AppTexto.titulo)),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          Text(mensaje, style: AppTexto.cuerpo),
          const SizedBox(height: AppEspacio.lg),
          DeslizarConfirmar(
            texto: textoDeslizar,
            textoConfirmando: textoConfirmando,
            habilitado: true,
            // 1.50 A7e-14: el true de esta hoja es SOLO el
            // consentimiento del gesto — la operación la
            // ejecuta (y la confirma) quien llamó.
            soloConsentimiento: true,
            onConfirmar: () => salir(true),
          ),
          const SizedBox(height: AppEspacio.sm),
          // 1.50 (B10a-03): «Cancelar» ya no es un botón
          // estrecho arrinconado a la derecha con la receta
          // pelada del tema: va a lo ancho, con la receta
          // de la casa (borde 1,5, radio md, suelo 64×48),
          // como su hermana la hoja de monto.
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => salir(false),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                    color: AppColores.borde(ctx), width: 1.5),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadio.md)),
                minimumSize: const Size(64, 48),
              ),
              child: const Text('Cancelar'),
            ),
          ),
        ],
        ),
      ),
      );
    },
  );
  return ok == true;
}


/// 1.32 (integración, RD-8): scroll horizontal CON PISTA —
/// envuelve una fila desplazable (los segmentos de los
/// Pilares 2 y 4) con un degradado en el borde hacia el
/// que aún hay contenido. Sin la pista, con la fuente al
/// 130–200 % el último segmento quedaba fuera de pantalla
/// y la sección parecía no existir («¿dónde está Avisos
/// WhatsApp?»). El degradado va del color de fondo de la
/// cáscara a transparente, no tapa toques (IgnorePointer)
/// y desaparece al llegar al final (y aparece a la
/// izquierda al avanzar, si se pide con [pistaIzquierda]).
class ScrollHorizontalConPista extends StatefulWidget {
  final Widget child;
  final Color colorFondo;
  final bool pistaIzquierda;

  const ScrollHorizontalConPista({
    super.key,
    required this.child,
    required this.colorFondo,
    this.pistaIzquierda = true,
  });

  @override
  State<ScrollHorizontalConPista> createState() =>
      _ScrollHorizontalConPistaState();
}

class _ScrollHorizontalConPistaState
    extends State<ScrollHorizontalConPista> {
  final ScrollController _ctrl = ScrollController();
  // 1.48 (F2S-07): defecto ÚNICO de las dos pistas —
  // esta nacía en false y su gemela (ScrollPropioConPista)
  // en true; ambas anuncian «hay más» hasta que la
  // primera métrica real corrige.
  bool _hayMasDerecha = true;
  bool _hayMasIzquierda = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_recalcular);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_recalcular);
    _ctrl.dispose();
    super.dispose();
  }

  void _recalcular() {
    if (!_ctrl.hasClients) return;
    final pos = _ctrl.position;
    final derecha = pos.extentAfter > 1;
    final izquierda = pos.extentBefore > 1;
    if (derecha != _hayMasDerecha || izquierda != _hayMasIzquierda) {
      setState(() {
        _hayMasDerecha = derecha;
        _hayMasIzquierda = izquierda;
      });
    }
  }

  // 1.49 (A7e-04): un solo recálculo programado por ciclo.
  bool _recalculoProgramado = false;

  @override
  Widget build(BuildContext context) {
    // Tras el primer frame se sabe si el contenido desborda.
    if (!_recalculoProgramado) {
      _recalculoProgramado = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _recalculoProgramado = false;
        _recalcular();
      });
    }
    return Stack(
      children: [
        SingleChildScrollView(
          controller: _ctrl,
          scrollDirection: Axis.horizontal,
          child: widget.child,
        ),
        _PistaBorde(
          haciaDerecha: true,
          visible: _hayMasDerecha,
          colorFondo: widget.colorFondo,
        ),
        _PistaBorde(
          haciaDerecha: false,
          visible: widget.pistaIzquierda && _hayMasIzquierda,
          colorFondo: widget.colorFondo,
        ),
      ],
    );
  }
}

/// La pista de UN borde: degradado hacia el fondo + chevron
/// encima. Compartida por [ScrollHorizontalConPista] y
/// [ScrollPropioConPista] (1.41 pieza 4 la extrajo de la
/// primera, donde vivía como dos métodos gemelos).
/// 1.36 H-B1 (136-362): la pista se funde, no salta.
/// 1.39 (GC-07): el degradado solo no se percibía en las
/// capturas del banco: el chevron del color de texto
/// secundario SÍ se lee como «hay más hacia aquí».
/// No tapa toques (IgnorePointer).
class _PistaBorde extends StatelessWidget {
  final bool haciaDerecha;
  final bool visible;
  final Color colorFondo;

  const _PistaBorde({
    required this.haciaDerecha,
    required this.visible,
    required this.colorFondo,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      bottom: 0,
      right: haciaDerecha ? 0 : null,
      left: haciaDerecha ? null : 0,
      width: 28,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          // 1.45 (F-10): la pista animaba con la duración
          // en crudo, sin pasar por la resuelta de la
          // casa (con «Reducir movimiento» fundía igual)
          // y sin curva.
          duration:
              AppMovimiento.resuelta(context, AppMovimiento.corta),
          curve: AppMovimiento.curvaSuave,
          child: Stack(
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: haciaDerecha
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      end: haciaDerecha
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      colors: [
                        colorFondo.withValues(alpha: 0),
                        colorFondo,
                      ],
                    ),
                  ),
                ),
              ),
              Center(
                // 1.48 (F2S-07): el chevron lleva RESPALDO
                // (círculo del color de fondo) — sobre el
                // degradado solo, la señal se perdía.
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: colorFondo,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    haciaDerecha
                        ? Icons.chevron_right_rounded
                        : Icons.chevron_left_rounded,
                    size: 20,
                    color: AppColores.textoSecundario(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 1.41 (pieza 4): pista de desborde para un hijo que se
/// desplaza SOLO (una TabBar con isScrollable, que ya trae
/// su propio scroll interno). La gemela
/// [ScrollHorizontalConPista] envuelve al hijo en SU
/// SingleChildScrollView: con una TabBar dentro nacían DOS
/// scrolls horizontales anidados peleando por el gesto — el
/// interno, con la ventana tan ancha como el contenido, no
/// puede moverse y se queda el arrastre; el externo rebota
/// — y la franja de filtros de Listas «rebotaba al inicio
/// al soltar el dedo» (campo de Jc, 2026-11-30). Aquí NO se
/// crea ningún scroll: la pista se alimenta de las
/// ScrollNotification que el propio hijo emite al moverse,
/// y el desplazamiento es únicamente el suyo (se queda
/// donde el dedo lo deja).
class ScrollPropioConPista extends StatefulWidget {
  final Widget child;
  final Color colorFondo;
  final bool pistaIzquierda;

  /// ¿Se anuncia «hay más» a la derecha ANTES de la primera
  /// notificación de scroll? Las franjas que usan esta
  /// pista desbordan por diseño en el teléfono (si no
  /// desbordaran, no necesitarían pista); la primera
  /// notificación corrige el anuncio con la métrica real.
  final bool pistaDerechaInicial;

  const ScrollPropioConPista({
    super.key,
    required this.child,
    required this.colorFondo,
    this.pistaIzquierda = true,
    this.pistaDerechaInicial = true,
  });

  @override
  State<ScrollPropioConPista> createState() =>
      _ScrollPropioConPistaState();
}

class _ScrollPropioConPistaState extends State<ScrollPropioConPista> {
  late bool _hayMasDerecha = widget.pistaDerechaInicial;
  bool _hayMasIzquierda = false;

  /// El recálculo de las pistas desde UNA métrica, sea
  /// cual sea la notificación que la traiga.
  void _recalcularDesde(ScrollMetrics m) {
    final derecha = m.extentAfter > 1;
    final izquierda = m.extentBefore > 1;
    if (derecha != _hayMasDerecha || izquierda != _hayMasIzquierda) {
      setState(() {
        _hayMasDerecha = derecha;
        _hayMasIzquierda = izquierda;
      });
    }
  }

  bool _alDesplazar(ScrollNotification n) {
    _recalcularDesde(n.metrics);
    return false;
  }

  /// N141-06-05: la métrica INICIAL de un scrollable
  /// llega por ScrollMetricsNotification, que NO es una
  /// ScrollNotification: sin escucharla, un contenido
  /// que no desborda (horizontal, tablet) dejaba la
  /// pista derecha pintada para siempre — anunciaba
  /// «hay más» sin nada que desplazar (medido en
  /// ADJ-N141-06: opacidad 1,0 a 1500×800 sin desborde).
  /// Es el equivalente, para esta primitiva sin
  /// controlador propio, del post-frame de su gemela.
  bool _alMedir(ScrollMetricsNotification n) {
    _recalcularDesde(n.metrics);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: _alMedir,
          child: NotificationListener<ScrollNotification>(
            onNotification: _alDesplazar,
            child: widget.child,
          ),
        ),
        _PistaBorde(
          haciaDerecha: true,
          visible: _hayMasDerecha,
          colorFondo: widget.colorFondo,
        ),
        _PistaBorde(
          haciaDerecha: false,
          visible: widget.pistaIzquierda && _hayMasIzquierda,
          colorFondo: widget.colorFondo,
        ),
      ],
    );
  }
}
