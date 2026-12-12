// lib/ui/arranque_marca.dart
// 1.35 (UX-14): momento de marca al abrir. La marca se
// monta SOBRE la carga que la app ya hace al arrancar (la
// raíz pinta la pantalla real desde el primer frame,
// debajo): no se añade ni un milisegundo de espera y la
// capa se retira sola tras una pausa breve y un fundido
// corto. F2F-09: mientras la marca opaca se ve, absorbe
// los toques (lo visible = lo tocable).
// Con «reducir movimiento» (sistema o preferencia de la
// app, que ya viaja en MediaQuery) el fundido es
// instantáneo. Solo vive en el arranque en frío: la raíz
// lo monta una vez por proceso.
// 1.36 (campo de Jc, 2026-11-18): la composición original
// era el arte del rayo a pantalla completa, y en la mano
// se leía como «una imagen de un rayo» suelta. La marca
// que abre la app pasa a ser el LOGO del gym, centrado
// sobre grafito con su resplandor — la misma puerta que
// el login — y la etiqueta «GESTIÓN» al pie. El rayo
// queda solo como respaldo si el logo faltara.
import 'dart:async';

import 'package:flutter/material.dart';

import 'diseno.dart';

/// Cuánto se queda la marca tras el primer frame antes de
/// fundirse. Es pausa de LECTURA sobre la carga existente,
/// no una espera añadida: la pantalla de debajo ya es la
/// real — pero NO recibe los toques mientras la marca
/// está en pantalla: la capa los absorbe (AbsorbPointer,
/// F2F-09: lo visible es lo tocable) durante la marca y
/// el fundido.
const duracionMarcaArranque = Duration(milliseconds: 450);

class EnvoltorioArranqueMarca extends StatefulWidget {
  final Widget child;
  const EnvoltorioArranqueMarca({super.key, required this.child});

  @override
  State<EnvoltorioArranqueMarca> createState() =>
      _EnvoltorioArranqueMarcaState();
}

class _EnvoltorioArranqueMarcaState
    extends State<EnvoltorioArranqueMarca> {
  /// 0 = marca visible · 1 = fundiéndose · 2 = fuera.
  int _fase = 0;
  Timer? _temporizador;

  /// 1.50 (A7f-15): temporizador de SEGURIDAD de la fase
  /// 1: el paso a fase 2 dependía solo del onEnd de
  /// AnimatedOpacity; si ese callback no llega (fundido
  /// interrumpido, árbol reconstruido), el AbsorbPointer
  /// se quedaba absorbiendo toques para siempre sobre la
  /// app ya cargada. Al entrar en fase 1 se arma un plazo
  /// holgado (500 ms > los 250 ms del fundido) que retira
  /// la capa igual; el onEnd normal lo cancela.
  Timer? _seguridad;
  static const _plazoSeguridad = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _temporizador = Timer(duracionMarcaArranque, () {
        if (!mounted) return;
        setState(() => _fase = 1);
        _seguridad?.cancel();
        _seguridad = Timer(_plazoSeguridad, () {
          if (mounted && _fase == 1) setState(() => _fase = 2);
        });
      });
    });
  }

  @override
  void dispose() {
    _temporizador?.cancel();
    _seguridad?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_fase == 2) return widget.child;
    final sinMovimiento = MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          // F2F-09 (105-22): mientras la marca OPACA está en
          // pantalla, ella recibe los toques: lo que se ve es
          // lo que se toca (antes IgnorePointer dejaba caer
          // los toques a la pantalla de debajo, invisible
          // tras la marca, durante el arranque).
          child: AbsorbPointer(
            child: AnimatedOpacity(
              opacity: _fase == 0 ? 1 : 0,
              duration: sinMovimiento
                  ? Duration.zero
                  : const Duration(milliseconds: 250),
              onEnd: () {
                // Con duración cero (reducir movimiento) el
                // fin llega DURANTE el build: el setState se
                // difiere al post-frame o explota.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _fase == 1) {
                    // 1.50 (A7f-15): el camino normal
                    // cancela el temporizador de seguridad.
                    _seguridad?.cancel();
                    setState(() => _fase = 2);
                  }
                });
              },
              // 1.49 (A7f-02): la capa de marca va
              // aislada en su propia capa de repintado
              // durante el fundido: el fundido no
              // repinta la pantalla de debajo.
              child: const RepaintBoundary(child: MarcaArranque()),
            ),
          ),
        ),
      ],
    );
  }
}

/// La composición de marca: el logo del gym centrado
/// sobre grafito, con su resplandor naranja y la
/// etiqueta de la app al pie. El logo ya trae el
/// wordmark («IRON B⚡DY GYM»): no se repite en texto.
/// Pública desde la 1.39 (Argón H-04): el velo del
/// arranque en frío de HomeScreen pinta ESTA misma cara
/// mientras la revisión de bloqueo corre — la puerta es
/// una sola, dure lo que dure la revisión.
class MarcaArranque extends StatelessWidget {
  const MarcaArranque();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColores.pizarra,
      child: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                key: const ValueKey('marcaArranqueLogo'),
                decoration: BoxDecoration(
                  // 1.39 (G14-06): fondo grafito tras el
                  // contain — el del propio arte del logo,
                  // como en el login (GC-13).
                  color: AppColores.grafitoTactico,
                  borderRadius: BorderRadius.circular(AppRadio.xl),
                  boxShadow: [
                    BoxShadow(
                      color: AppColores.naranja.withValues(alpha: 0.3),
                      blurRadius: 24,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadio.xl),
                  child: Image.asset('assets/logo.jpg',
                      height: 156,
                      width: 156,
                      // 1.49 (A7f-02): decodificar a la
                      // medida pintada (156 × densidad),
                      // no a la resolución intrínseca.
                      cacheWidth: (156 *
                              MediaQuery.devicePixelRatioOf(context))
                          .round(),
                      cacheHeight: (156 *
                              MediaQuery.devicePixelRatioOf(context))
                          .round(),
                      // 1.39 (G14-06): contain, como en el
                      // login — cover recortaba el wordmark
                      // por los lados («RON BODY GYM»).
                      fit: BoxFit.contain,
                      // Como en la puerta (H-C1): si el logo
                      // faltara, un rayo de marca, no una
                      // caja rota sobre el arranque.
                      // F2F-09 (105-23): el respaldo conserva
                      // el tamaño de la tarjeta (156): antes
                      // el icono de 72 encogía la composición.
                      errorBuilder: (_, __, ___) => const SizedBox(
                          width: 156,
                          height: 156,
                          child: Center(
                              child: Icon(Icons.bolt_rounded,
                                  size: 72, color: AppColores.naranja)))),
                ),
              ),
              const SizedBox(height: AppEspacio.lg),
              Container(
                width: 56,
                height: 3,
                decoration: BoxDecoration(
                  color: AppColores.naranja,
                  borderRadius:
                      BorderRadius.circular(AppRadio.circular),
                ),
              ),
              const SizedBox(height: AppEspacio.sm),
              // F2F-09 (105-23): la etiqueta espaciada se
              // anuncia como «Gestión», no letra a letra.
              Semantics(
                label: 'Gestión',
                child: ExcludeSemantics(
                  child: Text(
                    'G E S T I Ó N',
                    style: AppTexto.etiqueta.copyWith(
                      color: AppColores.textoSobreOscuroSuave,
                      fontWeight: FontWeight.normal,
                      letterSpacing: 4,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
