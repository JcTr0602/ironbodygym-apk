/// Componentes reutilizables v1.1 — Iron Body Gym.
///
/// Construidos sobre los tokens de [diseno.dart]. Toda pantalla nueva
/// o rediseñada debe usar estos componentes en vez de armar
/// sus propios botones/tarjetas/diálogos.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_log.dart';
import '../cliente_protegido.dart';
import '../fotos.dart';
import '../sync.dart';
import '../tiempo.dart';

import 'diseno.dart';
import 'hoja_accion.dart';
import 'primitivas.dart';

// ---------------------------------------------------------------------------
// Scroll global (1.23 T8 — física de gama alta)
// ---------------------------------------------------------------------------

/// Comportamiento de scroll de TODA la app (lo aplica el
/// MaterialApp de main.dart): inercia natural con rebote suave
/// en los bordes — [BouncingScrollPhysics] con
/// [AlwaysScrollableScrollPhysics] de padre, para que las
/// listas cortas también puedan tirar y el gesto se sienta
/// igual en todas las pantallas.
///
/// Pull-to-refresh: los RefreshIndicator de la app escuchan el
/// overscroll del borde superior; con la física de rebote el
/// contenido se desplaza en el borde en vez de encenderse el
/// «glow» de ClampingScrollPhysics, pero la notificación de
/// overscroll sigue llegando y el refresco dispara igual.
///
/// 90/120 Hz: la app VOTA una vez al arranque por la tasa
/// más alta del panel (`pedirAltaTasaDeRefresco` en
/// lib/refresco.dart, llamada única en main); la plataforma
/// decide si la concede, y en paneles LTPO manda el sistema.
/// Nada limita la tasa por pantalla ni por ruta.
class ComportamientoScrollSuave extends MaterialScrollBehavior {
  const ComportamientoScrollSuave();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }

  /// Panel Bloque 5 (ajuste 2): la física sola NO decide el
  /// indicador visual de overscroll — lo decide este método, y
  /// MaterialScrollBehavior aplicaría el «glow» (o el stretch)
  /// de Android pese al rebote. Se devuelve el hijo sin
  /// envolver: en los bordes se ve el rebote del contenido y
  /// nada más, que es el acabado T8 buscado. La notificación
  /// de overscroll no pasa por aquí: RefreshIndicator sigue
  /// recibiéndola y disparando igual.
  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

// ---------------------------------------------------------------------------
// Botones
// ---------------------------------------------------------------------------

/// Botón primario: gradiente naranja con sombra sutil; gris y sin
/// gradiente cuando está deshabilitado. Con [cargando] muestra un
/// indicador y bloquea pulsaciones repetidas.
class BotonPrimario extends StatefulWidget {
  final String texto;
  final VoidCallback? onPressed;
  final IconData? icono;
  final bool expandido;

  /// v1.2.4: muestra un indicador y bloquea pulsaciones repetidas
  /// mientras la operación está en curso.
  final bool cargando;

  /// 1.44 (R-1, auditoría de toques): acción ASÍNCRONA dueña
  /// de su vuelo — si se pasa [accion], el botón se pone en
  /// `cargando` él solo mientras corre y ningún segundo
  /// toque entra; el llamador ya no necesita su bandera.
  /// Tiene prioridad sobre [onPressed].
  final Future<void> Function()? accion;

  /// 1.48 (F2S-09): rótulo durante la carga; sin él, la
  /// carga conserva el verbo del botón.
  final String? textoCargando;

  const BotonPrimario({
    super.key,
    required this.texto,
    this.onPressed,
    this.icono,
    this.expandido = true,
    this.cargando = false,
    this.accion,
    this.textoCargando,
  });

  @override
  State<BotonPrimario> createState() => _BotonPrimarioState();
}

/// 1.49 (A7d-08): la lógica anti-doble-toque de los
/// botones con acción asíncrona (enCurso + lanzar con
/// try/finally) vive UNA vez en este mixin — los tres
/// botones (Primario/Secundario/Peligro) la copiaban
/// literalmente, y es la guarda de las acciones de
/// dinero: un solo sitio la mantiene.
mixin _LanzadorBotonState<T extends StatefulWidget> on State<T> {
  bool _enCurso = false;

  /// La acción asíncrona del botón concreto.
  Future<void> Function() get _accionDelBoton;

  Future<void> _lanzar() async {
    if (_enCurso) return;
    setState(() => _enCurso = true);
    try {
      await _accionDelBoton();
    } catch (e) {
      // 1.50 (A7d-21): la acción que lanza ya no escapa
      // como error asíncrono NO controlado (nadie lo veía:
      // ni el usuario ni la bitácora). Se registra aquí,
      // en la guarda común de los botones — sin snack
      // genérico: cada acción que sabe decir su fallo ya
      // lo dice ella, y un aviso duplicado taparía el suyo.
      AppLog.error('ui', 'boton_accion_fallo', d: '$T: $e');
    } finally {
      if (mounted) setState(() => _enCurso = false);
    }
  }
}

class _BotonPrimarioState extends State<BotonPrimario>
    with _LanzadorBotonState<BotonPrimario> {
  @override
  Future<void> Function() get _accionDelBoton => widget.accion!;


  @override
  Widget build(BuildContext context) {
    final texto = widget.texto;
    final icono = widget.icono;
    final expandido = widget.expandido;
    final cargando = widget.cargando || _enCurso;
    final onPressed = widget.accion != null
        ? (cargando ? null : _lanzar)
        : widget.onPressed;
    // 1.50 (B5b-04): CARGANDO no es deshabilitado — el
    // botón con acción conserva el degradado y la sombra
    // mientras carga (el gris del tema es solo para el
    // botón SIN acción). Antes cargando caía al gris y el
    // botón «se apagaba» a mitad de su propia acción.
    final conMarca = widget.accion != null || widget.onPressed != null;
    final radio = BorderRadius.circular(AppRadio.md);
    // Gradiente naranja + sombra cuando está activo; gris del tema
    // (sin gradiente) cuando está deshabilitado o cargando.
    // 1.29 D-18: la sombra conserva EXACTO el valor que daba la
    // clase deprecada de sombras (naranja 35 %, desenfoque 12,
    // desplazamiento 0/4), ahora escrito en el propio componente.
    final boton = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radio,
        gradient: conMarca ? AppColores.gradienteNaranja : null,
        boxShadow: conMarca
            ? [
                BoxShadow(
                  color: AppColores.naranja.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: ElevatedButton(
        onPressed: cargando ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: conMarca ? Colors.transparent : null,
          // 1.48 (F2S-09): el frente sobre la marca se
          // fija en la primitiva (sobreMarca, D-01) — no
          // se hereda del tema.
          foregroundColor: AppColores.sobreMarca,
          shadowColor: Colors.transparent,
          elevation: 0,
          padding: const EdgeInsets.symmetric(
              vertical: AppEspacio.md, horizontal: AppEspacio.xl),
          minimumSize: const Size(64, 48), // 1.36 (136-266): la geometría del tema, no otra (era 52)
          shape: RoundedRectangleBorder(borderRadius: radio),
        ),
        child: _ContenidoBoton(
            texto: texto,
            icono: icono,
            cargando: cargando,
            textoCargando: widget.textoCargando,
            // 1.50 (B5b-04): sobre el degradado, el spinner
            // va en el frente de la marca.
            colorCarga: AppColores.sobreMarca),
      ),
    );
    if (!expandido) return boton;
    return SizedBox(width: double.infinity, child: boton);
  }
}

class _ContenidoBoton extends StatelessWidget {
  final String texto;
  final IconData? icono;
  final bool cargando;

  /// 1.50 (B5b-04): el color del spinner de carga — el
  /// del FRENTE de su botón (sobreMarca en el primario,
  /// texto en el secundario, error en el de peligro);
  /// antes era siempre el naranja gráfico, también
  /// dentro de botones que no son naranjas.
  final Color? colorCarga;

  /// 1.48 (F2S-09): el rótulo DURANTE la carga. Si el
  /// llamador no lo da, la carga CONSERVA el verbo del
  /// botón — antes todo botón cargando decía
  /// «Procesando…» y el usuario perdía qué estaba
  /// pasando.
  final String? textoCargando;
  const _ContenidoBoton(
      {required this.texto,
      this.icono,
      this.cargando = false,
      this.textoCargando,
      this.colorCarga});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (cargando) ...[
          SizedBox(
              width: 18,
              height: 18,
              // 1.50 (B5b-04): el spinner va en el color
              // del frente de SU botón (colorCarga); sin
              // él, el naranja de marca de la casa.
              child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: colorCarga ?? AppColores.naranja)),
          const SizedBox(width: AppEspacio.sm),
        ] else if (icono != null) ...[
          Icon(icono, size: 20),
          const SizedBox(width: AppEspacio.sm),
        ],
        Flexible(
          child: Text(cargando ? (textoCargando ?? texto) : texto,
              // 1.50 (B6b-08): el rótulo del botón lleva
              // su rol PROPIO (subtitulo, el de la familia
              // de botones de F2S-04), no solo el heredado
              // del tema de cada variante.
              style: AppTexto.subtitulo,
              overflow: TextOverflow.ellipsis, maxLines: 1),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tarjeta de acciones de la ficha del cliente (etapa 4 · F3)
// ---------------------------------------------------------------------------

/// Tarjeta «Acciones» de la ficha: agrupa como filas lo que
/// antes eran botones sueltos al final (Congelar/Descongelar
/// y A papelera en rojo). Widget presentacional sin
/// dependencias (flags + callbacks): la ficha conserva las
/// condiciones y los destinos; aquí solo se pinta y se hacen
/// widget tests.
/// 1.30 (Oleada 10, FICHA-12): la tarjeta ya NO trae
/// «Progreso y Nutrición» ni «Renovación rápida». Progreso
/// queda con UNA sola puerta en la ficha (la tarjeta de la
/// última medida) y Renovar vive junto a la Membresía,
/// donde se mira el estado que lo justifica.
class TarjetaAccionesCliente extends StatelessWidget {
  final bool congelado;

  /// Yunque 1.34 (C5-4): nullable — sin callback NO hay fila
  /// de congelar. La congelación LEGADA de esta tarjeta
  /// (op cambiar_estado, sin aprobación ni devolución de
  /// días) es solo del dueño; el entrenador congela por el
  /// sistema nuevo de solicitud/aprobación. La ficha pasa
  /// null cuando la sesión no es del dueño.
  final VoidCallback? onCongelar;

  /// Yunque 2.34 (D-1): nullable con la misma regla que
  /// onCongelar. La op `cambiar_estado` es SOLO del dueño en
  /// el servidor (modo estricto): ofrecer «A papelera» al
  /// entrenador encolaba una op que el servidor rechazaba en
  /// silencio y el cliente volvía a las listas al bajar.
  final VoidCallback? onPapelera;

  const TarjetaAccionesCliente({
    super.key,
    required this.congelado,
    required this.onCongelar,
    required this.onPapelera,
  });

  Widget _fila({
    required BuildContext context,
    required IconData icono,
    required Color color,
    required String texto,
    required VoidCallback onTap,
    bool chevron = false,
    bool peligro = false,
  }) {
    // Material transparente propio: dentro de Tarjeta (fondo con
    // DecoratedBox), el ListTile pintaria su efecto de toque en el
    // Material del Scaffold, debajo de la tarjeta (invisible).
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          // 1.50 (B5b-09): radio y tinte de la receta
          // única de pastilla (antes sm y tinteSuave).
          color: color.withValues(alpha: AppOpacidad.tinte),
          borderRadius: BorderRadius.circular(AppRadio.md),
        ),
        child: Icon(icono, size: 20, color: color),
      ),
      title: Text(
        texto,
        // 1.50 (B6b-04): el título lleva su ROL
        // (subtitulo) — antes heredaba el tema sin decirlo.
        // 1.50 (B5b-06): el título de peligro es TEXTO —
        // rol errorTexto por brillo, no el rojo crudo
        // (que queda para el icono y su tinte).
        style: peligro
            ? AppTexto.subtitulo
                .copyWith(color: AppColores.errorTexto(context))
            : AppTexto.subtitulo,
      ),
      trailing: chevron
          ? const Icon(Icons.chevron_right_rounded, size: 20)
          : null,
      onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.38 (G13): sin ninguna acción disponible (al
    // entrenador le llegan ambos callbacks nulos: la
    // congelación legada y la papelera son solo del
    // dueño) la tarjeta NO se pinta — hasta la 1.37.1
    // quedaba su cáscara con el título «Acciones» y cero
    // filas, ocupando alto en la ficha sin ofrecer nada
    // (regla de la casa: filas en cero fuera).
    if (onCongelar == null && onPapelera == null) {
      return const SizedBox.shrink();
    }
    return Tarjeta(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                // 1.50 (B5b-09): la pastilla de la cabecera
                // es la receta única (38, radio md, tinte).
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color:
                      AppColores.naranja.withValues(alpha: AppOpacidad.tinte),
                  borderRadius:
                      BorderRadius.circular(AppRadio.md),
                ),
                child: Icon(Icons.bolt_rounded,
                    // 1.50 (B5b-05): el rayo va en el rol
                    // de texto naranja por brillo, como las
                    // filas (era naranja crudo).
                    size: 20,
                    color: AppColores.textoNaranja(context)),
              ),
              const SizedBox(width: AppEspacio.sm),
              const Text('Acciones', style: AppTexto.titulo),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          if (onCongelar != null)
            _fila(
              context: context,
              icono: congelado ? Icons.wb_sunny_rounded : Icons.ac_unit_rounded,
              color: AppColores.naranja,
              texto: congelado ? 'Descongelar' : 'Congelar',
              onTap: onCongelar!,
            ),
          if (onCongelar != null && onPapelera != null)
            // 1.50 (B5b-19): el divisor lleva el color de
            // borde sutil de la casa (antes el gris por
            // defecto del tema, ajeno a la paleta).
            Divider(height: 1, color: AppColores.bordeSutil(context)),
          // F3B-08 (1.48): «A papelera» baja a su zona
          // propia, SEPARADA y ROTULADA al final de la
          // tarjeta, con su explicación — nunca compacta
          // junto a los botones seguros.
          if (onPapelera != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Zona de peligro',
              style: AppTexto.metadato.copyWith(
                  // 1.50 (B5b-06): rótulo en el rol de
                  // texto de error, no en el crudo.
                  color: AppColores.errorTexto(context),
                  fontWeight: FontWeight.w700),
            ),
            _fila(
              context: context,
              icono: Icons.delete_outline_rounded,
              color: AppColores.error,
              texto: 'A papelera',
              onTap: onPapelera!,
              peligro: true,
            ),
            const Padding(
              // 1.50 (B5b-19): la explicación se alinea con
              // el TÍTULO de las filas (pastilla 38 + hueco
              // 16 del ListTile = 54), no a 46 en el vacío.
              padding: EdgeInsets.only(left: 54),
              child: Text(
                'El cliente sale de las listas; se puede '
                'recuperar desde la Papelera del Panel.',
                style: AppTexto.metadato,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Yunque 2.34 (F-7): gramática corta de los resúmenes de
/// filtros plegados — la primera palabra de un nombre
/// («Gabriel Pérez» → «Gabriel») para que el resumen quepa
/// en las 2 líneas de C2-5 sin elidir la cola.
String primeraPalabraResumen(String nombre) {
  final t = nombre.trim();
  if (t.isEmpty) return t;
  return t.split(RegExp(r'\s+')).first;
}

/// Yunque 2.34 (F-7): truncado con elipsis para los
/// resúmenes plegados (un producto de 30 caracteres no puede
/// comerse el rango de fechas del mismo botón).
String truncarResumen(String texto, int max) {
  // 1.50 (A7d-26): guarda defensiva de la API — con
  // max <= 0 el substring(0, max-1) lanzaba RangeError; y
  // el corte va por CARACTERES (grafemas), no por unidades
  // UTF-16: un emoji en un nombre de producto ya no se
  // parte en un surrogate huérfano.
  if (max <= 0) return '';
  final caracteres = texto.characters;
  if (caracteres.length <= max) return texto;
  return '${caracteres.take(max - 1).toString().trimRight()}…';
}

/// Yunque 2.34 (F-2): RefreshIndicator en la marca.
/// RefreshIndicator NO es temable en este SDK (lee
/// `colorScheme.primary` directo, sin pasar por ningún tema
/// de componente) y el primary de producción es cobalto:
/// los 57 «tirar para refrescar» de la app salían azules,
/// fuera del alcance de DIS-04. Este envoltorio es el
/// RefreshIndicator de siempre con el color fijado a la
/// marca; el resto de parámetros se pasan tal cual (null =
/// el defecto del SDK, sin cambiar ningún comportamiento).
class RefrescoIron extends StatelessWidget {
  final Future<void> Function() onRefresh;
  final Widget child;
  final double? displacement;
  final double? edgeOffset;
  final Color? backgroundColor;
  final double? strokeWidth;
  final String? semanticsLabel;
  final String? semanticsValue;
  final ScrollNotificationPredicate? notificationPredicate;
  final RefreshIndicatorTriggerMode? triggerMode;

  const RefrescoIron({
    super.key,
    required this.onRefresh,
    required this.child,
    this.displacement,
    this.edgeOffset,
    this.backgroundColor,
    this.strokeWidth,
    this.semanticsLabel,
    this.semanticsValue,
    this.notificationPredicate,
    this.triggerMode,
  });

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      // 1.48 (F2S-02, medición de DIS-05-12): el indicador
      // es señal sobre la superficie real — manda el rol
      // de texto naranja por brillo (5,27:1 en claro,
      // 8,28:1 en oscuro), no el naranja crudo.
      color: AppColores.textoNaranja(context),
      backgroundColor: backgroundColor,
      displacement: displacement ?? 40.0,
      edgeOffset: edgeOffset ?? 0.0,
      strokeWidth: strokeWidth ?? RefreshProgressIndicator.defaultStrokeWidth,
      semanticsLabel: semanticsLabel,
      semanticsValue: semanticsValue,
      notificationPredicate:
          notificationPredicate ?? defaultScrollNotificationPredicate,
      triggerMode: triggerMode ?? RefreshIndicatorTriggerMode.onEdge,
      onRefresh: onRefresh,
      child: child,
    );
  }
}

/// 1.34 Campo 2 (P-7): el gesto de bajar-para-actualizar
/// de una pantalla de ALCANCE, con la regla de Jc
/// (2026-11-14): «que sincronice en muchos casos con los
/// datos reales que ya están descargados; pero si llevan
/// mucho tiempo sin actualizar, que aparte de verificar
/// en local actualice la BD en tiempo real».
/// Operativización: última bajada buena ≤10 min → NO se
/// toca la red y se devuelve null (la pantalla solo
/// relee lo local); más vieja (o nunca) → se baja el
/// alcance primero y se devuelve su resultado detallado
/// para que la pantalla anuncie el desenlace veraz.
/// 1.50 A9e-13: plazo holgado del refresco de alcance y
/// vuelos en curso por alcance — la capa común, no solo
/// Nómina: dos gestos simultáneos sobre el mismo alcance
/// comparten UN vuelo y ninguno espera para siempre.
const kPlazoRefrescoScopeIron = Duration(seconds: 90);
final _refrescosScopeEnVuelo =
    <String, Future<ResultadoScopeDetallado?>>{};

Future<ResultadoScopeDetallado?> refrescoScopeIron(String scope) {
  // Vuelo único por alcance: el segundo llamador espera
  // el MISMO futuro en vez de lanzar otra bajada.
  final enVuelo = _refrescosScopeEnVuelo[scope];
  if (enVuelo != null) return enVuelo;
  final f = _refrescoScopeIronInterno(scope);
  _refrescosScopeEnVuelo[scope] = f;
  f.whenComplete(() => _refrescosScopeEnVuelo.remove(scope));
  return f;
}

Future<ResultadoScopeDetallado?> _refrescoScopeIronInterno(
    String scope) async {
  if (await SyncEngine.instance.datosFrescos()) return null;
  try {
    return await SyncEngine.instance
        .sincronizarScopeDetallado(scope)
        .timeout(kPlazoRefrescoScopeIron);
  } on TimeoutException {
    // 1.50 A9e-13: al vencer el plazo NO se finge bajada:
    // se devuelve null (sin bajada en esta pasada) y cada
    // pantalla relee lo local y avisa con su desenlace
    // «local»; la bajada puede seguir en el motor.
    AppLog.error('sync', 'refresco_scope_timeout', d: scope);
    return null;
  }
}

/// 1.34 Campo 2 (P-7): el gesto de una pantalla SIN
/// alcance propio (su dato cruza varias tablas), con la
/// misma regla de Jc: fresco → solo [releer]; viejo → un
/// ciclo completo del motor y después [releer]. Sin
/// avisos: estas pantallas nunca los han dado al tirar
/// (Listas, Home, Papelera, Cola, secciones de Admin).
Future<void> refrescoGeneralIron(
    {required Future<void> Function() releer}) async {
  if (!await SyncEngine.instance.datosFrescos()) {
    try {
      await SyncEngine.instance.run();
    } catch (_) {
      // Sin conexión o ciclo en curso: se relee lo local
      // igualmente (offline-first); el banner de sync de
      // la cáscara cuenta el estado real del motor.
    }
  }
  await releer();
}

/// Botón secundario: contorno neutro, fondo transparente
/// (cancelar, volver, acciones complementarias).
class BotonSecundario extends StatefulWidget {
  final String texto;
  final VoidCallback? onPressed;
  final IconData? icono;

  /// 1.36 (136-266): el mismo contrato de estados que sus
  /// hermanos (normal/deshabilitado/cargando); antes el
  /// secundario no podía pintar carga.
  final bool cargando;

  /// 1.44 (R-1): como en [BotonPrimario.accion] — el botón
  /// es dueño de su vuelo mientras la acción corre.
  final Future<void> Function()? accion;

  /// 1.48 (F2S-09): el secundario gana el mismo
  /// [expandido] de sus hermanos (defecto true: a lo
  /// ancho, como siempre).
  final bool expandido;

  /// 1.48 (F2S-09): rótulo durante la carga; sin él, la
  /// carga conserva el verbo del botón.
  final String? textoCargando;

  const BotonSecundario({
    super.key,
    required this.texto,
    this.onPressed,
    this.icono,
    this.cargando = false,
    this.accion,
    this.expandido = true,
    this.textoCargando,
  });

  @override
  State<BotonSecundario> createState() => _BotonSecundarioState();
}

class _BotonSecundarioState extends State<BotonSecundario>
    with _LanzadorBotonState<BotonSecundario> {
  @override
  Future<void> Function() get _accionDelBoton => widget.accion!;


  @override
  Widget build(BuildContext context) {
    final cargando = widget.cargando || _enCurso;
    final onPressed = widget.accion != null
        ? (cargando ? null : _lanzar)
        : widget.onPressed;
    final boton = OutlinedButton(
      onPressed: cargando ? null : onPressed,
      style: OutlinedButton.styleFrom(
        // 1.50 (B5b-01): la primitiva fija su frente, su
        // borde y su deshabilitado — antes solo vivían en
        // el outlinedButtonTheme y el botón desnudo (sin
        // ese tema) salía con la receta del framework.
        foregroundColor: AppColores.texto(context),
        disabledForegroundColor:
            AppColores.deshabilitadoTextoDe(context),
        side: BorderSide(color: AppColores.borde(context), width: 1.5),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.md)),
        padding: const EdgeInsets.symmetric(
            vertical: AppEspacio.md, horizontal: AppEspacio.xl),
        minimumSize: const Size(64, 48),
      ),
      child: _ContenidoBoton(
          texto: widget.texto,
          icono: widget.icono,
          cargando: cargando,
          textoCargando: widget.textoCargando,
          // 1.50 (B5b-04): el spinner, en el frente del
          // secundario (su texto), no en naranja.
          colorCarga: AppColores.texto(context)),
    );
    if (!widget.expandido) return boton;
    return SizedBox(width: double.infinity, child: boton);
  }
}

/// 1.37 (CAMPO-G6): el botón circular de cobro rápido de las
/// filas de clientes — círculo naranja de 48×48 con el icono
/// de pagos. Nació en Listas (1.25 T116, objetivo de 48 de
/// 136-243); la 1.37 lo comparte con el Directorio para que
/// el listado general tenga la MISMA puerta de cobro por
/// fila, sin una segunda copia del patrón visual. El flujo
/// lo pone el llamador (permiso, bloqueo de Casa, diálogo
/// completo y Preview con recibo): este botón solo es la
/// puerta.
class BotonCobroRapidoFila extends StatelessWidget {
  final VoidCallback? onPressed;

  const BotonCobroRapidoFila({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2S-09): deshabilitado, el botón de cobro
    // pierde el degradado y la sombra (parecía activo) y
    // su tooltip lo dice.
    final activo = onPressed != null;
    return Tooltip(
      message: activo ? 'Cobrar' : 'Cobro no disponible',
      // 1.50 (B10a-13): el círculo se anuncia como BOTÓN
      // con su estado — el Tooltip daba la etiqueta, pero
      // el nodo no declaraba ni el rol ni si está
      // habilitado. El tamaño no se toca: 48×48 ES el
      // objetivo de la casa desde 1.25 (136-243).
      child: Semantics(
        button: true,
        enabled: activo,
        child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          gradient: activo ? AppColores.gradienteNaranja : null,
          // 1.50 (B5b-04): deshabilitado, el par de la
          // casa (antes superficieHundida, una tercera
          // receta de «no activo»).
          color: activo ? null : AppColores.deshabilitadoFondoDe(context),
          shape: BoxShape.circle,
          // 1.29 D-18: valor exacto de la sombra del botón
          // primario, escrito en el sitio.
          boxShadow: activo
              ? [
                  BoxShadow(
                    color: AppColores.naranja.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        // 1.50 (B5b-18): Material transparente PROPIO sobre
        // el degradado — sin él la onda del InkWell se
        // pintaba bajo la decoración opaca del contenedor
        // y el toque no se veía (el patrón de Tarjeta).
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Icon(Icons.payments_rounded,
              // Norma 2 (Argón): sobre la marca manda
              // sobreMarca (6,32:1); el blanco daba 2,75:1.
              color: activo
                  ? AppColores.sobreMarca
                  : AppColores.deshabilitadoTextoDe(context),
              size: 22),
          ),
        ),
        ),
      ),
    );
  }
}

/// v1.2.4: acción destructiva (eliminar, anular, borrar). Rojo, para que
/// nunca se confunda con la acción principal. Pedir confirmación antes.
class BotonPeligro extends StatefulWidget {
  final String texto;
  final VoidCallback? onPressed;
  final IconData? icono;
  final bool cargando;

  /// 1.44 (R-1): como en [BotonPrimario.accion].
  final Future<void> Function()? accion;

  /// 1.48 (F2S-09): el de peligro gana el mismo
  /// [expandido] de sus hermanos (defecto true).
  final bool expandido;

  /// 1.48 (F2S-09): rótulo durante la carga; sin él, la
  /// carga conserva el verbo del botón.
  final String? textoCargando;

  const BotonPeligro({
    super.key,
    required this.texto,
    this.onPressed,
    this.icono = Icons.delete_outline_rounded,
    this.cargando = false,
    this.accion,
    this.expandido = true,
    this.textoCargando,
  });

  @override
  State<BotonPeligro> createState() => _BotonPeligroState();
}

class _BotonPeligroState extends State<BotonPeligro>
    with _LanzadorBotonState<BotonPeligro> {
  @override
  Future<void> Function() get _accionDelBoton => widget.accion!;


  @override
  Widget build(BuildContext context) {
    final cargando = widget.cargando || _enCurso;
    final onPressed = widget.accion != null
        ? (cargando ? null : _lanzar)
        : widget.onPressed;
    final boton = OutlinedButton(
      onPressed: cargando ? null : onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColores.error,
        // 1.50 (B5b-01): deshabilitados y forma propios —
        // el de peligro era el único hermano sin ellos.
        disabledForegroundColor:
            AppColores.deshabilitadoTextoDe(context),
        side: const BorderSide(color: AppColores.error, width: 1.5),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.md)),
        padding: const EdgeInsets.symmetric(
            vertical: AppEspacio.md, horizontal: AppEspacio.xl),
        minimumSize: const Size(64, 48),
      ),
      child: _ContenidoBoton(
          texto: widget.texto,
          icono: widget.icono,
          cargando: cargando,
          textoCargando: widget.textoCargando,
          // 1.50 (B5b-04): el spinner, en el frente del
          // botón de peligro (su error), no en naranja.
          colorCarga: AppColores.error),
    );
    if (!widget.expandido) return boton;
    return SizedBox(width: double.infinity, child: boton);
  }
}

// ---------------------------------------------------------------------------
// Tarjeta
// ---------------------------------------------------------------------------

/// Tarjeta estándar del sistema: radio grande, sombra sutil, padding 16.
/// Bloque 1: fundido suave de entrada (250 ms). Solo anima al
/// montar: con el mismo tween no se repite en cada setState ni
/// retrasa las tarjetas al hacer scroll.
///
/// 1.22 Diseño Bloque 1 (T3, ajustes de Argón): la cascada
/// está ACOTADA — solo anima dentro de la ventana de 400 ms
/// desde que la pantalla se monta (las pantallas llaman a
/// [reiniciarVentana] en su initState) y solo los primeros
/// 10 ítems ([indice] 0-9, con 35 ms de escalón). Fuera de
/// la ventana o del cupo, el hijo se renderiza directo en
/// opacidad 1, sin crear maquinaria de animación: al hacer
/// scroll rápido no hay tirones ni latencia artificial en
/// pantallas de gama alta a 120 Hz.
class FadeEntrada extends StatefulWidget {
  final Widget child;

  /// Posición en la lista para la cascada; null = sin
  /// escalón (fundido simple de bloque, el uso histórico).
  final int? indice;

  const FadeEntrada({super.key, required this.child, this.indice});

  // 1.50 (A7d-25): la ventana se mide con un reloj
  // MONOTÓNICO (Stopwatch), no con el reloj de pared:
  // un salto manual de la hora ya no la extiende ni la
  // cierra de golpe.
  static Stopwatch? _relojVentana;

  /// Abre la ventana de cascada (400 ms). Las pantallas con
  /// listas la llaman en initState.
  static void reiniciarVentana() =>
      _relojVentana = Stopwatch()..start();

  static bool get ventanaActiva {
    final reloj = _relojVentana ??= (Stopwatch()..start());
    return reloj.elapsed < const Duration(milliseconds: 400);
  }

  @override
  State<FadeEntrada> createState() => _FadeEntradaState();
}

class _FadeEntradaState extends State<FadeEntrada> {
  late final bool _animar;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    final i = widget.indice;
    // 1.36 (136-274): la guarda vive en el sistema — con
    // «Reducir movimiento» la primitiva nace sin animar,
    // sin que el llamador tenga que acordarse.
    _animar = FadeEntrada.ventanaActiva && (i == null || i < 10);
    if (!_animar) {
      _visible = true;
      return;
    }
    final retraso = i == null
        ? Duration.zero
        : Duration(milliseconds: i * 35);
    if (retraso == Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _visible = true);
      });
    } else {
      Future.delayed(retraso, () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_animar || MediaQuery.of(context).disableAnimations) {
      return widget.child;
    }
    // 1.48 (F2S-07): mientras el hijo es INVISIBLE no es
    // tocable ni existe para el lector de pantalla —
    // antes la cascada dejaba botones fantasmas que se
    // podían pulsar sin verse.
    return AnimatedOpacity(
      opacity: _visible ? 1.0 : 0.0,
      // 1.30 D6 (UI130-32): duración y curva del token.
      duration: AppMovimiento.media,
      curve: AppMovimiento.curvaSuave,
      child: IgnorePointer(
        ignoring: !_visible,
        child: ExcludeSemantics(
          excluding: !_visible,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 1.22 Diseño Bloque 1 (T7, ajustes de Argón): cruce
/// desvanecido entre los estados de una pantalla (carga →
/// contenido → vacío/error) sin parpadeo. La key del hijo es
/// SOLO el tipo de estado ([estado]), NUNCA los datos: si la
/// key cambiara con los datos, el switcher destruiría el
/// contenido (y su ScrollController) en cada refresco.
/// PROHIBIDO poner GlobalKey dentro del hijo directo:
/// durante el crossfade conviven el árbol saliente y el
/// entrante y una GlobalKey duplicada revienta en runtime.
/// Un refresco con datos debe MANTENER el estado
/// 'contenido' (no volver a 'cargando') para no perder el
/// scroll: 'cargando' es solo para la carga inicial.
class CruceEstados extends StatelessWidget {
  /// 'cargando' | 'contenido' | 'vacio' | 'error'.
  final String estado;
  final Widget child;

  const CruceEstados({super.key, required this.estado, required this.child});

  @override
  Widget build(BuildContext context) {
    // 1.36 (136-274): con «Reducir movimiento», el cruce es
    // instantáneo (duración resuelta por el sistema).
    return AnimatedSwitcher(
      duration: AppMovimiento.resuelta(context, AppMovimiento.media),
      switchInCurve: AppMovimiento.curva,
      switchOutCurve: AppMovimiento.curvaReversa,
      // 1.36 H-B1 (136-428): el cambio de estado tampoco
      // salta en ALTURA — el apilado del cruce se envuelve
      // en un AnimatedSize con el mismo token.
      layoutBuilder: (actual, anteriores) => AnimatedSize(
        duration:
            AppMovimiento.resuelta(context, AppMovimiento.media),
        curve: AppMovimiento.curva,
        alignment: Alignment.topCenter,
        child: Stack(
          alignment: Alignment.topCenter,
          children: <Widget>[
            ...anteriores,
            if (actual != null) actual,
          ],
        ),
      ),
      child: KeyedSubtree(key: ValueKey<String>(estado), child: child),
    );
  }
}

/// 1.22 Diseño Bloque 1 (base B10 adelantada por Argón): la
/// AppBar del sistema. Devuelve un AppBar ESTÁNDAR (no una
/// jerarquía nueva): find.byType(AppBar) y el tema siguen
/// funcionando igual en toda la app y en la suite. Las
/// pantallas nuevas la usan desde el nacimiento; la
/// migración de las existentes es progresiva (Boy Scout).
class IronAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final PreferredSizeWidget? bottom;

  const IronAppBar({
    super.key,
    this.title,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.bottom,
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: title,
      actions: actions,
      leading: leading,
      automaticallyImplyLeading: automaticallyImplyLeading,
      bottom: bottom,
      // 1.50 (B5b-03): la barra de la casa es plana y sin
      // tintado de superficie, declarado en la primitiva
      // (antes lo decidía el tema del llamador).
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      // 1.50 (B5b-17): el fondo también se DECLARA en la
      // primitiva — es el fondo de barra del tema de la
      // casa, leído de su única fuente (appBarTheme), no
      // un color paralelo que pueda divergir de él.
      backgroundColor: Theme.of(context).appBarTheme.backgroundColor,
    );
  }
}

/// 1.49 (A6b-16): la fila «spinner + texto verificando»
/// de las secciones de la ficha, compartida (antes
/// copiada en Acceso App, Congelacion, Marcas y Fotos de
/// progreso, con sus diferencias: texto expandido o no,
/// estilo y separacion). La foto personal NO la usa: su
/// estado de carga reserva 236 dp a proposito (136-212).
class FilaVerificandoFicha extends StatelessWidget {
  final String texto;
  final bool expandido;
  final TextStyle? estilo;
  final double separacion;
  const FilaVerificandoFicha({
    super.key,
    required this.texto,
    this.expandido = true,
    this.estilo,
    this.separacion = AppEspacio.sm,
  });

  @override
  Widget build(BuildContext context) {
    final t = Text(texto, style: estilo);
    return Row(
      children: [
        SizedBox(
          width: 16,
          height: 16,
          // 1.50 (B9a-11): el spinner declara el color de
          // la casa (el rol de texto naranja por brillo,
          // como EstadoCargando y GraficoBarrasDiarias) —
          // era el último que heredaba el primary cobalto
          // del esquema, fuera de marca (la propia doc de
          // RefrescoIron lo prohíbe en este archivo).
          child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColores.textoNaranja(context)),
        ),
        SizedBox(width: separacion),
        if (expandido) Expanded(child: t) else t,
      ],
    );
  }
}

class Tarjeta extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final VoidCallback? onTap;

  /// 1.40 (ADJ-SISG-04): borde a medida — la tarjeta de
  /// fallo parcial de la casa lo pasa en color de error;
  /// sin él, el borde es el de siempre.
  final Color? colorBorde;

  const Tarjeta({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppEspacio.lg),
    this.color,
    this.onTap,
    this.colorBorde,
  });

  @override
  Widget build(BuildContext context) {
    // 1.36 (136-267): Tarjeta CONSUME el tema de tarjeta:
    // su color por defecto es el del cardTheme instalado
    // (grafito táctico / blanco Sol / superficie base), no
    // una superficie paralela.
    final colorTema = Theme.of(context).cardTheme.color;
    // 1.29 D-18: la sombra conserva EXACTO el valor que daba la
    // clase deprecada de sombras (negro/gris según el brillo),
    // escrito en el propio componente.
    // 1.35 (UX-09): profundidad sin cambiar un solo color —
    // en Modo Sol la sombra de papel se marca más (la
    // tarjeta se despega del fondo claro) y en oscuro cada
    // tarjeta lleva la línea de luz de 1 dp en su borde
    // superior, como una pieza apoyada. El alto contraste
    // queda exento y plano, como siempre.
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final altoContraste = AppColores.esAltoContraste(context);
    // 1.36 (136-272): la sombra sale de AppElevacion (nivel
    // 1 = tarjeta), con su equivalente en oscuro.
    // 1.36 H-B1 (136-423): en alto contraste la tarjeta es
    // plana del todo — también sin sombra.
    // 1.49 (A7d-12): la sombra se pide UNA vez (antes
    // AppElevacion.sombra se evaluaba dos veces por
    // build en la misma expresión) y el color resuelto
    // de la superficie es uno solo para las dos ramas.
    final sombras = AppElevacion.sombra(context, 1);
    final sombra = altoContraste || sombras.isEmpty
        ? const BoxShadow(color: Colors.transparent)
        : sombras.first;
    final colorFinal =
        color ?? colorTema ?? AppColores.superficie(context);
    final lineaLuz = oscuro && !altoContraste
        ? Positioned(
            top: 0,
            left: AppRadio.tarjeta,
            right: AppRadio.tarjeta,
            child: Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.07),
            ),
          )
        : null;
    // 1.50 (B5a-03): la tarjeta pinta con el radio de
    // tarjeta de la escala (20), el mismo del cardTheme.
    final radio = BorderRadius.circular(AppRadio.tarjeta);
    // 1.42 (DISENO-C11-ENMARCADO-SYNC): el borde por defecto
    // de la tarjeta es el marco VISIBLE (bordeTarjeta) —
    // antes el borde sutil no distinguía una sección de
    // otra. `colorBorde` explícito sigue ganando.
    if (onTap == null) {
      return Container(
        decoration: BoxDecoration(
          color: colorFinal,
          borderRadius: radio,
          border: Border.all(
              color: colorBorde ?? AppColores.bordeTarjeta(context)),
          boxShadow: [sombra],
        ),
        // Cierre §17 (×30): el contenido va sobre un Material
        // transparente PROPIO. Sin él, cualquier ListTile o
        // ExpansionTile dentro de una Tarjeta (p. ej. las
        // secciones de Ayuda) dispara la aserción «ListTile
        // background color» porque su fondo y su tinta caían
        // tras esta caja decorada; y un InkWell descendiente
        // pintaba su onda sobre el Material de la pantalla en
        // vez de dentro de la tarjeta. Transparente: ni un
        // píxel del diseño cambia.
        child: Stack(
          children: [
            Material(
              type: MaterialType.transparency,
              child: Padding(padding: padding, child: child),
            ),
            if (lineaLuz != null) lineaLuz,
          ],
        ),
      );
    }
    // 1.30 D1 (UI130-08): el ripple cae POR FIN sobre la
    // tarjeta. Antes un InkWell envolvía por fuera un
    // Container opaco y la tinta se pintaba detrás, en el
    // Material del fondo: el toque no se veía en las 28
    // tarjetas tocables. Ahora la sombra vive en un
    // contenedor transparente exterior y el color, en un
    // Material propio con el InkWell DENTRO (el mismo
    // patrón que la Cola resolvió a mano en la 1.29).
    // Color, borde, sombra y acolchado: los de siempre.
    return Container(
      decoration: BoxDecoration(
        borderRadius: radio,
        boxShadow: [sombra],
      ),
      child: Material(
        color: colorFinal,
        borderRadius: radio,
        // 1.48 (F2S-06): el contenido se RECORTA al radio
        // — un hijo recto ya no pinta sobre las esquinas.
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radio,
          // 1.36 H-B1 (136-430): la onda de la tarjeta va
          // en la marca, no en el primary del tema.
          splashColor: AppColores.naranja.withValues(alpha: 0.16),
          highlightColor: AppColores.naranja.withValues(alpha: 0.08),
          onTap: onTap,
          // 1.48 (F2S-06): la rama tocable garantiza el
          // suelo de 48 dp de alto, como toda primitiva.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Container(
            decoration: BoxDecoration(
              borderRadius: radio,
              border: Border.all(
              color: colorBorde ?? AppColores.bordeTarjeta(context)),
            ),
            // 1.35 (UX-09): la misma línea de luz de la
            // rama sin toque, bajo la onda del InkWell.
            child: Stack(
              children: [
                Padding(padding: padding, child: child),
                if (lineaLuz != null) lineaLuz,
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 1.35 (UX-09): el fondo con profundidad del marco —
/// en oscuro, un degradado grafito suave con el
/// resplandor de marca (un radial naranja casi
/// invisible) tras la zona superior; en Modo Sol, el
/// papel frío plano de siempre (la profundidad la dan
/// las sombras de las tarjetas). Degradado FIJO, sin
/// movimiento ni efectos en vivo. El alto contraste
/// queda exento: fondo plano del tema.
class FondoProfundidad extends StatelessWidget {
  const FondoProfundidad({super.key});

  @override
  Widget build(BuildContext context) {
    if (AppColores.esAltoContraste(context)) {
      return ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor);
    }
    if (Theme.of(context).brightness == Brightness.light) {
      return const ColoredBox(color: AppColores.papelFrio);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColores.fondoProfundidadSuperior,
                AppColores.pizarra
              ],
              stops: [0, 0.55],
            ),
          ),
        ),
        Positioned(
          top: -140,
          left: -60,
          right: -60,
          height: 300,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  AppColores.naranja.withValues(alpha: 0.055),
                  AppColores.naranja.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Badge de estado (membresía)
// ---------------------------------------------------------------------------

/// Estado de membresía para badges.
enum EstadoMembresia { alDia, porVencer, vencido, sinPagos, congelado }

/// Badge con icono + texto. Nunca solo color.
class BadgeEstado extends StatelessWidget {
  final EstadoMembresia estado;
  final String texto;

  /// 1.39 (GC-03): la fecha del chip de la fila (dd/mm),
  /// que el badge protege como segmento fijo siempre que
  /// su ancho lo permite — degrada en escalones medidos,
  /// sin desbordar nunca, ni exprimido por debajo del
  /// icono (ver el LayoutBuilder del build). Sin ella
  /// (defecto), el badge es el de siempre: un solo texto
  /// con elipsis.
  final String? fecha;

  const BadgeEstado({
    super.key,
    required this.estado,
    required this.texto,
    this.fecha,
  });

  @override
  Widget build(BuildContext context) {
    late final Color fondo;
    late final Color frente;
    late final IconData icono;
    // 1.29 D-06: el frente es el ROL de texto del estado
    // (D-02), ya resuelto por tema — se acabó el parche de
    // aclarar con lerp sin medir. Los brillantes quedan
    // solo como tinte de fondo. GD-03: porVencer deja el
    // #D97706 que daba 3,19 en claro y congelado deja el
    // azul brillante que daba 3,68/3,90.
    switch (estado) {
      case EstadoMembresia.alDia:
        fondo = AppColores.exito.withValues(alpha: AppOpacidad.tinteFuerte);
        frente = AppColores.exitoTexto(context);
        icono = Icons.check_circle_rounded;
        break;
      case EstadoMembresia.porVencer:
        fondo = AppColores.alerta.withValues(alpha: AppOpacidad.tinteFuerte);
        frente = AppColores.alertaTexto(context);
        icono = Icons.schedule_rounded;
        break;
      case EstadoMembresia.vencido:
        fondo = AppColores.error.withValues(alpha: AppOpacidad.tinteFuerte);
        frente = AppColores.errorTexto(context);
        icono = Icons.warning_amber_rounded;
        break;
      // 1.25 T04: nunca pagó — neutro, jamás el verde
      // de «al día». 1.29: el frente pasa al rol de texto
      // secundario (el gris anterior daba 2,50 en oscuro
      // sobre su propio tinte).
      case EstadoMembresia.sinPagos:
        // 1.50 (B5b-10): el fondo sale de su propio frente
        // al peldaño fuerte (antes un gris suelto al 0,18,
        // fuera de la familia de tintes del badge).
        frente = AppColores.textoSecundario(context);
        fondo = frente.withValues(alpha: AppOpacidad.tinteFuerte);
        icono = Icons.receipt_long_rounded;
        break;
      // 1.25 T13: membresía congelada — el estado manda
      // sobre los días (su vencimiento no está corriendo).
      case EstadoMembresia.congelado:
        fondo = AppColores.info.withValues(alpha: AppOpacidad.tinteFuerte);
        frente = AppColores.infoTexto(context);
        icono = Icons.ac_unit_rounded;
        break;
    }
    final estilo = AppTexto.etiqueta.copyWith(color: frente);
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(AppRadio.circular),
        // 1.50 (B5b-10): el badge lleva el borde de su
        // tinte, como ChipEstado (antes ninguno de los
        // dos tratamientos coincidía: mismo vocabulario
        // de estado, dos recetas).
        border: Border.all(
            color: frente.withValues(alpha: AppOpacidad.bordeTinte)),
      ),
      child: fecha == null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icono, size: 16, color: frente),
                const SizedBox(width: AppEspacio.xs),
                // Jornada 1 de la 1.34: un texto largo del badge
                // («VENCIDO … DÍAS» en filas estrechas con
                // trailing ancho, p. ej. la Papelera) desbordaba
                // la columna en seco (158 px medidos); flexible
                // con elipsis, como el chip de la Casa.
                Flexible(
                  child: Text(texto,
                      overflow: TextOverflow.ellipsis, style: estilo),
                ),
              ],
            )
          : LayoutBuilder(builder: (context, c) {
              // 1.39 (GC-03): con fecha, el badge se mide a sí
              // mismo y degrada en tres escalones, sin
              // desbordar nunca:
              //  1. cabe todo a ancho natural → frase y fecha
              //     íntegras, sin flexibles;
              //  2. no cabe la frase pero sí la fecha fija →
              //     la fecha va como segmento FIJO que jamás
              //     se recorta y lo que cede con la elipsis es
              //     la frase (el verbo: «Hace 14 días… 08/11»);
              //  3. ni la fecha fija cabe (la fila con la
              //     pastilla «Avisar» deja el badge a ~48 dp)
              //     → un solo texto flexible, el
              //     comportamiento histórico.
              //  0. exprimido por debajo del icono (la
              //     Papelera real a texto 1.3 deja el badge a
              //     ~31 dp: acolchado 16 + icono 16 + hueco 4
              //     = 36 > 31,2 y el Row histórico desbordaba
              //     4,8 px) → cae el icono y queda solo el
              //     texto con elipsis: el badge no desborda
              //     ni exprimido.
              final anchoFecha = _anchoTexto(' $fecha', estilo, context);
              final anchoFrase = _anchoTexto(texto, estilo, context);
              // Icono (16) + hueco (4) + fecha.
              final fijo = 20 + anchoFecha;
              final interno = c.maxWidth;
              if (interno < 20) {
                return Text(
                  '$texto $fecha',
                  style: estilo,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                );
              }
              if (interno >= fijo + anchoFrase) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icono, size: 16, color: frente),
                    const SizedBox(width: AppEspacio.xs),
                    Text(texto, style: estilo),
                    Text(' $fecha', style: estilo),
                  ],
                );
              }
              if (interno >= 20 + anchoFrase) {
                // 1.48 (F2S-11): al estrechar cede la
                // FECHA, no la frase — la frase de estado
                // conserva su mínimo íntegro y la fecha
                // pasa a una segunda línea bajo ella
                // (antes la fecha era el segmento fijo y
                // lo que se elidía era el verbo del
                // estado: «Hace 14 días… 08/11»).
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icono, size: 16, color: frente),
                        const SizedBox(width: AppEspacio.xs),
                        Text(texto, style: estilo),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 20),
                      child: Text(fecha!, style: estilo),
                    ),
                  ],
                );
              }
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icono, size: 16, color: frente),
                  const SizedBox(width: AppEspacio.xs),
                  Flexible(
                    child: Text('$texto $fecha',
                        overflow: TextOverflow.ellipsis, style: estilo),
                  ),
                ],
              );
            }),
    );
  }

  /// Ancho natural (una línea) de [s] con [estilo], medido
  /// con el escalador de texto del contexto: el mismo
  /// párrafo que luego se pinta. El estilo se FUSIONA con
  /// el DefaultTextStyle del árbol — sin la fusión, el
  /// pintor mediría con la familia por defecto y no con
  /// la heredada del tema, y el ancho saldría otro.
  /// 1.49 (A7d-01): caché de mediciones — BadgeEstado
  /// mide su fecha y su frase en CADA build dentro de un
  /// LayoutBuilder, y en las listas de clientes eso se
  /// repite al reciclar cada fila: el mismo texto con el
  /// mismo estilo efectivo y el mismo escalador devuelve
  /// el mismo ancho sin crear ni maquetar otro pintor.
  /// Caché acotada: al pasar de 256 entradas se vacía.
  static final Map<(String, int, double), double> _cacheAnchoTexto =
      {};

  static double _anchoTexto(
      String s, TextStyle estilo, BuildContext context) {
    final efectivo = DefaultTextStyle.of(context).style.merge(estilo);
    final clave = (
      s,
      efectivo.hashCode,
      MediaQuery.textScalerOf(context).scale(1),
    );
    final enCache = _cacheAnchoTexto[clave];
    if (enCache != null) return enCache;
    final tp = TextPainter(
      text: TextSpan(text: s, style: efectivo),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    // 1.49 (A7d-14): el pintor se libera al medir — antes
    // cada medición dejaba un TextPainter sin dispose.
    final ancho = tp.width;
    tp.dispose();
    if (_cacheAnchoTexto.length > 256) _cacheAnchoTexto.clear();
    _cacheAnchoTexto[clave] = ancho;
    return ancho;
  }

  /// Construye el badge desde días restantes (helper común).
  static BadgeEstado desdeDias(int dias, {int umbral = 7}) {
    if (dias < 0) {
      // 1.48 (F2S-11): singular y plural correctos
      // («VENCIDO 1 DÍA», no «1 DÍAS»).
      return BadgeEstado(
          estado: EstadoMembresia.vencido,
          texto: dias == -1
              ? 'VENCIDO 1 DÍA'
              : 'VENCIDO ${dias.abs()} DÍAS');
    }
    // v1.2.1: "Vence hoy" sin redundancia (antes "VENCE EN 0 DÍAS").
    if (dias == 0) {
      return const BadgeEstado(
          estado: EstadoMembresia.porVencer, texto: 'VENCE HOY');
    }
    if (dias <= umbral) {
      return BadgeEstado(
          estado: EstadoMembresia.porVencer,
          texto: dias == 1 ? 'VENCE EN 1 DÍA' : 'VENCE EN $dias DÍAS');
    }
    return const BadgeEstado(
        estado: EstadoMembresia.alDia, texto: 'AL DÍA');
  }
}

// ---------------------------------------------------------------------------
// Diálogo estándar
// ---------------------------------------------------------------------------

/// Diálogo con el estilo único de la app.
class DialogoApp extends StatelessWidget {
  final String titulo;
  final IconData? iconoTitulo;

  /// 1.48 (F2S-09): el color SEMÁNTICO del icono del
  /// título (error en un diálogo de peligro, alerta en
  /// uno de aviso); sin él, el gris histórico.
  final Color? colorIconoTitulo;
  final Widget contenido;
  final List<Widget> acciones;

  /// 1.39 (recorte de foto): el contenido NO se envuelve en el
  /// scroll de la casa. Un contenido que captura gestos de
  /// escala/arrastre (el InteractiveViewer del editor de foto)
  /// no puede vivir dentro de un SingleChildScrollView: el
  /// reconocedor de arrastre vertical del scroll compite en la
  /// arena por el primer dedo y la pinza de dos dedos se forma
  /// mal o no se forma (fallo de campo 2026-11-23). Quien pide
  /// esta bandera garantiza un contenido de alto acotado que
  /// cabe sin desplazar.
  final bool contenidoSinScroll;

  const DialogoApp({
    super.key,
    required this.titulo,
    this.iconoTitulo,
    this.colorIconoTitulo,
    required this.contenido,
    this.acciones = const [],
    this.contenidoSinScroll = false,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // 1.50 (B5b-03): elevación declarada en la
      // primitiva (0: el diálogo se separa por su borde
      // y el velo, no por la sombra del framework).
      elevation: 0,
      // 1.50 (B5b-14): fondo y borde declarados en la
      // primitiva (antes solo vivían en dialogTheme y la
      // primitiva no declaraba ninguno de los dos).
      backgroundColor: AppColores.superficie(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadio.xl),
        side: BorderSide(color: AppColores.borde(context)),
      ),
      title: Row(
        children: [
          if (iconoTitulo != null) ...[
            Icon(iconoTitulo,
                color: colorIconoTitulo ??
                    AppColores.textoSecundario(context)),
            const SizedBox(width: AppEspacio.sm),
          ],
          Expanded(child: Text(titulo, style: AppTexto.titulo)),
        ],
      ),
      // 1.36 (136-282): ancho máximo y contenido con scroll
      // — la raíz del desborde de 136-128 vive en la
      // primitiva, no en cada diálogo.
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: contenidoSinScroll
            ? contenido
            : SingleChildScrollView(child: contenido),
      ),
      actions: acciones,
      actionsPadding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg),
    );
  }

  /// Muestra un diálogo de confirmación simple. Devuelve true si aceptó.
  /// 1.36 H-B3 (136-717): [cancelar] nullable — null (o vacío)
  /// OMITE el botón de cancelar; antes `cancelar: ''` dejaba
  /// un botón invisible con el área táctil activa.
  static Future<bool> confirmar(
    BuildContext context, {
    required String titulo,
    required String mensaje,
    String aceptar = 'Aceptar',
    String? cancelar = 'Cancelar',
    IconData icono = Icons.help_outline_rounded,
    bool peligro = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: titulo,
        iconoTitulo: icono,
        // 1.48 (F2S-09): el icono del título lleva su
        // color semántico en el diálogo de peligro.
        colorIconoTitulo: peligro ? AppColores.error : null,
        contenido: Text(mensaje, style: AppTexto.cuerpo),
        // 1.48 (F2S-09): las acciones del diálogo de
        // confirmación son los BOTONES DE LA CASA, no un
        // ElevatedButton suelto con su propia receta.
        acciones: [
          if (cancelar != null && cancelar.isNotEmpty)
            BotonSecundario(
              texto: cancelar,
              expandido: false,
              onPressed: () => Navigator.pop(ctx, false),
            ),
          if (peligro)
            BotonPeligro(
              texto: aceptar,
              icono: null,
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true),
            )
          else
            BotonPrimario(
              texto: aceptar,
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true),
            ),
        ],
      ),
    );
    return ok == true;
  }
}

/// v1.8.0: selector de modo para eliminar cliente definitivamente
/// (ficha y papelera comparten este diálogo). Devuelve 'todo',
/// 'conservar' o null si se cancela. Ambos modos son irreversibles
/// y el diálogo lo dice; cada modo trae su explicación de una
/// línea. [avisoFiado] (si el cliente debe un fiado) se muestra
/// SIEMPRE, con cualquier modo elegido (SL-X1 · A2, letra de
/// P11: la confirmación informada va siempre que haya fiados;
/// al conservar, la deuda se da por incobrable — candado 3 de
/// Argón — y al eliminar todo se pierde con el resto).
Future<String?> elegirModoEliminacion(
  BuildContext context, {
  required String titulo,
  String? avisoFiado,
}) async {
  var modo = 'conservar';
  Widget opcion(String valor, String tituloOp, String descripcion,
      void Function(void Function()) setState) {
    final sel = modo == valor;
    // 1.48 (F2S-14): la opción se anuncia como RADIO de
    // un grupo exclusivo, no como una fila tocable más.
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: sel,
      button: true,
      child: InkWell(
      onTap: () => setState(() => modo = valor),
      // 1.50 (B5b-12): la opción elegida se distingue por
      // la fila entera (fondo de selección + borde), como
      // en TarjetaDecision — en este diálogo irreversible
      // la señal era solo un radio de 22 px, la más débil.
      child: Container(
        decoration: sel
            ? BoxDecoration(
                color: AppColores.naranja
                    .withValues(alpha: AppOpacidad.seleccion),
                borderRadius: BorderRadius.circular(AppRadio.md),
                border: Border.all(
                    color: AppColores.naranja
                        .withValues(alpha: AppOpacidad.bordeTinte)),
              )
            : null,
        child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              sel
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              // 1.50 (B5b-05): el radio elegido, en el rol
              // de texto naranja por brillo.
              color: sel ? AppColores.textoNaranja(context) : null,
              size: 22,
            ),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tituloOp,
                      // 1.50 (B5b-12): la elegida titula en
                      // w700, como en el selector.
                      style: TextStyle(
                          fontWeight:
                              sel ? FontWeight.w700 : FontWeight.w600)),
                  Text(descripcion,
                      style: AppTexto.secundario),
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

  final elegido = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => DialogoApp(
        titulo: titulo,
        iconoTitulo: Icons.warning_amber_rounded,
        // 1.50 (B5b-14): el diálogo es IRREVERSIBLE y su
        // icono de aviso iba en gris (sin colorIconoTitulo):
        // lleva el color de error de su significado.
        colorIconoTitulo: AppColores.error,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hay dos formas de eliminar. Ambas son IRREVERSIBLES: '
              'no se puede deshacer ni recuperar a la persona.',
            ),
            // 1.48 (F2S-14): el aviso del fiado es un
            // BLOQUE COMPLETO a lo ancho, antes de las
            // opciones — colgaba sangrado entre las dos
            // opciones como si perteneciera a la primera.
            if (avisoFiado != null) ...[
              const SizedBox(height: AppEspacio.md),
              Text(
                avisoFiado,
                // 1.36 H-B1 (136-425): rol de error por brillo.
                style: TextStyle(
                    color: AppColores.errorTexto(ctx),
                    fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: AppEspacio.md),
            opcion(
                'conservar',
                'Eliminar conservando estadísticas',
                'La persona desaparece; sus pagos y ventas quedan '
                    'anónimos y las estadísticas y la nómina no cambian.',
                setState),
            opcion(
                'todo',
                'Eliminar todo',
                'Borra también sus pagos y ventas; las estadísticas '
                    'de meses pasados bajan.',
                setState),
          ],
        ),
        // 1.48 (F2S-14): las acciones son los botones de
        // la casa, como en DialogoApp.confirmar.
        acciones: [
          BotonSecundario(
            texto: 'Cancelar',
            expandido: false,
            onPressed: () => Navigator.pop(ctx, null),
          ),
          BotonPeligro(
            // 1.50 (B9a-01): la consecuencia va EN el botón
            // (F3B-24) — «Continuar» no decía qué se iba a
            // eliminar; el rótulo sigue al modo elegido y
            // cambia con él (las acciones se reconstruyen
            // con el StatefulBuilder).
            texto: modo == 'todo'
                ? 'Eliminar todo'
                : 'Eliminar conservando',
            icono: null,
            expandido: false,
            onPressed: () => Navigator.pop(ctx, modo),
          ),
        ],
      ),
    ),
  );
  return elegido;
}

// ---------------------------------------------------------------------------
// Estado vacío
// ---------------------------------------------------------------------------

/// 1.49 (A9f-07): la pantalla «Solo el dueño» ÚNICA (antes
/// el Scaffold con su EstadoVacio de candado estaba copiado
/// en las 5 pantallas de entrenadores/adelantos que gatean
/// por rol). El appBar y el subtítulo son de cada pantalla;
/// el resto es este solo cuerpo.
Widget pantallaSoloDueno({
  required PreferredSizeWidget appBar,
  required String subtitulo,
}) {
  return Scaffold(
    appBar: appBar,
    body: EstadoVacio(
      icono: Icons.lock_rounded,
      titulo: 'Solo el dueño',
      subtitulo: subtitulo,
    ),
  );
}
/// 1.49 (A7d-10): el marco elástico de los estados de
/// pantalla — acolchado de página, Center con alto sin
/// cota y scroll seguro con alto finito — que
/// EstadoVacio y EstadoError copiaban casi literal:
/// vive una sola vez.
class _MarcoElastico extends StatelessWidget {
  final bool compacto;
  final BoxConstraints limites;
  final Widget child;

  const _MarcoElastico(
      {required this.compacto, required this.limites, required this.child});

  @override
  Widget build(BuildContext context) {
    final acolchado = Padding(
      padding: EdgeInsets.symmetric(
          horizontal: AppEspacio.lg,
          vertical: compacto ? AppEspacio.md : AppEspacio.xxl),
      child: child,
    );
    // Alto sin cota (dentro de una lista): el Center de
    // siempre — la lista anfitriona ya scrollea.
    if (!limites.maxHeight.isFinite) {
      return Center(child: acolchado);
    }
    // Alto finito: centrado si sobra, scroll si falta —
    // nunca recorte ni overflow.
    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: limites.maxHeight),
        child: Center(child: acolchado),
      ),
    );
  }
}

/// Estado vacío útil: icono, título, subtítulo y acción opcional.
class EstadoVacio extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String? subtitulo;
  final String? textoAccion;
  final VoidCallback? onAccion;

  /// 1.30 D6 (UI130-22): el vacío vive DENTRO de una
  /// sección (una zona con su propio fondo): sin el
  /// medallón ni el acolchado de pantalla completa — el
  /// doble fondo que la auditoría señala en Servicios.
  final bool sinMarco;

  /// 1.30 D6 (UI130-22, ALTA-02): ilustración de la
  /// lámina de vacíos (`assets/vacio_*`) que sustituye
  /// a la figura de icono cuando el estado tiene una
  /// asignada. Sin asignar, el icono de siempre.
  ///
  /// 1.34 (carril arte + regeneración): las DOCE
  /// ilustraciones de vacío son spots WebP con ALFA real
  /// (sin el fondo horneado de la lámina) y se pintan con
  /// `BoxFit.contain` para que floten sobre la superficie
  /// — pomo, pastel y megafono incluidas, regeneradas como
  /// ilustraciones sueltas en la integración. (Yunque 1.34,
  /// C2-7: este comentario decía que esas tres quedaban en
  /// JPG con cover; la decisión de regenerarlas lo dejó
  /// falso. El `cover` queda solo como respaldo para una
  /// ruta que no termine en .webp.)
  final String? ilustracion;

  const EstadoVacio({
    super.key,
    required this.icono,
    required this.titulo,
    this.subtitulo,
    this.textoAccion,
    this.onAccion,
    this.sinMarco = false,
    this.ilustracion,
  });

  @override
  Widget build(BuildContext context) {
    // 1.32 (Oleada 2, Fase 0 — residuo 9b del veredicto
    // g132dis_): el vacío es ELÁSTICO. Con poca altura
    // disponible (< 200 px) compacta márgenes y figura —
    // jamás la tipografía — y con marco se envuelve en un
    // scroll seguro: lo que no cabe SCROLLEA en vez de
    // recortarse (el recorte medido: 101 px a 480×640 en
    // los vacíos envueltos del Pilar Clientes, agravado
    // por la cabecera marco de dos filas permanentes).
    return LayoutBuilder(
      builder: (context, limites) {
        final compacto =
            limites.maxHeight.isFinite && limites.maxHeight < 200;
        return _contenido(context, compacto: compacto, limites: limites);
      },
    );
  }

  Widget _contenido(BuildContext context,
      {required bool compacto, required BoxConstraints limites}) {
    final secundario = AppColores.textoSecundario(context);
    // La figura: la ilustración asignada si la hay; si
    // no, el icono — con su medallón en el vacío de
    // pantalla y suelto en el sin marco (la sección que
    // lo aloja ya trae su propio fondo). En compacto la
    // figura se reduce; la tipografía, nunca.
    final Widget figura;
    if (ilustracion != null) {
      // 1.36 H-B1 (136-431): el factor compacto también
      // encoge la ilustración sinMarco (antes quedaba a 96
      // aunque el vacío estuviera en modo compacto).
      final lado = sinMarco
          ? (compacto ? 72.0 : 96.0)
          : (compacto ? 72.0 : 128.0);
      // 1.34 (carril arte): el spot con alfa (WebP) va
      // en contain — recortarlo con cover amputaría el
      // motivo y su sombra; la escena opaca (JPG) sigue
      // en cover, llenando el cuadrado como hasta hoy.
      final esSpot = ilustracion!.endsWith('.webp');
      figura = ClipRRect(
        borderRadius: BorderRadius.circular(AppRadio.lg),
        child: Image.asset(ilustracion!,
            width: lado,
            height: lado,
            // 1.49 (A7d-04): decodificar a la medida de
            // pantalla, no a la resolución intrínseca
            // completa en cada aparición del vacío.
            cacheWidth:
                (lado * MediaQuery.devicePixelRatioOf(context))
                    .round(),
            fit: esSpot ? BoxFit.contain : BoxFit.cover,
            // 1.50 (A7d-18): un asset ausente cae al
            // medallón de icono de siempre, no a la caja
            // rota del Image.
            errorBuilder: (_, __, ___) => sinMarco
                ? Icon(icono,
                    size: compacto ? 24 : 30,
                    color: AppColores.textoSecundario(context))
                : Container(
                    width: compacto ? 48.0 : 72.0,
                    height: compacto ? 48.0 : 72.0,
                    decoration: BoxDecoration(
                      color: AppColores.textoSecundario(context)
                          .withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icono,
                        size: compacto ? 24 : 36,
                        color:
                            AppColores.textoSecundario(context)),
                  )),
      );
    } else if (sinMarco) {
      figura = Icon(icono,
          size: compacto ? 24 : 30,
          color: AppColores.textoSecundario(context));
    } else {
      final diametro = compacto ? 48.0 : 72.0;
      figura = Container(
        width: diametro,
        height: diametro,
        decoration: BoxDecoration(
          color:
              AppColores.textoSecundario(context).withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: Icon(icono,
            size: compacto ? 24 : 36,
            color: AppColores.textoSecundario(context)),
      );
    }
    final columna = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        figura,
        SizedBox(
            height: sinMarco
                ? AppEspacio.md
                : (compacto ? AppEspacio.sm : AppEspacio.lg)),
        Text(titulo,
            style: AppTexto.subtitulo,
            textAlign: TextAlign.center),
        if (subtitulo != null) ...[
          const SizedBox(height: AppEspacio.sm),
          Text(subtitulo!,
              style: AppTexto.secundario.copyWith(
                  color: secundario),
              textAlign: TextAlign.center),
        ],
        if (textoAccion != null &&
            onAccion != null) ...[
          SizedBox(height: compacto ? AppEspacio.md : AppEspacio.lg),
          // 1.50 (B9a-09): la acción de un estado vacío es
          // su ÚNICA salida — va en el botón primario de
          // la casa, no en el secundario.
          BotonPrimario(
              texto: textoAccion!, onPressed: onAccion),
        ],
      ],
    );
    // Sin marco: ni el Center de pantalla completa ni su
    // acolchado xxl — solo el aire de la sección (en
    // compacto, reducido). La sección anfitriona ya trae
    // su propio scroll si lo necesita.
    if (sinMarco) {
      return Padding(
        padding: EdgeInsets.symmetric(
            horizontal: AppEspacio.lg,
            vertical: compacto ? AppEspacio.sm : AppEspacio.md),
        child: columna,
      );
    }
    // 1.39 (GC-11): el acolchado horizontal es el eje de
    // página (lg) — también para el botón de acción, que
    // con xxl nacía inset a 32 dp —; el xxl queda solo
    // en vertical. El marco es el compartido _MarcoElastico
    // (A7d-10).
    return _MarcoElastico(
        compacto: compacto, limites: limites, child: columna);
  }
}

/// v1.2.4: estado de error con explicación y botón Reintentar.
///
/// 1.23 B6: con [claseError] el widget NACE clasificado: la
/// acción visible es la de su clase (ver
/// [configErrorClasificado]) — C1 ofrece «Reintentar», C3
/// «Verificar» (JAMÁS «Reintentar»: repetir la escritura podría
/// duplicarla) y C2/C4 no ofrecen botón aunque haya callback.
/// Sin clase se conserva el comportamiento histórico.
class EstadoError extends StatelessWidget {
  final String titulo;
  final String? detalle;
  final VoidCallback? onReintentar;
  final ClaseError? claseError;

  const EstadoError({
    super.key,
    this.titulo = 'No se pudo cargar',
    this.detalle,
    this.onReintentar,
    this.claseError,
  });

  @override
  Widget build(BuildContext context) {
    final cfg =
        claseError == null ? null : configErrorClasificado(claseError!);
    final esErrorDuro =
        cfg == null || cfg.significado == SignificadoChip.error;
    // La etiqueta sale de la clase, nunca del llamador: sin
    // clase es «Reintentar»; con clase, la suya (null en C2/C4
    // = sin botón, aunque haya callback).
    final etiqueta = onReintentar == null
        ? null
        : (cfg == null ? 'Reintentar' : cfg.etiquetaAccion);
    final iconoAccion = switch (etiqueta) {
      'Verificar' => IconosCasa.verificar,
      'Ver cola' => Icons.list_alt_rounded,
      _ => Icons.refresh_rounded,
    };
    // 1.48 (F2S-07): el error gana el patrón elástico de
    // su hermano EstadoVacio — modo compacto con poca
    // altura y scroll seguro con alto finito: el
    // «Reintentar» ya no puede quedar fuera de pantalla
    // con la letra grande.
    return LayoutBuilder(
      builder: (context, limites) {
        final compacto =
            limites.maxHeight.isFinite && limites.maxHeight < 200;
        final columna = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
                esErrorDuro
                    ? Icons.error_outline_rounded
                    : Icons.warning_amber_rounded,
                size: compacto ? 36 : 48,
                color: esErrorDuro
                    ? AppColores.error
                    : AppColores.alerta),
            const SizedBox(height: AppEspacio.md),
            Text(titulo,
                style: AppTexto.subtitulo, textAlign: TextAlign.center),
            if (detalle != null) ...[
              const SizedBox(height: AppEspacio.sm),
              // 1.36 H-B1 (136-425): el texto del error con
              // el rol de error por brillo de la casa.
              Text(detalle!,
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.errorTexto(context)),
                  textAlign: TextAlign.center),
            ],
            if (etiqueta != null) ...[
              SizedBox(height: compacto ? AppEspacio.md : AppEspacio.lg),
              // 1.50 (B9a-09): la única salida del error
              // (Reintentar/Verificar) es el botón primario
              // — en secundario se leía como una opción más
              // y el estado quedaba sin salida clara.
              BotonPrimario(
                  texto: etiqueta,
                  icono: iconoAccion,
                  onPressed: onReintentar),
            ],
          ],
        );
        // 1.49 (A7d-10): el marco compartido con EstadoVacio.
        return _MarcoElastico(
            compacto: compacto, limites: limites, child: columna);
      },
    );
  }
}

/// 1.23 B6 (H-03 de Argón): error de validación INLINE para
/// formularios dentro de Dialog/BottomSheet. REGLA de la
/// gramática: una validación que nace dentro de un modal se
/// muestra DENTRO del modal con este widget, nunca como
/// SnackBar del Scaffold de fondo (la barra se pinta detrás
/// del velo, choca con el FAB y el usuario no la asocia al
/// campo). El SnackBar queda para el feedback de la pantalla
/// tras cerrar el modal.
class ErrorInline extends StatelessWidget {
  final String mensaje;

  const ErrorInline(this.mensaje, {super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1.36 H-B1 (136-425): error con el rol por brillo.
        Icon(Icons.error_outline_rounded,
            size: 16, color: AppColores.errorTexto(context)),
        const SizedBox(width: AppEspacio.xs),
        Expanded(
          child: Text(
            mensaje,
            // 1.50 (B6b-02): un error que decide un
            // guardado no va en letra de nota al pie
            // (metadato, 12): sube a secundario (13).
            style: AppTexto.secundario.copyWith(
                color: AppColores.errorTexto(context),
                fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// v1.2.4: indicador de carga con texto.
/// 1.36 (136-275/282): CONTRATO — solo DENTRO de
/// componentes (botones, miniaturas, zonas acotadas). La
/// carga PRINCIPAL de una pantalla es esqueleto, nunca
/// este spinner con texto.
class EstadoCargando extends StatelessWidget {
  final String texto;
  const EstadoCargando({super.key, this.texto = 'Cargando…'});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1.50 (B5b-05): spinner en el rol de texto
          // naranja por brillo (era el naranja gráfico
          // crudo, resto tipográfico de F2S-02).
          CircularProgressIndicator(
              color: AppColores.textoNaranja(context)),
          const SizedBox(height: AppEspacio.md),
          Text(texto,
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Campo de texto
// ---------------------------------------------------------------------------
// Kit de formularios (1.30 D3, UI130-14)
// ---------------------------------------------------------------------------

/// Decoración ÚNICA de los campos del kit: la misma piel de
/// [CampoTexto] para que ningún campo nuevo invente la suya.
InputDecoration _decoracionCampo(
  BuildContext context, {
  String? etiqueta,
  String? hint,
  String? errorText,
  String? ayuda,
  IconData? icono,
  String? prefixText,
  String? suffixText,
  Widget? suffixIcon,
}) {
  return InputDecoration(
    labelText: etiqueta,
    hintText: hint,
    errorText: errorText,
    helperText: ayuda,
    prefixIcon: icono != null ? Icon(icono) : null,
    // 1.50 (B5b-15): el icono de prefijo va en el rol
    // secundario declarado (antes heredaba el frente del
    // tema sin decirlo).
    prefixIconColor: AppColores.textoSecundario(context),
    prefixText: prefixText,
    suffixText: suffixText,
    suffixIcon: suffixIcon,
    // 1.50 (B6b-07): el kit declara los estilos de sus
    // textos (antes quedaban al tema, contra B6c-12 en
    // la capa del tema): etiqueta en cuerpo, pista y
    // sufijo en secundario, ayuda y error en metadato.
    labelStyle:
        AppTexto.cuerpo.copyWith(color: AppColores.textoSecundario(context)),
    hintStyle: AppTexto.secundario
        .copyWith(color: AppColores.textoSecundario(context)),
    helperStyle: AppTexto.metadato
        .copyWith(color: AppColores.textoSecundario(context)),
    errorStyle:
        AppTexto.metadato.copyWith(color: AppColores.errorTexto(context)),
    suffixStyle: AppTexto.secundario
        .copyWith(color: AppColores.textoSecundario(context)),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadio.md),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadio.md),
      borderSide: BorderSide(color: AppColores.borde(context)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadio.md),
      // 1.48 (F2S-02): señal de foco con el rol de texto
      // naranja por brillo, como en el tema (H-B1).
      borderSide: BorderSide(
          color: AppColores.textoNaranja(context), width: 2),
    ),
    // 1.36 H-C1 (136-415): el borde de error se DECLARA
    // aquí (color de error del esquema), no se hereda del
    // fallback del tema: enfocado con error se pinta en
    // error con grosor 2, como el foco normal.
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadio.md),
      // 1.50 (B5a-08): 2 px, como el error enfocado y el
      // foco normal (antes 1 px solo en esta vía).
      borderSide: BorderSide(
          color: Theme.of(context).colorScheme.error, width: 2),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadio.md),
      borderSide: BorderSide(
          color: Theme.of(context).colorScheme.error, width: 2),
    ),
    // 1.50 (B5b-15): el campo deshabilitado declara su
    // borde (antes caía al enabledBorder por omisión).
    disabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadio.md),
      borderSide: BorderSide(color: AppColores.borde(context)),
    ),
    filled: true,
    // 1.50 (B5b-15): el kit cierra su raíz con B5a-06 —
    // el campo se HUNDE (superficieHundida), no comparte
    // el rol de la tarjeta (antes superficie(context)).
    fillColor: AppColores.superficieHundida(context),
    contentPadding: const EdgeInsets.symmetric(
        horizontal: AppEspacio.lg, vertical: AppEspacio.md),
  );
}

/// PURO (1.30 D3): parseo de un campo de moneda de la casa.
/// Acepta '.' y ',' como separador decimal (el teclado
/// cubano teclea la coma; [HojaLiquidar] ya parseaba así).
/// null si no es un número finito.
double? parseMoneda(String texto) {
  final t = texto.trim().replaceAll(',', '.');
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  if (v == null || !v.isFinite) return null;
  return v;
}

/// P-GES-06 (1.48, B04-P13): parseo de moneda que entiende
/// los MILES como los escribe y los muestra la casa
/// (fmtMonto pinta «3.000»): un texto con grupos de tres
/// dígitos tras el punto («3.000», «12.500», «1.234.567»)
/// son MILES, no decimales — con el parseo decimal de
/// siempre, teclear el precio de un suplemento como
/// «3.000» guardaba 3 CUP. La coma sigue siendo el decimal
/// («3,50» = 3.5) y un punto que NO forma grupos de tres
/// («3.5», «3000.75») sigue siendo decimal.
double? parseMonedaMiles(String texto) {
  final t = texto.trim();
  if (t.isEmpty) return null;
  if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(t)) {
    return double.tryParse(t.replaceAll('.', ''));
  }
  // 1.50 (A7d-16): forma MIXTA — miles con punto y decimal
  // con coma o punto («3.000,50», «3.000.50» tras la
  // normalización del formateador): los grupos de tres son
  // miles y el grupo final de 1–2 dígitos es el decimal.
  if (RegExp(r'^\d{1,3}(\.\d{3})+[.,]\d{1,2}$').hasMatch(t)) {
    final sep = t.lastIndexOf(',') > t.lastIndexOf('.')
        ? t.lastIndexOf(',')
        : t.lastIndexOf('.');
    final entero = t.substring(0, sep).replaceAll('.', '');
    return double.tryParse('$entero.${t.substring(sep + 1)}');
  }
  return parseMoneda(t);
}

/// Formateador de moneda: dígitos con separador decimal
/// ('.' o ',') y hasta 2 decimales, y — 1.50 (A7d-16) —
/// el patrón de MILES completo que la casa escribe y
/// muestra («3.000», «1.234.567», y el mixto «3.000,50»):
/// antes el tercer dígito tras el punto se rechazaba y
/// «3.000» se quedaba en «3.00» (factor 1000 al leerlo
/// como precio). El valor lo decide [parseMonedaMiles];
/// aquí solo se decide qué tecleo es admisible: grupos de
/// miles de exactamente 3 dígitos y decimales siempre ≤2.
class FormateadorMoneda extends TextInputFormatter {
  const FormateadorMoneda();

  /// ¿Es [texto] un tecleo de moneda admisible (completo o
  /// en curso)? Puro y visible para test.
  static bool esTecleoValido(String texto) {
    if (!RegExp(r'^[0-9.,]+$').hasMatch(texto)) return false;
    // Mixto: miles completos + decimal (coma o punto) de
    // 0–2 dígitos, en curso o cerrado («3.000,», «3.000,5»).
    if (RegExp(r'^\d{1,3}(\.\d{3})+[.,]\d{0,2}$').hasMatch(texto)) {
      return true;
    }
    // Miles en curso o decimal con punto: primer grupo de
    // 1–3 dígitos, grupos intermedios de 3 y grupo final de
    // 1–3 («3.000», «1.234.56» en curso, «3.5»).
    if (RegExp(r'^\d{1,3}(\.\d{3})*\.\d{1,3}$').hasMatch(texto)) {
      return true;
    }
    // Decimal simple: parte entera libre y ≤2 decimales
    // («3000.75», «3,50», «.» en curso).
    if (RegExp(r'^\d*[.,]\d{0,2}$').hasMatch(texto)) return true;
    // Solo dígitos (entero en curso, cualquier longitud).
    return !texto.contains(RegExp(r'[.,]'));
  }

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final texto = newValue.text;
    if (texto.isEmpty) return newValue;
    if (!esTecleoValido(texto)) return oldValue;
    // P-GES-91: la COMA se normaliza a punto EN el
    // controlador — el texto que el campo guarda y enseña
    // es siempre el canónico con punto (antes la coma
    // quedaba en el controlador y cada lector tenía que
    // acordarse de convertirla; quien no lo hacía parseaba
    // otro importe). La sustitución es 1:1 en longitud:
    // la selección no se mueve.
    if (texto.contains(',')) {
      return newValue.copyWith(text: texto.replaceAll(',', '.'));
    }
    return newValue;
  }
}

/// Campo de dinero del sistema: sufijo de moneda (CUP/USD),
/// formato de tecleo de [FormateadorMoneda] y selección
/// total al enfocar (sobreescribir el monto sin borrar).
class CampoMoneda extends StatefulWidget {
  final TextEditingController controller;
  final String? etiqueta;
  final String moneda;
  final IconData? icono;
  final FocusNode? focusNode;
  final void Function(String)? onChanged;
  final void Function(String)? onSubmitted;
  final String? errorText;

  /// 1.36 (136-282): validador de formulario (antes solo
  /// lo aceptaban otros campos del kit).
  final String? Function(String?)? validador;

  /// Icono de estado a la derecha (p. ej. el ✓ de guardado
  /// del Centro de Precios), tras el sufijo de moneda.
  final Widget? sufijo;

  const CampoMoneda({
    super.key,
    required this.controller,
    this.etiqueta,
    this.moneda = 'CUP',
    this.icono,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.errorText,
    this.sufijo,
    this.validador,
  });

  @override
  State<CampoMoneda> createState() => _CampoMonedaState();
}

class _CampoMonedaState extends State<CampoMoneda> {
  late FocusNode _foco;
  late bool _focoPropio;

  @override
  void initState() {
    super.initState();
    _focoPropio = widget.focusNode == null;
    _foco = widget.focusNode ?? FocusNode();
  }

  // 1.49 (A7d-27): si el padre cambia o recrea el
  // FocusNode, el campo adopta el nuevo (y libera el
  // propio anterior): antes los fijaba en initState sin
  // didUpdateWidget y seguía con el nodo viejo, ya
  // liberado por su dueño.
  @override
  void didUpdateWidget(CampoMoneda oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode == widget.focusNode) return;
    if (_focoPropio) _foco.dispose();
    _focoPropio = widget.focusNode == null;
    _foco = widget.focusNode ?? FocusNode();
  }

  // 1.48 (F2S-10): enfocar YA NO selecciona todo el
  // importe — el seleccionar-todo al foco secuestraba el
  // cursor de quien solo quería corregir un dígito.

  @override
  void dispose() {
    if (_focoPropio) _foco.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      focusNode: _foco,
      keyboardType:
          const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: const [FormateadorMoneda()],
      onChanged: widget.onChanged,
      validator: widget.validador,
      onFieldSubmitted: widget.onSubmitted,
      style: AppTexto.cuerpo,
      decoration: _decoracionCampo(context,
        etiqueta: widget.etiqueta,
        errorText: widget.errorText,
        icono: widget.icono,
        suffixText: widget.moneda,
        suffixIcon: widget.sufijo,
      ),
    );
  }
}

/// PURO (1.30 D3): limpieza de dígitos de teléfono al
/// teclear, espejo de la limpieza de `sanitizarTelefono`
/// (negocio.dart) SIN su validación: quita lo que no sea
/// dígito; el internacional pegado (10 dígitos empezando
/// en 53) colapsa a los 8 locales; un número local no
/// admite más de 8. El controlador NUNCA guarda el prefijo:
/// el dato guardado son los 8 dígitos limpios y el +53 es
/// solo el prefijo visual del campo.
/// 1.49 (A7d-06): el regex de «no dígito» de los campos
/// de teléfono de este archivo, compilado UNA vez — la
/// limpieza y los formateadores lo compilaban en cada
/// llamada (y el campo se reconstruye por pulsación).
final _reNoDigito = RegExp(r'[^0-9]');

String limpiarDigitosTelefono(String crudo) {
  final conMas = crudo.trimLeft().startsWith('+');
  var d = crudo.replaceAll(_reNoDigito, '');
  // 1.39 (G14-02): el prefijo 53 solo se recorta con la
  // longitud INTERNACIONAL exacta (10 = 53 + 8 locales).
  // La forma anterior lo quitaba con cualquier longitud
  // >8: un número LOCAL válido de 8 dígitos que empieza
  // por 53 (53xxxxxx) con un noveno dígito tecleado por
  // error perdía su 53 inicial y el campo quedaba con los
  // dígitos de OTRO número. En lo demás, se trunca a los
  // 8 primeros: el local conserva sus dígitos.
  if (d.length == 10 && d.startsWith('53')) d = d.substring(2);
  if (d.length <= 8) return d;
  // 1.44 (números internacionales, fase 1): un número
  // extranjero pegado o tecleado CON su «+» se conserva
  // COMPLETO hasta 15 dígitos (E.164) — truncarlo a 8
  // guardaba el número de otra persona. La señal es el
  // «+»: sin él, una cadena larga sigue siendo un local
  // mal tecleado y conserva la truncación de siempre
  // (la regla 1.36 no se toca).
  if (conMas && !d.startsWith('53')) {
    return d.length > 15 ? d.substring(0, 15) : d;
  }
  return d.substring(0, 8);
}

/// Formateador de teléfono: aplica [limpiarDigitosTelefono]
/// a cada tecleo o pegado.
class FormateadorTelefono extends TextInputFormatter {
  const FormateadorTelefono();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    // 1.48 (F2S-10): sobre un local COMPLETO (8 dígitos)
    // el dígito tecleado se DESCARTA y el número ya
    // escrito se conserva tal cual (oldValue) — la
    // subparte contraria (sustituir el primer dígito)
    // quedó descartada en la adjudicación: teclear de
    // más no reescribe el número de otra persona. Solo
    // aplica a la inserción con el cursor colapsado (un
    // pegado/reemplazo con selección sigue su curso).
    final viejoLimpio = limpiarDigitosTelefono(oldValue.text);
    final digitosNuevos =
        newValue.text.replaceAll(_reNoDigito, '').length;
    final digitosViejos =
        oldValue.text.replaceAll(_reNoDigito, '').length;
    if (viejoLimpio.length == 8 &&
        oldValue.selection.isCollapsed &&
        digitosNuevos > digitosViejos) {
      return oldValue;
    }
    final limpio = limpiarDigitosTelefono(newValue.text);
    if (limpio == newValue.text) return newValue;
    // El cursor no se secuestra al final: se conserva el
    // desplazamiento del tecleo, descontando lo limpiado
    // antes de él y acotado al texto limpio.
    final quitados = newValue.text.length - limpio.length;
    final offset = (newValue.selection.end - quitados)
        .clamp(0, limpio.length);
    return TextEditingValue(
      text: limpio,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

/// Campo de teléfono del sistema: prefijo visual «+53»
/// (nunca entra al controlador) y limpieza de dígitos al
/// teclear con [FormateadorTelefono].
class CampoTelefono extends StatelessWidget {
  final TextEditingController controller;
  final String? etiqueta;
  final IconData? icono;
  final FocusNode? focusNode;
  final void Function(String)? onChanged;
  final String? errorText;

  /// 1.36 (136-282): validador de formulario.
  final String? Function(String?)? validador;
  // 1.35 (CAMPO-2): acción integrada al final del campo
  // (el «Elegir de contactos» del diálogo «Editar
  // cliente» vive DENTRO del campo, no flotando fuera:
  // el campo conserva el ancho completo de los demás).
  final Widget? sufijo;

  const CampoTelefono({
    super.key,
    required this.controller,
    this.etiqueta,
    this.icono,
    this.focusNode,
    this.onChanged,
    this.errorText,
    this.sufijo,
    this.validador,
  });

  @override
  Widget build(BuildContext context) {
    // 1.44 (fase 1): el prefijo visual sigue al
    // contenido — «+53» para el cubano; con un número
    // internacional dentro (más de 8 dígitos tras la
    // limpieza), el prefijo es «+» a secas: pintar
    // «+53 17869255074» enseñaría un número que no es.
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final d = value.text.replaceAll(_reNoDigito, '');
        final esInternacional = d.length > 8;
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.phone,
          inputFormatters: const [FormateadorTelefono()],
          validator: validador,
          onChanged: onChanged,
          style: AppTexto.cuerpo,
          decoration: _decoracionCampo(context,
            etiqueta: etiqueta,
            hint: '58123456',
            errorText: errorText,
            icono: icono,
            prefixText: esInternacional ? '+ ' : '+53 ',
            suffixIcon: sufijo,
          ),
        );
      },
    );
  }
}

/// Campo de cantidad entera: solo dígitos y, si [paso] no
/// es nulo, botones −/+ que suman ese paso sin bajar de
/// [minimo] ni pasar de [maximo].
class CampoCantidad extends StatelessWidget {
  final TextEditingController controller;
  final String? etiqueta;
  final IconData? icono;
  final int? paso;
  final int minimo;
  final int? maximo;
  final void Function(String)? onChanged;
  final String? errorText;

  const CampoCantidad({
    super.key,
    required this.controller,
    this.etiqueta,
    this.icono,
    this.paso,
    this.minimo = 0,
    this.maximo,
    this.onChanged,
    this.errorText,
  });

  void _sumar(int delta) {
    final actual = int.tryParse(controller.text.trim()) ?? minimo;
    var nuevo = actual + delta;
    if (nuevo < minimo) nuevo = minimo;
    final max = maximo;
    if (max != null && nuevo > max) nuevo = max;
    // 1.50 (B10a-07): el stepper confirma con el tacto
    // SOLO si la cantidad se movió — la misma regla del
    // pad (F2S-05): en las cotas el botón ya nace
    // deshabilitado, y un toque sin cambio no suena.
    if (nuevo != actual) Tacto.ligero();
    controller.text = '$nuevo';
    onChanged?.call('$nuevo');
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        // P-GES-91: las cotas mandan TAMBIÉN al teclear —
        // un valor por encima de [maximo] no entra (antes
        // solo los botones −/+ acotaban y el teclado podía
        // dejar una cantidad imposible que el lector
        // descubría tarde).
        if (maximo != null) _FormateadorCotaCantidad(maximo!),
      ],
      onChanged: onChanged,
      style: AppTexto.cuerpo,
      decoration: _decoracionCampo(context,
        etiqueta: etiqueta,
        errorText: errorText,
        icono: icono,
        // 1.48 (F2S-10): en las cotas, el stepper se ve
        // y se anuncia DESHABILITADO (antes el botón
        // respondía y la cantidad no se movía: el tope
        // era invisible).
        suffixIcon: paso == null
            ? null
            : ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, valor, _) {
                  final actual =
                      int.tryParse(valor.text.trim()) ?? minimo;
                  final enMinimo = actual <= minimo;
                  final enMaximo =
                      maximo != null && actual >= maximo!;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.remove_rounded),
                        tooltip: 'Menos',
                        onPressed:
                            enMinimo ? null : () => _sumar(-paso!),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add_rounded),
                        tooltip: 'Más',
                        onPressed:
                            enMaximo ? null : () => _sumar(paso!),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

/// P-GES-91: cota superior de [CampoCantidad] al TECLEAR —
/// rechaza la edición que dejaría un entero mayor que el
/// máximo (la edición vacía o no numérica no es su asunto:
/// ya la filtra digitsOnly).
class _FormateadorCotaCantidad extends TextInputFormatter {
  final int maximo;
  const _FormateadorCotaCantidad(this.maximo);

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.text.isEmpty) return newValue;
    final v = int.tryParse(newValue.text);
    if (v != null && v > maximo) return oldValue;
    return newValue;
  }
}

/// Campo de fecha del sistema: solo lectura (tocar abre el
/// selector del sistema), texto en el formato de la casa
/// dd/mm/aaaa (el de `fmtFecha`) y botón de limpiar cuando
/// hay valor y [limpiable] es true. El controlador es
/// propio y se libera en dispose (regla de la casa).
class CampoFecha extends StatefulWidget {
  final DateTime? valor;
  final ValueChanged<DateTime?> onCambio;
  final String? etiqueta;
  final bool limpiable;
  final DateTime? primera;
  final DateTime? ultima;
  final IconData? icono;

  /// 1.48 (F2S-10): el campo de fecha acepta error,
  /// ayuda y validador, como el resto del kit (antes un
  /// formulario no podía marcar una fecha inválida).
  final String? errorText;
  final String? ayuda;
  final String? Function(String?)? validador;

  const CampoFecha({
    super.key,
    required this.valor,
    required this.onCambio,
    this.etiqueta,
    this.limpiable = true,
    this.primera,
    this.ultima,
    this.icono,
    this.errorText,
    this.ayuda,
    this.validador,
  });

  @override
  State<CampoFecha> createState() => _CampoFechaState();
}

class _CampoFechaState extends State<CampoFecha> {
  final _ctrl = TextEditingController();

  static String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  void initState() {
    super.initState();
    _sincronizar();
  }

  @override
  void didUpdateWidget(CampoFecha oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valor != widget.valor) _sincronizar();
  }

  void _sincronizar() {
    _ctrl.text = widget.valor == null ? '' : _fmt(widget.valor!);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _elegir() async {
    // 1.50 (A7d-24): la fecha inicial se ACOTA a
    // [primera, ultima] — un valor guardado fuera de rango
    // violaba la aserción de showDatePicker y el selector
    // no abría; ahora abre en la frontera.
    final primera = widget.primera ?? DateTime(1930);
    final ultima = widget.ultima ?? DateTime(2100);
    var inicial = widget.valor ?? ahoraHabana();
    if (inicial.isBefore(primera)) inicial = primera;
    if (inicial.isAfter(ultima)) inicial = ultima;
    final f = await showDatePicker(
      context: context,
      initialDate: inicial,
      firstDate: primera,
      lastDate: ultima,
    );
    // 1.49 (A7d-17): tras el await se mira mounted — si
    // el campo salió de pantalla con el selector abierto,
    // el cambio no se entrega a un widget muerto.
    if (!mounted) return;
    if (f != null) widget.onCambio(f);
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _ctrl,
      readOnly: true,
      onTap: _elegir,
      validator: widget.validador,
      style: AppTexto.cuerpo,
      decoration: _decoracionCampo(context,
        etiqueta: widget.etiqueta,
        hint: 'dd/mm/aaaa',
        errorText: widget.errorText,
        ayuda: widget.ayuda,
        icono: widget.icono,
        // 1.48 (F2S-10): el ancho del sufijo es
        // CONSTANTE — el botón de limpiar está siempre
        // presente (deshabilitado sin valor o sin
        // permiso) y el campo no cambia de ancho al
        // aparecer la fecha.
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1.50 (B10a-06): los dos iconos del campo
            // declaran su suelo de 48 y su aire (sm) EN el
            // widget — la adyacencia de dos glifos de 24
            // ya no depende del tap target implícito del
            // framework para leerse como dos blancos.
            IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Limpiar fecha',
              constraints:
                  const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: (widget.limpiable && widget.valor != null)
                  ? () => widget.onCambio(null)
                  : null,
            ),
            const SizedBox(width: AppEspacio.sm),
            IconButton(
              icon: const Icon(Icons.calendar_month_rounded),
              tooltip: 'Elegir fecha',
              constraints:
                  const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _elegir,
            ),
          ],
        ),
      ),
    );
  }
}

/// Opción de un [SelectorIron]: el par (valor, etiqueta) del
/// diseño DIS-05 — la etiqueta es lo que la persona lee; el
/// valor es lo que viaja; la etiqueta NUNCA es el id.
/// [icono]/[colorIcono] son metadato de presentación que
/// algunos sitios ya pintan junto a la etiqueta (el tipo de
/// incidencia con su icono de color): sin ellos, texto plano.
class OpcionSelector<T> {
  final T valor;
  final String etiqueta;
  final IconData? icono;
  final Color? colorIcono;

  const OpcionSelector(this.valor, this.etiqueta,
      {this.icono, this.colorIcono});
}

/// Envoltorio del resultado del panel de selección: distingue
/// «eligió la opción cuyo valor es null» (p. ej. «Todos») de
/// «cerró sin elegir» (el futuro devuelve null a secas).
class _EleccionSelector<T> {
  final T valor;
  const _EleccionSelector(this.valor);
}

/// Panel compartido de los dos sabores de [SelectorIron]:
/// hoja inferior de la casa (el esqueleto [HojaAccion], el de
/// [showHojaIron]) con una fila por opción — radio a la
/// izquierda, la elegida en naranja de marca — y título = la
/// etiqueta del campo. En pantallas anchas (≥600 dp) la misma
/// hoja va centrada en un diálogo. Tocar cualquier fila
/// cierra y devuelve su valor (como el menú del SDK, que
/// también dispara al re-elegir la opción actual); cerrar con
/// la X o tocando fuera devuelve null = sin cambio. La hoja
/// sube con el teclado (relleno inferior = `viewInsets`, ver
/// la llamada) y la lista se desplaza si no cabe.
Future<_EleccionSelector<T>?> _elegirOpcionSelector<T>(
  BuildContext context, {
  required String? titulo,
  required T? valorActual,
  required List<OpcionSelector<T>> opciones,
}) {
  Widget filas() {
    // 1.50 (B9a-08): sin opciones, la hoja no abre vacía
    // con solo el título y la X — dice que no hay nada
    // que elegir (regla de estados visibles de la casa).
    if (opciones.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppEspacio.md),
        child: Text('Sin opciones disponibles',
            style: AppTexto.secundario),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final op in opciones)
          Builder(builder: (ctxFila) {
            final elegida = op.valor == valorActual;
            // 1.50 (B5b-12): la fila ELEGIDA se distingue
            // por la fila entera — fondo del tinte de
            // selección y borde, como TarjetaDecision —
            // no solo por el radio de 22 px.
            return Container(
              decoration: elegida
                  ? BoxDecoration(
                      color: AppColores.naranja.withValues(
                          alpha: AppOpacidad.seleccion),
                      borderRadius:
                          BorderRadius.circular(AppRadio.md),
                      border: Border.all(
                          color: AppColores.naranja.withValues(
                              alpha: AppOpacidad.bordeTinte)),
                    )
                  : null,
              // Material propio transparente: la tinta
              // del ListTile no puede caer tras la caja
              // decorada de la fila elegida.
              child: Material(
                type: MaterialType.transparency,
                child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                elegida
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                // 1.50 (B5b-05): el radio elegido, en el
                // rol de texto naranja por brillo.
                color: elegida
                    ? AppColores.textoNaranja(ctxFila)
                    : AppColores.textoSecundario(ctxFila),
              ),
              title: Row(
                children: [
                  if (op.icono != null) ...[
                    Icon(op.icono, size: 18, color: op.colorIcono),
                    const SizedBox(width: AppEspacio.sm),
                  ],
                  Expanded(
                    child: Text(op.etiqueta,
                        style: AppTexto.cuerpo.copyWith(
                            fontWeight: elegida
                                ? FontWeight.w700
                                : FontWeight.w400)),
                  ),
                ],
              ),
              onTap: () => Navigator.of(ctxFila)
                  .pop(_EleccionSelector<T>(op.valor)),
              ),
              ),
            );
          }),
      ],
    );
  }

  if (MediaQuery.of(context).size.width >= 600) {
    return showDialog<_EleccionSelector<T>>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.xl)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: HojaAccion(
            titulo: titulo ?? 'Seleccionar',
            cuerpo: filas(),
          ),
        ),
      ),
    );
  }
  // La hoja va envuelta en el relleno del teclado: con el
  // teclado abierto (un formulario donde el selector es el
  // campo inferior), la hoja entera queda SOBRE el teclado,
  // no bajo él (punto de prueba DIS-05 del Y2). Sin teclado
  // el relleno es 0 y la hoja es la de showHojaIron tal cual.
  return showModalBottomSheet<_EleccionSelector<T>>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: HojaAccion(
        titulo: titulo ?? 'Seleccionar',
        cuerpo: filas(),
      ),
    ),
  );
}

/// El campo cerrado que comparten los dos sabores de
/// [SelectorIron]: la piel ÚNICA del kit ([_decoracionCampo])
/// con el chevron de marca (`expand_more_rounded`, el de los
/// plegables de la casa) y la etiqueta de la opción vigente —
/// o la pista si no hay selección. El objetivo táctil es el
/// del campo de la casa (≥48 dp con el relleno del kit).
class _CampoSelectorCerrado extends StatefulWidget {
  final String? etiqueta;
  final String? pista;
  final String? textoAyuda;
  final IconData? icono;
  final String? textoSeleccion;
  final IconData? iconoSeleccion;
  final Color? colorIconoSeleccion;
  final String? errorText;
  final bool habilitado;
  final Future<void> Function()? alTocar;

  const _CampoSelectorCerrado({
    required this.etiqueta,
    required this.pista,
    required this.textoAyuda,
    required this.icono,
    required this.textoSeleccion,
    required this.iconoSeleccion,
    required this.colorIconoSeleccion,
    required this.errorText,
    required this.habilitado,
    required this.alTocar,
  });

  @override
  State<_CampoSelectorCerrado> createState() =>
      _CampoSelectorCerradoState();
}

class _CampoSelectorCerradoState
    extends State<_CampoSelectorCerrado> {
  final _foco = FocusNode();

  /// 1.36 H-B1 (136-429): el panel está abierto — el
  /// chevron gira mientras lo está.
  bool _abierto = false;

  @override
  void initState() {
    super.initState();
    _foco.addListener(_alCambiarFoco);
  }

  void _alCambiarFoco() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _foco.removeListener(_alCambiarFoco);
    _foco.dispose();
    super.dispose();
  }

  Future<void> _abrir() async {
    final alTocar = widget.alTocar;
    if (alTocar == null) return;
    _foco.requestFocus();
    setState(() => _abierto = true);
    try {
      await alTocar();
    } finally {
      if (mounted) {
        setState(() => _abierto = false);
        _foco.unfocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final decoracion = _decoracionCampo(
      context,
      etiqueta: widget.etiqueta,
      hint: widget.pista,
      errorText: widget.errorText,
      ayuda: widget.textoAyuda,
      icono: widget.icono,
      // 136-429: chevron ANIMADO (media vuelta al abrir) y
      // en naranja de marca mientras el campo tiene el foco
      // o el panel está abierto — el foco se refleja.
      suffixIcon: AnimatedRotation(
        turns: _abierto ? 0.5 : 0,
        duration: AppMovimiento.corta,
        child: Icon(Icons.expand_more_rounded,
            color: (_foco.hasFocus || _abierto)
                ? AppColores.textoNaranja(context)
                : AppColores.textoSecundario(context)),
      ),
    ).copyWith(enabled: widget.habilitado);
    // 1.48 (F2S-12): el selector cerrado ANUNCIA su
    // estado de expansión al lector de pantalla.
    return Semantics(
      button: true,
      expanded: _abierto,
      child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.habilitado ? _abrir : null,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: Focus(
          focusNode: _foco,
          child: InputDecorator(
            decoration: decoracion,
            isEmpty: widget.textoSeleccion == null,
            isFocused: _foco.hasFocus,
            child: Row(
              children: [
                if (widget.iconoSeleccion != null) ...[
                  Icon(widget.iconoSeleccion,
                      size: 18, color: widget.colorIconoSeleccion),
                  const SizedBox(width: AppEspacio.sm),
                ],
                Expanded(
                  // 1.36 (136-307/317): el valor ELEGIDO es
                  // dato de decisión: no se elide; el campo
                  // crece a 2 líneas a letra grande.
                  child: Text(
                    widget.textoSeleccion ?? '',
                    style: widget.habilitado
                        ? AppTexto.cuerpo
                        : AppTexto.cuerpo.copyWith(
                            color:
                                AppColores.textoSecundario(context)),
                    maxLines: 2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Selector de la casa (1.35 DIS-05): sustituye a los
/// `DropdownButton` crudos del SDK, cuyo panel desplegado no
/// admite radio, sombra ni animación de tema (Y2 DIS-05). El
/// campo cerrado es el campo de la casa; el panel es la hoja
/// de la casa con radios (ver [_elegirOpcionSelector]).
///
/// Contrato (diseño §2.2): [valor] inicial obligatorio y
/// explícito — preselecciona EXACTAMENTE lo que preseleccionaba
/// el campo sustituido —; [opciones] son pares valor/etiqueta
/// (la etiqueta nunca es el id); [alCambiar] en null = campo
/// deshabilitado, como en el SDK. Un [valor] no nulo fuera de
/// [opciones] es un estado EXPLÍCITO (P-GES-91): el campo no
/// enseña ninguna opción como elegida y lo dice bajo el
/// campo — nunca la primera opción fingida (el SDK revienta;
/// aquí tampoco se afirma lo que no es).
/// Un [valor] null con tipo nullable es «sin selección» y
/// enseña la [pista], como hoy.
/// 1.49 (A7d-11): la resolución de la opción seleccionada
/// vive una sola vez — SelectorIron la tenía en un getter
/// y SelectorIronForm la repetía con un bucle inline en
/// su builder.
OpcionSelector<T>? opcionSeleccionada<T>(
    List<OpcionSelector<T>> opciones, T? valor) {
  for (final op in opciones) {
    if (op.valor == valor) return op;
  }
  return null;
}

class SelectorIron<T> extends StatelessWidget {
  final T valor;
  final List<OpcionSelector<T>> opciones;
  // Como en el SDK (`DropdownButton.onChanged`), el valor
  // entregado es T?: el contrato de llamada no cambia en
  // ningún sitio migrado (sus `??` de guarda siguen vivos).
  final ValueChanged<T?>? alCambiar;
  final String? etiqueta;
  final String? pista;
  final String? textoAyuda;
  final IconData? icono;
  final String? tituloPanel;

  /// 1.36 (136-282): el selector simple ya puede pintar
  /// error (antes errorText iba fijo a null; solo el sabor
  /// de formulario lo pintaba).
  final String? errorText;

  const SelectorIron({
    super.key,
    required this.valor,
    required this.opciones,
    required this.alCambiar,
    this.etiqueta,
    this.pista,
    this.textoAyuda,
    this.icono,
    this.tituloPanel,
    this.errorText,
  });

  OpcionSelector<T>? get _seleccionada =>
      opcionSeleccionada(opciones, valor);

  /// P-GES-91: el valor NO está entre las opciones — un
  /// estado EXPLÍCITO, nunca «la primera opción como si
  /// estuviera elegida» (antes el release enseñaba la
  /// primera opción y el campo afirmaba una elección que
  /// nadie hizo).
  bool get _fueraDeLista => valor != null && _seleccionada == null;

  String? get _textoSeleccion {
    // Sin selección CON pista: manda la pista (así enseñaban
    // su «Todos…» los filtros del SDK con hint: el hint gana
    // al rótulo de la opción de valor null, que sigue
    // existiendo en el panel para poder reelegirla).
    if (valor == null && pista != null) return null;
    final sel = _seleccionada;
    if (sel != null) return sel.etiqueta;
    // Sin selección o fuera de lista: sin texto de selección
    // (manda la pista y, si está fuera de lista, el error
    // explícito de abajo). Nunca la primera opción.
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final sel = _seleccionada;
    final texto = _textoSeleccion;
    final alCambiar = this.alCambiar;
    return _CampoSelectorCerrado(
      etiqueta: etiqueta,
      pista: pista,
      textoAyuda: textoAyuda,
      icono: icono,
      textoSeleccion: texto,
      iconoSeleccion: texto == null ? null : sel?.icono,
      colorIconoSeleccion: texto == null ? null : sel?.colorIcono,
      // P-GES-91: fuera de lista se DICE bajo el campo.
      errorText: errorText ??
          (_fueraDeLista
              ? 'El valor guardado ya no está entre las opciones'
              : null),
      habilitado: alCambiar != null,
      alTocar: alCambiar == null
          ? null
          : () async {
              final eleccion = await _elegirOpcionSelector<T>(
                context,
                titulo: tituloPanel ?? etiqueta,
                valorActual: valor,
                opciones: opciones,
              );
              if (eleccion != null) alCambiar(eleccion.valor);
            },
    );
  }
}

/// El sabor de formulario de [SelectorIron]: ES un
/// `FormField<T>` — conserva validación, `onSaved`, marco y
/// texto de error del contrato que hoy dan los
/// `DropdownButtonFormField` (los 29 sitios de formulario no
/// pueden perderlo: diseño DIS-05 §2.2). Comparte campo
/// cerrado y panel con [SelectorIron], y la misma semántica
/// de valor: [valorInicial] explícito, null = sin selección,
/// fuera de la lista = estado explícito con error bajo el
/// campo (P-GES-91), nunca una opción fingida ni un crash.
class SelectorIronForm<T> extends FormField<T> {
  /// El valor que manda el padre en ESTA construcción. Se
  /// guarda como campo (además de pasar a `initialValue`)
  /// porque el estado lo compara entre construcciones: ver
  /// [_SelectorIronFormState.didUpdateWidget].
  final T? valorInicial;

  SelectorIronForm({
    super.key,
    required this.valorInicial,
    required List<OpcionSelector<T>> opciones,
    required ValueChanged<T?>? alCambiar,
    String? etiqueta,
    String? pista,
    String? textoAyuda,
    IconData? icono,
    String? tituloPanel,
    bool habilitado = true,
    FormFieldValidator<T>? validador,
    FormFieldSetter<T>? alGuardar,
    super.autovalidateMode,
  }) : super(
          initialValue: valorInicial,
          enabled: habilitado,
          validator: validador,
          onSaved: alGuardar,
          builder: (estado) {
            final valorActual = estado.value;
            // 1.49 (A7d-11): por la resolución compartida.
            final seleccionada =
                opcionSeleccionada(opciones, valorActual);
            String? texto = seleccionada?.etiqueta;
            // P-GES-91: valor fuera de la lista = estado
            // explícito (sin texto de selección + error bajo
            // el campo), nunca la primera opción fingida.
            final fueraDeLista =
                valorActual != null && seleccionada == null;
            // Sin selección CON pista: manda la pista, como
            // en el sabor simple (la opción de valor null
            // sigue en el panel).
            if (valorActual == null && pista != null) texto = null;
            final activo = habilitado && alCambiar != null;
            return _CampoSelectorCerrado(
              etiqueta: etiqueta,
              pista: pista,
              textoAyuda: textoAyuda,
              icono: icono,
              textoSeleccion: texto,
              iconoSeleccion: texto == null ? null : seleccionada?.icono,
              colorIconoSeleccion:
                  texto == null ? null : seleccionada?.colorIcono,
              errorText: estado.errorText ??
                  (fueraDeLista
                      ? 'El valor guardado ya no está entre las opciones'
                      : null),
              habilitado: activo,
              alTocar: !activo
                  ? null
                  : () async {
                      final eleccion = await _elegirOpcionSelector<T>(
                        estado.context,
                        titulo: tituloPanel ?? etiqueta,
                        valorActual: valorActual,
                        opciones: opciones,
                      );
                      // 1.49 (A7d-17): el estado del campo
                      // puede haber muerto durante la
                      // espera del panel: didChange solo
                      // con el campo vivo.
                      if (eleccion != null && estado.mounted) {
                        estado.didChange(eleccion.valor);
                        alCambiar(eleccion.valor);
                      }
                    },
            );
          },
        );

  @override
  FormFieldState<T> createState() => _SelectorIronFormState<T>();
}

/// Estado de [SelectorIronForm]: reproduce la semántica viva
/// del `DropdownButtonFormField` del SDK — cuando el padre
/// reconstruye con otro [SelectorIronForm.valorInicial] (p.
/// ej. la lista de opciones termina de cargar y el valor
/// preseleccionado pasa de null al valor real: el campo
/// Equipo de la Guía al abrir una ficha), el campo SIGUE al
/// nuevo valor en vez de quedarse con el inicial de la
/// primera construcción. Sin esto, ese campo nacía vacío y
/// se quedaba vacío (contraste medido contra la base
/// `b9ae47a`: con el widget del SDK enseña el valor en cuanto
/// la lista llega).
class _SelectorIronFormState<T> extends FormFieldState<T> {
  @override
  SelectorIronForm<T> get widget =>
      super.widget as SelectorIronForm<T>;

  @override
  void didUpdateWidget(SelectorIronForm<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valorInicial != widget.valorInicial) {
      setValue(widget.valorInicial);
    }
  }
}

/// Sección de un [FormularioIron]: encabezado con icono y
/// título y sus campos separados por el espacio del sistema.
class SeccionFormulario extends StatelessWidget {
  final String titulo;
  final IconData? icono;
  final List<Widget> campos;

  const SeccionFormulario({
    super.key,
    required this.titulo,
    this.icono,
    required this.campos,
  });

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2S-12): la sección de formulario habla el
    // MISMO lenguaje que EncabezadoSeccion — el rol
    // cabeceraSeccion y su ritmo (la cabecera respira
    // sm antes de su contenido) — con su icono propio;
    // ya no es una tercera cabecera con rol etiqueta.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (icono != null) ...[
              Icon(icono,
                  size: 18, color: AppColores.textoNaranja(context)),
              const SizedBox(width: AppEspacio.xs),
            ],
            Expanded(
              child: Text(titulo, style: AppTexto.cabeceraSeccion),
            ),
          ],
        ),
        const SizedBox(height: AppEspacio.sm),
        for (var i = 0; i < campos.length; i++) ...[
          if (i > 0) const SizedBox(height: AppEspacio.md),
          campos[i],
        ],
      ],
    );
  }
}

/// Andamio de formulario de pantalla completa (patrón de
/// Inscribir): secciones desplazables y, fijos abajo, el
/// resumen de errores EN LÍNEA (nunca un SnackBar tras el
/// velo), un resumen opcional y la CTA — segura con el
/// teclado abierto porque el cuerpo sigue desplazable y la
/// barra sube con SafeArea.
class FormularioIron extends StatelessWidget {
  final List<Widget> secciones;
  final List<String> errores;
  final String textoCta;
  final VoidCallback? onCta;
  final bool cargandoCta;
  final IconData? iconoCta;
  final Widget? resumen;

  const FormularioIron({
    super.key,
    required this.secciones,
    this.errores = const [],
    required this.textoCta,
    required this.onCta,
    this.cargandoCta = false,
    this.iconoCta,
    this.resumen,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppEspacio.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < secciones.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppEspacio.lg),
                  secciones[i],
                ],
              ],
            ),
          ),
        ),
        // 1.50 (B5b-13): el pie del formulario es el MISMO
        // pie que BarraAccionFija — superficie del tema y
        // borde superior (antes un SafeArea desnudo, sin
        // superficie ni borde: dos pies compitiendo).
        Container(
          decoration: BoxDecoration(
            color: AppColores.superficie(context),
            border: Border(
              top: BorderSide(color: AppColores.borde(context)),
            ),
          ),
          child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1.48 (F2S-12): la lista de errores va
                // COMPLETA, sin scroll anidado invisible
                // (el acotado a 96 dp escondía errores que
                // el usuario no podía ver ni contar); el
                // cuerpo del formulario ya vive en su
                // propio scroll y la barra inferior cede
                // su alto real.
                if (errores.isNotEmpty)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment:
                        CrossAxisAlignment.stretch,
                    children: [
                      // P-GES-91: los errores van CONTADOS
                      // antes de la lista — el usuario sabe
                      // cuántos quedan por corregir sin
                      // contar líneas, y el primero de la
                      // lista es el primero por corregir.
                      Text(
                        errores.length == 1
                            ? 'Hay 1 error por corregir:'
                            : 'Hay ${errores.length} errores por corregir:',
                        style: AppTexto.etiqueta.copyWith(
                            color:
                                AppColores.errorTexto(context),
                            fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: AppEspacio.xs),
                      for (final e in errores) ...[
                        ErrorInline(e),
                        const SizedBox(
                            height: AppEspacio.xs),
                      ],
                    ],
                  ),
                if (resumen != null) ...[
                  resumen!,
                  const SizedBox(height: AppEspacio.sm),
                ],
                BotonPrimario(
                  texto: textoCta,
                  icono: iconoCta,
                  cargando: cargandoCta,
                  onPressed: onCta,
                ),
              ],
            ),
          ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

/// Campo de texto con el estilo del sistema.
class CampoTexto extends StatefulWidget {
  final TextEditingController? controller;
  final String? etiqueta;
  final String? hint;
  final IconData? icono;
  final bool obscure;
  final TextInputType? teclado;
  final String? Function(String?)? validador;
  final void Function(String)? onChanged;
  final int? maxLineas;
  // 1.25 T19: error visible bajo el campo y nodo de foco
  // (validación en vivo que señala el campo culpable).
  final String? errorText;
  final FocusNode? focusNode;
  // 1.35 (CAMPO-2): formateadores de entrada opcionales
  // (el carnet del diálogo «Editar cliente» los necesita
  // para conservar su digitsOnly al pasar al campo de la
  // casa; sin ellos el campo se comporta como siempre).
  final List<TextInputFormatter>? formateadores;
  // 1.36 H-B2 (136-579): acción del teclado y envío, para los
  // buscadores de la casa (search/done sin que cada pantalla
  // monte su propio campo).
  final TextInputAction? accionTexto;
  final void Function(String)? onSubmitted;
  // 1.36 H-B3 (136-843): tope de caracteres opcional (el
  // PIN de Ajustes lo necesita para migrar a CampoTexto
  // sin perder su tope de 4 dígitos).
  final int? maxLength;
  // 1.39 (G4-02): campo de solo lectura (el stock al editar
  // un suplemento se MUESTRA pero no se toca: los cambios de
  // inventario van por «Ajustar stock», con motivo).
  final bool soloLectura;

  const CampoTexto({
    super.key,
    this.controller,
    this.etiqueta,
    this.hint,
    this.icono,
    this.obscure = false,
    this.teclado,
    this.validador,
    this.onChanged,
    this.maxLineas = 1,
    this.errorText,
    this.focusNode,
    this.formateadores,
    this.accionTexto,
    this.onSubmitted,
    this.maxLength,
    this.soloLectura = false,
  });

  @override
  State<CampoTexto> createState() => _CampoTextoState();
}

/// 1.36 H-B1 (136-416): con [CampoTexto.obscure] el campo
/// lleva el ojo de mostrar/ocultar — el estado vive aquí.
class _CampoTextoState extends State<CampoTexto> {
  late bool _oculto = widget.obscure;

  @override
  void didUpdateWidget(CampoTexto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.obscure != widget.obscure) _oculto = widget.obscure;
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      readOnly: widget.soloLectura,
      obscureText: widget.obscure && _oculto,
      keyboardType: widget.teclado,
      inputFormatters: widget.formateadores,
      validator: widget.validador,
      onChanged: widget.onChanged,
      textInputAction: widget.accionTexto,
      onFieldSubmitted: widget.onSubmitted,
      maxLines: widget.maxLineas,
      maxLength: widget.maxLength,
      // 1.50 (B5b-15): el texto de solo lectura baja al
      // rol secundario (F2S-07 ya hundía su relleno; el
      // texto quedaba en el rol pleno).
      style: widget.soloLectura
          ? AppTexto.cuerpo
              .copyWith(color: AppColores.textoSecundario(context))
          : AppTexto.cuerpo,
      // 1.36 (136-279): la decoración ÚNICA del kit — antes
      // CampoTexto duplicaba la receta literal a literal.
      // 1.48 (F2S-07, nota DIS-06-07): «no editable» se
      // dice de UNA manera en el kit — el campo de solo
      // lectura se hunde (superficie hundida), como el
      // selector deshabilitado atenúa su valor.
      decoration: _decoracionCampo(context,
          etiqueta: widget.etiqueta,
          hint: widget.hint,
          errorText: widget.errorText,
          icono: widget.icono,
          suffixIcon: widget.obscure
              ? IconButton(
                  icon: Icon(_oculto
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded),
                  tooltip: _oculto ? 'Mostrar' : 'Ocultar',
                  // 1.50 (B10a-08): el ojo declara su suelo
                  // de 48 EN el widget (el tooltip ya
                  // existía); su blanco ya no depende del
                  // tap target implícito del framework —
                  // es el campo al que migra el PIN de
                  // Ajustes, donde un toque errado cuesta.
                  constraints: const BoxConstraints(
                      minWidth: 48, minHeight: 48),
                  onPressed: () => setState(() => _oculto = !_oculto),
                )
              : null).copyWith(
          fillColor: widget.soloLectura
              ? AppColores.superficieHundida(context)
              : null),
    );
  }
}

/// v1.5.0 (Bloque G, decisión de Jc): aviso de que los dígitos del
/// carnet no forman una fecha AAMMDD real («122303» = mes 23: día y
/// mes invertidos al teclear). Es SOLO un aviso en el momento: no
/// bloquea el guardado ni exige longitud alguna. La condición la
/// decide `carnetFechaInvalida` (negocio.dart), única fuente.
/// Q5 (cola 1.20): aviso de que el carnet parece un teléfono
/// (mismo lenguaje visual que [AvisoFechaCarnet]; no bloquea).
/// 1.49 (A7d-13): el aviso de carnet (icono de alerta +
/// texto en alertaTexto) vive una sola vez — las dos
/// clases públicas solo difieren en el texto.
class _AvisoCarnet extends StatelessWidget {
  final String texto;
  const _AvisoCarnet(this.texto);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded,
              size: 16, color: AppColores.alertaTexto(context)),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              texto,
              // 1.36 H-C1 (136-414): el texto de alerta se
              // resuelve por tema (alertaTexto), no con el
              // tono oscuro fijo en ambos.
              // 1.50 (B6b-02): el aviso de carnet decide
              // un guardado: sube de metadato a secundario.
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alertaTexto(context)),
            ),
          ),
        ],
      ),
    );
  }
}

class AvisoCarnetTelefono extends StatelessWidget {
  const AvisoCarnetTelefono({super.key});

  @override
  Widget build(BuildContext context) {
    return const _AvisoCarnet(
        'Esto parece un número de teléfono, no un '
        'carnet. Revísalo: del carnet solo hacen falta '
        'los 6 dígitos de la fecha de nacimiento. '
        'Puedes guardar igual.');
  }
}

class AvisoFechaCarnet extends StatelessWidget {
  const AvisoFechaCarnet({super.key});

  @override
  Widget build(BuildContext context) {
    return const _AvisoCarnet(
        'Esa fecha no existe, revísala: el día y el mes '
        'pueden estar invertidos. Puedes guardar igual.');
  }
}

// ---------------------------------------------------------------------------
// Encabezado de sección (título + acción opcional "ver todo")
// ---------------------------------------------------------------------------

/// Franja de resumen de una línea del patrón de lista de
/// trabajo (1.30 D6, UI130-20): el total a la izquierda y
/// la frescura a la derecha, en registro de metadato —
/// sustituye a los héroes que repetían el total en grande.
/// Los conteos por estado viven en los chips de filtro,
/// no aquí.
class FranjaResumenLista extends StatelessWidget {
  final String principal;
  final String? secundario;

  const FranjaResumenLista(
      {super.key, required this.principal, this.secundario});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
          AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
      child: Row(
        children: [
          Expanded(
            // 1.48 (F2S-12): la franja es de UNA línea de
            // verdad — el principal también elide.
            child: Text(principal,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTexto.etiqueta
                    .copyWith(fontWeight: FontWeight.w700)),
          ),
          // 1.50 (B6b-05): aire declarado entre el
          // principal y el secundario (antes pegados).
          if (secundario != null) ...[
            const SizedBox(width: AppEspacio.sm),
            Flexible(
              child: Text(secundario!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context))),
            ),
          ],
        ],
      ),
    );
  }
}

/// Variante del [EncabezadoSeccion] (1.30 D6, UI130-10):
/// un solo encabezado para toda la app; lo que cambia es
/// quién pone el acolchado horizontal y el registro
/// tipográfico.
enum VarianteEncabezado {
  /// Dentro de un contenedor que ya acolcha (ListView con
  /// padding): sin acolchado horizontal propio — el
  /// titular nace alineado con sus tarjetas.
  seccion,

  /// Vive fuera de un contenedor acolchado: trae su lg.
  pagina,

  /// El registro del Panel: mayúsculas (etiqueta w800 con
  /// tracking), metadato a la derecha y variante de aviso
  /// en naranja. Absorbe el `_tituloSeccion` privado que
  /// vivía en admin.dart.
  panel,
}

class EncabezadoSeccion extends StatelessWidget {
  final String titulo;
  final VarianteEncabezado variante;
  final String? accionTexto;
  final VoidCallback? onAccion;
  final IconData? accionIcono;
  final String? accionTooltip;

  /// Solo variante panel: metadato alineado a la derecha.
  final String? derecha;

  /// Solo variante panel: registro de aviso (icono de
  /// advertencia + título en naranja), el «NECESITA TU
  /// ATENCIÓN» del Panel.
  final bool aviso;

  const EncabezadoSeccion(
      {super.key,
      required this.titulo,
      this.variante = VarianteEncabezado.seccion,
      this.accionTexto,
      this.onAccion,
      this.accionIcono,
      this.accionTooltip,
      this.derecha,
      this.aviso = false});

  @override
  Widget build(BuildContext context) {
    // Ritmo único (UI130-10): 24 dp antes / 8 dp después
    // en las tres variantes. El acolchado horizontal lo
    // pone el contenedor, salvo la variante de página
    // (lg) y la de panel (xs, el aire histórico de admin).
    final horizontal = switch (variante) {
      VarianteEncabezado.seccion => 0.0,
      VarianteEncabezado.pagina => AppEspacio.lg,
      VarianteEncabezado.panel => AppEspacio.xs,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(
          horizontal, AppEspacio.xl, horizontal, AppEspacio.sm),
      child: variante == VarianteEncabezado.panel
          ? _filaPanel(context)
          : _filaSeccion(context),
    );
  }

  Widget _filaSeccion(BuildContext context) {
    return Row(
      children: [
        Expanded(
          // 1.36 (136-305/313): la cabecera de sección es
          // un rol propio (15 negrita con tracking), no el
          // subtitulo genérico.
          child: Text(titulo, style: AppTexto.cabeceraSeccion),
        ),
        if (accionTexto != null && onAccion != null)
          TextButton(
            onPressed: onAccion,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.sm),
              // 1.48 (F2S-06): suelo de 48 también en la
              // acción de sección.
              minimumSize: const Size(48, 48),
            ),
            child: Text(accionTexto!,
                style: AppTexto.etiqueta.copyWith(
                    // 1.48 (F2S-02): texto pequeño con su
                    // rol *Texto por brillo, no naranja crudo.
                    color: AppColores.textoNaranja(context))),
          )
        // 1.48 (F2S-12): la acción de sección tiene UNA
        // sola presentación — si hay texto e icono, manda
        // el texto; antes se pintaban los dos botones.
        else if (accionIcono != null && onAccion != null)
          IconButton(
            tooltip: accionTooltip,
            iconSize: 20,
            padding: const EdgeInsets.all(AppEspacio.md),
            // 1.48 (F2S-06): 48×48, el suelo de la casa.
            constraints: const BoxConstraints(
                minWidth: 48, minHeight: 48),
            // 1.36 H-B1 (136-417): token de la casa, no grey.
            color: AppColores.textoSecundario(context),
            icon: Icon(accionIcono),
            onPressed: onAccion,
          ),
      ],
    );
  }

  Widget _filaPanel(BuildContext context) {
    return Row(
      children: [
        if (aviso) ...[
          Icon(Icons.warning_amber_rounded,
              size: 15, color: AppColores.textoNaranja(context)),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            titulo,
            // 1.36 (136-306/313): el tracking 1.6 vive en
            // el rol cabeceraPanel, no en sobrescrituras.
            // 1.48 (F2S-02): el título de aviso va con el
            // rol de texto por brillo, no naranja crudo.
            style: AppTexto.cabeceraPanel.copyWith(
              color: aviso
                  ? AppColores.textoNaranja(context)
                  : AppColores.textoSecundario(context),
            ),
          ),
        ),
        // 1.50 (B6b-05): el mismo aire declarado entre
        // título y derecha que en la franja de resumen.
        if (derecha != null) ...[
          const SizedBox(width: AppEspacio.sm),
          // 1.48 (F2S-12): el metadato de la derecha cede
          // con elipsis — antes empujaba el título fuera
          // de la fila.
          Flexible(
            child: Text(derecha!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: AppTexto.metadato.copyWith(
                    color: AppColores.textoSecundario(context))),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Chip de estado (reemplaza chips armados a mano con fondos fijos)
// ---------------------------------------------------------------------------

/// Vocabulario semántico único (V6 1.20): un significado = un color,
/// en ambos brillos. Los llamadores ya no eligen el color a mano:
/// usan [ChipEstado.semantico] y el color lo decide el significado.
/// Regla V6: estado → chip; cantidad → [ContadorBadge], nunca chip.
enum SignificadoChip { exito, info, alerta, error, neutral, agotado }

/// Color de texto/borde del chip para un significado y un brillo.
/// En claro se usan las variantes oscuras (legibles sobre fondo
/// tintado); en oscuro, las variantes claras.
/// 1.36 (136-269): la tabla vive en [AppColores.chipTexto]
/// (papeles de chip del sistema); esta función queda como
/// el adaptador por la enum de la casa. Sin literales.
Color colorSignificadoChip(SignificadoChip s, bool oscuro) =>
    AppColores.chipTexto(s.index, oscuro);

/// 1.50 (B5a-09): el color de RELLENO del chip para un
/// significado — el adaptador por la enum de
/// [AppColores.chipRelleno]. Texto/borde salen de
/// [colorSignificadoChip]; el fondo, de aquí.
Color colorRellenoSignificadoChip(SignificadoChip s, bool oscuro) =>
    AppColores.chipRelleno(s.index, oscuro);

/// Chip de estado (V6, Argón 1.20): acepta color directo o significado.
/// Como constructor nombrado real (const), devuelve [ChipEstado] de
/// verdad: se puede tipar `List<ChipEstado>`, usar en `const` y buscar
/// por key con `tester.widget<ChipEstado>` sin el agujero que dejaba
/// el método estático con `_ChipSemantico` privado (eliminado).
class ChipEstado extends StatelessWidget {
  final String texto;
  final Color? color;
  final SignificadoChip? significado;
  final IconData? icono;
  /// 1.36 (136-283): el constructor PRINCIPAL es el
  /// CERRADO (por significado): la vía fácil es la del
  /// sistema. El color libre queda como escape con nombre.
  const ChipEstado(
      {super.key,
      required this.texto,
      required SignificadoChip this.significado,
      this.icono})
      : color = null;

  /// Escape con nombre para un color fuera del
  /// vocabulario de significados (categorías, no estados).
  const ChipEstado.libre(
      {super.key,
      required this.texto,
      required Color this.color,
      this.icono})
      : significado = null;

  /// Chip por significado: el color lo decide [significado] según el
  /// brillo al construir. `icono` opcional; si no se pasa, sin icono.
  const ChipEstado.semantico({
    super.key,
    required this.texto,
    required SignificadoChip this.significado,
    this.icono,
  }) : color = null;

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final c = color ?? colorSignificadoChip(significado!, oscuro);
    // 1.50 (B5a-09): el FONDO sale del papel de relleno
    // (familia gráfica), no del color de texto con alfa;
    // con color libre del llamador, el fondo sigue a ese
    // color, como siempre.
    final relleno = color ??
        colorRellenoSignificadoChip(significado!, oscuro);
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
      decoration: BoxDecoration(
        color: relleno.withValues(alpha: AppOpacidad.tinte),
        // 1.30 D1 (UI130-09): geometría del vocabulario de
        // chips — circular (AppRadio.chip), no lg: a la
        // altura real del chip, 16 y circular se parecían
        // pero no coincidían en filas mixtas.
        borderRadius: BorderRadius.circular(AppRadio.chip),
        border: Border.all(
            color: c.withValues(alpha: AppOpacidad.bordeTinte)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icono != null) ...[
            Icon(icono, size: 16, color: c),
            const SizedBox(width: AppEspacio.xs),
          ],
          Flexible(
            child: Text(texto,
                style: AppTexto.etiqueta
                    .copyWith(color: c),
                overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

/// Significado de un [AvisoEstado] (1.29 OG-0, D-03).
enum TipoAviso { exito, aviso, error, info }

/// Aviso de estado sobre fondo SÓLIDO (1.29 OG-0, D-03):
/// para los mensajes que no pueden pasar desapercibidos
/// (error de sync, aviso importante, confirmación). Fondo
/// de la familia `*Fondo` de [AppColores] — invariante por
/// tema — con icono canónico y texto en Colors.white
/// literal (6,54–7,68:1 verificado por test): icono +
/// palabra siempre, ningún estado solo por color.
///
/// Iconos canónicos de estado, fijados en la fundación y
/// sin vuelta a discutir (tabla del estudio 1.29 §4.2):
/// aviso = warning_amber_rounded · error =
/// error_outline_rounded · info = info_rounded ·
/// éxito = check_circle_rounded.
class AvisoEstado extends StatelessWidget {
  final TipoAviso tipo;
  final String texto;
  final IconData? icono;

  /// 1.30 (Oleada D2, UI130-07): segunda línea opcional
  /// bajo el texto (el mensaje del error en el banner
  /// de sync), en metadato sobre el mismo fondo.
  final String? detalle;

  /// 1.30 (Oleada D2, UI130-07): acciones opcionales
  /// bajo el texto (Reintentar / Ver qué quedó / Ver
  /// detalle en el error de sync). El llamador les da el
  /// frente (sobre los fondos *Fondo, blanco).
  final List<Widget>? acciones;

  /// 1.30 (Oleada D2, UI130-07): contenido extra al
  /// final del aviso (el detalle desplegado del error).
  final Widget? pie;

  const AvisoEstado({
    super.key,
    required this.tipo,
    required this.texto,
    this.icono,
    this.detalle,
    this.acciones,
    this.pie,
  });

  Color get _fondo {
    switch (tipo) {
      case TipoAviso.exito:
        return AppColores.exitoFondo;
      case TipoAviso.aviso:
        return AppColores.avisoFondo;
      case TipoAviso.error:
        return AppColores.errorFondo;
      case TipoAviso.info:
        return AppColores.infoFondo;
    }
  }

  IconData get _iconoCanonico {
    switch (tipo) {
      case TipoAviso.exito:
        return Icons.check_circle_rounded;
      case TipoAviso.aviso:
        return Icons.warning_amber_rounded;
      case TipoAviso.error:
        return Icons.error_outline_rounded;
      case TipoAviso.info:
        return Icons.info_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.lg, vertical: AppEspacio.md),
      decoration: BoxDecoration(
        color: _fondo,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icono ?? _iconoCanonico,
                  size: 20, color: Colors.white),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      texto,
                      style: AppTexto.cuerpo.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600),
                    ),
                    if (detalle != null && detalle!.isNotEmpty) ...[
                      const SizedBox(height: AppEspacio.xs),
                      Text(
                        detalle!,
                        style: AppTexto.metadato
                            .copyWith(color: Colors.white),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (acciones != null && acciones!.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            Wrap(
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.xs,
              children: acciones!,
            ),
          ],
          if (pie != null) ...[
            const SizedBox(height: AppEspacio.sm),
            pie!,
          ],
        ],
      ),
    );
  }
}

/// 1.35 (UI-14): EL placeholder de la foto de suplemento
/// sin foto: un solo componente con el fondo del tema
/// para lista, detalle y reservas (antes había tres
/// copias a mano, una con un gris distinto del tema).
/// [alto] null = rellena el hueco que le dé el padre.
class PlaceholderSuplemento extends StatelessWidget {
  final double? alto;
  final double radio;
  final double tamanoIcono;

  const PlaceholderSuplemento({
    super.key,
    this.alto = 64,
    this.radio = AppRadio.md,
    this.tamanoIcono = 24,
  });

  @override
  Widget build(BuildContext context) {
    final caja = Container(
      height: alto,
      decoration: BoxDecoration(
        color: AppColores.fondo(context),
        borderRadius: BorderRadius.circular(radio),
      ),
      child: Icon(
        Icons.medication_rounded,
        size: tamanoIcono,
        color: AppColores.textoSecundario(context),
      ),
    );
    if (alto == null) return caja;
    // 1.36 (cierre de Aplica-136): el ancho infinito literal
    // explotaba dentro del FittedBox del vuelo Hero
    // («BoxConstraints forces an infinite width», cazado por
    // jornada1_suplemento S10): con restricciones acotadas el
    // ancho es el del padre (como double.infinity); sin acotar,
    // un ancho de reserva finito deja medir al FittedBox.
    return LayoutBuilder(
      builder: (ctx, c) => SizedBox(
        width: c.maxWidth.isFinite ? c.maxWidth : alto! * 1.6,
        child: caja,
      ),
    );
  }
}

/// Badge numérico discreto (V6): solo para cantidades (contadores),
/// nunca para estados. Recorta a "99+" por encima de 99.
///
/// Fondo [AppColores.naranjaTexto] (Argón 1.20): blanco sobre el
/// naranja brillante daba 2.59:1 (falla AA); sobre naranjaTexto da
/// 4.57:1 o más. Geometría 20×20 (múltiplo de 4, retícula V2): con
/// etiqueta a 12 px el contenido mide 18.4 px y el mínimo 18 lo
/// dejaba ovalado.
/// 1.49 (A7d-13): la píldora de contador vive una sola
/// vez — ContadorBadge y ContadorUrgente copiaban la
/// caja (mínimo 20×20, «99+», etiqueta en negrita) y
/// solo difieren en los colores y el borde opcional.
class _ContadorPildora extends StatelessWidget {
  final int numero;
  final Color colorFondo;
  final Color colorTexto;
  final bool conBorde;

  const _ContadorPildora({
    required this.numero,
    required this.colorFondo,
    required this.colorTexto,
    this.conBorde = false,
  });

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2S-13): el contador en cero (o negativo) NO
    // se pinta — un «0» flotante es ruido, no dato.
    if (numero <= 0) return const SizedBox.shrink();
    final texto = numero > 99 ? '99+' : '$numero';
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colorFondo,
        borderRadius: BorderRadius.circular(AppRadio.circular),
        border: conBorde
            ? Border.all(
                color: Colors.white.withValues(alpha: 0.55), width: 1)
            : null,
      ),
      child: Center(
        child: Text(
          texto,
          style: AppTexto.etiqueta.copyWith(
            fontWeight: FontWeight.bold,
            color: colorTexto,
          ),
        ),
      ),
    );
  }
}

class ContadorBadge extends StatelessWidget {
  final int numero;
  const ContadorBadge({super.key, required this.numero});

  @override
  Widget build(BuildContext context) {
    return _ContadorPildora(
      numero: numero,
      colorFondo: AppColores.naranjaTexto,
      // 1.36 (136-286): renombrado desde sobreNaranja.
      colorTexto: AppColores.contenidoClaro,
    );
  }
}

/// Contador de URGENCIA (1.30 D1, UI130-02): el que avisa de
/// algo por hacer (pendientes en un segmento, la campana).
/// Componente ÚNICO sobre `errorFondo` — blanco da 6,54:1;
/// el par viejo (blanco sobre `error` brillante #EF4444) daba
/// 3,76 y queda prohibido para contadores. Mínimo 20×20, como
/// [ContadorBadge]. Con [conBorde], lleva el borde de
/// separación para cuando vive sobre la cabecera carbón.
/// Para cantidades neutras (sin urgencia) manda
/// [ContadorBadge], no este.
class ContadorUrgente extends StatelessWidget {
  final int numero;
  final bool conBorde;

  const ContadorUrgente({
    super.key,
    required this.numero,
    this.conBorde = false,
  });

  @override
  Widget build(BuildContext context) {
    return _ContadorPildora(
      numero: numero,
      colorFondo: AppColores.errorFondo,
      colorTexto: Colors.white,
      conBorde: conBorde,
    );
  }
}

/// Tamaños del avatar de cliente (V19): una sola identidad visual
/// de la foto en todo el ecosistema (listas, fichas, reservas…).
/// [perfil] es la foto grande de la cabecera de la ficha (120 con
/// su marco de estado de 3 px, el que ya usaba la ficha).
enum TamanoAvatar { s, m, l, xl, perfil }

/// Avatar de cliente consistente (V19): foto circular con borde
/// sutil, o iniciales sobre naranja suave cuando no hay foto (o el
/// [iconoFallback] que pida la pantalla). Con [heroTag], la foto
/// vuela entre la lista y la ficha (V17). La foto llega ya resuelta
/// por la pantalla (archivo local); este componente no hace E/S.
/// El borde es fino y neutro por defecto; la ficha pasa su marco
/// de estado con [colorBorde] y [grosorBorde].
/// Decodificación acotada SIN deformar (reporte de campo
/// de Jc, 1.22): cuando a Image.file/Image.network se le
/// dan cacheWidth Y cacheHeight a la vez, Flutter decodifica
/// con ResizeImagePolicy.exact y ESTIRA el bitmap al
/// rectángulo destino ANTES de que BoxFit.cover recorte —
/// las fotos salían aplastadas/estiradas en miniaturas y en
/// la ficha.
///
/// La acotación es por UN SOLO eje (el ancho): el bitmap
/// conserva su aspecto exacto y, pasando ~2× el ancho de
/// la caja de destino, el eje libre queda siempre por
/// encima de lo que BoxFit.cover necesita recortar (vale
/// para retratos y paisajes hasta 2:1; el panel descartó
/// acotar por los dos ejes con policy fit porque el eje
/// corto quedaba por debajo de la caja y perdía nitidez).
/// [ancho] va en píxeles de dispositivo.
ImageProvider providerFotoAcotada(ImageProvider base,
        {required int ancho}) =>
    ResizeImage(base, width: ancho);

/// 1.22 Diseño Bloque 2 (T2, ajustes de Argón): el tag del
/// Hero de la foto de un cliente SIEMPRE lleva el origen
/// (`hero_<origen>_cliente_<id>`) para que dos superficies
/// con el mismo cliente no colisionen y el vuelo sepa de
/// dónde viene. La ficha usa el tag del origen que la abrió.
String tagHeroCliente(String origen, Object id) =>
    'hero_${origen}_cliente_$id';

/// T2: tag del Hero de la foto de un suplemento (lista →
/// detalle).
String tagHeroSuplemento(Object id) => 'hero_suplemento_$id';

/// Shuttle del Hero rectangular (fotos de suplemento): el
/// hijo destino se estira al rectángulo interpolado, con
/// las esquinas recortadas al radio del sistema.
///
/// Panel delta (Media): el hijo que se anima es SIEMPRE el
/// de la lista (imagen ya resuelta): en la ida es el
/// origen y en la vuelta es el destino. El hijo del
/// detalle es un FutureBuilder (rama FotoCache) y clonarlo
/// en el shuttle lo reinicia en espera — el vuelo animaba
/// el marcador en vez de la foto.
Widget shuttleHeroFoto(
    BuildContext context,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext) {
  final lista = flightDirection == HeroFlightDirection.push
      ? (fromHeroContext.widget as Hero).child
      : (toHeroContext.widget as Hero).child;
  return Material(
    color: Colors.transparent,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(AppRadio.lg),
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: lista,
        ),
      ),
    ),
  );
}

class AvatarCliente extends StatelessWidget {
  final String nombre;
  final File? foto;
  final TamanoAvatar tamano;
  final IconData? iconoFallback;
  final String? heroTag;
  final Color? colorBorde;
  final double grosorBorde;

  /// FOTO-IMPL-4 (adjudicación §2, Neon D4): estado de
  /// confirmación de la foto en el servidor, proyectado por
  /// FotosColaService.estadoConfirmacionFoto ('en_cola',
  /// 'subiendo', 'confirmando', 'error'). Mientras la foto
  /// no está confirmada, el avatar lleva un microindicador
  /// SIN texto en la esquina: punto ámbar en curso y punto
  /// ROJO si la foto cayó en error. null (o confirmada) =
  /// sin indicador: el avatar limpio de siempre.
  final String? estadoFoto;

  const AvatarCliente({
    super.key,
    required this.nombre,
    this.foto,
    this.tamano = TamanoAvatar.m,
    this.iconoFallback,
    this.heroTag,
    this.colorBorde,
    this.grosorBorde = 1,
    this.estadoFoto,
  });

  double get _diametro => switch (tamano) {
        TamanoAvatar.s => 32,
        TamanoAvatar.m => 44,
        TamanoAvatar.l => 56,
        TamanoAvatar.xl => 160,
        TamanoAvatar.perfil => 120,
      };

  String get _iniciales {
    final partes =
        nombre.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (partes.isEmpty) return '?';
    var ini = partes.first[0].toUpperCase();
    if (partes.length > 1) ini += partes.last[0].toUpperCase();
    return ini;
  }

  TextStyle get _estiloIniciales => switch (tamano) {
        TamanoAvatar.s => AppTexto.etiqueta,
        TamanoAvatar.m => AppTexto.subtitulo,
        TamanoAvatar.l => AppTexto.tituloPagina,
        TamanoAvatar.xl => AppTexto.display,
        TamanoAvatar.perfil => AppTexto.display,
      };

  @override
  Widget build(BuildContext context) {
    final d = _diametro;
    // El interior respira dentro del borde (como el marco de la
    // ficha: borde + padding del mismo grosor).
    final di = d - 2 * grosorBorde;
    // T2 (Bloque 2): con Hero, AMBOS extremos decodifican
    // al mismo ancho fijo (720) para que el ImageProvider
    // sea el MISMO en la lista y en la ficha — si cada
    // extremo decodifica a su tamaño, el vuelo re-decodifica
    // y la foto parpadea. Sin Hero, 2x el tamaño mostrado
    // (D-02 con el margen anti-nitidez del panel delta).
    final cacheHero = heroTag != null
        ? 720
        : (2 * di * MediaQuery.devicePixelRatioOf(context)).round();
    // 1.50 (A7d-18): el respaldo (iniciales o icono) vive en
    // una sola pieza: es el interior sin foto Y el destino
    // del errorBuilder de la foto — si el fichero se borra
    // entre la resolución y el pintado, el avatar cae a él
    // en vez de dejar la caja rota.
    final Widget respaldo = CircleAvatar(
      radius: di / 2,
      backgroundColor: AppColores.naranja.withValues(alpha: 0.15),
      child: iconoFallback != null
          ? Icon(iconoFallback,
              size: di / 2, color: AppColores.naranja)
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(_iniciales,
                  maxLines: 1,
                  style: _estiloIniciales.copyWith(
                  // 1.48 (F2S-02): las iniciales son
                  // TEXTO — rol de texto naranja por
                  // brillo, no el naranja crudo.
                  color: AppColores.textoNaranja(context),
                  fontWeight: FontWeight.bold)),
            ),
    );
    final Widget interior = foto != null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(di / 2),
            // D-02 (1.21): decodificar al tamaño mostrado × DPR,
            // no la foto entera (las listas pintan decenas de
            // avatares de 44-56 px con fotos de varios MB).
            child: Image(
                image: providerFotoAcotada(FileImage(foto!),
                    ancho: cacheHero),
                width: di,
                height: di,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => respaldo),
          )
        : respaldo;
    final Widget conBorde = Container(
      width: d,
      height: d,
      padding: EdgeInsets.all(grosorBorde),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
            color: colorBorde ?? AppColores.borde(context),
            width: grosorBorde),
      ),
      child: interior,
    );
    // FOTO-IMPL-4: microindicador de confirmación pendiente
    // (sin texto; rojo solo en error).
    // 1.48 (F2S-13): el microindicador se distingue por
    // FORMA y se anuncia — error = cuadrado rojo; en
    // curso = círculo ámbar; un estado DESCONOCIDO = gris
    // neutro, jamás ámbar por defecto (el ámbar afirma
    // «en curso» y un estado que no conocemos no afirma
    // nada).
    final esErrorFoto = estadoFoto == 'error';
    final enCursoFoto = estadoFoto == 'en_cola' ||
        estadoFoto == 'subiendo' ||
        estadoFoto == 'confirmando';
    final Widget avatar = estadoFoto == null
        ? conBorde
        : Stack(
            clipBehavior: Clip.none,
            children: [
              conBorde,
              Positioned(
                right: 0,
                bottom: 0,
                child: Semantics(
                  label: esErrorFoto
                      ? 'La foto no se pudo subir'
                      : enCursoFoto
                          ? 'Foto subiendo'
                          : 'Estado de la foto sin confirmar',
                  child: Container(
                    width: d * 0.28,
                    height: d * 0.28,
                    decoration: BoxDecoration(
                      shape: esErrorFoto
                          ? BoxShape.rectangle
                          : BoxShape.circle,
                      borderRadius: esErrorFoto
                          ? BorderRadius.circular(2)
                          : null,
                      color: esErrorFoto
                          ? AppColores.error
                          : enCursoFoto
                              ? AppColores.alerta
                              : AppColores.textoSecundario(context),
                      border: Border.all(
                          color: AppColores.fondo(context), width: 1.5),
                    ),
                  ),
                ),
              ),
            ],
          );
    if (heroTag == null) return avatar;
    // T2 (Bloque 2, ajustes de Argón): placeholder mientras
    // el destino no está listo y shuttle circular que
    // estira el avatar destino al rectángulo interpolado
    // (sin esto, el avatar salta de tamaño a mitad de vuelo).
    return Hero(
      tag: heroTag!,
      placeholderBuilder: (ctx, size, child) =>
          Opacity(opacity: 0.35, child: child),
      flightShuttleBuilder:
          (ctx, animation, direction, fromCtx, toCtx) {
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
      },
      child: avatar,
    );
  }
}

/// Avatar que resuelve SOLO la miniatura del cliente
/// desde la caché de fotos (1.30 D6, UI130-28): el mismo
/// patrón de la fila de Buscar — primero la caché; si hay
/// referencia sin caché, la descarga corre en segundo
/// plano y la miniatura aparece cuando aterriza. Sin
/// referencia, sin caché o con la descarga en curso se
/// pintan las iniciales de [AvatarCliente]: quien lo usa
/// nunca espera red para pintarse (offline-first).
class AvatarClienteConFoto extends StatefulWidget {
  final String nombre;
  final String? fotoStorage;

  /// 1.31 (campo 2026-11-09): la foto recién tomada en este
  /// teléfono (clientes.foto_local), si el llamador la tiene:
  /// es la fase disco 1 del resolvedor, como en la ficha y en
  /// la fila de Buscar.
  final String? fotoLocal;
  final TamanoAvatar tamano;

  /// 1.50 (B5b-08): el estado de confirmación de la foto
  /// y el borde del avatar — el envoltorio los PROPAGA a
  /// [AvatarCliente] (antes los tragaba y el microindicador
  /// de foto en curso/error nunca podía salir por esta vía).
  final String? estadoFoto;
  final Color? colorBorde;
  final double grosorBorde;

  const AvatarClienteConFoto({
    super.key,
    required this.nombre,
    required this.fotoStorage,
    this.fotoLocal,
    this.tamano = TamanoAvatar.m,
    this.estadoFoto,
    this.colorBorde,
    this.grosorBorde = 1,
  });

  @override
  State<AvatarClienteConFoto> createState() =>
      _AvatarClienteConFotoState();
}

class _AvatarClienteConFotoState extends State<AvatarClienteConFoto> {
  File? _foto;
  String? _resueltoPara;

  /// 1.36 H-C1 (136-408): la ruta local con la que se
  /// resolvió — el early return de [_resolverFoto] la mira
  /// también: una foto REHECHA en local (mismo storage aún
  /// sin subir) debe re-resolverse, no quedarse con la
  /// anterior hasta que la subida cambie el storage.
  String? _resueltoLocal;

  // 1.31: escucha de aterrizajes de la cola de precarga,
  // como la fila de Buscar.
  StreamSubscription<String>? _subFoto;

  @override
  void initState() {
    super.initState();
    _subFoto = FotoCache.instance.aterrizajes.listen((ruta) {
      if (ruta == _resueltoPara && _foto == null) _resolverFoto();
    });
    _resolverFoto();
  }

  @override
  void dispose() {
    _subFoto?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(AvatarClienteConFoto old) {
    super.didUpdateWidget(old);
    // 1.34 Campo 2 (P-4): como la fila de Buscar, solo se
    // re-resuelve si cambió la ruta; los aterrizajes de la
    // cola avisan por su stream cuando la foto llega a la
    // caché (la miniatura aparece al volver de la ficha
    // sin re-chequear disco en cada rebuild).
    if (old.fotoStorage != widget.fotoStorage ||
        old.fotoLocal != widget.fotoLocal) {
      _resolverFoto();
    }
  }

  /// Dos fases (1.31, campo 2026-11-09), como la fila de
  /// Buscar: el widget solo espera DISCO (foto_local →
  /// caché); la red va por la cola de precarga y la
  /// miniatura entra por la escucha de aterrizajes.
  Future<void> _resolverFoto() async {
    final sp = widget.fotoStorage;
    // Si ESTA foto ya está resuelta y mostrada, la
    // re-comprobación por reconstrucción no aporta nada.
    // 1.36 H-C1 (136-408): «esta foto» = storage Y local.
    if (sp == _resueltoPara &&
        widget.fotoLocal == _resueltoLocal &&
        _foto != null) {
      return;
    }
    if ((sp != _resueltoPara || widget.fotoLocal != _resueltoLocal) &&
        _foto != null &&
        mounted) {
      setState(() => _foto = null);
    }
    _resueltoPara = sp;
    _resueltoLocal = widget.fotoLocal;
    final local = widget.fotoLocal;
    if (local != null && local.isNotEmpty) {
      final f = File(local);
      if (await f.exists()) {
        // 1.49 (A7d-19): se revalida TAMBIÉN el local —
        // antes solo el storage: si fotoLocal cambiaba
        // durante la espera, esta llamada vieja escribía
        // su archivo y la guarda de entrada impedía
        // re-resolver: quedaba la foto anterior pegada.
        if (!mounted ||
            _resueltoPara != sp ||
            _resueltoLocal != local) {
          return;
        }
        setState(() => _foto = f);
        return;
      }
    }
    if (sp == null || sp.isEmpty) return;
    final enCache = await FotoCache.instance.enCache(sp);
    if (!mounted || _resueltoPara != sp || _resueltoLocal != local) {
      return;
    }
    if (enCache != null) {
      setState(() => _foto = enCache);
      return;
    }
    FotoCache.instance.precargar([sp]);
  }

  @override
  Widget build(BuildContext context) {
    return AvatarCliente(
      nombre: widget.nombre,
      foto: _foto,
      tamano: widget.tamano,
      // 1.50 (B5b-08): propagación del estado y el borde.
      estadoFoto: widget.estadoFoto,
      colorBorde: widget.colorBorde,
      grosorBorde: widget.grosorBorde,
    );
  }
}

/// Monto con animación funcional breve (V14): cuando el valor
/// cambia con el widget ya montado (una recarga, un pull-to-refresh),
/// la cifra cuenta hacia el nuevo valor en 300 ms, sin rebotes. En
/// el primer montaje muestra el valor directamente (sin animación),
/// así ningún lector de pantalla ni test ve una cifra a medias.
/// El formato lo decide quien llama ([formato]); las cifras son
/// tabulares para que el ancho no baile durante la animación (M7).
class MontoAnimado extends StatelessWidget {
  final double valor;
  final String Function(double) formato;
  final TextStyle? style;

  const MontoAnimado({
    super.key,
    required this.valor,
    required this.formato,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final base = (style ?? AppTexto.metrica).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // 1.30 D1 (UI130-32): la duración sale del token
    // (AppMovimiento.larga = los 300 ms de siempre) y con
    // «reducir movimiento» la cifra nace puesta, como manda
    // la fundación de movimiento.
    final reducir = MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: valor),
      // 1.39 (G14-01): con «reducir movimiento» la cifra
      // nace puesta con el suelo de 1 ms, nunca en cero.
      duration: AppMovimiento.resueltaPor(reducir, AppMovimiento.larga),
      curve: AppMovimiento.curvaSuave,
      builder: (_, v, __) => Text(formato(v), style: base),
    );
  }
}

/// Primitiva de aparición en cascada (1.30 D1, UI130-32):
/// envuelve la lista o rejilla de una pantalla y sus
/// [ItemCascada] aparecen escalonados SOLO al abrir la
/// ruta. La bandera de ciclo de vida vive en el State de
/// este ámbito (ajuste BAJA-02 de Argón): pasados la
/// ventana de entrada, la cascada se cierra y las celdas
/// que el scroll recicla después nacen puestas, sin
/// re-animar jamás — animar en cada build de celda
/// produce tirones y marea en listas largas. Con
/// «reducir movimiento» del teléfono, nada anima.
/// Las oleadas D2–D6 la adoptan pantalla a pantalla;
/// D6 cierra el barrido.
class EntradaCascada extends StatefulWidget {
  final Widget child;

  const EntradaCascada({super.key, required this.child});

  @override
  State<EntradaCascada> createState() => _EntradaCascadaState();
}

class _EntradaCascadaState extends State<EntradaCascada> {
  bool _ventanaAbierta = true;
  Timer? _cierre;

  @override
  void initState() {
    super.initState();
    // La ventana cubre el escalonado entero del último
    // ítem admitido (tope de ItemCascada) + su duración.
    _cierre = Timer(
      AppMovimiento.larga +
          const Duration(
              milliseconds: ItemCascada.pasoMs * ItemCascada.topeIndice),
      () {
        if (mounted) setState(() => _ventanaAbierta = false);
      },
    );
  }

  @override
  void dispose() {
    _cierre?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _AmbitoCascada(
      ventanaAbierta: _ventanaAbierta,
      child: widget.child,
    );
  }
}

class _AmbitoCascada extends InheritedWidget {
  final bool ventanaAbierta;

  const _AmbitoCascada({
    required this.ventanaAbierta,
    required super.child,
  });

  static _AmbitoCascada? de(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AmbitoCascada>();

  @override
  bool updateShouldNotify(_AmbitoCascada oldWidget) =>
      ventanaAbierta != oldWidget.ventanaAbierta;
}

/// Un ítem de la cascada de [EntradaCascada]: entra con
/// fundido + subida corta, escalonado por [indice]
/// (acotado a [topeIndice] para que una lista larga no
/// desfile). Sin ámbito, con la ventana ya cerrada o con
/// «reducir movimiento», nace puesto, sin animar.
class ItemCascada extends StatefulWidget {
  final int indice;
  final Widget child;

  const ItemCascada({
    super.key,
    required this.indice,
    required this.child,
  });

  /// Milisegundos de escalón entre ítems consecutivos.
  static const pasoMs = 45;

  /// Último índice que aún se escalona; el resto entra
  /// con el último.
  static const topeIndice = 8;

  @override
  State<ItemCascada> createState() => _ItemCascadaState();
}

class _ItemCascadaState extends State<ItemCascada>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;
  Timer? _arranque;
  bool _decidido = false;
  bool _animar = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decidido) return;
    _decidido = true;
    final ambito = _AmbitoCascada.de(context);
    if (ambito == null ||
        !ambito.ventanaAbierta ||
        MediaQuery.of(context).disableAnimations) {
      return;
    }
    _animar = true;
    _ctrl = AnimationController(
        vsync: this, duration: AppMovimiento.media);
    final paso = (widget.indice < ItemCascada.topeIndice
            ? widget.indice
            : ItemCascada.topeIndice) *
        ItemCascada.pasoMs;
    if (paso == 0) {
      _ctrl!.forward();
    } else {
      _arranque = Timer(Duration(milliseconds: paso), () {
        if (mounted) _ctrl?.forward();
      });
    }
  }

  @override
  void dispose() {
    _arranque?.cancel();
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_animar || _ctrl == null) return widget.child;
    final curva =
        CurvedAnimation(parent: _ctrl!, curve: AppMovimiento.curva);
    // 1.48 (F2S-07): misma regla que FadeEntrada — el
    // ítem no es tocable ni anunciable hasta asentarse.
    return AnimatedBuilder(
      animation: _ctrl!,
      builder: (context, hijo) {
        final asentado =
            _ctrl!.status == AnimationStatus.completed;
        return IgnorePointer(
          ignoring: !asentado,
          child: ExcludeSemantics(
            excluding: !asentado,
            child: hijo!,
          ),
        );
      },
      child: FadeTransition(
        opacity: curva,
        child: SlideTransition(
          position: Tween<Offset>(
                  begin: const Offset(0, 0.06), end: Offset.zero)
              .animate(curva),
          child: widget.child,
        ),
      ),
    );
  }
}

/// 1.29 (Oleada 2, D-11): color categórico de un método
/// de cobro — efectivo en dorado, transferencia en azul
/// (los tokens metodoEfectivo/metodoTransferencia de la
/// Oleada 1). Cualquier otro valor (mixto, cortesía…)
/// cae al naranja de marca: no es un método de dos
/// colores y no debe disfrazarse de ninguno.
Color colorDeMetodo(String? metodo) {
  final m = (metodo ?? '').toLowerCase();
  if (m.contains('transfer')) return AppColores.metodoTransferencia;
  if (m.contains('efectivo')) return AppColores.metodoEfectivo;
  return AppColores.naranja;
}

/// 1.29 (Oleada 2, D-11): el punto de color del método,
/// para pintar JUNTO a la palabra que la fila ya escribe
/// («Mensualidad — transferencia»): la lista de dinero se
/// escanea de un vistazo sin leer cada fila, y el método
/// nunca va SOLO por color (la palabra sigue ahí).
/// (1.30 D4 · UI130-12/13) Fila de libro mayor de la casa:
/// la fila de las pantallas de dinero — icono tintado
/// opcional, concepto (+ detalle) a la izquierda y monto
/// alineado a la derecha. Nace de la fila que la vista del
/// entrenador de Pendiente ya usaba (_filaDesglose, C2 de la
/// 1.19) y la comparten Pendiente (ambos roles) y Nómina,
/// para que el dinero se lea igual en todas partes.
/// [metodo] pinta el punto categórico junto al concepto
/// (D-11 de la 1.29).
class FilaLibro extends StatelessWidget {
  final IconData? icono;
  final Color? colorIcono;
  final String concepto;
  final String? detalle;
  final String monto;
  final Color? colorMonto;
  final String? metodo;
  final TextStyle? estiloConcepto;
  final TextStyle? estiloMonto;

  /// 1.30 (Oleada D6, UI130-32): monto animado opcional
  /// — si llegan los dos, la cifra cuenta hasta su valor
  /// con MontoAnimado (mismo formato final y mismo
  /// estilo); el [monto] en texto sigue siendo el
  /// contrato del resto de filas.
  final double? valorAnimado;
  final String Function(double)? formatoAnimado;

  const FilaLibro({
    super.key,
    this.icono,
    this.colorIcono,
    required this.concepto,
    this.detalle,
    required this.monto,
    this.colorMonto,
    this.metodo,
    this.estiloConcepto,
    this.estiloMonto,
    this.valorAnimado,
    this.formatoAnimado,
  });

  @override
  Widget build(BuildContext context) {
    // 1.36 (136-296/314): el monto NACE tabular — el rol
    // cifraFila es el defecto; antes la vía tabular solo
    // llegaba si el llamador pasaba valorAnimado o un
    // estilo ya tabular, y dos importes vecinos podían ir
    // uno tabular y otro no.
    final estiloMontoFinal = estiloMonto ??
        AppTexto.cifraFila.copyWith(color: colorMonto);
    return Padding(
      padding:
          const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icono != null) ...[
            // 1.50 (B5b-09): la pastilla de la fila es la
            // receta única (38, radio md, tinte) — antes
            // un círculo de 28 al 0,15, la cuarta receta.
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: (colorIcono ?? AppColores.naranja)
                    .withValues(alpha: AppOpacidad.tinte),
                borderRadius: BorderRadius.circular(AppRadio.md),
              ),
              child: Icon(icono,
                  size: 20,
                  // 1.50 (B5b-05): el icono por defecto va
                  // en el rol de texto naranja por brillo
                  // (el fondo tintado conserva el gráfico).
                  color: colorIcono ??
                      AppColores.textoNaranja(context)),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (metodo == null)
                  // 1.50 (B6b-11): el concepto elide a 2
                  // líneas (el monto jamás elide, F2S-10).
                  Text(concepto,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: estiloConcepto ?? AppTexto.cuerpo)
                else
                  Row(
                    children: [
                      PuntoMetodo(metodo: metodo!),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(concepto,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: estiloConcepto ??
                                AppTexto.cuerpo),
                      ),
                    ],
                  ),
                if (detalle != null)
                  // 1.50 (B5b-19): el detalle se alinea con
                  // el CONCEPTO — con método, el concepto
                  // empieza tras el punto (10) y su hueco
                  // (6); sin método, a la izquierda de la
                  // columna, como siempre. Y respira del
                  // concepto con el hueco mínimo (cara
                  // B6b-11 del mismo solape).
                  Padding(
                    padding: EdgeInsets.only(
                        left: metodo != null ? 16 : 0,
                        top: AppEspacio.xs),
                    child: Text(detalle!, style: AppTexto.secundario),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // 1.48 (F2S-10): el MONTO nunca se elide — es
          // el dato de la fila; quien cede es el concepto
          // (su Expanded). Sin Flexible ni ellipsis: el
          // importe se pinta entero siempre.
          valorAnimado != null && formatoAnimado != null
              ? MontoAnimado(
                  valor: valorAnimado!,
                  formato: formatoAnimado!,
                  style: estiloMontoFinal)
              : Text(monto,
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.end,
                  style: estiloMontoFinal),
        ],
      ),
    );
  }
}

class PuntoMetodo extends StatelessWidget {
  final String? metodo;
  const PuntoMetodo({super.key, required this.metodo});

  @override
  Widget build(BuildContext context) {
    // 1.36 H-C1 (136-410): el método no se comunica SOLO
    // por el color del punto — lleva su etiqueta
    // semántica para el lector de pantalla.
    return Semantics(
      label: metodo == null || metodo!.isEmpty
          ? 'Sin método'
          : 'Método: $metodo',
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: colorDeMetodo(metodo),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// (1.30 D5 · UI130-19) Tarjeta de decisión compartida: la
/// anatomía única de las tarjetas que piden una decisión —
/// la incidencia operativa (lista de incidencias) y la
/// incidencia de sincronización comparten forma SIN
/// fusionar sus flujos (cada pantalla conserva permisos,
/// acciones y diálogos). Cabecera: icono del tipo, título y
/// chip de estado. Contexto: antigüedad/SLA, responsable o
/// dispositivo, con la prioridad como punto + palabra. El
/// motivo va en lenguaje llano sobre una superficie de
/// aviso; el resumen, en metadato; y el pie lleva las
/// acciones que construye quien llama (una primaria y una
/// destructiva). La selección se lee por el fondo
/// (primaryContainer), como en el resto de listas.
class TarjetaDecision extends StatelessWidget {
  final IconData icono;
  final Color? colorIcono;
  final String titulo;
  final String? subtitulo;
  final ChipEstado chipEstado;
  final String? contexto;
  final IconData? iconoContexto;
  final Color? colorContexto;
  final bool contextoDestacado;
  final String? contextoSecundario;
  final IconData? iconoContextoSecundario;
  final String? prioridadTexto;
  final Color? colorPrioridad;
  final String? motivo;
  final String? resumen;
  final Widget? pie;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool seleccionada;

  const TarjetaDecision({
    super.key,
    required this.icono,
    this.colorIcono,
    required this.titulo,
    this.subtitulo,
    required this.chipEstado,
    this.contexto,
    this.iconoContexto,
    this.colorContexto,
    this.contextoDestacado = false,
    this.contextoSecundario,
    this.iconoContextoSecundario,
    this.prioridadTexto,
    this.colorPrioridad,
    this.motivo,
    this.resumen,
    this.pie,
    this.onTap,
    this.onLongPress,
    this.seleccionada = false,
  });

  @override
  Widget build(BuildContext context) {
    final secundario = AppColores.textoSecundario(context);
    final contenido = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              // 1.50 (B5b-09): pastilla de la receta única
              // (38, radio md, tinte — antes 36/sm/0,15).
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: (colorIcono ?? AppColores.naranja)
                    .withValues(alpha: AppOpacidad.tinte),
                borderRadius: BorderRadius.circular(AppRadio.md),
              ),
              child: Icon(icono,
                  // 1.50 (B5b-05): el icono por defecto, en
                  // el rol de texto naranja por brillo.
                  color: colorIcono ??
                      AppColores.textoNaranja(context),
                  size: 20),
            ),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.cuerpo
                          .copyWith(fontWeight: FontWeight.w600)),
                  if (subtitulo != null)
                    Text(subtitulo!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTexto.metadato
                            .copyWith(color: secundario)),
                ],
              ),
            ),
            const SizedBox(width: AppEspacio.sm),
            // 1.48 (F2S-14): el chip va FUERA de Flexible
            // — el estado no compite con el título; quien
            // cede es el título (su Expanded con elipsis).
            chipEstado,
            // 1.36 H-C1 (136-419): marca de selección junto
            // al chip (el borde y la semántica van fuera).
            if (seleccionada) ...[
              const SizedBox(width: 6),
              // 1.50 (B5b-05): la marca de selección, en el
              // rol de texto naranja por brillo.
              Icon(Icons.check_circle_rounded,
                  size: 18,
                  color: AppColores.textoNaranja(context)),
            ],
            // 1.48 (F2S-14): sin seleccionar pero
            // seleccionable (pulsación larga), el círculo
            // vacío lo ANUNCIA a la vista — la affordance
            // no es invisible.
            if (!seleccionada && onLongPress != null) ...[
              const SizedBox(width: 6),
              Icon(Icons.radio_button_unchecked_rounded,
                  size: 18, color: secundario),
            ],
          ],
        ),
        // 1.48 (F2S-14): el contexto secundario se pinta
        // AUNQUE venga solo (antes la fila entera dependía
        // del contexto principal o de la prioridad y un
        // secundario solitario se perdía).
        // 1.50 (B6b-06): cuando AMBOS contextos vienen, el
        // secundario se APILA bajo el principal — en la
        // misma fila se truncaban mutuamente a 360 dp. El
        // chip NO se mueve (F2S-14 lo sacó del Flexible a
        // propósito).
        if (contexto != null ||
            contextoSecundario != null ||
            prioridadTexto != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              if (contexto != null) ...[
                if (iconoContexto != null) ...[
                  Icon(iconoContexto,
                      size: 14, color: colorContexto ?? secundario),
                  const SizedBox(width: AppEspacio.xs),
                ],
                // 1.36 H-C1 (136-411): el contexto también
                // va en Flexible con ellipsis.
                Flexible(
                  child: Text(contexto!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.metadato.copyWith(
                        color: colorContexto ?? secundario,
                        fontWeight: contextoDestacado
                            ? FontWeight.bold
                            : null,
                      )),
                ),
              ],
              const Spacer(),
              if (prioridadTexto != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colorPrioridad ?? secundario,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppEspacio.xs),
                Text(prioridadTexto!, style: AppTexto.metadato),
              ],
            ],
          ),
          if (contextoSecundario != null) ...[
            const SizedBox(height: AppEspacio.xs),
            Row(
              children: [
                if (iconoContextoSecundario != null) ...[
                  Icon(iconoContextoSecundario,
                      size: 14, color: secundario),
                  const SizedBox(width: 2),
                ],
                Flexible(
                  child: Text(contextoSecundario!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.metadato
                          .copyWith(color: secundario)),
                ),
              ],
            ),
          ],
        ],
        if (motivo != null) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.sm),
            decoration: BoxDecoration(
              color: colorSignificadoChip(
                      SignificadoChip.alerta,
                      Theme.of(context).brightness == Brightness.dark)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadio.sm),
            ),
            // 1.48 (F2S-14): el motivo es un AVISO, no un
            // párrafo — icono de advertencia y texto con
            // el rol de alerta por brillo.
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 16,
                    color: AppColores.alertaTexto(context)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(motivo!,
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context))),
                ),
              ],
            ),
          ),
        ],
        if (resumen != null) ...[
          const SizedBox(height: AppEspacio.xs),
          Text(resumen!,
              style: AppTexto.metadato.copyWith(color: secundario)),
        ],
        if (pie != null) ...[
          const SizedBox(height: 8),
          pie!,
        ],
      ],
    );
    // 1.36 H-C1 (136-419): la selección se marca TAMBIÉN
    // con borde de marca + check en la cabecera y
    // Semantics(selected) — no solo con el tinte de fondo
    // (en el tema táctico el primaryContainer salía
    // azul-gris, débil y fuera de marca).
    final tarjeta = Semantics(
      selected: seleccionada,
      // 1.48 (F2S-14): la pulsación larga se anuncia.
      hint: onLongPress != null
          ? 'Mantén pulsado para seleccionar'
          : null,
      // 1.50 (B10a-11): la pulsación larga también se
      // OFRECE como acción semántica — el blanco físico
      // ya era la tarjeta entera (el GestureDetector la
      // envuelve; el círculo de 18 es el signo, no el
      // blanco), pero quien navega sin gesto no podía
      // dispararla: ahora la acción existe.
      onLongPress: onLongPress,
      child: Container(
        decoration: seleccionada
            ? BoxDecoration(
                border: Border.all(
                    color: AppColores.naranja, width: 1.6),
                // 1.50 (B9a-02): el anillo de selección abraza
                // a la Tarjeta — su radio es el de TARJETA
                // (20), no md: con md las esquinas del anillo
                // y de la tarjeta no coincidían (doble radio).
                // El fondo ya es el tinte de marca (B5a-07),
                // no el primaryContainer del esquema.
                borderRadius:
                    BorderRadius.circular(AppRadio.tarjeta),
              )
            : null,
        child: Tarjeta(
          padding: const EdgeInsets.all(AppEspacio.md),
          // 1.50 (B5a-07): la selección de la tarjeta de
          // decisión habla la receta ÚNICA de seleccionado
          // (tinte de marca al peldaño «selección»), no el
          // primaryContainer del esquema — cobalto en el
          // tema táctico, fuera de marca.
          color: seleccionada
              ? AppColores.naranja
                  .withValues(alpha: AppOpacidad.seleccion)
              : null,
          onTap: onTap,
          child: contenido,
        ),
      ),
    );
    if (onLongPress == null) return tarjeta;
    // Tarjeta no expone onLongPress (su InkWell es de toque):
    // el gesto largo se escucha fuera, sin tocar el kit.
    return GestureDetector(
      onLongPress: onLongPress,
      child: tarjeta,
    );
  }
}

/// 1.40 (ADJ-SISG-05): una acción de venta para
/// [FilaAccionesVenta] — etiqueta (y su forma corta),
/// subtexto de precio, icono, color o degradado, estado
/// y motivo visible cuando está apagada. La pantalla
/// resuelve el estado (habilitado/motivo) con su lógica;
/// el componente solo pinta y cede.
class AccionVenta {
  final String etiqueta;
  final String? etiquetaCorta;
  final String? subtexto;
  final IconData? icono;
  final Widget? iconoWidget;
  final Color color;
  final Gradient? degradado;
  final bool neutro;
  final bool habilitado;
  final String? motivo;
  final VoidCallback? onPressed;

  const AccionVenta({
    required this.etiqueta,
    this.etiquetaCorta,
    this.subtexto,
    this.icono,
    this.iconoWidget,
    required this.color,
    this.degradado,
    this.neutro = false,
    this.habilitado = true,
    this.motivo,
    this.onPressed,
  });
}

/// 1.40 (ADJ-SISG-05): la fila de acciones de venta de
/// la casa (hasta 3). Nace para absorber los parches de
/// Servicios (el padding reducido con densidad compacta
/// que hacía caber 3 botones a 360 dp): aquí el suelo
/// táctil manda — cada botón mide 48 dp o más de alto,
/// SIN VisualDensity.compact jamás — y quien cede es la
/// etiqueta: forma corta si el ancho es < 380 dp o la
/// escala de texto supera 1,25; y si ni así cabe
/// (ancho < 340 dp o escala > 1,6), la fila se APILA en
/// columna a lo ancho. El motivo de una acción apagada
/// se lee bajo su botón, como siempre.
class FilaAccionesVenta extends StatelessWidget {
  final List<AccionVenta> acciones;

  const FilaAccionesVenta({super.key, required this.acciones});

  @override
  Widget build(BuildContext context) {
    // Corrección ronda 3 (Neon, gestion-tipo-sis): las
    // decisiones corta/apilar se toman del ancho REAL
    // disponible (LayoutBuilder), no del ancho de la
    // pantalla: dentro de un diálogo o de una tarjeta
    // estrecha la fila heredaba la decisión tomada para
    // la pantalla ancha y apretaba las etiquetas.
    return LayoutBuilder(
      builder: (context, restricciones) {
        final ancho = restricciones.maxWidth;
        final escala = MediaQuery.of(context).textScaler.scale(1.0);
        final corta = ancho < 380 || escala > 1.25;
        final apilar = ancho < 340 || escala > 1.6;
        final hijos = [
          // 1.48 (F2S-14): APILADA, la fila usa las
          // etiquetas COMPLETAS — la forma corta solo
          // tiene sentido apretada en fila.
          for (final a in acciones)
            _accion(context, a, apilar ? false : corta),
        ];
        if (apilar) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < hijos.length; i++) ...[
                if (i > 0) const SizedBox(height: AppEspacio.sm),
                hijos[i],
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < hijos.length; i++) ...[
              if (i > 0) const SizedBox(width: AppEspacio.sm),
              Expanded(child: hijos[i]),
            ],
          ],
        );
      },
    );
  }

  Widget _accion(BuildContext context, AccionVenta a, bool corta) {
    // El color del texto se resuelve por LUMINANCIA del
    // fondo (1.36 H-B3 136-723), como hacía Servicios.
    final Color colorTextoBoton = a.neutro
        ? AppColores.texto(context)
        : a.degradado != null
            ? AppColores.sobreMarca
            : ThemeData.estimateBrightnessForColor(a.color) ==
                    Brightness.light
                ? AppColores.sobreMarca
                : Colors.white;
    // 1.50 (B5b-04): deshabilitado, la receta es la de
    // TODA la familia — el par deshabilitadoFondo/Texto
    // en plano. Fuera las dos atenuaciones anteriores
    // (reconstruir el lineal con alfa 0,35 y Opacity
    // para el no lineal): tres recetas de «no activo»
    // para el mismo gesto.
    final degradadoVisible = a.habilitado ? a.degradado : null;
    final estiloBoton = FilledButton.styleFrom(
      backgroundColor: a.degradado != null
          ? Colors.transparent
          : a.neutro
              ? Theme.of(context)
                  .colorScheme
                  .surfaceContainerHighest
              : a.color,
      disabledBackgroundColor: a.degradado != null
          ? Colors.transparent
          : null,
      foregroundColor: colorTextoBoton,
      disabledForegroundColor:
          AppColores.deshabilitadoTextoDe(context),
      side: a.neutro
          ? BorderSide(color: AppColores.borde(context))
          : null,
      // Suelo táctil de la casa: 48 dp de alto mínimo,
      // sin densidad compacta (ADJ-SISG-05).
      minimumSize: const Size(0, 48),
      // 1.50 (B9a-07): la forma se DECLARA en el widget,
      // como ya hacen sus tres hermanos (Primario,
      // Secundario y Peligro fijan md en su primitiva —
      // Peligro desde B5b-01); este FilledButton era el
      // último que la heredaba en silencio del tema.
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.md)),
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: 10),
    );
    final etiquetaBoton = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(corta && a.etiquetaCorta != null
            ? a.etiquetaCorta!
            : a.etiqueta,
            style: AppTexto.secundario
                .copyWith(fontWeight: FontWeight.bold)),
        if (a.subtexto != null)
          Text(a.subtexto!, style: AppTexto.metadato),
      ],
    );
    // Corrección ronda 3 (Neon, gestion-tipo-sis): sin
    // icono se usa el botón plano — FilledButton.icon con
    // un SizedBox.shrink() de «icono» conservaba el
    // espaciador interno de Material y la etiqueta salía
    // descentrada.
    final boton = (a.iconoWidget == null && a.icono == null)
        ? FilledButton(
            style: estiloBoton,
            onPressed: a.habilitado ? a.onPressed : null,
            child: etiquetaBoton,
          )
        : FilledButton.icon(
            style: estiloBoton,
            onPressed: a.habilitado ? a.onPressed : null,
            icon: a.iconoWidget ?? Icon(a.icono, size: 20),
            label: etiquetaBoton,
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (a.degradado != null)
          ClipRRect(
            // Corrección ronda 3 (Neon, gestion-tipo-sis):
            // el radio de píldora de la casa es el token
            // AppRadio.circular (999): con 30 literal el
            // recorte se deformaba en cuanto el botón
            // superaba 60 dp de alto (etiqueta + subtexto).
            borderRadius: BorderRadius.circular(AppRadio.circular),
            // 1.50 (B5b-04): habilitada, el degradado;
            // deshabilitada, el fondo del par en plano
            // (sin Opacity ni atenuaciones propias).
            child: Container(
              decoration: BoxDecoration(
                gradient: degradadoVisible,
                color: a.habilitado
                    ? null
                    : AppColores.deshabilitadoFondoDe(context),
              ),
              child: boton,
            ),
          )
        else
          boton,
        if (!a.habilitado && a.motivo != null)
          Padding(
            padding: const EdgeInsets.only(top: AppEspacio.xs),
            child: Text(
              a.motivo!,
              style: AppTexto.secundario,
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}

/// 1.25 T65: la línea de corte punteada del ticket,
/// compartida por el Preview y el Recibo del cobro (el
/// mismo trazo que el comprobante ya usaba).
class LineaPunteadaTicket extends StatelessWidget {
  const LineaPunteadaTicket({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 1.2,
      width: double.infinity,
      child: CustomPaint(
        painter: _PunteadaTicketPainter(AppColores.borde(context)),
      ),
    );
  }
}

class _PunteadaTicketPainter extends CustomPainter {
  final Color color;
  const _PunteadaTicketPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    const dash = 6.0;
    const gap = 4.0;
    var x = 0.0;
    while (x < size.width) {
      final fin = (x + dash).clamp(0.0, size.width);
      canvas.drawLine(Offset(x, 0), Offset(fin, 0), paint);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_PunteadaTicketPainter old) =>
      old.color != color;
}

/// 1.23 B6 (Argón, feedback): origen de un aviso. Los avisos
/// AUTOMÁTICOS (sync de fondo, procesos sin el usuario delante)
/// respetan la ventana de protección de una barra crítica; los
/// de una acción directa del usuario pisan siempre.
enum OrigenAviso { usuario, automatico }

/// Ventana que protege una barra crítica/accionable (P2) frente
/// a avisos automáticos P1: si la crítica lleva menos que esto
/// en pantalla, el aviso automático se DESCARTA (Argón B6 §1).
const Duration kProteccionAvisoCritico = Duration(seconds: 3);

/// Duración VISUAL de la barra Deshacer (Argón B6 §3). La
/// ventana de negocio en BD sigue siendo de 15 s: si el usuario
/// toca a los 7,9 s, la holgura cubre el procesamiento.
const Duration kDuracionVisualDeshacer = Duration(seconds: 8);

/// Duración por defecto de un aviso según su significado
/// (Argón B6 §3): éxito/info/neutral 3 s; alerta/agotado 4 s;
/// error 6 s (el error siempre lleva texto, nunca solo color,
/// V8, y dura más para que se alcance a leer).
Duration duracionAviso(SignificadoChip significado) =>
    switch (significado) {
      SignificadoChip.exito ||
      SignificadoChip.info ||
      SignificadoChip.neutral =>
        const Duration(seconds: 3),
      SignificadoChip.alerta ||
      SignificadoChip.agotado =>
        const Duration(seconds: 4),
      SignificadoChip.error => const Duration(seconds: 6),
    };

/// ¿El aviso es crítico/accionable (P2 en la política de
/// Argón B6 §1)? Todo error y toda barra con acción (p. ej.
/// Deshacer) lo es; el resto es P1 normal.
bool avisoEsCritico(SignificadoChip significado,
        {bool conAccion = false}) =>
    conAccion || significado == SignificadoChip.error;

/// Decisión pura de la política de prioridades (Argón B6 §1),
/// testeable sin temporizadores: ¿se descarta el aviso
/// entrante? Solo se descarta un P1 AUTOMÁTICO cuando una P2
/// lleva menos que su ventana de protección en pantalla. Una
/// acción directa del usuario pisa siempre, y un P2 entrante
/// también (reemplaza a lo que haya).
///
/// P-GES-91 (B05-P4): si la barra activa lleva ACCIÓN (p.
/// ej. «Deshacer»), su ventana de protección es TODA su
/// ventana anunciada ([ventanaActiva]), no los 3 s fijos:
/// un aviso automático no puede pisarla a los 4 s cuando al
/// usuario le quedan 4 s de Deshacer en pantalla.
bool avisoEntranteSeDescarta({
  required bool activaEsCritica,
  required Duration antiguedadActiva,
  required bool entranteEsCritica,
  required OrigenAviso origenEntrante,
  bool activaConAccion = false,
  Duration? ventanaActiva,
}) {
  if (origenEntrante == OrigenAviso.usuario) return false;
  if (entranteEsCritica) return false;
  if (!activaEsCritica) return false;
  final ventana = activaConAccion
      ? (ventanaActiva ?? kProteccionAvisoCritico)
      : kProteccionAvisoCritico;
  return antiguedadActiva < ventana;
}

/// Barra viva según el helper, para la política de
/// prioridades. [dueno] es el messenger que la mostró: la
/// protección solo vale dentro del mismo messenger. `desde`
/// es un instante para MEDIR antigüedad (una diferencia),
/// no una fecha de negocio.
class _AvisoActivo {
  final ScaffoldMessengerState dueno;
  final bool critica;
  final DateTime desde;

  /// P-GES-91: la barra lleva acción y su ventana anunciada
  /// completa — la protección dura lo que la barra promete.
  final bool conAccion;
  final Duration ventana;
  const _AvisoActivo({
    required this.dueno,
    required this.critica,
    required this.desde,
    this.conAccion = false,
    this.ventana = kProteccionAvisoCritico,
  });
}

/// 1.36 H-C1 (136-412): el registro del aviso activo va
/// POR MESSENGER (mapa), no en un único global: con dos
/// ScaffoldMessenger vivos, el segundo aviso sobrescribía
/// el registro y la primera barra perdía su protección
/// de prioridad (P2).
final Map<ScaffoldMessengerState, _AvisoActivo> _avisosActivos =
    {};

/// Reloj con el que se MIDE la antigüedad de la barra activa
/// (solo diferencias de instantes; no es fecha de negocio).
/// Sustituible en tests: el reloj falso de testWidgets mueve
/// los temporizadores pero NO mueve DateTime.now(), así que
/// sin esta costura la ventana de 3 s no se puede envejecer
/// de forma determinista.
DateTime Function() _relojAvisos = DateTime.now;

@visibleForTesting
void fijarRelojAvisosParaTest(DateTime Function()? reloj) {
  _relojAvisos = reloj ?? DateTime.now;
}

/// 1.50 (A7d-25): antigüedad de un aviso medida con el
/// reloj de avisos, con suelo CERO: un salto atrás del
/// reloj de pared produce una diferencia negativa que la
/// política de prioridades leería como «recién nacido»
/// eterno; blindada, vale cero.
Duration antiguedadAvisoDesde(DateTime desde) {
  final d = _relojAvisos().difference(desde);
  return d.isNegative ? Duration.zero : d;
}

/// Aviso breve unificado (V7): SnackBar con icono y color según el
/// significado (mismo vocabulario que [SignificadoChip], V6). El
/// fondo, la forma flotante y la acción los da el tema; aquí solo se
/// fija el significado visual.
///
/// 1.23 B6 (Argón): duraciones por clase ([duracionAviso]),
/// política de prioridades P1/P2 ([avisoEntranteSeDescarta]) y
/// [messengerState] opcional (H-04) para llamarlo con un
/// messenger capturado ANTES de un await, sin tocar el contexto
/// después. Quien ya solo tenga el messenger (feedback
/// post-await que no debe depender de `mounted`, H-01) usa
/// [mostrarSnackEnMessenger].
///
/// Nota de framework (verificado en el SDK en uso): una
/// SnackBar CON acción nace con `persist: true` y no vence
/// sola. Por eso el helper fija `persist: false` en TODAS sus
/// barras: las duraciones por clase mandan también con acción
/// (y la ventana visual del Deshacer es real). Ninguna
/// pantalla debe construir un SnackBar directo para avisar:
/// perdería el registro de prioridades P1/P2 (panel Bloque 4);
/// quien necesite el controlador usa
/// [mostrarSnackControladoEnMessenger].
///
/// La migración de los SnackBar existentes a este helper va pantalla
/// a pantalla con los grupos de diseño (V9–V35); el código nuevo usa
/// siempre este helper.
void mostrarSnack(
  BuildContext context,
  String mensaje, {
  SignificadoChip significado = SignificadoChip.neutral,
  String? accion,
  VoidCallback? alAccion,
  Duration? duracion,
  OrigenAviso origen = OrigenAviso.usuario,
  ScaffoldMessengerState? messengerState,
  // 1.48 (F3S-01): detalle del aviso — ver [_mostrarSnackEn].
  String? detalle,
  VoidCallback? alAbrirDetalle,
}) {
  _mostrarSnackEn(
    messengerState ?? ScaffoldMessenger.of(context),
    mensaje,
    significado: significado,
    accion: accion,
    alAccion: alAccion,
    duracion: duracion,
    origen: origen,
    detalle: detalle,
    alAbrirDetalle: alAbrirDetalle,
  );
}

/// Como [mostrarSnack] pero sobre un messenger ya capturado:
/// no necesita BuildContext. Es la vía del feedback post-await
/// (H-01/H-04 de Argón B6): el resultado de una acción se
/// anuncia aunque la pantalla que la lanzó ya no esté montada.
void mostrarSnackEnMessenger(
  ScaffoldMessengerState messenger,
  String mensaje, {
  SignificadoChip significado = SignificadoChip.neutral,
  String? accion,
  VoidCallback? alAccion,
  Duration? duracion,
  OrigenAviso origen = OrigenAviso.usuario,
  // 1.48 (F3S-01): detalle del aviso — ver [_mostrarSnackEn].
  String? detalle,
  VoidCallback? alAbrirDetalle,
}) {
  _mostrarSnackEn(
    messenger,
    mensaje,
    significado: significado,
    accion: accion,
    alAccion: alAccion,
    duracion: duracion,
    origen: origen,
    detalle: detalle,
    alAbrirDetalle: alAbrirDetalle,
  );
}

/// Como [mostrarSnackEnMessenger] pero devuelve el controlador
/// de la barra (null si la política de prioridades la descartó)
/// para quien necesita cerrarla por su cuenta — el Deshacer de
/// Servicios al salir de la pantalla (panel Bloque 4: TODA barra
/// con acción pasa por el mecanismo central, para que quede
/// registrada como P2 y protegida; ninguna pantalla construye
/// su SnackBar directo).
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
    mostrarSnackControladoEnMessenger(
  ScaffoldMessengerState messenger,
  String mensaje, {
  SignificadoChip significado = SignificadoChip.neutral,
  String? accion,
  VoidCallback? alAccion,
  Duration? duracion,
  OrigenAviso origen = OrigenAviso.usuario,
  // 1.48 (F2S-15): la cuenta atrás es OPCIONAL también
  // aquí (antes solo vivía en la variante hermana); la
  // adopción en cada pantalla es de su carril de área.
  bool cuentaAtras = false,
  // 1.48 (F3S-01): detalle del aviso — ver [_mostrarSnackEn].
  String? detalle,
  VoidCallback? alAbrirDetalle,
}) {
  return _mostrarSnackEn(
    messenger,
    mensaje,
    significado: significado,
    accion: accion,
    alAccion: alAccion,
    duracion: duracion,
    origen: origen,
    cuentaAtras: cuentaAtras,
    detalle: detalle,
    alAbrirDetalle: alAbrirDetalle,
  );
}

/// 1.48 (F2S-15): duración de un aviso COMÚN según la
/// LONGITUD de su mensaje — la matriz por significado
/// (3/4/6) es el suelo; un mensaje largo gana un segundo
/// por cada ~50 caracteres extra sobre 60, con techo de
/// 10 s. Los errores CLASIFICADOS no pasan por aquí: su
/// duración explícita (tabla B6) manda intacta.
Duration duracionAvisoPorLongitud(
    SignificadoChip significado, String mensaje) {
  final base = duracionAviso(significado);
  final extra = mensaje.length <= 60
      ? 0
      : ((mensaje.length - 60) / 50).ceil();
  final total = base + Duration(seconds: extra);
  return total > const Duration(seconds: 10)
      ? const Duration(seconds: 10)
      : total;
}

/// SL-X1 (G10-12): variante CON CUENTA ATRÁS del helper
/// central, para las barras cuya ventana para actuar se
/// agota (el Deshacer del flujo de cobro): los segundos
/// restantes se pintan DENTRO del contenido de la barra y
/// bajan en vivo, con la misma política de prioridades
/// P1/P2, la misma duración y la misma acción que daría
/// [mostrarSnackControladoEnMessenger]. La cuenta vive en
/// el helper (widget privado [_TextoSnackCuentaAtras]):
/// ninguna pantalla construye su SnackBar directo ni su
/// temporizador para esto.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
    mostrarSnackControladoConCuentaAtrasEnMessenger(
  ScaffoldMessengerState messenger,
  String mensaje, {
  SignificadoChip significado = SignificadoChip.neutral,
  String? accion,
  VoidCallback? alAccion,
  required Duration duracion,
  OrigenAviso origen = OrigenAviso.usuario,
  // 1.48 (F3S-01): detalle del aviso — ver [_mostrarSnackEn].
  // La acción de la clase (Deshacer) no se toca: el toque
  // en el cuerpo abre el detalle y la acción sigue suya.
  String? detalle,
  VoidCallback? alAbrirDetalle,
}) {
  return _mostrarSnackEn(
    messenger,
    mensaje,
    significado: significado,
    accion: accion,
    alAccion: alAccion,
    duracion: duracion,
    origen: origen,
    cuentaAtras: true,
    detalle: detalle,
    alAbrirDetalle: alAbrirDetalle,
  );
}

/// Contenido vivo de la variante con cuenta atrás: el
/// mensaje seguido de los segundos que quedan de la
/// duración de la barra, descontando uno por segundo
/// hasta 0. El temporizador muere con el widget (la barra
/// se cierra por acción, descarte o vencimiento y el
/// contenido se desmonta con ella).
class _TextoSnackCuentaAtras extends StatefulWidget {
  final String mensaje;
  final Duration duracion;
  const _TextoSnackCuentaAtras({
    required this.mensaje,
    required this.duracion,
  });

  @override
  State<_TextoSnackCuentaAtras> createState() =>
      _TextoSnackCuentaAtrasState();
}

class _TextoSnackCuentaAtrasState
    extends State<_TextoSnackCuentaAtras> {
  late int _restantes = widget.duracion.inSeconds;
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_restantes > 0) setState(() => _restantes--);
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text('${widget.mensaje} (quedan $_restantes s)');
  }
}

/// 1.48 (F3S-01): la ventana de detalle del aviso flotante
/// — la [DialogoApp] de la casa con el texto COMPLETO del
/// aviso, sin reescribirlo. La abre el toque en el cuerpo
/// de la barra cuando el flujo llamante aporta detalle
/// ([_mostrarSnackEn] con `detalle` o `alAbrirDetalle`) o
/// cuando el aviso es un error clasificado (su texto
/// canónico ES el detalle). Donde el flujo no aporta
/// detalle, el cuerpo no es tocable y no se inventa una
/// ventana vacía.
void _abrirDetalleAviso(
  BuildContext contexto, {
  required String texto,
  required IconData icono,
  required Color colorIcono,
}) {
  // INTEGRACIÓN 1.48 R2 (corrección mínima, defecto de la
  // propia rama E-F3S reproducido en su worktree): la
  // primera versión abría la ventana con el context del
  // ScaffoldMessenger, que cuelga POR ENCIMA del Navigator
  // de MaterialApp — showDialog lanzaba «context that
  // does not include a Navigator» al tocar el cuerpo del
  // aviso (f3s01 ✗ en la rama y en el integrado). La abre
  // el context del PROPIO contenido de la barra (capturado
  // con un Builder en _mostrarSnackEn), descendiente del
  // Navigator; la ventana y su contenido no cambian.
  if (!contexto.mounted) return;
  showDialog<void>(
    context: contexto,
    builder: (dctx) => DialogoApp(
      titulo: 'Detalle del aviso',
      iconoTitulo: icono,
      colorIconoTitulo: colorIcono,
      contenido: Text(texto, style: AppTexto.cuerpo),
      acciones: [
        BotonSecundario(
          texto: 'Cerrar',
          expandido: false,
          onPressed: () => Navigator.pop(dctx),
        ),
      ],
    ),
  );
}

ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
    _mostrarSnackEn(
  ScaffoldMessengerState messenger,
  String mensaje, {
  required SignificadoChip significado,
  String? accion,
  VoidCallback? alAccion,
  Duration? duracion,
  required OrigenAviso origen,
  bool cuentaAtras = false,
  // 1.48 (F3S-01): el cuerpo de la barra es tocable SOLO
  // si el flujo aporta su detalle: [alAbrirDetalle] (la
  // ventana de detalle que ya existe en ese flujo) manda;
  // si no, [detalle] abre la ventana de detalle de la casa
  // con ese texto íntegro. Sin ninguno de los dos, la
  // acción de la clase sigue siendo la única salida.
  String? detalle,
  VoidCallback? alAbrirDetalle,
}) {
  // 1.48 (F2S-15): el vocabulario se distingue entero —
  // «agotado» tiene su icono (inventario) y su color de
  // chip por brillo (antes era un clon de «alerta»);
  // «neutral» usa el token textoSobreOscuro, no el
  // literal Colors.white; «error» lleva el icono
  // RELLENO, como su peso pide.
  final oscuro =
      Theme.of(messenger.context).brightness == Brightness.dark;
  // 1.50 (B5b-11): el aviso FLOTANTE habla el lenguaje
  // del PERSISTENTE — para los significados con fondo
  // sólido de la casa, la barra lleva ese mismo *Fondo
  // (declarado aquí, no heredado en silencio del tema)
  // y el icono en blanco, como AvisoEstado. Neutral y
  // agotado no tienen equivalente persistente: conservan
  // el fondo del tema y su vocabulario de iconos.
  final fondoSolido = switch (significado) {
    SignificadoChip.exito => AppColores.exitoFondo,
    SignificadoChip.alerta => AppColores.avisoFondo,
    SignificadoChip.error => AppColores.errorFondo,
    SignificadoChip.info => AppColores.infoFondo,
    _ => null,
  };
  final (icono, color) = switch (significado) {
    SignificadoChip.exito => (Icons.check_circle_rounded, AppColores.exito),
    SignificadoChip.info => (Icons.info_rounded, AppColores.info),
    SignificadoChip.alerta => (Icons.warning_amber_rounded, AppColores.alerta),
    SignificadoChip.error => (Icons.error_rounded, AppColores.error),
    SignificadoChip.agotado => (
        Icons.inventory_2_rounded,
        colorSignificadoChip(SignificadoChip.agotado, oscuro)
      ),
    SignificadoChip.neutral =>
      (Icons.info_rounded, AppColores.textoSobreOscuro),
  };
  // 1.48 (F2S-15): sin duración explícita, el aviso
  // común dura según la longitud de su mensaje.
  final ventana =
      duracion ?? duracionAvisoPorLongitud(significado, mensaje);
  final conAccion = accion != null && alAccion != null;
  final critica = avisoEsCritico(significado, conAccion: conAccion);
  // Política de prioridades (Argón B6 §1): una P2 joven no la
  // pisa un aviso automático P1; ese aviso se descarta.
  final activo = _avisosActivos[messenger];
  if (activo != null &&
      identical(activo.dueno, messenger) &&
      avisoEntranteSeDescarta(
        activaEsCritica: activo.critica,
        // 1.50 (A7d-25): duración blindada — un salto atrás
        // del reloj de pared daría una antigüedad NEGATIVA
        // y la política la leería como aviso recién nacido
        // para siempre; el suelo es cero (el reloj sigue
        // siendo el inyectable de tests).
        antiguedadActiva: antiguedadAvisoDesde(activo.desde),
        entranteEsCritica: critica,
        origenEntrante: origen,
        // P-GES-91: la barra con acción se protege durante
        // TODA su ventana anunciada.
        activaConAccion: activo.conAccion,
        ventanaActiva: activo.ventana,
      )) {
    return null;
  }
  // 1.23 (gramática de avisos, reporte de campo de Jc): la
  // barra nueva REEMPLAZA a todo lo anterior — clearSnackBars
  // descarta también la COLA; con hideCurrentSnackBar las
  // barras viejas esperaban su turno y «se quedaban volando»
  // sobre otras pantallas minutos después. Ningún aviso se
  // encola jamás (Argón B6 §1).
  messenger.clearSnackBars();
  final registro = _AvisoActivo(
    dueno: messenger,
    critica: critica,
    desde: _relojAvisos(),
    conAccion: conAccion,
    ventana: ventana,
  );
  _avisosActivos[messenger] = registro;
  // 1.48 (F3S-01): el cuerpo tocable se compone AQUÍ, en
  // el ayudante único (el SnackBar de Material no ofrece
  // toque en el cuerpo). El toque abre el detalle y cierra
  // la barra; la acción de la clase (Deshacer, Reintentar…)
  // es un botón aparte y no se roba ni se duplica.
  final colorIcono = fondoSolido != null ? Colors.white : color;
  final cuerpo = Row(
    children: [
      Icon(icono, color: colorIcono, size: 20),
      const SizedBox(width: AppEspacio.sm),
      Expanded(
          child: cuentaAtras
              ? _TextoSnackCuentaAtras(
                  mensaje: mensaje, duracion: ventana)
              : Text(mensaje)),
    ],
  );
  final conDetalle = alAbrirDetalle != null || detalle != null;
  final ctrl = messenger.showSnackBar(
    SnackBar(
      // 1.50 (B5b-11): fondo y forma DECLARADOS en el
      // ayudante (el fondo sólido del significado cuando
      // lo hay; la forma, la del tema de la casa) — la
      // barra ya no sale «del tema» sin más.
      backgroundColor: fondoSolido,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.md)),
      // En este SDK, un SnackBar CON acción nace persistente
      // (persist = action != null) y la duración sería nominal:
      // las duraciones por clase de B6 (y la ventana visual de
      // 8 s del Deshacer) mandan, así que ninguna barra del
      // sistema es persistente.
      persist: false,
      duration: ventana,
      content: conDetalle
          ? Builder(
              builder: (ctxBarra) => InkWell(
                key: const ValueKey('aviso-cuerpo-tocable'),
                onTap: () {
                  messenger.hideCurrentSnackBar();
                  if (alAbrirDetalle != null) {
                    alAbrirDetalle();
                  } else {
                    _abrirDetalleAviso(
                      ctxBarra,
                      texto: detalle!,
                      icono: icono,
                      colorIcono: colorIcono,
                    );
                  }
                },
                // 1.50 (B10a-12): el cuerpo tocable del
                // aviso garantiza 48 dp de alto (una línea
                // medía ≈24: el texto pelado) y se anuncia
                // como botón — es la puerta al detalle
                // (regla de Jc, F3S-01) y era el blanco
                // más bajo de la barra.
                child: Semantics(
                  button: true,
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minHeight: 48),
                    child: cuerpo,
                  ),
                ),
              ),
            )
          : cuerpo,
      action: conAccion
          ? SnackBarAction(label: accion, onPressed: alAccion)
          : null,
    ),
  );
  // Al cerrarse la barra (vence, acción o descarte), su
  // protección muere con ella: nada queda «protegido» en vacío.
  ctrl.closed.then((_) {
    if (identical(_avisosActivos[messenger], registro)) {
      _avisosActivos.remove(messenger);
    }
  });
  return ctrl;
}

// ---------------------------------------------------------------------------
// B6: errores clasificados C1–C5 (Argón §4)
// ---------------------------------------------------------------------------

/// Clase de error B6 (Argón §4). La clase decide el
/// significado, la duración y la ÚNICA acción permitida:
/// Reintentar solo tiene sentido donde repetir es idempotente.
enum ClaseError {
  /// C1 — Lectura idempotente (red caída, se muestran datos
  /// locales): Reintentar es seguro.
  lectura,

  /// C2 — Escritura local SQLite (constraint/disco/corrupción):
  /// reintentar a ciegas no arregla nada; sin acción.
  escrituraLocal,

  /// C3 — Escritura al servidor con confirmación incierta
  /// (timeout): PROHIBIDO Reintentar (podría duplicar la
  /// escritura, que no es idempotente); la salida es Verificar
  /// con una lectura.
  confirmacionIncierta,

  /// C4 — Validación de negocio o permisos: la causa exacta va
  /// en el mensaje; sin acción.
  validacion,

  /// C5 — Rechazo PERMANENTE del servidor al sincronizar (el
  /// fallo de red del push NO avisa: para eso está el indicador
  /// de sync): se resuelve en la cola; acción «Ver cola».
  rechazoSync,
}

/// Configuración pura de una clase de error B6 (testeable sin
/// widgets): significado visual, duración en pantalla y
/// etiqueta de la acción permitida (null = sin acción).
///
/// EXCEPCIÓN APROBADA a la matriz general 3/4/6 por
/// significado ([duracionAviso]): las duraciones de los
/// errores CLASIFICADOS son las de la tabla por clase de
/// Argón B6 §4 (C1 5 s, C3 6 s, C4 5 s), que es la norma
/// específica para estas superficies y manda sobre la matriz
/// general — un C3 (confirmación incierta) necesita que el
/// usuario alcance a leer que NO se sabe si el servidor
/// aplicó el cambio antes de decidir Verificar. La matriz
/// 3/4/6 sigue rigiendo todos los avisos no clasificados
/// (panel Bloque 4, ajuste 2, opción «excepción documentada»).
({
  SignificadoChip significado,
  Duration duracion,
  String? etiquetaAccion,
}) configErrorClasificado(ClaseError clase) => switch (clase) {
      ClaseError.lectura => (
          significado: SignificadoChip.alerta,
          duracion: const Duration(seconds: 5),
          etiquetaAccion: 'Reintentar',
        ),
      ClaseError.escrituraLocal => (
          significado: SignificadoChip.error,
          duracion: const Duration(seconds: 6),
          etiquetaAccion: null,
        ),
      ClaseError.confirmacionIncierta => (
          significado: SignificadoChip.alerta,
          duracion: const Duration(seconds: 6),
          // PROHIBIDO 'Reintentar' en C3 (Argón §4).
          etiquetaAccion: 'Verificar',
        ),
      ClaseError.validacion => (
          significado: SignificadoChip.alerta,
          duracion: const Duration(seconds: 5),
          etiquetaAccion: null,
        ),
      ClaseError.rechazoSync => (
          significado: SignificadoChip.error,
          duracion: const Duration(seconds: 6),
          etiquetaAccion: 'Ver cola',
        ),
    };

/// Texto canónico de las clases cuyo mensaje no depende del
/// contexto (Argón §4). Null = el llamador pone el suyo.
String? textoCanonicoErrorClasificado(ClaseError clase) =>
    switch (clase) {
      ClaseError.lectura =>
        'Sin conexión al servidor. Mostrando datos locales.',
      ClaseError.confirmacionIncierta =>
        'La conexión tardó demasiado. No sabemos aún si el '
            'servidor aplicó el cambio.',
      _ => null,
    };

/// Muestra un error ya clasificado (B6) como aviso: el
/// significado, la duración y la acción salen de la CLASE,
/// nunca del llamador — así ningún C3 puede ofrecer Reintentar
/// por accidente. [alAccion] ejecuta la acción de la clase
/// (Reintentar en C1, Verificar en C3, Ver cola en C5); si es
/// null, o la clase no admite acción, la barra va sin botón.
///
/// P-GES-91 (B05-P4): el TEXTO también sale de la clase
/// cuando la clase tiene texto canónico — el [mensaje] del
/// llamador solo manda en las clases sin canónico (C2/C4/C5,
/// donde la causa exacta es del contexto). Antes cada
/// llamador redactaba el suyo y el mismo C1 salía con tres
/// frases distintas según la pantalla. Y si la clase EXIGE
/// acción y el llamador no la pasa, la degradación queda
/// registrada en debug (assert), no en silencio.
void mostrarErrorClasificado(
  BuildContext context,
  ClaseError clase,
  String mensaje, {
  VoidCallback? alAccion,
  OrigenAviso origen = OrigenAviso.usuario,
  ScaffoldMessengerState? messengerState,
}) {
  final cfg = configErrorClasificado(clase);
  assert(
    cfg.etiquetaAccion == null || alAccion != null,
    'mostrarErrorClasificado: la clase $clase exige su acción '
    '«${cfg.etiquetaAccion}» y el llamador no la pasó — la barra '
    'sale degradada, sin botón.',
  );
  // 1.48 (F2S-15): la degradación queda REGISTRADA
  // también fuera de debug (el assert no existe en
  // release y el silencio era total).
  if (cfg.etiquetaAccion != null && alAccion == null) {
    debugPrint('mostrarErrorClasificado: la clase $clase exige '
        'su acción «${cfg.etiquetaAccion}» y el llamador no la '
        'pasó — la barra sale degradada, sin botón.');
  }
  final texto = textoCanonicoErrorClasificado(clase) ?? mensaje;
  mostrarSnack(
    context,
    texto,
    significado: cfg.significado,
    duracion: cfg.duracion,
    accion: cfg.etiquetaAccion,
    alAccion: alAccion,
    origen: origen,
    messengerState: messengerState,
    // 1.48 (F3S-01): el clasificado SIEMPRE tiene detalle —
    // su propio texto íntegro (el canónico de la clase
    // cuando lo hay), sin reescribir textos de error.
    detalle: texto,
  );
}

/// v1.3.6 (Argón, diseño): badge squircle tinted del sistema de iconos.
/// 38×38 px, borderRadius 11. En oscuro: fondo del tinte al 14% + borde
/// sutil de 1px al 22%; en claro: fondo al 12% sin borde. El icono usa la
/// variante _rounded a 21 px por defecto.
class IconoModuloBadge extends StatelessWidget {
  final IconData icono;
  final Color tinte;
  final Color iconoOscuro;
  final Color iconoClaro;
  final double tamanoIcono;

  const IconoModuloBadge({
    super.key,
    required this.icono,
    required this.tinte,
    required this.iconoOscuro,
    required this.iconoClaro,
    this.tamanoIcono = 21,
  });

  /// Atajo naranja (módulos y acciones).
  factory IconoModuloBadge.naranja(IconData icono,
      {double tamanoIcono = 21}) {
    return IconoModuloBadge(
      icono: icono,
      tinte: AppColores.naranja,
      // 1.30 D1 (COMP-A): literales a token de valor exacto.
      iconoOscuro: AppColores.naranjaTextoOscuro,
      iconoClaro: AppColores.bannerEnviandoB,
      tamanoIcono: tamanoIcono,
    );
  }

  /// Atajo verde esmeralda (bandeja de WhatsApp).
  factory IconoModuloBadge.verde(IconData icono,
      {double tamanoIcono = 21}) {
    return IconoModuloBadge(
      icono: icono,
      // 1.30 D1 (COMP-A): literales a token de valor exacto.
      tinte: AppColores.exito,
      iconoOscuro: AppColores.exitoIconoOscuro,
      iconoClaro: AppColores.exitoIconoClaro,
      tamanoIcono: tamanoIcono,
    );
  }

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        // 1.50 (B5b-09): el tinte de la pastilla es el
        // peldaño único de la escala en ambos brillos
        // (antes 0,14 en oscuro y 0,12 en claro).
        color: tinte.withValues(alpha: AppOpacidad.tinte),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: oscuro
            ? Border.all(color: tinte.withValues(alpha: 0.22), width: 1)
            : null,
      ),
      child: Icon(icono,
          size: tamanoIcono, color: oscuro ? iconoOscuro : iconoClaro),
    );
  }
}

/// v1.4.1: mini gráfico de barras diarias para series agregadas
/// (actividad de 30 días del puente, adopción de 90 días de la
/// RPC). [datos]: lista de {"fecha": "YYYY-MM-DD", "total": n} en
/// orden ascendente. Sin dependencias nuevas: barras con layout.
class GraficoBarrasDiarias extends StatelessWidget {
  final List<Map<String, dynamic>> datos;
  final double altura;

  /// Etiquetas extremas opcionales (p. ej. un histograma por hora
  /// usa "0h"/"23h" en vez de fechas).
  final String? etiquetaPrimera;
  final String? etiquetaUltima;

  /// 1.48 (F2S-16): los tres estados se distinguen —
  /// vacío no es cargando ni es fallo, y los tres ocupan
  /// la MISMA estructura (la altura total no salta entre
  /// estados).
  final bool cargando;
  final bool fallo;

  /// 1.48 (F2S-16): la unidad del eje («/día» por
  /// defecto; un histograma por hora pasa «/hora»).
  final String unidadEje;

  const GraficoBarrasDiarias({
    super.key,
    required this.datos,
    this.altura = 84,
    this.etiquetaPrimera,
    this.etiquetaUltima,
    this.cargando = false,
    this.fallo = false,
    this.unidadEje = '/día',
  });

  static String _ddmm(String fecha) {
    if (fecha.length >= 10) return fecha.substring(5, 10);
    return fecha;
  }

  @override
  Widget build(BuildContext context) {
    var maximo = 0;
    for (final d in datos) {
      final v = (d['total'] as num?)?.toInt() ?? 0;
      if (v > maximo) maximo = v;
    }
    // 1.48 (F2S-16): cargando y fallo tienen su propio
    // cuerpo, con la misma estructura (gráfico + pie)
    // que el estado con datos: la altura total es
    // estable entre estados.
    if (cargando || fallo) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: altura,
            child: Center(
              child: cargando
                  // 1.50 (B5b-01): el spinner declara su
                  // color (el de marca por brillo), no lo
                  // hereda en silencio del tema de progreso.
                  ? CircularProgressIndicator(
                      color: AppColores.textoNaranja(context))
                  : Text('No se pudo cargar el gráfico',
                      // 1.50 (B6b-01): los estados del
                      // gráfico suben de minuscula a
                      // metadato (el paso compatible de
                      // F2S-16; sacar la cifra de la barra
                      // no está probado en captura).
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.errorTexto(context))),
            ),
          ),
          const SizedBox(height: AppEspacio.xs),
          _pieEje(context, conDatos: false),
        ],
      );
    }
    // Corrección del panel (T4): con TODO a cero no se dibujan
    // barras fantasma ni un "máx 1/día" falso: se dice sin datos.
    // 1.36 H-B1 (136-420): el vacío es UNO — sin datos y con
    // todo a cero dicen lo mismo y miden lo mismo (antes el
    // vacío sin datos colapsaba a alto cero).
    if (maximo <= 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: altura,
            child: Center(
              child: Text('Sin actividad en el período',
                  // 1.50 (B6b-01): estado en metadato.
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context))),
            ),
          ),
          const SizedBox(height: AppEspacio.xs),
          _pieEje(context, conDatos: false),
        ],
      );
    }
    final reducir = MediaQuery.of(context).disableAnimations;
    // 1.35 (UX-08): lenguaje propio — las barras van en
    // degradado grafito tranquilo y la de HOY va
    // «encendida»: degradado naranja pleno con su cifra
    // encima. En los histogramas con etiquetas propias
    // (por hora) no hay «hoy» que encender: todas
    // tranquilas.
    // 1.48 (F2S-16): «hoy» se COMPRUEBA contra la fecha
    // real (ahoraHabana) — antes la última barra se
    // encendía por posición aunque la serie terminara
    // ayer.
    final ahora = ahoraHabana();
    final hoyStr = '${ahora.year}-'
        '${ahora.month.toString().padLeft(2, '0')}-'
        '${ahora.day.toString().padLeft(2, '0')}';
    final indiceHoy = (etiquetaPrimera == null &&
            datos.length > 1 &&
            '${datos.last['fecha'] ?? ''}' == hoyStr)
        ? datos.length - 1
        : -1;
    final hayHoy = indiceHoy >= 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1.35 (UI-03): las barras crecen al primer pintado
        // (AppMovimiento.larga / curvaSuave, como las cifras
        // de MontoAnimado); con «reducir movimiento» nacen
        // puestas. Solo anima la entrada: el tween es 0→1 y
        // los datos llegan ya calculados.
        TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          // 1.39 (G14-01): suelo de 1 ms, nunca cero.
          duration:
              AppMovimiento.resueltaPor(reducir, AppMovimiento.larga),
          curve: AppMovimiento.curvaSuave,
          builder: (context, t, _) => SizedBox(
            height: altura,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < datos.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          // La cifra de hoy: las demás
                          // celdas reservan su mismo alto
                          // (invisible) para que la
                          // proporción de las barras no
                          // se tuerza.
                          if (hayHoy) ...[
                            Opacity(
                              opacity: i == indiceHoy ? 1 : 0,
                              // 1.48 (F2S-16): la cifra de
                              // hoy se acota encogiendo, no
                              // desborda su celda estrecha.
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${(datos[i]['total'] as num?)?.toInt() ?? 0}',
                                  style: AppTexto.minuscula.copyWith(
                                      // 1.50 (B5b-05): la cifra
                                      // de hoy es TEXTO — rol
                                      // de texto naranja.
                                      color: AppColores
                                          .textoNaranja(context),
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                          ],
                          Expanded(
                            child: FractionallySizedBox(
                              alignment: Alignment.bottomCenter,
                              // Cero = sin barra (panel T4).
                              heightFactor:
                                  ((datos[i]['total'] as num?)?.toInt() ??
                                              0) <=
                                          0
                                      ? 0.0
                                      : ((((datos[i]['total'] as num)
                                                  .toDouble()) /
                                              maximo)
                                          .clamp(0.03, 1.0) *
                                      t),
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    // 1.50 (B5b-07): la barra
                                    // inactiva sale de tokens
                                    // por brillo (antes un
                                    // literal grafito constante
                                    // en ambos temas).
                                    colors: hayHoy && i == indiceHoy
                                        ? const [
                                            AppColores.naranjaOscuro,
                                            AppColores.naranja,
                                          ]
                                        : AppColores.barraInactivaDe(
                                            context),
                                  ),
                                  borderRadius:
                                      const BorderRadius.vertical(
                                          top: Radius.circular(2)),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppEspacio.xs),
        _pieEje(context, conDatos: true, maximo: maximo),
      ],
    );
  }

  /// 1.48 (F2S-16): el pie del eje — la misma fila en
  /// todos los estados (con datos lleva las etiquetas y
  /// el máximo con su unidad; sin datos reserva el alto
  /// con textos vacíos del mismo estilo). Las etiquetas
  /// extremas van protegidas: Flexible + elipsis.
  Widget _pieEje(BuildContext context,
      {required bool conDatos, int maximo = 0}) {
    // 1.50 (B6b-01): el pie del eje sube a metadato.
    final estilo = AppTexto.metadato
        .copyWith(color: AppColores.textoSecundario(context));
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
              conDatos
                  ? (etiquetaPrimera ??
                      _ddmm('${datos.first['fecha'] ?? ''}'))
                  : '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: estilo),
        ),
        Flexible(
          child: Text(conDatos ? 'máx $maximo$unidadEje' : '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              // 1.50 (B6b-01): el slot central del pie
              // se centra (antes heredaba el inicio).
              textAlign: TextAlign.center,
              style: estilo),
        ),
        Flexible(
          child: Text(
              conDatos
                  ? (etiquetaUltima ??
                      _ddmm('${datos.last['fecha'] ?? ''}'))
                  : '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: estilo),
        ),
      ],
    );
  }
}

/// H2 (estéticas 1.19): urgencia del badge de Vencimientos.
/// Rojo solo si hay atrasados de más de 30 días; ámbar en el
/// resto (vencen hoy, por vencer o atrasados leves). Devuelve el
/// color del badge y la pestaña inicial de ListasScreen con el
/// desglose (0 Hoy, 2 Atrasados -30d, 3 Atrasados +30d).
///
/// 1.32 (Compuertas, fila X-1): el oráculo vive aquí, en la
/// librería compartida, y no en home.dart — Dashboard lo
/// consume para que su cifra «vencidos» abra la MISMA pestaña
/// que promete (antes abría siempre la de −30 días y los de
/// +30 días, contados en la cifra, quedaban fuera de la vista:
/// era la D-3 del barrido de la 1.31, viva hasta esta
/// compuerta). Un solo oráculo: dos copias de esta regla fue
/// exactamente la clase del defecto.
({Color color, int tabInicial}) urgenciaVencimientos({
  required int atrasLeve,
  required int atras30,
}) {
  if (atras30 > 0) return (color: AppColores.error, tabInicial: 3);
  if (atrasLeve > 0) return (color: AppColores.alerta, tabInicial: 2);
  return (color: AppColores.alerta, tabInicial: 0);
}

/// 1.41 (G41, reorganización Nómina y Mes): nombre legible
/// de un prefijo de mes 'YYYY-MM' («noviembre de 2026»).
/// Si el prefijo no parsea, se devuelve tal cual.
String nombreMesDePref(String pref) {
  const meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre',
    'diciembre',
  ];
  final p = pref.split('-');
  if (p.length != 2) return pref;
  final m = int.tryParse(p[1]);
  if (m == null || m < 1 || m > 12) return pref;
  return '${meses[m - 1]} de ${p[0]}';
}

/// 1.41 (G41): el selector de mes de la casa — flechas ‹ ›
/// y toque en el rótulo para teclear el mes (AAAA-MM), el
/// mismo gesto que ya tenía el Cierre de mes. No deja pasar
/// de [prefMaximo] (el mes en curso: el futuro no se
/// consulta). Lo comparten Nómina y Mi Nómina para que la
/// cabecera de mes sea UNA en toda la sección.
class SelectorMes extends StatelessWidget {
  final String pref;
  final String prefMaximo;
  final ValueChanged<String> onCambio;

  const SelectorMes({
    super.key,
    required this.pref,
    required this.prefMaximo,
    required this.onCambio,
  });

  String _mover(int delta) {
    // 1.50 (A7d-23): sin int.parse a ciegas — un prefijo
    // corrupto dejaba el selector en crash de flecha. Sin
    // año/mes legibles no hay movimiento: se devuelve el
    // prefijo tal cual y el llamador sigue con él.
    final p = pref.split('-');
    final ano = p.isNotEmpty ? int.tryParse(p[0]) : null;
    final mes = p.length > 1 ? int.tryParse(p[1]) : null;
    if (ano == null || mes == null) return pref;
    final d = DateTime(ano, mes + delta);
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}';
  }

  Future<void> _elegirDirecto(BuildContext context) async {
    // N141-01-06 (Neon, MEDIO confirmado): el diálogo es
    // dueño de su TextEditingController (_DialogoIrAMes):
    // antes se creaba aquí fuera y se liberaba tras el
    // await — si el selector salía del árbol con el
    // diálogo abierto (p. ej. el marco al detectar un
    // cambio de sesión), el dispose caía con el diálogo
    // aún montado («used after being disposed») y el
    // valor escrito se perdía sin «Ir».
    final elegido = await showDialog<String>(
      context: context,
      builder: (ctx) =>
          _DialogoIrAMes(prefInicial: pref, prefMaximo: prefMaximo),
    );
    if (elegido == null || !context.mounted) return;
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(elegido) ||
        elegido.compareTo(prefMaximo) > 0) {
      mostrarSnack(context,
          'Escribe el mes como AAAA-MM (p. ej. 2026-09) y que '
          'no sea futuro.',
          significado: SignificadoChip.alerta);
      return;
    }
    onCambio(elegido);
  }

  @override
  Widget build(BuildContext context) {
    final nombre = nombreMesDePref(pref);
    final rotulo = nombre.isEmpty
        ? nombre
        : '${nombre[0].toUpperCase()}${nombre.substring(1)}';
    return Row(
      children: [
        IconButton(
          tooltip: 'Mes anterior',
          // 1.50 (B10a-09): el chevron declara su suelo
          // de 48 EN el widget — su frontera con el
          // rótulo central (que ya lo declara desde
          // F2S-06) deja de ser invisible.
          constraints:
              const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => onCambio(_mover(-1)),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: InkWell(
            onTap: () => _elegirDirecto(context),
            // 1.48 (F2S-06): el rótulo tocable del
            // SelectorMes tiene 48 dp de alto mínimo.
            // 1.48 (F2S-17): el gesto se ANUNCIA — icono
            // de edición junto al rótulo y semántica de
            // botón con su destino.
            child: Semantics(
              button: true,
              label: 'Ir a un mes: $rotulo',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: AppEspacio.sm),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            rotulo,
                            style: AppTexto.titulo,
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(width: AppEspacio.xs),
                        Icon(Icons.edit_rounded,
                            size: 16,
                            color:
                                AppColores.textoSecundario(context)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Mes siguiente',
          // 1.50 (B10a-09): idem el anterior.
          constraints:
              const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: pref.compareTo(prefMaximo) >= 0
              ? null
              : () => onCambio(_mover(1)),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

/// N141-01-06: el diálogo «Ir a un mes» como widget
/// PROPIO, dueño de su TextEditingController: lo crea en
/// el estado y lo libera en `State.dispose()` — el
/// patrón de la casa (CampoFecha) —, así el controlador
/// vive exactamente lo que vive el diálogo, se cierre
/// como se cierre. Devuelve el texto escrito al pulsar
/// «Ir»; la validación del formato sigue en el llamador.
class _DialogoIrAMes extends StatefulWidget {
  const _DialogoIrAMes(
      {required this.prefInicial, required this.prefMaximo});

  final String prefInicial;

  /// 1.48 (F2S-17): el diálogo conoce el máximo — valida
  /// EN LÍNEA y la rejilla no ofrece meses futuros.
  final String prefMaximo;

  @override
  State<_DialogoIrAMes> createState() => _DialogoIrAMesState();
}

class _DialogoIrAMesState extends State<_DialogoIrAMes> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.prefInicial);
  late int _ano =
      int.tryParse(widget.prefInicial.split('-').first) ??
          ahoraHabana().year;
  String? _error;

  static const _meses = [
    'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
    'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
    'Diciembre',
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  // 1.50 (A7d-23): el año va SIEMPRE a 4 dígitos — el
  // llamador valida ^\d{4}- y un año <1000 componía un
  // prefijo que él mismo rechazaba.
  String _prefDe(int ano, int mes) =>
      '${ano.toString().padLeft(4, '0')}-'
      '${mes.toString().padLeft(2, '0')}';

  void _ir() {
    final texto = _ctrl.text.trim();
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(texto)) {
      // 1.48 (F2S-17): el error va JUNTO al campo y lo
      // tecleado se CONSERVA — antes el diálogo se cerraba
      // y un snack en la pantalla de detrás decía el
      // formato, perdiendo lo escrito.
      setState(() => _error =
          'Escribe el mes como AAAA-MM (p. ej. 2026-09).');
      return;
    }
    if (texto.compareTo(widget.prefMaximo) > 0) {
      setState(() => _error = 'Ese mes aún no llega.');
      return;
    }
    Navigator.pop(context, texto);
  }

  @override
  Widget build(BuildContext context) {
    final anoMax =
        int.tryParse(widget.prefMaximo.split('-').first) ??
            _ano;
    return DialogoApp(
      titulo: 'Ir a un mes',
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1.48 (F2S-17): la vía principal es la REJILLA
          // de meses en lenguaje natural — año con paso
          // ‹ › y cada mes un toque que cierra devolviendo
          // su AAAA-MM; los meses futuros no se ofrecen.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Año anterior',
                // 1.50 (B10a-10): el chevron de año declara
                // su suelo de 48, como su hermano del
                // SelectorMes (B10a-09); los chips de mes
                // ya declaran su padded desde B6b-10.
                constraints: const BoxConstraints(
                    minWidth: 48, minHeight: 48),
                // 1.50 (A7d-23): suelo del año — por debajo
                // de 1000 el prefijo deja de ser AAAA-MM.
                onPressed: _ano <= 1000
                    ? null
                    : () => setState(() => _ano--),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              // 1.50 (B6b-10): el año es un rótulo DENTRO
              // del diálogo, no su título — baja a
              // subtitulo (el título «Ir a un mes» ya va
              // en titulo vía DialogoApp).
              Text('$_ano', style: AppTexto.subtitulo),
              IconButton(
                tooltip: 'Año siguiente',
                // 1.50 (B10a-10): idem el anterior.
                constraints: const BoxConstraints(
                    minWidth: 48, minHeight: 48),
                onPressed: _ano >= anoMax
                    ? null
                    : () => setState(() => _ano++),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          Wrap(
            spacing: AppEspacio.sm,
            runSpacing: AppEspacio.sm,
            children: [
              for (var m = 1; m <= 12; m++)
                ChoiceChip(
                  // 1.50 (B6b-10): área táctil acolchada
                  // (padded, 48 dp) como en la hoja de
                  // monto hermana (F2S-06) — un SizedBox
                  // dentro del chip no la garantiza.
                  materialTapTargetSize:
                      MaterialTapTargetSize.padded,
                  label: Text(_meses[m - 1]),
                  // 1.50 (B5b-14): los chips de meses
                  // declaran sus colores (antes salían con
                  // los del framework, sin tematizar).
                  backgroundColor: AppColores.superficie(context),
                  selectedColor: AppColores.naranja
                      .withValues(alpha: AppOpacidad.seleccion),
                  checkmarkColor: AppColores.textoNaranja(context),
                  selected: _prefDe(_ano, m) == widget.prefInicial,
                  onSelected:
                      _prefDe(_ano, m).compareTo(widget.prefMaximo) > 0
                          ? null
                          : (_) => Navigator.pop(
                              context, _prefDe(_ano, m)),
                ),
            ],
          ),
          const SizedBox(height: AppEspacio.lg),
          CampoTexto(
            controller: _ctrl,
            etiqueta: 'Mes (AAAA-MM)',
            hint: '2026-09',
            teclado: TextInputType.datetime,
            errorText: _error,
          ),
        ],
      ),
      acciones: [
        BotonSecundario(
          texto: 'Cancelar',
          expandido: false,
          onPressed: () => Navigator.pop(context),
        ),
        BotonPrimario(
          texto: 'Ir',
          expandido: false,
          onPressed: _ir,
        ),
      ],
    );
  }
}

/// 1.49 (A8d-09): la ventana «Confirma la venta» con la
/// vista previa del comprobante, en UN sitio — la venta
/// rápida del detalle y la venta completa copiaban el
/// diálogo entero (título, burbuja del comprobante, aviso
/// de precio y acciones) y las copias ya divergían. Cada
/// flujo compone SU texto (y su aviso, con su formato de
/// precio) y esta función solo pinta la ventana, idéntica.
Future<bool> confirmarVentaConVistaPrevia(
  BuildContext context, {
  required String textoComprobante,
  required String? avisoPrecioDistinto,
  // 20×20 T3 · m035-03: aviso de posible duplicado,
  // plegado en esta misma confirmación.
  String? avisoDuplicado,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => DialogoApp(
      titulo: 'Confirma la venta',
      iconoTitulo: Icons.point_of_sale_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Revisa el comprobante tal y como lo recibirá el cliente:',
            style:
                AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              color: AppColores.comprobanteFondo,
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Text(
              textoComprobante.replaceAll('*', ''),
              // Color FIJO del comprobante: sobre el fondo
              // claro de la vista previa el texto heredado
              // del tema salía blanco en modo oscuro
              // (ilegible, campo 2026-12-03).
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.comprobanteTexto),
            ),
          ),
          if (avisoPrecioDistinto != null) ...[
            const SizedBox(height: 12),
            Text(
              avisoPrecioDistinto,
              style: AppTexto.cuerpo
                  .copyWith(color: AppColores.errorTexto(context)),
            ),
          ],
          if (avisoDuplicado != null) ...[
            const SizedBox(height: 12),
            Text(
              avisoDuplicado,
              style: AppTexto.cuerpo.copyWith(
                  color: AppColores.errorTexto(context),
                  fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        BotonPrimario(
          texto: 'Confirmar venta',
          onPressed: () => Navigator.pop(ctx, true),
          expandido: false,
        ),
      ],
    ),
  );
  return r == true;
}

/// 1.49 (A8d-11): la alerta «precio distinto al oficial» de
/// las ventas de suplemento, en UN sitio — la venta rápida
/// y la venta completa copiaban el contenedor entero; cada
/// flujo compone su etiqueta de precio (la rápida con el
/// formato de la casa del suplemento; la completa con la
/// conversión a la moneda de la venta cuando la hay).
Widget alertaPrecioDistintoSuplemento(String etiquetaPrecio) {
  return Padding(
    padding: const EdgeInsets.only(top: AppEspacio.sm),
    child: Container(
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.alerta.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: AppColores.alerta),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              'Vas a vender a un precio distinto al oficial '
              '($etiquetaPrecio). '
              'Quedarán registrados ambos precios para auditoría.',
              style: AppTexto.secundario,
            ),
          ),
        ],
      ),
    ),
  );
}

/// 1.49 (A8d-13): la fila de cliente de los buscadores de
/// venta de suplemento, en UN sitio — la venta rápida y la
/// venta completa copiaban la fila (avatar, nombre,
/// teléfono, marca «Protegido» y candado con su aviso al
/// tocar): la lógica de seguridad de protegidos vivía
/// duplicada. El llamador decide qué pasa al elegir un
/// cliente válido; al protegido siempre se le intercepta
/// con el aviso de la casa. [conIconoAlta] conserva el
/// icono «+» de la rápida; [paddingCero], su padding.
class FilaClienteBuscadorSuplemento extends StatelessWidget {
  final Map<String, dynamic> cliente;
  final void Function(Map<String, dynamic> cliente) alElegir;
  final bool conIconoAlta;
  final bool paddingCero;

  const FilaClienteBuscadorSuplemento({
    super.key,
    required this.cliente,
    required this.alElegir,
    this.conIconoAlta = false,
    this.paddingCero = false,
  });

  @override
  Widget build(BuildContext context) {
    final protegido = esVistaProtegida(cliente);
    final tel = '${cliente['telefono'] ?? ''}'.trim();
    return ListTile(
      // F2B-03: fila de elección ≥48 dp.
      minTileHeight: 56,
      contentPadding: paddingCero ? EdgeInsets.zero : null,
      leading: AvatarCliente(
          nombre: '${cliente['nombre'] ?? ''}',
          tamano: TamanoAvatar.s),
      title: Text('${cliente['nombre'] ?? ''}'),
      subtitle: Text(
          '${tel.isEmpty ? 'Sin teléfono' : tel}'
          '${protegido ? ' · Protegido' : ''}'),
      trailing: protegido
          ? const Icon(Icons.lock_rounded,
              color: AppColores.naranja)
          : (conIconoAlta
              ? const Icon(Icons.add_circle_outline_rounded,
                  color: AppColores.naranja)
              : null),
      onTap: () {
        if (protegido) {
          mostrarSnack(context, mensajeClienteProtegido,
              significado: SignificadoChip.alerta);
          return;
        }
        alElegir(cliente);
      },
    );
  }
}
