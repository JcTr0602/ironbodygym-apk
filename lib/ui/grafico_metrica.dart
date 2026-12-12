// lib/ui/grafico_metrica.dart
// 1.25 T109: gráfico de evolución de gama alta para
// Gestión, con el estándar aprobado en Clientes 0.15:
// - Eje X de TIEMPO REAL: la posición horizontal sale
//   de la fecha, no del índice (3 días ya no ocupan lo
//   mismo que 3 meses).
// - Tocar un punto enseña su valor y su fecha en la
//   línea bajo el gráfico, con el punto resaltado.
// - La serie plana se dibuja CENTRADA (rango expandido),
//   no pegada al suelo.
// - Las guías (máx, promedio, mín) van ROTULADAS con su
//   valor a la izquierda.
// Sirve para cualquier métrica de las mediciones (peso,
// cintura, brazo, muslo...), no solo para el peso.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../tiempo.dart';
import 'diseno.dart';
import 'primitivas.dart';

/// Un punto de la serie: fecha (instante) y valor.
class PuntoSerie {
  final DateTime fecha;
  final double valor;
  const PuntoSerie(this.fecha, this.valor);
}

/// 1.48 (F3B-37, PURO): la serie en orden cronológico
/// ascendente, sin tocar la lista recibida.
List<PuntoSerie> serieCronologica(List<PuntoSerie> puntos) =>
    List<PuntoSerie>.from(puntos)
      ..sort((a, b) => a.fecha.compareTo(b.fecha));

/// 1.48 (F3B-37, PURO): el último punto cronológico de
/// la serie — el «último valor» de las tarjetas-resumen
/// y de la cabecera del gráfico — o null si está vacía.
PuntoSerie? ultimoPuntoSerie(List<PuntoSerie> puntos) =>
    puntos.isEmpty ? null : serieCronologica(puntos).last;

/// Posición horizontal 0..1 de cada fecha en el eje de
/// tiempo real. [fechas] deben venir ordenadas. Si todas
/// caen el mismo día no hay tiempo que representar y se
/// reparte por índice; con un solo punto, el centro.
List<double> fraccionesEjeTiempo(List<DateTime> fechas) {
  if (fechas.isEmpty) return const [];
  if (fechas.length == 1) return const [0.5];
  // Yunque R5-M9-5: el día del eje es el día HABANA, el
  // mismo que rotulan las etiquetas (fmtFechaHabana): con
  // los campos crudos, una medición de madrugada UTC se
  // agrupaba por un día distinto del que decía su rótulo.
  // 1.49 (A6d-08): aHabana se calcula UNA vez por fecha
  // (antes tres: anno, mes y dia por separado).
  final dias = [
    for (final f in fechas)
      () {
        final h = aHabana(f);
        return DateTime.utc(h.year, h.month, h.day)
                .millisecondsSinceEpoch ~/
            86400000;
      }(),
  ];
  final span = dias.last - dias.first;
  if (span <= 0) {
    return [for (var i = 0; i < fechas.length; i++) i / (fechas.length - 1)];
  }
  return [for (final d in dias) (d - dias.first) / span];
}

/// El rango visible de la serie: si es plana (máx ==
/// mín), se expande ±1 para dibujarla en el CENTRO en
/// vez de pegada al suelo. Si no es plana, Yunque
/// R5-M9-1: margen del 10 % del rango en cada extremo —
/// sin él, una variación mínima (99,9 → 100,1 kg) llenaba
/// todo el alto y se leía como un cambio enorme.
({double minE, double maxE}) rangoVisibleSerie(double min, double max) {
  if (max == min) return (minE: min - 1, maxE: max + 1);
  final margen = (max - min) * 0.1;
  return (minE: min - margen, maxE: max + margen);
}

/// El índice del punto cuya X (fracción × ancho) queda
/// más cerca del toque [dx]. -1 si no hay puntos.
int indicePuntoCercano(List<double> xs, double dx, double ancho) {
  if (xs.isEmpty || ancho <= 0) return -1;
  var mejor = 0;
  var mejorDist = double.infinity;
  for (var i = 0; i < xs.length; i++) {
    final dist = (xs[i] * ancho - dx).abs();
    if (dist < mejorDist) {
      mejorDist = dist;
      mejor = i;
    }
  }
  return mejor;
}

/// 1.49 (A6c-16): formato de medida con un decimal y coma
/// decimal, ÚNICA definición (antes _fmtMedida en
/// medidas_cliente.dart y _fmt1 en pestana_progreso.dart,
/// idénticas carácter a carácter).
String fmtMedidaUnDecimal(double v) =>
    v.toStringAsFixed(1).replaceAll('.', ',');

class GraficoMetricaGestion extends StatefulWidget {
  final String titulo;
  final String unidad;
  final List<PuntoSerie> puntos;
  final Color color;

  // 1.49 (A6d-18): el campo objetivo SALE del widget y
  // del painter — ningun llamador lo paso nunca (el
  // modelo no guarda un objetivo por metrica, como el
  // propio comentario de la 1.35 declaraba): la banda era
  // codigo inalcanzable. Si el dato existe algun dia, la
  // banda vuelve con su llamador real.
  const GraficoMetricaGestion({
    super.key,
    required this.titulo,
    required this.unidad,
    required this.puntos,
    this.color = AppColores.naranja,
  });

  @override
  State<GraficoMetricaGestion> createState() => _GraficoMetricaGestionState();
}

class _GraficoMetricaGestionState extends State<GraficoMetricaGestion>
    // 1.36 (cierre de Aplica-136): TickerProviderStateMixin —
    // H-C1 (136-397) añadió el segundo controlador (_transSel)
    // sobre el mixin de UN solo ticker de la 1.35 y la suite
    // final cazó la aserción «multiple tickers were created»
    // al finalizar el árbol (hb1_widgets 136-391/399, ui03).
    with TickerProviderStateMixin {
  int? _sel;

  /// 1.35 (UI-03): trazado de entrada de la línea (una
  /// sola vez, al primer pintado; un cambio de datos no
  /// re-anima). Con «reducir movimiento» nace puesta.
  late final AnimationController _trazo = AnimationController(
    vsync: this,
    duration: AppMovimiento.larga,
  );

  /// 1.36 H-C1 (136-397): transición CORTA del punto
  /// seleccionado (radio y guía crecen, no saltan). El
  /// trazo de entrada conserva su token largo (elección
  /// legítima UI-03, fuera de esta fila).
  late final AnimationController _transSel = AnimationController(
    vsync: this,
    duration: AppMovimiento.corta,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.of(context).disableAnimations) {
        _trazo.value = 1;
      } else {
        _trazo.forward();
      }
    });
  }

  @override
  void dispose() {
    _trazo.dispose();
    _transSel.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(GraficoMetricaGestion oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 1.36 H-C1 (136-387): se comparan fecha Y valor — con
    // solo valores, una fecha nueva con el mismo valor
    // dejaba la selección apuntando a otra fecha sin que
    // el widget lo notara.
    if (!listEquals(
        oldWidget.puntos
            .map((p) => (p.fecha, p.valor))
            .toList(),
        widget.puntos.map((p) => (p.fecha, p.valor)).toList())) {
      _sel = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ordenados = serieCronologica(widget.puntos);
    // 1.36 H-B1 (136-391): con UN solo punto no hay línea
    // que trazar, pero el dato existe — se dice con su
    // valor y su fecha en vez de desaparecer en silencio.
    // 1.48 (F3B-37): y lleva la MISMA cabecera de último
    // valor y fecha que el gráfico con 2+ puntos, más su
    // «Datos (1)».
    if (ordenados.length == 1) {
      final p = ordenados.single;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.titulo, style: AppTexto.subtitulo),
              const SizedBox(height: 4),
              Text(
                'Último: ${p.valor.toStringAsFixed(1)} ${widget.unidad}'
                ' · ${fmtFechaHabana(p.fecha)}',
                style: AppTexto.titulo,
              ),
              Text(
                'Una sola medición. '
                'Con la segunda medición aparecerá el gráfico.',
                style: AppTexto.secundario,
              ),
              _datosSerie(ordenados),
            ],
          ),
        ),
      );
    }
    if (ordenados.isEmpty) {
      // F2G-08 (120-17): «no hay» se dice en su sección; la
      // sección no se evapora en silencio.
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Text(
            '${widget.titulo}: sin mediciones todavía.',
            style: AppTexto.secundario,
          ),
        ),
      );
    }
    final valores = ordenados.map((p) => p.valor).toList();
    final max = valores.reduce((a, b) => a > b ? a : b);
    final min = valores.reduce((a, b) => a < b ? a : b);
    final prom = valores.reduce((a, b) => a + b) / valores.length;
    final xs = fraccionesEjeTiempo([for (final p in ordenados) p.fecha]);
    final selValido = _sel != null && _sel! < ordenados.length;

    String fmt(double v) => v.toStringAsFixed(1);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.show_chart_rounded,
                    color: AppColores.textoSecundario(context), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    // F2G-08 (120-23): rótulo en frase y con el
                    // token de la casa, como en Historial.
                    widget.titulo,
                    style: AppTexto.subtitulo.copyWith(
                      color: AppColores.textoSecundario(context),
                    ),
                  ),
                ),
                Text(
                  '${fmt(ordenados.first.valor)} → ${fmt(ordenados.last.valor)} ${widget.unidad}',
                  style: AppTexto.secundario.copyWith(
                      color: widget.color, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            // 1.48 (F3B-37): la cabecera SIEMPRE nombra el
            // último valor con su fecha — sin tocar el
            // gráfico, la lectura principal ya está dicha.
            const SizedBox(height: 4),
            Text(
              'Último: ${fmt(ordenados.last.valor)} ${widget.unidad}'
              ' · ${fmtFechaHabana(ordenados.last.fecha)}',
              style: AppTexto.secundario.copyWith(
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, cons) => Semantics(
                label:
                    'Gráfico de ${widget.titulo}. Toca un punto para ver su valor.',
                child: GestureDetector(
                // F2G-08 (120-19): seleccionar al soltar, no al
                // apoyar el dedo (un scroll vertical no elige punto).
                onTapUp: (d) => _elegir(d.localPosition.dx, cons.maxWidth, xs),
                onHorizontalDragUpdate: (d) =>
                    _elegir(d.localPosition.dx, cons.maxWidth, xs),
                child: SizedBox(
                  height: 180,
                  width: double.infinity,
                  // 1.49 (A6d-09): RepaintBoundary — la
                  // animacion del trazo repinta su capa sin
                  // arrastrar al resto de la tarjeta.
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                    animation:
                        Listenable.merge([_trazo, _transSel]),
                    builder: (context, _) => CustomPaint(
                      painter: _GraficoMetricaGestionPainter(
                        valores: valores,
                        xs: xs,
                        max: max,
                        min: min,
                        prom: prom,
                        color: widget.color,
                        seleccion: selValido ? _sel : null,
                        selFactor: _transSel.value,
                        progreso:
                            AppMovimiento.curvaSuave.transform(_trazo.value),
                      ),
                    ),
                  ),
                ),
                ),
              ),
            ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(fmtFechaHabana(ordenados.first.fecha),
                    style: AppTexto.minuscula.copyWith(
                        color: AppColores.textoSecundario(context))),
                Text(fmtFechaHabana(ordenados.last.fecha),
                    style: AppTexto.minuscula.copyWith(
                        color: AppColores.textoSecundario(context))),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              selValido
                  ? '${fmtFechaHabana(ordenados[_sel!].fecha)} · '
                      '${fmt(ordenados[_sel!].valor)} ${widget.unidad}'
                  // 1.36 H-B1 (136-399): la ayuda dice lo
                  // que el gesto permite de verdad.
                  : 'Toca o arrastra para explorar.',
              style: AppTexto.secundario.copyWith(
                // F2G-08 (120-21): la lectura del punto va en el
                // color de SU serie, no en neutro perdido abajo.
                color: selValido ? widget.color : null,
                fontWeight: selValido ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
            // 1.48 (F3B-37): la capa de lectura sin gráfico.
            _datosSerie(ordenados),
          ],
        ),
      ),
    );
  }

  /// 1.48 (F3B-37): el desplegable «Datos (n)» — fecha y
  /// valor de cada punto en filas legibles, el más
  /// reciente primero. Es la lectura sin gráfico de la
  /// misma serie pintada: ni un punto más, ni uno menos.
  /// 1.49 (A6d-10): las filas nacen SOLO al desplegar
  /// (antes el ExpansionTile montaba una fila por punto
  /// aunque estuviera cerrado).
  Widget _datosSerie(List<PuntoSerie> ordenados) {
    return _DatosSeriePlegable(
      titulo: widget.titulo,
      unidad: widget.unidad,
      ordenados: ordenados,
    );
  }

  void _elegir(double dx, double ancho, List<double> xs) {
    final i = indicePuntoCercano(xs, dx, ancho);
    if (i >= 0 && _sel != i) {
      // 1.36 H-B1 (136-398): cambiar de punto se siente.
      Tacto.seleccion();
      // 1.36 H-C1 (136-397): y se SUAVIZA con el token
      // corto (directo con «reducir movimiento»).
      if (MediaQuery.of(context).disableAnimations) {
        _transSel.value = 1;
      } else {
        _transSel.forward(from: 0);
      }
      setState(() => _sel = i);
    }
  }
}

class _GraficoMetricaGestionPainter extends CustomPainter {
  final List<double> valores;
  final List<double> xs;
  final double max;
  final double min;
  final double prom;
  final Color color;

  final int? seleccion;

  /// 1.36 H-C1 (136-397): factor 0..1 de la transición del
  /// punto seleccionado (radio y guía interpolados).
  final double selFactor;

  /// 1.35 (UI-03): fracción 0..1 del trazado de entrada —
  /// la línea, el área y los puntos solo existen hasta
  /// ese corte horizontal (las guías rotuladas nacen
  /// puestas: son el fondo, no el dato).
  final double progreso;

  _GraficoMetricaGestionPainter({
    required this.valores,
    required this.xs,
    required this.max,
    required this.min,
    required this.prom,
    required this.color,
    this.seleccion,
    this.selFactor = 1,
    this.progreso = 1,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (valores.length < 2) return;
    final plano = max == min;
    final r = rangoVisibleSerie(min, max);
    final rango = r.maxE - r.minE;
    final padY = 24.0;
    final altoUtil = size.height - padY * 2;

    double yDe(double v) => padY + altoUtil * (1 - (v - r.minE) / rango);
    Offset punto(int i) => Offset(xs[i] * size.width, yDe(valores[i]));

    // 1. Guías punteadas ROTULADAS (máx, promedio, mín).
    //    En serie plana coinciden: una sola guía.
    final guiaPaint = Paint()
      ..color = Colors.grey.withValues(alpha: 0.3)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (final (valor, rotulo) in plano
        ? [(prom, 'promedio ${prom.toStringAsFixed(1)}')]
        : [
            (max, 'máx ${max.toStringAsFixed(1)}'),
            (prom, 'promedio ${prom.toStringAsFixed(1)}'),
            (min, 'mín ${min.toStringAsFixed(1)}'),
          ]) {
      final y = yDe(valor);
      _lineaPunteada(canvas, Offset(0, y), Offset(size.width, y), guiaPaint);
      // 1.36 H-C1 (136-392): si este extremo ES el primer
      // punto, su etiqueta (centrada sobre x≈0) pisaría el
      // rótulo de la guía: el rótulo se desplaza a la
      // derecha de la etiqueta.
      final coincidePrimero =
          valores.isNotEmpty && valor == valores.first && xs.first < 0.05;
      _rotuloGuia(
          canvas, rotulo, Offset(coincidePrimero ? 56 : 2, y - 4), size);
    }

    // 2. Área con gradiente.
    canvas.save();
    canvas.clipRect(
        Rect.fromLTWH(0, 0, size.width * progreso.clamp(0.0, 1.0),
            size.height));
    final puntos = List.generate(valores.length, punto);
    final areaPath = Path()
      // F2G-08 (120-22): el relleno baja hasta el borde del área
      // útil (height - padY), no hasta el fondo del lienzo.
      ..moveTo(puntos.first.dx, size.height - padY)
      ..lineTo(puntos.first.dx, puntos.first.dy);
    for (var i = 1; i < puntos.length; i++) {
      areaPath.lineTo(puntos[i].dx, puntos[i].dy);
    }
    areaPath
      ..lineTo(puntos.last.dx, size.height - padY)
      ..close();
    final gradiente = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        // 1.35 (UX-08): el velo bajo la curva se hace
        // un punto más presente (0.25 → 0.30).
        color.withValues(alpha: 0.30),
        color.withValues(alpha: 0.0),
      ],
    );
    canvas.drawPath(
      areaPath,
      Paint()
        ..shader = gradiente.createShader(
            Rect.fromLTWH(0, 0, size.width, size.height)),
    );

    // 3. Línea principal.
    final lineaPath = Path()..moveTo(puntos.first.dx, puntos.first.dy);
    for (var i = 1; i < puntos.length; i++) {
      lineaPath.lineTo(puntos[i].dx, puntos[i].dy);
    }
    canvas.drawPath(
      lineaPath,
      Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 4. Guía vertical del punto seleccionado.
    if (seleccion != null && seleccion! < puntos.length) {
      final p = puntos[seleccion!];
      _lineaPunteada(
        canvas,
        Offset(p.dx, padY - 8),
        Offset(p.dx, size.height - padY + 8),
        Paint()
          ..color = color.withValues(alpha: 0.5 * selFactor)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke,
      );
    }

    // 5. Puntos (el seleccionado, más grande).
    final puntoPaint = Paint()..color = color;
    final bordePaint = Paint()..color = Colors.white;
    for (var i = 0; i < puntos.length; i++) {
      final p = puntos[i];
      final esSel = i == seleccion;
      // 1.36 H-C1 (136-397): el radio del seleccionado se
      // interpola con selFactor, no salta de 5 a 7.
      canvas.drawCircle(p, esSel ? 5 + 2 * selFactor : 5, bordePaint);
      canvas.drawCircle(
          p, esSel ? 3.5 + 2 * selFactor : 3.5, puntoPaint);
    }

    // 6. Etiquetas del primer y último valor.
    _etiqueta(canvas, valores.first.toStringAsFixed(1),
        puntos.first.translate(0, -16), size);
    _etiqueta(canvas, valores.last.toStringAsFixed(1),
        puntos.last.translate(0, -16), size);
    canvas.restore();
  }

  // 1.49 (A6d-09): los rotulos del grafico se componen
  // UNA vez por texto+color y se reutilizan entre frames
  // de la animacion (antes TextPainter + layout() nuevos
  // en cada paint). Cache pequena y acotada: el rotulo
  // solo depende del texto y del color.
  static final Map<String, TextPainter> _cacheRotulos = {};

  static TextPainter _rotuloCacheado(String texto, TextStyle estilo) {
    final clave = '$texto|${estilo.color?.value}|${estilo.fontWeight}';
    final previo = _cacheRotulos[clave];
    if (previo != null) return previo;
    if (_cacheRotulos.length > 32) _cacheRotulos.clear();
    final tp = TextPainter(
      text: TextSpan(text: texto, style: estilo),
      textDirection: TextDirection.ltr,
    )..layout();
    _cacheRotulos[clave] = tp;
    return tp;
  }

  void _rotuloGuia(Canvas canvas, String texto, Offset pos, Size size) {
    final tp = _rotuloCacheado(
        texto, AppTexto.metadato.copyWith(color: Colors.grey));
    tp.paint(canvas, Offset(pos.dx, pos.dy - tp.height));
  }

  void _lineaPunteada(Canvas canvas, Offset a, Offset b, Paint paint) {
    // 1.49 (A6d-09): los guiones van en UN solo Path y un
    // solo drawPath (antes decenas de drawLine por guia y
    // por frame de animacion). Mismos guiones: 4 y 4.
    const dash = 4.0;
    const gap = 4.0;
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    final trazo = Path();
    var d = 0.0;
    while (d < total) {
      final d2 = (d + dash).clamp(0.0, total);
      final p0 = a + dir * d;
      final p1 = a + dir * d2;
      trazo.moveTo(p0.dx, p0.dy);
      trazo.lineTo(p1.dx, p1.dy);
      d += dash + gap;
    }
    canvas.drawPath(trazo, paint);
  }

  void _etiqueta(Canvas canvas, String texto, Offset pos, Size size) {
    final tp = _rotuloCacheado(
        texto,
        AppTexto.metadato
            .copyWith(color: color, fontWeight: FontWeight.w700));
    var dx = pos.dx - tp.width / 2;
    dx = dx.clamp(0.0, size.width - tp.width);
    tp.paint(canvas, Offset(dx, pos.dy));
  }

  @override
  bool shouldRepaint(covariant _GraficoMetricaGestionPainter old) =>
      !listEquals(old.valores, valores) ||
      !listEquals(old.xs, xs) ||
      old.max != max ||
      old.min != min ||
      old.prom != prom ||
      old.color != color ||
      old.seleccion != seleccion ||
      old.selFactor != selFactor ||
      old.progreso != progreso;
}


/// 1.49 (A6d-10): el desplegable de datos con estado de
/// despliegue propio: cerrado, solo existe su cabecera;
/// las filas se construyen al abrirlo (y se conservan
/// mientras el grafico viva, como hacia el ExpansionTile
/// al montarlas todas desde el principio).
class _DatosSeriePlegable extends StatefulWidget {
  final String titulo;
  final String unidad;
  final List<PuntoSerie> ordenados;
  const _DatosSeriePlegable({
    required this.titulo,
    required this.unidad,
    required this.ordenados,
  });

  @override
  State<_DatosSeriePlegable> createState() => _DatosSeriePlegableState();
}

class _DatosSeriePlegableState extends State<_DatosSeriePlegable> {
  bool _abierto = false;

  @override
  Widget build(BuildContext context) {
    final ordenados = widget.ordenados;
    return ExpansionTile(
      key: ValueKey('datos-serie-${widget.titulo}'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      title: Text('Datos (${ordenados.length})',
          style: AppTexto.secundario
              .copyWith(fontWeight: FontWeight.w700)),
      onExpansionChanged: (v) => setState(() => _abierto = v),
      children: [
        if (_abierto)
          for (final p in ordenados.reversed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(fmtFechaHabana(p.fecha),
                      style: AppTexto.secundario),
                  Text(
                    '${p.valor.toStringAsFixed(1)} ${widget.unidad}',
                    style: AppTexto.conTabulares(AppTexto.secundario
                        .copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
