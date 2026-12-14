/// CORR-GINT A-14 (G-INT-17, adjudicación del pase Neon
/// de integración de Gestión): icono de notificación
/// monocromo y TextPainter desechado.
///
/// - setSmallIcon con el mipmap a color del launcher no
///   es válido como icono pequeño (Android lo tiñe por el
///   alfa): ambas notificaciones (push y recordatorio
///   local) usan el drawable vectorial ic_notificacion,
///   silueta del rayo de marca en blanco.
/// - El TextPainter que mide el rótulo en servicios.dart
///   se desecha tras leer su ancho (fuga de párrafo
///   nativo por build).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el drawable de notificación existe y es una '
      'silueta vectorial monocroma', () {
    final f = File(
        'android/app/src/main/res/drawable/ic_notificacion.xml');
    expect(f.existsSync(), isTrue);
    final xml = f.readAsStringSync();
    expect(xml.contains('<vector'), isTrue);
    expect(xml.contains('android:fillColor="#FFFFFF"'), isTrue,
        reason: 'monocromo: solo el alfa pinta');
  });

  test('ambas notificaciones usan el drawable y ya no el '
      'mipmap a color', () {
    for (final ruta in [
      'android/app/src/main/kotlin/com/ironbodygym/'
          'ironbody_gym/IronBodyMessagingService.kt',
      'android/app/src/main/kotlin/com/ironbodygym/'
          'ironbody_gym/RecordatorioReceiver.kt',
    ]) {
      final kt = File(ruta).readAsStringSync();
      expect(kt.contains('.setSmallIcon(R.drawable.ic_notificacion)'),
          isTrue,
          reason: ruta);
      expect(kt.contains('.setSmallIcon(R.mipmap.ic_launcher)'),
          isFalse,
          reason: ruta);
    }
  });

  test('servicios.dart desecha el TextPainter tras medir',
      () {
    final dart = File('lib/ui/servicios.dart').readAsStringSync();
    // La medición se reestructuró: el ancho del pintor se
    // vuelca a anchoNatural y el pintor se desecha justo
    // después; anchoRotulo se deriva del natural ya sin
    // pintor vivo. Se fija ese orden.
    final i = dart.indexOf('anchoNatural = pintor.width');
    expect(i, isNonNegative);
    expect(dart.substring(i, i + 400).contains('pintor.dispose();'),
        isTrue);
    expect(dart.indexOf('final anchoRotulo ='), greaterThan(i));
  });
}
