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
/// 1.35 (UX-04) la compuso como CREDENCIAL y 1.38 (G11)
/// la pasó a FILA DE IDENTIDAD sobre la superficie
/// limpia de la tarjeta (avatar circular en miniatura,
/// nombre e insignia al lado, botón de foto junto a la
/// insignia y tira de datos clave debajo).
/// 1.41 (G41-FICHA, adjudicación de la auditoría de la
/// cabecera — ficha_cabecera/ADJUDICACION_FICHA.md): la
/// cabecera pasa a una retícula de DOS RIELES FIJOS
/// (izquierdo x=12, derecho x=ancho−12) y tres pisos:
/// (1) identidad — avatar de 80 (la foto, o las
/// INICIALES del nombre con el respaldo de AvatarCliente:
/// muere el logo rectangular recortado al círculo),
/// nombre, fila de sellos con el BadgeEstado ÚNICO que
/// lleva los días dentro («AL DÍA · N DÍAS», «VENCE EN
/// N DÍA(S)», «VENCE HOY», «VENCIDO N DÍA(S)»,
/// «CONGELADO», «SIN PAGOS», «CUENTA A LA CASA» en
/// dorado real #D9A441) y la micro-etiqueta neutra
/// «MENOR» si aplica; el botón de foto es SOLO ICONO
/// 48×48 arriba a la derecha (muere el botón con texto,
/// su FittedBox y su altura rígida en el Wrap, que
/// partía la fila y disparaba el alto). (2) Operativa —
/// dos anclas con las baselines compartidas: a la
/// izquierda la vigencia («Pagado hasta»/«Venció el» +
/// fecha tabular que nunca envuelve) y a la derecha el
/// teléfono TOCABLE (abre WhatsApp; si el número no es
/// válido para wa.me, la etiqueta dice «Teléfono» y el
/// toque llama — matiz M2: el sello siempre dice la
/// verdad). Sin tercios: lo que falta no nace y lo que
/// queda no se mueve de su riel. (3) La barra del
/// período, ÚNICA y de 4 dp en todos los estados (la
/// segunda barra, la de 8 dp de Información, muere con
/// las filas repetidas de esa tarjeta). El estado de
/// subida de la foto SALE del avatar: vive en el marco,
/// como AvisoFotoFicha bajo la cabecera (la ficha lo
/// monta). Se conserva lo demás que la cabecera hacía:
/// el Hero de la foto, el toque para verla en grande,
/// el botón de foto con sus tres estados (sin permiso
/// con candado, en curso con indicador) y la animación
/// de la barra con su color de estado (gris en pausa).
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
  /// = sin teléfono: el ancla derecha no nace y la
  /// vigencia no se mueve de su riel izquierdo.
  final String? telefonoTexto;

  /// 1.41 (G41-FICHA, matiz M2): el teléfono es válido
  /// para wa.me — el ancla derecha se etiqueta «WhatsApp»
  /// y su toque lo abre. Si no lo es, la etiqueta dice
  /// «Teléfono» y el toque llama: el sello siempre dice
  /// la verdad.
  final bool telefonoEsWa;

  /// 1.41 (G41-FICHA): el toque del ancla del teléfono
  /// (WhatsApp o llamada, según [telefonoEsWa] — lo
  /// resuelve la ficha). Null = el ancla no es tocable.
  final VoidCallback? onTelefonoTap;

  /// 1.41 (G41-FICHA): el cliente es menor de edad (la
  /// ficha lo deriva del carnet con esMenor): la fila de
  /// sellos lleva la micro-etiqueta neutra «MENOR». Sin
  /// cifra de tarifa en cabecera (matiz M3: vive en el
  /// flujo de cobro).
  final bool esMenor;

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
      // 20×20 T3 · S03-96: el sello «WhatsApp» NO nace
      // en true — sin la prueba (el llamador calcula la
      // longitud wa.me), el contacto se presenta como
      // «Teléfono»: afirmar WhatsApp sin constar era el
      // defecto.
      this.telefonoEsWa = false,
      this.onTelefonoTap,
      this.esMenor = false});

  /// 1.41 (G41-FICHA): el dorado real de la Casa,
  /// #D9A441 — el color de identidad del chip (tinte,
  /// borde e icono), distinto del ámbar de «por vencer»
  /// (N1 de la auditoría: dos significados opuestos no
  /// comparten tinte).
  static const Color _doradoCasa = AppColores.casaDorado;

  /// La insignia de estado: el sello ÚNICO de la ficha,
  /// con los días DENTRO y un solo vocabulario (1.41,
  /// G41-FICHA): «AL DÍA · N DÍAS», «VENCE EN N DÍA(S)»,
  /// «VENCE HOY», «VENCIDO N DÍA(S)», «CONGELADO»,
  /// «SIN PAGOS», «CUENTA A LA CASA». Singular/plural
  /// correctos siempre (N3) y sin contradicción en el
  /// día cero (N6: el sello de «vence hoy» es el ámbar
  /// de por vencer, y la fila en llano que decía «Al
  /// día · vence hoy» muere con las repeticiones de
  /// Información). Los textos NO salen de
  /// BadgeEstado.desdeDias: aquel molde sirve a las
  /// filas de lista (con su fecha GC-03) y no lleva los
  /// días en «AL DÍA»; el vocabulario único es el de
  /// ESTA cabecera y su forma plegada.
  /// El sello de estado sin Casa: estado y texto del
  /// vocabulario único. Lo comparten la insignia y la
  /// semántica de la barra del período — una sola fuente
  /// para que la ficha no vuelva a decir el mismo estado
  /// de dos formas (FC-11). Yunque de cambios 1.31 (M1):
  /// `congelado` aquí es la fusión que pasa la ficha
  /// (congelado viejo O pausa nueva en curso).
  ({EstadoMembresia estado, String texto}) get _selloDias {
    if (congelado) {
      return (estado: EstadoMembresia.congelado, texto: 'CONGELADO');
    }
    final d = dias;
    if (d == null) {
      return (estado: EstadoMembresia.sinPagos, texto: 'SIN PAGOS');
    }
    if (d < 0) {
      return (
        estado: EstadoMembresia.vencido,
        texto: 'VENCIDO ${-d} DÍA${-d == 1 ? '' : 'S'}'
      );
    }
    if (d == 0) {
      return (estado: EstadoMembresia.porVencer, texto: 'VENCE HOY');
    }
    if (d <= 7) {
      return (
        estado: EstadoMembresia.porVencer,
        texto: 'VENCE EN $d DÍA${d == 1 ? '' : 'S'}'
      );
    }
    return (estado: EstadoMembresia.alDia, texto: 'AL DÍA · $d DÍAS');
  }

  Widget _insignia(BuildContext context) {
    // Argón Clientes #3: con Casa manda el chip dorado;
    // la insignia de días no se pinta.
    if (!esCasa) {
      final s = _selloDias;
      return BadgeEstado(estado: s.estado, texto: s.texto);
    }
    // Casa en dorado real #D9A441 (1.41, G41-FICHA —
    // N1): el tinte, el borde y el icono llevan el
    // dorado; el TEXTO va en #D9A441 sobre oscuro y en
    // el token de texto de la Casa (casaTexto) sobre
    // claro, porque #D9A441 como texto sobre su propio
    // tinte en Modo Sol da ≈2:1, ilegible (la lección de
    // ARGON-FICHA-COMP se conserva; lo que cambia es el
    // color de identidad, que ya no es el ámbar de
    // «por vencer»).
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final frente = oscuro ? _doradoCasa : AppColores.casaTexto;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: 5),
      decoration: BoxDecoration(
        color: _doradoCasa.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadio.circular),
        border: Border.all(color: _doradoCasa.withValues(alpha: 0.75)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.home_rounded, size: 15, color: frente),
          const SizedBox(width: 8),
          // Con la escala de fuente al máximo la etiqueta
          // se elide antes que desbordar la fila.
          Flexible(
            child: Text('CUENTA A LA CASA',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTexto.etiqueta.copyWith(
                    color: frente, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// 1.41 (G41-FICHA): la micro-etiqueta neutra «MENOR»
  /// junto al sello — la única señal de la condición en
  /// la cabecera (FC-13), sin cifra de tarifa (M3).
  Widget _etiquetaMenor(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: 5),
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        borderRadius: BorderRadius.circular(AppRadio.circular),
        border: Border.all(color: AppColores.borde(context)),
      ),
      child: Text('MENOR',
          style: AppTexto.metadato.copyWith(
              color: AppColores.textoSecundario(context),
              fontWeight: FontWeight.w700)),
    );
  }

  /// Las iniciales del nombre, con la misma regla de
  /// AvatarCliente (primera y última palabra).
  String get _iniciales {
    final partes =
        nombre.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (partes.isEmpty) return '?';
    var ini = partes.first[0].toUpperCase();
    if (partes.length > 1) ini += partes.last[0].toUpperCase();
    return ini;
  }

  /// El avatar de la identidad (1.38, G11): la foto del
  /// cliente como miniatura circular de 80 dp con el
  /// anillo del color de estado. Con foto, el toque la
  /// ve en grande y el Hero vuela desde el avatar de la
  /// lista (mismo proveedor acotado a 720 que el origen:
  /// el vuelo no re-decodifica).
  /// 1.41 (G41-FICHA): sin foto, el respaldo son las
  /// INICIALES sobre naranja suave — el respaldo de
  /// AvatarCliente, el mismo en desplegada, plegada,
  /// lista y protegida; muere el logo rectangular
  /// recortado con cover al círculo, que cortaba el
  /// wordmark (FC-07). AvatarCliente no tiene talla de
  /// 80 dp (s=32, m=44, l=56, xl=160): la cabecera
  /// conserva su marco de 80 con su Hero y adopta el
  /// respaldo visual de AvatarCliente, no el widget.
  /// El estado de subida de la foto ya NO vive aquí:
  /// sale del avatar al marco (AvisoFotoFicha, bajo la
  /// cabecera — la ficha lo monta).
  Widget _avatar(BuildContext context) {
    const double d = 80;
    final Widget imagen = foto != null
        ? Image(
            // 1.49 (A6b-09): el avatar se pinta a 80 dp:
            // decodificar a 240 px (3x) basta y sobra
            // (antes 720, ~9x los píxeles del hueco).
            image: providerFotoAcotada(FileImage(foto!), ancho: 240),
            width: d,
            height: d,
            fit: BoxFit.cover)
        : Container(
            width: d,
            height: d,
            color: AppColores.naranja.withValues(alpha: 0.15),
            alignment: Alignment.center,
            child: Text(_iniciales,
                style: AppTexto.displayPequeno.copyWith(
                    color: AppColores.naranja,
                    fontWeight: FontWeight.bold)),
          );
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
    if (foto == null) return conHero;
    // 1.36 H-C1 (136-505): la foto ampliable se anuncia
    // como botón «Ver foto».
    return Semantics(
      button: true,
      label: 'Ver foto',
      child: GestureDetector(onTap: onFotoTap, child: conHero),
    );
  }

  /// El botón de la foto: SOLO ICONO, 48×48, arriba a
  /// la derecha de la identidad (1.41, G41-FICHA — N2:
  /// mueren el texto, su FittedBox y la altura rígida
  /// que partía la fila del Wrap). Mismos tres estados
  /// de siempre: cámara (o candado sin permiso) y el
  /// indicador en curso; la palabra vive en el tooltip
  /// («Añadir foto» / «Cambiar foto» / el porqué del
  /// candado, 136-504).
  Widget _botonFoto(BuildContext context) {
    // 1.39 (GC-14): en tema oscuro la pastilla de grafito
    // fijo al 62 % se fundía con la tarjeta y el botón
    // perdía su contorno: superficie del tema + borde con
    // el token de borde. En claro se conserva la pastilla
    // grafito pensada para vivir sobre la foto.
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final boton = Material(
      // 1.50 (B2b-09): en oscuro el botón de foto también es
      // grafitoTactico (con su borde): con fondo superficie
      // se leía como hueco de la tarjeta, no como acción.
      color: oscuro
          ? AppColores.grafitoTactico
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
        child: SizedBox(
          // El suelo táctil de la casa: 48×48 exactos.
          width: 48,
          height: 48,
          child: Center(
            child: fotoOcupada
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColores.textoSobreOscuro),
                  )
                : Icon(
                    puedeCambiarFoto
                        ? Icons.photo_camera_rounded
                        : Icons.lock_rounded,
                    size: 20,
                    color: AppColores.textoSobreOscuro),
          ),
        ),
      ),
    );
    return Tooltip(
      message: !puedeCambiarFoto
          ? 'Sin permiso para cambiar la foto'
          : foto == null
              ? 'Añadir foto'
              : 'Cambiar foto',
      child: boton,
    );
  }

  /// Una ancla del piso operativo: etiqueta en metadato
  /// y valor en cuerpo w700 con cifras tabulares (N5),
  /// a UNA línea — el valor nunca envuelve (la fecha de
  /// la adjudicación: «nunca envuelve»; si un día no
  /// cupiera, elide antes que partir la retícula).
  Widget _ancla(BuildContext context,
      {required String etiqueta,
      required String valor,
      bool derecha = false}) {
    return Column(
      crossAxisAlignment:
          derecha ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(etiqueta,
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context))),
        const SizedBox(height: 2),
        Text(valor,
            style: AppTexto.conTabulares(AppTexto.cuerpo
                .copyWith(fontWeight: FontWeight.w700)),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis),
      ],
    );
  }

  /// El ancla derecha: el teléfono TOCABLE (1.41,
  /// G41-FICHA — deja de ser el señuelo muerto de la
  /// tira, FC/A.7). La etiqueta dice la verdad del
  /// destino (M2): «WhatsApp» si el número vale para
  /// wa.me; «Teléfono» (y el toque llama) si no.
  Widget _anclaTelefono(BuildContext context) {
    final ancla = _ancla(context,
        etiqueta: telefonoEsWa ? 'WhatsApp' : 'Teléfono',
        valor: telefonoTexto!,
        derecha: true);
    if (onTelefonoTap == null) return ancla;
    // 1.50 (B2b-09): el ancla tocable se DISTINGUE de la
    // estática con el icono de su acción, salido del mismo
    // telefonoEsWa ya calculado (sin gramática nueva):
    // chat si abre WhatsApp, llamada si marca el número.
    final conIcono = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ancla,
        const SizedBox(width: AppEspacio.xs),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            telefonoEsWa ? Icons.chat_rounded : Icons.call_rounded,
            size: 16,
            color: AppColores.textoSecundario(context),
          ),
        ),
      ],
    );
    return Semantics(
      button: true,
      label: telefonoEsWa ? 'Abrir WhatsApp' : 'Llamar por teléfono',
      child: InkWell(
        onTap: onTelefonoTap,
        borderRadius: BorderRadius.circular(AppRadio.sm),
        child: ConstrainedBox(
          // Suelo táctil de 48 también en el ancla.
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            // N141-02-03: arriba, no centrada — centrada,
            // el ancla (~44 dp) nacía 4 dp bajo la línea
            // de etiqueta compartida del piso; el suelo
            // táctil de 48 se conserva.
            alignment: Alignment.topRight,
            widthFactor: 1,
            child: conIcono,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        borderRadius: BorderRadius.circular(AppRadio.lg),
        border: Border.all(color: AppColores.bordeTarjeta(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Piso 1 · Identidad (1.41, G41-FICHA): avatar
          // en el riel izquierdo; nombre y fila de sellos
          // en la columna; el botón de foto solo-icono
          // arriba a la derecha, en el riel derecho. La
          // fila ya no envuelve: el botón no puede bajar
          // a una segunda línea (FC-03) y el alto queda
          // en dos geometrías (nombre de 1 o 2 líneas).
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.md,
                AppEspacio.md, AppEspacio.md, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                      // La fila de sellos: el BadgeEstado
                      // único y, si aplica, la micro-
                      // etiqueta MENOR. Envuelve solo si
                      // la escala de fuente lo exige.
                      Wrap(
                        spacing: AppEspacio.sm,
                        runSpacing: AppEspacio.xs,
                        crossAxisAlignment:
                            WrapCrossAlignment.center,
                        children: [
                          _insignia(context),
                          if (esMenor) _etiquetaMenor(context),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                _botonFoto(context),
              ],
            ),
          ),
          // Piso 2 · Operativa: dos anclas con las
          // baselines compartidas (ambas columnas nacen
          // en la misma línea de etiqueta). Izquierda, la
          // vigencia en su riel; derecha, el teléfono
          // tocable en el suyo. Sin tercios (FC-01/02):
          // lo que falta no nace y lo que queda no se
          // mueve — sin teléfono, la vigencia sigue en el
          // riel izquierdo con su mismo ancho.
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _ancla(context,
                      // N141-02-01: el congelado no «venció» —
                      // su sello dice CONGELADO y el ancla no
                      // lo contradice (el mismo criterio de
                      // _selloDias: congelado manda sobre los
                      // días, aunque el pagado_hasta crudo ya
                      // haya pasado).
                      etiqueta: (!esCasa &&
                              !congelado &&
                              dias != null &&
                              dias! < 0)
                          ? 'Venció el'
                          : 'Pagado hasta',
                      valor: pagadoHastaTexto ?? '—'),
                ),
                if (telefonoTexto != null) ...[
                  const SizedBox(width: AppEspacio.md),
                  // N141-02-02: el ancla derecha va en
                  // Flexible — como hijo no flex recibía
                  // ancho infinito, su ellipsis nunca
                  // actuaba y con la forma wa de 10
                  // dígitos a escala de accesibilidad la
                  // fecha de vigencia quedaba a ancho 0
                  // (overflow incluido). Acotada, el
                  // ellipsis del valor trabaja y la
                  // vigencia conserva su riel.
                  Flexible(child: _anclaTelefono(context)),
                ],
              ],
            ),
          ),
          // Piso 3 · La barra del período, al pie de la
          // tarjeta: ÚNICA (la de Información muere) y de
          // 4 dp en todos los estados (FC-09: la línea
          // plana sin período también mide 4). Animada
          // hasta su valor, como el anillo al volver de
          // un cobro, con la misma semántica.
          // 1.48 (F2A-08): sin fracción de período la barra
          // pinta solo el CARRIL (vacía), no una barra llena
          // en el color del estado (022-04).
          fraccionPeriodo == null
              ? Container(
                  height: 4,
                  color: AppColores.grafitoTactico
                      .withValues(alpha: 0.35))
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
                      // pantalla — con el texto del sello
                      // único (esCasa: el del chip dorado).
                      semanticsLabel:
                          'Progreso del período: ${esCasa ? 'CUENTA A LA CASA' : _selloDias.texto}',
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

/// 1.41 (G41-FICHA): el estado de subida de la foto de
/// gestión, EN EL MARCO de la ficha — ya no sobre el
/// avatar (donde el chip de error medía ~21 dp, bajo el
/// suelo táctil: N4). La ficha lo monta bajo la cabecera
/// mientras la foto no está confirmada en el servidor
/// (estado proyectado desde fotos_cola + ops_queue:
/// 'en_cola', 'subiendo', 'confirmando', 'error'; null
/// en la ficha = confirmada o sin foto en la cola, y el
/// aviso no nace). En error es un aviso compacto de
/// 48 dp con su reintento; en curso, una línea discreta
/// de una sola fila — la sync se dice una vez y en el
/// marco, nunca una tarjeta sobre el contenido.
class AvisoFotoFicha extends StatelessWidget {
  final String estado;
  final VoidCallback? onReintentar;

  const AvisoFotoFicha({super.key, required this.estado, this.onReintentar});

  @override
  Widget build(BuildContext context) {
    if (estado == 'error') {
      return Material(
        color: AppColores.error.withValues(alpha: 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.md),
          side: BorderSide(
              color: AppColores.error.withValues(alpha: 0.45)),
        ),
        child: InkWell(
          onTap: onReintentar,
          borderRadius: BorderRadius.circular(AppRadio.md),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md),
              child: Row(
                children: [
                  Icon(Icons.cloud_off_rounded,
                      size: 18, color: AppColores.errorTexto(context)),
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(
                    child: Text('La foto no se pudo subir',
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.errorTexto(context),
                            fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  // N141-02-06: la misma separación que la
                  // fila ya usa tras el icono — sin ella, al
                  // elidir, el mensaje quedaba pegado a
                  // «Reintentar» (hueco medido: 0,0).
                  if (onReintentar != null)
                    const SizedBox(width: AppEspacio.sm),
                  if (onReintentar != null)
                    Text('Reintentar',
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.errorTexto(context),
                            fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final texto = estado == 'subiendo'
        ? 'Subiendo la foto…'
        : estado == 'confirmando'
            ? 'Confirmando la foto…'
            : 'Foto en cola de subida';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppEspacio.xs),
      child: Row(
        children: [
          Icon(
              estado == 'subiendo'
                  ? Icons.cloud_upload_rounded
                  : Icons.schedule_rounded,
              size: 16,
              color: AppColores.textoSecundario(context)),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(texto,
                style: AppTexto.metadato.copyWith(
                    color: AppColores.textoSecundario(context)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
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
    // 1.48 (F2A-08): la fila protege sus ceros — un valor
    // vacío o «—» no se pinta: la fila no existe (022-11).
    if (valor.trim().isEmpty || valor.trim() == '—') {
      return const SizedBox.shrink();
    }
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

/// 1.41 (G41-FICHA): BarraMesFicha y Resumen360Ficha
/// MUEREN aquí. La barra del período vive solo en la
/// cabecera (única, de 4 dp) y los agregados de por
/// vida del antiguo Resumen 360 viven como líneas
/// discretas con alcance declarado DENTRO de la tarjeta
/// del Historial (ver lineasHistorico de
/// TarjetaHistorialFicha y _lineasHistoricoFicha en la
/// ficha). El mini-gráfico de regularidad y el «método
/// preferido» salen enteros de la ficha (adjudicación
/// de la cabecera, matices M1 y la banda adoptada).

/// 1.30 (Oleada 10, FICHA-09): normaliza un texto para
/// buscar en el historial: minúsculas y sin tildes (la
/// ñ se pliega a n). Pura.
// 1.49 (A6b-02): los RegExp de la búsqueda se crean UNA
// vez (antes nacían por entrada y por tecla) y la consulta
// normalizada se memoiza: filtrar N entradas repetía la
// misma normalización de la consulta N veces.
final RegExp _reEspaciosBusquedaFicha = RegExp(r'\s+');
final RegExp _reSoloDigitosBusquedaFicha = RegExp(r'^\d+$');
final RegExp _reNoDigitoBusquedaFicha = RegExp(r'\D');
final RegExp _reDigitosBusquedaFicha = RegExp(r'\d+');
String? _memoConsultaBusquedaFicha;
String? _memoConsultaBusquedaFichaNorm;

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
  // 1.49 (A6b-02): la consulta normalizada sale del memo
  // de una entrada cuando la llamada repite la consulta
  // (el filtro la aplica a cada entrada de la lista).
  final String q;
  if (_memoConsultaBusquedaFicha == consulta) {
    q = _memoConsultaBusquedaFichaNorm!;
  } else {
    q = normalizarBusquedaFicha(consulta).trim();
    _memoConsultaBusquedaFicha = consulta;
    _memoConsultaBusquedaFichaNorm = q;
  }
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
  for (final t in q.split(_reEspaciosBusquedaFicha)) {
    if (t.isEmpty) continue;
    // Los términos de solo dígitos los juzga la
    // comparación de montos de abajo.
    if (_reSoloDigitosBusquedaFicha.hasMatch(t)) continue;
    if (!pajar.contains(t)) return false;
  }
  // 20×20 T5 · S03-107: los términos de solo dígitos se
  // juzgan POR TÉRMINO contra los tokens de las fuentes
  // (monto, período y venta) — antes se concatenaban
  // todos («2500 2024» → «25002024») y no coincidían
  // con nada, y el período ni siquiera era fuente.
  final terminosDigitos = q
      .split(_reEspaciosBusquedaFicha)
      .where((t) => t.isNotEmpty && _reSoloDigitosBusquedaFicha.hasMatch(t))
      .toList();
  if (terminosDigitos.isNotEmpty) {
    // 1.36 H-C1 (136-503): el monto se compara por TOKEN
    // completo (cada grupo de dígitos de las fuentes),
    // no por subcadena: «2500» ya no caza «12500».
    final fuentes = <String>[
      '${e['trailing'] ?? ''}',
      if (pago != null) '${pago['monto'] ?? ''}',
      if (pago != null) '${pago['periodo'] ?? ''}',
      if (e['montoVenta'] != null) '${e['montoVenta']}',
    ];
    final tokens = <String>{
      for (final f in fuentes)
        for (final m in _reDigitosBusquedaFicha.allMatches(f)) m.group(0)!,
    };
    for (final t in terminosDigitos) {
      final tNum = int.tryParse(t);
      final coincide = tokens.contains(t) ||
          (tNum != null &&
              tokens.any((tk) => int.tryParse(tk) == tNum));
      if (!coincide) return false;
    }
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

  /// 1.41 (G41-FICHA): las líneas de histórico de por vida
  /// que sobreviven a la muerte de Resumen360Ficha, DENTRO
  /// de esta tarjeta y bajo su título, con el alcance
  /// declarado («Cuotas (histórico): N pagos · X CUP»,
  /// «Compras (histórico): Y CUP (· Z USD)»). Las compone
  /// la ficha (con su regla anti-duplicidad: si el
  /// histórico coincide con el único grupo de mes visible,
  /// la línea no nace). Vacía = no se pinta nada.
  final List<String> lineasHistorico;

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
      this.onVerAnteriores,
      this.lineasHistorico = const []});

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

  // 1.50 (A6b-18): la apertura inicial (mes reciente abierto)
  // se aplica UNA sola vez por cliente/filtro: antes el build
  // reabría el primer mes siempre que el conjunto quedaba
  // vacío, y cerrar el último mes abierto rebotaba en el
  // mismo frame (vacío se confundía con «sin inicializar»).
  bool _mesesInicializados = false;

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

  // 1.49 (A6b-03): el resumen de servicios del «Acumulado»
  // se memoiza por identidad de la lista (antes
  // resumenServiciosDeCliente recorría los servicios en
  // cada build de la tarjeta).
  List<Map<String, dynamic>>? _serviciosMemoFicha;
  ({int dosis, int pomos, double importe})? _resumenServiciosMemoFicha;

  ({int dosis, int pomos, double importe}) _resumenServicios() {
    if (!identical(_serviciosMemoFicha, widget.serviciosHist)) {
      _serviciosMemoFicha = widget.serviciosHist;
      _resumenServiciosMemoFicha =
          servicios_svc.resumenServiciosDeCliente(widget.serviciosHist);
    }
    return _resumenServiciosMemoFicha!;
  }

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
      // 1.50 (A6b-18): otro cliente/filtro = otra inicialización.
      _mesesInicializados = false;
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
    // más del historial. F3B-04 (1.48) la recoloca: cierra
    // la línea de tiempo en su propio subgrupo con subtotal
    // (antes iba FIJADA arriba), sin fecha inventada — su
    // entrada nace sin fecha. OJO: los fiados salen de
    // `entradas`, NO de `todas` — extraerlos tras el filtro
    // los volvía a esconder con «pagos» o «ventas» activos
    // (lo cazó el test de T117); el subgrupo se pinta con
    // cualquier filtro, como mandaba T117.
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
    // 20×20 T5 · S03-108: la búsqueda corre sobre el
    // resto filtrado MÁS los fiados — sin buscar, los
    // fiados salen de `entradas` con cualquier filtro
    // (T117); buscando salían solo de `todas` y
    // desaparecían bajo «Pagos»/«Ventas».
    final baseBusqueda = <Map<String, dynamic>>[
      ...todas.where((e) => e['tipo'] != 'fiado'),
      ...fiados,
    ];
    final coincidencias = buscando
        ? baseBusqueda
            .where((e) =>
                entradaCoincideBusquedaHistorial(e, _busqueda))
            .toList()
        : const <Map<String, dynamic>>[];
    // 1.50 (A6b-18): inicializar una sola vez — tras ella,
    // «todos cerrados» es un estado válido que se respeta.
    if (!_mesesInicializados && grupos.isNotEmpty) {
      _mesesInicializados = true;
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
              // 1.50 (B2b-05): deja de ser un icono sin
              // rótulo: botón con su nombre, «Estado».
              TextButton.icon(
                icon: const Icon(
                    Icons.receipt_long_rounded, size: 20),
                label: const Text('Estado'),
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
          // 1.50 (B2b-03): el héroe grafito «Cobrado en
          // [mes]» de F3B-04 MUERE: repetía la cifra que la
          // cabecera del grupo del mes en curso ya dice con
          // textoResumenMesFicha. La cifra vive UNA sola vez,
          // en la cabecera del mes.
          // 1.41 (G41-FICHA): los agregados de por vida,
          // discretos bajo el título y con el alcance
          // declarado en la propia línea (la antigua
          // banda Resumen360Ficha mezclaba alcances sin
          // decirlos: FC-17/20).
          if (widget.lineasHistorico.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.xs),
            for (final linea in widget.lineasHistorico)
              Text(linea, style: AppTexto.secundario),
          ],
          // 1.50 (B2a-07, fusiona B2b-04): el fiado SALE de
          // la cronología y ABRE el historial como línea de
          // estado: deuda primero, con su total por moneda
          // (el trailing de la entrada agregada que compone
          // la ficha desde _fiadoPendiente), y sus filas
          // debajo. Ya no cierra tras todos los meses, donde
          // se descubría al final del scroll.
          if (!buscando && visibles.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                Icon(Icons.receipt_long_rounded,
                    size: 18, color: AppColores.error),
                const SizedBox(width: AppEspacio.xs),
                const Expanded(
                  child: Text('Fiados por pagar',
                      style: AppTexto.subtitulo),
                ),
                Text(
                  visibles
                      .map((e) => '${e['trailing'] ?? ''}')
                      .where((t) => t.isNotEmpty)
                      .join(' + '),
                  style: AppTexto.cuerpo.copyWith(
                      fontWeight: FontWeight.bold,
                      color: AppColores.error),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: visibles.length,
              itemBuilder: (_, i) => FilaTimelineFicha(
                  e: visibles[i],
                  esUltima: i == visibles.length - 1,
                  esAdmin: widget.esAdmin,
                  esOwner: widget.esOwner,
                  onReenviarRecibo: widget.onReenviarRecibo,
                  onVerComprobante: widget.onVerComprobante,
                  onCorregirPago: widget.onCorregirPago,
                  onConciliar: widget.onConciliar),
            ),
            const SizedBox(height: AppEspacio.xs),
            const Divider(height: 1),
          ],
          // 1.50 (B2b-05): el acumulado de servicios se
          // agrupa JUNTO AL TÍTULO, con las líneas de
          // histórico — antes vivía tras el buscador y la
          // tarjeta contaba las compras dos veces en dos
          // sitios distintos de la misma pantalla.
          if (widget.serviciosHist.isNotEmpty && filtro != 'pagos')
            Builder(builder: (_) {
              final r = _resumenServicios();
              final partes = <String>[
                if (r.dosis > 0) '${r.dosis} dosis',
                if (r.pomos > 0) '${r.pomos} pomos de agua',
                if (r.importe > 0)
                  '${fmtMonto(r.importe)} CUP en compras',
              ];
              if (partes.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                  'Acumulado: ${partes.join(' · ')}',
                  style: AppTexto.secundario,
                ),
              );
            }),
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
          // 1.50 (B2b-05): el buscador solo existe cuando
          // hay algo que buscar: con 6 entradas o menos se
          // ven todas de un vistazo y el campo es ruido
          // permanente. Con búsqueda activa se conserva.
          if (todas.length > 6 || buscando)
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
          // F3B-04 (1.48): los fiados ya NO van fijados
          // aquí arriba — cierran la línea de tiempo en su
          // subgrupo propio, tras el último mes (abajo).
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
              // 1.49 (A6b-01): las coincidencias se construyen
              // con constructor perezoso (antes, Column+for
              // ansioso: todas las filas al montar la tarjeta).
              // Mismo contenido y orden; la tarjeta vive dentro
              // del ListView de la ficha, de ahí shrinkWrap y
              // física inerte.
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: coincidencias.length,
                itemBuilder: (_, i) => FilaTimelineFicha(
                    e: coincidencias[i],
                    esUltima: i == coincidencias.length - 1,
                    esAdmin: widget.esAdmin,
                    esOwner: widget.esOwner,
                    onReenviarRecibo: widget.onReenviarRecibo,
                    onVerComprobante: widget.onVerComprobante,
                    onCorregirPago: widget.onCorregirPago,
                    onConciliar: widget.onConciliar),
              ),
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
                  ? ListView.builder(
                      // 1.49 (A6b-01): el mes abierto se
                      // construye con constructor perezoso
                      // (antes, Column+for ansioso). Mismo
                      // contenido y orden; shrinkWrap y física
                      // inerte porque la tarjeta vive dentro
                      // del ListView de la ficha.
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: grupos[g].entradas.length,
                      itemBuilder: (_, i) => FilaTimelineFicha(
                          e: grupos[g].entradas[i],
                          // 1.50 (B2a-07): los fiados ya van
                          // ARRIBA: la línea de tiempo sí
                          // termina en el último mes.
                          esUltima: g == grupos.length - 1 &&
                              i == grupos[g].entradas.length - 1,
                          esAdmin: widget.esAdmin,
                          esOwner: widget.esOwner,
                          onReenviarRecibo: widget.onReenviarRecibo,
                          onVerComprobante: widget.onVerComprobante,
                          onCorregirPago: widget.onCorregirPago,
                          onConciliar: widget.onConciliar),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
          // 1.50 (B2a-07): el antiguo subgrupo de fiados que
          // cerraba la línea de tiempo tras el último mes
          // murió: la deuda abre la tarjeta (bloque de arriba).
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
              // 20×20 T5 · S03-111: buscando, el pie dice
              // lo que la lista enseña de verdad
              // (coincidencias de la muestra), no la
              // frase de la muestra reciente.
              buscando
                  ? 'Se muestran las coincidencias de la '
                      'muestra cargada.'
                  : filtro == 'pagos'
                      ? 'Se muestran los últimos 10 pagos.'
                      : filtro == 'ventas'
                          ? 'Se muestran las últimas 20 ventas '
                              'de suplementos.'
                          : 'Se muestran los últimos 10 pagos y las '
                              'últimas 20 ventas de suplementos.',
              style: AppTexto.secundario,
            ),
            // 1.50 (B2b-06): el pie es un botón ANCHO de
            // 48 dp y su rótulo dice lo que abre de verdad
            // (la historia completa: pagos Y ventas, no
            // solo «pagos anteriores»).
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('Ver historial completo'),
                onPressed: widget.onVerAnteriores,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 1.50 (B2b-07) PURO: color del importe de una fila del
/// historial según su tipo. Fiado = deuda (error);
/// cortesía o importe en cero = secundario (no es dinero
/// que entró); pago y venta = texto primario. El naranja
/// deja de significar «todo importe».
Color colorImporteTimelineFicha(
    BuildContext context, Map<String, dynamic> e) {
  if (e['tipo'] == 'fiado') return AppColores.error;
  final pago = e['pago'] as Map<String, dynamic>?;
  final esCortesia = pago != null && '${pago['metodo'] ?? ''}' == 'cortesia';
  final monto = (pago?['monto'] as num?)?.toDouble() ??
      (e['montoVenta'] as num?)?.toDouble();
  if (esCortesia || monto == 0) {
    return AppColores.textoSecundario(context);
  }
  return AppColores.texto(context);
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
    // 1.49 (A6b-11): las condiciones del menú «⋮» se
    // calculan UNA vez y mandan tanto en la guarda que lo
    // pinta como en sus ítems (antes escritas dos veces:
    // la raíz de la divergencia de A6b-34). Las expresiones
    // son las de siempre, ítem a ítem.
    final menuComprobante = uuidComprobante.isNotEmpty;
    // 1.50 (A6b-34): «Corregir pago» exige la fila de pago,
    // como «Conciliar» — sin ella el onSelected casteaba
    // e['pago'] a ciegas y una entrada sin mapa tumbaba la
    // ficha al tocar.
    final menuCorregir =
        e['tipo'] == 'pago' && pagoFila != null && esAdmin;
    final menuConciliar = e['tipo'] == 'pago' &&
        pagoFila != null &&
        '${pagoFila['metodo'] ?? ''}' == 'transferencia' &&
        esOwner;
    // 1.49 (A6b-01): sin IntrinsicHeight — cada fila pagaba
    // la pasada intrínseca solo para estirar la línea del
    // timeline; la línea va ahora posicionada bajo el avatar
    // (mismo trazo: 2 dp centrada en el avatar —left 15 con
    // radio 16—, desde la base del avatar al pie de la fila).
    return Stack(
      children: [
        if (!esUltima)
          Positioned(
            left: 15,
            top: 32,
            bottom: 0,
            child: Container(
                width: 2, color: AppColores.borde(context)),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: color.withValues(alpha: 0.15),
              child: Icon(e['icono'] as IconData,
                  size: 18, color: color),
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
                        // 1.48 (F2A-08): título/subtítulo
                        // jamás pintan el literal «null»
                        // (022-25).
                        child: Text('${e['titulo'] ?? ''}',
                            style: AppTexto.cuerpo),
                      ),
                      // 1.36 H-C1 (136-511): el trailing va
                      // acotado (Flexible + FittedBox): con
                      // fuente grande ya no aprieta el título.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          // 1.50 (B2b-07): el importe se tiñe
                          // por TIPO, no todo naranja: fiado a
                          // error, cortesía/cero a secundario,
                          // pago y venta a texto primario.
                          child: Text('${e['trailing'] ?? ''}',
                              style: AppTexto.cuerpo.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: colorImporteTimelineFicha(
                                      context, e))),
                        ),
                      ),
                      // 20×20 T2 · S03-109: «Reenviar
                      // recibo» ya no vive como botón
                      // permanente de 48 dp en cada fila:
                      // va en el menú «⋮» de aquí abajo (es
                      // un envío al cliente: su sitio es la
                      // acción deliberada del menú, no un
                      // botón siempre a un toque).
                      // 1.25 T16: las acciones SECUNDARIAS de
                      // la fila viven en un menú «⋮» (antes
                      // hasta 4 botones en la misma línea
                      // aplastaban el título con letra grande).
                      if (menuComprobante ||
                          menuCorregir ||
                          menuConciliar ||
                          puedeRecibo)
                        PopupMenuButton<String>(
                          popUpAnimationStyle: estiloAparicionMenuDe(context),
                          tooltip: 'Más acciones',
                          icon: const Icon(
                              Icons.more_vert_rounded, size: 20),
                          onSelected: (accion) {
                            switch (accion) {
                              case 'recibo':
                                // S03-109: la misma vía que
                                // tenía el botón permanente.
                                // (El «!» es seguro: el ítem
                                // solo existe con puedeRecibo,
                                // que exige pagoFila != null —
                                // la promoción no cruza al
                                // onSelected del menú.)
                                onReenviarRecibo(pagoFila!);
                              case 'comprobante':
                                onVerComprobante(uuidComprobante);
                              case 'corregir':
                                // 1.50 (A6b-34): la fila ya
                                // validada, sin cast en vivo.
                                onCorregirPago(pagoFila!);
                              case 'conciliar':
                                onConciliar(pagoFila!);
                            }
                          },
                          itemBuilder: (ctx) => [
                            if (puedeRecibo)
                              const PopupMenuItem(
                                value: 'recibo',
                                child: Text('Reenviar recibo'),
                              ),
                            if (menuComprobante)
                              const PopupMenuItem(
                                value: 'comprobante',
                                child: Text('Ver comprobante'),
                              ),
                            if (menuCorregir)
                              const PopupMenuItem(
                                value: 'corregir',
                                child: Text('Corregir pago'),
                              ),
                            // T4 (1.20): conciliar (solo el
                            // dueño; el servidor lo exige).
                            if (menuConciliar)
                              const PopupMenuItem(
                                value: 'conciliar',
                                child:
                                    Text('Conciliar transferencia'),
                              ),
                          ],
                        ),
                    ],
                  ),
                  Text('${e['subtitulo'] ?? ''}',
                      style: AppTexto.secundario),
                  // T4 (1.20): chip de conciliación en pagos
                  // por transferencia (el histórico también se
                  // muestra: señala que nunca se comprobó; la
                  // bandeja del dueño lo excluye).
                  if (e['tipo'] == 'pago' &&
                      pagoFila != null &&
                      '${pagoFila['metodo'] ?? ''}' ==
                          'transferencia') ...[
                    // 20×20 T2 · S03-114: el estado
                    // RUTINARIO «Comprobada» no ocupa su
                    // línea permanente en cada
                    // transferencia: el chip solo nace con
                    // algo que mirar (por comprobar, con
                    // problema, rechazada, histórico o
                    // desconocido). La nota de problema/
                    // rechazada va por su propia guarda.
                    if (estadoConciliacionNormalizado(
                            estadoConcil) !=
                        'comprobada') ...[
                      const SizedBox(height: AppEspacio.xs),
                      ChipEstado.semantico(
                        texto: etiquetaConciliacion(estadoConcil),
                        significado:
                            significadoConciliacion(estadoConcil),
                      ),
                    ],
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
      ],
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
  // 20×20 T2 · S03-116: diasRest lleva la misma cota
  // superior que usado — con hoy ANTERIOR al inicio (un
  // período que aún no empieza) superaba totalDias y la
  // línea decía «Quedan más días que el período».
  final rest = fin.difference(hoyDia).inDays;
  return (
    frac: total == 0 ? 1.0 : usado / total,
    diasRest: rest > total ? total : rest,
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
                    // 1.48 (F2A-08): gramática del singular —
                    // «Queda 1 día», no «Quedan 1 días»
                    // (022-23).
                    : diasRest == 1
                        ? 'Queda 1 día '
                            '${total <= 7 ? 'de la semana pagada' : total <= 15 ? 'de la quincena pagada' : total <= 31 ? 'del mes pagado' : 'del período pagado'}'
                        : 'Quedan $diasRest días '
                            '${total <= 7 ? 'de la semana pagada' : total <= 15 ? 'de la quincena pagada' : total <= 31 ? 'del mes pagado' : 'del período pagado'}',
        style: AppTexto.secundario,
      ),
    );
  }
}


/// 1.49 (A6b-15): los nombres de mes en español, UNA sola
/// definición compartida (antes idéntica y duplicada en
/// fotos_progreso_nube_ficha.dart). Índice 0 = cadena
/// vacía para que el mes 1..12 indexe directo.
const List<String> mesesEsFicha = [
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
  const meses = mesesEsFicha;
  final orden = <String>[];
  final porClave = <String, List<Map<String, dynamic>>>{};
  // 1.49 (A6b-03): acumuladores por grupo en la MISMA
  // pasada que agrupa (antes cada grupo se recorría 5
  // veces más: where/fold por conteo y por suma).
  final nPagosPor = <String, int>{};
  final sumaPagosPor = <String, double>{};
  final nVentasPor = <String, int>{};
  final sumaCupPor = <String, double>{};
  final sumaUsdPor = <String, double>{};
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
    if (e['tipo'] == 'pago') {
      nPagosPor[clave] = (nPagosPor[clave] ?? 0) + 1;
      sumaPagosPor[clave] = (sumaPagosPor[clave] ?? 0) +
          (((e['pago'] as Map<String, dynamic>?)?['monto'] as num?)
                  ?.toDouble() ??
              0);
    } else if (e['tipo'] == 'venta' && e['montoVenta'] != null) {
      nVentasPor[clave] = (nVentasPor[clave] ?? 0) + 1;
      final monto = (e['montoVenta'] as num?)?.toDouble() ?? 0;
      if ('${e['monedaVenta'] ?? 'CUP'}' == 'USD') {
        sumaUsdPor[clave] = (sumaUsdPor[clave] ?? 0) + monto;
      } else {
        sumaCupPor[clave] = (sumaCupPor[clave] ?? 0) + monto;
      }
    }
  }
  return [
    for (final clave in orden)
      (
        clave: clave,
        titulo: clave.isEmpty
            ? 'Sin fecha'
            : '${meses[int.tryParse(clave.substring(5, 7)) ?? 0]} '
                '${clave.substring(0, 4)}',
        nPagos: nPagosPor[clave] ?? 0,
        sumaPagos: sumaPagosPor[clave] ?? 0,
        nVentas: nVentasPor[clave] ?? 0,
        sumaVentasCup: sumaCupPor[clave] ?? 0,
        sumaVentasUsd: sumaUsdPor[clave] ?? 0,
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

/// F3B-04 (1.48, PURO): el grupo del mes EN CURSO dentro
/// de los grupos del historial (null si ese mes no tiene
/// movimientos): es el que manda como héroe «Cobrado en
/// [mes]» al abrir «Movimientos». La clave se deriva de
/// [ahora] (hora de La Habana en el llamador), nunca de un
/// DateTime.now() crudo.
({
  String clave,
  String titulo,
  List<Map<String, dynamic>> entradas,
  int nPagos,
  double sumaPagos,
  int nVentas,
  double sumaVentasCup,
  double sumaVentasUsd
})? grupoMesEnCursoFicha(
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
            })>
        grupos,
    DateTime ahora) {
  final clave =
      '${ahora.year.toString().padLeft(4, '0')}-${ahora.month.toString().padLeft(2, '0')}';
  for (final g in grupos) {
    if (g.clave == clave) return g;
  }
  return null;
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
    // 1.48 (F2A-08): un mes de solo cortesías no pinta
    // «0 CUP» — el importe solo va si suma (022-17).
    if (nPagos > 0)
      sumaPagos > 0
          ? '$nPagos pago${nPagos == 1 ? '' : 's'} · ${fmtMonto(sumaPagos)} CUP'
          : '$nPagos pago${nPagos == 1 ? '' : 's'}',
    if (nVentas > 0)
      // N141-02-05 (pieza hermana): solo las monedas con
      // importe — un mes de ventas solo en USD se leía
      // «5 ventas · 0 CUP · 25 USD», contra la regla de
      // la casa de no pintar importes en cero.
      <String>[
        '$nVentas venta${nVentas == 1 ? '' : 's'}',
        if (sumaVentasCup > 0) '${fmtMonto(sumaVentasCup)} CUP',
        if (sumaVentasUsd > 0) '${fmtMonto(sumaVentasUsd)} USD',
      ].join(' · '),
  ];
  if (partes.isEmpty) {
    return '$nMovimientos movimiento${nMovimientos == 1 ? '' : 's'}';
  }
  return partes.join(' — ');
}

/// N141-02-05: la línea «Compras (histórico)» de la
/// ficha, solo con las monedas con importe: un cliente
/// que solo compra en USD leía «0 CUP · 25 USD» — un
/// importe en cero pintado, contra la regla de la casa.
/// Sin importe en ninguna moneda devuelve '' (la línea
/// no nace; la guarda del llamador ya lo exige, esto es
/// la red de seguridad de la composición).
String textoComprasHistoricoFicha({
  required double cup,
  required double usd,
}) {
  final partes = <String>[
    if (cup > 0) '${fmtMonto(cup)} CUP',
    if (usd > 0) '${fmtMonto(usd)} USD',
  ];
  if (partes.isEmpty) return '';
  return 'Compras (histórico): ${partes.join(' · ')}';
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
