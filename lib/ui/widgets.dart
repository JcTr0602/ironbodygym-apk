/// Widgets compartidos.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'diseno.dart';
import 'componentes.dart';
import 'reparar_sync_screen.dart';
import '../estado_sync.dart';
import '../localdb.dart';
import '../sync.dart';
import '../tiempo.dart';

/// 1.28 (M1-C2): ¿el resumen de la última sincronización
/// («↑ N enviados · ↓ M nuevos» / «Sin cambios») se muestra
/// como protagonista del banner? Solo recién terminado
/// (< 30 s): el banner CUENTA el resultado al terminar y
/// después el subtítulo vuelve a su texto normal, con la
/// transición suave del AnimatedSwitcher. Función pura.
bool resumenBannerProtagonista({
  required String? resumen,
  required DateTime? resumenHora,
  required DateTime ahora,
}) {
  if (resumen == null || resumen.isEmpty || resumenHora == null) {
    return false;
  }
  final edad = ahora.difference(resumenHora);
  return !edad.isNegative && edad < const Duration(seconds: 30);
}

/// 1.29 (Oleada 5, D-04): la variante visual del banner
/// según la foto del motor. Es la MISMA partición que el
/// build pintaba a mano (fase + las tres dimensiones de
/// reposo), extraída a función pura para fijar por test
/// el gradiente y la letra de cada estado.
enum VarianteBanner {
  enviando,
  descargando,
  fotos,
  error,
  sinConexion,
  pendientes,
  novedades,
  sinSincronizar,
  // SYNC-12 (1.35): la foto no pudo verificar las novedades
  // (lectura de watermark/server_seq fallida): ni «hay
  // cambios» ni «al día» — el estado no se sabe.
  sinVerificar,
  alDia,
}

/// PURO: la variante de una foto del motor.
///
/// SYNC-12 (1.35): la partición con los neutros del
/// triestado — `enLinea` null NO es sinConexion (solo el
/// false comprobado lo es) y `hayNovedades` null NO es
/// alDia: con sync previa cae en [VarianteBanner.sinVerificar].
/// El aviso persistido (un error CONOCIDO) manda sobre el
/// «sin verificar» (un estado desconocido).
VarianteBanner varianteBannerDe(SyncStatus s) {
  // P-GES-12 (1.48): la variante DERIVA del mapeo canónico
  // único (lib/estado_sync.dart): la precedencia ya no vive
  // escrita a mano en esta superficie.
  if (s.phase == SyncPhase.uploading) return VarianteBanner.enviando;
  if (s.phase == SyncPhase.downloading) {
    return VarianteBanner.descargando;
  }
  if (s.phase == SyncPhase.photos) return VarianteBanner.fotos;
  final r = mapearEstadoSync(fotoEstadoDeSyncStatus(s));
  return switch (r.estado) {
    EstadoSyncCanonico.errorVivo ||
    EstadoSyncCanonico.avisoPersistido =>
      VarianteBanner.error,
    EstadoSyncCanonico.sinConexion => VarianteBanner.sinConexion,
    EstadoSyncCanonico.porSubir ||
    EstadoSyncCanonico.fueraColaFallos =>
      VarianteBanner.pendientes,
    EstadoSyncCanonico.novedades ||
    EstadoSyncCanonico.fueraColaSinLeer =>
      VarianteBanner.novedades,
    EstadoSyncCanonico.sinVerificar => s.lastOk == null
        ? VarianteBanner.sinSincronizar
        : VarianteBanner.sinVerificar,
    EstadoSyncCanonico.alDia => VarianteBanner.alDia,
    EstadoSyncCanonico.enCurso => VarianteBanner.enviando,
  };
}

/// 1.30 (Oleada D2, UI130-07): el NIVEL del lenguaje
/// único de sync al que pertenece cada variante. La
/// jerarquía de la auditoría: la píldora (nivel 1) vive
/// siempre en la cabecera; el banner global solo existe
/// si pide algo — fila neutra compacta (nivel 2) — o si
/// es error, que se dice con la tira compacta de error
/// (1.38, G10: hasta la 1.37.1 era un `AvisoEstado`
/// sólido de ~200 dp, cazado por Jc en campo como
/// «cartel gigante» invasivo); «al día» no ocupa banda
/// en ninguna pantalla. El detalle completo es la Cola
/// (nivel 3). Mapa fijado por test ANTES de tocar las
/// pantallas (exigencia de la auditoría); el motor de
/// sync no se toca.
enum NivelBanner { ninguno, filaNeutra, avisoError }

/// PURO: el texto de la tira de error del banner
/// (1.38, G10). ARGON-FICHA-COMP: con error VIVO
/// manda la CAUSA (el mensaje del error) — el
/// prefijo «No se pudo sincronizar · » se comía el
/// ancho útil de la tira a 360 dp y la causa
/// quedaba en «No hay conex…»; el icono rojo y
/// «Reintentar» ya dicen que no se pudo. Sin
/// error vivo (aviso persistido), «título ·
/// subtítulo» de siempre.
String textoTiraErrorBanner(SyncStatus s,
    {required String titulo, required String? subtitulo}) {
  if (s.phase == SyncPhase.error && s.lastError != null) {
    return s.lastError!.mensaje;
  }
  if (subtitulo == null || subtitulo.isEmpty) return titulo;
  return '$titulo · $subtitulo';
}

/// PURO: el nivel de cada variante del banner.
NivelBanner nivelBannerDe(VarianteBanner v) {
  switch (v) {
    case VarianteBanner.alDia:
      return NivelBanner.ninguno;
    case VarianteBanner.error:
      return NivelBanner.avisoError;
    case VarianteBanner.enviando:
    case VarianteBanner.descargando:
    case VarianteBanner.fotos:
    case VarianteBanner.sinConexion:
    case VarianteBanner.pendientes:
    case VarianteBanner.novedades:
    case VarianteBanner.sinSincronizar:
    case VarianteBanner.sinVerificar:
      return NivelBanner.filaNeutra;
  }
}

/// PURO: el color del estado en el lenguaje nuevo. Lo
/// llevan el icono y el progreso de la fila neutra; el
/// texto va en los tokens de texto de siempre (la letra
/// sobre gradiente de D-04 desaparece con el gradiente).
Color colorEstadoBanner(VarianteBanner v) {
  switch (v) {
    case VarianteBanner.enviando:
      return AppColores.alerta;
    case VarianteBanner.descargando:
      return AppColores.info;
    case VarianteBanner.fotos:
      return AppColores.info;
    case VarianteBanner.error:
      return AppColores.error;
    case VarianteBanner.sinConexion:
      return AppColores.alertaOscuro;
    case VarianteBanner.pendientes:
      return AppColores.alerta;
    case VarianteBanner.novedades:
      return AppColores.info;
    case VarianteBanner.sinSincronizar:
      return AppColores.alertaOscuro;
    case VarianteBanner.sinVerificar:
      return AppColores.alertaOscuro;
    case VarianteBanner.alDia:
      return AppColores.exito;
  }
}

/// Franja de estado de sincronización (visible en todas las pantallas).
///
/// 1.30 (Oleada D2, UI130-07): el nivel 2 del lenguaje
/// único de sync. En «al día» no ocupa banda (devuelve
/// shrink); si pide algo, es una fila neutra compacta
/// con el color del estado solo en el icono y el
/// progreso; si es error, una tira compacta de 48 dp
/// con el aviso en una línea, «Reintentar» y el detalle
/// al tocarla (1.38, G10). Toca para sincronizar (en
/// reposo) o para ver el desglose (en curso). La
/// píldora de la cabecera es el nivel 1 y la Cola el
/// nivel 3.
@Deprecated('retirada: la sync se dice una sola vez, con el icono de cabecera. '
    'La superficie vigente es IconoSyncCabecera; no usar en '
    'pantallas nuevas. Los usos vivos se retiran en los lotes '
    'de cada pantalla (GC-2).')
class SyncBanner extends StatefulWidget {
  /// Variante compacta de una línea para formularios.
  final bool compact;

  /// Alcance de sincronización (scope de SyncScope). Si se indica, al
  /// tocar el banner se ejecuta sincronizarScope(alcance) en vez del
  /// sync completo: el push sigue siendo global, solo el pull se limita
  /// a la categoría visible (v1.3.5, luz verde de Argón).
  final String? alcance;

  /// 1.26 (auditoría de botones, BAJA): aviso al terminar
  /// el ciclo que ESTE banner disparó. Antes el banner
  /// sincronizaba «a la sorda» y la pantalla quedaba con
  /// los datos viejos en pantalla (Suplementos era el
  /// caso: el catálogo no se recargaba tras el banner).
  final VoidCallback? alTerminarSync;

  const SyncBanner(
      {super.key, this.compact = false, this.alcance, this.alTerminarSync});

  @override
  State<SyncBanner> createState() => _SyncBannerState();
}

class _SyncBannerState extends State<SyncBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _giro;

  /// 1.36 H-B1 (136-364): el expandido es POR VARIANTE —
  /// el desglose de pendientes no comparte bandera con
  /// ningún otro estado. (El detalle del error ya no se
  /// despliega aquí: vive en RepararSyncScreen, al que
  /// lleva el toque de la tira de error — 1.38, G10.)
  bool _expandidoPendientes = false;

  // 1.49 (A7e-01): la consulta del desglose se crea UNA
  // vez por expansión — antes el FutureBuilder recibía
  // pendingByType() creado EN el build y cada emisión
  // del StreamBuilder durante una subida relanzaba la
  // consulta entera.
  Future<Map<String, int>>? _futuroPendientes;

  @override
  void initState() {
    super.initState();
    _giro = AnimationController(
        // 1.35 (UI-13): período del giro en bucle, no una
        // transición: fuera de los tokens a propósito.
        vsync: this,
        duration: const Duration(seconds: 2));
  }

  @override
  void dispose() {
    _giro.dispose();
    super.dispose();
  }

  /// Dispara el ciclo (por alcance o completo) y, si la
  /// pantalla lo pidió, la avisa al terminar.
  void _dispararSync() {
    final alc = widget.alcance;
    final Future<void> ciclo = alc != null
        ? SyncEngine.instance.sincronizarScope(alc).then((_) {})
        : SyncEngine.instance.run().then((_) {});
    final cb = widget.alTerminarSync;
    if (cb != null) {
      // El aviso corre igual si el ciclo falló (la
      // pantalla recarga y muestra lo que haya), y el
      // error del ciclo no queda flotando como error
      // asíncrono no manejado (autoauditoría 1.26).
      unawaited(ciclo.then((_) => cb(), onError: (Object _) => cb()));
    } else {
      // 1.50 (A7e-21): sin aviso al terminar (casi todos
      // los llamadores), el futuro derivado también lleva
      // su onError — antes quedaba flotando y un ciclo
      // fallido salía como error asíncrono no manejado.
      unawaited(ciclo.then((_) {}, onError: (Object _) {}));
    }
  }

  String _etiqueta(String tipo, int n) {
    final plural = n == 1 ? '' : 'es';
    switch (tipo) {
      case 'inscribir':
        return '$n inscripción$plural';
      case 'pago_mensual':
        return '$n pago$plural';
      case 'pago_diario':
        return '$n diario$plural';
      case 'foto':
        return '$n foto$plural';
      default:
        // 1.48 (F2S-08): un tipo sin nombre en la tabla
        // no enseña su clave interna cruda al usuario —
        // cae al genérico «cambio(s)».
        return '$n cambio$plural';
    }
  }

  // 1.48 (F2S-08): UN solo formato «hace» en la app —
  // el de lib/tiempo.dart (con la diferencia por
  // instantes); esta copia local y la de
  // estadoSyncCabecera quedan delegadas en él.
  String _hace(DateTime? fecha) => hace(fecha);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: SyncEngine.instance.statusStream,
      // v1.8.0: nacer con el último estado real del motor, no con
      // el vacío (pending=0 → «Al día» fantasma hasta el próximo
      // _emit; el stream broadcast no tiene replay).
      initialData: SyncEngine.instance.currentStatus,
      builder: (ctx, snap) {
        final s = snap.data!;
        // 1.30 (Oleada D2, UI130-07): el lenguaje único —
        // la variante fija el NIVEL (mapa puro, fijado por
        // test antes de tocar pantallas): «al día» no
        // ocupa banda; el error es la tira compacta de
        // error (1.38, G10); todo lo que pide algo es una
        // fila neutra compacta con el color solo en icono
        // y progreso.
        final variante = varianteBannerDe(s);
        final nivel = nivelBannerDe(variante);
        if (nivel == NivelBanner.ninguno) {
          return const SizedBox.shrink();
        }
        final color = colorEstadoBanner(variante);
        IconData icono;
        String titulo;
        String? subtitulo;
        switch (s.phase) {
          case SyncPhase.uploading:
            icono = Icons.sync_rounded;
            titulo = 'Enviando tus cambios';
            subtitulo = s.detalle;
            break;
          case SyncPhase.downloading:
            icono = Icons.cloud_download_rounded;
            titulo = 'Descargando datos';
            subtitulo = s.detalle;
            break;
          case SyncPhase.photos:
            icono = Icons.photo_camera_rounded;
            titulo = 'Subiendo fotos';
            subtitulo = s.detalle;
            break;
          case SyncPhase.error:
            icono = Icons.error_outline_rounded;
            titulo = 'No se pudo sincronizar';
            subtitulo = s.lastError?.mensaje;
            break;
          case SyncPhase.idle:
            // v1.2.5 (D11): frase en lenguaje humano según 3 dimensiones.
            titulo = s.frase;
            if (s.enLinea == false) {
              icono = Icons.cloud_off_rounded;
              // v1.2.5 (D12): guardado vs sincronizado, sin tecnicismos.
              subtitulo = s.ultimoGuardado != null
                  ? 'Guardado en este teléfono ${_hace(s.ultimoGuardado)}'
                  : 'Toca para intentar de nuevo';
            } else if (s.pending > 0) {
              icono = Icons.schedule_rounded;
              // v1.2.6 (Gemini): prioriza lo pendiente sobre el último sync.
              final nCambios =
                  '${s.pending} cambio${s.pending == 1 ? '' : 's'}';
              subtitulo = s.ultimoSincronizado != null
                  ? '$nCambios listos para subir · Último respaldo ${_hace(s.ultimoSincronizado)}'
                  : '$nCambios listos para subir';
            } else if (s.hayNovedades == true) {
              icono = Icons.cloud_download_rounded;
              titulo = 'Hay cambios nuevos';
              subtitulo = 'Toca para descargar';
            } else if (s.lastOk == null) {
              // v1.1.1: nunca se ha sincronizado: no decir \"Todo al día\"
              icono = Icons.cloud_off_rounded;
              titulo = 'Sin sincronizar';
              subtitulo = 'Toca para sincronizar';
            } else if (variante == VarianteBanner.error) {
              // Yunque 3.34 (K1-1): A-3 del Y2 hizo que el
              // idle con error PERSISTIDO (avisoSyncCorto)
              // pinte la cáscara de error, pero esta
              // composición seguía cayendo en la rama «al
              // día» de abajo: cáscara roja con título
              // «Todo guardado y sincronizado», icono check
              // y subtítulo de éxito — contradicción DENTRO
              // del banner (la píldora de la misma cabecera
              // sí decía el aviso). Aquí la variante manda:
              // título = el aviso, icono de problema de
              // sync y subtítulo = la hora del aviso, con
              // el mismo formato `hace(...)` de la píldora.
              // Vale para el modo completo (AvisoEstado) y
              // para el compacto, que compone de estas
              // mismas variables antes del bloque de error.
              icono = Icons.sync_problem_rounded;
              titulo = s.avisoSyncCorto!;
              final haceAviso =
                  s.avisoSyncTs == null ? '' : hace(s.avisoSyncTs!);
              subtitulo =
                  haceAviso.isEmpty || haceAviso == 'nunca' ? null : haceAviso;
            } else if (variante == VarianteBanner.sinVerificar) {
              // SYNC-12 (1.35): la foto no pudo leer las
              // novedades — el banner lo declara en vez de
              // caer en la rama «al día» de abajo (que era
              // exactamente el falso verde del sitio 1).
              icono = Icons.help_outline_rounded;
              titulo = 'Sin verificar';
              subtitulo = 'Toca para sincronizar';
            } else {
              // Variante «al día»: el nivel ya devolvió
              // shrink arriba; esta rama es inalcanzable
              // (el idle con aviso persistido se compone en
              // la rama K1-1 de arriba) y se conserva solo
              // por exhaustividad del switch de fases.
              icono = Icons.check_circle_outline_rounded;
              subtitulo =
                  'Sincronizado ${_hace(s.ultimoSincronizado ?? s.lastOk)}';
            }
            break;
        }
        final enProgreso = s.phase == SyncPhase.uploading ||
            s.phase == SyncPhase.downloading ||
            s.phase == SyncPhase.photos;
        final esError = variante == VarianteBanner.error;
        // 1.48 (F2S-08): el giro del banner respeta
        // «Reducir movimiento» (disableAnimationsOf),
        // como ya hacía el icono de cabecera.
        // 1.50 (A7e-19): la parada ya no exige
        // !enProgreso — activar «reducir movimiento» A
        // MITAD de una sync también detiene el giro (antes
        // la condición dejaba el ticker corriendo hasta
        // que la sync terminara).
        final reducirMovBanner = MediaQuery.disableAnimationsOf(context);
        if (enProgreso && !_giro.isAnimating && !reducirMovBanner) {
          _giro.repeat();
        } else if ((!enProgreso || reducirMovBanner) &&
            _giro.isAnimating) {
          _giro.stop();
        }
        final pct =
            s.progreso == null ? null : '${(s.progreso! * 100).round()}%';
        // Variante compacta: una línea neutra, sin
        // subtítulo ni progreso (mismo lenguaje que la
        // fila completa, sin gradiente).
        if (widget.compact) {
          return Container(
            margin: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.xs),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadio.md),
              onTap: () {
                if (enProgreso) return;
                _dispararSync();
              },
              // 1.23 B11: la píldora medía ~32 de alto; el área
              // tocable sube a 48 con la píldora (icono y
              // texto) intacta y centrada.
              child: SizedBox(
                height: 48,
                child: Center(
                  widthFactor: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      // 1.36 H-B1 (136-365): en error, la
                      // compacta lleva la forma del error
                      // (tinte y borde del estado), no el
                      // chip neutro de siempre.
                      color: esError
                          ? color.withValues(alpha: 0.10)
                          : Theme.of(context).cardColor,
                      border: Border.all(
                          color:
                              esError ? color : Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(AppRadio.md),
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.md, vertical: AppEspacio.sm),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RotationTransition(
                          turns: enProgreso
                              ? _giro
                              : const AlwaysStoppedAnimation(0),
                          child: Icon(icono, color: color, size: 16),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          // 1.36 (136-307/317): la palabra de
                          // estado no se elide por ancho.
                          child: Text(titulo,
                              style: AppTexto.metadato
                                  .copyWith(fontWeight: FontWeight.w600),
                              maxLines: 2),
                        ),
                        if (pct != null) ...[
                          const SizedBox(width: 8),
                          // 1.36 H-B1 (136-367): el porcentaje
                          // va en color de texto; el color del
                          // estado queda en icono y barra.
                          Text(pct,
                              style: AppTexto.metadato
                                  .copyWith(fontWeight: FontWeight.bold)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        // Nivel error: TIRA compacta (1.38, G10 — campo
        // 2026-11-20). Hasta la 1.37.1 el error se decía
        // con un AvisoEstado sólido que en la ficha medía
        // ~200 dp con sus acciones apiladas: Jc lo cazó
        // en campo como «cartel gigante» invasivo sobre
        // el contenido de la pantalla. Ahora el error se
        // dice en UNA fila tenue de 48 dp, con la misma
        // forma que la compacta en error (1.36 H-B1:
        // tinte y borde del estado): el aviso y su hora
        // en una línea con elipsis, «Reintentar» como
        // acción compacta (el mismo _dispararSync) y el
        // detalle («Ver qué quedó») al tocar la tira, que
        // abre la misma RepararSyncScreen de siempre —
        // el texto completo del error y su guía viven
        // allí, no desplegados en cada pantalla.
        if (esError) {
          final textoTira =
              textoTiraErrorBanner(s, titulo: titulo, subtitulo: subtitulo);
          return Container(
            margin: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.xs),
            child: Material(
              color: color.withValues(alpha: 0.10),
              // El borde va en la FORMA del Material (se
              // pinta dentro de sus límites): en la
              // decoración del Container interior sumaba
              // 2 dp de layout y la tira pasaba de su
              // presupuesto G10/G13 (≤56 con márgenes).
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadio.md),
                side: BorderSide(color: color.withValues(alpha: 0.45)),
              ),
              child: InkWell(
                customBorder: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadio.md),
                ),
                onTap: () => Navigator.of(ctx).push(
                  RutaIron(builder: (_) => const RepararSyncScreen()),
                ),
                child: Container(
                  // ARGON-FICHA-COMP (G10): mínimo, no
                  // fijo — con la fuente grande la tira
                  // crece en vez de recortar el texto.
                  constraints: const BoxConstraints(minHeight: 48),
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppEspacio.md),
                  child: Row(
                    children: [
                      Icon(icono, color: color, size: 18),
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(
                        child: Text(textoTira,
                            style: AppTexto.metadato
                                .copyWith(fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                      TextButton(
                        onPressed: _dispararSync,
                        style: TextButton.styleFrom(
                          foregroundColor: color,
                          // ARGON-FICHA-COMP (G10): el
                          // objetivo de la casa, 48 dp con
                          // acolchado — la tira lo admite
                          // porque su borde ya no suma
                          // layout (vive en la forma del
                          // Material) y el total queda en
                          // su presupuesto de ≤56.
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.sm),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        child: const Text('Reintentar'),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          // ARGON-FICHA-COMP (G10): el
                          // chevron anuncia su destino (es
                          // de la tira, no de «Reintentar»).
                          semanticLabel: 'Ver qué quedó sin subir',
                          color: AppColores.textoSecundario(ctx)
                              .withValues(alpha: 0.7),
                          size: 18),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        // Nivel 2: fila neutra compacta — superficie de
        // tarjeta con borde, el color del estado solo en
        // el icono y en el progreso.
        return Container(
          margin: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md, vertical: AppEspacio.sm),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(AppRadio.lg),
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadio.lg),
            onTap: () {
              if (enProgreso) {
                // En curso, el toque despliega el desglose
                // de pendientes (136-364: y el desglose se
                // pinta también en curso — algo real).
                setState(() {
                  _expandidoPendientes = !_expandidoPendientes;
                  // 1.49 (A7e-01): al expandir nace la
                  // consulta; al plegar se descarta.
                  _futuroPendientes = _expandidoPendientes
                      ? LocalDb.instance.pendingByType()
                      : null;
                });
              } else {
                _dispararSync();
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.lg, vertical: AppEspacio.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      RotationTransition(
                        turns: enProgreso
                            ? _giro
                            : const AlwaysStoppedAnimation(0),
                        child: Icon(icono, color: color, size: 24),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(titulo,
                                style: AppTexto.cuerpo
                                    .copyWith(fontWeight: FontWeight.bold),
                                // 1.27 (error gráfico de campo):
                                // el título a UNA línea siempre
                                // (el detalle vive en el
                                // subtítulo): la fila no cambia
                                // de altura entre estados.
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            // 1.48 (F2S-08): fuera la
                            // reserva de 17 dp sin
                            // subtítulo — la fila ocupa lo
                            // que pinta (el coste aceptado:
                            // la altura puede variar entre
                            // fases con y sin subtítulo).
                            AnimatedSwitcher(
                              duration: AppMovimiento.larga,
                              child: Text(
                                subtitulo ?? '',
                                key: ValueKey<String>(subtitulo ?? ''),
                                style: AppTexto.metadato.copyWith(
                                    color: AppColores.textoSecundario(context)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (pct != null)
                        // 1.36 H-B1 (136-367): porcentaje en
                        // color de texto.
                        Text(pct, style: AppTexto.titulo),
                      if (!enProgreso)
                        Icon(Icons.chevron_right_rounded,
                            color: AppColores.textoSecundario(context)
                                .withValues(alpha: 0.7),
                            size: 20),
                    ],
                  ),
                  if (enProgreso) ...[
                    const SizedBox(height: AppEspacio.sm),
                    TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0, end: s.progreso ?? 0),
                      duration: AppMovimiento.larga,
                      builder: (c, v, _) => ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: s.progreso == null ? null : v,
                          backgroundColor: color.withValues(alpha: 0.15),
                          valueColor: AlwaysStoppedAnimation<Color>(color),
                          minHeight: 6,
                        ),
                      ),
                    ),
                  ],
                  if (_expandidoPendientes && s.pending > 0)
                    FutureBuilder<Map<String, int>>(
                      future:
                          _futuroPendientes ?? LocalDb.instance.pendingByType(),
                      builder: (c2, s2) {
                        final det = (s2.data ?? {})
                            .entries
                            .map((e) => _etiqueta(e.key, e.value))
                            .join(' · ');
                        if (det.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          // 1.48 (F2S-08): el detalle
                          // expandido se alinea con su
                          // título (icono 24 + separación
                          // 10 = 34), como el resto del kit.
                          padding: const EdgeInsets.only(
                              left: 34, top: AppEspacio.sm),
                          child: Text(det,
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.textoSecundario(context))),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> copiar(BuildContext context, String texto) async {
  // 1.50 (A7e-21): el portapapeles puede fallar (canal de
  // plataforma) y la excepción ya no se propaga en
  // silencio al llamador: se avisa de que no se copió.
  try {
    await Clipboard.setData(ClipboardData(text: texto));
  } catch (_) {
    if (context.mounted) {
      mostrarSnack(context, 'No se pudo copiar',
          significado: SignificadoChip.error);
    }
    return;
  }
  if (context.mounted) {
    // 1.48 (F2S-08): el aviso dice a DÓNDE fue el texto.
    mostrarSnack(context, 'Copiado al portapapeles');
  }
}

// ---------------------------------------------------------------------------
// 1.35 (CAMPO-4 + M-6): el estado de sync como ICONO de
// cabecera junto a la lupa — la petición literal de Jc
// («convertirla en algún iconito al lado de la lupa»). La
// palabra no desaparece: vive en la descripción del icono
// (tooltip/semántica) y el detalle completo, a un toque.
// La precedencia de estados es LA MISMA de la píldora
// (SYNC-12): el error persistido manda sobre el verde, y
// sin lectura hecha el estado es neutro «Sin verificar»,
// jamás un verde falso.
// ---------------------------------------------------------------------------

/// P-GES-12 (1.48): la foto primitiva de un SyncStatus
/// para el mapeo canónico, compartida por las superficies.
FotoEstadoSync fotoEstadoDeSyncStatus(SyncStatus s) => (
      faseError: s.phase == SyncPhase.error,
      faseEnCurso: s.phase == SyncPhase.uploading ||
          s.phase == SyncPhase.downloading ||
          s.phase == SyncPhase.photos,
      enLinea: s.enLinea,
      pendientes: s.pending,
      fueraColaFallos: s.fueraColaFallos,
      fueraColaRutinarios: s.fueraColaRutinarios,
      fueraColaSinLeer: s.fueraColaSinLeer,
      hayNovedades: s.hayNovedades,
      hayAvisoPersistido: s.avisoSyncCorto != null,
      huboSyncBuena: s.lastOk != null,
    );

/// Estado de sync para la cabecera, como función pura:
/// icono, color, la frase completa y los pendientes.
({IconData icono, Color color, String texto, int pendientes})
    estadoSyncCabecera(SyncStatus s, {required DateTime ahora}) {
  // 1.48 (F2S-08): el formato «hace» es el único de
  // lib/tiempo.dart; la copia local (haceTxt) desaparece.
  // Los llamadores ya trataban 'nunca' como vacío.
  String haceTxt(DateTime? f) => hace(f);

  // P-GES-12 (1.48): la precedencia sale del mapeo canónico
  // único (lib/estado_sync.dart); esta superficie solo pone
  // icono, color y el texto completo de cada estado.
  final enProgreso = s.phase == SyncPhase.uploading ||
      s.phase == SyncPhase.downloading ||
      s.phase == SyncPhase.photos;
  final r = mapearEstadoSync(fotoEstadoDeSyncStatus(s));
  switch (r.estado) {
    case EstadoSyncCanonico.errorVivo:
      return (
        icono: Icons.error_outline_rounded,
        color: AppColores.error,
        texto: 'Error de sincronización',
        pendientes: 0,
      );
    case EstadoSyncCanonico.enCurso:
      return (
        icono: Icons.sync_rounded,
        color: AppColores.alerta,
        texto: 'Sincronizando…',
        pendientes: s.pending,
      );
    case EstadoSyncCanonico.sinConexion:
      return (
        icono: Icons.cloud_off_rounded,
        color: AppColores.alertaOscuro,
        texto: 'Sin conexión',
        pendientes: 0,
      );
    case EstadoSyncCanonico.porSubir:
      final n = s.pending + s.fueraColaRutinarios;
      return (
        icono: Icons.schedule_rounded,
        color: AppColores.alerta,
        texto: '$n por subir',
        pendientes: n,
      );
    case EstadoSyncCanonico.fueraColaFallos:
      return (
        icono: Icons.sync_problem_rounded,
        color: AppColores.alerta,
        texto: '${s.fueraCola} por atender fuera de la cola',
        pendientes: s.fueraCola,
      );
    case EstadoSyncCanonico.novedades:
    case EstadoSyncCanonico.fueraColaSinLeer:
      return (
        icono: Icons.cloud_download_rounded,
        color: AppColores.alerta,
        texto: 'Hay novedades por bajar',
        pendientes: 0,
      );
    case EstadoSyncCanonico.avisoPersistido:
      final h = haceTxt(s.avisoSyncTs);
      return (
        icono: Icons.sync_problem_rounded,
        color: AppColores.alerta,
        texto: h.isEmpty || h == 'nunca'
            ? s.avisoSyncCorto!
            : '${s.avisoSyncCorto} · $h',
        pendientes: 0,
      );
    case EstadoSyncCanonico.sinVerificar:
      return (
        icono: Icons.help_outline_rounded,
        color: AppColores.alertaOscuro,
        texto: 'Sincronización sin verificar',
        pendientes: 0,
      );
    case EstadoSyncCanonico.alDia:
      final protagonista = resumenBannerProtagonista(
          resumen: s.ultimoResumen,
          resumenHora: s.ultimoResumenHora,
          ahora: ahora);
      if (protagonista) {
        return (
          icono: Icons.check_circle_outline_rounded,
          color: AppColores.exito,
          texto: s.ultimoResumen!,
          pendientes: 0,
        );
      }
      final ultimo = s.ultimoSincronizado ?? s.lastOk;
      final h = haceTxt(ultimo);
      return (
        icono: Icons.check_circle_outline_rounded,
        color: AppColores.exito,
        texto: h.isEmpty || h == 'nunca' ? 'Al día' : 'Al día · $h',
        pendientes: 0,
      );
  }
}

/// El icono de estado de sync de la cabecera: pulsa
/// cuando los pendientes CRECEN (algo se acaba de
/// guardar, la pieza premium 8 que la píldora llevaba),
/// gira mientras sincroniza y enseña la cifra de
/// pendientes como insignia. El toque abre el detalle
/// (el mismo destino que tenía la píldora).
///
/// 1.49.1 (campo de Jc, 2026-12-12): la PALABRA del
/// estado YA NO va escrita junto al icono en la fila.
/// P-GES-12 (1.48) la añadió ahí y su forma larga
/// («Falló la sincronización», ~118 dp a 11 sp) era un
/// coste rígido que la fila pagaba con su único
/// elemento flexible — la zona de identidad —: con el
/// aviso persistido, el avatar/menú colapsaba a ancho
/// cero y desaparecía de la portada del dueño (la
/// misma clase de pérdida que F2S-18 causó con el
/// botón de actividad). La palabra vive ahora en
/// [BandaSyncCabecera], bajo la cabecera y solo en los
/// estados persistentes; la frase completa sigue en el
/// tooltip de este botón (su etiqueta semántica). El
/// estado se sigue diciendo UNA sola vez: icono aquí,
/// palabra en la banda, detalle a un toque.
class IconoSyncCabecera extends StatefulWidget {
  final VoidCallback onTap;

  /// Fuente del estado. Por defecto, la del motor
  /// ([SyncEngine]). Inyectable en tests, como la de
  /// PieVersionVisible: el singleton no se puede
  /// re-sembrar por test.
  final Stream<SyncStatus>? flujo;

  /// Estado inicial del StreamBuilder. Por defecto, el
  /// último estado real del motor. Inyectable en tests
  /// junto a [flujo].
  final SyncStatus? estadoInicial;

  const IconoSyncCabecera(
      {super.key, required this.onTap, this.flujo, this.estadoInicial});

  @override
  State<IconoSyncCabecera> createState() => _IconoSyncCabeceraState();
}

class _IconoSyncCabeceraState extends State<IconoSyncCabecera>
    with TickerProviderStateMixin {
  late final AnimationController _pulso = AnimationController(
    vsync: this,
    duration: AppMovimiento.larga,
  );
  late final Animation<double> _escala = TweenSequence<double>([
    TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.18)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 40),
    TweenSequenceItem(
        tween: Tween(begin: 1.18, end: 1.0)
            .chain(CurveTween(curve: Curves.elasticOut)),
        weight: 60),
  ]).animate(_pulso);
  late final AnimationController _giro = AnimationController(
    vsync: this,
    // 1.35 (UI-13): período del giro en bucle, no una
    // transición: fuera de los tokens a propósito. Es el
    // SEGUNDO giro con este período (el primero es el del
    // banner, arriba en este archivo) y el sexto literal
    // superviviente del contrato — documentado aquí y en
    // su test en la corrección de la reconciliación.
    duration: const Duration(seconds: 2),
  );
  StreamSubscription<SyncStatus>? _sub;
  Timer? _ticFrescura;
  int _pendientesVistos = -1;
  bool _girando = false;

  @override
  void initState() {
    super.initState();
    // 1.48 (F2S-08): el texto «hace X» de la cabecera se
    // refresca solo cada minuto — antes quedaba congelado
    // hasta el siguiente evento del motor.
    _ticFrescura = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    _pendientesVistos =
        (widget.estadoInicial ?? SyncEngine.instance.currentStatus).pending;
    _sub = (widget.flujo ?? SyncEngine.instance.statusStream).listen((s) {
      if (!mounted) return;
      // E3 (C9-01): con el movimiento reducido (ajuste de
      // la app o del sistema, ya fusionados en el
      // MediaQuery de la raíz) el pulso NO se dispara —
      // el giro ya lo respetaba; la escala, no.
      if (_pendientesVistos >= 0 &&
          s.pending > _pendientesVistos &&
          !MediaQuery.disableAnimationsOf(context)) {
        _pulso.forward(from: 0);
      }
      _pendientesVistos = s.pending;
      final gira = s.phase == SyncPhase.uploading ||
          s.phase == SyncPhase.downloading ||
          s.phase == SyncPhase.photos;
      if (gira != _girando) {
        _girando = gira;
        // 1.50 (A7e-19): con «reducir movimiento» activo
        // el giro NO arranca — antes el listener lo ponía
        // a repetir y el ticker corría invisible (build
        // omitía la rotación) quemando batería/CPU.
        if (gira && !MediaQuery.disableAnimationsOf(context)) {
          _giro.repeat();
        } else {
          _giro.stop();
          _giro.value = 0;
        }
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ticFrescura?.cancel();
    _pulso.dispose();
    _giro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reducido = MediaQuery.disableAnimationsOf(context);
    // 1.50 (A7e-19): si «reducir movimiento» se activa con
    // el giro ya en marcha (sin evento nuevo del motor que
    // pase por el listener), el ticker se detiene aquí.
    if (reducido && _giro.isAnimating) {
      _giro.stop();
      _giro.value = 0;
    }
    return StreamBuilder<SyncStatus>(
      stream: widget.flujo ?? SyncEngine.instance.statusStream,
      initialData: widget.estadoInicial ?? SyncEngine.instance.currentStatus,
      builder: (ctx, snap) {
        final e = estadoSyncCabecera(snap.data!, ahora: ahoraHabana());
        // Solo gira el GLIFO de sincronizar (no el botón
        // ni su insignia).
        Widget glifo = Icon(e.icono, color: e.color);
        if (e.icono == Icons.sync_rounded && !reducido) {
          glifo = RotationTransition(turns: _giro, child: glifo);
        }
        // 1.48 (F2S-08): la escala del pulso va SOLO
        // sobre el glifo — antes escalaba el botón
        // entero, su insignia y el área táctil.
        if (!reducido) {
          glifo = ScaleTransition(scale: _escala, child: glifo);
        }
        Widget icono = glifo;
        if (e.pendientes > 0) {
          icono = Badge(
            isLabelVisible: true,
            label: Text('${e.pendientes}',
                style: AppTexto.conTabulares(AppTexto.minuscula)),
            child: icono,
          );
        }
        // 1.49.1: SOLO el botón. La palabra del estado
        // salió de la fila (ver la nota de la clase):
        // vive en BandaSyncCabecera en los estados
        // persistentes y en el tooltip de este botón
        // (e.texto, la frase completa) en todos.
        return IconButton(
          tooltip: e.texto,
          icon: icono,
          onPressed: widget.onTap,
        );
      },
    );
  }
}

/// 1.49.1 (campo de Jc, 2026-12-12): ¿la palabra del
/// estado merece banda visible bajo la cabecera? SOLO
/// los estados PERSISTENTES — los que no se resuelven
/// solos o exigen reinterpretar la pantalla: el error
/// vivo, el aviso persistido, la falta de conexión, el
/// trabajo fallido por atender y el «sin verificar».
/// Los transitorios automáticos (sincronizando, por
/// subir, hay novedades) y el «al día» se dicen con el
/// icono (giro, pulso, insignia, glifo) y con la frase
/// completa del tooltip: enseñarlos en banda haría
/// subir y bajar todo el contenido en cada guardado
/// (al día → por subir → sincronizando → al día).
/// PURO.
bool bandaSyncVisible(EstadoSyncCanonico estado) {
  switch (estado) {
    case EstadoSyncCanonico.errorVivo:
    case EstadoSyncCanonico.avisoPersistido:
    case EstadoSyncCanonico.sinConexion:
    case EstadoSyncCanonico.fueraColaFallos:
    case EstadoSyncCanonico.sinVerificar:
      return true;
    case EstadoSyncCanonico.enCurso:
    case EstadoSyncCanonico.porSubir:
    case EstadoSyncCanonico.novedades:
    case EstadoSyncCanonico.fueraColaSinLeer:
    case EstadoSyncCanonico.alDia:
      return false;
  }
}

/// La banda de la palabra de sync bajo la cabecera del
/// marco (1.49.1): una franja fina a lo ancho con el
/// icono y la PALABRA canónica completa, visible solo
/// en los estados de [bandaSyncVisible] y con altura
/// cero en el resto (nada reservado). Es PRESENTACIÓN:
/// no recibe gestos (el toque del estado es el icono
/// de la cabecera, 48 dp) y va excluida de la semántica
/// — el estado se anuncia una sola vez, en la etiqueta
/// del botón. Deriva del MISMO stream y del MISMO
/// mapeo que [IconoSyncCabecera]: una sola fuente.
class BandaSyncCabecera extends StatelessWidget {
  /// Fuente del estado (por defecto, la del motor).
  /// Inyectable en tests, como la de [IconoSyncCabecera].
  final Stream<SyncStatus>? flujo;

  /// Estado inicial (por defecto, el del motor).
  final SyncStatus? estadoInicial;

  const BandaSyncCabecera({super.key, this.flujo, this.estadoInicial});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: flujo ?? SyncEngine.instance.statusStream,
      initialData: estadoInicial ?? SyncEngine.instance.currentStatus,
      builder: (ctx, snap) {
        final s = snap.data!;
        final r = mapearEstadoSync(fotoEstadoDeSyncStatus(s));
        final e = estadoSyncCabecera(s, ahora: ahoraHabana());
        final visible = bandaSyncVisible(r.estado);
        final colorTexto = _colorTextoSyncPill(ctx, e.color);
        return ExcludeSemantics(
          child: AnimatedSize(
            duration: AppMovimiento.resuelta(context, AppMovimiento.media),
            curve: AppMovimiento.curvaSuave,
            alignment: Alignment.topCenter,
            child: visible
                ? Container(
                    key: const ValueKey('banda-sync'),
                    width: double.infinity,
                    color: e.color.withValues(alpha: 0.14),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.md, vertical: AppEspacio.xs + 2),
                    child: Row(
                      children: [
                        Icon(e.icono, size: 16, color: colorTexto),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text(
                            r.palabra,
                            maxLines: 2,
                            style: AppTexto.minuscula.copyWith(
                                color: colorTexto, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('banda-sync-oculta')),
          ),
        );
      },
    );
  }
}

/// 1.48 (F2S-02): el rol de TEXTO que corresponde a un
/// color de estado de sync al pintarse sobre su tinte —
/// el brillante es gráfico (icono/punto/borde); el texto
/// manda el rol *Texto por brillo, medido sobre el fondo
/// real de la píldora.
Color _colorTextoSyncPill(BuildContext context, Color colorEstado) {
  if (colorEstado == AppColores.exito) {
    return AppColores.exitoTexto(context);
  }
  if (colorEstado == AppColores.error) {
    return AppColores.errorTexto(context);
  }
  if (colorEstado == AppColores.alerta ||
      colorEstado == AppColores.alertaOscuro) {
    return AppColores.alertaTexto(context);
  }
  return colorEstado;
}

// ---------------------------------------------------------------------------
// Píldora de sincronización para el encabezado (tocable → ColaScreen).
// 1.30 (Oleada D2, UI130-07): es el nivel 1 del lenguaje
// único de sync — icono, punto de estado y una palabra
// (o el resumen del ciclo durante 30 s). Siempre visible.
// ---------------------------------------------------------------------------

@Deprecated('retirada: la sync se dice una sola vez, con el icono de cabecera. '
    'La superficie vigente es IconoSyncCabecera; no usar en '
    'pantallas nuevas. Los usos vivos se retiran en los lotes '
    'de cada pantalla (GC-2).')
class SyncPill extends StatefulWidget {
  final VoidCallback onTap;

  /// 1.30 (D2, UI130-05): en la fila de estado de la
  /// cabecera la píldora va A LO ANCHO: ocupa el espacio
  /// disponible con su contenido centrado.
  final bool anchoCompleto;

  const SyncPill({super.key, required this.onTap, this.anchoCompleto = false});

  @override
  State<SyncPill> createState() => _SyncPillState();
}

class _SyncPillState extends State<SyncPill> {
  /// 1.30 (D2, UI130-07): temporizador de un disparo que
  /// retira el resumen protagonista a los 30 s aunque no
  /// llegue ninguna emisión nueva del motor (el mismo
  /// mecanismo que el banner usaba en 1.28 M1-C2: el
  /// resumen vive ahora en la píldora porque el banner
  /// en «al día» ya no ocupa banda).
  Timer? _timerResumen;
  DateTime? _resumenProgramado;

  @override
  void dispose() {
    _timerResumen?.cancel();
    super.dispose();
  }

  void _programarFinResumen(DateTime hora) {
    if (_resumenProgramado == hora && _timerResumen != null) return;
    _timerResumen?.cancel();
    _resumenProgramado = hora;
    final restante =
        const Duration(seconds: 30) - ahoraHabana().difference(hora);
    _timerResumen = Timer(restante.isNegative ? Duration.zero : restante, () {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: SyncEngine.instance.statusStream,
      // v1.8.0: nacer con el último estado real del motor, no con
      // el vacío (pending=0 → «Al día» fantasma hasta el próximo
      // _emit; el stream broadcast no tiene replay).
      initialData: SyncEngine.instance.currentStatus,
      builder: (ctx, snap) {
        final s = snap.data!;
        final enProgreso = s.phase == SyncPhase.uploading ||
            s.phase == SyncPhase.downloading ||
            s.phase == SyncPhase.photos;
        final Color color;
        final IconData icono;
        final String texto;
        if (s.phase == SyncPhase.error) {
          // 1.29 (Oleada 5, D-04): token, no literal.
          color = AppColores.error;
          icono = Icons.error_outline_rounded;
          texto = 'Error';
        } else if (enProgreso) {
          color = AppColores.alerta;
          icono = Icons.sync_rounded;
          texto = 'Sincronizando';
        } else if (s.pending > 0) {
          color = AppColores.alerta;
          icono = Icons.schedule_rounded;
          texto = '${s.pending} por subir';
        } else if (s.avisoSyncCorto != null) {
          // 1.33 (coherencia de sync, §7.4 de la
          // investigación): el error de corrida PERSISTIDO
          // manda sobre el verde. Hasta la 1.32 la píldora
          // solo miraba la fase y la cola de SUBIDA: con la
          // bajada rota la corrida cerraba en idle y volvía
          // el «Al día» — y tras reiniciar la app nacía
          // verde, con el error persistido intacto. La foto
          // del motor trae el aviso desde el registro (y del
          // semáforo de bajada), con la hora del desenlace.
          color = AppColores.alerta;
          icono = Icons.sync_problem_rounded;
          final haceAviso = s.avisoSyncTs == null ? '' : hace(s.avisoSyncTs!);
          texto = haceAviso.isEmpty || haceAviso == 'nunca'
              ? s.avisoSyncCorto!
              : '${s.avisoSyncCorto} · $haceAviso';
        } else if (s.hayNovedades == null) {
          // SYNC-12 (1.35): la foto aún no verificó las
          // novedades (recién nacida o su lectura falló):
          // la píldora lo declara en neutro en vez del
          // «Al día» verde fantasma — el verde exige la
          // lectura hecha (hayNovedades == false).
          color = AppColores.alertaOscuro;
          icono = Icons.help_outline_rounded;
          texto = 'Sin verificar';
        } else {
          color = AppColores.exito;
          icono = Icons.check_circle_outline_rounded;
          // 1.30 (D2, UI130-07): recién terminado (< 30 s)
          // el resumen del ciclo ES el texto de la
          // píldora («↑ 2 enviados · ↓ 3 nuevos» / «Sin
          // cambios»); pasada la ventana vuelve el «Al
          // día · hace…» de siempre y el State programa el
          // redespliegue a los 30 s.
          final protagonista = resumenBannerProtagonista(
              resumen: s.ultimoResumen,
              resumenHora: s.ultimoResumenHora,
              ahora: ahoraHabana());
          if (protagonista) {
            _programarFinResumen(s.ultimoResumenHora!);
            texto = s.ultimoResumen!;
          } else {
            // A2 (estéticas 1.19): el chip dice también hace cuánto
            // fue el último sync confirmado («Al día · hace 12 min»);
            // sin marca previa queda solo «Al día». La cifra se
            // refresca con cada evento del motor, como el resto del
            // pill (no hay ticker propio).
            final ultimo = s.ultimoSincronizado ?? s.lastOk;
            final haceTxt = ultimo == null ? '' : hace(ultimo);
            texto = haceTxt.isEmpty || haceTxt == 'nunca'
                ? 'Al día'
                : 'Al día · $haceTxt';
          }
        }
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: widget.onTap,
          // 1.23 B11: el chip medía ~32 de alto; el área
          // tocable sube a 48 con el chip intacto y centrado.
          child: SizedBox(
            height: 48,
            child: Center(
              widthFactor: 1,
              child: Container(
                width: widget.anchoCompleto ? double.infinity : null,
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.md, vertical: AppEspacio.sm),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: widget.anchoCompleto
                      ? MainAxisSize.max
                      : MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icono, size: 16, color: color),
                    const SizedBox(width: 6),
                    // 1.30 (D2, UI130-07): el punto de
                    // estado del diseño (icono + punto +
                    // palabra).
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      // 1.36 (136-307/317): la palabra de
                      // estado no se elide por ancho.
                      // 1.48 (F2S-02, medición de DIS-04-12):
                      // el TEXTO va con el rol *Texto del
                      // estado por brillo (≥4,5:1 sobre el
                      // tinte al 15 % real); el color
                      // brillante queda en icono, punto y
                      // borde, que son gráfico.
                      child: Text(texto,
                          style: AppTexto.metadato.copyWith(
                              color: _colorTextoSyncPill(ctx, color),
                              fontWeight: FontWeight.w700),
                          maxLines: 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
