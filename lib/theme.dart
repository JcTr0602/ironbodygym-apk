/// Modo claro/oscuro/sistema y tamaño de letra (se guardan en el teléfono).
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'perfil.dart';

class ThemeController {
  // 1.50 (B5b-16): sin preferencia guardada la app nace
  // en OSCURO — la casa es oscuro-primero; antes nacía
  // en «sistema» y un teléfono en claro abría la app en
  // claro contra su identidad.
  static final ValueNotifier<ThemeMode> mode =
      ValueNotifier(ThemeMode.dark);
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
    // 1.50 (A7f-12): la carga va protegida — un fallo de
    // lectura de preferencias no tumba el arranque del
    // tema: lo ya leído se queda y lo demás nace por
    // defecto (main además espera este futuro con su red
    // degradable, pero load ya no depende de ella).
    try {
      await _loadInterno();
    } catch (_) {}
  }

  static Future<void> _loadInterno() async {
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
    // 1.50 (B5b-16): sin preferencia, el defecto es
    // «oscuro», no «sistema».
    mode.value = _aMode(tema ?? 'oscuro');
    // 1.49 (A7f-03): tamaño de letra y alto contraste son
    // lecturas independientes: nacen a la vez y se esperan
    // juntas, no en serie tras SharedPreferences.
    final lecturas = await Future.wait<dynamic>([
      PerfilService.instance.getTamanoLetra(),
      PerfilService.instance.getAltoContraste(),
    ]);
    // 1.50 (A7f-12): acotada TAMBIÉN al publicar — la
    // lectura ya acota en PerfilService, y esta es la
    // segunda barrera ante cualquier otra vía de entrada.
    fontScale.value = (lecturas[0] as double).clamp(0.85, 1.3);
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
    // 1.50 (A7f-12): orden único de los setters —
    // PERSISTIR y luego PUBLICAR (tema, letra y contraste
    // ya lo hacían así; Sol y reducir movimiento
    // publicaban antes de persistir y un fallo a mitad
    // dejaba la UI diciendo lo que el disco no guardó).
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kModoSol, v);
    modoSol.value = v;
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
    // 1.50 (A7f-12): persistir → publicar, como todos.
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kReducirMovimiento, v);
    reducirMovimiento.value = v;
  }

  /// Rota sistema → claro → oscuro → sistema (botón de la cabecera).
  /// 1.36 H-C1 (136-328): avanza desde [mode] — la fuente
  /// VISIBLE — y persiste después vía [setTema]; antes releía
  /// el valor guardado y, si el guardado divergía del visible
  /// (p. ej. un setTema a medias), el ciclo saltaba desde un
  /// tema que el usuario no estaba viendo.
  static Future<void> ciclo() async {
    // 1.50 (A7f-13): el ciclo avanza desde el tema VISIBLE
    // efectivo, no desde mode.value a secas — con el Modo
    // Sol activo lo visible es CLARO aunque mode sea
    // system, y avanzar desde system aterrizaba en 'claro'
    // (claro→claro: toque muerto, contra el propio
    // comentario de setTema). setTema apaga el Sol al
    // entrar, así que el paso calculado desde lo visible
    // es el que el usuario ve cambiar.
    final visible = modoSol.value ? ThemeMode.light : mode.value;
    final sig = switch (visible) {
      ThemeMode.system => 'claro',
      ThemeMode.light => 'oscuro',
      ThemeMode.dark => 'sistema',
    };
    await setTema(sig);
  }
}

/// 1.51 (B5b-16, resto): la etiqueta del tema que Ajustes
/// enseña dice lo que se VE, no solo lo guardado — con el
/// Modo Sol encendido lo visible es el claro de Papel
/// Frío aunque el tema guardado sea otro, y la fila lo
/// nombra «Sol». Sin Sol, la etiqueta es la del tema
/// guardado de siempre. PURA (la divergencia de ejecución
/// ya la corrigió A7f-13; esto es solo la etiqueta).
String etiquetaTemaAjustes({
  required String temaGuardado,
  required bool modoSolActivo,
}) {
  if (modoSolActivo) return 'Sol';
  switch (temaGuardado) {
    case 'claro':
      return 'Claro';
    case 'oscuro':
      return 'Oscuro';
    default:
      return 'Según el sistema';
  }
}
