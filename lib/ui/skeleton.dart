/// v1.2.5 (3.1): skeletons de carga.
///
/// Formas cercanas al contenido real, en carbón/naranja.
/// Respetan "reducir movimiento" (sin animación si está activo).
///
/// REGLA DE LA CASA (1.35, UI-09): una pantalla COMPLETA
/// carga con el esqueleto de su forma (lista, ficha,
/// panel…); el spinner queda solo dentro de botones y
/// acciones puntuales, nunca como cuerpo de una pantalla.
library;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';

/// 1.36 H-B1 (136-369): el pulso COMPARTIDO de un grupo de
/// esqueleto — un solo reloj para todas las líneas del
/// grupo (antes cada SkeletonLinea latía con su propio
/// controlador y la lista respiraba desacompasada).
class PulsoEsqueleto extends InheritedWidget {
  final Animation<double> pulso;

  const PulsoEsqueleto(
      {super.key, required this.pulso, required super.child});

  static Animation<double>? de(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PulsoEsqueleto>()
      ?.pulso;

  @override
  bool updateShouldNotify(PulsoEsqueleto oldWidget) =>
      pulso != oldWidget.pulso;
}

/// Grupo de esqueleto: monta el único controlador del
/// pulso y lo ofrece a las SkeletonLinea descendientes.
class GrupoEsqueleto extends StatefulWidget {
  final Widget child;

  const GrupoEsqueleto({super.key, required this.child});

  @override
  State<GrupoEsqueleto> createState() => _GrupoEsqueletoState();
}

class _GrupoEsqueletoState extends State<GrupoEsqueleto>
    with SingleTickerProviderStateMixin {
  // 1.45 (F-09): el controlador corre MEDIO ciclo del
  // token de la casa (AppMovimiento.pulso = 1200 ms el
  // ciclo completo) con reverse: antes pasaba los
  // 1200 ms enteros a repeat(reverse: true) y el ciclo
  // real era de 2400 ms.
  late final AnimationController _c = AnimationController(
      vsync: this, duration: AppMovimiento.pulso ~/ 2)
    ..repeat(reverse: true);
  late final Animation<double> _pulso =
      Tween(begin: 0.0, end: 1.0).animate(_c);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 1.45 (F-10): con «Reducir movimiento» el ticker
    // se DETIENE (antes latía a 60 ticks/s en vacío
    // aunque el ajuste estuviera activo) y el pulso
    // queda fijo en su valor medio.
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PulsoEsqueleto(
      pulso: _pulso,
      // 1.50 (B7-13): el grupo raíz se ANUNCIA como carga
      // («Cargando…») — hasta hoy ningún esqueleto llevaba
      // etiqueta semántica y el lector de pantalla no decía
      // nada durante la carga. El pulso NO se ensancha: su
      // suelo 0,35–0,45 es la corrección medida de F2G-32.
      child: Semantics(label: 'Cargando…', child: widget.child));
}

/// 1.45 (F-11): un bloque del esqueleto pintado con el
/// COLOR interpolado por el pulso compartido — la forma
/// de las hermanas. Hasta la 1.44 cada línea se atenuaba
/// con FadeTransition (un saveLayer por línea) y
/// SkeletonFilasListas sumaba OTRO FadeTransition sobre
/// la lista entera: doble atenuación y un controlador
/// por fila. Ahora el pulso mueve el alfa del color
/// (0,08 ↔ 0,16) y no hay una sola capa de opacidad.
class BloqueEsqueleto extends StatelessWidget {
  final double ancho;
  final double alto;
  final bool circular;

  const BloqueEsqueleto({
    super.key,
    required this.ancho,
    required this.alto,
    this.circular = false,
  });

  @override
  Widget build(BuildContext context) {
    final base = AppColores.textoSecundario(context);
    Widget pintar(double t) => Container(
          width: ancho,
          height: alto,
          decoration: BoxDecoration(
            // F2G-32: la señal de carga se mide contra el
            // fondo — con alfa 0,08–0,16 el bloque quedaba
            // muy por debajo de 3:1 y la carga era invisible
            // en pantallas claras; el suelo sube a 0,35–0,45
            // (≈3:1 sin llegar a leerse como contenido).
            color: base.withValues(alpha: 0.35 + 0.10 * t),
            shape: circular ? BoxShape.circle : BoxShape.rectangle,
            borderRadius:
                circular ? null : BorderRadius.circular(alto / 2),
          ),
        );
    if (MediaQuery.disableAnimationsOf(context)) return pintar(0.5);
    final pulso = PulsoEsqueleto.de(context);
    if (pulso == null) return pintar(0.5);
    return AnimatedBuilder(
      animation: pulso,
      builder: (context, _) => pintar(pulso.value),
    );
  }
}

/// P-GES-92: envoltura de raíz de TODO esqueleto de
/// pantalla — si ya hay un pulso ancestro (el esqueleto
/// vive dentro de otra lista con su grupo), se hereda;
/// si no, el esqueleto monta SU GrupoEsqueleto raíz.
/// Antes solo tres esqueletos lo hacían y el resto latía
/// con un controlador por línea (cada SkeletonLinea sin
/// grupo monta el suyo): la pantalla respiraba
/// desacompasada y con decenas de controladores.
Widget conPulsoEsqueleto(BuildContext context, Widget child) =>
    PulsoEsqueleto.de(context) != null
        ? child
        : GrupoEsqueleto(child: child);

/// P-GES-92: variante de SECCIÓN segura para esqueletos
/// dentro de otra lista — columna sin viewport propio
/// (nada de ListView anidado) bajo el pulso único.
class SkeletonSeccion extends StatelessWidget {
  final int tarjetas;
  const SkeletonSeccion({super.key, this.tarjetas = 2});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tarjetas; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            const SkeletonTarjeta(),
          ],
        ],
      ),
    );
  }
}

/// Una línea de skeleton con ancho configurable.
class SkeletonLinea extends StatelessWidget {
  final double ancho;
  final double alto;
  const SkeletonLinea(
      {super.key, this.ancho = double.infinity, this.alto = 14});

  @override
  Widget build(BuildContext context) {
    // 1.32 (integración, RD-6): el ancho pedido se acota al
    // disponible — una línea de 240 dp dentro de una tarjeta
    // estrecha (360 dp con paddings dobles) desbordaba en
    // horizontal en vez de encogerse.
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth.isFinite ? math.min(ancho, c.maxWidth) : ancho;
      final barra = BloqueEsqueleto(ancho: w, alto: alto);
      // 136-369: dentro de un grupo, TODAS las líneas
      // laten con el pulso compartido; fuera, la línea
      // monta su propio grupo de una (1.45 F-11: sin
      // FadeTransition en ninguno de los dos casos).
      if (PulsoEsqueleto.de(context) != null) return barra;
      return GrupoEsqueleto(child: barra);
    });
  }
}

/// 1.50 (B7-07): esqueleto del Centro de sincronización —
/// espeja su forma real (tarjeta «en vivo» alta + barra del
/// botón primario + tarjetas de sección), no una lista
/// genérica de 5. Como sección dentro de un grupo, hereda
/// el pulso (conPulsoEsqueleto).
class SkeletonCentroSync extends StatelessWidget {
  const SkeletonCentroSync({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // La tarjeta en vivo (veredicto + detalle).
          Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLinea(ancho: 220, alto: 20),
                SizedBox(height: 10),
                SkeletonLinea(ancho: 280),
                SizedBox(height: 8),
                SkeletonLinea(ancho: 180),
              ],
            ),
          ),
          SizedBox(height: 12),
          // La barra del botón «Sincronizar ahora».
          BloqueEsqueleto(ancho: double.infinity, alto: 48),
          SizedBox(height: 16),
          SkeletonTarjeta(),
          SizedBox(height: 8),
          SkeletonTarjeta(),
        ],
      ),
    );
  }
}

/// 1.50 (B7-07): esqueleto del Detalle de una corrida —
/// una tarjeta grande de cabecera y las filas del desglose.
class SkeletonDetalleCorridaSync extends StatelessWidget {
  const SkeletonDetalleCorridaSync({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLinea(ancho: 200, alto: 18),
                SizedBox(height: 10),
                SkeletonLinea(ancho: 260),
                SizedBox(height: 8),
                SkeletonLinea(ancho: 300),
                SizedBox(height: 8),
                SkeletonLinea(ancho: 240),
              ],
            ),
          ),
          SizedBox(height: 16),
          SkeletonTarjeta(),
          SizedBox(height: 8),
          SkeletonTarjeta(),
        ],
      ),
    );
  }
}

/// 1.50 (B7-05): esqueleto de Salud de la sincronización —
/// espeja su forma (aviso general + línea de foto + tarjeta
/// de tablas con filas), en vez del spinner de cuerpo entero
/// que prohibía la regla UI-09 de esta misma casa.
class SkeletonSaludSync extends StatelessWidget {
  const SkeletonSaludSync({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      const Padding(
        padding: EdgeInsets.all(AppEspacio.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SkeletonTarjeta(),
            SizedBox(height: AppEspacio.sm),
            SkeletonLinea(ancho: 240, alto: 12),
            SizedBox(height: AppEspacio.md),
            Tarjeta(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLinea(ancho: 180, alto: 16),
                  SizedBox(height: 12),
                  SkeletonLinea(ancho: 300),
                  SizedBox(height: 10),
                  SkeletonLinea(ancho: 280),
                  SizedBox(height: 10),
                  SkeletonLinea(ancho: 260),
                ],
              ),
            ),
            SizedBox(height: AppEspacio.md),
            SkeletonTarjeta(),
          ],
        ),
      ),
    );
  }
}

/// Skeleton para una tarjeta de lista (título + 2 líneas).
class SkeletonTarjeta extends StatelessWidget {
  const SkeletonTarjeta({super.key});

  @override
  Widget build(BuildContext context) {
    // 136-369: sin grupo ancestro, la tarjeta ES el grupo
    // (sus 3 líneas comparten un pulso); dentro de un
    // grupo mayor (lista), hereda el de la lista.
    final tarjeta = const Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLinea(ancho: 160, alto: 16),
          SizedBox(height: 8),
          SkeletonLinea(ancho: 240),
          SizedBox(height: 8),
          SkeletonLinea(ancho: 200),
        ],
      ),
    );
    if (PulsoEsqueleto.de(context) != null) return tarjeta;
    return GrupoEsqueleto(child: tarjeta);
  }
}

/// Lista de skeletons (para usar mientras carga).
class SkeletonLista extends StatelessWidget {
  final int items;
  const SkeletonLista({super.key, this.items = 3});

  /// Alto de una tarjeta del esqueleto con su separación:
  /// 94 de tarjeta (60 de líneas + 2×16 de padding de
  /// Tarjeta + 2 del borde de 1 dp que la decora) + 8 de
  /// separación. (Hasta la 1.38 la cuenta decía 92+8=100:
  /// olvidaba el borde, y la fórmula de abajo podía pintar
  /// una tarjeta de más en bandas estrechas de alto — a
  /// 300 dp de cuerpo salían 3 tarjetas de 306 dp y la
  /// columna desbordaba 6 px, cazado por la matriz de
  /// compuertas al compactar G14 la cabecera del pilar.)
  static const double altoRanura = 102;

  @override
  Widget build(BuildContext context) {
    // 1.32 (integración, RD-6): la columna NO era
    // desplazable y con items: 5 desbordaba ≈30 px a
    // 420×800 donde el padre acota el alto (confirmado en
    // Actividad; la pieza se usa en ~18 pantallas). Un
    // esqueleto no necesita enseñarlos todos: se pintan
    // los que CABEN en el alto disponible (mínimo 1); con
    // alto infinito (dentro de un scroll) salen todos,
    // como antes.
    return LayoutBuilder(builder: (context, c) {
      var n = items;
      if (c.maxHeight.isFinite) {
        // Cada ranura ya incluye su separación (también la
        // última: el bucle la pinta tras cada tarjeta), así
        // que el conteo es el cociente directo, sin +8.
        n = (c.maxHeight / altoRanura).floor().clamp(1, items);
      }
      // 136-369: la lista es UN grupo — un solo pulso
      // para todas sus tarjetas y líneas.
      // 1.50 (B7-14): vía conPulsoEsqueleto (P-GES-92) —
      // si la lista se monta como sección dentro de un
      // grupo ya existente, hereda su pulso en vez de
      // montar un segundo controlador desacompasado.
      return conPulsoEsqueleto(
        context,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < n; i++) ...[
              const SkeletonTarjeta(),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    });
  }
}

/// (M2-BC C5) Esqueleto estructural del Dashboard del dueño:
/// espejo de la pantalla real (tarjeta héroe + bloque de
/// urgencias + fila de ingresos + tarjeta de balance) con las
/// mismas alturas aproximadas, para que nada «salte» cuando
/// llegan las cifras. Sustituye al spinner genérico.
class SkeletonDashboard extends StatelessWidget {
  const SkeletonDashboard({super.key}) : enColumna = false;

  /// 1.36 (cierre de Aplica-136): variante SIN viewport para
  /// vivir como SECCIÓN dentro de otra lista (H-B1 136-333 lo
  /// montó así en el Mostrador): un ListView dentro de una
  /// sección recibe alto ilimitado y el layout explota
  /// («Vertical viewport was given unbounded height», cazado
  /// por jornada135_novedades). Las piezas son las mismas; la
  /// envoltura es una columna.
  const SkeletonDashboard.seccion({super.key}) : enColumna = true;

  final bool enColumna;

  @override
  Widget build(BuildContext context) {
    const piezas = <Widget>[
        // Héroe del mes.
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonLinea(ancho: 120, alto: 12),
              SizedBox(height: 10),
              SkeletonLinea(ancho: 200, alto: 30),
              SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: SkeletonLinea(ancho: 90)),
                  SizedBox(width: 16),
                  Expanded(child: SkeletonLinea(ancho: 90)),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: 16),
        SkeletonLinea(ancho: 140, alto: 16),
        SizedBox(height: 8),
        SkeletonTarjeta(),
        SizedBox(height: 16),
        SkeletonLinea(ancho: 100, alto: 16),
        SizedBox(height: 8),
        // 1.35 (UX-12): la fila de ingresos es UNA banda
        // segmentada — el esqueleto enseña una sola pieza
        // ancha con sus tres huecos, no tres tarjetas.
        Tarjeta(
          child: Row(
            children: [
              Expanded(child: SkeletonLinea(ancho: 70, alto: 26)),
              SizedBox(width: 16),
              Expanded(child: SkeletonLinea(ancho: 70, alto: 26)),
              SizedBox(width: 16),
              Expanded(child: SkeletonLinea(ancho: 70, alto: 26)),
            ],
          ),
        ),
        SizedBox(height: 16),
        SkeletonTarjeta(),
    ];
    if (enColumna) {
      return conPulsoEsqueleto(
        context,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: piezas,
        ),
      );
    }
    return conPulsoEsqueleto(
      context,
      ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: piezas,
      ),
    );
  }
}

/// (M2-BC C5) Esqueleto estructural de Pendiente: la tarjeta
/// de total y dos tarjetas de entrenador con su forma real
/// (avatar + nombre + monto).
class SkeletonPendiente extends StatelessWidget {
  const SkeletonPendiente({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
        context,
        Column(
      children: [
        const Padding(
          padding: EdgeInsets.all(AppEspacio.md),
          child: Tarjeta(
            padding: EdgeInsets.all(AppEspacio.lg),
            child: Column(
              children: [
                SkeletonLinea(ancho: 220, alto: 30),
                SizedBox(height: 8),
                SkeletonLinea(ancho: 160),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.lg),
            children: const [
              SkeletonTarjeta(),
              SizedBox(height: 8),
              SkeletonTarjeta(),
            ],
          ),
        ),
      ],
        ));
  }
}

/// (M2-BC C5) Esqueleto estructural del Arqueo: filas de
/// entrenador (avatar + nombre + montos) con la forma de la
/// lista real.
class SkeletonArqueo extends StatelessWidget {
  const SkeletonArqueo({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: const [
          SkeletonTarjeta(),
          SizedBox(height: 8),
          SkeletonTarjeta(),
          SizedBox(height: 8),
          SkeletonTarjeta(),
        ],
      ),
    );
  }
}

/// 1.28 (M4-C1): esqueleto de Listas con la FORMA EXACTA
/// de sus filas reales (FilaCliente): avatar de 56, dos
/// líneas (nombre y chip) y los dos botones redondos del
/// final (avisar y cobrar), con el mismo padding y los
/// divisores en su sitio — la pantalla de cobro diario se
/// siente instantánea y nada salta cuando llegan los datos.
class SkeletonFilasListas extends StatelessWidget {
  final int items;
  const SkeletonFilasListas({super.key, this.items = 6});

  @override
  Widget build(BuildContext context) {
    // 1.45 (F-11): los círculos laten por COLOR con el
    // pulso del grupo, como las líneas — hasta la 1.44
    // eran fijos bajo un FadeTransition de la lista
    // entera (doble atenuación con el de cada línea).
    Widget circulo(double d) =>
        BloqueEsqueleto(ancho: d, alto: d, circular: true);
    Widget fila() => Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
          child: Row(
            children: [
              circulo(56),
              const SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLinea(ancho: 150, alto: 16),
                    const SizedBox(height: 8),
                    SkeletonLinea(ancho: 110, alto: 13),
                  ],
                ),
              ),
              const SizedBox(width: AppEspacio.sm),
              circulo(40),
              const SizedBox(width: AppEspacio.sm),
              // 1.36 (136-243): el círculo del cobro en la
              // silueta es el botón real: 48 dp.
              circulo(48),
            ],
          ),
        );
    final contenido = ListView.separated(
      itemCount: items,
      separatorBuilder: (_, __) => Divider(
          height: 1,
          indent: 84,
          color: AppColores.borde(context)),
      itemBuilder: (_, __) => fila(),
    );
    // Un solo grupo (un solo controlador) para las 13
    // filas: el esqueleto respira una sola vez.
    // 1.50 (B7-14): vía conPulsoEsqueleto (P-GES-92), como
    // sus hermanas — dentro de un grupo existente hereda.
    return conPulsoEsqueleto(context, contenido);
  }
}

/// 1.50 (B4b-01): esqueleto de «Pagaron este mes» con la
/// forma de SUS filas (avatar de 40, nombre y línea de
/// fecha, sin botones de acción: la fila real solo lleva
/// chevron para el dueño), con el patrón de
/// [SkeletonFilasListas]. Antes la pantalla cargaba con
/// la SkeletonLista genérica de tarjetas.
class SkeletonPagaronMes extends StatelessWidget {
  final int items;
  const SkeletonPagaronMes({super.key, this.items = 6});

  @override
  Widget build(BuildContext context) {
    Widget fila() => const Padding(
          padding: EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
          child: Row(
            children: [
              BloqueEsqueleto(ancho: 40, alto: 40, circular: true),
              SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLinea(ancho: 150, alto: 16),
                    SizedBox(height: 8),
                    SkeletonLinea(ancho: 120, alto: 13),
                  ],
                ),
              ),
            ],
          ),
        );
    final contenido = ListView.separated(
      itemCount: items,
      separatorBuilder: (_, __) => Divider(
          height: 1,
          indent: 68,
          color: AppColores.borde(context)),
      itemBuilder: (_, __) => fila(),
    );
    return conPulsoEsqueleto(context, contenido);
  }
}

/// 1.28 (M3-C6): esqueleto de la pantalla de Servicios —
/// espejo estructural de su contenido (tarjeta del pomo con
/// su medidor, botones de venta, cuadre y primeras filas de
/// ventas), con el mismo padding de la lista real para que
/// la llegada del dato no mueva nada bajo el dedo.
class SkeletonServicios extends StatelessWidget {
  const SkeletonServicios({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: const [
        // Tarjeta del pomo: etiqueta, nombre, saldo y medidor.
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonLinea(ancho: 90, alto: 12),
              SizedBox(height: 8),
              SkeletonLinea(ancho: 190, alto: 24),
              SizedBox(height: 10),
              SkeletonLinea(ancho: 130, alto: 30),
              SizedBox(height: 8),
              SkeletonLinea(alto: 8),
              SizedBox(height: 6),
              SkeletonLinea(ancho: 150, alto: 13),
            ],
          ),
        ),
        SizedBox(height: AppEspacio.md),
        // Botones de venta.
        Row(
          children: [
            Expanded(child: SkeletonLinea(alto: 42)),
            SizedBox(width: AppEspacio.sm),
            Expanded(child: SkeletonLinea(alto: 42)),
            SizedBox(width: AppEspacio.sm),
            Expanded(child: SkeletonLinea(alto: 42)),
          ],
        ),
        SizedBox(height: AppEspacio.md),
        // Cuadre de hoy.
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonLinea(ancho: 120, alto: 18),
              SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: SkeletonLinea(ancho: 110, alto: 26)),
                  SizedBox(width: AppEspacio.md),
                  Expanded(child: SkeletonLinea(ancho: 110, alto: 26)),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: AppEspacio.md),
        SkeletonLinea(ancho: 140, alto: 18),
        SizedBox(height: AppEspacio.sm),
        Tarjeta(
          child: Row(
            children: [
              SkeletonLinea(ancho: 36, alto: 36),
              SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLinea(ancho: 150, alto: 15),
                    SizedBox(height: 6),
                    SkeletonLinea(ancho: 210, alto: 13),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: AppEspacio.sm),
        Tarjeta(
          child: Row(
            children: [
              SkeletonLinea(ancho: 36, alto: 36),
              SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLinea(ancho: 130, alto: 15),
                    SizedBox(height: 6),
                    SkeletonLinea(ancho: 190, alto: 13),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ));
  }
}

/// 1.28 (M3-C6): esqueleto de la pantalla de Nómina —
/// espejo de su estructura (tarjeta del cierre, cabecera del
/// mes y las tarjetas de cada entrenador), mismo padding
/// que la lista real.
class SkeletonNomina extends StatelessWidget {
  const SkeletonNomina({super.key});

  /// 1.49 (A7e-12): la tarjeta de entrenador del
  /// esqueleto, una sola vez — el build la repetía dos
  /// veces línea a línea.
  Widget _tarjetaEntrenador() {
    return const Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLinea(ancho: 130, alto: 18),
          SizedBox(height: 10),
          SkeletonLinea(ancho: 240, alto: 14),
          SizedBox(height: 6),
          SkeletonLinea(ancho: 200, alto: 14),
          SizedBox(height: 10),
          SkeletonLinea(ancho: 160, alto: 24),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        const Tarjeta(
          child: Row(
            children: [
              SkeletonLinea(ancho: 42, alto: 42),
              SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLinea(ancho: 170, alto: 17),
                    SizedBox(height: 6),
                    SkeletonLinea(ancho: 230, alto: 13),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.md),
        const SkeletonLinea(ancho: 150, alto: 20),
        const SizedBox(height: 6),
        const SkeletonLinea(ancho: 210, alto: 14),
        const SizedBox(height: AppEspacio.md),
        _tarjetaEntrenador(),
        const SizedBox(height: AppEspacio.md),
        _tarjetaEntrenador(),
      ],
    ));
  }
}

/// (M5-BC C3) Esqueleto estructural del Panel: espejo de
/// AdminScreen — cabecera con avatar, tarjeta de
/// atención, la estación diaria en 2×2, el pulso del mes
/// con sus 3 cifras y las 6 filas de módulo con su
/// pastilla de icono. Sustituye al «Cargando
/// administración…» genérico para que nada salte cuando
/// llegan las cifras.
class SkeletonPanel extends StatelessWidget {
  const SkeletonPanel({super.key});

  Widget _filaModulo() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SkeletonLinea(ancho: 38, alto: 38),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLinea(ancho: 150, alto: 16),
                SizedBox(height: 6),
                SkeletonLinea(ancho: 210, alto: 13),
              ],
            ),
          ),
          SizedBox(width: 8),
          SkeletonLinea(ancho: 16, alto: 16),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.45 (F-11): el panel entero cuelga de UN grupo —
    // hasta la 1.44 cada SkeletonTarjeta montaba su
    // propio controlador y cada línea suelta el suyo
    // (~36 controladores latiendo a la vez).
    // 1.50 (B7-14): vía conPulsoEsqueleto (P-GES-92).
    return conPulsoEsqueleto(
        context,
        ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        // Cabecera: avatar + nombre + chip.
        const Row(
          children: [
            SkeletonLinea(ancho: 52, alto: 52),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLinea(ancho: 170, alto: 18),
                  SizedBox(height: 6),
                  SkeletonLinea(ancho: 120, alto: 13),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        // Tarjeta de atención.
        const SkeletonTarjeta(),
        const SizedBox(height: 20),
        // Estación diaria: encabezado + rejilla 2×2.
        const SkeletonLinea(ancho: 140, alto: 16),
        const SizedBox(height: 8),
        const Row(
          children: [
            Expanded(child: SkeletonTarjeta()),
            SizedBox(width: 8),
            Expanded(child: SkeletonTarjeta()),
          ],
        ),
        const SizedBox(height: 8),
        const Row(
          children: [
            Expanded(child: SkeletonTarjeta()),
            SizedBox(width: 8),
            Expanded(child: SkeletonTarjeta()),
          ],
        ),
        const SizedBox(height: 20),
        // Pulso del mes: encabezado + 3 cifras.
        const SkeletonLinea(ancho: 150, alto: 16),
        const SizedBox(height: 8),
        const Row(
          children: [
            Expanded(child: SkeletonTarjeta()),
            SizedBox(width: 8),
            Expanded(child: SkeletonTarjeta()),
            SizedBox(width: 8),
            Expanded(child: SkeletonTarjeta()),
          ],
        ),
        const SizedBox(height: 20),
        // Los 6 módulos.
        for (var i = 0; i < 6; i++) _filaModulo(),
      ],
    ));
  }
}

/// (M5-BC C3) Esqueleto de la Bandeja de Premios: el
/// texto de intro y dos tarjetas de vale con su fila de
/// botones, como las reales.
class SkeletonPremiosBandeja extends StatelessWidget {
  const SkeletonPremiosBandeja({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: const [
        SkeletonLinea(ancho: double.infinity, alto: 13),
        SizedBox(height: 6),
        SkeletonLinea(ancho: 280, alto: 13),
        SizedBox(height: 6),
        SkeletonLinea(ancho: 240, alto: 13),
        SizedBox(height: 16),
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SkeletonLinea(ancho: 40, alto: 40),
                  SizedBox(width: 10),
                  SkeletonLinea(ancho: 150, alto: 16),
                ],
              ),
              SizedBox(height: 10),
              SkeletonLinea(ancho: 230),
              SizedBox(height: 6),
              SkeletonLinea(ancho: 190),
              SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SkeletonLinea(ancho: 80, alto: 36),
                  SizedBox(width: 8),
                  SkeletonLinea(ancho: 130, alto: 36),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: 12),
        SkeletonTarjeta(),
      ],
    ));
  }
}

/// (M5-BC C3) Esqueleto del detalle de Premios por
/// cliente: botones de acción, bloque de progreso con su
/// barra y dos tarjetas de historial.
class SkeletonPremiosDetalle extends StatelessWidget {
  const SkeletonPremiosDetalle({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: const [
        Row(
          children: [
            Expanded(child: SkeletonLinea(alto: 40)),
            SizedBox(width: 8),
            Expanded(child: SkeletonLinea(alto: 40)),
          ],
        ),
        SizedBox(height: 16),
        SkeletonLinea(ancho: 150, alto: 16),
        SizedBox(height: 10),
        SkeletonLinea(ancho: 230),
        SizedBox(height: 8),
        SkeletonLinea(alto: 10),
        SizedBox(height: 8),
        SkeletonLinea(ancho: 200),
        SizedBox(height: 16),
        SkeletonLinea(ancho: 150, alto: 16),
        SizedBox(height: 8),
        SkeletonTarjeta(),
        SizedBox(height: 8),
        SkeletonTarjeta(),
      ],
    ));
  }
}

/// Esqueleto genérico de AJUSTES (1.30 D6, UI130-22):
/// grupos de filas con su interruptor — la forma de las
/// pantallas de configuración y administración (Servicios
/// Admin lo adopta al cerrar D6). Variante genérica: no
/// espeja una pantalla concreta, espeja el PATRÓN.
class SkeletonAjustes extends StatelessWidget {
  final int grupos;
  const SkeletonAjustes({super.key, this.grupos = 2});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        for (var g = 0; g < grupos; g++) ...[
          if (g > 0) const SizedBox(height: AppEspacio.lg),
          const SkeletonLinea(ancho: 130, alto: 14),
          const SizedBox(height: AppEspacio.sm),
          const Tarjeta(
            child: Column(
              children: [
                _FilaAjusteEsqueleto(),
                SizedBox(height: AppEspacio.md),
                _FilaAjusteEsqueleto(),
                SizedBox(height: AppEspacio.md),
                _FilaAjusteEsqueleto(),
              ],
            ),
          ),
        ],
      ],
    ));
  }
}

/// Una fila de ajuste del esqueleto: línea + pastilla de
/// interruptor a la derecha.
class _FilaAjusteEsqueleto extends StatelessWidget {
  const _FilaAjusteEsqueleto();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Expanded(child: SkeletonLinea(ancho: 170)),
        SizedBox(width: AppEspacio.md),
        SkeletonLinea(ancho: 46, alto: 26),
      ],
    );
  }
}

/// Esqueleto genérico de FICHA (1.30 D6, UI130-22):
/// cabecera con el avatar grande y el nombre, y las
/// tarjetas de sección debajo — la forma de la ficha del
/// cliente en su primera carga.
class SkeletonFicha extends StatelessWidget {
  const SkeletonFicha({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1.36 FICHA (136-216): el esqueleto dibuja
              // la silueta REAL de la ficha — al cargar,
              // el primer pantallazo no salta de forma.
              // 1.38 (G11): la silueta es la de la fila de
              // identidad — avatar circular de 84 dp y
              // las líneas de nombre e insignia al lado,
              // con la tira de datos debajo (hasta la
              // 1.37.1 era la banda de la credencial de
              // 196 dp a ancho completo).
              // Sin Hero en el esqueleto: durante el
              // vuelo el Hero recibe ancho NO acotado y
              // la línea de ancho infinito revienta el
              // layout (cazado por Jornada S14). El
              // destino del vuelo lo monta la cabecera
              // en el primer frame con datos (136-214).
              const Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SkeletonLinea(ancho: 84, alto: 84),
                  SizedBox(width: AppEspacio.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        SkeletonLinea(ancho: 180, alto: 20),
                        SizedBox(height: AppEspacio.sm),
                        SkeletonLinea(ancho: 120, alto: 14),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.md),
              // ARGON-FICHA-COMP (G11): las tres líneas
              // en Expanded, como las celdas de la tira
              // real — a anchos fijos (90+90+70+2×16)
              // la fila desbordaba en pantallas
              // estrechas (≤338 dp útiles o pantalla
              // dividida) durante la carga.
              const Row(
                children: [
                  Expanded(
                      child: SkeletonLinea(ancho: 90, alto: 14)),
                  SizedBox(width: AppEspacio.md),
                  Expanded(
                      child: SkeletonLinea(ancho: 90, alto: 14)),
                  SizedBox(width: AppEspacio.md),
                  Expanded(
                      child: SkeletonLinea(ancho: 70, alto: 14)),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: AppEspacio.md),
        // F2G-32: la silueta del botón «Cobrar» de la ficha
        // real — un bloque a todo ancho y 48 dp en su sitio,
        // para que la carga no «salte» al llegar el botón.
        SkeletonLinea(ancho: double.infinity, alto: 48),
        SizedBox(height: AppEspacio.md),
        SkeletonTarjeta(),
        SizedBox(height: AppEspacio.md),
        SkeletonTarjeta(),
      ],
    ));
  }
}

/// F2G-32: esqueleto de la bandeja de Adelantos — espeja su
/// pantalla (cabecera con el total y tarjetas con nombre ·
/// monto, motivo, fecha y los dos botones de decisión a
/// 48 dp). La bandeja cargaba con un spinner de cuerpo,
/// contra la regla de la casa (UI-09).
class SkeletonAdelantos extends StatelessWidget {
  const SkeletonAdelantos({super.key});

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          const Tarjeta(
            child: Row(
              children: [
                Expanded(child: SkeletonLinea(ancho: 220, alto: 16)),
                SizedBox(width: AppEspacio.sm),
                SkeletonLinea(ancho: 72, alto: 24),
              ],
            ),
          ),
          const SizedBox(height: AppEspacio.md),
          for (var i = 0; i < 3; i++) ...[
            const Tarjeta(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: SkeletonLinea(ancho: 200, alto: 16)),
                      SizedBox(width: AppEspacio.sm),
                      SkeletonLinea(ancho: 64, alto: 22),
                    ],
                  ),
                  SizedBox(height: AppEspacio.sm),
                  SkeletonLinea(ancho: 240),
                  SizedBox(height: AppEspacio.sm),
                  SkeletonLinea(ancho: 140),
                  SizedBox(height: AppEspacio.md),
                  Row(
                    children: [
                      Expanded(
                          child: SkeletonLinea(
                              ancho: double.infinity, alto: 48)),
                      SizedBox(width: AppEspacio.sm),
                      Expanded(
                          child: SkeletonLinea(
                              ancho: double.infinity, alto: 48)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppEspacio.md),
          ],
        ],
      ),
    );
  }
}
