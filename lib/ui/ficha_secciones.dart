/// 1.22 Diseño Bloque 2 Paso 1 (mandato de Argón):
/// secciones de la Ficha extraídas como vistas tontas —
/// reciben datos inmutables (y callbacks donde aplica) y
/// no tocan estado, controladores ni servicios de
/// escritura. La extracción es PURA: mismo árbol de
/// widgets que los métodos privados originales de
/// FichaScreen; el layout nuevo llega en el Paso 2.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../conciliacion.dart';
import '../negocio.dart';
import '../servicios.dart' as servicios_svc;
import '../tiempo.dart';
import 'componentes.dart';
import 'conciliacion.dart';
import 'diseno.dart';
import 'estado_cuenta.dart';

/// 1.36 FICHA (136-215): shuttle de la casa para el Hero de
/// la credencial — el origen es un avatar circular (~56 dp)
/// y el destino la banda rectangular de la credencial: el
/// vuelo interpola el radio de esquina (círculo → tarjeta)
/// en vez de cortar entre formas incompatibles.
Widget shuttleHeroCredencial(
    BuildContext ctx,
    Animation<double> anim,
    HeroFlightDirection dir,
    BuildContext fromCtx,
    BuildContext toCtx) {
  final hijo = (toCtx.widget as Hero).child;
  return AnimatedBuilder(
    animation: anim,
    builder: (c, _) => ClipRRect(
      borderRadius:
          BorderRadius.circular(40 - 24 * anim.value.clamp(0.0, 1.0)),
      child: hijo,
    ),
  );
}

/// 1.36 FICHA (136-215): durante el vuelo, el destino
/// conserva pintado su contenido (la banda no parpadea a
/// vacío mientras el avatar viaja).
Widget placeholderHeroCredencial(
        BuildContext ctx, Size heroSize, Widget child) =>
    child;

/// 1.38 (G11): shuttle del Hero del avatar de la
/// cabecera — el destino ya es un avatar circular, como
/// el origen de la lista: el vuelo conserva el óvalo en
/// vez de interpolar círculo → rectángulo (eso era el
/// shuttle de la banda credencial, shuttleHeroCredencial,
/// que queda para su otro llamador de la ficha).
Widget shuttleHeroAvatar(
    BuildContext ctx,
    Animation<double> anim,
    HeroFlightDirection dir,
    BuildContext fromCtx,
    BuildContext toCtx) {
  final destino = (toCtx.widget as Hero).child;
  return Material(
    color: Colors.transparent,
    child: ClipOval(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: destino,
        ),
      ),
    ),
  );
}

/// Diseño Bloque 2 Paso 2 (B1): la cabecera de la ficha.
/// 1.35 (UX-04) la compuso como CREDENCIAL: una banda
/// superior de ancho completo (la foto, o el logo del
/// gym sin foto desde 1.37/137-16) con el nombre y la
/// insignia sobre el velo grafito del pie.
/// 1.38 (G11, campo 2026-11-20): Jc cazó que los datos
/// del cliente «siguen sin verse bien» sobre esa banda —
/// el nombre se pintaba SOBRE el logo centrado y la
/// cabecera se comía ~230 dp del alto útil. La cabecera
/// pasa a ser una FILA DE IDENTIDAD sobre la superficie
/// limpia de la tarjeta: avatar circular en miniatura
/// (la foto; sin foto, el logo del gym como miniatura
/// discreta, ya no un fondo gigante), nombre e insignia
/// al lado con el contraste del tema, el botón de foto
/// junto a la insignia y la tira de datos clave debajo,
/// legible en reposo. Se conserva TODO lo que la
/// cabecera hacía: el Hero de la foto, el toque para
/// verla en grande, la insignia con sus textos exactos,
/// el botón de foto con sus tres estados (sin permiso
/// con candado, en curso con indicador) y el progreso
/// del período como barra al pie de la tarjeta, con la
/// misma animación y el mismo color de estado (gris en
/// pausa). La forma plegada al bajar, las pestañas y el
/// orden de secciones no cambian (viven en la ficha, no
/// aquí).
class CabeceraFicha extends StatelessWidget {
  final String nombre;
  final File? foto;

  /// Color de estado (verde al día, ámbar por vencer o
  /// Casa, rojo vencido) — lo calcula la ficha. En la
  /// cabecera tiñe el anillo del avatar y la barra del
  /// período al pie de la tarjeta.
  final Color colorMarco;
  final bool esCasa;

  /// Días restantes (para la insignia; ignorado si esCasa).
  /// null = el cliente nunca pagó (1.25 T04): la insignia
  /// es «SIN PAGOS», nunca «AL DÍA».
  final int? dias;

  /// 1.25 T13: membresía congelada — la insignia manda
  /// («CONGELADO») sobre la de días.
  final bool congelado;
  final String? heroTag;
  final VoidCallback? onFotoTap;
  final VoidCallback onCambiarFoto;

  /// 1.25 T117 (F1-47): sin permiso de editar fichas, el
  /// botón de foto se enseña DESHABILITADO con candado
  /// (regla de Argón para edición secundaria) en vez de
  /// prometer y denegar tras el toque.
  final bool puedeCambiarFoto;

  /// 1.34 (G-1): el flujo de foto de la ficha está en
  /// curso (la guarda de reentrada vive): el botón se
  /// pinta deshabilitado y con un indicador breve, para
  /// que el usuario VEA que su toque entró durante la
  /// espera de apertura del diálogo.
  final bool fotoOcupada;

  /// 1.25 T53: fracción transcurrida del período pagado
  /// (0–1) para la barra de progreso del pie de la
  /// tarjeta, que hereda el papel del anillo del avatar
  /// (que a su vez absorbió la barra del mes). Null =
  /// sin período (el pie enseña la línea plana del color
  /// de estado).
  final double? fraccionPeriodo;

  /// 1.25 T53: período en pausa (congelado): la barra se
  /// pinta en gris, como hacía el anillo.
  final bool periodoPausado;

  /// 1.35 (UX-04): el «pagado hasta» ya formateado para
  /// la tira de datos clave («05/12/2026»; la ficha pasa
  /// «Sin vencimiento» para la Casa). Null = «—».
  final String? pagadoHastaTexto;

  /// 1.36 FICHA (136-191): el teléfono ya formateado para
  /// la tira de la credencial (la información general —
  /// el contacto — sube a la zona de la credencial). Null
  /// = sin teléfono válido: la celda no se pinta.
  final String? telefonoTexto;

  /// FOTO-IMPL-4: estado de confirmación de la foto en el
  /// servidor ('en_cola', 'subiendo', 'confirmando',
  /// 'error'), proyectado por la ficha desde fotos_cola +
  /// ops_queue. Mientras no es null, una etiqueta compacta
  /// sobre la foto dice la verdad intermedia; SOLO
  /// desaparece cuando el servidor confirma (null =
  /// confirmada o sin foto en la cola).
  final String? estadoFoto;

  /// FOTO-IMPL-4: reintento de la foto en error (la
  /// etiqueta «Error · Reintentar» es tocable si viene).
  final VoidCallback? onReintentarFoto;

  const CabeceraFicha(
      {super.key,
      required this.nombre,
      required this.foto,
      required this.colorMarco,
      required this.esCasa,
      required this.dias,
      this.congelado = false,
      required this.heroTag,
      required this.onFotoTap,
      required this.onCambiarFoto,
      this.puedeCambiarFoto = true,
      this.fotoOcupada = false,
      this.fraccionPeriodo,
      this.periodoPausado = false,
      this.pagadoHastaTexto,
      this.telefonoTexto,
      this.estadoFoto,
      this.onReintentarFoto});

  /// La insignia de estado, con los textos de siempre.
  Widget _insignia(BuildContext context) {
    // Argón Clientes #3: con Casa manda el chip dorado;
    // la insignia de días no se pinta. Yunque de cambios
    // 1.31 (M1): `congelado` aquí es la fusión que pasa
    // la ficha (congelado viejo O pausa nueva en curso):
    // la insignia sigue diciendo «CONGELADO».
    if (!esCasa && congelado) {
      return const BadgeEstado(
          estado: EstadoMembresia.congelado, texto: 'CONGELADO');
    }
    if (!esCasa && dias == null) {
      return const BadgeEstado(
          estado: EstadoMembresia.sinPagos, texto: 'SIN PAGOS');
    }
    if (!esCasa) return BadgeEstado.desdeDias(dias!);
    // Casa en dorado. ARGON-FICHA-COMP (G11): el TEXTO
    // va por el rol de texto de la casa (alertaTexto:
    // ámbar oscuro en claro, brillante en oscuro) — el
    // brillante #F59E0B sobre su propio tinte en Modo
    // Sol daba ≈1,8:1, ilegible; el tinte y el borde
    // (relleno/gráfico) conservan el ámbar.
    return Container(
      // 1.38 (integración): el acolchado horizontal baja a
      // sm — en la columna de identidad de G11 (240 dp a
      // 360 de pantalla) el chip con md desbordaba 7,8 px
      // con la etiqueta en w700 (cazado por fase4_ux04 al
      // integrar; en la banda ancha de la 1.37 cabía).
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: 5),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadio.circular),
        border: Border.all(
            color: AppColores.alerta.withValues(alpha: 0.75)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.home_rounded,
              size: 15, color: AppColores.alertaTexto(context)),
          const SizedBox(width: 8),
          // Con la escala de fuente al máximo la etiqueta
          // se elide antes que desbordar la fila (integración)
          // y su color es el rol de texto de la casa
          // (ARGON-FICHA-COMP: alertaTexto, legible AA).
          Flexible(
            child: Text('Cuenta a la Casa',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTexto.etiqueta.copyWith(
                    color: AppColores.alertaTexto(context),
                    fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// El avatar de la identidad (1.38, G11): la foto del
  /// cliente como miniatura circular de 80 dp con el
  /// anillo del color de estado; sin foto, el logo del
  /// gym como miniatura sobre grafito — el respaldo
  /// discreto de la casa (137-16: el logo, no el rayo ni
  /// las iniciales), ya no un fondo gigante tras el
  /// texto. Con foto, el toque la ve en grande y el Hero
  /// vuela desde el avatar de la lista (mismo proveedor
  /// acotado a 720 que el origen: el vuelo no
  /// re-decodifica).
  Widget _avatar(BuildContext context) {
    const double d = 80;
    final Widget imagen = foto != null
        ? Image(
            image: providerFotoAcotada(FileImage(foto!), ancho: 720),
            width: d,
            height: d,
            fit: BoxFit.cover)
        : Image.asset('assets/logo.jpg',
            width: d,
            height: d,
            fit: BoxFit.cover,
            // Como en el login (1.36 H-C1): si el logo
            // faltara, un rayo de marca sobre grafito, no
            // un error crudo.
            errorBuilder: (_, __, ___) => Container(
                width: d,
                height: d,
                color: AppColores.grafitoTactico,
                child: const Icon(Icons.bolt_rounded,
                    size: 40, color: AppColores.naranja)));
    final Widget redondo = Container(
      width: d + 4,
      height: d + 4,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: colorMarco, width: 2),
      ),
      child: ClipOval(child: imagen),
    );
    final Widget conHero = heroTag == null
        ? redondo
        : Hero(
            tag: heroTag!,
            flightShuttleBuilder: shuttleHeroAvatar,
            placeholderBuilder: placeholderHeroCredencial,
            child: redondo,
          );
    // FOTO-IMPL-4: la etiqueta compacta de confirmación va
    // SOBRE la foto, al pie del avatar, y solo desaparece
    // cuando el servidor confirma (estadoFoto == null).
    Widget conEtiqueta = conHero;
    if (foto != null && estadoFoto != null) {
      final esError = estadoFoto == 'error';
      final texto = esError
          ? 'Error · Reintentar'
          : estadoFoto == 'subiendo'
              ? 'Subiendo…'
              : estadoFoto == 'confirmando'
                  ? 'Confirmando…'
                  : 'En cola';
      final chip = Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.sm, vertical: 2),
        decoration: BoxDecoration(
          color: esError
              ? AppColores.error
              : AppColores.grafitoTactico.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(AppRadio.circular),
        ),
        child: Text(texto,
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSobreOscuro,
                fontWeight: FontWeight.w600),
            maxLines: 1),
      );
      conEtiqueta = Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          conHero,
          Positioned(
            bottom: -6,
            child: esError && onReintentarFoto != null
                ? GestureDetector(
                    onTap: onReintentarFoto, child: chip)
                : chip,
          ),
        ],
      );
    }
    if (foto == null) return conEtiqueta;
    // 1.36 H-C1 (136-505): la foto ampliable se anuncia
    // como botón «Ver foto».
    return Semantics(
      button: true,
      label: 'Ver foto',
      child: GestureDetector(onTap: onFotoTap, child: conEtiqueta),
    );
  }

  /// El botón de la foto, como pastilla junto a la
  /// insignia: mismo texto («Añadir foto» / «Cambiar
  /// foto»), mismo candado sin permiso y mismo
  /// indicador en curso.
  Widget _botonFoto(BuildContext context) {
    // 1.39 (GC-14): en tema oscuro la pastilla de grafito
    // fijo al 62 % se fundía con la tarjeta y el botón
    // perdía su contorno: superficie del tema + borde con
    // el token de borde. En claro se conserva la pastilla
    // grafito pensada para vivir sobre la foto.
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final boton = Material(
      color: oscuro
          ? AppColores.superficie(context)
          : AppColores.grafitoTactico.withValues(alpha: 0.62),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadio.circular),
        side: BorderSide(color: AppColores.borde(context)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadio.circular),
        onTap: (puedeCambiarFoto && !fotoOcupada)
            ? onCambiarFoto
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md),
          child: SizedBox(
            // 1.36 FICHA (136-228): objetivo táctil de
            // 48 dp, el mínimo que la propia ficha impone
            // a sus pestañas.
            height: 48,
            child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (fotoOcupada)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColores.textoSobreOscuro),
                )
              else
                Icon(
                    puedeCambiarFoto
                        ? Icons.photo_camera_rounded
                        : Icons.lock_rounded,
                    size: 18,
                    color: AppColores.textoSobreOscuro),
              const SizedBox(width: 8),
              // 1.38 (integración): a escala de fuente 2× la
              // etiqueta no cabe en la columna de identidad
              // de G11 y la fila desbordaba (104 px, cazado
              // por fase4_ux04 al integrar): la etiqueta se
              // encoge (scaleDown, el patrón de G14) antes
              // que romper la fila.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                      foto == null ? 'Añadir foto' : 'Cambiar foto',
                      maxLines: 1,
                      softWrap: false,
                      style: AppTexto.etiqueta.copyWith(
                          color: AppColores.textoSobreOscuro,
                          fontWeight: FontWeight.w600)),
                ),
              ),
            ],
            ),
          ),
        ),
      ),
    );
    // 1.36 H-C1 (136-504): sin permiso, el botón
    // deshabilitado lo EXPLICA con su tooltip.
    if (!puedeCambiarFoto) {
      return Tooltip(
        message: 'Sin permiso para cambiar la foto',
        child: boton,
      );
    }
    return boton;
  }

  /// Una celda de la tira de datos clave.
  Widget _datoTira(BuildContext context, String etiqueta, String valor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(etiqueta,
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context))),
        const SizedBox(height: 2),
        // 1.36 (136-307/317): el dato de la tira (p. ej. la
        // fecha de «Pagado hasta») no se elide: crece.
        Text(valor,
            style: AppTexto.cuerpo
                .copyWith(fontWeight: FontWeight.w700),
            maxLines: 2),
      ],
    );
  }

  String get _diasTexto {
    if (esCasa) return 'Sin vencimiento';
    if (congelado) return 'En congelación';
    final d = dias;
    if (d == null) return 'Sin pagos';
    if (d == 0) return 'Vence hoy';
    if (d > 0) return d == 1 ? 'Queda 1 día' : 'Quedan $d días';
    return d == -1 ? 'Vencido hace 1 día' : 'Vencido hace ${-d} días';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        borderRadius: BorderRadius.circular(AppRadio.lg),
        border: Border.all(color: AppColores.borde(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // La fila de identidad (1.38, G11): avatar en
          // miniatura a la izquierda; nombre e insignia
          // sobre la superficie limpia de la tarjeta, con
          // el contraste del tema; el botón de foto junto
          // a la insignia. Sin banda ni velo: ningún texto
          // se pinta sobre imagen ocupada y la fila mide
          // lo que mide su contenido (con la escala de
          // fuente crece en vez de recortar).
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.md,
                AppEspacio.md, AppEspacio.md, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _avatar(context),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(nombre,
                          style: AppTexto.displayPequeno,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      const SizedBox(height: AppEspacio.sm),
                      // Insignia y botón de foto en una
                      // fila que envuelve: a escala grande
                      // el botón baja bajo la insignia en
                      // vez de desbordar la fila.
                      Wrap(
                        spacing: AppEspacio.sm,
                        runSpacing: AppEspacio.xs,
                        crossAxisAlignment:
                            WrapCrossAlignment.center,
                        children: [
                          _insignia(context),
                          _botonFoto(context),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // La tira de datos clave bajo la identidad.
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            child: Row(
              // ARGON-FICHA-COMP (G11): alineadas
              // arriba — si un valor envuelve a dos
              // líneas («Vencido hace 14 días»), las
              // etiquetas de las demás celdas no se
              // desplazan al centro.
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                    child: _datoTira(context, 'Pagado hasta',
                        pagadoHastaTexto ?? '—')),
                Expanded(
                    child: _datoTira(
                        context, 'Días que quedan', _diasTexto)),
                if (telefonoTexto != null)
                  Expanded(
                      child: _datoTira(
                          context, 'Teléfono', telefonoTexto!)),
              ],
            ),
          ),
          // El progreso del período, al pie de la tarjeta
          // (hereda el anillo): animado hasta su valor,
          // como el anillo al volver de un cobro. Sin
          // período, la línea plana del color de estado
          // (el viejo anillo plano). Hasta la 1.37.1
          // cerraba la banda de la credencial; con la
          // fila de identidad (1.38, G11) cierra la
          // tarjeta, con la misma animación y semántica.
          fraccionPeriodo == null
              ? Container(height: 3, color: colorMarco)
              : TweenAnimationBuilder<double>(
                  duration: AppMovimiento.larga,
                  curve: AppMovimiento.curvaSuave,
                  tween: Tween<double>(
                      end: fraccionPeriodo!.clamp(0.0, 1.0)),
                  builder: (context, valor, _) => SizedBox(
                    height: 4,
                    child: LinearProgressIndicator(
                      // 1.36 H-C1 (136-506): la barra
                      // comunica su estado al lector de
                      // pantalla.
                      semanticsLabel:
                          'Progreso del período: $_diasTexto',
                      semanticsValue:
                          '${(valor * 100).round()}%',
                      value: valor,
                      backgroundColor: AppColores.grafitoTactico
                          .withValues(alpha: 0.35),
                      valueColor: AlwaysStoppedAnimation(
                          periodoPausado
                              ? AppColores.bannerGrisB
                              : colorMarco),
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}

class FilaInfoFicha extends StatelessWidget {
  final IconData icono;
  final String etiqueta;
  final String valor;

  /// 1.36 H-B1 (136-507): la ÚLTIMA fila de su tarjeta no
  /// dibuja la hairline inferior (quedaba una raya pegada
  /// al borde de la tarjeta).
  final bool esUltima;

  const FilaInfoFicha(
      {super.key,
      required this.icono,
      required this.etiqueta,
      required this.valor,
      this.esUltima = false});

  @override
  Widget build(BuildContext context) {
    // Etapa 4 · F3: hairline inferior sutil entre filas.
    return Container(
      decoration: BoxDecoration(
        border: esUltima
            ? null
            : Border(
                bottom: BorderSide(
                    color: AppColores.borde(context)
                        .withValues(alpha: 0.5)),
              ),
      ),
      padding: const EdgeInsets.symmetric(
          vertical: AppEspacio.sm),
      child: Row(
        children: [
          Icon(icono,
              color: AppColores.textoSecundario(context), size: 20),
          const SizedBox(width: AppEspacio.md),
          Expanded(
              child: Text(etiqueta,
                  style: AppTexto.cuerpo)),
          // 1.25 T16: el valor tiene su propio espacio
          // (flex 2) y envuelve en vez de apretar la
          // etiqueta o desbordar con la letra grande del
          // sistema (tarifa especial y Plus son largos).
          Expanded(
            flex: 2,
            child: Text(valor,
                style: AppTexto.cuerpo.copyWith(
                    fontWeight: FontWeight.w600),
                textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}

class BarraMesFicha extends StatelessWidget {
  /// Fecha (cruda) del primer pago del período; null si
  /// no hay pagos.
  final String? fechaInicioRaw;

  /// pagado_hasta crudo del cliente.
  final String? pagadoHastaRaw;

  /// 1.25 T13: membresía congelada — la barra se pinta en
  /// pausa (gris) y el texto lo explica: el vencimiento no
  /// está corriendo.
  final bool pausada;

  const BarraMesFicha(
      {super.key,
      this.fechaInicioRaw,
      this.pagadoHastaRaw,
      this.pausada = false});

  @override
  Widget build(BuildContext context) {
    // 1.25 T53: el cálculo vive en progresoPeriodoFicha
    // (lo comparten la barra, el anillo del avatar y la
    // línea de texto de la ficha).
    final prog = progresoPeriodoFicha(
        fechaInicioRaw: fechaInicioRaw,
        pagadoHastaRaw: pagadoHastaRaw);
    if (prog == null) {
      return const SizedBox.shrink();
    }
    final frac = prog.frac;
    final diasRest = prog.diasRest;
    final total = prog.totalDias;
    final color = pausada
        ? AppColores.bannerGrisB
        : diasRest < 0
            ? AppColores.error
            : diasRest <= 7
                ? AppColores.alerta
                : AppColores.exito;
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadio.circular),
            // 1.36 H-B1 (136-513): la barra CRECE animada
            // hasta su fracción (antes saltaba al valor).
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: frac),
              duration: AppMovimiento.media,
              curve: AppMovimiento.curva,
              builder: (ctx, v, hijo) => LinearProgressIndicator(
                value: v,
                minHeight: 8,
                backgroundColor:
                    AppColores.borde(context).withValues(alpha: 0.3),
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            pausada
                ? 'Período de congelación: mensualidad congelada '
                    '(el vencimiento no corre)'
                : diasRest < 0
                    ? 'Vencido hace ${-diasRest} día${-diasRest == 1 ? '' : 's'}'
                    : diasRest == 0
                        ? 'Vence hoy'
                        // 1.25 T117 (F1-31): el texto dice
                        // el período REAL por su duración
                        // (la barra también sirve a la
                        // semana de 7 y la quincena de 15:
                        // antes todo era «del mes pagado»).
                        : 'Quedan $diasRest días '
                            '${total <= 7 ? 'de la semana pagada' : total <= 15 ? 'de la quincena pagada' : total <= 31 ? 'del mes pagado' : 'del período pagado'}',
            style: AppTexto.secundario,
          ),
        ],
      ),
    );
  }
}

class Resumen360Ficha extends StatelessWidget {
  /// Agregados precalculados por la ficha (D-13).
  final ({int n, double total, String metodoTop}) resumen;

  /// 1.25 T55: montos de los últimos cobros en orden
  /// cronológico para el mini-gráfico de regularidad.
  /// Vacía o con un solo pago: no se pinta gráfico.
  final List<double> serieMontos;

  /// 1.30 FICHA-05: comprado de por vida (suplementos +
  /// servicios), precalculado por la ficha. Sin compras
  /// (ambos en 0), la línea no se pinta.
  final ({double cup, double usd}) compradoVida;

  const Resumen360Ficha(
      {super.key,
      required this.resumen,
      this.serieMontos = const [],
      this.compradoVida = const (cup: 0, usd: 0)});

  @override
  Widget build(BuildContext context) {
    // Argón #7B-7: la cortesía (regalo, monto 0) no es un pago ni
    // un método preferido. D-13 (1.21): los agregados vienen
    // precalculados de _cargar (_resumenPagos), no se recorren
    // en cada build.
    final total = resumen.total;
    final metodoTop = resumen.metodoTop;
    return Padding(
      padding:
          const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        color:
            AppColores.naranja.withValues(alpha: 0.08),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
          mainAxisAlignment:
              MainAxisAlignment.spaceAround,
          children: [
            // 1.36 H-C1 (136-508): cada cifra va en
            // Expanded con FittedBox (una cifra larga se
            // encoge, no desborda) y el total se formatea
            // con fmtMonto, como el resto de la ficha.
            Expanded(
              child: Column(
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('${resumen.n}',
                        style: AppTexto.displayPequeno
                            .copyWith(
                                color:
                                    AppColores.naranja)),
                  ),
                  const Text('pagos',
                      style: AppTexto.secundario),
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(fmtMonto(total),
                        style: AppTexto.displayPequeno
                            .copyWith(
                                color:
                                    AppColores.naranja)),
                  ),
                  const Text('CUP total',
                      style: AppTexto.secundario),
                ],
              ),
            ),
            if (metodoTop.isNotEmpty)
              Column(
                children: [
                  Icon(
                      metodoTop == 'efectivo'
                          ? Icons.payments_rounded
                          : Icons.smartphone_rounded,
                      color: AppColores.textoSecundario(context),
                      size: 28),
                  const Text('prefiere',
                      style: AppTexto.secundario),
                ],
              ),
              ],
            ),
            // 1.30 FICHA-05: lo comprado de por vida, en
            // una línea — el Resumen contaba lo PAGADO de
            // mensualidad y las compras no salían en
            // ningún total de la ficha.
            if (compradoVida.cup > 0 || compradoVida.usd > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Comprado en total: ${fmtMonto(compradoVida.cup)} CUP'
                  '${compradoVida.usd > 0 ? ' · ${fmtMonto(compradoVida.usd)} USD' : ''}',
                  style: AppTexto.secundario,
                  textAlign: TextAlign.center,
                ),
              ),
            // 1.25 T55: con menos de 2 cobros no hay
            // regularidad que enseñar.
            if (serieMontos.length >= 2) _miniGrafico(context),
          ],
        ),
      ),
    );
  }

  /// 1.25 T55: las barritas de los últimos cobros bajo las
  /// cifras — la regularidad del pago se ve de un vistazo.
  Widget _miniGrafico(BuildContext context) {
    final maximo = serieMontos.fold<double>(
        0, (m, v) => v > m ? v : m);
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 30,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < serieMontos.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 2),
                      child: Container(
                        height: maximo > 0
                            ? 4 + 26 * (serieMontos[i] / maximo)
                            : 4,
                        decoration: BoxDecoration(
                          color: i == serieMontos.length - 1
                              ? AppColores.naranja
                              : AppColores.naranja
                                  .withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(
                              AppRadio.sm),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
              'Últimos ${serieMontos.length} cobros · '
              'el más reciente, a la derecha',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }
}

/// 1.30 (Oleada 10, FICHA-09): normaliza un texto para
/// buscar en el historial: minúsculas y sin tildes (la
/// ñ se pliega a n). Pura.
String normalizarBusquedaFicha(String s) {
  var r = s.toLowerCase();
  const mapa = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
    'ñ': 'n',
  };
  mapa.forEach((k, v) => r = r.replaceAll(k, v));
  return r;
}

/// 1.30 (Oleada 10, FICHA-09): ¿coincide una entrada del
/// historial con la consulta? Todos los términos de
/// texto deben aparecer en el título, el subtítulo o el
/// trailing de la entrada — o, si es un pago, en su
/// método, su período o su estado de conciliación (así
/// «transferencia» y «por comprobar» encuentran sus
/// pagos). Los dígitos de la consulta (un monto) se
/// comprueban aparte contra los dígitos del trailing y
/// del monto: buscar «2500» encuentra el cobro de
/// 2 500 aunque el texto lo separa con espacio. Pura.
bool entradaCoincideBusquedaHistorial(
    Map<String, dynamic> e, String consulta) {
  final q = normalizarBusquedaFicha(consulta).trim();
  if (q.isEmpty) return true;
  final pago = e['pago'] as Map<String, dynamic>?;
  final pajar = normalizarBusquedaFicha(<String>[
    '${e['titulo'] ?? ''}',
    '${e['subtitulo'] ?? ''}',
    '${e['trailing'] ?? ''}',
    if (pago != null) ...[
      '${pago['metodo'] ?? ''}',
      '${pago['periodo'] ?? ''}',
      etiquetaConciliacion(estadoConciliacion(pago)),
    ],
  ].join(' '));
  for (final t in q.split(RegExp(r'\s+'))) {
    if (t.isEmpty) continue;
    // Los términos de solo dígitos los juzga la
    // comparación de montos de abajo.
    if (RegExp(r'^\d+$').hasMatch(t)) continue;
    if (!pajar.contains(t)) return false;
  }
  final digitosQ = q.replaceAll(RegExp(r'\D'), '');
  if (digitosQ.isNotEmpty) {
    // 1.36 H-C1 (136-503): el monto se compara por TOKEN
    // completo (cada grupo de dígitos de las fuentes),
    // no por subcadena: «2500» ya no caza «12500».
    final fuentes = <String>[
      '${e['trailing'] ?? ''}',
      if (pago != null) '${pago['monto'] ?? ''}',
      if (e['montoVenta'] != null) '${e['montoVenta']}',
    ];
    final tokens = <String>{
      for (final f in fuentes)
        for (final m in RegExp(r'\d+').allMatches(f)) m.group(0)!,
    };
    final qNum = int.tryParse(digitosQ);
    final coincide = tokens.contains(digitosQ) ||
        (qNum != null &&
            tokens.any((tk) => int.tryParse(tk) == qNum));
    if (!coincide) return false;
  }
  return true;
}

class TarjetaHistorialFicha extends StatefulWidget {
  final List<Map<String, dynamic>> entradas;
  final String filtro;
  final ValueChanged<String> onFiltro;
  final List<Map<String, dynamic>> serviciosHist;
  final int clienteId;
  final bool esAdmin;
  final bool esOwner;
  final void Function(Map<String, dynamic>) onReenviarRecibo;
  final void Function(String) onVerComprobante;
  final void Function(Map<String, dynamic>) onCorregirPago;
  final void Function(Map<String, dynamic>) onConciliar;

  /// 1.29 (FB-03 · D-B1-04): pie «Ver pagos anteriores». No
  /// nulo SOLO mientras la tarjeta enseña la muestra reciente
  /// (10 pagos / 20 ventas): el pie lo dice y el botón pide a
  /// la ficha la historia completa del espejo local.
  final VoidCallback? onVerAnteriores;

  const TarjetaHistorialFicha(
      {super.key,
      required this.entradas,
      required this.filtro,
      required this.onFiltro,
      required this.serviciosHist,
      required this.clienteId,
      required this.esAdmin,
      required this.esOwner,
      required this.onReenviarRecibo,
      required this.onVerComprobante,
      required this.onCorregirPago,
      required this.onConciliar,
      this.onVerAnteriores});

  @override
  State<TarjetaHistorialFicha> createState() =>
      _TarjetaHistorialFichaState();
}

class _TarjetaHistorialFichaState extends State<TarjetaHistorialFicha> {
  // 1.25 T117 (F1-38): el historial ya no se pinta entero.
  // 1.25 T56: el tope con «Ver todo» lo sustituye el
  // plegado por meses — cada mes es una sección con su
  // cabecera (conteo y suma de pagos) que se abre y se
  // cierra; el mes más reciente empieza abierto.
  Set<String> _mesesAbiertos = {};

  // 1.36 FICHA (136-207): la agrupación por mes (5
  // pasadas por mes) se memoiza por identidad de las
  // entradas + filtro: un build que no cambia los datos
  // (un setState vecino, el buscador pintando) no repite
  // el trabajo entero por tecla.
  List<Map<String, dynamic>>? _entradasMemoFicha;
  String? _filtroMemoFicha;
  List<
      ({
        String clave,
        String titulo,
        List<Map<String, dynamic>> entradas,
        int nPagos,
        double sumaPagos,
        int nVentas,
        double sumaVentasCup,
        double sumaVentasUsd
      })>?
      _gruposMemoFicha;

  // 1.30 (Oleada 10, FICHA-09): el buscador del historial
  // (controlador propio de la tarjeta, con su dispose).
  final _busquedaCtrl = TextEditingController();
  String _busqueda = '';

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TarjetaHistorialFicha old) {
    super.didUpdateWidget(old);
    if (old.filtro != widget.filtro ||
        old.clienteId != widget.clienteId) {
      _mesesAbiertos = {};
    }
    if (old.clienteId != widget.clienteId) {
      // Otra ficha: la búsqueda anterior no era suya.
      _busqueda = '';
      _busquedaCtrl.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final entradas = widget.entradas;
    final filtro = widget.filtro;
    final todas = switch (filtro) {
      'pagos' => entradas.where((e) => e['tipo'] == 'pago').toList(),
      'ventas' => entradas.where((e) => e['tipo'] == 'venta').toList(),
      _ => entradas,
    };
    // 1.25 T117 (F1-37): la deuda de fiado NO es un evento
    // más del historial: va FIJADA arriba con cualquier
    // filtro (antes se hundía al final por no tener fecha
    // y desaparecía al filtrar por pagos o ventas). OJO: los
    // fiados salen de `entradas`, NO de `todas` — extraerlos
    // tras el filtro los volvía a esconder con «pagos» o
    // «ventas» activos (lo cazó el test de T117).
    final fiados = entradas.where((e) => e['tipo'] == 'fiado').toList();
    final resto =
        todas.where((e) => e['tipo'] != 'fiado').toList();
    // 1.25 T56: el resto va agrupado por mes (los fiados
    // siguen fijados arriba, fuera de los grupos).
    // 136-207: agrupación memoizada (ver campos arriba).
    final List<
      ({
        String clave,
        String titulo,
        List<Map<String, dynamic>> entradas,
        int nPagos,
        double sumaPagos,
        int nVentas,
        double sumaVentasCup,
        double sumaVentasUsd
      })>
        grupos;
    if (identical(widget.entradas, _entradasMemoFicha) &&
        widget.filtro == _filtroMemoFicha &&
        _gruposMemoFicha != null) {
      grupos = _gruposMemoFicha!;
    } else {
      grupos = gruposHistorialPorMes(resto);
      _entradasMemoFicha = widget.entradas;
      _filtroMemoFicha = widget.filtro;
      _gruposMemoFicha = grupos;
    }
    // 1.30 (Oleada 10, FICHA-09): con búsqueda activa la
    // lista deja de agruparse por meses: salen las
    // coincidencias en plano, dentro del filtro activo
    // (`todas` ya lo respeta; con «Todo» incluye los
    // fiados fijados si coinciden).
    final buscando = _busqueda.trim().isNotEmpty;
    final coincidencias = buscando
        ? todas
            .where((e) =>
                entradaCoincideBusquedaHistorial(e, _busqueda))
            .toList()
        : const <Map<String, dynamic>>[];
    if (_mesesAbiertos.isEmpty && grupos.isNotEmpty) {
      _mesesAbiertos = {grupos.first.clave};
    }
    final visibles = fiados;
    Widget chipFiltro(String valor, String texto) {
      final activo = filtro == valor;
      return ChoiceChip(
        label: Text(texto),
        selected: activo,
        onSelected: (_) => widget.onFiltro(valor),
      );
    }

    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child:
                    Text('Historial', style: AppTexto.titulo),
              ),
              // T24 (1.20): estado de cuenta del cliente.
              IconButton(
                tooltip: 'Estado de cuenta',
                icon: const Icon(
                    Icons.receipt_long_rounded, size: 22),
                onPressed: () => Navigator.push(
                  context,
                  RutaIron(
                    builder: (_) => EstadoCuentaScreen(
                        clienteId: widget.clienteId),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          Wrap(
            spacing: 8,
            children: [
              chipFiltro('todo', 'Todo'),
              chipFiltro('pagos', 'Solo pagos'),
              chipFiltro('ventas', 'Solo ventas'),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          // 1.30 (Oleada 10, FICHA-09): buscar dentro del
          // historial — por texto (concepto, método,
          // «transferencia», «por comprobar»…) o por
          // monto. No bloquea nada: es un filtro más.
          TextField(
            controller: _busquedaCtrl,
            decoration: InputDecoration(
              // 1.36 H-B1 (136-509): etiqueta PERSISTENTE
              // (con texto, el hint desaparece y el campo
              // queda sin nombre) y tooltip en el botón de
              // limpiar.
              labelText: 'Buscar en el historial',
              hintText: 'Buscar en el historial…',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _busqueda.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpiar búsqueda',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _busquedaCtrl.clear();
                        setState(() => _busqueda = '');
                      },
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _busqueda = v),
          ),
          // v1.8.1 (idea de Jc): acumulado de servicios, solo
          // cuando se ven ventas.
          if (widget.serviciosHist.isNotEmpty && filtro != 'pagos')
            Builder(builder: (_) {
              final r = servicios_svc
                  .resumenServiciosDeCliente(widget.serviciosHist);
              final partes = <String>[
                if (r.dosis > 0) '${r.dosis} dosis',
                if (r.pomos > 0) '${r.pomos} pomos de agua',
                if (r.importe > 0)
                  '${fmtMonto(r.importe)} CUP en compras',
              ];
              if (partes.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Acumulado: ${partes.join(' · ')}',
                  style: AppTexto.secundario,
                ),
              );
            }),
          const SizedBox(height: AppEspacio.sm),
          // 1.25 T56: el vacío es de la tarjeta entera (sin
          // fiados fijados y sin ningún mes).
          if (!buscando && visibles.isEmpty && grupos.isEmpty)
            EstadoVacio(
              icono: Icons.history_rounded,
              // F1-38: en «Todo» no hay «otro filtro» que
              // probar: el vacío dice lo que es.
              titulo: filtro == 'todo'
                  ? 'Sin movimientos todavía'
                  : 'Sin movimientos en este filtro',
              subtitulo: filtro == 'todo'
                  ? 'Cuando haya pagos o ventas, salen aquí.'
                  : 'Prueba con otro filtro.',
            ),
          for (var i = 0; !buscando && i < visibles.length; i++)
            FilaTimelineFicha(
                e: visibles[i],
                esUltima: false,
                esAdmin: widget.esAdmin,
                esOwner: widget.esOwner,
                onReenviarRecibo: widget.onReenviarRecibo,
                onVerComprobante: widget.onVerComprobante,
                onCorregirPago: widget.onCorregirPago,
                onConciliar: widget.onConciliar),
          // 1.30 (Oleada 10, FICHA-09): los resultados de
          // la búsqueda, en plano y con su conteo.
          if (buscando) ...[
            const SizedBox(height: AppEspacio.sm),
            if (coincidencias.isEmpty)
              EstadoVacio(
                icono: Icons.search_off_rounded,
                titulo:
                    'Sin resultados para «${_busqueda.trim()}»',
                subtitulo: 'Prueba con otro texto o un monto.',
              )
            else ...[
              Text(
                // 1.36 H-B1 (136-517): el resultado dice
                // su ÁMBITO (el filtro activo).
                '${coincidencias.length} '
                'resultado${coincidencias.length == 1 ? '' : 's'} '
                'para «${_busqueda.trim()}» '
                '${filtro == 'pagos' ? 'en Solo pagos' : filtro == 'ventas' ? 'en Solo ventas' : 'en Todo'}',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: AppEspacio.xs),
              for (var i = 0; i < coincidencias.length; i++)
                FilaTimelineFicha(
                    e: coincidencias[i],
                    esUltima: i == coincidencias.length - 1,
                    esAdmin: widget.esAdmin,
                    esOwner: widget.esOwner,
                    onReenviarRecibo: widget.onReenviarRecibo,
                    onVerComprobante: widget.onVerComprobante,
                    onCorregirPago: widget.onCorregirPago,
                    onConciliar: widget.onConciliar),
            ],
          ],
          // 1.25 T56: los meses, plegables. La cabecera
          // resume el mes (pagos y su suma) sin abrirlo.
          for (var g = 0; !buscando && g < grupos.length; g++) ...[
            // 1.36 H-B1 (136-510): la cabecera del mes se
            // anuncia como botón EXPANDIBLE.
            Semantics(
              button: true,
              expanded: _mesesAbiertos.contains(grupos[g].clave),
              label: grupos[g].titulo,
              child: InkWell(
              onTap: () => setState(() {
                if (_mesesAbiertos.contains(grupos[g].clave)) {
                  _mesesAbiertos.remove(grupos[g].clave);
                } else {
                  _mesesAbiertos.add(grupos[g].clave);
                }
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    vertical: AppEspacio.sm),
                child: Row(
                  children: [
                    // 136-514: el chevron GIRA al abrir.
                    AnimatedRotation(
                      turns:
                          _mesesAbiertos.contains(grupos[g].clave)
                              ? 0.25
                              : 0,
                      duration: AppMovimiento.corta,
                      child: Icon(Icons.chevron_right_rounded,
                          size: 20,
                          color:
                              AppColores.textoSecundario(context)),
                    ),
                    const SizedBox(width: AppEspacio.xs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text(grupos[g].titulo,
                              style: AppTexto.subtitulo),
                          Text(
                            textoResumenMesFicha(
                              nPagos: grupos[g].nPagos,
                              sumaPagos: grupos[g].sumaPagos,
                              nVentas: grupos[g].nVentas,
                              sumaVentasCup: grupos[g].sumaVentasCup,
                              sumaVentasUsd: grupos[g].sumaVentasUsd,
                              nMovimientos: grupos[g].entradas.length,
                            ),
                            style: AppTexto.metadato.copyWith(
                                color: AppColores.textoSecundario(
                                    context)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              ),
            ),
            // 136-514: el contenido del mes se despliega
            // con AnimatedSize, no de golpe.
            AnimatedSize(
              duration: AppMovimiento.media,
              curve: AppMovimiento.curva,
              alignment: Alignment.topCenter,
              child: _mesesAbiertos.contains(grupos[g].clave)
                  ? Column(
                      children: [
                        for (var i = 0;
                            i < grupos[g].entradas.length;
                            i++)
                          FilaTimelineFicha(
                              e: grupos[g].entradas[i],
                              esUltima: g == grupos.length - 1 &&
                                  i ==
                                      grupos[g].entradas.length -
                                          1,
                              esAdmin: widget.esAdmin,
                              esOwner: widget.esOwner,
                              onReenviarRecibo:
                                  widget.onReenviarRecibo,
                              onVerComprobante:
                                  widget.onVerComprobante,
                              onCorregirPago: widget.onCorregirPago,
                              onConciliar: widget.onConciliar),
                      ],
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
          // 1.29 (FB-03): el pie de la muestra — la tarjeta
          // declara que enseña una muestra y ofrece la
          // historia completa sin salir de la ficha.
          // 1.36 H-B1 (136-516): el pie sigue visible
          // DURANTE la búsqueda (es la vía de buscar en la
          // historia completa, no solo en la muestra).
          if (widget.onVerAnteriores != null) ...[
            const SizedBox(height: AppEspacio.sm),
            const Divider(height: 1),
            const SizedBox(height: AppEspacio.sm),
            // 136-512: las cifras del pie se adaptan al
            // filtro activo.
            Text(
              filtro == 'pagos'
                  ? 'Se muestran los últimos 10 pagos.'
                  : filtro == 'ventas'
                      ? 'Se muestran las últimas 20 ventas '
                          'de suplementos.'
                      : 'Se muestran los últimos 10 pagos y las '
                          'últimas 20 ventas de suplementos.',
              style: AppTexto.secundario,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('Ver pagos anteriores'),
                onPressed: widget.onVerAnteriores,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class FilaTimelineFicha extends StatelessWidget {
  final Map<String, dynamic> e;
  final bool esUltima;
  final bool esAdmin;
  final bool esOwner;
  final void Function(Map<String, dynamic>) onReenviarRecibo;
  final void Function(String) onVerComprobante;
  final void Function(Map<String, dynamic>) onCorregirPago;
  final void Function(Map<String, dynamic>) onConciliar;

  const FilaTimelineFicha(
      {super.key,
      required this.e,
      required this.esUltima,
      required this.esAdmin,
      required this.esOwner,
      required this.onReenviarRecibo,
      required this.onVerComprobante,
      required this.onCorregirPago,
      required this.onConciliar});

  @override
  Widget build(BuildContext context) {
    final color = e['color'] as Color;
    // W8: el recibo se puede reenviar en pagos reales (no
    // en cortesías ni en pagos en cero).
    final pagoFila = e['pago'] as Map<String, dynamic>?;
    final puedeRecibo = e['tipo'] == 'pago' &&
        pagoFila != null &&
        '${pagoFila['metodo'] ?? ''}' != 'cortesia' &&
        ((pagoFila['monto'] as num?) ?? 0) > 0;
    // F1 (1.20): comprobante adjunto a un pago por
    // transferencia (el uuid baja con el espejo del pago).
    final uuidComprobante = (pagoFila != null &&
            '${pagoFila['metodo'] ?? ''}' == 'transferencia')
        ? '${pagoFila['comprobante_uuid'] ?? ''}'
        : '';
    // T4 (1.20): estado de conciliación del pago (solo
    // tiene sentido en transferencias; en el resto da
    // 'no_aplica' y no se muestra nada).
    final estadoConcil = pagoFila == null
        ? 'no_aplica'
        : estadoConciliacion(pagoFila);
    final notaConcil =
        '${pagoFila?['conciliacion_nota'] ?? ''}'.trim();
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: color.withValues(alpha: 0.15),
                child: Icon(e['icono'] as IconData,
                    size: 18, color: color),
              ),
              if (!esUltima)
                Expanded(
                  child: Container(
                      width: 2, color: AppColores.borde(context)),
                ),
            ],
          ),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Padding(
              padding:
                  EdgeInsets.only(bottom: esUltima ? 0 : AppEspacio.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('${e['titulo']}',
                            style: AppTexto.cuerpo),
                      ),
                      // 1.36 H-C1 (136-511): el trailing va
                      // acotado (Flexible + FittedBox): con
                      // fuente grande ya no aprieta el título.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('${e['trailing'] ?? ''}',
                              style: AppTexto.cuerpo.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: AppColores.naranja)),
                        ),
                      ),
                      if (puedeRecibo)
                        IconButton(
                          tooltip: 'Reenviar recibo',
                          icon: const Icon(
                              Icons.share_rounded, size: 20),
                          onPressed: () =>
                              onReenviarRecibo(pagoFila),
                        ),
                      // 1.25 T16: las acciones SECUNDARIAS de
                      // la fila viven en un menú «⋮» (antes
                      // hasta 4 botones en la misma línea
                      // aplastaban el título con letra grande).
                      if (uuidComprobante.isNotEmpty ||
                          (e['tipo'] == 'pago' && esAdmin) ||
                          (e['tipo'] == 'pago' &&
                              pagoFila != null &&
                              '${pagoFila['metodo'] ?? ''}' ==
                                  'transferencia' &&
                              esOwner))
                        PopupMenuButton<String>(
                          popUpAnimationStyle: estiloAparicionMenu,
                          tooltip: 'Más acciones',
                          icon: const Icon(
                              Icons.more_vert_rounded, size: 20),
                          onSelected: (accion) {
                            switch (accion) {
                              case 'comprobante':
                                onVerComprobante(uuidComprobante);
                              case 'corregir':
                                onCorregirPago(e['pago']
                                    as Map<String, dynamic>);
                              case 'conciliar':
                                onConciliar(pagoFila!);
                            }
                          },
                          itemBuilder: (ctx) => [
                            if (uuidComprobante.isNotEmpty)
                              const PopupMenuItem(
                                value: 'comprobante',
                                child: Text('Ver comprobante'),
                              ),
                            if (e['tipo'] == 'pago' && esAdmin)
                              const PopupMenuItem(
                                value: 'corregir',
                                child: Text('Corregir pago'),
                              ),
                            // T4 (1.20): conciliar (solo el
                            // dueño; el servidor lo exige).
                            if (e['tipo'] == 'pago' &&
                                pagoFila != null &&
                                '${pagoFila['metodo'] ?? ''}' ==
                                    'transferencia' &&
                                esOwner)
                              const PopupMenuItem(
                                value: 'conciliar',
                                child:
                                    Text('Conciliar transferencia'),
                              ),
                          ],
                        ),
                    ],
                  ),
                  Text('${e['subtitulo']}',
                      style: AppTexto.secundario),
                  // T4 (1.20): chip de conciliación en pagos
                  // por transferencia (el histórico también se
                  // muestra: señala que nunca se comprobó; la
                  // bandeja del dueño lo excluye).
                  if (e['tipo'] == 'pago' &&
                      pagoFila != null &&
                      '${pagoFila['metodo'] ?? ''}' ==
                          'transferencia') ...[
                    const SizedBox(height: AppEspacio.xs),
                    ChipEstado.semantico(
                      texto: etiquetaConciliacion(estadoConcil),
                      significado:
                          significadoConciliacion(estadoConcil),
                    ),
                    if ((estadoConcil == 'problema' ||
                            estadoConcil == 'rechazada') &&
                        notaConcil.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                            top: AppEspacio.xs),
                        child: Text(
                          'Nota: $notaConcil',
                          style: AppTexto.metadato.copyWith(
                              color: AppColores.errorTexto(context)),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1.25 T53: el progreso del período pagado, calculado una
/// sola vez y compartido por la barra (BarraMesFicha), el
/// anillo del avatar de la cabecera y la línea de texto.
/// Null si no hay período válido (sin pagos, fechas cortas
/// o vencimiento no posterior al inicio).
({double frac, int diasRest, int totalDias})? progresoPeriodoFicha({
  required String? fechaInicioRaw,
  required String? pagadoHastaRaw,
}) {
  // 1.28 (M4-A3/R3M4-H4): fechas por el parser estricto y
  // conteo en UTC. tryParse normalizaba fechas inventadas y
  // el hoy LOCAL hacía que la barra discrepara un día de
  // diasRestantes/Plus en los días de cambio de hora.
  final ini = fechaIsoEstricta(fechaInicioRaw);
  final fin = fechaIsoEstricta(pagadoHastaRaw);
  if (ini == null || fin == null || !fin.isAfter(ini)) return null;
  final hoy = ahoraHabana();
  final hoyDia = DateTime.utc(hoy.year, hoy.month, hoy.day);
  final total = fin.difference(ini).inDays;
  var usado = hoyDia.difference(ini).inDays;
  if (usado < 0) usado = 0;
  if (usado > total) usado = total;
  return (
    frac: total == 0 ? 1.0 : usado / total,
    diasRest: fin.difference(hoyDia).inDays,
    totalDias: total,
  );
}

/// 1.25 T53: SOLO el texto del período (la barra la absorbió
/// el anillo del avatar de la cabecera): en pausa, vencido,
/// vence hoy o «Quedan N días de la semana/quincena/mes».
class LineaPeriodoFicha extends StatelessWidget {
  final String? fechaInicioRaw;
  final String? pagadoHastaRaw;
  final bool pausada;

  const LineaPeriodoFicha(
      {super.key,
      this.fechaInicioRaw,
      this.pagadoHastaRaw,
      this.pausada = false});

  @override
  Widget build(BuildContext context) {
    final prog = progresoPeriodoFicha(
        fechaInicioRaw: fechaInicioRaw,
        pagadoHastaRaw: pagadoHastaRaw);
    if (prog == null) return const SizedBox.shrink();
    final diasRest = prog.diasRest;
    final total = prog.totalDias;
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.xs),
      child: Text(
        pausada
            ? 'Período de congelación: mensualidad congelada '
                '(el vencimiento no corre)'
            : diasRest < 0
                ? 'Vencido hace ${-diasRest} día${-diasRest == 1 ? '' : 's'}'
                : diasRest == 0
                    ? 'Vence hoy'
                    : 'Quedan $diasRest días '
                        '${total <= 7 ? 'de la semana pagada' : total <= 15 ? 'de la quincena pagada' : total <= 31 ? 'del mes pagado' : 'del período pagado'}',
        style: AppTexto.secundario,
      ),
    );
  }
}


/// 1.25 T56: agrupa las entradas del historial por mes
/// (clave AAAA-MM de su fecha), en el orden en que llegan
/// (descendente). Cada grupo resume sus pagos: conteo y
/// suma de montos (las cortesías suman su 0). Sin fecha
/// válida: grupo final «Sin fecha».
/// 1.30 FICHA-05: cada grupo suma TAMBIÉN sus ventas
/// (conteo y monto por moneda) desde los campos
/// estructurados de la entrada ('montoVenta'/'monedaVenta'
/// que pone _construirEntradas; un montoVenta null — el
/// servicio de Cuenta a la Casa — no es venta y no cuenta).
List<
    ({
      String clave,
      String titulo,
      int nPagos,
      double sumaPagos,
      int nVentas,
      double sumaVentasCup,
      double sumaVentasUsd,
      List<Map<String, dynamic>> entradas
    })> gruposHistorialPorMes(List<Map<String, dynamic>> entradas) {
  const meses = [
    '',
    'Enero',
    'Febrero',
    'Marzo',
    'Abril',
    'Mayo',
    'Junio',
    'Julio',
    'Agosto',
    'Septiembre',
    'Octubre',
    'Noviembre',
    'Diciembre',
  ];
  final orden = <String>[];
  final porClave = <String, List<Map<String, dynamic>>>{};
  for (final e in entradas) {
    final fecha = '${e['fecha'] ?? ''}';
    // 1.36 H-C1 (136-502): la clave solo vale si es
    // AAAA-MM con mes 1–12; una fecha corrupta («2026-13»)
    // cae a «Sin fecha» en vez de indexar fuera de rango
    // o titular un mes vacío.
    var clave = '';
    if (fecha.length >= 7 && fecha[4] == '-') {
      final mes = int.tryParse(fecha.substring(5, 7));
      final anio = int.tryParse(fecha.substring(0, 4));
      if (mes != null && mes >= 1 && mes <= 12 && anio != null) {
        clave = fecha.substring(0, 7);
      }
    }
    if (!porClave.containsKey(clave)) {
      porClave[clave] = [];
      orden.add(clave);
    }
    porClave[clave]!.add(e);
  }
  return [
    for (final clave in orden)
      (
        clave: clave,
        titulo: clave.isEmpty
            ? 'Sin fecha'
            : '${meses[int.tryParse(clave.substring(5, 7)) ?? 0]} '
                '${clave.substring(0, 4)}',
        nPagos: porClave[clave]!
            .where((e) => e['tipo'] == 'pago')
            .length,
        sumaPagos: porClave[clave]!
            .where((e) => e['tipo'] == 'pago')
            .fold<double>(
                0,
                (s, e) =>
                    s +
                    (((e['pago'] as Map<String, dynamic>?)?['monto']
                            as num?)
                        ?.toDouble() ??
                    0)),
        nVentas: porClave[clave]!
            .where((e) => e['tipo'] == 'venta' && e['montoVenta'] != null)
            .length,
        sumaVentasCup: porClave[clave]!
            .where((e) =>
                e['tipo'] == 'venta' &&
                e['montoVenta'] != null &&
                '${e['monedaVenta'] ?? 'CUP'}' != 'USD')
            .fold<double>(
                0, (s, e) => s + ((e['montoVenta'] as num?)?.toDouble() ?? 0)),
        sumaVentasUsd: porClave[clave]!
            .where((e) =>
                e['tipo'] == 'venta' &&
                e['montoVenta'] != null &&
                '${e['monedaVenta'] ?? 'CUP'}' == 'USD')
            .fold<double>(
                0, (s, e) => s + ((e['montoVenta'] as num?)?.toDouble() ?? 0)),
        entradas: porClave[clave]!,
      ),
  ];
}

/// 1.30 FICHA-05: lo comprado DE POR VIDA por el cliente
/// (suplementos + servicios), por moneda — la línea
/// «Comprado en total» del Resumen 360. Los servicios
/// suman con el agregado de la casa
/// (resumenServiciosDeCliente: Cuenta a la Casa fuera y
/// reversos neteados por su signo).
({double cup, double usd}) totalesCompradoVida(
    List<Map<String, dynamic>> suplementos,
    List<Map<String, dynamic>> serviciosHist) {
  var cup = 0.0;
  var usd = 0.0;
  for (final s in suplementos) {
    // G#15 (Hy4): el total REGISTRADO de la venta (la
    // columna `total` si la fila la trae; si no,
    // precio×cantidad), no el precio unitario suelto:
    // con el unitario, «Comprado en total» mentía en
    // toda venta de más de una unidad.
    final m = totalVentaRegistrado(s);
    if ('${s['moneda'] ?? 'CUP'}' == 'USD') {
      usd += m;
    } else {
      cup += m;
    }
  }
  cup += servicios_svc.resumenServiciosDeCliente(serviciosHist).importe;
  return (cup: cup, usd: usd);
}

/// Texto de la cabecera de un mes del historial (1.25 T56
/// + 1.30 FICHA-05): «3 pagos · 7500 CUP — 5 ventas ·
/// 2900 CUP» cuando hay de ambos; solo la parte que tenga
/// dato; sin pagos ni ventas, el conteo de movimientos.
String textoResumenMesFicha({
  required int nPagos,
  required double sumaPagos,
  required int nVentas,
  required double sumaVentasCup,
  required double sumaVentasUsd,
  required int nMovimientos,
}) {
  final partes = <String>[
    if (nPagos > 0)
      '$nPagos pago${nPagos == 1 ? '' : 's'} · ${fmtMonto(sumaPagos)} CUP',
    if (nVentas > 0)
      '$nVentas venta${nVentas == 1 ? '' : 's'} · ${fmtMonto(sumaVentasCup)} CUP'
          '${sumaVentasUsd > 0 ? ' · ${fmtMonto(sumaVentasUsd)} USD' : ''}',
  ];
  if (partes.isEmpty) {
    return '$nMovimientos movimiento${nMovimientos == 1 ? '' : 's'}';
  }
  return partes.join(' — ');
}

/// 1.28 (M4-C2): entrada de UNA sección de la ficha
/// perezosa — fundido corto con un levante mínimo,
/// escalonado por posición, SOLO la primera vez que la
/// sección entra en pantalla en esta visita. La ficha
/// guarda las claves ya animadas ([yaAnimadas]): al
/// desmontarse y volver a montarse haciendo scroll, la
/// sección entra DIRECTA, sin re-animar (la ficha deja de
/// sentirse una página que «carga» en cada vaivén).
/// Respeta «reducir movimiento» del sistema: con la
/// opción activa no hay animación alguna. El único estado
/// que guarda es el de esta animación de presentación.
class EntradaSeccionFicha extends StatefulWidget {
  final String claveSeccion;
  final int indice;
  final Set<String> yaAnimadas;
  final Widget child;

  const EntradaSeccionFicha({
    super.key,
    required this.claveSeccion,
    required this.indice,
    required this.yaAnimadas,
    required this.child,
  });

  @override
  State<EntradaSeccionFicha> createState() =>
      _EntradaSeccionFichaState();
}

class _EntradaSeccionFichaState extends State<EntradaSeccionFicha> {
  bool _animar = false;
  bool _visible = false;
  // El retardo de la escalera de entrada vive en un Timer
  // con dueño (este State): antes era un Future.delayed
  // sin handle — si la sección salía del árbol antes de
  // vencer (scroll rápido, cerrar la ficha), el temporizador
  // quedaba huérfano y sobrevivía a su pantalla.
  Timer? _temporizadorEntrada;

  @override
  void initState() {
    super.initState();
    // Set.add devuelve false si la clave ya estaba: esa
    // sección ya animó en esta visita y entra directa.
    if (widget.yaAnimadas.add(widget.claveSeccion)) {
      _animar = true;
      final ms = (widget.indice * 45).clamp(0, 270);
      if (ms == 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _visible = true);
        });
      } else {
        _temporizadorEntrada = Timer(Duration(milliseconds: ms), () {
          _temporizadorEntrada = null;
          if (mounted) setState(() => _visible = true);
        });
      }
    }
  }

  @override
  void dispose() {
    _temporizadorEntrada?.cancel();
    _temporizadorEntrada = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_animar || MediaQuery.of(context).disableAnimations) {
      return widget.child;
    }
    return AnimatedSlide(
      offset: _visible ? Offset.zero : const Offset(0, 0.05),
      duration: AppMovimiento.media,
      curve: AppMovimiento.curvaSuave,
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: AppMovimiento.media,
        curve: AppMovimiento.curvaSuave,
        child: widget.child,
      ),
    );
  }
}
