/// 1.32 «Mostrador Táctico» — el Marco Global Persistente.
///
/// La cáscara raíz de la app: cabecera compacta SIEMPRE visible
/// (rol, píldora de sync, lupa universal, Modo Sol y menú de
/// perfil), barra inferior de 4 Pilares simétricos y el Dock de
/// Mostrador del Pilar 1. Sustituye al selector de niveles
/// Hoy|Módulos y a las cuadrículas de módulos de la Home 1.31:
/// ningún destino se pierde, todos viven en un pilar.
///
/// Reglas del plano que este archivo hace cumplir:
/// - El estado de sync es UN icono junto a la lupa
///   ([IconoSyncCabecera], campo nº 4 + M-6 de la 1.35):
///   la frase completa vive en su descripción y el detalle,
///   a un toque. Al guardar algo nuevo, el icono pulsa; al
///   sincronizar, gira. Sin spinners centrales ni fila
///   entera de píldora robando pantalla.
/// - El Modo Sol es SOLO manual (1 toque en la cabecera); el
///   automático por sensor no existe (guarda del contraste).
/// - La cabecera vive en UNA fila fina (~56 dp): avatar con
///   el nombre dentro de su propio toque (el menú dice
///   nombre y rol), lupa, icono de sync y Modo Sol. El chip
///   de rol como pieza separada desapareció (M-6).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../sync.dart';
import '../theme.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'version_visible.dart';
import 'widgets.dart';

/// Los 4 pilares del marco, en su orden fijo de barra.
enum PilarGestion { mostrador, clientes, tienda, negocio }

/// Destino pedido dentro del Pilar 2 (Clientes): qué segmento
/// abrir y, según el segmento, la pestaña del directorio de
/// vencimientos o el filtro del buscador directo.
class DestinoClientes {
  /// directorio | vencimientos | invitados | avisos
  final String segmento;

  /// Pestaña inicial de ListasScreen (0 Hoy · 1 Por vencer ·
  /// 2 Atrasados −30d · 3 Atrasados +30d · 4 Al día).
  final int? tabListas;

  /// Filtro inicial de BuscarScreen (todos|aldia|vencidos|…).
  final String? filtro;

  const DestinoClientes(
      {this.segmento = 'directorio', this.tabListas, this.filtro});
}

/// Canal de navegación entre pilares (patrón de la casa: el
/// mismo de [ThemeController], ValueNotifiers estáticos). La
/// cáscara escucha [pilar]; las tarjetas del Mostrador piden
/// saltos con contexto (el «vencidos» del Pulso del Día abre
/// Clientes ya filtrado: el D-3 del inventario, absorbido por
/// el rediseño en vez de parchear el dashboard viejo).
class MarcoNav {
  MarcoNav._();

  /// Pilar visible (índice de [PilarGestion]).
  static final ValueNotifier<int> pilar = ValueNotifier<int>(0);

  /// Destino pendiente dentro de Clientes; el Pilar 2 lo
  /// consume y lo limpia al aplicarlo.
  static final ValueNotifier<DestinoClientes?> destinoClientes =
      ValueNotifier<DestinoClientes?>(null);

  /// Pestaña pendiente dentro de Negocio/Mi Caja (caja |
  /// nomina | equipo | reglas · entregar | minomina |
  /// misturnos); el Pilar 4 la consume y la limpia.
  static final ValueNotifier<String?> destinoNegocio =
      ValueNotifier<String?>(null);

  /// Salta a un pilar sin contexto extra.
  static void irAPilar(PilarGestion p) => pilar.value = p.index;

  /// Salta a Clientes con el segmento/filtro pedido.
  static void irAClientes(DestinoClientes destino) {
    destinoClientes.value = destino;
    pilar.value = PilarGestion.clientes.index;
  }

  /// Salta a Negocio/Mi Caja con la pestaña pedida.
  static void irANegocio(String pestana) {
    destinoNegocio.value = pestana;
    pilar.value = PilarGestion.negocio.index;
  }

  /// Vuelve al estado de arranque (tests y cierre de sesión).
  static void reiniciar() {
    pilar.value = 0;
    destinoClientes.value = null;
    destinoNegocio.value = null;
  }
}

/// Cabecera persistente del marco: avatar con el nombre
/// (su toque abre el menú de perfil, que dice nombre y
/// rol), botón de actividad reciente junto a la lupa
/// (CAMPO-16), lupa universal, icono de estado de sync e
/// interruptor del Modo Sol. UNA fila fina (M-6 de la
/// 1.35): la fila entera de la píldora y el chip de rol
/// como pieza separada ya no existen.
///
/// 1.49.1: bajo la fila va la banda de la palabra de
/// sync ([BandaSyncCabecera]): la palabra salió de la
/// fila porque su forma larga se cobraba el ancho de
/// la identidad hasta hacer desaparecer el avatar/menú
/// (campo de Jc, 2026-12-12). En la fila, el estado se
/// dice con el icono; la palabra completa, en la banda
/// (estados persistentes) y en el tooltip del icono.
class CabeceraMarco extends StatelessWidget {
  /// «Dueño» | «Administrador» | «Entrenador».
  final String rol;
  final String nombre;
  final VoidCallback onSyncTap;
  final VoidCallback onLupa;

  /// 1.35 (CAMPO-16, orden de Jc 2026-11-16): la puerta
  /// a la actividad reciente, pegada a la lupa en la
  /// cabecera — «como estaba antes», en la pantalla
  /// principal. Opcional: sin cablear no se pinta (las
  /// construcciones de tests y previews quedan intactas).
  /// El destino lo decide quien cablea (Home abre la
  /// ActividadScreen de siempre); la cabecera no navega.
  final VoidCallback? onActividad;

  /// 1.35 (UI-22, re-contratada con M-6): con la lista
  /// bajada, el NOMBRE se recoge y quedan el avatar y los
  /// iconos — el icono de sync NUNCA se oculta; al volver
  /// arriba, el nombre regresa. El ahorro de alto de la
  /// pieza ya no viene del plegado: viene de la fila
  /// única (la píldora a lo ancho medía su propia fila
  /// de ~48 dp en cada pantalla, para siempre).
  final bool plegada;

  /// SL-X2 (G01-10): hay desplazamiento en el pilar activo
  /// (la Home lo rastrea con su sensor de scroll). Con
  /// scroll, la sombra de la cabecera CRECE para despegarla
  /// del contenido que pasa por debajo; sin scroll, la
  /// elevación base de siempre. Antes la elevación era una
  /// constante con o sin scroll.
  final bool conScroll;

  /// Acción del menú de perfil: perfil | auditoria | respaldo |
  /// diagnostico | ayuda | tema | salir.
  final void Function(String accion) onAccionPerfil;

  /// 1.49.1: fuente del estado de sync para el icono y
  /// la banda. Por defecto, la del motor. Inyectable en
  /// tests (el singleton no se re-siembra por test),
  /// como en PieVersionVisible.
  final Stream<SyncStatus>? flujoSync;

  /// 1.49.1: estado de sync inicial inyectado (tests).
  final SyncStatus? estadoSyncInicial;

  const CabeceraMarco({
    super.key,
    required this.rol,
    required this.nombre,
    required this.onSyncTap,
    required this.onLupa,
    this.onActividad,
    required this.onAccionPerfil,
    this.plegada = false,
    this.conScroll = false,
    this.flujoSync,
    this.estadoSyncInicial,
  });

  Widget _interruptorSol(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ThemeController.modoSol,
      builder: (_, sol, __) => IconButton(
        key: const ValueKey('marco-sol'),
        tooltip: sol ? 'Apagar el Modo Sol' : 'Modo Sol (pantalla clara)',
        icon: Icon(
          sol ? Icons.wb_sunny_rounded : Icons.wb_sunny_outlined,
          color: sol ? AppColores.ambarTierra : null,
        ),
        onPressed: () => ThemeController.setModoSol(!sol),
      ),
    );
  }

  /// 1.33 (diseño): la fila de un destino del menú del
  /// avatar: icono en chip con tinte (marca; rojo de error
  /// al cerrar sesión) y la etiqueta al lado.
  Widget _filaMenu(BuildContext context, IconData icono, String texto,
      {bool salir = false}) {
    return Row(
      children: [
        if (salir)
          IconoModuloBadge(
            icono: icono,
            tinte: AppColores.error,
            iconoOscuro: AppColores.coral,
            iconoClaro: AppColores.carmesi,
            tamanoIcono: 19,
          )
        else
          IconoModuloBadge.naranja(icono, tamanoIcono: 19),
        const SizedBox(width: AppEspacio.md),
        // Flexible + elipsis: la etiqueta se adapta al
        // ancho que el menú le dé (con la escala de fuente
        // de accesibilidad crecida, una etiqueta larga
        // desbordaba la fila en vez de recortarse).
        Flexible(
          child: Text(
            texto,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: salir
                ? AppTexto.cuerpo.copyWith(
                    color: AppColores.rojoDe(context),
                    fontWeight: FontWeight.w600)
                : AppTexto.cuerpo,
          ),
        ),
      ],
    );
  }

  Widget _avatar(BuildContext context) {
    final inicial =
        nombre.trim().isEmpty ? '?' : nombre.trim()[0].toUpperCase();
    return PopupMenuButton<String>(
      popUpAnimationStyle: estiloAparicionMenuDe(context),
      key: const ValueKey('marco-perfil'),
      // 1.50 B8a-11: el tooltip dice lo que el menú
      // contiene (perfil Y sistema: Actualizaciones, Modo
      // Sol, Cerrar sesión) — «Mi perfil» prometía menos.
      tooltip: 'Perfil y sistema',
      onSelected: onAccionPerfil,
      // 1.35 (M-6): el menú abre diciendo quién eres —
      // el rol vive aquí, no en un chip suelto de la
      // cabecera.
      // (La cabecera del menú es el primer ítem, inerte.)
      // 1.33 (diseño): cada destino del menú lleva su
      // icono en el chip de marca de la casa, como el
      // resto de filas de la app — antes era texto pelado
      // sobre el rectángulo marrón sin tema («parece HTML
      // de hace 20 años»). La superficie, las esquinas y
      // la transición salen del popupMenuTheme de la casa;
      // «Cerrar sesión» se diferencia en rojo de error.
      itemBuilder: (ctx) => [
        // 1.35 (M-6): cabecera inerte del menú — nombre
        // y rol, que salieron de la fila de la cabecera.
        PopupMenuItem(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w700)),
              Text(rol, style: AppTexto.secundario),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
            value: 'perfil',
            child: _filaMenu(ctx, Icons.person_rounded, 'Mi perfil y ajustes')),
        PopupMenuItem(
            value: 'auditoria',
            child: _filaMenu(ctx, Icons.fact_check_rounded, 'Auditoría')),
        PopupMenuItem(
            value: 'respaldo',
            child: _filaMenu(ctx, Icons.backup_rounded, 'Respaldo')),
        PopupMenuItem(
            value: 'diagnostico',
            child: _filaMenu(ctx, Icons.monitor_heart_rounded, 'Diagnóstico')),
        PopupMenuItem(
            value: 'ayuda',
            // 1.48 (F2S-19): «Ayuda» con el glifo RELLENO,
            // como su lista — el de contorno era de otra
            // familia visual.
            child: _filaMenu(ctx, Icons.help_rounded, 'Ayuda')),
        // 1.44: enlace PERMANENTE a la habitación del
        // actualizador desde la cuenta — hasta la 1.43
        // solo se llegaba por la banda de aviso o
        // enterrada en Ajustes → «Acerca de», y sin
        // oferta no había forma de comprobar a mano.
        PopupMenuItem(
            value: 'actualizaciones',
            child:
                _filaMenu(ctx, Icons.system_update_rounded, 'Actualizaciones')),
        // 1.48 (F2S-19): UN solo control de luz en la
        // casa y se llama como el interruptor de la
        // cabecera — «Modo Sol», con su sol y su marca de
        // estado (antes el menú decía «Tema claro/oscuro»
        // con otro glifo: dos nombres para lo mismo). El
        // valor de acción 'tema' no cambia.
        PopupMenuItem(
          value: 'tema',
          child: ValueListenableBuilder<bool>(
            valueListenable: ThemeController.modoSol,
            builder: (_, sol, __) => Row(
              children: [
                IconoModuloBadge.naranja(Icons.wb_sunny_rounded,
                    tamanoIcono: 19),
                const SizedBox(width: AppEspacio.md),
                Flexible(
                  child: Text('Modo Sol',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.cuerpo),
                ),
                const SizedBox(width: AppEspacio.sm),
                Text(sol ? 'Activado' : 'Desactivado',
                    style: AppTexto.metadato
                        .copyWith(color: AppColores.textoSecundario(ctx))),
              ],
            ),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
            value: 'salir',
            child: _filaMenu(ctx, Icons.logout_rounded, 'Cerrar sesión',
                salir: true)),
      ],
      // 1.32 (integración, RD-3): el avatar es la ÚNICA
      // puerta a Respaldo, Auditoría, Diagnóstico y Ayuda
      // y medía 34×34 dp: fallar el toque caía en la
      // cabecera sin acción. El círculo se queda en 34
      // (visual intacto) y un relleno transparente de 7 dp
      // lleva el área tocable a 48×48.
      // 1.35 (M-6): el nombre va DENTRO del toque del
      // avatar (una sola pieza de identidad); plegada la
      // cabecera, el nombre se recoge y queda el círculo.
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 17,
              // 1.33 (diseño): el avatar de identidad va en la
              // marca (naranja con la inicial en grafito, la
              // pareja del FAB y de onPrimary), no en cobalto.
              backgroundColor: AppColores.naranja,
              child: Text(inicial,
                  style: const TextStyle(
                      color: AppColores.sobreMarca,
                      fontWeight: FontWeight.w700)),
            ),
            // 1.35 (CAMPO-16): el nombre es el único
            // elemento compresible de la cabecera y la
            // cadena entera cede: AnimatedSize flexible
            // en la fila del avatar y el texto flexible
            // en la suya — la elipsis que M-6 promete
            // («se recorta antes de apretar a los
            // iconos») ahora puede ocurrir de verdad;
            // sin esto, un nombre medio con los 4 iconos
            // desbordaba la fila del avatar (4,8 px a
            // 420 dp con Roboto real, cáscara del
            // entrenador de la matriz 1.32).
            Flexible(
              child: AnimatedSize(
                // 1.39 (G14-01): nunca cero con «Reducir
                // movimiento» — el suelo de 1 ms del helper.
                duration: AppMovimiento.resuelta(context, AppMovimiento.media),
                curve: AppMovimiento.curvaSuave,
                alignment: Alignment.centerLeft,
                child: plegada
                    ? const SizedBox.shrink(
                        key: ValueKey('cabecera-nombre-plegado'))
                    : Row(
                        key: const ValueKey('cabecera-nombre-pleno'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: AppEspacio.sm),
                          Flexible(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 130),
                              child: Text(
                                nombre,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTexto.cuerpo
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppEspacio.xs),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.35 (M-6 + CAMPO-4): UNA fila fina. A la izquierda,
    // la identidad como una sola pieza (avatar + nombre
    // dentro de su toque); a la derecha, lupa, el icono
    // de estado de sync (junto a la lupa, como pidió Jc)
    // y el Modo Sol. Sin chip de rol suelto y sin la fila
    // entera de la píldora: ~48 dp devueltos a cada
    // pantalla, para siempre. La fila única de la 1.32
    // desbordaba porque llevaba el chip Y el nombre Y la
    // píldora a lo ancho; sin esas dos piezas, cabe — y
    // el nombre se recorta con elipsis y se recoge al
    // bajar (plegada) antes de apretar a los iconos.
    // 1.48 (F3S-02): la separación cabecera/contenido ya NO
    // es un salto de sombra (SL-X2 pintaba elevation 1→4
    // con el scroll, una sombra dura ajena al lenguaje de
    // tarjetas de la casa): es el BORDE de tarjeta
    // (bordeTarjeta) en el borde inferior, que se intensifica
    // UN escalón al hacer scroll (en oscuro, la opacidad del
    // borde sube al peldaño bordeTinte de AppOpacidad; en
    // claro, el color opaco se acerca un tinte al texto).
    // La elevación queda fija en su mínimo (1) y ningún
    // otro elemento del marco gana sombra por este cambio.
    final bordeBase = AppColores.bordeTarjeta(context);
    final bordeCabecera = conScroll
        ? (bordeBase.a < 1
            ? bordeBase.withValues(alpha: AppOpacidad.bordeTinte)
            : Color.lerp(
                bordeBase, AppColores.texto(context), AppOpacidad.tinte)!)
        : bordeBase;
    // 1.49.1: la cabecera es la fila + la banda de la
    // palabra de sync. La fila ya NO lleva la palabra
    // (su forma larga colapsaba la identidad a ancho
    // cero con el aviso persistido — campo de Jc del
    // 2026-12-12): su coste fijo quedó cerrado (versión
    // + 4 botones de 48) y la identidad conserva siempre
    // su suelo. La banda, debajo, enseña la palabra
    // completa solo en los estados persistentes.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          elevation: 1,
          child: DecoratedBox(
            key: const ValueKey('cabecera-borde'),
            decoration: BoxDecoration(
              border:
                  Border(bottom: BorderSide(color: bordeCabecera, width: 1)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md, vertical: AppEspacio.xs),
              // 1.49 (RESTAURACIÓN · deuda de la 1.48, campo de
              // Jc 2026-12-12): el botón de actividad reciente se
              // pinta SIEMPRE que esté cableado, como en la 1.47.
              // El orden de sacrificio de F2S-18 (la actividad
              // caía a <420 dp) lo borró de la portada en el
              // teléfono del dueño (384 dp lógicos) y Jc lo echó
              // en falta en campo: es un botón de los
              // importantes. Si el ancho aprieta, cede el NOMBRE
              // con elipsis (CAMPO-16), nunca el botón. El resto
              // de F2S-18 (Dock y etiquetas de pilares) no se
              // toca.
              child: Row(
                children: [
                  // 1.35 (CAMPO-16): el avatar se queda con
                  // TODO el holgado de la fila (Expanded) —
                  // antes un Spacer se llevaba la mitad y el
                  // nombre, sin cadena flexible, desbordaba
                  // al sumar el cuarto icono. El Align deja
                  // el toque del avatar en su tamaño de
                  // siempre: lo que crece es el aire, no el
                  // botón.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _avatar(context),
                    ),
                  ),
                  // 1.47 (G147-11, corrección de Jc 2026-12-06):
                  // la versión visible vive AQUÍ — zona superior,
                  // junto a la identidad, pequeña y atenuada, con
                  // su toque a Actualizaciones. En la 1.46 estaba
                  // al pie de la principal y Jc la mandó subir.
                  const PieVersionVisible(),
                  // 1.35 (CAMPO-16): la actividad reciente, al
                  // lado de la lupa — a su izquierda, para no
                  // tocar la pareja lupa–sync de CAMPO-4/M-6.
                  if (onActividad != null)
                    IconButton(
                      key: const ValueKey('marco-actividad'),
                      tooltip: 'Actividad reciente',
                      icon: const Icon(Icons.history_rounded),
                      onPressed: onActividad,
                    ),
                  IconButton(
                    key: const ValueKey('marco-lupa'),
                    tooltip: 'Buscar en el gym',
                    icon: const Icon(Icons.search_rounded),
                    onPressed: onLupa,
                  ),
                  IconoSyncCabecera(
                    key: const ValueKey('marco-pildora'),
                    onTap: onSyncTap,
                    flujo: flujoSync,
                    estadoInicial: estadoSyncInicial,
                  ),
                  _interruptorSol(context),
                ],
              ),
            ),
          ),
        ),
        // 1.49.1: la banda de la palabra de sync, bajo
        // la fila — visible solo en los estados
        // persistentes (BandaSyncCabecera decide con el
        // mapeo canónico; en el resto, altura cero).
        BandaSyncCabecera(
          flujo: flujoSync,
          estadoInicial: estadoSyncInicial,
        ),
      ],
    );
  }
}

/// Barra inferior de los 4 Pilares: simétrica, etiquetas
/// siempre visibles, insignia de urgencias sobre Mostrador.
/// El cuarto pilar se llama «Negocio» para el dueño y
/// «Mi Caja» para el entrenador.
///
/// 1.35 (UX-02): barra PROPIA «Grafito» (antes
/// `NavigationBar` de Material tal cual): flota con margen
/// sobre el fondo, cuerpo grafito con sombra real y línea
/// de luz superior de 1 dp; el destino activo va en
/// pastilla naranja plena con icono y etiqueta en grafito
/// (norma 2: sobre la marca, grafito) y peso fuerte; los
/// inactivos, en gris cálido fantasma. Mismo patrón que la
/// barra V1 «Grafito» de Clientes. No cambian los 4
/// destinos, sus claves, la insignia ni el hueco que la
/// barra reserva (el Dock del Pilar 1 vive en el cuerpo,
/// no aquí).
class BarraPilares extends StatelessWidget {
  final int activo;
  final bool esDueno;
  final int urgencias;
  final void Function(int indice) onTap;

  const BarraPilares({
    super.key,
    required this.activo,
    required this.esDueno,
    required this.urgencias,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final reducido = MediaQuery.disableAnimationsOf(context);
    final destinos = <({
      Key key,
      IconData icono,
      IconData iconoActivo,
      String etiqueta,
      bool conInsignia,
    })>[
      (
        key: const ValueKey('pilar-tab-mostrador'),
        icono: Icons.storefront_outlined,
        iconoActivo: Icons.storefront_rounded,
        etiqueta: 'Mostrador',
        conInsignia: true,
      ),
      (
        key: const ValueKey('pilar-tab-clientes'),
        icono: Icons.people_outline_rounded,
        iconoActivo: Icons.people_rounded,
        etiqueta: 'Clientes',
        conInsignia: false,
      ),
      (
        key: const ValueKey('pilar-tab-tienda'),
        icono: Icons.science_outlined,
        iconoActivo: Icons.science_rounded,
        etiqueta: 'Tienda',
        conInsignia: false,
      ),
      (
        key: const ValueKey('pilar-tab-negocio'),
        icono: esDueno
            ? Icons.business_center_outlined
            : Icons.account_balance_wallet_outlined,
        iconoActivo: esDueno
            ? Icons.business_center_rounded
            : Icons.account_balance_wallet_rounded,
        etiqueta: esDueno ? 'Negocio' : 'Mi Caja',
        conInsignia: false,
      ),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.xs, AppEspacio.md, AppEspacio.sm),
        child: Container(
          // Altura mínima, no fija: con la letra al 200 %
          // la barra CRECE (como hacía NavigationBar) en
          // vez de reventar el destino.
          constraints: const BoxConstraints(minHeight: 64),
          decoration: BoxDecoration(
            color: AppColores.grafitoTactico,
            borderRadius: BorderRadius.circular(AppRadio.xl),
            boxShadow: const [
              BoxShadow(
                color: AppColores.sombraBarra,
                blurRadius: 18,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Stack(
            children: [
              // Línea de luz superior (1 dp): el borde de
              // arriba de la barra coge la luz.
              Positioned(
                top: 0,
                left: AppRadio.xl,
                right: AppRadio.xl,
                child: Container(
                  height: 1,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: [
                      Colors.transparent,
                      AppColores.luzBarra,
                      Colors.transparent,
                    ]),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < destinos.length; i++)
                    Expanded(
                      child: _DestinoGrafito(
                        key: destinos[i].key,
                        icono: destinos[i].icono,
                        iconoActivo: destinos[i].iconoActivo,
                        etiqueta: destinos[i].etiqueta,
                        activo: activo == i,
                        reducido: reducido,
                        // 1.37 (HOME-D9 · E9): la insignia
                        // de urgencias se suprime en el pilar
                        // ACTIVO — estando en Mostrador las
                        // urgencias ya están a la vista en la
                        // pantalla; el conteo reaparece
                        // intacto desde cualquier otro pilar.
                        insignia: destinos[i].conInsignia && activo != i
                            ? urgencias
                            : 0,
                        // 1.48 (F2S-19): el conteo
                        // semántico va SIEMPRE, también
                        // con la insignia visual suprimida
                        // en el pilar activo.
                        conteoSemantico:
                            destinos[i].conInsignia ? urgencias : 0,
                        // 1.35 (UI-02): cambiar de pilar se
                        // siente (selección).
                        onTap: () {
                          Tacto.seleccion();
                          onTap(i);
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un destino de la barra «Grafito»: pastilla naranja
/// plena si está activo; fantasma cálido si no.
class _DestinoGrafito extends StatelessWidget {
  final IconData icono;
  final IconData iconoActivo;
  final String etiqueta;
  final bool activo;
  final bool reducido;
  final int insignia;

  /// 1.48 (F2S-19): el conteo que la etiqueta semántica
  /// anuncia SIEMPRE — la insignia visual se suprime en
  /// el pilar activo (HOME-D9), pero el lector de
  /// pantalla no pierde las urgencias por estar ya en
  /// Mostrador.
  final int conteoSemantico;
  final VoidCallback onTap;

  const _DestinoGrafito({
    super.key,
    required this.icono,
    required this.iconoActivo,
    required this.etiqueta,
    required this.activo,
    required this.reducido,
    required this.insignia,
    this.conteoSemantico = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = activo ? AppColores.sobreMarca : AppColores.fantasmaBarra;
    Widget iconoW = Icon(activo ? iconoActivo : icono, color: color, size: 24);
    if (insignia > 0) {
      iconoW = Badge(
        isLabelVisible: true,
        // 1.32 (integración, RD-10): la cifra de la
        // insignia usa el token mínimo de la escala
        // (minuscula, 11) en vez del literal 10.
        label:
            Text('$insignia', style: AppTexto.conTabulares(AppTexto.minuscula)),
        child: iconoW,
      );
    }
    return Semantics(
      button: true,
      selected: activo,
      label: conteoSemantico > 0
          ? '$etiqueta, $conteoSemantico urgencias'
          : etiqueta,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadio.xl),
        child: Padding(
          // 1.54 (banco 1.53, H6): el relleno horizontal de la
          // celda baja a 2 y el de la pastilla a xs — sin tocar
          // la tipografía ni volver al scaleDown, «Mostrador»
          // gana el ancho que le faltaba a 360 dp y cabe en
          // una línea. El vertical no cambia.
          padding: const EdgeInsets.symmetric(
              horizontal: 2, vertical: AppEspacio.sm),
          child: AnimatedContainer(
            // 1.39 (G14-01): nunca cero — suelo de 1 ms.
            duration: AppMovimiento.resueltaPor(reducido, AppMovimiento.corta),
            curve: AppMovimiento.curvaSuave,
            decoration: BoxDecoration(
              color: activo ? AppColores.naranja : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadio.lg),
            ),
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.xs, vertical: AppEspacio.xs),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                iconoW,
                const SizedBox(height: 2),
                // 1.48 (F2S-18): la etiqueta del pilar ya
                // NO se encoge (fuera el scaleDown) — va a
                // un máximo de DOS líneas y la barra crece
                // (su alto ya era mínimo, no fijo).
                Text(
                  etiqueta,
                  textAlign: TextAlign.center,
                  style: AppTexto.etiqueta.copyWith(
                    color: color,
                    fontWeight: activo ? FontWeight.w700 : FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dock de Mostrador anclado al pie del Pilar 1: las acciones
/// de mostrador a 1 toque (hoja/pantalla según la tarea, como
/// manda la pieza premium 4). «Cobrar» es EL botón de marca
/// (naranja reservado); el resto va en superficie. Para el
/// dueño suma Suplemento y Gasto (G-05) y Recogida (1.41:
/// la puerta de la recogida adelantada vive AQUÍ, fuera de
/// la banda EL DINERO — la banda no se monta en cero total
/// y la recogida se quedaba sin puerta en la principal).
class DockMostrador extends StatelessWidget {
  final bool esDueno;
  final VoidCallback onCobrar;
  final VoidCallback onServicio;
  final VoidCallback onPase;
  final VoidCallback onInscribir;
  final VoidCallback? onSuplemento;
  final VoidCallback? onGasto;
  final VoidCallback? onRecogida;

  /// 1.48 (F3H-07): el Dock COMPACTO — al bajar, el Dock
  /// no desaparece: se compacta siempre bajo el pulgar;
  /// al subir vuelve entero.
  /// 1.51 (punto n.º 40 del paquete de 41, REABIERTO por
  /// Jc en campo el 2026-12-15): el compacto de F3H-07
  /// dejaba SOLO «Cobrar» y el resto de acciones diarias
  /// exigía volver arriba — «poco funcional» (Jc). El
  /// compacto ya no recorta el repertorio: reduce el
  /// alto y TODAS las acciones quedan a un toque
  /// también con la pantalla desplazada (forma S01-01
  /// del pase S01 del programa 20×20).
  final bool compacto;

  /// 1.50 B8b-11: la inelegibilidad CONOCIDA se pinta en
  /// el Dock (candado + «Sin permiso», pastilla apagada)
  /// en vez de un tile activo que «tarda» mientras el
  /// handler comprueba el permiso al tocar. Solo con la
  /// foto de permisos cargada y el permiso denegado; sin
  /// foto no se bloquea nada (el chequeo al tocar sigue).
  final bool servicioSinPermiso;
  final bool inscribirSinPermiso;

  const DockMostrador({
    super.key,
    required this.esDueno,
    required this.onCobrar,
    required this.onServicio,
    required this.onPase,
    required this.onInscribir,
    this.onSuplemento,
    this.onGasto,
    this.onRecogida,
    this.compacto = false,
    this.servicioSinPermiso = false,
    this.inscribirSinPermiso = false,
  });

  @override
  Widget build(BuildContext context) {
    Widget accion(
      String clave,
      IconData icono,
      String texto,
      VoidCallback? onTap, {
      bool esCobrar = false,
      int flex = 1,
      // 1.50 B8b-11: pastilla bloqueada por permiso
      // conocido — sin toque y con su candado dicho.
      bool sinPermiso = false,
    }) {
      return Expanded(
        flex: flex,
        child: Material(
          key: ValueKey(clave),
          color: esCobrar
              ? AppColores.naranja
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadio.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadio.md),
            // 1.35 (UI-02): cada acción del Dock responde
            // con un toque ligero.
            onTap: onTap == null || sinPermiso
                ? null
                : () {
                    Tacto.ligero();
                    onTap();
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  vertical: AppEspacio.sm, horizontal: 1),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icono,
                      size: 22, color: esCobrar ? AppColores.sobreMarca : null),
                  const SizedBox(height: 2),
                  // 1.32 (integración, RD-4): a 360 dp el
                  // Dock del dueño reparte ≈48 dp por acción
                  // y «Suplemento» (≈62 dp a 12) se partía en
                  // dos líneas o se elidía, dejando además
                  // las pastillas a alturas distintas. Una
                  // sola línea que se encoge lo justo
                  // (scaleDown) conserva la palabra entera;
                  // la caja de alto FIJO (la línea natural
                  // de AppTexto.etiqueta a la escala de
                  // texto vigente) hace que el encogido no
                  // arrastre el alto de la pastilla y la fila
                  // quede uniforme.
                  // 1.37 (HOME-D8 · E8 · decisión A de Jc):
                  // el equilibrio pasa a ser de LAYOUT — cada
                  // acción recibe flex según el largo de su
                  // etiqueta COMPLETA (nada de «Suplem.») y
                  // los huecos entre pastillas bajan a xs:
                  // a 360 dp «Suplemento» cabe entera a
                  // escala 1 sin que el FittedBox la encoja;
                  // el FittedBox queda solo como red para
                  // escalas de texto extremas.
                  SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(
                        AppTexto.etiqueta.fontSize! *
                            (AppTexto.etiqueta.height ?? 1)),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        texto,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: AppTexto.etiqueta.copyWith(
                          color: esCobrar ? AppColores.sobreMarca : null,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  // 1.50 B8b-11: el candado de la pastilla
                  // sin permiso, bajo su etiqueta.
                  if (sinPermiso)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock_rounded,
                              size: 11,
                              color:
                                  AppColores.textoSecundario(context)),
                          const SizedBox(width: 2),
                          Text('Sin permiso',
                              style: AppTexto.minuscula.copyWith(
                                  color: AppColores.textoSecundario(
                                      context))),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (compacto) {
      // 1.51 (punto n.º 40, REABIERTO por Jc en campo el
      // 2026-12-15): el compacto de F3H-07 dejaba SOLO
      // «Cobrar» al desplazar y el resto de acciones
      // diarias exigía volver arriba de 60 px — «poco
      // funcional» (Jc). La cura (forma S01-01 del pase
      // S01 del programa 20×20, salidas b01a/b06ba): el
      // compacto reduce el ALTO, nunca el repertorio —
      // TODAS las acciones quedan a un toque también
      // desplazado. Las 4 comunes van en una fila
      // (Cobrar · Servicio · Pase · Inscribir) y las 3
      // propias del dueño en una segunda (Recogida ·
      // Suplemento · Gasto), con las mismas llaves,
      // iconos, destinos y candados de permiso (B8b-11)
      // del Dock desplegado. Celdas Expanded parejas y
      // huecos de sm: a 360 dp la fila de 4 deja 78 dp
      // por acción y la de 3 ≈107 (a 384: 84 y ≈115),
      // muy por encima del suelo táctil de 48.
      // Las pastillas son las de siempre, con su alto
      // intrínseco (~54 dp ≥ 48): la regla 136-284
      // prohíbe alturas FIJAS sobre contenedores con
      // texto (a escala de texto 1,45 reventarían), así
      // que el suelo de 48 se cumple como MÍNIMO por
      // fila (ConstrainedBox), no como alto fijo — la
      // fila crece con su pastilla más alta (p. ej. la
      // de «Sin permiso») en vez de recortarla.
      // FIX-BANCO 1.48 intacto: NUNCA stretch aquí. El
      // Dock vive dentro de un AnimatedSize (el gesto
      // de compactado en el Mostrador) y al animar,
      // AnimatedSize MIDE al hijo con alto SIN LÍMITE
      // (h = ∞) para conocer su tamaño natural: con
      // stretch, una fila pasaba ese alto infinito TAL
      // CUAL al Material de su pastilla
      // (RenderPhysicalShape) y el layout entero del
      // pilar reventaba («BoxConstraints forces an
      // infinite height») — la Principal quedaba en
      // blanco al primer scroll que cruzaba el umbral
      // (banco Android real, 2026-12-11). Con center y
      // alturas intrínsecas o mínimas, cada pastilla
      // conserva su alto tanto al medir sin límite
      // como ya asentada.
      Widget filaCompacta(List<Widget> acciones) {
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (var i = 0; i < acciones.length; i++) ...[
                if (i > 0) const SizedBox(width: AppEspacio.sm),
                acciones[i],
              ],
            ],
          ),
        );
      }

      final comunes = <Widget>[
        accion('dock-cobrar', Icons.payments_rounded, 'Cobrar', onCobrar,
            esCobrar: true),
        accion('dock-servicio', IconosCasa.servicio, 'Servicio', onServicio,
            sinPermiso: servicioSinPermiso),
        accion('dock-pase', Icons.today_rounded, 'Pase', onPase),
        accion('dock-inscribir', Icons.person_add_rounded, 'Inscribir',
            onInscribir,
            sinPermiso: inscribirSinPermiso),
      ];
      final propiasDueno = <Widget>[
        if (esDueno && onRecogida != null)
          accion('dock-recogida', Icons.handshake_rounded, 'Recogida',
              onRecogida),
        if (esDueno && onSuplemento != null)
          accion('dock-suplemento', Icons.medication_rounded, 'Suplemento',
              onSuplemento),
        if (esDueno && onGasto != null)
          accion('dock-gasto', Icons.money_off_rounded, 'Gasto', onGasto),
      ];
      return Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.md, AppEspacio.sm,
              AppEspacio.md, AppEspacio.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              filaCompacta(comunes),
              if (propiasDueno.isNotEmpty) ...[
                const SizedBox(height: AppEspacio.sm),
                filaCompacta(propiasDueno),
              ],
            ],
          ),
        ),
      );
    }
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(1, AppEspacio.sm, 1, AppEspacio.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.43 (YUNQUE 1.42 · E-02): el Dock del dueño
            // cumple el suelo táctil de la casa — cada una
            // de las 7 acciones ≥48 dp de ANCHO. El reparto
            // anterior por largo de etiqueta (total 41)
            // dejaba a 360 dp Pase ≈31 y Cobrar/Gasto ≈39.
            // Opciones medidas (Barlow 12/w700 real: las 7
            // etiquetas suman 310,7 dp; «Suplemento» 67,4):
            // flex igualado a secas daba 45,7 dp por acción
            // con el espaciado viejo (fallaba) y hundía la
            // escala de «Suplemento» a ≈0,66; dos filas
            // pasaban pero duplicaban el alto (≈54→≈116);
            // la fila desplazable escondía acciones.
            // Aplicado: UNA fila, flex casi parejo (83 por
            // acción y 102 para «Suplemento», la única que
            // necesita más para no encogerse), huecos de
            // 1 dp, margen horizontal exterior de 1 dp y
            // acolchado interior horizontal de 1 dp.
            // Presupuesto a 360: 360 − 2 − 6 = 352 →
            // 48,7 dp por acción (Suplemento 59,8; su
            // escala ≈0,86) y a 412: 55,9 (Suplemento
            // 68,7; escala ≈0,99). Con las 4 del
            // entrenador el reparto sigue parejo.
            // Cazadores: yunque143_e02_dock + recogida_dock.
            // 1.48 (F2S-18): el reparto pasa a JERARQUÍA —
            // Cobrar y Suplemento con flex 108, el resto
            // 100 (Cobrar nunca es la más estrecha) y los
            // huecos suben a 2 dp. Presupuesto a 360:
            // 360 − 2 − 12 = 346 sobre 716 de flex → la
            // acción mínima queda en ≈48,3 dp útiles y
            // Cobrar/Suplemento en ≈52,2. PUNTO DE
            // TENSIÓN que queda para Jc: «Suplemento»
            // (67,4 dp naturales) sigue encogida con
            // scaleDown a ≈0,77 a 360 dp — cumplir a la
            // vez ≥48 útiles, Cobrar la más ancha y la
            // etiqueta entera sin encoger NO cierra a
            // 360 dp con 7 acciones; las salidas (etiqueta
            // a dos líneas creciendo el Dock, acortar la
            // etiqueta o quitar una acción) son decisión
            // suya con captura del banco.
            // 1.48 (F3H-07): «Cobrar» con flex 2 frente a
            // flex 1 del resto en el Dock desplegado del
            // ENTRENADOR (4 acciones: a 360 dp cada una
            // queda ≥48 dp). En el DUEÑO (7 acciones) el
            // flex 2 rompería el suelo de 48 dp de las
            // demás, así que manda la jerarquía de
            // F2S-18 (108/100) — punto que no cierra a
            // 360 dp, anotado para el veredicto de Jc.
            accion('dock-cobrar', Icons.payments_rounded, 'Cobrar', onCobrar,
                esCobrar: true, flex: esDueno ? 108 : 2),
            const SizedBox(width: 2),
            // 1.41 (recogida siempre visible): la puerta
            // «Recogida» junto a Cobrar, solo del dueño.
            // NO vive en la banda EL DINERO: la banda no
            // se monta en cero total y la recogida
            // adelantada se quedaba sin puerta en la
            // principal (campo 2026-12-01).
            if (esDueno && onRecogida != null) ...[
              accion('dock-recogida', Icons.handshake_rounded, 'Recogida',
                  onRecogida,
                  flex: 100),
              const SizedBox(width: 2),
            ],
            accion('dock-servicio', IconosCasa.servicio, 'Servicio', onServicio,
                flex: esDueno ? 100 : 1, sinPermiso: servicioSinPermiso),
            const SizedBox(width: 2),
            accion('dock-pase', Icons.today_rounded, 'Pase', onPase,
                flex: esDueno ? 100 : 1),
            const SizedBox(width: 2),
            accion('dock-inscribir', Icons.person_add_rounded, 'Inscribir',
                onInscribir,
                flex: esDueno ? 100 : 1, sinPermiso: inscribirSinPermiso),
            if (esDueno && onSuplemento != null) ...[
              const SizedBox(width: 2),
              accion('dock-suplemento', Icons.medication_rounded, 'Suplemento',
                  onSuplemento,
                  flex: 108),
            ],
            if (esDueno && onGasto != null) ...[
              const SizedBox(width: 2),
              accion('dock-gasto', Icons.money_off_rounded, 'Gasto', onGasto,
                  flex: 100),
            ],
          ],
        ),
      ),
    );
  }
}
