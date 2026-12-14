import 'dart:async';

import 'package:flutter/material.dart';

import '../acceso_bloqueo.dart';
import '../tiempo.dart';
import 'diseno.dart';

/// 1.21 — Capa del candado de acceso (CD-03 de Argón): se monta
/// sobre el Navigator entero (main.dart la apila sobre la app)
/// y anuncia la pausa con una tarjeta opaca centrada: medallón
/// con el candado, título, el mensaje del dueño y la hora de
/// reactivación. Nada más: la sesión, la cola y los datos
/// quedan intactos por debajo, y la sync sigue corriendo para
/// recibir el desbloqueo.
///
/// 1.23 (campo, 2026-11-03): la primera versión pintaba el
/// mensaje en texto blanco sobre el velo gris translúcido —
/// «se ve feo y poco legible» (Jc, con captura desde la app de
/// Clientes). Ahora el velo es casi opaco y el anuncio vive en
/// una tarjeta oscura con contraste pleno, igual en las dos
/// apps.
///
/// - [AbsorbPointer] sobre todo el Navigator: ningún toque
///   llega a las pantallas ni a los diálogos abiertos.
/// - Al caer el candado se suelta el foco: con el teclado abierto
///   se podría seguir tecleando y enviar con «Done» por debajo.
/// - Desviación documentada de CD-03: el PopScope pedido no
///   puede vivir aquí — PopScope y BackButtonListener exigen un
///   ancestro Router/ruta y esta capa va en el builder de
///   MaterialApp, SOBRE el Navigator (probado: lanzan
///   «Router operation requested with a context that does not
///   include a Router» en el test de la capa). El botón atrás
///   del sistema solo puede navegar o salir por debajo de una
///   pantalla opaca y absorbente: nada es operable, y al volver
///   a entrar la capa sigue puesta.
class CapaCandado extends StatefulWidget {
  final BloqueoVigente bloqueo;

  const CapaCandado({super.key, required this.bloqueo});

  @override
  State<CapaCandado> createState() => _CapaCandadoState();
}

class _CapaCandadoState extends State<CapaCandado> {
  /// 1.36 H-C1 (136-447): la hora de reactivación se
  /// REFRESCA mientras la capa vive (repintado cada 30 s):
  /// el texto ya no es una foto calculada al montar.
  Timer? _refresco;

  /// 1.50 (B10b-10): el controlador del scroll de la
  /// tarjeta — lo comparte con su Scrollbar, que es la
  /// señal de «hay más abajo» que la capa no tenía.
  final _scrollTarjeta = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusManager.instance.primaryFocus?.unfocus();
    });
    _refresco = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refresco?.cancel();
    _scrollTarjeta.dispose();
    super.dispose();
  }

  /// F2F-15 (107-35): « (en 2 h 15 min)» / « (en 3 días)»
  /// junto a la fecha de reactivación; '' si ya pasó.
  String _restanteTxt(DateTime expiraHabana) {
    final resta = expiraHabana.difference(ahoraHabana());
    if (resta.isNegative) return '';
    if (resta.inDays >= 1) {
      return ' (en ${resta.inDays} día${resta.inDays == 1 ? '' : 's'})';
    }
    final h = resta.inHours;
    final m = resta.inMinutes % 60;
    if (h >= 1) return ' (en $h h ${m.toString().padLeft(2, '0')} min)';
    if (m >= 1) return ' (en $m min)';
    return ' (en menos de un minuto)';
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.bloqueo;
    final expira = b.expiraEn;
    final expiraHabana = expira == null ? null : aHabana(expira);
    // F2F-15 (107-33, ALTA): el AbsorbPointer ya NO envuelve
    // el scroll: antes absorbía también los gestos sobre la
    // propia tarjeta y, con mensaje largo o pantalla corta,
    // el contenido inferior era INALCANZABLE — la superficie
    // del bloqueo se bloqueaba a sí misma. Ahora el velo
    // absorbente va DEBAJO y la tarjeta (con su scroll) vive
    // encima: nada llega a la app y la tarjeta se lee entera.
    return Stack(
      children: [
        Positioned.fill(
          child: AbsorbPointer(
            child: ColoredBox(
              color: AppColores.carbonProfundo.withAlpha(0xF0),
            ),
          ),
        ),
        SafeArea(
          child: Center(
            // 1.50 (B10b-10): la tarjeta anuncia su scroll
            // con su barra (visible solo cuando hay más
            // contenido del que cabe): F2F-15 liberó el
            // contenido atrapado, pero nada decía que
            // quedaba más abajo.
            child: Scrollbar(
              controller: _scrollTarjeta,
              thumbVisibility: true,
              child: SingleChildScrollView(
              controller: _scrollTarjeta,
              child: Padding(
              padding: const EdgeInsets.all(AppEspacio.xl),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                decoration: BoxDecoration(
                  color: AppColores.carbon,
                  borderRadius: BorderRadius.circular(AppRadio.xl),
                  border: Border.all(
                      color: AppColores.textoSobreOscuro
                          .withValues(alpha: 0.12)),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black54,
                      blurRadius: 32,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(
                    AppEspacio.xl, AppEspacio.xxl, AppEspacio.xl,
                    AppEspacio.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 76,
                      height: 76,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: AppColores.gradienteNaranja,
                      ),
                      child: const Icon(
                        Icons.lock_rounded,
                        size: 38,
                        color: AppColores.textoSobreOscuro,
                      ),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    Text(
                      'Acceso pausado',
                      textAlign: TextAlign.center,
                      style: AppTexto.tituloPagina
                          .copyWith(color: AppColores.textoSobreOscuro),
                    ),
                    // F2F-15 (107-36): sin mensaje del dueño
                    // no se pinta un Text vacío entre
                    // espaciados: sale la frase genérica.
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      b.mensaje.trim().isEmpty
                          ? 'El dueño pausó el acceso a la app.'
                          : b.mensaje,
                      textAlign: TextAlign.center,
                      // 1.36 (136-306): el 16 era un escalón
                      // fantasma; el mensaje va en subtitulo.
                      style: AppTexto.subtitulo.copyWith(
                        color: AppColores.textoSobreOscuro,
                        height: 1.45,
                      ),
                    ),
                    if (expiraHabana != null) ...[
                      const SizedBox(height: AppEspacio.lg),
                      Divider(
                          color: AppColores.textoSobreOscuro
                              .withValues(alpha: 0.10),
                          height: 1),
                      const SizedBox(height: AppEspacio.md),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.schedule_rounded,
                            size: 16,
                            color: AppColores.naranja,
                          ),
                          const SizedBox(width: AppEspacio.xs),
                          Flexible(
                            child: Text(
                              // F2F-15 (107-35): la
                              // reactivación es LA información
                              // de esta pantalla: va en cuerpo
                              // pleno (no en secundario
                              // translúcido), con año si no es
                              // este y con el tiempo restante.
                              'Se reactiva solo el '
                              '${expiraHabana.day.toString().padLeft(2, '0')}/'
                              '${expiraHabana.month.toString().padLeft(2, '0')}'
                              '${expiraHabana.year != ahoraHabana().year ? '/${expiraHabana.year}' : ''} '
                              'a las '
                              '${expiraHabana.hour.toString().padLeft(2, '0')}:'
                              '${expiraHabana.minute.toString().padLeft(2, '0')}'
                              '${_restanteTxt(expiraHabana)}.',
                              textAlign: TextAlign.center,
                              style: AppTexto.cuerpo.copyWith(
                                  color: AppColores.textoSobreOscuro,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ],
                    // F2F-15 (107-34): la salida se COMUNICA:
                    // sin esto, la capa se confunde con una
                    // app colgada.
                    const SizedBox(height: AppEspacio.md),
                    Text(
                      'Puedes salir de la app cuando quieras; '
                      'al volver, esta pausa seguirá aquí hasta '
                      'que se reactive.',
                      textAlign: TextAlign.center,
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.textoSobreOscuroSuave),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    Text(
                      'IRON BODY GYM',
                      style: AppTexto.minuscula.copyWith(
                        // F2F-15 (107-35): la firma pesa MENOS
                        // que la reactivación.
                        color: AppColores.textoSobreOscuroSuave,
                        letterSpacing: 2.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
        ),
        ),
      ],
    );
  }
}
