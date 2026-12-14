/// Pantalla de acceso: diseño v1.1 (sistema de diseño centralizado).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import '../auth.dart';
import '../version_app.dart';
import '../perfil.dart';
import '../sync.dart';
import 'componentes.dart';
import 'diseno.dart';

/// Yunque R5-M5-2: clasifica el fallo de entrada para no
/// mezclar credenciales con red (el mensaje único anterior
/// hacía creer que la contraseña estaba mal cuando era la
/// cobertura, y al revés). PURO, por el texto del error:
/// la autenticación de Supabase llega como AuthException
/// («Invalid login credentials») y la red como excepción
/// de socket/timeout/AuthRetryableFetchException.
String mensajeErrorLogin(Object e) {
  final s = e.toString();
  if (s.contains('Invalid login credentials') ||
      s.contains('invalid_credentials')) {
    return 'Usuario o contraseña incorrectos.';
  }
  final esRed = s.contains('SocketException') ||
      s.contains('TimeoutException') ||
      s.contains('timed out') ||
      s.contains('RetryableFetch') ||
      s.contains('Failed host lookup') ||
      s.contains('NetworkException');
  if (esRed) {
    return 'Sin conexión con el servidor. Revisa tu conexión e inténtalo de nuevo.';
  }
  return 'No se pudo entrar. Revisa usuario, contraseña y conexión.';
}

class LoginScreen extends StatefulWidget {
  final String? aviso;
  const LoginScreen({super.key, this.aviso});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _userFocus = FocusNode();
  final _passFocus = FocusNode();
  bool _cargando = false;
  bool _verPass = false;
  String? _error;

  /// 1.36 H-B1 (136-436): el aviso de SESIÓN (widget.aviso)
  /// no es un error de tecleo: lleva significado de alerta
  /// y su propio anuncio, separado del error de login.
  bool _errorEsAviso = false;
  final _auth = AuthService();
  late AnimationController _anim;
  late Animation<double> _fade;
  late Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _error = widget.aviso;
    _errorEsAviso = widget.aviso != null;
    // Animación de entrada: fade + deslizamiento suave.
    // 1.35 (UI-13): la duración pasa al token largo
    // (antes 600 ms escritos a mano).
    _anim = AnimationController(
      vsync: this,
      duration: AppMovimiento.larga,
    );
    _fade = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.forward();
    // A10-29·h (SOL): los listeners de limpieza del error
    // se registran FUERA de la cadena de preferencias —
    // antes vivían dentro del .then, sin catchError: si la
    // lectura fallaba, el error quedaba sin capturar y la
    // limpieza al teclear nunca se enganchaba.
    _user.addListener(_limpiarErrorAlTeclear);
    _pass.addListener(_limpiarErrorAlTeclear);
    // Recupera el último usuario
    SharedPreferences.getInstance().then((p) {
      // 1.36 H-B1 (136-432): si la pantalla ya murió, no se
      // escribe sobre un controlador desechado.
      if (!mounted) return;
      final u = p.getString('ultimo_usuario');
      if (u != null && u.isNotEmpty) {
        // 1.36 H-B1 (136-437): el relleno automático no
        // debe borrar el aviso de sesión — se desengancha
        // la limpieza solo durante la asignación.
        _user.removeListener(_limpiarErrorAlTeclear);
        _user.text = u;
        _user.addListener(_limpiarErrorAlTeclear);
      }
    }).catchError((_) {
      // Sin recuperación posible: el login sigue con los
      // campos vacíos y la limpieza ya enganchada.
    });
    // Resalta el campo activo
    _userFocus.addListener(() => setState(() {}));
    _passFocus.addListener(() => setState(() {}));
  }

  /// 1.39 (G14-03): el aviso de «sesión cerrada» puede
  /// llegar DESPUÉS de montar la pantalla (la detección de
  /// sesión es asíncrona: cuenta suspendida, token
  /// revocado). Sin esto, el aviso que llegaba tarde se
  /// perdía y el formulario quedaba en blanco sin
  /// explicación. Solo manda un aviso NUEVO (distinto del
  /// anterior): si el padre re-monta con el mismo, no se
  /// resucita uno que el usuario ya descartó tecleando.
  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final aviso = widget.aviso;
    if (aviso != null && aviso != oldWidget.aviso) {
      setState(() {
        _error = aviso;
        _errorEsAviso = true;
      });
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _user.dispose();
    _pass.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  /// 136-437: al primer cambio de texto, el error/aviso
  /// anterior deja de mandar sobre el formulario.
  void _limpiarErrorAlTeclear() {
    if (_error != null && mounted) {
      setState(() {
        _error = null;
        _errorEsAviso = false;
      });
    }
  }

  /// v1.0.12: verifica si el dispositivo está vinculado al usuario.
  /// Devuelve true si no hay vinculación activa o si coincide.
  Future<bool> _verificarDispositivo(String username) async {
    try {
      final perfil = PerfilService.instance;
      if (!await perfil.getVincularDispositivo()) return true;
      final actual = await perfil.getDeviceId();
      final vinculado =
          await perfil.getDispositivoVinculado(username.toLowerCase());
      if (vinculado == null || vinculado.isEmpty) {
        // Primera vez: vincula automáticamente
        await perfil.setDispositivoVinculado(
            username.toLowerCase(), actual);
        return true;
      }
      return vinculado == actual;
    } catch (e) {
      // v1.4.0 (Argón §8): prohibido el fail-open SILENCIOSO. La
      // vinculación es 100% local (SharedPreferences), sin respuesta
      // de servidor que pueda negar el acceso: bloquear la entrada
      // por un fallo local dejaría fuera a un entrenador legítimo
      // sin ganar seguridad real. Se registra el fallo en la
      // bitácora (visible para el dueño) y se permite entrar.
      AppLog.error('login', 'verificar_dispositivo_fallo', d: '$e');
      return true;
    }
  }

  Future<void> _entrar() async {
    // 1.36 H-C1 (136-433): guarda de reentrada — el botón
    // se sustituye por el spinner, pero el Enter del campo
    // de contraseña seguía llamando y podía duplicar el
    // signIn.
    if (_cargando) return;
    final u = _user.text.trim();
    final p = _pass.text;
    // 1.36 H-C1 (136-462): si teclea un «@», el alias se
    // convertiría en OTRO usuario en silencio y el fallo
    // se leería como credenciales malas: se avisa de que
    // basta el nombre, sin dominio, y no se intenta.
    if (u.contains('@')) {
      setState(() {
        _error = 'Escribe solo tu nombre de usuario, sin '
            'el @ ni el dominio.';
        _errorEsAviso = false;
      });
      return;
    }
    if (u.isEmpty || p.isEmpty) {
      setState(() {
        _error = 'Escribe usuario y contraseña';
        _errorEsAviso = false;
      });
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
      _errorEsAviso = false;
    });
    // v1.4.4: el messenger se captura ANTES de entrar: en cuanto
    // nazca la sesión, la raíz puede desmontar esta pantalla y el
    // contexto dejaría de ser válido para mostrar avisos.
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _auth.signIn(u, p);
      // v1.2.2: descarga perfil (móvil/carnet) si lo local está vacío
      // (sobrevive reinstalaciones)
      // 1.36 H-C1 (136-563): en SEGUNDO PLANO — con la red
      // colgada, el await retenía la entrada hasta el
      // timeout (12 s) antes de dejar pasar al usuario.
      unawaited(PerfilService.instance
          .descargarPerfilSiVacio()
          .catchError((_) {}));
      // Guarda el usuario para la próxima vez
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('ultimo_usuario', u);
      });
      // v1.4.4: ya NO se navega a Inicio a mano: la raíz
      // (RaizSesion) detecta la sesión nueva y muestra Inicio.
      // (El pushReplacement anterior reemplazaba la ruta raíz y
      // dejaba la app sin raíz reactiva: un cierre de sesión
      // posterior no volvía a Login.)
      // v1.0.12: verifica vinculación de dispositivo (100% local;
      // avisa pero NUNCA bloquea la entrada — decisión Argón
      // v1.4.0 §8). Va antes de arrancar la sincronización, como
      // en el flujo original, y su aviso usa el messenger
      // capturado al inicio (panel v1.4.4).
      final vinculado = await _verificarDispositivo(u);
      if (!vinculado) {
        // Gramática de avisos (1.23, B6/H-04): sobre el
        // messenger capturado antes de navegar, vía el helper
        // sin contexto (el de esta pantalla ya no es válido
        // tras el await); el helper limpia la cola igual.
        mostrarSnackEnMessenger(
          messenger,
          'Entrando desde un dispositivo no vinculado',
          significado: SignificadoChip.alerta,
        );
      }
      // sincroniza al entrar
      SyncEngine.instance.run();
    } catch (e) {
      // A10-20·h: la raíz puede haber desmontado la pantalla
      // durante el await — el setState del catch va con
      // guarda mounted.
      if (!mounted) return;
      setState(() {
        _cargando = false;
        // Yunque R5-M5-2: credenciales ≠ red. Sin esto, un
        // entrenador sin cobertura creía que su contraseña
        // estaba mal (y pedía reseteos innecesarios), y una
        // contraseña mala se atribuía a «la conexión».
        _error = mensajeErrorLogin(e);
        _errorEsAviso = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 1.35 (UX-06): UNA sola puerta con la del PIN —
      // el logo del gym a pantalla completa como
      // escenario (1.41-12: antes era el arte del rayo)
      // y el velo grafito calculado para que
      // los campos se lean igual que sobre el degradado
      // carbón de antes (más denso al pie, donde viven
      // los campos). Si el activo fallara, el velo solo
      // sigue siendo la puerta oscura de siempre.
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            // 1.41-12 (veredicto de campo de Jc, 2026-11-30):
            // el logo REAL del gym sustituye al arte del rayo.
            'assets/logo.jpg',
            fit: BoxFit.cover,
            // A10-03·h: el activo es 1024²; decodificar a su
            // tamaño nativo como mucho, nunca por encima.
            cacheWidth: 1024,
            cacheHeight: 1024,
            errorBuilder: (_, __, ___) => const SizedBox.expand(),
          ),
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                // El velo respira arriba (la zona del
                // logo: la marca se reconoce) y se cierra
                // donde viven los campos (su contraste
                // es el de siempre: cristal grafito
                // sobre velo denso).
                colors: [
                  AppColores.pizarra.withValues(alpha: 0.78),
                  AppColores.pizarra.withValues(alpha: 0.90),
                  AppColores.pizarra.withValues(alpha: 0.95),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
          SafeArea(
          child: FadeTransition(
            opacity: _fade,
            child: SlideTransition(
              position: _slide,
              // 1.50 (B10b-01): la columna conoce la altura
              // del viewport (minHeight + IntrinsicHeight,
              // el patrón del PIN): el hueco flexible sobre
              // «Entrar» empuja la zona de acción al fondo
              // en pantallas altas, y en las cortas el
              // scroll sigue mandando — el logo recogido
              // de F2D-36 no se toca.
              child: LayoutBuilder(
                builder: (ctx, caja) => SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.xl),
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: caja.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                  children: [
                    const SizedBox(height: AppEspacio.xxl),
                    // Logo
                    // 1.35 (UX-06): sin recorte circular —
                    // el logo se apoya sobre el arte en su
                    // cuadrado redondeado, con su resplandor.
                    Container(
                      decoration: BoxDecoration(
                        // 1.39 (GC-13): fondo grafito tras el
                        // contain — el del propio arte del logo.
                        color: AppColores.grafitoTactico,
                        borderRadius:
                            BorderRadius.circular(AppRadio.xl),
                        boxShadow: [
                          BoxShadow(
                            color: AppColores.naranja
                                .withValues(alpha: 0.3),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(AppRadio.xl),
                        child: Image.asset('assets/logo.jpg',
                            // F2D-36 (085-08): la marca no
                            // entierra la tarea — logo más
                            // recogido para que el primer
                            // viewport llegue a «Entrar» aun
                            // con el teclado abierto.
                            height: 96,
                            width: 96,
                            // A10-03·h: 96 dp a la densidad
                            // mayor (x4) = 384 px; no bajar
                            // de los píxeles mostrados.
                            cacheWidth: 384,
                            cacheHeight: 384,
                            // 1.39 (GC-13): contain — el arte
                            // no es cuadrado y cover recortaba
                            // el wordmark («RON BODY GYM»).
                            fit: BoxFit.contain,
                            // 1.36 H-C1 (136-434): como el
                            // fondo — si el logo faltara, un
                            // rayo de marca, no un error
                            // crudo sobre la puerta.
                            errorBuilder: (_, __, ___) =>
                                const Icon(Icons.bolt_rounded,
                                    size: 64,
                                    color: AppColores.naranja)),
                      ),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    // F2D-36 (085-08): fuera la marca duplicada
                    // — el arte del logo ya trae el wordmark
                    // «IRON BODY»; debajo solo queda el nombre
                    // de ESTA app.
                    const SizedBox(height: AppEspacio.xs),
                    Text('G E S T I Ó N',
                        style: AppTexto.etiqueta.copyWith(
                            color: AppColores.textoSobreOscuroSuave,
                            fontWeight: FontWeight.normal,
                            letterSpacing: 4)),
                    const SizedBox(height: AppEspacio.xxl),
                    // Campo usuario.
                    // F2D-36 (085-10): teclado de TEXTO — el
                    // usuario es un alias, no un correo; el
                    // teclado de correo invitaba la «@» que
                    // el propio login reprocha después.
                    _campoOscuro(
                      controller: _user,
                      focusNode: _userFocus,
                      hint: 'Usuario',
                      icono: Icons.person_rounded,
                      textCapitalization: TextCapitalization.none,
                      keyboardType: TextInputType.text,
                      autofillHints: const [AutofillHints.username],
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) =>
                          _passFocus.requestFocus(),
                    ),
                    const SizedBox(height: AppEspacio.md),
                    // Campo contraseña.
                    // 1.35 (UI-16): pista de autorrelleno de
                    // contraseña y «Entrar» desde su teclado.
                    _campoOscuro(
                      controller: _pass,
                      focusNode: _passFocus,
                      hint: 'Contraseña',
                      icono: Icons.lock_rounded,
                      obscure: !_verPass,
                      autofillHints: const [AutofillHints.password],
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      suffix: IconButton(
                        // 1.50 (B10b-02): el ojo del login
                        // lleva tooltip y suelo de 48
                        // declarados — era un IconButton
                        // pelado trasplantado como sufijo,
                        // sin nombre para el lector ni suelo
                        // escrito en el widget.
                        tooltip: _verPass
                            ? 'Ocultar contraseña'
                            : 'Mostrar contraseña',
                        constraints: const BoxConstraints(
                            minWidth: 48, minHeight: 48),
                        icon: Icon(
                            _verPass
                                ? Icons.visibility_off_rounded
                                : Icons.visibility_rounded,
                            color: AppColores.textoSobreOscuroMedio),
                        onPressed: () => setState(
                            () => _verPass = !_verPass),
                      ),
                      onSubmitted: (_) => _entrar(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppEspacio.md),
                      // 1.36 H-B1 (136-436): aviso de sesión
                      // (alerta, región viva que lo anuncia)
                      // separado del error de login (error).
                      Semantics(
                        container: true,
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.md,
                              vertical: AppEspacio.sm),
                          decoration: BoxDecoration(
                            color: (_errorEsAviso
                                    ? AppColores.alerta
                                    : AppColores.error)
                                .withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(
                                AppRadio.md),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                  _errorEsAviso
                                      ? Icons.warning_amber_rounded
                                      : Icons.error_outline_rounded,
                                  color: _errorEsAviso
                                      ? AppColores.alerta
                                      : AppColores.error,
                                  size: 18),
                              const SizedBox(
                                  width: AppEspacio.sm),
                              Expanded(
                                child: Text(_error!,
                                    // F2D-36 (085-11): el texto
                                    // del banner usa el token de
                                    // SU significado — aviso en
                                    // alerta, error en error.
                                    style: AppTexto.secundario.copyWith(color: _errorEsAviso ? AppColores.alertaTextoOscuro : AppColores.errorTextoOscuro)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    // 1.50 (B10b-01): el hueco flexible —
                    // con sitio, «Entrar» y el pie viven al
                    // fondo; sin sitio, vale cero y manda
                    // el scroll.
                    const Spacer(),
                    const SizedBox(height: AppEspacio.xl),
                    // Botón entrar
                    _cargando
                        ? const SizedBox(
                            height: 56,
                            child: Center(
                                child: CircularProgressIndicator(
                                    color:
                                        AppColores.naranja)),
                          )
                        : BotonPrimario(
                            texto: 'Entrar',
                            icono: Icons.login_rounded,
                            onPressed: _entrar,
                          ),
                    const SizedBox(height: AppEspacio.lg),
                    Text(
                      'Si ya entraste en este teléfono, la app se abre sola aunque no haya conexión.\n'
                      'Todo se guarda y sincroniza solo.',
                      style: AppTexto.metadato.copyWith(color: AppColores.textoSobreOscuroMedio),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppEspacio.xxl),
                    Text(
                      '© Creado por JcTr0602',
                      // F2D-36 (085-07): el pie no baja del
                      // peldaño Medio (≥4,5:1) — Tenue era
                      // 3,56:1 y Mínimo aún menos.
                      style: AppTexto.metadato.copyWith(color: AppColores.textoSobreOscuroMedio),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    ConVersion(
                      builder: (v) => Text(
                        'v$v',
                        style: AppTexto.minuscula.copyWith(color: AppColores.textoSobreOscuroMedio),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                    ],
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
          ),
        ],
      ),
    );
  }

  /// Campo de texto oscuro con borde naranja brillante al enfocar
  /// (estilo del mockup v1.1).
  Widget _campoOscuro({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required IconData icono,
    bool obscure = false,
    Widget? suffix,
    TextCapitalization textCapitalization =
        TextCapitalization.none,
    TextInputType? keyboardType,
    Iterable<String>? autofillHints,
    bool autocorrect = true,
    bool enableSuggestions = true,
    TextInputAction? textInputAction,
    void Function(String)? onSubmitted,
  }) {
    final enfocado = focusNode.hasFocus;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadio.lg),
        boxShadow: enfocado
            ? [
                BoxShadow(
                  color: AppColores.naranja
                      .withValues(alpha: 0.4),
                  blurRadius: 16,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        obscureText: obscure,
        textCapitalization: textCapitalization,
        keyboardType: keyboardType,
        autofillHints: autofillHints,
        autocorrect: autocorrect,
        enableSuggestions: enableSuggestions,
        textInputAction: textInputAction,
        style: const TextStyle(color: AppColores.textoSobreOscuro),
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          // F2D-36 (085-11): etiqueta PERSISTENTE — al
          // teclear, el nombre del campo sigue visible
          // flotando, no desaparece con la pista.
          labelText: hint,
          labelStyle:
              const TextStyle(color: AppColores.textoSobreOscuroMedio),
          floatingLabelStyle:
              const TextStyle(color: AppColores.textoSobreOscuroMedio),
          hintText: hint,
          // 1.36 (136-290): la pista es texto FUNCIONAL —
          // peldaño Medio (6,0:1), no Tenue (3,56).
          hintStyle:
              const TextStyle(color: AppColores.textoSobreOscuroMedio),
          // 1.36 H-B1 (136-435): la familia sobreOscuro es
          // UNA — texto, pista e icono salen de sus tokens
          // (el icono iba con textoSecundario del tema, que
          // en tema claro es gris oscuro sobre el grafito).
          prefixIcon: Icon(icono,
              color: AppColores.textoSobreOscuroMedio),
          suffixIcon: suffix,
          // 1.50 (B10b-02): el hueco del sufijo declara
          // su suelo — el ojo no queda estrangulado por
          // el hueco por defecto del campo.
          suffixIconConstraints:
              const BoxConstraints(minWidth: 48, minHeight: 48),
          filled: true,
          // 1.35 (UX-06): cristal grafito — el relleno
          // se vuelve translúcido sobre el velo y el
          // arte se insinúa tras el campo sin pelear
          // con el texto (el velo mantiene el contraste
          // de siempre).
          fillColor:
              AppColores.grafitoTactico.withValues(alpha: 0.78),
          border: OutlineInputBorder(
            borderRadius:
                BorderRadius.circular(AppRadio.lg),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius:
                BorderRadius.circular(AppRadio.lg),
            borderSide: const BorderSide(
                color: AppColores.bordeOscuro),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius:
                BorderRadius.circular(AppRadio.lg),
            borderSide: const BorderSide(
                color: AppColores.naranja, width: 2),
          ),
          contentPadding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg,
              vertical: AppEspacio.lg),
        ),
      ),
    );
  }
}
