/// Bloqueo automático con PIN (item 14 de Ajustes).
///
/// Se muestra al volver a la app si pasó más tiempo del configurado
/// en "Bloqueo automático" y el usuario tiene PIN configurado.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../localdb.dart';
import '../perfil.dart';
import 'cierre_sesion.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'primitivas.dart';

/// 1.28 (M5-C6): la cuenta atrás del bloqueo en texto
/// «M:SS» (o «H:MM:SS» si pasa de la hora). Redondea
/// HACIA ARRIBA: con 400 ms restantes enseña «0:01»,
/// nunca un «0:00» que prometa un desbloqueo que aún
/// no llegó. PURO, testeable.
String formatoCuentaAtrasPin(Duration d) {
  if (d <= Duration.zero) return '0:00';
  final totalSeg = (d.inMilliseconds / 1000).ceil();
  final h = totalSeg ~/ 3600;
  final m = (totalSeg % 3600) ~/ 60;
  final s = totalSeg % 60;
  String dos(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${dos(m)}:${dos(s)}' : '$m:${dos(s)}';
}

class PinLockScreen extends StatefulWidget {
  const PinLockScreen({super.key});

  @override
  State<PinLockScreen> createState() => _PinLockScreenState();
}

class _PinLockScreenState extends State<PinLockScreen>
    with SingleTickerProviderStateMixin {
  String _pin = '';
  String? _error;
  bool _verificando = false;

  /// 1.39 (corr139-g6 nº37 · G6-01 residuo): guarda
  /// anti-doble-toque de «Olvidé mi PIN». Desde el primer
  /// toque, el botón y el teclado quedan bloqueados hasta
  /// que el cierre de sesión termina (o el usuario cancela
  /// el diálogo): dos toques ya no apilan dos diálogos de
  /// confirmación ni dos cierres. El ORDEN del cierre
  /// (purga → borrar hash → signOut) NO se toca: es
  /// deliberado y seguro (R5-M2-1).
  bool _cerrandoSesion = false;

  /// 1.36 H-C1 (136-439): hasta que la comprobación de
  /// bloqueo vigente resuelve, la pantalla se pinta
  /// «comprobando» y el teclado no acepta dígitos (antes
  /// la primera frame dejaba teclear y luego los
  /// descartaba si había bloqueo).
  bool _comprobandoBloqueo = true;

  /// Y2 (D-01): el guardado del PIN está dañado (v2
  /// malformado de la 1.35/1.36): ningún PIN puede
  /// verificar y el mensaje es el del daño, no
  /// «PIN incorrecto» (y verificarPin no cuenta esos
  /// intentos como fallos).
  bool _pinDanado = false;

  /// 1.35 (UI-17): la sacudida de los puntos al fallar el
  /// PIN (con Tacto.error y el error anunciado por
  /// semántica). Con «reducir movimiento» no se anima.
  late final AnimationController _sacudida = AnimationController(
    vsync: this,
    duration: AppMovimiento.larga,
  );

  void _sacudir() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _sacudida.forward(from: 0);
  }

  // 1.28 (M5-C6): la cuenta atrás VIVA del bloqueo: el
  // tiempo restante se relee del servicio cada segundo
  // (su ancla monotónica manda) y al llegar a cero la
  // pantalla se desbloquea sola.
  Duration _restante = Duration.zero;
  Timer? _temporizador;

  bool get _bloqueado => _restante > Duration.zero;

  @override
  void initState() {
    super.initState();
    // 1.37 (137-04 · G06-31): mientras esta pantalla vive,
    // la ventana es segura (FLAG_SECURE): el PIN no sale
    // en capturas ni en la vista de recientes.
    unawaited(PerfilService.ventanaSegura(true));
    // 1.28 (M5-A7/R1M5-4): si el PIN ya está en tiempo de
    // espera al abrir la pantalla, se dice desde el
    // principio (antes había que fallar una vez para
    // «descubrirlo», y el aviso mentía: «PIN incorrecto»).
    _avisarSiBloqueado().whenComplete(() {
      if (mounted) setState(() => _comprobandoBloqueo = false);
    });
    // Y2 (D-01): el daño del guardado se nombra al abrir,
    // sin esperar a que el usuario queme un intento.
    _comprobarPinDanado();
  }

  /// Y2 (D-01): si el guardado está dañado, el aviso es el
  /// mensaje del daño (guía a «Olvidé mi PIN»), nunca
  /// «PIN incorrecto».
  Future<void> _comprobarPinDanado() async {
    // A10-19·h: la lectura va capturada — un fallo de
    // preferencias no deja una excepción sin dueño al abrir.
    bool danado;
    try {
      danado = await PerfilService.instance.pinGuardadoDanado();
    } catch (e) {
      AppLog.error('ui', 'pin_danado_lectura_fallo', d: '$e');
      return;
    }
    if (!mounted || !danado) return;
    setState(() {
      _pinDanado = true;
      _error = PerfilService.mensajePinDanado;
    });
  }

  @override
  void dispose() {
    // 1.37 (137-04): al salir del bloqueo, la ventana
    // vuelve a ser normal (el resto de la app sí puede
    // necesitar capturas, p. ej. las tarjetas).
    unawaited(PerfilService.ventanaSegura(false));
    _temporizador?.cancel();
    _sacudida.dispose();
    super.dispose();
  }

  void _arrancarTemporizador() {
    _temporizador?.cancel();
    _temporizador =
        Timer.periodic(const Duration(seconds: 1), (_) async {
      // A10-19·h: si la lectura del restante falla, la
      // cuenta NO se congela: se decrementa el último valor
      // conocido y se sigue (sin conceder acceso: el bloqueo
      // solo se levanta al llegar a cero, como en la vía
      // buena).
      Duration r;
      try {
        r = await PerfilService.instance.pinBloqueoRestante();
      } catch (e) {
        AppLog.error('ui', 'pin_bloqueo_lectura_fallo', d: '$e');
        if (!mounted) return;
        final estimado = _restante - const Duration(seconds: 1);
        r = estimado < Duration.zero ? Duration.zero : estimado;
      }
      if (!mounted) return;
      setState(() => _restante = r);
      if (r <= Duration.zero) {
        _temporizador?.cancel();
        setState(() => _error = null);
      }
    });
  }

  /// Muestra la cuenta atrás honesta si hay un bloqueo
  /// por intentos vigente; devuelve si lo había.
  Future<bool> _avisarSiBloqueado() async {
    // A10-19·h: lectura capturada; en fallo no se afirma
    // bloqueo ni se concede nada nuevo: se devuelve false
    // conservando el estado conocido.
    Duration r;
    try {
      r = await PerfilService.instance.pinBloqueoRestante();
    } catch (e) {
      AppLog.error('ui', 'pin_bloqueo_lectura_fallo', d: '$e');
      return false;
    }
    if (!mounted || r <= Duration.zero) return false;
    setState(() {
      _restante = r;
      _error = null;
    });
    _arrancarTemporizador();
    return true;
  }

  Future<void> _tecla(String d) async {
    if (_verificando ||
        _cerrandoSesion ||
        _comprobandoBloqueo ||
        _bloqueado ||
        // 20×20 T4 · S19 D-03: con el guardado dañado el
        // teclado también es inerte — ningún PIN puede
        // verificar y teclear solo quemaba intentos.
        _pinDanado ||
        _pin.length >= 4) {
      return;
    }
    // 1.50 (B10b-05): cada dígito aceptado se CONFIRMA
    // con el tacto — antes el único tacto de la pantalla
    // era el de error al fallar el PIN completo.
    Tacto.ligero();
    setState(() {
      _pin += d;
      // 1.48 (F2D-39 · 086-27): el error se limpia al
      // editar SOLO si no es el del PIN dañado: ese aviso
      // describe una condición que SIGUE viva tras el
      // primer dígito y no debe desaparecer como si ya
      // estuviera resuelta. Borrar comparte esta misma
      // regla (antes teclear limpiaba y borrar nunca).
      if (!_pinDanado) _error = null;
    });
    if (_pin.length == 4) {
      setState(() => _verificando = true);
      // 1.36 H-C1 (136-438): try/catch — si verificarPin
      // (o lo que cuelga de él) LANZA, _verificando se
      // libera y el fallo se DICE; antes quedaba clavado
      // en true y la pantalla moría con el spinner.
      try {
        final ok =
            await PerfilService.instance.verificarPin(_pin);
        if (!mounted) return;
        if (ok) {
          await PerfilService.instance.setUltimaActividad(
              DateTime.now().millisecondsSinceEpoch);
          if (!mounted) return;
          Navigator.of(context).pop(true);
        } else {
          // 20×20 T4 · S19 D-04: _verificando NO se libera
          // hasta que la comprobación de bloqueo resuelve.
          // Liberarlo antes dejaba el teclado vivo en esa
          // ventana y un PIN parcial tecleado podía
          // sobrevivir a la aparición del bloqueo. El PIN
          // tecleado sí se limpia ya.
          setState(() => _pin = '');
          // 1.28 (M5-A7/R1M5-4): verificarPin devuelve el
          // mismo false por PIN erróneo y por bloqueo de
          // intentos; la pantalla distingue preguntando el
          // tiempo restante: si hay espera, ESE es el
          // mensaje (con sus minutos), no «PIN incorrecto».
          if (!await _avisarSiBloqueado() && mounted) {
            // Y2 (D-01): relectura al fallar — si la
            // comprobación de apertura aún no había
            // resuelto, el daño manda igualmente aquí.
            if (!_pinDanado) {
              _pinDanado =
                  await PerfilService.instance.pinGuardadoDanado();
              if (!mounted) return;
            }
            if (_pinDanado) {
              // Y2 (D-01): con el guardado dañado no hay
              // «PIN incorrecto» que valga: el PIN tecleado
              // puede ser el correcto y aun así no puede
              // verificar. El mensaje es el del daño y el
              // intento no contó como fallo (perfil.dart).
              setState(
                  () => _error = PerfilService.mensajePinDanado);
            } else {
              // 1.35 (UI-17): el fallo se siente (Tacto.error),
              // se ve (sacudida de los puntos) y se anuncia
              // (el error lleva semántica de región viva).
              Tacto.error();
              _sacudir();
              setState(() => _error = 'PIN incorrecto');
            }
          }
          if (mounted) setState(() => _verificando = false);
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _verificando = false;
          _pin = '';
          _error = 'No se pudo comprobar el PIN. '
              'Inténtalo de nuevo.';
        });
      }
    }
  }

  void _borrar() {
    // 1.48 (F2D-39 · 086-25/086-27): borrar obedece a la
    // MISMA lógica de deshabilitado que teclear (también
    // con bloqueo vigente o comprobando) y limpia el error
    // con la misma regla que _tecla.
    if (_pin.isEmpty ||
        _verificando ||
        _cerrandoSesion ||
        _comprobandoBloqueo ||
        // 20×20 T4 · S19 D-03: borrar comparte la inercia
        // del guardado dañado, como teclear.
        _pinDanado ||
        _bloqueado) {
      return;
    }
    // 1.50 (B10b-05): borrar también confirma con el
    // tacto, como el dígito que deshace.
    Tacto.ligero();
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      if (!_pinDanado) _error = null;
    });
  }

  /// Cierra la sesión si el usuario olvidó su PIN.
  /// No es un bypass: para volver a entrar necesita la contraseña
  /// de su cuenta, y el PIN se puede reconfigurar en Ajustes.
  Future<void> _olvidePin() async {
    // 1.39 (nº37): la guarda se toma ANTES del primer await:
    // el aviso previo tarda (lee la BD local) y en esa ventana
    // un segundo toque volvía a entrar y apilaba otro diálogo.
    if (_cerrandoSesion) return;
    setState(() => _cerrandoSesion = true);
    try {
      await _olvidePinInterno();
    } finally {
      // Si el cierre llegó al signOut, la pantalla se repliega
      // a la raíz y este setState ya no aplica (mounted manda);
      // si el usuario canceló el diálogo, la guarda se libera
      // y el botón vuelve a responder.
      if (mounted) setState(() => _cerrandoSesion = false);
    }
  }

  Future<void> _olvidePinInterno() async {
    // 1.23 (auditoría extra #3): mismo aviso previo a la purga
    // que en Home: si hay material sin subir que la purga
    // destruiría, el mensaje de confirmación lo advierte.
    final aviso = await avisoPerdidaAlCerrarSesion();
    if (!mounted) return;
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Olvidé mi PIN',
      // 1.48 (F2D-39 · 086-31): sin emoji dentro del cuerpo
      // — el aviso de pérdida va como frase del mensaje y
      // la señal la pone el icono del propio DialogoApp.
      mensaje: 'Se cerrará tu sesión en este teléfono. Para volver a entrar '
          'necesitarás tu contraseña de la cuenta. ¿Continuar?'
          '${aviso == null ? '' : '\n\nAtención: $aviso'}',
      aceptar: 'Cerrar sesión',
      icono: Icons.lock_open_rounded,
    );
    if (ok != true || !mounted) return;
    // 1.39 (corr139-g6 nº38): si algún paso del cierre lanza,
    // el fallo se DICE en la pantalla y esta queda viva para
    // reintentar (la guarda del nº37 se libera en el finally
    // del llamador) — antes la excepción escapaba y la
    // pantalla quedaba muda a mitad de cierre.
    try {
      // v1.2.5: purga de datos sensibles antes de cerrar sesión.
      await LocalDb.purgaAlCerrarSesion();
      // Yunque R5-M2-1 (ALTA): el hash del PIN vive bajo la
      // clave DEL USUARIO (seg_pin_hash_<usuario>) y
      // setPinHash la deriva de la sesión VIVA: hay que
      // borrarlo ANTES de signOut — después, el username es
      // '' y se borraba una clave sin sufijo que no existe,
      // dejando el PIN «olvidado» intacto y al usuario
      // atrapado con él al volver a entrar.
      await PerfilService.instance.setPinHash(null);
      await AuthService().signOut();
    } catch (_) {
      if (!mounted) return;
      setState(() => _error =
          'No se pudo cerrar la sesión. Revisa la conexión '
          'e inténtalo de nuevo.');
      return;
    }
    if (!mounted) return;
    // v1.4.4: basta replegar hasta la raíz: al desaparecer la
    // sesión, RaizSesion muestra Login. (Antes se empujaba una
    // LoginScreen suelta que reemplazaba la raíz y la dejaba
    // muerta para futuros cierres.)
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2D-39 · 086-25): UNA sola lógica de
    // deshabilitado para todo el teclado (teclear, borrar,
    // opacidad y toque): bloqueado, comprobando,
    // verificando o cerrando sesión lo dejan inerte igual.
    // 20×20 T4 · S19 D-03: el guardado dañado también —
    // ningún PIN puede verificar; la salida sigue siendo
    // «Olvidé mi PIN», que vive fuera del teclado inerte.
    final tecladoInerte = _bloqueado ||
        _comprobandoBloqueo ||
        _verificando ||
        _cerrandoSesion ||
        _pinDanado;
    // No se puede salir con el botón Atrás ni el gesto del sistema:
    // solo el PIN correcto cierra esta pantalla.
    return PopScope(
      canPop: false,
      child: Scaffold(
      // 1.30 D1 (UI130-29): SOLO el logo del gym
      // como fondo decorativo de ESTA pantalla (1.41-12:
      // antes era el arte del rayo); la lógica
      // del PIN (4 dígitos, hash+salt, bloqueo por
      // inactividad) no se toca. El arte vive tras una
      // cortina del color de fondo al 86 %: se insinúa sin
      // pelear en contraste con el teclado ni con el
      // candado. Si el activo fallara, la pantalla se
      // pinta como siempre (errorBuilder vacío).
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            // 1.41-12 (veredicto de campo de Jc, 2026-11-30):
            // el logo REAL del gym sustituye al arte del rayo.
            'assets/logo.jpg',
            fit: BoxFit.cover,
            cacheWidth: 1024,
            cacheHeight: 1024,
            errorBuilder: (_, __, ___) => const SizedBox.expand(),
          ),
          Container(
            // 1.35 (UX-06): la misma puerta que la de
            // entrar — la cortina se aligera (0.86 → 0.80)
            // y el logo respira más; el teclado
            // y los puntos conservan su contraste porque
            // sus superficies son opacas.
            color: AppColores.fondo(context).withValues(alpha: 0.80),
          ),
          SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.xxl),
          // 1.37 (137-05 · G06-32): la columna mide ~654 dp
          // a escala 1,0; en un teléfono corto o con el
          // texto grande del sistema desbordaba y el
          // «Olvidé mi PIN» quedaba fuera de pantalla. La
          // columna vive ahora en un scroll con altura
          // mínima = la disponible: en pantallas altas se
          // ve igual que siempre (centrada) y en las
          // cortas se desplaza en vez de romperse.
          // 1.48 (F2D-39 · 086-24): «Olvidé mi PIN» sale del
          // scroll: es el pie FIJO de la pantalla, visible
          // siempre sin desplazar, también en pantallas
          // cortas (la columna con el teclado sigue en su
          // scroll dentro del Expanded).
          // 1.50 (B10b-03): el TECLADO también sale del
          // scroll — queda fijo entre la cabecera y el pie;
          // lo que scrollea en el Expanded es solo la
          // cabecera (candado, título, puntos y error). En
          // pantalla corta o con letra grande ya no hay que
          // arrastrar sobre las propias teclas para alcanzar
          // la fila del 0 y borrar.
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
            builder: (context, caja) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: caja.maxHeight),
                child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 1.28 (M5-C6): el candado con la identidad
              // del gym, no un icono gris suelto.
              // 1.30 D1 (UI130-01): fuera el frente blanco
              // sobre el gradiente de marca (2,75/3,49): el
              // círculo pasa a carbonProfundo con el icono
              // en naranja de marca (el par que la
              // auditoría ya dejó tokenizado).
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColores.carbonProfundo,
                  border: Border.all(
                      color: AppColores.naranja.withValues(alpha: 0.45)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(Icons.lock_rounded,
                    size: 40, color: AppColores.naranja),
              ),
              const SizedBox(height: 16),
              const Text('App bloqueada',
                  style: AppTexto.displayPequeno),
              const SizedBox(height: 8),
              Text(
                  _comprobandoBloqueo && !_bloqueado
                      ? 'Comprobando…'
                      : _bloqueado
                          ? 'Demasiados intentos fallidos'
                          : 'Escribe tu PIN para continuar',
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.textoSecundario(context))),
              const SizedBox(height: 24),
              // 1.35 (UI-17): los puntos se sacuden al
              // fallar y su estado se anuncia («PIN: N de
              // 4 dígitos»).
              Semantics(
                label: 'PIN: ${_pin.length} de 4 dígitos',
                child: AnimatedBuilder(
                  animation: _sacudida,
                  builder: (context, child) {
                    final v = _sacudida.value;
                    final dx = v == 0
                        ? 0.0
                        : math.sin(v * math.pi * 4) * 8 * (1 - v);
                    return Transform.translate(
                        offset: Offset(dx, 0), child: child);
                  },
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(4, (i) {
                      final lleno = i < _pin.length;
                      // 1.48 (F2D-39 · 086-23): el punto vacío
                      // tiene señal PROPIA — anillo en el
                      // color de texto secundario (color de
                      // texto, con contraste de texto), no
                      // el color de borde, que es un
                      // separador sutil y sobre la imagen de
                      // fondo se perdía.
                      return Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: AppEspacio.sm),
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: lleno
                              ? AppColores.naranja
                              : Colors.transparent,
                          border: lleno
                              ? null
                              : Border.all(
                                  color: AppColores.textoSecundario(
                                      context),
                                  width: 2,
                                ),
                        ),
                      );
                    }),
                  ),
                ),
              ),
              if (_bloqueado) ...[
                // 1.28 (M5-C6): la cuenta atrás, grande y
                // honesta, en vez del «espera N min»
                // congelado.
                const SizedBox(height: 4),
                Text(
                  formatoCuentaAtrasPin(_restante),
                  // 1.48 (F2D-39 · 086-29): la cuenta atrás
                  // es un estado de BLOQUEO, no marca: va en
                  // el color de texto de error, como el resto
                  // de avisos de esta pantalla (el naranja
                  // queda para la marca y los puntos llenos).
                  style: AppTexto.displayPequeno.copyWith(
                    color: AppColores.errorTexto(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Podrás intentarlo de nuevo cuando llegue a cero.',
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.textoSecundario(context)),
                ),
              ] else if (_error != null) ...[
                const SizedBox(height: 12),
                // 1.35 (UI-17): el error se anuncia con su
                // rol (región viva) además de verse.
                Semantics(
                  container: true,
                  liveRegion: true,
                  // 1.48 (F2D-39 · 086-28): el error usa un
                  // rol de texto de la casa (secundario con
                  // el color de texto de error) y centrado,
                  // no un TextStyle crudo de solo color.
                  child: Text(_error!,
                      textAlign: TextAlign.center,
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.errorTexto(context))),
                ),
              ],
            ],
                ),
              ),
            ),
          ),
              ),
              const SizedBox(height: 24),
              // 1.48 (F2D-39 · 086-25/086-26): el teclado NO
              // se sustituye al verificar: queda en su sitio
              // (inerte y atenuado, con la lógica única de
              // deshabilitado) y el spinner de verificación
              // se superpone en su mismo hueco, nombrado —
              // título, puntos y pie ya no se recolocan.
              Stack(
                children: [
                  Opacity(
                    opacity: tecladoInerte ? 0.35 : 1,
                    child: IgnorePointer(
                      ignoring: tecladoInerte,
                      child: _teclado(),
                    ),
                  ),
                  if (_verificando)
                    Positioned.fill(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 1.36 H-B1 (136-424): spinner en
                            // color de marca.
                            const CircularProgressIndicator(
                                color: AppColores.naranja),
                            const SizedBox(height: AppEspacio.sm),
                            Text('Comprobando el PIN…',
                                style: AppTexto.secundario.copyWith(
                                    color: AppColores.textoSecundario(
                                        context))),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              // Recuperación: si olvidó el PIN, cerrar sesión.
              // Para volver a entrar necesita su contraseña de la cuenta.
              TextButton(
                // 1.36 H-B1 (136-440): mientras se verifica,
                // la recuperación no compite con el intento.
                onPressed:
                    _verificando || _cerrandoSesion ? null : _olvidePin,
                child: const Text('Olvidé mi PIN'),
              ),
            ],
          ),
        ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _teclado() {
    Widget tecla(String d, {IconData? icono, VoidCallback? fn}) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.sm),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadio.circular),
            onTap: fn ?? () => _tecla(d),
            child: Container(
              height: 64,
              alignment: Alignment.center,
              // 1.48 (F2D-39 · 086-22): la tecla tiene
              // SUPERFICIE OPACA de la casa (superficie
              // elevada: blanca/#2A2A2A según tema) — el
              // dígito ya no se pinta sobre el píxel del
              // logo que toque detrás de la cortina, su
              // contraste es el del par superficie/texto
              // del sistema, medido como el resto.
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColores.superficieElevada(context),
                border: Border.all(
                    color: AppColores.borde(context)),
              ),
              child: icono != null
                  // 1.36 H-B1 (136-441): la tecla de borrado
                  // se nombra para el lector de pantalla.
                  ? Semantics(
                      button: true,
                      label: 'Borrar',
                      child: Icon(icono, size: 24))
                  // 1.50 (B10b-05): el dígito también se
                  // anuncia como botón con su cifra — antes
                  // era un Text pelado y solo borrar llevaba
                  // semántica de botón.
                  : Semantics(
                      button: true,
                      label: d,
                      child: Text(d,
                          // 1.36 (136-315): el 600 de Barlow
                          // con uso declarado — rol pinDigitos.
                          style: AppTexto.pinDigitos)),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(children: [tecla('1'), tecla('2'), tecla('3')]),
        Row(children: [tecla('4'), tecla('5'), tecla('6')]),
        Row(children: [tecla('7'), tecla('8'), tecla('9')]),
        Row(children: [
          const Expanded(child: SizedBox()),
          tecla('0'),
          tecla('', icono: Icons.backspace_rounded, fn: _borrar),
        ]),
      ],
    );
  }
}
