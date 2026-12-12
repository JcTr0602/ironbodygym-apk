/// Modo claro/oscuro/sistema y tamaño de letra (se guardan en el teléfono).
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'perfil.dart';

class ThemeController {
  static final ValueNotifier<ThemeMode> mode =
      ValueNotifier(ThemeMode.system);
  static final ValueNotifier<double> fontScale =
      ValueNotifier(1.0);
  // v1.2.5 (3.4): alto contraste (WCAG AA).
  static final ValueNotifier<bool> altoContraste =
      ValueNotifier(false);

  // 1.32 «Mostrador Táctico»: Modo Sol (claro de Papel Frío para
  // el sol directo del mostrador). SOLO manual, de 1 toque en la
  // cabecera — guarda del contraste de Argón: el encendido
  // automático por sensor de luz queda APAGADO por defecto y NO
  // se implementa (Jc trabaja bajo techo la mayor parte del día;
  // un parpadeo de tema a media venta es inaceptable). No hay
  // ningún código de sensor en la app.
  static final ValueNotifier<bool> modoSol = ValueNotifier(false);
  static const _kModoSol = 'modo_sol_v1';

  /// 1.35 (UI-20): «Reducir movimiento» de la app (además
  /// del del sistema): cuando está activo, el builder de
  /// la raíz presenta MediaQuery.disableAnimations y
  /// todas las primitivas que lo respetan nacen puestas.
  static final ValueNotifier<bool> reducirMovimiento =
      ValueNotifier(false);
  static const _kReducirMovimiento = 'reducir_movimiento_v1';

  static ThemeMode _aMode(String tema) {
    switch (tema) {
      case 'claro':
        return ThemeMode.light;
      case 'oscuro':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    // Migración del formato anterior ('theme': 'dark'/'light').
    var tema = p.getString('tema');
    if (tema == null) {
      final viejo = p.getString('theme');
      if (viejo == 'dark') {
        tema = 'oscuro';
      } else if (viejo == 'light') {
        tema = 'claro';
      }
      if (tema != null) {
        await p.setString('tema', tema);
        await p.remove('theme');
      }
    }
    mode.value = _aMode(tema ?? 'sistema');
    // 1.49 (A7f-03): tamaño de letra y alto contraste son
    // lecturas independientes: nacen a la vez y se esperan
    // juntas, no en serie tras SharedPreferences.
    final lecturas = await Future.wait<dynamic>([
      PerfilService.instance.getTamanoLetra(),
      PerfilService.instance.getAltoContraste(),
    ]);
    fontScale.value = lecturas[0] as double;
    // v1.2.5 (3.4): alto contraste.
    altoContraste.value = lecturas[1] as bool;
    // 1.32: Modo Sol persistido (default apagado).
    modoSol.value = p.getBool(_kModoSol) ?? false;
    // 1.35 (UI-20): Reducir movimiento persistido.
    reducirMovimiento.value =
        p.getBool(_kReducirMovimiento) ?? false;
  }

  /// 1.32: enciende/apaga el Modo Sol y lo persiste. Al apagarlo
  /// manda de nuevo el modo elegido (sistema/claro/oscuro).
  static Future<void> setModoSol(bool v) async {
    modoSol.value = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kModoSol, v);
  }

  static Future<void> setTema(String tema) async {
    // 1.39 (G14-07): cambiar el tema APAGA el Modo Sol. Con
    // el Sol encendido, `themeMode` de la raíz ignora el
    // modo elegido (main.dart: solActivo ? light : mode) y
    // la acción «Tema claro/oscuro» era una puerta muerta:
    // se tocaba y nada visible cambiaba.
    if (modoSol.value) await setModoSol(false);
    await PerfilService.instance.setTema(tema);
    mode.value = _aMode(tema);
  }

  static Future<void> setFontScale(double v) async {
    final c = v.clamp(0.85, 1.3);
    await PerfilService.instance.setTamanoLetra(c);
    fontScale.value = c;
  }

  /// v1.2.5 (3.4): activa/desactiva el alto contraste.
  static Future<void> setAltoContraste(bool v) async {
    await PerfilService.instance.setAltoContraste(v);
    altoContraste.value = v;
  }

  /// 1.35 (UI-20): activa/desactiva el «Reducir
  /// movimiento» de la app y lo persiste.
  static Future<void> setReducirMovimiento(bool v) async {
    reducirMovimiento.value = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kReducirMovimiento, v);
  }

  /// Rota sistema → claro → oscuro → sistema (botón de la cabecera).
  /// 1.36 H-C1 (136-328): avanza desde [mode] — la fuente
  /// VISIBLE — y persiste después vía [setTema]; antes releía
  /// el valor guardado y, si el guardado divergía del visible
  /// (p. ej. un setTema a medias), el ciclo saltaba desde un
  /// tema que el usuario no estaba viendo.
  static Future<void> ciclo() async {
    final sig = switch (mode.value) {
      ThemeMode.system => 'claro',
      ThemeMode.light => 'oscuro',
      ThemeMode.dark => 'sistema',
    };
    await setTema(sig);
  }
}
