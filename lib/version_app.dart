/// La versión de la app, leída del paquete instalado —
/// ÚNICA fuente de verdad (E1-G2 · censo #27 extendido,
/// DEFECTOS_CAMPO §8).
///
/// Hasta la 1.39 la versión vivía escrita a mano en
/// `AppConfig.appVersion` ('1.37.1+99') y se quedó dos
/// bumps atrás: el pie del Negocio, Ajustes, Ayuda,
/// Administración, el login, las novedades y los
/// diagnósticos exportados enseñaban una versión que
/// no era la instalada. La constante desaparece: todo
/// bebe de aquí, y aquí se lee del paquete
/// (package_info_plus), que es lo que el teléfono
/// lleva instalado de verdad.
///
/// La lectura es asíncrona (canal de plataforma) pero
/// se hace UNA sola vez por proceso: el futuro se
/// comparte y el resultado queda en caché ([enCache] /
/// [escuchable]) para las superficies que pintan en
/// síncrono. El arranque la dispara con [precargar]
/// sin esperarla — ningún primer pintado la espera y
/// ninguna superficie reserva un hueco: cuando la
/// lectura aterriza (milisegundos), las superficies
/// visibles repintan solas vía [ConVersion].
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';

class VersionApp {
  VersionApp._();

  static Future<String>? _futuro;
  static final ValueNotifier<String?> _valor =
      ValueNotifier<String?>(null);

  /// La versión ya leída (el literal 'version+build'
  /// del paquete), o null si la lectura aún no
  /// aterrizó.
  static String? get enCache => _valor.value;

  /// Escuchable con la versión (null hasta que aterriza).
  static ValueListenable<String?> get escuchable => _valor;

  /// Lee la versión del paquete instalado, compuesta
  /// como 'version+build' (el mismo literal que trae
  /// el pubspec). Todas las llamadas comparten el
  /// mismo futuro: la plataforma se pregunta una sola
  /// vez por proceso y el resultado queda en caché.
  static Future<String> leer() {
    // 1.44 (cierre): si la lectura YA aterrizó, se devuelve
    // el valor en un futuro nuevo en vez del futuro en
    // caché: aquel futuro se completó a través del canal de
    // plataforma del primer llamante y esperarlo desde otra
    // zona (en los tests, el segundo testWidgets del mismo
    // archivo que bombea una pantalla que lee la versión)
    // puede no volver nunca, aunque el valor ya se conoce.
    // En producción el comportamiento es idéntico: la
    // plataforma se sigue preguntando una sola vez.
    final ya = _valor.value;
    if (ya != null) return Future.value(ya);
    return _futuro ??= () async {
      try {
        final info = await PackageInfo.fromPlatform();
        final v = info.buildNumber.isEmpty
            ? info.version
            : '${info.version}+${info.buildNumber}';
        _valor.value = v;
        return v;
      } catch (_) {
        // Sin plataforma legible (tests sin mock,
        // arranque degradado): la versión queda vacía
        // en vez de tumbar al llamante — las superficies
        // enseñan su texto sin la cifra y los
        // diagnósticos salen sin sello, nunca un error
        // nuevo por culpa de la versión.
        _valor.value = '';
        return '';
      }
    }();
  }

  /// A4A-11 (1.49): el versionCode entero tras el
  /// último '+' de [leer], en un solo sitio (antes
  /// copiado en el controlador y en la fuente).
  static Future<int> versionCodeEntero() async {
    final texto = await leer();
    final mas = texto.lastIndexOf('+');
    if (mas >= 0) return int.tryParse(texto.substring(mas + 1)) ?? 0;
    return 0;
  }

  /// Dispara la lectura sin esperarla (arranque): las
  /// superficies la encontrarán en caché.
  static void precargar() {
    unawaited(leer());
  }

  /// Sello SÍNCRONO para registros que jamás deben
  /// bloquear a su llamante (el diario y la huella del
  /// ciclo de sync): la versión en caché si ya aterrizó;
  /// si no, dispara la lectura sin esperarla y devuelve
  /// ''. Corrección de la integración E1: los dos sitios
  /// del ciclo que esperaban `leer()` dejaban el ciclo
  /// vivo dentro de `SyncEngine._conLock` cuando la
  /// respuesta de plataforma no aterrizaba (en los tests
  /// sin mock, la corrida nunca cerraba y su latido de
  /// 60 s quedaba pendiente al desmontar); el arranque
  /// ya precarga la lectura, así que en producción la
  /// caché está poblada mucho antes del primer ciclo.
  static String sello() {
    final v = _valor.value;
    if (v != null) return v;
    precargar();
    return '';
  }
}

/// Pinta [builder] con la versión real del paquete: la
/// de caché si ya aterrizó; si no, dispara la lectura
/// y repinta en cuanto aterrice (mientras tanto,
/// [builder] recibe '' — el texto envolvente se pinta
/// igual y la cifra entra sola, sin hueco reservado).
class ConVersion extends StatelessWidget {
  const ConVersion({super.key, required this.builder});

  final Widget Function(String version) builder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: VersionApp.escuchable,
      builder: (context, version, _) {
        if (version == null) {
          VersionApp.precargar();
          return builder('');
        }
        return builder(version);
      },
    );
  }
}
