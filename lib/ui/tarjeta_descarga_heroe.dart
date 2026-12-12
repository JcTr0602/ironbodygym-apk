// lib/ui/tarjeta_descarga_heroe.dart — PIEZA COMÚN
// §6 del actualizador (ley de paridad): la tarjeta
// héroe de la descarga, variante A «el anillo»
// (elegida por Jc el 2026-12-05; instrucción de
// construcción adjudicada: Fase 3 del anillo).
//
// MÓDULO PORTABLE: este archivo se copia 1:1 a las
// cuatro apps (Gestión la estrena en la 1.47 como
// G147-02; Clientes la construyó en su 1.5; GymCuba
// la recibe en la 0.4.4 y GymCuba Gestión en su 0.2).
// Por eso NO importa tokens, botones ni controladores
// de ninguna app: consume un DTO puro de datos y una
// paleta inyectable, y pinta con la tipografía del
// tema Material que lo hospeda. Solo flutter/material
// y dart:math.
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Los datos de la tarjeta, ya cocinados por la app:
/// textos compuestos, el porcentaje entero honesto
/// (null = indeterminado) y la fila de datos con sus
/// etiquetas. El módulo no calcula nada de negocio.
class DatosTarjetaDescarga {
  const DatosTarjetaDescarga({
    required this.titular,
    required this.pieAnillo,
    this.ruta,
    this.porcentajeEntero,
    this.datos = const [],
    this.lineaEstado,
    this.atenuado = false,
  });

  /// El titular de la fase («Descargando el parche»).
  final String titular;

  /// La ruta del salto con el ahorro, ya compuesta
  /// («Gestión 1.46.0 → 1.47.0 · Te ahorras 100 MB»);
  /// null si la app no la tiene.
  final String? ruta;

  /// El % entero que pinta el anillo: truncado y
  /// acotado por la foto de progreso (sin 100 %
  /// falso). Null = anillo indeterminado (la fase no
  /// tiene fracción propia: comprobando, verificando).
  final int? porcentajeEntero;

  /// El pie dentro del anillo («descargado», «en
  /// pausa», «preparado»).
  final String pieAnillo;

  /// La fila de datos: (etiqueta, valor) — bajado de
  /// total · velocidad · tiempo que queda.
  final List<(String, String)> datos;

  /// Una línea en llano bajo la fila (red estancada,
  /// «todo pasa dentro del teléfono»…); null si no.
  final String? lineaEstado;

  /// La pausa: el anillo se pinta atenuado, fijo en el
  /// % persistido.
  final bool atenuado;
}

/// La paleta que cada app inyecta con SUS tokens: la
/// superficie teñida del héroe, el color del anillo y
/// de la ruta, y los dos textos.
class TemaTarjetaDescarga {
  const TemaTarjetaDescarga({
    required this.superficie,
    required this.anillo,
    required this.texto,
    required this.textoSecundario,
    required this.ruta,
    this.radioBorde = 16,
  });

  final Color superficie;
  final Color anillo;
  final Color texto;
  final Color textoSecundario;
  final Color ruta;

  /// El radio de las esquinas de la tarjeta: lo
  /// inyecta cada app con SU token de radio (en
  /// Gestión, AppRadio.lg) para que el módulo no
  /// lleve literales de la escala de ninguna casa.
  final double radioBorde;
}

/// La tarjeta héroe de la variante A: titular de
/// fase, ruta del salto, el anillo grande con la
/// cifra dentro como único protagonista y, bajo una
/// regla, la fila de datos con etiquetas. Las
/// opciones (Pausar/Cancelar/Reintentar) viven FUERA,
/// en la pantalla de cada app.
class TarjetaDescargaHeroe extends StatelessWidget {
  const TarjetaDescargaHeroe({
    super.key,
    required this.datos,
    required this.tema,
  });

  final DatosTarjetaDescarga datos;
  final TemaTarjetaDescarga tema;

  /// 1.48 (P-GES-93 · B12-P15): los datos que de verdad
  /// existen — una cadena vacía o el comodín «—» cuentan
  /// como AUSENTES y su fila no se pinta (nada de filas
  /// «—» ni «0 B de 0 B» en el héroe).
  List<(String, String)> get _datosVisibles => [
        for (final d in datos.datos)
          if (d.$2.trim().isNotEmpty && d.$2.trim() != '—') d,
      ];

  String? get _rutaVisible =>
      (datos.ruta ?? '').trim().isEmpty ? null : datos.ruta;

  String? get _lineaVisible =>
      (datos.lineaEstado ?? '').trim().isEmpty
          ? null
          : datos.lineaEstado;

  /// 1.48 (P-GES-93 · B12-P15): la lectura semántica
  /// ÚNICA del estado — titular, ruta, cifra y datos en
  /// una sola frase; el subárbol visual va excluido para
  /// que el lector no la oiga dos veces.
  String get _lecturaSemantica {
    final partes = <String>[datos.titular];
    final ruta = _rutaVisible;
    if (ruta != null) partes.add(ruta);
    final pct = datos.porcentajeEntero;
    partes.add(pct == null
        ? datos.pieAnillo
        : '${pct.clamp(0, 100)} % ${datos.pieAnillo}');
    for (final d in _datosVisibles) {
      partes.add('${d.$1}: ${d.$2}');
    }
    final linea = _lineaVisible;
    if (linea != null) partes.add(linea);
    return partes.join('. ');
  }

  @override
  Widget build(BuildContext context) {
    final textoTema = Theme.of(context).textTheme;
    final datosVisibles = _datosVisibles;
    final ruta = _rutaVisible;
    final linea = _lineaVisible;
    return Semantics(
      container: true,
      label: _lecturaSemantica,
      child: ExcludeSemantics(
        child: Container(
      decoration: BoxDecoration(
        color: tema.superficie,
        borderRadius: BorderRadius.circular(tema.radioBorde),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            datos.titular,
            textAlign: TextAlign.center,
            style: textoTema.titleLarge?.copyWith(
              color: tema.texto,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (ruta != null) ...[
            const SizedBox(height: 4),
            Text(
              ruta,
              textAlign: TextAlign.center,
              style: textoTema.bodyMedium?.copyWith(
                color: tema.ruta,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 20),
          Center(
            child: AnilloProgresoActualizacion(
              porcentajeEntero: datos.porcentajeEntero,
              pie: datos.pieAnillo,
              color: tema.anillo,
              colorTexto: tema.texto,
              colorTextoSecundario: tema.textoSecundario,
              atenuado: datos.atenuado,
            ),
          ),
          if (datosVisibles.isNotEmpty) ...[
            const SizedBox(height: 20),
            Divider(height: 1, color: tema.textoSecundario
                .withValues(alpha: 0.25)),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final d in datosVisibles)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          d.$1,
                          textAlign: TextAlign.center,
                          style: textoTema.labelSmall?.copyWith(
                            color: tema.textoSecundario,
                          ),
                        ),
                        const SizedBox(height: 2),
                        // 1.48 (P-GES-93 · B12-P15): el valor
                        // SIN FittedBox — la fila no encoge la
                        // cifra para caber; si no cabe, parte
                        // en dos líneas centradas.
                        Text(
                          d.$2,
                          textAlign: TextAlign.center,
                          style: textoTema.titleSmall?.copyWith(
                            color: tema.texto,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (linea != null) ...[
            const SizedBox(height: 14),
            Text(
              linea,
              textAlign: TextAlign.center,
              style: textoTema.bodyMedium
                  ?.copyWith(color: tema.textoSecundario),
            ),
          ],
        ],
      ),
        ),
      ),
    );
  }
}

/// El anillo de progreso con la cifra dentro. Con
/// porcentaje, arco determinado pintado con
/// CustomPainter (drawArc); sin porcentaje, arco
/// indeterminado que gira. La cifra va con suelo de
/// tamaño (F2G-34): compensa la escala de texto del
/// sistema y nunca baja de 28 px lógicos.
class AnilloProgresoActualizacion extends StatefulWidget {
  const AnilloProgresoActualizacion({
    super.key,
    required this.porcentajeEntero,
    required this.pie,
    required this.color,
    required this.colorTexto,
    required this.colorTextoSecundario,
    this.atenuado = false,
    this.diametro = 168,
  });

  final int? porcentajeEntero;
  final String pie;
  final Color color;
  final Color colorTexto;
  final Color colorTextoSecundario;
  final bool atenuado;
  final double diametro;

  @override
  State<AnilloProgresoActualizacion> createState() =>
      _AnilloProgresoActualizacionState();
}

class _AnilloProgresoActualizacionState
    extends State<AnilloProgresoActualizacion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _giro;

  /// 1.48 (P-GES-93 · B12-P15): «reducir movimiento» del
  /// sistema — con él activo el anillo indeterminado NO
  /// gira (arco fijo), como manda la accesibilidad.
  bool _reducirMovimiento = false;

  /// 1.48 (P-GES-93 · B12-P15): el anillo gira SOLO en
  /// indeterminado vivo — atenuado (pausa) no gira nunca,
  /// y con «reducir movimiento» tampoco.
  bool get _debeGirar =>
      widget.porcentajeEntero == null &&
      !widget.atenuado &&
      !_reducirMovimiento;

  void _sincronizarGiro() {
    if (_debeGirar && !_giro.isAnimating) {
      _giro.repeat();
    } else if (!_debeGirar && _giro.isAnimating) {
      _giro.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    _giro = AnimationController(
      vsync: this,
      // UI-13: el período del giro indeterminado es
      // constante DE LA PIEZA común §6 (el anillo gira
      // igual en las cuatro apps; no es un token de
      // movimiento de la casa anfitriona).
      duration: const Duration(milliseconds: 1400),
    );
    _sincronizarGiro();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducirMovimiento = MediaQuery.disableAnimationsOf(context);
    _sincronizarGiro();
  }

  @override
  void didUpdateWidget(AnilloProgresoActualizacion vieja) {
    super.didUpdateWidget(vieja);
    _sincronizarGiro();
  }

  @override
  void dispose() {
    _giro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.48 (P-GES-93 · B12-P15): el % se ACOTA antes de
    // pintar — ni la cifra ni el arco ni la lectura
    // pueden decir 140 % ni −5 %.
    final pct = widget.porcentajeEntero?.clamp(0, 100);
    final textoTema = Theme.of(context).textTheme;
    final colorArco =
        widget.atenuado ? widget.color.withValues(alpha: 0.55) : widget.color;
    return Semantics(
      label: 'Progreso de la actualización',
      value: pct == null ? 'en curso' : '$pct %',
      child: SizedBox(
        width: widget.diametro,
        height: widget.diametro,
        child: AnimatedBuilder(
          animation: _giro,
          // A4B-03 (1.49): el texto viaja como child
          // cacheado del AnimatedBuilder: el tick del
          // giro solo repinta el arco, no recrea el
          // Center/Column de texto en cada frame.
          builder: (context, hijo) {
            return CustomPaint(
              painter: _PintorAnillo(
                fraccion: pct == null ? null : pct / 100.0,
                rotacion: _giro.value * 2 * math.pi,
                color: colorArco,
                colorFondo: colorArco.withValues(alpha: 0.15),
              ),
              child: hijo,
            );
          },
          child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (pct != null)
                      // F2G-34: la cifra con SUELO de tamaño —
                      // fuera el FittedBox scaleDown que podía
                      // encogerla sin límite con la fuente del
                      // sistema grande. El tamaño compensa la
                      // escala de texto (la cifra se pinta
                      // siempre igual dentro del anillo) y
                      // nunca baja de 28.
                      Text(
                        '$pct %',
                        style: textoTema.displaySmall?.copyWith(
                          fontSize: math.max(
                              28.0,
                              (textoTema.displaySmall?.fontSize ?? 36) /
                                  math.max(
                                      1.0,
                                      MediaQuery.textScalerOf(context)
                                          .scale(1.0))),
                          // F2G-34: en pausa el % se atenúa
                          // COMO el arco (antes solo el arco
                          // bajaba y la cifra quedaba viva).
                          color: widget.atenuado
                              ? widget.colorTexto.withValues(alpha: 0.55)
                              : widget.colorTexto,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [
                            FontFeature.tabularFigures()
                          ],
                        ),
                      ),
                    Text(
                      widget.pie,
                      style: textoTema.labelSmall?.copyWith(
                        color: widget.colorTextoSecundario,
                      ),
                    ),
                  ],
                ),
          ),
        ),
      ),
    );
  }
}

/// El pintor del anillo: fondo completo tenue y arco
/// de progreso desde arriba, con extremos redondos.
/// Indeterminado: un arco de un cuarto que rota con
/// la animación del widget.
class _PintorAnillo extends CustomPainter {
  const _PintorAnillo({
    required this.fraccion,
    required this.rotacion,
    required this.color,
    required this.colorFondo,
  });

  final double? fraccion;
  final double rotacion;
  final Color color;
  final Color colorFondo;

  @override
  void paint(Canvas canvas, Size size) {
    const grosor = 12.0;
    final centro = Offset(size.width / 2, size.height / 2);
    final radio = (math.min(size.width, size.height) - grosor) / 2;
    final fondo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor
      ..color = colorFondo;
    canvas.drawCircle(centro, radio, fondo);
    final arco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor
      ..strokeCap = StrokeCap.round
      ..color = color;
    final rect = Rect.fromCircle(center: centro, radius: radio);
    if (fraccion != null) {
      canvas.drawArc(rect, -math.pi / 2,
          2 * math.pi * fraccion!.clamp(0.0, 1.0), false, arco);
    } else {
      canvas.drawArc(
          rect, -math.pi / 2 + rotacion, math.pi / 2, false, arco);
    }
  }

  @override
  bool shouldRepaint(_PintorAnillo viejo) =>
      fraccion != viejo.fraccion ||
      rotacion != viejo.rotacion ||
      color != viejo.color ||
      colorFondo != viejo.colorFondo;
}
