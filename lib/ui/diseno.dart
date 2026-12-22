/// Sistema de diseño v1.1 — Iron Body Gym.
///
/// Tokens centralizados: colores (claro/oscuro), tipografía, espaciado,
/// radios y sombras. Toda la app debe usar estos tokens en vez de
/// colores hardcodeados.
///
/// Target: gama media — se permite diseño rico (sombras sutiles,
/// gradientes) manteniendo apertura rápida sin conexión.
///
/// NORMAS DE LA FUNDACIÓN (1.29 OG-0, escritas — no negociables):
/// 1. **Ningún estado solo por color** — dinero y sync incluidos:
///    todo estado lleva palabra; banners y diálogos, icono +
///    palabra. (Hereda la A.7.6 del DS V2 de Clientes.)
/// 2. **Blanco sobre naranja, prohibido**: sobre la marca va
///    [AppColores.sobreMarca] (grafito, 6,32:1; el blanco da 2,75).
/// 3. **Texto semántico = rol `*Texto`** resuelto por tema; el
///    color brillante (exito/alerta/error/info) es relleno o
///    gráfico, nunca texto directo en pantallas nuevas.
/// 4. **Ningún `Color(0x…)` nuevo fuera de este archivo**: todo
///    color nace como token con nombre aquí.
library;

import 'package:flutter/material.dart';

/// Paleta de la marca.
class AppColores {
  AppColores._();

  /// Naranja vibrante (acento principal).
  static const naranja = Color(0xFFE8821A);

  /// Naranja más intenso para gradientes.
  static const naranjaOscuro = Color(0xFFD96A0B);
  /// Carbón / grafito.
  static const carbon = Color(0xFF232323);

  /// Carbón profundo (fondos oscuros).
  static const carbonProfundo = Color(0xFF141414);

  /// 1.35 (UI-16): la escala de texto SOBRE superficie
  /// oscura (login y piezas de marca), como tokens: antes
  /// cada pantalla escribía sus blancos con alfa a mano.
  // 1.36 (136-290): cada peldaño declara su USO PERMITIDO
  // y su contraste sobre carbonProfundo (#141414):
  /// Texto pleno sobre oscuro — 15,4:1. Uso: texto funcional.
  static const textoSobreOscuro = Color(0xFFFFFFFF);
  /// 60 % — ≈7,1:1. Uso: texto funcional secundario.
  static const textoSobreOscuroSuave = Color(0x99FFFFFF);
  /// 54 % — ≈6,0:1. Uso: texto funcional grande o etiquetas.
  static const textoSobreOscuroMedio = Color(0x8AFFFFFF);
  /// 38 % — ≈3,6:1. Uso: SOLO decorativo o texto grande;
  /// PROHIBIDO para pistas de campo y texto funcional.
  static const textoSobreOscuroTenue = Color(0x61FFFFFF);
  /// 24 % — ≈2,2:1. Uso: SOLO decorativo (marca de agua,
  /// versión de la app); PROHIBIDO para texto que se lee.
  static const textoSobreOscuroMinimo = Color(0x3DFFFFFF);

  // --- Semánticos ---
  static const exito = Color(0xFF22C55E);
  static const exitoOscuro = Color(0xFF15803D);
  // 1.30 D1 (COMP-A): los dos verdes de ICONO del badge
  // verde de módulos (IconoModuloBadge.verde), tokenizados
  // con su valor exacto — eran los últimos literales de las
  // fábricas de componentes.dart fuera de la excepción
  // colorSignificadoChip. Son color de gráfico, no de texto.
  static const exitoIconoOscuro = Color(0xFF4ADE80);
  static const exitoIconoClaro = Color(0xFF16A34A);
  static const alerta = Color(0xFFF59E0B);
  static const alertaOscuro = Color(0xFFD97706);
  static const error = Color(0xFFEF4444);
  static const errorOscuro = Color(0xFFB91C1C);
  static const info = Color(0xFF3B82F6);
  static const infoOscuro = Color(0xFF1D4ED8);

  // --- Roles de TEXTO de los semánticos (1.29 OG-0, D-02) ---
  // Los brillantes de arriba son color de RELLENO o gráfico:
  // como texto fallan AA sobre las superficies reales (GD-02:
  // error sobre la superficie elevada oscura 3,81; exito sobre
  // blanco 2,28). El texto de estado se pide SIEMPRE por estos
  // roles, resueltos por brillo con los helpers exitoTexto /
  // alertaTexto / errorTexto / infoTexto de abajo. Valores y
  // cuentas de la tabla normativa del estudio de diseño 1.29
  // (§4.1), verificados por test codificado:
  //   oscuro sobre fondo/superficie/elevada · claro sobre
  //   blanca/fondo/hundida, todo ≥ 4,5 salvo el límite declarado
  //   de exitoTextoClaro sobre hundida (4,40: la hundida no
  //   aloja texto de estado).
  static const exitoTextoClaro = Color(0xFF166534); // 1.36 (136-278): #15803D daba 4,22 sobre grisTecnico instalado; #166534 da 6,00 y 6,26 sobre hundida
  static const exitoTextoOscuro = Color(0xFF22C55E);
  static const alertaTextoClaro = Color(0xFF9C4A0C);
  static const alertaTextoOscuro = Color(0xFFF59E0B);
  static const errorTextoClaro = Color(0xFFB91C1C);
  static const errorTextoOscuro = Color(0xFFFF6B6B);
  static const infoTextoClaro = Color(0xFF1D4ED8);
  static const infoTextoOscuro = Color(0xFF38BDF8);

  // --- Fondos SÓLIDOS de estado (1.29 OG-0, D-03) ---
  // Invariantes por tema; encima va Colors.white literal
  // (7,68 / 7,09 / 6,54 / 7,56 : 1, verificado por test).
  // Para los avisos que no pueden fallar (AvisoEstado en
  // componentes.dart): fondo sólido + icono + palabra, nunca
  // un tinte translúcido.
  static const exitoFondo = Color(0xFF065F46);
  static const avisoFondo = Color(0xFF92400E);
  static const errorFondo = Color(0xFFB3261E);
  static const infoFondo = Color(0xFF075985);

  // --- Gradientes del banner de sync ---
  // Cola 1.20: los hex sueltos de widgets.dart pasan a ser
  // tokens con nombre, con los VALORES EXACTOS de siempre
  // (sin cambio visual). Los pares que ya coincidían con un
  // semántico (verde = exito/exitoOscuro, ámbar oscuro =
  // alertaOscuro) usan el semántico directamente.
  static const bannerGrisA = Color(0xFF9CA3AF);
  static const bannerGrisB = Color(0xFF6B7280);

  // 1.29 (Oleada 5, D-04): los dos pares del banner que
  // NO coincidían con ningún semántico completo dejan de
  // ser literales en widgets.dart. «Enviando» cabalga
  // ámbar→naranja quemado y «Fotos» el púrpura de las
  // subidas; «Descargando» usa info/infoOscuro y «Error»
  // error/errorOscuro directamente, como ya hacían el
  // verde (exito) y el ámbar de pendientes (bannerAlertaA
  // + alertaOscuro).
  static const bannerEnviandoB = Color(0xFFEA580C);

  // --- Superficies modo claro ---
  static const fondoClaro = Color(0xFFF5F5F5);
  static const superficieClaro = Colors.white;
  static const bordeClaro = Color(0xFFE0E0E0);

  // --- Superficies modo oscuro ---
  static const fondoOscuro = Color(0xFF121212);
  static const superficieOscuro = Color(0xFF1E1E1E);
  static const bordeOscuro = Color(0xFF3A3A3A);

  // 1.42 · DISENO-C11-ENMARCADO-SYNC (hallazgo de campo de Jc,
  // 2026-12-01; aplicado en Clientes 1.2 y reflejado aquí):
  // marco VISIBLE de tarjetas y secciones — blanco al 25 %
  // en oscuro, gris acero en claro. DEROGA la decisión de
  // diseño «separa sin el peso del borde de tarjeta»: en
  // oscuro el borde sutil no distinguía una sección de
  // otra. `borde`/`bordeOscuro`/`bordeClaro` conservan su
  // rol de contorno de controles, entradas y divisores.
  static const bordeTarjetaOscuro = Color(0x40FFFFFF);
  static const bordeTarjetaClaro = Color(0xFFA9B4C4);

  // --- Textos ---
  static const textoClaro = Color(0xFF1A1A1A);
  // 1.30 D1 (UI130-04): #757575 daba 4,23 sobre fondoClaro
  // (bajo AA para texto pequeño); #6B6B6B da 4,89 sobre el
  // fondo y ≈5,48 sobre blanco — fijado por test con los
  // tres pares reales del rol (fondo, superficie y hundida).
  // El oscuro (#B0B0B0, 8,64) no se toca.
  static const textoSecundarioClaro = Color(0xFF5F5F5F); // 1.36 (136-278): #6B6B6B daba 4,49 sobre grisTecnico instalado; #5F5F5F da 5,37
  static const textoOscuro = Color(0xFFF5F5F5);
  static const textoSecundarioOscuro = Color(0xFFB0B0B0);

  /// Color de superficie según el tema actual.
  ///
  /// Delega en `colorScheme.surface` (Argón 1.20): en modo normal vale
  /// lo mismo que antes, y en alto contraste respeta el blanco/negro
  /// puro del tema en vez de quedarse en el gris del modo oscuro.
  static Color superficie(BuildContext context) =>
      Theme.of(context).colorScheme.surface;

  /// Color de fondo según el brillo actual.
  ///
  /// 1.45 (F-12): delega en el `scaffoldBackgroundColor`
  /// del tema, como superficie() delega en el esquema —
  /// la versión anterior devolvía los valores
  /// pre-tácticos (#121212/#F5F5F5) ignorando el tema
  /// táctico (pizarra/papel frío) y el alto contraste
  /// que el scaffold SÍ honra, y los degradados y
  /// contenedores que pintan con fondo() quedaban con
  /// un parche de tono contra el resto de la pantalla.
  static Color fondo(BuildContext context) =>
      Theme.of(context).scaffoldBackgroundColor;

  /// Color de borde según el tema actual.
  ///
  /// Delega en `colorScheme.outline` (fijado en [AppTema] al mismo
  /// valor que antes en modo normal, y a negro/blanco puro en alto
  /// contraste). Igual que [superficie], no ignora el alto contraste.
  static Color borde(BuildContext context) =>
      Theme.of(context).colorScheme.outline;

  /// Marco visible de tarjeta/sección según el tema actual
  /// (1.42 · DISENO-C11-ENMARCADO-SYNC). En alto contraste
  /// manda el blanco/negro puro, como el `outline` del tema
  /// — el borde de tarjeta anterior era ese mismo outline,
  /// así que el alto contraste no cambia de aspecto.
  static Color bordeTarjeta(BuildContext context) {
    if (esAltoContraste(context)) {
      return Theme.of(context).brightness == Brightness.dark
          ? Colors.white
          : Colors.black;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? bordeTarjetaOscuro
        : bordeTarjetaClaro;
  }

  /// Color de texto principal según el brillo actual.
  /// 1.50 (B5a-10): en alto contraste manda el puro del
  /// tema (antes texto() solo miraba el brillo y la
  /// promesa HC la cumplían solo fondo/superficie/borde).
  static Color texto(BuildContext context) {
    if (_altoContraste(context)) {
      return Theme.of(context).brightness == Brightness.dark
          ? Colors.white
          : Colors.black;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? textoOscuro
        : textoClaro;
  }

  /// Color de texto secundario según el brillo actual.
  /// 1.50 (B5a-10): en alto contraste, el puro — el
  /// secundario no baja de contraste en HC.
  static Color textoSecundario(BuildContext context) {
    if (_altoContraste(context)) {
      return Theme.of(context).brightness == Brightness.dark
          ? Colors.white
          : Colors.black;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? textoSecundarioOscuro
        : textoSecundarioClaro;
  }

  /// Gradiente naranja (botones primarios, headers).
  /// 1.36 (136-287): el gradiente de marca nace y muere en
  /// la marca — antes arrancaba en #F59E0B (el ámbar de
  /// alerta) y el naranja de la casa no estaba en ningún
  /// extremo. Regla gradiente/plano: gradiente SOLO en el
  /// botón primario de la casa ([BotonPrimario]) y en las
  /// cabeceras de marca; el tema pinta los botones Material
  /// en plano con el mismo extremo inicial.
  static const gradienteNaranja = LinearGradient(
    colors: [naranja, naranjaOscuro],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Gradiente carbón (headers oscuros, login).
  static const gradienteCarbon = LinearGradient(
    colors: [carbon, carbonProfundo],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  /// Azul agua (botón Solo agua, 1.19): se lee al instante como agua.
  static const azulAgua = Color(0xFF1E88E5);

  /// Degradado dosis + agua (1.19): naranja a azul, mezcla de ambos.
  static const gradienteDosisAgua = LinearGradient(
    colors: [naranja, azulAgua],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  // --- 1.32 «Mostrador Táctico» (rediseño de Argón, inventario
  // §4.1) ---
  // Paleta táctica EXACTA del plano. Los tokens anteriores NO se
  // tocan (sus valores están fijados por tests de contraste); estos
  // son nombres NUEVOS que consumen el marco de 4 Pilares, el Dock
  // y los temas [AppTema.tacticoOscuro]/[AppTema.sol]. El naranja
  // de marca (#E8821A) queda RESERVADO al logo y al botón Cobrar;
  // la acción principal del sistema táctico es el cobalto.
  /// Fondo del tema táctico oscuro.
  static const pizarra = Color(0xFF0B0F14);

  /// Fondo del Modo Sol (claro táctico).
  static const papelFrio = Color(0xFFF4F6F8);

  /// Superficie 1 del tema táctico oscuro.
  static const grafitoTactico = Color(0xFF151C24);

  /// 1.35 (UX-02): gris cálido fantasma de los destinos
  /// inactivos de la barra «Grafito» (sobre el cuerpo
  /// grafito, en ambos temas: la barra es de marca).
  static const fantasmaBarra = Color(0xFFA79C8F);

  /// 1.35 (UX-02): sombra de la barra «Grafito» flotante
  /// y su línea de luz superior (blanco al 24 %).
  static const sombraBarra = Color(0x59000000);
  static const luzBarra = Color(0x3DFFFFFF);

  /// Superficie 2 del tema táctico oscuro.
  static const acero = Color(0xFF1E2936);

  /// 1.50 (B5b-17): extremo superior del degradado de
  /// [FondoProfundidad] — vivía como literal suelto
  /// (0xFF10161E) que no era ningún token de la casa.
  static const fondoProfundidadSuperior = Color(0xFF10161E);

  // 1.50 (B5b-07): los extremos de la barra INACTIVA del
  // gráfico de barras — vivían como degradado literal
  // grafito constante en ambos temas (en oscuro se
  // fundía con el fondo; en claro era un grafito ajeno
  // al papel). Pareja por brillo, como todo token.
  static const barraInactivaExtremoOscuro = Color(0xFF3A4552);
  static const barraInactivaClaro = Color(0xFFD3D9DE);
  static const barraInactivaExtremoClaro = Color(0xFFAEB9C4);

  /// Extremos de la barra inactiva según el brillo.
  static List<Color> barraInactivaDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const [grafitoTactico, barraInactivaExtremoOscuro]
          : const [barraInactivaClaro, barraInactivaExtremoClaro];

  /// Superficie 2 del Modo Sol.
  static const grisTecnico = Color(0xFFE8ECEF);

  /// Acción principal y navegación (tema oscuro).
  static const cobalto = Color(0xFF2563EB);

  /// Acción principal y navegación (Modo Sol).
  static const cobaltoOscuro = Color(0xFF1D4ED8);

  /// Éxito / Al día (tema oscuro).
  static const esmeralda = Color(0xFF10B981);

  /// Texto que se lee SOBRE la esmeralda llena en
  /// oscuro (1.47, G147-02: el botón Pausar
  /// protagonista de Actualizaciones): verde casi
  /// negro. Su par de Modo Sol es [sobreVerdeBosque].
  static const sobreEsmeralda = Color(0xFF06231B);

  /// Texto que se lee SOBRE el verde bosque lleno en
  /// Modo Sol (1.48, P-GES-93 · B08-P16: el texto sobre
  /// menta sale de token, no de un `Colors.white`
  /// suelto en la pantalla del actualizador).
  static const sobreVerdeBosque = Color(0xFFFFFFFF);

  /// Éxito / Al día (Modo Sol).
  static const verdeBosque = Color(0xFF047857);

  /// Urgencia media / Por vencer (tema oscuro).
  static const ambarTactico = Color(0xFFFACC15);

  /// Urgencia media / Por vencer (Modo Sol).
  static const ambarTierra = Color(0xFFCA8A04);

  /// Error / Atrasado (tema oscuro).
  static const coral = Color(0xFFEF4444);

  /// Error / Atrasado (Modo Sol).
  static const carmesi = Color(0xFFDC2626);

  /// Estado En Pausa (tema oscuro).
  static const cianHielo = Color(0xFF06B6D4);

  /// Estado En Pausa (Modo Sol).
  static const cianProfundo = Color(0xFF0E7490);

  /// Transferencia / App Plus (tema oscuro).
  static const violetaTactico = Color(0xFF8B5CF6);

  /// Transferencia / App Plus (Modo Sol).
  static const indigoTactico = Color(0xFF6D28D9);

  /// Cuenta a la Casa (tema oscuro; exclusivo, jamás genérico).
  /// 1.48 (F2S-01): era #F59E0B, EL MISMO hex que [alerta] —
  /// un hex, dos significados. El dorado de Casa tiene hex
  /// propio, distinto del ámbar de alerta.
  static const doradoReal = Color(0xFFF0B429);

  /// Cuenta a la Casa (Modo Sol).
  static const doradoRealOscuro = Color(0xFFB45309);

  /// 1.50 (B5a-12): el dorado real de la Casa resuelto
  /// por brillo — era la única pareja de constantes sin
  /// su resolver *De().
  static Color doradoRealDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? doradoReal
          : doradoRealOscuro;

  /// Cobalto de acción según el brillo actual.
  static Color cobaltoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? cobalto
          : cobaltoOscuro;

  /// 1.36 (136-268): verdeDe ES exitoTexto — un solo juego
  /// semántico; la familia táctica deja de ser vocabulario
  /// de estado y queda solo como superficies.
  static Color verdeDe(BuildContext context) => exitoTexto(context);

  /// 1.36 (136-268): ambarDe ES alertaTexto.
  static Color ambarDe(BuildContext context) => alertaTexto(context);

  /// 1.36 (136-268): rojoDe ES errorTexto.
  static Color rojoDe(BuildContext context) => errorTexto(context);




  // --- P0 (1.20, paquete de diseño Argón) ---
  // Superficies con jerarquía: elevada flota sobre la tarjeta, hundida
  // se hunde hacia el fondo. Valores por modo + helpers por brillo.
  static const superficieElevadaClaro = Colors.white;
  static const superficieHundidaClaro = Color(0xFFF0F0F0);
  static const superficieElevadaOscuro = Color(0xFF2A2A2A);
  // 1.50 (B5a-01): la hundida neutra era #121212 — IGUAL al
  // fondo neutro (no se hundía) y MÁS CLARA que la pizarra
  // táctica. Ahora se hunde bajo su fondo, como su nombre.
  static const superficieHundidaOscuro = Color(0xFF0A0A0A);

  // 1.50 (B5a-01): la escalera TÁCTICA de elevada/hundida —
  // los helpers devolvían la escalera neutra ignorando la
  // rama táctica y convivían DOS escaleras oscuras. La
  // elevada táctica es el acero (superficie 2 del plano) y
  // la hundida cae BAJO la pizarra; en Modo Sol, la elevada
  // es el blanco de la tarjeta y la hundida el gris técnico.
  static const superficieElevadaTacticaOscuro = acero;
  static const superficieHundidaTacticaOscuro = Color(0xFF070B10);
  static const superficieElevadaTacticaClaro = Colors.white;
  static const superficieHundidaTacticaClaro = grisTecnico;

  /// 1.35 (UX-09): la detección de alto contraste, pública
  /// para los componentes que se eximen de los efectos de
  /// profundidad (la tarjeta y el fondo del marco).
  static bool esAltoContraste(BuildContext context) =>
      _altoContraste(context);

  /// Detecta el tema de alto contraste (Argón 1.20): [AppTema] fija
  /// `outline` a negro/blanco puro solo en alto contraste, así que el
  /// borde del tema lo delata en ambos brillos.
  static bool _altoContraste(BuildContext context) {
    final esquema = Theme.of(context).colorScheme;
    return Theme.of(context).brightness == Brightness.dark
        ? esquema.outline == Colors.white
        : esquema.outline == Colors.black;
  }

  /// 1.50 (B5a-01): ¿el tema instalado es el táctico? Se
  /// reconoce por su fondo (pizarra en oscuro, papel frío
  /// en claro): es el mismo fondo que el scaffold honra y
  /// que [fondo] ya delega en el tema.
  static bool _esTactico(BuildContext context) {
    final fondo = Theme.of(context).scaffoldBackgroundColor;
    return fondo == pizarra || fondo == papelFrio;
  }

  /// Superficie elevada según el brillo actual (plana en alto contraste).
  static Color superficieElevada(BuildContext context) {
    if (_altoContraste(context)) {
      return Theme.of(context).colorScheme.surface;
    }
    if (_esTactico(context)) {
      return Theme.of(context).brightness == Brightness.dark
          ? superficieElevadaTacticaOscuro
          : superficieElevadaTacticaClaro;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? superficieElevadaOscuro
        : superficieElevadaClaro;
  }

  /// Superficie hundida según el brillo actual (plana en alto contraste).
  static Color superficieHundida(BuildContext context) {
    if (_altoContraste(context)) {
      return Theme.of(context).colorScheme.surface;
    }
    if (_esTactico(context)) {
      return Theme.of(context).brightness == Brightness.dark
          ? superficieHundidaTacticaOscuro
          : superficieHundidaTacticaClaro;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? superficieHundidaOscuro
        : superficieHundidaClaro;
  }

  /// Borde todavía más sutil que [bordeClaro]/[bordeOscuro].
  static const bordeSutilClaro = Color(0xFFEDEDED);
  static const bordeSutilOscuro = Color(0xFF2E2E2E);

  /// Borde sutil según el brillo actual (puro en alto contraste).
  static Color bordeSutil(BuildContext context) {
    if (_altoContraste(context)) {
      return Theme.of(context).colorScheme.outline;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? bordeSutilOscuro
        : bordeSutilClaro;
  }

  // --- 1.36 (136-285): papeles que vivían como literales
  // locales dentro de _tema, ahora con nombre y par ---
  /// Fondo de control deshabilitado (sobre él va
  /// [deshabilitadoTexto]; par declarado: legible como
  /// estado, exento de AA por ser control inactivo pero
  /// VISIBLE por decisión del tema).
  static const deshabilitadoFondoClaro = Color(0xFFE6E6E6);
  static const deshabilitadoFondoOscuro = Color(0xFF2C2C2C);
  static const deshabilitadoTextoClaro = Color(0xFF757575);
  static const deshabilitadoTextoOscuro = Color(0xFF9E9E9E);

  /// 1.50 (B5b-04): el fondo deshabilitado resuelto por
  /// brillo — la otra mitad del par, con su resolver.
  static Color deshabilitadoFondoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? deshabilitadoFondoOscuro
          : deshabilitadoFondoClaro;

  /// 1.50 (B5b-01): el texto deshabilitado resuelto por
  /// brillo — el par de arriba no tenía resolver y cada
  /// primitiva que lo necesitaba lo heredaba del tema.
  static Color deshabilitadoTextoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? deshabilitadoTextoOscuro
          : deshabilitadoTextoClaro;
  /// Interruptor apagado: pista y pulgar por brillo.
  static const interruptorPistaClaro = Color(0xFFC9C9C9);
  static const interruptorPistaOscuro = Color(0xFF555555);
  static const interruptorPistaDeshabClaro = Color(0xFFE0E0E0);
  static const interruptorPistaDeshabOscuro = Color(0xFF333333);
  static const interruptorPulgarClaro = Color(0xFF757575);
  static const interruptorPulgarOscuro = Color(0xFFD8D8D8);
  static const interruptorPulgarDeshabClaro = Color(0xFFBDBDBD);
  static const interruptorPulgarDeshabOscuro = Color(0xFF5A5A5A);
  static const interruptorBordeClaro = Color(0xFF9E9E9E);
  static const interruptorBordeOscuro = Color(0xFF7A7A7A);
  /// Fondo del snack en oscuro (en claro manda carbon).
  static const snackFondoOscuro = Color(0xFF2E2E2E);

  // --- 1.36 (136-269): papeles de CHIP de estado ---
  // La tabla de chips vive aquí, no en componentes: texto
  // de chip por significado y brillo. Reutiliza *Texto
  // donde el valor coincide y tokeniza donde no.
  static const chipExitoOscuro = Color(0xFF4ADE80);
  static const chipInfoOscuro = Color(0xFF60A5FA);
  static const chipAlertaOscuro = Color(0xFFFBBF24);
  static const chipErrorOscuro = Color(0xFFF87171);
  static const chipNeutralClaro = Color(0xFF616161);
  static const chipAgotadoClaro = Color(0xFF4B5563);
  static const chipAgotadoOscuro = Color(0xFF9CA3AF);

  /// Color de texto/borde del chip para un significado
  /// (0=exito 1=info 2=alerta 3=error 4=neutral 5=agotado).
  /// La enum vive en componentes; aquí el índice es el
  /// contrato para no crear dependencia circular.
  /// P-GES-95 (B06-P26): el rango válido se ASEVERA — un
  /// índice fuera de 0..5 cae al color de «agotado» en
  /// release sin que nadie lo note; en debug revienta aquí.
  static Color chipTexto(int significado, bool oscuro) {
    // 1.50 A7e-09 (CONSERVAR): índice + assert por ahora;
    // el enum sería un proyecto de cimiento aparte (mover
    // el enum a diseno y migrar llamadores con tests).
    assert(significado >= 0 && significado <= 5,
        'chipTexto: significado fuera de rango 0..5: $significado');
    switch (significado) {
      case 0:
        return oscuro ? chipExitoOscuro : exitoTextoClaro;
      case 1:
        return oscuro ? chipInfoOscuro : infoOscuro;
      case 2:
        return oscuro ? chipAlertaOscuro : avisoFondo;
      case 3:
        return oscuro ? chipErrorOscuro : errorOscuro;
      case 4:
        return oscuro ? textoSecundarioOscuro : chipNeutralClaro;
      default:
        return oscuro ? chipAgotadoOscuro : chipAgotadoClaro;
    }
  }

  /// 1.50 (B5a-09): el RELLENO del chip para un significado
  /// (mismo índice que [chipTexto]) — la familia de
  /// relleno/gráfico (esmeralda, ámbar táctico, coral,
  /// azul de relleno), DISTINTA de la de texto: los tokens
  /// tácticos son relleno y gráfico, no texto; el texto
  /// del chip sale de [chipTexto] y su fondo, de aquí.
  static Color chipRelleno(int significado, bool oscuro) {
    assert(significado >= 0 && significado <= 5,
        'chipRelleno: significado fuera de rango 0..5: $significado');
    switch (significado) {
      case 0:
        return oscuro ? esmeralda : exito;
      case 1:
        return oscuro ? chipInfoOscuro : info;
      case 2:
        return oscuro ? ambarTactico : alerta;
      case 3:
        return oscuro ? coral : error;
      case 4:
        return oscuro ? bannerGrisA : chipNeutralClaro;
      default:
        return oscuro ? chipAgotadoOscuro : chipAgotadoClaro;
    }
  }

  /// Naranja para texto (Argón 1.20, corrección matemática):
  /// #B45309 pasa AA sobre blanco (5.18:1) Y sobre grises claros
  /// (#F0F0F0: 4.64:1), donde el #C25E00 original se quedaba corto
  /// (4.01:1). Vale también como fondo de badge con texto blanco.
  static const naranjaTexto = Color(0xFF9A4A08); // 1.36 (136-278): #B45309 daba 4,23 sobre grisTecnico instalado; #9A4A08 da 5,27 (6,26 sobre blanco)

  /// Naranja para texto en modo oscuro (el claro se apaga sobre negro).
  static const naranjaTextoOscuro = Color(0xFFFB923C);

  /// Naranja para texto según el brillo actual.
  static Color textoNaranja(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? naranjaTextoOscuro
          : naranjaTexto;

  /// Contenido (texto/icono) sobre fondo naranja.
  static const contenidoClaro = Colors.white; // 1.36 (136-286): antes «sobreNaranja» — su valor es BLANCO y el nombre invitaba al par prohibido (blanco sobre naranja); se nombra por lo que es

  /// Contenido sobre la MARCA (1.29 OG-0, D-01 · GD-01): el
  /// blanco sobre #E8821A da 2,75:1 y falla AA incluso en
  /// texto grande; este grafito da 6,32:1 (y 4,98 sobre el
  /// extremo oscuro del gradiente primario, 8,09 sobre el
  /// ámbar). Lo fijan el tema (botón elevado, botón relleno,
  /// FAB, onPrimary) y por herencia [BotonPrimario]. Regla
  /// de la fundación: blanco sobre naranja, prohibido.
  static const sobreMarca = Color(0xFF1A1A1C);

  /// Superficie y borde tintados de alerta (avisos, no errores).
  static const alertaSuperficieClaro = Color(0xFFFEF3C7);
  static const alertaBordeClaro = Color(0xFFFDE68A);
  static const alertaSuperficieOscuro = Color(0xFF3D2A00);
  static const alertaBordeOscuro = Color(0xFF92600A);

  /// Superficie de alerta según el brillo actual.
  static Color alertaSuperficie(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? alertaSuperficieOscuro
          : alertaSuperficieClaro;

  /// Borde de alerta según el brillo actual.
  static Color alertaBorde(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? alertaBordeOscuro
          : alertaBordeClaro;

  /// Texto de éxito según el brillo actual (rol D-02).
  static Color exitoTexto(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? exitoTextoOscuro
          : exitoTextoClaro;

  /// Texto de alerta según el brillo actual (rol D-02).
  /// OJO: en claro es #9C4A0C, NO alertaOscuro (#D97706 da
  /// 3,19 sobre blanco) ni #B45309 (ese ya es naranjaTexto:
  /// aviso y marca serían el mismo color).
  static Color alertaTexto(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? alertaTextoOscuro
          : alertaTextoClaro;

  /// Texto de error según el brillo actual (rol D-02).
  /// En oscuro es #FF6B6B y no #FF5252: sobre la superficie
  /// elevada de Gestión (#2A2A2A) el FF5252 queda en 4,50
  /// exactos, sin margen; el FF6B6B deja 5,17.
  static Color errorTexto(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? errorTextoOscuro
          : errorTextoClaro;

  /// Texto de información según el brillo actual (rol D-02).
  static Color infoTexto(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? infoTextoOscuro
          : infoTextoClaro;

  // --- Identidad de módulo del Panel (1.29 OG-0, D-05) ---
  // Los 6 tintes viven SOLO en la pastilla del icono del
  // módulo y en su cabecera, siempre junto al nombre del
  // módulo. «Caja y dinero» deja el verde de estado por el
  // dorado (P-07): el verde significa solo «al día»/éxito
  // en toda la app. Guarda: el dorado de módulo no se usa
  // como tinte dentro de las pantallas de caja — dentro
  // del dinero, dorado significa una sola cosa: efectivo.
  /// 1.48 (F2S-01): era #D9A441, compartido con
  /// metodoEfectivo y casaDorado. El bronce de módulo es
  /// hex propio; el #D9A441 queda SOLO en [casaDorado].
  static const moduloCaja = Color(0xFFCD7F32);
  static const moduloClientes = info;
  static const moduloEquipo = naranja;
  static const moduloSuplementos = Color(0xFFA855F7);
  static const moduloConfiguracion = Color(0xFF9AA3B2);
  static const moduloControl = Color(0xFF14B8A6);

  // 1.48 (F2S-02): pares CLAROS de los tintes de módulo,
  // calculados a ≥3:1 sobre blanco (el método que el
  // propio archivo ya aplicaba a método/categórica y los
  // tintes no tenían: configuracion #9AA3B2 daba ≈2,5).
  static const moduloCajaClaro = Color(0xFFA05E1F);
  static const moduloClientesClaro = infoOscuro;
  static const moduloEquipoClaro = naranjaTexto;
  static const moduloSuplementosClaro = Color(0xFF9333EA);
  static const moduloConfiguracionClaro = Color(0xFF64748B);
  static const moduloControlClaro = Color(0xFF0F766E);

  /// Tinte de módulo según el brillo actual (F2S-02):
  /// recibe el token oscuro y devuelve su par claro.
  static Color moduloDe(BuildContext context, Color tinteOscuro) {
    if (Theme.of(context).brightness != Brightness.dark) {
      if (tinteOscuro == moduloCaja) return moduloCajaClaro;
      if (tinteOscuro == moduloClientes) return moduloClientesClaro;
      if (tinteOscuro == moduloEquipo) return moduloEquipoClaro;
      if (tinteOscuro == moduloSuplementos) {
        return moduloSuplementosClaro;
      }
      if (tinteOscuro == moduloConfiguracion) {
        return moduloConfiguracionClaro;
      }
      if (tinteOscuro == moduloControl) return moduloControlClaro;
    }
    return tinteOscuro;
  }

  // --- Categórica de trabajo (1.29 OG-0, D-11) ---
  // Color con función, SIEMPRE junto a la palabra (nombre
  // del entrenador o del método): jamás como estado (un
  // entrenador «en rojo» no significa nada). En oscuro
  // mandan los valores base (6,06–8,67 sobre las
  // superficies); en claro, la variante oscurecida hasta
  // ≥ 3,0 sobre blanco (calculada, no a ojo; el test
  // codificado la verifica).
  static const entrenador2 = Color(0xFF38BDF8);
  static const entrenador2Claro = Color(0xFF2D97C6);
  static const entrenador3 = Color(0xFFA78BFA);
  static const entrenador3Claro = Color(0xFF967DE1);
  static const entrenador4 = Color(0xFF34D399);
  static const entrenador4Claro = Color(0xFF279E73);

  /// Color de la posición [indice] en la lista estable de
  /// entrenadores: 0 = dueño (la marca; en claro, su
  /// variante de texto legible), 1..3 = los siguientes por
  /// ORDEN de la lista — la asignación es por posición,
  /// nunca por nombre escrito en código. Si la lista crece
  /// más allá de 4 personas, los colores rotan: la
  /// categórica distingue de un vistazo hasta 4.
  static Color colorEntrenador(BuildContext context, int indice) {
    // P-GES-95 (B06-P26): el índice es una posición de la
    // lista estable (>= 0); un negativo rotaría igual por el
    // módulo, pero significaría un llamador roto — se
    // asevera en debug en vez de disimularlo.
    assert(indice >= 0, 'colorEntrenador: índice negativo: $indice');
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    switch (indice % 4) {
      case 0:
        return oscuro ? naranja : naranjaTexto;
      case 1:
        return oscuro ? entrenador2 : entrenador2Claro;
      case 2:
        return oscuro ? entrenador3 : entrenador3Claro;
      default:
        return oscuro ? entrenador4 : entrenador4Claro;
    }
  }

  /// Método de pago: efectivo = dorado, transferencia =
  /// azul. Solo junto a la palabra «efectivo» /
  /// «transferencia»: el color refuerza, no sustituye.
  /// 1.48 (F2S-01): era #D9A441 (triple asignación con
  /// moduloCaja y casaDorado). El dorado de efectivo es
  /// hex propio; su par claro sigue siendo
  /// [metodoEfectivoClaro].
  static const metodoEfectivo = Color(0xFFD4A017);
  static const metodoEfectivoClaro = Color(0xFFB28635);
  static const metodoTransferencia = Color(0xFF60A5FA);
  static const metodoTransferenciaClaro = Color(0xFF538ED7);

  /// Dorado de «efectivo» según el brillo actual.
  static Color colorEfectivo(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? metodoEfectivo
          : metodoEfectivoClaro;

  /// Azul de «transferencia» según el brillo actual.
  static Color colorTransferencia(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? metodoTransferencia
          : metodoTransferenciaClaro;
  // --- Roles nacidos en la Oleada 8 de la 1.30 (§9.2) ---
  // Literales que ya eran un rol con nombre en las pantallas y
  // vivían sueltos: la oleada los centraliza con el VALOR
  // EXACTO que ya pintaban (sin cambio visual; un ajuste
  // futuro del rol se hace en un solo sitio).

  /// Verde de marca de WhatsApp (el icono de la acción).
  static const whatsapp = Color(0xFF25D366);

  /// 1.48 (F2S-02): par CLARO del verde WhatsApp — el
  /// #25D366 sobre blanco da ≈1,9:1, bajo el suelo de
  /// señal (≥3:1); el oscuro calculado da 5,43:1.
  static const whatsappClaro = Color(0xFF0E7A3D);

  /// Verde WhatsApp según el brillo actual (F2S-02).
  static Color whatsappDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? whatsapp
          : whatsappClaro;

  /// Cuenta a la Casa: la pastilla dorada — fondo, icono y
  /// texto sobre ese fondo. Tinte claro fijo en ambos temas,
  /// como ya lo pintaban buscar, inscribir y acceso.
  static const casaFondo = Color(0xFFFFF3CD);
  static const casaIcono = Color(0xFFB8860B);
  static const casaTexto = Color(0xFF7A5A00);

  /// 1.48 (F2S-01, regla D12): par OSCURO de la familia
  /// casa* — hasta aquí la pastilla era «tinte claro fijo
  /// en ambos temas» sin par declarado, contra la regla de
  /// pares del propio archivo. Los resolutores de abajo
  /// son la vía de consumo; las constantes claras quedan
  /// para las superficies que simulan papel.
  static const casaFondoOscuro = Color(0xFF3A2E0C);
  static const casaIconoOscuro = Color(0xFFE3B341);
  static const casaTextoOscuro = Color(0xFFF5D67B);

  /// Fondo de la pastilla Casa según el brillo actual (D12).
  static Color casaFondoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? casaFondoOscuro
          : casaFondo;

  /// Icono de la pastilla Casa según el brillo actual (D12).
  static Color casaIconoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? casaIconoOscuro
          : casaIcono;

  /// Texto de la pastilla Casa según el brillo actual (D12).
  static Color casaTextoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? casaTextoOscuro
          : casaTexto;

  /// 1.36 H-B1 (136-473): el MARCO de la Casa en la ficha —
  /// token dorado propio, distinto del alerta de
  /// por-vencer (antes ambos eran AppColores.alerta y una
  /// Casa se leía como un aviso).
  static const casaMarco = Color(0xFFB8860B);

  /// 1.41 (integración): el dorado REAL de la Casa sobre
  /// superficies oscuras — el chip «CUENTA A LA CASA» de la
  /// ficha (adjudicación de la cabecera: dorado real
  /// #D9A441, no ámbar) y el sello dorado de veredicto
  /// (pieza 9: dorado solo Casa y logros).
  /// 1.48 (F2S-01): #D9A441 es SOLO de esta token —
  /// moduloCaja y metodoEfectivo, que lo compartían, tienen
  /// hex propios desde esta pieza. Un hex, un significado.
  static const casaDorado = Color(0xFFD9A441);

  /// Dorado de la pastilla y la línea Plus de Invitados.
  static const doradoPlus = Color(0xFF9A7B0A);

  /// 1.42 (INV-INICIO · D12): par OSCURO del dorado Plus —
  /// todo color nuevo de la sección Invitados/Plus declara
  /// su par para el tema oscuro antes de darse por cerrado
  /// (el #9A7B0A de claro se apaga sobre grafito). Lo usa la
  /// tarjeta «Invitados · App Plus» de Inicio vía
  /// [doradoPlusDe].
  static const doradoPlusOscuro = Color(0xFFD4AF37);

  /// Dorado Plus según el brillo actual (D12).
  static Color doradoPlusDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? doradoPlusOscuro
          : doradoPlus;

  /// Fondo de la vista previa del comprobante, tal y como lo
  /// recibirá el cliente (venta y detalle de suplemento).
  static const comprobanteFondo = Color(0xFFE7F6EC);

  /// Texto de la vista previa del comprobante sobre
  /// [comprobanteFondo]: oscuro FIJO (gris azulado tipo
  /// WhatsApp), jamás el color del tema. La vista previa
  /// simula el papel que recibe el cliente; sin este token
  /// el Text heredaba el color del tema y en modo oscuro
  /// salía blanco sobre el fondo claro — ilegible (campo
  /// de Jc, 2026-12-03: solo se veían los emojis).
  static const comprobanteTexto = Color(0xFF111B21);

  /// Bloque «por revisar» del Panel: superficie cálida propia
  /// con su par claro/oscuro (distinta de alertaSuperficie).
  static const avisoPanelFondoClaro = Color(0xFFFFF6E5);
  static const avisoPanelFondoOscuro = Color(0xFF1B150B);
  static const avisoPanelBordeOscuro = Color(0xFF6B4A12);
  // 1.50 (B5a-12): el par CLARO del borde del panel —
  // era el único token de la familia sin par y sin
  // helper (el llamador improvisaba un alerta con alfa).
  static const avisoPanelBordeClaro = Color(0xFFC98A1B);

  /// Fondo del panel «por revisar» según el brillo.
  static Color avisoPanelFondoDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? avisoPanelFondoOscuro
          : avisoPanelFondoClaro;

  /// Borde del panel «por revisar» según el brillo.
  static Color avisoPanelBordeDe(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? avisoPanelBordeOscuro
          : avisoPanelBordeClaro;

  /// Texto oscuro sobre el botón naranja (primario) de las
  /// acciones rápidas del Panel.
  static const sobreNaranjaOscuro = Color(0xFF171106);

  /// Rojo suave del icono de alerta sobre fondo oscuro (el
  /// mismo valor que colorSignificadoChip usa para el error
  /// en oscuro dentro de componentes).
  static const errorIconoOscuro = Color(0xFFF87171);

  /// Azul del badge de agua, par oscuro/claro (junto a
  /// azulAgua, el del gradiente de dosis de agua).
  static const azulAguaOscuro = Color(0xFF60A5FA);
  static const azulAguaClaro = Color(0xFF2563EB);

  /// Resaltado de coincidencias al buscar dentro de una lista
  /// (modo claro; en oscuro manda el naranja translúcido).
  static const resaltadoBusqueda = Color(0xFFFFF176);
}

/// Tipografía del sistema (V1 1.20, escala contractual).
///
/// Roles y tamaños, sin excepciones en pantallas nuevas:
/// display 32 · metrica 22 · tituloPagina 20 · titulo 18 ·
/// subtitulo 15 · cuerpo 14 · secundario 13 · etiqueta 12 ·
/// metadato 12 · minuscula/microtexto 11.
/// Regla: ningún texto operativo importante por debajo de 12 px;
/// 11 px solo para microtexto no operativo.
class AppTexto {
  AppTexto._();

  /// 1.32 «Mostrador Táctico»: aplica cifras tabulares a
  /// CUALQUIER estilo. El plano (§4.2) exige
  /// `FontFeature.tabularFigures()` en todo contador, importe y
  /// cronómetro del sistema táctico para que las columnas de
  /// dinero no «bailen» al cambiar un dígito; los estilos con
  /// nombre (display, metrica…) ya la traen, este helper cubre
  /// los estilos compuestos al vuelo.
  static TextStyle conTabulares(TextStyle estilo) {
    final previas = estilo.fontFeatures ?? const <FontFeature>[];
    if (previas.contains(const FontFeature.tabularFigures())) {
      return estilo;
    }
    return estilo.copyWith(
      fontFeatures: [...previas, const FontFeature.tabularFigures()],
    );
  }

  /// 1.50 (B5a-11 ≡ B6c-01): la familia de los roles
  /// grandes es Manrope, la de la vara de la casa —
  /// SUSTITUYE a Barlow Condensed (1.35 UI-25 / 1.40
  /// ADJ-TIPO-02). Manrope es más ancho que Barlow:
  /// display, metrica y el nombre del cliente en su
  /// ficha se verifican en la captura del cierre.
  /// 1.50 (B6c-06): los extremos de tracking de la
  /// escalera quedan DECLARADOS como tokens (display
  /// apretado, cifra apretada, panel abierto) — los
  /// valores no cambian; un ajuste futuro se hace aquí.
  static const trackingDisplay = -0.5;
  static const trackingCifra = -0.25;
  static const trackingPanel = 1.6;

  static const familiaDisplay = 'Manrope';

  /// 1.50 (B5a-11 ≡ B6c-01): la familia del CUERPO es
  /// Manrope (400/500/600/700/800 empaquetados) —
  /// sustituye a la Barlow de ADJ-TIPO-02 (1.40). La
  /// llevan los roles de cuerpo de abajo y, vía
  /// `ThemeData`, todo widget Material.
  static const familiaCuerpo = 'Manrope';

  /// 1.36 (136-316): RED DE RESCATE declarada de las
  /// familias de la casa: si un glifo no está en el cmap
  /// de Barlow (→, ✓, ★…), el rescate por glifo cae en
  /// esta fuente ELEGIDA, no en la que el OEM decida.
  /// Frontera de familias (1.50 B5a-11): Manrope =
  /// cifras grandes, nombre del cliente en su ficha
  /// (dato «de marca», 136-303) y cuerpo; Roboto =
  /// solo rescate de glifos ausentes en Manrope.
  static const familiaRespaldo = 'Roboto';

  /// 1.36 (136-316): la familia mono del editor de
  /// GymPedia vive en la declaración, no en un literal
  /// suelto de pantalla (136-311).
  static const familiaCodigo = 'monospace';

  /// Números grandes: dinero, conteos, vencimientos.
  /// 1.23 (Delta Argón 6ª, pulido): cifras tabulares — los
  /// dígitos ocupan el mismo ancho y las columnas de dinero
  /// dejan de «bailar» al cambiar un valor. 1.35 (UI-25):
  /// con Barlow Condensed la feature es real (verificado
  /// en el archivo: los 10 dígitos a 475/498 ud. exactas
  /// con `tnum` activa).
  // 1.50 (B6c-03, parte ejecutable): los pesos de los
  // roles se piden a AppPesos, no como FontWeight sueltos.
  static const display = TextStyle(
    fontFamily: familiaDisplay,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 32,
    fontWeight: AppPesos.bold,
    letterSpacing: trackingDisplay,
    // 1.36 (136-312/318): la línea natural medida de
    // Barlow es 1,20; por debajo, la «g» desborda su caja.
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const displayPequeno = TextStyle(
    fontFamily: familiaDisplay,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 24,
    fontWeight: AppPesos.bold,
    letterSpacing: trackingCifra,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Título de página (P0 1.20). 1.40 (ADJ-TIPO-02):
  /// pasa a la familia de cuerpo (Barlow); las cifras
  /// grandes de dinero siguen en Condensed vía display.
  static const tituloPagina = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 20,
    fontWeight: AppPesos.bold,
    height: 1.25,
    // 1.36 (136-295/314): era el ÚNICO rol Barlow sin
    // tabulares y es el que pinta los totales en texto
    // plano (Pagos por método, pendiente, Mi Día).
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Métrica destacada (P0 1.20): cifra única protagonista.
  static const metrica = TextStyle(
    fontFamily: familiaDisplay,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 22,
    fontWeight: AppPesos.bold,
    letterSpacing: trackingCifra,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Títulos de sección. 1.40 (ADJ-TIPO-02): los roles
  /// de cuerpo declaran la familia de la casa (Barlow)
  /// y su red de rescate; antes no declaraban familia y
  /// caían a la fuente del sistema de cada teléfono.
  static const titulo = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 18,
    fontWeight: AppPesos.bold,
    height: 1.25,
    // 1.50 (B6c-08): tabulares también en los roles
    // base — solo afectan a los dígitos, no a las letras.
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const subtitulo = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 15,
    fontWeight: AppPesos.semibold,
    height: 1.3,
    // 1.50 (B6c-08): tabulares en el rol base.
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Cuerpo normal.
  static const cuerpo = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 14,
    height: 1.5,
    // 1.50 (B6c-08): tabulares en el rol base.
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Texto secundario / hints.
  static const secundario = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 13,
    height: 1.4,
  );

  /// Etiquetas pequeñas (badges, captions).
  static const etiqueta = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 12,
    fontWeight: AppPesos.semibold,
    letterSpacing: 0.3,
    height: 1.2,
  );

  /// Metadato: fecha, autor, detalle secundario en filas (12, regular).
  static const metadato = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 12,
    height: 1.4,
  );

  static const minuscula = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 11,
    height: 1.4,
  );

  /// 1.36 (136-313/314): CIFRA DE FILA — el escalón que le
  /// faltaba a las filas de informe y de libro: cuerpo 14
  /// en negrita y SIEMPRE tabular. Todo importe de fila se
  /// pinta con este rol (o con [conTabulares]); un importe
  /// con el rol de su rótulo es el defecto 136-300.
  static const cifraFila = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 14,
    fontWeight: AppPesos.bold,
    height: 1.4,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 1.36 (136-313): cabecera de SECCIÓN como rol propio
  /// (15, negrita, tracking leve declarado): la escalera
  /// re-nivelada — pantalla 20 · tarjeta 18 · sección 15.
  static const cabeceraSeccion = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 15,
    fontWeight: AppPesos.bold,
    letterSpacing: 0.3,
    height: 1.3,
  );

  /// 1.36 (136-306/313): cabecera de PANEL como rol propio:
  /// su tracking 1.6 era un token practicado en 3 sitios y
  /// declarado en ninguno; aquí queda declarado UNA vez.
  /// Peso 700 por la escalera declarada (136-315 lo fijó
  /// cuando el cuerpo era la fuente del sistema, sin 800
  /// estático; con Barlow el 800 sí existe — ADJ-TIPO-01
  /// lo empaqueta — pero el rol se queda en 700).
  static const cabeceraPanel = TextStyle(
    fontFamily: familiaCuerpo,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 12,
    fontWeight: AppPesos.bold,
    letterSpacing: trackingPanel,
    height: 1.2,
  );

  /// 1.36 (136-315): uso DECLARADO del SemiBold 600
  /// empaquetado de Barlow — los dígitos del teclado del
  /// PIN (antes llegaban al 600 solo como destino
  /// involuntario de un `normal` sobre displayPequeno).
  static const pinDigitos = TextStyle(
    fontFamily: familiaDisplay,
    fontFamilyFallback: [familiaRespaldo],
    fontSize: 24,
    fontWeight: AppPesos.semibold,
    letterSpacing: trackingCifra,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 1.36 (136-311/316): el mono del editor de GymPedia,
  /// desde la declaración de familias.
  static const codigo = TextStyle(
    fontFamily: familiaCodigo,
    fontSize: 13,
    height: 1.4,
  );
}

/// 1.36 (136-280): escala de PESOS declarada. El desvío
/// real de la tipografía no era el tamaño sino el peso
/// (234 copyWith de fontWeight): todo peso nuevo se pide
/// aquí, no como FontWeight suelto.
class AppPesos {
  AppPesos._();
  static const regular = FontWeight.w400;
  static const medio = FontWeight.w500;
  static const semibold = FontWeight.w600;
  static const bold = FontWeight.w700;
  // 1.50 (B6c-03): el extrabold (w800) que Manrope sí
  // empaqueta desde B5a-11 queda expuesto en la escala;
  // la re-nivelación de tamaños de la escalera sigue
  // siendo decisión de Jc con capturas comparadas.
  static const extrabold = FontWeight.w800;
}

/// 1.36 (136-277) declaró aquí una primera tabla
/// concepto → glifo (`AppIconos`). El Yunque de cambios
/// de la 1.36 (C8-01) la jubila: convivía con
/// [IconosCasa] — el catálogo que la app sí consume —
/// proclamándose ambos «únicos» y divergiendo en
/// suplementos. Su único llamador vivo pasó a
/// `IconosCasa.error` (mismo glifo). El catálogo de la
/// casa es [IconosCasa], más abajo.

/// Espaciado consistente (V2 1.20, retícula 4/8 pt).
///
/// Todos los valores son múltiplos de 4; los escalones habituales
/// son 8/12/16/24/32. Márgenes laterales, separación entre
/// secciones, altura de filas y aire interno de tarjetas usan
/// solo estos escalones.
class AppEspacio {
  AppEspacio._();

  /// 1.36 (136-284): REGLA de alturas con texto — toda
  /// altura que aloja texto es INTRÍNSECA o MÍNIMA
  /// (minimumSize / minHeight), nunca fija: con la escala
  /// conjunta máxima (1,45) una altura fija rompe. Los
  /// botones del tema y la barra de pilares ya la cumplen;
  /// una pantalla nueva no escribe `height:` sobre un
  /// contenedor con texto dentro.

  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;

  // 1.50 (B6c-09): tokens SEMÁNTICOS sobre la escalera
  // genérica, con los valores que ya viven (sin cambio
  // de densidad): el margen horizontal 0 de la tarjeta
  // es deliberado (la página aporta su acolchado) y la
  // separación entre tarjetas sigue en sm — subirla a
  // 12 es decisión de Jc en captura, no de esta pieza.
  static const separacionTarjetas = sm;
  static const margenPagina = lg;
  static const aireSeccion = xl;
}

/// Radios de borde.
class AppRadio {
  AppRadio._();

  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  // 1.50 (B5a-03): el radio de TARJETA de la vara de la
  // casa (20) no existía en la escala — la tarjeta vivía
  // en lg (16) y el cardTheme partía la geometría por
  // tema (md en Sol, lg en oscuro). Token propio.
  static const tarjeta = 20.0;
  static const xl = 24.0;
  static const circular = 999.0;

  // 1.30 D1 (UI130-09): vocabulario cerrado de chips —
  // `chip` (circular) para estado, contador y filtro;
  // `tag` (md) SOLO para etiquetas de metadato no
  // interactivas. Antes ChipEstado usaba lg y las
  // insignias artesanales inventaban su radio (20): a la
  // altura real de un chip se parecían pero no coincidían.
  static const chip = circular; // 1.36 (136-281): «tag» se borra: 0 usos
}

/// Tokens de movimiento (1.30 D1, UI130-32 — la fundación).
///
/// El movimiento es un sistema, como el color: duraciones y
/// curvas con nombre, únicos para toda la app. Ningún
/// componente nuevo escribe una duración literal: pide el
/// token. Valores = los que ya vivían repartidos (la ruta
/// respiraba a 220 ms desde la 1.22; el contador de montos,
/// a 300 ms): tokenizar no cambia el ritmo, lo fija.
/// Todo el sistema respeta `MediaQuery.disableAnimations`:
/// con «reducir movimiento» activo, las primitivas nacen
/// puestas, sin animar.
class AppMovimiento {
  AppMovimiento._();

  /// Micro-interacciones: chips, contadores cortos, sellos.
  static const corta = Duration(milliseconds: 150);

  /// 1.45 (F-06): la CORTINA de cambio de pilar/segmento
  /// — un velo plano del color de fondo que se retira
  /// sobre la pantalla ya montada, como en las hermanas.
  /// Sustituye al fundido del IndexedStack entero (un
  /// saveLayer por frame sobre todo lo montado).
  static const cortePestana = Duration(milliseconds: 120);

  /// 1.45 (F-09): el rebote elástico de DeslizarConfirmar
  /// al soltar antes del umbral (pieza 9a de la 1.41 lo
  /// fijó en 450 ms con la elástica de la casa; vivía
  /// como literal en la primitiva).
  static const reboteDeslizar = Duration(milliseconds: 450);

  /// La respiración estándar: transición de ruta, entradas.
  /// 1.45 (F-03, decisión de Jc 2026-12-04): el ritmo de
  /// rutas de la familia se unifica en ~240 ms (antes
  /// 220) con la forma de las hermanas.
  static const media = Duration(milliseconds: 240);

  /// Cifras protagonistas que cuentan hasta su valor.
  static const larga = Duration(milliseconds: 300);

  /// 1.53 (UI-13): el desplazamiento corto hasta el chip
  /// rápido recién activado en Actividad — media fila, no
  /// media pantalla: dura menos que [desplazamiento].
  static const desplazamientoChip = Duration(milliseconds: 200);

  /// 1.53 (UI-13): el revelado de las acciones al deslizar
  /// una fila de Actividad (el gesto P-11): un pulso breve,
  /// más corto que [corta] en intención de respuesta.
  static const reveladoFila = Duration(milliseconds: 160);

  /// El desplazamiento deliberado hasta un bloque lejano
  /// (el «bajar a Por Decidir» del Mostrador, M-4): recorre
  /// media pantalla y por eso dura más que una transición
  /// ordinaria. Nace en la corrección de UI-13 (1.35): el
  /// gesto vivía como literal de 450 ms en home.dart.
  static const desplazamiento = Duration(milliseconds: 450);

  /// Curva de entrada del sistema (la de la ruta desde 1.22).
  static const curva = Curves.easeOutCubic;

  /// Curva de salida del sistema (la inversa de la ruta).
  static const curvaReversa = Curves.easeInCubic;

  /// Curva suave para contadores y fundidos cortos.
  static const curvaSuave = Curves.easeOut;

  /// 1.36 (136-273): familias que el vocabulario no
  /// cubría y cada archivo declaraba como literal.
  /// Feedback: cuánto vive un aviso en pantalla.
  static const avisoCorto = Duration(seconds: 3);
  static const aviso = Duration(seconds: 4);
  static const avisoLargo = Duration(seconds: 6);
  /// Cascada: UN escalón para FadeEntrada e ItemCascada
  /// (antes 35 y 45 ms para el mismo gesto).
  static const cascadaPaso = Duration(milliseconds: 40);
  /// Pulso de atención (píldora de sync, marcadores).
  static const pulso = Duration(milliseconds: 1200);
  /// Celebración (cobro, logro): el ciclo completo.
  static const celebracion = Duration(milliseconds: 950);
  /// Marca: entrada/salida del momento de marca.
  static const marcaEntrada = Duration(milliseconds: 450);
  static const marcaSalida = Duration(milliseconds: 250);
  /// Curvas que el vocabulario no tenía y dos pantallas
  /// escribían sueltas.
  static const curvaSuaveInOut = Curves.easeInOut;
  static const curvaElastica = Curves.elasticOut;

  /// 1.39 (G14-01, ANIM-C1): el suelo de «Reducir
  /// movimiento» — NUNCA cero. Una duración cero en un
  /// widget animado no es «sin animar»: es animar en 0 ms,
  /// y hay transiciones de tamaño que se rompen con ello.
  /// El salto sin animar se hace no construyendo el widget
  /// animado (patrón de FadeEntrada y de la ruta); donde el
  /// widget animado se queda, la duración resuelta es este
  /// suelo de 1 ms.
  static const sueloSinMovimiento = Duration(milliseconds: 1);

  /// 1.36 (136-274): la guarda de «Reducir movimiento»
  /// vive AQUÍ, no en cada llamador: con la bandera activa
  /// (sistema o ajuste de la app, ya sumadas en la raíz)
  /// toda duración resuelta cae al suelo (1.39 G14-01:
  /// antes cero, contra ANIM-C1).
  static Duration resuelta(BuildContext context, Duration duracion) =>
      // 1.45 (F-02): lectura POR ASPECTO, no el
      // MediaQuery entero (que reconstruía al llamador
      // con cualquier cambio de MediaQuery, p. ej. el
      // teclado).
      MediaQuery.disableAnimationsOf(context)
          ? sueloSinMovimiento
          : duracion;

  /// La misma guarda cuando el llamador ya trae la bandera
  /// resuelta como bool (p. ej. _DestinoGrafito de marco).
  static Duration resueltaPor(bool reducido, Duration duracion) =>
      reducido ? sueloSinMovimiento : duracion;

  /// Curva con rebote para celebraciones breves (el sello
  /// de un cobro, la confirmación de una inscripción).
  /// Nace en D6 (UI130-32) al tokenizar las dos superficies
  /// que ya compartían `Curves.easeOutBack` literal: el
  /// gesto es del sistema, no de cada pantalla.
  static const curvaPop = Curves.easeOutBack;
}

/// 1.36 (136-271): opacidades con nombre. El «tinte suave»
/// de un color de estado vale UN paso según el papel:
/// fondo de chip/insignia, borde de ese tinte, selección.
class AppOpacidad {
  AppOpacidad._();
  /// Fondo tintado estándar (chip, insignia, pastilla).
  static const tinte = 0.14;
  /// Tinte suave (fondos grandes, filas).
  /// 1.48 (F2S-03): la escalera se abre — suave/tinte/
  /// fuerte eran 0,12/0,14/0,16, indistinguibles entre
  /// sí; ahora 0,08/0,14/0,24, un paso real por peldaño.
  static const tinteSuave = 0.08;
  /// Tinte fuerte (selección marcada).
  static const tinteFuerte = 0.24;
  /// Borde sobre un tinte.
  static const bordeTinte = 0.35;
  /// Borde suave sobre un tinte.
  static const bordeTinteSuave = 0.22;
  /// Velo tras un diálogo (barrera modal).
  /// 1.48 (F3S-03): la barrera del dialogTheme sale de
  /// esta escala, no del velo por defecto del framework.
  static const velo = 0.54;
  /// Fondo de selección (segmentos, chips elegidos).
  static const seleccion = 0.20;
}

/// 1.36 (136-272): elevación con nombre y equivalente en
/// oscuro. Sustituye a la clase de sombras deprecada
/// que la 1.36 borró (136-281):
/// en claro la profundidad es sombra; en oscuro, borde
/// luminoso + sombra negra marcada (la sombra sola es
/// invisible sobre el fondo casi negro).
class AppElevacion {
  AppElevacion._();

  /// Sombra del nivel (0=plano, 1=tarjeta, 2=flotante).
  static List<BoxShadow> sombra(BuildContext context, int nivel) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    if (AppColores.esAltoContraste(context) || nivel == 0) return const [];
    if (oscuro) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: nivel == 1 ? 0.4 : 0.55),
          blurRadius: nivel == 1 ? 8 : 16,
          offset: Offset(0, nivel == 1 ? 2 : 6),
        ),
      ];
    }
    return [
      BoxShadow(
        color: Colors.grey.withValues(alpha: nivel == 1 ? 0.18 : 0.28),
        blurRadius: nivel == 1 ? 14 : 22,
        offset: Offset(0, nivel == 1 ? 4 : 8),
      ),
    ];
  }

  /// Borde del nivel: en oscuro es la línea de luz que
  /// despega la superficie; en claro, el borde del tema.
  /// 1.48 (F2S-03): el nivel 0 es «plano» de verdad —
  /// devuelve SIN borde, como su [sombra] devuelve la
  /// lista vacía (antes devolvía borde pese a su propia
  /// documentación).
  static Border borde(BuildContext context, int nivel) {
    if (nivel <= 0) return const Border();
    // 1.50 (B5a-05): el borde de nivel habla el MISMO
    // lenguaje que la tarjeta — el marco bordeTarjeta
    // (que ya resuelve el alto contraste a puro). Antes
    // el oscuro salía en luzBarra (blanco 24 %) y el
    // claro en el borde genérico de controles: dos
    // marcos distintos para la misma pieza.
    return Border.all(color: AppColores.bordeTarjeta(context));
  }
}

/// Catálogo de iconos de la casa (auditoría de iconos
/// 1.36): UN icono por concepto, siempre de la familia
/// Material «rounded» — la dominante de la app (299 de
/// 317 glifos distintos en el censo de la 1.36). Antes de
/// escribir un `Icons.*` suelto para uno de estos
/// conceptos, se pide aquí: las variantes `_outlined`,
/// `_outline` y sin sufijo del mismo concepto quedan
/// prohibidas para estos conceptos (la pareja
/// contorno/relleno solo vive donde distingue ESTADO:
/// destino inactivo/activo de la barra de pilares y
/// activo/inactivo de un catálogo). Los conceptos sin
/// entrada siguen con `Icons.*_rounded` directo.
/// EXCEPCIÓN ÚNICA (136-119, decisión de Jc 2026-11-18):
/// «Filtros» es `tune_outlined`, el glifo de Clientes —
/// entre las dos apps manda la alineación del concepto,
/// no la familia rounded de esta casa. No «corregir» a
/// filter_list_rounded en una pasada futura.
/// RESTO NOMBRADO de 136-277 (Yunque 1.36, C8-02): la
/// separación de `Icons.science_rounded` NO está
/// cerrada — Tienda (pilar y dock), Servicios, Botes y
/// Pomos lo siguen compartiendo como literal en sus
/// superficies. Es deuda nombrada de la fila, no un
/// cierre: no darla por hecha en comentarios.
abstract final class IconosCasa {
  static const buscar = Icons.search_rounded;
  static const cerrar = Icons.close_rounded;
  static const volver = Icons.arrow_back_rounded;
  static const ayuda = Icons.help_outline_rounded;
  static const ajustes = Icons.settings_rounded;
  static const historial = Icons.history_rounded;
  static const notificaciones = Icons.notifications_rounded;
  static const filtros = Icons.tune_outlined;
  static const sincronizar = Icons.sync_rounded;
  static const syncError = Icons.sync_problem_rounded;
  static const sinConexion = Icons.cloud_off_rounded;
  static const refrescar = Icons.refresh_rounded;
  static const cliente = Icons.person_rounded;
  static const clientes = Icons.people_rounded;
  static const agregarCliente = Icons.person_add_rounded;
  static const pago = Icons.payments_rounded;
  static const caja = Icons.point_of_sale_rounded;
  static const cartera = Icons.account_balance_wallet_rounded;
  static const recibo = Icons.receipt_long_rounded;
  static const venta = Icons.shopping_bag_rounded;
  static const suplemento = Icons.medication_rounded;
  static const inventario = Icons.inventory_2_rounded;
  static const dosis = Icons.local_drink_rounded;
  static const agua = Icons.water_drop_rounded;
  static const congelacion = Icons.ac_unit_rounded;
  static const vencimiento = Icons.schedule_rounded;
  static const cumpleanos = Icons.cake_rounded;
  static const telefono = Icons.phone_rounded;
  static const chat = Icons.chat_rounded;
  static const foto = Icons.photo_camera_rounded;
  static const galeria = Icons.photo_library_rounded;
  static const imagenRota = Icons.broken_image_rounded;
  static const eliminar = Icons.delete_outline_rounded;
  static const editar = Icons.edit_rounded;
  static const agregar = Icons.add_rounded;
  static const verificar = Icons.fact_check_rounded;
  static const descripcion = Icons.description_rounded;
  static const nota = Icons.sticky_note_2_rounded;
  static const exito = Icons.check_circle_rounded;
  static const error = Icons.error_outline_rounded;
  static const aviso = Icons.warning_amber_rounded;
  static const info = Icons.info_rounded;
  // 1.48 (F2S-19): «pendiente» deja el reloj — el reloj
  // es de «vencimiento» (un icono, un significado); lo
  // pendiente por hacer lleva la lista con reloj.
  static const pendiente = Icons.pending_actions_rounded;

  /// 1.48 (F2S-19): el glifo del Servicio del Dock — la
  /// bandeja de servicio; la barra «Tienda» conserva su
  /// matraz (science): un icono, un significado.
  static const servicio = Icons.room_service_rounded;
  static const calendario = Icons.calendar_month_rounded;
  static const compartir = Icons.share_rounded;
  static const descargar = Icons.download_rounded;
  static const deshacer = Icons.undo_rounded;
  static const candado = Icons.lock_rounded;
  static const trofeo = Icons.emoji_events_rounded;
  static const gimnasio = Icons.fitness_center_rounded;
}

/// 1.33 (diseño): el estilo de aparición de los menús
/// desplegables de la casa — fundido de la duración media
/// con la curva suave de la casa (la ruta además escalona
/// la entrada de los ítems). En esta versión de Flutter el
/// estilo NO es tematizable (PopupMenuThemeData no lo
/// expone): se aplica con esta constante en cada
/// PopupMenuButton y showMenu de la app. Sin ella, la ruta
/// usa los 300 ms lineales del framework y el menú se lee
/// como aparición de golpe.
/// 1.45 (F-10): el estilo dejó de ser una constante —
/// una const no puede consultar el ajuste de
/// movimiento, y con «Reducir movimiento» el menú
/// aparecía animado igual. La duración pasa por
/// [AppMovimiento.resuelta] en cada llamada.
AnimationStyle estiloAparicionMenuDe(BuildContext context) =>
    AnimationStyle(
      duration:
          AppMovimiento.resuelta(context, AppMovimiento.media),
      curve: AppMovimiento.curvaSuave,
      reverseCurve: AppMovimiento.curvaReversa,
    );

/// v1.2.4 (Hark): tema único (claro/oscuro) a partir de los tokens.
/// Antes estaba duplicado en main.dart. Unifica botones (alto mínimo 48,
/// estado deshabilitado visible), campos, diálogos y avisos. Diseño rico,
/// no plano: tarjetas y botones con la elevación del tema (único
/// lenguaje de elevación desde la 1.29, D-18) y el gradiente naranja
/// en el botón primario (BotonPrimario).
/// Yunque 2.34 (F-9): escala de texto EFECTIVA = la de la
/// app × la del sistema, con TECHO conjunto 1.45 (y suelo
/// 0.85). Sin techo, app 1.3 × sistema 1.3 = 1.69 dejaba
/// filas calculadas al píxel (la «Pagado el» del diálogo de
/// pago) a 0-6 px del desborde. El techo es conjunto a
/// propósito: cada escala por separado sigue mandando
/// mientras el producto no se dispare. PURO.
double escalaTextoEfectiva(double escalaApp, double escalaSistema) =>
    (escalaApp * escalaSistema).clamp(0.85, 1.45).toDouble();

/// 1.51 (B6c-02): suelo de escala POR ROL OPERATIVO, sin
/// tocar el suelo global de arriba (0,85, Yunque 2.34: la
/// letra pequeña que el usuario elige se queda). La regla
/// de la casa (cabecera de AppTexto) dice «ningún texto
/// operativo importante por debajo de 12 px; 11 px solo
/// para microtexto no operativo» — pero la escala lineal
/// dejaba el rol etiqueta (12) en 10,2 px a factor 0,85.
/// Este escalador aplica el factor de siempre y, SOLO en
/// los tamaños de rol operativo (base ≥ 12, la escalera
/// contractual de AppTexto), impide rendir por debajo de
/// 12 px efectivos; el microtexto (base < 12: minuscula
/// 11) conserva intacta la escala elegida. A factor ≥ 1
/// no cambia nada. Es el escalador que la raíz (main.dart)
/// instala sobre escalaTextoEfectiva.
class EscalaTextoOperativa extends TextScaler {
  /// El factor conjunto app × sistema ya acotado por
  /// escalaTextoEfectiva (0,85–1,45).
  final double factor;

  const EscalaTextoOperativa(this.factor);

  /// El suelo del rol operativo, en px efectivos: el de
  /// la regla de AppTexto citada arriba.
  static const double sueloOperativo = 12;

  @override
  double scale(double fontSize) {
    final v = fontSize * factor;
    if (fontSize >= sueloOperativo && v < sueloOperativo) {
      return sueloOperativo;
    }
    return v;
  }

  @Deprecated(
      'Use of textScaleFactor was deprecated in preparation for the '
      'upcoming nonlinear text scaling support.')
  @override
  double get textScaleFactor => factor;

  @override
  bool operator ==(Object other) =>
      other is EscalaTextoOperativa && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}

/// Yunque 3 (K3-4): lo que el deslizador «Tamaño de letra»
/// de Ajustes ANUNCIA debe ser la escala EFECTIVA, no la de
/// la app a secas: con el sistema a 1,30, los pasos de app
/// 1,15–1,30 caen todos en el techo 1,45 — la etiqueta
/// cambiaba (115 % → 130 %) y la letra no se movía (zona
/// muerta; simétrica en el suelo con sistema a 0,85).
/// Devuelve el porcentaje efectivo y si el producto entró
/// en clamp, para avisar «limitado por la escala del
/// sistema». PURO.
({int porcentaje, bool limitado}) anuncioEscalaLetra(
    double escalaApp, double escalaSistema) {
  final efectiva = escalaTextoEfectiva(escalaApp, escalaSistema);
  final producto = escalaApp * escalaSistema;
  return (
    porcentaje: (efectiva * 100).round(),
    limitado: (producto - efectiva).abs() > 0.001,
  );
}

/// 1.36 (136-262): el esquema EXPLÍCITO y completo del
/// sistema. Ningún papel lo genera una semilla: cada rol
/// de ColorScheme se elige aquí, por brillo, variante
/// táctica y alto contraste, y el test de la fila fija
/// cada papel. (fromSeed dejaba contenedores, variantes
/// e inversos al algoritmo de Material: de ahí nacían
/// los frentes de «azul cobalto» de DIS-04/F-1…F-9.)
ColorScheme esquemaIron(
  Brightness b, {
  bool tactico = false,
  bool altoContraste = false,
}) {
  final oscuro = b == Brightness.dark;
  if (altoContraste) {
    return ColorScheme(
      brightness: b,
      primary: oscuro ? Colors.white : Colors.black,
      onPrimary: oscuro ? Colors.black : Colors.white,
      primaryContainer: oscuro ? Colors.white : Colors.black,
      onPrimaryContainer: oscuro ? Colors.black : Colors.white,
      secondary: oscuro ? Colors.white : Colors.black,
      onSecondary: oscuro ? Colors.black : Colors.white,
      secondaryContainer: oscuro ? const Color(0xFF2A2A2A) : const Color(0xFFE6E6E6),
      onSecondaryContainer: oscuro ? Colors.white : Colors.black,
      tertiary: AppColores.naranja,
      onTertiary: AppColores.sobreMarca,
      tertiaryContainer: AppColores.naranja,
      onTertiaryContainer: AppColores.sobreMarca,
      error: AppColores.error,
      onError: Colors.white,
      errorContainer: AppColores.errorFondo,
      onErrorContainer: Colors.white,
      surface: oscuro ? Colors.black : Colors.white,
      onSurface: oscuro ? Colors.white : Colors.black,
      surfaceDim: oscuro ? Colors.black : const Color(0xFFE6E6E6),
      surfaceBright: oscuro ? const Color(0xFF2A2A2A) : Colors.white,
      surfaceContainerLowest: oscuro ? Colors.black : Colors.white,
      surfaceContainerLow: oscuro ? const Color(0xFF111111) : const Color(0xFFF7F7F7),
      surfaceContainer: oscuro ? const Color(0xFF1A1A1A) : const Color(0xFFF0F0F0),
      surfaceContainerHigh: oscuro ? const Color(0xFF242424) : const Color(0xFFEAEAEA),
      surfaceContainerHighest: oscuro ? const Color(0xFF2E2E2E) : const Color(0xFFE2E2E2),
      onSurfaceVariant: oscuro ? Colors.white : Colors.black,
      outline: oscuro ? Colors.white : Colors.black,
      outlineVariant: oscuro ? const Color(0xFF8A8A8A) : const Color(0xFF6B6B6B),
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: oscuro ? Colors.white : Colors.black,
      onInverseSurface: oscuro ? Colors.black : Colors.white,
      inversePrimary: oscuro ? Colors.black : Colors.white,
      surfaceTint: Colors.transparent,
    );
  }
  final superficie = tactico
      ? (oscuro ? AppColores.grafitoTactico : Colors.white)
      : (oscuro ? AppColores.superficieOscuro : AppColores.superficieClaro);
  // 1.48 (F2S-03): la ESCALERA de contenedores del tema
  // normal — hasta aquí los cuatro surfaceContainer*
  // colapsaban a contenedorAlto y solo la rama de alto
  // contraste graduaba. Cada peldaño es un paso real
  // desde la superficie, como en la rama HC.
  final (contLow, cont, contHigh, contHighest) = tactico
      ? oscuro
          ? (
              const Color(0xFF182029),
              AppColores.acero,
              const Color(0xFF242F3D),
              const Color(0xFF2A3646),
            )
          : (
              const Color(0xFFFAFBFC),
              AppColores.grisTecnico,
              const Color(0xFFDFE4E8),
              const Color(0xFFD3D9DE),
            )
      : oscuro
          ? (
              const Color(0xFF242424),
              AppColores.superficieElevadaOscuro,
              const Color(0xFF303030),
              const Color(0xFF383838),
            )
          : (
              const Color(0xFFFAFAFA),
              AppColores.superficieHundidaClaro,
              const Color(0xFFEAEAEA),
              const Color(0xFFE2E2E2),
            );
  return ColorScheme(
    brightness: b,
    primary: tactico
        ? (oscuro ? AppColores.cobalto : AppColores.cobaltoOscuro)
        : AppColores.naranja,
    onPrimary: tactico ? Colors.white : AppColores.sobreMarca,
    // 1.48 (F2S-02): pares medidos, no heredados — el
    // contenedor primario sigue al primario REAL (en
    // táctico es cobalto, no un tinte naranja huérfano) y
    // los frentes de tertiary/error dan ≥4,5:1 sobre su
    // fondo en ambos brillos (blanco sobre #1E88E5 daba
    // ≈3,7 y sobre #EF4444 ≈3,8).
    primaryContainer: tactico
        ? (oscuro ? const Color(0xFF1E3A8A) : const Color(0xFFDBEAFE))
        : (oscuro ? const Color(0xFF7A3E08) : const Color(0xFFFFD9AE)),
    onPrimaryContainer: tactico
        ? (oscuro ? const Color(0xFFBFDBFE) : AppColores.textoClaro)
        : (oscuro ? const Color(0xFFFFE3C2) : AppColores.textoClaro),
    secondary: AppColores.carbon,
    onSecondary: Colors.white,
    secondaryContainer: cont,
    onSecondaryContainer:
        oscuro ? AppColores.textoOscuro : AppColores.textoClaro,
    tertiary:
        oscuro ? AppColores.azulAgua : AppColores.azulAguaClaro,
    onTertiary: oscuro ? AppColores.carbonProfundo : Colors.white,
    tertiaryContainer: cont,
    onTertiaryContainer:
        oscuro ? AppColores.textoOscuro : AppColores.textoClaro,
    // 1.48 (F2S-02): en claro el fondo de error del
    // esquema es errorOscuro (blanco encima: 6,47:1); en
    // oscuro se conserva el rojo brillante con frente
    // carbón (4,90:1) — el blanco encima daba ≈3,8.
    error: oscuro ? AppColores.error : AppColores.errorOscuro,
    onError: oscuro ? AppColores.carbonProfundo : Colors.white,
    errorContainer: AppColores.errorFondo,
    onErrorContainer: Colors.white,
    surface: superficie,
    onSurface: oscuro ? AppColores.textoOscuro : AppColores.textoClaro,
    // 1.50 (B5a-01): dim/bright siguen a la MISMA escalera
    // que los helpers — en táctico, dim es el fondo táctico
    // (pizarra/papel frío) y bright la elevada táctica.
    surfaceDim: tactico
        ? (oscuro ? AppColores.pizarra : AppColores.papelFrio)
        : (oscuro ? AppColores.fondoOscuro : AppColores.fondoClaro),
    surfaceBright: tactico
        ? (oscuro
            ? AppColores.superficieElevadaTacticaOscuro
            : AppColores.superficieElevadaTacticaClaro)
        : (oscuro ? AppColores.superficieElevadaOscuro : Colors.white),
    surfaceContainerLowest: superficie,
    surfaceContainerLow: contLow,
    surfaceContainer: cont,
    surfaceContainerHigh: contHigh,
    surfaceContainerHighest: contHighest,
    onSurfaceVariant: oscuro
        ? AppColores.textoSecundarioOscuro
        : AppColores.textoSecundarioClaro,
    outline: oscuro ? AppColores.bordeOscuro : AppColores.bordeClaro,
    outlineVariant:
        oscuro ? AppColores.bordeSutilOscuro : AppColores.bordeSutilClaro,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface:
        oscuro ? AppColores.superficieClaro : AppColores.carbonProfundo,
    onInverseSurface:
        oscuro ? AppColores.textoClaro : AppColores.textoOscuro,
    inversePrimary: AppColores.naranja,
    surfaceTint: Colors.transparent,
  );
}

class AppTema {
  AppTema._();

  /// 1.36 (136-265): claro()/oscuro() dejaron de ser un
  /// par paralelo que nadie instalaba (los tests de la
  /// fundación certificaban temas que producción no
  /// montaba). Queda UN solo par de producción: sol() y
  /// tacticoOscuro(); estos nombres delegan en él.
  static ThemeData claro() => sol();
  static ThemeData oscuro() => tacticoOscuro();

  /// Alto contraste = variante DEL PAR de producción
  /// (conserva las superficies tácticas), no un tema
  /// aparte sin la capa táctica.
  static ThemeData claroAltoContraste() => sol(altoContraste: true);
  static ThemeData oscuroAltoContraste() =>
      tacticoOscuro(altoContraste: true);

  /// 1.32 «Mostrador Táctico» — tema OSCURO del rediseño: fondo
  /// Pizarra, superficies Grafito/Acero y acción principal en
  /// Cobalto (el naranja queda reservado a la marca y a Cobrar).
  /// Se construye SOBRE [_tema] para heredar transiciones,
  /// interruptores, formularios y demás fundación; solo cambian
  /// las superficies y el primario. Los temas claro()/oscuro()
  /// anteriores no se tocan (tests de contraste los fijan).
  ///
  /// 1.33 (pasada de diseño, veredicto de Jc en campo): el
  /// cobalto como acento VISIBLE de navegación queda
  /// retirado — segmentos, indicador de pilares, chips y
  /// filas de lista van en marca (naranja/grafito/blanco)
  /// desde [_tema] y los sitios sueltos. El primario del
  /// esquema se conserva SOLO como fondo de los controles
  /// Material sin tema propio; ya no pinta ninguna
  /// superficie de navegación ni de lista.
  /// 1.36 (136-262/265): el táctico oscuro ES _tema con
  /// la variante táctica del esquema explícito — ya no un
  /// copyWith de primario sobre una semilla naranja.
  static ThemeData tacticoOscuro({bool altoContraste = false}) =>
      _tema(Brightness.dark, tactico: true, altoContraste: altoContraste);

  /// 1.36 (136-262/265): Modo Sol = _tema claro táctico.
  static ThemeData sol({bool altoContraste = false}) =>
      _tema(Brightness.light, tactico: true, altoContraste: altoContraste);

  /// 1.37 (HOME-D2 · E2 de ARGON-137-HOME): el estilo
  /// TONAL de la casa para `FilledButton.tonal` /
  /// `FilledButton.tonalIcon`. En Flutter el
  /// `filledButtonTheme` es ÚNICO para las dos variantes
  /// (el `themeStyleOf` de FilledButton no distingue la
  /// tonal y cualquier color fijado en el tema derrota al
  /// `secondaryContainer` de la variante): el naranja
  /// pleno del tema pintaba también el tonal como botón
  /// primario — «Liquidar Arqueo» competía con «Cobrar» y
  /// lo mismo en los otros 10 usos tonales de la app. La
  /// variante RELLENA conserva su tema de marca (abajo);
  /// el tonal se resuelve contra el esquema explícito
  /// (secondaryContainer / onSecondaryContainer de
  /// esquemaIron, por brillo) y se aplica en cada uso.
  static ButtonStyle estiloBotonTonal(BuildContext context) {
    final esquema = Theme.of(context).colorScheme;
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return FilledButton.styleFrom(
      backgroundColor: esquema.secondaryContainer,
      foregroundColor: esquema.onSecondaryContainer,
      // 1.50 (B5a-08): el deshabilitado del tonal es el
      // MISMO par de la casa que el del resto de botones
      // (antes alfas onSurface 0,12/0,38, un segundo par
      // que no coincidía con deshabilitadoFondo/Texto).
      disabledBackgroundColor: oscuro
          ? AppColores.deshabilitadoFondoOscuro
          : AppColores.deshabilitadoFondoClaro,
      disabledForegroundColor: oscuro
          ? AppColores.deshabilitadoTextoOscuro
          : AppColores.deshabilitadoTextoClaro,
      minimumSize: const Size(64, 48),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.md)),
    );
  }

  static ThemeData _tema(Brightness b, {bool altoContraste = false, bool tactico = false}) {
    final oscuro = b == Brightness.dark;
    final superficie = altoContraste
        ? (oscuro ? Colors.black : Colors.white)
        : tactico
            ? (oscuro ? AppColores.grafitoTactico : Colors.white)
            : (oscuro
                ? AppColores.superficieOscuro
                : AppColores.superficieClaro);
    final borde = altoContraste
        ? (oscuro ? Colors.white : Colors.black)
        : (oscuro ? AppColores.bordeOscuro : AppColores.bordeClaro);
    final texto = altoContraste
        ? (oscuro ? Colors.white : Colors.black)
        : (oscuro ? AppColores.textoOscuro : AppColores.textoClaro);
    final secundario = oscuro
        ? AppColores.textoSecundarioOscuro
        : AppColores.textoSecundarioClaro;
    // 1.36 (136-285): los literales locales del tema son
    // ahora tokens con nombre de AppColores.
    final deshabilitadoFondo = oscuro
        ? AppColores.deshabilitadoFondoOscuro
        : AppColores.deshabilitadoFondoClaro;
    final deshabilitadoTexto = oscuro
        ? AppColores.deshabilitadoTextoOscuro
        : AppColores.deshabilitadoTextoClaro;
    final forma = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadio.md));
    const minimo = Size(64, 48);
    // 1.50 (B5a-06): la superficie del CAMPO no es la de
    // la tarjeta — campo y tarjeta compartían la variable
    // `superficie` y solo los separaba el borde. El campo
    // se hunde: la hundida de SU escalera (táctica o
    // neutra); en alto contraste, plano con la superficie.
    final superficieCampo = altoContraste
        ? superficie
        : tactico
            ? (oscuro
                ? AppColores.superficieHundidaTacticaOscuro
                : AppColores.superficieHundidaTacticaClaro)
            : (oscuro
                ? AppColores.superficieHundidaOscuro
                : AppColores.superficieHundidaClaro);

    return ThemeData(
      useMaterial3: true,
      // 1.36 (136-316) declaró la frontera de familias en
      // el tema; 1.40 (ADJ-TIPO-02) la invierte: el tema
      // FIJA la familia de cuerpo (Barlow) para que todo
      // widget Material herede la de la casa, y la red de
      // rescate del cuerpo cae primero en Barlow y luego
      // en la elegida (Roboto) — NUNCA en Condensed, que
      // era el rescate que mezclaba familias en una línea.
      fontFamily: AppTexto.familiaCuerpo,
      fontFamilyFallback: const [
        AppTexto.familiaCuerpo,
        AppTexto.familiaRespaldo,
      ],
      brightness: b,
      // 1.22 Diseño Bloque 1 (T1): UNA transición del sistema
      // para las 95 rutas (desvanecido + desplazamiento corto,
      // duración y curva únicas), en vez del salto por defecto
      // de cada plataforma.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: TransicionPaginaIron(),
          TargetPlatform.iOS: TransicionPaginaIron(),
          TargetPlatform.windows: TransicionPaginaIron(),
          TargetPlatform.macOS: TransicionPaginaIron(),
          TargetPlatform.linux: TransicionPaginaIron(),
          TargetPlatform.fuchsia: TransicionPaginaIron(),
        },
      ),
      // 1.36 (136-262): esquema EXPLÍCITO completo; ningún
      // papel nace de una semilla.
      colorScheme: esquemaIron(b,
          tactico: tactico, altoContraste: altoContraste),
      // 1.36 H-B1 (136-348): el alto contraste también manda
      // sobre el fondo — blanco/negro puros como la superficie.
      scaffoldBackgroundColor: altoContraste
          ? (oscuro ? Colors.black : Colors.white)
          : tactico
              ? (oscuro ? AppColores.pizarra : AppColores.papelFrio)
              : (oscuro ? AppColores.fondoOscuro : AppColores.fondoClaro),
      // 1.24.2 (reporte de campo de Jc): sin switchTheme, el
      // interruptor APAGADO por defecto de Material 3 casi no
      // contrasta sobre las superficies oscuras de la casa y se
      // veía como una mancha (Inscribir, Ajustes). OFF siempre
      // visible: pista gris clara y pulgar claro en oscuro;
      // ON sigue en el naranja de marca (el por defecto).
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.disabled)) {
            return oscuro
                ? AppColores.interruptorPistaDeshabOscuro
                : AppColores.interruptorPistaDeshabClaro;
          }
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return oscuro
              ? AppColores.interruptorPistaOscuro
              : AppColores.interruptorPistaClaro;
        }),
        thumbColor: WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.disabled)) {
            return oscuro
                ? AppColores.interruptorPulgarDeshabOscuro
                : AppColores.interruptorPulgarDeshabClaro;
          }
          if (estados.contains(WidgetState.selected)) {
            // 1.50 (B5a-12): sobre la marca va sobreMarca,
            // como la marca del checkbox y de los pickers
            // (antes blanco, contra la norma de la casa).
            return AppColores.sobreMarca;
          }
          return oscuro
              ? AppColores.interruptorPulgarOscuro
              : AppColores.interruptorPulgarClaro;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return oscuro
              ? AppColores.interruptorBordeOscuro
              : AppColores.interruptorBordeClaro;
        }),
      ),
      // Yunque 1.34 (DIS-04, decisión con la delegación de
      // Jc): los controles de selección y los selectores de
      // fecha/hora NO tenían tema de componente y Material 3
      // los pinta con `colorScheme.primary` — que en los
      // temas de producción (sol/tacticoOscuro, que ponen el
      // primary en cobalto) salía AZUL COBALTO plano: casillas
      // (14), radios (24), deslizadores (4) y los diálogos de
      // fecha (16) y hora (3) de toda la app, el mismo azul
      // que Jc rechazó en la 1.32. Aquí quedan fijados a la
      // marca SIN tocar el primary del esquema (su radio de
      // impacto no es enumerable: navegación y superficies lo
      // comparten a propósito).
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((estados) {
          // 1.50 (B5a-08): rama deshabilitada — el par de
          // la casa, no el gris por defecto del framework.
          if (estados.contains(WidgetState.disabled)) {
            return deshabilitadoTexto;
          }
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(AppColores.sobreMarca),
        side: BorderSide(color: secundario, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((estados) {
          // 1.50 (B5a-08): rama deshabilitada, como la
          // casilla — el par deshabilitado de la casa.
          if (estados.contains(WidgetState.disabled)) {
            return deshabilitadoTexto;
          }
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return secundario;
        }),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColores.naranja,
        thumbColor: AppColores.naranja,
        // 1.50 (B5a-04): el deslizador deshabilitado también
        // tiene receta — el par deshabilitado de la casa,
        // no el gris por defecto del framework.
        disabledActiveTrackColor: deshabilitadoTexto,
        disabledInactiveTrackColor:
            deshabilitadoTexto.withValues(alpha: 0.35),
        disabledThumbColor: deshabilitadoTexto,
        overlayColor:
            AppColores.naranja.withValues(alpha: AppOpacidad.tinte),
        inactiveTrackColor: secundario.withValues(alpha: 0.35),
        // Yunque 2.34 (F-6): la burbuja del valor salía
        // cobalto (primary del esquema de producción).
        valueIndicatorColor: AppColores.naranja,
        valueIndicatorTextStyle:
            const TextStyle(color: AppColores.sobreMarca),
      ),
      // Yunque 2.34 (F-1): sin tabBarTheme, el indicador y la
      // etiqueta activa de las pestañas salían cobalto en 9
      // de 10 sitios (primary de producción). La etiqueta NO
      // seleccionada no se fija aquí: depende de la
      // superficie (barra oscura o tarjeta clara) y el valor
      // del SDK la resuelve por contexto.
      // Yunque 3 (K3-2): la etiqueta activa se resuelve por
      // brillo — el naranja gráfico como TEXTO sobre el
      // AppBar claro queda a 2,5:1; en claro manda el rol de
      // texto (naranjaTexto, 4,57:1). El indicador (raya,
      // gráfico) sigue naranja en ambos.
      tabBarTheme: TabBarThemeData(
        indicatorColor: AppColores.naranja,
        labelColor:
            oscuro ? AppColores.naranja : AppColores.naranjaTexto,
        // 1.50 (B5a-04): la etiqueta NO seleccionada se
        // fija aquí (antes «la resuelve el SDK por
        // contexto» y cada superficie salía distinta):
        // el secundario de la casa.
        unselectedLabelColor: secundario,
        // 1.50 (B6c-04): las pestañas titulan con el rol
        // de los segmentos (subtitulo, 15) — la navegación
        // principal no hereda la letra más pequeña (12).
        labelStyle: AppTexto.subtitulo,
        unselectedLabelStyle: AppTexto.subtitulo,
      ),
      // Yunque 4 (L8-1): sin expansionTileTheme, el chevron
      // de los ExpansionTile EXPANDIDOS salía cobalto (el
      // iconColor por defecto de M3 es el primary del
      // esquema de producción) en los 12 plegables de la
      // app. Colapsado sigue el tono secundario del texto;
      // expandido, el naranja de marca.
      expansionTileTheme: ExpansionTileThemeData(
        iconColor: AppColores.naranja,
        collapsedIconColor: secundario,
        // 1.50 (B5a-04): fondos fijados — expandido y
        // colapsado viven sobre la superficie del tema,
        // no sobre el fondo que el framework adivine.
        backgroundColor: superficie,
        collapsedBackgroundColor: superficie,
      ),
      // Yunque 2.34 (F-3): cursor, selección y manijas de los
      // campos de texto en la marca (salían cobalto por el
      // primary de producción, como los controles de DIS-04).
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppColores.naranja,
        selectionColor:
            AppColores.naranja.withValues(alpha: AppOpacidad.bordeTinte),
        selectionHandleColor: AppColores.naranjaOscuro,
      ),
      datePickerTheme: DatePickerThemeData(
        dayBackgroundColor: WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return null;
        }),
        dayForegroundColor: WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.sobreMarca;
          }
          return null;
        }),
        todayBorder: const BorderSide(color: AppColores.naranja),
        // Yunque 2.34 (F-4): «hoy» y el selector de AÑO
        // también en la marca (salían cobalto). La celda
        // «hoy» del selector de RANGO la fuerza el SDK por su
        // cuenta y no es temable: residual aceptado.
        todayForegroundColor:
            WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.sobreMarca;
          }
          // 1.36 H-B1 (136-346): «hoy» es texto — por brillo.
          return oscuro ? AppColores.naranja : AppColores.naranjaTexto;
        }),
        yearBackgroundColor:
            WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return null;
        }),
        yearForegroundColor:
            WidgetStateProperty.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.sobreMarca;
          }
          return null;
        }),
      ),
      timePickerTheme: TimePickerThemeData(
        // La manecilla del reloj era cobalto por el primary
        // de producción.
        dialHandColor: AppColores.naranja,
        // Yunque 2.34 (F-5): el selector AM/PM y las cajas de
        // hora/minuto también en la marca. La nota de DIS-04
        // («dayPeriodColor no admite resolución por estado»)
        // era FALSA en este SDK: admite WidgetStateColor.
        dayPeriodColor: WidgetStateColor.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja;
          }
          return AppColores.naranja
              .withValues(alpha: AppOpacidad.tinteSuave);
        }),
        dayPeriodTextColor: WidgetStateColor.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.sobreMarca;
          }
          // 1.48 (F2S-02): el texto AM/PM sin seleccionar
          // se resuelve por brillo — el naranjaOscuro fijo
          // daba ≈3,5:1 en claro (el mismo motivo por el
          // que existe naranjaTexto).
          return oscuro
              ? AppColores.naranjaOscuro
              : AppColores.naranjaTexto;
        }),
        hourMinuteColor: WidgetStateColor.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            return AppColores.naranja
                .withValues(alpha: AppOpacidad.tinteFuerte);
          }
          return AppColores.naranja
              .withValues(alpha: AppOpacidad.tinteSuave);
        }),
        hourMinuteTextColor: WidgetStateColor.resolveWith((estados) {
          if (estados.contains(WidgetState.selected)) {
            // 1.48 (F2S-02): resuelto por brillo, como el
            // resto de textos naranja del tema.
            return oscuro
                ? AppColores.naranjaOscuro
                : AppColores.naranjaTexto;
          }
          return oscuro ? Colors.white : AppColores.carbon;
        }),
      ),
      appBarTheme: AppBarTheme(
        // 1.50 (B5a-10): rama de alto contraste — fondo y
        // frente puros, como el resto de la promesa HC.
        backgroundColor: altoContraste
            ? (oscuro ? Colors.black : Colors.white)
            : tactico
                ? (oscuro
                    ? AppColores.grafitoTactico
                    : AppColores.papelFrio)
                : (oscuro
                    ? AppColores.carbonProfundo
                    : AppColores.carbon),
        foregroundColor: altoContraste
            ? (oscuro ? Colors.white : Colors.black)
            : (tactico && !oscuro)
                ? AppColores.sobreMarca
                : Colors.white,
        elevation: 2,
        scrolledUnderElevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        centerTitle: false,
        // 1.36 (136-305/313): la AppBar titula con el rol
        // de PÁGINA (20), no con el de tarjeta (18).
        titleTextStyle: AppTexto.tituloPagina.copyWith(
            color: altoContraste
                ? (oscuro ? Colors.white : Colors.black)
                : (tactico && !oscuro)
                    ? AppColores.sobreMarca
                    : Colors.white),
      ),
      cardTheme: CardThemeData(
        color: superficie,
        // Sombra sutil del tema: la elevación de las tarjetas
        // vive AQUÍ y solo aquí (1.29 D-18).
        elevation: 2,
        shadowColor: oscuro
            ? Colors.black.withValues(alpha: 0.6)
            : Colors.black.withValues(alpha: 0.18),
        surfaceTintColor: Colors.transparent,
        margin: const EdgeInsets.only(bottom: AppEspacio.sm),
        shape: RoundedRectangleBorder(
          // 1.50 (B5a-03): UN radio de tarjeta en ambos
          // temas de producción (antes md en Sol y lg en
          // oscuro para la misma tarjeta).
          borderRadius: BorderRadius.circular(AppRadio.tarjeta),
          // 1.42 (DISENO-C11-ENMARCADO-SYNC): el oscuro
          // táctico pinta el marco VISIBLE de tarjeta
          // (bordeTarjeta, blanco 25 %) — luzBarra era
          // blanco 24 %, el mismo marco con otro nombre.
          // El Sol conserva su 1,5 dp de grafito del plano
          // §4.1 (ya visible; no se debilita a A9B4C4).
          // 1.50 (B5a-05): el Sol también habla bordeTarjeta
          // (antes sobreMarca a 1,5 px, un cuarto lenguaje
          // de borde solo para esta rama).
          side: tactico
              ? (oscuro
                  ? const BorderSide(
                      color: AppColores.bordeTarjetaOscuro, width: 1)
                  : const BorderSide(
                      color: AppColores.bordeTarjetaClaro, width: 1))
              // 1.48 (F2S-03): la rama no táctica consume
              // el MISMO marco de tarjeta (bordeTarjeta)
              // que el resto del sistema, no el borde
              // genérico de controles — un solo camino de
              // borde de tarjeta. En alto contraste manda
              // el puro, como en bordeTarjeta().
              : BorderSide(
                  color: altoContraste
                      ? (oscuro ? Colors.white : Colors.black)
                      : (oscuro
                          ? AppColores.bordeTarjetaOscuro
                          : AppColores.bordeTarjetaClaro)),
        ),
      ),
      dividerTheme: DividerThemeData(color: borde, thickness: 1, space: 1),
      // 1.30 D3 (UI130-15): superficie ÚNICA de las hojas:
      // fondo del tema, radio superior xl y SIN asa del
      // framework (la pinta HojaAccion, con su geometría).
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: superficie,
        modalBackgroundColor: superficie,
        // 1.50 (B5a-05): la hoja lleva el borde del tema
        // como side (antes ningún modal declaraba lado).
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppRadio.xl)),
          side: BorderSide(color: borde),
        ),
        showDragHandle: false,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: superficie,
        // 1.48 (F3S-03): cierre del tema de diálogos —
        // barrera con el velo de la escala de opacidad y
        // estilo de contenido de la casa (antes el diálogo
        // Material heredaba el velo y el cuerpo del
        // framework). El radio xl ya era de la casa.
        barrierColor: Colors.black.withValues(alpha: AppOpacidad.velo),
        // 1.50 (B5a-05): el diálogo declara su lado con el
        // borde del tema, como la hoja.
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.xl),
            side: BorderSide(color: borde)),
        titleTextStyle: AppTexto.titulo.copyWith(color: texto),
        contentTextStyle: AppTexto.cuerpo.copyWith(color: texto),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // 1.50 (B5a-10): rama de alto contraste — la barra
        // es la superficie inversa pura y su texto y su
        // acción, el puro contrario.
        backgroundColor: altoContraste
            ? (oscuro ? Colors.white : Colors.black)
            : (oscuro ? AppColores.snackFondoOscuro : AppColores.carbon),
        contentTextStyle: AppTexto.cuerpo.copyWith(
            color: altoContraste
                ? (oscuro ? Colors.black : Colors.white)
                : Colors.white),
        actionTextColor: altoContraste
            ? (oscuro ? Colors.black : Colors.white)
            : AppColores.naranja,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.md)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColores.naranja,
          // 1.29 D-01: letra grafito sobre la marca.
          foregroundColor: AppColores.sobreMarca,
          disabledBackgroundColor: deshabilitadoFondo,
          disabledForegroundColor: deshabilitadoTexto,
          elevation: 2,
          shadowColor: AppColores.naranja.withValues(alpha: 0.45),
          minimumSize: minimo,
          shape: forma,
          // D-16 (1.21): el 16 literal no existe en la escala;
          // el botón primario usa el rol subtitulo (15).
          textStyle:
              AppTexto.subtitulo.copyWith(fontWeight: FontWeight.bold),
        ),
      ),
      // 1.37 (HOME-D2): este tema manda SOLO sobre la
      // variante rellena en la práctica de la casa: la
      // tonal NO debe heredar estos colores — cada uso
      // tonal lleva AppTema.estiloBotonTonal (ver su
      // doc: Flutter comparte este tema entre variantes).
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColores.naranja,
          // 1.29 D-01: letra grafito sobre la marca.
          foregroundColor: AppColores.sobreMarca,
          disabledBackgroundColor: deshabilitadoFondo,
          disabledForegroundColor: deshabilitadoTexto,
          minimumSize: minimo,
          shape: forma,
          // 1.48 (F2S-04): el primario fija su textStyle
          // como el resto de la familia — sin él heredaba
          // labelLarge (etiqueta, 12) y el botón principal
          // llevaba el rótulo MENOR que el secundario.
          textStyle:
              AppTexto.subtitulo.copyWith(fontWeight: FontWeight.bold),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: texto,
          disabledForegroundColor: deshabilitadoTexto,
          side: BorderSide(color: borde, width: 1.5),
          minimumSize: minimo,
          shape: forma,
          textStyle:
              AppTexto.subtitulo.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          // 1.36 H-B1 (136-346): el texto del botón se resuelve
          // por brillo — en claro manda el rol de texto.
          foregroundColor:
              oscuro ? AppColores.naranja : AppColores.naranjaTexto,
          disabledForegroundColor: deshabilitadoTexto,
          // 1.48 (F2S-06): el TextButton del tema sube al
          // suelo de 48 de alto, como el SegmentedButton.
          minimumSize: const Size(48, 48),
          // 1.48 (F2S-04): forma cerrada también en el
          // TextButton (solo el Filled la fijaba).
          shape: forma,
          textStyle:
              AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        // 1.50 (B5a-06): relleno hundido propio del campo.
        fillColor: superficieCampo,
        // 1.50 (B6c-12): la etiqueta del campo declara su
        // ROL (cuerpo), no solo el color — sin tamaño caía
        // a los slots pequeños del textTheme.
        labelStyle: AppTexto.cuerpo.copyWith(color: secundario),
        // 1.36 H-B1 (136-346): etiqueta flotante = texto, por brillo.
        // 1.50 (B6c-12): con su rol (subtitulo), no solo color.
        floatingLabelStyle: AppTexto.subtitulo.copyWith(
            color: oscuro ? AppColores.naranja : AppColores.naranjaTexto),
        // 1.50 (B6c-12): ayuda, error y contador con rol
        // propio (metadato, 12) — el error de un campo no
        // puede caer a 11 px.
        helperStyle: AppTexto.metadato.copyWith(color: secundario),
        errorStyle:
            AppTexto.metadato.copyWith(color: AppColores.error),
        counterStyle: AppTexto.metadato.copyWith(color: secundario),
        contentPadding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.md),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
            borderSide: BorderSide(color: borde)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
            borderSide: BorderSide(color: borde)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
            // 1.48 (F2S-02): la señal de foco se resuelve
            // por brillo (variante H-B1) — el naranja crudo
            // sobre blanco da ≈2,9:1, bajo el suelo de
            // señal; en claro manda naranjaTexto.
            borderSide: BorderSide(
                color: oscuro
                    ? AppColores.naranja
                    : AppColores.naranjaTexto,
                width: 2)),
        // 1.50 (B5a-08): el borde de error pesa 2 px como
        // el de foco (antes 1 px: la señal de error era la
        // MÁS fina de las señales del campo).
        errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
            borderSide:
                const BorderSide(color: AppColores.error, width: 2)),
        focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadio.md),
            borderSide:
                const BorderSide(color: AppColores.error, width: 2)),
        errorMaxLines: 3,
      ),
      chipTheme: ChipThemeData(
        // 1.50 (B5a-04): fondo y deshabilitado del chip
        // fijados (la superficie y el par deshabilitado
        // de la casa).
        backgroundColor: superficie,
        disabledColor: deshabilitadoFondo,
        selectedColor:
            AppColores.naranja.withValues(alpha: AppOpacidad.seleccion),
        side: BorderSide(color: borde),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.circular)),
        labelStyle: AppTexto.etiqueta.copyWith(color: texto),
        // 1.48 (F2S-04): la selección del chip se señala
        // también en el TEXTO y la marca (antes solo
        // cambiaba el fondo al 20 %): la etiqueta elegida
        // va en el rol de texto de marca por brillo y la
        // marca de verificación también.
        secondaryLabelStyle: AppTexto.etiqueta.copyWith(
            color: oscuro
                ? AppColores.naranjaTextoOscuro
                : AppColores.naranjaTexto,
            fontWeight: FontWeight.w700),
        checkmarkColor: oscuro
            ? AppColores.naranjaTextoOscuro
            : AppColores.naranjaTexto,
        // 1.33 (diseño): el icono-avatar de un chip sin
        // color propio caía al primario del esquema —
        // cobalto en los temas tácticos (así salían azules
        // los chips de «Qué le falta» de la ficha y los
        // enlaces en chip del Pilar Negocio). La familia
        // de chips lleva el naranja de texto de la marca;
        // un icono con color explícito manda sobre esto.
        iconTheme: IconThemeData(
            color: oscuro
                ? AppColores.naranjaTextoOscuro
                : AppColores.naranjaTexto),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          // 1.48 (F2S-04): textStyle fijo, como el resto
          // de la familia de botones (heredaba etiqueta 12).
          textStyle:
              AppTexto.subtitulo.copyWith(fontWeight: FontWeight.w600),
          selectedBackgroundColor:
              AppColores.naranja.withValues(alpha: AppOpacidad.seleccion),
          selectedForegroundColor: texto,
          // 1.33 (diseño, cazado en captura): sin
          // foregroundColor, el segmento SIN seleccionar
          // resolvía a null y el botón caía al primario
          // del esquema — cobalto en los temas tácticos:
          // icono y texto de los segmentos inactivos se
          // pintaban de azul plano en los tres pilares.
          // Gris legible de la casa, explícito; el activo
          // sigue blanco sobre el tinte de marca.
          foregroundColor: secundario,
          // 1.32 (integración, RD-1 del inventario): el
          // SegmentedButton es la navegación principal de
          // los Pilares 2/3/4 y de Servicios: su objetivo
          // táctil es 48 dp de alto, no los 44 de antes
          // (Material 3 parte de 40). En el mostrador, con
          // las manos ocupadas, es el fallo táctil más
          // probable del rediseño.
          minimumSize: const Size(48, 48),
        ),
      ),
      // 1.33 (diseño): los menús desplegables no tenían
      // tema y heredaban los defectos del framework: el
      // color por defecto es el surfaceContainer del
      // esquema — sembrado en naranja, sale el rectángulo
      // MARRÓN/carmelita que Jc vio en el menú del avatar —
      // con esquinas casi rectas y la animación lineal de
      // 300 ms de serie, que se lee como aparición de
      // golpe. Aquí quedan la superficie de la casa, el
      // radio grande con borde y la sombra propia; el
      // ESTILO de aparición no es tematizable en esta
      // versión de Flutter (PopupMenuThemeData no lo
      // expone) y va en la constante compartida
      // [estiloAparicionMenu], aplicada en cada
      // PopupMenuButton/showMenu de la app. Lo demás lo
      // heredan los 12 PopupMenuButton y el showMenu;
      // los DropdownButton no pasan por esta ruta (su
      // menú es del propio control).
      popupMenuTheme: PopupMenuThemeData(
        color: superficie,
        elevation: 8,
        shadowColor: Colors.black.withValues(alpha: 0.4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.lg),
          side: BorderSide(color: borde),
        ),
        textStyle: AppTexto.cuerpo.copyWith(color: texto),
      ),
      // 1.48 (F2S-02): el indicador de progreso, señal
      // fina, también con la variante por brillo H-B1.
      // 1.48 (F3S-03): la PISTA (lo no recorrido) también
      // queda tokenizada — el secundario al peldaño fuerte
      // de la escala de opacidad, no el gris del framework.
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: oscuro ? AppColores.naranja : AppColores.naranjaTexto,
        linearTrackColor:
            secundario.withValues(alpha: AppOpacidad.tinteFuerte),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: secundario,
        // 1.50 (B6c-04): el acolchado de la fila queda
        // declarado (era el por defecto del framework).
        contentPadding:
            const EdgeInsets.symmetric(horizontal: AppEspacio.lg),
        minVerticalPadding: AppEspacio.sm,
        // 1.50 (B5a-04/B5a-07): la fila seleccionada se
        // pinta con la receta ÚNICA de selección de la
        // casa (tinte de marca al peldaño «selección»),
        // no con el primaryContainer cobalto del esquema;
        // y los textos de la fila llevan sus roles.
        selectedTileColor:
            AppColores.naranja.withValues(alpha: AppOpacidad.seleccion),
        selectedColor: texto,
        titleTextStyle: AppTexto.cuerpo.copyWith(color: texto),
        subtitleTextStyle:
            AppTexto.secundario.copyWith(color: secundario),
      ),
      // 1.48 (F3S-03): el FAB cierra su tema — forma de la
      // escala de radios (lg, la de tarjeta) y elevación
      // del nivel flotante de la casa (2, como la tarjeta
      // del tema), sin el salto de elevación del framework
      // al pulsar. Los FAB vivos heredan esto tal cual.
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColores.naranja,
        // 1.29 D-01: icono grafito sobre la marca.
        foregroundColor: AppColores.sobreMarca,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadio.lg))),
        elevation: 2,
        highlightElevation: 2,
        disabledElevation: 0,
      ),
      navigationBarTheme: tactico
          ? NavigationBarThemeData(
              backgroundColor: oscuro
                  ? AppColores.grafitoTactico
                  : AppColores.papelFrio,
              // 1.50 (B5a-07): el indicador usa el peldaño
              // ÚNICO de selección en ambos brillos (antes
              // 35 % en oscuro y 24 % en claro).
              indicatorColor: AppColores.naranja
                  .withValues(alpha: AppOpacidad.seleccion),
              // 1.50 (B5a-04): icono y etiqueta por estado
              // fijados (antes los resolvía el framework).
              iconTheme: WidgetStateProperty.resolveWith((estados) =>
                  IconThemeData(
                      color: estados.contains(WidgetState.selected)
                          ? texto
                          : secundario)),
              labelTextStyle: WidgetStateProperty.resolveWith(
                  (estados) => AppTexto.etiqueta.copyWith(
                      color: estados.contains(WidgetState.selected)
                          ? texto
                          : secundario)),
            )
          // 1.48 (F2S-04): la rama no táctica ya no es una
          // constante vacía — mismo indicador de marca si
          // un NavigationBar aparece fuera del táctico.
          : NavigationBarThemeData(
              backgroundColor: superficie,
              indicatorColor: AppColores.naranja
                  .withValues(alpha: AppOpacidad.seleccion),
              iconTheme: WidgetStateProperty.resolveWith((estados) =>
                  IconThemeData(
                      color: estados.contains(WidgetState.selected)
                          ? texto
                          : secundario)),
              labelTextStyle: WidgetStateProperty.resolveWith(
                  (estados) => AppTexto.etiqueta.copyWith(
                      color: estados.contains(WidgetState.selected)
                          ? texto
                          : secundario)),
            ),
      // 1.36 (136-280): TextTheme COMPLETO (15 ranuras de
      // Material, todas desde AppTexto) y bodyMedium vuelve
      // al cuerpo (14), no al secundario (13). El solape
      // etiqueta/metadato (ambos 12) se resuelve por PESO y
      // tracking declarados: etiqueta = w600 + 0,3 de
      // tracking (rótulo); metadato = regular sin tracking
      // (dato). Los tamaños de rol los re-nivela S2.
      textTheme: const TextTheme(
        displayLarge: AppTexto.display,
        displayMedium: AppTexto.displayPequeno,
        displaySmall: AppTexto.metrica,
        headlineLarge: AppTexto.displayPequeno,
        headlineMedium: AppTexto.tituloPagina,
        headlineSmall: AppTexto.titulo,
        titleLarge: AppTexto.titulo,
        titleMedium: AppTexto.subtitulo,
        titleSmall: AppTexto.secundario,
        bodyLarge: AppTexto.cuerpo,
        bodyMedium: AppTexto.cuerpo,
        bodySmall: AppTexto.metadato,
        labelLarge: AppTexto.etiqueta,
        labelMedium: AppTexto.etiqueta,
        labelSmall: AppTexto.minuscula,
      ).apply(bodyColor: texto, displayColor: texto),
    );
  }
}

/// 1.22 Diseño Bloque 1 (T1, corrección de panel): la ruta
/// del sistema. El PageTransitionsBuilder da la FORMA de la
/// transición pero NO su duración (la manda el PageRoute);
/// RutaIron fija el ritmo de la casa en entrada y salida para que la
/// promesa de T1 sea real en las 95 rutas, que la usan
/// todas tras la migración mecánica de MaterialPageRoute.
class RutaIron<T> extends MaterialPageRoute<T> {
  RutaIron({
    required super.builder,
    super.settings,
    // 1.50 A7e-03 (CONSERVAR): maintainState=true global —
    // volver conserva formularios; un false solo sería
    // selectivo en pantallas pesadas de solo lectura y
    // tras medir memoria en campo.
    super.maintainState = true,
    super.fullscreenDialog = false,
    super.allowSnapshotting = true,
  });

  // 1.30 D1 (UI130-32): la duración sale del token de
  // movimiento (AppMovimiento.media = el ritmo de la casa,
  // siempre), no de un literal en la ruta.
  @override
  Duration get transitionDuration => AppMovimiento.media;

  @override
  Duration get reverseTransitionDuration => AppMovimiento.media;
}

/// 1.22 Diseño Bloque 1 (T1): la transición de página del
/// sistema — desvanecido + desplazamiento vertical corto
/// (24 px), con curva easeOutCubic, idéntica en
/// entrada y salida. Sustituye el salto por defecto de
/// Material en todas las rutas.
///
/// 1.45 (F-02 + F-03 + fuga, adjudicación cruzada de
/// diseño y decisión de Jc 2026-12-04): la FORMA se
/// unifica con la de las hermanas (Clientes/GymCuba) —
/// entrada: fundido + subida de 24 dp REALES; salida:
/// la página cubierta RETROCEDE (escala 1 → 0,985) bajo
/// un velo negro sutil (0,06 claro / 0,12 oscuro). La
/// curva se EVALÚA en el builder, sin crear un
/// CurvedAnimation por build (el de antes nunca se
/// liberaba: un oyente permanente sobre la animación de
/// la ruta por navegación); asentada la ruta, el hijo
/// va DESNUDO (sin Opacity permanente). La guarda de
/// «Reducir movimiento» se lee POR ASPECTO
/// (disableAnimationsOf), no el MediaQuery entero.
class TransicionPaginaIron extends PageTransitionsBuilder {
  const TransicionPaginaIron();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 1.36 (136-274): la ruta respeta la guarda del
    // sistema — con «Reducir movimiento» no hay fundido
    // ni desplazamiento, sin tocar cada llamador.
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final entrada = AnimatedBuilder(
      animation: animation,
      builder: (context, hijo) {
        final curva = animation.status == AnimationStatus.reverse
            ? AppMovimiento.curvaReversa
            : AppMovimiento.curva;
        final t = curva.transform(animation.value);
        if (t >= 1.0) return hijo!;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 24 * (1 - t)),
            child: hijo,
          ),
        );
      },
      child: child,
    );
    // El retroceso de la página cubierta: profundidad,
    // no zoom — se percibe como capas y se revierte
    // solo al volver (la secundaria corre en reversa).
    final esClaro = Theme.of(context).brightness == Brightness.light;
    final retroceso =
        Tween<double>(begin: 1, end: 0.985).animate(secondaryAnimation);
    final velo = Tween<double>(begin: 0, end: esClaro ? 0.06 : 0.12)
        .animate(secondaryAnimation);
    return AnimatedBuilder(
      animation: secondaryAnimation,
      child: entrada,
      builder: (context, hijo) => Stack(
        fit: StackFit.passthrough,
        children: [
          Transform.scale(scale: retroceso.value, child: hijo),
          if (velo.value > 0.001)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: velo.value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
